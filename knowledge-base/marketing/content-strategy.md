---
last_updated: 2027-01-01
last_reviewed: 2026-12-25
review_cadence: weekly
owner: CMO
depends_on:
  - knowledge-base/marketing/brand-guide.md
  - knowledge-base/marketing/marketing-strategy.md
  - knowledge-base/product/competitive-intelligence.md
---

# Soleur Content Strategy

## Purpose

This document defines what content Soleur produces, for whom, in what search language, and under which guardrails for the **Segment B beachhead (Your AI Engineering Department, led by a persistent AI CTO, for non-technical founders with an existing SaaS)**.

> **Superseded 2026-12-13 (Wave 2b, #13980):** the 2026-12-12 content pause (CaaS queue rows moved to `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md`) has ended. Wave 2b restores `cron-content-generator.ts` STEP 1b (Segment B topics first) and lets `cron-competitive-analysis.ts` write to `knowledge-base/marketing/seo-refresh-queue.md` again, under its permanent `SEGMENT B GUARDRAILS`. The archived CaaS rows stay in the deferred file and are not selectable.

---

## Audience & Search-Language Contract

Every new blog post and public guide follows `knowledge-base/marketing/brand-guide.md` → `## Channel Notes > ### Blog`:

- **Reader:** A non-technical founder or small team (`≤5` people) with an existing SaaS MVP who wants to launch safely, fix bugs, and ship features without hiring an agency or full-time engineers.
- **Language:** Plain business language (General register). Zero unexplained technical jargon, zero inline code/commands/file paths/PR numbers in body copy, zero agent counts (`60+ agents`), zero public prices (`$49/$149/$499`), and zero banned claims — never promise `"fully autonomous"`, `"24/7"`, `"replace your CTO"`, `"automatic rollback"`, unqualified `"hard cap"` / `"no automatic overage"` / `"never above the monthly limit"` / `"no surprise overage"`, compliance certifications, `"billion-dollar"`, `"Stop hiring"`, or `"8 departments"` (see `brand-guide.md` §Banned claims).
- **Claim-plus-control:** Every engineering capability described in content pairs with its control (founder approval before production releases ship, upfront estimates plus a founder-set monthly spending limit that pauses new work while noting running-work and direct provider billing boundaries, human review during beta, Mon–Fri CET business-hours escalation, founder retains code and cloud ownership).
- **Search language:** Target the exact words a Segment B founder searches when they hit the MVP-to-production wall — never developer-only plugin queries on the blog:
  - `"technical cofounder for my SaaS"` / `"find a technical cofounder alternative"`
  - `"fractional CTO alternative"` / `"AI CTO for non-technical founders"`
  - `"maintain my Lovable app"` / `"take a Bolt MVP to production"` / `"Lovable app broke in production"`
  - `"freelancer left my SaaS codebase"` / `"dev agency handover checklist"`
  - `"production readiness checklist for SaaS"` / `"first B2B security questionnaire"`
  - `"how to control software agency costs"` / `"predictable SaaS engineering budget"`

---

## Segment B Content Pillars (Active Queue Source for Wave 2b)

All new content queued since Wave 2b lifted the content pause maps to one of four Segment B pillars.

### Pillar 1: Taking an Existing MVP to Production

**Audience:** Non-technical founders who built a prototype with Lovable, Bolt, Cursor, or a freelancer and need to launch safely to real paying users.
**Primary search phrases:** `"maintain my Lovable app"`, `"take MVP to production"`, `"production readiness checklist for SaaS"`, `"freelancer left my codebase"`.

| Planned Piece (Queue in Wave 2b) | Type | Target Words | Priority | Founder Problem |
|---|---|---|---|---|
| You Built Your SaaS MVP With Lovable or Bolt — Now What? How to Take It to Production Safely | Pillar guide | 2,000–2,500 | **P1** | Prototype works in a demo, but founder doesn't know what breaks with paying users. |
| The Non-Technical Founder's Production Readiness Checklist (Before Your First 10 Paying Customers) | Checklist / pillar | 2,000–2,500 | **P1** | Fear of silent security, auth, backup, or billing failures at launch. |
| Your Freelancer or Agency Just Handed Over the Codebase. Here Is What to Check First. | Practical guide | 1,500–2,000 | **P1** | Founder owns a GitHub repo they cannot read and doesn't know if they truly control their accounts. |
| Your First Business Customer Sent a Security Questionnaire. How to Answer Honestly Without Overclaiming. | Practical guide | 1,500–2,000 | **P2** | Early customer asks about security/privacy; founder needs evidence-backed answers, not fake certifications. |

Scheduled proof point for the security-questionnaire piece: the key-custody release check (brief on #13620; publish after that epic closes).
Second proof point for the same piece (PR #14358, CMO ship-gate 2026-12-18): the Doppler calls in the git-data and inngest cloud-init files no longer leave a fallback copy of their secrets on disk, and CI fails a new secrets call under `apps/web-platform/infra/` that drops that protection unless it is explicitly listed (the registry host's calls are listed exceptions until #14369; the Doppler tokens baked onto both hosts and the inngest LUKS key file are separate, still-open exposures). Disclosure hold: publish nothing about it until the git-data and inngest host replaces have run and the registry host is fixed (#14171, #14370, #14369).

### Pillar 2: Comparing Your Engineering Options (Commercial Intent)

**Audience:** Founders deciding how to staff ongoing SaaS engineering without burning runway.
**Primary search phrases:** `"fractional CTO alternative"`, `"technical cofounder alternative"`, `"dev agency vs AI engineering team"`, `"maintain SaaS without hiring engineers"`.

| Planned Piece (Queue in Wave 2b) | Type | Target Words | Priority | Founder Problem |
|---|---|---|---|---|
| Fractional CTO vs. Dev Agency vs. AI Engineering Department: Which Fits an Early-Stage SaaS? | Comparison guide | 2,000–2,500 | **P1** | Comparing advisory-only fractional CTOs, high-retainer agencies, and continuous AI CTO delivery. |
| Looking for a Technical Cofounder After Building Your MVP? Compare Your Real Options | Founder guide | 1,500–2,000 | **P1** | Giving away 30–50% equity vs. hiring freelancers vs. keeping ownership with an AI Engineering Department. |
| Why DIY AI App Builders Plateau After Launch (and How to Transition Without Rewriting From Scratch) | Comparison guide | 1,500–2,000 | **P2** | Lovable/Bolt/Cursor DIY speed turns into regression risk once live customers depend on the app. |
| Keeping Control of Your Engineering Budget: Why Upfront Estimates and Spending Limits Matter More Than Hourly Rates | Commercial explainer | 1,500–2,000 | **P2** | Surprise agency overruns and unpredictable metered AI bills vs. upfront plain-language estimates, monthly spending limits that pause new work, and provider-side spend limits. |

**Deal-alternative coverage check (2027-01-01).** Based on repo files only: the scheduled competitive scan had no web access, so no competitor fact was re-checked and search volumes are unknown. "Current" means written for the Segment B reader.

| Segment B deal alternative | Current content | Gap | Next step |
|---|---|---|---|
| Dev Agencies & Freelancers | Handover checklist (12-15), fractional CTO vs. agency comparison (12-24), technical cofounder options (12-29) | Budget control and leaving a partner are queued, not written | None; both are open P2 queue rows |
| Fractional CTOs | Comparison (12-24) | Topic covered, but the `/ai-cto/` FAQ still says a human CTO is not needed "to keep your product running", which conflicts with the post (#14851) | Fix the FAQ answer and its schema before writing "How to Keep Your SaaS Running Without a CTO" |
| DIY AI Builders | Lovable/Bolt to production guide (12-22) | The guide never mentions Cursor or Replit. "Why DIY AI App Builders Plateau After Launch" (above) has no queue row | Do not queue it yet: the 12-22 guide already covers what breaks first and whether to start over. Queue it only with a distinct angle (when to keep going alone vs. hand over) |
| Devin / Cofounder | None. The Devin compare page and the 2026-04-21 post pitch the older "AI organization" offer; Cofounder (cofounder.co) has no page or post | **Largest gap** | Re-angle the Devin compare page under #14001. Write nothing on Cofounder until its facts are re-checked with web access |
| Cursor | None. The compare page and the 2026-03-19 post pitch the older offer | The compare page still gives Cursor prices "as of June 2026", past the 2026-12-31 re-check deadline (#9111) | Remove the prices now (table, note, visible FAQ and FAQ schema; needs no web access), then re-angle the page under #14001 |

The dated Cursor and Devin posts stay as they are (Guardrail 4). None of the five Segment B posts from 12-15 to 12-29 links to `/ai-cto/` (#14464); all five link to the application form at `/pricing/#apply`.

### Pillar 3: Founder Control, Trust & Engineering Governance

**Audience:** Founders worried about handing a live codebase to an AI system ("What if it breaks production or spends too much?").
**Primary search phrases:** `"approve AI code changes before shipping"`, `"AI engineering safety controls"`, `"who owns code written by AI"`.

| Planned Piece (Queue in Wave 2b) | Type | Target Words | Priority | Founder Problem |
|---|---|---|---|---|
| Four Approvals Every Non-Technical Founder Should Keep When Delegating Engineering | Governance guide | 1,500–2,000 | **P1** | Knowing which decisions belong to the founder (scope, feature/fix plans, extra spend, infrastructure accounts). |
| Why Feature Flags and Fast Fixes Beat Complex Staging Environments for Early-Stage SaaS | Practical guide | 1,200–1,600 | **P2** | Founders don't want to manage staging URLs; they want safe releases they can turn off quickly if something goes wrong. |
| "All Clear" From Your AI: Did It Actually Check, or Did It Just Not Look? | Trust explainer | 1,500–2,000 | **P2** | Separating verified evidence (tests, security checks, human review) from confident-sounding summaries. |
| Your AI Follows Your Cloud Provider's Own Playbook. Who Read It First? (Cloudflare, AWS, Google Cloud, Microsoft Azure, HashiCorp Terraform as plain text, non-endorsement notice beside the names, no skill counts, no logos; Azure/Terraform proof points from #14117: pinned version, Markdown only, live-fetching skill excluded, no upstream scripts, hooks or MCP configs shipped; confirm the #14084 hold still applies; brief #14109) | Trust explainer section | 600–900 | **P3** | Can I rely on what my AI does inside my cloud account? Pinned playbook version, risky install steps removed, no vendor scripts or hooks run, and commands or templates from the playbook are shown to you before they run. |
| Your AI Moved Your Encryption Key Store. Here Is Every Step It Had to Ask You First. | Founder-control case study | 1,200–1,600 | **P3** | Seeing which irreversible infrastructure acts an engineering agent must hold for the founder's typed go, and why (publish after the #13201 cutover; #14100). |
| Our Own Safety Check Said "NOT PASSED (PARTIAL)", and We Published It | Trust case study | 1,000–1,400 | **P3** | Telling a safety check that can say no from one that only ever says yes: every check was shown failing on purpose before we trusted it, and the result was published as it stood. Plain-language companion to the "All Clear" explainer above; blog, then X and Discord, not LinkedIn or paid. Publish only after #14326, #14327, #14053 and #14038 complete, and state in the post, as true on the publish date, whether customer work runs on this system and whether it processes customer data. Say "test accounts on a staging system"; the banned wording is the qualification report's `## Wording constraints` list (#14344). |
| Your Customer Asked You to Delete Their Data. Can You Prove You Did? | Trust explainer | 1,200–1,600 | **P3** | Asking any vendor for proof of deletion and knowing what a real one looks like: an erasure receipt, identifiers scrambled before storage, a server unreachable from the open internet, storage that refuses to start unencrypted. Ends with the Beta Tester call to action; one closing link to ADR-352. Publish only after real (non-synthetic) tenants run through the factory loop (#14503) and a real erasure receipt exists (#14507). |
| What Happens When You Leave Your Engineering Partner? Your Code, Cloud, and Offboarding Checklist | Ownership guide | 1,200–1,600 | **P2** | Ensuring founder-owned GitHub, cloud, domain, and clean credential revocation from day one. |

Scheduled proof point for *"All Clear" From Your AI: Did It Actually Check, or Did It Just Not Look?* (PR #14418, CMO ship-gate 2026-12-21; brief #14494): passing rehearsed mock checks is not enough when live runtime behavior diverges from assumptions; pair the plain-language lesson with founder approval controls and keep technical details in the GitHub PR/ADR link. Hold publication until PR #14418 merges.

Second proof point for the same explainer (PR #14646, CMO ship-gate 2026-12-24; brief #14494): a quiet error inbox can mean that nothing broke, or that nothing is listening, so make your alarm ring once on purpose. Tell it as a general founder example, not as our own incident. No standalone post, no security or privacy claim, and no link to the PR. Hold until PR #14646 is merged and its live check has passed.

Third proof point for the same explainer (PR #14839, CMO ship-gate 2026-12-28; brief #14494): "finished" and "stopped halfway" are different answers, so ask whether your AI tells you which one you got. Soleur's chat now says in plain words when an answer was declined, cut off or failed, where it could be announced as finished. No standalone post except the short X and Bluesky draft in `distribution-content/`, no model names or versions, no test counts or cost figures, no claim about pull request review (#14847), and no "never loses an answer". Hold until PR #14839 is merged and deployed, and the #14844 watch has not called for a revert.

Scheduled proof point for *Four Approvals Every Non-Technical Founder Should Keep When Delegating Engineering* (PR #14747, CMO ship-gate 2026-12-26; release trigger #13946): approving a summary is not approving the message, so read all of what your AI sends in your name before you say yes. What is shown is what is approved, what cannot be shown in full is refused, and if the content is missing there is no Approve button. No standalone post, and no size limits or internal names. Blog, then X, LinkedIn personal, Bluesky and Discord. The guide need not wait for it. Hold until PR #14747 is merged, #13946 and #13871 are closed, and the feature is on in production.

Scheduled proof point for *What Happens When You Leave Your Engineering Partner?* (PR #14891, CMO ship-gate 2026-12-28): ask that work reach your own code repository as it is made, not only at handover; the angle is "if your engineer's laptop died today, what would you still have?" Tell it as general advice, not as a Soleur capability: hosted sessions do not do this. No standalone post, no backup or security claim, no CI figure and no link to the PR. The guide need not wait for it. Hold until PR #14891 is merged.

### Pillar 4: Phase 2+ Vision & Secondary Technical Surfaces

- **Phase 2+ Vision pages (`/vision/`, `/company-as-a-service/`, `/agents/`, `/skills/`):** Maintained as dated/badged long-term vision surfaces linking back to `/ai-cto/`. No new CaaS pillar posts are queued until Segment B validates.
- **Secondary pages (`/ai-cmo/`, `/ai-agents-for-solo-founders/`, `/solo-founder-ai-stack/`, `/agentic-engineering/`, `/compare/*`, `/glossary/`):** Tracked for traffic-ordered refresh in `#14001` after Wave 2b.
- **Developer/CLI write-ups (BSL 1.1 self-hosted plugin):** Live in GitHub PRs, ADRs, and `/getting-started/` — not on the founder blog.

---

## Distribution Pipeline

| Piece | Type | Timing | Channels | Status | Tracker |
|---|---|---|---|---|---|
| Your Customer Asked You to Delete Their Data. Can You Prove You Did? | trust-explainer | Hold until real tenants run through the factory loop and a real erasure receipt exists (#14503) | Blog, then LinkedIn and X via social-distribute | scheduled | #14507 |
| A Static Scanner Can Pin a Corpus, Not Prove Runtime Confinement | engineering-deep-dive | Draft; schedule 2–5 days after PR #14248 merges and exact-head verification completes | GitHub/docs, Discord, Bluesky, Hacker News; no founder blog, LinkedIn, or X | draft | #14410 |

## Guardrails for Automated & Human Content Writers

1. **Queue rows (since Wave 2b):** New rows in `knowledge-base/marketing/seo-refresh-queue.md` target Segment B topics and the Segment B deal alternatives; never add a Company-as-a-Service row or a public Soleur price. The archived CaaS rows in `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md` stay out of the queue. (The Wave 0–2a hold that routed every finding to that archive ended with Wave 2b, #13980.)
2. **Guard 1 compliance (Wave 2b+):** Every new post dated on or after Wave 2b merge, every active distribution file (`status != parked`), and every public page is checked by `plugins/soleur/test/segment-b-positioning-guard.test.ts` against prices, CaaS-as-current-offer wording, and banned claims.
3. **Citation hygiene:** Every cited external URL must be verified via `WebFetch` before publishing; never assert unverified competitor ARR/revenue/customer counts as fact.
4. **Historical posts preserved:** Published blog posts prior to Wave 2b remain dated records and are not rewritten, renamed, or redirected to match Segment B (per `brand-guide.md > ### Blog > Scope`).
5. **Parked legacy distribution files:** `2026-12-07-company-notes-disappear-when-you-rephrase.md` and `2026-12-08-kb-semantic-stage3-hosted-ga.md` are held at `status: parked`; PR-A2 (`#3649`) and any other pre-realignment drafts must be checked for old positioning and remain parked until re-angled to Segment B.
