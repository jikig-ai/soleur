---
date: 2026-12-11
topic: segment-b-icp-mvp-realignment
lane: cross-domain
---

# Segment B ICP & MVP Company-Wide Realignment

## What We're Building

A staged, four-wave company-wide realignment of Soleur's Knowledge Base, public website (`soleur.ai`), commercial/legal posture, operational runbooks, roadmap, and upcoming V1 UX to match the refined **Segment B ICP & MVP** defined in the Notion Soleur Workspace and the external UX designer's `Soleur UX/UI Redesign` workspace.

Soleur's primary beachhead shifts from **"Company-as-a-Service (CaaS) — 60+ agents across 8 departments for technical solo founders"** to **"Your AI Engineering Department led by a persistent AI CTO — taking over ongoing engineering of an existing B2B SaaS MVP for non-technical founders and small teams (<=5 people, pre-revenue or <=$10K MRR)."** The 8-department Company-as-a-Service thesis remains the explicit **Phase 2+ long-term vision**, and **Segment A (Idea -> MVP)** remains the follow-up segment.

## Why This Approach

We evaluated three rollout approaches:

- **Approach A (Selected — Staged 4-Wave Realignment):** Wave 1 fixes canonical KB truth, Notion/designer alignment, and pauses CaaS/CLI auto-publishing; Wave 2 rewrites P0 `soleur.ai` pages (removing `$49/mo` immediately) and builds the Segment B sales kit; Wave 3 clears Paid Partner #2+ trust, legal, billing, and runtime P0s (Anthropic ZDR, Better Stack DPA, French-counsel MSA/DPA, MFA AAL2, real-time credit/cap ledger + kill switch, pre-LLM redaction, Takeover/Offboarding runbook, Figma MCP gate); Wave 4 delivers the 6-destination founder UI directly from the external UX designer's Figma V1 design system.
- **Approach B (Rejected — KB + Website Only):** Leaves hard P0 legal, security, and billing blockers (`single-user incident` threshold, unsigned ZDR, missing MFA/hard caps, French *obligation de moyens* exposure) untracked until live paid pilots force reactive firefighting.
- **Approach C (Rejected — Big-Bang Unified Pivot with Interim V0.5 UI):** Contradicts the operator's decision to hold `app.soleur.ai` UI work for the Figma V1 design system and introduces throwaway frontend code while delaying external angel/VC readiness audits.

Approach A stops downstream agents from inheriting stale CaaS/`$49`/BYOK premises immediately (`knowledge-base/project/learnings/2026-02-22-agent-context-blindness-vision-misalignment.md`), removes public `$49/mo` price-anchor damage in days, gates paid scaling on real security/legal readiness, and avoids throwaway UI work before Figma V1.

## Key Decisions

