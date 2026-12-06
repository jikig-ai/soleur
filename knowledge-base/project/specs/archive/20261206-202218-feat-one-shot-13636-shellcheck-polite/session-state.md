# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13636-shellcheck-polite/knowledge-base/project/plans/2026-12-06-chore-shellcheck-polite-wrapper-and-load-aware-scan-gate-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13636-shellcheck-polite-20261206T172922Z

### Errors
None

### Decisions
- Canonical wrapper at `plugins/soleur/scripts/lib/shellcheck-polite.sh` (0755, single source of truth, no repo-root mirror) and unit suite at `plugins/soleur/test/shellcheck-polite.test.sh` (updating `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` via `regenerate-shard-manifest.py`).
- Descope `fix-round-seats.sh` (only lists `shellcheck` in `SEAT_REGISTRY`, never invokes it); route `scripts/lint-workflows.sh` via `actionlint -shellcheck="$SHELLCHECK_POLITE"` (timeout 120 -> 300s); route all 5 direct-shellcheck test suites + `verification-scaffold/test/manifest.test.sh`'s `actionlint` call; leave `.github/workflows/ci.yml` unchanged.
- Dual-mode FD-9 lock & `SIGTERM` architecture: Bash 3.2-safe, zero-`eval`, fixed FD 9, `flock -E 75 -w` wrapped in `timeout -k 5s`, `exec` in CLI mode; `review-scan-gate.sh` sources it inside shell arm, captures `sh_start=$SECONDS` strictly after lock acquisition, runs `timeout` async with `wait`, and releases lock immediately after each attempt.
- Pure-bash centi-unit load check `load1 * 100 >= ncpu * 75` with portable probes (`type -P sleep` + `python3 -I` fallback); on high-load timeout release lock, poll up to 60s, retry at most once only if load drops; emit `unscannable-timeout load=<load1>/<ncpu>`, `unscannable-timeout-high-load load=<load1>/<ncpu>`, and `unscannable-lock-timeout` with static ASCII `next:` advice.
- Machine-wide lock path `${SOLEUR_SHELLCHECK_LOCK_DIR:-/tmp/soleur-shellcheck-<uid>}/shellcheck.lock`, strip trailing slashes before `[ -L ]`, validate owned 0700 non-symlink dir with fail-closed `find` + `python3 -I` fallback, and resolve `nice -n 19`, `ionice -t -c3`, and `flock` via `type -P` with silent degradation when absent.

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`
- `soleur:engineering:cto`
- `soleur:engineering:research:repo-research-analyst`
- `soleur:engineering:research:learnings-researcher`
- `soleur:product:spec-flow-analyzer`
- `soleur:engineering:review:code-simplicity-reviewer`
- `soleur:engineering:review:architecture-strategist`
- `soleur:engineering:review:security-sentinel`
- `soleur:engineering:review:test-design-reviewer`

## Operator Constraints

- constraint: none (#13636 target)

## Review Dedup Ledger (Panel SHA c83b1203c8)

dedup: 33 raw -> 14 unique

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| Exported `_SOLEUR_SHELLCHECK_POLITE_LOADED=1` + `BASH_FUNC_shellcheck_polite_*%%` hijack & ungated `_cleanup` | `P1:polite-lib-env-hijack` | `security-sentinel`, `code-simplicity-reviewer` | review fix commit |
| T15 bare-`shellcheck` regex misses indented/`if`/`check` calls, T15b passes on wrong rc, and `ROUTED_CALLERS` omits `$REPO_ROOT/` for `--affected` | `P1:wiring-check-regex-and-affected-edges` | `test-design-reviewer`, `code-quality-analyst`, `git-history-analyzer` | review fix commit |
| Guard 1 mutation survivors (`sh_start` ordering pin, multi-file `load_dropped` reset, retry-high-load, `POLITE_LIB` degrade, `LOAD_POLL_S=0`, `12.00`/`11.99` boundary, flock-ungated floor) | `P1:scan-gate-mutation-survivors-and-edge-tests` | `test-design-reviewer`, `architecture-strategist` | review fix commit |
| Fixed-sleep sync races, `env -i` stripping `SOLEUR_SHELLCHECK_LOCK_DIR`, unguarded `FLOCK_REAL`/`TIMEOUT_REAL`, BG PID trap | `P1:test-sync-races-and-env-i` | `test-design-reviewer`, `code-quality-analyst` | review fix commit |
| Lock dir `0o022` allows `0755` cross-user `O_RDONLY` flock DoS; `/` allowed; lock file owner/umask; 9× duplicated unsafe warning | `P2:lock-dir-077-root-owner-and-dedup` | `security-sentinel`, `code-simplicity-reviewer`, `pattern-recognition-specialist` | review fix commit |
| Non-timeout `flock` errors collapse to `124`; `build_prefix` inside lock; missing non-blocking `flock -n` fast path; `wait_s` int64 cap | `P2:flock-rc-discrimination-and-fast-path` | `architecture-strategist`, `agent-native-reviewer`, `performance-oracle`, `code-quality-analyst`, `code-simplicity-reviewer`, `security-sentinel` | review fix commit |
| Self-symlinked `shellcheck` on `PATH` deadlocks `review-scan-gate.sh` | `P2:self-symlink-deadlock-in-scan-gate` | `security-sentinel`, `architecture-strategist` | review fix commit |
| `_sleep_async` swallows non-zero rc (busy-spin); float `LOAD_POLL_S` unclamped; double `$SECONDS` read | `P2:sleep-async-rc-and-poll-clamp` | `code-quality-analyst`, `performance-oracle`, `security-sentinel` | review fix commit |
| `_read_load1`/`_read_ncpu` EOF-without-newline wipe, `sysctl`-shadowed fallbacks, FIFO guard, `NCPU` caching & cap | `P2:load-ncpu-probes-and-fallbacks` | `code-quality-analyst`, `code-simplicity-reviewer`, `security-sentinel`, `performance-oracle` | review fix commit |
| Multi-file `N * 300s` / `N * 60s` wait compounding, Bash `timeout: 600000`, SKILL.md trim, and `next:` rerun-once cap | `P2:multi-file-wait-cap-and-remedy-bound` | `agent-native-reviewer`, `performance-oracle`, `code-simplicity-reviewer` | review fix commit |
| `scripts/lint-workflows.sh` `rc=124` #7002-vs-contention honesty, stale header, async `timeout -k 5s 300` + `180s` lock wait | `P2:lint-workflows-124-honesty-and-sigterm` | `architecture-strategist`, `git-history-analyzer`, `performance-oracle`, `pattern-recognition-specialist`, `code-simplicity-reviewer` | review fix commit |
| `scripts/suite-durations.tsv` auto-tabled default-floor weight `1532` for background-proc suite | `P2:suite-durations-honest-weight` | `test-design-reviewer` | review fix commit |
| `ADR-324:38` worst-case bound omits retry's second lock acquisition | `P2:adr-324-worst-case-bound` | `pattern-recognition-specialist`, `architecture-strategist`, `git-history-analyzer`, `code-simplicity-reviewer` | review fix commit |
| Split `sh_out="$TMP/sh-one.json"` definition in `review-scan-gate.sh` | `P3:sh-out-single-binding` | `code-simplicity-reviewer`, `pattern-recognition-specialist` | review fix commit |
