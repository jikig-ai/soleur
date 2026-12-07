---
title: Content Plan — soleur.ai — 2026-12-07
date: 2026-12-07
type: content-plan
site: https://soleur.ai
---

# Content Plan — soleur.ai — 2026-12-07

Built from the three audits written in this cycle:

- [2026-12-07-content-audit.md](./2026-12-07-content-audit.md): 50 active (1 P0, 12 P1, 22 P2, 15 P3). 1 resolved (A3: the 12-03 post is live, so the link to it works). 0 fixed by a copy edit. 2 new (E1, E2, both P2). N6 (date gate) moved from P0 to P2 because no post is dated in the future right now. The gate is still missing. 6 got worse with time.
- [2026-12-07-aeo-audit.md](./2026-12-07-aeo-audit.md): **75/100 (B+)**, unchanged (8-part diagnostic: 79, unchanged). 0 of 23 tracked findings fixed, 3 partly fixed. 3 new (N18 P2, N19 P2, N20 P3).
- [2026-12-07-seo-audit.md](./2026-12-07-seo-audit.md): **78/100 (B)**, the same score for the seventh run in a row. No new finding IDs. `llms.txt` coverage partly improved, from 9 to 19 links (SEO-09).

## Scores and trend

| Audit | 11-09 | 11-16 | 11-23 | 11-30 | **12-07** | Change |
|---|---|---|---|---|---|---|
| AEO (SAP) | 75 (B+) | 75 (B+) | 75 (B+) | 75 (B+) | **75 (B+)** | 0 |
| AEO (8-component) | 79 | 79 | 79 | 79 | **79** | 0 |
| Technical SEO | 78 (B) | 78 (B) | 78 (B) | 78 (B) | **78 (B)** | 0 |
| Content findings (P0/P1) | 48 (2/11) | 45 (2/11) | 46 (2/12) | 49 (2/12) | **50 (1/12)** | +1 |

**How to read this:**

