---
title: "ci: split approval-guard1-mutation into rows arms"
date: 2026-12-02
slug: ci-split-approval-guard1-mutation-rows-arms
branch: feat-one-shot-13318-approval-guard1-rows
issue: 13318
closes: 13318
type: feat
priority: P1
domain: engineering
lane: single-domain
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: true
---

## Overview

Split `apps/web-platform/test/approval-guard1-mutation.test.sh` into three ordered, contiguous `--rows` arms and wire those arms inside the existing `test-webplat-mutations` matrix job so the slowest approval arm is about 10.5 minutes instead of 20–25 minutes. The union of the three arms must execute exactly the same 374 mutation rows, preserve the explicit class census (368 must-kill, 4 equivalent survivors, 2 residual gaps), preserve the explicit-green markdown-only skip, and keep every CI consumer that keys on the `test-webplat-mutations` leg coherent.

This is **GO under the issue's forecast branch**, not a claim that approval is today's umbrella critical path. Fresh same-day merge-queue evidence shows approval at median 1258s/min 1185s/max 1482s, while the latest prerequisite was always a `test-scripts (x/12)` leg and approval finished earlier by 264–1010s. Approval is still already above the 900s merge-queue objective even at its minimum, so it binds as soon as the sibling lane improves by more than the observed margin. The plan must therefore measure success as per-arm duration and preserved coverage, not as immediate umbrella-p90 improvement. Recorded ruling: `knowledge-base/project/specs/archive/20261202-165942-feat-one-shot-13318-approval-guard1-rows/decision-challenges.md` T1.

## Research Insights

**Premise validation.** Issue #13318 is open and draft PR #13374 exists on this branch. `approval-guard1-mutation.test.sh` currently accepts `--only`, `--list`, and `--check-anchors`, not `--rows`; this plan adds the flag rather than assuming it (sharp-edge SE#4 from #12626). `scripts/lib/rows-range.sh` already exists and enforces malformed/repeated/unknown/out-of-bounds `--rows` as exit 2, ordered ordinal dispatch, EOF row reconciliation, and optional per-block floors. ADR-313 already permits either run_suite-carried ranges or a `ci.yml` `rows:` matrix; boundaries live in range arguments, never labels.

**Measurements.** `knowledge-base/project/specs/archive/20261202-165942-feat-one-shot-13318-approval-guard1-rows/measurements.md` is the measurement artifact. Key facts:

- Three detailed same-day logs matched all 374 rows. Row-loop sums were 1279.5s, 1110.2s, and 1043.1s; all-control passes cost 94.8s, 86.5s, and 76.1s; pre-battery setup is roughly 105s per matrix child.
- Candidate ranges `1-148`, `149-241`, `242-374` tile 374 rows and have worst row-loop maxima 429.8s/392.1s/381.2s across those samples. Worst predicted arm is about 430 + 95 + 105 = 630s (10.5min).
- A two-arm split can reach about 915s on the slow sample before queueing, so it does not safely meet the 900s merge-queue objective. A fourth arm buys little wall-clock for another runner and another duplicated setup/control copy.
- Current green runs report `selected=374 killed=368 equivalent=4 residual=2 checks=801`. The unconditional assertion base is therefore 427 (801 minus one assertion per mutant row). With all controls unconditional, initial range-aware floors are 575, 520, and 560 assertions respectively.
- The class membership by range is `1-148`: 145 must-kill/2 equivalent/1 residual; `149-241`: 91/1/1; `242-374`: 132/1/0.

**Technical rulings.** The strong-model advisor ruled: GO under the forecast branch; use three arms `1-148`, `149-241`, `242-374`; keep the existing `test-webplat-mutations` job rather than a new job name; run all controls in every arm; and impose matrix-expansion, exact-arm-set, unique-artifact, stable-order, markdown-only-green, runner-pool, and same-SHA-equivalence constraints. Its shorthand “killed equals executed” is corrected for this battery as “killed equals selected must-kill rows,” because equivalent and residual rows intentionally survive.

