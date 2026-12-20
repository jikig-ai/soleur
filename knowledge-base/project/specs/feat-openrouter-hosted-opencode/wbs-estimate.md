---
date: 2026-12-20
branch: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
status: draft-pending-cto-cfo-review
---

# Bottom-Up WBS Estimate — OpenRouter hosted OpenCode

## Status and Method

This is a **draft estimate for CTO/CFO review, not an approved range or schedule commitment**. CTO T25 withdrew the 10–18-day envelope and every component range. Phases 1–3 remain **UNESTIMATED** until this package-level work is reviewed.

Method required by T25:

- Assign every capability and acceptance criterion one owner and one unique work package.
- Classify each package as existing unchanged, reuse with adaptation, net-new, or external dependency.
- Include adaptation, integration, threat modeling, migrations, positive and negative tests, telemetry, operational evidence, and documentation in the owning package.
- Count shared suites once in P18. Later phases include only their provider-specific deltas.
- Sum unique packages for engineering person-days; derive elapsed schedule from the critical path, not from file count.
- Recalibrate from Phase 1 actuals and after any binary, model, package, host, or recovery-scope change.

Ranges are broad because the production broker, atomic ledger, second-order sandbox, strict boot proof, and Connect recovery design have no implementation actuals. They are not converted from the 174 implementation paths.

## Unique Engineering Work Packages

| ID | Phase | Package and acceptance link | Class | Owner | Engineering person-days | Dependencies / exclusions |
|---|---|---|---|---|---:|---|
| P1 | 1 | Provider union/config/validator, migration 207, and server-gated `/api/services` write path with forged-request tests (AC2) | Reuse with adaptation | Web platform engineering | 2–4 | Existing provider registry and rollout flags; `/api/keys` unchanged |
| P2 | 1 | Dedicated legacy-consumer exclusion and independent deny census (AC2) | Reuse with adaptation | Web platform engineering | 1–2 | CTO T1; no `EXCLUDED_FROM_SERVICES_UI` use |
| P3 | 1 | Synthetic route/register/egress/settings fixtures with default-deny preserved (AC3) | Reuse with adaptation | Web platform engineering | 1–2 | Synthesized data only; no production hosts or credentials |
| P4 | 1 | Constrained atomic versioned model-config writer and tests (AC1) | Net-new mechanism on existing launcher boundary | OpenCode engineering | 2–4 | CTO T2; required `writeOpencodeModelConfig` / `readOpencodeEffectiveConfig` interfaces |
| P5 | 1 | Synthetic ADR/C4 sources, generated model, and affected suites (AC14) | Reuse with adaptation | Architecture engineering | 1–2 | C4 baseline parity 13/13; generated file never hand-edited |
| P6 | 2 | Binding-provenance contract, persistence, registry/runtime checks, and migration 209 (AC4) | Reuse with adaptation plus new migration | OpenCode engineering | 3–5 | CTO T2; historical migrations 138/141 unchanged; old-shape refusal preserves cancel/erase |
| P7 | 2 | Production credential/inference broker with exact lease/config/model/endpoint/egress verification (AC5) | Net-new mechanism on existing custody/lease interfaces | OpenCode engineering | 4–7 | CTO T3; env shape synthetic-only; no alternate credential path |
| P8 | 2 | Atomic per-request cap ledger, migration 208, reservation/settlement/reconciliation (AC5) | Net-new ledger on existing cost interfaces | OpenCode + data engineering | 4–7 | CTO T3/T5; default-zero tenant budgets; unknown cost blocks paid requests |
| P9 | 2 | Authoritative workspace/organization residency and explicit data-class loaders (AC5/AC10) | Reuse with adaptation | OpenCode + compliance engineering | 2–3 | Unknown remains EU and `euEligible=false`; CLO accepts data map separately |
| P10 | 2 | Second-order sandbox measured equivalent or full #9773 (AC6) | External boundary qualification plus adaptation | Security engineering | 4–8 | CTO T4 complete exact-image matrix; full #9773 is excluded and weeks-scale if required |
| P11 | 2 | Reviewed conversation/routine new-run and lifecycle channels (AC7) | Reuse with adaptation | OpenCode engineering | 3–5 | Caller-workspace authorization and binding checks; route ALLOW is not success |
| P12 | 2 | Mandatory Better Stack/Sentry telemetry, pseudonymization, and alert proof (AC7) | Reuse with adaptation | Observability engineering | 3–5 | CTO T6; WARN/ERROR admission, `ops@jikigai.com`, sink failure stops requests |
| P13 | 2 | Usage/cost persistence, OpenCode WS mapper, zod/client/status projections (AC8) | Reuse with adaptation plus new mapper | OpenCode + frontend engineering | 3–5 | Reported/estimated/unavailable provenance; unavailable never becomes zero |
| P14 | 2 | Settings, Connected Services, and chat eligibility/effective-key/dependent-run projections (AC8) | Reuse with adaptation | Frontend engineering | 2–4 | Includes composition pages and honest flag-off/cap/error states |
| P15 | 2 | Strict post-apply workflow proof, host identity/readiness, and bootstrap assertions (AC9) | Reuse with adaptation | Infrastructure engineering | 3–5 | CTO T23 readiness hold; best-effort trail and skipped exit 0 rejected |
| P16 | 2 | Egress probe discrimination, parity/mutation/affected-path guards, and runbook (AC9) | Reuse with adaptation | Infrastructure engineering | 2–4 | DNS/refusal/infrastructure ambiguity never counts as enforced drop |
| P17 | 2 | Coherent-image and gated web-2 replacement rehearsal evidence (AC9/AC15) | External production-gated qualification | Infrastructure engineering | 2–4 | Scratch revert rehearsal only in this estimate; actual replace needs separate production authorization and window |
| P18 | 2 | Shared ADR/NFR/C4 updates and shared regression suites (AC14/AC16) | Reuse with adaptation | Architecture + QA engineering | 2–4 | **All shared suites counted once here**; later phases add only provider deltas |
| P19 | 3 | CLO/vendor evidence and current account-specific instruments (AC10) | External dependency | CLO + operator | 0 engineering days | External waiting is not engineering; internal compliance packages are separate below |
| P20 | 3 | Authorized broker real-sandbox credential and exact-host qualification (AC10) | External test credential plus qualification | Security engineering | 3–5 | Starts only after CLO L1–L3 and test-credential authorization; synthetic content |
| P21 | 3 | Representative model task basket and versioned regression budget (AC15) | Net-new qualification | OpenCode + QA engineering | 3–5 | CTO T8; actual response identity, one attempt, quality/latency/streaming/cost |
| P22 | 3 | Measured exact provider host delta and re-derived firewall counts (AC10) | Reuse with adaptation | Infrastructure engineering | 1–3 | 123+N only after measurement; no assumed single host |
| P23 | 3 | Customer disclosure and canonical/mirror engineering updates (AC11) | Reuse with adaptation | Frontend + documentation engineering | 2–4 | CLO wording supplied separately; no legal approval implied |
| P24 | 3 | Reversible canary engineering and known-bad alert injection (AC17) | Reuse with adaptation | OpenCode + observability engineering | 2–4 | Production authorization required; post-deploy evidence package is separate below |
| P25 | 3 | Dedicated DPA/CWV probes, mutation suites, and sweeper dry runs (AC18) | Net-new probes on existing sweeper | Observability engineering | 2–3 | Trackers #14416/#14417; legal closure remains human; Sentry read token already wired |

