---
title: "Tasks: ci: decompose required-check latency into DAG-position, queue-acquisition, and execution (#14041)"
date: 2026-12-17
branch: feat-one-shot-14041-decompose-check-latency
issue: 14041
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-17-ci-decompose-required-check-latency-plan.md
---

# Tasks — `#14041` Decompose Required-Check Latency

Derived from finalized, deepened plan: `knowledge-base/project/plans/2026-12-17-ci-decompose-required-check-latency-plan.md`.
CTO technical rulings: `knowledge-base/project/specs/feat-one-shot-14041-decompose-check-latency/decision-challenges.md`.

## Phase 1: TDD Core — Decomposition Script & Offline/Mock Test Suite

- [x] **1.1** Write `scripts/decompose-check-latency-14041.test.sh` FIRST (RED phase):
  - [x] **1.1.1** Include canonical `pass`/`fail`/`finish` self-test, direct-exit vacuity floor (for `scripts/guard-vacuity-floor.test.sh`), `tail -n 1 == 'finish || exit 1'`, byte-equal `assert_fixture_dir` from `plugins/soleur/test/test-helpers.sh` (called inside `cleanup()` and every write/delete helper; avoid `$(cd ... && pwd)`), and zero Test-6c bash-regex substrings anywhere in the file.
  - [x] **1.1.2** Implement Python fixture helpers (keeping runtime ~2–5s) covering unit scenarios `T1–T9`, `T12–T14` and integration scenarios `T10–T11` (all 6 Guard Contract mutation rows with reason-specific assertions, exact 29-column TSV golden values, `n >= 11` nearest-rank p90, sweep-line parallel-shard union + `exec`∩`queue` overlap, jitter clamping `-5..0` vs `< -5` exclusion, `run_attempt > 1` + carried-over exclusion + 100%-rerun exit 3, synthetic `details_url: null` & mixed real/synthetic buckets, ADR-057 zero-canary-ID/SHA/PR/runner/actor check on stdout+stderr, `bash -x` exit 78 with 0 traced commands before `[FATAL]`, `GITHUB_ACTIONS=true` live refusal exit 2 vs `--fixture` exit 0, raw concatenated `{...}\n{...}` multi-page JSON, strict `STUB-MISS` argv check, HTTP 403/429 attempt-1 abort, `DECOMP_RETRY_SLEEP=0`, `--save-fetch` round-trip, and `trap '' PIPE`).
- [x] **1.2** Implement `scripts/decompose-check-latency-14041.sh` (GREEN phase):
  - [x] **1.2.1** Prologue order: `set -uo pipefail`, unconditional `#7797` `case "$-" in *x*) ... exit 78 ;; esac`, then `export LC_ALL=C`; zero sourced files; byte-equal `assert_fixture_dir` validated on `$TMPDIR` and `$WORK` before arming `trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP` with `trap '' INT TERM HUP` + `assert_fixture_dir "$WORK"` inside `cleanup()`.
  - [x] **1.2.2** CLI parser (`--sample`, `--format markdown|tsv`, `--repo`, `--fixture <DIR>`, `--save-fetch <DIR>`, `--help`; env `DECOMP_SAMPLE`, `DECOMP_REQUIRED`, `DECOMP_BOUNDS`, `DECOMP_GH_TIMEOUT`, `DECOMP_RETRY_SLEEP`), `GITHUB_ACTIONS=true` live refusal (exit 2), live-only `gh` + portable `TIMEOUT_BIN` (`timeout` → `gtimeout`) `--foreground` verification, and single `gh_api_get` chokepoint (GET-only, atomic `tmp` + `mv`, consumer-free raw file spool on `workflows/ci.yml/runs?event=$ev&status=success&per_page=100`, `--paginate` on `/check-runs?per_page=100` and `/jobs?per_page=100&filter=latest`, attempt-1 HTTP 403/429 abort exit 3).
  - [x] **1.2.3** Single embedded Python 3 engine: ASCII-parity `required-checks.txt` + `decimal.Decimal` bounds parser (`UNBOUND` for missing bound row), `JSONDecoder.raw_decode()` multi-document JSON parser + `.id` dedup, anchored `details_url` + ASCII `head_sha` validation, `own_run.run_attempt > 1` check before `/jobs` fetch, 5-component telescoping formula (pre-clamp & post-clamp assertions), sweep-line interval union (`union_len(Q ∪ E) - union_len(E)`), `n_total` vs `n`-real tail cohort `T` (`latency_s >= p75`) with non-negative `sum_T(max(0, anchor_skew_s)) / D`, 50% majority-share attribution + upstream sub-tags, 29-column canonical TSV + Markdown rendering, 3-mode Unicode/Markdown/WFC sanitization, and ADR-057 aggregate-only output.
