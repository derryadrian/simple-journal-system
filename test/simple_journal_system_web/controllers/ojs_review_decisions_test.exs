defmodule SimpleJournalSystemWeb.OjsReviewDecisionsTest do
  use SimpleJournalSystemWeb.ConnCase, async: false

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.Assignments
  alias SimpleJournalSystem.Reviews.ReviewerFlow
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Reviews.Revisions
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.Genre
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    Application.put_env(:simple_journal_system, :upload_dir, tmp_dir)
    File.mkdir_p!(Path.join(tmp_dir, "x"))
    File.write!(Path.join(tmp_dir, "x/y.pdf"), "%PDF-1.4 isi")

    {:ok, journal} =
      Journals.create_journal(%{
        path: "rd-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    genre =
      Repo.insert!(%Genre{
        context_id: journal.journal_id,
        seq: 0,
        enabled: 1,
        category: 1,
        dependent: 0,
        supplementary: 0,
        required: 1,
        entry_key: "SUBMISSION"
      })

    Repo.insert_all("genre_settings", [
      %{
        genre_id: genre.genre_id,
        locale: "en",
        setting_name: "name",
        setting_value: "Article Text",
        setting_type: "string"
      }
    ])

    author = author_fixture(journal.journal_id)
    manager = journal_manager_fixture(journal.journal_id)
    reviewer = reviewer_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Keputusan Review",
        "abstract" => "abs"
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
        genre_id: genre.genre_id,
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

    %{
      journal: journal,
      genre: genre,
      author: author,
      manager: manager,
      reviewer: reviewer,
      submission: submission,
      review_file: review_file
    }
  end

  defp round_of(s), do: Assignments.current_round(Repo.get!(Submission, s.submission_id))
  defp reload(s), do: Repo.get!(Submission, s.submission_id)
  defp ids(s), do: s |> reload() |> Decisions.available() |> Enum.map(& &1.id)

  defp decision_row(s, code),
    do:
      Repo.one(
        from d in "edit_decisions",
          where: d.submission_id == ^s.submission_id and d.decision == ^code,
          select: %{round_id: d.review_round_id, round: d.round, stage: d.stage_id}
      )

  defp upload(tmp_dir, name, content) do
    path = Path.join(tmp_dir, "src-#{System.unique_integer([:positive])}")
    File.write!(path, content)
    %Plug.Upload{path: path, filename: name, content_type: "application/octet-stream"}
  end

  defp upload_revision(conn, j, s, params),
    do: post(conn, "/#{j.path}/dashboard/mySubmissions/#{s.submission_id}/revisions", params)

  describe "keputusan yang tersedia" do
    test "tahap review: accept, request revisions, resubmit, decline", %{submission: s} do
      assert ids(s) == ["accept", "request_revisions", "resubmit", "decline_review"]
    end

    test "new_round baru tersedia setelah revisi diminta", %{submission: s, manager: m} do
      {:ok, _} = Decisions.decide(s, m, "request_revisions")
      assert "new_round" in ids(s)
    end
  end

  describe "request revisions dan resubmit" do
    test "request revisions: status round 1, tetap di tahap review, tercatat", %{
      submission: s,
      manager: m
    } do
      {:ok, _} = Decisions.decide(s, m, "request_revisions")

      r = round_of(s)
      assert r.status == 1
      assert reload(s).stage_id == 3
      assert reload(s).status == 1

      row = decision_row(s, 4)
      assert row.round_id == r.review_round_id
      assert row.round == 1
      assert row.stage == 3

      assert Repo.exists?(
               from l in "event_log",
                 where:
                   l.assoc_id == ^s.submission_id and
                     l.message == "editor.submission.decision.requestRevisions.log"
             )
    end

    test "resubmit: status round 2", %{submission: s, manager: m} do
      {:ok, _} = Decisions.decide(s, m, "resubmit")
      assert round_of(s).status == 2
      assert decision_row(s, 5)
    end

    test "status keputusan tidak tertimpa saat reviewer mengirim review", %{
      submission: s,
      manager: m,
      reviewer: r,
      review_file: rf
    } do
      {:ok, a} =
        Assignments.assign(s, m, %{
          reviewer_id: "#{r.user_id}",
          review_method: "2",
          response_due: "2030-01-10",
          review_due: "2030-02-10",
          file_ids: [rf.submission_file_id]
        })

      {:ok, _} = Decisions.decide(s, m, "request_revisions")
      {:ok, a} = ReviewerFlow.accept(a, r)
      {:ok, a} = ReviewerFlow.continue_guidelines(a)
      {:ok, _} = ReviewerFlow.submit(a, r, %{recommendation: "2", comments: "ok"})

      assert round_of(s).status == 1
    end
  end

  describe "decline dan revert" do
    test "decline: submission declined, round declined, kode 6", %{submission: s, manager: m} do
      {:ok, _} = Decisions.decide(s, m, "decline_review")
      assert reload(s).status == 4
      assert reload(s).stage_id == 3
      assert round_of(s).status == 5
      assert decision_row(s, 6)
      assert ids(s) == ["revert_decline_review"]
    end

    test "revert: kembali queued, status round dihitung ulang dari reviewer", %{
      submission: s,
      manager: m
    } do
      {:ok, _} = Decisions.decide(s, m, "decline_review")
      {:ok, _} = Decisions.decide(s, m, "revert_decline_review")

      assert reload(s).status == 1
      assert round_of(s).status == 6
      assert decision_row(s, 15)
      assert "accept" in ids(s)
    end
  end

  describe "accept" do
    test "pindah ke copyediting, round accepted, file dipromosikan sebagai file copyediting", %{
      submission: s,
      manager: m,
      review_file: rf
    } do
      {:ok, _} = Decisions.decide(s, m, "accept", [rf.submission_file_id])

      assert reload(s).stage_id == 4
      assert reload(s).status == 1
      assert round_of(s).status == 4
      assert decision_row(s, 2).round == 1

      copy =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 6
        )

      assert copy.source_submission_file_id == rf.submission_file_id
      assert ids(s) == ["send_to_production"]
    end

    test "tidak bisa accept dua kali", %{submission: s, manager: m} do
      {:ok, _} = Decisions.decide(s, m, "accept")
      assert {:error, :invalid_decision} = Decisions.decide(s, m, "accept")

      assert 1 ==
               Repo.aggregate(
                 from(d in "edit_decisions",
                   where: d.submission_id == ^s.submission_id and d.decision == 2
                 ),
                 :count
               )
    end

    test "file dari naskah lain tidak ikut dipromosikan", %{
      submission: s,
      manager: m,
      author: au,
      journal: j
    } do
      {:ok, %{submission: other}} = Submissions.start_submission(au, j.journal_id)

      {:ok, file} =
        Repo.insert(
          %SimpleJournalSystem.Submissions.File{path: "z.pdf", mimetype: "application/pdf"},
          returning: true
        )

      foreign =
        Repo.insert!(%SubmissionFile{
          submission_id: other.submission_id,
          file_id: file.file_id,
          file_stage: 4,
          created_at: ~N[2026-01-01 00:00:00],
          updated_at: ~N[2026-01-01 00:00:00]
        })

      {:ok, _} = Decisions.decide(s, m, "accept", [foreign.submission_file_id])
      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 6)
    end
  end

  describe "revisi dari author" do
    setup %{submission: s, manager: m} do
      {:ok, _} = Decisions.decide(s, m, "request_revisions")
      :ok
    end

    test "author mengunggah revisi: file stage 15, terhubung ke round, status 11", %{
      conn: conn,
      journal: j,
      author: au,
      submission: s,
      genre: g,
      tmp_dir: tmp
    } do
      conn =
        conn
        |> log_in_user(au)
        |> upload_revision(j, s, %{
          "file" => upload(tmp, "revisi.pdf", "%PDF-1.4 revisi"),
          "genre_id" => "#{g.genre_id}"
        })

      assert redirected_to(conn) =~ "mySubmissions?workflowSubmissionId=#{s.submission_id}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Revision uploaded"

      sf =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 15
        )

      assert sf.genre_id == g.genre_id

      assert Repo.exists?(
               from r in "review_round_files",
                 where:
                   r.review_round_id == ^round_of(s).review_round_id and
                     r.submission_file_id == ^sf.submission_file_id
             )

      assert round_of(s).status == 11

      html =
        conn
        |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "revisi.pdf"
      assert html =~ "wf-revision-files"
    end

    test "menghapus revisi terakhir mengembalikan status ke 1", %{
      conn: conn,
      journal: j,
      author: au,
      submission: s,
      genre: g,
      tmp_dir: tmp
    } do
      conn = log_in_user(conn, au)

      upload_revision(conn, j, s, %{
        "file" => upload(tmp, "revisi.pdf", "%PDF-1.4 revisi"),
        "genre_id" => "#{g.genre_id}"
      })

      sf =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 15
        )

      c =
        delete(
          conn,
          "/#{j.path}/dashboard/mySubmissions/#{s.submission_id}/revisions/#{sf.submission_file_id}"
        )

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Revision removed"
      refute Repo.get(SubmissionFile, sf.submission_file_id)
      assert round_of(s).status == 1
    end

    test "komponen tidak valid, file kosong, dan tipe tidak boleh ditolak", %{
      conn: conn,
      journal: j,
      author: au,
      submission: s,
      genre: g,
      tmp_dir: tmp
    } do
      conn = log_in_user(conn, au)

      c =
        upload_revision(conn, j, s, %{
          "file" => upload(tmp, "a.pdf", "%PDF-1.4 x"),
          "genre_id" => "999999"
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "article component"

      c = upload_revision(conn, j, s, %{"genre_id" => "#{g.genre_id}"})
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "choose a file"

      c =
        upload_revision(conn, j, s, %{
          "file" => upload(tmp, "virus.exe", "MZ"),
          "genre_id" => "#{g.genre_id}"
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "not allowed"

      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 15)
      assert round_of(s).status == 1
    end

    test "editor dan author lain tidak bisa mengunggah atau menghapus revisi", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      genre: g,
      tmp_dir: tmp
    } do
      other_author = author_fixture(j.journal_id)
      params = %{"file" => upload(tmp, "a.pdf", "%PDF-1.4 x"), "genre_id" => "#{g.genre_id}"}

      for user <- [m, other_author] do
        assert build_conn() |> log_in_user(user) |> upload_revision(j, s, params) |> response(404)
      end

      _ = conn
      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 15)
    end

    test "tidak bisa mengunggah bila revisi tidak sedang diminta", %{
      conn: conn,
      journal: j,
      author: au,
      submission: s,
      manager: m,
      genre: g,
      tmp_dir: tmp
    } do
      {:ok, _} = Decisions.decide(s, m, "decline_review")

      c =
        conn
        |> log_in_user(au)
        |> upload_revision(j, s, %{
          "file" => upload(tmp, "a.pdf", "%PDF-1.4 x"),
          "genre_id" => "#{g.genre_id}"
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "not being accepted"
      refute Revisions.open?(reload(s))
    end

    test "author melihat komentar reviewer yang boleh dibaca, bukan yang rahasia", %{
      conn: conn,
      journal: j,
      author: au,
      submission: s,
      reviewer: r,
      manager: m,
      review_file: rf
    } do
      {:ok, a} =
        Assignments.assign(s, m, %{
          reviewer_id: "#{r.user_id}",
          review_method: "2",
          response_due: "2030-01-10",
          review_due: "2030-02-10",
          file_ids: [rf.submission_file_id]
        })

      {:ok, a} = ReviewerFlow.accept(a, r)
      {:ok, a} = ReviewerFlow.continue_guidelines(a)

      {:ok, _} =
        ReviewerFlow.submit(a, r, %{
          recommendation: "2",
          comments: "Perbaiki bab 3",
          comments_private: "Rahasia editor"
        })

      html =
        conn
        |> log_in_user(au)
        |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "Perbaiki bab 3"
      refute html =~ "Rahasia editor"
      refute html =~ "wf-reviewers"
      refute html =~ r.username
    end
  end

  describe "round baru" do
    test "new_round membuat round 2 dengan file revisi sebagai file review", %{
      submission: s,
      manager: m,
      author: au,
      genre: g,
      tmp_dir: tmp,
      conn: conn,
      journal: j
    } do
      {:ok, _} = Decisions.decide(s, m, "request_revisions")

      conn
      |> log_in_user(au)
      |> upload_revision(j, s, %{
        "file" => upload(tmp, "revisi.pdf", "%PDF-1.4 revisi"),
        "genre_id" => "#{g.genre_id}"
      })

      revision =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 15
        )

      {:ok, _} = Decisions.decide(s, m, "new_round", [revision.submission_file_id])

      rounds =
        Repo.all(
          from r in ReviewRound, where: r.submission_id == ^s.submission_id, order_by: r.round
        )

      assert Enum.map(rounds, & &1.round) == [1, 2]
      [first, second] = rounds
      assert first.status == 11
      assert second.status == 6
      assert decision_row(s, 14).round == 1

      copy =
        Repo.one!(
          from f in SubmissionFile,
            where:
              f.submission_id == ^s.submission_id and f.file_stage == 4 and
                f.source_submission_file_id == ^revision.submission_file_id
        )

      assert Repo.exists?(
               from r in "review_round_files",
                 where:
                   r.review_round_id == ^second.review_round_id and
                     r.submission_file_id == ^copy.submission_file_id
             )

      assert reload(s).stage_id == 3
      assert Assignments.current_round(reload(s)).round == 2
    end

    test "reviewer lama bisa ditugaskan lagi di round 2", %{
      submission: s,
      manager: m,
      reviewer: r,
      review_file: rf
    } do
      params = %{
        reviewer_id: "#{r.user_id}",
        review_method: "2",
        response_due: "2030-01-10",
        review_due: "2030-02-10",
        file_ids: [rf.submission_file_id]
      }

      {:ok, _} = Assignments.assign(s, m, params)
      {:ok, _} = Decisions.decide(s, m, "resubmit")
      {:ok, _} = Decisions.decide(s, m, "new_round")

      assert {:ok, a2} = Assignments.assign(reload(s), m, Map.put(params, :file_ids, []))
      assert a2.round == 2
    end

    test "new_round tidak tersedia saat round masih berjalan", %{submission: s, manager: m} do
      assert {:error, :invalid_decision} = Decisions.decide(s, m, "new_round")
    end
  end

  describe "HTTP" do
    test "manager mengambil keputusan lewat form dan melihat tombolnya", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      html =
        conn
        |> log_in_user(m)
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "decision-accept"
      assert html =~ "decision-request_revisions"
      assert html =~ "decision-resubmit"
      assert html =~ "decision-decline_review"
      refute html =~ "decision-new_round"

      c =
        conn
        |> log_in_user(m)
        |> post("/#{j.path}/dashboard/editorial/#{s.submission_id}/decisions", %{
          "decision" => "request_revisions"
        })

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Decision recorded"
      assert round_of(s).status == 1
    end

    test "author tidak melihat tombol keputusan", %{
      conn: conn,
      journal: j,
      submission: s,
      author: au
    } do
      html =
        conn
        |> log_in_user(au)
        |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      refute html =~ "wf-decisions"
    end
  end
end
