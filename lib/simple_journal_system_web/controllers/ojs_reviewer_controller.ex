defmodule SimpleJournalSystemWeb.OjsReviewerController do
  @moduledoc """
  Halaman reviewer di `/:journal_path`: daftar tugas
  (`/dashboard/reviewAssignments`) dan halaman review
  (`/reviewer/submission/:review_id`).
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Notifications
  alias SimpleJournalSystem.Reviews.ReviewerFlow
  alias SimpleJournalSystem.Submissions.FileStorage

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :dashboard}

  def assignments(conn, params) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    if ReviewerFlow.reviewer?(user.user_id, journal.journal_id) do
      view = ReviewerFlow.normalize_view(params["currentViewId"])

      render(conn, :assignments,
        page_title: "My Assignments as Reviewer - #{conn.assigns.ojs_journal_name}",
        views: ReviewerFlow.views(),
        counts: ReviewerFlow.counts(user.user_id, journal.journal_id),
        current_view: view,
        assignments: ReviewerFlow.list(user.user_id, journal.journal_id, view)
      )
    else
      forbidden(conn)
    end
  end

  def show(conn, %{"review_id" => review_id}) do
    with_assignment(conn, review_id, fn assignment ->
      render(conn, :show,
        page_title: "Review - #{conn.assigns.ojs_journal_name}",
        detail: ReviewerFlow.detail(assignment),
        guidelines: Journals.get_localized_setting(conn.assigns.ojs_journal, "reviewGuidelines")
      )
    end)
  end

  def accept(conn, %{"review_id" => review_id} = params) do
    with_assignment(conn, review_id, fn assignment ->
      user = conn.assigns.current_scope.user
      interests = if params["competing"] == "yes", do: params["competing_interests"], else: nil

      respond(
        conn,
        assignment,
        ReviewerFlow.accept(assignment, user, interests),
        "Review accepted."
      )
    end)
  end

  def decline(conn, %{"review_id" => review_id}) do
    with_assignment(conn, review_id, fn assignment ->
      user = conn.assigns.current_scope.user
      respond(conn, assignment, ReviewerFlow.decline(assignment, user), "Review declined.")
    end)
  end

  def guidelines(conn, %{"review_id" => review_id}) do
    with_assignment(conn, review_id, fn assignment ->
      respond(conn, assignment, ReviewerFlow.continue_guidelines(assignment), nil)
    end)
  end

  def submit(conn, %{"review_id" => review_id} = params) do
    with_assignment(conn, review_id, fn assignment ->
      user = conn.assigns.current_scope.user

      attrs = %{
        recommendation: params["recommendation"],
        comments: params["comments"],
        comments_private: params["comments_private"]
      }

      case ReviewerFlow.submit(assignment, user, attrs) do
        {:ok, _} ->
          Notifications.review_submitted(assignment, conn.assigns.ojs_journal)

          conn
          |> put_flash(:info, "Your review has been submitted. Thank you.")
          |> redirect(to: show_path(conn, assignment))

        {:error, :invalid_recommendation} ->
          conn
          |> put_flash(:error, "Please choose a recommendation.")
          |> redirect(to: show_path(conn, assignment))

        {:error, _} ->
          conn
          |> put_flash(:error, "This step is no longer available.")
          |> redirect(to: show_path(conn, assignment))
      end
    end)
  end

  # Unduh file review yang diberikan editor untuk penugasan ini.
  def download(conn, %{"review_id" => review_id, "file_id" => file_id}) do
    with_assignment(conn, review_id, fn assignment ->
      with {fid, ""} <- Integer.parse(file_id),
           %{path: path, name: name} <- ReviewerFlow.granted_file(assignment, fid),
           {:ok, absolute} <- FileStorage.absolute_path(path) do
        send_download(conn, {:file, absolute}, filename: download_name(name, path))
      else
        _ -> not_found(conn)
      end
    end)
  end

  defp respond(conn, assignment, result, message) do
    case result do
      {:ok, _} ->
        conn =
          if message, do: put_flash(conn, :info, message), else: conn

        redirect(conn, to: show_path(conn, assignment))

      {:error, _} ->
        conn
        |> put_flash(:error, "This step is no longer available.")
        |> redirect(to: show_path(conn, assignment))
    end
  end

  defp with_assignment(conn, review_id, fun) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {id, ""} <- Integer.parse(review_id),
         %{} = assignment <- ReviewerFlow.get(user.user_id, journal.journal_id, id) do
      fun.(assignment)
    else
      _ -> not_found(conn)
    end
  end

  defp show_path(conn, assignment),
    do: "/#{conn.assigns.ojs_journal.path}/reviewer/submission/#{assignment.review_id}"

  # Nama unduhan: nama file, dengan ekstensi dari file asli kalau belum ada.
  defp download_name(name, path) do
    if Path.extname(name) == "", do: name <> Path.extname(path), else: name
  end

  defp forbidden(conn),
    do: conn |> put_resp_content_type("text/plain") |> send_resp(403, "Forbidden")

  defp not_found(conn),
    do: conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
end
