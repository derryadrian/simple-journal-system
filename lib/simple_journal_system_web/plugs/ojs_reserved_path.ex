defmodule SimpleJournalSystemWeb.Plugs.OjsReservedPath do
  @moduledoc """
  Returns 404 for reserved top-level paths so the OJS catch-all journal scope
  does not shadow existing SJS routes or static assets.
  """

  @behaviour Plug

  import Plug.Conn

  @reserved ~w(
    users admin author editor reviewer manager dev api assets images fonts css js
    live websocket favicon.ico robots.txt dashboard submission review profile
    login register logout journal ojs-assets
  )

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case conn.path_params["journal_path"] do
      path when path in @reserved ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(404, "Not Found")
        |> halt()

      _ ->
        conn
    end
  end
end
