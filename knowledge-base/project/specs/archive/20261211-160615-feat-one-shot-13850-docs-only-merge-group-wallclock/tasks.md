# Tasks — `feat-one-shot-13850-docs-only-merge-group-wallclock`

**Plan:** `knowledge-base/project/plans/2026-12-11-ci-cut-docs-only-merge-group-wallclock-plan.md`
**Issues:** #13850 (Epic #11556, Lever C), #10287
**Decision Challenges:** `knowledge-base/project/specs/feat-one-shot-13850-docs-only-merge-group-wallclock/decision-challenges.md`

## Phase 1: Clear `oracle-index-check` `fetch-depth: 0` Debt (`#12262`)

- [x] **1.1** Update `scripts/test-all-affected.test.sh` (`build_sandbox`, `_diff_touches()` injection): default `_diff_detect_ok=1; _diff_head_ok=1` whenever `${SANDBOX_DIFF_NAMES+x}` is set, placed strictly before the `SANDBOX_DETECT_OK` and `SANDBOX_HEAD_OK` overrides so explicit `0` rows (`h`, `i`, `p3`, `sc7`) keep degrading to `undecidable-diff`.
- [x] **1.2** Verify `scripts/test-all-affected.test.sh` rows `f`, `h`, `i`, `k`, `k2`, `k3`, `k3b`, `p3`, `sc4`, `sc7` locally.
- [x] **1.3** Empirically verify all 10 manifest rows of `scripts/ci-oracle-lane-suites.txt` execute green inside a temporary `git clone --depth 1` with `origin/main` absent (`git rev-parse --verify origin/main` failing) — verified `shallow=true, origin/main=ABSENT`: `lint-orphan-test-suites` rc=0, `test-all-affected-{a,b,d}` rc=0, `test-all-affected-c` 52/53 + direct depth-1 `tg6` re-run rc=0 `MATCHES=9` (327s vs `timeout 300` under shared-host load ~28), `test-all-group-affected` rc=0, `test-affected-derive` rc=0, `test-affected-derive-cache` rc=0, `test-affected-kb-consumers` rc=0, `ci-oracle-review` rc=0.

## Phase 2: Scope `oracle-index-check` via Fail-Closed `docs_only` Output

- [x] **2.1** (RED) Extend `scripts/ci-oracle-lane.test.sh`:
  - Update `DEFAULTS`, output parser, and `O_NLINES` (`6|12`) for the 6th output `docs_only`.
  - Add `docs_only` decision-matrix rows: pure `A`/`M` `100644` docs (`docs_only=true`), `D` deletion (`docs_only=false`), mode `100755` (`docs_only=false`), `diagrams/*.md` (`docs_only=false`), mixed doc + `scripts/lib/test-affected-paths.sh` in-extent edit (`docs_only=false`), `_never_a_member_` oracle-data path (`docs_only=false`), `oracle_only=false` (`docs_only=false`), and second-member mixed diffs.
  - Add mutation killer for `# GUARD:O-DOCS-ONLY`.
  - Add `oracle-index-check` extracted-step sandbox rows for `DOCS_ONLY=true` with valid `ORACLE_LEG=1/2` (exits `0` without legs file), `DOCS_ONLY=true` with malformed/unset `ORACLE_LEG` (fails closed naming `"unset or malformed"`), and `DOCS_ONLY=false|""|unset|bogus` (all fail closed and run manifest).
  - Update `G4 row4b` to pin single checkout, first step, `fetch-depth: 1`, `if: needs.oracle-selection.outputs.oracle_only == 'true' && needs.oracle-selection.outputs.docs_only != 'true'`, and absence of `Fetch origin/main`.
- [x] **2.2** (RED) Update `scripts/ci-push-dedupe.test.sh` (`chk.py` `orasel` `OSEL-OUTPUTS` set) to include `"docs_only"` (keeping `AGG_DIGEST` untouched).
- [x] **2.3** (GREEN) Implement `docs_only` in `scripts/ci-oracle-lane.sh`:
  - Add `docs_only=false` in `O-DEFAULTS`, reset in `on_exit`, grammar re-validation (`^(true|false)$` + `[ "$oracle_only" = true ] || docs_only=false`), `O1-FINAL-BLOCK`, `O1-STDOUT-BLOCK`, `emit_notice`, and `$SUMMARY`.
  - Preserve `if is_oracle_data_path "$p" || is_doc_path "$p"; then ... fi  # GUARD:O-SURFACE` and all `ci-oracle-lane.test.sh` sed anchors verbatim (edit existing `>> "$OUT"` / `>> "$SUMMARY"` in place per `fixture-relative-assert` baseline=8); track single `plain_docs=1` boolean cleared on `ORACLE_INDEX`, `is_oracle_data_path "$p"`, `diagrams/*`, or any row outside `(A, 000000->100644)` / `(M, 100644->100644)`; emit `docs_only=true` iff `oracle_only=true && plain_docs=1` (`# GUARD:O-DOCS-ONLY`).
