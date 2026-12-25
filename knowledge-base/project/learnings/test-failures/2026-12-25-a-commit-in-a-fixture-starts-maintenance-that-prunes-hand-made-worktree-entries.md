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

The setting belongs in the repository and not in the environment, because this test runs the purge under `env -i`.

To see the failure on every run, delay only that child: point `GIT_EXEC_PATH` at a directory of links to the real
`git-core`, with a `git` wrapper that sleeps 20 ms before `maintenance run`. The old test then failed the same 17 cases as
CI, 5 of 5 times. The fixed one passed 5 of 5.

## Key Insight

A race has two sides, and a wait only widens it on the right one. A `sleep` after the entry was created changed nothing (8 of
8 green), because the child had already looked. Forty runs on one busy core also stayed green. Delay the step that has to
come late, and compare the names of the failing cases with the CI log.

This is the second suite with this race. `scripts/markdown-lint.test.sh` had it through `cp -a` of a `.git`.

## Session Errors

1. **The cause was posted on #14252 before it was shown in the suite.** A loop outside the suite lost the entry in 82 of 200
   tries, but the suite itself did not fail that way. Recovery: the delayed child reproduced the exact CI failure, and the
   comment was corrected. **Prevention:** post a cause only after the real test fails with the same case names.
2. **`worktree-manager.sh create`, run from inside a worktree, nested the new one under it.** Recovery: `git worktree move`.
   **Prevention:** call it from the main checkout.

## Related

- [The sentence I wrote to prevent the close is what assigned it](../2026-09-17-the-sentence-i-wrote-to-prevent-the-close-is-what-assigned-it.md)
- [A timed test is only stable when the clock it compares against is its own](2026-12-25-a-timed-test-is-only-stable-when-the-clock-it-compares-against-is-its-own.md)
- #14252, #14663

## Tags

category: test-failures
module: tests/scripts
