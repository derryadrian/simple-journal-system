defmodule SimpleJournalSystemWeb.OjsLayouts do
  @moduledoc """
  Layouts for pages ported from the anjay OJS theme.

  This module is intentionally separate from `SimpleJournalSystemWeb.Layouts`
  so existing SJS pages keep their Tailwind/daisyUI layout while ported OJS
  pages use the standalone OJS stylesheet.
  """

  use SimpleJournalSystemWeb, :html

  embed_templates "ojs_layouts/*"

  @doc "Huruf awal nama user untuk tombol avatar."
  def user_initial(user) do
    (user.username || user.email || "?")
    |> String.first()
    |> String.upcase()
  end
end
