---
title: "My review fix broke the SKILL.md byte ceiling, and two PRs raised one baseline"
date: 2026-12-22
category: workflow-issues
module: review, ship, postmerge
pr: 14495
issue: 12867
tags: [review-fix-round, lint-skill-body-budget, merge-queue, baseline-constant, arm-check, postmerge]
---

# Learning: what a fix round's last mile costs

## Problem

PR #14495 (epic #12867 PR 2) was review-clean and CI-green, then took three more merge attempts:

1. A fix-round finding (AN-1) asked for a clause in `plugins/soleur/skills/review/SKILL.md`. The
   clause was correct and 268 bytes long. `guards-ruleset` (`scripts/lint-skill-body-budget.py`)
   refused it 143 bytes over the ceiling, after the push and after auto-merge was armed. Recovery:
   disarm, trim to 94 bytes, an escalation round (one seat), new evidence, re-arm.
2. The merge queue dequeued the PR with `merge_conflict`: #14442 had landed its own
   `BASELINE_DECLARED_PROBES` 122 -> 123 in `plugins/soleur/test/preflight-discoverability-test.test.ts`
   while this PR carried the same 122 -> 123 for a different plan.
3. The pre-merge hook merged `origin/main` and pushed inside the arm call, so
   `gh pr merge --match-head-commit` failed on the old head.

## Solution

- Re-run `scripts/pre-push-ratchet-lane.sh` after every fix-round commit, before its push. The lane
  carries the `skill-body-budget` lint at the merge-base anchor CI uses. Nothing else runs it locally:
  this checkout's `core.hooksPath` hook runs only gitleaks (CTO ruling, 2026-12-05), so lefthook's
  `skill-body-budget-lint` never fires, and ship requires the lane only before ready, so a fix round
  after ready is pushed without it.
  Put the long form of a SKILL.md addition in the skill's `references/` file and keep a short pointer.
- A baseline constant raised by two PRs is resolved by recomputing the value the test measures, keeping
  both justification comments, and re-running that test (179 pass). Here that was 124, the sum, only
  because each PR added a different plan. Same lesson as
  `knowledge-base/project/learnings/2026-10-12-resume-after-plugin-load-failure-merge-conflict-on-shared-baseline-literal.md`.
- When the arm call fails on a head mismatch right after a hook sync, re-run the arm check: a clean
  main-sync merge has no first-parent non-merge commit, so the existing evidence still covers it. A
  merge that resolved a conflict by hand is not covered (`review-evidence-comment.md` "Not covered",
  #13951): review the resolution before arming.

## Key Insight

A review fix is a change like any other and meets the same gates; the cheapest gate to forget is the
one the fix's own file is measured by, and the local net that runs it has to be re-run after the
fix. A counter every PR in a class bumps collides when two PRs bump it with different justifications;
recompute it from what the test measures rather than picking one side.

## Session Errors

1. **Ratchet lane timed out twice on jump-flip-preflight.** Recovery: CTO option A moved it to `want_scripts_heavy`. **Prevention:** a suite over ~5 min belongs in the heavy group at registration.
2. **Ratchet lane MERGE_CONFLICT.** Recovery: merged origin/main and resolved `suite-durations-heavy.tsv`. **Prevention:** sync main before the lane.
3. **tsc OOM.** Recovery: `NODE_OPTIONS=--max-old-space-size=6144`. **Prevention:** use that heap for repo-wide tsc.
4. **`gh issue create` refused.** Recovery: added `--milestone "Post-MVP / Later" --label meta/machinery`. **Prevention:** already hook-enforced.
5. **Arm check refused `evidence=none`.** Recovery: a fix-round review and a machine-readable Review-Evidence comment. **Prevention:** post evidence from the template, never prose.
6. **Stray `cd` into the plugin directory.** Recovery: returned to the worktree. **Prevention:** absolute paths only.
7. **Scan-gate rc masked by `| tail`.** Recovery: re-ran capturing rc. **Prevention:** capture `${PIPESTATUS[0]}`.
8. **seats-token `seat-in-both`.** Recovery: only seats new to the fix round go in `--fix-round-seats`. **Prevention:** read the script's GENERATE contract.
9. **Pre-merge hook moved the head inside the arm call.** See Problem 3. **Prevention:** the arm check is the arbiter.
10. **SKILL.md byte ceiling broken by a review fix, found only in CI.** See Problem 1. **Prevention:** re-run the ratchet lane after each fix-round commit (bullet in `review/references/risk-tier-and-fix-rounds.md`, this PR).
11. **Disarm chained with other commands was refused.** Recovery: ran `gh pr merge 14495 --disable-auto` alone. **Prevention:** hook-enforced.
12. **Evidence post refused while commits were unpushed.** Recovery: pushed first. **Prevention:** hook-enforced.
13. **Merge queue dequeued on a concurrent baseline raise.** See Problem 2. **Prevention:** re-check `origin/main`'s constant right before arming.
14. **Staged-scope selection ran past 300 s and selected 405 suites for comment-only runner edits.** Recovery: proved the diff comment-only (`bash -n` plus a non-comment diff filter) and left the battery to CI. **Prevention:** by design (runner edits are edges); disclose it.
15. **semgrep-sast seat wrote no findings file.** Its agent file says findings go in the reply only, which contradicts the r13707 brief contract. Recovery: took its findings from the reply. **Prevention:** reconcile the agent file with the seat-brief reply contract (proposal).
16. **Hook blocked `gh` in the merged branch's worktree.** Recovery: postmerge from a detached worktree of origin/main. **Prevention:** hook-enforced; postmerge already says to run from the repo root.
17. **Postmerge run monitor never drained.** Scheduled workflows keep attaching to main's head sha. Recovery: watched `deploy-arm.sh find` instead. **Prevention:** drain on the merge's push-triggered runs, not every run at the sha.

## Tags

category: workflow-issues
module: review, ship, postmerge
