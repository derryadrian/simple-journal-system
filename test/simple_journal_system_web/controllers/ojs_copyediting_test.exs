defmodule SimpleJournalSystemWeb.OjsCopyeditingTest do
  use SimpleJournalSystemWeb.ConnCase, async: false

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Accounts
  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.Genre
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile
  alias SimpleJournalSystem.Submissions.Workflow

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    Application.put_env(:simple_journal_system, :upload_dir, tmp_dir)
    File.mkdir_p!(Path.join(tmp_dir, "x"))
    File.write!(Path.join(tmp_dir, "x/y.pdf"), "%PDF-1.4 isi")

    {:ok, journal} =
      Journals.create_journal(%{
        path: "ce-#{System.unique_integer([:positive])}",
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
        "title" => "Naskah Copyediting",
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

    %{
      journal: journal,
      genre: genre,
      author: author,
      manager: manager,
      submission: submission,
      draft: draft
    }
  end

  defp upload(tmp_dir, name, content) do
    path = Path.join(tmp_dir, "src-#{System.unique_integer([:positive])}")
    File.write!(path, content)
    %Plug.Upload{path: path, filename: name, content_type: "application/octet-stream"}
  end

  defp base(j, s), do: "/#{j.path}/dashboard/editorial/#{s.submission_id}"
  defp reload(s), do: Repo.get!(Submission, s.submission_id)

  defp upload_copyedit(conn, j, s, g, tmp, name \\ "copyedit.pdf") do
    post(conn, base(j, s) <> "/copyedits", %{
      "file" => upload(tmp, name, "%PDF-1.4 hasil copyedit"),
      "genre_id" => "#{g.genre_id}"
    })
  end

  defp assistant_for(journal, submission, assign? \\ true) do
    user = user_fixture()

    {:ok, group} =
      Accounts.create_user_group(%{
        context_id: journal.journal_id,
        role_id: Roles.assistant(),
        is_default: 0
      })

    Accounts.enroll_user(user.user_id, group.user_group_id, user.user_id)

    Repo.insert_all("user_group_stage", [
      %{context_id: journal.journal_id, user_group_id: group.user_group_id, stage_id: 4}
    ])

    if assign?, do: :ok = Workflow.assign(submission, user.user_id, group.user_group_id)
    user
  end

  describe "halaman tahap copyediting" do
    test "editor melihat file draft, form unggah, dan tombol Send To Production", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m
    } do
      html =
        conn
        |> log_in_user(m)
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "wf-copyedit-files"
      assert html =~ "copyedit-upload"
      assert html =~ "decision-send_to_production"
      refute html =~ "decision-send_to_review"
    end

    test "author tidak melihat form unggah copyedit atau tombol keputusan", %{
      conn: conn,
      journal: j,
      submission: s,
      author: au
    } do
      html =
        conn
        |> log_in_user(au)
        |> get("/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      refute html =~ "copyedit-upload"
      refute html =~ "wf-decisions"
    end
  end

  describe "unggah file copyedit" do
    test "manager mengunggah: file stage 9 tersimpan dan bisa diunduh", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      genre: g,
      tmp_dir: tmp
    } do
      conn = conn |> log_in_user(m) |> upload_copyedit(j, s, g, tmp)
      assert redirected_to(conn) =~ "workflowSubmissionId=#{s.submission_id}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "File uploaded"

      sf =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 9
        )

      assert sf.genre_id == g.genre_id
      assert sf.uploader_user_id == m.user_id

      html =
        conn
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "copyedit.pdf"
      assert html =~ "wf-copyedited-table"

      dl = get(build_conn() |> log_in_user(m), base(j, s) <> "/files/#{sf.submission_file_id}")
      assert response(dl, 200) == "%PDF-1.4 hasil copyedit"
    end

    test "copyeditor (assistant) yang ditugaskan boleh mengunggah", %{
      conn: conn,
      journal: j,
      submission: s,
      genre: g,
      tmp_dir: tmp
    } do
      assistant = assistant_for(j, s)
      conn = conn |> log_in_user(assistant) |> upload_copyedit(j, s, g, tmp)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "File uploaded"

      assert Repo.exists?(
               from f in SubmissionFile,
                 where: f.file_stage == 9 and f.uploader_user_id == ^assistant.user_id
             )
    end

    test "copyeditor yang tidak ditugaskan mendapat 404", %{
      conn: conn,
      journal: j,
      submission: s,
      genre: g,
      tmp_dir: tmp
    } do
      stranger = assistant_for(j, s, false)
      assert conn |> log_in_user(stranger) |> upload_copyedit(j, s, g, tmp) |> response(404)
      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 9)
    end

    test "author mendapat 404", %{
      conn: conn,
      journal: j,
      submission: s,
      author: au,
      genre: g,
      tmp_dir: tmp
    } do
      assert conn |> log_in_user(au) |> upload_copyedit(j, s, g, tmp) |> response(404)
    end

    test "komponen salah, tanpa file, dan tipe terlarang ditolak", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      genre: g,
      tmp_dir: tmp
    } do
      conn = log_in_user(conn, m)

      c =
        post(conn, base(j, s) <> "/copyedits", %{
          "file" => upload(tmp, "a.pdf", "%PDF-1.4 x"),
          "genre_id" => "999999"
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "article component"

      c = post(conn, base(j, s) <> "/copyedits", %{"genre_id" => "#{g.genre_id}"})
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "choose a file"

      c =
        post(conn, base(j, s) <> "/copyedits", %{
          "file" => upload(tmp, "x.exe", "MZ"),
          "genre_id" => "#{g.genre_id}"
        })

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "not allowed"

      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 9)
    end

    test "menghapus file copyedit", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      genre: g,
      tmp_dir: tmp
    } do
      conn = log_in_user(conn, m)
      upload_copyedit(conn, j, s, g, tmp)
      sf = Repo.one!(from f in SubmissionFile, where: f.file_stage == 9)

      c = delete(conn, base(j, s) <> "/copyedits/#{sf.submission_file_id}")
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "File removed"
      refute Repo.get(SubmissionFile, sf.submission_file_id)

      c = delete(conn, base(j, s) <> "/copyedits/abc")
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "Could not remove"
    end

    test "file draft (stage 6) tidak bisa dihapus lewat jalur copyedit", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      draft: draft
    } do
      c = conn |> log_in_user(m) |> delete(base(j, s) <> "/copyedits/#{draft.submission_file_id}")
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "Could not remove"
      assert Repo.get(SubmissionFile, draft.submission_file_id)
    end
  end

  describe "Send To Production" do
    test "pindah ke production, file terpilih jadi production ready, tercatat", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      genre: g,
      tmp_dir: tmp,
      draft: draft
    } do
      conn = log_in_user(conn, m)
      upload_copyedit(conn, j, s, g, tmp)
      copyedited = Repo.one!(from f in SubmissionFile, where: f.file_stage == 9)

      c =
        post(conn, base(j, s) <> "/decisions", %{
          "decision" => "send_to_production",
          "file_ids" => ["#{copyedited.submission_file_id}"]
        })

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Decision recorded"
      assert reload(s).stage_id == 5
      assert reload(s).status == 1

      ready =
        Repo.one!(
          from f in SubmissionFile,
            where: f.submission_id == ^s.submission_id and f.file_stage == 11
        )

      assert ready.source_submission_file_id == copyedited.submission_file_id
      refute ready.source_submission_file_id == draft.submission_file_id

      assert Repo.exists?(
               from d in "edit_decisions",
                 where:
                   d.submission_id == ^s.submission_id and d.decision == 7 and d.stage_id == 4
             )

      assert Repo.exists?(
               from l in "event_log",
                 where:
                   l.assoc_id == ^s.submission_id and
                     l.message == "editor.submission.decision.sendToProduction.log"
             )

      html =
        conn
        |> get("/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}")
        |> html_response(200)

      assert html =~ "wf-production-files"
      refute html =~ "decision-send_to_production"
    end

    test "tidak bisa dua kali, dan unggah ditutup setelah masuk production", %{
      conn: conn,
      journal: j,
      submission: s,
      manager: m,
      genre: g,
      tmp_dir: tmp
    } do
      {:ok, _} = Decisions.decide(s, m, "send_to_production")
      assert {:error, :invalid_decision} = Decisions.decide(s, m, "send_to_production")

      c = conn |> log_in_user(m) |> upload_copyedit(j, s, g, tmp)
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "cannot be uploaded"
      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 9)
    end

    test "tanpa file terpilih tetap bisa lanjut ke production", %{submission: s, manager: m} do
      {:ok, _} = Decisions.decide(s, m, "send_to_production")
      assert reload(s).stage_id == 5
      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 11)
    end

    test "production bisa dikembalikan ke copyediting", %{submission: s, manager: m} do
      {:ok, _} = Decisions.decide(s, m, "send_to_production")
      assert Enum.map(Decisions.available(reload(s)), & &1.id) == ["back_from_production"]

      {:ok, _} = Decisions.decide(reload(s), m, "back_from_production")
      assert reload(s).stage_id == 4
      assert "send_to_production" in Enum.map(Decisions.available(reload(s)), & &1.id)
      assert {:error, :invalid_decision} = Decisions.decide(reload(s), m, "back_from_production")
    end

    test "file naskah lain tidak ikut dipromosikan", %{
      submission: s,
      manager: m,
      author: au,
      journal: j
    } do
      {:ok, %{submission: other}} = Submissions.start_submission(au, j.journal_id)

      {:ok, file} =
        Repo.insert(
          %SimpleJournalSystem.Submissions.File{path: "z.pdf", mimetype: "application/pdf"},
          returning: true
        )

      foreign =
        Repo.insert!(%SubmissionFile{
          submission_id: other.submission_id,
          file_id: file.file_id,
          file_stage: 9,
          created_at: ~N[2026-01-01 00:00:00],
          updated_at: ~N[2026-01-01 00:00:00]
        })

      {:ok, _} = Decisions.decide(s, m, "send_to_production", [foreign.submission_file_id])
      refute Repo.exists?(from f in SubmissionFile, where: f.file_stage == 11)
    end

    test "copyeditor tidak boleh memutuskan (403)", %{conn: conn, journal: j, submission: s} do
      assistant = assistant_for(j, s)

      c =
        conn
        |> log_in_user(assistant)
        |> post(base(j, s) <> "/decisions", %{"decision" => "send_to_production"})

      assert response(c, 403)
      assert reload(s).stage_id == 4
    end

    test "sub-editor recommend-only tidak boleh memutuskan tapi bisa mengunggah", %{
      conn: conn,
      journal: j,
      submission: s,
      genre: g,
      tmp_dir: tmp
    } do
      sub = sub_editor_fixture(j.journal_id)

      group_id =
        Repo.one(
          from u in "user_user_groups",
            where: u.user_id == ^sub.user_id,
            select: u.user_group_id,
            limit: 1
        )

      Repo.insert_all("user_group_stage", [
        %{context_id: j.journal_id, user_group_id: group_id, stage_id: 4}
      ])

      :ok = Workflow.assign(s, sub.user_id, group_id)

      Repo.update_all(from(sa in StageAssignment, where: sa.user_id == ^sub.user_id),
        set: [recommend_only: 1]
      )

      conn = log_in_user(conn, sub)

      assert conn
             |> post(base(j, s) <> "/decisions", %{"decision" => "send_to_production"})
             |> response(403)

      assert Phoenix.Flash.get(upload_copyedit(conn, j, s, g, tmp).assigns.flash, :info) =~
               "File uploaded"
    end
  end
end
