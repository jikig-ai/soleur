---
title: "Your Company's Notes Disappear the Moment You Ask in Different Words"
type: pillar
publish_date: 2026-12-10
channels: discord, x, bluesky, linkedin-personal
status: parked
parked_reason: "Segment B Wave 1 realignment (#13980): paused legacy CaaS/solo-founder social distribution until Wave 2b ships; publish_date already passed (was stale on main)."
issue_reference: "#4199"
---

## Discord

**Your company's saved notes disappear the moment you describe a problem in different words.**

We tested our own library of 3,398 saved lessons across 4,500 benchmark questions before building anything heavy:

→ Plain exact-word search found the right lesson in the top five only 33.5% of the time on heavily reworded questions (our older two-step keyword lookup dropped to 20.4% as the library tripled)
→ Cheaper fix 1 (asking an AI to rewrite the question three ways when keyword search came up short): regressed to 27.1% across 1,163 lessons ($3.20 in one-time benchmark generation to disprove it)
→ Cheaper fix 2 (mapping headings and links): failed because roughly 92% of our lessons use generic headings ("Problem" and "Solution")
→ What worked: pairing exact word matching with a ~24 MB open-source language model running locally on your own machine — 86.7% top-5 recall on heavily reworded questions (90.4% top-10), 7/7 hardest cases at #1, 33 ms typical warm search, ~91 MB on disk, $0/month, and zero runtime cloud egress

Live today both as an opt-in feature for local workflows (one-time setup downloads the model and supporting software) and across hosted Soleur workspaces now that all three data-erasure, workspace storage protection, and data-export checks have closed.

Full post: https://soleur.ai/blog/company-notes-disappear-when-you-rephrase/?utm_source=discord&utm_medium=community&utm_campaign=company-notes-disappear-when-you-rephrase

---

## X/Twitter Thread

**Tweet 1 (Hook) -- 263 chars:**
Your company's saved notes disappear the moment you describe a problem in different words.

On 3,398 saved lessons, plain word search missed two-thirds of heavily reworded questions (33.5% top-5). Before building anything heavy, we tested two cheaper fixes first.

**Tweet 2 -- 250 chars:**
2/ Cheaper fix 1: when keyword search came up short, have an AI rewrite the question three ways and merge the results.

Tested across 1,163 lessons (~$3.20 in one-time benchmark generation): it dropped to 27.1% — worse than plain word search (29.7%).

**Tweet 3 -- 222 chars:**
3/ Cheaper fix 2: map notes by headings and links. Roughly 92% of our lessons are plain prose under generic headings ("Problem" and "Solution"), so headings carried almost no signal.

Both shortcuts failed on real numbers.

**Tweet 4 -- 271 chars:**
4/ What worked: exact word matching paired with a ~24 MB open-source language model running locally.

Across 4,500 questions searching 3,398 lessons: 86.7% top-5 on heavy rewording (90.4% top-10), 7/7 hardest cases #1, 33 ms warm, ~91 MB index, $0/mo, zero runtime calls.

**Tweet 5 -- 169 chars:**
5/ Live opt-in locally and now active across hosted Soleur workspaces after erasure, storage protection, and export checks closed.

https://soleur.ai/blog/company-notes-disappear-when-you-rephrase/?utm_source=x&utm_medium=social&utm_campaign=company-notes-disappear-when-you-rephrase

#solofounder

---

## IndieHackers

**Title:** We disproved two cheaper search fixes before building private local semantic memory ($0/month)

**Body:**

Your company's saved notes disappear the moment you describe a problem in different words.

When Soleur's own institutional memory grew to 3,398 active lessons (inside a broader library of more than 14,000 plain text notes), we ran a benchmark to see how often search actually surfaced the right past lesson when someone phrased a problem differently.

The baseline was humbling:

- Plain exact-word matching hit top-5 only **33.5%** of the time on heavily reworded questions.
- Our earlier two-step keyword lookup fell from **29.5%** (at 1,117 lessons) to **20.4%** as the library tripled.

