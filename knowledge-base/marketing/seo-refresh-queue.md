---
last_updated: 2027-01-01
last_reviewed: 2026-12-25
review_cadence: monthly
owner: CMO
depends_on:
  - knowledge-base/product/competitive-intelligence.md
  - knowledge-base/marketing/content-strategy.md
  - knowledge-base/marketing/audits/soleur-ai/2026-03-17-content-audit.md
  - knowledge-base/marketing/audits/soleur-ai/2026-03-17-seo-audit.md
---

# SEO Refresh Queue

This document tracks pages that need SEO updates, new pages that should be created for search visibility, and pages that need monitoring for competitive changes. Reviewed monthly.

> **[2026-06-02 Review note]** Competitor monitoring rows reconciled to `knowledge-base/product/competitive-intelligence.md` (2026-05-30 scan): **Polsia** ARR revised down ($1.5M → $450K+), 500+ companies, pricing now $49 base + 20% rev-share; **Paperclip** crossed 30,000+ stars and is now built on Claude Code; **Notion** Custom Agents beta ended May 3, credit pricing live since May 4. The comparison-page action items (P2 Paperclip, Notion update) remain open — copy on those pages should be refreshed against these figures.

> **[2026-09-15 Growth execution review]** Verified all Priority 1 stale-page items (§1.1–1.7) directly against live page source (`plugins/soleur/docs/index.njk`, `pages/agents.njk`, `pages/skills.njk`, `pages/getting-started.njk`, `pages/vision.njk`, `llms.txt.njk`, `blog/why-most-agentic-tools-plateau.md`). Every listed fix (FAQ + JSON-LD, meta description rewrites, keyword additions, citations, `updated` frontmatter) is present in the rendered source. Section headers previously read `[PARTIALLY DONE]`/`[NEW]` despite every row already showing **Done** — corrected to `[DONE]` to match actual state. No keyword-injection or meta-rewrite work was applied this run because none was outstanding.

