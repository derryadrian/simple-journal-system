defmodule SimpleJournalSystem.Submissions.AuthorDashboard do
  @moduledoc """
  Data untuk halaman "My Submissions" milik author, mengikuti dashboard OJS 3.5.

  Yang tampil adalah naskah yang punya `stage_assignment` untuk user tersebut
  lewat grup ber-role Author. Naskah dikelompokkan ke dalam beberapa "view"
  (Active, Revisions Requested, dan seterusnya) seperti `mapDashboardViews` di OJS.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Ojs.ReviewRoundStatus
  alias SimpleJournalSystem.Ojs.SubmissionStatus
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Reviews.ReviewRound
  alias SimpleJournalSystem.Submissions.PublicationSetting
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  @views [
    %{id: "active", label: "Active Submissions"},
    %{id: "revisions-requested", label: "Revisions Requested"},
    %{id: "revisions-submitted", label: "Revisions Submitted"},
    %{id: "incomplete-submissions", label: "Incomplete Submissions"},
    %{id: "scheduled", label: "Scheduled for Publication"},
    %{id: "published", label: "Published"},
    %{id: "declined", label: "Declined"}
  ]

  @default_view "active"

  @doc "Daftar view dashboard author, berurutan seperti di sidebar."
  def views, do: @views

  @doc "ID view bawaan."
  def default_view, do: @default_view

  @doc "Mengembalikan ID view yang valid; yang tidak dikenal jadi view bawaan."
  def normalize_view(view_id) do
    if Enum.any?(@views, &(&1.id == view_id)), do: view_id, else: @default_view
  end

  @doc "Label view, misalnya \"Active Submissions\"."
  def view_label(view_id) do
    case Enum.find(@views, &(&1.id == view_id)) do
      nil -> ""
      view -> view.label
    end
  end

  @doc """
  Apakah user punya grup ber-role Author di jurnal ini.
  """
  def author?(user_id, context_id) do
    group_ids = author_group_ids(context_id)

    Repo.exists?(
      from uug in "user_user_groups",
        where: uug.user_id == ^user_id and uug.user_group_id in ^group_ids
    )
  end

  @doc """
  Menghitung jumlah naskah per view untuk satu user di satu jurnal.
  Hasilnya map `%{view_id => jumlah}`.
  """
  def counts(user_id, context_id) do
    entries = load_entries(user_id, context_id)

    Map.new(@views, fn view ->
      {view.id, Enum.count(entries, &in_view?(&1, view.id))}
    end)
  end

  @doc """
  Daftar naskah untuk satu view, yang terbaru lebih dulu.

  Tiap baris berupa map: `:submission_id`, `:title`, `:authors`, `:stage_id`,
  `:stage_name`, `:incomplete?`, dan `:status`.
  """
  def list(user_id, context_id, view_id) do
    user_id
    |> load_entries(context_id)
    |> Enum.filter(&in_view?(&1, view_id))
    |> add_titles_and_authors()
    |> Enum.map(&to_row/1)
  end

  @doc """
  Baris tabel dashboard untuk daftar naskah (dipakai juga dashboard editor):
  judul, nama penulis, dan nama tahap.
  """
  def build_rows(submissions) do
    submissions
    |> Enum.map(&%{submission: &1, round_status: nil})
    |> add_titles_and_authors()
    |> Enum.map(&to_row/1)
  end

  @doc "Nama tahap seperti yang tampil di OJS."
  def stage_label(1), do: "Submission"
  def stage_label(3), do: "Review"
  def stage_label(4), do: "Copyediting"
  def stage_label(5), do: "Production"
  def stage_label(_), do: "Unknown"

  # --- query ---------------------------------------------------------------

  # Semua grup ber-role Author di jurnal ini.
  defp author_group_ids(context_id) do
    Repo.all(
      from g in UserGroup,
        where: g.context_id == ^context_id and g.role_id == ^Roles.author(),
        select: g.user_group_id
    )
  end

  defp load_entries(user_id, context_id) do
    group_ids = author_group_ids(context_id)

    assigned =
      from sa in StageAssignment,
        where: sa.user_id == ^user_id and sa.user_group_id in ^group_ids,
        select: sa.submission_id

    submissions =
      Repo.all(
        from s in Submission,
          where: s.context_id == ^context_id and s.submission_id in subquery(assigned),
          order_by: [desc: s.submission_id]
      )

    round_status = latest_round_status(Enum.map(submissions, & &1.submission_id))

    Enum.map(submissions, fn submission ->
      %{submission: submission, round_status: Map.get(round_status, submission.submission_id)}
    end)
  end

  # Status review round terakhir tiap naskah: %{submission_id => status}.
  defp latest_round_status([]), do: %{}

  defp latest_round_status(submission_ids) do
    Repo.all(
      from rr in ReviewRound,
        where: rr.submission_id in ^submission_ids,
        order_by: [asc: rr.round],
        select: {rr.submission_id, rr.status}
    )
    |> Map.new()
  end

  # --- pengelompokan view ----------------------------------------------------

  defp incomplete?(%{submission_progress: progress}), do: progress not in [nil, ""]

  defp in_view?(%{submission: s, round_status: round_status}, view_id) do
    queued? = s.status == SubmissionStatus.queued()

    case view_id do
      "active" -> queued?
      "incomplete-submissions" -> incomplete?(s)
      "revisions-requested" -> queued? and round_status == ReviewRoundStatus.revisions_requested()
      "revisions-submitted" -> queued? and round_status == ReviewRoundStatus.revisions_submitted()
      "scheduled" -> s.status == SubmissionStatus.scheduled()
      "published" -> s.status == SubmissionStatus.published()
      "declined" -> s.status == SubmissionStatus.declined()
      _ -> false
    end
  end

  # --- judul dan nama penulis -------------------------------------------------

  defp add_titles_and_authors(entries) do
    publication_ids =
      entries
      |> Enum.map(& &1.submission.current_publication_id)
      |> Enum.reject(&is_nil/1)

    titles = load_titles(publication_ids)
    authors = load_author_names(publication_ids)

    Enum.map(entries, fn %{submission: s} = entry ->
      entry
      |> Map.put(:title, pick(Map.get(titles, s.current_publication_id, []), s.locale))
      |> Map.put(:authors, Map.get(authors, s.current_publication_id, []))
    end)
  end

  defp load_titles([]), do: %{}

  defp load_titles(publication_ids) do
    Repo.all(
      from ps in PublicationSetting,
        where: ps.publication_id in ^publication_ids and ps.setting_name == "title",
        select: {ps.publication_id, ps.locale, ps.setting_value}
    )
    |> Enum.group_by(&elem(&1, 0), fn {_id, locale, value} -> {locale, value} end)
  end

  defp load_author_names([]), do: %{}

  defp load_author_names(publication_ids) do
    authors =
      Repo.all(
        from a in "authors",
          where: a.publication_id in ^publication_ids,
          order_by: [asc: a.seq, asc: a.author_id],
          select: {a.author_id, a.publication_id}
      )

    author_ids = Enum.map(authors, &elem(&1, 0))

    settings =
      Repo.all(
        from s in "author_settings",
          where: s.author_id in ^author_ids and s.setting_name in ["givenName", "familyName"],
          select: {s.author_id, s.setting_name, s.locale, s.setting_value}
      )

    # Locale naskah tidak dipakai di sini: kita ambil nilai pertama yang ada.
    names =
      Enum.group_by(settings, &elem(&1, 0), fn {_id, name, locale, value} ->
        {name, locale, value}
      end)

    authors
    |> Enum.group_by(&elem(&1, 1), fn {author_id, _pub} ->
      full_name(Map.get(names, author_id, []))
    end)
    |> Map.new(fn {pub_id, list} -> {pub_id, Enum.reject(list, &(&1 == ""))} end)
  end

  defp full_name(settings) do
    given = settings |> Enum.filter(&(elem(&1, 0) == "givenName")) |> pick_value()
    family = settings |> Enum.filter(&(elem(&1, 0) == "familyName")) |> pick_value()

    [given, family] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" ")
  end

  defp pick_value([]), do: nil
  defp pick_value([{_name, _locale, value} | _]), do: value

  # Pilih nilai untuk locale naskah; kalau tidak ada, ambil yang pertama tidak kosong.
  defp pick([], _locale), do: nil

  defp pick(values, locale) do
    case List.keyfind(values, locale, 0) do
      {_locale, value} when value not in [nil, ""] ->
        value

      _ ->
        Enum.find_value(values, fn {_l, value} -> if value not in [nil, ""], do: value end)
    end
  end

  defp to_row(%{submission: s} = entry) do
    %{
      submission_id: s.submission_id,
      title: entry.title,
      authors: entry.authors,
      stage_id: s.stage_id,
      stage_name: stage_label(s.stage_id),
      incomplete?: incomplete?(s),
      status: s.status
    }
  end
end
