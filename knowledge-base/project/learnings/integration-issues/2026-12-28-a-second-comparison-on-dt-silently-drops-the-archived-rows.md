---
title: "Better Stack: a second comparison on dt in the SELECT silently drops the archived rows"
date: 2026-12-28
category: integration-issues
module: observability
tags: [better-stack, clickhouse, s3cluster, dt, silent-undercount]
related_issues: [14844, 14551]
related_prs: [14839]
---

# Learning: compare dt only in the WHERE, one query for each period

## Problem

The watch for the model change compares marker counts before and after the deploy. One query with `countIf(dt > ...)` in the SELECT and a
range on `dt` in the WHERE, over the usual `remote()` plus `s3Cluster()` union, counted 1 marker. There were 242. No error, and the recent
rows were right, so the answer looked plausible.

## Solution

One query for each period, with `dt` compared only in the WHERE. `scripts/followthroughs/claude-5-6-watch-14844.sh` does this.

## Key Insight

A count from hot storage plus an archive needs a control: count one known old marker alone first. A silent undercount in the "before"
period makes a regression look normal.

Still to measure: `scripts/followthroughs/hosted-destroy-ask-window-9776.sh` compares `dt` in its SELECT too, but filters `dt` inside each
branch of the union. An undercount there ends in "CANNOT ESTABLISH", not in a false pass.

## Session Errors

1. **The first version of the watch used the query that undercounts.** Recovery: found by comparing with a plain query for the same period.
   **Prevention:** the rule is now in `betterstack-log-query.md`, next to the union.

## Tags

category: integration-issues
module: observability
