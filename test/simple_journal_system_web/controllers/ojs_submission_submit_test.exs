defmodule SimpleJournalSystemWeb.OjsSubmissionSubmitTest do
  # Tidak async: tes upload mengubah konfigurasi upload_dir (global).
  use SimpleJournalSystemWeb.ConnCase, async: false

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.AuthorFiles
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Genre
  alias SimpleJournalSystem.Submissions.Section
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submit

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

    %{
      conn: log_in_user(conn, author),
      journal: journal,
      genre: genre,
      author: author,
      tmp_dir: tmp_dir
    }
  end

  defp upload(tmp_dir, name, content) do
    path = Path.join(tmp_dir, "src-#{System.unique_integer([:positive])}")
    File.write!(path, content)
    %Plug.Upload{path: path, filename: name, content_type: "application/octet-stream"}
  end

  defp base(journal, submission),
    do: "/#{journal.path}/submission/wizard/#{submission.submission_id}"

  # Naskah lengkap: judul, kontributor bernama, dan file untuk genre wajib.
  defp ready_submission(ctx, attrs \\ %{}) do
    %{journal: journal, genre: genre, author: author, tmp_dir: tmp} = ctx

    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id, attrs)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Siap Kirim",
        "abstract" => "Abstrak"
      })

    [contributor] = Contributors.list(s)
    [group] = Contributors.author_groups(journal.journal_id, "en")

    {:ok, _} =
      Contributors.save(s, contributor.author_id, %{
        "given_name" => "Ani",
        "email" => contributor.email,
        "user_group_id" => to_string(group.id),
        "primary" => "1"
      })

    {:ok, _} = AuthorFiles.add(author, s, upload(tmp, "naskah.pdf", "%PDF-1.4"), genre.genre_id)

    Submissions.get_submission!(s.submission_id)
  end

  defp new_submission(ctx) do
    %{journal: journal, author: author} = ctx
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)
    s
  end

  describe "For the Editors" do
    test "menyimpan komentar dan lanjut ke Review", %{conn: conn, journal: journal} = ctx do
      s = new_submission(ctx)

      response =
        put(conn, base(journal, s) <> "/editors", %{
          "action" => "continue",
          "submission" => %{"comments_for_the_editors" => "Mohon dipercepat"}
        })

      assert redirected_to(response) == base(journal, s) <> "?step=review"
      assert Submit.comments(s) == "Mohon dipercepat"

      html = conn |> get(base(journal, s) <> "?step=editors") |> html_response(200)
      assert html =~ "Mohon dipercepat"
    end

    test "komentar kosong menghapus komentar lama", %{conn: conn, journal: journal} = ctx do
      s = new_submission(ctx)
      :ok = Submit.save_comments(s, "Lama")

      put(conn, base(journal, s) <> "/editors", %{
        "submission" => %{"comments_for_the_editors" => "  "}
      })

      assert Submit.comments(s) == ""
    end
  end

  describe "validasi" do
    test "naskah tanpa judul, file, dan nama kontributor ditolak", ctx do
      s = new_submission(ctx)

      errors = Submit.validate(s)

      assert errors[:title]
      assert errors[:files] =~ "Article Text"
      assert errors[:contributors]
    end

    test "naskah lengkap lolos validasi", ctx do
      assert Submit.validate(ready_submission(ctx)) == %{}
    end

    test "halaman Review menampilkan masalah dan menonaktifkan Submit",
         %{conn: conn, journal: journal} = ctx do
      s = new_submission(ctx)

      html = conn |> get(base(journal, s) <> "?step=review") |> html_response(200)

      assert html =~ "There are problems with this submission."
      assert html =~ "A title is required."
      assert html =~ ~r/id="btn-submit"[^>]*disabled/
    end

    test "Submit ditolak server walau tombol diakali", %{conn: conn, journal: journal} = ctx do
      s = new_submission(ctx)

      response = post(conn, base(journal, s) <> "/submit")

      assert html_response(response, 422) =~ "There are problems"
      reloaded = Submissions.get_submission!(s.submission_id)
      assert reloaded.date_submitted == nil
      assert reloaded.submission_progress not in [nil, ""]
    end

    test "section yang ditutup menolak pengiriman", %{journal: journal} = ctx do
      section = Repo.insert!(%Section{journal_id: journal.journal_id, is_inactive: 0})
      s = ready_submission(ctx, %{section_id: section.section_id})

      Repo.update_all(from(sec in Section, where: sec.section_id == ^section.section_id),
        set: [is_inactive: 1]
      )

      assert Submit.validate(s)[:section] =~ "closed"
    end
  end

  describe "Submit" do
    test "mengirim naskah lewat wizard sampai halaman selesai",
         %{conn: conn, journal: journal} = ctx do
      s = ready_submission(ctx)

      response = post(conn, base(journal, s) <> "/submit")
      assert redirected_to(response) == base(journal, s) <> "/complete"

      submitted = Submissions.get_submission!(s.submission_id)
      assert submitted.submission_progress in [nil, ""]
      assert submitted.date_submitted
      assert submitted.status == 1
      assert submitted.stage_id == 1

      html = conn |> get(base(journal, s) <> "/complete") |> html_response(200)
      assert html =~ "Submission complete"
      assert html =~ "Siap Kirim"
    end

    test "naskah terkirim muncul di dashboard Active dan tidak di Incomplete",
         %{conn: conn, journal: journal} = ctx do
      s = ready_submission(ctx)
      post(conn, base(journal, s) <> "/submit")

      active =
        conn
        |> get("/#{journal.path}/dashboard/mySubmissions")
        |> html_response(200)

      assert active =~ "Siap Kirim"

      incomplete =
        conn
        |> get("/#{journal.path}/dashboard/mySubmissions?currentViewId=incomplete-submissions")
        |> html_response(200)

      refute incomplete =~ "Siap Kirim"
    end

    test "wizard tidak bisa dibuka lagi setelah terkirim",
         %{conn: conn, journal: journal} = ctx do
      s = ready_submission(ctx)
      post(conn, base(journal, s) <> "/submit")

      response = get(conn, base(journal, s))

      assert redirected_to(response) == "/#{journal.path}/dashboard/mySubmissions"
    end

    test "tidak bisa dikirim dua kali", ctx do
      s = ready_submission(ctx)
      user = ctx.author

      assert {:ok, submitted} = Submit.submit(s, user)
      assert {:error, errors} = Submit.submit(submitted, user)
      assert errors[:submission] =~ "already been submitted"
    end

    test "halaman selesai untuk naskah yang belum dikirim kembali ke wizard",
         %{conn: conn, journal: journal} = ctx do
      s = new_submission(ctx)

      response = get(conn, base(journal, s) <> "/complete")

      assert redirected_to(response) == base(journal, s) <> "?step=review"
    end

    test "komentar untuk editor menjadi diskusi dengan peserta", %{journal: journal} = ctx do
      s = ready_submission(ctx)
      :ok = Submit.save_comments(s, "Tolong dibaca")

      assert {:ok, _} = Submit.submit(s, ctx.author)

      [query] =
        Repo.all(
          from q in "queries",
            where: q.assoc_id == ^s.submission_id,
            select: %{id: q.query_id, stage_id: q.stage_id, seq: q.seq}
        )

      assert query.stage_id == 1

      participants =
        Repo.all(
          from p in "query_participants", where: p.query_id == ^query.id, select: p.user_id
        )

      assert participants == [ctx.author.user_id]

      assert [%{contents: "Tolong dibaca", title: "Comments for the Editor", user_id: user_id}] =
               Repo.all(
                 from n in "notes",
                   where: n.assoc_id == ^query.id,
                   select: %{contents: n.contents, title: n.title, user_id: n.user_id}
               )

      assert user_id == ctx.author.user_id
      assert journal.journal_id
    end

    test "tanpa komentar tidak ada diskusi", ctx do
      s = ready_submission(ctx)

      assert {:ok, _} = Submit.submit(s, ctx.author)
      refute Repo.exists?(from q in "queries", where: q.assoc_id == ^s.submission_id)
    end

    test "editor section otomatis ditugaskan ke naskah", %{journal: journal} = ctx do
      section = Repo.insert!(%Section{journal_id: journal.journal_id})
      editor = sub_editor_fixture(journal.journal_id)

      group_id =
        Repo.one(
          from uug in "user_user_groups",
            where: uug.user_id == ^editor.user_id,
            select: uug.user_group_id
        )

      Repo.insert!(%SimpleJournalSystem.Submissions.SubeditorSubmissionGroup{
        context_id: journal.journal_id,
        assoc_id: section.section_id,
        assoc_type: 530,
        user_id: editor.user_id,
        user_group_id: group_id
      })

      s = ready_submission(ctx, %{section_id: section.section_id})

      assert {:ok, _} = Submit.submit(s, ctx.author)

      assert Repo.exists?(
               from sa in StageAssignment,
                 where:
                   sa.submission_id == ^s.submission_id and sa.user_id == ^editor.user_id and
                     sa.user_group_id == ^group_id
             )
    end

    test "tanpa editor section tidak ada stage assignment editor", ctx do
      s = ready_submission(ctx)

      assert {:ok, _} = Submit.submit(s, ctx.author)

      assert Repo.aggregate(
               from(sa in StageAssignment, where: sa.submission_id == ^s.submission_id),
               :count
             ) == 1
    end
  end
end
