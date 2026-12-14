defmodule SimpleJournalSystem.LandingTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Accounts.Landing
  alias SimpleJournalSystem.Journals

  defp journal! do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "land-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    journal
  end

  describe "path_for/1" do
    test "user tanpa role di jurnal mana pun ke beranda" do
      assert Landing.path_for(user_fixture()) == "/"
    end

    test "manager dan sub-editor ke Editorial, author ke My Submissions, reviewer ke Review Assignments" do
      j = journal!()

      assert Landing.path_for(journal_manager_fixture(j.journal_id)) ==
               "/#{j.path}/dashboard/editorial"

      assert Landing.path_for(sub_editor_fixture(j.journal_id)) ==
               "/#{j.path}/dashboard/editorial"

      assert Landing.path_for(author_fixture(j.journal_id)) ==
               "/#{j.path}/dashboard/mySubmissions"

      assert Landing.path_for(reviewer_fixture(j.journal_id)) ==
               "/#{j.path}/dashboard/reviewAssignments"
    end
  end

  describe "POST /users/log-in" do
    test "author masuk ke My Submissions jurnalnya", %{conn: conn} do
      j = journal!()
      author = j.journal_id |> author_fixture() |> set_password()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => author.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/#{j.path}/dashboard/mySubmissions"
    end

    test "return_to tetap diutamakan", %{conn: conn} do
      j = journal!()
      manager = j.journal_id |> journal_manager_fixture() |> set_password()

      conn =
        conn
        |> init_test_session(user_return_to: "/foo/bar")
        |> post(~p"/users/log-in", %{
          "user" => %{"email" => manager.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/foo/bar"
    end
  end
end