**Institutional learnings applied.** #12654: mirror every `test-webplat` naming surface in the same diff. #12626 review: direct battery legs need a conditional `RED ` capture token. #8990/#11647: contiguous tiling, distinct arms, ordered ordinal gates, exit-2 shape failures, and no literal-range drift. #12717: markdown-only skips inside a required check need explicit green records and fail-closed classifiers. #8585-class: once the atomic unit is a suite, matrix K cannot help; the split must be suite-internal.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality on current branch | Plan response |
|---|---|---|
| approval battery has no `--rows` | Confirmed; argv is `--only/--list/--check-anchors` | Add shared rows contract without removing developer-debug modes |
| `test-webplat-mutations` has exactly 3 matrix children | Confirmed in `ci.yml` and monitor | Expand to 5 children: 3 approval arms + 2 unsplit batteries |
| `ci-webplat-mutations-skip.test.sh` asserts no rows matrix key | Confirmed | Update it coherently; do not treat the old singleton shape as sacred |
| `scripts-shard-totality.test.sh` asserts exactly one `rows:` matrix key in `ci.yml` | Confirmed | Generalize the census to per-job rows matrices rather than weakening it |
| Aggregator/push-dedupe/oracle group matrix children by base job name | Confirmed | Preserve one job id so those consumers continue to see one logical leg while accounting for all children |
| Monitor expects `mut-<battery>` artifacts | Confirmed | Make leg IDs/artifact names rows-aware for approval and update EXPECTED_LEGS derivation in the same diff |

## Design Decisions

1. **Arm count and ranges.** Use three contiguous arms: `1-148`, `149-241`, `242-374`. These are duration-aware from three samples, contiguously tile `1..374`, and do not split any mutable state because every row restores its edited file before the next row.
2. **Matrix topology.** Keep one `test-webplat-mutations` job in both `ci.yml` and `main-health-monitor.yml`. Use an **include-only matrix** with five complete entries: three entries carrying `battery: approval-guard1-mutation` plus distinct `rows`, and one entry each for `destroy-ask-mutation` and `home-census-mutations` with no rows value. Do not add `rows` as a second base dimension: the Cartesian product would either duplicate unsplit batteries or require fragile excludes. Do not merge include entries into a base battery axis; that is the known matrix-include trap.
3. **Invocation.** For approval entries invoke `bash apps/web-platform/test/approval-guard1-mutation.test.sh --rows "${{ matrix.rows }}"` through a shell array built from env (`MATRIX_ROWS`), never string concatenation. Entries with empty/missing `MATRIX_ROWS` invoke the unsplit batteries unflagged. The static guards must prove every approval matrix child carries a distinct range and that unsplit children do not.
4. **Control scope.** Every arm runs all 36 control files. This duplicates 76–95s per arm, but selective controls save only 28–51s and introduce a row-to-control map that can become vacuous. With all controls the predicted worst arm remains near 10.5min. Detector-existence controls therefore remain unconditional in each arm.
5. **Local/debug behavior.** An unflagged local run remains the full authoritative battery. `--rows` is mutually exclusive with `--only`, `--list`, and `--check-anchors`; mixed or unknown argv exits 2. Existing debug modes keep their current partial/non-authoritative semantics.
6. **Timeouts.** Re-derive ceilings from the measured model rather than carrying 45min forward. Re-derived target: a 20-minute battery-step ceiling and a 25-minute job ceiling in `ci.yml`; monitor uses the same 20-minute step ceiling and re-derives its job ceiling under the repository timeout rule (step+20min = 40min). This covers destroy-ask (199s) and home-census (101s) observed in the fresh sample as well as the modeled 10.5min approval arm with the required x1.5+roundup5 headroom. Keep `fail-fast: false` explicit in both workflows. Revisit only after real arm timings exist; do not reseed `scripts/required-check-wallclock-bounds.tsv` in this slice.

## Files to Edit

