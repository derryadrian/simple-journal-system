defmodule SimpleJournalSystem.Submissions.Workflow do
  @moduledoc """
  Halaman workflow satu naskah (`/dashboard/editorial?workflowSubmissionId=ID`).

  Menentukan siapa boleh membuka naskah, mengumpulkan data yang ditampilkan
  (file, peserta, diskusi), dan menugaskan atau mencabut editor (`stage_assignments`).

  Akses (mengikuti OJS):

    * Site Admin dan Manager membuka naskah terkirim mana pun di jurnal.
    * Sub-editor dan Assistant hanya yang ditugaskan kepada mereka.
    * Author pemilik naskah membuka naskahnya sendiri (hanya baca).
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Ojs.FileStage
  alias SimpleJournalSystem.Reviews.Assignments, as: ReviewerAssignments
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Reviews.Revisions
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Copyediting
  alias SimpleJournalSystem.Submissions.Metadata
  alias SimpleJournalSystem.Submissions.Publishing
  alias SimpleJournalSystem.Submissions.AuthorFiles
  alias SimpleJournalSystem.Submissions.Decisions
  alias SimpleJournalSystem.Submissions.Discussions
  alias SimpleJournalSystem.Submissions.EditorDashboard
  alias SimpleJournalSystem.Submissions.PublicationSetting
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  @assoc_submission 1_048_585

  # --- akses ---------------------------------------------------------------

  @doc """
  Memeriksa akses user ke naskah. `{:ok, %{submission: s, mode: :editor | :author,
  manage?: boolean}}` atau `{:error, :not_found}`.

  `manage?` benar untuk Admin dan Manager (boleh menugaskan editor).
  """
  def access(journal, user, submission_id) do
    roles = EditorDashboard.roles(user.user_id, journal.journal_id)

    case Repo.get(Submission, submission_id) do
      %Submission{context_id: context_id, date_submitted: submitted} = submission
      when context_id == journal.journal_id and not is_nil(submitted) ->
        cond do
          EditorDashboard.editorial?(roles) and
              (EditorDashboard.unassigned_access?(roles) or editor_assigned?(submission, user)) ->
            manage? = EditorDashboard.unassigned_access?(roles)

            {:ok,
             %{
               submission: submission,
               mode: :editor,
               manage?: manage?,
               decide?: Decisions.can_decide?(submission, user, manage?)
             }}

          Submissions.author_owns_submission?(submission.submission_id, user.user_id) ->
            {:ok, %{submission: submission, mode: :author, manage?: false, decide?: false}}

          true ->
            {:error, :not_found}
        end

      _ ->
        {:error, :not_found}
    end
  end

  defp editor_assigned?(%Submission{} = submission, user) do
    Repo.exists?(
      from sa in StageAssignment,
        join: ug in UserGroup,
        on: ug.user_group_id == sa.user_group_id,
        where:
          sa.submission_id == ^submission.submission_id and sa.user_id == ^user.user_id and
            ug.role_id in ^assignable_roles()
    )
  end

  defp assignable_roles, do: [Roles.manager(), Roles.sub_editor(), Roles.assistant()]

  # --- data halaman ---------------------------------------------------------

  @doc "Data untuk halaman workflow dari hasil `access/3`."
  def load(
        %{submission: submission, manage?: manage?, decide?: decide?, mode: mode},
        user \\ nil
      ) do
    [row] = AuthorDashboard.build_rows([submission])
    participants = participants(submission)
    round = last_round(submission)
    discussions = if(user, do: Discussions.list(submission, user, manage?), else: [])

    %{
      submission: submission,
      row: row,
      abstract: publication_text(submission, "abstract"),
      files: AuthorFiles.list(submission),
      review_files: AuthorFiles.list(submission, FileStage.review_file()),
      copyedit_files: AuthorFiles.list(submission, FileStage.final()),
      copyedited_files: Copyediting.list(submission),
      production_files: AuthorFiles.list(submission, FileStage.production_ready()),
      can_upload_copyedits?: mode == :editor and Copyediting.open?(submission),
      decide?: decide?,
      revision_files: Revisions.list(submission),
      can_upload_revisions?: mode == :author and Revisions.open?(submission),
      genres: AuthorFiles.genres(submission.context_id, submission.locale),
      author_comments: if(mode == :author, do: author_review_comments(submission), else: []),
      decision_files: decision_files(submission),
      publishing: publishing(submission),
      metadata: metadata(submission, decide?),
      review_round: round,
      # Daftar reviewer (nama dan komentar rahasia) hanya untuk editor.
      reviewers: if(round && mode == :editor, do: ReviewerAssignments.list(round), else: []),
      reviewer_candidates:
        if(round && decide?, do: ReviewerAssignments.candidates(submission, round), else: []),
      review_defaults: ReviewerAssignments.defaults(submission),
      decisions: if(decide?, do: Decisions.available(submission), else: []),
      participants: participants,
      discussions: discussions,
      invitable: if(user, do: Discussions.invitable(submission, user), else: []),
      activity: if(mode == :editor, do: activity(submission), else: []),
      assignable: if(manage?, do: assignable(submission, participants), else: [])
    }
  end

  # Komentar reviewer yang boleh dibaca author, tanpa identitas reviewer.
  # Komentar reviewer baru terlihat oleh author setelah editor mengambil keputusan
  # di tahap review (accept, revisi, resubmit, atau decline), seperti di OJS.
  defp author_review_comments(%Submission{} = submission) do
    if Repo.exists?(
         from d in SimpleJournalSystem.Submissions.EditDecision,
           where: d.submission_id == ^submission.submission_id and d.stage_id == 3
       ) do
      review_comments_for_author(submission)
    else
      []
    end
  end

  defp review_comments_for_author(%Submission{} = submission) do
    Repo.all(
      from c in SimpleJournalSystem.Submissions.SubmissionComment,
        where:
          c.submission_id == ^submission.submission_id and c.comment_type == 2 and
            c.viewable == 1 and not is_nil(c.comments) and c.comments != "",
        order_by: [asc: c.comment_id],
        select: c.comments
    )
  end

  # Data kartu Publication (galley, issue, jadwal) di tahap Copyediting/Production
  # dan sesudah terbit. Kosong untuk naskah yang belum sampai sana.
  defp publishing(%Submission{} = submission) do
    pub = Publishing.publication(submission)

    if submission.stage_id in [4, 5] or submission.status in [3, 5] do
      issues = SimpleJournalSystem.Issues.list(submission.context_id)

      %{
        visible?: true,
        status: submission.status,
        publication: pub,
        issue_id: pub && pub.issue_id,
        issues: issues,
        galleys: Publishing.galleys(submission),
        candidates: Publishing.galley_candidates(submission),
        editable?: Publishing.editable?(submission)
      }
    else
      %{visible?: false}
    end
  end

  # File yang bisa dipilih editor untuk tiap keputusan.
  defp decision_files(%Submission{} = submission) do
    review = AuthorFiles.list(submission, FileStage.review_file())
    revisions = AuthorFiles.list(submission, FileStage.review_revision())

    %{
      "accept" => review ++ revisions,
      "new_round" => revisions,
      "send_to_production" =>
        Enum.uniq_by(
          AuthorFiles.list(submission, FileStage.final()) ++ Copyediting.list(submission),
          &{&1.name, &1.genre}
        )
    }
  end

  # Data form metadata (judul, abstrak, kontributor) untuk editor.
  defp metadata(%Submission{} = submission, decide?) do
    %{
      editable?: decide? and Metadata.editable?(submission),
      title: publication_text(submission, "title"),
      abstract: publication_text(submission, "abstract"),
      contributors: Contributors.list(submission)
    }
  end

  defp last_round(%Submission{} = submission) do
    Repo.one(
      from r in ReviewRound,
        where: r.submission_id == ^submission.submission_id,
        order_by: [desc: r.round],
        limit: 1
    )
  end

  defp publication_text(%Submission{current_publication_id: nil}, _name), do: ""

  defp publication_text(%Submission{} = submission, name) do
    Repo.one(
      from ps in PublicationSetting,
        where:
          ps.publication_id == ^submission.current_publication_id and ps.setting_name == ^name and
            ps.locale == ^(submission.locale || ""),
        select: ps.setting_value,
        limit: 1
    ) || ""
  end

  defp participants(%Submission{} = submission) do
    rows =
      Repo.all(
        from sa in StageAssignment,
          join: ug in UserGroup,
          on: ug.user_group_id == sa.user_group_id,
          where: sa.submission_id == ^submission.submission_id,
          order_by: [asc: sa.stage_assignment_id],
          select: %{
            assignment_id: sa.stage_assignment_id,
            user_id: sa.user_id,
            user_group_id: sa.user_group_id,
            role_id: ug.role_id
          }
      )

    names = display_names(Enum.map(rows, & &1.user_id))
    groups = group_names(Enum.map(rows, & &1.user_group_id), submission.locale)

    Enum.map(rows, fn row ->
      row
      |> Map.put(:name, Map.get(names, row.user_id, "User #{row.user_id}"))
      |> Map.put(:group_name, Map.get(groups, row.user_group_id, "Participant"))
      |> Map.put(:removable?, row.role_id in assignable_roles())
    end)
  end

  # Riwayat aktivitas naskah dari `event_log` (hanya untuk editor), terbaru di atas.
  defp activity(%Submission{} = submission) do
    rows =
      Repo.all(
        from l in "event_log",
          where: l.assoc_type == @assoc_submission and l.assoc_id == ^submission.submission_id,
          order_by: [desc: l.date_logged, desc: l.log_id],
          limit: 50,
          select: %{log_id: l.log_id, user_id: l.user_id, date: l.date_logged, message: l.message}
      )

    names = display_names(Enum.reject(Enum.map(rows, & &1.user_id), &is_nil/1))

    Enum.map(rows, fn row ->
      row
      |> Map.put(:who, if(row.user_id, do: Map.get(names, row.user_id, "User"), else: "System"))
      |> Map.put(:text, activity_text(row.message))
    end)
  end

  @activity_text %{
    "editor.submission.decision.sendExternalReview.log" => "Sent to review",
    "editor.submission.decision.skipReview.log" => "Skipped review",
    "editor.submission.decision.decline.log" => "Declined the submission",
    "editor.submission.decision.revertDecline.log" => "Reverted the decline",
    "editor.submission.decision.accept.log" => "Accepted the submission",
    "editor.submission.decision.requestRevisions.log" => "Requested revisions",
    "editor.submission.decision.resubmit.log" => "Asked to resubmit for review",
    "editor.submission.decision.newReviewRound.log" => "Started a new review round",
    "editor.submission.decision.sendToProduction.log" => "Sent to production",
    "editor.submission.decision.backToCopyediting.log" => "Sent back to copyediting",
    "log.review.reviewerAssigned" => "Reviewer assigned",
    "log.review.reviewCleared" => "Reviewer removed",
    "log.review.reviewAccepted" => "Reviewer accepted the review request",
    "log.review.reviewDeclined" => "Reviewer declined the review request",
    "log.review.reviewReady" => "Review submitted",
    "publication.event.scheduled" => "Scheduled for publication",
    "publication.event.published" => "Published",
    "publication.event.unpublished" => "Unpublished",
    "submission.event.submissionSubmitted" => "Submission submitted",
    "submission.event.fileRevised" => "File revised",
    "submission.event.fileUploaded" => "File uploaded",
    "submission.event.fileEdited" => "File edited",
    "submission.event.general.metadataUpdated" => "Metadata updated",
    "submission.event.general.messageSent" => "Message sent",
    "submission.event.participantAdded" => "Participant added",
    "submission.event.participantRemoved" => "Participant removed"
  }

  # Kunci yang belum dikenal diubah jadi kalimat dari bagian terakhirnya,
  # mis. "submission.event.fileRevised" -> "File revised".
  defp activity_text(nil), do: ""

  defp activity_text(message) do
    Map.get_lazy(@activity_text, message, fn ->
      if String.match?(message, ~r/^[A-Za-z]+(\.[A-Za-z]+)+$/) do
        message
        |> String.split(".")
        |> List.last()
        |> String.replace(~r/([a-z])([A-Z])/, "\\1 \\2")
        |> String.downcase()
        |> String.capitalize()
      else
        message
      end
    end)
  end

  @doc "Nama tampilan: nama depan + belakang dari user_settings, kalau tidak ada username."
  def display_names([]), do: %{}

  def display_names(user_ids) do
    user_ids = Enum.uniq(user_ids)

    usernames =
      Map.new(
        Repo.all(
          from u in "users", where: u.user_id in ^user_ids, select: {u.user_id, u.username}
        )
      )

    parts =
      from(s in "user_settings",
        where: s.user_id in ^user_ids and s.setting_name in ["givenName", "familyName"],
        order_by: [asc: s.user_setting_id],
        select: {s.user_id, s.setting_name, s.setting_value}
      )
      |> Repo.all()
      |> Enum.reject(fn {_id, _name, value} -> value in [nil, ""] end)
      |> Enum.group_by(&elem(&1, 0))

    Map.new(user_ids, fn id ->
      entries = Map.get(parts, id, [])
      given = Enum.find_value(entries, fn {_i, n, v} -> if n == "givenName", do: v end)
      family = Enum.find_value(entries, fn {_i, n, v} -> if n == "familyName", do: v end)

      name = [given, family] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
      {id, if(name == "", do: Map.get(usernames, id, "User #{id}"), else: name)}
    end)
  end

  defp group_names([], _locale), do: %{}

  defp group_names(group_ids, locale) do
    from(s in "user_group_settings",
      where: s.user_group_id in ^Enum.uniq(group_ids) and s.setting_name == "name",
      select: {s.user_group_id, s.locale, s.setting_value}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), fn {_id, l, v} -> {l, v} end)
    |> Map.new(fn {id, values} ->
      value =
        case List.keyfind(values, locale || "", 0) do
          {_l, v} when v not in [nil, ""] -> v
          _ -> Enum.find_value(values, fn {_l, v} -> if v not in [nil, ""], do: v end)
        end

      {id, value || "Participant"}
    end)
  end

  @doc """
  File naskah (tahap submission, review, atau copyediting) yang boleh diunduh
  editor. `{:ok, %{path, name}}` atau `:error`.
  """
  def downloadable_file(%Submission{} = submission, submission_file_id)
      when is_integer(submission_file_id) do
    stages = [
      FileStage.submission(),
      FileStage.review_file(),
      FileStage.review_revision(),
      FileStage.final(),
      FileStage.copyedit(),
      FileStage.production_ready()
    ]

    row =
      Repo.one(
        from sf in SimpleJournalSystem.Submissions.SubmissionFile,
          join: f in SimpleJournalSystem.Submissions.File,
          on: f.file_id == sf.file_id,
          where:
            sf.submission_file_id == ^submission_file_id and
              sf.submission_id == ^submission.submission_id and sf.file_stage in ^stages,
          select: %{path: f.path, submission_file_id: sf.submission_file_id}
      )

    case row do
      nil ->
        :error

      %{path: path} ->
        name =
          Repo.one(
            from s in "submission_file_settings",
              where: s.submission_file_id == ^submission_file_id and s.setting_name == "name",
              select: s.setting_value,
              limit: 1
          )

        {:ok, %{path: path, name: name || "file-#{submission_file_id}"}}
    end
  end

  def downloadable_file(_submission, _id), do: :error

  # --- penugasan editor -----------------------------------------------------

  # Pilihan "Assign": user yang ada di grup editorial untuk tahap naskah ini
  # dan belum ditugaskan. Nilai `"user_id:user_group_id"`.
  defp assignable(%Submission{} = submission, participants) do
    taken = MapSet.new(participants, &{&1.user_id, &1.user_group_id})
    now = NaiveDateTime.utc_now()

    candidates =
      Repo.all(
        from uug in "user_user_groups",
          join: ug in UserGroup,
          on: ug.user_group_id == uug.user_group_id,
          left_join: ugs in "user_group_stage",
          on:
            ugs.user_group_id == ug.user_group_id and ugs.context_id == ^submission.context_id and
              ugs.stage_id == ^submission.stage_id,
          where:
            ug.context_id == ^submission.context_id and ug.role_id in ^assignable_roles() and
              (ug.role_id == ^Roles.manager() or not is_nil(ugs.user_group_id)) and
              (is_nil(uug.date_end) or uug.date_end > ^now),
          select: {uug.user_id, uug.user_group_id},
          distinct: true
      )
      |> Enum.reject(&MapSet.member?(taken, &1))

    names = display_names(Enum.map(candidates, &elem(&1, 0)))
    groups = group_names(Enum.map(candidates, &elem(&1, 1)), submission.locale)

    candidates
    |> Enum.map(fn {user_id, group_id} ->
      %{
        value: "#{user_id}:#{group_id}",
        label: "#{Map.get(names, user_id)} (#{Map.get(groups, group_id)})"
      }
    end)
    |> Enum.sort_by(& &1.label)
  end

  @doc """
  Menugaskan user ke naskah dalam grup tertentu.

  `:ok`, atau `{:error, :invalid}` (grup bukan editorial, user bukan anggota, atau
  grup tidak boleh bekerja di tahap ini) / `{:error, :already_assigned}`.
  """
  def assign(%Submission{} = submission, user_id, user_group_id)
      when is_integer(user_id) and is_integer(user_group_id) do
    group = Repo.get(UserGroup, user_group_id)

    cond do
      not valid_assignment?(submission, group, user_id) ->
        {:error, :invalid}

      Repo.exists?(
        from sa in StageAssignment,
          where:
            sa.submission_id == ^submission.submission_id and sa.user_id == ^user_id and
                sa.user_group_id == ^user_group_id
      ) ->
        {:error, :already_assigned}

      true ->
        Repo.insert!(%StageAssignment{
          submission_id: submission.submission_id,
          user_group_id: user_group_id,
          user_id: user_id,
          date_assigned: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second),
          recommend_only: 0,
          can_change_metadata: group.permit_metadata_edit
        })

        :ok
    end
  end

  def assign(_submission, _user_id, _user_group_id), do: {:error, :invalid}

  defp valid_assignment?(_submission, nil, _user_id), do: false

  defp valid_assignment?(%Submission{} = submission, %UserGroup{} = group, user_id) do
    now = NaiveDateTime.utc_now()

    group.context_id == submission.context_id and group.role_id in assignable_roles() and
      Repo.exists?(
        from uug in "user_user_groups",
          where:
            uug.user_id == ^user_id and uug.user_group_id == ^group.user_group_id and
              (is_nil(uug.date_end) or uug.date_end > ^now)
      ) and
      (group.role_id == Roles.manager() or
         Repo.exists?(
           from ugs in "user_group_stage",
             where:
               ugs.user_group_id == ^group.user_group_id and
                 ugs.context_id == ^submission.context_id and
                 ugs.stage_id == ^submission.stage_id
         ))
  end

  @doc "Mencabut penugasan editor. Penugasan author tidak bisa dicabut dari sini."
  def unassign(%Submission{} = submission, assignment_id) when is_integer(assignment_id) do
    {count, _} =
      Repo.delete_all(
        from sa in StageAssignment,
          where:
            sa.stage_assignment_id == ^assignment_id and
              sa.submission_id == ^submission.submission_id and
              sa.user_group_id in subquery(
                from ug in UserGroup,
                  where: ug.role_id in ^assignable_roles(),
                  select: ug.user_group_id
              )
      )

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  def unassign(_submission, _assignment_id), do: {:error, :not_found}
end
