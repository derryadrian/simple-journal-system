defmodule SimpleJournalSystemWeb.OjsDashboardController do
  @moduledoc """
  Dashboard OJS di `/:journal_path/dashboard/...`.

  Halaman yang ada: "My Submissions" (author) dan "Editorial" (admin, manager,
  sub-editor, assistant).
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Submissions.EditorDashboard
  alias SimpleJournalSystem.Submissions.Workflow

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :dashboard}

  def my_submissions(conn, %{"workflowSubmissionId" => id} = params) do
    render_workflow(conn, id, params)
  end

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

  def editorial(conn, %{"workflowSubmissionId" => id} = params) do
    render_workflow(conn, id, params)
  end

  def editorial(conn, params) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal
    roles = EditorDashboard.roles(user.user_id, journal.journal_id)

    if EditorDashboard.editorial?(roles) do
      current_view = EditorDashboard.normalize_view(params["currentViewId"], roles)

      render(conn, :editorial,
        page_title: "Editorial Dashboard - #{conn.assigns.ojs_journal_name}",
        views: EditorDashboard.views(roles),
        counts: EditorDashboard.counts(user.user_id, journal.journal_id, roles),
        current_view: current_view,
        q: params["q"] || "",
        stage: params["stage"] || "",
        sort: params["sort"] || "id_desc",
        submissions:
          user.user_id
          |> EditorDashboard.list(journal.journal_id, roles, current_view)
          |> EditorDashboard.refine(
            q: params["q"],
            stage: params["stage"],
            sort: params["sort"]
          )
      )
    else
      conn
      |> put_status(:forbidden)
      |> put_resp_content_type("text/plain")
      |> send_resp(403, "Forbidden")
    end
  end

  # Halaman workflow satu naskah. Naskah yang tidak ada atau bukan hak user -> 404.
  defp render_workflow(conn, id, _params) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, access} <- Workflow.access(journal, user, submission_id) do
      data = Workflow.load(access, user)

      render(conn, :workflow,
        page_title: "Workflow ##{submission_id} - #{conn.assigns.ojs_journal_name}",
        data: data,
        mode: access.mode,
        manage?: access.manage?
      )
    else
      _ ->
        conn
        |> put_status(:not_found)
        |> put_resp_content_type("text/plain")
        |> send_resp(404, "Not Found")
    end
  end
end
