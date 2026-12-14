defmodule SimpleJournalSystemWeb.UserLive.Login do
  use SimpleJournalSystemWeb, :live_view

  @impl true
  def render(assigns) do
    ~H"""
    <div class="content-wrapper">
      <div class="content-inner">
        <div class="breadcrumb">
          <a href="/">Home</a> / <span>Login</span>
        </div>

        <div class="login-form">
          <h1 class="form-title">Login</h1>

          <p class="form-note">Required fields are marked with an asterisk: *</p>

          <.form
            :let={f}
            for={@form}
            id="login_form"
            action={~p"/users/log-in"}
            method="post"
            phx-trigger-action={@trigger_submit}
            phx-submit="submit_password"
          >
            <div class="form-group">
              <label for={f[:email].id}>Username or Email *</label>
              <input
                type="email"
                name={f[:email].name}
                id={f[:email].id}
                value={Phoenix.HTML.Form.normalize_value("email", f[:email].value)}
                autocomplete="username"
                required
              />
            </div>

            <div class="form-group">
              <label for={f[:password].id}>Password *</label>
              <input
                type="password"
                name={f[:password].name}
                id={f[:password].id}
                autocomplete="current-password"
                required
              />
            </div>

            <div class="form-group">
              <label for={f[:remember_me].id}>
                <input type="hidden" name={f[:remember_me].name} value="false" />
                <input
                  type="checkbox"
                  name={f[:remember_me].name}
                  id={f[:remember_me].id}
                  value="true"
                  checked={Phoenix.HTML.Form.normalize_value("checkbox", f[:remember_me].value)}
                /> Keep me logged in
              </label>
            </div>

            <div class="form-footer">
              <button type="submit" class="btn btn-primary">Login</button>
              <.link href={~p"/users/register"} class="btn btn-secondary">Register</.link>
            </div>
          </.form>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(
          socket.assigns,
          [
            :current_scope,
            Access.key(:user),
            Access.key(:email)
          ]
        )

    form =
      to_form(
        %{
          "email" => email
        },
        as: "user"
      )

    {:ok,
     assign(
       socket,
       form: form,
       trigger_submit: false
     )}
  end

  @impl true
  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end
end
