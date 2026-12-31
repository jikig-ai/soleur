---
title: "Fix web1-luks-rehearsal cloud-init-{seed,adopt}.sh self-truncation before poweroff"
type: fix
date: 2026-12-30
slug: fix-15028-web1-luks-rehearsal-cloud-init-main
branch: feat-one-shot-15028-web1-luks-cloud-init-main
lane: single-domain
issue: 15028
closes: [15028]
refs: [14081]
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

# Fix web1-luks-rehearsal cloud-init-{seed,adopt}.sh self-truncation before poweroff

## Overview

Surfaced by the sibling sweep during PR #15023 (`infra/stage0-cpx32-conformance/cloud-init.sh` startup self-shred fix), both disposable Gate G1 Layer 2 LUKS rehearsal templates — `infra/web1-luks-rehearsal/cloud-init-seed.sh` and `infra/web1-luks-rehearsal/cloud-init-adopt.sh` — execute at top-level without a `main() { ... }; main "$@"` wrapper and end with:

```bash
cleanup
systemctl poweroff --no-block 2>/dev/null || echo o > /proc/sysrq-trigger
exit 0
```

Because `cleanup()` runs `shred -u /var/lib/cloud/instances/*/scripts/*`, it overwrites, truncates to 0 bytes, and unlinks the currently executing script `$0` (`/var/lib/cloud/instances/<id>/scripts/part-001`). Empirically verified in local bash reproduction (across script sizes from 127 B to 9,202 B; rendered `cloud-init-seed.sh` is 7,038 B and rendered `cloud-init-adopt.sh` is 7,931 B): after `shred -u "$0"` returns from top-level `cleanup`, bash reads from `$0`'s truncated fd, hits EOF immediately, exits `0`, and **never executes `systemctl poweroff --no-block`**.

Two compounding hygiene defects exist in the same cleanup path:
1. `cleanup()` omits `/var/lib/cloud/instances/*/obj.pkl` and `/var/lib/cloud/instances/*/cloud-config.txt`, leaving cloud-init metadata copies of `user-data` (containing `${luks_passphrase}` and `${betterstack_logs_token}`) unshredded on disk.
2. `trap cleanup EXIT` is registered *after* input validation and `mktemp` allocation, and neither script runs a pre-`apt-get` startup shred of non-`$0` cloud-init artifacts (`user-data*`, `obj.pkl`, `cloud-config.txt`, sibling `scripts/*`), leaving plaintext tokens on disk across `apt-get` and the up-to-300s volume attach poll loop (or permanently if input validation exits `1`).

This fix brings both `infra/web1-luks-rehearsal/cloud-init-seed.sh` and `infra/web1-luks-rehearsal/cloud-init-adopt.sh` to full parity with PR #15023 (`infra/stage0-cpx32-conformance/cloud-init.sh`), adds real bash execution regression tests in `infra/web1-luks-rehearsal/main.test.sh` (using real `/usr/bin/shred` on `$0` and proving `systemctl poweroff --no-block` executes *after* `$0` is shredded with zero surviving instance or `/dev/shm` temp files), and raises `MIN_CASES` in lockstep.

Strictly non-mutating: `$0.00` cloud spend, zero Hetzner/production/Doppler mutations, zero workflow dispatches. Closes `#15028` only; keeps `#14081` OPEN (`Ref #14081`).

## Research Insights

### Premise Validation
- `#15028` (`OPEN`, label `bug`): `fix(infra): wrap web1-luks-rehearsal cloud-init-{seed,adopt}.sh in main() so cleanup does not truncate $0 before poweroff` — verified via `gh issue view 15028 --json title,state,labels,body`.
- `#14081` (`OPEN`, labels `priority/p2-medium`, `domain/engineering`, `type/security`): remains OPEN (`Ref #14081` only) — verified via `gh issue view 14081 --json title,state,labels`.
- Collision pre-check (`plugins/soleur/scripts/collision-precheck.sh 15028`): returned only our own draft PR `#15042` (`headRefName: feat-one-shot-15028-web1-luks-cloud-init-main`, `isDraft: true`, `foreign=none`); zero competing PRs.
- Empirical bash reproduction confirmed top-level `shred -u "$0"` causes bash to hit EOF and skip `systemctl poweroff --no-block` with `rc=0` and empty stderr regardless of script size (tested 127 B, 2,155 B, 6,205 B, 9,202 B).
- Baseline suites verified green on `HEAD`: `infra/web1-luks-rehearsal/main.test.sh` (`PASS 33/33`, `MIN_CASES=30`), `tests/scripts/test-web1-luks-rehearsal-workflow.sh` (`PASS 27/27`), `scripts/lint-shell-trace-credential-refusal.py` (`OK: 2 scanned file(s)`), `scripts/lint-shell-capture-exit.py` (`0 new findings`), `scripts/lint-trap-tempfile-ownership.py` (`0 findings`).
- `infra/web1-luks-rehearsal/main.test.sh` is already listed in `PROMOTED_FILES` of `scripts/guard-vacuity-floor.test.sh`, so its `MIN_CASES` floor is actively mutation-tested and must remain a literal bound directly above `if [[ "$cases" -lt "$MIN_CASES" ]]; then ... exit 1; fi`.

