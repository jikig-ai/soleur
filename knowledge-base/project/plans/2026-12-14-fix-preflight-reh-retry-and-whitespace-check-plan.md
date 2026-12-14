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

## Overview

Fix transient GitHub API HTTP 500 flakiness and an O(N^2) bash whitespace-strip stall in `scripts/jump-flip-preflight.sh` (Ref #12867). Specifically: add bounded retries with exponential backoff (`1s / 2s / 4s`, zero sleep under `JFP_TEST=1`) to `_reh_job`, `_reh_runs` (preserving `per_page=100` -> `per_page=30` fallback), and `_run_logs` (sharing one exported `_job_log_fetch` helper with per-job temp-file staging in `_run_logs` to prevent partial-write log corruption); replace `[[ -n "${raw//[[:space:]]/}" ]]` in `_api`, `_api1`, and `_reh_runs` with `[[ "$raw" =~ [^[:space:]] ]]`; and add unit tests in `scripts/jump-flip-preflight.test.sh` with a raised `MIN_CASES` floor. Implementation touches ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` so J-b2 `zero_drift` infra-parity remains intact. Never use `Closes #12867` (use `Ref #12867`).

## Stack Skills

- `soleur:typescript-node` (repo-wide `package.json`/`tsconfig.json`; bash-only scope — does not govern `scripts/*.sh`)
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform`; bash-only scope outside `apps/web-platform`)

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#12867`**: `OPEN` (`"infra: web-1 retirement step 3 — move the ssh jump, registry, tunnel connector and CI key to the bastion"`), `closedByPullRequestsReferences: []`. Never use `Closes #12867`; use `Ref #12867`.
- **Collision pre-check** (`plugins/soleur/scripts/collision-precheck.sh 12867`): 5 open PRs reference `#12867`, zero conflicting overlap:
  - `#14133` (`feat-one-shot-12867-preflight-reh-retry`): this branch's own WIP PR.
  - `#14049` (`feat-12867-jump-c-drain`), `#13944` (`revert-12867-jump-b-flip`), `#14048` (`feat-12867-jump-b2-flip`): do not touch `scripts/jump-flip-preflight.sh` or `.test.sh`.
  - `#14115` (`feat-12867-ci-ssh-key-target`): adds one `:(exclude)apps/web-platform/infra/ci-ssh-key-root` line inside `it_zero_drift()` in `scripts/jump-flip-preflight.sh` and appends a `zero_drift parity` block at the tail of `scripts/jump-flip-preflight.test.sh` — completely disjoint from `_api`/`_api1`/`_run_logs`/`_reh_job`/`_reh_runs`.
- **Origin/main symbols confirmed** (`git grep` on `origin/main`): `_api` (`scripts/jump-flip-preflight.sh:278`), `_api1` (`:284`), `_run_logs` (`:320`), `_reh_job` (`:454`), `_reh_runs` (`:464`). All three `${raw//[[:space:]]/}` sites exist at lines 281, 287, and 467 (zero other occurrences). `MIN_CASES=556` confirmed at `scripts/jump-flip-preflight.test.sh:1792`.
- **ADR corpus**: `ADR-188`, `ADR-289`, and `ADR-327` contain no rejected alternative conflicting with bounded bash retries or `=~ [^[:space:]]`.
- **Prior PR `#14121`** (`e0f66ed7e3`): introduced `per_page=100` -> `per_page=30` fallback in `_jobs` and `_reh_runs` (CTO Fork-1) and `manual-rerun` support in `it_zero_drift` (CTO Fork-2).

### Property List & Cut List (Phase 0.6b)

**Property List:**
1. **P1 (`_reh_job` resilience + fail-closed):** Transient GitHub API HTTP 500 or 0-byte log failures on `_reh_job` recover automatically within bounded attempts and backoff, and still write `<tmp>/rv/<id>.err` (`unverified`) when all attempts exhaust.
2. **P2 (`_reh_runs` resilience + `per_page` fallback + fail-closed):** Transient GitHub API failures on `_reh_runs` recover automatically within bounded rounds and backoff while preserving immediate `per_page=100` -> `per_page=30` fallback on every round and failing closed to `<tmp>/rj/<id>.err` (`unverified`) when all rounds exhaust.
3. **P3 (Fast test execution under `JFP_TEST=1`):** Retry backoff sleeps 0 seconds when `JFP_TEST=1` while exercising the real retry loop and preserving `grep -c 'JFP_TEST:-' "$SUT" == 1` (`scripts/jump-flip-preflight.test.sh:975`).
4. **P4 (Fast non-empty response validation):** `_api`, `_api1`, and `_reh_runs` reject empty and whitespace-only responses fail-closed via `[[ "$raw" =~ [^[:space:]] ]]` without O(N^2) bash string-strip stalls on multi-MB JSON.
5. **P5 (`_run_logs` resilience + partial-write isolation):** Single-shot job-log fetches in `_run_logs` retry transient GitHub API failures into a per-job staging file before appending to `$TMPD/log.$id`, preventing duplicate/corrupted verdict lines on multi-job runs (`_arm_derive`, `it_zero_drift`) and failing closed on exhaustion.
6. **P6 (Scope & guard preservation):** Implementation edits ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (preserving J-b2 `zero_drift` infra-parity, `fixture-relative-assert.baseline.txt` exact 8/29 site counts, `guard-vacuity-floor.test.sh`, `#7797` xtrace refusal, and `shellcheck -S warning`).

**Cut List:**
- Global retries inside `_api`/`_api1` -> P1/P2/P5 already cover the observed flaking sites (`_reh_job`, `_reh_runs`, `_run_logs`); global `_api` retries risk multiplicative attempts across `_jobs` (`per_page=100 -> 30`) and `_reh_runs` (`2026-04-13-github-api-fetch-retry-undici-error-codes.md`).
- Retries on `_live_load:789` and `it_r11_lock_row:1490` -> not requested in asks 1-4; low call volume (1-2 calls vs ~900 in `_reh_job` and 5 callers of `_run_logs`); excluded to avoid scope creep.
- External helper file or editing `plugins/soleur/test/fixture-relative-assert.baseline.txt` -> violates scope constraint #6 ("MUST touch ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh`").
- Random jitter via `python3`/`awk` inside tight retry loops -> unnecessary subprocess overhead under `PAR=8`; fixed short exponential backoff (`1s, 2s, 4s`) suffices.

### Value-Proposition Measurement (Phase 0.6c)

Measured live on this host (`GNU bash, version 5.3.20(1)-release (x86_64-pc-linux-gnu)`):
- Baseline (`[[ -n "${raw//[[:space:]]/}" ]]` on 160,008-byte JSON): **12,011 ms** (~470 s extrapolated quadratically at 1 MB).
- Replacement (`export LC_ALL=C; [[ "$raw" =~ [^[:space:]] ]]` on 1,000,008-byte JSON): **39 ms** (non-empty) and **41 ms** (1 MB whitespace-only) — **>10,000x speedup** at 1 MB.

### Relevant Code Paths & Repo Guard Constraints

- **Subshell inheritance (`scripts/jump-flip-preflight.sh:111,477,500,504`):** `_reh_runs` and `_reh_job` execute inside `xargs -P "$PAR" -I{} bash -c '...'`. They inherit `LC_ALL=C` (`export LC_ALL=C`, `:111`), caller env vars, and `export -f` functions ONLY (`_job_log_fetch`, `_reh_job`, `_reh_runs`). They do NOT inherit `set -uo pipefail`, `shopt -s extglob`, or unexported globals. Both `JFP_RETRY_SLEEP` and `_job_log_fetch` MUST be exported (`export JFP_RETRY_SLEEP`, `export -f _job_log_fetch _reh_job _reh_runs`).
- **Single `JFP_TEST:-` seam invariant (`scripts/jump-flip-preflight.test.sh:975`):** Asserts `[[ "$(grep -c 'JFP_TEST:-' "$SUT")" == 1 ]]`. Therefore set `JFP_RETRY_SLEEP=1` before line 115, override `JFP_RETRY_SLEEP=0` inside the single existing `if [[ "${JFP_TEST:-}" == 1 ]]; then ... fi` block (`:115-118`), and `export JFP_RETRY_SLEEP`. Never add a second `JFP_TEST:-` reference anywhere in `scripts/jump-flip-preflight.sh`.
- **`fixture-relative-assert.test.sh` exact baseline ratchet (`plugins/soleur/test/fixture-relative-assert.baseline.txt:565-566`):** Enforces EXACT equality (both rise AND fall fail!) at **8 sites** in `scripts/jump-flip-preflight.sh` (`:310, 323, 326, 334, 456, 483, 493, 502`) and **29 sites** in `scripts/jump-flip-preflight.test.sh`. Binding `local d f="$3"` in `_job_log_fetch` and redirecting `> "$f"` produces **1 scanner site** (`root=other`), replacing `_reh_job:456`'s `> "$f"` **1-for-1** when `_reh_job` delegates to `_job_log_fetch "$1" "$2" "$f"` — keeping `scripts/jump-flip-preflight.sh` at **exact 8 sites** with zero retry-loop duplication. In `scripts/jump-flip-preflight.test.sh`, calling `assert_fixture_dir "$FX"` and redirecting directly to `"$FX/api/..."` (no intermediate path alias) in new helpers preserves **exact 29 sites** — zero edits needed to `fixture-relative-assert.baseline.txt`.
- **`guard-vacuity-floor.test.sh` (`scripts/jump-flip-preflight.test.sh:1792-1799`):** Keep `MIN_CASES=<N>` as a literal integer on the line immediately above the multi-line `if [[ "$cases" -lt "$MIN_CASES" ]]; then ... fi`, set from a measured green run; avoid heredoc-like `<<TAG` strings in comments/patterns.
- **Other repo guards:** `.claude/hooks/grep-q-pipe-guard.test.sh` (no `producer | grep -q`), `scripts/lint-shell-trace-credential-refusal.py` (`#7797` block at `:102-109` untouched), `shellcheck -S warning` (0 warnings), `scripts/lint-trap-tempfile-ownership.py` (all temp files under `$TMPD`/`$WORK`, no new traps), `apps/web-platform/infra/web-hosts-generic.test.sh` (do not add literal `10.0.1.10` or `web-1` strings in new code/tests).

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

### 1. Exported Zero-Sleep Test Seam (`scripts/jump-flip-preflight.sh:100,114-120`)

Initialize `JFP_RETRY_SLEEP=1` unconditionally before the single `if [[ "${JFP_TEST:-}" == 1 ]]; then ... fi` block, set `JFP_RETRY_SLEEP=0` inside that block, and `export JFP_RETRY_SLEEP`. Update line 100's `# TEST SEAM` comment to document zero-sleep retry backoff under `JFP_TEST=1`.

- Preserves `grep -c 'JFP_TEST:-' "$SUT" == 1` (`scripts/jump-flip-preflight.test.sh:975`).
- In production (`JFP_TEST != 1`), ambient `JFP_RETRY_SLEEP` env vars cannot disable backoff.
- In tests (`JFP_TEST=1`), exported `JFP_RETRY_SLEEP=0` propagates into `xargs -P "$PAR" -I{} bash -c ...` workers so `_reh_job`, `_reh_runs`, and `_run_logs` execute the real retry loops with zero sleep.

```bash
PINNED_NOW=""
JFP_RETRY_SLEEP=1
if [[ "${JFP_TEST:-}" == 1 ]]; then
  [[ -n "${JFP_ROOT:-}" ]] && ROOT="$JFP_ROOT"
  [[ "${JFP_NOW:-}" =~ ^[0-9]{1,12}$ ]] && PINNED_NOW="$JFP_NOW"
  JFP_RETRY_SLEEP=0
fi
export JFP_RETRY_SLEEP
```

### 2. Fast Non-Empty Check in `_api`, `_api1`, and `_reh_runs` (`scripts/jump-flip-preflight.sh:281, 287, 467`)

Replace all three occurrences of `[[ -n "${raw//[[:space:]]/}" ]]` with `[[ "$raw" =~ [^[:space:]] ]]`:

- `_api` (`scripts/jump-flip-preflight.sh:281`): `[[ "$raw" =~ [^[:space:]] ]] || return 1`
- `_api1` (`scripts/jump-flip-preflight.sh:287`): `[[ "$raw" =~ [^[:space:]] ]] || return 1`
- `_reh_runs` (`scripts/jump-flip-preflight.sh:467`): `&& [[ "$raw" =~ [^[:space:]] ]]`

Because `export LC_ALL=C` is set at line 111 (inherited by `xargs` workers), `[:space:]` is deterministic ASCII `[ \t\n\r\f\v]`, rejecting empty strings and whitespace-only strings (`" "`, `$'\t\n\r '`) fail-closed while scanning 1 MB JSON in ~39 ms.

### 3. Shared Exported `_job_log_fetch` Helper + Staged `_run_logs` (`scripts/jump-flip-preflight.sh:320-329`)

Add one single-source-of-truth helper `_job_log_fetch <repo> <job id> <dest file>` (4 attempts total, `1s / 2s / 4s` backoff, binding `local d f="$3"` and truncating `> "$f"` per attempt, succeeding iff `gh api` exits 0 AND `[[ -s "$f" ]]`) and export it alongside `_reh_job` and `_reh_runs` (`export -f _job_log_fetch _reh_job _reh_runs`).

In `_run_logs`, stage each job's log into `$TMPD/log.$id.$jid.tmp` via `_job_log_fetch` before appending `cat "$part" >> "$TMPD/log.$id"`:

```bash
_job_log_fetch() { # <repo> <job id> <dest file>: bounded retry (4 attempts, 1s/2s/4s backoff); non-zero if unreadable or empty
  local d f="$3"
  for d in 1 2 4 0; do
    if gh api --allow-escape-sequences "repos/$1/actions/jobs/$2/logs" > "$f" 2> /dev/null && [[ -s "$f" ]]; then
      return 0
    fi
    rm -f "$f"
    if [[ "$d" != 0 && "${JFP_RETRY_SLEEP:-1}" != 0 ]]; then sleep "$d"; fi
  done
  return 1
}
_run_logs() { # <run id>: the logs of its concluded jobs, concatenated, in $TMPD/log.<id>; non-zero when any is unreadable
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

### 4. Bounded Retry in `_reh_job` via `_job_log_fetch` (`scripts/jump-flip-preflight.sh:454-463,477`)

Delegate `_reh_job`'s log fetch to `_job_log_fetch "$1" "$2" "$f"` (replacing `_reh_job:456`'s `> "$f"` 1-for-1 in `fixture-scan.py --rule relative`, keeping `scripts/jump-flip-preflight.sh` at exact 8 sites with zero duplicated retry loop) and fail closed to `"$3/rv/$2.err"` when all 4 attempts fail:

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

Export line (`scripts/jump-flip-preflight.sh:477`):
```bash
export -f _job_log_fetch _reh_job _reh_runs
```

### 5. Bounded Retry with Backoff + `per_page` Fallback in `_reh_runs` (`scripts/jump-flip-preflight.sh:464-476`)

Wrap `for pp in 100 30` in a 4-round outer backoff loop (`for d in 1 2 4 0`), sleeping between rounds (0s between `pp=100` and `pp=30` within a round so permanent `pp=100` failures per PR #14121 still fall back immediately to `pp=30`), using `[[ "$raw" =~ [^[:space:]] ]]`, and failing closed to `"$3/rj/$2.err"` if all rounds exhaust:

```bash
_reh_runs() { # <repo> <run id> <tmp>: the run's concluded rehearsal jobs (4 rounds 1s/2s/4s, per_page 100->30) -> <tmp>/rj/<id>, or <id>.err
  local d pp raw
  for d in 1 2 4 0; do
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

1. Extend `$STUB/gh` (inside `<<'STUB'` at `:45-80`) with race-free, zero-padded per-attempt transient failure tokens (`"$f".fail.[0-9][0-9]`) claimed by atomic `mv` **outside** the `.fail.` glob (`_used="$f.used.$$.${_ff##*.}"`):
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
2. Add helpers `fxfail <path> <count> [token]` and `fxfail_seq <path> <tok1> [tok2 ...]` (both calling `assert_fixture_dir "$FX"` and redirecting directly to `"$FX/api/$(key "$1").fail.$(printf '%02d' "$n")"` without an intermediate path alias so `fixture-relative-assert.test.sh` stays at exact 29 sites). `fxfail_seq` finds the next free `01..99` index so repeated calls append FIFO.
3. Add unit tests covering:
   - `_reh_job` transient failure recovery (1 failure -> succeeds on attempt 2; 3 mixed failures `1 empty 1` -> succeeds on attempt 4) and exhaustion (4 failures -> `.err` -> `unverified` / `STOP`), asserting exact per-job call counts in `$FX/calls`.
   - `_reh_runs` transient failure recovery across rounds (round 1 `per_page=100` + `per_page=30` fail -> round 2 `per_page=100` succeeds; round 4 recovery when `per_page=100` fails permanently via `fxrc` and `per_page=30` fails 3 rounds via `fxfail ... 3` -> succeeds on round 4 `per_page=30`), asserting per-run filtered call sequences in `$FX/calls`, plus exhaustion (4 rounds failing both `100` and `30` -> `.err` -> `unverified`).
   - `_run_logs` transient recovery with `partial:` stdout before exit 1 on a multi-job `zero_drift` manual-rerun `9010` (`7099` + `7010`, overriding `apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20` with `run_obj 9010 ... 5a5a ... workflow_dispatch`) proving partial `No changes.` output is discarded (`nc_n == 2` -> `ok`), plus single-job and multi-job exhaustion / 0-byte fail-closed (`unverified`).
   - Whitespace-only response rejection (`$' \t\n\r '`) fail-closed across ALL THREE call sites:
     - `_api` via `_sets_web1` (`repos/$R/pulls/601/files?per_page=100` on `jb2-merge` -> `rc3` MUST read `unverified`, not `bad`, because `jq`'s `all(.[]; type == "array")` is vacuously true on `[]` — genuinely discriminating Mutation #4!),
     - `_api1` via `it_b_pre_1` (`apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20` -> `b_pre_1` `unverified`),
     - `_reh_runs` (`runs/1003/jobs?filter=all&per_page=100` + `per_page=30` -> `base_check` `unverified`),
     - plus static assertions that `grep -c '//\[\[:space:\]\]/' "$SUT" == 0` AND `[[ "$raw" =~ [^[:space:]] ]]` appears 3 times in `$SUT`.
   - Second-member recovery and exhaustion (job `50001` succeeds on attempt 1 while job `50004` recovers on retry or exhausts to `unverified`).
4. Measure exact green assertion count and raise `MIN_CASES` in `scripts/jump-flip-preflight.test.sh:1792` from `556` to the new measured floor.

## Files to Edit

- `scripts/jump-flip-preflight.sh` — exported `JFP_RETRY_SLEEP` test seam (inside single `JFP_TEST:-` block + `# TEST SEAM` comment), `[[ "$raw" =~ [^[:space:]] ]]` in `_api`/`_api1`/`_reh_runs`, shared exported `_job_log_fetch` helper, per-job staging in `_run_logs`, `_reh_job` delegation to `_job_log_fetch`, and 4-round bounded retry with `per_page=100 -> 30` fallback in `_reh_runs`.
- `scripts/jump-flip-preflight.test.sh` — atomic `$f.fail.[0-9][0-9]` -> `$f.used.$$.<nn>` transient failure support in `$STUB/gh`, `fxfail`/`fxfail_seq` helpers (guarded with `assert_fixture_dir "$FX"` and direct `$FX/api/...` redirects), retry recovery / exhaustion / partial-write / discriminating whitespace-only unit tests, and raised `MIN_CASES` floor.

**Files explicitly NOT touched (Scope Constraint #6):** `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `plugins/soleur/test/fixture-relative-assert.baseline.txt`.

## Open Code-Review Overlap

None (`gh issue list --label code-review --state open --limit 200` returned 0 issues referencing `scripts/jump-flip-preflight.sh` or `scripts/jump-flip-preflight.test.sh`).

## Technical Considerations

- **Architecture impacts:** None — localized reliability and performance bugfix inside an existing read-only preflight CLI. No new external dependencies, workflows, or infra changes.
- **Performance implications:**
  - Whitespace check: `[[ "$raw" =~ [^[:space:]] ]]` under `LC_ALL=C` replaces O(N^2) `${raw//[[:space:]]/}` (>10,000x faster at 1 MB: 39 ms vs ~470 s projected).
  - Backoff budget: 0s added to healthy calls; 0s added to permanent `pp=100` -> `pp=30` fallback; 1s recovery on single transient HTTP 500; bounded 7s max sleep per persistently failing item; 0s sleep under `JFP_TEST=1`. Under `PAR=8`, pre-flight auth/total outages still fail fast in `_reh_load`'s single-shot day-loop `_api` (`:485-496`), while a *mid-flight* systemic `/jobs` or `/logs` outage across all ~1,285 runs / ~900 jobs has an upper bound of ~18.7 min / ~13.1 min of retry sleep (accepted to keep worker error-counting intact without unrequested short-circuit machinery).
- **Security considerations:**
  - Fail-closed invariant preserved: exhausted retries and whitespace-only / 0-byte responses always yield `unverified` (`STOP`, exit 1), never `ok` (`GO`).
  - `#7797` xtrace credential refusal (`scripts/jump-flip-preflight.sh:102-109`) untouched.
  - `JFP_RETRY_SLEEP` is initialized unconditionally to `1` outside `JFP_TEST=1`, preventing untrusted env injection in production.
  - No `eval`, no new traps, no credential logging, all temp files confined under `$TMPD`.
- **NFR impacts:** Improves preflight availability/reliability against transient GitHub API 5xx errors and eliminates CPU stall on large paginated JSON responses.

## User-Brand Impact

- **If this lands broken, the user experiences:** False `GO` on an unreadable rehearsal window or jump-flip preflight check (if retry logic accidentally turned exhausted failures or whitespace-only responses into `ok`), or blocked J-b2/J-c flip progression from false `STOP` (`unverified`) or an O(N^2) hang; internal operator tooling only (no end-user web surface touched).
- **If this leaks, the user's workflow is exposed via:** No credential or user-data exposure vector introduced — `scripts/jump-flip-preflight.sh` is read-only, retains `#7797` xtrace refusal (`exit 78`), writes no credentials to temp files or stdout, and modifies only `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh`.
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
| 1 | Return `0` on retry exhaustion in `_reh_job`, `_reh_runs`, or `_job_log_fetch` instead of writing `.err` / returning `1` | RED |
| 2 | Bypass or delete the retry loop in `_job_log_fetch` or `_reh_runs` (single-shot read) | RED |
| 3 | Append directly to `$TMPD/log.$id` in `_run_logs` without per-job staging so a failed `partial:` attempt leaves duplicate lines | RED |
| 4 | Delete `[[ "$raw" =~ [^[:space:]] ]]` (or re-introduce `${raw//[[:space:]]/}`) in any of `_api` (`_sets_web1` -> `rc3`), `_api1`, or `_reh_runs` | RED |
| 5 | Neuter the suite's own dispatch (`MIN_CASES` check or `eq`/`ok` counter) — verified by `scripts/guard-vacuity-floor.test.sh` and the instrument self-test | RED |
| 6 | Add a second transient failure on a second job/run after a first compliant job/run succeeds (must recover within budget and fail closed when that second job exhausts, across both `_reh_job` and multi-job `_run_logs`) | RED |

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
| `scripts/jump-flip-preflight.sh` (`JFP_RETRY_SLEEP` exported seam) | "zero sleep under JFP_TEST=1 so unit tests stay fast" (ask 1) | asked |
| `scripts/jump-flip-preflight.sh` (`_job_log_fetch` + `_reh_job` delegation) | "Add bounded retries with backoff (fail-closed to `.err` -> `unverified` if all attempts fail; zero sleep under JFP_TEST=1 so unit tests stay fast)." (ask 1) and "Check `_run_logs` for single-shot job log fetch retry if appropriate." (ask 4) | asked |
| `scripts/jump-flip-preflight.sh` (`_reh_runs` bounded retry + `per_page` fallback) | "Add bounded retry/backoff while preserving `per_page=100` -> `per_page=30` fallback and fail-closed `.err`." (ask 2) | asked |
| `scripts/jump-flip-preflight.sh` (`_api`, `_api1`, `_reh_runs` regex non-empty check) | "replace with O(1) `[[ \"$raw\" =~ [^[:space:]] ]]` while keeping whitespace-only responses rejected (fail-closed)." (ask 3) | asked |
| `scripts/jump-flip-preflight.test.sh` (`$STUB/gh` transient failure tokens, `fxfail`/`fxfail_seq`, unit tests, raised `MIN_CASES`) | "Add unit tests in `scripts/jump-flip-preflight.test.sh` (and raise MIN_CASES floor) verifying retry recovery on transient failures, fail-closed `unverified` when retries exhaust, and whitespace-only rejection." (ask 5) | asked |
| Per-job temp-file staging in `_run_logs` (`$TMPD/log.$id.$jid.tmp`) | — | inferred — justification: safety requirement preventing partial failed `gh api` attempts from duplicating `No changes.` / `SOLEUR_JUMP_REHEARSAL` lines in `$TMPD/log.$id` (which would falsely trip `nc_n == 2` in `it_zero_drift` or `pass == 1` in `_arm_derive`) |
| Exact 8/29 `fixture-relative-assert` site preservation (`local d f="$3"` in `_job_log_fetch`; `assert_fixture_dir "$FX"` + direct `$FX/api/...` redirects in test helpers) | — | inferred — justification: enforcement contract (`plugins/soleur/test/fixture-relative-assert.test.sh` enforces exact baseline equality) combined with ask 6's hard 2-file scope constraint |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 2 (`scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh`) | Estimated changed lines: ~145
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **FR-1 (`_reh_job` retry + fail-closed, `scripts/jump-flip-preflight.sh:_job_log_fetch,_reh_job`):** `_reh_job` delegates to exported `_job_log_fetch`, retrying transient `gh api` failures and 0-byte logs up to 4 total attempts with `1s / 2s / 4s` backoff, overwriting `> "$f"` on each attempt, cleaning up `"$f"` between attempts, and writing `<tmp>/rv/<id>.err` (yielding `unverified`) if all 4 attempts fail.
- [ ] **FR-2 (`_reh_runs` retry + `per_page` fallback + fail-closed, `scripts/jump-flip-preflight.sh:_reh_runs`):** `_reh_runs` wraps `for pp in 100 30` in 4 bounded rounds with `1s / 2s / 4s` backoff between rounds (0s between `per_page=100` and `per_page=30` within a round), cleans up `.tmp` on failure, and writes `<tmp>/rj/<id>.err` (yielding `unverified`) if all rounds fail.
- [ ] **FR-3 (Fast non-empty check, `scripts/jump-flip-preflight.sh:_api,_api1,_reh_runs`):** All 3 occurrences of `${raw//[[:space:]]/}` are replaced with `[[ "$raw" =~ [^[:space:]] ]]`; `grep -c '//\[\[:space:\]\]/' scripts/jump-flip-preflight.sh` returns `0` and `grep -cF '[[ "$raw" =~ [^[:space:]] ]]' scripts/jump-flip-preflight.sh` returns `3`; empty and whitespace-only (`$' \t\n\r '`) responses are rejected fail-closed.
- [ ] **FR-4 (`_run_logs` retry + staging, `scripts/jump-flip-preflight.sh:_job_log_fetch,_run_logs`):** `_run_logs` fetches each concluded job log via `_job_log_fetch` (4 attempts, `1s / 2s / 4s` backoff, non-empty check) into a per-job staging file `$TMPD/log.$id.$jid.tmp`, appends to `$TMPD/log.$id` only on success, and cleans up `$part` and `$TMPD/log.$id` + returns `1` on exhaustion.
- [ ] **FR-5 (Single `JFP_TEST=1` zero-sleep seam, `scripts/jump-flip-preflight.sh:JFP_RETRY_SLEEP`):** `JFP_RETRY_SLEEP=1` defaults outside `JFP_TEST=1`, overrides to `0` inside the single existing `if [[ "${JFP_TEST:-}" == 1 ]]` block, and is `export`ed to `xargs` subshells alongside `export -f _job_log_fetch _reh_job _reh_runs`; `grep -c 'JFP_TEST:-' scripts/jump-flip-preflight.sh` remains `1`.
- [ ] **FR-6 (Unit tests & guards, `scripts/jump-flip-preflight.test.sh`):** New unit tests cover retry recovery, retry exhaustion fail-closed (`unverified`), `_run_logs` partial-write isolation and multi-job exhaustion, and discriminating whitespace-only rejection across `_api`/`_api1`/`_reh_runs`; `MIN_CASES` is raised above `556` to the measured green assertion count; `bash scripts/jump-flip-preflight.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py`, and `shellcheck -S warning scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh` all exit `0`.
- [ ] **FR-7 (Scope constraint & issue ref):** Implementation commits touch ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (plus planning artifacts under `knowledge-base/project/{plans,specs}/`), never touching `apps/web-platform/infra/`, `.github/workflows/apply-web-platform-infra.yml`, or baseline files; commit/PR references use `Ref #12867` and never `Closes #12867`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal reliability and performance bugfix to an existing read-only engineering preflight CLI (`scripts/jump-flip-preflight.sh`) and its unit suite. Product/UX Gate: NONE (no UI surface touched).

## Test Scenarios

All scenarios below run at the `unit` pyramid layer inside `scripts/jump-flip-preflight.test.sh` (under `JFP_TEST=1` with `$STUB/gh`). Because `xargs -P 8` interleaves calls across distinct run/job IDs in `$FX/calls`, every per-run or per-job call-count / sequence assertion filters `$FX/calls` to that specific path first.

### Acceptance Tests (RED phase targets)

1. **`unit` — `_reh_job` transient HTTP 500 recovery (1 failure then 200 OK):**
   - Given a `jb1-merge` standard rehearsal window where job `50003` log fails once (`fxfail "$A/jobs/50003/logs" 1`) and returns its valid PASS log on attempt 2,
   - When `act_run jb1-merge` runs,
   - Then `base_check`, `weekdays`, and `outage_episode` all read `ok`, verdict is `GO` (`rc=0`), and `grep -c 'jobs/50003/logs' "$FX/calls"` equals `2`.
2. **`unit` — `_reh_job` recovery on 3 mixed transient failures (`1`, `empty`, `1` -> succeeds on attempt 4):**
   - Given job `50003` is seeded via `fxfail_seq "$A/jobs/50003/logs" 1 empty 1` and succeeds on attempt 4,
   - When `act_run jb1-merge` runs,
   - Then `base_check` reads `ok` and `grep -c 'jobs/50003/logs' "$FX/calls"` equals `4`.
3. **`unit` — `_reh_job` exhaustion fails closed to `unverified`:**
   - Given job `50003` fails 4 times (`fxfail "$A/jobs/50003/logs" 4`),
   - When `act_run jb1-merge` runs,
   - Then `base_check`, `weekdays`, and `outage_episode` all read `unverified` (`STOP`, `rc=1`), evidence names `1 job log(s) are unreadable`, and `grep -c 'jobs/50003/logs' "$FX/calls"` equals `4`.
4. **`unit` — `_reh_runs` transient failure recovery across rounds (preserving `per_page=100` -> `per_page=30`):**
   - Given run `1001` has `per_page=100` fail once (`fxfail ... 1`) and `per_page=30` absent/failing on round 1, then `per_page=100` succeeds on round 2,
   - When `act_run jb2-merge` runs,
   - Then `base_check`, `weekdays`, and `outage_episode` all read `ok`, and filtering `$FX/calls` for `runs/1001/jobs` yields the exact 3-line sequence: `per_page=100`, `per_page=30`, `per_page=100`.
5. **`unit` — `_reh_runs` recovery on round 4 `per_page=30` after permanent `per_page=100` failure + 3 transient `per_page=30` failures:**
   - Given run `1001` copies its valid body to `per_page=30`, sets `fxrc` on `per_page=100` (fails all 4 rounds), and seeds `fxfail` with count `3` on `per_page=30`,
   - When `act_run jb2-merge` runs,
   - Then `base_check` reads `ok`, and `$FX/calls` records 4 calls to `runs/1001/jobs?filter=all&per_page=100` and 4 calls to `runs/1001/jobs?filter=all&per_page=30`.
6. **`unit` — `_reh_runs` exhaustion fails closed to `unverified`:**
   - Given run `1001` fails on both `per_page=100` and `per_page=30` for all 4 rounds (`fxrc` on both),
   - When `act_run jb2-merge` runs,
   - Then `base_check` reads `unverified` (`STOP`, `rc=1`) with evidence naming `the jobs of 1 run(s) are unreadable`, and `$FX/calls` records 4 calls each to `per_page=100` and `per_page=30`.
7. **`unit` — `_run_logs` transient recovery + partial-write isolation on multi-job `zero_drift`:**
   - Given `jb2-merge` calling `m_zd_setup_manual_rerun` and overriding `apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20` with `run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch` (2-job run: `7099` + `7010`), where `jobs/7010/logs` is seeded with `fxfail_seq "$A/jobs/7010/logs" "partial:2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration."`,
   - When `act_run jb2-merge` runs,
   - Then `zero_drift` reads `ok` (proving `nc_n == 2` and the partial line from attempt 1 was discarded rather than concatenated into `nc_n == 3` -> `bad`), and `grep -c 'jobs/7010/logs' "$FX/calls"` equals `2`.
8. **`unit` — `_run_logs` exhaustion and 0-byte log fail closed to `unverified` (single-job and multi-job):**
   - Given (a) `jobs/7001/logs` fails 4 times (`fxfail ... 4`), (b) `jobs/7001/logs` returns 0-byte `empty` 4 times (`fxfail ... 4 empty`), and (c) multi-job run `9010` has `jobs/7099/logs` succeed on attempt 1 while `jobs/7010/logs` exhausts 4 attempts (`fxfail ... 4`),
   - When `act_run jb2-merge` runs for each case,
   - Then `zero_drift` reads `unverified` (`STOP`, `rc=1`) and `$FX/calls` records 4 attempts for the failing job.
9. **`unit` — Discriminating whitespace-only response (`$' \t\n\r '`) rejection fail-closed in `_api`, `_api1`, and `_reh_runs`:**
   - Given `$' \t\n\r '` returned for:
     - (a) `_api` via `_sets_web1` (`repos/$R/pulls/601/files?per_page=100` on `jb2-merge` -> `rc3` MUST read `unverified`, NOT `bad`; deleting `_api`'s whitespace check makes `all(.[]; type == "array")` vacuously true on `[]` and flips `rc3` to `bad`),
     - (b) `_api1` (`apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20` on `jb1-merge` -> `b_pre_1` reads `unverified`),
     - (c) `_reh_runs` (`runs/1003/jobs?filter=all&per_page=100` and `per_page=30` on `jb1-merge` -> `base_check` reads `unverified`),
   - When `act_run` executes for each case,
   - Then each item reads `unverified` (`STOP`, `rc=1`), and static assertions confirm `grep -c '//\[\[:space:\]\]/' "$SUT" == 0` and `grep -cF '[[ "$raw" =~ [^[:space:]] ]]' "$SUT" == 3`.
10. **`unit` — Second-member transient recovery / exhaustion (`_reh_job`):**
    - Given job `50001` succeeds on attempt 1 while a second job `50004` fails transiently once (`fxfail ... 1` -> `ok`) or exhausts 4 attempts (`fxfail ... 4` -> `unverified`),
    - When `act_run jb1-merge` runs,
    - Then the retry loop and `.err` check quantify over every job, not only the first.

### Regression & Guard Verification Commands

```bash
bash scripts/jump-flip-preflight.test.sh
bash scripts/guard-vacuity-floor.test.sh
bash plugins/soleur/test/fixture-relative-assert.test.sh
bash .claude/hooks/grep-q-pipe-guard.test.sh
python3 scripts/lint-shell-trace-credential-refusal.py
shellcheck -S warning scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh
```

## Success Metrics

- Zero transient-500 false `unverified` stops when a single GitHub API job-log or run-jobs read fails 1–3 times and recovers on retry.
- Multi-MB paginated JSON non-empty checks complete in <50 ms instead of multi-minute O(N^2) bash stalls.
- All 6 verification suites/lints above pass with exit 0 and `git diff --name-only` limited strictly to `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (plus planning artifacts).

## Dependencies & Risks

- **Risk 1 (`fixture-relative-assert.test.sh` exact 8/29 equality):** Adding or removing any scanner-counted redirect in either file breaks CI because we cannot edit `fixture-relative-assert.baseline.txt` under Scope Constraint #6. **Mitigation:** Bind `local d f="$3"` + `> "$f"` in `_job_log_fetch` (1 site, replacing `_reh_job:456` 1-for-1), keep `: > "$TMPD/log.$id"` + `>> "$TMPD/log.$id"` in `_run_logs`, and guard new test helpers with `assert_fixture_dir "$FX"` + direct `"$FX/api/..."` redirects; run `bash plugins/soleur/test/fixture-relative-assert.test.sh` locally before shipping.
- **Risk 2 (`JFP_TEST:-` single-occurrence pin):** Adding a second `JFP_TEST:-` reference breaks `scripts/jump-flip-preflight.test.sh:975`. **Mitigation:** Export `JFP_RETRY_SLEEP` from the single existing `JFP_TEST:-` block (`:115-118`).
- **Risk 3 (PR #14115 parallel merge):** PR #14115 also touches `scripts/jump-flip-preflight.sh` (`it_zero_drift`) and `scripts/jump-flip-preflight.test.sh` (`MIN_CASES`). **Mitigation:** Edits in `scripts/jump-flip-preflight.sh` are completely disjoint; if PR #14115 merges first, rebase updates `MIN_CASES` cleanly.
- **Risk 4 (Stub race under `PAR=8`):** Non-atomic counter files or self-matching `.used` globs in `$STUB/gh` could race or loop infinitely. **Mitigation:** Zero-pad `.fail.01`..`.fail.99` tokens and claim via atomic `mv` outside the `.fail.` glob (`"$f.used.$$.${_ff##*.}"`).

## References & Research

- Target script: `scripts/jump-flip-preflight.sh` (`_api:278`, `_api1:284`, `_run_logs:320`, `_reh_job:454`, `_reh_runs:464`)
- Target test suite: `scripts/jump-flip-preflight.test.sh` (`$STUB/gh:45-80`, `JFP_TEST` guard `:975`, `MIN_CASES:1792`)
- Related issue: Ref #12867
- Related PRs: #13763 (initial preflight), #14121 (`per_page=30` fallback + `manual-rerun` `zero_drift`), #14115 (disjoint `it_zero_drift` exclude)
- Precedent bash retries: `plugins/soleur/scripts/sync-pr-behind.sh:310-330,399-410`, `scripts/prod-version-drift-check.sh:295-302`, `scripts/zot-inventory.sh:320-329`, `scripts/ci-kb-archive-gate.sh:118-134`, `apps/web-platform/infra/ci-deploy.sh:3039-3085`
- Precedent `[^[:space:]]` regex checks: `scripts/verify-ruleset-required-checks.sh:65`, `scripts/merge-queue-jump.sh:65`, `scripts/infra-drift-autoclose.sh:118,130`
- Institutional learnings: `knowledge-base/project/learnings/2026-10-18-the-fix-for-the-gated-thing-changed-the-environment-the-gate-measures.md`, `knowledge-base/project/learnings/best-practices/2026-07-18-deploy-script-tests-at-budget-timeout-and-infra-pr-ci-gotchas.md`, `knowledge-base/project/learnings/2026-12-10-a-preflight-that-reads-tokens-from-logs-must-anchor-them-and-a-scan-receipt-must-come-from-a-fresh-root.md`
