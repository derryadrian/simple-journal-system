defmodule SimpleJournalSystemWeb.OjsJournalController do
  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Journals

  def privacy(conn, %{"journal_path" => journal_path}) do
    render(conn, :privacy,
      journal_path: journal_path,
      page_title: "Privacy Statement - #{conn.assigns.ojs_journal_name}"
    )
  end

  def about(conn, params), do: info_page(conn, params, :about, "About the Journal")

  def submissions(conn, params), do: info_page(conn, params, :submissions, "Submissions")

  def editorial_masthead(conn, params),
    do: info_page(conn, params, :editorial_masthead, "Editorial Masthead")

  def contact(conn, params), do: info_page(conn, params, :contact, "Contact")

  # Halaman informasi jurnal (tema anjay). Isinya dari pengaturan jurnal (journal_settings);
  # yang kosong ditampilkan sebagai "Not specified".
  defp info_page(conn, %{"journal_path" => journal_path}, template, title) do
    journal = conn.assigns.ojs_journal

    render(conn, template,
      journal_path: journal_path,
      page_title: "#{title} - #{conn.assigns.ojs_journal_name}",
      description: Journals.get_localized_setting(journal, "description"),
      publisher: Journals.get_localized_setting(journal, "publisherInstitution"),
      editor: Journals.get_localized_setting(journal, "contactName"),
      issn: Journals.get_localized_setting(journal, "onlineIssn")
    )
  end
end
