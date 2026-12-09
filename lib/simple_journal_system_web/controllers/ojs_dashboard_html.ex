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
end
