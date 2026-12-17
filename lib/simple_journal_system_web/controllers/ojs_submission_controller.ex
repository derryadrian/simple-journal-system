defmodule SimpleJournalSystemWeb.OjsSubmissionController do
  @moduledoc """
  Wizard submission author di `/:journal_path/submission/...`.

  Langkah: Begin Submission (`new`/`create`), lalu wizard dengan lima langkah
  (Details, Upload Files, Contributors, For the Editors, Review) sampai naskah
  dikirim (Submit) dan halaman "Submission complete".
  """

  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Notifications
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Submissions.AuthorFiles
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Submit

  @steps ~w(details files contributors editors review)

  plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :dashboard}
  plug :require_author_role

  # --- Begin Submission ------------------------------------------------------

  def new(conn, _params) do
    render_new(conn, %{}, %{})
  end

  def create(conn, params) do
    form = Map.get(params, "submission", %{})
    errors = validate_start(conn, form)

    if errors == %{} do
      start(conn, form)
    else
      conn |> put_status(:unprocessable_entity) |> render_new(form, errors)
    end
  end

  # Seperti OJS: checklist dan privacy consent hanya wajib kalau jurnal
  # mengisi `submissionChecklist` / `privacyStatement` di pengaturannya.
  defp validate_start(conn, form) do
    %{}
    |> put_error_if(blank?(form["title"]), :title, "Title is required.")
    |> put_error_if(
      checklist(conn) != nil and form["checklist_agreed"] != "1",
      :checklist,
      "You must confirm that your submission meets all of these requirements."
    )
    |> put_error_if(
      privacy_required?(conn) and form["privacy_consent"] != "1",
      :privacy,
      "You must agree to the privacy statement before submitting."
    )
  end

  defp checklist(conn),
    do: Journals.get_localized_setting(conn.assigns.ojs_journal, "submissionChecklist")

  defp privacy_required?(conn),
    do: Journals.get_localized_setting(conn.assigns.ojs_journal, "privacyStatement") != nil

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
      sections: sections(conn),
      checklist: checklist(conn),
      privacy_required: privacy_required?(conn)
    )
  end

  # --- Wizard ----------------------------------------------------------------

  def wizard(conn, %{"id" => id} = params) do
    with_draft(conn, id, fn conn, draft ->
      step = step(params)
      errors = if step == "review", do: Submit.validate(draft.submission), else: %{}

      render_wizard(conn, draft, step, errors, editing_id: parse_int(params["contributor_id"]))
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

  def upload_file(conn, %{"id" => id} = params) do
    with_draft(conn, id, fn conn, draft ->
      user = conn.assigns.current_scope.user
      submission = draft.submission

      case params do
        %{"file" => %Plug.Upload{} = upload} ->
          case AuthorFiles.add(user, submission, upload, params["genre_id"]) do
            {:ok, _file} ->
              conn
              |> put_flash(:info, "File uploaded.")
              |> redirect(to: wizard_path(conn, submission.submission_id, "files"))

            {:error, reason} ->
              conn
              |> put_status(:unprocessable_entity)
              |> render_wizard(draft, "files", %{files: upload_error(reason)})
          end

        _ ->
          conn
          |> put_status(:unprocessable_entity)
          |> render_wizard(draft, "files", %{files: "Please choose a file to upload."})
      end
    end)
  end

  def delete_file(conn, %{"id" => id, "file_id" => file_id}) do
    with_draft(conn, id, fn conn, draft ->
      conn =
        case AuthorFiles.remove(draft.submission, parse_int(file_id)) do
          :ok -> put_flash(conn, :info, "File removed.")
          {:error, _} -> put_flash(conn, :error, "File not found.")
        end

      redirect(conn, to: wizard_path(conn, draft.submission.submission_id, "files"))
    end)
  end

  def save_contributor(conn, %{"id" => id} = params) do
    form = Map.get(params, "contributor", %{})
    author_id = parse_int(params["contributor_id"])

    with_draft(conn, id, fn conn, draft ->
      case Contributors.save(draft.submission, author_id, form) do
        {:ok, _author} ->
          conn
          |> put_flash(:info, "Contributor saved.")
          |> redirect(to: wizard_path(conn, draft.submission.submission_id, "contributors"))

        {:error, errors} when is_map(errors) ->
          conn
          |> put_status(:unprocessable_entity)
          |> render_wizard(draft, "contributors", errors,
            contributor_form: form,
            editing_id: author_id
          )

        {:error, :not_found} ->
          conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
      end
    end)
  end

  def delete_contributor(conn, %{"id" => id, "author_id" => author_id}) do
    with_draft(conn, id, fn conn, draft ->
      conn =
        case Contributors.delete(draft.submission, parse_int(author_id)) do
          :ok ->
            put_flash(conn, :info, "Contributor removed.")

          {:error, :primary_contact} ->
            put_flash(
              conn,
              :error,
              "Choose another primary contact before removing this contributor."
            )

          {:error, :not_found} ->
            put_flash(conn, :error, "Contributor not found.")
        end

      redirect(conn, to: wizard_path(conn, draft.submission.submission_id, "contributors"))
    end)
  end

  def primary_contributor(conn, %{"id" => id, "author_id" => author_id}) do
    with_draft(conn, id, fn conn, draft ->
      conn =
        case Contributors.make_primary(draft.submission, parse_int(author_id)) do
          :ok -> put_flash(conn, :info, "Primary contact updated.")
          {:error, :not_found} -> put_flash(conn, :error, "Contributor not found.")
        end

      redirect(conn, to: wizard_path(conn, draft.submission.submission_id, "contributors"))
    end)
  end

  def save_editors(conn, %{"id" => id} = params) do
    with_draft(conn, id, fn conn, draft ->
      comments = get_in(params, ["submission", "comments_for_the_editors"]) || ""
      :ok = Submit.save_comments(draft.submission, comments)

      next = if params["action"] == "continue", do: "review", else: "editors"

      conn
      |> put_flash(:info, "Saved.")
      |> redirect(to: wizard_path(conn, draft.submission.submission_id, next))
    end)
  end

  def submit(conn, %{"id" => id}) do
    with_draft(conn, id, fn conn, draft ->
      user = conn.assigns.current_scope.user

      case Submit.submit(draft.submission, user) do
        {:ok, submission} ->
          path = conn.assigns.ojs_journal.path
          Notifications.submission_received(submission, conn.assigns.ojs_journal)
          redirect(conn, to: "/#{path}/submission/wizard/#{submission.submission_id}/complete")

        {:error, errors} ->
          conn
          |> put_status(:unprocessable_entity)
          |> render_wizard(draft, "review", errors)
      end
    end)
  end

  def complete(conn, %{"id" => id}) do
    user = conn.assigns.current_scope.user
    journal = conn.assigns.ojs_journal

    with {submission_id, ""} <- Integer.parse(id),
         {:ok, draft} <-
           Submissions.get_author_draft(journal.journal_id, submission_id, user.user_id) do
      if draft.submission.submission_progress in [nil, ""] do
        render(conn, :complete,
          page_title: "Submission complete - #{conn.assigns.ojs_journal_name}",
          draft: draft
        )
      else
        redirect(conn, to: wizard_path(conn, submission_id, "review"))
      end
    else
      _ -> conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not Found")
    end
  end

  defp upload_error(:invalid_genre), do: "Please choose what kind of file this is."

  defp upload_error(:invalid_type),
    do: "This file type is not allowed. Use PDF, DOC, DOCX, ODT or TXT."

  defp upload_error(:invalid_pdf), do: "This file is not a valid PDF."
  defp upload_error(_reason), do: "The file could not be saved. Please try again."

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

  defp render_wizard(conn, draft, step, errors, opts \\ []) do
    submission = draft.submission
    files = AuthorFiles.list(submission)
    contributors = Contributors.list(submission)
    editing = Enum.find(contributors, &(&1.author_id == opts[:editing_id]))

    render(conn, :wizard,
      page_title: "Submission - #{conn.assigns.ojs_journal_name}",
      draft: draft,
      step: step,
      errors: errors,
      files: files,
      genres: AuthorFiles.genres(submission.context_id, submission.locale),
      contributors: contributors,
      comments: Submit.comments(submission),
      author_groups: Contributors.author_groups(submission.context_id, submission.locale),
      editing: editing,
      editing_id: opts[:editing_id],
      contributor_form: opts[:contributor_form] || contributor_form(editing),
      done: done_steps(draft, files, contributors)
    )
  end

  # Langkah dianggap selesai hanya bila semua langkah sebelumnya juga selesai, jadi
  # "Contributors" tidak sudah centang hanya karena penulis otomatis tercatat.
  defp done_steps(draft, files, contributors) do
    [
      {"details", draft.title != "" and draft.abstract != ""},
      {"files", files != []},
      {"contributors", contributors != []},
      {"editors", Submit.comments(draft.submission) != ""}
    ]
    |> Enum.take_while(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

  defp contributor_form(nil), do: %{"primary" => "0", "include_in_browse" => "1"}

  defp contributor_form(contributor) do
    %{
      "given_name" => contributor.given_name,
      "family_name" => contributor.family_name,
      "preferred_public_name" => contributor.preferred_public_name,
      "email" => contributor.email,
      "country" => contributor.country,
      "biography" => contributor.biography,
      "user_group_id" => to_string(contributor.user_group_id),
      "primary" => if(contributor.primary?, do: "1", else: "0"),
      "include_in_browse" => to_string(contributor.include_in_browse)
    }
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
