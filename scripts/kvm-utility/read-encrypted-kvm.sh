#!/usr/bin/env bash
# =============================================================================
# read-encrypted-kvm.sh
# Purpose : Break-glass utility to read encrypted KVM values from Apigee OPDK
#           for incident troubleshooting. Strictly RBAC-gated — requires
#           on-call SRE token with kvm-reader role.
#           All accesses are logged with caller identity and key name.
#
# Usage   : ./read-encrypted-kvm.sh \
#             --env       prod \
#             --map       prod-secrets \
#             --key       target-api-key \
#             --token     $SRE_TOKEN
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

ENV=""
KVM_MAP=""
KVM_KEY=""
TOKEN=""
KVM_PROXY_URL="${KVM_PROXY_URL:-https://api.company.com/kvm-utility/v1/read}"
AUDIT_LOG="/var/log/apigee/kvm-access.log"

while [[ $# -gt 0 ]]; do
  case $1 in
    --env)   ENV="$2";     shift 2 ;;
    --map)   KVM_MAP="$2"; shift 2 ;;
    --key)   KVM_KEY="$2"; shift 2 ;;
    --token) TOKEN="$2";   shift 2 ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

[[ -z "$ENV"     ]] && error "--env is required"
[[ -z "$KVM_MAP" ]] && error "--map is required"
[[ -z "$KVM_KEY" ]] && error "--key is required"
[[ -z "$TOKEN"   ]] && error "--token is required (on-call SRE OAuth2 token)"

# ── Audit log: record access attempt ─────────────────────────────────────────
CALLER=$(whoami)
TIMESTAMP=$(date -u '+%Y-%m-%d %H:%M:%S UTC')
AUDIT_ENTRY="${TIMESTAMP} | CALLER=${CALLER} | ENV=${ENV} | MAP=${KVM_MAP} | KEY=${KVM_KEY}"

mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null || true
echo "$AUDIT_ENTRY" >> "$AUDIT_LOG" 2>/dev/null || warn "Could not write to audit log: $AUDIT_LOG"

info "KVM Access Audit: $AUDIT_ENTRY"
warn "This access is being logged. Use only for authorized incident troubleshooting."
echo ""

# ── Invoke KVM utility proxy ──────────────────────────────────────────────────
info "Reading encrypted KVM value via utility proxy..."

RESPONSE=$(curl -s -w "\n%{http_code}" \
  -X GET "$KVM_PROXY_URL" \
  -H "Authorization: Bearer $TOKEN" \
  -H "x-kvm-map: $KVM_MAP" \
  -H "x-kvm-key: $KVM_KEY" \
  -H "x-environment: $ENV" \
  --connect-timeout 10 \
  --max-time 30 2>/dev/null)

HTTP_CODE=$(echo "$RESPONSE" | tail -1)
BODY=$(echo "$RESPONSE" | head -n -1)

if [[ "$HTTP_CODE" == "200" ]]; then
  info "KVM value retrieved successfully."
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo " Map : $KVM_MAP"
  echo " Key : $KVM_KEY"
  echo " Value: $(echo "$BODY" | python3 -c "import sys,json; print(json.load(sys.stdin).get('value','?'))" 2>/dev/null || echo "$BODY")"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo ""
  warn "Do not log or store this value outside secure channels."
elif [[ "$HTTP_CODE" == "401" ]]; then
  error "401 Unauthorized — Token is invalid or expired. Re-authenticate with kvm-reader role."
elif [[ "$HTTP_CODE" == "403" ]]; then
  error "403 Forbidden — Your token does not have the kvm-reader role for this map/env."
else
  error "Unexpected response HTTP $HTTP_CODE: $BODY"
fi
