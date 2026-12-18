defmodule SimpleJournalSystemWeb.OjsWorkflowController do
  @moduledoc """
  Pintu masuk halaman workflow naskah dan penugasan editor.

  Halaman workflow sendiri ditampilkan oleh `OjsDashboardController`
  (`?workflowSubmissionId=ID`). Menugaskan dan mencabut editor hanya boleh
  oleh Admin dan Manager.
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Notifications
  alias SimpleJournalSystem.Reviews.Assignments, as: ReviewerAssignments
  alias SimpleJournalSystem.Reviews.Revisions
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Copyediting
  alias SimpleJournalSystem.Submissions.Discussions
  alias SimpleJournalSystem.Submissions.Metadata
  alias SimpleJournalSystem.Submissions.Publishing
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.FileStorage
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

  # --- Diskusi (queries) ----------------------------------------------------------
  # Editor maupun author naskah boleh membuat dan membalas diskusi.

  def add_discussion(conn, %{"id" => id} = params) do
    with_participant(conn, id, fn submission, user, _see_all?, back ->
      case Discussions.create(submission, user, params) do
        {:ok, query_id} ->
          Notifications.discussion(submission, conn.assigns.ojs_journal, query_id, user, :new)
          conn |> put_flash(:info, "Discussion added.") |> redirect(to: back)

        {:error, reason} ->
          conn |> put_flash(:error, discussion_error(reason)) |> redirect(to: back)
      end
    end)
  end

  def reply_discussion(conn, %{"id" => id, "query_id" => query_id} = params) do
    with_participant(conn, id, fn submission, user, see_all?, back ->
      with {qid, ""} <- Integer.parse(query_id),
           {:ok, _} <- Discussions.reply(submission, qid, user, see_all?, params["contents"]) do
        Notifications.discussion(submission, conn.assigns.ojs_journal, qid, user, :reply)
        conn |> put_flash(:info, "Reply posted.") |> redirect(to: back)
      else
        {:error, reason} ->
          conn |> put_flash(:error, discussion_error(reason)) |> redirect(to: back)

        _ ->
          not_found(conn)
      end
    end)
  end

  defp with_participant(conn, id, fun) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{submission: submission, mode: mode, manage?: manage?}} <-
           Workflow.access(journal, user, submission_id) do
      base = if mode == :editor, do: "editorial", else: "mySubmissions"

      fun.(
        submission,
        user,
        manage?,
        "/#{journal.path}/dashboard/#{base}?workflowSubmissionId=#{submission_id}"
      )
    else
      _ -> not_found(conn)
    end
  end

  defp discussion_error(:no_title), do: "Please enter a subject."
  defp discussion_error(:no_contents), do: "Please enter a message."
  defp discussion_error(:no_participants), do: "Please select at least one participant."
  defp discussion_error(:closed), do: "This discussion is closed."
  defp discussion_error(_), do: "That discussion was not found."

  # --- Production: galley, issue, jadwal dan terbit -------------------------------

  def add_galley(conn, %{"id" => id} = params) do
    with_decider(conn, id, fn submission, _user, back ->
      case Publishing.add_galley(submission, params["label"], params["submission_file_id"]) do
        {:ok, _} -> conn |> put_flash(:info, "Galley added.") |> redirect(to: back)
        {:error, reason} -> conn |> put_flash(:error, galley_error(reason)) |> redirect(to: back)
      end
    end)
  end

  # --- Metadata: judul, abstrak, kontributor (Publication tab) ---------------------

  def update_metadata(conn, %{"id" => id} = params) do
    with_decider(conn, id, fn submission, user, back ->
      case Metadata.update(submission, user, params) do
        {:ok, _} ->
          conn |> put_flash(:info, "Metadata saved.") |> redirect(to: back)

        {:error, reason} ->
          conn |> put_flash(:error, metadata_error(reason)) |> redirect(to: back)
      end
    end)
  end

  def save_contributor(conn, %{"id" => id} = params) do
    with_metadata(conn, id, fn submission, back ->
      author_id = parse_ids([params["contributor_id"] || ""]) |> List.first()

      case Contributors.save(submission, author_id, Map.get(params, "contributor", %{})) do
        {:ok, _} ->
          conn |> put_flash(:info, "Contributor saved.") |> redirect(to: back)

        {:error, errors} when is_map(errors) ->
          msg = errors |> Map.values() |> List.flatten() |> Enum.join(" ")
          conn |> put_flash(:error, "Contributor not saved. #{msg}") |> redirect(to: back)

        {:error, _} ->
          conn |> put_flash(:error, "Contributor not found.") |> redirect(to: back)
      end
    end)
  end

  def delete_contributor(conn, %{"id" => id, "author_id" => author_id}) do
    with_metadata(conn, id, fn submission, back ->
      case Contributors.delete(submission, List.first(parse_ids([author_id]))) do
        :ok ->
          conn |> put_flash(:info, "Contributor removed.") |> redirect(to: back)

        {:error, :primary_contact} ->
          conn
          |> put_flash(:error, "Make another contributor the primary contact first.")
          |> redirect(to: back)

        {:error, _} ->
          conn |> put_flash(:error, "Contributor not found.") |> redirect(to: back)
      end
    end)
  end

  def primary_contributor(conn, %{"id" => id, "author_id" => author_id}) do
    with_metadata(conn, id, fn submission, back ->
      case Contributors.make_primary(submission, List.first(parse_ids([author_id]))) do
        :ok -> conn |> put_flash(:info, "Primary contact changed.") |> redirect(to: back)
        _ -> conn |> put_flash(:error, "Contributor not found.") |> redirect(to: back)
      end
    end)
  end

  defp with_metadata(conn, id, fun) do
    with_decider(conn, id, fn submission, _user, back ->
      if Metadata.editable?(submission) do
        fun.(submission, back)
      else
        conn |> put_flash(:error, metadata_error(:closed)) |> redirect(to: back)
      end
    end)
  end

  defp metadata_error(:title_required), do: "Please enter a title."
  defp metadata_error(_), do: "Metadata cannot be changed now."

  def remove_galley(conn, %{"id" => id, "galley_id" => galley_id}) do
    with_decider(conn, id, fn submission, _user, back ->
      with {gid, ""} <- Integer.parse(galley_id),
           :ok <- Publishing.remove_galley(submission, gid) do
        conn |> put_flash(:info, "Galley removed.") |> redirect(to: back)
      else
        _ -> conn |> put_flash(:error, "Could not remove that galley.") |> redirect(to: back)
      end
    end)
  end

  def assign_issue(conn, %{"id" => id} = params) do
    with_decider(conn, id, fn submission, _user, back ->
      case Publishing.assign_issue(
             submission,
             conn.assigns.ojs_journal.journal_id,
             params["issue_id"]
           ) do
        :ok ->
          conn |> put_flash(:info, "Issue assigned.") |> redirect(to: back)

        {:error, _} ->
          conn |> put_flash(:error, "Please select a valid issue.") |> redirect(to: back)
      end
    end)
  end

  def publish(conn, %{"id" => id}) do
    with_decider(conn, id, fn submission, user, back ->
      case Publishing.publish(submission, conn.assigns.ojs_journal.journal_id, user) do
        {:ok, :published} ->
          conn |> put_flash(:info, "The article has been published.") |> redirect(to: back)

        {:ok, :scheduled} ->
          conn
          |> put_flash(:info, "The article has been scheduled for publication.")
          |> redirect(to: back)

        {:error, :no_issue} ->
          conn |> put_flash(:error, "Please assign an issue first.") |> redirect(to: back)

        {:error, _} ->
          conn |> put_flash(:error, "This article cannot be published now.") |> redirect(to: back)
      end
    end)
  end

  def unpublish(conn, %{"id" => id}) do
    with_decider(conn, id, fn submission, user, back ->
      case Publishing.unpublish(submission, user) do
        {:ok, _} ->
          conn |> put_flash(:info, "The article is no longer published.") |> redirect(to: back)

        {:error, _} ->
          conn |> put_flash(:error, "Nothing to unpublish.") |> redirect(to: back)
      end
    end)
  end

  defp galley_error(:invalid_label), do: "Please enter a label for the galley."
  defp galley_error(:invalid_file), do: "Please select a production ready file."
  defp galley_error(_), do: "Galleys cannot be changed now."

  # Copyeditor atau editor mengunggah file hasil copyedit.
  def upload_copyedit(conn, %{"id" => id} = params) do
    with_editor(conn, id, fn submission, user, back ->
      case params do
        %{"file" => %Plug.Upload{} = upload} ->
          case Copyediting.add(user, submission, upload, params["genre_id"]) do
            {:ok, _} ->
              conn |> put_flash(:info, "File uploaded.") |> redirect(to: back)

            {:error, reason} ->
              conn |> put_flash(:error, upload_error(reason)) |> redirect(to: back)
          end

        _ ->
          conn |> put_flash(:error, "Please choose a file to upload.") |> redirect(to: back)
      end
    end)
  end

  def delete_copyedit(conn, %{"id" => id, "file_id" => file_id}) do
    with_editor(conn, id, fn submission, _user, back ->
      with {fid, ""} <- Integer.parse(file_id),
           :ok <- Copyediting.remove(submission, fid) do
        conn |> put_flash(:info, "File removed.") |> redirect(to: back)
      else
        _ -> conn |> put_flash(:error, "Could not remove that file.") |> redirect(to: back)
      end
    end)
  end

  defp with_editor(conn, id, fun) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{submission: submission, mode: :editor}} <-
           Workflow.access(journal, user, submission_id) do
      fun.(
        submission,
        user,
        "/#{journal.path}/dashboard/editorial?workflowSubmissionId=#{submission_id}"
      )
    else
      _ -> not_found(conn)
    end
  end

  defp upload_error(:closed), do: "Files cannot be uploaded at this stage."
  defp upload_error(:invalid_genre), do: "Please select an article component."
  defp upload_error(:invalid_type), do: "That file type is not allowed."
  defp upload_error(:invalid_pdf), do: "That file is not a valid PDF."
  defp upload_error(_), do: "Could not upload that file."

  # Author mengunggah file revisi.
  def upload_revision(conn, %{"id" => id} = params) do
    with_author(conn, id, fn submission, user, back ->
      case params do
        %{"file" => %Plug.Upload{} = upload} ->
          case Revisions.add(user, submission, upload, params["genre_id"]) do
            {:ok, _} ->
              conn |> put_flash(:info, "Revision uploaded.") |> redirect(to: back)

            {:error, reason} ->
              conn |> put_flash(:error, revision_error(reason)) |> redirect(to: back)
          end

        _ ->
          conn |> put_flash(:error, "Please choose a file to upload.") |> redirect(to: back)
      end
    end)
  end

  def delete_revision(conn, %{"id" => id, "file_id" => file_id}) do
    with_author(conn, id, fn submission, user, back ->
      with {fid, ""} <- Integer.parse(file_id),
           :ok <- Revisions.remove(user, submission, fid) do
        conn |> put_flash(:info, "Revision removed.") |> redirect(to: back)
      else
        _ -> conn |> put_flash(:error, "Could not remove that file.") |> redirect(to: back)
      end
    end)
  end

  defp with_author(conn, id, fun) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{submission: submission, mode: :author}} <-
           Workflow.access(journal, user, submission_id) do
      fun.(
        submission,
        user,
        "/#{journal.path}/dashboard/mySubmissions?workflowSubmissionId=#{submission_id}"
      )
    else
      _ -> not_found(conn)
    end
  end

  defp revision_error(:closed), do: "Revisions are not being accepted right now."
  defp revision_error(:invalid_genre), do: "Please select an article component."
  defp revision_error(:invalid_type), do: "That file type is not allowed."
  defp revision_error(:invalid_pdf), do: "That file is not a valid PDF."
  defp revision_error(_), do: "Could not upload that file."

  # Unduh file naskah (hanya untuk editor yang boleh membuka naskah ini).
  def download(conn, %{"id" => id, "file_id" => file_id}) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{submission: submission, mode: :editor}} <-
           Workflow.access(journal, user, submission_id),
         {fid, ""} <- Integer.parse(file_id),
         {:ok, %{path: path, name: name}} <- Workflow.downloadable_file(submission, fid),
         {:ok, absolute} <- FileStorage.absolute_path(path) do
      name = if Path.extname(name) == "", do: name <> Path.extname(path), else: name
      send_download(conn, {:file, absolute}, filename: name)
    else
      _ -> not_found(conn)
    end
  end

  # Keputusan editor (Send for Review, Accept and Skip Review, Decline, ...).
  def decide(conn, %{"id" => id} = params) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{submission: submission, decide?: decide?}} <-
           Workflow.access(journal, user, submission_id) do
      back = "/#{journal.path}/dashboard/editorial?workflowSubmissionId=#{submission_id}"

      if decide? do
        file_ids = parse_ids(params["file_ids"])

        case Decisions.decide(submission, user, to_string(params["decision"]), file_ids) do
          {:ok, _} ->
            Notifications.decision(submission, journal, to_string(params["decision"]))
            conn |> put_flash(:info, "Decision recorded.") |> redirect(to: back)

          {:error, _} ->
            conn
            |> put_flash(:error, "That decision is not available for this submission.")
            |> redirect(to: back)
        end
      else
        conn |> put_resp_content_type("text/plain") |> send_resp(403, "Forbidden")
      end
    else
      _ -> not_found(conn)
    end
  end

  # Menugaskan reviewer ke review round berjalan.
  def add_reviewer(conn, %{"id" => id} = params) do
    with_decider(conn, id, fn submission, user, back ->
      attrs = %{
        reviewer_id: params["reviewer_id"],
        review_method: blank_to_nil(params["review_method"]),
        response_due: params["response_due"],
        review_due: params["review_due"],
        file_ids: parse_ids(params["file_ids"])
      }

      case ReviewerAssignments.assign(submission, user, attrs) do
        {:ok, assignment} ->
          Notifications.review_request(assignment, conn.assigns.ojs_journal)
          conn |> put_flash(:info, "Reviewer assigned.") |> redirect(to: back)

        {:error, reason} ->
          conn |> put_flash(:error, reviewer_error(reason)) |> redirect(to: back)
      end
    end)
  end

  def remove_reviewer(conn, %{"id" => id, "review_id" => review_id}) do
    with_decider(conn, id, fn submission, _user, back ->
      with {rid, ""} <- Integer.parse(review_id),
           :ok <- ReviewerAssignments.unassign(submission, rid) do
        conn |> put_flash(:info, "Reviewer removed.") |> redirect(to: back)
      else
        _ -> conn |> put_flash(:error, "Could not remove that reviewer.") |> redirect(to: back)
      end
    end)
  end

  def remind_reviewer(conn, %{"id" => id, "review_id" => review_id}) do
    with_decider(conn, id, fn submission, _user, back ->
      with {rid, ""} <- Integer.parse(review_id),
           {:ok, assignment} <- ReviewerAssignments.remind(submission, rid) do
        Notifications.review_reminder(assignment, conn.assigns.ojs_journal)
        conn |> put_flash(:info, "Reminder sent.") |> redirect(to: back)
      else
        {:error, :not_pending} ->
          conn
          |> put_flash(:error, "That review is already finished, declined, or cancelled.")
          |> redirect(to: back)

        _ ->
          conn |> put_flash(:error, "Could not send a reminder.") |> redirect(to: back)
      end
    end)
  end

  defp with_decider(conn, id, fun) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, %{submission: submission, decide?: decide?}} <-
           Workflow.access(journal, user, submission_id) do
      if decide? do
        fun.(
          submission,
          user,
          "/#{journal.path}/dashboard/editorial?workflowSubmissionId=#{submission_id}"
        )
      else
        conn |> put_resp_content_type("text/plain") |> send_resp(403, "Forbidden")
      end
    else
      _ -> not_found(conn)
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp reviewer_error(:no_round), do: "This submission has no review round."
  defp reviewer_error(:invalid_reviewer), do: "Please select a valid reviewer."
  defp reviewer_error(:already_assigned), do: "That reviewer is already assigned to this round."
  defp reviewer_error(:invalid_dates), do: "Please enter valid due dates."
  defp reviewer_error(:invalid_method), do: "Please select a valid review method."
  defp reviewer_error(_), do: "Could not assign that reviewer."

  defp parse_ids(ids) when is_list(ids) do
    for id <- ids, {n, ""} <- [Integer.parse(to_string(id))], do: n
  end

  defp parse_ids(_), do: []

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
