# Tasks: feat-one-shot-14839-06-list-tests

Plan: [2027-01-02-feat-14839-06-list-tests-plan.md](../../../plans/2027-01-02-feat-14839-06-list-tests-plan.md)
Decisions: [decision-challenges.md](./decision-challenges.md)

## Phase 1 — Registry & Group Runner

- [x] **T1.1** Create `scripts/list-tests-registry.tsv` with header `id\tkind\tsuite_path\tcommand` and all 26 v1 members (22 `vitest`, 3 `shell`, 1 `bun`), zero `apps/web-platform/infra/` paths, zero `LANE_MEMBERS` duplicates.
- [x] **T1.2** Create executable `scripts/run-list-tests.sh` supporting `--print-rows` and `--tree <abs-dir>`, full pre-execution validation (header, uniqueness, existence, infra exclusion, `LANE_MEMBERS` non-overlap, `ARGV_SAFE_RE`, `vitest/package.json`), git-location env scrubbing, single batched `bunx vitest run`, sequential non-short-circuiting non-vitest execution with `< /dev/null`, and structured `LIST_TEST` / `LIST_TESTS` stdout + exit codes `0|1|2`.
- [x] **T1.3** Run `bash scripts/run-list-tests.sh` on the live worktree and confirm all 26 pass in `<90s` (hard ceiling `<120s`).

## Phase 2 — Opt-In `--check-list-tests` in `queue-ahead-conflicts.sh`

- [x] **T2.1** Update `plugins/soleur/scripts/queue-ahead-conflicts.sh`: add `isCrossRepository` to GraphQL query and `rows_jq`, add opt-in `--check-list-tests` flag (leaving flagless runs 100% read-only), build cumulative combined tree (`base + clean same-repo ahead PRs ascending by position + ours`) inside `chmod 700` `EXIT`-trapped `$COMBINED_WT`, symlink caller's `apps/web-platform/node_modules`, run caller's trusted `scripts/run-list-tests.sh --tree "$COMBINED_WT"` once under `timeout -k 5 180`, and emit exact verdicts (`clean`, `conflict combined`, `list-tests-fail`, `list-tests skipped-fork`, `list-tests-all-forks`, `list-tests-skipped`).
- [x] **T2.2** Extend `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` for `isCrossRepository` + `--check-list-tests` (clean combined tree, `list-tests-fail`, `skipped-fork`, `all-forks`, `null`/absent `isCrossRepository`, cumulative combined conflict, runner timeout, runner missing/exit 2, flagless read-only unchanged) and update `_min_cases` floor.

## Phase 3 — Enforcement Points & Review Guidance

- [x] **T3.1** Edit `plugins/soleur/skills/ship/references/ready-run-wait.md` `<!-- ready-repo-guards:start -->`: narrow vitest line to `test/plugin-root-anchoring.test.ts` only, add indented `  bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"`, preserve `harness-parity-tree.test.ts` byte-identically (`G-A2`).
- [x] **T3.2** Edit `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`: add `G-A3` + mutation rows `GM20`–`GM22` and bump `FLOOR` to `239`.
- [x] **T3.3** Wire `--check-list-tests` into pre-arm standalone call sites (`plugins/soleur/skills/ship/SKILL.md` line 2190 keeping `>= 50` B ceiling headroom, `plugins/soleur/skills/merge-pr/SKILL.md` line 346, `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` line 40 + verdict docs); leave Phase 7 poll `qa_run()` flagless.
- [x] **T3.4** Wire post-merge `[ ! -f "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh" ] || bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"` into `plugins/soleur/skills/merge-pr/SKILL.md` (Phase 2 & Phase 3 §3.4), `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` ("Recover" step 2 & "Queued and projected to conflict with main" step 3), and `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (around line 208). Keep `sync-pr-behind.sh --step` untouched.
- [x] **T3.5** Add Requirement 4 central-list vs in-file-marker review prompt to `plugins/soleur/agents/engineering/review/architecture-strategist.md` and `plugins/soleur/agents/engineering/review/test-design-reviewer.md` (and note in `risk-tier-and-fix-rounds.md`). Never edit `plugins/soleur/skills/review/SKILL.md`.

## Phase 4 — Tests, CI Registration & Verification

- [x] **T4.1** Create `scripts/run-list-tests.test.sh` (deps-free, instrument self-test, `assert_fixture_dir`, `git_fixture_env`, `EXIT` trap, `FLOOR`) covering schema, header, uniqueness, infra exclusion, `LANE_MEMBERS` non-overlap, existence, argv allowlist, `--print-rows`, `--tree`, missing `vitest/package.json` exit 2, single batched `bunx vitest run`, non-short-circuiting, and git env scrubbing.
- [x] **T4.2** Create `apps/web-platform/test/run-list-tests-e2e.test.sh` (real E2E over one `git archive HEAD` scratch git repo with symlinked `node_modules`, instrument self-test, `assert_fixture_dir`, `git_fixture_env`, `EXIT` trap, `FLOOR`) covering Row 1 (`apps/web-platform/server/__list_test_probe_bwrap.ts` -> exit 1, `c4-render-argv-fixture.test.ts` unexpected bwrap site, `LIST_TESTS verdict=RED`) and Row 2 (`apps/web-platform/server/__list_test_probe_ordinary.ts` -> exit 0, `LIST_TESTS verdict=PASS`).
- [x] **T4.3** Register `scripts/run-list-tests.test.sh` in `scripts/test-all.sh` (`want_scripts`) and `apps/web-platform/test/run-list-tests-e2e.test.sh` in `scripts/test-all.sh` (`want_webplat` with `VITEST_SHARD == 1/*` gate), declare both in `scripts/lib/test-affected-paths.sh`, and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` for `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
- [x] **T4.4** Verify all touched/covering suites pass: `run-list-tests.sh`, `run-list-tests.test.sh`, `run-list-tests-e2e.test.sh`, `queue-ahead-conflicts.test.sh`, `ready-ratchet-lane-fence.test.sh`, `lint-orphan-test-suites.sh`, `scripts-shard-totality.test.sh`, `harness-parity-tree.test.ts`, `arm-check-sites.test.sh`, `lint-skill-body-budget.py --base origin/main`, and `grep-q-pipe-guard.test.sh`.
