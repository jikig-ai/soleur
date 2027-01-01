---
title: "ADR-238: TEST_GROUP taxonomy carries the CI matrix topology — a new group is a new job, not a new filter"
status: Accepted
date: 2026-09-22
supersedes: []
amends:
  - ADR-183
tags: [ci, test-sharding, fail-closed, matrix]
---

# ADR-238: TEST_GROUP taxonomy carries the CI matrix topology — a new group is a new job, not a new filter

## Status

Accepted — 2026-09-22. Implements the `test-scripts` leg-balance fix for
#8006; the positional-sharding diagnosis it sits on is #7931.

## Context

`test-scripts (2/3)` measured 31–39 minutes on every sampled CI run while legs
1 and 3 finished in 11–15. Three causes, all measured:

1. `scripts/test-all.sh` runs its ~480 registered bash suites serially per leg.
2. `SCRIPTS_SHARD=k/K` assigns suites to legs positionally by registration
   ordinal — leg membership is a positional accident, and the three heaviest
   suites (`tests/scripts/registry-gate-mutation-battery` 523 s,
   `scripts/battery-tag-authorship-mutations` 380 s,
   `.github/scripts/test/run-all.sh` 371 s) had landed on the same leg.
3. The battery is a floor: no value of K beats the longest single suite, and
   simulation over the CI-measured suite timings showed K=5 still yielding a
   ~21.5-minute worst leg and K=8 a ~13.6-minute one.

Duration-aware partition (LPT) was evaluated and rejected: the shard
chokepoint cannot compute it (assignment happens inside a per-leg runner
invocation with no cross-leg coordination channel), and a weights table would
be a second, driftable copy of the suite registry.

## Decision

1. **The `TEST_GROUP` taxonomy, not the shard count, is the partition
   mechanism.** A new group `scripts-heavy` is added carrying exactly the
   three heavy registrations. `want_scripts_heavy` is true for
   `TEST_GROUP=all` and `TEST_GROUP=scripts-heavy`; the light `scripts` group
   no longer contains them. `TEST_GROUP=all` semantics are unchanged — a
   local full-gate run still executes every registration.

2. **A group is a CI job, so the taxonomy and the matrix move together.**
   The heavy group gets its own `test-scripts-heavy` matrix job in `ci.yml`
   (K=3, one heavy suite per leg, `SCRIPTS_SHARD` reused as the per-leg
   selector), and the light `test-scripts` matrix widens K=3→K=5. Worst leg
   becomes the battery floor plus setup ≈ 10 minutes, versus 31–39 today.

3. **Totality is asserted against an independently derived reference, never
   assumed.** `plugins/soleur/test/scripts-shard-totality.test.sh` extracts
   the heavy reference set by parsing the runner's top-level
   `if want_scripts_heavy; then ... fi` blocks and asserts the workflow's
   declared heavy legs union exactly to it — no dropped registration, no
   duplicate, no valid-but-empty assignment. The same guard keeps the light
   partition total, and the runner's zero-assignment refusal stays armed for
   shard specs owning no registration.

4. **The synthetic `test` check widens to five legs.** `test-scripts-heavy`
   joins the aggregator's `needs:`/`env:`/`entries=()` wiring; a failed or
   skipped heavy matrix fails the required check.

