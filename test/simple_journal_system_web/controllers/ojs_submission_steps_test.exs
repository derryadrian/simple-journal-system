defmodule SimpleJournalSystemWeb.OjsSubmissionStepsTest do
  # Tidak async: tes upload mengubah konfigurasi upload_dir (global).
  use SimpleJournalSystemWeb.ConnCase, async: false

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Genre

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir, conn: conn} do
    previous = Application.get_env(:simple_journal_system, :upload_dir)
    Application.put_env(:simple_journal_system, :upload_dir, tmp_dir)
    on_exit(fn -> Application.put_env(:simple_journal_system, :upload_dir, previous) end)

    {:ok, journal} =
      Journals.create_journal(%{
        path: "ojs-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    genre =
      Repo.insert!(%Genre{
        context_id: journal.journal_id,
        seq: 0,
        enabled: 1,
        category: 1,
        dependent: 0,
        supplementary: 0,
        required: 1,
        entry_key: "SUBMISSION"
      })

    Repo.insert_all("genre_settings", [
      %{
        genre_id: genre.genre_id,
        locale: "en",
        setting_name: "name",
        setting_value: "Article Text",
        setting_type: "string"
      }
    ])

    author = author_fixture(journal.journal_id)

    {:ok, %{submission: submission}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(submission.submission_id, author.user_id, %{
        "title" => "Naskah Uji"
      })

    %{
      conn: log_in_user(conn, author),
      journal: journal,
      genre: genre,
      author: author,
      submission: submission,
      tmp_dir: tmp_dir
    }
  end

  defp base(journal, submission),
    do: "/#{journal.path}/submission/wizard/#{submission.submission_id}"

  defp upload(tmp_dir, name, content) do
    path = Path.join(tmp_dir, "src-#{System.unique_integer([:positive])}")
    File.write!(path, content)
    %Plug.Upload{path: path, filename: name, content_type: "application/octet-stream"}
  end

  describe "langkah Upload Files" do
    test "menampilkan form dan jenis file", %{conn: conn, journal: journal, submission: s} do
      html = conn |> get(base(journal, s) <> "?step=files") |> html_response(200)

      assert html =~ "Upload Files"
      assert html =~ "Article Text"
      assert html =~ "No files have been uploaded yet."
    end

    test "mengunggah PDF dan menampilkannya", ctx do
      %{conn: conn, journal: journal, submission: s, genre: genre, tmp_dir: tmp} = ctx

      response =
        post(conn, base(journal, s) <> "/files", %{
          "file" => upload(tmp, "naskah-saya.pdf", "%PDF-1.4 isi"),
          "genre_id" => to_string(genre.genre_id)
        })

      assert redirected_to(response) == base(journal, s) <> "?step=files"

      html = conn |> get(base(journal, s) <> "?step=files") |> html_response(200)
      assert html =~ "naskah-saya.pdf"
      assert html =~ "Article Text"
      assert [%{submission_file: sf}] = Submissions.list_submission_files(s.submission_id)
      assert sf.file_stage == 2
      assert sf.genre_id == genre.genre_id
    end

    test "menolak file dengan tipe yang tidak diizinkan", ctx do
      %{conn: conn, journal: journal, submission: s, genre: genre, tmp_dir: tmp} = ctx

      conn =
        post(conn, base(journal, s) <> "/files", %{
          "file" => upload(tmp, "program.exe", "MZ"),
          "genre_id" => to_string(genre.genre_id)
        })

      assert html_response(conn, 422) =~ "This file type is not allowed"
      assert Submissions.list_submission_files(s.submission_id) == []
    end

    test "menolak PDF palsu", ctx do
      %{conn: conn, journal: journal, submission: s, genre: genre, tmp_dir: tmp} = ctx

      conn =
        post(conn, base(journal, s) <> "/files", %{
          "file" => upload(tmp, "palsu.pdf", "bukan pdf"),
          "genre_id" => to_string(genre.genre_id)
        })

      assert html_response(conn, 422) =~ "not a valid PDF"
    end

    test "menolak kalau jenis file belum dipilih", ctx do
      %{conn: conn, journal: journal, submission: s, tmp_dir: tmp} = ctx

      conn =
        post(conn, base(journal, s) <> "/files", %{
          "file" => upload(tmp, "naskah.pdf", "%PDF-1.4"),
          "genre_id" => ""
        })

      assert html_response(conn, 422) =~ "what kind of file"
    end

    test "menolak kalau tidak ada file", %{conn: conn, journal: journal, submission: s} do
      conn = post(conn, base(journal, s) <> "/files", %{"genre_id" => "1"})

      assert html_response(conn, 422) =~ "Please choose a file"
    end

    test "menghapus file", ctx do
      %{conn: conn, journal: journal, submission: s, genre: genre, tmp_dir: tmp} = ctx

      post(conn, base(journal, s) <> "/files", %{
        "file" => upload(tmp, "hapus-saya.pdf", "%PDF-1.4"),
        "genre_id" => to_string(genre.genre_id)
      })

      [%{submission_file: sf}] = Submissions.list_submission_files(s.submission_id)

      response = delete(conn, base(journal, s) <> "/files/#{sf.submission_file_id}")

      assert redirected_to(response) == base(journal, s) <> "?step=files"
      assert Submissions.list_submission_files(s.submission_id) == []
    end

    test "author lain tidak bisa mengunggah ke naskah ini", ctx do
      %{journal: journal, submission: s, genre: genre, tmp_dir: tmp} = ctx
      other = author_fixture(journal.journal_id)

      conn =
        build_conn()
        |> log_in_user(other)
        |> post(base(journal, s) <> "/files", %{
          "file" => upload(tmp, "x.pdf", "%PDF-1.4"),
          "genre_id" => to_string(genre.genre_id)
        })

      assert response(conn, 404)
    end
  end

  describe "langkah Contributors" do
    test "menampilkan penulis yang membuat naskah sebagai kontak utama", ctx do
      %{conn: conn, journal: journal, submission: s} = ctx

      html = conn |> get(base(journal, s) <> "?step=contributors") |> html_response(200)

      assert html =~ "Add Contributor"
      assert html =~ "(Primary contact)"
    end

    test "menambah kontributor", ctx do
      %{conn: conn, journal: journal, submission: s} = ctx
      [group] = Contributors.author_groups(journal.journal_id, "en")

      conn =
        post(conn, base(journal, s) <> "/contributors", %{
          "contributor" => %{
            "given_name" => "Budi",
            "family_name" => "Santoso",
            "email" => "budi@example.com",
            "country" => "ID",
            "user_group_id" => to_string(group.id)
          }
        })

      assert redirected_to(conn) == base(journal, s) <> "?step=contributors"

      contributor =
        s
        |> Contributors.list()
        |> Enum.find(&(&1.email == "budi@example.com"))

      assert contributor.given_name == "Budi"
      assert contributor.family_name == "Santoso"
      assert contributor.country == "ID"
      refute contributor.primary?
    end

    test "menolak kontributor tanpa nama depan dan email valid", ctx do
      %{conn: conn, journal: journal, submission: s} = ctx
      [group] = Contributors.author_groups(journal.journal_id, "en")

      conn =
        post(conn, base(journal, s) <> "/contributors", %{
          "contributor" => %{
            "given_name" => "",
            "email" => "bukan-email",
            "user_group_id" => to_string(group.id)
          }
        })

      html = html_response(conn, 422)
      assert html =~ "Given name is required."
      assert html =~ "Enter a valid email address."
    end

    test "mengubah kontributor", ctx do
      %{conn: conn, journal: journal, submission: s} = ctx
      [group] = Contributors.author_groups(journal.journal_id, "en")
      [existing] = Contributors.list(s)

      conn =
        post(conn, base(journal, s) <> "/contributors", %{
          "contributor_id" => to_string(existing.author_id),
          "contributor" => %{
            "given_name" => "Nama Baru",
            "email" => "baru@example.com",
            "user_group_id" => to_string(group.id)
          }
        })

      assert redirected_to(conn)
      [updated] = Contributors.list(s)
      assert updated.author_id == existing.author_id
      assert updated.given_name == "Nama Baru"
      assert updated.email == "baru@example.com"
    end

    test "menjadikan kontributor lain kontak utama, lalu kontak lama boleh dihapus", ctx do
      %{conn: conn, journal: journal, submission: s} = ctx
      [group] = Contributors.author_groups(journal.journal_id, "en")
      [first] = Contributors.list(s)

      {:ok, second} =
        Contributors.save(s, nil, %{
          "given_name" => "Kedua",
          "email" => "kedua@example.com",
          "user_group_id" => to_string(group.id)
        })

      # kontak utama tidak bisa dihapus selama ada kontributor lain
      response = delete(conn, base(journal, s) <> "/contributors/#{first.author_id}")
      assert redirected_to(response)
      assert length(Contributors.list(s)) == 2

      response = put(conn, base(journal, s) <> "/contributors/#{second.author_id}/primary")
      assert redirected_to(response)
      assert Enum.find(Contributors.list(s), & &1.primary?).author_id == second.author_id

      response = delete(conn, base(journal, s) <> "/contributors/#{first.author_id}")
      assert redirected_to(response)
      assert [%{author_id: author_id}] = Contributors.list(s)
      assert author_id == second.author_id
    end

    test "kontributor dari naskah lain tidak bisa diubah", ctx do
      %{conn: conn, journal: journal, submission: s, author: author} = ctx
      [group] = Contributors.author_groups(journal.journal_id, "en")

      {:ok, %{submission: other}} = Submissions.start_submission(author, journal.journal_id)
      [foreign] = Contributors.list(other)

      conn =
        post(conn, base(journal, s) <> "/contributors", %{
          "contributor_id" => to_string(foreign.author_id),
          "contributor" => %{
            "given_name" => "Penyusup",
            "email" => "x@example.com",
            "user_group_id" => to_string(group.id)
          }
        })

      assert response(conn, 404)
      assert [%{given_name: given}] = Contributors.list(other)
      refute given == "Penyusup"
    end
  end

  describe "stepper" do
    test "Contributors belum centang walau penulis sudah tercatat, bila file belum diunggah",
         ctx do
      %{conn: conn, journal: journal, submission: s} = ctx

      html = conn |> get(base(journal, s) <> "?step=details") |> html_response(200)

      assert html =~ ~r/id="step-contributors"[^>]*>/
      refute html =~ ~r/is-done[^>]*id="step-contributors"/
    end
  end
end
