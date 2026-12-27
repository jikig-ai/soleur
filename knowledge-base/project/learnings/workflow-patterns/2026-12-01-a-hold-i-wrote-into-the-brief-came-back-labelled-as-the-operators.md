---
title: "A hold I wrote into the brief came back labelled as the operator's"
date: 2026-12-01
category: workflow-patterns
module: one-shot
tags: [provenance, operator-constraints, post-merge, gate-ordering]
issue: 12911
pr: 13253
---

# Learning: a hold I wrote into the brief came back labelled as the operator's

## Problem

The resume of #12911 found deploys on main failing. The session wrote a merge hold and a no-dispatch line into the
one-shot arguments. The planning step copied both into the plan and `decision-challenges.md` as `operator` rulings
"stated in the brief". The operator had typed neither. Their words were a go-ahead for the steps.

## Solution

The two rows now say the session wrote the hold from the failing deploys, and cite #12931 for the dispatch rule. The
hold itself stays, and the CTO agent ruled on the merge conditions separately (D4).

## Key Insight

Text a session writes into a child skill's arguments loses its author one step later. Anything recorded as an operator
constraint needs either the operator's words quoted or an explicit "written by the session, because ...".

## Session Errors

1. **Reported the Responder seat cut as still to do, when a comment on #12827 already recorded it.** Recovery: read the
   comment and the billing page. **Prevention:** read the tracking issue's comments before listing an operator action.
2. **Said no API or browser path could show the seat count, after querying the wrong host and not opening the billing
   page.** Recovery: the billing page showed "1 out of 1 license used". **Prevention:** name the path tried and the one
   not tried before saying a fact cannot be read.
3. **Guessed that the migration explained the first release failure.** Recovery: the claim was dropped. **Prevention:**
   read the failing step before naming a cause.
4. **Used a Playwright registration with no browser.** Recovery: the plugin registration worked. **Prevention:** one-off.
5. **Chained a tracked-file edit after a slow preview.** The call went to the background, the next call committed before
   the edit ran, and the edit would have landed under a running gate. Recovery: stopped the task, redid the edit.
   **Prevention:** never place a write after a command that can outlive the call's timeout.
6. **Started the test gate before review returned, twice, and stopped it both times.** Recovery: one run on the final
   tree. **Prevention:** start the gate after the last fix commit, as the review skill already says.
7. **The runbook note's first wording told the operator to stop on an `unhealthy` row and gave no reason; no code
   enforces that.** Recovery: two fix-round seats caught it. **Prevention:** check an added instruction against the code
   that would carry it.
8. **Widened the diff in review and left AC6 and Non-Goals at the old scope.** Recovery: same fix round. **Prevention:**
   when a review fix adds a file, edit the plan's file list in the same commit.
9. **Committed over a failing ruling-shape check.** The check and the commit were in one call. Recovery: fixed the rows,
   6 rows pass. **Prevention:** chain the commit behind the check with `&&`.
10. **Labelled session-written holds as operator rulings** (the subject above). **Prevention:** see Key Insight.

## Proposals (not applied)

- `one-shot/references/operator-constraints.md`: one line asking each bullet to quote the operator or say the session
  wrote it. Left out of #13253 because that PR is scoped to the infra files and the runbook.

## Tags

category: workflow-patterns
module: one-shot
