---
last_updated: 2026-12-09
last_reviewed: 2026-06-08
review_cadence: weekly
owner: CMO
depends_on:
  - knowledge-base/marketing/brand-guide.md
  - knowledge-base/marketing/marketing-strategy.md
  - knowledge-base/product/competitive-intelligence.md
  - knowledge-base/marketing/audits/soleur-ai/2026-03-17-content-plan.md
  - knowledge-base/marketing/audits/soleur-ai/2026-03-17-content-audit.md
  - knowledge-base/marketing/audits/soleur-ai/2026-03-17-aeo-audit.md
  - knowledge-base/marketing/audits/soleur-ai/2026-03-17-seo-audit.md
---

# Soleur Content Strategy

## Purpose

This document defines what content Soleur needs, why, in what order, and how it connects to the marketing strategy. It synthesizes findings from the content audit (2026-03-17), AEO audit (2026-03-17), SEO audit (2026-03-17), keyword research (2026-03-17), and competitive intelligence (2026-03-12).

> **[2026-03-22 Business Validation Review]** The delivery pivot (users reject CLI/plugin, want web/mobile) has three implications for content strategy: (1) Content targeting "Claude Code plugin" users as the primary audience must broaden to "solo founders using AI tools" -- the beachhead is the problem, not the tool. (2) Pillar 3 keyword "Claude Code plugins" is still valid for SEO capture but is no longer the primary ICP entry point. (3) The "Built with Soleur" case study angle strengthens -- showing Soleur building itself demonstrates the product regardless of delivery surface. No content gaps are invalidated; several gain urgency (Gap 5 Polsia comparison becomes delivery-parity, Gap 9 price justification must account for platform costs).

---

## Content Gap Analysis

Twelve content gaps block Soleur's organic discovery and category authority. Ranked by strategic impact. Gaps marked `[COMPLETED]` are addressed; their history is preserved for institutional context.

> **[2026-06-08 Cascade from full six-tier CI scan]** Two net-new content gaps and one reframing surfaced (detail in Gaps 13–14 below; Gap 5 reframed from single-rival to autonomous-CaaS-pack). Summary of the competitive shifts driving them: (1) **Tier 0 repriced to metered/credit billing in one window** — Copilot "AI Credits" (June 1) drew 10–50x agentic-bill backlash; Codex promo expiry; Notion credits. Opens a "predictable pricing + you own your memory" content angle. (2) **The skills-library rival `alirezarezvani/claude-skills` grew to 337 skills / 5,200+ stars / 12+ tools** — Soleur's "more agents/skills" proof point is no longer defensible; content must pivot to **workflow depth** (per brand-guide.md: emphasize what happens *between* the agents). (3) **Notion paywalled Custom Agents to Business/Enterprise (May 4)** — evicts the free/Plus solo-founder long tail, Soleur's exact ICP: a targeted acquisition-content opportunity.

> **[2026-12-01 Cascade from Tier 0/3 CI scan, no external research]** (1) **Competitor figures in this document are stale.** No competitor fact was re-verified this scan; all Tier 0/3 external figures (pricing, funding, stars, ARR, skill counts, e.g. Gaps 5, 8, 13, 14) date from 2026-06-08 to 2026-07-22, more than 5 months old. Re-verify any figure against the source before new content cites it; do not publish them as current. (2) **Distribution is no longer single-environment.** Repo evidence (`plugins/soleur/lib/harness.ts`): Soleur ships to seven harnesses (`claude`, `grok`, `codex`, `devin`, `cursor`, `opencode`, `antigravity`). Public copy names five: Claude Code, Grok Build, Codex, Devin CLI, OpenCode. Cursor is partial ("Slice 1 does not detect this harness"), so make no public Cursor or Antigravity claims yet. This supersedes the CI report's "Anthropic lock-in" and "single-environment distribution" reads; no text in this document frames either as a gap. Tier 0 platforms (Codex, Cursor, Cognition/Devin) are now distribution hosts as well as competitors; comparison content should say so. See Gap 18.

> **[2026-11-01 Downstream-sync cascade (no new web facts)]** The 2026-11-01 scheduled CI scan could not do web research (web tools blocked), so this cascade only syncs content strategy with the entries the CI index gained after the 2026-06-08 cascade. **Every competitor fact cited below is dated to its own intake and was NOT re-verified on 2026-11-01.** Intake dates: Cofounder 2026-06-14, claims source-verified 2026-07-22; Multica 2026-07-04; sota-scan 2026-07-04; Omnigent 2026-09-11; mattpocock/skills 2026-09-18, reconciled 2026-09-23; Sutra 2026-10-06; HumanLayer 2026-10-24. Any public piece that names a competitor must re-verify every claim against the competitor's own primary pages at draft time (via `soleur:marketing:fact-checker`). It must never cite the CI shards: they are all `publishable: internal`. Outcome of the gap analysis:
>
> | Competitor (tier, intake) | Content verdict | Where |
> |---|---|---|
> | **Cofounder** (T3, 2026-06-14 / 07-22): closest product match | **Critical. New Gap 19.** Its HITL approval gates, broad department coverage and ownership graduation cancel out three contrasts Soleur's content currently leans on. The durable contrast narrows to: **verbatim, git-tracked KB + named-artifact lifecycle (explicit review + compound stages) + founder-owned repos / local-first.** | Gap 19; adjusts Gaps 1, 5, 14 |
> | **Multica** (T3, 2026-07-04), **HumanLayer** (T3, 2026-10-24) | **Low. New Gap 20: no dedicated content.** Both serve the opposite ICP (engineering-team agent operations, zero business-domain agents). No comparison pages and no keyword targeting. Their only content implication is already served by the Pillar 2 agent-operator lane. | Gap 20 |
> | **Omnigent** (T4, 2026-09-11) | **None.** Watch-only. Do **not** publish any "runs on / compatible with / supports Omnigent" claim (CI row prohibition). | n/a |
> | **Sutra** (T3, 2026-10-06), **internal-only** | **None. No public content.** No comparison page (CLO verifiability risk; little SEO value). Any UX-donor ideas go through its brainstorm. They are never content that cites Sutra. | n/a |
> | **mattpocock/skills**, **MerlijnW70/sota-scan** (T1) | **None competitively.** Both are methodology donors with a different ICP or a single-purpose skill. Keep crediting adapted mechanics inline, as the published "Parked or Forgotten?" post already does for mattpocock/skills wayfinder. No comparison or listicle targeting. | n/a |

### Gap 18: "Same Company Memory in Whichever Agent You Use" (High) [NEW 2026-12-01]

**What is missing:** No content states that the same company memory and lifecycle (brainstorm, plan, work, review, compound) runs in whichever coding agent a founder already uses, and that the knowledge base stays in their repo when they switch agents. The OpenCode sovereignty post (Pillar 2) covers one harness; nothing covers the five publicly named harnesses together.

**Why it matters:** Extends the "you own your memory" angle in Gaps 13 and 14 and answers the "I already use Codex / Devin / Grok Build" objection without a rival-by-rival comparison. Caveat for the writer: name only the five public harnesses; do not claim Cursor or Antigravity support; do not cite competitor pricing without re-verification.

**Content needed:**

