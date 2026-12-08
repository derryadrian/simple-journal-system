defmodule SimpleJournalSystemWeb.OjsSubmissionController do
  @moduledoc """
  Wizard submission author di `/:journal_path/submission/...`.

  Langkah: Begin Submission (`new`/`create`), lalu wizard dengan lima langkah
  (Details, Upload Files, Contributors, For the Editors, Review). Baru langkah
  Details yang aktif; sisanya menyusul.
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.AuthorDashboard

  @steps ~w(details files contributors editors review)

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :dashboard}
  plug :require_author_role

  # --- Begin Submission ------------------------------------------------------

  def new(conn, _params) do
    render_new(conn, %{}, %{})
  end

  def create(conn, params) do
    form = Map.get(params, "submission", %{})
    errors = validate_start(form)

    if errors == %{} do
      start(conn, form)
    else
      conn |> put_status(:unprocessable_entity) |> render_new(form, errors)
    end
  end

  defp validate_start(form) do
    %{}
    |> put_error_if(blank?(form["title"]), :title, "Title is required.")
    |> put_error_if(
      form["checklist_agreed"] != "1",
      :checklist,
      "You must confirm that your submission meets all of these requirements."
    )
    |> put_error_if(
      form["privacy_consent"] != "1",
      :privacy,
      "You must agree to the privacy statement before submitting."
    )
  end

  defp put_error_if(errors, true, key, message), do: Map.put(errors, key, message)
  defp put_error_if(errors, false, _key, _message), do: errors

  defp start(conn, form) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal
    attrs = %{section_id: section_id(conn, form)}

    case Submissions.start_submission(user, journal.journal_id, attrs) do
      {:ok, %{submission: submission}} ->
        {:ok, _} =
          Submissions.update_author_metadata(submission.submission_id, user.user_id, %{
            "title" => form["title"]
          })

        redirect(conn, to: wizard_path(conn, submission.submission_id, "details"))

      {:error, reason} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render_new(form, %{general: start_error_message(reason)})
    end
  end

  # Kalau jurnal hanya punya satu section, otomatis dipakai (seperti OJS).
  defp section_id(conn, form) do
    case sections(conn) do
      [%{id: id}] -> id
      _ -> parse_int(form["section_id"])
    end
  end

  defp sections(conn) do
    journal = conn.assigns.ojs_journal
    Submissions.list_submittable_sections(journal.journal_id, journal.primary_locale)
  end

  defp start_error_message(:submissions_disabled),
    do: "This journal is not accepting submissions."

  defp start_error_message(:section_not_found), do: "Please choose a valid section."
  defp start_error_message(:section_inactive), do: "That section is not accepting submissions."
  defp start_error_message(_), do: "Your submission could not be started. Please try again."

  defp render_new(conn, form, errors) do
    render(conn, :new,
      page_title: "Make a Submission - #{conn.assigns.ojs_journal_name}",
      form: form,
      errors: errors,
      sections: sections(conn)
    )
  end

  # --- Wizard ----------------------------------------------------------------

  def wizard(conn, %{"id" => id} = params) do
    with_draft(conn, id, fn conn, draft ->
      render_wizard(conn, draft, step(params), %{})
    end)
  end

  def update(conn, %{"id" => id} = params) do
    form = Map.get(params, "submission", %{})
    continue? = params["action"] == "continue"

    with_draft(conn, id, fn conn, draft ->
      user = conn.assigns.current_scope.user

      cond do
        continue? and blank?(form["title"]) ->
          conn
          |> put_status(:unprocessable_entity)
          |> render_wizard(merge_form(draft, form), "details", %{title: "Title is required."})

        true ->
          attrs = %{"title" => form["title"] || "", "abstract" => form["abstract"] || ""}

          case Submissions.update_author_metadata(
                 draft.submission.submission_id,
                 user.user_id,
                 attrs
               ) do
            {:ok, _} ->
              next = if continue?, do: "files", else: "details"

              conn
              |> put_flash(:info, if(continue?, do: "Details saved.", else: "Draft saved."))
              |> redirect(to: wizard_path(conn, draft.submission.submission_id, next))

            {:error, _reason} ->
              conn
              |> put_flash(:error, "The details could not be saved.")
              |> redirect(to: wizard_path(conn, draft.submission.submission_id, "details"))
          end
      end
    end)
  end

  defp with_draft(conn, id, fun) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, draft} <-
           Submissions.get_author_draft(journal.journal_id, submission_id, user.user_id) do
      if draft.submission.submission_progress in [nil, ""] do
        conn
        |> put_flash(:info, "This submission has already been submitted.")
        |> redirect(to: "/#{journal.path}/dashboard/mySubmissions")
      else
        fun.(conn, draft)
      end
    else
      _ -> conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
    end
  end

  defp render_wizard(conn, draft, step, errors) do
    render(conn, :wizard,
      page_title: "Submission - #{conn.assigns.ojs_journal_name}",
      draft: draft,
      step: step,
      errors: errors
    )
  end

  defp merge_form(draft, form) do
    %{draft | title: form["title"] || "", abstract: form["abstract"] || ""}
  end

  defp step(%{"step" => step}) when step in @steps, do: step
  defp step(_params), do: "details"

  defp wizard_path(conn, submission_id, step) do
    "/#{conn.assigns.ojs_journal.path}/submission/wizard/#{submission_id}?step=#{step}"
  end

  # --- util ------------------------------------------------------------------

  defp require_author_role(conn, _opts) do
    user = conn.assigns.current_scope.user

    if AuthorDashboard.author?(user.user_id, conn.assigns.ojs_journal.journal_id) do
      conn
    else
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(403, "Forbidden")
      |> halt()
    end
  end

  defp blank?(value), do: String.trim(value || "") == ""

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp parse_int(_value), do: nil
end
