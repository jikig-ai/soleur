# Tasks: fix(scripts): add bounded retries for preflight rehearsal reads and fix O(N^2) whitespace check

**Branch:** `feat-one-shot-12867-preflight-reh-retry`
**Plan:** `knowledge-base/project/plans/2026-12-14-fix-preflight-reh-retry-and-whitespace-check-plan.md`
**Issue:** Ref #12867 (never `Closes #12867`)
**Scope:** ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (do NOT touch `apps/web-platform/infra/`, `.github/workflows/apply-web-platform-infra.yml`, or `plugins/soleur/test/fixture-relative-assert.baseline.txt`).

## Phase 1: Test Harness & RED Phase (`scripts/jump-flip-preflight.test.sh`)

- [ ] **1.1** Extend `$STUB/gh` (`scripts/jump-flip-preflight.test.sh:45-80`) to claim zero-padded `"$f".fail.[0-9][0-9]` transient-failure tokens via atomic `mv "$_ff" "$f.used.$$.${_ff##*.}"` (outside the `.fail.` glob), supporting numeric rc, `empty` (0-byte rc=0), and `partial:<line>` (stdout + rc=1).
- [ ] **1.2** Add `fxfail` and `fxfail_seq` helpers in `scripts/jump-flip-preflight.test.sh`, calling `assert_fixture_dir "$FX"` and redirecting directly to `"$FX/api/$(key "$1").fail.$(printf '%02d' "$n")"` (no intermediate path alias) so `fixture-relative-assert.test.sh` remains at exact 29 sites.
- [ ] **1.3** Add RED unit tests for Scenarios 1–10: `_reh_job` transient recovery (1 fail, 3 mixed fails `1 empty 1`) & 4-attempt exhaustion; `_reh_runs` transient recovery across rounds, round-4 `per_page=30` recovery (`fxrc` on `100` + `fxfail 3` on `30`), & 4-round exhaustion; `_run_logs` partial-write isolation on multi-job `zero_drift` (`9010`: `7099` + `7010`) & single/multi-job exhaustion/0-byte fail-closed; discriminating whitespace-only (`$' \t\n\r '`) fail-closed rejection across `_api` (`_sets_web1` -> `rc3`), `_api1` (`b_pre_1`), and `_reh_runs` (`base_check`), plus static assertions `grep -c '//\[\[:space:\]\]/' "$SUT" == 0` and `grep -cF '[[ "$raw" =~ [^[:space:]] ]]' "$SUT" == 3`; second-member `_reh_job` recovery/exhaustion.
- [ ] **1.4** Run `bash scripts/jump-flip-preflight.test.sh` and confirm new tests fail RED against unmodified `scripts/jump-flip-preflight.sh`.

## Phase 2: Core Implementation (`scripts/jump-flip-preflight.sh`)

- [ ] **2.1** Add `JFP_RETRY_SLEEP=1` before the single `if [[ "${JFP_TEST:-}" == 1 ]]` block (`scripts/jump-flip-preflight.sh:114-119`), set `JFP_RETRY_SLEEP=0` inside that block, `export JFP_RETRY_SLEEP`, and update line 100's `# TEST SEAM` header comment. Keep `grep -c 'JFP_TEST:-' scripts/jump-flip-preflight.sh` equal to `1`.
- [ ] **2.2** Replace all 3 occurrences of `[[ -n "${raw//[[:space:]]/}" ]]` in `_api` (`:281`), `_api1` (`:287`), and `_reh_runs` (`:467`) with `[[ "$raw" =~ [^[:space:]] ]]`.
- [ ] **2.3** Add `_job_log_fetch <repo> <job id> <dest file>` (4 attempts, `1s / 2s / 4s` backoff skipped when `JFP_RETRY_SLEEP=0`, binding `local d f="$3"` + `> "$f"`, requiring `gh api` exit 0 AND `[[ -s "$f" ]]`, cleaning `"$f"` on failed attempts) and export it via `export -f _job_log_fetch _reh_job _reh_runs`.
- [ ] **2.4** Update `_run_logs` (`:320-329`) to fetch each concluded job log via `_job_log_fetch "$REPO" "$jid" "$part"` (`part="$TMPD/log.$id.$jid.tmp"`), append `cat "$part" >> "$TMPD/log.$id"` only on success, remove `$part`, and clean up `$part` + `$TMPD/log.$id` before returning `1` on failure.
- [ ] **2.5** Update `_reh_job` (`:454-463`) to delegate to `_job_log_fetch "$1" "$2" "$f"` and fail closed to `: > "$3/rv/$2.err"; rm -f "$f"; return 0` on exhaustion.
- [ ] **2.6** Update `_reh_runs` (`:464-476`) to wrap `for pp in 100 30` in `for d in 1 2 4 0` with `1s / 2s / 4s` backoff between rounds (0s between `per_page=100` and `per_page=30` within a round), cleaning `.tmp` on failure and failing closed to `: > "$3/rj/$2.err"` on exhaustion.

## Phase 3: Verification & Floor Update

- [ ] **3.1** Run `bash scripts/jump-flip-preflight.test.sh` (measured ~25–45s), confirm all new and existing assertions PASS, and update `MIN_CASES` (`scripts/jump-flip-preflight.test.sh:1792`) from `556` to the exact measured green assertion count.
- [ ] **3.2** Run all affected local verification gates:
  - `bash scripts/jump-flip-preflight.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh` (verifies exact 8 / 29 sites with zero baseline edit)
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py`
  - `shellcheck -S warning scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`
- [ ] **3.3** Confirm `git diff --name-only origin/main...HEAD` contains ONLY `scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh`, and planning artifacts under `knowledge-base/project/{plans,specs}/`, and confirm CI's required `test` check passes on the pushed head.
