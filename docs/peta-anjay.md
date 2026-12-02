# Peta Isi `anjay/` untuk Migrasi ke `simple-journal-system/`

> Read-only. Tidak ada file yang diubah.

---

## 1. Teknologi yang Dipakai

| Aspek | Isi di `anjay/` | Implikasi ke `simple-journal-system/` |
|---|---|---|
| Framework | Phoenix **1.8.9**, Elixir `~> 1.17`, Bandit | Sama dengan SJS → kompatibel |
| LiveView | `phoenix_live_view ~> 1.2.0` | Ada, tapi **hanya 1 LiveView**: `SubmissionWizardLive` |
| Pola utama | **Controller + HEEx template** (`embed_templates`), bukan LiveView | SJS saat ini dominan LiveView; pola perlu disatukan |
| CSS | **CSS manual/plain**, `app.css` 285 KB, ±2.265 blok aturan, font Noto lokal | Bukan Tailwind utility; SJS pakai Tailwind v4 + daisyUI |
| Library CSS/UI | Dependensi `daisyui 5.5.20`, `heroicons`, Tailwind 4.3.0 **tidak dipakai sebagai utility** di template | Hampir semua styling berasal dari CSS custom |
| JS | Vanilla JS + LiveSocket. `app.js` (10 KB), `admin.js`, `dropdown.js`, `vendor/topbar.js`, `vendor/heroicons.js`. Banyak `<script>` inline di layout/template | SJS melarang `<script>` inline di template (harus jadi hook/app.js) |
| Database | **Tidak ada Ecto/Postgres**. Tidak ada `Repo`, schema, migration | SJS berbasis Ecto + skema OJS 3.5 |
| Penyimpanan data | **Agent in-memory**: `OjsLanding.User`, `Submission`, `ReviewerAssignment`, `Issue`; `Journal` hardcoded; `Stats` dummy deterministik | Harus diganti context/query SJS |
| Auth | Session manual (`current_user` = username), password **plaintext**, role atom (`:admin/:editor/:author/:reviewer`) | SJS pakai `phx.gen.auth` + bcrypt + `current_scope` + `user_groups` |
| Ukuran | 28 file controller/HTML (±4.477 baris) + 53 template HEEx (±10.398 baris) + 1 LiveView (~1.680 baris) | Migrasi UI besar, tetapi self-contained |

---

## 2. Daftar Halaman / Route / Template

Keterangan kolom **Data**: `Agent` = logika nyata tapi in-memory (bukan DB), `Dummy` = data statis/seed, `Statis` = form/tampilan tanpa proses simpan, `Live` = LiveView.

### A. Publik & Global

| # | Route | Handler | Template | Tahap | Data |
|---|---|---|---|---|---|
| 1 | `GET /` | `JournalController.index` | `journal_html/index.html.heex` | 10 | Dummy (`Journal.all/0` hardcoded) |
| 2 | `GET /journals/:id` | `JournalController.redirect_old_journal` | — (redirect) | 10 | Dummy |
| 3 | `GET/POST /login` | `SessionController.new/create` | `session_html/new.html.heex` | 1 | Agent (`User.verify_login`) |
| 4 | `GET /logout` | `SessionController.delete` | — | 1 | Agent/session |
| 5 | `GET/POST /register` | `RegistrationController.new/create` | `registration_html/new.html.heex` | 1 | Agent (`User.register`, role selalu `:author`) |
| 6 | `GET /dashboard` | `DashboardController.index` | redirect per role / `dashboard_html/index.html.heex` | 1 | Agent (`current_user.role`) |
| 7 | `GET /profile` | `ProfileController.index` | `profile_html/index.html.heex` | 1 | Agent (current user) |

### B. Author / Submission

