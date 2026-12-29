---
title: '"Not recorded" was true of one issue and false of the tracker'
date: 2026-12-01
category: workflow-issues
module: heartbeat-manifest
tags: [heartbeats, arming, evidence, negative-claims]
---

# Learning: "Not recorded" was true of one issue and false of the tracker

## Problem

PR 13240 deletes `arming_pending` from the LUKS key-probe dead-man row. Two things went wrong around it.

1. The exemption carried no `expires` and nobody owed its removal, so it stayed for about three weeks after the monitor
   was armed (2026-11-08, between 21:01Z and 22:01Z). During that time the nightly reconcile would not have reported a
   re-pause; the feeder's hourly UNARMED warning pages nobody.
2. A review fix then said "The arm date is not recorded". Only #12230 had been searched. Two other issues, #9927 and
   #12272, record the last paused verdict and the first beat.

## Solution

- The row is now driven through `reconcileHeartbeats` by a test, so restoring the exemption fails.
- The comment cites the feeder verdicts (#9927) instead of claiming absence.

## Key Insight

"Not recorded", "no tracker" and "never read" are universal claims. A search of the issue that should hold the record
only proves the record is not there. Search the resource id across the whole tracker and the run logs, or write where
you looked.

## Session Errors

1. **False absence claim in a comment.** Recovery: a fix-round seat found the two comments. **Prevention:** search the
   resource id (here `527635`) across all issues before writing that something is not recorded.
2. **Open-ended exemption outlived its reason.** Recovery: record PR. **Prevention:** null guardrail, none: a manifest
   test could require `expires` on every `arming_pending`. Proposed, not applied; no row carries the key today.
3. **Reboot wiped `/tmp` briefs, and six seats got a missing path.** Recovery: rebuilt from the transcript, and each seat
   disclosed it. **Prevention:** after a host restart, list the scratchpad before citing a path in a brief.
4. **A suite cut off by `timeout 300` printed 29 failures.** Recovery: rerun uncapped, 32 of 32. **Prevention:** read
   rc 124 as no verdict, whatever the summary line says.
5. **Battery started before a foreseeable commit.** Recovery: stopped. **Prevention:** run compound before the battery.
6. **Agent spawn refused when batched with writes.** Recovery: reissued alone. **Prevention:** spawn in its own response.
