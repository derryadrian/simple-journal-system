defmodule SimpleJournalSystem.Submissions.AuthorFiles do
  @moduledoc """
  File naskah yang diunggah author pada langkah "Upload Files" (file stage
  `SUBMISSION`, 2). Nama asli file disimpan di `submission_file_settings`
  (setting `name`), seperti di OJS.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.User
  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.FileStorage
  alias SimpleJournalSystem.Submissions.Genre
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @doc "Jenis file yang boleh dipilih author: `[%{id: 1, name: \"Article Text\"}]`."
  def genres(context_id, locale) do
    ids =
      Repo.all(
        from g in Genre,
          where: g.context_id == ^context_id and g.enabled == 1 and g.dependent == 0,
          order_by: [asc: g.seq, asc: g.genre_id],
          select: g.genre_id
      )

    names = genre_names(ids)

    Enum.map(ids, fn id ->
      %{id: id, name: pick(Map.get(names, id, []), locale) || "Genre #{id}"}
    end)
  end

  @doc "Daftar file naskah milik naskah ini pada tahap file tertentu (bawaan: submission)."
  def list(%Submission{} = submission, file_stage \\ FileStage.submission()) do
    rows =
      Repo.all(
        from sf in SubmissionFile,
          join: f in SimpleJournalSystem.Submissions.File,
          on: f.file_id == sf.file_id,
          where:
            sf.submission_id == ^submission.submission_id and
              sf.file_stage == ^file_stage,
          order_by: [asc: sf.submission_file_id],
          select: %{
            submission_file_id: sf.submission_file_id,
            genre_id: sf.genre_id,
            mimetype: f.mimetype,
            created_at: sf.created_at
          }
      )

    names = file_names(Enum.map(rows, & &1.submission_file_id))

    genre_names =
      Map.new(genres(submission.context_id, submission.locale), fn g -> {g.id, g.name} end)

    Enum.map(rows, fn row ->
      row
      |> Map.put(
        :name,
        pick(Map.get(names, row.submission_file_id, []), submission.locale) ||
          "File #{row.submission_file_id}"
      )
      |> Map.put(:genre, Map.get(genre_names, row.genre_id))
    end)
  end

  @doc """
  Menyimpan file unggahan (`%Plug.Upload{}`) sebagai file naskah.

  Galat: `:invalid_genre`, `:invalid_type`, `:invalid_pdf`, atau alasan dari database.
  """
  def add(%User{} = user, %Submission{} = submission, %Plug.Upload{} = upload, genre_id) do
    with {:ok, genre_id} <- validate_genre(submission, genre_id),
         {:ok, relative_path, mimetype} <-
           FileStorage.store_upload(upload.path, submission.submission_id, upload.filename) do
      result =
        Submissions.create_author_submission_file(
          user,
          submission.submission_id,
          %{path: relative_path, mimetype: mimetype},
          %{
            file_stage: FileStage.submission(),
            genre_id: genre_id,
            uploader_user_id: user.user_id
          }
        )

      case result do
        {:ok, %{submission_file: submission_file}} ->
          Repo.insert_all("submission_file_settings", [
            %{
              submission_file_id: submission_file.submission_file_id,
              locale: submission.locale || "",
              setting_name: "name",
              setting_value: Path.basename(upload.filename)
            }
          ])

          {:ok, submission_file}

        {:error, reason} ->
          FileStorage.delete(relative_path)
          {:error, reason}
      end
    end
  end

  @doc "Menghapus file naskah milik naskah ini. `:ok` atau `{:error, :not_found}`."
  def remove(%Submission{} = submission, submission_file_id) do
    row =
      Repo.one(
        from sf in SubmissionFile,
          join: f in SimpleJournalSystem.Submissions.File,
          on: f.file_id == sf.file_id,
          where:
            sf.submission_file_id == ^submission_file_id and
              sf.submission_id == ^submission.submission_id and
              sf.file_stage == ^FileStage.submission(),
          select: {sf, f}
      )

    case row do
      nil ->
        {:error, :not_found}

      {submission_file, file} ->
        {:ok, _} =
          Repo.transaction(fn ->
            Repo.delete_all(
              from s in "submission_file_settings",
                where: s.submission_file_id == ^submission_file.submission_file_id
            )

            Repo.delete!(submission_file)

            unless Repo.exists?(from sf in SubmissionFile, where: sf.file_id == ^file.file_id) do
              Repo.delete!(file)
              FileStorage.delete(file.path)
            end
          end)

        :ok
    end
  end

  defp validate_genre(submission, genre_id) do
    allowed = Enum.map(genres(submission.context_id, submission.locale), & &1.id)

    case parse_int(genre_id) do
      id when is_integer(id) ->
        if id in allowed, do: {:ok, id}, else: {:error, :invalid_genre}

      _ ->
        {:error, :invalid_genre}
    end
  end

  # Nama genre per bahasa: %{genre_id => [{locale, value}]}.
  defp genre_names([]), do: %{}

  defp genre_names(ids) do
    from(s in "genre_settings",
      where: s.genre_id in ^ids and s.setting_name == "name",
      select: {s.genre_id, s.locale, s.setting_value}
    )
    |> Repo.all()
    |> group_values()
  end

  # Nama file per bahasa: %{submission_file_id => [{locale, value}]}.
  defp file_names([]), do: %{}

  defp file_names(ids) do
    from(s in "submission_file_settings",
      where: s.submission_file_id in ^ids and s.setting_name == "name",
      select: {s.submission_file_id, s.locale, s.setting_value}
    )
    |> Repo.all()
    |> group_values()
  end

  defp group_values(rows) do
    Enum.group_by(rows, &elem(&1, 0), fn {_id, locale, value} -> {locale, value} end)
  end

  defp pick(values, locale) do
    case List.keyfind(values, locale || "", 0) do
      {_locale, value} when value not in [nil, ""] ->
        value

      _ ->
        Enum.find_value(values, fn {_l, value} -> if value not in [nil, ""], do: value end)
    end
  end

  defp parse_int(value) when is_integer(value), do: value

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp parse_int(_value), do: nil
end