### Preserved Anchors & Linter Constraints
- **Existing `infra/web1-luks-rehearsal/main.test.sh` column-0 and statement anchors (must remain intact):**
  - `^case "\$-" in$` (both scripts, directly below `set -uo pipefail`)
  - `^readonly BS_URL_PINNED="https://s2457081\.eu-fsn-3\.betterstackdata\.com/"$` (both scripts, kept at top-level before `main()`)
  - `^LUKS_MONITOR_PROFILE="primary"$` (`cloud-init-adopt.sh`, kept at top-level before `main()`)
  - `^[[:space:]]*-K -([[:space:]]|\\|$)` (inside `emit()`, both scripts)
  - `^[[:space:]]*shred -u ` (inside `cleanup()`, both scripts)
  - `findmnt -rn -S `, `blkid -o value -s TYPE `, `cryptsetup luksUUID `, `cryptsetup luksHeaderBackup ` (`cloud-init-adopt.sh`)
  - Zero `set -x`, `--verbose`, `--insecure`, `curl -k`, or production host/volume references.
- **Terraform `templatefile()` escaping:** All shell variable braces inside both templates must stay `$${...}` and curl `-w` format `%%{http_code}`; Terraform template variables (`${volume_id}`, `${betterstack_ingest_url}`, `${betterstack_logs_token}`, `${host_name}`, `${run_id}`, `${luks_passphrase}`, `${sentinel_hex}`, `${expected_luks_uuid}`, `${expected_header_sha256}`, `${expected_sentinel_sha256}`) remain untouched in `infra/web1-luks-rehearsal/rehearsal.tf`.
- **Fixture & tempfile ratchets in `main.test.sh`:**
  - `plugins/soleur/test/fixture-dir-operand-assert.test.sh` (P1a) requires any inline `assert_fixture_dir()` copy to be **byte-identical** to `plugins/soleur/test/test-helpers.sh`.
  - `plugins/soleur/test/fixture-relative-assert.test.sh` (P1b) requires `assert_fixture_dir "${EXEC_TMP}"` after `EXEC_TMP="$(mktemp -d)"` and `assert_fixture_dir "${out_dir}"` at the top of any helper taking a positional directory argument before writes/redirects.
  - `scripts/lint-trap-tempfile-ownership.py` requires bare `mktemp -d` (no literal `/tmp/...` base) paired with an `EXIT` trap (`trap 'rm -rf "${EXEC_TMP}"' EXIT`).
  - `scripts/lint-shell-capture-exit.py` & `shellcheck`: avoid `local x=$(...)` (SC2155) and avoid unguarded trailing `&&` in helper functions (S4 leak tail).
- **No external consumer regressions:** `infra/web1-luks-rehearsal/rehearsal.tf`, `infra/web1-luks-rehearsal/tests/rehearsal-guardrails.tftest.hcl`, `scripts/web1-luks-rehearsal-plan-shape.sh`, `.github/workflows/web1-luks-rehearsal.yml`, `tests/scripts/test-web1-luks-rehearsal-workflow.sh`, and `scripts/encryption-posture-ledger.json` require zero modifications; all content anchors cited by `scripts/encryption-posture-ledger.json` (`cryptsetup luksFormat ...`, `cryptsetup open ...`) remain verbatim inside `main()`.

### CTO Rulings Summary (see `decision-challenges.md`)
1. **Cleanup architecture (`Option A`, Ruled by CTO agent, 2026-12-30):** Initialize `KEY_FILE=""` and `HDR_FILE=""` and define parameterized `cleanup()` (`local mode="$${1:-exit}"`) + `trap 'cleanup exit' EXIT` *before* input validation; wrap the runtime body (including `mktemp` for `KEY_FILE`/`HDR_FILE`) in `main() { ... }; main "$@"`; invoke `cleanup startup` at the start of `main()` (shredding `user-data*`, `obj.pkl`, `cloud-config.txt`, and sibling `scripts/*` while skipping `[ "$${_f}" -ef "$0" ]` and skipping `KEY_FILE`/`HDR_FILE`); invoke `cleanup exit` right before `systemctl poweroff --no-block` (shredding `KEY_FILE`/`HDR_FILE` when non-empty and `-f`, plus all remaining cloud-init artifacts including `$0`).
2. **Execution regression harness seam (`Option A`, Ruled by CTO agent, 2026-12-30):** Keep `cloud-init-seed.sh` and `cloud-init-adopt.sh` 100% free of test-only env-var overrides; perform fail-closed render-time path/test substitutions inside `infra/web1-luks-rehearsal/main.test.sh`'s Python renderer (asserting every target literal is present before replacing), run with real `/usr/bin/shred`, and assert inside the `systemctl` stub that `$0` is already unlinked/shredded when `systemctl poweroff --no-block` runs.

## Observability

