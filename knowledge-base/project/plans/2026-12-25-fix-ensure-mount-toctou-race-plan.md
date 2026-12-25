---
title: "fix(infra): close TOCTOU race in ensure_mount() for inngest-luks-open.sh (Ref #13777)"
type: fix
date: 2026-12-25
slug: fix-ensure-mount-toctou-race
branch: feat-one-shot-13777-ensure-mount-toctou-race
issue: 13777
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(infra): close TOCTOU race in ensure_mount() for inngest-luks-open.sh (Ref #13777)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-25
**Sections enhanced:** 10 (`Proposed Solution`, `Observability`, `Encryption Posture`, `Guard Contract`, `Infrastructure (IaC)`, `Implementation Phases`, `Acceptance Criteria`, `Domain Review`, `Test Scenarios`, `Dependencies & Risks`)
**Research agents used:** `soleur:engineering:cto` (Rule interface — 4 binding rulings), `soleur:product:cpo` (Plan Phase 2.6 `single-user incident` sign-off + CEO/business lens), `soleur:gdpr-gate` (Plan Phase 2.7 advisory audit), `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:data-integrity-guardian`, `soleur:engineering:review:test-design-reviewer`, `soleur:engineering:review:observability-coverage-reviewer`, plus local Repo & Learnings Researcher and §4.45 Verify-the-Negative pass.

### Key Improvements

1. **Closed relative nodev-source bypass under `WorkingDirectory=/` (`ensure_mount()`):** Added `[ -z "$${_em_src##/*}" ]` (leading-`/` absolute-path guard) and `--` option terminator on both `readlink -f --` calls so a relative nodev source like `dev/dm-0` can never resolve to `/dev/dm-0 == _em_rw`.
2. **Fixed Preflight Check 10 P0 in `## Observability`:** Replaced `&&`-chained `discoverability_test.command` (rejected by Preflight Step 10.5 shell-active token check) with single shell-active-free `grep -F '"inngest-luks-stage"' apps/web-platform/infra/vector.toml` (`expected_output: inngest-luks-stage`), and scoped `error_reporting.destination` accurately to Better Stack Logs source `2457081`.
3. **Eliminated 4 test-harness bugs before implementation:** (a) Captured `_REAL_MOUNT` before `SH10` scoped `PATH` override so `SH10`'s `daemon-reload` hook mounts the real mapper instead of hitting the exit-2 stub; (b) extracted post-`mount` sub-window `_EM_MOUNT` for `T1.16x1`–`T1.16x3` so pre-mount tokens cannot vacuously pass; (c) upgraded `teardown()` in `inngest-redis-luks-loopback.test.sh` to a bounded stacked-unmount loop so `SH8` cannot leak a mapper/loop on abort; (d) isolated `SH9` with `$SH_DIR/byid9` + `reopen9.sh` so `open_as` `backing_is` resolves `$L_E` without poisoning `SH10`.
4. **Added local unprivileged runtime proof (`T1.16y`) + exact floor accounting:** Added a 4-case extracted `ensure_mount()` driver in `inngest-redis-luks.test.sh` exercising empty `readlink -f`, relative `dev/dm-0`, `rc=32` benign race, and `rc=2` rejection locally without `sudo` (exact structural floor `111`; loopback projected floor `133` itemized per arm).

### New Considerations Discovered

- **Pre-existing `systemd-fsck@dev-mapper-inngest\x2dredis.service` `O_EXCL` concurrency residual on unclean reboots:** `Before=mnt-data.mount` is not transitive to `mnt-data.mount`'s `Requires=systemd-fsck@...`; documented exact `reopen_mount rc=32 top=unmounted` and `systemd-fsck@` exit-8 diagnostic signatures in `## Dependencies & Risks` and `## Observability`.
- **Canonical legal-disclosure citation in `## Encryption Posture`:** Updated `in_transit.disclosed_as` from an earlier nonexistent path under `knowledge-base/legal/` to `docs/legal/data-protection-disclosure.md` and `docs/legal/sub-processors.md` (`Better Stack, Inc.`, US processor, `AUTO` DPA verified 2026-12-16, EU storage `eu-central-1a` / `eu-fsn-3`, Chapter V EU-US DPF + EU SCCs).
- **Push-triggered workflow scope on merge:** Verified all push-triggered workflows matching `apps/web-platform/infra/**` — `apply-web-platform-infra.yml` excludes `hcloud_server.inngest` (no Terraform infra apply / Inngest host replacement), `mint-inngest-bootstrap-tag.yml` triggers as a `noop`, and `web-platform-release.yml` runs its standard `apps/web-platform/**` release/deploy on merge.
- **`guard-vacuity-floor` & `T1.17f` ordering constraints:** Loopback arms must emit hooks via `printf` (no heredocs) and omit counter words (`pass`/`fail`/`executed`) from `-lt/-le/-ge` `if` lines; `T1.17f` `_exp_ops` is order-sensitive (`fail reopen_mount` sits after `mounted at $2 via fstab` and before `fstab line healed`).

## Stack Skills

- soleur:typescript-node (applies to running `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` verification; no TS source edits planned)
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — repo-level detector match; this plan edits bash/cloud-init infra files under `apps/web-platform/infra/`, not Next.js application code)

## Overview

On Ubuntu 26.04 post-reboot (observed in live forced-race rehearsal run `51847316775`, where Phase A and Phase B passed and post-reboot capture failed with 1 `Failed to start inngest-luks-open.service` journal row), systemd's fstab-generated `mnt-data.mount` races between `open_as` / `systemctl daemon-reload` and `mount "$2"` inside `ensure_mount()` in `apps/web-platform/infra/cloud-init-inngest.yml`. Because `/etc/fstab` carries `nofail`, `systemd-fstab-generator` omits `Before=local-fs.target` on `mnt-data.mount`, so `inngest-luks-open.service`'s existing `Before=inngest-redis.service local-fs.target` does not serialize `mnt-data.mount`. When `mnt-data.mount` wins the race after `open_as` opens `/dev/mapper/inngest-redis`, `ensure_mount()`'s `mount "$2"` exits 32 (`already mounted`), triggering `fail reopen_mount` and failing `inngest-luks-open.service`.

This plan fixes both sides of the race:

1. Adds `Before=mnt-data.mount` to `inngest-luks-open.service` (`Before=inngest-redis.service local-fs.target mnt-data.mount`) to eliminate the reboot-transaction race in both directions.
2. Hardens `ensure_mount()` in `inngest-luks-open.sh` to re-verify congruent kernel-served top-layer mount identity when `mount "$2"` exits `32` (`mountpoint -q "$2"` + non-empty absolute `findmnt -no SOURCE "$2" 2>/dev/null | tail -1` + non-empty equal `readlink -f --` captures), while keeping non-32 exits, relative nodev sources, wrong-source top layers (including stacked wrong-over-right mounts), empty resolutions, and unmounted failures strictly fail-closed under `fail reopen_mount`.
3. Updates structural pins, mutation controls, and local extracted `ensure_mount()` runtime checks in `apps/web-platform/infra/inngest-redis-luks.test.sh` and adds real-device kernel loopback race arms (`SH7`–`SH10`) + stacked-mount `teardown()` hardening in `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`.

> **Issue closure guard:** Use `Ref #13777` everywhere (PR title, body, commits). Do **NOT** use `Closes #13777` — issue `#13777` closes only in PR 2 after Steps 2–4 (fleet Ubuntu 26.04 upgrade and ledger verification).

## Problem Statement / Motivation

On boot >= 2 (post-reboot), `/etc/fstab` already contains `/dev/mapper/inngest-redis /mnt/data ext4 defaults,nofail 0 2`. `systemd-fstab-generator` generates `mnt-data.mount` (`WantedBy=local-fs.target`, `Requires=systemd-fsck@dev-mapper-inngest\x2dredis.service`, `After=blockdev@dev-mapper-inngest\x2dredis.target`) with **no `Before=local-fs.target`** because of `nofail`.

When `inngest-luks-open.sh` runs at boot:

1. `open_as "$DEV" inngest-redis` invokes `cryptsetup luksOpen`, bringing up `/dev/mapper/inngest-redis`.
2. Udev notifies systemd, which asynchronously dispatches `mnt-data.mount` in parallel with `inngest-luks-open.sh`.
3. `ensure_mount "$MAPPER" /mnt/data` checks `if mountpoint -q "$2"` (false at T0), atomically rewrites `/etc/fstab`, and calls `systemctl daemon-reload`.
4. Between T0 and `mount "$2"` (T2), `mnt-data.mount` completes mounting `/dev/mapper/inngest-redis` onto `/mnt/data`.
5. `mount "$2"` fails with util-linux exit code `32` (`mount: /mnt/data: /dev/mapper/inngest-redis already mounted on /mnt/data`), triggering `fail reopen_mount 1 n/a "mount $2 failed"` and exiting `1`.
6. PID 1 logs `Failed to start inngest-luks-open.service` (`SYSLOG_IDENTIFIER=systemd`, PRIORITY 3), which fails `inngest-provision-rehearsal` post-reboot capture (`INNGEST_PROVISION_CAPTURE_VERDICT=1` via `inngest_failed_check` in `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` `count_inngest_failed` / `inngest_failed_check`) and creates a false unit-failure alarm on Ubuntu 26.04 reboots.
7. Symmetrically, if `ensure_mount()` wins the race while `mnt-data.mount` has already spawned `/bin/mount`, `mnt-data.mount` itself can exit `32` (`Failed to mount mnt-data.mount`), risking a `RequiresMountsFor=/mnt/data` failure on `inngest-redis.service`.

## Proposed Solution

### 1. Unit ordering (`apps/web-platform/infra/cloud-init-inngest.yml`, `inngest-luks-open.service` `[Unit]`)

