# RCA Playbook — Apigee OPDK Incident Response

> **Audience:** On-call SRE, Platform Engineers  
> **Scope:** All production Apigee OPDK 4.x environments  
> **Last Updated:** 2024-11-01

---

## RCA Methodology

Every incident follows a structured 5-step RCA process:

```
1. DETECT       — Alert fires or issue reported by consumer/monitoring
2. SEPARATE     — Identify: inbound path? outbound path? or platform?
3. ISOLATE      — Use Trace + MP logs + tcpdump to pinpoint failing component
4. REPRODUCE    — Confirm fix in lower environment with Postman
5. RESOLVE      — Promote fix under change control, update runbook
```

---

## Step 1 — Separate Inbound vs Outbound

```
Inbound Path  (client → F5 → Router → Message Processor)
Outbound Path (Message Processor → TargetServer → Backend)

Quick separator:
  • Check Apigee Trace: which step shows the fault?
  • If fault.name is a POLICY name     → inbound / proxy logic issue
  • If fault.name = "ConnectTimeout"   → outbound path (MP → target)
  • If fault.name = "ReadTimeout"      → outbound path (target too slow)
  • If no trace entry at all           → Router / network issue (pre-MP)
```

---

## Step 2 — Timeout Chain Validation

Always validate the full timeout chain before concluding root cause:

```
Client timeout  >  F5 idle timeout  >  MP io.timeout  >  response.timeout
    (varies)           (65s)               (55s)              (50s)

Rule: Each layer timeout must be GREATER than the layer below it.
Violation = premature connection drop = RST = 502/504
```

**Check current values:**
```bash
# On MP server — check io.timeout
grep -r "io.timeout" /opt/apigee/customer/application/message-processor.properties

# In Apigee Management UI — check TargetServer response.timeout
# Admin → Environments → Target Servers → [name] → Edit
```

---

## Decision Trees by Error Code

### HTTP 502

```
502 Bad Gateway
  │
  ├─ MP log: SSLHandshakeException?
  │    └─ YES → TLS cert mismatch between MP truststore and target CA
  │             Fix: ./scripts/cert-rotation/rotate-keystore.sh
  │
  ├─ MP log: Connection reset?
  │    └─ YES → Keep-alive mismatch
  │             Fix: Reduce MP keepalive.timeout.millis below F5 idle timeout
  │
  ├─ tcpdump shows TCP RST from F5?
  │    └─ YES → F5 idle timeout too low — coordinate with Network team
  │
  └─ Target returned HTTP 1xx / malformed response?
       └─ YES → Backend protocol issue — escalate to backend team
```

### HTTP 503

```
503 Service Unavailable
  │
  ├─ All TargetServer instances showing unhealthy?
  │    └─ YES → Run: ./scripts/target-servers/manage-target-servers.sh --action validate
  │             Check backend server logs for crashes/restarts
  │
  ├─ MP log: thread pool exhausted?
  │    └─ YES → MP under load — check request rate vs thread pool config
  │             Short-term: scale MP pods / nodes
  │             Long-term: review HPA thresholds
  │
  └─ DNS resolution failure?
       └─ YES → nslookup <target-hostname> from MP server
                Check /etc/resolv.conf and internal DNS server health
```

### HTTP 504

```
504 Gateway Timeout
  │
  ├─ Target Grafana shows response time > response.timeout setting?
  │    └─ YES → Backend is slow
  │             Option A: Increase response.timeout (temporary)
  │             Option B: Escalate to backend team for optimization
  │
  ├─ response.timeout > io.timeout.millis?
  │    └─ YES → Configuration error — response.timeout must be < io.timeout
  │             Fix: Adjust TargetServer timeout values
  │
  └─ F5 idle timeout < MP io.timeout?
       └─ YES → F5 drops connection before MP timeout fires → 504
                Fix: Increase F5 idle timeout > MP io.timeout
                Coordinate with Network team
```

---

## Toolchain Quick Reference

```bash
# 1. Automated triage (start here for any 5xx)
./scripts/rca/triage-502-503-504.sh --env prod --proxy payments-v2 --error 504

# 2. MP log analysis
./scripts/rca/analyze-mp-logs.sh --since "2024-11-01 14:00:00" --top 20

# 3. Packet capture (run on MP server)
./scripts/rca/tcpdump-capture.sh --target-host payments.internal.com --target-port 8443 --duration 60

# 4. Health check
./scripts/health-check/opdk-health-check.sh --env prod

# 5. TargetServer validation
./scripts/target-servers/manage-target-servers.sh --action validate --env prod --org myorg
```

---

## Post-Incident Checklist

- [ ] Incident ticket updated with timeline and root cause
- [ ] Fix validated in staging with Postman collection
- [ ] Fix promoted under change control
- [ ] SLO/alert threshold reviewed — update if needed
- [ ] Runbook updated with new finding
- [ ] Post-incident review scheduled (within 1 week for P1/P2)
- [ ] Google Apigee Support ticket closed (if opened)
