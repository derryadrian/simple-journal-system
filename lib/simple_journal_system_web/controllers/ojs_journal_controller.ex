defmodule SimpleJournalSystemWeb.OjsJournalController do
  use SimpleJournalSystemWeb, :controller

  def privacy(conn, %{"journal_path" => journal_path}) do
    render(conn, :privacy,
      journal_path: journal_path,
      page_title: "Privacy Statement - Journal"
    )
  end
end
