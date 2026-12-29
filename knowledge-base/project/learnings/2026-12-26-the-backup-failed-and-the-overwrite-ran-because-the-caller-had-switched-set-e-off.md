---
title: "The backup failed and the overwrite ran, because the caller had switched `set -e` off"
date: 2026-12-26
category: logic-errors
module: git-worktree
tags:
  - bash
  - errexit
  - data-loss
  - test-order
  - review
related_pr: 14582
related_issue: 14551
---

# Learning: the backup failed and the overwrite ran, because the caller had switched `set -e` off

## Problem

`copy_env_files` in `worktree-manager.sh` backs up a changed `.env` and then writes the new one:

```bash
cp -- "$dest" "$backup"
cp -- "$source" "$dest"
```

The script starts with `set -euo pipefail`, so this looks safe. It is not. Every caller runs the function in a condition (`copy_env_files "$1" || return 1`, `if ! copy_env_files …`), and bash then ignores `set -e` in the whole function. On a full disk the backup fails, the next line replaces the user's file, and the script prints "Copied .env" and exits 0.

Two review rounds had already changed these lines to stop a second run from replacing the first backup. Neither asked what happens when the backup itself fails.

## Solution

- `cp -- "$dest" "$backup" || return 1`, and the same on the copy after it.
- A row that puts a `cp` first in `PATH` that fails for `*.backup*` only. It shows the loss before the fix.
- The backups hold the same secrets as the original, and a `.gitignore` that names `.env` does not match `.env.backup.1`. The script lists `.env*.backup*` in `info/exclude`.

## Key Insight

`set -e` belongs to the call, not to the function. A step that destroys something must test the step that saves it by itself: write `save || return`, also in a script with `set -e`. When you review a "back up, then replace" pair, make the backup fail.

## Session Errors

- **A unit suite failed at random (2 of 12 runs).** Its setup put a chain of symlinks into `.git/worktrees` and ran `git worktree add` afterwards, which reads that directory. Recovery: the chain is made last. **Prevention:** in a shared fixture, make broken state the last step, and run a new suite ten times before it is pushed.
- **I read the last eight lines of a parallel run and reported one failure of six.** **Prevention:** a runner prints a count and every line that is not `rc=0`, and the report quotes the count.
- **A restart of the computer removed the scratch folder in `/tmp`** with the review brief and the PR text. **Prevention:** keep what a later step needs in `/var/tmp` or in the spec directory.
- **The suites ran into their time limits at a load of 80 on 16 cores.** **Prevention:** a time-out (rc 124) under load is not a verdict; run those suites again alone.

## Tags

category: logic-errors
module: git-worktree
