---
title: "Your AI team remembers past company decisions by meaning, privately"
type: announcement
publish_date: ""
channels: discord, x, linkedin-personal
status: parked
pr_reference: "#13716"
---

<!-- Held in parked status pending founder approval. Before flipping status to scheduled and setting a publish date: (1) publish the Founder Blog section to plugins/soleur/docs/blog/ (plus any redirect parity) and update the social URLs if linking directly to that post, since automated distribution posts Discord, X, and LinkedIn Personal only; (2) coordinate a fact-only refresh of knowledge-base/marketing/distribution-content/2026-12-07-company-notes-disappear-when-you-rephrase.md and its paired blog post before December 10 so hosted account availability matches live status. -->

## Discord

**Meaning-based company memory is now live for hosted Soleur workspaces.**

→ Your AI team finds past company decisions and lessons even when you phrase the question completely differently, stopping repeated mistakes across departments.
→ Every hosted workspace keeps its search index inside its workspace on encrypted server storage, deleted automatically whenever a note or account is removed.
→ The search engine runs privately inside Soleur's hosted environment with zero third-party memory vendors and zero outside network calls from the search engine.
→ Plain text notes remain the single source of truth you can read, edit, or export anytime — never locked behind a separate memory service.

Explore Soleur: https://soleur.ai/

---

## X/Twitter Thread

**Tweet 1 (Hook) -- 223 chars:**
Shipped. Meaning-based company memory is now live for hosted Soleur workspaces.

Your AI team remembers past company decisions by meaning, even when you ask in completely different words — while keeping your memory private.

**Tweet 2 -- 248 chars:**
2/ On our own library of 3,398 saved lessons, exact word search missed two-thirds of heavily reworded questions (33.5% in the top five).

Meaning-based search hits 86.7% in the top five — typically in 33 milliseconds — with zero cloud search bills.

**Tweet 3 -- 216 chars:**
3/ Your notes stay plain files inside your workspace on encrypted server storage, with zero outside search vendors and automatic cleanup when you delete anything.

https://soleur.ai/

#solofounder #buildinpublic

---

## LinkedIn Personal

You already wrote down the decision three months ago. Today, you describe the same problem in different words, and your notes come back empty.

I ran into this constantly while building Soleur alone. Every department generates lessons: a pricing guardrail, a legal boundary, an onboarding fix. Over time, my company library grew to 3,398 saved lessons. When I tested exact-word search against heavily reworded questions, it found the right note in the top five only 33.5% of the time. The rest of the time, I was paying to re-learn lessons I had already written down.

Today I turned meaning-based company memory on for hosted Soleur workspaces so your AI team remembers past company decisions by meaning while keeping your company's memory private.

Instead of sending company notes to a third-party search vendor, Soleur builds a disposable private index inside your workspace on Soleur's encrypted storage. Across 4,500 test questions over my 3,398 saved lessons, meaning-based lookup found the right lesson in the top five 86.7% of the time on heavily reworded questions (90.4% in the top ten), typically in 33 milliseconds, with zero monthly search vendor fees and zero outside calls from the search engine.

Your plain notes stay the source of truth you read, edit, and export directly, and deleting a note or closing an account clears its search data automatically. I am sharing how I build this at https://soleur.ai/

#solofounder #buildinpublic

---

## Founder Blog

_Editorial note: Written in General register for non-technical solo founders. Do not submit this post to Hacker News; share the technical architecture write-up linked at the end instead._

### Your AI team now remembers past company decisions by meaning, privately

You made the call four months ago. You wrote down why you turned down that partnership structure, why you changed your refund wording, or why a supplier quote did not pencil out. Then the same situation comes back wearing different words, and a quick search turns up nothing. So you spend an afternoon re-deciding something your company already solved.

Running a company alone should not mean carrying every past decision in your head. Today, meaning-based company memory is live across hosted Soleur workspaces: your AI team remembers past company decisions by meaning while keeping your company's memory private.

### What changes in your week

When you start a new campaign, review a contract, or plan a launch, your AI team checks your company's institutional memory — every decision, lesson, and guardrail you have already saved — before proposing next steps. You stay the decision-maker; your AI specialists bring the relevant history to the table so you stop repeating old debates or contradicting an earlier choice.

The difference shows up the moment you phrase a question naturally instead of hunting for the exact words you used months ago.

- You ask about a customer asking for custom billing terms, and your AI team surfaces the pricing boundary you set last quarter even though that note talked about annual invoicing.
- You ask about sharing product updates with early users, and your AI specialists pull forward the brand rule you agreed on months earlier without you digging through folders.
- You delete a sensitive note or close a workspace, and its search data disappears automatically with the source file — nothing lingers in an outside memory service.

### Why plain word search stopped working

We hit this wall ourselves first. As Soleur's own library grew to 3,398 saved company lessons, we measured how often search actually found the right lesson when someone described the same problem in completely different words.

Plain word matching found the right note in the top five only 33.5% of the time. Two out of three times, the lesson was sitting right there in our files and never surfaced.

Before adding anything complex, we tested two lighter fixes on our own library and measured both honestly. Asking an AI model to rewrite the question three ways actually scored worse than plain word search (27.1% compared to 29.7% on a 1,163-lesson subset). Grouping notes by headings failed too, because about 92% of real company notes use everyday headings like "Problem" and "Solution."

### How private meaning-based search works in plain words

Instead of shipping your company's notes to a third-party cloud search vendor, Soleur pairs exact word matching with a compact open-source language model that runs inside Soleur's hosted environment.

When your notes change, Soleur refreshes a private, disposable search index stored inside your workspace on encrypted server storage. When you or your AI specialists ask a question, Soleur checks both exact words and overall meaning together and ranks the best matches — with zero outside network calls from the search engine and zero monthly search vendor fees.

Measured across 4,500 test questions over our 3,398 saved lessons, that combination lifted top-five matches on heavily reworded questions from 33.5% to 86.7% (90.4% in the top ten), with warm lookups taking about 33 milliseconds. Your plain notes remain the single source of truth: you can read them, edit them, or export them at any time, and if the search index is ever removed it rebuilds cleanly from your notes.

### Honest limits to know upfront

We want you to know exactly what this does and where its edges are:

- **First lookup in a fresh workspace:** Your very first search in a fresh workspace (or right after a platform update) returns instant exact-word results while Soleur builds your private meaning index in the background; once built, meaning-based lookups return in milliseconds.
- **Very long notes:** Meaning search focuses on the opening sections of very long documents (roughly the first 9,800 characters — about the first six text sections — of each note), while exact word search still covers the rest of the file.
- **Hosted access:** Meaning-based memory is now active across hosted Soleur workspaces as we onboard founders through our waitlist and early-access cohort. You decide what goes into your company's memory, and every output from your AI team remains a starting point for your judgment.

### Ready for an AI team that remembers?

Explore Soleur and join the hosted workspace rollout at [soleur.ai](https://soleur.ai/pricing/#waitlist).

For engineers who want the full design, benchmark methodology, and security boundaries, see [how we built private meaning-based search](https://github.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md).

---

## Hacker News

Do not submit the Founder Blog post to Hacker News — it is written in General register for non-technical solo founders. If sharing on Hacker News, submit the technical architecture write-up directly (https://github.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md) or skip Hacker News for this launch announcement.