- **Full beachhead realignment now:** Make Segment B (*AI Engineering Department / persistent AI CTO for existing B2B SaaS MVPs*) the canonical primary positioning across KB, `soleur.ai`, pricing, roadmap, sales, and V1 UX. Frame 8-department CaaS explicitly as **Phase 2+ long-term vision** and Segment A as follow-up.
- **Follow the external UX designer's direction strictly:** Align Notion `MVP — Segment B` and `Production Readiness Checklist` to **feature flags + fix-forward** (dropping founder-facing staging, preview links, and UI rollback buttons). Hold `app.soleur.ai` UI redesign until the Figma V1 wireframes are ready. Target IA: 6 founder destinations (`Home`, `CTO`, `Roadmap`, `To approve` with 4 approvals only, `Product`, `Settings`), stripping `CRM`, `Inbox`, `Domain Leaders`, `Scope Grants`, `Routines`, `Foundations`, `API key`, `agent engine`, and client-visible debug stream. **Recorded safety guardrail:** keep CI/backend immutable re-deploy and migration checks invisible to founder UX so broken builds or destructive DB migrations still honor the `single-user incident` threshold.
- **Pilot-gated pricing + paid-credited audit + business-hours SLA:** Remove `$49/$149/$499` BYOK tiers from `/pricing` immediately. Replace `/pricing` with the 3-part commercial framing (Platform subscription with bundled execution credits + capped metered execution + direct founder-billed 3P infra) and a **"Request Readiness Assessment"** CTA (no hardcoded public prices until pilots validate margins). Charge a Readiness Assessment fee **credited 100% to Month 1**. Require **direct founder billing** for third-party infrastructure (avoiding EU VAT mismatch on Jikigai SARL). Scope `<15 min` incident escalation to **business hours (Mon-Fri CET)** for partners 1-5.
- **Brand visual evolution + Figma MCP + BSL/CLI demotion:** Share `knowledge-base/marketing/brand-guide.md` with the external UX designer and evolve Solar Forge toward her cleaner, mobile-first, WCAG 2.2 AA direction (keeping dark + gold base, adopting rounded cards and light/dark parity, fixing low-contrast secondary text). Recognize **Figma MCP** alongside Pencil `.pen` as a valid design-system/wireframe source (updating `wg-ui-feature-requires-pen-wireframe` in Wave 3). Demote self-hosted / BSL 1.1 CLI plugin links to footer/GitHub only (correcting stale "Apache-2.0" claims — repo `LICENSE` has been BSL 1.1 since v3.1.0+). Pause automated CaaS/CLI blog and social publishing (`campaign-calendar.md`) until Segment B core pages ship.
- **Pragmatic pilot flexibility + Paid Partner #2+ P0 gate:** Keep **Skouer** and **Network Sealant** as learning pilots, explicitly tagged as **non-ICP exceptions** in metrics so they do not distort Segment B conversion or retention data. Reject an advisor's `$10K-$100K/mo` marquee detour for Q4 2026-Q1 2027. Gate **Paid Partner #2+** on: Anthropic Commercial + ZDR signed, Better Stack DPA executed (`Ref #7529`), French-counsel MSA/ToS v3 + Customer DPA live, MFA (AAL2) enforced, and real-time hard credit-cap ledger + kill switch active. Source 10-17 external angel/VC/incubator audits to close 3-5 true Segment B paid pilots.
- **CTO technical rulings (Ruled by CTO agent, 2026-12-11):**
  - Deploy/rollback plane for partners 1-5: **tenant-owned GitHub Actions + Environments** (`ADR-030` Approach A) so Soleur holds zero customer cloud credentials across 7 providers.
  - Knowledge store: keep **Soleur KB** (`lib/kb-semantic/`, `ADR-337`); skip Cabinet.
  - Tamper-evident audit log: batched/async hash-chained WORM writes or external append-only sink — never synchronous per-tool Postgres INSERTs (63% WAL incident in `Ref #5736`).
  - Spend governance: internal real-time credit/cap ledger synced to Stripe (Stripe metered billing is asynchronous and cannot enforce real-time hard stops).
  - Isolation: defer gVisor (`Ref #9842`) until `ADR-325`'s 5+ concurrent-tenant trigger.
- **Visual design boundary (Phase 3.55):** This umbrella realignment brainstorm produces no new UI surfaces directly; `app.soleur.ai` UI work is explicitly held for the Figma V1 design system (Wave 4), and any Wave 2 marketing-site layout changes require `soleur:product:design:ux-design-lead` and `soleur:marketing:conversion-optimizer` review in their respective plans.
- **Designer open-question alignment pack (Wave 1 deliverable):** Answer Q11 (Next.js 16 + Tailwind + `apps/web-platform/components/ui/` + `brand-guide.md`), Q10 (PWA-first for V0.5/V1 + Slack/email 1-tap approval links, defer Hybrid/Native until post-pilot), Q4 (draft business-hours Service Boundaries), Q7 (GitHub read-only mandatory; analytics/monitoring optional during onboarding), Q9 (define backend task-cost/time estimate + real-time credit ledger contract), and Q16 (replace health-data Rundevoo scenario with a non-regulated B2B SaaS mockup scenario).
- **Productize Candidate:** `soleur:kb-drift-audit` — periodic check comparing Notion Product/Strategy truth against canonical repo KB and website drift guards (tracked as a future candidate, not scoped into Waves 1-4).

## Reconciliation 2026-12-11 (parallel brainstorm merged)

