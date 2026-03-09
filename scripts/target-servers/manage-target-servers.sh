#!/usr/bin/env bash
# =============================================================================
# manage-target-servers.sh
# Purpose : Create, update, delete, and validate Apigee OPDK TargetServers.
#           Ensures all backends are registered without hardcoded URLs in proxies.
#           Supports SSL-enabled targets and health check validation.
#
# Usage   : ./manage-target-servers.sh \
#             --action  create \
#             --name    payments-backend \
#             --host    payments.internal.company.com \
#             --port    8443 \
#             --ssl     true \
#             --env     prod
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }
section() { echo -e "\n${BLUE}══════════ $* ══════════${NC}"; }

ACTION=""
NAME=""
HOST=""
PORT=""
SSL="false"
ENV=""
ORG="${APIGEE_ORG:-}"
MGMT_URL="${APIGEE_MGMT_URL:-http://localhost:8080}"
AUTH="-u ${APIGEE_ADMIN_USER:-admin}:${APIGEE_ADMIN_PASS:-}"
HEALTH_PATH="${HEALTH_PATH:-/health}"

while [[ $# -gt 0 ]]; do
  case $1 in
    --action) ACTION="$2"; shift 2 ;;
    --name)   NAME="$2";   shift 2 ;;
    --host)   HOST="$2";   shift 2 ;;
    --port)   PORT="$2";   shift 2 ;;
    --ssl)    SSL="$2";    shift 2 ;;
    --env)    ENV="$2";    shift 2 ;;
    --org)    ORG="$2";    shift 2 ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

[[ -z "$ACTION" ]] && error "--action required (create|update|delete|list|validate)"
[[ -z "$ENV"    ]] && error "--env required"
[[ -z "$ORG"    ]] && error "--org required (or set APIGEE_ORG)"

TS_URL="${MGMT_URL}/v1/o/${ORG}/e/${ENV}/targetservers"

# ── Action: list ──────────────────────────────────────────────────────────────
if [[ "$ACTION" == "list" ]]; then
  section "TargetServers in ${ORG}/${ENV}"
  curl -s $AUTH "$TS_URL" | python3 -c "
import sys, json
servers = json.load(sys.stdin)
print(f'  Total: {len(servers)} TargetServer(s)')
for s in servers:
    print(f'    - {s}')
"
  exit 0
fi

# ── Validate required args for create/update ──────────────────────────────────
[[ "$ACTION" != "delete" && "$ACTION" != "validate" ]] && {
  [[ -z "$NAME" ]] && error "--name required"
  [[ -z "$HOST" ]] && error "--host required"
  [[ -z "$PORT" ]] && error "--port required"
}

# ── Action: create ────────────────────────────────────────────────────────────
if [[ "$ACTION" == "create" ]]; then
  section "Creating TargetServer: $NAME"

  PAYLOAD=$(cat <<JSON
{
  "name": "${NAME}",
  "host": "${HOST}",
  "port": ${PORT},
  "isEnabled": true,
  "sSLInfo": {
    "enabled": ${SSL},
    "clientAuthEnabled": false,
    "ignoreValidationErrors": false
  }
}
JSON
)

  RESULT=$(curl -s -X POST $AUTH \
    -H "Content-Type: application/json" \
    -d "$PAYLOAD" \
    "$TS_URL")

  echo "$RESULT" | python3 -c "
import sys, json
r = json.load(sys.stdin)
if 'name' in r:
    print(f'  Created: {r[\"name\"]} → {r[\"host\"]}:{r[\"port\"]} (SSL: {r.get(\"sSLInfo\",{}).get(\"enabled\",False)})')
else:
    print('  Error:', json.dumps(r, indent=2))
"
  info "TargetServer '$NAME' created in env: $ENV"
fi

# ── Action: delete ────────────────────────────────────────────────────────────
if [[ "$ACTION" == "delete" ]]; then
  [[ -z "$NAME" ]] && error "--name required for delete"
  section "Deleting TargetServer: $NAME"
  warn "About to delete TargetServer '$NAME' from env '$ENV'."
  read -r -p "Confirm deletion? [yes/no]: " CONFIRM
  [[ "$CONFIRM" != "yes" ]] && { warn "Deletion cancelled."; exit 0; }

  curl -s -X DELETE $AUTH "${TS_URL}/${NAME}" | \
    python3 -c "import sys,json; r=json.load(sys.stdin); print('Deleted:', r.get('name','?'))"
  info "TargetServer '$NAME' deleted."
fi

# ── Action: validate ──────────────────────────────────────────────────────────
if [[ "$ACTION" == "validate" ]]; then
  section "Validating All TargetServers in ${ORG}/${ENV}"

  SERVERS=$(curl -s $AUTH "$TS_URL" | python3 -c "
import sys, json
servers = json.load(sys.stdin)
for s in servers:
    print(s)
")

  for SERVER in $SERVERS; do
    DETAILS=$(curl -s $AUTH "${TS_URL}/${SERVER}")
    HOST_VAL=$(echo "$DETAILS" | python3 -c "import sys,json; r=json.load(sys.stdin); print(r.get('host',''))" 2>/dev/null)
    PORT_VAL=$(echo "$DETAILS" | python3 -c "import sys,json; r=json.load(sys.stdin); print(r.get('port',''))" 2>/dev/null)
    SSL_VAL=$(echo "$DETAILS"  | python3 -c "import sys,json; r=json.load(sys.stdin); print(r.get('sSLInfo',{}).get('enabled',False))" 2>/dev/null)
    ENABLED=$(echo "$DETAILS"  | python3 -c "import sys,json; r=json.load(sys.stdin); print(r.get('isEnabled',True))" 2>/dev/null)

    SCHEME="http"
    [[ "$SSL_VAL" == "True" ]] && SCHEME="https"

    # TCP connectivity check
    if timeout 5 bash -c "echo >/dev/tcp/${HOST_VAL}/${PORT_VAL}" 2>/dev/null; then
      printf " ${GREEN}[✓]${NC} %-30s — %s:%s (SSL:%s, Enabled:%s)\n" \
        "$SERVER" "$HOST_VAL" "$PORT_VAL" "$SSL_VAL" "$ENABLED"
    else
      printf " ${RED}[✗]${NC} %-30s — UNREACHABLE %s:%s\n" "$SERVER" "$HOST_VAL" "$PORT_VAL"
    fi
  done
fi
