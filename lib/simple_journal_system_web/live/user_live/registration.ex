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
    <div class="min-h-screen bg-white flex flex-col justify-between font-sans text-gray-800">
      <!-- Header / Navbar OJS -->
      <.ojs_header current_scope={@current_scope} />
      <!-- Main Content Area -->
      <main class="flex-grow max-w-5xl w-full mx-auto px-6 py-8">
        <div class="bg-white border-x border-gray-200 min-h-[600px] p-8">
          <!-- Breadcrumb Navigation -->
          <nav class="text-sm text-gray-600 mb-6 flex items-center space-x-2">
            <.link href={~p"/"} class="text-[#1b629b] hover:underline font-medium">Home</.link>
            <span class="text-gray-400">/</span> <span class="text-gray-500">Register</span>
          </nav>
          <!-- Title & Subtitle -->
          <h1 class="text-3xl font-bold text-gray-900 mb-2">Register</h1>

          <p class="text-sm text-gray-700 mb-6">
            Required fields are marked with an asterisk: <span class="text-red-600 font-bold">*</span>
          </p>
          <!-- Registration Form -->
          <.form
            :let={f}
            for={@form}
            id="registration_form"
            phx-submit="save"
            phx-change="validate"
            class="max-w-xl space-y-6"
          >
            <!-- SECTION 1: Profile -->
            <div class="space-y-4 pt-4" id="registration-profile">
              <h2 class="text-xl font-bold text-gray-900 border-b border-gray-200 pb-2">
                Profile
              </h2>
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Given Name <span class="text-red-600">*</span>
                </label>

                <.input
                  field={f[:given_name]}
                  type="text"
                  required
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Family Name
                </label>

                <.input
                  field={f[:family_name]}
                  type="text"
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Affiliation <span class="text-red-600">*</span>
                </label>

                <.input
                  field={f[:affiliation]}
                  type="text"
                  required
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
              <!-- Country -->
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Country <span class="text-red-600">*</span>
                </label>

                <.input
                  field={f[:country]}
                  type="select"
                  options={@countries}
                  prompt=""
                  required
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
            </div>
            <!-- SECTION 2: Login Details -->
            <div class="space-y-4 pt-4" id="registration-login">
              <h2 class="text-xl font-bold text-gray-900 border-b border-gray-200 pb-2">
                Login
              </h2>
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Email <span class="text-red-600">*</span>
                </label>

                <.input
                  field={f[:email]}
                  type="email"
                  required
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Username <span class="text-red-600">*</span>
                </label>

                <.input
                  field={f[:username]}
                  type="text"
                  required
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Password <span class="text-red-600">*</span>
                </label>

                <.input
                  field={f[:password]}
                  type="password"
                  required
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
              <div>
                <label class="block text-sm font-medium text-gray-800 mb-1">
                  Repeat Password <span class="text-red-600">*</span>
                </label>

                <.input
                  field={f[:password_confirmation]}
                  type="password"
                  required
                  class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
                />
              </div>
            </div>
            <!-- SECTION 3: Journals and roles -->
            <div :if={@journal_options != []} class="space-y-4 pt-4" id="registration-roles">
              <h2 class="text-xl font-bold text-gray-900 border-b border-gray-200 pb-2">
                Register with journals
              </h2>

              <p class="text-sm text-gray-700">
                Select the roles you would like to have in each journal.
              </p>

              <div :for={j <- @journal_options} class="space-y-1" id={"register-journal-#{j.path}"}>
                <p class="text-sm font-semibold text-gray-900">{j.name}</p>

                <label
                  :for={g <- j.groups}
                  class="flex items-center gap-2 text-sm text-gray-800"
                >
                  <input
                    type="checkbox"
                    name={"groups[#{g.id}]"}
                    value="true"
                    checked={MapSet.member?(@selected_groups, g.id)}
                  /> {g.label}
                </label>
              </div>
            </div>
            <!-- Reviewer interests -->
            <div class="space-y-2 pt-4" id="registration-interests">
              <label class="block text-sm font-medium text-gray-800 mb-1">
                If you would like to be contacted to review submissions, please enter your reviewing interests
              </label>

              <.input
                field={f[:interests]}
                type="text"
                class="w-full max-w-md px-3 py-1.5 border border-gray-400 rounded-sm text-sm focus:outline-none focus:border-[#1b629b] bg-white text-gray-900"
              />
            </div>
            <!-- Submit Button -->
            <div class="pt-4">
              <button
                type="submit"
                phx-disable-with="Registering..."
                class="px-6 py-2 bg-[#e0e0e0] hover:bg-[#d0d0d0] text-gray-900 font-semibold text-sm rounded border border-gray-400 shadow-sm transition-colors cursor-pointer"
              >
                Register
              </button>
            </div>
          </.form>
        </div>
      </main>
      <!-- Footer Section -->
      <.ojs_footer />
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
