# Tasks — fix(ratchet-lane): host-slow branch-tier TIMEOUT (#14462)

Plan: `knowledge-base/project/plans/2026-12-21-fix-ratchet-lane-branch-bound-host-slower-than-ci-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-14462-ratchet-lane-host-slow-timeout/decision-challenges.md`

## 1. Setup

- 1.1 Measure `bash scripts/pre-push-ratchet-lane.test.sh` wall time on this host BEFORE any change (last measured
  108 s). Record it for the PR body (plan Phase 4.4).
- 1.2 Re-read the Guard Contract matrices (Guards 1-3). They are the test source of truth.

## 2. Tests first (RED)

- 2.1 `scripts/pre-push-ratchet-lane.test.sh`: add Arm 32 (Guard 1 rows 1-19 + harness rows, at most 12 lane runs,
  content-keyed shim logging `$PWD` and argv, `A32_FAIL_MAIN_ADD` / `A32_KILL_MAIN_ADD` switches, measured row
  466423 ms).
  Follow the plan's run-to-row map (Phase 4.1) exactly: R1 rows 1+15+harness (all soft, exact `host_slow=`);
  R2 row 9 alone; R3 rows 2, 3, 4, 10, 11, 12 (one RED run); R4 row 5 (two measured members); R5 rows 6+16+18;
  R6 row 19; R7 row 7 (measured member, load 32.00); R8 rows 8+13; R9 row 14 (TERM with a handshake file);
  R10 row 17 (`A32_KILL_MAIN_ADD`, TERM right after the add); R11 the always-124 harness check (member `*-to.sh`).
  Pair every absence assertion with a positive control. Row 13 is a source pin, not a behaviour mutant.
- 2.2 Arm 30: re-baseline row 9 (600 + COND 1800 → 1527 / 1089). Add the per-export 3x rows and the COND-cap row
  (Guard 2).
- 2.3 `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`: add R42-R50 + R46b, plus GU32 and up.
- 2.4 Confirm the new rows fail against the unchanged code.

## 3. Core implementation (GREEN)

- 3.1 `scripts/pre-push-ratchet-lane.sh` Phase 1: `MAIN_WT` / `MAIN_WT_STATE`, prune after `rm -rf "$PARENT"` in
  `cleanup()`, `main_baseline` (order: failed-state → rev-parse → cat-file → budget incl. add allowance → add → run),
  retained `${bname}.main-baseline` log, `main=$_mc` field, `tally_member` 5th arg + `members_host_slow`, budget-stop
  say line + break.
- 3.2 Phase 2: `BOUNDS_DEFAULT` variable, 3x arm in `branch_bound`.
- 3.3 Phase 3: inline `host_slow=` in both UNMEASURED lines, widened `retry=load`, every stale comment rewritten.
- 3.4 Phase 5: `ready-run-wait.md` `members()` (order UL, red-on-main, timeout, unchecked, unavailable, else), the T5
  short-circuit with `host-slow:` written to `$D/bounds`, prose bullets; `rely-on-ci-reply.md` item 5;
  `lefthook.yml` comment.
- 3.5 Phase 6: ADR-242 `## Amendment — 2026-12-21 (#14462)` + its frontmatter line.

## 4. Verification

- 4.1 Run `bash scripts/pre-push-ratchet-lane.test.sh` and measure wall time AFTER. Growth must be no more than 40 s;
  otherwise merge Arm 32 runs.
- 4.2 Run `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh` (last measured 89 s).
- 4.3 Run `bash plugins/soleur/test/ci-head-verdict.test.sh` (last measured 363 s; extracts the verdict block).
- 4.4 Raise `MIN_ASSERTED` and `FLOOR` to the exact new counts and update the recount comments.
- 4.5 `python3 scripts/lint-guard-contract.py <plan>`. Check that `git diff --name-only origin/main...HEAD -- scripts/suite-durations.tsv`
  prints nothing.
- 4.6 CI's required `test` check on the pushed head.

## 5. Ship constraints

- Ship as its own PR. `Closes #14462` goes in the PR body.
- Do not touch PR #14447 or PR #14448.
- Run no relay stage, including the Tier-B seed apply/verify into `soleur-infra-privileged/prd`.
