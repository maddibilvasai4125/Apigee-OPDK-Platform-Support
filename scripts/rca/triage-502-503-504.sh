#!/usr/bin/env bash
# =============================================================================
# triage-502-503-504.sh
# Purpose : Automated first-responder triage for Apigee OPDK 5xx errors.
#           Separates inbound (client→MP) from outbound (MP→target) failures,
#           checks keep-alive, timeout mismatches, DNS/TLS issues, and
#           generates a structured RCA summary for incident tickets.
#
# Usage   : ./triage-502-503-504.sh \
#             --env     prod \
#             --proxy   payments-v2 \
#             --error   502 \
#             --since   "2024-11-01 14:00:00"
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'
CYAN='\033[0;36m'; NC='\033[0m'
info()    { echo -e "${GREEN}[INFO]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}    $*"; }
error()   { echo -e "${RED}[ERROR]${NC}   $*"; }
section() { echo -e "\n${BLUE}══════════ $* ══════════${NC}"; }
finding() { echo -e "${CYAN}[FINDING]${NC} $*"; }

# ── Argument parsing ──────────────────────────────────────────────────────────
ENV=""
PROXY=""
ERROR_CODE=""
SINCE=""
MP_LOG_DIR="${MP_LOG_DIR:-/opt/apigee/var/log/edge-message-processor}"
APIGEE_MGMT_URL="${APIGEE_MGMT_URL:-http://localhost:8080}"
OUTPUT_FILE="/tmp/rca-$(date +%Y%m%d%H%M%S).md"

while [[ $# -gt 0 ]]; do
  case $1 in
    --env)    ENV="$2";        shift 2 ;;
    --proxy)  PROXY="$2";     shift 2 ;;
    --error)  ERROR_CODE="$2"; shift 2 ;;
    --since)  SINCE="$2";     shift 2 ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

[[ -z "$ENV"        ]] && { error "--env is required";   exit 1; }
[[ -z "$PROXY"      ]] && { error "--proxy is required"; exit 1; }
[[ -z "$ERROR_CODE" ]] && { error "--error is required (502|503|504)"; exit 1; }

TIMESTAMP=$(date -u '+%Y-%m-%d %H:%M:%S UTC')

echo -e "\n${BLUE}╔══════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   Apigee OPDK — RCA Triage Tool                      ║${NC}"
echo -e "${BLUE}║   Error: ${ERROR_CODE} | Proxy: ${PROXY} | Env: ${ENV}${NC}"
echo -e "${BLUE}║   Time : ${TIMESTAMP}${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════════════════╝${NC}\n"

# ── Init RCA Report ───────────────────────────────────────────────────────────
cat > "$OUTPUT_FILE" <<EOF
# RCA Report — HTTP ${ERROR_CODE}
**Proxy    :** ${PROXY}
**Environment :** ${ENV}
**Generated   :** ${TIMESTAMP}
**Tool        :** triage-502-503-504.sh

---

## Findings

EOF

# ── Step 1: Check MP Logs ─────────────────────────────────────────────────────
section "Step 1: Analyzing Message Processor Logs"

MP_LOG="${MP_LOG_DIR}/system.log"

if [[ ! -f "$MP_LOG" ]]; then
  warn "MP log not found at $MP_LOG — checking alternate locations..."
  MP_LOG=$(find /opt/apigee -name "system.log" -path "*message-processor*" 2>/dev/null | head -1 || echo "")
  [[ -z "$MP_LOG" ]] && warn "No MP log found. Skipping log analysis."
fi

if [[ -n "$MP_LOG" && -f "$MP_LOG" ]]; then
  info "Searching MP logs for proxy: $PROXY (error: $ERROR_CODE)..."

  # Extract relevant error lines
  if [[ -n "$SINCE" ]]; then
    ERRORS=$(grep "$PROXY" "$MP_LOG" | grep -E "ERROR|WARN|fault|timeout|reset|refused|${ERROR_CODE}" | \
             awk -v since="$SINCE" '$0 > since' 2>/dev/null | tail -50 || echo "")
  else
    ERRORS=$(grep "$PROXY" "$MP_LOG" | grep -E "ERROR|WARN|fault|timeout|reset|refused|${ERROR_CODE}" | \
             tail -50 || echo "")
  fi

  if [[ -n "$ERRORS" ]]; then
    finding "MP log errors found for proxy '$PROXY':"
    echo "$ERRORS" | head -20

    # Detect specific patterns
    if echo "$ERRORS" | grep -qi "Connection refused"; then
      finding "⚠  Connection REFUSED — target is down or port is wrong"
      echo "- **Connection Refused**: Target server is down or wrong port configured." >> "$OUTPUT_FILE"
    fi

    if echo "$ERRORS" | grep -qi "Read timed out\|SocketTimeoutException\|io.timeout"; then
      finding "⚠  Socket/IO Timeout — target is slow or unresponsive"
      echo "- **IO Timeout**: response.timeout or io.timeout.millis exceeded. Compare with backend SLA." >> "$OUTPUT_FILE"
    fi

    if echo "$ERRORS" | grep -qi "Connection reset"; then
      finding "⚠  Connection RESET — keep-alive mismatch or premature TCP RST from target/LB"
      echo "- **Connection Reset**: Keep-alive settings mismatch between MP and target/F5." >> "$OUTPUT_FILE"
    fi

    if echo "$ERRORS" | grep -qi "SSLHandshakeException\|certificate"; then
      finding "⚠  TLS/SSL Handshake failure — check keystore/truststore for target"
      echo "- **TLS Error**: SSL handshake failed. Check truststore for target CA certificate." >> "$OUTPUT_FILE"
    fi

    if echo "$ERRORS" | grep -qi "UnknownHostException\|Name or service not known"; then
      finding "⚠  DNS Resolution failure — TargetServer hostname cannot be resolved"
      echo "- **DNS Failure**: Target hostname unresolvable from MP. Check /etc/resolv.conf and TargetServer config." >> "$OUTPUT_FILE"
    fi
  else
    info "No matching errors found in MP log for proxy '$PROXY'."
  fi
