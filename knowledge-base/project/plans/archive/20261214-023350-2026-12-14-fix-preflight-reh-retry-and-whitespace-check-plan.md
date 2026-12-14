---
title: "fix(scripts): add bounded retries for preflight rehearsal reads and fix O(N^2) whitespace check"
type: fix
date: 2026-12-14
slug: fix-preflight-reh-retry-and-whitespace-check
branch: feat-one-shot-12867-preflight-reh-retry
issue: 12867
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# fix(scripts): add bounded retries for preflight rehearsal reads and fix O(N^2) whitespace check

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** Overview, Research Insights (Premise Validation, Precedent-Diff Table, Verify-the-Negative Audit), Proposed Solution (§§1–6), Technical Considerations, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies & Risks (all propagated to `tasks.md` and `decision-challenges.md`)
**Research & review agents used:** Repo Research Analyst, Learnings & Precedent Researcher, SpecFlow Analyzer, Plan Review Panel (`code-simplicity-reviewer` + `architecture-strategist`), Precedent & Realism Auditor (§4.4 / §4.45 / Quality Checks), Security & Performance Reviewer (`security-sentinel` + `performance-oracle`), Test-Design Reviewer (`test-design-reviewer` + sharp-edges audit)

### Key Improvements

1. **Scoped subshell exports & entry digit validation (`security-sentinel`):** Scoped `export JFP_RETRY_SLEEP` and `export -f` strictly to the two `xargs` worker subshells in `_reh_load()` (`:500, :504`) instead of global exports — eliminates `BASH_FUNC_*%%` first-start residual into `cloudflare-readonly.sh` and every other child process. Added `^[0-9]+$` entry validation in `_run_logs` and `_job_log_fetch`.
2. **Tightened retry schedule `1 2 0` (`performance-oracle`):** Tuned `_job_log_fetch` (3 attempts, `1s / 2s` backoff) and `_reh_runs` (3 rounds × `100 -> 30` = up to 6 attempts, `1s / 2s` between rounds) — reduces a 1% transient 500 rate to 10^-6 while cutting worst-case outage sleep by 57% and rate-limit amplification by 25% against GitHub's 5,000 req/hr quota.
3. **Deduplicated `_job_log_fetch` with exact 8/29 `fixture-relative-assert` parity (`Plan Review Panel`):** Bound `local d f="$3"` + `> "$f"` in `_job_log_fetch` so `_reh_job` delegates cleanly without duplicating the retry loop while preserving exact 8 sites in `scripts/jump-flip-preflight.sh` and exact 29 sites in `scripts/jump-flip-preflight.test.sh` (zero baseline edits).
4. **Hardened `$STUB/gh` + `fxfail_seq`/`fxfail` + 60% faster discriminating tests (`SpecFlow` + `test-design-reviewer` + `performance-oracle`):** Fixed `.fail.*` self-matching rename bug (`_used="$f.used.$$.${_ff##*.}"`), avoided `guard-vacuity-floor` spurious floor detection (`[[ "$n" -gt 99 ]] &&` instead of `if`), added behavioral `_api` (`post-flip` `jc_green`) and `_api1` (`--record-arm 9311`) whitespace discrimination, upgraded Scenario 7 to `partial:` + `empty`, and reduced new `jb2-merge` invocations from 8 to 1.
5. **Factual collision correction (`Precedent & Realism Auditor`):** Corrected `#13944` (`revert-12867-jump-b-flip`) entry in Premise Validation (it deletes both files as the standby emergency revert of `#13763`, not a concurrent feature PR).

### New Considerations Discovered

- `scripts/guard-vacuity-floor.test.sh:85,208-212` treats any `if` with `-lt`/`-le`/`-ge` over an incremented variable (`n=$((n + 1))`) as a floor candidate to mutate; new test helpers must never use `if` comparisons on incremented loop counters.
- `scripts/jump-flip-preflight.sh:102-109` (`#7797`), `scripts/jump-flip-preflight.test.sh:975` (`grep -c 'JFP_TEST:-' == 1`), and `plugins/soleur/test/fixture-relative-assert.baseline.txt:565-566` (exact 8/29 equality) all pass with zero changes outside the 2 allowed files.

## Overview

