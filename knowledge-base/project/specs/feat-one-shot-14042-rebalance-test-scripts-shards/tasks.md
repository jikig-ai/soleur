# Tasks: ci: rebalance test-scripts shards by measured suite time (epic #11556 Lever A)

Plan: `knowledge-base/project/plans/2026-12-14-ci-rebalance-test-scripts-shards-plan.md`
Branch: `feat-one-shot-14042-rebalance-test-scripts-shards` | Issue: Ref #14042 | Draft PR: #14157

## Phase 1: Generator & Watch Hardening + Unit Tests (TDD)

- [ ] 1.1 Write failing unit tests in `plugins/soleur/test/regenerate-shard-manifest.test.sh` (using `assert_fixture_dir` on every new fixture dir to keep `fixture-relative-assert.baseline.txt:494` exact at `56`, routing every verdict through `check pass`/`check fail`, and bumping `MIN_CASES` at `:1974`):
  - [ ] 1.1.1 Over-fetch fixture with `-L <lim>`-enforcing stub `gh` (`head -n "$lim"`) and interleaved candidate list `[4241=empty, 4242=bearing, 4243=empty, 4244=bearing, 4245=bearing]`: assert `--runs 2` skips `4241` and `4243` with WARNs, aggregates `4242` + `4244`, stamps `# generated-from-runs=4242,4244`, and never fetches `4245`.
  - [ ] 1.1.2 All-empty `--runs 2` redirected `--manifest` degrade (zero `IndexError`) + `--runs 0` refusal (`exit 2`, `--runs must be >= 1`).
  - [ ] 1.1.3 `--drift-report` `GROUP_SHAPE <group> <n_suites> <n_legs>` assertions on both `n_suites == n_legs` and `n_suites > n_legs` fixtures while keeping `LEG_PREDICTED` unchanged.
- [ ] 1.2 Write failing unit tests in `scripts/watch-shard-balance-11564.test.sh` (using `assert_fixture_dir` before every new redirect/`cp` to keep `fixture-relative-assert.baseline.txt:640` exact at `35`, keeping the single `gh` mock in `mkscene` for `grep-q-pipe-guard.test.sh:2270`, unsetting `SCENE_DUR`/`SCENE_MAN`/`WATCH_GEN` after use, keeping `finish || exit 1` last, and bumping `MIN_ASSERTIONS` at `:526`):
  - [ ] 1.2.1 Update `mkscene` mock `"run list"` (`:69-71`) to honor `-L <lim>` via `head -n "$lim"`.
  - [ ] 1.2.2 Add `S25` (interleaved over-fetch: 8 candidate runs with run 1 unseeded download fail, run 2 bearing, run 3 non-matching `suite-timings-scripts-x`, runs 4..8 bearing): assert `-L 20`, `artifact-bearing runs: 5`, `Sample: last 7 scanned`, and run 8 never downloaded.
  - [ ] 1.2.3 Add `S26` (atomic 2-on-2 `GROUP_SHAPE` suppression with skewed committed weights `1000s` vs `100s` and balanced observed timings `5000ms` vs `5000ms` -> 0 findings) and `S27` (packable 3-on-2 `GROUP_SHAPE` with same ratio -> `leg-predicted` fires).
  - [ ] 1.2.4 Add `S28` using `WATCH_GEN="$MOCKD/fake-gen.py"`: (a) multi-group `GROUP_SHAPE heavy 3 3` skewed suppressed + `GROUP_SHAPE light 4 2` skewed fires; (b) hostile `GROUP_SHAPE light a[$(touch${IFS}$MOCKD/pwned)] 2` dropped safely (`! -e "$MOCKD/pwned"`) and `leg-predicted light` fires; (c) non-canonical must-PASS packable 4-on-2 with ratio `1.25 <= 1.30` -> 0 findings.
- [ ] 1.3 Implement hardening in `scripts/regenerate-shard-manifest.py`:
  - [ ] 1.3.1 Validate `args.runs >= 1` (`die("--runs must be >= 1")`); emit empty-after-merge WARN in `fetch_timings_from_run()`.
  - [ ] 1.3.2 In `main()` `--runs` branch (keeping `if args.run:` separate with `allow_empty=False`), query `max(target_n * 4, 20)` candidates, collect up to `target_n` bearing runs, warn on shortfall (`0 < len(bearing_ids) < target_n`), and set `run_ids = bearing_ids if bearing_ids else cand_ids[:target_n]`.
  - [ ] 1.3.3 Emit `GROUP_SHAPE {group} {len(incumbent)} {len(legs_sorted)}` in `drift_report_group()` (never `n_wf`); update docstrings/help (`:659-684,935-939,970-978`).
