#!/bin/bash
# Phase 5: the database user of metrics-api and the dealer-level RLS it runs under.
#
# metrics-api validates the user's access token, works out the dealer from it and,
# at the start of every transaction, runs
#     SELECT set_config('app.customer', 'DNN', true), set_config('app.dealer', 'DNN-34-0012', true)
# Postgres then shows the role metrics_api only that dealer's rows. The settings are
# transaction-local (true), so they vanish at commit and can never leak to the next
# request that reuses the pooled connection. Unset settings match nothing: fail closed.
#
# Safe to run more than once. On an existing database (after recreating the postgres
# container so it has METRICS_API_DB_PASSWORD):
#   docker compose exec postgres bash /docker-entrypoint-initdb.d/06-metrics-api.sh
set -euo pipefail

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
     -v api_password="${METRICS_API_DB_PASSWORD:?METRICS_API_DB_PASSWORD is not set}" <<'SQL'
SELECT 'CREATE ROLE metrics_api LOGIN'
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'metrics_api') \gexec
ALTER ROLE metrics_api WITH LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD :'api_password';

GRANT USAGE ON SCHEMA public TO metrics_api;
GRANT SELECT ON customer, province, dealer, product, delivery TO metrics_api;

ALTER TABLE customer ENABLE ROW LEVEL SECURITY;
ALTER TABLE dealer   ENABLE ROW LEVEL SECURITY;
ALTER TABLE product  ENABLE ROW LEVEL SECURITY;
ALTER TABLE delivery ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS api_scope ON customer;
CREATE POLICY api_scope ON customer FOR SELECT TO metrics_api
    USING (code = current_setting('app.customer', true));

DROP POLICY IF EXISTS api_scope ON dealer;
CREATE POLICY api_scope ON dealer FOR SELECT TO metrics_api
    USING (customer_code = current_setting('app.customer', true)
           AND code = current_setting('app.dealer', true));

DROP POLICY IF EXISTS api_scope ON product;
CREATE POLICY api_scope ON product FOR SELECT TO metrics_api
    USING (customer_code = current_setting('app.customer', true));

DROP POLICY IF EXISTS api_scope ON delivery;
CREATE POLICY api_scope ON delivery FOR SELECT TO metrics_api
    USING (customer_code = current_setting('app.customer', true)
           AND dealer_code = current_setting('app.dealer', true));
SQL
