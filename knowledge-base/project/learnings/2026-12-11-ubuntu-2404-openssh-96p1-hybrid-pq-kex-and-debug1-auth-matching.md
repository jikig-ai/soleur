---
title: Ubuntu 24.04 OpenSSH 9.6p1 rejects bare sntrup761x25519-sha512 and emits Authenticated to under DEBUG1
date: 2026-12-11
category: security-issues
module: apps/web-platform/infra, apps/web-platform/server/git-auth.ts, scripts/lib/jump-dial.sh
tags: [pqc, ssh, kex, openssh, ubuntu-24.04, proxyjump, pino, bastion]
pr: 13965
related: [13771, 13780, 13989]
---

# Learning: Ubuntu 24.04 OpenSSH 9.6p1 hybrid-PQ KEX constraints, ProxyJump anti-spoof, and DEBUG1 auth matching

## Problem

While enforcing hybrid post-quantum SSH KEX preference (`sntrup761x25519`) across Ubuntu 24.04 hosts (`bastion`, `git-data`, web hosts), the web-platform SSH client (`apps/web-platform/server/git-auth.ts`), and the CI tunnel bridge (`scripts/lib/jump-dial.sh`, `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`) for `#13771`, four real-runtime traps surfaced:

1. **Ubuntu 24.04 `OpenSSH_9.6p1` fatal exit 255 on bare `sntrup761x25519-sha512`:** The un-suffixed name `sntrup761x25519-sha512` was introduced in OpenSSH 9.9. Pinning it in Ubuntu 24.04 `/etc/ssh/sshd_config.d/01-hardening.conf` or in `FALLBACK_SSH_KEX_ALGORITHMS` / `write-ssh-config.test.sh`'s `ssh-9.6p1` stub caused real `sshd -t` and `ssh -G` to fail with `Unsupported KEX algorithm "sntrup761x25519-sha512"` (exit 255).
2. **OpenSSH `LogLevel=DEBUG1` (`-v`) auth line mismatch:** `bastion-runcmd-rehearsal.test.sh` `ckex()` grepped for `debug1: Authentication succeeded (publickey).`, which OpenSSH 9.6p1 does not emit at `DEBUG1`. Real container runs negotiated `sntrup761x25519-sha512` (with the `@openssh.com` suffix) and `curve25519-sha256` cleanly and ran `ForceCommand /usr/sbin/nologin` (`rc=1`), yet reported `auth=0`.
3. **ProxyJump pre-auth banner spoof vector:** When parsing `ssh -v` stderr for a `ProxyJump` target, a compromised jump hop can print forged `debug1: kex: algorithm:` and target `debug1: Host '<hka>' is known and matches...` lines inside its pre-auth banner before forwarding begins.
4. **Pino email PII redaction & `lint-fixture-content` on vendor-suffixed KEX names:** Logging `{ kexAlgorithms: ... }` with the `@openssh.com` or `@libssh.org` vendor suffix triggers `server/logger.ts`'s `redactEmailAddresses` hook (collapsing structured telemetry to `[redacted-email]`) and trips `apps/web-platform/scripts/lint-fixture-content.mjs`'s real-email detector in `knowledge-base/project/learnings/`.

## Solution

1. **Pin Ubuntu 24.04 server & static fallback KEX to the `@openssh.com`-suffixed `sntrup761x25519-sha512` token (CTO T1a/T2/T2b):**
   - Server `01-hardening.conf` (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `bastion-lint.py`) pins `KexAlgorithms` with the `@openssh.com`-suffixed `sntrup761x25519-sha512` token first, followed by `curve25519-sha256` (both bare and `@libssh.org`-suffixed) and `ecdh-sha2-nistp256/384/521`.
   - Static client fallback (`git-auth.ts` `FALLBACK_SSH_KEX_ALGORITHMS` and `git-data-container-probe.sh`) omits bare `sntrup761x25519-sha512`, while dynamic clients (`git-auth.ts` `PREFERRED_SSH_KEX_ALGORITHMS` and `write-ssh-config.sh`) filter `mlkem768x25519-sha256` and `sntrup761x25519-sha512` through `ssh -Q kex`.
   - Mutation 7 in `plugins/soleur/test/cloud-init-user-data-size.test.ts` pins that bare `sntrup761x25519-sha512` in any Ubuntu 24.04 server template fails RED.
2. **Match OpenSSH's real `DEBUG1` auth line (`Authenticated to ... using "publickey".`):**
   - `bastion-runcmd-rehearsal.test.sh` `ckex()` uses POSIX `awk` (`{ sub(/\r$/, "") } /^Authenticated to .* using "publickey"\.$/ { c++ } END { print c + 0 }`), verified green across all 242 assertions in CI `bastion-boot-rehearsal`.
