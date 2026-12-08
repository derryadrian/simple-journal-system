defmodule SimpleJournalSystem.Submissions.Contributors do
  @moduledoc """
  Kontributor (penulis) sebuah naskah pada langkah "Contributors" wizard.

  Disimpan seperti di OJS: baris `authors` untuk publikasi saat ini, nama dan
  data lain di `author_settings`, serta `publications.primary_contact_id` untuk
  kontak utama.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.Author
  alias SimpleJournalSystem.Submissions.Publication
  alias SimpleJournalSystem.Submissions.Submission

  # Disimpan per bahasa naskah.
  @localized_settings ~w(givenName familyName preferredPublicName biography)
  @email_format ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  @doc "Grup user ber-role Author di jurnal: `[%{id: 1, name: \"Author\"}]`."
  def author_groups(context_id, locale) do
    groups =
      Repo.all(
        from g in UserGroup,
          where: g.context_id == ^context_id and g.role_id == ^Roles.author(),
          order_by: [asc: g.user_group_id],
          select: g.user_group_id
      )

    names =
      from(s in "user_group_settings",
        where: s.user_group_id in ^groups and s.setting_name == "name",
        select: {s.user_group_id, s.locale, s.setting_value}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), fn {_id, l, v} -> {l, v} end)

    Enum.map(groups, fn id ->
      %{id: id, name: pick(Map.get(names, id, []), locale) || "Author"}
    end)
  end

  @doc "Daftar kontributor naskah, berurutan."
  def list(%Submission{current_publication_id: nil}), do: []

  def list(%Submission{} = submission) do
    authors =
      Repo.all(
        from a in Author,
          where: a.publication_id == ^submission.current_publication_id,
          order_by: [asc: a.seq, asc: a.author_id]
      )

    settings = load_settings(Enum.map(authors, & &1.author_id))
    primary_id = primary_contact_id(submission)
    groups = Map.new(author_groups(submission.context_id, submission.locale), &{&1.id, &1.name})

    Enum.map(authors, fn author ->
      value = fn name -> setting(settings, author.author_id, name, submission.locale) end

      %{
        author_id: author.author_id,
        email: author.email,
        user_group_id: author.user_group_id,
        group_name: Map.get(groups, author.user_group_id),
        include_in_browse: author.include_in_browse,
        primary?: author.author_id == primary_id,
        given_name: value.("givenName"),
        family_name: value.("familyName"),
        preferred_public_name: value.("preferredPublicName"),
        biography: value.("biography"),
        country: value.("country")
      }
    end)
  end

  @doc """
  Menyimpan kontributor baru (`author_id` nil) atau mengubah yang sudah ada.

  `params` berkunci string: `given_name`, `family_name`, `preferred_public_name`,
  `email`, `country`, `biography`, `user_group_id`, `primary`, `include_in_browse`.

  Mengembalikan `{:ok, author}`, `{:error, errors}` (map galat per kolom), atau
  `{:error, :not_found}`.
  """
  def save(%Submission{} = submission, author_id, params) do
    group_ids = Enum.map(author_groups(submission.context_id, submission.locale), & &1.id)

    case validate(params, group_ids) do
      %{} = errors when map_size(errors) > 0 ->
        {:error, errors}

      _ ->
        result = Repo.transaction(fn -> persist(submission, author_id, params) end)

        case result do
          {:ok, author} -> {:ok, author}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  @doc "Menghapus kontributor. Kontak utama tidak bisa dihapus selama masih ada kontributor lain."
  def delete(%Submission{} = submission, author_id) do
    case get_author(submission, author_id) do
      nil ->
        {:error, :not_found}

      author ->
        primary? = author.author_id == primary_contact_id(submission)
        others? = Enum.count(list(submission)) > 1

        if primary? and others? do
          {:error, :primary_contact}
        else
          {:ok, _} =
            Repo.transaction(fn ->
              Repo.delete_all(
                from s in "author_settings", where: s.author_id == ^author.author_id
              )

              Repo.delete!(author)
              if primary?, do: set_primary_contact(submission, nil)
            end)

          :ok
        end
    end
  end

  @doc "Menjadikan kontributor sebagai kontak utama."
  def make_primary(%Submission{} = submission, author_id) do
    case get_author(submission, author_id) do
      nil ->
        {:error, :not_found}

      author ->
        set_primary_contact(submission, author.author_id)
        :ok
    end
  end

  # --- validasi dan simpan -------------------------------------------------

  defp validate(params, group_ids) do
    %{}
    |> add_error(blank?(params["given_name"]), :given_name, "Given name is required.")
    |> add_error(blank?(params["email"]), :email, "Email is required.")
    |> add_error(
      not blank?(params["email"]) and
        not Regex.match?(@email_format, String.trim(params["email"])),
      :email,
      "Enter a valid email address."
    )
    |> add_error(
      parse_int(params["user_group_id"]) not in group_ids,
      :user_group_id,
      "Choose a role."
    )
  end

  defp add_error(errors, true, key, message), do: Map.put_new(errors, key, message)
  defp add_error(errors, false, _key, _message), do: errors

  defp persist(submission, author_id, params) do
    author =
      case author_id do
        nil -> insert_author(submission, params)
        id -> update_author(submission, id, params)
      end

    save_settings(author, submission.locale, params)

    primary_requested? = params["primary"] == "1"
    only_author? = Enum.count(list(submission)) == 1
    no_primary? = is_nil(primary_contact_id(submission))

    if primary_requested? or only_author? or no_primary? do
      set_primary_contact(submission, author.author_id)
    end

    author
  end

  defp insert_author(submission, params) do
    Repo.insert!(%Author{
      email: String.trim(params["email"]),
      include_in_browse: if(params["include_in_browse"] == "0", do: 0, else: 1),
      publication_id: submission.current_publication_id,
      seq: next_seq(submission.current_publication_id),
      user_group_id: parse_int(params["user_group_id"])
    })
  end

  defp update_author(submission, author_id, params) do
    case get_author(submission, author_id) do
      nil ->
        Repo.rollback(:not_found)

      author ->
        author
        |> Ecto.Changeset.change(
          email: String.trim(params["email"]),
          include_in_browse: if(params["include_in_browse"] == "0", do: 0, else: 1),
          user_group_id: parse_int(params["user_group_id"])
        )
        |> Repo.update!()
    end
  end

  defp save_settings(author, locale, params) do
    locale = locale || ""

    localized = [
      {"givenName", params["given_name"]},
      {"familyName", params["family_name"]},
      {"preferredPublicName", params["preferred_public_name"]},
      {"biography", params["biography"]}
    ]

    Repo.delete_all(
      from s in "author_settings",
        where:
          s.author_id == ^author.author_id and s.locale == ^locale and
            s.setting_name in ^@localized_settings
    )

    Repo.delete_all(
      from s in "author_settings",
        where: s.author_id == ^author.author_id and s.locale == "" and s.setting_name == "country"
    )

    rows =
      Enum.map(localized, fn {name, value} -> {name, locale, value} end) ++
        [{"country", "", params["country"]}]

    rows =
      rows
      |> Enum.reject(fn {_name, _locale, value} -> blank?(value) end)
      |> Enum.map(fn {name, loc, value} ->
        %{
          author_id: author.author_id,
          locale: loc,
          setting_name: name,
          setting_value: String.trim(value)
        }
      end)

    if rows != [], do: Repo.insert_all("author_settings", rows)
    :ok
  end

  # --- util ------------------------------------------------------------------

  defp get_author(%Submission{current_publication_id: nil}, _author_id), do: nil

  defp get_author(%Submission{} = submission, author_id) do
    Repo.get_by(Author, author_id: author_id, publication_id: submission.current_publication_id)
  end

  defp primary_contact_id(%Submission{current_publication_id: nil}), do: nil

  defp primary_contact_id(%Submission{current_publication_id: publication_id}) do
    Repo.one(
      from p in Publication,
        where: p.publication_id == ^publication_id,
        select: p.primary_contact_id
    )
  end

  defp set_primary_contact(%Submission{current_publication_id: publication_id}, author_id) do
    Repo.get!(Publication, publication_id)
    |> Ecto.Changeset.change(
      primary_contact_id: author_id,
      last_modified: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
    )
    |> Repo.update!()
  end

  defp next_seq(publication_id) do
    max_seq =
      Repo.one(from a in Author, where: a.publication_id == ^publication_id, select: max(a.seq))

    if max_seq, do: max_seq + 1.0, else: 0.0
  end

  defp load_settings([]), do: %{}

  defp load_settings(author_ids) do
    from(s in "author_settings",
      where:
        s.author_id in ^author_ids and
          s.setting_name in [
            "givenName",
            "familyName",
            "preferredPublicName",
            "biography",
            "country"
          ],
      select: {s.author_id, s.setting_name, s.locale, s.setting_value}
    )
    |> Repo.all()
    |> Enum.group_by(fn {author_id, name, _l, _v} -> {author_id, name} end, fn {_a, _n, l, v} ->
      {l, v}
    end)
  end

  defp setting(settings, author_id, name, locale) do
    pick(Map.get(settings, {author_id, name}, []), locale) || ""
  end

  defp pick(values, locale) do
    case List.keyfind(values, locale || "", 0) do
      {_locale, value} when value not in [nil, ""] ->
        value

      _ ->
        Enum.find_value(values, fn {_l, value} -> if value not in [nil, ""], do: value end)
    end
  end

  defp blank?(value), do: String.trim(value || "") == ""

  defp parse_int(value) when is_integer(value), do: value

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp parse_int(_value), do: nil
end
