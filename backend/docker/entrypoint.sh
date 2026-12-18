#!/bin/sh
set -e

DB_FILE="${DATABASE_PATH:-/data/attendance.db}"
DB_DIR="$(dirname "$DB_FILE")"

mkdir -p "$DB_DIR" "${DATASET_DIR:-/data/dataset}" "${MODELS_DIR:-/data/models}" "${TORCH_HOME:-/data/torch_cache}"

if [ -f "$DB_FILE" ]; then
    sqlite3 "$DB_FILE" "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;" || true
fi

exec uv run --no-sync uvicorn app.main:app --host 0.0.0.0 --port "${PORT:-8000}"
