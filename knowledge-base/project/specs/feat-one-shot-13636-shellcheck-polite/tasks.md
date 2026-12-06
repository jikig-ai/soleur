# Tasks — feat-one-shot-13636-shellcheck-polite

Plan: `knowledge-base/project/plans/2026-12-06-chore-shellcheck-polite-wrapper-and-load-aware-scan-gate-plan.md`
Issue: #13636
Branch: `feat-one-shot-13636-shellcheck-polite`

## Phase 1: Shared Polite Wrapper & Unit Suite

- [ ] 1.1 Create `plugins/soleur/test/shellcheck-polite.test.sh` (RED first per `cq-write-failing-tests-before`) with canonical `assert_fixture_dir`, owning `EXIT` trap, `MIN_CASES` floor (ADR-193), and test cases covering:
  - [ ] 1.1.1 Concurrent same-UID serialization (two parallel invocations with 0.4 s sleep stub show zero overlap)
  - [ ] 1.1.2 `nice -n 19`, `ionice -t -c3`, `ionice` container `EPERM` handling, stdin/stdout/stderr passthrough (including `actionlint`'s `-` stream), zero-arg passthrough under `set -u`, and exact exit codes (`0`, `1`, `2`, `4`)
  - [ ] 1.1.3 Graceful silent degradation when `flock`, `nice`, or `ionice` is absent from PATH; exit `127` with stderr error when `shellcheck` is absent or self-recursion symlinked
  - [ ] 1.1.4 Lock-path safety: symlinked `lock_dir`, trailing-slash symlinked `lock_dir/`, group-writable (`0770`) `lock_dir`, failing `find` stub, symlinked `shellcheck.lock`, and FIFO `shellcheck.lock` (stderr warning, unlocked execution, pure stdout)
  - [ ] 1.1.5 Lock-wait timeout (`SOLEUR_SHELLCHECK_LOCK_WAIT_S=1` returns `124`, never `1`), `#7697` blocked-`SIGALRM` defense, `SIGTERM` mid-wait and mid-scan exits `143` with FD `9` closed and lock released, and `BASH_FUNC_shellcheck%%` bypass via `type -aP`
  - [ ] 1.1.6 `scripts/lint-workflows.sh` 3-branch synthesized workflow test (workflow with a `run:` step containing SC2086: `shellcheck` present routes via wrapper; non-executable wrapper exits 1 loudly; `shellcheck` absent omits `-shellcheck` and exits 0)
  - [ ] 1.1.7 Explicit-array call-site wiring check (no `git ls-files`, `find .`, or `grep -r`) confirming `scripts/lint-workflows.sh`, `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh`, and all 5 direct-`shellcheck` test suites route through `shellcheck-polite.sh`
- [ ] 1.2 Implement `plugins/soleur/scripts/lib/shellcheck-polite.sh` (mode `0755`, bash 3.2-safe, zero `eval`, dual-mode sourced + CLI) with:
  - [ ] 1.2.1 Sourced-only double-source guard, initialized globals (`_SP_LOCK_HELD=0`, `_SP_FD_OPEN=0`, `_SP_WAIT_PID=""`, `_SP_LAST_WAIT_S=300`, `_SP_POLITE_PREFIX=()`), and `shellcheck_polite_build_prefix` (`type -P nice`, `type -P ionice`)
  - [ ] 1.2.2 `shellcheck_polite_lock_acquire` (idempotent, trailing-slash strip + `./` prefix, owned non-symlink 0700 dir check with fail-closed `find` and `python3 -I - "$lock_dir"` fallback, non-symlink regular file check, braced `{ exec 9>>"$lock_file"; } 2>/dev/null`, `_SP_FD_OPEN=1`, `timeout -k 5s` wrapping `flock -E 75 -w` asynchronously with `rc=0; wait || rc=$?`), `shellcheck_polite_lock_release`, and `shellcheck_polite_cleanup` (`builtin kill -TERM`)
  - [ ] 1.2.3 Standalone CLI entrypoint (`type -aP shellcheck` with `[ ! "$cand" -ef "${BASH_SOURCE[0]}" ]`, `EXIT`/`INT`/`TERM` traps during wait, `exec ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN" ${1+"$@"}`)
- [ ] 1.3 Run `bash plugins/soleur/test/shellcheck-polite.test.sh` and `bash .claude/hooks/hook-input-contract.test.sh` (verify GREEN)

## Phase 2: Load-Aware, Lock-Isolated `review-scan-gate.sh` & Suite

- [ ] 2.1 Update `plugins/soleur/skills/review/test/review-scan-gate.test.sh`:
  - [ ] 2.1.1 Update `write_timeout` (`close_fds=False`, `SIGTERM` handler terminating/killing+reaping `proc` before exit `143`, honoring requested duration and skipping `timeout.args` log for `flock`)
  - [ ] 2.1.2 Pin `SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock"`, quiet `SOLEUR_SCAN_GATE_LOADAVG_FILE="$arm/loadavg"` (`0.50 ...`), and `SOLEUR_SCAN_GATE_NCPU=16` in `run_gate` (with extra env array support for per-test overrides) and at line 1047
  - [ ] 2.1.3 Update existing exact-match assertions (`L635` `timeout.args`, `L669` & `L900-902` `load=0.50/16`, `L993-996` extend `BASH_FUNC_*` loop to `flock nice ionice nproc sleep`, `L1061-1074` 18 remedies / 17 reasons / `timeout-high-load|lock-timeout`, `L1079-1089` `arm137` & `SH_BOUND` pin)
  - [ ] 2.1.4 Add new test cases (linking real `flock` on lock tests and asserting elapsed >= 1 s): lock-wait exclusion from 30 s bound, early-`137` classification after lock wait, `unscannable-lock-timeout` with multi-file continuation, high-load wait + lock-free probe during wait + retry recovery, high-load wait-cap exhaustion (`unscannable-timeout-high-load load=...`, no retry, no `split the file`), high-load drop to 1-decimal quiet load (`2.5`) retry timeout, quiet-load and explicit-unreadable-override (`unknown`) immediate timeout, and `SIGTERM` during lock wait / active scan / load-drop sleep (`python3 -I` fallback)
- [ ] 2.2 Update `plugins/soleur/skills/review/scripts/review-scan-gate.sh`:
  - [ ] 2.2.1 Define `_cleanup()` strictly below `TMP="$(mktemp -d)"` (with `builtin kill -TERM`, guarded `shellcheck_polite_cleanup`, and `if [ -n "${TMP:-}" ]; then rm -rf "$TMP"; fi`) and source `$SCRIPT_DIR/../../../scripts/lib/shellcheck-polite.sh` inside the shell block (degrading open loudly on stderr if unreadable)
  - [ ] 2.2.2 Add portable `_read_load1`, `_read_ncpu` (pure-bash `/proc/cpuinfo` fallback, explicit non-empty override returning `unknown`), `_is_high_load` (normalized centi-unit `0.75 * ncpu`), `_sleep_async` (`type -P sleep` + `python3 -I` fallback), and validated `LOAD_WAIT_S` / `LOAD_POLL_S` (rejecting `0`/`0.0`)
  - [ ] 2.2.3 Define `_run_one_shellcheck` below `TMP="$(mktemp -d)"` (writing to global `sh_out="$TMP/sh-one.json"`): acquire lock -> capture `sh_start=$SECONDS` strictly after lock -> async `"$TIMEOUT_BIN" -k 5s "${SH_BOUND}s" ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN" --norc -f json -- "$sh_file" >"$sh_out" 2>/dev/null 9>&- </dev/null` + `wait` -> immediate `shellcheck_polite_lock_release`
  - [ ] 2.2.4 Implement per-file high-load wait-and-retry loop (resetting `load_dropped=0` per file, releasing lock before wait, retrying at most once if load drops, immediate `timeout-high-load` refusal on wait cap expiry), optional 3rd token in `unscannable()`, literal `unscannable` calls for every reason, and static ASCII `next_step` lines for `timeout-high-load` and `lock-timeout`
- [ ] 2.3 Run `bash plugins/soleur/skills/review/test/review-scan-gate.test.sh` (verify 100% pass)

## Phase 3: Route Remaining Local Call Sites

- [ ] 3.1 Update `scripts/lint-workflows.sh` to route `actionlint` via `-shellcheck="$SHELLCHECK_POLITE"` when `type -P shellcheck >/dev/null 2>&1` (requiring `-x "$SHELLCHECK_POLITE"` and exiting 1 if missing/non-executable), omit `-shellcheck` when `shellcheck` is absent, and raise timeout from `120` to `300` s
- [ ] 3.2 Update `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh:121` to pass `-shellcheck="$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"` to `actionlint` when `type -P shellcheck >/dev/null 2>&1`
- [ ] 3.3 Update all 5 direct-`shellcheck` test suites to invoke `shellcheck-polite.sh`:
  - [ ] 3.3.1 `apps/web-platform/infra/inngest-key-rotate-workflow.test.sh:208` (`"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`)
  - [ ] 3.3.2 `apps/web-platform/infra/inngest-link-flip-workflow.test.sh:143` (`"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`)
  - [ ] 3.3.3 `apps/web-platform/infra/inngest-nic-wait.test.sh:586` (`"$SCRIPT_DIR/../../../plugins/soleur/scripts/lib/shellcheck-polite.sh"`, preserving `NICWAIT_INFRA_DIR` mutation row 10)
  - [ ] 3.3.4 `apps/web-platform/infra/key-rotate-workflow.test.sh:378` (`"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`, preserving fail-closed `CI` branch)
  - [ ] 3.3.5 `plugins/soleur/test/pr-overlap-preflight.test.sh:1192` (`"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`, preserving 1084 assertion floor)
- [ ] 3.4 Run all 6 routed test suites and confirm every suite passes

## Phase 4: Docs, ADR-324 Amendment, Shard Manifests & Verification Guards

- [ ] 4.1 Update `plugins/soleur/skills/review/SKILL.md` (line 38, keeping byte delta <= `+600` to preserve >= 50 bytes headroom under the `475,921`-byte ceiling) and verify via `python3 scripts/lint-skill-body-budget.py --base origin/main`
- [ ] 4.2 Amend `knowledge-base/engineering/architecture/decisions/ADR-324-review-scan-evidence-is-the-orchestrator-read.md` (2026-12-06 amendment for #13636: polite host-locked execution, lock-wait exclusion, high-load single wait-and-retry, `load=<load1>/<ncpu>`, `timeout-high-load` and `lock-timeout` reasons/remedies, and per-file worst-case latency note)
- [ ] 4.3 Regenerate shard manifests via `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` (updating `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`)
- [ ] 4.4 Run full verification battery:
  - [ ] 4.4.1 `shellcheck` (via `plugins/soleur/scripts/lib/shellcheck-polite.sh`) on all new and modified `.sh` files
  - [ ] 4.4.2 `bash plugins/soleur/test/shellcheck-polite.test.sh` and `bash plugins/soleur/skills/review/test/review-scan-gate.test.sh`
  - [ ] 4.4.3 `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/test-all-corpus-weight-budget.test.sh`, and `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - [ ] 4.4.4 `python3 scripts/lint-trap-tempfile-ownership.py`, `python3 scripts/lint-shell-capture-exit.py`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, and `cd apps/web-platform && ./node_modules/.bin/vitest run test/git-lock-marker-telemetry.test.ts`