| # | Route | Handler | Template | Tahap | Data |
|---|---|---|---|---|---|
| 8 | `GET /dashboard/mySubmissions` | `AuthorController.my_submissions` | `author_html/my_submissions.html.heex` | 2,6 | Agent (`Submission.get_by_author`) |
| 9 | `GET /submission/new`, `GET/POST /submission/wizard`, `POST /submission/create` | `AuthorController.new_submission/create_submission` | `author_html/new_submission.html.heex` | 2 | Agent (buat submission) |
| 10 | `GET/PUT /submission/wizard/:id` | `AuthorController.edit_submission/update_submission` | `author_html/edit_submission.html.heex` (1.331 baris) | 2,6 | Agent; upload file hanya JSON metadata |
| 11 | `GET /submission/wizard/:id/saved` | `AuthorController.saved_submission` | `author_html/saved_submission.html.heex` | 2 | Agent |
| 12 | `GET /submission/:id/workflow` | `AuthorController.author_workflow` | `editor_html/workflow.html.heex` (mode `:author`) | 2–9 | Agent (read-only) |
| 13 | `GET /submission/:id` | `AuthorController.show` | — (redirect ke wizard) | 2 | Agent |
| 14 | `GET/POST /submission/:id/details` | `AuthorController.details/save_details` | `author_html/details.html.heex` | 2 | Agent |
| 15 | `LIVE /submission/:id/wizard`, `/submission/:id/wizard/:step` | `SubmissionWizardLive` | `live/submission_wizard_live.html.heex` | 2,6 | Agent + `allow_upload`; LiveView |

### C. Editor

| # | Route | Handler | Template | Tahap | Data |
|---|---|---|---|---|---|
| 16 | `GET /dashboard/editorial` (`?currentViewId=`, `?workflowSubmissionId=`) | `EditorController.editorial` | `editor_html/editorial.html.heex` / `editor_html/workflow.html.heex` | 3–9 | Agent (`Submission.all`, `ReviewerAssignment`) |
| 17 | `GET /dashboard/editorial/activity/:id` | `EditorController.activity` | `editor_html/activity.html.heex` | 3–9 | Agent (log diturunkan dari data) |
| 18 | `POST /dashboard/editorial/:id/publication` | `save_publication` | — (redirect) | 3–5 | Agent (`Submission.update`) |
| 19 | `POST .../:id/send-to-review`, `request-revisions`, `accept`, `decline` | `EditorController.*` | — (redirect) | 3,5,6 | Agent (ubah `status`/`stage`) |
| 20 | `POST .../:id/assign-reviewer`, `POST /dashboard/editorial/assign-editor` | `assign_reviewer/assign_editor` | — (redirect) | 3 | Agent |
| 21 | `GET /dashboard/doiArticles` | `DoiArticleController.index` | `doi_article_html/index.html.heex` | 9 (DOI) | **Hardcoded dummy** |

### D. Reviewer & Produksi

| # | Route | Handler | Template | Tahap | Data |
|---|---|---|---|---|---|
| 22 | `GET /dashboard/reviewAssignments` | `ReviewerController.review_assignments` | `reviewer_html/review_assignments.html.heex` | 4 | Agent |
| 23 | `GET /review/:id` | `ReviewerController.review` | `reviewer_html/review.html.heex` (1.326 baris) | 4–9 | Agent (satu halaman multi-stage) |
| 24 | `POST /review/:id` | `submit_review` | — | 4,5 | Agent (status → copyediting) |
| 25 | `POST /review/:id/accept`, `/decline`, `/step`, `/go-back`, `/file`, `/discussion` | `ReviewerController.*` | — | 4 | Agent |
| 26 | `POST /review/:id/advance`, `/copyedit/:task`, `/proofread/:task` | `ReviewerController.*` | — | 7 | Agent |
| 27 | `POST /review/:id/galley` | `add_galley` | — | 8 | Agent (metadata galley saja) |
| 28 | `POST /review/:id/publish` | `publish` | — | 9 | Agent (status published, issue teks) |

### E. Admin

| # | Route | Handler | Template | Tahap | Data |
|---|---|---|---|---|---|
| 29 | `GET /admin`, `/admin/index` | `AdminController.index` | `admin_html/index.html.heex` | 1 | Statis |
| 30 | `GET /admin/contexts` | `contexts` | `admin_html/contexts.html.heex` | 1 | Dummy (`Journal.all`) |
| 31 | `GET /admin/settings` | `settings` | `admin_html/settings.html.heex` (505 baris) | 1 | Statis (14 panel, tanpa simpan) |
| 32 | `GET /admin/wizard/:id` | `wizard` | `admin_html/wizard.html.heex` | 1 | Statis |
| 33 | `GET /admin/systemInfo` | `system_info` | `admin_html/system_info.html.heex` | — | Statis |
| 34 | `GET /admin/phpinfo` | `php_info` | `admin_html/php_info.html.heex` | — | Statis |
| 35 | `GET /admin/jobs`, `/admin/failedJobs`, `/admin/failedJobDetails/:id` | `jobs/failed_jobs/failed_job_details` | `admin_html/jobs.html.heex`, `failed_jobs.html.heex`, `failed_job_details.html.heex` | — | Statis/dummy |
| 36 | `GET/POST /admin/createJournal` | `create_journal(_submit)` | `admin_html/create_journal.html.heex` | 1 | Statis (POST hanya flash) |
| 37 | `GET /admin/expireSessions`, `/clearTemplateCache`, `/clearDataCache` | redirect + flash | — | — | Statis |

