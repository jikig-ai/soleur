# Tasks: bound and retry the bubblewrap/socat apt install (#13512)

Plan: `knowledge-base/project/plans/2026-12-05-fix-ci-apt-bound-retry-bubblewrap-socat-plan.md`

## Phase 1: Setup (RED)

- [x] 1.1 Write `.github/scripts/test/test-apt-install-retry.sh` (mode 100755) from the `test-tf-init-retry.sh` skeleton: `assert_fixture_dir`, `eq` with instrument self-test, stub-first PATH, real outer `timeout -k 2 20`, `MIN_ASSERTIONS` floor
  - [x] 1.1.1 Anchored number-only constant reader for `APT_CALL_CAP`, `APT_KILL_GRACE`, `APT_REPAIR_CAP`, `APT_BACKOFF` (exactly one declaration each, FATAL otherwise); integer bound `10*N*60 >= 12*W`; instrument block (W == 690, N=14 passes, N=11 fails, empty W FATAL); expected update/install argv built once
  - [x] 1.1.2 Recording stubs `sudo`, `timeout`, `apt-get`, `dpkg`, `sleep`; every stub writes to `$TMP/all.calls` before its argv check (`REFUSED:<argv>` on refusal), so each call is an exact `sudo timeout:<g>/<c> <stage>` triple; `apt-get` prints `STUB-OUT` + `INS_STDERR`; `drive()` pins `APT_ROOT` to a `$TMP` fixture tree
  - [x] 1.1.3 Helper rows R1-R5b, R8, R9, R11-R14 (R4 table-driven over rc/stage/cause, line-number ordering, trace-derived worst case; R8 on R1 + install exhaustion with ordered argv; R14 no exhaustion output)
  - [x] 1.1.4 Wiring rows W1 (continuation-joined census, floor >= 5, remedy text), W2 (blocks examined == helper calls, timed blocks == 3, per-step body + derived ceiling bound on `ci.yml` and probe steps), W4 (checkout precedes the helper, no `path:`)
- [x] 1.1b Add the apt-step pin to `plugins/soleur/test/main-health-monitor-workflow.test.sh` beside the MW check (helper call present, no `timeout-minutes:`); check (6) untouched
- [x] 1.2 Run the suite and confirm it is RED for "helper not found"

## Phase 2: Core Implementation (GREEN)

- [x] 2.1 Write `.github/scripts/apt-install-retry.sh` (mode 100755) to the plan's behaviour: `readonly` constants (attempts derived from `APT_BACKOFF`, as `tf-init-retry.sh`), `trap 'exit 130' INT`, 3 attempts of the update+install pair under `sudo -n timeout -k 10 90` with `-o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15`, bounded `dpkg --configure -a` before retries, warnings, then `::error` + `APT_MIRROR_UNAVAILABLE` marker + `nullglob` sources inventory (verdict from source entries only) + `APT_LISTS`
- [x] 2.2 Helper rows green; W1/W2/W4 still RED
- [x] 2.3 Wire the five call sites (name, `if:`, `shell:` byte-identical)
  - [x] 2.3.1 `ci.yml` test-webplat and test-webplat-mutations: helper body + `timeout-minutes: 14`; refresh the mutations job's "no step ceiling" comment
  - [x] 2.3.2 `main-health-monitor.yml` both webplat legs: helper body, no step ceiling
  - [x] 2.3.3 `scheduled-real-sdk-ask-probe.yml`: helper body + `timeout-minutes: 14`; probe job ceiling 65 -> 70 with comment
- [x] 2.4 `.github/scripts/test/run-all.sh` `MIN_SUITES` 19 -> 20 with history note
- [x] 2.5 `.github/CODEOWNERS` entries for both new files next to the tf-init pair

## Phase 3: Testing

- [ ] 3.1 `bash .github/scripts/test/test-apt-install-retry.sh` and `bash .github/scripts/test/run-all.sh` green
- [x] 3.2 `ci-webplat-mutations-skip.test.sh`, `main-health-monitor-workflow.test.sh` (new pin reds on a scratch-copy apt-step ceiling), `real-sdk-ask-probe-workflow.test.sh` green
- [x] 3.3 `check-workflow-duplicate-keys.py`, `actionlint` (if local), `shellcheck` clean
- [x] 3.4 Mutation spot-check: Guard 1 rows 1, 3, 5 and Guard 2 rows 1, 5 each red the suite in a scratch copy
- [ ] 3.5 PR CI: one healthy `ci.yml` leg shows one update, one install, no warning, under 60 s (AC10); the probe run's helper step green (AC13)
- [ ] 3.6 Dry-run dispatch `gh workflow run main-health-monitor.yml --ref feat-one-shot-13512-ci-apt-bound-retry -f dry_run=true`, watch armed, both legs' helper steps green and filer/closer/Sentry check-in skipped (AC14)
- [ ] 3.7 Post-merge: first scheduled `main-health-monitor.yml` run green through the helper (AC12)