```yaml
liveness_signal:
  what: "Better Stack direct-POST JSON checkpoint stream (SOLEUR_WEB1_LUKS_REHEARSAL phase=seed|adopt run_id=<id> stage=start|complete) followed by clean host poweroff"
  cadence: "per manual workflow_dispatch mode=rehearse run"
  alert_target: "GitHub Actions web1-luks-rehearsal.yml rehearse job status and finalized evidence artifact"
  configured_in: "infra/web1-luks-rehearsal/cloud-init-seed.sh:emit, infra/web1-luks-rehearsal/cloud-init-adopt.sh:emit"

error_reporting:
  destination: "Better Stack Logs source 2457081 via pinned HTTPS POST (BS_URL_PINNED) and CI offline gate stdout/stderr"
  fail_loud: "SOLEUR_WEB1_LUKS_REHEARSAL phase=seed|adopt run_id=<id> stage=<stage> status=failed reason=<reason>"

failure_modes:
  - mode: "cloud-init-seed.sh or cloud-init-adopt.sh truncates $0 during cleanup before systemctl poweroff --no-block"
    observability_layer: "CI offline behavioral regression gate (infra-validation.yml validate job + web1-luks-rehearsal.yml preview job running infra/web1-luks-rehearsal/main.test.sh)"
    detection: "Real bash execution regression tests in infra/web1-luks-rehearsal/main.test.sh fail when systemctl poweroff --no-block is not invoked after real shred -u unlinks scripts/part-001"
    alert_route: "PR CI gate (infra-validation.yml) blocks merge before any live rehearsal dispatch"
  - mode: "cloud-init artifacts (obj.pkl, cloud-config.txt, user-data*, scripts/*) or /dev/shm key/header temp files survive startup, normal exit, or early validation failure"
    observability_layer: "CI offline behavioral regression gate (infra-validation.yml validate job running infra/web1-luks-rehearsal/main.test.sh)"
    detection: "Pre-apt-get file inventory and post-EXIT find checks in infra/web1-luks-rehearsal/main.test.sh fail on any surviving file"
    alert_route: "PR CI gate (infra-validation.yml) blocks merge"
  - mode: "Template path literal drifts out of sync with main.test.sh render substitutions"
    observability_layer: "CI offline behavioral regression gate (infra-validation.yml validate job)"
    detection: "Fail-closed presence assertions in main.test.sh Python render helper exit non-zero before executing bash"
    alert_route: "PR CI gate (infra-validation.yml) fails loudly with missing literal name"
  - mode: "Live rehearsal host encounters apt, attach, LUKS, or sentinel error"
    observability_layer: "Better Stack Logs source 2457081 + GitHub Actions ClickHouse poll (web1-luks-rehearsal.yml seed_poll/adopt_poll)"
    detection: "Structured status=failed event matched by seed_poll/adopt_poll ClickHouse query; trap cleanup exit shreds all local artifacts on exit 1"
    alert_route: "GitHub Actions rehearse job fails immediately and triggers unattended always() teardown job"

logs:
  where: "Better Stack Logs source 2457081 (host_name=soleur-web1-luks-rehearsal-<run_id>-{seed,adopt}, prefix SOLEUR_WEB1_LUKS_REHEARSAL); offline verification in GitHub Actions infra-validation.yml logs"
  retention: "Better Stack Logs 30-day retention; disposable host destroyed unconditionally by teardown job"

discoverability_test:
  command: bash infra/web1-luks-rehearsal/main.test.sh
  expected_output: "infra/web1-luks-rehearsal/main.test.sh: PASS"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** Zero direct runtime impact on end users — `infra/web1-luks-rehearsal/` provisions an isolated, disposable, zero-production-network rehearsal host that never touches production volumes or customer data. However, if a live rehearsal run stalls without powering off or leaves `obj.pkl`/`cloud-config.txt` unshredded on disk until teardown, it weakens operational hygiene for Gate G1 Layer 2 LUKS verification (`Ref #14081`) that underpins customer workspace at-rest encryption assurance.
- **If this leaks, the user's data / workflow / money is exposed via:** No customer data or production secrets exist on the rehearsal host; only a throwaway synthetic `random_password.web1_rehearsal_luks` passphrase and the write-only Better Stack Logs ingest token (`BS_TOKEN`) appear in user-data. Shredding `user-data*`, `obj.pkl`, `cloud-config.txt`, and sibling `scripts/*` at `cleanup startup` (before `apt-get`) and shredding `$0` + `/dev/shm` key/hdr files at `cleanup exit` (including on early validation failure) closes that credential dwell-time gap.
- **Brand-survival threshold:** `single-user incident` (conservative classification for infrastructure validating customer-workspace encryption controls; zero live customer surface touched in this PR).

## Guard Contract

### Guard 1 — `web1-luks-rehearsal` cloud-init `{seed,adopt}` execution, `$0`-shred-before-poweroff, and artifact-hygiene gate

