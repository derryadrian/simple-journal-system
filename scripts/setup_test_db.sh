#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_ROOT}"

DB_NAME="simple_journal_system_test${MIX_TEST_PARTITION:-}"
DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-5432}"
DB_USER="${DB_USER:-postgres}"
export PGPASSWORD="${PGPASSWORD:-postgres}"
export MIX_ENV=test

if ! command -v psql >/dev/null 2>&1; then
  echo "ERROR: psql tidak ditemukan di PATH. Script tidak akan menginstall apa pun." >&2
  exit 1
fi

if ! command -v mix >/dev/null 2>&1; then
  echo "ERROR: mix tidak ditemukan di PATH." >&2
  exit 1
fi

case "${DB_NAME}" in
  simple_journal_system_test*) ;;
  *)
    echo "ERROR: Database test harus diawali 'simple_journal_system_test'. Ditemukan: ${DB_NAME}" >&2
    exit 1
    ;;
esac

echo "==> Menyiapkan database test: ${DB_NAME} (${DB_USER}@${DB_HOST}:${DB_PORT})"

echo "==> Menghapus database test lama (jika ada)"
mix ecto.drop --quiet --force || echo "==> Database test belum ada; lanjut membuat database baru"

echo "==> Membuat database test"
mix ecto.create --quiet

echo "==> Memuat skema OJS dari priv/repo/structure.sql"
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
  -v ON_ERROR_STOP=1 -f priv/repo/structure.sql

echo "==> Memuat data OJS dari priv/repo/ojs_defaults.sql"
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
  -v ON_ERROR_STOP=1 -f priv/repo/ojs_defaults.sql

echo "==> Menandai migration users_tokens (20260724044658) sebagai sudah diterapkan"
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
  -v ON_ERROR_STOP=1 \
  -c "INSERT INTO public.schema_migrations (version, inserted_at) VALUES (20260724044658, now()) ON CONFLICT (version) DO NOTHING;"

echo "==> Menjalankan migration yang tersisa"
mix ecto.migrate --quiet

echo "==> Memverifikasi database test"
journal_count="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
  -tA -v ON_ERROR_STOP=1 \
  -c "SELECT count(*) FROM public.journals WHERE path IN ('ojs', 'ojs2');")"

if [ "${journal_count}" != "2" ]; then
  echo "ERROR: Diharapkan 2 journal (ojs, ojs2), ditemukan ${journal_count}." >&2
  exit 1
fi

role_change_logs_table="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
  -tA -v ON_ERROR_STOP=1 \
  -c "SELECT to_regclass('public.role_change_logs');")"

if [ -z "${role_change_logs_table}" ]; then
  echo "ERROR: Tabel role_change_logs tidak ditemukan." >&2
  exit 1
fi

echo "==> Database test siap: ${journal_count} journal OJS ditemukan dan role_change_logs tersedia."
