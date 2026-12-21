---
title: "A Static Scanner Can Pin a Corpus, Not Prove Runtime Confinement"
type: engineering-deep-dive
publish_date: 2026-12-22
channels: github, discord, bluesky, hackernews
status: scheduled
pr_reference: "#14248"
issue_reference: "#14410"
---

<!-- To publish: set BOTH publish_date AND status: scheduled, only 2–5 days after PR #14248 merges and exact-head verification completes. -->

## GitHub / docs

A static scanner can pin a finite migration corpus, but it cannot prove credential-host confinement in dynamic shell. The useful engineering decision is where to stop adding lexical rules and start enforcing the property at the runtime chokepoint that owns the credential.

The write-up compares the property PR #14248 owns—dataset and constructor shape in a finite manifest—with the residuals that remain explicitly tracked: dynamic-shell credential/host confinement (#14301), assignment-style method/body classification (#14296), forbidden-dataset and crash-oracle coverage (#14297, #14300), exact dataset/bearer assertions (#14298, #14299), and resolver dispatch yielding (#14400).

Links: PR #14248, issue #14410, and `knowledge-base/project/learnings/2026-12-18-sentry-dataset-migration-constraint-first-scanner-scope.md`.

## Discord

A scanner can prove that a finite set of requests has the right dataset. It cannot prove that dynamic shell cannot rewrite the host or credential channel. The decision record separates the property we verified from the runtime enforcement still tracked in #14301: PR #14248 and issue #14410.

## Bluesky

Static pins are useful precisely because their property is finite. The technical write-up maps each verified dataset/constructor property to its explicit residual instead of claiming comprehensive credential-host confinement: PR #14248, issue #14410, and the accompanying learning.

## Hacker News

**Title:** A static scanner can pin a corpus, not prove runtime confinement

**Body:** A decision record on choosing runtime enforcement over another lexical rule: which dataset and constructor properties a finite manifest proves, and which dynamic-shell credential/host properties remain outside it. Includes the owned-property/residual table and links to PR #14248, issue #14410, and the learning. Published only after exact-head verification; structural runtime confinement remains separately tracked in #14301.