- `apps/web-platform/test/approval-guard1-mutation.test.sh` — add `DECLARED_TOTAL=374`, shared rows parsing, ordered `in_range` gates in the mutant loop, range-aware verdict/assertion accounting, and `rows_gate_floor`; preserve full-run literals and debug modes.
- `.github/workflows/ci.yml` — include-only five-child matrix, rows-aware invocation, comments, and tightened timeout; preserve classifier ordering and every `!= 'false'` gate.
- `.github/workflows/main-health-monitor.yml` — same matrix topology, rows-aware invocation, leg IDs/artifact names, timeout ceilings, and conditional `RED ` capture path.
- `plugins/soleur/test/main-health-monitor-workflow.test.sh` — derive mut leg IDs from battery+rows entries, expect five artifacts/legs, preserve direct-invocation/no-shard-env assertions.
- `plugins/soleur/test/scripts-shard-totality.test.sh` — generalize the rows-matrix census from singleton scope to a registry of rows-split jobs; validate disjoint contiguous tiling and matrix-to-run-step wiring per job.
- `plugins/soleur/test/scripts-shard-totality-mutations.sh` — update singleton assumptions and add approval-matrix tiling/ordering/duplicate-key/malformed-range/declared-total mutation rows.
- `plugins/soleur/test/ci-webplat-mutations-skip.test.sh` — replace the no-rows-matrix assertion and exact 3-stem matrix equality with the exact five-entry topology while preserving markdown-only skip proofs.
- `scripts/ci-push-dedupe.test.sh` — extend matrix fixtures so all five children must succeed; a skipped/missing approval arm fails closed while base-name grouping remains correct.
- `scripts/ci-oracle-lane.test.sh` — update any matrix-child/name fixtures that assume three children; the oracle skip set remains the base leg `test-webplat-mutations`.
- `plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh` — update wording/assertion floors if the aggregate diagnosis enumerates mutation children; the `test` aggregator contract itself remains job-level.
- `scripts/test-all-webplat-gate.test.sh` — update the workflow-matrix census to accept/require the rows-aware approval entries while still requiring all three battery stems.
- `scripts/test-all.sh` — only if its skip/decline comments or registration contract become false; the intended behavior is unchanged: shard legs decline and a local unsharded run executes the full battery unflagged.

## Files to Create

None. Planning artifacts already created for this slice are `measurements.md` and `decision-challenges.md` under the branch spec directory.

## Implementation Phases

### Phase 1 — Battery rows contract

Add `DECLARED_TOTAL=374` beside the mutant-table floor and source `scripts/lib/rows-range.sh`. Integrate argv without weakening either contract: pre-scan only the legacy debug modes into battery-local state, reject mixed authoritative/debug modes, reseat positional parameters to the remaining rows argv with top-level `set --`, and then invoke exactly `rows_parse_args "$@"` as the issue requires. The pre-scan must never swallow a missing or malformed `--rows` value; repeated, malformed, unknown, mixed-mode, reversed, out-of-bounds, `--rows=…`, or trailing `--rows` usage exits 2. `--only` remains a non-authoritative debug mode and exits through its existing partial path before the rows EOF floor; `--rows` never shares that path. In the mutant loop call `in_range "$((i + 1))"` exactly once for every table row in table order, including rows skipped by the current arm. Execute apply/test/judge/restore only when the gate returns true. Restore/tree-clean checks remain unconditional. In authoritative full/rows mode set an EXIT trap that exits 2 unless a `ROWS_FLOOR_REACHED` flag was set; call `rows_gate_floor` after all row sites and unconditional post-loop assertions, set the flag only after it returns, then perform final verdict exits.

### Phase 2 — Range-aware accounting

Introduce explicit class-id arrays for the four equivalent and two residual rows. Before any control or mutant runs, every arm validates table-level metadata: table length equals `DECLARED_TOTAL`, every class id exists exactly once in the table, the global class census remains 4 equivalent/2 residual/368 must-kill, and the ids' ordinals are derivable deterministically from table order. For a rows run compute `EXPECTED_ROWS` independently as `ROWS_HI - ROWS_LO + 1`, assert `EXECUTED == EXPECTED_ROWS` in addition to `rows_gate_floor`, and compare surviving **id sets**, not merely counts: the survived-equivalent and residual id sets must exactly equal the intersection of the explicit class-id arrays with the selected ordinal range, and `KILLED` must exactly equal `EXPECTED_ROWS` minus those two set sizes. Do not apply the full-run `MIN_KILLED=368` floor to partial arms.