5. **Duplicated workflow pins are guarded for all occurrences, not the
   first.** The heavy job clones the gitleaks toolchain (and, until #9343, likec4);
   `required-checks-canonical-parity.test.sh` and
   `c4-likec4-version-pin.test.ts` were extended so every in-file occurrence
   must agree, closing the first-occurrence blindness.

## Consequences

- `TEST_GROUP` values are now `all`, `webplat`, `bun`, `scripts`,
  `scripts-heavy`, `infra`. Every consumer that derives group count,
  group-name shape, or shard scope was enumerated in the plan
  (`knowledge-base/project/plans/archive/20260923-182911-2026-09-22-feat-ci-test-shard-speedup-plan.md`)
  — the taxonomy is load-bearing in ~10 surfaces beyond the runner and
  workflow.
- `SCRIPTS_SHARD` is now scoped to `scripts` AND `scripts-heavy`; unrelated
  groups still refuse it with exit 2.
- The heavy job's timing artifacts upload under a distinct
  `suite-timings-scripts-heavy-*` prefix — `upload-artifact` v4 names are
  immutable per run, and a shared name would red every leg.
- #8006 stayed open under a follow-through probe
  (`scripts/followthroughs/ci-leg-durations-8006.sh`): the close criterion
  was measured post-merge leg durations, auto-closing once ≥3 qualifying
  main runs showed every `test-scripts*` leg under 900 s. (Closed
  2026-09-24 on sweeper PASS, 20/20 qualifying runs — probe retired.)
- Deferred with issue refs: internal battery splitting (#8006 remainder),
  intra-leg parallelism (#8231), affected-suites local gate (#8322),
  pre-commit battery cost (#8045), contention ceiling (#8163).

## Rejected alternatives

- **Bare K bump.** Measured: K=5 → ~21.5 min worst leg, K=8 → ~13.6 min.
  Round-robin cannot separate the heavies regardless of K.
- **LPT/duration-aware partition.** The shard chokepoint has no cross-leg
  coordination channel; a static weights table is a driftable duplicate
  registry. Rejected in #8006 for the same reason.
- **Splitting the battery internally.** Its green-baseline preflight re-runs
  ~2×5 min of subject suites per leg, so splitting multiplies fixed cost —
  the carve-out gets the same tail reduction without it.

## Amendment — 2026-12-15 (#14131): Intra-shard parallel execution in `test-scripts`

Resolves the deferred `intra-leg parallelism (#8231)` item recorded in
Consequences above.

### Decision

1. **Opt-in CI parallel scheduling unblocked in `scripts/test-all.sh`.**
   `_pj_resolve_run_mode()` no longer forces serial mode unconditionally when
   `CI` is set: `CI` with unset (`want=""`) or explicit `1` (`want=1`, checked
   before `bash < 5.1`) `--jobs`/`SOLEUR_TEST_JOBS` remains silent serial,
   while explicit truthy `CI=true`/`CI=1` + `--jobs`/`SOLEUR_TEST_JOBS` `> 1` or
   `auto` engages the pooled lane scheduler without a local session-state lock
   (unless `SOLEUR_DISABLE_SESSION_STATE=1` is set; falsy `CI=false`/`CI=0`
   fails closed to `reason=lock-not-held`). `export -n TEST_TIMING_LOG` keeps
   nested child-suite runners from appending into the shard's own timing file,
   and `_lane_suite_file()` in `scripts/lib/test-suite-lanes.sh` skips safe
   leading `python3` flags (`-I`, `-B`, `-u`, `-s`, `-S`, `-E`, `-O`, `-OO`)
   while failing closed to `*` on `-c`, unknown flags, and unsafe `-m pytest`
   shapes (bare, value-taking flags, or multi-target).
2. **Global `export GIT_OPTIONAL_LOCKS=0` rejected empirically.** Exporting
   `GIT_OPTIONAL_LOCKS=0` into suite child environments caused archived
   operator-bootstrap scripts with strict `GIT_*` allowlists to refuse exit 64
   (`SOLEUR_P5_ENV_REFUSED`, smoke run `49515382807`). Across all 180 kept A/B
   shard legs (276 subsequent legs total) without it, zero `.git/index.lock`
   errors occurred; if an untagged live-repo `git` caller ever flakes in a
   future parallel run, isolate that suite with `repo:index` rather than
   exporting `GIT_*` globally.
3. **`.github/workflows/ci.yml` remains serial today (negative A/B rollout
   verdict); `.github/workflows/main-health-monitor.yml` remains serial.** A
   controlled 3-arm × 5-run interleaved real-CI A/B (`W=1` vs `W=2` vs `W=4`,
   60 legs/arm, 856 suites/run) showed:
   - `W=4` failed reliability (`2/60` 4-wide CPU-starvation flakes) and shard
     balance (`obs_max / BOUND_PERFECT = 1.5694 > 1.30`).
   - `W=2` passed reliability (`0/60` flakes, `856/856` exact `suite-timings.tsv`
     parity) and cut p50 by `-11.5%` to `-43.0%` on 11/12 shards (`-23.0%` to
     `-43.0%` on 9/12), but missed Gate 1 (`-10.7%` overall slowest-leg p50 vs
     `>= 15%`) and Gate 3 (`1.3017 > 1.30` balance ratio) because Leg 8/12
     hosts monolithic `scripts/test-all-affected-c` (`1,147–1,963 s`, `#14159`),
     where a `3/5` vs `2/5` slow-VM draw swung Leg 8/12's `N=5` median even as
     its p90 improved `-12.4%` (`2,664 -> 2,334 s`).
4. **Serial `suite-durations.tsv` baseline preserved while `ci.yml` stays
   serial; rollout sequenced behind `#14159`.** No re-pricing from A/B parallel
   timings lands in `#14131` (CTO T5). Follow-up `#14252` tracks: (a) flipping a
   fixed integer `SOLEUR_TEST_JOBS: "2"` (not `auto`, per `ADR-133`/`ADR-242`)
   via `ci.yml` step `env:` (preserving `run: bash scripts/test-all.sh scripts`
   verbatim for `terraform-target-parity.test.ts` G2f) once `#14159` splits Leg
   8/12 below 600 s; (b) settling the post-rollout ADR-240 provenance split
   (`main-health-monitor.yml` does not upload `suite-timings-scripts-*`, and
   `W=2` inflates per-suite concurrent walls by `+18.2%` `BOUND_PERFECT`, so
   `#14252` must choose between adopting `W=2` `merge_group` timings with
   one-time G1/census reconciliation vs emitting serial timing artifacts from a
   serial source); and (c) stripping comment-only `lock:test-all` derivations in
   `scripts/lib/test-suite-lanes.sh`.

## Amendment — 2026-12-24 (#14252): the `W=2` flip failed its reliability gate

`ci.yml` stays serial. The flip to `SOLEUR_TEST_JOBS: "2"` (`#14581`) was closed
unmerged after a new paired A/B (`W=1` vs `W=2`), run under its own four gates:

- **Series 1** passed all four (5 pairs, median slowest-leg cut 0.384). It could
  not decide the flip: `main` then moved suites between legs, and the protocol
  requires both arms to be measured again after such a move.
- **Series 2** failed reliability: `tests/scripts/scratch-residue` went red in
  two `W=2` runs, and one suite red twice in that arm fails the gate, with no
  restart. It stopped there with 2 of 5 pairs complete, so speed had no verdict.
  Balance passed (this gate limits the change in the mean ratio to 0.15, not the
  ratio itself to 1.30 as in 2026-12-15), and so did completeness.

`scratch-residue` was already a known flake, first seen in a serial leg
(`#13330`), and the counts are too small to show that `W=2` makes it more
frequent. The gate table is on `#14252`, which stays open.

Point 4(b) of the 2026-12-15 amendment is settled: `main-health-monitor.yml`
uploads serial timing artifacts since `#14513` (ADR-240, 2026-12-21 amendment).

## Amendment — 2026-12-25 (#14252): the second attempt gave no verdict

`ci.yml` stays serial. After the `scratch-residue` fix (`#14627`) the A/B ran
again from the start, under the same four gates (`#14663`, closed unmerged):

- **Series 3** stopped in its first serial run: `tests/scripts/scratch-session`
  went red, a flake that was not in the flake table (`#13568`, fixed by
  `#14670`).
- **Series 4**, the one restart the protocol allows, stopped in the serial run
  of pair 3: `tests/scripts/tmp-purge` went red, again not in the table. Two
  pairs were complete, with the slowest leg 24% and 47% shorter at `W=2`, and
  the balance gate passed.

An untabled red in the serial arm is NO VERDICT, not a failure of `W=2`: the
five `W=2` runs that finished, smokes included, were green. Two pairs do not
prove it safe either. Under this plan the flip ends here. It can be reopened
only by a material change to the width-2 design (scheduler, lanes, leg topology
or runner size), under a new plan that starts at 8 pairs. This closes point 4(a)
of the 2026-12-15 amendment. The results are on `#14252`, which stays open. The
plan with its gates, the ledger (`ab-measurements.md`) and the rulings (P10,
P16 and P20 in `decision-challenges.md`) are on the branch of `#14663`
(`refs/pull/14663/head`), the ledger and the rulings in
`knowledge-base/project/specs/feat-one-shot-14252-pr-b-test-jobs-2/`.

## Amendment — 2027-01-01 (#14252): a third and last trial at this topology

Result: pending.

The leg topology changed on 2026-12-31 from 12 light legs to 13 light and 2 heavy
(`#14955`), which is the material change the amendment of 2026-12-25 asks for. The
flakes that ended series 3 and 4 are fixed. So the trial of `SOLEUR_TEST_JOBS: "2"`
in the light `test-scripts` step is reopened once, in the pull request of `#15121`.

- **Design:** 8 pairs of `workflow_dispatch` runs, one run at a time, in quiet
  hours (00:05 to 10:00 UTC), over at most two nights, the arm that goes first
  alternating. Heavy legs and `main-health-monitor.yml` stay serial.
- **Speed is read on the longest job that `test` needs,** not on the longest light
  leg: cutting a light leg below another job saves nothing.
- **A red that width 2 cannot have caused is replaceable.** That is a red in a
  serial run or outside `test-scripts`. Such a red ended series 3 and 4. A red in a
  width-2 light leg is replaceable once, and only with a signature that is in the
  flake table frozen before the series or that was seen in its serial arm.
- **No restart.** FAIL and NO VERDICT both mean that `ci.yml` stays serial, and
  another trial needs another material change.

The gates, the red rules and the ledger are in
`knowledge-base/project/specs/feat-one-shot-11556-ci-reliability-two-suites/`
(`ab_gates.py`, `ab-measurements.md`).
