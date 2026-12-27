---
title: 'Reconcile public, outbound, legal, and in-app "hard cap / no automatic overage" claims before hosted OpenCode BYOK enablement (OD-08)'
date: 2026-12-25
branch: feat-one-shot-14514-od08-hard-cap-claims
issue: 14514
related_issues: [14404, 13980, 14417]
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
accountable_owner: CPO
required_cosigners: [Operator, CFO, CLO, CMO, CTO]
status: plan-deepened-awaiting-operator-signoff
---

# Specification — OD-08 Hard-Cap & Overage Claim Reconciliation (`#14514`)

## 1. Objective & Gate Contract

Remediate every conflicting `"hard cap"`, `"never above the monthly limit"`, `"no automatic overage"`, `"no surprise overage"`, `"stops in-flight billing within one turn"`, `"no middle layer"`, `"match to the cent"`, and stale `"$2.00"` per-spawn ceiling claim across Soleur's canonical copy-generating sources, `soleur.ai` public web pages and blog posts, outbound/sales templates, legal notices and draft partner instruments, live `app.soleur.ai` usage/cap surfaces, ADRs (`ADR-040`, `ADR-042`, `ADR-045`, `ADR-344`) + `domain-model.md` (`BR-BYOK-1`), and 6 active `.pen` wireframes (+ rendered PNGs), and install deterministic CI guards preventing regression.

**Blocking Gate:** `#14514` MUST be merged and verified live on `soleur.ai` and `app.soleur.ai` before `#14404` PR D customer-BYOK production flag enablement or Partner #1 onboarding.

## 2. Non-Negotiable Guardrails

1. **`$0.00` incremental external spend** — zero new vendors, zero live OpenRouter or Anthropic API calls, zero armed Better Stack/Sentry monitors, `knowledge-base/operations/expenses.md` untouched.
2. **Dark-launch isolation** — `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `#14417` unenrolled, `OPENCODE_PRODUCTION_ROUTE_ROWS` (`opencode-openrouter-byok`) `UNVERIFIED`, and **zero premature OpenRouter mentions** on `soleur.ai`, outbound templates, `docs/legal/*`, or `disclosures.ts` (CLO L3 timing gate: post-`2027-01-10`).
3. **Frozen legal & architecture boundaries** — `docs/legal/sub-processors.md`, `knowledge-base/legal/customer-dpa-register.md`, `TC_VERSION = "2.6.2"`, `ADR-030`, `ADR-041`, and archived specs remain untouched. Under CLO Option B (pending operator `OD-08-FREEZE` confirmation), `docs/legal/terms-and-conditions.md` and `knowledge-base/legal/article-30-register.md` also remain frozen until Stage-3 PR D / W32.
4. **No public prices during beta** — zero dollar price tables or monthly fee anchors published on `soleur.ai` or outbound templates.

## 3. Controlling Semantics (Three-Way Offering Split)

| Offering | Billing Authority | Spend-Control Semantics | In-Flight / Late-Settlement Exposure |
|---|---|---|---|
| **Future Soleur-Managed Execution (Model 1)** *(Coming Later — gated on CLO L4 / `OD-03` / Gate A)* | Jikigai SARL | Monthly technical usage quota (*quota d'utilisation technique*) + founder-approved metered work; Soleur pauses starting new work at 100% until founder approves raising it; zero Jikigai-billed automatic overage fees | Running work finishes; Jikigai absorbs minor in-flight overshoot and internal tooling-fault retry COGS on Jikigai-owned keys (Model 1 commercial settlement finalized in Wave 3 MSA/ToS v3; never promise instantaneous mid-turn API cutoffs) |
| **Customer-Keyed Execution (BYOK)** *(Live Anthropic BYOK today; Dark OpenRouter BYOK Exception in `#14404` PR D)* | **Customer's AI provider directly** (`$0` Soleur revenue / inference COGS) | **Best-effort `"stop new requests"` safeguard only** (and post-hoc accounting/attribution for delegated BYOK per `PA-23` / `ADR-208`) | Customer pays upstream provider directly for **all** usage on their key — including already-dispatched requests, in-flight turns, concurrent sessions, provider-side late-reported usage/adjustments, and any resulting overage; customer advised to configure provider-side spend limits in their provider console |
| **Self-Hosted CLI Plugin (BSL 1.1)** | Customer directly | Customer's own provider console limits | 100% direct customer spend |

## 4. Live-App Four-State Accounting & SSOT Contract

1. **Four-state display contract:** Live-app usage and cap surfaces (`api-usage-section.tsx`, `delegation-funded-pane.tsx`, `delegation-banner.tsx`, `scope-grant-row.tsx`, `disclosures.ts`, `failure-reason-copy.ts`, `chat-surface.tsx`, `workflow-lifecycle-bar.tsx`) must cleanly distinguish:
   - **Recorded / settled spend** (completed SDK responses logged by Soleur),
   - **In-flight / reserved exposure** (turns already dispatched that may still finish and bill),
   - **`UNKNOWN` exposure** (rendered as `—` or `Spend unavailable`, explicitly `"unknown, not zero"`, never `$0.00`), and
   - **Late provider adjustments / overage** (billed directly by the provider; provider Console/invoice is authoritative).
2. **Prohibited live-app wording:** Zero occurrences of `"no middle layer"`, `"match to the cent"`, `"Actual spend"`, or hardcoded stale `"$2.00"` per-spawn ceiling.
3. **SSOT constant (`CTO T2`):** `PER_SPAWN_COST_CEILING_CENTS = 260` (`$2.60`) lives in zero-import `apps/web-platform/lib/leader-loop-constants.ts`, is re-exported by `apps/web-platform/server/inngest/leader-prompts/constants.ts`, and is interpolated into `failure-reason-copy.ts` (`cost_ceiling_exceeded`), satisfying `.dependency-cruiser.cjs` (`SOLEUR-DEBT #5850`).
4. **BSL parity substring (`CLO L3.6`):** `RUNTIME_COST_DISCLOSURE` in `apps/web-platform/lib/legal/disclosures.ts` MUST preserve `"disclaims warranty for runtime cost"` verbatim; `RUNTIME_AI_DISCLOSURE` remains untouched.

## 5. Automated Regression Guard Contract

1. **Repo-wide §5A/§5B census guard (`CTO T1`):** `apps/web-platform/test/financial-claim-census-guard.test.ts` registered in `apps/web-platform/test/repo-wide-suites.ts` (always-on `repo-wide` Vitest project, pinned by `repo-wide-containment.test.ts`). Walks active roots structurally with non-vacuity file-count floors (`> 0`), symlink refusal, `**Last Updated:**`-only paren-depth `*(...)*` stripping, clause-scoped negation handling, and positive/negative mutation fixtures.
2. **Built-site & outbound extension (`CMO-C4`):** Extend `BANNED` in `plugins/soleur/test/segment-b-positioning-guard.test.ts` so compiled Eleventy `_site/` HTML/JSON-LD, `segment-b-outreach-templates.md`, and open `seo-refresh-queue.md` rows also block all OD-08 banned financial claims.

## 6. Governing Plan & Decision Artifacts

- Deepened Implementation Plan: `knowledge-base/project/plans/2026-12-25-chore-reconcile-hard-cap-overage-claims-plan.md`
- Executable Task Breakdown: `knowledge-base/project/specs/feat-one-shot-14514-od08-hard-cap-claims/tasks.md`
- Decision & Ruling Register: `knowledge-base/project/specs/feat-one-shot-14514-od08-hard-cap-claims/decision-challenges.md`
