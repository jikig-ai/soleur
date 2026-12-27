---
title: "Ubuntu 26.04 LTS + OpenSSH 10.2p1 container rehearsal gotchas and pre-boot getty masking"
date: 2026-12-23
category: infrastructure-and-testing
module: apps/web-platform/infra
tags:
  - ubuntu-26-04
  - pqc
  - mlkem768x25519-sha256
  - openssh-10
  - cloud-init-26
  - docker-systemd
  - rehearsal
issue: 13777
epic: 13780
pr: 14601
related_prs: [14606]
---

# Learning: Ubuntu 26.04 LTS + OpenSSH 10.2p1 container rehearsal gotchas and pre-boot getty masking

## Problem

Upgrading Soleur's Hetzner cattle host definitions and pinned container rehearsal harness (`UBUNTU_BASE`) from Ubuntu 24.04 (`OpenSSH 9.6p1`, `cloud-init 24.x`, `systemd 255`) to Ubuntu 26.04 LTS (`OpenSSH 10.2p1`, `cloud-init 26.2`, `systemd 259`) to enable NIST FIPS 203 `mlkem768x25519-sha256` SSH key exchange exposed five concrete runtime differences and one severe local-workstation hazard in privileged systemd container tests:

1. **Privileged systemd container tty1 hijack (desktop kill):** `cloud-init-inngest-provision-unit.test.sh` Tier B booted a `--privileged` systemd container and masked `getty@.service` / `console-getty.service` / `getty.target` *after* boot, allowing `getty@tty1` to start and hijack the host desktop's active virtual terminal.
2. **`cloud-init 26.2` `wait-online` stall in Docker:** `NetworkdActivator.wait_for_network()` executes `systemctl start systemd-networkd-wait-online.service`, which blocks for 120 s inside Docker containers because Docker configures `eth0` outside `systemd-networkd`, pushing `bastion-runcmd-rehearsal.test.sh` past `BRH_BOOT_CAP=154s`.
3. **Ubuntu 26.04 `openssh-server` Recommends bloat:** Installing `openssh-server` without `--no-install-recommends` expanded from ~18 packages to 101 packages, exhausting `git-data-runcmd-rehearsal.test.sh`'s shared `APT_BUDGET_S=420s` across 12 apt attempts.
4. **OpenSSH 10.2p1 behavioral shifts:**
   - Ubuntu 26.04's `openssh-server` `postinst` pre-creates `/run/sshd`, causing S1's missing-privsep negative control (`sshd -t` fails when `/run/sshd` is absent) to silently pass unless the fixture removes `/run/sshd` after `apt install`.
   - Default `/etc/ssh/sshd_config` now ships `AcceptEnv LANG LC_* COLORTERM NO_COLOR`, triggering `cloud-init-git-data.yml`'s fail-closed `sshd -T` `acceptenv` allowlist unless `colorterm` and `no_color` are explicitly admitted (CTO T7).
   - OpenSSH 10.2p1 splits pre-auth handling into `/usr/lib/openssh/sshd-auth` alongside `/usr/sbin/sshd` and `/usr/lib/openssh/sshd-session`, requiring `bastion-jump-log.sh`'s `journalctl` filter and `_EXE` allowlist to admit `sshd-auth`.
5. **Preflight Check 10 `discoverability_test` shell-active and `/` tokenization traps:** Shell pipelines (`$(...)`, `|`, `;`) fail Check 10.5's shell-active reject, and `expected_output` values containing `/` are split by `tokenizeExpected()` and OR-matched (making path-prefixed `grep -cE` outputs vacuous).

## Solution

