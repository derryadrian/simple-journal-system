defmodule SimpleJournalSystemWeb.OjsReviewersTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures
  import Swoosh.TestAssertions

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.Assignments
  alias SimpleJournalSystem.Reviews.ReviewAssignment
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Reviews.ReviewerFlow
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.EditDecision
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionComment
  alias SimpleJournalSystem.Submissions.SubmissionFile

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "rv-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    author = author_fixture(journal.journal_id)
    manager = journal_manager_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Reviewer",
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
        viewable: 1,
        created_at: ~N[2026-01-01 00:00:00],
        updated_at: ~N[2026-01-01 00:00:00],
        uploader_user_id: author.user_id
      })

    {:ok, submission} =
      Decisions.decide(submission, manager, "send_to_review", [sf.submission_file_id])

    review_file =
      Repo.one!(
        from f in SubmissionFile,
          where: f.submission_id == ^submission.submission_id and f.file_stage == 4
      )

    %{
      journal: journal,
      author: author,
      manager: manager,
      submission: submission,
      round: Assignments.current_round(submission),
      review_file: review_file,
      reviewer: reviewer_fixture(journal.journal_id)
    }
  end

  defp params(reviewer, extra \\ %{}) do
    Map.merge(
      %{
        reviewer_id: Integer.to_string(reviewer.user_id),
        review_method: "2",
        response_due: "2030-01-10",
        review_due: "2030-02-10",
        file_ids: []
      },
      extra
    )
  end

  defp reviewers_path(j, s), do: "/#{j.path}/dashboard/editorial/#{s.submission_id}/reviewers"

  describe "Assignments.assign/3" do
    test "menugaskan reviewer: catat penugasan, status round, dan log", ctx do
      %{submission: s, manager: m, reviewer: r, round: round, review_file: rf} = ctx

      assert {:ok, a} =
               Assignments.assign(s, m, params(r, %{file_ids: [rf.submission_file_id]}))

      assert a.reviewer_id == r.user_id
      assert a.review_round_id == round.review_round_id
      assert a.stage_id == 3
      assert a.round == 1
      assert a.review_method == 2
      assert a.date_response_due == ~N[2030-01-10 23:59:59]
      assert a.date_due == ~N[2030-02-10 23:59:59]
      assert a.considered == 0
      assert a.cancelled == 0 and a.declined == 0

      assert Repo.exists?(
               from f in "review_files",
                 where:
                   f.review_id == ^a.review_id and f.submission_file_id == ^rf.submission_file_id
             )

      assert Repo.get!(ReviewRound, round.review_round_id).status == 7

      assert Repo.exists?(
               from l in "event_log",
                 where: l.assoc_id == ^s.submission_id and l.event_type == 1_073_741_825
             )
    end

    test "reviewer yang sama tidak bisa ditugaskan dua kali di round yang sama", ctx do
      %{submission: s, manager: m, reviewer: r} = ctx
      assert {:ok, _} = Assignments.assign(s, m, params(r))
      assert {:error, :already_assigned} = Assignments.assign(s, m, params(r))
      assert 1 == Repo.aggregate(ReviewAssignment, :count)
    end

    test "user yang bukan reviewer ditolak", ctx do
      %{submission: s, manager: m, author: a} = ctx
      assert {:error, :invalid_reviewer} = Assignments.assign(s, m, params(a))

      assert {:error, :invalid_reviewer} =
               Assignments.assign(s, m, params(a, %{reviewer_id: "abc"}))

      assert 0 == Repo.aggregate(ReviewAssignment, :count)
    end

    test "reviewer jurnal lain ditolak", %{submission: s, manager: m} do
      {:ok, other} =
        Journals.create_journal(%{
          path: "rv-other-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      outsider = reviewer_fixture(other.journal_id)
      assert {:error, :invalid_reviewer} = Assignments.assign(s, m, params(outsider))
    end

    test "tanggal tidak valid atau review due sebelum response due ditolak", ctx do
      %{submission: s, manager: m, reviewer: r} = ctx

      assert {:error, :invalid_dates} =
               Assignments.assign(s, m, params(r, %{response_due: "bukan"}))

      assert {:error, :invalid_dates} = Assignments.assign(s, m, params(r, %{review_due: nil}))

      assert {:error, :invalid_dates} =
               Assignments.assign(
                 s,
                 m,
                 params(r, %{response_due: "2030-03-01", review_due: "2030-02-01"})
               )
    end

    test "metode review tidak valid ditolak", ctx do
      %{submission: s, manager: m, reviewer: r} = ctx

      assert {:error, :invalid_method} =
               Assignments.assign(s, m, params(r, %{review_method: "9"}))

      assert {:error, :invalid_method} =
               Assignments.assign(s, m, params(r, %{review_method: "x"}))
    end

    test "file di luar round ini tidak dibuka untuk reviewer", ctx do
      %{submission: s, manager: m, reviewer: r, review_file: rf} = ctx

      original =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 2
        )

      assert {:ok, a} =
               Assignments.assign(
                 s,
                 m,
                 params(r, %{
                   file_ids: [original.submission_file_id, rf.submission_file_id, 999_999]
                 })
               )

      granted =
        Repo.all(
          from f in "review_files",
            where: f.review_id == ^a.review_id,
            select: f.submission_file_id
        )

      assert granted == [rf.submission_file_id]
    end

    test "naskah tanpa review round tidak bisa diberi reviewer", %{
      journal: j,
      author: a,
      manager: m
    } do
      {:ok, %{submission: draft}} = Submissions.start_submission(a, j.journal_id)
      reviewer = reviewer_fixture(j.journal_id)
      assert {:error, :no_round} = Assignments.assign(draft, m, params(reviewer))
    end
  end

  describe "defaults/1" do
    test "memakai bawaan OJS (3 dan 4 minggu, double-anonymous)", %{submission: s} do
      d = Assignments.defaults(s, ~D[2030-01-01])
      assert d.review_method == 2
      assert d.response_due == ~D[2030-01-22]
      assert d.review_due == ~D[2030-01-29]
    end

    test "memakai pengaturan jurnal bila ada", %{submission: s, journal: j} do
      Repo.insert_all("journal_settings", [
        %{
          journal_id: j.journal_id,
          locale: "",
          setting_name: "numWeeksPerResponse",
          setting_value: "1"
        },
        %{
          journal_id: j.journal_id,
          locale: "",
          setting_name: "numWeeksPerReview",
          setting_value: "2"
        },
        %{
          journal_id: j.journal_id,
          locale: "",
          setting_name: "defaultReviewMode",
          setting_value: "3"
        }
      ])

      d = Assignments.defaults(s, ~D[2030-01-01])
      assert d.review_method == 3
      assert d.response_due == ~D[2030-01-08]
      assert d.review_due == ~D[2030-01-15]
    end
  end

  describe "Assignments.unassign/2" do
    test "dihapus bila reviewer belum konfirmasi, status round kembali pending reviewers", ctx do
      %{submission: s, manager: m, reviewer: r, round: round, review_file: rf} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r, %{file_ids: [rf.submission_file_id]}))

      assert :ok = Assignments.unassign(s, a.review_id)
      refute Repo.get(ReviewAssignment, a.review_id)
      refute Repo.exists?(from f in "review_files", where: f.review_id == ^a.review_id)
      assert Repo.get!(ReviewRound, round.review_round_id).status == 6
      assert {:error, :not_found} = Assignments.unassign(s, a.review_id)
    end

    test "ditandai cancelled bila reviewer sudah konfirmasi", ctx do
      %{submission: s, manager: m, reviewer: r} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))
      a |> Ecto.Changeset.change(date_confirmed: ~N[2030-01-02 00:00:00]) |> Repo.update!()

      assert :ok = Assignments.unassign(s, a.review_id)
      cancelled = Repo.get!(ReviewAssignment, a.review_id)
      assert cancelled.cancelled == 1
      assert cancelled.date_cancelled
    end

    test "penugasan naskah lain tidak bisa dicabut", ctx do
      %{submission: s, manager: m, reviewer: r, journal: j, author: au} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))
      {:ok, %{submission: other}} = Submissions.start_submission(au, j.journal_id)
      assert {:error, :not_found} = Assignments.unassign(other, a.review_id)
      assert Repo.get(ReviewAssignment, a.review_id)
    end
  end

  describe "candidates/2" do
    test "hanya reviewer yang belum ditugaskan, bukan author", ctx do
      %{submission: s, manager: m, reviewer: r, round: round} = ctx
      other = reviewer_fixture(ctx.journal.journal_id)

      values = Enum.map(Assignments.candidates(s, round), & &1.value)
      assert Integer.to_string(r.user_id) in values
      assert Integer.to_string(other.user_id) in values
      refute Integer.to_string(ctx.author.user_id) in values

      {:ok, _} = Assignments.assign(s, m, params(r))
      values = Enum.map(Assignments.candidates(s, round), & &1.value)
      refute Integer.to_string(r.user_id) in values
      assert Integer.to_string(other.user_id) in values
    end
  end

  describe "keamanan penugasan reviewer" do
    test "peserta naskah (mis. author) tidak bisa ditugaskan jadi reviewer", ctx do
      %{submission: s, manager: m, reviewer: r} = ctx

      group_id =
        Repo.one!(
          from uug in "user_user_groups",
            where: uug.user_id == ^r.user_id,
            limit: 1,
            select: uug.user_group_id
        )

      Repo.insert!(%StageAssignment{
        submission_id: s.submission_id,
        user_group_id: group_id,
        user_id: r.user_id,
        date_assigned: ~N[2026-01-01 00:00:00]
      })

      assert {:error, :invalid_reviewer} = Assignments.assign(s, m, params(r))
    end

    test "reviewer yang menolak atau dibatalkan tidak bisa mengunduh file", ctx do
      %{submission: s, manager: m, reviewer: r, review_file: rf} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r, %{file_ids: [rf.submission_file_id]}))

      assert ReviewerFlow.granted_file(a, rf.submission_file_id)

      declined = a |> Ecto.Changeset.change(declined: 1) |> Repo.update!()
      assert is_nil(ReviewerFlow.granted_file(declined, rf.submission_file_id))

      cancelled = a |> Ecto.Changeset.change(cancelled: 1) |> Repo.update!()
      assert is_nil(ReviewerFlow.granted_file(cancelled, rf.submission_file_id))
    end
  end

  describe "komentar reviewer untuk author" do
    test "tersembunyi sampai editor memutuskan di tahap review", ctx do
      %{conn: conn, journal: j, submission: s, manager: m, author: au, reviewer: r} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))

      Repo.insert!(%SubmissionComment{
        comment_type: 2,
        role_id: 4096,
        submission_id: s.submission_id,
        assoc_id: a.review_id,
        author_id: r.user_id,
        comment_title: "Review",
        comments: "Komentar-rahasia-untuk-penulis",
        viewable: 1,
        date_posted: ~N[2026-01-01 00:00:00]
      })

      page = fn ->
        conn
        |> log_in_user(au)
        |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)
      end

      refute page.() =~ "Komentar-rahasia-untuk-penulis"

      Repo.insert!(%EditDecision{
        submission_id: s.submission_id,
        review_round_id: a.review_round_id,
        stage_id: 3,
        round: 1,
        editor_id: m.user_id,
        decision: 2,
        date_decided: ~N[2026-01-02 00:00:00]
      })

      assert page.() =~ "Komentar-rahasia-untuk-penulis"
    end
  end

  describe "HTTP" do
    test "manager menugaskan reviewer lewat form", ctx do
      %{conn: conn, journal: j, submission: s, manager: m, reviewer: r} = ctx

      conn =
        conn
        |> log_in_user(m)
        |> post(reviewers_path(j, s), %{
          "reviewer_id" => "#{r.user_id}",
          "review_method" => "2",
          "response_due" => "2030-01-10",
          "review_due" => "2030-02-10"
        })

      assert redirected_to(conn) =~ "workflowSubmissionId=#{s.submission_id}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Reviewer assigned"
      assert Repo.exists?(from a in ReviewAssignment, where: a.reviewer_id == ^r.user_id)
    end

    test "halaman workflow menampilkan reviewer dan form Add Reviewer", ctx do
      %{conn: conn, journal: j, submission: s, manager: m, reviewer: r} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))

      html =
        conn
        |> log_in_user(m)
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "reviewer-#{a.review_id}"
      assert html =~ "Pending Reviews"
      assert html =~ "add-reviewer"
      assert html =~ "2030-01-10"
    end

    test "form tidak muncul untuk author", ctx do
      %{conn: conn, journal: j, submission: s, author: au} = ctx

      html =
        conn
        |> log_in_user(au)
        |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      refute html =~ "add-reviewer"
    end

    test "manager mencabut reviewer lewat form", ctx do
      %{conn: conn, journal: j, submission: s, manager: m, reviewer: r} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))

      conn =
        conn |> log_in_user(m) |> delete("#{reviewers_path(j, s)}/#{a.review_id}")

      assert redirected_to(conn)
      refute Repo.get(ReviewAssignment, a.review_id)
    end

    test "manager mengirim pengingat ke reviewer", ctx do
      %{conn: conn, journal: j, submission: s, manager: m, reviewer: r} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))
      assert is_nil(Repo.get!(ReviewAssignment, a.review_id).date_reminded)

      conn = conn |> log_in_user(m) |> post("#{reviewers_path(j, s)}/#{a.review_id}/remind")

      assert redirected_to(conn) =~ "workflowSubmissionId=#{s.submission_id}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Reminder sent"
      assert Repo.get!(ReviewAssignment, a.review_id).date_reminded

      assert_email_sent(fn email ->
        email.subject =~ "Reminder: review of Naskah Reviewer" and
          Enum.any?(email.to, fn {_, addr} -> addr == r.email end)
      end)
    end

    test "pengingat ditolak bila review sudah ditolak reviewer", ctx do
      %{conn: conn, journal: j, submission: s, manager: m, reviewer: r} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))
      a |> Ecto.Changeset.change(declined: 1) |> Repo.update!()

      conn = conn |> log_in_user(m) |> post("#{reviewers_path(j, s)}/#{a.review_id}/remind")

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "already finished"
      assert is_nil(Repo.get!(ReviewAssignment, a.review_id).date_reminded)
      assert {:error, :not_found} = Assignments.remind(s, 0)
    end

    test "author tidak boleh mengirim pengingat (403)", ctx do
      %{conn: conn, journal: j, submission: s, manager: m, author: au, reviewer: r} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))

      conn = conn |> log_in_user(au) |> post("#{reviewers_path(j, s)}/#{a.review_id}/remind")

      assert response(conn, 403)
      assert is_nil(Repo.get!(ReviewAssignment, a.review_id).date_reminded)
    end

    test "author tidak boleh menugaskan atau mencabut (403)", ctx do
      %{conn: conn, journal: j, submission: s, author: au, reviewer: r, manager: m} = ctx
      {:ok, a} = Assignments.assign(s, m, params(r))

      c =
        conn
        |> log_in_user(au)
        |> post(reviewers_path(j, s), %{"reviewer_id" => "#{r.user_id}"})

      assert response(c, 403)

      c = build_conn() |> log_in_user(au) |> delete("#{reviewers_path(j, s)}/#{a.review_id}")
      assert response(c, 403)
      assert Repo.get(ReviewAssignment, a.review_id)
    end

    test "sub-editor tak ditugaskan mendapat 404", ctx do
      %{conn: conn, journal: j, submission: s, reviewer: r} = ctx
      sub = sub_editor_fixture(j.journal_id)

      c =
        conn
        |> log_in_user(sub)
        |> post(reviewers_path(j, s), %{"reviewer_id" => "#{r.user_id}"})

      assert response(c, 404)
    end

    test "masukan asal-asalan hanya memberi pesan galat", ctx do
      %{conn: conn, journal: j, submission: s, manager: m} = ctx
      conn = log_in_user(conn, m)

      c = post(conn, reviewers_path(j, s), %{"reviewer_id" => "zzz"})
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "valid reviewer"

      c = delete(conn, "#{reviewers_path(j, s)}/abc")
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "Could not remove"
    end
  end
end
