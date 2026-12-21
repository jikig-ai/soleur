---
title: "fix(ratchet-lane): a branch-tier TIMEOUT that main also hits on this host is host-slow, not branch-red; the retry lifts the derived bound"
date: 2026-12-21
slug: fix-ratchet-lane-branch-bound-host-slower-than-ci
branch: feat-one-shot-14462-ratchet-lane-host-slow-timeout
issue: 14462
closes: 14462
type: fix
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). This branch has no spec.md.

## Enhancement Summary

**Deepened on:** 2026-12-21. **Passes run:** verify-negative (sonnet), test-design-reviewer, on top of the plan-time
advisor, sharp-edges, architecture-strategist, code-simplicity and CTO devex reviews. The full "every agent" fan-out
was scoped down to these targeted passes. The plan changes one shell lane and its docs, so most domain agents had
nothing to review.

**Key improvements:**

1. Guard 1 now has an explicit run-to-row map (11 lane runs). Rows share a run only when no verdict can hide
   another: row 9 runs alone, rows 7 and 8+13 are split by load file, and the all-soft run R1 asserts the exact
   `host_slow=` count.
2. Row 17's mutant is now really killed: the shim sends TERM straight after `worktree add`, so the state is never
   `failed`. A failed add would prune anyway and hide the mutant.
3. Row 13 is pinned by source (one `main_baseline` call site, in the branch loop). The fast loop runs before
   `BB_MEASURED` is set, so a behavioural mutant cannot tell it apart.
4. Every absence assertion now has a positive control in the same run. The harness member is named `*-to.sh`, so
   the always-124 harness mutant fails row 2 for the right reason (`main=timeout`).
5. Verify-negative confirmed all 9 claims about existing code (bound formula, `MEMBER_TIMEOUT_EXPLICIT`, `TL_OVER`,
   tally counters, verdict exit codes, `cleanup`/`SCRATCH_OWNED`, `retain_log` naming, `members()` and R35).

**Precedent:** the scratch worktree's `SCRATCH_OWNED` lifecycle in `cleanup()` is the model for `MAIN_WT_STATE`
(set before the add, removed and pruned on every exit).

## Overview

The local ratchet lane (`scripts/pre-push-ratchet-lane.sh`) gives each branch-tier member a bound derived from its
CI-measured duration: `min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s)))`. On a host slower than CI, a heavy suite
goes past that bound on `origin/main` as well as on the branch. The lane still scores the kill as hard red, and
`ready-run-wait.md` prints `READY_LANE branch-red member=<m>: fix it on the branch`. The documented raised-bounds retry
cannot help: its `PREPUSH_LANE_MEMBER_TIMEOUT=600` only raises the floor `B`, so the bound stays at 1.5x the CI time
(699 s for `scripts/test-all-infra-coverage-notice.test.sh`, measured 466 s in CI). A RED run is never retried anyway.
PR #14447 is blocked by a defect that is not in its code.

The CTO ruled the fix on 2026-12-21 (T1-T4, E1-E3 in
`knowledge-base/project/specs/feat-one-shot-14462-ratchet-lane-host-slow-timeout/decision-challenges.md`). It is
option D2, (a) and (b) together:

1. **Main comparison (direction a).** A branch-tier TIMEOUT with `overloaded=no` and a measured bound (`BB_MEASURED`
   set) runs the same suite path once more, from a detached `origin/main` worktree, under the same bound and env. If
   main also TIMEOUTs, the member is soft (`main=timeout`, counted as host-slow, so the lane ends UNMEASURED). If main
   PASSes, goes RED, or has no such file, the member stays hard (branch-red).
2. **Lifted retry bound (direction b).** On any run with non-default bounds (the raised-bounds retry and the
   load-gated run), the derived bound for a measured branch member uses 3x, not 1.5x:
   `min(COND_TIMEOUT, max(B, 3 x measured_s))`. At the retry's COND of 1800 that is 1398 s for 466 s. Default runs keep
   1.5x.

The flow on a slow host is: first run TIMEOUTs at 699 s, main also TIMEOUTs, so the lane ends UNMEASURED. If the
budget is too short to run the comparison, the member reads `main=unchecked` and the lane ends ABORT with
`retry=load`. Either way the ready block prints `READY_LANE retry:`. The retry runs at 1398 s, the suite finishes, the lane PASSes, and the PR can
go ready. A slowdown that exists only on the branch still reads branch-red on the first run, because main passes
there.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality (code on this branch) | Plan response |
|---|---|---|
| The bound is `min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s)))` and an explicit 600 only raises B | Confirmed at `branch_bound()` (`_b=$(( (BB_MEASURED * 3 + 1) / 2 ))`, then the floor and cap lines) | Phase 2 adds the 3x arm for non-default runs |
| The UNMEASURED verdict sits in the terminal verdict section | Confirmed: `if (( members_red > 0 && members_hard_red == 0 ))` and its two `verdict_out "UNMEASURED …"` lines | Phase 3 adds `host_slow=<n>` (only when n > 0) |
| "(a) needs a main-baseline run of the member" | No main-tree worktree exists today: the lane creates one scratch worktree (HEAD merged with `origin/main`) and the EXIT trap removes only that one (`SCRATCH_OWNED`) | Phase 1 adds a second, lazily created and owned worktree, cleaned by the same trap |
| `member_line never gains a field (the ready verdict block reads its $4 and $NF)` (header comment) | The ready block reads `$NF == "overloaded=yes"` only. An `overloaded=no` line can take a trailing field without changing any current read | The `main=` field goes only on `overloaded=no` TIMEOUT lines, and the header comment is rewritten to say so |
| #14319 T10 row 9: "explicit 600 and 509 s measured gives 764" | `scripts/pre-push-ratchet-lane.test.sh` Arm 30 row 9 pins 764 and 600 | Re-baselined by the T1 ruling: explicit 600 is a non-default run, so it gets 3x. The row moves to COND 1800 and asserts 1527 and 1089 (Phase 4) |

## Research Insights

**Premise Validation.** I checked #14462: it is OPEN, and the scope ruling in its body is binding. The CTO picked
D2 because the body allows (a), (b) or both. #14437 is OPEN. It covers load contention and per-member re-derivation,
and it stays out of scope (T4: a flat 300 s bound TIMEOUT stays hard). #14447 is OPEN, a draft, blocked on this fix,
and not touched here. The collision pre-check names two PRs: #14476 is this branch's own auto-draft, and #14447 is
the blocked PR. Neither duplicates this work. Every cited anchor exists on this branch: `branch_bound`,
`MEMBER_TIMEOUT_EXPLICIT`, `tally_member`, the UNMEASURED and ABORT verdict lines, and the ready block's `members()`.
The row matching `grep -n '^scripts/test-all-infra-coverage-notice' scripts/suite-durations.tsv` holds `466423 measured`,
keyed by the run_suite label, not the path. It is not edited.

**Property List.**

- P1: A branch-tier member that times out on this host while main also times out under the same bound and env is
  never reported as a branch defect.
- P2: A branch-tier member that times out while main finishes under the same bound is still reported as a branch
  defect, on every run of the ladder.
- P3: A slow host has a reachable PASS: the ready path's one raised-bounds retry gives a measured branch member
  enough headroom (3x CI) to finish.
- P4: The receipt shows which comparison outcome decided the member, so the ready path and a human can read the
  cause without SSH or rerunning anything.
- P5: Nothing in the comparison leaves a stray worktree or registration in the operator's repository, whatever the
  exit path.

**Cut List.**

- Hand-editing `scripts/suite-durations.tsv` to raise 466 s → no property. The table is generated, 466 s is the true
  CI time, and the issue forbids it.
- Raising the retry exports in ready-run-wait.md, for example `PREPUSH_LANE_MEMBER_TIMEOUT=1200` → P3 is already
  covered by the 3x arm (T2: 600/1800/3600 stay, 3600 fits 1398 + 1398). R35 pins one value set across three copies,
  so changing it would cost a three-site edit for nothing.
- D1, softening the first run without a main run → it fails P2 (rejected in T1).
- A new knob such as `PREPUSH_LANE_BRANCH_TIMEOUT` → P3 is covered by the existing non-default predicate. A knob
  would add a fourth bound to every parity row (Arm 31, R35).