## Engineering Sum

| Phase | Unique packages | Engineering person-days |
|---|---|---:|
| Phase 1 — flag-off synthetic increment | P1–P5 | **7–14** |
| Phase 2 — shared production enablement | P6–P18 | **37–66** |
| Phase 3 — OpenRouter production delta | P20–P25 (P19 is external) | **13–24** |
| **Total Phases 1–3** | P1–P25, shared suites counted once | **57–104 engineering person-days** |

Arithmetic check: Phase 1 low/high = 2+1+1+2+1 / 4+2+2+4+2 = 7/14. Phase 2 low/high = 3+4+4+2+4+3+3+3+2+3+2+2+2 / 5+7+7+3+8+5+5+5+4+5+4+4+4 = 37/66. Phase 3 low/high = 3+3+1+2+2+2 / 5+5+3+4+4+3 = 13/24. Total = 7+37+13 / 14+66+24 = **57/104**.

This total is a rough order-of-magnitude planning range with **low confidence**, not a commitment. It is not derived from path count and must be recalibrated from P1–P5 actuals before Phases 2–3 are authorized.

## Separate Estimates — Not Included in the 57–104 Total

| Package | Owner | Person-days / treatment | Why separate |
|---|---|---:|---|
| Design delta, six refusal variants, accessibility and flow review | CPO + UX | **3–5 person-days** | Design/brand review, not software integration |
| Plan/domain/architecture review and decision resolution | CTO + domain leads | **3–5 person-days** | Review effort, not implementation |
| QA, browser, accessibility, and affected-suite verification | QA + CPO | **4–7 person-days** | Verification effort beyond package-level tests |
| BYOK internal legal/compliance: L1 candidate, L2 custody, L3 current instruments, Article 30/DPIA/mirrors | CLO + compliance | **5–9 person-days** | Internal legal/compliance effort; earlier 3–6 figure is unconfirmed |
| Production rollout evidence and post-deploy verification | Observability + operations | **3–5 person-days** | T25 requires rollout evidence separately from engineering |
| External legal/vendor waiting | OpenRouter / Mistral / counsel / operator | **UNESTIMATED elapsed time** | Not engineering person-days; track sent date, day-7 chase, day-14 gate, and outcome |
| Full #9773 if measured equivalent fails | Security engineering | **UNESTIMATED; weeks-scale** | Triggered alternative, not included in P10 |
| Binary/model/package/host/recovery-scope requalification | OpenCode + security + QA | **UNESTIMATED** | Triggered only after change; no earlier 1–3-day allowance is approved |
| Phase 4 Connect/control-plane architecture and implementation | OpenCode + infrastructure + CLO/CFO | **Fresh estimate required** | Includes provider-schema verification, protected control plane, one-time-key recovery, purpose-separated custody, commercial terms, and managed rollout; not estimated here |

Separate named packages total **18–31 person-days** (3–5 + 3–5 + 4–7 + 5–9 + 3–5), excluding all UNESTIMATED items and Phase 4. They must not be hidden inside the engineering total.

## Critical Path and Authorization

- P1–P5 produce actuals first. Shared P6–P18 depends on the selected config/broker/ledger interfaces and strict boot-proof design; P20–P25 depends on shared evidence plus CLO authorization and a separately authorized test credential.
- Elapsed schedule is critical-path plus review and external waiting, not the arithmetic sum of person-days. No elapsed-week commitment is made.
- Actual production replacement, credential use, customer data, EU routing, managed processing, and recharge remain blocked independently of this estimate.
- CFO must review customer-paid overage treatment, ledger peak concurrency/WAL/disk I/O, Sentry/log quota headroom, and the complete effort model before customer financial publication.
- CTO/CFO may accept, reject, or request re-estimation of any package. Until then, every phase remains **UNESTIMATED** and this document is draft evidence, not approval.
