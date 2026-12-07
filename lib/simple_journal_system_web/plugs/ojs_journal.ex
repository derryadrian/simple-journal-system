defmodule SimpleJournalSystemWeb.Plugs.OjsJournal do
  @moduledoc """
  Untuk halaman OJS di bawah `/:journal_path/...`.

  Mencari jurnal aktif berdasarkan `journal_path` di database. Kalau tidak ada
  (atau nonaktif), jawabannya 404 seperti OJS asli. Kalau ada, jurnalnya dipasang
  di `conn.assigns`:

    * `:ojs_journal` - struct `Journal`
    * `:ojs_journal_name` - nama jurnal untuk ditampilkan
  """

  @behaviour Plug

  import Plug.Conn

  alias SimpleJournalSystem.Journals

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case Journals.get_enabled_journal_by_path(conn.path_params["journal_path"]) do
      nil ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(404, "Not Found")
        |> halt()

      journal ->
        conn
        |> assign(:ojs_journal, journal)
        |> assign(:ojs_journal_name, Journals.get_journal_name(journal))
    end
  end
end
