defmodule SimpleJournalSystemWeb.OjsDecisionsTest do
  use SimpleJournalSystemWeb.ConnCase, async: false

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    Application.put_env(:simple_journal_system, :upload_dir, tmp_dir)

    {:ok, journal} =
      Journals.create_journal(%{
        path: "dec-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    author = author_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Keputusan",
        "abstract" => "abs"
      })

    submission =
      s.submission_id
      |> Submissions.get_submission!()
      |> Submission.submit_changeset()
      |> Repo.update!()

    # file naskah langsung lewat database (tanpa upload) agar test ringkas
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
        setting_value: "berkas.pdf"
      }
    ])

    %{
      journal: journal,
      author: author,
      submission: submission,
      manager: journal_manager_fixture(journal.journal_id),
      sf: sf
    }
  end

  defp post_decision(conn, journal, submission, user, params) do
    conn
    |> log_in_user(user)
    |> post(
      "/#{journal.path}/dashboard/editorial/#{submission.submission_id}/decisions",
      params
    )
  end

  defp reload(s), do: Repo.get!(Submission, s.submission_id)

  test "Send for Review: pindah ke Review, buat round 1, salin file, catat keputusan", ctx do
    %{conn: conn, journal: j, submission: s, manager: m, sf: sf} = ctx

    conn =
      post_decision(conn, j, s, m, %{
        "decision" => "send_to_review",
        "file_ids" => ["#{sf.submission_file_id}"]
      })

    assert redirected_to(conn) =~ "workflowSubmissionId=#{s.submission_id}"
    assert reload(s).stage_id == 3

    round = Repo.one!(from r in ReviewRound, where: r.submission_id == ^s.submission_id)
    assert round.round == 1
    assert round.stage_id == 3
    assert round.status == 6

    # file asli tetap, salinan masuk tahap review dan terhubung ke round
    assert Repo.exists?(
             from f in SubmissionFile,
               where: f.submission_id == ^s.submission_id and f.file_stage == 2
           )

    copy =
      Repo.one!(
        from f in SubmissionFile, where: f.submission_id == ^s.submission_id and f.file_stage == 4
      )

    assert copy.source_submission_file_id == sf.submission_file_id
    assert copy.file_id == sf.file_id

    assert Repo.exists?(
             from rf in "review_round_files",
               where:
                 rf.review_round_id == ^round.review_round_id and
                   rf.submission_file_id == ^copy.submission_file_id
           )

    assert Repo.one(
             from sfs in "submission_file_settings",
               where:
                 sfs.submission_file_id == ^copy.submission_file_id and sfs.setting_name == "name",
               select: sfs.setting_value
           ) == "berkas.pdf"

    assert Repo.exists?(
             from d in "edit_decisions",
               where:
                 d.submission_id == ^s.submission_id and d.decision == 3 and
                   d.editor_id == ^m.user_id
           )

    assert Repo.exists?(
             from l in "event_log",
               where: l.assoc_id == ^s.submission_id and l.event_type == 805_306_371
           )
  end

  test "halaman workflow tahap review menampilkan round dan file review", ctx do
    %{conn: conn, journal: j, submission: s, manager: m, sf: sf} = ctx

    post_decision(conn, j, s, m, %{
      "decision" => "send_to_review",
      "file_ids" => ["#{sf.submission_file_id}"]
    })

    html =
      build_conn()
      |> log_in_user(m)
      |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
      |> html_response(200)

    assert html =~ "Review Round 1"
    assert html =~ "Pending Reviewers"
    assert html =~ "wf-review-files"
    refute html =~ "decision-send_to_review"
  end

  test "Accept and Skip Review: pindah ke Copyediting dan salin file sebagai file copyediting",
       ctx do
    %{conn: conn, journal: j, submission: s, manager: m, sf: sf} = ctx

    post_decision(conn, j, s, m, %{
      "decision" => "skip_review",
      "file_ids" => ["#{sf.submission_file_id}"]
    })

    assert reload(s).stage_id == 4
    refute Repo.exists?(from r in ReviewRound, where: r.submission_id == ^s.submission_id)

    assert Repo.exists?(
             from f in SubmissionFile,
               where: f.submission_id == ^s.submission_id and f.file_stage == 6
           )

    assert Repo.exists?(
             from d in "edit_decisions",
               where: d.submission_id == ^s.submission_id and d.decision == 17
           )
  end

  test "Decline lalu Reverse Decline", ctx do
    %{conn: conn, journal: j, submission: s, manager: m} = ctx

    post_decision(conn, j, s, m, %{"decision" => "decline"})
    assert reload(s).status == 4
    assert reload(s).stage_id == 1

    assert Repo.exists?(
             from d in "edit_decisions",
               where: d.submission_id == ^s.submission_id and d.decision == 8
           )

    post_decision(build_conn(), j, s, m, %{"decision" => "revert_decline"})
    assert reload(s).status == 1

    assert Repo.exists?(
             from d in "edit_decisions",
               where: d.submission_id == ^s.submission_id and d.decision == 16
           )
  end

  test "file milik naskah lain tidak ikut dipromosikan", ctx do
    %{conn: conn, journal: j, submission: s, manager: m, author: a} = ctx
    {:ok, %{submission: other}} = Submissions.start_submission(a, j.journal_id)

    {:ok, file} =
      Repo.insert(
        %SimpleJournalSystem.Submissions.File{path: "z.pdf", mimetype: "application/pdf"},
        returning: true
      )

    foreign =
      Repo.insert!(%SubmissionFile{
        submission_id: other.submission_id,
        file_id: file.file_id,
        file_stage: 2,
        created_at: ~N[2026-01-01 00:00:00],
        updated_at: ~N[2026-01-01 00:00:00]
      })

    post_decision(conn, j, s, m, %{
      "decision" => "send_to_review",
      "file_ids" => ["#{foreign.submission_file_id}", "abc"]
    })

    assert reload(s).stage_id == 3
    refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 4)
  end

  test "keputusan tidak tersedia ditolak dan tidak mengubah apa pun", ctx do
    %{conn: conn, journal: j, submission: s, manager: m} = ctx

    conn = post_decision(conn, j, s, m, %{"decision" => "hapus_semua"})
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "not available"
    assert reload(s).stage_id == 1

    # tidak bisa dua kali: setelah send_to_review, skip_review tidak tersedia lagi
    post_decision(build_conn(), j, s, m, %{"decision" => "send_to_review"})
    c = post_decision(build_conn(), j, s, m, %{"decision" => "skip_review"})
    assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "not available"
    assert reload(s).stage_id == 3

    assert 1 ==
             Repo.aggregate(
               from(d in "edit_decisions", where: d.submission_id == ^s.submission_id),
               :count
             )
  end

  test "author dan sub-editor tak ditugaskan tidak bisa memutuskan", ctx do
    %{conn: conn, journal: j, submission: s, author: a} = ctx

    assert conn |> post_decision(j, s, a, %{"decision" => "decline"}) |> response(403)

    sub = sub_editor_fixture(j.journal_id)
    c = post_decision(build_conn(), j, s, sub, %{"decision" => "decline"})
    assert response(c, 404)
    assert reload(s).status == 1
  end

  test "sub-editor ditugaskan boleh memutuskan; recommend-only tidak", ctx do
    %{journal: j, submission: s} = ctx
    sub = sub_editor_fixture(j.journal_id)

    group_id =
      Repo.one(
        from u in "user_user_groups",
          where: u.user_id == ^sub.user_id,
          select: u.user_group_id,
          limit: 1
      )

    Repo.insert_all("user_group_stage", [
      %{context_id: j.journal_id, user_group_id: group_id, stage_id: 1}
    ])

    assert :ok = Submissions.Workflow.assign(s, sub.user_id, group_id)

    assert Decisions.can_decide?(s, sub, false)

    Repo.update_all(
      from(sa in SimpleJournalSystem.Submissions.StageAssignment,
        where: sa.user_id == ^sub.user_id
      ),
      set: [recommend_only: 1]
    )

    refute Decisions.can_decide?(s, sub, false)
  end

  test "halaman workflow menampilkan tombol keputusan untuk manager, bukan untuk author", ctx do
    %{conn: conn, journal: j, submission: s, manager: m, author: a} = ctx

    html =
      conn
      |> log_in_user(m)
      |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
      |> html_response(200)

    assert html =~ "decision-send_to_review"
    assert html =~ "decision-skip_review"
    assert html =~ "decision-decline"

    html =
      build_conn()
      |> log_in_user(a)
      |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
      |> html_response(200)

    refute html =~ "wf-decisions"
  end
end
