---
title: Content Plan — soleur.ai — 2026-11-30
date: 2026-11-30
type: content-plan
site: https://soleur.ai
---

# Content Plan — soleur.ai — 2026-11-30

Built from the three audits written in this cycle:

- [2026-11-30-content-audit.md](./2026-11-30-content-audit.md): 49 active (2 P0, 12 P1, 20 P2, 15 P3). 0 of 46 prior findings fixed. 3 new (D1, D2, D3, all P2). Worse: B1 (hero test review 27 days overdue), F14 (28 days without a new post).
- [2026-11-30-aeo-audit.md](./2026-11-30-aeo-audit.md): **75/100 (B+)**, unchanged (8-component: 79, unchanged). 0 of 22 tracked findings fixed. 2 new (N16 P2, N17 P3).
- [2026-11-30-seo-audit.md](./2026-11-30-seo-audit.md): **78/100 (B)**, unchanged for the sixth run in a row. 0 of 17 tracked findings fixed. 1 new (SEO-18, P3).

## Scores and trend

| Audit | 11-02 | 11-09 | 11-16 | 11-23 | **11-30** | Change |
|---|---|---|---|---|---|---|
| AEO (SAP) | 74 (C) | 75 (B+) | 75 (B+) | 75 (B+) | **75 (B+)** | 0 |
| AEO (8-component) | 78 | 79 | 79 | 79 | **79** | 0 |
| Technical SEO | 78 (B) | 78 (B) | 78 (B) | 78 (B) | **78 (B)** | 0 |
| Content findings (P0/P1) | 40 (2/9) | 48 (2/11) | 45 (2/11) | 46 (2/12) | **49 (2/12)** | +3 |

**How to read this:**

