---
feature: "PR-A of #14252 — comment-only lock:test-all fix and serial-only shard pricing"
issue: "#14252"
pr: "#14513"
branch: feat-one-shot-14252-test-jobs-2-and-lane-comment-fix
plan: knowledge-base/project/plans/2026-12-21-ci-test-jobs-2-and-lane-comment-fix-plan.md
decisions: knowledge-base/project/specs/feat-one-shot-14252-test-jobs-2-and-lane-comment-fix/decision-challenges.md
status: ready-for-work
---

# Tasks: PR-A of #14252

Scope is PR-A only. The flip, the AC4 probe and the A/B belong to PR-B (plan `## PR-B Hand-off`);
nothing here edits `.github/workflows/ci.yml`. Durations are the priced values in
`scripts/suite-durations.tsv`.

## Phase 0 — Preconditions

- [ ] 0.1 `git fetch origin main && git merge origin/main` (no stash).
- [ ] 0.2 Record the baseline for the PR body: `lock:test-all` derivations over all enumerated labels (197 of 900 on 2026-12-21) and `bash scripts/workflow-consumer-suites.sh --census-check` wall.

## Phase 1 — AC3 (tests first)

- [ ] 1.1 `scripts/lib/test-suite-lanes.test.sh` section 8: seven fixtures (comment-only, indented, code, trailing, mixed, plus `tabbed` and a ~1 MiB `large` derived under `pipefail`) in one `mktemp -d`, cleaned by extending section 7's EXIT trap; assert fixtures checked == 7.
- [ ] 1.2 Section 8b: population census through `_lane_derive`, print `lock_census locked=<n> total=<m>`, assert `locked >= 1` and `total` equals the section-1 count.
- [ ] 1.3 Section 6 rewrite (CTO S1): an empty override passes only if its raw `_lane_derive` result is non-empty, lacks `lock:test-all`, and its reason names a token the raw derivation produced. One function over the real table AND fixtures that bypass `argv_of`: must-PASS (raw `repo:index`, reason names it); must-FAIL redundant, lock-masking, reasonless, wrong-token.
- [ ] 1.4 Floor 9 -> 11; header section list.
- [ ] 1.5 RED run against the unmodified classifier: `bash scripts/lib/test-suite-lanes.test.sh` (~5 s); save the failing lines (section 8 comment-only/indented, section 6) for the PR body.
- [ ] 1.6 `scripts/lib/test-suite-lanes.sh`: `local _body` comment strip in `_lane_derive`; remove the `tests/scripts/git-data-root-token-census` override; update the "Derived signals" doc and the DECLARATIONS paragraph.
- [ ] 1.7 `scripts/workflow-consumer-suites.test.sh` `pstub` token line -> `: scripts/test-all.sh  # fixture: ...`; doc comment.
- [ ] 1.8 Fix-it texts (S1): `census-wall-over-budget` remedy in `scripts/workflow-consumer-suites.sh` and the matching sentence in `plugins/soleur/skills/ship/references/ready-run-wait.md`; keep the `census-wall-over-budget ms=<n> limit_ms=<L>` prefix.
- [ ] 1.9 GREEN: `bash scripts/lib/test-suite-lanes.test.sh` (~5 s), `bash scripts/test-all-parallel-contention.test.sh` (~15 s), `bash scripts/test-all-parallel-benchmark.test.sh` (~6 s), `bash scripts/lib/test-selection-cache.test.sh` (~2 s), `bash plugins/soleur/scripts/affected-tests.test.sh` (~34 s), `bash scripts/test-all-parallel-scheduler.test.sh` (~64 s), `bash scripts/pre-push-ratchet-lane.test.sh` (~108 s), `bash scripts/workflow-consumer-suites.test.sh` (~168 s), and each suite from `git grep -l ready-run-wait -- '*.test.*'`.
- [ ] 1.10 `bash scripts/workflow-consumer-suites.sh --census-check` wall after.

## Phase 2 — `jobs=N` stamp

- [ ] 2.1 Scheduler arm first (RED): `scripts/test-all-parallel-scheduler.test.sh` (~64 s) — engaged: banner present with N >= 2 (else explicit SKIP) and stamp equals `width=N`; fallback (writing a real timing file, not `/dev/null`) and unset stamp `jobs=1`.
- [ ] 2.2 `scripts/test-all.sh` `_emit_bytes_probe`: append `\tjobs=<_pj_jobs>` to the start boundary row only.
- [ ] 2.3 `scripts/test-all-weight-drift.test.sh` (~4 s) boundary fixture carries `jobs=`; confirm `scripts/followthroughs/pr-battery-gate-saving-9323.sh` parses by exact label; run it and `bash scripts/watch-shard-balance-11564.test.sh` (~7 s), `bash scripts/followthroughs/ci-leg-balance-9232.test.sh` (~6 s).

## Phase 3 — Serial-only pricing and the serial source

