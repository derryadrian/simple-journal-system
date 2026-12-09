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

  @doc "Belum ada manager atau sub-editor yang ditugaskan."
  def needs_editor?(participants) do
    not Enum.any?(participants, &(&1.role_id in [16, 17]))
  end

  @doc "Status review round yang dibaca editor."
  def round_status(6), do: "Pending Reviewers"
  def round_status(nil), do: "Pending Reviewers"
  def round_status(_), do: "In progress"
end