- **Source-only for the ninth run.** Cron containment refused WebFetch, WebSearch, curl, the Eleventy build and `gh issue comment` (#8467, #6088). No finding is confirmed against production.
- **The content P0 count fell from 2 to 1 because the calendar passed, not because of a fix.** The 12-03 post reached its date. The date gate (#11132) is still missing, and the parked 11-19 post is still built and crawlable (SEO-01). The first future-dated merge makes this P0 again.
- **Two hard dates are now 14 and 24 days away.** AEO drops to 74 (C) if the core pages pass 60 days without review on **2026-12-21**. Every "2026" title and body line goes stale on **2027-01-01**.

## Headline

**Nothing has shipped on the marketing site in five weeks. The only scheduled marketing items are a social thread that lands on the wrong page and a developer post-mortem.** This week the cheapest fix with the biggest effect is a links-only edit to the 12-09 thread (#13648). The highest-value change is still the homepage wording PR (#11133). That needs the hero-test decision recorded first (#9588), which is now 34 days overdue. The publishing gap closes only when the founder hub post (#13020) and the 2027 tools guide (#13179) get dates on the calendar.

## Part 1 — Findings mapped to issues (one issue per defect, per #8469)

### New this cycle

| # | Finding | Source | Priority | Issue |
|---|---|---|---|---|
| E1 | 12-09 trust-in-AI-work thread sends all 4 channel links to `/`, which still uses developer wording. Needs a links-only edit before 12-09 (R-23) | Content E1 | P2 | **#13648** (new) |
| N18 | The merged-PR proof stat appears in 3 undated, hard-coded versions ("420+" on `/pricing/` and `/agentic-engineering/`, "hundreds" on `/company-as-a-service/`) | AEO N18 | P2 | **#13649** (new) |
| N19 | `/ai-cto/` cost table labels the Soleur $216K benchmark as a fractional-CTO market rate; the Soleur row and FAQ give no price | AEO N19 | P2 | **#13650** (new) |
| E2 | The only blog item in the December plan is a developer-focused zone-move post-mortem with an HN submission. Rewrite it for founders (R-24) | Content E2 | P2 | #12989 (folded; evidence in the audit issue because `gh issue comment` is blocked) |
| R-1h | 3 homepage FAQ answers (visible and JSON-LD) use developer wording | Content N5 | P0 | #11133 (scope widened) |
| N20 | `/agentic-engineering/` says "the shift is measurable" with no outside measure, and credits Soleur with putting the term "on the map" | AEO N20 | P3 | None (P3); fold into the #6085 superlatives pass |

### Carried (status this cycle)

| # | Finding | Priority | Issue | Status |
|---|---|---|---|---|
| 1 | Developer wording on `/` and `/pricing/` (now R-1a–R-1h, including FAQ and JSON-LD). Hero-test review **34 days** overdue | **P0** | #11133, #9588 | **Worse** |
| 2 | Citation tracker never run (25 Mondays missed) | **P0** | #6084 | Open |
| 3 | No mentions on third-party sites (flat for 10 cycles) | **P0** | #5610, #2601 | Open |
| 4 | `/vision/` describes unshipped features in present tense | **P0** | #6376 | Open |
| 5 | Cron containment blocks the build, WebFetch, WebSearch, curl and issue comments | **P0** (process) | #8467, #6088 | Open (ninth run) |
| 6 | No date gate. 0 future-dated posts today; the parked 11-19 post is live 18 days past its date | P1 (SEO P0) | #11132 | Open; exposure is 0 only because the calendar passed |
| 7 | Publishing stalled: 35 days without a new post file; nothing scheduled after 12-03 | P1 | #8466 | **Worse** |
| 8 | Series hub post (R-17) and series box (R-18) | P1 | #13020, #11136 | Open; not on the calendar |
| 9 | 11 of 14 posts since 10-23 cite no outside source | P1 | #11135, #13178 | Open |
| 10 | FAQPage schema with no visible FAQ (5 posts; empty heading on the 11-04 post) | P1 | #9101 | Open |
| 11 | Founder `Person` `sameAs` conflict | P1 | #9102 | Open |
| 12 | Supported-tool list: 5 tools in 9 templates, 6 on `/getting-started/`, 4 on legal pages | P1 | #11833, #13021 | Partly fixed (AEO N10) |
| 13 | Compare pages and 2 pillars end on a Claude-only install command | P1 | #12794 | Open |
| 14 | Getting-started "Two Commands"; install-first landing | P1 | #9107, #2669 | Open |
| 15 | Blog index title and meta; founder posts filed under Engineering | P1 | #9104, #9105 | Open |
| 16 | Competitor revenue stated as fact | P1 | #7179 | Open |
| 17 | "9 hats" vs 8 departments; CaaS-led meta; `/skills/` title | P1 | #8462, #9112, #5601 | Open |
| 18 | CaaS pillar superlatives; "The numbers tell the story" has no numbers | P1 | #6085, #9108 | Open (N18 supplies the number) |
| 19 | Year rollover: "2026" on 7 evergreen pages, 25 days left; CaaS "2026 is the year the category emerges" | P2 | #13177, #13179 | **Worse** |
| 20 | Amodei "as soon as 2026" still framed as pending (04-21 post, 05-12 post, CaaS page, `pillars.js`) | P2 | #9589 | More evidence |
| 21 | "70%" uncited (3x on `/ai-agents-for-solo-founders/` incl. JSON-LD); Cursor prices about 6 months old | P2 | #9111 | **Deadline 2026-12-31** |
| 22 | `/agents/` says agents are "trained" and run "within Claude Code"; `/ai-cmo/` gives 4 CMO cost figures | P2 | #13022, #9499 | Open |
| 23 | Devin compare row; Antigravity post; MVP post | P2 | #12795, #12459, #12460 | Open |
| 24 | "Nearly 700" vs "102"; vendor lock-in overclaims | P2 | #11835, #11836 | Open |
| 25 | Reused OG cards; generic `og:image:alt` (43 of 45 posts); homepage `og:title` | P2 | #11137, #2557, #2674 | Open |
| 26 | Sitemap `lastmod` unreliable on 26 of 77 URLs; freshness bumps without review; `statsLastVerified` 62 days old | P2 | #9106, #7180, #8468, #11138 | **Deadline 2026-12-21** |
| 27 | `llms.txt` covers 19 of 77 URLs (was 9); no blog posts | P2 | #7181 | Partly fixed |
| 28 | Head-term cannibalisation; `pillars.js` mislabels 3 posts as pillars | P2 | #8463, #8464 | Open |
| 29 | `/community/` generic title and H1 | P2 | #6083 / #5618 / #6377 | Open (3 duplicates; consolidate per #8147) |
| 30 | 12-03 post never names its tool | P2 | #13178 | Open |

## Part 2 — Prioritised plan

### P0 — this week

1. **Before 12-09: links-only edit to the 12-09 thread (#13648, R-23).** Point the 4 UTM links at `/blog/alarm-passed-every-rehearsal-never-rings/`. No copy change, no re-approval. This is the smallest action in the plan and expires in two days.
2. **Record the hero-test decision on #9588 (34 days overdue), then ship R-1a–R-1h in one PR (#11133, #8462, #9112).** R-1h is new: rewrite the 3 homepage FAQ answers and their JSON-LD as well, or the developer wording stays in AI answers after the hero is fixed.
3. **Date gate (#11132) before the next dated merge.** `blog.11tydata.js` drops `date > now` and `parked` posts from `collections.blog`, the feed and the sitemap. Add a daily `schedule:` to `deploy-docs.yml` and a future-date check to `validate-seo.sh`. This must land before R-17 or R-21 merge with a future date. **SEO back to about 83.**
4. **Run the citation tracker once (#6084).** It is the only lever on Presence (25% of the AEO score). 25 Mondays missed.
5. **Put `/vision/` roadmap cards in future tense (#6376).**
6. **Cron containment allowlist (#8467, #6088):** read-only WebFetch to soleur.ai, Eleventy build into a run-root tmp, `validate-seo.sh`, `git log` and `gh issue comment`. Without these, the audit cannot confirm anything against production.

### P1 — content calendar (December–January)

| Slot | Piece | Target query | Issue |
|---|---|---|---|
| Week of 12-14 | **"Can You Trust What Your AI Team Says It Finished?"** (series hub, R-17). Visible FAQ, 2+ outside sources, links to all 10 series posts, waitlist CTA. Add the `trusting-ai-work` series box (R-18) in the same PR. `date:` is the merge date | can I trust AI output / how to check AI work | #13020, #11136 |
| ~12-16 | **Zone-move post-mortem rewritten for founders (R-24):** "When You Move Your Website, the Address Book Doesn't Come With It". Technical write-up goes on GitHub and to HN | moving website hosting checklist | #12989 |
| Week of 12-28 | **"The Best AI Tools for Solo Founders (2027 Edition)"** (R-21). Merge-date `date:`, 2+ outside sources. The 2026 guide gets a fact-update note linking forward. `pillars.js` points at the new edition | best AI tools for solo founders 2027 | #13179, #8466 |
| Mid January | "Contracts as a solo founder" (gap piece 1 of 4) | contracts without a lawyer | #8466 |
| Late January | "AI marketing for a solo founder" (gap piece 2 of 4) | AI marketing solo founder | #8466 |

Cadence: 2 posts a month, each with `date:` equal to its merge date.

### P1 — repair PRs

| PR | Scope | Issues | Expected lift |
|---|---|---|---|
| **A. Single source of facts** | `_data/harnesses.js` rendered everywhere, including FAQ, JSON-LD and `/about/`. **New:** a build-computed, dated merged-PR count from `_data/githubStats.js` on 3 pages (#13649). Legal wording via the CLO. `/agents/` "trained". Scope the "nearly 700" claim | #11833, #13021, #13022, #13649, #11835, #9500 | AEO Entity +1, Statistics +1 |
| **B. Commercial-page CTAs** | R-11 waitlist button and getting-started link on 4 pages. Devin row. Attribute or drop the Cursor revenue figure | #12794, #12795, #7179 | Conversion; Structure +1 |
| **C. Schema parity (both directions)** | Visible FAQ on 5 schema-only posts, starting with the recurring-job post (empty heading). FAQPage on the 05-15 post. One founder `sameAs`. Unique OG cards | #9101, #9102, #11137 | SEO +2 |
| **D. First-contact pages** | Getting-started R-3; blog hub R-4 and founder category; `/skills/` R-5 | #9107, #2669, #9104, #9105, #5601 | Structure +1 |
| **E. One citation PR** | 12-03 post names both tools and links vendor docs; 1–2 primary sources per arc spoke; MVP post names Gitleaks; September posts | #13178, #11135, #12460, #9108 | AEO Citations +1 to +2 |

**Expected if P0 and A–E land:** AEO about 79–80 (B+, clear of the line), 81–83 with a tracker run. SEO about 87–88.

### P2 — time-boxed (dates are hard)

- **By 2026-12-21: core-page review pass (#7180, #8468, #11138), including both role pages (#13650, #9499).** Fact-review and re-stamp the 7 core pages before they pass 60 days, or AEO drops to 74 (C). Fix the `/ai-cto/` benchmark label and Soleur price (#13650) and the `/ai-cmo/` figures (#9499) in the same pass. Re-verify `statsLastVerified` (62 days old).
- **By 2026-12-31: Cursor prices and "70%" (#9111).** Re-check or remove the Cursor prices before they turn 6 months old. Cite or remove all three "70%" uses on `/ai-agents-for-solo-founders/`, including the JSON-LD.
- **First week of January: year rollover (R-20, #13177).** Drop "2026" from H2s, hero lines and body on 7 founder pages, including the CaaS "2026 is the year the category emerges". Roll seoTitle years only where the query includes a year. Fact-review each page in the same PR.
- **January: Amodei framing (R-22, #9589).** Fact-check the prediction's status, then add a fact update to the 04-21 and 05-12 posts and the CaaS page. Change the `pillars.js` series line now.
- **Social and AI metadata:** #2674, #2557, #7181 (add blog posts to `llms.txt`).

### P3 — hold

New pillars, compare pages and use-case pages stay on hold until #8463 and #8464 are resolved. AEO N20 (`/agentic-engineering/` self-credit) goes into the #6085 superlatives pass. N17 (`/goal-primitive/` link) goes into the #7180 freshness pass. The beta-checkpoint post with tester quotes (#2603) waits until tester consent is in hand.

**Content-writer checklist (carried, still not added):** "2+ outside sources"; "name the products you describe"; "cross-page facts come from `_data/`"; "`date:` is the merge date"; "no year in evergreen H2s or body"; "no terminal commands on commercial-intent pages"; **new:** "social threads link to the article that matches their promise, not `/`".

## Part 3 — Keyword note

Keyword research still uses the 2026-05-25 set (196 days old), because WebSearch is blocked in cron. Three queries lead this cycle:

- "can I trust AI output" (unclaimed, #13020)
- "best AI tools for solo founders 2027" (includes a year; rolls over on 01-01, #13179)
- "moving website hosting checklist" (founder angle for the post-mortem, #12989; volume not checked)

Rule until re-research: **the title names the founder's problem, the mechanism appears only in the body, and a year appears only where the query includes one.**
