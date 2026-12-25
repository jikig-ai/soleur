---
title: 'chore: Reconcile public, outbound, legal, and in-app "hard cap / no automatic overage" claims before hosted OpenCode BYOK enablement (OD-08)'
type: chore
date: 2026-12-25
slug: chore-reconcile-hard-cap-overage-claims
branch: feat-one-shot-14514-od08-hard-cap-claims
issue: 14514
closes: 14514
priority: p1-high
domain: product
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Reconcile Public, Outbound, Legal, and In-App "Hard Cap / No Automatic Overage" Claims (OD-08)

## Enhancement Summary

**Deepened on:** 2026-12-25
**Sections enhanced:** 12 (Overview, Research Insights, Domain Review, GDPR Gate, Architecture Decision, Technical Approach, WBS Estimate, User-Brand Impact, Observability, Guard Contract, Scope Check, Acceptance Criteria & Test Scenarios)
**Domain leaders & checks used:** `soleur:engineering:cto` (T1–T6 binding rulings + architecture audit), `soleur:legal:clo` (L1–L3 legal posture rulings + verbatim replacement legal wording + Option B freeze decision), `soleur:product:cpo` (Accountable Owner product taxonomy, live-app UX, `.pen` copy deck), `soleur:finance:cfo` (three-way P&L/COGS reconciliation + zero-double-count bottom-up WBS estimate), `soleur:marketing:cmo` (`brand-guide.md`, `soleur.ai`, 3 blog posts, outbound, 6 battlecards), `soleur:gdpr-gate` (advisory pre-generation audit), `soleur:typescript-node`, `soleur:nextjs-react`, and live HEAD `1c00153a4a` census verification.

### Key Improvements

1. **Fresh HEAD `1c00153a4a` census caught 6 surfaces missing from the 2026-12-20 `#14404` census:** two live `soleur.ai` blog posts carrying direct §5A conflicts (`plugins/soleur/docs/blog/fractional-cto-vs-dev-agency-vs-ai-cto.md` incl. `FAQPage` JSON-LD and `plugins/soleur/docs/blog/lovable-bolt-mvp-to-production.md`), two live-app sibling components (`apps/web-platform/components/chat/workflow-lifecycle-bar.tsx` and `apps/web-platform/components/chat/delegation-banner.tsx`), one domain-model invariant (`knowledge-base/engineering/architecture/domain-model.md` `BR-BYOK-1`), and the 6th battlecard (`tier-0-anthropic-cowork.md`, verified clean of cap claims).
2. **Resolved the critical freeze overlap (`OD-08-FREEZE`):** Direct inspection of `docs/legal/terms-and-conditions.md` §3a.5/§5.5 and `knowledge-base/legal/article-30-register.md` PA-23 confirmed T&C already disclaims guarantees and PA-23 already carries the 2026-09-07 post-hoc correction, whereas `docs/legal/data-protection-disclosure.md` §2.3(w) carries two live false present-tense billing-halt statements. CLO ruled **Option B** (keep `terms-and-conditions.md`, `TC_VERSION = "2.6.2"`, and `article-30-register.md` frozen for Stage-3 PR D / W32; remediate all non-frozen legal surfaces now), with conditional Option A drafted wording prepared if the operator unfreezes.
3. **Eliminated structural drift causes:** Extracted `PER_SPAWN_COST_CEILING_CENTS = 260` (`$2.60`) into zero-import `apps/web-platform/lib/leader-loop-constants.ts` (CTO T2, honoring `.dependency-cruiser.cjs` `SOLEUR-DEBT #5850`), anchored the deterministic §5A census guard in `REPO_WIDE_SUITES` with `**Last Updated:**`-only changelog stripping (CTO T1), extended Guard 1 (`segment-b-positioning-guard.test.ts`) for built-site + outreach + SEO queue coverage (CMO-C4), and fixed stale `"rolling 24-hour"` → `"rolling 1-hour"` window copy in `l5-runaway-guard-surfaces.pen` (CPO).

### New Considerations Discovered

- Existing tests `apps/web-platform/test/api-usage-section.test.tsx` and `apps/web-platform/test/components/settings/api-usage-breakdown.test.tsx` explicitly pin `"the numbers will match to the cent."` and ban `"estimated"`/`"~"` — both must be updated in lockstep with `api-usage-section.tsx` while keeping all largest-remainder allocation (`allocateDisplayUnits`) and `formatBucketUsd` math tests intact (CTO T3).
- `knowledge-base/legal/audits/2026-12-counsel-review-14514.md` is mandatory at ship time (Phase 5.5 Counsel-Review CLO-Attestation Gate) and must avoid `scripts/lint-legal-registers.sh` `DETERMINATION_PATTERN` strings (`Art. 33`, `4(12)`, `33(5)`) unless paired with a `NOT_TRANSCRIBED` waiver row (CLO Item L3.8).
- `#14514` currently has `milestone: null` on GitHub and should be aligned to the active Phase 4 milestone matching `#14404` (CPO assessment).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; next=~16.4.6; react=^19.1.0; router=app/)

## Overview

On 2026-12-21, the founder approved **OD-08** (co-signed with conditions by CPO, CFO, CLO, and CTO on PR `#14403`, Ref `#14404`, `#13980`): keep `#14404` focused on hosted OpenCode engineering and remediate all conflicting `"hard cap"`, `"never above the monthly limit"`, `"no automatic overage"`, `"stops in-flight billing within one turn"`, `"no middle layer"`, `"match to the cent"`, and stale `"$2.00"` cost-ceiling claims in a dedicated, separately estimated remediation PR (`#14514`) that **explicitly blocks `#14404` PR D customer-BYOK production enablement**.

This plan reconciles every §5A customer-facing, public web (`soleur.ai`), outbound, legal, and live-app (`app.soleur.ai`) surface plus every §5B canonical copy-generating document, ADR (`ADR-040`, `ADR-042`, `ADR-045`, `ADR-344`, plus `domain-model.md` `BR-BYOK-1`), and active `.pen` wireframe (+ re-rendered PNGs), and installs a deterministic CI regression guard so conflicting claims cannot return.

**Non-negotiable Stage-3 dark-launch guardrails (verified preserved end-to-end):**

- **`$0.00` incremental external spend** (zero new vendors, zero live OpenRouter/Anthropic API calls, zero armed Better Stack/Sentry monitors, `knowledge-base/operations/expenses.md` untouched).
- **`FLAG_OPENCODE_OPENROUTER_BYOK=0`**, **`FLAG_OPENCODE_ENGINE=0`**, **`#14417` unenrolled**, **`OPENCODE_PRODUCTION_ROUTE_ROWS` (`opencode-openrouter-byok`) `UNVERIFIED`**, and **zero premature public OpenRouter mentions** on `soleur.ai`, outbound copy, `docs/legal/*`, or `disclosures.ts` (CLO L3 post-`2027-01-10` DPA timing gate).
- **`docs/legal/sub-processors.md`**, **`knowledge-base/legal/customer-dpa-register.md`**, and **`TC_VERSION = "2.6.2"`** untouched (under CLO Option B, `docs/legal/terms-and-conditions.md` and `knowledge-base/legal/article-30-register.md` also remain frozen until Stage-3 PR D / W32; surfaced explicitly as `OD-08-FREEZE` before `soleur:work`).
- **`ADR-030` and `ADR-041`** remain in `#14404` PR C `W24`; archived specs under `knowledge-base/project/specs/archive/**` remain read-only.

## Problem Statement / Motivation

Unqualified `"hard cap"`, `"never above the monthly limit"`, `"no automatic overage"`, `"stops in-flight billing within one turn"`, `"no middle layer"`, and `"match to the cent"` copy across `soleur.ai`, `brand-guide.md`, outbound templates, legal documents, live `app.soleur.ai` screens, and active `.pen` mockups directly contradicts runtime billing mechanics:

1. **BYOK billing reality:** Under Customer-BYOK (live Anthropic BYOK today; future dark OpenRouter BYOK Design-Partner Exception in `#14404` PR D), Soleur can only **pause dispatch of new requests** once recorded spend reaches a threshold. Already-dispatched requests, in-flight streaming/tool turns, concurrent sessions, and provider-side late-reported usage or adjustments bill directly to the customer's AI provider account and can exceed the configured threshold.
2. **Post-hoc delegated accounting (`PA-23` / `ADR-208`):** `check_and_record_byok_delegation_use` records spend post-hoc and shifts internal audit attribution — it is NOT a preventative spend-blocking cap or mid-turn billing halt, yet `docs/legal/data-protection-disclosure.md` §2.3(w), `delegation-consent-side-letter-template.md` §1.3, `compliance-posture.md`, and `domain-model.md` (`BR-BYOK-1`) still state it enforces caps automatically or stops in-flight billing within one turn.
3. **Hosted-flow billing overclaims & stale limits:** `api-usage-section.tsx` claims `"no middle layer"` and `"match to the cent"` despite hosted Jikigai orchestration, fire-and-forget DB cost writes (`server/cost-writer.ts`), and in-flight/late-settlement windows; `failure-reason-copy.ts` hardcodes `$2.00` while live runtime enforces `PER_SPAWN_COST_CEILING_CENTS = 260` (`$2.60`, `#5849`); `l5-runaway-guard-surfaces.pen` displays `"rolling 24-hour"` while runtime enforces ADR-041 `"rolling 1-hour"`.
4. **Legal & brand-survival exposure (`single-user incident`):** Under French *Code de la consommation* Art. L.121-2 / L.121-5 (B2B misleading commercial practices) and *Code civil* Art. 1112-1 / 1137 / 1231-3, a single beta founder who receives a provider invoice above their configured limit alongside `"We never: Spend over the limit you set"` or `"match to the cent"` creates both regulatory exposure and an existential trust failure.

## Proposed Solution

Enforce a single, consistent **Three-Way Offering Split** across every canonical, public, outbound, legal, in-app, architecture, and design surface:

