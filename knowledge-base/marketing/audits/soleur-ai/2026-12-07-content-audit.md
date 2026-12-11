---
title: "Content Audit: soleur.ai — 2026-12-07"
date: 2026-12-07
type: content-audit
site: https://soleur.ai
---

# Content Audit: soleur.ai — 2026-12-07

| Item | Detail |
|---|---|
| Date | 2026-12-07 (scheduled CI run, unattended) |
| Scope | Keyword alignment, search-intent match, readability and brand-voice fit for `/`, `/pricing/`, `/getting-started/`, `/blog/`, `/agents/`, `/skills/`, `/about/`, `/vision/`, `/community/`, `/compare/soleur-vs-cursor/`, `/compare/soleur-vs-devin/`, the pillar and role pages (`/company-as-a-service/`, `/ai-agents-for-solo-founders/`, `/ai-cmo/`, `/ai-cto/`, `/solo-founder-ai-stack/`, `/claude-code-plugins/`, `/agentic-engineering/`, `/glossary/`), the 13 blog posts dated 2026-10-23 or later, and the year-stamped posts from the 11-30 sweep. New this run: the December publishing queue in `knowledge-base/marketing/content-strategy.md`, `campaign-calendar.md` and `distribution-content/`. |
| Method | **Source only.** WebFetch on `https://soleur.ai` was refused (`cron-containment: tool class not permitted: WebFetch`). WebSearch was also tried this run and refused the same way. This is the 21st run in a row without a live fetch. "Live" is inferred from source: `eleventy.config.js` and `_data/*.js` have no date filter on blog collections, and there is no `*.11tydata.*` file under `plugins/soleur/docs/`. So every post file in `blog/` with a date on or before today is treated as published. Every finding below was re-checked this run with Read, Grep and Glob. No finding is carried forward on trust alone. |
| Brand guide | `knowledge-base/marketing/brand-guide.md` was read: Identity, Voice (Do's and Don'ts, Audience Voice Profiles, Value Proposition Framings), Channel Notes > Website / Landing Page (including the 2026-10-06 hero CTA test notes) and Channel Notes > Blog (Reader, Search, Jargon limits, Proof points, Call to action, Distribution, Scope). All rewrites use the **general register**: founder first; no "plugin", "harness", "AI-powered", "just" or "simply"; no exact agent counts in static prose; trust scaffolding wherever output quality is promised. |
| Prior audit | [2026-11-30-content-audit.md](./2026-11-30-content-audit.md) (rewrite text for R-1a to R-1g and R-3 to R-22 lives there and in [2026-11-23-content-audit.md](./2026-11-23-content-audit.md#rewrite-suggestions)) |
| Out of scope | JSON-LD validity, meta-tag mechanics, sitemap, `llms.txt` and OG files belong to seo-aeo-analyst. JSON-LD *text* is assessed only for what it says, because answer engines quote it word for word. This is a content audit, so no SAP or 8-component AEO scorecard is produced (see the 11-30 AEO audit). |

Priority key: **P0** = wrong or misleading on a primary surface now, or a pre-declared revert trigger is met. **P1** = high impact; blocks discoverability or conversion for the ICP. **P2** = medium; an accuracy or alignment gap. **P3** = low; polish.

## Executive Summary

**The site's copy has not changed since 2026-11-30.** Every string quoted as evidence in the 11-30 report is still in source. Two things changed only because of the date. The 12-03 post is now correctly live, which closes A3 and removes N6's current exposure. The year-end and queue deadlines moved closer. This run found two new problems in the publishing pipeline and wider evidence for three open findings.

**Top 5 findings:**

1. **N5 + B1 (P0 + P1): the homepage still speaks developer, and the hero-test review is now 34 days overdue.** The hero (`landing-hero-install-note`, `landing-hero-plan`) still says "coding harness", lists 5 tools and mentions "Anthropic API key". **New evidence:** three homepage FAQ answers repeat the same register in visible text and in FAQPage JSON-LD. "How does Soleur differ from Cursor…" says "ships as a plugin for your own coding harness". "Is Soleur free?" says "runs inside your own coding harness". "How do I get started?" says "run `/soleur:go` inside your own harness … Each harness uses its own entry command". The brand guide's 2026-10-06 note still shows "Review date: 2026-11-03" with no outcome, and its "hero copy drifts toward developer register" revert trigger is still met. New rewrite R-1h covers the FAQ answers.
2. **F14 + E2 (P1 + P2, WORSE): no blog post is scheduled, and the next planned one breaks the Blog rules.** No new post file has appeared in 35 days (same 13 files since 11-02). The last post went live 12-03. `content-strategy.md` holds no founder search piece: no R-17 hub and no R-21 2027 tools guide ("2027" and "trusting-ai-work" return 0 hits). Its only blog-bound item is a developer post-mortem, "Moving a Domain Between Cloudflare Accounts Doesn't Move Your Zone" (around 12-16). That post is planned with an HN submission, which the Blog Reader, Search and Distribution rules do not allow.
3. **E1 (P2, NEW): the 12-09 social thread sends founders to the developer-register homepage.** "An Approval Only Covers the Version It Saw" is scheduled to post on X, Bluesky, LinkedIn Personal and Discord. Its topic, whether you can trust AI work, is exactly the reader's problem. All 4 links point to `soleur.ai/?utm_…`, there is no matching blog post, and the hero those links land on fails N5.
4. **D1 + D2 + D3 (P2, WORSE, evidence widened): 25 days until "2026" goes out of date.** All 6 seoTitles with "(2026)" or "The 2026 Guide" are unchanged. **New evidence for D3:** `/company-as-a-service/`, a primary pillar, says "why 2026 is the year the category emerges" and quotes Amodei's "as soon as 2026". The 2026-05-12 `company-as-a-service-platform` post repeats "as soon as 2026". The `pillars.js` series description ("…billion-dollar company in 2026…") could change today and still has not.
5. **B2 + F4 + F17 (P1/P3): commercial pages still end on a terminal command, cite Cursor's revenue, and use an unsourced "70%".** `claude plugin install soleur` still closes compare-cursor, compare-devin, CaaS and the AI-agents pillar. "Cursor reached" is still on 3 pages. **Evidence widened for F17:** "roughly 70% of company work" appears on `/ai-agents-for-solo-founders/` 3 times, including a FAQPage JSON-LD answer, plus on `/agentic-engineering/`, `/glossary/` and `/claude-code-plugins/`.

**Headline counts:** 1 P0, 12 P1, 22 P2, 15 P3 (50 active).

- From 11-30: 49 active findings carried in.
- Resolved: 1 (A3).
- Reclassified: 1 (N6, P0 to P2; its current exposure is zero).
- Worse with time: 6 (B1, F14, D1, D2, D3, N1).
- Evidence widened: 3 (N5, D3, F17).
- Unchanged: the rest.
- New: 2 (E1, E2).
- Fixed by a source edit: 0, for the 9th cycle in a row.

## Delta vs 2026-11-30

Status key: **RESOLVED**, **UNCHANGED**, **WORSE** (still open, with more exposure or urgency), **WIDENED** (still open, with more evidence found), **RECLASSIFIED**, **UNVERIFIABLE**.

### Resolved

| Prior ID | Prior P | Finding | Status 12-07 | Evidence |
|---|---|---|---|---|
| A3 | P2 | 11-19 post links to a future post | **RESOLVED (by date)** | `2026-11-19-first-we-made-green-mean-something.md` links `alarm-passed-every-rehearsal`. That post's date (2026-12-03) is now in the past, so the link resolves. The underlying risk is tracked under N6. |

### Reclassified

| Prior ID | Prior P | New P | Finding | Evidence |
|---|---|---|---|---|
| N6 | P0 | **P2** | Future-dated posts go live early | No file in `plugins/soleur/docs/blog/` is dated after 2026-12-07, so current exposure is zero. The gate is still missing: there is no date filter in `eleventy.config.js` or `_data/`, and no `blog.11tydata.js`. Downgraded because nothing is exposed today. If any post is merged with a future date (for example the ~12-16 post-mortem, E2), it goes back to P0. |

### Worse (time-driven)

| Prior ID | P | Finding | Status 12-07 | Evidence |
|---|---|---|---|---|
| B1 | P1 | Hero-test review passed without an outcome | **WORSE** (34 days overdue; was 27) | `brand-guide.md`, `[2026-10-06 Homepage hero CTA test]`: "Review date: 2026-11-03". No outcome line. The developer-register revert trigger is still met (N5). |
| F14 | P1 | Founder gap pieces unpublished; queue empty | **WORSE** | Same 13 post files dated 10-23 to 12-03. That is 35 days without a new post file (inferred from file-set sweeps, not commit history), and 4 days since the last publish date. 0 of 4 founder gap pieces exist. The December plan is social threads plus one developer post-mortem (see E2). |
| D1 | P2 | "2026" in evergreen seoTitles | **WORSE** (25 days left; was 32) | Unchanged in `ai-agents-for-solo-founders.njk`, `solo-founder-ai-stack.njk` (seoTitle, meta and hero tagline "in 2026"), `ai-cmo.njk`, `ai-cto.njk`, `claude-code-plugins.njk` and `agentic-engineering.njk`. CaaS body: "possible in 2026 that were not possible before". |
| D2 | P2 | "2026" locked into post titles and slugs | **WORSE** (25 days left) | `2026-06-15-best-ai-tools-for-solo-founders-2026.md` is unchanged. No 2027 edition is drafted or calendared. |
| N1 | P2 | `last_updated: 2026-10-22` not backed by a fact review | **WORSE** (46 days old; was 39) | Still on `index.njk`, `pricing.njk`, `vision.njk`, `getting-started.njk`, `about.njk`, `compare-soleur-vs-cursor.njk` and `compare-soleur-vs-devin.njk`. Note: `index.njk` also carries it (7 files, not 6). |
| N9 | P2 | Empty visible FAQ on the 11-04 post | **UNCHANGED** (live 33 days) | "## Frequently asked questions" is still followed directly by `<script type="application/ld+json">`. |

### Widened (more evidence found this run)

| Prior ID | P | What is new | Evidence |
|---|---|---|---|
| N5 | P0 | 3 homepage FAQ answers (visible and JSON-LD) repeat the developer register. R-1c and R-1f did not fully cover them. | `index.njk` FAQ: "How does Soleur differ from Cursor or GitHub Copilot?" ends "Soleur ships as a plugin for your own coding harness — Claude Code, Grok Build, Codex, Devin CLI, or OpenCode". "Is Soleur free?" says "It runs inside your own coding harness — …" and "Hosted plans use your own Anthropic API key". "How do I get started?" says "run `/soleur:go` inside your own harness … signed in with your Claude plan or an Anthropic API key on Claude Code … Each harness uses its own entry command". See R-1h. |
| D3 | P2 | The prediction framing also appears on a primary pillar page and on a third post. | `company-as-a-service.njk`: "…and why 2026 is the year the category emerges." and "…would certainly happen, as soon as 2026; Inc. reported that he later put the probability at 70-80%." `2026-05-12-company-as-a-service-platform.md` also has "as soon as 2026". Plus the prior evidence: the 04-21 post (×3, including FAQ and JSON-LD) and `_data/pillars.js` ("How one person builds a billion-dollar company in 2026 — …"). |
| F17 | P3 | The unsourced "70%" claim is on more pages than recorded. The compare-cursor instance was not found this run. | "the other 70% of running a company" (`pricing.njk`, visible and JSON-LD). "the 70% of work that is not the founder's unique edge" and "the roughly 70% of company work…" (`ai-agents-for-solo-founders.njk`, body, visible FAQ and JSON-LD). Also in `agentic-engineering.njk` (×2), `glossary.njk` and `claude-code-plugins.njk`. "420+ PRs across all 8 domains" is still in `pricing.njk`. Neither "70%" nor "420" was found in `compare-soleur-vs-cursor.njk`; without `git log` it is UNVERIFIABLE whether that was removed or wrongly listed before. Priority unchanged, but fix the `/ai-agents-for-solo-founders/` JSON-LD answer first, because answer engines quote it word for word. |

### Unchanged (re-verified by grep this run)

C1, B2, F11, F3, F1, F2, F4, F5, F7, F6, C2, A1, A2, B4, A4, B3, F9, F10, F12, F8, F13, N8, N10, N11, F15, F16, F18, F19, N2, N3, N4, N12, N13, N14, #9109, A6, B5. A5 is still UNVERIFIABLE (needs `git log`). The evidence still in source:

- `getting-started.njk`: seoTitle "…Install Your AI Organization in Two Commands"; meta "Install Soleur in two commands…"; section label "Source-available. Install in your own harness."; "Runs on agentic coding harnesses"; 6 per-tool blocks (F3, F11).
- `blog.njk`: seoTitle "Soleur Blog — Company-as-a-Service, Agentic Engineering, …", `<h1>Blog</h1>`, "Engineering Deep Dives" (pill and section) (F1, F2).
- `skills.njk`: `title: Soleur Skills`, `<h1>Agentic Engineering Skills</h1>`; FAQ "Run `/soleur:go`…" (F6).
- `index.njk`: meta "Company-as-a-Service for solo founders. AI agents across 8 departments…"; "This Is the Way"; "running autonomously on your command"; "wearing 9 hats who want to hand off 8 of them" (visible and JSON-LD) (F7, F18, N2, F5).
- `pricing.njk`: "Your AI organization is ready." (hero), "autopilot", "ready to sign", "70%" ×2, "420+" (N4, F10, F17).
- `agents.njk`: "is trained" ×3, "within Claude Code" ×2, `last_updated: 2026-06-01` (F12, F19).
- `vision.njk`: "GPT-4o"; "running autonomously on command"; FAQ "on whichever model provider each harness is configured with" (F9, N2, A1).
- `about.njk`: "running in Claude Code" (F15).
- `ai-cmo.njk`: "$240K" in the seoTitle and "$290K" in the meta (F8).
- "Role Cluster" on `ai-cmo`, `ai-cto` and `solo-founder-ai-stack` (N13).
- "Cursor reached" on `compare-soleur-vs-cursor`, `company-as-a-service` and `ai-agents-for-solo-founders` (F4).
- `claude plugin install soleur` closes `compare-soleur-vs-cursor`, `compare-soleur-vs-devin`, `company-as-a-service` and `ai-agents-for-solo-founders` (B2).
- `compare-soleur-vs-devin.njk`: "Claude Code environment", "compound step" ×3, meta "dropped from 500 to 20 dollars a month" (B3).
- `community.njk`: seoTitle "Community — Soleur", `<h1>Community</h1>`, "The platform ships as a plugin for Claude Code, Grok Build, Codex, Devin CLI, and OpenCode" (F13, A1).
- `_data/site.json`: "Claude Code Plugins" in the nav; "Known external tools" in the footer (B5, N3).
- The legal pages still list "Claude Code, Grok Build, Codex, and Devin CLI" (C2).
- Antigravity post: "on Gemini models" (meta), "Gemini 2.5 Pro" ×2 (A2, B4).
- Vendor post: "any model they choose" (meta), "eliminates that risk", "67 specialist" (A4).
- 11-19 post: "nearly 700", "twelve merges". The FAQ "Can an automated check itself be wrong?" is also in the 10-27 post (N10, N11).
- 11-03 post: "It was the third time" ×2 (N14).
- 10 posts from 10-23 onward carry `pillar: billion-dollar-solo-founder`; 9 also carry `- pillar` in tags (N8, A6). `_data/pillars.js` has no `trusting-ai-work` entry, and no hub post exists (C1).

### New this run

- **E1 (P2):** the 12-09 thread "An Approval Only Covers the Version It Saw" (`distribution-content/2026-12-09-an-approval-only-covers-the-version-it-saw.md`, `status: scheduled`) is on-topic for founders. It is the trust question R-17 targets. But its 4 links go to the homepage, and no article matches it. Founder traffic from LinkedIn and X will land on a hero that says "coding harness" and lists 5 tools.
- **E2 (P2):** the December plan in `content-strategy.md` has no founder search piece. The only blog-bound item, the Cloudflare zone-move post-mortem (Issue #12989, around 12-16), is a developer topic. It plans a blog post, an X thread, LinkedIn, Discord and an HN submission. Under the Blog note it must be re-angled to the founder's problem ("in an unattended run, always re-angle"), with the technical half on GitHub, and HN gets the technical write-up, not the post. If it merges with a future date, N6 goes back to P0.

## Prioritized Findings

| ID | Priority | Page | Finding | Recommendation |
|---|---|---|---|---|
| N5 | **P0** | `/`, `/pricing/` | Developer register in the hero (2 lines), 3 homepage FAQ answers (visible and JSON-LD), the section description, the "Go deeper" link text, and the pricing FAQ | Apply R-1a to R-1h in one PR. (#11133) |
| B1 | P1 | brand guide → `/` | Hero-test review **34 days** overdue, no outcome, a revert trigger met | Record keep, revert or extend under the 2026-10-06 note. If kept, ship R-1 as the condition. |
| F14 | P1 | `/blog/` | 35 days without a new post file; nothing scheduled after 12-03; 0 of 4 gap pieces | Put R-17 (hub) on the calendar for the week of 12-14 and R-21 (2027 tools edition) for 12-28. (#8466) |
| C1 | P1 | 10 series posts | Series titles in developer register; no founder search entry point | R-17 + R-18. (#13020) |
| B2 | P1 | compare-cursor, compare-devin, CaaS, AI-agents pillar | Pages end on a terminal install that works for 1 of 6 tools | R-11: waitlist button plus a plain link to getting-started. (#12794) |
| F11 | P1 | `/getting-started/` | "Install in your own harness", "agentic coding harnesses", 6 install blocks before any founder framing | R-3 layout. (#2669) |
| F3 | P1 | `/getting-started/` | seoTitle and meta promise "two commands", which is true for Claude Code only | R-3. (#9107) |
| F1 | P1 | `/blog/` | seoTitle targets "Agentic Engineering"; H1 is "Blog" | R-4. (#9104) |
| F2 | P1 | `/blog/` | Founder posts are filed under "Engineering Deep Dives" | Add a "Running Your Company" category. (#9105) |
| F4 | P1 | compare-cursor, CaaS, AI-agents pillar | "Cursor reached…" states a competitor's revenue as fact (brand Don't) | Attribute it in the sentence, or use funding or valuation. (#7179) |
| F5 | P1 | `/` FAQ + posts | "wearing 9 hats who want to hand off 8" | R-1d. (#8462) |
| F7 | P1 | `/` | Meta leads with "Company-as-a-Service", against the brand's own framing test (CaaS is "not suitable for headlines or first-contact") | R-1a. (#9112) |
| F6 | P1 | `/skills/` | Title "Soleur Skills"; H1 "Agentic Engineering Skills" | R-5. (#5601) |
| E1 | P2 | 12-09 social thread → `/` | **NEW.** A founder-trust thread on 4 channels lands on the developer-register homepage; no matching article | Before 12-09, point the 4 UTM links to `/blog/alarm-passed-every-rehearsal-never-rings/` (the nearest founder post on trusting AI work). Keep the UTM parameters and do not change any copy. If the links stay on `/`, this is one more reason to ship R-1 first. |
| E2 | P2 | `content-strategy.md` December plan | **NEW.** No founder search piece is scheduled. The only blog item (zone-move post-mortem, ~12-16) is a developer topic with an HN submission | Re-angle per the Blog note, for example "When You Move Your Website, the Address Book Doesn't Come With It" (what a founder checks before switching hosting providers). Put the technical write-up on GitHub. Submit the GitHub write-up, not the post, to HN. Add R-17 and R-21 to the calendar. |
| D1 | P2 | 6 evergreen seoTitles + CaaS body + solo-stack meta and hero | "2026" goes out of date in 25 days | R-20 in the first week of January, with a fact review per page. Drop the year from H2s and body now. |
| D2 | P2 | `best-ai-tools-for-solo-founders-2026` + 4 other posts | Year locked by the Blog Scope rule | R-21 (new 2027 edition, late December). |
| D3 | P2 | 04-21 post (body, FAQ, JSON-LD), 05-12 post, `/company-as-a-service/`, `pillars.js` | Amodei's "as soon as 2026" is written as still pending; "why 2026 is the year the category emerges" | R-22. Change `pillars.js` now. Change the CaaS page and posts in January after a fact-checker pass. |
| N6 | P2 | `/blog/` | **RECLASSIFIED from P0.** Exposure is zero today, but the date gate is still missing | Exclude `date > now` from `collections.blog`, the feed and the sitemap; add a daily scheduled deploy. Back to P0 the moment a future-dated post merges. (#11132) |
| C2 | P2 | legal pages | Product scope lists 4 tools | Hand off to legal-compliance-auditor. (#13021) |
| A1 | P2 | site-wide | Tool count is 6 (getting-started), 5 (home, pricing, vision, community) or 4 (legal) | R-14: keep one list, on getting-started only. |
| A2 | P2 | Antigravity post | "on Gemini models" meta; install-first; "harness" | R-8, R-13; put the waitlist first. (#12459) |
| B4 | P2 | Antigravity post (FAQPage) | "Gemini 2.5 Pro" is unsourced and aging | R-13. |
| A4 | P2 | Vendor-lock-in post | "any model they choose", "eliminates that risk", "67 specialist agents" | R-9; "removes that dependency"; "your AI team". |
| B3 | P2 | `/compare/soleur-vs-devin/` | "Claude Code environment"; "compound step" ×3; price-cut framing from April 2025 | R-12. (#12795) |
| F9 | P2 | `/vision/` | "GPT-4o" routing presented as shipped | Put it in roadmap tense or remove it. (#9500) |
| F10 | P2 | `/pricing/` | "ready to sign", "autopilot" | "ready for your review"; "kept current". (#9111) |
| F12 | P2 | `/agents/` | "is trained" ×3; "within Claude Code" ×2 | "set up for one function". (#13022) |
| F8 | P2 | `/ai-cmo/` | $240K (seoTitle) vs $290K (meta) | Use one sourced figure; land it with D1. (#9499) |
| F13 | P2 | `/community/` | Generic title and H1 | "Soleur Community — Build With Other Solo Founders". |
| N1 | P2 | 7 core pages | `last_updated: 2026-10-22` is 46 days old | Change the date only in the PR that fixes the facts. (#11138) |
| N8 | P2 | 10 series posts | Wrong series box | R-18. |
| N9 | P2 | 11-04 post | Visible FAQ heading with no questions | R-15. |
| N10 | P2 | 11-19 post | Repeats a FAQ question from 10-27 | Answer it differently, or link to 10-27. |
| N11 | P2 | 11-04, 11-19 posts | "Idempotence is a property." undefined; engineering metrics as proof points | Define it in the same sentence; fact-level edit. |
| F15 | P3 | `/about/` | "running in Claude Code" | "running today in the AI tools founders already use". |
| F16 | P3 | `/agentic-engineering/`, `/glossary/`, CaaS, `/vision/` | "Definitive"; "coined" origin lines disagree | Use one origin line everywhere. |
| F17 | P3 | `/pricing/`, `/ai-agents-for-solo-founders/` (incl. JSON-LD), 3 developer pages | Unsourced "70%"; "420+ PRs" (an engineering metric on a founder page) | Source it or reword ("most of the work that isn't your unique edge"); drop "420+ PRs". |
| F18 | P3 | `/` | "This Is the Way" | "The Problem". |
| F19 | P3 | `/agents/`, `/skills/` | `last_updated` from June | Re-date after F6 and F12. |
| N2 | P3 | `/`, `/vision/` | "running autonomously on your command" (contradicts "Human-in-the-loop" 60 words earlier) | "…working on your direction, with your approval". |
| N3 | P3 | footer | "Known external tools" | Move to a developer group. |
| N4 | P3 | `/pricing/` | "Your AI organization is ready." above a waitlist | "…is almost ready." |
| N12 | P3 | 10-23 hub post | Superlative and overclaim | Fact fixes only. |
| N13 | P3 | ai-cmo, ai-cto, solo-founder-ai-stack | "Role Cluster" label | "Founder Guide". |
| N14 | P3 | 11-03 post | "It was the third time" twice | Keep one. |
| #9109 | P3 | several | Lifecycle described 3 ways | "plan, build, review, remember". |
| A5 | P3 | 10-23, 10-26 posts | Possibly backdated (UNVERIFIABLE) | Verify with git history interactively. |
| A6 | P3 | 9 series posts | `tags: - pillar` unused | Remove. |
| B5 | P3 | global nav | "Learn" mixes developer pages with founder guides | R-16. |

## Per-Page Analysis

Readability is judged against the general register (a founder who uses ChatGPT and Notion but does not code), because no rendered page could be fetched for a readability score.

| Page | Title / H1 | Detected target keywords | Keyword alignment | Search intent match | Readability / voice | Issues |
|---|---|---|---|---|---|---|
| `/` | "Soleur — AI Agents for Solo Founders \| Every Department, One Platform" / "Stop hiring. Start delegating." | AI agents for solo founders; Company-as-a-Service; coding harness; plugin; MCP; Anthropic API key | **Strong** title and H1. **Weak** meta (leads with CaaS, F7). | Commercial / navigational: matched by the title; diluted by install-first copy | **Weak.** The pain-point H1 and the trust line ("Human-in-the-loop. Your expertise, amplified.") are on-brand. The next 3 elements put "coding harness", 5 tool names and "Anthropic API key" in front of the visitor. 3 FAQ answers repeat the same terms, and answer engines quote them word for word. | N5 (P0); B1, F5, F7 (P1); A1, N1 (P2); F18, N2 (P3) |
| `/pricing/` | "Pricing — AI Agents for Solo Founders \| Soleur" / (unchanged) | AI agents pricing; $49/month; 8 departments | **Good** | Transactional: matched | **Mixed.** Clear tiers; "harness" in a FAQ (visible and JSON-LD); "autopilot", "ready to sign"; "420+ PRs" is an engineering metric on a founder page | N5 (P0); F10, A1, N1 (P2); F17, N4 (P3) |
| `/getting-started/` | "Get Started with Soleur — Install Your AI Organization in Two Commands" / "The AI that already knows your business." | install Soleur; two commands; harness; per-tool commands | **Misaligned.** The seoTitle promises "two commands" (true for 1 of 6 tools). The H1 uses the memory-first variant, which is good. | Navigational / transactional: the hero leads with the waitlist (good). The page then turns into a 6-tool install manual. | **Weak below the hero.** `/soleur:go`, `$soleur:go` and `/go` appear in visible text and JSON-LD; "Every harness needs its own session" | F3, F11 (P1); A1, N1 (P2) |
| `/blog/` | "Soleur Blog — Company-as-a-Service, Agentic Engineering, …" / "Blog" | agentic engineering; CaaS | **Misaligned** with the Blog Search rule (developer query in the title) | Informational: the founder intent is not named | Founder posts are filed under "Engineering Deep Dives" | F1, F2, F14 (P1); N6 (P2) |
| `/agents/` | "{{ stats.agents }} AI Agents for Solo Founders — Every Department \| Soleur" | AI agents for every department | **Good** title | Commercial / informational: matched | "is trained" ×3 suggests model training; "within Claude Code" ×2 | F12 (P2); F19 (P3) |
| `/skills/` | "Soleur Skills" / "Agentic Engineering Skills" | agentic engineering | **Misaligned.** Brand glossary: Skills = "workflows the AI team follows" | Navigational: weak | `/soleur:go` and "Skill tool in Claude Code" in the FAQ | F6 (P1); F19 (P3) |
| `/about/` | "About Jean Deruelle" | founder of Soleur; CaaS | **Good** (entity page) | Navigational: matched | "running in Claude Code" | N1 (P2); F15 (P3) |
| `/vision/` | "Soleur Vision: Company-as-a-Service" | CaaS vision | **Adequate** | Informational: matched | "GPT-4o" written as shipped; "running autonomously on command"; FAQ "each harness is configured with" | F9, A1, N1 (P2); N2, F16 (P3) |
| `/community/` | "Community — Soleur" / "Community" | community | **Weak** (generic) | Navigational | "ships as a plugin for Claude Code, …" (acceptable for contributors, but the tool list is stale) | F13, A1 (P2) |
| `/compare/soleur-vs-cursor/` | "Soleur vs Cursor: AI Code Editor vs AI Organization \| Soleur" | Soleur vs Cursor | **Strong** | Commercial: matched | Fair framing. Asserts Cursor's revenue; ends on a terminal install | B2, F4 (P1); N1 (P2) |
| `/compare/soleur-vs-devin/` | "Soleur vs Devin: Autonomous Coding Agent vs AI Organization \| Soleur" | Soleur vs Devin; Devin price | **Strong** title; the meta's price-cut framing is 20 months old | Commercial: matched | "Claude Code environment", "compound step" ×3; terminal ending | B2 (P1); B3, N1 (P2) |
| `/company-as-a-service/` | "Company-as-a-Service (CaaS) — The AI Platform for Solo Founders \| Soleur" | CaaS; company as a service | **Strong** (category definition page) | Informational: matched; well cited (Inc., Anthropic) | "/soleur:go" in body; "why 2026 is the year the category emerges"; "possible in 2026"; Amodei "as soon as 2026"; Cursor revenue; terminal ending | B2, F4 (P1); D1, D3 (P2) |
| `/ai-agents-for-solo-founders/` | "AI Agents for Solo Founders: The 2026 Guide to Delegating Every Department \| Soleur" | AI agents for solo founders (primary) | **Strong**, but the year expires in 25 days | Informational / commercial: matched | Meta uses the pain-point framing (on-brand). Unsourced "70%" ×3, including JSON-LD; Cursor revenue; terminal ending | B2, F4 (P1); D1 (P2); F17 (P3) |
| `/ai-cmo/`, `/ai-cto/` | "…(2026) \| Soleur" | AI CMO, AI CTO, cost | **Good** keywords; $240K vs $290K conflict | Commercial: matched | "Role Cluster" label | D1, F8 (P2); N13 (P3) |
| `/solo-founder-ai-stack/` | "Solo Founder AI Stack: The 7 Tools to Replace a 20-Person Team (2026) \| Soleur" | solo founder AI stack | **Good**; year in seoTitle, meta and hero | Commercial: matched | "Role Cluster" | D1 (P2); N13 (P3) |

### Blog posts (10-23 to 12-03, plus year-stamped posts)

| Post (date) | Status since 11-30 | Notes |
|---|---|---|
| Alarm (12-03) | **Now correctly live** (date passed) | Still the model founder post. The seoTitle "Your Error Alerts Can Pass Every Test and Never Fire" names the founder's worry. The opening ("Somewhere in your business there is an alarm you were told works") meets the Blog note's "recognize their own week" test. Only N8 (wrong series box) applies. It is the best landing target for the 12-09 thread (E1). |
| Green (11-19), Flaky test (11-17), Migration (11-10), Maps (11-05, 11-12), Property tests (10-29, 11-03), Guardrails (10-27) | none | Titles locked under the Scope rule (C1). N10, N11, N14 still present. |
| Recurring job (11-04) | none | N9: empty visible FAQ, live 33 days. |
| Antigravity (10-26), Vendor lock-in (10-23) | none | A2, B4, A4. |
| `best-ai-tools-for-solo-founders-2026` (06-15) | none | D2; the 2027 edition (R-21) is not on any calendar. |
| `one-person-billion-dollar-company` (04-21), `billion-dollar-solo-founder-stack` (04-22), `company-as-a-service-platform` (05-12) | **05-12 newly in scope** | D3: "as soon as 2026" in 04-21 (×3, FAQ and JSON-LD) and in 05-12. |

**Searchable vs shareable:** 3 founder-searchable posts in the 10-23 to 12-03 set (vendor lock-in, recurring job, alarm), 1 announcement, 9 build-in-public series posts. The December plan is all social threads with no blog home, plus one developer post-mortem. There is still no shareable blog piece. The year-end option from R-21 ("What an AI team did for one founder in 2026", using only numbers a founder can check) would be the first, and it could also host the 12-09 thread's story (E1).

## Keyword Notes

WebSearch was refused this run, so there is no new volume or difficulty data. The keyword set still dates from 2026-05-25 (196 days old). Relevance is judged against the Blog note's reader.

| Keyword / query | Intent | Relevance | Currently targeted by | Note |
|---|---|---|---|---|
| can I trust AI output / how to check AI work | Informational | High | 12-03 post (partly); 12-09 thread (social only) | Still the top unclaimed founder query. R-17. E1 shows the topic already exists in social form. |
| best AI tools for solo founders 2027 | Commercial | High | None | Year-modified listicles usually roll over in late December. R-21 should publish by 12-28. |
| AI agents for solo founders (2027) / solo founder AI stack | Commercial / informational | High | `/ai-agents-for-solo-founders/`, `/solo-founder-ai-stack/` | Pages can be updated. R-20 in the first week of January. |
| one-person billion-dollar company (did it happen?) | Informational | Medium | 04-21, 04-22, 05-12 posts; `/company-as-a-service/` | On 01-01 the query shifts from "when" to "did it happen". R-22. |
| company as a service | Informational | High (brand category) | `/company-as-a-service/` | Strong page. Its "2026 is the year" framing needs R-22 in January. |
| what to check before moving website hosting | Informational | Medium | None | **New.** The founder angle for the E2 post-mortem. |
| AI vendor lock-in | Informational / commercial | High | Vendor-lock-in post | Unchanged. |
| Soleur vs Cursor / Soleur vs Devin / Devin alternative | Commercial | High | Compare pages | Unchanged; fix B2 and F4. |
| AI CMO cost / AI CTO | Commercial | High | Role pages | Fix F8 with D1. |
| Claude Code plugins / agentic engineering | Navigational (developer) | Low for the ICP | Nav, blog seoTitle, skills H1, 2 pages | Keep these pages, but off founder-first surfaces. |

## Rewrite Suggestions

All rewrites use the general register and were checked against the Voice Do's and Don'ts: no "plugin" or "harness" outside literal commands, no "just" or "simply", declarative statements, founder as the decision-maker, trust scaffolding kept. R-1a to R-1g, R-3 to R-5, R-8, R-9, R-11 to R-22 from the [11-30](./2026-11-30-content-audit.md#rewrite-suggestions) and [11-23](./2026-11-23-content-audit.md#rewrite-suggestions) audits still apply word for word. The P0 rewrites are restated here so one PR can ship them. R-1h, R-23 and R-24 are new.

| ID | Page | Element | Current | Suggested | Rationale |
|---|---|---|---|---|---|
| R-1a | `/` | Meta description | "Company-as-a-Service for solo founders. AI agents across 8 departments — engineering, marketing, …" | "Stop hiring, start delegating. Your AI team covers marketing, legal, finance, operations, sales, support, product and engineering, and remembers your business." | F7. Pain-point framing is the brand's primary first-contact message. |
| R-1b | `/` | Hero install note | "Source-available. Runs inside your own coding harness — Claude Code, Grok Build, Codex, Devin CLI, or OpenCode; you pay for your own model usage." | "Free and source-available. Runs inside the AI workspace you already use, such as Claude Code or Codex. You pay only for your own model usage." | N5, A1, B1 trigger. |
| R-1c | `/` | Section description | "Soleur ships as a plugin for your own coding harness — …" | "Soleur works inside the AI tools you already use, and connects to your other software through the Model Context Protocol (MCP), the open standard for linking AI to outside tools." | Brand Don't: "plugin". MCP is defined in the same sentence. |
| R-1d | `/` | FAQ "Who is Soleur for?" (visible and JSON-LD) | "Solopreneurs and solo founders wearing 9 hats who want to hand off 8 of them." | "Solo founders doing 8 jobs who want help with 7 of them." | F5. Matches the brand's primary pitch. |
| R-1e | `/pricing/` | FAQ "Is there a free version?" (visible and JSON-LD) | "You run it inside your own harness — Claude Code, Grok Build, Codex, Devin CLI, or OpenCode — and pay for your own model usage." | "You run it inside the AI workspace you already use, and pay for your own model usage. Setup for each supported tool is on the getting started page." | N5, A1. |
| R-1g | `/` | `landing-hero-plan` paragraph | "Self-hosted runs inside your own Claude Code, Grok Build, Codex, Devin CLI, or OpenCode — signed in with your Claude plan or an Anthropic API key …; each harness has its own setup guide…" | "The free version runs inside the AI tool you already use, with your own AI subscription or account. The [getting started page](/getting-started/) walks you through setup for each one." | N5, A1. |
| **R-1h** | `/` | 3 FAQ answers (visible **and** FAQPage JSON-LD) | (a) "How does Soleur differ from Cursor or GitHub Copilot?": "…Soleur ships as a plugin for your own coding harness — Claude Code, Grok Build, Codex, Devin CLI, or OpenCode — and is built on the Model Context Protocol (MCP)…" (b) "Is Soleur free?": "It runs inside your own coding harness — Claude Code, Grok Build, Codex, Devin CLI, or OpenCode — so you pay for your own model usage. … Hosted plans use your own Anthropic API key, billed by Anthropic to you." (c) "How do I get started?": "Get the self-hosted version and run `/soleur:go` inside your own harness — … Each harness uses its own entry command…" | (a) "…Your legal agent knows your compliance posture. Soleur works inside the AI tools you already use and connects to your other software through the Model Context Protocol (MCP), the open standard for linking AI to outside tools." (b) "…every agent, every skill, every department. It runs inside the AI workspace you already use, so you pay only for your own model usage. The hosted version (coming soon) adds managed infrastructure, a web dashboard and email support; [see pricing](/pricing/) for plan details. Hosted plans use your own AI account, billed directly to you by the AI provider." (c) "Join the waitlist for the hosted version, or get the free version today: the [getting started page](/getting-started/) walks you through setup in the AI tool you already use. Then describe what you need in plain words — validate a business idea, draft legal documents, run a competitive analysis, build a feature — and Soleur routes it to the right specialist. You review and approve before anything ships." | **New.** N5 evidence widened. FAQ answers are what answer engines quote. Removes "plugin", "harness", the command name and the 5-tool list (A1). Puts the waitlist first (the hosted CTA the 2026-03-22 note requires). Adds trust scaffolding ("You review and approve"). |
| R-3 | `/getting-started/` | seoTitle / meta | "…Install Your AI Organization in Two Commands" / "Install Soleur in two commands…" | "Get Started with Soleur — Join the Waitlist or Run It Free Today" / "Join the waitlist for hosted Soleur, or run the free self-hosted version today inside the AI tool you already use. Marketing, legal, finance and more, without hiring." | F3. |
| R-4 | `/blog/` | seoTitle / H1 | "Soleur Blog — Company-as-a-Service, Agentic Engineering, …" / "Blog" | "Running a Company Alone With an AI Team — Soleur Blog" / "Running a company alone, with an AI team" | F1; the Blog Search rule. |
| R-5 | `/skills/` | title / H1 | "Soleur Skills" / "Agentic Engineering Skills" | "Soleur Skills — The Workflows Your AI Team Follows" / "The workflows your AI team follows" | F6; brand glossary definition. |
| **R-23** | `distribution-content/2026-12-09-…` | 4 link targets | `https://soleur.ai/?utm_source=…&utm_campaign=approval-covers-the-version` | `https://soleur.ai/blog/alarm-passed-every-rehearsal-never-rings/?utm_source=…&utm_campaign=approval-covers-the-version` (same UTM parameters; no copy change, so the operator approval of the copy still holds) | **New (E1).** A thread about trusting AI work should land on a post about trusting AI work, not on a hero that fails N5. Apply only if it can land before 12-09. Otherwise ship R-1 first. |
| **R-24** | Zone-move post-mortem (~12-16, Issue #12989) | Angle, title, distribution | "Moving a Domain Between Cloudflare Accounts Doesn't Move Your Zone" (blog + X + LinkedIn + Discord + HN) | **Founder sentence:** "A solo founder switching hosting or domain providers has this problem: the move looks finished, but some settings stayed behind. After reading, they can ask the one question that catches it." **Title:** "Your Website Moved. Did Everything It Depends On Move Too?" **seoTitle:** "What to Check After Moving Your Website to a New Provider". **Meta:** "Switching website or domain providers can look done while key settings stay behind. Here is what we missed, what it would have cost, and the one check to run." **CTA:** read the 12-03 alarm post, or join the waitlist. Technical write-up: a GitHub link at the end only. HN: submit the GitHub write-up, not the post. No zone IDs, token names or provider-specific commands in the post. | **New (E2).** Required by the Blog note (Reader, "always re-angle" in unattended runs, Jargon limits, Distribution). Also turns the only December blog slot into a founder search piece. |
| R-17 | New post (week of 12-14) | Series hub | (none) | "Can You Trust What Your AI Team Says It Finished?" (full spec in the 11-23 audit). Fold in the 12-09 thread's story ("an approval only covers the version it saw") as one section. | C1, F14, E1. |
| R-21 | New post (by 12-28) + `pillars.js` | 2027 edition | `best-ai-tools-for-solo-founders-2026` (title and slug locked) | "Best AI Tools for Solo Founders in 2027: What to Run, What to Skip" (full spec in the 11-30 audit) | D2, F14. |
| R-22 | `pillars.js` now; CaaS page, 04-21, 04-22 and 05-12 posts in January | Prediction framing | `pillars.js`: "How one person builds a billion-dollar company in 2026 — the stack, the proof, and the open questions." CaaS: "…and why 2026 is the year the category emerges." | `pillars.js`: "How one person builds a billion-dollar company with an AI team: the stack, the evidence so far, and the open questions." CaaS: "…and why the category is emerging now." Prediction sentences (after a fact-checker pass): "In May 2025, Dario Amodei predicted a one-person billion-dollar company could appear as soon as 2026. As of [date], [verified status with source]." | D3 (widened). Facts-only changes on the posts, so the Scope rule allows them. The CaaS page is not a blog post and can change freely. |

## Top 5 Actions

1. **Record the hero-test outcome, then ship R-1a to R-1h in one PR (N5, B1, F5, F7).** 34 days overdue. R-1h is new: without it, three FAQ answers and their JSON-LD keep the developer register after the hero is fixed.
2. **Fix the December plan (F14, E2, C1).** Re-angle the zone-move post-mortem per R-24 before it is drafted. Put R-17 on the calendar for the week of 12-14 and R-21 for 12-28. If a post merges with a future date before the N6 gate exists, N6 is P0 again.
3. **Before 12-09, point the approval thread at the 12-03 post (E1, R-23).** Links only; no change to approved copy.
4. **Year-end work (D1, D2, D3).** Change `pillars.js` today (R-22). Draft R-21. Book one first-week-of-January PR for R-20 plus the CaaS and post fact updates (R-22), with F8 and N1 folded in.
5. **Commercial-page cleanup (B2, F4, F17, B3),** then R-3, R-4 and R-5 (F3, F1, F6). Fix the "70%" answer in `/ai-agents-for-solo-founders/` JSON-LD first.

## Caveats

- WebFetch and WebSearch were both refused by cron containment. `git log`, `curl` and the Eleventy build were not attempted (refused in all prior runs; this run was told not to run git). No rendered page was checked, and every status comes from source.
- "35 days without a new post file" is inferred from the post file set matching the 11-02, 11-23, 11-30 and 12-07 sweeps, not from commit history.
- E1 and E2 rely on `knowledge-base/marketing/content-strategy.md` (`last_updated: 2026-12-04`), `campaign-calendar.md` and `distribution-content/`. Plans may have changed outside these files.
- The F17 compare-cursor instance is UNVERIFIABLE: it was not found this run, and without git history it is unclear whether it was removed or wrongly listed before.
- R-22 depends on a fact-checker verdict on whether any company publicly meets the one-person billion-dollar bar. Do not write a status sentence without a source.
- Evidence cites quoted text and file names, not line numbers.
- E1, E2 and the D1 to D3 findings have no GitHub issues. This run was told not to create any.
