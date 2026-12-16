defmodule SimpleJournalSystemWeb.OjsIssueHTML do
  @moduledoc """
  Template halaman pengelolaan issue.
  """

  use SimpleJournalSystemWeb, :html

  embed_templates "ojs_issue_html/*"

  def short_date(nil), do: "—"
  def short_date(%NaiveDateTime{} = dt), do: dt |> NaiveDateTime.to_date() |> Date.to_iso8601()

  @doc "Nama issue seperti di anjay: `Vol. 3, No. 1 (2026)`, sesuai kotak tampil."
  def volume_label(issue) do
    [
      issue.show_volume == 1 && issue.volume && "Vol. #{issue.volume}",
      issue.show_number == 1 && issue.number && "No. #{issue.number}",
      issue.show_year == 1 && issue.year && "(#{issue.year})"
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
    |> String.replace(", (", " (")
    |> case do
      "" -> "Issue #{issue.issue_id}"
      label -> label
    end
  end

  defp date_value(nil), do: ""
  defp date_value(%NaiveDateTime{} = dt), do: dt |> NaiveDateTime.to_date() |> Date.to_iso8601()

  attr :item, :any, default: nil, doc: "satu elemen `Issues.list/1`; `nil` untuk issue baru"
  attr :uid, :string, required: true, doc: "pembeda id elemen antar panel"
  attr :journal_path, :string, required: true

  # Isian issue yang dipakai bersama oleh panel Create Issue dan Issue Data.
  defp issue_fields(assigns) do
    item = assigns.item
    issue = item && item.issue

    assigns =
      assign(assigns,
        date: date_value(issue && issue.date_published),
        volume: issue && issue.volume,
        number: issue && issue.number,
        year: issue && issue.year,
        title: item && item.title,
        description: item && item.description,
        cover: item && item.cover,
        url_path: issue && issue.url_path,
        show_volume: is_nil(issue) or issue.show_volume == 1,
        show_number: is_nil(issue) or issue.show_number == 1,
        show_year: is_nil(issue) or issue.show_year == 1,
        show_title: is_nil(issue) or issue.show_title == 1
      )

    ~H"""
    <section class="ci-section">
      <h3 class="ci-section-title">Date Published</h3>
      <p class="ci-hint">
        If left empty, the date will be set automatically when the issue is published.
      </p>
      <input name="issue[date_published]" type="date" value={@date} class="ci-input" />
    </section>

    <section class="ci-section">
      <div class="ci-grid-3">
        <div class="ci-field">
          <label class="ci-label">Volume</label>
          <input name="issue[volume]" type="text" value={@volume} placeholder="3" class="ci-input" />
        </div>
        <div class="ci-field">
          <label class="ci-label">Number</label>
          <input name="issue[number]" type="text" value={@number} placeholder="2" class="ci-input" />
        </div>
        <div class="ci-field">
          <label class="ci-label">Year</label>
          <input name="issue[year]" type="text" value={@year} placeholder="2026" class="ci-input" />
        </div>
      </div>
    </section>

    <section class="ci-section">
      <h3 class="ci-section-title">Title</h3>
      <input
        name="issue[title]"
        type="text"
        value={@title}
        placeholder="e.g. Volume 3, Number 2"
        class="ci-input"
      />
      <input type="hidden" name="issue[advanced]" value="1" />
      <div class="ci-checks">
        <label class="ci-check">
          <input type="checkbox" name="issue[show_volume]" value="true" checked={@show_volume} />
          Volume
        </label>
        <label class="ci-check">
          <input type="checkbox" name="issue[show_number]" value="true" checked={@show_number} />
          Number
        </label>
        <label class="ci-check">
          <input type="checkbox" name="issue[show_year]" value="true" checked={@show_year} /> Year
        </label>
        <label class="ci-check">
          <input type="checkbox" name="issue[show_title]" value="true" checked={@show_title} /> Title
        </label>
      </div>
    </section>

    <section class="ci-section">
      <h3 class="ci-section-title">Description</h3>
      <div class="enr-richtext-wrapper">
        <div class="enr-toolbar">
          <button type="button" data-cmd="bold" class="enr-toolbar-btn" title="Bold"><b>B</b></button>
          <button type="button" data-cmd="italic" class="enr-toolbar-btn" title="Italic">
            <i>I</i>
          </button>
          <button type="button" data-cmd="underline" class="enr-toolbar-btn" title="Underline">
            <u>U</u>
          </button>
          <button
            type="button"
            data-cmd="insertUnorderedList"
            class="enr-toolbar-btn"
            title="Bulleted list"
          >
            <svg
              width="15"
              height="15"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              stroke-width="2"
            >
              <line x1="9" y1="6" x2="20" y2="6"></line>
              <line x1="9" y1="12" x2="20" y2="12"></line>
              <line x1="9" y1="18" x2="20" y2="18"></line>
              <circle cx="4.5" cy="6" r="1.4" fill="currentColor"></circle>
              <circle cx="4.5" cy="12" r="1.4" fill="currentColor"></circle>
              <circle cx="4.5" cy="18" r="1.4" fill="currentColor"></circle>
            </svg>
          </button>
          <button type="button" data-cmd="createLink" class="enr-toolbar-btn" title="Insert/edit link">
            <svg
              width="15"
              height="15"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              stroke-width="2"
            >
              <path d="M10 13a5 5 0 0 0 7.07.07l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"></path>
              <path d="M14 11a5 5 0 0 0-7.07-.07l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"></path>
            </svg>
          </button>
        </div>
        <div
          id={"issue-description-editor-#{@uid}"}
          class="enr-richtext ci-richtext"
          data-target={"issue-description-#{@uid}"}
          contenteditable="true"
        >
          {Phoenix.HTML.raw(@description || "")}
        </div>
      </div>
      <input type="hidden" id={"issue-description-#{@uid}"} name="issue[description]" />
    </section>

    <section class="ci-section">
      <h3 class="ci-section-title">Cover Image</h3>
      <img
        :if={@cover}
        src={"/#{@journal_path}/dashboard/issues/#{@item.issue.issue_id}/cover"}
        alt="Current cover image"
        class="ci-cover-preview"
      />
      <div class="ci-cover-row">
        <div class="ojs-dropzone ci-dropzone" data-file-input={"issue-cover-input-#{@uid}"}>
          <svg
            class="ojs-dropzone-icon"
            width="34"
            height="34"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            stroke-width="1.6"
          >
            <rect x="3" y="3" width="18" height="18" rx="2"></rect>
            <circle cx="8.5" cy="8.5" r="1.5"></circle>
            <path d="M21 15l-5-5L5 21"></path>
          </svg>
          <div class="ojs-dropzone-text">
            <strong>Drag and drop</strong>
            a cover image here, or <span class="ci-dropzone-link">browse</span>
            your files
          </div>
          <div class="ojs-dropzone-hint">PNG or JPG, up to 2MB</div>
          <span class="ci-cover-name" data-file-name={"issue-cover-input-#{@uid}"}></span>
        </div>
        <button
          type="button"
          class="apd-btn-ok ci-upload-btn"
          data-file-pick={"issue-cover-input-#{@uid}"}
        >
          Upload File
        </button>
      </div>
      <input
        type="file"
        id={"issue-cover-input-#{@uid}"}
        name="issue[cover]"
        class="ojs-dropzone-input"
        accept="image/png,image/jpeg,image/gif,image/webp"
      />
    </section>

    <section class="ci-section">
      <h3 class="ci-section-title">URL Path</h3>
      <p class="ci-hint">An optional path to use in the URL instead of the ID.</p>
      <input
        name="issue[url_path]"
        type="text"
        value={@url_path}
        placeholder="e.g. vol-3-no-2"
        class="ci-input"
      />
    </section>
    """
  end
end
