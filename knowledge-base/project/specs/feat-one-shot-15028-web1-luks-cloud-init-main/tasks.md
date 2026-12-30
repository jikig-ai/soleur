# Tasks — feat-one-shot-15028-web1-luks-cloud-init-main (Closes #15028, Ref #14081)

Plan: `knowledge-base/project/plans/2026-12-30-fix-15028-web1-luks-rehearsal-cloud-init-main-plan.md`

## Phase 1: TDD RED — Static Anchors, Rendered Syntax, and Real Bash Execution Regression Tests

- [ ] 1.1 `infra/web1-luks-rehearsal/main.test.sh` — extend Section 5 with 8 new static/syntax assertions:
  - [ ] 1.1.1 Assert `^main\(\) \{$` and `^main "\$@"$` in both `cloud-init-seed.sh` and `cloud-init-adopt.sh` (4 cases).
  - [ ] 1.1.2 Assert `cleanup()` glob covers `obj.pkl` and `cloud-config.txt` in both `cloud-init-seed.sh` and `cloud-init-adopt.sh` via statement-anchored regex `^[[:space:]]*for _f in .*obj\.pkl.*cloud-config\.txt` (2 cases).
  - [ ] 1.1.3 Render both `cloud-init-seed.sh` and `cloud-init-adopt.sh` with synthetic Terraform template values and verify `bash -n` passes on each (2 cases).
- [ ] 1.2 `infra/web1-luks-rehearsal/main.test.sh` — add Section 7 real bash execution regression harness:
  - [ ] 1.2.1 Copy the exact canonical `assert_fixture_dir()` body verbatim from `plugins/soleur/test/test-helpers.sh` (byte-equal for `fixture-dir-operand-assert.test.sh`).
  - [ ] 1.2.2 Allocate `EXEC_TMP="$(mktemp -d)"`, guard with `assert_fixture_dir "${EXEC_TMP}"`, register `trap 'rm -rf "${EXEC_TMP}"' EXIT`, and call `assert_fixture_dir "${out_dir}"` inside `run_rehearsal_fixture`.
  - [ ] 1.2.3 Implement fail-closed Python render patching asserting every target literal (`/var/lib/cloud/instances`, `/dev/shm/rehearsal-luks-`, `/mnt/data`, `/dev/disk/by-id/scsi-0HC_Volume_12345`, `if [ -b "${DEV}" ]; then`) exists before replacing to `<tmp>` paths and `if [ -f "${DEV}" ]; then` (CTO Item 2 ruling).
  - [ ] 1.2.4 Stub `apt-get`, `curl`, `findmnt`, `blkid`, `cryptsetup`, `mkfs.ext4`, `mount`, `umount`, and `systemctl` on `PATH` while keeping real `/usr/bin/shred`, `sha256sum`, and `python3`; have stub `systemctl` record `part001_exists=yes|no` to prove `$0` was already shredded before `systemctl poweroff --no-block` ran.
  - [ ] 1.2.5 Add 7 execution regression cases covering seed happy path, seed pre-`apt-get` shred order, seed exit hygiene (`ok` + `fail_crypt`), adopt happy path, adopt pre-`apt-get` shred order, adopt exit hygiene (`ok` + `fail_crypt`), and early validation failure hygiene (`fail_validate` for both seed and adopt, zero `unbound variable` errors).
  - [ ] 1.2.6 Raise `MIN_CASES=48` directly above the `-lt` floor check.
- [ ] 1.3 Run `bash infra/web1-luks-rehearsal/main.test.sh` against unmodified `cloud-init-seed.sh` and `cloud-init-adopt.sh` and verify RED failure on the new checks (confirming `systemctl poweroff --no-block` does not execute and `obj.pkl`/`cloud-config.txt` survive).

## Phase 2: Core Implementation — Harden `cloud-init-seed.sh` and `cloud-init-adopt.sh`

