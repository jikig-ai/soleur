---
title: "keyward review: every fix round found the same class one layer further out"
date: 2026-12-07
category: workflow-issues
module: keyward, review, ship
tags: [keyward, review, fix-round, throttle, replay, rename-guard, force-with-lease, scan-gate]
issue: 13620
pr: 13622
---

# Learning: keyward review — every fix round found the same class one layer further out

## Problem

PR #13622 (keyward slice A, #13620) needed a 12-seat panel and two fix rounds,
followed by a verification pass. In each round the reviewers found the defect
the previous round had fixed, this time on a sibling path that fix had not
covered:

- **Replay.** The panel found that a release replay bypassed the lock and
  control checks. Round 1 made replays go through those checks and page.
  Verification found that the page was never throttled, so a captured signed
  body could flood Sentry. The enroll retry added in round 2 had the same
  shape.
- **Throttle.** Round 1 throttled the unauthenticated refusals. The re-review
  found that the 5xx emits sat outside that set.
- **Deploy check.** Round 1 refused plans whose migrations were unknown. The
  re-review found that it tested `after_unknown.migrations` for truthiness,
  so every update deploy was refused. The fix was a recursive check for a
  `true` leaf, plus an exact v1 migration required on create.
- **Watcher window.** Round 2 anchored `deploy_seen` to the scheduled tick.
  Verification found a remaining gap when a run starts late and has no
  usable `ts`.

## Solution

- **Fix the class.** Each fix was applied to the whole class, not only the
  instance. Paging events that a captured signed body can repeat now carry
  `replayable: true`; they still page, but at most once per minute per label,
  with a repeat count. That one flag covers release replay and enroll retry.
- **Fail-safe defaults.**
  - The watcher fallback reaches back one extra hour: a deploy may page
    twice, but is never missed.
  - `/health` reuses a complete escrow read for 30 s, and never reuses a read
    that saw an unreachable label.
- **Guard 3's allowlist works as intended.** It refused the new in-memory
  WeakMap's `.get(env)` and `.delete(env)`, because they look like
  non-literal storage keys. The calls were pinned as explicit
  `NONLITERAL_CALLS` rows, not exempted by pattern.

## Key Insight

A fix round's diff is the least-reviewed code in a PR. Each round here closed
the instance the finding named, and the next reviewer found the same property
broken on a neighbouring path. Before closing a finding, name the property
(for example "a captured request cannot generate unbounded pages") and list
every emit site that can violate it. Do not stop at the site the finding
quoted.

## Session Errors

1. **Synced the branch with `git merge origin/main`, which turned the
   required `secret-guards` check red at `rename-guard`.** This happened on
   the same day as the 2026-12-07 merge-sync learning. That learning's
   remedy, "rebase, never merge", reached main in #13619, after this
   branch's merge.
   - Recovery: rebased onto `origin/main` (the branch-path tree was
     byte-identical apart from main's own changes) and force-pushed with a
     lease. `rename-guard` run locally then reported "no renames".
   - **Prevention:** `review/references/risk-tier-and-fix-rounds.md` now says
     to sync by rebase. The recurrence is recorded on #8348, which tracks the
     guard itself.
2. **`--force-with-lease` was first pinned to the local pre-rebase SHA,
   which included a commit that was never pushed, so the push was rejected
   as stale.**
   - Recovery: pinned the lease to the remote head read with
     `git ls-remote`.
   - **Prevention:** a bullet in `ship/references/ci-run-diagnosis.md`: pin
     the lease to the remote head, not the local pre-rebase SHA.
3. **The rebase rewrote the persisted panel SHA (`42df0244bf` →
   `569054051c`).** A fix-round trailer `--since` the old SHA would have
   named a commit that is not on the branch.
   - Recovery: mapped the old SHA to the rebased commit with the same
     subject, and re-persisted it.
   - **Prevention:** a bullet in `review/references/risk-tier-and-fix-rounds.md`.
4. **`lint-infra-no-human-steps` failed in CI** on threat-model and
   attended-by-design prose in the plan and spec. It runs in lefthook on
   those globs, and the unchanged lint fails the original plan commit's
   text, so the pre-commit run at the plan commit did not catch it. Why it
   missed is unverified.
   - Recovery: wrapped the property list and the attended deploy/unlock
     lines in a `lint-infra-ignore` region that cites ADR-341.
   - **Prevention:** before a plan-heavy branch's first push, run
     `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`.
     This is the CI invocation, so it does not depend on whether a commit's
     hooks ran.
5. **The scan gate received its path list on stdin and printed
   `skip files=0`,** which reads like a clean result.
   - Recovery: passed the paths as positional arguments.
   - **Prevention:** a bullet in `review/references/risk-tier-and-fix-rounds.md`.
6. **Under host load of 17–90:**
   - the fix-range scan gate returned `refuse` with
     `unscannable-timeout-high-load` on two shell files;
   - `shellcheck`, `lint-encryption-posture` and its `--repo-sweep` were
     killed (137/124);
   - bun took 90 s just to start.
   - Recovery: none of these was claimed as passing; CI is authoritative, and
     the receipts were posted in the Review-Evidence comment.
   - **Prevention:** one-off environment condition; the review contract
     already handles it.
7. **The pre-commit hook blocked a combined `git add && git commit`,** and
   the message file was never written, so the next commit exited 128.
   - Recovery: separate add and commit calls, with the message written by
     the Write tool.
   - **Prevention:** already hook-enforced.
8. **Two agents stopped early:** the worker fix agent stalled with no edits,
   and the code-quality fix-round seat ended without a report.
   - Recovery: resumed both with SendMessage. The code-quality seat's
     harness refused the report file, so its report stayed inline.
   - **Prevention:** one-off.
9. **Smaller one-offs:**
   - `/usr/bin/time` is missing (rc 127);
   - `sentry-monitors-audit.test.sh` was run from the wrong directory;
   - TS13b failed until keyward's `.pr-plan-skip` was added to the census
     (the gate worked as designed);
   - a seat left an empty `fifo` file at the worktree root.
   - **Prevention:** one-off.

## Tags

category: workflow-issues
module: keyward, review, ship
