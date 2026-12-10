defmodule SimpleJournalSystemWeb.OjsPublicHTML do
  @moduledoc """
  Template halaman publik jurnal (issue, archive, artikel).
  """

  use SimpleJournalSystemWeb, :html

  alias SimpleJournalSystemWeb.OjsJournalHTML

  embed_templates "ojs_public_html/*"

  def short_date(nil), do: ""
  def short_date(%Date{} = d), do: Date.to_iso8601(d)
  def short_date(%NaiveDateTime{} = d), do: d |> NaiveDateTime.to_date() |> Date.to_iso8601()
end
