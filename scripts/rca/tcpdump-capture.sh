#!/usr/bin/env bash
# =============================================================================
# tcpdump-capture.sh
# Purpose : Targeted network packet capture on the Apigee MP server to
#           diagnose TCP-level issues (RST, FIN, retransmits, TLS failures)
#           between MP and target backends.
#
# Usage   : ./tcpdump-capture.sh \
#             --target-host payments.internal.company.com \
#             --target-port 8443 \
#             --duration    60 \
#             --output      /tmp/capture.pcap
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

TARGET_HOST=""
TARGET_PORT=""
DURATION=60
OUTPUT="/tmp/apigee-capture-$(date +%Y%m%d%H%M%S).pcap"
INTERFACE="any"

while [[ $# -gt 0 ]]; do
  case $1 in
    --target-host) TARGET_HOST="$2"; shift 2 ;;
    --target-port) TARGET_PORT="$2"; shift 2 ;;
    --duration)    DURATION="$2";    shift 2 ;;
    --output)      OUTPUT="$2";      shift 2 ;;
    --interface)   INTERFACE="$2";   shift 2 ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

[[ -z "$TARGET_HOST" ]] && error "--target-host is required"
[[ -z "$TARGET_PORT" ]] && error "--target-port is required"

command -v tcpdump &>/dev/null || error "tcpdump is not installed."

# ── Resolve target IP ─────────────────────────────────────────────────────────
TARGET_IP=$(dig +short "$TARGET_HOST" | head -1 || nslookup "$TARGET_HOST" | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | tail -1)

if [[ -z "$TARGET_IP" ]]; then
  warn "Could not resolve $TARGET_HOST — using hostname in filter directly."
  FILTER="host ${TARGET_HOST} and port ${TARGET_PORT}"
else
  info "Resolved $TARGET_HOST → $TARGET_IP"
  FILTER="host ${TARGET_IP} and port ${TARGET_PORT}"
fi

info "Starting capture:"
info "  Target  : $TARGET_HOST ($TARGET_IP):$TARGET_PORT"
info "  Duration: ${DURATION}s"
info "  Output  : $OUTPUT"
info "  Filter  : $FILTER"
echo ""
warn "Run this on the MESSAGE PROCESSOR server, not your workstation."
echo ""

# ── Run capture ───────────────────────────────────────────────────────────────
timeout "$DURATION" tcpdump \
  -i "$INTERFACE" \
  -w "$OUTPUT" \
  -s 0 \
  -n \
  "$FILTER" \
  2>&1 | tee /tmp/tcpdump-stderr.txt || true

info "Capture complete. File: $OUTPUT"
echo ""
info "Analysis commands:"
echo ""
echo "  # Show all TCP RST packets (connection resets)"
echo "  tcpdump -r $OUTPUT -n 'tcp[tcpflags] & tcp-rst != 0'"
echo ""
echo "  # Show TLS ClientHello / handshake"
echo "  tcpdump -r $OUTPUT -n -A | grep -E 'TLS|SSL|Handshake'"
echo ""
echo "  # Show TCP retransmissions and connection issues"
echo "  tcpdump -r $OUTPUT -n -v | grep -E 'retransmit|dup ack|FIN|RST'"
echo ""
echo "  # Full human-readable dump (use carefully — verbose)"
echo "  tcpdump -r $OUTPUT -n -A | less"
echo ""
echo "  # Open in Wireshark on your workstation:"
echo "  scp mp-server:$OUTPUT ./capture.pcap && wireshark capture.pcap"
