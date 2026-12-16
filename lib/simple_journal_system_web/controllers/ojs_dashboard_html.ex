defmodule SimpleJournalSystemWeb.OjsDashboardHTML do
  @moduledoc """
  Templates dashboard OJS yang dipindahkan dari tema anjay.
  """

  use SimpleJournalSystemWeb, :html

  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Submissions.EditorDashboard

  embed_templates "ojs_dashboard_html/*"

  def view_label(view_id), do: AuthorDashboard.view_label(view_id)

  def editorial_view_label(view_id), do: EditorDashboard.view_label(view_id)

  @doc "Alamat daftar editorial dengan parameter saring/urut (nilai kosong dibuang)."
  def editorial_path(journal, view, params) do
    query =
      [currentViewId: view, q: params[:q], stage: params[:stage], sort: params[:sort]]
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
      |> URI.encode_query()

    "/#{journal.path}/dashboard/editorial?#{query}"
  end

  @doc "Urutan berikutnya saat judul kolom diklik: naik, lalu turun."
  def next_sort(current, "id"), do: if(current == "id_desc", do: "id_asc", else: "id_desc")

  def next_sort(current, "days"),
    do: if(current == "days_desc", do: "days_asc", else: "days_desc")

  @doc "Kelas CSS titik tahap (stage-submission, stage-review, ...)."
  def stage_class(1), do: "stage-submission"
  def stage_class(3), do: "stage-review"
  def stage_class(4), do: "stage-copyediting"
  def stage_class(5), do: "stage-production"
  def stage_class(_), do: "stage-submission"

  @doc "Penulis digabung dengan koma, atau tanda strip kalau belum ada."
  def author_names([]), do: "—"
  def author_names(names), do: Enum.join(names, ", ")

  @doc "Tautan kembali ke daftar naskah sesuai peran."
  def back_path(journal, :editor), do: "/#{journal.path}/dashboard/editorial"
  def back_path(journal, _mode), do: "/#{journal.path}/dashboard/mySubmissions"

  @doc "Huruf awal untuk avatar."
  def initial(name), do: name |> String.first() |> Kernel.||("?") |> String.upcase()

  @doc "Tahap yang ditampilkan di navigasi workflow."
  def stages, do: [{1, "Submission"}, {3, "Review"}, {4, "Copyediting"}, {5, "Production"}]

  @doc "Keadaan satu tahap di sidebar: sudah lewat, sedang berjalan, atau belum."
  def stage_state(id, current) when id < current, do: "completed"
  def stage_state(id, current) when id == current, do: "active"
  def stage_state(_id, _current), do: "upcoming"

  @doc """
  Teks dari isi HTML (abstrak, komentar): tag dibuang, paragraf dan `<br>` jadi
  baris baru, entitas umum dikembalikan. Aman ditampilkan karena tetap di-escape.
  """
  def plain_text(nil), do: ""

  def plain_text(html) when is_binary(html) do
    html
    |> String.replace(~r{</p\s*>|<br\s*/?>}i, "\n")
    |> String.replace(~r{<[^>]*>}, "")
    |> String.replace("&nbsp;", " ")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&amp;", "&")
    |> String.trim()
  end

  def plain_text(other), do: to_string(other)

  @doc "Belum ada manager atau sub-editor yang ditugaskan."
  def needs_editor?(participants) do
    not Enum.any?(participants, &(&1.role_id in [16, 17]))
  end

  @doc "Status review round yang dibaca editor."
  def round_status(nil), do: SimpleJournalSystem.Ojs.ReviewRoundStatus.name(6)
  def round_status(status), do: SimpleJournalSystem.Ojs.ReviewRoundStatus.name(status)

  @doc "Tanggal untuk ditampilkan (YYYY-MM-DD), atau strip."
  def short_date(nil), do: "—"
  def short_date(%NaiveDateTime{} = dt), do: dt |> NaiveDateTime.to_date() |> Date.to_iso8601()

  @doc "Tautan unduh file naskah untuk editor."
  def file_path(journal, submission, file) do
    "/#{journal.path}/dashboard/editorial/#{submission.submission_id}/files/#{file.submission_file_id}"
  end
end