**Property.** Rendered `infra/web1-luks-rehearsal/cloud-init-seed.sh` and `infra/web1-luks-rehearsal/cloud-init-adopt.sh` executed as `<tmp>/cloud/instances/i-test/scripts/part-001` with real `/usr/bin/shred`:
1. Shred `user-data.txt`, `obj.pkl`, `cloud-config.txt`, and sibling `scripts/part-002` during `cleanup startup` *before* `apt-get` runs while preserving `$0` (`scripts/part-001`).
2. Complete all rehearsal steps through `stage=start` and `stage=complete`, shred `KEY_FILE`, `HDR_FILE`, and `$0` (`scripts/part-001`) during `cleanup exit`, and **still execute `systemctl poweroff --no-block`** from `main()`'s in-memory AST *after* `$0` is already unlinked.
3. Leave zero files in `<tmp>/cloud/instances/i-test` and zero files in `<tmp>/shm` on happy-path exit, mid-run failure exit, and early validation failure exit.

**Assembly.** Every live Gate G1 Layer 2 rehearsal renders `cloud-init-seed.sh` (Phase A) and `cloud-init-adopt.sh` (Phase B) via `templatefile()` in `infra/web1-luks-rehearsal/rehearsal.tf`. `infra/web1-luks-rehearsal/main.test.sh` is the single per-root guard executed automatically by `.github/workflows/infra-validation.yml` (`validate` job) and `.github/workflows/web1-luks-rehearsal.yml` (`preview` and `rehearse` jobs), and its `MIN_CASES` floor is mutation-tested by `scripts/guard-vacuity-floor.test.sh`.

