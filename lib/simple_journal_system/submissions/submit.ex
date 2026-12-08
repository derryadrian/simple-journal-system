defmodule SimpleJournalSystem.Submissions.Submit do
  @moduledoc """
  Langkah "For the Editors" dan "Review and Submit" pada wizard author.

  Saat author menekan Submit, urutannya mengikuti OJS 3.5
  (`Repo::submission()->submit()` dan listener `SubmissionSubmitted`):

    1. validasi (`validate/1`, seperti `validateSubmit`),
    2. naskah ditandai terkirim: `submission_progress` kosong, `date_submitted` terisi,
    3. editor section ditugaskan sebagai `stage_assignments`
       (`subeditor_submission_group` dengan assoc_type section),
    4. hak ubah metadata author mengikuti `user_groups.permit_metadata_edit`,
    5. kalau ada "Comments for the Editor", dibuat diskusi (`queries`,
       `query_participants`, `notes`).

  Email dan notifikasi belum dibuat.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Ojs.SubmissionStatus
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.AuthorFiles
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Genre
  alias SimpleJournalSystem.Submissions.Publication
  alias SimpleJournalSystem.Submissions.PublicationSetting
  alias SimpleJournalSystem.Submissions.Section
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.SubeditorSubmissionGroup
  alias SimpleJournalSystem.Submissions.Submission

  # Konstanta ASSOC_TYPE_* dari OJS.
  @assoc_section 530
  @assoc_submission 1_048_585
  @assoc_query 1_048_586

  @comments_setting "commentsForTheEditors"
  @comments_title "Comments for the Editor"

  # --- Comments for the Editor -------------------------------------------------

  @doc "Komentar author untuk editor (disimpan di `submission_settings`), atau teks kosong."
  def comments(%Submission{} = submission) do
    Repo.one(
      from s in "submission_settings",
        where:
          s.submission_id == ^submission.submission_id and s.setting_name == ^@comments_setting,
        select: s.setting_value,
        limit: 1
    ) || ""
  end

  @doc "Menyimpan komentar untuk editor. Teks kosong menghapusnya."
  def save_comments(%Submission{} = submission, text) do
    text = String.trim(text || "")

    Repo.transaction(fn ->
      Repo.delete_all(
        from s in "submission_settings",
          where:
            s.submission_id == ^submission.submission_id and s.setting_name == ^@comments_setting
      )

      if text != "" do
        Repo.insert_all("submission_settings", [
          %{
            submission_id: submission.submission_id,
            locale: "",
            setting_name: @comments_setting,
            setting_value: text
          }
        ])
      end
    end)

    :ok
  end

  # --- validasi ----------------------------------------------------------------

  @doc """
  Memeriksa apakah naskah boleh dikirim. Mengembalikan map galat
  (`%{}` kalau siap kirim) dengan kunci `:submission`, `:title`, `:contributors`,
  `:files`, `:section`.
  """
  def validate(%Submission{} = submission) do
    %{}
    |> put_if(
      submission.submission_progress in [nil, ""] or
        submission.status != SubmissionStatus.queued(),
      :submission,
      "This submission has already been submitted."
    )
    |> put_if(title_blank?(submission), :title, "A title is required.")
    |> put_if(
      Enum.any?(Contributors.list(submission), &(&1.given_name == "")),
      :contributors,
      "Every contributor needs a given name."
    )
    |> put_missing_files(submission)
    |> put_section_closed(submission)
  end

  defp put_if(errors, true, key, message), do: Map.put(errors, key, message)
  defp put_if(errors, false, _key, _message), do: errors

  defp title_blank?(%Submission{current_publication_id: nil}), do: true

  defp title_blank?(%Submission{} = submission) do
    title =
      Repo.one(
        from ps in PublicationSetting,
          where:
            ps.publication_id == ^submission.current_publication_id and
              ps.setting_name == "title" and ps.locale == ^(submission.locale || ""),
          select: ps.setting_value,
          limit: 1
      )

    String.trim(title || "") == ""
  end

  # Genre yang wajib (genres.required = 1) harus punya minimal satu file.
  defp put_missing_files(errors, submission) do
    required_ids =
      Repo.all(
        from g in Genre,
          where: g.context_id == ^submission.context_id and g.enabled == 1 and g.required == 1,
          select: g.genre_id
      )

    uploaded = submission |> AuthorFiles.list() |> Enum.map(& &1.genre_id)

    missing =
      submission.context_id
      |> AuthorFiles.genres(submission.locale)
      |> Enum.filter(&(&1.id in required_ids and &1.id not in uploaded))

    case missing do
      [] ->
        errors

      genres ->
        names = Enum.map_join(genres, ", ", & &1.name)
        Map.put(errors, :files, "A file is required for: #{names}.")
    end
  end

  defp put_section_closed(errors, %Submission{current_publication_id: nil}), do: errors

  defp put_section_closed(errors, %Submission{} = submission) do
    section_id =
      Repo.one(
        from p in Publication,
          where: p.publication_id == ^submission.current_publication_id,
          select: p.section_id
      )

    closed? =
      section_id != nil and
        Repo.exists?(from s in Section, where: s.section_id == ^section_id and s.is_inactive != 0)

    put_if(errors, closed?, :section, "The selected section is closed to new submissions.")
  end

  # --- kirim ---------------------------------------------------------------------

  @doc """
  Mengirim naskah. `{:ok, submission}` atau `{:error, errors}` (hasil `validate/1`).
  """
  def submit(%Submission{} = submission, %SimpleJournalSystem.Accounts.User{} = user) do
    case validate(submission) do
      errors when map_size(errors) > 0 ->
        {:error, errors}

      _ ->
        Repo.transaction(fn ->
          submitted = submission |> Submission.submit_changeset() |> Repo.update!()

          assign_editors(submitted)
          update_author_permissions(submitted)
          add_comments_query(submitted, user)

          submitted
        end)
    end
  end

  # Editor yang ditugaskan ke section naskah ini langsung menjadi peserta (stage assignment).
  defp assign_editors(%Submission{} = submission) do
    section_id =
      Repo.one(
        from p in Publication,
          where: p.publication_id == ^submission.current_publication_id,
          select: p.section_id
      )

    if section_id do
      Repo.all(
        from g in SubeditorSubmissionGroup,
          join: ug in UserGroup,
          on: ug.user_group_id == g.user_group_id,
          join: uug in "user_user_groups",
          on: uug.user_group_id == g.user_group_id and uug.user_id == g.user_id,
          where:
            g.context_id == ^submission.context_id and g.assoc_type == @assoc_section and
              g.assoc_id == ^section_id,
          select: {g.user_id, g.user_group_id, ug.permit_metadata_edit}
      )
      |> Enum.uniq()
      |> Enum.each(fn {user_id, user_group_id, can_change_metadata} ->
        unless Repo.exists?(
                 from sa in StageAssignment,
                   where:
                     sa.submission_id == ^submission.submission_id and sa.user_id == ^user_id and
                       sa.user_group_id == ^user_group_id
               ) do
          Repo.insert!(%StageAssignment{
            submission_id: submission.submission_id,
            user_group_id: user_group_id,
            user_id: user_id,
            date_assigned: now(),
            recommend_only: 0,
            can_change_metadata: can_change_metadata
          })
        end
      end)
    end

    :ok
  end

  defp update_author_permissions(%Submission{} = submission) do
    Repo.update_all(
      from(sa in StageAssignment,
        join: ug in UserGroup,
        on: ug.user_group_id == sa.user_group_id,
        where: sa.submission_id == ^submission.submission_id and ug.role_id == ^Roles.author(),
        update: [set: [can_change_metadata: ug.permit_metadata_edit]]
      ),
      []
    )

    :ok
  end

  # "Comments for the Editor" menjadi diskusi (query) di tahap submission.
  defp add_comments_query(%Submission{} = submission, user) do
    text = comments(submission)

    if text != "" do
      assignments =
        Repo.all(
          from sa in StageAssignment,
            join: ug in UserGroup,
            on: ug.user_group_id == sa.user_group_id,
            where:
              sa.submission_id == ^submission.submission_id and
                ug.role_id in ^[
                  Roles.manager(),
                  Roles.sub_editor(),
                  Roles.assistant(),
                  Roles.author()
                ],
            order_by: [asc: sa.stage_assignment_id],
            select: {sa.user_id, ug.role_id}
        )

      participant_ids = assignments |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

      from_user_id =
        case Enum.find(assignments, fn {_user_id, role_id} -> role_id == Roles.author() end) do
          {user_id, _role} -> user_id
          nil -> user.user_id
        end

      max_seq =
        Repo.one(
          from q in "queries",
            where: q.assoc_type == @assoc_submission and q.assoc_id == ^submission.submission_id,
            select: max(q.seq)
        ) || 0.0

      {1, [%{query_id: query_id}]} =
        Repo.insert_all(
          "queries",
          [
            %{
              assoc_type: @assoc_submission,
              assoc_id: submission.submission_id,
              stage_id: submission.stage_id,
              seq: max_seq + 1.0,
              date_posted: now(),
              date_modified: now(),
              closed: 0
            }
          ],
          returning: [:query_id]
        )

      Repo.insert_all(
        "query_participants",
        Enum.map(participant_ids, &%{query_id: query_id, user_id: &1})
      )

      Repo.insert_all("notes", [
        %{
          assoc_type: @assoc_query,
          assoc_id: query_id,
          user_id: from_user_id,
          date_created: now(),
          date_modified: now(),
          title: @comments_title,
          contents: text
        }
      ])
    end

    :ok
  end

  defp now, do: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
end
