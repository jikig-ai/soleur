# Tasks: Rebalance K=12 test-scripts shards (#13849)

Plan: [2026-12-10-ci-rebalance-k12-test-scripts-shards-plan.md](../../plans/2026-12-10-ci-rebalance-k12-test-scripts-shards-plan.md)
Decisions: [decision-challenges.md](./decision-challenges.md)

## Phase 1: Fresh Timing Capture & Dual-Group Regeneration

- [x] 1.1 List the 5 newest artifact-bearing green `merge_group` `ci.yml` runs (starting from `48463435357`, `48450637398`, `48444516876`, `48436820413`, `48431032452`, refreshing if newer full-battery runs landed) and download `suite-timings-scripts-*` for each run into strictly numeric `<scratch>/<run_id>` subdirectories outside the repo (newest-first, required for `--drift-report` and provenance parity).
- [x] 1.2 Run `python3 scripts/regenerate-shard-manifest.py --drift-report --timings-dir <scratch>/<run_id1> --timings-dir <scratch>/<run_id2> --timings-dir <scratch>/<run_id3> --timings-dir <scratch>/<run_id4> --timings-dir <scratch>/<run_id5>` and capture exact `DRIFT_ROW`, `PRICE_DRIFT_ROW`, `LEG_OBSERVED`, and `BOUND_PERFECT` baseline figures.
- [x] 1.3 Run dry-run passes for light and `--group heavy`: verify `0 at floor` for both groups, verify `739,242 ms <= tests/scripts/registry-gate-mutation-battery <= 961,014 ms` (`badex` upper cap `961014`, `1.3x` `slack` lower bound `739242`), verify `0 moved` on heavy (preserving `scripts-shard-totality-mutations.sh` `M7` leg-2 pin), and check heavy total drift (`<= 10%`).
- [x] 1.4 Regenerate committed light tables (`scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`) with `--write --allow-growth` and heavy tables (`scripts/suite-durations-heavy.tsv`, `scripts/suite-shard-legs-heavy.tsv`) with `--group heavy --write` (passing `--allow-growth` on heavy only if refreshed runs exceed `+10%` total drift) using the same input mode (`--runs 5` if all 5 newest green runs are artifact-bearing, else repeated `--timings-dir <scratch>/<run_id>` flags), saving the named G1 drift-gate stdout for the PR description and runbook.

## Phase 2: Downstream Budget, Always-On Ledger, KB-Consumers & Follow-Through Reconciliation

- [x] 2.1 Remove the `scripts/test-all-infra-coverage-notice` row from `scripts/suite-weight-exemptions.tsv` (re-priced `<= 600,000 ms` minimal-ledger requirement).
- [x] 2.2 Update `scripts/lib/test-affected-paths.sh`: remove `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` from `ALWAYS_ON_SUITES` (adding `#13849` tombstone comments), append both to the column-aligned `# --- #9763 withdrawn-to-edge-selection` table/prose, and add `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` (20 sorted non-KB top-level dirs + 14 non-`.md` `glob:knowledge-base/**.<ext>` code/config globs + `"glob:*.*"` + `"LICENSE"` + literal `"scripts/lib/test-affected-paths.sh"` LAST) and `AFFECTED_SCRIPTS_RENAME_GUARD_PATHS` (6 verified edges) directly after the `#11556` demotion block.
- [x] 2.3 Delete the `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` rows from `scripts/always-on-justifications.tsv`.
- [x] 2.4 Update `_MIN_ALWAYS_ON_DECLARED=114` to `112` (appending a `# #13849:` ledger comment above it) in `scripts/test-all.sh` while no test process reading `scripts/test-all.sh` is running.
- [x] 2.5 Update row `f1` (`114` -> `112` in condition/pass/fail + provenance note) and row `tg6` (`9` -> `10` in comment/condition/pass/fail) in `scripts/test-all-affected.test.sh`.
- [x] 2.6 Update the hardcoded `realized_saving_min=` assertions (`62.4` and `24.6` plus adjacent pass messages/comments) in `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` to match the live sums computed from the re-priced `scripts/suite-durations*.tsv`.
- [x] 2.7 After completing Tasks 2.1–2.6, run `bash scripts/test-affected-kb-consumers.test.sh --write-baseline` and verify `git diff scripts/test-affected-kb-consumers.baseline.txt` adds only the 5 expected `argv-code` false-positive rows (0 unclassified).

## Phase 3: Verification, Runbook History & Follow-Up Issues

- [x] 3.1 Run the full verification guard suite sequentially:
  - [x] 3.1.1 `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - [x] 3.1.2 `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`
  - [x] 3.1.3 `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - [x] 3.1.4 `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`
  - [x] 3.1.5 `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - [x] 3.1.6 `bash scripts/test-all-corpus-weight-budget.test.sh`
  - [x] 3.1.7 `bash scripts/test-all-fast-tier-budget.test.sh`
  - [x] 3.1.8 `bash scripts/test-all-weight-drift.test.sh`
  - [x] 3.1.9 `bash scripts/always-on-ledger.test.sh`
  - [x] 3.1.10 `bash scripts/lint-orphan-test-suites.sh`
  - [x] 3.1.11 `bash scripts/test-affected-kb-consumers.test.sh`
  - [x] 3.1.12 `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
  - [x] 3.1.13 `bash scripts/ci-oracle-lane.test.sh`
  - [x] 3.1.14 `bash scripts/test-all-affected.test.sh --rows 32-38`
  - [x] 3.1.15 Behavioral `env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 bash scripts/test-all.sh --print-selection --paths=...` smoke check (`apps/web-platform/scripts/rename-guard.sh` selects `scripts/rename-guard`; `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` declines both demoted suites) and discoverability probe (`OK` across light + heavy tables).
- [x] 3.2 Check `gh issue list --search` for idempotency, then file the two follow-up issues (`--milestone "Post-MVP / Later"`, shared labels `domain/engineering`, `meta/machinery`, `type/chore`):
  - [x] 3.2.1 `tests/scripts/no-tofu-ssh-mutation` (`priority/p2-medium`) 5.8x regression (`<= 180 s` CI median, `< 300 s` worst-run, optimize before `--rows` split) — filed `#13881`.
  - [x] 3.2.2 `plugins/soleur/test/debug-probe-residue.test.sh` (`priority/p3-low`) 6.4x regression (`<= 10 s` CI median preserving ADR-230 no-`-I`/NUL-byte invariants, re-promotion cleanup checklist) — filed `#13882`.
- [x] 3.3 Append the `2026-12-10` rebalance entry to `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` (`## Measured history`) with the 5 sampled run IDs, before/after leg totals, named G1 `--allow-growth` violating labels and medians (also mirrored in the PR description), heavy re-price summary, exemption cleanup, fast-tier demotions, `pr-battery-gate-saving-9323.test.sh` repriced literals, `leg 9/12` slow-VM watch note, and both follow-up issue numbers.
