# Enterprise Apigee OPDK Platform — API Operations & Incident Response

> **Production-grade Apigee OPDK operations playbook covering end-to-end incident response, proxy development standards, analytics, security hygiene, and developer lifecycle management — built for scale, reliability, and governance.**

---

## Table of Contents

- [Overview](#overview)
- [Platform Architecture](#platform-architecture)
- [Repository Structure](#repository-structure)
- [Incident Response & RCA](#incident-response--rca)
- [Proxy Development Standards](#proxy-development-standards)
- [Caching Strategy](#caching-strategy)
- [Security & Certificate Management](#security--certificate-management)
- [KVM Utility Proxy](#kvm-utility-proxy)
- [Analytics & Reporting](#analytics--reporting)
- [Developer & App Lifecycle](#developer--app-lifecycle)
- [Target Server Management](#target-server-management)
- [Operations Governance](#operations-governance)
- [Contributing](#contributing)

---

## Overview

This repository contains all operational scripts, proxy policies, analytics tooling, runbooks, and governance frameworks for running a **production Apigee OPDK (On-Premises Deployment Kit)** gateway platform.

### What This Platform Covers

| Domain | Capabilities |
|---|---|
| **Incident Response** | RCA playbooks for 502/503/504, timeout triage, tcpdump/trace analysis |
| **Proxy Standards** | OAuth2, JWT, conditional flows, unified fault rules, error contracts |
| **Caching** | ResponseCache + KVM-backed Lookup/Populate Cache patterns |
| **Security** | Keystore/truststore rotation, IP allowlisting, F5/proxy tier routing |
| **Analytics** | Monthly traffic/error dashboards, Power Query reports, MP log analysis |
| **Developer Lifecycle** | App onboarding, API key issuance/rotation, marketplace readiness |
| **Target Servers** | TargetServer management, health checks, timeout alignment |
| **KVM Utility** | Break-glass KVM reader with strict RBAC for encrypted values |
| **Governance** | SLO/alert tuning, DR drills, runbooks, Google Support engagement |

---

## Platform Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                     APIGEE OPDK — PRODUCTION TOPOLOGY                       │
│                                                                             │
│   ┌─────────────────────────────────────────────────────────────────────┐   │
│   │                        INBOUND PATH                                 │   │
│   │                                                                     │   │
│   │  Client → F5 LTM → Web Proxy Tier → Apigee Router → Message         │   │
│   │                                                       Processor     │   │
│   └──────────────────────────────────┬──────────────────────────────────┘   │
│                                      │                                      │
│   ┌──────────────────────────────────▼──────────────────────────────────┐   │
│   │                     MESSAGE PROCESSOR                               │   │
│   │                                                                     │   │
│   │  PreFlow → Conditional Flows → PostFlow → FaultRules                │   │
│   │    │                                                                │   │
│   │    ├── sf-auth        (OAuth2 / API Key / JWT)                      │   │
│   │    ├── sf-logging     (Structured JSON → Splunk/Grafana)            │   │
│   │    ├── sf-error       (Unified Fault Rules + Error Contracts)       │   │
│   │    ├── Cache Layer    (ResponseCache / Lookup+Populate)             │   │
│   │    └── KVM            (Encrypted config / credentials)              │   │
│   └──────────────────────────────────┬──────────────────────────────────┘   │
│                                      │                                      │
│   ┌──────────────────────────────────▼──────────────────────────────────┐   │
│   │                      OUTBOUND PATH (Target Servers)                 │   │
│   │                                                                     │   │
│   │  TargetServer  →  Backend APIs  (keep-alive / timeout aligned)      │   │
│   │  (migrated from MuleSoft / Forum Sentry)                            │   │
│   └─────────────────────────────────────────────────────────────────────┘   │
│                                                                             │
│   ┌──────────────┐  ┌──────────────┐  ┌──────────────┐                      │
│   │  PostgreSQL  │  │    Grafana   │  │  Power Query │                      │
│   │  (Analytics) │  │  Dashboards  │  │   Reports    │                      │
│   └──────────────┘  └──────────────┘  └──────────────┘                      │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Timeout Architecture — Inbound vs Outbound

```
Client ──[connect timeout]──► Router ──[io.timeout]──► MP ──[connect.timeout]──► Target
         (F5 / LB side)                               (MP)   (response.timeout)
```

| Timeout | Layer | Recommended Value | Notes |
|---|---|---|---|
| `connection.timeout.millis` | MP → Target | 3000ms | TCP connect to backend |
| `io.timeout.millis` | MP | 55000ms | Total request I/O budget |
| `response.timeout` | TargetServer | 50000ms | Backend response window |
| F5 idle timeout | LB | 60000ms | Must be > MP total |
| Keep-alive (backend) | TargetServer | match backend | Prevent premature resets |

---

## Repository Structure

```
enterprise-apigee-opdk-platform/
│
├── README.md                              # This file
│
├── scripts/
│   ├── rca/
│   │   ├── triage-502-503-504.sh          # Automated 5xx error triage
│   │   ├── analyze-mp-logs.sh             # Message Processor log analysis
│   │   └── tcpdump-capture.sh             # Network packet capture helper
│   │
│   ├── health-check/
│   │   └── opdk-health-check.sh           # Full OPDK component health check
│   │
│   ├── cert-rotation/
│   │   └── rotate-keystore.sh             # Zero-downtime keystore/truststore rotation
│   │
│   ├── kvm-utility/
│   │   └── read-encrypted-kvm.sh          # Break-glass KVM reader (RBAC-gated)
│   │
│   └── target-servers/
│       └── manage-target-servers.sh       # Create/update/validate TargetServers
│
├── policies/
│   ├── oauth2/
│   │   ├── OAuthV2-VerifyAccessToken.xml  # OAuth2 token verification
│   │   └── OAuthV2-GenerateAccessToken.xml # Token minting
│   │
│   ├── jwt/
│   │   ├── JWT-VerifyToken.xml            # JWT signature + expiry validation
│   │   └── JWT-GenerateToken.xml          # JWT minting with claims
│   │
│   ├── cache/
│   │   ├── ResponseCache.xml             # Full response caching
│   │   ├── LookupCache.xml               # KVM-backed cache lookup
│   │   └── PopulateCache.xml             # Cache population policy
│   │
│   ├── fault-handling/
│   │   ├── RaiseFault-Standard.xml       # Unified error response contract
│   │   └── FaultRules.xml                # Global fault rule ordering
│   │
│   └── shared-flows/
│       ├── sf-error-handling/            # Centralized error normalization
│       └── sf-logging/                   # Structured JSON logging
│
├── proxies/
│   └── kvm-utility-proxy/                # Break-glass KVM reader proxy
│       ├── apiproxy/
│       │   ├── KVMUtility.xml
│       │   ├── policies/
│       │   └── proxies/
│       └── README.md
│
├── analytics/
│   ├── dashboards/
│   │   └── grafana-opdk-dashboard.json   # Grafana: traffic, errors, latency
│   └── reports/
│       └── monthly-report-template.md    # Monthly analytics report template
│
├── kubernetes/
│   └── monitoring/
│       └── prometheus-alerts.yaml        # Prometheus alert rules for OPDK
│
└── docs/
    ├── rca-playbook.md                   # RCA methodology + 5xx decision tree
    ├── timeout-matrix.md                 # All timeout values per environment
    ├── cert-rotation-runbook.md          # Step-by-step cert rotation
    ├── developer-lifecycle.md            # App onboarding + API key management
    └── ops-governance.md                 # SLO tuning, DR drills, change control
```

---

## Incident Response & RCA

### 5xx Error Decision Tree

```
502/503/504 Reported
       │
       ├─ Is it inbound (client→MP) or outbound (MP→target)?
       │         │
       │    ┌────▼───────────────────────────────────────┐
       │    │  Check: MP logs → search for fault.name    │
       │    │  Check: Trace tool → identify failing step │
       │    └────────────────────────────────────────────┘
       │
       ├─ 502 Bad Gateway
       │    └─ Target returned malformed response
       │       → tcpdump on MP → target port
       │       → Check keep-alive mismatch
       │       → Check TLS handshake failure
       │
       ├─ 503 Service Unavailable
       │    └─ No healthy target / MP overload
       │       → Check TargetServer health check logs
       │       → Check MP thread pool exhaustion
       │       → Check DNS resolution failure
       │
       └─ 504 Gateway Timeout
            └─ Target did not respond in time
               → Compare response.timeout vs backend SLA
               → Check io.timeout.millis value
               → tcpdump to verify TCP RST or silence
```

### RCA Toolchain

| Tool | Purpose | Location |
|---|---|---|
| Apigee Trace | Policy-level execution trace | Apigee Management UI |
| `tcpdump` | Network-level packet analysis | `scripts/rca/tcpdump-capture.sh` |
| MP Logs | Message Processor system logs | `scripts/rca/analyze-mp-logs.sh` |
| PostgreSQL | Analytics query for error trends | Apigee analytics DB |
| Grafana | Visual traffic + error dashboards | `analytics/dashboards/` |
| Postman | Fix reproduction and validation | Collections in `analytics/` |

---

## Proxy Development Standards

### Policy Execution Order (Fail-Fast Pattern)

```
PreFlow Request:
  1. sf-auth          ← Authenticate first — reject early
  2. sf-logging-start ← Capture request metadata
  3. LookupCache      ← Serve from cache if hit
  4. [Conditional Flows — business logic]
  5. PopulateCache    ← Cache successful responses

PostFlow Response:
  6. sf-logging-end   ← Log latency + status
  7. [Response transforms]

FaultRules (ordered):
  1. Authentication errors  → 401
  2. Authorization errors   → 403
  3. Quota exceeded         → 429
  4. Target errors          → 502/503/504
  5. Default catch-all      → 500
```

### Unified Error Contract

All proxies return a consistent JSON error envelope:

```json
{
  "error": {
    "code": 401,
    "status": "UNAUTHORIZED",
    "message": "Human-readable message for API consumers.",
    "details": [{
      "reason": "TokenExpired",
      "domain": "apigee",
      "correlationId": "abc-123-xyz"
    }]
  }
}
```

---

## Caching Strategy

| Cache Type | Policy | Use Case | TTL |
|---|---|---|---|
| **ResponseCache** | `ResponseCache.xml` | Full GET response caching | 5–15 min |
| **LookupCache** | `LookupCache.xml` | KVM-backed token/config lookup | 10–30 min |
| **PopulateCache** | `PopulateCache.xml` | Store access tokens post-mint | token TTL - 60s |

### Token Overhead Reduction Pattern

```
Request arrives
     │
     ▼
LookupCache (key = client_id + scope)
     │
     ├─ CACHE HIT  → Skip token mint → forward cached token → saves ~100ms
     │
     └─ CACHE MISS → Mint new token → PopulateCache → forward token
```

---

## Security & Certificate Management

### Certificate Rotation (Zero-Downtime)

```bash
# Full zero-downtime rotation
./scripts/cert-rotation/rotate-keystore.sh \
  --env        prod \
  --alias      apigee-ssl-cert \
  --new-cert   /path/to/new-cert.pem \
  --new-key    /path/to/new-key.pem
```

The script follows a **blue/green keystore strategy**:
1. Create new keystore with new certificate
2. Update virtual host reference to new keystore
3. Validate TLS handshake on all Routers
4. Delete old keystore only after validation passes

### IP Allowlisting

Managed via `AccessControl` policy — environment-specific IP ranges stored in KVM:

```xml
<AccessControl name="AC-AllowList">
    <IPRules noRuleMatchAction="DENY">
        <MatchRule action="ALLOW">
            <SourceAddress mask="{kvm.allowed_cidr_1}"/>
        </MatchRule>
    </IPRules>
</AccessControl>
```

---

## KVM Utility Proxy

A dedicated **break-glass proxy** for reading encrypted KVM values during incidents.
Access is strictly controlled via RBAC — only on-call SREs with the `kvm-reader` role can invoke it.

```bash
# Read an encrypted KVM value (requires SRE token)
curl -X GET \
  "https://api.company.com/kvm-utility/v1/read" \
  -H "Authorization: Bearer $SRE_TOKEN" \
  -H "x-kvm-map: prod-secrets" \
  -H "x-kvm-key: target-api-key"
```

> **Security Controls:**
> - OAuth2 token required (non-delegatable)
> - Caller must hold `kvm-reader` Apigee role
> - All accesses logged with timestamp, caller identity, and key name
> - No KVM values are cached or stored in response logs

---

## Analytics & Reporting

### Monthly Report Contents

- Top 10 proxies by traffic volume
- Top 10 proxies by error rate (5xx + 4xx breakdown)
- Latency trend (p50/p95/p99 per proxy)
- New vs returning developer apps
- Quota breach incidents
- SLO compliance summary

### Grafana Dashboard Panels

- Request rate (RPS) — all environments
- Error rate heatmap (proxy × time)
- Latency percentiles (p50/p95/p99)
- Target server response times
- Cache hit/miss ratio
- Active developer apps

---

## Developer & App Lifecycle

### Onboarding Checklist

```
New Developer/App Onboarding
  ├─ [ ] Developer account created in Apigee Management UI
  ├─ [ ] App registered and linked to correct API Products
  ├─ [ ] API key issued and communicated via secure channel
  ├─ [ ] OAuth2 client credentials configured (if applicable)
  ├─ [ ] Rate limits set at API Product level (not hardcoded in proxy)
  ├─ [ ] Developer briefed on error contract and retry guidance
  └─ [ ] App listed in marketplace (if external-facing)

API Key Rotation
  ├─ [ ] Generate new key pair in Management UI
  ├─ [ ] Communicate new key to developer (grace period = 7 days)
  ├─ [ ] Monitor old key traffic drops to zero
  └─ [ ] Revoke old key after confirmed cutover
```

---

## Target Server Management

All backends are registered as **TargetServers** — no hardcoded URLs in proxies.

```bash
# Register a new TargetServer
./scripts/target-servers/manage-target-servers.sh \
  --action  create \
  --name    payments-backend \
  --host    payments.internal.company.com \
  --port    8443 \
  --ssl     true \
  --env     prod
```

### Timeout Alignment Checklist

Before registering any new TargetServer:
- [ ] Confirmed backend P99 response time with owning team
- [ ] Set `connection.timeout.millis` = 3000ms
- [ ] Set `response.timeout` = backend P99 + 20% buffer
- [ ] Enabled health check endpoint (`/health` or `/ping`)
- [ ] Keep-alive settings match backend web server config
- [ ] Validated with Postman in lower environments first

---

## Operations Governance

### Change Control Flow

```
Development → Code Review (2 approvals) → Staging Deploy
  → Smoke Test → Load Test (if traffic-heavy) → Change Ticket
  → Prod Deploy (change window) → Post-deploy Validation → Close Ticket
```

### SLO Definitions

| Metric | Target | Alert Threshold |
|---|---|---|
| API Availability | 99.9% | < 99.5% triggers P1 |
| p99 Latency | < 2s | > 2s for 5min triggers P2 |
| 5xx Error Rate | < 0.1% | > 0.5% for 5min triggers P1 |
| Certificate Expiry | > 30 days | < 30 days triggers P3 |

### Google Apigee Support Engagement

When escalating to Google Apigee Support:
1. Collect: Trace XML, MP logs (`/opt/apigee/var/log/edge-message-processor/`), timestamps
2. Reproduce in lower environment where possible
3. Open ticket with: Apigee version, topology, steps to reproduce, logs attached
4. Validate fix in staging → promote under change control

---

## 👤 Author

**Bilva Sai Eswar Maddi**

- 🐙 GitHub: [@maddibilvasai4125](https://github.com/maddibilvasai4125)
- 💼 LinkedIn: [Bilva Sai Eswar Maddi](https://www.linkedin.com/in/bilva-sai-eswar-maddi/)
- 📧 Email: catchbilvasaieswar@gmail.com
- 🌐 Portfolio: [My Portfolio](https://bilvasaieswarmaddi.com/)

---