**Threat model.** Accidental drift removing `main() { ... }; main "$@"`, dropping `obj.pkl` or `cloud-config.txt` from `cleanup()`, moving `trap 'cleanup exit' EXIT` below validation, dropping the `[ "$${_f}" -ef "$0" ]` startup guard, or weakening `main.test.sh` assertions; residual accepted: stubbed root-only commands (`apt-get`, `findmnt`, `blkid`, `cryptsetup`, `mkfs.ext4`, `mount`, `umount`, `curl`, `systemctl`) and patched `[ -b "${DEV}" ]` -> `[ -f "${DEV}" ]` do not exercise real Hetzner block-device attach or kernel LUKS2 crypto (validated by gated live `mode=rehearse` under `Ref #14081`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Unmodified `cloud-init-seed.sh` and `cloud-init-adopt.sh` (no `main()`, no `obj.pkl`/`cloud-config.txt`, no `cleanup startup`) | RED |
| 2 | Remove `main() { ... }; main "$@"` wrapper from fixed `cloud-init-seed.sh` or `cloud-init-adopt.sh` (keeping `cleanup startup`/`exit` + `obj.pkl`/`cloud-config.txt`) so top-level `cleanup exit` truncates `$0` before `systemctl poweroff --no-block` | RED |
| 3 | Drop `obj.pkl` or `cloud-config.txt` from `cleanup()` glob | RED |
| 4 | Remove `[ "$${_f}" -ef "$0" ]` skip from `cleanup startup` | RED |
| 5 | Move `trap 'cleanup exit' EXIT` back below input validation `if` blocks | RED |
| 6 | Remove `cleanup exit` before `systemctl poweroff --no-block` (leaving `$0` on disk when `systemctl` runs) | RED |

## Files to Edit

- `infra/web1-luks-rehearsal/cloud-init-seed.sh` — initialize `KEY_FILE=""`/`HDR_FILE=""`, define parameterized `cleanup()` (adding `obj.pkl` and `cloud-config.txt` and `startup`/`exit` mode) + `trap 'cleanup exit' EXIT` before input validation, wrap runtime body (including `mktemp` for `KEY_FILE`/`HDR_FILE`, `cleanup startup`, seed steps, `cleanup exit`, `systemctl poweroff --no-block`, `exit 0`) in `main() { ... }; main "$@"`.
- `infra/web1-luks-rehearsal/cloud-init-adopt.sh` — identical hardening applied to the Phase B adopt script, preserving `^LUKS_MONITOR_PROFILE="primary"$` and all adopt invariants at top-level/in `main()`.
- `infra/web1-luks-rehearsal/main.test.sh` — add static anchors (`^main\(\) \{$`, `^main "\$@"$`, `obj.pkl` + `cloud-config.txt` in `cleanup()`), rendered `bash -n` checks for both templates, canonical `assert_fixture_dir()` + fail-closed execution regression tests for both `cloud-init-seed.sh` and `cloud-init-adopt.sh` (happy path, pre-`apt-get` shred order, `$0` shredded *before* `systemctl poweroff --no-block`, mid-run failure hygiene, early validation failure hygiene), and raise `MIN_CASES` from `30` to `48`.

## Files to Create

- `knowledge-base/project/plans/2026-12-30-fix-15028-web1-luks-rehearsal-cloud-init-main-plan.md` (this plan)
- `knowledge-base/project/specs/feat-one-shot-15028-web1-luks-cloud-init-main/tasks.md`
- `knowledge-base/project/specs/feat-one-shot-15028-web1-luks-cloud-init-main/decision-challenges.md`

## Implementation Plan

### Step 1 — TDD RED: Add Static Anchors, Rendered Syntax Checks, and Real Bash Execution Regression Suite to `infra/web1-luks-rehearsal/main.test.sh`

1. In Section 5 of `infra/web1-luks-rehearsal/main.test.sh`, add 8 new static/syntax cases:
   - `^main\(\) \{$` in `cloud-init-seed.sh` and `cloud-init-adopt.sh` (2 cases)
   - `^main "\$@"$` in `cloud-init-seed.sh` and `cloud-init-adopt.sh` (2 cases)
   - `^[[:space:]]*for _f in .*obj\.pkl.*cloud-config\.txt` in `cloud-init-seed.sh` and `cloud-init-adopt.sh` (2 cases)
   - Rendered template `bash -n` syntax validation for `cloud-init-seed.sh` and `cloud-init-adopt.sh` (2 cases)
2. Add Section 7 (`Real bash execution regression tests for cloud-init-seed.sh and cloud-init-adopt.sh`):
   - Include the **exact canonical** `assert_fixture_dir()` copied verbatim from `plugins/soleur/test/test-helpers.sh` (required by `fixture-dir-operand-assert.test.sh` arm C).
   - Allocate `EXEC_TMP="$(mktemp -d)" || { printf '[FATAL] mktemp -d failed\n' >&2; exit 2; }`, call `assert_fixture_dir "${EXEC_TMP}"`, and register `trap 'rm -rf "${EXEC_TMP}"' EXIT`.
   - Implement `run_rehearsal_fixture <phase:seed|adopt> <mode:ok|fail_crypt|fail_validate> <out_dir>`:
     - Call `assert_fixture_dir "${out_dir}"` before creating subdirectories (`cloud/instances/i-test/scripts`, `shm`, `mnt`, `dev`, `bin`).
     - Seed synthetic cloud-init files: `user-data.txt`, `obj.pkl`, `cloud-config.txt`, and sibling `scripts/part-002`.
     - Create regular file `${out_dir}/dev/vol` to stand in for the block device.
     - For `adopt` phase, pre-compute deterministic SHA-256 digests of the synthetic header payload (`synthetic-luks-header\n`) and sentinel payload (`web1-luks-rehearsal run=1000000001 token=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n`), write `${out_dir}/mnt/.web1-luks-rehearsal-sentinel`, and pass those digests into template rendering.
     - Render `cloud-init-${phase}.sh` via inline `python3` into `${out_dir}/cloud/instances/i-test/scripts/part-001` (`chmod 0755`):
       - **Fail-closed replacement assertions (CTO Item 2 ruling):** Assert each target literal (`/var/lib/cloud/instances`, `/dev/shm/rehearsal-luks-`, `/mnt/data`, `/dev/disk/by-id/scsi-0HC_Volume_12345`, `if [ -b "${DEV}" ]; then`) appears at least once in the rendered script before substituting to `${out_dir}` paths and `if [ -f "${DEV}" ]; then`; abort with non-zero exit if any literal is missing.
       - For `fail_validate` mode, substitute a deliberately mismatched `BS_URL` (`https://example.invalid/`) so input validation exits `1` before `main()`.
     - Create stub executables in `${out_dir}/bin/` (using **real** `/usr/bin/shred`, **real** `sha256sum`, **real** `python3`):
       - `apt-get`: on `install`, records `ls -1` of `${out_dir}/cloud/instances/i-test` and `scripts/` to `${out_dir}/apt_seen_files.txt`.
       - `curl`: extracts `--data-raw` payload, appends to `${out_dir}/curl_payloads.jsonl`, prints `202`, exits `0`.
       - `findmnt`: exits `0` with empty stdout.
       - `blkid`: empty stdout for `seed`, prints `crypto_LUKS` for `adopt`.
       - `cryptsetup`: handles `luksFormat` (verifies `--key-file` readable), `luksUUID` (prints `11111111-2222-3333-4444-555555555555`), `luksHeaderBackup` (writes synthetic header bytes to `--header-backup-file`), `open` (exits `1` in `fail_crypt` mode, `0` otherwise), `close` (exits `0`).
       - `mkfs.ext4`, `mount`, `umount`: exit `0`.
       - `systemctl`: records `"$*"` to `${out_dir}/systemctl_calls.txt`, AND checks whether `${out_dir}/cloud/instances/i-test/scripts/part-001` exists at the moment `systemctl` runs, writing `part001_exists=yes` or `part001_exists=no` to `${out_dir}/systemctl_state.txt` (proving `$0` was shredded *before* `systemctl poweroff --no-block` executed!).
     - Execute `PATH="${out_dir}/bin:${PATH}" bash "${out_dir}/cloud/instances/i-test/scripts/part-001" > "${out_dir}/stdout.log" 2> "${out_dir}/stderr.log"`.
   - Add 7 execution regression cases (total cases: `33 + 8 + 7 = 48`):
     - Seed happy path (`rc=0`, `stage=start` + `stage=complete status=ok`, `systemctl_calls.txt` == `poweroff --no-block`, `systemctl_state.txt` == `part001_exists=no`).
     - Seed pre-`apt-get` shred order (`user-data.txt`, `obj.pkl`, `cloud-config.txt`, `part-002` absent in `apt_seen_files.txt`; `part-001` present).
     - Seed exit hygiene (zero files in `cloud/instances/i-test` and zero files in `shm/` across both `ok` and `fail_crypt` runs; `fail_crypt` exited non-zero).
     - Adopt happy path (`rc=0`, `stage=start` + `stage=complete status=ok profile=primary mapper=/dev/mapper/workspaces ... luks_uuid_match=true header_sha256_match=true sentinel_sha256_match=true`, `systemctl_calls.txt` == `poweroff --no-block`, `systemctl_state.txt` == `part001_exists=no`).
     - Adopt pre-`apt-get` shred order (`user-data.txt`, `obj.pkl`, `cloud-config.txt`, `part-002` absent in `apt_seen_files.txt`; `part-001` present).
     - Adopt exit hygiene (zero files in `cloud/instances/i-test` and zero files in `shm/` across both `ok` and `fail_crypt` runs; `fail_crypt` exited non-zero).
     - Early validation failure (`fail_validate` for both seed and adopt): both exit `1`, zero `unbound variable` stderr lines, zero files remain in `cloud/instances/i-test` (including `$0`, `user-data.txt`, `obj.pkl`, `cloud-config.txt`, `part-002`).
3. Raise `MIN_CASES=48` directly above `if [[ "$cases" -lt "$MIN_CASES" ]]; then`.
4. Run `bash infra/web1-luks-rehearsal/main.test.sh` against unmodified `cloud-init-{seed,adopt}.sh` and verify RED failures on the new checks (confirming `systemctl poweroff --no-block` fails to execute and `obj.pkl`/`cloud-config.txt` survive).

### Step 2 — Core Implementation: Harden `cloud-init-seed.sh` and `cloud-init-adopt.sh`

In both `infra/web1-luks-rehearsal/cloud-init-seed.sh` and `infra/web1-luks-rehearsal/cloud-init-adopt.sh`:
1. Keep top-level prologue untouched: `#!/bin/bash`, header comment, `set -uo pipefail`, `case "$-" in ... exit 78 ;; esac`, `umask 077`, `unset ...`, config variable bindings (`DEV`, `MNT`, `MAPPER_NAME`, `MAPPER_DEV`, `LUKS_MONITOR_PROFILE="primary"` in adopt, `BS_URL`, `BS_TOKEN`, `HOST_LABEL`, `RUN_ID`, template vars, `readonly BS_URL_PINNED=...`).
2. Immediately after `readonly BS_URL_PINNED=...` (and **before** input validation `if` blocks), initialize `KEY_FILE=""`, `HDR_FILE=""`, define parameterized `cleanup()`, and register `trap 'cleanup exit' EXIT`:
   ```bash
   KEY_FILE=""
   HDR_FILE=""
   cleanup() {
     local mode="$${1:-exit}"
     if [ "$${mode}" != "startup" ]; then
       if [ -n "$${KEY_FILE}" ] && [ -f "$${KEY_FILE}" ]; then
         shred -u "$${KEY_FILE}" 2>/dev/null || rm -f "$${KEY_FILE}"
       fi
       if [ -n "$${HDR_FILE}" ] && [ -f "$${HDR_FILE}" ]; then
         shred -u "$${HDR_FILE}" 2>/dev/null || rm -f "$${HDR_FILE}"
       fi
     fi
     for _f in /var/lib/cloud/instances/*/user-data* /var/lib/cloud/instances/*/scripts/* /var/lib/cloud/instances/*/obj.pkl /var/lib/cloud/instances/*/cloud-config.txt; do
       [ -f "$${_f}" ] || continue
       if [ "$${mode}" = "startup" ] && [ "$${_f}" -ef "$0" ]; then
         continue
       fi
       shred -u "$${_f}" 2>/dev/null || rm -f "$${_f}"
     done
   }
   trap 'cleanup exit' EXIT
   ```
3. Keep the input validation `if` blocks and `emit()` function at top-level.
4. Immediately after `emit()`, wrap the entire post-validation runtime body in `main() { ... }` and invoke `main "$@"` on the final line:
   - First line of `main()`: `cleanup startup`
   - Next: `KEY_FILE="$(mktemp /dev/shm/rehearsal-luks-key.XXXXXX)" || ...` and `HDR_FILE="$(mktemp /dev/shm/rehearsal-luks-hdr.XXXXXX)" || ...`
   - Existing seed/adopt body (`emit start`, `apt-get`, attach wait, `findmnt`, `blkid`, LUKS ops, sentinel, `umount`, `cryptsetup close`, `emit complete`).
   - Final lines of `main()`:
     ```bash
     cleanup exit
     systemctl poweroff --no-block 2>/dev/null || echo o > /proc/sysrq-trigger
     exit 0
     }
     main "$@"
     ```

### Step 3 — Verification, Linters, and Mutation Proof

1. Run `bash infra/web1-luks-rehearsal/main.test.sh` -> confirm `PASS (48/48)`.
2. Run `bash tests/scripts/test-web1-luks-rehearsal-workflow.sh` -> confirm `PASS (27/27)`.
3. Run offline Terraform checks if `terraform` is installed (`terraform -chdir=infra/web1-luks-rehearsal fmt -check -recursive .`, `init -backend=false -input=false -lockfile=readonly`, `validate`, `test`).
4. Run all repo shell/fixture/vacuity gates:
   - `shellcheck infra/web1-luks-rehearsal/main.test.sh`
   - `python3 scripts/lint-shell-trace-credential-refusal.py infra/web1-luks-rehearsal/cloud-init-seed.sh infra/web1-luks-rehearsal/cloud-init-adopt.sh`
   - `python3 scripts/lint-shell-capture-exit.py infra/web1-luks-rehearsal/cloud-init-seed.sh infra/web1-luks-rehearsal/cloud-init-adopt.sh infra/web1-luks-rehearsal/main.test.sh`
   - `python3 scripts/lint-trap-tempfile-ownership.py infra/web1-luks-rehearsal/cloud-init-seed.sh infra/web1-luks-rehearsal/cloud-init-adopt.sh infra/web1-luks-rehearsal/main.test.sh`
   - `bash scripts/guard-vacuity-floor.test.sh`
   - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
   - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
5. Exercise Guard Contract mutation rows (temporarily strip `main() { ... }; main "$@"` on a copy / revert in-place and restore cleanly -> confirm RED then GREEN).

## Test Scenarios

- **Scenario 1 (`unit` / TDD RED -> GREEN — seed happy-path post-`$0`-shred poweroff):**
  - Given rendered `cloud-init-seed.sh` placed at `<tmp>/cloud/instances/i-test/scripts/part-001` alongside `user-data.txt`, `obj.pkl`, `cloud-config.txt`, `scripts/part-002`, with real `/usr/bin/shred` and stubbed root-only commands
  - When `bash <tmp>/cloud/instances/i-test/scripts/part-001` runs
  - Then it exits `0`, emits `stage=start` and `stage=complete status=ok` to stub `curl`, shreds `part-001` during `cleanup exit`, and *still* invokes `systemctl poweroff --no-block` with `part001_exists=no` observed inside the `systemctl` stub. (RED on unmodified script.)

- **Scenario 2 (`unit` / TDD RED -> GREEN — adopt happy-path post-`$0`-shred poweroff):**
  - Given rendered `cloud-init-adopt.sh` placed at `<tmp>/cloud/instances/i-test/scripts/part-001` with matching expected LUKS UUID, header SHA-256, and sentinel SHA-256 digests and real `/usr/bin/shred`
  - When `bash <tmp>/cloud/instances/i-test/scripts/part-001` runs
  - Then it exits `0`, emits `stage=start` and `stage=complete status=ok ... luks_uuid_match=true header_sha256_match=true sentinel_sha256_match=true`, shreds `part-001` during `cleanup exit`, and *still* invokes `systemctl poweroff --no-block` with `part001_exists=no`. (RED on unmodified script.)

- **Scenario 3 (`unit` — pre-`apt-get` credential artifact shredding on both seed and adopt):**
  - Given `user-data.txt`, `obj.pkl`, `cloud-config.txt`, and sibling `scripts/part-002` present prior to execution
  - When stub `apt-get install` runs
  - Then none of `user-data.txt`, `obj.pkl`, `cloud-config.txt`, or `part-002` exist on disk, while `part-001` is still present.

- **Scenario 4 (`unit` — zero surviving instance or `/dev/shm` files on happy-path, mid-run failure, and early validation failure):**
  - Given happy path (`ok`), mid-run LUKS failure (`fail_crypt`), and early `BS_URL` validation failure (`fail_validate`) for both `seed` and `adopt`
  - When each run exits
  - Then `find <tmp>/cloud/instances/i-test -type f` and `find <tmp>/shm -type f` are empty, and `fail_validate` stderr contains zero `unbound variable` errors.

- **Deterministic verification commands:**
  - `bash infra/web1-luks-rehearsal/main.test.sh` (expects `infra/web1-luks-rehearsal/main.test.sh: PASS (48/48)`)
  - `bash tests/scripts/test-web1-luks-rehearsal-workflow.sh` (expects `test-web1-luks-rehearsal-workflow: PASS (27/27)`)
  - `bash scripts/guard-vacuity-floor.test.sh` (expects exit `0`)
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh` (expects exit `0`)
  - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh` (expects exit `0`)

## Acceptance Criteria

- [ ] `infra/web1-luks-rehearsal/cloud-init-seed.sh` and `infra/web1-luks-rehearsal/cloud-init-adopt.sh` initialize `KEY_FILE=""`/`HDR_FILE=""`, define parameterized `cleanup()` covering `user-data*`, `scripts/*`, `obj.pkl`, and `cloud-config.txt` (skipping `[ "$${_f}" -ef "$0" ]` and temp files in `startup` mode), register `trap 'cleanup exit' EXIT` before input validation, and wrap the runtime body in `main() { ... }; main "$@"` (calling `cleanup startup` at entry and `cleanup exit` before `systemctl poweroff --no-block`).
- [ ] All existing static anchors in `infra/web1-luks-rehearsal/main.test.sh` (`^case "\$-" in$`, `^readonly BS_URL_PINNED=...`, `^LUKS_MONITOR_PROFILE="primary"$`, `-K -`, `shred -u `, adopt LUKS invariants) and Terraform `templatefile()` `$${...}` / `%%{...}` escapes remain intact.
- [ ] `infra/web1-luks-rehearsal/main.test.sh` adds static `main()`/`obj.pkl`/`cloud-config.txt` checks, rendered `bash -n` checks, and real bash execution regression tests for both `cloud-init-seed.sh` and `cloud-init-adopt.sh` proving: (a) `user-data.txt`, `obj.pkl`, `cloud-config.txt`, and sibling `part-002` are shredded before `apt-get`, (b) `systemctl poweroff --no-block` executes *after* real `shred -u` unlinks `$0` (`part001_exists=no`), (c) zero instance files and zero `/dev/shm` temp files remain on happy-path, mid-run failure, and early validation failure exits.
- [ ] `MIN_CASES` in `infra/web1-luks-rehearsal/main.test.sh` is raised from `30` to `48` (matching exact case count `48/48`) and passes `scripts/guard-vacuity-floor.test.sh`, `fixture-relative-assert.test.sh`, `fixture-dir-operand-assert.test.sh`, `shellcheck`, and all shell linters.
- [ ] Zero cloud/production mutations, `$0.00` spend; PR uses `Closes #15028` and `Ref #14081` (keeps `#14081` OPEN).

## Non-Goals

- Dispatching `.github/workflows/web1-luks-rehearsal.yml` (`mode=rehearse` or `mode=teardown_only`) or provisioning any Hetzner cloud resources (`$0.00` spend).
- Modifying `infra/web1-luks-rehearsal/rehearsal.tf`, `infra/web1-luks-rehearsal/tests/rehearsal-guardrails.tftest.hcl`, `.github/workflows/web1-luks-rehearsal.yml`, `scripts/web1-luks-rehearsal-plan-shape.sh`, or `tests/scripts/test-web1-luks-rehearsal-workflow.sh`.
- Changing any production `apps/web-platform/infra/` LUKS scripts or altering `#14081`'s OPEN state.
- Adding test-only runtime environment variable overrides inside `cloud-init-seed.sh` or `cloud-init-adopt.sh` (rejected by CTO Item 2 ruling).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "wrap infra/web1-luks-rehearsal/cloud-init-seed.sh and infra/web1-luks-rehearsal/cloud-init-adopt.sh runtime body in main() { ... }; main \"$@\" so cleanup does not truncate $0 before systemctl poweroff --no-block" | `cloud-init-seed.sh` + `cloud-init-adopt.sh` `main() { ... }; main "$@"` + pre-validation `trap 'cleanup exit' EXIT` + `cleanup startup`/`exit` parity with PR #15023 | mapped |
| 2 | "include obj.pkl and cloud-config.txt in cleanup()" | `cloud-init-seed.sh` + `cloud-init-adopt.sh` `cleanup()` glob + static/runtime assertions in `main.test.sh` | mapped |
| 3 | "add real bash execution regression tests in infra/web1-luks-rehearsal/main.test.sh verifying systemctl poweroff --no-block executes after cleanup shreds $0 and zero instance files remain on exit" | `main.test.sh` Section 7 execution suite (seed + adopt, happy/failure/validation paths, real `shred`, `part001_exists=no` inside `systemctl` stub, `MIN_CASES=48`) | mapped |
| 4 | Non-mutating guardrail ($0.00 spend, zero cloud/production mutations, always `Ref #14081`, keep `#14081` OPEN; `Closes #15028` only) | Non-Goals, Acceptance Criteria, References, PR metadata | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `infra/web1-luks-rehearsal/cloud-init-seed.sh`, `cloud-init-adopt.sh` | asks 1–2 + CTO Item 1 ruling (PR #15023 parity) | asked |
| `infra/web1-luks-rehearsal/main.test.sh` | ask 3 + CTO Item 2 ruling + `MIN_CASES` ratchet | asked |
| `knowledge-base/project/{plans,specs}/...` | planning artifacts required by pipeline | asked |

### Split Assessment

- Subsystems touched: 1 — `infra` (`infra/web1-luks-rehearsal/`, plus `knowledge-base` planning artifacts)
- Planned files: 3 code/test files (+ 3 planning docs) | Estimated changed lines: ~260
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## References

- Closes #15028 (`fix(infra): wrap web1-luks-rehearsal cloud-init-{seed,adopt}.sh in main() so cleanup does not truncate $0 before poweroff`)
- Ref #14081 (`infra(security): TLS for web-host peer deploy fan-out (:9000 deploy-peer / deploy-status) and narrow webhook.service to 127.0.0.1:9000`)
- Sibling precedent: PR #15023 (`infra/stage0-cpx32-conformance/cloud-init.sh` + `main.test.sh`)
