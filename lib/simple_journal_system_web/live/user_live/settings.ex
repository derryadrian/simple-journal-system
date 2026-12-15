defmodule SimpleJournalSystemWeb.UserLive.Settings do
  use SimpleJournalSystemWeb, :live_view

  alias SimpleJournalSystem.Accounts
  alias SimpleJournalSystem.Accounts.Countries
  alias SimpleJournalSystem.Accounts.User

  @tabs [
    {"identity", "Identity"},
    {"contact", "Contact"},
    {"roles", "Roles"},
    {"public", "Public"},
    {"password", "Password"}
  ]
  @tab_ids Enum.map(@tabs, &elem(&1, 0))

  @impl true
  def render(assigns) do
    ~H"""
    <div class="pf-wrap">
      <div class="pf-header">
        <h1 class="pf-title">Profile</h1>
      </div>

      <nav class="pf-tabs" aria-label="Profile sections">
        <.link
          :for={{id, label} <- @tabs}
          patch={~p"/users/settings?tab=#{id}"}
          class={["pf-tab", @tab == id && "is-active"]}
        >
          {label}
        </.link>
      </nav>

      <div class="pf-panel">
        <p :if={@notice} class="pf-notice" id="profile-notice">{@notice}</p>

        <form
          :if={@tab == "identity"}
          id="identity_form"
          class="pf-form"
          phx-submit="save_identity"
        >
          <div class="pf-field">
            <label class="pf-label" for="pf-username">Username</label>
            <input
              id="pf-username"
              type="text"
              class="pf-input pf-input-readonly"
              value={@user.username}
              readonly
            />
          </div>

          <div class="pf-field">
            <label class="pf-label">Name <span class="pf-required">*</span></label>
            <div class="pf-name-row">
              <div class="pf-name-col">
                <label class="pf-sublabel" for="pf-given_name">
                  Given Name <span class="pf-required">*</span>
                </label>
                <input
                  id="pf-given_name"
                  type="text"
                  class="pf-input"
                  name="profile[given_name]"
                  value={@values.given_name}
                />
                <p :if={@errors[:given_name]} class="pf-error">{@errors[:given_name]}</p>
              </div>
              <div class="pf-name-col">
                <label class="pf-sublabel" for="pf-family_name">Family Name</label>
                <input
                  id="pf-family_name"
                  type="text"
                  class="pf-input"
                  name="profile[family_name]"
                  value={@values.family_name}
                />
              </div>
            </div>
          </div>

          <.pf_text
            name="public_name"
            label="Preferred Public Name"
            value={@values.public_name}
            globe
          />
          <.pf_text
            name="initials"
            label="Preferred Avatar Initials"
            value={@values.initials}
            short
            maxlength="2"
          />

          <.pf_footer />
        </form>

        <form :if={@tab == "contact"} id="contact_form" class="pf-form" phx-submit="save_contact">
          <div class="pf-field">
            <label class="pf-label" for="pf-email">
              Email <span class="pf-required">*</span>
            </label>
            <input
              id="pf-email"
              type="email"
              class="pf-input pf-input-readonly"
              value={@user.email}
              readonly
            />
          </div>

          <div class="pf-field">
            <label class="pf-label" for="pf-signature">Signature</label>
            <div class="pf-rte">
              <textarea id="pf-signature" class="pf-rte-area" name="profile[signature]" rows="4">{@values.signature}</textarea>
            </div>
          </div>

          <.pf_text name="phone" label="Phone" value={@user.phone || ""} />
          <.pf_text name="affiliation" label="Affiliation" value={@values.affiliation} globe />

          <div class="pf-field">
            <label class="pf-label" for="pf-mailing_address">Mailing Address</label>
            <textarea
              id="pf-mailing_address"
              class="pf-input"
              name="profile[mailing_address]"
              rows="3"
            >{@user.mailing_address}</textarea>
          </div>

          <div class="pf-field">
            <label class="pf-label" for="pf-country">
              Country <span class="pf-required">*</span>
            </label>
            <select id="pf-country" class="pf-input pf-select" name="profile[country]">
              <option value="">— Select a country —</option>
              {Phoenix.HTML.Form.options_for_select(@countries, @user.country)}
            </select>
            <p :if={@errors[:country]} class="pf-error">{@errors[:country]}</p>
          </div>

          <div class="pf-field">
            <span class="pf-label">Working Languages</span>
            <div class="pf-check-group">
              <label :for={{code, name} <- [{"en", "English"}, {"id", "Indonesia"}]} class="pf-check">
                <input
                  type="checkbox"
                  name="profile[languages][]"
                  value={code}
                  checked={code in @values.working_languages}
                /> <span>{name}</span>
              </label>
            </div>
          </div>

          <.pf_footer />
        </form>

        <form :if={@tab == "roles"} id="roles_form" class="pf-form" phx-submit="save_roles">
          <div class="pf-field">
            <span class="pf-label">User Roles</span>
            <p :if={@role_options == []} class="pf-help">
              No journal accepts self-registration for additional roles.
            </p>
            <div class="pf-role-group">
              <div :for={j <- @role_options} class="pf-role-card" id={"profile-journal-#{j.path}"}>
                <div class="pf-role-name">{j.name}</div>
                <div class="pf-check-group pf-check-group-inline">
                  <label :for={g <- j.groups} class="pf-check">
                    <input type="checkbox" name={"groups[#{g.id}]"} value="true" checked={g.held?} />
                    <span>{g.label}</span>
                  </label>
                </div>
              </div>
            </div>
          </div>

          <.pf_text
            name="interests"
            label="Reviewing interests"
            value={@values.interests}
            placeholder="e.g. peer review, methodology"
          />

          <.pf_footer />
        </form>

        <form :if={@tab == "public"} id="public_form" class="pf-form" phx-submit="save_public">
          <div class="pf-field">
            <label class="pf-label" for="pf-biography">
              Bio Statement <span class="pf-muted">(e.g., department and rank)</span>
            </label>
            <div class="pf-rte">
              <textarea id="pf-biography" class="pf-rte-area" name="profile[biography]" rows="5">{@values.biography}</textarea>
            </div>
          </div>

          <.pf_text
            name="url"
            label="Homepage URL"
            value={@user.url || ""}
            placeholder="https://"
            error={@errors[:url]}
          />

          <.pf_footer />
        </form>

        <.form
          :if={@tab == "password"}
          for={@password_form}
          id="password_form"
          class="pf-form"
          action={~p"/users/update-password"}
          method="post"
          phx-change="validate_password"
          phx-submit="update_password"
          phx-trigger-action={@trigger_submit}
        >
          <p class="pf-instruction">
            Enter your current and new passwords below to change the password for your account.
          </p>
          <input type="hidden" name={@password_form[:email].name} value={@current_email} />
          <.profile_field
            field={@password_form[:current_password]}
            label="Current password"
            autocomplete="current-password"
            required
          />
          <.profile_field
            field={@password_form[:password]}
            label="New password"
            autocomplete="new-password"
            required
            help="The password must be at least 6 characters."
          />
          <.profile_field
            field={@password_form[:password_confirmation]}
            label="Repeat new password"
            autocomplete="new-password"
          />

          <.pf_footer cancel>Save Password</.pf_footer>
        </.form>
      </div>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  attr :error, :string, default: nil
  attr :globe, :boolean, default: false
  attr :short, :boolean, default: false
  attr :maxlength, :string, default: nil
  attr :placeholder, :string, default: nil

  # Kolom teks gaya anjay; nilainya dikirim sebagai `profile[nama]`.
  defp pf_text(assigns) do
    ~H"""
    <div class="pf-field">
      <label class="pf-label" for={"pf-#{@name}"}>{@label}</label>
      <div class="pf-input-wrap">
        <input
          type="text"
          id={"pf-#{@name}"}
          name={"profile[#{@name}]"}
          value={@value}
          maxlength={@maxlength}
          placeholder={@placeholder}
          class={["pf-input", @globe && "pf-input-with-icon", @short && "pf-input-short"]}
        />
        <span :if={@globe} class="pf-input-icon" aria-hidden="true">
          <svg
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            stroke-width="2"
            stroke-linecap="round"
            stroke-linejoin="round"
          >
            <circle cx="12" cy="12" r="10"></circle>
            <line x1="2" y1="12" x2="22" y2="12"></line>
            <path d="M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z">
            </path>
          </svg>
        </span>
      </div>
      <p :if={@error} class="pf-error">{@error}</p>
    </div>
    """
  end

  attr :cancel, :boolean, default: false
  slot :inner_block

  # Bagian bawah form: pernyataan privasi, penanda wajib isi, tombol simpan.
  defp pf_footer(assigns) do
    ~H"""
    <p class="pf-privacy">
      Your data is stored in accordance with our <a href="/">privacy statement</a>.
    </p>
    <div class="pf-callout">
      Required fields are marked with an asterisk: <span class="pf-required">*</span>
    </div>
    <div class="pf-actions">
      <.link :if={@cancel} patch={~p"/users/settings?tab=identity"} class="pf-btn-cancel">
        Cancel
      </.link>
      <button type="submit" class="pf-btn-save">
        {if @inner_block == [], do: "Save", else: render_slot(@inner_block)}
      </button>
    </div>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :autocomplete, :string, default: nil
  attr :required, :boolean, default: false
  attr :help, :string, default: nil

  defp profile_field(assigns) do
    errors =
      if Phoenix.Component.used_input?(assigns.field),
        do: Enum.map(assigns.field.errors, &translate_error/1),
        else: []

    assigns = assign(assigns, :errors, errors)

    ~H"""
    <div class="pf-field">
      <label class="pf-label" for={@field.id}>{@label}</label>
      <input
        type="password"
        class="pf-input"
        name={@field.name}
        id={@field.id}
        autocomplete={@autocomplete}
        required={@required}
      />
      <p :if={@help} class="pf-help">{@help}</p>
      <p :for={msg <- @errors} class="pf-error">{msg}</p>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket =
      socket
      |> assign(:tabs, @tabs)
      |> assign(:tab, "identity")
      |> assign(:countries, Countries.options())
      |> assign(:notice, nil)
      |> assign(:errors, %{})
      |> assign(:current_email, user.email)
      |> assign(:password_form, to_form(changeset))
      |> assign(:trigger_submit, false)
      |> load_profile(user)

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tab = if params["tab"] in @tab_ids, do: params["tab"], else: "identity"
    {:noreply, assign(socket, tab: tab, notice: nil, errors: %{})}
  end

  # Data profil terbaru dari database (setelah simpan, tampilan ikut diperbarui).
  defp load_profile(socket, user) do
    user = Accounts.get_user!(user.user_id)

    socket
    |> assign(:user, user)
    |> assign(:values, Accounts.profile_values(user))
    |> assign(:role_options, Accounts.profile_role_options(user))
  end

  @impl true
  def handle_event("save_identity", %{"profile" => attrs}, socket) do
    save(socket, Accounts.update_profile_identity(socket.assigns.user, attrs), "Profile saved.")
  end

  def handle_event("save_contact", %{"profile" => attrs}, socket) do
    save(socket, Accounts.update_profile_contact(socket.assigns.user, attrs), "Contact saved.")
  end

  def handle_event("save_public", %{"profile" => attrs}, socket) do
    save(
      socket,
      Accounts.update_profile_public(socket.assigns.user, attrs),
      "Public profile saved."
    )
  end

  def handle_event("save_roles", params, socket) do
    ids =
      params
      |> Map.get("groups", %{})
      |> Enum.flat_map(fn {id, _} ->
        case Integer.parse(id) do
          {n, ""} -> [n]
          _ -> []
        end
      end)

    interests = get_in(params, ["profile", "interests"]) || ""

    save(
      socket,
      Accounts.update_profile_roles(socket.assigns.user, ids, interests),
      "Roles saved."
    )
  end

  def handle_event("validate_password", %{"user" => user_params}, socket) do
    form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: form)}
  end

  def handle_event("update_password", %{"user" => user_params}, socket) do
    user = socket.assigns.current_scope.user

    changeset =
      user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> User.validate_current_password(user_params["current_password"])

    case Ecto.Changeset.apply_action(changeset, :update) do
      {:ok, _user} ->
        {:noreply, assign(socket, trigger_submit: true)}

      {:error, changeset} ->
        {:noreply, assign(socket, password_form: to_form(changeset))}
    end
  end

  defp save(socket, {:ok, _}, message) do
    {:noreply,
     socket
     |> load_profile(socket.assigns.user)
     |> assign(notice: message, errors: %{})}
  end

  defp save(socket, {:error, errors}, _message) do
    {:noreply, assign(socket, notice: nil, errors: errors)}
  end
end
