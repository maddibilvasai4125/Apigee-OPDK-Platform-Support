#!/usr/bin/env bash
# =============================================================================
# opdk-health-check.sh
# Purpose : Comprehensive Apigee OPDK component health check covering
#           Management Server, Router, Message Processor, PostgreSQL,
#           Qpid, ZooKeeper, and Cassandra (if applicable).
#
# Usage   : ./opdk-health-check.sh \
#             --mgmt-url http://localhost:8080 \
#             --env      prod
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
PASS="[${GREEN}✓${NC}]"; FAIL="[${RED}✗${NC}]"; WARN="[${YELLOW}!${NC}]"

MGMT_URL="${APIGEE_MGMT_URL:-http://localhost:8080}"
ENV="${1:-prod}"
FAILED=0

echo -e "\n${BLUE}═══════════════════════════════════════════════════${NC}"
echo -e "${BLUE}   Apigee OPDK — Component Health Check${NC}"
echo -e "${BLUE}   Environment : ${ENV}${NC}"
echo -e "${BLUE}   Management  : ${MGMT_URL}${NC}"
echo -e "${BLUE}   Time        : $(date -u '+%Y-%m-%d %H:%M:%S UTC')${NC}"
echo -e "${BLUE}═══════════════════════════════════════════════════${NC}\n"

# ── Helper: check process ─────────────────────────────────────────────────────
check_process() {
  local DISPLAY="$1"
  local PROCESS="$2"

  if pgrep -f "$PROCESS" &>/dev/null; then
    printf " %b %-35s — Running\n" "$PASS" "$DISPLAY"
  else
    printf " %b %-35s — NOT RUNNING\n" "$FAIL" "$DISPLAY"
    FAILED=$((FAILED + 1))
  fi
}

# ── Helper: check HTTP endpoint ───────────────────────────────────────────────
check_http() {
  local DISPLAY="$1"
  local URL="$2"
  local EXPECTED="${3:-200}"

  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    --connect-timeout 5 --max-time 10 "$URL" 2>/dev/null || echo "000")

  if [[ "$HTTP_CODE" == "$EXPECTED" ]]; then
    printf " %b %-35s — HTTP %s\n" "$PASS" "$DISPLAY" "$HTTP_CODE"
  else
    printf " %b %-35s — HTTP %s (expected %s)\n" "$FAIL" "$DISPLAY" "$HTTP_CODE" "$EXPECTED"
    FAILED=$((FAILED + 1))
  fi
}

# ── 1. Core OPDK Processes ────────────────────────────────────────────────────
echo -e "${BLUE}▶ OPDK System Processes${NC}"
check_process "Management Server"   "edge-management-server"
check_process "Router"              "edge-router"
check_process "Message Processor"   "edge-message-processor"
check_process "Qpid Server"         "edge-qpid-server"
check_process "PostgreSQL"          "postgres"
check_process "ZooKeeper"           "org.apache.zookeeper"

# ── 2. Management API Health ──────────────────────────────────────────────────
echo -e "\n${BLUE}▶ Management API Endpoints${NC}"
check_http "Management API"         "${MGMT_URL}/v1/o"              "200"
check_http "Router Health"          "http://localhost:15999/v1/servers/self/up" "200"
check_http "MP Health"              "http://localhost:8082/v1/servers/self/up"  "200"

# ── 3. Environment & Proxy Check ─────────────────────────────────────────────
echo -e "\n${BLUE}▶ Environment & Deployments${NC}"

if [[ -n "${APIGEE_ADMIN_USER:-}" && -n "${APIGEE_ADMIN_PASS:-}" ]]; then
  DEPLOYED=$(curl -s -u "${APIGEE_ADMIN_USER}:${APIGEE_ADMIN_PASS}" \
    "${MGMT_URL}/v1/o/${APIGEE_ORG}/e/${ENV}/deployments" 2>/dev/null | \
    python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('aPIProxy',[])))" \
    2>/dev/null || echo "unknown")

  printf " %b %-35s — %s proxies deployed\n" "$PASS" "Deployed Proxies" "$DEPLOYED"
else
  printf " %b %-35s — (Set APIGEE_ADMIN_USER/PASS to check)\n" "$WARN" "Deployed Proxies"
fi

# ── 4. PostgreSQL Connectivity ────────────────────────────────────────────────
echo -e "\n${BLUE}▶ PostgreSQL / Analytics Store${NC}"
if command -v psql &>/dev/null; then
  PG_STATUS=$(psql -U "${APIGEE_PG_USER:-apigee}" -c "SELECT 1" \
    "${APIGEE_PG_DB:-apigee}" 2>/dev/null | grep -c "1 row" || echo "0")

  if [[ "$PG_STATUS" -gt 0 ]]; then
    printf " %b %-35s — Connected\n" "$PASS" "PostgreSQL"
  else
    printf " %b %-35s — Connection FAILED\n" "$FAIL" "PostgreSQL"
    FAILED=$((FAILED + 1))
  fi
else
  printf " %b %-35s — psql not in PATH, skipping\n" "$WARN" "PostgreSQL"
fi

# ── 5. Certificate Expiry Check ───────────────────────────────────────────────
echo -e "\n${BLUE}▶ TLS Certificate Health${NC}"
KEYSTORE_DIR="${APIGEE_KEYSTORE_DIR:-/opt/apigee/customer/conf}"

if [[ -d "$KEYSTORE_DIR" ]]; then
  while IFS= read -r -d '' CERT_FILE; do
    EXPIRY=$(openssl x509 -noout -enddate -in "$CERT_FILE" 2>/dev/null | cut -d= -f2 || echo "unknown")
    EXPIRY_EPOCH=$(date -d "$EXPIRY" +%s 2>/dev/null || echo "0")
    NOW_EPOCH=$(date +%s)
    DAYS_LEFT=$(( (EXPIRY_EPOCH - NOW_EPOCH) / 86400 ))

    if [[ "$DAYS_LEFT" -lt 30 ]]; then
      printf " %b %-35s — Expires in %s days (%s)\n" "$FAIL" "$(basename "$CERT_FILE")" "$DAYS_LEFT" "$EXPIRY"
      FAILED=$((FAILED + 1))
    elif [[ "$DAYS_LEFT" -lt 60 ]]; then
      printf " %b %-35s — Expires in %s days (%s)\n" "$WARN" "$(basename "$CERT_FILE")" "$DAYS_LEFT" "$EXPIRY"
    else
      printf " %b %-35s — Valid (%s days remaining)\n" "$PASS" "$(basename "$CERT_FILE")" "$DAYS_LEFT"
    fi
  done < <(find "$KEYSTORE_DIR" -name "*.pem" -o -name "*.crt" -print0 2>/dev/null)
else
  printf " %b %-35s — Keystore dir not found: %s\n" "$WARN" "Certificates" "$KEYSTORE_DIR"
fi

# ── Summary ───────────────────────────────────────────────────────────────────
echo -e "\n${BLUE}═══════════════════════════════════════════════════${NC}"
if [[ "$FAILED" -eq 0 ]]; then
  echo -e " ${GREEN}All OPDK components are healthy.${NC}"
else
  echo -e " ${RED}${FAILED} check(s) FAILED. Investigate immediately.${NC}"
fi
echo -e "${BLUE}═══════════════════════════════════════════════════${NC}\n"

exit "$FAILED"
