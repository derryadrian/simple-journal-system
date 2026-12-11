defmodule SimpleJournalSystemWeb.OjsSettingsController do
  @moduledoc """
  Pengaturan jurnal (nama, singkatan, deskripsi, penerbit, kontak, ISSN).
  Hanya untuk Admin dan Manager jurnal. Isinya dipakai halaman About, Contact,
  dan Masthead.
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Submissions.EditorDashboard

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :dashboard}
  plug :require_manager

  def show(conn, _params) do
    journal = conn.assigns.ojs_journal
    render_form(conn, Journals.settings_form(journal), %{})
  end

  def update(conn, params) do
    journal = conn.assigns.ojs_journal
    input = Map.get(params, "settings", %{})

    case Journals.save_settings(journal, input) do
      {:ok, _} ->
        conn
        |> put_flash(:info, "Settings saved.")
        |> redirect(to: "/#{journal.path}/dashboard/settings")

      {:error, errors} ->
        conn
        |> put_flash(:error, "Please fix the highlighted fields.")
        |> render_form(Map.merge(Journals.settings_form(journal), input), errors)
    end
  end

  defp render_form(conn, values, errors) do
    render(conn, :show,
      page_title: "Settings - #{conn.assigns.ojs_journal_name}",
      values: values,
      errors: errors
    )
  end

  defp require_manager(conn, _opts) do
    user = conn.assigns.current_scope.user
    roles = EditorDashboard.roles(user.user_id, conn.assigns.ojs_journal.journal_id)

    if EditorDashboard.unassigned_access?(roles) do
      conn
    else
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(403, "Forbidden")
      |> halt()
    end
  end
end
