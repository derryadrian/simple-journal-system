defmodule SimpleJournalSystemWeb.OjsPublicController do
  @moduledoc """
  Halaman publik jurnal untuk pembaca: home, issue terkini, archive, issue,
  artikel, dan unduhan galley. Tidak perlu login.
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Public
  alias SimpleJournalSystem.Submissions.FileStorage

  def home(conn, params), do: current(conn, params)

  def current(conn, %{"journal_path" => path}) do
    render(conn, :issue,
      journal_path: path,
      page_title: conn.assigns.ojs_journal_name,
      heading: "Current Issue",
      page: Public.current_issue(conn.assigns.ojs_journal.journal_id)
    )
  end

  def archive(conn, %{"journal_path" => path}) do
    render(conn, :archive,
      journal_path: path,
      page_title: "Archives - #{conn.assigns.ojs_journal_name}",
      issues: Public.archive(conn.assigns.ojs_journal.journal_id)
    )
  end

  def search(conn, %{"journal_path" => path} = params) do
    query = if is_binary(params["query"]), do: String.trim(params["query"]), else: ""

    render(conn, :search,
      journal_path: path,
      page_title: "Search - #{conn.assigns.ojs_journal_name}",
      query: query,
      results: Public.search(conn.assigns.ojs_journal.journal_id, query)
    )
  end

  def issue(conn, %{"journal_path" => path, "issue_id" => id}) do
    with {issue_id, ""} <- Integer.parse(id),
         %{} = page <- Public.issue(conn.assigns.ojs_journal.journal_id, issue_id) do
      render(conn, :issue,
        journal_path: path,
        page_title: "#{page.label} - #{conn.assigns.ojs_journal_name}",
        heading: page.label,
        page: page
      )
    else
      _ -> not_found(conn)
    end
  end

  def article(conn, %{"journal_path" => path, "id" => id}) do
    with {submission_id, ""} <- Integer.parse(id),
         %{} = article <- Public.article(conn.assigns.ojs_journal.journal_id, submission_id) do
      render(conn, :article,
        journal_path: path,
        page_title: "#{article.title} - #{conn.assigns.ojs_journal_name}",
        article: article
      )
    else
      _ -> not_found(conn)
    end
  end

  def download(conn, %{"id" => id, "galley_id" => galley_id}) do
    with {submission_id, ""} <- Integer.parse(id),
         {gid, ""} <- Integer.parse(galley_id),
         {:ok, %{path: path, name: name}} <-
           Public.galley_file(conn.assigns.ojs_journal.journal_id, submission_id, gid),
         {:ok, absolute} <- FileStorage.absolute_path(path) do
      send_download(conn, {:file, absolute}, filename: name, disposition: :inline)
    else
      _ -> not_found(conn)
    end
  end

  defp not_found(conn) do
    conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found") |> halt()
  end
end