- [ ] 3.1 Guard 2 rows first (RED) in `plugins/soleur/test/regenerate-shard-manifest.test.sh` (~6 s): rows 1-12 and H1/H2 of the plan's Guard 2 table (jobs-API stub with pagination; sentinel-byte output checks; `--run` and `--runs` fetch rows; must-skip qualification rows), plus the workflow-parity row read from ci.yml and main-health-monitor.yml. Capture regen output to a file, never `| grep -q`.
- [ ] 3.2 `scripts/regenerate-shard-manifest.py`: per-file `jobs=` parse in `merge_tsv` (malformed = not serial); refusal before any output, prefix `refusing to price from a non-serial window:`, per-run `jobs=` and mode-specific remedy; `RUN_MODE <group> jobs=<w> source=<ci.yml|main-health-monitor.yml|timings-dir> files=<n>` from every window-loading mode (stdout for drift-report, stderr otherwise); `--workflow` allow-list, refused with `--group infra`/`--incremental`/`--drift-report`, `auto` -> `--branch main --event workflow_dispatch` under the monitor, explicit merge_group/push refused; job-level qualification in one importable function (`--status completed`, scripts jobs `success` via paginated jobs API, 12/12 or 3/3 unexpired artifacts via the artifacts-list API); monitor-matrix leg-count assertion.
- [ ] 3.3 GREEN: `bash plugins/soleur/test/regenerate-shard-manifest.test.sh` (~6 s).
- [ ] 3.4 `.github/workflows/main-health-monitor.yml`: `TEST_TIMING_LOG` on both scripts runner steps; `if: always()` uploads `suite-timings-scripts-${{ strategy.job-index }}` / `suite-timings-scripts-heavy-${{ strategy.job-index }}`, `retention-days: 14`, `if-no-files-found: warn`, ci.yml's upload-artifact SHA; no `SOLEUR_TEST_JOBS`.
- [ ] 3.5 Run each suite from `git grep -l main-health-monitor -- '*.test.*' scripts plugins tests` and the workflow-consumer lane for the edited workflow.

## Phase 4 — Precondition probe and records

- [ ] 4.1 Guard 3 rows first (RED): `scripts/followthroughs/serial-source-ready-14252.test.sh` — rows 1-10 and H1/H2: zero or four runs -> 2; agreeing -> 0; monitor 20% lower and 20% higher -> 1 each; missing measured labels -> 1; API, regen, download or deadline failure -> 3; expired mid-sweep -> 2; non-serial merge_group file -> 3; `DRIFT_SUITE_FACTOR` changed in a copied regen flips the verdict; argv-asserting stub; enumerate seam `SOLEUR_SSR_ENUMERATE_CMD`; label added between head SHAs passes.
- [ ] 4.2 `scripts/followthroughs/serial-source-ready-14252.sh` per plan Phase 4.1 and CTO D2: `ci-leg-balance-9232.sh` skeleton, hardcoded `REPO`, importlib of regen's qualification function and `drift_violations`, download-free NOT-YET pass, parallel-4 downloads under a 240 s deadline, `git archive` enumeration only when head SHAs differ (exit 0/1/2/3/78; never 0 on an empty or partial window).
- [ ] 4.3 `run_suite` in `scripts/test-all.sh`, edges in `scripts/lib/test-affected-paths.sh`, then `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
- [ ] 4.4 ADR-240 amendment via `soleur:architecture`; `bash plugins/soleur/test/c4-count-parity.test.sh`.
- [ ] 4.5 Runbooks: `ci-test-scripts-sharding.md` (stamp, refusal remedies, `RUN_MODE`, `--workflow` recipe, run-id-only artifact distinction, `ab-14131-*` warning, AC3 note); `local-gate-parallel-mode.md` (drop closed #14159; name the tracker and #14252).

## Phase 5 — Verification before ready

- [ ] 5.1 Push; `gh workflow run main-health-monitor.yml --ref feat-one-shot-14252-test-jobs-2-and-lane-comment-fix -f dry_run=true`; Monitor until-loop on completion (re-dispatch if cancelled while pending); confirm 15 `suite-timings-scripts*` artifacts with `jobs=1` start rows; drift report over the 12 light dirs prints `RUN_MODE light jobs=1 source=timings-dir files=12`.
- [ ] 5.2 C4: `SOLEUR_TEST_JOBS=4 bash scripts/test-all.sh scripts` twice on the final head; record pass/fail and wall time.
- [ ] 5.3 `git diff --quiet origin/main...HEAD -- .github/workflows/ci.yml`.
- [ ] 5.4 PR body: `Ref #14252`, `Ref #14478`, RED lines, census before/after, census-check wall, W=4 runs, dry-run run id; decision-challenges rendering.
- [ ] 5.5 Ship phase: file the follow-through tracker "PR-B serial-source precondition for #14252" (close criteria, Hand-off pointer, resume prompt, directive with `earliest=` the filing time; the probe reports NOT YET until merged monitor runs exist); comment on #14252 (split, tracker link) and #14478 (serial price source).
- [ ] 5.6 Post-merge (postmerge phase): the merge commit's `version-bump-and-release.yml`, `web-platform-release.yml`, `deploy-docs.yml` and `codex-marketplace.yml` runs conclude `success`; the first monitor run containing the merge uploads 15 `jobs=1` timing artifacts.