- Rewriting the UNMEASURED `hint=` text → no property. The ready block strips `hint=` (`V="${V%% hint=*}"`), and R35
  and Arm 27/30 pin the line (P2 in decision-challenges).

**Relevant files.**

- `scripts/pre-push-ratchet-lane.sh`: header RECEIPT and BRANCH-TIER BOUND comment blocks; `MEMBER_TIMEOUT_EXPLICIT`;
  `cleanup()` and the `SCRATCH_OWNED` worktree add; `timeout_load()`; `tally_member()`; the branch-touched dispatch
  loop (`branch_bound "$bf"`, then `run_bounded "$BB_BOUND" … bash -- "$bf"`); the terminal verdict section (budget
  ABORT `retry=load`, UNMEASURED, RED).
- `scripts/pre-push-ratchet-lane.test.sh` (4127 lines, last measured 108 s): Arm 27 (TIMEOUT load classification),
  Arm 30 (derived bounds, `a30_bound` reads the ONE shim line ending in a space then `-- <path>`), Arm 31 (non-default hint loop),
  floor `MIN_ASSERTED=342`.
- `plugins/soleur/skills/ship/references/ready-run-wait.md`: the `<!-- ready-ratchet-lane-verdict -->` block
  (`members()`), the UNMEASURED bullet and the "RED with members" bullet.
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` (928 lines, last measured 89 s): R19/R27/R28 (TIMEOUT
  classification rows), R35 (retry bound parity), mutation rows GU1-GU31, `FLOOR=194`.
- `plugins/soleur/test/ci-head-verdict.test.sh` (last measured 363 s) extracts the verdict block through
  `rrw_block … ready-ratchet-lane-verdict`. Run it after editing the block.
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`:
  amendments for #13762, #14319 and #14399. This plan adds one for #14462.

**Institutional learnings applied.**

- `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md`:
  a member bounded below its measured runtime is structurally UNMEASURED. This fix extends the same reasoning to a
  host slower than CI.
- `knowledge-base/project/learnings/test-failures/2026-12-20-my-mutation-battery-mutated-the-code-and-never-moved-the-fixtures.md`
  (this very script): write the input-space axes as a table and give each cell a fixture. Guard empty file operands,
  because awk and grep fall back to stdin. The Guard Contract matrix below is the axis table.
- `knowledge-base/project/learnings/2026-10-23-timeout-record-satisfies-verdicts-in-both-directions.md`: a TIMEOUT
  record can satisfy a negative assertion vacuously. Every new row asserts a positive literal (`main=timeout`, the exit
  code and the verdict word), not only an absence.
