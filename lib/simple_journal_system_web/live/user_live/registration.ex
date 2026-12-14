defmodule SimpleJournalSystemWeb.UserLive.Registration do
  use SimpleJournalSystemWeb, :live_view

  alias SimpleJournalSystem.Accounts
  alias SimpleJournalSystem.Accounts.Countries
  alias SimpleJournalSystem.Accounts.User

  @impl true
  def mount(_params, _session, socket) do
    if socket.assigns[:current_scope] && socket.assigns.current_scope.user do
      {:ok, redirect(socket, to: ~p"/")}
    else
      changeset = Accounts.change_user_profile_registration(%User{}, %{})
      form = to_form(changeset, as: "user")

      {:ok,
       assign(socket,
         form: form,
         trigger_submit: false,
         countries: Countries.options(),
         journal_options: Accounts.self_registration_options(),
         selected_groups: MapSet.new()
       )}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="content-wrapper">
      <div class="content-inner">
        <div class="breadcrumb">
          <a href="/">Home</a> / <span>Register</span>
        </div>

        <div class="register-form">
          <h1 class="form-title">Register</h1>

          <p class="form-note">Required fields are marked with an asterisk: *</p>

          <.form
            :let={f}
            for={@form}
            id="registration_form"
            phx-submit="save"
            phx-change="validate"
          >
            <div id="registration-profile">
              <h2 class="section-title">Profile</h2>

              <.form_field field={f[:given_name]} label="Given Name" required />
              <.form_field field={f[:family_name]} label="Family Name" />
              <.form_field field={f[:affiliation]} label="Affiliation" required />
              <.form_field
                field={f[:country]}
                label="Country"
                type="select"
                options={@countries}
                required
              />
            </div>

            <div id="registration-login">
              <h2 class="section-title">Login</h2>

              <.form_field field={f[:email]} label="Email" type="email" required />
              <.form_field field={f[:username]} label="Username" required />
              <.form_field field={f[:password]} label="Password" type="password" required />
              <.form_field
                field={f[:password_confirmation]}
                label="Repeat Password"
                type="password"
                required
              />
            </div>

            <div :if={@journal_options != []} id="registration-roles">
              <h2 class="section-title">Register with journals</h2>
              <p class="form-note">Select the roles you would like to have in each journal.</p>

              <div :for={j <- @journal_options} class="form-group" id={"register-journal-#{j.path}"}>
                <label>{j.name}</label>
                <label :for={g <- j.groups}>
                  <input
                    type="checkbox"
                    name={"groups[#{g.id}]"}
                    value="true"
                    checked={MapSet.member?(@selected_groups, g.id)}
                  /> {g.label}
                </label>
              </div>
            </div>

            <div id="registration-interests">
              <.form_field
                field={f[:interests]}
                label="If you would like to be contacted to review submissions, please enter your reviewing interests"
              />
            </div>

            <div class="form-footer">
              <button type="submit" phx-disable-with="Registering..." class="btn btn-primary">
                Register
              </button>
              <.link href={~p"/users/log-in"} class="btn btn-secondary">Login</.link>
            </div>
          </.form>
        </div>
      </div>
    </div>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :options, :list, default: []
  attr :required, :boolean, default: false

  # Kolom form bergaya OJS (`.form-group`); pesan error tampil setelah kolom disentuh.
  defp form_field(assigns) do
    errors =
      if Phoenix.Component.used_input?(assigns.field),
        do: Enum.map(assigns.field.errors, &translate_error/1),
        else: []

    assigns = assign(assigns, :errors, errors)

    ~H"""
    <div class="form-group">
      <label for={@field.id}>{@label}{if @required, do: " *"}</label>
      <select :if={@type == "select"} name={@field.name} id={@field.id} required={@required}>
        <option value=""></option>
        {Phoenix.HTML.Form.options_for_select(@options, @field.value)}
      </select>
      <input
        :if={@type != "select"}
        type={@type}
        name={@field.name}
        id={@field.id}
        value={if @type != "password", do: Phoenix.HTML.Form.normalize_value(@type, @field.value)}
        required={@required}
      />
      <p :for={msg <- @errors} class="form-error">{msg}</p>
    </div>
    """
  end

  @impl true
  def handle_event("save", %{"user" => user_params} = params, socket) do
    groups = selected_group_ids(params)

    case Accounts.register_user_with_profile(user_params, MapSet.to_list(groups)) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> put_flash(:info, "Akun berhasil dibuat. Silakan login.")
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, %Ecto.Changeset{} = changeset} ->
        form = to_form(changeset, as: "user")
        {:noreply, assign(socket, form: form, selected_groups: groups)}
    end
  end

  @impl true
  def handle_event("validate", %{"user" => user_params} = params, socket) do
    changeset =
      %User{}
      |> Accounts.change_user_profile_registration(user_params)
      |> Map.put(:action, :validate)

    form = to_form(changeset, as: "user")
    {:noreply, assign(socket, form: form, selected_groups: selected_group_ids(params))}
  end

  # Checkbox role: `groups[ID] = "true"` untuk yang dicentang.
  defp selected_group_ids(params) do
    params
    |> Map.get("groups", %{})
    |> Enum.flat_map(fn {id, _} ->
      case Integer.parse(id) do
        {n, ""} -> [n]
        _ -> []
      end
    end)
    |> MapSet.new()
  end
end