Extend `Before=` in `inngest-luks-open.service` from:

```ini
      Before=inngest-redis.service local-fs.target
```

to:

```ini
      # Ordered before mnt-data.mount too: fstab `nofail` omits Before=local-fs.target on the
      # generated mount unit, so without this PID 1 can race mnt-data.mount against ensure_mount()
      # in both directions as soon as luksOpen brings up /dev/mapper/inngest-redis (Ref #13777).
      Before=inngest-redis.service local-fs.target mnt-data.mount
```

Measured with `systemd-fstab-generator` and `systemd-analyze --man=no verify`: zero dependency cycles. PID 1 holds `mnt-data.mount` in the boot transaction until `inngest-luks-open.service` exits, then observes `/mnt/data` mounted via `/proc/self/mountinfo` and marks `mnt-data.mount` `active (mounted)` without spawning a racing `/bin/mount`.

### 2. Fail-closed TOCTOU race recovery (`apps/web-platform/infra/cloud-init-inngest.yml`, `ensure_mount()`)

Replace the `if [ "$_em_mount" -eq 1 ]; then` branch in `ensure_mount()` (`apps/web-platform/infra/cloud-init-inngest.yml:346-352`):

```bash
        if [ "$_em_mount" -eq 1 ]; then
          mkdir -p "$2" || fail reopen_mount 1 n/a "mkdir -p $2 failed"
          _em_rc=0; mount "$2" || _em_rc=$?
          if [ "$_em_rc" -eq 0 ]; then
            emit reopen_mount 0 n/a "$1 mounted at $2 via fstab"
          else
            _em_src="$(findmnt -no SOURCE "$2" 2>/dev/null | tail -1)" || _em_src=""
            _em_rs="$(readlink -f -- "$_em_src" 2>/dev/null)" || _em_rs=""
            _em_rw="$(readlink -f -- "$1" 2>/dev/null)" || _em_rw=""
            if [ "$_em_rc" -eq 32 ] && mountpoint -q "$2" && [ -n "$_em_src" ] && [ -z "$${_em_src##/*}" ] && [ -n "$_em_rs" ] && [ -n "$_em_rw" ] && [ "$_em_rs" = "$_em_rw" ]; then
              emit reopen_mount 0 n/a "$1 already mounted at $2 (raced)"
            else
              fail reopen_mount "$_em_rc" n/a "mount $2 failed rc=$_em_rc top=$${_em_src:-unmounted}"
            fi
          fi
        else
          emit reopen_mount 0 n/a "$1 already mounted at $2 — fstab line healed"
        fi
```

Key design invariants:

