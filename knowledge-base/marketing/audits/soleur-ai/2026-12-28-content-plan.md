---
title: Content Plan — soleur.ai — 2026-12-28
date: 2026-12-28
type: content-plan
site: https://soleur.ai
---

# Content Plan — soleur.ai — 2026-12-28

This plan uses the three audits from this cycle:

- [2026-12-28-content-audit.md](./2026-12-28-content-audit.md): **2 P0, 10 P1, 14 P2, 6 P3 (32 findings).** 12 of 19 audited pages (63%) are aligned or acceptable. That is the same as 12-21, and the same 7 pages are misaligned. Nothing was fully fixed and 2 findings were partly fixed (G7, G9). 5 got worse, wider or were escalated (F2, G8, A1, G3, D1). 4 are new (G14 to G17).
- [2026-12-28-aeo-audit.md](./2026-12-28-aeo-audit.md): **76/100 (B+), no change.** The 8-component diagnostic is also flat at 81. 4 findings are new (N28 to N31).
- [2026-12-28-seo-audit.md](./2026-12-28-seo-audit.md): **78/100 (B), no change**, the ninth identical score in a row. Nothing was fixed. 5 findings got worse (SEO-04, -05, -13, -14, -19). 2 are new: SEO-21 (P2) and SEO-22 (P3).

## Scores and trend

| Audit | 11-30 | 12-07 | 12-21 | **12-28** | Change |
|---|---|---|---|---|---|
| AEO (SAP) | 75 (B+) | 75 (B+) | 76 (B+) | **76 (B+)** | 0 |
| AEO (8-component) | 79 | 79 | 81 | **81** | 0 |
| Technical SEO | 78 (B) | 78 (B) | 78 (B) | **78 (B)** | 0 |
| Content alignment (pages) | n/a | n/a | 12/19 (63%) | **12/19 (63%)** | 0 |
| Content findings (P0/P1) | 49 (2/12) | 50 (1/12) | 28 (2/8) | **32 (2/10)** | +4 new |

**How to read this:**

