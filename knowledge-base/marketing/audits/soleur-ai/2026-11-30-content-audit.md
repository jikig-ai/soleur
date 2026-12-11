---
title: "Content Audit: soleur.ai — 2026-11-30"
date: 2026-11-30
type: content-audit
site: https://soleur.ai
---

# Content Audit: soleur.ai — 2026-11-30

| Item | Detail |
|---|---|
| Date | 2026-11-30 (scheduled CI run, unattended) |
| Scope | Keyword alignment, search-intent match, readability and brand-voice alignment for `/`, `/pricing/`, `/getting-started/`, `/blog/`, `/agents/`, `/skills/`, `/about/`, `/vision/`, `/community/`, `/compare/soleur-vs-cursor/`, `/compare/soleur-vs-devin/`, the pillar and role pages (`/company-as-a-service/`, `/ai-agents-for-solo-founders/`, `/ai-cmo/`, `/ai-cto/`, `/solo-founder-ai-stack/`, plus `/claude-code-plugins/` and `/agentic-engineering/` for the year-stamp sweep), the 13 blog posts dated 2026-10-23 or later, and (new this run) every page and post with "2026" in its title, seoTitle, slug or meta description. |
| Method | **Source only.** The cron-containment hook refused WebFetch on `https://soleur.ai` (`cron-containment: tool class not permitted: WebFetch`). WebSearch, `curl`, `git log` and the Eleventy build were not attempted: they were refused in the previous 19 runs and the run brief expects the same. This is the 20th run in a row without a live fetch. "Live" is inferred from the build: `eleventy.config.js` still defines no date filter (only `dateToShort`, `dateToRfc3339` and `readableDate`), and `plugins/soleur/docs/blog/` still has only `blog.json` (no `*.11tydata.*` file anywhere under `plugins/soleur/docs/`). Source was read with Read, Grep and Glob. |
| Brand guide | `knowledge-base/marketing/brand-guide.md` was read: Identity, Voice (Do's/Don'ts, Audience Voice Profiles), Channel Notes > Website / Landing Page (including the 2026-10-06 hero CTA test notes) and Channel Notes > Blog (Reader, Search, Jargon limits, Proof points, Call to action, Scope). All rewrites use the **general register**: founder first; no "plugin", "harness", "AI-powered", "just" or "simply"; no exact agent counts in static prose; trust scaffolding where output quality is promised. |
| Prior audit | [2026-11-23-content-audit.md](./2026-11-23-content-audit.md) and [2026-11-23-content-plan.md](./2026-11-23-content-plan.md) |
| Out of scope | JSON-LD validity, meta-tag mechanics, sitemap, `llms.txt`, `statsLastVerified` and OG files belong to seo-aeo-analyst. JSON-LD *text* is assessed only for what it says, because answer engines quote it word for word. This is a content audit, so no SAP or 8-component AEO scorecard is produced. |

Priority key: **P0** = wrong or misleading on a primary surface now, or a pre-declared revert trigger is met. **P1** = blocks discoverability or conversion for the ICP. **P2** = accuracy or alignment gap. **P3** = polish.

## Executive Summary

**Nothing on the site changed in the 7 days since 2026-11-23.** Every sentence cited in the prior report is still in the source. The post set is still the same 13 files dated 10-23 to 12-03. No finding is fixed this week, and no P0 has shipped in eight cycles.

The calendar moved three things:

- **The publishing queue runs out in 3 days.** The 12-03 post is the last file in the queue. It has been **28 days** since a new post file appeared, and 0 of 4 founder gap pieces exist. From 12-04 the blog has nothing scheduled.
- **The hero test review is now 27 days overdue,** still with no recorded outcome, and its developer-register revert trigger still fires.
- **The year ends in 32 days.** Six evergreen pages put "2026" in their search titles, five published posts have "2026" locked into their title, seoTitle or slug, and two posts (plus a series description) frame Dario Amodei's "as soon as 2026" prediction as still pending. On 2027-01-01 all of this starts to look out of date to searchers and to answer engines. This creates three new findings (D1, D2, D3).

**Top 5 findings:**

