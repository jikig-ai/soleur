---
title: "Your Freelancer or Agency Just Handed Over the Codebase. Here Is What to Check First."
seoTitle: "Freelancer Left My SaaS Codebase: What to Check First"
date: 2026-12-15
description: "Freelancer left your SaaS codebase with you? Here is a plain-language handover checklist: what you must own, what to change, and how to know it still runs."
ogImage: "blog/og-what-your-mvp-is-missing.png"
tags:
  - founder-guide
  - handover
  - production-readiness
---

Your freelancer finished the work and moved on, or your agency sent a final invoice and a link. Now your first paying customers are asking questions, and you realize you are not sure who can log in to what, where the app actually lives, or whether it would start again if it stopped tonight.

You do not need to read code to sort this out. You need to answer four plain questions, in order: do you own it, can former contractors still get in, does it actually run, and who looks after it next. This checklist walks through each one.

## Step 1: Confirm that you own every account, not just the code

A handover often means "here is a copy of the files." That is not the same as ownership. The things that matter are the accounts the app lives in. Write down each of these and check that **your** email address, not the freelancer's, is the owner:

- **The code repository.** This is the online folder, usually on GitHub, where every version of your app is stored. If it sits in a contractor's personal account, you hold a copy but not the original.
- **The cloud account.** This is where the app runs and where your database lives. It is often a company called Amazon Web Services, Google Cloud, Vercel or similar.
- **Your domain name.** The address customers type in. If the registration is in someone else's name, that person can take your website offline or hold it for ransom.
- **App store accounts**, if you have a mobile app.
- **Payment accounts**, such as your Stripe account, and any email-sending, analytics or support tools.

For each one, open the account settings and look for the word "owner." If you are only a "member" or "collaborator," ask the contractor to transfer ownership to you now, while the relationship is still friendly. This is the single most valuable hour in the whole process.

## Step 2: Remove access you do not want to leave open

Even a great freelancer should not keep a key to your business once the work ends. This is hygiene, not an accusation.

- **List who has access** in each account from Step 1 and remove anyone who no longer needs it.
- **Change the secret passwords the app uses behind the scenes.** These are often called keys or credentials. They let your app talk to your database, your payment provider and your email sender. A contractor who set them up knows them, and they may be saved in old chat messages or emails. Ask your new technical contact to replace each one, or ask the contractor for a list of every one they created.
- **Turn on two-step sign-in** for every account that offers it.
- **Check for shared logins.** If the contractor used one shared password for several tools, change it everywhere at once.

A short caution: changing these secrets can briefly break the app if it is done carelessly, because the app has to be told the new values. Do it with someone who can test afterward, and do it on a quiet day rather than during a customer launch.

## Step 3: Find out whether the app actually runs

Ownership tells you what is yours. It does not tell you whether it works. You can learn a lot without touching code:

- **Use it like a customer.** Sign up, sign in, reset a password, pay with a test card, and cancel. Anything that fails is a finding.
- **Ask for the instructions.** A well-run project has a short written guide on how to set up and run the app. If none exists, that is a risk in itself: the knowledge lives only in the contractor's head.
- **Ask whether there is a backup, and whether anyone has ever restored from it.** A backup nobody has tested is a hope, not a safety net.
- **Find out where errors go.** When something breaks at night, does anyone get a message? If the answer is "customers email us," you are the alarm system.
- **Ask what was left unfinished.** Every handover has loose ends: half-built features, known bugs, shortcuts taken to hit a deadline. Ask for them in writing.

Treat what you find as a list of gaps to schedule, not a verdict on your freelancer or your product. Most handed-over apps have several.

## Step 4: Decide who looks after it next

Once you know the state of things, you need someone responsible for what happens on Tuesday morning when a customer reports a bug. The usual options:

- **Keep the freelancer on a small retainer.** Cheap and familiar, but it depends on one person's availability and memory.
- **Hire another freelancer or agency.** You get fresh eyes, but you also start over on learning your app.
- **Hire an engineer.** The strongest long-term answer, and often too early before you have revenue to support it.
- **Use an AI engineering department.** This is what we build at Soleur: your AI CTO assesses your existing codebase, writes up the gaps in plain language with a cost, time and risk estimate, and ships fixes only after you approve them. You keep ownership of your code, your repository and your cloud accounts, and during beta our human team reviews the work. Support during beta runs Monday to Friday, CET business hours, so it is not a fit if you need round-the-clock cover.

Whichever you choose, the checklist above is the same. A good partner will ask you the same four questions before touching anything.

## What to do this week

1. Make a one-page list of every account and who owns it.
2. Transfer ownership of anything that is not yours.
3. Remove old access and replace the behind-the-scenes secrets with help from someone who can test.
4. Use the app as a customer and write down what fails.
5. Pick who looks after it next, and share the list with them.

If you would like to see what else tends to be missing in a young product before real users arrive, read [what your MVP is missing before real users show up]({{ site.url }}/blog/what-your-mvp-is-missing-before-real-users-show-up/). If you would like an AI engineering department to take the first look at a handed-over codebase, with you approving every change, you can [apply as a Beta Tester]({{ site.url }}/pricing/#apply).

## Frequently Asked Questions

### My freelancer says the code is "done." How do I check that without reading code?

Use the app the way a customer would: sign up, sign in, pay, cancel and reset a password. Then ask for a written guide on how to run it, confirmation that a backup exists and has been restored at least once, and a list of known unfinished items. Missing answers are findings to schedule, not proof of bad faith.

### What should I do first when a contractor leaves?

Confirm that your own email is the owner of the code repository, the cloud account, the domain and the payment account. Ownership is what lets you change anything else later. If any of them sit in the contractor's personal account, ask for a transfer while the relationship is still good.

### Do I need to change passwords and keys after a handover?

Yes. Remove people who no longer need access, turn on two-step sign-in, and replace the secret keys the app uses to reach your database, payments and email. Do it with someone who can test afterward, because the app must be told the new values or it may stop working.

### Can an AI engineering department take over a codebase a freelancer built?

It can assess an existing codebase, list the gaps, and propose fixes with a cost, time and risk estimate. Soleur does this on supported stacks during beta: you approve every change before it ships, you keep ownership of your code and accounts, and the Soleur team reviews the work. It is not a substitute for you holding the owner role on each account.

<script type="application/ld+json">
{
  "@context": "https://schema.org",
  "@type": "FAQPage",
  "mainEntity": [
    {
      "@type": "Question",
      "name": "My freelancer says the code is \"done.\" How do I check that without reading code?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "Use the app the way a customer would: sign up, sign in, pay, cancel and reset a password. Then ask for a written guide on how to run it, confirmation that a backup exists and has been restored at least once, and a list of known unfinished items. Missing answers are findings to schedule, not proof of bad faith."
      }
    },
    {
      "@type": "Question",
      "name": "What should I do first when a contractor leaves?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "Confirm that your own email is the owner of the code repository, the cloud account, the domain and the payment account. Ownership is what lets you change anything else later. If any of them sit in the contractor's personal account, ask for a transfer while the relationship is still good."
      }
    },
    {
      "@type": "Question",
      "name": "Do I need to change passwords and keys after a handover?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "Yes. Remove people who no longer need access, turn on two-step sign-in, and replace the secret keys the app uses to reach your database, payments and email. Do it with someone who can test afterward, because the app must be told the new values or it may stop working."
      }
    },
    {
      "@type": "Question",
      "name": "Can an AI engineering department take over a codebase a freelancer built?",
      "acceptedAnswer": {
        "@type": "Answer",
        "text": "It can assess an existing codebase, list the gaps, and propose fixes with a cost, time and risk estimate. Soleur does this on supported stacks during beta: you approve every change before it ships, you keep ownership of your code and accounts, and the Soleur team reviews the work. It is not a substitute for you holding the owner role on each account."
      }
    }
  ]
}
</script>
