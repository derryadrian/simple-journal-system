defmodule SimpleJournalSystem.Submissions.EditorDashboard do
  @moduledoc """
  Data untuk dashboard editorial (`/dashboard/editorial`), mengikuti OJS 3.5.

  Aturan akses (dari `Repository::mapDashboardViews` dan `Collector::assignedTo`):

    * Site Admin dan Manager melihat semua naskah yang sudah dikirim di jurnal,
      termasuk yang belum punya editor.
    * Sub-editor dan Assistant hanya melihat naskah yang ditugaskan kepada mereka
      (baris `stage_assignments`).
    * Naskah yang belum dikirim (draft author) tidak tampil.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Accounts.UserUserGroup
  alias SimpleJournalSystem.Ojs.SubmissionStatus
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.ReviewAssignment
  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  @views [
    %{id: "assigned-to-me", label: "Assigned to me"},
    %{id: "active", label: "Active submissions"},
    %{id: "needs-editor", label: "Needs editor"},
    %{id: "initial-review", label: "All in submission stage"},
    %{id: "external-review", label: "All in peer review"},
    %{id: "reviews-submitted", label: "Reviews submitted"},
    %{id: "reviews-overdue", label: "Reviews overdue"},
    %{id: "copyediting", label: "All in copyediting stage"},
    %{id: "production", label: "All in production stage"},
    %{id: "scheduled", label: "Scheduled for publication"},
    %{id: "published", label: "Published"},
    %{id: "declined", label: "Declined"}
  ]

  @default_view "assigned-to-me"
  @no_reviews %{assigned: 0, submitted: 0, overdue: 0}

  @doc "Role id user di jurnal ini (Site Admin berlaku untuk semua jurnal)."
  def roles(user_id, context_id) do
    now = NaiveDateTime.utc_now()

    Repo.all(
      from uug in UserUserGroup,
        join: ug in UserGroup,
        on: ug.user_group_id == uug.user_group_id,
        where:
          uug.user_id == ^user_id and
            (ug.context_id == ^context_id or ug.role_id == ^Roles.site_admin()) and
            (is_nil(uug.date_end) or uug.date_end > ^now),
        select: ug.role_id
    )
    |> Enum.uniq()
  end

  @doc "Apakah role-role ini boleh membuka dashboard editorial."
  def editorial?(roles), do: Enum.any?(roles, &(&1 in editorial_roles()))

  @doc "Admin dan Manager boleh melihat naskah yang belum ditugaskan."
  def unassigned_access?(roles),
    do: Enum.any?(roles, &(&1 in [Roles.site_admin(), Roles.manager()]))

  defp editorial_roles,
    do: [Roles.site_admin(), Roles.manager(), Roles.sub_editor(), Roles.assistant()]

  @doc "View yang tersedia untuk role-role ini. \"Needs editor\" hanya untuk Admin/Manager."
  def views(roles) do
    if unassigned_access?(roles) do
      @views
    else
      Enum.reject(@views, &(&1.id == "needs-editor"))
    end
  end

  @doc "ID view yang valid untuk role ini; selain itu view bawaan."
  def normalize_view(view_id, roles) do
    if Enum.any?(views(roles), &(&1.id == view_id)), do: view_id, else: @default_view
  end

  @doc "Label view."
  def view_label(view_id) do
    case Enum.find(@views, &(&1.id == view_id)) do
      nil -> ""
      view -> view.label
    end
  end

  @doc "Jumlah naskah per view: `%{view_id => jumlah}`."
  def counts(user_id, context_id, roles) do
    entries = load_entries(user_id, context_id, roles)

    Map.new(views(roles), fn view ->
      {view.id, Enum.count(entries, &in_view?(&1, view.id))}
    end)
  end

  @doc """
  Daftar naskah untuk satu view, yang terbaru lebih dulu. Tiap baris punya
  `:submission_id`, `:title`, `:authors`, `:stage_id`, `:stage_name`, `:status`,
  `:needs_editor?`, `:days`, `:reviews` (`%{assigned:, submitted:, overdue:}` untuk
  putaran review terakhir; semuanya 0 bila belum ada reviewer), dan `:completed_reviews`
  (daftar review yang sudah dikirim, untuk popover Review Completed).
  """
  def list(user_id, context_id, roles, view_id) do
    entries =
      user_id
      |> load_entries(context_id, roles)
      |> Enum.filter(&in_view?(&1, view_id))

    completed = completed_reviews(entries)

    entries
    |> Enum.map(& &1.submission)
    |> AuthorDashboard.build_rows()
    |> Enum.zip_with(entries, fn row, entry ->
      row
      |> Map.put(:completed_reviews, Map.get(completed, entry.submission.submission_id, []))
      |> Map.put(:needs_editor?, not entry.has_editor?)
      |> Map.put(:reviews, entry.reviews)
      |> Map.put(:days, days_since(entry.submission.date_submitted))
    end)
  end

  @doc """
  Mempersempit dan mengurutkan baris hasil `list/4`.

  `opts`: `:q` (cari di ID, judul, nama penulis), `:stage` (id tahap sebagai teks:
  "1", "3", "4", "5") dan `:sort` ("id_asc", "id_desc", "days_asc", "days_desc").
  """
  def refine(rows, opts) do
    rows
    |> search(opts[:q])
    |> by_stage(opts[:stage])
    |> sort_rows(opts[:sort])
  end

  @stage_ids ~w(1 3 4 5)

  def stage_filters,
    do: [{"1", "Submission"}, {"3", "Review"}, {"4", "Copyediting"}, {"5", "Production"}]

  defp search(rows, q) when q in [nil, ""], do: rows

  defp search(rows, q) do
    needle = q |> String.trim() |> String.downcase()

    Enum.filter(rows, fn row ->
      haystack =
        [to_string(row.submission_id), row.title || "" | List.wrap(row.authors)]
        |> Enum.join(" ")
        |> String.downcase()

      String.contains?(haystack, needle)
    end)
  end

  defp by_stage(rows, stage) when stage in @stage_ids,
    do: Enum.filter(rows, &(to_string(&1.stage_id) == stage))

  defp by_stage(rows, _), do: rows

  defp sort_rows(rows, "id_asc"), do: Enum.sort_by(rows, & &1.submission_id, :asc)
  defp sort_rows(rows, "days_asc"), do: Enum.sort_by(rows, & &1.days, :asc)
  defp sort_rows(rows, "days_desc"), do: Enum.sort_by(rows, & &1.days, :desc)
  defp sort_rows(rows, _), do: Enum.sort_by(rows, & &1.submission_id, :desc)

  # Lama naskah sejak dikirim, dalam hari.
  defp days_since(nil), do: 0

  defp days_since(date_submitted) do
    max(NaiveDateTime.diff(NaiveDateTime.utc_now(), date_submitted, :day), 0)
  end

  # --- query ---------------------------------------------------------------

  defp load_entries(user_id, context_id, roles) do
    query =
      from s in Submission,
        where: s.context_id == ^context_id and not is_nil(s.date_submitted),
        order_by: [desc: s.submission_id]

    query =
      if unassigned_access?(roles) do
        query
      else
        from s in query, where: s.submission_id in subquery(assigned_to(user_id))
      end

    submissions = Repo.all(query)
    ids = Enum.map(submissions, & &1.submission_id)

    mine = MapSet.new(assigned_ids(user_id, ids))
    with_editor = MapSet.new(editor_assigned_ids(ids))
    review_stats = review_stats(ids)

    Enum.map(submissions, fn submission ->
      %{
        submission: submission,
        mine?: MapSet.member?(mine, submission.submission_id),
        has_editor?: MapSet.member?(with_editor, submission.submission_id),
        reviews: Map.get(review_stats, submission.submission_id, @no_reviews)
      }
    end)
  end

  # Review yang sudah dikirim reviewer pada putaran terakhir, per naskah, untuk
  # popover "Review Completed". Hanya untuk naskah yang masih di tahap review
  # (di OJS ikonnya hilang setelah naskah lanjut ke copyediting).
  # `reviewer_files` selalu kosong: reviewer belum bisa mengunggah lampiran.
  defp completed_reviews(entries) do
    ids =
      for %{submission: s} <- entries,
          s.stage_id == 3 and s.status == SubmissionStatus.queued(),
          do: s.submission_id

    rows =
      if ids == [] do
        []
      else
        Repo.all(
          from r in ReviewAssignment,
            where:
              r.submission_id in ^ids and r.cancelled == 0 and r.declined == 0 and
                not is_nil(r.date_completed),
            order_by: [asc: r.date_completed, asc: r.review_id]
        )
      end

    names =
      SimpleJournalSystem.Submissions.Workflow.display_names(Enum.map(rows, & &1.reviewer_id))

    comments = review_comments(Enum.map(rows, & &1.review_id))

    latest =
      rows
      |> Enum.group_by(& &1.submission_id, &(&1.round || 1))
      |> Map.new(fn {k, v} -> {k, Enum.max(v)} end)

    rows
    |> Enum.filter(&((&1.round || 1) == latest[&1.submission_id]))
    |> Enum.group_by(& &1.submission_id, fn a ->
      %{
        assignment_id: a.review_id,
        reviewer: Map.get(names, a.reviewer_id, "User #{a.reviewer_id}"),
        completed_on: NaiveDateTime.to_date(a.date_completed),
        completed_at: Calendar.strftime(a.date_completed, "%Y-%m-%d %H:%M"),
        recommendation:
          a.recommendation && SimpleJournalSystem.Ojs.ReviewRecommendation.name(a.recommendation),
        comments_author: Map.get(comments, {a.review_id, 1}),
        comments_editor: Map.get(comments, {a.review_id, 0}),
        reviewer_files: []
      }
    end)
  end

  defp review_comments([]), do: %{}

  defp review_comments(review_ids) do
    from(c in SimpleJournalSystem.Submissions.SubmissionComment,
      where: c.assoc_id in ^review_ids and c.comment_type == 2,
      select: {c.assoc_id, c.viewable, c.comments}
    )
    |> Repo.all()
    |> Map.new(fn {id, viewable, text} -> {{id, viewable}, text} end)
  end

  # Ringkasan review per naskah untuk putaran terakhir. Penugasan yang dibatalkan
  # atau ditolak reviewer tidak dihitung. Terlambat (seperti OJS): belum dikonfirmasi
  # dan batas jawab lewat, atau sudah dikonfirmasi tetapi batas review lewat.
  defp review_stats([]), do: %{}

  defp review_stats(ids) do
    now = NaiveDateTime.utc_now()

    Repo.all(
      from r in ReviewAssignment,
        where: r.submission_id in ^ids and r.cancelled == 0 and r.declined == 0
    )
    |> Enum.group_by(& &1.submission_id)
    |> Map.new(fn {submission_id, assignments} ->
      round = assignments |> Enum.map(&(&1.round || 1)) |> Enum.max()
      current = Enum.filter(assignments, &((&1.round || 1) == round))

      {submission_id,
       %{
         assigned: length(current),
         submitted: Enum.count(current, &(not is_nil(&1.date_completed))),
         overdue: Enum.count(current, &overdue?(&1, now))
       }}
    end)
  end

  defp overdue?(%{date_completed: done}, _now) when not is_nil(done), do: false

  defp overdue?(%{date_confirmed: nil, date_response_due: due}, now),
    do: past?(due, now)

  defp overdue?(%{date_due: due}, now), do: past?(due, now)

  defp past?(nil, _now), do: false
  defp past?(due, now), do: NaiveDateTime.compare(due, now) == :lt

  defp assigned_to(user_id) do
    from sa in StageAssignment,
      join: ug in UserGroup,
      on: ug.user_group_id == sa.user_group_id,
      where:
        sa.user_id == ^user_id and
          ug.role_id in ^[Roles.manager(), Roles.sub_editor(), Roles.assistant()],
      select: sa.submission_id
  end

  defp assigned_ids(_user_id, []), do: []

  defp assigned_ids(user_id, ids) do
    Repo.all(
      from sa in StageAssignment,
        join: ug in UserGroup,
        on: ug.user_group_id == sa.user_group_id,
        where:
          sa.user_id == ^user_id and sa.submission_id in ^ids and
            ug.role_id in ^[Roles.manager(), Roles.sub_editor(), Roles.assistant()],
        select: sa.submission_id,
        distinct: true
    )
  end

  # Naskah yang sudah punya Manager atau Sub-editor.
  defp editor_assigned_ids([]), do: []

  defp editor_assigned_ids(ids) do
    Repo.all(
      from sa in StageAssignment,
        join: ug in UserGroup,
        on: ug.user_group_id == sa.user_group_id,
        where: sa.submission_id in ^ids and ug.role_id in ^[Roles.manager(), Roles.sub_editor()],
        select: sa.submission_id,
        distinct: true
    )
  end

  # --- pengelompokan view --------------------------------------------------

  defp in_view?(%{submission: s} = entry, view_id) do
    queued? = s.status == SubmissionStatus.queued()

    case view_id do
      "assigned-to-me" -> queued? and entry.mine?
      "active" -> queued?
      "needs-editor" -> queued? and not entry.has_editor?
      "initial-review" -> queued? and s.stage_id == 1
      "external-review" -> queued? and s.stage_id == 3
      "reviews-submitted" -> queued? and s.stage_id == 3 and entry.reviews.submitted > 0
      "reviews-overdue" -> queued? and s.stage_id == 3 and entry.reviews.overdue > 0
      "copyediting" -> queued? and s.stage_id == 4
      "production" -> queued? and s.stage_id == 5
      "scheduled" -> s.status == SubmissionStatus.scheduled()
      "published" -> s.status == SubmissionStatus.published()
      "declined" -> s.status == SubmissionStatus.declined()
      _ -> false
    end
  end
end
