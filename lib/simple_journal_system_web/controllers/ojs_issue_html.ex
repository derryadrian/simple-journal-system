defmodule SimpleJournalSystemWeb.OjsIssueHTML do
  @moduledoc """
  Template halaman pengelolaan issue.
  """

  use SimpleJournalSystemWeb, :html

  embed_templates "ojs_issue_html/*"

  def short_date(nil), do: "—"
  def short_date(%NaiveDateTime{} = dt), do: dt |> NaiveDateTime.to_date() |> Date.to_iso8601()
end
