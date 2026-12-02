defmodule SimpleJournalSystemWeb.EditorLiveTest do
  use SimpleJournalSystemWeb.ConnCase

  import Phoenix.LiveViewTest
  import Ecto.Query

  import SimpleJournalSystem.AccountsFixtures,
    only: [journal_manager_fixture: 1]

  import SimpleJournalSystem.SubmissionsFixtures,
    only: [submission_fixture: 1]

  alias SimpleJournalSystem.Accounts.UserGroupStage
  alias SimpleJournalSystem.Accounts.UserUserGroup
  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.Submission

  setup %{conn: conn} do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "editor-live-#{System.unique_integer([:positive])}",
        primary_locale: "id"
      })

    manager = journal_manager_fixture(journal.journal_id)

    membership =
      Repo.get_by!(UserUserGroup, user_id: manager.user_id)

    Repo.insert!(
      UserGroupStage.changeset(%UserGroupStage{}, %{
        context_id: journal.journal_id,
        user_group_id: membership.user_group_id,
        stage_id: 1
      })
    )

    submission = submission_fixture(%{context_id: journal.journal_id})

    Repo.update_all(
      from(s in Submission, where: s.submission_id == ^submission.submission_id),
      set: [
        date_submitted: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
        submission_progress: ""
      ]
    )

    conn = log_in_user(conn, manager)

    %{
      conn: conn,
      journal: journal,
      submission: submission
    }
  end

  test "manager can open the editor dashboard", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/editor")

    assert html =~ "Editor Dashboard"
    assert html =~ "Submissions"
  end

  test "manager can see submitted manuscripts in an authorized stage", %{
    conn: conn,
    submission: submission
  } do
    {:ok, _view, html} = live(conn, "/editor")

    assert html =~ to_string(submission.submission_id)
  end

  test "manager only sees journals they are assigned to", %{
    conn: conn,
    journal: journal
  } do
    {:ok, other_journal} =
      Journals.create_journal(%{
        path: "other-editor-#{System.unique_integer([:positive])}",
        primary_locale: "id"
      })

    {:ok, _view, html} = live(conn, "/editor")

    assert html =~ journal.path
    refute html =~ other_journal.path
  end

  test "manager can select an authorized journal through URL", %{
    conn: conn,
    journal: journal
  } do
    {:ok, view, _html} = live(conn, "/editor")

    view
    |> element("form")
    |> render_change(%{"journal_id" => to_string(journal.journal_id)})

    assert_patch(view, "/editor?journal_id=#{journal.journal_id}")
  end

  test "site admin can see all enabled journals" do
    admin = SimpleJournalSystem.AccountsFixtures.site_admin_fixture()

    {:ok, journal_one} =
      Journals.create_journal(%{
        path: "admin-editor-one-#{System.unique_integer([:positive])}",
        primary_locale: "id"
      })

    {:ok, journal_two} =
      Journals.create_journal(%{
        path: "admin-editor-two-#{System.unique_integer([:positive])}",
        primary_locale: "id"
      })

    conn =
      Phoenix.ConnTest.build_conn()
      |> log_in_user(admin)

    {:ok, _view, html} = live(conn, "/editor")

    assert html =~ journal_one.path
    assert html =~ journal_two.path
  end

  test "author cannot open the editor dashboard", %{journal: journal} do
    author = SimpleJournalSystem.AccountsFixtures.author_fixture(journal.journal_id)

    conn =
      Phoenix.ConnTest.build_conn()
      |> log_in_user(author)

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, "/editor")
  end
end
