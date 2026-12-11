defmodule SimpleJournalSystemWeb.OjsDiscussionsTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.Discussions
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "dis-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    author = author_fixture(journal.journal_id)
    manager = journal_manager_fixture(journal.journal_id)
    sub_editor = sub_editor_fixture(journal.journal_id)
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{
        "title" => "Naskah Diskusi",
        "abstract" => "abs"
      })

    submission =
      s.submission_id
      |> Submissions.get_submission!()
      |> Submission.submit_changeset()
      |> Repo.update!()

    assign!(submission, author)
    assign!(submission, manager)
    assign!(submission, sub_editor)

    %{
      journal: journal,
      author: author,
      manager: manager,
      sub_editor: sub_editor,
      submission: submission
    }
  end

  # Menjadikan user peserta naskah (stage_assignments), dengan grup rolenya di jurnal ini.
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

    unless Repo.exists?(
             from sa in StageAssignment,
               where:
                 sa.submission_id == ^submission.submission_id and sa.user_id == ^user.user_id
           ) do
      Repo.insert!(%StageAssignment{
        submission_id: submission.submission_id,
        user_group_id: group_id,
        user_id: user.user_id,
        date_assigned: ~N[2026-01-01 00:00:00]
      })
    end
  end

  defp base(j, s), do: "/#{j.path}/dashboard/editorial/#{s.submission_id}"

  defp editor_page(j, s),
    do: "/#{j.path}/dashboard/editorial?workflowSubmissionId=#{s.submission_id}"

  defp author_page(j, s),
    do: "/#{j.path}/dashboard/mySubmissions?workflowSubmissionId=#{s.submission_id}"

  defp create_discussion(conn, j, s, participants, overrides \\ %{}) do
    post(
      conn,
      base(j, s) <> "/discussions",
      Map.merge(
        %{"title" => "Pertanyaan", "contents" => "Apa kabar?", "participants" => participants},
        overrides
      )
    )
  end

  describe "membuat dan membalas" do
    test "author membuat diskusi dengan manager, manager membalas", %{
      conn: conn,
      journal: j,
      author: au,
      manager: m,
      submission: s
    } do
      c = conn |> log_in_user(au) |> create_discussion(j, s, ["#{m.user_id}"])
      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Discussion added"

      html = conn |> log_in_user(au) |> get(author_page(j, s)) |> html_response(200)
      assert html =~ "Pertanyaan"
      assert html =~ "Apa kabar?"

      [d] = Discussions.list(s, m, true)
      assert d.title == "Pertanyaan"
      assert length(d.participants) == 2

      c =
        conn
        |> log_in_user(m)
        |> post(base(j, s) <> "/discussions/#{d.query_id}", %{"contents" => "Baik, terima kasih"})

      assert Phoenix.Flash.get(c.assigns.flash, :info) =~ "Reply posted"

      html = conn |> log_in_user(au) |> get(author_page(j, s)) |> html_response(200)
      assert html =~ "Baik, terima kasih"

      [d] = Discussions.list(s, au, false)
      assert length(d.notes) == 2
    end

    test "judul, pesan, dan peserta wajib diisi", %{
      conn: conn,
      journal: j,
      manager: m,
      author: au,
      submission: s
    } do
      conn = log_in_user(conn, m)
      au_id = "#{au.user_id}"

      c = create_discussion(conn, j, s, [au_id], %{"title" => " "})
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "subject"

      c = create_discussion(conn, j, s, [au_id], %{"contents" => ""})
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "message"

      c = create_discussion(conn, j, s, [])
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "participant"

      assert Discussions.list(s, m, true) == []
    end

    test "user yang bukan peserta naskah tidak bisa diundang", %{
      conn: conn,
      journal: j,
      manager: m,
      submission: s
    } do
      outsider = reviewer_fixture(j.journal_id)
      c = conn |> log_in_user(m) |> create_discussion(j, s, ["#{outsider.user_id}"])
      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "participant"
    end

    test "diskusi yang sudah ditutup tidak bisa dibalas", %{
      conn: conn,
      journal: j,
      manager: m,
      author: au,
      submission: s
    } do
      conn |> log_in_user(m) |> create_discussion(j, s, ["#{au.user_id}"])
      [d] = Discussions.list(s, m, true)
      Repo.update_all(from(q in "queries", where: q.query_id == ^d.query_id), set: [closed: 1])

      c =
        conn
        |> log_in_user(m)
        |> post(base(j, s) <> "/discussions/#{d.query_id}", %{"contents" => "Halo"})

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "closed"
    end
  end

  describe "siapa yang melihat" do
    test "hanya peserta diskusi dan manager yang melihat", %{
      conn: conn,
      journal: j,
      manager: m,
      author: au,
      sub_editor: se,
      submission: s
    } do
      conn
      |> log_in_user(m)
      |> create_discussion(j, s, ["#{au.user_id}"], %{"title" => "Rahasia"})

      assert Discussions.list(s, m, true) |> length() == 1
      assert Discussions.list(s, au, false) |> length() == 1
      assert Discussions.list(s, se, false) == []

      # Sub-editor yang ditugaskan tetapi bukan peserta diskusi tidak melihatnya.
      html = conn |> log_in_user(se) |> get(editor_page(j, s)) |> html_response(200)
      refute html =~ "Rahasia"
    end

    test "membalas diskusi yang tidak boleh dilihat ditolak", %{
      conn: conn,
      journal: j,
      manager: m,
      author: au,
      sub_editor: se,
      submission: s
    } do
      conn |> log_in_user(m) |> create_discussion(j, s, ["#{au.user_id}"])
      [d] = Discussions.list(s, m, true)

      c =
        conn
        |> log_in_user(se)
        |> post(base(j, s) <> "/discussions/#{d.query_id}", %{"contents" => "Nyelonong"})

      assert Phoenix.Flash.get(c.assigns.flash, :error) =~ "not found"
      assert Discussions.list(s, m, true) |> hd() |> Map.get(:notes) |> length() == 1
    end
  end

  describe "riwayat aktivitas" do
    test "editor melihat log, author tidak", %{
      conn: conn,
      journal: j,
      manager: m,
      author: au,
      submission: s
    } do
      Repo.insert_all("event_log", [
        %{
          assoc_type: 1_048_585,
          assoc_id: s.submission_id,
          user_id: m.user_id,
          date_logged: ~N[2026-02-01 10:00:00],
          event_type: 805_306_371,
          message: "editor.submission.decision.accept.log",
          is_translated: 0
        }
      ])

      html = conn |> log_in_user(m) |> get(editor_page(j, s)) |> html_response(200)
      assert html =~ "wf-activity"
      assert html =~ "Accepted the submission"

      html = conn |> log_in_user(au) |> get(author_page(j, s)) |> html_response(200)
      refute html =~ "wf-activity"
      refute html =~ "Accepted the submission"
    end
  end
end