- Founder-problem blog post (General register per the brand guide's Blog note): "Switch AI Coding Agents Without Losing Your Company's Memory" -- the memory is plain files in your repo, so changing agents does not reset the team.
- One-line harness-agnostic proof point on existing comparison pages (Cursor, Cowork), added only after the Cursor harness state is no longer partial.

### Gap 19: The Narrowed Contrast vs. Cofounder: Verbatim Memory You Own, Decisions You Can Read (Critical) [NEW 2026-11-01]

**What is missing:** No content addresses the closest product match in the landscape. Per the CI index, which carries facts as of 2026-06-14 with the claims source-verified 2026-07-22, **Cofounder (cofounder.co, The General Intelligence Company of New York, USV-led $8.7M seed, Dec 2025)** matches Soleur on four points. (1) It has HITL approval gates ("nothing ships without your approval"). (2) It covers many company departments. (3) Pro and Team users can "graduate" and claim ownership of the GitHub/Supabase/Vercel projects it manages. (4) It has a three-tier memory with "sleep-time compute". Soleur's existing content leans on "founder-in-the-loop", "8 departments" and "no lock-in" as contrasts. Those still hold against Polsia and NanoCorp, but **they do not hold against Cofounder.** Nothing published explains what *is* different.

**The durable contrast (the only three claims content may lead with vs. Cofounder):**

1. **Verbatim, founder-readable memory in the founder's own repository.** Every decision is a plain file the founder can read word for word and diff, and it lives in a repo they own. The vendor describes Cofounder's memory as background inference that "reorganize[s] stored information between interactions" and calls its Core Memory "compact knowledge representations" (CI-recorded vendor wording). Public copy must **quote the vendor's own words** and must not characterize them: write "compact representations, reorganized between sessions", not "lossy". This follows Pillar 3's no-FUD rule.
2. **A named-artifact lifecycle with explicit review and compound stages.** Each stage (brainstorm → plan → work → review → compound) leaves a named document the founder can open. The contrast is with Cofounder's "Flows" (reusable one-time setups and ongoing operations along a milestone roadmap). Describe Flows neutrally. Do not claim that Flows lack review.
3. **Owned from day one, not graduated later.** Soleur creates repos in the founder's own GitHub organization from the start, so no ownership handover is ever needed (CI: "structurally *ahead*"). The local-first / runs-in-your-own-environment angle carries a caveat from business-validation.md: founders want a visual UI, so "local" is a liability as much as a moat. **Frame it as ownership ("your files, your repository"), not as "runs on your laptop".**

**Claims content must NOT make (carry these qualifiers):**

- Do not present "founder-in-the-loop", "covers every department" or "no lock-in" as Soleur-only differentiators in any piece that names or implies Cofounder.
- **Do not state "Cofounder has no revenue share" as vendor policy.** The CI grading marks it **INFERRED** (the pricing page shows usage-based pricing and no revenue share, but that is not verbatim vendor copy). Polsia/NanoCorp's ~20% revenue cut is a two-player pattern, not a field-wide one. So "You Keep 100%" (Gap 5) is a contrast against those two, not against the whole field.
- **Do not cite a department count for Cofounder.** The CI record has two groupings of the same product: 11 functional areas on the landing page versus "8 departments including legal" elsewhere. The CI marks this unreconciled.
- **Pricing is as of 2026-07-22 and not re-verified:** 7-day trial ($10 included usage) / Pro $20/mo / Team $50/mo "coming soon". The CI lists Team's launch status as an open item for the next unblocked scan, so re-check it before citing.
- **Do not imply Soleur consolidates memory automatically between sessions.** Background KB consolidation is a filed gap (#5292), not a shipped feature.
- **Sequencing:** the Tier-3 positioning rewrite (#6827, deferred) must start from the CI's Cofounder source-verified split. Comparison copy follows that rewrite and must not run ahead of it.

**Content needed:**

| Piece | Type | Priority | Founder sentence / angle | Target query (intent) | Notes |
|---|---|---|---|---|---|
| "Can You Read What Your AI Team Remembers?" | Founder-problem blog (General register, no competitor named) | **P1** | A solo founder whose AI tools "remember" their business cannot see or check what was kept, or what changed. After reading, they can ask any AI product three questions: can I read it word for word, does it live somewhere I own, can I see what changed and why? | "AI that remembers my business", "where does my AI store my company data" (informational). Volumes unverified: no web research this run. | Searchable. Ships independently of #6827 because it names no competitor. Cross-link the P1 sovereignty post ("What Happens to Your Business When Your AI Provider Changes the Rules?") and the Gap 1 compounding pillar. Proof only from checkable sources. No engineering metrics (Blog note). |
| "Soleur vs Cofounder (cofounder.co)" | Comparison page | **P1, gated** | Two founder-approved AI companies: what differs once both ask for your approval. | "Soleur vs Cofounder", "cofounder.co alternative" (commercial) | **Gates:** (a) the #6827 rewrite has landed; (b) a fact-checker pass against cofounder.co, cofounder.co/pricing and the GIC memory post on the draft date. **SEO risk:** "Cofounder" is a generic word, so a bare "Cofounder alternative" collides with human co-founder search intent. Always disambiguate with "cofounder.co" in the title, meta and H1. Acknowledge Cofounder's strengths first (approval gates, breadth, ownership graduation, funding). Lead with the three durable contrasts. FAQ JSON-LD. |
| Refresh the "It's Not the Number of Agents" piece (Gap 14) | Position piece (existing gap) | P1 (existing) | Add the "decisions you can open" framing: each lifecycle stage leaves a readable document. | — | Folds the lifecycle contrast into the existing Gap 14 piece. Do not create a duplicate piece. |
| Shareable: "The Three Questions to Ask Before an AI Runs Any Part of Your Company" | Checklist / social thread | P2 | Novelty and utility play built from the P1 post's three questions. | — (shareable, not searchable) | X thread, Bluesky, LinkedIn Personal. Names no competitor. |

**Scoring (1-5; customer impact / content-market fit / search potential / resource cost, higher = cheaper):** founder-problem post 5/5/3/4 = **17**; Cofounder comparison 4/4/3/3 = **14**, held behind its gates; shareable checklist 4/5/1/5 = **15**. Search-potential scores are judgment calls because no keyword volumes could be fetched this run.

### Gap 20: Engineering-Team Agent-Ops (Multica, HumanLayer): Assessed, Low Priority, No Dedicated Content [NEW 2026-11-01]

**Assessment:** Both are opposite-ICP per the CI index. **Multica** (2026-07-04 intake, ~39k stars) is an open-source "managed agents platform" with a Linear-style board where agents are teammates. It targets engineering teams and ships **zero business-domain agents**. **HumanLayer / "Riptide"** (2026-10-24 intake, 12,344 stars) is a multiplayer control plane for coding-agent sessions, sold to engineering leaders, and it is deliberately human-gated. The CI reads it as about 20-30% overlap: "control plane vs. factory floor". Neither competes for the non-technical solo founder, so comparison pages would target the wrong buyer. Under the brand guide's Blog note, their developer queries ("managed agents platform", "agent control plane", "coding agent sessions") are off-limits for new blog posts anyway.

**Content implications (low, P3 at most):**

- **No comparison pages, no keyword targeting, and no named mentions in founder-facing posts.** Revisit only if either one ships business-domain agents or names solo founders as its ICP.
- The CI's HumanLayer audit says the gap there is **narrative + packaging, not capability**: HumanLayer out-publishes Soleur for the engineering audience (~5M content views, marketing figure per the CI index, unverified). This is already served by the Pillar 2 agent-operator / methodology lane (the post-mortem and verification-arc pieces). Specifically: autonomy that runs from issue to merged PR to verified deploy, plus the enforcement corpus. **No new pieces.** Keep that lane's cadence, and keep its HN slot for technical write-ups.
- Multica's primitives (Autopilot, severity Inbox, visible agent teammates) are product-design inputs, not content. If Soleur ships them, announce them as Soleur features through the normal ship → CMO gate path, without referencing Multica.

### Gap 13: "Predictable Pricing in a Metered-Billing World" (High) [NEW 2026-06-08]

**What is missing:** No content positions Soleur's flat, predictable, git-native cost model against the Tier 0 metered-billing shift. GitHub Copilot's move to usage-based "AI Credits" (June 1) removed model fallback and drove 10–50x agentic-bill increases with public backlash; Codex, Cursor, and Notion are all on credits/token billing.

**Why it matters:** "Agentic billing is painful" is now a felt, searched grievance. A founder burned by a surprise Copilot bill is primed for a predictable-pricing story. Caveat for the writer: lead with **predictability + ownership ("your memory lives in your git repo")**, NOT "cheaper" — Soleur's own hosted COGS lives in the same metered-compute reality. Coordinate with pricing-strategy.md (2026-06-08).

**Content needed:**

- Blog post: "Why Your AI Coding Bill Just Jumped 10x — and What Predictable Agentic Pricing Looks Like"
- Angle woven into the pricing page when it ships: flat $49, you keep 100%, no metered surprises.

### Gap 14: "Workflow Depth, Not Agent Count" Proof Pivot (Critical) [NEW 2026-06-08]

**What is missing:** Soleur's marketing proof leans on counts ("60+ agents, 60+ skills"). The plugin-layer rival `alirezarezvani/claude-skills` now claims 337 skills / 30+ agents / 12+ tools — explicitly more, in more environments. The count race is lost; no content yet makes the **lifecycle-depth** argument the headline.

**Why it matters:** Per brand-guide.md (Priority recommendation echoed in the 2026-06-08 CI scan), Soleur's durable moat is the brainstorm → plan → work → review → compound lifecycle with named per-stage artifacts and enforced handoffs — what happens *between* the agents — plus the git-tracked KB. Content must shift the proof point from quantity to choreography.

**Content needed:**

- Pillar/position piece: "It's Not the Number of Agents. It's What Happens Between Them." (stage-gated lifecycle, artifact handoffs, compounding memory)
- "Built with Soleur" case study framed around lifecycle stages, not agent headcount.
- Refresh proof points across existing pages from "60+ agents" toward "the stage-gated company lifecycle" (coordinate with brand-guide.md numbers-as-soft-floors rule).

**[2026-11-01 adjustment]** This gap now also carries the lifecycle half of the Cofounder contrast (Gap 19). The contrast is named, readable artifacts per stage, with explicit review and compound stages, set against Cofounder's "Flows" (describe Flows neutrally). Breadth is no longer a contrast at Tier 3. Tier 1 is unchanged: mattpocock/skills and sota-scan are methodology donors, not count rivals, so alirezarezvani remains the only count-race reference.

### Gap 15: Token-Economics / Cost-Architecture Lane (High) [NEW 2026-06-10]

Zero existing content on model-tier economics despite BYOK cost being a live buyer objection. PR #5096 (model-tier optimization, closes #3791) supplies the story: judgment on the best model, busywork on the cheapest, never-downgrade enforced by CI; ~65-80% token savings per fan-out run for BYOK users.

- **Pipeline:** ship tweet + Discord with-merge; blog "Pay 10x Only for Judgment" at merge+2-5 days (slot via campaign-calendar); social-distribute with blog.
- **Tracking:** #5115 (content brief, ship Phase 5.5 CMO gate).

### Gap 16: Plain-Language Consent for Agent Approvals (Medium) [NEW 2026-11-03]

No content on how a founder is asked to approve what an AI agent does for them. PR #12012 (CLI approval card, PR-A of #12011) supplies the design principle: consequence first, whole-word yes/no/changes with no default, two fixed messages, a label-only audit trail. The web slices of #12011 are unbuilt, so nothing is announced until they ship.

- **Pipeline:** no with-merge distribution; one combined blog post plus feature-tweet thread after the web legal-acceptance slice ships (HN Tue-Thu).
- **Tracking:** #12039 (content brief, ship Phase 5.5 CMO gate, disposition schedule).

### Gap 17: Local Private Semantic Memory (Medium) [UPDATED 2026-12-09]

Stage 2 (`#13310`, `ADR-337`, building on Stage 1 PR `#13281`) ships user-facing CLI `kb-search --semantic`, bounded phase-boundary recall hooks, and atomic register-strict copy qualification over 3,398 Markdown learnings (`R@5(heavy) = 0.8667`, `33.1 ms` p50, `87 MiB` SQLite, `$0/mo`). Stage 3 (`#13311`, PR `#13450` + post-soak `#13632` + Layer 6 canary `#13644`) passed its 72h OOM soak (`#13455`, `#1715`, `#12525` closed 2026-12-06); `#13364`, `#13365`, `#13366` closed and PR `#13716` merged Stage 3 legal notices on 2026-12-08, bringing Stage 3 hosted semantic memory live across hosted workspaces.

- **Pipeline:** Stage 2 CLI announcement (`channels: x, bluesky`, published 2026-12-08 at `distribution-content/2026-12-02-kb-semantic-stage2-cli-and-recall.md`; Hacker News link to `ADR-337`); Beat 1 benchmark pillar (General founder register per `brand-guide.md` → `### Blog`: Founder Blog post `plugins/soleur/docs/blog/2026-12-07-company-notes-disappear-when-you-rephrase.md`, automated `discord, x, bluesky, linkedin-personal` scheduled 2026-12-10 plus manual IndieHackers/Reddit/HN-ADR at `distribution-content/2026-12-07-company-notes-disappear-when-you-rephrase.md`) fact-refreshed 2026-12-09 to reflect live Stage 3 GA hosted status; Beat 2 hosted launch announcement (Founder Blog post `plugins/soleur/docs/blog/2026-12-09-ai-team-remembers-company-decisions-by-meaning.md` published 2026-12-09, automated `discord, x, linkedin-personal` scheduled 2026-12-11 at `distribution-content/2026-12-08-kb-semantic-stage3-hosted-ga.md`) operator-approved 2026-12-09.
- **Tracking:** `#13310` (Stage 2), `#13311` / `#4199` (Beat 1), PR `#13716` / `#13750` (Beat 2) (ship Phase 5.5 CMO gate, disposition `schedule`).

### Gap 1: Cross-Domain Compounding Narrative (Critical) [UPDATED 2026-03-20]

**What is missing:** The "Why Most Agentic Engineering Tools Plateau" blog post (SAP 4.8/5.0) partially addresses this gap by explaining compound knowledge. However, no dedicated article exists that explains the compounding knowledge base as Soleur's core differentiator in depth. The homepage mentions "knowledge compounds" as a tagline but never elaborates.

**[2026-11-01 adjustment]** Memory alone is no longer the differentiator. Cofounder's three-tier memory with "sleep-time compute" (CI intake 2026-06-14, verified 2026-07-22, not re-verified) and Tanka's open-sourced EverMemOS both make "AI that remembers" table stakes. The pillar article must lead with **what kind** of memory: verbatim, founder-readable, diffable, and in the founder's own repository, connected across departments by the lifecycle. Gap 19's founder-problem post is the entry point, and this pillar is its hub.

**Why it matters:** Tanka explicitly claims "memory compounding" as their moat. Anthropic will eventually add persistence to Cowork. The first platform to own this narrative in public content establishes the standard. That platform should be Soleur, which built the architecture.

**Content needed:**

- Pillar article: "What Is Knowledge Compounding in AI Development?"
- Homepage section expansion explaining the knowledge flow (brand guide informs marketing, competitive analysis shapes pricing, legal audit references privacy policy)
- "Built with Soleur" case study demonstrating compounding over 420+ PRs

### Gap 2: CaaS Category Definition (Critical) [COMPLETED 2026-03-10]

**Status:** Published as "What Is Company-as-a-Service?" (promoted 2026-04-21 from `/blog/what-is-company-as-a-service/` to `/company-as-a-service/`; 301 via pageRedirects). SAP score 5.0/5.0 (best on site). FAQ JSON-LD present. 10+ external citations (BLS, TechCrunch, CNBC, VentureBeat, Inc.com, Fortune). Internal linking from homepage badge active.

**Original gap:** Soleur coined "Company-as-a-Service" and used it as a tagline but had no page defining the term. Zero competition for this exact term made category creation the highest-leverage content play.

**Content delivered:**

- ~~Pillar article: "What Is Company-as-a-Service?"~~ Published
- ~~FAQ schema on the article~~ FAQPage JSON-LD with 5 questions
- ~~Internal linking from homepage badge~~ Active

### Gap 3: IDE Positioning (High) [UPDATED 2026-03-20] **[2026-03-22: REFRAME]**

**What is missing:** Three comparison articles now address the "and" positioning directly: Soleur vs. Cowork (2026-03-16), Soleur vs. Cursor (2026-03-19), Soleur vs. Notion Custom Agents (2026-03-17). The remaining gap is a standalone position paper articulating why an agent platform is fundamentally different from an AI organization -- the conceptual argument, not a product comparison.

**Why it matters:** Individual comparisons address specific competitors. The position paper captures the category-level argument that applies to all competitors and emerging entrants. **[2026-03-22]** The "IDE Positioning" label is now misleading -- Soleur's delivery surface is shifting from IDE to web platform. The position paper should frame the distinction as "agent platform vs. AI organization" without anchoring to any specific delivery surface. Existing comparison articles remain valid -- they compare capabilities, not form factors.

**Content remaining:**

- ~~Comparison article: "Soleur vs. Alternatives"~~ Addressed by 3 individual comparisons
- ~~Individual comparison pages (Cowork, Cursor, Notion)~~ All published
- Position paper: "Agent Platform vs. AI Organization" (audit P2 priority)

### Gap 4: Engineering-in-Context Value Proposition (High) [UPDATED 2026-03-29]

**What is missing:** "Why Most Agentic Engineering Tools Plateau" (SAP 4.8/5.0) partially covers this gap by explaining compound knowledge and the brainstorm-plan-implement-review-compound lifecycle. The remaining gap is a dedicated article targeting the trending search query "vibe coding vs agentic engineering" (audit P2-1, score 18/20) -- the highest-priority new content identified by the 2026-03-17 growth audit.

**What is covered:** The repo connection feature (PR #1257) makes the engineering-in-context value proposition concrete. Two content pieces published:

- Product update: "Your AI Team Now Works From Your Actual Codebase" -- announces repo connection, explains compound knowledge in practice
- Technical deep-dive: "Credential Helper Isolation: Secure Git Auth in Sandboxed Environments" -- targets developer/security audience

**Why it matters:** "Agentic engineering" is now mainstream (IBM, The New Stack, Addy Osmani all publishing). "Vibe coding vs agentic engineering" is a trending comparison query. No authoritative comparison exists that positions Soleur.

**Content remaining:**

- ~~Pillar article: "Agentic Engineering: Beyond Vibe Coding"~~ Renamed to "Vibe Coding vs Agentic Engineering: What Solo Founders Need to Know" to better target search query
- Connection to Every.to's compound engineering methodology
- Comparison table: vibe coding vs. agentic engineering vs. compound engineering

### Gap 5: Autopilot vs. Decision-Maker Positioning Against the Autonomous-CaaS Pack (Critical) [NEW 2026-03-09, UPDATED 2026-06-08]

**What is missing:** The autonomy-vs-founder-in-the-loop position paper is still unwritten, and the field has grown from one rival to a pack. **[2026-06-08 cascade update]** Polsia **raised $30M at a $250M valuation** (May 2026) — venture-validated, not the "$450K / shrinking" read of the prior scan; all ARR claims remain unverified/contradictory (~$10M vs ~$689K). **NanoCorp** (`nanocorp.so`, Phospho/YC) is now a second autonomous-CaaS rival with the same "make money while you sleep" pitch (note: its ads product is "Coming Soon," not live; ARR claims contradictory). The "Soleur vs Polsia" page exists (published 2026-03-26) but needs a figures refresh; a "Soleur vs NanoCorp" page does not exist.

**Why it matters:** The CaaS market thesis is now aggressively validated AND funded. Solo founders evaluating these platforms need content that frames the trade-off clearly. The shared vulnerability across the pack — fully autonomous black-box operation plus a ~20% revenue cut — is exactly Soleur's wedge (founder-in-the-loop, you keep 100%, git-owned memory). Without this content, the "AI runs your company while you sleep" narrative goes unchallenged across multiple rivals.

**Content needed:**

- Pillar article: "Autopilot vs. Decision-Maker: Two Models for AI Company Operation"
- Comparison page: "Soleur vs. Polsia" — published 2026-03-26; **refresh figures** (remove any "shrinking/$450K" framing; Polsia raised $30M @ $250M, ARR unverified).
- Comparison page: **"Soleur vs. NanoCorp"** (new) — founder-in-the-loop + 8 domains vs. narrow autonomous GTM engine; flag ads as "Coming Soon" and ARR as unverified.
- Blog post: "Why Human Judgment Compounds Better Than Full Autonomy"
- Blog/positioning angle: **"You Keep 100%"** — the ~20% revenue-cut shared by Polsia and NanoCorp vs. Soleur's flat pricing and git-owned memory.

**[2026-11-01 scope note]** The autopilot-vs-decision-maker frame works against the autonomous pack (Polsia, NanoCorp). It does **not** work against Cofounder, which also gates binding actions behind founder approval. Pieces under this gap must name their comparison set, and must not imply that founder-in-the-loop or "you keep 100%" is unique across Tier 3; see Gap 19 for the narrowed contrast. Polsia and NanoCorp figures remain as of the 2026-06-08 scan: unverified, contradictory, and not re-verified 2026-11-01.

### Gap 6: Cursor Agent Platform Positioning (Critical) [COMPLETED 2026-03-19]

**Status:** Published as "Soleur vs Cursor (2026): Full AI Organization vs Code-Only Assistant" (`/blog/2026-03-19-soleur-vs-cursor/`). Addresses Automations, Marketplace, and the engineering-platform vs. company-platform distinction.

**Original gap:** Cursor shipped Automations (March 5, 2026) with always-on agents and 30+ marketplace plugins. The "I already use Cursor" objection needed an answer that acknowledged Cursor's expanded surface.

**Content delivered:**

- ~~Updated comparison page: "Soleur vs. Cursor"~~ Published 2026-03-19
- Blog post: "Why an Agent Platform Is Not an AI Organization" -- folded into Gap 3 remaining work
- ~~Update to IDE Positioning gap (Gap 3)~~ Done (Gap 3 updated 2026-03-20)

### Gap 7: Microsoft Copilot Cowork + Anthropic Partnership Narrative (Medium) [NEW 2026-03-12, UPDATED 2026-03-20]

**What is missing:** Microsoft launched Copilot Cowork (March 9, 2026) powered by Anthropic Claude, bringing agentic task execution into Outlook, Teams, and Excel as part of a new E7 Frontier Suite. This extends Anthropic's technology into the 400M+ Microsoft 365 user base. No content addresses this development or frames Soleur's positioning relative to the enterprise-targeted normalization of agentic business automation.

**Why it matters:** Even though Copilot Cowork targets enterprises (not solo founders), it validates and commoditizes the "agentic business automation" category at massive scale. Founders will increasingly expect AI to handle business tasks autonomously. The content opportunity is framing Soleur as the founder-controlled, local-first, open-source alternative to enterprise-locked cloud automation.

**Content needed:**

- Blog post: "Enterprise Agentic Automation vs. Founder-Controlled AI Organizations" (P3 -- deprioritized; the Cowork comparison article partially addresses the Anthropic partnership context)
- ~~Update to Cowork comparison page~~ Cowork comparison published 2026-03-16, includes partnership context

### Gap 8: Paperclip Orchestration Layer Differentiation (Medium) [NEW 2026-03-12]

**What is missing:** Paperclip (74,000+ GitHub stars verified 2026-07-20, MIT-licensed) provides open-source orchestration for zero-human companies: org charts, budgets, governance, heartbeat scheduling, multi-company support. It is infrastructure-layer and agent-runtime-agnostic (supports Claude, Cursor, Codex, etc.). The upcoming Clipmart feature (pre-built company templates) could lower the barrier to "zero-human company" creation. No content explains Soleur's relationship to Paperclip (complementary layers: orchestration vs. domain intelligence).

**Why it matters:** Developers discovering Paperclip will ask whether it replaces Soleur. The answer is no -- Paperclip provides the organizational scaffolding, Soleur provides the domain-specific agents, skills, and compounding knowledge. Articulating this complementary positioning could turn Paperclip's distribution into a channel for Soleur.

**Content needed:**

- Blog post: "Orchestration vs. Intelligence: How Paperclip and Soleur Complement Each Other"
- Potential integration documentation: using Soleur agents within Paperclip's org chart framework

### Gap 9: Price Justification Framework (Medium)

**What is missing:** When pricing launches, founders will compare the price to individual tools ($15-25/month for Cursor, Devin, Windsurf). No content frames the cost against the replacement stack: brand agency ($5-15k), lawyer ($300-500/hour), marketing tools ($50-200/month), product management tools ($10-30/month), combined. Without this framing, the price appears to compete with coding tools rather than replacing an entire team.

**Why it matters:** Devin dropped from $500 to $20/month. The market expects AI coding tools to cost $15-25/month. Soleur's premium must be justified by non-engineering value.

**Content needed:**

- Blog post: "The Real Cost of Running a Solo Company" (cost analysis)
- Pricing page with replacement-stack framing when pricing launches
- Testimonials from validation participants on non-engineering domain value

### Gap 10: Listicle Presence (Critical) [NEW 2026-03-20]

**What is missing:** Soleur appears on **zero** third-party listicles for "best AI agents," "solo founder tools," or "AI agent platforms." This is the single largest discoverability gap identified by the 2026-03-17 growth audit (OS-1). 89% of site traffic is direct -- organic search discovery is near-zero.

**Why it matters:** Listicle presence drives both direct traffic and backlink authority. Competitors appear on multiple lists (Arahi, Lindy, Make). Without listicle presence, even perfect on-page SEO produces minimal traffic.

**Content needed:**

- Listicle outreach to: TLDL, Entrepreneur.com, Taskade, o-mega.ai, AIMultiple
- Product Hunt launch
- Hacker News submission strategy
- GitHub Awesome List submissions
- Create own listicle: "Best Claude Code Plugins for Solo Founders (2026)" to capture the SERP and include Soleur

### Gap 11: About/Founder Page (High) [NEW 2026-03-20]

**What is missing:** No About page exists. Blog posts credit "Jean Jikig" but link only to the homepage. Both the AEO audit (C5) and SEO audit (recommendation 9) flag this as a significant E-E-A-T gap. AI models assessing authority need founder credentials, social profiles, and operating company details.

**Why it matters:** Solo-founder positioning requires a visible, credible founder. Without an About page, the expertise signal caps how much trust content earns from both search engines and AI models.

**Content needed:**

- About/Founder page with credentials, social profiles (GitHub, X, LinkedIn, Bluesky), and operating company details (Jikigai, France)
- `SameAs` addition to Organization JSON-LD schema in `base.njk`

### Gap 12: External Citations on Non-Blog Pages (High) [NEW 2026-03-20]

**What is missing:** 12 of 15 pages have zero external citations. The AEO audit (C1) identified a stark binary split: blog pillar content is citation-rich (5.0/5.0), everything else has none (1.0/5.0). Catalog pages (Agents, Skills, Vision, Community, Getting Started) contain no authoritative external references.

**Why it matters:** AI models weight source citations heavily for citability (+30-40% per Princeton GEO research). Pages without citations are functionally invisible to AI engines regardless of their content quality.

**Content needed:**

- Add 1-2 authoritative external citations per catalog page (Agents, Skills, Vision, Getting Started, Community)
- Add definition paragraphs with citations to Agents page ("Agentic engineering is...") and Skills page ("In Soleur, a skill is...")

### Gap 13: Command Center Launch Narrative (Critical) [NEW 2026-03-27]

**What is missing:** The web platform shipped a fundamental UX paradigm shift: from "choose a department leader" (8-card grid) to "command center" (auto-routed multi-leader chat). Alongside this, 20 Architecture Decision Records and C4 diagrams were captured. No content announces this shift, explains the product design thinking, or documents the technical architecture. The homepage, meta tags, and all marketing copy still reference the old "choose a domain leader" interaction model.

**Why it matters:** The "command center" framing is Soleur's strongest positioning upgrade to date. "Experts come to you" is more visceral than "visit separate offices." No competitor auto-routes to the right expert based on conversation context. The paradigm shift itself is content-worthy.

**Content needed:**

- Blog post: "From Department Offices to Command Center" (narrative, build-in-public) -- explains why the UX changed, what the founder gains, how auto-routing works. Hero content for the launch announcement.
- Blog post: "One Chat, 8 Departments: How We Built Domain Routing with Claude Haiku" (technical deep-dive) -- assessment questions as classification, multi-leader streaming architecture, Map-based stream multiplexing. Targets developer audience.
- Blog post: "Why We Wrote 20 Architecture Decision Records for an AI Platform" (thought leadership) -- positions Soleur as engineering-serious. The "Cost Impacts" section in the ADR template is a differentiator.
- Distribution: X thread + LinkedIn + Discord announcement linking to the narrative blog post.
- Website copy updates: dashboard, meta tags, brand guide (critical tier completed in PR).

---

## Content Pillars

All content maps to one of four pillars. Each pillar targets a specific audience segment and search intent.

> **[2026-09-25, #8774]** New blog posts in every pillar follow brand-guide `### Blog`: they are written for non-technical founders and target the words a founder types when they have the problem. The developer-query keywords listed under Pillars 2 and 3 ("agentic engineering", "Claude Code plugins") now apply to GitHub and docs content, not to new blog posts; a planned post built on one of them is re-angled to the founder problem underneath it. Pillar audiences below are unchanged for non-blog channels.

### Pillar 1: Category Definition

**Audience:** Founders and thought leaders exploring the future of work and AI organizations.
**Search intent:** Informational.
**Keywords:** company as a service, CaaS platform, agentic company, full-stack AI organization, agentic era.
**Voice:** Maximum ambition, declarative. Brand guide "Marketing / Hero" tone.

| Piece | Type | Words | Priority | Status |
|-------|------|-------|----------|--------|
| What Is Company-as-a-Service? | Pillar explainer | 2,500-3,000 | P1 | **PUBLISHED** (SAP 5.0/5.0) |
| One-Person Billion-Dollar Company: The Complete Guide | Thought leadership | 2,500-3,500 | P2 | Month 2 |
| Autopilot vs. Decision-Maker: Two Models for AI Company Operation | Position paper | 2,000-2,500 | P2 | Month 2 |
| Company-as-a-Service vs SaaS: How CaaS Changes Everything | Comparison | 2,000-2,500 | P3 | Month 3 |
| The Agentic Company Glossary | Reference | 2,000-3,000 | P3 | Month 3+ |

### Pillar 2: Methodology

**Audience:** Technical builders looking for structured AI development workflows.
**Search intent:** Informational.
**Keywords:** agentic engineering, compound engineering, vibe coding vs agentic engineering, AI coding workflow, knowledge compounding.
**Voice:** Confident, concrete. Brand guide "Product announcements" tone.

| Piece | Type | Words | Priority | Status |
|-------|------|-------|----------|--------|
| Why Most Agentic Engineering Tools Plateau | Pillar explainer | ~3,000 | P1 | **PUBLISHED** (SAP 4.8/5.0). Partially addresses Gaps 1 and 4. |
| How We Used AI-Generated Personas to Improve Interview Questions by 93% | Methodology | 2,000-3,000 | P1 | Month 1 (Mar 27-Apr 2). Issue #1176. Source: synthetic research sprint. Angle: practitioner methodology, not product demo. Hook: 52%→93% rich response rate over 3 rounds. New content type for Pillar 2 (research methodology). |
| Vibe Coding vs Agentic Engineering: What Solo Founders Need to Know | Comparison | 2,000-2,500 | P1 | Month 1. Renamed from "Agentic Engineering: Beyond Vibe Coding" to target search query. Audit P2-1, score 18/20. |
| Knowledge Compounding in AI Development | Concept explainer | 1,500-2,000 | P2 | Month 2-3. Addresses Gap 1. |
| The First Property Test We Wrote Found a Real Bug | Methodology | 1,500-2,000 | P3 | Brief issue #10636 (filed by ship Phase 5.5 CMO gate at PR #10624). Source: ADR-293 + three PBT learnings. Angle: example tests sample the cases you remember; properties find the one you don't — first fast-check run caught a real `normalizeRepoUrl` idempotence defect plus SQL-twin drift (#10633) and two fail-open oracle-extraction surfaces. |
| Compound Engineering: How Every Project Makes the Next One Easier | Concept explainer | 1,500-2,000 | P3 | Month 3+. Audit P3-4. |
| One Chat, 8 Departments: How We Built Domain Routing with Claude Haiku | Technical deep-dive | 2,000-2,500 | P1 | Month 1. Gap 13. Multi-leader streaming, assessment question classification, Map-based multiplexing. |
| Why We Wrote 20 Architecture Decision Records for an AI Platform | Thought leadership | 1,500-2,000 | P2 | Month 2. Gap 13. ADR template with Cost Impacts, C4 diagrams, architecture-as-code skill. |
| 53 Issues in 3 Days: When Agentic Code Review Defaults Compound Silently | Post-mortem / case study | 1,500-2,000 | P1 | Month 2 (scheduled after PR #2375 bakes 3-5 days). Issue #2399. Hook: "Our code-review agents filed 53 GitHub issues in 3 days. The bug wasn't the agents — it was one default in our skill definitions." Lesson: audit the defaults, not the agents. Target channels: blog primary, X/Twitter thread, HN submission Tue-Thu. |
| When Plan-Time Review Misses What Run-Time Review Catches: A One-Time-Schedule Story | Post-mortem / case study | 1,500-2,000 | P2 | Month 2 (after PR #3067 bakes 5-7 days, dogfood completes). Issue #3108. Hook: "A 3-reviewer plan-time pass approved a one-time scheduling feature with 4 defenses. The 11-agent run-time review found a 5th defense was load-bearing — comment-mutability between authoring and fire." Lesson: `Brand-survival = single-user incident` requires `user-impact-reviewer` in the panel; "no inline prompts" and "runtime content integrity" are independent invariants. Companion: `soleur:schedule --once` ships the D1-D5 defense stack. Target channels: blog primary, X/Twitter thread, Discord, LinkedIn. |
| How We Let AI Agents Run Cron Jobs Without Letting Them Exfiltrate Secrets | Engineering deep-dive | 2,000-3,000 | P1 | Month 3 (after PR #5089 merges + postmerge green). Issue #5104. Hook: defense-in-depth for autonomous AI crons — PreToolUse containment hook + default-drop nftables egress allowlist + least-privilege tokens, each layer assuming the others fail. Honest-residuals angle (ADR-051 publishes the DNS-tunnel + CDN shared-IP residuals). Secondary thread: "5 AI Reviewers, 4 P1s, 1 Terraform Gotcha" (remote-exec set -e). Target channels: blog primary, HN direct submit Tue-Thu 14:00-16:00 UTC, X thread, LinkedIn Personal T+4-7d. |
| Our Waitlist Rejected Every Signup for 65 Hours — the Fix Was One API Field | Post-mortem / case study | 1,500-2,000 | P2 | Blog at PR #5153 merge +2-5 days (Gap 15 timing template); tweet + Discord with-merge. Hook: two stacked vendor-side causes; an AI agent diagnosed + recovered both via API archaeology — no SSH, no dashboard, no support ticket; the blocker was the email vendor's own anti-spam firewall risk-scoring our datacenter IP because we weren't forwarding the visitor's. Secondary lesson (agent-operator ICP): a prior agent session's stale "egress is blocked" diagnosis cost a day — cross-session diagnoses are timestamped hypotheses; re-probe live systems first. Sources: waitlist-buttondown post-mortem + 2026-06-11 integration-issues learning. Redactions: no newsletter ID, no subscriber counts. No FUD toward Buttondown (their firewall worked as documented). Target channels: blog primary → social-distribute, X thread via feature-tweet, Discord; HN optional Tue-Thu (don't burn a slot if #5104 is close). |
| Every Sentence My Runbook Inherited Was False When Measured | Post-mortem / case study | 1,500-2,000 | P2 | Blog at PR #8075 merge +5-7 days (no with-merge distribution). Issue #8100. Hook: two failure classes from one credential-hygiene PR — three sentences inherited from a vendor doc / sibling paragraph were each false when measured (Sentry does not auto-issue a token on save; `event:read` exposed no emails/IPs on 20/20 events; a Glossary note had already been corrected), and four guards written for the defect seen were blind to 4-5 further spellings each. Lesson: name the falsifying command before the sentence lands; fixture the grammar, not the instance. Agent-operator ICP; no product pitch. Source: `knowledge-base/project/learnings/2026-09-11-every-sentence-my-runbook-inherited-was-false-when-measured.md`. Redactions: no token values, no integration slug. Channels: blog; X thread (the four-guard table); HN Tue-Thu only if not adjacent to #5104. |
| Your AI Workflow Has a State Machine. Nobody Is Enforcing It. | Methodology post-mortem | 2,000-2,500 | P1 (rank above #2399, #3108) | Blog at PR #8301 merge +5-7 days AND >=14 days after #8100 publishes, whichever is later (no with-merge distribution). Issue #8326. Hook: a declared seven-stage lifecycle measured against 16 weeks of its own invocation log — 604 of 4,922 transitions undeclared, `plan -> ship` (skipping review) seven times, five of them invisible until a sub-skill hop stopped laundering them; prompt weight compounding 322 -> 430 KB in 36 days and why a raiseable budget is a changelog, not a ratchet; a 151 KB extraction sold at -37k tokens/invocation measured at +1 KB and recorded rather than reversed (ADR-229). Lesson: instrument the transitions, not just the incidents. Agent-operator ICP; no pitch beyond the script. Sources: ADR-229, `scripts/classify-workflow-transitions.sh`. Redactions: no session IDs, no raw log lines. Channels: blog; X thread (the classifier reading); HN Tue-Thu only if #8100 did not take the slot. Secondary tag: Gap 15. |
| Six Crash Sequences Passed Green Because My Test Modelled a Mount as a Symlink | Post-mortem / case study | 1,500-2,000 | P2 | Blog at #8295 AND #8296 CLOSED +5-7 days — never before the cutover is measured (the encryption claim is FALSE until then; PR #8248 merged inert). If the cutover rolls back, the piece still runs as a rollback story. Hook: an AI-built state machine to move the sole copy of every armed reminder off plaintext storage with no SSH and no inbound port, driven by one flag the host polls; the suite was fully green while six crash orderings would have lost the store, because the harness swapped a symlink where the kernel stacks mounts, and the mutation battery's fallback label counted a crash as a kill. Close on the measured cutover. Lesson: fixture the substrate, not the abstraction; a harness fallback label is an unmeasured claim. Agent-operator ICP; no product pitch. Source: `knowledge-base/project/learnings/2026-09-18-my-mutation-harness-counted-a-crash-as-a-kill-and-the-fixture-stacked-x-on-x.md`. Redactions: no volume IDs, no Doppler flag names, no host addresses, no reminder counts. Channels: blog; X thread via feature-tweet (the six-sequence table + the head/tail one-liner); HN third in queue behind #5104 / #8100. No new issue — trigger issues exist. |
| Nine AI Reviewers, One Host, Five Bugs None Could See | Post-mortem / case study | 1,500-2,000 | P2 | Blog at PR #8352 merge +5-7 days (one with-merge tweet via feature-tweet: the `FORCE_COLOR=1` line; no other with-merge distribution). Issue #8396. Hook: nine review seats on one Linux host converged on the same trap-ordering defect (five files emitted before the cleanup handler existed; next run 66, forever) and none saw GNU-only tools, discarded tool stderr, or a missing run lock — the coverage consult's one question ("which defect class is absent?") returned five verified environment-shape defects, closed in one commit; `FORCE_COLOR=1` turned a correct install into a rollback; a stateless stub left two failure arms deletable at 76/76 green; a subagent executing the skill prose found six unfollowable sentences nine readers passed. Lesson: cleanup-on-failure is a property of the window, not the arms; same-host panels share an environment-shape blind spot by construction. Agent-operator ICP; no product pitch. Source: `knowledge-base/project/learnings/2026-09-19-cleanup-on-failure-is-a-property-of-the-window-not-the-arms.md`. Redactions: no worktree paths, no incident-ledger rows. Channels: blog; X thread (the "found by asking" table); HN Tue-Thu only if #8100 / #8326 did not take the fortnight's slot. Secondary tag: Gap 14. |
| Parked or Forgotten? How to Tell Before It Costs You | Founder problem / method | 1,100-1,600 | P3 | Published 2026-09-25 at /blog/parked-vs-forgotten-ideas/ (Issue #8548; re-angled under the brand guide's Blog note after the technical draft was rejected). Audience: non-technical solo founders. Hook: a parked idea and a forgotten one look exactly the same, so founders re-argue settled decisions and lose good ideas. Angle: every idea goes in one of four places (doing now, later by choice, not yet defined, decided against with one line on why); anything in none of the four was forgotten. Proof: our own roadmap planner once pointed at the wrong priority and could see only about a quarter of our current plan (source: PR #8536 body). Credit Matt Pocock's mattpocock/skills wayfinder for two of the four places. CTA: the site primary CTA (site.json primaryCta). Distribution: X thread, Discord, Bluesky and both LinkedIn pages at the first publisher run after go-live (the day after the post); no Hacker News. Technical detail only via one closing link to PR #8536. |
| The Guards Said the Pin Was There. ssh Never Used It. | Post-mortem / methodology | 1,500-2,000 | P2 | Blog at PR #8511 merge +5-7 days, slot Oct 12-19 (after #8396 and #8326; no with-merge distribution). Issue #8550. Hook: an AI-built SSH host-key pinning change passed its own suites and mutation matrix, then a 10-seat review found 62 findings (6 P1) reducing to four causes — guards asserted option presence, not the value ssh resolves (a prepended `StrictHostKeyChecking=no` passed every `toContain` test); a workflow relocation left unpropagated; `LogLevel=ERROR` hiding the diagnostic the design relied on; unenumerated recovery states after a partial failure. Lesson: test what the client resolves (`ssh -G`), not what text is present. Agent-operator ICP; no product pitch. Sources: ADR-237, `knowledge-base/project/learnings/security-issues/2026-09-21-pinning-ssh-host-keys-the-guards-pinned-presence-not-the-resolved-value.md`. Redactions: no fingerprints, no Doppler secret names, no host IPs. Channels: blog; X thread (presence vs resolved value); HN Tue-Thu only if the fortnight's slot is free. |
| Your First Beta Testers Went Quiet. Now What? | Founder problem / method | 1,100-1,400 | P3 | Published 2026-09-26 at /blog/beta-testers-went-quiet/ (created via the CMO content gate at PR #8868 ship; written under the brand guide's Blog note — founder problem first, mechanism second). Audience: non-technical solo founders. Hook: early testers say yes then go silent — the founder can't tell who actually used the product or whether it helped, and asking feels desperate. Angle: a beta program can run itself — testers tagged in the product, quiet-tester nudges armed at signup, and a private metadata-only activity log kept on the *tester's own* machine, shared only when they choose ("help me build this" ≠ "watch me while I work"). Proof: our own alpha-tester cohort program (tester #1's checkpoint was never filed because check-ins were remembered, not armed). CTA: the site primary CTA (site.json primaryCta). Distribution: X thread, Discord, Bluesky and both LinkedIn pages at the first publisher run after go-live; no Hacker News. Technical detail only via one closing link to PR #8868. |
| Testing the Thing That Tests Your Agent: A Hand-Written Lexer, 31 Review Findings, and an Oracle That Certified Itself | Engineering deep-dive | 1,500-2,500 | P2 | Schedule 2-3 weeks after PR #9099 merges and runs clean. No issue (net-issue-flow: brief lives here). Hook: an AI coding-agent guardrail that parses shell commands; an 11-agent review found ~12 unmodelled bash grammar rules (each a bypass); the executed differential oracle first explained its flips with the lexer's own output. Close on 1,878 commands, 0 misses. Draft via growth-strategist then copywriter; fact-checker verifies counts against PR #9099 and learning `2026-09-28-every-grammar-rule-my-lexer-skipped-was-a-bypass-and-my-oracle-explained-its-own-flips.md`. |
| Auditable, Not Airtight: What a Best-Effort Agent Web-Activity Log Can and Cannot Tell You | Engineering deep-dive / honest-residuals | 1,200-1,500 | P3 | Hold until the #11237 enablement gates clear (retention approval, controller-capacity decision, 7-day owner notice, flag flip): nothing is customer-visible before that, so a "we shipped it" post would announce something users cannot use. Then blog at flag-flip +5-7d, one X thread via `soleur:feature-tweet`, optional LinkedIn Personal at T+4-7d (trust-objection angle); no Discord/HN. No issue (net-issue-flow: brief lives here). Hook: the error-state design of a member-visible agent egress log (PR #11115) - an error never renders as an empty log, and a lost EXECUTE grant pages instead of reading as "no access" - plus what the log cannot see (counts are minimums; a prompt-injected agent can evade per-host visibility; ADR-288 accepted residuals). Spoke of the #5104 egress deep-dive; cross-link `2026-07-06-agent-audits-its-own-governance-rulesets`. Run `soleur:marketing:fact-checker` and check against the privacy-policy/GDPR text before publishing; never claim the log is complete or a forensic control. |
| An SDK Accepted My Security Config With a Typo and Kept the Key Exposed | Engineering deep-dive / methodology | 1,500-2,000 | P2 | Method write-up only, NO claim about Soleur's security posture (CLO-cleared framing required; public claims held until #9603). Publish after the production-image measurement (#9614) and CLO review, not with PR #9599 (no with-merge distribution, no feature-tweet). Hook: four malformed `credentials` shapes were accepted silently and the key stayed readable; control/treatment decoy-key method with a positive control; mutation-proven guards; a review-found correction (the OAuth token was already withheld). Source: ADR-272 + phase-0-measurements §1.1-§1.5 (PR #9599, epic #9601). Fact-checker pass on counts before publish. |
| A Map That Can't Drift — the Feature Map That Guards Itself | Engineering deep-dive / methodology | 1,500-2,000 | P2 | Issue #10694. Blog scheduled (not with-merge). Hook: a maintained route map for the web platform enforced by a bidirectional fail-closed lint — and the review panel found 4 defects in the *guard itself* (a census glob that silently dropped the `/` route, prose-satisfiable field checks, fenced-block blindness, dual verdict channels). Source: `knowledge-base/project/learnings/2026-10-20-a-census-guard-under-counts-on-both-enumerators.md`, PR #10666. Channels: blog primary → social-distribute; X thread. |
| Test the Migration, Not Just the Schema | Methodology | 1,500-2,000 | P2 | Issue #10730. Blog scheduled (not with-merge). Hook: a plan skill that now demands differential before/after evidence for migration-type features — born from a measured incident class (clean-applied DDL, broken consumers) and shaped by an in-plan CTO ruling; negative-control companion thread (a suite that cannot go red is not coverage). Source: PR #10727, learnings `2026-10-20-copied-template-links-and-coverage-negative-controls.md` + `2026-10-04-a-forced-test-condition-needs-a-negative-control-and-proc-status-is-read-once.md`. Channels: blog primary → social-distribute; X thread. |
| The Map That Only Records What the Agent Saw | Methodology | 1,500-2,000 | P3 | Issue #10737. Blog scheduled (not with-merge). Hook: the feature-map convention seeds only *exercised* routes — an entry for a route the agent never navigated fabricates the exact fields that make the map trustworthy — and refreshes field-scoped so operator annotations survive; the guard is the update contract, not a lint. Source: PR #10735, learning `2026-10-21-a-remove-the-link-control-cannot-red-a-basename-substring-census.md`. Channels: blog primary → social-distribute; X thread. |
| A Flaky Test Passed on Retry and the Loop Called It Fixed | Methodology | 1,500-2,000 | P3 | Issue #10739 (filed by ship Phase 5.5 CMO gate at PR #10738). Blog scheduled (not with-merge). Hook: a deterministic fix loop now screens every newly-failed test with one isolated re-run — pass-on-retry on unchanged code is a flake to quarantine (filed issue + `flaky` label + dedup), never a fix to report — and review caught the screened-out row that fired vacuously on an unparseable run (0 quarantines reading as green). Source: PR #10738, learning `2026-10-21-a-guard-that-cannot-fire-and-a-success-row-that-proves-nothing.md`. Channels: blog primary → social-distribute; X thread. |
| A Checklist for Trusting AI Work Was Just Published. We Shipped All of It. | Arc synthesis / methodology | 2,000-2,500 | P1 (time-pinned) | Issue #10902. Capstone of the #10397 arc — the only time-pinned piece: publish week of Oct 26-30, within ~2 weeks of the 2026-10-14 Osmani article before the news peg decays. Checklist-response framing: a named authority published an agentic-verification checklist; we shipped all of it in four days (7 children, Oct 20-23); the instructive part is what review found wrong with the verifiers — first property test caught a real `normalizeRepoUrl` idempotence defect day one, 4 defects in the feature-map drift guard itself, the shipped PBT example was vacuous, the flake guard's screened-out row fired vacuously, and a 102-file corpus audit emitted only 4 repo-generic guards. Credit Osmani inline at first mention (article URL from #10397). Founder sentence: a solo founder can't personally check everything their AI tools produce; after reading they know what trustworthy AI verification looks like and that an expert's checklist can be shipped, not admired. Redactions: no issue/PR numbers in body; one closing link to the public technical write-up. Channels: blog primary → social-distribute (X + Bluesky, same opening hook); LinkedIn Personal T+4-7d trust-objection angle; Discord; HN Tue-Thu submits the technical write-up, not the post. Hub-and-spoke: publishes first, links each child post per the one-link rule, children retro-link. |
| We Audited 102 Guardrails. Only Four Belong in Every Repository. | Engineering deep-dive / methodology | 1,500-2,000 | P2 | Issue #10903 (retroactive brief; PR #10744's ship tail skipped the Phase 5.5 CMO gate). Blog scheduled (not with-merge); slot AFTER the arc synthesis (#10902) publishes so it can be a linked spoke. Hook: a 102-file census of our own hooks + lints classified generic / generic-after-extraction / soleur-coupled — 0/10/47 hooks, 9/8/29 lints; four guards (secret-scan, commit-on-main, block-stash, orphan-test) shipped as self-contained templates with an advisory-first contract; bite-proof install proves each guard pass→fail→pass on a detached worktree; refusal matrix, no --force. Review found: emit_tpl sed-escape fail-open edge, hook-err.log truncation, uninstall mis-report, unpinned acceptance surfaces (#10759); structural cause was one regen gap (3 committed-state reds, closed in one commit). Lesson: the portable fraction of a real guardrail corpus is smaller than anyone assumes — measure it; a guard that cannot be proven to fire is a doc, not a guard. Sources: `plugins/soleur/skills/verification-scaffold/SKILL.md`, `references/guardrail-audit.md`, PR #10744, learning `2026-10-21-one-regen-gap-three-committed-state-reds.md`. Fact-check pin: 102 files (tests excluded), not ~121. Channels: blog primary → social-distribute; X thread (the census table); HN Tue-Thu via technical write-up if the fortnight's slot is free. |
| "All Clear" From Your AI: Did It Check, or Did It Just Not Look? | Founder explainer / methodology | 1,500-2,000 | P2 | No issue (net-issue-flow: brief lives here; ship Phase 5.5 CMO gate at PR #13883, disposition `schedule`). Blog after PR #13883 merges; a spoke of the agentic-verification series (`knowledge-base/marketing/distribution-content/2026-10-23-agentic-verification-arc.md`). Founder sentence: a solo founder's AI tools report "all clear" and the founder cannot tell "I checked and it is safe" from "I saw no problem"; after reading they can tell the two apart and know which question to ask before trusting a safety verdict. Example, not subject: a review checker that kept missing one more password-reaching command until it stopped saying "safe" at all, and now only reports what it saw or asks the founder one plain question (whether to change passwords). Draw on the whole December cluster: learnings `2026-12-10-a-static-read-of-a-shell-command-can-report-evidence-never-a-clearance`, `2026-12-08-every-fix-round-receipt-claimed-more-than-it-checked`, `2026-12-08-the-claims-my-fix-round-made-were-true-only-in-prose`, `2026-12-08-my-guards-checked-their-own-fixtures-not-the-workflow-they-stand-for`, `2026-12-08-my-rehearsal-said-every-interlock-passed-and-never-asked-the-one-that-pins-the-host`, `2026-12-08-a-sweep-that-grows-one-pattern-per-finding-never-closes`. Brand guide Channel Notes > Blog in full: founder problem in title, meta and first paragraph; outcome before mechanism; no commands, paths, agent names, PR/issue numbers or round counts in the body; one closing link to the GitHub write-up; CTA signup. Channels: blog → social-distribute (LinkedIn + X thread); Discord short note; no HN/Reddit push, no feature tweet, no changelog highlight. |
| A Property Test That Cannot Fail Teaches Nothing | Methodology / post-mortem | 1,500-2,000 | P3 | Issue #10904 (retroactive brief; PR #10718 produced no Phase 5.5 brief on record). Blog scheduled (not with-merge); spoke of the arc hub (#10902). Hook: we taught the agent property testing (property as a first-class RED kind; "properties that must never break" demanded in every plan) — and the panel's sharpest finding was about the guidance itself: the worked Hypothesis example was tautological, a trivial implementation passed it, and the fix's own property pair still admitted the identity function until a third property landed. Adjacent findings: a self-oracular round-trip oracle; unverified tool-map rows now carry `(unverified)` markers; one-site rulings need count pins, not presence pins. 17 review seats across panel + fix-round, zero code-review issues filed, all fixed inline. Lesson: guidance is code — a vacuous example is a defect in the teaching, not a typo; docs shipped to agents need the same negative-control discipline as tests. Ties back to #10636: the guidance ships because the first property test already caught a real bug. Sources: PR #10718, learning `best-practices/2026-10-21-shipped-guidance-examples-must-survive-trivial-implementations-and-self-oracles.md`. Channels: blog primary → social-distribute; X thread. |
| What Happens to Your Business When Your AI Provider Changes the Rules? | Founder problem / sovereignty | 1,200-1,600 | P1 | Blog scheduled (created via ship Phase 5.5 CMO gate at PR #10723; no issue per net-issue-flow — brief lives here; social launch draft at `distribution-content/2026-10-23-opencode-harness-support.md`). Audience: non-technical solo founders (General register under the brand guide's Blog note — zero inline code/backticks/commands). Hook: renting your AI coding tool is fine, but renting your company's institutional memory to a single closed model vendor is a single point of failure when pricing or model access changes overnight. Angle: separate your AI team and memory from the underlying model engine — Soleur stores every decision across 8 departments in plain files you own and now runs on OpenCode so you can use open-weights models, local inference, or any BYOK provider without your team forgetting a single past decision. Sources: ADR-291, PR #10571, PR #10815, PR #10723. Channels: blog → social-distribute (X thread, LinkedIn, Bluesky, Discord); technical write-up (PR #10723 / ADR-291) to HN Tue-Thu. |
| Before Your AI Team Takes a Recurring Job, It Answers Six Questions | Methodology / post-mortem | 1,500-2,000 | P2 | Issue #11074 (retroactive brief; PR #11016 shipped before the CMO gate fired — detection fixed in #11071). Blog ~5-7 days out (early Nov), behind the #10903 guardrails spoke — two arc spokes inside 48h crowd. Pillar: agentic-verification arc, sibling to `2026-10-27-audited-102-guardrails-four-portable.md`. Hook: every NEW autonomous task must answer six questions at creation (trigger, services, next, human re-entry, semantic dedupe, source dedupe); the gate's first detection watched two doors and structural enumeration found seven ways a background job is born; `concurrency: group:` serializes runs, it does not dedupe work — alone it is a hard reject. Create-time only. Founder sentence: a solo founder's scheduled automations accumulate silently — after reading they know what a recurring job must declare before it may exist. Sources: `plugins/soleur/skills/plan/references/task-design-gate.md`, learning `2026-10-24-gate-detection-substrate-map-before-glob-and-notice-unmerged-pin.md`. Channels: blog → X thread, Bluesky, Discord, LinkedIn Personal; HN submits `factory-map.md`, not the post. Draft via `soleur:content-writer` (Blog note). |
| First We Made 'Green' Mean Something. Then We Made It Fast. | Arc synthesis / methodology | 1,500-2,000 | P3 | Issue #11362. Scheduled 2026-11-19 (first open Thursday in the Nov 19-26 window); `status: parked` + `publish_date` hold — flip via notify-only probe `scripts/followthroughs/parked-green-synthesis-11362.sh`. Capstone of the test-machinery arc: seven repairs to what a verdict means (six landed before any speed change) then five speed changes, the flagship opt-in parallel scheduler gated last (bounded-corpus 1.88×, serial default preserved); the suite being repaired judged all twelve merges, zero broken mains. Measured modesty: the soak issue deliberately stays open for its verdict. Founder sentence: a founder's tools report "green" and they can't know what green is worth — after reading they know a trustworthy verdict comes before a fast one. Channels: blog → X thread, Bluesky, Discord, LinkedIn Personal; HN Tue-Thu submits the technical write-up (public epic) only if the fortnight slot is free. Draft via `soleur:content-writer` + `soleur:marketing:fact-checker` (Blog note). Spoke complement: census-lint spoke brief #11364 drafts after this hub. |
| Your Alarm Passed Every Rehearsal. In Real Life It Never Rings. | Methodology / post-mortem | 1,500-2,000 | P3 | Issue #11364 (retro-brief child #8764 of epic #10971). Scheduled 2026-12-03; `status: scheduled` distribution file, no hold lever. Spoke of the arc hub (#11362): the step-boundary error census — an error handed across a worker boundary arrives rebuilt, so a handler that reads its label passes every rehearsal and never fires in production; three cost cases, the crossed-vs-live catch-site census, honest limits (Inngest-specific implementation, technique generalizes). Founder sentence: a founder was told "we tested the alarm" — after reading they know the one question to ask their builders. Channels: blog → X thread, Bluesky, Discord, LinkedIn Personal; no HN (hub carries the front-door claim). Sources: PR #11278, `scripts/lint-inngest-step-boundary.py`, learnings `2026-09-24-a-thrown-error-loses-its-status-at-the-inngest-step-boundary-so-return-the-verdict.md`. Draft via `soleur:content-writer` + `soleur:marketing:fact-checker` (Blog note). |
| A Sentence That Says 'X Can't Happen' Is a Promise | Methodology / social | ~1,300 chars + thread | P3 | Issue #12607 (filed by ship Phase 5.5 CMO gate at PR #12567). Social only: LinkedIn Personal (primary), Bluesky thread, Discord; no X, no HN. Hook: a settings sentence promised an enforcement property, and review found it held on only one code path. Lesson: check enforcement copy on every path, including fallbacks and failure states. Trigger: #12600 AND #12597 CLOSED with fixes confirmed in production, and not before 2026-12-10. |
| The Review Loop Ended When the Tests Said What They Can't Catch | Methodology / social | ~1,300 chars + 3-post threads | P3 | Issue #12640 (filed by ship Phase 5.5 CMO gate at PR #12561). Social only: X thread, Bluesky thread, LinkedIn Personal; no blog, no Discord, no HN. Hook: review rounds kept finding sibling gaps in two CI pin tests until the tests stated what they guard (drift) and what they leave open. Copy names the subject only as "a CI lint over our knowledge base"; no link to the PR, decision record or lint. Not before 2026-12-08. |
| An Approval Only Covers the Version It Saw | Methodology / social | 4-5 tweet thread | P3 | Issue #12658 (filed by ship Phase 5.5 CMO gate at PR #12633). Thread only, no blog. Hook: a change was signed off, got one more fix, and the fix went live on the old sign-off; the new rule refuses anything changed after the last full approval (tested: the change that slipped refuses, a fully reviewed one passes). Second lesson: an unbounded helper sat ~3 hours with nothing; narrowed and capped, it answered in under 2 minutes. Founder sentence: a founder approves AI-made work, then more changes land and ship on the old yes; after reading they check that a sign-off covers the exact version being released. Gate: #12656 CLOSED 2026-11-16 (the skill arm paths now run the check; the delegated-merge path is still open under #12712 and bot self-arm paths under #12739, so the copy says "my agents' main merge steps" and says other paths are next rather than claiming every path); not before the 2026-12-03 slot. Drafted 2026-11-16 at `distribution-content/2026-12-09-an-approval-only-covers-the-version-it-saw.md` (`status: draft`, publish_date 2026-12-09), fact-checked; operator approved the copy 2026-11-17, `status: scheduled`. Keep it on approval-vs-what-ships, distinct from 2026-11-19. Channels: X primary, Bluesky, LinkedIn Personal; Discord one line. Draft via `soleur:marketing:copywriter` + `soleur:marketing:fact-checker`. Source: learning `2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md`. |
| Security Updates You Never Have to Think About | Founder problem / method | 1,200-1,600 | P3 | Issue #12710 (filed by ship Phase 5.5 CMO gate at PR #12613, PR 1 of 7 for #9421). Blog when the last PR of #9421 merges, then LinkedIn and X; no with-merge distribution. Hook: a solo founder can't watch servers, so every web host is identical and replaceable, and none serves users while out of date. ADR-322: no kernel versions, vulnerability ids, host addresses or exposure verdicts. |
| Moving a Domain Between Cloudflare Accounts Doesn't Move Your Zone | Post-mortem / methodology | 1,500-2,000 + 3-tweet thread | P3 | Issue #12989 (filed by ship Phase 5.5 CMO gate at PR #12932, #12931 PR1). Hook: the registration move built a new zone from a DNS scan, which dropped Pro to Free, proxied the DKIM CNAMEs and lost MX; core service was back in 51 minutes from a read-only export, then a fail-closed Terraform migration. Held until the redirects recover and the post-mortem is resolved. |
| A Reviewer's 'This Would Still Pass' Is a Guess One Test Run Settles | Methodology / social | 4-5 post thread | P3 | Issue #13053 (filed by ship Phase 5.5 CMO gate at PR #13017). Social only: X, Bluesky, Discord, LinkedIn Personal; no blog, no feature tweet. Hook: a review panel predicted six breakages a new phone-width test would miss; each was run before any ruling, five were real gaps and the sixth was green by design, then the fixes had three gaps of their own plus one known residual (26 deliberate breakages: 23 caught, 1 control that must pass, 2 green by design). Hold: publish after #13018 closes, or do not name the web-egress disclosure surface. Keep distinct from the 2026-10-29 property-test post. |
| How We Sign and Verify a Third-Party Image We Can't Build Ourselves | Engineering deep-dive / build in public | section of the broker launch post, or a 1,200-1,500 word companion | P3 | Issue #13639 (filed by ship Phase 5.5 CMO gate at PR #13625). Hold until the credential broker is live for real users, the C-4 measurement has landed, the zot signature-without-image finding is reproduced on the current zot release, and fact-checker passes. No credential-handling claim until C-4. |
| A CLI Hint on Stderr Can Switch Off Your Script's Branches | Developer PSA / social | 2-3 post thread | P3 | Issue #13130 (filed by ship Phase 5.5 CMO gate at PR #13112). Social only: X thread, Bluesky thread, one Discord message; no blog, no HN, no LinkedIn. Draft: `knowledge-base/marketing/distribution-content/2026-11-29-gh-stderr-hint-psa.md` (not scheduled). Hook: gh 2.105.0 and 2.106.0, when they detect an AI agent, print an 8-line hint on stderr for open-PR views and exit 0, so a `2>&1` capture feeds it into the compared value and exact matches fail with no error from gh; read stdout only, send stderr to a file and read it on failure. Our merge poll is the proof, not the subject. Re-check `gh --version` and an open-PR `gh pr view` at post time; fact-check the version and command list. |
| Why Your AI Team Should Never Rewrite Its Own Playbook Without Asking You First | Founder problem / method | 1,400-1,800 | P3 | Issue #13213 (filed by ship Phase 5.5 CMO gate at PR #13126, closing #12532/#12575/#12576/#12577/#12578). Scheduled 2-3 weeks post-merge (mid-Dec 2026) once dogfood runs accumulate proposal-queue and approval counts; no with-merge blog. Audience: non-technical solo founders (General register under `Channel Notes > Blog` — zero inline code, backticks, file paths, or issue/PR numbers in body; one closing link to PR #13126). Hook: fixing the same AI mistake every week is exhausting, and letting software silently rewrite its own instructions is dangerous. Angle: two-step session review (only flags rough days across five everyday friction signals, strips private business data fail-closed before saving, and queues before/after proposals for a human yes-or-no). Channels: blog → `soleur:social-distribute` (X 3-tweet thread, Bluesky, LinkedIn Personal, Discord `#releases`); optional HN Tue-Thu submits the technical write-up (PR #13126), never the blog post. |
| Your 'Nothing References X' Test Is Probably Lying | Methodology / post-mortem | 1,500-2,000 + X thread, LinkedIn, HN or Reddit | P3 | No issue (net-issue-flow: brief lives here; created by the ship Phase 5.5 CMO gate at PR #13316). Hold until #11637 ships (PR-3 landed) AND #13322 is settled. Hook: a 28-row mutation matrix passed, then reviewers found unguarded paths, alternate spellings and two compliance records claiming more than the code enforced; a guard is only as strong as its scope, so make it a closed allowlist over tracked files, not a grep of hand-picked folders. Second angle: three claims one command would have disproved, framed as "verify an assertion before it goes into a legal record". Write it generically: no proxy name, registry layout, file paths or pin details. Source: the 2026-12-01 closed-allowlist learning. No release note, no feature tweet. |
| Delete Your Account and Every Copy Goes, on Every Server | Changelog / release-note section | 2-3 plain-language lines | P3 | No issue (net-issue-flow: brief lives here; created by the ship Phase 5.5 CMO gate at PR #13387, disposition `schedule`). Angle: a trust line for non-technical founders, not a ledger walkthrough; mechanism detail stays in GitHub and docs. Not a standalone blog post: hold as a section for a later "how Soleur handles your data" piece. Channels: changelog, GitHub release, docs; no X or LinkedIn push. Do not lead with "no export was affected" (0 exports were ever requested). |
| Measure an Alarm Before You Tune It | Methodology / build-in-public lesson | ~1,300 chars + thread | P3 | No issue (net-issue-flow: brief lives here; created by the ship Phase 5.5 CMO gate at PR #13545, disposition `schedule`). Angle: a one-line fix would have nearly tripled an alarm's firing rate (2.8% to 7.9% of 505 sessions); measured first, it shipped at threshold 3 (3.6%). Same series as the 2026-12-03 alarm-rehearsal post. Gotcha tip: in our run a push to a merge-queued PR was refused (GH006), while an earlier queued PR (#9477) was removed (`reason=manual`) after a push; either way, never push a queued PR, dequeue it first. Channels: X, Bluesky, LinkedIn, Discord; no blog, no HN. Source: PR #13545 firing-rate survey table + #13494. Next open week in the calendar, not before PR #13545 merges. |
| One Retrospective, Five Fixes, One PR | Build-in-public / roundup section | 2-3 tweet thread, or one section of a monthly roundup | P3 | No issue (net-issue-flow: brief lives here; created by the ship Phase 5.5 CMO gate at PR #13578, disposition `schedule`). Angle: the agents reviewed one of their own sessions, proposed five pipeline fixes, and all five shipped in one PR. Lead example: the merge poll used to wake the agent every 3 minutes while a PR sat in the merge queue; now it reports a change at once and otherwise checks in every 15 minutes. Frame as knowledge compounding, not a feature list. Prefer a section of a monthly "what the loop fixed" roundup over a standalone post. Channels: X, Discord #changelog; LinkedIn only inside a roundup. No blog, no release note. Slot after the 12-09 post, not before PR #13578 merges. |
| Your Guard Is Only as Closed as Its Exemptions | Methodology / build-in-public lesson | one roundup section + optional X thread | P3 | No issue (net-issue-flow: brief lives here; created by the ship Phase 5.5 CMO gate at PR #13586, disposition `schedule`). Angle: a check that claims "only X reads Y" was green while it exempted a folder production runs and missed a copy into a name the tool loads automatically; the fix keys exemptions on the file itself (with counts) and lists every read from the consumer's side. Trust pair: a production key can never take the skip-the-redeploy path. Not a standalone article: one section in the next engineering roundup or build-in-public post. Channels: blog roundup, then X and LinkedIn via social-distribute; Discord one line; no HN. Source: learning `2026-12-05-my-closed-world-guard-exempted-a-directory-production-executes.md`, PR #13586. Redactions: no key names, no Doppler config names. Not before PR #13586 merges. |
| "Done, Tested, Checked": Ask What Was Actually Looked At | Founder problem / methodology | pillar blog post + distribution file (X thread, Bluesky, LinkedIn Personal, Discord) | P3 | No issue (net-issue-flow: brief lives here; created by the ship Phase 5.5 CMO gate at PR #13707, disposition `schedule`). Angle: a solo founder is told "done, tested, checked" and cannot tell what was looked at; after reading, they can ask the one question that separates a real check from a confident label. Our story is the example, not the subject: three review passes in a row each found new problems inside the previous round's fixes (4, then 3, then 1), mostly because the words around the code promised more than the code checked. No PR, commit or test counts; one closing link to PR #13707. Source: the 2026-12-08 fix-round-receipt learning. Part 2 to "An Approval Only Covers the Version It Saw" (#12658); apply the brand guide's Channel Notes > Blog note. |
| Two Full Reviews, Then One Reviewer | Build-in-public / roundup section | one roundup section, X/Bluesky/Discord posts | P3 | No issue (net-issue-flow: brief lives here; created by the ship Phase 5.5 CMO gate at PR #13935, disposition `schedule`). Angle: how we stop agent code-review loops from running up cost: after two full review panels on a change, any further fix gets one verification reviewer instead of another full panel. Not a standalone post; the shared test-lexer refactor in the same PR has no audience. Channels: X, Bluesky, Discord, inside the next engineering roundup. No blog, no release note. Not before PR #13935 merges. |
| Your Company's Notes Disappear the Moment You Ask in Different Words | Founder problem / methodology | 1,500-2,000 | P2 | Issue #4199 (Gap 17 Beat 1 benchmark pillar; published 2026-12-07, fact-refreshed 2026-12-09 for 2026-12-10 distribution after Stage 3 GA went live 2026-12-08). Audience: non-technical solo founders (General register under `Channel Notes > Blog` — zero inline code/backticks/issue numbers; one closing link to `ADR-337`). Hook: keyword search misses two-thirds of past decisions on heavy rephrasing (33.5% plain word, 20.4% older two-step lookup); falsified two cheaper ideas first ($3.20 benchmark generation for 3-way AI query rewrites regressed to 27.1%; ~92% generic headings); built local hybrid meaning-based search reaching 86.7% top-5 (90.4% top-10) in 33 ms warm, ~91 MB on disk, $0/mo, zero runtime cloud egress. Availability: live opt-in locally and active across hosted Soleur workspaces after `#13364`/`#13365`/`#13366` closed and PR `#13716` merged. Blog at `plugins/soleur/docs/blog/2026-12-07-company-notes-disappear-when-you-rephrase.md`; distribution at `distribution-content/2026-12-07-company-notes-disappear-when-you-rephrase.md`; HN points to `ADR-337` technical write-up only. |
| Your AI Team Remembers Past Company Decisions by Meaning | Product launch / announcement | 700-900 | P2 | Gap 17 Beat 2 hosted launch announcement (operator-approved 2026-12-09; blog published 2026-12-09, social distribution scheduled 2026-12-11). Audience: non-technical solo founders (General register under `Channel Notes > Blog`). Blog at `plugins/soleur/docs/blog/2026-12-09-ai-team-remembers-company-decisions-by-meaning.md` + OG image + edge 301 parity; distribution (`discord, x, linkedin-personal`) at `distribution-content/2026-12-08-kb-semantic-stage3-hosted-ga.md`; HN points to `ADR-337` technical write-up only. |
| What "Even Our Host Can't Read Your Data" Should Mean | Founder problem / security | 1,200-1,600 | P2 | Issue #13672 (filed by ship Phase 5.5 CMO gate at PR #13622, keyward slice A; second source PR #13884 (slice B-1a) + ADR-341 + the 2026-12-10 keyward-host review learning, folded in from #13945). Keep the claim inside ADR-341's stated residuals: the hosting provider alone cannot obtain the key once slice C removes the Doppler path, Cloudflare and anyone who can deploy keyward still can, and root on the running host is out of scope; the fact-checker confirms every claim against ADR-341 before scheduling. Scheduled, date gated: not before slice C of #13620 is deployed and stable, act 1 (#13670) is done, and the CTO approves the disclosure level; outcome-level only (no IP pinning, counter rules, watcher schedule or alert triggers). No calendar slot until that gate clears. |

### Pillar 3: Competitive Positioning

**Audience:** Founders evaluating tools, comparing options.
**Search intent:** Commercial investigation.
**Keywords:** Claude Code plugins, AI agent comparison, Soleur vs CrewAI, best AI coding agents 2026, solopreneur AI stack. **[2026-03-22: "Claude Code plugins" remains a valid SEO capture keyword but is no longer the primary ICP discovery path. Add "AI company platform", "AI business operations" as keywords when the web platform launches.]**
**Voice:** Direct, honest, data-driven. No FUD. Acknowledge competitor strengths.

| Piece | Type | Words | Priority | Status |
|-------|------|-------|----------|--------|
| Soleur vs. Anthropic Cowork | Comparison page | ~2,500 | P1 | **PUBLISHED** (2026-03-16). FAQ JSON-LD present. |
| Soleur vs. Cursor (2026) | Comparison page | ~2,000 | P1 | **PUBLISHED** (2026-03-19). Addresses Automations + Marketplace. |
| Soleur vs. Notion Custom Agents | Comparison page | ~2,000 | P1 | **PUBLISHED** (2026-03-17). |
| AI Agents for Solo Founders: The Definitive Guide (2026) | Pillar guide | 3,000-4,000 | P1 | Month 1-2. Audit P2-2, score 18/20. Captures "solopreneur AI tools 2026" high-volume keyword. |
| Soleur vs. Polsia | Comparison page | 1,500-2,000 | P2 | Month 2. Audit P2-3, score 16/20. |
| Best Claude Code Plugins for Solo Founders (2026) | Listicle | 2,000-2,500 | P2 | Month 3. Audit P3-2. |
| Agent Platform vs. AI Organization | Position paper | 1,500-2,000 | P2 | Month 2-3. Remaining Gap 3 work. |
| Orchestration vs. Intelligence: Paperclip and Soleur | Blog post | 1,200-1,500 | P3 | Month 3+. Gap 8. |
| Soleur vs Cofounder (cofounder.co) | Comparison page | 1,500-2,000 | P1 (gated) | [2026-11-01] Gap 19. Held until the #6827 Tier-3 positioning rewrite lands and a fact-checker pass re-verifies cofounder.co claims on the draft date (CI facts are dated 2026-06-14/07-22). Disambiguate "cofounder.co" in the title, meta and H1. Do not state "no revenue share" as policy and do not cite a department count. |
| Can You Read What Your AI Team Remembers? | Founder-problem blog | 1,200-1,600 | P1 | [2026-11-01] Gap 19 entry point; names no competitor, so it is not gated on #6827. Hub: Gap 1 compounding pillar. Cross-links the P1 sovereignty post. |

### Pillar 4: Proof and Tutorials

**Audience:** Founders ready to try the product or needing evidence it works.
**Search intent:** Transactional / commercial.
**Keywords:** how to build SaaS with AI, solo founder workflow, built with Soleur.
**Voice:** Clear, precise. Brand guide "Technical docs" tone.

| Piece | Type | Words | Priority | Status |
|-------|------|-------|----------|--------|
| Case Study: Business Validation | Case study | ~1,500 | P1 | **PUBLISHED** (2026-03-10). Lacks FAQ section (P1 fix). |
| Case Study: Legal Document Generation | Case study | ~1,500 | P1 | **PUBLISHED** (2026-03-10). Lacks FAQ section (P1 fix). |
| Case Study: Operations Management | Case study | ~1,500 | P1 | **PUBLISHED** (2026-03-10). Lacks FAQ section (P1 fix). |
| Case Study: Brand Guide Creation | Case study | ~1,500 | P1 | **PUBLISHED** (2026-03-10). Lacks FAQ section (P1 fix). |
| Case Study: Competitive Intelligence | Case study | ~1,500 | P1 | **PUBLISHED** (2026-03-10). Lacks FAQ section (P1 fix). |
| About/Founder Page | Authority page | 500-800 | P1 | Month 1. Gap 11. Low effort, high E-E-A-T impact. |
| From Department Offices to Command Center | Build-in-public narrative | 1,500-2,000 | P1 | Month 1. Gap 13. Hero content for command center launch. Explains UX paradigm shift, auto-routing, multi-leader threading. Link target for social distribution. |
| PWA Installability Milestone Announcement | Distribution (social) | N/A | P1 | **DRAFT** (2026-03-29). Social announcement for PWA shipping (PR #1256). Reinforces "accessible anywhere" positioning. Draft at `distribution-content/2026-03-29-pwa-installability-milestone.md`. |
| How We Automated Our Community Changelog with CI-Enforced Brand Voice | Build-log / Agent-native | 1,500-2,000 | P2 | **SCHEDULED** (trigger: 3 digests posted to #releases, ~Jul 3 2026). Meta-story of PR #5122: brand guide as spec, byte-sync lockstep test as enforcement. Evidence to capture meanwhile: digest screenshots, quiet-week post, any lockstep CI failure. Channels: blog → feature-tweet thread → IndieHackers → Discord backlink. Brief issue filed at ship time. |
| How to Build a SaaS as a Solo Founder | Tutorial | 2,500-3,000 | P3 | Month 3+. |

---

## Publishing Cadence

**Perpetual cadence: 2 posts per week (Tuesday + Thursday), staggered across platforms.**

This cadence is not tied to any campaign. It runs indefinitely. The `scheduled-content-generator.yml` workflow (Tue/Thu 10:00 UTC) generates articles from the SEO refresh queue or via growth plan discovery. The `cron-content-publisher` cron (daily 14:00 UTC) publishes any distribution content file with `publish_date == today` and `status: scheduled`. The `scheduled-campaign-calendar.yml` workflow (Mondays 16:00 UTC) refreshes this calendar and flags overdue items.

**`draft → scheduled` promotion is automated (no manual frontmatter edit).** Every daily `cron-content-publisher` run first auto-promotes review-ready drafts onto the next open Tuesday/Thursday slots (28-day rolling horizon, ~8 slots) and flips their `status: draft → scheduled`, so the schedule self-heals and posting resumes without hand-editing frontmatter. A draft is **review-ready** when it is `status: draft`, declares at least one channel, is Liquid-marker-clean, and has at least one non-empty mapped body section. Because there are only 2 slots/week, a large backlog drains across successive daily runs (steady state ~8-10 pending) rather than all at once — this IS the cadence buffer, not a bug.

**Hold lever:** set a draft to `status: parked` to exclude it from auto-promotion (its `publish_date`, if any, is still honored as an occupied slot so nothing double-books onto it). `parked`/`stale`/`published` files are never promoted.

**Starvation backstop:** if, after promotion, **0 items are scheduled within the horizon** (e.g. every draft fails the readiness gate, or there is no published baseline at all), the run fires a loud Sentry signal (`op=content-starvation`) **and** opens one deduplicated `action-required` GitHub issue — so a multi-week content drought can no longer look identical to a healthy day. The issue auto-closes once the schedule refills. A green publisher run with nothing to post is no longer silent.

**Distribution channels per post:** Discord, X/Twitter, Bluesky, LinkedIn Company. Additional platforms (IndieHackers, Reddit, HN) are selective per content type.

**Content sources (in priority order):**

1. Manually planned articles from the quarterly calendar below
2. Auto-generated articles from `knowledge-base/marketing/seo-refresh-queue.md`
3. Growth plan discovery (fallback when queue is exhausted)

**Overdue handling:** If a distribution content file's `publish_date` has passed without publication, the campaign calendar workflow flags it. Overdue items are rescheduled to the next available Tue/Thu slot. New review-ready drafts do not need manual scheduling — the daily publisher's auto-promotion (above) assigns them Tue/Thu slots; the starvation backstop alerts if the schedule is ever empty.

---

## Rolling Quarterly Content Calendar (March - June 2026)

This calendar complements the perpetual cadence above. It defines what to write and when. Assumes 8-12 hours per week for content. Capacity constraint: one founder.

### Month 1 (March 20 - April 20, 2026): Technical Fixes + First New Article

| Week | Task | Hours | Output |
|------|------|-------|--------|
| Mar 20-26 | P1 technical fixes: FAQ JSON-LD on agents page + "Why Tools Plateau", FAQ sections on 5 case studies, remove "plugin" from meta descriptions, Vision page H1 rewrite, add `updated` frontmatter to blog posts, add "open source" + "solopreneur" to homepage | 6-8 | All P1 technical fixes deployed |
| Mar 27-Apr 2 | Write "How We Used AI-Generated Personas to Improve Interview Questions by 93%" methodology article (issue #1176). Distribute: Substack comment on Ivelin's article, LinkedIn, X thread. | 6-8 | Blog post + social distribution |
| Apr 3-6 | Write "From Department Offices to Command Center" narrative (Gap 13). Distribute: X thread, LinkedIn, Discord announcement. | 6-8 | Launch blog post + social distribution |
| Apr 7 (Tue) | **Distribute** "Vibe Coding vs Agentic Engineering" across all channels (rescheduled from Mar 24). Write "One Chat, 8 Departments: Domain Routing with Claude Haiku" technical deep-dive (Gap 13). | 6-8 | Vibe Coding social posts live + technical blog post |
| Apr 10 (Thu) | **Distribute** PWA Installability Milestone across all channels (rescheduled from Mar 29). Write "Vibe Coding vs Agentic Engineering" article body if not yet complete (audit P2-1, score 18/20). | 6-8 | PWA social posts live + article draft |
| Apr 14-20 | Add external citations to 5+ catalog pages (Gap 12). Add FAQ sections to Skills, Getting Started, Community pages. | 4-6 | AEO score improvement |
| Apr 21-27 | Write About/Founder page (Gap 11). Review analytics. | 4-6 | E-E-A-T improvements |

### Month 2 (April 28 - May 25, 2026): Pillar Content + Comparisons

| Week | Task | Hours | Output |
|------|------|-------|--------|
| Apr 28-May 4 | Write "AI Agents for Solo Founders: The Definitive Guide" (audit P2-2, score 18/20) | 8-10 | Pillar article draft |
| May 5-11 | Publish AI Agents guide. Begin "Soleur vs Polsia" comparison (audit P2-3). | 6-8 | 1 pillar + 1 comparison draft |
| May 12-18 | Publish Soleur vs Polsia. Write "Why We Wrote 20 ADRs" (Gap 13, P2). | 6-8 | Comparison live + ADR thought leadership |
| May 19-25 | Write "One-Person Billion-Dollar Company" (high social distribution potential). Distribution + analytics review. | 6-8 | Draft + status check |
| Apr 20-22 (post-PR #2375 bake) | Draft "53 Issues in 3 Days" post-mortem (Issue #2399, Pillar 2). Cite 3-5 days of Phase 5.5 gate evidence. | 3-4 | Blog draft + X thread + HN submission plan |
| May 12-15 (post-PR #3067 bake + dogfood) | Draft "When Plan-Time Review Misses What Run-Time Review Catches" post-mortem (Issue #3108, Pillar 2). Cite the D1→D5 defense expansion and the user-impact-reviewer-only catch. Companion announcement: `soleur:schedule --once` is GA. | 3-4 | Blog draft + announcement post + X thread + LinkedIn |

### Month 3 (May 21 - June 20, 2026): Long-Tail + Off-Site

| Week | Task | Hours | Output |
|------|------|-------|--------|
| May 21-27 | Publish "One-Person Billion-Dollar Company". Begin off-site listicle outreach (Gap 10). | 4-6 | Article live + outreach started |
| May 28-Jun 3 | Write "Best Claude Code Plugins for Solo Founders" (audit P3-2). Continue outreach. | 6-8 | Listicle article draft |
| Jun 4-10 | Write "Company-as-a-Service vs SaaS" (audit P3-3). | 6-8 | Draft |
| Jun 11-17 | Add page-specific OG images for pillar blog posts. Publish remaining drafts. Draft "How We Let AI Agents Run Cron Jobs Without Letting Them Exfiltrate Secrets" (Issue #5104; gate: PR #5089 merged + postmerge green; HN submit Tue-Thu window). | 4-6 | OG images + articles live + AI-cron security deep-dive draft |
| Jun 15+ (post-#5098 bake: merged + one clean weekly cron cycle) | Draft "Our own AI bot opened a PR deleting 654 files — and our pipeline caught it" agent-safety incident write-up (Issue #5114, Pillar 2). Sources: PIR + #5091 learning. HN-submittable + X thread. Pairs with the #5104 security deep-dive. | 3-4 | Blog draft + X thread + HN submission plan |
| Jun 13-17 (post-PR #5153 merge +2-5d bake) | Draft "Our Waitlist Rejected Every Signup for 65 Hours" post-mortem (Pillar 2 incident lane; tweet + Discord ship with-merge per Gap 15 template). Sources: waitlist-buttondown PIR + 2026-06-11 learning. | 2-3 | Blog draft + X thread + Discord post |
| Sep 16-18 (post-PR #8075 merge +5-7d) | Draft "Every Sentence My Runbook Inherited Was False When Measured" post-mortem (Issue #8100, Pillar 2 incident/methodology lane). Sources: 2026-09-11 learning + ADR-031 amendment. No with-merge distribution; HN Tue-Thu only if not adjacent to #5104. | 4-6 | Draft |
| 2026-11-04 (blog publishes on merge) | Draft "What your MVP is missing before real users show up: a findings list, not a verdict" (Issue #11910, founder-problem angle; dogfood run on this repo is the proof, epic #12081). CMO ruling 2026-11-04 (recorded in PR #12087): publish the blog on merge, do not hold for a customer run. Blog via content-writer plus fact-checker (done); derive X (max 3 tweets), Bluesky, LinkedIn Personal and Discord via social-distribute and schedule them together for Tue 2026-11-24 (the distribution file must carry `publish_date: 2026-11-24` so the auto-promotion does not take an earlier slot); skip Hacker News. The held feature tweet may go Fri 2026-11-06, X only, one tweet, only if it links the live post. Allowed wording: lists gaps, findings not a score or certification, the analysis writes only its report and never installs anything, filing issues is opt-in and confirm-gated (never "read-only" without that qualifier), runs in your own session, secret findings are counts only. No assurance wording, no customer-proof claims until a customer run exists. | 3-4 | Blog live (#12087); social set written and held at status parked for owner approval (flip to scheduled, publish_date 2026-11-24); feature tweet owner-approved and scheduled for 2026-11-06 (#12145) |
| Oct 2-9 (post-PR #8301 merge +5-7d, and >=14d after #8100 publishes) | Draft "Your AI Workflow Has a State Machine. Nobody Is Enforcing It." methodology post-mortem (Issue #8326, Pillar 2 incident/methodology lane, P1). Sources: ADR-229 + classifier script. No with-merge distribution; HN only if #8100 did not take the fortnight's slot. | 6-8 | Draft |
| Undated — keyed to #8295 AND #8296 CLOSED (+5-7d) | Draft "Six Crash Sequences Passed Green Because My Test Modelled a Mount as a Symlink" post-mortem (PR #8248, Pillar 2 incident/methodology lane). Sources: 2026-09-18 crash-is-not-a-kill learning + ADR-142 amendment + the measured cutover (bytes, sha256 parity, rollback fired or not). No with-merge distribution; HN Tue-Thu only if not adjacent to #5104 / #8100. | 4-6 | Scheduled-on-trigger |
| Sep 29-Oct 3 (post-PR #8352 merge +5-7d) | Draft "Nine AI Reviewers, One Host, Five Bugs None Could See" post-mortem (Issue #8396, Pillar 2 incident/methodology lane, P2). Sources: 2026-09-19 window-not-arms learning + PR #8352 §Review + ADR-071 amendment / ADR-230. One with-merge tweet only; HN Tue-Thu only if not adjacent to #8100 / #8326. | 4-6 | Draft |
| Unscheduled (keyed to the web legal-acceptance slice of #12011 shipped, +5-7d) | Draft "What are you actually agreeing to?" plain-language approval post (Issue #12039, Pillar 2 methodology lane). Sources: PR #12012 approval-card.md + the web slice. Blog via content-writer plus fact-checker; X thread via social-distribute; HN Tue-Thu. No assurance wording; describe only shipped behaviour. | 3-4 | Scheduled-on-trigger |
| 2026-09-25 (published; thread 2026-09-26) | Publish "Parked or Forgotten? How to Tell Before It Costs You" (Issue #8548, Pillar 2, P3) at /blog/parked-vs-forgotten-ideas/ for non-technical solo founders. Distribution file schedules the X thread plus Discord, Bluesky and both LinkedIn pages for the day after the post; no Hacker News. | 3-4 | Published |
| 2026-09-26 (published with PR #8868; distribution next publisher run) | Publish "Your First Beta Testers Went Quiet. Now What?" (CMO gate at PR #8868 ship, Pillar 2, P3) at /blog/beta-testers-went-quiet/ for non-technical solo founders — beta-program visibility + privacy-respecting measurement angle. Distribution: X thread, Discord, Bluesky, both LinkedIn pages; no Hacker News. | 3-4 | Published |
| Oct 12-19 (post-PR #8511 merge +5-7d) | Draft "The Guards Said the Pin Was There. ssh Never Used It." post-mortem (Issue #8550, Pillar 2 incident/methodology lane, P2). Sources: ADR-237 + 2026-09-21 host-key pinning learning. No with-merge distribution; HN Tue-Thu only if not adjacent to #8326 / #8396. | 4-6 | Draft |
| Undated, no earlier than late Oct (keyed to #9614 production-image measurement + CLO clearance) | Draft "An SDK Accepted My Security Config With a Typo and Kept the Key Exposed" (PR #9599 / epic #9601, Pillar 2 engineering lane, P2). Method write-up only; behind the #8550 slot. | 2-3 | Draft + fact-check |
| Undated (post-PR #10624 merge +5-7d) | Draft "The First Property Test We Wrote Found a Real Bug" (Issue #10636, Pillar 2 methodology lane, P3). Sources: ADR-293 + the three PBT learnings. No with-merge distribution; HN only if not adjacent to #8550 / #8326 / #8396 lanes. | 3-4 | Draft |
| Oct 24-31 (post-PR #10577 merge +5-7d, after #8743 soak probe reports green) | Draft "Every Release Was Green. One Host Had Been Failing for 25 Days." post-mortem (Issue #10599, Pillar 2 incident/methodology lane, P2). Sources: 2026-10-19 web2-plugin-mount-fchmodat2 PIR + the three compound learnings (docker-cp client-side untar, accept-vs-verdict peer gate, sink admission rules). X thread + Discord ship per Gap 15 template; HN Tue-Thu only if not adjacent to #8550. | 4-6 | Draft |
| Undated (post-PR #10727 merge +5-7d) | Draft "Test the Migration, Not Just the Schema" methodology piece (Issue #10730, Pillar 2 methodology lane, P2). Sources: PR #10727 + the two compound learnings (copied-template links need plugin-root form; coverage claims need negative controls). No with-merge distribution; HN only if not adjacent to #10636 / #10599 lanes. | 3-4 | Draft |
| Undated (post-PR #10735 merge +5-7d) | Draft "The Map That Only Records What the Agent Saw" methodology piece (Issue #10737, Pillar 2 methodology lane, P3). Sources: PR #10735 + the feature-map convention doc + the basename-substring-census learning. No with-merge distribution; HN only if not adjacent to #10730 / #10636 lanes. | 3-4 | Draft |
| Oct 26-30 (deadline-pinned: within ~2 weeks of the 2026-10-14 Osmani article) | Publish "A Checklist for Trusting AI Work Was Just Published. We Shipped All of It." arc synthesis (Issue #10902, Pillar 2 methodology lane, P1 — the only time-pinned piece in the #10397 arc; the news peg decays fast). Sources: epic #10397 + the five child briefs/learnings. Distribution: blog primary → X thread + Bluesky + Discord via social-distribute; LinkedIn Personal T+4-7d trust-objection angle; HN Tue-Thu submits the technical write-up (epic), never the post. | 4-6 | Blog draft + distribution file + strategy rows |
| Undated (post-#10902 publish, as linked spoke) | Draft "We Audited 102 Guardrails. Only Four Belong in Every Repository." verification-scaffold piece (Issue #10903, Pillar 2 methodology lane, P2). Sources: verification-scaffold SKILL.md + guardrail-audit reference + PR #10744 + the one-regen-gap learning. X thread payload is the 0/56-generic census table; HN Tue-Thu via technical write-up only if the fortnight's slot is free. | 3-4 | Draft |
| Undated (post-#10902 publish, as linked spoke) | Draft "A Property Test That Cannot Fail Teaches Nothing" PBT-guidance piece (Issue #10904, Pillar 2 methodology lane, P3). Sources: PR #10718 + the shipped-guidance-examples learning. X thread; no with-merge distribution; HN only if not adjacent to #10903 / #10730 lanes. | 3-4 | Draft |
| Undated (keyed to the #11237 flag flip +5-7d) | Draft "Auditable, Not Airtight" honest-residuals piece (PR #11115 / #9545, Pillar 2 engineering lane, P3). Sources: ADR-288 amendment (accepted residuals) + the 2026-10-26 Sentry-groups-by-message learning. No with-merge distribution; one X thread at publish. Do not draft before the gates clear. | 4-6 | Draft |
| Undated — keyed to #12600 AND #12597 CLOSED, not before 2026-12-10 | Draft "A Sentence That Says 'X Can't Happen' Is a Promise" (Issue #12607, Pillar 2 methodology lane, P3). Source: the 2026-11-10 enforcement-copy learning. Copywriter drafts; fact-checker confirms both issues closed before scheduling. LinkedIn + Bluesky + Discord; no X, no HN. | 1-2 | Scheduled-on-trigger |
| Undated — not before 2026-12-08 | Draft "The Review Loop Ended When the Tests Said What They Can't Catch" (Issue #12640, Pillar 2 methodology lane, P3). Source: the 2026-11-11 stated-residuals learning. Copywriter drafts; fact-checker confirms the copy rules in the issue before scheduling. X + Bluesky + LinkedIn Personal; no blog, Discord or HN. | 1-2 | Scheduled-on-trigger |
| 2026-12-09 (gate #12656 CLOSED 2026-11-16) | "An Approval Only Covers the Version It Saw" thread (Issue #12658, Pillar 2 methodology lane, P3). Source: PR #12633 + its learning. X thread, Bluesky, LinkedIn Personal; Discord one line; no blog, no HN. Drafted, fact-checked, operator-approved 2026-11-17; `status: scheduled`. | 1-2 | Scheduled |
| Undated — keyed to the last PR of #9421 merging | Draft "Security Updates You Never Have to Think About" founder post (Issue #12710, Blog note lane, P3). Sources: ADR-326 + ADR-327 + the #9421 PR sequence. Add the PR #12873 bastion as one supporting detail (ship Phase 5.5 CMO gate, 2026-11-19): a no-open-doors design, where nothing reaches the host from outside, it calls out only to approved services, and a reviewer approves before it starts. The subject stays "keeping customer data safe with no security team"; no PR or issue numbers in the body; one ADR link at the end. Blog first, then LinkedIn and X (Discord one line). | 3-4 | Blog post + 2 social drafts |
| Undated — keyed to #12854 AND #12863 CLOSED and deployed | Draft "A Deny Rule Has to Cover Every Spelling" cron-containment write-up (Issue #12894, Pillar 2 methodology lane, P3). Sources: PR #12847 + the 2026-11-17 body-file learning; second source PR #13709 + the 2026-12-09 mistake-guard learning (each fix was graded against its own instance, not the class; ADR-342's mistake-guard framing (a deliberate bypass is out of scope), one before/after), only after #13709 merges and the gate holds stable. Frame it as hardening, not a disclosure. Blog first (content-writer), then a 3-tweet thread on X, Bluesky and LinkedIn; HN only once both gates are closed. | 4-6 | Blog post + thread |
| Undated — keyed to the `redirects-dns` dispatch returning 301s AND the 2026-11-18 post-mortem resolved, near 2026-12-16 | Draft "Moving a Domain Between Cloudflare Accounts Doesn't Move Your Zone" post-mortem post (Issue #12989, Pillar 2 methodology lane, P3). Source: PR #12932 + the post-mortem. Blog, X thread, LinkedIn, Discord, one HN submission; redact zone ids and token names; fact-check the zone-move behaviour first. | 1 | Blog post + thread |
| Undated — not before 2026-12-01, keyed to #13018 CLOSED | Draft "A Reviewer's 'This Would Still Pass' Is a Guess One Test Run Settles" thread (Issue #13053, Pillar 2 methodology lane, P3). Source: PR #13017 + the 2026-11-25 panel-predicted-false-greens learning. Next open slot in the weekly testing series. | 1 | Thread |
| Undated — keyed to the credential-broker launch (#11637 shipped) and the C-4 measurement | Draft "How We Sign and Verify a Third-Party Image We Can't Build Ourselves" (Issue #13639): launch-post section or companion post, X and Bluesky thread on the zot finding, Discord build log. Fact-check before any Hacker News or Lobsters post. | 2-3 | Launch-post section + thread |
| Merge of #13112 (2026-11-28) + 0-5 days, no later than 2026-12-12; at least 48h from the #13053 thread | Draft "A CLI Hint on Stderr Can Switch Off Your Script's Branches" PSA thread (Issue #13130, Pillar 2 methodology lane, P3). Draft file: `distribution-content/2026-11-29-gh-stderr-hint-psa.md` (not scheduled). Source: PR #13112 + the 2026-11-28 stderr-hint learning. X thread, Bluesky thread, one Discord message; no blog, no HN, no LinkedIn. | 1 | Thread |
| Merge of #13126 (2026-11-30) + 14-21 days (mid-Dec 2026, after dogfood proposal-queue counts accumulate) | Draft "Why Your AI Team Should Never Rewrite Its Own Playbook Without Asking You First" founder post (Issue #13213, Pillar 2 / Blog note lane, P3). Source: PR #13126 (#12532–#12578) + the 2026-11-30 mutation-env learning. Blog via `soleur:content-writer` + `soleur:marketing:fact-checker` (zero inline code/backticks; one closing link to PR #13126), then X 3-tweet thread, Bluesky, LinkedIn Personal, and Discord `#releases`; optional HN Tue-Thu submits PR #13126 technical write-up only. | 3-4 | Blog post + social set |
| Undated — keyed to #11637 CLOSED (PR-3 merged) AND #13322 settled | Draft "Your 'Nothing References X' Test Is Probably Lying" (PR #13316, Pillar 2 methodology lane, P3). Source: the 2026-12-01 closed-allowlist learning; keep it generic (no proxy, registry or path details). Then social-distribute: X thread, LinkedIn, one of HN or Reddit. | 6-8 | Draft |
| Undated — keyed to post-merge erasure evidence on both web hosts (#13364) AND the DPD 10.3(b) docs PR landing | Release-note lines "Delete your account and every copy goes, on every server" (PR #13387, trust lane, P3). Source: PR #13387 body + the #13364 evidence comments. Nothing published at merge: the claim is unproven until both hosts show it. | 0.5 | Changelog / docs lines |
| Undated — next open week after PR #13545 merges | Draft "Measure an Alarm Before You Tune It" lesson thread (PR #13545, Pillar 2 methodology lane, P3). Source: the PR's firing-rate survey table. X, Bluesky, LinkedIn, Discord; no blog, no HN. Copywriter drafts; fact-checker confirms the three rates against the PR body. | 1 | Thread |
| Not before 2026-12-23 (two weeks after the #12658 thread on 2026-12-09, so it runs as part 2 rather than cannibalizing it) | Draft "'Done, Tested, Checked': Ask What Was Actually Looked At" (PR #13707, Pillar 2 / Blog note lane, P3). Source: the 2026-12-08 every-fix-round-receipt-claimed-more-than-it-checked learning. Blog post plus X thread, Bluesky, LinkedIn Personal, Discord; no with-merge distribution. Copywriter drafts; fact-checker confirms the 4/3/1 sequence against the PR's review record. | 1 | Blog post + distribution file |
| 2026-12-07 (refreshed 2026-12-09 ahead of 2026-12-10 social publish) | Publish "Your Company's Notes Disappear the Moment You Ask in Different Words" (Issue #4199 / Gap 17 Beat 1 benchmark pillar, Pillar 2 / Blog note lane, P2). Sources: `ADR-337`, `learning-retrieval-metrics-2026-05-20.json`, `learning-retrieval-metrics-2026-12-01.json`. Blog drafted and fact-checked (36/36 PASS) + OG image + distribution content (`distribution-content/2026-12-07-company-notes-disappear-when-you-rephrase.md`), fact-refreshed 2026-12-09 to reflect live Stage 3 GA hosted status; HN points to `ADR-337` only. | 3-4 | Blog post + OG image + social set |
| 2026-12-09 (blog publishes on merge; social scheduled 2026-12-11) | Publish "Your AI Team Remembers Past Company Decisions by Meaning" (Gap 17 Beat 2 hosted launch announcement, Pillar 2 / Blog note lane, P2). Founder-approved blog post (`plugins/soleur/docs/blog/2026-12-09-ai-team-remembers-company-decisions-by-meaning.md`) + OG image + edge 301 parity + scheduled distribution (`distribution-content/2026-12-08-kb-semantic-stage3-hosted-ga.md`); HN points to `ADR-337` only. | 1-2 | Blog post + OG image + social set |
| Jun 18-20 | Full SEO/AEO re-audit. Compare against 2026-03-17 baselines. Plan next quarter. | 3-4 | Q2 audit report |

---

## Content Quality Standards

All content must pass these checks before publication:

### Brand Voice

- [ ] No prohibited terms: "AI-powered", "leverage AI", "just/simply", "assistant/copilot", startup jargon ("disrupt", "synergy")
- [ ] Declarative voice, no hedging ("might", "could", "potentially")
- [ ] Founder framed as decision-maker, system as executor
- [ ] Concrete numbers when available (60+ agents, 60+ skills, 420+ PRs)
- [ ] Short, punchy sentences in marketing copy
- [ ] Never called a "plugin" or "tool" (exception: literal CLI commands and technical docs) **[2026-03-22: This rule gains even more force under the delivery pivot. The product is a platform, not a plugin. "Plugin" should only appear in historical context or when referring to the Claude Code plugin specifically as one access surface.]**

### SEO

- [ ] Primary keyword in H1
- [ ] Primary keyword in first 150 words
- [ ] Secondary keywords in H2s
- [ ] Internal links to at least 2 other pages using keyword-rich anchor text
- [ ] Meta title under 60 characters with primary keyword
- [ ] Meta description under 160 characters with primary keyword and CTA
- [ ] JSON-LD Article schema with author, datePublished, dateModified
- [ ] OG image, OG title, OG description

### AEO (AI Engine Optimization)

- [ ] FAQ section with 3-5 questions in conversational format
- [ ] FAQ schema markup (JSON-LD FAQPage)
- [ ] Machine-readable summary in first paragraph (what, who, why)
- [ ] Definitions use "is" format ("Company-as-a-Service is...")
- [ ] Article can be meaningfully excerpted by an AI agent from the first 3 paragraphs alone
- [ ] `updated` frontmatter field set if content has been revised since initial publication
- [ ] Visible "Last Updated" date displayed to users (if `updated` is set)
- [ ] At least 1 external citation on every page (including catalog pages)

### Structure

- [ ] Outline reviewed before drafting
- [ ] H2/H3 hierarchy is logical and scannable
- [ ] Each section can stand alone (AI agents extract sections, not full pages)
- [ ] CTA present (not aggressive -- "Start building" or "See the agents")
- [ ] Word count within target range for piece type

---

## Content Repurposing Strategy

Each pillar article generates derivative content for multiple channels. This maximizes reach per hour of writing.

| Source Article | X/Twitter Thread | Discord Post | IndieHackers Update | HN Submission |
|---------------|-----------------|-------------|-------------------|--------------|
| What Is CaaS? | 7-tweet thread defining the category | Channel post with key points | "What we mean by Company-as-a-Service" | Submit article directly |
| Billion-Dollar Solo Company | Quote thread (Amodei, Altman predictions + Soleur's take) | Discussion prompt: "When does the first solo unicorn happen?" | Building update with thesis link | Submit article directly |
| Autopilot vs. Decision-Maker | Thread: "Two philosophies for AI company operation. One removes you. One amplifies you." | Discussion: "Would you let AI run your company autonomously?" | Position post with Polsia comparison | Submit article directly |
| Agentic Engineering | Before/after thread (vibe coding vs. agentic engineering) | Workflow screenshot + explanation | Technical deep dive post | Submit article directly |

---

## UTM Conventions

All article URLs distributed via social-distribute use platform-specific UTM parameters. Plausible reads these natively from URL query strings — no analytics configuration needed. UTM-tagged traffic appears in the Sources > Campaigns report.

### Parameter Table

| Platform | `utm_source` | `utm_medium` | `utm_campaign` |
|----------|-------------|-------------|----------------|
| Discord | `discord` | `community` | `<article-slug>` |
| X/Twitter | `x` | `social` | `<article-slug>` |
| IndieHackers | `indiehackers` | `community` | `<article-slug>` |
| Hacker News | `hackernews` | `community` | `<article-slug>` |
| LinkedIn | `linkedin` | `social` | `<article-slug>` |
| Bluesky | `bluesky` | `social` | `<article-slug>` |
| Reddit | `reddit` | — | — |

### Rules

- **Slug derivation:** Strip `/blog/` prefix and trailing `/` from the article URL path. Example: `/blog/caas-pillar/` → `caas-pillar`.
- **Reddit exception:** Minimal UTMs (`utm_source=reddit` only). Long marketing-looking URLs risk irreversible domain reputation damage on Reddit's spam filters.
- **Sanitization:** UTM values must contain only `a-z`, `0-9`, hyphens, and underscores.
- **Injection point:** UTM parameters are appended at generation time by the social-distribute skill, not at publish time by content-publisher.sh. This ensures all platforms (including manual channels) get tracked URLs.

---

## Measurement

### Per-Article Metrics (tracked in Plausible)

- Pageviews (first 7 days, first 30 days)
- Time on page (proxy for engagement)
- Scroll depth (if available via Plausible events)
- Referral source breakdown (organic, social, direct)
- Internal navigation (where do readers go after the article?)

### Aggregate Content Metrics (monthly review)

- Total organic visitors from content pages
- Keyword rankings for target terms (manual check using incognito search)
- AEO citations (search "company as a service" in Perplexity, ChatGPT, Google AI Overview -- does Soleur appear?)
- Content-to-install conversion (if trackable)

---

*Updated: 2026-12-01 (cascade from Tier 0/3 no-web CI scan: staleness warning on external figures, multi-harness framing, added Gap 18; no competitor metrics re-verified). Previously: 2026-11-01 (downstream-sync cascade from the blocked 2026-11-01 CI scan, no new web facts: added Gap 19 for the Cofounder-narrowed contrast and Gap 20 for Multica/HumanLayer; adjusted Gaps 1, 5 and 14); 2026-06-08 (cascade from full six-tier CI scan: Gap 5 reframed to autonomous-CaaS pack incl. Polsia $30M/$250M + NanoCorp; added Gap 13 metered-pricing angle and Gap 14 workflow-depth proof pivot); 2026-05-03 (Issue #3108). Sources: competitive-intelligence.md (2026-12-01), brand-guide.md (2026-06-01), business-validation.md (2026-03-22).*

- **verification-scaffold** (#10404, 2026-10-21): new skill installs the audited generic guardrail set (secret-scan, commit-on-main, block-stash, orphan-test) into a user repo's hooks + CI, advisory-first — the "taste compounds" story: Soleur's own guardrail depth, now portable.
- **google-antigravity-support** (PR #10362, 2026-10-26): new harness support for Google Antigravity CLI (`agy`) — the "own your AI team without vendor lock-in" story: run an 8-department AI company on Gemini models while keeping your company's memory in your own repository. **[2026-12-01: hold public Antigravity claims; it is not among the five harnesses named in public copy. See Gap 18.]**
- **merge-queue-batching** (PR #11681, 2026-10-31): queue batching (`max_entries_to_merge` 1→3) plus a deliberate queue-jump path for urgent PRs — the "queue that respects operator judgment" angle: integrated-CI gating kept (unlike admin merges), per-member CLA verification, and an attribution trail for every jump.