3. **Gate `ProxyJump` target parsing behind `^Authenticated to ` (`scripts/lib/jump-dial.sh`):**
   - Initialize `in_target = (pj == "" ? 1 : 0)`, flip `in_target = 1; kex = ""` only on `^Authenticated to `, clear `kex` on non-matching `debug1: Host '` lines, stop at the exact target host-key anchor, and enforce a strict KEX token grammar (`<= 64` chars, `[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)?`).
4. **Strip `@vendor` before structured pino logging (`apps/web-platform/server/git-auth.ts`):**
   - Emit `{ kexHead: head.split("@")[0], kexCount: filtered.length }` instead of raw comma-separated KEX algorithms.

## Key Insight

OpenSSH algorithm naming and `DEBUG1` diagnostic strings are version- and log-level-specific contracts — never trust memory or an OpenSSH 10.x workstation's `ssh -Q kex` / `sshd -t` when authoring Ubuntu 24.04 (`OpenSSH_9.6p1`) configs or stderr parsers. Pin the 9.6p1 algorithm set explicitly in static guards, verify against real `ubuntu:24.04` containers in CI, and strip `@vendor` suffixes from structured logs before passing them through PII-redacting loggers.

## Session Errors

1. **Bare `sntrup761x25519-sha512` in Ubuntu 24.04 `01-hardening.conf` and `write-ssh-config.test.sh` QK2 stub caused `sshd -t` / `ssh -G` exit 255 in CI**
   - **Recovery:** Removed bare `sntrup761x25519-sha512` from all Ubuntu 24.04 static configs, `FALLBACK_SSH_KEX_ALGORITHMS`, `git-data-container-probe.sh`, and `ssh-9.6p1` test stub under CTO T1a/T2/T2b amendments; added Mutation 7 in `cloud-init-user-data-size.test.ts`.
   - **Prevention:** Guarded mechanically by Mutation 7 in `plugins/soleur/test/cloud-init-user-data-size.test.ts`, `write-ssh-config.test.sh` QK2 (`ssh -G`), and CI `bastion-boot-rehearsal` (`ubuntu:24.04` `sshd -t`).
2. **`bastion-runcmd-rehearsal.test.sh` `ckex()` grepped obsolete `debug1: Authentication succeeded (publickey).`, failing 2 of 242 assertions with `auth=0`**
   - **Recovery:** Replaced grep with POSIX `awk` matching `^Authenticated to .* using "publickey"\.$` (CR-stripped); verified `bastion-boot-rehearsal` PASS (242/242) in CI.
   - **Prevention:** Verify OpenSSH `LogLevel=DEBUG1` strings against `strings /usr/bin/ssh` or a live loopback dial before asserting them in container rehearsal scripts.
3. **`decision-challenges.md` row 18 shape and `(amended ...)` prefix failed `technical-ruling-gate.sh`**
   - **Recovery:** Spawned CTO for row 18 ruling and placed `(Amended ...)` after the `YYYY-MM-DD:` colon; `technical-ruling-gate.sh --branch` passed across all 12 rows.
   - **Prevention:** Always run `technical-ruling-gate.sh --branch` immediately after editing `decision-challenges.md` and keep the `Ruling: <role> <YYYY-MM-DD>:` prefix invariant.
4. **`git-data-runcmd-rehearsal.test.sh` comment corruption during initial edit**
   - **Recovery:** Fixed in Round 1 (`5cc06b933b`) and verified with `bash -n` and `shellcheck`.
   - **Prevention:** Always run `bash -n` on every modified shell script immediately after edits before committing.
5. **Stray untracked file `24` in worktree root tripped `test-no-tofu-ssh.sh`**
   - **Recovery:** Checked `git status --short` and removed the untracked `24` file; `test-no-tofu-ssh.sh` returned PASS (8577 files scanned).
   - **Prevention:** Inspect `git status --short` for stray untracked files after parallel subagent runs before invoking repo-wide scanners.
6. **Ad-hoc local command path/CLI mismatches (`scripts/lib/jump-dial-probe.test.sh`, `pnpm` absent, `review-scan-gate.sh --base`)**
   - **Recovery:** Resolved exact script paths via `git ls-files`, invoked `./node_modules/.bin/vitest|tsc|eslint` directly, and passed explicit file args to `review-scan-gate.sh`.
   - **Prevention:** Check exact script paths with `git ls-files` and read script usage headers before chaining multi-step verification commands.

## Tags

category: security-issues
module: apps/web-platform/infra, apps/web-platform/server/git-auth.ts, scripts/lib/jump-dial.sh
