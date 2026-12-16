defmodule SimpleJournalSystemWeb.OjsLayouts do
  @moduledoc """
  Layouts for pages ported from the anjay OJS theme.

  This module is intentionally separate from `SimpleJournalSystemWeb.Layouts`
  so existing SJS pages keep their Tailwind/daisyUI layout while ported OJS
  pages use the standalone OJS stylesheet.
  """

  use SimpleJournalSystemWeb, :html

  alias SimpleJournalSystem.Reviews.ReviewerFlow
  alias SimpleJournalSystem.Submissions.EditorDashboard

  embed_templates "ojs_layouts/*"

  @doc """
  Menu dashboard sesuai role user di jurnal ini: `[%{id, label, path}]`.
  My Submissions selalu ada; Editorial untuk editor/manager/assistant;
  Review Assignments untuk reviewer; Issues untuk admin/manager.
  """
  def dashboard_links(user, journal) do
    base = "/#{journal.path}/dashboard"
    roles = EditorDashboard.roles(user.user_id, journal.journal_id)

    [
      EditorDashboard.editorial?(roles) &&
        %{id: "editorial", label: "Editorial", path: base <> "/editorial"},
      %{id: "submissions", label: "My Submissions", path: base <> "/mySubmissions"},
      ReviewerFlow.reviewer?(user.user_id, journal.journal_id) &&
        %{id: "reviews", label: "Review Assignments", path: base <> "/reviewAssignments"},
      EditorDashboard.unassigned_access?(roles) &&
        %{id: "issues", label: "Issues", path: base <> "/issues"},
      EditorDashboard.unassigned_access?(roles) &&
        %{id: "settings", label: "Settings", path: base <> "/settings"}
    ]
    |> Enum.filter(& &1)
  end

  @doc """
  Angka di ikon lonceng header: naskah yang butuh perhatian editor (belum punya editor
  atau semua review sudah masuk). 0 untuk user yang bukan editor.
  """
  def attention_count(user, journal) do
    roles = EditorDashboard.roles(user.user_id, journal.journal_id)

    if EditorDashboard.editorial?(roles) do
      counts = EditorDashboard.counts(user.user_id, journal.journal_id, roles)
      Map.get(counts, "needs-editor", 0) + Map.get(counts, "reviews-submitted", 0)
    else
      0
    end
  end

  @doc "Halaman dashboard utama user di jurnal ini."
  def dashboard_home(user, journal) do
    case dashboard_links(user, journal) do
      [%{path: path} | _] -> path
      [] -> "/#{journal.path}/dashboard/mySubmissions"
    end
  end

  @doc "Tujuan tombol Dashboard di halaman situs (di luar satu jurnal); `/` bila tidak ada."
  def site_dashboard_path(user), do: SimpleJournalSystem.Accounts.Landing.path_for(user)

  @doc "Huruf awal nama user untuk tombol avatar."
  def user_initial(user) do
    (user.username || user.email || "?")
    |> String.first()
    |> String.upcase()
  end
end
