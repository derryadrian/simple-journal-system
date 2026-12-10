defmodule SimpleJournalSystemWeb.OjsReviewerHTML do
  @moduledoc """
  Templates halaman reviewer (daftar tugas dan halaman review).
  """

  use SimpleJournalSystemWeb, :html

  alias SimpleJournalSystem.Reviews.ReviewerFlow

  embed_templates "ojs_reviewer_html/*"

  def view_label(view_id), do: ReviewerFlow.view_label(view_id)

  @doc "Tanggal untuk ditampilkan (YYYY-MM-DD), atau strip."
  def short_date(nil), do: "—"
  def short_date(%NaiveDateTime{} = dt), do: dt |> NaiveDateTime.to_date() |> Date.to_iso8601()

  @steps [{1, "Request"}, {2, "Guidelines"}, {3, "Download & Review"}, {4, "Completion"}]
  def steps, do: @steps
end
