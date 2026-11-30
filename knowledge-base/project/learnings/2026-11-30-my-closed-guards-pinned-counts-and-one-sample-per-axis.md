---
title: My "closed" guards pinned counts and one sample per axis, so each fix round found the next spelling
date: 2026-11-30
category: test-failures
module: tests/scripts
tags: [review, fix-round, gate-text, closed-set, env-i, sigpipe, path-freeze]
issue: 12942
pr: 13189
---

# Learning: my "closed" guards pinned counts and one sample per axis

## Problem

The dispatch tie for the bastion (#12942) added a confirm check to two reusable workflows and rows that claimed to
"close" their shape. Eight review seats and one fix round found no bypass of the check itself, but many of the rows
could not see the thing they named:

- a set of `(step, subcommand)` counts let an `::error::` sentence be traded for a real `apply`;
- "the validate body reads nothing else" was a denylist that missed `CI`; the harness runs under `env -i`, so an early exit on
  any variable set only on a real run kept every executed row green;
- rows for SHA, attempt and token each sampled one point of their axis (attempt 2, not 3 or 10; a wrong last character, not a wrong middle);
- an allowed summary line had no row in the opposite direction (a failed rehearsal was never shown to be refused the value);
- a caller check matched one YAML spelling of `uses:`.

## Solution

- Gate text is pinned whole: both validate bodies equal a literal, line for line.
- Every create line that spells a reviewed word equals a literal list; counting sites was dropped.
- Each behavior row got its opposite-direction partner and more than one point per axis.
- The caller row counts any uncommented line that names the callee.

## Key Insight

Two questions catch this before a panel does: "what else could this count, denylist or substring accept?" and "which
variable does my harness never set?". If the guarded text is a gate, skip both and pin the whole body first; the second
round always converges there.

A second one: a new mention of a file can trip censuses that reference nothing in the diff. Naming one workflow in a suite
added a `grep-q-pipe-guard` triple; naming `.test.sh` in a workflow required two orphan-lint registrations, one of them
on a frozen path. The first suite does not run on a draft PR, so run both locally after adding any cross-file mention.

## Session Errors

1. **`cat a b | grep -q` under pipefail in a negated check** - SIGPIPE turned a real match into OK (44 of 3000 runs).
   Recovery: file operands. **Prevention:** `.claude/hooks/grep-q-pipe-guard.test.sh` covers it; run it before pushing a suite edit.
2. **The orphan-suite lint required an edit on a frozen path after the freeze gate had been ticked** - Recovery: CTO ruling K, merge held.
   **Prevention:** run `scripts/lint-orphan-test-suites.sh` in the plan phase when a workflow gains a `.test.sh` mention.
3. **A `nohup bash -c` background launcher was blocked by the commit hook, and the edits in the same call silently did not land** -
   Recovery: re-checked the tree and redid it. **Prevention:** never put a background launcher in the same call as edits.
4. **The harness reset the working directory to the main checkout after a compaction, so an edit script and a suite ran in the wrong tree** -
   Recovery: the script's exact-count assertion failed before writing; the run was stopped. **Prevention:** start each call with
   `cd <worktree> &&` after a compaction, and keep the assert-once edit form.
5. **A runbook bullet copied a ruling's operational claim that was false** (a push apply "would HALT on `host_creates`"; the push
   apply never targets the bastion). Recovery: deleted. **Prevention:** falsify each causal sentence of a ruling before writing it into a runbook.
6. **`timeout 115` runs and an AC5 batch were killed under host load (load average up to 91)** - Recovery: background runs with an `RC=` line.
   **Prevention:** run suites over 60 s in the background.
7. **A coverage figure carried an impossible end time (16:00Z in a commit made at 15:37Z)** - Recovery: corrected in the ADR and on
   #12867. **Prevention:** print `date -u` in the command that measures.
8. **A local `cd` into the plugin directory moved the session's working directory off the worktree** - Recovery: cd back.
   **Prevention:** use absolute paths, not `cd`, to read plugin files.
