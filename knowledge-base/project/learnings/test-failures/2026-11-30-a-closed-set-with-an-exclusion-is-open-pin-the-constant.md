---
title: A closed set with an exclusion is open. Pin the constant
date: 2026-11-30
category: test-failures
module: followthroughs
tags: [byte-pin, closed-set, mutation-testing, grep-binary, locale, review-fix-round]
related:
  - workflow-issues/2026-11-30-the-fix-was-on-main-and-my-session-ran-the-copy-from-before-it.md
  - workflow-patterns/2026-11-29-a-wait-loop-must-read-the-verdict-the-failure-scan-already-has.md
---

# Learning: a closed set with an exclusion is open, pin the constant

PR #13211 (Ref #13198). The subject is a follow-through probe that prints one fixed message and exits 5, always.

## Problem

The suite had to prove "never exits 0 or 1, whatever the date, the environment or the files". It took three versions:

1. **Sample the output.** Grep the message for tokens, run it in a few environments. A branch not taken in those
   environments passes, and a reversed sentence that still holds the tokens passes.
2. **Compare the code with a closed set, message lines excluded.** The filter dropped every line shaped like a
   single-quoted literal, wherever it stood. A quoted word in command position is a command, so `'eval' \` followed by a
   quoted `exit 0` test was dropped before the comparison: suite green, probe exits 0. Four of the five re-review seats found it
   independently. The header said "no date, environment, file or network branch fits".
3. **Pin line 1 and everything from `set -uo pipefail` on, byte for byte,** with only comments and blank lines between.
   One check replaced the code set, 13 wording fragments and their mutants.

The third version still had a hole: without `-a`, GNU grep treats the header as binary once a selected line holds an
invalid byte in a UTF-8 locale, prints nothing, and a header command with such a byte passed. Under `LC_ALL=C` it was red.

## Solution

When the subject is a constant, compare it whole (`cmp`) instead of describing what it must not contain. Any exclusion in
a closed-set check needs its own mutant: an excluded line moved to where it does something. Read the text with
`LC_ALL=C grep -a` so the verdict does not depend on the locale.

## Key Insight

An exclusion matches by shape, and shape does not say what a line does. The sentence in the suite's header was the claim to
attack first: each "no X fits" names a mutant.

## Session Errors

1. **The first gate run was refused (rc 4) because `node_modules` was absent, and `npm ci` was killed once (rc 137).**
   Recovery: a second install, then reruns. **Prevention:** check the toolchain before queuing a gate. One-off.
2. **A killed gate left an untracked probe script in the worktree.** Recovery: removed. **Prevention:** run `git status`
   after every kill. One-off.
3. **The review scan gate timed out on `scripts/test-all.sh` for over an hour, on more than 35 tries.** Recovery: one
   run inside a user scope with a high CPU weight
   (`systemd-run --user --scope -p CPUWeight=10000 …`) returned `ok` at load 63. **Prevention:** raise the weight of the one
   process before waiting for a quiet host. Same class as #13222 (open).
4. **A suite comment claimed more than the check held, twice.** Recovery: the byte pin. **Prevention:** above.
5. **A path literal in the message tripped the knowledge-base consumer ratchet.** Recovery: reworded. **Prevention:** run
   `scripts/test-affected-kb-consumers.test.sh` when a new script names a `knowledge-base/` path. Recurring, covered by
   that suite.
6. **`gh` commands ran unchained from a directory outside any repository.** The read failed and the write that followed
   failed only because it could not resolve a repository either. Recovery: rerun chained with `&&`. **Prevention:** chain a
   read, a transform and a write in one `&&` list. One-off.
7. **A commit was refused by the secret hook because the same call held a `bash -c` with an expansion.** Recovery: the
   commit in its own call. **Prevention:** commit alone in a call with a literal path. Covered by the hook.
8. **The local gate was started and stopped three times,** twice because a finding landed after it was queued, then because
   the owner chose CI. Recovery: CI is the gate. **Prevention:** queue it after the last seat reports. Also ask
   for the CI choice before queuing behind another session's run. Recurring, covered by `gate-or-skip.sh`.
9. **The review floor failed on a present trailer because the fix-round trailer was the newest commit.** Recovery: emit
   the full trailer last. **Prevention:** #13202 (open).
10. **The seat-liveness sweep reported all seven returned seats as crashed.** Recovery: swept again with `--exited true
    --exit-code 0 --floor-passed true` from the seats' own reports. **Prevention:** record each seat's exit when its report
    arrives. One-off.
11. **`lint-orphan-test-suites.sh` (rc 124) and `rule-metrics-aggregate.sh` (rc 124) hit my timeouts under load.** Neither is a
    result. Recovery: left to CI; the partial metrics file was removed. **Prevention:** none beyond reporting them as no
    result. One-off.

## Tags

category: test-failures
module: followthroughs
