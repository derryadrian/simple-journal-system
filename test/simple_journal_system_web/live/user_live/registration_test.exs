defmodule SimpleJournalSystemWeb.UserLive.RegistrationTest do
  use SimpleJournalSystemWeb.ConnCase

  import Ecto.Query
  import Phoenix.LiveViewTest
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Accounts
  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.EditorDashboard

  defp valid_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        "given_name" => "Sofi",
        "family_name" => "Adriana",
        "affiliation" => "Universitas Padjadjaran",
        "country" => "ID",
        "email" => unique_user_email(),
        "username" => "sofi#{System.unique_integer([:positive])}",
        "password" => "password123",
        "password_confirmation" => "password123",
        "interests" => ""
      },
      overrides
    )
  end

  defp setting(user, name) do
    Repo.one(
      from s in "user_settings",
        where: s.user_id == ^user.user_id and s.setting_name == ^name and s.locale == "en",
        select: s.setting_value
    )
  end

  defp self_reg_group!(journal_id, role_id, label) do
    {:ok, group} =
      Accounts.create_user_group(%{
        context_id: journal_id,
        role_id: role_id,
        is_default: 0,
        permit_self_registration: 1
      })

    Repo.insert_all("user_group_settings", [
      %{
        user_group_id: group.user_group_id,
        locale: "en",
        setting_name: "name",
        setting_value: label
      }
    ])

    group
  end

  describe "Registration page" do
    test "menampilkan semua kolom seperti OJS", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/register")

      for label <- [
            "Given Name",
            "Family Name",
            "Affiliation",
            "Country",
            "Email",
            "Username",
            "Password",
            "Repeat Password"
          ] do
        assert html =~ label
      end

      assert html =~ "Indonesia"
    end

    test "redirects if already logged in", %{conn: conn} do
      result =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/users/register")
        |> follow_redirect(conn, ~p"/")

      assert {:ok, _conn} = result
    end

    test "renders errors for invalid data", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      result =
        lv
        |> element("#registration_form")
        |> render_change(
          user: %{"email" => "with spaces", "username" => "Bad Name", "password" => "123"}
        )

      assert result =~ "Enter a valid email address."
      assert result =~ "Use only lowercase letters, numbers"
      assert result =~ "at least 6 characters"
    end

    test "has a link to the login page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/register")

      assert html =~ "/users/log-in"
    end
  end

  describe "register user" do
    test "membuat akun dengan profil dan mengarahkan ke login", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      attrs = valid_attrs()

      {:ok, _lv, _html} =
        lv
        |> form("#registration_form", user: attrs)
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      user = Accounts.get_user_by_email(attrs["email"])
      assert user
      assert user.country == "ID"
      assert setting(user, "givenName") == "Sofi"
      assert setting(user, "familyName") == "Adriana"
      assert setting(user, "affiliation") == "Universitas Padjadjaran"
    end

    test "nama depan, afiliasi, dan negara wajib diisi", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      result =
        lv
        |> form("#registration_form",
          user: valid_attrs(%{"given_name" => "", "affiliation" => "", "country" => ""})
        )
        |> render_submit()

      assert result =~ "This field is required."
    end

    test "nama belakang boleh kosong", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      attrs = valid_attrs(%{"family_name" => ""})

      {:ok, _lv, _html} =
        lv
        |> form("#registration_form", user: attrs)
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      user = Accounts.get_user_by_email(attrs["email"])
      assert setting(user, "familyName") == nil
    end

    test "password dan ulangi password harus sama", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      result =
        lv
        |> form("#registration_form", user: valid_attrs(%{"password_confirmation" => "lain123"}))
        |> render_submit()

      assert result =~ "Passwords do not match."
    end

    test "renders errors for duplicated email", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      user = user_fixture()

      result =
        lv
        |> form("#registration_form", user: valid_attrs(%{"email" => user.email}))
        |> render_submit()

      assert result =~ "This email is already registered."
    end

    test "username yang sudah dipakai ditolak", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      user = user_fixture()

      result =
        lv
        |> form("#registration_form", user: valid_attrs(%{"username" => user.username}))
        |> render_submit()

      assert result =~ "This username is already taken."
    end

    test "negara di luar daftar ditolak" do
      attrs = valid_attrs(%{"country" => "XX"})
      assert {:error, changeset} = Accounts.register_user_with_profile(attrs)
      assert {"Select a country.", _} = changeset.errors[:country]
    end
  end

  describe "role dan minat" do
    setup do
      {:ok, journal} =
        Journals.create_journal(%{
          path: "reg-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      reader = self_reg_group!(journal.journal_id, 1_048_576, "Reader")
      reviewer = self_reg_group!(journal.journal_id, 4096, "Reviewer")

      other =
        self_reg_group!(journal.journal_id, 16, "Manager")
        |> then(fn g ->
          Repo.update_all(
            from(ug in "user_groups", where: ug.user_group_id == ^g.user_group_id),
            set: [permit_self_registration: 0]
          )

          g
        end)

      %{journal: journal, reader: reader, reviewer: reviewer, other: other}
    end

    test "form menampilkan role Reader dan Reviewer jurnal", %{
      conn: conn,
      journal: j,
      other: other
    } do
      {:ok, _lv, html} = live(conn, ~p"/users/register")
      assert html =~ "register-journal-#{j.path}"
      assert html =~ "Reader"
      assert html =~ "Reviewer"
      refute html =~ "groups[#{other.user_group_id}]"
    end

    test "role yang dicentang ikut tersimpan", %{conn: conn, journal: j, reviewer: reviewer} do
      attrs = valid_attrs(%{"interests" => "machine learning, education"})
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      lv
      |> form("#registration_form",
        user: attrs,
        groups: %{"#{reviewer.user_group_id}" => "true"}
      )
      |> render_submit()

      user = Accounts.get_user_by_email(attrs["email"])
      assert EditorDashboard.roles(user.user_id, j.journal_id) |> Enum.sort() == [4096]

      interests =
        Repo.all(
          from ui in "user_interests",
            join: s in "controlled_vocab_entry_settings",
            on: s.controlled_vocab_entry_id == ui.controlled_vocab_entry_id,
            where: ui.user_id == ^user.user_id and s.setting_name == "name",
            order_by: s.setting_value,
            select: s.setting_value
        )

      assert interests == ["education", "machine learning"]
    end

    test "grup yang tidak boleh didaftari sendiri diabaikan", %{journal: j, other: other} do
      attrs = valid_attrs()
      {:ok, user} = Accounts.register_user_with_profile(attrs, [other.user_group_id])
      assert EditorDashboard.roles(user.user_id, j.journal_id) |> Enum.sort() == []
    end

    test "minat yang sama dipakai bersama antar user", %{} do
      {:ok, a} = Accounts.register_user_with_profile(valid_attrs(%{"interests" => "ai"}))
      {:ok, b} = Accounts.register_user_with_profile(valid_attrs(%{"interests" => "ai, ml"}))

      entries =
        Repo.all(
          from s in "controlled_vocab_entry_settings",
            where: s.setting_name == "name" and s.setting_value == "ai",
            select: s.controlled_vocab_entry_id
        )

      assert length(entries) == 1

      count = fn user ->
        Repo.aggregate(from(ui in "user_interests", where: ui.user_id == ^user.user_id), :count)
      end

      assert count.(a) == 1
      assert count.(b) == 2
    end
  end
end
