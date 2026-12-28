---
title: "Content Audit: soleur.ai — 2026-12-28"
date: 2026-12-28
type: content-audit
site: https://soleur.ai
---

# Content Audit: soleur.ai — 2026-12-28

| Item | Detail |
|---|---|
| Date | 2026-12-28 (scheduled CI run, unattended) |
| Scope | Same 19 pages as 2026-12-21 (`/`, `/pricing/`, `/ai-cto/`, `/about/`, `/getting-started/`, `/blog/`, `/agents/`, `/skills/`, `/vision/`, `/company-as-a-service/`, both compare pages, `/ai-agents-for-solo-founders/`, `/solo-founder-ai-stack/`, `/ai-cmo/`, `/community/`, `/agentic-engineering/`, `/glossary/`, `/claude-code-plugins/`), plus the footer and nav in `_data/site.json`, `_data/pillars.js`, and the **2 blog posts published since the last audit**: "You Built Your SaaS MVP With Lovable or Bolt. Now What?" (12-22, updated 12-25) and "Fractional CTO vs. Dev Agency vs. AI CTO" (12-24, updated 12-25). Pipeline files checked: `content-strategy.md` (`last_updated: 2026-12-25`), `seo-refresh-queue.md`, `distribution-content/`. |
| Method | **Source only.** WebFetch on `https://soleur.ai` was refused again (`cron-containment: tool class not permitted: WebFetch`), the 23rd run in a row. "Live" is inferred from source: the blog collection has no date filter, so every post dated on or before today is treated as published. Every finding was re-checked this run with Read, Grep and Glob. |
| Brand guide | `knowledge-base/marketing/brand-guide.md` (`last_updated: 2026-12-25`, changed since the last audit). Read in full: Identity, Founder, Voice (Claim-Plus-Control Rule and Banned claims, Do's and Don'ts, Audience Voice Profiles, Value Proposition Framings), Channel Notes > Website / Landing Page and Channel Notes > Blog. **What changed and matters here:** (1) the spending-limit control is now worded as "we pause starting new work at your limit until you approve more; work already running still finishes; provider accounts bill under their own limits", with a new ban on "hard cap" / "no surprise overage" style wording; (2) the Founder section now says Soleur has a core team of 4 plus advisors and must never be described as "built by one founder" on current product surfaces. A grep found **no** banned spending-cap wording on any page or post; `/`, `/pricing/`, `/ai-cto/` and the new posts already use the new boundary wording. |
| Prior audit | [2026-12-21-content-audit.md](./2026-12-21-content-audit.md). Same structure and headline metric (Segment B alignment page count). |
| Out of scope | JSON-LD validity, meta-tag mechanics, sitemap, `llms.txt` and OG image files belong to seo-aeo-analyst. JSON-LD *text* is assessed only for what it says. This is a content audit, so no SAP or 8-component AEO scorecard is produced. |

Priority key: **P0** = critical: wrong, misleading or a banned claim on a live commercial surface. **P1** = high impact: blocks discoverability or conversion for the Segment B founder. **P2** = medium: an accuracy, alignment or consistency gap. **P3** = low: polish or bookkeeping. (The 12-21 run used P0 to P2. This run brings P3 back as the brief asked, so 6 prior P2 polish items move to P3. That is a re-labelling, not a change in status.)

## Executive Summary

**The blog moved this week; the site did not.** Two strong Segment B posts went live: the Lovable/Bolt guide (12-22) and the fractional CTO comparison (12-24). These were the top two items in last week's G9 list. Both pass the founder sentence test, use claim-plus-control in every Soleur paragraph, and cross-link the earlier Pillar 1 posts. Apart from re-dating `/`, `/pricing/`, `/about/` (12-25) and `/getting-started/` (12-27), no finding from 12-21 was fixed in page source. The two P0s are unchanged.

**Overall Segment B alignment: 12 of 19 audited pages aligned or acceptable (63%). Delta vs 12-21: 0 pages (12/19, 63%).**

- **Aligned (5):** `/`, `/pricing/`, `/ai-cto/` (with a new P1 caveat, G14), `/about/`, `/getting-started/` as the developer path.
- **Acceptable with a vision banner (4):** `/vision/`, `/company-as-a-service/`, `/agents/`, `/skills/`.
- **Acceptable as developer reference pages (3):** `/agentic-engineering/`, `/glossary/`, `/claude-code-plugins/`.
- **Misaligned (7, unchanged):** `/blog/`, `/compare/soleur-vs-cursor/`, `/compare/soleur-vs-devin/`, `/ai-agents-for-solo-founders/`, `/solo-founder-ai-stack/`, `/ai-cmo/`, `/community/`.

