---
title: A ready guard run from the plugin root scanned the main checkout
module: ship ready path
date: 2026-12-11
problem_type: workflow_issue
component: tooling
symptoms:
  - "fixture-relative-assert.test.sh passed 63/63 before ready, then the ratchet lane went RED on the same head (seconds=455)"
  - "a required CI shard went red after ready on the PR's own .github/workflows/ edits, which no local gate had selected"
  - "a lane member killed at its timeout on a host at load 21-85 on 16 cores was reported as a branch defect"
root_cause: config_error
resolution_type: tooling_addition
severity: medium
tags: [ship, ready, plugin-root, ratchet-lane, worktree, workflow-consumers, timeout, false-pass]
issue: 13762
pr: 13884
---

# Learning: a ready guard run from the plugin root scanned the main checkout

## Problem

Before `gh pr ready` on PR #13884 (keyward slice B, #13762), ship ran the repo-wide guards in
`plugins/soleur/skills/ship/references/ready-run-wait.md`. Three of them were written as
`${CLAUDE_PLUGIN_ROOT}/test/...` and `${CLAUDE_PLUGIN_ROOT}/scripts/lint-ratchet.py`. The skill loader
sets the plugin root to the main checkout's `plugins/soleur`, and each of those suites derives its
repository root from its own path. They scanned main, not the PR, and printed 63/63 PASS. The ratchet
lane, which runs from the worktree, then went RED on the same head (`seconds=455`), and the session
had to add a corrective baseline commit (`c7ab39d9c4` on the PR branch; the PR squash-merged as
`cf166524f6`, so cite the PR beside the commit).

Two neighbours showed up in the same run:

1. The PR edited workflows under `.github/workflows/`. Nothing local selected the suites that parse
   those files, and the shards `test-scripts (2/12)` and `(10/12)` went red after ready.
2. A conditional lane member timed out at load 21-85 on 16 cores. The verdict block called it a
   branch defect ("fix it on the branch"), and the agent had to grep the lane for its override
   variables before it could re-run with longer bounds.

## Root cause

A PASS is only evidence about the tree the check read. `${CLAUDE_PLUGIN_ROOT}` names where the
plugin's own scripts live; it says nothing about which checkout a repository suite should verify.
Pointing a self-locating suite at the plugin root makes it verify the plugin root's checkout. The
obvious "fix" of repointing the plugin root at the worktree is the forbidden direction (ADR-179):
it would let a checked-out branch supply plugin scripts.

## Fix (this PR)

- `scripts/ready-repo-scanning-guards.sh` runs the three suites from the checkout it lives in, by
  CI's own relative argv, and prints `tree=<top>` so the receipt names the tree it scanned. The ready
  doc calls it by its path under `git rev-parse --show-toplevel`; the `ready-repo-guards` fence rows in
  `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` pin the anchoring, the argv parity with CI
  and the lane, and run it under a decoy plugin root.
- The lane's `workflow-consumers` member runs the suites that read a changed workflow
  (`scripts/workflow-consumer-suites.sh` and its census registry `scripts/workflow-consumer-census.tsv`).
- The lane reports a member killed at its timeout while load exceeded the core count as
  `verdict=UNMEASURED` (exit 3), never as a branch defect; the ready verdict block names the single
  retry with its three override variables.

## Key insight

A PASS is only evidence about the tree the check read. Make every guard print the tree it scanned,
and run a self-locating suite from the checkout under test, never from wherever the plugin lives.

## Prevention

- Wrapper plus fence rows: a re-anchoring at the plugin root, or argv drift from CI or the lane,
  turns `ready-ratchet-lane-fence.test.sh` red.
- `workflow-consumers` lane member: a workflow edit runs its consumers before ready.
- `UNMEASURED` lane verdict: a load-killed member is a retry, not a branch fix.
