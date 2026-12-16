defmodule SimpleJournalSystem.Issues do
  @moduledoc """
  Terbitan (issue) jurnal, mengikuti OJS 3.5 (`issues` dan `issue_settings`).

    * Issue baru belum terbit (`published` 0). Artikel yang dijadwalkan ke issue
      seperti itu berstatus Scheduled.
    * `publish/1` menerbitkan issue: `published` 1, `date_published` diisi, dan
      semua artikel yang dijadwalkan di dalamnya ikut terbit.
    * Issue terkini = issue terbit terbaru.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Issues.Issue
  alias SimpleJournalSystem.Journals.Journal
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.Publication
  alias SimpleJournalSystem.Submissions.Publishing
  alias SimpleJournalSystem.Submissions.Submission

  @doc "Semua issue jurnal ini: belum terbit dulu, lalu yang terbit (terbaru di atas)."
  def list(journal_id) do
    issues =
      Repo.all(
        from i in Issue,
          where: i.journal_id == ^journal_id,
          order_by: [asc: i.published, desc: i.year, desc: i.volume, desc: i.issue_id]
      )

    ids = Enum.map(issues, & &1.issue_id)
    titles = titles(ids)
    counts = article_counts(ids)

    Enum.map(
      issues,
      &%{
        issue: &1,
        title: Map.get(titles, &1.issue_id),
        articles: Map.get(counts, &1.issue_id, 0),
        label: label(&1, Map.get(titles, &1.issue_id))
      }
    )
  end

  @doc "Issue ini jika milik jurnal ini, kalau tidak `nil`."
  def get(journal_id, issue_id) when is_integer(issue_id) do
    Repo.one(from i in Issue, where: i.issue_id == ^issue_id and i.journal_id == ^journal_id)
  end

  def get(_journal_id, _issue_id), do: nil

  @doc "Issue terbit terbaru, atau `nil`."
  def current(journal_id) do
    Repo.one(
      from i in Issue,
        where: i.journal_id == ^journal_id and i.published == 1,
        order_by: [desc: i.date_published, desc: i.issue_id],
        limit: 1
    )
  end

  @doc """
  Membuat issue. `attrs` memakai kunci string: "volume", "number", "year", "title".
  Minimal salah satu dari volume, number, year, atau title wajib diisi.
  """
  def create(%Journal{} = journal, attrs) do
    volume = parse_int(attrs["volume"])
    year = parse_int(attrs["year"])
    number = blank_to_nil(attrs["number"])
    title = blank_to_nil(attrs["title"])

    cond do
      Enum.all?([volume, year, number, title], &is_nil/1) and attrs["volume"] in [nil, ""] and
          attrs["year"] in [nil, ""] ->
        {:error, :empty}

      attrs["volume"] not in [nil, ""] and is_nil(volume) ->
        {:error, :invalid_volume}

      attrs["year"] not in [nil, ""] and is_nil(year) ->
        {:error, :invalid_year}

      true ->
        Repo.transaction(fn ->
          issue =
            Repo.insert!(
              Issue.changeset(%Issue{}, %{
                journal_id: journal.journal_id,
                volume: volume,
                number: number,
                year: year,
                published: 0,
                access_status: 1,
                show_volume: flag(volume),
                show_number: flag(number),
                show_year: flag(year),
                show_title: flag(title),
                last_modified: now()
              })
            )

          if title do
            Repo.insert_all("issue_settings", [
              %{
                issue_id: issue.issue_id,
                locale: journal.primary_locale || "",
                setting_name: "title",
                setting_value: title
              }
            ])
          end

          issue
        end)
    end
  end

  @doc """
  Menerbitkan issue. Artikel yang dijadwalkan (status 5) di issue ini ikut terbit.
  `{:ok, issue}` atau `{:error, :already_published}`.
  """
  def publish(%Issue{} = issue) do
    Repo.transaction(fn ->
      fresh = Repo.get!(Issue, issue.issue_id)

      if fresh.published == 1 do
        Repo.rollback(:already_published)
      else
        published =
          fresh
          |> Ecto.Changeset.change(published: 1, date_published: now(), last_modified: now())
          |> Repo.update!()

        scheduled =
          Repo.all(
            from p in Publication,
              where: p.issue_id == ^published.issue_id and p.status == 5
          )

        Enum.each(scheduled, &Publishing.publish_scheduled(&1))
        published
      end
    end)
  end

  @doc """
  Mengubah volume, nomor, tahun, dan judul issue. Aturan isi sama dengan `create/2`.
  """
  def update(%Journal{} = journal, %Issue{} = issue, attrs) do
    volume = parse_int(attrs["volume"])
    year = parse_int(attrs["year"])
    number = blank_to_nil(attrs["number"])
    title = blank_to_nil(attrs["title"])

    cond do
      Enum.all?([volume, year, number, title], &is_nil/1) and attrs["volume"] in [nil, ""] and
          attrs["year"] in [nil, ""] ->
        {:error, :empty}

      attrs["volume"] not in [nil, ""] and is_nil(volume) ->
        {:error, :invalid_volume}

      attrs["year"] not in [nil, ""] and is_nil(year) ->
        {:error, :invalid_year}

      true ->
        Repo.transaction(fn ->
          updated =
            issue
            |> Ecto.Changeset.change(
              volume: volume,
              number: number,
              year: year,
              show_volume: flag(volume),
              show_number: flag(number),
              show_year: flag(year),
              show_title: flag(title),
              last_modified: now()
            )
            |> Repo.update!()

          Repo.delete_all(
            from s in "issue_settings",
              where: s.issue_id == ^issue.issue_id and s.setting_name == "title"
          )

          if title do
            Repo.insert_all("issue_settings", [
              %{
                issue_id: issue.issue_id,
                locale: journal.primary_locale || "",
                setting_name: "title",
                setting_value: title
              }
            ])
          end

          updated
        end)
    end
  end

  @doc """
  Membatalkan terbit issue. Artikel yang sudah terbit di issue ini kembali
  berstatus Scheduled. `{:ok, issue}` atau `{:error, :not_published}`.
  """
  def unpublish(%Issue{} = issue) do
    Repo.transaction(fn ->
      fresh = Repo.get!(Issue, issue.issue_id)

      if fresh.published == 0 do
        Repo.rollback(:not_published)
      else
        unpublished =
          fresh
          |> Ecto.Changeset.change(published: 0, date_published: nil, last_modified: now())
          |> Repo.update!()

        set_status(unpublished.issue_id, 3, 5)
        unpublished
      end
    end)
  end

  @doc """
  Menghapus issue yang belum terbit. Artikel yang dijadwalkan di dalamnya kembali
  ke production (status queued, tanpa issue). Issue yang sudah terbit harus
  dibatalkan terbitnya dulu: `{:error, :published}`.
  """
  def delete(%Issue{} = issue) do
    Repo.transaction(fn ->
      fresh = Repo.get!(Issue, issue.issue_id)

      if fresh.published == 1 do
        Repo.rollback(:published)
      else
        set_status(fresh.issue_id, 5, 1)

        Repo.update_all(from(p in Publication, where: p.issue_id == ^fresh.issue_id),
          set: [issue_id: nil]
        )

        Repo.delete_all(from s in "issue_settings", where: s.issue_id == ^fresh.issue_id)
        Repo.delete!(fresh)
      end
    end)
  end

  @doc "Jumlah artikel per issue: `%{issue_id => jumlah}`."
  def article_counts([]), do: %{}

  def article_counts(issue_ids) do
    from(p in Publication,
      where: p.issue_id in ^issue_ids,
      group_by: p.issue_id,
      select: {p.issue_id, count(p.publication_id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  # Mengubah status publikasi issue ini dari `from` ke `to`, beserta statusnya di naskah.
  defp set_status(issue_id, from, to) do
    submission_ids =
      Repo.all(
        from p in Publication,
          where: p.issue_id == ^issue_id and p.status == ^from,
          select: p.submission_id
      )

    Repo.update_all(
      from(p in Publication, where: p.issue_id == ^issue_id and p.status == ^from),
      set: [status: to, last_modified: now()]
    )

    Repo.update_all(
      from(s in Submission, where: s.submission_id in ^submission_ids),
      set: [status: to, last_modified: now()]
    )
  end

  @doc "Nama issue untuk ditampilkan, mis. `Vol. 1 No. 2 (2026): Judul`."
  def label(%Issue{} = issue, title) do
    parts =
      [
        issue.show_volume == 1 && issue.volume && "Vol. #{issue.volume}",
        issue.show_number == 1 && issue.number && "No. #{issue.number}",
        issue.show_year == 1 && issue.year && "(#{issue.year})"
      ]
      |> Enum.filter(& &1)
      |> Enum.join(" ")

    cond do
      parts != "" and issue.show_title == 1 and title -> "#{parts}: #{title}"
      parts != "" -> parts
      title -> title
      true -> "Issue #{issue.issue_id}"
    end
  end

  @doc "Judul issue (`issue_settings`, setting `title`) untuk beberapa issue: `%{issue_id => judul}`."
  def titles([]), do: %{}

  def titles(issue_ids) do
    from(s in "issue_settings",
      where: s.issue_id in ^issue_ids and s.setting_name == "title",
      select: {s.issue_id, s.setting_value}
    )
    |> Repo.all()
    |> Enum.reject(fn {_id, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp parse_int(value) do
    case Integer.parse(to_string(value || "")) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp blank_to_nil(value) do
    case String.trim(to_string(value || "")) do
      "" -> nil
      text -> text
    end
  end

  defp flag(nil), do: 0
  defp flag(_), do: 1

  defp now, do: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
end