For an unflagged full run retain the existing literals (`EXPECT_EQUIV=4`, `EXPECT_RESID=2`, `MIN_KILLED=368`) and do not weaken `MIN_CHECKS=797`; tighten the full-run floor only if implementation proves the current straight-line count is stable at 801. For rows runs use a range-aware assertion count derived as an explicit unconditional-base constant plus `EXPECTED_ROWS` (initially 427 + range size: 575/520/560). Because every row contributes exactly one `CHECKED` tick even on apply/landing failure and the chosen all-controls design keeps the other assertions unconditional, this can be an equality check on a completed rows arm rather than a self-lowering floor over `EXECUTED`. Implementation must first verify statically that no other `CHECKED` increment lives inside the row loop. Print the selected range, expected row count, expected class ids, and expected assertion count in the summary so a wrong arm is visible in logs.

### Phase 3 — CI matrix topology

Replace the battery-only matrix in `ci.yml` with the five-entry include-only matrix. Add `MATRIX_ROWS: ${{ matrix.rows }}` and `MATRIX_BATTERY: ${{ matrix.battery }}` to the battery step env and invoke through a bash array. Branch on battery identity as well as rows content: an approval entry with empty rows is a shape error, a non-approval entry with non-empty rows is a shape error, and either exits 2 before execution rather than silently running full coverage. Preserve checkout → detect → setup → battery ordering and the existing per-step `run_battery != 'false'` gates; markdown-only pull requests still produce five present green matrix children and an explicit SKIP notice/summary on each. Keep the default matrix-child naming unless a workflow `name:` is introduced; any such name must include `matrix.rows` for approval. Add the 20-minute ceiling to the battery step and the 25-minute ceiling to the job, keep `fail-fast: false`, and update stale comments.

### Phase 4 — Monitor and consumer mirrors

Mirror the same five-entry matrix in `main-health-monitor.yml` and assert the ci/monitor include-entry sets are equal. Add a cheap `Compute leg identity` step before the battery that derives `leg_id` in shell from `MATRIX_BATTERY`/`MATRIX_ROWS` (`mut-<battery>` plus `-rows-<range>` only when rows is non-empty) and writes it to `GITHUB_OUTPUT`; use that output for `LEG_ID` and `monitor-leg-*` artifact names. This avoids fragile nested workflow-expression concatenation and keeps matrix display names free of a duplicate synthetic leg key. The approval ids are therefore `mut-approval-guard1-mutation-rows-1-148`, `-rows-149-241`, and `-rows-242-374`, while unsplit batteries retain their existing ids. Keep the internal capture filename `capture.txt`: the reporter downloads artifacts with `pattern: monitor-leg-*` into per-artifact directories, so uniqueness belongs in the artifact/directory name. The failure capture still emits the conditional `RED apps/web-platform/test/<battery>.test.sh` token; the leg directory carries the arm identity. Update `EXPECTED_LEGS`, derivation tests, artifact-count census, timeout comments, push-dedupe/oracle/aggregator fixtures, and the webplat gate test in the same diff. Add fixtures in which one approval arm is absent, skipped, or cancelled; each must fail closed. Planning-time ruleset verification already shows only aggregate `test` is required, not individual matrix-child contexts; re-check at PR-ready because rulesets are mutable outside the branch.

### Phase 5 — Generalized tiling guard and mutations

Generalize `scripts-shard-totality.test.sh` so each `rows:`-carrying job block is associated with its invoked declaring battery and checked for: contiguous disjoint tiling of that battery's `DECLARED_TOTAL`, matrix.run-step consumption of `matrix.rows`, distinct ranges, no mixed flagged/unflagged approval children, and no undeclared rows key. Retain shard-totality's existing singleton protections as a per-job instance rather than deleting them. In `scripts-shard-totality-mutations.sh` add or adapt rows comparable to `ROWS-CI-GAP`, `ROWS-CI-ORDER`, duplicate-key spellings, malformed ranges, declared-total mismatch, matrix-include collapse, missing approval arm, unsplit approval child, and rows passed to an unsplit battery.

### Phase 6 — Validation and measurement

