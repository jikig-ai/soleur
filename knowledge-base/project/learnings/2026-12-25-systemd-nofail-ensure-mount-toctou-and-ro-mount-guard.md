---
title: "systemd nofail omits Before=local-fs.target, exposing ensure_mount() to a reboot TOCTOU race and MS_RDONLY false-green"
date: 2026-12-25
category: infrastructure
tags: [systemd, luks, mount, toctou, ubuntu-26-04, inngest, loopback-tests, bash]
issue: 13777
pr: 14710
---

# systemd `nofail` omits `Before=local-fs.target`, exposing `ensure_mount()` to a reboot TOCTOU race and `MS_RDONLY` false-green

## Problem

During live Ubuntu 26.04 forced-race rehearsal run `51847316775` (`inngest-provision-rehearsal.yml`, Ref `#13777`), Phase A and Phase B passed, but post-reboot capture failed (`INNGEST_PROVISION_CAPTURE_VERDICT=1`) with one `Failed to start inngest-luks-open.service` journal row.

On boot >= 2, `/etc/fstab` carries `/dev/mapper/inngest-redis /mnt/data ext4 defaults,nofail 0 2`. Because of `nofail`, `systemd-fstab-generator` omits `Before=local-fs.target` on the generated `mnt-data.mount` unit. Consequently, `inngest-luks-open.service`'s existing `Before=inngest-redis.service local-fs.target` did not serialize `mnt-data.mount`: as soon as `open_as()` unlocked `/dev/mapper/inngest-redis`, PID 1 dispatched `mnt-data.mount` concurrently with `ensure_mount()`, causing `ensure_mount()`'s `mount "$2"` to fail with util-linux exit `32` (`already mounted`) and fail the service.

## Solution

1. **Belt-and-suspenders systemd ordering (`apps/web-platform/infra/cloud-init-inngest.yml`):** Extended `inngest-luks-open.service` `[Unit]` to `Before=inngest-redis.service local-fs.target mnt-data.mount` (verified zero cycles via `systemd-analyze --man=no verify`), eliminating both directions of the boot-transaction race.
2. **Fail-closed 8-conjunct TOCTOU race convergence (`ensure_mount()`):** Captured `mount "$2"` exit status via `_em_rc=0; mount "$2" || _em_rc=$?` (preserving `T1.17b` command-position `mount` and `set -euo pipefail`) and accepted race convergence with `emit reopen_mount 0 n/a "$1 already mounted at $2 (raced)"` **only** when all eight conjuncts hold simultaneously:
   - `[ "$_em_rc" -eq 32 ]`
   - `mountpoint -q "$2"`
   - `[ -n "$_em_src" ]` where `_em_src` is the kernel-served top layer (`findmnt -no SOURCE "$2" 2>/dev/null | tail -1`)
   - `[ -z "$${_em_src##/*}" ]` (rejects relative nodev sources like `dev/dm-0` under `WorkingDirectory=/`)
   - `[ -n "$_em_rs" ] && [ -n "$_em_rw" ] && [ "$_em_rs" = "$_em_rw" ]` using `readlink -f --` (rejects flag injection, `"" = ""` empty-compare fail-open, and wrong block devices)
   - `[ -w "$2" ]` (rejects read-only `MS_RDONLY` / `errors=remount-ro` mounts even as `uid=0` because Linux `access(W_OK)` returns `EROFS`)
   All other outcomes fail closed via `fail reopen_mount "$_em_rc" n/a "mount $2 failed rc=$_em_rc top=$${_em_src:-unmounted}"`.
3. **Structural, local extracted-runtime, and real-kernel loopback coverage:**
   - Added `[Unit]`-scoped `Before=mnt-data.mount` + `DefaultDependencies=no` + zero `.service.d` drop-ins (`T1.16w`/`T1.16w2`), exact whole-line `&&`-joined `_em_race_ok` + 7-axis mutation controls (`T1.16x1`–`T1.16x3`), and an 8-case unprivileged extracted-`ensure_mount()` driver (`T1.16y1`–`T1.16y8`) with strict-argv refusal logging in `apps/web-platform/infra/inngest-redis-luks.test.sh` (floor `101 -> 115`).
   - Added real-kernel loopback race arms `SH7`–`SH11` (via `INNGEST_TEST_SYSTEMCTL_HOOK` at `daemon-reload`) and bounded stacked-mount `teardown()` in `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` (floor `117 -> 136`, verified green on CI `deploy-script-tests-fixed`).

## Session Errors

1. **`_t116w_ok` regex `Before=.*[=[:space:]]mnt-data\.mount` rejected `mnt-data.mount` as the first token after `Before=`** — `Before=` already consumed `=`, so `[=[:space:]]` demanded a second `=` or space. Caught immediately by Guard 1 row 5 must-PASS mutation (`T1.16w2`) and fixed to `Before=(.*[[:space:]])?mnt-data\.mount([[:space:]]|$)`.
   - **Prevention:** Always include a first-token must-PASS mutation row (`Before=<target> <other>`) whenever writing a systemd list-directive regex.
2. **Loopback `SH8` fixture assumed `mount "$2"` (`defaults,nofail`) over a `-o ro` mapper + stacked top layer would exit `32` (`EBUSY`) on Linux 6.8+** — On the Ubuntu 24.04 CI runner (run `51862301268` / `51863873033`), `mount "$SH_DIR/mnt"` stacked a third `/dev/mapper/inngest-redis` layer on top with `rc=0` instead of returning `EBUSY`. Fixed by isolating unformatted LUKS volume `L_E` (`$SH_DIR/byid8` + `reopen8.sh`) so real kernel `mount(2)` deterministically returns `EINVAL` (`rc=32`) while `SH8_HOOK` stacks `$L_EXT4` (`/dev/loopN`) over `tmpfs`.
   - **Prevention:** Never assume Linux `mount(8)` on a valid already-mounted ext4 superblock returns `EBUSY` when another filesystem is stacked on top of the target mountpoint; use an unformatted block device (`EINVAL` `rc=32`) when testing real-kernel `rc=32` fail-closed recovery under stacked mounts, and always verify privileged loopback fixtures on the real CI kernel.
3. **Initial 7-conjunct `ensure_mount()` race recovery omitted `[ -w "$2" ]`, allowing a read-only (`MS_RDONLY`) congruent mount to converge `rc=0`** — Caught by the 10-seat review panel (`data-integrity-guardian` and `security-sentinel`). Fixed by appending `&& [ -w "$2" ]` (+4 B compressed, `388 B >= 384 B` headroom floor) and verified live as `uid=0` on `MS_RDONLY` in loopback arm `SH11`.
   - **Prevention:** Any mount convergence guard that recovers from `rc=32` (`EBUSY`) on an ext4 data store must check writability (`[ -w "$2" ]`) in addition to source identity, because `mount(2)` returns `EBUSY` on `ro`-vs-`rw` superblock conflicts.

## Prevention & Key Takeaways

- `nofail` in `/etc/fstab` removes `Before=local-fs.target` from the systemd-generated `.mount` unit — any oneshot unit that opens a block device and mounts it must declare `Before=<escaped>.mount` explicitly in `[Unit]` alongside `DefaultDependencies=no`.
- On Linux, bash `[ -w "$path" ]` (`faccessat(..., W_OK)`) returns `EROFS` on `MS_RDONLY` mounts even for `uid=0`, providing a 4-byte-compressed read-only mount guard with zero extra subshells.
- Structural checks over multi-conjunct shell `if` conditions should pin the exact `&&`-joined line (`grep -cxF`) rather than independent substring greps so `&&` to `||` mutations and inline comments cannot slip past.
