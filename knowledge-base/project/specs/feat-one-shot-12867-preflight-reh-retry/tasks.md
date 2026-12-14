# Tasks: fix(scripts): add bounded retries for preflight rehearsal reads and fix O(N^2) whitespace check

**Branch:** `feat-one-shot-12867-preflight-reh-retry`
**Plan:** `knowledge-base/project/plans/2026-12-14-fix-preflight-reh-retry-and-whitespace-check-plan.md`
**Issue:** Ref #12867 (never `Closes #12867`)
**Scope:** ONLY `scripts/jump-flip-preflight.sh` and `scripts/jump-flip-preflight.test.sh` (do NOT touch `apps/web-platform/infra/`, `.github/workflows/apply-web-platform-infra.yml`, `plugins/soleur/test/fixture-relative-assert.baseline.txt`, or `scripts/suite-durations.tsv`).

## Phase 1: Test Harness & RED Phase (`scripts/jump-flip-preflight.test.sh`)

- [ ] **1.1** Extend `$STUB/gh` (`scripts/jump-flip-preflight.test.sh:45-80`, immediately before `if [[ -f "$f.rc" ]]`) to claim zero-padded `"$f".fail.[0-9][0-9]` transient-failure tokens via atomic `mv "$_ff" "$f.used.$$.${_ff##*.}"` (outside the `.fail.` glob), supporting numeric rc, `empty` (0-byte rc=0), and `partial:<line>` (stdout + rc=1).
- [ ] **1.2** Add `fxfail_seq` and `fxfail` immediately after `fxrm` (`scripts/jump-flip-preflight.test.sh:87`), calling `assert_fixture_dir "$FX"` and redirecting directly to `"$FX/api/$k.fail.$nn"` (no intermediate path alias -> exact 29 sites preserved; use `[[ "$n" -gt 99 ]] &&` instead of `if` -> zero spurious `guard-vacuity-floor` candidates).
- [ ] **1.3** Add RED unit tests for Scenarios 1–10 (using `grep -cF` for URL queries and avoiding literal `web-1`/`10.0.1.10` in new test labels):
  - `_reh_job` (`jb1-merge`): 1-fail recovery (`2` calls), 2-mixed-fail `1 empty` recovery (`3` calls), 3-fail exhaustion (`unverified`, evidence `1 job log(s) are unreadable`, `3` calls), second-member (`50001==1`, `50004==2|3`).
  - `_reh_runs` (`jb1-merge`): round-1 `100`+`30` fail -> round-2 `100` recovery (exact 3-line filtered sequence `100, 30, 100`); non-first run `1004` permanent `100` (`fxrc`) + 2-fail `30` -> round-3 `30` recovery (`3` calls each); 3-round exhaustion (`unverified`, evidence `the jobs of 1 run(s) are unreadable`, `3` calls each).
  - `_run_logs`: `jb2-merge` multi-job `zero_drift` (`9010`: `7099` + `7010`) with `fxfail_seq ... "partial:2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration." empty` (`ok`, `7099==1`, `7010==3`); `jb1-dispatch` (`post_merge_push_apply`, run `9101`) single-job 3-fail, single-job 3-`empty`, and multi-job (`7100==1`, `7101==3`) exhaustion (`unverified`).
  - Discriminating whitespace-only (`$' \t\n\r '`) fail-closed rejection: `_api` via `post-flip` `jc_green` (`unverified`, not `bad`); `_api1` via `later-act` `r12_tunnel_write` (`unverified`) + 20 ms `run_sut --record-arm 9311` (`RC=1`, `arm run=9311 unreadable` in `$FX/err`); `_reh_runs` via `jb1-merge` `base_check` (`unverified`); plus static assertions `grep -c '//\[\[:space:\]\]/' "$SUT" == 0` and `grep -vE '^[[:space:]]*#' "$SUT" | grep -cF '[[ "$raw" =~ [^[:space:]] ]]' == 3`.
