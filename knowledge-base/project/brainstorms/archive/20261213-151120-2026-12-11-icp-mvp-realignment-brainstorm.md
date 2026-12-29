---
date: 2026-12-11
topic: icp-mvp-realignment
lane: cross-domain
brand_survival_threshold: single-user incident
sources:
  - Notion (Soleur workspace): ICP (Ideal Customer Profile), MVP — Segment B, MVP — Segment A (Follow-up), Pricing, Strategy, Marketing, ICP/MVP Interviews, Milan 2026 offsite
  - Notion (designer workspace, read signed-in via browser): Soleur UX/UI Redesign + 10 sub-pages + "Decision: Native app vs installable web app (PWA)"
---

# ICP / MVP realignment brainstorm (companion record)

> Companion to `archive/20261213-123015-2026-12-11-segment-b-icp-mvp-realignment-brainstorm.md` (#13980). Both sessions ran in parallel on 2026-12-11; the operator merged them into #13980. This file keeps the companion session's full record (operator answers, domain-leader findings, CTO rulings, UX-doc reading). Where it conflicts with the #13980 Key Decisions, see that file's "Reconciliation 2026-12-11" section, which is canonical.

## What We're Building

A realignment program that re-bases Soleur's strategy, knowledge base, public surfaces, app, legal posture and engineering priorities on the ICP and MVP the founders defined after beta-tester and advisor interviews (Notion, 2026-11-07..17).

**New beachhead (Segment B, "MVP to Production"):** non-technical solo founders or teams of up to 5 with an existing B2B SaaS, pre-revenue to $10K MRR, angel/seed, EU or US. Excluded: unsupported stack, regulated data (gov, health, fintech, crypto), teams with an in-house developer. Triggers: freelancer or technical cofounder left; first B2B security questionnaire; app broke with real users; launch date set.

**New offer:** "Your AI Engineering Department". A persistent AI CTO takes over ongoing engineering of the founder's existing product: read-only assessment, knowledge base and production-readiness checklist, founder-approved changes, validation, release through the customer's own pipeline, scoped monitoring and human escalation. The founder keeps ownership of code, cloud and accounts and approves consequential actions. Everything sits inside written service boundaries.

**Company-as-a-Service (8 departments, the billion-dollar solo founder) stays the long-term vision, not the headline.** Segment A (idea to MVP) is a later market; the UX redesign drops it from the first versions.

## Why This Approach

The knowledge base and public surfaces still describe the previous strategy, which is close to the inverse of the new one:

| Area | Today (KB / site / app) | New (Notion) |
|---|---|---|
| Beachhead | Technical builders who code; $10K–50K MRR | Non-technical founders/teams ≤5, existing B2B SaaS, ≤$10K MRR |
| Offer | Company-as-a-Service, 8 departments, "Stop hiring. Start delegating." | AI CTO + engineering team taking over an existing product, within service boundaries |
| Proof | 60+ agents, merged-PR velocity | Readiness checklist, approvals, spend caps, plain-language reporting; founders care about SLAs and cost, not DORA |
| Pricing | 4 tiers $49/$149/$499/custom live on /pricing; bring-your-own Anthropic key | AI CTO subscription with bundled credits + capped metered execution + founder-billed third parties; Soleur provides the AI key, hidden |
| App | 8 domain leaders, CRM, Inbox, Routines, Scope Grants, API-key settings, debug stream | CTO only; Home, CTO chat, To approve, Roadmap, Product, Settings; 4 approval types |
| Channels | HN, GitHub, Discord, SEO | Angels, VC portfolios, incubators, events, network; white-glove design partners |
| Legal | Terms for a tool whose user carries the risk | Service that accepts engineering responsibility inside customer production |

A sequenced program (umbrella epic with parallel tracks) was chosen over a single big-bang rewrite so the December engineering goal ("one reliable end-to-end workflow") is not blocked on doc and legal work, and so each surface gets its own review.

## Key Decisions

| # | Decision | Source |
|---|---|---|
| D1 | **Beachhead + vision.** Public positioning = AI CTO / AI Engineering Department for Segment B. CaaS stays as the long-term vision section, not the headline. | Operator |
| D2 | **Marquee-customer track parked** (an advisor's suggestion to target $10K–100K/month token spenders). Logged as a strategic risk; re-evaluate after the Jan–Feb funding decision or after 3 design partners pass the acceptance test. Such customers usually employ engineers, which hits the ICP's own disqualifier. | Operator; CFO, CPO |
| D3 | **No public prices.** /pricing becomes a design-partner application page that screens the eligibility filter. Prices discussed 1:1. The existing waitlist is told directly. Stripe 4-tier code stays but leaves the public surface. | Operator; CMO, CFO |
| D4 | **Off-ICP surfaces hidden behind flags, code kept.** Domain leaders, CRM, Inbox, Routines, Scope Grants, agent-engine and API-key settings, debug stream, Segment A "start fresh" path. The open-source plugin stays public (source-available) but leaves the homepage hero for a developer docs path; "built with Soleur" becomes investor proof. | Operator; UX audit |
| D5 | **Design-partner commercial terms decided per partner.** Docs record only principles: founder-set hard cap, no automatic overage, third parties billed to the founder or passed through transparently. The CFO's paid-discounted proposal is recorded as one option. | Operator |
| D6 | **Soft freeze.** No new off-ICP work starts; in-flight work finishes. Off-ICP = multi-harness adapters, team workspaces, CaaS-vision skills (CRM, email triage, invoice, marketing, community), the multi-host cutover beyond its current rung. Workflow-gate work favors fixes for real session errors. | Operator (CTO proposed strict) |
| D7 | **Design source of truth: Figma + .pen mirror.** The designer works in Figma (design system with variables, Figma MCP). Agents keep producing .pen wireframes for agent-built features. Drift risk accepted. `wg-ui-feature-requires-pen-wireframe` unchanged. | Operator |
| D8 | **Planning: Linear plans, GitHub executes.** Linear holds team-facing epics and cycles; GitHub issues remain the engineering execution unit for agents and PR automation, linked from Linear. roadmap.md summarizes the Linear milestones. | Operator |
| D9 | **UX decision log wins over the MVP page.** No preview environments: features ship behind feature flags, on for the founder first, then everyone. No rollback promise (fix forward). Soleur keeps an internal, rehearsed revert path as a safety net, not a feature. Feature-flag setup becomes a launch-readiness item. The Notion MVP page needs a matching edit. | Operator; UX doc |
| D10 | **Bridge UX for design partners = cleaned-up current app** in a partner mode: apply the audit's "Remove" decisions behind flags, CTO-only chat, minimal readiness checklist and approval cards; white-glove humans fill gaps until the designer's V1 (investor version targeted summer 2027). | Operator |
| D11 | **Execution: umbrella epic + 5 parallel tracks.** (1) strategy-docs cascade; (2) public surfaces; (3) app partner mode; (4) legal Gate A pack; (5) engineering M1. | Operator |
| D12 | **CTO technical rulings (binding, `Ruled by CTO agent, 2026-12-11`).** F1: Soleur-billed execution on per-tenant Soleur-owned keys with a founder monthly hard cap checked before every call (extends ADR-041 to a monthly window); BYOK becomes an exception path. F2: a new, separate, least-privilege customer-facing GitHub App (contents/pull_requests/issues/checks write, actions write dispatch-only, administration read; no administration/secrets/workflows/pages write). Cloud credentials stay in the customer's GitHub Environments with required reviewers (ADR-030 Approach A). F3: deploys only via merge to the default branch or an existing `workflow_dispatch` in the customer repo; Soleur never calls cloud APIs; TypeScript/JavaScript and Python web monoliths for partners 1–5. F4: the web app is the system of record and the only approval surface; email and chat channels notify and deep-link. F5: architecture memory = the KB inside the customer repo; Soleur's DB holds the operational ledger (approvals, cost, audit). F6: shared host with per-workspace sandboxes for partners 1–5, conditional on a cross-tenant read canary and on customer production credentials never entering the sandbox. | CTO |
| D13 | **Brand guide is rewritten jointly with the designer** (brand-architect workshop). The designer's doc believes no brand guide exists; the existing one is on the old positioning. Dark + gold theme kept. | CMO; UX doc |
| D14 | **Legal Gate A before any design partner touches production:** design-partner agreement, executed Art. 28 DPA (with an end-user data category and Soleur-managed model providers as sub-processors), access and authorization schedule, #3723 disclosures and register entries, outside-counsel review. Gate B before the paid pilot adds MSA/order form, support policy, public sub-processor page, security pack, CCPA terms, liability-cap opinion and insurance. | CLO |
| Visual design | First-pass .pen wireframes for homepage hero, design-partner application page, partner-mode Home with readiness checklist, approval card. Paths are listed in the spec (FR links). | ux-design-lead |
| Productize Candidate | `soleur:design-partner-intake`: recurring intake of partner applications against the eligibility filter, producing the read-only assessment and the white-glove review packet. | Phase 2.5 |

## Open Questions

- **Service boundaries document** (UX Q4): supported stacks, monitoring scope, support hours, response targets, exclusions. Founder owns it; it gates legal Gate A and every "takes over engineering" claim.
- **Mobile format** (UX Q10): installable web app vs hybrid vs native. The UX doc's suggested path is to start with the installable web app (already partly built) and revisit after partners. Team decision.
- **Feature-flag mechanism in customer apps** (D9): which provider is installed in the customer's product (the MVP sync workflow names Flagsmith; the benchmark cites PostHog). Technical; route to the CTO at plan time.
- **Onboarding connections** (UX Q7): the UX flow asks GitHub read-only first, others on demand; the CTO's F2 App defines the write scope granted at approval 1.
- **Cost data from the back end** (UX Q9): today per-conversation cost and 1-hour/daily caps only; per-task estimate, monthly cap and per-tenant instrumentation are M1 engineering work.
- **Approvals from notifications or Slack** (UX benchmark): conflicts with CTO F4 for web channels; native/hybrid push quick-actions inside an authenticated app session are compatible. Revisit with the mobile decision.
- **Demo scenario** (UX Q16): the current test product carries health data (excluded data class); a non-regulated demo scenario is needed for mockups and user tests.
- **Segment A timing**: dropped from first versions; no date.
- **Marquee-customer track** (D2): parked.
- **Notion MVP page edit** to match D9 (out of scope for this repo).
- (out of scope) Self-hosted open models for cost (advisor suggestion) stays a Phase 2 research track.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Product

**Summary:** Strong at the front of the journey (repo connect, KB sync, sandboxed changes, approvals); cost estimates, deploy-verify, customer-production monitoring and a persistent CTO identity are missing. Phase 4's exit criteria (2+ domains used, $49 WTP) are now backwards; re-cut into M1 (one e2e workflow by 2026-12-31, stopping at hand-off to customer CI), M2 (3–5 partners, January), M3 (paid pilot, Feb–Mar). Promote #4672, #10359, #5905 to P0; park Phase 5 desktop and CP3–CP5. business-validation.md must be inverted.

### Marketing

**Summary:** Vision and brand guide are the cascade root (66 files depend on the brand guide). P0 public surfaces: homepage hero, site.json, /pricing, README, llms.txt; /ai-cto becomes the pillar with boundaries added. Outreach templates pitch "the non-engineering 70%", the inverse of the offer. Pause the automated social queue before it publishes old positioning. Ban "replace your CTO", "fully autonomous", "24/7", "automatic rollback" and compliance claims; pair every claim with its control. The SEO drift-guard test pins "Company-as-a-Service" 6 times and must change in the same PR.

### Engineering

**Summary:** See D12 rulings. The live GitHub App holds administration/secrets/pages write (verified 2026-12-11 via `gh api /apps/soleur-ai`), which can rewrite the Environment protections ADR-030 relies on. Minimum before partner #1: least-privilege App, approval-queue flag on for partner tenants, founder-gated merges with Environment reviewers verified, rehearsed revert path, monthly hard cap, exportable append-only audit table, cross-tenant canary, tested offboarding.

### Legal

**Summary:** ToS §7.1/§7.3/§10/§11.2 and the DPA template describe a tool whose user carries the risk; the liability cap may not survive French-law review once engineering operation is the essential obligation (outside counsel). New instruments and Gates A/B per D14. Jikigai is a processor when it reads customer production data; prohibit cross-customer learning on customer data. compliance-posture.md rows for #7331 and #4330 are stale (both closed).

### Finance

**Summary:** cost-model.md's BYOK trigger has fired: per-user marginal cost, break-even and margins are void; customer inference, sandbox compute and human on-call move to COGS. Price a credit at ≥2.5× raw token + sandbox cost to keep cost-to-serve under 40%. Before the paid pilot: per-task cost with attempt number, sandbox seconds per tenant, human minutes per tenant, estimate vs actual, monthly stop-at-cap reconciled to Stripe usage, per-tenant cost reconciled to the provider invoice. Ledger vs cost-model burn differs by ~$100/month; reconcile.

## Capability Gaps

| Gap | Domain | Evidence |
|---|---|---|
| Preview / feature-flag rollout in customer apps | Engineering | repo-research: no preview module; `rg preview_url\|deployment_status apps/web-platform` returns nothing (CPO) |
| Deploy into customer CI with verification | Engineering | `trigger-workflow.ts` dispatch only; `soleur:postmerge` wired to Soleur's own Doppler/Better Stack (`postmerge/SKILL.md`) |
| Customer production monitoring and incident escalation | Engineering/Ops | health crons watch Soleur itself (`cron-main-health-monitor.ts`); `soleur:incident` is a PIR scaffold |
| Founder monthly hard cap + metered billing | Engineering/Finance | caps are 1-hour (`migrations/061_byok_audit_workspace_id_rpcs.sql`) and daily (`cc-cost-caps.ts`); no Stripe metering code |
| Readiness checklist with risk/effort/cost/blocks-go-live | Product | `grep` of `launch-check/SKILL.md` for those fields: no hits (CTO) |
| Customer-visible audit trail | Engineering | `workspace-action-audit.ts` writes log lines only |
| Persistent AI CTO identity and proactivity | Product | `cto` is one of 8 leaders in `server/domain-leaders.ts`; no persona module |
| Internal Soleur-team view (reviews, escalations, cost per customer) | Product/Ops | UX doc: "doesn't exist yet" |
| French-law commercial contract template; service description / support policy doc type; security-questionnaire pack | Legal | `legal-document-generator.md` MSA template is US-drafted |

## User-Brand Impact

- **Artifact:** Soleur's positioning and the Segment B takeover offer: public site, outreach, app partner mode, and the act of holding write and deploy access to design partners' production repositories.
- **Vector:** a single design partner's production outage or data exposure caused by an over-privileged GitHub App, an unapproved deploy, or a marketing claim ("takes over your engineering") that outruns contracted obligations; any of these is a brand-ending trust breach for a company whose whole offer is accountability.
- **Threshold:** single-user incident.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
