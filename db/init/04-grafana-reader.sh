#!/bin/bash
# Phase 1 (as-is): ONE database user for Grafana that can read EVERYTHING.
# This copies the original setup on purpose; Phase 3 replaces it with one
# role per customer plus Row-Level Security.
set -euo pipefail

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
     -v reader_password="${GRAFANA_READER_PASSWORD:?GRAFANA_READER_PASSWORD is not set}" <<'SQL'
CREATE ROLE grafana_reader LOGIN PASSWORD :'reader_password';
GRANT USAGE ON SCHEMA public TO grafana_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO grafana_reader;
SQL
