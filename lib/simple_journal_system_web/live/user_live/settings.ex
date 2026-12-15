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
    <div class="content-wrapper">
      <div class="content-inner">
        <div class="breadcrumb">
          <a href="/">Home</a> / <span>Profile</span>
        </div>

        <h1 class="form-title">Profile</h1>
        <p class="form-note">Signed in as <strong>{@current_email}</strong></p>

        <nav class="ojs-submission-tabs" aria-label="Profile sections">
          <.link
            :for={{id, label} <- @tabs}
            patch={~p"/users/settings?tab=#{id}"}
            class={if @tab == id, do: "active"}
          >
            {label}
          </.link>
        </nav>

        <p :if={@notice} class="form-note" id="profile-notice">{@notice}</p>

        <div :if={@tab == "identity"} id="profile-identity" class="register-form">
          <form id="identity_form" phx-submit="save_identity">
            <div class="form-group">
              <label for="profile_username">Username</label>
              <input type="text" id="profile_username" value={@user.username} readonly />
            </div>
            <.text_field
              name="given_name"
              label="Given Name *"
              value={@values.given_name}
              error={@errors[:given_name]}
            />
            <.text_field name="family_name" label="Family Name" value={@values.family_name} />
            <.text_field
              name="public_name"
              label="Preferred Public Name"
              value={@values.public_name}
            />
            <div class="form-footer">
              <button type="submit" class="btn btn-primary">Save</button>
            </div>
          </form>
        </div>

        <div :if={@tab == "contact"} id="profile-contact" class="register-form">
          <form id="contact_form" phx-submit="save_contact">
            <div class="form-group">
              <label for="profile_email">Email</label>
              <input type="text" id="profile_email" value={@user.email} readonly />
            </div>
            <.text_field name="phone" label="Phone" value={@user.phone || ""} />
            <.text_field name="affiliation" label="Affiliation" value={@values.affiliation} />
            <div class="form-group">
              <label for="profile_mailing_address">Mailing Address</label>
              <textarea id="profile_mailing_address" name="profile[mailing_address]" rows="3">{@user.mailing_address}</textarea>
            </div>
            <div class="form-group">
              <label for="profile_country">Country *</label>
              <select id="profile_country" name="profile[country]">
                <option value=""></option>
                {Phoenix.HTML.Form.options_for_select(@countries, @user.country)}
              </select>
              <p :if={@errors[:country]} class="form-error">{@errors[:country]}</p>
            </div>
            <div class="form-footer">
              <button type="submit" class="btn btn-primary">Save</button>
            </div>
          </form>
        </div>

        <div :if={@tab == "roles"} id="profile-roles" class="register-form">
          <form id="roles_form" phx-submit="save_roles">
            <p :if={@role_options == []} class="form-note">
              No journal accepts self-registration for additional roles.
            </p>
            <div
              :for={j <- @role_options}
              class="form-group"
              id={"profile-journal-#{j.path}"}
            >
              <label>{j.name}</label>
              <label :for={g <- j.groups}>
                <input type="checkbox" name={"groups[#{g.id}]"} value="true" checked={g.held?} />
                {g.label}
              </label>
            </div>
            <.text_field name="interests" label="Reviewing interests" value={@values.interests} />
            <div class="form-footer">
              <button type="submit" class="btn btn-primary">Save</button>
            </div>
          </form>
        </div>

        <div :if={@tab == "public"} id="profile-public" class="register-form">
          <form id="public_form" phx-submit="save_public">
            <div class="form-group">
              <label for="profile_biography">Bio Statement (e.g., department and rank)</label>
              <textarea id="profile_biography" name="profile[biography]" rows="5">{@values.biography}</textarea>
            </div>
            <.text_field
              name="url"
              label="Homepage URL"
              value={@user.url || ""}
              error={@errors[:url]}
            />
            <div class="form-footer">
              <button type="submit" class="btn btn-primary">Save</button>
            </div>
          </form>
        </div>

        <div :if={@tab == "password"} class="register-form">
          <.form
            for={@password_form}
            id="password_form"
            action={~p"/users/update-password"}
            method="post"
            phx-change="validate_password"
            phx-submit="update_password"
            phx-trigger-action={@trigger_submit}
          >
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
            />
            <.profile_field
              field={@password_form[:password_confirmation]}
              label="Confirm new password"
              autocomplete="new-password"
            />
            <div class="form-footer">
              <button type="submit" phx-disable-with="Saving..." class="btn btn-primary">
                Save Password
              </button>
            </div>
          </.form>
        </div>
      </div>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  attr :error, :string, default: nil

  # Kolom teks sederhana; nilainya dikirim sebagai `profile[nama]`.
  defp text_field(assigns) do
    ~H"""
    <div class="form-group">
      <label for={"profile_#{@name}"}>{@label}</label>
      <input type="text" id={"profile_#{@name}"} name={"profile[#{@name}]"} value={@value} />
      <p :if={@error} class="form-error">{@error}</p>
    </div>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :autocomplete, :string, default: nil
  attr :required, :boolean, default: false

  defp profile_field(assigns) do
    errors =
      if Phoenix.Component.used_input?(assigns.field),
        do: Enum.map(assigns.field.errors, &translate_error/1),
        else: []

    assigns = assign(assigns, :errors, errors)

    ~H"""
    <div class="form-group">
      <label for={@field.id}>{@label}{if @required, do: " *"}</label>
      <input
        type="password"
        name={@field.name}
        id={@field.id}
        autocomplete={@autocomplete}
        required={@required}
      />
      <p :for={msg <- @errors} class="form-error">{msg}</p>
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