- [ ] 1.4 Implement hardening in `scripts/watch-shard-balance-11564.sh`:
  - [ ] 1.4.1 Set `SCAN_LIMIT=$((SAMPLE * 4))`, query `-L "$SCAN_LIMIT"`, rename `:79` to `candidate runs:`, track `scanned=$((scanned + 1))`, and break once `${#run_dirs[@]} -ge SAMPLE`.
  - [ ] 1.4.2 Fold `GROUP_SHAPE` validation (`rest` empty, `$g` charset, `$ns`/`$nl` digits-only) into the single existing `>> "$WORK/legs.txt"` arm (`:153`, keeping `fixture-relative-assert` count exact at `5`).
  - [ ] 1.4.3 Parse `GROUP_SHAPE` in `awk` (`:164-171`) with `+0` coercion and skip `g` when `has_sh[g] && sh_s[g] <= sh_l[g]`; emit AP-021 `Sample:` line (`:205`) and update script header (`:3-5`).
- [ ] 1.5 Verify Phase 1 tests GREEN: `regenerate-shard-manifest.test.sh`, `watch-shard-balance-11564.test.sh`, `fixture-relative-assert.test.sh`, `grep-q-pipe-guard.test.sh`.

## Phase 2: Fresh 5-Run Rebalance & Downstream Guard Reconciliation

- [ ] 2.1 Download the 5 newest artifact-bearing green `merge_group` `ci.yml` runs (12 light + 3 heavy artifacts each) into `/tmp/<scratch>/<run_id>` (clean up `/tmp` on exit) and dry-run both `light` (`K=12`) and `heavy` (`K=3`) in scratch; verify `0 at floor`, light spread `< 100s`, oracle-lane legs `<= 1,500,000ms` (especially leg `2/5` `test-all-affected-c`), and `ALWAYS_ON_SUITES` caps (`<= 10,000ms` / `<= 300,000ms`).
- [ ] 2.2 Run `python3 scripts/regenerate-shard-manifest.py --timings-dir ... --allow-growth --write` for both `light` (`K=12`) and `--group heavy` (`K=3`), keeping `K=12`/`K=3` constant and capturing `--allow-growth` stdout for PR evidence.
- [ ] 2.3 File tracking issue(s) (with `--milestone "Post-MVP / Later"` and verified labels `type/chore`, `priority/p2-medium`, `domain/engineering`, `meta/machinery`) for suites exceeding `600,000ms` on the final work-time medians (`test-all-affected-{c,d}`, `test-all-group-affected`, `battery-tag-authorship-mutations`, plus noting `jump-flip-preflight` and `hook-suite-dep-unresolved`), and update `scripts/suite-weight-exemptions.tsv` (`~1.12x–1.15x` cap, citing new `#NNN`, plus reconciling `registry-gate-mutation-battery`'s `961014` cap if outside `[739242, 961014]`).
- [ ] 2.4 Reconcile `scripts/workflow-consumer-census.tsv`: run `bash scripts/workflow-consumer-suites.sh --census-check`; move `plugins/soleur/test/ship-battery-owed.test.sh` (and any other heaviest non-pinned census row if needed — never `pr-fanout-ledger.test.sh`) to `exclude` (`cost: <ms> ms, CI runs it (...)`) so `total_ms <= 450,000ms`, and refresh row 61 (`scripts/jump-flip-preflight.test.sh`) stale `unmeasured` prose.
- [ ] 2.5 Reconcile `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`: update hardcoded `realized_saving_min=` expectations (`:360`, `:373`) and adjacent comments (`:79,142,155,361,366`) to match the newly committed `scripts/suite-durations{,-heavy}.tsv`.
- [ ] 2.6 Update `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` (`:105-106`, `:293-305`, and a new 2026-12-14 Measured history entry recording the queue-vs-execution attribution table, 5-run rebalance metrics, G1 violations, and downstream reconciliations).

## Phase 3: Verification & Quality Gates

- [ ] 3.1 Run all shard, guard, census, and downstream consumer suites locally:
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`
  - `bash scripts/watch-shard-balance-11564.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash scripts/test-all-fast-tier-budget.test.sh`
  - `bash scripts/test-all-weight-drift.test.sh`
  - `bash scripts/workflow-consumer-suites.sh --census-check`
  - `bash scripts/workflow-consumer-suites.test.sh`
  - `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
  - `bash scripts/ci-oracle-lane.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
- [ ] 3.2 Run fixpoint & live dry-run checks: `python3 scripts/regenerate-shard-manifest.py --durations scripts/suite-durations.tsv` (`0 moved`) and `bash scripts/watch-shard-balance-11564.sh --dry-run` (`flagged findings: 0`).
- [ ] 3.3 Run lint/format gates (`ruff check scripts/regenerate-shard-manifest.py`, `npx markdownlint-cli2` on edited markdown files), run the affected gate (Phase 2 exit wrapper), and verify CI's required `test` check on the pushed head.
