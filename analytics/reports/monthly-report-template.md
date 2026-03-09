# Monthly Apigee Analytics Report
**Period   :** [MONTH YEAR]  
**Prepared by :** Platform Engineering  
**Audience :** Product, SRE, Engineering Leadership  

---

## Executive Summary

| Metric | This Month | Last Month | Trend |
|---|---|---|---|
| Total API Calls | [X,XXX,XXX] | [X,XXX,XXX] | ↑/↓ X% |
| Overall Error Rate (5xx) | [X.XX%] | [X.XX%] | ↑/↓ |
| p99 Latency (avg across proxies) | [XXXms] | [XXXms] | ↑/↓ |
| SLO Compliance (99.9% target) | [XX.XX%] | [XX.XX%] | ✅/⚠️ |
| Active Developer Apps | [XXX] | [XXX] | ↑/↓ |
| P1/P2 Incidents | [X] | [X] | ↑/↓ |

---

## Top 10 Proxies by Traffic Volume

| Rank | Proxy | Calls | % of Total | Avg Latency |
|---|---|---|---|---|
| 1 | payments-v2 | [X,XXX,XXX] | XX% | XXXms |
| 2 | identity-v1 | | | |
| 3 | products-v3 | | | |

---

## Top 10 Proxies by Error Rate (5xx)

| Rank | Proxy | Error Rate | Error Count | Primary Fault |
|---|---|---|---|---|
| 1 | [proxy-name] | X.XX% | [XXXX] | [fault.name] |

> **Regressions vs Last Month:** [List any proxy whose error rate increased > 0.5% MoM]

---

## Latency Trend (p95 / p99)

| Proxy | p95 This Month | p99 This Month | p99 Last Month | SLO Breach? |
|---|---|---|---|---|
| payments-v2 | XXXms | XXXms | XXXms | No |

---

## Incidents Summary

| Date | Severity | Proxy | Duration | Root Cause | Status |
|---|---|---|---|---|---|
| [DATE] | P1 | [proxy] | [X min] | [brief RCA] | Resolved |

---

## Cache Performance

| Cache | Hit Rate | Miss Rate | Avg TTL |
|---|---|---|---|
| response-cache | XX% | XX% | XXXs |
| token-cache | XX% | XX% | XXXs |

---

## Developer Ecosystem

| Metric | Count |
|---|---|
| New Developer Apps Onboarded | [X] |
| Apps Decommissioned | [X] |
| API Key Rotations | [X] |
| Quota Breach Incidents | [X] |

---

## Action Items for Next Month

| # | Action | Owner | Due |
|---|---|---|---|
| 1 | [action] | [name] | [date] |

---

*Generated using Power Query + MP log analysis pipeline*  
*Data source: Apigee Analytics (PostgreSQL) + Message Processor logs*
