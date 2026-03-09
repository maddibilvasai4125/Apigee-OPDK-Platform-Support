#!/usr/bin/env bash
# =============================================================================
# rotate-keystore.sh
# Purpose : Zero-downtime keystore/truststore rotation for Apigee OPDK.
#           Uses a blue/green strategy: create new keystore, update virtual
#           host reference, validate TLS on all Routers, then remove old.
#
# Usage   : ./rotate-keystore.sh \
#             --env       prod \
#             --alias     apigee-ssl-cert \
#             --new-cert  /path/to/new-cert.pem \
#             --new-key   /path/to/new-key.pem \
#             --org       my-apigee-org
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }
section() { echo -e "\n${BLUE}══════════ $* ══════════${NC}"; }

ENV=""
ALIAS=""
NEW_CERT=""
NEW_KEY=""
ORG="${APIGEE_ORG:-}"
MGMT_URL="${APIGEE_MGMT_URL:-http://localhost:8080}"
NEW_KS_NAME="keystore-$(date +%Y%m%d)"

while [[ $# -gt 0 ]]; do
  case $1 in
    --env)      ENV="$2";      shift 2 ;;
    --alias)    ALIAS="$2";    shift 2 ;;
    --new-cert) NEW_CERT="$2"; shift 2 ;;
    --new-key)  NEW_KEY="$2";  shift 2 ;;
    --org)      ORG="$2";      shift 2 ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

[[ -z "$ENV"      ]] && error "--env is required"
[[ -z "$ALIAS"    ]] && error "--alias is required"
[[ -z "$NEW_CERT" ]] && error "--new-cert path is required"
[[ -z "$NEW_KEY"  ]] && error "--new-key path is required"
[[ -z "$ORG"      ]] && error "--org is required (or set APIGEE_ORG)"

[[ -f "$NEW_CERT" ]] || error "Certificate file not found: $NEW_CERT"
[[ -f "$NEW_KEY"  ]] || error "Key file not found: $NEW_KEY"

AUTH="-u ${APIGEE_ADMIN_USER}:${APIGEE_ADMIN_PASS}"

# ── Step 1: Validate New Certificate ─────────────────────────────────────────
section "Step 1: Validating New Certificate"
EXPIRY=$(openssl x509 -noout -enddate -in "$NEW_CERT" | cut -d= -f2)
SUBJECT=$(openssl x509 -noout -subject -in "$NEW_CERT" | sed 's/subject=//')
info "Certificate Subject: $SUBJECT"
info "Certificate Expiry : $EXPIRY"

EXPIRY_EPOCH=$(date -d "$EXPIRY" +%s)
NOW_EPOCH=$(date +%s)
DAYS_LEFT=$(( (EXPIRY_EPOCH - NOW_EPOCH) / 86400 ))
[[ "$DAYS_LEFT" -lt 30 ]] && error "New certificate expires in only $DAYS_LEFT days — aborting."
info "Certificate is valid for $DAYS_LEFT days. Proceeding."

# ── Step 2: Get Current Keystore Name ────────────────────────────────────────
section "Step 2: Identifying Current Keystore"
CURRENT_KS=$(curl -s $AUTH \
  "${MGMT_URL}/v1/o/${ORG}/e/${ENV}/keystores" | \
  python3 -c "import sys,json; ks=json.load(sys.stdin); print(ks[0] if ks else 'unknown')" \
  2>/dev/null || echo "unknown")

info "Current keystore: $CURRENT_KS"
info "New keystore    : $NEW_KS_NAME"

# ── Step 3: Create New Keystore ───────────────────────────────────────────────
section "Step 3: Creating New Keystore"
curl -s -X POST $AUTH \
  -H "Content-Type: application/json" \
  -d "{\"name\": \"${NEW_KS_NAME}\"}" \
  "${MGMT_URL}/v1/o/${ORG}/e/${ENV}/keystores" | python3 -c "import sys,json; r=json.load(sys.stdin); print('Created:', r.get('name','?'))"

info "Keystore created: $NEW_KS_NAME"

