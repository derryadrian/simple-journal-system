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

  @cover_types %{
    ".png" => "image/png",
    ".jpg" => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".gif" => "image/gif",
    ".webp" => "image/webp"
  }
  @cover_max_bytes 2 * 1024 * 1024

  @doc """
  Memeriksa gambar sampul: ekstensi (PNG, JPG, GIF, WEBP), isi file sesuai
  ekstensinya, dan ukuran paling besar 2 MB.
  """
  def check_cover(temp_path, original_name) do
    extension = original_name |> Path.extname() |> String.downcase()

    with true <- Map.has_key?(@cover_types, extension) || {:error, :cover_type},
         {:ok, %{size: size}} <- File.stat(temp_path),
         true <- size <= @cover_max_bytes || {:error, :cover_size},
         {:ok, header} <- read_header(temp_path),
         true <- cover_header?(extension, header) || {:error, :cover_type} do
      :ok
    else
      {:error, _} = error -> error
      _ -> {:error, :cover_type}
    end
  end

  @doc "Menyimpan sampul issue. `{:ok, path_relatif}`."
  def store_cover(temp_path, issue_id, original_name) do
    extension = original_name |> Path.extname() |> String.downcase()
    upload_dir = Application.fetch_env!(:simple_journal_system, :upload_dir)

    relative_path =
      Path.join(["issues", to_string(issue_id), "cover-" <> Ecto.UUID.generate() <> extension])

    destination = Path.join(upload_dir, relative_path)

    with :ok <- check_cover(temp_path, original_name),
         :ok <- File.mkdir_p(Path.dirname(destination)),
         :ok <- File.cp(temp_path, destination) do
      {:ok, relative_path}
    end
  end

  @doc "Content-type gambar sampul menurut ekstensi path-nya."
  def cover_content_type(path),
    do:
      Map.get(
        @cover_types,
        path |> Path.extname() |> String.downcase(),
        "application/octet-stream"
      )

  defp read_header(path) do
    case File.open(path, [:read, :binary], &IO.binread(&1, 12)) do
      {:ok, data} when is_binary(data) -> {:ok, data}
      _ -> {:error, :cover_type}
    end
  end

  defp cover_header?(".png", <<0x89, "PNG", _::binary>>), do: true
  defp cover_header?(ext, <<0xFF, 0xD8, 0xFF, _::binary>>) when ext in [".jpg", ".jpeg"], do: true
  defp cover_header?(".gif", <<"GIF8", _::binary>>), do: true
  defp cover_header?(".webp", <<"RIFF", _::binary-size(4), "WEBP">>), do: true
  defp cover_header?(_ext, _header), do: false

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
