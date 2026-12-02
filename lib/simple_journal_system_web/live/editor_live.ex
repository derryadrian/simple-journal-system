defmodule SimpleJournalSystemWeb.EditorLive do
  @moduledoc """
  Dashboard editor untuk melihat submission yang dapat diakses.
  """

  use SimpleJournalSystemWeb, :live_view

  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Submissions

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    journals = Journals.list_editor_journals(user)

    {:ok,
     socket
     |> assign(:page_title, "Editor Dashboard")
     |> assign(:journals, journals)
     |> assign(:selected_journal_id, nil)
     |> assign(:submissions, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    user = socket.assigns.current_scope.user
    journals = socket.assigns.journals

    requested_journal_id = params["journal_id"]

    journal =
      Enum.find(journals, fn journal ->
        to_string(journal.journal_id) == requested_journal_id
      end) || List.first(journals)

    submissions =
      if journal do
        Submissions.list_editor_submissions(user, journal.journal_id)
      else
        []
      end

    {:noreply,
     socket
     |> assign(:selected_journal_id, journal && to_string(journal.journal_id))
     |> assign(:submissions, submissions)}
  end

  @impl true
  def handle_event("select_journal", %{"journal_id" => journal_id}, socket) do
    if Enum.any?(socket.assigns.journals, fn journal ->
         to_string(journal.journal_id) == journal_id
       end) do
      {:noreply, push_patch(socket, to: ~p"/editor?journal_id=#{journal_id}")}
    else
      {:noreply, put_flash(socket, :error, "Invalid journal selection.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto w-full max-w-6xl space-y-6">
        <div class="border-b border-base-300 pb-5">
          <p class="text-sm font-semibold uppercase tracking-[0.16em] text-primary">
            Editorial Workspace
          </p>
          <h1 class="mt-2 text-3xl font-semibold tracking-tight">
            Editor Dashboard
          </h1>
          <p class="mt-2 text-sm text-base-content/70">
            Manage and review manuscript submissions assigned to your journal.
          </p>
        </div>

        <section class="rounded-xl border border-base-300 p-5">
          <form id="editor-journal-selector" phx-change="select_journal">
            <label for="journal_id" class="label font-medium">Select Journal</label>
            <select
              id="journal_id"
              name="journal_id"
              class="select select-bordered w-full max-w-md"
              value={@selected_journal_id}
            >
              <option :for={journal <- @journals} value={journal.journal_id}>
                {journal.path}
              </option>
            </select>
          </form>
        </section>

        <section class="space-y-4">
          <div class="flex items-center justify-between">
            <h2 class="text-xl font-semibold">Submissions</h2>
            <span class="badge badge-outline">
              {length(@submissions)} manuscripts
            </span>
          </div>

          <div :if={@submissions == []} class="rounded-xl border border-base-300 p-8 text-center">
            <.icon name="hero-document-text" class="mx-auto size-10 text-base-content/40" />
            <p class="mt-3 font-medium">No submissions available</p>
            <p class="mt-1 text-sm text-base-content/60">
              There are currently no submissions you can access in this journal.
            </p>
          </div>

          <div :if={@submissions != []} class="overflow-x-auto rounded-xl border border-base-300">
            <table class="table">
              <thead>
                <tr>
                  <th>Submission ID</th>
                  <th>Stage</th>
                  <th>Status</th>
                  <th>Date Submitted</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={submission <- @submissions}>
                  <td class="font-mono">{submission.submission_id}</td>
                  <td>{submission.stage_id}</td>
                  <td>{submission.status}</td>
                  <td>{submission.date_submitted}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
