defmodule SimpleJournalSystem.Notifications do
  @moduledoc """
  Email notifikasi alur editorial, seperti email otomatis OJS:

    * naskah diterima (ke author) dan naskah baru (ke editor),
    * undangan review (ke reviewer),
    * review terkirim (ke editor),
    * keputusan editor (ke author),
    * diskusi baru atau balasan (ke peserta diskusi).

  Pengiriman memakai `SimpleJournalSystem.Mailer` (Swoosh). Di development
  email tampil di `/dev/mailbox`, tanpa layanan email sungguhan. Kegagalan kirim
  tidak pernah mengganggu aksi pengguna: hanya dicatat di log.
  """

  import Ecto.Query, warn: false
  import Swoosh.Email, except: [from: 2]

  require Logger

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Mailer
  alias SimpleJournalSystem.NotificationPrefs
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.ReviewAssignment
  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.Workflow

  @default_from "contact@example.com"

  # --- peristiwa -------------------------------------------------------------

  @doc "Naskah selesai dikirim: konfirmasi ke author, pemberitahuan ke editor."
  def submission_received(%Submission{} = submission, journal) do
    safely(fn ->
      title = title(submission)
      link = editor_link(journal, submission)

      deliver(journal, authors(submission), "Submission received: #{title}", fn name ->
        """
        Dear #{name},

        Thank you for submitting "#{title}" to #{Journals.get_journal_name(journal)}.
        The editors will review it and contact you about the next steps.

        You can follow your submission here:
        #{author_link(journal, submission)}
        """
      end)

      deliver(
        journal,
        editors(submission, "article_submitted"),
        "New submission: #{title}",
        fn name ->
          """
          Dear #{name},

          A new submission, "#{title}", has been received and needs your attention.

          #{link}
          """
        end
      )
    end)
  end

  @doc "Reviewer ditugaskan: undangan review."
  def review_request(%{review_id: review_id}, journal) do
    safely(fn ->
      with %ReviewAssignment{} = a <- Repo.get(ReviewAssignment, review_id),
           %Submission{} = submission <- Repo.get(Submission, a.submission_id) do
        title = title(submission)

        deliver(journal, users([a.reviewer_id]), "Invitation to review: #{title}", fn name ->
          """
          Dear #{name},

          You have been asked to review the submission "#{title}" for #{Journals.get_journal_name(journal)}.
          Please reply by #{date(a.date_response_due)} and complete your review by #{date(a.date_due)}.

          Accept or decline the request here:
          #{base(journal)}/dashboard/reviewAssignments
          """
        end)
      end
    end)
  end

  @doc "Pengingat ke reviewer: belum menjawab undangan, atau belum menyelesaikan review."
  def review_reminder(%{review_id: review_id}, journal) do
    safely(fn ->
      with %ReviewAssignment{} = a <- Repo.get(ReviewAssignment, review_id),
           %Submission{} = submission <- Repo.get(Submission, a.submission_id) do
        title = title(submission)

        request =
          if a.date_confirmed do
            "Please complete your review by #{date(a.date_due)}."
          else
            "Please accept or decline the request by #{date(a.date_response_due)}."
          end

        deliver(journal, users([a.reviewer_id]), "Reminder: review of #{title}", fn name ->
          """
          Dear #{name},

          This is a reminder about your review of "#{title}" for #{Journals.get_journal_name(journal)}.
          #{request}

          #{base(journal)}/dashboard/reviewAssignments
          """
        end)
      end
    end)
  end

  @doc "Reviewer mengirim review: pemberitahuan ke editor."
  def review_submitted(%{review_id: review_id}, journal) do
    safely(fn ->
      with %ReviewAssignment{} = a <- Repo.get(ReviewAssignment, review_id),
           %Submission{} = submission <- Repo.get(Submission, a.submission_id) do
        title = title(submission)

        deliver(
          journal,
          editors(submission, "review_comment"),
          "Review submitted: #{title}",
          fn name ->
            """
            Dear #{name},

            A reviewer has submitted a review for "#{title}".

            #{editor_link(journal, submission)}
            """
          end
        )
      end
    end)
  end

  @doc "Keputusan editor: pemberitahuan ke author."
  def decision(%Submission{} = submission, journal, decision) do
    safely(fn ->
      title = title(submission)
      {subject, text} = decision_text(decision)

      deliver(journal, authors(submission), "#{subject}: #{title}", fn name ->
        """
        Dear #{name},

        #{text}

        Submission: "#{title}"
        #{author_link(journal, submission)}
        """
      end)
    end)
  end

  @doc "Diskusi baru atau balasan: ke peserta diskusi selain pengirimnya."
  def discussion(%Submission{} = submission, journal, query_id, sender, kind) do
    safely(fn ->
      ids =
        Repo.all(
          from p in "query_participants",
            where: p.query_id == ^query_id and p.user_id != ^sender.user_id,
            select: p.user_id
        )

      title = title(submission)
      verb = if kind == :new, do: "New discussion", else: "New reply in discussion"

      event = if kind == :new, do: "discussion_added", else: "discussion_activity"

      deliver(
        journal,
        NotificationPrefs.subscribed(users(ids), event),
        "#{verb}: #{title}",
        fn name ->
          """
          Dear #{name},

          There is a #{String.downcase(verb)} on the submission "#{title}".

          #{discussion_link(journal, submission, ids)}
          """
        end
      )
    end)
  end

  # --- isi email ---------------------------------------------------------------

  defp decision_text("send_to_review"),
    do: {"Sent to review", "Your submission has been sent for peer review."}

  defp decision_text("skip_review"),
    do:
      {"Accepted for copyediting", "Your submission has been accepted and moved to copyediting."}

  defp decision_text("accept"),
    do:
      {"Submission accepted",
       "We are pleased to tell you that your submission has been accepted."}

  defp decision_text("request_revisions"),
    do:
      {"Revisions required",
       "The reviewers have asked for revisions. Please upload a revised version."}

  defp decision_text("resubmit"),
    do:
      {"Resubmit for review",
       "Your submission needs substantial changes. Please revise and resubmit it."}

  defp decision_text(d) when d in ["decline", "decline_review"],
    do: {"Decision: declined", "We regret that we cannot accept your submission for publication."}

  defp decision_text(d) when d in ["revert_decline", "revert_decline_review"],
    do: {"Decline reverted", "The decision to decline your submission has been reverted."}

  defp decision_text("new_round"),
    do: {"New review round", "A new review round has been started for your submission."}

  defp decision_text("send_to_production"),
    do: {"Sent to production", "Your submission has been sent to production."}

  defp decision_text("back_from_production"),
    do: {"Back to copyediting", "Your submission has been returned to the copyediting stage."}

  defp decision_text(_),
    do: {"Editorial decision", "The editors recorded a decision on your submission."}

  # --- penerima ----------------------------------------------------------------

  defp authors(submission), do: role_users(submission, [Roles.author()])

  defp editors(submission), do: role_users(submission, [Roles.manager(), Roles.sub_editor()])

  # Editor yang belum mematikan email untuk peristiwa ini.
  defp editors(submission, event), do: NotificationPrefs.subscribed(editors(submission), event)

  defp role_users(%Submission{} = submission, roles) do
    ids =
      Repo.all(
        from sa in "stage_assignments",
          join: ug in "user_groups",
          on: ug.user_group_id == sa.user_group_id,
          where: sa.submission_id == ^submission.submission_id and ug.role_id in ^roles,
          select: sa.user_id,
          distinct: true
      )

    users(ids)
  end

  defp users([]), do: []

  defp users(ids) do
    names = Workflow.display_names(ids)

    Repo.all(
      from u in "users",
        where: u.user_id in ^ids and u.disabled == 0,
        select: %{user_id: u.user_id, email: u.email}
    )
    |> Enum.map(&Map.put(&1, :name, Map.get(names, &1.user_id, "User")))
  end

  # --- pengiriman ----------------------------------------------------------------

  defp deliver(_journal, [], _subject, _body_fun), do: :ok

  defp deliver(journal, recipients, title_text, body_fun) do
    sender = Journals.get_localized_setting(journal, "contactEmail") || @default_from
    from_name = Journals.get_journal_name(journal)

    Enum.each(recipients, fn r ->
      if r.email not in [nil, ""] do
        new()
        |> to({r.name, r.email})
        |> Swoosh.Email.from({from_name, sender})
        |> subject("[#{from_name}] #{title_text}")
        |> text_body(body_fun.(r.name))
        |> Mailer.deliver()
        |> case do
          {:ok, _} -> :ok
          {:error, reason} -> Logger.warning("Email to #{r.email} failed: #{inspect(reason)}")
        end
      end
    end)
  end

  # Kegagalan email tidak boleh membatalkan aksi pengguna.
  defp safely(fun) do
    fun.()
    :ok
  rescue
    error ->
      Logger.warning("Notification failed: #{Exception.message(error)}")
      :ok
  end

  # --- pendukung ------------------------------------------------------------------

  defp title(%Submission{} = submission) do
    case AuthorDashboard.build_rows([submission]) do
      [%{title: title}] when title not in [nil, ""] -> title
      _ -> "Untitled submission"
    end
  end

  defp base(journal), do: SimpleJournalSystemWeb.Endpoint.url() <> "/#{journal.path}"

  defp editor_link(journal, s),
    do: "#{base(journal)}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}"

  defp author_link(journal, s),
    do: "#{base(journal)}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}"

  # Penerima diskusi bisa editor atau author; tautan editor tetap aman karena
  # halaman workflow memeriksa akses masing-masing.
  defp discussion_link(journal, s, _ids), do: editor_link(journal, s)

  defp date(nil), do: "the due date"
  defp date(%NaiveDateTime{} = dt), do: dt |> NaiveDateTime.to_date() |> Date.to_iso8601()
  defp date(_), do: "the due date"
end