Run focused local tests first (battery argument error rows, skip test, monitor workflow test, shard-totality guard/battery, push-dedupe/oracle/aggregator tests). Do not run the full local mutation battery as the iteration signal. In authoritative CI, inspect the actual expanded matrix child names and timing; matrix display names must distinguish all three approval arms. Before concluding, compare same-SHA union row ids against the 374-row baseline with no duplicates, confirm explicit-green markdown-only behavior on a markdown-only PR or fixture-backed proof, and measure real `merge_group` arm durations plus queue delay on `test-scripts (x/12)` before claiming the critical path moved. Record the first green merge-queue arm timings and run IDs in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` in a small post-merge follow-up PR; that evidence cannot exist inside the implementation PR before the implementation merges.

## Post-merge Measurement Follow-up

The implementation PR cannot contain measurements from merge-queue runs that occur only after it merges. After merge, collect the first green `merge_group` run IDs, per-arm started/completed durations, queue delays, and sibling `test-scripts (x/12)` latency; then open a small runbook-only follow-up PR updating `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`. Do not claim the critical path moved, close #13104 follow-up 2, or close epic #11556 from the implementation PR alone.

## User-Brand Impact

- **If this lands broken, the user experiences:** a falsely green required CI gate that lets approval/security regressions reach the product, or a merge queue that remains too slow for reliable delivery.
- **If this leaks, the user's data / workflow / money is exposed via:** weakened approval-gate mutation coverage allowing unsafe action approval behavior to ship; there is no new data store or network data flow.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** a weakened required merge gate can affect every user rather than one isolated operator workflow, but this PR creates no new user-facing surface.

## Observability

```yaml
liveness_signal:
  what: required CI matrix children and main-health monitor leg artifacts per rows arm
  cadence: per CI run / scheduled monitor run
  alert_target: GitHub required-check failure and main-health monitor issue filing
  configured_in: .github/workflows/ci.yml and .github/workflows/main-health-monitor.yml

error_reporting:
  destination: GitHub Actions step log plus monitor-leg capture artifact
  fail_loud: non-zero battery exit, missing artifact, or conditional RED token in capture

failure_modes:
  - mode: an approval row range is missing or duplicated
    detection: rows-range EOF accounting plus generalized shard-totality tiling guard
    alert_route: required CI failure
  - mode: a matrix child is skipped/cancelled or uploads no artifact
    detection: push-dedupe leg accounting and main-health EXPECTED_LEGS census
    alert_route: required CI failure or monitor issue
  - mode: markdown-only classification is unknown
    detection: run_battery != 'false' gates execute the full battery
    alert_route: full battery runs; no silent skip

logs:
  where: GitHub Actions logs and monitor-leg artifacts retained 14 days
  retention: GitHub Actions default for logs; 14 days for artifacts

discoverability_test:
  command: grep -n "EXPECTED_LEGS" .github/workflows/main-health-monitor.yml
  expected_output: "mut-approval-guard1-mutation"
```

## Encryption Posture

Not applicable: no persistent data store, backup, queue, cache, log sink, or new cross-component/network connection is introduced. CI logs remain in the existing GitHub Actions trust boundary.

## Task Design

Not applicable: this modifies existing CI/monitor jobs and matrix children; it creates no new workflow, cron, event consumer, daemon, reminder arm, or autonomous task surface.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** Strong-model scoped advisory reviewed the go/no-go, arm count, topology, control duplication, and correctness constraints; rulings are recorded in `decision-challenges.md`. The architecture is an application of existing ADR-313 rather than a new durable contract. Product/UX is NONE because no user-facing page, component, or flow changes. Legal/GDPR is NONE because no regulated-data surface, schema, auth path, form, or API route changes. Marketing/Operations/Finance/Support are not relevant.

## Architecture Decision (ADR/C4)

No new ADR: ADR-313 already governs `--rows` arm labels, contiguous tiling, declared-total bumps, and `ci.yml` rows matrices. This plan is an application of that contract. No C4 model change: no new system, container, external actor, or production dependency.

## Guard Contract

### Guard 1 — approval rows execution accounting

**Property.** Every approval mutant-table row is gated exactly once in deterministic table order, each arm executes exactly its declared contiguous range, and malformed/repeated/unknown/out-of-bounds rows usage fails closed with exit 2.

**Assembly.** `DECLARED_TOTAL`, `rows_parse_args`, the single ordered `in_range` call inside the table loop, `rows_gate_floor`, range-aware verdict class accounting, and the assertion floor in `apps/web-platform/test/approval-guard1-mutation.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Pass a malformed or out-of-bounds range | RED / exit 2 |
| 2 | Repeat `--rows` or mix it with `--only` | RED / exit 2 |
| 3 | Remove one `in_range` gate or reorder two rows | RED / exit 2 through ordinal or EOF accounting |
| 4 | Execute zero rows while reporting success | RED through `rows_gate_floor` and assertion floor |
| 5 | Reclassify a must-kill row as equivalent without changing the explicit class-id census | RED through exact class accounting |

