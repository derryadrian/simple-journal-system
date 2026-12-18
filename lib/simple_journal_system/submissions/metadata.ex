defmodule SimpleJournalSystem.Submissions.Metadata do
  @moduledoc """
  Editor memperbaiki metadata naskah yang sudah dikirim (judul, abstrak) dari
  halaman workflow, seperti tab Publication di OJS. Kontributor diubah lewat
  `SimpleJournalSystem.Submissions.Contributors`; modul ini hanya mengatur
  kapan perubahan itu boleh dilakukan.

  Perubahan hanya boleh selama naskah sudah dikirim (bukan draft), masih aktif
  (status queued) dan belum diterbitkan atau dijadwalkan.
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Submissions.Publication
  alias SimpleJournalSystem.Submissions.PublicationSetting
  alias SimpleJournalSystem.Submissions.Submission

  @assoc_submission 1_048_585
  # SUBMISSION_LOG_METADATA_UPDATE
  @event_metadata_update 268_435_458

  @doc "Apakah metadata naskah ini boleh diubah editor sekarang."
  def editable?(%Submission{status: 1, submission_progress: progress, current_publication_id: id})
      when not is_nil(id) and progress in [nil, ""],
      do: true

  def editable?(_submission), do: false

  @doc """
  Menyimpan judul dan abstrak. `{:ok, publication}` atau galat `:closed`,
  `:title_required`.
  """
  def update(%Submission{} = submission, editor, attrs) do
    title = attrs |> Map.get("title", "") |> to_string() |> String.trim()
    abstract = attrs |> Map.get("abstract", "") |> to_string() |> String.trim()

    cond do
      not editable?(submission) -> {:error, :closed}
      title == "" -> {:error, :title_required}
      true -> save(submission, editor, title, abstract)
    end
  end

  defp save(submission, editor, title, abstract) do
    publication = Repo.get!(Publication, submission.current_publication_id)
    now = NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)

    Repo.transaction(fn ->
      Enum.each([{"title", title}, {"abstract", abstract}], fn {name, value} ->
        locale = submission.locale || ""

        setting =
          Repo.get_by(PublicationSetting,
            publication_id: publication.publication_id,
            locale: locale,
            setting_name: name
          )

        changeset =
          PublicationSetting.changeset(setting || %PublicationSetting{}, %{
            publication_id: publication.publication_id,
            locale: locale,
            setting_name: name,
            setting_value: value
          })

        case Repo.insert_or_update(changeset) do
          {:ok, _} -> :ok
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)

      Repo.insert_all("event_log", [
        %{
          assoc_type: @assoc_submission,
          assoc_id: submission.submission_id,
          user_id: editor && editor.user_id,
          date_logged: now,
          event_type: @event_metadata_update,
          message: "submission.event.general.metadataUpdated",
          is_translated: 0
        }
      ])

      publication |> Ecto.Changeset.change(last_modified: now) |> Repo.update!()
    end)
  end
end