- [ ] 2.1 `infra/web1-luks-rehearsal/cloud-init-seed.sh` — per CTO Item 1 ruling:
  - [ ] 2.1.1 Initialize `KEY_FILE=""` and `HDR_FILE=""` and define parameterized `cleanup()` (`local mode="$${1:-exit}"`, adding `/var/lib/cloud/instances/*/obj.pkl` and `/var/lib/cloud/instances/*/cloud-config.txt`, skipping `[ "$${_f}" -ef "$0" ]` and `KEY_FILE`/`HDR_FILE` in `startup` mode, guarding `KEY_FILE`/`HDR_FILE` with `[ -n ... ] && [ -f ... ]`) plus `trap 'cleanup exit' EXIT` **before** input validation.
  - [ ] 2.1.2 Wrap the post-validation runtime body (starting with `cleanup startup`, then `mktemp` for `KEY_FILE`/`HDR_FILE`, seed steps, `cleanup exit`, `systemctl poweroff --no-block ...`, `exit 0`) in `main() { ... }; main "$@"`.
  - [ ] 2.1.3 Preserve all column-0 anchors (`^case "\$-" in$`, `^readonly BS_URL_PINNED=...`), `-K -`, `^[[:space:]]*shred -u `, and Terraform `templatefile()` `$${...}` / `%%{...}` escaping.
- [ ] 2.2 `infra/web1-luks-rehearsal/cloud-init-adopt.sh` — apply the exact same `KEY_FILE=""`/`HDR_FILE=""`, parameterized `cleanup()`, pre-validation `trap 'cleanup exit' EXIT`, and `main() { ... }; main "$@"` structure while preserving `^LUKS_MONITOR_PROFILE="primary"$` and all adopt LUKS invariants.

## Phase 3: Verification, Linters, and Mutation Proof

- [ ] 3.1 Run `bash infra/web1-luks-rehearsal/main.test.sh` and confirm `PASS (48/48)`.
- [ ] 3.2 Run `bash tests/scripts/test-web1-luks-rehearsal-workflow.sh` and confirm `PASS (27/27)`.
- [ ] 3.3 Run offline Terraform checks if `terraform` is available (`fmt -check`, `init -backend=false -lockfile=readonly`, `validate`, `test` in `infra/web1-luks-rehearsal`).
- [ ] 3.4 Run all shell/fixture/vacuity gates and confirm exit `0`:
  - [ ] 3.4.1 `shellcheck infra/web1-luks-rehearsal/main.test.sh`
  - [ ] 3.4.2 `python3 scripts/lint-shell-trace-credential-refusal.py infra/web1-luks-rehearsal/cloud-init-seed.sh infra/web1-luks-rehearsal/cloud-init-adopt.sh`
  - [ ] 3.4.3 `python3 scripts/lint-shell-capture-exit.py infra/web1-luks-rehearsal/cloud-init-seed.sh infra/web1-luks-rehearsal/cloud-init-adopt.sh infra/web1-luks-rehearsal/main.test.sh`
  - [ ] 3.4.4 `python3 scripts/lint-trap-tempfile-ownership.py infra/web1-luks-rehearsal/cloud-init-seed.sh infra/web1-luks-rehearsal/cloud-init-adopt.sh infra/web1-luks-rehearsal/main.test.sh`
  - [ ] 3.4.5 `bash scripts/guard-vacuity-floor.test.sh`
  - [ ] 3.4.6 `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - [ ] 3.4.7 `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
- [ ] 3.5 Exercise Guard Contract mutation check: strip `main() { ... }; main "$@"` from `cloud-init-seed.sh` / `cloud-init-adopt.sh` -> verify `main.test.sh` goes RED -> restore -> verify GREEN.
- [ ] 3.6 Confirm scope and non-mutating invariants: only `infra/web1-luks-rehearsal/{cloud-init-seed.sh,cloud-init-adopt.sh,main.test.sh}` and `knowledge-base/project/{plans,specs}/` changed; `$0.00` spend; PR uses `Closes #15028` and `Ref #14081` (keeps `#14081` OPEN).
