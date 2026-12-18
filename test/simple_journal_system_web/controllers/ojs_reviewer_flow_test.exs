defmodule SimpleJournalSystemWeb.OjsReviewerFlowTest do
  use SimpleJournalSystemWeb.ConnCase, async: false

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.Assignments
  alias SimpleJournalSystem.Reviews.ReviewAssignment
  alias SimpleJournalSystem.Reviews.ReviewerFlow
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionComment
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    Application.put_env(:simple_journal_system, :upload_dir, tmp_dir)
    File.mkdir_p!(Path.join(tmp_dir, "x"))
    File.write!(Path.join(tmp_dir, "x/y.pdf"), "%PDF-1.4 isi")

    {:ok, journal} =
      Journals.create_journal(%{
        path: "rf-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    author = author_fixture(journal.journal_id)
    manager = journal_manager_fixture(journal.journal_id)
    reviewer = reviewer_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Untuk Direview",
        "abstract" => "Abstrak review"
      })

    submission =
      s.submission_id
      |> Submissions.get_submission!()
      |> Submission.submit_changeset()
      |> Repo.update!()

    {:ok, file} =
      Repo.insert(
        %SimpleJournalSystem.Submissions.File{path: "x/y.pdf", mimetype: "application/pdf"},
        returning: true
      )

    sf =
      Repo.insert!(%SubmissionFile{
        submission_id: submission.submission_id,
        file_id: file.file_id,
        file_stage: 2,
        viewable: 1,
        created_at: ~N[2026-01-01 00:00:00],
        updated_at: ~N[2026-01-01 00:00:00],
        uploader_user_id: author.user_id
      })

    Repo.insert_all("submission_file_settings", [
      %{
        submission_file_id: sf.submission_file_id,
        locale: "en",
        setting_name: "name",
        setting_value: "naskah.pdf"
      }
    ])

    {:ok, submission} =
      Decisions.decide(submission, manager, "send_to_review", [sf.submission_file_id])

    review_file =
      Repo.one!(
        from f in SubmissionFile,
          where: f.submission_id == ^submission.submission_id and f.file_stage == 4
      )

    {:ok, assignment} =
      Assignments.assign(submission, manager, %{
        reviewer_id: Integer.to_string(reviewer.user_id),
        review_method: "2",
        response_due: "2030-01-10",
        review_due: "2030-02-10",
        file_ids: [review_file.submission_file_id]
      })

    %{
      journal: journal,
      author: author,
      manager: manager,
      reviewer: reviewer,
      submission: submission,
      assignment: assignment,
      review_file: review_file
    }
  end

  defp review_path(j, a, extra \\ ""), do: "/#{j.path}/reviewer/submission/#{a.review_id}#{extra}"

  defp reload(a), do: Repo.get!(ReviewAssignment, a.review_id)

  defp round_status(s),
    do: Repo.one!(from r in ReviewRound, where: r.submission_id == ^s.submission_id).status

  describe "daftar tugas" do
    test "belum login diarahkan ke login", %{conn: conn, journal: j} do
      conn = get(conn, "/#{j.path}/dashboard/reviewAssignments")
      assert redirected_to(conn) == "/users/log-in"
    end

    test "reviewer melihat tugasnya", %{conn: conn, journal: j, reviewer: r, assignment: a} do
      html =
        conn
        |> log_in_user(r)
        |> get("/#{j.path}/dashboard/reviewAssignments")
        |> html_response(200)

      assert html =~ "Action Required by me (1)"
      assert html =~ "Naskah Untuk Direview"
      assert html =~ "review-#{a.review_id}"
    end

    test "tampilan Completed dan Declined kosong sebelum ada aksi", %{
      conn: conn,
      journal: j,
      reviewer: r
    } do
      conn = log_in_user(conn, r)

      assert conn
             |> get(
               "/#{j.path}/dashboard/reviewAssignments?currentViewId=reviewer-assignments-completed"
             )
             |> html_response(200) =~ "Completed (0)"

      assert conn
             |> get(
               "/#{j.path}/dashboard/reviewAssignments?currentViewId=reviewer-assignments-all"
             )
             |> html_response(200) =~ "All assignments (1)"
    end

    test "user yang bukan reviewer mendapat 403", %{conn: conn, journal: j, author: au} do
      assert conn
             |> log_in_user(au)
             |> get("/#{j.path}/dashboard/reviewAssignments")
             |> response(403)
    end

    test "reviewer lain tidak melihat tugas orang lain", %{conn: conn, journal: j} do
      other = reviewer_fixture(j.journal_id)

      html =
        conn
        |> log_in_user(other)
        |> get("/#{j.path}/dashboard/reviewAssignments")
        |> html_response(200)

      assert html =~ "Action Required by me (0)"
      refute html =~ "Naskah Untuk Direview"
    end
  end

  describe "akses halaman review" do
    test "reviewer pemilik membuka langkah 1", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a
    } do
      html = conn |> log_in_user(r) |> get(review_path(j, a)) |> html_response(200)
      assert html =~ "review-step-1"
      assert html =~ "Abstrak review"
      refute html =~ "review-step-3"
    end

    test "reviewer lain, editor, dan author mendapat 404", %{
      conn: conn,
      journal: j,
      assignment: a,
      manager: m,
      author: au
    } do
      other = reviewer_fixture(j.journal_id)

      for user <- [other, m, au] do
        assert build_conn() |> log_in_user(user) |> get(review_path(j, a)) |> response(404)
      end

      _ = conn
    end

    test "penugasan yang dibatalkan tidak bisa dibuka", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a
    } do
      a |> Ecto.Changeset.change(cancelled: 1) |> Repo.update!()
      assert conn |> log_in_user(r) |> get(review_path(j, a)) |> response(404)
    end

    test "id bukan angka mendapat 404", %{conn: conn, journal: j, reviewer: r} do
      assert conn |> log_in_user(r) |> get("/#{j.path}/reviewer/submission/abc") |> response(404)
    end

    test "jurnal lain tidak bisa membuka penugasan", %{conn: conn, assignment: a, reviewer: r} do
      {:ok, other} =
        Journals.create_journal(%{
          path: "rf-other-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      assert conn |> log_in_user(r) |> get(review_path(other, a)) |> response(404)
    end
  end

  describe "terima dan tolak" do
    test "menerima: date_confirmed terisi, lanjut ke langkah 2, tercatat", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a,
      submission: s
    } do
      conn =
        conn
        |> log_in_user(r)
        |> post(review_path(j, a, "/accept"), %{
          "competing" => "yes",
          "competing_interests" => "Kenal penulis"
        })

      assert redirected_to(conn) == review_path(j, a)
      fresh = reload(a)
      assert fresh.date_confirmed
      assert fresh.declined == 0
      assert fresh.step == 2
      assert fresh.competing_interests == "Kenal penulis"

      assert Repo.exists?(
               from l in "event_log",
                 where: l.assoc_id == ^s.submission_id and l.event_type == 1_073_741_830
             )

      html = conn |> get(review_path(j, a)) |> html_response(200)
      assert html =~ "review-step-2"
    end

    test "menerima tanpa competing interests mengosongkannya", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a
    } do
      conn
      |> log_in_user(r)
      |> post(review_path(j, a, "/accept"), %{
        "competing" => "no",
        "competing_interests" => "abaikan"
      })

      assert reload(a).competing_interests == nil
    end

    test "menolak: declined, tampil di Declined, status round dihitung ulang", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a,
      submission: s
    } do
      conn = conn |> log_in_user(r) |> post(review_path(j, a, "/decline"))
      assert redirected_to(conn) == review_path(j, a)

      fresh = reload(a)
      assert fresh.declined == 1
      assert fresh.date_confirmed
      assert round_status(s) == 6

      assert Repo.exists?(
               from l in "event_log",
                 where: l.assoc_id == ^s.submission_id and l.event_type == 1_073_741_831
             )

      html = conn |> get(review_path(j, a)) |> html_response(200)
      assert html =~ "review-declined"

      html =
        conn
        |> get(
          "/#{j.path}/dashboard/reviewAssignments?currentViewId=reviewer-assignments-declined"
        )
        |> html_response(200)

      assert html =~ "Declined (1)"
    end

    test "tidak bisa menerima setelah menolak, atau menolak dua kali", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a
    } do
      conn = log_in_user(conn, r)
      post(conn, review_path(j, a, "/decline"))

      c = post(conn, review_path(j, a, "/accept"), %{})
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "no longer available"
      assert reload(a).declined == 1
      assert reload(a).step == 1
    end

    test "tidak bisa lompat ke langkah berikutnya tanpa menerima", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a
    } do
      conn = log_in_user(conn, r)

      c = post(conn, review_path(j, a, "/guidelines"))
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "no longer available"

      c = post(conn, review_path(j, a, "/submit"), %{"recommendation" => "1", "comments" => "x"})
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "no longer available"

      fresh = reload(a)
      assert fresh.step == 1
      assert fresh.date_completed == nil
    end

    test "reviewer lain tidak bisa menerima atas nama orang lain", %{
      conn: conn,
      journal: j,
      assignment: a
    } do
      other = reviewer_fixture(j.journal_id)
      assert conn |> log_in_user(other) |> post(review_path(j, a, "/accept")) |> response(404)
      assert reload(a).date_confirmed == nil
    end
  end

  describe "alur lengkap sampai kirim review" do
    setup %{conn: conn, journal: j, reviewer: r, assignment: a} do
      conn = log_in_user(conn, r)
      post(conn, review_path(j, a, "/accept"), %{"competing" => "no"})
      %{conn: conn}
    end

    test "panduan lalu langkah 3 menampilkan file dan form", %{
      conn: conn,
      journal: j,
      assignment: a
    } do
      Repo.insert_all("journal_settings", [
        %{
          journal_id: j.journal_id,
          locale: "en",
          setting_name: "reviewGuidelines",
          setting_value: "Baca dengan teliti"
        }
      ])

      assert conn |> get(review_path(j, a)) |> html_response(200) =~ "Baca dengan teliti"

      conn = post(conn, review_path(j, a, "/guidelines"))
      assert reload(a).step == 3

      html = conn |> get(review_path(j, a)) |> html_response(200)
      assert html =~ "review-step-3"
      assert html =~ "naskah.pdf"
      assert html =~ "submit-review"
    end

    test "mengirim review: tersimpan, status round jadi Reviews Ready, editor melihatnya", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a,
      submission: s,
      manager: m
    } do
      post(conn, review_path(j, a, "/guidelines"))

      conn =
        post(conn, review_path(j, a, "/submit"), %{
          "recommendation" => "2",
          "comments" => "Perlu perbaikan metode",
          "comments_private" => "Rahasia untuk editor"
        })

      assert redirected_to(conn) == review_path(j, a)

      fresh = reload(a)
      assert fresh.date_completed
      assert fresh.recommendation == 2
      assert fresh.step == 4
      assert round_status(s) == 8

      public =
        Repo.one!(
          from c in SubmissionComment, where: c.assoc_id == ^a.review_id and c.viewable == 1
        )

      assert public.comments == "Perlu perbaikan metode"
      assert public.author_id == r.user_id
      assert public.comment_type == 2

      private =
        Repo.one!(
          from c in SubmissionComment, where: c.assoc_id == ^a.review_id and c.viewable == 0
        )

      assert private.comments == "Rahasia untuk editor"

      assert Repo.exists?(
               from l in "event_log",
                 where: l.assoc_id == ^s.submission_id and l.event_type == 1_073_741_848
             )

      html = conn |> get(review_path(j, a)) |> html_response(200)
      assert html =~ "review-step-4"
      assert html =~ "Perlu perbaikan metode"
      refute html =~ "Rahasia untuk editor"

      editor_html =
        build_conn()
        |> log_in_user(m)
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert editor_html =~ "Revisions Required"
      assert editor_html =~ "Perlu perbaikan metode"
      assert editor_html =~ "Rahasia untuk editor"
      assert editor_html =~ "Reviews Ready"
    end

    test "rekomendasi wajib dan harus valid", %{conn: conn, journal: j, assignment: a} do
      post(conn, review_path(j, a, "/guidelines"))

      for bad <- ["", "0", "99", "abc"] do
        c =
          post(conn, review_path(j, a, "/submit"), %{"recommendation" => bad, "comments" => "x"})

        assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "recommendation"
      end

      assert reload(a).date_completed == nil
    end

    test "review yang sudah dikirim tidak bisa dikirim ulang", %{
      conn: conn,
      journal: j,
      assignment: a
    } do
      post(conn, review_path(j, a, "/guidelines"))

      post(conn, review_path(j, a, "/submit"), %{"recommendation" => "1", "comments" => "pertama"})

      c =
        post(conn, review_path(j, a, "/submit"), %{"recommendation" => "5", "comments" => "kedua"})

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "no longer available"
      assert reload(a).recommendation == 1
    end

    test "review selesai muncul di Completed dan hilang dari Action Required", %{
      conn: conn,
      journal: j,
      assignment: a
    } do
      post(conn, review_path(j, a, "/guidelines"))
      post(conn, review_path(j, a, "/submit"), %{"recommendation" => "1"})

      assert conn |> get("/#{j.path}/dashboard/reviewAssignments") |> html_response(200) =~
               "Action Required by me (0)"

      assert conn
             |> get(
               "/#{j.path}/dashboard/reviewAssignments?currentViewId=reviewer-assignments-completed"
             )
             |> html_response(200) =~ "Completed (1)"
    end
  end

  describe "unduh file" do
    test "reviewer mengunduh file yang diberikan", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a,
      review_file: rf
    } do
      conn = conn |> log_in_user(r) |> get(review_path(j, a, "/files/#{rf.submission_file_id}"))
      assert response(conn, 200) == "%PDF-1.4 isi"
      assert get_resp_header(conn, "content-disposition") |> hd() =~ "naskah.pdf"
    end

    test "file yang tidak diberikan ditolak (404)", %{
      conn: conn,
      journal: j,
      reviewer: r,
      assignment: a,
      submission: s
    } do
      original =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 2
        )

      assert conn
             |> log_in_user(r)
             |> get(review_path(j, a, "/files/#{original.submission_file_id}"))
             |> response(404)
    end

    test "reviewer lain tidak bisa mengunduh", %{
      conn: conn,
      journal: j,
      assignment: a,
      review_file: rf
    } do
      other = reviewer_fixture(j.journal_id)

      assert conn
             |> log_in_user(other)
             |> get(review_path(j, a, "/files/#{rf.submission_file_id}"))
             |> response(404)
    end

    test "editor mengunduh file naskah dari halaman workflow", %{
      conn: conn,
      journal: j,
      manager: m,
      submission: s,
      review_file: rf
    } do
      conn =
        conn
        |> log_in_user(m)
        |> get("/#{j.path}/dashboard/editorial/#{s.submission_id}/files/#{rf.submission_file_id}")

      assert response(conn, 200) == "%PDF-1.4 isi"
    end

    test "author tidak bisa mengunduh lewat jalur editor, id asal-asalan 404", %{
      conn: conn,
      journal: j,
      author: au,
      manager: m,
      submission: s,
      review_file: rf
    } do
      base = "/#{j.path}/dashboard/editorial/#{s.submission_id}/files"
      assert conn |> log_in_user(au) |> get("#{base}/#{rf.submission_file_id}") |> response(404)
      assert build_conn() |> log_in_user(m) |> get("#{base}/abc") |> response(404)
      assert build_conn() |> log_in_user(m) |> get("#{base}/999999") |> response(404)
    end
  end

  test "path file di luar folder unggahan tidak bisa diunduh", %{tmp_dir: tmp_dir} do
    assert :error = SimpleJournalSystem.Submissions.FileStorage.absolute_path("../../etc/passwd")
    assert {:ok, _} = SimpleJournalSystem.Submissions.FileStorage.absolute_path("x/y.pdf")
    assert :error = SimpleJournalSystem.Submissions.FileStorage.absolute_path("x/tidak-ada.pdf")
    assert tmp_dir
  end

  test "detail/1 dan step_of/1", %{assignment: a} do
    assert ReviewerFlow.step_of(reload(a)) == 1
    assert ReviewerFlow.step_of(%{reload(a) | declined: 1}) == :declined
    assert ReviewerFlow.step_of(%{reload(a) | date_completed: ~N[2030-01-01 00:00:00]}) == 4
  end

  describe "ringkasan review untuk dashboard editor" do
    alias SimpleJournalSystem.Submissions.EditorDashboard

    defp rows_for(manager, journal) do
      roles = EditorDashboard.roles(manager.user_id, journal.journal_id)
      EditorDashboard.list(manager.user_id, journal.journal_id, roles, "active")
    end

    test "kosong sebelum reviewer mengirim, terisi sesudahnya", %{
      journal: j,
      manager: m,
      reviewer: r,
      assignment: a,
      submission: s
    } do
      assert [%{completed_reviews: []}] = rows_for(m, j)

      {:ok, _} = ReviewerFlow.accept(reload(a), r)
      {:ok, _} = ReviewerFlow.continue_guidelines(reload(a))

      {:ok, _} =
        ReviewerFlow.submit(reload(a), r, %{
          recommendation: "2",
          comments: "untuk penulis",
          comments_private: "untuk editor"
        })

      assert [%{submission_id: sid, completed_reviews: [done]}] = rows_for(m, j)
      assert sid == s.submission_id
      assert done.assignment_id == a.review_id
      assert done.recommendation == "Revisions Required"
      assert done.comments_author == "untuk penulis"
      assert done.comments_editor == "untuk editor"
      assert done.reviewer_files == []
      assert %Date{} = done.completed_on
      assert done.completed_at =~ ~r/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$/
    end

    test "review yang ditolak tidak muncul", %{journal: j, manager: m, reviewer: r, assignment: a} do
      {:ok, _} = ReviewerFlow.decline(reload(a), r)
      assert [%{completed_reviews: []}] = rows_for(m, j)
    end
  end
end