- [x] **1.3** Stage both new files (`git add -N scripts/decompose-check-latency-14041.sh scripts/decompose-check-latency-14041.test.sh`) and verify Phase 1 gates pass:
  - [x] **1.3.1** `bash scripts/decompose-check-latency-14041.test.sh`
  - [x] **1.3.2** `bash plugins/soleur/test/fixture-relative-assert.test.sh` and `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
  - [x] **1.3.3** `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
  - [x] **1.3.4** `bash .claude/hooks/grep-q-pipe-guard.test.sh` and `bash scripts/guard-vacuity-floor.test.sh`

## Phase 2: Repo Registration & Parity Gates

- [x] **2.1** Register `run_suite "scripts/decompose-check-latency-14041" bash scripts/decompose-check-latency-14041.test.sh` inside `if want_scripts; then ... fi` in `scripts/test-all.sh`, seated **just above** `scripts/lint-cve-safe-status-live` (registration-only edit per ADR-242 decision 20).
- [x] **2.2** Run `bash scripts/test-all.sh --print-selection --paths=scripts/required-checks.txt,scripts/required-check-wallclock-bounds.tsv`; if `scripts/decompose-check-latency-14041` is not selected, add `AFFECTED_SCRIPTS_DECOMPOSE_CHECK_LATENCY_14041_PATHS` to `scripts/lib/test-affected-paths.sh` (consumed by `scripts/test-all.sh:3433`).
- [x] **2.3** Add `scripts/decompose-check-latency-14041.sh` to `LINT_EXEMPT` in `plugins/soleur/test/ci-head-verdict.test.sh` with rationale comment.
- [x] **2.4** Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to update `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
- [x] **2.5** Verify all 10 affected parity gates + `test-all.sh --enumerate`:
  - [x] **2.5.1** `bash scripts/decompose-check-latency-14041.test.sh`
  - [x] **2.5.2** `bash scripts/lint-orphan-test-suites.sh` and `bash scripts/guard-vacuity-floor.test.sh`
  - [x] **2.5.3** `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - [x] **2.5.4** `bash plugins/soleur/test/ci-head-verdict.test.sh`
  - [x] **2.5.5** `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`
  - [x] **2.5.6** `bash plugins/soleur/test/fixture-relative-assert.test.sh` and `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
  - [x] **2.5.7** `bun test plugins/soleur/test/components.test.ts`
  - [x] **2.5.8** `bash scripts/test-all-affected.test.sh` and `bash scripts/test-all.sh --enumerate scripts | grep -F scripts/decompose-check-latency-14041`
  - [x] **2.5.9** Confirm zero diff on untouched weekly watch: `git diff --quiet origin/main...HEAD -- scripts/watch-wallclock-p90-11774.sh .github/workflows/wallclock-p90-watch.yml`
  - [x] **2.5.10** CI's required `test` check on the pushed head confirms full-shard green.

## Phase 3: Live 30-Run Measurement, Publication, Follow-Up Filing & Runbook Update

*(Pre-declared stop rule: any post-work review P0/P1 or math/redaction P2 on `scripts/decompose-check-latency-14041.sh` voids this record and requires re-running Phase 3 and updating both the committed audit and `#14041` comment before merge.)*

- [x] **3.1** Execute single live 30-run fetch from developer shell and render both formats from the same snapshot:
  - `( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch /var/tmp/decomp-fetch-14041 --format markdown > /var/tmp/decomp-14041.md )`
  - `bash scripts/decompose-check-latency-14041.sh --fixture /var/tmp/decomp-fetch-14041 --sample 30 --format tsv > /var/tmp/decomp-14041.tsv`
- [x] **3.2** Audit `/var/tmp/decomp-14041.md` and `/var/tmp/decomp-14041.tsv` for ADR-057 aggregate-only compliance (zero run IDs, SHAs, PR numbers, runner names, or actor logins) and remove `/var/tmp/decomp-fetch-14041`.
- [x] **3.3** Evaluate every breached or over-goal non-`test` check (plus any check breached on the `#12755` `2026-12-12` baseline) against workflow YAML, same-sample concurrency-free root checks (`oracle-review-required`, `cla-evidence`), and CTO Item 4's materiality (`>= 180s` from `tail_mean_{conc,dag,queue,exec}_s`) + ADR bar (`ADR-216`/`ADR-006`/`ADR-032`/`ADR-276`).
- [x] **3.4** Dedupe against open issues (`gh issue list --state open --search ...`) and file grouped `meta/machinery` follow-up issue(s) (`--milestone "Phase 4: Validate + Scale"`, verified labels) for qualifying fixes; record empirical irreducibility evidence for all non-qualifying breached/over-goal checks in the Disposition Table.
- [x] **3.5** Commit `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md`, update `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` with the `( set +x; ... )` invocation recipe + audit link, and post the synchronized aggregate report + follow-up links as a comment on `#14041` (never `#12755`).
- [x] **3.6** Run `bash scripts/markdown-lint.sh knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md knowledge-base/project/plans/2026-12-17-ci-decompose-required-check-latency-plan.md` and confirm exit `0`.
