defmodule SimpleJournalSystem.AdminHardeningTest do
  use SimpleJournalSystem.DataCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Accounts
  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Journals

  defp journal! do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "adm-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    journal
  end

  defp group!(journal) do
    {:ok, group} =
      Accounts.create_user_group(%{
        context_id: journal.journal_id,
        role_id: Roles.author(),
        is_default: 0
      })

    group
  end

  test "unenroll user yang tidak terdaftar mengembalikan galat, bukan sukses" do
    group = group!(journal!())
    user = user_fixture()

    assert {:error, :not_enrolled} =
             Accounts.unenroll_user(user.user_id, group.user_group_id, user.user_id)

    {:ok, :enrolled} = Accounts.enroll_user(user.user_id, group.user_group_id, user.user_id)

    assert {:ok, :unenrolled} =
             Accounts.unenroll_user(user.user_id, group.user_group_id, user.user_id)
  end

  describe "list_users/1" do
    test "filter role dan jurnal tidak menggandakan user yang punya beberapa grup" do
      journal = journal!()
      [g1, g2] = [group!(journal), group!(journal)]
      user = user_fixture()
      {:ok, :enrolled} = Accounts.enroll_user(user.user_id, g1.user_group_id, user.user_id)
      {:ok, :enrolled} = Accounts.enroll_user(user.user_id, g2.user_group_id, user.user_id)

      result =
        Accounts.list_users(%{
          role_id: Roles.author(),
          journal_id: journal.journal_id,
          search: user.username
        })

      assert [%{user_id: id}] = result.users
      assert id == user.user_id
      assert result.total == 1
    end

    test "filter disabled menerima true dan hanya menampilkan akun nonaktif" do
      tag = "zzdis#{System.unique_integer([:positive])}"
      active = user_fixture(%{username: "#{tag}a"})
      blocked = user_fixture(%{username: "#{tag}b"})
      admin = user_fixture()
      {:ok, _} = Accounts.reject_user(blocked.user_id, "Spam", admin.user_id)

      ids = fn filters ->
        filters
        |> Map.put(:search, tag)
        |> Accounts.list_users()
        |> Map.get(:users)
        |> Enum.map(& &1.user_id)
      end

      assert ids.(%{disabled: true}) == [blocked.user_id]
      assert ids.(%{disabled: false}) == [active.user_id]
      assert Enum.sort(ids.(%{})) == Enum.sort([active.user_id, blocked.user_id])
    end
  end

  test "ekspor CSV: nilai dikutip dan rumus dinetralkan" do
    user = user_fixture()
    admin = user_fixture()
    {:ok, _} = Accounts.reject_user(user.user_id, "=1+1, \"x\"\nbaris", admin.user_id)

    csv = Accounts.export_users_csv(%{search: user.username})

    assert csv =~ ~s("'=1+1, ""x""\nbaris")
    refute csv =~ ",=1+1"
  end
end
