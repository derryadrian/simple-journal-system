defmodule SimpleJournalSystem.Submissions.Copyediting do
  @moduledoc """
  Tahap Copyediting: copyeditor (atau editor) mengunggah file hasil copyedit
  (`file_stage` 9). File "draft" dari keputusan Accept ada di `file_stage` 6.
  Setelah selesai, editor memilih "Send To Production" (lihat `Decisions`).

  Yang boleh mengunggah dan menghapus: user yang boleh membuka naskah sebagai
  editor (Admin, Manager, atau peserta yang ditugaskan). Pemeriksaan akses
  dilakukan pemanggil lewat `Workflow.access/3`.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.AuthorFiles
  alias SimpleJournalSystem.Submissions.FileStorage
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @doc "Apakah naskah sedang di tahap Copyediting dan masih aktif."
  def open?(%Submission{status: 1, stage_id: 4}), do: true
  def open?(_submission), do: false

  @doc "Daftar file hasil copyedit."
  def list(%Submission{} = submission), do: AuthorFiles.list(submission, FileStage.copyedit())

  @doc """
  Mengunggah file hasil copyedit. Galat: `:closed`, `:invalid_genre`,
  `:invalid_type`, `:invalid_pdf`, atau alasan dari database.
  """
  def add(user, %Submission{} = submission, %Plug.Upload{} = upload, genre_id) do
    with true <- open?(submission) || {:error, :closed},
         {:ok, genre_id} <- validate_genre(submission, genre_id),
         {:ok, relative_path, mimetype} <-
           FileStorage.store_upload(upload.path, submission.submission_id, upload.filename) do
      result =
        Submissions.create_submission_file(
          submission,
          %{path: relative_path, mimetype: mimetype},
          %{
            file_stage: FileStage.copyedit(),
            genre_id: genre_id,
            uploader_user_id: user.user_id
          }
        )

      case result do
        {:ok, %{submission_file: sf}} ->
          Repo.insert_all("submission_file_settings", [
            %{
              submission_file_id: sf.submission_file_id,
              locale: submission.locale || "",
              setting_name: "name",
              setting_value: Path.basename(upload.filename)
            }
          ])

          {:ok, sf}

        {:error, reason} ->
          FileStorage.delete(relative_path)
          {:error, reason}
      end
    end
  end

  @doc "Menghapus file hasil copyedit. `:ok` atau `{:error, :not_found | :closed}`."
  def remove(%Submission{} = submission, submission_file_id)
      when is_integer(submission_file_id) do
    if open?(submission) do
      row =
        Repo.one(
          from sf in SubmissionFile,
            join: f in SimpleJournalSystem.Submissions.File,
            on: f.file_id == sf.file_id,
            where:
              sf.submission_file_id == ^submission_file_id and
                sf.submission_id == ^submission.submission_id and
                sf.file_stage == ^FileStage.copyedit(),
            select: {sf, f}
        )

      case row do
        nil ->
          {:error, :not_found}

        {sf, file} ->
          {:ok, _} =
            Repo.transaction(fn ->
              Repo.delete_all(
                from s in "submission_file_settings",
                  where: s.submission_file_id == ^sf.submission_file_id
              )

              Repo.delete!(sf)

              unless Repo.exists?(from x in SubmissionFile, where: x.file_id == ^file.file_id) do
                Repo.delete!(file)
                FileStorage.delete(file.path)
              end
            end)

          :ok
      end
    else
      {:error, :closed}
    end
  end

  def remove(_submission, _id), do: {:error, :not_found}

  defp validate_genre(submission, genre_id) do
    allowed = Enum.map(AuthorFiles.genres(submission.context_id, submission.locale), & &1.id)

    case Integer.parse(to_string(genre_id)) do
      {id, ""} -> if id in allowed, do: {:ok, id}, else: {:error, :invalid_genre}
      _ -> {:error, :invalid_genre}
    end
  end
end
