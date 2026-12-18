defmodule SimpleJournalSystem.Reviews.ReviewerFlow do
  @moduledoc """
  Sisi reviewer: daftar tugas, terima atau tolak undangan, panduan, lalu kirim
  review dan rekomendasi. Mengikuti `PKPReviewerReviewStep1/2/3Form` dan
  `ReviewerAction::confirmReview` di OJS 3.5.

  Kolom `review_assignments.step`: 1 undangan, 2 panduan, 3 unduh dan review,
  4 selesai.

    * Terima: `date_confirmed` diisi, `declined` 0, lanjut ke step 2.
    * Tolak: `declined` 1 dan `date_confirmed` diisi.
    * Kirim review: `date_completed` dan `recommendation` diisi, komentar masuk
      ke `submission_comments` (tipe peer review; yang `viewable` boleh dibaca
      author, yang privat hanya editor).

  Email belum ada (ditunda).
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Ojs.ReviewRecommendation
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.Assignments
  alias SimpleJournalSystem.Reviews.ReviewAssignment
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Submissions.PublicationSetting
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.SubmissionComment
  alias SimpleJournalSystem.Submissions.SubmissionFile

  @assoc_submission 1_048_585
  # SUBMISSION_LOG_REVIEW_ACCEPT, _DECLINE, _READY
  @event_accept 1_073_741_830
  @event_decline 1_073_741_831
  @event_ready 1_073_741_848
  # SubmissionComment::COMMENT_TYPE_PEER_REVIEW
  @comment_peer_review 2

  @views [
    {"reviewer-action-required", "Action Required by me"},
    {"reviewer-assignments-all", "All assignments"},
    {"reviewer-assignments-completed", "Completed"},
    {"reviewer-assignments-declined", "Declined"}
  ]

  def views, do: @views

  def normalize_view(view) do
    if view in Enum.map(@views, &elem(&1, 0)), do: view, else: "reviewer-action-required"
  end

  def view_label(view_id), do: Map.fetch!(Map.new(@views), normalize_view(view_id))

  @doc "Apakah user punya grup Reviewer di jurnal ini."
  def reviewer?(user_id, context_id) do
    Repo.exists?(
      from uug in "user_user_groups",
        join: ug in "user_groups",
        on: ug.user_group_id == uug.user_group_id,
        where:
          uug.user_id == ^user_id and ug.context_id == ^context_id and
            ug.role_id == ^Roles.reviewer()
    )
  end

  # --- daftar ---------------------------------------------------------------

  @doc "Jumlah penugasan per tampilan: `%{view_id => n}`."
  def counts(user_id, context_id) do
    entries = entries(user_id, context_id)
    Map.new(@views, fn {id, _} -> {id, length(filter(entries, id))} end)
  end

  @doc "Penugasan reviewer untuk satu tampilan, terbaru dulu."
  def list(user_id, context_id, view) do
    entries(user_id, context_id)
    |> filter(normalize_view(view))
    |> build_rows()
  end

  defp entries(user_id, context_id) do
    Repo.all(
      from a in ReviewAssignment,
        join: s in Submission,
        on: s.submission_id == a.submission_id,
        where:
          a.reviewer_id == ^user_id and s.context_id == ^context_id and a.cancelled == 0 and
            not is_nil(s.date_submitted),
        order_by: [desc: a.review_id],
        select: {a, s}
    )
  end

  defp filter(entries, "reviewer-assignments-all"), do: entries

  defp filter(entries, "reviewer-assignments-completed"),
    do: Enum.filter(entries, fn {a, _s} -> a.date_completed != nil end)

  defp filter(entries, "reviewer-assignments-declined"),
    do: Enum.filter(entries, fn {a, _s} -> a.declined == 1 end)

  defp filter(entries, _action_required),
    do: Enum.filter(entries, fn {a, _s} -> a.date_completed == nil and a.declined == 0 end)

  defp build_rows(entries) do
    submissions = Enum.map(entries, &elem(&1, 1))
    titles = Map.new(AuthorDashboard.build_rows(submissions), &{&1.submission_id, &1.title})

    Enum.map(entries, fn {a, s} ->
      %{
        review_id: a.review_id,
        submission_id: s.submission_id,
        title: Map.get(titles, s.submission_id) || "Untitled Submission",
        round: a.round,
        date_response_due: a.date_response_due,
        date_due: a.date_due,
        status: status_label(a)
      }
    end)
  end

  # --- satu penugasan ---------------------------------------------------------

  @doc """
  Penugasan milik reviewer ini di jurnal ini, atau `nil` (bukan miliknya,
  jurnal lain, dibatalkan, atau naskah belum dikirim).
  """
  def get(user_id, context_id, review_id) when is_integer(review_id) do
    Repo.one(
      from a in ReviewAssignment,
        join: s in Submission,
        on: s.submission_id == a.submission_id,
        where:
          a.review_id == ^review_id and a.reviewer_id == ^user_id and
            s.context_id == ^context_id and a.cancelled == 0 and not is_nil(s.date_submitted),
        select: a
    )
  end

  def get(_user_id, _context_id, _review_id), do: nil

  @doc "Data halaman review: judul, abstrak, file yang boleh dilihat, komentar sendiri."
  def detail(%ReviewAssignment{} = a) do
    submission = Repo.get!(Submission, a.submission_id)
    [row] = AuthorDashboard.build_rows([submission])

    %{
      assignment: a,
      submission: submission,
      title: row.title || "Untitled Submission",
      abstract: abstract(submission),
      files: files(a),
      comments: own_comments(a, 1),
      private_comments: own_comments(a, 0),
      step: step_of(a),
      status: status_label(a),
      recommendations: recommendation_options()
    }
  end

  @doc "Langkah aktif (1-4) untuk penugasan ini."
  def step_of(%ReviewAssignment{declined: 1}), do: :declined
  def step_of(%ReviewAssignment{date_completed: c}) when not is_nil(c), do: 4
  def step_of(%ReviewAssignment{step: step}), do: min(max(step || 1, 1), 3)

  def recommendation_options do
    Enum.map([1, 2, 3, 4, 5, 6], &{&1, ReviewRecommendation.name(&1)})
  end

  def status_label(%ReviewAssignment{} = a) do
    cond do
      a.declined == 1 -> "Declined"
      a.date_completed -> "Review submitted"
      a.date_confirmed -> "Review in progress"
      true -> "Awaiting response"
    end
  end

  # --- tindakan ---------------------------------------------------------------

  @doc "Menerima undangan. Hanya saat belum direspons. `{:ok, a}` atau `{:error, :invalid_step}`."
  def accept(%ReviewAssignment{} = a, user, competing_interests \\ nil) do
    transition(a, 1, fn fresh ->
      fresh
      |> Ecto.Changeset.change(%{
        date_confirmed: now(),
        declined: 0,
        date_reminded: nil,
        step: 2,
        competing_interests: blank_to_nil(competing_interests),
        last_modified: now()
      })
      |> Repo.update!()
      |> tap(&log(&1, user, @event_accept, "log.review.reviewAccepted"))
    end)
  end

  @doc "Menolak undangan."
  def decline(%ReviewAssignment{} = a, user) do
    transition(a, 1, fn fresh ->
      fresh
      |> Ecto.Changeset.change(%{
        date_confirmed: now(),
        declined: 1,
        date_reminded: nil,
        last_modified: now()
      })
      |> Repo.update!()
      |> tap(&log(&1, user, @event_decline, "log.review.reviewDeclined"))
      |> tap(&refresh_round/1)
    end)
  end

  @doc "Selesai membaca panduan: lanjut ke langkah 3."
  def continue_guidelines(%ReviewAssignment{} = a) do
    transition(a, 2, fn fresh ->
      fresh |> Ecto.Changeset.change(%{step: 3, last_modified: now()}) |> Repo.update!()
    end)
  end

  @doc """
  Mengirim review. `attrs`: `:recommendation` (wajib, 1-6), `:comments`
  (untuk author dan editor), `:comments_private` (hanya editor).
  `{:ok, a}` atau `{:error, :invalid_step | :invalid_recommendation}`.
  """
  def submit(%ReviewAssignment{} = a, user, attrs) do
    with {:ok, recommendation} <- parse_recommendation(attrs[:recommendation]) do
      transition(a, 3, fn fresh ->
        save_comment(fresh, user, attrs[:comments], 1)
        save_comment(fresh, user, attrs[:comments_private], 0)

        fresh
        |> Ecto.Changeset.change(%{
          date_completed: now(),
          recommendation: recommendation,
          step: 4,
          last_modified: now()
        })
        |> Repo.update!()
        |> tap(&log(&1, user, @event_ready, "log.review.reviewReady"))
        |> tap(&refresh_round/1)
      end)
    end
  end

  @doc "File yang boleh diunduh reviewer, atau `nil`."
  def granted_file(%ReviewAssignment{declined: 0, cancelled: 0} = a, submission_file_id)
      when is_integer(submission_file_id) do
    Enum.find(files(a), &(&1.submission_file_id == submission_file_id))
  end

  def granted_file(_a, _id), do: nil

  # --- pendukung ------------------------------------------------------------

  # Menjalankan aksi hanya bila penugasan masih di langkah yang benar; baca
  # ulang dalam transaksi supaya dua klik bersamaan tidak lolos dua kali.
  defp transition(%ReviewAssignment{} = a, expected_step, fun) do
    result =
      Repo.transaction(fn ->
        fresh = Repo.get!(ReviewAssignment, a.review_id)

        if fresh.cancelled == 0 and fresh.declined == 0 and fresh.date_completed == nil and
             step_of(fresh) == expected_step do
          fun.(fresh)
        else
          Repo.rollback(:invalid_step)
        end
      end)

    result
  end

  defp parse_recommendation(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} ->
        if ReviewRecommendation.valid?(n), do: {:ok, n}, else: {:error, :invalid_recommendation}

      _ ->
        {:error, :invalid_recommendation}
    end
  end

  # Satu komentar per jenis (viewable / privat) per penugasan: ditimpa kalau ada.
  defp save_comment(a, user, text, viewable) do
    text = String.trim(to_string(text))

    if text != "" do
      existing =
        Repo.one(
          from c in SubmissionComment,
            where:
              c.assoc_id == ^a.review_id and c.author_id == ^user.user_id and
                c.comment_type == ^@comment_peer_review and c.viewable == ^viewable,
            limit: 1
        )

      case existing do
        nil ->
          Repo.insert!(%SubmissionComment{
            comment_type: @comment_peer_review,
            role_id: Roles.reviewer(),
            submission_id: a.submission_id,
            assoc_id: a.review_id,
            author_id: user.user_id,
            comment_title: "",
            comments: text,
            date_posted: now(),
            viewable: viewable
          })

        comment ->
          comment
          |> Ecto.Changeset.change(comments: text, date_modified: now())
          |> Repo.update!()
      end
    end
  end

  defp own_comments(a, viewable) do
    Repo.one(
      from c in SubmissionComment,
        where:
          c.assoc_id == ^a.review_id and c.author_id == ^a.reviewer_id and
            c.comment_type == ^@comment_peer_review and c.viewable == ^viewable,
        select: c.comments,
        limit: 1
    ) || ""
  end

  # File review yang diberikan editor untuk penugasan ini (tabel review_files).
  defp files(%ReviewAssignment{} = a) do
    rows =
      Repo.all(
        from rf in "review_files",
          join: sf in SubmissionFile,
          on: sf.submission_file_id == rf.submission_file_id,
          join: f in SimpleJournalSystem.Submissions.File,
          on: f.file_id == sf.file_id,
          where: rf.review_id == ^a.review_id and sf.file_stage == ^FileStage.review_file(),
          order_by: [asc: sf.submission_file_id],
          select: %{submission_file_id: sf.submission_file_id, path: f.path, mimetype: f.mimetype}
      )

    names =
      from(s in "submission_file_settings",
        where:
          s.submission_file_id in ^Enum.map(rows, & &1.submission_file_id) and
            s.setting_name == "name",
        select: {s.submission_file_id, s.setting_value}
      )
      |> Repo.all()
      |> Map.new()

    Enum.map(rows, &Map.put(&1, :name, Map.get(names, &1.submission_file_id) || "File"))
  end

  defp abstract(%Submission{current_publication_id: nil}), do: ""

  defp abstract(%Submission{} = submission) do
    Repo.one(
      from ps in PublicationSetting,
        where:
          ps.publication_id == ^submission.current_publication_id and
            ps.setting_name == "abstract" and ps.locale == ^(submission.locale || ""),
        select: ps.setting_value,
        limit: 1
    ) || ""
  end

  defp refresh_round(%ReviewAssignment{review_round_id: round_id}) do
    case Repo.get(ReviewRound, round_id) do
      nil -> :ok
      round -> Assignments.refresh_round_status(round)
    end
  end

  defp log(%ReviewAssignment{} = a, user, event_type, message) do
    Repo.insert_all("event_log", [
      %{
        assoc_type: @assoc_submission,
        assoc_id: a.submission_id,
        user_id: user.user_id,
        date_logged: now(),
        event_type: event_type,
        message: message,
        is_translated: 0
      }
    ])
  end

  defp blank_to_nil(value) do
    case String.trim(to_string(value)) do
      "" -> nil
      text -> text
    end
  end

  defp now, do: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
end