1. **N5 + B1 (P0 + P1): the homepage and pricing page still use developer language, and the hero test still has no recorded outcome (27 days overdue).** `index.njk` still says "Runs inside your own coding harness", "Soleur ships as a plugin for your own coding harness" and "What the Soleur plugin adds to your coding harness." This run also found a second hero line, outside R-1, with a 5-tool list and "each harness has its own setup guide" (R-1g).
2. **F14 (P1, WORSE): the queue empties on 12-03.** 28 days without a new post file. The C1 hub post (R-17) and a 2027 edition of the solo-founder tools guide (D2, R-21) are the two pieces that should fill December.
3. **N6 (P0, less exposure): there is still no date gate.** The 12-03 post is live 3 days early and heads `/blog/`. On 12-03 the exposure drops to zero, but the next future-dated merge will slip through the same way.
4. **D1 + D2 + D3 (P2, NEW): the year runs out on the site's best founder search pages.** `/ai-agents-for-solo-founders/` ("The 2026 Guide…"), `/solo-founder-ai-stack/`, `/ai-cmo/` and `/ai-cto/` have "(2026)" in their seoTitles. `best-ai-tools-for-solo-founders-2026` cannot be retitled under the Blog Scope rule. The Amodei prediction FAQ answer, which answer engines can quote word for word, goes out of date on 01-01.
5. **B2 + F4 (P1): the comparison and pillar pages still end on a terminal install and still assert Cursor's revenue.** `claude plugin install soleur@soleur-marketplace` is still the closing step on `/compare/soleur-vs-cursor/`, `/compare/soleur-vs-devin/`, `/company-as-a-service/` and `/ai-agents-for-solo-founders/`, and "Cursor reached" is still on three pages.

**Headline counts:** 2 P0, 12 P1, 20 P2, 15 P3 (49 active). All 46 findings from 11-23 are carried; 0 fixed, 0 closed. 3 are new (D1, D2, D3, all P2). 2 got worse with time (B1, F14). 1 has less exposure (N6). 1 had its evidence widened (N5).

## Delta since 2026-11-23

Status key: **FIXED**, **UNCHANGED**, **WORSE** (still open, with more exposure or more urgency), **LESS EXPOSURE** (still open, smaller impact), **UNVERIFIABLE**.

**What was fixed:** nothing. 0 of the 46 findings from 11-23 changed in source.

**What changed status (time-driven or evidence-driven only):**

| Prior ID | Prior P | Finding | Status 11-30 | Evidence (current source) |
|---|---|---|---|---|
| B1 | P1 | Hero test review passed without an outcome | **WORSE** | `brand-guide.md` 2026-10-06 note still reads "Review date: 2026-11-03", with no outcome line. Now 27 days overdue (was 20). The "hero copy drifts toward developer register" trigger still fires (`index.njk` hero note). |
| F14 | P1 | Founder gap pieces unpublished; nothing after 12-03 | **WORSE** | Same 13 post files as on 11-02 and 11-23. 28 days since a new post file (was 21). Queue ends in 3 days. 0 of 4 gap pieces exist. |
| N6 | P0 | Future-dated posts live early | **LESS EXPOSURE** (1 post, 3 days ahead; was 10) | `2026-12-03-alarm-passed-every-rehearsal-never-rings.md` is still the only post dated after today. `eleventy.config.js` has no date filter; no `blog.11tydata.js`. P0 kept because the gate is still missing and the next future-dated merge has no protection. |
| A3 | P2 | Forward link to a future post | **UNCHANGED** (resolves itself 12-03) | `2026-11-19-first-we-made-green-mean-something.md` still links `alarm-passed-every-rehearsal`. After 12-03 the link is valid, but nothing prevents the pattern from returning. |
| N5 | P0 | Developer register on `/` and `/pricing/` | **UNCHANGED, evidence widened** | All 11-23 strings are still present (`index.njk`: "Runs inside your own coding harness", "Soleur ships as a plugin for your own coding harness", "What the Soleur plugin adds to your coding harness."; `pricing.njk`: "You run it inside your own harness" in the visible FAQ and JSON-LD). Also found: the `landing-hero-plan` paragraph in `index.njk` ("Self-hosted runs inside your own Claude Code, Grok Build, Codex, Devin CLI, or OpenCode … each harness has its own setup guide"), which no R-1 rewrite covered. See R-1g. |
| N9 | P2 | Empty visible FAQ on the 11-04 post | **UNCHANGED** (live 26 days) | "## Frequently asked questions" is still followed directly by `<script type="application/ld+json">`. |
| N1 | P2 | `last_updated: 2026-10-22` not backed by a fact review | **UNCHANGED** (count corrected) | This run found the date on 6 files, not 5: `pricing.njk`, `vision.njk`, `getting-started.njk`, `about.njk`, `compare-soleur-vs-cursor.njk`, `compare-soleur-vs-devin.njk`. The visible "Last updated" date is now 39 days old. |

**What persists unchanged (39), re-checked by grep this run:** F11, F3, F1, F2, F4, F5, F7, F6, C1, C2, A1, A2, A4, B2, B3, B4, F9, F10, F12, F8, F13, N8, N10, N11, F15, F16, F17, F18, F19, N2, N3, N4, N12, N13, N14, #9109, A6, B5, and A5 (still UNVERIFIABLE without `git log`). Evidence still in source:

- `getting-started.njk` still has the seoTitle "…Install Your AI Organization in Two Commands" and "Source-available. Install in your own harness." (F3, F11).
- `blog.njk` still has the seoTitle "…Agentic Engineering, and Building at Scale With AI Teams", `<h1>Blog</h1>` and "Engineering Deep Dives" (F1, F2).
- `skills.njk` still has `title: Soleur Skills` and "Agentic Engineering Skills" (F6).
- `index.njk` still has the "Company-as-a-Service for solo founders…" meta, "This Is the Way", "running autonomously on your command" and "wearing 9 hats" (visible and JSON-LD) (F7, F18, N2, F5).
- `pricing.njk` still says "autopilot", "ready to sign", "70%" (×2), "420+" and "is ready." (F10, F17, N4).
- `agents.njk` still says "is trained" (×3) and "within Claude Code" (×2), with `last_updated: 2026-06-01` (F12, F19).
- `vision.njk` still has "GPT-4o" (F9).
- `about.njk` still says "running in Claude Code" (F15).
- `ai-cmo.njk` still has $240K (seoTitle) and $290K (meta) (F8).
- "Role Cluster" is still on `ai-cmo`, `ai-cto` and `solo-founder-ai-stack` (N13).
- "Cursor reached" is still on `compare-soleur-vs-cursor`, `company-as-a-service` and `ai-agents-for-solo-founders` (F4).
- The `claude plugin install soleur` ending is still on the same 4 commercial pages (B2).
- The Devin row still says "runs in your Claude Code environment", and "compound step" appears ×3 (B3).
- `community.njk` still has the seoTitle "Community — Soleur" (F13).
- `site.json` still has "Agentic Engineering" and "Claude Code Plugins" under "Learn", and "Known external tools" in the footer (B5, N3).
- The legal pages still list "Claude Code, Grok Build, Codex, and Devin CLI" (C2).
- The Antigravity post still has "on Gemini models", `agy` and "Gemini 2.5 Pro and Gemini Flash" (A2, B4).
- The vendor post still says "any model they choose", "eliminates that risk" and "67 specialist agents" (A4).
- The 11-19 post still has "nearly 700 automated checks", "twelve merges, zero broken mains" and the duplicate FAQ "Can an automated check itself be wrong?", which also appears in the 10-27 post (N10, N11).
- The 11-03 post still says "It was the third time" twice (N14).
- All 10 series posts still have `pillar: billion-dollar-solo-founder`; 9 still carry `- pillar` in tags (N8, A6).
- `_data/pillars.js` still has no `trusting-ai-work` entry, and no hub post exists (C1).

**What is new:**

- **D1 (P2):** six evergreen pages put "2026" in their search titles, and some also in their meta, H2s or body. These pages are outside the Blog Scope rule, so they can be updated, but only after a fact review.
- **D2 (P2):** five published posts have "2026" locked into their title, seoTitle or slug. The founder-relevant one (`best-ai-tools-for-solo-founders-2026`, a member of the `agentic-solo-founder` series) needs a new 2027 edition, not a retitle.
- **D3 (P2):** two posts, including a visible FAQ answer and its JSON-LD, describe Amodei's "as soon as 2026" prediction as still pending, and the `billion-dollar-solo-founder` series description promises "a billion-dollar company in 2026". All of it goes out of date on 2027-01-01. A fact update is allowed under the Scope rule.

### Tracked issues (unchanged since 11-23 unless noted)

#11133 (N5, review 27 days overdue; add R-1g), #11132 (N6), #13020 (C1 hub post), #8466 (F14), #13021 (C2, legal), #13022 (F12), #11136 (N8/N9/N10/N11), #11138 (N1), #9112 (F7), #9111 (F10/F17), #9109, #9104/#9105 (F1/F2), #9499 (F8), #9500 (A1/B4), #2669 (F11), #9107 (F3), #7179 (F4), #8462 (F5), #5601 (F6), #12794 (B2), #12795 (B3), #12459 (A2/B4). D1–D3 have no issue yet; they should be filed by the content-plan step (this run does not create issues). Issue states were not re-queried, because `gh` is out of scope for this run.

## Prioritized Findings

