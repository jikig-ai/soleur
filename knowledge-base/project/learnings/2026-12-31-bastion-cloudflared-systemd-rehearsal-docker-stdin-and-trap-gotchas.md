---
title: "Bastion cloudflared systemd sandbox rehearsal: docker exec -i vacuity, tmpfs staging, cgroup BPF IPAddressDeny, and INT/TERM trap gotchas"
date: 2026-12-31
category: infra-hardening
tags:
  - systemd
  - sandbox
  - cloudflared
  - docker
  - bastion
  - bash-traps
  - rehearsal
module: apps/web-platform/infra
related_issues:
  - "#14931"
  - "#13780"
  - "#14823"
related_prs:
  - "#14925"
related_docs:
  - knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md
  - knowledge-base/project/learnings/2026-12-23-ubuntu-2604-pqc-kex-rehearsal-gotchas-and-preboot-getty-mask.md
  - knowledge-base/project/learnings/workflow-issues/systemd-wrapped-units-misreport-binary-identity-20260930.md
---

# Learning: Bastion cloudflared systemd sandbox rehearsal gotchas

## Problem

While rehearsing and hardening `/etc/systemd/system/soleur-cloudflared.service` on Ubuntu 26.04 with real `cloudflared 2026.12.2` (Go `1.27.5`) and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` (#14931), six subtle container-rehearsal, systemd-enforcement, and shell-safety traps surfaced during live implementation and two targeted review rounds:

1. **`docker exec "$ctr" python3 - <<'PY'` without `-i` passes empty stdin and exits `0` silently.** Every inline probe or unit writer appeared to succeed while executing zero Python lines.
2. **`docker cp` into `--tmpfs /tmp` is invisible inside the running container.** `docker cp` writes to the container rootfs `/tmp` layer beneath the `--tmpfs /tmp` mount, so `/tmp/cloudflared.deb` disappeared inside the container.
3. **`IPAddressDeny=169.254.169.254/32` behaves differently for TCP vs UDP.** Systemd attaches a `cgroup_skb/egress` eBPF filter that drops TCP SYNs silently (causing `connect()` to retry until socket timeout rather than returning `EPERM`), whereas UDP `sendto()` returns synchronous `EPERM` immediately.
4. **`systemctl show -p SystemCallFilter` expands `@system-service` at runtime.** On Ubuntu 26.04 systemd, `systemctl show` prints the expanded allowlist of individual syscall names rather than the literal `@system-service` group token, and `systemctl show -p RestrictNamespaces` reports `yes`.
5. **Registering a non-exiting `cleanup` handler on `EXIT INT TERM` resumes execution after signals.** `trap cleanup EXIT INT TERM` ran `cleanup()` on `SIGINT`/`SIGTERM`, deleted `$WORK`, and then kept running the rest of the script against deleted temp paths.
6. **Denylist-only unit-file static guards allow companion-key and drop-in bypasses.** Banning known weakening directives alone misses unenumerated `[Service]`/`[Unit]`/`[Install]` keys, extra `ExecStart=` lines, and manager-wide/generator/tmpfiles/per-boot drop-in overrides in `write_files`.

## Solution

- **Always pass `-i` to `docker exec` whenever piping or using heredocs:** `docker exec -i "$ctr" python3 - <<'PY'`, and assert non-empty structured output / sentinel existence after every staging call.
- **Stage `docker cp` artifacts outside `--tmpfs` mount points:** copy `.deb` and helper scripts to `/var/tmp/` (e.g., `/var/tmp/cloudflared.deb`) and verify SHA256 inside the container via `sha256sum -c` before installing.
- **Probe `IPAddressDeny=` via UDP `sendto()` (with an un-sandboxed control first):** an un-sandboxed `User=cloudflared` control succeeds (`ok=True`), while the sandboxed `bcs-neg-probe.service` fails synchronously with exact `EPERM`.
- **Assert expanded syscall allowlists for `SystemCallFilter=@system-service`:** verify `accept4` and `connect` are present, dangerous syscalls (`mount`, `kexec_load`, `reboot`) are absent, and the value does not begin with `~` (denylist mode).
- **Separate `EXIT` cleanup from signal-exit traps:**

  ```bash
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  ```

  On `SIGINT`/`SIGTERM`, the signal trap calls `exit`, which triggers the `EXIT` trap once and terminates the script with the standard signal exit code.
- **Pair directive pins with a closed section/key allowlist and override-path bans in `bastion.test.sh` Guard 5:** enforce exact single `ExecStart`/`ExecStartPost`/`EnvironmentFile`/`Environment`, closed `[Unit]`/`[Service]`/`[Install]` section and key allowlists, 41 companion/alias bypass bans, bans on manager/generator/tmpfiles/per-boot drop-ins in `write_files`, and an `H1` neutered-validator mutation loop (`G5_RED_N=110`).

## Key Insight

Containerized systemd sandbox rehearsals fail vacuously in two opposite ways: silent-zero stdin (`docker exec` without `-i`) and shadow mounts (`docker cp` under `--tmpfs`). Every negative-enforcement rehearsal must pair an un-sandboxed positive control with a sandboxed negative probe that parses structured JSON output and checks exact kernel errnos, while static unit guards must close the section/key space rather than enumerating only known bypass keys.

## Session Errors

1. **Tier A3 provenance table matcher assumed backticks around the `.deb` asset name** — Recovery: scoped matcher to `## Current pin` without asset backticks and verified Tier A3 pass. — **Prevention:** Read the exact markdown table formatting of `cloudflared.provenance.md` before writing a parser regex rather than inferring backtick style from neighboring cells.
2. **`docker cp` targeted `/tmp` while the container mounted `--tmpfs /tmp`** — Recovery: staged the `.deb` at `/var/tmp/cloudflared.deb` and verified `sha256sum -c` inside the container. — **Prevention:** Never `docker cp` into any path passed to `--tmpfs`; stage container transfer artifacts under `/var/tmp/` or a dedicated non-tmpfs directory.
3. **`docker exec` without `-i` passed empty stdin to heredoc Python scripts (vacuous `rc=0`)** — Recovery: added `-i` to all 7 `docker exec -i "$ctr" python3 - <<'PY'` calls and verified the full suite (Tier A + Live Proofs 1–3) passed 29/29. — **Prevention:** Always pass `-i` when `docker exec` consumes a heredoc or pipe, and require non-empty structured stdout from every container probe (null guardrail: no existing repo lint currently flags `docker exec` + heredoc without `-i`).
4. **LP1.10 expected literal `@system-service` from `systemctl show -p SystemCallFilter`** — Recovery: updated LP1.10 to assert the expanded allowlist (`accept4`/`connect` present, `mount`/`kexec_load`/`reboot` absent, no leading `~`) and `RestrictNamespaces=yes`. — **Prevention:** Inspect `systemctl show` output on the target Ubuntu 26.04 systemd version empirically before locking property-format assertions.
5. **LP3.5 IMDS TCP `connect()` timed out instead of returning `EPERM`** — Recovery: switched `probe_imds()` to UDP `sendto(b"x", ("169.254.169.254", 80))`, confirming un-sandboxed control `ok=True` and sandboxed exact `EPERM`. — **Prevention:** Test systemd `IPAddressDeny=` (`cgroup_skb/egress` BPF) with UDP `sendto()` for deterministic synchronous `EPERM` instead of TCP `connect()` which retries dropped SYNs.
6. **`pre-push-ratchet-lane.sh` caught two ratchet violations before review (`fixture-dir-operand-assert` extra `"$1"` + `grep-q-pipe-guard` on `ip addr | grep -q`)** — Recovery: matched the canonical `assert_fixture_dir` body byte-for-byte and replaced `| grep -q` with `| grep -F ... >/dev/null`; both ratchets passed. — **Prevention:** Covered by existing repo ratchets (`scripts/pre-push-ratchet-lane.sh`, `fixture-dir-operand-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`); run `pre-push-ratchet-lane.sh` before spawning review.
7. **Review fix-round 1 caught Mutant 9 diagnostic ordering in `bastion.test.sh`** — Recovery: moved line-continuation validation ahead of the closed `allowed_svc` check so Mutant 9 emits its expected diagnostic; `bastion.test.sh` passed 698/698. — **Prevention:** Run the full `bastion.test.sh` mutation suite after every Guard 5 validator ordering edit.
8. **Review fix-round 1 caught `trap cleanup EXIT INT TERM` resuming execution after `SIGINT`/`SIGTERM`** — Recovery: replaced with `trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM`, verified 0/0/0 in fix-round 2. — **Prevention:** Never register a non-exiting cleanup function directly on `INT`/`TERM`; trap `INT`/`TERM` to `exit 130`/`exit 143` and keep cleanup solely on `EXIT` (null guardrail: `scripts/lint-trap-tempfile-ownership.py` currently covers rules a/c/d/e, not non-exiting signal traps).
9. **Stray untracked file `24` in worktree and unset `CLAUDE_PLUGIN_ROOT` in fresh shell calls** — Recovery: removed `24` before compound and exported `CLAUDE_PLUGIN_ROOT` explicitly in every plugin-script command. — **Prevention:** Check `git status --short` before committing/shipping and export `CLAUDE_PLUGIN_ROOT` explicitly in non-interactive shells that do not inherit session env.

## Tags

category: infra-hardening
module: apps/web-platform/infra
