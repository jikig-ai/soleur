# Tasks — feat-one-shot-13318-approval-guard1-rows (#13318)

Plan: `knowledge-base/project/plans/archive/20261202-165942-2026-12-02-ci-split-approval-guard1-mutation-rows-arms-plan.md`

## Phase 1 — battery rows contract

- [x] 1.1 In `apps/web-platform/test/approval-guard1-mutation.test.sh`, declare `DECLARED_TOTAL=374`, source `scripts/lib/rows-range.sh`, and integrate argv so legacy debug modes are pre-scanned, mixed rows/debug usage exits 2, positional parameters are reseated at top level, and `rows_parse_args "$@"` is invoked exactly.
- [x] 1.2 Add ordered `in_range "$((i + 1))"` dispatch exactly once per mutant-table row; execute apply/test/judge/restore only in range; keep restore and tracked-tree verification unconditional.
- [x] 1.3 Add authoritative-mode EXIT-trap protection with a `ROWS_FLOOR_REACHED` witness, call `rows_gate_floor` after all row sites and unconditional post-loop assertions, and keep `--only` on its existing non-authoritative partial path.
- [x] 1.4 Add argv regression rows for malformed, repeated, missing-value, trailing, `--rows=…`, reversed, out-of-bounds, unknown, and debug-mode-mixed usage; every one exits 2 before mutation execution.

## Phase 2 — exact range-aware accounting

- [x] 2.1 Encode explicit equivalent/residual id arrays and validate global table metadata in every arm: table length, class-id existence/uniqueness, 4 equivalent, 2 residual, 368 must-kill.
- [x] 2.2 Compute `EXPECTED_ROWS` from parsed bounds, require `EXECUTED == EXPECTED_ROWS`, compare surviving class membership by exact id set, and require exact must-kill count for the arm.
- [x] 2.3 Preserve unflagged full-run literals without weakening them; implement rows-arm assertion equality as unconditional-base + `EXPECTED_ROWS` (initially 575/520/560) after statically verifying exactly one `CHECKED` tick per mutant row.
- [x] 2.4 Print range, expected rows, class ids, and expected assertion count in the summary.

## Phase 3 — CI matrix topology

- [x] 3.1 Replace the `ci.yml` battery-only matrix with an include-only five-entry matrix: approval rows `1-148`, `149-241`, `242-374`, plus unsplit destroy-ask and home-census entries.
- [x] 3.2 Build invocation through a bash array from `MATRIX_ROWS`/`MATRIX_BATTERY`; fail closed if approval lacks rows or an unsplit battery carries rows.
- [x] 3.3 Preserve checkout → detect → setup → battery ordering, every `!= 'false'` skip gate, explicit markdown-only SKIP records, and `fail-fast: false`.
- [x] 3.4 Add a 20-minute battery-step ceiling and 25-minute job ceiling; update stale cost/comments. Do not edit `scripts/required-check-wallclock-bounds.tsv`.

## Phase 4 — monitor and consumer mirrors

- [x] 4.1 Mirror the same matrix in `main-health-monitor.yml`; add a `Compute leg identity` step deriving `mut-<battery>[-rows-<range>]`; use it for `LEG_ID` and unique artifact names while keeping `capture.txt` inside each artifact.
- [x] 4.2 Update `EXPECTED_LEGS`, monitor timeout ceilings/comments, conditional `RED ` wiring, and `plugins/soleur/test/main-health-monitor-workflow.test.sh` derivation/censuses for five legs.
- [x] 4.3 Update `ci-webplat-mutations-skip`, push-dedupe, oracle-lane, aggregator-diagnosis, webplat-gate, and any other grep-discovered `test-webplat-mutations` consumer in the same diff; include absent/skipped/cancelled-arm negative fixtures.
- [ ] 4.4 Re-check required-check topology at PR-ready: planning-time verification showed only aggregate `test` is ruleset-required, not individual matrix-child contexts.

## Phase 5 — generalized tiling guard and mutation coverage

- [x] 5.1 Generalize `plugins/soleur/test/scripts-shard-totality.test.sh` from singleton rows-matrix scope to per-job rows-matrix validation: contiguous disjoint tiling, distinct ranges, `matrix.rows` consumption, battery/range shape, and ci/monitor set equality where applicable.
- [x] 5.2 Update `plugins/soleur/test/scripts-shard-totality-mutations.sh` with positive rows for gap, ordering, duplicate key spellings, malformed ranges, declared-total drift, include-collapse, missing approval arm, unflagged approval child, and rows passed to an unsplit battery.
- [ ] 5.3 Run the guard mutation matrix rows and prove each expected RED fires plus the positive controls stay green.

## Phase 6 — validation and measurements

- [x] 6.1 Run focused local suites: battery argv rows, skip test, monitor workflow test, shard-totality guard/battery, push-dedupe, oracle-lane, aggregator-diagnosis, webplat-gate, plus `bash -n` on edited shell files.
- [ ] 6.2 In authoritative CI inspect actual expanded child names, per-arm success, markdown-only behavior, and cancelled/missing-child accounting.
- [ ] 6.3 Compare same-SHA arm output with the 374-row baseline by row id and verdict/detector evidence; union must be exact with no duplicates.
- [ ] 6.4 After merge, collect first green `merge_group` run IDs, arm durations, queue delay, and sibling `test-scripts` latency; open the small runbook-only measurement follow-up PR. Do not close #13104 follow-up 2 or epic #11556 from the implementation evidence alone.
