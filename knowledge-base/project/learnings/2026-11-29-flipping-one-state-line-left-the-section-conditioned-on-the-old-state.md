---
title: Flipping one state line left the section conditioned on the old state
date: 2026-11-29
category: workflow-issues
tags: [runbook, state-flip, bookkeeping, ledger]
issue: '#12866'
---

# Learning: flipping one state line left the section conditioned on the old state

## Problem

PR #13140 recorded the bastion birth. The runbook's `State` line went from "declared, not born" to "born. Never
dispatch a second birth." Four review seats read the diff and three reported the same gap: the `Per-merge host_creates
HALT` section, further down the same page, still named the birth route as the remedy for a HALT on the bastion. The
birth gate grades only the plan, so against an empty state it would have admitted that second birth.

## Solution

A paragraph at the top of the HALT section says what a HALT means since the birth (lost state, a removed server, or a
planned replace) and to stop and take it to the owner. The old paragraph stays below it as the pre-birth record.

## Key Insight

A state flip has two halves: the sentence that states the state, and every instruction that is only right in the old
state. The second half does not contain the old state's words, so a grep for "not born" cannot find it. Read the whole
page once and ask of each instruction: is this still right in the new state?

The same review found the "counts unchanged" claim true only on the booked rows: git-data and web-2 still read
`approved-not-billing` although other records say both hosts were born (#6460). A derived figure inherits the gaps of
the ledger it sums.

## Session Errors

1. **A technical ruling row was credited to the CFO agent.** The technical-ruling gate accepts CTO or CLO only.
   Recovery: a real CTO spawn. **Prevention:** already gate-enforced.
2. **The planner skipped the plan-review panel and the deepen fan-out** (forwarded). Recovery: recorded in
   session-state.md; CFO and CTO were the independent reads. **Prevention:** none needed for a text-only change.
3. **A full-command-line process search was blocked twice as self-matching**, the second time because the phrase was
   quoted in a heredoc. Recovery: `/proc/<pid>/cwd`; the Write tool for prose. **Prevention:** already hook-enforced.
4. **The affected gate was queued behind `--print-selection`, which ran over 11 minutes on a contended host.** Recovery:
   stopped it and ran the gate directly. **Prevention:** run the gate first; its log prints the selection.
5. **The completion floor failed the review phase** because it reads only HEAD's message and HEAD was the fix-round
   trailer. Recovery: proved the trailer one commit back. **Prevention:** reported on #12533 with the fix.
6. **`seat-liveness.sh sweep` without `--exited` marked finished seats as crashed.** Recovery: swept again with the exit
   flags. **Prevention:** pass `--exited true --exit-code 0` once a seat has returned.
7. **The text of a recorded ruling row was edited to match a later delivery choice**, then restored before the commit.
   **Prevention:** record the change beside the ruling, never inside it.
8. **An empty trailer commit was made while the affected gate was in flight**, which moves HEAD under its boundary
   check. **Prevention:** emit trailers before starting the gate or after it ends.
9. **No boot-rehearsal dispatch was found for the birth commit** (earlier session; the runbook asks for one). Recovery:
   recorded in AC9. **Prevention:** #12942 is open for it.

## Tags

category: workflow-issues
module: knowledge-base/engineering/operations/runbooks
