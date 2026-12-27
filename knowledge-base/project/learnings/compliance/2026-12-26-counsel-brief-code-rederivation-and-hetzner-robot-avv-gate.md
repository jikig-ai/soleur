---
title: "Re-deriving external counsel briefs from live HEAD code and verifying bare-metal vs. Cloud AVV scope"
date: 2026-12-26
category: compliance
tags: [gdpr, eprivacy, dpia, counsel-brief, avv, hetzner, credential-broker, review]
module: knowledge-base/legal
---

# Re-deriving External Counsel Briefs From Live `HEAD` Code and Verifying Bare-Metal vs. Cloud AVV Scope

## Context

While assembling the `D7-02b` external French counsel retention pack (`knowledge-base/legal/audits/2026-12-26-d7-02b-french-counsel-retention-pack.md`, Ref `#9853`, `#9773`, `#14404`), two subtle compliance accuracy gaps surfaced during CLO deepen-plan review and the 3-seat adversarial review panel (`legal-compliance-auditor`, `security-sentinel`, `user-impact-reviewer`).

## Root Causes & Findings

1. **Prior DPIA screening memos lag shipped code when spike assumptions are retired:**
   Copying data-flow descriptions from an earlier screening memo (`2026-11-18`) carried forward retired spike assumptions — GraphQL mutation parsing, raw REST query-string persistence, a per-session forwarder route log (`SOLEUR_EGRESS_ROUTE`), a `client_auth` field, and proxy `action`/`error` text scrubbing — while omitting real shipped `HEAD` behavior:
   - `matchPolicy` / `canonical.ts` (`VEND_REST_ENDPOINTS`) currently refuse all GraphQL requests (`graphql-refused`) and query-bearing REST writes fail-closed.
   - `VEND_AUDIT_KEYS` has strictly 11 keys (`info`-level vends stay on host `journald` while `warn`-level refusals ship to Better Stack/Sentry); `egress-forwarder.mjs` emits only closed-set session anomaly events (`FORWARDER_EVENT_OPS`), whereas the Squid egress gateway (`soleur_json` in `egress-gateway-squid.conf`) ships **all** allow/deny connection lines (workspace-attributed, with resolved IP and internal client address) to Better Stack for 90 days; and `scrubChildLine` drops non-JSON lines, `action`, and `error` text completely before `journald`.
   - `createBrokerChannelDepsFactory` / `projectLiveApproval` scopes `listLive` strictly to that session's own requester and credential-broker tool rows.
2. **Same-provider Art. 28 AVV coverage does not automatically cross product lines (Cloud vs. Robot bare metal):**
   When broadening a counsel brief to cover both EU Hetzner Cloud (`gVisor`/`runsc`) and Hetzner Robot bare metal (`Kata Containers`/`Cloud Hypervisor`), checking `dpa-verification-memo.md` and `expenses.md` revealed that the `2026-03-19` Hetzner Online GmbH AVV was executed via **Hetzner Cloud Console**, with Robot bare-metal coverage unverified (`D7-G1-AVV`).

## Prevention

- Always verify every technical data-flow row in an outbound counsel brief directly against live `HEAD` code (`vend-audit-keys.ts`, `line-scrub.ts`, `canonical.ts`, `egress-forwarder.mjs`, `egress-gateway-squid.conf`, `vector.toml`, `channel-deps.ts`, `sub-processors.md`), separating current fail-closed code behavior from any optional future-expansion ceiling.
- Before asserting existing Art. 28 DPA/AVV coverage for a new compute product line from an incumbent vendor (e.g., Hetzner Cloud vs. Hetzner Robot), verify the execution surface in `dpa-verification-memo.md` and gate any personal data on written AVV verification/execution (`D7-G1-AVV`).
- Check US corporate domicile + Chapter V safeguards uniformly across all sub-processors in the brief (e.g., Supabase Inc, Better Stack Inc, Resend Inc), not only log vendors.
