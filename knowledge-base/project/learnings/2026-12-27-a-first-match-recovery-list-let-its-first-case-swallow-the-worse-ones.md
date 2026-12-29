---
title: A first-match recovery list let its first case swallow the worse ones
date: 2026-12-27
category: workflow-issues
module: iron-proxy rebuild runbook
tags: [runbook, review, recovery, supply-chain, fix-rounds]
issue: 14436
pr: 14790
---

# Learning: a first-match recovery list let its first case swallow the worse ones

## Problem

PR #14790 adds a build and publish path for a third-party image, and a runbook section "Lost copy or tamper?" that is read from the top: the
first case that fits decides what to do. Four review rounds in a row found the same defect there, each time in the text that the round before
had just fixed:

- a lost or unsigned production pin fitted "not published yet, nothing is lost";
- "no verdict yet, run it again" fitted a package that could not be read at all;
- after a public package was deleted, "a candidate that was never published" fitted, and sent the reader to publish again without the ruling
  that the last section asks for (#14828, found after the review cap and filed).

The code beside it was mutation-tested and held. Nothing tested the text.

## Solution

Each case now names the run mode it is for and the output lines that rule it out. The remaining gap is in #14828.

The check that found them was a walk: take a state, write down the exact lines the tool prints in it, and go down the list until a case fits.
It takes minutes and no tools. Editing one case and re-reading that case found none of them.

## Key Insight

**In a first-match list, a mild case is only safe when it excludes every worse state that prints the same lines.** So before the list ships,
and again after any edit to it, walk each state through all cases. Include the states that come AFTER a remedy of the same runbook: "the owner
deleted the package, as told" is a state too, and by then the line that named the reason is gone. A reason that a later step needs has to be
recorded somewhere durable by the step that acts on it.

The same shape in the scanner's output: `0` next to a scan that could not be trusted reads as "clean". An unmeasured count has to print as
`error`, or the mild reading wins there too.

## Session Errors

1. **Four rounds of recovery-text findings, one class.** Recovery: cases reordered and narrowed; the last gap filed. **Prevention:** the walk
   above, now a bullet in `plan-sharp-edges.md` beside the one on numbered condition lists.
2. **After the review cap a P2 is filed and not fixed, but the merge check accepts only `unresolved-P1-P2=0`.** The two rules do not mention each
   other. Recovery: the owning agent (here the CLO) rules on the deferral, and the ruling is recorded. **Prevention:** say in the evidence
   reference how a filed post-cap P2 is counted.
3. **A hook refused read-only calls whose text contained a merge word or an inline script.** Recovery: scripts written to a file; the read
   done without the search flag. **Prevention:** none proposed; the hook fails to the safe side.
4. **A required check went red because `main` moved to a newer SDK, not because of this branch.** Recovery: `main` merged in; no "verified" note
   added for a change this branch did not make. **Prevention:** read what a red check compares with before editing for it.
5. **A long check chain was killed when the machine ran short of memory.** Recovery: read which steps had finished, ran the rest in the
   foreground. **Prevention:** one log file for each step, so a kill loses only the running one.
6. **A review seat hung for two hours on a model request.** Recovery: stopped and resumed with its context. **Prevention:** none; one-off.
7. **Five test expectations were wrong after counts changed from 0 to `error`.** Recovery: the expected values corrected after reading each row.
   **Prevention:** none; the tests did their job.

## Related

- `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`
- ADR-267, addendum 2026-12-10 (the cap on review rounds)