**Secondary metric (blog):** Segment B posts live went from 3 to 5 (11-04 MVP, 12-15 freelancer, 12-17 checklist, 12-22 Lovable/Bolt, 12-24 fractional CTO). The Wave 2b queue went from 2 to 4 of 10 rows written. **0 of the 5 are distributed** (G8).

**Top 5 findings:**

1. **G1 (P0, OPEN): the compare pages still sell the retired "AI organization" offer.** `/compare/soleur-vs-cursor/` still says "If your only bottleneck is engineering, Cursor is the better tool", and both pages still end on a terminal install. There is now a well-written Segment B comparison post (12-24) that could serve as the model.
2. **G2 (P0, OPEN): banned "$95,000/mo" table and FAQ on `/ai-agents-for-solo-founders/`.** Still in the visible table, the visible FAQ and the FAQPage JSON-LD. Still linked from the footer.
3. **G14 (P1, NEW): `/ai-cto/` FAQ contradicts the new fractional CTO post.** "Do I still need a human CTO?" is answered "Not to keep your product running and improving during the beta." The 12-24 post says an AI CTO "does not stand in for a human executive" and "a human CTO remains the better choice for those moments." The FAQ also comes close to the banned "replace your CTO" framing. This is on a primary Segment B page.
4. **G8 (P1, WORSE): none of the 5 Segment B posts has been distributed.** The 12-15 file is still `status: stale`. There is no distribution file for the 12-17, 12-22 or 12-24 posts. In the same week, two technical pieces went out (12-19 scanner properties, 12-22 reconnect banner, both `status: published`).
5. **F2 + F1 (P1, WORSE): the blog index misfiles both new posts.** The Lovable/Bolt post (tags `launch-readiness`, `solo-founder`) lands in "Engineering Deep Dives". The fractional CTO post (tag `comparison`) lands in "Soleur vs. Competitors", next to the retired-positioning comparisons (Polsia, Paperclip, CrewAI). The first section is still "What is Company-as-a-Service?" and the seoTitle still targets "Agentic Engineering".

**Headline counts:** 2 P0, 10 P1, 14 P2, 6 P3 (32 rows in the findings table).

- Carried in from 12-21: 28 rows.
- Resolved: 0 fully. Partly: 2 (G9: 2 of 3 named posts published; G7: the new posts link the cluster, but the pillar and money pages still do not).
- Still open: 28, of which 5 are worse, widened or escalated (F2, G8, A1, G3, D1).
- New: 4 (G14 to G17).

## Delta vs 2026-12-21

Status key: **RESOLVED**, **PARTIAL**, **OPEN** (unchanged), **WORSE**, **WIDENED**, **ESCALATED** (same evidence, higher priority because of time), **NEW**.

### Partly resolved

| ID | P | Finding | Evidence 12-28 | What is left |
|---|---|---|---|---|
| G9 | P1 | Publish the Lovable/Bolt pillar and the fractional CTO comparison | `blog/lovable-bolt-mvp-to-production.md` (12-22) and `blog/fractional-cto-vs-dev-agency-vs-ai-cto.md` (12-24) are live. Both are high quality (see Per-Page). | "Looking for a Technical Cofounder After Building Your MVP?" is still unwritten. No shareable piece yet. `seo-refresh-queue.md` rows for 12-15, 12-17, 12-22 and 12-24 still say "Queued" despite a `generated_date`. |
| G7 | P1 | Link Segment B posts into a cluster and from the money pages | The 12-22 post links the freelancer, MVP and checklist posts. The 12-24 post links the freelancer, Lovable/Bolt and checklist posts. | The checklist (the proposed pillar) still links only the 11-04 MVP post. The freelancer post links only the MVP post. `/` links no post. `/ai-cto/` Related Reading still lists "Agentic Engineering" and not the new fractional CTO post, its natural cluster. No `mvp-to-production` series in `pillars.js`. |

### Still open: worse, widened or escalated

| ID | P | Finding | Status 12-28 | Evidence |
|---|---|---|---|---|
| F2 | P1 | Segment B posts misfiled on `/blog/` | **WORSE** | Now 5 Segment B posts: 4 under "Engineering Deep Dives" (MVP, freelancer, checklist, Lovable/Bolt) and 1 under "Soleur vs. Competitors" (fractional CTO, via its `comparison` tag). `blog.njk` unchanged. |
| G8 | P1 | Segment B posts not distributed | **WORSE** | Undistributed went from 2 to 4 posts (12-15 `stale`; no file for 12-17, 12-22, 12-24). Meanwhile `2026-12-19-scanner-properties-vs-runtime-confinement.md` and `2026-12-22-not-eligible-reconnect-banner.md` are `published`. |
| A1 | P2 | Supported-tool list inconsistent | **WIDENED** | The 12-27 `/getting-started/` edit added "DSH (Developer Preview)". The page now lists 7 tools (hero, body, one FAQ), 5 in the "operate it yourself" FAQ and 5 in the platform FAQ ("Claude Code, Grok Build, Codex, and Devin CLI… and OpenCode"). Compare pages, `/agents/` FAQ and `/vision/` list 5; legal pages list 4 (C2). |
| G3 | P1 | Legacy solo-founder guides in the footer | **WIDENED** | Unchanged pages, but the 12-25 brand guide Founder rule now applies: `/solo-founder-ai-stack/` hero says "What actually runs a one-person company in 2026 -- written by a founder running it." This implies Soleur is a one-person company, which the rule forbids (core team of 4 plus advisors; `/about/` now says so). |
| D1 | P1 | "2026" in evergreen seoTitles | **ESCALATED P2 → P1** | 4 days to 2027-01-01, and the next scheduled audit (01-04) falls after it. Unchanged in `ai-agents-for-solo-founders.njk`, `solo-founder-ai-stack.njk`, `ai-cmo.njk`, `claude-code-plugins.njk`, `agentic-engineering.njk`. |