1. **Pre-boot unit masking before `docker commit` (PR #14606 to `main` + PR #14601):** Inside the Tier B image-build container, mask `getty@.service`, `console-getty.service`, `getty.target`, `systemd-resolved.service`, `systemd-sysctl.service`, `systemd-binfmt.service`, `systemd-modules-load.service`, `systemd-udevd.service`, and `systemd-udev-trigger.service`, set `ReadKMsg=no`, verify every unit's symlink resolves to `/dev/null` (`exit 95` on miss) before `docker commit`, bump `img_tag` to `mask-getty-v2`, and pass `-e container=docker`. Also keep `PU_TIERB=0` for local runs.
2. **Docker `systemd-networkd-wait-online.service` drop-in:** In `bastion-runcmd-rehearsal.test.sh` `post.sh`, install `/etc/systemd/system/systemd-networkd-wait-online.service.d/brh.conf` with `ExecStart=` / `ExecStart=/bin/true` (CI `bastion-boot-rehearsal` dropped to 332 s / 900 s with 250/250 pass).
3. **Uniform `--no-install-recommends` for `openssh-server` fixtures:** Added `--no-install-recommends` to `gd_apt_install_bounded` in `git-data-runcmd-rehearsal.test.sh`, `git-data-cutover-access.test.sh`, and `git-data-ownership.test.sh` (cutting `git-data-runcmd-rehearsal.test.sh` apt spend to 215 s / 420 s, 110/110 pass, 0 skipped).
4. **OpenSSH 10.2p1 compatibility & shared HCL helper:**
   - Removed `/run/sshd` after `apt install` in `git-data-runcmd-rehearsal.test.sh` S1 to preserve the socket-activated negative control.
   - Admitted `colorterm` and `no_color` in `cloud-init-git-data.yml`'s `sshd -T` `acceptenv` check per CTO T7, and extracted the live `awk` predicate into `git-data-store-device-census.test.sh` D3b.
   - Admitted `/usr/lib/openssh/sshd-auth` in `bastion-jump-log.sh` with runtime and mutation coverage in `bastion-jump-log.test.sh`.
   - Extracted `apps/web-platform/infra/lib/hcl-server-image.py` as one shared comment-, heredoc-, and string-aware `hcloud_server.*.image` extractor + Terraform override/JSON refusal check for both `git-data-rung2-rehearsal.test.sh` and `inngest-provision-rehearsal.test.sh`.
5. **Atomic shell-active-free `discoverability_test`:** Used a single-expression `python3 -c` probe (no `;`, `|`, `$(...)`, or `$VAR`) printing `MLKEM_TEMPLATES=5` (no `/` in `expected_output`), verified directly through `parse-form-a.awk`, `probe-verb-gate.sh`, Step 10.5's shell-active regex, and the `bwrap` sandbox.

## Key Insight

- **Mask container-unsafe systemd units at image-build time, never post-boot:** Any `--privileged` systemd test container must mask `getty@.service`, `console-getty.service`, and `getty.target` before `docker commit` (with an automated `readlink == /dev/null` check) so a TTY-hijacking unit can never race PID 1 on a developer workstation.
- **OS LTS bumps alter implicit defaults across every layer simultaneously:** Package Recommends graphs, `postinst` directory creation, default `sshd_config` `AcceptEnv`, split daemon binaries (`sshd-auth`), and `cloud-init` network-wait semantics all shift on a major Ubuntu LTS bump. Real pinned-image container rehearsals (`git-data-runcmd-rehearsal`, `bastion-runcmd-rehearsal`) surface these deterministically before any live Hetzner host is replaced.
- **Avoid raw vendor-suffixed KEX tokens in learning docs:** `apps/web-platform/scripts/lint-fixture-content.mjs` flags vendor-suffixed KEX tokens (such as OpenSSH's `sntrup761x25519-sha512` and libssh's `curve25519-sha256` vendor suffixes) as real-looking email addresses inside `knowledge-base/project/learnings/*.md`.

## Session Errors

1. **Tier B privileged systemd container killed host desktop twice (`cloud-init-inngest-provision-unit.test.sh`)** — Recovery: permanently masked `getty@*` + host-kernel units before `docker commit` (`mask-getty-v2`, merged to `main` in PR #14606) and enforced `PU_TIERB=0` for all local test runs. — **Prevention:** Every `--privileged` systemd test image build must mask `getty@.service`, `console-getty.service`, and `getty.target` pre-commit and assert `readlink == /dev/null` before `docker commit`.
2. **`bastion-runcmd-rehearsal.test.sh` B1/B2 timed out at 154 s on Ubuntu 26.04 (`cloud-init 26.2` `wait-online` stall)** — Recovery: added `systemd-networkd-wait-online.service.d/brh.conf` (`ExecStart=/bin/true`) in `post.sh`. — **Prevention:** When bumping `UBUNTU_BASE` to a new LTS, inspect `cloud-init analyze blame` on the first rehearsal run to catch new systemd wait units that conflict with Docker networking.
3. **`git-data-runcmd-rehearsal.test.sh` exhausted 420 s apt budget on Ubuntu 26.04 `openssh-server` Recommends (101 pkgs)** — Recovery: added `--no-install-recommends` to `gd_apt_install_bounded` across `git-data-runcmd-rehearsal.test.sh`, `git-data-cutover-access.test.sh`, and `git-data-ownership.test.sh`. — **Prevention:** Always pass `--no-install-recommends` to `gd_apt_install_bounded` when installing `openssh-server` in fixture containers.
4. **Unquoted `WARN:` in `cloud-init-grok-dogfood.yml` `runcmd` parsed as YAML mapping (`validate (apps/web-platform/infra)` failed on CI)** — Recovery: switched the `runcmd` item to a YAML block scalar (`- |`) with `mkdir -p /run/sshd` and `/usr/sbin/sshd -t && systemctl restart ssh`, verified with `yaml.safe_load`. — **Prevention:** Run `python3 -c 'import yaml; yaml.safe_load(...)'` on any edited raw cloud-init YAML before pushing, and prefer `- |` block scalars for any shell command containing colons or quotes.
5. **Double stdin redirection (`python3 - "$1" <<'PY' <<< "$2"`) in `git-data-rung2-rehearsal.test.sh` Guard 3** — Recovery: extracted a single shared helper `apps/web-platform/infra/lib/hcl-server-image.py` reading `--file` or stdin cleanly for both rehearsal suites. — **Prevention:** Never combine a heredoc (`<<'PY'`) and a herestring (`<<<`) on the same command; extract non-trivial Python helpers into `infra/lib/*.py` so they are linted by `ruff` and shared across suites.
6. **Stale Ubuntu 24.04 `git-data-rung2-boot-evidence.env` failed CI `Rung-2 evidence freshness` and `web-ghcr-deny.test.sh:551` anchor missed `"web-2"` `image` field** — Recovery: `git rm apps/web-platform/infra/git-data-rung2-boot-evidence.env` (matching `#14016`/`#14534` to re-arm `git_data_rung2_rehearsal_gate`) and updated `web-ghcr-deny.test.sh:551` anchor. — **Prevention:** Whenever `cloud-init-git-data.yml` changes, remove stale `git-data-rung2-boot-evidence.env` in the same PR and grep test anchors for modified `variables.tf` single-line defaults.
7. **`plan.md` `discoverability_test.command` contained shell-active tokens and `/` in `expected_output`** — Recovery: replaced with a single-expression `python3 -c` probe emitting `MLKEM_TEMPLATES=5`, verified via `parse-form-a.awk`, `probe-verb-gate.sh`, Step 10.5's shell-active regex, and the `bwrap` sandbox. — **Prevention:** Always validate `discoverability_test` end-to-end with `parse-form-a.awk` + `probe-verb-gate.sh` + Step 10.5's regex and ensure `expected_output` contains no `/` characters.
8. **Untracked file `24` created in worktree root by `token-sweep-preflight.sh` (bash resets `$LINES` to terminal height `24`)** — Recovery: removed untracked `24` before commit/ship. — **Prevention:** Check `git status -s` after running `token-sweep-preflight.sh`; tracked separately for plugin script variable rename (`LINES` -> `DIFF_LINES`) since it lives outside this PR's `infra/` scope.
9. **Local environment / CLI one-offs (`lint-guard-contract.py --all-changed` usage error, `pnpm` not on PATH, stale `/tmp/x` regular file breaking `git-auth.test.ts:456`, missing `hcloud`/`dig` in planning sandbox, initial `jq` typo)** — Recovery: passed explicit plan path to `lint-guard-contract.py`, used `npx vitest`, confirmed `/tmp/x` was local-only, documented `hcloud`/`dig` absence in plan Hypotheses. — **Prevention:** Check CLI `--help` / `package.json` runners first; no recurring guardrail needed.

## Tags

category: infrastructure-and-testing
module: apps/web-platform/infra