Before building heavier search infrastructure, we set a 40% top-5 bar and tested two cheaper ideas:

1. **3-way AI query rewrites when keyword search came up short** (1,163 lessons, ~$3.20 in one-time AI requests to generate benchmark questions): scored **27.1%**, behind plain word matching at **29.7%**.
2. **Heading and link mapping**: roughly **92%** of our lessons use generic headings ("Problem", "Solution"), leaving almost no structural signal.

Only after disproving both did we build local hybrid search: exact word matching combined with a ~24 MB open-source language model running directly on the machine, stored in a single disposable index file (~91 MB on disk) beside our plain text notes.

Results across 4,500 questions (1,500 sampled lessons asked three ways) searching all 3,398 active lessons:

- **Heavily reworded:** 86.7% top-5 (90.4% top-10)
- **Lightly reworded:** 88.5% top-5 (vs 47.8% older two-step, 75.6% plain word)
- **Exact-word:** 95.1% top-5 (vs 67.5% older two-step, 94.8% plain word)
- **Hardest reference cases:** 7/7 in first place
- **Warm latency:** 33 ms typical, 53 ms p95 (20 warm queries)
- **Monthly cloud search bill:** $0/month, with zero runtime outside network calls after the one-time opt-in setup download

Where it is live today: available as an opt-in feature for local workflows and live across hosted Soleur workspaces now that all three data-erasure, workspace storage protection, and data-export checks have closed.

Full write-up with the methodology and limits: https://soleur.ai/blog/company-notes-disappear-when-you-rephrase/?utm_source=indiehackers&utm_medium=community&utm_campaign=company-notes-disappear-when-you-rephrase

---

## Reddit

**Subreddit:** r/solopreneur, r/SaaS, r/startups, r/LocalLLaMA
**Title:** We tested 3 ways to stop company notes from disappearing when you rephrase — two cheaper ideas failed before local hybrid search hit 86.7%

**Body:**

Your company's saved notes disappear the moment you describe a problem in different words.

When our own internal library of saved lessons reached 3,398 active files (inside a larger folder of 14,000+ plain text notes), we noticed we were re-solving problems we had already documented months earlier. Keyword search missed the right lesson two out of three times on heavily reworded queries (33.5% top-5 recall for plain word matching; 20.4% for our earlier two-step keyword lookup).

Before paying for a hosted cloud vector service or adding heavy infrastructure, we ran a strict ladder of tests with a 40% top-5 bar:

1. **AI query rewriting (3 rewrites merged with the original lookup when keyword search came up short):** Tested on 1,163 lessons (~$3.20 in one-time AI requests to generate benchmark questions). It regressed to 27.1% top-5 — worse than plain word search (29.7%).
2. **Heading/link mapping:** Failed because roughly 92% of our saved lessons share generic headings ("Problem" and "Solution").
3. **Local hybrid search (exact word matching + a ~24 MB open-source language model running on-device, stored in a disposable ~91 MB local index beside plain text files):** Measured across 4,500 questions (1,500 sampled lessons asked three ways) searching all 3,398 active lessons:
   - Heavily reworded: 86.7% top-5 (90.4% top-10)
   - Lightly reworded: 88.5% top-5 (vs 75.6% plain word, 47.8% older two-step)
   - Exact-word: 95.1% top-5 (vs 94.8% plain word, 67.5% older two-step)
   - Warm query speed: 33 ms median, 53 ms p95 (20 warm test queries)
   - Ongoing external cost: $0/month, zero runtime network calls after the one-time setup download

Main takeaway for anyone evaluating memory tools: ask for a benchmark on heavily reworded questions before paying for a hosted memory vendor, and check where your notes travel during search.

It is live today both as an opt-in feature for local workflows and across hosted Soleur workspaces after all three data-erasure, workspace storage protection, and data-export checks closed.

