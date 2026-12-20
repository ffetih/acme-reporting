#!/usr/bin/env bash
# Phase 3: onboard one customer (tenant) end to end. Safe to re-run.
#
#   ./scripts/onboard-customer.sh DNN
#
#   Postgres  login role grafana_dnn, member of grafana_tenant, mapped to customer DNN
#             (Row-Level Security then shows it only DNN rows, whatever SQL it runs)
#   Grafana   org "DNN" with its own datasource "Reporting DB" (uid pg-tenant) that
#             logs in as grafana_dnn, a folder "Dealers" and the dealer dashboard
#   .env      adds reporting.dnn:DNN:Viewer to GRAFANA_ORG_MAPPING
#
# Every run sets a NEW random DB password and writes it straight into the
# datasource. It is never printed and never stored in a file.
set -euo pipefail

cd "$(dirname "$0")/.."
[[ -f .env ]] && set -a && . ./.env && set +a

CODE=${1:?usage: $0 <CUSTOMER_CODE>   e.g. DNN}
CODE=${CODE^^}
[[ $CODE =~ ^[A-Z]{3}$ ]] || { echo "Customer code must be 3 letters, got '$CODE'" >&2; exit 1; }
ROLE="grafana_${CODE,,}"
TENANT_ROLE="reporting.${CODE,,}"          # the identity-provider role that marks this customer's users

