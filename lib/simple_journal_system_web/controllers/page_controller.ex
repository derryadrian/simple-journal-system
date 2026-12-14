defmodule SimpleJournalSystemWeb.PageController do
  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Journals

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :site}
  plug :put_layout, false

  def home(conn, _params) do
    # Daftar jurnal di halaman utama: semua jurnal aktif, dengan nama dan alamatnya.
    journals =
      Enum.map(Journals.list_enabled_journals(), fn j ->
        %{
          path: j.path,
          name: Journals.get_journal_name(j),
          description: Journals.get_localized_setting(j, "description") || ""
        }
      end)

    render(conn, :home,
      page_title: "Open Journal Systems",
      journals: journals
    )
  end
end