### F. Konteks Jurnal (`/:journal_path/...`)

| # | Route | Handler | Template | Tahap | Data |
|---|---|---|---|---|---|
| 38 | `GET /:jp/` | `JournalController.show` | `journal_html/show.html.heex` | 10 | Dummy (`Journal` + `Issue` seed) |
| 39 | `GET /:jp/issue/current` | `current_issue` | `journal_html/show.html.heex` | 10 | Dummy |
| 40 | `GET /:jp/issue/archive` | `archives` | `journal_html/archives.html.heex` | 10 | Dummy |
| 41 | `GET /:jp/issues` | `issues` | `journal_html/issues.html.heex` | 10 | Dummy |
| 42 | `GET /:jp/issue/:issue_id` | `issue_view` | **`issue_view.html.heex` TIDAK ADA** | 10 | Route berpotensi error |
| 43 | `GET /:jp/article/:article_id` | `article_view` | `journal_html/article_view.html.heex` | 10 | Dummy |
| 44 | `GET /:jp/about` | `about` | `journal_html/about.html.heex` | 10 | Dummy/statis |
| 45 | `GET /:jp/about/submissions` | `submissions` | `journal_html/submissions.html.heex` | 10 | Statis |
| 46 | `GET /:jp/about/editorialMasthead` | `editorial_masthead` | `journal_html/editorial_masthead.html.heex` | 10 | Statis |
| 47 | `GET /:jp/about/privacy` | `privacy` | `journal_html/privacy.html.heex` | 10 | Statis |
| 48 | `GET /:jp/about/contact` | `contact` | `journal_html/contact.html.heex` | 10 | Statis |
| 49 | `GET /:jp/submission` | `submission_workflow` | `journal_html/submission.html.heex` | 2–9 | Agent (read-only) |
| 50 | `GET /:jp/management/settings`, `/:section` | `SettingsController.index/show` | `settings_html/settings_context/website/workflow/distribution/access.html.heex` | 1,7,9 | **Form statis**, tanpa simpan |
| 51 | `GET/POST /:jp/manageIssues` | `manage_issues/create_issue` | `settings_html/manage_issues.html.heex` | 9 | Agent (`Issue.create`) |
| 52 | `GET /:jp/dois` | `SettingsController.dois` | `settings_html/dois.html.heex` | 9 | Dummy (`Journal.articles` + `Issue`) |
| 53 | `GET /:jp/stats/publications/publications` | `StatsController.publications` | `stats_html/publications.html.heex` | 10/9 | Dummy deterministik + export CSV |
| 54 | `GET /:jp/stats/issues/issues` | `issues` | `stats_html/issues.html.heex` | 10/9 | Dummy |
| 55 | `GET /:jp/stats/context/context` | `context` | `stats_html/context.html.heex` | 10 | Dummy |
| 56 | `GET /:jp/stats/editorial/editorial` | `editorial` | `stats_html/editorial.html.heex` | 3–5 | Dummy |
| 57 | `GET /:jp/stats/users/users` | `users` | `stats_html/users.html.heex` | 1 | Dummy (`User.all`) |
| 58 | `GET /:jp/stats/counterR5/counterR5` | `counter_r5` | `stats_html/counter_r5.html.heex` | 10 | Dummy |
| 59 | `GET /:jp/stats/reports` | `reports` | `stats_html/reports.html.heex` | 10 | Dummy |
| 60 | `GET/POST /:jp/register`, `/login`, `/logout` | sama dengan global | template auth | 1 | Agent |

**Template tak terpakai/tak lengkap:** `page_html/home.html.heex` (tiada route), `settings_html/settings_issue.html.heex`, `admin_html/create.html.heex`, dan `journal_html/issue_view.html.heex` **hilang** padahal dirender `JournalController.issue_view`.

---

## 3. Pemetaan per Tahap Workflow OJS

