# Approach D Exploration — Multi-Harness Routing Engine

**Date:** 2026-12-14 · **Status:** exploration only, no selection made. Companion to the brainstorm doc's Approach D summary; this file expands it. Vendor eligibility inputs are the reconciled matrix in the brainstorm doc plus the Option C register (letters sent 2026-12-14, gate 2026-12-28).

## What D actually is

A routing layer inside Soleur's sandbox execution path that selects, per job or per task step:

1. **Harness** (the agent runtime: vendor binary, OpenCode, DeepSeek Harness, Codex app-server…)
2. **Provider/model** behind it (the billing/terms surface)
3. **Billing model** (Soleur's API account vs tenant BYOK key)

…based on task class, cost, quality bar, data-residency constraints, and live provider health. Precedent inside Soleur: ADR-053 (per-call model tiering) and ADR-110 (harness semantic model-tier map) already route *model tiers* per workflow step; D generalizes the same idea from tier-within-harness to harness×provider×billing. The web platform already has two adapters in-tree (Claude Agent SDK primary; Codex adapter flag-off), so D starts from two routes, not seven.

## Route eligibility today (from the verified matrix, pending Option C replies)

| Provider surface | Model 1 (Soleur API) | Model 2 (BYOK) | EU customer code |
|---|---|---|---|
| Claude API / Agent SDK | Guardrails (pending §D.4 confirm) | Guardrails | Yes (ZDR path exists) |
| OpenAI API / Codex | Guardrails (pending intermediary-review answer) | Unverified (§3.3(g)) | Yes (DPA; ZDR qualifying) |
| xAI API / Grok Build | Unverified (Bundled vs competing) | Unverified | Only via ZDR API if confirmed |
| Gemini API / Vertex (paid) | Guardrails (separate Google surface) | n/a (Soleur GCP billing) | Yes (paid tier; EEA rule noted) |
| DeepSeek API | Permitted-with-guardrails generally | Custom-mode harness only | **No** — excluded 2026-12-14 (training reservation CN §七.2, no EU DPA/ZDR) |
| Devin | **Prohibited** absent written approval | **Prohibited** | Excluded |
| Antigravity consumer entitlement | Prohibited (pooled) | Own-entitlement only | Training/human-review caveat |

Harness choice and provider choice are separable: OpenCode (MIT) or DeepSeek Harness (MIT) can front any permitted provider API, which is how D avoids inheriting a vendor binary's hosted-use restrictions where they exist (e.g. Claude Code binary end-user-billing bar).

## Routing policy dimensions (decisions D forces)

| Dimension | Options | Default recommendation if D chosen |
|---|---|---|
| Task class | Mechanical (triage, tests, summaries) vs judgment (plan, review, prod actions) | Tier map ADR-053-style: mechanical → cheap/fast route; judgment → frontier route; never mechanical-route a prod-write step |
| Data residency | Provider eligibility per tenant data class | Hard constraint layer *before* cost: EU customer code only routes to EU-eligible surfaces (table above); DeepSeek API never receives EU tenant payloads |
| Cost | Per-job ceiling under founder hard cap | Route must declare max-cost before dispatch; cap checked pre-call (existing Epic mechanism) |
| Quality | Per-route eval bars | Each route carries a minimum eval pass rate; below bar → route demoted automatically |
| Health/failover | Throttle, ban, outage, timeout | Failover to next eligible route mid-job where state allows; pooled-account failure must never stall all tenants (CPO's worst shape) |
| Billing | Model 1 vs BYOK per route | Model 1 default; BYOK only on routes whose cell is CONFIRMED (register-driven) |

## Pros / cons vs A, B, C

| | A: Claude-primary | B: Vendor-neutral harness | C: Approvals-first | D: Routing engine |
|---|---|---|---|---|
| Legal surface | Smallest (1 provider, 1 cell pending) | Per-provider cells, harness neutral | Defers choice until cells resolve | Largest: every route is a live (harness×provider×billing) cell to keep current as terms drift |
| Resilience | Single-vendor blast radius (§D.4 dispute = fleet risk) | Provider-swappable, harness fixed | n/a (process, not architecture) | Best: ban/throttle/outage degrades one route; invisible failover |
| Build cost | Medium (harden existing Claude path; ADR-272 done) | Large (new harness substrate) | Days (letters) | Largest: week+ substrate (CTO) × per-route hardening |
| Credential gauntlet | 1 harness measured (Claude) | Per provider env-key paths | — | Per route; only Claude measured today, others unverified |
| Quality risk | One known-good engine | Varies by provider behind neutral harness | — | Variance per route; misroute = silent quality drop; needs per-route evals |
| Cost arbitrage | None | Some | — | Most: cheap routes for mechanical work, frontier only where it pays |
| Positioning | Invisible (CPO-compliant) | Invisible if unmarketed | — | Must stay invisible: Epic freezes public multi-harness claims |
| Lock-in | High (Anthropic) | Low | — | Lowest |

## Failure modes D must design against

1. **Residency leak:** a routing bug sends EU tenant code to an excluded surface (DeepSeek API today). At single-user threshold this is the brand incident. Mitigation: eligibility as a hard pre-dispatch constraint computed from the register, not a prompt-level instruction; egress allowlist per route (ADR-272 split generalized).
2. **Silent quality drop:** cheap route misclassifies a judgment task. Mitigation: task-class router is code + evals, mechanical route barred from prod-write steps structurally, not by prompt.
3. **Cost blowup:** retry loops on a metered route burn the founder cap. Mitigation: pre-declared per-job ceiling, kill switch (Epic Wave 3 ledger).
4. **Legal drift:** a provider changes terms mid-flight (three material changes Oct–Nov 2026 observed). Mitigation: register-driven route enablement — a cell flipping to DENIED disables its routes by config, no code deploy.
5. **Debug surface:** "which route ran this job, with what key, under which terms?" must be answerable per job from the audit log, or support/incident response fails.

## Phased path (D without big-bang)

1. **Now (A-shaped):** Claude API primary — already the substrate, one gauntlet done.
2. **Proto-D:** add *one* failover route (e.g. OpenAI API via existing Codex adapter, BYOK off) behind the register's CONFIRMED cells. This is D's resilience core at a fraction of full routing cost.
3. **Full D:** task-class routing + cost optimization, only after per-route evals and the credential gauntlet exist for each route.

## Open decisions before D can be selected

- Routing policy ownership: who maintains the route table's legal currency as terms drift (register owner)?
- Eval budget per route: which suites gate a route's enablement?
- BYOK in D: included only for CONFIRMED cells — does product want BYOK routes at all given CPO's Segment B ruling (exception path only)?
- Minimum route set worth building: is proto-D (primary + 1 failover) enough, or is task-tier routing the actual goal?

**Bottom line:** D's resilience argument is real and unique — it is the only approach where a single vendor ban cannot stall every tenant. Its costs are also real and multiplicative (legal cells × gauntlets × evals). The phased path captures most of the resilience at Approach A's cost, which makes "A now, proto-D after Option C gate" the natural synthesis if the operator wants D's benefits without its big-bang cost.
