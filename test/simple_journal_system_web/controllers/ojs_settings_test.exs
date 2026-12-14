defmodule SimpleJournalSystemWeb.OjsSettingsTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  import Ecto.Query

  alias SimpleJournalSystem.Repo

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "set-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    %{
      journal: journal,
      manager: journal_manager_fixture(journal.journal_id),
      author: author_fixture(journal.journal_id)
    }
  end

  defp put_settings(conn, j, attrs),
    do: put(conn, "/#{j.path}/dashboard/settings", %{"settings" => attrs})

  test "manager melihat form pengaturan dan menu Settings", %{conn: conn, journal: j, manager: m} do
    html = conn |> log_in_user(m) |> get("/#{j.path}/dashboard/settings") |> html_response(200)
    assert html =~ "Journal Settings"
    assert html =~ "settings_contactEmail"
    assert html =~ "/#{j.path}/dashboard/settings"
  end

  test "author tidak boleh membuka atau mengubah", %{conn: conn, journal: j, author: au} do
    conn = log_in_user(conn, au)
    assert conn |> get("/#{j.path}/dashboard/settings") |> response(403)
    assert conn |> put_settings(j, %{"name" => "Hack"}) |> response(403)
    assert Journals.get_journal_name(j) == j.path
  end

  test "menyimpan pengaturan dan nama baru tampil di halaman jurnal", %{
    conn: conn,
    journal: j,
    manager: m
  } do
    conn = log_in_user(conn, m)

    c =
      put_settings(conn, j, %{
        "name" => "Jurnal Uji",
        "acronym" => "JU",
        "description" => "Jurnal untuk pengujian.",
        "publisherInstitution" => "Universitas Uji",
        "contactName" => "Dr. Editor",
        "contactEmail" => "editor@example.com",
        "onlineIssn" => "1234-5678",
        "printIssn" => ""
      })

    assert redirected_to(c) == "/#{j.path}/dashboard/settings?tab=journal"
    assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "saved"

    assert Journals.get_journal_name(j) == "Jurnal Uji"
    assert Journals.get_localized_setting(j, "onlineIssn") == "1234-5678"
    assert Journals.get_localized_setting(j, "printIssn") == nil

    html = build_conn() |> get("/#{j.path}/about/privacy") |> html_response(200)
    assert html =~ "Jurnal Uji"
  end

  test "menyimpan ulang mengganti nilai lama dan nilai kosong menghapusnya", %{
    conn: conn,
    journal: j,
    manager: m
  } do
    conn = log_in_user(conn, m)
    put_settings(conn, j, %{"name" => "Satu", "contactName" => "A"})
    put_settings(conn, j, %{"name" => "Dua", "contactName" => ""})

    assert Journals.get_journal_name(j) == "Dua"
    assert Journals.get_localized_setting(j, "contactName") == nil

    rows =
      Repo.all(
        from s in "journal_settings",
          where: s.journal_id == ^j.journal_id and s.setting_name == "name",
          select: s.setting_value
      )

    assert rows == ["Dua"]
  end

  test "pengaturan bahasa lain tidak ikut terhapus", %{conn: conn, journal: j, manager: m} do
    Repo.insert_all("journal_settings", [
      %{journal_id: j.journal_id, locale: "id", setting_name: "name", setting_value: "Nama ID"}
    ])

    put_settings(log_in_user(conn, m), j, %{"name" => "Name EN"})

    values =
      Repo.all(
        from s in "journal_settings",
          where: s.journal_id == ^j.journal_id and s.setting_name == "name",
          select: {s.locale, s.setting_value}
      )

    assert Enum.sort(values) == [{"en", "Name EN"}, {"id", "Nama ID"}]
    assert Journals.get_journal_name(j) == "Name EN"
  end

  test "validasi: nama wajib, email dan ISSN harus valid", %{conn: conn, journal: j, manager: m} do
    conn = log_in_user(conn, m)

    html =
      conn
      |> put_settings(j, %{
        "name" => "",
        "contactEmail" => "bukan-email",
        "onlineIssn" => "12345"
      })
      |> html_response(200)

    assert html =~ "Journal name is required."
    assert html =~ "Enter a valid email address."
    assert html =~ "ISSN must look like 1234-5678."
    assert Journals.get_localized_setting(j, "contactEmail") == nil
  end

  test "tab Workflow menyimpan panduan reviewer tanpa menghapus pengaturan tab Journal", %{
    conn: conn,
    journal: j,
    manager: m
  } do
    conn = log_in_user(conn, m)
    put_settings(conn, j, %{"name" => "Jurnal Satu", "contactName" => "Dr. A"})

    html = conn |> get("/#{j.path}/dashboard/settings?tab=workflow") |> html_response(200)
    assert html =~ "settings_reviewGuidelines"
    refute html =~ "settings_contactEmail"

    c =
      put(conn, "/#{j.path}/dashboard/settings", %{
        "tab" => "workflow",
        "settings" => %{
          "name" => "Jurnal Satu",
          "contactName" => "Dr. A",
          "reviewGuidelines" => "Baca dengan teliti."
        }
      })

    assert redirected_to(c) == "/#{j.path}/dashboard/settings?tab=workflow"
    assert Journals.get_localized_setting(j, "reviewGuidelines") == "Baca dengan teliti."
    assert Journals.get_localized_setting(j, "contactName") == "Dr. A"
  end
end
