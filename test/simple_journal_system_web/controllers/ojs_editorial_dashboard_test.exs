defmodule SimpleJournalSystemWeb.OjsEditorialDashboardTest do
  use SimpleJournalSystemWeb.ConnCase, async: true

  import Ecto.Query
  import SimpleJournalSystem.AccountsFixtures

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions
  alias SimpleJournalSystem.Submissions.StageAssignment
  alias SimpleJournalSystem.Submissions.Submission

  setup do
    {:ok, journal} =
      Journals.create_journal(%{
        path: "ojs-#{System.unique_integer([:positive])}",
        primary_locale: "en"
      })

    %{journal: journal, author: author_fixture(journal.journal_id)}
  end

  # Naskah dari author. `submitted: true` menandainya sudah dikirim.
  defp make_submission(ctx, title, opts \\ []) do
    %{journal: journal, author: author} = ctx
    {:ok, %{submission: s}} = Submissions.start_submission(author, journal.journal_id)

    {:ok, _} =
      Submissions.update_author_metadata(s.submission_id, author.user_id, %{"title" => title})

    s = Submissions.get_submission!(s.submission_id)

    s =
      if Keyword.get(opts, :submitted, true) do
        s |> Submission.submit_changeset() |> Repo.update!()
      else
        s
      end

    changes = Keyword.take(opts, [:stage_id, :status])

    if changes == [] do
      s
    else
      s |> Ecto.Changeset.change(changes) |> Repo.update!()
    end
  end

  defp assign(submission, user) do
    group_id =
      Repo.one(
        from uug in "user_user_groups",
          where: uug.user_id == ^user.user_id,
          select: uug.user_group_id
      )

    Repo.insert!(%StageAssignment{
      submission_id: submission.submission_id,
      user_group_id: group_id,
      user_id: user.user_id,
      date_assigned: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
    })
  end

  defp get_dashboard(conn, journal, user, view \\ nil) do
    query = if view, do: "?currentViewId=#{view}", else: ""

    conn
    |> log_in_user(user)
    |> get("/#{journal.path}/dashboard/editorial#{query}")
  end

  describe "akses" do
    test "belum login diarahkan ke login", %{conn: conn, journal: journal} do
      conn = get(conn, "/#{journal.path}/dashboard/editorial")
      assert redirected_to(conn) == "/users/log-in"
    end

    test "403 untuk author biasa", %{conn: conn, journal: journal, author: author} do
      assert conn |> get_dashboard(journal, author) |> response(403)
    end

    test "404 untuk jurnal yang tidak ada", %{conn: conn} do
      conn = conn |> log_in_user(user_fixture()) |> get("/tidak-ada/dashboard/editorial")
      assert response(conn, 404)
    end
  end

  describe "Manager" do
    test "melihat semua naskah terkirim, termasuk yang belum punya editor",
         %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      make_submission(ctx, "Naskah Terkirim")

      html = conn |> get_dashboard(journal, manager, "active") |> html_response(200)

      assert html =~ "Active submissions (1)"
      assert html =~ "Naskah Terkirim"
    end

    test "tidak melihat draft yang belum dikirim author", %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      make_submission(ctx, "Masih Draft", submitted: false)

      html = conn |> get_dashboard(journal, manager, "active") |> html_response(200)

      refute html =~ "Masih Draft"
      assert html =~ "Active submissions (0)"
    end

    test "view Needs editor berisi naskah tanpa manager atau sub-editor",
         %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      make_submission(ctx, "Belum Ada Editor")
      assigned = make_submission(ctx, "Sudah Ada Editor")
      assign(assigned, manager)

      html = conn |> get_dashboard(journal, manager, "needs-editor") |> html_response(200)

      assert html =~ "Belum Ada Editor"
      refute html =~ "Sudah Ada Editor"
    end

    test "Assigned to me hanya naskah yang ditugaskan ke dirinya",
         %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      make_submission(ctx, "Bukan Punya Saya")
      mine = make_submission(ctx, "Punya Saya")
      assign(mine, manager)

      html = conn |> get_dashboard(journal, manager, "assigned-to-me") |> html_response(200)

      assert html =~ "Punya Saya"
      refute html =~ "Bukan Punya Saya"
    end

    test "view tahap dan status", %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      make_submission(ctx, "Di Tahap Review", stage_id: 3)
      make_submission(ctx, "Sudah Ditolak", status: 4)

      review = conn |> get_dashboard(journal, manager, "external-review") |> html_response(200)
      assert review =~ "Di Tahap Review"
      refute review =~ "Sudah Ditolak"

      declined = conn |> get_dashboard(journal, manager, "declined") |> html_response(200)
      assert declined =~ "Sudah Ditolak"
      refute declined =~ "Di Tahap Review"

      active = conn |> get_dashboard(journal, manager, "active") |> html_response(200)
      refute active =~ "Sudah Ditolak"
    end

    test "naskah jurnal lain tidak tampil", %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)

      {:ok, other} =
        Journals.create_journal(%{
          path: "other-#{System.unique_integer([:positive])}",
          primary_locale: "en"
        })

      other_author = author_fixture(other.journal_id)
      other_ctx = %{journal: other, author: other_author}
      make_submission(other_ctx, "Jurnal Lain")
      make_submission(ctx, "Jurnal Ini")

      html = conn |> get_dashboard(journal, manager, "active") |> html_response(200)

      assert html =~ "Jurnal Ini"
      refute html =~ "Jurnal Lain"
    end
  end

  describe "Sub-editor" do
    test "hanya melihat naskah yang ditugaskan kepadanya",
         %{conn: conn, journal: journal} = ctx do
      editor = sub_editor_fixture(journal.journal_id)
      make_submission(ctx, "Tidak Ditugaskan")
      mine = make_submission(ctx, "Ditugaskan")
      assign(mine, editor)

      html = conn |> get_dashboard(journal, editor, "active") |> html_response(200)

      assert html =~ "Ditugaskan"
      refute html =~ "Tidak Ditugaskan"
      assert html =~ "Active submissions (1)"
    end

    test "tidak punya view Needs editor; view itu jatuh ke bawaan",
         %{conn: conn, journal: journal} = ctx do
      editor = sub_editor_fixture(journal.journal_id)
      make_submission(ctx, "Tanpa Editor")

      html = conn |> get_dashboard(journal, editor, "needs-editor") |> html_response(200)

      refute html =~ "Needs editor"
      assert html =~ "Assigned to me (0)"
      refute html =~ "Tanpa Editor"
    end
  end

  describe "Site Admin" do
    test "melihat naskah di jurnal mana pun", %{conn: conn, journal: journal} = ctx do
      admin = site_admin_fixture()
      make_submission(ctx, "Untuk Admin")

      html = conn |> get_dashboard(journal, admin, "active") |> html_response(200)

      assert html =~ "Untuk Admin"
    end
  end

  describe "view berbasis review" do
    defp add_review(submission, reviewer, attrs) do
      base = %SimpleJournalSystem.Reviews.ReviewAssignment{
        submission_id: submission.submission_id,
        reviewer_id: reviewer.user_id,
        stage_id: 3,
        round: 1,
        review_round_id: 1,
        date_assigned: ~N[2026-01-01 00:00:00]
      }

      Repo.insert!(struct(base, attrs))
    end

    test "Reviews submitted dan Reviews overdue serta ringkasan per naskah",
         %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      r1 = reviewer_fixture(journal.journal_id)
      r2 = reviewer_fixture(journal.journal_id)

      done = make_submission(ctx, "Review Masuk", stage_id: 3)

      add_review(done, r1, %{
        date_confirmed: ~N[2026-01-02 00:00:00],
        date_completed: ~N[2026-01-05 00:00:00],
        date_due: ~N[2030-01-01 00:00:00],
        date_response_due: ~N[2030-01-01 00:00:00]
      })

      add_review(done, r2, %{
        date_due: ~N[2030-01-01 00:00:00],
        date_response_due: ~N[2030-01-01 00:00:00]
      })

      late = make_submission(ctx, "Review Telat", stage_id: 3)

      add_review(late, r1, %{
        date_due: ~N[2030-01-01 00:00:00],
        date_response_due: ~N[2020-01-01 00:00:00]
      })

      make_submission(ctx, "Belum Ada Reviewer", stage_id: 3)

      submitted =
        conn |> get_dashboard(journal, manager, "reviews-submitted") |> html_response(200)

      assert submitted =~ "Reviews submitted (1)"
      assert submitted =~ "Review Masuk"
      assert submitted =~ "1/2 reviews submitted"
      refute submitted =~ "Review Telat"

      overdue = conn |> get_dashboard(journal, manager, "reviews-overdue") |> html_response(200)
      assert overdue =~ "Reviews overdue (1)"
      assert overdue =~ "Review Telat"
      assert overdue =~ "1 overdue"
      refute overdue =~ "Review Masuk"

      peer = conn |> get_dashboard(journal, manager, "external-review") |> html_response(200)
      assert peer =~ "Belum Ada Reviewer"
      assert peer =~ "0/1 reviews submitted"
    end

    test "review yang dibatalkan atau ditolak tidak dihitung",
         %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      r1 = reviewer_fixture(journal.journal_id)
      r2 = reviewer_fixture(journal.journal_id)
      s = make_submission(ctx, "Review Batal", stage_id: 3)

      add_review(s, r1, %{cancelled: 1, date_response_due: ~N[2020-01-01 00:00:00]})
      add_review(s, r2, %{declined: 1, date_response_due: ~N[2020-01-01 00:00:00]})

      html = conn |> get_dashboard(journal, manager, "reviews-overdue") |> html_response(200)
      assert html =~ "Reviews overdue (0)"
      refute html =~ "Review Batal"
    end
  end

  describe "pencarian, filter, dan urutan" do
    test "q mencari judul, filter stage menyaring, sort mengurutkan",
         %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      make_submission(ctx, "Alpha Penelitian")
      make_submission(ctx, "Beta Review", stage_id: 3)

      get_with = fn query ->
        conn
        |> log_in_user(manager)
        |> get("/#{journal.path}/dashboard/editorial?currentViewId=active&#{query}")
        |> html_response(200)
      end

      html = get_with.("q=alpha")
      assert html =~ "Alpha Penelitian"
      refute html =~ "Beta Review"

      html = get_with.("stage=3")
      assert html =~ "Beta Review"
      refute html =~ "Alpha Penelitian"

      html = get_with.("sort=id_asc")
      {a, _} = :binary.match(html, "Alpha Penelitian")
      {b, _} = :binary.match(html, "Beta Review")
      assert a < b

      html = get_with.("")
      assert html =~ "DAYS"
      assert html =~ ~s(id="editorial-search")
    end

    test "naskah tanpa editor punya tombol Assign Editor",
         %{conn: conn, journal: journal} = ctx do
      manager = journal_manager_fixture(journal.journal_id)
      make_submission(ctx, "Tanpa Editor")

      html = conn |> get_dashboard(journal, manager, "needs-editor") |> html_response(200)
      assert html =~ "Assign Editor"
    end
  end
end
