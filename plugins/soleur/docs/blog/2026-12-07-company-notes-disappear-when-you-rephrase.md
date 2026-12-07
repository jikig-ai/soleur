---
title: "Your Company's Notes Disappear the Moment You Ask in Different Words"
seoTitle: "Find Your Company's Past Decisions Without Cloud Search Fees"
date: 2026-12-07
description: "Keyword search misses two-thirds of your past decisions on heavy rephrasing. Here is how we tested cheaper fixes first, then built private search at $0/month."
ogImage: "blog/og-company-notes-disappear-when-you-rephrase.png"
pillar: billion-dollar-solo-founder
tags:
  - methodology
  - ai-memory
  - solo-founder
  - build-in-public
---

You write down a hard-won lesson on a Tuesday so you never pay for that mistake twice. Two months later, the same problem shows up wearing different words. You search your company notes, get nothing useful back, assume you never solved it, and burn another afternoon learning the exact same lesson from scratch.

When you run a company alone, that quiet amnesia is expensive. Your notes are still sitting on your computer. The advice you needed is three folders away. Keyword search cannot hand it to you because you called it "billing lockouts" in May and "payment retries failing silently" in December.

Most advice at this point tells you to rent a cloud memory service, upload your internal business notes to a third party, and pay a monthly fee forever. We did not want to do that, and we did not want to guess whether we needed it. Instead, we ran a strict ladder of tests on our own company's institutional memory — over 3,300 saved lessons inside a broader library of more than 14,000 plain text notes — disproved two cheaper ideas first, and ended up with private meaning-based search that runs on your own machine for $0 per month.

## Why your saved decisions stop showing up

Your company's institutional memory — everything your AI team and you write down about customers, pricing, legal rules, and past mistakes — starts small enough to hold in your head. When you have fifty notes, exact word matching works fine. You remember the phrase you used last week.

As the library grows, two things happen at once. First, more notes share the same everyday words, so basic search buries the right answer under pages of near-misses. Second, nobody phrases a problem the same way twice across months.

We measured this directly on 3,398 active lessons we had saved while building Soleur. When a question described a past problem in different words instead of repeating the original phrasing, basic exact-word search put the right lesson in the top five results only 33.5 percent of the time. Our own older two-step keyword lookup did even worse as the library tripled in size, falling to 20.4 percent. Two out of three times, the company had already solved the problem and its own search failed to surface the answer.

## Two cheaper fixes we disproved before building anything heavy

The tempting move when keyword search hits a wall is to jump straight to complex search infrastructure. Before doing that, we set a clear bar: any new approach had to find the right past lesson in the top five results at least 40 percent of the time on heavily reworded questions, without breaking exact-word lookup. Then we tested two simpler ideas first.

**Cheaper fix one: ask an AI to reword the question when search comes up short.** The theory was straightforward. When keyword search came up short, have an AI model rewrite the question three ways and combine the results with the original lookup. We ran a controlled test across 1,163 saved lessons. Generating the reworded benchmark questions cost about $3.20 in one-time AI requests.

The result was a clear failure. Reworded keyword search found the right note in the top five results only 27.1 percent of the time — worse than our earlier two-step keyword lookup at 29.5 percent on a similar-sized library, and still behind plain word matching at 29.7 percent. Merging results across the original question and three AI-generated rewrites pushed the score down instead of up. Spending roughly $3 on benchmark generation to disprove a plausible idea saved weeks of building on top of a dead end.

**Cheaper fix two: map the notes by their headings and links.** The second theory was that structure would beat keywords. That failed before it even started. Roughly 92 percent of our saved lessons are plain prose filed under the same generic headings — "Problem" and "Solution." Mapping headings told us every note looked identical, because the real meaning lived in the paragraphs, not the section titles.

Both cheap shortcuts failed in public, on real numbers. Only after disproving them did we earn the right to build meaning-based search.

## Meaning-based search that never leaves your machine

