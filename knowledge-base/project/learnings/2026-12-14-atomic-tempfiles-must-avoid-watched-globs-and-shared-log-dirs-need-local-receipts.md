---
title: "Atomic temp files must avoid watched globs and shared ratchet-lane logs must resolve via worktree-local receipts"
date: 2026-12-14
category: workflow-issues
tags: [bash, concurrency, worktrees, ratchet-lane, atomic-writes, workflow-consumers, 14136]
module: scripts/workflow-consumer-suites.sh
---

# Atomic temp files must avoid watched globs and shared ratchet-lane logs must resolve via worktree-local receipts

## Context

While implementing the bounded 4-worker token-aware pool for `scripts/workflow-consumer-suites.sh` (`#14136`, PR `#14158`) and capturing three valid local `pre-push-ratchet-lane.sh` acceptance runs (`A1w`, `A2r`, `A3r`), two concurrency-and-namespace bugs surfaced under parallel worktrees and signal-reap races:

1. **Atomic temp file matching its own consumer glob:** Writing a worker's child-PID file atomically via `printf '%s\n' "$pid" > "$M/pid.$n.tmp" && mv -f "$M/pid.$n.tmp" "$M/pid.$n"` placed `.tmp` inside the `$M/pid.*` glob read by the parent's `TERM`/`INT` reap loop. A signal arriving mid-write could match `pid.$n.tmp`, read an empty/partial file, or fail `stat` after `mv` raced ahead.
2. **Sibling worktree log collision in shared `.git/ratchet-lane/`:** `pre-push-ratchet-lane.sh` retains member logs in the shared common-git-dir `.git/ratchet-lane/`. Picking the "newest" file in that directory via `comm -13` / `ls -t` grabbed a sibling worktree's `workflow-consumers` log during parallel runs.

## Root Causes

1. **Same-prefix temp naming inside a globbed directory:** Using `$M/pid.$n.tmp` shares the `pid.` prefix with `$M/pid.$n`. Without `dotglob`, leading-dot names (`.pid.$n.tmp`) stay on the same filesystem for atomic `mv` while remaining invisible to `pid.*` globs.
2. **Shared directory enumeration instead of worktree-local receipt lookup:** `.git/ratchet-lane/` is shared across all worktrees of the repository, whereas `$(git rev-parse --absolute-git-dir)/ratchet-ready/out` is per-worktree and already prints `RATCHET_LANE member=workflow-consumers retained-log=<path>`.

## Solution

- **Dot-prefix atomic temp files** (`0da73c2cc2`): Changed the atomic PID write in `scripts/workflow-consumer-suites.sh` to `$M/.pid.$n.tmp` -> `$M/pid.$n` and updated mutation test `M37` in `scripts/workflow-consumer-suites.test.sh` in lockstep.
- **Resolve retained logs from the worktree-local receipt** (`8e3cea3044`): Updated `plugins/soleur/skills/ship/references/ready-run-wait.md` to resolve the exact log path via `sed -n 's/^RATCHET_LANE member=workflow-consumers retained-log=//p' "$(git rev-parse --absolute-git-dir)/ratchet-ready/out"` instead of listing shared `.git/ratchet-lane/`.

## Session Errors

1. **First timing loop used `bc` (absent)** (forwarded from `session-state.md`) — Recovery: re-ran with bash `EPOCHREALTIME`. — **Prevention:** Use bash `EPOCHREALTIME` or `awk` for sub-second arithmetic in shell harnesses instead of assuming `bc` is installed.
2. **Ruling gate bad shape on D7/D8** (forwarded from `session-state.md`) — Recovery: fixed table rows (25 rows PASS). — **Prevention:** Run `technical-ruling-gate.sh` immediately after writing `decision-challenges.md` rows.
3. **Plan-phase commit skipped (named missing `session-state.md`)** (forwarded from `session-state.md`) — Recovery: deepen commit `f587102033` carried all plan content. — **Prevention:** Verify every path passed to `git add` exists before committing.
4. **Deepen observability gate halted (missing `## Observability`)** (forwarded from `session-state.md`) — Recovery: added `## Observability` section. — **Prevention:** Include `## Observability` in the initial plan skeleton before invoking `deepen-plan`.
5. **Comment naming `scripts/pre-push-ratchet-lane.test.sh` tripped `test-affected-kb-consumers`** — Recovery: reworded the comment in `workflow-consumer-suites.test.sh` (`abec66f36f`). — **Prevention:** Avoid naming other test scripts verbatim in comments of `*.test.sh` files, and run `scripts/test-affected-kb-consumers.test.sh` after editing any `*.test.sh`.
6. **`workflow-consumer-suites.test.sh` exceeded 300 s branch-tier bound in `A2p`** — Recovery: skipped the 30 s dead-wait on failed `term-markers` in `S40b` (`PM16`), lowered `HOLD_CAP`/poll caps to 30, and preloaded `DUR_MS` (`d47383b1e0`, `8e3cea3044`), cutting runtime to ~145–168 s. — **Prevention:** Bound negative-path polling loops in shell test harnesses and verify total suite duration under realistic host load.
7. **Acceptance runs `A1p`–`A1t` exceeded the 1.25x load cap** — Recovery: calibrated burner count to `(cores - 7) - ambient` (or `cores - 5` on an idle box) and waited for `load1 <= cores - 4`, yielding 3 valid runs (`A1w` 1.21x, `A2r` 1.00x, `A3r` 1.16x). — **Prevention:** Account for the test pool's own CPU load (`+7..10` for 4 parallel workers) when sizing synthetic load burners for acceptance runs.
8. **`A3r` `member.log` capture grabbed a sibling worktree's log from `.git/ratchet-lane/`** — Recovery: read `retained-log=` directly from the run's `lane.log` and updated `ready-run-wait.md` (`8e3cea3044`). — **Prevention:** Never pick "newest" from a shared common-git-dir directory; always read the exact path printed by the worktree-local receipt (`retained-log=`).
9. **Merging `origin/main` (`#14157`) repriced `suite-durations.tsv` and pushed `census-wall` over 142000 ms** — Recovery: applied the settled R10/R11 contingent remedy (`lane_declare "tests/scripts/git-data-root-token-census" ""`, `4bc00150b9`), bringing `census-wall` to `121808 ms`. — **Prevention:** Always re-run `scripts/workflow-consumer-suites.sh --census-check` immediately after every `git merge origin/main`.
10. **Briefly wrote `grep -v ... | grep -qE` in `test-suite-lanes.test.sh`** — Recovery: replaced with a here-string (`grep -qE ... <<<"$_body"`) before running. — **Prevention:** Covered by `.claude/hooks/grep-q-pipe-guard.test.sh`; avoid piping into `grep -q` under `pipefail`.
11. **Fix-round 1 caught `$M/pid.$n.tmp` colliding with `pid.*` glob** — Recovery: changed to `$M/.pid.$n.tmp` (`0da73c2cc2`) with `M37` updated in lockstep. — **Prevention:** Prefix atomic temp files with a leading dot (`.name.tmp`) whenever the same directory is enumerated with a non-dot glob (`name.*`).
12. **Stray untracked file `24` left in worktree during inspection** — Recovery: removed (`rm -f 24`). — **Prevention:** Check `git status --short` before every commit and token-sweep.

## Prevention

- Use leading-dot temp names (`.<target>.tmp`) for atomic `mv` inside any directory that another loop globs with `<prefix>.*`.
- Always resolve retained lane logs via the `retained-log=` line in the worktree-local `$(git rev-parse --absolute-git-dir)/ratchet-ready/out`, never by sorting the shared `.git/ratchet-lane/` directory.