Full breakdown and limits (including what stays unindexed by meaning on very long files): https://soleur.ai/blog/company-notes-disappear-when-you-rephrase/?utm_source=reddit

---

## Hacker News

Blog posts are written for non-technical founders and are not submitted to Hacker News as-is (per brand guide). For Hacker News, submit the technical write-up instead: https://github.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md

---

## LinkedIn Personal

Your company's saved notes disappear the moment you describe a problem in different words.

Two months after I document a hard-won lesson, the same problem shows up under new phrasing. Basic search returns nothing useful, and it is easy to burn another afternoon re-learning what I already solved.

When our own institutional memory reached 3,398 saved lessons, I measured how bad the gap was before buying or building anything. On heavily reworded questions, plain word matching found the right note in the top five only 33.5% of the time, and our older two-step keyword lookup dropped to 20.4% as the library tripled.

Before building meaning-based search, I tested two cheaper ideas against a 40% top-five bar:

1. Having an AI rewrite a question three ways when keyword search came up short (1,163 lessons, ~$3.20 in one-time benchmark generation): it regressed to 27.1%.
2. Mapping notes by headings and links: roughly 92% of our lessons live under generic "Problem" and "Solution" headings, so structure carried almost no signal.

Disproving both earned the build: exact word matching paired with a ~24 MB open-source language model running locally, backed by one disposable ~91 MB index beside our plain text files.

Across 4,500 test questions searching all 3,398 lessons: 86.7% top-five on heavy rewording (90.4% top-ten), 33 ms on warm queries, $0/month, and zero runtime network calls after the one-time setup download. Live today both opt-in locally and across hosted Soleur workspaces now that all three erasure, workspace storage protection, and export checks have closed.

The full breakdown and honest limits are here: https://soleur.ai/blog/company-notes-disappear-when-you-rephrase/?utm_source=linkedin-personal&utm_medium=social&utm_campaign=company-notes-disappear-when-you-rephrase

#solofounder #buildinpublic

---

## LinkedIn Company Page

Your company's saved notes disappear the moment you describe a problem in different words.

As a solo founder's company library grows, exact-word search hits a hard ceiling. Measuring 3,398 active lessons inside Soleur's own institutional memory showed plain word matching finding the right note in the top five only 33.5% of the time on heavily reworded questions (and our older two-step keyword lookup falling to 20.4% as the library tripled).

Rather than defaulting to a hosted cloud memory vendor, Soleur ran a staged benchmark:

- Disproved 3-way AI query rewriting when keyword search came up short (27.1% across 1,163 lessons; ~$3.20 in one-time benchmark generation).
- Disproved heading-based mapping (~92% of lessons share generic "Problem" and "Solution" headings).
- Built local hybrid search combining exact word matching with a ~24 MB open-source language model and a single disposable ~91 MB index beside plain text notes.

Measured across 4,500 questions searching all 3,398 active lessons: 86.7% top-five recall on heavy rewording (90.4% top-ten), 88.5% on light rewording, 95.1% on exact phrasing, 33 ms warm median latency, $0/month in external search fees, and zero runtime cloud egress after one-time opt-in setup.

Available today both as an opt-in capability for local workflows and across hosted Soleur workspaces now that all three data-erasure, workspace storage protection, and data-export checks are closed.

Read the full post: https://soleur.ai/blog/company-notes-disappear-when-you-rephrase/?utm_source=linkedin-company&utm_medium=social&utm_campaign=company-notes-disappear-when-you-rephrase

#solofounder #AIagents

---

## Bluesky

Your company's saved notes disappear when you rephrase. We disproved two cheaper fixes, then hit 86.7% top-5 locally and hosted ($0/mo):

https://soleur.ai/blog/company-notes-disappear-when-you-rephrase/?utm_source=bluesky&utm_medium=social&utm_campaign=company-notes-disappear-when-you-rephrase