### Guard 2 — CI rows tiling and matrix expansion

**Property.** The approval rows matrices expand to exactly three distinct arms whose ranges contiguously and disjointly tile `1..DECLARED_TOTAL`, while destroy-ask and home-census remain present exactly once and unsplit.

**Assembly.** The `test-webplat-mutations` matrix blocks in `ci.yml` and `main-health-monitor.yml`, their run-step argv, the generalized rows-matrix census in `scripts-shard-totality.test.sh`, and mutation rows in `scripts-shard-totality-mutations.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `242-374` to `243-374` | RED — row 242 uncovered |
| 2 | Duplicate `1-148` and drop another arm | RED — duplicate/missing range |
| 3 | Collapse the include-only matrix so only the last approval rows value survives | RED — fewer than three approval arms |
| 4 | Pass a literal shared rows range rather than `${{ matrix.rows }}` | RED — every arm would run the same slice |
| 5 | Add a second spelling-shaped `rows :` or quoted rows key outside the registry | RED — unclassified rows matrix |

### Guard 3 — leg identity and consumer mirrors

**Property.** Every matrix child remains visible to required-check accounting, push-dedupe/oracle grouping, and the main-health monitor under a unique rows-aware artifact/leg identity while preserving base-leg semantics.

**Assembly.** `EXPECTED_LEGS`, monitor `LEG_ID` and artifact names, `main-health-monitor-workflow.test.sh`, push-dedupe matrix fixtures, oracle skip fixtures, aggregator diagnosis fixtures, and `ci-webplat-mutations-skip.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop one approval arm from EXPECTED_LEGS | RED — missing-leg accounting blind |
| 2 | Reuse the same artifact name for two approval arms | RED — artifact collision/undercount |
| 3 | Mark one matrix child skipped in a push-dedupe fixture | RED — legs_incomplete |
| 4 | Remove the explicit markdown-only skip record or change a gate to `== 'true'` | RED — skip no longer explicit/fail-closed |
| 5 | Reintroduce `VITEST_SHARD` or `TEST_GROUP` on the mutation leg | RED — direct battery coverage contract broken |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Add the shared `scripts/lib/rows-range.sh` contract to `apps/web-platform/test/approval-guard1-mutation.test.sh`" | Phase 1 / battery edit | mapped |
| 2 | "Keep malformed, repeated, unknown, and out-of-bounds `--rows` invocations fail-closed with exit 2." | Phase 1 / Guard 1 | mapped |
| 3 | "Make partial-arm verdict-class and assertion-floor accounting exact and range-aware." | Phase 2 | mapped |
| 4 | "The implementation go/no-go is therefore critical-path binding, not merely approval duration" | Overview / decision-challenges T1 | mapped |
| 5 | "Decide deliberately whether each arm runs all control files or only controls needed by its selected rows." | Design decision 4 / measurements | mapped |
| 6 | "Row assignment must be duration-aware rather than equal-count balancing where timings exist, and runner-concurrency cost must be measured" | measurements / Design decision 1 / Phase 6 | mapped |
| 7 | "Choose matrix/arm wiring deliberately." | Design decision 2 / Phases 3-5 | mapped |
| 8 | "Update every leg-count/name mirror in the same PR" | Phase 4 / Files to Edit | mapped |
| 9 | "Add tiling/coverage mutations comparable to the existing `ROWS-CI-GAP`, `ROWS-CI-ORDER`, duplicate-key, malformed-range, and declared-total guards." | Phase 5 / Guard 2 | mapped |
| 10 | "Re-measure the first green merge-queue runs after landing and record real arm timings/run IDs in the runbook." | Phase 6 / post-merge measurement follow-up | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Battery rows contract | "Add the shared `scripts/lib/rows-range.sh` contract" | asked |
| Range-aware accounting | "Make partial-arm verdict-class and assertion-floor accounting exact and range-aware." | asked |
| Three-arm duration-aware ranges | "Row assignment must be duration-aware rather than equal-count balancing where timings exist" | asked |
| Include-only matrix topology | "Choose matrix/arm wiring deliberately." | asked |
| All-controls decision | "Decide deliberately whether each arm runs all control files or only controls needed by its selected rows." | asked |
| Monitor/consumer mirror edits | "Update every leg-count/name mirror in the same PR" | asked |
| Generalized tiling guard and mutations | "Add tiling/coverage mutations comparable to the existing `ROWS-CI-GAP`, `ROWS-CI-ORDER`" | asked |
| Runbook measurement edit | "record real arm timings/run IDs in the runbook" | asked |
| Timeout tightening | "wire the arms in CI so no single approval arm remains above the internal ~20-minute goal" | inferred — justification: a 45-minute timeout would let a hung arm remain far above the goal even when normal runtime is lower |
| Ruleset verification | "no required check disappears silently" | inferred — justification: topology must not leave a required context pending or silently unaccounted |
| Runner-pool measurement | "runner-concurrency cost must be measured" | asked |

