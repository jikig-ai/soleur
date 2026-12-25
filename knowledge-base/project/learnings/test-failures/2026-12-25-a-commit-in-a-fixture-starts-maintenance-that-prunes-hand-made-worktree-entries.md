---
title: A commit in a fixture starts maintenance that prunes hand-made worktree entries
date: 2026-12-25
category: test-failures
module: tests/scripts
tags: [flaky-test, git, maintenance, worktree, race, bash]
issue: 14252
---

# Learning: a commit in a fixture starts maintenance that prunes hand-made worktree entries

## Problem

`tests/scripts/test-tmp-purge.sh` went red once in CI with 17 of 112 cases (run 51725813784, one suite at a time). The test
commits in a scratch repository and then creates an empty `.git/worktrees/phantom`, which stands for a stale entry. The purge
answered `unverifiable` in place of `unregistered`, and every later case that uses the entry failed too.

## Solution

`git commit` starts `git maintenance run --auto --quiet --detach`. That child prunes a worktree entry with no `gitdir` file.
It normally looks before the test creates the entry. When it starts late, it looks afterwards and removes the entry.

```bash
git init -q "$repo" && git -C "$repo" config maintenance.auto false && git -C "$repo" config gc.auto 0
# only now the first commit
```

Set it in the repository and before the first commit: it then covers every later commit and every worktree. After the first
commit is too late.

To see the failure on every run, delay only that child. Make a directory with links to everything in the real `git-core`
except `git`, and write a `git` wrapper there: it returns at once for `maintenance run` and starts the real command in the
background 20 ms later. (Writing over a link named `git` would overwrite the real program.) Export `GIT_EXEC_PATH` in a copy
of the test, after its `git_fixture_env` call, which clears inherited `GIT_*` variables. A `sleep` in the foreground only makes the commit slower and shows nothing. The old test then failed the same
17 cases as CI, 5 of 5 times. The fixed one passed 5 of 5.

## Key Insight

A race has two sides, and a wait only widens it on the right one. A `sleep` after the entry was created changed nothing (8 of
8 green), because the child had already looked. Forty runs on one busy core, stopped after the first case that uses the
entry, also stayed green. Delay the step that has to come late, and compare the names of the failing cases with the CI log.

This is not the only suite where that child matters. `scripts/markdown-lint.test.sh` had the race
through `cp -a` of a `.git` (see the comment there). Two more suites
compare the files in `.git/objects`, where the child puts a lock file for a moment: `git-fixture-containment.test.sh` and
`watch-brand-hex-triggers-11177.test.sh`. Nobody saw them fail, but a model of their steps did, so they have the setting now.

## Session Errors

1. **The cause was posted on #14252 before it was shown in the suite.** A loop outside the suite lost the entry in many
   tries, but the suite itself did not fail that way. Recovery: the delayed child reproduced the exact CI failure, and the
   comment was corrected. **Prevention:** post a cause only after the real test fails with the same case names.
2. **`worktree-manager.sh create`, run from inside a worktree, nested the new one under it.** Recovery: `git worktree move`.
   **Prevention:** call it from the main checkout.

## Related

- [A timed test is only stable when the clock it compares against is its own](2026-12-25-a-timed-test-is-only-stable-when-the-clock-it-compares-against-is-its-own.md)
- #14252, #14663

## Tags

category: test-failures
module: tests/scripts
