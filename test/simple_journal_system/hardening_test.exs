defmodule SimpleJournalSystem.HardeningTest do
  use SimpleJournalSystem.DataCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Accounts
  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystemWeb.Plugs.RateLimitLogin
  alias SimpleJournalSystemWeb.RateLimit

  describe "ganti password" do
    test "mencabut semua sesi yang sudah ada" do
      user = user_fixture()
      t1 = Accounts.generate_user_session_token(user)
      t2 = Accounts.generate_user_session_token(user)
      assert Accounts.get_user_by_session_token(t1)

      assert {:ok, _} =
               Accounts.update_user_password(user, valid_user_password(), %{
                 "password" => "passwordBaru456",
                 "password_confirmation" => "passwordBaru456"
               })

      refute Accounts.get_user_by_session_token(t1)
      refute Accounts.get_user_by_session_token(t2)
    end

    test "password saat ini salah: sesi tidak dicabut" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)

      assert {:error, _} =
               Accounts.update_user_password(user, "salah-total", %{
                 "password" => "passwordBaru456",
                 "password_confirmation" => "passwordBaru456"
               })

      assert Accounts.get_user_by_session_token(token)
    end
  end

  describe "pendaftaran" do
    test "role Author ikut ditawarkan bila grupnya boleh didaftari sendiri" do
      {:ok, journal} =
        Journals.create_journal(%{
          path: "hd-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      {:ok, group} =
        Accounts.create_user_group(%{
          context_id: journal.journal_id,
          role_id: 65_536,
          is_default: 0,
          permit_self_registration: 1
        })

      mine =
        Enum.find(Accounts.self_registration_options(), &(&1.journal_id == journal.journal_id))

      assert mine
      assert Enum.any?(mine.groups, &(&1.id == group.user_group_id and &1.role_id == 65_536))
    end
  end

  describe "rate limit login" do
    test "alamat IP tidak bisa dipalsukan lewat header" do
      base = Plug.Test.conn(:post, "/users/log-in")
      a = Plug.Conn.put_req_header(base, "x-forwarded-for", "1.1.1.1")
      b = Plug.Conn.put_req_header(base, "x-forwarded-for", "2.2.2.2")

      assert RateLimit.get_identifier_for_email(a, "X@Y.com") ==
               RateLimit.get_identifier_for_email(b, "x@y.com")
    end

    test "plug tidak crash bila param user hilang atau bukan map" do
      for params <- [%{}, %{"user" => "bukan-map"}, %{"user" => %{}}] do
        conn = %{Plug.Test.conn(:post, "/users/log-in") | params: params}
        refute RateLimitLogin.call(conn, []).halted
      end
    end
  end
end
