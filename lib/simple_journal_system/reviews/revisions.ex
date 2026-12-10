defmodule SimpleJournalSystem.Reviews.Revisions do
  @moduledoc """
  File revisi dari author pada tahap review (`file_stage` 15, review revision),
  dihubungkan ke review round lewat `review_round_files`.

  Author hanya boleh mengunggah saat status round "revisions requested" atau
  "resubmit for review" (atau sudah ada revisi yang masuk). Setelah revisi
  pertama masuk, status round menjadi "revisions submitted" (11) atau
  "resubmit for review submitted" (15), seperti OJS.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.Assignments
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Reviews.ReviewRoundFile
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.AuthorFiles
  alias SimpleJournalSystem.Submissions.FileStorage
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  # revisions_requested, resubmit_for_review, revisions_submitted, resubmit_for_review_submitted
  @open_statuses [1, 2, 11, 15]

  @doc "Apakah author boleh mengunggah atau menghapus revisi sekarang."
  def open?(%Submission{status: 1, stage_id: 3} = submission) do
    case Assignments.current_round(submission) do
      %ReviewRound{status: status} -> status in @open_statuses
      _ -> false
    end
  end

  def open?(_submission), do: false

  @doc "Daftar file revisi di round terakhir."
  def list(%Submission{} = submission) do
    case Assignments.current_round(submission) do
      nil ->
        []

      round ->
        in_round =
          Repo.all(
            from rrf in ReviewRoundFile,
              where: rrf.review_round_id == ^round.review_round_id,
              select: rrf.submission_file_id
          )

        submission
        |> AuthorFiles.list(FileStage.review_revision())
        |> Enum.filter(&(&1.submission_file_id in in_round))
    end
  end

  @doc """
  Mengunggah file revisi. Galat: `:closed`, `:not_authorized`, `:invalid_genre`,
  `:invalid_type`, `:invalid_pdf`, atau alasan dari database.
  """
  def add(user, %Submission{} = submission, %Plug.Upload{} = upload, genre_id) do
    with true <-
           Submissions.author_owns_submission?(submission.submission_id, user.user_id) ||
             {:error, :not_authorized},
         true <- open?(submission) || {:error, :closed},
         {:ok, genre_id} <- validate_genre(submission, genre_id),
         {:ok, relative_path, mimetype} <-
           FileStorage.store_upload(upload.path, submission.submission_id, upload.filename) do
      round = Assignments.current_round(submission)

      result =
        Submissions.create_submission_file(
          submission,
          %{path: relative_path, mimetype: mimetype},
          %{
            file_stage: FileStage.review_revision(),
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

          Repo.insert!(%ReviewRoundFile{
            submission_id: submission.submission_id,
            review_round_id: round.review_round_id,
            stage_id: 3,
            submission_file_id: sf.submission_file_id
          })

          mark_submitted(round)
          {:ok, sf}

        {:error, reason} ->
          FileStorage.delete(relative_path)
          {:error, reason}
      end
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Menghapus file revisi milik naskah ini. `:ok` atau `{:error, :not_found | :closed}`."
  def remove(user, %Submission{} = submission, submission_file_id)
      when is_integer(submission_file_id) do
    cond do
      not Submissions.author_owns_submission?(submission.submission_id, user.user_id) ->
        {:error, :not_found}

      not open?(submission) ->
        {:error, :closed}

      true ->
        round = Assignments.current_round(submission)

        row =
          Repo.one(
            from sf in SubmissionFile,
              join: rrf in ReviewRoundFile,
              on: rrf.submission_file_id == sf.submission_file_id,
              join: f in SimpleJournalSystem.Submissions.File,
              on: f.file_id == sf.file_id,
              where:
                sf.submission_file_id == ^submission_file_id and
                  sf.submission_id == ^submission.submission_id and
                  sf.file_stage == ^FileStage.review_revision() and
                  rrf.review_round_id == ^round.review_round_id,
              select: {sf, f}
          )

        case row do
          nil ->
            {:error, :not_found}

          {sf, file} ->
            {:ok, _} =
              Repo.transaction(fn ->
                Repo.delete_all(
                  from r in ReviewRoundFile, where: r.submission_file_id == ^sf.submission_file_id
                )

                Repo.delete_all(
                  from s in "submission_file_settings",
                    where: s.submission_file_id == ^sf.submission_file_id
                )

                Repo.delete!(sf)

                unless Repo.exists?(from x in SubmissionFile, where: x.file_id == ^file.file_id) do
                  Repo.delete!(file)
                  FileStorage.delete(file.path)
                end

                unmark_submitted(round)
              end)

            :ok
        end
    end
  end

  def remove(_user, _submission, _id), do: {:error, :not_found}

  # revisions_requested -> revisions_submitted, resubmit -> resubmit submitted
  defp mark_submitted(%ReviewRound{status: 1} = round), do: set_status(round, 11)
  defp mark_submitted(%ReviewRound{status: 2} = round), do: set_status(round, 15)
  defp mark_submitted(round), do: round

  # Bila revisi terakhir dihapus, kembali ke status sebelum ada revisi.
  defp unmark_submitted(%ReviewRound{review_round_id: id}) do
    round = Repo.get!(ReviewRound, id)

    if list_count(round) == 0 do
      case round.status do
        11 -> set_status(round, 1)
        15 -> set_status(round, 2)
        _ -> round
      end
    end
  end

  defp list_count(%ReviewRound{review_round_id: id}) do
    Repo.aggregate(
      from(rrf in ReviewRoundFile,
        join: sf in SubmissionFile,
        on: sf.submission_file_id == rrf.submission_file_id,
        where: rrf.review_round_id == ^id and sf.file_stage == ^FileStage.review_revision()
      ),
      :count
    )
  end

  defp set_status(round, status),
    do: round |> Ecto.Changeset.change(status: status) |> Repo.update!()

  defp validate_genre(submission, genre_id) do
    allowed = Enum.map(AuthorFiles.genres(submission.context_id, submission.locale), & &1.id)

    case Integer.parse(to_string(genre_id)) do
      {id, ""} -> if id in allowed, do: {:ok, id}, else: {:error, :invalid_genre}
      _ -> {:error, :invalid_genre}
    end
  end
end
