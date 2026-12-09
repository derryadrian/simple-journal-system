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
  alias SimpleJournalSystem.Submissions.AuthorDashboard
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  @views [
    %{id: "assigned-to-me", label: "Assigned to me"},
    %{id: "active", label: "Active submissions"},
    %{id: "needs-editor", label: "Needs editor"},
    %{id: "initial-review", label: "All in submission stage"},
    %{id: "external-review", label: "All in peer review"},
    %{id: "copyediting", label: "All in copyediting stage"},
    %{id: "production", label: "All in production stage"},
    %{id: "scheduled", label: "Scheduled for publication"},
    %{id: "published", label: "Published"},
    %{id: "declined", label: "Declined"}
  ]

  @default_view "assigned-to-me"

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
  dan `:needs_editor?`.
  """
  def list(user_id, context_id, roles, view_id) do
    entries =
      user_id
      |> load_entries(context_id, roles)
      |> Enum.filter(&in_view?(&1, view_id))

    entries
    |> Enum.map(& &1.submission)
    |> AuthorDashboard.build_rows()
    |> Enum.zip_with(entries, fn row, entry ->
      Map.put(row, :needs_editor?, not entry.has_editor?)
    end)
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

    Enum.map(submissions, fn submission ->
      %{
        submission: submission,
        mine?: MapSet.member?(mine, submission.submission_id),
        has_editor?: MapSet.member?(with_editor, submission.submission_id)
      }
    end)
  end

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
      "copyediting" -> queued? and s.stage_id == 4
      "production" -> queued? and s.stage_id == 5
      "scheduled" -> s.status == SubmissionStatus.scheduled()
      "published" -> s.status == SubmissionStatus.published()
      "declined" -> s.status == SubmissionStatus.declined()
      _ -> false
    end
  end
end
