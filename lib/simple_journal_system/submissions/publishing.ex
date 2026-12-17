defmodule SimpleJournalSystem.Submissions.Publishing do
  @moduledoc """
  Tahap Production: galley, memilih issue, menjadwalkan dan menerbitkan
  artikel. Mengikuti `Repo::publication()->publish` di OJS 3.5:

    * Artikel harus sudah melewati tahap review (stage 4 atau 5), belum
      declined, dan punya issue.
    * Issue belum terbit -> publikasi berstatus Scheduled (5).
    * Issue sudah terbit -> publikasi berstatus Published (3), `date_published`
      diisi.
    * Status naskah ikut dari status publikasinya.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Issues
  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.AuthorFiles
  alias SimpleJournalSystem.Submissions.Publication
  alias SimpleJournalSystem.Submissions.PublicationGalley
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @assoc_submission 1_048_585
  # SUBMISSION_LOG_METADATA_PUBLISH dan _UNPUBLISH
  @event_publish 268_435_462
  @event_unpublish 268_435_463

  @queued 1
  @published 3
  @scheduled 5

  # --- data -----------------------------------------------------------------

  @doc "Publikasi saat ini dari naskah, atau `nil`."
  def publication(%Submission{current_publication_id: nil}), do: nil
  def publication(%Submission{current_publication_id: id}), do: Repo.get(Publication, id)

  @doc "Galley publikasi ini: `[%{galley_id, label, submission_file_id, file_name}]`."
  def galleys(%Submission{} = submission) do
    case publication(submission) do
      nil ->
        []

      pub ->
        rows =
          Repo.all(
            from g in PublicationGalley,
              where: g.publication_id == ^pub.publication_id,
              order_by: [asc: g.seq, asc: g.galley_id]
          )

        names =
          from(s in "submission_file_settings",
            where:
              s.submission_file_id in ^Enum.reject(
                Enum.map(rows, & &1.submission_file_id),
                &is_nil/1
              ) and
                s.setting_name == "name",
            select: {s.submission_file_id, s.setting_value}
          )
          |> Repo.all()
          |> Map.new()

        Enum.map(rows, fn g ->
          %{
            galley_id: g.galley_id,
            label: g.label,
            submission_file_id: g.submission_file_id,
            file_name: Map.get(names, g.submission_file_id)
          }
        end)
    end
  end

  @doc "Apakah galley dan issue naskah ini boleh diubah (tahap 4 atau 5, aktif, belum dijadwalkan)."
  def editable?(%Submission{status: 1, stage_id: stage}) when stage in [4, 5], do: true

  def editable?(_submission), do: false

  # --- galley -----------------------------------------------------------------

  @doc """
  Membuat galley dari file production ready. Galat: `:closed`, `:invalid_label`,
  `:invalid_file`.
  """
  def add_galley(%Submission{} = submission, label, submission_file_id) do
    label = String.trim(to_string(label || ""))
    label = if label == "", do: default_label(submission, submission_file_id), else: label

    with true <- editable?(submission) || {:error, :closed},
         true <- label != "" || {:error, :invalid_label},
         %Publication{} = pub <- publication(submission) || {:error, :closed},
         {file_id, ""} <- Integer.parse(to_string(submission_file_id)),
         true <- production_file?(submission, file_id) || {:error, :invalid_file} do
      next_seq =
        (Repo.one(
           from g in PublicationGalley,
             where: g.publication_id == ^pub.publication_id,
             select: max(g.seq)
         ) ||
           -1.0) + 1.0

      galley =
        Repo.insert!(
          PublicationGalley.changeset(%PublicationGalley{}, %{
            publication_id: pub.publication_id,
            locale: submission.locale,
            label: String.slice(label, 0, 255),
            submission_file_id: file_id,
            seq: next_seq,
            is_approved: 1
          })
        )

      {:ok, galley}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_file}
    end
  end

  # Label bawaan galley: format file (PDF, HTML, ...), bukan nama file.
  defp default_label(submission, submission_file_id) do
    with {id, ""} <- Integer.parse(to_string(submission_file_id)),
         %{name: name} <-
           Enum.find(
             AuthorFiles.list(submission, FileStage.production_ready()),
             &(&1.submission_file_id == id)
           ),
         ext when ext != "" <- name |> Path.extname() |> String.trim_leading(".") do
      String.upcase(ext)
    else
      _ -> ""
    end
  end

  @doc "Menghapus galley milik naskah ini. `:ok` atau `{:error, :not_found | :closed}`."
  def remove_galley(%Submission{} = submission, galley_id) when is_integer(galley_id) do
    pub = publication(submission)

    cond do
      not editable?(submission) ->
        {:error, :closed}

      is_nil(pub) ->
        {:error, :not_found}

      true ->
        {count, _} =
          Repo.delete_all(
            from g in PublicationGalley,
              where: g.galley_id == ^galley_id and g.publication_id == ^pub.publication_id
          )

        if count == 1 do
          Repo.delete_all(
            from s in "publication_galley_settings", where: s.galley_id == ^galley_id
          )

          :ok
        else
          {:error, :not_found}
        end
    end
  end

  def remove_galley(_submission, _id), do: {:error, :not_found}

  @doc "File production ready yang bisa dipilih untuk galley."
  def galley_candidates(%Submission{} = submission),
    do: AuthorFiles.list(submission, FileStage.production_ready())

  defp production_file?(submission, file_id) do
    Repo.exists?(
      from sf in SubmissionFile,
        where:
          sf.submission_file_id == ^file_id and sf.submission_id == ^submission.submission_id and
            sf.file_stage == ^FileStage.production_ready()
    )
  end

  # --- issue dan publish --------------------------------------------------------

  @doc """
  Memilih issue untuk artikel ini. Galat: `:closed`, `:invalid_issue`.
  Tidak boleh mengganti issue setelah artikel dijadwalkan atau terbit.
  """
  def assign_issue(%Submission{status: @queued} = submission, journal_id, issue_id) do
    with true <- editable?(submission) || {:error, :closed},
         {id, ""} <- Integer.parse(to_string(issue_id)),
         %{} <- Issues.get(journal_id, id),
         %Publication{} = pub <- publication(submission) || {:error, :closed} do
      pub |> Ecto.Changeset.change(issue_id: id, last_modified: now()) |> Repo.update!()
      :ok
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_issue}
    end
  end

  def assign_issue(_submission, _journal_id, _issue_id), do: {:error, :closed}

  @doc """
  Menjadwalkan atau menerbitkan artikel. `{:ok, :scheduled | :published}` atau
  galat: `:closed`, `:no_issue`.
  """
  def publish(%Submission{} = submission, journal_id, editor) do
    Repo.transaction(fn ->
      current = Repo.get!(Submission, submission.submission_id)
      pub = publication(current)

      cond do
        not editable?(current) or current.status != @queued or is_nil(pub) ->
          Repo.rollback(:closed)

        is_nil(pub.issue_id) or is_nil(Issues.get(journal_id, pub.issue_id)) ->
          Repo.rollback(:no_issue)

        true ->
          issue = Issues.get(journal_id, pub.issue_id)

          if issue.published == 1 do
            publish_now(current, pub, editor)
            :published
          else
            pub
            |> Ecto.Changeset.change(status: @scheduled, last_modified: now())
            |> Repo.update!()

            set_submission_status(current, @scheduled)
            log(current, editor, @event_publish, "publication.event.scheduled")
            :scheduled
          end
      end
    end)
  end

  @doc """
  Mengembalikan artikel yang dijadwalkan atau terbit menjadi belum terbit
  (status queued), seperti "Unschedule" / "Unpublish" di OJS.
  """
  def unpublish(%Submission{} = submission, editor) do
    Repo.transaction(fn ->
      current = Repo.get!(Submission, submission.submission_id)
      pub = publication(current)

      if current.status in [@scheduled, @published] and pub do
        pub |> Ecto.Changeset.change(status: @queued, last_modified: now()) |> Repo.update!()
        set_submission_status(current, @queued)
        log(current, editor, @event_unpublish, "publication.event.unpublished")
        :ok
      else
        Repo.rollback(:closed)
      end
    end)
  end

  @doc false
  # Dipakai saat issue diterbitkan: publikasi terjadwal ikut terbit.
  def publish_scheduled(%Publication{} = pub) do
    submission = Repo.get!(Submission, pub.submission_id)
    publish_now(submission, pub, nil)
  end

  defp publish_now(%Submission{} = submission, %Publication{} = pub, editor) do
    pub
    |> Ecto.Changeset.change(
      status: @published,
      date_published: pub.date_published || Date.utc_today(),
      last_modified: now()
    )
    |> Repo.update!()

    set_submission_status(submission, @published)
    log(submission, editor, @event_publish, "publication.event.published")
  end

  defp set_submission_status(submission, status) do
    submission
    |> Ecto.Changeset.change(status: status, date_last_activity: now(), last_modified: now())
    |> Repo.update!()
  end

  defp log(submission, editor, event_type, message) do
    Repo.insert_all("event_log", [
      %{
        assoc_type: @assoc_submission,
        assoc_id: submission.submission_id,
        user_id: editor && editor.user_id,
        date_logged: now(),
        event_type: event_type,
        message: message,
        is_translated: 0
      }
    ])
  end

  defp now, do: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
end
