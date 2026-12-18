defmodule SimpleJournalSystemWeb.Router do
  use SimpleJournalSystemWeb, :router

  import SimpleJournalSystemWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SimpleJournalSystemWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
    plug SimpleJournalSystemWeb.Plugs.JournalResolver
  end

  pipeline :ojs_browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SimpleJournalSystemWeb.OjsLayouts, :journal}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  pipeline :ojs_journal_guard do
    plug SimpleJournalSystemWeb.Plugs.OjsJournal
  end

  pipeline :rate_limit_login do
    plug SimpleJournalSystemWeb.Plugs.RateLimitLogin
  end

  pipeline :admin do
    plug :require_authenticated_user
    plug :require_admin
  end

  pipeline :author do
    plug :require_authenticated_user
    plug :require_author
  end

  pipeline :editor do
    plug :require_authenticated_user
    plug :require_editor
  end

  pipeline :reviewer do
    plug :require_authenticated_user
    plug :require_reviewer
  end

  pipeline :manager do
    plug :require_authenticated_user
    plug :require_manager
  end

  pipeline :assistant do
    plug :require_authenticated_user
    plug :require_assistant
  end

  pipeline :reader do
    plug :require_authenticated_user
    plug :require_reader
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", SimpleJournalSystemWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  scope "/admin", SimpleJournalSystemWeb do
    pipe_through [:browser, :admin]

    live_session :admin_users,
      on_mount: [{SimpleJournalSystemWeb.UserAuth, :require_admin}] do
      live "/users", AdminLive.UsersLive, :index
    end

    get "/users/export", AdminController, :export_users
  end

  # Menggunakan live_session untuk rute LiveView Author agar aman di level WebSocket
  scope "/author", SimpleJournalSystemWeb do
    pipe_through [:browser, :author]

    live_session :author_area,
      on_mount: [{SimpleJournalSystemWeb.UserAuth, :require_authenticated}] do
      live "/", AuthorLive, :index
    end
  end

  # Area Editor
  scope "/editor", SimpleJournalSystemWeb do
    pipe_through [:browser, :editor]

    live_session :editor_area,
      on_mount: [{SimpleJournalSystemWeb.UserAuth, :require_editor}] do
      live "/", EditorLive, :index
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", SimpleJournalSystemWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:simple_journal_system, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SimpleJournalSystemWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", SimpleJournalSystemWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{SimpleJournalSystemWeb.UserAuth, :require_authenticated}],
      root_layout: {SimpleJournalSystemWeb.OjsLayouts, :site} do
      live "/users/settings", UserLive.Settings, :edit
    end

    post "/users/update-password", UserSessionController, :update_password
    put "/users/notifications", UserNotificationController, :update
  end

  scope "/", SimpleJournalSystemWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{SimpleJournalSystemWeb.UserAuth, :mount_current_scope}],
      root_layout: {SimpleJournalSystemWeb.OjsLayouts, :site} do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
    end

    scope "/" do
      pipe_through [:rate_limit_login]
      post "/users/log-in", UserSessionController, :create
    end

    delete "/users/log-out", UserSessionController, :delete
  end

  # Journal switching routes
  scope "/", SimpleJournalSystemWeb do
    pipe_through [:browser, :require_authenticated_user]

    get "/journal/switch/:journal_id", JournalController, :switch
    get "/journal/list", JournalController, :list
  end

  # OJS pages ported from the anjay theme. This catch-all journal scope must
  # stay at the very bottom so it never shadows existing SJS routes.
  scope "/:journal_path", SimpleJournalSystemWeb do
    pipe_through [:ojs_browser, :ojs_journal_guard]

    get "/about/privacy", OjsJournalController, :privacy
    get "/about", OjsJournalController, :about
    get "/about/submissions", OjsJournalController, :submissions
    get "/about/editorialMasthead", OjsJournalController, :editorial_masthead
    get "/about/contact", OjsJournalController, :contact

    get "/issue/current", OjsPublicController, :current
    get "/issue/archive", OjsPublicController, :archive
    get "/search", OjsPublicController, :search
    get "/issue/view/:issue_id", OjsPublicController, :issue
    get "/article/view/:id", OjsPublicController, :article
    get "/article/download/:id/:galley_id", OjsPublicController, :download
    get "/", OjsPublicController, :home
  end

  # Dashboard OJS (wajib login).
  scope "/:journal_path", SimpleJournalSystemWeb do
    pipe_through [:ojs_browser, :ojs_journal_guard, :require_authenticated_user]

    get "/dashboard/mySubmissions", OjsDashboardController, :my_submissions
    get "/dashboard/editorial", OjsDashboardController, :editorial
    get "/dashboard/reviewAssignments", OjsReviewerController, :assignments

    post "/dashboard/mySubmissions/:id/revisions", OjsWorkflowController, :upload_revision

    delete "/dashboard/mySubmissions/:id/revisions/:file_id",
           OjsWorkflowController,
           :delete_revision

    get "/reviewer/submission/:review_id", OjsReviewerController, :show
    post "/reviewer/submission/:review_id/accept", OjsReviewerController, :accept
    post "/reviewer/submission/:review_id/decline", OjsReviewerController, :decline
    post "/reviewer/submission/:review_id/guidelines", OjsReviewerController, :guidelines
    post "/reviewer/submission/:review_id/submit", OjsReviewerController, :submit
    get "/reviewer/submission/:review_id/files/:file_id", OjsReviewerController, :download

    get "/workflow/access/:id", OjsWorkflowController, :access
    post "/dashboard/editorial/:id/participants", OjsWorkflowController, :assign
    post "/dashboard/editorial/:id/decisions", OjsWorkflowController, :decide
    post "/dashboard/editorial/:id/copyedits", OjsWorkflowController, :upload_copyedit
    post "/dashboard/editorial/:id/galleys", OjsWorkflowController, :add_galley
    delete "/dashboard/editorial/:id/galleys/:galley_id", OjsWorkflowController, :remove_galley
    post "/dashboard/editorial/:id/issue", OjsWorkflowController, :assign_issue
    post "/dashboard/editorial/:id/publish", OjsWorkflowController, :publish
    post "/dashboard/editorial/:id/discussions", OjsWorkflowController, :add_discussion

    post "/dashboard/editorial/:id/discussions/:query_id",
         OjsWorkflowController,
         :reply_discussion

    post "/dashboard/editorial/:id/unpublish", OjsWorkflowController, :unpublish
    post "/dashboard/editorial/:id/metadata", OjsWorkflowController, :update_metadata
    post "/dashboard/editorial/:id/contributors", OjsWorkflowController, :save_contributor

    delete "/dashboard/editorial/:id/contributors/:author_id",
           OjsWorkflowController,
           :delete_contributor

    put "/dashboard/editorial/:id/contributors/:author_id/primary",
        OjsWorkflowController,
        :primary_contributor

    get "/dashboard/settings", OjsSettingsController, :show
    put "/dashboard/settings", OjsSettingsController, :update

    get "/dashboard/issues", OjsIssueController, :index
    post "/dashboard/issues", OjsIssueController, :create
    post "/dashboard/issues/:issue_id/publish", OjsIssueController, :publish
    post "/dashboard/issues/:issue_id/unpublish", OjsIssueController, :unpublish
    get "/dashboard/issues/:issue_id/cover", OjsIssueController, :cover
    post "/dashboard/issues/:issue_id/update", OjsIssueController, :update
    post "/dashboard/issues/:issue_id/delete", OjsIssueController, :delete

    delete "/dashboard/editorial/:id/copyedits/:file_id",
           OjsWorkflowController,
           :delete_copyedit

    get "/dashboard/editorial/:id/files/:file_id", OjsWorkflowController, :download
    post "/dashboard/editorial/:id/reviewers", OjsWorkflowController, :add_reviewer

    delete "/dashboard/editorial/:id/reviewers/:review_id",
           OjsWorkflowController,
           :remove_reviewer

    post "/dashboard/editorial/:id/reviewers/:review_id/remind",
         OjsWorkflowController,
         :remind_reviewer

    delete "/dashboard/editorial/:id/participants/:assignment_id",
           OjsWorkflowController,
           :unassign

    get "/submission", OjsSubmissionController, :new
    post "/submission", OjsSubmissionController, :create
    get "/submission/wizard/:id", OjsSubmissionController, :wizard
    put "/submission/wizard/:id", OjsSubmissionController, :update
    post "/submission/wizard/:id/files", OjsSubmissionController, :upload_file
    delete "/submission/wizard/:id/files/:file_id", OjsSubmissionController, :delete_file
    post "/submission/wizard/:id/contributors", OjsSubmissionController, :save_contributor

    delete "/submission/wizard/:id/contributors/:author_id",
           OjsSubmissionController,
           :delete_contributor

    put "/submission/wizard/:id/contributors/:author_id/primary",
        OjsSubmissionController,
        :primary_contributor

    put "/submission/wizard/:id/editors", OjsSubmissionController, :save_editors
    post "/submission/wizard/:id/submit", OjsSubmissionController, :submit
    get "/submission/wizard/:id/complete", OjsSubmissionController, :complete
  end
end