### Split Assessment

- Subsystems touched: 5 — `.github`, `apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 12 in the implementation PR plus 1 runbook file in the post-merge measurement follow-up | Estimated changed lines: 700–1000
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single implementation PR plus a tiny post-merge measurement-follow-up PR — the battery contract, matrix topology, and every mirror are one atomic correctness contract; splitting them would create intermediate false coverage states. The runbook measurement is the lone follow-up because post-merge evidence cannot be written before merge. The line estimate is dominated by mutation/guard fixtures, not independent product scope.

## Acceptance Criteria

- [ ] `approval-guard1-mutation.test.sh` declares `DECLARED_TOTAL=374`, uses `scripts/lib/rows-range.sh`, gates every mutant-table row exactly once in order, and reaches `rows_gate_floor` on unflagged full runs and authoritative `--rows` runs; non-authoritative `--only` debug runs retain their existing partial exit path.
- [ ] `--rows` malformed, repeated, unknown-argument, mixed-debug-mode, reversed, and out-of-bounds cases each exit 2; no case runs zero rows successfully.
- [ ] Rows `1-148`, `149-241`, and `242-374` each execute exactly 148/93/133 rows and enforce exact per-range class counts (145/2/1, 91/1/1, 132/1/0) plus exact assertion counts initially 575/520/560, re-derived if the unconditional base changes.
- [ ] An unflagged full run still covers all 374 rows and does not weaken the existing full-run verdict literals or assertion floor.
- [ ] `ci.yml` expands `test-webplat-mutations` to exactly five children: three distinct approval rows arms plus one destroy-ask and one home-census child; no unsplit battery receives `--rows` and no approval child lacks it.
- [ ] Markdown-only pull requests keep every matrix child present and green with explicit SKIP notices/summaries; unknown classification still runs the full battery on every child.
- [ ] `main-health-monitor.yml` expects and uploads unique artifacts for all five mutation children, and its static workflow test derives the same set.
- [ ] Push-dedupe, oracle-lane, aggregator-diagnosis, webplat-gate, and webplat-mutations-skip tests are updated in the same PR and prove missing/skipped/colliding arms fail closed.
- [ ] `scripts-shard-totality.test.sh` validates rows tiling per rows-carrying job rather than relying on a one-matrix singleton assumption, and `scripts-shard-totality-mutations.sh` carries positive mutation rows for gap, order, duplicate key spelling, malformed range, declared-total drift, include collapse, missing arm, and unsplit-battery rows misuse.
- [ ] CI/monitor timeout ceilings are re-derived from measured arm cost and no approval arm's ceiling remains 45 minutes.
- [ ] Authoritative CI evidence shows the union of rows-arm mutant IDs exactly equals the unflagged 374-row baseline with no duplicates or omissions.
- [ ] Post-merge measurement records real `merge_group` arm durations and `test-scripts` queue latency before any claim that the umbrella critical path moved.

## Test Scenarios

- Given no `--rows`, when the battery runs locally, then all 374 rows execute and the full-run literals apply. Layer: integration.
- Given `--rows 1-148`, when the battery runs, then exactly rows 1 through 148 execute, rows outside the range only advance the ordinal gate, and the arm-specific verdict/assertion floors pass. Layer: integration.
- Given malformed input `--rows 1x-5`, repeated input, reversed input `5-1`, or out-of-bounds input `1-375`, when the battery starts, then it exits 2 before running mutants. Layer: unit/integration.
- Given `--rows` mixed with `--only`, `--list`, or `--check-anchors`, when the battery starts, then it exits 2 and writes no authoritative verdict. Layer: unit.
- Given a mutated ci matrix with a one-row gap or overlap, when the generalized tiling guard runs, then it fails and names the uncovered/duplicated ordinal. Layer: unit.
- Given a matrix fixture missing one approval arm, when push-dedupe or monitor accounting runs, then the child is not treated as complete. Layer: unit.
- Given a markdown-only PR classifier fixture, when each matrix child evaluates the skip, then the skip is explicit green and every expensive step remains gated by `!= 'false'`. Layer: integration.
- Given the three rows arms and the unflagged baseline on the same SHA, when their emitted mutant IDs are compared as sets, then the union is exactly the baseline with no duplicates. Layer: e2e; pyramid-justified: only authoritative CI expansion proves the actual GitHub matrix semantics and required-check child accounting.

## Rollback

Reverting this PR restores the single approval matrix child and unflagged full battery. Because the battery file and workflow topology change together, rollback must revert the whole PR rather than only the workflow; otherwise an unflagged battery would still be correct but CI would lose rows arms, while a partial revert could invoke unsupported argv or leave EXPECTED_LEGS blind. Before merge, rehearse `git revert --no-commit` in a scratch worktree and run the focused static tests named in Phase 6.

## Context

Do not close epic #11556 or #13104 from this slice. Do not reseed `scripts/required-check-wallclock-bounds.tsv`; that follow-up already merged. Do not scope-creep #13321, #12905, or #12755. The merged markdown-only skip design is settled: base-sourced classifier, fail-closed unknowns, allowlist-only markdown, explicit green SKIP, and exactly the three battery stems covered by the dedicated job.

## Enhancement Summary

Deepen-pass amendments applied: exact assertion accounting now derives from parsed range bounds rather than a self-lowering executed counter; class accounting is by exact surviving id set; every arm validates global table/class metadata because no CI lane runs unflagged; authoritative rows mode has an exit-trap floor witness; argv edge cases include `--rows=…`, trailing `--rows`, and debug-mode mixing; matrix invocation fails closed on battery/rows shape mismatches; timeouts move to step+job ceilings with explicit `fail-fast: false`; consumer fixtures include absent, skipped, and cancelled arms; monitor artifact identity stays at the per-artifact directory level because `capture.txt` is the reporter's expected filename; and post-merge runbook measurement is explicitly a follow-up PR rather than an impossible same-PR artifact.

## References

- Issue #13318; parent epic #11556; follow-up evidence #13104.
- ADR-313 rows-arm splitting contract.
- `scripts/lib/rows-range.sh`.
- `knowledge-base/project/specs/archive/20261202-165942-feat-one-shot-13318-approval-guard1-rows/measurements.md`.
- `knowledge-base/project/specs/archive/20261202-165942-feat-one-shot-13318-approval-guard1-rows/decision-challenges.md`.
- Learnings: `2026-11-11-adding-a-ci-leg-means-mirroring-every-test-webplat-naming-surface.md`, `2026-11-11-a-completed-but-failing-leg-filed-as-did-not-complete.md`, `workflow-patterns/2026-12-02-required-ci-skip-needs-consumer-proof-not-census-theater.md`, `workflow-patterns/2026-11-07-a-row-resplit-stales-every-literal-range-in-the-corpus.md`, `2026-11-01-rows-arm-lib-extraction-and-existence-deps.md`.
