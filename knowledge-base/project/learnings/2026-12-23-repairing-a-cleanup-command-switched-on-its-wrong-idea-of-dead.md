---
title: "Repairing a cleanup command switched on its wrong idea of dead"
date: 2026-12-23
category: logic-errors
module: git-worktree
tags:
  - hosted-sandbox
  - empty-proc
  - process-substitution
  - liveness
  - test-isolation
related_pr: 14610
related_issue: 14608
---

# Learning: Repairing a cleanup command switched on its wrong idea of dead

## Problem

Hosted sessions run in a sandbox with an empty `/proc`. `/dev/fd` leads nowhere there, so bash process substitution
fails with `/dev/fd/63: No such file or directory`. Since #14575, `worktree-manager.sh` stopped at its first
`< <(...)`, and no hosted session could create a worktree.

The first fix replaced the construct and every command ran again. The review then showed what the crash had been
hiding: with an empty `/proc` the cleanup commands saw no process at all, took every owner for dead, and deleted
task output and run directories of live sessions.

## Solution

- `_read_output ARRAY DELIM cmd…` reads a command through a pipe into an array, with `lastpipe`, and returns the
  command's exit status. It needs neither `/dev/fd` nor a temporary file. The first version used a temporary file
  and failed on a full `/tmp`, which is when cleanup is needed most.
- The classifier asks first whether `/proc` lists any process. If not, everything counts as in use. The same answer
  holds when `/dev/fd` is missing or `pgrep` did not run.

## Key Insight

"No process found" has two causes: the owner is gone, or this shell cannot see processes. Code that deletes must
tell them apart before it reads the absence as death. And a repair that lets a stopped command run again also
switches on everything after the point where it used to stop. Review that part as new code.

## Session Errors

1. **The first fix let cleanup delete live sessions' files.** Recovery: liveness check on `/proc`, `/dev/fd` and
   `pgrep`. **Prevention:** after repairing a command that died early, list what now runs for the first time in
   that environment, and test the destructive parts there.
2. **The new suite swept the machine's real `/tmp` and `/var/tmp`.** Recovery: the suite sets its own
   `SOLEUR_SWEEP_BASES`, `SOLEUR_SANDBOX_TMP_ROOT` and `XDG_STATE_HOME`. **Prevention:** a suite that runs a cleanup
   command gets private roots before its first run.
3. **A row that could not fail.** "Keeps a live process's run directory" used a name with a four-character suffix.
   The sweep only owns names with eight or more, so it never looked at it. Recovery: a longer suffix.
   **Prevention:** give every "is kept" row a twin that is removed and differs only in the property under test.
4. **The first fix needed a temporary directory.** Recovery: pipe and array. **Prevention:** a cleanup tool must
   work on a full disk.
5. **Two older suites had a fake `/proc` with no process in it.** Recovery: one entry for pid 1. **Prevention:** a
   fake `/proc` lists at least one process, unless the empty one is the case under test.
6. **A bare `exec {fd}>file 2>/dev/null` silenced the script's error output for the rest of the run.** Recovery:
   braces around it. **Prevention:** a row in the suite finds the bare form.

## Tags

category: logic-errors
module: git-worktree
