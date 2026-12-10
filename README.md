# SimpleJournalSystem

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

## Alur aplikasi (mengikuti OJS 3.5)

Database dan alur kerja mengikuti OJS 3.5 (tabel `*_settings`, kode stage/status/keputusan yang sama). Semua halaman OJS ada di bawah `/:journal_path/...`.

| Tahap | Siapa | Halaman |
| --- | --- | --- |
| Submit naskah (wizard) | Author | `/:journal/dashboard/mySubmissions` lalu "Begin Submission" |
| Penugasan editor, keputusan awal (Send to Review, Skip Review, Decline) | Manager / Editor | `/:journal/dashboard/editorial` lalu halaman workflow naskah |
| Review: undang reviewer, terima/tolak, kirim rekomendasi | Manager / Editor, Reviewer | `/:journal/dashboard/reviewAssignments` untuk reviewer |
| Keputusan setelah review (Accept, Request Revisions, Resubmit, Decline, New Round) dan revisi author | Editor, Author | halaman workflow |
| Copyediting dan Send To Production | Editor, Copyeditor (Assistant) | halaman workflow |
| Production: galley, pilih issue, Schedule / Publish / Unpublish | Editor | kartu "Publication" di halaman workflow |
| Kelola issue (buat, Publish Issue) | Admin / Manager | `/:journal/dashboard/issues` |
| Halaman pembaca: issue terkini, archive, artikel, unduh galley | Publik | `/:journal`, `/:journal/issue/archive`, `/:journal/article/view/ID` |

Aturan terbit (sama seperti OJS): artikel yang diberi issue yang **belum terbit** berstatus *Scheduled*; saat issue diterbitkan ("Publish Issue") artikel tersebut ikut terbit. Artikel yang diberi issue yang **sudah terbit** langsung *Published*. Galley tidak wajib untuk terbit.

Yang belum ada: email/notifikasi, editor teks kaya, form review kustom, dan pengingat reviewer.

## Menjalankan demo

```bash
mix phx.server   # lalu buka http://localhost:4000
```

Database development bernama `ojs_db_wsl`. **Jangan** menjalankan `mix ecto.reset` pada database ini karena akan menghapus semua data. Buat cadangan dulu bila perlu:

```bash
pg_dump -U postgres -Fc ojs_db_wsl > ~/backup_ojs_db_wsl.dump
```

Sebelum commit jalankan `mix precommit` (compile tanpa warning, format, dan test).

## Setup database test

`mix test` tidak memuat skema dan data OJS secara otomatis. Siapkan database test terlebih dahulu dari WSL, di root project:

```bash
bash scripts/setup_test_db.sh
mix test
```

Script tersebut menghapus dan membuat ulang **database test saja** (`simple_journal_system_test...`), lalu memuat `priv/repo/structure.sql` dan `priv/repo/ojs_defaults.sql`. Database development tidak disentuh.

Script membutuhkan `psql` dan `mix` di `PATH`. Jika `psql` tidak tersedia, script akan berhenti tanpa menginstall apa pun.

Catatan: `users_tokens` dan `role_change_logs` adalah tabel tambahan aplikasi di luar skema OJS. Keduanya dipertahankan agar alur autentikasi dan test audit tetap berjalan.

Ready to run in production? Please [check our deployment guides](https://phoenix.hexdocs.pm/deployment.html).

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
