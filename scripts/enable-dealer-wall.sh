#!/usr/bin/env bash
# Phase 5: move one customer org from SQL to the Metrics API. Safe to re-run.
#
#   ./scripts/enable-dealer-wall.sh DNN
#
#   + datasource "Metrics API" (uid metrics-api, Infinity) -> http://metrics-api:8084,
#     with Forward OAuth Identity: Grafana sends the user's own access token along
#   + dashboard Dealers/Dealer overview, now built on that datasource (same uid, replaces the SQL one)
#   - datasource pg-tenant: in open-source Grafana every org member can query every
#     datasource of the org, so a SQL datasource left here would still let a dealer
#     read the other dealers of the same customer
#
# Run onboard-customer.sh for the customer first (it creates the org).
set -euo pipefail

cd "$(dirname "$0")/.."
[[ -f .env ]] && set -a && . ./.env && set +a

CODE=${1:?usage: $0 <CUSTOMER_CODE>   e.g. DNN}
CODE=${CODE^^}
GRAFANA_URL=${GRAFANA_URL:-http://localhost:${GRAFANA_PORT:-3300}}
ADMIN_AUTH="${GRAFANA_ADMIN_USER:-admin}:${GRAFANA_ADMIN_PASSWORD:-admin}"
API_URL=${METRICS_API_INTERNAL_URL:-http://metrics-api:8084}     # as Grafana's container sees it
DASHBOARD_FILE=grafana/tenant-dashboards/dealer-overview-api.json

command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }
log() { echo "$*" >&2; }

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

log "1/5 Infinity plugin installed?"
until api GET /api/plugins/yesoreyeram-infinity-datasource/settings >/dev/null 2>&1; do
  log "  waiting (GF_PLUGINS_PREINSTALL installs it when Grafana starts) ..."; sleep 3
done

log "2/5 org $CODE"
ORG_ID=$(api GET "/api/orgs/name/$CODE" | jq -r '.id') \
  || { log "  org $CODE does not exist: run ./scripts/onboard-customer.sh $CODE first"; exit 1; }
log "  = id $ORG_ID"

log "3/5 datasource metrics-api -> $API_URL (Forward OAuth Identity)"
DS=$(jq -nc --arg url "$API_URL" '{
  name: "Metrics API", uid: "metrics-api", type: "yesoreyeram-infinity-datasource", access: "proxy",
  url: $url, isDefault: true,
  jsonData: { auth_method: "oauthPassThru", oauthPassThru: true, allowedHosts: [$url] } }')
if api GET /api/datasources/uid/metrics-api >/dev/null 2>&1; then
  api PUT /api/datasources/uid/metrics-api "$DS" >/dev/null && log "  = updated"
else
  api POST /api/datasources "$DS" >/dev/null && log "  + created"
fi

log "4/5 dashboard Dealers/Dealer overview on the Metrics API"
api GET /api/folders/dealers >/dev/null 2>&1 \
  || api POST /api/folders '{"uid": "dealers", "title": "Dealers"}' >/dev/null
api POST /api/dashboards/db "$(jq -c '{dashboard: (. + {id: null}), folderUid: "dealers",
  overwrite: true, message: "enable-dealer-wall.sh"}' "$DASHBOARD_FILE")" >/dev/null
log "  = replaced"

log "5/5 remove the SQL datasource pg-tenant from org $CODE"
if api GET /api/datasources/uid/pg-tenant >/dev/null 2>&1; then
  api DELETE /api/datasources/uid/pg-tenant >/dev/null && log "  - deleted"
else
  log "  = already gone"
fi

log "Done. Dealers of $CODE now only reach data through metrics-api, as themselves."
