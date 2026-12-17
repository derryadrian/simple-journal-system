defmodule SimpleJournalSystem.Public do
  @moduledoc """
  Data untuk halaman publik pembaca (tanpa login): archive, issue, artikel, dan
  unduhan galley. Hanya artikel berstatus Published (3) pada issue yang sudah
  terbit yang tampil, seperti OJS.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Issues
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.Contributors
  alias SimpleJournalSystem.Submissions.Publication
  alias SimpleJournalSystem.Submissions.Submission

  @published 3

  @doc "Issue terbit, terbaru di atas: `[%{issue, label}]`."
  def archive(journal_id) do
    journal_id
    |> Issues.list()
    |> Enum.filter(&(&1.issue.published == 1))
    |> Enum.sort_by(&{&1.issue.date_published, &1.issue.issue_id}, :desc)
  end

  @doc "Issue terbit terbaru beserta artikelnya, atau `nil`."
  def current_issue(journal_id) do
    case Issues.current(journal_id) do
      nil -> nil
      issue -> issue_page(issue)
    end
  end

  @doc "Satu issue terbit beserta artikelnya, atau `nil` bila tidak ada / belum terbit."
  def issue(journal_id, issue_id) when is_integer(issue_id) do
    case Issues.get(journal_id, issue_id) do
      %{published: 1} = issue -> issue_page(issue)
      _ -> nil
    end
  end

  def issue(_journal_id, _issue_id), do: nil

  defp issue_page(issue) do
    title = Map.get(Issues.titles([issue.issue_id]), issue.issue_id)
    %{issue: issue, label: Issues.label(issue, title), articles: articles(issue.issue_id)}
  end

  defp articles(issue_id) do
    Repo.all(
      from p in Publication,
        join: s in Submission,
        on: s.submission_id == p.submission_id and s.current_publication_id == p.publication_id,
        where: p.issue_id == ^issue_id and p.status == @published and s.status == @published,
        order_by: [asc: p.seq, asc: p.publication_id],
        select: {s, p}
    )
    |> Enum.map(fn {s, p} -> summary(s, p) end)
  end

  @doc """
  Mencari artikel terbit (issue sudah terbit) berdasarkan judul, abstrak, kata
  kunci, atau nama penulis. Huruf besar/kecil tidak dibedakan. Kosong -> `[]`.
  """
  def search(journal_id, query) when is_binary(query) do
    term = query |> String.trim() |> String.slice(0, 100)

    if term == "" do
      []
    else
      pattern = "%" <> escape_like(term) <> "%"

      in_settings =
        from ps in "publication_settings",
          where:
            ps.setting_name in ["title", "abstract", "keywords"] and
              ilike(ps.setting_value, ^pattern),
          select: ps.publication_id

      in_authors =
        from a in "authors",
          join: st in "author_settings",
          on: st.author_id == a.author_id,
          where:
            st.setting_name in ["givenName", "familyName", "preferredPublicName"] and
              ilike(st.setting_value, ^pattern),
          select: a.publication_id

      Repo.all(
        from p in Publication,
          join: s in Submission,
          on: s.submission_id == p.submission_id and s.current_publication_id == p.publication_id,
          where:
            s.context_id == ^journal_id and p.status == @published and s.status == @published and
              (p.publication_id in subquery(in_settings) or
                 p.publication_id in subquery(in_authors)),
          order_by: [desc: p.date_published, desc: p.publication_id],
          limit: 50,
          select: {s, p}
      )
      |> Enum.flat_map(fn {s, p} ->
        with %{} = issue <- p.issue_id && Issues.get(journal_id, p.issue_id),
             1 <- issue.published do
          title = Map.get(Issues.titles([issue.issue_id]), issue.issue_id)
          [s |> summary(p) |> Map.put(:issue_label, Issues.label(issue, title))]
        else
          _ -> []
        end
      end)
    end
  end

  def search(_journal_id, _query), do: []

  # `%`, `_` dan `\` yang diketik pengguna dianggap huruf biasa.
  defp escape_like(term), do: String.replace(term, ~r/([\\%_])/, "\\\\\\1")

  @doc "Artikel terbit milik jurnal ini, atau `nil`."
  def article(journal_id, submission_id) when is_integer(submission_id) do
    row =
      Repo.one(
        from p in Publication,
          join: s in Submission,
          on: s.submission_id == p.submission_id and s.current_publication_id == p.publication_id,
          where:
            s.submission_id == ^submission_id and s.context_id == ^journal_id and
              p.status == @published and s.status == @published,
          select: {s, p}
      )

    with {s, p} <- row,
         %{} = issue <- p.issue_id && Issues.get(journal_id, p.issue_id),
         1 <- issue.published do
      title = Map.get(Issues.titles([issue.issue_id]), issue.issue_id)

      s
      |> summary(p)
      |> Map.merge(%{
        abstract: setting(p.publication_id, "abstract", s.locale),
        issue: issue,
        issue_label: Issues.label(issue, title)
      })
    else
      _ -> nil
    end
  end

  def article(_journal_id, _submission_id), do: nil

  @doc "File galley yang disetujui dari artikel terbit: `{:ok, %{path, name}}` atau `:error`."
  def galley_file(journal_id, submission_id, galley_id)
      when is_integer(submission_id) and is_integer(galley_id) do
    with %{} <- article(journal_id, submission_id),
         %{path: path, name: name} <- galley_row(submission_id, galley_id) do
      {:ok, %{path: path, name: name}}
    else
      _ -> :error
    end
  end

  def galley_file(_journal_id, _submission_id, _galley_id), do: :error

  defp galley_row(submission_id, galley_id) do
    row =
      Repo.one(
        from g in "publication_galleys",
          join: p in Publication,
          on: p.publication_id == g.publication_id,
          join: sf in "submission_files",
          on: sf.submission_file_id == g.submission_file_id,
          join: f in "files",
          on: f.file_id == sf.file_id,
          where:
            g.galley_id == ^galley_id and g.is_approved == 1 and
              p.submission_id == ^submission_id,
          select: %{path: f.path, file_id: sf.submission_file_id, label: g.label}
      )

    case row do
      nil ->
        nil

      %{path: path, file_id: file_id, label: label} ->
        name =
          Repo.one(
            from s in "submission_file_settings",
              where: s.submission_file_id == ^file_id and s.setting_name == "name",
              limit: 1,
              select: s.setting_value
          ) || label

        name = if Path.extname(name) == "", do: name <> Path.extname(path), else: name
        %{path: path, name: name}
    end
  end

  defp summary(%Submission{} = s, %Publication{} = p) do
    %{
      submission_id: s.submission_id,
      title: setting(p.publication_id, "title", s.locale) || "Untitled",
      abstract: setting(p.publication_id, "abstract", s.locale),
      authors: authors(s),
      galleys: galleys(p.publication_id),
      date_published: p.date_published
    }
  end

  defp authors(%Submission{} = s) do
    s
    |> Contributors.list()
    |> Enum.map(fn a ->
      # Nilai kosong dari Contributors.list/1 berupa "" (bukan nil), jadi `||` tidak cukup.
      case String.trim(a.preferred_public_name || "") do
        "" -> [a.given_name, a.family_name] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" ")
        preferred -> preferred
      end
    end)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(", ")
  end

  defp galleys(publication_id) do
    Repo.all(
      from g in "publication_galleys",
        where: g.publication_id == ^publication_id and g.is_approved == 1,
        order_by: [asc: g.seq, asc: g.galley_id],
        select: %{galley_id: g.galley_id, label: g.label}
    )
  end

  # Nilai setting publikasi: pilih locale naskah, kalau kosong ambil yang ada.
  defp setting(publication_id, name, locale) do
    rows =
      Repo.all(
        from s in "publication_settings",
          where: s.publication_id == ^publication_id and s.setting_name == ^name,
          select: {s.locale, s.setting_value}
      )
      |> Enum.reject(fn {_l, v} -> v in [nil, ""] end)

    case Enum.find(rows, fn {l, _} -> l == locale end) || List.first(rows) do
      {_l, value} -> value
      nil -> nil
    end
  end
end
