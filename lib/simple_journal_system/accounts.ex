defmodule SimpleJournalSystem.Accounts do
  import Ecto.Query

  alias SimpleJournalSystem.Repo
  alias SimpleJournalSystem.Accounts.User
  alias SimpleJournalSystem.Accounts.UserToken
  alias SimpleJournalSystem.Accounts.UserGroup
  alias SimpleJournalSystem.Accounts.UserGroupSetting
  alias SimpleJournalSystem.Accounts.UserGroupStage
  alias SimpleJournalSystem.Accounts.UserUserGroup
  alias SimpleJournalSystem.Accounts.Roles
  alias SimpleJournalSystem.Accounts.Stages
  alias SimpleJournalSystem.Journals
  alias SimpleJournalSystem.Journals.Journal
  alias SimpleJournalSystem.Accounts.UserSetting
  alias SimpleJournalSystem.Audit

  ## Database getters

  @doc "Mengambil user berdasarkan id; error bila tidak ada."
  def get_user!(user_id), do: Repo.get!(User, user_id)

  # Diubah: mendukung login dengan email ATAU username
  def get_user_by_email(email) do
    get_user_by_email_or_username(email)
  end

  defp get_user_by_email_or_username(login) do
    query =
      from u in User,
        where: u.email == ^login or u.username == ^login,
        limit: 1

    Repo.one(query)
  end

  # Fungsi login utama – hanya mengizinkan user aktif
  def get_user_by_email_and_password(email, password) do
    user = get_user_by_email_or_username(email)

    if user && user.disabled == 0 && verify_password(password, user.hashed_password) do
      maybe_upgrade_hash(user, password)
      user
    else
      nil
    end
  end

  # Verifies password against hash. Supports:
  # - Bcrypt (current)
  # - OJS SHA1 legacy: sha1$salt$hash or plain SHA1
  defp verify_password(password, hashed) do
    cond do
      is_nil(hashed) or hashed == "" ->
        false

      String.starts_with?(hashed, "$2y$") ->
        normalized_hash = String.replace_prefix(hashed, "$2y$", "$2b$")
        Bcrypt.verify_pass(password, normalized_hash)

      String.starts_with?(hashed, "$2b$") or String.starts_with?(hashed, "$2a$") ->
        Bcrypt.verify_pass(password, hashed)

      String.contains?(hashed, "$") ->
        verify_sha1_legacy(password, hashed)

      true ->
        # Plain SHA1 (40 hex chars)
        :crypto.hash(:sha, password) |> Base.encode16(case: :lower) == hashed
    end
  end

  # Verifies OJS legacy SHA1 format: algorithm$salt$hash
  # Common formats:
  # - sha1$salt$hash
  # - sha256$salt$hash
  # - md5$salt$hash
  defp verify_sha1_legacy(password, hashed) do
    parts = String.split(hashed, "$", parts: 3)

    case parts do
      [algo, salt, hash] ->
        computed =
          case algo do
            "sha1" -> :crypto.hash(:sha, salt <> password)
            "sha256" -> :crypto.hash(:sha256, salt <> password)
            "md5" -> :crypto.hash(:md5, salt <> password)
            _ -> :crypto.hash(:sha, salt <> password)
          end

        Base.encode16(computed, case: :lower) == hash

      _ ->
        false
    end
  end

  # Upgrades legacy hash to Bcrypt on successful login.
  defp maybe_upgrade_hash(user, password) do
    hashed = user.hashed_password

    if hashed && !String.starts_with?(hashed, "$2b$") and !String.starts_with?(hashed, "$2a$") and
         !String.starts_with?(hashed, "$2y$") do
      new_hash = Bcrypt.hash_pwd_salt(password)
      user |> Ecto.Changeset.change(hashed_password: new_hash) |> Repo.update()
      :ok
    else
      :ok
    end
  end

  # Fungsi lain tetap seperti bawaan Phoenix (tidak diubah)
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)

    case Repo.one(query) do
      {user, inserted_at} when user.disabled == 0 ->
        {
          Repo.preload(user, user_user_groups: :user_group),
          inserted_at
        }

      _ ->
        nil
    end
  end

  def list_user_groups_for_user(user) do
    UserUserGroup
    |> where(user_id: ^user.user_id)
    |> join(:inner, [uug], ug in UserGroup, on: uug.user_group_id == ug.user_group_id)
    |> select([_uug, ug], ug)
    |> Repo.all()
  end

  ## Session token management (tetap pakai UserToken jika ada)
  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  def delete_user_session_token(token) do
    Repo.delete_all(UserToken.by_token_and_context_query(token, "session"))
    :ok
  end

  ## Registration (tetap ada, tapi kita bisa nonaktifkan route-nya)
  def register_user(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  def change_user_registration(%User{} = user, attrs) do
    User.registration_changeset(user, attrs)
  end

  ## Registrasi lengkap seperti OJS (profil, negara, role, minat)

  @reader_role 1_048_576
  @reviewer_role 4096
  @author_role 65_536

  @doc "Changeset form registrasi OJS (tanpa menyimpan)."
  def change_user_profile_registration(%User{} = user, attrs) do
    User.profile_registration_changeset(user, attrs)
  end

  @doc """
  Mendaftarkan user dengan data lengkap seperti OJS: nama, afiliasi, negara
  (`user_settings` dan `users.country`), role Reader/Reviewer yang dipilih
  (`user_user_groups`, hanya grup yang membuka pendaftaran mandiri), dan minat
  reviewer (`user_interests`). Semua disimpan dalam satu transaksi.

  `group_ids` adalah daftar `user_group_id` yang dicentang. Grup yang tidak
  boleh didaftari sendiri diabaikan.
  """
  def register_user_with_profile(attrs, group_ids \\ []) do
    changeset = User.profile_registration_changeset(%User{}, attrs)

    Repo.transaction(fn ->
      with {:ok, user} <- Repo.insert(changeset) do
        save_profile_settings(user, changeset)
        enroll_self_registration(user, group_ids)
        save_interests(user, Ecto.Changeset.get_field(changeset, :interests))
        user
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  # Nama dan afiliasi disimpan pada bahasa UI (en) dan bahasa utama situs,
  # seperti OJS.
  defp save_profile_settings(user, changeset) do
    locales = Enum.uniq(["en", site_primary_locale()])

    values = [
      {"givenName", Ecto.Changeset.get_field(changeset, :given_name)},
      {"familyName", Ecto.Changeset.get_field(changeset, :family_name)},
      {"affiliation", Ecto.Changeset.get_field(changeset, :affiliation)}
    ]

    rows =
      for {name, value} <- values, value not in [nil, ""], locale <- locales do
        %{user_id: user.user_id, locale: locale, setting_name: name, setting_value: value}
      end

    if rows != [], do: Repo.insert_all("user_settings", rows)
  end

  defp site_primary_locale do
    Repo.one(from s in "site", select: s.primary_locale, limit: 1) || "en"
  end

  defp enroll_self_registration(user, group_ids) do
    allowed =
      MapSet.new(self_registration_options() |> Enum.flat_map(& &1.groups) |> Enum.map(& &1.id))

    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    rows =
      group_ids
      |> Enum.filter(&MapSet.member?(allowed, &1))
      |> Enum.uniq()
      |> Enum.map(&%{user_group_id: &1, user_id: user.user_id, date_start: now})

    if rows != [], do: Repo.insert_all("user_user_groups", rows)
  end

  @doc """
  Jurnal aktif beserta grup Reader/Reviewer yang boleh didaftari sendiri
  (`user_groups.permit_self_registration = 1`), untuk pilihan role di form
  registrasi: `[%{journal_id, path, name, groups: [%{id, role_id, label}]}]`.
  """
  def self_registration_options do
    rows =
      Repo.all(
        from ug in "user_groups",
          join: j in "journals",
          on: j.journal_id == ug.context_id,
          where:
            j.enabled == 1 and ug.permit_self_registration == 1 and
              ug.role_id in ^[@reader_role, @reviewer_role, @author_role],
          order_by: [asc: j.seq, asc: j.journal_id, asc: ug.role_id, asc: ug.user_group_id],
          select: %{
            id: ug.user_group_id,
            role_id: ug.role_id,
            journal_id: j.journal_id,
            path: j.path,
            locale: j.primary_locale
          }
      )

    names = group_names(Enum.map(rows, & &1.id))

    rows
    |> Enum.group_by(& &1.journal_id)
    |> Enum.sort_by(fn {journal_id, _} -> journal_id end)
    |> Enum.map(fn {journal_id, groups} ->
      first = hd(groups)

      %{
        journal_id: journal_id,
        path: first.path,
        name:
          SimpleJournalSystem.Journals.get_journal_name(%SimpleJournalSystem.Journals.Journal{
            journal_id: journal_id,
            path: first.path,
            primary_locale: first.locale
          }),
        groups:
          Enum.map(groups, fn g ->
            %{
              id: g.id,
              role_id: g.role_id,
              label: Map.get(names, g.id) || default_role_label(g.role_id)
            }
          end)
      }
    end)
  end

  defp default_role_label(@reader_role), do: "Reader"
  defp default_role_label(@reviewer_role), do: "Reviewer"
  defp default_role_label(@author_role), do: "Author"

  defp group_names([]), do: %{}

  defp group_names(ids) do
    Repo.all(
      from s in "user_group_settings",
        where: s.user_group_id in ^ids and s.setting_name == "name" and s.locale == "en",
        select: {s.user_group_id, s.setting_value}
    )
    |> Map.new()
  end

  # Minat reviewer: kosakata terkontrol `interest` (situs), seperti OJS.
  defp save_interests(_user, interests) when interests in [nil, ""], do: :ok

  defp save_interests(user, interests) do
    names =
      interests
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    if names != [] do
      vocab_id = interest_vocab_id()

      Enum.each(names, fn name ->
        entry_id = interest_entry_id(vocab_id, name)

        Repo.insert_all("user_interests", [
          %{user_id: user.user_id, controlled_vocab_entry_id: entry_id}
        ])
      end)
    end

    :ok
  end

  defp interest_vocab_id do
    query =
      from v in "controlled_vocabs",
        where: v.symbolic == "interest" and v.assoc_type == 0 and v.assoc_id == 0,
        select: v.controlled_vocab_id,
        limit: 1

    case Repo.one(query) do
      nil ->
        {_, [%{controlled_vocab_id: id}]} =
          Repo.insert_all(
            "controlled_vocabs",
            [%{symbolic: "interest", assoc_type: 0, assoc_id: 0}],
            returning: [:controlled_vocab_id]
          )

        id

      id ->
        id
    end
  end

  defp interest_entry_id(vocab_id, name) do
    existing =
      Repo.one(
        from e in "controlled_vocab_entries",
          join: s in "controlled_vocab_entry_settings",
          on: s.controlled_vocab_entry_id == e.controlled_vocab_entry_id,
          where:
            e.controlled_vocab_id == ^vocab_id and s.setting_name == "name" and s.locale == "" and
              s.setting_value == ^name,
          select: e.controlled_vocab_entry_id,
          limit: 1
      )

    existing ||
      with {_, [%{controlled_vocab_entry_id: id}]} <-
             Repo.insert_all(
               "controlled_vocab_entries",
               [%{controlled_vocab_id: vocab_id, seq: 0.0}],
               returning: [:controlled_vocab_entry_id]
             ) do
        Repo.insert_all("controlled_vocab_entry_settings", [
          %{controlled_vocab_entry_id: id, locale: "", setting_name: "name", setting_value: name}
        ])

        id
      end
  end

  ## Profil user (halaman Profile)

  @profile_setting_names ~w(givenName familyName preferredPublicName avatarInitials affiliation signature biography)

  @doc """
  Nilai profil user dari `user_settings` (bahasa "en" diutamakan) dan kolom `users`:
  `%{given_name, family_name, public_name, affiliation, biography, interests}`.
  """
  def profile_values(%User{} = user) do
    rows =
      Repo.all(
        from s in "user_settings",
          where: s.user_id == ^user.user_id and s.setting_name in ^@profile_setting_names,
          order_by: [asc: s.user_setting_id],
          select: {s.setting_name, s.locale, s.setting_value}
      )

    pick = fn name ->
      candidates = Enum.filter(rows, fn {n, _l, v} -> n == name and v not in [nil, ""] end)
      found = Enum.find(candidates, fn {_n, l, _v} -> l == "en" end) || List.first(candidates)
      if found, do: elem(found, 2), else: ""
    end

    %{
      given_name: pick.("givenName"),
      family_name: pick.("familyName"),
      public_name: pick.("preferredPublicName"),
      initials: pick.("avatarInitials"),
      signature: pick.("signature"),
      working_languages: working_languages(user.user_id),
      affiliation: pick.("affiliation"),
      biography: pick.("biography"),
      interests: user_interests_text(user.user_id)
    }
  end

  @doc "Menyimpan identitas (nama). `{:ok, :saved}` atau `{:error, %{kolom => pesan}}`."
  def update_profile_identity(%User{} = user, attrs) do
    given = attr(attrs, "given_name")

    if given == "" do
      {:error, %{given_name: "Enter your given name."}}
    else
      save_user_settings(user.user_id, %{
        "givenName" => given,
        "familyName" => attr(attrs, "family_name"),
        "preferredPublicName" => attr(attrs, "public_name"),
        "avatarInitials" => attrs |> attr("initials") |> String.slice(0, 2) |> String.upcase()
      })

      {:ok, :saved}
    end
  end

  @doc "Menyimpan kontak: afiliasi, telepon, alamat surat, dan negara (wajib)."
  def update_profile_contact(%User{} = user, attrs) do
    country = attr(attrs, "country")

    if not SimpleJournalSystem.Accounts.Countries.valid?(country) do
      {:error, %{country: "Select a country."}}
    else
      Repo.update_all(
        from(u in User, where: u.user_id == ^user.user_id),
        set: [
          phone: blank_to_nil(attr(attrs, "phone")),
          mailing_address: blank_to_nil(attr(attrs, "mailing_address")),
          country: country
        ]
      )

      save_user_settings(user.user_id, %{
        "affiliation" => attr(attrs, "affiliation"),
        "signature" => attr(attrs, "signature")
      })

      save_working_languages(user.user_id, Map.get(attrs, "languages", []))
      {:ok, :saved}
    end
  end

  @doc "Menyimpan profil publik: bio dan alamat situs pribadi (harus http/https)."
  def update_profile_public(%User{} = user, attrs) do
    url = attr(attrs, "url")

    if url != "" and not Regex.match?(~r{^https?://\S+$}, url) do
      {:error, %{url: "Enter a valid URL starting with http:// or https://."}}
    else
      Repo.update_all(from(u in User, where: u.user_id == ^user.user_id),
        set: [url: blank_to_nil(url)]
      )

      save_user_settings(user.user_id, %{"biography" => attr(attrs, "biography")})
      {:ok, :saved}
    end
  end

  @doc """
  Pilihan role yang boleh didaftari sendiri (Reader/Reviewer), dengan penanda
  `held?` untuk yang sudah dimiliki user: `[%{path, name, groups: [%{id, label, held?}]}]`.
  """
  def profile_role_options(%User{} = user) do
    held =
      MapSet.new(
        Repo.all(
          from uug in "user_user_groups",
            where: uug.user_id == ^user.user_id,
            select: uug.user_group_id
        )
      )

    Enum.map(self_registration_options(), fn journal ->
      %{
        journal
        | groups: Enum.map(journal.groups, &Map.put(&1, :held?, MapSet.member?(held, &1.id)))
      }
    end)
  end

  @doc """
  Menyimpan role Reader/Reviewer yang dicentang dan minat reviewer. Hanya grup yang
  boleh didaftari sendiri yang disentuh; role lain (Manager, dan seterusnya) tidak berubah.
  """
  def update_profile_roles(%User{} = user, selected_ids, interests) do
    allowed = self_registration_options() |> Enum.flat_map(& &1.groups) |> Enum.map(& &1.id)
    selected = selected_ids |> Enum.filter(&(&1 in allowed)) |> Enum.uniq()

    Repo.transaction(fn ->
      held =
        Repo.all(
          from uug in "user_user_groups",
            where: uug.user_id == ^user.user_id and uug.user_group_id in ^allowed,
            select: uug.user_group_id
        )

      remove = held -- selected
      add = selected -- held

      if remove != [] do
        Repo.delete_all(
          from uug in "user_user_groups",
            where: uug.user_id == ^user.user_id and uug.user_group_id in ^remove
        )
      end

      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

      rows = Enum.map(add, &%{user_group_id: &1, user_id: user.user_id, date_start: now})
      if rows != [], do: Repo.insert_all("user_user_groups", rows)

      Repo.delete_all(from ui in "user_interests", where: ui.user_id == ^user.user_id)
      save_interests(user, interests)
    end)

    {:ok, :saved}
  end

  # Minat reviewer user sebagai teks dipisah koma.
  defp user_interests_text(user_id) do
    Repo.all(
      from ui in "user_interests",
        join: s in "controlled_vocab_entry_settings",
        on: s.controlled_vocab_entry_id == ui.controlled_vocab_entry_id,
        where: ui.user_id == ^user_id and s.setting_name == "name",
        order_by: [asc: s.controlled_vocab_entry_id],
        select: s.setting_value
    )
    |> Enum.join(", ")
  end

  # Bahasa kerja disimpan satu baris tanpa locale, dipisah koma (mis. "en,id").
  defp working_languages(user_id) do
    value =
      Repo.one(
        from s in "user_settings",
          where: s.user_id == ^user_id and s.setting_name == "workingLanguages",
          select: s.setting_value,
          limit: 1
      )

    String.split(value || "", ",", trim: true)
  end

  defp save_working_languages(user_id, languages) do
    languages = languages |> List.wrap() |> Enum.filter(&(&1 in ["en", "id"]))

    Repo.delete_all(
      from s in "user_settings",
        where: s.user_id == ^user_id and s.setting_name == "workingLanguages"
    )

    if languages != [] do
      Repo.insert_all("user_settings", [
        %{
          user_id: user_id,
          locale: "",
          setting_name: "workingLanguages",
          setting_value: Enum.join(languages, ",")
        }
      ])
    end

    :ok
  end

  # Mengganti nilai pengaturan user di bahasa UI (en) dan bahasa utama situs.
  # Nilai kosong menghapus pengaturan tersebut.
  defp save_user_settings(user_id, values) do
    locales = Enum.uniq(["en", site_primary_locale()])
    names = Map.keys(values)

    Repo.delete_all(
      from s in "user_settings",
        where: s.user_id == ^user_id and s.setting_name in ^names and s.locale in ^locales
    )

    rows =
      for {name, value} <- values, value != "", locale <- locales do
        %{user_id: user_id, locale: locale, setting_name: name, setting_value: value}
      end

    if rows != [], do: Repo.insert_all("user_settings", rows)
    :ok
  end

  defp attr(attrs, key), do: attrs |> Map.get(key, "") |> to_string() |> String.trim()

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  ## Password updates
  def change_user_password(user, attrs, opts) do
    User.password_changeset(user, attrs, opts)
  end

  def update_user_password(user, password, attrs) do
    user
    |> User.password_changeset(attrs)
    |> User.validate_current_password(password)
    |> Repo.update()
    |> case do
      {:ok, user} ->
        # Semua sesi lama dicabut. Pemanggil menerbitkan satu sesi baru untuk perangkat ini.
        Repo.delete_all(
          from t in UserToken, where: t.user_id == ^user.user_id and t.context == "session"
        )

        {:ok, user}

      error ->
        error
    end
  end

  ## User Group CRUD (D)

  @doc """
  Lists all user groups for a journal.
  """
  def list_user_groups(journal_id) do
    Repo.all(
      from ug in UserGroup,
        where: ug.context_id == ^journal_id,
        order_by: ug.role_id
    )
    |> Repo.preload(:user_group_settings)
  end

  @doc """
  Gets a single user group by ID.
  """
  def get_user_group!(id), do: Repo.get!(UserGroup, id)

  @doc """
  Creates a user group for a journal.
  """
  def create_user_group(attrs) do
    %UserGroup{}
    |> UserGroup.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a user group.
  """
  def update_user_group(%UserGroup{} = group, attrs) do
    group
    |> UserGroup.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a user group. Prevents deletion if users are assigned.
  """
  def delete_user_group(%UserGroup{} = group) do
    count =
      Repo.one(
        from uug in UserUserGroup,
          where: uug.user_group_id == ^group.user_group_id,
          select: count(uug.user_group_id)
      )

    if count > 0 do
      {:error, :has_assigned_users}
    else
      Repo.delete(group)
    end
  end

  @doc """
  Sets a user group as default for a journal.
  """
  def set_default_group(journal_id, user_group_id) do
    Repo.transaction(fn ->
      from(g in UserGroup, where: g.context_id == ^journal_id)
      |> Repo.update_all(set: [is_default: 0])

      from(g in UserGroup, where: g.user_group_id == ^user_group_id)
      |> Repo.update_all(set: [is_default: 1])
    end)
  end

  ## User Group Settings (D)

  @doc """
  Gets localized settings for a user group.
  """
  def get_user_group_settings(user_group_id, locale \\ "en") do
    Repo.all(
      from ugs in UserGroupSetting,
        where: ugs.user_group_id == ^user_group_id and ugs.locale == ^locale
    )
  end

  @doc """
  Sets a localized setting for a user group.
  """
  def put_user_group_setting(user_group_id, setting_name, setting_value, locale \\ "en") do
    Repo.transaction(fn ->
      existing =
        Repo.one(
          from ugs in UserGroupSetting,
            where:
              ugs.user_group_id == ^user_group_id and ugs.setting_name == ^setting_name and
                ugs.locale == ^locale
        )

      if existing do
        existing |> Ecto.Changeset.change(setting_value: setting_value) |> Repo.update()
      else
        Repo.insert(%UserGroupSetting{
          user_group_id: user_group_id,
          setting_name: setting_name,
          setting_value: setting_value,
          locale: locale
        })
      end
    end)
  end

  ## Stage Assignment (F)

  @doc """
  Sets stages accessible by a user group in a journal.
  """
  def set_stages(user_group_id, journal_id, stage_ids) do
    Repo.transaction(fn ->
      Repo.delete_all(
        from ugs in UserGroupStage,
          where: ugs.user_group_id == ^user_group_id and ugs.context_id == ^journal_id
      )

      Enum.each(stage_ids, fn stage_id ->
        if Stages.valid?(stage_id) do
          Repo.insert!(%UserGroupStage{
            user_group_id: user_group_id,
            context_id: journal_id,
            stage_id: stage_id
          })
        end
      end)
    end)

    {:ok, :stages_updated}
  end

  @doc """
  Gets stages assigned to a user group.
  """
  def stages_for_group(user_group_id) do
    Repo.all(
      from ugs in UserGroupStage,
        where: ugs.user_group_id == ^user_group_id,
        select: ugs.stage_id
    )
  end

  @doc """
  Gets stages assigned to a user group for a specific journal.
  """
  def stages_for_group_in_journal(user_group_id, journal_id) do
    Repo.all(
      from ugs in UserGroupStage,
        where: ugs.user_group_id == ^user_group_id and ugs.context_id == ^journal_id,
        select: ugs.stage_id
    )
  end

  ## User Settings EAV (C)

  @doc """
  Gets a user setting value.
  """
  def get_setting(user, key, locale \\ "en") do
    Repo.one(
      from us in UserSetting,
        where: us.user_id == ^user.user_id and us.setting_name == ^key and us.locale == ^locale,
        select: us.setting_value
    )
  end

  @doc """
  Gets a user setting value with fallback locale.
  """
  def get_setting(user, key, locale, fallback_locale) do
    get_setting(user, key, locale) || get_setting(user, key, fallback_locale)
  end

  @doc """
  Sets a user setting value (upsert).
  """
  def put_setting(user, key, value, locale \\ "en") do
    Repo.transaction(fn ->
      existing =
        Repo.one(
          from us in UserSetting,
            where:
              us.user_id == ^user.user_id and us.setting_name == ^key and us.locale == ^locale
        )

      if existing do
        existing |> Ecto.Changeset.change(setting_value: value) |> Repo.update()
      else
        Repo.insert(%UserSetting{
          user_id: user.user_id,
          setting_name: key,
          setting_value: value,
          locale: locale
        })
      end
    end)
  end

  @doc """
  Gets all settings for a user as a map.
  """
  def get_all_settings(user, locale \\ "en") do
    Repo.all(
      from us in UserSetting,
        where: us.user_id == ^user.user_id and us.locale == ^locale,
        select: {us.setting_name, us.setting_value}
    )
    |> Enum.into(%{})
  end

  @doc """
  Returns user profile map from settings.
  """
  def get_profile(user, locale \\ "en") do
    settings = get_all_settings(user, locale)

    %{
      given_name: settings["givenName"] || settings["firstName"],
      family_name: settings["familyName"] || settings["lastName"],
      affiliation: settings["affiliation"],
      orcid: settings["orcid"],
      country: settings["country"] || user.country,
      email: user.email,
      username: user.username,
      url: user.url,
      phone: user.phone,
      mailing_address: user.mailing_address,
      billing_address: user.billing_address,
      biography: settings["biography"],
      locale: settings["locale"] || locale
    }
  end

  @doc """
  Updates user profile from attrs (uses put_setting for EAV fields).
  """
  def update_profile(user, attrs) do
    eav_fields = [
      "givenName",
      "familyName",
      "affiliation",
      "orcid",
      "country",
      "biography",
      "locale"
    ]

    Repo.transaction(fn ->
      Enum.each(eav_fields, fn field ->
        if Map.has_key?(attrs, field) do
          put_setting(user, field, attrs[field])
        end
      end)

      # Update direct fields on users table
      direct_fields =
        Map.take(attrs, [
          "email",
          "username",
          "url",
          "phone",
          "mailing_address",
          "billing_address"
        ])

      if direct_fields != %{} do
        user
        |> User.changeset(direct_fields)
        |> Repo.update()
      end
    end)
  end

  @doc """
  Suspends a user account (soft disable).
  """
  def suspend_user(user, reason) do
    user |> Ecto.Changeset.change(disabled: 1, disabled_reason: reason) |> Repo.update()
  end

  @doc """
  Activates a suspended user account.
  """
  def activate_user(user) do
    user |> Ecto.Changeset.change(disabled: 0, disabled_reason: nil) |> Repo.update()
  end

  ## User Role Assignment (E)

  @doc """
  Enrolls a user into a user group (role).
  """
  def enroll_user(user_id, user_group_id, changed_by_id) do
    case do_enroll_user(user_id, user_group_id, changed_by_id) do
      {:ok, result} -> result
      other -> other
    end
  end

  defp do_enroll_user(user_id, user_group_id, changed_by_id) do
    Repo.transaction(fn ->
      _user = Repo.get!(User, user_id)
      group = Repo.get!(UserGroup, user_group_id)

      # Check if already enrolled
      existing =
        Repo.one(
          from uug in UserUserGroup,
            where: uug.user_id == ^user_id and uug.user_group_id == ^user_group_id
        )

      if existing do
        {:error, :already_enrolled}
      else
        Repo.insert!(%UserUserGroup{
          user_id: user_id,
          user_group_id: user_group_id,
          date_start: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
        })

        # Audit log
        Audit.log_enroll(user_id, changed_by_id, user_group_id, group.context_id)
        {:ok, :enrolled}
      end
    end)
  end

  @doc """
  Unenrolls a user from a user group (role).
  """
  def unenroll_user(user_id, user_group_id, changed_by_id) do
    case do_unenroll_user(user_id, user_group_id, changed_by_id) do
      {:ok, result} -> result
      other -> other
    end
  end

  defp do_unenroll_user(user_id, user_group_id, changed_by_id) do
    Repo.transaction(fn ->
      group = Repo.get!(UserGroup, user_group_id)

      {deleted, _} =
        Repo.delete_all(
          from uug in UserUserGroup,
            where: uug.user_id == ^user_id and uug.user_group_id == ^user_group_id
        )

      if deleted > 0 do
        # Audit log
        Audit.log_unenroll(user_id, changed_by_id, user_group_id, group.context_id)
        {:ok, :unenrolled}
      else
        {:error, :not_enrolled}
      end
    end)
  end

  @doc """
  Lists all roles for a user across all journals.
  Returns list of %{journal_id:, journal_path:, role_id:, role_name:, group_id:, is_default:}
  """
  def list_user_roles(user_id) do
    Repo.all(
      from uug in UserUserGroup,
        join: ug in UserGroup,
        on: uug.user_group_id == ug.user_group_id,
        join: j in Journal,
        on: ug.context_id == j.journal_id,
        where: uug.user_id == ^user_id,
        select: %{
          journal_id: j.journal_id,
          journal_path: j.path,
          role_id: ug.role_id,
          group_id: ug.user_group_id,
          is_default: ug.is_default == 1,
          date_start: uug.date_start,
          date_end: uug.date_end
        }
    )
    |> Enum.map(fn r ->
      Map.put(r, :role_name, Roles.name(r.role_id))
    end)
  end

  @doc """
  Lists user roles for a specific journal.
  """
  def list_user_roles_in_journal(user_id, journal_id) do
    Repo.all(
      from uug in UserUserGroup,
        join: ug in UserGroup,
        on: uug.user_group_id == ug.user_group_id,
        where: uug.user_id == ^user_id and ug.context_id == ^journal_id,
        select: %{
          role_id: ug.role_id,
          group_id: ug.user_group_id,
          is_default: ug.is_default == 1,
          date_start: uug.date_start,
          date_end: uug.date_end
        }
    )
    |> Enum.map(fn r ->
      Map.put(r, :role_name, Roles.name(r.role_id))
    end)
  end

  @doc """
  Bulk enrolls multiple users into a user group.
  """
  def bulk_enroll(user_ids, user_group_id, changed_by_id) do
    Repo.transaction(fn ->
      _group = Repo.get!(UserGroup, user_group_id)

      results =
        Enum.map(user_ids, fn user_id ->
          case enroll_user(user_id, user_group_id, changed_by_id) do
            {:ok, _} -> {:ok, user_id}
            {:error, :already_enrolled} -> {:skipped, user_id}
            error -> error
          end
        end)

      results
    end)
  end

  ## Admin Users (I)

  @doc """
  Lists all users with search and filter.
  """
  def list_users(filters \\ %{}) do
    query =
      User
      |> where([u], not is_nil(u.user_id))
      |> order_by([u], desc: u.date_registered)

    query =
      if filters[:search] do
        search = "%#{filters[:search]}%"

        from u in query,
          where: ilike(u.email, ^search) or ilike(u.username, ^search)
      else
        query
      end

    query =
      if filters[:role_id] || filters[:journal_id] do
        # Subquery supaya user dengan beberapa grup yang cocok hanya muncul sekali.
        matching =
          from uug in UserUserGroup,
            join: ug in UserGroup,
            on: ug.user_group_id == uug.user_group_id,
            select: uug.user_id

        matching =
          if filters[:role_id],
            do: from([_uug, ug] in matching, where: ug.role_id == ^filters[:role_id]),
            else: matching

        matching =
          if filters[:journal_id],
            do: from([_uug, ug] in matching, where: ug.context_id == ^filters[:journal_id]),
            else: matching

        from u in query, where: u.user_id in subquery(matching)
      else
        query
      end

    query =
      if filters[:disabled] != nil do
        from u in query, where: u.disabled == ^disabled_value(filters[:disabled])
      else
        query
      end

    page = filters[:page] || 1
    per_page = filters[:per_page] || 25

    {results, total} = Repo.paginate(query, page: page, page_size: per_page)

    %{
      users: results,
      total: total,
      page: page,
      per_page: per_page,
      total_pages: div(total + per_page - 1, per_page)
    }
  end

  # Kolom `disabled` berupa angka 0/1; filter boleh true/false atau "true"/"1".
  defp disabled_value(value) when value in [true, 1, "true", "1"], do: 1
  defp disabled_value(_value), do: 0

  @doc """
  Gets a user with all their roles across journals.
  """
  def get_user_with_roles(user_id) do
    user = Repo.get!(User, user_id)
    roles = list_user_roles(user_id)
    journals = Journals.list_user_journals(user_id)

    %{
      user: user,
      roles: roles,
      journals: journals
    }
  end

  @doc """
  Updates user roles (enroll/unenroll).
  """
  def update_user_roles(user_id, role_changes, changed_by_id) do
    Repo.transaction(fn ->
      current_roles = list_user_roles(user_id)
      current_group_ids = Enum.map(current_roles, & &1.group_id)

      # Roles to add
      to_add = role_changes[:add] || []

      Enum.each(to_add, fn group_id ->
        unless group_id in current_group_ids do
          enroll_user(user_id, group_id, changed_by_id)
        end
      end)

      # Roles to remove
      to_remove = role_changes[:remove] || []

      Enum.each(to_remove, fn group_id ->
        if group_id in current_group_ids do
          unenroll_user(user_id, group_id, changed_by_id)
        end
      end)

      list_user_roles(user_id)
    end)
  end

  @doc """
  Approves a user account (enables it).
  """
  def approve_user(user_id, changed_by_id) do
    Repo.transaction(fn ->
      user =
        Repo.get!(User, user_id)
        |> Ecto.Changeset.change(disabled: 0, disabled_reason: nil)
        |> Repo.update!()

      Audit.log_approve(user_id, changed_by_id)
      user
    end)
  end

  @doc """
  Rejects/disables a user account.
  """
  def reject_user(user_id, reason, changed_by_id) do
    Repo.transaction(fn ->
      user =
        Repo.get!(User, user_id)
        |> Ecto.Changeset.change(disabled: 1, disabled_reason: reason)
        |> Repo.update!()

      Audit.log_reject(user_id, changed_by_id, reason)
      user
    end)
  end

  @doc """
  Exports users to CSV format.
  """
  def export_users_csv(filters \\ %{}) do
    %{users: results} = list_users(Map.merge(Map.new(filters), %{page: 1, per_page: 10000}))

    headers = [
      "User ID",
      "Username",
      "Email",
      "Disabled",
      "Disabled Reason",
      "Date Registered",
      "Roles",
      "Journals"
    ]

    rows =
      Enum.map(results, fn user ->
        roles = list_user_roles(user.user_id)
        journals = Journals.list_user_journals(user.user_id)
        role_str = Enum.map_join(roles, ", ", fn r -> "#{r.role_name} (#{r.journal_path})" end)
        journal_str = Enum.map_join(journals, ", ", fn j -> j.path end)

        disabled_str = if user.disabled == 1, do: "Yes", else: "No"

        [
          user.user_id,
          user.username,
          user.email,
          disabled_str,
          user.disabled_reason || "",
          user.date_registered,
          role_str,
          journal_str
        ]
      end)

    [headers | rows]
    |> Enum.map(fn row -> Enum.map_join(row, ",", &csv_field/1) end)
    |> Enum.join("\n")
  end

  # Nilai CSV: kutip bila ada koma, kutip, atau baris baru; nilai yang diawali
  # = + - @ diberi tanda ' di depan supaya tidak dijalankan sebagai rumus di Excel.
  defp csv_field(value) do
    text = to_string(value || "")

    text =
      if String.starts_with?(text, ["=", "+", "-", "@", "\t", "\r"]), do: "'" <> text, else: text

    if String.contains?(text, [",", "\"", "\n", "\r"]) do
      "\"" <> String.replace(text, "\"", "\"\"") <> "\""
    else
      text
    end
  end
end
