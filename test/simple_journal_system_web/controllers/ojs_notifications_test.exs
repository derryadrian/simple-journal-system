defmodule SimpleJournalSystemWeb.OjsNotificationsTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures
  import Swoosh.TestAssertions

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.NotificationPrefs
  alias SimpleJournalSystem.Notifications
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "mail-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    author = author_fixture(journal.journal_id)
    manager = journal_manager_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Email",
        "abstract" => "abs"
      })

    submission =
      s.submission_id
      |> Submissions.get_submission!()
      |> Submission.submit_changeset()
      |> Repo.update!()

    assign!(submission, manager)

    %{journal: journal, author: author, manager: manager, submission: submission}
  end

  defp assign!(submission, user) do
    group_id =
      Repo.one!(
        from uug in "user_user_groups",
          join: ug in "user_groups",
          on: ug.user_group_id == uug.user_group_id,
          where: uug.user_id == ^user.user_id and ug.context_id == ^submission.context_id,
          limit: 1,
          select: ug.user_group_id
      )

    Repo.insert!(%StageAssignment{
      submission_id: submission.submission_id,
      user_group_id: group_id,
      user_id: user.user_id,
      date_assigned: ~N[2026-01-01 00:00:00]
    })
  end

  test "editor yang mematikan email 'article submitted' tidak dikirimi", %{
    journal: j,
    manager: m,
    submission: s
  } do
    NotificationPrefs.save(m.user_id, %{})
    assert :ok = Notifications.submission_received(s, j)

    subjects = collect_subjects([])
    assert Enum.any?(subjects, &(&1 =~ "Submission received: Naskah Email"))
    refute Enum.any?(subjects, &(&1 =~ "New submission"))
  end

  defp collect_subjects(acc) do
    receive do
      {:email, email} -> collect_subjects([email.subject | acc])
    after
      0 -> acc
    end
  end

  test "naskah diterima: konfirmasi ke author, pemberitahuan ke editor", %{
    journal: j,
    author: au,
    manager: m,
    submission: s
  } do
    assert :ok = Notifications.submission_received(s, j)

    assert_email_sent(fn email ->
      email.subject =~ "Submission received: Naskah Email" and
        Enum.any?(email.to, fn {_, addr} -> addr == au.email end)
    end)

    assert_email_sent(fn email ->
      email.subject =~ "New submission: Naskah Email" and
        Enum.any?(email.to, fn {_, addr} -> addr == m.email end)
    end)
  end

  test "keputusan editor dikirim ke author", %{journal: j, author: au, submission: s} do
    assert :ok = Notifications.decision(s, j, "accept")

    assert_email_sent(fn email ->
      email.subject =~ "Submission accepted: Naskah Email" and
        Enum.any?(email.to, fn {_, addr} -> addr == au.email end)
    end)
  end

  test "diskusi baru lewat controller mengirim email ke peserta lain", %{
    conn: conn,
    journal: j,
    author: au,
    manager: m,
    submission: s
  } do
    c =
      conn
      |> log_in_user(au)
      |> post("/#{j.path}/dashboard/editorial/#{s.submission_id}/discussions", %{
        "title" => "Tanya",
        "contents" => "Halo",
        "participants" => ["#{m.user_id}"]
      })

    assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Discussion added"

    assert_email_sent(fn email ->
      email.subject =~ "New discussion: Naskah Email" and
        Enum.any?(email.to, fn {_, addr} -> addr == m.email end)
    end)
  end

  test "tanpa penerima tidak ada email dan tidak error", %{journal: j} do
    {:ok, other} = Submissions.start_submission(author_fixture(j.journal_id), j.journal_id)

    Repo.delete_all(
      from sa in StageAssignment, where: sa.submission_id == ^other.submission.submission_id
    )

    assert :ok = Notifications.decision(other.submission, j, "accept")
    assert_no_email_sent()
  end
end