### Still open: unchanged (re-verified by grep this run)

- **P0:** G1 (compare pages; both still `last_updated: 2026-12-14`; "Cursor reached" also on `/company-as-a-service/` and `/ai-agents-for-solo-founders/`), G2 (`$95,000/mo` at the table and both FAQ copies).
- **P1:** F1 (blog seoTitle/meta/H1 unchanged), G5 (no homepage FAQ), G6 (0 hits on `/` for "MVP", "freelancer", "Lovable", "launch", "security questionnaire").
- **P2:** G10 (12-07/12-08 closers, 12-09 "waitlist and early-access cohort"), G11 (`/getting-started/` "Soleur run their SaaS engineering"; the page was edited 12-27 and this line survived), F3 (`/getting-started/` seoTitle "Install Your AI Organization in Two Commands"), G12 (`/ai-cto/` seoTitle; "has specialist agents build and test"), C2, F9 ("GPT-4o" on `/vision/`), F12 ("Each agent is trained", `/agents/` visible + JSON-LD), N8, D3, N6.
- **P3 (re-labelled from P2):** F13, N3, N9 (11-04 recurring-job post, empty FAQ heading), F16, G13 (`kb-semantic-stage3` file `published` vs `content-strategy.md` Guardrail 5 "held at `status: parked`"; both files re-checked), LP.

### New this run

G14 to G17. All appear in the table below.

## Prioritized Findings