- **All three audits read source files only, for the eleventh run in a row.** Cron containment blocked WebFetch, curl and the Eleventy build (#8467, #6088). The findings assume `main` is what is deployed.
- **This was a week of writing, not repair.** Two good Segment B posts shipped: the Lovable/Bolt guide (12-22) and the fractional-CTO comparison (12-24). Four core pages were re-dated (`/`, `/pricing/`, `/about/`, `/getting-started/`). None of the open defects from 12-21 was fixed, so no score moved.
- **Correction to the content audit (G8).** The audit reports "0 of 5 Segment B posts distributed", based on the `status:` field in `distribution-content/`. That is wrong for the 12-22 and 12-24 posts. The content publisher did send them: the LinkedIn Company Page step failed with a 401 (#14547, #14649), and the expired LinkedIn tokens are tracked in #13192 and #13193. **What is actually undistributed:** the 12-15 freelancer thread (`status: stale`) and the 12-17 checklist post, which has no distribution file.
- **Two deadlines fall before the next audit (2027-01-04).** Cursor prices "as of June 2026" must be re-checked by 12-31 (#9111), or AEO Authority drops 1 and the score falls to 75. "2026" in 5 evergreen seoTitles becomes stale on 01-01 (#13177, now escalated to P1).

## Headline

**The new Segment B content is good, but it is still not connected to the offer, and the old pages still contradict it.** Both P0s from 12-21 are still live: the banned "$95,000/mo" table on `/ai-agents-for-solo-founders/` (#14463), and the compare pages selling the retired "AI organization" offer (#14001). One new defect matters this week. `/ai-cto/` tells founders they do not need a human CTO "to keep your product running", while the 12-24 post says an AI CTO cannot replace one (#14851). The five founder posts link to each other, but not to `/ai-cto/` (#14464).

The three cheapest high-value actions before 2027:

1. Delete the $95K table and its FAQ (#14463), and re-check or remove the Cursor prices in the same PR (#9111, deadline 12-31).
2. Make `/ai-cto/` give one answer on human CTOs, and link the 12-24 post from it (#14851, part of #14464).
3. Remove "2026" from the 5 evergreen seoTitles (#13177).

## Part 1 — Findings mapped to issues (one issue per defect, deduplicated)

### New this cycle

| # | Finding | Source | Priority | Issue |
|---|---|---|---|---|
| G14 / N30 | `/ai-cto/` FAQ says you do not need a human CTO "to keep your product running". This contradicts the 12-24 post and nears the banned "replace your CTO" claim. The FAQPage JSON-LD repeats it | Content G14, AEO N30 | **P1** | **#14851** (new) |
| N28 / N29 / G15 | The 12-24 fractional-CTO post compares costs without a single figure or source. The 12-22 Lovable/Bolt post links only vendor homepages and says "Most apps..." unsourced. The Lovable post never uses its top query "maintain my Lovable app" | AEO N28, N29, Content G15 | P2 | **#14852** (new) |
| SEO-21 / N31 | None of the 5 Segment B posts links to `/ai-cto/`. They have no `pillar:` key and there is no `mvp-to-production` cluster in `pillars.js` | SEO-21, AEO N31 | P2 | #14464 (existing; same defect, now partly fixed: the posts link each other) |
| G16 | All 5 Segment B posts share `og-what-your-mvp-is-missing.png`. `/ai-cto/` and `/ai-cmo/` use the generic `og-image.png` | Content G16, SEO-04 | P2 | #11137 (existing; worse) |
| G17 | `_data/pillars.js` series boxes still say "where an AI organization wins" and "How one person runs a whole company" | Content G17 | P2 | #14466 (existing; same "two definitions" defect) |
| SEO-22 | The 12-24 post's image alt text describes "three gold bars", but the image shows five | SEO-22 | P3 | None (P3). Fold into #11137 |

### Carried (status this cycle)

| # | Finding | Priority | Issue | Status |
|---|---|---|---|---|
| 1 | `/ai-agents-for-solo-founders/` banned "$95,000/mo" table + FAQ (visible text and JSON-LD) | **P0** | #14463 | Open, no change |
| 2 | Compare pages pitch the retired AI-organization offer, state Cursor revenue as fact, and end on a terminal install | **P0** | #14001, #7179, #12794 | Open, no change |
| 3 | No publish-date gate. The parked 11-19 post has been live 39 days past its date | **P0** (SEO) | #11132 | Open. **SEO goes to 83 when this lands** |
| 4 | Citation tracker never run (0/32 cells, 28 missed Mondays) | **P0** (AEO) | #6084 | Open |
| 5 | No mentions on third-party sites (Presence flat for 12 cycles) | **P0** (AEO) | #5610, #2601 | Open |
| 6 | Cron containment blocks the build, WebFetch and curl (11th run) | P0 (process) | #8467, #6088 | Open |
| 7 | Homepage FAQ + FAQPage removed in the 12-16 rewrite | P1 | #14468 | Open. **The R-29 text from 12-21 now breaks the 12-25 brand guide** (a banned spending-limit claim). Use the corrected R-29 in the 12-28 content audit |
| 8 | Homepage never names founder trigger problems; Segment B posts orphaned from `/` and `/ai-cto/` | P1 | #14464 | Partly fixed (posts link each other). See SEO-21 above |
| 9 | Two definitions of Soleur ("AI Organization" on `/getting-started/` line 3, `/agents/`, compare pages ×17, 12-08 post) | P1 | #14466 | Open. `/getting-started/` was edited 12-27 without fixing the title. G17 adds `pillars.js` |
| 10 | Segment B distribution | P1 | #14465 | **Partly fixed:** 12-22 and 12-24 went out via the publisher (LinkedIn Company 401: #13192, #13193). Still open: the 12-15 thread is `stale` and 12-17 has no file. Writing queue: 4 of 10 done |
| 11 | Blog hub misfiles both new posts ("Engineering Deep Dives", "Soleur vs. Competitors"); CaaS is still the first section; seoTitle targets "agentic engineering" | P1 | #9104, #9105 | **Worse** |
| 12 | Legacy solo-founder guides in the footer. `/solo-founder-ai-stack/` says "written by a founder running it", which breaks the 12-25 brand Founder rule (core team of 4) | P1 | #14001 | **Wider** |
| 13 | Year rollover: "2026" in 5 evergreen seoTitles | **P1** (was P2) | #13177 | **Escalated**: 4 days left |
| 14 | FAQPage schema with no visible FAQ (4 posts; the 11-04 post has an empty heading) | P1 | #9101 | Open |
| 15 | Founder `Person` `sameAs` conflict (`about.njk` lines 167-172 vs posts) | P1 | #9102 | Open |
| 16 | Supported-tool list: 7 on `/getting-started/`, 5 on `/vision/`, `/community/`, `/agents/` and compare pages, 4 on legal pages | P1 / P2 | #11833, #13021 | **Wider** (the 12-27 edit added a seventh tool) |
| 17 | `/ai-cto/` has no outside sources, no visible "Last updated" and an unsourced "Many founders" | P2 | #14469 | Open |
| 18 | Arc posts cite no outside source | P1 | #11135, #13178 | Open |
| 19 | Cursor prices "as of June 2026" and "70%" ×3, including JSON-LD | P2 | #9111 | **Deadline 2026-12-31** (Authority −1 if missed) |
| 20 | Sitemap `lastmod` ignores `updated:` (8 posts, was 5); 30 of 85 URLs wrong (35%); `statsLastVerified` 83 days old | P2 | #9106, #7180, #8468, #11138 | **Worse** |
| 21 | Glossary does not define "AI Engineering Department" or "AI CTO" | P2 | #14001 | Open |
| 22 | 12-07, 12-08 and 12-09 posts still say "waitlist" and "full AI team" | P2 | #14467 | Open |
| 23 | `llms.txt` has no blog section | P2 | #7181 | Open (23 links, unchanged) |
| 24 | `pillars.js` labels posts as pillars; the build-in-public series box is wrong on 12 posts | P2 | #8463, #8464 | Open |
| 25 | `/agents/` "trained"; `/ai-cmo/` $240K vs $290K; `/community/` generic title | P2 | #13022, #9499, #6083 | Open |
| 26 | Merged-PR stat in 3 versions | P2 | #13649 | Open |

## Part 2 — Prioritised plan

### P0 — before 2027-01-01

1. **One-file PR: delete the "$95,000/mo" table and FAQ from `/ai-agents-for-solo-founders/` (#14463), and re-check or drop the Cursor prices and the three "70%" lines (#9111).** This removes one P0 and meets the 12-31 Authority deadline. Check whether the positioning guard catches the $95K figure. If it does not, fix the guard in the same PR.
2. **Year rollover (#13177).** Drop "2026" from the 5 evergreen seoTitles: `ai-agents-for-solo-founders`, `solo-founder-ai-stack`, `ai-cmo`, `claude-code-plugins`, `agentic-engineering`. Do it in the same PR as item 1 if possible.
3. **`/ai-cto/` single answer (#14851).** Rewrite the human-CTO FAQ answer and its JSON-LD to match the 12-24 post, and link the post from it.
4. **Date gate (#11132).** It is the only thing between SEO and 83. Hold `parked` posts too.
5. **Run the citation tracker once (#6084).** It is the only lever on Presence (25% of AEO). Running it once should take AEO to about 81-83.
6. **Widen the cron allowlist (#8467, #6088).** Allow read-only WebFetch to soleur.ai, an Eleventy build into a run-root tmp, and `gh issue comment` so audits can add evidence to existing issues instead of re-filing them. Eleven runs have produced no live evidence.

### P1 — Segment B content calendar (January)

| Slot | Piece | Target query | Issue |
|---|---|---|---|
| Now | **Create the 12-17 checklist distribution file and re-schedule the 12-15 freelancer thread** (LinkedIn Personal, X, Bluesky, Discord; no HN). Post the 12-22 and 12-24 LinkedIn Company copies by hand once the token is renewed | n/a (distribution) | #14465, #14547, #14649, #13193 |
| Done 12-22 | ~~"You Built Your SaaS MVP With Lovable or Bolt. Now What?"~~ Needs a facts and keyword pass | maintain my Lovable app | #14852 |
| Done 12-24 | ~~"Fractional CTO vs. Dev Agency vs. AI CTO"~~ Needs sourced cost ranges | fractional CTO alternative | #14852 |
| Mid January | **"Looking for a Technical Cofounder After Building Your MVP?"** Pillar 2, commercial. Link it from `/ai-cto/` | technical cofounder for my SaaS | #14465 |
| Mid January | **"How to Keep Your SaaS Running Without a CTO"** Pillar 2. Write it only after #14851 lands, so the site gives one answer | keep SaaS running without a CTO | #14465 |
| Late January | A plain-language take on Addy Osmani's "70% problem", with the source cited. This would be the first **shareable** (not only searchable) Segment B piece | AI app builder last 30% | #14465 |

Cadence: 2 posts a month. Every new post needs:

- `date:` set to its merge date
- 2+ outside sources
- a visible FAQ
- a link to `/ai-cto/` and to the 12-17 checklist (the hub)
- a distribution file in the same PR

### P1 — repair PRs

| PR | Scope | Issues | Expected lift |
|---|---|---|---|
| **A. Homepage completion** | Restore a 5-question FAQ with FAQPage schema, **using the corrected R-29 wording**. Add 4 trigger cards linking the Segment B posts (3 of 4 now have a post). Widen `SoftwareApplication` to cover the hosted beta | #14468, #14464 | AEO Structure +1, SEO +1 |
| **B. Connect the cluster** | Add a `mvp-to-production` series to `pillars.js` with the 12-17 checklist as hub. Add `pillar:` keys to the 5 posts. Link every post to `/ai-cto/` and `/ai-cto/` back to the 12-24 post | #14464 (SEO-21, N31) | AEO Structure, SEO internal linking |
| **C. One definition of Soleur** | `/getting-started/` title, `/agents/` title and H1, 12-08 facts line, `pillars.js` series descriptions (G17), glossary entries for "AI Engineering Department" and "AI CTO" | #14466, #14001 | AEO Entity +1 |
| **D. Secondary-page Segment B pass** | Compare pages (G1), footer guides badged or moved, with `/solo-founder-ai-stack/` founder line fixed (G3), `/ai-cmo/`, `/community/` | #14001, #9499, #6083 | Removes the second P0 |
| **E. Blog hub** | Add "Taking Your SaaS From MVP to Production" as the first category and file the 12-22 and 12-24 posts there. Move CaaS last and label it as vision. Retarget the seoTitle | #9104, #9105 | Structure +1 |
| **F. Citations** | `/ai-cto/` sources, visible date and "Many founders" scope. Sources and cost ranges on the 12-15, 12-17, 12-22 and 12-24 posts. Arc posts | #14469, #14852, #11135, #13178 | AEO Citations +1 |
| **G. Schema and social parity** | Visible FAQ on the 4 schema-only posts. Consistent founder `sameAs`. Unique OG cards for the 5 Segment B posts and `/ai-cto/`, plus the alt text fix (SEO-22). Sitemap `lastmod` from `updated:` | #9101, #9102, #11137, #9106 | SEO +2 to +3 |

**Expected if the P0 items and PRs A–G land:** AEO about 78-79 (B+), or 81-83 with one tracker run. SEO about 93 (A), per the SEO audit's projection (SEO-01, -02, -03, -04, -07, -08).

### P2 — time-boxed

- **By 2026-12-31:** Cursor prices and "70%" (#9111).
- **First week of January:** Amodei "as soon as 2026" and CaaS "2026 is the year" become stale (#9589). Core-page `statsLastVerified` re-check, now 83 days old (#11138, #8468).
- **January:** facts-only refresh of the December posts (#14467). One supported-tool list rendered from `_data/` (#11833). `llms.txt` blog section (#7181). One dated merged-PR count (#13649).

### P3 — hold

New pillars, compare pages and use-case pages stay on hold until #14001 and #8463/#8464 are resolved. The only exception is the Segment B queue above. SEO-12 to SEO-18 and SEO-22 are carried without change.

**Content-writer checklist (carried, with additions):**

- Use at least 2 outside sources, not just vendor homepages.
- Name the products you describe.
- Take cross-page facts from `_data/`.
- Set `date:` to the merge date.
- Put no year in evergreen titles, H2s or body text.
- Put no terminal commands on commercial-intent pages.
- Define Soleur only as "your AI Engineering Department" outside vision pages.
- Every new post gets a distribution file in the same PR.
- No public price, no role-cost totals, no spending-limit guarantees.
- **New:** never say or imply that Soleur replaces a human CTO. Say when a human is the better choice.
- **New:** never imply Soleur is a one-person company (12-25 brand guide: core team of 4).
- **New:** every Segment B post links to `/ai-cto/` and to the 12-17 checklist hub.

## Part 3 — Keyword note

WebSearch is still blocked in cron, so volumes have not been checked. Keyword priority follows `content-strategy.md` § Search language (Segment B).

- "maintain my Lovable app" / "take a Bolt MVP to production": **covered by the 12-22 post, but the exact phrase "maintain" is missing** (#14852)
- "fractional CTO alternative": covered by the 12-24 post. `/ai-cto/` should link to it (#14851)
- "technical cofounder for my SaaS": commercial and still unclaimed. Next post
- "keep SaaS running without a CTO": unclaimed. Write it after #14851
- "agentic engineering": **do not target** on founder pages. The `/blog/` title still targets it (#9105)

Rule until research is re-run: **the title names the founder's problem, the mechanism appears only in the body, and a year appears only where the query includes one.**