| Offering | Who Pays Provider? | Spend-Control Semantics | In-Flight / Overage Allocation | Public Status at `#14514` |
|---|---|---|---|---|
| **1. Future Soleur-Managed Execution (Model 1)** *(Coming later / gated on CLO L4, `OD-03`, Gate A)* | Jikigai SARL (per-tenant Soleur-owned keys) | **Monthly technical usage quota (*quota d'utilisation technique*)** + approval-gated metered work; Soleur pauses starting new work at 100% until founder approves more; no Jikigai-billed automatic overage fees | Already-running work finishes; Jikigai absorbs minor in-flight overshoot & internal tooling-fault retry COGS on Jikigai-owned keys (Model 1 commercial settlement finalized in Wave 3 MSA/ToS v3; never promise instantaneous mid-turn API cutoff) | Public on `soleur.ai` (no dollar prices during beta) |
| **2. Customer-Keyed Execution (BYOK)** *(Live Anthropic BYOK today; Dark OpenRouter BYOK Exception gated on `#14404` PR D + post-`2027-01-10` CLO L3)* | **Customer directly** (`$0` Soleur revenue / inference COGS) | **Best-effort `"stop new requests"` safeguard only** (and post-hoc accounting/attribution for delegated BYOK per `PA-23` / `ADR-208`). Never `"hard cap"`, `"never above"`, `"no automatic overage"`, or `"stops in-flight billing within one turn"` | Customer pays upstream provider directly for **all** usage — including dispatched/in-flight turns, concurrent activity, late-reported usage/adjustments, and any resulting overage; customer advised to set provider-side limits in provider console. OpenCode BYOK forbids automatic upstream retries (`attempts > 1` is an internal defect, not a third-party non-billing promise) | Existing Anthropic BYOK accurate in `app.soleur.ai` & BSL 1.1 docs; **zero public OpenRouter mention while dark** |
| **3. Self-Hosted CLI Plugin (BSL 1.1)** | Customer directly | Customer's own provider console limits | 100% direct customer spend | Footer / GitHub / `/getting-started/` only |

## Research Insights

### Premise Validation (Phase 0.6)

Checked live on 2026-12-25 in worktree `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14514-od08-hard-cap-claims` at `HEAD` `1c00153a4a` (branched from `origin/main` `a80a0d4aba`):

- **Cited issues & PRs:** `#14514` (`OPEN`, `milestone: null`, labels `priority/p1-high`, `type/chore`, `domain/product`), `#14404` (`OPEN`), `#13980` (`OPEN`), `#14417` (`OPEN`, unenrolled), PR `#14403` (`MERGED` `2026-12-23T14:02:13Z`, `061aeb2b00`), PR `#14685` (`OPEN` draft for this branch).
- **Collision pre-check:** `gh pr list --state open --search "14514"` returns only this branch's draft PR `#14685`; zero foreign PR collisions.
- **Cited files & symbols:** Every file named in `#14514` §1–§6 exists on `origin/main`. `apps/web-platform/test/opencode-ui-copy-guard.test.ts` already exists (app-local, scanning 13+ W31/W38 OpenCode files). `plugins/soleur/test/segment-b-positioning-guard.test.ts` (Guard 1) already exists and scans built Eleventy `_site/`, `segment-b-outreach-templates.md`, `distribution-content/`, and `seo-refresh-queue.md`.
- **Legal CI gates baseline:** `scripts/lint-legal-registers.sh` (11 assertions PASS), `apps/web-platform/scripts/check-tc-document-sha.sh` (PASS), `scripts/check-pa-22.sh` (PASS), and `plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS) all pass cleanly at HEAD.
- **Stack detectors:** `detect-nextjs-react.sh` → `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present` (`next ~16.4.6`, `react ^19.1.0`, `vitest ^4.1.11`); `detect-mastra.sh` → `stack=none`; `detect-ai-chat.mjs` → `AI_CHAT_SCREEN=no reason=no-ai-sdk` (not building a new AI chat screen — only adjusting cost-pill microcopy on existing `chat-surface.tsx`).
- **Pencil CLI check:** `bash plugins/soleur/skills/pencil-setup/scripts/check_deps.sh` found `@pen.dev/cli` installed at `/home/jean/.local/share/pen-cli`, `PEN_CLI_KEY` unset in ambient shell, Pencil IDE extension absent; Doppler `soleur/dev` holds `PENCIL_CLI_KEY` (`plugins/soleur/skills/pencil-setup/SKILL.md`).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. Every active §5A public web, blog, outbound, legal, and live-app surface cleanly separates future Soleur-Managed Execution (Model 1) from Customer-BYOK stop-new-requests semantics and carries zero conflicting unqualified hard-cap / zero-overage / mid-turn-halt / no-middle-layer / match-to-the-cent claims.
2. Every §5B canonical copy-generating document, ADR (`ADR-040`, `ADR-042`, `ADR-045`, `ADR-344`, `domain-model.md`), and active `.pen` + rendered PNG wireframe aligns with those semantics so future content generation cannot reintroduce conflicts.
3. Live-app usage and cap screens distinguish recorded/settled spend, in-flight/reserved exposure, `UNKNOWN` (never `$0`), and late provider adjustments, and display the live `$2.60` per-spawn ceiling derived from one SSOT constant.
4. Automated CI guards deterministically reject reintroduction of banned OD-08 financial claims across both built `soleur.ai` output and repo-wide source surfaces (including docs-only and KB-only PRs) with zero vacuous passes.
5. All Stage-3 dark-launch guardrails (`$0.00` spend, flags OFF, zero premature public OpenRouter mentions, untouched frozen legal anchors) remain verifiably intact.

**Cut List (mechanisms rejected before design):**

- *New standalone shell script in `.github/workflows/pr-quality-guards.yml`* → Property 4 → **Cut**; `REPO_WIDE_SUITES` (`apps/web-platform/test/repo-wide-suites.ts`) + existing Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`) already run on every PR with superior TypeScript/HTML parsing and zero workflow YAML churn (CTO T1).
- *Backend reservation-exposure SQL/API additions on legacy Anthropic delegation* → Property 3 → **Cut**; legacy Anthropic delegation is a post-hoc audit surface (`PA-23` / `ADR-208`); honest copy clarifying recorded completed turns + existing `null` → `—` (`unknown, not zero`) satisfies Property 3 without DB/WAL blast radius (CTO T4).
- *Unfreezing `terms-and-conditions.md` & bumping `TC_VERSION` `2.6.2 -> 2.6.3` in `#14514`* → Property 1 → **Cut (recommended Option B, pending `OD-08-FREEZE` operator confirmation)**; T&C §3a.5 and §5.5 already disclaim guarantees and allocate all BYOK charges/overage to the user, so bumping `TC_VERSION` now causes unnecessary re-acceptance fatigue and breaks the `TC_VERSION = "2.6.2"` freeze (CLO L1).

### Research Reconciliation — Spec / Issue vs. Codebase Reality (HEAD `1c00153a4a`)

| #14514 / 2026-12-20 Census Claim | Codebase Reality at HEAD `1c00153a4a` | Plan Response |
|---|---|---|
| Scope item 2 lists 1 blog post (`production-readiness-checklist-non-technical-founder.md`) | Fresh repo-wide grep found **2 additional live post-cutoff blog posts** with direct §5A conflicts: `fractional-cto-vs-dev-agency-vs-ai-cto.md` (5 hits incl. `FAQPage` JSON-LD) and `lovable-bolt-mvp-to-production.md` (L67 `"a hard cap with no automatic overage"`) | **Fold both blog posts into `#14514` scope** (`OD08-W2`) so the §5A census reaches true 0 unresolved conflicts. |
| Scope item 3 says `tier-0-*.md` "(5 files)" | **6** `tier-0-*.md` files exist on HEAD: 5 carry cap conflicts (`cursor`, `dev-agencies-freelancers`, `devin-cofounder`, `diy-ai-builders`, `fractional-cto`), and the 6th (`tier-0-anthropic-cowork.md`) has 0 cap conflicts | Update the 5 conflicting battlecards; explicitly log `tier-0-anthropic-cowork.md` as audited/clean (L60 frozen Phase 2+ context out of scope). |
| Scope item 4 includes `docs/legal/terms-and-conditions.md` and `knowledge-base/legal/article-30-register.md`, while session brief freezes them + `TC_VERSION = "2.6.2"` | `terms-and-conditions.md` §3a.5/§5.5 already disclaim guarantees; any Tier 2 clarifying edit forces `TC_VERSION` `2.6.2 -> 2.6.3` (`tc-version-bump-policy.md`, `check-tc-document-sha.sh`). `article-30-register.md` PA-23 already carries the 2026-09-07 post-hoc correction; `data-protection-disclosure.md` §2.3(w) carries 2 live false present-tense statements | Adopt **CLO Option B** (keep T&C, `TC_VERSION = "2.6.2"`, and `article-30-register.md` frozen for Stage-3 PR D / W32; fix DPD/PP/GDPR + mirrors + `LEGAL_DOC_SHAS` + DPA draft + Side Letter + `compliance-posture.md` + `PA-22.md` + `anthropic.md` + `disclosures.ts` now). Surface `OD-08-FREEZE` (`operator (scope)` / `operator (legal-risk)`) with conditional Option A wording ready before `soleur:work`. |
| Scope item 5 lists `chat-surface.tsx` and `delegation-funded-pane.tsx` | Sibling components `components/chat/workflow-lifecycle-bar.tsx` (bare `~$X.XXXX` without `est.`/provenance) and `components/chat/delegation-banner.tsx` (`"daily cap still applies"`) carry matching live-app copy; `knowledge-base/engineering/architecture/domain-model.md:62` (`BR-BYOK-1`) still states `"stops in-flight billing within one turn"` | Include `workflow-lifecycle-bar.tsx`, `delegation-banner.tsx`, and `domain-model.md` (`BR-BYOK-1`, preserving ID & unbackticked migration names) in scope. |
| `failure-reason-copy.ts:75` hardcodes `$2.00` while `constants.ts` lives under `server/` | `leader-loop-status.tsx` (`"use client"`) transitively value-imports `failure-reason-copy.ts`, so importing `server/inngest/leader-prompts/constants.ts` directly violates `.dependency-cruiser.cjs` (`SOLEUR-DEBT #5850`) | Extract `PER_SPAWN_COST_CEILING_CENTS = 260` into zero-import `apps/web-platform/lib/leader-loop-constants.ts`, re-export from `constants.ts`, and interpolate in `failure-reason-copy.ts` (CTO T2). |
| Existing Vitest suites assert `"the numbers will match to the cent."` and ban `"estimated"`/`"~"` | `test/api-usage-section.test.tsx:161-189` and `test/components/settings/api-usage-breakdown.test.tsx:542,566` currently pin the superseded strings | Update both test files to pin the new hosted-Jikigai truthful copy while preserving all `allocateDisplayUnits` / `formatBucketUsd` / `ErrorState` assertions (CTO T3). |
| `#14514` has no GitHub milestone assigned | `gh issue view 14514` returned `milestone: null` | Align `#14514` milestone to the active Phase 4 milestone matching `#14404` during work/ship. |

### Applicable Institutional Learnings

- `2026-12-18-estimate-scope-double-count-hosted-opencode.md` — Separate discipline buckets; never blend person-days across disciplines or absorb `#14514` into `#14404` `W32`; external waiting is elapsed time, never person-days.
- `2026-12-24-opencode-stage3-plan-legal-lockstep-and-postgrest-setof.md` — Preserve `TC_VERSION = "2.6.2"` and frozen Stage-3 legal registers while keeping `LEGAL_DOC_SHAS` + Eleventy mirrors green; register any repo-reading Vitest suite in `REPO_WIDE_SUITES`.
- `2026-10-27-legal-correction-notes-quote-the-phrase-they-remove.md` (`#10849`) — Legal `**Last Updated:**` changelog notes quote historical phrases; strip `*(...)*` strictly inside `**Last Updated:**` header paragraphs in the §5A guard (never body italics), and paraphrase rather than repeating banned phrases in new Dec 25 notes.
- `2026-09-14-closing-a-limb-by-decision-is-not-closing-it-clean-and-the-cell-still-has-to-change.md` (`#8153`) — Apply BOTH in-cell correction AND sibling `> **Superseded 2026-12-25 (#14514): ...**` blockquote in `compliance-posture.md`.
- `2026-09-15-my-legal-record-said-the-change-had-landed-inside-the-pr-that-lands-it.md` (`#8207`) — Condition every new legal comment/audit memo on merge (`conditioned on merge; void if unmerged`).

## Open Code-Review Overlap

Checked via two-stage `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq` across all planned file basenames (2026-12-25):

- `#10240` (`knowledge-base/marketing/content-strategy.md`): *review: campaign calendar refresh on PR 10140* — **Acknowledge:** unrelated campaign-calendar refresh concern; `#14514` only edits L26–27 (banned-claims/control rules) and L67 (P2 topic title/angle). Remains open.
- `#3649` (`knowledge-base/marketing/content-strategy.md`): *marketing: PR-A2 #3603 content brief — schedule for PR-C merge (coordinated launch)* — **Acknowledge:** unrelated historical content brief scheduling item; different concern. Remains open.
- All other planned files: **None**.

## Domain Review

All 5 required domain leaders were spawned in parallel (2026-12-25) and returned concrete rulings, drafted replacement wording, and explicit plan-stage sign-off conditions:

