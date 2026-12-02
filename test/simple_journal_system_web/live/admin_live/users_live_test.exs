defmodule SimpleJournalSystemWeb.AdminLive.UsersLiveTest do
  use SimpleJournalSystemWeb.ConnCase

  import Phoenix.LiveViewTest
  import SimpleJournalSystem.AccountsFixtures

  test "rejects non-admin user", %{conn: conn} do
    user = user_fixture()
    conn = log_in_user(conn, user)

    assert {:error, {:redirect, %{to: "/"}}} =
             live(conn, "/admin/users")
  end

  test "allows site admin to access users page", %{conn: conn} do
    admin = site_admin_fixture()
    conn = log_in_user(conn, admin)

    assert {:ok, _view, _html} = live(conn, "/admin/users")
  end
end
