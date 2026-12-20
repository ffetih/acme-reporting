#!/usr/bin/env bash
# Phase 2: register Grafana as an OIDC client of identity-provider and create
# the reporting roles and users in tenant "acme" — through the Tenant API only,
# never by talking to Keycloak directly. Safe to re-run.
#
#   client  acme-reporting   WEB_CONFIDENTIAL, redirect http://localhost:3300/login/generic_oauth
#   roles   reporting.admin  reporting.editor  reporting.dnn  reporting.nst
#   users   ops-editor  -> reporting.editor
#           dnn-34-0012, dnn-06-0003 -> reporting.dnn
#           nst-35-0004, nst-01-0002 -> reporting.nst
#
# Emails match the Phase 1 Grafana users (<login>@acme.test), so Grafana links
# the SSO login to the existing user and keeps its team membership.
set -euo pipefail

cd "$(dirname "$0")/.."
[[ -f .env ]] && set -a && . ./.env && set +a

: "${ACME_MANAGEMENT_SECRET:?Set ACME_MANAGEMENT_SECRET, the management secret of tenant acme, e.g. from ~/dev/acme-portal/.env}"

IDENTITY_PROVIDER_URL=${IDENTITY_PROVIDER_URL:-http://id.localtest.me:8080}
ACME_ISSUER_URI=${ACME_ISSUER_URI:-http://id.localtest.me:8080/realms/acme}
TENANT_ID=${TENANT_ID:-acme}
GRAFANA_PUBLIC_URL=${GRAFANA_PUBLIC_URL:-http://localhost:${GRAFANA_PORT:-3300}}
CLIENT_ID=acme-reporting
DEALER_TEMP_PASSWORD=${DEALER_TEMP_PASSWORD:-TempDealerPass1!}
OPS_TEMP_PASSWORD=${OPS_TEMP_PASSWORD:-TempOpsPass1!}

command -v jq >/dev/null || { echo "jq is required: sudo apt install jq" >&2; exit 1; }

TENANT_API="${IDENTITY_PROVIDER_URL%/}/v1/tenants/${TENANT_ID}"
RESP=$(mktemp)
trap 'rm -f "$RESP"' EXIT

# set_env KEY VALUE: add or replace one line in .env, keep everything else
set_env() {
  touch .env && chmod 600 .env
  if grep -q "^$1=" .env; then
    sed -i "s|^$1=.*|$1=$2|" .env
  else
    printf '%s=%s\n' "$1" "$2" >> .env
  fi
}

echo "1/5 Tenant-management token from ${ACME_ISSUER_URI} ..."
TOKEN=$(curl -fsS -X POST "${ACME_ISSUER_URI%/}/protocol/openid-connect/token" \
  -d grant_type=client_credentials -d client_id=tenant-management \
  --data-urlencode "client_secret=${ACME_MANAGEMENT_SECRET}" | jq -r '.access_token')
[[ -n $TOKEN && $TOKEN != null ]] || { echo "Could not get a tenant-management token" >&2; exit 1; }
AUTH=(-H "Authorization: Bearer ${TOKEN}")

echo "2/5 Client '${CLIENT_ID}' ..."
REDIRECT_URI="${GRAFANA_PUBLIC_URL%/}/login/generic_oauth"
POST_LOGOUT_URI="${GRAFANA_PUBLIC_URL%/}/login"
status=$(curl -sS -o "$RESP" -w '%{http_code}' -X POST "${TENANT_API}/clients" "${AUTH[@]}" \
  -H 'Content-Type: application/json' \
  -d "$(jq -nc --arg id "$CLIENT_ID" --arg r "$REDIRECT_URI" --arg l "$POST_LOGOUT_URI" \
        '{clientId: $id, displayName: "Acme Reporting (Grafana)", type: "WEB_CONFIDENTIAL",
          redirectUris: [$r], postLogoutRedirectUris: [$l]}')")
case $status in
  201) SECRET=$(jq -r '.clientSecret' "$RESP"); echo "    created" ;;
  409) curl -fsS -o /dev/null -X PUT "${TENANT_API}/clients/${CLIENT_ID}" "${AUTH[@]}" \
         -H 'Content-Type: application/json' \
         -d "$(jq -nc --arg r "$REDIRECT_URI" --arg l "$POST_LOGOUT_URI" \
               '{displayName: "Acme Reporting (Grafana)", enabled: true,
                 redirectUris: [$r], postLogoutRedirectUris: [$l]}')"
       SECRET=$(curl -fsS -X POST "${TENANT_API}/clients/${CLIENT_ID}/credentials/rotate" "${AUTH[@]}" \
                | jq -r '.clientSecret')
       echo "    existed: URIs updated, secret rotated" ;;
  *)   echo "Unexpected HTTP $status creating the client:" >&2; cat "$RESP" >&2; exit 1 ;;
