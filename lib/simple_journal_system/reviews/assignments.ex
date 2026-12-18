defmodule SimpleJournalSystem.Reviews.Assignments do
  @moduledoc """
  Penugasan reviewer pada review round (`review_assignments`), mengikuti
  `EditorAction::addReviewer` dan `UnassignReviewerForm` di OJS 3.5.

    * Reviewer adalah user di grup ber-role Reviewer (4096) pada jurnal yang sama.
    * Satu reviewer hanya bisa ditugaskan sekali per round.
    * Tanggal jatuh tempo bawaan dari pengaturan jurnal `numWeeksPerResponse`
      (bawaan 3 minggu) dan `numWeeksPerReview` (bawaan 4 minggu).
    * File yang boleh dilihat reviewer dicatat di `review_files`.
    * Cabut penugasan: dihapus kalau reviewer belum konfirmasi, ditandai
      cancelled kalau sudah.

  Email ke reviewer belum ada (ditunda).
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Ojs.ReviewAssignmentConsidered
  alias SimpleJournalSystem.Ojs.ReviewMethod
  alias SimpleJournalSystem.Ojs.ReviewRecommendation
  alias SimpleJournalSystem.Ojs.ReviewRoundStatus
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.ReviewAssignment
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionComment
  alias SimpleJournalSystem.Submissions.SubmissionFile
  alias SimpleJournalSystem.Submissions.Workflow

  @assoc_submission 1_048_585
  # SUBMISSION_LOG_REVIEW_ASSIGN dan SUBMISSION_LOG_REVIEW_CLEAR
  @event_assign 1_073_741_825
  @event_clear 1_073_741_844

  @doc "Review round terakhir di tahap review untuk naskah ini, atau `nil`."
  def current_round(%Submission{} = submission) do
    Repo.one(
      from r in ReviewRound,
        where: r.submission_id == ^submission.submission_id and r.stage_id == 3,
        order_by: [desc: r.round],
        limit: 1
    )
  end

  @doc """
  Nilai bawaan form "Add Reviewer": metode review dan tanggal jatuh tempo
  (`%{review_method, response_due, review_due}`, tanggal berupa `Date`).
  """
  def defaults(%Submission{} = submission, today \\ Date.utc_today()) do
    settings = journal_settings(submission.context_id)

    %{
      review_method: default_method(settings["defaultReviewMode"]),
      response_due: Date.add(today, 7 * weeks(settings["numWeeksPerResponse"], 3)),
      review_due: Date.add(today, 7 * weeks(settings["numWeeksPerReview"], 4))
    }
  end

  @doc "Daftar penugasan reviewer di round ini, lengkap dengan nama dan status."
  def list(%ReviewRound{} = round) do
    rows =
      Repo.all(
        from a in ReviewAssignment,
          where: a.review_round_id == ^round.review_round_id,
          order_by: [asc: a.review_id]
      )

    names = Workflow.display_names(Enum.map(rows, & &1.reviewer_id))
    comments = review_comments(Enum.map(rows, & &1.review_id))

    Enum.map(rows, fn a ->
      %{
        review_id: a.review_id,
        reviewer_id: a.reviewer_id,
        name: Map.get(names, a.reviewer_id, "User #{a.reviewer_id}"),
        review_method: a.review_method,
        method_name: ReviewMethod.name(a.review_method),
        date_response_due: a.date_response_due,
        date_due: a.date_due,
        status: assignment_status(a),
        can_remind?: remindable?(a),
        date_reminded: a.date_reminded,
        recommendation: a.recommendation,
        recommendation_name: a.recommendation && ReviewRecommendation.name(a.recommendation),
        comments: Map.get(comments, {a.review_id, 1}),
        private_comments: Map.get(comments, {a.review_id, 0})
      }
    end)
  end

  # Komentar reviewer per penugasan: %{{review_id, viewable} => teks}.
  defp review_comments([]), do: %{}

  defp review_comments(review_ids) do
    from(c in SubmissionComment,
      where: c.assoc_id in ^review_ids and c.comment_type == 2,
      select: {c.assoc_id, c.viewable, c.comments}
    )
    |> Repo.all()
    |> Map.new(fn {id, viewable, text} -> {{id, viewable}, text} end)
  end

  @doc "Reviewer yang masih bisa dipilih untuk round ini: `[%{value, label}]`."
  def candidates(%Submission{} = submission, %ReviewRound{} = round) do
    taken =
      Repo.all(
        from a in ReviewAssignment,
          where: a.review_round_id == ^round.review_round_id,
          select: a.reviewer_id
      )

    involved = involved_ids(submission)

    ids =
      Repo.all(reviewer_ids_query(submission.context_id))
      |> Enum.reject(&(&1 in taken or &1 in involved))

    names = Workflow.display_names(ids)

    ids
    |> Enum.map(&%{value: Integer.to_string(&1), label: Map.get(names, &1)})
    |> Enum.sort_by(& &1.label)
  end

  @doc """
  Menugaskan reviewer. `params` berisi `:reviewer_id`, `:review_method`,
  `:response_due`, `:review_due` (kalimat `Date`/"YYYY-MM-DD"), `:file_ids`.

  Hasil `{:ok, assignment}` atau `{:error, :no_round | :invalid_reviewer |
  :already_assigned | :invalid_dates | :invalid_method}`.
  """
  def assign(%Submission{} = submission, editor, params) do
    with %ReviewRound{} = round <- current_round(submission) || {:error, :no_round},
         {:ok, reviewer_id} <- parse_reviewer(submission, params[:reviewer_id]),
         :ok <- check_not_assigned(round, reviewer_id),
         {:ok, method} <- parse_method(params[:review_method], submission),
         {:ok, response_due, review_due} <- parse_dates(params) do
      Repo.transaction(fn ->
        now = now()

        assignment =
          Repo.insert!(%ReviewAssignment{
            submission_id: submission.submission_id,
            reviewer_id: reviewer_id,
            date_assigned: now,
            date_notified: now,
            date_response_due: end_of_day(response_due),
            date_due: end_of_day(review_due),
            last_modified: now,
            review_round_id: round.review_round_id,
            stage_id: round.stage_id,
            review_method: method,
            round: round.round,
            considered: ReviewAssignmentConsidered.new()
          })

        grant_files(assignment, round, params[:file_ids] || [])

        log(submission, editor, @event_assign, "log.review.reviewerAssigned")
        touch(submission)
        refresh_round_status(round)
        assignment
      end)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Mencabut penugasan reviewer. `:ok` atau `{:error, :not_found}`.
  """
  def unassign(%Submission{} = submission, review_id) when is_integer(review_id) do
    assignment =
      Repo.one(
        from a in ReviewAssignment,
          where: a.review_id == ^review_id and a.submission_id == ^submission.submission_id
      )

    case assignment do
      nil ->
        {:error, :not_found}

      %ReviewAssignment{} = a ->
        {:ok, _} =
          Repo.transaction(fn ->
            if a.date_confirmed do
              a
              |> Ecto.Changeset.change(cancelled: 1, date_cancelled: now())
              |> Repo.update!()
            else
              Repo.delete_all(from rf in "review_files", where: rf.review_id == ^a.review_id)
              Repo.delete!(a)
            end

            log(submission, nil, @event_clear, "log.review.reviewCleared")
            touch(submission)

            round = Repo.get(ReviewRound, a.review_round_id)
            if round, do: refresh_round_status(round)
          end)

        :ok
    end
  end

  def unassign(_submission, _review_id), do: {:error, :not_found}

  @doc """
  Mencatat pengingat ke reviewer (`date_reminded`). Hanya untuk penugasan yang
  masih berjalan. `{:ok, assignment}`, `{:error, :not_found}` atau
  `{:error, :not_pending}` (sudah selesai, ditolak, atau dibatalkan).
  """
  def remind(%Submission{} = submission, review_id) when is_integer(review_id) do
    assignment =
      Repo.one(
        from a in ReviewAssignment,
          where: a.review_id == ^review_id and a.submission_id == ^submission.submission_id
      )

    cond do
      is_nil(assignment) ->
        {:error, :not_found}

      not remindable?(assignment) ->
        {:error, :not_pending}

      true ->
        {:ok,
         assignment
         |> Ecto.Changeset.change(
           date_reminded: now(),
           reminder_was_automatic: 0,
           last_modified: now()
         )
         |> Repo.update!()}
    end
  end

  def remind(_submission, _review_id), do: {:error, :not_found}

  defp remindable?(%ReviewAssignment{} = a),
    do: a.cancelled != 1 and a.declined != 1 and is_nil(a.date_completed)

  # Status yang ditetapkan oleh keputusan editor atau revisi author: tidak boleh
  # ditimpa hasil hitung penugasan reviewer.
  @decided_statuses [1, 2, 4, 5, 11, 15]

  @doc """
  Menghitung ulang status review round dari penugasan di dalamnya, kecuali
  round yang statusnya sudah ditetapkan keputusan editor (revisi, resubmit,
  accepted, declined).
  """
  def refresh_round_status(%ReviewRound{} = round) do
    round = Repo.get!(ReviewRound, round.review_round_id)

    if round.status in @decided_statuses do
      round
    else
      recalculate_round_status(round)
    end
  end

  @doc """
  Menghitung ulang status dari penugasan reviewer (pending reviewers, pending
  reviews, reviews ready, reviews overdue), apa pun status sebelumnya.
  """
  def recalculate_round_status(%ReviewRound{} = round) do
    active =
      Repo.all(
        from a in ReviewAssignment,
          where:
            a.review_round_id == ^round.review_round_id and a.cancelled == 0 and a.declined == 0
      )

    status =
      cond do
        active == [] -> ReviewRoundStatus.pending_reviewers()
        Enum.any?(active, &(&1.date_completed != nil)) -> ReviewRoundStatus.reviews_ready()
        Enum.any?(active, &overdue?/1) -> ReviewRoundStatus.reviews_overdue()
        true -> ReviewRoundStatus.pending_reviews()
      end

    round |> Ecto.Changeset.change(status: status) |> Repo.update!()
  end

  # --- pendukung ------------------------------------------------------------

  defp reviewer_ids_query(context_id) do
    from uug in "user_user_groups",
      join: ug in "user_groups",
      on: ug.user_group_id == uug.user_group_id,
      where:
        ug.context_id == ^context_id and ug.role_id == ^Roles.reviewer() and
          (is_nil(uug.date_end) or uug.date_end > ^NaiveDateTime.utc_now()),
      select: uug.user_id,
      distinct: true
  end

  # Author dan peserta naskah ini tidak boleh mereview naskahnya sendiri.
  defp involved_ids(%Submission{} = submission) do
    Repo.all(
      from sa in StageAssignment,
        where: sa.submission_id == ^submission.submission_id,
        select: sa.user_id
    )
  end

  defp parse_reviewer(%Submission{} = submission, value) do
    with {id, ""} <- Integer.parse(to_string(value)),
         true <- id in Repo.all(reviewer_ids_query(submission.context_id)),
         false <- id in involved_ids(submission) do
      {:ok, id}
    else
      _ -> {:error, :invalid_reviewer}
    end
  end

  defp check_not_assigned(round, reviewer_id) do
    if Repo.exists?(
         from a in ReviewAssignment,
           where: a.review_round_id == ^round.review_round_id and a.reviewer_id == ^reviewer_id
       ),
       do: {:error, :already_assigned},
       else: :ok
  end

  defp parse_method(nil, submission), do: {:ok, defaults(submission).review_method}

  defp parse_method(value, _submission) do
    case Integer.parse(to_string(value)) do
      {m, ""} -> if ReviewMethod.valid?(m), do: {:ok, m}, else: {:error, :invalid_method}
      _ -> {:error, :invalid_method}
    end
  end

  # Kedua tanggal wajib; batas review tidak boleh sebelum batas respons.
  defp parse_dates(params) do
    with {:ok, response_due} <- to_date(params[:response_due]),
         {:ok, review_due} <- to_date(params[:review_due]),
         true <- Date.compare(review_due, response_due) != :lt do
      {:ok, response_due, review_due}
    else
      _ -> {:error, :invalid_dates}
    end
  end

  defp to_date(%Date{} = d), do: {:ok, d}
  defp to_date(value) when is_binary(value), do: Date.from_iso8601(value)
  defp to_date(_), do: :error

  # Hanya file review milik round ini yang boleh dibuka untuk reviewer.
  defp grant_files(_assignment, _round, []), do: :ok

  defp grant_files(assignment, round, file_ids) do
    allowed =
      Repo.all(
        from sf in SubmissionFile,
          join: rrf in "review_round_files",
          on: rrf.submission_file_id == sf.submission_file_id,
          where:
            rrf.review_round_id == ^round.review_round_id and
              sf.file_stage == ^FileStage.review_file() and sf.submission_file_id in ^file_ids,
          select: sf.submission_file_id
      )

    case Enum.uniq(allowed) do
      [] ->
        :ok

      ids ->
        Repo.insert_all(
          "review_files",
          Enum.map(ids, &%{review_id: assignment.review_id, submission_file_id: &1})
        )
    end
  end

  defp assignment_status(%ReviewAssignment{} = a) do
    cond do
      a.cancelled == 1 -> "Cancelled"
      a.declined == 1 -> "Declined"
      a.date_completed -> "Review submitted"
      a.date_confirmed -> "Reviewer accepted"
      true -> "Awaiting response"
    end
  end

  defp overdue?(%ReviewAssignment{date_completed: nil, date_due: due}) when not is_nil(due),
    do: NaiveDateTime.compare(due, NaiveDateTime.utc_now()) == :lt

  defp overdue?(_), do: false

  defp log(submission, editor, event_type, message) do
    Repo.insert_all("event_log", [
      %{
        assoc_type: @assoc_submission,
        assoc_id: submission.submission_id,
        user_id: editor && editor.user_id,
        date_logged: now(),
        event_type: event_type,
        message: message,
        is_translated: 0
      }
    ])
  end

  defp touch(submission) do
    Repo.update_all(
      from(s in Submission, where: s.submission_id == ^submission.submission_id),
      set: [date_last_activity: now(), last_modified: now()]
    )
  end

  defp journal_settings(context_id) do
    from(s in "journal_settings",
      where:
        s.journal_id == ^context_id and
          s.setting_name in ["defaultReviewMode", "numWeeksPerResponse", "numWeeksPerReview"],
      select: {s.setting_name, s.setting_value}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp default_method(value) do
    case Integer.parse(to_string(value)) do
      {m, ""} -> if ReviewMethod.valid?(m), do: m, else: ReviewMethod.double_anonymous()
      _ -> ReviewMethod.double_anonymous()
    end
  end

  defp weeks(value, default) do
    case Integer.parse(to_string(value)) do
      {n, ""} when n > 0 -> n
      _ -> default
    end
  end

  defp end_of_day(%Date{} = date), do: NaiveDateTime.new!(date, ~T[23:59:59])
  defp now, do: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
end