- [ ] **1.4** Run `bash scripts/jump-flip-preflight.test.sh` (heavy suite: last measured ~3–17 min locally depending on host load; note in `scripts/suite-durations.tsv` as shard leg 10) and confirm new tests fail RED against unmodified `scripts/jump-flip-preflight.sh`.

## Phase 2: Core Implementation (`scripts/jump-flip-preflight.sh`)

- [ ] **2.1** Add `JFP_RETRY_SLEEP=1` before the single `if [[ "${JFP_TEST:-}" == 1 ]]` block (`scripts/jump-flip-preflight.sh:114-118`), set `JFP_RETRY_SLEEP=0` inside that block (do NOT export globally), and update line 100's `# TEST SEAM` header comment. Keep `grep -c 'JFP_TEST:-' scripts/jump-flip-preflight.sh` equal to `1`.
- [ ] **2.2** Replace all 3 occurrences of `[[ -n "${raw//[[:space:]]/}" ]]` in `_api` (`:281`), `_api1` (`:287`), and `_reh_runs` (`:467`) with `[[ "$raw" =~ [^[:space:]] ]]`.
- [ ] **2.3** Add `_job_log_fetch <repo> <job id> <dest file>` (entry `[[ "${2:-}" =~ ^[0-9]+$ ]] || return 1`, 3 attempts `for d in 1 2 0` with `1s / 2s` backoff skipped when `JFP_RETRY_SLEEP=0`, binding `local d f="$3"` + `> "$f"`, requiring `gh api` exit 0 AND `[[ -s "$f" ]]`, cleaning `"$f"` on failed attempts).
- [ ] **2.4** Update `_run_logs` (`:320-329`) to validate `$1` (`[[ "${1:-}" =~ ^[0-9]+$ ]] || return 1`), fetch each concluded job log via `_job_log_fetch "$REPO" "$jid" "$part"` (`part="$TMPD/log.$id.$jid.tmp"`), append `cat "$part" >> "$TMPD/log.$id"` only on success, remove `$part`, and clean up `$part` + `$TMPD/log.$id` before returning `1` on failure.
- [ ] **2.5** Update `_reh_job` (`:454-463`) to delegate to `_job_log_fetch "$1" "$2" "$f"` and fail closed to `: > "$3/rv/$2.err"; rm -f "$f"; return 0` on exhaustion. Remove global `export -f _reh_job _reh_runs` (`:477`) and wrap the two `xargs` worker pipelines in `_reh_load()` (`:500, :504`) in scoped subshells exporting `JFP_RETRY_SLEEP` and `_reh_runs` / `_job_log_fetch _reh_job` respectively.
- [ ] **2.6** Update `_reh_runs` (`:464-476`) to wrap `for pp in 100 30` in `for d in 1 2 0` (3 rounds, `1s / 2s` backoff between rounds, 0s between `per_page=100` and `per_page=30` within a round), cleaning `.tmp` on failure and failing closed to `: > "$3/rj/$2.err"` on exhaustion.

## Phase 3: Verification & Floor Update

- [ ] **3.1** Run `bash scripts/jump-flip-preflight.test.sh` (heavy suite: note measured duration after O(N^2) fix), confirm all new and existing assertions PASS, and update `MIN_CASES` (`scripts/jump-flip-preflight.test.sh:1792`) from `556` to the exact measured green assertion count.
- [ ] **3.2** Run all affected local verification gates:
  - `bash scripts/jump-flip-preflight.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh` (verifies exact 8 / 29 sites with zero baseline edit)
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py`
  - `python3 scripts/lint-trap-tempfile-ownership.py scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`
  - `shellcheck -S warning scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`
- [ ] **3.3** Confirm `git diff --name-only origin/main...HEAD` contains ONLY `scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh`, and planning artifacts under `knowledge-base/project/{plans,specs}/`, and confirm CI's required `test` check passes on the pushed head.
