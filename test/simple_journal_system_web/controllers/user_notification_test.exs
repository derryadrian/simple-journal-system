defmodule SimpleJournalSystemWeb.UserNotificationTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.NotificationPrefs

  setup do
    %{user: user_fixture()}
  end

  test "bawaan: semua peristiwa aktif dan dikirim lewat email", %{user: u} do
    prefs = NotificationPrefs.get(u.user_id)
    assert map_size(prefs) == length(NotificationPrefs.events())
    assert Enum.all?(prefs, fn {_key, p} -> p.enabled? and p.email? end)
  end

  test "form menyimpan: dimatikan, tanpa email, dan tetap aktif", %{conn: conn, user: u} do
    conn =
      conn
      |> log_in_user(u)
      |> put("/users/notifications", %{
        "notifications" => %{
          "article_submitted" => %{"enabled" => "on"},
          "discussion_added" => %{"enabled" => "on", "no_email" => "on"}
        }
      })

    assert redirected_to(conn) =~ "/users/settings"
    assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "saved"

    prefs = NotificationPrefs.get(u.user_id)
    assert %{enabled?: true, email?: true} = prefs["article_submitted"]
    assert %{enabled?: true, email?: false} = prefs["discussion_added"]
    # Tidak dicentang berarti dimatikan.
    assert %{enabled?: false, email?: false} = prefs["review_comment"]
  end

  test "menyimpan ulang menggantikan pilihan lama, bukan menumpuk", %{conn: conn, user: u} do
    conn = log_in_user(conn, u)
    put(conn, "/users/notifications", %{"notifications" => %{}})
    assert %{enabled?: false} = NotificationPrefs.get(u.user_id)["article_submitted"]

    all_on =
      Map.new(NotificationPrefs.events(), fn e -> {e.key, %{"enabled" => "on"}} end)

    put(conn, "/users/notifications", %{"notifications" => all_on})
    assert Enum.all?(NotificationPrefs.get(u.user_id), fn {_k, p} -> p.enabled? and p.email? end)
  end

  test "pilihan satu user tidak memengaruhi user lain", %{user: u} do
    other = user_fixture()
    NotificationPrefs.save(u.user_id, %{})
    assert %{enabled?: false} = NotificationPrefs.get(u.user_id)["article_submitted"]
    assert %{enabled?: true} = NotificationPrefs.get(other.user_id)["article_submitted"]

    kept = NotificationPrefs.subscribed([u, other], "article_submitted")
    assert Enum.map(kept, & &1.user_id) == [other.user_id]
  end

  test "harus login", %{conn: conn} do
    conn = put(conn, "/users/notifications", %{"notifications" => %{}})
    assert redirected_to(conn) =~ "/users/log-in"
  end
end
