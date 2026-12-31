---
title: My mutation row expected the runner's exit code and the pipe reported grep's
date: 2026-12-31
category: test-failures
module: plugins/soleur/test/scripts-shard-totality.test.sh
issue: 14955
pr: 15085
tags: [bash, pipefail, pipestatus, mutation-testing, ci, sharding, review, awk]
---

# Learning: my mutation row expected the runner's exit code, and the pipe reported grep's

## Problem

The change from 12 light and 3 heavy test legs to 13 and 2 needed a new fixture for row M9 of the shard battery. The row puts all heavy suites on leg 1. The runner then refuses leg 2
with exit 2, and the row expected the guard to print `exited 2`.

The guard reads the runner through a pipe: runner, then `grep`, then `cut`. A refused leg prints no suites, so `grep` finds nothing and returns 1. Under `pipefail` the last non-zero
status wins, so the guard printed `exited 1`. The row could never pass.

The plan, a ruling and the implementation all named `exited 2`. Everyone had read the runner's code, and nobody had run the row. The battery is heavy, so it was left to CI, and that
job is skipped while the PR is a draft and is not a required check. One reviewer ran the guard on the fixture and found it.

## Solution

- `enumerate_leg` copies `PIPESTATUS` directly after the pipe and returns the first non-zero status, the runner's first.
- The expected text became `enumerate child exited 2 — a dead child`, which only the checks of the declared legs print. The shorter text also matched another loop.
- The one row was run in the real battery with `--rows 23-23`. A second run with the runner's refusal deleted printed `exited 1`, so the row fails when it should.

## Key Insight

The expected text of a mutation row is a claim about what the whole pipe prints, not about what one command in it returns. Reading the command cannot confirm it. Run the one row before
the commit, also when the full battery is too heavy: a battery that calls `rows_parse_args` takes `--rows A-A`, where A is the row's position (M9 is 23). A battery without it may run in full.

A guard that reports a child's status through a pipe must say whose status it is. With `pipefail`, a `grep` that finds nothing hides the reason why there was nothing to find.

## Session Errors

1. **Row M9 expected a text the guard could not print.** Recovery: `PIPESTATUS`, runner first. **Prevention:** run each new or changed battery row alone (`--rows A-A`, where the battery calls `rows_parse_args`) before the commit;
   routed to `work-test-harness-sharp-edges.md`. A check exists already (the `shard-totality-mutations` job), but it is skipped on a draft PR.
2. **Leg counts in prose went stale in six more places** (an ADR, two probes, a docstring, a label, a skill). Recovery: the count was removed where it carried nothing. **Prevention:**
   write "the heavy legs", not "the three heavy legs"; no check reads such sentences.
3. **My list of changed lines missed 4 of 21.** The `awk` loop began at `substr(...)`, which is text, so `"96" < "100"` was false and the loop did not run. A reviewer rebuilt the list
   and the result (no scan finding on a changed line) held. **Prevention:** add 0 to a number cut out of text (`s = substr(x, 2) + 0`), and compare the length of the list with
   `git diff --numstat`.
4. **A relative path in `SOLEUR_SHARD_MANIFEST_HEAVY` gave exit 2 on both legs**, the same code as the refusal under test. Recovery: absolute path. **Prevention:** read the message, not
   only the code, and run the healthy leg beside the broken one.
5. **The commit hook refused a command that made no commit**, because a script came in through a heredoc and its text held the word. Recovery: the script went into a file.
   **Prevention:** write scripts with the Write tool; the hook refuses on purpose when it cannot tell.
6. **A sandbox copy had no `.git`,** so the battery did not start. Recovery: `soleur-sandbox.sh git "$SBX" -- init -q`, then one commit. **Prevention:** one-off; the script has the verb.
7. **Forwarded from planning:** `ci-push-dedupe.test.sh` hit a time limit locally and gave no verdict. **Prevention:** none here; heavy suites are decided by CI, and no verdict is not a pass.

## Related

- `knowledge-base/project/learnings/test-failures/2026-10-14-a-mutation-row-is-vacuous-until-a-fixture-distinguishes-the-mutant.md`
- Older gaps in the shard guards, found in the same review: #15088
