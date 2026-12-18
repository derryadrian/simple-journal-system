defmodule SimpleJournalSystemWeb.AdminExportTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Accounts

  test "ekspor CSV memakai filter dari query", %{conn: conn} do
    admin = site_admin_fixture()
    tag = "zzexp#{System.unique_integer([:positive])}"
    blocked = user_fixture(%{username: "#{tag}b"})
    active = user_fixture(%{username: "#{tag}a"})
    {:ok, _} = Accounts.reject_user(blocked.user_id, "Spam", admin.user_id)

    body =
      conn
      |> log_in_user(admin)
      |> get("/admin/users/export", %{"search" => tag, "disabled" => "true"})
      |> response(200)

    assert body =~ blocked.email
    refute body =~ active.email
  end

  test "pindah jurnal dengan id yang bukan angka tidak membuat server error", %{conn: conn} do
    conn = conn |> log_in_user(user_fixture()) |> get("/journal/switch/abc")
    assert redirected_to(conn) == "/"
  end
end
