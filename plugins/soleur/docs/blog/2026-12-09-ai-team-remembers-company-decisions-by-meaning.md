---
title: "Your AI Team Remembers Past Company Decisions by Meaning"
seoTitle: "AI Team Memory That Finds Past Decisions by Meaning"
date: 2026-12-09
description: "Meaning-based company memory is live in Soleur. Your AI team recalls past decisions by meaning in milliseconds with zero third-party search vendors."
ogImage: "blog/og-ai-team-remembers-company-decisions-by-meaning.png"
pillar: billion-dollar-solo-founder
tags:
  - product
  - ai-memory
  - solo-founder
  - build-in-public
---

You made the call four months ago. You wrote down why you turned down that partnership structure, why you changed your refund wording, or why a supplier quote did not pencil out. Then the same situation comes back wearing different words, and a quick search turns up nothing. So you spend an afternoon re-deciding something your company already solved.

Running a company alone should not mean carrying every past decision in your head. Today, meaning-based company memory is live across hosted Soleur workspaces. Your AI team remembers past company decisions by meaning without sending your notes to a third-party search vendor.

## What changes in your week

When you start a new campaign, review a contract, or plan a launch, your AI team checks your company's institutional memory — every decision, lesson, and guardrail you have already saved — before proposing next steps. You stay the decision-maker; your AI specialists bring the relevant history to the table so you stop repeating old debates or contradicting an earlier choice.

The difference shows up the moment you phrase a question naturally instead of hunting for the exact words you used months ago.

- You ask about a customer asking for custom billing terms, and your AI team surfaces the pricing boundary you set last quarter even though that note talked about annual invoicing.
- You ask about sharing product updates with early users, and your AI specialists pull forward the brand rule you agreed on months earlier without you digging through folders.
- You delete or archive a sensitive note, and its search entries are cleared from the workspace index when your workspace syncs — nothing lingers in an outside search vendor. When you delete your account, Soleur removes the search index for a solo workspace across its serving servers, while shared workspaces stay intact for remaining members.

## Why plain word search stopped working

We hit this wall ourselves first. As Soleur's own library grew to 3,398 saved company lessons, we measured how often search actually found the right lesson when someone described the same problem in completely different words.

Plain word matching found the right note in the top five only 33.5% of the time. Two out of three times, the lesson was sitting right there in our files and never surfaced.

Before adding anything complex, we [tested two lighter fixes on our own library]({{ site.url }}/blog/company-notes-disappear-when-you-rephrase/) and measured both honestly. Asking an AI model to rewrite the question three ways actually scored worse than plain word search (27.1% compared to 29.7% on a 1,163-lesson subset). Grouping notes by headings failed too, because about 92% of real company notes use everyday headings like "Problem" and "Solution."

## How meaning-based search works in plain words

Instead of shipping your company's notes to a third-party cloud search vendor, Soleur pairs exact word matching with a compact open-source language model that runs inside Soleur's hosted environment.

When your notes change, Soleur refreshes a disposable search index stored inside your workspace on Soleur's EU servers. When you or your AI specialists ask a question, Soleur checks both exact words and overall meaning together and ranks the best matches — with zero outside network calls from the search engine and zero monthly search vendor fees. When your AI team brings matched note details into an active conversation, that conversation still runs through Anthropic, our AI model provider, under our standard privacy policy.

Measured across 4,500 test questions over our 3,398 saved lessons, that combination lifted top-five matches on heavily reworded questions from 33.5% to 86.7% (90.4% in the top ten), with warm lookups taking about 33 milliseconds. Your plain notes remain the single source of truth: you can read them, edit them, or export them at any time, and if the search index is ever removed it rebuilds cleanly from your notes.

## Honest limits to know upfront

We want you to know exactly what this does and where its edges are:

- **First lookup in a fresh workspace:** Your very first search in a fresh workspace (or right after a platform update) returns instant exact-word results while Soleur builds your workspace's meaning index in the background; once built, meaning-based lookups return in milliseconds.
- **Very long notes:** Meaning search focuses on the opening sections of very long documents (roughly the first 9,800 characters — about the first six text sections — of each note), while exact word search still covers the rest of the file.
- **Hosted access:** Meaning-based memory is now active across hosted Soleur workspaces as we onboard founders through our waitlist and early-access cohort. You decide what goes into your company's memory, and every output from your AI team remains a starting point for your judgment.

## Ready for an AI team that remembers?

Explore Soleur and [get beta updates](https://soleur.ai/#beta-updates).

For engineers who want the full design, benchmark methodology, and security boundaries, see [how we built meaning-based search](https://github.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md).

## Frequently Asked Questions

### How does meaning-based company memory find notes when I use different words?

Soleur combines exact word matching with a compact open-source language model that matches questions by overall meaning. Across 4,500 test questions over our own 3,398 saved company lessons, that combination found the right note in the top five results 86.7% of the time on heavily reworded questions (90.4% in the top ten), with warm lookups taking about 33 milliseconds.

### Does Soleur send my company notes to a third-party search vendor?

No. The search engine runs inside Soleur's EU workspace environment with zero third-party search vendors, zero monthly search vendor fees, and zero outside network calls from the search engine. When your AI team brings matched note details into an active conversation, that conversation still runs through Anthropic, our AI model provider, under our standard privacy policy. Your plain text notes stay the single source of truth you can read, edit, or export at any time.

### What happens to the search index when I edit or delete a note or close a workspace?

When your notes change, Soleur refreshes the disposable search index stored inside your workspace. When you delete or archive a note, its indexed entries are removed the next time your workspace syncs. Deleting your account removes a solo workspace's index on the active server and schedules removal across our other serving servers (shared workspaces stay intact for remaining members). Removing a workspace outside account deletion clears the active server's copy, and any copy on another serving server normally clears on its next platform update; our Privacy Policy describes when a copy can stay longer. If an index is ever removed for an active workspace, it rebuilds cleanly from your plain notes.

<script type="application/ld+json">
{
  "@context": "https://schema.org",
  "@type": "FAQPage",
  "mainEntity": [
    {
      "@type": "Question",
      "name": "How does meaning-based company memory find notes when I use different words?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "Soleur combines exact word matching with a compact open-source language model that matches questions by overall meaning. Across 4,500 test questions over our own 3,398 saved company lessons, that combination found the right note in the top five results 86.7% of the time on heavily reworded questions (90.4% in the top ten), with warm lookups taking about 33 milliseconds."
      }
    },
    {
      "@type": "Question",
      "name": "Does Soleur send my company notes to a third-party search vendor?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "No. The search engine runs inside Soleur's EU workspace environment with zero third-party search vendors, zero monthly search vendor fees, and zero outside network calls from the search engine. When your AI team brings matched note details into an active conversation, that conversation still runs through Anthropic, our AI model provider, under our standard privacy policy. Your plain text notes stay the single source of truth you can read, edit, or export at any time."
      }
    },
    {
      "@type": "Question",
      "name": "What happens to the search index when I edit or delete a note or close a workspace?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "When your notes change, Soleur refreshes the disposable search index stored inside your workspace. When you delete or archive a note, its indexed entries are removed the next time your workspace syncs. Deleting your account removes a solo workspace's index on the active server and schedules removal across our other serving servers (shared workspaces stay intact for remaining members). Removing a workspace outside account deletion clears the active server's copy, and any copy on another serving server normally clears on its next platform update; our Privacy Policy describes when a copy can stay longer. If an index is ever removed for an active workspace, it rebuilds cleanly from your plain notes."
      }
    }
  ]
}
</script>