- [x] **2.4** (GREEN) Update `.github/workflows/ci.yml` (`oracle-selection` & `oracle-index-check`):
  - Wire `docs_only: ${{ steps.select.outputs.docs_only }}` in `oracle-selection.outputs` and `docs_only=false` in `no_base_driver` fallback (`GITHUB_OUTPUT`, notice, summary).
  - Keep `oracle-index-check` job-level `if:`/`needs:` and `test` aggregator byte-identical.
  - Change `oracle-index-check` checkout to `fetch-depth: 1`, remove `#12262` `SOLEUR-DEBT` comment and `#12274` `Fetch origin/main` step, gate checkout on `needs.oracle-selection.outputs.oracle_only == 'true' && needs.oracle-selection.outputs.docs_only != 'true'`.
  - Pass `DOCS_ONLY: ${{ needs.oracle-selection.outputs.docs_only }}` to manifest step and place `[ "${DOCS_ONLY:-}" = "true" ]` early-exit **strictly after** `[ "$ORACLE_ONLY" != "true" ]` and `ORACLE_LEG` shape validation and **strictly before** `legs="scripts/ci-oracle-lane-legs.tsv"` (`[ ! -f "$legs" ]`).
- [x] **2.5** Run `bash scripts/ci-oracle-lane.test.sh`, `bash scripts/ci-push-dedupe.test.sh`, and `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh` — confirm all pass with zero mutant survivals.

## Phase 3: Fix `#10287` & Fast-Path `e2e` on `merge_group`

- [x] **3.1** (RED) Update `plugins/soleur/test/ci-e2e-skip-anchors.test.sh`:
  - Replace single `merge_group` true row with full `merge_group` matrix (docs `A`/`M` `100644` → `false`; app/docs-legal/mixed/D/R/C/T/U/`100755`/symlink/empty → `true`).
  - Update `fetch-depth` anchor to `(github.event_name == 'pull_request' || github.event_name == 'merge_group') && '0' || '1'`.
  - Add anchors for `merge_group` base-ref `git show`, two-dot diff, `SAFE_GITCONFIG` / `GIT_CONFIG_GLOBAL`, literal `else`, and static fs-read disjointness check confirming `apps/web-platform/e2e/` and `apps/web-platform/playwright.config.ts` have zero live repo-fs reads (`readFile|readdir|createReadStream|statSync|existsSync|openSync|\.\./\.\./knowledge-base|README\.md|AGENTS\.md|CLAUDE\.md`).
  - Update heavy-step gate count pin (`!= 'false'` == `4`, and add companion pin `== 'true'` == `0`).
  - Raise anti-vacuity assertion floor (inline integer literal) from `70` to `>= 85`.
- [x] **3.2** (RED) Update `plugins/soleur/test/ci-shard-totality-skip.test.sh` (`e2e_section` `fetch-depth` ternary check) to match `pull_request || merge_group`.
- [x] **3.3** (RED) Extend `plugins/soleur/test/ci-classify-step-exec.test.sh`:
  - Enforce per-event env parity (`GITHUB_BASE_REF` on `pull_request` only; `MERGE_GROUP_*_SHA` on `merge_group` only).
  - Add `e2e` executed `merge_group` cases: 1-PR docs, 2-PR batch docs, code, mixed (compliant doc + code), delete, symlink, execbit, weak candidate classifier, pre-merge frozen transition classifier, >64 KB diff, missing/bad SHA, non-ancestor, `HEAD` mismatch.
  - Add `push` tampered-classifier literal-true test.
  - Add non-vacuous `#10287` ownership-shim test under `$WORK_ROOT` over a symlinked repo path (`PATH`-prepended `git` wrapper passing `git config --file ...` to `"$REAL_GIT"`, never invoking bare `git` in the heredoc per `fixture-env-adoption` `23/23`, ignoring `-c safe.directory`, and exiting `128` unless `-f "$GIT_CONFIG_GLOBAL"` contains `safe.directory` equal to `$(pwd -P)`, with negative controls for `/dev/null`, logical symlink path, and `-c safe.directory`; guard every new helper dir with standalone `assert_fixture_dir`).
  - Raise anti-vacuity assertion floor (inline integer literal) from `63` to `>= 75`.
