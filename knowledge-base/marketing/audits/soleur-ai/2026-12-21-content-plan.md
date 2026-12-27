---
title: Content Plan — soleur.ai — 2026-12-21
date: 2026-12-21
type: content-plan
site: https://soleur.ai
---

# Content Plan — soleur.ai — 2026-12-21

This plan uses the three audits from this cycle:

- [2026-12-21-content-audit.md](./2026-12-21-content-audit.md): **2 P0, 8 P1, 18 P2.** 12 of 19 audited pages (63%) are aligned or acceptable. The 12-14 to 12-16 Segment B repositioning closed the old P0 (developer wording on the homepage) and 12 other findings, and partly closed 2 more. 6 findings no longer apply.
- [2026-12-21-aeo-audit.md](./2026-12-21-aeo-audit.md): **76/100 (B+), up 1.** The 8-part diagnostic is 81, up 2. Fixed: 3 tracked rows (#9107, #8462, and the 12-07 finding #13650 about the `/ai-cto/` benchmark). 7 more are partly fixed. 5 findings are new (N21 to N25).
- [2026-12-21-seo-audit.md](./2026-12-21-seo-audit.md): **78/100 (B)**, the same score for the eighth run in a row. No category moved a whole point. Freshness, `llms.txt` and FAQ coverage on new posts all improved. There are 2 new findings: SEO-19 (P2) and SEO-20 (P3).

## Scores and trend

| Audit | 11-23 | 11-30 | 12-07 | **12-21** | Change |
|---|---|---|---|---|---|
| AEO (SAP) | 75 (B+) | 75 (B+) | 75 (B+) | **76 (B+)** | +1 |
| AEO (8-component) | 79 | 79 | 79 | **81** | +2 |
| Technical SEO | 78 (B) | 78 (B) | 78 (B) | **78 (B)** | 0 |
| Content findings (P0/P1) | 46 (2/12) | 49 (2/12) | 50 (1/12) | **28 (2/8)** | Backlog reset by the repositioning |

There was no 12-14 run.

**How to read this:**

- **All three audits read source files only, for the tenth run in a row.** Cron containment blocked WebFetch, WebSearch, curl and the Eleventy build (#8467, #6088). The findings assume `main` is what is deployed.
- **The repositioning prevented the predicted drop to 74 (C).** The 12-07 plan expected AEO to fall on 2026-12-21, when the core pages would pass 60 days without review. The 12-13 to 12-16 rewrite re-dated and rewrote those pages first.
- **The site now has two definitions of Soleur.** The homepage, `/pricing/`, `/ai-cto/` and `/about/` say "Your AI Engineering Department". The compare pages, `/getting-started/` title, `/agents/`, the CaaS pillar and the 12-08 post still say "AI Organization". Most of this cycle's backlog comes from that split.

## Headline

**The new positioning is live on the core pages, but the content around them still sells the old offer.** One page breaks a brand rule by name: `/ai-agents-for-solo-founders/` still shows the banned "$95,000/mo" comparison (#14463). The compare pages tell engineering-only buyers to choose Cursor (#14001). The first two founder posts written for the new offer have not been distributed, and nothing on the site links to them (#14465, #14464). The two cheapest high-value actions this week are:

1. Delete the $95K table and its FAQ.
2. Re-schedule the 12-15 freelancer thread.

## Part 1 — Findings mapped to issues (one issue per defect, per #8469)

### New this cycle

| # | Finding | Source | Priority | Issue |
|---|---|---|---|---|
| G2 | `/ai-agents-for-solo-founders/` shows the banned "$95,000/mo" role-cost table and FAQ (visible text and JSON-LD). Guard 1 may have a gap | Content G2 | **P0** | **#14463** (new) |
| G5 / N22 | The homepage FAQ and its FAQPage schema were removed in the 12-16 rewrite | Content G5, AEO N22 | P1 | **#14468** (new) |
| G6 / G7 | The homepage never names the founder's trigger problem. The Segment B posts are orphaned: no links from `/` or `/ai-cto/`, and no `pillars.js` series | Content G6, G7 | P1 | **#14464** (new) |
| G8 / G9 / G13 | The 12-15 thread is stale and the 12-17 post has no distribution file. 8 of 10 queued Segment B topics are unwritten. The 12-08 post is marked both parked and published | Content G8, G9, G13 | P1 | **#14465** (new) |
| N21 / SEO-19 / F3 / G11 | Two definitions of Soleur: "AI Organization" survives on `/getting-started/`, `/agents/` and the 12-08 post | AEO N21, SEO-19, Content F3, G11 | P1 | **#14466** (new) |
| N23 / N24 / G12 | `/ai-cto/` lost its Built In and PayScale citations, has no cost number, says "Many founders" and has no fractional-CTO answer. The 12-15 and 12-17 posts cite no outside source | AEO N23, N24, Content G12 | P2 | **#14469** (new) |
| G10 | The 12-07, 12-08 and 12-09 posts still mention the waitlist and a "full AI team" | Content G10 | P2 | **#14467** (new) |
| G1 | The compare pages pitch the retired AI-organization offer and tell engineering buyers to choose Cursor | Content G1 | **P0** | #14001 (existing Segment B pass; evidence in the audit issue) |
| G3 | Legacy solo-founder guides sit in the footer next to `/ai-cto/` with no vision badge | Content G3 | P1 | #14001 |
| N25 | The glossary does not define "AI Engineering Department" or "AI CTO" | AEO N25 | P2 | #14001 (glossary is in scope) |
| SEO-20 | Homepage `SoftwareApplication` schema describes only the free plugin | SEO-20 | P3 | None (P3). Fold into #14468 |

### Carried (status this cycle)

| # | Finding | Priority | Issue | Status |
|---|---|---|---|---|
| 1 | Developer wording on `/` and `/pricing/` | was P0 | #11133, #9588 | **Fixed** by the 12-16 rewrite. Close after a live check |
| 2 | Citation tracker never run (27 Mondays missed) | **P0** | #6084 | Open |
| 3 | No mentions on third-party sites (flat for 11 cycles) | **P0** | #5610, #2601 | Open |
| 4 | No publish-date gate. The parked 11-19 post has been live for 32 days, and the 12-07 post is live while its social posts are on hold | **P0** (SEO) | #11132 | Open |
| 5 | Cron containment blocks the build, WebFetch, WebSearch and curl | **P0** (process) | #8467, #6088 | Open (tenth run) |
| 6 | `/vision/` present tense | P1 (was P0) | #6376 | Partly fixed: a Phase 2+ banner was added. "GPT-4o for strategy" is still written as shipped (#9500) |
| 7 | Founder posts filed under "Engineering Deep Dives"; blog title targets "agentic engineering" | P1 | #9104, #9105 | **Worse.** The 3 Segment B posts are hidden, and the CaaS section is listed first |
| 8 | FAQPage schema with no visible FAQ (5 posts; empty heading on the 11-04 post) | P1 | #9101 | Open |
| 9 | Founder `Person` `sameAs` conflict (`about.njk` vs posts) | P1 | #9102 | Open |
| 10 | Supported-tool list: 6 vs 5 tools on `/getting-started/`; 4 on legal pages | P1 / P2 | #11833, #13021 | Open |
| 11 | Arc posts cite no outside source | P1 | #11135, #13178 | Open |
| 12 | Getting-started "Two Commands" / install-first landing | P1 | #9107, #2669 | Body fixed; title moved to #14466 |
| 13 | Competitor revenue stated as fact; terminal endings on commercial pages | P1 | #7179, #12794 | Open; fold into the #14001 compare rewrite |
| 14 | Year rollover: "2026" in 6 page titles and the CaaS body. **Becomes P1 on 2027-01-01, 10 days away** | P2 | #13177 | **Worse** |
| 15 | Cursor prices "as of June 2026" and "70%" ×3, including JSON-LD | P2 | #9111 | **Deadline 2026-12-31** (Authority −1 if missed) |
| 16 | Reused OG cards (8 posts and 2 pages; `/ai-cto/` uses the generic image); generic `og:image:alt` (47 of 50 posts); homepage `og:title` | P2 | #11137, #2557, #2674 | **Worse** |
| 17 | Sitemap `lastmod` ignores `updated:` (5 posts); 22 undated URLs; `statsLastVerified` 76 days old | P2 | #9106, #7180, #8468, #11138 | Open |
| 18 | `llms.txt` has no blog section | P2 | #7181 | Partly fixed (more pages; agent count no longer hardcoded) |
| 19 | `pillars.js` labels blog posts as pillars; the build-in-public series box is wrong on 12 posts | P2 | #8463, #8464 | Open |
| 20 | Amodei "as soon as 2026"; CaaS "2026 is the year" | P2 | #9589 | Open (January) |
| 21 | `/agents/` "trained"; `/ai-cmo/` $240K vs $290K | P2 | #13022, #9499 | Open (#9499 now overlaps #14001) |
| 22 | `/community/` generic title | P2 | #6083 / #5618 / #6377 | Open (3 duplicates; consolidate per #8147) |
| 23 | 12-09 thread links; merged-PR stat in 3 versions | P2 | #13648, #13649 | The thread date has passed; #13649 is still open |

## Part 2 — Prioritised plan

### P0 — this week (before 2026-12-31)

1. **Delete the "$95,000/mo" table and FAQ from `/ai-agents-for-solo-founders/` (#14463).** It is a one-file deletion, and the brand guide bans the figure by name. Check whether Guard 1 catches it. If it does not, fix the guard.
2. **Run the compare-page rewrite under #14001 (G1).** Re-angle Cursor and Devin as tools for people who write code, with Soleur as the AI Engineering Department for the founder whose MVP was built with them. Keep "Soleur vs X" in the titles. Attribute or drop the Cursor revenue figure (#7179). End on "Apply as a Beta Tester" plus a link to the developer docs (#12794).
3. **Add the date gate before the next dated merge (#11132).** Hold `parked` posts too. **SEO back to about 83.**
4. **Run the citation tracker once (#6084).** It is the only lever on Presence (25% of AEO).
5. **Re-check or remove the Cursor prices and the three "70%" lines by 12-31 (#9111).** The 70% lines can go in the same PR as item 1.
6. **Widen the cron allowlist (#8467, #6088).** Allow read-only WebFetch to soleur.ai and an Eleventy build into a run-root tmp. Ten runs have produced no production evidence.

### P1 — Segment B content calendar (late December to January)

| Slot | Piece | Target query | Issue |
|---|---|---|---|
| Now | **Re-schedule the 12-15 freelancer thread; create the 12-17 checklist distribution file** (LinkedIn Personal, X, Bluesky, Discord; no HN) | n/a (distribution) | #14465 |
| Week of 12-28 | **"You Built Your SaaS MVP With Lovable or Bolt. Now What?"** Pillar 1, 2+ outside sources, visible FAQ, Beta Tester CTA | maintain my Lovable app / take a Bolt MVP to production | #14465 |
| Early January | **"Fractional CTO vs. Dev Agency vs. AI CTO"** Pillar 2, commercial. Link it from `/ai-cto/` | fractional CTO alternative | #14465, #14469 |
| Mid January | **"Looking for a Technical Cofounder After Building Your MVP?"** Pillar 2 | technical cofounder for my SaaS | #14465 |
| Late January | A plain-language take on Addy Osmani's "70% problem" (AI builders get you 70% of the way there), with the source cited | AI app builder last 30% | #14465 |

Cadence: 2 posts a month. Each post's `date:` is its merge date. Each post links to the `mvp-to-production` pillar (12-17 checklist) and one sibling post (#14464).

### P1 — repair PRs

| PR | Scope | Issues | Expected lift |
|---|---|---|---|
| **A. Homepage completion** | Restore a 5-question FAQ with FAQPage schema in Segment B language. Add a "Sound familiar?" section with 4 trigger cards. Link to the Segment B posts. Widen the `SoftwareApplication` schema to cover the hosted beta (SEO-20) | #14468, #14464 | AEO Structure +1, SEO +1 |
| **B. One definition of Soleur** | Fix the `/getting-started/` seoTitle and body verb. Fix the `/agents/` title and meta. Add a facts line to the 12-08 post. Add glossary entries for "AI Engineering Department" and "AI CTO" (#14001) | #14466, #14001 | AEO Entity +1 |
| **C. Secondary-page Segment B pass** | Compare pages (G1), footer guides moved under a "Phase 2+ vision guides" group or given a vision badge (G3), `/ai-cmo/`, the CaaS pillar, `/community/`. Drop "2026" from titles in the same PR (#13177) | #14001, #13177, #9499, #6083 | Removes both P0s; Freshness |
| **D. Blog hub** | Add "Taking Your SaaS From MVP to Production" as the first category. Move CaaS last and label it as vision. Retarget the seoTitle away from "agentic engineering" | #9104, #9105 | Structure +1 |
| **E. Citations** | Restore the `/ai-cto/` cost sources. Add a fractional-CTO FAQ. Scope "Many founders". Add 2+ sources to the 12-15 and 12-17 posts. Arc posts | #14469, #11135, #13178 | AEO Citations +1 |
| **F. Schema parity** | Visible FAQ on the 5 schema-only posts. Make founder `sameAs` consistent. Unique OG cards (now 10 reuses) | #9101, #9102, #11137 | SEO +2 |

**Expected if the P0 items and PRs A–F land:** AEO about 79–80 (B+), or 82–83 with a tracker run. SEO about 86–88.

### P2 — time-boxed

- **By 2026-12-31:** Cursor prices and "70%" (#9111).
- **First week of January:** Year rollover (#13177). Drop "2026" from the 6 titles and the CaaS body. If this slips past 01-01 it becomes P1.
- **January:** facts-only refresh of the December posts (#14467). Amodei fact update (#9589). Core-page `statsLastVerified` re-check, now 76 days old (#11138, #8468).
- **Social and AI metadata:** #2674, #2557, #7181 (blog section in `llms.txt`), #13649 (one dated merged-PR count).

### P3 — hold

New pillars, compare pages and use-case pages stay on hold until #14001 and #8463/#8464 are resolved. The only exception is the Segment B queue above. SEO-12 to SEO-18 are carried without change.

**Content-writer checklist (carried, with additions):**

- Use at least 2 outside sources.
- Name the products you describe.
- Take cross-page facts from `_data/`.
- Set `date:` to the merge date.
- Put no year in evergreen H2s or body text.
- Put no terminal commands on commercial-intent pages.
- **New:** define Soleur only as "your AI Engineering Department" outside vision pages.
- **New:** every new post gets a distribution file in the same PR.
- **New:** no public price and no role-cost totals.

## Part 3 — Keyword note

WebSearch is still blocked in cron, so volumes have not been checked. Keyword priority now follows `content-strategy.md` § Search language (Segment B). The developer set from 2026-05-25 is retired for the hosted offer. The queries to lead with:

- "maintain my Lovable app" / "take a Bolt MVP to production": highest intent and unclaimed
- "fractional CTO alternative": commercial; `/ai-cto/` does not mention it
- "technical cofounder for my SaaS": commercial and unclaimed
- "agentic engineering": **do not target** on founder pages (Blog Search rule). The `/blog/` title still targets it (#9105)

Rule until research is re-run: **the title names the founder's problem, the mechanism appears only in the body, and a year appears only where the query includes one.**
