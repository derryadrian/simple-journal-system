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
      edit_id: parse_id(params["edit"]),
      shown: if(view == "future", do: future, else: back)
    )
  end

  defp parse_id(value) do
    case Integer.parse(to_string(value || "")) do
      {id, ""} -> id
      _ -> nil
    end
  end

  def create(conn, params) do
    case Issues.create(conn.assigns.ojs_journal, Map.get(params, "issue", %{})) do
      {:ok, _issue} ->
        conn |> put_flash(:info, "Issue created.") |> redirect(to: back(conn))

      {:error, :empty} ->
        conn
        |> put_flash(:error, "Enter at least a volume, number, year, or title.")
        |> redirect(to: back(conn))

      {:error, reason} when reason in [:invalid_volume, :invalid_year] ->
        conn
        |> put_flash(:error, "Volume and year must be whole numbers.")
        |> redirect(to: back(conn))

      {:error, _} ->
        conn |> put_flash(:error, "Could not create the issue.") |> redirect(to: back(conn))
    end
  end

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
      case Issues.update(journal, issue, Map.get(params, "issue", %{})) do
        {:ok, _} ->
          conn |> put_flash(:info, "Issue updated.") |> redirect(to: back_to(conn, issue))

        {:error, :empty} ->
          conn
          |> put_flash(:error, "Enter at least a volume, number, year, or title.")
          |> redirect(to: back_to(conn, issue))

        {:error, _} ->
          conn
          |> put_flash(:error, "Volume and year must be whole numbers.")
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