Once we knew keyword tricks would not close the gap, we had a second requirement: sovereignty. Your company's institutional memory holds pricing strategy, customer objections, legal drafts, and operational mistakes. Sending that library to an outside cloud search vendor adds a monthly bill and puts your private company knowledge on someone else's servers. We have written before about [keeping your company's memory in plain files you own]({{ site.url }}/blog/own-your-ai-team-without-vendor-lock-in/). Search had to follow the same rule.

The approach that worked combines two lookups right on the machine doing the work:

- **Exact word matching** catches specific names, error codes, and exact terms you already remember.
- **Local meaning-based search** uses a compact open-source language model — about 24 megabytes — running directly on your computer to match questions by meaning, even when the wording changes completely.
- **Combined ranking** blends both lists so a note that matches either exact words or underlying meaning rises to the top.

The search index itself lives in a single disposable file stored beside your plain text notes. Your plain text notes stay the source of truth. The local index stores zero search queries, zero user IDs, and zero history of what you asked. Delete the index file and nothing about your company is lost — it rebuilds cleanly from your notes.

## What changed when we measured it

We tested the local hybrid search across 4,500 questions — 1,500 sampled lessons asked three ways — searching against all 3,398 active lessons across exact phrasing, light rewording, and heavy rewording that avoids reusing the original phrasing and technical terms (keeping only official product or proper names).

- **Heavily reworded questions:** Found the right lesson in the top five results **86.7 percent** of the time — up from 20.4 percent for our earlier two-step keyword lookup and 33.5 percent for plain word matching. Look at the top ten results and it reached **90.4 percent**.
- **Lightly reworded questions:** Reached **88.5 percent** in the top five — up from 47.8 percent for our earlier two-step keyword lookup and 75.6 percent for plain word matching.
- **Exact-word questions:** Reached **95.1 percent** in the top five — up from 67.5 percent for our earlier two-step keyword lookup and matching plain word search at 94.8 percent.
- **Hardest reference cases:** All **7 out of 7** landed in first place.

Equally important for a solo founder is what it costs to run:

- **Speed:** A typical warm search finishes in **33 milliseconds**, and 95 percent finish within **53 milliseconds** (measured across 20 warm test queries) — faster than a blink.
- **Size:** The full index for all 3,398 lessons takes **about 91 megabytes** on disk.
- **Ongoing fee:** **$0 per month** in external search services or cloud database bills.
- **Runtime privacy:** Zero company notes or search questions leave your machine while you search.

Once you opt in, your AI team recalls relevant past decisions automatically at the moments that matter — when you start exploring an idea, write a plan, build a change, or review finished work — while you stay in charge of every decision that changes your business.

## The honest limits

We would rather tell you the boundaries plainly than round them into marketing.

**Where it is live today.** Meaning-based search is available today as an opt-in feature for local workflows. On our hosted web platform, the same local engine has passed its internal stability checks, and we are deliberately keeping it turned off for customer accounts until three remaining legal and data-handling checks are closed (covering account deletion, workspace storage protection, and data export). We do not switch a memory feature on for hosted customers before those three checks meet our published standards.

**What setup touches the internet.** Once set up, searches make zero outside network connections. Opting in on a local machine does require a one-time setup that downloads the open-source language model and its supporting software from public hosting. After that one-time setup, search runs offline on your machine.

**What part of each note is matched by meaning.** Every active note (up to about 2 megabytes per file) is searchable through exact word matching. To keep the local index small and fast, the meaning-based layer covers roughly the first 9,800 characters (six text sections) of each note — 83.4 percent of all indexed sections across our lessons. For a very long document, a detail buried past that point relies on exact word matching unless you summarize the key point near the top.

## What you decide, and what changes for your week

You do not need to touch a database or manage a cloud search vendor to get an AI team that remembers how your company works. You keep deciding what is worth writing down, what direction the business takes, and which past rules still apply. Your AI team handles finding the right precedent before you repeat a mistake — even when you describe the problem in completely new words.

The wider lesson transfers to any tool you evaluate for your company: before paying for a bigger stack or handing your notes to an outside cloud service, ask for a real test on reworded questions. If a vendor cannot show how often their search finds a decision when you phrase it differently — and where your notes travel while it looks — you are buying confidence, not memory.

For the technical write-up, see [how we measured three approaches and built local meaning-based search](https://github.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md).

Running a company alone should not mean re-learning the same lessons every quarter. Soleur gives you a full AI team that shares your company's institutional memory, stays on plain files you own, and gets sharper every time you work together. [Join the waitlist](https://soleur.ai/pricing/#waitlist).

## Frequently Asked Questions

### Why does keyword search fail on company notes?

Keyword search looks for the exact words you typed. When your company library grows past a few hundred notes, two problems appear: everyday words match too many unrelated files, and you rarely describe a recurring problem with the same phrasing months later. In our benchmark of 3,398 saved lessons, plain word matching found the right note in the top five results only 33.5 percent of the time when questions were heavily reworded.

### Do I need a paid cloud memory service so my AI team remembers past decisions?

No. Pairing exact word matching with a compact open-source language model that runs directly on your own computer found the right note in the top five results 86.7 percent of the time on heavily reworded questions, ran in 33 milliseconds on warm searches, fit in about 91 megabytes on disk, and cost $0 per month in external search fees.

### Do my private business notes leave my computer during search?

No. Once you complete the one-time opt-in setup to download the open-source language model and its supporting software, searches run entirely locally with zero outside network calls. The local index is a disposable index file beside your plain text notes and stores no search queries, no user IDs, and no history of what you asked.

### Is meaning-based search already turned on for hosted web accounts?

Not yet for customer accounts. It is live today as an opt-in capability for local workflows. On our hosted web platform, it has passed internal stability checks, and we are keeping it switched off for external customer accounts until three remaining legal and data-handling checks (covering deletion, workspace storage protection, and data export) are complete.

<script type="application/ld+json">
{
  "@context": "https://schema.org",
  "@type": "FAQPage",
  "mainEntity": [
    {
      "@type": "Question",
      "name": "Why does keyword search fail on company notes?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "Keyword search looks for the exact words you typed. When your company library grows past a few hundred notes, two problems appear: everyday words match too many unrelated files, and you rarely describe a recurring problem with the same phrasing months later. In our benchmark of 3,398 saved lessons, plain word matching found the right note in the top five results only 33.5 percent of the time when questions were heavily reworded."
      }
    },
    {
      "@type": "Question",
      "name": "Do I need a paid cloud memory service so my AI team remembers past decisions?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "No. Pairing exact word matching with a compact open-source language model that runs directly on your own computer found the right note in the top five results 86.7 percent of the time on heavily reworded questions, ran in 33 milliseconds on warm searches, fit in about 91 megabytes on disk, and cost $0 per month in external search fees."
      }
    },
    {
      "@type": "Question",
      "name": "Do my private business notes leave my computer during search?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "No. Once you complete the one-time opt-in setup to download the open-source language model and its supporting software, searches run entirely locally with zero outside network calls. The local index is a disposable index file beside your plain text notes and stores no search queries, no user IDs, and no history of what you asked."
      }
    },
    {
      "@type": "Question",
      "name": "Is meaning-based search already turned on for hosted web accounts?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "Not yet for customer accounts. It is live today as an opt-in capability for local workflows. On our hosted web platform, it has passed internal stability checks, and we are keeping it switched off for external customer accounts until three remaining legal and data-handling checks (covering deletion, workspace storage protection, and data export) are complete."
      }
    }
  ]
}
</script>
