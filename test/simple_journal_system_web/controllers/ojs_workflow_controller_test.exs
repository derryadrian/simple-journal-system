defmodule SimpleJournalSystemWeb.OjsWorkflowControllerTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "wf-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    author = author_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Workflow",
        "abstract" => "Abstrak <b>uji</b>"
      })

    submission =
      s.submission_id
      |> Submissions.get_submission!()
      |> Submission.submit_changeset()
      |> Repo.update!()

    %{journal: journal, author: author, submission: submission}
  end

  defp group_of(user) do
    Repo.one(
      from uug in "user_user_groups",
        where: uug.user_id == ^user.user_id,
        select: uug.user_group_id,
        limit: 1
    )
  end

  # Mengizinkan grup bekerja di tahap submission (seperti konfigurasi OJS).
  defp allow_stage(journal, user, stage_id \\ 1) do
    group_id = group_of(user)

    unless Repo.exists?(
             from s in "user_group_stage",
               where: s.user_group_id == ^group_id and s.stage_id == ^stage_id
           ) do
      Repo.insert_all("user_group_stage", [
        %{context_id: journal.journal_id, user_group_id: group_id, stage_id: stage_id}
      ])
    end

    group_id
  end

  defp wf_url(journal, submission, extra),
    do: "/#{journal.path}/dashboard/editorial/#{submission.submission_id}#{extra}"

  describe "GET /workflow/access/:id" do
    test "belum login diarahkan ke login", %{conn: conn, journal: j, submission: s} do
      conn = get(conn, "/#{j.path}/workflow/access/#{s.submission_id}")
      assert redirected_to(conn) == "/users/log-in"
    end

    test "manager diarahkan ke halaman workflow editorial", %{
      conn: conn,
      journal: j,
      submission: s
    } do
      manager = journal_manager_fixture(j.journal_id)
      conn = conn |> log_in_user(manager) |> get("/#{j.path}/workflow/access/#{s.submission_id}")

      assert redirected_to(conn) ==
               "/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}"
    end

    test "author pemilik diarahkan ke halaman workflow author", %{
      conn: conn,
      journal: j,
      author: a,
      submission: s
    } do
      conn = conn |> log_in_user(a) |> get("/#{j.path}/workflow/access/#{s.submission_id}")

      assert redirected_to(conn) ==
               "/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}"
    end

    test "author lain mendapat 404", %{conn: conn, journal: j, submission: s} do
      other = author_fixture(j.journal_id)
      conn = conn |> log_in_user(other) |> get("/#{j.path}/workflow/access/#{s.submission_id}")
      assert response(conn, 404)
    end

    test "sub-editor yang tidak ditugaskan mendapat 404", %{conn: conn, journal: j, submission: s} do
      sub = sub_editor_fixture(j.journal_id)
      conn = conn |> log_in_user(sub) |> get("/#{j.path}/workflow/access/#{s.submission_id}")
      assert response(conn, 404)
    end

    test "id bukan angka atau naskah tidak ada mendapat 404", %{conn: conn, journal: j} do
      manager = journal_manager_fixture(j.journal_id)
      conn = log_in_user(conn, manager)
      assert conn |> get("/#{j.path}/workflow/access/abc") |> response(404)
      assert conn |> get("/#{j.path}/workflow/access/999999") |> response(404)
    end

    test "draft yang belum dikirim tidak bisa dibuka editor", %{conn: conn, journal: j, author: a} do
      {:ok, %{submission: draft}} = Submissions.start_submission(a, j.journal_id)
      manager = journal_manager_fixture(j.journal_id)

      conn =
        conn |> log_in_user(manager) |> get("/#{j.path}/workflow/access/#{draft.submission_id}")

      assert response(conn, 404)
    end
  end

  describe "halaman workflow" do
    test "manager melihat judul, abstrak (teks biasa), dan form assign", %{
      conn: conn,
      journal: j,
      submission: s
    } do
      manager = journal_manager_fixture(j.journal_id)

      html =
        conn
        |> log_in_user(manager)
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "Naskah Workflow"
      assert html =~ "Abstrak uji"
      refute html =~ "<b>uji"
      assert html =~ "assign-form"
      assert html =~ "Needs editor"
    end

    test "author melihat naskahnya tanpa form assign", %{
      conn: conn,
      journal: j,
      author: a,
      submission: s
    } do
      html =
        conn
        |> log_in_user(a)
        |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "Naskah Workflow"
      refute html =~ "assign-form"
    end
  end

  describe "penugasan editor" do
    test "manager menugaskan sub-editor, lalu status Needs editor hilang", %{
      conn: conn,
      journal: j,
      submission: s
    } do
      manager = journal_manager_fixture(j.journal_id)
      sub = sub_editor_fixture(j.journal_id)
      group_id = allow_stage(j, sub)

      conn =
        conn
        |> log_in_user(manager)
        |> post(wf_url(j, s, "/participants"), %{"assignee" => "#{sub.user_id}:#{group_id}"})

      assert redirected_to(conn) ==
               "/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}"

      assert Repo.exists?(
               from sa in StageAssignment,
                 where: sa.submission_id == ^s.submission_id and sa.user_id == ^sub.user_id
             )

      html =
        conn
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      refute html =~ "Needs editor"
    end

    test "sub-editor yang ditugaskan bisa membuka naskah tetapi tidak bisa menugaskan", %{
      conn: conn,
      journal: j,
      submission: s
    } do
      manager = journal_manager_fixture(j.journal_id)
      sub = sub_editor_fixture(j.journal_id)
      group_id = allow_stage(j, sub)
      assert :ok = Submissions.Workflow.assign(s, sub.user_id, group_id)

      conn = log_in_user(conn, sub)
      conn = get(conn, "/#{j.path}/workflow/access/#{s.submission_id}")
      assert redirected_to(conn) =~ "workflowSubmissionId=#{s.submission_id}"

      other = sub_editor_fixture(j.journal_id)
      other_group = allow_stage(j, other)

      conn =
        post(conn, wf_url(j, s, "/participants"), %{
          "assignee" => "#{other.user_id}:#{other_group}"
        })

      assert response(conn, 403)
      refute Repo.exists?(from sa in StageAssignment, where: sa.user_id == ^other.user_id)
      assert manager
    end

    test "tidak bisa menugaskan dua kali", %{conn: conn, journal: j, submission: s} do
      manager = journal_manager_fixture(j.journal_id)
      sub = sub_editor_fixture(j.journal_id)
      group_id = allow_stage(j, sub)
      assert :ok = Submissions.Workflow.assign(s, sub.user_id, group_id)

      conn =
        conn
        |> log_in_user(manager)
        |> post(wf_url(j, s, "/participants"), %{"assignee" => "#{sub.user_id}:#{group_id}"})

      assert redirected_to(conn)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "already assigned"

      assert 1 ==
               Repo.aggregate(
                 from(sa in StageAssignment, where: sa.user_id == ^sub.user_id),
                 :count
               )
    end

    test "grup yang tidak boleh bekerja di tahap ini ditolak", %{
      conn: conn,
      journal: j,
      submission: s
    } do
      manager = journal_manager_fixture(j.journal_id)
      sub = sub_editor_fixture(j.journal_id)
      group_id = group_of(sub)

      Repo.delete_all(from g in "user_group_stage", where: g.user_group_id == ^group_id)

      conn =
        conn
        |> log_in_user(manager)
        |> post(wf_url(j, s, "/participants"), %{"assignee" => "#{sub.user_id}:#{group_id}"})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Could not assign"
      refute Repo.exists?(from sa in StageAssignment, where: sa.user_id == ^sub.user_id)
    end

    test "grup author tidak bisa dipakai untuk penugasan", %{
      conn: conn,
      journal: j,
      author: a,
      submission: s
    } do
      manager = journal_manager_fixture(j.journal_id)
      group_id = group_of(a)

      conn =
        conn
        |> log_in_user(manager)
        |> post(wf_url(j, s, "/participants"), %{"assignee" => "#{a.user_id}:#{group_id}"})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Could not assign"
    end

    test "masukan asal-asalan tidak membuat galat", %{conn: conn, journal: j, submission: s} do
      manager = journal_manager_fixture(j.journal_id)
      conn = log_in_user(conn, manager)

      for bad <- ["", "abc", "1", "1:x", "1:2:3"] do
        c = post(conn, wf_url(j, s, "/participants"), %{"assignee" => bad})
        assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "Could not assign"
      end
    end

    test "manager mencabut penugasan editor", %{conn: conn, journal: j, submission: s} do
      manager = journal_manager_fixture(j.journal_id)
      sub = sub_editor_fixture(j.journal_id)
      group_id = allow_stage(j, sub)
      assert :ok = Submissions.Workflow.assign(s, sub.user_id, group_id)

      assignment =
        Repo.one!(from sa in StageAssignment, where: sa.user_id == ^sub.user_id)

      conn =
        conn
        |> log_in_user(manager)
        |> delete(wf_url(j, s, "/participants/#{assignment.stage_assignment_id}"))

      assert redirected_to(conn)
      refute Repo.exists?(from sa in StageAssignment, where: sa.user_id == ^sub.user_id)
    end

    test "penugasan author tidak bisa dicabut dari sini", %{
      conn: conn,
      journal: j,
      author: a,
      submission: s
    } do
      manager = journal_manager_fixture(j.journal_id)

      author_assignment =
        Repo.one!(
          from sa in StageAssignment,
            where: sa.user_id == ^a.user_id and sa.submission_id == ^s.submission_id
        )

      conn =
        conn
        |> log_in_user(manager)
        |> delete(wf_url(j, s, "/participants/#{author_assignment.stage_assignment_id}"))

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Could not remove"
      assert Repo.get(StageAssignment, author_assignment.stage_assignment_id)
    end

    test "manager jurnal lain tidak bisa menugaskan", %{conn: conn, journal: j, submission: s} do
      {:ok, other_journal} =
        Journals.create_journal(%{
          path: "wf-other-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      outsider = journal_manager_fixture(other_journal.journal_id)
      sub = sub_editor_fixture(j.journal_id)
      group_id = allow_stage(j, sub)

      conn =
        conn
        |> log_in_user(outsider)
        |> post("/#{other_journal.path}/dashboard/editorial/#{s.submission_id}/participants", %{
          "assignee" => "#{sub.user_id}:#{group_id}"
        })

      assert response(conn, 404)
    end
  end
end
