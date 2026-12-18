---
title: "ci: decompose required-check latency into DAG-position, queue-acquisition, and execution before optimizing (epic #11556)"
type: feat
date: 2026-12-17
slug: ci-decompose-required-check-latency
branch: feat-one-shot-14041-decompose-check-latency
issue: 14041
closes: 14041
priority: p1-high
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# ci: decompose required-check latency into DAG-position, queue-acquisition, and execution before optimizing (epic #11556)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** 8 (Research Insights, Proposed Solution, Files to Edit/Create, Implementation Phases, Technical Considerations, Guard Contract, Acceptance Criteria, Test Scenarios)
**Research & review agents used:** `repo-research-analyst`, `learnings-researcher`, `soleur:engineering:cto` (Rule interface, 4 binding rulings), `spec-flow-analyzer`, `plan-review` (`code-simplicity-reviewer` + `architecture-strategist` + scoped advisor), `deepen-plan` (§4.45 verify-the-negative + `security-sentinel` + `performance-oracle` + `test-design-reviewer`), `plan-sharp-edges` (full 421-line verification pass)

### Key Improvements

1. **Corrected GitHub API budget, pagination stream decoding, and `components.test.ts` compliance:** Recalculated live 60-run API spend to ~962–1,050 GET calls (~5.5–10 min; 96–105% of CI `GITHUB_TOKEN`'s 1,000/hr quota), added `--save-fetch <DIR>` so Phase 3 fetches live once for both Markdown and TSV rendering, pinned `JSONDecoder.raw_decode()` multi-document stream parsing + `.id` deduplication for `gh api --paginate` output, and ensured `workflows/ci.yml/runs?per_page=100` spools raw to a file with zero inline `--jq`/pipe consumer so `components.test.ts` stays green without an exemption.
2. **Closed formula, clamping, sweep-line, synthetic, and re-run edge cases:** Fixed pre-clamp vs post-clamp telescoping assertions (`sum_clamped - clamp_delta_s == latency_s`), exact sweep-line union-identity set subtraction (`union_len(Q ∪ E) - union_len(E)` with inverted-interval discard), `anchor-skew` non-negative tail-share numerator (`sum_T(max(0, anchor_skew_s))`), `run_attempt > 1` check BEFORE fetching `/jobs`, separated `n_total = n + syn_n` latency stats from `n`-real tail cohort `T`, added `tail_mean_lat_s` + canonical TSV schema, and aligned `AC6` with `AC5` (breached or over-goal).
3. **Hardened bash security, signal handling, and repo-guard parity:** Enforced byte-equal `assert_fixture_dir` inside `cleanup()` and every write/delete helper (`fixture-relative-assert.test.sh` C5 + `fixture-dir-operand-assert.test.sh`), proper signal-preserving traps (`130`/`143`/`129`), `export LC_ALL=C` strictly after unconditional `#7797` xtrace exit-78 refusal, anchored `details_url` + ASCII `head_sha`/`--repo` validation, immediate HTTP 403/429 abort + `DECOMP_RETRY_SLEEP` test seam, and `git add -N` on both `.sh` and `.test.sh` before running all 10 repo parity gates.

### New Considerations Discovered

- `plugins/soleur/test/components.test.ts` `sufficientBound()` only recognizes `--paginate` or `-L/--limit >= 100` (not `per_page=100`); keeping `gh api` consumer-free (raw file spool) is the load-bearing mechanism.
- `plugins/soleur/test/fixture-dir-operand-assert.test.sh` and `scripts/guard-vacuity-floor.test.sh` auto-discover every tracked `*.sh` / `*.test.sh` and must be included in the Phase 2 verification battery.
- Phase 3 materiality triage must cross-check breached workflows' `runner_queue_s` against same-sample concurrency-free root checks (`oracle-review-required`, `cla-evidence`) so account-wide 60-job pool saturation is not misfiled as per-workflow issues.

## Overview

Tracker `#12755` shows multi-minute p90 latencies for required checks whose execution duration is seconds (for example, `sentry-destroy-required` at 2488s p90 latency vs 30s execution, and `dependency-review` at 972s vs 27s on the 2026-12-12 report). Because `scripts/watch-wallclock-p90-11774.sh` currently computes only `check.completed_at - ci_run.created_at` (total latency) and `check.completed_at - check.started_at` (execution duration), it cannot separate upstream DAG wait (`needs:` chains), workflow-run concurrency-group serialization, GitHub-hosted runner queue acquisition, anchor skew across workflows, and execution.

This plan delivers a standalone on-demand decomposition instrument (`scripts/decompose-check-latency-14041.sh` + offline/mock test suite `scripts/decompose-check-latency-14041.test.sh`), executes a fresh 30-run live sample across every required check in `scripts/required-checks.txt` (`pull_request` and `merge_group`), attributes every breached or over-goal non-`test` check deterministically, publishes the strictly aggregate-only report on `#14041` and in `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md`, and files concrete ADR-compliant `meta/machinery` follow-up issues (or records evidence of irreducibility) to gate epic `#11556`'s optimization prioritization.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — not touched by this plan)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified live:** `#14041` (`OPEN`), `#11556` (`OPEN`, epic), `#12755` (`OPEN`, standing tracker; `2026-12-12T02:25:20Z` body matches the table in `#14041` verbatim — e.g., `sentry-destroy-required` PR p90=2488s / p90 dur=30s, `rundevoo-destroy-required` 2528s / 27s, `vendor-pin-required` 2485s / 23s, `tenant-integration-required` 2285s / 23s, `quality-guards` 1503s / 610s, `dependency-review` 972s / 27s).
- **Cited files & workflow facts verified:** `scripts/watch-wallclock-p90-11774.sh` exists and computes `latency_s = check.completed_at - ci_run.created_at` and `duration_s = check.completed_at - check.started_at`. `.github/workflows/apply-sentry-infra.yml` carries `needs: [detect-changes, plan_pr]` on `sentry-destroy-required` and workflow-level `concurrency: group: terraform-apply-sentry-infra-${{ github.ref }}, cancel-in-progress: false`. `.github/workflows/apply-rundevoo-infra.yml` carries the identical workflow-level `concurrency:` + `needs: [detect-changes, plan_pr]` shape. By contrast, `tenant-integration.yml` and `vendor-pin-verify.yml` place `concurrency:` at **job level** on the heavy job only, keeping `detect-changes` and the `*-required` aggregator outside the mutex.
- **Runner-pool premise sharpened:** Per `knowledge-base/project/brainstorms/2026-09-21-ci-runner-concurrency-brainstorm.md` and `ADR-276`, all runners are GitHub-hosted (`ubuntu-24.04` / `ubuntu-latest`) under the GitHub Team **60-concurrent-job** org ceiling (0 self-hosted runners). Live 3-run empirical probe on `2026-12-17` proved that GitHub-hosted runner-slot queueing (`job.started_at - job.created_at`), workflow-run concurrency/dispatch wait (`first_job.created_at - own_run.created_at`), AND upstream runner-queue amplification inside `detect-changes -> *-required` chains are all live multi-minute contributors — confirming that decomposing all five components (plus an upstream-DAG queue-vs-exec sub-split) is essential before optimizing.
- **ADR corpus check:**
  - `ADR-006` (R2 Terraform backend `use_lockfile = false`): Actions `concurrency:` is the sole writer-serializer for Terraform applies on `main`.
  - `ADR-216` (Addendum 2026-09-24, `#5585 R3`): Explicitly **rejected** flipping `cancel-in-progress: false` to `true` on required-aggregator workflows because mid-flight cancel produces `cancelled` on the aggregator and reddens head SHA; cross-SHA supersession is handled by `cancel-superseded-pr-runs.yml`. Also requires `--label meta/machinery` and deduplicated, root-mechanism-grouped follow-up filing.
  - `ADR-031` / `ADR-032` / `ADR-139`: Paired-edit contract for required checks; no job-level `if:`/`needs:` drop without fail-closed guards; umbrella aggregate invariants.
  - `ADR-057`: Public-repo aggregate-only guardrail (zero PR numbers, run IDs, commit SHAs, runner names, or actor logins in public reports/comments).
  - `ADR-276` (Decision 7): On-demand measurement authority (`scripts/ci-demand-census.sh`) refuses `GITHUB_ACTIONS=true` to protect the 1,000 req/hr shared `GITHUB_TOKEN` budget; `merge_group` remains full-battery authority.
- **Collision pre-check:** `collision-precheck.sh 14041` returned only PR `#14316` (this branch's draft PR) plus unrelated `test-all.sh` PIDs in another worktree (`feat-one-shot-14225-structural-residual-platform-seams`).

### Mechanism Minimality Gate (Phase 0.6b)

- **Property List:**
  1. **(P1)** Measure every required check in `scripts/required-checks.txt` across both `pull_request` and `merge_group` over a fresh 30-run green `ci.yml` sample and telescope `latency_s = check.completed_at - ci_run.created_at` with zero unexplained residual into `anchor_skew_s`, `concurrency_wait_s`, `dag_position_s` (further split via interval-union sweep-line into `dag_upstream_queue_s`, `dag_upstream_exec_s`, `dag_upstream_gap_s`), `runner_queue_s`, and `execution_s`.
  2. **(P2)** Attribute every breached or over-goal non-`test` required check deterministically into `#14041`'s taxonomy (`DAG-position` [with upstream-queue/exec/mixed sub-tag] / `concurrency-serialization` / `runner-queue` / `execution` / `mixed` / `synthetic` / `anchor-skew`) using additive latency-weighted tail-cohort shares (`latency_s >= p75`) without breaking the Friday `wallclock-p90-watch.yml` ratchet, its `GITHUB_TOKEN` rate budget, `#12755`, or `mq-lever-e-verdict-12269.sh`.
  3. **(P3)** Publish the strictly aggregate-only (ADR-057) 30-run decomposition report on `#14041` and in `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md`.
  4. **(P4)** File deduplicated, ADR-compliant (`meta/machinery`) follow-up issues grouped by shared structural fix for every actionable breached or over-goal non-`test` check above the materiality floor (`>= 180s` reducible tail wait), and document evidence of irreducibility for all remaining breached checks.
- **Cut List:**
  1. *Modifying `scripts/watch-wallclock-p90-11774.sh` or `.github/workflows/wallclock-p90-watch.yml` to run job-level decomposition weekly* → buys recurring decomposition on `#12755`, cut because it burns ~962–1,050/1,000 hourly `GITHUB_TOKEN` requests, risks breaking `mq-lever-e-verdict-12269.sh` positional column parsing and `watch-wallclock-p90-11774.test.sh` invariants, and P1–P4 are fully bought by a dedicated on-demand sibling script (`scripts/decompose-check-latency-14041.sh`, CTO Item 1 ruling).
  2. *Adding a new scheduled GitHub Actions workflow* → buys automated re-runs, cut because `#14041` is an on-demand diagnostic gating epic `#11556` prioritization and `wallclock-p90-watch.yml` already tracks weekly wall-clock p90 (`ci-demand-census.sh` precedent).
  3. *Querying `GET /repos/{r}/actions/runs?head_sha={sha}` for workflow-run lookup* → buys run timestamp discovery, cut because `check_run.details_url` already carries `/actions/runs/{run_id}/job/{job_id}` directly, avoiding `/actions/runs?head_sha=` search-index lag (learning `2026-09-21-gh-actions-runs-event-schedule-filter-returns-stale-window.md`).

### Value-Proposition Measurement (Phase 0.6c)

- **Claimed value:** Prevents wasting epic `#11556` Lever A/B engineering effort optimizing 20–30s job execution times when 90%+ of p90 latency is upstream wait, concurrency serialization, or hosted-runner queue acquisition.
- **Measured baseline (3-run empirical probe on `2026-12-17`, `pull_request` `ci.yml`, aggregate patterns observed across 3 green PR runs):**
  - Sample A: `dependency-review` (`lat=839s`) = `conc=699s + queue=174s + exec=5s + skew=-39s` (`dag=0s`); `oracle-review-required` (`lat=815s`) = `conc=34s + queue=760s + exec=21s` (`dag=0s`); `sentry-destroy-required` (`lat=854s`) = `conc=142s + dag=725s [detect-changes queued 696s, ran 29s; plan_pr skipped] + queue=4s + exec=22s + skew=-39s`.
  - Sample C: `tenant-integration-required` (`lat=972s`) = `dag=907s [heavy tenant-integration ran] + queue=37s + exec=27s + conc=1s`.
  - This confirms four distinct wait mechanisms coexist across breached checks and cannot be separated from `#12755`'s `(p90, p90 dur)` columns alone.

### Key Repo & Institutional Learning Citations

- **Existing instruments & tests:** `scripts/watch-wallclock-p90-11774.sh`, `scripts/watch-wallclock-p90-11774.test.sh`, `scripts/required-checks.txt`, `scripts/required-check-wallclock-bounds.tsv`, `scripts/ci-demand-census.sh`, `scripts/ci-demand-census.test.sh`, `scripts/followthroughs/mq-lever-e-verdict-12269.sh`, `plugins/soleur/skills/operator-digest/SKILL.md` §6.
- **Paired registration surfaces:** `scripts/test-all.sh` (inside `if want_scripts`, seated **just above** `scripts/lint-cve-safe-status-live` because the G2-anchor grammar requires the `python3 -I` `-live` row last; `scripts/test-all.sh:2965` G3 registration-only rule), `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_DECOMPOSE_CHECK_LATENCY_14041_PATHS`, consumed by declared rung 3 `AFFECTED_<LABEL>_PATHS` at `scripts/test-all.sh:3433`, verified via `bash scripts/test-all.sh --print-selection --paths=scripts/required-checks.txt,scripts/required-check-wallclock-bounds.tsv` — add only if auto-derivation misses `required-checks.txt` or `required-check-wallclock-bounds.tsv`), `scripts/suite-durations.tsv` + `scripts/suite-shard-legs.tsv` (`python3 scripts/regenerate-shard-manifest.py --incremental --write`), `plugins/soleur/test/ci-head-verdict.test.sh` (`LINT_EXEMPT`).
- **Guards satisfied cleanly by design:**
  - `plugins/soleur/test/required-checks-canonical-parity.test.sh` Test 6c: parse `scripts/required-checks.txt` in Python (not bash `[[ ... =~ ^[[:space:]]*# ]]`); never write that bash regex anywhere in `.sh` or `.test.sh` (not even in comments, since Test 6c scans raw tracked files).
  - `plugins/soleur/test/components.test.ts` `findUnboundedEnumerations`: `sufficientBound()` only recognizes `--paginate` or `-L/--limit >= 100` (NOT `per_page=100`). Spool `gh api "repos/$REPO/actions/workflows/ci.yml/runs?event=$ev&status=success&per_page=100" > "$out"` cleanly inside `gh_api_get` with NO inline `--jq`, pipe, or `for` consumer (so `ENUMERATION_CONSUMER` stays false and no exemption is needed; NEVER pass `--paginate` on `workflows/ci.yml/runs`), and pass `--paginate` on `commits/{sha}/check-runs?per_page=100` and `actions/runs/{id}/jobs?per_page=100&filter=latest`.
  - `plugins/soleur/test/fixture-relative-assert.test.sh` & `plugins/soleur/test/fixture-dir-operand-assert.test.sh`: copy `assert_fixture_dir` **byte-for-byte** from `plugins/soleur/test/test-helpers.sh`, call it **inside** `cleanup()` and every helper that writes/deletes paths (C5 enclosing-function scoping), and avoid `$(cd ... && pwd)` so relative-operand count = `0` (zero baseline edits).
  - `scripts/lint-shell-trace-credential-refusal.py`: place unconditional `#7797` `case "$-" in *x*)` exit-78 refusal directly after `set -uo pipefail` and **before** `export LC_ALL=C` (Rule A `PROLOGUE_ALLOWED` excludes `export`); document copyable live invocations using `( set +x; ... )` per `knowledge-base/project/learnings/security-issues/parent-shell-xtrace-token-assignment-20261201.md`.
  - `scripts/guard-vacuity-floor.test.sh`: ensure `scripts/decompose-check-latency-14041.test.sh`'s assertion floor exits directly (`printf ... >&2; exit 2`, never via `fail()`).
- **Critical learnings folded in:**
  - `2026-11-02-a-standing-tracker-sinks-below-the-issue-list-window-and-three-green-gap-classes.md`: dead-surface `unsampled`, zero-row payload as failed fetch, `n >= 11` for nearest-rank p90 tests.
  - `2026-11-19-a-p90-breach-is-three-hypotheses-and-duration-p90-picks-one.md`: bimodal fast/slow paths, `timeout` wrapper around `gh`.
  - `2026-09-22-actions-queue-under-assignment-metrics-and-monitor.md`: `run_started_at` is vacuous for runner queue; true queue wait is `job.started_at - job.created_at`; never `--paginate --jq` for aggregations.
  - `2026-09-27-a-carried-over-job-is-relabelled-and-an-undocumented-lock-rule-is-settled-by-a-probe.md`: `run_attempt > 1` relabels carried-over jobs with old timestamps; exclude `run_attempt > 1` or `job.started_at < own_run.run_started_at - 5` and count in `EXCLUDED_RERUN`.
  - `2026-09-29-gh-api-field-flags-force-post-and-fixture-writes-leak-into-committed-artifacts.md`: GET-only query params in URL string (never `-f`/`-F`/`-X`).
  - `2026-03-28-gh-api-paginate-argument-list-too-long.md`: spool paginated JSON to files under `$WORK` (never pass large JSON via `--argjson` argv > 128 KB).
  - `2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`: drain stdin in mock stubs and test under `trap '' PIPE`.
  - `2026-12-15-subprocessors-parity-guard-and-shard-registration.md`: `git add -N` BOTH `.sh` and `.test.sh` before running `scripts/lint-orphan-test-suites.sh`, use edge-selected `AFFECTED_*_PATHS`, never `ALWAYS_ON_SUITES`.
- **Community overlap (Phase 1.5b):** Queried `api.claude-plugins.dev` (0 results) and `claudepluginhub.com` (1 unverified Tier-3 listing `jog`, unrelated to Soleur's `required-checks.txt` + ADR-057 contract). No community artifact adopted.
- **External research decision (Phase 1.6):** Skipped — strong local context, live GitHub REST API verified empirically on 3 runs, and all repo conventions/ADRs directly inspected.
- **CTO Technical Rulings (2026-12-17):** All 4 technical forks ruled by `soleur:engineering:cto` and recorded in `knowledge-base/project/specs/feat-one-shot-14041-decompose-check-latency/decision-challenges.md`.

## Problem Statement / Motivation

On the `2026-12-12T02:25:20Z` weekly `#12755` report, 20 of 28 `(required_check, surface)` pairs breached their wall-clock p90 bounds — including every non-`test` check on `pull_request` (`sentry-destroy-required` 2488s vs 30s exec; `rundevoo-destroy-required` 2528s vs 27s exec; `vendor-pin-required` 2485s vs 23s exec; `tenant-integration-required` 2285s vs 23s exec; `quality-guards` 1503s vs 610s exec; `dependency-review` 972s vs 27s exec; `oracle-review-required` 706s vs 29s exec; `cla-check` 762s vs 9s exec).

Epic `#11556`'s 20-minute PR / 15-minute merge-queue goals are measured on this exact wall-clock latency (`check.completed_at - ci_run.created_at`). Without decomposing the wait between `ci_run.created_at` and `check.started_at`, Lever A/B optimization risks spending engineering cycles shaving seconds off 30s jobs when the true bottleneck is workflow-level `concurrency:` serialization, 2-hop `detect-changes -> *-required` queue amplification, heavy upstream execution, or account-wide GitHub-hosted runner-pool saturation.

## Proposed Solution

### 1. Dedicated On-Demand Decomposition Script (`scripts/decompose-check-latency-14041.sh`)

Following CTO Ruling Item 1 and the `scripts/ci-demand-census.sh` precedent:

- **CLI interface:**

  ```text
  scripts/decompose-check-latency-14041.sh [--sample N] [--format markdown|tsv] [--repo OWNER/REPO] [--save-fetch <DIR>]
  scripts/decompose-check-latency-14041.sh --fixture <DIR> [--sample N] [--format markdown|tsv]
  scripts/decompose-check-latency-14041.sh --help
  ```

  - `--sample N` (default `30`; strict regex `^[0-9]+$`, `10#` normalized, range `1..100`; env override `DECOMP_SAMPLE`).
  - `--repo OWNER/REPO` (default `jikig-ai/soleur`; validated `^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$` rejecting `.` and `..` segments).
  - `--format markdown|tsv` (default `markdown`; any other value exits `2`).
  - `--save-fetch <DIR>` (optional in live mode; validated with `assert_fixture_dir`, copies the spooled `$WORK/fetch` directory layout so a single live fetch can render both `--format markdown` and `--format tsv` via `--fixture <DIR>` with zero additional API spend and zero window drift).
  - `--fixture <DIR>` runs the **exact same single embedded Python engine** offline against a readable directory (`runs_pull_request.json`, `runs_merge_group.json`, `checks_<sha>.json`, `run_<run_id>.json`, `jobs_<run_id>.json`) with zero network calls and zero `gh` / `jq` dependency; runs safely inside CI (`GITHUB_ACTIONS=true` allowed in `--fixture` and `--help` modes).
  - Live mode **refuses `GITHUB_ACTIONS=true`** (exit `2` with diagnostic message before any `gh` call) to protect the repo's 1,000 req/hr shared `GITHUB_TOKEN` budget (~962–1,050 API calls per 60-run sample).
  - Env seams: `DECOMP_REQUIRED` (default `scripts/required-checks.txt`), `DECOMP_BOUNDS` (default `scripts/required-check-wallclock-bounds.tsv`), `DECOMP_GH_TIMEOUT` (default `30`; validated `^[1-9][0-9]{0,4}$`), `DECOMP_RETRY_SLEEP` (default `2`; validated `^[0-9]{1,3}$`, set `0` in offline/mock tests).
  - **Exit codes:** `0` success (or zero listed runs on both surfaces with explicit no-data report), `2` usage / argument validation / `GITHUB_ACTIONS=true` live refusal, `3` cannot-establish (API / rate-limit / timeout / missing-fixture / schema / empty-population / dead-surface / 100%-rerun-or-failed-fetch / malformed-bounds error), `78` xtrace refusal (`#7797`), `129`/`130`/`143` signals (`HUP`/`INT`/`TERM`).
- **Prologue, trap, and safety invariants (single ~150-line bash wrapper + single embedded Python 3 engine):**
  - Exact prologue order (`lint-shell-trace-credential-refusal.py` Rule A): `set -uo pipefail`, then unconditional `case "$-" in *x*) printf '[FATAL] ...\n' >&2; exit 78 ;; esac`, then `export LC_ALL=C`.
  - Byte-for-byte copy of `assert_fixture_dir` from `plugins/soleur/test/test-helpers.sh` (`fixture-dir-operand-assert.test.sh`).
  - Validate `TMPDIR` (absolute, no whitespace/cntrl, `assert_fixture_dir "$TMPDIR"`), create `WORK="$(mktemp -d "${TMPDIR%/}/decompose-check-latency.XXXXXXXX")"`, validate `assert_fixture_dir "$WORK"`, then arm `trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP`, with `trap '' INT TERM HUP` and `assert_fixture_dir "$WORK"` **inside** `cleanup()` and inside `gh_api_get()` / `--save-fetch` writer (`fixture-relative-assert.test.sh` C5).
  - External binary dependencies (explicit, non-GNU portable): `python3` in both modes; `gh` and `TIMEOUT_BIN` (resolved via `timeout` → `gtimeout` for macOS Homebrew `coreutils`, verified with `"$TIMEOUT_BIN" --foreground 1 "${BASH:-bash}" -c :`; exit `2` if neither supports `--foreground`) gated on **live mode only** (never break `--fixture` mode on minimal hosts; zero `jq` dependency).
  - `gh_api_get` is the sole `gh` chokepoint: GET-only (never `-f`/`-F`/`-X`), raw stdout spooled to `"$out.tmp"` then atomically `mv "$out.tmp" "$out"` (zero inline `--jq`/pipe consumer so `components.test.ts` stays clean), wrapped in `"$TIMEOUT_BIN" --foreground "$DECOMP_GH_TIMEOUT"`, checks stderr on **attempt 1** for HTTP `403`/`429` or `rate limit` and aborts immediately with exit `3` (no wasted retry sleep), retries up to 2 times (`$DECOMP_RETRY_SLEEP`s) on transient errors, and aborts fail-closed exit `3` if retries exhaust.
  - All parsing (`required-checks.txt`, `required-check-wallclock-bounds.tsv` via `decimal.Decimal`, concatenated multi-page JSON via `json.JSONDecoder().raw_decode()` + `.id` dedup), telescoping math, sweep-line interval union, Unicode/Markdown/WFC 3-mode sanitization (mirroring `watch-wallclock-p90-11774.sh` `sanitize.py`, passing the entire rendered report through `stream` mode), and Markdown/TSV rendering run inside **one embedded Python block** (zero `jq` dependency).
  - Python `required-checks.txt` and bounds parser enforces `LC_ALL=C` parity: NUL/UTF-8/`endswith(b"\n")` byte checks, `\n`-only splitting (`text[:-1].split("\n")`), explicit ASCII whitespace trimming (`" \t\r\n\v\f"`), leading-`#`, surrounding-quote, duplicate, tab, and exact 4-column positive-int + `margin < 2` validation. Checks absent from `bounds.tsv` emit `bound=—` and `status=UNBOUND`.
  - **Strict ADR-057 aggregate-only output:** emit ONLY sanitized check names from `scripts/required-checks.txt` (never raw `check_run.name`, `job.name`, `workflow.name`, `head_sha`, `run_id`, PR numbers, `runner_name`, or `actor` logins in stdout reports or stderr fetch diagnostics).

### 2. Exact 5-Component Telescoping Formula & Upstream-DAG Sweep-Line (CTO Ruling Item 2)

For each surface (`pull_request`, `merge_group`):

1. Spool `GET repos/$REPO/actions/workflows/ci.yml/runs?event=$ev&status=success&per_page=100` (NO `--paginate`) to `runs_$ev.json`; parse and slice the newest `$SAMPLE` runs (retaining `id`, `check_suite_id`, `head_sha`, `created_at`, `run_started_at`, `run_attempt`). Validate each `head_sha` against ASCII `^[0-9a-f]{40}$` (else exit `3`). Track `SURF_RUNS[ev]`.
2. If `ci_run.run_attempt > 1`: exclude the entire run and increment `EXCLUDED_RERUN_RUNS` (preventing attempt-1 `created_at` from fabricating multi-hour wait on re-runs).
3. Fetch paginated `GET repos/$REPO/commits/$sha/check-runs?per_page=100` (`--paginate`, cached globally by `$sha` with atomic `tmp` + `mv`) to `checks_$sha.json`, decoded via `raw_decode()` + `.id` deduplication. Log periodic stderr progress (`[progress] pull_request 10/30...`, zero SHAs/IDs).
4. Match each required name from `scripts/required-checks.txt` using `watch-wallclock-p90-11774.sh`'s exact selector: `conclusion == "success"`, non-null `started_at` and `completed_at`, `completed_at > ci_run.created_at`; prefer latest `completed_at` within own `check_suite_id`, else nearest `abs(started_at - ci_run.created_at)`. A non-excluded listed run producing zero qualifying samples increments `FETCH_FAIL`.
5. Inspect `details_url = check_run.get("details_url") or ""`:
   - Match anchored full URL (`re.ASCII`): live mode `^https://github\.com/<escaped_repo>/actions/runs/([0-9]{1,15})/job/([0-9]{1,15})(?:[?#].*)?$`; `--fixture` mode `^https://[^/\s]+/[^/\s]+/[^/\s]+/actions/runs/([0-9]{1,15})/job/([0-9]{1,15})(?:[?#].*)?$`.
   - If non-matching (e.g., `merge_group` `cla-check`/`cla-evidence` synthetic check runs): classify as **`is_synthetic=1`** (`syn_n`), compute `latency_s = t_je - t_ci` and `execution_s = t_je - t_js` (clamp `-5 <= exec < 0` to `0`, exclude if `< -5`), component fields `NA`, zero job fetches.
   - If matching: extract validated numeric `(own_run_id, job_id)`.
   - Fetch/cache `GET repos/$REPO/actions/runs/$own_run_id` once per unique `own_run_id` (skip when `own_run_id == ci_run.id`, reusing `runs_$ev.json`'s `created_at`/`run_started_at`/`run_attempt`).
   - **Check `own_run.run_attempt > 1` BEFORE fetching `/jobs`:** if `own_run.run_attempt > 1`, exclude immediately (`EXCLUDED_RERUN += 1`, `excl_n += 1`) — skipping `/jobs` saves API calls and avoids false missing-job lookup against `filter=latest`.
   - Otherwise fetch/cache `GET repos/$REPO/actions/runs/$own_run_id/jobs?per_page=100&filter=latest` (`--paginate`) once per unique `own_run_id`, decoded via `raw_decode()` + `.id` dedup.
6. Look up `job_id` in `jobs_$own_run_id.json` (if missing, or `own_run.created_at` / `job.created_at` / `job.started_at` / `job.completed_at` is null, or `jobs` has no valid `created_at`: exclude with `EXCLUDED_UNTIMED += 1`, `excl_n += 1`). If `job.run_attempt > 1` or (`own_run.run_started_at` is present and `t_js < t_own_run_started - 5`): exclude with `EXCLUDED_RERUN += 1`, `excl_n += 1`.
7. Parse all ISO-8601 timestamps to integer seconds via `int(datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp())` (truncating fractional seconds cleanly). Compute:
   - `t_ci = ci_run.created_at`, `t_own = own_run.created_at`, `t_first_job = min(ts(j.created_at) for j in own_run.jobs if j.created_at)`, `t_jc = job.created_at`, `t_js = job.started_at`, `t_je = job.completed_at`, `latency_s = t_je - t_ci`.
   - Raw deltas: `anchor_skew_s = t_own - t_ci` (**signed, unclamped**), `raw_conc = t_first_job - t_own`, `raw_dag = t_jc - t_first_job`, `raw_queue = t_js - t_jc`, `raw_exec = t_je - t_js`.
   - Assert exact pre-clamp identity: `anchor_skew_s + raw_conc + raw_dag + raw_queue + raw_exec == latency_s`.
   - **Bounded jitter clamp on the 4 causal components:** if any raw causal delta `< -5`, exclude sample (`EXCLUDED_UNTIMED += 1`, `excl_n += 1`). For each `-5 <= delta < 0`, clamp to `0`, add `-delta` to `clamp_delta_s`, and increment `CLOCK_SKEW_CLAMPED += 1` (at most 1 per clamped component). Assert post-clamp identity: `anchor_skew_s + concurrency_wait_s + dag_position_s + runner_queue_s + execution_s - clamp_delta_s == latency_s` (`0 <= clamp_delta_s <= 20`).
8. **Upstream-DAG interval-union sweep-line (when `dag_position_s > 0`):** over `[t_first_job, t_jc]`, collect `U` = jobs in `own_run` with `j.id != job.id`, `j.conclusion != "skipped"`, numeric `j.runner_id > 0`, non-null valid `created_at`/`started_at`/`completed_at` (with `<= 5s` jitter inversions clamped so `c <= s <= e`, skipping any upstream job with `< -5s` inversion) and `e <= t_jc + 5`:
   - Build clipped `E` = `[(max(t_first_job, s), min(t_jc, e))]` discarding any interval with `lo >= hi`;
   - Build clipped `Q` = `[(max(t_first_job, c), min(t_jc, s))]` discarding any interval with `lo >= hi`;
   - Compute exact union lengths: `dag_upstream_exec_s = union_len(E)`, `dag_upstream_queue_s = union_len(Q + E) - dag_upstream_exec_s`, `dag_upstream_gap_s = dag_position_s - dag_upstream_exec_s - dag_upstream_queue_s` (guarantees `0 <= exec + queue <= dag_position_s` and `dag_upstream_gap_s >= 0` unconditionally).
9. **Dead-surface & missing-data fail-closed rules:**
   - If `SURF_RUNS[pull_request] == 0 && SURF_RUNS[merge_group] == 0` → emit explicit no-data report and exit `0`.
   - If EITHER surface has `SURF_RUNS[ev] > 0 && SURF_TOTAL[ev] == 0` (including when 100% of listed runs are `run_attempt > 1` or failed check-runs resolution) → emit `::error::` naming the dead surface and exit `3` (never silent green).

### 3. Tail-Cohort Aggregation, Canonical Output Schema & Deterministic Attribution Rule (CTO Ruling Item 3)

Per `(check, surface)`:

- **All-valid latency metrics (`n_total = n + syn_n`):** nearest-rank (`v[max(0, math.ceil(q * len(v)) - 1)]`) `p50_lat_s`, `p90_lat_s`, `p90_exec_s`, plus bound evaluation (`BREACH` iff `p90_lat_s > bound * (1 + margin)` via exact `decimal.Decimal`, `OK` if in-bound, `UNBOUND` if no row in `bounds.tsv`, `UNMEASURED` if `n_total == 0`) and goal flag `goal_status` (`OVER_GOAL` iff `p90_lat_s > 1200` on `pull_request` or `> 900` on `merge_group`, else `OK` or `UNMEASURED`).
- **Real-sample decomposition & tail cohort (`n` real decomposed samples only):**
  - If `n == 0` or `syn_n / n_total >= 0.50`: component columns emit `NA`.
  - Otherwise compute marginal `p90_anchor_s` (signed), `p90_conc_s`, `p90_dag_s`, `p90_queue_s`, `p90_exec_s`, and `p75_lat_s` over the `n` real samples.
  - **Tail cohort `T`:** `{ s in real_samples : s.latency_s >= p75_lat_s }` (guaranteed non-empty whenever `n > 0`). Compute `tail_mean_lat_s = round(sum_T(latency_s) / len(T))` and signed `tail_mean_anchor_s = round(sum_T(anchor_skew_s) / len(T))`.
  - **Additive latency-weighted tail shares:**
    `D = sum_{s in T} (max(0, s.anchor_skew_s) + s.concurrency_wait_s + s.dag_position_s + s.runner_queue_s + s.execution_s)`.
    - `tail_anchor_% = sum_T(max(0, s.anchor_skew_s)) / D` (non-negative!)
    - `tail_conc_% = sum_T(s.concurrency_wait_s) / D`
    - `tail_dag_% = sum_T(s.dag_position_s) / D`
    - `tail_queue_% = sum_T(s.runner_queue_s) / D`
    - `tail_exec_% = sum_T(s.execution_s) / D`
    (Exact float shares sum to `1.0`; displayed 1-decimal percentages may differ by `±0.2%` from rounding; if `D == 0`, set `tail_exec_% = 100.0%` and others `0.0%`.)
  - **Tail mean component seconds (for deterministic `>= 180s` materiality gating):** `tail_mean_conc_s`, `tail_mean_dag_s`, `tail_mean_queue_s`, `tail_mean_exec_s` (each `round(sum_T(comp) / len(T))`).
  - **Indicative upstream-DAG shares inside `T`:** if `sum_T(dag_position_s) > 0`, `dag_up_q_% = sum_T(dag_upstream_queue_s) / sum_T(dag_position_s)` and `dag_up_exec_% = sum_T(dag_upstream_exec_s) / sum_T(dag_position_s)`; else `NA`.
- **Deterministic attribution rule:**
  1. `n_total == 0` → `unmeasured`
  2. `syn_n / n_total >= 0.50` → `synthetic`
  3. Sort the 5 components by descending exact tail share (tie-break precedence: `DAG-position`, `concurrency-serialization`, `runner-queue`, `execution`, `anchor-skew`).
  4. If top share `s1 >= 0.50`: if `DAG-position`, sub-tag `DAG-position (upstream-queue)` (`dag_up_q_% >= 50%`), `DAG-position (upstream-exec)` (`dag_up_exec_% >= 50%`), else `DAG-position (upstream-mixed)`; otherwise emit `c1`.
  5. If `s1 < 0.50` → `mixed (<c1>+<c2>)`.
- **Canonical output schema:**
  - **Summary header lines (TSV comments `# KEY=value` / Markdown metadata block):** `SAMPLE_REQUESTED`, `UTC_SPAN_PR`, `UTC_SPAN_MG`, `RUNS_SAMPLED_PR`, `RUNS_SAMPLED_MG`, `EXCLUDED_RERUN_RUNS`, `EXCLUDED_RERUN`, `EXCLUDED_UNTIMED`, `CLOCK_SKEW_CLAMPED`, `FETCH_FAIL` (zero run IDs, SHAs, PR numbers, or actors).
  - **Canonical TSV columns (29 columns, tab-separated):**
    `check`, `surface`, `n`, `syn_n`, `excl_n`, `p50_lat_s`, `p90_lat_s`, `bound_s`, `status`, `goal_status`, `p90_anchor_s`, `p90_conc_s`, `p90_dag_s`, `p90_queue_s`, `p90_exec_s`, `tail_mean_lat_s`, `tail_mean_anchor_s`, `tail_mean_conc_s`, `tail_mean_dag_s`, `tail_mean_queue_s`, `tail_mean_exec_s`, `tail_anchor_pct`, `tail_conc_pct`, `tail_dag_pct`, `tail_queue_pct`, `tail_exec_pct`, `dag_up_q_pct`, `dag_up_exec_pct`, `attribution`.
  - **Markdown table:** concise human-readable projection of the same columns + caveat note explaining sweep-line parallel-branch upper bound and job-level `concurrency:` folding into `dag_upstream_queue_s`.

### 4. Publication & Follow-Up Issue Filing (CTO Ruling Item 4)

During `soleur:work`:

1. Execute ONE live 30-run fetch saving fixtures to scratch, then render both formats offline from the identical snapshot (halving API spend and eliminating window drift):

   ```bash
   ( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch /var/tmp/decomp-fetch-14041 --format markdown > /var/tmp/decomp-14041.md )
   bash scripts/decompose-check-latency-14041.sh --fixture /var/tmp/decomp-fetch-14041 --sample 30 --format tsv > /var/tmp/decomp-14041.tsv
   ```

2. Audit `/var/tmp/decomp-14041.md` and `/var/tmp/decomp-14041.tsv` against ADR-057 (confirm zero run IDs, commit SHAs, PR numbers, runner names, or actor logins) and delete `/var/tmp/decomp-fetch-14041` when done (never commit raw fetch JSON).
3. Evaluate every breached or over-goal (`>1200s` PR / `>900s` MQ) non-`test` check (plus any check breached on the `#12755` `2026-12-12` baseline even if green in the fresh 30-run window) against:
   - Workflow YAML (`apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, `vendor-pin-verify.yml`, `tenant-integration.yml`, `pr-quality-guards.yml`, `secret-scan.yml`, `ci.yml`, `cla.yml`, `cla-evidence.yml`);
   - **Same-sample concurrency-free root-check baseline** (`oracle-review-required`, `cla-evidence`, `cla-check`): distinguish account-wide 60-job hosted-runner pool saturation (irreducible by per-workflow changes) from workflow-specific queue/concurrency waits;
   - **CTO Item 4 filing bar:** File a **grouped** follow-up issue (one issue per shared structural fix, deduped via `gh issue list --state open --search`, `--label meta/machinery,domain/engineering,type/chore,priority/p2-medium` [or `priority/p1-high` if `> 1200s` reducible tail wait], `--milestone "Phase 4: Validate + Scale"`, `Ref #11556`, `Ref #14041`) ONLY when: (a) attributed reducible tail latency `>= 180s`, AND (b) the proposed fix is repo-controlled and respects `ADR-216` (no `cancel-in-progress: true` flip on required-aggregator workflows; job-level scoping of `concurrency:` to `apply` is eligible only while `main` apply serialization under `ADR-006` stays intact), `ADR-032` (paired edits, no generic `skipped` pass), and `ADR-276`.
   - Record all remaining breached/over-goal checks as **irreducible wait** with empirical evidence in the Disposition Table (do NOT file per-check exhaust issues).
4. Commit the strictly aggregate-only audit report to `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md` (with UTC sampling span, exclusion/clamp counts, full table, workflow concurrency/DAG notes, Disposition Table, and filed follow-up links), update `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, and post the synchronized aggregate report + follow-up links as a comment on `#14041` (never `#12755`).

## Files to Create

- `scripts/decompose-check-latency-14041.sh` — Standalone on-demand latency decomposition script (~150-line bash wrapper + single embedded Python 3 engine, `--fixture` + `--save-fetch` + live modes, `#7797` xtrace exit 78, `GITHUB_ACTIONS=true` live refusal exit 2, ADR-057 aggregate-only).
- `scripts/decompose-check-latency-14041.test.sh` — Comprehensive offline fixture + mock-`gh` unit/integration test suite (byte-equal `assert_fixture_dir`, `pass`/`fail`/`finish` self-test, direct-exit vacuity floor, `finish || exit 1` tail, `trap '' PIPE` tests, `n >= 11` p90 tests, Guard Contract mutation rows, strict `STUB-MISS` argv oracle).
- `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md` — Committed aggregate-only 30-run decomposition report, per-breached-check attribution & Disposition Table, and filed follow-up issue links (generated during `soleur:work` from the live 30-run run).

## Files to Edit

- `scripts/test-all.sh` — Register `run_suite "scripts/decompose-check-latency-14041" bash scripts/decompose-check-latency-14041.test.sh` inside `if want_scripts; then ... fi`, seated **just above** `scripts/lint-cve-safe-status-live` (preserving the G2-anchor grammar rule that the `python3 -I` `-live` row stays last; registration-only edit per ADR-242 decision 20).
- `scripts/lib/test-affected-paths.sh` — *(Conditional on `bash scripts/test-all.sh --print-selection --paths=scripts/required-checks.txt,scripts/required-check-wallclock-bounds.tsv` check; consumed by declared rung 3 `AFFECTED_<LABEL>_PATHS` at `scripts/test-all.sh:3433`)* Add `AFFECTED_SCRIPTS_DECOMPOSE_CHECK_LATENCY_14041_PATHS` (`scripts/decompose-check-latency-14041.sh`, `scripts/decompose-check-latency-14041.test.sh`, `scripts/required-checks.txt`, `scripts/required-check-wallclock-bounds.tsv`, `scripts/lib/test-affected-paths.sh`) only if auto-derivation misses `scripts/required-checks.txt` or `scripts/required-check-wallclock-bounds.tsv`.
- `scripts/suite-durations.tsv` — Updated via `python3 scripts/regenerate-shard-manifest.py --incremental --write` to add `scripts/decompose-check-latency-14041` floor row.
- `scripts/suite-shard-legs.tsv` — Updated via `python3 scripts/regenerate-shard-manifest.py --incremental --write` to assign `scripts/decompose-check-latency-14041` to a light shard leg.
- `plugins/soleur/test/ci-head-verdict.test.sh` — Add `scripts/decompose-check-latency-14041.sh` to `LINT_EXEMPT` with rationale comment (reads check-run timestamps for aggregate latency decomposition; grades no PR's `test` verdict).
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — Add a concise subsection under `## The wall-clock ratchet (wallclock-p90-watch, #11774)` documenting how to run `scripts/decompose-check-latency-14041.sh` on demand (using `( set +x; ... )` safe invocation form) and linking the `2026-12-17` audit report.

## Implementation Phases

### Phase 1: TDD Core — Decomposition Script & Offline/Mock Test Suite

1. Author `scripts/decompose-check-latency-14041.test.sh` FIRST (RED phase) using Python fixture builders (target suite runtime ~2–5s) covering all Guard Contract mutations and Test Scenarios `T1–T14`.
2. Implement `scripts/decompose-check-latency-14041.sh` (GREEN phase) until every assertion in `scripts/decompose-check-latency-14041.test.sh` passes with 0 failures.
3. Stage both files with intent-to-add (`git add -N scripts/decompose-check-latency-14041.sh scripts/decompose-check-latency-14041.test.sh`) and verify zero guard regressions:
   - `bash scripts/decompose-check-latency-14041.test.sh`
   - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
   - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
   - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
   - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
   - `bash scripts/guard-vacuity-floor.test.sh`

### Phase 2: Repo Registration & Parity Gates

1. Register `scripts/decompose-check-latency-14041` in `scripts/test-all.sh` (just above `scripts/lint-cve-safe-status-live`).
2. Verify affected-path selection via `bash scripts/test-all.sh --print-selection --paths=scripts/required-checks.txt,scripts/required-check-wallclock-bounds.tsv` (consumer: `scripts/test-all.sh:3433` declared rung 3 `AFFECTED_<LABEL>_PATHS`); add `AFFECTED_SCRIPTS_DECOMPOSE_CHECK_LATENCY_14041_PATHS` to `scripts/lib/test-affected-paths.sh` if auto-derivation does not cover `scripts/required-checks.txt` and `scripts/required-check-wallclock-bounds.tsv`.
3. Add `scripts/decompose-check-latency-14041.sh` to `LINT_EXEMPT` in `plugins/soleur/test/ci-head-verdict.test.sh`.
4. Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to update `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
5. Ensure both new files are tracked in index (`git add -N scripts/decompose-check-latency-14041.sh scripts/decompose-check-latency-14041.test.sh`) and run all affected parity gates:
   - `bash scripts/decompose-check-latency-14041.test.sh`
   - `bash scripts/lint-orphan-test-suites.sh`
   - `bash scripts/guard-vacuity-floor.test.sh`
   - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
   - `bash plugins/soleur/test/ci-head-verdict.test.sh`
   - `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`
   - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
   - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
   - `bun test plugins/soleur/test/components.test.ts`
   - `bash scripts/test-all-affected.test.sh`
   - `bash scripts/test-all.sh --enumerate scripts | grep -F scripts/decompose-check-latency-14041`

### Phase 3: Live 30-Run Measurement, Publication, Follow-Up Filing & Runbook Update

**Pre-declared re-open / re-run stop rule (runs LAST, after Phase 1–2 gates are green):** If post-implementation code review or QA surfaces any P0/P1 finding — or any P2 finding affecting sampling, telescoping math, sweep-line interval union, clamping, re-run/untimed exclusion, attribution, or ADR-057 redaction — in `scripts/decompose-check-latency-14041.sh`, that code fix voids the Phase 3 measurement record: re-run Phase 3 (or re-render from a preserved `--save-fetch` snapshot if only aggregation/rendering changed) and update both the committed audit report and the `#14041` comment before merge.

1. Execute ONE live 30-run fetch saving raw JSON to scratch, then render both formats offline from that identical snapshot:

   ```bash
   ( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch /var/tmp/decomp-fetch-14041 --format markdown > /var/tmp/decomp-14041.md )
   bash scripts/decompose-check-latency-14041.sh --fixture /var/tmp/decomp-fetch-14041 --sample 30 --format tsv > /var/tmp/decomp-14041.tsv
   ```

2. Audit `/var/tmp/decomp-14041.md` and `/var/tmp/decomp-14041.tsv` against ADR-057 (confirm zero run IDs, commit SHAs, PR numbers, runner names, or actor logins) and remove `/var/tmp/decomp-fetch-14041` once verified.
3. Evaluate every breached or over-goal non-`test` check (plus any check breached on the `#12755` `2026-12-12` baseline) against workflow YAML, same-sample concurrency-free root checks (`oracle-review-required`, `cla-evidence`), and the CTO Item 4 materiality (`>= 180s` read from `tail_mean_{conc,dag,queue,exec}_s` in `/var/tmp/decomp-14041.tsv`) + ADR bar (`ADR-216`/`ADR-006`/`ADR-032`/`ADR-276`).
4. Dedupe against open issues (`gh issue list --state open --search ...`) and file grouped `meta/machinery` follow-up issue(s) (`--milestone "Phase 4: Validate + Scale"`, verified labels `meta/machinery,domain/engineering,type/chore,priority/p2-medium` or `priority/p1-high`) for every qualifying structural fix, AND document empirical evidence of irreducibility for each non-qualifying breached check.
5. Write `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md` (strictly aggregate-only, zero probe run IDs), update `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, and post the synchronized aggregate report + follow-up links as a comment on `#14041` (never `#12755`).
6. Run the repo's pinned markdown linter over every added/edited markdown file:

   ```bash
   bash scripts/markdown-lint.sh \
     knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md \
     knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md \
     knowledge-base/project/plans/2026-12-17-ci-decompose-required-check-latency-plan.md
   ```

## Open Code-Review Overlap

1 open scope-out touches a file in `## Files to Edit`:

- `#7942: Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate` (mentions `scripts/test-all.sh`) — **Acknowledge:** unrelated concern (naming/registration of two pre-existing mutation batteries under `plugins/soleur/test/`); `#14041` only appends one `run_suite` line for `scripts/decompose-check-latency-14041`.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Extend `scripts/watch-wallclock-p90-11774.sh` with `--decompose` flag | Mixes a ~962–1,050-call developer-shell diagnostic (which must refuse `GITHUB_ACTIONS=true`) into a 62-call CI-scheduled ratchet, bloats a 35.5s monolithic suite with `14`/`96` grandfathered `fixture-relative-assert` rows and strict `T8d`/`T12`/`P1`/Test-6c pins (CTO Ruling Item 1). |
| Run job-level decomposition weekly in `.github/workflows/wallclock-p90-watch.yml` and rewrite `#12755` | Consumes ~96–105% of the repo-wide 1,000 req/hr `GITHUB_TOKEN` quota in one cron burst, risks breaking `mq-lever-e-verdict-12269.sh`'s positional `$5`/`$6` table parser and `operator-digest` §6 (CTO Ruling Item 1). |
| Sum upstream job `queue` and `exec` durations instead of sweep-line interval union | Overcounts parallel matrix shards (up to 12x on `test-scripts`) and breaks additivity with `dag_position_s` (CTO Ruling Item 2). |
| Attribute from marginal `p90(component) / p90(latency)` ratios or `>= p50` cohort | Marginal p90s are non-additive (can sum to ~200%); `>= p50` dilutes bimodal checks like `tenant-integration-required` with fast-path runs (CTO Ruling Item 3). |
| Post report on standing tracker `#12755` or file one issue per breached check row | Pollutes bot-owned `#12755` sentinel stream and creates ADR-216 audit exhaust for irreducible GitHub-hosted runner-pool saturation (CTO Ruling Item 4). |

*(No items deferred to a later phase — zero deferral tracking issues needed.)*

## Technical Considerations

- **Architecture & merge-push impacts:** Additive developer-shell diagnostic tool under `scripts/` mirroring `scripts/ci-demand-census.sh` (ADR-276 Decision 7). Zero changes to production app serving, Terraform/infra apply, docs site deploy (`deploy-docs.yml`), `web-platform-release.yml` (excludes `!plugins/soleur/test/**`), rulesets, or `wallclock-p90-watch.yml`. **Push-triggered workflows that WILL fire on merge:** editing `plugins/soleur/test/ci-head-verdict.test.sh` matches `plugins/soleur/**` in `.github/workflows/version-bump-and-release.yml` (plugin patch release; PR carries `semver:patch` per constitution) and `.github/workflows/codex-marketplace.yml`. Editing `scripts/test-all.sh` (and conditionally `scripts/lib/test-affected-paths.sh`) touches `scripts/ci-oracle-surface.txt`, so the PR requires an admin/maintainer author or bound APPROVED review for `oracle-review-required`.
- **Performance / API budget:**
  - Verified per-surface cost across all 14 checks: `pull_request` = `1 + 30 × (1 check-runs + 1 ci/jobs + 16 sibling run+jobs)` = **~541 calls** (up to ~571 with 2-page check-runs); `merge_group` = `1 + 30 × (1 check-runs + 1 ci/jobs + 12 sibling run+jobs; CLA synthetic = 0)` = **~421 calls**.
  - **Combined: ~962–1,050 GET calls** (~19–21% of a developer PAT's 5,000 req/hr quota; **96–105%** of CI `GITHUB_TOKEN`'s 1,000 req/hr quota), completing in **~5.5–10 minutes** sequentially. Single-fetch `--save-fetch <DIR>` avoids doubling this to ~2,000 calls for dual Markdown/TSV output.
  - Test suite runtime target: ~2–5s (well under `CORPUS_SUITE_CAP_MS = 600000` and sibling `ci-demand-census` 17.2s) using Python fixture helpers and `DECOMP_RETRY_SLEEP=0`.
- **Security considerations:**
  - Unconditional `#7797` xtrace exit-78 refusal placed directly after `set -uo pipefail` and **before** `export LC_ALL=C`.
  - Copyable live invocations documented in `( set +x; ... )` subshell form.
  - Strictly GET-only `gh api` calls (never `-f`/`-F`/`-X`); ASCII regex validation of `--repo`, `head_sha`, `details_url` (full-URL anchored), numeric IDs, and timeout/retry knobs before URL/path interpolation; byte-equal `assert_fixture_dir` inside `cleanup()` and all write/delete helpers; signal-preserving traps (`129`/`130`/`143`).
  - All committer-controlled check names sanitized via 3-mode `sanitize` (`stream`, `wfc`, `md-inline`); full rendered report passed through `stream` sanitization.
  - ADR-057 aggregate-only output enforced by design (only `required-checks.txt` names emitted; zero run IDs, SHAs, PR numbers, runner names, or actor logins in stdout or stderr).
- **NFR impacts (`knowledge-base/engineering/architecture/nfr-register.md`):**
  - `NFR-011` (Automated Functional Testability): Full offline `--fixture` + mock-`gh` suite registered in `scripts/test-all.sh`.
  - `NFR-012` (Automated Performance Testability): Provides the canonical latency decomposition instrument for epic `#11556`'s CI performance targets.
  - `NFR-046` (Automated Failure Injection Testing): Suite explicitly injects rate-limit 403/429, malformed JSON/TSV, clock skew (`-3s` vs `-30s`), carried-over re-run timestamps, dead-surface zero-sample runs, missing `job_id`/`run_started_at`, and `SIGPIPE=SIG_IGN`.

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user impact — `scripts/decompose-check-latency-14041.sh` is an internal engineering diagnostic script run from a developer shell (refusing `GITHUB_ACTIONS=true`); a defect could misattribute internal CI wait time on `#14041` and misprioritize epic `#11556` follow-ups, but cannot break production serving, user workflows, or weekly CI ratchets.
- **If this leaks, the user's data / workflow / money is exposed via:** None — the script reads only public repository GitHub Actions run/job/check-run timestamps on `jikig-ai/soleur` and emits strictly aggregate-only tables (ADR-057: zero PR numbers, run IDs, SHAs, runner names, or actor logins); xtrace refusal (exit 78) protects the caller's local `gh` token from terminal trace leakage.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Pure internal CI measurement script and engineering audit report touching zero production web-platform serving, auth, billing, credential-storage, infra-apply, or customer-data surfaces (`SENSITIVE_PATH_RE` has zero matches; `web-platform-release.yml` excludes `!plugins/soleur/test/**`; only `version-bump-and-release.yml` and `codex-marketplace.yml` fire on merge via the `ci-head-verdict.test.sh` `LINT_EXEMPT` line).

## Observability

```yaml
liveness_signal:
  what: "On-demand CLI self-health & exit-code contract (exit 0 ok, exit 2 usage/CI-refusal, exit 3 cannot-establish API/schema failure, exit 78 xtrace refusal); CI test liveness via registered suite scripts/decompose-check-latency-14041 in scripts/test-all.sh"
  cadence: "Per-invocation (developer shell) and per-PR/merge_group via test-scripts shard in .github/workflows/ci.yml"
  alert_target: "Invoking engineer stderr/stdout (exit 3 on probe failure) and PR/merge_group required check `test` on suite regression"
  configured_in: "scripts/decompose-check-latency-14041.sh; scripts/test-all.sh"

error_reporting:
  destination: "CLI stderr diagnostics with explicit exit codes (2/3/78); CI suite failures surfaced in GitHub Actions `test-scripts` job logs"
  fail_loud: "Prints `::error::` / `[FATAL]` to stderr and exits 3 immediately on HTTP 403/429 rate-limit, exhausted retries, malformed required-checks/bounds/JSON input, missing fixture file, empty population, or any dead/100%-excluded surface; exits 2 when invoked live under GITHUB_ACTIONS=true; exits 78 under bash -x"

failure_modes:
  - mode: "GitHub API rate limit (HTTP 403/429) or transient timeout during ~962-1050-call live fetch"
    detection: "gh_api_get checks stderr on attempt 1 for HTTP 403/429 or rate-limit text (aborting immediately with exit 3) and enforces DECOMP_GH_TIMEOUT (30s) with 2 retries (DECOMP_RETRY_SLEEP), failing closed with exit 3 rather than emitting a partial green table"
    alert_route: "Invoking engineer terminal stderr + non-zero exit 3"
  - mode: "Accidental invocation of live mode inside GitHub Actions (exhausting shared 1,000 req/hr GITHUB_TOKEN quota)"
    detection: "Live-mode guard checks GITHUB_ACTIONS=true before any gh call and aborts with exit 2"
    alert_route: "GitHub Actions step failure (exit 2) if ever wired into a workflow without --fixture"
  - mode: "Carried-over re-run timestamps or clock skew corrupting decomposition sums"
    detection: "Aggregator checks run_attempt > 1 before fetching /jobs and excludes started_at < run_started_at - 5 (EXCLUDED_RERUN_RUNS / EXCLUDED_RERUN), clamps -5..0s jitter (CLOCK_SKEW_CLAMPED), excludes delta < -5s (EXCLUDED_UNTIMED), and asserts pre-clamp raw sum == latency_s and post-clamp sum - clamp_delta_s == latency_s"
    alert_route: "Explicit summary header counters in stdout report + automated unit tests in scripts/decompose-check-latency-14041.test.sh"
  - mode: "ADR-057 leakage of run IDs, commit SHAs, PR numbers, runner names, or actor logins into published report"
    detection: "Automated unit test T9 in scripts/decompose-check-latency-14041.test.sh asserts zero canary run IDs, SHAs, PR numbers, runner names, or actor logins in both markdown/tsv stdout and stderr"
    alert_route: "CI required check `test` fails on regression"

logs:
  where: "Stdout (aggregate decomposition report) and stderr (diagnostics/progress counters) of developer shell invocation; scratch fetch JSON under $TMPDIR/decompose-check-latency.XXXXXXXX deleted on EXIT trap"
  retention: "Ephemeral scratch deleted on exit; committed aggregate audit report retained permanently in git at knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md"

discoverability_test:
  command: "bash scripts/decompose-check-latency-14041.sh --help"
  expected_output: "--fixture"
```

## Guard Contract

### Guard 1 — Live-Mode CI Quota & Xtrace Self-Refusal

**Property.** `scripts/decompose-check-latency-14041.sh` NEVER executes any `gh` API call when invoked under `bash -x` (exit 78, with zero commands traced before `[FATAL]`) or in live mode when `GITHUB_ACTIONS=true` (exit 2), while allowing offline `--fixture` and `--help` under `GITHUB_ACTIONS=true`.

**Assembly.** `scripts/decompose-check-latency-14041.sh` sources zero external shell files (`source`/`.` count == 0), declares `gh_api_get` exactly once (`^gh_api_get\(\)` count == 1), places `case "$-" in *x*)` immediately after `set -uo pipefail` and before `export LC_ALL=C`, enforces `GITHUB_ACTIONS=true` refusal in the CLI entrypoint before `fetch_live_data`, and routes every non-comment `gh` invocation (checked across bare `gh`, `command gh`, `env ... gh`, and quoted spellings) through `gh_api_get`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove or move the `case "$-" in *x*)` xtrace refusal below `export LC_ALL=C` or any other command, or change exit code from 78 (reason-specific check: asserts `rc == 78` AND zero traced lines before `[FATAL]`) | RED |
| 2 | Bypass the `GITHUB_ACTIONS=true` live-mode guard so live mode proceeds to call `gh api` (reason-specific check: asserts `rc == 2`, `GITHUB_ACTIONS` refusal stderr, and 0 recorded `gh` calls) | RED |
| 3 | Add a second `gh` invocation (bare `gh`, `command gh`, or `env gh`) outside `gh_api_get` before the `GITHUB_ACTIONS=true` check while keeping the first site compliant (reason-specific check: asserts single `gh_api_get` chokepoint and 0 unguarded `gh` calls) | RED |

### Guard 2 — ADR-057 Aggregate-Only Output & Telescoping Accounting Integrity

**Property.** Every emitted report (`--format markdown` and `--format tsv`) and stderr trace contains zero per-run identifiers (run IDs, commit SHAs, PR numbers, runner names, actor logins), every included real sample satisfies `sum(raw_5) == latency_s` pre-clamp and `sum(clamped_5) - clamp_delta_s == latency_s` (`0 <= clamp_delta_s <= 20`) post-clamp, and every tail-cohort share vector sums to `1.0` (`100.0%`).

**Assembly.** The single embedded Python aggregation and rendering chokepoint inside `scripts/decompose-check-latency-14041.sh` (`compute_sample_components` → `aggregate_rows` → `render_markdown` / `render_tsv` → `sanitize_stream`, zero external sourced files), verified by `scripts/decompose-check-latency-14041.test.sh` over synthetic fixtures carrying planted canary run IDs, commit SHAs, PR numbers, runner names, and actor logins.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Emit a canary `head_sha`, `run_id`, PR number, `runner_name`, or `actor` string anywhere in `--format markdown`, `--format tsv`, or stderr (reason-specific check: asserts zero matches for each named canary token) | RED |
| 2 | Break the aggregator dispatch so a fixture or live surface with listed runs resolving zero surviving samples (or 100% re-runs) exits 0 with silent all-clear instead of fail-closed exit 3 (reason-specific check: asserts `rc == 3` AND dead-surface `::error::` naming the surface) | RED |
| 3 | Add a second required check whose `dag_position_s` has parallel upstream shards that get naively summed (double-counted) after a first compliant root check (reason-specific check: asserts `dag_upstream_exec_s == 300`, `dag_upstream_exec_s + dag_upstream_queue_s + dag_upstream_gap_s == dag_position_s`, never `1200`) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "1. Extend the wallclock machinery (`scripts/watch-wallclock-p90-11774.sh`) or a one-off analysis to decompose per-check latency using the jobs API: `job.started_at − run.created_at` (queue + DAG-position) vs `job.completed_at − job.started_at` (execution), plus runner-assignment timestamps where available for true queue-acquisition." | Phase 1 / `scripts/decompose-check-latency-14041.sh` + `scripts/decompose-check-latency-14041.test.sh` (sibling on-demand script per CTO Ruling Item 1; 5-component telescoping + sweep-line upstream-DAG sub-split per CTO Ruling Item 2) | mapped |
| 2 | "2. Produce a per-required-check decomposition table on a fresh 30-run sample." | Phase 3.1 / `scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch ...` + `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md` | mapped |
| 3 | "3. For each check whose wait is dominated by DAG-position, file or propose the specific re-sequencing fix (e.g., destroy jobs need only their own plan, not the world)." | Phase 3.3–3.4 / Disposition Table + grouped `meta/machinery` follow-up issue filing for DAG-dominated checks passing materiality & ADR gates | mapped |
| 4 | "4. For any check dominated by concurrency-group serialization, evaluate `cancel-in-progress` or group-key changes against their correctness contracts." | Phase 3.3–3.4 / Disposition Table + ADR-216/ADR-006 evaluation (workflow-level vs job-level `concurrency:` scoping without violating `#5585 R3` or R2 apply serialization) + follow-up issue if qualifying | mapped |
| 5 | "Decomposition table published (as a comment here or in tracker #12755)" | Phase 3.5 / Comment on `#14041` + synchronized `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md` (CTO Ruling Item 4) | mapped |
| 6 | "Each breached non-`test` check attributed: DAG-position / concurrency-serialization / runner-queue / execution" | Phase 1 & Phase 3.2 / Deterministic 50% tail-cohort attribution rule (`DAG-position (upstream-queue\|upstream-exec\|upstream-mixed)` / `concurrency-serialization` / `runner-queue` / `execution` / `mixed` / `synthetic` / `anchor-skew`, CTO Ruling Item 3) | mapped |
| 7 | "Concrete follow-up issues filed for the top attribution fixes, or evidence that the wait is irreducible" | Phase 3.4–3.5 / Grouped `meta/machinery` follow-up issue filing under CTO Item 4 materiality + ADR bar, plus explicit Irreducible-Wait Disposition Table | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/decompose-check-latency-14041.sh` | asks 1, 2, 6 ("Extend the wallclock machinery (`scripts/watch-wallclock-p90-11774.sh`) or a one-off analysis to decompose per-check latency using the jobs API...") | asked |
| `scripts/decompose-check-latency-14041.test.sh` | — | inferred — justification: repo TDD hard rule (`cq-write-failing-tests-before`) and offline verification of the telescoping/sweep-line/attribution/ADR-057 invariants without hitting live GitHub API in CI |
| `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh` (conditional), `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | — | inferred — justification: mandatory CI gate registration required by `scripts/lint-orphan-test-suites.sh`, `plugins/soleur/test/scripts-shard-manifest.test.sh`, and `scripts/test-all-affected.test.sh` whenever a `scripts/*.test.sh` file is added |
| `plugins/soleur/test/ci-head-verdict.test.sh` (`LINT_EXEMPT`) | — | inferred — justification: `row_L1` fails CI on any `scripts/*.sh` calling `check-runs?` unless it invokes `ci-head-verdict` or is explicitly listed in `LINT_EXEMPT` |
| `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md` | asks 2, 5, 6, 7 ("Produce a per-required-check decomposition table on a fresh 30-run sample", "Decomposition table published...") | asked |
| `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` | — | inferred — justification: records the safe `( set +x; ... )` invocation recipe and audit link alongside the existing `wallclock-p90-watch` runbook section so future `#11556` sessions can reproduce the measurement |
| Comment on `#14041` + grouped `meta/machinery` follow-up issue(s) | asks 3, 4, 5, 7 ("Decomposition table published (as a comment here or in tracker #12755)", "Concrete follow-up issues filed for the top attribution fixes, or evidence that the wait is irreducible") | asked |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 9 (3 created, 5–6 edited) | Estimated changed lines: ~720
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (Telescoping decomposition script — deterministic):** `scripts/decompose-check-latency-14041.sh` exists, passes `bash scripts/decompose-check-latency-14041.sh --help` (prints `--fixture`, exit 0), refuses `bash -x` with exit `78` and zero commands traced before `[FATAL]`, refuses live mode when `GITHUB_ACTIONS=true` with exit `2` while running `--fixture <DIR>` offline under `GITHUB_ACTIONS=true` with exit `0`, supports `--save-fetch <DIR>`, asserts pre-clamp `sum(raw_5) == latency_s` and post-clamp `sum(clamped_5) - clamp_delta_s == latency_s` (`0 <= clamp_delta_s <= 20`), and computes exact interval-union `dag_upstream_queue_s + dag_upstream_exec_s + dag_upstream_gap_s == dag_position_s`.
- [ ] **AC2 (Edge-case & attribution correctness — deterministic):** `scripts/decompose-check-latency-14041.sh` handles synthetic check-runs (`syn_n`, `synthetic` at `>= 50%`, `n_total = n + syn_n` latency stats separated from `n`-real tail cohort `T`), excludes `run_attempt > 1` (checking `own_run.run_attempt > 1` before `/jobs` fetch) and carried-over jobs (`job.started_at < own_run.run_started_at - 5`, reported via `EXCLUDED_RERUN_RUNS` / `EXCLUDED_RERUN`), clamps `-5 <= delta < 0` jitter (`CLOCK_SKEW_CLAMPED`) and excludes `delta < -5` (`EXCLUDED_UNTIMED`), computes non-negative additive latency-weighted `latency_s >= p75` tail-cohort shares summing to `1.0` (`100.0%`) with `tail_mean_lat_s`, and applies the CTO Item 3 50% majority-share attribution rule (`DAG-position (upstream-queue|upstream-exec|upstream-mixed)` / `concurrency-serialization` / `runner-queue` / `execution` / `mixed (<c1>+<c2>)` / `synthetic` / `anchor-skew` / `unmeasured`).
- [ ] **AC3 (ADR-057 & repo guard compliance — deterministic):** `git diff --quiet origin/main...HEAD -- scripts/watch-wallclock-p90-11774.sh .github/workflows/wallclock-p90-watch.yml` exits `0`; `scripts/decompose-check-latency-14041.test.sh` passes 100% including ADR-057 zero-ID/SHA/PR/runner/actor checks and `SIGPIPE=SIG_IGN` checks; and all 10 repo gates pass (`scripts/lint-orphan-test-suites.sh`, `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/scripts-shard-manifest.test.sh`, `plugins/soleur/test/ci-head-verdict.test.sh`, `plugins/soleur/test/required-checks-canonical-parity.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `bun test plugins/soleur/test/components.test.ts`).
- [ ] **AC4 (Fresh 30-run decomposition table published — live point-in-time deliverable):** Live 30-run measurement executed once via `--sample 30 --save-fetch <scratch>`, verified ADR-057 aggregate-only (zero run IDs, SHAs, PR numbers, runner names, or actor logins), committed at `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md` (with UTC sampling span, exclusion/clamp counts, and full `(check, surface)` table covering all 14 required checks), AND posted as a comment on `#14041` (not `#12755`).
- [ ] **AC5 (Attribution of every breached/over-goal non-`test` check — live point-in-time deliverable):** Every breached (per `scripts/required-check-wallclock-bounds.tsv`) or over-goal (`> 1200s` PR / `> 900s` MQ) non-`test` check in the 30-run table — plus any check breached on the `#12755` `2026-12-12` baseline — carries an explicit attribution, same-sample root-check saturation comparison, and workflow-YAML concurrency/DAG evaluation in the Disposition Table.
- [ ] **AC6 (Follow-up issues or irreducibility evidence — live point-in-time deliverable):** Concrete grouped `meta/machinery` follow-up issue(s) (deduped against open issues, `--milestone "Phase 4: Validate + Scale"`, verified labels, respecting `ADR-216`/`ADR-006`/`ADR-032`/`ADR-276`) are filed for every breached or over-goal non-`test` check with `>= 180s` reducible tail wait, AND every remaining breached/over-goal check carries explicit empirical evidence of irreducibility in the Disposition Table (cross-linked in both the `#14041` comment and `knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md`).
- [ ] **AC7 (Runbook updated & lint clean — deterministic):** `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` documents the safe `( set +x; ... )` on-demand invocation and links the audit report; markdownlint passes on all added/edited markdown files.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** `soleur:engineering:cto` ruled on all four architectural/methodological forks on `2026-12-17` (recorded in `knowledge-base/project/specs/feat-one-shot-14041-decompose-check-latency/decision-challenges.md`): (1) isolated sibling on-demand script refusing `GITHUB_ACTIONS=true` to protect the 1,000 req/hr `GITHUB_TOKEN` budget and zero-risk preserve `wallclock-p90-watch.yml`, `#12755`, and `mq-lever-e-verdict-12269.sh`; (2) exact 5-component integer-second telescoping formula with sweep-line upstream-DAG interval union, bounded `<= 5s` jitter clamp, `synthetic` classification, and `run_attempt > 1` / carried-over exclusion; (3) marginal p90s + additive latency-weighted `>= p75` tail-cohort shares with strict 50% majority-share attribution; (4) dual aggregate-only publication on `#14041` + `knowledge-base/engineering/audits/` and ADR-216-compliant materiality-gated (`>= 180s`) grouped `meta/machinery` follow-up filing. Remaining non-engineering domains (marketing, operations, product, legal, sales, finance, support): none relevant — purely internal CI measurement machinery with zero user-facing UI, billing, vendor, or regulated-data surface.

## Test Scenarios

All scenarios live in `scripts/decompose-check-latency-14041.test.sh` (pyramid layer: `unit` for `--fixture` aggregator/formula/attribution tests, `integration` for mock-`gh` live-pipeline round-trips and CLI/signal/refusal gates):

- **[unit] T1 (Exact telescoping identity & fractional-second ISO-8601):** Given a `--fixture` run with fractional-second timestamps (`.456Z`), a root job (`dag=0`), a 2-hop job (`detect-changes` → `sentry-destroy-required`), and negative `anchor_skew_s`, when running `--fixture <DIR> --format tsv`, then every clean sample satisfies `sum(raw_5) == latency_s`, all 29 TSV columns (including `goal_status` and `tail_mean_{conc,dag,queue,exec}_s`) match golden values, and tail shares sum to `100.0%`.
- **[unit] T2 (Sweep-line parallel-shard non-double-counting & `exec`∩`queue` overlap — Guard 2 M3):** Given a `--fixture` workflow run with a first compliant root check (`dag=0`) AND a second check (`test`) preceded by 4 parallel upstream shards overlapping over `[08:01, 08:06]` plus a staggered overlap (`job A` exec `[10,50]`, `job B` queue `[20,40]`), when decomposed, then `dag_upstream_exec_s + dag_upstream_queue_s + dag_upstream_gap_s == dag_position_s` (union length = 300s, never 4 × 300s = 1200s; `queue` counts only seconds outside `exec` union).
- **[unit] T3 (Upstream-queue vs upstream-exec sub-tagging):** Given two breached DAG-dominated checks — one where `detect-changes` queued 400s and ran 20s while `plan_pr` skipped (`dag_up_q_% >= 50%`), and one where `tenant-integration` queued 20s and ran 600s (`dag_up_exec_% >= 50%`) — when aggregated, then the first attributes as `DAG-position (upstream-queue)` and the second as `DAG-position (upstream-exec)`.
- **[unit] T4 (Clock-skew jitter clamp vs corrupt exclusion):** Given one sample with `completed_at = started_at - 3s` (within `-5..0`) and one sample with `started_at = created_at - 30s` (`< -5`), when aggregated, then the first clamps `execution_s=0` (`clamp_delta_s=3`, `sum_clamped - 3 == latency_s`, `CLOCK_SKEW_CLAMPED=1`) without crashing, and the second is excluded with `EXCLUDED_UNTIMED=1` and `excl_n=1`.
- **[unit] T5 (Re-run & carried-over job exclusion + 100%-rerun fail-closed):** Given (a) a `ci_run` with `run_attempt=2` (`EXCLUDED_RERUN_RUNS=1`), (b) a sibling `own_run` with `run_attempt=2` (`EXCLUDED_RERUN+=1`, `excl_n+=1`, verifying `/jobs` is never fetched for it), (c) a carried-over job whose `started_at < own_run.run_started_at - 5` (`EXCLUDED_RERUN+=1`, `excl_n+=1`), and (d) a fixture where 100% of listed `ci_run`s have `run_attempt=2`, then (a–c) exclude all three accurately and (d) exits `3` fail-closed.
- **[unit] T6 (Synthetic check-run handling & `details_url: null`):** Given `merge_group` `cla-check` with `details_url: null` and `cla-evidence` with `details_url: "https://github.com/jikig-ai/soleur/runs/154207196622"` (no `/actions/runs/{id}/job/{id}`), when aggregated, then both record `syn_n >= 1`, `attribution = synthetic`, valid `p50_lat_s`/`p90_lat_s`, `NA` component columns, and zero `gh api` job fetches.
- **[unit] T7 (Nearest-rank p90 on `n >= 11` & bimodal `>= p75` tail cohort):** Given 12 samples for `tenant-integration-required` (10 fast at 30s runner-queue + 2 slow at 900s upstream-exec), when aggregated, then `p90_lat_s` selects the 11th sorted value (`ceil(0.9*12)-1 = 10`, distinct from max), `T = {s : lat >= p75}` weights slow seconds so `attribution = DAG-position (upstream-exec)`, `tail_mean_lat_s` matches exact tail mean, and tail shares sum to `100.0%`.
- **[unit] T8 (Attribution 50% threshold, `mixed`, tie-breaking, and `unmeasured`):** Given rows with (a) 50.0% single-cause share, (b) 40% `runner-queue` + 35% `concurrency-serialization` + 25% `execution`, (c) exact 50/50 tie between `DAG-position` and `runner-queue`, and (d) 0 samples, when aggregated, then outputs are respectively (a) single cause, (b) `mixed (runner-queue+concurrency-serialization)`, (c) `DAG-position (...)` per deterministic tie-break precedence, and (d) `unmeasured`.
- **[unit] T9 (ADR-057 aggregate-only & hostile name sanitization — Guard 2 M1):** Given fixtures containing canary `head_sha` (`deadbeef...`), canary `run_id` (`999888777`), canary PR number (`887766`), canary `runner_name` (`GitHub Actions 424242`), canary `actor` (`mallory-secret`), and a check name containing `::error::`, `##[`, pipe `|`, backtick `` ` ``, and C0 control bytes, when running `--format markdown` and `--format tsv`, then zero canary identifiers appear in stdout OR stderr and control/Markdown/WFC sequences are neutralized.
- **[integration] T10 (Xtrace exit 78 & `GITHUB_ACTIONS=true` live refusal exit 2 — Guard 1 M1/M2/M3):** Given `bash -x scripts/decompose-check-latency-14041.sh --help` AND `bash -x scripts/decompose-check-latency-14041.sh` (live with logging `gh` stub), then exit `78`, zero `gh` calls, and zero traced commands before `[FATAL]`; given `GITHUB_ACTIONS=true bash scripts/decompose-check-latency-14041.sh`, then exit `2` with zero `gh` calls; given `GITHUB_ACTIONS=true bash scripts/decompose-check-latency-14041.sh --fixture <DIR>`, then exit `0`; plus structural check confirming every non-comment `gh` call in `scripts/decompose-check-latency-14041.sh` routes through `gh_api_get`.
- **[integration] T11 (Mock-`gh` live round-trip, `--save-fetch`, multi-page `{...}\n{...}`, strict `STUB-MISS`, rate-limit exit 3, dead-surface exit 3, `SIGPIPE=SIG_IGN` — Guard 2 M2):** Given a PATH-shimmed `gh` with strict `STUB-MISS` argv check (exit `64` on `-f`/`-F`/`-X` or `--paginate` on `workflows/ci.yml/runs`) emitting raw concatenated `{page1}\n{page2}` JSON and `DECOMP_RETRY_SLEEP=0`: (a) each unique `own_run_id` is fetched once, `own_run_id == ci_run.id` skips `actions/runs/{id}`, and `--save-fetch <DIR>` + `--fixture <DIR>` reproduces byte-identical output; (b) HTTP 403/429 rate-limit aborts on attempt 1 with exit `3` (1 call, not 3); (c) transient 500 succeeds on retry; (d) 1-healthy/1-dead surface (both live AND `--fixture`) exits `3`; (e) running inside `(trap '' PIPE; ...)` produces zero `Broken pipe` errors.
- **[unit] T12 (Boundary edge cases: `D == 0`, large negative `anchor_skew_s`, mixed synthetic+real buckets, `upstream-mixed`, missing `job_id`/`run_started_at: null`, check-run selector parity):** Verify (a) all-zero components → `execution=100.0%`, no `ZeroDivisionError`; (b) `anchor_skew_s = -40s`, `conc=20s`, `exec=30s` (`latency_s=10s`, `D=50`) → signed `p90_anchor_s=-40`, `tail_mean_anchor_s=-40`, `tail_anchor_pct=0.0%`, positive shares sum `100.0%`; (c) `2 syn / 4 total` → `synthetic`, `1 syn / 4 total` → real-sample attribution with `syn_n=1` and non-empty `T`; (d) `DAG-position (upstream-mixed)` when `dag_up_q_% < 50%` and `dag_up_exec_% < 50%`; (e) missing `job_id` or `run_started_at: null` → graceful `excl_n+=1`, no Python traceback; (f) `completed_at <= t_ci` dropped, own `check_suite_id` preferred over nearer foreign suite, and spoofed third-party `https://evil.example/a/b/actions/runs/1/job/2` classified synthetic (never queried against `repos/$REPO`).
- **[unit] T13 (Input/bounds validation & no-data report):** Missing/malformed `bounds.tsv` (5th tab column, duplicate, `bound=0`, `margin=2.0`, NUL, unterminated EOF, invalid UTF-8) or empty/malformed `required-checks.txt` → exit `3`; check missing from `bounds.tsv` → `bound=—`, `status=UNBOUND`; `runs = []` on both surfaces → exit `0` explicit no-data report.
- **[unit] T14 (CLI validation & octal normalization):** `--sample 2bad`, `--sample 0`, `--sample 101`, `--repo ../evil`, `--format bogus`, unknown flag → exit `2` with zero `gh` calls; `--sample 08` normalizes to `8` (no bash octal error).

## Dependencies & Risks

- **Oracle-surface review gate:** Editing `scripts/test-all.sh` (and conditionally `scripts/lib/test-affected-paths.sh`) touches `scripts/ci-oracle-surface.txt`, so the PR requires an admin/maintainer author or bound APPROVED review for `oracle-review-required`.
- **Live window representativeness:** The 30-run window at `soleur:work` time could coincide with an unusual burst or quiet period; mitigated by recording the exact UTC window, sample/exclusion counts, and comparing against `#12755`'s 2026-12-12 baseline and same-sample root checks in the committed audit report.
- **Sweep-line upper bound on unrelated parallel branches:** Because GitHub's `/jobs` API does not expose `needs:` edges, unrelated parallel jobs running inside `[t_first_job, t_job_created]` (e.g., `preflight` alongside `detect-changes` in `apply-sentry-infra.yml`) contribute to the sweep-line union; mitigated by explicitly documenting this in the report header and verifying every follow-up candidate against the actual workflow YAML before filing.
- **GitHub API pagination & rate-limit:** Mitigated by consumer-free `per_page=100` on `workflows/ci.yml/runs`, `--paginate` + `raw_decode()` on `/check-runs` and `/jobs?per_page=100&filter=latest`, per-`own_run_id` + per-`sha` caching, `--save-fetch <DIR>` single-fetch reuse, portable `TIMEOUT_BIN` (`timeout` → `gtimeout`) `--foreground 30` with immediate 403/429 abort, and refusing `GITHUB_ACTIONS=true` in live mode.

## References & Research

- Issue `#14041`, Epic `#11556`, Standing Tracker `#12755`
- CTO Technical Rulings: `knowledge-base/project/specs/feat-one-shot-14041-decompose-check-latency/decision-challenges.md`
- Precedents: `scripts/watch-wallclock-p90-11774.sh`, `scripts/ci-demand-census.sh`, `knowledge-base/engineering/audits/2026-11-03-suite-time-top-15-report.md`
- Governing ADRs: `ADR-006`, `ADR-031`, `ADR-032`, `ADR-057`, `ADR-139`, `ADR-216`, `ADR-276`
- Runbook: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