> **[2026-12-12 Wave 0 queue move — Ref #13980]** Every topic row without a `generated_date` across Priority 2 and all three `Stale Comparison Pages Flagged for Regeneration` sections was moved verbatim to `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md`. Those rows stay deferred until the Phase 2+ vision content resumes; do not copy them back.

> **[2026-12-13 Wave 2b — content queue resumed, Ref #13980]** The Wave 0 hold is lifted. New topics come from `## Segment B Topics` below, which the content generator selects first. Every row targets the Segment B reader (a non-technical founder who already has a SaaS, pre-revenue or early revenue) and follows `brand-guide.md`: no public Soleur price, no banned claims, and every capability paired with its control (founder approval before production releases, upfront estimates and a founder-set monthly spending limit that pauses new work with the running-work/provider-billing caveat, human review during beta, founder ownership of code and accounts). New comparison rows should target the Segment B Tier 0 alternatives (agencies and freelancers, fractional CTOs, DIY AI builders, Devin/Cofounder, Cursor); Company-as-a-Service comparisons are Phase 2+ vision topics and are not queued here.

> **[2027-01-01 Growth execution review]** No Priority 1 row (§1.1–1.7) is open, so no page was edited. A source spot check shows several "Done" rows now describe earlier page versions: the homepage (`index.njk`, dated 2026-12-25) has no FAQ or FAQPage JSON-LD and does not mention "Company-as-a-Service", "solopreneur" or "open source"; `agents.njk` no longer uses the "Soleur AI Agents" H1, and neither it nor `skills.njk` carries the "open source AI agents" or "AI workflow automation" phrasing. Treat §1 as history, not current state. Do not re-apply those keywords without checking current positioning (source-available, AI Engineering Department, Company-as-a-Service as Phase 2+). Whether the homepage should regain an FAQ is an open CMO decision. The `blog-post.njk` "Last Updated" display was not re-checked.

---

## Segment B Topics (Wave 2b, Ref #13980)

Founder-problem topics for the Segment B beachhead, drawn from the pillars in `content-strategy.md`. Write for a non-technical founder in plain business language: no code, commands or file paths in body copy, no agent counts, no public Soleur price, and no certification or uptime promises. Each angle below names the control the article must pair with any capability claim.

| Page | Target Keywords | Search Intent | Priority | Status |
|------|----------------|---------------|----------|--------|
| **Your Freelancer or Agency Just Handed Over the Codebase. Here Is What to Check First.** | freelancer left my SaaS codebase, dev agency handover checklist, take over SaaS codebase from freelancer | Informational | P1 | Queued (Wave 2b). Pillar 1. Angle: what the founder must own (GitHub repo, cloud, domain, app store, payment accounts), which credentials to rotate, and how to tell whether the code still runs. Control: the founder keeps ownership of code and accounts. generated_date: 2026-12-15 |
| **The Non-Technical Founder's Production Readiness Checklist (Before Your First 10 Paying Customers)** | production readiness checklist for SaaS, SaaS launch checklist non-technical founder, before first paying customers | Informational | P1 | Queued (Wave 2b). Pillar 1. Angle: backups, sign-in, billing, error alerts and a way to switch a broken feature off, explained without jargon. Frame findings as readiness gaps, never as a guarantee. generated_date: 2026-12-17 |
| **You Built Your SaaS MVP With Lovable or Bolt. Now What? How to Take It to Production Safely** | maintain my Lovable app, take a Bolt MVP to production, Lovable app broke in production | Informational | P1 | Queued (Wave 2b). Pillar 1. Angle: what changes once real users and payments depend on a prototype, and how to keep building on it without starting over. Control: the founder approves every change before it ships. generated_date: 2026-12-22 |
| **Fractional CTO vs. Dev Agency vs. AI CTO: Which Fits an Early-Stage SaaS?** | fractional CTO alternative, fractional CTO vs AI CTO, dev agency vs AI engineering team | Commercial | P1 | Queued (Wave 2b). Pillar 2. Angle: an honest comparison of advice-only fractional CTOs, agency retainers and an AI Engineering Department led by an AI CTO, including where a human CTO is still the better choice. Position as the technical co-founder you never had to hire, never as a replacement for a human executive. No Soleur price. generated_date: 2026-12-24 |
| **Looking for a Technical Cofounder After Building Your MVP? Compare Your Real Options** | technical cofounder for my SaaS, find a technical cofounder alternative, technical cofounder equity | Commercial | P1 | Queued (Wave 2b). Pillar 2. Angle: giving away equity vs. hiring freelancers vs. keeping ownership with an AI Engineering Department. Control: the founder keeps full ownership of the code and accounts. generated_date: 2026-12-29 |
| **Four Approvals Every Non-Technical Founder Should Keep When Delegating Engineering** | approve AI code changes before shipping, delegate engineering non-technical founder, AI engineering safety controls | Informational | P1 | Queued (Wave 2b). Pillar 3. Angle: the decisions that stay with the founder (scope, feature and fix plans, extra spend, infrastructure accounts) and how to keep them without reading code. |
| **How to Keep Your SaaS Running Without a CTO** | keep SaaS running without a CTO, maintain SaaS without hiring engineers, SaaS maintenance non-technical founder | Informational | P1 | Queued (Wave 2b). Pillar 2. Angle: the routine work that keeps a live SaaS healthy (updates, bug fixes, error alerts, backups) and the options for covering it. Response times are Mon–Fri, CET business hours during beta; never promise round-the-clock cover. |
| **Your First Business Customer Sent a Security Questionnaire. How to Answer Honestly Without Overclaiming.** | SaaS security questionnaire, answer security questionnaire non-technical founder, first customer security review | Informational | P2 | Queued (Wave 2b). Pillar 1. Angle: what the questions mean, how to gather real evidence for each answer, and when to say "not yet". Never claim a certification or legal compliance; Soleur identifies technical readiness gaps only. |
| **Keeping Control of Your Engineering Budget: Why Upfront Estimates and Spending Limits Matter More Than Hourly Rates** | how to control software agency costs, predictable SaaS engineering budget, AI coding cost overrun | Commercial | P2 | Queued (Wave 2b). Pillar 2. Angle: agency overruns and surprise metered AI bills vs. upfront plain-language estimates, a founder-set monthly spending limit that pauses starting new work once reached (work already running still finishes), and setting spend limits inside any provider accounts billed directly. No Soleur price. |
| **What Happens When You Leave Your Engineering Partner? Your Code, Cloud, and Offboarding Checklist** | leave software agency, engineering partner offboarding checklist, who owns my SaaS code | Informational | P2 | Queued (Wave 2b). Pillar 3. Angle: making sure the GitHub repo, cloud, domain and credentials are founder-owned from day one, and how a clean handover works. |

---

## Priority 1: Stale Pages (Update Immediately)

Pages that exist on soleur.ai but have SEO deficiencies identified in the content audit (2026-02-19).

### 1.1 Homepage (soleur.ai/) [DONE]

| Issue | Current State | Action | Effort | Status |
|-------|--------------|--------|--------|--------|
| H1 targets no searchable query | "Build a Billion-Dollar Company. Alone." | Keep as brand statement but add keyword-rich H2 or subtitle | Low | **Done** -- keyword-rich H2 added |
| Zero target keywords in body copy | Keywords added to H2s and body paragraphs | — | — | **Done** |
| Badge is only instance of "Company-as-a-Service" | Now in H2 and body text | — | — | **Done** |
| No FAQ schema | 6 FAQ items with FAQPage JSON-LD | — | — | **Done** |
| No internal links with keyword-rich anchor text | CTAs updated | — | — | **Done** |
| "Plugin" in meta description and FAQ texts | Meta description and 3 FAQ answers use "plugin" | Remove "plugin" per brand guide. Rewrite meta to: "Soleur is the open-source company-as-a-service platform..." | Low | **Done -- meta rewritten 2026-04-01** |
| Missing "open source" and "solopreneur" | Not present on homepage | Add to hero section or body text | Low | **Done -- "solopreneur" added to meta and FAQ answer 2026-04-01** |

**Remaining effort:** None -- verified complete 2026-09-15.

### 1.2 Agents Page (soleur.ai/pages/agents.html) [DONE]

| Issue | Current State | Action | Effort | Status |
|-------|--------------|--------|--------|--------|
| H1 is bare "Agents" | Now "Soleur AI Agents" | — | — | **Done** |
| No introductory prose | Intro paragraph added | — | — | **Done** |
| No FAQ section | 3 FAQ items exist but no JSON-LD FAQPage schema | Add FAQPage JSON-LD to match existing HTML FAQ | Low | **Done -- FAQPage JSON-LD present** |
| Missing "open source AI agents" keyword | Not mentioned | Add note that agents are open source and inspectable | Low | **Done -- added to intro prose 2026-04-01** |
| No definition of "agentic engineering" | Term used without definition | Add one-sentence definition near first usage | Low | **Done -- definition present in intro** |

**Remaining effort:** None -- verified complete 2026-09-15.

### 1.3 Skills Page (soleur.ai/pages/skills.html) [DONE]

| Issue | Current State | Action | Effort | Status |
|-------|--------------|--------|--------|--------|
| H1 is bare "Skills" | Now "Agentic Engineering Skills" | — | — | **Done** |
| No introductory prose | Lifecycle explanation added | — | — | **Done** |
| No FAQ section | Absent | Add FAQ with JSON-LD: "What is a skill in Soleur?", "How do skills differ from agents?" | Low | **Done -- FAQ + JSON-LD present** |
| Missing "AI workflow automation" keyword | Not present | Add commercially-searched term naturally | Low | **Done -- added to intro prose 2026-04-01** |

**Remaining effort:** None -- verified complete 2026-09-15.

### 1.4 Getting Started Page (soleur.ai/pages/getting-started.html) [DONE]

| Issue | Current State | Action | Effort | Status |
|-------|--------------|--------|--------|--------|
| No "What is Soleur?" context | Context paragraph added | — | — | **Done** |
| "Plugin" in meta description | "Install the Soleur Claude Code plugin..." | Rewrite meta to: "Get started with Soleur in one command..." | Low | **Done -- meta already correct** |
| No FAQ section | Absent | Add FAQ: installation, pricing, prerequisites | Low | **Done -- FAQ + JSON-LD present** |

**Remaining effort:** None -- verified complete 2026-09-15.

### 1.5 llms.txt [DONE]

| Issue | Current State | Action | Effort | Status |
|-------|--------------|--------|--------|--------|
| Generic description | Rewritten with platform positioning | — | — | **Done** |
| Agent/skill counts outdated | Updated to current counts | — | — | **Done** |

### 1.6 Vision Page (soleur.ai/pages/vision.html) [DONE]

| Issue | Current State | Action | Effort | Status |
|-------|--------------|--------|--------|--------|
| H1 is "Vision" -- zero keyword value | Single generic word | Rewrite to "The Soleur Vision: Building the Company-as-a-Service Platform" | Low | **Done -- H1 is "The Soleur Vision: Company-as-a-Service for the Solo Founder"** |
| Uses "synthetic labor," "soloentrepreneurs" | Not in brand guide vocabulary | Align with brand voice | Low | **Done -- "synthetic labor" replaced with "AI agent swarms" 2026-04-01** |
| No FAQ section | Absent | Add FAQ: roadmap, model-agnostic, CaaS | Low | **Done -- FAQ + JSON-LD present** |
| No external citations | Zero | Add 1-2 authoritative citations | Low | **Done -- Dario Amodei citation added 2026-04-01** |

**Combined effort:** None -- verified complete 2026-09-15.

### 1.7 Blog Posts -- dateModified Signals [DONE]

| Issue | Current State | Action | Effort | Status |
|-------|--------------|--------|--------|--------|
| No `updated` frontmatter on any blog post | `dateModified` always equals `datePublished` in BlogPosting JSON-LD | Add `updated` field to blog posts that have been revised | Low | **Done -- `updated: 2026-04-01` added to Why Tools Plateau post** |
| No visible "Last Updated" display | Only `datePublished` shown | Add conditional "Last Updated" display to `blog-post.njk` template | Low | **Done -- conditional Last Updated added to blog-post.njk 2026-04-01** |
| "Why Tools Plateau" FAQ missing JSON-LD | 3 FAQ items formatted as H3 headings, no FAQPage schema | Convert to `<details>/<summary>` + add JSON-LD | Low | **Done -- converted to details/summary + FAQPage JSON-LD added 2026-04-01** |

**Combined effort:** None -- verified complete 2026-09-15.

---

## Priority 2: New Pages (Create in Phase 1-2)

Pages that do not exist but should, based on keyword research and competitive positioning needs.

### 2.1 Comparison Pages

| Page | Target Keywords | Search Intent | Priority | Status |
|------|----------------|---------------|----------|--------|
| **Soleur vs. Anthropic Cowork** | soleur vs cowork, AI agent platform comparison | Commercial | P1 | **PUBLISHED** (2026-03-16). FAQ JSON-LD present. generated_date: 2026-05-21 |
| **Soleur vs. Notion Custom Agents** | soleur vs notion ai, company as a service vs notion | Commercial | P1 | **PUBLISHED** (2026-03-17). generated_date: 2026-06-05 |
| **Soleur vs. Polsia** | soleur vs polsia, autonomous AI company, autopilot vs decision-maker | Commercial | P1 | **PUBLISHED** (2026-03-26). FAQ JSON-LD present. generated_date: 2026-03-26 |
| **Soleur vs. Paperclip** | soleur vs paperclip, AI company orchestration, zero-human company, company orchestration open source | Commercial | **P2** (new) | Paperclip at **74,282 GitHub stars** (verified 2026-07-20 via the GitHub API; prior scans read 30,000+ then 53k+); now built on Claude Code. Infrastructure-layer orchestration vs. domain intelligence. Complementary positioning opportunity. Clipmart upcoming. generated_date: 2026-03-31 (page corrected 2026-07-20) |
| **Soleur vs. Devin** | soleur vs devin, AI software engineer vs AI organization, autonomous coding comparison | Commercial | P2 | Devin at $20/month is the price anchor for autonomous agents. Differentiation: engineering-only vs. 8-domain organization. generated_date: 2026-04-21 |
| **Soleur vs. Tanka** | soleur vs tanka, AI co-founder comparison, memory AI platform comparison | Commercial | P3 | Tanka claims memory compounding. Need to differentiate: communication-scoped memory vs. cross-domain business memory. generated_date: 2026-05-05 |
| **Soleur vs. CrewAI** | soleur vs crewai, AI agent framework vs AI organization, multi-agent comparison | Commercial | P3 | Different categories (framework vs. product) but searchers compare them. Honest positioning: CrewAI is for building custom agents, Soleur is a ready-made organization. generated_date: 2026-05-07 |
| **Agent Platform vs. AI Organization** | AI agent platform vs AI organization, build AI company with agents, AI agent framework for founders | Informational | P2 | Position paper (Gap 3 remaining work, content-strategy.md). **PUBLISHED** (2026-12-08). Earlier attempt (2026-09-24, [issue #8715](https://github.com/jikig-ai/soleur/issues/8715)) was blocked by sandbox Write denial. generated_date: 2026-12-08 |
| **Best Claude Code Plugins 2026** | best claude code plugins, top claude code plugins 2026, claude code extensions | Commercial | P2 | High-intent keyword cluster. Soleur should either appear in or create the definitive list. generated_date: 2026-04-30 |

### 2.2 Pillar Content Pages

| Page | Target Keywords | Search Intent | Priority | Status |
|------|----------------|---------------|----------|--------|
| **What Is Company-as-a-Service?** | company as a service, CaaS platform | Informational | P1 | **PUBLISHED** (SAP 5.0/5.0) generated_date: 2026-05-12 |
| **Vibe Coding vs Agentic Engineering** | vibe coding vs agentic engineering, agentic coding | Informational | P1 | Month 1. Audit P2-1, score 18/20. generated_date: 2026-03-24 |
| **AI Agents for Solo Founders: The Definitive Guide** | AI agents for solo founders, solopreneur AI tools 2026 | Commercial | P1 | Month 1-2. Audit P2-2, score 18/20. generated_date: 2026-03-24 |
| **One-Person Billion-Dollar Company** | one person billion dollar company, solo founder AI | Informational | P2 | Month 2. generated_date: 2026-04-21 |
| **Knowledge Compounding in AI Development** | knowledge compounding AI, compound engineering | Informational | P2 | Month 2-3. generated_date: 2026-04-23 |

### 2.3 Infrastructure Pages

_All rows deferred to `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md` (Ref #13980)._

---

## Priority 3: Monitoring (Check Monthly)

Pages and keywords to watch for competitive changes. No action needed unless triggers fire.

### 3.1 Competitor Content Monitoring

| Competitor | What to Watch | Trigger for Action | Current Status (2026-06-02) |
|------------|--------------|-------------------|----------------|
| **Anthropic Cowork** | Blog posts, plugin announcements, CaaS positioning, Microsoft Copilot Cowork expansion | Anthropic uses "Company-as-a-Service" or equivalent framing, adds persistent memory, or Copilot Cowork expands beyond M365 workflows | No CaaS framing detected. Microsoft Copilot Cowork launched Mar 9 (Research Preview). Engineering plugins live. |
| **Cursor** | Marketplace business-domain plugins, automation memory expansion, multi-domain features | Cursor marketplace gets marketing/legal/finance plugins, or automation memory becomes cross-domain | **STALE: Requires immediate update.** Automations + 30+ marketplace plugins launched Mar 5. Now an agent platform, not just an IDE. Built-in automation memory that learns from past runs. |
| **Polsia** | Domain expansion, knowledge base, revenue share changes, ARR trajectory | Polsia adds legal/finance/product domains, implements cross-domain knowledge base, or drops revenue share | **Updated 2026-07-20.** Verifiable signal: **raised $30M at a $250M valuation** (Sound Ventures lead, True Ventures participating, May 2026). $49/mo base + 20% rev-share. **All revenue/customer counts are vendor-reported and contradictory across sources — do not cite any as fact.** Third-party reports range from ~$689K run-rate (Feb 2026 Mixergy) to ~$10M ARR / 7,600 customers; prior scans of this row carried $1.5M, then a revised-down $450K+ / 500+ companies. The spread itself is the finding. |
| **Paperclip** | Clipmart launch, knowledge layer, Claude Code adapter, funding | Clipmart ships with curated company templates, Paperclip adds knowledge layer | **Updated 2026-07-20: 74,282 GitHub stars** (verified via the GitHub API; canonical repo **`paperclipai/paperclip`** — the `agencyenterprise/paperclip-ai` ambiguity is RESOLVED, that repo has 6 stars). Prior scans of this row read 30,000+ then 53k+. Now built on Claude Code. v0.3.0 with Cursor/OpenCode/Pi adapters. Clipmart upcoming. |
| **Notion** | Custom Agents updates, engineering agent announcements, solo-founder positioning, post-beta pricing | Notion adds engineering agents or positions Custom Agents for solo founders | Custom Agents launched Feb 24. MiniMax M2.5 support (Mar 3, 10x cheaper). **Beta ended May 3; credit pricing live since May 4** ($10/1,000 credits). |
| **Tanka** | Agent Store expansion, engineering agents, pricing announcements | Tanka adds engineering agents or launches paid pricing | Agent Store planned. Fundraising agent launched. Pricing: free <50 users, $299/mo 50+. |
| **SoloCEO** | Product launch, execution capabilities, pricing | SoloCEO moves from advisory to operational execution | Limited public information. Advisory-only. |
| **OpenAI Codex** | Domain expansion beyond security, Codex platform business agents | Codex adds marketing/legal/finance agents alongside Codex Security | **NEW entrant.** Codex Security launched Mar 6 (first non-coding domain agent). GPT-5.4 with computer-use. |

### 3.2 Keyword Ranking Monitoring

Check these keywords monthly (incognito Google search + Perplexity/ChatGPT query).

| Keyword | Current Ranking | Target | Page |
|---------|----------------|--------|------|
| company as a service | Not ranking | Page 1 | /articles/what-is-company-as-a-service |
| agentic engineering | Not ranking | Page 1-2 | /articles/agentic-engineering |
| one person billion dollar company | Not ranking | Page 1-2 | /articles/billion-dollar-solo-company |
| solo founder AI tools | Not ranking | Page 1-2 | /articles/solopreneur-ai-stack |
| claude code plugins | Not ranking | Page 1-2 | /articles/best-claude-code-plugins |
| soleur | Position 1 (branded) | Maintain | / |
| knowledge compounding AI | Not ranking | Page 1 | /articles/knowledge-compounding |
| soleur vs polsia | Not ranking | Page 1 | /articles/soleur-vs-polsia |
| soleur vs cursor | Not ranking | Page 1 | /articles/soleur-vs-cursor |
| soleur vs paperclip | Not ranking | Page 1 | /articles/soleur-vs-paperclip |
| autopilot vs decision maker AI | Not ranking | Page 1 | /articles/autopilot-vs-decision-maker |
| AI agent platform vs AI organization | Not ranking | Page 1 | /articles/agent-platform-vs-ai-organization |

### 3.3 AEO Citation Monitoring

Monthly check: query these terms in Perplexity, ChatGPT (with search), and Google AI Overview. Track whether Soleur is cited.

| Query | Current Citation | Target |
|-------|-----------------|--------|
| "What is company as a service?" | Not cited | Cited as authority |
| "Best AI platforms for solo founders" | Not cited | Cited in top 5 |
| "What is agentic engineering?" | Not cited | Cited as implementation example |
| "AI tools for one-person companies" | Not cited | Cited |

---

## Refresh Schedule

| Frequency | Action |
|-----------|--------|
| Weekly | Check Plausible for traffic to content pages. Note referral sources. |
| Monthly | Check keyword rankings (incognito search). Check AEO citations. Review competitor content. Update this document. |
| Quarterly | Full SEO audit of all pages. Update keyword targets. Reassess comparison page priorities based on competitive shifts. |

---

## Stale Comparison Pages Flagged for Regeneration (2026-03-12)

Based on competitive intelligence scan of 2026-03-12, the following comparison pages are stale or need creation due to material competitor changes:

| Page | Status | Reason | Priority |
|------|--------|--------|----------|
| **Soleur vs. Polsia** | ~~Create~~ **SUPERSEDED** | generated_date: 2026-07-20. ~~Polsia at $450K+ ARR (revised down from $1.5M), 500+ managed companies.~~ **This row's figures are superseded by the 2026-06-08 block below** (Polsia raised $30M at a $250M valuation, May 2026; all ARR/customer counts are contradictory and unverified). Comparison page published 2026-03-26 and corrected 2026-07-20. Do not regenerate from this row. | P1 |
| **Soleur vs. Paperclip** | ~~Create~~ **SUPERSEDED** | generated_date: 2026-07-20. ~~Paperclip at 30,000+ GitHub stars (crossed in three weeks)~~ — superseded by the 2026-06-08 block below (74,282 stars verified 2026-07-20). Page published 2026-03-31 and corrected 2026-07-20. Do not regenerate from this row. | P2 |

_Remaining rows without `generated_date` deferred to `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md` (Ref #13980)._

---

_Updated: 2026-06-02. Sources: content-audit.md (2026-03-17), aeo-audit.md (2026-03-17), seo-audit.md (2026-03-17), content-plan.md (2026-03-17), competitive-intelligence.md (2026-05-30). Priority 1 items completed in biweekly growth execution 2026-04-01; competitor rows reconciled 2026-06-02._

## Stale Comparison Pages Flagged for Regeneration (2026-06-08)

Flagged by the full six-tier competitive-intelligence scan (`competitive-intelligence.md`, 2026-06-08). These comparison/pillar pages carry figures now contradicted by the latest scan and should be regenerated or corrected.

| Page | Status | Reason | Priority |
|------|--------|--------|----------|
| **Soleur vs. Polsia** | **DONE (2026-07-20)** | generated_date: 2026-07-20. **Trajectory reversed.** Page copy and any prior "$450K ARR / shrinking" framing are wrong: Polsia **raised $30M at a $250M valuation (May 2026)**; newer reports claim ~$10M ARR / 7,600 customers / 85% retention (all unverified). Do not imply Polsia is shrinking. Keep $49 base + 20% rev-share. **Corrected 2026-07-20:** the published page cited vendor-reported ARR/customer figures as fact in both rendered copy and FAQ JSON-LD; it now leads with the funding round and attributes all revenue/customer counts. | P1 |
| **Soleur vs. Paperclip** | **DONE (2026-07-20)** | generated_date: 2026-07-20. ~~Stars **30k → 53k+ in first 6 weeks**~~ → **74,282 stars, verified 2026-07-20 via the GitHub API**. **Canonical repo RESOLVED: `paperclipai/paperclip`** (74,282 stars) — `agencyenterprise/paperclip-ai` has 6 stars and is not the project. The published page was corrected 2026-07-20 to `74,000+` (soft floor; the exact count drifts fast). Complementary-not-substitute framing holds. Do not regenerate from this row. | P2 |

_Remaining rows without `generated_date` deferred to `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md` (Ref #13980)._

### New monitoring rows (add to §3.1 at next full edit)

- **OpenAI Codex** — now Tier 0 (Sites, multi-agent, memory, 90+ plugins). Trigger: deeper business-domain agents.
- **GitHub Copilot** — metered "AI Credits" billing (June 1), 10–50x agentic-bill backlash. Trigger: pricing-pain content opportunity; monitor sentiment.
- **alirezarezvani/claude-skills** — 337 skills, 12+ tools, Solo Founder persona. Trigger: featured in official Anthropic marketplace.
- **NanoCorp** — Phospho/YC autonomous CaaS. Trigger: ships ads (currently "Coming Soon"), adds engineering/legal/finance domains, or publishes verified ARR.

_Flagged: 2026-06-08. Source: competitive-intelligence.md (2026-06-08, full six-tier scan)._

---

## Stale Comparison Pages Flagged for Regeneration (2026-12-01)

Flagged by the scheduled Tier 0/3 competitive-intelligence scan (`competitive-intelligence.md`, 2026-12-01). **No external re-verification was possible** (cron sandbox blocked web tools), so every competitor figure on a comparison page is at least as old as the 2026-06-08 CI data (Tier 3 rows: 2026-05-30 to 2026-07-22). The one material change is on Soleur's side: Soleur now ships to seven harnesses (`claude`, `grok`, `codex`, `devin`, `cursor`, `opencode`, `antigravity`; `plugins/soleur/lib/harness.ts`). **Do not claim Cursor support publicly yet** -- `cursor` is partial (slice 1 does not detect it). Public copy may name Claude Code, Grok Build, Codex, Devin CLI and OpenCode only. Pages themselves were not edited.

Staleness types: **H** = multi-harness framing (competitor framed purely as an alternative, or Soleur implied Claude-Code-only); **F** = stale competitor figures (not re-verified since 2026-06-08 or earlier).

_All 11 rows without `generated_date` and their sequencing note were deferred to `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md` (Ref #13980)._

_Flagged: 2026-12-01. Sources: competitive-intelligence.md (2026-12-01, Tier 0/3), audits/soleur-ai/2026-11-30-aeo-audit.md, audits/soleur-ai/2026-11-30-content-audit.md (#7179), plugins/soleur/lib/harness.ts._

---

## Stale Comparison Pages Flagged for Regeneration (2027-01-01)

**Maintenance notes on existing pages, not article topics. Content generator: skip this section.** It uses bullets instead of a table so that no entry reads as an open queue row.

Flagged by the scheduled Tier 0/3 competitive-intelligence scan (`competitive-intelligence.md`, 2027-01-01). The scan had no web access, so **no competitor fact was refreshed** and staleness is judged from page source only. Only Segment B Tier 0 alternatives are listed. The rows archived on 2026-12-12 stay archived; these are new notes against the current source. The pages were not edited.

- **Soleur vs. Cursor** (`plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk`) -- most urgent.
  - **Overdue prices:** `:90` dates Cursor pricing "as of June 2026"; the 2026-12-31 re-check deadline (#9111) has passed. The prices appear at `:79`, `:121` and `:191` (JSON-LD). Removing the figures and linking to Cursor's pricing page needs no web access; restating them does.
  - **Revenue stated as fact:** `:32` gives roughly 1 billion dollars ARR, while the linked blog post (`:25`) reports more than $2 billion. Attribute or drop (#7179).
  - **Old positioning:** `:18`, `:26`, `:34`, `:113` and `:191` call Soleur an "AI organization", and `:26` sends engineering-only buyers to Cursor (#14001).
  - **Blog twin** (`plugins/soleur/docs/blog/2026-03-19-soleur-vs-cursor.md`, linked from `:106`): prices "as of March 2026" (`:65-71`), and `:27` and `:95` name Claude Code as the only tool Soleur runs in.
- **Soleur vs. Devin** (`plugins/soleur/docs/pages/compare-soleur-vs-devin.njk`).
  - **Undated price:** the 20 dollars per month figure (`:4`, `:32`, `:83`, `:96`, `:117`, `:183`) has no as-of date. Re-verify it, or remove it and the price-cut section (`:30-32`).
  - **Self-contradiction:** `:74` says "runs in your Claude Code environment", but `:38` lists several other supported tools. Fixable without web access.
  - **Old positioning:** `:18`, `:26`, `:38` and `:113` call Soleur an "AI organization" (#14001).
  - **Blog twin** (`plugins/soleur/docs/blog/2026-04-21-soleur-vs-devin.md`): undated $20/month price throughout, and it counts nine departments (`:5`, `:38`) but eight in its FAQ (`:133`).

_Flagged: 2027-01-01. Sources: the four page files above, competitive-intelligence.md (2027-01-01), audits/soleur-ai/2026-12-28-aeo-audit.md, audits/soleur-ai/2026-12-28-content-plan.md. Current GitHub status of the cited issues was not checked._

---

## Auto-Discovered Topics

Topics discovered via growth planning when the queue was exhausted. Since Wave 2b (Ref #13980) the growth-plan fallback targets AI Engineering Department content for non-technical founders who already run a SaaS.

| Topic | Keywords | Source | Generated Date |
|-------|----------|--------|----------------|
| How to Run Every Business Department with AI Agents: A Solo Founder's Playbook | how to run company with AI agents, AI agents for every department, solo founder AI agents, delegate to AI agents, AI organization platform, context engineering solo founder | growth plan (auto-discovered) | 2026-05-14 |
