---
title: "The session that promised the read was not an executor"
date: 2026-11-30
category: workflow-issues
tags: [follow-through, soak-gate, betterstack, canary, incident-mirror]
issue: 12878
related: [12865, 12953, 12931]
---

# The session that promised the read was not an executor

## Problem

A throwaway Better Stack canary, due for removal on 2026-11-20T00:17Z, was still live on 2026-11-30. It fires by design,
so its incident stayed open and the mirror posted 1,165 "Still open" comments on issue 12953 (P1 at the time; counted
2026-11-30T17:02Z). It read as an outage. It was not one: the production alert was armed and its rows were arriving.

## Causes

1. **The executor was a session.** PR #12865 overrode the soak follow-through gate. Its justification said the reads were
   "armed in-session as Monitor until-loops". The session ended. A promise to look later, held by a process that will
   exit, is the absence of an executor. The gate accepted it because it matched the override marker and read nothing else.
2. **A later, unrelated push applied the change.** PR #12865's own apply (run 44367779076) failed at plan, and the tracker
   said so correctly. Run 44427650696, for another PR's push, then applied `2 added, 2 changed` and ended red at the
   deploy-status probe. Nine hours later the tracker still said the change was waiting for a future apply: nobody had
   looked for a later run whose head contains the commit.
3. **The mirror spoke on every run.** A comment per 15 minutes carries no information after the first.

## Solution

- The gate voids an override whose paragraph names a session-held executor, and then judges the PR by enrollment.
- The mirror writes nothing to an issue that already mirrors an open incident.
- The retirement has a scheduled probe (`scripts/followthroughs/inngest-flip-canary-retired-12878.sh`).

## Prevention

- A dated action needs something that will still be running on that date. A human decision is not a reason to skip this:
  a probe that exits 5 asks for the decision until it is made.
- Before recording "not applied", look for a later apply run whose head contains the commit, and read its plan and apply
  lines, not its conclusion.
- A mutant that cannot run scores as the expected allow. Copying a hook into a sandbox without its `lib/` kills it in the
  fail-hard source, and a killed hook prints nothing, which is what "allow" looks like. Row G5-3 of the soak-gate suite
  had passed that way. Pair each sandbox with an unmutated control that must deny.
- A guard must look for its marker in the same text it judges. The third revision of the override gate found the marker in
  the raw body and scanned a fence-stripped one, so a fenced marker naming a session waived a real soak. The panel's own
  fix introduced that shape, and one fresh reader of the fix range found it.

## Session Errors

1. **The post-mortem named the wrong commit for PR #12865 and a cause the record does not support.** I took the pushed head
   of the apply run for the PR's merge commit. Recovery: `gh pr view 12865 --json mergeCommit`, and the two #12878 comments
   read again. **Prevention:** read `mergeCommit` from the PR before writing a commit beside its number.
2. **A widening fix dropped a spelling the old pattern caught** (`_in-session_`; `monitor until` was dropped on purpose)
   and caught only one form of a stand-alone marker. Recovery: rows for each shape. **Prevention:** run the old and new pattern side by side on one body set.
3. **A mutant that could not run scored as the expected allow** (row G5-3). Recovery:
   `decision_of` now reports a non-zero exit as a crash. **Prevention:** an allow is a silent exit 0, never silence alone.
4. **Git hooks were off for the whole repository** (`core.hooksPath = /dev/null` in the shared config; origin not found).
   Recovery: scans and lints run by hand on every commit. **Prevention:** read `git config core.hooksPath` before relying on
   a hook; the shared value belongs to whoever set it.
5. **The scan gate refused on a memory-starved host**, all seven files timing out. Recovery: wait on
   `/proc/pressure/memory`, rerun. **Prevention:** none beyond that; the gate's own remedy line says it.
6. **A lint red on the sibling PR was found after its agent had reported green.** Its agent ran the suites, not the
   whole-repo prose lint. Recovery: reworded two phrases. **Prevention:** include `lint-infra-no-human-steps.py --changed`
   when a brief touches a runbook.
