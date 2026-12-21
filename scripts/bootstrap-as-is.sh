#!/usr/bin/env bash
# Phase 1 (as-is): users, teams and folder permissions inside ONE Grafana org (Main Org).
#
# Grafana's file provisioning can create datasources, folders and dashboards,
# but not users, teams or folder permissions, so this script uses the HTTP API.
# It is safe to run more than once.
#
#   Admin       admin         sees everything (built in)
#   Editor      ops-editor    Acme staff: Internal + all customer folders
#   Viewer      DNN-34-0012   DNN dealer -> team-dnn -> DNN folder only
#   Viewer      DNN-06-0003   DNN dealer -> team-dnn -> DNN folder only
#   Viewer      NST-35-0004   NST dealer -> team-nst -> NST folder only
#   Viewer      NST-01-0002   NST dealer -> team-nst -> NST folder only
set -euo pipefail

cd "$(dirname "$0")/.."
[[ -f .env ]] && set -a && . ./.env && set +a

GRAFANA_URL=${GRAFANA_URL:-http://localhost:${GRAFANA_PORT:-3300}}
ADMIN_AUTH="${GRAFANA_ADMIN_USER:-admin}:${GRAFANA_ADMIN_PASSWORD:-admin}"
DEMO_PASSWORD=${DEMO_PASSWORD:-demo1234}

command -v jq >/dev/null || { echo "jq is required: sudo apt install jq" >&2; exit 1; }

# api METHOD PATH [JSON] -> prints the response body, fails on HTTP >= 400
api() {
  local method=$1 path=$2 body=${3:-} out code
  out=$(curl -sS -u "$ADMIN_AUTH" -X "$method" -H 'Content-Type: application/json' \
             ${body:+-d "$body"} -w $'\n%{http_code}' "$GRAFANA_URL$path")
  code=${out##*$'\n'}
  out=${out%$'\n'*}
  if (( code >= 400 )); then
    echo "  ! $method $path -> HTTP $code: $out" >&2
    return 1
  fi
  printf '%s' "$out"
}

log() { echo "$*" >&2; }

# ensure_user LOGIN NAME ORG_ROLE -> prints the user id
ensure_user() {
  local login=$1 name=$2 role=$3 id body
  id=$(api GET "/api/users/lookup?loginOrEmail=$login" 2>/dev/null | jq -r '.id // empty' || true)
  if [[ -z $id ]]; then
    body=$(jq -nc --arg l "$login" --arg n "$name" --arg p "$DEMO_PASSWORD" \
             '{login: $l, name: $n, email: (($l | ascii_downcase) + "@acme.test"), password: $p}')
    id=$(api POST /api/admin/users "$body" | jq -r '.id')
    log "  + user  $login (id $id)"
  else
    log "  = user  $login (id $id)"
  fi
  # After Phase 2 the role comes from the IdP at every login and Grafana refuses
  # manual changes for that user, which is fine.
  api PATCH "/api/org/users/$id" "$(jq -nc --arg r "$role" '{role: $r}')" >/dev/null 2>&1 \
    || log "    (role of $login is managed by SSO)"
  printf '%s' "$id"
}

# ensure_team NAME -> prints the team id
ensure_team() {
  local name=$1 id
  id=$(api GET "/api/teams/search?name=$name" | jq -r '.teams[0].id // empty')
  if [[ -z $id ]]; then
    id=$(api POST /api/teams "$(jq -nc --arg n "$name" '{name: $n}')" | jq -r '.teamId')
    log "  + team  $name (id $id)"
  else
    log "  = team  $name (id $id)"
  fi
  printf '%s' "$id"
}

add_member() {   # TEAM_ID USER_ID (already a member -> ignored)
  api POST "/api/teams/$1/members" "{\"userId\": $2}" >/dev/null 2>&1 || true
}

# set_folder_permissions UID ITEMS_JSON  (replaces ALL permissions of the folder;
# Admins always keep access)
set_folder_permissions() {
  api POST "/api/folders/$1/permissions" "{\"items\": $2}" >/dev/null
  log "  * folder $1 -> $2"
}

log "Waiting for Grafana at $GRAFANA_URL ..."
until curl -sf "$GRAFANA_URL/api/health" >/dev/null; do sleep 2; done
for uid in internal dnn nst; do
  until api GET "/api/folders/$uid" >/dev/null 2>&1; do sleep 2; done   # created by provisioning
done

log "Users"
# ops-editor needs no team: its Editor role is what opens the folders below.
ensure_user ops-editor "Acme Ops" Editor >/dev/null
dnn1=$(ensure_user   DNN-34-0012  "DNN İstanbul 12"   Viewer)
dnn2=$(ensure_user   DNN-06-0003  "DNN Ankara 3"      Viewer)
nst1=$(ensure_user   NST-35-0004  "NST İzmir 4"       Viewer)
nst2=$(ensure_user   NST-01-0002  "NST Adana 2"       Viewer)

log "Teams"
team_dnn=$(ensure_team team-dnn)
team_nst=$(ensure_team team-nst)
add_member "$team_dnn" "$dnn1"; add_member "$team_dnn" "$dnn2"
add_member "$team_nst" "$nst1"; add_member "$team_nst" "$nst2"

log "Folder permissions (permission: 1 = View, 2 = Edit)"
set_folder_permissions internal '[{"role":"Editor","permission":2}]'
set_folder_permissions dnn      "[{\"role\":\"Editor\",\"permission\":1},{\"teamId\":$team_dnn,\"permission\":1}]"
set_folder_permissions nst      "[{\"role\":\"Editor\",\"permission\":1},{\"teamId\":$team_nst,\"permission\":1}]"

cat >&2 <<EOF

Done. Open $GRAFANA_URL and try:
  admin        / ${GRAFANA_ADMIN_PASSWORD:-admin}   everything, including Connections > Data sources
  ops-editor   / $DEMO_PASSWORD   Internal + DNN + NST folders, can edit and use Explore
  DNN-34-0012  / $DEMO_PASSWORD   only the DNN folder, no Explore, no data source page
  NST-35-0004  / $DEMO_PASSWORD   only the NST folder
Then run ./scripts/leak-demo.sh to see why that is not enough.
EOF
