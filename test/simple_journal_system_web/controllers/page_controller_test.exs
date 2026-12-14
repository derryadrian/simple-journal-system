defmodule SimpleJournalSystemWeb.PageControllerTest do
  use SimpleJournalSystemWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200)
  end

  test "GET / menautkan ke jurnal yang ada", %{conn: conn} do
    {:ok, journal} =
      SimpleJournalSystem.Journals.create_journal(%{
        path: "home-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    html = conn |> get(~p"/") |> html_response(200)
    assert html =~ ~s(href="/#{journal.path}")
    assert html =~ ~s(href="/#{journal.path}/issue/current")
    assert html =~ "journal-card"
  end
end
