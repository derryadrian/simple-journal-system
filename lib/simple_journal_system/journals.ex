defmodule SimpleJournalSystem.Journals do
  @moduledoc """
  The Journals context.
  """

  import Ecto.Query, warn: false
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Authorization
  alias SimpleJournalSystem.Accounts.Roles

  alias SimpleJournalSystem.Journals.Journal

  @doc """
  Returns the list of journals.
  """
  def list_journals do
    Repo.all(Journal)
  end

  @doc """
  Gets a single journal.
  """
  def get_journal!(id), do: Repo.get!(Journal, id)
  def get_journal(id), do: Repo.get(Journal, id)

  @doc """
  Gets a journal by path.
  """
  def get_journal_by_path(path) do
    Repo.one(from j in Journal, where: j.path == ^path)
  end

  @doc """
  Gets an enabled journal by path. Returns nil if it does not exist or is disabled.
  """
  def get_enabled_journal_by_path(path) when is_binary(path) do
    Repo.one(from j in Journal, where: j.path == ^path and j.enabled == 1)
  end

  def get_enabled_journal_by_path(_path), do: nil

  @doc """
  Returns the display name of a journal (setting `name` in `journal_settings`).
  Prefers the journal's primary locale, then any other locale, then the path.
  """
  def get_journal_name(%Journal{} = journal) do
    names =
      Repo.all(
        from s in "journal_settings",
          where: s.journal_id == ^journal.journal_id and s.setting_name == "name",
          select: {s.locale, s.setting_value}
      )
      |> Enum.reject(fn {_locale, value} -> value in [nil, ""] end)

    case List.keyfind(names, journal.primary_locale, 0) || List.first(names) do
      {_locale, value} -> value
      nil -> journal.path
    end
  end

  @doc """
  Nilai satu pengaturan jurnal (`journal_settings`) untuk ditampilkan.
  Memakai bahasa utama jurnal, lalu bahasa lain. Kosong dianggap tidak ada (`nil`).
  """
  def get_localized_setting(%Journal{} = journal, name) do
    values =
      Repo.all(
        from s in "journal_settings",
          where: s.journal_id == ^journal.journal_id and s.setting_name == ^name,
          select: {s.locale, s.setting_value}
      )
      |> Enum.reject(fn {_locale, value} -> value in [nil, ""] end)

    case List.keyfind(values, journal.primary_locale, 0) || List.first(values) do
      {_locale, value} -> value
      nil -> nil
    end
  end

  # Pengaturan jurnal yang bisa diubah manager. `:localized` disimpan dengan bahasa
  # utama jurnal, sisanya tanpa bahasa (locale kosong), seperti OJS.
  @editable_settings [
    {"name", :localized},
    {"acronym", :localized},
    {"description", :localized},
    {"publisherInstitution", :plain},
    {"contactName", :plain},
    {"contactEmail", :plain},
    {"onlineIssn", :plain},
    {"printIssn", :plain},
    {"reviewGuidelines", :localized}
  ]

  @doc "Nama pengaturan yang bisa diubah lewat halaman Settings."
  def editable_settings, do: Enum.map(@editable_settings, &elem(&1, 0))

  @doc "Nilai saat ini dari semua pengaturan yang bisa diubah: `%{\"name\" => ..., ...}`."
  def settings_form(%Journal{} = journal) do
    Map.new(editable_settings(), fn name ->
      {name, get_localized_setting(journal, name) || ""}
    end)
  end

  @doc """
  Menyimpan pengaturan jurnal. Nilai kosong menghapus pengaturan tersebut
  (kecuali `name`, yang wajib). Mengembalikan `{:ok, journal}` atau
  `{:error, %{nama_pengaturan => pesan}}`.
  """
  def save_settings(%Journal{} = journal, params) when is_map(params) do
    values =
      Map.new(editable_settings(), fn name ->
        {name, params |> Map.get(name, "") |> to_string() |> String.trim()}
      end)

    case validate_settings(values) do
      errors when map_size(errors) > 0 ->
        {:error, errors}

      _ ->
        Repo.transaction(fn ->
          for {name, kind} <- @editable_settings do
            locale = if kind == :localized, do: journal.primary_locale, else: ""

            Repo.delete_all(
              from s in "journal_settings",
                where:
                  s.journal_id == ^journal.journal_id and s.setting_name == ^name and
                    s.locale == ^locale
            )

            if values[name] != "" do
              Repo.insert_all("journal_settings", [
                %{
                  journal_id: journal.journal_id,
                  locale: locale,
                  setting_name: name,
                  setting_value: values[name]
                }
              ])
            end
          end

          journal
        end)
    end
  end

  defp validate_settings(values) do
    %{}
    |> require_value(values, "name", "Journal name is required.")
    |> check_format(
      values,
      "contactEmail",
      ~r/^[^@\s]+@[^@\s]+\.[^@\s]+$/,
      "Enter a valid email address."
    )
    |> check_format(
      values,
      "onlineIssn",
      ~r/^\d{4}-\d{3}[\dX]$/,
      "ISSN must look like 1234-5678."
    )
    |> check_format(values, "printIssn", ~r/^\d{4}-\d{3}[\dX]$/, "ISSN must look like 1234-5678.")
  end

  defp require_value(errors, values, name, message) do
    if values[name] == "", do: Map.put(errors, name, message), else: errors
  end

  defp check_format(errors, values, name, regex, message) do
    value = values[name]

    if value != "" and not Regex.match?(regex, value),
      do: Map.put(errors, name, message),
      else: errors
  end

  @doc """
  Gets the enabled journals.
  """
  def list_enabled_journals do
    Repo.all(from j in Journal, where: j.enabled == 1, order_by: j.seq)
  end

  @doc """
  Returns enabled journals accessible to an editor.
  Site admins can access all enabled journals.
  Managers and sub-editors can only access their assigned journals.
  """
  def list_editor_journals(nil), do: []

  def list_editor_journals(user) do
    if Authorization.has_role_in_journal?(user, Roles.site_admin(), nil) do
      list_enabled_journals()
    else
      allowed_role_ids = [Roles.manager(), Roles.sub_editor()]

      journal_ids =
        user.user_user_groups
        |> Enum.filter(fn membership ->
          group = membership.user_group

          group.role_id in allowed_role_ids and
            not is_nil(group.context_id)
        end)
        |> Enum.map(& &1.user_group.context_id)
        |> Enum.uniq()

      Repo.all(
        from j in Journal,
          where: j.enabled == 1 and j.journal_id in ^journal_ids,
          order_by: j.seq
      )
    end
  end

  @doc """
  Creates a journal.
  """
  def create_journal(attrs) do
    %Journal{}
    |> Journal.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a journal.
  """
  def update_journal(%Journal{} = journal, attrs) do
    journal
    |> Journal.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a journal.
  """
  def delete_journal(%Journal{} = journal) do
    Repo.delete(journal)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking journal changes.
  """
  def change_journal(%Journal{} = journal, attrs \\ %{}) do
    Journal.changeset(journal, attrs)
  end

  @doc """
  Gets journals where user has a role.
  """
  def list_user_journals(user_id) do
    Repo.all(
      from j in Journal,
        join: ug in assoc(j, :user_groups),
        join: uug in assoc(ug, :user_user_groups),
        where: uug.user_id == ^user_id,
        group_by: j.journal_id,
        select: j
    )
  end

  @doc """
  Switches user's current journal.
  Returns {:ok, journal} or {:error, reason}
  """
  def switch_journal(user_id, journal_id) do
    # Verify user has role in this journal
    has_access =
      Repo.exists?(
        from j in Journal,
          join: ug in assoc(j, :user_groups),
          join: uug in assoc(ug, :user_user_groups),
          where: j.journal_id == ^journal_id and uug.user_id == ^user_id
      )

    if has_access do
      journal = get_journal!(journal_id)
      {:ok, journal}
    else
      {:error, :no_access}
    end
  end

  @doc """
  Gets user's default journal (first one with is_default role).
  """
  def get_user_default_journal(user_id) do
    Repo.one(
      from j in Journal,
        join: ug in assoc(j, :user_groups),
        join: uug in assoc(ug, :user_user_groups),
        where: uug.user_id == ^user_id and ug.is_default == 1,
        order_by: j.seq
    )
  end
end
