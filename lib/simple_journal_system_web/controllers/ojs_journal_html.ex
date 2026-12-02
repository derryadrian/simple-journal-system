defmodule SimpleJournalSystemWeb.OjsJournalHTML do
  @moduledoc """
  Templates for OJS pages ported from the anjay landing site.
  """

  use SimpleJournalSystemWeb, :html

  embed_templates "ojs_journal_html/*"
end
