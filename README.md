# SimpleJournalSystem

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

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
