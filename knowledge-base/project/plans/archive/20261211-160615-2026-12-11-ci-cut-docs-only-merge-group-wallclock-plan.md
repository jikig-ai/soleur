---
title: "ci: cut docs-only merge_group wall-clock (<10m) by clearing oracle fetch-depth:0 debt, scoping oracle-index-check, and fast-pathing e2e"
type: chore
date: 2026-12-11
slug: ci-cut-docs-only-merge-group-wallclock
branch: feat-one-shot-13850-docs-only-merge-group-wallclock
lane: cross-domain
issue: 13850
closes: [13850, 10287]
priority: p2-medium
domain: engineering
brand_survival_threshold: aggregate pattern
---

# ci: cut docs-only merge_group wall-clock (<10m) by clearing oracle fetch-depth:0 debt, scoping oracle-index-check, and fast-pathing e2e

## Enhancement Summary

**Deepened on:** 2026-12-11
**Sections enhanced:** Overview / Value Measurement, Proposed Solution (Workstreams 2 & 3), Technical Approach (Files to Edit, Implementation Phases 2–4), Guard Contract (Guards 1 & 2), Acceptance Criteria (FR-2, FR-4, FR-5, Quality Gates), Test Scenarios
**Research & review passes used:** Repo Research Analyst, Learnings Researcher, CTO Technical Ruling Agent (T1–T5), SpecFlow Analyzer, Scoped Advisor Consult, Sharp Edges Verifier, Plan Review Panel (Architecture Strategist, Code Simplicity Reviewer, CTO DevEx Panel), Deepen-Plan Verify-the-Negative + Precedent-Diff Agent, Deepen-Plan Security / Test-Design / Performance Agent

### Key Improvements
1. **Closed 5 implementation-time bugs before `soleur:work`:** (a) fixed unbound `GIT_ERR` under `set -euo pipefail` when `mktemp -d` fails; (b) moved `DOCS_ONLY` check in `oracle-index-check` **strictly after** `ORACLE_LEG` validation (`#12717` shape-validation invariant) and before `[ ! -f "$legs" ]`; (c) replaced `${GITHUB_BASE_REF:-}` inside `git diff`/`git show` with a preceding `[ -n "${GITHUB_BASE_REF:-}" ]` conjunct so `ci-e2e-skip-anchors.test.sh:225,241` stay green verbatim; (d) narrowed the static `apps/web-platform/e2e/` disjointness check to real fs reads (avoiding false-positive on `nav-states-shell.e2e.ts` mock strings); (e) added `core.quotePath true` in `SAFE_GITCONFIG` and `git cat-file -t ... = commit` (rejecting annotated tag object SHAs).
2. **Quantified code vs docs `merge_group` payback (33:1):** Live PR #13834 timings (`48318833902` vs `48346297595`) show `fetch-depth: '0'` in `e2e` adds `+12s` (`+0.20` runner-min, `0s` critical path) on code `merge_group` runs while saving `~400s` (`~6.7` runner-min) on every docs-only `merge_group` run.
3. **Documented zero-headroom repo-global ratchet constraints:** Pinned exact requirements for `fixture-env-adoption.test.sh` (`23/23` — shim must invoke `"$REAL_GIT"`, never bare `git`), `fixture-relative-assert.test.sh` (`8`/`2`/`0`/`0` exact baselines), `lint-trap-tempfile-ownership.py` (`37/37`, `7/7`), `test-affected-kb-consumers.baseline.txt`, and `ci-oracle-lane.test.sh` sed anchors.

