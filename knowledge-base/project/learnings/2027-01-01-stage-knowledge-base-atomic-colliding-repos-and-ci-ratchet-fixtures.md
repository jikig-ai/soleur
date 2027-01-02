---
title: "Atomic colliding-repo staging in stageKnowledgeBase and CI ratchet fixtures"
date: 2027-01-01
category: bug-fixes
module: web-platform/session-sync
issue: 15006
pr: 15091
tags:
  - git
  - session-sync
  - data-integrity
  - ci-ratchets
---

# Learning: Atomic colliding-repo staging in `stageKnowledgeBase` and CI ratchet fixtures

## Problem

Fix round 4 of PR #15091 (`stageKnowledgeBase` in `apps/web-platform/server/connected-repo-git.ts`) replaced `git add` with exact-path `git update-index --add --replace --remove -z --stdin` and added the Z2 deletion-hold rule. The post-cap verification seat (`data-integrity-guardian`) and draft CI surfaced two distinct failure classes before merge:

1. **Data-loss edge cases in `stageKnowledgeBase` (DI4-1, DI4-2, DI4-3):**
   - **DI4-1:** Staging a trailing-`/` working nested repository immediately inside the `listNewFiles` loop ran `--replace` before `leftOut` finished accumulating. A working repo below a deleted tracked note (`knowledge-base/plan.md/sub/`) evicted `knowledge-base/plan.md` from the index even when a sibling left-out repo later set `held = 1`, silently deleting the note from GitHub while reporting `deletionsHeld: 1`.
   - **DI4-2:** When a tracked note was replaced in-place by an unborn `git init` directory or unreadable (`0444`) directory, `git status` emitted ` D` (not ` T`) and `git ls-files --others` emitted nothing below it, so `replaced` stayed `false`, `leftOut` stayed `0`, and the note was deleted from GitHub with zero warning.
   - **DI4-3:** When `listNewFiles` overflowed its 64 MB `maxBuffer` with `isNew === 0 && deleted.length > 0`, `leftOut += isNew` added `0`, dropping the warning and committing the deletion.
2. **Three CI-red traps on new follow-through and runbook edits:**
   - Bare support email address in `knowledge-base/engineering/operations/runbooks/unsaved-copies-at-a-redeploy.md` tripped `markdown-lint` (`MD034/no-bare-urls`).
   - Same-line assignment `START_ISO="$(utc "$start_s")" END_ISO="$(utc "$now_s")"` in `scripts/followthroughs/left-out-files-15115.sh` caused `scripts/lint-shell-trace-credential-refusal.py` to treat `$END_ISO` as env-settable (5 violations).
   - Synthetic host fixture `"web-1"` in `scripts/followthroughs/left-out-files-15115.test.sh` incremented the repo-wide `"web-1"` literal count in `apps/web-platform/infra/web-hosts-generic.test.sh` from 435 to 436.

## Solution

1. **In `apps/web-platform/server/connected-repo-git.ts` (`stageKnowledgeBase`):**
   - Collect trailing-`/` entries in `repos` during the `listNewFiles` loop; partition them into `independentRepos` and `collidingRepos` (at/above/below any path in `deleted`). Stage `independentRepos` first so any unborn repo increments `leftOut` before `collidingRepos` are touched. Stage `collidingRepos` only when `leftOut === 0` and they fit in a single atomic `update-index` call (so an unborn sibling rolls back `.git/index.lock` atomically without evicting `deleted`).
   - Track non-`AD` `xy[1] === "D"` directory replacements matching `isOtherRepository(path) || inOtherRepository(path)` in `replacedDirs`, incrementing `leftOut` when `ls-files` emits nothing under them.
   - On `listed === null` (`ERR_CHILD_PROCESS_STDIO_MAXBUFFER`), add `Math.max(1, isNew)` to `leftOut`.
   - Preserve string error `code` in `apps/web-platform/test/helpers/exec-file-from-sync.ts` so unit tests can drive `ERR_CHILD_PROCESS_STDIO_MAXBUFFER`.
2. **CI-red fixes:** Backticked the support email address in the runbook, split `START_ISO` and `END_ISO` onto separate lines in `left-out-files-15115.sh`, and replaced `"web-1"`/`"web-2"` with `"web-3"`/`"web-4"` in `left-out-files-15115.test.sh` per the `#12910` fixture convention.

## Key Insight

Staging any `--replace` entry before every hold-triggering signal (`leftOut`) has been tallied creates an irreversible index mutation that a downstream hold check cannot undo. Deferring colliding writes behind a single atomic `update-index --stdin` call — and running a fresh verification seat after every post-cap fix — caught all three data-loss gaps before merge.

## Session Errors

1. **Forwarded from prior session (`session-state.md`):** Prior Claude session hit weekly API rate limit (HTTP 429) immediately after spawning the fix-round-4 verification seat, leaving fix round 4 unverified.
   - **Prevention:** Resumed from the committed worktree state and existing brief (`seat-brief-verify5.md`) without skipping the verification seat; the seat caught two P1s and one data-loss P2.
2. **Forwarded from prior session (`session-state.md`):** Real-git tests on git 2.47.3 (production image) were not re-run in this handoff session (host runs 2.56.1; prior session ran 2.47.3 on fix round 4).
   - **Prevention:** Keep the container/CI 2.47.3 compatibility checks in mind when touching git-flag or `update-index` behavior; rely on standard `update-index --add --replace --remove -z --stdin` atomicity.
3. **DI4-1/DI4-2/DI4-3 in fix round 4:** Three data-loss cases slipped past the initial 27 tests of fix round 4 until the post-cap verification seat reproduced them against real `syncPush`.
   - **Prevention:** Never skip the post-cap verification seat even after two escalated panels; test directory-replacement and mixed working/unborn colliding-repo states explicitly.
4. **Three draft-CI red checks (`markdown-lint` MD034, `lint-shell-trace-credential-refusal.py` same-line var assignment, `web-hosts-generic.test.sh` `"web-1"` literal ratchet):** Surfaced on `119ec83c1d` because the three guards were not run locally before pushing fix round 4.
   - **Prevention:** Run `markdown-lint.sh`, `lint-shell-trace-credential-refusal.py`, and affected infra ratchets locally before pushing; use `web-3`/`web-4` for synthetic host fixtures (#12910) and keep shell variable assignments one per line.
5. **Test helper `execFileFromSync` clobbered string error `code`:** Converting thrown errors with `code: typeof src.status === "number" ? src.status : 1` hid `ERR_CHILD_PROCESS_STDIO_MAXBUFFER` during TDD for DI4-3.
   - **Prevention:** Preserve string `err.code` values in `execFileFromSync` when `status` is absent.
6. **PR became `DIRTY` (`CONFLICTING`) after `origin/main` advanced (#14987):** Pushing `b8e0be386f` only triggered 7 checks (`CodeQL` + CLA) because GitHub suppresses `pull_request` workflows on conflicting PRs.
   - **Prevention:** Check `gh pr view --json mergeable,mergeStateStatus` whenever expected `pull_request` checks are absent, merge `origin/main`, and verify conflict resolution before proceeding.

## Tags

category: bug-fixes
module: web-platform/session-sync