| ID | Priority | Page | Finding | Recommendation |
|---|---|---|---|---|
| N5 | **P0** | `/`, `/pricing/` | "coding harness", "ships as a plugin", "Soleur plugin", `soleur:go` (FAQ), "inside your own harness" (pricing FAQ, visible and JSON-LD), and the hero-plan paragraph's 5-tool list plus "each harness" | Apply R-1a to R-1g. (#11133) |
| N6 | **P0** | `/blog/`, 12-03 post | A post dated 3 days ahead is live and heads the index; there is still no gate | Exclude `date > now` from `collections.blog`, the feed and the sitemap (`blog.11tydata.js`); add a daily `schedule:` to `deploy-docs.yml`. Land it before the next future-dated post. (#11132) |
| B1 | P1 | brand guide → `/` | Hero test review **27 days** overdue, no outcome, a revert trigger still met | Record keep, revert or extend under the 2026-10-06 note; if kept, ship R-1. |
| F14 | P1 | `/blog/` | **28 days** without a new post file; queue empties 12-03; 0 of 4 gap pieces | Slot R-17 (C1 hub) for the first week of December and R-21 (2027 tools edition) for the end of December. (#8466) |
| C1 | P1 | 9 series posts | Series titles are locked in developer register; no founder search entry | R-17 + R-18. (#13020) |
| B2 | P1 | compare-cursor, compare-devin, CaaS, AI-agents pillar | Terminal install ending works for 1 of 6 tools | R-11: waitlist button plus a plain link to getting-started. (#12794) |
| F11 | P1 | `/getting-started/` | Lands on "Source-available. Install in your own harness." with 6 install blocks | R-3 layout: "What you need" first; per-tool blocks under "Setup by tool". (#2669) |
| F3 | P1 | `/getting-started/` | seoTitle and meta promise "two commands", which is true for Claude Code only | R-3. (#9107) |
| F1 | P1 | `/blog/` | seoTitle targets "Agentic Engineering"; H1 "Blog" | R-4. (#9104) |
| F2 | P1 | `/blog/` | Founder posts fall into "Engineering Deep Dives" | Add a "Running Your Company" category. (#9105) |
| F4 | P1 | compare-cursor, CaaS, AI-agents pillar | "Cursor reached…" states revenue as fact | Attribute it in the sentence, or use funding and valuation. (#7179) |
| F5 | P1 | `/` FAQ + 3 posts | "wearing 9 hats who want to hand off 8" | R-1d. (#8462) |
| F7 | P1 | `/` | Meta leads with "Company-as-a-Service" | R-1a. (#9112) |
| F6 | P1 | `/skills/` | Title "Soleur Skills"; H1 "Agentic Engineering Skills" | R-5. (#5601) |
| D1 | P2 | `/ai-agents-for-solo-founders/`, `/solo-founder-ai-stack/`, `/ai-cmo/`, `/ai-cto/`, `/claude-code-plugins/`, `/agentic-engineering/`, `/company-as-a-service/` | **NEW.** "2026" in seoTitles (6 pages), meta (2), H2s or hero lines (4), CaaS body ("possible in 2026"). Out of date on 2027-01-01, 32 days away | R-20: one PR in the first week of January, founder pages first, with a fact review of each page (N1 rule). Drop the year from H2s and body; keep it only in seoTitles that answer a year-modified query. Fix F8 in the same PR. |
| D2 | P2 | 5 posts: `best-ai-tools-for-solo-founders-2026`, `billion-dollar-solo-founder-stack`, `best-claude-code-plugins-2026`, `agents-that-use-apis-not-browsers`, `soleur-vs-anthropic-cowork` | **NEW.** "2026" in title, seoTitle and/or slug; the Blog Scope rule locks these, so they cannot be retitled | R-21: write a new 2027 edition of the solo-founder tools guide; link the 2026 post to it with a fact-update note; point `pillars.js` (`agentic-solo-founder`) at the new edition. Developer-query posts (plugins, APIs) get no new edition. |
| D3 | P2 | `one-person-billion-dollar-company` (body, visible FAQ, JSON-LD), `billion-dollar-solo-founder-stack` (body), `_data/pillars.js` | **NEW.** "Dario Amodei predicted it would emerge as soon as 2026" is still written as pending; the series description says "builds a billion-dollar company in 2026" | R-22: fact update in January (allowed by Scope). Route the status claim to the fact-checker first. Change the `pillars.js` description now (it is page furniture, not locked). |
| C2 | P2 | legal pages | Product scope lists 4 tools | Hand off to legal-compliance-auditor (R-19). (#13021) |
| A1 | P2 | site-wide | Tool count: 6 / 5 / 4 / Claude Code only | R-14: one list on getting-started. |
| A2 | P2 | Antigravity post | "on Gemini models" meta; install anchor first; `agy`; "harness" | R-8, R-13; waitlist first. |
| B4 | P2 | Antigravity post (FAQPage) | "Gemini 2.5 Pro and Gemini Flash" unsourced and aging | R-13. |
| A3 | P2 | 11-19 post | Links to the 12-03 post (resolves itself on 12-03) | Render the link only if the target is in `collections.blog`. |
| A4 | P2 | Vendor-lock-in post | "any model they choose", "eliminates that risk", "67 specialist agents" | R-9; "removes that dependency"; "your AI team". |
| B3 | P2 | `/compare/soleur-vs-devin/` | "runs in your Claude Code environment"; "compound step" ×3 | R-12. (#12795) |
| F9 | P2 | `/vision/` | "GPT-4o" routing presented as shipped | Roadmap tense or remove. (#9500) |
| F10 | P2 | `/pricing/` | "ready to sign", "autopilot" | "ready for your review"; "kept current". (#9111) |
| F12 | P2 | `/agents/` | "is trained" ×3; "within Claude Code" ×2 | "set up for one function". (#13022) |
| F8 | P2 | `/ai-cmo/` | $240K vs $290K | One sourced figure; land it with D1. (#9499) |
| F13 | P2 | `/community/` | Generic title and H1 | "Soleur Community — Build With Other Solo Founders". |
| N1 | P2 | 6 core pages | `last_updated: 2026-10-22` (39 days old) | Change the date only in the PR that fixes the facts. (#11138) |
| N8 | P2 | 10 series posts | Wrong series box (`billion-dollar-solo-founder`) | R-18. |
| N9 | P2 | 11-04 post | Visible FAQ heading with no Q&A | R-15. |
| N10 | P2 | 11-19 post | Duplicate FAQ question of 10-27 | Answer it differently or link to 10-27. |
| N11 | P2 | 11-04, 11-19 posts | "Idempotence is a property."; engineering-metric proof points | Define in the same sentence; fact-level edit. |
| F15 | P3 | `/about/` | "running in Claude Code today" | "running today in the AI tools founders already use". |
| F16 | P3 | `/vision/`, `/glossary/`, CaaS, `/agentic-engineering/` | Superlatives ("Definitive"); "coined" origin lines disagree | One origin line everywhere. |
| F17 | P3 | `/pricing/`, compare-cursor | Unsourced "70%"; "420+" | Source or remove; "every department". |
| F18 | P3 | `/` | "This Is the Way" | "The Problem". |
| F19 | P3 | `/agents/`, `/skills/` | `last_updated` from June | Re-date after F6/F12. |
| N2 | P3 | `/`, `/vision/` | "running autonomously on your command" | "…with your approval". |
| N3 | P3 | footer | "Known external tools" | Move to a developer group. |
| N4 | P3 | `/pricing/` | "Your AI organization is ready." above a waitlist | "…almost ready." |
| N12 | P3 | 10-23 hub post | Superlative and overclaim | Fact fixes only. |
| N13 | P3 | ai-cmo, ai-cto, solo-founder-ai-stack | "Role Cluster" label | "Founder Guide". |
| N14 | P3 | 11-03 post | "It was the third time…" twice | Keep one. |
| #9109 | P3 | several | Lifecycle described 3 ways | "plan, build, review, remember". |
| A5 | P3 | 10-23, 10-26 posts | Possibly backdated | Verify with git history interactively. |
| A6 | P3 | 9 series posts | `tags: - pillar` unused | Remove. |
| B5 | P3 | global nav | "Learn" mixes developer pages with founder guides | R-16. |

## Per-Page Analysis

Only changes since 11-23 are described here. Everything else matches the [11-23 per-page analysis](./2026-11-23-content-audit.md#per-page-analysis).

### 1. Homepage (`/`)

| Field | Assessment |
|---|---|
| Title / H1 | "Soleur — AI Agents for Solo Founders \| Every Department, One Platform" / "Stop hiring. Start delegating." Unchanged, strong. |
| Meta | Still leads with "Company-as-a-Service for solo founders…" (F7). |
| Detected keywords | AI agents for solo founders; Company-as-a-Service; coding harness; plugin; Claude Code, Grok Build, Codex, Devin CLI, OpenCode; MCP; Anthropic API key. |
| Readability / voice | The hero block has **two** developer-register lines, not one. The second (`landing-hero-plan`) names 5 tools, "Anthropic API key" and "each harness" before the visitor reaches the stats strip. With the hero test still undecided at +27 days, this is the strongest active brand-guide violation on the site. |
| Issues | N5 (P0), B1, F5, F7 (P1), A1 (P2), F18, N2, B5 (P3). |

### 2. Pricing, Getting Started, Blog index, Agents, Skills, About, Vision, Community

No source change. Issues as listed: pricing (N5, F10, F17, N4, A1), getting-started (F3, F11), blog index (F1, F2, N6), agents (F12, F19), skills (F6, F19), about (F15), vision (F9, N2, F16), community (F13).

### 3. Pillar, role and comparison pages: year-stamp check (new this run)

| Page | Year in search title | Year elsewhere | Founder relevance | Note |
|---|---|---|---|---|
| `/ai-agents-for-solo-founders/` | "The 2026 Guide to Delegating Every Department" | none found | High (nav, primary keyword) | Highest priority in D1. Also has F4 and B2. |
| `/solo-founder-ai-stack/` | "…(2026)" | meta "in 2026"; hero tagline "in 2026" | High | Also N13. |
| `/ai-cmo/` | "…Without the $240K Salary (2026)" | none found | High (commercial) | Fix with F8. |
| `/ai-cto/` | "…Actually Does (2026)" | none found | Medium | Also N13. |
| `/company-as-a-service/` | none | body "possible in 2026 that were not possible before" | High | Body sentence only. |
| `/claude-code-plugins/` | "…(2026)" | meta; H2s "The Plugin Ecosystem in 2026", "Extensions Worth Keeping in 2026" | Low (developer) | Update last. |
| `/agentic-engineering/` | "The Definitive 2026 Guide" | H2 "The Tooling Landscape in 2026" | Low (developer) | Also F16 ("Definitive"). |
| `/compare/soleur-vs-devin/` | none | meta "dropped from 500 to 20 dollars a month" (April 2025 price cut) | High (commercial) | Price framing is now 19 months old (B3). |

### 4. Blog posts

| Post (date) | Status change since 11-23 | Notes |
|---|---|---|
| Alarm (12-03) | Live 3 days early (N6); becomes real on 12-03 | Still the model founder post: founder-problem title, plain-language FAQ, links back to 11-19, waitlist CTA. After 12-03 its title is locked like the rest of the series. Only N6 and N8 apply. |
| Green (11-19), Flaky test (11-17) | none | N10, N11, A3. Titles locked (C1). |
| Recurring job (11-04) | none | N9 empty FAQ now live 26 days. |
| Antigravity (10-26), Vendor lock-in (10-23) | none | A2, B4, A4. |
| `best-ai-tools-for-solo-founders-2026` (06-15) | **new scope** | Title, seoTitle, slug, H2 and 2 FAQ questions all say 2026. It is the strongest founder-commercial post in the `agentic-solo-founder` series, and its target query rolls over to "2027" in late December (D2). |
| `billion-dollar-solo-founder-stack` (04-22), `one-person-billion-dollar-company` (04-21) | **new scope** | 27 "2026" mentions in 04-22. The 04-21 FAQ answer "Dario Amodei predicted it would emerge as soon as 2026" is in visible text and JSON-LD (D3). |
| `best-claude-code-plugins-2026` (04-30), `agents-that-use-apis-not-browsers` (04-23), `soleur-vs-anthropic-cowork` (03-16) | **new scope** | Year in title or seoTitle. Developer or comparison queries; low founder value, so no new edition is recommended (D2). |

**Searchable vs shareable:** unchanged. 3 founder-searchable posts in the 10-23 → 12-03 set (vendor lock-in, recurring job, alarm), 1 announcement, 9 build-in-public series posts. The plan has no shareable piece. A year-end piece built on the site's own data (for example "What an AI team did for one founder in 2026", using only numbers a founder can check) would be the first shareable item and would also feed D2/D3. It is listed as an option in R-21.

## Keyword Notes

WebSearch was not run (see Method), so there is no new volume or difficulty data. The keyword set is still the 2026-05-25 research (189 days old). Relevance is judged against the Blog note's reader.

| Keyword / query | Intent | Relevance | Currently targeted by | Note |
|---|---|---|---|---|
| can I trust AI output / how to check AI work | Informational | High | None (10-23 hub only partly) | Still the top unclaimed founder query. R-17. |
| best AI tools for solo founders 2027 | Commercial | High | None (the 2026 post's slug and title are locked) | **New.** Year-modified listicle queries usually roll over in late December. R-21. |
| solo founder AI stack 2027 / AI agents for solo founders 2027 | Commercial / informational | High | `/solo-founder-ai-stack/`, `/ai-agents-for-solo-founders/` (both say 2026) | **New.** These pages can be updated (not locked). R-20. |
| one-person billion-dollar company (did it happen?) | Informational | Medium | 04-21 and 04-22 posts | **New angle.** On 2027-01-01 the query turns from "when" to "did it happen". A fact update (R-22) keeps the posts quotable. |
| AI vendor lock-in | Informational / commercial | High | Vendor-lock-in post | Unchanged. |
| Soleur vs Devin / Devin alternative | Commercial | High | `/compare/soleur-vs-devin/` | Unchanged; the April 2025 price-cut framing is aging. |
| AI CMO cost | Commercial | High | `/ai-cmo/` | Fix F8 together with D1. |
| Claude Code plugins / agentic engineering | Navigational (developer) | Low for ICP | Nav, blog seoTitle, skills H1, 2 pages | Keep, but off founder-first surfaces. |

## Rewrite Suggestions

All rewrites use the general register. R-1a to R-1f, R-3, R-4, R-5, R-8, R-9, R-11 to R-19 from the [11-23 audit](./2026-11-23-content-audit.md#rewrite-suggestions) still apply unchanged. The P0 and P1 rewrites are restated briefly; new rewrites are R-1g and R-20 to R-22.

| ID | Page | Element | Current | Suggested | Rationale |
|---|---|---|---|---|---|
| R-1a | `/` | Meta description | "Company-as-a-Service for solo founders. AI agents across 8 departments — …" | "Stop hiring, start delegating. Your AI team covers marketing, legal, finance, operations, sales, support, product and engineering, and remembers your business." | F7. |
| R-1b | `/` | Hero note | "Source-available. Runs inside your own coding harness — Claude Code, Grok Build, Codex, Devin CLI, or OpenCode; you pay for your own model usage." | "Free and source-available. Runs inside the AI workspace you already use, such as Claude Code or Codex. You pay only for your own model usage." | N5, A1, B1 trigger. |
| R-1c | `/` | Section description | "Soleur ships as a plugin for your own coding harness — …" | "Soleur works inside the AI tools you already use, and connects to your other software through the Model Context Protocol (MCP), the open standard for linking AI to outside tools." | Brand Don't: "plugin". |
| R-1d | `/` | FAQ "Who is Soleur for?" (visible + JSON-LD) | "Solopreneurs and solo founders wearing 9 hats who want to hand off 8 of them." | "Solo founders doing 8 jobs who want help with 7 of them." | F5. |
| R-1e | `/pricing/` | FAQ "Is there a free version?" (visible + JSON-LD) | "You run it inside your own harness — Claude Code, Grok Build, Codex, Devin CLI, or OpenCode — and pay for your own model usage." | "You run it inside the AI workspace you already use, and pay for your own model usage. Setup for each supported tool is on the getting started page." | N5, A1. |
| R-1f | `/` | `soleur:go` in FAQ text | `/soleur:go` | "Describe what you need in plain words, and Soleur routes it to the right specialist." | No commands on first-contact pages. |
| **R-1g** | `/` | `landing-hero-plan` paragraph | "Self-hosted runs inside your own Claude Code, Grok Build, Codex, Devin CLI, or OpenCode — signed in with your Claude plan or an Anthropic API key on Claude Code, and with whichever provider you configure on the others; each harness has its own setup guide on the getting started page." | "The free version runs inside the AI tool you already use, with your own AI subscription or account. The [getting started page](/getting-started/) walks you through setup for each one." | **New this run.** Second developer-register line in the hero (N5). Removes "harness" and the 5-tool list (A1), and puts the plan detail on the page built for it. |
| R-3 | `/getting-started/` | seoTitle / meta | "…Install Your AI Organization in Two Commands" / "Install Soleur in two commands…" | "Get Started with Soleur — Join the Waitlist or Run It Free Today" / "Join the waitlist for hosted Soleur, or run the free self-hosted version today inside the AI tool you already use. Marketing, legal, finance and more, without hiring." | F3. |
| R-4 | `/blog/` | seoTitle / H1 | "Soleur Blog — Company-as-a-Service, Agentic Engineering, …" / "Blog" | "Running a Company Alone With an AI Team — Soleur Blog" / "Running a company alone, with an AI team" | F1. |
| R-5 | `/skills/` | seoTitle / H1 | "Soleur Skills" / "Agentic Engineering Skills" | "Soleur Skills — The Workflows Your AI Team Follows" / "The workflows your AI team follows" | F6. |
| R-17 | New post (first week of December) | Series hub | (none) | "Can You Trust What Your AI Team Says It Finished?" (full spec in the 11-23 audit) | C1 + F14. |
| R-18 | `_data/pillars.js` + 10 posts | Series box | `pillar: billion-dollar-solo-founder` | `trusting-ai-work` entry with R-17 as the hub | N8. |
| **R-20** | 7 evergreen pages | Year stamps | `/ai-agents-for-solo-founders/` "AI Agents for Solo Founders: The 2026 Guide to Delegating Every Department \| Soleur"; `/solo-founder-ai-stack/` "…(2026) \| Soleur" + meta/hero "in 2026"; `/ai-cmo/` "…(2026) \| Soleur"; `/ai-cto/` "…(2026) \| Soleur"; CaaS body "possible in 2026"; `/claude-code-plugins/` and `/agentic-engineering/` titles, meta and H2s | seoTitles: change "2026" to "2027" in the first week of January, **only in the same PR that re-checks each page's facts and moves `last_updated`** (N1 rule). For example: "AI Agents for Solo Founders: The 2027 Guide to Delegating Every Department \| Soleur". H2s, hero lines and body: drop the year ("What actually runs a one-person company today — written by a founder running it."; CaaS: "Three technical capabilities now make company-as-a-service possible that were not possible before."). | D1. A year in a search title helps only if it is current. A year in body copy adds nothing and goes stale every January. Founder pages first; developer pages last. |
| **R-21** | New post (late December) + `pillars.js` | 2027 edition | `best-ai-tools-for-solo-founders-2026` (title, seoTitle and slug locked) | **Title:** "Best AI Tools for Solo Founders in 2027: What to Run, What to Skip". **seoTitle:** "Best AI Tools for Solo Founders 2027 \| Soleur". **Meta:** "The AI tools worth paying for when you run a company alone in 2027, by job: marketing, legal, finance, building, and the team that ties them together." **Outline:** (1) The founder's week: too many tools, none of them remember the business. (2) By job: marketing, legal and contracts, finance, building, support. (3) What changed since the 2026 list (fact-checked, sourced). (4) Where one AI team replaces several tools, and where it does not. (5) FAQ: 3 founder questions. CTA: Join the waitlist. Add a one-line fact-update note at the top of the 2026 post pointing to the new edition (a fact update, so the Scope rule allows it). Point the `agentic-solo-founder` cluster in `pillars.js` at the new URL. Option: a shareable companion, "What an AI team did for one founder in 2026", using only numbers a founder can check. | D2 + F14. Searchable, commercial intent. A new post is the only route the Scope rule allows. No new editions for `best-claude-code-plugins-2026` or `agents-that-use-apis-not-browsers` (developer queries, against the Blog Search rule). |
| **R-22** | 04-21 post (body, visible FAQ, JSON-LD), 04-22 post body, `pillars.js` | Prediction framing | "Dario Amodei predicted it would emerge as soon as 2026." / pillars.js: "How one person builds a billion-dollar company in 2026 — the stack, the proof, and the open questions." | Posts (in January, after a fact-checker pass on whether any company publicly meets the bar): "In 2025, Dario Amodei predicted a one-person billion-dollar company could appear as soon as 2026. As of [date], [verified status with source]." pillars.js (now): "How one person builds a billion-dollar company with an AI team: the stack, the evidence so far, and the open questions." | D3. Answer engines quote FAQ answers word for word; a lapsed "as soon as 2026" reads as stale or wrong. Facts-only change, so it fits the Scope rule. The series description is furniture and can change now. |

## Top 5 Actions

1. **Record the hero test outcome, then ship R-1a to R-1g in one PR (N5, B1, F5, F7).** 27 days overdue. R-1g is new: without it, the hero still fails the test's own developer-register trigger after R-1b ships.
2. **Commission R-17 for the first week of December (C1, F14).** The queue empties on 12-03. Land R-18 (series box) in the same PR.
3. **Add the date gate (N6, A3).** Exposure drops to zero on 12-03, but the gate has to be in place before the next future-dated post is merged.
4. **Book the year-end work now (D1, D2, D3).** Change the `pillars.js` description today (R-22). Draft R-21 for a late-December publish date. Schedule one first-week-of-January PR for R-20 with fact reviews, and fold in F8 (`/ai-cmo/` cost) and N1 (`last_updated`).
5. **Fix the commercial-page endings and the Cursor revenue claim (B2, F4, B3),** then R-3, R-4, R-5 (F3, F1, F6).

## Caveats

- WebFetch was refused by cron containment. WebSearch, `curl`, `git log` and the build were not attempted (refused in all prior runs). No rendered page was checked. Every status comes from source.
- "28 days without a new post file" is inferred from the post file set matching the 11-02, 11-23 and 11-30 sweeps, not from commit history.
- D2's claim that year-modified queries roll over in late December is a general pattern, not measured for these queries (no WebSearch data).
- R-22 depends on a fact-checker verdict on whether any company publicly meets the one-person billion-dollar bar. Do not write a status sentence without a source.
- Evidence cites quoted text and file names, not line numbers.
- D1–D3 have no GitHub issues; this run was instructed not to create any.