- `_em_rc=0; mount "$2" || _em_rc=$?` keeps `mount "$2"` in command position after `;` (satisfying `T1.17b` `_ops_mount -eq 4` and `T1.16f`), keeps `set -euo pipefail` armed (no `|| true`, no `set +e`), and preserves the exact exit code.
- Race acceptance requires ALL seven conjuncts simultaneously: `_em_rc -eq 32`, `mountpoint -q "$2"`, non-empty top-layer `_em_src` from `findmnt -no SOURCE "$2" 2>/dev/null | tail -1` (kernel-served top layer, never shadowed `head -1`), leading-`/` absolute-path guard `[ -z "$${_em_src##/*}" ]` (blocking relative nodev mount sources such as `dev/dm-0` from resolving to `/dev/dm-0` under systemd's `WorkingDirectory=/`), non-empty `_em_rs` and `_em_rw` from `readlink -f --` (closing both `-`-prefixed flag injection and the `"" = ""` empty-compare fail-open class documented in `git-data-luks-reopen.sh` / `workspaces-luks-reopen.sh`), and `$_em_rs = $_em_rw`.
- Emits a distinct success marker `stage=reopen_mount rc=0 ... detail=$1 already mounted at $2 (raced)` so raced convergence is distinguishable in Better Stack logs from normal mount and anchor-heal paths.
- Any non-32 exit code (`1`/`2`/`16`/`126`/`127`/`137`), unmounted target, empty `findmnt`/`readlink`, relative nodev source, or wrong top-layer source fails closed via `fail reopen_mount "$_em_rc" n/a "mount $2 failed rc=$_em_rc top=$${_em_src:-unmounted}"` (exiting `1`).
- Escaping obeys Terraform `templatefile()`: bare `$` for plain variables/parameters, doubled `$${...}` ONLY for braced expansions (`$${_em_src##/*}` and `$${_em_src:-unmounted}`) — passing `T1.13`, `T1.14`, `T1.17h` (`_IND_RE` is `^`-anchored), and `templatefile-bare-dollar-guard.test.sh`.
- Whole-line `#` comments are stripped by `local.inngest_rationale_strip` before `base64gzip` (0 stored bytes); the executable delta (~340 raw bytes repeating tokens already in `ensure_mount()`) fits well inside the measured `188 B` compressed headroom above the `384 B` policy floor (`stored_bytes: 32196`, `cap: 32768`, `headroom: 572`, `floor: 384`).

### 3. Structural & Loopback Test Updates

- `apps/web-platform/infra/inngest-redis-luks.test.sh`:
  - Update `T1.17f` `_exp_ops` closed set (order-sensitive):
    1. Insert `Before=inngest-redis.service local-fs.target mnt-data.mount` immediately after `After=cryptsetup-pre.target systemd-udev-settle.service`.
    2. Replace `mount "$2" || fail reopen_mount 1 n/a "mount $2 failed"` with `_em_rc=0; mount "$2" || _em_rc=$?`.
    3. Insert `fail reopen_mount "$_em_rc" n/a "mount $2 failed rc=$_em_rc top=$${_em_src:-unmounted}"` **after** `emit reopen_mount 0 n/a "$1 mounted at $2 via fstab"` and **before** `emit reopen_mount 0 n/a "$1 already mounted at $2 — fstab line healed"`.
  - Add `[Unit]`-scoped `Before=mnt-data.mount` + `DefaultDependencies=no` pin (`T1.16w`) + mutation control (`T1.16w2`) through one shared helper `_t116w_ok <unitsec> <unitblock>`: comment-stripped `^[[:space:]]*Before=(.*[[:space:]])?mnt-data\.mount([[:space:]]|$)` on `_LUKS_OPEN_UNITSEC` (allowing `mnt-data.mount` first after `=` per Guard 1 row 5), `DefaultDependencies=no` pin, zero `inngest-luks-open.service.d` drop-ins, AND an explicit rc+count bare-reset absence check across `_LUKS_OPEN_UNIT` (`_br_rc=0; _br_n="$(printf '%s\n' "$unitblock" | grep -cE '^[[:space:]]*Before[[:space:]]*=[[:space:]]*\\?$')" || _br_rc=$?; [ "$_br_rc" -eq 1 ] && [ "$_br_n" = "0" ]` — fails closed on grep `rc=2` and avoids piped `grep -q`).
  - Extract the post-`mount` sub-window `_EM_MOUNT` from `$_EM` (lines from `_em_rc=0; mount "$2" || _em_rc=$?` up to the `else` preceding `fstab line healed`) so pre-mount `mountpoint -q` / `tail -1` / `readlink -f` / `fail reopen_mount` tokens cannot vacuously satisfy `T1.16x`. Define shared predicate `_em_race_ok <block>` checking all 7 conjuncts + `tail -1` + `readlink -f --` + `fail reopen_mount "$_em_rc"`, and drive:
    - `T1.16x1`: `_EM_MOUNT` extracts non-empty and satisfies `_em_race_ok` (includes all 7 conjuncts + `tail -1` + `readlink -f --`).
    - `T1.16x2`: `_EM_MOUNT` terminates its failure branch in `fail reopen_mount "$_em_rc"` and never swallows `mount "$2"` with `|| true` or `|| :`.
    - `T1.16x3`: Mutation controls on `_EM_MOUNT` driven through `_em_race_ok` — dropping `[ "$_em_rc" -eq 32 ]`, changing `tail -1` to `head -1`, dropping `[ -z "$${_em_src##/*}" ]`, and dropping `[ -n "$_em_rs" ]` each drive `_em_race_ok` RED.
  - Add unprivileged extracted-`ensure_mount()` behavioural driver (`T1.16y1`–`T1.16y4`, mirroring `T1.12`/`T1.16i`, <0.3s local runtime without `sudo`) driving the rendered `ensure_mount()` with strict-argv PATH fakes for:
    - `T1.16y1`: `mount` returns `32`, `mountpoint` returns `0`, `findmnt` returns `/dev/mapper/inngest-redis`, `readlink -f --` matches -> exits `0`, emits `(raced)`.
    - `T1.16y2`: `mount` returns `32`, `findmnt` returns relative `dev/dm-0` (even when `readlink -f` would resolve it to `/dev/dm-0`) -> fails closed (`rc != 0`, `reopen_mount rc=32`).
    - `T1.16y3`: `mount` returns `32`, `readlink -f --` returns empty on both sides (`"" = ""` fail-open guard) -> fails closed (`rc != 0`, `reopen_mount rc=32`).
    - `T1.16y4`: `mount` returns `2` while congruently mounted -> fails closed (`rc != 0`, `reopen_mount rc=2`).
  - Raise the anti-vacuity floor from `101` (baseline measured `102` due to 1 unit of pre-existing slack from `#13634`, now closed) to exact measured `111` (`102 + 2 [T1.16w/w2] + 3 [T1.16x1..3] + 4 [T1.16y1..4] = 111`).
- `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`:
  - Upgrade `teardown()` (`CLEAN_MOUNTS` loop) to peel stacked mounts in a bounded loop (cap 8: `while [ "$_u" -lt 8 ] && mountpoint -q "${CLEAN_MOUNTS[$i]}" 2>/dev/null; do ...; done`) so a mid-arm abort in `SH8` never leaks a mounted dm-crypt mapper or loop device.
  - Enhance `$TMPROOT/bin/systemctl` (written via `printf`, NO heredocs per `guard-vacuity-floor`) with an opt-in hook: when `${INNGEST_TEST_SYSTEMCTL_HOOK:-}` is set and executable and `$1 = daemon-reload`, run `"$INNGEST_TEST_SYSTEMCTL_HOOK" || exit $?` FIRST and only on success create `"${INNGEST_TEST_SYSTEMCTL_HOOK}.fired"` (so a broken hook fails visibly at `reopen_fstab` instead of stamping `.fired`). Inert on all existing arms (`SH1`–`SH6`).
  - Add real-kernel loopback arms (`printf`-generated hooks, zero heredocs, zero counter words `pass`/`fail`/`executed` on `-lt/-le/-ge` `if` lines):
    - **SH7 (+5 assertions — benign congruent TOCTOU race -> rc=0):** Hook runs real `mount /dev/mapper/inngest-redis "$SH_DIR/mnt"`. Asserts: (1) `${SH7_HOOK}.fired` exists, (2) `reopen.sh` exits `0`, (3) `mountpoint -q "$SH_DIR/mnt"` + top-layer `findmnt -no SOURCE | tail -1` resolves via `readlink -f` to mapper + `$SH_DIR/mnt/canary` readable, (4) logger recorded `stage=reopen_mount rc=0` with `(raced)`, (5) `fstab_count == 1`.
    - **SH8 (+4 assertions — stacked wrong-top `rc=32` race -> rc != 0):** Hook mounts real `/dev/mapper/inngest-redis` `-o ro` at `$SH_DIR/mnt` then stacks real `mount -t tmpfs tmpfs "$SH_DIR/mnt"` on top (`-o ro` guarantees Linux kernel `sget_fc`/`get_tree_bdev` returns `EBUSY` `rc=32` when `mount "$2"` attempts `rw`). Asserts: (1) `${SH8_HOOK}.fired` exists AND captured `_sh8_stack="$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null || true)"` proves `_sh8_bot=/dev/mapper/inngest-redis` (`sed -n '1p'`) and `_sh8_top=tmpfs` (`tail -1`, `top != bottom`, no `| head -1` SIGPIPE), (2) `reopen.sh` exits non-zero, (3) logger recorded `stage=reopen_mount rc=32` with `top=tmpfs`, (4) bounded double-`umount` cleanup leaves `! mountpoint -q "$SH_DIR/mnt"` before `cryptsetup close inngest-redis`.
    - **SH9 (+3 assertions — genuine unmounted `rc=32` failure -> rc != 0):** Isolate with `$SH_DIR/byid9` (`ln -sf "$L_E" "$SH_DIR/byid9/scsi-0HC_Volume_${LUKS_ID}"`) + `render_reopen "$SH_DIR/byid9" "$SH_DIR/mnt" "$SH_FSTAB" "$SH_DIR/reopen9.sh"` so `open_as` `backing_is` validates `$L_E` without touching `$SH_DIR/byid`. Open `$L_E` as `inngest-redis` (unformatted LUKS mapper). Asserts: (1) `reopen9.sh` exits non-zero, (2) `! mountpoint -q "$SH_DIR/mnt"`, (3) logger recorded `stage=reopen_mount rc=32` with `top=unmounted`. Close `inngest-redis` after `SH9`.
    - **SH10 (+4 assertions — non-32 exit code while congruently mounted -> rc != 0):** Capture `_REAL_MOUNT="$(command -v mount)"` before creating `$SH10_BIN`. Hook invokes `"$_REAL_MOUNT" /dev/mapper/inngest-redis "$SH_DIR/mnt"` by absolute path (preventing `$SH10_BIN/mount` from intercepting the hook!). `$SH10_BIN/mount` validates exact argv (`[ "$#" -eq 1 ] && [ "$1" = "$SH_DIR/mnt" ]`, else exits `64`), stamps `$SH_DIR/sh10-mount.fired`, and exits `2`. Invoke `reopen.sh` with inline `PATH="$SH10_BIN:$PATH"` (never `export PATH` so `GUARD` States A–G stay clean). Asserts: (1) `${SH10_HOOK}.fired` and `$SH_DIR/sh10-mount.fired` both exist, (2) `reopen.sh` exits non-zero, (3) `mountpoint -q "$SH_DIR/mnt"` AND top layer is `/dev/mapper/inngest-redis` (proves `rc=2` failed closed *while congruently mounted*, not unmounted), (4) logger recorded `stage=reopen_mount rc=2`. Unmount `$SH_DIR/mnt` and `cryptsetup close inngest-redis` after `SH10`.
  - Update the anti-vacuity floor in BOTH `unavailable()` and tail from `117` to projected `136` (`117 + 5 [SH7] + 4 [SH8] + 3 [SH9] + 4 [SH10] + 3 [SH11] = 136`, with per-arm accounting comment, confirmed on the privileged `deploy-script-tests-fixed` CI run).

## CTO Rulings

All technical forks were delegated to `soleur:engineering:cto` (Rule interface) and recorded in `knowledge-base/project/specs/feat-one-shot-13777-ensure-mount-toctou-race/decision-challenges.md`:

- **Item 1 (Unit ordering):** Ruled by CTO agent, 2026-12-25: ADD `Before=mnt-data.mount` to `inngest-luks-open.service` alongside the `ensure_mount()` fix, update `T1.17f` `_exp_ops`, and add a `[Unit]`-scoped structural pin — measured via `systemd-fstab-generator` and `systemd-analyze --man=no verify` (zero cycles; closes the symmetric race direction).
- **Item 2 (Exit-code & shell shape):** Ruled by CTO agent, 2026-12-25: Gate race recovery strictly on `_em_rc -eq 32` + `mountpoint -q "$2"` + non-empty `findmnt -no SOURCE "$2" 2>/dev/null | tail -1` + non-empty equal `readlink -f` captures; require `_em_rc=0; mount "$2" || _em_rc=$?` to preserve `T1.17b` and `set -euo pipefail`. (Deepen-plan SpecFlow P1-3 further tightened with leading-`/` `[ -z "$${_em_src##/*}" ]` + `readlink -f --`.)
- **Item 3 (Sibling sites):** Ruled by CTO agent, 2026-12-25: All six sibling LUKS/mount sites in `apps/web-platform/infra/` are verified immune to this reboot TOCTOU failure mode and remain out of scope.
- **Item 4 (Threshold & loopback evidence bar):** Ruled by CTO agent, 2026-12-25: Brand-survival threshold is `single-user incident` (matching `ADR-282` frontmatter `brand_survival_threshold`); loopback race tests (`SH7`–`SH9`, plus review-hardened `SH11`) must use real dm-crypt + real kernel `mount`/`findmnt`/`mountpoint`/`readlink` via a `systemctl` `daemon-reload` hook, reserving a scoped `mount` PATH wrapper strictly for the `SH10` non-32 exit negative control.

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#13777`:** Verified `OPEN` via `gh issue view 13777 --json state,title,closedByPullRequestsReferences` (`closedByPullRequestsReferences: []`). Epic `#13780` verified `OPEN`. PR `#14710` verified `OPEN` draft on branch `feat-one-shot-13777-ensure-mount-toctou-race`.
- **Collision pre-check:** `collision-precheck.sh 13777` found no competing PRs targeting `ensure_mount()` or `inngest-luks-open.service`.
- **Target symbols:** Verified `ensure_mount()` and `inngest-luks-open.service` `write_files` entry exist in `apps/web-platform/infra/cloud-init-inngest.yml` on branch `HEAD` (`origin/main` ancestor `c0cb3fbf69`, Ubuntu 26.04 upgrade PR `#14601`).
- **Live rehearsal failure:** Verified via `gh run view 51847316775 --log-failed`: job `rehearse` failed in step `Observe the latch holding across the reboot (capture post-reboot)` with `VIOLATION: 1 'Failed to start (inngest|vector|soleur-inngest)*' journal row(s)` and `INNGEST_PROVISION_CAPTURE_VERDICT=1`.
- **ADR corpus:** Checked `ADR-100`, `ADR-142`, `ADR-257`, `ADR-282` — none reject `Before=mnt-data.mount` or post-`rc=32` mount congruence verification; `ADR-282` frontmatter `brand_survival_threshold` pins `single-user incident`.
- **Baseline structural suite & user_data budget:** `PU_TIERB=0 bash apps/web-platform/infra/inngest-redis-luks.test.sh` passes (`102 passed, 0 failed`, floor `101`); `PU_TIERB=0 bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` passes (`102 pass, 0 fail`); `bash apps/web-platform/infra/inngest-userdata-budget.sh --json` reports `stored_bytes: 32196`, `cap: 32768`, `headroom: 572`, `floor: 384` (188 B compressed margin above floor).

### Property List (Phase 0.6b)

1. On reboot, `inngest-luks-open.service` and systemd's fstab-generated `mnt-data.mount` do not race in either direction (neither fails with `already mounted` exit `32`).
2. If `mount "$2"` inside `ensure_mount()` encounters a concurrent mount race (`rc=32`), it succeeds (exit `0`, emits raced-mount marker) iff `$2` is mounted with kernel-served absolute top layer (`findmnt -no SOURCE "$2" | tail -1`) resolving via non-empty `readlink -f --` to `$1`, while keeping `/etc/fstab` at exactly one canonical line.
3. Any non-32 `mount` failure, unmounted target, relative nodev source, empty `findmnt`/`readlink` resolution, or wrong-source top layer (including a stacked wrong-over-right mount) fails closed under `stage=reopen_mount` with non-zero exit status.
4. Structural guards + local extracted behavioural checks (`inngest-redis-luks.test.sh`), real-device loopback tests (`inngest-redis-luks-loopback.test.sh`), and the `user_data` byte budget (`inngest-userdata-budget.sh`, `cloud-init-user-data-size.test.ts`) pin the fix and reject regressions without weakening any existing invariant.

### Cut List (Phase 0.6b)

- **Sibling host mount/reopen edits (`git-data-luks-reopen.sh`, `workspaces-luks-reopen.sh`, `cloud-init-registry.yml`, `git-data-bootstrap.sh`, `workspaces-luks-provision.sh`, first-boot `runcmd` LUKS stage)** → Property 1/2 → Already covered / immune by construction (PID-1 `systemctl start`, fail-open zot script, or first-boot-before-fstab ordering; CTO Ruling Item 3). Cut before design.
- **External flock/lockfile wrapper or extra systemd unit** → Property 1/2 → Native systemd `Before=mnt-data.mount` + in-place post-`rc=32` congruence check in `ensure_mount()` buy Properties 1–3 with ~85 B compressed cost vs. risking the 188 B user_data floor margin. Cut.

### Key Repo & Institutional Learning Constraints

- **User_data budget ceiling (`inngest-userdata-budget.sh` + `cloud-init-user-data-size.test.ts` `INNGEST_GZIP_BUDGET`):** Only `188 B` compressed headroom above the `384 B` floor (`32196 B` stored vs `32768 B` cap; `INNGEST_GZIP_BUDGET = 32_300`). Keep code concise; comments are stripped for free by `local.inngest_rationale_strip`.
- **Terraform escaping (`templatefile-bare-dollar-guard.test.sh`, `T1.13`, `T1.14`):** Use bare `$var` / `$?`, never `$$var` or `$$?`; use `$${...}` ONLY for braced expansions (`$${_em_src##/*}`, `$${_em_src:-unmounted}`).
- **Cross-repo unit pins:** Preserve `SyslogIdentifier=inngest-luks-stage` (`journald-config.test.sh`), `[Install] WantedBy=multi-user.target` (`git-data-luks-reopen.test.sh`), unit name `"inngest-luks-open.service"` (`inngest-flip-token.test.sh`), and section-scoped `ConditionPathExists=`/`EnvironmentFile=` with no bare resets (learning `2026-10-11-a-unit-file-content-pin-must-model-systemds-parser-not-the-files-bytes.md`).
- **Deterministic race testing (learning `2026-11-03-a-mutation-row-that-depends-on-a-race-needs-a-forced-path-not-more-runs.md`):** Inject the race deterministically at the `systemctl daemon-reload` boundary and assert the injection hook fired (only stamped after hook exit 0).
- **Stacked-mount testing (learnings `2026-09-18`, `2026-12-07`):** Always use `findmnt -no SOURCE "$2" | tail -1` (oldest-first stack order), assert `top != bottom` in stacked-mount fixtures (never stack X on X), and peel stacked mounts in a bounded loop inside `teardown()`.
- **Pipefail / `grep -q` ban (`inngest-redis-luks.test.sh`, `2026-10-11` learning):** Never pipe into `grep -q` under `set -o pipefail` (SIGPIPE 141 flips negative asserts fail-open); use `grep -c` redirected to `>/dev/null` or direct file greps.
- **No heredocs / counter words on arm `if` lines (`guard-vacuity-floor`):** Write loopback hooks via `printf`, never `<<EOF`, and keep `pass`/`fail`/`executed` off `-lt/-le/-ge` `if` lines.
- **No-fallback batch edit safety (learning `heredoc-python-replace-silently-no-ops-20261013.md`):** Re-read every edited hunk and replay rendered scripts locally (`bash -n`) before claiming green.

### Precedent-Diff Check (§4.4) & Verify-the-Negative (§4.45)

- **Precedent-Diff (§4.4):** Atomic fstab install (`mktemp` + `chmod 0644` + `mv -f`) and non-empty `readlink -f` guards mirror the repo's canonical forms in `apps/web-platform/infra/git-data-luks-reopen.sh` (`phase identity`) and `apps/web-platform/infra/workspaces-luks-reopen.sh` (`phase identity`), adding leading-`/` and `--` hardening because `ensure_mount()` reads kernel `findmnt` sources that can be nodev names under `WorkingDirectory=/`.
- **Verify-the-Negative (§4.45):** All 11 negative safety claims were audited against live worktree files; 10 confirmed, 1 narrow contradiction caught (`dev/dm-0` relative nodev source under `WorkingDirectory=/` — closed by `[ -z "$${_em_src##/*}" ]` + `readlink -f --`), and 3 stale line numbers in `inngest-host.tf` replaced with symbol anchors.

## Technical Considerations

- **Architecture / C4 check (Phase 2.10):** No architectural decision changes — no ownership/tenancy boundary move, no new substrate, no reversal of ADR-142 or ADR-282. All three C4 files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were inspected in full: external actor elements, external systems (`hetzner`, `betterstack`, `sentry`, `doppler`), containers (`platform.infra.inngest`, `platform.infra.inngestRedis`), and access edges are unchanged. `c4-count-parity.test.sh` passed (`Passed: 13, Failed: 0`). No ADR or C4 edit required.
- **Security considerations:** Closing the TOCTOU race must NEVER fail open on wrong-source mounts, stacked wrong-top mounts, relative nodev sources, empty `readlink -f` comparisons, or non-32 `mount` errors. All seven conjuncts in `ensure_mount()` enforce fail-closed source identity. (Pre-existing `cloud-init-inngest.yml:324` in the pre-mount umount loop lacks non-empty capture guards; noted as out-of-scope pre-existing to protect the 188 B user_data floor margin.)
- **Performance / Payload budget:** Both `inngest-userdata-budget.sh` (real Terraform `base64gzip` with 384 B floor) and `cloud-init-user-data-size.test.ts` (`INNGEST_GZIP_BUDGET = 32_300`) must stay green without re-baselining any budget ceiling.
- **Standing local constraint:** Always run local test commands with `PU_TIERB=0`.

## Infrastructure (IaC)

### Terraform changes

- **Modified template:** `apps/web-platform/infra/cloud-init-inngest.yml` (rendered via `templatefile()` in `apps/web-platform/infra/inngest-host.tf` `local.inngest_user_data_plain` and `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf`).
- **New `.tf` resources / providers / variables:** None. No new Doppler secrets, no new `TF_VAR_*` inputs, no provider version changes.

### Apply path

- **Selected path:** Cloud-init-only template edit delivered via immutable server replacement (`apply_target=inngest-host-replace` dispatch in `.github/workflows/apply-web-platform-infra.yml` during the planned Wave 3 Ubuntu 26.04 rollout, `Ref #13777`), validated first on an ephemeral rehearsal host via `.github/workflows/inngest-provision-rehearsal.yml` (zero prod impact).
- **Merge-time workflow triggers (verified across all `on.push.paths` workflows):**
  - `.github/workflows/apply-web-platform-infra.yml`: fires on `apps/web-platform/infra/**`, but its push `-target=` allowlist excludes `hcloud_server.inngest` — **no Terraform prod infra mutation and no Inngest host replacement occur on merge**.
  - `.github/workflows/mint-inngest-bootstrap-tag.yml`: matches `apps/web-platform/infra/inngest*` (hit by `inngest-redis-luks*.test.sh`) and resolves its `Decide` job as a `noop` (no staged bootstrap carriers, pins, or Dockerfile change).
  - `.github/workflows/web-platform-release.yml`: matches `apps/web-platform/**` (does not exclude `apps/web-platform/infra/`), so merging triggers the standard web-platform release/deploy workflow on the app tier.

### Host fan-out

- Not applicable — this change introduces zero `terraform_data` SSH provisioners and affects only `cloud-init-inngest.yml` (the dedicated Inngest singleton host). All sibling hosts (`web-1`, `web-2`, `git-data`, `registry`, `bastion`, `grok-dogfood`) were audited under CTO Ruling Item 3 and do not share this reboot TOCTOU failure mode.

### Distinctness / drift safeguards

- `hcloud_server.inngest` intentionally omits `user_data` from `lifecycle.ignore_changes` (only `[ssh_keys]` is ignored in `apps/web-platform/infra/inngest-host.tf`), so `user_data` diff remains visible to drift detection and `inngest-host-replace`.
- `hcloud_server.inngest` `lifecycle.precondition` (`apps/web-platform/infra/inngest-host.tf`) enforces `length(local.inngest_user_data_b64gz) <= 32768 && startswith(local.inngest_user_data_plain, "#cloud-config\n")` at plan time; `inngest-userdata-budget.sh` enforces the 384 B headroom floor at PR time.

### Vendor-tier reality check

- No new vendor resources or tier-gated APIs are created.

## Downtime & Cutover

- **Offline-inducing operation:** None on the Inngest host at PR merge (`apply-web-platform-infra.yml` push-apply `-target=` allowlist excludes `hcloud_server.inngest`; `mint-inngest-bootstrap-tag.yml` resolves `noop`; `web-platform-release.yml` runs its normal zero-downtime web-platform release/deploy).
- **Production delivery:** Bundled into the planned Wave 3 Ubuntu 26.04 `inngest-host-replace` maintenance window (`Ref #13777`), preceded by a green ephemeral `inngest-provision-rehearsal.yml` run on Ubuntu 26.04. Because `hcloud_server.inngest` is a single-writer OSS Inngest singleton (ADR-100), blue-green active-active replacement is disallowed by single-writer topology; bundling this fix into the planned Wave 3 replace adds zero additional replacement windows or downtime beyond `#13777`.
- **Rollback:** Standard git revert PR on `main` (prior to Wave 3 replace) or re-running `inngest-host-replace` from the reverted commit.

## User-Brand Impact

- **If this lands broken, the user experiences:** Armed reminders and scheduled agent routines either stop firing (if `inngest-luks-open.service` fails closed on reboot and `inngest-redis-mount-guard.sh` refuses to start Redis) OR user prompts/agent run state land unencrypted on the ephemeral root disk / wrong volume (if `ensure_mount()` fails open on a wrong-source or unmounted race), causing data loss on the next host replace and violating Soleur's LUKS-at-rest guarantee for the sole-copy Redis AOF store (`ADR-282`).
- **If this leaks, the user's data / workflow is exposed via:** Plaintext Redis AOF payloads (armed reminders, job/workflow event payloads) landing on the unencrypted root filesystem or a wrong block device if a race-recovery check accepted a non-congruent mount, relative nodev source, or empty `readlink -f` comparison.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Ruled by CTO agent, 2026-12-25 (`decision-challenges.md` Item 4): `cloud-init-inngest.yml` governs the sole-copy LUKS-encrypted Redis AOF store (`hcloud_volume.inngest_redis_luks`, `ADR-282` frontmatter pins `brand_survival_threshold: single-user incident` with no backup/replica), so a single fail-open mount defect exposes or loses user workflow state and breaks encryption-at-rest compliance. CPO plan-time sign-off GRANTED (2026-12-25); `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: "Hourly SOLEUR_INNGEST_SERVER_PROBE (host_role=dedicated, data_mount_devid) + 60s betteruptime_heartbeat.inngest_prd + betteruptime_heartbeat.inngest_server_probe dead-man switch + post-reboot inngest-provision-rehearsal-capture.sh (INNGEST_PROVISION_CAPTURE_VERDICT=0)"
  cadence: "60s (inngest_prd heartbeat), 3600s (inngest_server_probe + dead-man heartbeat), per-rehearsal-run (capture)"
  alert_target: "Better Stack incident email + push (operator)"
  configured_in: "apps/web-platform/infra/uptime-alerts.tf (betteruptime_heartbeat.inngest_server_probe), apps/web-platform/infra/inngest.tf (betteruptime_heartbeat.inngest_prd), apps/web-platform/infra/betterstack-logs-alerts.tf (logtail_exploration_alert.inngest_luks_wrong_volume), apps/web-platform/infra/inngest-redis.service (RequiresMountsFor=/mnt/data)"

error_reporting:
  destination: "Better Stack Logs source 2457081 via Vector journald shipper (Layer 3: apps/web-platform/infra/vector.toml Source 1 PRIORITY 3/4 + Source 4 SYSLOG_IDENTIFIER=inngest-luks-stage); Better Stack heartbeats/alerts (inngest_prd, inngest_luks_wrong_volume). First-boot provisioning faults additionally reach Sentry via sentry_alert.inngest_provision_failure/degraded (apps/web-platform/infra/sentry/issue-alerts.tf)."
  fail_loud: "ensure_mount() logs SOLEUR_INNGEST_LUKS_STAGE stage=reopen_mount rc=<rc> detail=mount /mnt/data failed rc=<rc> top=<src|unmounted> via logger -t inngest-luks-stage and exits 1 -> PID 1 logs Failed to start inngest-luks-open.service -> inngest-redis-mount-guard.sh refuses Redis start -> inngest_prd heartbeat + inngest_luks_wrong_volume alert page"

failure_modes:
  - mode: "ensure_mount() hits benign rc=32 TOCTOU race with mnt-data.mount and converges on congruent top-layer mount"
    detection: "Layer 3 (Vector journald shipper, apps/web-platform/infra/vector.toml Source 4 allowlist for inngest-luks-stage — traced through pii_scrub_string with zero mangling/drops) ships SOLEUR_INNGEST_LUKS_STAGE stage=reopen_mount rc=0 detail=/dev/mapper/inngest-redis already mounted at /mnt/data (raced); Layer 6 (workflow run log in inngest-provision-rehearsal.yml post-reboot capture) confirms 0 Failed to start inngest-luks-open.service rows"
    alert_route: "No page (healthy converged boot); raced detail remains queryable in Better Stack for frequency monitoring"
  - mode: "ensure_mount() fails closed on non-32 exit code, unmounted target, relative nodev source, empty readlink/findmnt, or wrong-source/stacked-wrong-top mount"
    detection: "Layer 3 (Vector journald shipper, apps/web-platform/infra/vector.toml Source 4 inngest-luks-stage + Source 1 systemd PRIORITY 3) ships SOLEUR_INNGEST_LUKS_STAGE stage=reopen_mount rc=<rc> and Failed to start inngest-luks-open.service; inngest-redis-mount-guard.sh refuses Redis start, tripping betteruptime_heartbeat.inngest_prd and logtail_exploration_alert.inngest_luks_wrong_volume; Layer 6 (workflow run log) fails inngest-provision-rehearsal capture with INNGEST_PROVISION_CAPTURE_VERDICT=1"
    alert_route: "Operator email + push via Better Stack (inngest_prd heartbeat within 90s; inngest_luks_wrong_volume within 90min) + GHA rehearsal failure annotation"
  - mode: "ensure_mount() fails during atomic /etc/fstab rewrite or systemctl daemon-reload"
    detection: "Layer 3 (Vector journald shipper, apps/web-platform/infra/vector.toml Source 4 inngest-luks-stage + Source 1 systemd PRIORITY 3) ships SOLEUR_INNGEST_LUKS_STAGE stage=reopen_fstab rc=1 and Failed to start inngest-luks-open.service; prior /etc/fstab remains intact via same-dir mktemp + mv -f"
    alert_route: "Operator email + push via Better Stack (inngest_prd heartbeat + inngest_luks_wrong_volume) + GHA rehearsal failure annotation"
  - mode: "Before=mnt-data.mount regression or unclean-reboot systemd-fsck@dev-mapper-inngest\\x2dredis.service O_EXCL overlap"
    detection: "Layer 3 (Vector journald shipper, apps/web-platform/infra/vector.toml Source 1 SYSLOG_IDENTIFIER=systemd PRIORITY 3 + Source 4 inngest-luks-stage) ships Failed to mount mnt-data.mount / systemd-fsck@ exit 8 or stage=reopen_mount rc=32 top=unmounted; inngest-redis.service RequiresMountsFor=/mnt/data blocks Redis start, tripping betteruptime_heartbeat.inngest_prd"
    alert_route: "Operator email + push via Better Stack (inngest_prd heartbeat within 90s; inngest_luks_wrong_volume within 90min)"

logs:
  where: "journald (SYSLOG_IDENTIFIER=inngest-luks-stage and SYSLOG_IDENTIFIER=systemd) shipped off-box via Vector (apps/web-platform/infra/vector.toml Source 4 + Source 1) to Better Stack Logs source 2457081 (eu-fsn-3)"
  retention: "Better Stack Logs configured source retention (90 days, queryable without SSH via scripts/betterstack-query.sh); host journald persistent under /var/log/journal"

discoverability_test:
  command: grep -F '"inngest-luks-stage"' apps/web-platform/infra/vector.toml
  expected_output: inngest-luks-stage
```

## Encryption Posture

This change does not introduce a new persistent data store or cross-component network connection; it hardens the boot-reopen mount path (`inngest-luks-open.service` / `ensure_mount()`) for the existing sole-copy LUKS store documented in `scripts/encryption-posture-ledger.json` (`hcloud_volume.inngest_redis_luks`). Posture restated from the ledger for Phase 2.11 / deepen-plan §4.10 compliance:

```yaml
at_rest:
  - store: hcloud_volume.inngest_redis_luks
    mechanism: luks
    evidence: "apps/web-platform/infra/inngest-redis-luks.tf (hcloud_volume.inngest_redis_luks + random_password.inngest_redis_luks + doppler_secret.inngest_redis_luks_key); apps/web-platform/infra/cloud-init-inngest.yml (luksFormat aes-xts-plain64 512-bit + inngest-luks-open.sh ensure_mount); scripts/encryption-posture-ledger.json (inngest_redis_luks)"
    defends_against: "Seized or RMA'd Hetzner block volume media or raw detached volume snapshots read without the LUKS passphrase"
    does_not_defend: "Compromised root on the unlocked running host, joint seizure of the unencrypted root disk (/etc/default/inngest-luks cached passphrase) alongside the volume, or compromise of a credential holding soleur-inngest/prd read access or Terraform state (recorded in scripts/encryption-posture-ledger.json and ADR-282)"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:hourly SOLEUR_INNGEST_SERVER_PROBE proves device binding (data_mount_devid) while cipher identity is statically resolved by scripts/lint-encryption-posture.py (see scripts/encryption-posture-ledger.json)"
in_transit:
  - connection: "inngest-host (Vector Source 4 inngest-luks-stage) -> Better Stack Logs (s2457081.eu-fsn-3.betterstackdata.com)"
    enforced_at: "apps/web-platform/infra/vector.toml ([sinks.betterstack] uri = https://s2457081.eu-fsn-3.betterstackdata.com/)"
    tls: "HTTPS (TLS 1.2+ via Vector default rustls/openssl client)"
    cert_verification: on
    does_not_defend: "Compromise of Better Stack ingest infrastructure or an already-leaked BETTERSTACK_LOGS_TOKEN"
    disclosed_as: "docs/legal/data-protection-disclosure.md and docs/legal/sub-processors.md (Better Stack, Inc., US processor with AUTO DPA verified 2026-12-16, EU log storage eu-central-1a / eu-fsn-3, Chapter V EU-US DPF + EU SCCs)"
```

## Guard Contract

### Guard 1 — `inngest-luks-open.service` `[Unit]` Ordering Pin (`T1.16w`, `T1.16w2`)

**Property.** `inngest-luks-open.service` declares `Before=mnt-data.mount` inside its `[Unit]` section with no bare `Before=` reset line anywhere in the unit block, serializing the reboot transaction against the fstab-generated mount unit.

**Assembly.** Extracted structurally from the `/etc/systemd/system/inngest-luks-open.service` `write_files` entry in `apps/web-platform/infra/cloud-init-inngest.yml` via the existing section-bounded extractors `_LUKS_OPEN_UNIT` and `_LUKS_OPEN_UNITSEC` (`apps/web-platform/infra/inngest-redis-luks.test.sh`), evaluated through a single shared helper `_t116w_ok` (comment-stripped `^[[:space:]]*Before=(.*[[:space:]])?mnt-data\.mount([[:space:]]|$)` + `DefaultDependencies=no` on `_LUKS_OPEN_UNITSEC` + file-wide bare `Before=` reset absence across `_LUKS_OPEN_UNIT` + zero `.service.d` drop-ins), plus the whole-template closed-set device/mount line inventory `T1.17f` (`_norm_code` + `_OPS_TOK`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `mnt-data.mount` from `Before=` in `inngest-luks-open.service` `[Unit]` | RED (`T1.16w`, `T1.16w2`, `T1.17f`) |
| 2 | Move `Before=mnt-data.mount` into `[Service]` instead of `[Unit]` (systemd ignores unknown lvalue) | RED (`T1.16w` — `[Unit]`-scoped extractor sees absence) |
| 3 | Add a second bare `Before=` reset line inside `inngest-luks-open.service` after the compliant `Before=` line (clears the directive list) | RED (`T1.16w` bare-reset absence check) |
| 4 | Harness dispatch check: break `_LUKS_OPEN_UNITSEC` extraction or delete the `T1.16w` arm | RED (`T1.15a` extraction guard + anti-vacuity floor `executed < 111`) |
| 5 | Must-PASS non-canonical input: reorder targets on the `Before=` line (`Before=mnt-data.mount inngest-redis.service local-fs.target`) | PASS (`_t116w_ok` matches `Before=(.*[[:space:]])?mnt-data\.mount([[:space:]]\|$)` in comment-stripped `[Unit]`; `T1.17f` separately pins exact line) |

### Guard 2 — `ensure_mount()` Fail-Closed TOCTOU Race Recovery (`T1.16x1`–`T1.16x3`, `T1.16y1`–`T1.16y4`, `SH7`–`SH10`)

**Property.** On a failed `mount "$2"` inside `ensure_mount()`, convergence succeeds (exit `0`) if and only if `_em_rc -eq 32` AND `$2` is a mountpoint whose kernel-served absolute top layer (`findmnt -no SOURCE "$2" | tail -1` starting with `/`) resolves via non-empty `readlink -f --` to `$1`; every non-32 exit, unmounted state, relative nodev source, empty resolution, or wrong top layer fails closed under `fail reopen_mount "$_em_rc"`.

**Assembly.** Structural half extracts the post-`mount` sub-window `_EM_MOUNT` from `$_EM` (`apps/web-platform/infra/cloud-init-inngest.yml` `/usr/local/bin/inngest-luks-open.sh`) and drives both positive checks and mutations through one shared predicate `_em_race_ok`, paired with whole-template `T1.17b` (`_ops_mount -eq 4`) and `T1.17f` closed-set (no second `mount` site can bypass `ensure_mount()`). Local unprivileged behavioural half (`T1.16y1`–`T1.16y4`) extracts and executes the rendered `ensure_mount()` directly against strict-argv PATH stubs to cover empty `readlink` and relative `dev/dm-0` at runtime. Privileged loopback half (`SH7`–`SH10` in `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`) renders verbatim `inngest-luks-open.sh` via `render_reopen` and drives real dm-crypt + real kernel `mount`/`findmnt`/`mountpoint`/`readlink` with an in-window `systemctl daemon-reload` race hook.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Relax `[ "$_em_rc" -eq 32 ]` to accept any non-zero `_em_rc` (or drop the `_em_rc -eq 32` check) | RED (`T1.16x1`, `T1.16x3`, `T1.16y4`, `T1.17f`, and loopback `SH10`) |
| 2 | Switch `findmnt -no SOURCE "$2" 2>/dev/null \| tail -1` to `head -1` (reads shadowed bottom layer on stacked mounts) | RED (`T1.16r`, `T1.16t`, `T1.16x1`, `T1.16x3`, and loopback `SH8`) |
| 3 | Drop leading-`/` guard `[ -z "$${_em_src##/*}" ]` or non-empty `[ -n "$_em_rs" ]` guard (relative `dev/dm-0` or `"" = ""` fail-open) | RED (`T1.16x1`, `T1.16x3`, `T1.16y2`, `T1.16y3`) |
| 4 | Replace `mount "$2"` failure handling with `mount "$2" \|\| true` or drop `fail reopen_mount` | RED (`T1.16e`, `T1.16x2`, `T1.17f`, `T1.16y2`–`T1.16y4`, and loopback `SH8`/`SH9`/`SH10`) |
| 5 | Reorder / drop the `daemon-reload` race injection hook in `SH7`/`SH8`/`SH10` (hook never fires, testing post-state instead of in-window race) | RED (`SH7`/`SH8`/`SH10` explicit `[ -f ...hook.fired ]` assertion fails loudly) |
| 6 | Add a second unguarded `mount` call after `ensure_mount()` in `inngest-luks-open.sh` | RED (`T1.17b` `_ops_mount != 4` and `T1.17f` closed-set diff) |
| 7 | Harness dispatch check: delete an assertion arm or neuter `inngest-redis-luks.test.sh` / `inngest-redis-luks-loopback.test.sh` early | RED (anti-vacuity floors `executed < 111` / `executed < 133` including `unavailable()` exit path) |
| 8 | Must-PASS non-canonical input: benign congruent race (`SH7`, `T1.16y1`) where `mnt-data.mount` mounts `/dev/mapper/inngest-redis` mid-`daemon-reload` and real `mount "$2"` returns `32` | PASS (`SH7` & `T1.16y1` exit `0`, emit `(raced)`, canary readable, fstab count = 1) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Fix TOCTOU race in ensure_mount() inside apps/web-platform/infra/cloud-init-inngest.yml (Ref #13777, Epic #13780)" | Proposed Solution §1–§2, Phase 2 (`cloud-init-inngest.yml`) | mapped |
| 2 | "[brief] Fix ensure_mount() to re-verify congruent top-layer mount (`mountpoint -q \"$2\"` + `readlink -f \"$(findmnt -no SOURCE \"$2\" \| tail -1)\" = \"$(readlink -f \"$1\")\"`) on raced mount while keeping wrong-source/unmounted fail-closed" | Proposed Solution §2, Guard 2, Phase 2 (`ensure_mount()` in `cloud-init-inngest.yml`) | mapped |
| 3 | "[brief] update apps/web-platform/infra/inngest-redis-luks.test.sh + apps/web-platform/infra/inngest-redis-luks-loopback.test.sh" | Proposed Solution §3, Phase 1 (RED tests) & Phase 3 (`inngest-redis-luks.test.sh`, `inngest-redis-luks-loopback.test.sh`) | mapped |
| 4 | "[brief] check whether any sibling `ensure_mount` has the same TOCTOU race and make an explicit scope/design call" | CTO Ruling Item 3 & Research Insights Cut List (all 6 siblings audited and confirmed immune/out-of-scope) | mapped |
| 5 | "[brief] Use `Ref #13777` (NOT `Closes #13777`) — issue #13777 closes only in PR 2 after Steps 2-4" | Overview issue-closure guard, frontmatter omits `closes:`, AC-8 | mapped |
| 6 | "[issue #13777] Upgrade cattle hosts (`bastion`, `web-2`, `git-data`, `inngest`, `registry`, `grok-dogfood`) via immutable Terraform `-replace` and update `scripts/encryption-posture-ledger.json`" | — | descoped — justification: brief explicitly scopes this PR to fixing the post-reboot `ensure_mount()` TOCTOU race (`Ref #13777`); fleet `-replace` and ledger update belong to `#13777` Steps 2–4 (PR 2). |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/cloud-init-inngest.yml` (`ensure_mount()` rc=32 congruent top-layer re-verify) | "Fix ensure_mount() to re-verify congruent top-layer mount ... on raced mount while keeping wrong-source/unmounted fail-closed" (asks 1–2) | asked |
| `apps/web-platform/infra/cloud-init-inngest.yml` (`inngest-luks-open.service` `Before=mnt-data.mount`) | — | inferred — justification: CTO Ruling Item 1 (`decision-challenges.md`); measured `systemd-fstab-generator` omits `Before=local-fs.target` on `nofail` `mnt-data.mount`, leaving the symmetric race (`ensure_mount()` wins while `mnt-data.mount` fails exit 32) open unless `inngest-luks-open.service` also declares `Before=mnt-data.mount`. |
| `apps/web-platform/infra/inngest-redis-luks.test.sh` (`T1.17f` update, `T1.16w`/`T1.16x` pins, `T1.16y` local driver, floor raise) | "update apps/web-platform/infra/inngest-redis-luks.test.sh" (ask 3) | asked |
| `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` (stacked `teardown()`, `systemctl` hook + `SH7`–`SH10` arms + floor raise) | "update ... apps/web-platform/infra/inngest-redis-luks-loopback.test.sh" (ask 3) | asked |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform`
- Planned files: 3 | Estimated changed lines: ~190
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Open Code-Review Overlap

1 open code-review issue touches `apps/web-platform/infra/cloud-init-inngest.yml`:

- `#10243` ("review: nft comment correction on PR 8945") — **Acknowledge:** touches the nftables comment block only (unrelated concern to the `inngest-luks-open` / `ensure_mount()` TOCTOU fix); keep out of scope and leave `#10243` open.

No open code-review issues touch `apps/web-platform/infra/inngest-redis-luks.test.sh` or `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`.

## Files to Edit

1. `apps/web-platform/infra/cloud-init-inngest.yml` — add `Before=mnt-data.mount` to `inngest-luks-open.service` `[Unit]` (`:181`), and harden `ensure_mount()` (`:346-352`) with `_em_rc=0; mount "$2" || _em_rc=$?` and strict `rc=32` + congruent absolute top-layer re-verification (`[ -z "$${_em_src##/*}" ]`, `readlink -f --`) while preserving fail-closed `fail reopen_mount "$_em_rc"` on all non-congruent/non-32/unmounted outcomes.
2. `apps/web-platform/infra/inngest-redis-luks.test.sh` — update `T1.17f` `_exp_ops` (preserving exact line order), add `[Unit]`-scoped `Before=mnt-data.mount` pins + mutation control (`T1.16w`, `T1.16w2` via shared `_t116w_ok`), add post-`mount` sub-window `_EM_MOUNT` pins + mutation controls (`T1.16x1`–`T1.16x3` via shared `_em_race_ok`), add 4-case unprivileged extracted-`ensure_mount()` behavioural driver (`T1.16y1`–`T1.16y4`), and raise the anti-vacuity floor (`101` → `111`).
3. `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` — upgrade `teardown()` to peel stacked mounts in a bounded loop (cap 8), add opt-in `INNGEST_TEST_SYSTEMCTL_HOOK` support in `$TMPROOT/bin/systemctl` (via `printf`, exit-checked before stamping `.fired`), add real-kernel loopback race arms `SH7` (congruent race), `SH8` (stacked wrong-top `rc=32` with `top=tmpfs` + double-`umount`), `SH9` (unmounted `rc=32` with isolated `$SH_DIR/byid9` + `reopen9.sh`), and `SH10` (non-32 exit while congruently mounted using `_REAL_MOUNT` in hook + inline `PATH` override), and raise the anti-vacuity floor (`117` → `133` in both `unavailable()` and tail with per-arm accounting).

*(No files created under `apps/`; planning artifacts live under `knowledge-base/project/plans/` and `knowledge-base/project/specs/feat-one-shot-13777-ensure-mount-toctou-race/`.)*

## Implementation Phases

### Phase 1: RED Tests First (`cq-write-failing-tests-before`)

1. Add structural pins `T1.16w`, `T1.16w2`, `T1.16x1`–`T1.16x3`, local extracted behavioural driver `T1.16y1`–`T1.16y4`, updated `T1.17f` `_exp_ops` (order-sensitive), and floor `111` to `apps/web-platform/infra/inngest-redis-luks.test.sh`.
2. Run `PU_TIERB=0 bash apps/web-platform/infra/inngest-redis-luks.test.sh` and confirm the new arms fail RED on untouched `cloud-init-inngest.yml`.
3. Update `teardown()` for stacked unmounts, add opt-in `INNGEST_TEST_SYSTEMCTL_HOOK` to `$TMPROOT/bin/systemctl` (via `printf`, exit-checked before `.fired`), add arms `SH7`–`SH10` (`printf`-written hooks, zero heredocs, zero counter words on arm `if` lines), and update floor `133` (in both `unavailable()` and tail) in `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`; verify syntax with `bash -n apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`.

### Phase 2: Core Implementation (`cloud-init-inngest.yml`)

1. Update `inngest-luks-open.service` `[Unit]` (`apps/web-platform/infra/cloud-init-inngest.yml:181`) to `Before=inngest-redis.service local-fs.target mnt-data.mount` with rationale comment.
2. Update `ensure_mount()` (`apps/web-platform/infra/cloud-init-inngest.yml:346-352`) with `_em_rc=0; mount "$2" || _em_rc=$?` and the strict `rc=32` + congruent absolute top-layer verification block (`mountpoint -q "$2"`, `findmnt -no SOURCE "$2" 2>/dev/null | tail -1`, `[ -z "$${_em_src##/*}" ]`, non-empty equal `readlink -f --` captures `_em_rs` / `_em_rw`, raced emit, fail-closed `fail reopen_mount "$_em_rc"`).
3. Re-read the edited hunks in `cloud-init-inngest.yml` to verify YAML indentation (6-space block scalar) and Terraform escaping (no bare `$$`).

### Phase 3: Local Verification & Cross-Suite Checks

1. Run `PU_TIERB=0 bash apps/web-platform/infra/inngest-redis-luks.test.sh` — confirm 0 failures and exact assertion count matches floor (`111`).
2. Run `bash apps/web-platform/infra/inngest-userdata-budget.sh --json` — confirm exit `0`, `stored_bytes < 32768`, and `headroom >= 384`.
3. Run `PU_TIERB=0 bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` — confirm PASS within `INNGEST_GZIP_BUDGET` (`32_300`).
4. Run all cross-repo guards touching `cloud-init-inngest.yml`:
   - `PU_TIERB=0 bash apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh`
   - `PU_TIERB=0 bash apps/web-platform/infra/journald-config.test.sh`
   - `PU_TIERB=0 bash apps/web-platform/infra/git-data-luks-reopen.test.sh`
   - `PU_TIERB=0 bash apps/web-platform/infra/inngest-flip-token.test.sh`
   - `PU_TIERB=0 bash apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh`
   - `PU_TIERB=0 bash apps/web-platform/infra/inngest-carrier-vocabulary.test.sh`
   - `bash -n apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`
   - Repo-global test-hygiene guards (`plugins/soleur/test/fixture-relative-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `scripts/guard-vacuity-floor.test.sh`).
5. Confirm `inngest-redis-luks-loopback.test.sh` runs green under `sudo bash` on CI (`deploy-script-tests-fixed` job in `infra-validation.yml`) and adjust the floor comment/literal ONLY if CI's real measured count differs (accounting arm-by-arm, never lowering blindly).

## Acceptance Criteria

- [x] **AC-1 (`inngest-luks-open.service` ordering):** `apps/web-platform/infra/cloud-init-inngest.yml` declares `Before=inngest-redis.service local-fs.target mnt-data.mount` inside `inngest-luks-open.service`'s `[Unit]` section with zero bare `Before=` reset lines, verified by `T1.16w` and `T1.16w2` in `apps/web-platform/infra/inngest-redis-luks.test.sh`.
- [x] **AC-2 (`ensure_mount()` raced-mount convergence):** Inside `ensure_mount()` (`apps/web-platform/infra/cloud-init-inngest.yml`), `mount "$2"` captures `_em_rc` via `_em_rc=0; mount "$2" || _em_rc=$?` and succeeds (exit `0`, emits `reopen_mount` with `(raced)` detail) when `_em_rc -eq 32` AND `mountpoint -q "$2"` AND top-layer `findmnt -no SOURCE "$2" 2>/dev/null | tail -1` is non-empty and absolute (`[ -z "$${_em_src##/*}" ]`) AND both `readlink -f --` captures (`_em_rs`, `_em_rw`) are non-empty and equal AND `[ -w "$2" ]`; verified by `T1.16x1`, `T1.16y1`, and loopback `SH7`.
- [x] **AC-3 (`ensure_mount()` fail-closed boundaries):** Any non-32 exit code, unmounted target, relative nodev source (`dev/dm-0`), empty `findmnt`/`readlink` resolution, read-only mountpoint, or wrong-source top layer (including a stacked wrong-over-right mount) calls `fail reopen_mount "$_em_rc"` and exits non-zero; verified by `T1.16x2`, `T1.16x3`, `T1.16y2`–`T1.16y8`, and loopback `SH8`, `SH9`, `SH10`, `SH11`.
- [x] **AC-4 (Structural invariants & closed set):** `PU_TIERB=0 bash apps/web-platform/infra/inngest-redis-luks.test.sh` exits `0` with zero failures, `T1.17b` (`_ops_mount -eq 4`) and `T1.17f` closed-set pass, and the anti-vacuity floor equals the exact measured assertion count (`115`).
- [ ] **AC-5 (Real-kernel loopback coverage):** `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` parses cleanly (`bash -n`), passes `deploy-script-tests-fixed` in CI under `sudo bash` with all five new race arms (`SH7`–`SH11`) and stacked `teardown()` green, and both floor literals (`unavailable()` and tail) match the exact measured assertion count (`136`).
- [x] **AC-6 (User_data budget & template escaping):** `bash apps/web-platform/infra/inngest-userdata-budget.sh --json` exits `0` (`stored_bytes < 32768`, `headroom >= 384`), `PU_TIERB=0 bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` exits `0`, and `PU_TIERB=0 bash apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh` exits `0`.
- [x] **AC-7 (Cross-repo infra & hygiene suites):** `journald-config.test.sh`, `git-data-luks-reopen.test.sh`, `inngest-flip-token.test.sh`, `cloud-init-inngest-provision-unit.test.sh`, `inngest-carrier-vocabulary.test.sh`, `fixture-relative-assert.test.sh`, `grep-q-pipe-guard.test.sh`, and `scripts/guard-vacuity-floor.test.sh` all exit `0` with `PU_TIERB=0`.
- [x] **AC-8 (Issue reference discipline):** PR title, body, and commit messages use `Ref #13777` only and NEVER `Closes #13777` (or any auto-close keyword targeting `#13777`).

## Domain Review

**Domains relevant:** Engineering, Product (CPO sign-off for `single-user incident` threshold), Legal (advisory `soleur:gdpr-gate` for `single-user incident` threshold)

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) issued four binding rulings (persisted in `decision-challenges.md`): add `Before=mnt-data.mount` alongside `ensure_mount()` fix (measured zero cycles on systemd), gate race acceptance strictly on `_em_rc -eq 32` + post-condition proofs using `_em_rc=0; mount "$2" || _em_rc=$?`, keep all 6 sibling mount/reopen sites out of scope, and pin `single-user incident` + real-kernel loopback evidence bar. Plan Review Engineering Panel (`code-simplicity-reviewer`, `architecture-strategist`, `spec-flow-analyzer`, `security-sentinel`, `data-integrity-guardian`, `test-design-reviewer`, `observability-coverage-reviewer`) approved with mechanical refinements, all folded into this plan.

### Product

**Status:** reviewed (CPO Plan-Time Sign-Off GRANTED 2026-12-25)
**Assessment:** `Product/UX Gate` tier: `NONE` (zero UI surfaces touched; no `.pen` wireframe required). `soleur:product:cpo` granted plan-time sign-off for `brand_survival_threshold: single-user incident`, confirmed scope-vs-roadmap alignment (tight 3-file reliability fix respecting the Segment B soft freeze, no Inngest host replacement on merge, `Ref #13777`), flagged one mechanical citation fix in `## Encryption Posture` (applied), and noted one taste item on sequencing `#13777` Steps 2–4 against Wave 3 partner gates (persisted in `decision-challenges.md`).

### Legal

**Status:** reviewed (advisory `soleur:gdpr-gate` CLEAR 2026-12-25)
**Assessment:** All 5 v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`) CLEAR (0 Critical findings; 3 files scanned, 0 regulated-data regex matches). Art. 32 encryption-at-rest and log-leakage audit confirmed `emit`/`fail` detail strings carry zero PII or key material. One `GDPR-Chapter-V` suggestion on `in_transit.disclosed_as` citation was applied.

## Test Scenarios

- **S1 (`unit` — structural ordering pin, `inngest-redis-luks.test.sh` `T1.16w`/`T1.16w2`):** Given `cloud-init-inngest.yml`, when `[Unit]` is extracted from `inngest-luks-open.service`, then shared `_t116w_ok` verifies comment-stripped `^[[:space:]]*Before=(.*[[:space:]])?mnt-data\.mount([[:space:]]|$)` and `DefaultDependencies=no`, verifies zero bare `Before=`/`Before =` reset lines in `_LUKS_OPEN_UNIT` and zero `.service.d` drop-ins, and mutating `mnt-data.mount` out drives `_t116w_ok` RED.
- **S2 (`unit` — post-`mount` sub-window TOCTOU contract & mutations, `inngest-redis-luks.test.sh` `T1.16x1`–`T1.16x3`, `T1.17b`, `T1.17f`):** Given `_EM_MOUNT` extracted from `ensure_mount()` (lines from `_em_rc=0; mount "$2" || _em_rc=$?` through `else` before `fstab line healed`), when evaluated by shared `_em_race_ok`, then all 7 conjuncts + `tail -1` + `readlink -f --` + `fail reopen_mount "$_em_rc"` are present; mutating `_em_rc -eq 32`, `tail -1 -> head -1`, `[ -z "$${_em_src##/*}" ]`, or `[ -n "$_em_rs" ]` drives `_em_race_ok` RED.
- **S3 (`unit` — unprivileged extracted-`ensure_mount()` runtime driver, `inngest-redis-luks.test.sh` `T1.16y1`–`T1.16y4`):** Given `ensure_mount()` extracted verbatim from rendered `inngest-luks-open.sh` and driven with strict-argv PATH stubs: (y1) `mount` rc=32 + absolute congruent top layer -> exits `0` + `(raced)`; (y2) `mount` rc=32 + relative `dev/dm-0` -> exits non-zero + `reopen_mount rc=32`; (y3) `mount` rc=32 + empty `readlink -f` -> exits non-zero + `reopen_mount rc=32`; (y4) `mount` rc=2 + congruent mount -> exits non-zero + `reopen_mount rc=2`.
- **S4 (`integration` — benign congruent TOCTOU race, `inngest-redis-luks-loopback.test.sh` `SH7`):** Given open mapper `/dev/mapper/inngest-redis` over `L_RAW` and unmounted `$SH_DIR/mnt`, when `INNGEST_TEST_SYSTEMCTL_HOOK` mounts `/dev/mapper/inngest-redis` at `$SH_DIR/mnt` during `systemctl daemon-reload` and `reopen.sh` runs real `mount "$SH_DIR/mnt"` (kernel exit `32`), then `${SH7_HOOK}.fired` exists, `reopen.sh` exits `0`, `$SH_DIR/mnt` stays mounted from `/dev/mapper/inngest-redis` with canary readable, logger records `stage=reopen_mount rc=0` with `(raced)`, and fstab has exactly 1 line.
- **S5 (`integration` — stacked wrong-source top layer on real `rc=32` race, `inngest-redis-luks-loopback.test.sh` `SH8`):** Given open mapper `/dev/mapper/inngest-redis` and unmounted `$SH_DIR/mnt`, when `INNGEST_TEST_SYSTEMCTL_HOOK` mounts `/dev/mapper/inngest-redis` `-o ro` at `$SH_DIR/mnt` and stacks `tmpfs` on top (`_sh8_bot=/dev/mapper/inngest-redis`, `_sh8_top=tmpfs`, `top != bottom`), and real `mount "$SH_DIR/mnt"` fails with kernel `EBUSY` (`rc=32`), then `reopen.sh` exits non-zero, logger records `stage=reopen_mount rc=32` with `top=tmpfs`, and bounded unmount peels both layers cleanly.
- **S6 (`integration` — genuine unmounted `rc=32` failure, `inngest-redis-luks-loopback.test.sh` `SH9`):** Given isolated `$SH_DIR/byid9` pointing `LUKS_ID` at unformatted LUKS device `L_E`, rendered `reopen9.sh`, open mapper `/dev/mapper/inngest-redis` over `L_E`, and unmounted `$SH_DIR/mnt`, when `reopen9.sh` runs real `mount "$SH_DIR/mnt"` (fails `rc=32`), then `reopen9.sh` exits non-zero, `$SH_DIR/mnt` stays unmounted, and logger records `stage=reopen_mount rc=32` with `top=unmounted`.
- **S7 (`integration` — non-32 exit code while congruently mounted, `inngest-redis-luks-loopback.test.sh` `SH10`):** Given open mapper `/dev/mapper/inngest-redis` over `L_RAW`, hook invoking pre-captured `"$_REAL_MOUNT"` to congruently mount `$SH_DIR/mnt` during `daemon-reload`, and inline `PATH="$SH10_BIN:$PATH"` with exact-argv `mount` wrapper returning `rc=2`, when `reopen.sh` executes, then both `.fired` markers exist, `reopen.sh` exits non-zero, `$SH_DIR/mnt` IS congruently mounted from `/dev/mapper/inngest-redis`, and logger records `stage=reopen_mount rc=2`.
- **S8 (`unit` — payload budget & escaping regression, `inngest-userdata-budget.sh`, `cloud-init-user-data-size.test.ts`, `templatefile-bare-dollar-guard.test.sh`):** Given the edited `cloud-init-inngest.yml`, when rendered via Terraform `templatefile()` + `local.inngest_rationale_strip` + `base64gzip`, then `stored_bytes < 32768`, `headroom >= 384`, `#cloud-config` survives, and zero bare-dollar double-escapes exist.

## Dependencies & Risks

- **User_data headroom (188 B margin above 384 B floor):** If the diff exceeds 188 B compressed, `inngest-userdata-budget.sh` exits 1. Mitigation: keep the `ensure_mount()` change minimal (~85 B compressed), rely on comment-stripping for rationale prose, and verify immediately with `inngest-userdata-budget.sh --json`.
- **Pre-existing `systemd-fsck@dev-mapper-inngest\x2dredis.service` `O_EXCL` concurrency residual on unclean reboots:** `/etc/fstab` carries passno `2`, so `mnt-data.mount` carries `Requires=systemd-fsck@...`. `Before=mnt-data.mount` is not transitive to `Requires=` dependencies (`systemd-fsck@.service` orders only `After=%i.device systemd-fsck-root.service local-fs-pre.target`). Neither `Before=systemd-fsck@...` (causes fsck exit 8 after mount) nor `After=systemd-fsck@...` (deadlocks device creation) is safe; CTO Ruling Item 1 accepted this pre-existing residual. On an unclean reboot where `e2fsck` holds `O_EXCL` past `daemon-reload`, `ensure_mount()` fails closed with `stage=reopen_mount rc=32 top=unmounted`; if `mount` beats `e2fsck`, `systemd-fsck@` exits `8`. Clean reboots finish `e2fsck` rapidly during `daemon-reload`.
- **Privileged loopback suite runs only on CI (`deploy-script-tests-fixed`):** Local shells lack passwordless `sudo`. Mitigation: syntax-check `inngest-redis-luks-loopback.test.sh` with `bash -n`, run the new unprivileged `T1.16y1`–`T1.16y4` driver locally, verify `fixture-relative-assert.test.sh` + `guard-vacuity-floor` hygiene, and confirm green on the CI `deploy-script-tests-fixed` run before merge.
- **Systemd `Before=mnt-data.mount` interaction on first boot vs reboot:** On first boot, `mnt-data.mount` does not exist yet when `inngest-luks-open.service` runs; systemd treats `Before=` on a nonexistent unit as a harmless ordering hint (verified via `systemd-analyze --man=no verify`). On reboot, `mnt-data.mount` is generated from `/etc/fstab` and held until `inngest-luks-open.service` completes.

## References

- Related issue: `Ref #13777` (Epic `#13780`)
- Live failure run: GitHub Actions run `51847316775` (`inngest provision forced-race rehearsal`)
- Governing ADRs: `ADR-100`, `ADR-142`, `ADR-257`, `ADR-282`
- Decision record: `knowledge-base/project/specs/feat-one-shot-13777-ensure-mount-toctou-race/decision-challenges.md`
- Key source files: `apps/web-platform/infra/cloud-init-inngest.yml`, `apps/web-platform/infra/inngest-redis-luks.test.sh`, `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh`, `apps/web-platform/infra/inngest-userdata-budget.sh`
