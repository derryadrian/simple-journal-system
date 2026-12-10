defmodule SimpleJournalSystem.Submissions.FileStorage do
  @moduledoc """
  Penyimpanan file submission secara privat.
  """

  def store(temp_path, submission_id) do
    upload_dir = Application.fetch_env!(:simple_journal_system, :upload_dir)

    filename = "#{Ecto.UUID.generate()}.pdf"
    relative_path = Path.join(["submissions", to_string(submission_id), filename])
    destination = Path.join(upload_dir, relative_path)

    with :ok <- validate_pdf(temp_path),
         :ok <- File.mkdir_p(Path.dirname(destination)),
         :ok <- File.cp(temp_path, destination) do
      {:ok, relative_path}
    end
  end

  @allowed_types %{
    ".pdf" => "application/pdf",
    ".doc" => "application/msword",
    ".docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    ".odt" => "application/vnd.oasis.opendocument.text",
    ".txt" => "text/plain"
  }

  @doc """
  Menyimpan file unggahan author (PDF, DOC, DOCX, ODT, TXT).

  Mengembalikan `{:ok, path_relatif, mimetype}` atau `{:error, :invalid_type}` /
  `{:error, :invalid_pdf}`. File PDF diperiksa isinya, bukan hanya namanya.
  """
  def store_upload(temp_path, submission_id, original_name) do
    extension = original_name |> Path.extname() |> String.downcase()

    case Map.fetch(@allowed_types, extension) do
      {:ok, mimetype} ->
        upload_dir = Application.fetch_env!(:simple_journal_system, :upload_dir)

        relative_path =
          Path.join(["submissions", to_string(submission_id), Ecto.UUID.generate() <> extension])

        destination = Path.join(upload_dir, relative_path)

        with :ok <- validate_content(extension, temp_path),
             :ok <- File.mkdir_p(Path.dirname(destination)),
             :ok <- File.cp(temp_path, destination) do
          {:ok, relative_path, mimetype}
        end

      :error ->
        {:error, :invalid_type}
    end
  end

  defp validate_content(".pdf", path), do: validate_pdf(path)
  defp validate_content(_extension, _path), do: :ok

  @doc """
  Lokasi file di disk untuk path relatif dari database, atau `:error` bila path
  keluar dari folder unggahan atau file tidak ada.
  """
  def absolute_path(relative_path) when is_binary(relative_path) do
    upload_dir = Path.expand(Application.fetch_env!(:simple_journal_system, :upload_dir))
    path = Path.expand(relative_path, upload_dir)

    if String.starts_with?(path, upload_dir <> "/") and File.regular?(path) do
      {:ok, path}
    else
      :error
    end
  end

  def absolute_path(_), do: :error

  def delete(relative_path) do
    upload_dir = Application.fetch_env!(:simple_journal_system, :upload_dir)
    path = Path.expand(relative_path, upload_dir)

    if String.starts_with?(path, Path.expand(upload_dir) <> "/") do
      File.rm(path)
    else
      {:error, :invalid_path}
    end
  end

  defp validate_pdf(path) do
    case File.open(path, [:read, :binary]) do
      {:ok, file} ->
        result =
          case IO.binread(file, 5) do
            "%PDF-" -> :ok
            _ -> {:error, :invalid_pdf}
          end

        File.close(file)
        result

      {:error, reason} ->
        {:error, reason}
    end
  end
end