# ── Step 4: Upload Certificate + Key ─────────────────────────────────────────
section "Step 4: Uploading Certificate and Key to New Keystore"
curl -s -X POST $AUTH \
  -H "Content-Type: multipart/form-data" \
  -F "certFile=@${NEW_CERT};type=application/x-pem-file" \
  -F "keyFile=@${NEW_KEY};type=application/x-pem-file" \
  -F "password=" \
  -F "ignoreExpiryValidation=false" \
  "${MGMT_URL}/v1/o/${ORG}/e/${ENV}/keystores/${NEW_KS_NAME}/aliases?alias=${ALIAS}&format=keycertpem" | \
  python3 -c "import sys,json; r=json.load(sys.stdin); print('Alias created:', r.get('alias','?'))"

info "Certificate and key uploaded. Alias: $ALIAS"

# ── Step 5: Validate New Keystore ────────────────────────────────────────────
section "Step 5: Validating New Keystore Alias"
CERT_DETAILS=$(curl -s $AUTH \
  "${MGMT_URL}/v1/o/${ORG}/e/${ENV}/keystores/${NEW_KS_NAME}/aliases/${ALIAS}" 2>/dev/null)
echo "$CERT_DETAILS" | python3 -c "
import sys, json
r = json.load(sys.stdin)
print('Alias   :', r.get('alias'))
print('Expiry  :', r.get('certsInfo', {}).get('certInfo', [{}])[0].get('expiryDate','?'))
print('Subject :', r.get('certsInfo', {}).get('certInfo', [{}])[0].get('subject','?'))
" 2>/dev/null || warn "Could not parse keystore details — verify manually in Management UI."

# ── Step 6: Update Virtual Host ───────────────────────────────────────────────
section "Step 6: Updating Virtual Host to Use New Keystore"
warn "ACTION REQUIRED: Update the virtual host keystore reference in Apigee Management UI."
warn "Navigate to: Admin → Virtual Hosts → [your vhost] → Edit"
warn "Change keystore from '${CURRENT_KS}' to '${NEW_KS_NAME}', alias '${ALIAS}'"
echo ""
read -r -p "$(echo -e "Press ENTER after you have updated the virtual host in the Management UI...")"

# ── Step 7: Validate TLS Handshake ───────────────────────────────────────────
section "Step 7: Validating TLS Handshake on All Routers"
ROUTER_HOST="${APIGEE_ROUTER_HOST:-localhost}"
ROUTER_PORT="${APIGEE_ROUTER_PORT:-443}"
VHOST_HOST="${APIGEE_VHOST_HOST:-api.company.com}"

info "Testing TLS handshake: $VHOST_HOST:$ROUTER_PORT"
TLS_RESULT=$(echo | openssl s_client \
  -connect "${ROUTER_HOST}:${ROUTER_PORT}" \
  -servername "$VHOST_HOST" \
  -verify_return_error 2>&1 | head -30 || echo "TLS check failed")

if echo "$TLS_RESULT" | grep -q "Verify return code: 0"; then
  info "TLS handshake successful. Certificate is serving correctly."
else
  warn "TLS validation result:"
  echo "$TLS_RESULT"
  warn "Review the output above. If errors are present, revert to old keystore before proceeding."
  read -r -p "$(echo -e "Continue to cleanup? [yes/no]: ")" CONTINUE
  [[ "$CONTINUE" != "yes" ]] && { warn "Rotation aborted. Old keystore preserved."; exit 0; }
fi

# ── Step 8: Cleanup Old Keystore ─────────────────────────────────────────────
section "Step 8: Removing Old Keystore (Post-Validation)"
warn "About to delete old keystore: $CURRENT_KS"
read -r -p "$(echo -e "Confirm deletion of old keystore '${CURRENT_KS}'? [yes/no]: ")" CONFIRM

if [[ "$CONFIRM" == "yes" ]]; then
  curl -s -X DELETE $AUTH \
    "${MGMT_URL}/v1/o/${ORG}/e/${ENV}/keystores/${CURRENT_KS}" | \
    python3 -c "import sys,json; r=json.load(sys.stdin); print('Deleted:', r.get('name','?'))" \
    2>/dev/null || warn "Delete returned unexpected response — verify manually."
  info "Old keystore removed: $CURRENT_KS"
else
  warn "Old keystore preserved. Remove manually when ready: $CURRENT_KS"
fi

section "Rotation Complete"
info "Keystore rotation successful."
info "New keystore : $NEW_KS_NAME | Alias: $ALIAS"
info "Expires      : $EXPIRY"
warn "Update Confluence: cert-rotation-runbook.md with today's date and new expiry."
