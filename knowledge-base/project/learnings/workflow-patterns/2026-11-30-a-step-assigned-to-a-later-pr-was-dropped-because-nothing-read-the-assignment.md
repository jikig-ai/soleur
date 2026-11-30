---
title: A step assigned to a later PR was dropped because nothing read the assignment at its merge
date: 2026-11-30
category: workflow-patterns
module: ship
issue: 13206
tags: [cross-pr-obligation, runbook, ship, cloudflare-migration]
---

# Learning: a step assigned to a later PR was dropped because nothing read the assignment at its merge

## Problem

The Cloudflare account migration (#12931) moved the soleur.ai zone, so the `RULESET_ID` pinned in
`tests/scripts/lib/inngest-public-sdk-url-preflight.sh` had to change. The runbook and an issue comment both said PR2
"must re-pin" it. PR2 (#12958, 73 files) merged on 2026-11-28 without touching the file, and its body names neither
`RULESET_ID` nor the re-pin. It was noticed on 2026-11-30 by a manual check from another issue's session (#12742).

The miss failed closed: the preflight refused `[ruleset-id]`, so no host booted on a wrong answer. It would have surfaced
next at the dispatch itself, days from a hard deadline.

## Solution

#13190 re-pinned the id in the preflight and its test, and corrected the runbook. The new id was read live before the
commit and again from merged `main`.

## Key Insight

An obligation written in a runbook or an issue comment has no owner once the PR it names starts. The assignment sat
in the runbook and in a comment, and the PR edited that same runbook without doing the step. Three things made it look covered:

- The text named the PR by a placeholder ("PR2"), so searching for the real PR number found nothing.
- The B10 test stayed green. It asserts that the pin equals a literal in the same test and that the runbook **names** the
  re-pin step. A test that a step is documented is not a test that it was done.
- The PR had its own plan, for the tunnel half of the work, and `git grep RULESET_ID` finds nothing in that plan, its
  tasks or its decision file. What the PR was checked against never contained the step.

When a document hands work to a later PR, copy the line into that PR's plan or body on the day the PR opens, or file an
issue that the PR closes. At ship time, search the cited issues and touched runbooks for lines addressed to this PR.
#13206 proposes that check.

## Session Errors

1. **Cross-PR obligation dropped (#12958).** Recovery: flagged on #12931, fixed in #13190.
   **Prevention:** null guardrail; #13206 (a WARN list in `soleur:ship`).
2. **A live judge "pass" on 2026-11-19 was read against the legacy zone.** Recovery: corrected on #12742.
   **Prevention:** after a zone or account move, confirm which zone the credential reads before quoting a pass.
3. **The step 6 wait was attributed to `inngest-host`, although the ruling named only `inngest-host-replace`.**
   Recovery: runbook reworded in `727fbcee84` and the #12742 comment edited with a correction note.
   **Prevention:** quote a ruling's subject verbatim; anything added beyond it is stated as the author's own.
4. **The first version of the fix widened the parity test beyond the ruled file scope.** Recovery: removed before review ended.
   **Prevention:** diff the change against the ruling's file and assertion list before review.
5. **Messages to the owner session were held and one expired undelivered.** Recovery: every status went on #12931.
   **Prevention:** across sessions the issue comment is the record; a message is only a pointer to it.
6. **The overlap preflight reported a duplicate (exit 12) on an auto-generated commit title.** Recovery: CTO agent ruled
   `vehicle=this`. **Prevention:** #13139.
7. **One parity run had a 38 s setup-hook failure under host load, and one local suite hit its timeout.** Recovery: reruns
   and CI were green. **Prevention:** one-off under load; a run that ended on a timeout is not a result.
8. **A test selection preview and a capacity probe ran into their own timeouts.** Recovery: CI on the pushed head was the
   gate. **Prevention:** one-off under load.

Triage: item 1 recurring, filed (#13206). Item 6 recurring, already filed (#13139). Items 2 to 5 recurring habits,
recorded here. Items 7 and 8 one-off.

## Related

- #13190, #12931, #12742, #12958
- [A squash merge drops branch trailers](./2026-10-01-squash-merge-drops-branch-commit-trailers.md): the same shape, a
  fact kept where the consumer never reads it.
