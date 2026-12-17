defmodule SimpleJournalSystemWeb.OjsPublishingTest do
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
  alias SimpleJournalSystem.Submissions.Metadata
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
        path: "pub-#{System.unique_integer([:positive])}",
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
        "title" => "Naskah Terbit",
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

    %{
      journal: journal,
      author: author,
      manager: manager,
      submission: submission,
      ready: ready
    }
  end

  defp base(j, s), do: "/#{j.path}/dashboard/editorial/#{s.submission_id}"
  defp reload(s), do: Repo.get!(Submission, s.submission_id)

  defp issue!(journal, attrs \\ %{"volume" => "1", "number" => "2", "year" => "2026"}) do
    {:ok, issue} = Issues.create(journal, attrs)
    issue
  end

  defp galley!(conn, j, s, ready, label \\ "PDF") do
    post(conn, base(j, s) <> "/galleys", %{
      "label" => label,
      "submission_file_id" => "#{ready.submission_file_id}"
    })
  end

  describe "issue" do
    test "create memvalidasi dan menyimpan judul", %{journal: j} do
      assert {:error, :empty} = Issues.create(j, %{})
      assert {:error, :invalid_volume} = Issues.create(j, %{"volume" => "x"})
      assert {:error, :invalid_year} = Issues.create(j, %{"year" => "abc"})

      {:ok, issue} = Issues.create(j, %{"volume" => "3", "title" => "Edisi Khusus"})
      assert issue.published == 0
      [%{label: label}] = Issues.list(j.journal_id)
      assert label =~ "Vol. 3"
      assert label =~ "Edisi Khusus"
    end

    test "halaman issue hanya untuk manager", %{conn: conn, journal: j, manager: m, author: au} do
      issue!(j)
      path = "/#{j.path}/dashboard/issues"

      html = conn |> log_in_user(m) |> get(path) |> html_response(200)
      assert html =~ "Vol. 1, No. 2 (2026)"
      assert html =~ "Publish Issue"

      assert conn |> log_in_user(au) |> get(path) |> response(403)
    end

    test "tab Future dan Back Issues memisahkan issue", %{conn: conn, journal: j, manager: m} do
      issue!(j)
      conn = log_in_user(conn, m)

      future = conn |> get("/#{j.path}/dashboard/issues") |> html_response(200)
      assert future =~ "Future Issues"
      assert future =~ "Vol. 1, No. 2 (2026)"

      back = conn |> get("/#{j.path}/dashboard/issues?view=back-issues") |> html_response(200)
      assert back =~ "No back issues have been published yet."
      refute back =~ "Vol. 1, No. 2 (2026)"
    end

    test "manager membuat dan menerbitkan issue lewat halaman", %{
      conn: conn,
      journal: j,
      manager: m
    } do
      conn = conn |> log_in_user(m)

      c =
        post(conn, "/#{j.path}/dashboard/issues", %{
          "issue" => %{"volume" => "5", "year" => "2027"}
        })

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Issue created"

      [%{issue: issue}] = Issues.list(j.journal_id)
      c = post(conn, "/#{j.path}/dashboard/issues/#{issue.issue_id}/publish")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Issue published"
      assert Issues.current(j.journal_id).issue_id == issue.issue_id

      c = post(conn, "/#{j.path}/dashboard/issues/#{issue.issue_id}/publish")
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "already published"
    end
  end

  describe "kelola issue" do
    test "edit mengubah volume, nomor, tahun, dan judul", %{conn: conn, journal: j, manager: m} do
      issue = issue!(j)
      conn = log_in_user(conn, m)

      c =
        post(conn, "/#{j.path}/dashboard/issues/#{issue.issue_id}/update", %{
          "issue" => %{"volume" => "7", "number" => "4", "year" => "2030", "title" => "Baru"}
        })

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Issue updated"
      [%{label: label}] = Issues.list(j.journal_id)
      assert label =~ "Vol. 7 No. 4 (2030)"
      assert label =~ "Baru"

      c =
        post(conn, "/#{j.path}/dashboard/issues/#{issue.issue_id}/update", %{
          "issue" => %{"volume" => "x"}
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "whole numbers"
    end

    test "unpublish mengembalikan artikel ke Scheduled", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      issue = issue!(j)
      conn = log_in_user(conn, m)

      post(conn, base(j, s) <> "/issue", %{"issue_id" => "#{issue.issue_id}"})
      post(conn, base(j, s) <> "/publish")
      {:ok, _} = Issues.publish(issue)
      assert reload(s).status == 3

      c = post(conn, "/#{j.path}/dashboard/issues/#{issue.issue_id}/unpublish")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "unpublished"
      assert reload(s).status == 5
      assert Publishing.publication(s).status == 5
      assert Issues.get(j.journal_id, issue.issue_id).published == 0
    end

    test "delete hanya untuk issue belum terbit dan melepas artikel terjadwal", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      issue = issue!(j)
      conn = log_in_user(conn, m)

      post(conn, base(j, s) <> "/issue", %{"issue_id" => "#{issue.issue_id}"})
      post(conn, base(j, s) <> "/publish")
      assert reload(s).status == 5

      c = post(conn, "/#{j.path}/dashboard/issues/#{issue.issue_id}/delete")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Issue deleted"
      assert Issues.get(j.journal_id, issue.issue_id) == nil
      assert reload(s).status == 1
      assert Publishing.publication(s).issue_id == nil

      published = issue!(j)
      {:ok, _} = Issues.publish(published)
      c = post(conn, "/#{j.path}/dashboard/issues/#{published.issue_id}/delete")
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "Unpublish the issue"
      assert Issues.get(j.journal_id, published.issue_id)
    end

    test "create dan update menyimpan tanggal, URL path, deskripsi, dan kotak tampil", %{
      journal: j
    } do
      {:ok, issue} =
        Issues.create(j, %{
          "volume" => "2",
          "title" => "Khusus",
          "date_published" => "2030-05-01",
          "url_path" => "vol-2",
          "description" => "Deskripsi issue",
          "advanced" => "1",
          "show_volume" => "true"
        })

      assert issue.url_path == "vol-2"
      assert issue.date_published == ~N[2030-05-01 00:00:00]
      assert issue.show_volume == 1
      assert issue.show_title == 0

      [%{description: desc, label: label}] = Issues.list(j.journal_id)
      assert desc == "Deskripsi issue"
      assert label == "Vol. 2"

      assert {:error, :url_path_taken} =
               Issues.create(j, %{"volume" => "3", "url_path" => "vol-2"})

      assert {:error, :invalid_url_path} =
               Issues.create(j, %{"volume" => "3", "url_path" => "a b"})

      assert {:error, :invalid_date} =
               Issues.create(j, %{"volume" => "3", "date_published" => "x"})

      assert {:ok, _} =
               Issues.update(j, issue, %{
                 "volume" => "2",
                 "url_path" => "vol-2",
                 "date_published" => "2030-05-01"
               })

      {:ok, published} = Issues.publish(issue)
      assert published.date_published == ~N[2030-05-01 00:00:00]
    end

    test "halaman issue memuat panel Create Issue dan Issue Management", %{
      conn: conn,
      journal: j,
      manager: m
    } do
      issue = issue!(j)
      html = conn |> log_in_user(m) |> get("/#{j.path}/dashboard/issues") |> html_response(200)

      assert html =~ ~s(id="create-issue-overlay")
      assert html =~ ~s(id="issue-management-overlay-#{issue.issue_id}")
      assert html =~ ~s(id="publish-issue-overlay-#{issue.issue_id}")
      assert html =~ ~s(id="delete-issue-overlay-#{issue.issue_id}")
      assert html =~ "Table of Contents"
      assert html =~ "Issue Galleys"
    end

    test "sampul: unggah, tampil di panel, dan validasi tipe", %{
      conn: conn,
      journal: j,
      manager: m,
      tmp_dir: tmp_dir
    } do
      png = Path.join(tmp_dir, "cover.png")
      File.write!(png, <<0x89, "PNG\r\n", 0x1A, "\n", 0, 0, 0, 0>>)
      txt = Path.join(tmp_dir, "cover.txt")
      File.write!(txt, "bukan gambar")
      conn = log_in_user(conn, m)

      c =
        post(conn, "/#{j.path}/dashboard/issues", %{
          "issue" => %{
            "volume" => "9",
            "description" => "<p>Halo <b>dunia</b></p><script>alert(1)</script>",
            "cover" => %Plug.Upload{path: txt, filename: "cover.txt", content_type: "text/plain"}
          }
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "cover image"
      assert Issues.list(j.journal_id) == []

      c =
        post(conn, "/#{j.path}/dashboard/issues", %{
          "issue" => %{
            "volume" => "9",
            "description" => "<p>Halo <b>dunia</b></p><script>alert(1)</script>",
            "cover" => %Plug.Upload{path: png, filename: "cover.png", content_type: "image/png"}
          }
        })

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Issue created"
      [%{issue: issue, description: desc, cover: cover}] = Issues.list(j.journal_id)
      assert cover =~ "issues/#{issue.issue_id}/cover-"
      assert desc =~ "<b>dunia</b>"
      refute desc =~ "<script"

      c = get(conn, "/#{j.path}/dashboard/issues/#{issue.issue_id}/cover")
      assert response(c, 200)
      assert hd(get_resp_header(c, "content-type")) =~ "image/png"

      html = conn |> get("/#{j.path}/dashboard/issues") |> html_response(200)
      assert html =~ "Cover Image"
      assert html =~ "/dashboard/issues/#{issue.issue_id}/cover"
    end

    test "deskripsi kosong dari editor (hanya tag) disimpan sebagai kosong", %{journal: j} do
      {:ok, issue} = Issues.create(j, %{"volume" => "1", "description" => "<br>"})
      assert Issues.list(j.journal_id) |> hd() |> Map.get(:description) == nil
      assert issue.volume == 1
    end

    test "daftar menampilkan jumlah artikel", %{conn: conn, journal: j, manager: m} do
      issue!(j)
      html = conn |> log_in_user(m) |> get("/#{j.path}/dashboard/issues") |> html_response(200)
      assert html =~ "0 article(s)"
      assert html =~ "Edit"
    end
  end

  describe "galley" do
    test "tambah dan hapus galley dari file production ready", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      ready: ready
    } do
      conn = conn |> log_in_user(m)
      c = galley!(conn, j, s, ready)
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Galley added"

      [g] = Publishing.galleys(s)
      assert g.label == "PDF"
      assert g.submission_file_id == ready.submission_file_id

      html =
        get(conn, "/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "wf-publication"
      assert html =~ "galley-#{g.galley_id}"

      c = delete(conn, base(j, s) <> "/galleys/#{g.galley_id}")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Galley removed"
      assert Publishing.galleys(s) == []
    end

    test "label kosong diisi dari tipe file, file di luar production ditolak", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      ready: ready
    } do
      conn = conn |> log_in_user(m)

      c =
        post(conn, base(j, s) <> "/galleys", %{"label" => "X", "submission_file_id" => "999999"})

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "production ready"
      assert Publishing.galleys(s) == []

      c = galley!(conn, j, s, ready, "  ")
      assert Phoenix.Flash.get(c.assigns.flash, :error) == nil
      assert [%{label: label}] = Publishing.galleys(s)
      assert label != ""
      assert label == String.upcase(label)
    end
  end

  describe "schedule dan publish" do
    test "tanpa issue tidak bisa terbit", %{conn: conn, journal: j, submission: s, manager: m} do
      c = conn |> log_in_user(m) |> post(base(j, s) <> "/publish")
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "assign an issue"
      assert reload(s).status == 1
    end

    test "issue belum terbit: artikel Scheduled, lalu terbit saat issue diterbitkan", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      issue = issue!(j)
      conn = conn |> log_in_user(m)

      c = post(conn, base(j, s) <> "/issue", %{"issue_id" => "#{issue.issue_id}"})
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Issue assigned"

      c = post(conn, base(j, s) <> "/publish")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "scheduled"
      assert reload(s).status == 5
      assert Publishing.publication(s).status == 5

      {:ok, _} = Issues.publish(issue)
      assert reload(s).status == 3
      pub = Publishing.publication(s)
      assert pub.status == 3
      assert pub.date_published
    end

    test "issue sudah terbit: artikel langsung Published", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      issue = issue!(j)
      {:ok, _} = Issues.publish(issue)
      conn = conn |> log_in_user(m)

      post(conn, base(j, s) <> "/issue", %{"issue_id" => "#{issue.issue_id}"})
      c = post(conn, base(j, s) <> "/publish")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "published"
      assert reload(s).status == 3
    end

    test "unpublish mengembalikan status ke queued", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      issue = issue!(j)
      conn = conn |> log_in_user(m)
      post(conn, base(j, s) <> "/issue", %{"issue_id" => "#{issue.issue_id}"})
      post(conn, base(j, s) <> "/publish")
      assert reload(s).status == 5

      c = post(conn, base(j, s) <> "/unpublish")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "no longer"
      assert reload(s).status == 1
      assert Publishing.publication(s).status == 1
    end

    test "issue dari jurnal lain ditolak", %{conn: conn, journal: j, submission: s, manager: m} do
      {:ok, other} =
        Journals.create_journal(%{
          path: "o-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      foreign = issue!(other)

      c =
        conn
        |> log_in_user(m)
        |> post(base(j, s) <> "/issue", %{"issue_id" => "#{foreign.issue_id}"})

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "valid issue"
      assert Publishing.publication(s).issue_id == nil
    end
  end

  describe "hak akses" do
    test "author tidak boleh mengubah publikasi dan tidak melihat kartunya", %{
      conn: conn,
      journal: j,
      submission: s,
      author: au,
      ready: ready
    } do
      conn = conn |> log_in_user(au)
      assert galley!(conn, j, s, ready) |> response(403)
      assert post(conn, base(j, s) <> "/publish") |> response(403)

      html =
        get(conn, "/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      refute html =~ "wf-publication"
    end
  end

  describe "metadata dan kontributor oleh editor" do
    defp title_of(s) do
      Repo.one(
        from ps in "publication_settings",
          where: ps.publication_id == ^s.current_publication_id and ps.setting_name == "title",
          select: ps.setting_value
      )
    end

    test "editor mengubah judul dan abstrak", %{conn: conn, journal: j, submission: s, manager: m} do
      c =
        conn
        |> log_in_user(m)
        |> post(base(j, s) <> "/metadata", %{"title" => " Judul Baru ", "abstract" => "Abs baru"})

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Metadata saved"
      assert title_of(s) == "Judul Baru"
    end

    test "judul kosong ditolak dan judul lama tetap", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      c =
        conn
        |> log_in_user(m)
        |> post(base(j, s) <> "/metadata", %{"title" => "  ", "abstract" => "x"})

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "title"
      assert title_of(s) == "Naskah Terbit"
    end

    test "penulis tidak boleh mengubah lewat jalur editor", %{
      conn: conn,
      journal: j,
      submission: s,
      author: au
    } do
      c = conn |> log_in_user(au) |> post(base(j, s) <> "/metadata", %{"title" => "Curang"})
      assert response(c, 403)
      assert title_of(s) == "Naskah Terbit"
    end

    test "tidak bisa diubah setelah terbit atau bila masih draft", %{submission: s} do
      assert Metadata.editable?(s)
      refute Metadata.editable?(%{s | status: 3})
      refute Metadata.editable?(%{s | submission_progress: "2"})
    end

    test "kontributor ditambah, dijadikan kontak utama, lalu dihapus", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      conn = log_in_user(conn, m)
      [group] = Contributors.author_groups(j.journal_id, "en")

      c =
        post(conn, base(j, s) <> "/contributors", %{
          "contributor" => %{
            "given_name" => "Budi",
            "family_name" => "Santoso",
            "email" => "budi@example.com",
            "user_group_id" => to_string(group.id)
          }
        })

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Contributor saved"
      [first, budi] = Contributors.list(s)
      assert first.primary?
      refute budi.primary?

      # Kontak utama tidak bisa dihapus selagi masih ada kontributor lain.
      c = delete(conn, base(j, s) <> "/contributors/#{first.author_id}")
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "primary"
      assert length(Contributors.list(s)) == 2

      c = put(conn, base(j, s) <> "/contributors/#{budi.author_id}/primary")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Primary contact"

      c = delete(conn, base(j, s) <> "/contributors/#{first.author_id}")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "removed"
      assert [%{given_name: "Budi", primary?: true}] = Contributors.list(s)
    end

    test "kontributor tanpa email ditolak", %{conn: conn, journal: j, submission: s, manager: m} do
      [group] = Contributors.author_groups(j.journal_id, "en")

      c =
        conn
        |> log_in_user(m)
        |> post(base(j, s) <> "/contributors", %{
          "contributor" => %{"given_name" => "Tanpa", "user_group_id" => to_string(group.id)}
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "Email is required"
      assert length(Contributors.list(s)) == 1
    end
  end
end
