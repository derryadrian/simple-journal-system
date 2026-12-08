defmodule SimpleJournalSystemWeb.OjsDashboardControllerTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Submissions

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "ojs-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    %{journal: journal}
  end

  defp start_titled(user, journal, title) do
    {:ok, result} = Submissions.start_submission(user, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(
        result.submission.submission_id,
        user.user_id,
        %{"title" => title, "abstract" => "Abstrak"}
      )

    result.submission
  end

  describe "GET /:journal_path/dashboard/mySubmissions" do
    test "belum login diarahkan ke halaman login", %{conn: conn, journal: journal} do
      conn = get(conn, "/#{journal.path}/dashboard/mySubmissions")

      assert redirected_to(conn) == "/users/log-in"
    end

    test "404 untuk jurnal yang tidak ada", %{conn: conn} do
      user = user_fixture()
      conn = conn |> log_in_user(user) |> get("/tidak-ada-jurnal/dashboard/mySubmissions")

      assert response(conn, 404)
    end

    test "403 untuk user yang bukan author di jurnal ini", %{conn: conn, journal: journal} do
      user = user_fixture()
      conn = conn |> log_in_user(user) |> get("/#{journal.path}/dashboard/mySubmissions")

      assert response(conn, 403)
    end

    test "author melihat naskahnya sendiri di Active Submissions", %{conn: conn, journal: journal} do
      author = author_fixture(journal.journal_id)
      start_titled(author, journal, "Judul Naskah Saya")

      html =
        conn
        |> log_in_user(author)
        |> get("/#{journal.path}/dashboard/mySubmissions")
        |> html_response(200)

      assert html =~ "Active Submissions (1)"
      assert html =~ "Judul Naskah Saya"
      assert html =~ "/ojs-assets/ojs.css"
      assert html =~ "data-ojs-collapse"
    end

    test "naskah yang belum dikirim muncul sebagai Incomplete", %{conn: conn, journal: journal} do
      author = author_fixture(journal.journal_id)
      start_titled(author, journal, "Masih Draft")

      html =
        conn
        |> log_in_user(author)
        |> get("/#{journal.path}/dashboard/mySubmissions?currentViewId=incomplete-submissions")
        |> html_response(200)

      assert html =~ "Incomplete Submissions (1)"
      assert html =~ "Masih Draft"
      assert html =~ "Complete Submission"
    end

    test "tidak menampilkan naskah milik author lain", %{conn: conn, journal: journal} do
      author = author_fixture(journal.journal_id)
      other = author_fixture(journal.journal_id)
      start_titled(other, journal, "Punya Orang Lain")

      html =
        conn
        |> log_in_user(author)
        |> get("/#{journal.path}/dashboard/mySubmissions")
        |> html_response(200)

      refute html =~ "Punya Orang Lain"
      assert html =~ "Active Submissions (0)"
    end

    test "Revisions Requested hanya berisi naskah dengan round status revisions requested",
         %{conn: conn, journal: journal} do
      author = author_fixture(journal.journal_id)
      revised = start_titled(author, journal, "Perlu Revisi")
      _plain = start_titled(author, journal, "Biasa Saja")

      Repo.insert!(%ReviewRound{
        submission_id: revised.submission_id,
        stage_id: 3,
        round: 1,
        status: 1
      })

      html =
        conn
        |> log_in_user(author)
        |> get("/#{journal.path}/dashboard/mySubmissions?currentViewId=revisions-requested")
        |> html_response(200)

      assert html =~ "Revisions Requested (1)"
      assert html =~ "Perlu Revisi"
      refute html =~ "Biasa Saja"
    end

    test "view yang tidak dikenal memakai Active Submissions", %{conn: conn, journal: journal} do
      author = author_fixture(journal.journal_id)

      html =
        conn
        |> log_in_user(author)
        |> get("/#{journal.path}/dashboard/mySubmissions?currentViewId=ngawur")
        |> html_response(200)

      assert html =~ "Active Submissions (0)"
    end
  end
end
