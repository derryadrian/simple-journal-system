defmodule SimpleJournalSystem.Accounts.Landing do
  @moduledoc """
  Halaman tujuan setelah login, mengikuti OJS: user langsung masuk ke dashboard
  jurnalnya sesuai role.

    * Manager, Sub-editor, Assistant -> `/:jurnal/dashboard/editorial`
    * Author -> `/:jurnal/dashboard/mySubmissions`
    * Reviewer -> `/:jurnal/dashboard/reviewAssignments`
    * Selain itu (atau belum punya role di jurnal mana pun) -> `/`

  Bila user punya role di beberapa jurnal, dipakai jurnal dengan id terkecil.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Repo

  @doc "Path tujuan setelah login untuk user ini."
  def path_for(%{user_id: user_id}) do
    now = NaiveDateTime.utc_now()

    rows =
      Repo.all(
        from uug in "user_user_groups",
          join: ug in "user_groups",
          on: ug.user_group_id == uug.user_group_id,
          join: j in "journals",
          on: j.journal_id == ug.context_id,
          where: uug.user_id == ^user_id and (is_nil(uug.date_end) or uug.date_end > ^now),
          order_by: [asc: j.journal_id],
          select: {j.journal_id, j.path, ug.role_id}
      )

    case rows do
      [] ->
        "/"

      [{first_id, path, _} | _] ->
        roles = for {id, _path, role} <- rows, id == first_id, do: role
        dashboard_path(path, roles)
    end
  end

  def path_for(_), do: "/"

  defp dashboard_path(path, roles) do
    cond do
      Enum.any?(roles, &(&1 in [Roles.manager(), Roles.sub_editor(), Roles.assistant()])) ->
        "/#{path}/dashboard/editorial"

      Roles.author() in roles ->
        "/#{path}/dashboard/mySubmissions"

      Roles.reviewer() in roles ->
        "/#{path}/dashboard/reviewAssignments"

      true ->
        "/"
    end
  end
end
