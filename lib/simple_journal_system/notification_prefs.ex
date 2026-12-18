defmodule SimpleJournalSystem.NotificationPrefs do
  @moduledoc """
  Pilihan notifikasi per user (tab Notifications di profil). Disimpan di
  `notification_subscription_settings`, seperti OJS: satu baris
  `blocked_notification` untuk peristiwa yang dimatikan, dan satu baris
  `blocked_emailed_notification` untuk peristiwa yang tetap tampil tetapi tidak
  dikirim lewat email. Bawaannya semua peristiwa aktif dan dikirim lewat email.

  Beda dengan OJS: `setting_value` berisi kunci peristiwa dalam teks (mis.
  `"article_submitted"`), bukan kode angka notifikasi OJS, dan `context_id`
  dikosongkan (pilihan berlaku untuk semua jurnal).
  """

  import Ecto.Query, warn: false

  alias SimpleJournalSystem.Repo

  @table "notification_subscription_settings"
  @blocked "blocked_notification"
  @blocked_email "blocked_emailed_notification"

  @events [
    %{
      key: "announcement_created",
      group: "Public Announcements",
      title: "A new announcement has been created."
    },
    %{
      key: "issue_published",
      group: "Public Announcements",
      title: "An issue has been published."
    },
    %{
      key: "issue_open_access",
      group: "Public Announcements",
      title: "An issue has been made open access."
    },
    %{
      key: "article_submitted",
      group: "Submission Events",
      title: "A new article has been submitted."
    },
    %{
      key: "editor_assignment_needed",
      group: "Submission Events",
      title: "A new article has been submitted to which an editor needs to be assigned."
    },
    %{key: "discussion_added", group: "Submission Events", title: "Discussion added."},
    %{key: "discussion_activity", group: "Submission Events", title: "Discussion activity."},
    %{
      key: "review_comment",
      group: "Reviewing Events",
      title: "A reviewer has commented on a submission."
    },
    %{key: "weekly_tasks", group: "Editors", title: "Weekly email of outstanding tasks."}
  ]

  @doc "Daftar peristiwa: `[%{key, group, title}]`."
  def events, do: @events

  @doc "Pilihan user: `%{key => %{enabled?, email?}}` untuk semua peristiwa."
  def get(user_id) do
    rows =
      Repo.all(
        from s in @table,
          where:
            s.user_id == ^user_id and s.setting_name in [@blocked, @blocked_email] and
              s.setting_value in ^keys(),
          select: {s.setting_name, s.setting_value}
      )

    blocked = for {@blocked, key} <- rows, into: MapSet.new(), do: key
    no_email = for {@blocked_email, key} <- rows, into: MapSet.new(), do: key

    Map.new(@events, fn %{key: key} ->
      enabled? = not MapSet.member?(blocked, key)
      {key, %{enabled?: enabled?, email?: enabled? and not MapSet.member?(no_email, key)}}
    end)
  end

  @doc """
  Menyimpan pilihan dari form. `params` berbentuk
  `%{"article_submitted" => %{"enabled" => "on", "no_email" => "on"}, ...}`.
  Peristiwa yang tidak dicentang `enabled` dianggap dimatikan.
  """
  def save(user_id, params) when is_map(params) do
    rows =
      Enum.flat_map(@events, fn %{key: key} ->
        p = if is_map(params[key]), do: params[key], else: %{}

        cond do
          not checked?(p["enabled"]) -> [row(user_id, @blocked, key)]
          checked?(p["no_email"]) -> [row(user_id, @blocked_email, key)]
          true -> []
        end
      end)

    {:ok, _} =
      Repo.transaction(fn ->
        Repo.delete_all(
          from s in @table,
            where:
              s.user_id == ^user_id and s.setting_name in [@blocked, @blocked_email] and
                s.setting_value in ^keys()
        )

        if rows != [], do: Repo.insert_all(@table, rows)
      end)

    :ok
  end

  def save(_user_id, _params), do: :ok

  @doc "Menyaring penerima (`%{user_id: ...}`) yang masih mau menerima email untuk peristiwa ini."
  def subscribed(recipients, event_key) do
    ids = Enum.map(recipients, & &1.user_id)

    opted_out =
      Repo.all(
        from s in @table,
          where:
            s.user_id in ^ids and s.setting_name in [@blocked, @blocked_email] and
              s.setting_value == ^event_key,
          select: s.user_id
      )
      |> MapSet.new()

    Enum.reject(recipients, &MapSet.member?(opted_out, &1.user_id))
  end

  defp keys, do: Enum.map(@events, & &1.key)
  defp checked?(value), do: value in ["on", "1", "true", true]

  defp row(user_id, name, key),
    do: %{
      user_id: user_id,
      context_id: nil,
      setting_name: name,
      setting_value: key,
      setting_type: "string"
    }
end
