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
  alias SimpleJournalSystem.Submissions.FileStorage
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
    articles = articles_by_issue(ids)
    descriptions = descriptions(ids)
    covers = covers(ids)

    Enum.map(
      issues,
      &%{
        issue: &1,
        title: Map.get(titles, &1.issue_id),
        articles: Map.get(counts, &1.issue_id, 0),
        article_list: Map.get(articles, &1.issue_id, []),
        description: Map.get(descriptions, &1.issue_id),
        cover: Map.get(covers, &1.issue_id),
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
  Membuat issue. `attrs` memakai kunci string: "volume", "number", "year", "title",
  "date_published" (YYYY-MM-DD), "url_path", "description", dan kotak tampil
  "show_volume"/"show_number"/"show_year"/"show_title" (dipakai bila `"advanced"` = "1").
  Minimal salah satu dari volume, number, year, atau title wajib diisi.
  """
  def create(%Journal{} = journal, attrs) do
    with {:ok, data} <- normalize(attrs, journal.journal_id, nil) do
      Repo.transaction(fn ->
        issue =
          Repo.insert!(
            Issue.changeset(
              %Issue{},
              Map.merge(data.columns, %{
                journal_id: journal.journal_id,
                published: 0,
                access_status: 1,
                last_modified: now()
              })
            )
          )

        save_settings(journal, issue, data)
        issue
      end)
    end
  end

  @doc """
  Mengubah issue (isian sama dengan `create/2`).
  """
  def update(%Journal{} = journal, %Issue{} = issue, attrs) do
    with {:ok, data} <- normalize(attrs, journal.journal_id, issue.issue_id) do
      Repo.transaction(fn ->
        updated =
          issue
          |> Ecto.Changeset.change(Map.put(data.columns, :last_modified, now()))
          |> Repo.update!()

        Repo.delete_all(
          from s in "issue_settings",
            where: s.issue_id == ^issue.issue_id and s.setting_name in ["title", "description"]
        )

        save_settings(journal, issue, data)
        updated
      end)
    end
  end

  defp save_settings(journal, issue, data) do
    rows =
      for {name, value} <- [{"title", data.title}, {"description", data.description}],
          value != nil do
        %{
          issue_id: issue.issue_id,
          locale: journal.primary_locale || "",
          setting_name: name,
          setting_value: value
        }
      end

    if rows != [], do: Repo.insert_all("issue_settings", rows)
  end

  # Memeriksa dan merapikan isian form issue.
  defp normalize(attrs, journal_id, issue_id) do
    volume = parse_int(attrs["volume"])
    year = parse_int(attrs["year"])
    number = blank_to_nil(attrs["number"])
    title = blank_to_nil(attrs["title"])
    url_path = blank_to_nil(attrs["url_path"])
    date = parse_date(attrs["date_published"])

    cond do
      Enum.all?([volume, year, number, title], &is_nil/1) and attrs["volume"] in [nil, ""] and
          attrs["year"] in [nil, ""] ->
        {:error, :empty}

      attrs["volume"] not in [nil, ""] and is_nil(volume) ->
        {:error, :invalid_volume}

      attrs["year"] not in [nil, ""] and is_nil(year) ->
        {:error, :invalid_year}

      attrs["date_published"] not in [nil, ""] and is_nil(date) ->
        {:error, :invalid_date}

      url_path && not Regex.match?(~r/^[A-Za-z0-9_-]+$/, url_path) ->
        {:error, :invalid_url_path}

      url_path && url_path_taken?(journal_id, url_path, issue_id) ->
        {:error, :url_path_taken}

      true ->
        {show_volume, show_number, show_year, show_title} =
          if attrs["advanced"] == "1" do
            {checked(attrs["show_volume"]), checked(attrs["show_number"]),
             checked(attrs["show_year"]), checked(attrs["show_title"])}
          else
            {flag(volume), flag(number), flag(year), flag(title)}
          end

        {:ok,
         %{
           title: title,
           description: attrs["description"] |> sanitize_html() |> blank_to_nil(),
           columns: %{
             volume: volume,
             number: number,
             year: year,
             url_path: url_path,
             date_published: date,
             show_volume: show_volume,
             show_number: show_number,
             show_year: show_year,
             show_title: show_title
           }
         }}
    end
  end

  defp url_path_taken?(journal_id, url_path, issue_id) do
    Repo.exists?(
      from i in Issue,
        where:
          i.journal_id == ^journal_id and i.url_path == ^url_path and
            i.issue_id != ^(issue_id || -1)
    )
  end

  defp parse_date(value) when value in [nil, ""], do: nil

  defp parse_date(value) do
    case Date.from_iso8601(to_string(value)) do
      {:ok, date} -> NaiveDateTime.new!(date, ~T[00:00:00])
      _ -> nil
    end
  end

  defp checked(value), do: if(value in ["true", "on", "1"], do: 1, else: 0)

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
          |> Ecto.Changeset.change(
            published: 1,
            date_published: fresh.date_published || now(),
            last_modified: now()
          )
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
          |> Ecto.Changeset.change(published: 0, last_modified: now())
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

        cover = cover_path(fresh.issue_id)
        Repo.delete_all(from s in "issue_settings", where: s.issue_id == ^fresh.issue_id)
        Repo.delete!(fresh)
        if cover, do: FileStorage.delete(cover)
        fresh
      end
    end)
  end

  @doc "Artikel per issue: `%{issue_id => [%{submission_id, title}]}` (untuk daftar isi)."
  def articles_by_issue([]), do: %{}

  def articles_by_issue(issue_ids) do
    pubs =
      Repo.all(
        from p in Publication,
          where: p.issue_id in ^issue_ids,
          order_by: [asc: p.seq, asc: p.publication_id],
          select: {p.issue_id, p.publication_id, p.submission_id}
      )

    titles =
      from(s in "publication_settings",
        where: s.publication_id in ^Enum.map(pubs, &elem(&1, 1)) and s.setting_name == "title",
        order_by: [asc: s.publication_setting_id],
        select: {s.publication_id, s.setting_value}
      )
      |> Repo.all()
      |> Enum.reject(fn {_id, v} -> v in [nil, ""] end)
      |> Enum.reduce(%{}, fn {id, v}, acc -> Map.put_new(acc, id, v) end)

    Enum.group_by(
      pubs,
      &elem(&1, 0),
      &%{submission_id: elem(&1, 2), title: Map.get(titles, elem(&1, 1), "Untitled")}
    )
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

  @doc """
  Menyimpan gambar sampul issue (pengaturan `coverImage`); sampul lama dihapus dari disk.
  `{:ok, path_relatif}` atau `{:error, :cover_type | :cover_size}`.
  """
  def attach_cover(%Issue{} = issue, temp_path, original_name) do
    with {:ok, path} <- FileStorage.store_cover(temp_path, issue.issue_id, original_name) do
      old = cover_path(issue.issue_id)

      Repo.delete_all(
        from s in "issue_settings",
          where: s.issue_id == ^issue.issue_id and s.setting_name == "coverImage"
      )

      Repo.insert_all("issue_settings", [
        %{issue_id: issue.issue_id, locale: "", setting_name: "coverImage", setting_value: path}
      ])

      if old, do: FileStorage.delete(old)
      {:ok, path}
    end
  end

  @doc "Path relatif sampul issue di folder unggahan, atau `nil`."
  def cover_path(issue_id) do
    Repo.one(
      from s in "issue_settings",
        where: s.issue_id == ^issue_id and s.setting_name == "coverImage",
        select: s.setting_value,
        limit: 1
    )
  end

  # Deskripsi dari editor teks: hanya tag sederhana yang dipertahankan; tag lain
  # dibuang dan teksnya di-escape.
  @safe_tags ~w(b i u strong em ul ol li br p div)

  @doc false
  def sanitize_html(nil), do: nil

  def sanitize_html(html) when is_binary(html) do
    ~r/<[^>]*>/
    |> Regex.split(html, include_captures: true)
    |> Enum.map_join(fn
      "<" <> _ = tag -> safe_tag(tag)
      text -> text |> unescape() |> escape()
    end)
    |> blank_html_to_empty()
  end

  # Isi yang hanya berupa tag kosong (mis. `<br>` dari editor) dianggap kosong.
  defp blank_html_to_empty(html) do
    if String.trim(Regex.replace(~r/<[^>]*>/, html, "")) == "", do: "", else: html
  end

  defp safe_tag(tag) do
    case Regex.run(~r{^<(/?)\s*([a-zA-Z0-9]+)([^>]*)>$}, tag) do
      [_, slash, name, rest] ->
        name = String.downcase(name)

        cond do
          name in @safe_tags -> "<#{slash}#{name}>"
          name == "a" and slash == "/" -> "</a>"
          name == "a" -> safe_link(rest)
          true -> ""
        end

      _ ->
        ""
    end
  end

  defp safe_link(rest) do
    case Regex.run(~r/href\s*=\s*"(https?:\/\/[^"\s<>]+)"/i, rest) do
      [_, url] -> ~s(<a href="#{escape(unescape(url))}" rel="nofollow noopener">)
      _ -> ""
    end
  end

  defp unescape(text) do
    text
    |> String.replace("&nbsp;", " ")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&amp;", "&")
  end

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end

  defp covers([]), do: %{}

  defp covers(issue_ids) do
    from(s in "issue_settings",
      where: s.issue_id in ^issue_ids and s.setting_name == "coverImage",
      select: {s.issue_id, s.setting_value}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp descriptions([]), do: %{}

  defp descriptions(issue_ids) do
    from(s in "issue_settings",
      where: s.issue_id in ^issue_ids and s.setting_name == "description",
      select: {s.issue_id, s.setting_value}
    )
    |> Repo.all()
    |> Map.new()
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