GRAFANA_URL=${GRAFANA_URL:-http://localhost:${GRAFANA_PORT:-3300}}
ADMIN_USER=${GRAFANA_ADMIN_USER:-admin}
ADMIN_AUTH="${ADMIN_USER}:${GRAFANA_ADMIN_PASSWORD:-admin}"
DASHBOARD_FILE=grafana/tenant-dashboards/dealer-overview.json
BASE_MAPPING="reporting.admin:1:Admin reporting.editor:1:Editor"

for c in jq openssl docker; do command -v $c >/dev/null || { echo "$c is required" >&2; exit 1; }; done
log() { echo "$*" >&2; }

psql_admin() { docker compose exec -T postgres psql -U postgres -d reporting -v ON_ERROR_STOP=1 -q "$@"; }

# api METHOD PATH [JSON] -> body; fails on HTTP >= 400. Uses ORG_ID (if set) as the org context.
ORG_ID=
api() {
  local method=$1 path=$2 body=${3:-} out code
  out=$(curl -sS -u "$ADMIN_AUTH" -X "$method" -H 'Content-Type: application/json' \
             ${ORG_ID:+-H "X-Grafana-Org-Id: $ORG_ID"} \
             ${body:+-d "$body"} -w $'\n%{http_code}' "$GRAFANA_URL$path")
  code=${out##*$'\n'}
  out=${out%$'\n'*}
  if (( code >= 400 )); then
    log "  ! $method $path -> HTTP $code: $out"
    return 1
  fi
  printf '%s' "$out"
}

# ---------------------------------------------------------------------------
log "1/6 Postgres: is the Phase 3 schema there?"
if [[ $(psql_admin -At -c "SELECT to_regclass('public.tenant_role') IS NOT NULL") != t ]]; then
  log "  tenant_role is missing. Apply it first:"
  log "  docker compose exec -T postgres psql -U postgres -d reporting -v ON_ERROR_STOP=1 < db/init/05-tenant-isolation.sql"
  exit 1
fi

log "2/6 Postgres: role $ROLE for customer $CODE (one transaction)"
PW=$(openssl rand -hex 24)
{
  printf '\\set pw %s\n' "$PW"     # via stdin, so the password is not on any command line
  cat <<'SQL'
SELECT format('CREATE ROLE %I LOGIN', :'role')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'role') \gexec
ALTER ROLE :"role" WITH LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD :'pw';
GRANT grafana_tenant TO :"role";
INSERT INTO tenant_role (role_name, customer_code) VALUES (:'role', :'code')
    ON CONFLICT (role_name) DO UPDATE SET customer_code = EXCLUDED.customer_code;
SQL
} | psql_admin -1 -v role="$ROLE" -v code="$CODE" -f - 2>&1 | grep -v 'already been granted' >&2 || true
[[ $(psql_admin -At -c "SELECT customer_code FROM tenant_role WHERE role_name = '$ROLE'") == "$CODE" ]] \
  || { log "  role mapping for $ROLE was not created (is $CODE in the customer table?)"; exit 1; }
log "  = $ROLE -> $CODE"

log "Waiting for Grafana at $GRAFANA_URL ..."
until curl -sf "$GRAFANA_URL/api/health" >/dev/null; do sleep 2; done

log "3/6 Grafana: org $CODE"
ORG_ID=$(api GET "/api/orgs/name/$CODE" 2>/dev/null | jq -r '.id // empty' || true)
if [[ -z $ORG_ID ]]; then
  ORG_ID=$(api POST /api/orgs "$(jq -nc --arg n "$CODE" '{name: $n}')" | jq -r '.orgId')
  log "  + org $CODE (id $ORG_ID)"
else
  log "  = org $CODE (id $ORG_ID)"
fi
api POST "/api/orgs/$ORG_ID/users" "$(jq -nc --arg u "$ADMIN_USER" '{loginOrEmail: $u, role: "Admin"}')" \
  >/dev/null 2>&1 || true   # the local admin must be in the org to manage it

if api GET /api/datasources/uid/metrics-api >/dev/null 2>&1; then
  # Phase 5 is on for this org: no SQL datasource may come back (see enable-dealer-wall.sh).
  log "4/6 Grafana: org $CODE has the dealer wall (metrics-api); skipping pg-tenant"
  log "5/6 Grafana: skipping the SQL dashboard"
  SKIP_SQL=1
fi

if [[ -z ${SKIP_SQL:-} ]]; then
log "4/6 Grafana: datasource pg-tenant -> $ROLE"
DS=$(jq -nc --arg user "$ROLE" --arg pw "$PW" '{
  name: "Reporting DB", uid: "pg-tenant", type: "grafana-postgresql-datasource", access: "proxy",
  url: "postgres:5432", user: $user, isDefault: true,
  jsonData: { database: "reporting", sslmode: "disable", maxOpenConns: 5 },
  secureJsonData: { password: $pw } }')
if api GET /api/datasources/uid/pg-tenant >/dev/null 2>&1; then
  api PUT /api/datasources/uid/pg-tenant "$DS" >/dev/null && log "  = updated, new password"
else
  api POST /api/datasources "$DS" >/dev/null && log "  + created"
fi

log "5/6 Grafana: folder Dealers + dashboard"
api GET /api/folders/dealers >/dev/null 2>&1 \
  || api POST /api/folders '{"uid": "dealers", "title": "Dealers"}' >/dev/null
api POST /api/dashboards/db "$(jq -c '{dashboard: (. + {id: null}), folderUid: "dealers",
  overwrite: true, message: "onboard-customer.sh"}' "$DASHBOARD_FILE")" >/dev/null
log "  = Dealers/$(jq -r .title "$DASHBOARD_FILE")"
fi

log "6/6 .env: org mapping for $TENANT_ROLE"
touch .env && chmod 600 .env
current=$(grep '^GRAFANA_ORG_MAPPING=' .env | cut -d= -f2- | tr -d '"' || true)
[[ -n $current ]] || current=$BASE_MAPPING
if [[ " $current " != *" $TENANT_ROLE:$CODE:Viewer "* ]]; then
  current="$current $TENANT_ROLE:$CODE:Viewer"
  sed -i '/^GRAFANA_ORG_MAPPING=/d' .env
  printf 'GRAFANA_ORG_MAPPING="%s"\n' "$current" >> .env
  log "  + $TENANT_ROLE:$CODE:Viewer  (recreate Grafana to apply: docker compose up -d grafana)"
else
  log "  = already mapped"
fi
log "  GRAFANA_ORG_MAPPING=\"$current\""
