defmodule SimpleJournalSystemWeb.UserNotificationController do
  @moduledoc "Menyimpan pilihan notifikasi dari tab Notifications di profil."

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.NotificationPrefs

  def update(conn, params) do
    user = conn.assigns.current_scope.user
    NotificationPrefs.save(user.user_id, Map.get(params, "notifications", %{}))

    conn
    |> put_flash(:info, "Notification settings saved.")
    |> redirect(to: ~p"/users/settings?tab=notifications")
  end
end
