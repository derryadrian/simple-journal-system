defmodule SimpleJournalSystemWeb.OjsIssueController do
  @moduledoc """
  Pengelolaan terbitan (issue): daftar, buat, ubah, terbitkan, batal terbit, dan hapus. Hanya untuk
  Admin dan Manager jurnal.
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Issues
  alias SimpleJournalSystem.Submissions.EditorDashboard

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :dashboard}
  plug :require_manager

  def index(conn, params) do
    issues = Issues.list(conn.assigns.ojs_journal.journal_id)
    {back, future} = Enum.split_with(issues, &(&1.issue.published == 1))
    view = if params["view"] == "back-issues", do: "back-issues", else: "future"

    render(conn, :index,
      page_title: "Issues - #{conn.assigns.ojs_journal_name}",
      issues: issues,
      future: future,
      back: back,
      view: view,
      shown: if(view == "future", do: future, else: back)
    )
  end

  def create(conn, params) do
    issue_params = Map.get(params, "issue", %{})

    with :ok <- check_cover(issue_params),
         {:ok, issue} <- Issues.create(conn.assigns.ojs_journal, issue_params),
         :ok <- save_cover(issue, issue_params) do
      conn |> put_flash(:info, "Issue created.") |> redirect(to: back(conn))
    else
      {:error, reason} ->
        conn |> put_flash(:error, error_message(reason)) |> redirect(to: back(conn))
    end
  end

  # Gambar sampul dari form (opsional): diperiksa sebelum issue disimpan.
  defp check_cover(%{"cover" => %Plug.Upload{path: path, filename: name}}),
    do: SimpleJournalSystem.Submissions.FileStorage.check_cover(path, name)

  defp check_cover(_params), do: :ok

  defp save_cover(issue, %{"cover" => %Plug.Upload{path: path, filename: name}}) do
    case Issues.attach_cover(issue, path, name) do
      {:ok, _path} -> :ok
      error -> error
    end
  end

  defp save_cover(_issue, _params), do: :ok

  defp error_message(:empty), do: "Enter at least a volume, number, year, or title."
  defp error_message(:invalid_volume), do: "Volume and year must be whole numbers."
  defp error_message(:invalid_year), do: "Volume and year must be whole numbers."
  defp error_message(:invalid_date), do: "Enter a valid publication date."

  defp error_message(:invalid_url_path),
    do: "The URL path may only contain letters, numbers, hyphens, and underscores."

  defp error_message(:cover_type), do: "The cover image must be a PNG, JPG, GIF, or WEBP file."
  defp error_message(:cover_size), do: "The cover image must be 2MB or smaller."
  defp error_message(:url_path_taken), do: "That URL path is already used by another issue."
  defp error_message(_), do: "Could not save the issue."

  def publish(conn, %{"issue_id" => issue_id}) do
    with {id, ""} <- Integer.parse(issue_id),
         %{} = issue <- Issues.get(conn.assigns.ojs_journal.journal_id, id),
         {:ok, _} <- Issues.publish(issue) do
      conn |> put_flash(:info, "Issue published.") |> redirect(to: back(conn))
    else
      {:error, :already_published} ->
        conn |> put_flash(:error, "That issue is already published.") |> redirect(to: back(conn))

      _ ->
        conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
    end
  end

  # Gambar sampul issue (untuk pratinjau di panel Issue Management).
  def cover(conn, %{"issue_id" => issue_id}) do
    with {id, ""} <- Integer.parse(issue_id),
         %{} <- Issues.get(conn.assigns.ojs_journal.journal_id, id),
         path when is_binary(path) <- Issues.cover_path(id),
         {:ok, absolute} <- SimpleJournalSystem.Submissions.FileStorage.absolute_path(path) do
      conn
      |> put_resp_content_type(
        SimpleJournalSystem.Submissions.FileStorage.cover_content_type(path),
        nil
      )
      |> send_file(200, absolute)
    else
      _ -> conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
    end
  end

  def unpublish(conn, %{"issue_id" => issue_id}) do
    with {id, ""} <- Integer.parse(issue_id),
         %{} = issue <- Issues.get(conn.assigns.ojs_journal.journal_id, id),
         {:ok, _} <- Issues.unpublish(issue) do
      conn
      |> put_flash(:info, "Issue unpublished.")
      |> redirect(to: back(conn) <> "?view=back-issues")
    else
      {:error, :not_published} ->
        conn |> put_flash(:error, "That issue is not published.") |> redirect(to: back(conn))

      _ ->
        conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
    end
  end

  def update(conn, %{"issue_id" => issue_id} = params) do
    journal = conn.assigns.ojs_journal

    with {id, ""} <- Integer.parse(issue_id),
         %{} = issue <- Issues.get(journal.journal_id, id) do
      issue_params = Map.get(params, "issue", %{})

      with :ok <- check_cover(issue_params),
           {:ok, _} <- Issues.update(journal, issue, issue_params),
           :ok <- save_cover(issue, issue_params) do
        conn |> put_flash(:info, "Issue updated.") |> redirect(to: back_to(conn, issue))
      else
        {:error, reason} ->
          conn
          |> put_flash(:error, error_message(reason))
          |> redirect(to: back_to(conn, issue))
      end
    else
      _ -> conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
    end
  end

  def delete(conn, %{"issue_id" => issue_id}) do
    with {id, ""} <- Integer.parse(issue_id),
         %{} = issue <- Issues.get(conn.assigns.ojs_journal.journal_id, id),
         {:ok, _} <- Issues.delete(issue) do
      conn |> put_flash(:info, "Issue deleted.") |> redirect(to: back(conn))
    else
      {:error, :published} ->
        conn
        |> put_flash(:error, "Unpublish the issue before deleting it.")
        |> redirect(to: back(conn) <> "?view=back-issues")

      _ ->
        conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
    end
  end

  defp back_to(conn, %{published: 1}), do: back(conn) <> "?view=back-issues"
  defp back_to(conn, _issue), do: back(conn)

  defp back(conn), do: "/#{conn.assigns.ojs_journal.path}/dashboard/issues"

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
