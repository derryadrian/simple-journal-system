defmodule SimpleJournalSystemWeb.UserLive.SettingsTest do
  use SimpleJournalSystemWeb.ConnCase

  import Phoenix.LiveViewTest
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Accounts

  describe "Settings page" do
    test "renders settings page", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = conn |> log_in_user(user) |> live(~p"/users/settings")
      assert html =~ "Profile"

      {:ok, _lv, html} = conn |> log_in_user(user) |> live(~p"/users/settings?tab=contact")
      assert html =~ user.email
    end

    test "redirects to login if user is not logged in", %{conn: conn} do
      assert {:error, redirect} = live(conn, ~p"/users/settings")
      assert {:redirect, %{to: path}} = redirect
      assert path == ~p"/users/log-in"
    end
  end

  describe "update password form" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user), user: user}
    end

    test "renders errors with invalid data (phx-change)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings?tab=password")

      result =
        lv
        |> element("#password_form")
        |> render_change(%{
          "user" => %{
            "current_password" => "password123",
            "password" => "short",
            "password_confirmation" => "different"
          }
        })

      assert result =~ "at least 6 character"
      assert result =~ "tidak sama dengan password"
    end

    test "renders error when current password is wrong", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings?tab=password")

      result =
        lv
        |> form("#password_form", %{
          "user" => %{
            "current_password" => "salah-total",
            "password" => "newpassword123",
            "password_confirmation" => "newpassword123"
          }
        })
        |> render_submit()

      assert result =~ "is not valid"
    end

    test "updates the user password", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings?tab=password")

      form =
        form(lv, "#password_form", %{
          "user" => %{
            "current_password" => "password123",
            "password" => "newpassword123",
            "password_confirmation" => "newpassword123"
          }
        })

      render_submit(form)
      new_password_conn = follow_trigger_action(form, conn)

      assert redirected_to(new_password_conn) == ~p"/users/settings"
      assert Accounts.get_user_by_email_and_password(user.email, "newpassword123")
    end
  end

  describe "profil" do
    import Ecto.Query

    alias SimpleJournalSystem.Repo
    alias SimpleJournalSystem.Submissions.Workflow

    setup %{conn: conn} do
      {:ok, journal} =
        SimpleJournalSystem.Journals.create_journal(%{
          path: "prof-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      user = author_fixture(journal.journal_id)
      %{conn: log_in_user(conn, user), user: user, journal: journal}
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

    test "tab Identity menyimpan nama", %{conn: conn, user: user} do
      {:ok, lv, html} = live(conn, ~p"/users/settings?tab=identity")
      assert html =~ user.username

      html =
        lv
        |> form("#identity_form",
          profile: %{given_name: "Budi", family_name: "Santoso", initials: "bs"}
        )
        |> render_submit()

      assert html =~ "Profile saved."
      assert Workflow.display_names([user.user_id])[user.user_id] =~ "Budi"
      assert Accounts.profile_values(user).initials == "BS"
    end

    test "nama depan wajib diisi", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings?tab=identity")

      html =
        lv |> form("#identity_form", profile: %{given_name: " "}) |> render_submit()

      assert html =~ "Enter your given name."
    end

    test "tab Contact menyimpan negara dan telepon", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings?tab=contact")

      html =
        lv
        |> form("#contact_form",
          profile: %{
            country: "ID",
            phone: "0812",
            affiliation: "Unpad",
            signature: "Salam",
            languages: ["id"]
          }
        )
        |> render_submit()

      assert html =~ "Contact saved."
      saved = Accounts.get_user!(user.user_id)
      assert saved.country == "ID"
      assert saved.phone == "0812"
      values = Accounts.profile_values(saved)
      assert values.affiliation == "Unpad"
      assert values.signature == "Salam"
      assert values.working_languages == ["id"]
    end

    test "negara wajib dipilih", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings?tab=contact")
      html = lv |> form("#contact_form", profile: %{country: ""}) |> render_submit()
      assert html =~ "Select a country."
    end

    test "tab Public menyimpan bio dan URL, URL harus valid", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings?tab=public")

      html =
        lv
        |> form("#public_form", profile: %{url: "bukan-url", biography: "Dosen"})
        |> render_submit()

      assert html =~ "Enter a valid URL"

      html =
        lv
        |> form("#public_form", profile: %{url: "https://contoh.id", biography: "Dosen"})
        |> render_submit()

      assert html =~ "Public profile saved."
      assert Accounts.get_user!(user.user_id).url == "https://contoh.id"
      assert Accounts.profile_values(user).biography == "Dosen"
    end

    test "tab Roles menambah dan mencabut role Reviewer serta menyimpan minat",
         %{conn: conn, user: user, journal: j} do
      reviewer = self_reg_group!(j.journal_id, 4096, "Reviewer")
      {:ok, lv, html} = live(conn, ~p"/users/settings?tab=roles")
      assert html =~ "profile-journal-#{j.path}"

      lv
      |> form("#roles_form",
        groups: %{"#{reviewer.user_group_id}" => "true"},
        profile: %{interests: "pendidikan, metodologi"}
      )
      |> render_submit()

      roles = SimpleJournalSystem.Submissions.EditorDashboard.roles(user.user_id, j.journal_id)
      assert 4096 in roles
      assert 65536 in roles
      assert Accounts.profile_values(user).interests =~ "pendidikan"

      {:ok, :saved} = Accounts.update_profile_roles(user, [], "")

      roles = SimpleJournalSystem.Submissions.EditorDashboard.roles(user.user_id, j.journal_id)
      refute 4096 in roles
      assert 65536 in roles

      assert Repo.aggregate(
               from(ui in "user_interests", where: ui.user_id == ^user.user_id),
               :count
             ) == 0
    end
  end
end
