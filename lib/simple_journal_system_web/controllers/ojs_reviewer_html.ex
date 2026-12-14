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

  @doc "Kelas stepper: langkah yang sedang aktif, atau yang sudah dilewati."
  def step_class(current, n) when is_integer(current) and n == current, do: "active"
  def step_class(current, n) when is_integer(current) and n < current, do: "done"
  def step_class(_current, _n), do: nil

  @doc "Judul halaman: nama naskah selama review masih berjalan."
  def page_title(%{step: step, title: title}) when step in [1, 2, 3], do: "Review: " <> title
  def page_title(_detail), do: "Submission Review"

  def pill_class(%{step: 4}), do: "done"
  def pill_class(_detail), do: nil
end
