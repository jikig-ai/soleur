---
title: Syncing main by merge turned the rename guard red, and two ticked plan items went stale after review
date: 2026-12-07
category: workflow-issues
module: ship / review / secret-guards
tags: [rename-guard, merge-commit, rebase, acceptance-criteria, encryption-posture]
pr: 13621
issues: [8620, 6897, 8348]
---

# Learning: syncing main by merge turned the rename guard red, and two ticked plan items went stale after review

## Problem

PR #13621 renews the encryption-posture ledger exceptions. Two things went wrong late in the PR.

1. **A merge commit turned a required check red.** After fix round 1, I synced the branch with `git merge origin/main`. The required `secret-guards` check then failed at `rename-guard.sh`. The guard scans every commit with `--diff-merges=first-parent`, so the merge commit's diff carried two files main had added under allowlisted `references/` paths since the branch point, which the guard's 5% copy detection reads as copies (`one-shot/SKILL.md` → `references/collision-gate.md`, `postmerge/SKILL.md` → `references/deploy-watch-and-feature-tweet.md`). The PR itself renamed nothing at that point (its only renames came later, in the archive commit, and the guard exempts them). The verification seat found this by reading `gh pr checks`; my local runs had all passed.
2. **Two plan items went stale.** Plan AC11 ("no `.github/` path in the diff") was ticked during work. The review later added a comment-only edit under `.github/actions/`, and nobody re-ran AC11. The plan's Review Revisions section also still said "185 cases" after fix round 1 had raised the count to 196.

## Solution

- I reset to the last fix commit and rebased onto `origin/main`. `git diff pre-rebase HEAD --quiet` returned 0, so the tree was byte-identical. `rename-guard.sh` over the rebased range then reported "no renames in PR". I force-pushed with `--force-with-lease` pinned to the pre-rebase SHA.
- The defect is already tracked on #8348 (duplicates #8575 and #9028). I added this occurrence there and put the diagnosis in ship's `references/ci-run-diagnosis.md`.
- I amended the plan: AC11 now carries a note naming the comment-only `.github/` edit, and the case count reads 196.

> **Superseded 2026-12-07 (#13657):** a byte-identical tree alone does not prove the rebase is right: rebasing onto an older sync merge's `main` side also leaves the tree unchanged while replaying `main`'s later commits into the PR. Follow `plugins/soleur/skills/ship/references/ci-run-diagnosis.md` (the rename-guard merge bullet), which rebases onto the newest sync merge's `main` side rather than `origin/main`, and also requires `git cherry origin/main HEAD` to show no replayed `main` commit.

## Key Insight

Syncing a PR branch is not neutral under a per-commit guard: a merge commit makes main's history look like the PR's. Rebase, which produces the same tree with no merge commit, is the sync that per-commit scanners read correctly. A ticked acceptance item records one moment. Any later commit in the same area, even a review fix, needs the item's command run again before ship.

## Session Errors

1. **Synced main by merge, turning the required `secret-guards` check red.** Recovery: rebased onto origin/main (identical tree) and force-pushed with a lease. **Prevention:** ship's `ci-run-diagnosis.md` bullet (added here); the fix for the guard is tracked on #8348.
2. **Plan AC11 stayed ticked after review added a `.github/` comment edit.** Recovery: AC11 amendment note. **Prevention:** re-run every ticked AC's command after the last fix round, before ship (QA's "tick an AC only by running the command" note covers this; apply it at the end, not only at tick time).
3. **Review Revisions said 185 cases after fix round 1 made it 196.** Recovery: corrected in place (that section was new in this PR). **Prevention:** grep the plan for the old count whenever `MIN_CASES` moves.
4. **The MB-14/TS-18 mutant crashed with a TypeError when `regions` held None.** Recovery: `regions = [region] if region is not None else []`. **Prevention:** one-off; the mutant row caught it.
5. **The `gh issue create` hook blocked three filings:** a missing `--milestone`, an unreadable `$D` body-file path, and `Mandated-By` without a rule id. Recovery: wrote the bodies with the Write tool to literal paths and added the milestone and `Mandated-By: wg-when-deferring-a-capability-create-a`. **Prevention:** the hook works as designed; write the body file first, to a literal path, with the `Mandated-By` line.
6. **`tail -3` over several files printed nothing useful.** Recovery: used grep. **Prevention:** one-off.
7. **shellcheck SC2030/SC2031 in IC-1:** counters were reset inside a subshell. Recovery: read counter deltas instead (`p0=$PASS; f0=$FAIL`). **Prevention:** one-off.
8. **G1-13 and G2-8 needles went stale when messages began using repr and echoing the bad value.** Recovery: updated the needles. **Prevention:** one-off.
9. **Three fix-round seats stalled on the watchdog.** Recovery: resumed each with SendMessage. **Prevention:** one-off.
10. **The PR-body draft claimed `registry-luks-live-8386.test.sh` reads the real ledger through its sibling script.** A grep before posting showed it writes its own synthetic fixtures. Recovery: corrected before posting. **Prevention:** existing rule; run the falsifying grep for every causal claim the prose adds.
11. **The main panel's deduped finding count was never written to the findings ledger,** so the trailer count (18) was rebuilt from per-seat notes. **Prevention:** emit the dedup ledger at synthesis, as review/SKILL.md Step 1 already requires, and take the trailer's `--findings` count from it.
12. **Forwarded from session-state.md (plan phase):** whole-repo `git grep` timed out twice (switched to path-scoped `rg`); runs 40954446982 and 38140050880 returned 404 (cited through #11194 comment 6508446609); the ruling gate failed twice on row format; plan review removed a false claim that sibling LUKS rows record the baked-token residual. **Prevention:** recorded in the plan-phase session state; one-off.

## Tags

category: workflow-issues
module: ship, review, secret-guards