- `knowledge-base/project/learnings/2026-12-09-paired-format-and-matcher-mutants-and-two-branch-helper-self-tests.md`:
  mutate the producer (the lane's `main=` field) and the consumer (`members()`) together, and pair each mutant with a
  negative control.
- `knowledge-base/project/learnings/2026-11-09-a-new-read-on-a-terminal-path-moves-the-terminal-line-and-the-pins-must-follow.md`:
  the comparison runs before the member line is printed, so every pin on that line must follow.
- `knowledge-base/project/learnings/test-failures/2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard-and-a-fix-pass-must-be-audited-in-every-run.md`:
  both suites' floors already belong to the vacuity meta-guard. Raise them in lockstep with the exact dynamic count
  and update the recount comments.

**CLAUDE.md / AGENTS conventions.** Write failing tests first (`cq-write-failing-tests-before`). The client/server
import boundary does not apply. Never `git stash`. Keep command output bounded.

## Hypotheses

The plan network-outage checklist fired on the substring `timeout`. It does not apply: the TIMEOUT here is a local
`timeout(1)` kill of a CPU-bound bash suite, not a network connection. L3 firewall: not applicable, no remote host.
L3 DNS/routing: not applicable. L7 TLS/proxy: not applicable. L7 service: the evidence (131 vs 129 PASS rows, rc=124
on main under the same 699 s bound at load 2.18/16) shows CPU throughput, not contention or a hang. No
network-layer hypothesis is open.

## Implementation Phases

Write each phase's tests before its code (`cq-write-failing-tests-before`). The Guard Contract matrices below are the
tests' source of truth.

### Phase 1 — main comparison worktree and classification (`scripts/pre-push-ratchet-lane.sh`)

1. **Second worktree, one state variable.** Add `MAIN_WT="$PARENT/main-baseline"` and `MAIN_WT_STATE=""`
   (`""` → `attempted` → `ok` | `failed`, or `unresolved` when `origin/main` does not resolve and no add is tried)
   beside `SCRATCH`/`SCRATCH_OWNED`. The path always sits under `$PARENT`, so `rm -rf "$PARENT"` removes the tree.
   Whenever an add was attempted (`attempted`, `ok` or `failed`; review round 2, CQ-R1-1: `unresolved` registered
   nothing, so it triggers no remove and no prune), `cleanup()` first runs a targeted
   `git -C "$REPO_ROOT" worktree remove --force --force "$MAIN_WT"` (twice-forced, so a registration an interrupted
   add left locked goes too), and only when that fails runs `git worktree prune --expire now` AFTER the `rm -rf`
   (review round 1, SEC-6/ARCH-4: git has no narrower prune, so the global one is the fallback only). That ordering
   matters: today's scratch-arm prune runs BEFORE the `rm -rf`, so it cannot reap a registration whose directory
   still exists, and a timeout-killed add can leave one (Guard 1 rows 14 and 17). There is no new env seam. Tests force an add failure
   through the PATH timeout shim (Guard 1 row 5).
2. **`main_baseline <repo-path> <bound> <bname>`.** Sets the global `MB_CLASS` to
   `timeout|pass|red|absent|unchecked|unavailable`. It is not a capture subshell, in the same style as `branch_bound`.
   Check in this order, cheapest and non-soft first, so a comparison that is impossible is never laundered into the
   soft `unchecked` (architecture review finding 1):
   1. `MAIN_WT_STATE` is `failed` or `unresolved` → `unavailable` (no retry of a failed add).
   2. `MAIN_SHA` empty → `unavailable`, reason `no-origin-main`, and `MAIN_WT_STATE=unresolved` (so the degraded
      line prints once). `MAIN_SHA` is `git -C "$REPO_ROOT" rev-parse --verify -q 'refs/remotes/origin/main^{commit}'`,
      resolved once per run right before the merge, and the merge takes that same commit (review round 1, SEC-2: one
      commit for the check and the add, and no local ref named `origin/main` can shadow it; review round 2, CQ-R1-3:
      the merged tree and the comparison see one commit; unresolved, the merge keeps the short name). This can happen: a failed `merge-base origin/main HEAD` only
      empties `BASE`, and the lane runs on.
   3. `git -C "$REPO_ROOT" cat-file -t "$MAIN_SHA:$bf"` is not `blob` → `absent` (a directory is absent, not red).
      No worktree is needed to learn that.
   4. Budget (ruling T3): with `rem = LANE_BUDGET - (now - T0)`, `rem < bound` → `unchecked`. The function does NOT
      set `budget_stop`. Its caller does (item 5).
   5. Lazy add, once per lane run: the add is bounded by `min(MEMBER_TIMEOUT, rem - bound)`, so it starts no work the
      remaining budget cannot hold (a bounded call may still end up to `run_bounded`'s 10 s kill grace past it); an
      allowance below 1 s is `unchecked` without an add (`timeout 0` would mean no limit). `assert_fixture_dir "$MAIN_WT"`, set
      `MAIN_WT_STATE=attempted` BEFORE the add, then
      `run_bounded "$allowance" git -C "$REPO_ROOT" -c core.hooksPath=/dev/null worktree add --detach "$MAIN_WT" "$MAIN_SHA" >/dev/null 2>&1`.
      Success → `ok`, then the budget is checked again (`rem < bound` → `unchecked`; with a `timeout` binary this fires
      only at the 1 s rounding of `date +%s`, so it guards a host without one, where the add runs unbounded). An add killed (rc 124/137) at an
      allowance below `MEMBER_TIMEOUT` ran out of budget → `failed` and `unchecked`. Any other failure → `failed` and
      `unavailable`, reason `worktree-add`. Send git's output to /dev/null so its "Preparing worktree" lines never
      reach the receipt or `$D/out`. (Review round 1, ARCH-1/CQ-1: an earlier draft reserved a full `MEMBER_TIMEOUT`
      for the add on top of the bound, which T3 does not rule and which left the comparison almost never running.)
   6. `assert_fixture_dir "$PARENT/member-main-<bslug>.log"`, then
      `( cd "$MAIN_WT" && run_bounded "$bound" "${LANE_ENV[@]}" bash -- "$bf" ) >"$PARENT/member-main-<bslug>.log" 2>&1`.
      Map rc 0 → `pass`, rc 124/137 → `timeout`, anything else → `red`. When `MB_CLASS != pass`, retain it with
      `retain_log "${bname}.main-baseline" …`, so the branch and main logs can be compared side by side (the
      evidence #14462 itself was built from). It needs its own name: `retain_log` builds
      `<YYYYmmdd-HHMMSS>-<name>.log`, so reusing `$bname` would let the branch log, retained within the same second,
      overwrite it (Guard 1 row 15).
   - On `unavailable`, `say "main-baseline=degraded reason=<r>"` once per lane run.
   - The comparison is not a member: no `member_line`, no `members_run`, no `DISPATCHED` entry.
3. **Wire it into the branch-tier loop only.** In the branch-touched dispatch loop, set a loop-local `_mc=""` at the
   top of every iteration. After `mv=TIMEOUT` and `timeout_load`: when `TL_OVER == 0` and `BB_MEASURED` is non-empty,
   call `main_baseline "$bf" "$BB_BOUND" "$bname"`, set `_mc="$MB_CLASS"`, and append `main=$_mc` to `_extra`, so it comes
   after `overloaded=no` and is the line's `$NF`. Pass it on explicitly:
   `tally_member "$bname" "$mlog" "$mv" "$BB_BOUND" "$_mc"`. The fast/conditional loop passes no 5th argument, and
   `tally_member` never reads the `MB_CLASS` global, so no member can be classified by another member's comparison
   (Guard 1 rows 9 and 13).
4. **`tally_member`.** Takes an optional 5th argument, the main class (default empty). Add `members_host_slow=0`
   beside `members_timeout_over`. Classify in this order: `TIMEOUT` with `TL_OVER == 1` → `members_timeout_over`;
   else `TIMEOUT` with the 5th argument in `timeout|unchecked` → `members_host_slow`; else → `members_hard_red`.
   Rewrite the tally doc comment (5 arguments; it reads `TL_OVER`, never `MB_CLASS`). The killed-member tail line names
   the comparison per class: `timeout` → `(killed at its <n>s timeout; main also timed out under it — logs retained)`,
   `unchecked` → `(killed at its <n>s timeout; main comparison not run: budget — log retained)`, and the others keep
   today's text. Never print a comparison log's tail.
5. **Budget stop.** When `_mc == unchecked`, after printing the member line and tallying the member, the caller
   prints `say "budget=exceeded cap=${LANE_BUDGET}s — main comparison not run; remaining branch members not dispatched"`,
   sets `budget_stop=1` and `break`s. That say line must be printed here: the existing `budget=exceeded` line comes
   only from the check at the top of the loop, which the `break` skips.

### Phase 2 — lifted bound on non-default runs (`branch_bound`)

1. Compute `BOUNDS_DEFAULT` (1 or 0) once, right after `LANE_BUDGET` is assigned. Use the existing non-default
   predicate (MEMBER_TIMEOUT, COND_TIMEOUT and LANE_BUDGET each string-compared with its default, the condition on the
   UNMEASURED hint split). The hint split and `branch_bound` both read this one variable, so they cannot drift.
2. In `branch_bound`, after the explicit-below-default early return, which stays verbatim (T10 row 7):
   `if (( BOUNDS_DEFAULT == 1 )); then _b=$(( (BB_MEASURED * 3 + 1) / 2 )); else _b=$(( BB_MEASURED * 3 )); fi`. Keep the floor
   and cap lines as they are. `measured_s` is already an integer, so `3 x measured_s` needs no ceil.
3. Rewrite the BRANCH-TIER BOUND header block, the `branch_bound` doc comment and the TEST SEAMS
   `PREPUSH_LANE_MEMBER_TIMEOUT` paragraph. They say: 1.5x at default bounds, 3x when any bound is non-default, an
   explicit value below 300 still verbatim, and an explicit value at or above 300 still the floor B.

### Phase 3 — verdict lines (`scripts/pre-push-ratchet-lane.sh` terminal section)

1. UNMEASURED: both existing `verdict_out "UNMEASURED …"` lines get an inline
   `$( (( members_host_slow > 0 )) && echo " host_slow=$members_host_slow")` after `timeout=$members_timeout_over`
   and before `seconds=`, in the same way `retry=load` is done. Never add a third `verdict_out` branch: Arm 30's G3
   row 6 and fence R35 each require exactly one `verdict_out "UNMEASURED .*host overloaded at the timeout` line. The
   `hint=` text stays byte-identical (decision P2).
2. Budget ABORT: `retry=load` when `(members_timeout_over + members_host_slow) > 0 && members_hard_red == 0`.
3. Rewrite every stale comment: the RECEIPT header ("A budget ABORT after an overloaded TIMEOUT … carries
   `retry=load`", "a TIMEOUT at load <= cores, ends RED", "member_line never gains a field"), the comment above
   `branch_bound "$bf"` ("never a member_line field … `$4 and $NF`"), and the `retry=load` comment in the terminal
   section. Rewrite the RECEIPT header block. A TIMEOUT line may end `main=<class>` after `overloaded=no`, never after
   `overloaded=yes`. Name each class. A host-slow member counts toward UNMEASURED, and `main=unavailable` comes with a
   `RATCHET_LANE main-baseline=degraded reason=<r>` line.

### Phase 4 — lane tests (`scripts/pre-push-ratchet-lane.test.sh`)

1. **New Arm 32** for Guard 1 only (rows 1-19), with a ceiling of **12 lane runs**. Use a content-keyed timeout shim. It runs the
   argv and exits 124 when the suite printed `SLOW-MARKER`, else the suite's rc. It exits 1 without running anything
   for a `worktree add` whose argv names `main-baseline`, when the row sets `A32_FAIL_MAIN_ADD=1` (row 5). It exits
   124 after running that add when the row sets `A32_KILL_MAIN_ADD=1` (row 17). The shim logs `$PWD` and `$*`, so a
   row can tell a scratch dispatch from a main dispatch. The branch copy of a suite prints the marker. The main copy
   (committed on the fixture's `origin/main`) prints it or not, per row. Arm 3 builds this fixture shape (a fixture
   repo with an `origin` whose `main` differs from the branch); reuse its helpers. The measured row is
   `466423 ms`, so the default-bound `BB_BOUND` is 699 and differs from `MEMBER_TIMEOUT` (300) (row 12). Rows share
   a run only when no member's verdict can hide another's: one load file per run, and at most one deliberately hard
   member per soft-verdict run. The run-to-row map below is the contract, and the deepen-plan test-design review
   derived it:

   | Run | Rows | Load | Shape and positive controls |
   |---|---|---|---|
   | R1 | 1, 15, harness must-PASS | 1.00/16 | Every member soft: verdict UNMEASURED, exit 3, `host_slow=<exact member count>`. Two different retained paths per member. A shim line with `$PWD` ending `main-baseline` exists |
   | R2 | 9 | 1.00/16 | Member A `main=timeout` (soft), then member B killed at the flat 300 s bound (no row), nothing else hard. B's line ends `overloaded=no` with no `main=`, verdict RED exit 1 |
   | R3 | 2, 3, 4, 10, 11, 12 | 1.00/16 | One RED run, each row read from its own member's `main=` field (`pass`, `absent`, `red`, ...). Row 12 compares the main dispatch bound with the branch dispatch bound (699) |
   | R4 | 5 | 1.00/16 | Two measured TIMEOUT members with `A32_FAIL_MAIN_ADD=1`: exactly one comparison add line in the shim log, one `main-baseline=degraded` line, `main=unavailable` on both members |
   | R5 | 6, 16, 18 | 1.00/16 | `PREPUSH_LANE_BUDGET=600`. Member A (on main) → `main=unchecked` and the `budget=exceeded` line. Member B (added on the branch, dispatched first) → `main=absent` field. Verdict ABORT `retry=load` |
   | R6 | 19 | 1.00/16 | `PREPUSH_LANE_BUDGET=1000` (bound 900): remaining ≥ bound, so the comparison runs (`main=timeout`), its add bounded by the budget left over the bound (1-100 s), not `MEMBER_TIMEOUT` |
   | R12 | 19b | 1.00/16 | The same budget, the add moves a fixture clock 200 s ahead: the post-add re-check reads `main=unchecked`, no main dispatch, ABORT `retry=load` |
   | R13 | 19c | 1.00/16 | The add is scored rc 124: at the ~100 s budget-derived allowance → `main=unchecked`, no degraded line; at the default budget's full 300 s allowance → `main=unavailable` plus `main-baseline=degraded reason=worktree-add`. Review round 2 (TD2-1, TD2-3), on a frozen clock: (a) an rc 1 add at the 100 s allowance → `main=unavailable` (hard); (b) budget 3600, an rc 124 add at the full 300 s allowance → `main=unavailable`; (c) remaining == bound → `main=unchecked` with no add |
   | R7 | 7 | 32.00/16 | One MEASURED member killed overloaded: line ends `overloaded=yes`, no `main=`, exactly one shim line for its path |
   | R8 | 8, 13 | 1.00/16 | An unmeasured branch member and a fast member, both killed: no `main=`, no main dispatch. The positive control is one branch/fast dispatch line each, with `verdict=TIMEOUT … overloaded=no` as the last fields. Row 13 is also pinned by source (below) |
   | R9 | 14 (TERM) | 1.00/16 | Handshake: the main copy touches a file and sleeps. The test sends TERM only once that file exists, then asserts no `main-baseline` worktree or registration remains. The normal-exit half of row 14 rides on R1 |
   | R10 | 17 | 1.00/16 | `A32_KILL_MAIN_ADD=1`: the shim runs the add, then sends `kill -TERM "$PPID"`, so the state stays `attempted` and never reaches `failed`. Assert no `.git/worktrees/main-baseline*` entry remains |
   | R11 | harness RED | 1.00/16 | R3's row-2 member under Arm 27's always-124 shim (member named `*-to.sh`, so it really times out) must show `main=timeout`, so row 2 goes RED for the right reason |

   Each run costs about 3 s, so 11 runs fit inside Phase 4.4's 40 s growth cap with little to spare. Row 15's
   mutant can survive if the two `retain_log` calls land in different seconds. That gives a false pass, never a
   false red, and is accepted.
2. **Arm 30: every Guard 2 row lives here** (bound rows only read `a30_bound` and never kill a member). Row 9 becomes
   `PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800`: it asserts e-509 → 1527 (3 x 509) and
   e-row → 1089 (3 x 363), and its label names #14462. Row 12 (explicit 300 equals the default → 545) stays as it is:
   it is now the regression row proving 300 is a default run. Add a row per single export (COND only, BUDGET only),
   each asserting 3x, in the form of Arm 31's three-export loop. Add the Guard 2 row 6 run (explicit 600 only, COND
   default 900 → 900). Audit `a30_bound`'s `lines=1` invariant: no current Arm 30 row kills a member at
   `overloaded=no` (the only `-to.sh` member runs at load 32.00/16), so no comparison fires there.
3. Raise `MIN_ASSERTED` by the exact dynamic count of new `ASSERTED` increments and extend the recount comment with a
   `#14462` term.
4. **Cost budget, and this PR's own lane run.** The suite was last measured at 108 s and sits on a shard leg in
   `scripts/suite-shard-legs.tsv`. This PR edits the suite, so the ready lane runs it as a measured branch member
   under the 300 s floor bound. If it TIMEOUTs there, main's shorter copy passes and the lane reports branch-red with
   no retry. Measure the suite's wall time before and after the change on the same host, in the same Bash call
   (CTO review finding 4). The suite must grow by **no more than 40 s**. Record both numbers in the PR body. Over that,
   cut or merge Arm 32 runs before shipping.

### Phase 5 — ready path (`plugins/soleur/skills/ship/references/ready-run-wait.md` + fence test)

1. In `members()`, read the main class once per member:
   `MC="$(awk -v m="member=$M" '/^RATCHET_LANE member=/ && $2 == m && $4 == "verdict=TIMEOUT" && $NF ~ /^main=/ { print substr($NF, 6); exit }' "$D/out")"`.
   The branch order becomes (CTO review finding 2: red-on-main keeps precedence over every new line):
   - `UL` set → unchanged `unmeasured member=$M load=$UL` line.
   - red-on-main → unchanged.
   - `MC=timeout` → `READY_LANE host-slow member=$M: main also exceeds its bound on this host; not a branch defect`.
   - `MC=unchecked` → `READY_LANE unmeasured member=$M main=unchecked: not measured; it runs again with the branch fix, no retry now`.
   - `MC=unavailable` → `READY_LANE branch-red member=$M: fix it on the branch (the main comparison could not run: see the main-baseline=degraded line)`.
   - else → unchanged `READY_LANE branch-red member=$M: fix it on the branch`. This covers `MC=pass|red|absent` and
     legacy lines with no `main=`.
2. **Host-slow ladder short-circuit (ruling T5).** In the UNMEASURED arm of the verdict `case`, before `echo "$RETRY"`:
   when the bounds file is non-default (not `""|default`) and `$V` carries `timeout=0 host_slow=[1-9]` (after a space), print
   `READY_LANE retry spent: host-slow; leave the PR a draft` instead of `$RETRY`, and write `host-slow:<bounds>` to
   `$D/bounds`. The existing `*:*` arms (the `spent()` helper, the verdict block's `case` and the launcher's
   `ladder-spent` refusal) then treat the head as spent, with no new branch. The load-gated run would repeat the
   same 3x bounds on a host whose load is already fine, so it could not change the outcome. A first-run (default
   bounds) host-slow UNMEASURED still gets `$RETRY`. An ABORT with `retry=load` keeps today's ladder: a member with
   `main=unchecked` was not measured, and a fresh run may have the budget for the comparison. R35 is unchanged,
   because no retry value moves.
3. Prose, every bullet that lists READY_LANE line kinds (a sentence restating the list is a second definition):
   - The "RED with members" bullet's parenthetical "(a member that went RED, or a TIMEOUT whose member line says
     `overloaded=no` or carries no `load=`)" is rewritten to exclude `main=timeout|unchecked`. The bullet adds the
     `host-slow` line (not a branch defect, asks for nothing) and the `main=unavailable` branch-red variant.
   - The `lane ABORT reason=<r>` bullet's list "`branch-red`, `red-on-main` or `unmeasured member=` lines" gains
     `host-slow`.
   - The UNMEASURED bullet adds that a `host_slow=<n>` field means a measured branch member also timed out on
     `origin/main` under the same bound on this host. Its one retry runs that member under 3x its CI time. A
     host-slow UNMEASURED on the retry ends with `READY_LANE retry spent: host-slow; leave the PR a draft`. Its
     sentence "An `unmeasured member=<m> load=<x>/<n>` line under a RED verdict asks for no retry" becomes "an
     `unmeasured member=<m> load=…` or `… main=unchecked` line under a RED or ABORT verdict asks for no retry". The
     retry exports are not restated (R35).
   - `plugins/soleur/skills/ship/references/rely-on-ci-reply.md` item 5 ("After an overloaded lane run … an
     `UNMEASURED` lane, or an `ABORT` with `retry=load`") adds "or a host-slow measured member".
   - Fence row R48 pins every edit in this item.
4. Fence rows R42-R50: the Guard 3 matrix, R48 (prose pin), R49 (source parity: grep the REAL lane for the single
   `main=$_mc` emitter, grep the verdict block for `$NF ~ /^main=/` and `substr($NF, 6)`, and assert both use the
   token `main=`), R50 (the T5 short-circuit: a raised-bounds UNMEASURED with `timeout=0 host_slow=1` prints the
   retry-spent line and writes `host-slow:` to the bounds; with `timeout=1 host_slow=1` it prints the load-wait line).
   Add GU32 and up (paired producer and consumer mutants). Raise `FLOOR` and update its recount comment.
5. Run `bash plugins/soleur/test/ci-head-verdict.test.sh` (last measured 363 s; it extracts the verdict block) and the
   fence suite.
6. `lefthook.yml`: the ratchet-lane comment ("UNMEASURED, exit 3: only members killed at their timeout on an
   overloaded host") adds "or a measured branch member whose suite also times out on origin/main".

### Phase 6 — ADR-242 amendment

Add `## Amendment — 2026-12-21 (#14462)` to ADR-242, and add its line to the frontmatter amendment list. It says:
the main comparison and its classes, the 3x non-default bound (superseding #14319 T10's "explicit is only a floor" on
non-default runs), the `host_slow=` field, the `retry=load` widening, and the ready-path host-slow line. Point at this
branch's decision-challenges.md for the rulings, as the #14319 amendment does.

## Files to Edit

- `scripts/pre-push-ratchet-lane.sh`: Phases 1-3.
- `scripts/pre-push-ratchet-lane.test.sh`: Phase 4.
- `plugins/soleur/skills/ship/references/ready-run-wait.md`: Phase 5.1-5.3.
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`: Phase 5.4.
- `plugins/soleur/skills/ship/references/rely-on-ci-reply.md`: Phase 5.3 (item 5 wording).
- `lefthook.yml`: Phase 5.6 (the ratchet-lane comment).
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`:
  Phase 6.

## Files to Create

None in code. The pipeline adds this plan, `knowledge-base/project/specs/feat-one-shot-14462-ratchet-lane-host-slow-timeout/tasks.md`,
`decision-challenges.md` and session-state in the same directory, and any regenerated KB index the ship
pipeline writes. A diff-scope check must allow those. `scripts/suite-durations.tsv` is NOT edited. PR #14447 and
PR #14448 are NOT touched.

## Open Code-Review Overlap

One open scope-out touches these files: #14072 (P3 residuals from the PR #13966 escalated review). It names
`scripts/pre-push-ratchet-lane.sh` and `ready-run-wait.md`. Searched with `gh issue list --label code-review --state open`
(113 issues) and a `jq contains` match for each path in Files to Edit.

- #14072, **Acknowledge.** Its items cover the workflow-consumer selector, its tests, and ready-flow wording gaps
  (ARCH-E1/E2/E3, PAT-3, AN-ESC-*). None of them is the branch-tier bound or the TIMEOUT classification. The closest
  item is ARCH-E2/PAT-3 (wording of `unmeasured member=` lines). This plan reuses that existing wording for
  `main=unchecked` on purpose, per ruling E2, and does not reword it, so #14072 stays the single place that wording
  is decided.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-242 (Phase 6). This changes a recorded lane contract: the classification of a branch-tier TIMEOUT, the
bound formula, the receipt grammar and the ready-path reading. Earlier changes to the same contract (#13762, #14319,
#14399) were each recorded as ADR-242 amendments. No new ADR ordinal.

### C4 views

No C4 impact. I read all three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`,
`spec.c4`). The ratchet lane is local developer tooling and is not modelled. The only ratchet mentions are the
plugin's `lint-ratchet` user-repo surface (model.c4 element `plugins/soleur/`), which this change does not touch.
External human actors: none new (the operator already runs the lane). External systems or vendors: none (no new
egress; `origin/main` is already fetched by the lane). Containers or data stores: none (a second temporary git
worktree under the lane's own scratch parent, removed on exit). Actor-to-surface access relationships: unchanged.
`bash plugins/soleur/test/c4-count-parity.test.sh` ran green at plan time (`Failed: 0`).

### Sequencing

The amendment describes the shipped behaviour and lands in the same PR.

## Observability

This changes local developer tooling (repo-root `scripts/`, a plugin reference doc). It adds no server, cron or
infra surface. The signal is the lane's own receipt, which already lands in the worktree-local
`.git/ratchet-ready/out` file that the ready block reads.

```yaml
liveness_signal:
  what: the RATCHET_LANE member line of a measured branch-tier TIMEOUT ends main=<class>; a degraded comparison prints RATCHET_LANE main-baseline=degraded reason=<r>
  cadence: every lane run that kills a measured branch-tier member at load1 <= cores
  alert_target: the READY_LANE line the ready-run-wait.md verdict block prints (host-slow / unmeasured main=unchecked / branch-red)
  configured_in: scripts/pre-push-ratchet-lane.sh (main_baseline, tally_member, verdict section); plugins/soleur/skills/ship/references/ready-run-wait.md members()
error_reporting:
  destination: the lane's stdout receipt (and its exit code 1/2/3), retained member and main-baseline logs under .git/ratchet-lane/
  fail_loud: true — an unavailable comparison is hard (branch-red with a named cause), never silently soft
failure_modes:
  - mode: comparison worktree cannot be created
    detection: RATCHET_LANE main-baseline=degraded reason=worktree-add|no-origin-main and main=unavailable on the member line
    alert_route: READY_LANE branch-red … (the main comparison could not run …)
  - mode: lane budget too short to run the comparison
    detection: main=unchecked on the member line and verdict=ABORT … reason=budget-exceeded retry=load
    alert_route: READY_LANE retry or load-wait line (the existing ladder)
  - mode: main comparison worktree left behind
    detection: git worktree list shows no prepush-lane.*/main-baseline entry after the lane exits (Arm 32 cleanup row)
    alert_route: the lane suite fails in CI's required test context
logs:
  where: stdout receipt; .git/ratchet-ready/out for ready runs; retained logs under .git/ratchet-lane/ (member-branch-*.log and member-main-*.log)
  retention: until the next ready run of the same worktree overwrites out; retained logs follow the existing retain_log policy
discoverability_test:
  command: grep -c 'say "main-baseline=degraded reason=' scripts/pre-push-ratchet-lane.sh
  expected_output: "1"
```

## Guard Contract

### Guard 1 — main comparison decides a measured branch-tier TIMEOUT

**Property.** A branch-tier member killed at its measured-derived bound with `overloaded=no` is reported as a branch
defect if and only if the same suite path, run from `origin/main` on the same host under the same bound and env,
finishes inside that bound. If main is absent, RED or cannot be run, the member stays a defect.

**Assembly.** One chokepoint produces it: the TIMEOUT arm of the branch-touched dispatch loop in
`scripts/pre-push-ratchet-lane.sh` (after `timeout_load`, guarded by `TL_OVER == 0 && -n "$BB_MEASURED"`), which
calls `main_baseline`, copies `MB_CLASS` into the loop-local `_mc` (reset at the top of every branch iteration), and
appends `main=$_mc`. One chokepoint consumes it: `tally_member`'s 5th argument. `tally_member` is shared by BOTH
dispatch loops, and only the branch loop passes that argument. Downstream readers of
the counters: the budget-ABORT `retry=load` predicate and the UNMEASURED predicate. Downstream readers of the field:
`members()` in ready-run-wait.md (Guard 3). The fast/conditional loop must never call `main_baseline`.

**Mutation matrix:**

| # | Mutation (design-derived) | Expected |
|---|---|---|
| 1 | Drop `members_host_slow` from the soft side of `tally_member` (host-slow counted hard) | RED — row "branch TIMEOUT + main TIMEOUT → `main=timeout`, verdict UNMEASURED, exit 3, `host_slow=1`" fails |
| 2 | Classify every comparison as `timeout` (ignore main's rc) | RED — row "branch-only slowdown: main copy finishes → `main=pass`, verdict RED, exit 1" fails |
| 3 | Treat a missing main file as `timeout`/soft | RED — row "suite added on the branch → `main=absent`, RED" fails |
| 4 | Map a main rc 1 to `timeout` | RED — row "main copy exits 1 → `main=red`, RED" fails |
| 5 | Make a failed `worktree add` soft (`unchecked`), or retry a failed add for the next member | RED — run R4 "two measured TIMEOUT members, the shim fails the comparison's `worktree add` (`A32_FAIL_MAIN_ADD=1`) → one add line in the shim log, one `main-baseline=degraded reason=worktree-add` line, `main=unavailable` on both, RED" fails |
| 6 | Skip the budget check (run the comparison regardless) | RED — row "`PREPUSH_LANE_BUDGET=600` (non-default, so the bound is min(900, 1398) = 900; 600 < 900 + 300) → `main=unchecked`, `RATCHET_LANE budget=exceeded cap=` printed, `verdict=ABORT … reason=budget-exceeded retry=load`, exit 2, and the shim log has no main dispatch line" fails. Run the "remaining ≥ bound" rows at the default budget |
| 7 | Run the comparison on an `overloaded=yes` TIMEOUT (the guard's own dispatch predicate widened) | RED — run R7 "a MEASURED member killed at load 32.00/16 → line ends `overloaded=yes` with no `main=`, exactly one shim line for the path" fails. The member must be measured, or the `BB_MEASURED` check would hide the mutant |
| 8 | Run the comparison for an unmeasured (flat 300 s) member | RED — row "no table row → TIMEOUT stays RED with no `main=` field and no main dispatch" fails |
| 9 | Reorder: move the `_mc=""` reset out of the branch loop (before it), or pass the global `MB_CLASS` instead of `_mc` (stale lifetime) | RED — row "member A (branch) `main=timeout`, then member B a later branch member killed at the flat bound → B is hard RED with no `main=`" fails (observes B's classification inside the window where A's value is live) |
| 10 | Second member after a compliant first: stop comparing after the first qualifying member | RED — row "two measured branch members both killed; A's main times out, B's main passes → A `main=timeout`, B `main=pass`, RED, and two main dispatch lines" fails |
| 11 | Comparison runs `$SCRATCH` instead of `$MAIN_WT` | RED — row 2 fails: the scratch copy prints the marker, so `main=timeout` appears where `main=pass` is required. The shim's `$PWD` field must name `main-baseline` |
| 12 | Comparison runs under `MEMBER_TIMEOUT` instead of `BB_BOUND` | RED — row "the main dispatch shim line carries the same bound as the branch dispatch: 699" fails. Arm 32's fixture row is `466423 ms`, so the default-bound `BB_BOUND` (699) differs from `MEMBER_TIMEOUT` (300) and the mutant cannot survive |
| 13 | Call `main_baseline` from the fast/conditional loop too | RED — a source pin: exactly one `main_baseline` call site in the lane, inside the branch-touched loop (before `__DISPATCH_BLOCK_END__`, after the `branch_bound "$bf"` call). The behaviour row in run R8 is the positive control: a fast member killed at 1.00/16 shows no `main=` and no main dispatch. A behavioural mutant alone is ill-defined, because the fast loop runs before `BB_MEASURED` is ever set |
| 14 | Delete the `MAIN_WT` arm of `cleanup()` | RED — row "after a run that created the comparison worktree, `git -C <fixture> worktree list --porcelain` names no `main-baseline` path and its registration is pruned" fails; same check after a TERM-signalled run |
| 15 | Retain the main log under `$bname` (the branch log's name) | RED — row "a `main=timeout` member prints two `retained-log=` lines with two DIFFERENT existing paths, one holding the main copy's sentinel and one the branch copy's" fails |
| 16 | Drop the caller's `budget=exceeded` say line on the `unchecked` break | RED — row 6 also asserts `RATCHET_LANE budget=exceeded cap=` is printed |
| 17 | Set `MAIN_WT_STATE=attempted` only after a successful add (or drop the post-`rm -rf` prune) | RED — run R10 "the shim runs the comparison's `worktree add` and then sends `kill -TERM $PPID` (`A32_KILL_MAIN_ADD=1`), so the state is never `failed` → after exit `.git/worktrees/` holds no `main-baseline*` entry" fails. A plain failed add would set `failed` (non-empty) and prune anyway, so it cannot kill this mutant |
| 18 | Reorder: check the budget before `rev-parse` / `cat-file -e` | RED — row "a suite added on the branch, `PREPUSH_LANE_BUDGET=600` → `main=absent`, RED exit 1 (not `unchecked`/ABORT), and no main worktree was created" fails |
| 19 | Reserve `MEMBER_TIMEOUT` for the first add on top of the bound (or bound the add by `MEMBER_TIMEOUT` instead of `min(MEMBER_TIMEOUT, remaining - bound)`) | RED — run R6 "`PREPUSH_LANE_BUDGET=1000` (bound 900, remaining ≥ 900) → `main=timeout`, one add bounded at 1-100 s" fails |
| 19b | Drop the post-add budget re-check | RED — run R12 "the add leaves less than the bound → `main=unchecked`, no main dispatch" fails |
| 19c | Class an add killed at its budget-derived bound `unavailable` (or class every killed add `unchecked`) | RED — run R13's first row (`main=unchecked`, no degraded line) fails (or its default-budget row, `main=unavailable` at a 300 s add bound). Review round 2: dropping the rc 124/137 half reds R13 (a); keying on the bounds mode instead of the allowance reds R13 (b); deleting the allowance-below-1 s guard reds R13 (c) |

**Harness rows.** Suite edit that must RED: replace the content-keyed shim with Arm 27's always-124 shim (run R11).
Row 2's member is named `*-to.sh`, so under that shim it really times out on both trees, and row 2 fails because
`main=timeout` appears where `main=pass` is required. That proves the shim must tell the trees apart. Every
absence assertion (no `main=`, no main dispatch, no `main-baseline` left) is paired with a positive control in the
same run (see the run-to-row map). Must-PASS
non-canonical input: a measured member whose repo path holds a dot-and-dash-heavy name (`scripts/a.b-c_d.test.sh`)
with its row keyed by run_suite label, not path, run at load `0.50/16`. It must still get `main=timeout` and
UNMEASURED (it differs from the canonical row only in ways the contract permits).

**Anchor.** No stored value is compared. The classification reads live exit codes.

**Exit sites relative to the first write.** The first write into the operator's repository is the comparison's
`worktree add` (a `.git/worktrees/<name>` registration). Exits after it: normal completion; `set -e` abort; `abort()`;
`assert_fixture_dir` FATAL; HUP/INT/TERM (trapped to `exit`). Every one of them reaches the EXIT trap, so each must
reach `cleanup()`'s `MAIN_WT` arm. Preconditions that must resolve before the write: `MAIN_WT` is asserted with
`assert_fixture_dir`, `origin/main` resolves (otherwise `unavailable`, with no write), the file exists on main
(otherwise `absent`, with no write), and the budget allows it (otherwise `unchecked`, with no write).
`MAIN_WT_STATE=attempted` is set before the add, so `cleanup()` prunes after `rm -rf "$PARENT"` even when the add was
killed half-way. Rows 5, 14, 17 and 18 cover the no-write, write-then-exit and killed-add cases.

### Guard 2 — lifted bound on non-default runs

**Property.** A measured branch-tier member runs under `min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s)))` when all
three bounds are default. When any one of MEMBER_TIMEOUT, COND_TIMEOUT or LANE_BUDGET is non-default, it runs under
`min(COND_TIMEOUT, max(B, 3 x measured_s))`. An explicit MEMBER_TIMEOUT below 300 is used verbatim.

**Assembly.** One chokepoint: `branch_bound()`, whose result is the only bound passed to the branch dispatch's
`run_bounded`, and so to the comparison too. The non-default predicate is the variable `BOUNDS_DEFAULT`, computed
once and shared with the UNMEASURED hint split, so the two cannot disagree.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Keep 1.5x on non-default runs | RED — row "retry exports (600/1800/3600), 466000 ms → bound 1398" fails |
| 2 | Apply 3x on default runs | RED — the existing Arm 30 shared-fixture rows (545, 764-style values at default bounds) fail |
| 3 | `BOUNDS_DEFAULT` computed from MEMBER_TIMEOUT only (own dispatch narrowed) | RED — the per-export loop rows "COND_TIMEOUT=1800 only → 3x" and "BUDGET=3600 only → 3x" fail |
| 4 | Explicit MEMBER_TIMEOUT=2 goes through 3x | RED — Arm 30 row 7 (verbatim 2) fails |
| 5 | Treat explicit 300 (equal to the default) as non-default | RED — Arm 30 row 12 (545) fails |
| 6 | Drop the COND_TIMEOUT cap on the 3x arm | RED — row "explicit 600 only (COND default 900), 509000 ms → 900" fails |
| 7 | Second member: the first member's derived bound `_b` reused for the second | RED — row 9 reads 1527 twice instead of 1527 and 1089 |

### Guard 3 — the ready path reads the comparison

**Property.** The ready verdict block never prints `branch-red` for a member whose lane line ends `main=timeout` or
`main=unchecked`. It prints the host-slow or unmeasured line instead. Every other TIMEOUT with `overloaded=no` (any
other `main=` value, or no field) still prints branch-red, and `main=unavailable` says the comparison could not run.

**Assembly.** One chokepoint: `members()` in the `ready-ratchet-lane-verdict` block of ready-run-wait.md. RED and
ABORT-with-red runs both route to it. The `MC` awk read keys on `$2`, `$4` and `$NF` exactly like the existing `UL`
read.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the `MC=timeout` branch | RED — R42 "RED with a host-slow member and a RED member → one host-slow line, one branch-red line for the RED member, no branch-red for the host-slow one, no retry line" fails |
| 2 | Map `MC=unchecked` to host-slow | RED — R43 "ABORT red>0 without retry=load, member `main=unchecked` → the unmeasured main=unchecked line" fails |
| 3 | Map `MC=unavailable` to the plain branch-red line | RED — R44 "`main=unavailable` → branch-red line naming the comparison" fails (exact-line match) |
| 4 | Read `main=` from any field instead of `$NF` | RED — R45 "a real member line `RATCHET_LANE member=X tier=branch verdict=TIMEOUT seconds=9 main=timeout overloaded=no` (main= present but not last) → plain branch-red" fails. The R34 indented look-alike form cannot kill this mutant, because the `/^RATCHET_LANE member=/` anchor already rejects it |
| 5 | Second member after a compliant first: `exit` after the first host-slow member | RED — R46 "two host-slow members + one RED → two host-slow lines" fails |
| 6 | `MC=pass` treated as soft | RED — R47 "`main=pass` → plain branch-red" fails |
| 7 | Producer/consumer pairing: change the lane's field spelling to `baseline=timeout` | RED — R49 (source parity between the lane's single `main=$_mc` emitter and the verdict block's `$NF ~ /^main=/` read) and Arm 32 row 1 both fail (GU32). A `lane_says` row alone cannot see this, because the fence stubs the lane |
| 8 | Move the `MC=timeout` branch above red-on-main | RED — R46b "a `main=timeout` member also named in main's failed ci.yml log → `red-on-main` line, no host-slow line" fails |
| 9 | Drop the T5 short-circuit, or apply it on default bounds | RED — R50 "raised bounds, `timeout=0 host_slow=1` → `READY_LANE retry spent: host-slow; leave the PR a draft` and `$D/bounds` starts `host-slow:`; default bounds, same verdict → the `READY_LANE retry:` line; raised bounds, `timeout=1 host_slow=1` → the load-wait line" fails |

R19 and R28 stay unchanged. Their fixtures have no `main=` field, so they remain the regression rows for legacy and
flat-bound TIMEOUTs.

## User-Brand Impact

**If this lands broken, the user experiences:** a PR in the ship ready path is wrongly held as a draft (a branch-red
or unmeasured line where the branch is fine), or a real slowdown in a heavy suite is not flagged before ready. The
required `test` context in CI is still the merge gate (ADR-183), so a broken lane cannot merge bad code.

**If this leaks, the user's data / workflow / money is exposed via:** nothing user-facing. The lane runs locally
against the operator's own checkout, reads no credentials (members run under `env -i` with the existing allowlist),
and adds no egress. The second worktree is a detached `origin/main` checkout under the lane's own scratch parent,
removed on exit.

**Brand-survival threshold:** none

- threshold: none, reason: local pre-ready developer tooling. No sensitive path is touched (none of the diff paths
  match the preflight `SENSITIVE_PATH_RE`), and CI's required test context remains the merge gate.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO ruled the design (D2 plus a lifted bound) and three edge cases (E1-E3) on 2026-12-21. See
decision-challenges.md. Risks it named, now in this plan: one extra bound of wall clock per affected member (the
first run often ends in a budget ABORT, then the retry); a host that cannot finish main within 3x CI still ends a
draft (accepted); main-vs-main run noise near the bound can read branch-red (accepted residual, see Risks).

Product/UX Gate: not applicable. No UI surface file is in Files to Edit or Files to Create, and the change is
CLI/receipt text for an agent-run fence.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Fix how the lane derives branch-tier bounds (and/or how it classifies them) so that a host slower than CI is not reported as a branch defect." [issue #14462] | Phases 1-3 (classification + lifted bound) | mapped |
| 2 | "Do not hand-edit `scripts/suite-durations.tsv`" [issue #14462] | Files to Create note; Cut List | mapped |
| 3 | "A lane run on a host where main also exceeds the derived bound does not print `branch-red` for that member." [issue #14462] | Guard 1 row 1, Guard 3 R42; AC1 | mapped |
| 4 | "Mutation rows: (1) a slow-host timeout with main also slow is not read as branch-red; (2) a branch-only slowdown is still branch-red." [issue #14462] | Guard 1 rows 1 and 2 (Arm 32); AC2, AC3 | mapped |
| 5 | "implement exactly that ruling. Ship it as its own PR and merge it." [brief] | this branch's PR, ships alone | mapped |
| 6 | "never run any relay stage (including the Tier-B seed apply/verify into soleur-infra-privileged/prd) without the owner's explicit go quoting the exact command." [brief] | Non-goals; no relay stage in any phase | mapped |
| 7 | "PR #14447 and #14448 are separate PRs; do not touch them in this run." [brief] | Files to Create note; Non-goals | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Main comparison (Phase 1) | "(a) Make a TIMEOUT that main also hits on this host classify as unmeasured/host-slow, not branch-red." | asked |
| Lifted 3x bound (Phase 2) | "(b) Make the documented retry's explicit timeout override the derived branch-tier bound, so one retry at about 1200 s clears this case." | asked |
| `host_slow=` / `retry=load` widening (Phase 3) | — | inferred — justification: without it a host-slow-only run would not read UNMEASURED or reach the retry, so ask 3 would hold while the PR still never reaches PASS (the issue's "Blocks #14447 … until a lane PASS") |
| ready-run-wait.md `members()` + prose (Phase 5) | "`ready-run-wait.md` sends the member to \"branch-red: fix it on the branch\", but there is nothing on the branch to fix." | asked |
| ADR-242 amendment (Phase 6) | — | inferred — justification: rule `wg-architecture-decision-is-a-plan-deliverable` (soleur:plan skill Phase 2.10). The recorded lane contract changes, and #13762, #14319 and #14399 each amended ADR-242 for the same contract |
| Host-slow ladder short-circuit (Phase 5.2) | — | inferred — justification: ruling T5 (CTO, plan-review devex seat). Without it a host-slow retry spends about 47 minutes on a load-gated run that repeats the same bounds and cannot change the outcome |
| `lefthook.yml` / `rely-on-ci-reply.md` wording | — | inferred — justification: both restate the UNMEASURED cause list. A restated list that misses host-slow becomes a second, wrong definition |

### Split Assessment

- Subsystems touched: 3 — `scripts/` + `lefthook.yml` (lane, its suite, its hook comment), `plugins/soleur/skills/ship` +
  `plugins/soleur/test` (ready fence), `knowledge-base/engineering/architecture` (ADR)
- Planned files: 7 | Estimated changed lines: ~600 (about 130 lane, 280 lane tests, 45 docs, 120 fence tests, 25 ADR)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The lane producer and the ready-block consumer must land together (Guard 3 row 7).

## Non-Goals

- #14437 (a TIMEOUT under sibling-session load at the flat bound, per-member selection re-derivation): out of scope.
  The flat-bound TIMEOUT stays hard (T4).
- Changing the retry exports, the load-wait ladder, wait caps or `COND_TIMEOUT`/`LANE_BUDGET` defaults.
- Any relay stage, including the Tier-B seed apply/verify into `soleur-infra-privileged/prd`. Nothing in this plan
  runs one.
- PR #14447 and PR #14448.

## Risks

- **Main-vs-main noise near the bound.** If main finishes just inside the bound on one run while the branch is just
  over it, the member reads branch-red. The evidence (131 vs 129 PASS rows at 699 s) shows the two trees run at nearly
  the same per-row cost. A near-bound split is reported, not hidden. The required CI `test` context still decides the
  merge.
- **Wall clock.** The first run on a slow host spends up to two bounds on that member (699 + 699). At the default
  `LANE_BUDGET=1800`, the comparison runs only if the lane is at most 1100 s in when the branch member is killed (the
  remaining budget must hold the bound plus at least 1 s for the worktree add, whose bound is the rest of the
  remainder up to `MEMBER_TIMEOUT`, and still hold the bound once the add finishes).
  Past that the member is `main=unchecked`: still soft, but the lane ends `ABORT … reason=budget-exceeded retry=load`,
  not UNMEASURED. Either verdict sends the ready block to the same `READY_LANE retry:` line, so the Overview's flow
  holds through either path. Arm 32 pins both paths (remaining budget above vs below the bound). The retry fits 1398 + 1398 inside 3600, provided the member is killed within 2201 s of the
  retry's start (it starts within about 803 s).
- **A host-slow retry ends the ladder (T5).** If the raised-bounds retry is also host-slow (main fails at 1398 s
  too), the verdict block prints `READY_LANE retry spent: host-slow; leave the PR a draft` and skips the load-gated
  run. Such a host cannot finish main within 3x CI and so cannot vouch for the branch (T1 dissent). The PR waits
  for CI or a faster host.
- **Push-hook wait.** `lefthook.yml` and `scripts/hooks/pre-push` run the lane on every push. A measured branch member
  that TIMEOUTs at `overloaded=no` now costs one more bound (up to 900 s) for the comparison. Exit 1 and exit 3 both
  still block the push, so the comparison changes the diagnosis, not the push outcome. The ADR amendment states this.
- **This PR's own lane run.** The PR edits `scripts/pre-push-ratchet-lane.test.sh` (measured 108 s, bound 300 s). On a
  host more than about 2.7x slower than CI, the grown suite could TIMEOUT while main's shorter copy passes, and the
  lane would report branch-red. Phase 4.4's growth budget (no more than 40 s, measured) keeps headroom. The verdict is
  honest anyway: on that host the branch's suite really is slower than main's.
- **A real hang on a measured member** costs one extra bound (the comparison) before branch-red, and only when main
  also hangs. Otherwise main passes and the branch-red is immediate.

## Plan Review Dispositions

Panel: soleur:engineering:review:architecture-strategist and soleur:engineering:review:code-simplicity-reviewer
(detect-stack: `rails=no typescript=no source=plan`), plus soleur:engineering:cto on the devex lens. All findings
were classified technical or mechanical and applied. None was taste or user-challenge, so nothing was routed to the
operator.

- Architecture: checks reordered so an impossible comparison is never soft (Guard 1 row 18); push-hook consumer
  added (`lefthook.yml`, Risks, ADR); source-parity row R49 replaces a cross-check the stubbed fence could not do;
  budget rows use the 900 s non-default bound; `host_slow=` inlined into the existing verdict lines; stale comments
  and `rely-on-ci-reply.md` item 5 listed; `assert_fixture_dir` and a silenced add for the comparison.
- CTO devex: T5 ladder short-circuit; red-on-main precedence (R1); Guard 2 rows deduplicated and Arm 32 capped at 12
  runs; this PR's own suite-growth budget (40 s); the RED/ABORT unmeasured sentence; the add time counted in the
  budget check (Guard 1 row 19).
- Simplicity: accepted and rejected cuts are recorded as R2 in decision-challenges.md.
- Standing check `cq-ac-must-not-depend-on-concurrent-sessions`: AC10 no longer asserts a host-load-dependent lane
  PASS.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [ ] AC1: A lane run where a measured branch-tier member TIMEOUTs at `overloaded=no` and the same suite also TIMEOUTs
  on `origin/main` under the same bound prints no `branch-red` for that member. The member line ends
  `overloaded=no main=timeout`, the verdict is `UNMEASURED … host_slow=1 …`, exit 3, and the ready block prints
  `READY_LANE host-slow member=<m>: …` or the retry line, never `READY_LANE branch-red member=<m>` (Arm 32 row 1,
  fence R42).
- [ ] AC2: Mutation row (1), a slow-host timeout with main also slow, is not read as branch-red: Guard 1 row 1 and
  Guard 3 row 1 each drive their suite RED when the soft classification is removed.
- [ ] AC3: Mutation row (2), a branch-only slowdown, is still branch-red: with the main copy finishing inside the
  bound, the member line ends `main=pass`, the verdict is RED with exit 1, and the ready block prints the plain
  branch-red line (Arm 32 row 2, fence R47).
- [ ] AC4: On a run with the retry exports (600/1800/3600), a member measured at 466423 ms runs under 1398 s. At
  default bounds it runs under 699 s. Each single non-default export alone selects 3x (Arm 30 / Arm 32 Guard 2 rows).
- [ ] AC5: `main=absent`, `main=red`, `main=unavailable` (with `RATCHET_LANE main-baseline=degraded reason=<r>`) are
  hard. `main=unchecked` is soft and ends the lane `ABORT … reason=budget-exceeded retry=load` (Guard 1 rows 3-6, 17).
- [ ] AC6: No comparison runs for an `overloaded=yes` TIMEOUT, an unmeasured (flat-bound) branch member, or any
  fast/conditional member (Guard 1 rows 7, 8, 13).
- [ ] AC6b: Row order holds: an impossible comparison (`origin/main` unresolved, or the file absent on main) reads
  `unavailable`/`absent` even with a budget below the bound, never `unchecked` (Guard 1 row 18). A `main=timeout`
  member named in main's failed ci.yml log prints `red-on-main`, not host-slow (Guard 3 row 8).
- [ ] AC6c: On a raised-bounds run, an UNMEASURED with `timeout=0 host_slow=1` makes the ready block print
  `READY_LANE retry spent: host-slow; leave the PR a draft` and write `host-slow:` to `$D/bounds`. A default-bounds run
  prints `READY_LANE retry:` (R50).
- [ ] AC7: After any lane exit (normal or TERM), `git worktree list --porcelain` in the fixture names no
  `main-baseline` worktree (Guard 1 row 14).
- [ ] AC8: Every existing row in `scripts/pre-push-ratchet-lane.test.sh`, `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
  and `plugins/soleur/test/ci-head-verdict.test.sh` passes. Arm 30 row 9 is re-baselined (1527/1089 under COND 1800).
  R19, R27, R28 and R35 are unchanged, and both anti-vacuity floors are raised to the exact new counts.
- [ ] AC9: `scripts/suite-durations.tsv` is unchanged in the diff (`git diff --name-only origin/main...HEAD -- scripts/suite-durations.tsv`
  prints nothing), and ADR-242 carries `## Amendment — 2026-12-21 (#14462)`.
- [ ] AC10: CI's required `test` check is green on the pushed head. A local lane PASS in the ship ready path is
  reported, not asserted here, because host load decides it. The deterministic claims behind it are AC1-AC4
  (plan-review standing check `cq-ac-must-not-depend-on-concurrent-sessions`).

## Test Scenarios

- Arm 32 (new, at most 12 lane runs): Guard 1 rows 1-19 plus the harness rows. Content-keyed shim that logs `$PWD`
  and argv. The budget rows drive "remaining" with `PREPUSH_LANE_BUDGET` against the 900 s non-default bound, because
  the shim returns at once.
- Arm 30: every Guard 2 row (row 9 re-baselined, the per-export 3x rows, the COND-cap row).
- Fence R42-R50 (with R46b) plus GU32 and up (paired producer and consumer mutants).
- Run the affected gates: `bash scripts/pre-push-ratchet-lane.test.sh` (last measured 108 s),
  `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh` (89 s), `bash plugins/soleur/test/ci-head-verdict.test.sh`
  (363 s), then CI's required `test` check on the pushed head.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6.
- Do not print a comparison log's tail. Its output is not a verdict, the same as a killed member's.
- The `main=` field must stay the member line's LAST field. The ready block keys on `$NF`. A future field appended
  after it would silently turn every host-slow member back into branch-red.
- `tally_member` takes the main class as an explicit 5th argument from the branch loop's loop-local `_mc`. It never
  reads the `MB_CLASS` global (Guard 1 row 9).