| Tahap | UI di `anjay`? | Halaman utama | Kondisi data |
|---|---|---|---|
| (1) Registrasi/login & role | **Ada (sebagian)** | `/login`, `/register`, `/logout`, `/profile`, `/dashboard`; `admin/contexts`, settings Users & Roles | Login/register nyata ke Agent (plaintext), tetapi **role selalu author**, pilihan role di form registrasi diabaikan, Users/Roles settings **statis** |
| (2) Submission author | **Ada (kuat)** | `/submission/new`, `/submission/wizard/:id` (controller + LiveView 5 langkah), `/dashboard/mySubmissions`, `details`, `saved`, `workflow` | Agent + upload metadata; belum simpan file fisik |
| (3) Editor assign | **Ada** | `/dashboard/editorial`, workflow_1, modal assign editor, assign reviewer | Agent; perubahan status/stage nyata dalam memori |
| (4) Review | **Ada** | `/dashboard/reviewAssignments`, `/review/:id`, accept/decline/step/go-back/file/discussion | Agent; review tersimpan in-memory |
| (5) Decision | **Ada** | Tombol Send for Review / Accept / Decline / Request Revisions di editorial & review | Agent; mengubah status/stage |
| (6) Revisi | **Sebagian (paling lemah)** | Status `revisions_requested`/`revisions_submitted`, edit submission via wizard | Tidak ada halaman/round revisi khusus, response-to-reviewers, atau upload revisi eksplisit |
| (7) Copyediting | **Ada (sebagian)** | workflow_4, `/review/:id` task initial/author/final, advance ke production | Agent; hanya checklist, tanpa upload file copyedit |
| (8) Galley | **Ada (sebagian)** | workflow_5 Production, daftar galley, `POST /review/:id/galley`, tab Publication > Galleys | Agent; galley hanya metadata, tanpa file/editor galley nyata |
| (9) Issue & publish | **Ada (sebagian)** | `/:jp/manageIssues` (create), accept & schedule, `publish`, `publication_issue`, `/:jp/issues`, archive | `Issue` Agent; publish mengubah status, tetapi tidak benar-benar menempel ke tabel issue/publication DB |
| (10) Halaman publik | **Ada (kuat secara tampilan)** | `/`, `/:jp`, current issue, archives, issues, article view, about, stats | Dummy/seed; search `#` mati, download PDF belum berfungsi |

---

## 4. Status Data per Halaman (Ringkas)

| Kategori | Halaman | Penjelasan |
|---|---|---|
| **Logika nyata, in-memory (Agent)** | Auth, dashboard, my submissions, wizard, submission workflow, editorial, review, manage issues | Ada validasi, transisi status, update data, tetapi hilang saat server restart dan **tidak menyentuh DB** |
| **Dummy/seed** | `/`, `/:jp`, current issue, archive, issues, article view, DOI, stats, admin contexts | Template membaca struktur data seed; angka statistik deterministik (`:erlang.phash2`) |
| **Statis / form tanpa simpan** | `/:jp/management/settings/*`, `/admin/settings`, `/admin/systemInfo`, `/admin/phpinfo`, jobs/failed jobs, create journal | Tidak ada handler POST/Persistence; tombol Save tidak mengirim ke endpoint |
| **Hardcoded penuh** | `DoiArticleController.get_articles/0`, settings Users/Roles (`journal_users/0`, `journal_roles/0`), job/failed-job demo | Data ditulis langsung di kode |
| **Route rusak** | `/:jp/issue/:issue_id` | Template `issue_view.html.heex` tidak ada |

---

## 5. Kode Backend di `anjay` dan Potensi Bentrok

| Item | Ada di anjay? | Isi | Bentrok dengan SJS? |
|---|---|---|---|
| Ecto schema | **Tidak** | — | Tidak ada schema yang bentrok |
| Migration | **Tidak** | — | Tidak ada migration yang bentrok |
| Repo/DB | **Tidak** | Tidak ada `Ecto.Repo`/Postgrex | Aman, tetapi seluruh data harus ditulis ulang |
| Context | **Ada, berbasis Agent** | `OjsLanding.User`, `.Submission`, `.ReviewerAssignment`, `.Issue`; `Journal` hardcoded; `Stats` dummy | **Bentrok konseptual**: menimpa domain `Accounts`, `Submissions`, `Reviews`, `Issues`, `Journals` SJS dengan API berbeda |
| Model data | Flat struct | `Submission` punya `title/abstract/files/contributors/review` langsung | SJS OJS-normalized: `submissions` + `publications` + `publication_settings` + `authors` + `review_assignments` + `issues` + `publication_galleys`. **Perlu adapter/query baru** |
| Nama modul | `OjsLanding.*` / `OjsLandingWeb.*` | Berbeda namespace | Tidak bentrok compile, tetapi tidak bisa langsung dipakai |
| Auth | Session + plaintext | `Plug.Auth`, `current_user` | Bentrok dengan `phx.gen.auth`, `current_scope`, bcrypt, role via `user_groups` |
| Router | Banyak route baru | `/`, `/login`, `/submission/*`, `/dashboard/*`, `/admin/*`, `/:journal_path/*` | **Bentrok rute**: `/` (SJS `PageController.home`), `/author` & `/editor` (tertangkap catch-all `/:journal_path`), `/admin/users` vs `/admin/*`, `/users/log-in` vs `/login` |