### New Considerations Discovered
- `scripts/ci-e2e-classify.sh` allowlists `knowledge-base/*` (all extensions) while `scripts/ci-oracle-lane.sh` matches `knowledge-base/?*.md`, creating a second no-post-merge-backstop path under `CI_PUSH_DEDUPE=on` for non-`.md` KB edits — explicitly documented in `ADR-276` and guarded by the new static `apps/web-platform/e2e/` fs-read disjointness check.
- `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (40 hex chars, verified at `ci.yml:409,2405,2802`) and standalone `timeout-minutes:` lines (`3`, `30`, `20`) remain untouched and compliant with `web-platform-release.yml` CI budget awk.

## Overview

Pure documentation and knowledge-base pull requests currently take **~33 minutes** to clear the merge queue (measured on `merge_group` run `48346297595` for docs-only PR #13834, 1 changed `.md` file: `16:13:36Z` to `16:46:48Z` = 33m 12s, consuming ~68.5 runner job-minutes across 16 non-skipped jobs). Three distinct defects drive both wall-clock critical path and hosted-runner contention:

1. **`oracle-index-check` `fetch-depth: 0` debt (`#12262` `SOLEUR-DEBT`):** All 5 shards of `oracle-index-check (1/5..5/5)` clone full git history and run an explicit `git fetch --no-tags --quiet origin main` step only because `scripts/test-all-affected.test.sh`'s `build_sandbox` injects `SANDBOX_DIFF_NAMES` without defaulting `_diff_detect_ok=1` and `_diff_head_ok=1`, causing sandboxed rows to inherit failed ambient `origin/main...HEAD` detection in shallow clones.
2. **Unscoped `oracle-index-check` on pure-docs diffs:** On a pure documentation diff that touches zero oracle index, oracle data, diagram, or script files, `oracle-selection` still triggers all 5 shards of `oracle-index-check` to execute the 10-row validation manifest (`14m 38s` critical path on leg `1/5`; `46.2` runner job-minutes across `1/5..5/5`).
3. **`e2e` failing to skip on both `pull_request` (`#10287`) and `merge_group` (run `48346297595`):**
   - On `pull_request` (e.g., PR #13834 run `48318833902` / job `148355480456`, `4m 11s`), `e2e` runs inside `mcr.microsoft.com/playwright:v1.58.2-jammy` (`uid=0`, `git 2.34.1`) against a host bind-mount (`uid=1001`). `actions/checkout` writes `safe.directory` to a temporary `HOME` that vanishes before `Classify e2e applicability`, so every `pull_request` hits `fatal: detected dubious ownership` and falls back to `enum-failed` (`applicable=true`).
   - On `merge_group` (run `48346297595` / job `148454201791`, `7m 50s`), `e2e` checks out at `fetch-depth: 1` and invokes `scripts/ci-e2e-classify.sh merge_group </dev/null`, which unconditionally emits `true` without inspecting the batch diff `merge_group.base_sha..merge_group.head_sha`.

This plan clears the `#12262` `SOLEUR-DEBT`, introduces a fail-closed `docs_only` output on `oracle-selection` so pure-docs diffs skip the 5-shard validation manifest while keeping `oracle-index-check` and the `test` aggregator intact, fixes `#10287` with a Git 2.34.1-safe `GIT_CONFIG_GLOBAL` `safe.directory` setup inside `Classify e2e applicability`, extends `e2e`'s fail-closed in-job docs-only skip to `merge_group`, hardens `e2e` heavy-step gates to `!= 'false'`, and records the dated `ADR-276` amendment in the same PR.

## Stack Skills

- `soleur:typescript-node` (repository carries `tsconfig.json`; this plan edits only shell scripts, GitHub Actions YAML, and Markdown — zero TypeScript files modified)
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform`; this plan edits zero files under `apps/web-platform/`)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified live via `gh issue view`:** `#13850` (`OPEN`), `#10287` (`OPEN`), `#11556` (`OPEN`), `#12262` (`MERGED` PR, recorded inline `SOLEUR-DEBT` at `.github/workflows/ci.yml` `oracle-index-check` checkout step).
- **Collision pre-check (`collision-precheck.sh`):** `#13850` matched only this branch's own WIP draft PR `#13970` (0 changed files); `#10287` matched zero open PRs. Foreign `test-all.sh` processes belong to an unrelated worktree (`feat-credential-broker-pr3b2-11637`).
- **Active sibling PR overlap verified via `gh pr view` / `gh pr diff` (observed as of 2026-12-11):**
  - PR `#13920` (OPEN, updated `2026-12-11T03:43:16Z`) touches `scripts/required-check-wallclock-bounds.tsv`, `scripts/lib/test-affected-paths.sh`, and `scripts/test-all-affected.test.sh` (hunks at `run_arm` mutation helper and `f2w`–`f2z` rows — completely disjoint from `build_sandbox`'s `SANDBOX_DIFF_NAMES` seam).
  - PR `#13763` (OPEN, updated `2026-12-11T11:38:57Z`) touches `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/lib/test-affected-paths.sh`, and `scripts/test-all.sh` — zero files shared with this plan.
- **ADR corpus checked:** Read `ADR-276` in full (including Decisions 2, 3, 5 and Amendments `2026-10-12` PR A `#9729`, `2026-11-05` `#12156`, `2026-11-08` `#12393`, `2026-11-09` `#12418` & S4 retirement, `2026-12-01` `#12717`, and `2026-12-04` `#13551`). No proposed mechanism sits in a rejected-alternatives table; both `oracle-index-check` `docs_only` scoping and `e2e` `merge_group` in-job skip follow the established ADR-276 dated-amendment and `#12717` full-equivalent evidence patterns.
- **Live CI logs verified:** Confirmed `merge_group` run `48346297595` (`e2e` job `148454201791`: `fetch-depth: 1`, `e2e applicable=true (event=merge_group)`, 7m 50s; `oracle-selection` job `148454201025`: `files=1 reason=oracle oracle_only=true active=true`; `oracle-index-check (1/5..5/5)`: 6m 12s to 14m 38s) AND `pull_request` run `48318833902` (`e2e` job `148355480456`: `shallow=fatal: detected dubious ownership in repository at '/__w/soleur/soleur' ... uid=0`, `e2e applicable=true (event=pull_request)`, 4m 11s).

### Property List & Mechanism Minimality Cut List (Phase 0.6b)

**Property List (observable outcomes required):**
1. `oracle-index-check` executes all 10 manifest rows green on a `fetch-depth: 1` checkout without `origin/main` or a separate `git fetch origin main` step.
2. Pure documentation diffs (`knowledge-base/**/*.md` or root `*.md`, statuses `A`/`M` with mode `100644` only, excluding `scripts/lib/test-affected-paths.sh`, oracle data, `diagrams/*`, deletions `D`, and mode `100755`) skip the 5-shard `oracle-index-check` checkout and manifest execution while every matrix leg still concludes `success` and `test` stays byte-identical.
3. Any diff touching `scripts/lib/test-affected-paths.sh` (in-extent), future `is_oracle_data_path` entries, `diagrams/*`, doc deletions `D`, or mode `100755` still executes the full 5-shard `oracle-index-check` manifest.
4. `e2e` on a docs-only `pull_request` resolves `git diff` and base-ref `git show` inside the Playwright container (`uid=0`, `git 2.34.1`) without dubious-ownership fallback and emits `applicable=false` (closing `#10287`).
5. `e2e` on a docs-only `merge_group` batch diffs `${MERGE_GROUP_BASE_SHA}..${MERGE_GROUP_HEAD_SHA}` against the base-sourced classifier and skips the heavy Playwright steps while reporting `e2e` `success` with an explicit skip notice and failing closed on any code/delete/mode/SHA/ancestor/classifier error.

**Cut List (mechanisms cut before design):**
- *Job-level `if:` skip on `oracle-index-check` + widening `test` aggregator `ORACLE-ONLY-SKIP`* → cut in favor of existing in-job no-op pattern (already used on every non-oracle run, keeps `test` `AGG_DIGEST` untouched, ruled by CTO T1).
- *Job-level `needs: [oracle-selection]` on `e2e`* → cut because `e2e` already has a base-sourced in-job classifier (`scripts/ci-e2e-classify.sh`) and `ci-e2e-skip-anchors.test.sh` forbids widening `e2e`'s job-level `needs:` beyond `push-dedupe` (prevents skipped-required-check-posts-green).
- *Separate `Fix Git dubious ownership` step in `e2e`* → cut because `ci-e2e-skip-anchors.test.sh` pins `ungated_runs == 1` (only `Classify e2e applicability` runs unconditionally); placing the guarded `SAFE_GITCONFIG` inside `Classify e2e applicability` satisfies the invariant with zero extra steps.
- *Switching `e2e` `pull_request` diff endpoint to `PR_HEAD_SHA`* → cut (CTO ruling T4d: `origin/${GITHUB_BASE_REF}...HEAD` is already pinned and fail-closed; avoids unnecessary PR-path churn).
- **Scoped Advisor Consult (Phase 4.5):** Applied the advisor's container-local `/tmp` catch for `SAFE_GITCONFIG` (avoiding root-owned file leakage into host-mounted `$RUNNER_TEMP` = `/__w/_temp`). Declined the advisor's suggestion to move `e2e` classification into an upstream job because `e2e` is a standalone required context whose `needs:` cannot extend beyond `push-dedupe` without creating a skipped-required-check-posts-green fail-open hole (`ADR-032`, `ci-e2e-skip-anchors.test.sh`), and measured container init + checkout overhead on PR #13834 is `52s` (`14:03:04Z`–`14:03:56Z`), not 4m+.

### Value-Proposition Measurement (Phase 0.6c)

Measured via:
```bash
gh run view 48346297595 --json jobs --jq '.jobs[] | select(.conclusion != "skipped") | "\(.name)\t\(.startedAt)\t\(.completedAt)"'
```
Baseline (`merge_group` run `48346297595`, PR #13834, 1 `.md` file, total wall-clock `33m 12s`):

| Job | Baseline exec | Baseline queue | Projected after PR |
|---|---|---|---|
| `oracle-index-check (1/5)` | `14m 38s` (`878s`, critical path) | `18m 11s` | `~5s` no-op (no checkout/manifest) |
| `oracle-index-check (2/5..5/5)` | `6m 12s` – `11m 33s` (`2195s` combined) | `17m 54s` – `19m 44s` | `~5s` each |
| `e2e` | `7m 50s` (`470s`) | `8m 54s` | `~55s` (container init + checkout + classify + skip verdict) |
| Next slowest remaining (`lint-bot-statuses` / `lint-webplat` / `guards-ruleset` / `critical-css-gate`) | `1m 10s` – `2m 11s` | `7m 19s` – `20m 02s` | Unchanged (`~2m 11s` longest exec) |

- **Critical-path execution reduction:** `~15m 29s` (`oracle-selection` `0.85m` + `oracle-index-check 1/5` `14.63m`) → `~2m 11s` (`-86%` critical-path execution time).
- **Runner-minute reduction on docs-only `merge_group`:** `~68.5` job-minutes → `~11` job-minutes (`-84%`, freeing ~57.5 runner-minutes per docs-only queue run, which also relieves hosted-runner 60-job pool contention).
- **Additional `pull_request` saving (`#10287` fix):** `e2e` on docs-only PRs drops from `~4m 11s` (run `48318833902` / job `148355480456`) to `~55s` (`-3.3` job-minutes per docs-only PR push).
- **Code `merge_group` checkout trade-off (measured on PR #13834 runs `48318833902` vs `48346297595`):** `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (40-char SHA, verified at `ci.yml:409,2405,2802`) took `29s` at `fetch-depth: '0'` (`14:03:27Z`–`14:03:56Z`) vs `17s` at `fetch-depth: '1'` (`16:23:13Z`–`16:23:30Z`) → `+12s` (`+0.20` runner-min, `0s` critical path on code `merge_group` runs) vs `~398–415s` saved per docs-only `merge_group` run (**~33:1 payback**).

### Relevant File Paths & Institutional Learnings

- **Key implementation files:**
  - `.github/workflows/ci.yml` (`oracle-selection` job, `oracle-index-check` job, `e2e` job; `test` aggregator stays byte-identical)
  - `scripts/test-all-affected.test.sh` (`build_sandbox` `SANDBOX_DIFF_NAMES` seam; rows `h`, `i`, `p3`, `sc4`, `sc7`)
  - `scripts/ci-oracle-lane.sh` (`O-DEFAULTS`, `on_exit`, per-path surface loop, `O1-FINAL-BLOCK`, `O1-STDOUT-BLOCK`, `emit_notice`, summary)
  - `scripts/ci-e2e-classify.sh` (`case "$event"` outside `BEGIN/END mode-aware-row-parse` parity block)
- **Key sentinel & guard test suites (must update in lockstep):**
  - `scripts/ci-oracle-lane.test.sh` (`DEFAULTS`, output parser & `O_NLINES`, `docs_only` matrix + mutation killer, `oracle-index-check` sandbox step replay, `G4 row4b` checkout depth/gate/order pin)
  - `scripts/ci-push-dedupe.test.sh` (`chk.py` `orasel` `OSEL-OUTPUTS` set; `AGG_DIGEST` untouched)
  - `plugins/soleur/test/ci-e2e-skip-anchors.test.sh` (`merge_group` classifier matrix, `fetch-depth` anchor, `merge_group` diff/base-ref anchors, `!= 'false'` gate count)
  - `plugins/soleur/test/ci-shard-totality-skip.test.sh` (`e2e_section` `fetch-depth` ternary check; `mode-aware-row-parse` byte-parity block stays untouched)
  - `plugins/soleur/test/ci-classify-step-exec.test.sh` (`e2e` executed `merge_group` + `SAFE_GITCONFIG` + `push` literal-true cases)
- **Applicable institutional learnings:**
  - `2026-11-06-a-lane-gated-checkout-hid-a-shallow-clone-until-the-first-docs-only-pr.md` (`#12262`): reproduce depth-1 in a real `git clone --depth 1` with no `origin/main` before trusting local full-clone passes.
  - `2026-11-05-a-classifier-run-from-the-candidate-tree-can-be-forged-by-the-diff-it-judges.md` (`#12156`): always source classifiers from base commit (`git show`), never candidate tree.
  - `2026-11-07-a-guard-must-equal-the-platforms-own-reader-not-yaml-semantics.md` (`#12283`): verify zero duplicate YAML keys (`.github/scripts/check-workflow-duplicate-keys.py`) and `git merge-tree --write-tree origin/main HEAD`.
  - `2026-10-12-docs-only-ci-skip-premise-is-false-when-tests-read-the-kb.md` (`#9729`): quote `'0'` in Actions ternaries, feed classifiers via here-string `<<<` (avoid SIGPIPE on >64 KB diffs), literal fail-closed fallback, `!= 'false'` step gates, same-PR ADR amendment.
  - `2026-10-19-a-fail-closed-gates-tests-asserted-the-safe-verdict-which-two-causes-produce.md` (`#10416`): assert absence of `fell back to enum-failed` on classifier-refused cases so fallback doesn't mask broken parsing.
  - `2026-12-02-required-ci-skip-needs-consumer-proof-not-census-theater.md` (`#12717`) & `2026-12-02-shape-validation-inside-a-skippable-step-is-skippable.md`: base-sourced judge, explicit non-PR handling, exact boolean output validation, `!= 'false'` gates, explicit skip record, consumer proof.
  - `2026-05-12-ci-playwright-container-replaces-cache-and-install-deps.md` & `2026-09-11-the-gate-i-skipped-for-contention-hid-my-own-red-suite-and-two-rehearsals-attested-a-gc-that-never-ran.md`: never add `--user 1001` to Playwright container; never use `safe.directory=<dir>/*` (requires git >= 2.46) or `-c safe.directory` (ignored on git 2.34.1/2.35.2 CVE-2022-24765 backport); use exact physical path in a global config file (`GIT_CONFIG_GLOBAL`).
  - `2026-10-04-a-queue-candidate-trust-check-premised-on-an-unmeasured-commit-shape.md` (`#9454`): `merge_group` batches can have 1 or N squash commits — never assume `HEAD^1 == base_sha`; validate 40-hex commits + `HEAD == head_sha` + `git merge-base --is-ancestor base head` + two-dot `base..head`.
  - `2026-10-14-a-dark-lever-measures-itself-through-its-own-budget-and-my-fix-round-tripped-ratchets-no-file-query-selects.md`: run repo-global ratchets (`fixture-relative-assert`, `fixture-cd-containment`, `guard-vacuity-floor`, `test-affected-kb-consumers`, `lint-orphan-test-suites`, `check-workflow-duplicate-keys.py`) after editing tests or ADR prose.
  - `plugins/soleur/skills/ship/references/ci-workflow-authoring.md`: keep `timeout-minutes` alone on its line, no column-0 heredocs inside `run: |`, lockstep grep across CI leg/output consumers.

## Open Code-Review Overlap

None (checked `gh issue list --label code-review --state open --limit 200` against all planned edit paths via standalone `jq --arg`).

## Problem Statement

Docs-only PRs and `merge_group` batches currently pay full-history clones across 5 `oracle-index-check` shards (`14m 38s` critical path, `46.2` job-minutes), execute the 10-suite oracle validation manifest even when zero oracle/index/script files changed, and execute the full Playwright `e2e` suite (`7m 50s` on `merge_group` because `merge_group` is hardcoded `true`, and `4m 11s` on `pull_request` because `#10287` breaks `git diff` with dubious ownership inside the Playwright container). This stretches a 1-line `.md` merge to ~33 minutes and burns ~57.5 unnecessary hosted-runner job-minutes per merge-queue run, starving adjacent code PRs under the 60-concurrent-job Team pool cap.

## Proposed Solution

Execute three cohesive, fail-closed workstreams in a single PR (all technical forks ruled by CTO agent T1–T5, persisted in `knowledge-base/project/specs/feat-one-shot-13850-docs-only-merge-group-wallclock/decision-challenges.md`):

### Workstream 1 — Clear `oracle-index-check` `fetch-depth: 0` Debt (`#12262`, CTO T3)
- In `scripts/test-all-affected.test.sh` (`build_sandbox` seam): default `_diff_detect_ok=1; _diff_head_ok=1` whenever `SANDBOX_DIFF_NAMES` is set (`+x`), strictly BEFORE the `SANDBOX_DETECT_OK` and `SANDBOX_HEAD_OK` override lines so explicit `0` rows (`h`, `i`, `p3`, `sc7`) stay intact while `f`, `k`, `k2`, `k3`, `k3b`, `sc4`, and all other `SANDBOX_DIFF_NAMES` rows no longer depend on ambient `origin/main`.
- In `.github/workflows/ci.yml` (`oracle-index-check`): replace `fetch-depth: 0` with `fetch-depth: 1`, remove the `#12262` `SOLEUR-DEBT` comment block, and remove the now-redundant `#12274` `Fetch origin/main for the manifest's diff reads` step.
- Verify all 10 manifest rows in `scripts/ci-oracle-lane-suites.txt` execute green inside a real `git clone --depth 1` with no `origin/main` ref.

### Workstream 2 — Scope `oracle-index-check` for Pure-Docs Diffs (CTO T1 & T2)
- In `scripts/ci-oracle-lane.sh`: add a fail-closed 6th output `docs_only` (`true|false`, default `false` in `O-DEFAULTS`, reset in `on_exit`, emitted in `O1-FINAL-BLOCK`, `O1-STDOUT-BLOCK`, `emit_notice`, and `$SUMMARY`).
- Keep the outer `if is_oracle_data_path "$p" || is_doc_path "$p"; then ... fi  # GUARD:O-SURFACE` lines verbatim (preserving `scripts/ci-oracle-lane.test.sh`'s `O-SURFACE` sed-range mutant), and track pure-docs eligibility with a single `plain_docs=1` boolean cleared to `0` on `ORACLE_INDEX`, `is_oracle_data_path "$p"`, `diagrams/*`, or any row not strictly matching `(st=A, om=000000, nm=100644)` or `(st=M, om=100644, nm=100644)`. Emit `docs_only=true` **iff** `oracle_only=true` and `plain_docs=1` (`# GUARD:O-DOCS-ONLY`). Deletions `D` (which can break `lint-orphan-test-suites.sh`, `test-affected-kb-consumers.test.sh`, and `test-all-affected.test.sh` rows `v1`/`v2`), mode `100755`, `diagrams/*`, and index edits keep `docs_only=false` so `oracle-index-check` still validates them.
- Re-validate `docs_only` at the grammar block: `[[ "$docs_only" =~ ^(true|false)$ ]] || docs_only=false` and `[ "$oracle_only" = true ] || docs_only=false`.
- In `.github/workflows/ci.yml`:
  - Wire `docs_only: ${{ steps.select.outputs.docs_only }}` in `oracle-selection.outputs` and emit `docs_only=false` in the `no_base_driver` fallback `printf`, notice, and step summary.
  - Keep `oracle-index-check`'s job-level `if:` and `needs: [oracle-selection]` and the `test` aggregator **byte-identical** (`AGG_DIGEST` unchanged).
  - Gate `oracle-index-check`'s checkout step on `needs.oracle-selection.outputs.oracle_only == 'true' && needs.oracle-selection.outputs.docs_only != 'true'` (fail-closed during rollout when base driver omits `docs_only` → empty string → runs checkout & manifest).
  - Pass `DOCS_ONLY: ${{ needs.oracle-selection.outputs.docs_only }}` into `Run the oracle-validation manifest` and place `[ "${DOCS_ONLY:-}" = "true" ]` **strictly after** `[ "$ORACLE_ONLY" != "true" ]` AND `ORACLE_LEG` shape validation (`.github/workflows/ci.yml:2448-2462`, which inspects only `$ORACLE_LEG` and reads zero files — preserving `#12717`'s rule that shape validation must never sit inside a skippable branch) and **strictly before** `legs="scripts/ci-oracle-lane-legs.tsv"` (`[ ! -f "$legs" ]`, `:2463`), exiting `0` with an explicit notice (`oracle-index-check: docs-only (oracle_only=true, docs_only=true) — no oracle/index/script surface touched; validation manifest skipped`).

### Workstream 3 — Fix `#10287` Container `safe.directory` & Fast-Path `e2e` on `merge_group` (CTO T4)
- In `scripts/ci-e2e-classify.sh`: admit `pull_request|merge_group)` in `case "$event"` (outside `# BEGIN/END mode-aware-row-parse`, preserving byte-identical parity with `scripts/ci-shard-totality-classify.sh` verified by `ci-shard-totality-skip.test.sh`). Keep `push|workflow_dispatch|workflow_run|schedule|release|workflow_call)` returning `true`.
- In `.github/workflows/ci.yml` (`e2e`):
  - Keep job-level `needs: [push-dedupe]` and `if:` unchanged (required check never job-level skipped on `pull_request` or `merge_group`).
  - Update checkout `fetch-depth` to `${{ (github.event_name == 'pull_request' || github.event_name == 'merge_group') && '0' || '1' }}` (quoted `'0'` and `'1'`).
  - Pass `MERGE_GROUP_BASE_SHA: ${{ github.event.merge_group.base_sha }}` and `MERGE_GROUP_HEAD_SHA: ${{ github.event.merge_group.head_sha }}` in `Classify e2e applicability` step `env:`.
  - Inside `Classify e2e applicability` (keeping `ungated_runs == 1`): ONLY when `EVENT_NAME` is `pull_request` or `merge_group`, allocate ONE container-local scratch directory under `/tmp` (fallback `${TMPDIR:-/tmp}` only if `/tmp` is unwritable — never host-mounted `$RUNNER_TEMP` = `/__w/_temp`, so `uid=0` leaves zero root-owned files on the host `uid=1001` bind mount) with ONE `trap '[ -z "${_e2e_tmp:-}" ] || rm -rf "$_e2e_tmp"' EXIT` holding all three ephemeral files (`$_e2e_tmp/git.err`, `$_e2e_tmp/safe.gitconfig`, `$_e2e_tmp/ci-e2e-classify.sh`), initialize `GIT_ERR=""` upfront (preventing unbound-variable crash under `set -u` if `mktemp -d` fails), pin `core.quotePath true` (defense in depth against control-byte smuggling), and register exact `$(pwd -P)` in `GIT_CONFIG_GLOBAL` so Git 2.34.1 in the Playwright container trusts `/__w/soleur/soleur`:
    ```bash
    _e2e_tmp=""
    GIT_ERR=""
    trap '[ -z "${_e2e_tmp:-}" ] || rm -rf "$_e2e_tmp"' EXIT
    _safe_ok=0
    if _e2e_tmp="$(mktemp -d /tmp/e2e-classify.XXXXXX 2>/dev/null || mktemp -d "${TMPDIR:-/tmp}/e2e-classify.XXXXXX" 2>/dev/null)"; then
      GIT_ERR="$_e2e_tmp/git.err"
      SAFE_GITCONFIG="$_e2e_tmp/safe.gitconfig"
      : > "$GIT_ERR"
      if _repo_phys="$(pwd -P 2>>"$GIT_ERR")" \
        && git config --file "$SAFE_GITCONFIG" --add safe.directory "$_repo_phys" 2>>"$GIT_ERR" \
        && git config --file "$SAFE_GITCONFIG" core.quotePath true 2>>"$GIT_ERR"; then
        export GIT_CONFIG_GLOBAL="$SAFE_GITCONFIG"
        _safe_ok=1
      fi
    fi
    ```
  - On `pull_request`: include `[ "$_safe_ok" -eq 1 ] && [ -n "${GITHUB_BASE_REF:-}" ]` as preceding conjuncts before the verbatim anchored commands `CHANGED="$(git diff --raw --no-color --no-ext-diff --ignore-submodules=none "origin/${GITHUB_BASE_REF}...HEAD" 2>>"$GIT_ERR")"` and `git show "origin/${GITHUB_BASE_REF}:scripts/ci-e2e-classify.sh" > "$_e2e_tmp/ci-e2e-classify.sh" 2>>"$GIT_ERR" && [ -s "$_e2e_tmp/ci-e2e-classify.sh" ]` (preserving `ci-e2e-skip-anchors.test.sh:225,241` verbatim and feeding via here-string `<<<"$CHANGED"`), with guarded `_git_err="mktemp-failed"; [ -n "$GIT_ERR" ] && [ -r "$GIT_ERR" ] && _git_err="$(head -c 300 "$GIT_ERR" 2>/dev/null | tr '\r\n' '  ' || true)"` in the warning.
  - On `merge_group`: use `${MERGE_GROUP_BASE_SHA:-}` and `${MERGE_GROUP_HEAD_SHA:-}` everywhere (safe under `set -u`), check `[ "$_safe_ok" -eq 1 ]`, validate both SHAs match `^[0-9a-f]{40}$`, verify both are commit objects (`[ "$(git cat-file -t "$MERGE_GROUP_BASE_SHA" 2>>"$GIT_ERR")" = "commit" ]` and `[ "$(git cat-file -t "$MERGE_GROUP_HEAD_SHA" 2>>"$GIT_ERR")" = "commit" ]`, rejecting annotated tag object SHAs), verify `_head_sha="$(git rev-parse HEAD 2>>"$GIT_ERR")" && [ "$_head_sha" = "$MERGE_GROUP_HEAD_SHA" ]`, verify `git merge-base --is-ancestor "$MERGE_GROUP_BASE_SHA" "$MERGE_GROUP_HEAD_SHA" 2>>"$GIT_ERR"` (handles both 1-PR and N-PR queue batches), run two-dot `CHANGED="$(git diff --raw --no-color --no-ext-diff --ignore-submodules=none "${MERGE_GROUP_BASE_SHA}..${MERGE_GROUP_HEAD_SHA}" -- 2>>"$GIT_ERR")"`, extract base classifier `git show "${MERGE_GROUP_BASE_SHA}:scripts/ci-e2e-classify.sh" > "$_e2e_tmp/ci-e2e-classify.sh" 2>>"$GIT_ERR" && [ -s "$_e2e_tmp/ci-e2e-classify.sh" ]`, and execute `APPLICABLE="$(bash "$_e2e_tmp/ci-e2e-classify.sh" merge_group <<<"$CHANGED")"` inside `then` (so a non-zero exit from a broken classifier reds the job). On fallback, guard EVERY diagnostic probe (`if ...; then x=yes; else x=no; fi` / `|| true` so `set -euo pipefail` cannot abort before `APPLICABLE=true`), read `_git_err` via the guarded `head -c 300 "$GIT_ERR" | tr '\r\n' '  '` helper, emit `merge_group`-specific diagnostics (`git stderr: [$_git_err] safe_ok=$_safe_ok mg_base_ok=... mg_head_ok=... head_match=... is_ancestor=... shallow=... uid=...`), and set literal `APPLICABLE=true`.
  - On any other event (`push`, `workflow_dispatch`, etc.): set literal `APPLICABLE=true` directly with zero temp-file or git-config overhead — never execute the checked-out candidate classifier (matching `#12717` hardening).
  - Tighten all 4 heavy/upload step gates (`Install dependencies`, `Install web-platform dependencies`, `Run E2E tests`, `Upload test results on failure`) from `steps.detect.outputs.applicable == 'true'` to `steps.detect.outputs.applicable != 'false'` (retaining `failure() &&` on upload and `== 'false'` on `Record e2e skip verdict`).

## Technical Approach

### Architecture

- **Trust boundary preserved:** Both classifiers (`scripts/ci-oracle-lane.sh` and `scripts/ci-e2e-classify.sh`) execute strictly from the **base commit** (`git show`) on `pull_request` and `merge_group`. Neither PRs nor merge-queue candidates can weaken the gate judging them, and both fail closed during rollout while the base commit predates this PR.
- **Required-check & aggregator boundary untouched:** `test` aggregator (`AGG_DIGEST`), `oracle-index-check` job-level `if:`/`needs:`, `e2e` job-level `if:`/`needs:`, `scripts/required-checks.txt`, `scripts/pr-fanout-ledger.txt` (21 jobs), and `web-platform-release.yml` CI budget path all stay unchanged.
- **Post-merge backstop & non-`.md` KB residual:** While `CI_ORACLE_LANE=on`, a `.md` docs-only `merge_group` skips the 7 heavy legs (`test-webplat`, `test-webplat-mutations`, `test-bun`, `test-scripts`, `test-scripts-heavy`, `web-platform-build`, `shard-totality-mutations`), so `push-dedupe` Guard 3 refuses elision (`elide=false`) and the post-merge `push` run executes the full battery (including `test-affected-kb-consumers` and full `e2e`). Two cases have no post-merge `e2e` backstop when `CI_PUSH_DEDUPE=on`: (a) `CI_ORACLE_LANE` unset/off on a docs-only diff, and (b) non-`.md` additions/modifications under `knowledge-base/**` (e.g. `.c4`, `.pen`, `.json`) where `oracle-selection` (`knowledge-base/?*.md`) emits `oracle_only=false`, all 7 heavy legs succeed on `merge_group`, `e2e` (`knowledge-base/*`) skips in-job, and `push-dedupe` elides `push`. Both are safe because `apps/web-platform/e2e/` and `apps/web-platform/playwright.config.ts` have zero live reads of `knowledge-base/` or root `*.md`, and this plan adds a static disjointness assertion in `plugins/soleur/test/ci-e2e-skip-anchors.test.sh` to prevent future drift.
- **Concurrent-PR disjointness:** Zero edits to `scripts/required-check-wallclock-bounds.tsv`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, or `scripts/test-all.sh`. Only `scripts/test-all-affected.test.sh` is shared with PR `#13920`, and our 1-line edit inside `build_sandbox` (`_diff_touches()` seam) is completely disjoint from PR `#13920`'s edits (`run_arm` mutation helper and `f2w`–`f2z`).
- **Oracle-review gate:** Editing `.github/workflows/ci.yml`, `scripts/ci-oracle-lane.sh`, and `scripts/ci-oracle-lane.test.sh` intersects `scripts/ci-oracle-surface.txt`, so `oracle-review-required` (`ADR-276` Amendment `2026-12-04`) enforces an admin/maintainer author or SHA-bound `APPROVED` review before merge.
- **Zero-headroom repo-global ratchet hygiene (deepen-plan §4.45):**
  - `plugins/soleur/test/fixture-env-adoption.test.sh` (`OUT_N=23/23`, scans heredocs!): in `ci-classify-step-exec.test.sh`, route every fixture git write through `"${g[@]}"`, and inside the `#10287` ownership-shim heredoc invoke `"$REAL_GIT"` (NEVER bare `git "$@"`, which bumps `OUT_N` to `24` and reds CI).
  - `plugins/soleur/test/fixture-relative-assert.test.sh` (exact baselines: `ci-oracle-lane.sh=8`, `ci-oracle-lane.test.sh=2`, `ci-classify-step-exec.test.sh=0`, `ci-e2e-skip-anchors.test.sh=0`): edit existing `>> "$OUT"` / `>> "$SUMMARY"` lines in place in `scripts/ci-oracle-lane.sh` (zero new write/rm lines); call standalone `assert_fixture_dir "$dir"` inside every new helper/block before writes or `rm`.
  - `scripts/lint-trap-tempfile-ownership.py` (`shell=37/37`, `rule-e=7/7`): never write `mktemp -d /tmp/...` or a second `trap ... EXIT` inside `.test.sh` files (allocate all test fixtures/shims/symlinks under `$WORK_ROOT` / `$SANDBOX`).
  - `scripts/test-affected-kb-consumers.baseline.txt`: never add new real `knowledge-base/<subdir>` path literals (even in comments) to `ci-classify-step-exec.test.sh` or `ci-e2e-skip-anchors.test.sh`.
  - `scripts/ci-oracle-lane.test.sh` sed anchors: keep verbatim `O-SURFACE` header/closer, `O-DEFAULTS` single-line `printf`, `O-DOCPARITY` `is_doc_path()`, `_never_a_member_) return 0 ;;`, `# GUARD:O-DIAGRAMS-FLAG`, and `if [ "$active" != true` prefix.

### Files to Edit

1. `scripts/test-all-affected.test.sh` — default `_diff_detect_ok=1; _diff_head_ok=1` when `SANDBOX_DIFF_NAMES` is set in `build_sandbox` (before explicit `SANDBOX_DETECT_OK`/`SANDBOX_HEAD_OK` overrides).
2. `scripts/ci-oracle-lane.sh` — add fail-closed 6th output `docs_only` (`O-DEFAULTS`, `on_exit`, single `plain_docs` boolean inside the preserved `GUARD:O-SURFACE` block clearing on `ORACLE_INDEX`, `is_oracle_data_path`, `diagrams/*`, or non-`A`/`M` `100644`, `# GUARD:O-DOCS-ONLY`, grammar check, `O1-FINAL-BLOCK`, `O1-STDOUT-BLOCK`, `emit_notice`, `$SUMMARY`).
3. `scripts/ci-e2e-classify.sh` — admit `merge_group` alongside `pull_request` in `case "$event"` (preserving `# BEGIN/END mode-aware-row-parse` byte-for-byte) and update header comments.
4. `.github/workflows/ci.yml` — wire `docs_only` output and `no_base_driver` fallback in `oracle-selection`; drop `fetch-depth: 0` → `fetch-depth: 1`, remove `SOLEUR-DEBT` and `Fetch origin/main` step, gate checkout on `oracle_only == 'true' && docs_only != 'true'`, and add `DOCS_ONLY` early-exit in `oracle-index-check`; fix `#10287` `SAFE_GITCONFIG` (`GIT_CONFIG_GLOBAL` + `$(pwd -P)`), widen `fetch-depth` to `pull_request || merge_group`, add base-sourced `merge_group` classification + literal `APPLICABLE=true` on non-PR/non-MG events, and tighten 4 heavy/upload step gates to `!= 'false'` in `e2e`.
5. `scripts/ci-oracle-lane.test.sh` — update `DEFAULTS`, output parser (`6|12` lines), add `docs_only` positive/negative/delete/`100755`/diagrams/mixed rows and `O-DOCS-ONLY` mutation killer, add `oracle-index-check` sandbox cases for `DOCS_ONLY=true|false|""|unset|bogus`, and update `G4 row4b` to pin `fetch-depth: 1`, new checkout `if:`, and absence of `Fetch origin/main`.
6. `scripts/ci-push-dedupe.test.sh` — add `"docs_only"` to `OSEL-OUTPUTS` set in `chk.py` (`orasel` mode); note `ocensus` already whitelists `oracle-index-check.steps.*.if` and `oracle-index-check.steps.*` for `needs.oracle-selection` reads, so `OSEL-OUTPUTS` is the only required pin update.
7. `plugins/soleur/test/ci-e2e-skip-anchors.test.sh` — replace single `merge_group` true row with full `merge_group` matrix, update `fetch-depth` anchor, add `merge_group` base-ref/two-dot/literal-else/`SAFE_GITCONFIG` anchors, add static disjointness assertion verifying `apps/web-platform/e2e/` and `apps/web-platform/playwright.config.ts` carry zero live repo-fs reads (`readFile|readdir|createReadStream|statSync|existsSync|openSync|\.\./\.\./knowledge-base|README\.md|AGENTS\.md|CLAUDE\.md`, avoiding false-positives on `nav-states-shell.e2e.ts` mock UI strings), update heavy-step gate pin from `== 'true'` (`4` → `0`) to `!= 'false'` (`4`), and raise the anti-vacuity assertion floor (inline integer literal, never `readonly`) from `70` to `>= 85`.
8. `plugins/soleur/test/ci-shard-totality-skip.test.sh` — update `e2e_section` `fetch-depth` ternary check for `pull_request || merge_group`.
9. `plugins/soleur/test/ci-classify-step-exec.test.sh` — enforce per-event env parity (`GITHUB_BASE_REF` passed only on `pull_request`, `MERGE_GROUP_*_SHA` passed only on `merge_group`), add `e2e` executed `merge_group` cases (1-PR docs, 2-PR batch docs, code, mixed, delete, symlink, execbit, weak candidate classifier, pre-merge transition classifier, >64 KB diff, missing/bad SHA, non-ancestor, `HEAD` mismatch), add `push` tampered-classifier literal-true test, add a non-vacuous `#10287` ownership-shim test under `$WORK_ROOT` (a `PATH`-prepended `git` wrapper over a symlinked repo path that passes `git config --file ...` to `"$REAL_GIT"`, never invokes bare `git` in the heredoc per `fixture-env-adoption`, ignores `-c safe.directory`, and exits `128` unless `-f "$GIT_CONFIG_GLOBAL"` contains `safe.directory` equal to `$(pwd -P)`, with negative controls for `/dev/null`, logical symlink path, and `-c safe.directory`), and raise the anti-vacuity assertion floor (inline integer literal) from `63` to `>= 75`.
10. `knowledge-base/engineering/architecture/decisions/ADR-276-demand-first-hosted-runner-budget-merge-group-is-the-full-battery-authority.md` — append Stage status bullet and dated `## Amendment 2026-12-11` recording `oracle-index-check` `docs_only` scoping, `#12262` depth-1 debt retirement, `#10287` fix, and `e2e` `merge_group` extension under the `#12717` full-equivalent evidence doctrine.
11. `knowledge-base/engineering/operations/runbooks/ci-oracle-lane.md` — document the `docs_only` notice/output field, pure-docs `oracle-index-check` skip behavior, and updated depth-1 checkout contract.

### Files to Create

None (all behavior, guards, and documentation extend existing registered files — zero new test registrations needed, avoiding `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`).

### Implementation Phases

#### Phase 1: Clear `oracle-index-check` `fetch-depth: 0` Debt (`#12262`)
- Edit `scripts/test-all-affected.test.sh` (`build_sandbox`, `_diff_touches()` injection): replace single `_diff_names` assignment on `${SANDBOX_DIFF_NAMES+x}` with `{ _diff_names="$SANDBOX_DIFF_NAMES"; _diff_detect_ok=1; _diff_head_ok=1; }` strictly before the `SANDBOX_DETECT_OK` / `SANDBOX_HEAD_OK` overrides.
- Verify rows `f`, `h`, `i`, `k`, `k2`, `k3`, `k3b`, `p3`, `sc4`, `sc7` in `scripts/test-all-affected.test.sh` locally AND inside a temporary `git clone --depth 1` with `origin/main` deleted.
- **Success criteria:** All 10 manifest rows in `scripts/ci-oracle-lane-suites.txt` pass in a real `--depth 1` clone with `git rev-parse --verify origin/main` failing.

#### Phase 2: Scope `oracle-index-check` via Fail-Closed `docs_only` Output
- Write RED test rows first in `scripts/ci-oracle-lane.test.sh` (6-output `DEFAULTS`, `docs_only` matrix covering pure `A`/`M` `100644` docs, `D` deletion, `100755` mode, `diagrams/*.md`, mixed docs+index, `_never_a_member_` oracle-data path, `oracle_only=false`, `O-DOCS-ONLY` mutation killer, `oracle-index-check` sandbox rows for `DOCS_ONLY=true` with valid `ORACLE_LEG=1/2`, `DOCS_ONLY=true` with malformed/unset `ORACLE_LEG` failing closed, `DOCS_ONLY=false|""|unset|bogus`, and `G4 row4b` depth-1 + checkout `if:` + no fetch step) and `scripts/ci-push-dedupe.test.sh` (`OSEL-OUTPUTS`).
- Implement `docs_only` in `scripts/ci-oracle-lane.sh` (preserving `if is_oracle_data_path "$p" || is_doc_path "$p"; then ... fi  # GUARD:O-SURFACE` and all sed anchors verbatim, editing existing `>> "$OUT"`/`>> "$SUMMARY"` in place) and wire `oracle-selection` + `oracle-index-check` (depth-1, drop `Fetch origin/main`, checkout `if:`, `DOCS_ONLY` early exit strictly after `ORACLE_LEG` validation and strictly before `legs="scripts/ci-oracle-lane-legs.tsv"`) in `.github/workflows/ci.yml`.
- **Success criteria:** `bash scripts/ci-oracle-lane.test.sh`, `bash scripts/ci-push-dedupe.test.sh`, and `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh` all pass with zero mutant survivals and `AGG_DIGEST` unchanged.

#### Phase 3: Fix `#10287` & Fast-Path `e2e` on `merge_group`
- Write RED test rows first in `plugins/soleur/test/ci-e2e-skip-anchors.test.sh` (`merge_group` classifier matrix, widened `fetch-depth`, `merge_group` diff/base-ref/literal-else/`SAFE_GITCONFIG` anchors, static `apps/web-platform/e2e/` fs-read disjointness assertion, `!= 'false'` == 4 & `== 'true'` == 0 gate counts, raise floor `70` → `>= 85`), `plugins/soleur/test/ci-shard-totality-skip.test.sh` (widened `e2e_section` `fetch-depth` pin), and `plugins/soleur/test/ci-classify-step-exec.test.sh` (per-event env parity, `e2e` executed `merge_group` 1-PR/2-PR/code/mixed/delete/symlink/execbit/weak/transition/big/bad-sha/non-ancestor/head-mismatch + `push` tampered-classifier + non-vacuous `#10287` `"$REAL_GIT"` ownership-shim with negative controls over symlinked repo path under `$WORK_ROOT`, raise floor `63` → `>= 75`).
- Update `scripts/ci-e2e-classify.sh` (`pull_request|merge_group`) and `.github/workflows/ci.yml` (`e2e` checkout `fetch-depth`, unified container-local `mktemp -d /tmp/e2e-classify.XXXXXX` + `GIT_ERR=""` init + `EXIT` cleanup inside `pull_request|merge_group` only, `$(pwd -P)` + `core.quotePath true` + `export GIT_CONFIG_GLOBAL`, `[ -n "${GITHUB_BASE_REF:-}" ]` conjunct preserving lines 225/241 verbatim, `merge_group` arm with `cat-file -t commit` + `AP-022`-guarded diagnostic probes and guarded `head -c 300 "$GIT_ERR" | tr '\r\n' '  '`, literal `APPLICABLE=true` else arm, `!= 'false'` heavy-step gates).
- **Success criteria:** `bash plugins/soleur/test/ci-e2e-skip-anchors.test.sh`, `bash plugins/soleur/test/ci-shard-totality-skip.test.sh`, `bash plugins/soleur/test/ci-classify-step-exec.test.sh`, and `bash scripts/probe-merge-group-coverage.sh` all pass.

#### Phase 4: Architecture Documentation, Duplicate-Key & Full Verification
- Append Stage status bullet and `## Amendment 2026-12-11` to `ADR-276`, and update `knowledge-base/engineering/operations/runbooks/ci-oracle-lane.md`.
- Run workflow & repo-global verification suite:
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
  - Real `git clone --depth 1` execution of all 10 rows of `scripts/ci-oracle-lane-suites.txt` (with `origin/main` absent).
  - `git merge-tree --write-tree origin/main HEAD` clean-merge check.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Job-level `if:` skip on `oracle-index-check` + widening `test` aggregator `ORACLE-ONLY-SKIP` | Ruled out by CTO T1: breaks `AGG_DIGEST`, violates `ci.yml` Guard 2 (`oracle-index-check` never tolerated as `skipped` on PR/merge_group), and widens required-aggregator skip tolerance to save <30s of sub-minute no-op legs. |
| Allowing `docs_only=true` on Status `D` (deletions) or `diagrams/*.md` | Ruled out by CTO T2: deleting any `.md` listed in `AFFECTED_*_PATHS` or `test-affected-kb-consumers.baseline.txt` legitimately fails `lint-orphan-test-suites.sh`, `test-affected-kb-consumers.test.sh`, and `test-all-affected.test.sh` rows `v1`/`v2`; `diagrams=0` is the stricter default. |
| Fixing `#10287` with `git -c safe.directory="$PWD"` or `safe.directory=<dir>/*` or `--user 1001` | Rejected by Git 2.34.1 and Playwright container constraints: Git 2.34.1 ignores `-c safe.directory` and trailing `/*` globs (requires >= 2.46); `--user 1001` breaks `actions/checkout` on `/__w/_temp`. `GIT_CONFIG_GLOBAL="$SAFE_GITCONFIG"` with exact `$(pwd -P)` works on Git 2.34.1 and under `GIT_CONFIG_GLOBAL=/dev/null`. |
| Keeping `e2e` heavy steps gated on `== 'true'` | Ruled out by CTO T4c: `!= 'false'` fails closed when step output is empty/missing and matches sibling `shard-totality-mutations` and `test-webplat-mutations` (`#12717`). |
| Splitting into 2–3 PRs | Ruled out by CTO T5: multiplies `oracle-review-required` round-trips and full CI runs while all 3 workstreams are cohesive under `#13850` and disjoint from active sibling PRs. |

## Architecture Decision (ADR/C4)

### ADR
- **Amend `ADR-276`** (`knowledge-base/engineering/architecture/decisions/ADR-276-demand-first-hosted-runner-budget-merge-group-is-the-full-battery-authority.md`) in this PR per Decision 3(g): append a dated `### Stage status` line and `## Amendment 2026-12-11 (docs-only oracle-index-check scoping & e2e merge_group fast-path, #13850; closes #10287)` recording:
  1. Retirement of the `#12262` `fetch-depth: 0` debt on `oracle-index-check` and removal of the `#12274` `Fetch origin/main` step.
  2. Addition of the fail-closed `docs_only` output on `oracle-selection` so pure-docs (`A`/`M` `100644`, `index_seen=0`, `oracle_data_seen=0`, `diagrams=0`) runs execute `oracle-index-check` as a sub-minute no-op while preserving `test` aggregator `AGG_DIGEST` and post-merge `push` backstop (`push-dedupe` Guard 3).
  3. Repair of `#10287` (`safe.directory` via temp `GIT_CONFIG_GLOBAL`) and extension of `e2e`'s base-sourced in-job docs-only skip to `merge_group` under the `#12717` full-equivalent evidence doctrine (explicitly documenting both no-post-merge-backstop cases under `CI_PUSH_DEDUPE=on` — `CI_ORACLE_LANE` unset/off AND non-`.md` `knowledge-base/*` paths under `CI_ORACLE_LANE=on` — backed by the new static `apps/web-platform/e2e/` disjointness assertion).

### C4 views
- **No C4 edit required** (verified by reading all three files `knowledge-base/engineering/architecture/diagrams/{spec.c4,views.c4,model.c4}` in full and running `bash plugins/soleur/test/c4-count-parity.test.sh` → `Passed: 13, Failed: 0`):
  - **External human actors checked:** `founder`, `teamMember`, `externalCorrespondent` — unchanged (internal CI workflow optimization).
  - **External systems checked:** `github`, `anthropic`, `supabase`, `cloudflare`, `stripe`, `resend`, `sentry`, `betterstack`, `doppler`, `plausible`, `hetzner` — unchanged (`github` CI already modeled; no new vendor or workflow trigger).
  - **Containers / data stores checked:** `dashboard`, `api`, `auth`, `claude`, `skillloader`, `hooks`, `skills`, `agents`, `kb`, `supabase`, `tunnel`, `hetzner` (`playwrightMcp` is `@playwright/mcp` stdio browser proxy, unrelated to CI `e2e`) — unchanged.
  - **Access relationships & embedded cardinalities checked:** C1–C9 in `plugins/soleur/test/c4-count-parity.test.sh` (20 Sentry-heartbeat workflows, 14 `schedule:` + 6 `workflow_dispatch`, 29 cron monitors, 14 Resend emitters, 70 agents) — unchanged (13/13 green).

### Sequencing
- The `ADR-276` amendment lands in the **same PR** as the workflow and script edits (active immediately upon merge; base-ref classifier sourcing ensures the PR's own `merge_group` run fails closed until merged onto `main`).

## User-Brand Impact

- **If this lands broken, the user experiences:** Indirect regression risk only — a fail-open skip in `e2e` or `oracle-index-check` could allow a broken web-platform change or dangling affected-test index entry to merge past `merge_group` and disrupt subsequent releases or CI availability.
- **If this leaks, the user's workflow is exposed via:** No user data, secrets, auth, or PII are touched; `oracle-selection` and `e2e` run with least-privilege `contents: read` and never print paths, SHAs, or secrets in annotations.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Matches `ADR-276`'s declared `aggregate pattern` tier (CTO ruling T5) because an internal CI skip bug affects merge-gate reliability across PRs rather than causing a single-user data breach or billing incident.

## Observability

```yaml
liveness_signal:
  what: "Per-run GitHub Actions check-run notices (`SOLEUR_ORACLE_LANE ... docs_only=<true|false>`, `oracle-index-check: docs-only ...`, `e2e applicable=<true|false> (event=<event>)`, `e2e skipped: no app-affecting paths`) and step summaries in CI workflow runs"
  cadence: "per-run (every pull_request and merge_group CI run)"
  alert_target: "PR / merge-queue required-check status (`test` and `e2e`) + `post-merge-monitor.yml` on post-merge main push failure"
  configured_in: ".github/workflows/ci.yml (oracle-selection, oracle-index-check, e2e jobs) and scripts/ci-oracle-lane.sh"

error_reporting:
  destination: "GitHub Actions job annotations (`::warning::` on fail-closed fallback, `::error::` on invalid classifier verdict or malformed oracle leg) and required-check failure on `test` / `e2e`"
  fail_loud: "`::warning::e2e classification fell back to enum-failed; ...` (fail-closed run of full e2e with measured git stderr + boolean cause flags) and `::error::classifier emitted invalid verdict` (red required check)"

failure_modes:
  - mode: "Playwright container dubious ownership or missing git ref causes `e2e` classification fallback on `pull_request` or `merge_group`"
    detection: "Job annotation `::warning::e2e classification fell back to enum-failed` naming `safe_ok`, `mg_base_ok`, `mg_head_ok`, `head_match`, `is_ancestor`, `shallow`, `uid`, and capped `git stderr`"
    alert_route: "Visible on PR/merge_group run annotations + surfaces in weekly required-check wall-clock watch (`scripts/watch-wallclock-p90-11774.sh`)"
  - mode: "Base-ref `scripts/ci-oracle-lane.sh` missing or driver aborts mid-run"
    detection: "`::notice title=ci-oracle-lane::SOLEUR_ORACLE_LANE ... reason=no_base_driver|lever_error|signalled oracle_only=false docs_only=false active=false` and fail-closed execution of full battery"
    alert_route: "Visible on PR/merge_group run annotations; full battery protects merge gate"
  - mode: "Status-A docs addition triggers rare `test-affected-kb-consumers` trim-up/dir-ref violation while `oracle-index-check` skipped"
    detection: "Post-merge `push` full battery (`push-dedupe` Guard 3 refuses elision when `oracle-selection` skipped legs on `merge_group`) fails `test-scripts` on `main`"
    alert_route: "`post-merge-monitor.yml` / `main-health-monitor.yml` alert on red `main` CI run"
  - mode: "Classifier outputs malformed verdict or sentinel contract drifts"
    detection: "Required check `e2e` exits 1 (`::error::classifier emitted invalid verdict`) or pre-merge sentinel suites (`ci-oracle-lane.test.sh`, `ci-e2e-skip-anchors.test.sh`, `ci-classify-step-exec.test.sh`, `ci-push-dedupe.test.sh`) fail"
    alert_route: "Blocks PR merge in CI"

logs:
  where: "GitHub Actions workflow run logs and job step summaries for `.github/workflows/ci.yml`"
  retention: "90 days (GitHub Actions default repository log retention)"

discoverability_test:
  command: "grep -F -e 'SOLEUR_ORACLE_LANE' -e 'e2e skipped: no app-affecting paths' scripts/ci-oracle-lane.sh .github/workflows/ci.yml"
  expected_output: "SOLEUR_ORACLE_LANE"
```

## Guard Contract

### Guard 1 — `oracle-selection` `docs_only` Fail-Closed Output & `oracle-index-check` Depth-1 / Scoping Contract

**Property.** `scripts/ci-oracle-lane.sh` emits `docs_only=true` only when `oracle_only=true`, `scripts/lib/test-affected-paths.sh` is untouched, no oracle data path or `diagrams/*` path is touched, and every changed entry is an ordinary-mode `100644` addition (`A`) or modification (`M`); `oracle-index-check` runs on `fetch-depth: 1` without `Fetch origin/main`, skips checkout and manifest only when `docs_only == 'true'`, and fails closed (runs manifest) when `DOCS_ONLY` is unset, empty, `false`, or malformed.

**Assembly.** Two structural chokepoints enforced by `scripts/ci-oracle-lane.test.sh` and `scripts/ci-push-dedupe.test.sh`:
1. `scripts/ci-oracle-lane.sh` — single per-path diff loop (`# GUARD:O-DOCS-ONLY`), `O-DEFAULTS`, `on_exit`, grammar re-validation, and `O1-FINAL-BLOCK`/`O1-STDOUT-BLOCK`, wired into `.github/workflows/ci.yml` (`oracle-selection.outputs` + `no_base_driver`, pinned by `scripts/ci-push-dedupe.test.sh` `OSEL-OUTPUTS`).
2. `.github/workflows/ci.yml` `oracle-index-check` — checkout step (`G4 row4b`: 1 checkout, first step, `fetch-depth: 1`, `if: needs.oracle-selection.outputs.oracle_only == 'true' && needs.oracle-selection.outputs.docs_only != 'true'`, no `Fetch origin/main` step) and extracted manifest step body executed in sandbox (`G4 row4` with `DOCS_ONLY=true|false|""|unset|bogus`).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `# GUARD:O-DOCS-ONLY` gate in `scripts/ci-oracle-lane.sh` so `docs_only=true` fires on an index edit, `diagrams/*.md`, status `D`, or mode `100755` | RED |
| 2 | Drop `docs_only` from `oracle-selection.outputs` or alter `O-DEFAULTS` / `O1-FINAL-BLOCK` line count so the output parser or `OSEL-OUTPUTS` dispatches zero checks / mismatched keys | RED |
| 3 | Supply a 2-file diff whose FIRST file is a compliant `A`/`M` `100644` doc (`knowledge-base/a.md`) and whose SECOND file is a deletion (`D`), `100755` `.md`, `diagrams/README.md`, or `scripts/lib/test-affected-paths.sh` in-extent edit — a check stopping at the first file must fail | RED |
| 4 | Mutate `oracle-index-check` checkout in `ci.yml` (restore `fetch-depth: 0`, flip `docs_only != 'true'` to `== 'true'`, move checkout after manifest step, or re-add `Fetch origin/main`) | RED |
| 5 | Run extracted `oracle-index-check` manifest step with `ORACLE_ONLY=true` and `DOCS_ONLY=""` or `DOCS_ONLY` unset (simulating transition base driver) or `DOCS_ONLY=invalid`, OR with `DOCS_ONLY=true` and `ORACLE_LEG=bogus` (malformed matrix leg) — step must execute manifest / fail closed on malformed `ORACLE_LEG`, never silently skip | RED |

### Guard 2 — `e2e` Container `safe.directory` & `merge_group` Base-Sourced Skip Contract

**Property.** `e2e` in `.github/workflows/ci.yml` skips its 4 heavy/upload steps only when the base-sourced `scripts/ci-e2e-classify.sh` returns exact `false` on a `pull_request` or validated `merge_group` (`40-hex` commits, `HEAD == MERGE_GROUP_HEAD_SHA`, `is-ancestor`, two-dot batch diff) consisting solely of `A`/`M` `100644` `knowledge-base/*` or root `*.md` paths, while resolving git inside the container via guarded `GIT_CONFIG_GLOBAL` (`$(pwd -P)`), returning literal `APPLICABLE=true` on non-PR/non-MG events, and failing closed (`!= 'false'`) on any error or empty output.

**Assembly.** Three structural chokepoints enforced by `plugins/soleur/test/ci-e2e-skip-anchors.test.sh`, `plugins/soleur/test/ci-shard-totality-skip.test.sh`, and `plugins/soleur/test/ci-classify-step-exec.test.sh`:
1. `scripts/ci-e2e-classify.sh` — `case "$event"` (`pull_request|merge_group`) + byte-identical `# BEGIN/END mode-aware-row-parse` block (pinned against `scripts/ci-shard-totality-classify.sh`).
2. `.github/workflows/ci.yml` `e2e` job — checkout `fetch-depth: ${{ (github.event_name == 'pull_request' || github.event_name == 'merge_group') && '0' || '1' }}`, single unconditional `Classify e2e applicability` step (`ungated_runs == 1`) with guarded `SAFE_GITCONFIG` + `GIT_CONFIG_GLOBAL`, base-ref `git show` on both `pull_request` and `merge_group`, literal `APPLICABLE=true` on `else`, and `4` `steps.detect.outputs.applicable != 'false'` heavy/upload step gates.
3. Executed step replay (`plugins/soleur/test/ci-classify-step-exec.test.sh`) — extracts and executes the real `Classify e2e applicability` `run:` block in real git fixtures under `bash --noprofile --norc -eo pipefail` with `GIT_CONFIG_GLOBAL=/dev/null`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replace `git show "${MERGE_GROUP_BASE_SHA}:scripts/ci-e2e-classify.sh"` with checked-out `scripts/ci-e2e-classify.sh` (candidate-tampered `weak` fixture emits `false` on a code `merge_group` batch) | RED |
| 2 | Drop assertion count below raised floor (`< 85` in `ci-e2e-skip-anchors.test.sh` or `< 75` in `ci-classify-step-exec.test.sh`) or drop `!= 'false'` gate from one of the 4 heavy/upload steps | RED |
| 3 | Build a 2-PR `merge_group` batch whose FIRST commit adds a compliant `100644` `knowledge-base/a.md` and whose SECOND commit touches `apps/web-platform/x.ts` (or deletes a `.md` / adds a `100755` `.md`) — `applicable` must be `true` without `fell back to enum-failed` | RED |
| 4 | Reorder or remove `SAFE_GITCONFIG` / `export GIT_CONFIG_GLOBAL` before `git diff`, or use unquoted `&& 0 || 1` in `e2e` `fetch-depth` | RED |
| 5 | Tamper checked-out `scripts/ci-e2e-classify.sh` to emit `false` and run `Classify e2e applicability` under `EVENT_NAME=push` — verdict must remain literal `applicable=true` | RED |

### Guard 3 — `scripts/test-all-affected.test.sh` Depth-1 Hermetic Sandbox Contract

**Property.** `build_sandbox` in `scripts/test-all-affected.test.sh` isolates every `SANDBOX_DIFF_NAMES`-driven row from ambient `origin/main` while honoring explicit `SANDBOX_DETECT_OK=0` and `SANDBOX_HEAD_OK=0` overrides (`h`, `i`, `p3`, `sc7`).

**Assembly.** Single injection chokepoint in `scripts/test-all-affected.test.sh::build_sandbox()` (`_diff_touches()` anchor), verified by running rows `f`, `h`, `i`, `k`, `k2`, `k3`, `k3b`, `p3`, `sc4`, `sc7` and all 10 manifest rows of `scripts/ci-oracle-lane-suites.txt` inside a `git clone --depth 1` checkout lacking `origin/main`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move `_diff_detect_ok=1; _diff_head_ok=1` AFTER the `SANDBOX_DETECT_OK`/`SANDBOX_HEAD_OK` override lines — rows `h`, `i`, `p3` must fail (reorder row) | RED |
| 2 | Remove `_diff_detect_ok=1; _diff_head_ok=1` default from `SANDBOX_DIFF_NAMES` — rows `f`, `k`, `k2`, `k3`, `k3b`, `sc4` must fail in a depth-1 clone without `origin/main` | RED |
| 3 | Drop `SANDBOX_DIFF_NAMES` injection on a second member after a compliant first row (`sc4` after `f`) or skip executing rows (`DECLARED_TOTAL` / `ROWS_BLOCK_CASES` mismatch) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13850] 1. Clear the `SOLEUR-DEBT` in `.github/workflows/ci.yml` (`oracle-index-check`) so the 5 shards drop `fetch-depth: 0`." | Phase 1 & Phase 2 (`scripts/test-all-affected.test.sh`, `.github/workflows/ci.yml`, `scripts/ci-oracle-lane.test.sh`) | mapped |
| 2 | "[brief] default SANDBOX_DETECT_OK and SANDBOX_HEAD_OK to 1 whenever SANDBOX_DIFF_NAMES is set (keeping explicit 0 on rows h and i) so oracle-index-check drops fetch-depth: 0 across all 5 shards." | Phase 1 (`scripts/test-all-affected.test.sh` `build_sandbox`, preserving explicit `0` on `h`, `i`, `p3`, `sc7`) | mapped |
| 3 | "[issue #13850] 2. Evaluate scoping `oracle-index-check` so pure docs/KB PRs that do not touch oracle manifest inputs, scripts, or affected-index definitions skip the 5-shard validation manifest (keeping full validation when any oracle/script/index surface changes, preserving the ADR-276 escape invariant)." | Phase 2 (`scripts/ci-oracle-lane.sh` `docs_only`, `.github/workflows/ci.yml` `oracle-selection` & `oracle-index-check`, CTO rulings T1 & T2) | mapped |
| 4 | "[brief] preserving ADR-276 escape invariant and merge-queue required-check reporting!" | Phase 2 & Phase 4 (`test` aggregator byte-identical, `oracle-index-check` sub-minute no-op concluding `success`, `ADR-276` amendment) | mapped |
| 5 | "[issue #13850] 3. Audit why `e2e` executed for ~8m on a docs-only `merge_group` run (`48346297595`) and fast-path if no web-platform files changed." | Phase 3 (live log audit in Research Insights; `scripts/ci-e2e-classify.sh` + `.github/workflows/ci.yml` `e2e` `merge_group` fast-path) | mapped |
| 6 | "[brief] checking open companion issue #10287: \"ci: e2e markdown-only skip still never fires after #9729 PR A (AC11 failed: git diff runs outside a work tree)\" ... and determining whether #10287 is also closed by this fix." | Phase 3 (live log audit of PR #13834 confirming `fatal: detected dubious ownership`, guarded `SAFE_GITCONFIG` / `GIT_CONFIG_GLOBAL` fix, `closes: [13850, 10287]`) | mapped |
| 7 | "[brief] Avoid touching those overlapping files unless strictly unavoidable (if a test needs registering, check whether an existing test file covers it)." | Technical Approach (zero edits to `scripts/required-check-wallclock-bounds.tsv`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/test-all.sh`; disjoint 1-line hunk in `scripts/test-all-affected.test.sh`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/test-all-affected.test.sh` | asks 1–2 ("default SANDBOX_DETECT_OK and SANDBOX_HEAD_OK to 1 whenever SANDBOX_DIFF_NAMES is set (keeping explicit 0 on rows h and i)") | asked |
| `scripts/ci-oracle-lane.sh` | asks 3–4 ("scoping `oracle-index-check` so pure docs/KB PRs that do not touch oracle manifest inputs, scripts, or affected-index definitions skip the 5-shard validation manifest") | asked |
| `.github/workflows/ci.yml` (`oracle-selection`, `oracle-index-check`, `e2e`) | asks 1, 3, 5, 6 ("Clear the `SOLEUR-DEBT` in `.github/workflows/ci.yml`", "scoping `oracle-index-check`", "fast-path if no web-platform files changed", "companion issue #10287") | asked |
| `scripts/ci-e2e-classify.sh` | asks 5–6 ("fast-path if no web-platform files changed", "checking open companion issue #10287") | asked |
| `scripts/ci-oracle-lane.test.sh` | — | inferred — justification: bi-directional sentinel pinning `oracle-selection` output grammar (`DEFAULTS`, `O_NLINES`), `oracle-index-check` checkout depth/gate (`G4 row4b`), and manifest replay (`G4 row4`); fails CI if not updated in lockstep. |
| `scripts/ci-push-dedupe.test.sh` | — | inferred — justification: `chk.py` `OSEL-OUTPUTS` pins the exact `oracle-selection.outputs` key set; fails CI without `"docs_only"`. |
| `plugins/soleur/test/ci-e2e-skip-anchors.test.sh` | — | inferred — justification: pins `ci-e2e-classify.sh` `merge_group` behavior, `e2e` `fetch-depth` ternary, and heavy-step gate polarity; fails CI if not updated in lockstep. |
| `plugins/soleur/test/ci-shard-totality-skip.test.sh` | — | inferred — justification: cross-file anchor pins `e2e_section` `fetch-depth` ternary verbatim; fails CI if not updated when `e2e` widens `fetch-depth` to `merge_group`. |
| `plugins/soleur/test/ci-classify-step-exec.test.sh` | — | inferred — justification: executed guard proving real `Classify e2e applicability` step works on `merge_group` and under `GIT_CONFIG_GLOBAL=/dev/null` without `enum-failed` fallback. |
| `ADR-276` dated amendment | ask 4 ("preserving ADR-276 escape invariant") | inferred — justification: ADR-276 Decision 3(g) and `#12717` precedent require a same-PR dated amendment whenever required CI check or `merge_group` skip behavior changes. |
| `knowledge-base/engineering/operations/runbooks/ci-oracle-lane.md` | asks 1, 3 ("Clear the `SOLEUR-DEBT`", "scoping `oracle-index-check`") | inferred — justification: runbook documents the `SOLEUR_ORACLE_LANE` notice schema and `oracle-index-check` contract; keeping it synced prevents operator/agent drift. |

### Split Assessment

- Subsystems touched: 4 — `.github`, `scripts`, `plugins/soleur`, `knowledge-base` (3 code/test roots + 1 docs root)
- Planned files: 11 | Estimated changed lines: ~420
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — touches 4 top-level roots only because ADR-276/runbook documentation (`knowledge-base`) and existing guard tests (`plugins/soleur/test/`) are mechanically pinned to `.github/workflows/ci.yml` and `scripts/`; CTO ruling T5 confirmed single-PR execution keeps bi-directional CI pins atomic and avoids duplicate `oracle-review-required` round-trips.

## Acceptance Criteria

### Functional Requirements

- [ ] **FR-1 (`scripts/test-all-affected.test.sh` `build_sandbox` `_diff_touches()` injection):** Setting `SANDBOX_DIFF_NAMES` (`+x`) defaults `_diff_detect_ok=1` and `_diff_head_ok=1` strictly before the `SANDBOX_DETECT_OK` and `SANDBOX_HEAD_OK` overrides; rows `h`, `i`, `p3`, `sc7` preserve explicit `0`, and all 10 manifest rows of `scripts/ci-oracle-lane-suites.txt` pass inside a real `git clone --depth 1` with no `origin/main` ref.
- [ ] **FR-2 (`.github/workflows/ci.yml` `oracle-index-check` + `scripts/ci-oracle-lane.test.sh` `G4 row4b`):** `oracle-index-check` uses `fetch-depth: 1`, deletes the `#12262` `SOLEUR-DEBT` comment and the `#12274` `Fetch origin/main for the manifest's diff reads` step, gates checkout on `needs.oracle-selection.outputs.oracle_only == 'true' && needs.oracle-selection.outputs.docs_only != 'true'`, and checks `[ "${DOCS_ONLY:-}" = "true" ]` **strictly after** `[ "$ORACLE_ONLY" != "true" ]` and `ORACLE_LEG` shape validation (`.github/workflows/ci.yml:2448-2462`) and **strictly before** `legs="scripts/ci-oracle-lane-legs.tsv"` (exiting `0` with an explicit notice on `docs_only=true`, failing closed on malformed `ORACLE_LEG`, and running the manifest when `DOCS_ONLY` is unset, empty, `false`, or invalid).
- [ ] **FR-3 (`scripts/ci-oracle-lane.sh` + `.github/workflows/ci.yml` `oracle-selection` + `scripts/ci-push-dedupe.test.sh` `OSEL-OUTPUTS`):** `oracle-selection` emits a fail-closed 6th output `docs_only` (`true|false`, default `false` in `O-DEFAULTS`, `on_exit`, `no_base_driver`, `O1-FINAL-BLOCK`, `O1-STDOUT-BLOCK`, `emit_notice`, `$SUMMARY`). Preserving the `GUARD:O-SURFACE` `if` header and all sed anchors verbatim, `docs_only=true` fires iff `oracle_only=true` and `plain_docs=1` (no `ORACLE_INDEX`, no `is_oracle_data_path`, no `diagrams/*`, and every changed entry `(A, 000000->100644)` or `(M, 100644->100644)`; `# GUARD:O-DOCS-ONLY`). `test` aggregator (`AGG_DIGEST`) and `oracle-index-check` job-level `if:`/`needs:` remain byte-identical.
- [ ] **FR-4 (`.github/workflows/ci.yml` `e2e` `Classify e2e applicability`, closes `#10287`):** Only on `pull_request` / `merge_group`, `Classify e2e applicability` initializes `_e2e_tmp=""` and `GIT_ERR=""`, allocates one container-local scratch dir (`mktemp -d /tmp/e2e-classify.XXXXXX`, fallback `${TMPDIR:-/tmp}`, `trap '[ -z "${_e2e_tmp:-}" ] || rm -rf "$_e2e_tmp"' EXIT`) holding `git.err`, `safe.gitconfig`, and `ci-e2e-classify.sh`, registers exact `$(pwd -P)` as `safe.directory` plus `core.quotePath true` exported via `GIT_CONFIG_GLOBAL` before any `git` call, preserves `ungated_runs == 1` and `ci-e2e-skip-anchors.test.sh:225,241` verbatim (`[ -n "${GITHUB_BASE_REF:-}" ]` conjunct), resolves `git diff` and base-ref `git show` inside `mcr.microsoft.com/playwright:v1.58.2-jammy` (`uid=0`, `git 2.34.1`) without dubious-ownership fallback, and falls back cleanly to `APPLICABLE=true` with guarded stderr read if setup fails.
- [ ] **FR-5 (`scripts/ci-e2e-classify.sh` + `.github/workflows/ci.yml` `e2e`):** `e2e` widens checkout `fetch-depth` to `${{ (github.event_name == 'pull_request' || github.event_name == 'merge_group') && '0' || '1' }}`, validates `${MERGE_GROUP_BASE_SHA:-}` and `${MERGE_GROUP_HEAD_SHA:-}` (`^[0-9a-f]{40}$`, both `git cat-file -t ... = commit`, `_head_sha="$(git rev-parse HEAD)" = "$MERGE_GROUP_HEAD_SHA"`, `git merge-base --is-ancestor`, stderr appended via `2>>"$GIT_ERR"`), diffs two-dot `${MERGE_GROUP_BASE_SHA}..${MERGE_GROUP_HEAD_SHA}`, sources `git show "${MERGE_GROUP_BASE_SHA}:scripts/ci-e2e-classify.sh"` (non-empty), feeds via here-string `<<<"$CHANGED"` inside `then`, sets literal `APPLICABLE=true` on `push`/other events without running candidate classifier code or scratch setup, tightens all 4 heavy/upload step gates to `steps.detect.outputs.applicable != 'false'` (`== 'true'` count `0`), and emits `AP-022`-guarded `merge_group`-specific fallback diagnostics (with guarded `head -c 300 "$GIT_ERR" | tr '\r\n' '  '`) on failure. `scripts/ci-e2e-classify.sh` admits `pull_request|merge_group` while keeping `# BEGIN/END mode-aware-row-parse` byte-identical to `scripts/ci-shard-totality-classify.sh`, and `ci-e2e-skip-anchors.test.sh` enforces static `apps/web-platform/e2e/` fs-read disjointness.
- [ ] **FR-6 (`ADR-276` + `knowledge-base/engineering/operations/runbooks/ci-oracle-lane.md`):** Append dated Stage status bullet and `## Amendment 2026-12-11` to `ADR-276` and update `ci-oracle-lane.md` in the same PR.

### Non-Functional Requirements

- [ ] **Deterministic Fast-Path Execution (Pre-Merge Verified):** Over controlled fixture diffs (`scripts/ci-oracle-lane.test.sh` and `plugins/soleur/test/ci-classify-step-exec.test.sh`), a pure-docs `A`/`M` `100644` `pull_request` or `merge_group` diff causes `oracle-index-check` to skip checkout and execute `0` manifest suites (exiting `0`), and causes `e2e` to emit `applicable=false` with all 4 heavy/upload steps gated `!= 'false'` (eliminating the `14m 38s` oracle manifest and `7m 50s` Playwright execution paths; post-merge operational target `<10m` wall-clock / `-80%` runner-minutes tracked in `## Success Metrics`).
- [ ] **Security / Fail-Closed Integrity:** Both classifiers execute strictly from the base commit (`git show`), zero secrets or paths leak into annotations/outputs, `e2e` and `oracle-index-check` never skip at job level on `pull_request`/`merge_group`, and `push` / unknown / malformed inputs always run full batteries.
- [ ] **NFR Register Assessment (`knowledge-base/engineering/architecture/nfr-register.md`):** No runtime container (`dashboard`, `api`, `auth`, `claude`, `supabase`, `tunnel`, `hetzner`) or network link is modified; CI workflow observability (`NFR-001`/`NFR-002` analogues) is strengthened by `docs_only=` notice telemetry and `merge_group`-specific `e2e` fallback diagnostics.
- [ ] **Concurrent-PR Isolation:** `git diff --quiet origin/main...HEAD -- scripts/required-check-wallclock-bounds.tsv scripts/lib/test-affected-paths.sh scripts/suite-durations.tsv scripts/suite-shard-legs.tsv scripts/test-all.sh` exits `0` (zero edits to any of those 5 sibling-PR files against merge-base).

### Quality Gates

- [ ] All updated sentinel/execution suites pass (`ci-oracle-lane.test.sh`, `ci-push-dedupe.test.sh`, `ci-draft-light.test.sh`, `ci-oracle-review.test.sh`, `ci-test-aggregator-diagnosis.test.sh`, `ci-e2e-skip-anchors.test.sh`, `ci-shard-totality-skip.test.sh`, `ci-classify-step-exec.test.sh`, `pr-fanout-ledger.test.sh`, `c4-count-parity.test.sh`, `probe-merge-group-coverage.sh`).
- [ ] `python3 .github/scripts/check-workflow-duplicate-keys.py`, `python3 scripts/lint-workflow-step-env-refs.py .github/workflows/ci.yml`, `python3 scripts/lint-trap-tempfile-ownership.py`, `bash plugins/soleur/test/fixture-env-adoption.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-cd-containment.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash scripts/test-affected-kb-consumers.test.sh`, and `bash scripts/markdown-lint.sh` (on edited `ADR-276` + `ci-oracle-lane.md`) all pass.
- [ ] All 10 rows of `scripts/ci-oracle-lane-suites.txt` pass inside a real `git clone --depth 1` with no `origin/main` ref.
- [ ] Human admin/maintainer author or SHA-bound `APPROVED` review satisfies `oracle-review-required` (`scripts/ci-oracle-surface.txt` touched).

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent (`soleur:engineering:cto`) issued binding technical rulings T1–T5 (persisted in `knowledge-base/project/specs/feat-one-shot-13850-docs-only-merge-group-wallclock/decision-challenges.md`) and classified the work as Medium complexity, Low-Medium risk, single PR, `brand_survival_threshold: aggregate pattern`. Key prerequisites folded into the plan: (1) preserve `test` aggregator `AGG_DIGEST` via Option A (`docs_only` in-job no-op), (2) enforce strict `A`/`M` `100644` + `diagrams=0` + `index_seen=0` + `oracle_data_seen=0` for `docs_only`, (3) verify all 10 manifest rows in a real `git clone --depth 1` without `origin/main`, (4) add full `merge_group` + `SAFE_GITCONFIG` + `push` literal-true executed tests in `ci-classify-step-exec.test.sh`, (5) tighten `e2e` heavy-step gates to `!= 'false'`, and (6) append a dated `ADR-276` amendment in the same PR.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit]** Given a `pull_request` or `merge_group` diff containing only `A`/`M` `100644` files under `knowledge-base/**/*.md` (outside `diagrams/`) or root `*.md` with `SWITCH=on`, when `scripts/ci-oracle-lane.sh` runs, then it emits `oracle_only=true`, `active=true`, and `docs_only=true` (both `GITHUB_OUTPUT` and `SOLEUR_ORACLE_LANE` notice).
- **[unit]** Given `ORACLE_ONLY=true` and `DOCS_ONLY=true`, when the extracted `oracle-index-check` manifest step runs in a bare sandbox without a checkout, then it prints `docs-only` and exits `0` without attempting to read `scripts/ci-oracle-lane-legs.tsv`.
- **[integration]** Given a `git clone --depth 1` of the repository with `origin/main` absent, when all 10 rows of `scripts/ci-oracle-lane-suites.txt` execute, then every row exits `0` (including `test-all-affected-{a,b,c,d}` rows `f`, `h`, `i`, `k`, `k2`, `k3`, `k3b`, `p3`, `sc4`, `sc7`).
- **[integration]** Given a 1-PR or 2-PR `merge_group` batch fixture whose commits only add/modify `100644` `knowledge-base/**/*.md` or root `*.md`, when the extracted `Classify e2e applicability` step executes under `bash --noprofile --norc -eo pipefail` with `GIT_CONFIG_GLOBAL=/dev/null`, then it emits `applicable=false` with zero `fell back to enum-failed` warning.

### Regression Tests

- **[integration — `#10287`]** Given a `pull_request` docs-only fixture accessed through a symlinked repo path with `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_SYSTEM=/dev/null`, and a `PATH`-prepended `git` ownership shim that exits `128` (`fatal: detected dubious ownership`) on repo commands unless `GIT_CONFIG_GLOBAL` points to a readable file containing `safe.directory` equal to `$(pwd -P)`, when the extracted `Classify e2e applicability` step runs, then `SAFE_GITCONFIG` satisfies the shim, `git diff` and base-ref `git show` succeed, and `applicable=false` is emitted without fallback (while removing `SAFE_GITCONFIG` or using logical `$PWD` fails the shim, killing Guard 2 Mutation 4).
- **[unit — `#12262`]** Given `SANDBOX_DIFF_NAMES=` (empty string set via `+x`) paired with `SANDBOX_DETECT_OK=0` (row `h`) or `SANDBOX_HEAD_OK=0` (row `i`) — plus `p3` and `sc7` — in `scripts/test-all-affected.test.sh`, when `run_arm -- --affected` executes, then explicit `0` overrides still degrade to `MODE=full (degraded: undecidable-diff)`.
- **[unit — `#10416` parity]** Given `scripts/ci-e2e-classify.sh` updated to admit `merge_group`, when `plugins/soleur/test/ci-shard-totality-skip.test.sh` runs, then `# BEGIN/END mode-aware-row-parse` byte-parity and all 200-tuple + 9-mutant checks pass.

### Edge Cases

- **[unit]** Given a docs-only diff containing a deletion (`D` on `knowledge-base/a.md`), an executable doc (`100755`), a `knowledge-base/engineering/architecture/diagrams/README.md` edit, or a mixed doc + `scripts/lib/test-affected-paths.sh` in-extent edit, when `scripts/ci-oracle-lane.sh` runs, then `oracle_only=true` and `docs_only=false` (validation manifest still runs).
- **[unit]** Given `ORACLE_ONLY=true` and `DOCS_ONLY` unset, empty `""`, `false`, or `bogus` (simulating a pre-merge base driver during rollout), when the extracted `oracle-index-check` manifest step runs, then it fails closed and executes the leg's manifest members.
- **[integration]** Given a `merge_group` fixture where the checked-out candidate `scripts/ci-e2e-classify.sh` is tampered to unconditionally emit `false`, when a code file changed in the batch (or `EVENT_NAME=push`), then `Classify e2e applicability` emits `applicable=true` (base-ref isolation on `merge_group`; literal `APPLICABLE=true` on `push`).
- **[integration]** Given a `merge_group` fixture with missing/malformed `MERGE_GROUP_BASE_SHA`, `HEAD != MERGE_GROUP_HEAD_SHA`, non-ancestor base/head, or pre-merge frozen base classifier, when `Classify e2e applicability` runs, then it emits `applicable=true` (with `merge_group`-specific diagnostics on SHA/ancestor errors and zero warning on frozen pre-merge base).
- **[integration]** Given a `merge_group` fixture with a code file plus 1,500 markdown files (>64 KB diff listing), when `Classify e2e applicability` runs under `set -euo pipefail`, then here-string feeding avoids SIGPIPE and emits `applicable=true` with exit `0`.

### Integration Verification (for `soleur:qa`)

- **Local deterministic gate:** Run the Phase 4 verification command battery (11 sentinel/guard suites + `check-workflow-duplicate-keys.py` + `git clone --depth 1` 10-row manifest run) — every suite exits `0`.
- **Post-merge canary (first docs-only PR & `merge_group` after merge):** Query job IDs via `gh run view <run-id> --json jobs --jq '.jobs[] | select(.name=="oracle-selection" or .name=="e2e" or (.name | startswith("oracle-index-check"))) | "\(.databaseId)\t\(.name)"'`, then inspect each job's bounded log (`gh api repos/jikig-ai/soleur/actions/jobs/<job-id>/logs | grep -E 'SOLEUR_ORACLE_LANE|oracle-index-check: docs-only|e2e applicable=|e2e skipped:|dubious ownership|enum-failed' | head -50`) to confirm:
  - `oracle-selection` prints `SOLEUR_ORACLE_LANE ... oracle_only=true ... docs_only=true ... active=true`
  - `oracle-index-check (1/5..5/5)` prints `oracle-index-check: docs-only` and finishes in `<1m`
  - `e2e` prints `e2e applicable=false (event=pull_request)` on the PR and `e2e applicable=false (event=merge_group)` on the merge queue with `e2e skipped: no app-affecting paths` and zero `dubious ownership` / `enum-failed` warnings.

## Success Metrics

- Docs-only `merge_group` wall-clock drops from `~33m` (run `48346297595`) toward `<10m`, with critical-path execution dropping from `~15m 29s` to `~2m 11s`.
- Docs-only `merge_group` runner consumption drops from `~68.5` job-minutes to `~11` job-minutes (`-84%`).
- `e2e` docs-only skip fires reliably on both `pull_request` (`#10287` AC11 green) and `merge_group` with zero false-green escapes.

## Dependencies & Risks

- **Oracle-surface review gate:** Touching `.github/workflows/ci.yml`, `scripts/ci-oracle-lane.sh`, and `scripts/ci-oracle-lane.test.sh` triggers `oracle-review-required`; PR merge requires an admin/maintainer author or SHA-bound `APPROVED` review.
- **Base-ref rollout lag (expected, fail-closed):** On this PR's own `pull_request` and `merge_group` runs, the base `main` still executes the pre-change `scripts/ci-oracle-lane.sh` (empty `docs_only`) and pre-change `scripts/ci-e2e-classify.sh` (`merge_group` → `true`). Both fail closed safely; the speedups activate automatically on the first docs-only PR/queue run after merge.
- **Status-A `test-affected-kb-consumers` residual:** Accepted per CTO ruling T2; backstopped by post-merge `push` full battery (`push-dedupe` Guard 3).
- **Concurrent PR `#13920` (observed OPEN as of 2026-12-11):** Disjoint line ranges in `scripts/test-all-affected.test.sh`; verify clean merge with `git merge-tree --write-tree origin/main HEAD` before shipping.

## References & Research

- Issues: `#13850` (parent), `#11556` (epic), `#10287` (companion `e2e` bug), `#12262` (`SOLEUR-DEBT` origin), `#12274` (`Fetch origin/main`), `#12156`, `#12393`, `#12418`, `#12717`, `#9729`, `#10416`, `#8450`.
- Measured CI runs: `48346297595` (PR #13834 `merge_group`, 33m 12s), `48318833902` / job `148355480456` (PR #13834 `pull_request` `e2e`, dubious ownership failure).
- Decision record: `knowledge-base/engineering/architecture/decisions/ADR-276-demand-first-hosted-runner-budget-merge-group-is-the-full-battery-authority.md`.
- CTO technical rulings: `knowledge-base/project/specs/feat-one-shot-13850-docs-only-merge-group-wallclock/decision-challenges.md`.
- Runbook: `knowledge-base/engineering/operations/runbooks/ci-oracle-lane.md`.

> **Lane note:** Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).

> **Sharp Edge Note:** A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Every required gate section (`## User-Brand Impact`, `## Observability`, `## Architecture Decision (ADR/C4)`, `## Guard Contract`, `## Scope Check`, `## Domain Review`) is populated above.