| ID | P | Title (GitHub-issue style) | URL / source file | Evidence | Recommended fix |
|---|---|---|---|---|---|
| **G1** | **P0** | Compare pages pitch the retired AI-organization offer | `/compare/soleur-vs-cursor/`, `/compare/soleur-vs-devin/` (`pages/compare-soleur-vs-*.njk`) | Unchanged since 12-21. Cursor meta: "Soleur is a full AI organization that reaches beyond engineering… for solo founders". Summary: "If your only bottleneck is engineering, Cursor is the better tool." FAQ + JSON-LD: "Soleur is an AI organization that runs every department" (2× "runs every"). "Cursor reached… 1 billion dollars" stated as fact. Devin meta: "dropped from 500 to 20 dollars a month… full AI organization". Both end on `claude plugin install`. | R-25 / R-26 (unchanged). Use the 12-24 fractional CTO post as the voice model: name the founder's problem, say honestly where the competitor wins, pair each Soleur claim with its control, end on "Apply as a Beta Tester". (#14001) |
| **G2** | **P0** | Remove banned "$95,000/mo" comparison from AI agents guide | `/ai-agents-for-solo-founders/` | `$95,000/mo … One platform` (table); "runs roughly 95,000 dollars per month" (visible FAQ + JSON-LD). Banned claims list names `$95,000/mo`. Footer "Learn" link. | R-27 (unchanged). Delete the table and that FAQ in both places. Check why Guard 1 lets it through (UNVERIFIED; tests not run). |
| **G14** | **P1** | Align "Do I still need a human CTO?" FAQ with the fractional CTO post | `/ai-cto/` (`pages/ai-cto.njk`, FAQ) | "Not to keep your product running and improving during the beta." The 12-24 post: "It does not stand in for a human executive… A human CTO remains the better choice for those moments." The brand guide bans "replace your CTO" and prefers "the technical co-founder you never had to hire". The page never says when a human is the better choice, and does not link the new post. | R-35: rewrite the answer with the boundary (below). Link the fractional CTO post from the answer and from Related Reading (R-31). The same text is in the page's JSON-LD (2 occurrences in `ai-cto.njk`), so update both. |
| F2 | P1 | Give Segment B posts their own blog category, listed first | `/blog/` (`pages/blog.njk`) | See Delta (WORSE). 5 Segment B posts are split across "Engineering Deep Dives" and "Soleur vs. Competitors". CaaS is the first section. | R-28 (updated): add "Taking Your SaaS From MVP to Production" first, matched on `launch-readiness`, `handover`, `production-readiness`, `founder-guide`, `fractional-cto`. Exclude those tags from the "comparison" and catch-all sections. Move CaaS last as "Phase 2+ Vision". |
| F1 | P1 | Retarget blog index title away from "agentic engineering" | `/blog/` | seoTitle "…Agentic Engineering and AI-Assisted Software Engineering for SaaS Founders"; H1 "Blog". | R-28. |
| G8 | P1 | Distribute the 4 undistributed Segment B posts | `distribution-content/` | See Delta (WORSE). | Re-schedule the 12-15 thread. Create files for 12-17, 12-22 and 12-24 (LinkedIn Personal, X, Bluesky, Discord; no HN, per the Blog note). Lead with the 12-24 fractional CTO post on LinkedIn: it answers the commercial question founders ask in threads. |
| G9 | P1 | Publish the technical cofounder comparison and one shareable piece | `seo-refresh-queue.md` § Segment B Topics | PARTIAL. 4 of 10 rows written. "technical cofounder" has 0 hits outside the queue; the site uses the hyphenated "co-founder" only. Queue rows still say "Queued". | Next: "Looking for a Technical Cofounder After Building Your MVP?" (Pillar 2, commercial), then "How to Keep Your SaaS Running Without a CTO" (Pillar 2). Shareable: the "70% problem" explained in plain words, with Addy Osmani cited. Mark the 4 generated rows "Published". |
| G5 | P1 | Restore a homepage FAQ in Segment B language | `/` (`index.njk`) | Unchanged (re-dated 12-25). No Q&A content on the homepage. | R-29 (updated with a fractional CTO question). |
| G6 | P1 | Name the founder's trigger problems on the homepage | `/` | 0 hits for "MVP", "freelancer", "Lovable", "launch", "security questionnaire". There are now posts to link for 3 of the 4 trigger cards. | R-30 (updated: the "app broke" card now links the Lovable/Bolt post). |
| G7 | P1 | Finish the Pillar 1 cluster and link it from money pages | `/`, `/ai-cto/`, `_data/pillars.js`, checklist and freelancer posts | PARTIAL (see Delta). | Add an `mvp-to-production` series: pillar = 12-17 checklist; clusters = 12-15 freelancer, 12-22 Lovable/Bolt, 11-04 MVP; 12-24 fractional CTO as the Pillar 2 seed. Adding related links to the checklist and freelancer posts is a facts-only change under the Scope rule. |
| G3 | P1 | Move legacy solo-founder guides out of the footer or badge them | `/solo-founder-ai-stack/`, `/ai-cmo/`, `/ai-agents-for-solo-founders/`; `_data/site.json` "Learn" group | WIDENED (Founder rule). Footer "Learn" still lists all 3 next to "AI CTO"; it lists none of the 5 Segment B posts. | Move the 3 pages under a "Phase 2+ vision guides" label or add the vision banner. Remove "written by a founder running it". Replace them in "Learn" with the checklist and fractional CTO posts. Fold in D1. |
| D1 | P1 | Drop "2026" from evergreen page titles before Jan 1 | 5 page seoTitles + CaaS body | ESCALATED. | Remove the year in the G3 PR this week. |
| G10 | P2 | Fact-refresh December posts that describe the pre-beta offer | 12-07, 12-08, 12-09 posts | Unchanged. | R-33 (unchanged). |
| G11 | P2 | Stop "run their SaaS engineering" on getting-started | `/getting-started/` | Survived the 12-27 edit. | R-32b. |
| F3 | P2 | Fix getting-started title promising "AI Organization in Two Commands" | `/getting-started/` | Unchanged. "Two commands" is true for Claude Code only; the page now covers 7 tools. | R-32a (updated tool list). |
| G12 | P2 | Sharpen AI CTO page title and add a fractional CTO answer | `/ai-cto/` | seoTitle unchanged. "non-technical" appears once in body; "fractional CTO" 0 hits, although the post now exists. | R-31 (updated). |
| A1 | P2 | Use one supported-tool list | `/getting-started/` and 5 other pages | WIDENED (7 / 5 / 4). | Keep the full list on `/getting-started/` only. Make both FAQs say "the harnesses listed above" instead of re-listing. Elsewhere, link to it. |
| G15 | P2 | Use "maintain my Lovable app" in the Lovable/Bolt post body | `blog/lovable-bolt-mvp-to-production.md` | The queue's first target query is "maintain my Lovable app". The post has 0 hits for "maintain" and 0 for "broke in production". Title and seoTitle cover "MVP to production" only. Under the Blog Scope rule the title, seoTitle and meta are now locked. | R-36: add one FAQ (visible + JSON-LD) that uses the query naturally. Do not change title or meta. |
| G16 | P2 | Fix the fractional CTO post's OG alt text, and give Segment B posts distinct images | 12-22, 12-24, 12-17, 12-15, 11-04 posts | All 5 Segment B posts use `blog/og-what-your-mvp-is-missing.png`. The 12-24 post's `ogImageAlt` reads "Three gold bars of different lengths… three ways to cover engineering", which describes an image that is not the file used. Inaccurate alt text is read by screen readers and AI crawlers. | Short term: set the 12-24 alt to the real image's description, or create the 3-bar image it describes. Image production goes to seo-aeo / design. |
| G17 | P2 | Update legacy series descriptions in `pillars.js` | `_data/pillars.js` | Rendered series boxes still say "where an AI organization wins" (`soleur-comparisons`) and "How one person runs a whole company on AI agents" (`agentic-solo-founder`). This is site data, not a dated post body, so the Scope lock does not apply. The same fix was already made to the `billion-dollar-solo-founder` box on 12-14. | R-37. |
| C2 | P2 | Update legal pages' supported-tool list | `pages/legal/*.md` | 4 tools. | Legal-compliance-auditor. (#13021) |
| F9 | P2 | Remove "GPT-4o for strategy" from vision | `/vision/` | Unchanged. | Roadmap tense. (#9500) |
| F12 | P2 | Replace "is trained" on agents FAQ | `/agents/` | Unchanged (visible + JSON-LD). | "Each agent is set up for one function". (#13022) |
| N8 | P2 | Fix series box on build-in-public posts | `pillar: billion-dollar-solo-founder` | Unchanged. | Drop the key or add a build-in-public series. |
| D3 | P2 | Update CaaS page "2026 is the year" framing | `/company-as-a-service/` | Unchanged. Becomes outdated on 01-01. | R-22 with a fact-checker pass; can ship with D1. |
| N6 | P2 | Add a future-date gate to the blog collection | `eleventy.config.js` | No date filter. Exposure is zero (newest post is 12-24). | Unchanged. (#11132) |
| F13 | P3 | Give community page a descriptive title | `/community/` | "Community — Soleur". | "Soleur Community — Build and Discuss With the Team". |
| N3 | P3 | Move "Known external tools" to the developer footer group | `_data/site.json` | Still under Company. | Move it to "Developers". |
| N9 | P3 | Fill or remove empty FAQ heading | 11-04 recurring-job post | Unchanged. | R-15. |
| F16 | P3 | Drop "Definitive" from agentic engineering title | `/agentic-engineering/` | Unchanged. | Land with D1. |
| G13 | P3 | Reconcile parked vs published status of the hosted-memory social post | `distribution-content/2026-12-08-kb-semantic-stage3-hosted-ga.md` vs `content-strategy.md` Guardrail 5 | `status: published` vs "held at `status: parked`" (strategy re-dated 12-25 without fixing it). | Fix whichever is wrong. |
| LP | P3 | Fact-fix pre-Wave-2b dated-record posts | 10-23, 10-26, 10-27, 11-03, 11-04, 11-19 posts | Unchanged. | Facts only. |

## Per-Page Analysis

Readability is judged against the General register. Search keywords come from `content-strategy.md` § Search language and the Blog Search rule.

| Page | Title / H1 | Detected target keywords | Keyword alignment | Search intent match | Readability / voice | Issues |
|---|---|---|---|---|---|---|
| `/` | "Soleur — Your AI Engineering Department \| An AI CTO for Your SaaS" / "Your AI Engineering Department" | AI engineering department; AI CTO; technical co-founder | **Strong** head, **weak** body (no founder trigger words) | Navigational/commercial: matched. Informational: no FAQ. | **Strong.** The spending tile already uses the 12-25 boundary wording ("Running work finishes; your own providers bill directly"). Slip: "Specialist agents build and test each change". | G5, G6, G7 (P1); R-34 |
| `/pricing/` | "Apply as a Beta Tester — Pricing and Beta Program \| Soleur" | Soleur pricing; beta tester | **Good** | Transactional: matched | **Strong.** Re-dated 12-25; no regressions found. | none |
| `/ai-cto/` | "AI CTO for Your SaaS: Helps You Ship, Operate and Maintain It \| Soleur" / "An AI CTO and AI engineering team that help you ship, operate and maintain your SaaS" | AI CTO; AI CTO for SaaS | **Good**; misses "fractional CTO", "technical cofounder" | Informational + commercial: matched; the strong bolded definition is citation-friendly | **Strong**, except the human-CTO FAQ (G14). The pricing paragraph matches the new spending-limit wording word for word. | **G14 (P1)**, G7 (P1), G12 (P2) |
| `/about/` | "About Jean Deruelle" | founder of Soleur | **Good** | Navigational: matched | **Strong.** Now names the "core team of 4 engineers and builders" (visible + JSON-LD), in line with the 12-25 Founder rule. | none |
| `/getting-started/` | "Get Started with Soleur — Install Your AI Organization in Two Commands" / "Run the self-hosted Soleur plugin." | install Soleur; self-hosted plugin | **Misaligned title** | Navigational (developer): matched below the title | Good for developers. The 12-27 edit added DSH and left the FAQs behind. | F3, G11, A1 (P2) |
| `/blog/` | "Soleur Blog — Agentic Engineering…" / "Blog" | agentic engineering | **Misaligned** | Founder intent not named; CaaS first | 5 Segment B posts are hard to find | F1, F2 (P1) |
| `/agents/`, `/skills/`, `/vision/`, `/company-as-a-service/` | unchanged | vision / catalogue terms | Acceptable (banner present) | Matched | F12, F9, D3 as before | F9, F12, D3 (P2) |
| `/compare/soleur-vs-cursor/`, `/compare/soleur-vs-devin/` | "…vs AI Organization \| Soleur" | Soleur vs Cursor / Devin | **Misaligned** | Commercial: tells engineering-only buyers to pick the competitor | Retired offer; competitor revenue as fact; terminal ending | **G1 (P0)** |
| `/ai-agents-for-solo-founders/` | "…The 2026 Guide to Delegating Every Department" | AI agents for solo founders | Off-ICP | Old ICP only | **Banned** `$95,000/mo` | **G2 (P0)**; G3, D1 (P1) |
| `/solo-founder-ai-stack/` | "…Replace a 20-Person Team (2026)" | solo founder AI stack | Off-ICP | Old ICP | "runs a one-person company"; "written by a founder running it" (Founder rule) | G3, D1 (P1) |
| `/ai-cmo/` | "AI CMO: …$240K Salary (2026)" | AI CMO | Off-offer | Mismatch | $240K vs $290K; "Role Cluster" | G3, D1 (P1) |
| `/community/` | "Community — Soleur" | community | Weak | Navigational | Fine | F13 (P3) |
| `/agentic-engineering/`, `/glossary/`, `/claude-code-plugins/` | developer reference | agentic engineering; Claude Code plugins; MCP | Correct for the secondary audience | Matched | "Definitive"; "2026" | D1 (P1), F16 (P3) |

### Blog posts published since 12-21

| Post (date) | Founder sentence test | Keyword alignment | Voice / rules | Issues |
|---|---|---|---|---|
| **You Built Your SaaS MVP With Lovable or Bolt. Now What?** (12-22, upd. 12-25) | **Passes.** "A founder whose Lovable/Bolt app is breaking with real users doesn't know whether to start over. After reading, they can secure ownership, backups, a practice copy and alerts, in that order." | **Good.** seoTitle "Lovable or Bolt MVP to Production: What to Do Next" covers "take a Bolt MVP to production". **Misses** the top queued query "maintain my Lovable app" (0 hits for "maintain"). | **Model post.** Opens in the founder's week ("last Thursday something stopped working"). Every term is explained in plain words ("practice copy" instead of staging). Links Lovable and Bolt official sites, as the Do's require. Soleur paragraph: approval, the 12-25 spending-limit wording, human review, ownership, Mon–Fri CET, and "not a certification". Single Beta Tester CTA. 4 FAQs + JSON-LD. Tag `solo-founder` is fine (Segment B includes solo founders). | G15, G16 (P2); F2 (filed under Engineering Deep Dives); G8 |
| **Fractional CTO vs. Dev Agency vs. AI CTO** (12-24, upd. 12-25) | **Passes.** | **Strong.** seoTitle and meta lead with "Fractional CTO Alternative", the exact queued commercial query. | **Model comparison.** Honest about where each option wins, including "It does not stand in for a human executive". Side-by-side table with no prices. Claim-plus-control complete. This is the template the compare pages (G1) should follow. | G14 (the `/ai-cto/` FAQ contradicts it); G16 (wrong alt text); F2 (filed under "Soleur vs. Competitors"); G8 |

**Searchable vs shareable:** both new posts are searchable. The Segment B queue is still **100% searchable**. Flag: no shareable piece yet (see G9).

## Keyword Notes

WebSearch was not attempted (refused by cron containment in every prior run), so there is no volume or difficulty data. Relevance is judged against the Segment B reader. Proposed pillar/cluster: **Pillar 1 = Production Readiness Checklist (12-17)**; **Pillar 2 seed = Fractional CTO vs. Dev Agency vs. AI CTO (12-24)**.

| Keyword / query | Intent | Relevance | Currently targeted by | Change vs 12-21 / gap |
|---|---|---|---|---|
| maintain my Lovable app / take a Bolt MVP to production / Lovable app broke in production | Informational | High | 12-22 post | **NEW coverage** (was none). "maintain…" and "broke in production" phrasing missing (G15). |
| fractional CTO alternative / fractional CTO vs AI CTO | Commercial | High | 12-24 post | **NEW coverage** (was none). `/ai-cto/` still does not mention it (G12, G14). |
| technical cofounder for my SaaS / technical cofounder alternative | Commercial | High | Hyphenated "co-founder" in the hero lines only | Unchanged gap. Next post (G9). |
| freelancer left my SaaS codebase | Informational | High | 12-15 post | Covered; undistributed (G8). |
| production readiness checklist for SaaS | Informational | High | 12-17 post | Covered; make it the pillar (G7). |
| keep SaaS running without a CTO | Informational | High | None | Queued; second Pillar 2 post. Fix G14 first so the site gives one answer. |
| AI CTO / AI CTO for non-technical founders | Commercial | High | `/ai-cto/`, `/` | Covered; seoTitle tweak (R-31). |
| first B2B security questionnaire | Informational | High | None | Queued P2; disclosure gates still apply. |
| Soleur vs Cursor / Soleur vs Devin | Commercial | High / Medium | Compare pages (**misaligned**) | G1 unchanged. |
| AI agents for solo founders / solo founder AI stack / AI CMO | Commercial | Low for current ICP | 3 legacy pages | Badge or move (G3). |
| agentic engineering / Claude Code plugins / MCP | Navigational (developer) | Low for ICP | Developer pages | Keep, but off the blog index title (F1). |

## Rewrite Suggestions

All rewrites use the General register and the claim-plus-control rule, with the 12-25 spending-limit wording. Each was checked against the Banned claims list (no prices, no "runs your SaaS", no "replace your CTO", no "24/7", no hard-cap wording, no agent counts on Segment B pages, no CaaS as the current offer). **Unchanged from 12-21 and still apply:** R-25a to R-25d, R-26, R-27, R-32b, R-33, R-34. Updated or new ones are below.

| ID | Page | Element | Current | Suggested | Rationale |
|---|---|---|---|---|---|
| **R-35** (new) | `/ai-cto/` | FAQ "Do I still need a human CTO?" | "Not to keep your product running and improving during the beta. The AI CTO does the engineering execution, the Soleur team reviews your project too, and you keep the decisions: what to build, what to spend and when to release. Many founders also use it to get an outside view on a developer's work." | "For the everyday work of keeping a live SaaS healthy and moving, often not. Your AI CTO plans and builds the changes you approve, and during beta the Soleur team reviews the work. A human CTO is still the better choice when you need someone to speak for you to investors, hire engineers or make a company-defining technical call. Many founders pair a few hours of a fractional CTO with Soleur for the everyday work. See [fractional CTO vs. dev agency vs. AI CTO](/blog/fractional-cto-vs-dev-agency-vs-ai-cto/)." | G14. Gives the site one answer, avoids "replace your CTO" framing, and links the money page to its cluster post. |
| R-31 (updated) | `/ai-cto/` | seoTitle; Related Reading | "AI CTO for Your SaaS: Helps You Ship, Operate and Maintain It \| Soleur"; Related Reading includes "Agentic Engineering" | seoTitle: "AI CTO for Non-Technical SaaS Founders: Ship and Maintain Your SaaS \| Soleur". Related Reading: replace "Agentic Engineering" with "Fractional CTO vs. dev agency vs. AI CTO" (12-24) and "Production readiness checklist" (12-17). | G12, G7. The fractional FAQ that R-31 proposed on 12-21 is now covered by R-35. |
| R-28 (updated) | `/blog/` | seoTitle / meta / H1 / categories | As 12-21 | seoTitle: "Taking Your SaaS From MVP to Production — Soleur Blog". Meta: "Plain-language guides for non-technical SaaS founders: launch readiness, freelancer handovers, Lovable and Bolt apps, and choosing between a fractional CTO, an agency and an AI CTO." H1: "Launch your SaaS safely and keep it running". First category "Taking Your SaaS From MVP to Production" matching `launch-readiness`, `handover`, `production-readiness`, `founder-guide`, `fractional-cto`; exclude those from later sections. CaaS last as "Phase 2+ Vision: Company-as-a-Service". | F1, F2. The meta now names the two new posts' queries. |
| R-29 (updated) | `/` | New FAQ | (none) | Keep the 5 Q&As from 12-21, but change the cost answer's last clause to the 12-25 wording: "…You set a monthly spending limit, and we pause starting new work at it until you approve more." Add: **Is Soleur an alternative to a fractional CTO?** "For keeping a live product healthy, it can be. Your AI CTO plans and ships the work you approve; a human CTO is still the better choice for investor conversations and hiring. [Compare the options](/blog/fractional-cto-vs-dev-agency-vs-ai-cto/)." | G5. The 12-21 cost answer said "extra work never goes above the limit you set". That wording is now banned ("never above the monthly limit"). **Do not ship the 12-21 R-29 text as written.** |
| R-30 (updated) | `/` | "Sound familiar?" section | (none) | As 12-21, but the third card links the new post: "**The app broke with real users.** You built it with Lovable or Bolt and each fix breaks something else. → [What to do next](/blog/lovable-bolt-mvp-to-production/)". | G6, G7. 3 of 4 cards now have a matching post. |
| R-32a (updated) | `/getting-started/` | seoTitle / meta | "Get Started with Soleur — Install Your AI Organization in Two Commands" / "Install the source-available Soleur plugin in two commands…" | "Self-Hosted Soleur Plugin: Setup for Claude Code, Codex and More \| Soleur" / "Install the free, source-available Soleur plugin (BSL 1.1) in your own coding harness, with setup steps for Claude Code, Codex, Grok Build and other supported harnesses." | F3, A1. Does not re-list all 7 tools, so it cannot drift again. |
| **R-36** (new) | Lovable/Bolt post | New FAQ (visible + JSON-LD) | (none) | **How do I maintain my Lovable app once customers depend on it?** "Treat every change as something to try first and approve second. Make changes in a practice copy of the app, check that sign-in, payments and each customer's data still work, and only then release. Keep tested backups and an alert that reaches a named person, so you hear about problems before your customers do." | G15. Uses the queued query once, naturally. Title, seoTitle and meta stay locked per the Blog Scope rule. Confirm with the content owner that adding an FAQ to a 6-day-old post counts as in scope. |
| **R-37** (new) | `_data/pillars.js` | `soleur-comparisons` and `agentic-solo-founder` descriptions | "Head-to-head comparisons of Soleur against AI coding agents, agent frameworks, and agentic platforms — where each tool fits and where an AI organization wins." / "How one person runs a whole company on AI agents — the tools, the compounding knowledge, and the loops that keep the org working from your real codebase." | "Earlier head-to-head comparisons of Soleur's self-hosted plugin with AI coding agents and agent frameworks, kept as dated records." / "Earlier writing on how very small teams use AI agents across a company. Today Soleur starts as your AI Engineering Department." | G17. Same pattern as the 12-14 rename of the `billion-dollar-solo-founder` box. Keys stay as they are. |
| **R-38** (new) | 12-24 post | `ogImageAlt` | "Three gold bars of different lengths on a dark background, standing for three ways to cover engineering" | Until a dedicated image exists: "A short ranked list of gaps, drawn as gold bars of falling length" (the description of the file actually used). | G16. Alt text must describe the image shown. |

## Top 5 Actions

1. **Ship the two P0s (G1, G2).** Delete the `$95,000/mo` table and FAQ (R-27). Rewrite both compare pages in the voice of the 12-24 fractional CTO post (R-25, R-26).
2. **Make `/ai-cto/` agree with the new post (G14, G12, G7).** Rewrite the human-CTO FAQ (R-35) and link the fractional CTO and checklist posts from Related Reading (R-31).
3. **Distribute the five Segment B posts (G8).** Start with the 12-24 fractional CTO post and the 12-17 checklist. Re-schedule the stale freelancer thread.
4. **Year-end sweep before 01-01 (D1, G3, D3, F16, G17).** Remove "2026" from the 5 evergreen titles. Badge or move the 3 legacy guides out of the footer "Learn" group and put the checklist and fractional CTO posts there instead. Update the two legacy series descriptions in `pillars.js`.
5. **Fix the blog front door and the homepage (F1, F2, G5, G6).** R-28 for the blog index. R-30 and R-29 for the homepage, **using the updated R-29 cost wording** (the 12-21 text now breaks the hard-cap ban).

## Caveats

- WebFetch was refused by cron containment. WebSearch, `git log`, `curl` and the Eleventy build were not attempted (refused in prior runs; this run was told not to run git). No rendered page was checked; every status comes from source.
- The G14 answer text appears twice in `ai-cto.njk` (visible FAQ and JSON-LD). R-35 must be applied to both copies. JSON-LD mechanics belong to seo-aeo-analyst.
- Whether Guard 1 passes `/ai-agents-for-solo-founders/` is **UNVERIFIED**. Tests were not run.
- G8 relies on the `status:` field in `distribution-content/`. Posts may have been shared by hand.
- "Published" for the 12-22 and 12-24 posts is inferred from their past `date:` given there is no date gate (N6).
- G16 assumes `og-what-your-mvp-is-missing.png` shows the "ranked list of gold bars" that 4 of the 5 posts describe. The image file was not opened.
- Evidence cites quoted text and file names, not line numbers.
- New findings G14 to G17 have no GitHub issues; this run was told not to create any.
