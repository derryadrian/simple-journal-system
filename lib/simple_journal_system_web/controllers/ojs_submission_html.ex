defmodule SimpleJournalSystemWeb.OjsSubmissionHTML do
  @moduledoc """
  Templates wizard submission yang dipindahkan dari tema anjay.
  """

  use SimpleJournalSystemWeb, :html

  embed_templates "ojs_submission_html/*"

  @steps [
    {"details", "Details"},
    {"files", "Upload Files"},
    {"contributors", "Contributors"},
    {"editors", "For the Editors"},
    {"review", "Review"}
  ]

  def steps, do: @steps

  def step_title("details"), do: "Enter Details"
  def step_title("files"), do: "Upload Files"
  def step_title("contributors"), do: "Add Contributors"
  def step_title("editors"), do: "For the Editors"
  def step_title("review"), do: "Review and Submit"
  def step_title(_), do: "Submission"

  @doc "Langkah selesai kalau datanya sudah terisi. Baru Details yang bisa dicek."
  def step_done?("details", draft), do: draft.title != "" and draft.abstract != ""
  def step_done?(_step, _draft), do: false

  def form_value(form, key), do: Map.get(form, key, "")
end
