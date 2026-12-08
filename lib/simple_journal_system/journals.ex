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
