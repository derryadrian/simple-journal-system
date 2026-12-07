defmodule SimpleJournalSystemWeb.OjsJournalControllerTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "ojs-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    %{journal: journal}
  end

  describe "GET /:journal_path/about/privacy" do
    test "menampilkan halaman untuk jurnal yang ada", %{conn: conn, journal: journal} do
      html = conn |> get("/#{journal.path}/about/privacy") |> html_response(200)

      assert html =~ "Privacy Statement"
      assert html =~ "/ojs-assets/ojs.css"
    end

    test "memuat app.js supaya dropdown berfungsi", %{conn: conn, journal: journal} do
      html = conn |> get("/#{journal.path}/about/privacy") |> html_response(200)

      assert html =~ "/assets/js/app.js"
    end

    test "memakai nama jurnal dari journal_settings", %{conn: conn, journal: journal} do
      Repo.insert_all("journal_settings", [
        %{
          journal_id: journal.journal_id,
          locale: "en",
          setting_name: "name",
          setting_value: "Jurnal Uji Coba"
        }
      ])

      html = conn |> get("/#{journal.path}/about/privacy") |> html_response(200)

      assert html =~ "Jurnal Uji Coba"
    end

    test "jurnal yang tidak ada memberi 404", %{conn: conn} do
      conn = get(conn, "/jurnal-yang-tidak-ada/about/privacy")

      assert response(conn, 404)
    end

    test "jurnal nonaktif memberi 404", %{conn: conn} do
      {:ok, journal} =
        Journals.create_journal(%{
          path: "off-#{System.unique_integer([:positive])}",
          primary_locale: "en",
          enabled: 0
        })

      conn = get(conn, "/#{journal.path}/about/privacy")

      assert response(conn, 404)
    end
  end

  describe "header" do
    test "belum login: menampilkan Login dan Register", %{conn: conn, journal: journal} do
      html = conn |> get("/#{journal.path}/about/privacy") |> html_response(200)

      assert html =~ ~s(href="/users/log-in")
      assert html =~ ~s(href="/users/register")
    end

    test "sudah login: menampilkan username, bukan Login", %{conn: conn, journal: journal} do
      user = user_fixture()

      html =
        conn
        |> log_in_user(user)
        |> get("/#{journal.path}/about/privacy")
        |> html_response(200)

      assert html =~ user.username
      refute html =~ ~s(href="/users/log-in")
    end
  end
end
