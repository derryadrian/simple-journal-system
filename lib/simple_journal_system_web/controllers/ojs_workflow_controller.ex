defmodule SimpleJournalSystemWeb.OjsWorkflowController do
  @moduledoc """
  Pintu masuk halaman workflow naskah dan penugasan editor.

  Halaman workflow sendiri ditampilkan oleh `OjsDashboardController`
  (`?workflowSubmissionId=ID`). Menugaskan dan mencabut editor hanya boleh
  oleh Admin dan Manager.
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Submissions.Workflow

  # /workflow/access/:id -> halaman workflow sesuai peran user.
  def access(conn, %{"id" => id}) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{mode: mode}} <- Workflow.access(journal, user, submission_id) do
      page = if mode == :editor, do: "editorial", else: "mySubmissions"

      redirect(conn,
        to: "/#{journal.path}/dashboard/#{page}?workflowSubmissionId=#{submission_id}"
      )
    else
      _ -> not_found(conn)
    end
  end

  def assign(conn, %{"id" => id} = params) do
    with_manager(conn, id, fn submission, back ->
      with [uid, gid] <- String.split(to_string(params["assignee"]), ":"),
           {user_id, ""} <- Integer.parse(uid),
           {group_id, ""} <- Integer.parse(gid),
           :ok <- Workflow.assign(submission, user_id, group_id) do
        conn |> put_flash(:info, "Editor assigned.") |> redirect(to: back)
      else
        {:error, :already_assigned} ->
          conn |> put_flash(:error, "That user is already assigned.") |> redirect(to: back)

        _ ->
          conn |> put_flash(:error, "Could not assign that user.") |> redirect(to: back)
      end
    end)
  end

  def unassign(conn, %{"id" => id, "assignment_id" => assignment_id}) do
    with_manager(conn, id, fn submission, back ->
      with {aid, ""} <- Integer.parse(assignment_id),
           :ok <- Workflow.unassign(submission, aid) do
        conn |> put_flash(:info, "Participant removed.") |> redirect(to: back)
      else
        _ -> conn |> put_flash(:error, "Could not remove that participant.") |> redirect(to: back)
      end
    end)
  end

  defp with_manager(conn, id, fun) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{submission: submission, manage?: manage?}} <-
           Workflow.access(journal, user, submission_id) do
      if manage? do
        fun.(
          submission,
          "/#{journal.path}/dashboard/editorial?workflowSubmissionId=#{submission_id}"
        )
      else
        conn |> put_resp_content_type("text/plain") |> send_resp(403, "Forbidden")
      end
    else
      _ -> not_found(conn)
    end
  end

  defp not_found(conn) do
    conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
  end
end
