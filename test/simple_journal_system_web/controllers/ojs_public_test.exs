defmodule SimpleJournalSystemWeb.OjsPublicTest do
  use SimpleJournalSystemWeb.ConnCase, async: false

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.Genre
  alias SimpleJournalSystem.Issues
  alias SimpleJournalSystem.Submissions.Publishing
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    Application.put_env(:simple_journal_system, :upload_dir, tmp_dir)
    File.mkdir_p!(Path.join(tmp_dir, "x"))
    File.write!(Path.join(tmp_dir, "x/y.pdf"), "%PDF-1.4 isi")

    {:ok, journal} =
      Journals.create_journal(%{
        path: "pubc-#{System.unique_integer([:positive])}",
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
    manager = journal_manager_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Publik",
        "abstract" => "abs"
      })

    submission =
      s.submission_id
      |> Submissions.get_submission!()
      |> Submission.submit_changeset()
      |> Repo.update!()

    {:ok, file} =
      Repo.insert(
        %SimpleJournalSystem.Submissions.File{path: "x/y.pdf", mimetype: "application/pdf"},
        returning: true
      )

    sf =
      Repo.insert!(%SubmissionFile{
        submission_id: submission.submission_id,
        file_id: file.file_id,
        file_stage: 2,
        genre_id: genre.genre_id,
        viewable: 1,
        created_at: ~N[2026-01-01 00:00:00],
        updated_at: ~N[2026-01-01 00:00:00],
        uploader_user_id: author.user_id
      })

    Repo.insert_all("submission_file_settings", [
      %{
        submission_file_id: sf.submission_file_id,
        locale: "en",
        setting_name: "name",
        setting_value: "naskah.pdf"
      }
    ])

    # Accept and Skip Review: naskah langsung masuk Copyediting dengan file draft (stage 6).
    {:ok, submission} =
      Decisions.decide(submission, manager, "skip_review", [sf.submission_file_id])

    draft =
      Repo.one!(
        from f in SubmissionFile,
          where: f.submission_id == ^submission.submission_id and f.file_stage == 6
      )

    {:ok, submission} =
      Decisions.decide(submission, manager, "send_to_production", [draft.submission_file_id])

    ready =
      Repo.one!(
        from f in SubmissionFile,
          where: f.submission_id == ^submission.submission_id and f.file_stage == 11
      )

    {:ok, galley} = Publishing.add_galley(submission, "PDF", ready.submission_file_id)
    {:ok, issue} = Issues.create(journal, %{"volume" => "1", "number" => "2", "year" => "2026"})
    :ok = Publishing.assign_issue(submission, journal.journal_id, issue.issue_id)

    %{
      journal: journal,
      manager: manager,
      submission: submission,
      issue: issue,
      galley: galley
    }
  end

  defp publish!(s, journal, manager) do
    {:ok, _} = Publishing.publish(s, journal.journal_id, manager)
  end

  describe "sebelum terbit" do
    test "tidak ada yang tampil untuk pembaca", %{
      conn: conn,
      journal: j,
      submission: s,
      issue: i,
      galley: g
    } do
      html = conn |> get("/#{j.path}/issue/archive") |> html_response(200)
      assert html =~ "No issues have been published yet"

      html = conn |> get("/#{j.path}/issue/current") |> html_response(200)
      assert html =~ "No issue has been published yet"

      assert conn |> get("/#{j.path}/issue/view/#{i.issue_id}") |> response(404)
      assert conn |> get("/#{j.path}/article/view/#{s.submission_id}") |> response(404)

      assert conn
             |> get("/#{j.path}/article/download/#{s.submission_id}/#{g.galley_id}")
             |> response(404)
    end

    test "pencarian tidak menampilkan artikel yang belum terbit", %{
      conn: conn,
      journal: j,
      submission: s
    } do
      html = conn |> get("/#{j.path}/search", %{"query" => "Naskah"}) |> html_response(200)
      refute html =~ "article-#{s.submission_id}"
    end

    test "artikel Scheduled pada issue belum terbit tetap tersembunyi", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      publish!(s, j, m)
      assert Repo.get!(Submission, s.submission_id).status == 5
      assert conn |> get("/#{j.path}/article/view/#{s.submission_id}") |> response(404)
    end
  end

  describe "setelah issue terbit" do
    setup %{journal: j, submission: s, manager: m, issue: i} do
      publish!(s, j, m)
      {:ok, _} = Issues.publish(i)
      :ok
    end

    test "archive dan issue menampilkan artikel", %{
      conn: conn,
      journal: j,
      submission: s,
      issue: i
    } do
      html = conn |> get("/#{j.path}/issue/archive") |> html_response(200)
      assert html =~ "Vol. 1 No. 2 (2026)"
      assert html =~ "/#{j.path}/issue/view/#{i.issue_id}"

      html = conn |> get("/#{j.path}/issue/view/#{i.issue_id}") |> html_response(200)
      assert html =~ "Naskah Publik"
      assert html =~ "/#{j.path}/article/view/#{s.submission_id}"
    end

    test "issue terkini tampil di current dan di home jurnal", %{conn: conn, journal: j} do
      assert conn |> get("/#{j.path}/issue/current") |> html_response(200) =~ "Naskah Publik"
      assert conn |> get("/#{j.path}") |> html_response(200) =~ "Naskah Publik"
    end

    test "halaman artikel menampilkan abstrak dan galley", %{
      conn: conn,
      journal: j,
      submission: s,
      galley: g
    } do
      html = conn |> get("/#{j.path}/article/view/#{s.submission_id}") |> html_response(200)
      assert html =~ "Naskah Publik"
      assert html =~ "abs"
      assert html =~ "/#{j.path}/article/download/#{s.submission_id}/#{g.galley_id}"
    end

    test "nama penulis: nama publik bila ada, kalau kosong nama depan + belakang", %{
      conn: conn,
      journal: j,
      submission: s
    } do
      [first | _] = Contributors.list(s)

      Repo.delete_all(from a in "author_settings", where: a.author_id == ^first.author_id)

      Repo.insert_all("author_settings", [
        %{
          author_id: first.author_id,
          locale: "en",
          setting_name: "givenName",
          setting_value: "Budi"
        },
        %{
          author_id: first.author_id,
          locale: "en",
          setting_name: "familyName",
          setting_value: "Santoso"
        },
        %{
          author_id: first.author_id,
          locale: "en",
          setting_name: "preferredPublicName",
          setting_value: ""
        }
      ])

      html = conn |> get("/#{j.path}/article/view/#{s.submission_id}") |> html_response(200)
      assert html =~ "Budi Santoso"

      Repo.update_all(
        from(a in "author_settings",
          where: a.author_id == ^first.author_id and a.setting_name == "preferredPublicName"
        ),
        set: [setting_value: "BS"]
      )

      html = conn |> get("/#{j.path}/article/view/#{s.submission_id}") |> html_response(200)
      assert html =~ "BS"
    end

    test "pencarian: judul, abstrak, dan nama penulis", %{conn: conn, journal: j, submission: s} do
      [first | _] = Contributors.list(s)
      Repo.delete_all(from a in "author_settings", where: a.author_id == ^first.author_id)

      Repo.insert_all("author_settings", [
        %{
          author_id: first.author_id,
          locale: "en",
          setting_name: "givenName",
          setting_value: "Zainuddin"
        },
        %{
          author_id: first.author_id,
          locale: "en",
          setting_name: "familyName",
          setting_value: "Karim"
        }
      ])

      search = fn q ->
        conn |> get("/#{j.path}/search", %{"query" => q}) |> html_response(200)
      end

      assert search.("naskah publik") =~ "article-#{s.submission_id}"
      assert search.("ABS") =~ "article-#{s.submission_id}"
      assert search.("zainud") =~ "Zainuddin Karim"
      refute search.("tidak-ada-kata-ini") =~ "article-#{s.submission_id}"
      assert search.("tidak-ada-kata-ini") =~ "No articles matched"
      # % dan _ diperlakukan sebagai huruf biasa, bukan wildcard.
      refute search.("%") =~ "article-#{s.submission_id}"
      refute search.("   ") =~ "article-#{s.submission_id}"
    end

    test "galley bisa diunduh tanpa login", %{conn: conn, journal: j, submission: s, galley: g} do
      conn = get(conn, "/#{j.path}/article/download/#{s.submission_id}/#{g.galley_id}")
      assert response(conn, 200) == "%PDF-1.4 isi"
    end

    test "galley yang tidak ada atau milik jurnal lain 404", %{
      conn: conn,
      journal: j,
      submission: s,
      galley: g
    } do
      assert conn |> get("/#{j.path}/article/download/#{s.submission_id}/999999") |> response(404)

      {:ok, other} =
        Journals.create_journal(%{
          path: "oth-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      assert conn |> get("/#{other.path}/article/view/#{s.submission_id}") |> response(404)

      assert conn
             |> get("/#{other.path}/article/download/#{s.submission_id}/#{g.galley_id}")
             |> response(404)
    end

    test "setelah unpublish artikel hilang dari publik", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      issue: i
    } do
      {:ok, _} = Publishing.unpublish(s, m)
      assert conn |> get("/#{j.path}/article/view/#{s.submission_id}") |> response(404)
      html = conn |> get("/#{j.path}/issue/view/#{i.issue_id}") |> html_response(200)
      refute html =~ "Naskah Publik"
    end

    test "id tidak valid 404", %{conn: conn, journal: j} do
      assert conn |> get("/#{j.path}/issue/view/abc") |> response(404)
      assert conn |> get("/#{j.path}/article/view/abc") |> response(404)
    end
  end
end