A second brainstorm on the same realignment ran in parallel (companion record: `2026-12-11-icp-mvp-realignment-brainstorm.md`, draft PR #13978, closed in favor of this one). The operator chose to merge it here. Where the two disagree, the operator's answers recorded in the companion session **supersede** the Key Decisions above:

| Topic | Superseded text above | Decision now |
|---|---|---|
| `/pricing` CTA | 3-part model framing + paid "Request Readiness Assessment" credited to Month 1 | No public prices. `/pricing` becomes a **design-partner application** page that screens the eligibility filter (as amended at wireframe review below). The 3-part model may be described in words. Commercial terms (including any assessment fee) are **decided per partner**; docs record principles only: founder-set hard cap, no automatic overage, third parties billed to the founder or passed through transparently. |
| App UI before Figma V1 | `app.soleur.ai` UI held until the designer's V1 (Wave 4) | **Partner mode now** (new Wave 2b): apply the UX audit's "Remove" decisions behind a flag for design-partner workspaces (CTO-only chat; no domain leaders, CRM, Inbox, Routines, Scope Grants, agent-engine/API-key settings, debug stream, floating chat button; fix the install banner), plus a minimal readiness checklist and the 4 approval cards. Code is hidden, not deleted. White-glove humans fill gaps; the Figma V1 replaces it in Wave 4. |
| Design tooling | Amend `wg-ui-feature-requires-pen-wireframe` to accept Figma MCP | **Figma + .pen mirror; rule unchanged.** The designer's Figma is the source for her V1; agents keep producing `.pen` wireframes for agent-built surfaces. Drift risk accepted. |
| Approvals from Slack/email | "Slack/email 1-tap approval links" | **Ruled by CTO agent, 2026-12-11:** approvals happen only inside an authenticated web-app session (the approval service is user-session-bound); Slack/email/push **notify and deep-link** to the approval card. Native/hybrid push quick-actions inside an authenticated app session are compatible and revisited with the mobile decision. |
| GitHub App | not addressed | **Ruled by CTO agent, 2026-12-11:** a new, separate, least-privilege customer-facing GitHub App (contents/pull_requests/issues/checks write, actions write for dispatch only, administration read; no administration/secrets/workflows/pages/organization_projects write). The live App (`gh api /apps/soleur-ai`, verified 2026-12-11) holds `administration`, `secrets`, `pages` and `organization_projects` **write**, which can rewrite the Environment protections ADR-030 Approach A relies on, and it is also used for Soleur's own ops. |
| Legal gate timing | Gates on Paid Partner #2+ | **Gate A before any design partner touches production, paid or not:** signed design-partner agreement (service boundaries, regulated-data warranty, IP, exit), executed Art. 28 DPA recorded in `tenant-dpa-register.md`, access and authorization schedule, #3723 disclosures/registers, outside-counsel review. Gate B (paid pilot) adds the rest of Wave 3 legal. |
| Marquee customers | Rejected for Q4 2026–Q1 2027 | **Parked as a strategic risk**, re-evaluated after the Jan–Feb funding decision or once 3 design partners pass the acceptance test. |
| Engineering capacity | not addressed | **Soft freeze:** no new off-ICP work starts (multi-harness adapters, team workspaces, CaaS-vision skills, multi-host cutover beyond its current rung); in-flight work finishes. |
| Planning system | not addressed | **Linear plans, GitHub executes:** Linear holds team-facing epics/cycles; GitHub issues stay the execution unit for agents and PR automation, linked from Linear; `roadmap.md` summarizes Linear milestones. |
| Off-ICP surfaces | strip from UI | Hidden behind flags, code kept (consistent with partner mode). |
| Program name (wireframe review) | "design partner" on public surfaces | Public CTA and application page say **"Apply as a Beta Tester"**. "Design partner" stays the internal term for the first 3–5 hand-picked accounts. |
| Eligibility filter (wireframe review) | B2B SaaS required; in-house developer = disqualifier (Notion ICP) | The application asks for a **SaaS** product without a B2B requirement. **Having a developer on the team is no longer a disqualifier**: some founders want an outside view to validate the work. Regulated data, unsupported stack and non-founder-owned code remain screening criteria. The Notion ICP page needs the matching edit. |
| Homepage hero copy (wireframe review) | — | No "for non-technical B2B SaaS founders" label and no sample approval card in the hero. Control line reads "You approve every feature before it ships". Sub-line: "The technical co-founder you never had to hire: an AI CTO that ships, secures and runs your SaaS." "Agentic software factory" is used for search in the How it works heading ("We operate the agentic software factory for you"), not in the hero, because the ICP does not search for that term. |

Additional CTO rulings from the companion session (2026-12-11), compatible with the rulings above: Soleur-billed execution on per-tenant Soleur-owned keys with a monthly founder hard cap checked before every call (BYOK becomes an exception path); deploys only via merge to the default branch or an existing `workflow_dispatch` (Soleur never calls cloud APIs); TypeScript/JavaScript and Python web monoliths for partners 1–5; architecture memory = the KB in the customer repo, operational ledger in Soleur's DB; shared host with per-workspace sandboxes for partners 1–5 conditional on a cross-tenant read canary and customer prod credentials never entering the sandbox.

Visual design (approved by the operator 2026-12-11 after two revision rounds): `.pen` wireframes and screenshots under `knowledge-base/product/design/icp-realignment/` for the homepage hero with a "How it works" section, the Beta Tester application page (form, "not a fit yet", "received", screening notes), the partner-mode Home, and the approval card. Open questions for the designer (Figma V1):

1. Should the wireframe status colors (green, amber, red, blue) become brand tokens? Amber "medium risk" is easy to confuse with the brand gold.
2. Should the mobile application form become a 3-step wizard (currently ~3,100px tall)?
3. What does the beta review banner show once the Soleur team has decided, and does it name the reviewer?
4. Is the "Before you go live" checklist too dense at 390px; group go-live blockers instead of sorting them first?
5. Does "Ask" on an approval card open a CTO thread tied to the card, or an inline question box?
6. Is the self-hosted plugin the right fallback link on the "not a fit yet" screen for founders with regulated data?

Earlier note: first-pass `.pen` wireframes for the homepage hero, the design-partner application page, the partner-mode Home with readiness checklist, and the approval card were produced in the companion session and moved to this branch under `knowledge-base/product/design/`. Productize candidate added: `soleur:design-partner-intake` (recurring intake of partner applications against the eligibility filter, producing the read-only assessment and white-glove review packet).

## User-Brand Impact

- **Artifact:** Soleur Segment B beachhead realignment across canonical Knowledge Base, public `soleur.ai` site, commercial/legal agreements, operational runbooks, and paid-pilot runtime gates.
- **Vector:** Unverified production-engineering takeover promises, unsigned Anthropic ZDR / Better Stack DPA, missing MFA or real-time spend caps, or stale `$49`/CaaS copy causing a customer production/data incident, French-law *obligation de résultat* liability exposure, or immediate commercial trust collapse.
- **Threshold:** `single-user incident`.

## Open Questions

- **French counsel review (Wave 3):** Under French law (Code civil Art. 1170 *Chronopost/Faurecia*), exact wording to anchor "AI CTO takeover" and business-hours incident SLAs as an *obligation de moyens* so liability caps survive with non-technical founders.
- **Cross-border tax & credit policy (Wave 3 counsel/accountant):** Confirm Art. 28(2)/(4) + Chapter V validity for Jikigai-managed US LLM inference (ZDR + DPF/SCCs M2+M3), EU B2B VAT reverse-charge, US sales-tax nexus, and monthly credit-expiry / failed-retry billing terms.
- **Readiness Assessment fee amount (Wave 2):** Exact dollar/euro amount for the paid-credited Readiness Assessment (CRO suggested `$500-$1,500`, 100% credited to Month 1).
- **Daily partner triage owner (Wave 3):** Assign named daily triage ownership across the 4-person core team for business-hours escalation during pilots 1-5.
- **Pilot 1-5 interim UX path (Wave 1/3):** Because `app.soleur.ai` UI changes wait for the Summer 2027 Figma V1 while Notion targets 3-5 paid pilots in Nov 2026-Mar 2027, confirm the exact white-glove operating surface (Slack/email/Linear + repo PRs) for partners 1-5 prior to V1 launch.
- **Designer Q16 (mockup scenario):** Confirm internally which non-regulated B2B SaaS scenario replaces Rundevoo (health data is disqualified under Segment B).

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Marketing

**Summary:** Current docs and `soleur.ai` carry massive CaaS/solo/`$49`/plugin drift (`Company-as-a-Service` in 148 files, `billion-dollar` in 99, `8 departments` in 71, `self-hosted` in 47, `$49` in 30, `other 70%` in 18). Keep Solar Forge dark/gold DNA and `"You decide. System executes."`, immediately remove `$49/mo` and rewrite P0 pages (`index.njk`, `pricing.njk`, `about.njk`, `ai-cto.njk`, `llms.txt.njk`), feature the 4-person core team + advisors, bridge 8-dept CaaS as Phase 2+ vision, demote BSL/CLI to footer/GitHub, and pause scheduled CaaS/CLI posts. Any Wave 2 layout changes require `soleur:product:design:ux-design-lead` and `soleur:marketing:conversion-optimizer` review.

### Engineering

**Summary:** All six capabilities marked "Implemented" in Notion's Capabilities DB are Soleur-internal or CLI-only, not multi-tenant customer-repo ready (`ci-tools.ts`, `cron-main-health-monitor.ts`, `soleur-go-runner.ts`). `cc-cost-caps.ts` skips hard cap enforcement on managed runs, MFA/AAL2 is absent, pre-LLM secret redaction does not exist, and per-tool DB audit writes previously caused 63% WAL load (`Ref #5736`). CTO ruled: GitHub Actions + Environments as sole deploy plane (`ADR-030` Approach A), keep Soleur KB (`lib/kb-semantic/`) over Cabinet, build internal real-time credit-cap ledger + kill switch + MFA + off-hot-path WORM audit log, and defer gVisor until 5+ concurrent tenants.

### Operations

**Summary:** Current tooling (`expenses.md`) reflects a solo-founder alpha: 1 Better Stack Responder seat, 10/10 uptime monitors (0 headroom), Doppler Free (no audit logs), 1-seat GitHub Team, unmanaged `jikigai.com` DNS (`Ref #7995`), and Anthropic API on 30-day retention (not ZDR). Replace `alpha-tester-onboarding.md` with a Segment B Takeover & Offboarding Runbook, upgrade team seats/audit logs for logged 4-person JIT access, and scope `<15 min` escalation to business hours for partners 1-5.

### Product

**Summary:** `app.soleur.ai` is currently an 8-department CaaS dev hub with 31 routes that conflict with the external UX designer's 6-destination single-AI-CTO design (`Home`, `CTO`, `Roadmap`, `To approve`, `Product`, `Settings`). `launch-check` (`Ref #11910`) is CLI markdown only, and `approval-request-card.tsx` lacks plan/cost/budget-cap gates. Rewrite `roadmap.md`, `business-validation.md`, `pricing-strategy.md`, and `competitive-intelligence.md`; archive synthetic CaaS research/personas; hold `app.soleur.ai` UI for the Figma V1 design system and align Notion to the feature-flags/fix-forward decision.

### Legal

**Summary:** `docs/legal/terms-and-conditions.md` assumes BYOK, "AS IS", and no SLA; Anthropic ZDR is unsigned (30-day retention); Better Stack DPA is unexecuted (`Ref #7529`); 0 customer DPAs are signed; repo `LICENSE` is already BSL 1.1 (not Apache-2.0). Hard P0 blockers before Paid Partner #2+: sign Anthropic Commercial + ZDR and Better Stack DPA, publish Customer DPA + LLM sub-processor list (`Ref #4350`), and retain French counsel for Segment B MSA/ToS v3 (*obligation de moyens* under Code civil Art. 1170, regulated-data warranty + indemnity, non-certification disclaimer). All new billing, MFA, audit-log, and readiness-results migrations/APIs must pass `soleur:gdpr-gate` (`hr-gdpr-gate-on-regulated-data-surfaces`).

### Sales

**Summary:** `knowledge-base/sales/` contains only CaaS/IDE battlecards and zero Segment B playbooks. Current pipeline mixes Segment A (`Network Sealant`) and non-standard CLI alpha (`Skouer` on Clever Cloud + PostgREST); at >=30% conversion, 3-5 paid wins require 10-17 external angel/VC/incubator audits. Tag Skouer and Network Sealant as non-ICP learning exceptions, reject the advisor's marquee detour for Q4-Q1, charge a paid-credited Readiness Assessment, rewrite `Cursor` battlecard, demote CaaS battlecards to Phase 2+, and author net-new battlecards (Agencies/Freelancers, Fractional CTOs, Lovable/Bolt/Cursor DIY, Devin/Cofounder).

### Finance

**Summary:** Repo baseline (`expenses.md@2026-12-09`) is `$381.36/mo` product COGS and `>=$1,321.21/mo` all-in burn under BYOK (`$49/$149/$499` in `stripe-price-tier-map.ts`). Notion's active-month model (`$599` rev / `$260` direct cost + Stripe fees = `44.9-46.4%` cost-to-serve) already exceeds its `<40%` target before retry waste (51% in `Ref #8611`) or shadow-costing founder intervention. Underwrite at 100% credit redemption, separate billable vs. internal retry spend, enforce direct founder billing for 3P infra (avoiding EU VAT distortion on Jikigai SARL), build an internal real-time credit/cap ledger, and instrument 5 pilot unit-economics metrics ahead of the Jan-Feb 2027 funding decision.

### Support

**Summary:** `knowledge-base/support/` has zero escalation runbooks, SLA documents, or support-boundary templates. Launching Segment B requires written Support Boundaries (explicit exclusions for unsupported stacks, 3P outages, external changes, waived blockers), a documented AI CTO -> human Soleur engineer escalation path within Mon-Fri CET business hours, and verifiable customer offboarding (credential revocation + data deletion within contractual SLA).

## Capability Gaps

- **Multi-tenant deploy, monitoring, and incident escalation (Engineering):** Verified via `apps/web-platform/server/ci-tools.ts`, `trigger-workflow.ts`, `cron-main-health-monitor.ts`, and `ADR-030`/`ADR-298` — existing monitoring and deploy hooks pin `getSoleurRepoOwner()` (`jikig-ai`/`soleur-ai`) or dispatch GitHub Actions only. Needed for Segment B customer repos (scoped to GitHub Actions + Environments per CTO ruling).
- **Real-time managed credit ledger, hard spend caps & persistent kill switch (Engineering / Finance):** Verified via `apps/web-platform/server/cc-cost-caps.ts` (`readCcManagedWarnCap` is warn-only on managed sessions), `server/byok-cap-rpc.ts` (solo BYOK-only), `lib/stripe-price-tier-map.ts` (flat `$49/$149/$499` tiers), and `server/agent-session-registry.ts` (in-memory abort only). Needed before Paid Partner #2+ to prevent runaway agent spend.
- **Mandatory founder MFA (AAL2) (Engineering / Security):** Verified via grep of `apps/web-platform/` — zero AAL2/MFA enforcement exists outside default `supabase/config.toml` stanzas. P0 Platform NFR before Paid Partner #2+.
- **Pre-LLM secret/PII redaction & repo prompt-injection containment (Engineering / Legal):** Verified via `apps/web-platform/server/pii-redact.ts` (log/Sentry email scrubbing only) and `untrusted-content.ts` (`ADR-287`, annotate-only, excludes repo code/deps). P0 Platform NFR.
- **Off-hot-path tamper-evident agent audit log (Engineering / Legal):** Verified via `apps/web-platform/server/github/audit-writer.ts` (GitHub-only, non-blocking) and `tool-attempt-telemetry.ts` (`Ref #5736` WAL incident). Needed for P0 Platform NFR without Postgres WAL saturation.
- **Anthropic Commercial ZDR & Better Stack DPA execution (Legal / Operations):** Verified via `knowledge-base/legal/data-processing-agreements/anthropic.md` (ZDR unsigned; 30-day retention) and `knowledge-base/legal/data-processing-agreement-template.md` Schedule 2 (`Ref #7529`, Better Stack DPA not executed). Hard P0 legal blocker before Paid Partner #2+.
- **Multi-seat ops/JIT audit tooling (Operations):** Verified via `knowledge-base/operations/expenses.md` — 1 Better Stack Responder seat, 10/10 monitors, Doppler Free (no audit logs), 1-seat GitHub Team. Needed for 4-person logged JIT access and business-hours paging.
- **Segment B qualification & competitive battlecards (Sales):** Verified via `git ls-files knowledge-base/sales/` — only CaaS/IDE battlecards exist; zero Agency/Fractional-CTO/Lovable-DIY/Devin-Cofounder battlecards or Segment B qualification playbooks exist.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Next Steps

-> Use `soleur:plan` to decompose **Approach A (Waves 1-4)** into concrete, executable plans starting with **Wave 1 (Canonical KB + Notion/Designer Alignment)** and **Wave 2 (Public `soleur.ai` Rewrite + Segment B Sales Kit)**, with Wave 3 trust/legal/runtime P0s gated ahead of Paid Partner #2+ and Wave 4 synchronized to the Figma V1 delivery.