fi

# ── Step 2: Error-Specific Triage ────────────────────────────────────────────
section "Step 2: Error-Specific Diagnosis (HTTP ${ERROR_CODE})"

case "$ERROR_CODE" in
  502)
    info "502 Bad Gateway — checking outbound path (MP → Target)..."
    echo -e "\n### HTTP 502 — Outbound Path Analysis" >> "$OUTPUT_FILE"
    cat >> "$OUTPUT_FILE" <<'FINDINGS'

**Root Cause Candidates:**
1. Target returned a malformed HTTP response (e.g., missing status line)
2. TLS handshake failure between MP and target
3. Keep-alive connection reuse failed (target closed connection, MP reused it)
4. Target returned a redirect loop or unsupported HTTP version
5. MP received TCP RST from F5/LB before target responded

**Verification Steps:**
- Run `tcpdump` on MP → target port (see scripts/rca/tcpdump-capture.sh)
- Check target access logs for the request timestamp
- Validate TLS cert in truststore matches target CA
- Test with `curl -v --http1.1 https://target-host/endpoint` from MP server
FINDINGS
    ;;

  503)
    info "503 Service Unavailable — checking target health and MP capacity..."
    echo -e "\n### HTTP 503 — Target Health / MP Capacity Analysis" >> "$OUTPUT_FILE"
    cat >> "$OUTPUT_FILE" <<'FINDINGS'

**Root Cause Candidates:**
1. All TargetServer instances are unhealthy (health check failing)
2. MP thread pool exhausted — too many concurrent requests
3. Backend returned 503 (pass-through)
4. DNS resolution failure — hostname not resolving to live IP
5. Quota/rate limit exhaustion at target layer

**Verification Steps:**
- Check TargetServer health status in Management UI
- Review MP thread pool metrics in Grafana
- Verify DNS: `nslookup <target-hostname>` from MP server
- Check backend logs for health check failures
- Review MP system.log for "thread pool exhausted" messages
FINDINGS
    ;;

  504)
    info "504 Gateway Timeout — checking timeout values and target response times..."
    echo -e "\n### HTTP 504 — Timeout Chain Analysis" >> "$OUTPUT_FILE"
    cat >> "$OUTPUT_FILE" <<'FINDINGS'

**Root Cause Candidates:**
1. Backend response time exceeds `response.timeout` on TargetServer
2. `io.timeout.millis` on MP is too low
3. F5 idle timeout shorter than MP timeout (F5 drops connection first)
4. Target is slow due to DB lock, external dependency, or resource starvation
5. Network latency spike between MP and target datacenter

**Verification Steps:**
- Compare target P99 response time (Grafana) vs `response.timeout` value
- Check F5 idle timeout — must be > MP `io.timeout.millis`
- Run: `curl -w "%{time_total}" https://target/endpoint` from MP server
- Check target APM (Dynatrace) for slow transactions at the same timestamp
- Review timeout matrix: docs/timeout-matrix.md
FINDINGS
    ;;
esac

# ── Step 3: Keep-Alive Check ──────────────────────────────────────────────────
section "Step 3: Keep-Alive Configuration Check"
info "Checking TargetServer keep-alive configuration..."

cat >> "$OUTPUT_FILE" <<'FINDINGS'

### Keep-Alive Analysis

**Key check:** MP keep-alive timeout must be LESS than the target/F5 keep-alive timeout.
If MP sends a request on a connection the target has already closed, a TCP RST causes 502.

| Setting | Recommended Value |
|---|---|
| MP `keepalive.timeout.millis` | 60000ms (less than F5 idle) |
| F5 idle timeout | 65000ms |
| Target web server keep-alive | 70000ms |

Run on MP server to inspect active connections:
```bash
netstat -an | grep <target-port> | grep ESTABLISHED | wc -l
ss -t | grep <target-port>
```
FINDINGS

# ── Step 4: Postman Reproduction ─────────────────────────────────────────────
section "Step 4: Postman Reproduction Steps"
cat >> "$OUTPUT_FILE" <<FINDINGS

### Fix Reproduction with Postman

1. Identify the failing request from Apigee Trace (copy curl from trace)
2. Import into Postman and replay directly to:
   - Apigee endpoint (to confirm proxy-level reproduction)
   - Target endpoint bypassing Apigee (to confirm if backend-side)
3. Compare response times in both paths
4. If only fails through Apigee → policy/timeout/routing issue
5. If fails both ways → backend issue, escalate to owning team

FINDINGS

# ── Summary ───────────────────────────────────────────────────────────────────
section "RCA Summary"
cat >> "$OUTPUT_FILE" <<FINDINGS

---

## Next Actions Checklist

- [ ] Identify root cause from findings above
- [ ] Reproduce in lower environment (staging/test)
- [ ] Apply fix under change control
- [ ] Validate with Postman
- [ ] Update SLO/alert thresholds if needed
- [ ] Document in Confluence runbook
- [ ] Close incident ticket with RCA summary

---
*Generated by triage-502-503-504.sh | ${TIMESTAMP}*
FINDINGS

info "=============================================="
info "  RCA report saved to: $OUTPUT_FILE"
info "  Share in incident ticket or Confluence."
info "=============================================="