| Domain Leader | Verdict | Key Rulings / Deliverables | Binding Conditions |
|---|---|---|---|
| **CTO** (`soleur:engineering:cto`) | **CONDITIONAL APPROVE** | Binding technical rulings **T1–T6**: T1 dedicated `REPO_WIDE_SUITES` Vitest guard; T2 `lib/leader-loop-constants.ts` SSOT (`260` = `$2.60`); T3 `api-usage-section.tsx` + test reconciliation; T4 copy-only live-app scope + sibling `workflow-lifecycle-bar.tsx`/`delegation-banner.tsx`; T5 headless `@pen.dev/cli` with Doppler `PENCIL_CLI_KEY -> PEN_CLI_KEY` + PNG re-export; T6 single atomic PR; plus `domain-model.md` `BR-BYOK-1` catch. | **C1–C8** (T1 non-vacuity/changelog-only strip; T2 zero `.dependency-cruiser.cjs` violations; T3/T4 RTL updates; T5 PNG parity; C5 append-only ADR addenda + `BR-BYOK-1`; C6 legal lockstep; C7 atomic-PR override note; C8 dark-launch guardrails). |
| **CLO** (`soleur:legal:clo`) | **CONDITIONAL SIGN-OFF GRANTED** | Binding legal posture rulings **L1–L3**: L1 **Option B** (keep T&C, `TC_VERSION = "2.6.2"`, `article-30-register.md` frozen; fix DPD §2.3(o)/(w), PP/GDPR `Last Updated` + mirrors + `LEGAL_DOC_SHAS`, DPA draft, Side Letter v2.1.0 keeping `BYOK_SIDE_LETTER_VERSION = "1.0.0"`, `compliance-posture.md` in-cell + sibling `Superseded`, `PA-22.md`, `anthropic.md`, `RUNTIME_COST_DISCLOSURE`); L2 French *Code de la consommation* Art. L.121-2/L.121-5 & *Code civil* Art. 1112-1/1137/1231-3 two-model boundary + zero premature OpenRouter public mention; L3 exact verbatim replacement wording + conditional Option A text + ship-time `2026-12-counsel-review-14514.md` requirement. | **5 conditions** (`OD-08-FREEZE` operator confirmation; zero premature OpenRouter claims; verbatim legal wording + BSL substring parity; all 5 legal CI gates green; ship-time `2026-12-counsel-review-14514.md` CLO attestation avoiding `DETERMINATION_PATTERN`). |
| **CPO** (`soleur:product:cpo`, Accountable Owner) | **CONDITIONAL SIGN-OFF GRANTED** | Locked Model 1 vs BYOK product taxonomy, exact edits for 6 Product KB files (`vision.md`, `pricing-strategy.md`, `business-validation.md`, `roadmap.md`, `competitive-intelligence.md`, `designer-alignment-pack.md` Q9 schema rename `monthly_hard_cap_usd -> monthly_spend_limit_usd` + `exposure_status`), 6+ live-app UI copy specs (incl. `workflow-lifecycle-bar.tsx` and `byok_cap_exceeded` Resume alignment), and all 6 `.pen` target copy specs (incl. ADR-041 rolling `1-hour` fix in `l5-runaway-guard-surfaces.pen`). Confirmed `brand_survival_threshold: single-user incident` and `requires_cpo_signoff: true`. | **7 conditions** (three-way separation; dark-launch guardrails; all 6 Product KB files; all live-app files; all 6 `.pen` files; CMO/CLO sign-off + `#14514` milestone parity; Founder brand/scope sign-off on Flags B1–B3 & pass-through cleanup). |
| **CFO** (`soleur:finance:cfo`) | **CONDITIONAL PASS** | Verified `$0.00` incremental external spend (`expenses.md` untouched), locked exact `cost-model.md` (L14–16, L83, L89 retry bifurcation, L119) & `pricing-strategy.md` corrections, four-state live-app accounting contract (settled, in-flight/reserved, `UNKNOWN != $0`, late adjustments), and produced quantified bottom-up WBS (`OD08-W1`..`OD08-W8b` + `OD08-EXT`) strictly isolated from `#14404` `W32`. | **C-CFO-1 through C-CFO-7** (`$0.00` spend; three-way P&L/COGS split; banned guarantees removed; four-state accounting preserved; beta public-pricing freeze; unblended discipline subtotals; regression guard + pre-merge final diff sign-off). |
| **CMO** (`soleur:marketing:cmo`) | **CONDITIONALLY APPROVED** | Produced full Solar Forge replacement copy deck for `brand-guide.md` (incl. 6 new banned-claim classes), all 7 `soleur.ai` `.njk` surfaces + 2 synced `FAQPage` JSON-LDs, all 3 affected blog posts (incl. 2 new HEAD hits + synced JSON-LD), `segment-b-outreach-templates.md`, `recruitment-messaging-templates.md`, `segment-b-qualification-scorecard.md`, 5 conflicting battlecards (`tier-0-anthropic-cowork.md` clean), `marketing-strategy.md`, `content-strategy.md`, and `seo-refresh-queue.md`. Flagged operator brand approvals **B1–B3**. | **CMO-C1 through CMO-C5** (operator brand sign-off B1–B3; zero OpenRouter public leak; verbatim HTML↔JSON-LD parity + blog `updated: 2026-12-25`; Guard 1 `segment-b-positioning-guard.test.ts` extension + screenshot gate on Tile #2; cross-domain parity). |

**Product/UX Gate (Plan Phase 2.5 Step 2):** Triggered `BLOCKING` mechanically (`components/**/*.tsx` and `**/*.njk` in `## Files to Edit`). Satisfied via CPO review + all 6 committed `.pen` design targets under `knowledge-base/product/design/` (which will be updated + re-rendered via headless Pencil CLI in Phase 5) + `soleur:product:spec-flow-analyzer`-equivalent flow audit across every cap/error/unavailable/revoke/pricing journey (zero dead ends, zero broken Resume/Undo paths, HTML↔JSON-LD parity).

## GDPR Pre-Generation Advisory Gate (Phase 2.7)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **Canonical code-layer regulated-data regex scan:** `0` planned files match `^(apps/web-platform/supabase/migrations/|apps/web-platform/lib/auth/|apps/web-platform/server/.*auth.*\.(ts|tsx|js)|apps/web-platform/app/api/.*\.(ts|tsx)$|.*\.sql$)`. Zero migrations, zero new PII tables/columns, zero API/auth route changes, zero schema changes.
- **5 Mandatory v1 Checks (`FR4`):**
  - `GDPR-Art-6` — **Pass (0 findings):** No new schema columns or processing purposes; lawful bases in DPD/PP/GDPR/Side Letter remain unchanged.
  - `GDPR-Art-5e` — **Pass (0 findings):** No new PII tables or retention changes.
  - `GDPR-Art-17` & `GDPR-Art-17-caller` — **Pass (0 findings):** No new `users` FKs or erasure RPC changes.
  - `GDPR-Chapter-V` — **Pass (0 findings):** No new non-EEA vendors, SDKs, or env vars; OpenRouter remains strictly dark (`FLAG_OPENCODE_OPENROUTER_BYOK=0`).
  - `GDPR-Art-9` — **Pass (0 Critical findings):** Zero special-category columns or data introduced.
- **Advisory Legal-Consent & Transparency Check (`LC-01..LC-05`):**
  - **Finding (`Suggestion` / addressed by CLO Item L3):** `docs/legal/data-protection-disclosure.md` §2.3(w) and `delegation-consent-side-letter-template.md` §1.3/§6.2 previously overstated Art. 7(3) withdrawal / cap mechanics as preventative mid-turn billing halts. CLO drafted verbatim replacement wording aligning both documents with `PA-23` (`#7829` / `ADR-208`) and preserving Art. 7(3) transparency.
  - **Ship-time gate:** Because `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` change at `single-user incident` threshold, `soleur:ship` Phase 5.5 requires a committed internal v1 Counsel-Review CLO-Attestation at `knowledge-base/legal/audits/2026-12-counsel-review-14514.md` (CLO Item L3.8).

## Architecture Decision (ADR/C4)

### ADR

Amend four existing ADRs via **append-only dated `## Amendment — 2026-12-25 (#14514)` addenda** (preserving historical decision text verbatim and adding explicit superseded notes on conflicting peer bullets) — no new ADR ordinal is needed because `#14514` reconciles existing decisions rather than introducing a new architecture substrate:

1. **`knowledge-base/engineering/architecture/decisions/ADR-040-byok-delegations-resolver-and-grace.md`:** Clarify that `check_and_record_byok_delegation_use` is a post-hoc accounting/attribution control (`PA-23` / `ADR-208` / migration 137), not a preventative final-spend guarantee; already-dispatched and late-reported provider charges bill directly against the grantor's Anthropic key.
2. **`knowledge-base/engineering/architecture/decisions/ADR-042-anthropic-sdk-inside-inngest-leader-loop.md`:** Update stale `$2.00` references (L26, L49) via dated addendum pointing to `PER_SPAWN_COST_CEILING_CENTS = 260` (`$2.60`, `#5849`) now relocated to zero-import `apps/web-platform/lib/leader-loop-constants.ts` (CTO T2), and state explicitly that the pre-call check stops subsequent turns rather than guaranteeing final provider spend.
3. **`knowledge-base/engineering/architecture/decisions/ADR-045-byok-delegation-consent-gate-and-in-flight-billing-boundary.md`:** Reconcile `"in-flight billing stops within one turn"` wording with `ADR-208` / `PA-23`: withdrawal blocks new delegated key leases at `resolve_byok_key_owner` and shifts post-hoc internal audit attribution to the grantee (`consent_withdrawn`), without halting or reversing Anthropic provider billing on already-dispatched turns.
4. **`knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`:** Clarify §2.1 L642 (`real-time spending limits`) and §4 L833 (`BudgetLedger` atomic hold) via dated addendum: atomic reservation/holds block **new task admissions**, not already-dispatched upstream provider charges or late adjustments (and future Model 1 vs Customer-BYOK billing allocation follows `#14514`).
5. **Companion domain-model update (`knowledge-base/engineering/architecture/domain-model.md:62`):** Update `BR-BYOK-1` prose from `"a mid-run withdrawal stops in-flight billing within one turn (debiting the grantee)"` to `"a mid-run withdrawal blocks new delegated leases and shifts post-hoc audit attribution for subsequent recorded turns to the grantee (it does not halt or reverse already-dispatched provider charges)"`, preserving the immutable `BR-BYOK-1` ID and unbackticked migration filenames (`domain-model-drift.sh`).

*Explicitly out of scope per `#14514`:* `ADR-030` and `ADR-041` remain in `#14404` PR C `W24`.

### C4 views

**No C4 model edits required.** Audited all three model files directly (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`):

- **External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — unchanged; no new actor or access relationship.
- **External systems / vendors checked:** `anthropic`, `github`, `cloudflare`, `doppler`, `stripe`, `plausible`, `buttondown`, `resend`, `betterstack`, `sentry`, `flagsmith` — unchanged; OpenRouter remains dark/unmodeled until Stage-3 PR D (`#14404`).
- **Containers / data stores checked:** `platform.webapp` (`dashboard`, `api`, `auth`), `platform.engine`, `platform.plugin`, `platform.infra.supabase` — unchanged; `#14514` adds zero containers, tables, queues, cron monitors, workflows, or edges.
- **Cardinalities & prose verified:** `model.c4:585` (`"hard-cap floor"`) refers strictly to local `pipeline-tally.sh` work-unit counters (`"units only — never dollars"`), not financial spend caps. Executed `bash plugins/soleur/test/c4-count-parity.test.sh` at HEAD `1c00153a4a` → **13 passed, 0 failed (`ALL TESTS PASSED`)**.

### Sequencing

All four ADR amendments and the `BR-BYOK-1` update land in the same atomic `#14514` PR (Phase 4 of implementation).

## Technical Approach & Implementation Phases

**Framework & Boundary Pin (`soleur:nextjs-react` + `soleur:typescript-node`):**

- `apps/web-platform` runs `next ~16.4.6` (App Router under `app/`), `react ^19.1.0`, `vitest ^4.1.11`, Tailwind CSS v4, and ESLint/TypeScript.
- Zero new Client Component (`"use client"`) or Server Action (`"use server"`) boundaries are introduced.
- New zero-import shared constant leaf `apps/web-platform/lib/leader-loop-constants.ts` satisfies `.dependency-cruiser.cjs` (`no-client-to-server-secret-transitive`, `SOLEUR-DEBT #5850`) without adding any `VALUE_SAFE_PATH` grandfather entry.
- Verification commands in `apps/web-platform`: `npx next typegen`, `npx tsc --noEmit`, `bash apps/web-platform/scripts/constraint-gates.sh`, targeted Vitest suites (`npx vitest run ...`), plus Eleventy (`SOLEUR_DOCS_OFFLINE=1 npm run docs:build`, `node plugins/soleur/docs/scripts/screenshot-gate.mjs`, and `bun test plugins/soleur/test/{segment-b-positioning-guard,marketing-content-drift,seo-aeo-drift-guard,blog-audience-contract}.test.ts`).

### Phase 0 — Pre-Work Operator Sign-Off Gate (Parent Session)

Before starting `soleur:work`, confirm the operator-only rows recorded in `knowledge-base/project/specs/feat-one-shot-14514-od08-hard-cap-claims/decision-challenges.md`:

- `OD-08-FREEZE` (`operator (scope)` / `operator (legal-risk)`): Confirm **Option B** (recommended by CLO: keep `terms-and-conditions.md`, `TC_VERSION = "2.6.2"`, and `article-30-register.md` frozen for Stage-3 PR D / W32) vs Option A.
- `OD-08-BRAND-TILE`, `OD-08-BRAND-WENEVER`, `OD-08-BRAND-BANLIST` (`operator (brand)`): Confirm CMO Flags B1–B3 (`index.njk` 16-word Tile #2, `"We never"` reframing, and permanent `brand-guide.md` Banned Claims expansion).
- `OD-08-PASSTHROUGH` (`operator (scope)`): Confirm removing `"or pass through at cost"` from `vision.md`, `pricing-strategy.md`, and `design-partner-application.pen`.
- `OD-08-MODEL1-TAIL` (`operator (legal-risk)`): Confirm keeping future Model 1 commercial tail-absorption rules deferred to Wave 3 MSA/ToS v3 (zero overage not claimed publicly now).

### Phase 1 — Shared SSOT Constant & Live-App `app.soleur.ai` Surfaces (`OD08-W4`)

1. Create zero-import `apps/web-platform/lib/leader-loop-constants.ts` exporting `PER_SPAWN_COST_CEILING_CENTS = 260`; re-export it from `apps/web-platform/server/inngest/leader-prompts/constants.ts` (preserving all existing server imports & `prompt-version-stability.test.ts`).
2. Update `apps/web-platform/components/dashboard/failure-reason-copy.ts`: interpolate `$${(PER_SPAWN_COST_CEILING_CENTS / 100).toFixed(2)}` in `cost_ceiling_exceeded`, and update `byok_cap_exceeded` (Resume + stop-new-runs + in-flight billing), `cancelled_by_operator` (in-flight turn billing), `run_paused`, and `cap_check_unavailable` per CPO §3.4.
3. Update `apps/web-platform/lib/legal/disclosures.ts`: apply CLO Item L3.6 verbatim `RUNTIME_COST_DISCLOSURE` (preserving `"disclaims warranty for runtime cost"` BSL substring; leaving `RUNTIME_AI_DISCLOSURE` untouched).
4. Update `apps/web-platform/components/settings/api-usage-section.tsx` (header subtitle, `EmptyState`, `WorkflowBreakdown` subhead, and provenance footnote removing `"Actual spend"`, `"no middle layer"`, `"Nothing is left out"`, and `"match to the cent"`, per CPO §3.1 & CTO T3).
5. Update `apps/web-platform/components/settings/delegation-funded-pane.tsx` (subtitle, `spendUnavailable` banner, `Cap Left` → `Est. Limit Left`, footer legend, revoke confirm dialog per CPO §3.2 & CTO T4) and sibling `apps/web-platform/components/chat/delegation-banner.tsx` (`"daily cap still applies"` → stop-new-requests wording).
6. Update `apps/web-platform/components/scope-grants/scope-grant-row.tsx` (footer cost disclosure per CPO §3.3).
7. Update `apps/web-platform/components/chat/chat-surface.tsx` and `apps/web-platform/components/chat/workflow-lifecycle-bar.tsx` (preserve amber `Spend unavailable`, clarify `not $0` and `est. (settled turns)` with `title` tooltips noting in-flight/late-adjustment exclusion per CPO §3.5).
8. Update unit/RTL tests in lockstep: `test/api-usage-section.test.tsx`, `test/components/settings/api-usage-breakdown.test.tsx`, `test/components/dashboard/failure-reason-copy.test.ts`, plus targeted assertions for `delegation-funded-pane`, `delegation-banner`, `scope-grant-row`, `chat-surface`/`workflow-lifecycle-bar`, and `today-banner.test.tsx`.

### Phase 2 — Canonical KB Sources (`brand-guide.md`, Product, Finance, Marketing, Sales) (`OD08-W1`)

1. Reconcile `knowledge-base/marketing/brand-guide.md` per CMO §1 (Claim-Plus-Control bullet 2, append 2 OD-08 banned-claim bullets, Do's, General register, Value Props, Example Phrases, X/Twitter, Website, Blog — preserving `blog-audience-contract.test.ts` anchor headings).
2. Reconcile Product & Finance canonicals per CPO §2 and CFO §1.2–1.3: `knowledge-base/overview/vision.md`, `knowledge-base/product/{pricing-strategy,business-validation,roadmap,competitive-intelligence}.md`, `knowledge-base/finance/cost-model.md`, and `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md` (`Q9` `monthly_hard_cap_usd` → `monthly_spend_limit_usd` + `exposure_status` + Deviation #8).
3. Reconcile Marketing & Sales outbound/strategy/battlecards per CMO §3: `knowledge-base/marketing/{marketing-strategy,content-strategy,seo-refresh-queue,recruitment-messaging-templates}.md`, `knowledge-base/sales/{segment-b-outreach-templates,segment-b-qualification-scorecard}.md`, and the 5 conflicting `knowledge-base/sales/battlecards/tier-0-{cursor,dev-agencies-freelancers,devin-cofounder,diy-ai-builders,fractional-cto}.md` (`tier-0-anthropic-cowork.md` verified clean).

### Phase 3 — Public Web Surfaces (`soleur.ai`) & Legal Lockstep (`OD08-W2` + `OD08-W3`)

1. Apply CMO §2 exact replacement copy across all 10 `soleur.ai` files: `plugins/soleur/docs/{index.njk,llms.txt.njk,_includes/page-freshness.njk,pages/{ai-cto,pricing,about,company-as-a-service}.njk}` and all 3 affected blog posts (`production-readiness-checklist-non-technical-founder.md`, `fractional-cto-vs-dev-agency-vs-ai-cto.md`, `lovable-bolt-mvp-to-production.md`), keeping HTML FAQs and `FAQPage` JSON-LD 100% verbatim synced and adding `updated: 2026-12-25` to edited blog frontmatter.
2. Apply CLO Item L3.1–L3.5 exact verbatim legal replacements (Option B default — keeping `terms-and-conditions.md`, `TC_VERSION = "2.6.2"`, `sub-processors.md`, `article-30-register.md`, `article-30-2-register.md`, `customer-dpa-register.md`, and `## Vendor DPA Status` untouched):
   - `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` + lockstep Eleventy mirrors `plugins/soleur/docs/pages/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` (mirror hero `<p>` date updated to `December 25, 2026`; `/legal/<slug>/` link form preserved) + re-pin `LEGAL_DOC_SHAS` in `apps/web-platform/lib/legal/legal-doc-shas.ts`.
   - `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` (Part 1, §4.2(b)–(d), Schedule A, Order Block).
   - `knowledge-base/legal/delegation-consent-side-letter-template.md` (`template_version: 2.1.0`, `BYOK_SIDE_LETTER_VERSION = "1.0.0"` unchanged, §1.1/§1.3/§6.2/§8.2).
   - `knowledge-base/legal/compliance-posture.md` (top dated HTML comment conditioned on merge, N1 hygiene fix, Legal Documents dates for DPD/PP/GDPR, `#4625 / PR #4627` in-cell correction + sibling `> **Superseded 2026-12-25 (#14514): ...**` blockquote).
   - `knowledge-base/legal/art-22-assessments/PA-22.md` & `knowledge-base/legal/data-processing-agreements/anthropic.md` (`$2.00` → `$2.60` + best-effort framing).
   - *(Conditional Option A path — ONLY if operator overrides `OD-08-FREEZE` to Option A: apply CLO Item L3.7 to `docs/legal/terms-and-conditions.md` + mirror, bump `TC_VERSION` `2.6.2 -> 2.6.3` + `TC_DOCUMENT_SHA` + `TC_BUMP_METADATA` + 3 seed scripts + `compliance-posture.md` T&C row, and append PA-13/PA-22 brackets to `article-30-register.md` preserving `check-pa-22.sh` anchors.)*
3. Build Eleventy (`SOLEUR_DOCS_OFFLINE=1 npm run docs:build`), run `node plugins/soleur/docs/scripts/screenshot-gate.mjs` (`cq-eleventy-critical-css-screenshot-gate`, verifying Tile #2 visual balance & zero horizontal overflow), and run all 5 legal CI gates (`check-tc-document-sha.sh`, `lint-legal-mirror-drift-baseline.sh`, `lint-legal-scope-block-placement.sh`, `lint-legal-registers.sh`, `check-pa-22.sh`, `legal-doc-consistency.test.ts`, `legal-doc-shas-guard.test.ts`).

### Phase 4 — ADR & Domain-Model Amendments (`OD08-W5`)

1. Add append-only dated `## Amendment — 2026-12-25 (#14514)` addenda to `ADR-040`, `ADR-042`, `ADR-045`, and `ADR-344` (never touching `ADR-030`, `ADR-041`, or archived specs).
2. Update `knowledge-base/engineering/architecture/domain-model.md` `BR-BYOK-1` prose (preserving `BR-BYOK-1` ID and unbackticked migration filenames) and verify `plugins/soleur/test/c4-count-parity.test.sh` and `domain-model-drift.sh`.

### Phase 5 — Active `.pen` Wireframes & PNG Re-Exports (`OD08-W6`)

1. Per CTO T5: retrieve `PENCIL_CLI_KEY` from Doppler (`soleur/dev`, read-only, never printed, `set +x`) into `PEN_CLI_KEY` and update all 6 committed `.pen` files per CPO §4 (`design-partner-application.pen`, `homepage-hero-ai-engineering-department.pen`, `partner-mode-home.pen`, `l5-runaway-guard-surfaces.pen` incl. ADR-041 rolling `1-hour` fix, `mobile-phase-3-tables-and-sheets.pen`, `workflow-cost-breakdown.pen`).
2. Re-export all affected PNG screenshots via headless `@pen.dev/cli`, verify SHA-256 changes, zero layout/clipping problems, WCAG 2.2 AA contrast at desktop and 390px mobile, and untouched SHA-256 on historical OpenRouter `.pen` files. Halt/escalate loudly if Doppler key is unavailable (never ship stale PNGs).

### Phase 6 — Deterministic §5A Financial-Claim Regression Guards (`OD08-W7`)

1. Create `apps/web-platform/test/financial-claim-census-guard.test.ts` and register it in `apps/web-platform/test/repo-wide-suites.ts` (green with `repo-wide-containment.test.ts`). Implement Guard 1 of `## Guard Contract` below with structural directory walking, per-root non-vacuity floors, symlink refusal, `**Last Updated:**`-only paren-depth `*(...)*` stripping, clause-scoped negation handling, and all mutation-matrix fixtures.
2. Extend `plugins/soleur/test/segment-b-positioning-guard.test.ts` (`BANNED` rules + mutation fixtures) to cover the new OD-08 banned-claim classes across built `_site/` output, `segment-b-outreach-templates.md`, and open `seo-refresh-queue.md` rows (CMO-C4 / Guard 2 of `## Guard Contract`).

### Phase 7 — Verification, Counsel Attestation & Pre-Merge Sign-Off (`OD08-W8a` + `OD08-W8b`)

1. Author and commit internal v1 Counsel-Review CLO-Attestation `knowledge-base/legal/audits/2026-12-counsel-review-14514.md` (verified against final `git diff origin/main...HEAD`; conditioned on merge; zero `DETERMINATION_PATTERN` strings so `lint-legal-registers.sh` passes).
2. Run full affected local gates (`next typegen`, `tsc --noEmit`, `constraint-gates.sh`, `lint-fixture-content.mjs`, `markdownlint-cli2`, Eleventy build + `screenshot-gate.mjs`, all 5 legal CI gates, `financial-claim-census-guard.test.ts`, `repo-wide-containment.test.ts`, `segment-b-positioning-guard.test.ts`, `blog-jargon-scan.sh`, `blog-audience-contract.test.ts`, `marketing-content-drift.test.ts`, `c4-count-parity.test.sh`).
3. Collect written pre-merge sign-off from Operator + CPO + CFO + CLO + CMO + CTO; align `#14514` GitHub milestone; merge and verify live on `soleur.ai` and `app.soleur.ai` before `#14404` PR D customer-BYOK enablement.

## Files to Create

- `apps/web-platform/lib/leader-loop-constants.ts` (zero-import SSOT leaf for `PER_SPAWN_COST_CEILING_CENTS = 260`, CTO T2)
- `apps/web-platform/test/financial-claim-census-guard.test.ts` (deterministic §5A financial-claim census regression guard + mutation suite, CTO T1)
- `knowledge-base/legal/audits/2026-12-counsel-review-14514.md` (mandatory Phase 5.5 internal v1 Counsel-Review CLO-Attestation memo, CLO L3.8)

## Files to Edit

### Live App & Tests (`apps/web-platform/`)

- `apps/web-platform/server/inngest/leader-prompts/constants.ts` (re-export `PER_SPAWN_COST_CEILING_CENTS` from `lib/leader-loop-constants.ts`)
- `apps/web-platform/components/dashboard/failure-reason-copy.ts`
- `apps/web-platform/lib/legal/disclosures.ts`
- `apps/web-platform/lib/legal/legal-doc-shas.ts` (re-pin DPD, PP, GDPR SHAs only)
- `apps/web-platform/components/settings/api-usage-section.tsx`
- `apps/web-platform/components/settings/delegation-funded-pane.tsx`
- `apps/web-platform/components/scope-grants/scope-grant-row.tsx`
- `apps/web-platform/components/chat/chat-surface.tsx`
- `apps/web-platform/components/chat/workflow-lifecycle-bar.tsx`
- `apps/web-platform/components/chat/delegation-banner.tsx`
- `apps/web-platform/test/repo-wide-suites.ts`
- `apps/web-platform/test/api-usage-section.test.tsx`
- `apps/web-platform/test/components/settings/api-usage-breakdown.test.tsx`
- `apps/web-platform/test/components/dashboard/failure-reason-copy.test.ts`

### Public Web Surfaces, Legal Mirrors & Plugin Guard (`plugins/soleur/`)

- `plugins/soleur/docs/index.njk`
- `plugins/soleur/docs/pages/ai-cto.njk`
- `plugins/soleur/docs/pages/pricing.njk`
- `plugins/soleur/docs/pages/about.njk`
- `plugins/soleur/docs/_includes/page-freshness.njk`
- `plugins/soleur/docs/llms.txt.njk`
- `plugins/soleur/docs/pages/company-as-a-service.njk`
- `plugins/soleur/docs/blog/production-readiness-checklist-non-technical-founder.md`
- `plugins/soleur/docs/blog/fractional-cto-vs-dev-agency-vs-ai-cto.md`
- `plugins/soleur/docs/blog/lovable-bolt-mvp-to-production.md`
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`
- `plugins/soleur/docs/pages/legal/privacy-policy.md`
- `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `plugins/soleur/test/segment-b-positioning-guard.test.ts`

### Canonical Legal Docs (`docs/legal/`)

- `docs/legal/data-protection-disclosure.md`
- `docs/legal/privacy-policy.md`
- `docs/legal/gdpr-policy.md`
- *(Frozen under CLO Option B, untouched unless operator selects Option A at `OD-08-FREEZE`: `docs/legal/terms-and-conditions.md`, `plugins/soleur/docs/pages/legal/terms-and-conditions.md`, `apps/web-platform/lib/legal/tc-version.ts`, `knowledge-base/legal/article-30-register.md`.)*

### Knowledge Base — Brand, Product, Finance, Sales, Legal, ADRs & Design (`knowledge-base/`)

- `knowledge-base/marketing/brand-guide.md`
- `knowledge-base/overview/vision.md`
- `knowledge-base/product/pricing-strategy.md`
- `knowledge-base/product/business-validation.md`
- `knowledge-base/product/roadmap.md`
- `knowledge-base/product/competitive-intelligence.md`
- `knowledge-base/marketing/marketing-strategy.md`
- `knowledge-base/marketing/content-strategy.md`
- `knowledge-base/marketing/seo-refresh-queue.md`
- `knowledge-base/finance/cost-model.md`
- `knowledge-base/sales/segment-b-outreach-templates.md`
- `knowledge-base/marketing/recruitment-messaging-templates.md`
- `knowledge-base/sales/segment-b-qualification-scorecard.md`
- `knowledge-base/sales/battlecards/tier-0-cursor.md`
- `knowledge-base/sales/battlecards/tier-0-dev-agencies-freelancers.md`
- `knowledge-base/sales/battlecards/tier-0-devin-cofounder.md`
- `knowledge-base/sales/battlecards/tier-0-diy-ai-builders.md`
- `knowledge-base/sales/battlecards/tier-0-fractional-cto.md`
- `knowledge-base/legal/segment-b-design-partner-agreement-draft.md`
- `knowledge-base/legal/delegation-consent-side-letter-template.md`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/legal/art-22-assessments/PA-22.md`
- `knowledge-base/legal/data-processing-agreements/anthropic.md`
- `knowledge-base/engineering/architecture/decisions/ADR-040-byok-delegations-resolver-and-grace.md`
- `knowledge-base/engineering/architecture/decisions/ADR-042-anthropic-sdk-inside-inngest-leader-loop.md`
- `knowledge-base/engineering/architecture/decisions/ADR-045-byok-delegation-consent-gate-and-in-flight-billing-boundary.md`
- `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
- `knowledge-base/engineering/architecture/domain-model.md`
- `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md`
- `knowledge-base/product/design/icp-realignment/design-partner-application.pen` (+ re-exported affected PNGs under `icp-realignment/screenshots/`)
- `knowledge-base/product/design/icp-realignment/homepage-hero-ai-engineering-department.pen` (+ re-exported affected PNGs under `icp-realignment/screenshots/`)
- `knowledge-base/product/design/icp-realignment/partner-mode-home.pen` (+ re-exported affected PNGs under `icp-realignment/screenshots/`)
- `knowledge-base/product/design/runaway-guard/l5-runaway-guard-surfaces.pen` (+ re-exported affected PNGs under `runaway-guard/screenshots/`)
- `knowledge-base/product/design/mobile-phase-3/mobile-phase-3-tables-and-sheets.pen` (+ re-exported affected PNGs under `mobile-phase-3/screenshots/`)
- `knowledge-base/product/design/byok-cost-tracking/workflow-cost-breakdown.pen` (+ re-exported affected PNGs under `byok-cost-tracking/screenshots/`)

## Quantified Bottom-Up Effort Estimate (WBS — Distinct from `#14404` `W32`)

Per `#14514` AC5 and CFO estimation discipline (`2026-12-18-estimate-scope-double-count-hosted-opencode.md`): strictly separated from `#14404` `W32` (zero hours absorbed into `W32`), zero cross-discipline summing into a fake blended total, and external waiting tracked separately as elapsed calendar time.

| ID | Discipline Bucket | Class | Primary Owner | Countable Work Primitives | Low–High Range |
|---|---|---|---|---|---|
| `OD08-W1` | Marketing / Product / Finance / Sales Copy | `reuse with adaptation` | CPO / CMO / CFO | 1 three-way semantics matrix + 2 finance/pricing + 5 marketing/vision + 3 product + 8 sales/outbound/battlecard docs + 1 Q9 design contract | **1.5–2.5** copy/domain person-days |
| `OD08-W2` | Engineering (Web / Docs) | `reuse with adaptation` | Web / Docs Eng | 7 `.njk` templates + 2 JSON-LD syncs + 3 blog posts (+ JSON-LD) + Eleventy build + critical-CSS screenshot gate | **1.0–2.0** engineering person-days |
| `OD08-W3` | Internal Legal / Compliance | `reuse with adaptation` | CLO (+ Compliance Eng) | 3 canonical legal docs + 3 mirrors + `LEGAL_DOC_SHAS` re-pin (Option B; +T&C/Art-30 re-estimate only if Option A selected) + 2 draft instruments + `compliance-posture.md` + `PA-22.md`/`anthropic.md` + `disclosures.ts` + `2026-12-counsel-review-14514.md` | **2.0–3.5** internal legal/compliance person-days (`$0.00` external counsel) |
| `OD08-W4` | Engineering (Frontend / Web Platform) | `reuse with adaptation` | Frontend Eng | Zero-import `lib/leader-loop-constants.ts` + 8 UI/copy files + updated RTL/unit suites + `next typegen`/`tsc`/`constraint-gates.sh` | **1.5–2.5** engineering person-days |
| `OD08-W5` | Engineering (Architecture) | `reuse with adaptation` | Architecture Eng | 4 ADR dated addenda (`ADR-040`, `042`, `045`, `344`) + `domain-model.md` `BR-BYOK-1` + C4/domain-model parity checks | **0.5–1.0** engineering person-days |
| `OD08-W6` | Design (Pencil / UX) | `reuse with adaptation` | UX Design Lead | 6 `.pen` files (32+ text nodes) + headless `@pen.dev/cli` PNG re-exports + 390px/WCAG AA visual check + historical SHA preservation | **1.5–3.0** design person-days |
| `OD08-W7` | Engineering (QA / Tooling) | `net-new` | QA / Tooling Eng | Net-new `financial-claim-census-guard.test.ts` (`REPO_WIDE_SUITES`) + Guard 1 `segment-b-positioning-guard.test.ts` extension + mutation suites | **1.0–2.0** engineering person-days |
| `OD08-W8a` | Multi-Agent / Domain Review | `reuse with adaptation` | CTO/CFO/CLO/CPO/CMO/UX | Plan-stage 5-leader review + pre-merge multi-agent review + 1 bounded fix round | **1.0–2.0** review lead-days |
| `OD08-W8b` | Independent QA & Live Verification | `reuse with adaptation` | Independent QA Eng | Desktop/mobile browser + JSON-LD + CSS pass on `soleur.ai`, spend/cap pass on `app.soleur.ai`, post-merge live deploy verification | **1.0–1.5** QA person-days |
| `OD08-EXT` | External / Operator Waiting | `external dependency` | Operator / External Counsel | Operator approval turnaround; external French *avocat* review deferred to Paid Customer #2 / first enterprise DPA | **UNESTIMATED** elapsed time (`$0.00` spend) |

**Per-Discipline Subtotals (Never Summed Across Disciplines):**

- **Engineering** (`OD08-W2` + `OD08-W4` + `OD08-W5` + `OD08-W7`): **4.0–7.5 engineering person-days**
- **Marketing / Product / Finance / Sales Copy** (`OD08-W1`): **1.5–2.5 copy/domain person-days**
- **Internal Legal / Compliance** (`OD08-W3`): **2.0–3.5 internal legal/compliance person-days**
- **Design (Pencil / UX)** (`OD08-W6`): **1.5–3.0 design person-days**
- **Multi-Agent / Domain Review** (`OD08-W8a`): **1.0–2.0 review lead-days**
- **Independent QA & Live Verification** (`OD08-W8b`): **1.0–1.5 QA person-days**
- **External Waiting** (`OD08-EXT`): **UNESTIMATED elapsed calendar time**
- **Total Incremental External Spend (`#14514`):** **`$0.00`**

## User-Brand Impact

- **If this lands broken, the user experiences:** Contradictory spending-limit promises on `soleur.ai` (`"We never: Spend over the limit you set"`, `"never above the monthly limit"`, `"no automatic overage"`), false billing-precision claims on `app.soleur.ai` (`"no middle layer"`, `"match to the cent"`, stale `$2.00` vs `$2.60`), or inaccurate legal disclosures (`"stops in-flight billing within one turn"`) colliding with an actual provider invoice exceeding a configured BYOK limit — or a broken Eleventy build / FOUC layout regression on `soleur.ai` / broken `RUNTIME_COST_DISCLOSURE` BSL parity on `/dashboard`.
- **If this leaks, the user's money & trust are exposed via:**
  - *Public web & blog (`soleur.ai` `/`, `/ai-cto/`, `/pricing/`, `/about/`, `/company-as-a-service/`, `/llms.txt`, 3 blog posts):* a beta founder relies on `"hard cap / no automatic overage"` and suffers unexpected direct provider overage on in-flight or late-reported usage (French *Code de la consommation* Art. L.121-2 / L.121-5 misleading-practice exposure).
  - *Live app (`api-usage-section.tsx`, `delegation-funded-pane.tsx`, `delegation-banner.tsx`, `scope-grant-row.tsx`, `disclosures.ts`, `failure-reason-copy.ts`, `chat-surface.tsx`, `workflow-lifecycle-bar.tsx`):* a user treats recorded settled spend as final provider invoice or misreads `UNKNOWN` spend as `$0`, authorizing further runs past their budget.
  - *Legal notices & draft partner agreements (`docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md`, mirrors, `segment-b-design-partner-agreement-draft.md`, `delegation-consent-side-letter-template.md`):* misstatement of withdrawal/cap behavior contradicts `PA-23` / `ADR-208` or conflates Model 1 and Customer-BYOK billing liability.
  - *Copy-generating KB & `.pen` wireframes (`brand-guide.md`, outbound templates, battlecards, 6 `.pen` files + PNGs):* automated content crons or future designers regenerate the retired over-claims onto live surfaces.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single beta founder screenshotting a provider bill above their configured limit next to `"We never: Spend over the limit you set"` or `"match to the cent"` is an immediate brand-destroying trust and regulatory incident, making `single-user incident` (with `requires_cpo_signoff: true`) the required tier rather than `aggregate pattern`.

## Observability

```yaml
liveness_signal:
  what: "Cloudflare Pages static deployment serving soleur.ai (/pricing/, /ai-cto/, /) and app.soleur.ai web-platform HTTP health plus always-on CI repo-wide financial-claim census guard and Eleventy screenshot gate"
  cadence: "Per-PR and per-merge-to-main in CI; continuous edge serving on Cloudflare Pages and app.soleur.ai"
  alert_target: "GitHub required checks (CI / test, quality-guards, deploy-docs) and Sentry web-platform error alerts"
  configured_in: ".github/workflows/ci.yml, .github/workflows/deploy-docs.yml, apps/web-platform/test/repo-wide-suites.ts"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (app.soleur.ai runtime) and GitHub Actions check annotations (soleur.ai build, screenshot-gate, legal SHA/drift guards, §5A census guard)"
  fail_loud: "Non-zero exit in financial-claim-census-guard.test.ts, segment-b-positioning-guard.test.ts, check-tc-document-sha.sh, lint-legal-mirror-drift-baseline.sh, or screenshot-gate.mjs blocks merge before deployment"

failure_modes:
  - mode: "Reintroduction of banned hard-cap / no-automatic-overage / match-to-the-cent / stops-in-flight-billing claim in any §5A/§5B source or built soleur.ai page"
    detection: "Always-on Vitest repo-wide project (financial-claim-census-guard.test.ts) and Eleventy Guard 1 (segment-b-positioning-guard.test.ts) fail CI with file, line, rule ID, and offending excerpt"
    alert_route: "GitHub PR required check failure (blocks merge)"
  - mode: "Canonical docs/legal/*.md diverges from Eleventy mirror or LEGAL_DOC_SHAS pin"
    detection: "check-tc-document-sha.sh, lint-legal-mirror-drift-baseline.sh, and legal-doc-consistency.test.ts fail CI"
    alert_route: "GitHub PR required check failure (blocks merge)"
  - mode: "Critical-CSS FOUC or Tile #2 layout overflow on soleur.ai after copy expansion"
    detection: "plugins/soleur/docs/scripts/screenshot-gate.mjs fails on desktop (1440x900), phone (390x844), or narrow phone (320x700) viewports and emits failure screenshots"
    alert_route: "GitHub Actions deploy-docs / CI check failure"
  - mode: "PER_SPAWN_COST_CEILING_CENTS drifts from failure-reason-copy.ts or triggers client->server secret import boundary"
    detection: "failure-reason-copy.test.ts and apps/web-platform/scripts/constraint-gates.sh (.dependency-cruiser.cjs) fail CI"
    alert_route: "GitHub PR required check failure (blocks merge)"

logs:
  where: "GitHub Actions workflow logs (CI, pr-quality-guards, deploy-docs) and Better Stack / Sentry for app.soleur.ai"
  retention: "GitHub Actions logs 90 days; Sentry 90 days; Better Stack EU logs per existing expenses.md posture ($0 incremental)"

discoverability_test:
  command: "curl -sS -o /dev/null -w '%{http_code}\n' --max-time 10 https://soleur.ai/pricing/"
  expected_output: "200"
```

## Guard Contract

### Guard 1 — Repo-Wide §5A/§5B Financial-Claim Census Regression Guard

**Property.** No active file across public docs (`plugins/soleur/docs/**`), canonical legal docs (`docs/legal/**`), active strategy/brand/sales/finance/legal/design knowledge-base roots (`knowledge-base/{marketing,sales,product,overview,finance,legal}/**`, `knowledge-base/engineering/architecture/domain-model.md`), or live-app UI/disclosure modules (`apps/web-platform/{components,lib/legal}/**`) introduces an unqualified `"hard cap"`, `"never above the monthly limit"`, `"no automatic overage"`, `"no surprise overage"`, `"stops in-flight billing within one turn"`, `"no middle layer"`, `"match to the cent"`, or stale `"$2.00"` leader-loop cost-ceiling claim.

**Assembly.** Structural filesystem walk implemented in `apps/web-platform/test/financial-claim-census-guard.test.ts` and registered in `apps/web-platform/test/repo-wide-suites.ts` (enforced by `apps/web-platform/test/repo-wide-containment.test.ts` so the suite runs on EVERY PR including docs-only and KB-only diffs). The walker recursively enumerates every regular file (`lstatSync`, symlinks rejected fail-closed) under the declared root directories, excluding ONLY immutable archival/dated paths (`**/archive/**`, `knowledge-base/legal/audits/**`, `knowledge-base/marketing/{audits,distribution-content,copy}/**`, `knowledge-base/project/{plans,specs,learnings}/**`, `knowledge-base/operations/expenses.md`, and pre-cutoff dated blog posts matching Guard 1's `CUTOFF`). Each root asserts a non-vacuity file-count floor (`> 0`). For `docs/legal/*.md` and `plugins/soleur/docs/pages/legal/*.md`, paren-depth `*(...)*` stripping runs **strictly** inside the leading `**Last Updated:**` changelog paragraph (never on body italics); negated/prohibition policy sentences (e.g., `"never promise 'hard cap'"` in `brand-guide.md` Banned Claims) are excused only via explicit clause-scoped negation/prohibition patterns verified by dedicated positive and negative unit fixtures. **Anchor:** the suite is wired into the always-on `repo-wide` Vitest project (`vitest.config.ts`) and pinned by `repo-wide-containment.test.ts`, plus independently cross-checked on rendered HTML by Guard 2 (`segment-b-positioning-guard.test.ts` in Bun) — weakening one guard without the other still fails CI.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject `"You set a monthly hard cap with no automatic overage."` into a body paragraph of a fixture file under `plugins/soleur/docs/pages/` (including italicized `*hard cap*` in body prose to prove body italics are NOT stripped) | RED |
| 2 | Target guard's OWN dispatch: pass an empty root directory (0 files discovered) or a symlink entry to the walker | RED (non-vacuity floor `> 0` & symlink refusal) |
| 3 | Add a SECOND offending file (`z-second.md` with `"stops in-flight billing within one turn"`) after a compliant first file (`a-first.md`) in the same scanned root | RED (proves scan does not stop at first compliant member) |
| 4 | Precondition-holds-property-fails: inject `"never above the monthly limit"` inside a compliant-looking `docs/legal/` body paragraph (outside `**Last Updated:**`) and inject `"match to the cent"` inside an `apps/web-platform/components/` `.tsx` string literal | RED |
| 5 | Harness mutation: invert or drop one banned rule from the exported `OD08_BANNED_CLAIM_RULES` array in the test harness self-test | RED (positive self-test asserts every rule ID fires on its own synthetic offender) |
| 6 | Must-PASS non-canonical input: (a) a legal `**Last Updated:**` paragraph with nested-paren historical note `*(Previous: ... (PR #4627) stops in-flight billing within one turn)*`, (b) a Banned Claims policy sentence `"Never promise an unqualified \"hard cap\" or \"no automatic overage\"."`, and (c) remediation's own replacement prose (`"We pause new work at your monthly limit until you approve more."`) | GREEN |

### Guard 2 — Built-Site & Outbound OD-08 Claim Extension in Guard 1 (`segment-b-positioning-guard.test.ts`)

**Property.** No rendered Eleventy page (`_site/**/*.html`, `llms.txt`, `blog/feed.xml`), sendable outreach template (`knowledge-base/sales/segment-b-outreach-templates.md`), or open SEO refresh queue row (`knowledge-base/marketing/seo-refresh-queue.md`) publishes an unqualified `"hard cap"`, `"never above the monthly limit"`, `"no automatic overage"`, `"no surprise overage"`, `"stops in-flight billing within one turn"`, `"no middle layer"`, or `"match to the cent"` claim.

**Assembly.** Extension of the existing `BANNED: Rule[]` array and unit mutation suite in `plugins/soleur/test/segment-b-positioning-guard.test.ts`, whose chokepoint is the compiled Eleventy `_site/` output (covering `_data/*.js`, `_includes/*.njk`, page frontmatter, visible text, `<noscript>`, crawler-read attributes, and every parsed JSON-LD string) plus `scanOutreach`, `scanDistribution`, and `scanQueue`. Because Guard 2 scans rendered HTML/JSON-LD after Nunjucks expansion while Guard 1 scans source trees, neither can mask a regression in the other.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject `"Spend over the monthly limit you set"` or `"never above the monthly limit"` into rendered HTML or `FAQPage` JSON-LD text passed to `scanHtmlPage` | RED |
| 2 | Target guard's OWN dispatch: run the built-site check against an empty directory missing `REQUIRED_PAGES` (`index.html`, `pricing/index.html`, `ai-cto/index.html`) | RED |
| 3 | Add a SECOND offending sentence (`"No automatic overage on any plan."`) after a compliant first sentence in `scanOutreach` and in a second open row of `scanQueue` | RED |
| 4 | Must-PASS non-canonical input: pass the exact new CMO replacement copy for `index.njk`, `ai-cto.njk` (HTML + JSON-LD), `pricing.njk`, `fractional-cto-vs-dev-agency-vs-ai-cto.md`, `segment-b-outreach-templates.md`, and `seo-refresh-queue.md` | GREEN |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14514] Canonical copy-generating sources (§5B — prevents regeneration of conflicting claims): `brand-guide.md`, `vision.md`, `pricing-strategy.md`, `business-validation.md`, `roadmap.md`, `competitive-intelligence.md`, `marketing-strategy.md`, `content-strategy.md`, `seo-refresh-queue.md`, `cost-model.md`" | Phase 2 / `OD08-W1` / `Files to Edit` (KB section) | mapped |
| 2 | "[issue #14514] Public web surfaces (`soleur.ai`, §5A): `index.njk`, `pages/ai-cto.njk` (+ FAQPage JSON-LD), `pages/pricing.njk` (+ JSON-LD), `pages/about.njk`, `_includes/page-freshness.njk`, `llms.txt.njk`, `pages/company-as-a-service.njk`, `blog/production-readiness-checklist-non-technical-founder.md`" | Phase 3 / `OD08-W2` / `Files to Edit` (plus 2 extra HEAD blog hits `fractional-cto-vs-dev-agency-vs-ai-cto.md` and `lovable-bolt-mvp-to-production.md`) | mapped |
| 3 | "[issue #14514] Outbound & sales templates (§5A/§5B): `segment-b-outreach-templates.md`, `recruitment-messaging-templates.md`, `segment-b-qualification-scorecard.md`, `battlecards/tier-0-*.md`" | Phase 2 / `OD08-W1` / `Files to Edit` (5 conflicting battlecards; 6th `tier-0-anthropic-cowork.md` verified 0 cap hits) | mapped |
| 4 | "[issue #14514] Legal documents, mirrors & draft partner instruments (§5A/§5B): `docs/legal/{terms-and-conditions,data-protection-disclosure,privacy-policy,gdpr-policy}.md` and their `plugins/soleur/docs/pages/legal/` mirrors (+ `LEGAL_DOC_SHAS` re-pin), `knowledge-base/legal/{segment-b-design-partner-agreement-draft,delegation-consent-side-letter-template,article-30-register,compliance-posture}.md`" | Phase 3 / `OD08-W3` / `OD-08-FREEZE` (`docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` + mirrors + `LEGAL_DOC_SHAS`, DPA draft, Side Letter, `compliance-posture.md`, `PA-22.md`, `anthropic.md` mapped; `terms-and-conditions.md` & `article-30-register.md` held frozen under CLO Option B pending `OD-08-FREEZE` operator confirmation, with Option A text drafted) | mapped (Option B freeze surfaced via `OD-08-FREEZE`) |
| 5 | "[issue #14514] Live-app cap/usage surfaces & ADR alignment (§5A/§5B, CTO review): `api-usage-section.tsx`, `delegation-funded-pane.tsx`, `scope-grant-row.tsx`, `lib/legal/disclosures.ts`, `failure-reason-copy.ts` (reconcile stale `$2.00` vs ADR-041 `$2.60`), `chat-surface.tsx`; `ADR-040, ADR-042, ADR-045, ADR-344`" | Phase 1 (`OD08-W4`) & Phase 4 (`OD08-W5`) / `Files to Edit` + `Files to Create` (`lib/leader-loop-constants.ts`) | mapped |
| 6 | "[issue #14514] Active design targets with conflicting cap copy (§5B): `designer-alignment-pack.md`, `design-partner-application.pen`, `homepage-hero-ai-engineering-department.pen`, `partner-mode-home.pen`, `l5-runaway-guard-surfaces.pen`, `mobile-phase-3-tables-and-sheets.pen`, `workflow-cost-breakdown.pen` (and rendered PNGs where updated)" | Phase 2 (`designer-alignment-pack.md`) & Phase 5 (`OD08-W6`, all 6 `.pen` + headless PNG re-exports) | mapped |
| 7 | "[issue #14514] Re-run of the §5 financial-claim census reports 0 unresolved §5A conflicts." | Phase 6 (`OD08-W7`: `financial-claim-census-guard.test.ts` + Guard 1 extension) & `## Guard Contract` | mapped |
| 8 | "[issue #14514] Separate quantified estimate recorded for this remediation PR (not absorbed into `#14404` `W32`)." | `## Quantified Bottom-Up Effort Estimate` (CFO WBS `OD08-W1`..`OD08-W8b` + `OD08-EXT`) | mapped |
| 9 | "[issue #14514] Written sign-off from Operator + CPO + CFO + CLO (plus CMO for `soleur.ai`/`brand-guide.md` and CTO for ADR/live-app edits)." | `## Domain Review`, `decision-challenges.md`, Phase 0 & Phase 7 | mapped |
| 10 | "[issue #14514] PR merged and verified live on `soleur.ai` and `app.soleur.ai` before `#14404` PR D customer-BYOK production flag enablement." | Phase 7 (`OD08-W8b`), `## Observability`, AC-12 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1 live-app files (`api-usage-section.tsx`, `delegation-funded-pane.tsx`, `scope-grant-row.tsx`, `disclosures.ts`, `failure-reason-copy.ts`, `chat-surface.tsx`) + test updates | asks 5 | asked |
| `apps/web-platform/lib/leader-loop-constants.ts` + `constants.ts` re-export | — | inferred — justification: `.dependency-cruiser.cjs` (`SOLEUR-DEBT #5850`) forbids client-imported `failure-reason-copy.ts` from importing `server/inngest/leader-prompts/constants.ts`; zero-import `lib/` leaf makes `$2.60` SSOT drift structurally impossible (CTO T2) |
| `apps/web-platform/components/chat/workflow-lifecycle-bar.tsx` & `delegation-banner.tsx` | — | inferred — justification: sibling live-app surfaces discovered on HEAD rendering bare `~$X.XXXX` without `est.` and `"daily cap still applies"` directly adjacent to `chat-surface.tsx` and `delegation-funded-pane.tsx` (CPO + CTO T4) |
| Phase 2 KB files (`brand-guide.md`, `vision.md`, `pricing-strategy.md`, `business-validation.md`, `roadmap.md`, `competitive-intelligence.md`, `marketing-strategy.md`, `content-strategy.md`, `seo-refresh-queue.md`, `cost-model.md`, outreach/recruitment/scorecard, 5 battlecards, `designer-alignment-pack.md`) | asks 1, 3, 6 | asked |
| Phase 3 `soleur.ai` `.njk` files + `production-readiness-checklist-non-technical-founder.md` | asks 2 | asked |
| `plugins/soleur/docs/blog/fractional-cto-vs-dev-agency-vs-ai-cto.md` & `lovable-bolt-mvp-to-production.md` | — | inferred — justification: live post-cutoff public blog posts discovered by fresh HEAD grep carrying direct §5A `"hard cap with no automatic overage"` conflicts; omitting them fails ask 7 (`0 unresolved §5A conflicts`) |
| Phase 3 legal files (`data-protection-disclosure.md`, `privacy-policy.md`, `gdpr-policy.md`, mirrors, `LEGAL_DOC_SHAS`, DPA draft, Side Letter, `compliance-posture.md`) | asks 4 | asked |
| `knowledge-base/legal/art-22-assessments/PA-22.md` & `data-processing-agreements/anthropic.md` | — | inferred — justification: cited in `#14404` `review-consolidation-2026-12-20.md` §5B and verified on HEAD carrying stale `$2.00` per-spawn ceiling contradicting live `$2.60` (`#5849`) |
| `knowledge-base/legal/audits/2026-12-counsel-review-14514.md` | — | inferred — justification: mandatory `soleur:ship` Phase 5.5 Counsel-Review CLO-Attestation Gate for `single-user incident` PRs editing `docs/legal/*` (CLO L3.8) |
| Phase 4 ADRs (`ADR-040`, `ADR-042`, `ADR-045`, `ADR-344`) | asks 5 | asked |
| `knowledge-base/engineering/architecture/domain-model.md` (`BR-BYOK-1`) | — | inferred — justification: verified live on HEAD (`L62`) claiming `"stops in-flight billing within one turn"`, directly contradicting `PA-23` / `ADR-208` and failing the §5A/§5B regression guard (CTO C5) |
| Phase 5 `.pen` files (6 files + re-rendered PNGs) | asks 6 | asked |
| Phase 6 `apps/web-platform/test/financial-claim-census-guard.test.ts`, `repo-wide-suites.ts`, and `plugins/soleur/test/segment-b-positioning-guard.test.ts` extension | asks 7 | asked (guard placement & Guard 1 mirror ruled by CTO T1 & CMO-C4) |

### Split Assessment

- Subsystems touched: `4` — `apps/web-platform`, `plugins/soleur`, `docs`, `knowledge-base`
- Planned files: `~62` (+ re-exported PNGs) | Estimated changed lines: `~950`
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: **split** (advisory threshold exceeded on all three axes) — **OVERRIDDEN to single atomic PR per CTO Ruling T6 (2026-12-25):** existing CI lockstep guards (`check-tc-document-sha.sh`, `legal-doc-consistency.test.ts`, `segment-b-positioning-guard.test.ts`) and the new `financial-claim-census-guard.test.ts` couple all 4 roots atomically; splitting into sequential PRs creates an intermediate `main` state where `soleur.ai`, `brand-guide.md`, legal disclosures, and `app.soleur.ai` contradict each other and prevents landing the §5A regression guard green on day one without temporary allowlists. Cognitive load is mitigated by committing cleanly per phase in `tasks.md`.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Three-Way Offering Separation on §5A Public Web & Blog):** All 10 `soleur.ai` files (`index.njk`, `ai-cto.njk` + `FAQPage` JSON-LD, `pricing.njk` + `FAQPage` JSON-LD, `about.njk`, `page-freshness.njk`, `llms.txt.njk`, `company-as-a-service.njk`, and all 3 blog posts `production-readiness-checklist-non-technical-founder.md`, `fractional-cto-vs-dev-agency-vs-ai-cto.md` + JSON-LD, `lovable-bolt-mvp-to-production.md`) replace unqualified hard-cap / never-above / no-automatic-overage copy with CMO-approved wording (`new work pauses at your monthly limit until you approve more; running work finishes; connected provider accounts bill under their own limits`), keep HTML FAQs and `FAQPage` JSON-LD 100% verbatim synced, preserve zero public prices, and contain **zero mention of OpenRouter**.
- [ ] **AC-2 (§5B Copy-Generating Canonicals Reconciled):** `brand-guide.md` (Claim-Plus-Control, 2 new OD-08 Banned Claims bullets, voice/value/channel notes), `vision.md`, `pricing-strategy.md`, `business-validation.md`, `roadmap.md`, `competitive-intelligence.md`, `marketing-strategy.md`, `content-strategy.md`, `seo-refresh-queue.md`, `cost-model.md`, `segment-b-outreach-templates.md`, `recruitment-messaging-templates.md`, `segment-b-qualification-scorecard.md`, the 5 conflicting `tier-0-*.md` battlecards, and `designer-alignment-pack.md` (`Q9` `monthly_spend_limit_usd` + `exposure_status`) are updated per CMO/CPO/CFO specs.
- [ ] **AC-3 (Legal Lockstep & Freeze Honored):** `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md`, their 3 Eleventy mirrors under `plugins/soleur/docs/pages/legal/`, `LEGAL_DOC_SHAS` (3 re-pinned hashes), `segment-b-design-partner-agreement-draft.md`, `delegation-consent-side-letter-template.md` (`template_version: 2.1.0`, `BYOK_SIDE_LETTER_VERSION = "1.0.0"` unchanged), `compliance-posture.md` (in-cell correction + sibling `Superseded` blockquote + N1 hygiene), `PA-22.md`, and `anthropic.md` apply CLO Item L3 verbatim wording. Under CLO Option B (`OD-08-FREEZE`), `git diff origin/main...HEAD` has **zero diff** on `docs/legal/terms-and-conditions.md`, `apps/web-platform/lib/legal/tc-version.ts` (`TC_VERSION = "2.6.2"`), `docs/legal/sub-processors.md`, `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/article-30-2-register.md`, `knowledge-base/legal/customer-dpa-register.md`, and `compliance-posture.md` `## Vendor DPA Status` (unless operator explicitly selects Option A).
- [ ] **AC-4 (Live-App Four-State Usage/Cap Surfaces & `$2.60` SSOT):** `apps/web-platform/lib/leader-loop-constants.ts` exports `PER_SPAWN_COST_CEILING_CENTS = 260` (re-exported by `server/inngest/leader-prompts/constants.ts`); `failure-reason-copy.ts` interpolates `$2.60` and fixes `byok_cap_exceeded`/`cancelled_by_operator`/`run_paused`/`cap_check_unavailable`; `disclosures.ts` applies CLO verbatim `RUNTIME_COST_DISCLOSURE` preserving `"disclaims warranty for runtime cost"` and keeping `RUNTIME_AI_DISCLOSURE` untouched; `api-usage-section.tsx` removes `"Actual spend"`, `"no middle layer"`, `"Nothing is left out"`, and `"match to the cent"`; `delegation-funded-pane.tsx`, `delegation-banner.tsx`, `scope-grant-row.tsx`, `chat-surface.tsx`, and `workflow-lifecycle-bar.tsx` distinguish recorded/settled spend, in-flight/reserved exposure, `UNKNOWN` (never `$0`), and late adjustments.
- [ ] **AC-5 (ADRs & Domain Model Aligned):** `ADR-040`, `ADR-042`, `ADR-045`, and `ADR-344` receive append-only dated `2026-12-25 (#14514)` addenda; `domain-model.md` `BR-BYOK-1` removes `"stops in-flight billing within one turn"` while preserving `BR-BYOK-1` ID and unbackticked migration filenames; `ADR-030`, `ADR-041`, and archived specs remain untouched.
- [ ] **AC-6 (Active `.pen` Wireframes & Re-Rendered PNGs):** All 6 `.pen` files (`design-partner-application.pen`, `homepage-hero-ai-engineering-department.pen`, `partner-mode-home.pen`, `l5-runaway-guard-surfaces.pen` incl. rolling `1-hour` fix, `mobile-phase-3-tables-and-sheets.pen`, `workflow-cost-breakdown.pen`) are updated via headless `@pen.dev/cli` (Doppler `PENCIL_CLI_KEY -> PEN_CLI_KEY`, never printed) with all affected PNGs re-exported and verified (zero layout/clipping issues; historical OpenRouter `.pen` SHA-256 unchanged).
- [ ] **AC-7 (Deterministic §5A/§5B Financial-Claim Census = 0 Unresolved Conflicts):** `apps/web-platform/test/financial-claim-census-guard.test.ts` (registered in `REPO_WIDE_SUITES`, green with `repo-wide-containment.test.ts`) and extended `plugins/soleur/test/segment-b-positioning-guard.test.ts` pass with **0 unresolved §5A conflicts** and all Guard Contract mutation matrix rows verified RED/GREEN.

### Non-Functional Requirements

- [ ] **AC-8 (Dark-Launch & Spend Guardrails):** `$0.00` incremental external spend (`knowledge-base/operations/expenses.md` untouched); zero live OpenRouter/Anthropic API calls; `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `#14417` unenrolled, `OPENCODE_PRODUCTION_ROUTE_ROWS` `UNVERIFIED`.
- [ ] **AC-9 (NFR Register Assessment):** Assessed against `knowledge-base/engineering/architecture/nfr-register.md` — NFR-011 (automated functional testability strengthened by T1/Guard 1), NFR-015 (internal ADR/domain-model documentation aligned), NFR-030 (data accuracy on usage/cap displays improved), NFR-049 (hosted OpenCode dark-launch invariants untouched). Zero new runtime latency, WAL, container, or encryption surfaces introduced.
- [ ] **AC-10 (Accessibility & Critical-CSS FOUC Gate):** `SOLEUR_DOCS_OFFLINE=1 npm run docs:build` and `node plugins/soleur/docs/scripts/screenshot-gate.mjs` pass across all gated routes at desktop (`1440x900`), phone (`390x844`), and narrow phone (`320x700`) with zero horizontal overflow and zero critical-CSS FOUC (`cq-eleventy-critical-css-screenshot-gate`).

### Quality & Sign-Off Gates

- [ ] **AC-11 (All CI & Legal Guards Green):** Pass `npx next typegen`, `npx tsc --noEmit`, `bash apps/web-platform/scripts/constraint-gates.sh`, affected Vitest suites (`financial-claim-census-guard`, `repo-wide-containment`, `api-usage-section`, `api-usage-breakdown`, `failure-reason-copy`, `today-banner`, `legal-doc-consistency`, `legal-doc-shas-guard`, `prompt-version-stability`), Bun docs/marketing suites (`segment-b-positioning-guard`, `marketing-content-drift`, `seo-aeo-drift-guard`, `blog-audience-contract`, `blog-jargon-scan.sh`), all 5 legal CI scripts (`check-tc-document-sha.sh`, `lint-legal-mirror-drift-baseline.sh --base origin/main`, `lint-legal-scope-block-placement.sh --base origin/main`, `lint-legal-registers.sh`, `check-pa-22.sh`), `plugins/soleur/test/c4-count-parity.test.sh`, `node apps/web-platform/scripts/lint-fixture-content.mjs`, and `npx --no-install markdownlint-cli2`.
- [ ] **AC-12 (Counsel Attestation, Sign-Offs & Post-Merge Verification):** Commit `knowledge-base/legal/audits/2026-12-counsel-review-14514.md` (`soleur:legal:clo` `DISCHARGED`); record written sign-off from Operator + CPO + CFO + CLO + CMO + CTO; align `#14514` GitHub milestone; merge and verify live on `soleur.ai` and `app.soleur.ai` before `#14404` PR D enablement.

## Test Scenarios

- **TS-1 (`unit`):** Given `apps/web-platform/lib/leader-loop-constants.ts` exports `PER_SPAWN_COST_CEILING_CENTS = 260`, when importing `FAILURE_REASON_COPY.cost_ceiling_exceeded` and `server/inngest/leader-prompts/constants.ts`, then both resolve `260` (`$2.60`), `cost_ceiling_exceeded.copy` contains `"$2.60"` and does NOT contain `"$2.00"`, and `constraint-gates.sh` exits 0 with zero client→server boundary violations.
- **TS-2 (`unit`):** Given `ApiUsageSection` renders populated, empty, workflow-breakdown, and error states, when inspected in RTL, then the DOM contains zero occurrences of `"no middle layer"`, `"match to the cent"`, or `"Actual spend"`, renders recorded-spend + Anthropic-Console-authority copy, preserves largest-remainder bucket sum reconciliation (`allocateDisplayUnits`) and `<$0.0001` floor rendering, and renders `ErrorState` (never `$0.00`) when `usage === null`.
- **TS-3 (`unit`):** Given `DelegationFundedPane`, `DelegationBanner`, `ScopeGrantRow`, `ChatSurface`, `WorkflowLifecycleBar`, and `RUNTIME_COST_DISCLOSURE`, when rendered in normal and `unavailable`/`null` states, then `null`/`unavailable` displays `—` or `Spend unavailable` (`unknown, not zero`), labels read `Est. Limit Left` / `est.`, stop-new-requests + in-flight/late-adjustment disclosures render accurately, and `RUNTIME_COST_DISCLOSURE` preserves `"disclaims warranty for runtime cost"`.
- **TS-4 (`unit` — Guard 1 mutation battery):** Given `apps/web-platform/test/financial-claim-census-guard.test.ts` registered in `REPO_WIDE_SUITES`, when executing all 6 Guard Contract mutation rows (body-italics offender, empty root/symlink non-vacuity, second-file offender, legal-body & TSX offender, harness rule drop, and non-canonical must-PASS inputs), then rows 1–5 fail RED, row 6 and the live repo scan pass GREEN, and `repo-wide-containment.test.ts` passes GREEN.
- **TS-5 (`integration` — Guard 2 & Eleventy build):** Given `SOLEUR_DOCS_OFFLINE=1 npm run docs:build`, when running `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts`, `seo-aeo-drift-guard.test.ts`, `marketing-content-drift.test.ts`, `blog-audience-contract.test.ts`, and `blog-jargon-scan.sh`, then all OD-08 mutation rows behave RED/GREEN as specified, HTML FAQs match `FAQPage` JSON-LD verbatim, zero OpenRouter mentions appear, and zero public prices appear.
- **TS-6 (`integration` — Legal lockstep):** Given the updated canonical legal docs, Eleventy mirrors, `LEGAL_DOC_SHAS`, `compliance-posture.md`, `PA-22.md`, `anthropic.md`, and `2026-12-counsel-review-14514.md`, when running `check-tc-document-sha.sh`, `lint-legal-mirror-drift-baseline.sh --base origin/main`, `lint-legal-scope-block-placement.sh --base origin/main`, `lint-legal-registers.sh`, `check-pa-22.sh`, `legal-doc-consistency.test.ts`, and `legal-doc-shas-guard.test.ts`, then all exit 0 with `TC_VERSION = "2.6.2"` unchanged.
- **TS-7 (`e2e` — `pyramid-justified: Eleventy critical-CSS FOUC & responsive Tile #2 visual layout require real Chromium viewport rendering`):** Given a local static server serving `_site/`, when running `node plugins/soleur/docs/scripts/screenshot-gate.mjs`, then all 24 routes pass at desktop (`1440x900`), phone (`390x844`), and narrow phone (`320x700`) with exit 0.

## Risks & Mitigations (Including Deepen-Plan §4.45 Self-Audit)

| Risk | Severity | Mitigation |
|---|---|---|
| Legal mirror drift ratchet fails if pre-existing drifting lines are edited in place | High | Verify `**Last Updated:**` parity before editing; apply identical edits on canonical and mirror in lockstep; run `lint-legal-mirror-drift-baseline.sh --base origin/main` locally. |
| `lint-legal-registers.sh` Assertion (c) fails on `2026-12-counsel-review-14514.md` if it mentions `Art. 33` / `4(12)` / `33(5)` | Medium | Omit breach-determination pattern tokens from `2026-12-counsel-review-14514.md` (matching `2026-12-counsel-review-14404.md`) and run `scripts/lint-legal-registers.sh` before commit. |
| Headless `@pen.dev/cli` auth (`PENCIL_CLI_KEY`) unavailable during `soleur:work` | Medium | Load read-only from Doppler `soleur/dev` into `PEN_CLI_KEY` (`set +x`, never echo); if unavailable, halt/escalate cleanly rather than shipping stale PNGs (CTO T5). |
| Homepage Tile #2 copy expansion wraps unevenly on mobile/desktop | Medium | Default to CMO's 16-word variant (Flag B1) and gate via `screenshot-gate.mjs` across `1440x900`, `390x844`, and `320x700`. |
| Verify-the-Negative pass (§4.45) on dark-launch claims (`zero live OpenRouter`, `TC_VERSION = "2.6.2"` untouched, zero `expenses.md` diff) | High | Confirmed at HEAD `1c00153a4a`: `FLAG_OPENCODE_OPENROUTER_BYOK=0` / `FLAG_OPENCODE_ENGINE=0` in `.env.example`, `OPENCODE_PRODUCTION_ROUTE_ROWS` `UNVERIFIED` in `server/opencode-route-config.ts`, `TC_VERSION = "2.6.2"` in `lib/legal/tc-version.ts`; `git diff origin/main...HEAD` audited at Phase 7 to prove zero drift on every frozen path. |
| Post-Edit Self-Audit pass (§4.45) on dropped symbols (`monthly_hard_cap_usd`, `$2.00`, `Cap Left`) | Low | Every reference to `monthly_hard_cap_usd` in `designer-alignment-pack.md`, `$2.00` in `failure-reason-copy.ts`/`ADR-042`/`PA-22.md`/`anthropic.md`, and `Cap Left` in `delegation-funded-pane.tsx`/`mobile-phase-3-tables-and-sheets.pen` is updated consistently across plan, spec, and `tasks.md`. |

## References

- Issue: `#14514` (OD-08), Refs `#14404`, `#13980`, `#14417`
- Merged precedent PR: `#14403` (`knowledge-base/legal/audits/2026-12-counsel-review-14404.md`, `knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/review-consolidation-2026-12-20.md` §5)
- Branch spec artifacts: `knowledge-base/project/specs/feat-one-shot-14514-od08-hard-cap-claims/{spec.md,tasks.md,decision-challenges.md}`
- Governing ADRs & policies: `ADR-040`, `ADR-041`, `ADR-042`, `ADR-045`, `ADR-208`, `ADR-344`, `knowledge-base/legal/tc-version-bump-policy.md`, `knowledge-base/engineering/architecture/domain-model.md`
