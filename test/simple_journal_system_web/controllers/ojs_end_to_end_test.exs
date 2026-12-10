defmodule SimpleJournalSystemWeb.OjsEndToEndTest do
  use SimpleJournalSystemWeb.ConnCase, async: false

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.Assignments
  alias SimpleJournalSystem.Reviews.ReviewerFlow
  alias SimpleJournalSystem.Issues
  alias SimpleJournalSystem.Submissions.Publishing
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    Application.put_env(:simple_journal_system, :upload_dir, tmp_dir)
    File.mkdir_p!(Path.join(tmp_dir, "x"))
    File.write!(Path.join(tmp_dir, "x/y.pdf"), "%PDF-1.4 isi")

    {:ok, journal} =
      Journals.create_journal(%{
        path: "e2e-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    author = author_fixture(journal.journal_id)
    manager = journal_manager_fixture(journal.journal_id)
    reviewer = reviewer_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah End To End",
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
      manager: manager,
      reviewer: reviewer,
      submission: submission,
      assignment: assignment,
      review_file: review_file
    }
  end

  test "dari review sampai terbit dan terbaca publik", %{
    conn: conn,
    journal: j,
    manager: m,
    reviewer: r,
    submission: s,
    assignment: a,
    review_file: review_file
  } do
    base = "/#{j.path}/dashboard/editorial/#{s.submission_id}"

    # Reviewer menerima, membaca panduan, lalu mengirim rekomendasi.
    {:ok, a} = ReviewerFlow.accept(a, r)
    {:ok, a} = ReviewerFlow.continue_guidelines(a)

    {:ok, _} =
      ReviewerFlow.submit(a, r, %{recommendation: 1, comments: "Bagus", comments_private: "Ok"})

    # Editor menerima, lalu mengirim ke produksi.
    {:ok, s2} = Decisions.decide(s, m, "accept", [review_file.submission_file_id])
    assert s2.stage_id == 4

    draft =
      Repo.one!(
        from f in SubmissionFile,
          where: f.submission_id == ^s.submission_id and f.file_stage == 6
      )

    {:ok, s3} = Decisions.decide(s2, m, "send_to_production", [draft.submission_file_id])
    assert s3.stage_id == 5

    ready =
      Repo.one!(
        from f in SubmissionFile,
          where: f.submission_id == ^s.submission_id and f.file_stage == 11
      )

    # Production lewat antarmuka: issue, galley, jadwal.
    mc = log_in_user(conn, m)
    post(mc, "/#{j.path}/dashboard/issues", %{"issue" => %{"volume" => "1", "year" => "2026"}})
    [%{issue: issue}] = Issues.list(j.journal_id)

    post(mc, base <> "/galleys", %{
      "label" => "PDF",
      "submission_file_id" => "#{ready.submission_file_id}"
    })

    post(mc, base <> "/issue", %{"issue_id" => "#{issue.issue_id}"})
    post(mc, base <> "/publish")
    assert Repo.get!(Submission, s.submission_id).status == 5

    # Belum terbit untuk publik; setelah issue terbit, artikel tampil.
    assert conn |> get("/#{j.path}/article/view/#{s.submission_id}") |> response(404)
    post(mc, "/#{j.path}/dashboard/issues/#{issue.issue_id}/publish")
    assert Repo.get!(Submission, s.submission_id).status == 3

    html = conn |> get("/#{j.path}") |> html_response(200)
    assert html =~ "Naskah End To End"

    [galley] = Publishing.galleys(s)
    dl = get(conn, "/#{j.path}/article/download/#{s.submission_id}/#{galley.galley_id}")
    assert response(dl, 200) == "%PDF-1.4 isi"
  end

  test "menu dashboard menyesuaikan role", %{conn: conn, journal: j, manager: m, reviewer: r} do
    html = conn |> log_in_user(m) |> get("/#{j.path}/dashboard/editorial") |> html_response(200)
    assert html =~ "dashboard-nav"
    assert html =~ "/#{j.path}/dashboard/issues"
    assert html =~ "View Site"

    html =
      conn
      |> log_in_user(r)
      |> get("/#{j.path}/dashboard/reviewAssignments")
      |> html_response(200)

    assert html =~ "/#{j.path}/dashboard/reviewAssignments"
    refute html =~ "/#{j.path}/dashboard/issues"
    refute html =~ "/#{j.path}/dashboard/editorial\""

    html = conn |> log_in_user(m) |> get("/#{j.path}") |> html_response(200)
    assert html =~ "/#{j.path}/dashboard/editorial"
  end
end
