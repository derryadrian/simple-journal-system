defmodule SimpleJournalSystemWeb.UserLive.Settings do
  use SimpleJournalSystemWeb, :live_view

  alias SimpleJournalSystem.Accounts
  alias SimpleJournalSystem.Accounts.Countries
  alias SimpleJournalSystem.Accounts.User
  alias SimpleJournalSystem.Submissions.Workflow

  @tabs [{"identity", "Identity"}, {"roles", "Roles"}, {"password", "Password"}]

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

        <div :if={@tab == "identity"} id="profile-identity" class="register-form">
          <div class="form-group">
            <label>Username</label>
            <input type="text" value={@user.username} readonly />
          </div>
          <div class="form-group">
            <label>Name</label>
            <input type="text" value={@display_name} readonly />
          </div>
          <div class="form-group">
            <label>Email</label>
            <input type="text" value={@user.email} readonly />
          </div>
          <div :if={@country} class="form-group">
            <label>Country</label>
            <input type="text" value={@country} readonly />
          </div>
        </div>

        <div :if={@tab == "roles"} id="profile-roles" class="register-form">
          <p :if={@roles == []} class="form-note">You have no roles in any journal yet.</p>
          <div :for={{path, names} <- @roles} class="form-group">
            <label>{path}</label>
            <p>{Enum.join(names, ", ")}</p>
          </div>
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
      |> assign(:user, user)
      |> assign(:display_name, Map.get(Workflow.display_names([user.user_id]), user.user_id))
      |> assign(:country, user.country && Countries.name(user.country))
      |> assign(:roles, role_names(user.user_id))
      |> assign(:current_email, user.email)
      |> assign(:password_form, to_form(changeset))
      |> assign(:trigger_submit, false)

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tab =
      if params["tab"] in ["identity", "roles", "password"], do: params["tab"], else: "identity"

    {:noreply, assign(socket, :tab, tab)}
  end

  # Role user per jurnal: `[{path_jurnal, ["Author", "Reviewer"]}]`.
  defp role_names(user_id) do
    user_id
    |> Accounts.list_user_roles()
    |> Enum.group_by(& &1.journal_path, & &1.role_name)
    |> Enum.map(fn {path, names} -> {path, Enum.uniq(names)} end)
    |> Enum.sort()
  end

  @impl true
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
end
