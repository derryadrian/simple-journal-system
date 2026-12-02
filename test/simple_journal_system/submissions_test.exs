defmodule SimpleJournalSystem.SubmissionsTest do
  use SimpleJournalSystem.DataCase, async: true

  import SimpleJournalSystem.SubmissionsFixtures
  import Ecto.Query

  import SimpleJournalSystem.AccountsFixtures,
    only: [
      author_fixture: 1,
      user_fixture: 0,
      journal_manager_fixture: 1,
      sub_editor_fixture: 1
    ]

  alias SimpleJournalSystem.Ojs.SubmissionStatus
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.File
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Accounts.UserUserGroup
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.PublicationSetting
  alias SimpleJournalSystem.Accounts.UserGroupStage
  alias SimpleJournalSystem.Submissions.SubeditorSubmissionGroup

  describe "create_submission/1" do
    test "naskah baru mulai di stage 1, status queued, progress start" do
      assert {:ok, %Submission{} = submission} =
               Submissions.create_submission(%{context_id: 1, locale: "en"})

      assert submission.context_id == 1
      assert submission.stage_id == 1
      assert submission.status == SubmissionStatus.queued()
      assert submission.submission_progress == "start"
      assert submission.date_submitted == nil
      assert submission.date_last_activity
    end

    test "context_id wajib diisi" do
      assert {:error, changeset} = Submissions.create_submission(%{locale: "en"})
      assert "can't be blank" in errors_on(changeset).context_id
    end

    test "stage_id yang tidak dikenal ditolak" do
      assert {:error, changeset} =
               Submissions.create_submission(%{context_id: 1, stage_id: 99})

      assert errors_on(changeset).stage_id != []
    end

    test "status yang tidak dikenal ditolak" do
      assert {:error, changeset} =
               Submissions.create_submission(%{context_id: 1, status: 2})

      assert errors_on(changeset).status != []
    end
  end

  describe "list_submissions_for_context/1 dan get_submission!/1" do
    test "hanya mengembalikan naskah milik jurnal itu" do
      mine = submission_fixture(%{context_id: 1})
      _other = submission_fixture(%{context_id: 2})

      ids = Enum.map(Submissions.list_submissions_for_context(1), & &1.submission_id)
      assert mine.submission_id in ids
      refute Enum.any?(Submissions.list_submissions_for_context(1), &(&1.context_id == 2))
    end

    test "get_submission!/1 mengambil berdasarkan submission_id" do
      submission = submission_fixture()

      assert Submissions.get_submission!(submission.submission_id).submission_id ==
               submission.submission_id
    end
  end

  describe "list_editor_submissions/2" do
    test "manager hanya mendapat submission jurnalnya pada stage yang diizinkan" do
      manager = journal_manager_fixture(1)

      membership =
        Repo.get_by!(UserUserGroup, user_id: manager.user_id)

      {:ok, _stage_access} =
        %UserGroupStage{}
        |> UserGroupStage.changeset(%{
          context_id: 1,
          user_group_id: membership.user_group_id,
          stage_id: 1
        })
        |> Repo.insert()

      submission = submission_fixture(%{context_id: 1})

      Repo.update_all(
        from(s in Submission, where: s.submission_id == ^submission.submission_id),
        set: [
          date_submitted: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
          submission_progress: ""
        ]
      )

      results = Submissions.list_editor_submissions(manager, 1)

      assert submission.submission_id in Enum.map(results, & &1.submission_id)
    end

    test "manager tidak mendapat submission dari jurnal lain" do
      manager = journal_manager_fixture(1)

      membership =
        Repo.get_by!(UserUserGroup, user_id: manager.user_id)

      {:ok, _stage_access} =
        %UserGroupStage{}
        |> UserGroupStage.changeset(%{
          context_id: 1,
          user_group_id: membership.user_group_id,
          stage_id: 1
        })
        |> Repo.insert()

      other_journal_submission = submission_fixture(%{context_id: 2})

      Repo.update_all(
        from(s in Submission,
          where: s.submission_id == ^other_journal_submission.submission_id
        ),
        set: [
          date_submitted: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
          submission_progress: ""
        ]
      )

      results = Submissions.list_editor_submissions(manager, 1)

      refute other_journal_submission.submission_id in Enum.map(results, & &1.submission_id)
    end

    test "sub-editor hanya mendapat submission yang ditugaskan kepadanya" do
      sub_editor = sub_editor_fixture(1)
      other_sub_editor = sub_editor_fixture(1)

      submission = submission_fixture(%{context_id: 1})

      Repo.update_all(
        from(s in Submission, where: s.submission_id == ^submission.submission_id),
        set: [
          date_submitted: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
          submission_progress: ""
        ]
      )

      membership =
        Repo.get_by!(UserUserGroup, user_id: sub_editor.user_id)

      other_membership =
        Repo.get_by!(UserUserGroup, user_id: other_sub_editor.user_id)

      Repo.insert!(%SubeditorSubmissionGroup{
        context_id: 1,
        user_id: sub_editor.user_id,
        user_group_id: membership.user_group_id,
        assoc_id: submission.submission_id,
        assoc_type: 1_048_585
      })

      Repo.insert!(%SubeditorSubmissionGroup{
        context_id: 1,
        user_id: other_sub_editor.user_id,
        user_group_id: other_membership.user_group_id,
        assoc_id: submission.submission_id,
        assoc_type: 1_048_585
      })

      results = Submissions.list_editor_submissions(sub_editor, 1)

      assert submission.submission_id in Enum.map(results, & &1.submission_id)
    end

    test "sub-editor tidak mendapat submission yang ditugaskan kepada sub-editor lain" do
      sub_editor = sub_editor_fixture(1)
      other_sub_editor = sub_editor_fixture(1)

      submission = submission_fixture(%{context_id: 1})

      Repo.update_all(
        from(s in Submission, where: s.submission_id == ^submission.submission_id),
        set: [
          date_submitted: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
          submission_progress: ""
        ]
      )

      other_membership =
        Repo.get_by!(UserUserGroup, user_id: other_sub_editor.user_id)

      Repo.insert!(%SubeditorSubmissionGroup{
        context_id: 1,
        user_id: other_sub_editor.user_id,
        user_group_id: other_membership.user_group_id,
        assoc_id: submission.submission_id,
        assoc_type: 1_048_585
      })

      results = Submissions.list_editor_submissions(sub_editor, 1)

      refute submission.submission_id in Enum.map(results, & &1.submission_id)
    end
  end

  describe "submit_submission/1" do
    test "mengisi date_submitted dan mengosongkan submission_progress" do
      user = author_fixture(1)
      assert {:ok, result} = Submissions.start_submission(user, 1)

      submission = result.submission

      assert {:ok, _} =
               Submissions.update_author_metadata(
                 submission.submission_id,
                 user.user_id,
                 %{"title" => "Judul Tes", "abstract" => "Abstrak Tes"}
               )

      assert {:ok, _} =
               Submissions.create_submission_file(
                 submission,
                 %{path: "test/manuscript.pdf", mimetype: "application/pdf"},
                 %{file_stage: SimpleJournalSystem.Ojs.FileStage.submission()}
               )

      assert {:ok, submitted} = Submissions.submit_submission(submission)
      assert submitted.date_submitted
      assert submitted.submission_progress == ""

      reloaded = Submissions.get_submission!(submission.submission_id)
      assert reloaded.submission_progress == ""
      assert reloaded.date_submitted
    end

    test "menolak submission tanpa judul" do
      user = author_fixture(1)
      assert {:ok, result} = Submissions.start_submission(user, 1)

      submission = result.submission

      assert {:ok, _} =
               Submissions.create_submission_file(
                 submission,
                 %{path: "test/manuscript.pdf", mimetype: "application/pdf"},
                 %{file_stage: SimpleJournalSystem.Ojs.FileStage.submission()}
               )

      assert {:error, :title_required} = Submissions.submit_submission(submission)
    end

    test "menolak submission tanpa file naskah" do
      user = author_fixture(1)
      assert {:ok, result} = Submissions.start_submission(user, 1)

      submission = result.submission

      assert {:ok, _} =
               Submissions.update_author_metadata(
                 submission.submission_id,
                 user.user_id,
                 %{"title" => "Judul Tes", "abstract" => "Abstrak Tes"}
               )

      assert {:error, :manuscript_required} =
               Submissions.submit_submission(submission)
    end
  end

  describe "update_author_metadata/3" do
    test "author berhasil menyimpan judul dan abstrak" do
      user = author_fixture(1)
      assert {:ok, result} = Submissions.start_submission(user, 1)

      submission = result.submission
      publication = result.publication

      result =
        Submissions.update_author_metadata(
          submission.submission_id,
          user.user_id,
          %{"title" => "Judul Tes", "abstract" => "Abstrak Tes"}
        )

      assert {:ok, _} = result

      title =
        Repo.get_by!(PublicationSetting,
          publication_id: publication.publication_id,
          locale: "id",
          setting_name: "title"
        )

      abstract =
        Repo.get_by!(PublicationSetting,
          publication_id: publication.publication_id,
          locale: "id",
          setting_name: "abstract"
        )

      assert title.setting_value == "Judul Tes"
      assert abstract.setting_value == "Abstrak Tes"
    end

    test "user lain tidak boleh mengubah metadata" do
      author = author_fixture(1)
      other_user = author_fixture(1)
      assert {:ok, result} = Submissions.start_submission(author, 1)

      assert {:error, :not_authorized} =
               Submissions.update_author_metadata(
                 result.submission.submission_id,
                 other_user.user_id,
                 %{"title" => "Judul Ilegal", "abstract" => ""}
               )
    end

    test "metadata tidak bisa diubah setelah submission dikirim" do
      user = author_fixture(1)
      assert {:ok, result} = Submissions.start_submission(user, 1)

      assert {:ok, _} =
               Submissions.update_author_metadata(
                 result.submission.submission_id,
                 user.user_id,
                 %{"title" => "Judul Tes", "abstract" => "Abstrak Tes"}
               )

      assert {:ok, _} =
               Submissions.create_submission_file(
                 result.submission,
                 %{path: "test/manuscript.pdf", mimetype: "application/pdf"},
                 %{file_stage: SimpleJournalSystem.Ojs.FileStage.submission()}
               )

      assert {:ok, submitted} = Submissions.submit_submission(result.submission)

      assert {:error, :already_submitted} =
               Submissions.update_author_metadata(
                 submitted.submission_id,
                 user.user_id,
                 %{"title" => "Judul Baru", "abstract" => ""}
               )
    end

    test "judul wajib diisi" do
      user = author_fixture(1)
      assert {:ok, result} = Submissions.start_submission(user, 1)

      assert {:error, :title_required} =
               Submissions.update_author_metadata(
                 result.submission.submission_id,
                 user.user_id,
                 %{"title" => "  ", "abstract" => "Abstrak"}
               )
    end
  end

  describe "submission files" do
    test "membuat metadata file dan menghubungkannya dengan submission" do
      submission = submission_fixture()

      assert {:ok, %{file: file, submission_file: submission_file}} =
               Submissions.create_submission_file(
                 submission,
                 %{path: "test/document.pdf", mimetype: "application/pdf"},
                 %{file_stage: 1}
               )

      assert file.path == "test/document.pdf"
      assert file.mimetype == "application/pdf"
      assert submission_file.submission_id == submission.submission_id
      assert submission_file.file_id == file.file_id
      assert submission_file.file_stage == 1
      assert submission_file.created_at
      assert submission_file.updated_at
    end

    test "mengambil daftar file milik submission" do
      submission = submission_fixture()

      assert {:ok, %{submission_file: created}} =
               Submissions.create_submission_file(
                 submission,
                 %{path: "test/document.pdf", mimetype: "application/pdf"},
                 %{file_stage: 1}
               )

      files = Submissions.list_submission_files(submission.submission_id)

      assert length(files) == 1

      assert hd(files).submission_file.submission_file_id ==
               created.submission_file_id

      assert hd(files).file.path == "test/document.pdf"
    end

    test "mengambil submission file berdasarkan ID" do
      submission = submission_fixture()

      assert {:ok, %{submission_file: created}} =
               Submissions.create_submission_file(
                 submission,
                 %{path: "test/document.pdf", mimetype: "application/pdf"},
                 %{file_stage: 1}
               )

      result = Submissions.get_submission_file!(created.submission_file_id)

      assert result.submission_file_id == created.submission_file_id
    end

    test "membatalkan penyimpanan metadata jika submission file gagal dibuat" do
      submission = submission_fixture()
      files_before = Repo.aggregate(File, :count, :file_id)

      assert {:error, %Ecto.Changeset{}} =
               Submissions.create_submission_file(
                 submission,
                 %{path: "test/document.pdf", mimetype: "application/pdf"},
                 %{}
               )

      files_after = Repo.aggregate(File, :count, :file_id)

      assert files_after == files_before
    end
  end

  describe "author_owns_submission?/2" do
    test "mengembalikan true untuk Author yang ditugaskan" do
      user = author_fixture(1)
      submission = submission_fixture()

      group =
        Repo.one!(
          from ug in UserGroup,
            join: uug in UserUserGroup,
            on: uug.user_group_id == ug.user_group_id,
            where:
              uug.user_id == ^user.user_id and
                ug.context_id == 1 and
                ug.role_id == ^Roles.author(),
            select: ug
        )

      Repo.insert!(%StageAssignment{
        submission_id: submission.submission_id,
        user_id: user.user_id,
        user_group_id: group.user_group_id,
        date_assigned: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
      })

      assert Submissions.author_owns_submission?(
               submission.submission_id,
               user.user_id
             )
    end

    test "mengembalikan false untuk user yang tidak ditugaskan" do
      submission = submission_fixture()
      user = user_fixture()

      refute Submissions.author_owns_submission?(
               submission.submission_id,
               user.user_id
             )
    end
  end

  describe "create_author_submission_file/4" do
    test "Author yang ditugaskan boleh membuat file submission" do
      user = author_fixture(1)
      submission = submission_fixture()

      group =
        Repo.one!(
          from ug in UserGroup,
            join: uug in UserUserGroup,
            on: uug.user_group_id == ug.user_group_id,
            where:
              uug.user_id == ^user.user_id and
                ug.context_id == 1 and
                ug.role_id == ^Roles.author(),
            select: ug
        )

      Repo.insert!(%StageAssignment{
        submission_id: submission.submission_id,
        user_id: user.user_id,
        user_group_id: group.user_group_id,
        date_assigned: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
      })

      assert {:ok, %{file: file, submission_file: submission_file}} =
               Submissions.create_author_submission_file(
                 user,
                 submission.submission_id,
                 %{path: "test/author.pdf", mimetype: "application/pdf"},
                 %{file_stage: 1}
               )

      assert file.path == "test/author.pdf"
      assert submission_file.submission_id == submission.submission_id
    end

    test "user yang bukan Author pemilik ditolak" do
      user = user_fixture()
      submission = submission_fixture()

      assert {:error, :not_authorized} =
               Submissions.create_author_submission_file(
                 user,
                 submission.submission_id,
                 %{path: "test/unauthorized.pdf", mimetype: "application/pdf"},
                 %{file_stage: 1}
               )
    end

    test "submission yang tidak ditemukan ditolak" do
      user = user_fixture()

      assert {:error, :submission_not_found} =
               Submissions.create_author_submission_file(
                 user,
                 -1,
                 %{path: "test/missing.pdf", mimetype: "application/pdf"},
                 %{file_stage: 1}
               )
    end
  end
end
