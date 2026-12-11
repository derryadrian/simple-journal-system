defmodule SimpleJournalSystemWeb.OjsInfoPagesTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "info-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    %{journal: journal}
  end

  test "halaman About, Masthead, dan Contact tampil dengan header jurnal", %{
    conn: conn,
    journal: j
  } do
    for {path, heading} <- [
          {"about", "About the Journal"},
          {"about/editorialMasthead", "Editorial Masthead"},
          {"about/contact", "Contact"}
        ] do
      html = conn |> get("/#{j.path}/#{path}") |> html_response(200)
      assert html =~ heading
      assert html =~ "journal-page-title"
      assert html =~ "Not specified"
    end
  end

  test "Submissions menawarkan login bagi pengunjung", %{conn: conn, journal: j} do
    html = conn |> get("/#{j.path}/about/submissions") |> html_response(200)
    assert html =~ "Author Guidelines"
    assert html =~ "/users/log-in"
    refute html =~ "Make a new submission"
  end

  test "Submissions menautkan ke wizard bagi user yang login", %{conn: conn, journal: j} do
    author = author_fixture(j.journal_id)

    html =
      conn |> log_in_user(author) |> get("/#{j.path}/about/submissions") |> html_response(200)

    assert html =~ "/#{j.path}/submission"
    assert html =~ "Make a new submission"
  end

  test "jurnal yang tidak ada memberi 404", %{conn: conn} do
    assert conn |> get("/tidak-ada-xyz/about") |> response(404)
  end

  test "home jurnal memakai layout anjay dengan sidebar", %{conn: conn, journal: j} do
    html = conn |> get("/#{j.path}") |> html_response(200)
    assert html =~ "js-sidebar"
    assert html =~ "Make a Submission"
    assert html =~ "/#{j.path}/submission"
  end
end