Fix transient GitHub API HTTP 500 flakiness and an O(N^2) bash whitespace-strip stall in `scripts/jump-flip-preflight.sh` (Ref #12867). Specifically: add bounded retries with exponential backoff (`1s / 2s`, zero sleep under `JFP_TEST=1`) to `_reh_job` (3 attempts), `_reh_runs` (3 rounds × `per_page=100 -> 30` = up to 6 attempts), and `_run_logs` (3 attempts via one shared `_job_log_fetch` helper with per-job temp-file staging in `_run_logs` to prevent partial-write log corruption); replace `[[ -n "${raw//[[:space:]]/}" ]]` in `_api`, `_api1`, and `_reh_runs` with `[[ "$raw" =~ [^[:space:]] ]]`; and add unit tests in `scripts/jump-flip-preflight.test.sh` with a raised `MIN_CASES` floor. Implementation touches ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` so J-b2 `zero_drift` infra-parity remains intact. Never use `Closes #12867` (use `Ref #12867`).

## Stack Skills

- `soleur:typescript-node` (repo-wide `package.json`/`tsconfig.json`; bash-only scope — does not govern `scripts/*.sh`)
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform`; bash-only scope outside `apps/web-platform`)

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#12867`**: `OPEN` (`"infra: web-1 retirement step 3 — move the ssh jump, registry, tunnel connector and CI key to the bastion"`), `closedByPullRequestsReferences: []`. Never use `Closes #12867`; use `Ref #12867`.
- **Collision pre-check** (`plugins/soleur/scripts/collision-precheck.sh 12867`): 5 open PRs reference `#12867`, zero conflicting feature overlap:
  - `#14133` (`feat-one-shot-12867-preflight-reh-retry`): this branch's own WIP PR.
  - `#14049` (`feat-12867-jump-c-drain`) and `#14048` (`feat-12867-jump-b2-flip`): do not touch `scripts/jump-flip-preflight.sh` or `.test.sh`.
  - `#13944` (`revert-12867-jump-b-flip`): standby emergency revert of `#13763` that marks both `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` `DELETED` (only merged if J-b1 is aborted, not a concurrent feature PR).
  - `#14115` (`feat-12867-ci-ssh-key-target`): adds one `:(exclude)apps/web-platform/infra/ci-ssh-key-root` line inside `it_zero_drift()` in `scripts/jump-flip-preflight.sh` and appends a `zero_drift parity` block at the tail of `scripts/jump-flip-preflight.test.sh` — completely disjoint from `_api`/`_api1`/`_run_logs`/`_reh_job`/`_reh_runs`.
- **Origin/main symbols confirmed** (`git grep` on `origin/main`): `_api` (`scripts/jump-flip-preflight.sh:278`), `_api1` (`:284`), `_run_logs` (`:320`), `_reh_job` (`:454`), `_reh_runs` (`:464`). All three `${raw//[[:space:]]/}` sites exist at lines 281, 287, and 467 (zero other occurrences). `MIN_CASES=556` confirmed at `scripts/jump-flip-preflight.test.sh:1792`.
- **ADR corpus**: `ADR-188`, `ADR-289`, and `ADR-327` contain no rejected alternative conflicting with bounded bash retries or `=~ [^[:space:]]`.
- **Prior PR `#14121`** (`e0f66ed7e3`): introduced `per_page=100` -> `per_page=30` fallback in `_jobs` and `_reh_runs` (CTO Fork-1) and `manual-rerun` support in `it_zero_drift` (CTO Fork-2).

### Property List & Cut List (Phase 0.6b)

**Property List:**
1. **P1 (`_reh_job` resilience + fail-closed):** Transient GitHub API HTTP 500 or 0-byte log failures on `_reh_job` recover automatically within bounded attempts (`3` attempts, `1s / 2s` backoff), and still write `<tmp>/rv/<id>.err` (`unverified`) when all attempts exhaust.
2. **P2 (`_reh_runs` resilience + `per_page` fallback + fail-closed):** Transient GitHub API failures on `_reh_runs` recover automatically within bounded rounds (`3` rounds, `1s / 2s` backoff) while preserving immediate `per_page=100` -> `per_page=30` fallback on every round and failing closed to `<tmp>/rj/<id>.err` (`unverified`) when all rounds exhaust.
3. **P3 (Fast test execution under `JFP_TEST=1`):** Retry backoff sleeps 0 seconds when `JFP_TEST=1` while exercising the real retry loop and preserving `grep -c 'JFP_TEST:-' "$SUT" == 1` (`scripts/jump-flip-preflight.test.sh:975`).
4. **P4 (Fast non-empty response validation):** `_api`, `_api1`, and `_reh_runs` reject empty and whitespace-only responses fail-closed via `[[ "$raw" =~ [^[:space:]] ]]` without O(N^2) bash string-strip stalls on multi-MB JSON.
5. **P5 (`_run_logs` resilience + partial-write isolation):** Single-shot job-log fetches in `_run_logs` retry transient GitHub API failures into a per-job staging file before appending to `$TMPD/log.$id`, preventing duplicate/corrupted verdict lines on multi-job runs (`_arm_derive`, `it_zero_drift`) and failing closed on exhaustion.
6. **P6 (Scope & guard preservation):** Implementation edits ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (preserving J-b2 `zero_drift` infra-parity, `fixture-relative-assert.baseline.txt` exact 8/29 site counts, `guard-vacuity-floor.test.sh`, `#7797` xtrace refusal, and `shellcheck -S warning`).

**Cut List:**
- Global retries inside `_api`/`_api1` -> P1/P2/P5 already cover the observed flaking sites (`_reh_job`, `_reh_runs`, `_run_logs`); global `_api` retries risk multiplicative attempts across `_jobs` (`per_page=100 -> 30`) and `_reh_runs` (`2026-04-13-github-api-fetch-retry-undici-error-codes.md`).
- Retries on `_live_load:789` and `it_r11_lock_row:1490` -> not requested in asks 1-4; low call volume (1-2 calls vs ~900 in `_reh_job` and 5 callers of `_run_logs`); excluded to avoid scope creep.
- External helper file or editing `plugins/soleur/test/fixture-relative-assert.baseline.txt` -> violates scope constraint #6 ("MUST touch ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh`").
- Random jitter via `python3`/`awk` inside tight retry loops -> unnecessary subprocess overhead under `PAR=8`; fixed short exponential backoff (`1s, 2s`) suffices.

### Value-Proposition Measurement (Phase 0.6c)

Measured live on this host (`GNU bash, version 5.3.20(1)-release (x86_64-pc-linux-gnu)`):
- Baseline (`[[ -n "${raw//[[:space:]]/}" ]]` on 160,008-byte JSON): **12,011 ms** (~470 s extrapolated quadratically at 1 MB).
- Replacement (`export LC_ALL=C; [[ "$raw" =~ [^[:space:]] ]]` on 1,000,008-byte JSON): **39 ms** (non-empty) and **41 ms** (1 MB whitespace-only) — **>10,000x speedup** at 1 MB.

### Precedent-Diff Gate (deepen-plan §4.4)

| Dimension | **This Plan** (`_job_log_fetch`, `_run_logs`, `_reh_job`, `_reh_runs`) | `plugins/soleur/scripts/sync-pr-behind.sh` (`:220-225, 310-330, 399-410`) | `scripts/prod-version-drift-check.sh` (`:132-136, 295-302`) | `scripts/zot-inventory.sh` (`:132-150, 295-329`) | `apps/web-platform/infra/ci-deploy.sh` (`:3036-3088`) |
|---|---|---|---|---|---|
| **Attempt bound** | 3 attempts (`for d in 1 2 0`); `_reh_runs` = 3 rounds × 2 page sizes (`100`, `30`) | `QB_ATTEMPTS` (default `2`) | 3 attempts (`for attempt in 1 2 3`) | `RETRIES` (default `3`) | 3 attempts (`PULL_TRANSIENT_RETRY_SLEEPS-2 4`) |
| **Backoff & no trailing sleep** | Exponential `1s / 2s` (`d != 0` skips trailing sleep; 0s between `pp=100` & `pp=30`) | Fixed `QB_NAP` (`2s`), `n < QB_ATTEMPTS` | Linear `5s, 10s`, `attempt < 3` | Fixed `2s`, returns before sleep on final try | Exponential `2s, 4s`, `attempt < max` |
| **Zero-sleep test seam** | `JFP_RETRY_SLEEP=1` default, `0` ONLY inside `JFP_TEST=1`, scoped-exported to `xargs` subshells (prod env cannot inject `0`) | Ambient `PR_QUEUE_RETRY_SLEEP=0` | Ambient `DRIFT_RETRY_BACKOFF_S=0` | Ambient `ZOT_INVENTORY_RETRY_SLEEP_S=0` | Ambient `PULL_TRANSIENT_RETRY_SLEEPS="0 0"` |
| **Partial-output isolation** | `_job_log_fetch`: `> "$f"` + `[[ -s "$f" ]]` + `rm -f "$f"`; `_run_logs`: stages `$TMPD/log.$id.$jid.tmp`, appends only on rc=0; `_reh_runs`: `> "$3/rj/$2.tmp"` + `mv` | Fresh `out="$(...)"` + shape check | Fresh `body="$(curl ...)"` | Fresh `mktemp` per try | Overwrites `2>"$perr"` per try |
| **Per-attempt timeout** | None (bare `gh api`, matches existing `jump-flip-preflight.sh` & `ci-kb-archive-gate.sh:127`) | `timeout -k 2 "$QB_TIMEOUT"` (`10s`) | `curl --max-time 15` | `--max-time 30` + `DEADLINE_S=1200` | None in bash loop |
| **Fail-closed on exhaustion** | `_job_log_fetch` `return 1`; `_run_logs` `rm -f` + `return 1`; `_reh_job`/ `_reh_runs` `.err` -> `unverified` (`STOP`, exit 1) | `return 1` / `QW_VERDICT=unreadable` | `DRIFT_VERDICT=CHECK_ERROR` | `return 1` -> `enumeration_complete=false` | `RECOVERY_STAGE=transient_exhausted; return 1` |
| **Whitespace check** | `[[ "$raw" =~ [^[:space:]] ]]` under `export LC_ALL=C` (`:111`) | `LC_ALL=C` subshell | `jq` 40-hex SHA | `export LC_ALL=C` | N/A |

**Documented precedent divergences (accepted):** (1) Bare `gh api` without a `timeout` wrapper matches existing `jump-flip-preflight.sh` and `ci-kb-archive-gate.sh:127` and preserves the exact 8-site `fixture-relative-assert` baseline without adding wrapper dependencies; (2) Blind retry (no 4xx stderr scraping, matching `sync-pr-behind.sh`, `prod-version-drift-check.sh`, and `zot-inventory.sh`) is bounded to 3 attempts / 3s sleep (`1 2 0`) to limit rate-limit amplification without adding new file redirects for stderr capture.

### Relevant Code Paths & Repo Guard Constraints

- **Subshell inheritance & scoped exports (`scripts/jump-flip-preflight.sh:111,477,500,504`):** `_reh_runs` and `_reh_job` execute inside `xargs -P "$PAR" -I{} bash -c '...'`. They inherit `LC_ALL=C` (`export LC_ALL=C`, `:111`), caller env vars, and exported functions/vars. Instead of global `export JFP_RETRY_SLEEP` and global `export -f` (which leak `BASH_FUNC_*%%` into `cloudflare-readonly.sh`'s first-start bash before its closed-environment re-exec at `cloudflare-readonly.sh:73-77,221-238`), scope exports strictly inside the two `xargs` worker subshells in `_reh_load()` (`:500, :504`). `_run_logs` runs in the main shell and needs no export.
- **Single `JFP_TEST:-` seam invariant (`scripts/jump-flip-preflight.test.sh:975`):** Asserts `[[ "$(grep -c 'JFP_TEST:-' "$SUT")" == 1 ]]`. Therefore set `JFP_RETRY_SLEEP=1` before line 115 and override `JFP_RETRY_SLEEP=0` inside the single existing `if [[ "${JFP_TEST:-}" == 1 ]]; then ... fi` block (`:114-118`). Never add a second `JFP_TEST:-` reference anywhere in `scripts/jump-flip-preflight.sh`.
- **`fixture-relative-assert.test.sh` exact baseline ratchet (`plugins/soleur/test/fixture-relative-assert.baseline.txt:565-566`):** Enforces EXACT equality (both rise AND fall fail!) at **8 sites** in `scripts/jump-flip-preflight.sh` (`:310, 323, 326, 334, 456, 483, 493, 502`) and **29 sites** in `scripts/jump-flip-preflight.test.sh`. Binding `local d f="$3"` in `_job_log_fetch` and redirecting `> "$f"` produces **1 scanner site** (`root=other`), replacing `_reh_job:456`'s `> "$f"` **1-for-1** when `_reh_job` delegates to `_job_log_fetch "$1" "$2" "$f"` — keeping `scripts/jump-flip-preflight.sh` at **exact 8 sites** with zero retry-loop duplication. In `scripts/jump-flip-preflight.test.sh`, calling `assert_fixture_dir "$FX"` and redirecting directly to `"$FX/api/$k.fail.$nn"` (no intermediate path alias) in `fxfail_seq` preserves **exact 29 sites** — zero edits needed to `fixture-relative-assert.baseline.txt`.
- **`guard-vacuity-floor.test.sh` (`scripts/jump-flip-preflight.test.sh:1792-1799`):** Keep `MIN_CASES=<N>` as a literal integer on the line immediately above the multi-line `if [[ "$cases" -lt "$MIN_CASES" ]]; then ... fi`, set from a measured green run; avoid heredoc-like `<<TAG` strings in comments/patterns; and **never** write `if [[ "$n" -lt/-le/-ge ... ]]` on any incremented variable (`n=$((n + 1))`) in test helpers (`guard-vacuity-floor.test.sh:85,208-212` treats such `if`s as floor candidates).
- **Other repo guards:** `.claude/hooks/grep-q-pipe-guard.test.sh` (no `producer | grep -q`), `scripts/lint-shell-trace-credential-refusal.py` (`#7797` block at `:102-109` untouched), `shellcheck -S warning` (0 warnings), `scripts/lint-trap-tempfile-ownership.py` (all temp files under `$TMPD`/`$WORK`, no new traps), `apps/web-platform/infra/web-hosts-generic.test.sh` (do not add literal `10.0.1.10` or `"web-1"` strings in new code/tests).

### Applicable Institutional Learnings & Precedents

- `2026-10-18-the-fix-for-the-gated-thing-changed-the-environment-the-gate-measures.md`: Write fetched output to a staging temp file and validate before promoting/appending so partial failed `gh api` output cannot corrupt `$TMPD/log.$id` (critical for multi-job `_arm_derive` `pass == 1` and `it_zero_drift` `nc_n == 2`).
- `2026-07-18-deploy-script-tests-at-budget-timeout-and-infra-pr-ci-gotchas.md`: Provide a zero-sleep test seam so retry loops run for real in tests without burning wall-clock CI time.
- `2026-04-13-github-api-fetch-retry-undici-error-codes.md`: Avoid stacking retries across two nested layers; keep total attempt budget bounded.
- `2026-09-21-curl-retry-flags-turn-a-throttled-emit-into-success-and-my-stubs-were-looser-than-the-code.md`: Explicit bounded bash retry loop; never turn exhaustion into `rc=0`.
- `2026-12-10-a-preflight-that-reads-tokens-from-logs-must-anchor-them-and-a-scan-receipt-must-come-from-a-fresh-root.md`: Assert that stubs actually observed the expected retry attempts and mutation-test fail-closed behavior.
- Repo precedents for `[[ "$x" =~ [^[:space:]] ]]`: `scripts/verify-ruleset-required-checks.sh:65`, `scripts/merge-queue-jump.sh:65`, `scripts/infra-drift-autoclose.sh:118,130`.
- Repo precedents for bounded bash retries with zero-sleep test seam: `plugins/soleur/scripts/sync-pr-behind.sh:310-330,399-410`, `scripts/prod-version-drift-check.sh:295-302`, `scripts/zot-inventory.sh:320-329`, `scripts/ci-kb-archive-gate.sh:118-134`, `apps/web-platform/infra/ci-deploy.sh:3039-3085`.

## Problem Statement / Motivation

Running `scripts/jump-flip-preflight.sh` against the live J-b2 rehearsal window (Ref #12867) hits three reliability/performance failures:

1. **`_reh_job` zero-retry flakiness (`scripts/jump-flip-preflight.sh:454-463`):** Issues ~900 parallel (`PAR=8`) `gh api` job-log fetches with zero retries. A single transient GitHub HTTP 500 (reproduced live on job `144754688294`, `rc=1`, HTTP 500, which returned `200 OK` immediately on retry) writes `<tmp>/rv/<id>.err` and forces `base_check`, `weekdays`, and `outage_episode` to `unverified (1 job log(s) are unreadable)` -> `STOP`.
2. **`_reh_runs` zero-backoff flakiness (`scripts/jump-flip-preflight.sh:464-476`):** Issues ~1,285 parallel paginated run-jobs fetches (`per_page=100` then `per_page=30` back-to-back with zero backoff). Transient GitHub HTTP 500s (reproduced live on runs `47212436841` and `48786916499`, both `200 OK` immediately on retry) exhaust both page sizes instantaneously and write `<tmp>/rj/<id>.err` -> `unverified`.
3. **O(N^2) bash whitespace-strip stall (`scripts/jump-flip-preflight.sh:281, 287, 467`):** `_api`, `_api1`, and `_reh_runs` test non-empty responses via `[[ -n "${raw//[[:space:]]/}" ]]`, which performs O(N^2) string rewriting in GNU bash (measured **12,011 ms** on 160 KB, ~470 s extrapolated at 1 MB) and stalls on multi-MB paginated JSON responses.
4. **`_run_logs` single-shot job-log reads (`scripts/jump-flip-preflight.sh:320-329`):** Five preflight callers (`_jump_up_read`, `_arm_derive`, `_ufd_eval`, `it_arm_pass`, `it_zero_drift`) fetch concluded job logs with zero retries and append directly (`>> "$TMPD/log.$id"`). Adding bounded retry via `_job_log_fetch` with per-job temp-file staging eliminates transient 500 failures there without risking partial-write line duplication on multi-job runs.

## Proposed Solution

### 1. Scoped Zero-Sleep Test Seam (`scripts/jump-flip-preflight.sh:100,114-118`)

Initialize `JFP_RETRY_SLEEP=1` unconditionally before the single `if [[ "${JFP_TEST:-}" == 1 ]]; then ... fi` block and set `JFP_RETRY_SLEEP=0` inside that block. Do **not** export `JFP_RETRY_SLEEP` globally (export it strictly inside the two `xargs` worker subshells in `_reh_load()`). Update line 100's `# TEST SEAM` comment to document zero-sleep retry backoff under `JFP_TEST=1`.

- Preserves `grep -c 'JFP_TEST:-' "$SUT" == 1` (`scripts/jump-flip-preflight.test.sh:975`).
- In production (`JFP_TEST != 1`), ambient `JFP_RETRY_SLEEP` env vars cannot disable backoff.
- In tests (`JFP_TEST=1`), `JFP_RETRY_SLEEP=0` propagates into `xargs -P "$PAR" -I{} bash -c ...` workers via subshell-scoped `export JFP_RETRY_SLEEP`, while leaking to zero other child processes (`cloudflare-readonly.sh`, `arm-heartbeats.sh`, etc.).

```bash
PINNED_NOW=""
JFP_RETRY_SLEEP=1
if [[ "${JFP_TEST:-}" == 1 ]]; then
  [[ -n "${JFP_ROOT:-}" ]] && ROOT="$JFP_ROOT"
  [[ "${JFP_NOW:-}" =~ ^[0-9]{1,12}$ ]] && PINNED_NOW="$JFP_NOW"
  JFP_RETRY_SLEEP=0
fi
```

### 2. Fast Non-Empty Check in `_api`, `_api1`, and `_reh_runs` (`scripts/jump-flip-preflight.sh:281, 287, 467`)

Replace all three occurrences of `[[ -n "${raw//[[:space:]]/}" ]]` with `[[ "$raw" =~ [^[:space:]] ]]`:

- `_api` (`scripts/jump-flip-preflight.sh:281`): `[[ "$raw" =~ [^[:space:]] ]] || return 1`
- `_api1` (`scripts/jump-flip-preflight.sh:287`): `[[ "$raw" =~ [^[:space:]] ]] || return 1`
- `_reh_runs` (`scripts/jump-flip-preflight.sh:467`): `&& [[ "$raw" =~ [^[:space:]] ]]`

Because `export LC_ALL=C` is set at line 111 (inherited by `xargs` workers), `[:space:]` is deterministic ASCII `[ \t\n\r\f\v]`, rejecting empty strings and whitespace-only strings (`" "`, `$'\t\n\r '`) fail-closed while scanning 1 MB JSON in ~39 ms.

### 3. Shared `_job_log_fetch` Helper + Staged `_run_logs` (`scripts/jump-flip-preflight.sh:320-329`)

Add one single-source-of-truth helper `_job_log_fetch <repo> <job id> <dest file>` (3 attempts total, `1s / 2s` backoff, validating `$2` as `^[0-9]+$`, binding `local d f="$3"` and truncating `> "$f"` per attempt, succeeding iff `gh api` exits 0 AND `[[ -s "$f" ]]`).

In `_run_logs`, validate `$1` (`^[0-9]+$`) at entry and stage each job's log into `$TMPD/log.$id.$jid.tmp` via `_job_log_fetch` before appending `cat "$part" >> "$TMPD/log.$id"`:

```bash
_job_log_fetch() { # <repo> <job id> <dest file>: bounded retry (3 attempts, 1s/2s backoff); non-zero if unreadable or empty
  [[ "${2:-}" =~ ^[0-9]+$ ]] || return 1
  local d f="$3"
  for d in 1 2 0; do
    if gh api --allow-escape-sequences "repos/$1/actions/jobs/$2/logs" > "$f" 2> /dev/null && [[ -s "$f" ]]; then
      return 0
    fi
    rm -f "$f"
    if [[ "$d" != 0 && "${JFP_RETRY_SLEEP:-1}" != 0 ]]; then sleep "$d"; fi
  done
  return 1
}
_run_logs() { # <run id>: the logs of its concluded jobs, concatenated, in $TMPD/log.<id>; non-zero when any is unreadable
  [[ "${1:-}" =~ ^[0-9]+$ ]] || return 1
  local id="$1" jid part
  [[ -s "$TMPD/jobs.$id.json" ]] || _jobs "$id" || return 1
  : > "$TMPD/log.$id"
  while read -r jid; do
    [[ "$jid" =~ ^[0-9]+$ ]] || { rm -f "$TMPD/log.$id"; return 1; }
    part="$TMPD/log.$id.$jid.tmp"
    if ! _job_log_fetch "$REPO" "$jid" "$part"; then
      rm -f "$part" "$TMPD/log.$id"
      return 1
    fi
    cat "$part" >> "$TMPD/log.$id" || { rm -f "$part" "$TMPD/log.$id"; return 1; }
    rm -f "$part"
  done < <(jq -r '.[] | select(.conclusion == "success" or .conclusion == "failure") | .id' "$TMPD/jobs.$id.json")
  return 0
}
```

### 4. Bounded Retry in `_reh_job` + Scoped Worker Subshell Exports (`scripts/jump-flip-preflight.sh:454-463,477,500,504`)

Delegate `_reh_job`'s log fetch to `_job_log_fetch "$1" "$2" "$f"` (replacing `_reh_job:456`'s `> "$f"` 1-for-1 in `plugins/soleur/test/lib/fixture-scan.py --rule relative`, keeping `scripts/jump-flip-preflight.sh` at exact 8 sites with zero duplicated retry loop) and fail closed to `"$3/rv/$2.err"` when all 3 attempts fail:

```bash
_reh_job() { # <repo> <job id> <tmp>: one log read (bounded retry via _job_log_fetch) -> <tmp>/rv/<id>.v "id<TAB>verdict<TAB>archive" or <id>.err
  local f="$3/rv/$2.log" v a
  if ! _job_log_fetch "$1" "$2" "$f"; then
    : > "$3/rv/$2.err"; rm -f "$f"; return 0
  fi
  v="$(grep -aoE 'SKIP \(loud\): bastion-runcmd-rehearsal:|bastion-runcmd-rehearsal: (PASS|FAIL|SKIP|PARTIAL)' "$f" | tail -n 1)"
  case "$v" in *loud*) v=SKIP ;; "") v=NONE ;; *) v="${v##* }" ;; esac
  a="$(grep -ac 'with the archive probe failing' "$f")"
  printf '%s\t%s\t%s\n' "$2" "$v" "${a:-0}" > "$3/rv/$2.v"; rm -f "$f"
}
```

Remove the global `export -f _reh_job _reh_runs` at line 477 and scope exports strictly to the two `xargs` worker subshells in `_reh_load()` (`:500, :504`):

```bash
( export JFP_RETRY_SLEEP; export -f _reh_runs; cut -f1 "$ids" | sort -u | xargs -P "$PAR" -I{} bash -c '_reh_runs "$1" "$2" "$3"' _ "$REPO" {} "$TMPD" )
...
( export JFP_RETRY_SLEEP; export -f _job_log_fetch _reh_job; cut -f2 "$TMPD/reh.jobs" | xargs -P "$PAR" -I{} bash -c '_reh_job "$1" "$2" "$3"' _ "$REPO" {} "$TMPD" )
```

### 5. Bounded Retry with Backoff + `per_page` Fallback in `_reh_runs` (`scripts/jump-flip-preflight.sh:464-476`)

Wrap `for pp in 100 30` in a 3-round outer backoff loop (`for d in 1 2 0`), sleeping between rounds (0s between `pp=100` and `pp=30` within a round so permanent `pp=100` failures per PR #14121 still fall back immediately to `pp=30`), using `[[ "$raw" =~ [^[:space:]] ]]`, and failing closed to `"$3/rj/$2.err"` if all 3 rounds (6 total calls) exhaust:

```bash
_reh_runs() { # <repo> <run id> <tmp>: the run's concluded rehearsal jobs (3 rounds 1s/2s, per_page 100->30) -> <tmp>/rj/<id>, or <id>.err
  local d pp raw
  for d in 1 2 0; do
    for pp in 100 30; do
      if raw="$(gh api --paginate "repos/$1/actions/runs/$2/jobs?filter=all&per_page=$pp" 2> /dev/null)" && [[ "$raw" =~ [^[:space:]] ]] \
        && jq -rs 'if length > 0 and all(.[]; (.jobs | type) == "array") then .[].jobs[] | select(.name | test("bastion-boot-rehearsal"))
            | select(.conclusion == "success" or .conclusion == "failure") | [.run_id, .id, .started_at, .completed_at, .conclusion] | @tsv
          else error("shape") end' <<< "$raw" > "$3/rj/$2.tmp" 2> /dev/null; then
        mv "$3/rj/$2.tmp" "$3/rj/$2" && return 0
      fi
    done
    rm -f "$3/rj/$2.tmp"
    if [[ "$d" != 0 && "${JFP_RETRY_SLEEP:-1}" != 0 ]]; then sleep "$d"; fi
  done
  rm -f "$3/rj/$2" "$3/rj/$2.tmp"
  : > "$3/rj/$2.err"
}
```

### 6. Unit Tests & Raised `MIN_CASES` Floor (`scripts/jump-flip-preflight.test.sh`)

1. Extend `$STUB/gh` (inside `<<'STUB'` immediately before line 77 `if [[ -f "$f.rc" ]]`) with race-free, zero-padded per-attempt transient failure tokens (`"$f".fail.[0-9][0-9]`) claimed by atomic `mv` **outside** the `.fail.` glob (`_used="$f.used.$$.${_ff##*.}"`):
   ```bash
   for _ff in "$f".fail.[0-9][0-9]; do
     [[ -f "$_ff" ]] || continue
     _used="$f.used.$$.${_ff##*.}"
     mv "$_ff" "$_used" 2> /dev/null || continue
     _tok="$(cat "$_used")"; rm -f "$_used"
     case "$_tok" in
       empty) exit 0 ;;
       partial:*) printf '%s\n' "${_tok#partial:}"; exit 1 ;;
       *) echo "stub: injected transient rc=${_tok:-1}" >&2; exit "${_tok:-1}" ;;
     esac
   done
   ```
2. Add `fxfail_seq` and `fxfail` immediately after `fxrm` (`scripts/jump-flip-preflight.test.sh:87`), calling `assert_fixture_dir "$FX"` and redirecting directly to `"$FX/api/$k.fail.$nn"` (no intermediate path alias -> exact 29 sites preserved; `[[ "$n" -gt 99 ]] &&` instead of `if` -> zero spurious `guard-vacuity-floor` candidates):
   ```bash
   fxfail_seq() { # <request path> <tok1> [tok2 ...]: append per-attempt transient failure tokens (FIFO, 01..99)
     assert_fixture_dir "$FX"
     local k tok n=1 nn
     k="$(key "$1")"; shift
     printf -v nn '%02d' "$n"
     while [[ -f "$FX/api/$k.fail.$nn" ]]; do
       n=$((n + 1))
       [[ "$n" -gt 99 ]] && { printf '[FATAL] fxfail_seq: >99 tokens for %s\n' "$k" >&2; exit 2; }
       printf -v nn '%02d' "$n"
     done
     for tok in "$@"; do
       [[ "$n" -gt 99 ]] && { printf '[FATAL] fxfail_seq: >99 tokens for %s\n' "$k" >&2; exit 2; }
       printf -v nn '%02d' "$n"
       printf '%s\n' "$tok" > "$FX/api/$k.fail.$nn"
       n=$((n + 1))
     done
   }
   fxfail() { # <request path> <count> [token=1]: queue <count> transient failures for <request path>
     local p="$1" count="$2" tok="${3:-1}" i args=()
     for ((i = 0; i < count; i++)); do args+=("$tok"); done
     (( ${#args[@]} == 0 )) || fxfail_seq "$p" "${args[@]}"
   }
   ```
3. Add unit tests for Scenarios 1–10 below (targeted at the lightest act exercising each code path: only Scenario 7 uses `jb2-merge`, keeping CI runtime overhead minimal), using `grep -cF` for URL queries and avoiding literal `web-1`/`10.0.1.10` strings in new test labels.
4. Measure exact green assertion count and raise `MIN_CASES` in `scripts/jump-flip-preflight.test.sh:1792` from `556` to the new measured floor.

## Files to Edit

- `scripts/jump-flip-preflight.sh` — `JFP_RETRY_SLEEP` test seam inside single `JFP_TEST:-` block + `# TEST SEAM` comment (`:100,114-118`), `[[ "$raw" =~ [^[:space:]] ]]` in `_api`/`_api1`/`_reh_runs` (`:281,287,467`), shared `_job_log_fetch` helper with `^[0-9]+$` guard and 3-attempt (`1s / 2s`) backoff, entry `^[0-9]+$` guard + per-job staging in `_run_logs` (`:320-329`), `_reh_job` delegation to `_job_log_fetch` (`:454-463`), 3-round bounded retry with `per_page=100 -> 30` fallback in `_reh_runs` (`:464-476`), and subshell-scoped exports inside `_reh_load()` (`:477,500,504`).
- `scripts/jump-flip-preflight.test.sh` — atomic `$f.fail.[0-9][0-9]` -> `$f.used.$$.<nn>` transient failure support in `$STUB/gh` (`:45-80`), `fxfail_seq`/`fxfail` helpers (guarded with `assert_fixture_dir "$FX"` and direct `"$FX/api/$k.fail.$nn"` redirects after `:87`), retry recovery / exhaustion / partial-write / discriminating whitespace-only unit tests, and raised `MIN_CASES` floor (`:1792`).

**Files explicitly NOT touched (Scope Constraint #6):** `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `plugins/soleur/test/fixture-relative-assert.baseline.txt`, `scripts/suite-durations.tsv`.

## Open Code-Review Overlap

None (`gh issue list --label code-review --state open --limit 200` returned 0 issues referencing `scripts/jump-flip-preflight.sh` or `scripts/jump-flip-preflight.test.sh`).

## Technical Considerations

- **Architecture impacts:** None — localized reliability and performance bugfix inside an existing read-only preflight CLI. No new external dependencies, workflows, or infra changes.
- **Performance & GitHub rate-limit implications:**
  - Whitespace check: `[[ "$raw" =~ [^[:space:]] ]]` under `LC_ALL=C` replaces O(N^2) `${raw//[[:space:]]/}` (>10,000x faster at 1 MB: 39 ms vs ~470 s projected).
  - Healthy live `jb2-merge` uses ~2,300–2,450 REST requests (~46–49% of GitHub's 5,000 req/hr primary limit). Isolated transient 500s (1–2% rate) add ~1–2% requests and recover in ~1s; a 1% independent 500 rate drops to 10^-6 (~0.001 expected failures across 1,285 runs) with 3 attempts (`1 2 0`).
  - Backoff budget (`for d in 1 2 0`): 0s added to healthy calls; 0s added to permanent `pp=100` -> `pp=30` fallback; 1s recovery on single transient HTTP 500; bounded **3s** max sleep per persistently failing item (3 calls in `_job_log_fetch`, up to 6 calls in `_reh_runs`); 0s sleep under `JFP_TEST=1`. Under `PAR=8`, pre-flight auth/total outages still fail fast in `_reh_load`'s single-shot day-loop `_api` (`:485-496`), while a *mid-flight* systemic `/jobs` or `/logs` outage across all ~1,285 runs / ~900 jobs has an upper bound of ~8.0 min / ~5.6 min of retry sleep (7,710 / 2,700 worst-case calls — 57% less sleep and 25% fewer calls than `1 2 4 0`).
- **Security considerations:**
  - Fail-closed invariant preserved: exhausted retries and whitespace-only / 0-byte responses always yield `unverified` (`STOP`, exit 1), never `ok` (`GO`).
  - Subshell-scoped exports inside `_reh_load()` eliminate all `BASH_FUNC_*%%` and `JFP_RETRY_SLEEP` leakage to `cloudflare-readonly.sh` and every other child process.
  - Entry `^[0-9]+$` validation in `_run_logs` and `_job_log_fetch` prevents malformed IDs from entering temp-file paths or API URLs.
  - `#7797` xtrace credential refusal (`scripts/jump-flip-preflight.sh:102-109`) untouched.
  - `JFP_RETRY_SLEEP` is initialized unconditionally to `1` outside `JFP_TEST=1`, preventing untrusted env injection in production, and is never passed to `sleep` or bash arithmetic.
  - No `eval`, no new traps, no credential logging, all temp files confined under `$TMPD`.
- **NFR impacts:** Improves preflight availability/reliability against transient GitHub API 5xx errors and eliminates CPU stall on large paginated JSON responses.

## User-Brand Impact

- **If this lands broken, the user experiences:** False `GO` on an unreadable rehearsal window or jump-flip preflight check (if retry logic accidentally turned exhausted failures or whitespace-only responses into `ok`), or blocked J-b2/J-c flip progression from false `STOP` (`unverified`) or an O(N^2) hang; internal operator tooling only (no end-user web surface touched).
- **If this leaks, the user's workflow is exposed via:** No credential or user-data exposure vector introduced — `scripts/jump-flip-preflight.sh` is read-only, retains `#7797` xtrace refusal (`exit 78`), scopes worker exports strictly to `_reh_load()` subshells, writes no credentials to temp files or stdout, and modifies only `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh`.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Internal operator/CI read-only preflight CLI bugfix touching only `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (outside `SENSITIVE_PATH_RE` and with zero end-user data, auth, or billing surface), so `none` applies rather than `aggregate pattern` or `single-user incident`.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_JUMP_PREFLIGHT v=1 verdict line and per-item result=<ok|bad|unverified> evidence lines emitted on stdout"
  cadence: "per-invocation (before each J-b / J-c flip act and in CI unit suite)"
  alert_target: "operator terminal / CI workflow failure (exit 1 on STOP, exit 2 on usage error)"
  configured_in: "scripts/jump-flip-preflight.sh:258-273,1548-1550 and scripts/test-all.sh:7830"

error_reporting:
  destination: "stdout structured grammar (SOLEUR_JUMP_PREFLIGHT v=1 act=<act> item=<id> result=unverified evidence=...) and non-zero process exit code"
  fail_loud: "verdict=STOP exit 1 with exact failing item and unreadable count (e.g. '1 job log(s) are unreadable' or 'the jobs of 1 run(s) are unreadable')"

failure_modes:
  - mode: "Exhausted retries on _reh_job, _reh_runs, or _run_logs during GitHub API outage"
    detection: "item result=unverified with unreadable count in evidence + verdict=STOP exit 1"
    alert_route: "blocking preflight exit 1 halts flip act progression before merge/dispatch"
  - mode: "Empty/whitespace-only JSON response (_api/_api1/_reh_runs) or 0-byte job log (_reh_job/_run_logs) returned with HTTP 200"
    detection: "JSON rejected by [[ \"$raw\" =~ [^[:space:]] ]] and 0-byte logs rejected by [[ -s \"$f\" ]] -> retried (where bounded) then fail-closed to unverified + verdict=STOP exit 1"
    alert_route: "blocking preflight exit 1 + unit test regression gate in scripts/jump-flip-preflight.test.sh"
  - mode: "Guard/baseline regression (JFP_TEST seam count, fixture-relative-assert 8/29 equality, MIN_CASES floor)"
    detection: "CI required test suites scripts/jump-flip-preflight.test.sh, scripts/guard-vacuity-floor.test.sh, and plugins/soleur/test/fixture-relative-assert.test.sh exit non-zero"
    alert_route: "CI required check failure blocks PR merge"

logs:
  where: "stdout structured SOLEUR_JUMP_PREFLIGHT v=1 lines (transient gh stderr suppressed; temp logs cleaned on EXIT trap in $TMPD)"
  retention: "caller terminal / CI job log (90 days in GitHub Actions)"

discoverability_test:
  command: "bash scripts/jump-flip-preflight.sh --print-f7"
  expected_output: "apply-web-platform-infra"
```

## Guard Contract

### Guard 1 — Preflight Retry Fail-Closed and Whitespace-Rejection Suite (`scripts/jump-flip-preflight.test.sh`)

**Property.** Exhausted transient GitHub API failures in `_reh_job`, `_reh_runs`, and `_run_logs`, partial failed `_run_logs` output, and whitespace-only responses in `_api`, `_api1`, and `_reh_runs` MUST fail closed as `unverified` (`STOP`, exit 1) while transient failures within the retry budget MUST recover to `ok` without O(N^2) string stripping.

**Assembly.** Every unit assertion flows through `eq`/`ok` in `scripts/jump-flip-preflight.test.sh` (self-tested at lines 16–25, counted against literal `MIN_CASES` at line 1792, conservation-checked at line 1797, and externally mutation-tested by `scripts/guard-vacuity-floor.test.sh`). All `gh` invocations flow through the single `$STUB/gh` chokepoint (`scripts/jump-flip-preflight.test.sh:45-80`) which logs every call to `$FX/calls` and serves atomic `$f.fail.[0-9][0-9]` transient failures (renamed outside `.fail.` to `$f.used.$$.<nn>`) before `$f.rc`. Every target code path in `scripts/jump-flip-preflight.sh` flows through `_api`, `_api1`, `_job_log_fetch`/`_run_logs`, `_reh_job`, and `_reh_runs`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Return `0` on retry exhaustion in `_reh_job`, `_reh_runs`, or `_job_log_fetch`, or omit `: > "$3/rv/$2.err"` / `: > "$3/rj/$2.err"` | RED |
| 2 | Bypass or delete the retry loop (or alter attempt bound from 3) in `_job_log_fetch` or `_reh_runs` | RED |
| 3 | Append directly to `$TMPD/log.$id` in `_run_logs` without per-job staging, or omit `rm -f "$f"` / use `>> "$f"` in `_job_log_fetch` | RED |
| 4 | Delete or comment out `[[ "$raw" =~ [^[:space:]] ]]` (or re-introduce `${raw//[[:space:]]/}`) in any of `_api` (`post-flip` `jc_green`), `_api1` (`--record-arm 9311`), or `_reh_runs` | RED |
| 5 | Neuter the suite's own dispatch (`MIN_CASES` check or `eq`/`ok` counter) — verified by `scripts/guard-vacuity-floor.test.sh` and the instrument self-test | RED |
| 6 | Add a second transient failure on a second job/run after a first compliant job/run succeeds (must recover within budget and fail closed when that second job/run exhausts, across `_reh_job`, `_reh_runs`, and multi-job `_run_logs`) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "`_reh_job` makes ~900 parallel `gh api` job-log requests with zero retries, causing repeated `unverified (1 job log(s) are unreadable)` failures on transient GitHub HTTP 500s ... Add bounded retries with backoff (fail-closed to `.err` -> `unverified` if all attempts fail; zero sleep under JFP_TEST=1 so unit tests stay fast)." | Proposed Solution §1, §3, §4; FR-1, FR-5; `scripts/jump-flip-preflight.sh` | mapped |
| 2 | "`_reh_runs` makes ~1,285 parallel paginated run-jobs requests (`per_page=100` then `per_page=30` with zero backoff), hitting transient failures ... Add bounded retry/backoff while preserving `per_page=100` -> `per_page=30` fallback and fail-closed `.err`." | Proposed Solution §1, §5; FR-2, FR-5; `scripts/jump-flip-preflight.sh` | mapped |
| 3 | "`_api`, `_api1`, and `_reh_runs` check non-empty responses via `[[ -n \"${raw//[[:space:]]/}\" ]]`, which is O(N^2) in bash on multi-MB paginated JSON responses; replace with O(1) `[[ \"$raw\" =~ [^[:space:]] ]]` while keeping whitespace-only responses rejected (fail-closed)." | Proposed Solution §2; FR-3; `scripts/jump-flip-preflight.sh` | mapped |
| 4 | "Check `_run_logs` for single-shot job log fetch retry if appropriate." | Proposed Solution §3; FR-4; `scripts/jump-flip-preflight.sh` | mapped |
| 5 | "Add unit tests in `scripts/jump-flip-preflight.test.sh` (and raise MIN_CASES floor) verifying retry recovery on transient failures, fail-closed `unverified` when retries exhaust, and whitespace-only rejection." | Proposed Solution §6; FR-6; `scripts/jump-flip-preflight.test.sh` | mapped |
| 6 | "Scope constraint: implementation MUST touch ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (plus planning artifacts during plan/deepen); do NOT touch `apps/web-platform/infra/` or `.github/workflows/apply-web-platform-infra.yml` so J-b2 `zero_drift` infra-parity stays intact. Never use `Closes #12867` (use `Ref #12867`)." | Files to Edit; FR-7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/jump-flip-preflight.sh` (`JFP_RETRY_SLEEP` test seam + scoped `_reh_load()` exports) | "zero sleep under JFP_TEST=1 so unit tests stay fast" (ask 1) | asked |
| `scripts/jump-flip-preflight.sh` (`_job_log_fetch` + `_reh_job` delegation) | "Add bounded retries with backoff (fail-closed to `.err` -> `unverified` if all attempts fail; zero sleep under JFP_TEST=1 so unit tests stay fast)." (ask 1) and "Check `_run_logs` for single-shot job log fetch retry if appropriate." (ask 4) | asked |
| `scripts/jump-flip-preflight.sh` (`_reh_runs` bounded retry + `per_page` fallback) | "Add bounded retry/backoff while preserving `per_page=100` -> `per_page=30` fallback and fail-closed `.err`." (ask 2) | asked |
| `scripts/jump-flip-preflight.sh` (`_api`, `_api1`, `_reh_runs` regex non-empty check) | "replace with O(1) `[[ \"$raw\" =~ [^[:space:]] ]]` while keeping whitespace-only responses rejected (fail-closed)." (ask 3) | asked |
| `scripts/jump-flip-preflight.test.sh` (`$STUB/gh` transient failure tokens, `fxfail_seq`/`fxfail`, unit tests, raised `MIN_CASES`) | "Add unit tests in `scripts/jump-flip-preflight.test.sh` (and raise MIN_CASES floor) verifying retry recovery on transient failures, fail-closed `unverified` when retries exhaust, and whitespace-only rejection." (ask 5) | asked |
| Per-job temp-file staging in `_run_logs` (`$TMPD/log.$id.$jid.tmp`) + `^[0-9]+$` entry guards | — | inferred — justification: safety requirement preventing partial failed `gh api` attempts from duplicating `No changes.` / `SOLEUR_JUMP_REHEARSAL` lines in `$TMPD/log.$id` (falsely tripping `nc_n == 2` / `pass == 1`) and preventing malformed IDs from entering temp paths |
| Exact 8/29 `fixture-relative-assert` site preservation (`local d f="$3"` in `_job_log_fetch`; `assert_fixture_dir "$FX"` + direct `"$FX/api/$k.fail.$nn"` redirects in `fxfail_seq`) | — | inferred — justification: enforcement contract (`plugins/soleur/test/fixture-relative-assert.test.sh` enforces exact baseline equality) combined with ask 6's hard 2-file scope constraint |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 2 (`scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh`) | Estimated changed lines: ~160
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **FR-1 (`_reh_job` retry + fail-closed, `scripts/jump-flip-preflight.sh:_job_log_fetch,_reh_job`):** `_reh_job` delegates to `_job_log_fetch`, retrying transient `gh api` failures and 0-byte logs up to 3 total attempts with `1s / 2s` backoff, overwriting `> "$f"` on each attempt, cleaning up `"$f"` between attempts, and writing `<tmp>/rv/<id>.err` (yielding `unverified`) if all 3 attempts fail.
- [ ] **FR-2 (`_reh_runs` retry + `per_page` fallback + fail-closed, `scripts/jump-flip-preflight.sh:_reh_runs`):** `_reh_runs` wraps `for pp in 100 30` in 3 bounded rounds with `1s / 2s` backoff between rounds (0s between `per_page=100` and `per_page=30` within a round), cleans up `.tmp` on failure, and writes `<tmp>/rj/<id>.err` (yielding `unverified`) if all 3 rounds (6 calls) fail.
- [ ] **FR-3 (Fast non-empty check, `scripts/jump-flip-preflight.sh:_api,_api1,_reh_runs`):** All 3 occurrences of `${raw//[[:space:]]/}` are replaced with `[[ "$raw" =~ [^[:space:]] ]]`; `grep -c '//\[\[:space:\]\]/' scripts/jump-flip-preflight.sh` returns `0` and `grep -vE '^[[:space:]]*#' scripts/jump-flip-preflight.sh | grep -cF '[[ "$raw" =~ [^[:space:]] ]]'` returns `3`; empty and whitespace-only (`$' \t\n\r '`) responses are rejected fail-closed.
- [ ] **FR-4 (`_run_logs` retry + staging, `scripts/jump-flip-preflight.sh:_job_log_fetch,_run_logs`):** `_run_logs` validates `$1` (`^[0-9]+$`), fetches each concluded job log via `_job_log_fetch` (validating `$2` `^[0-9]+$`, 3 attempts, `1s / 2s` backoff, non-empty check) into a per-job staging file `$TMPD/log.$id.$jid.tmp`, appends to `$TMPD/log.$id` only on success, and cleans up `$part` and `$TMPD/log.$id` + returns `1` on exhaustion.
- [ ] **FR-5 (Single `JFP_TEST=1` zero-sleep seam + scoped exports, `scripts/jump-flip-preflight.sh:JFP_RETRY_SLEEP,_reh_load`):** `JFP_RETRY_SLEEP=1` defaults outside `JFP_TEST=1`, overrides to `0` inside the single existing `if [[ "${JFP_TEST:-}" == 1 ]]` block (`:114-118`), and is exported strictly inside the two `_reh_load()` `xargs` worker subshells (`:500, :504`) alongside `_reh_runs` and `_job_log_fetch _reh_job` (no global `export -f` or global `export JFP_RETRY_SLEEP`); `grep -c 'JFP_TEST:-' scripts/jump-flip-preflight.sh` remains `1`.
- [ ] **FR-6 (Unit tests & guards, `scripts/jump-flip-preflight.test.sh`):** New unit tests cover retry recovery, retry exhaustion fail-closed (`unverified`), `_run_logs` partial-write + `empty` isolation and multi-job exhaustion, and discriminating whitespace-only rejection across `_api`/`_api1`/`_reh_runs`; `MIN_CASES` is raised above `556` to the measured green assertion count; `bash scripts/jump-flip-preflight.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py`, `python3 scripts/lint-trap-tempfile-ownership.py scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`, and `shellcheck -S warning scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh` all exit `0`.
- [ ] **FR-7 (Scope constraint & issue ref):** Implementation commits touch ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (plus planning artifacts under `knowledge-base/project/{plans,specs}/`), never touching `apps/web-platform/infra/`, `.github/workflows/apply-web-platform-infra.yml`, `plugins/soleur/test/fixture-relative-assert.baseline.txt`, or `scripts/suite-durations.tsv`; commit/PR references use `Ref #12867` and never `Closes #12867`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal reliability and performance bugfix to an existing read-only engineering preflight CLI (`scripts/jump-flip-preflight.sh`) and its unit suite. Product/UX Gate: NONE (no UI surface touched).

## Test Scenarios

All scenarios below run at the `unit` pyramid layer inside `scripts/jump-flip-preflight.test.sh` (under `JFP_TEST=1` with `$STUB/gh`). Because `xargs -P 8` interleaves calls across distinct run/job IDs in `$FX/calls`, every per-run or per-job call-count / sequence assertion filters `$FX/calls` with `grep -F` on that specific path first. Each scenario targets the lightest act exercising its code path (only Scenario 7 runs `jb2-merge`).

### Acceptance Tests (RED phase targets)

1. **`unit` — `_reh_job` transient HTTP 500 recovery (1 failure then 200 OK, `jb1-merge`):**
   - Given a `jb1-merge` standard rehearsal window where job `50003` log fails once (`fxfail "$A/jobs/50003/logs" 1`) and returns its valid PASS log on attempt 2,
   - When `act_run jb1-merge` runs,
   - Then `base_check`, `weekdays`, and `outage_episode` all read `ok`, verdict is `GO` (`rc=0`), and `grep -cF "jobs/50003/logs" "$FX/calls"` equals `2`.
2. **`unit` — `_reh_job` recovery on 2 mixed transient failures (`1`, `empty` -> succeeds on attempt 3, `jb1-merge`):**
   - Given job `50003` is seeded via `fxfail_seq "$A/jobs/50003/logs" 1 empty` and succeeds on attempt 3,
   - When `act_run jb1-merge` runs,
   - Then `base_check` reads `ok` and `grep -cF "jobs/50003/logs" "$FX/calls"` equals `3`.
3. **`unit` — `_reh_job` exhaustion fails closed to `unverified` (`jb1-merge`):**
   - Given job `50003` fails 3 times (`fxfail "$A/jobs/50003/logs" 3`),
   - When `act_run jb1-merge` runs,
   - Then `base_check`, `weekdays`, and `outage_episode` all read `unverified` (`STOP`, `rc=1`), `grep -q '1 job log(s) are unreadable' <<< "$(evid base_check)"` succeeds (killing Mutation 1b), and `grep -cF "jobs/50003/logs" "$FX/calls"` equals `3`.
4. **`unit` — `_reh_runs` transient failure recovery across rounds (preserving `per_page=100` -> `per_page=30`, `jb1-merge`):**
   - Given `jb1-merge` where run `1001` has `per_page=100` fail once (`fxfail "$A/runs/1001/jobs?filter=all&per_page=100" 1`) and `per_page=30` absent on round 1, then `per_page=100` succeeds on round 2,
   - When `act_run jb1-merge` runs,
   - Then `base_check`, `weekdays`, and `outage_episode` all read `ok`, and filtering `$FX/calls` for `runs/1001/jobs?` yields the exact 3-line sequence: `per_page=100`, `per_page=30`, `per_page=100`.
5. **`unit` — `_reh_runs` recovery on round 3 `per_page=30` on a non-first run (`1004`, `jb1-merge`):**
   - Given `jb1-merge` where non-first run `1004` copies its valid body to `per_page=30`, sets `fxrc` on `per_page=100` (fails all 3 rounds), and seeds `fxfail` with count `2` on `per_page=30`,
   - When `act_run jb1-merge` runs,
   - Then `base_check` reads `ok`, `grep -cF "runs/1004/jobs?filter=all&per_page=100" "$FX/calls"` equals `3`, and `grep -cF "runs/1004/jobs?filter=all&per_page=30" "$FX/calls"` equals `3` (also proving Mutation #6 for `_reh_runs`).
6. **`unit` — `_reh_runs` exhaustion fails closed to `unverified` (`jb1-merge`):**
   - Given `jb1-merge` where run `1001` fails on both `per_page=100` and `per_page=30` (`fxrc` on both),
   - When `act_run jb1-merge` runs,
   - Then `base_check` reads `unverified` (`STOP`, `rc=1`), `grep -q 'the jobs of 1 run(s) are unreadable' <<< "$(evid base_check)"` succeeds, and `$FX/calls` records `3` calls each to `runs/1001/jobs?filter=all&per_page=100` and `per_page=30`.
7. **`unit` — `_run_logs` transient recovery + `partial:` & `empty` staging isolation on multi-job `zero_drift` (`jb2-merge`):**
   - Given `jb2-merge` calling `m_zd_setup_manual_rerun` and overriding `apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20` with `run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch` (2-job run: `7099` + `7010`), where `jobs/7010/logs` is seeded with `fxfail_seq "$A/jobs/7010/logs" "partial:2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration." empty`,
   - When `act_run jb2-merge` runs,
   - Then `zero_drift` reads `ok` (proving `nc_n == 2` — both the partial line on attempt 1 and the 0-byte empty body on attempt 2 were discarded cleanly rather than concatenated into `nc_n == 3` or accepted stale as `nc_n == 1`), `grep -cF "jobs/7099/logs" "$FX/calls"` equals `1`, and `grep -cF "jobs/7010/logs" "$FX/calls"` equals `3`.
8. **`unit` — `_run_logs` exhaustion and 0-byte log fail closed to `unverified` (single-job & multi-job, `jb1-dispatch`):**
   - Given `jb1-dispatch` (`post_merge_push_apply`, run `9101`, zero `_reh_load`): (a) `jobs/7101/logs` fails 3 times (`fxfail ... 3`), (b) `jobs/7101/logs` returns 0-byte `empty` 3 times (`fxfail ... 3 empty`), and (c) multi-job override on `runs/9101/jobs?filter=latest&per_page=100` (`7100` ok on attempt 1 + `7101` fails 3 times via `fxfail ... 3`),
   - When `act_run jb1-dispatch` runs for each case,
   - Then `post_merge_push_apply` reads `unverified` (`STOP`, `rc=1`), `grep -cF "jobs/7101/logs" "$FX/calls"` equals `3` (and `jobs/7100/logs` equals `1` in case (c)).
9. **`unit` — Discriminating whitespace-only response (`$' \t\n\r '`) rejection fail-closed in `_api`, `_api1`, and `_reh_runs`:**
   - Given `$' \t\n\r '` returned for:
     - (a) `_api` via `_sets_web1` (`repos/$R/pulls/601/files?per_page=100` on `post-flip`, zero `_reh_load` -> `jc_green` MUST read `unverified`, NOT `bad`; deleting `_api`'s whitespace check flips `jc_green` to `bad`),
     - (b) `_api1`: (i) `apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20` on `later-act` (zero `_reh_load` -> `r12_tunnel_write` reads `unverified`), AND (ii) `fresh jb2-merge; fx "$A/runs/9311" $' \t\n\r '; run_sut --record-arm 9311` (20 ms, zero `_reh_load` -> `RC=1` and `grep -q 'arm run=9311 unreadable' "$FX/err"` — genuinely discriminates `_api1`'s check because deleting it lets `jq` exit 0 and changes stderr to `is not a first-attempt jump-dial-probe dispatch on main`),
     - (c) `_reh_runs` (`runs/1003/jobs?filter=all&per_page=100` and `per_page=30` on `jb1-merge` -> `base_check` reads `unverified`),
   - When executed for each case,
   - Then each fails closed as expected, and static assertions confirm `grep -c '//\[\[:space:\]\]/' "$SUT" == 0` AND `grep -vE '^[[:space:]]*#' "$SUT" | grep -cF '[[ "$raw" =~ [^[:space:]] ]]' == 3`.
10. **`unit` — Second-member transient recovery / exhaustion (`_reh_job`, `jb1-merge`):**
    - Given `jb1-merge` where job `50001` succeeds on attempt 1 while a second job `50004` fails transiently once (`fxfail ... 1` -> `ok`, `50001==1` & `50004==2`) or exhausts 3 attempts (`fxfail ... 3` -> `unverified`, `50001==1` & `50004==3`),
    - When `act_run jb1-merge` runs,
    - Then the retry loop and `.err` check quantify over every job, not only the first.

### Regression & Guard Verification Commands

```bash
bash scripts/jump-flip-preflight.test.sh
bash scripts/guard-vacuity-floor.test.sh
bash plugins/soleur/test/fixture-relative-assert.test.sh
bash .claude/hooks/grep-q-pipe-guard.test.sh
python3 scripts/lint-shell-trace-credential-refusal.py
python3 scripts/lint-trap-tempfile-ownership.py scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh
shellcheck -S warning scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh
```

## Success Metrics

- Zero transient-500 false `unverified` stops when a single GitHub API job-log or run-jobs read fails 1–2 times and recovers on retry.
- Multi-MB paginated JSON non-empty checks complete in <50 ms instead of multi-minute O(N^2) bash stalls.
- All 7 verification suites/lints above pass with exit 0 and `git diff --name-only` limited strictly to `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (plus planning artifacts).

## Dependencies & Risks

- **Risk 1 (`fixture-relative-assert.test.sh` exact 8/29 equality):** Adding or removing any scanner-counted redirect in either file breaks CI because we cannot edit `fixture-relative-assert.baseline.txt` under Scope Constraint #6. **Mitigation:** Bind `local d f="$3"` + `> "$f"` in `_job_log_fetch` (1 site, replacing `_reh_job:456` 1-for-1), keep `: > "$TMPD/log.$id"` + `>> "$TMPD/log.$id"` in `_run_logs`, and guard `fxfail_seq` with `assert_fixture_dir "$FX"` + direct `"$FX/api/$k.fail.$nn"` redirects; run `bash plugins/soleur/test/fixture-relative-assert.test.sh` locally before shipping.
- **Risk 2 (`JFP_TEST:-` single-occurrence pin):** Adding a second `JFP_TEST:-` reference breaks `scripts/jump-flip-preflight.test.sh:975`. **Mitigation:** Set `JFP_RETRY_SLEEP=0` inside the single existing `JFP_TEST:-` block (`:114-118`) and scope exports to `_reh_load()` subshells.
- **Risk 3 (PR #14115 parallel merge):** PR #14115 also touches `scripts/jump-flip-preflight.sh` (`it_zero_drift`) and `scripts/jump-flip-preflight.test.sh` (`MIN_CASES`). **Mitigation:** Edits in `scripts/jump-flip-preflight.sh` are completely disjoint; if PR #14115 merges first, rebase updates `MIN_CASES` cleanly.
- **Risk 4 (Stub race / `guard-vacuity-floor` interaction in `.test.sh`):** Non-atomic counters, self-matching `.used` globs, or `if` comparisons on incremented loop counters could break parallel tests or `guard-vacuity-floor.test.sh`. **Mitigation:** Zero-pad `.fail.01`..`.fail.99`, rename outside `.fail.` (`"$f.used.$$.${_ff##*.}"`), and use `[[ "$n" -gt 99 ]] &&` (no `if` on incremented vars).
- **Risk 5 (Mid-flight rate-limit / outage amplification):** Blind `1s / 2s` retries on HTTP 403/429 amplify a systemic mid-flight outage up to 3× (`_reh_job`) / 6× (`_reh_runs`). **Mitigation:** Tightened schedule from `1 2 4 0` to `1 2 0` (cuts worst-case sleep 57% and calls 25%); pre-flight auth/total outages still fail fast in `_reh_load`'s single-shot day loop (`:485-496`).

## References & Research

- Target script: `scripts/jump-flip-preflight.sh` (`_api:278`, `_api1:284`, `_run_logs:320`, `_reh_job:454`, `_reh_runs:464`)
- Target test suite: `scripts/jump-flip-preflight.test.sh` (`$STUB/gh:45-80`, `JFP_TEST` guard `:975`, `MIN_CASES:1792`)
- Related issue: Ref #12867
- Related PRs: #13763 (initial preflight), #14121 (`per_page=30` fallback + `manual-rerun` `zero_drift`), #14115 (disjoint `it_zero_drift` exclude), #13944 (standby emergency revert of #13763)
- Precedent bash retries: `plugins/soleur/scripts/sync-pr-behind.sh:310-330,399-410`, `scripts/prod-version-drift-check.sh:295-302`, `scripts/zot-inventory.sh:320-329`, `scripts/ci-kb-archive-gate.sh:118-134`, `apps/web-platform/infra/ci-deploy.sh:3039-3085`
- Precedent `[^[:space:]]` regex checks: `scripts/verify-ruleset-required-checks.sh:65`, `scripts/merge-queue-jump.sh:65`, `scripts/infra-drift-autoclose.sh:118,130`
- Institutional learnings: `knowledge-base/project/learnings/2026-10-18-the-fix-for-the-gated-thing-changed-the-environment-the-gate-measures.md`, `knowledge-base/project/learnings/best-practices/2026-07-18-deploy-script-tests-at-budget-timeout-and-infra-pr-ci-gotchas.md`, `knowledge-base/project/learnings/2026-12-10-a-preflight-that-reads-tokens-from-logs-must-anchor-them-and-a-scan-receipt-must-come-from-a-fresh-root.md`
