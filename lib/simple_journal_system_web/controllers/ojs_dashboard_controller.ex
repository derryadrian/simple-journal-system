defmodule SimpleJournalSystemWeb.OjsDashboardController do
  @moduledoc """
  Dashboard OJS di `/:journal_path/dashboard/...`.

  Saat ini baru halaman "My Submissions" untuk author.
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Submissions.AuthorDashboard

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :dashboard}

  def my_submissions(conn, params) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    if AuthorDashboard.author?(user.user_id, journal.journal_id) do
      current_view = AuthorDashboard.normalize_view(params["currentViewId"])

      render(conn, :my_submissions,
        page_title: "My Submissions - #{conn.assigns.ojs_journal_name}",
        views: AuthorDashboard.views(),
        counts: AuthorDashboard.counts(user.user_id, journal.journal_id),
        current_view: current_view,
        submissions: AuthorDashboard.list(user.user_id, journal.journal_id, current_view)
      )
    else
      conn
      |> put_status(:forbidden)
      |> put_resp_content_type("text/plain")
      |> send_resp(403, "Forbidden")
    end
  end
end
