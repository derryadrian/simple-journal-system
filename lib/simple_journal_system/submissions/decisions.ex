defmodule SimpleJournalSystem.Submissions.Decisions do
  @moduledoc """
  Keputusan editor pada tahap Submission, mengikuti OJS 3.5
  (`PKP\\decision\\types\\*`):

    * `send_to_review` (kode 3): naskah pindah ke tahap Review, review round 1
      dibuat (status "pending reviewers"), file terpilih disalin ke file review.
    * `skip_review` (kode 17, "Accept and Skip Review"): naskah pindah ke tahap
      Copyediting, file terpilih disalin sebagai file copyediting.
    * `decline` (kode 8, initial decline): status naskah jadi Declined.
    * `revert_decline` (kode 16): naskah yang di-decline kembali Queued.

  Setiap keputusan dicatat di `edit_decisions` dan `event_log`.
  Email ke author belum ada (ditunda).
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Ojs.Decision
  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Ojs.SubmissionStatus
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Ojs.ReviewRoundStatus
  alias SimpleJournalSystem.Reviews.Assignments
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Reviews.ReviewRoundFile
  alias SimpleJournalSystem.Submissions.EditDecision
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @assoc_submission 1_048_585
  # SUBMISSION_LOG_EDITOR_DECISION
  @event_editor_decision 805_306_371
  # REVIEW_ROUND_STATUS_PENDING_REVIEWERS
  @round_pending_reviewers 6

  @types ~w(send_to_review skip_review decline revert_decline accept request_revisions resubmit decline_review revert_decline_review new_round send_to_production back_from_production)

  @doc "Nama keputusan yang dikenal."
  def types, do: @types

  @doc """
  Keputusan yang tersedia untuk naskah ini, berupa daftar
  `%{id, label, description, files?}`.
  """
  def available(%Submission{status: 1, stage_id: 1}) do
    [
      %{
        id: "send_to_review",
        label: "Send for Review",
        description: "Send this submission to the review stage.",
        files?: true
      },
      %{
        id: "skip_review",
        label: "Accept and Skip Review",
        description: "Accept this submission and send it to the copyediting stage.",
        files?: true
      },
      %{
        id: "decline",
        label: "Decline Submission",
        description: "Decline this submission. It will be archived as declined.",
        files?: false
      }
    ]
  end

  def available(%Submission{status: 4, stage_id: 1}) do
    [
      %{
        id: "revert_decline",
        label: "Reverse Decline",
        description: "Return this declined submission to the active queue.",
        files?: false
      }
    ]
  end

  def available(%Submission{status: 1, stage_id: 3} = submission) do
    round = Assignments.current_round(submission)

    base = [
      %{
        id: "accept",
        label: "Accept Submission",
        description: "Accept this submission and send it to the copyediting stage.",
        files?: true
      },
      %{
        id: "request_revisions",
        label: "Request Revisions",
        description: "The author must submit revisions. No new review round is needed.",
        files?: false
      },
      %{
        id: "resubmit",
        label: "Resubmit for Review",
        description: "The author must resubmit; another review round will follow.",
        files?: false
      },
      %{
        id: "decline_review",
        label: "Decline Submission",
        description: "Decline this submission. It will be archived as declined.",
        files?: false
      }
    ]

    if round && round.status in [1, 2, 11, 15] do
      base ++
        [
          %{
            id: "new_round",
            label: "Start New Review Round",
            description: "Open another review round with the revised files.",
            files?: true
          }
        ]
    else
      base
    end
  end

  def available(%Submission{status: 4, stage_id: 3}) do
    [
      %{
        id: "revert_decline_review",
        label: "Reverse Decline",
        description: "Return this declined submission to the review stage.",
        files?: false
      }
    ]
  end

  def available(%Submission{status: 1, stage_id: 4}) do
    [
      %{
        id: "send_to_production",
        label: "Send To Production",
        description: "Copyediting is done. Send this submission to the production stage.",
        files?: true
      }
    ]
  end

  def available(%Submission{status: 1, stage_id: 5}) do
    [
      %{
        id: "back_from_production",
        label: "Back to Copyediting",
        description: "Return this submission from production to the copyediting stage.",
        files?: false
      }
    ]
  end

  def available(_submission), do: []

  @doc """
  Apakah user boleh mengambil keputusan: Admin/Manager, atau sub-editor yang
  ditugaskan dengan hak penuh (bukan "recommend only").
  """
  def can_decide?(%Submission{} = submission, user, manage?) do
    manage? or
      Repo.exists?(
        from sa in StageAssignment,
          join: ug in UserGroup,
          on: ug.user_group_id == sa.user_group_id,
          where:
            sa.submission_id == ^submission.submission_id and sa.user_id == ^user.user_id and
              sa.recommend_only == 0 and ug.role_id in ^[Roles.manager(), Roles.sub_editor()]
      )
  end

  @doc """
  Mencatat dan menjalankan keputusan.

  `file_ids` adalah id `submission_files` (tahap submission) yang dipromosikan.
  Hasil: `{:ok, submission}` atau `{:error, :invalid_decision}`.
  """
  def decide(%Submission{} = submission, editor, decision, file_ids \\ []) do
    Repo.transaction(fn ->
      # Selalu dibaca ulang dari database di dalam transaksi: keputusan yang
      # tersedia mengikuti keadaan naskah sekarang, dan dua klik bersamaan
      # tidak lolos dua kali.
      current = Repo.get!(Submission, submission.submission_id)

      if decision in Enum.map(available(current), & &1.id) do
        apply_decision(current, editor, decision, file_ids)
      else
        Repo.rollback(:invalid_decision)
      end
    end)
  end

  # --- tiap keputusan -------------------------------------------------------

  defp apply_decision(submission, editor, "send_to_review", file_ids) do
    record(submission, editor, Decision.external_review(), 1, nil, nil)

    round =
      Repo.insert!(%ReviewRound{
        submission_id: submission.submission_id,
        stage_id: 3,
        round: 1,
        status: @round_pending_reviewers
      })

    files = promote(submission, file_ids, FileStage.review_file())

    Enum.each(files, fn sf ->
      Repo.insert!(%ReviewRoundFile{
        submission_id: submission.submission_id,
        review_round_id: round.review_round_id,
        stage_id: 3,
        submission_file_id: sf.submission_file_id
      })
    end)

    log(submission, editor, "editor.submission.decision.sendExternalReview.log")
    move(submission, stage_id: 3)
  end

  defp apply_decision(submission, editor, "skip_review", file_ids) do
    record(submission, editor, Decision.skip_external_review(), 1, nil, nil)
    promote(submission, file_ids, FileStage.final())
    log(submission, editor, "editor.submission.decision.skipReview.log")
    move(submission, stage_id: 4)
  end

  defp apply_decision(submission, editor, "decline", _file_ids) do
    record(submission, editor, Decision.initial_decline(), 1, nil, nil)
    log(submission, editor, "editor.submission.decision.decline.log")
    move(submission, status: SubmissionStatus.declined())
  end

  defp apply_decision(submission, editor, "revert_decline", _file_ids) do
    record(submission, editor, Decision.revert_initial_decline(), 1, nil, nil)
    log(submission, editor, "editor.submission.decision.revertDecline.log")
    move(submission, status: SubmissionStatus.queued())
  end

  # --- keputusan tahap review -------------------------------------------------

  defp apply_decision(submission, editor, "accept", file_ids) do
    round = Assignments.current_round(submission)
    record_in_round(submission, editor, Decision.accept(), round)

    promote(
      submission,
      file_ids,
      FileStage.final(),
      [FileStage.review_file(), FileStage.review_revision()]
    )

    set_round_status(round, ReviewRoundStatus.accepted())
    log(submission, editor, "editor.submission.decision.accept.log")
    move(submission, stage_id: 4)
  end

  defp apply_decision(submission, editor, "request_revisions", _file_ids) do
    round = Assignments.current_round(submission)
    record_in_round(submission, editor, Decision.pending_revisions(), round)
    set_round_status(round, ReviewRoundStatus.revisions_requested())
    log(submission, editor, "editor.submission.decision.requestRevisions.log")
    move(submission, [])
  end

  defp apply_decision(submission, editor, "resubmit", _file_ids) do
    round = Assignments.current_round(submission)
    record_in_round(submission, editor, Decision.resubmit(), round)
    set_round_status(round, ReviewRoundStatus.resubmit_for_review())
    log(submission, editor, "editor.submission.decision.resubmit.log")
    move(submission, [])
  end

  defp apply_decision(submission, editor, "decline_review", _file_ids) do
    round = Assignments.current_round(submission)
    record_in_round(submission, editor, Decision.decline(), round)
    set_round_status(round, ReviewRoundStatus.declined())
    log(submission, editor, "editor.submission.decision.decline.log")
    move(submission, status: SubmissionStatus.declined())
  end

  defp apply_decision(submission, editor, "revert_decline_review", _file_ids) do
    round = Assignments.current_round(submission)
    record_in_round(submission, editor, Decision.revert_decline(), round)
    # Status round dihitung ulang dari penugasan reviewer, seperti OJS.
    if round, do: Assignments.recalculate_round_status(round)
    log(submission, editor, "editor.submission.decision.revertDecline.log")
    move(submission, status: SubmissionStatus.queued())
  end

  defp apply_decision(submission, editor, "new_round", file_ids) do
    previous = Assignments.current_round(submission)
    record_in_round(submission, editor, Decision.new_external_round(), previous)

    round =
      Repo.insert!(%ReviewRound{
        submission_id: submission.submission_id,
        stage_id: 3,
        round: previous.round + 1,
        status: ReviewRoundStatus.pending_reviewers()
      })

    files =
      promote(submission, file_ids, FileStage.review_file(), [FileStage.review_revision()])

    Enum.each(files, fn sf ->
      Repo.insert!(%ReviewRoundFile{
        submission_id: submission.submission_id,
        review_round_id: round.review_round_id,
        stage_id: 3,
        submission_file_id: sf.submission_file_id
      })
    end)

    log(submission, editor, "editor.submission.decision.newReviewRound.log")
    move(submission, [])
  end

  defp apply_decision(submission, editor, "send_to_production", file_ids) do
    record(submission, editor, Decision.send_to_production(), 4, nil, nil)

    promote(
      submission,
      file_ids,
      FileStage.production_ready(),
      [FileStage.final(), FileStage.copyedit()]
    )

    log(submission, editor, "editor.submission.decision.sendToProduction.log")
    move(submission, stage_id: 5)
  end

  defp apply_decision(submission, editor, "back_from_production", _file_ids) do
    record(submission, editor, Decision.back_from_production(), 5, nil, nil)
    log(submission, editor, "editor.submission.decision.backToCopyediting.log")
    move(submission, stage_id: 4)
  end

  # Keputusan di tahap review dicatat dengan review round dan nomor round-nya.
  defp record_in_round(submission, editor, code, round) do
    record(submission, editor, code, 3, round && round.review_round_id, round && round.round)
  end

  defp set_round_status(nil, _status), do: :ok

  defp set_round_status(%ReviewRound{} = round, status) do
    round |> Ecto.Changeset.change(status: status) |> Repo.update!()
  end

  # --- pendukung ------------------------------------------------------------

  defp record(submission, editor, code, stage_id, review_round_id, round) do
    Repo.insert!(
      EditDecision.changeset(%EditDecision{}, %{
        submission_id: submission.submission_id,
        review_round_id: review_round_id,
        stage_id: stage_id,
        round: round,
        editor_id: editor.user_id,
        decision: code,
        date_decided: now()
      })
    )
  end

  defp log(submission, editor, message) do
    Repo.insert_all("event_log", [
      %{
        assoc_type: @assoc_submission,
        assoc_id: submission.submission_id,
        user_id: editor.user_id,
        date_logged: now(),
        event_type: @event_editor_decision,
        message: message,
        is_translated: 0
      }
    ])
  end

  defp move(submission, changes) do
    submission
    |> Ecto.Changeset.change(changes)
    |> Ecto.Changeset.put_change(:date_last_activity, now())
    |> Ecto.Changeset.put_change(:last_modified, now())
    |> Repo.update!()
  end

  # Menyalin file tahap submission ke tahap baru (file fisik yang sama), seperti
  # PromoteFiles di OJS. Id yang bukan milik naskah ini diabaikan.
  defp promote(submission, file_ids, file_stage),
    do: promote(submission, file_ids, file_stage, [FileStage.submission()])

  defp promote(_submission, [], _file_stage, _from_stages), do: []

  defp promote(submission, file_ids, file_stage, from_stages) do
    sources =
      Repo.all(
        from sf in SubmissionFile,
          where:
            sf.submission_id == ^submission.submission_id and
              sf.file_stage in ^from_stages and sf.submission_file_id in ^file_ids,
          order_by: [asc: sf.submission_file_id]
      )

    Enum.map(sources, fn source ->
      copy =
        Repo.insert!(%SubmissionFile{
          submission_id: source.submission_id,
          file_id: source.file_id,
          source_submission_file_id: source.submission_file_id,
          genre_id: source.genre_id,
          file_stage: file_stage,
          viewable: source.viewable,
          created_at: now(),
          updated_at: now(),
          uploader_user_id: source.uploader_user_id
        })

      settings =
        Repo.all(
          from s in "submission_file_settings",
            where: s.submission_file_id == ^source.submission_file_id,
            select: %{
              locale: s.locale,
              setting_name: s.setting_name,
              setting_value: s.setting_value
            }
        )

      if settings != [] do
        Repo.insert_all(
          "submission_file_settings",
          Enum.map(settings, &Map.put(&1, :submission_file_id, copy.submission_file_id))
        )
      end

      copy
    end)
  end

  defp now, do: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
end
