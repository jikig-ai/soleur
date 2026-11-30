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
so its incident stayed open and the mirror posted 1,165 "Still open" comments on one P1 issue. It read as an outage. It
was not one: the production alert was armed and its rows were arriving.

## Causes

1. **The executor was a session.** PR #12865 overrode the soak follow-through gate. Its justification said the reads were
   "armed in-session as Monitor until-loops". The session ended. A promise to look later, held by a process that will
   exit, is the absence of an executor. The gate accepted it because it matched the override marker and read nothing else.
2. **An apply can succeed inside a red run.** Run 44427650696 applied `2 added, 2 changed` and then failed at the
   deploy-status probe. The tracker was told "not applied" nine hours after the objects existed. The run's conclusion says
   something about its last step; the apply line says what changed.
3. **The mirror spoke on every run.** A comment per 15 minutes carries no information after the first, and it buried the
   few comments a person wrote.

## Solution

- The gate voids an override whose paragraph names a session-held executor, and then judges the PR by enrollment.
- The mirror writes nothing to an issue that already mirrors an open incident.
- The retirement has a scheduled probe (`scripts/followthroughs/inngest-flip-canary-retired-12878.sh`).

## Prevention

- A dated action needs something that will still be running on that date. A human decision is not a reason to skip this:
  a probe that exits 5 asks for the decision until it is made.
- Before recording "not applied", read the plan and apply lines, not the run's conclusion.
- A mutant that cannot run scores as the expected allow. Copying a hook into a sandbox without its `lib/` kills it in the
  fail-hard source, and a killed hook prints nothing, which is what "allow" looks like. Row G5-3 of the soak-gate suite
  had passed that way. Pair each sandbox with an unmutated control that must deny.