- **Source-only for the eighth run.** Cron containment refused WebFetch, `git log`, the Eleventy build and `gh issue comment` (#8467, #6088). No finding is confirmed against production.
- **Nothing shipped in seven days, for the eighth week in a row.** Every change this cycle is the calendar: the 12-03 post is now 3 days early instead of 10, and the year rolls over in 32 days.
- **The predicted AEO slip to 74 (C) did not happen.** The rubric takes points for defects, not elapsed time. Authority drops 1 point (to 74, C) at the first of three triggers: another future-dated post going live with no gate; core pages passing 60 days without review (**2026-12-21**); the Cursor price line turning 6 months old (by 2026-12-31).

## Headline

**Two deadlines now drive the plan: the post queue runs dry on 12-03, and every "2026" title on the best founder pages goes stale on 2027-01-01.** The December publishing slots should go to the founder hub post (R-17, #13020) and a 2027 tools guide (R-21, #13179). The January year-rollover PR (R-20, #13177) is the first time-boxed fix since the date gate.

## Part 1 — Findings mapped to issues (one issue per defect, per #8469)

### New this cycle

| # | Finding | Source | Priority | Issue |
|---|---|---|---|---|
| D1 | "2026" in seoTitle (6 pages), meta (2), H2s/hero (4) and CaaS body on 7 evergreen founder pages; stale on 2027-01-01 | Content D1 | P2 | **#13177** (new) |
| D2 | 5 published posts locked to "2026" titles/slugs; the founder tools guide needs a 2027 edition (R-21) | Content D2 | P2 | **#13179** (new) |
| N16 | 12-03 post never names the tool it is about (8 anonymous references); verified comparison source not cited | AEO N16 | P2 | **#13178** (new; closes the 12-03 part of #11135) |
| D3 | Amodei "as soon as 2026" prediction still framed as pending (2 posts, visible FAQ + JSON-LD); `pillars.js` series line says "in 2026" | Content D3 | P2 | #9589 (folded: same posts, same claim; evidence in #13180 audit issue because `gh issue comment` is blocked) |
| SEO-18 | 05-15 post has a visible `## FAQ` but no FAQPage schema (reverse of #9101) | SEO-18 | P3 | Fold into #9101 schema-parity PR |
| N17 | `/goal-primitive/` relative link to `../AGENTS.md` (not built); undated Claude Code version pins | AEO N17 | P3 | None (P3); fix alongside #7180 freshness pass |

### Carried (status this cycle)

| # | Finding | Priority | Issue | Status |
|---|---|---|---|---|
| 1 | No date gate; 12-03 post live 3 days early and tops `/blog/` | **P0** | #11132 | Open; exposure ends 12-03 by the calendar, the gate is still missing |
| 2 | Developer register on `/` and `/pricing/` (now incl. hero paragraph's 5-tool list, "each harness", R-1g); hero test review **27 days** overdue | **P0** | #11133, #9588 | **Worse** |
| 3 | Citation tracker never run (24 Mondays missed) | **P0** | #6084 | Open |
| 4 | No third-party Presence surface (flat 9 cycles) | **P0** | #5610, #2601 | Open |
| 5 | `/vision/` unshipped features in present tense | **P0** | #6376 | Open |
| 6 | Cron containment blocks build, WebFetch, `git log`, issue comments | **P0** (process) | #8467, #6088 | Open |
| 7 | Publishing stalled: 28 days, queue empties 12-03, 0 of 4 gap pieces | P1 | #8466 | **Worse** |
| 8 | Series hub post (R-17) + series box (R-18) | P1 | #13020, #11136 | Open |
| 9 | Arc spokes cite no outside source (10 spokes) | P1 | #11135 | Open (12-03 part now also #13178) |
| 10 | FAQPage schema with no visible FAQ (5 posts) | P1 | #9101 | Open (+ SEO-18 reverse case) |
| 11 | Founder `Person` `sameAs` conflict | P1 | #9102 | Open |
| 12 | Supported-tool list: 6 / 5 / 4 / Claude-only (now also `/about/` "Claude Code today") | P1 | #11833, #13021 | Open (scope widened) |
| 13 | Compare pages + 2 pillars end on Claude-only install command | P1 | #12794 | Open |
| 14 | Getting-started "Two Commands", install-first landing | P1 | #9107, #2669 | Open |
| 15 | Blog index title/meta; founder posts under Engineering | P1 | #9104, #9105 | Open |
| 16 | Competitor revenue stated as fact | P1 | #7179 | Open |
| 17 | "9 hats" vs 8 departments; CaaS-led meta; `/skills/` title | P1 | #8462, #9112, #5601 | Open |
| 18 | CaaS pillar superlatives; September posts unsourced | P1 | #6085, #9108 | Open |
| 19 | `/agents/` "is trained", "within Claude Code" | P2 | #13022 | Open |
| 20 | `/ai-cmo/` 4+ CMO cost figures | P2 | #9499 | Open |
| 21 | Devin compare row; Antigravity post; MVP post | P2 | #12795, #12459, #12460 | Open |
| 22 | "Nearly 700" vs "102"; vendor-lock-in overclaims | P2 | #11835, #11836 | Open |
| 23 | Reused OG cards; generic `og:image:alt`; homepage `og:title` | P2 | #11137, #2557, #2674 | Open |
| 24 | Sitemap `lastmod`; undated pages; freshness bumps without review (N1 now 6 pages); `statsLastVerified` 55 days old | P2 | #9106, #7180, #8468, #11138 | Open |
| 25 | `llms.txt` covers 9 of 77 URLs | P2 | #7181 | Open |
| 26 | Head-term cannibalisation; `pillars.js` routing | P2 | #8463, #8464 | Open |
| 27 | Accuracy copy: "70%", Cursor prices (5–6 months old), CaaS origin, model claims | P2 | #9111, #9501, #6378, #9500 | Open |
| 28 | `/community/` generic title + H1 | P2 | #6083 / #5618 / #6377 | Open (3 duplicates — consolidate per #8147) |

## Part 2 — Prioritised plan

### P0 — this week

1. **Date gate (#11132).** After 12-03 no future-dated post remains, so the gate must land before the *next* future-dated merge — including the R-17 hub post if it is merged ahead of its date. `blog.11tydata.js` excluding `date > now` from `collections.blog`, feed and sitemap; daily `schedule:` on `deploy-docs.yml`; future-date check in `validate-seo.sh`. **SEO back to ~83.** Also removes AEO decay trigger 1.
2. **Record the hero CTA decision on #9588 (27 days overdue), then ship R-1a–R-1g (#11133, #8462, #9112) in one PR.**
3. **Run the citation tracker once (#6084).** Only lever on Presence; 24 Mondays missed.
4. **`/vision/` roadmap cards in future tense (#6376).**
5. **Cron containment allowlist (#8467, #6088):** Eleventy build into a run-root tmp, `validate-seo.sh`, read-only WebFetch to soleur.ai, `git log`, `gh issue comment`.

### P1 — content calendar (December–January)

| Slot | Piece | Target query | Issue |
|---|---|---|---|
| Week of 12-07 | **"Can You Trust What Your AI Team Says It Finished?"** — series hub (R-17): visible FAQ, 2+ outside sources, links to all 10 series posts, waitlist CTA; series box `trusting-ai-work` (R-18) in the same PR | can I trust AI output / how to check AI work | #13020, #11136 |
| Week of 12-21 | **"The Best AI Tools for Solo Founders (2027 Edition)"** (R-21): new post, merge-date `date:`, 2+ outside sources; 2026 guide gets a fact-update note linking forward; `pillars.js` points at it | best AI tools for solo founders 2027 | #13179, #8466 |
| Early January | "Contracts as a solo founder" (gap piece 1 of 4) | contracts without a lawyer | #8466 |
| Late January | "AI marketing for a solo founder" (gap piece 2 of 4) | AI marketing solo founder | #8466 |

Cadence: 2 posts a month, each with `date:` equal to its merge date.

### P1 — repair PRs

| PR | Scope | Issues | Expected lift |
|---|---|---|---|
| **A. Single source of facts** | `_data/harnesses.js` rendered everywhere incl. FAQ/JSON-LD and `/about/`; legal wording via CLO; `/agents/` "trained"; scope "nearly 700" | #11833, #13021, #13022, #11835, #9500 | AEO Entity +1 |
| **B. Commercial-page CTAs** | R-11 waitlist + getting-started link on 4 pages; Devin row; attribute or drop Cursor revenue | #12794, #12795, #7179 | Conversion; Structure +1 |
| **C. Schema parity (both directions)** | Visible FAQ on 5 schema-only posts; FAQPage on the 05-15 post (SEO-18); one founder `sameAs`; unique OG cards | #9101, #9102, #11137 | SEO +2 |
| **D. First-contact pages** | Getting-started R-3; blog hub R-4 + founder category; `/skills/` R-5 | #9107, #2669, #9104, #9105, #5601 | Structure +1 |
| **E. One citation PR** | 12-03 post names both tools + links vendor docs (R21, smallest piece); 1–2 primary sources per arc spoke; MVP post Gitleaks; September posts | #13178, #11135, #12460, #9108 | AEO Citations +1 to +2 |

**Expected if P0 + A–E land:** AEO ~79–80 (B+, clear of the line), 81–83 with a tracker run. SEO ~87–88.

### P2 — time-boxed (dates are hard)

- **By 2026-12-21 — core-page review pass (#7180, #8468, #11138).** Fact-review and re-stamp the core pages before they pass 60 days, or AEO drops to 74 (C). Re-verify `statsLastVerified` (55 days old).
- **By 2026-12-31 — Cursor prices and "70%" (#9111).** Re-check or remove before the price line turns 6 months old.
- **First week of January — year rollover (R-20, #13177).** Drop "2026" from H2s/hero/body on 7 founder pages; roll seoTitle years only where the query is year-modified; fact-review each page in the same PR.
- **January — Amodei framing (R-22, #9589 / D3).** Fact-check the prediction status, then a fact update on both posts; change the `pillars.js` series line now.
- **Numbers:** `/ai-cmo/` one sourced figure (#9499); CaaS origin line (#9501).
- **Social/AI metadata:** #2674, #2557, #7181.

### P3 — hold

New pillars, compare and use-case pages stay on hold until #8463 / #8464 resolve. `/goal-primitive/` link and version pins (N17) ride along with the #7180 freshness pass. Beta-checkpoint post with tester quotes (#2603) when consent is in hand.

**Content-writer checklist (carried, still not added):** "2+ outside sources"; "name the products you describe (brand guide bans API/internal names, not product names)"; "cross-page facts come from `_data/`"; "`date:` is the merge date"; "no year in evergreen H2s or body"; "no terminal commands on commercial-intent pages".

## Part 3 — Keyword note

Keyword research is still the 2026-05-25 set (189 days old); WebSearch is blocked in cron. Two queries lead this cycle: "can I trust AI output" (unclaimed, #13020) and the year-modified "best AI tools for solo founders 2027" (rolls over 01-01, #13179). Rule until re-research: **the title names the founder's problem; the mechanism appears only in the body; the year appears only where the query carries one.**