**Kesimpulan backend:** tidak ada konflik file/schema/migration, tetapi ada **konflik arsitektur data dan auth** yang harus dijembatani. Kode Agent sebaiknya dibuang, bukan dipindahkan.

---

## 6. Tingkat Kesulitan Migrasi

| Komponen | Volume | Tingkat | Alasan |
|---|---|---|---|
| CSS | 285 KB, ±2.265 aturan, plain CSS + font Noto | **Rendah–Sedang** | Bisa disalin apa adanya; risiko tabrakan kelas global (`.container`, `.btn`, `.dropdown-item`, reset `body`) dengan Tailwind/daisyUI SJS |
| Font & gambar | 4 woff2 + `logo.svg` | **Rendah** | Copy ke `priv/static` |
| JS/asset | `app.js`, `admin.js`, `dropdown.js`, topbar, heroicons | **Rendah–Sedang** | Banyak `<script>` inline di layout/template; harus dipindah ke hook/`app.js` agar sesuai aturan SJS |
| Layout | 5 layout full-HTML (`root`, `journal`, `dashboard`, `admin`, `submission`) | **Sedang** | Harus diubah jadi function component/`Layouts`, hindari `<html>` ganda; JS inline diekstrak |
| Template HEEx | 53 file, ±10.398 baris | **Sedang–Tinggi** | Tampilan siap pakai, tetapi semua assign harus diikat ulang ke struct Ecto SJS |
| Komponen/helper | `*_html.ex` ±4.477 baris + komponen settings/admin | **Sedang** | Sebagian `embed_templates`, sebagian function component; perlu penyesuaian import/assign |
| LiveView wizard | 1 file ±1.680 baris | **Sedang** | Bagus untuk dipertahankan, tetapi bergantung pada `OjsLanding.Submission` (create/get/update) dan upload |
| Controller | 21 controller | **Tinggi** | Semua pemanggilan Agent diganti context/query SJS; validasi & transisi stage disesuaikan konstanta OJS |
| Auth/session | login, register, plug role | **Tinggi** | Ganti total ke `phx.gen.auth`/`current_scope`/bcrypt/user_groups |
| Pemetaan data | Submission/Review/Issue | **Tinggi** | Ini pekerjaan terbesar: flat struct → tabel OJS ternormalisasi |
| Router | ~60 route | **Sedang** | Catch-all `/:journal_path` menabrak `/author`, `/editor`, `/admin`, `/users`; urutan scope harus dirombak |
| Test | 10 file test | **Sedang** | Semua test bergantung pada Agent; perlu ditulis ulang |

**Total: Sedang–Tinggi.** Penyalinan CSS/layout/template relatif mudah; yang berat adalah **mengganti lapisan data Agent → Ecto dan menyesuaikan auth/routing**. Ini bukan migrasi drop-in.

---

## 7. Kesimpulan: Tahap yang Sudah Ada vs Belum

| Tahap | Status UI di anjay |
|---|---|
| (1) Registrasi/login & role | **Sudah ada**, tetapi role/user management belum nyata (statis) |
| (2) Submission author | **Sudah ada** (paling lengkap) |
| (3) Editor assign | **Sudah ada** |
| (4) Review | **Sudah ada** |
| (5) Decision | **Sudah ada** |
| (6) Revisi | **Sebagian** — belum ada alur revisi khusus |
| (7) Copyediting | **Sudah ada** (checklist, tanpa file) |
| (8) Galley | **Sudah ada** (metadata, tanpa file nyata) |
| (9) Issue & publish | **Sudah ada** (dasar) |
| (10) Halaman publik | **Sudah ada** (tampilan/dummy) |

**Belum ada sama sekali:** tidak ada tahap dari 10 tahap yang benar-benar kosong. Yang paling mendekati "belum ada" adalah **manajemen role/user pada tahap 1** dan **alur revisi pada tahap 6**; keduanya hanya memiliki potongan UI, bukan alur lengkap.