esac
[[ -n $SECRET && $SECRET != null ]] || { echo "No client secret returned" >&2; exit 1; }
set_env GRAFANA_OAUTH_CLIENT_SECRET "$SECRET"
set_env ACME_ISSUER_URI "$ACME_ISSUER_URI"
set_env GRAFANA_SSO true

echo "3/5 Roles ..."
ensure_role() {
  local s
  s=$(curl -sS -o "$RESP" -w '%{http_code}' -X POST "${TENANT_API}/roles" "${AUTH[@]}" \
        -H 'Content-Type: application/json' \
        -d "$(jq -nc --arg n "$1" --arg d "$2" '{name: $n, description: $d}')")
  case $s in 201) echo "    + $1" ;; 409) echo "    = $1" ;;
             *) echo "Unexpected HTTP $s creating role $1:" >&2; cat "$RESP" >&2; exit 1 ;; esac
}
ensure_role reporting.admin  "Grafana Admin in Acme Reporting"
ensure_role reporting.editor "Grafana Editor in Acme Reporting (Acme staff)"
ensure_role reporting.dnn    "Dealer or user of customer DNN"
ensure_role reporting.nst    "Dealer or user of customer NST"

echo "4/5 Users ..."
# ensure_user USERNAME FIRST LAST TEMP_PASSWORD -> prints the user id
ensure_user() {
  local s id
  s=$(curl -sS -o "$RESP" -w '%{http_code}' -X POST "${TENANT_API}/users" "${AUTH[@]}" \
        -H 'Content-Type: application/json' \
        -d "$(jq -nc --arg u "$1" --arg f "$2" --arg l "$3" --arg p "$4" \
              '{username: $u, email: ($u + "@acme.test"), firstName: $f, lastName: $l, temporaryPassword: $p}')")
  case $s in
    201) id=$(jq -r '.id' "$RESP"); echo "    + $1" >&2 ;;
    409) id=$(curl -fsS "${TENANT_API}/users?search=$1" "${AUTH[@]}" \
               | jq -r --arg u "$1" '.users[] | select(.username == $u) | .id' | head -n1)
         [[ -n $id ]] || { echo "User $1 exists (409) but was not found by username" >&2; exit 1; }
         echo "    = $1" >&2 ;;
    *)   echo "Unexpected HTTP $s creating user $1:" >&2; cat "$RESP" >&2; exit 1 ;;
  esac
  printf '%s' "$id"
}
assign() { curl -fsS -o /dev/null -X PUT "${TENANT_API}/users/$1/roles/$2" "${AUTH[@]}"; }

assign "$(ensure_user ops-editor  Acme Ops                  "$OPS_TEMP_PASSWORD")"    reporting.editor
assign "$(ensure_user dnn-34-0012 DNN  "Dealer İstanbul 12" "$DEALER_TEMP_PASSWORD")" reporting.dnn
assign "$(ensure_user dnn-06-0003 DNN  "Dealer Ankara 3"    "$DEALER_TEMP_PASSWORD")" reporting.dnn
assign "$(ensure_user nst-35-0004 NST  "Dealer İzmir 4"     "$DEALER_TEMP_PASSWORD")" reporting.nst
assign "$(ensure_user nst-01-0002 NST  "Dealer Adana 2"     "$DEALER_TEMP_PASSWORD")" reporting.nst

echo "5/5 Done. .env now has GRAFANA_SSO=true, ACME_ISSUER_URI and the client secret (not printed)."
cat <<EOF

Next:
  docker compose up -d grafana        # recreate Grafana with SSO on
  open ${GRAFANA_PUBLIC_URL}          # goes straight to the Acme login page
  first login: dnn-34-0012 / ${DEALER_TEMP_PASSWORD}  (you will be asked for a new password)
  break-glass local admin: ${GRAFANA_PUBLIC_URL}/login?disableAutoLogin=true
EOF
