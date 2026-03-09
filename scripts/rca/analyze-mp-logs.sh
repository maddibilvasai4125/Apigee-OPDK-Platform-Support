#!/usr/bin/env bash
# =============================================================================
# analyze-mp-logs.sh
# Purpose : Parse and analyze Apigee Message Processor logs to surface
#           top errors, policy faults, slow proxies, and anomalies.
#           Used for daily ops review and post-incident analysis.
#
# Usage   : ./analyze-mp-logs.sh \
#             --log-dir /opt/apigee/var/log/edge-message-processor \
#             --since   "2024-11-01 14:00:00" \
#             --top     20
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${GREEN}[INFO]${NC}  $*"; }
section() { echo -e "\n${BLUE}══════════ $* ══════════${NC}"; }

LOG_DIR="${MP_LOG_DIR:-/opt/apigee/var/log/edge-message-processor}"
SINCE=""
TOP=20

while [[ $# -gt 0 ]]; do
  case $1 in
    --log-dir) LOG_DIR="$2"; shift 2 ;;
    --since)   SINCE="$2";   shift 2 ;;
    --top)     TOP="$2";     shift 2 ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

LOG_FILE="${LOG_DIR}/system.log"
[[ ! -f "$LOG_FILE" ]] && { echo "Log file not found: $LOG_FILE"; exit 1; }

REPORT="/tmp/mp-log-analysis-$(date +%Y%m%d%H%M%S).txt"

{
  echo "================================================================"
  echo "  Apigee MP Log Analysis Report"
  echo "  Generated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
  echo "  Log file : $LOG_FILE"
  [[ -n "$SINCE" ]] && echo "  Since    : $SINCE"
  echo "================================================================"

  # ── Filter by time if provided ────────────────────────────────────────────
  if [[ -n "$SINCE" ]]; then
    LOG_DATA=$(awk -v since="$SINCE" '$0 >= since' "$LOG_FILE" 2>/dev/null || cat "$LOG_FILE")
  else
    LOG_DATA=$(cat "$LOG_FILE")
  fi

  section "1. Error Count by Type"
  echo "$LOG_DATA" | grep -oE "(ERROR|WARN|fault\.[a-zA-Z]+|[0-9]{3} [A-Z][a-zA-Z]+)" | \
    sort | uniq -c | sort -rn | head "$TOP"

  section "2. Top Fault Names (Policy Failures)"
  echo "$LOG_DATA" | grep -oE "fault\.name=[a-zA-Z]+" | \
    sort | uniq -c | sort -rn | head "$TOP"

  section "3. Top Proxies in Error Logs"
  echo "$LOG_DATA" | grep -E "ERROR|fault" | \
    grep -oE "apiproxy=[a-zA-Z0-9_-]+" | \
    sort | uniq -c | sort -rn | head "$TOP"

  section "4. Timeout Indicators"
  echo "$LOG_DATA" | grep -iE "timeout|timed out|SocketTimeout|io\.timeout" | \
    tail -20

  section "5. Connection Issues (Reset / Refused / TLS)"
  echo "$LOG_DATA" | grep -iE "Connection reset|Connection refused|SSLHandshake|certificate" | \
    tail -20

  section "6. DNS Failures"
  echo "$LOG_DATA" | grep -iE "UnknownHost|Name or service not known|DNS" | \
    tail -10

  section "7. Thread Pool / Capacity Warnings"
  echo "$LOG_DATA" | grep -iE "thread pool|queue full|executor|rejected" | \
    tail -10

  section "8. Recent ERROR Lines (last 30)"
  echo "$LOG_DATA" | grep "ERROR" | tail -30

  echo ""
  echo "================================================================"
  echo "  End of Report"
  echo "================================================================"

} | tee "$REPORT"

info "Report saved: $REPORT"
