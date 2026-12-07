defmodule SimpleJournalSystemWeb.OjsJournalController do
  use SimpleJournalSystemWeb, :controller

  def privacy(conn, %{"journal_path" => journal_path}) do
    render(conn, :privacy,
      journal_path: journal_path,
      page_title: "Privacy Statement - #{conn.assigns.ojs_journal_name}"
    )
  end
end
