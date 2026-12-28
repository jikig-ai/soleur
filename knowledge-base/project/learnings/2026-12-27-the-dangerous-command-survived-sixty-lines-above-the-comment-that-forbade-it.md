---
title: "The dangerous command survived 60 lines above the comment that forbade it"
date: 2026-12-27
category: workflow-issues
module: apps/web-platform/infra
tags: [review, runbook, luks, terraform, delete-protection, semgrep]
issue: 14762
pr: 14804
---

# Learning: the dangerous command survived 60 lines above the comment that forbade it

## Problem

PR #14804 locks the live git-data volume, which may hold the only copy of some users' repositories. The Terraform
change itself was small. Most of the late findings were in the prose around it:

- The runbook's break-glass steps for a future rotate produced a data-loss finding in two review rounds running.
- `git-data-luks.tf` told a leak responder to run `-replace=random_password.git_data_luks`, which overwrites the only
  passphrase that opens the volume. I added "do NOT do this" beside a different resource in the same file and left
  the original instruction in place. Two seats found it in the last round.

## Solution

- Cut the break-glass section to containment that works today plus the constraints a later procedure must meet. The
  procedure itself belongs to the PR that builds and tests it (#8571).
- Replaced the old instruction instead of contradicting it from a distance.

## Key Insight

- **When you forbid a command, grep the command, not the place you were editing.** A new warning does not cancel an
  older instruction. `git grep -n -- '-replace=random_password.git_data_luks'` finds every copy in one call.
- **A procedure nobody can run yet cannot be reviewed into correctness.** Each round fixed the steps and opened new
  gaps. Write constraints, not steps, until the route exists.
- **A per-PR plan covers the whole root; a merge applies only the `-target` list.** The PR's plan showed two creates
  and an extra update that the merge does not carry. Compare the plan with the list before telling the owner what a
  merge does.

## Session Errors

- **Reworded a sentence that a test pins** (`destructive and requires served_repos=0`). Recovery: the suite went red
  before the commit and the phrase was restored. **Prevention:** grep the tests for a message's words before rewording it.
- **Committed only after a grep of the suite results, and it caught that red.** The commit was guarded by
  `! grep -q 'rc=[1-9]'`. **Prevention:** keep that guard: a background run that ends with `echo all-done` exits 0
  even when a suite failed.
- **A test file grew past semgrep's 1,000,000-byte limit again.** Recovery: the shared list was factored out (985,766
  bytes). **Prevention:** already covered: `review-scan-gate.sh` refuses it, and `risk-tier-and-fix-rounds.md` says to
  check the size before a fix adds to a large test file.
- **Passed a 12-character sha with two wrong characters to the review recorder.** It refused. **Prevention:** derive
  shas with `git rev-parse`, never retype them.
- **Asked for the CTO ruling only after the review panel was done.** An infra diff needs it before the evidence
  comment. **Prevention:** spawn it with the first panel.
