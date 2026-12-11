defmodule SimpleJournalSystem.Submissions.Discussions do
  @moduledoc """
  Diskusi (queries) pada naskah, seperti OJS: tabel `queries` (diskusi),
  `query_participants` (peserta), dan `notes` (pesan, assoc_type query).

  Aturan akses:
    * Diskusi dibuat oleh peserta workflow (editor atau author naskah) dengan
      peserta dari daftar `stage_assignments` naskah itu.
    * Diskusi hanya terlihat oleh peserta diskusinya; Admin/Manager (yang
      mengelola naskah) melihat semuanya.
    * Pesan hanya bisa dibalas oleh yang bisa melihat diskusinya, selama belum ditutup.
  Email notifikasi belum ada.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission
  alias SimpleJournalSystem.Submissions.Workflow

  @assoc_submission 1_048_585
  @assoc_query 1_048_586

  @doc """
  Diskusi yang boleh dilihat `user`, urut dari yang terbaru dibalas:
  `[%{query_id, title, closed?, stage_id, participants: [nama], notes: [...]}]`.
  `see_all?` true untuk Admin/Manager.
  """
  def list(%Submission{} = submission, user, see_all?) do
    queries =
      Repo.all(
        from q in "queries",
          where: q.assoc_type == @assoc_submission and q.assoc_id == ^submission.submission_id,
          order_by: [desc: q.date_modified, desc: q.query_id],
          select: %{
            query_id: q.query_id,
            stage_id: q.stage_id,
            closed?: q.closed == 1,
            date_modified: q.date_modified
          }
      )

    participants = participants_by_query(Enum.map(queries, & &1.query_id))

    queries
    |> Enum.filter(fn q ->
      see_all? or user.user_id in Map.get(participants, q.query_id, [])
    end)
    |> attach(participants)
  end

  defp attach([], _participants), do: []

  defp attach(queries, participants) do
    ids = Enum.map(queries, & &1.query_id)

    notes =
      Repo.all(
        from n in "notes",
          where: n.assoc_type == @assoc_query and n.assoc_id in ^ids,
          order_by: [asc: n.date_created, asc: n.note_id],
          select: %{
            note_id: n.note_id,
            query_id: n.assoc_id,
            user_id: n.user_id,
            title: n.title,
            contents: n.contents,
            date: n.date_created
          }
      )

    user_ids = Enum.map(notes, & &1.user_id) ++ List.flatten(Map.values(participants))
    names = Workflow.display_names(user_ids)
    name = fn id -> Map.get(names, id, "User #{id}") end

    by_query = Enum.group_by(notes, & &1.query_id)

    Enum.map(queries, fn q ->
      notes =
        Map.get(by_query, q.query_id, []) |> Enum.map(&Map.put(&1, :from, name.(&1.user_id)))

      title = notes |> List.first() |> then(&(&1 && &1.title)) || "Discussion"

      q
      |> Map.put(:title, title)
      |> Map.put(:participants, Map.get(participants, q.query_id, []) |> Enum.map(name))
      |> Map.put(:notes, notes)
    end)
  end

  defp participants_by_query([]), do: %{}

  defp participants_by_query(query_ids) do
    Repo.all(
      from p in "query_participants",
        where: p.query_id in ^query_ids,
        order_by: [asc: p.query_participant_id],
        select: {p.query_id, p.user_id}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  Peserta yang bisa diundang ke diskusi: pengguna yang menjadi peserta workflow
  naskah, selain `user` sendiri: `[%{user_id, name}]`.
  """
  def invitable(%Submission{} = submission, user) do
    ids =
      Repo.all(
        from sa in StageAssignment,
          where: sa.submission_id == ^submission.submission_id and sa.user_id != ^user.user_id,
          distinct: true,
          select: sa.user_id
      )

    names = Workflow.display_names(ids)
    Enum.map(ids, &%{user_id: &1, name: Map.get(names, &1, "User #{&1}")})
  end

  @doc """
  Membuat diskusi baru dengan pesan pertama. `attrs`: `"title"`, `"contents"`,
  `"participants"` (daftar user id). Pembuat otomatis menjadi peserta.
  """
  def create(%Submission{} = submission, user, attrs) do
    title = attrs |> Map.get("title", "") |> to_string() |> String.trim()
    contents = attrs |> Map.get("contents", "") |> to_string() |> String.trim()

    allowed = MapSet.new(invitable(submission, user), & &1.user_id)

    invited =
      attrs
      |> Map.get("participants", [])
      |> List.wrap()
      |> Enum.flat_map(fn id ->
        case Integer.parse(to_string(id)) do
          {n, ""} -> [n]
          _ -> []
        end
      end)
      |> Enum.filter(&MapSet.member?(allowed, &1))
      |> Enum.uniq()

    cond do
      title == "" -> {:error, :no_title}
      contents == "" -> {:error, :no_contents}
      invited == [] -> {:error, :no_participants}
      true -> insert(submission, user, title, contents, invited)
    end
  end

  defp insert(submission, user, title, contents, invited) do
    now = now()

    Repo.transaction(fn ->
      seq =
        Repo.one(
          from q in "queries",
            where: q.assoc_type == @assoc_submission and q.assoc_id == ^submission.submission_id,
            select: max(q.seq)
        ) || 0

      {_, [%{query_id: query_id}]} =
        Repo.insert_all(
          "queries",
          [
            %{
              assoc_type: @assoc_submission,
              assoc_id: submission.submission_id,
              stage_id: submission.stage_id,
              seq: seq + 1,
              date_posted: now,
              date_modified: now,
              closed: 0
            }
          ],
          returning: [:query_id]
        )

      Repo.insert_all(
        "query_participants",
        Enum.map([user.user_id | invited], &%{query_id: query_id, user_id: &1})
      )

      insert_note(query_id, user, title, contents, now)
      query_id
    end)
  end

  @doc """
  Membalas diskusi. Hanya jika `user` bisa melihatnya dan diskusi belum ditutup.
  """
  def reply(%Submission{} = submission, query_id, user, see_all?, contents) do
    contents = contents |> to_string() |> String.trim()

    with true <- contents != "" or {:error, :no_contents},
         %{closed?: false, title: title} <- find(submission, query_id, user, see_all?) do
      now = now()

      Repo.transaction(fn ->
        insert_note(query_id, user, "Re: " <> title, contents, now)

        Repo.update_all(from(q in "queries", where: q.query_id == ^query_id),
          set: [date_modified: now]
        )

        :ok
      end)
    else
      {:error, reason} -> {:error, reason}
      %{closed?: true} -> {:error, :closed}
      _ -> {:error, :not_found}
    end
  end

  defp find(submission, query_id, user, see_all?) do
    submission |> list(user, see_all?) |> Enum.find(&(&1.query_id == query_id))
  end

  defp insert_note(query_id, user, title, contents, now) do
    Repo.insert_all("notes", [
      %{
        assoc_type: @assoc_query,
        assoc_id: query_id,
        user_id: user.user_id,
        date_created: now,
        date_modified: now,
        title: title,
        contents: contents
      }
    ])
  end

  defp now, do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
end
