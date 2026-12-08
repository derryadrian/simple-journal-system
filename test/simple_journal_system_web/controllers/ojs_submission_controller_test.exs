defmodule SimpleJournalSystemWeb.OjsSubmissionControllerTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "ojs-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    # Seperti jurnal OJS yang sudah mengisi checklist dan privacy statement.
    for {name, value} <- [
          {"submissionChecklist", "<ul><li>Naskah belum pernah terbit</li></ul>"},
          {"privacyStatement", "<p>Data dipakai untuk jurnal ini saja.</p>"}
        ] do
      Repo.insert_all("journal_settings", [
        %{
          journal_id: journal.journal_id,
          locale: "en",
          setting_name: name,
          setting_value: value
        }
      ])
    end

    author = author_fixture(journal.journal_id)
    %{journal: journal, author: author}
  end

  @valid %{"title" => "Judul Baru", "checklist_agreed" => "1", "privacy_consent" => "1"}

  defp begin_submission(conn, journal, author, form \\ @valid) do
    conn
    |> log_in_user(author)
    |> post("/#{journal.path}/submission", %{"submission" => form})
  end

  defp wizard_id(conn) do
    [_, id] = Regex.run(~r{/submission/wizard/(\d+)}, redirected_to(conn))
    String.to_integer(id)
  end

  describe "GET /:journal_path/submission" do
    test "belum login diarahkan ke login", %{conn: conn, journal: journal} do
      assert conn |> get("/#{journal.path}/submission") |> redirected_to() == "/users/log-in"
    end

    test "403 untuk user yang bukan author", %{conn: conn, journal: journal} do
      conn = conn |> log_in_user(user_fixture()) |> get("/#{journal.path}/submission")
      assert response(conn, 403)
    end

    test "menampilkan halaman Make a Submission", %{conn: conn, journal: journal, author: author} do
      html =
        conn |> log_in_user(author) |> get("/#{journal.path}/submission") |> html_response(200)

      assert html =~ "Make a Submission"
      assert html =~ "Begin Submission"
      assert html =~ "Submission Checklist"
    end
  end

  describe "checklist dan privacy mengikuti pengaturan jurnal" do
    test "teks checklist diambil dari journal_settings", %{
      conn: conn,
      journal: journal,
      author: author
    } do
      html =
        conn |> log_in_user(author) |> get("/#{journal.path}/submission") |> html_response(200)

      assert html =~ "Naskah belum pernah terbit"
      assert html =~ "Privacy Consent"
    end

    test "jurnal tanpa checklist dan privacy statement tidak memintanya" do
      {:ok, bare} =
        Journals.create_journal(%{
          path: "bare-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      author = author_fixture(bare.journal_id)

      conn =
        build_conn()
        |> log_in_user(author)
        |> post("/#{bare.path}/submission", %{"submission" => %{"title" => "Tanpa Syarat"}})

      assert redirected_to(conn) =~ "/submission/wizard/"
    end
  end

  describe "POST /:journal_path/submission" do
    test "membuat naskah dan membuka wizard", %{conn: conn, journal: journal, author: author} do
      conn = begin_submission(conn, journal, author)
      id = wizard_id(conn)

      assert {:ok, draft} = Submissions.get_author_draft(journal.journal_id, id, author.user_id)
      assert draft.title == "Judul Baru"
      assert draft.submission.submission_progress not in [nil, ""]
    end

    test "menolak kalau judul kosong atau checklist belum dicentang", %{
      conn: conn,
      journal: journal,
      author: author
    } do
      conn = begin_submission(conn, journal, author, %{"title" => " "})
      html = html_response(conn, 422)

      assert html =~ "Title is required."
      assert html =~ "You must confirm that your submission meets all of these requirements."
      assert html =~ "You must agree to the privacy statement"
    end

    test "tidak membuat naskah kalau tidak valid", %{conn: conn, journal: journal, author: author} do
      begin_submission(conn, journal, author, %{"title" => ""})

      assert Submissions.list_submissions_for_context(journal.journal_id) == []
    end
  end

  describe "wizard" do
    setup %{conn: conn, journal: journal, author: author} do
      id = conn |> begin_submission(journal, author) |> wizard_id()
      %{id: id}
    end

    test "menampilkan langkah Details dengan judul tersimpan", %{
      conn: conn,
      journal: journal,
      author: author,
      id: id
    } do
      html =
        conn
        |> log_in_user(author)
        |> get("/#{journal.path}/submission/wizard/#{id}")
        |> html_response(200)

      assert html =~ "Enter Details"
      assert html =~ "Judul Baru"
      assert html =~ "Upload Files"
    end

    test "Save for Later menyimpan judul dan abstrak", %{
      conn: conn,
      journal: journal,
      author: author,
      id: id
    } do
      conn =
        conn
        |> log_in_user(author)
        |> put("/#{journal.path}/submission/wizard/#{id}", %{
          "submission" => %{"title" => "Judul Revisi", "abstract" => "Abstrak saya"}
        })

      assert redirected_to(conn) == "/#{journal.path}/submission/wizard/#{id}?step=details"

      {:ok, draft} = Submissions.get_author_draft(journal.journal_id, id, author.user_id)
      assert draft.title == "Judul Revisi"
      assert draft.abstract == "Abstrak saya"
    end

    test "Continue pindah ke langkah berikutnya", %{
      conn: conn,
      journal: journal,
      author: author,
      id: id
    } do
      conn =
        conn
        |> log_in_user(author)
        |> put("/#{journal.path}/submission/wizard/#{id}", %{
          "action" => "continue",
          "submission" => %{"title" => "Judul", "abstract" => "Abstrak"}
        })

      assert redirected_to(conn) == "/#{journal.path}/submission/wizard/#{id}?step=files"
    end

    test "Continue ditolak kalau judul kosong", %{
      conn: conn,
      journal: journal,
      author: author,
      id: id
    } do
      conn =
        conn
        |> log_in_user(author)
        |> put("/#{journal.path}/submission/wizard/#{id}", %{
          "action" => "continue",
          "submission" => %{"title" => "", "abstract" => "Abstrak"}
        })

      assert html_response(conn, 422) =~ "Title is required."
    end

    test "langkah lain menampilkan penanda belum tersedia", %{
      conn: conn,
      journal: journal,
      author: author,
      id: id
    } do
      html =
        conn
        |> log_in_user(author)
        |> get("/#{journal.path}/submission/wizard/#{id}?step=editors")
        |> html_response(200)

      assert html =~ "This step is not available yet."
    end

    test "author lain tidak bisa membuka draft ini", %{conn: conn, journal: journal, id: id} do
      other = author_fixture(journal.journal_id)

      conn = conn |> log_in_user(other) |> get("/#{journal.path}/submission/wizard/#{id}")

      assert response(conn, 404)
    end

    test "id yang bukan angka menghasilkan 404", %{conn: conn, journal: journal, author: author} do
      conn = conn |> log_in_user(author) |> get("/#{journal.path}/submission/wizard/abc")

      assert response(conn, 404)
    end

    test "naskah yang sudah dikirim tidak bisa diedit di wizard", %{
      conn: conn,
      journal: journal,
      author: author,
      id: id
    } do
      submission = Submissions.get_submission!(id)

      SimpleJournalSystem.Repo.update!(
        SimpleJournalSystem.Submissions.Submission.submit_changeset(submission)
      )

      conn = conn |> log_in_user(author) |> get("/#{journal.path}/submission/wizard/#{id}")

      assert redirected_to(conn) == "/#{journal.path}/dashboard/mySubmissions"
    end
  end
end
