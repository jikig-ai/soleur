---
title: A pipe into a program that may exit unread is a random red
date: 2026-12-25
category: test-failures
module: plugins/soleur/test, .claude/hooks
tags: [flaky-test, sigpipe, pipefail, mktemp, random, git-fetch, stub, bash]
issue: 14391
pr: 14671
---

# Learning: a pipe into a program that may exit unread is a random red

## Problem

Three suites went red now and then in CI and passed on a second attempt of the same commit. Each had its own cause:

| Suite | Cause |
|---|---|
| `ci-webplat-mutations-skip` | the test piped rows into the classifier, which can answer without reading them |
| `sentry-alert-drift-workflow` | two case directories drew the same `$RANDOM` name |
| `operator-agent-runnable` | the script under test ran a real `git fetch`, and the network stalled |

## Solution

**The pipe.** If the writer starts late, the reader is already gone and the writer dies of SIGPIPE. `pipefail` then reports
141 in place of the reader's status. The known rule covers `producer | grep -q`. The same thing happens with any program
under test that has an early exit: a kill switch, a missing tool, an answer that needs no input.

```bash
# before: rc is 141 when printf is late
printf '%s' "$rows" | bash "$CLASSIFIER" "$event"
# after: the writer's status is not part of the result
bash "$CLASSIFIER" "$event" < <(printf '%s' "$rows" 2>/dev/null)
```

`<<<` also avoids the pipe, but it adds a newline. That hides a program that drops an unterminated last line.

To see the failure on every run, delay the writer: `{ sleep 0.3; printf '%s' "$rows"; } | …`.

**The name.** `$RANDOM` has 32,768 values, so two draws in one run are sometimes equal. Use `mktemp -d`. To confirm the
cause, replace each draw with the same number: the case that failed in CI must fail again.

**The network.** The stub world replaced every vendor command except `git`. It now has a `git` that refuses by default: a
fetch does nothing, the read commands the scripts need reach the real one, and everything else is logged as a change.

## Key Insight

Search for a cause by its shape and not by the spelling of the first case. The first fix commit changed three suites with
this pipe, the second added two, the third five, and the fourth one more plus two with a weaker form. The question that
finds them all at once is: which program under test can exit before it reads, and who feeds it through a pipe while its
status counts?

Random reds can be found before they hurt. A red leg on a commit where the same leg also passed is a flake. Reading two
weeks of `pull_request` runs that way (1,307 runs, 120 red legs) gave these three suites.

## Session Errors

1. **The sibling search was too narrow three times.** Recovery: the review seats found most of the rest. **Prevention:** the
   question above, now a bullet in `work-test-harness-sharp-edges.md`.
2. **`operator-agent-runnable` was red in the pre-push lane and green when run alone.** The lane sets `GIT_CONFIG_GLOBAL`,
   and one driven script refuses to run with it. Recovery: the suite drops the variable. **Prevention:** run the lane before
   the last review step, because it has its own environment.
3. **A commit message called a state directory a mirror, and named a reuse that could not happen.** Recovery: corrected in the
   PR text. **Prevention:** read the lines that a message describes before the commit.
4. **A review brief carried the range and file list of the round before.** Recovery: corrected before the spawn.
   **Prevention:** build the brief from the current head.
5. **The local affected run was started before two commits that were already planned.** Recovery: stopped it, to start again
   on the final head. **Prevention:** ship's rule to batch every foreseeable commit before that run.
6. **A `kill` on the run's process group left the runner alive,** because `timeout` puts it in a group of its own. Recovery:
   a TERM to the `timeout` process. **Prevention:** list the children after a stop.
7. **A comment line that a fix added moved a line that another test names by number.** `boundary-prefix.test.sh` exempts single
   lines as `<file>:<line>`, so it failed on every run. The review seats and the single suites did not show it. Recovery: the
   entry now names line 870. **Prevention:** after a line is added to or removed from a file, search the tests for
   `<file name>:<number>`.

## Related

- [A pipe tail swapped for a command substitution aborts mute](../2026-10-08-a-pipe-tail-swapped-for-a-command-substitution-aborts-mute-and-the-green-suite-ran-on-a-newer-toolchain-than-ci.md)
- [A generated input, an extraction window and a RANDOM variable](2026-10-20-generated-input-oracle-extraction-window-and-bash-random-outvar.md)
- #14391, #14672

## Tags

category: test-failures
module: plugins/soleur/test, .claude/hooks
