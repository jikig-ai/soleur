---
title: "The go was pinned to a head the merge hook then moved, and a lint I could have run first cost a full CI run"
date: 2026-12-28
category: workflow-issues
module: ship / pre-merge hook
problem_type: workflow_issue
component: process
severity: medium
tags: [merge-hold, operator-holds, pre-merge-rebase, match-head-commit, lint-shell-capture-exit, draft-light]
symptoms:
  - "the owner's go names a head SHA that is no longer the PR head when the merge runs"
  - "first full CI run after ready fails on lint-shell-capture-exit-live"
root_cause: "the hold was not on record when the go was asked for, so the pre-merge hook synced the branch with main; and the draft-light checks do not run the script-lint suite"
synced_to: []
---

# Record the merge hold before asking for a go, and run the capture-exit lint before ready

Both happened on PR #14804 (the git-data volume protection, merged 2026-12-28).

## 1. The hold comes before the question

`.claude/hooks/pre-merge-rebase.sh` merges `origin/main` into the branch before it lets a `gh pr merge` run. It skips that
sync in one case: a hold is recorded for the branch and the owner's latest message is a valid go for the exact command
(`_SH_PASSED`). With no hold on record there is no go to match, so the hook syncs, the head moves, and a command pinned
with `--match-head-commit <sha>` no longer names the PR head. The owner has to be asked a second time.

**Do this:** as soon as a merge is known to need the owner's go, run
`bash plugins/soleur/scripts/lib/session-state.sh record_hold <branch> "<one line of hold text>"`, and confirm it with `read_hold <branch>`. Only
then merge main, settle the final head, and show the pinned command.

The same hold also blocks `gh pr ready`, so the block shown to the owner has to cover every held step.

## 2. The lint comes before ready

The first full CI run of #14804 failed `lint-shell-capture-exit-live` (S1) on two `grep -c` captures in test row T69d:
`grep -c` exits 1 on a zero count, so the row could end without its own message (fixed in `0c2661db82`). While a PR is a
draft, `CI_DRAFT_LIGHT` skips the heavy suite families, so this only shows once the PR is ready, when auto-merge may
already be armed.

**Do this:** on any diff that touches a `.sh` file, run `python3 scripts/lint-shell-capture-exit.py` before marking the PR
ready. It scans the whole repository; it took about 3 minutes on a busy machine.
