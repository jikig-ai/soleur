---
title: A ref write must target the commit it checked and a checkout it proved
date: 2026-11-30
category: logic-errors
module: ship-local-merge-no-remote
tags: [git, worktree, ship, toctou, path-trust, review]
issues: ["ISSUE_PENDING (item 4)"]
---

# Learning: a ref write must target the commit it checked and a checkout it proved

## Problem

`local-merge-no-remote.sh` (ship's merge when a repository has no git remote) passed its own
mutation battery and a 180-assertion suite, then the review panel moved the wrong branch four ways:

- `git -C <path from git worktree list>` on a stale (prunable) entry whose directory survived:
  with no `.git` there, git walked UP to the enclosing repository and fast-forwarded whatever branch
  that had open. A re-cloned directory at the registered path was merged into instead of refused.
- The feature name came from `git symbolic-ref --short HEAD`, which returns `heads/<name>` when a
  tag `<name>` exists, so the write read a different branch from the one the checks had read.
- The fetch write named `refs/heads/<feature>`, so a commit added between the checks and the write
  rode along unreviewed.
- An inherited `GIT_NAMESPACE` re-pointed the source ref; only three `GIT_*` variables were unset,
  and only on one of the two write sites.

## Root cause

Every check ran against values (a SHA, a branch name, a registered path) that the write then
re-resolved by NAME. The checks and the write did not refer to the same object.

## Fix

- Write the SHA the checks used (`git fetch . <sha>:refs/heads/<default>`, `merge --ff-only <sha>`).
- Read full refs (`symbolic-ref HEAD`, strip `refs/heads/`), never `--short`.
- Before writing through `git -C <dir>`, prove `<dir>` is the target: its common dir, its toplevel
  and its HEAD must equal the expected values; refuse `prunable` and doubly checked-out entries.
- Unset `git rev-parse --local-env-vars` plus `GIT_NAMESPACE` once, at the top, for every call.

## Prevention

For any script that writes a git ref: list each value the write uses and say where it was resolved.
If it is re-resolved by name after the checks, the checks do not cover it. A mutation battery
built from the script's own branches cannot find this class: every mutant here kept the checks and
changed nothing about what the write re-reads. Fixtures that move the world between the check and
the write (stale entry, re-clone at the path, a same-named tag, a namespace) do.