- [x] **3.4** (GREEN) Update `scripts/ci-e2e-classify.sh` to admit `pull_request|merge_group` in `case "$event"` (outside `# BEGIN/END mode-aware-row-parse`, preserving byte-parity with `scripts/ci-shard-totality-classify.sh`) and update header comments.
- [x] **3.5** (GREEN) Update `.github/workflows/ci.yml` (`e2e` job):
  - Widen `fetch-depth` to `${{ (github.event_name == 'pull_request' || github.event_name == 'merge_group') && '0' || '1' }}`.
  - Add `MERGE_GROUP_BASE_SHA` and `MERGE_GROUP_HEAD_SHA` to `Classify e2e applicability` step `env:`.
  - Inside `Classify e2e applicability` (keeping `ungated_runs == 1`): scope container-local scratch dir (`_e2e_tmp=""`, `GIT_ERR=""`, `mktemp -d /tmp/e2e-classify.XXXXXX`, fallback `${TMPDIR:-/tmp}`, `trap '[ -z "${_e2e_tmp:-}" ] || rm -rf "$_e2e_tmp"' EXIT`) and `safe.directory` (`$(pwd -P)` + `core.quotePath true` via `GIT_CONFIG_GLOBAL`) strictly to `pull_request` / `merge_group`; add `[ -n "${GITHUB_BASE_REF:-}" ]` conjunct on `pull_request` keeping lines 225/241 verbatim.
  - Implement validated `merge_group` branch (40-hex SHAs, both `git cat-file -t ... = commit`, `_head_sha="$(git rev-parse HEAD)" = "$MERGE_GROUP_HEAD_SHA"`, `git merge-base --is-ancestor`, two-dot diff, non-empty base-ref `git show`, here-string `<<<"$CHANGED"` inside `then`, `AP-022`-guarded fallback diagnostics, guarded `head -c 300 "$GIT_ERR" | tr '\r\n' '  '`).
  - Replace `else` (`push`/other) arm with literal `APPLICABLE=true` (zero scratch/git-config/classifier exec).
  - Tighten all 4 heavy/upload step gates from `== 'true'` to `!= 'false'`.
- [x] **3.6** Run `bash plugins/soleur/test/ci-e2e-skip-anchors.test.sh`, `bash plugins/soleur/test/ci-shard-totality-skip.test.sh`, `bash plugins/soleur/test/ci-classify-step-exec.test.sh`, and `bash scripts/probe-merge-group-coverage.sh` — confirm all pass.

## Phase 4: Architecture Documentation & Full Verification

- [x] **4.1** Append dated `### Stage status` line and `## Amendment 2026-12-11` to `knowledge-base/engineering/architecture/decisions/ADR-276-demand-first-hosted-runner-budget-merge-group-is-the-full-battery-authority.md`.
- [x] **4.2** Update `knowledge-base/engineering/operations/runbooks/ci-oracle-lane.md` for `docs_only` and depth-1 checkout contract.
- [x] **4.3** Run full verification battery (all 20 suites/linters green, 10/10 depth-1 manifest rows verified, isolation clean, `git merge-tree` clean):
  - `python3 .github/scripts/check-workflow-duplicate-keys.py`
  - `python3 scripts/lint-workflow-step-env-refs.py .github/workflows/ci.yml`
  - `python3 scripts/lint-trap-tempfile-ownership.py`
  - `bash scripts/markdown-lint.sh knowledge-base/engineering/architecture/decisions/ADR-276-demand-first-hosted-runner-budget-merge-group-is-the-full-battery-authority.md knowledge-base/engineering/operations/runbooks/ci-oracle-lane.md`
  - `bash scripts/ci-oracle-lane.test.sh`
  - `bash scripts/ci-push-dedupe.test.sh`
  - `bash scripts/ci-draft-light.test.sh`
  - `bash scripts/ci-oracle-review.test.sh`
  - `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`
  - `bash plugins/soleur/test/ci-e2e-skip-anchors.test.sh`
  - `bash plugins/soleur/test/ci-shard-totality-skip.test.sh`
  - `bash plugins/soleur/test/ci-classify-step-exec.test.sh`
  - `bash plugins/soleur/test/pr-fanout-ledger.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash plugins/soleur/test/fixture-env-adoption.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash plugins/soleur/test/fixture-cd-containment.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash scripts/probe-merge-group-coverage.sh`
  - Real `git clone --depth 1` run of all 10 rows of `scripts/ci-oracle-lane-suites.txt` with `origin/main` absent.
  - `git diff --quiet origin/main...HEAD -- scripts/required-check-wallclock-bounds.tsv scripts/lib/test-affected-paths.sh scripts/suite-durations.tsv scripts/suite-shard-legs.tsv scripts/test-all.sh`
  - `git merge-tree --write-tree origin/main HEAD` (clean merge pre-ship check).
