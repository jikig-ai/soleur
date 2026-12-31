---
title: "chore(bastion): rehearse and harden soleur-cloudflared.service systemd sandbox directives"
type: chore
priority: p2-medium
domain: engineering
date: 2026-12-31
slug: chore-bastion-cloudflared-systemd-sandbox
branch: feat-one-shot-14931-bastion-cloudflared-sandbox
issue: 14931
closes: [14931]
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# chore(bastion): rehearse and harden soleur-cloudflared.service systemd sandbox directives

## Enhancement Summary

**Deepened on:** 2026-12-31
**Sections enhanced:** Overview, Research Insights, Proposed Solution & Implementation Phases (Phases 1–4), Infrastructure (IaC), Observability, Encryption Posture, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies & Risks
**Research agents used:** Verify-the-Negative Auditor (§4.45), Phase 1 Deep-Dive & Learnings Researcher, Security Sentinel & Test Design Reviewer, Observability/Quality/Provenance Auditor

### Key Improvements

1. **Fixed `bcs-neg-probe.service` hang bug & DAC vacuity in Live Proof 3:** Strip `Type=` and `ExecStart=` alongside `Restart*`/`ExecStartPost`/`Timeout*`/`Environment*` (otherwise `Type=oneshot` executes the original `ExecStart=/usr/bin/cloudflared` first and hangs); emit probe JSON to `stdout` (`journalctl -o cat`) because `/var/lib` is `ro` and `/tmp` is private; distinguish control `EACCES` from sandbox `EROFS` on `/etc/bcs-write-probe`.
2. **Closed 16 additional real systemd bypass directives in Guard 5 (`tok_ok`):** Added `[Service]` bans for `InaccessibleDirectories` (legacy empty-reset alias for `InaccessiblePaths=`), `LoadCredential`/`LoadCredentialEncrypted`/`SetCredential`/`ImportCredential`, `StateDirectory`/`CacheDirectory`/`LogsDirectory`/`RuntimeDirectory`/`ConfigurationDirectory`, `RootDirectory`/`RootImage`/`MountImages`/`ExtensionImages`/`ExtensionDirectories`, `TimeoutSec`, `NetworkNamespacePath`, `UnsetEnvironment`, `PermissionsStartOnly`, `[Unit]` ban for `JoinsNamespaceOf`, and exact single `EnvironmentFile` + `Environment` pins (36 banned companion/alias keys total) while preserving all existing `unit_row` `EXPECT=` anchors.
3. **Hardened Live Proofs 1–2 against Yama `ptrace_scope=1`, `systemd-analyze` exit-0-on-warning, `Seccomp: 2` non-specificity, and Live Proof 2 UUID freshness:** Added verbatim copy-paste-ready harness/Python patterns for `bcs-notify-launcher.py`, `bcs-https-stub.py`, and `bcs-neg-probe.py` (with `separators=(",", ":")`, abstract `@` socket handling, `allow_reuse_address`, and child `NOTIFY_SOCKET` strip), exact `apt-bounded.test.sh` A10/A10b line shapes, exact `assert_fixture_dir` window placement, and `guard-vacuity-floor.test.sh` ARM 5c + ARM 10d conservation patterns.
4. **Aligned `## Encryption Posture`, `## Observability`, `ADR-327`, and Verify-the-Negative facts:** Corrected the ledger store key to `bastion.baked_credentials_on_host`, scoped `discoverability_test.command` strictly to `[Service]` inside `soleur-cloudflared.service`, added explicit discharge of `ADR-327`'s `2026-12-29` T3 bullet, corrected the IPv6 residual claim (Hetzner public IPv6 off + nftables drop, kernel `AF_INET6` not sysctl-disabled), and fixed 6 drifted line-number citations.

### New Considerations Discovered

- `systemd-analyze --man=no verify` can exit `0` while printing `Unknown lvalue` / `Failed to parse` to stderr; Live Proof 1 must assert both `rc == 0` AND empty stderr, backed by a 0.1 s negative self-test on `BogusDirective=yes`.
- `bastion.test.sh` Mutant 4 (`ProtectSystem` moved to `[Unit]`) relies on the original 4 directives (`NoNewPrivileges`, `ProtectSystem`, `ProtectHome`, `PrivateTmp`) staying FIRST in `tok_ok`'s directive loop as well as consecutive in `bastion-cloud-init.yml`.
- `run-registered-suites.sh` relays only `T5`, `S1`, and `T17` skip markers (not `S2`), and enumerates tracked suites from `git ls-tree -r --name-only HEAD`.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Rehearse a hardened 21-directive systemd service sandboxing configuration for `soleur-cloudflared.service` on `soleur-bastion` against the real pinned `cloudflared 2026.12.2` Go binary and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` under real Ubuntu 26.04 `systemd` (PID 1), adopt the empirically verified directives in `apps/web-platform/infra/bastion-cloud-init.yml`, add continuous CI real-binary regression coverage in a new ADR-252 matrix-leg suite `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` (decoupled from the zero-bypass `bastion-boot-rehearsal` recovery gate), extend Guard 5 in `apps/web-platform/infra/bastion.test.sh` (`tok_ok`, `unit_row`, companion-directive bypass bans, and `H1` neutered-validator control), and record the decision in an `ADR-327` addendum.

## Problem Statement / Motivation

During the `2026-12-29` `cloudflared 2026.12.2` (`TUN-11732`) bastion egress rollout (`ADR-327` addendum, CTO ruling T3), `soleur-cloudflared.service` intentionally stayed at its minimal 4-directive sandboxing set (`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`) because `bastion-runcmd-rehearsal.test.sh` row `C1` installs a 3-line `exit 1` shell stub at `/usr/bin/cloudflared` and never starts `soleur-cloudflared.service`. Adding unrehearsed `CapabilityBoundingSet=`, `SystemCallFilter=`, `RestrictAddressFamilies=`, `MemoryDenyWriteExecute=`, `IPAddressDeny=`, or `InaccessiblePaths=` directives without real-binary systemd verification risked breaking `cloudflared` startup or `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` only on a live `bastion-host-replace`.

Meanwhile, all three sibling hardened bastion units (`bastion-heartbeat.service`, `bastion-kernel-marker.service`, `bastion-jump-log.service`) enforce a 16-directive baseline, and the TLS terminator units (`soleur-inngest-tls.service`, `soleur-webhook-tls.service`) also enforce `MemoryDenyWriteExecute=yes`. Leaving the bastion's only internet-facing Go daemon at 4 directives leaves unnecessary kernel capability, device, syscall, 32-bit ABI, realtime scheduling, IMDS cgroup, and local path (`/etc/ssh`, `/var/lib/cloud`, `/run/cloud-init`) surface open inside the unit layer.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; note: this plan edits infra YAML, Bash, Python, and Knowledge Base markdown only — no React/Next.js files touched)

## Research Insights

### Premise Validation (Phase 0.6)

- **Target issue `#14931`:** Verified `OPEN` (`chore(bastion): rehearse and harden soleur-cloudflared.service systemd sandbox directives`, labels `priority/p2-medium`, `type/chore`, `domain/engineering`).
- **Cited prior issues:** The prerequisite `cloudflared 2026.12.2` / `api.cftunnel.com` egress rollout (`ADR-327` 2026-12-29 addendum) is `CLOSED` and was rolled out live on `soleur-bastion` (`183797635`, replace run `52758581395`) and `web-2` (`183816771`, replace run `52779657364`) on `2026-12-30` (`count=2`, `versions_ok`, `pq_strict`). Sibling connector test-hardening tracker `#13918` remains `OPEN` (item `6b` explicitly gated on a real-binary systemd test).
- **Collision precheck:** `PR #15071` is this branch's own auto-created draft PR (`headRefName: feat-one-shot-14931-bastion-cloudflared-sandbox`); zero foreign PRs target `#14931`.
- **Cited files on `origin/main`:** `apps/web-platform/infra/bastion-cloud-init.yml`, `apps/web-platform/infra/bastion.test.sh`, `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`, `apps/web-platform/infra/bastion-connector.sh`, `apps/web-platform/infra/lib/bastion-lint.py`, and `apps/web-platform/infra/cloudflared.provenance.md` all exist with the exact structure described.
- **ADR corpus check:** `ADR-327` (2026-12-29 addendum, CTO T3) explicitly deferred additional `soleur-cloudflared.service` systemd sandboxing directives to `#14931` pending real-binary rehearsal. No ADR rejects hardening `soleur-cloudflared.service` once rehearsed against the real binary.
- **Glossary check:** `knowledge-base/project/glossary.md` defines bare `"sandbox"` as the Concierge bwrap sandbox; this plan uses **"systemd service sandboxing"** / **"systemd sandboxing directives"** throughout to avoid ambiguity.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. **P1 (Real-binary compatibility proof):** Every newly added systemd sandboxing directive on `soleur-cloudflared.service` is proven compatible with the real pinned `cloudflared 2026.12.2` Go binary and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` under real Ubuntu 26.04 `systemd` (PID 1), with continuous CI regression coverage so future `cloudflared` bumps or unit edits cannot brick a live `bastion-host-replace`.
2. **P2 (Defense-in-depth hardening of `soleur-cloudflared.service`):** `soleur-cloudflared.service` in `apps/web-platform/infra/bastion-cloud-init.yml` enforces the strongest empirically verified systemd sandboxing directive set beyond the existing 4 directives (`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`).
3. **P3 (Parser-aware Guard 5 drift & bypass protection):** `apps/web-platform/infra/bastion.test.sh` (`tok_ok` and `unit_row`) pins every directive (exact single `[Service]` value, no weakening, no duplicate/reset override, no companion-directive bypass) with mutation rows and a Guard 5 `H1` neutered-validator control.
4. **P4 (Zero connector-OFF / budget / recovery-arm / census regression):** Connector-OFF render remains byte-identical (`0 B` added to the tighter `788 B` connector-OFF headroom); connector-ON stored `base64gzip` remains strictly under `32,768 B`; `bastion-runcmd-rehearsal.test.sh` (`bastion-boot-rehearsal`) stays decoupled from GitHub Releases; and `apt-bounded.test.sh`, `credential-persist-home-guard.test.sh`, `test-bastion-host-replace-gate.sh`, `cloud-init-user-data-size.test.ts`, and `c4-count-parity.test.sh` all stay green.

**Cut List:**

- None of the asks in `#14931` are already satisfied on `origin/main` (checked authoritative files: `apps/web-platform/infra/bastion-cloud-init.yml:531-557` holds only 4 directives; `apps/web-platform/infra/bastion.test.sh:2678-2683` pins only those 4 directives and lacks Guard 5 `H1`; `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh:2043-2052` installs a 3-line `exit 1` stub and never starts `soleur-cloudflared.service`).
- **Explicitly kept out of scope (CTO T3):** `bastion-connector-id.service` (daily root `Type=oneshot`; separately pinned by `tests/scripts/test-bastion-host-replace-gate.sh:1169-1278` `F8-T1` and unclassified in `apps/web-platform/infra/credential-persist-home-guard.test.sh:627`).

### Codebase & Upstream Findings

- **Canonical bastion sibling unit baseline (`apps/web-platform/infra/bastion-cloud-init.yml`):** `bastion-heartbeat.service`, `bastion-kernel-marker.service` (`ProtectSystem=full`), and `bastion-jump-log.service` standardize 16 directives; TLS terminator units (`cloud-init-inngest.yml` `soleur-inngest-tls.service` at L484–508, `soleur-webhook-tls.service`) add `MemoryDenyWriteExecute=yes`.
- **Upstream `cloudflared 2026.12.2` (Go `1.27.5`) startup behavior (verified via `gh api repos/cloudflare/cloudflared/contents/...?ref=2026.12.2`):**
  - `cmd/cloudflared/tunnel/cmd.go:465-506`: binds `--metrics 127.0.0.1:20241` and serves `/diag/tunnel` (returning real UUID `connectorID`) and `/metrics` immediately at startup before Cloudflare edge registration.
  - `cmd/cloudflared/tunnel/cmd.go:479`: calls `determineICMPSources(c, log)` (`net.Interfaces()` -> `AF_NETLINK` `NETLINK_ROUTE`).
  - `cmd/cloudflared/tunnel/cmd.go:389-390, 558-561`: `notifySystemd` sends `daemon.SdNotify(false, "READY=1")` over `$NOTIFY_SOCKET` (`AF_UNIX`) only after a live Cloudflare edge tunnel registers (`connectedSignal`).
  - `supervisor/tunnel.go` + `bootstrap/client.go`: with `TUNNEL_POST_QUANTUM=true`, immediately dials `GET https://api.cftunnel.com/v1/root-ca` and `POST https://api.cftunnel.com/v1/bootstrap` (`AF_INET` TCP/443, system CA bundle).
- **`ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` (`bastion-connector.sh`):** Reads `/etc/soleur/bastion-connector.env` (`0600 root:root`) and `/var/lib/cloud/data/instance-id`, curls `http://127.0.0.1:20241/diag/tunnel`, and POSTs `connector_id=<uuid>` to Sentry (`SENTRY_ID_DSN` / `SENTRY_DSN`). The `+` prefix runs as root outside `User=`, `CapabilityBoundingSet=`, `NoNewPrivileges=`, `ProtectSystem=`, `InaccessiblePaths=`, `SystemCallFilter=`, and `RestrictAddressFamilies=`; unit-wide cgroup `IPAddressDeny=169.254.169.254/32` does not affect loopback `:20241` or Sentry.
- **Registration & census constraints:**
  - `.github/scripts/test/test-infra-suite-registration.sh` (`DED_CALLEES` at L603, callee loop at L675–714, workflow allowlists at L742–768) hard-wires `DED_CALLEES=(bastion-host-create.yml bastion-host-replace.yml)` for every `DEDICATED_JOB_WHY` entry; therefore a standalone matrix-leg suite modeled on `apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh` Tier B (auto-registered in `deploy-script-tests`, tabled in `apps/web-platform/infra/suite-shard-legs.tsv` + `suite-durations.tsv` via `scripts/regenerate-shard-manifest.py --group infra --incremental --write`, promoted in `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES`, and declared in `apps/web-platform/infra/apt-bounded.test.sh` `SPECS`) avoids coupling `bastion-boot-rehearsal` (`BRH_SKIP_ON_GATE_EVENT`) to GitHub Releases.
  - `apps/web-platform/infra/credential-persist-home-guard.test.sh` already skips `*.test.sh` (`L581`) and classifies `soleur-cloudflared.service` as `'bastion-connector'` (`L627-630`; `bastion-connector-id.service` falls through to `'unknown'` at `L633`).
  - `apps/web-platform/infra/bastion.tf` (`bastion_user_data = base64gzip(...)` at L140; precondition `<= 32768` at L238–241) enforces `base64gzip` `<= 32,768 B` (connector-ON `~29,952 B` / `~2,816 B` headroom; connector-OFF `31,980 B` / `788 B` headroom, untouched).

### Institutional Learnings Applied

- `2026-10-11-a-unit-file-content-pin-must-model-systemds-parser-not-the-files-bytes.md`: section-scoped extraction, bare-reset absence, leading-whitespace tolerance, no `| grep -q` under `pipefail`, shared needle between production check and mutants.
- `2026-09-19-every-systemd-claim-i-reasoned-was-inverted-by-a-thirty-second-measurement.md` & `2026-03-21-cloudflare-tunnel-server-provisioning.md`: never assume systemd directives compose cleanly with a Go binary from man pages; verify empirically under real systemd + `systemd-analyze --man=no verify`.
- `2026-12-07-a-journald-id-copied-into-the-stub-and-three-systemd-facts-the-container-could-not-show.md`: assert kernel-enforced process state (`/proc/<MainPID>/status` `NoNewPrivs`, `CapBnd`, `Seccomp`, `Uid`) rather than trusting unit text alone.
- `2026-12-23-ubuntu-2604-pqc-kex-rehearsal-gotchas-and-preboot-getty-mask.md`: mask `getty@.service`, `console-getty.service`, `getty.target`, and host-kernel units with `readlink == /dev/null` verification BEFORE `docker commit`, and support local opt-out (`BCS_TIERB=0`, refused under CI).
- `2026-12-10-cloudflared-pq-timeout-and-followthrough-api-filters.md`: preserve `TimeoutStartSec=60`; avoid literal `<<WORD` tokens inside shell test comments (`guard-vacuity-floor.test.sh` `heredoc_lines_of`).
- `2026-12-29-bastion-egress-static-guard-whitelists-and-token-sweep-traps.md`: keep `MIN_CASES` as a literal integer directly above the floor `if`; avoid column-0 `set -euo pipefail` inside multiline quoted strings; never use literal `10.0.1.10` (`web-1`) in new fixtures (`web-hosts-generic.test.sh`).

## Binding CTO Technical Rulings (2026-12-31)

Persisted in `knowledge-base/project/specs/feat-one-shot-14931-bastion-cloudflared-sandbox/decision-challenges.md`:

- **T1 (Directive set — Option A):** Rehearse and adopt 21 systemd sandboxing directives on `soleur-cloudflared.service`: the 16-directive canonical bastion baseline (`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`, `PrivateDevices=yes`, `ProtectKernelTunables=yes`, `ProtectKernelModules=yes`, `ProtectControlGroups=yes`, `RestrictNamespaces=yes`, `RestrictSUIDSGID=yes`, `LockPersonality=yes`, `CapabilityBoundingSet=`, `SystemCallFilter=@system-service`, `RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK`, `IPAddressDeny=169.254.169.254/32`, `InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init`) PLUS `MemoryDenyWriteExecute=yes`, `ProtectKernelLogs=yes`, `ProtectClock=yes`, `RestrictRealtime=yes`, `SystemCallArchitectures=native`, omitting `SystemCallErrorNumber=` (fail-loud `SIGSYS` / `ExecMainStatus=31`). Empirical fallback: if real-binary rehearsal against `cloudflared 2026.12.2` fails on any single additive directive (e.g. `MemoryDenyWriteExecute=yes`), drop only that directive with captured journal/status evidence rather than weakening the remaining set.
- **T2 (Rehearsal architecture — Option B matrix-leg suite):** Create standalone suite `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` modeled on `cloud-init-inngest-provision-unit.test.sh` Tier B, auto-registered in `deploy-script-tests`, registered in `apt-bounded.test.sh` `SPECS` and `suite-shard-legs.tsv`, and decoupled from `bastion-runcmd-rehearsal.test.sh` and `bastion-host-{create,replace}.yml`.
- **T3 (Guard 5 hardening & scope):** Extend `tok_ok` and `unit_row` in `apps/web-platform/infra/bastion.test.sh` to pin all 21 empirically verified directives, ban companion bypass directives (`IPAddressAllow`, `AmbientCapabilities`, `ReadOnlyPaths`, `ReadOnlyDirectories`, `BindReadOnlyPaths`, `TemporaryFileSystem`, `DeviceAllow`, `DevicePolicy`, `SupplementaryGroups`, `Group`, `DynamicUser`, `SystemCallErrorNumber`, `ExecStartPre`, duplicate/altered `ExecStartPost`), and add a Guard 5 `H1` neutered-validator loop. Keep `bastion-connector-id.service` explicitly out of scope.
- **T4 (Live rollout posture):** Opportunistic rollout on the next scheduled `bastion-host-replace` (`Status: adopting` in `ADR-327` addendum; zero dedicated `action-required` replace issue).

## Proposed Solution & Implementation Phases

### Phase 1 — Real-Binary Systemd Rehearsal Suite (`apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh`)

Build the standalone rehearsal suite FIRST (TDD / measure-before-hardening) so the exact 21 directives are empirically proven against the real pinned `cloudflared 2026.12.2` binary and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` under Ubuntu 26.04 `systemd` before finalizing Guard 5 pins:

1. **Harness & ADR-193/ADR-188/ARM-10d structure:**
   - Standard `set -uo pipefail`, `TMPDIR="${TMPDIR:-/var/tmp}"`, `assert_fixture_dir`, `pass()`/`fail()`/`chk()` instrument self-test, `FAILURES=()` append-only ledger, and single `EXIT` trap removing `$WORK` and container `bcs-tierb-$$`.
   - **Vacuity-floor & `PROMOTED_FILES` compliance (`scripts/guard-vacuity-floor.test.sh` ARM 5c + ARM 10d):** Increment `$cases` at call-site wrappers (e.g. `chk()`), **never** inside terminal verdict helpers `pass()`/`fail()`/`arm_skip()`. Follow the `apps/web-platform/infra/git-data-ownership.test.sh:369-380` whole-arm skip accounting pattern: declare `TIERB_ROWS=<M>`, and on a whole-arm Tier B skip (`BCS_TIERB=0` or ADR-188 `arm_skip`) increment `cases=$((cases + TIERB_ROWS))` at the call site and `skipped=$((skipped + TIERB_ROWS))` inside `arm_skip` (never touching `passes`). Place ONE unconditional literal `MIN_CASES=<tierA + tierB>` on the line immediately above the multi-line `if [[ "$cases" -lt "$MIN_CASES" ]]; then ... fi` (no blank/comment lines, no `$(...)`, and no second conditional Tier B floor), reporting via `printf` matching `\[FATAL\]|FAIL:|anti-vacuity|only [0-9]|assertions ran` and `exit 1` (never `fail()`), with `passes + fails + skipped == cases` conservation.
   - `UBUNTU_BASE` read dynamically from `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` (`ubuntu:26.04@sha256:...`).
   - `BCS_TIERB=0` local-only opt-out (hard `FAIL` if set under `CI` or `GITHUB_ACTIONS`); prefix loud ADR-188 Tier B skips with `BCS-TIERB` (never `T5`, `S1`, or `T17`, which `run-registered-suites.sh` L80–86 relays to `t5-skip-persistence-bound-7510.sh`).
   - `bcs_build_verdict` helper (mirroring `tb_build_verdict` in `cloud-init-inngest-provision-unit.test.sh:1515-1528`) with full unit self-test matrix (`0 -> ok`, `100` + `FIXTURE_APT_FAILED` -> `skip`, `125 -> skip`, all other codes -> `fail`).
   - **Shrink-only per-suite timeout budget (`<= 360 s` default in `suite-bounds-baseline.tsv`):** Set `APT_BUDGET_S=150` and `curl ... -m 60` so worst-case `150 + 60 + ~40 = 250 s` stays >100 s under the `360 s` default (no `_SUITE_BOUNDS` raise).
2. **Tier A (Offline static extraction, pin cross-check, & fail-closed self-tests — always runs, no `terraform` / `ssh-keygen` duplication):**
   - Extracts `/etc/systemd/system/soleur-cloudflared.service` and the exact `bastion-connector.sh install <ver> <deb_sha256>` pin directly from `apps/web-platform/infra/bastion-cloud-init.yml` in ~15 lines of Python, asserting both sit inside `%{ if bastion_tunnel_connector ~}` and contain **zero** `${` or `%{` template tokens (so any future interpolation fails loud instead of silently drifting; Terraform rendering and `bastion-connector.sh` byte-identity remain owned by `apps/web-platform/infra/bastion.test.sh` Guard 5 + SCRIPT BYTES, avoiding a 3rd duplicated 21-key `tpl_inputs()` map).
   - Reads `apps/web-platform/infra/bastion-connector.sh` directly.
   - Verifies the extracted `<ver>` and `<deb_sha256>` match `apps/web-platform/infra/cloudflared.provenance.md`.
   - Asserts `soleur-cloudflared.service` contains all 21 hardened directives inside `[Service]`.
   - Runs two Tier A fail-closed unit self-tests: (a) a mismatched `.deb` SHA256 fails closed (never skips or accepts), and (b) feeding a synthetic `${foo}` template token into the extractor fails closed (proving zero-interpolation enforcement is non-vacuous).
3. **Tier B (Real-binary Ubuntu 26.04 `systemd` container arm):**
   - Downloads `https://github.com/cloudflare/cloudflared/releases/download/<ver>/cloudflared-linux-amd64.deb` on the host with bounded `curl --proto =https --proto-redir =https -fsSL --connect-timeout 15 --retry 2 -m 60` into a `mktemp` file inside `$WORK` (which sits under `$TMPDIR`, same filesystem as `$TMPDIR/bcs-deb-cache`, so any failed download is auto-reaped by `trap cleanup EXIT` and `mv -f` is atomic; never `mktemp -u` per `run-registered-suites.test.sh` T12) and atomically moves it into content-addressed cache `$TMPDIR/bcs-deb-cache/<ver>-<sha256>.deb` after SHA256 verification (reusing the cached `.deb` when valid SHA256 already exists; transient `curl` transport failure routes to loud ADR-188 `skip_tierb` with `BCS-TIERB` tag; SHA256 mismatch is ALWAYS a hard `FAIL`).
   - Verifies exact `sha256sum` on the host against the rendered template pin, then copies the verified `.deb` into the running Ubuntu 26.04 container and extracts `./usr/bin/cloudflared` **inside the container** via `dpkg-deb --fsys-tarfile /tmp/cloudflared.deb | tar -xOf - ./usr/bin/cloudflared > /usr/bin/cloudflared && chmod 0755 /usr/bin/cloudflared` (portable across non-Debian hosts like Arch/macOS where host `dpkg-deb` is absent, and 0 `dpkg -i` / 0 `RAW_RE` matches in `apt-bounded.test.sh`).
   - Builds/reuses cached image `soleur-bcs-tierb:<hash>` strictly honoring `apt-bounded.test.sh` A10/A10b pins: remove any stale build container *before* the single-line `gd_apt_state_arm "$WORK/aptstate" "$APT_BUDGET_S" || { echo "FIXTURE-FAIL: the shared apt budget could not be armed" >&2; exit 2; }`; make the immediately next non-empty, non-comment statement the mounted `docker run` carrying `-v "$GD_APT_STATE:/work/apt"` and `> "$WORK/tierb-apt.log" 2>&1`; inside the container script, source `. /work/apt/apt-bounded.sh || exit 97` on its own line and call `gd_apt_install_bounded --no-install-recommends systemd systemd-sysv dbus ca-certificates curl python3 iproute2 || exit $?` at line start; consume `$WORK/tierb-apt.log` only via `gd_apt_out_tail "$WORK/tierb-apt.log" 2` (never raw `tail`/`head`). Pre-mask `getty@.service`, `console-getty.service`, `getty.target`, `systemd-resolved.service`, `systemd-sysctl.service`, `systemd-binfmt.service`, `systemd-modules-load.service`, `systemd-udevd.service`, `systemd-udev-trigger.service` with `readlink == /dev/null` assertion BEFORE `docker commit` (CTO Q27).
   - Boots ONE privileged systemd container (`docker run -d --name "bcs-tierb-$$" --privileged --cgroupns=private --cgroup-parent=docker.slice -e container=docker --tmpfs /run --tmpfs /run/lock --tmpfs /tmp`), waits for `multi-user.target`, creates system user `cloudflared`, adds `ip addr add 169.254.169.254/32 dev lo` (so a real route exists for the Live Proof 3 IMDS cgroup BPF check), stages synthesized fixture CA (`nameConstraints` permitting `api.cftunnel.com` and `o1.ingest.de.sentry.io`) into `/usr/local/share/ca-certificates/bcs.crt` + `update-ca-certificates`, generates leaf certs carrying `subjectAltName=DNS:<host>`, `extendedKeyUsage=serverAuth`, `basicConstraints=CA:FALSE`, launches an in-container Python TLS 1.3 HTTPS stub (`bcs-https-stub.py`, `allow_reuse_address=True`, `daemon_threads=True`, `json.dumps(..., separators=(",", ":"))`) listening on `127.0.0.2:443` (`api.cftunnel.com`, returning HTTP `503` on `GET /v1/root-ca` so `cloudflared` stays alive in retry backoff) and `127.0.0.3:443` (`o1.ingest.de.sentry.io`, returning HTTP `200` on `POST /api/222/store/` as required by `bastion-connector.sh:14`) mapped via `/etc/hosts`, installs the real extracted `/usr/bin/cloudflared` (`0755`), rendered `/etc/systemd/system/soleur-cloudflared.service` (`0644`), `/usr/local/sbin/bastion-connector.sh` (`0755`), `/etc/soleur/bastion-tunnel.env` (`0640 root:cloudflared`), `/etc/soleur/bastion-connector.env` (`0600 root:root`), `/var/lib/cloud/data/instance-id` (`i-bcs-rehearsal`), and **world-readable `0644`** sentinel files under `/etc/ssh/ssh_host_ed25519_key`, `/var/lib/cloud/instance/user-data.txt`, and `/run/cloud-init/sentinel` **before** starting the unit (so the `-` prefix in `InaccessiblePaths=-...` does not silently skip missing paths and `User=cloudflared` would be able to read them without `InaccessiblePaths=`).
   - **Live Proof 1 (Unmodified rendered `soleur-cloudflared.service` + real `cloudflared 2026.12.2`):**
     - `systemd-analyze --man=no verify /etc/systemd/system/soleur-cloudflared.service` exits `0` AND produces **empty stderr** (zero `Unknown lvalue`, `Unknown key name`, `Failed to parse`, or `Ignoring` warnings — backed by a 0.1 s negative control verifying a synthetic unit carrying `BogusDirective=yes` emits stderr and fails the check).
     - `systemctl daemon-reload && systemctl start --no-block soleur-cloudflared.service` (non-blocking because `Type=notify` waits for live edge `connectedSignal` on `:7844`).
     - Poll up to 20 s for `curl -fsS http://127.0.0.1:20241/diag/tunnel` returning HTTP `200` JSON with a 36-char UUID `connectorID` (also confirm `/metrics` answers HTTP `200`).
     - Assert `MainPID > 0`, `readlink /proc/$MAINPID/exe == /usr/bin/cloudflared` (run via `docker exec` as `root` due to Ubuntu `kernel.yama.ptrace_scope=1`), `SubState=start` (no `SIGSYS`/31, no systemd sandbox exit `200..243`, no `failed` state, zero `Operation not permitted` / `Permission denied` sandbox errors in `journalctl -u soleur-cloudflared.service`).
     - Assert `/proc/$MAINPID/status` kernel-enforced properties: `NoNewPrivs: 1`, `CapBnd: 0000000000000000`, `CapEff: 0000000000000000`, `Seccomp: 2`, `Uid` == `id -u cloudflared`.
     - Assert the `api.cftunnel.com:443` stub logged `GET /v1/root-ca` from `cloudflared` (proving `TUNNEL_POST_QUANTUM=true` bootstrap over TLS 1.3 + `AF_INET` + `MemoryDenyWriteExecute=yes` + `@system-service` works end-to-end).
     - Assert inside `$MAINPID`'s mount namespace (`/proc/$MAINPID/mountinfo`, read as `root`): mount point `/` carries `ro` (`ProtectSystem=strict` mounts `/`, not a separate `/etc`), `/proc/sys` carries `ro` (`ProtectKernelTunables=yes`), and `/etc/ssh`, `/var/lib/cloud`, and `/run/cloud-init` are mount targets whose root field (col 4) contains `/systemd/inaccessible/` with `ro` (active read/write errno assertions run as `User=cloudflared` in Live Proof 3).
     - Assert `systemctl show` effective properties on `soleur-cloudflared.service` itself: `IPAddressDeny == 169.254.169.254/32`, `SystemCallArchitectures == native`, `MemoryDenyWriteExecute == yes`, `RestrictAddressFamilies == AF_INET AF_UNIX AF_NETLINK`, and `SystemCallFilter` contains `@system-service` (since `Seccomp: 2` alone can be set by `MemoryDenyWriteExecute=yes` without `@system-service`).
   - **Live Proof 2 (`Type=notify` `AF_UNIX` from `MainPID` + `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id`):**
     - Stop `soleur-cloudflared.service` cleanly (`systemctl stop`, proving graceful shutdown under `TimeoutStopSec=45`).
     - Install a test-only runtime drop-in `/run/systemd/system/soleur-cloudflared.service.d/99-bcs-notify.conf` with an empty `ExecStart=` reset line followed by `ExecStart=/usr/bin/python3 /usr/local/lib/bcs-notify-launcher.py` (preserving default `NotifyAccess=main`, all 21 sandboxing directives, and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` intact). The Python launcher runs as `MainPID` inside all 21 directives (note per `systemd-wrapped-units` learning: `MainPID` is intentionally `python3` here; real binary identity was proved in Live Proof 1), strips `NOTIFY_SOCKET` from the child env, spawns `subprocess.Popen(["/usr/bin/cloudflared", ...])`, polls `http://127.0.0.1:20241/diag/tunnel`, sends `b"READY=1"` directly from `MainPID` over `socket.socket(AF_UNIX, SOCK_DGRAM)` to `os.environ["NOTIFY_SOCKET"]` (converting leading `@` to `\x00` for abstract sockets), forwards `SIGTERM` via a `threading.Event`, and waits on the child.
     - `systemctl daemon-reload && systemctl start soleur-cloudflared.service` (blocking start).
     - Poll a **fresh** UUID from `http://127.0.0.1:20241/diag/tunnel` during Live Proof 2 (restarting `cloudflared` generates a new UUID; never reuse Live Proof 1's UUID variable).
     - Assert `systemctl is-active soleur-cloudflared.service == active` and `systemctl show -p ExecStartPost soleur-cloudflared.service` contains `code=exited ; status=0`.
     - Assert the Sentry stub (`/api/222/store/`, parsed with Python `json.loads()`) received `stage=tunnel_connector`, `level=info`, `host_id=i-bcs-rehearsal`, `detail=connector_id=<fresh Live Proof 2 UUID>` — proving `Type=notify` `AF_UNIX` works from `MainPID` inside the sandbox, unit-wide cgroup `IPAddressDeny=169.254.169.254/32` does not block loopback `:20241` or Sentry, and `+` runs `bastion-connector.sh id` as root outside `InaccessiblePaths=-/var/lib/cloud` and `0600 root:root` permissions as designed.
     - Assert the synthesized `TUNNEL_TOKEN` appears in ZERO stub captures and ZERO `journalctl -u soleur-cloudflared.service` lines; then stop the service and remove `/run/systemd/system/soleur-cloudflared.service.d/99-bcs-notify.conf`.
   - **Live Proof 3 (Negative / anti-vacuity enforcement inside the same container):**
     - Run a quick (<1 s) un-sandboxed control (`setpriv --reuid=cloudflared --regid=cloudflared --clear-groups python3 /usr/local/lib/bcs-neg-probe.py control`) inside the same container proving that without the 21 directives: (a) `User=cloudflared` reads the `0644` sentinels `/etc/ssh/ssh_host_ed25519_key`, `/var/lib/cloud/instance/user-data.txt`, `/run/cloud-init/sentinel` cleanly, (b) `/etc/bcs-write-probe` raises DAC `EACCES` (and NOT `EROFS`), (c) `mmap(PROT_READ|PROT_WRITE|PROT_EXEC)` succeeds, (d) `socket.socket(AF_INET6, SOCK_DGRAM)` succeeds, and (e) TCP `connect()` to `169.254.169.254:80` returns `ECONNREFUSED` (proving the route on `lo` reaches TCP connect rather than `ENETUNREACH`).
     - Write a temporary unit `/run/systemd/system/bcs-neg-probe.service` directly from the extracted `[Service]` directives of `soleur-cloudflared.service`, stripping **`Type=`, `ExecStart=`, `ExecStartPost=`, `Restart*`, `Timeout*`, and `Environment*`** lines (critical: leaving original `ExecStart=/usr/bin/cloudflared` under `Type=oneshot` would launch `cloudflared` first and hang; `Restart=on-failure` fails to load under `Type=oneshot`; `ExecStartPost=-+` would invoke `bastion-connector.sh id`), then setting `Type=oneshot` and `ExecStart=/usr/bin/python3 /usr/local/lib/bcs-neg-probe.py sandbox` while keeping `User=cloudflared` and all 21 sandboxing directives verbatim.
     - Because `ProtectSystem=strict` + `PrivateTmp=yes` leave `/var/lib` read-only and `/tmp` private, `bcs-neg-probe.py` writes one compact JSON line (`separators=(",", ":")`) to `stdout`, read back via `journalctl -u bcs-neg-probe.service -o cat --no-pager` and parsed with `json.loads()`.
     - Run `bcs-neg-probe.service` executing probes that attempt: (a) reading the `0644` sentinels `/etc/ssh/ssh_host_ed25519_key`, `/var/lib/cloud/instance/user-data.txt`, `/run/cloud-init/sentinel` (`EACCES`/`ENOENT`); (b) writing `/etc/bcs-write-probe` (exact **`EROFS`**, proving the VFS read-only mount fires ahead of DAC `EACCES`); (c) creating `socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)` (exact **`errno.EAFNOSUPPORT`** from `RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK`); (d) TCP `connect()` to `169.254.169.254:80` (exact **`errno.EPERM`** from cgroup BPF `IPAddressDeny=`, never accepting `ENETUNREACH`); (e) allocating `PROT_READ|PROT_WRITE|PROT_EXEC` memory via `mmap` (**`e.errno in (errno.EPERM, errno.EACCES)`**, covering both seccomp `EPERM` and kernel >= 6.3 `PR_SET_MDWE` `EACCES`). Assert every single probe fails closed with its exact expected errno class.
4. **Suite registration & vacuity-floor promotion:**
   - Add `BCS="${DIR}/bastion-cloudflared-sandbox-rehearsal.test.sh"` and `"${BCS}${TAB}1${TAB}WORK${TAB}1"` to `apps/web-platform/infra/apt-bounded.test.sh` `SPECS`.
   - Promote `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` in the single canonical `PROMOTED_FILES='...'` assignment in `scripts/guard-vacuity-floor.test.sh` (required because `apps/web-platform/infra/` is in `DEFERRED_DIRS` with zero-slack `MAX_DEFERRED=47` at L1730).
   - Commit `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` to `HEAD` (required because `run-registered-suites.sh` L364 enumerates via `git ls-tree -r --name-only HEAD`), then run `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` — which updates **both** `apps/web-platform/infra/suite-shard-legs.tsv` and `apps/web-platform/infra/suite-durations.tsv` (`<floor_ms>\tfloor`, preserving the serial-CI `measured` provenance contract and label-set parity required by `.github/scripts/test/test-infra-suite-registration.sh:522-530`; do NOT hand-edit `suite-durations.tsv`).

#### Research Insights — Phase 1 Verbatim Harness & Guard Pins

- **`assert_fixture_dir` window rule (`plugins/soleur/test/lib/fixture-scan.py:870-880`):** `_rel_guard_window` stops at the enclosing function head, not top-level code. Invoke `assert_fixture_dir "$WORK"` as a standalone statement (never inside `$(...)` or a pipeline): (1) right after `WORK="$(mktemp -d "${TMPDIR}/bcs.XXXXXX")"`, (2) inside `cleanup()` right before `rm -rf "$WORK"`, and (3) at the top of every helper function (`mkfixtures`, `tierb`, etc.) that touches `"$WORK"`.
- **ARM 10d non-tautological conservation (`scripts/guard-vacuity-floor.test.sh:1989-2031`):**

  ```bash
  passes=0; fails=0; skipped=0; cases=0
  FAILURES=()
  pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
  fail() { fails=$((fails + 1)); FAILURES+=("$1"); printf '  FAIL %s\n       %s\n' "$1" "${2:-}" >&2; }
  arm_skip() { skipped=$((skipped + $1)); printf 'SKIP (loud): BCS-TIERB (%s rows): %s\n' "$1" "$2"; }
  skip_tierb() { cases=$((cases + TIERB_ROWS)); arm_skip "$TIERB_ROWS" "$1"; }
  chk() { cases=$((cases + 1)); if [ "$2" -eq 0 ]; then pass "$1"; else fail "$1" "${3:-}"; fi; }
  ```

  End the script with standalone multi-line `if` blocks (never `elif` per `2026-12-02` learning):

  ```bash
  MIN_CASES=<tierA + TIERB_ROWS>
  if [[ "$cases" -lt "$MIN_CASES" ]]; then
    printf '[FATAL] anti-vacuity assertion floor: only %d assertions ran/declared, expected >= %d\n' "$cases" "$MIN_CASES" >&2
    exit 1
  fi
  if [[ $((passes + fails + skipped)) -ne "$cases" ]]; then
    printf '[FATAL] accounting: passes(%d) + fails(%d) + skipped(%d) != cases(%d)\n' "$passes" "$fails" "$skipped" "$cases" >&2
    exit 1
  fi
  ```

- **Live Proof 2 Python `MainPID` notify launcher (`bcs-notify-launcher.py`):** Strip `NOTIFY_SOCKET` from `child_env`, start `subprocess.Popen(["/usr/bin/cloudflared", "--no-autoupdate", "tunnel", "--metrics", "127.0.0.1:20241", "--grace-period", "30s", "run"], env=child_env)`, poll `http://127.0.0.1:20241/diag/tunnel` using a `threading.Event` (interruptible on `SIGTERM`), send `b"READY=1"` via `socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)` to `("\x00" + sock_path[1:]) if sock_path.startswith("@") else sock_path`, forward `SIGTERM`/`SIGINT` to child, and bound shutdown with `wait(timeout=35)` -> `kill()`.
- **Compact JSON rule (`2026-12-24` learning):** Every `json.dumps(...)` in `bcs-https-stub.py` and `bcs-neg-probe.py` passes `sort_keys=True, separators=(",", ":")`, and assertions parse JSONL via `json.loads()` rather than whitespace-sensitive shell grep.

### Phase 2 — Harden `soleur-cloudflared.service` in `apps/web-platform/infra/bastion-cloud-init.yml`

Inside `%{ if bastion_tunnel_connector ~}` at `/etc/systemd/system/soleur-cloudflared.service` (`apps/web-platform/infra/bastion-cloud-init.yml:531-557`), add the 17 empirically verified directives (preserving the 4 existing directives for 21 total):

```ini
      NoNewPrivileges=yes
      ProtectSystem=strict
      ProtectHome=yes
      PrivateTmp=yes
      PrivateDevices=yes
      ProtectKernelTunables=yes
      ProtectKernelModules=yes
      ProtectKernelLogs=yes
      ProtectControlGroups=yes
      ProtectClock=yes
      RestrictNamespaces=yes
      RestrictSUIDSGID=yes
      RestrictRealtime=yes
      LockPersonality=yes
      MemoryDenyWriteExecute=yes
      CapabilityBoundingSet=
      SystemCallFilter=@system-service
      SystemCallArchitectures=native
      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
      IPAddressDeny=169.254.169.254/32
      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
```

*(Per CTO T1 empirical fallback: if Phase 1 real-binary rehearsal fails on any single additive directive such as `MemoryDenyWriteExecute=yes`, drop only that directive with captured journal/status evidence, update the Phase 3 Guard 5 list and `discoverability_test` accordingly, and document the measurement in `ADR-327`.)*

### Phase 3 — Extend Guard 5 in `apps/web-platform/infra/bastion.test.sh`

1. **Extend `tok_ok` (`bastion.test.sh:2650-2718`):**
   - Pin all 21 directives in `[Service]` via exact single-occurrence equality `got == [v]` — **keeping the original 4 directives (`NoNewPrivileges`, `ProtectSystem`, `ProtectHome`, `PrivateTmp`) FIRST in the loop** so existing Mutant 4 (`bastion.test.sh:2755-2763`) continues failing on `ProtectSystem` first, and formatting only empty expected values with `v or "''"` so non-empty `v` stays unquoted and existing `unit_row` `EXPECT=` anchors (`bastion.test.sh:2745-2755`) stay intact.
   - Pin exact single `ExecStartPost == ['-+/usr/local/sbin/bastion-connector.sh id']`, exact single `EnvironmentFile == ['/etc/soleur/bastion-tunnel.env']`, and exact single `Environment == ['TUNNEL_POST_QUANTUM=true']` in `[Service]` `kv` (and remove `ExecStartPost=...` from the L2664 whole-file substring loop so removed/altered/moved-to-`[Unit]` mutants emit the unified `[Service] ExecStartPost is ...` diagnostic).
   - Ban all **36** companion/alias bypass directives across `[Service]` (35 keys) and `[Unit]` (1 key), keeping the filesystem-reopener group's diagnostic `"soleur-cloudflared.service reopens ProtectSystem=strict: %s"` so `bastion.test.sh:2777` stays intact:
     - Filesystem reopeners & dynamic dirs (`[Service]`): `ReadWritePaths`, `ReadWriteDirectories`, `BindPaths`, `ReadOnlyPaths`, `ReadOnlyDirectories`, `BindReadOnlyPaths`, `TemporaryFileSystem`, `StateDirectory`, `CacheDirectory`, `LogsDirectory`, `RuntimeDirectory`, `ConfigurationDirectory`, `RootDirectory`, `RootImage`, `MountImages`, `ExtensionImages`, `ExtensionDirectories`
     - Legacy mask-reset alias (`[Service]`): `InaccessibleDirectories` (bare `InaccessibleDirectories=` resets `InaccessiblePaths=` to empty)
     - Root-opened credential injection (`[Service]`): `LoadCredential`, `LoadCredentialEncrypted`, `SetCredential`, `ImportCredential`
     - Network/IP/netns bypass (`[Service]`): `IPAddressAllow`, `NetworkNamespacePath`
     - Capability, device, identity, & seccomp-mask bypass (`[Service]`): `AmbientCapabilities`, `DeviceAllow`, `DevicePolicy`, `SupplementaryGroups`, `Group`, `DynamicUser`, `PermissionsStartOnly`, `SystemCallErrorNumber`, `UnsetEnvironment`, `TimeoutSec`
     - Unsandboxed lifecycle exec hooks (`[Service]`): `ExecStartPre`, `ExecCondition`, `ExecReload`, `ExecStop`, `ExecStopPost`
     - Namespace sharing (`[Unit]` — parse `[Unit]` KV pairs in `tok_ok`): `JoinsNamespaceOf`
2. **Extend `unit_row` mutation battery (`bastion.test.sh:2726-2812`):**
   - Keep `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes` consecutive in `bastion-cloud-init.yml` so existing `unit_row` anchors (`bastion.test.sh:2755-2758`) remain intact.
   - Write every Guard 5 RED mutant appended to `G5_RED=()` to a unique filename (`$WORK/un$((cases + 1)).raw`, replacing the shared `"$WORK/bootcmd.raw"` path reuse on the 5 `ENABLE_LINE` RED mutants at `L2791-2801` with unique `$WORK/bc$((cases + 1)).raw`, and including existing `on_fatal.raw` at `L2722` plus all `unit_row` and `ENABLE_LINE` RED mutants — 27 existing + `K_red` new) for the new Guard 5 `H1` neutered-validator loop (re-running every RED mutant against `true`, pinning exact `${#G5_RED[@]} == G5_RED_N`, and asserting `0 $G5_RED_N`, matching `SET_RED`/`CN_RED` verbatim).
   - Add per-directive removal, weakening, and duplicate-override mutants across the newly added directives (including empty-value reset `SystemCallFilter=` / `RestrictAddressFamilies=` / `IPAddressDeny=` / `InaccessiblePaths=` followed by a second line, tilde negation `SystemCallFilter=~@mount` / `RestrictAddressFamilies=~AF_PACKET`, non-empty `CapabilityBoundingSet=CAP_NET_RAW`, widened `RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK`, wrong-section `[Unit]` move, duplicate `[Service]` section appended after `[Install]`, inline `#` comment smuggling `MemoryDenyWriteExecute=yes # hardened`, and leading-whitespace + spaces-around-`=` bypass (`IPAddressAllow = any` indented with spaces).
   - Add companion-bypass & exact-pin RED mutants: `IPAddressAllow=169.254.169.254/32`, `IPAddressAllow=any`, `NetworkNamespacePath=/run/netns/x`, `AmbientCapabilities=CAP_NET_BIND_SERVICE`, `ReadOnlyPaths=/etc/ssh`, `ReadOnlyDirectories=/etc/ssh`, `BindReadOnlyPaths=/var/lib/cloud`, `TemporaryFileSystem=/etc/ssh`, `InaccessibleDirectories=`, `StateDirectory=cloud`, `RootDirectory=/`, `LoadCredential=k:/etc/soleur/bastion-connector.env`, `DeviceAllow=/dev/null rw`, `DevicePolicy=auto`, `SupplementaryGroups=root`, `Group=root`, `DynamicUser=yes`, `PermissionsStartOnly=yes`, `SystemCallErrorNumber=EPERM`, `UnsetEnvironment=TUNNEL_POST_QUANTUM`, `TimeoutSec=5`, `[Unit] JoinsNamespaceOf=ssh.service`, second `EnvironmentFile=/etc/soleur/bastion-connector.env`, second `Environment=TUNNEL_POST_QUANTUM=0`, `ExecStartPre=+/bin/true`, `ExecCondition=+/bin/true`, `ExecReload=+/bin/true`, `ExecStop=+/bin/true`, `ExecStopPost=+/bin/true`, and `ExecStartPost` removed / altered / moved-to-`[Unit]` / duplicated (`ExecStartPost=+/bin/true`).
   - Retain non-canonical must-PASS rows (unrelated `[Service]` directive `LimitNOFILE=65536` and read-only state command in `runcmd`).
   - Preserve `NFT_RAN="${NFT_RAN:-0}"` and `MIN_CASES=$((<new_base> + 6 * NFT_RAN))` (`new_base = 608 + K_total + 1`, where `+1` is `H1`) directly above the floor `if` (`bastion.test.sh:3346-3348`) with exact assertion delta comment.

### Phase 4 — Architecture Record (`ADR-327`) & Full Verification

1. Update `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`:
   - Append `(Discharged 2026-12-31 by #14931 addendum below)` on the `2026-12-29` `Accepted shared-CDN SNI residual (T3)` bullet (`L939-943`, matching `ADR-327`'s existing discharge pattern so no stale negative claim saying `#14931` is pending survives).
   - Append the `2026-12-31 (#14931)` addendum recording:
     - The 21 empirically verified directives on `soleur-cloudflared.service` (and empirical proof summary from `bastion-cloudflared-sandbox-rehearsal.test.sh` against real `cloudflared 2026.12.2` + `ExecStartPost=-+`),
     - CTO rulings T1–T4 (`bastion-cloudflared-sandbox-rehearsal.test.sh` decoupled from `bastion-boot-rehearsal` recovery arm; Guard 5 companion-bypass closure + `H1`; `bastion-connector-id.service` kept out of scope; opportunistic rollout on next scheduled `bastion-host-replace`),
     - Residual note on `:7844` QUIC/HTTP2 edge registration (offline stub covers `api.cftunnel.com:443` bootstrap + `:20241` + `AF_NETLINK` + `Type=notify` `AF_UNIX` + `ExecStartPost=-+`, not external `:7844`; Hetzner public IPv6 is off and nftables drops IPv6 wire egress, while kernel `AF_INET6` is not sysctl-disabled so dual-stack `:7844` probes rely on Go/`quic-go` tolerating `EAFNOSUPPORT` and falling back to `AF_INET`),
     - Measured connector-ON and connector-OFF `base64gzip` stored sizes against the `32,768 B` Hetzner cap,
     - `Status: adopting (code live at merge; live soleur-bastion adopts on its next scheduled bastion-host-replace)`.
2. Run every targeted verification suite listed in `## Acceptance Criteria` and confirm clean `git status`.

## Files to Edit

- `apps/web-platform/infra/bastion-cloud-init.yml` — add the 17 newly verified systemd sandboxing directives (21 total) to `/etc/systemd/system/soleur-cloudflared.service` `[Service]` inside `%{ if bastion_tunnel_connector ~}`.
- `apps/web-platform/infra/bastion.test.sh` — extend Guard 5 (`tok_ok`, `unit_row`, 36 companion/alias bypass bans across `[Service]` + `[Unit]`, exact single `ExecStartPost`/`EnvironmentFile`/`Environment` pins, unique-file `G5_RED` `H1` neutered-validator loop, updated `MIN_CASES`).
- `apps/web-platform/infra/apt-bounded.test.sh` — add one `SPECS` entry (`BCS`, `1` unmounted + `1` mounted `docker run` site, state var `WORK`) for `bastion-cloudflared-sandbox-rehearsal.test.sh`.
- `apps/web-platform/infra/suite-durations.tsv` — updated automatically alongside `suite-shard-legs.tsv` by `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (`floor` row, preserving serial-CI `measured` provenance and label-set parity per `test-infra-suite-registration.sh:522-530`).
- `apps/web-platform/infra/suite-shard-legs.tsv` — regenerate via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (after committing the new suite file to `HEAD`) to table the new suite.
- `scripts/guard-vacuity-floor.test.sh` — add `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` to the single canonical `PROMOTED_FILES` assignment so `n_deferred` stays at `47 <= MAX_DEFERRED` (ARM 5c zero-slack shrink-only ratchet).
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` — append `2026-12-31 (#14931)` addendum (CTO T1–T4, measured byte budgets, `:7844` edge-path residual note, `Status: adopting`).

## Files to Create

- `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` — standalone ADR-252 matrix-leg suite rehearsing the real pinned `cloudflared 2026.12.2` Go binary and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` under Ubuntu 26.04 `systemd` PID 1 with positive, kernel-state, notify/`ExecStartPost`, and negative enforcement assertions.

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` and matched zero open code-review issues referencing `bastion-cloud-init.yml`, `bastion.test.sh`, `bastion-runcmd-rehearsal.test.sh`, `soleur-cloudflared`, `apt-bounded.test.sh`, or `suite-shard-legs.tsv`.

## Infrastructure (IaC)

**Gate Verdict:** PASS (reviewed by `soleur:engineering:infra:terraform-architect`).

### Terraform changes

- **`.tf` & lockfile diff:** None. Zero `.tf` files and zero `.terraform.lock.hcl` entries change (`bastion.tf` already renders `bastion-cloud-init.yml` via `templatefile()` + `base64gzip()`).
- **Locked providers (unchanged, `terraform init -lockfile=readonly`):** Terraform CLI `>= 1.7` (CI `1.10.5`); `hetznercloud/hcloud` `1.63.0`, `cloudflare/cloudflare` `4.52.7`, `hashicorp/tls` `4.3.0`, `hashicorp/random` `3.9.0`, `betterstackhq/better-uptime` `0.20.17`, `betterstackhq/logtail` `11.2.0`, `dopplerhq/doppler` `1.21.2`, `integrations/github` `6.12.1`, `supabase/supabase` `1.11.0`.
- **Sensitive variables:** None added or modified (`hr-tf-variable-no-operator-mint-default` preserved).

### Apply path

- **On-merge push-triggered workflows (verified via `yaml.safe_load` over `.github/workflows/*.yml`):**
  - `apply-web-platform-infra.yml` fires on `apps/web-platform/infra/**` push to `main`, but performs **zero bastion mutation** (all 5 bastion addresses in `tests/scripts/lib/bastion-resources.txt` are in `OPERATOR_APPLIED_EXCLUSIONS`) and **zero Terraform resource diff** (no `.tf` files change).
  - `infra-validation.yml` and `validate-vector-config.yml` (`apps/web-platform/infra/*.sh`, `contents: read`) fire on push to `main` (read-only CI validation).
  - `web-platform-release.yml` fires on `apps/web-platform/**` push to `main` (its `paths:` glob includes `apps/web-platform/infra/**`, so merging runs a web-platform container release/deploy cycle — zero app-code change and zero VM/infra mutation on `soleur-bastion`).
  - Zero other push-triggered infra apply/mirror workflows (`apply-deploy-pipeline-fix.yml`, `zot-image-mirror.yml`, etc.) match any changed file (including `scripts/guard-vacuity-floor.test.sh`).
- **Immutable replace (`hr-prod-host-config-change-immutable-redeploy`, CTO T4):** Live adoption on `soleur-bastion` rides opportunistically on the next scheduled owner-authorized `apply_target=bastion-host-replace` dispatch (`plan_only=true` then `plan_only=false` with `confirm=REPLACE-bastion@<sha>`, gated by `bastion-boot-rehearsal`, `web-platform-infra-apply` reviewer, F8 live connector guard, and post-apply `bastion_boot_verify` + `bastion_connector_verify`). Zero in-place edits or SSH modifications.
- **Blast radius & HA failover:** Strictly scoped to `-replace='hcloud_server.bastion'` (`shutdown_before_deletion = true`, `--grace-period 30s`, `TimeoutStopSec=45`); `web-2` serves live Cloudflare Tunnel HA traffic throughout replacement.

### Host fan-out

- None. Zero `terraform_data` SSH provisioners are added, modified, or targeted.

### Distinctness / drift safeguards

- `hcloud_server.bastion` precondition enforces `length(local.bastion_user_data) <= 32768` (`base64gzip`). Because `soleur-cloudflared.service` lives inside `%{ if bastion_tunnel_connector ~}`, connector-OFF has a `0 B` delta (`31,980 B` / `788 B` headroom preserved) and connector-ON (`~29,952 B` / `~2,816 B` headroom) grows by only ~60–80 B compressed.
- Guard 5 (`bastion.test.sh` `tok_ok`/`unit_row`/`H1`) prevents static directive drift/bypass; `bastion-cloudflared-sandbox-rehearsal.test.sh` prevents real-binary runtime regressions in `deploy-script-tests` CI.

### Vendor-tier reality check

- Zero new vendor resources, zero tier changes, **EUR 0 cost delta** (Hetzner `cpx12`, Cloudflare Tunnel, Better Stack, and Sentry resources unchanged).

## Downtime & Cutover

- **At PR merge:** **Zero bastion downtime and zero live bastion VM mutation.** `apply-web-platform-infra.yml` skips all 5 bastion addresses (`OPERATOR_APPLIED_EXCLUSIONS`) and plans zero Terraform changes; `web-platform-release.yml` fires on the `apps/web-platform/**` path filter (standard zero-downtime app image rollout with zero app-code diff).
- **At next scheduled `bastion-host-replace` (CTO T4):** Zero user-facing downtime. `soleur-bastion` serves management-plane tunnel redundancy alongside `web-2` (`var.tunnel_connector_holders = ["web-2", "bastion"]`). The F8 connector guard refuses replacement unless `web-2`'s connector is live, `shutdown_before_deletion = true` drains `soleur-cloudflared.service` cleanly (`--grace-period 30s`), and rollback is a single revert PR followed by `bastion-host-replace`.

## Architecture Decision (ADR/C4)

### ADR

- Amend `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` with a `2026-12-31 (#14931)` addendum documenting the 21-directive rehearsed `soleur-cloudflared.service` hardening posture, CTO rulings T1–T4, standalone `bastion-cloudflared-sandbox-rehearsal.test.sh` architecture, Guard 5 companion-bypass closure + `H1`, measured byte budgets, and `Status: adopting`.

### C4 views

- **No C4 edit required**, verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (`13/13 PASS` on base HEAD):
  - **External human actors:** Unchanged (`founder` operator).
  - **External systems / vendors:** `tunnel` (Cloudflare Tunnel), `sentry`, and `github` are already modeled (`#external`); zero new external systems or vendors.
  - **Containers / data stores touched:** `platform.infra.bastion` is already modeled; zero new containers or data stores.
  - **Actor/surface access relationships & descriptions:** `model.c4:564,1331` reference `soleur-cloudflared.service` only for `User=cloudflared`, `TUNNEL_POST_QUANTUM=true`, `EnvironmentFile=`, and `shutdown_before_deletion=true` — none are falsified by adding systemd sandboxing directives, and no embedded workflow/monitor count in `model.c4` changes (`c4-count-parity.test.sh` stays `13/13 PASS`).

### Sequencing

- The `ADR-327` addendum lands in the same PR as the `bastion-cloud-init.yml`, `bastion.test.sh`, and `bastion-cloudflared-sandbox-rehearsal.test.sh` changes, marked `Status: adopting (live on soleur-bastion from its next scheduled bastion-host-replace)`.

## User-Brand Impact

- **If this lands broken, the user experiences:** Merging `#14931` performs zero live VM mutations on `soleur-bastion`, so live `app.soleur.ai` users experience zero impact at merge. If an incompatible directive slipped past CI onto a future `bastion-host-replace`, `soleur-cloudflared.service` would fail to start on the new bastion (surfacing immediately in `bastion_boot_verify` / `bastion_connector_verify` as `tunnel_connector_start warning` with `Result=signal ExecMainStatus=31` or `200..243` and failing the replace run's post-READY connector proof) while `web-2` continues serving live Cloudflare Tunnel traffic uninterrupted.
- **If this leaks, the user's data / workflow / money is exposed via:** No end-user PII, workspace data, auth tokens, or billing data live on `soleur-bastion`. Tightening `soleur-cloudflared.service` strictly *reduces* post-compromise blast radius of `cloudflared` (which already holds `TUNNEL_TOKEN` under `User=cloudflared`) by blocking kernel capabilities, device nodes, 32-bit syscall ABIs, realtime scheduling, IMDS `169.254.169.254/32` at the cgroup layer, and local `/etc/ssh` / `/var/lib/cloud` / `/run/cloud-init` reads.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Chosen `none` over `single-user incident` because `soleur-bastion` holds zero customer data or auth surfaces, this PR performs zero live VM mutations on merge, and `web-2` provides live HA Cloudflare Tunnel failover if a future bastion replacement's connector fails to start.
- `threshold: none, reason: Defense-in-depth systemd unit hardening and CI rehearsal for soleur-bastion touching zero end-user auth, tenant data, billing, or public webapp paths, with zero VM mutations on merge and live HA tunnel failover on web-2.`

## Observability

```yaml
liveness_signal:
  what: "soleur-cloudflared.service 21-directive systemd sandboxing pin (Guard 5 in bastion.test.sh) + real-binary cloudflared 2026.12.2 systemd rehearsal (bastion-cloudflared-sandbox-rehearsal.test.sh) + live post-replace connector census (count=2, versions_ok, pq_strict)"
  cadence: "per-PR and main-push CI (deploy-script-tests matrix leg in infra-validation.yml) + every-15-min scheduled-inngest-health.yml connector_census"
  alert_target: "GitHub Actions workflow run log / notify-main-failure issue on main push (Layer 6), Sentry web-platform project (tunnel_connector_start warning with Result + ExecMainStatus), and scheduled-inngest-health.yml [ci/tunnel-connector-drift] GitHub issue"
  configured_in: "apps/web-platform/infra/bastion-cloud-init.yml; apps/web-platform/infra/bastion.test.sh; apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh; .github/workflows/infra-validation.yml; .github/workflows/scheduled-inngest-health.yml"
error_reporting:
  destination: "GitHub Actions workflow run log (Layer 6) for CI Guard 5 and real-binary rehearsal; Sentry web-platform project (Layer 3) for boot-time tunnel_connector_start warning (Result + ExecMainStatus); Sentry bastion-identity project for non-paging connector_id info"
  fail_loud: "Omitting SystemCallErrorNumber= makes any seccomp violation terminate cloudflared immediately with SIGSYS (Result=signal ExecMainStatus=31) and any systemd namespace/sandbox setup fault exit 200..243; at boot, bastion-cloud-init.yml captures systemctl show -p Result -p ExecMainStatus soleur-cloudflared.service into Sentry web-platform tunnel_connector_start warning detail, and bastion-host-replace.yml post-READY bastion_connector_verify fails red if no connector_id arrives"
failure_modes:
  - mode: "Future cloudflared version bump or Go runtime upgrade invokes a syscall outside @system-service or maps W+X memory under MemoryDenyWriteExecute=yes"
    detection: "Layer 6 workflow run log / ::error:: — bastion-cloudflared-sandbox-rehearsal.test.sh extracts the exact .deb pinned in bastion-cloud-init.yml, boots real cloudflared under unmodified soleur-cloudflared.service in Ubuntu 26.04 systemd, and fails RED if MainPID crashes (SIGSYS/31 or 200..243), :20241/diag/tunnel fails to answer, or api.cftunnel.com GET /v1/root-ca is never received"
    alert_route: "GitHub Actions deploy-script-tests failure on PR and notify-main-failure alert on main push"
  - mode: "Hardening directive removed, weakened, duplicated, moved to [Unit], or bypassed via companion directive (IPAddressAllow, AmbientCapabilities, ReadOnlyPaths, SystemCallErrorNumber, ExecStartPre, extra ExecStartPost)"
    detection: "Layer 6 workflow run log / ::error:: — bastion.test.sh Guard 5 (tok_ok / unit_row / H1) fails RED on rendered connector-ON cloud-init"
    alert_route: "GitHub Actions deploy-script-tests failure on PR and notify-main-failure alert on main push"
  - mode: "ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id broken by unit directives (cannot read /var/lib/cloud/data/instance-id or 0600 root:root /etc/soleur/bastion-connector.env or dial :20241)"
    detection: "Layer 6 workflow run log — bastion-cloudflared-sandbox-rehearsal.test.sh Live Proof 2 fails RED if Sentry identity stub does not receive connector_id=<UUID> + host_id=i-bcs-rehearsal; on live replace, bastion_connector_verify fails red and Sentry web-platform receives tunnel_connector_id warning (why=no_id or why=id_send_failed)"
    alert_route: "GitHub Actions deploy-script-tests failure (pre-merge) + Sentry web-platform boot-stage warning and bastion-host-replace summary (post-replace)"
  - mode: "Sustained bastion connector outage on live host after future replace"
    detection: "Layer 6 workflow run log — scheduled-inngest-health.yml connector_census reads Cloudflare Tunnel connections API every 15 min and detects under_expected (0 < count < 2) or zero_connectors (count == 0)"
    alert_route: "scheduled-inngest-health.yml action-required GitHub issue [ci/tunnel-connector-drift]"
logs:
  where: "GitHub Actions workflow run log (infra-validation.yml deploy-script-tests + scheduled-inngest-health.yml); Sentry web-platform (warnings/fatals) and bastion-identity (connector_id info); local volatile systemd journald on soleur-bastion (unshipped, no Vector)"
  retention: "GitHub Actions 90 days; Sentry 30 days; bastion journald volatile until next host replace"
discoverability_test:
  command: "python3 -c 'print(\"HARDENED_OK\") if all(__import__(\"re\").search(r\"(?m)^\\s*\"+__import__(\"re\").escape(d)+r\"\\s*$\",open(\"apps/web-platform/infra/bastion-cloud-init.yml\").read().split(\"- path: /etc/systemd/system/soleur-cloudflared.service\",1)[1].split(\"[Service]\",1)[1].split(\"[Install]\",1)[0]) for d in [\"NoNewPrivileges=yes\",\"ProtectSystem=strict\",\"ProtectHome=yes\",\"PrivateTmp=yes\",\"PrivateDevices=yes\",\"ProtectKernelTunables=yes\",\"ProtectKernelModules=yes\",\"ProtectKernelLogs=yes\",\"ProtectControlGroups=yes\",\"ProtectClock=yes\",\"RestrictNamespaces=yes\",\"RestrictSUIDSGID=yes\",\"RestrictRealtime=yes\",\"LockPersonality=yes\",\"MemoryDenyWriteExecute=yes\",\"CapabilityBoundingSet=\",\"SystemCallFilter=@system-service\",\"SystemCallArchitectures=native\",\"RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK\",\"IPAddressDeny=169.254.169.254/32\",\"InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init\"]) else __import__(\"sys\").exit(1)'"
  expected_output: "HARDENED_OK"
```

## Encryption Posture

```yaml
at_rest:
  - store: "bastion.baked_credentials_on_host (/etc/soleur/bastion-tunnel.env, /etc/soleur/bastion-connector.env, /etc/systemd/system/soleur-cloudflared.service)"
    mechanism: "plaintext-exception"
    pqc_status: "plaintext-exception"
    evidence: "apps/web-platform/infra/bastion-cloud-init.yml (/etc/soleur/bastion-tunnel.env 0640 root:cloudflared, /etc/soleur/bastion-connector.env 0600 root:root, /etc/systemd/system/soleur-cloudflared.service 0644 root:root); scripts/encryption-posture-ledger.json (bastion.baked_credentials_on_host row)"
    defends_against: "nothing at rest; there is no user data on this disk to protect (runtime POSIX permissions, User=cloudflared, ProtectSystem=strict, and InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init provide process-level DAC/mount isolation only, not at-rest disk encryption)"
    does_not_defend: "Physical disk seizure, Hetzner hypervisor inspection, root reading user_data from the Hetzner metadata endpoint, or main-root Terraform state (r2.terraform_state_backend) holding host key, Better Stack heartbeat URL, bastion Logs ingest token, tunnel token, and bastion-identity DSN in clear (zero end-user PII or workspace data)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:no read of at-rest files from outside the zero-inbound bastion host; verified at build/CI time via bastion.test.sh and bastion-cloudflared-sandbox-rehearsal.test.sh"
in_transit:
  - connection: "bastion cloudflared connector -> Cloudflare edge (soleur-web-platform tunnel) — api.cftunnel.com:443 bootstrap leg"
    enforced_at: "apps/web-platform/infra/bastion-cloud-init.yml (soleur-cloudflared.service Environment=TUNNEL_POST_QUANTUM=true + bastion-connector.sh install 2026.12.2)"
    tls: "TLS 1.3 + X25519MLKEM768 with TLS 1.2 classical fallback (Go 1.27.5 crypto/tls)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "Go 1.27.5 crypto/tls default X25519MLKEM768 in cloudflared 2026.12.2; live bastion replace run 52758581395 (2026-12-30) verified pq_strict"
    does_not_defend: "TLS SNI spoofing by a compromised cloudflared process dialing another Cloudflare-proxied domain on shared Anycast VIPs (104.18.0.109/104.18.1.109), bounded to unprivileged skuid cloudflared"
    disclosed_as: "not-publicly-claimed"
  - connection: "bastion cloudflared connector -> Cloudflare edge (soleur-web-platform tunnel) — udp+tcp/7844 tunnel leg"
    enforced_at: "apps/web-platform/infra/bastion-cloud-init.yml (soleur-cloudflared.service Environment=TUNNEL_POST_QUANTUM=true)"
    tls: "TLS 1.3 + X25519MLKEM768 strict (closed-loop Cloudflare Tunnel per ADR-343 / ADR-327)"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "cloudflared 2026.12.2 TUN-11733/TUN-11734; live census 2026-12-30 pqc_verdict=pq_strict 2 0 0"
    does_not_defend: "Compromise of Cloudflare edge termination, TUNNEL_TOKEN theft on a running host, or unencrypted internal zot :5000 origin leg tracked in #14368"
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "The bastion root disk holds zero end-user data; LUKS would require a boot unlock secret on a host whose only secrets are its own host key, the Better Stack heartbeat URL, the bastion-only Logs ingest token, and the tunnel token (already baked on web-2 and in r2.terraform_state_backend), moving rather than eliminating plaintext."
  tracking_issue: "#9421"
  reevaluate_when: "soleur-bastion stores any tenant credential or end-user data beyond OS, journald, host key, Better Stack heartbeat URL, bastion Logs ingest token, and TUNNEL_TOKEN"
  expires_on: "2027-02-15"
```

## Guard Contract

### Guard 1 — `soleur-cloudflared.service` static parser-aware sandboxing & bypass guard (`bastion.test.sh` Guard 5)

**Property.** Every rendered connector-ON `/etc/systemd/system/soleur-cloudflared.service` unit in `apps/web-platform/infra/bastion-cloud-init.yml` declares all 21 hardened systemd sandboxing directives exactly once inside `[Service]` with exact canonical values, carries zero companion/alias override or reopener directives across `[Service]` (35 keys: `ReadWritePaths`, `ReadWriteDirectories`, `BindPaths`, `ReadOnlyPaths`, `ReadOnlyDirectories`, `BindReadOnlyPaths`, `TemporaryFileSystem`, `StateDirectory`, `CacheDirectory`, `LogsDirectory`, `RuntimeDirectory`, `ConfigurationDirectory`, `RootDirectory`, `RootImage`, `MountImages`, `ExtensionImages`, `ExtensionDirectories`, `InaccessibleDirectories`, `LoadCredential`, `LoadCredentialEncrypted`, `SetCredential`, `ImportCredential`, `IPAddressAllow`, `NetworkNamespacePath`, `AmbientCapabilities`, `DeviceAllow`, `DevicePolicy`, `SupplementaryGroups`, `Group`, `DynamicUser`, `PermissionsStartOnly`, `SystemCallErrorNumber`, `UnsetEnvironment`, `TimeoutSec`, `ExecStartPre`, `ExecCondition`, `ExecReload`, `ExecStop`, `ExecStopPost`) and `[Unit]` (`JoinsNamespaceOf`), pins exact single `User=cloudflared`, `EnvironmentFile=/etc/soleur/bastion-tunnel.env`, `Environment=TUNNEL_POST_QUANTUM=true`, prefix-free `ExecStart=/usr/bin/cloudflared ...`, and single `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id`, with zero drop-ins, zero shadowing unit copies, zero line continuations, and closed `bootcmd`/`runcmd` unit commands.

**Assembly.** Structural chokepoint over the Terraform-rendered connector-ON cloud-init YAML (`$WORK/on.raw`) in `apps/web-platform/infra/bastion.test.sh` `tok_ok()`, parsing `[Service]` and `[Unit]` section key-value tuples after YAML decode (modelling systemd section scope, merged duplicate `[Service]` sections, duplicate last-wins overrides, empty-value resets, inline `#` comments, tilde negations, drop-in hierarchy, line continuations, unit path shadowing, and `bootcmd`/`runcmd` mutations), driven by `unit_row()` mutations confined to the unit slice, verified non-vacuous by a dedicated Guard 5 `H1` loop (`G5_RED`) re-running every RED mutant against `true` plus the literal `MIN_CASES` floor.

**Threat model.** Accidental drift or partial-hardening regressions during template refactors (weakening a directive, appending a duplicate/reset override or second `[Service]` section, moving a directive to `[Unit]`, or adding a companion/alias bypass such as `InaccessibleDirectories=`, `LoadCredential=`, `StateDirectory=`, `IPAddressAllow=any`, `ReadOnlyPaths=/etc/ssh`, `TimeoutSec=`, `[Unit] JoinsNamespaceOf=`, `AmbientCapabilities=`, `SystemCallErrorNumber=EPERM`, second `EnvironmentFile=`, or a second `ExecStartPost=+...` that leaves positive pins green while neutralizing sandboxing). Accepted residual: `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` runs unsandboxed as root by design (requires `0600 root:root` env and `/var/lib/cloud/data/instance-id`); deliberate evasion via obfuscated runtime shell commands outside `soleur-cloudflared`/`/systemd/` literals is outside this static guard's scope and covered by code review + Guard 2 runtime rehearsal.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove, weaken, duplicate-override, empty-reset, tilde-negate, append in a second `[Service]` section, smuggle an inline `#` comment, or move to `[Unit]` any of the 21 `[Service]` directives or `ExecStartPost` (e.g. `CapabilityBoundingSet=CAP_NET_RAW`, `SystemCallFilter=~@mount`, `RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK`, `MemoryDenyWriteExecute=yes # hardened`, `IPAddressDeny=` reset) | RED (`tok_ok`) |
| 2 | Add a second compliant-looking companion/alias bypass while keeping all 21 directives intact (`InaccessibleDirectories=`, `LoadCredential=k:/etc/soleur/bastion-connector.env`, `StateDirectory=cloud`, `RootDirectory=/`, `IPAddressAllow=169.254.169.254/32`, indented `IPAddressAllow = any`, `NetworkNamespacePath=/run/netns/x`, `AmbientCapabilities=CAP_NET_BIND_SERVICE`, `ReadOnlyPaths=/etc/ssh`, `ReadOnlyDirectories=/etc/ssh`, `BindReadOnlyPaths=/var/lib/cloud`, `TemporaryFileSystem=/etc/ssh`, `DeviceAllow=/dev/null rw`, `DevicePolicy=auto`, `SupplementaryGroups=root`, `Group=root`, `DynamicUser=yes`, `PermissionsStartOnly=yes`, `SystemCallErrorNumber=EPERM`, `UnsetEnvironment=TUNNEL_POST_QUANTUM`, `TimeoutSec=5`, `[Unit] JoinsNamespaceOf=ssh.service`, second `EnvironmentFile=`, second `Environment=`, `ExecStartPre`/`ExecCondition`/`ExecReload`/`ExecStop`/`ExecStopPost`, or a second `ExecStartPost=+/bin/true`) | RED (`tok_ok`) |
| 3 | Harness / dispatch vacuity control (`H1` + `MIN_CASES`): replace `tok_ok` with `true` across all `G5_RED` mutants (asserting exact `${#G5_RED[@]} == G5_RED_N`), or drop a case below `MIN_CASES` | RED (`G5_RED` H1 fails 0/N; floor fails) |
| 4 | Must-PASS non-canonical: add an unrelated benign `[Service]` directive (`LimitNOFILE=65536`) or a read-only `systemctl show ... \|\| :` in `runcmd` | PASS (`tok_ok`) |

### Guard 2 — Real-binary `cloudflared` systemd compatibility & enforcement rehearsal (`bastion-cloudflared-sandbox-rehearsal.test.sh`)

**Property.** The real SHA256-verified `cloudflared` binary pinned in `apps/web-platform/infra/bastion-cloud-init.yml` starts cleanly under the unmodified rendered `soleur-cloudflared.service` inside real Ubuntu 26.04 `systemd` PID 1 with kernel-enforced `NoNewPrivs=1`, empty `CapBnd`, `Seccomp=2`, `User=cloudflared`, live `:20241/diag/tunnel` UUID, live `api.cftunnel.com:443` `GET /v1/root-ca`, working `Type=notify` (`AF_UNIX`) + `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` Sentry delivery (`connector_id` + `host_id`) with zero token leak, and kernel-enforced denial of masked paths, rootfs writes (`EROFS`), disallowed address families (`AF_INET6` `EAFNOSUPPORT`), `169.254.169.254/32` (`EPERM`), and `W+X` mappings (`EPERM`/`EACCES`).

**Assembly.** Structural chokepoint in `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` (auto-registered in `deploy-script-tests`, tabled in `suite-shard-legs.tsv` + `suite-durations.tsv`, promoted in `guard-vacuity-floor.test.sh`, and audited by `apt-bounded.test.sh` `SPECS`), deriving `soleur-cloudflared.service` and the `cloudflared` `.deb` version+SHA256 directly from `apps/web-platform/infra/bastion-cloud-init.yml` (asserting both sit inside `%{ if bastion_tunnel_connector ~}` with zero `${`/`%{` tokens and cross-checking against `cloudflared.provenance.md`) and reading `apps/web-platform/infra/bastion-connector.sh` directly, never from hardcoded fixture copies, and asserting positive daemon health + kernel `/proc/<MainPID>/status` flags + un-sandboxed controls + negative fail-closed probes under real systemd.

**Threat model.** Accidental drift or upstream `cloudflared`/Go runtime regressions (a new syscall outside `@system-service` triggering `SIGSYS`, W+X allocation under `MemoryDenyWriteExecute=yes`, broken `ExecStartPost=-+` interaction with `InaccessiblePaths=`, or systemd silently ignoring a directive inside the container). Accepted residuals: (1) live Cloudflare edge QUIC/HTTP2 port `7844` registration (e.g. `sendmmsg`/`recvmmsg`/GSO or dual-stack edge sockets — Hetzner assigns no public IPv6 per `bastion.tf` `ipv6_enabled = false`, `99-soleur-private-fallback.network` disables RA/link-local on `Name=!eth0`, and nftables drops IPv6 wire egress, though kernel `AF_INET6` is not sysctl-disabled so `:7844` dual-stack socket probes depend on Go/`quic-go` tolerating `EAFNOSUPPORT` and falling back to `AF_INET`) and `sd_notify` emission from `cloudflared`'s own `connectedSignal` require a live tunnel token and external edge connectivity, so Live Proof 2 exercises `Type=notify` (`AF_UNIX` from `MainPID` under `NotifyAccess=main`) + `ExecStartPost=-+` via a test-only `ExecStart=` Python notify launcher around the real `cloudflared` binary; (2) transient APT/Docker/GitHub-Releases network outages route to loud ADR-188 `skip_tierb` (`BCS-TIERB`) rather than failing PRs.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Feed a mismatched `.deb` SHA256 (or corrupt binary) into the pin verification step, or feed a unit carrying an unknown/broken systemd directive or incompatible filter (e.g. `SystemCallFilter=exit` / `CapabilityBoundingSet=` violation) | RED (SHA256 / `systemd-analyze verify` / `MainPID` crash) |
| 2 | Drop `InaccessiblePaths=`, `IPAddressDeny=169.254.169.254/32`, `MemoryDenyWriteExecute=yes`, or `ProtectSystem=strict` from the unit in Live Proof 3 | RED (negative enforcement probe succeeds instead of failing closed) |
| 3 | Dispatch / accounting vacuity control: run `bcs_build_verdict` self-tests on non-skip error codes (`rc=137`, `rc=100` without `FIXTURE_APT_FAILED`, `rc=124`), set `BCS_TIERB=0` under `CI=1`, or drop below literal `MIN_CASES` | RED (`bcs_build_verdict` / CI opt-out refusal / `MIN_CASES` floor) |
| 4 | Must-PASS non-canonical: render with a different synthesized valid `{a,t,s}` `TUNNEL_TOKEN` and distinct `instance-id` (`i-bcs-rehearsal`) | PASS (all positive, kernel-state, `ExecStartPost`, and negative assertions green) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Rehearse additional systemd directives (`CapabilityBoundingSet=`, `RestrictAddressFamilies=AF_INET AF_UNIX`, `MemoryDenyWriteExecute=`, `SystemCallFilter=@system-service`, etc.) against a real `cloudflared 2026.12.2` binary under systemd so `ExecStart` and `ExecStartPost=-+` are proven compatible." | Phase 1 (`apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` — Tier A + Tier B real `cloudflared 2026.12.2` under Ubuntu 26.04 `systemd`, Live Proofs 1–3; CTO T1 selects `AF_INET AF_UNIX AF_NETLINK` + 21 directives with empirical fallback; CTO T2 decouples from `bastion-boot-rehearsal`) | mapped |
| 2 | "Add the verified directives to `apps/web-platform/infra/bastion-cloud-init.yml` and extend Guard 5 assertions in `apps/web-platform/infra/bastion.test.sh` (`tok_ok` / `unit_row`)." | Phase 2 (`apps/web-platform/infra/bastion-cloud-init.yml`) + Phase 3 (`apps/web-platform/infra/bastion.test.sh` `tok_ok`, `unit_row`, companion-bypass bans, Guard 5 `H1`, `MIN_CASES`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` (Phase 1) | Ask 1: "Rehearse additional systemd directives (`CapabilityBoundingSet=`, `RestrictAddressFamilies=AF_INET AF_UNIX`, `MemoryDenyWriteExecute=`, `SystemCallFilter=@system-service`, etc.) against a real `cloudflared 2026.12.2` binary under systemd so `ExecStart` and `ExecStartPost=-+` are proven compatible." | asked |
| `apps/web-platform/infra/bastion-cloud-init.yml` (Phase 2) | Ask 2: "Add the verified directives to `apps/web-platform/infra/bastion-cloud-init.yml`" | asked |
| `apps/web-platform/infra/bastion.test.sh` (Phase 3) | Ask 2: "and extend Guard 5 assertions in `apps/web-platform/infra/bastion.test.sh` (`tok_ok` / `unit_row`)." | asked |
| `apps/web-platform/infra/apt-bounded.test.sh` (`SPECS` row) | — | inferred — justification: repo census guard `apt-bounded.test.sh:863-902` fails CI if any `*.test.sh` under `apps/web-platform/infra/` invoking `docker run` + `gd_apt_install_bounded` is absent from `SPECS`. |
| `apps/web-platform/infra/suite-durations.tsv` (`floor` row via `--incremental --write`) | — | inferred — justification: `.github/scripts/test/test-infra-suite-registration.sh:522-530` hard-fails on label-set divergence between `suite-durations.tsv` and `suite-shard-legs.tsv`; `regenerate-shard-manifest.py --group infra --incremental --write` writes both in lockstep. |
| `apps/web-platform/infra/suite-shard-legs.tsv` (regenerated row) | — | inferred — justification: ADR-240 shard manifest must table every new registered infra suite (`scripts/regenerate-shard-manifest.py --group infra --incremental --write`) so `run-registered-suites.test.sh` / CI sharding stays deterministic. |
| `scripts/guard-vacuity-floor.test.sh` (`PROMOTED_FILES` entry) | — | inferred — justification: `apps/web-platform/infra/` is in `DEFERRED_DIRS` with zero-slack shrink-only ratchet `MAX_DEFERRED=47` (ARM 5c, L1730); promoting the new suite in `PROMOTED_FILES` keeps `n_deferred <= 47`. |
| `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` (`2026-12-31` addendum + `2026-12-29` T3 discharge) | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (active in `scripts/migrated-rule-ids.txt` -> `plan/SKILL.md` Phase 2.10) and CTO T4 require recording the hardened `soleur-cloudflared.service` posture, CTO T1–T4 rulings, `:7844` residual, and committed-vs-live `Status: adopting` in `ADR-327` in the same PR. |

### Split Assessment

- Subsystems touched: `3` — `apps/web-platform`, `knowledge-base`, `scripts`
- Planned files: `8` (`7` edited, `1` created) | Estimated changed lines: `~580`
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (Real-binary rehearsal passes empirically on pinned `cloudflared 2026.12.2`):** `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` exists, passes `shellcheck`, extracts `soleur-cloudflared.service` and the exact `cloudflared` `.deb` version and SHA256 directly from `apps/web-platform/infra/bastion-cloud-init.yml` (asserting zero `${`/`%{` tokens inside `%{ if bastion_tunnel_connector ~}`, backed by a synthetic `${foo}` negative self-test, and cross-checking against `cloudflared.provenance.md`), verifies SHA256 (with a Tier A mismatch self-test), extracts `./usr/bin/cloudflared` inside the Ubuntu 26.04 container via `dpkg-deb --fsys-tarfile` + `tar` (0 `dpkg -i`, portable to non-Debian hosts), runs Live Proofs 1–3 (`systemd-analyze --man=no verify` rc=0 + empty stderr backed by a `BogusDirective=yes` negative control; Live Proof 2 fresh UUID assertion + drop-in cleanup; un-sandboxed controls and `bcs-neg-probe.service` with `Type=`/`ExecStart=`/`ExecStartPost=`/`Restart*`/`Timeout*`/`Environment*` stripped and non-vacuous `EROFS`/`AF_INET6` `EAFNOSUPPORT`/`EPERM`/`EPERM|EACCES` checks via `journalctl -o cat`) under Ubuntu 26.04 `systemd` PID 1 with pre-boot `getty@*` masking verified before `docker commit`, keeps `APT_BUDGET_S=150` and `curl -m 60` under the `360 s` default bound, and exits `0` with `PASS` (all 21 directives verified, or any individually incompatible additive directive documented with captured journal/status evidence per CTO T1).
- [ ] **AC2 (Hardened `soleur-cloudflared.service` in `bastion-cloud-init.yml`):** `/etc/systemd/system/soleur-cloudflared.service` inside `%{ if bastion_tunnel_connector ~}` carries all empirically verified directives from CTO T1 (`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`, `PrivateDevices=yes`, `ProtectKernelTunables=yes`, `ProtectKernelModules=yes`, `ProtectKernelLogs=yes`, `ProtectControlGroups=yes`, `ProtectClock=yes`, `RestrictNamespaces=yes`, `RestrictSUIDSGID=yes`, `RestrictRealtime=yes`, `LockPersonality=yes`, `MemoryDenyWriteExecute=yes`, `CapabilityBoundingSet=`, `SystemCallFilter=@system-service`, `SystemCallArchitectures=native`, `RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK`, `IPAddressDeny=169.254.169.254/32`, `InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init`), zero `SystemCallErrorNumber=`, zero edits to `bastion-connector-id.service`, zero edits to `apps/web-platform/infra/bastion.tf`, and `0 B` delta on the connector-OFF render.
- [ ] **AC3 (Guard 5 extended with companion-bypass closure & `H1`):** `apps/web-platform/infra/bastion.test.sh` `tok_ok` pins all verified directives (exact single `[Service]` value, keeping the original 4 directives first in the loop and formatting empty expected values as `v or "''"`), pins exact single `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id`, `EnvironmentFile=/etc/soleur/bastion-tunnel.env`, and `Environment=TUNNEL_POST_QUANTUM=true` in `[Service]`, bans all 36 companion/alias bypass keys across `[Service]` (35 keys including `InaccessibleDirectories`, `LoadCredential*`/`SetCredential`/`ImportCredential`, `*Directory`, `Root*`/`MountImages`/`Extension*`, `TimeoutSec`, `NetworkNamespacePath`, `UnsetEnvironment`, `PermissionsStartOnly`, and `ExecStartPre`/`ExecCondition`/`ExecReload`/`ExecStop`/`ExecStopPost`) and `[Unit]` (`JoinsNamespaceOf`), adds `unit_row` mutation rows covering directive removals/weakenings/resets/tildes/duplicate-`[Service]`/inline-`#`/whitespace/`[Unit]` moves and companion bypasses, adds the Guard 5 `H1` neutered-validator loop (`G5_RED` with unique mutant filenames and pinned `${#G5_RED[@]}`), updates `MIN_CASES`, and `bash apps/web-platform/infra/bastion.test.sh` exits `0`.
- [ ] **AC4 (Census, registration, budget, and parity gates all green):**
  - `bash apps/web-platform/infra/apt-bounded.test.sh` exits `0`.
  - `bash apps/web-platform/infra/credential-persist-home-guard.test.sh` exits `0`.
  - `bash apps/web-platform/infra/bastion-connector.test.sh` exits `0`.
  - `bash apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh` exits `0`.
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh` exits `0`.
  - `bash apps/web-platform/infra/run-registered-suites.test.sh` exits `0`.
  - `bash apps/web-platform/infra/suite-bounds-ratchet.test.sh` exits `0`.
  - `bash .github/scripts/test/test-infra-suite-registration.sh` exits `0`.
  - `bash tests/scripts/test-bastion-host-replace-gate.sh` exits `0`.
  - `bash scripts/guard-vacuity-floor.test.sh` exits `0`.
  - `bash scripts/lint-orphan-test-suites.sh` exits `0`.
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` exits `0` (connector-OFF and connector-ON both under budget).
  - `bash plugins/soleur/test/c4-count-parity.test.sh` exits `0`.
  - `python3 scripts/lint-encryption-posture.py` exits `0`.
- [ ] **AC5 (`ADR-327` updated & zero drift on untouched workflows):** `ADR-327` carries the `2026-12-31 (#14931)` addendum (`Status: adopting`, CTO T1–T4, `:7844` edge-path residual, measured connector-ON/OFF byte budgets) and discharges the `2026-12-29` `Accepted shared-CDN SNI residual (T3)` bullet; `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/bastion.tf apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh .github/workflows/bastion-host-create.yml .github/workflows/bastion-host-replace.yml` exits `0`.
- [ ] **AC6 (Discoverability probe green):** The `discoverability_test.command` declared in `## Observability` exits `0` and prints `HARDENED_OK`.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed (CTO agent, `2026-12-31`, binding rulings T1–T4; Terraform Architect IaC gate PASS)
**Assessment:** Approved 21-directive systemd sandboxing set with empirical fallback rule (T1), standalone ADR-252 matrix-leg real-binary rehearsal suite `bastion-cloudflared-sandbox-rehearsal.test.sh` decoupled from the zero-bypass `bastion-boot-rehearsal` recovery arm (T2), Guard 5 companion-directive bypass closure + `H1` anti-vacuity loop keeping `bastion-connector-id.service` out of scope (T3), and opportunistic rollout on next scheduled `bastion-host-replace` with `ADR-327` `Status: adopting` addendum (T4).

*(Other domains assessed as not relevant: Product/UX = `NONE` — zero UI/copy files in `## Files to Edit` or `## Files to Create`; Legal = `NONE` — zero regulated-data surfaces touched and no public claims changed; Operations/Finance = `NONE` — EUR 0 cost delta, zero new vendors/accounts/monitors, existing replace runbook unchanged; Marketing/Sales/Support = `NONE`.)*

## Test Scenarios

1. **`unit` — `bastion.test.sh` Guard 5 positive, mutation, companion-bypass, and `H1` battery:** Given the Terraform-rendered connector-ON `bastion-cloud-init.yml`, when `tok_ok` runs on the unmodified unit and non-canonical must-PASS fixtures (`LimitNOFILE=65536`, read-only `systemctl show`), then all pass; when each directive is removed, weakened, duplicate-overridden, empty-reset, tilde-negated, placed in a second `[Service]` section, given an inline `#` comment, or moved to `[Unit]`, or any of the 36 companion/alias bypass keys (including whitespace around `=`) or duplicate `EnvironmentFile`/`Environment`/`ExecStartPost` is added, then `tok_ok` fails RED with a named assertion error; when `tok_ok` is replaced with `true` over `G5_RED`, then `H1` fails 0/N (proving non-vacuity).
2. **`unit` — `bastion.test.sh` Guard 1 connector-OFF zero-artifact & `BUDGET`:** Given the connector-OFF render, when `off_ok`, `BUDGET`, and `cloud-init-user-data-size.test.ts` run, then connector-OFF bytes are unchanged (`0 B` delta), connector-ON stored `base64gzip` is strictly `<= 32,768 B`, and `SHAPE` passes with the new `*bastion*` test file tracked.
3. **`unit` — `bastion-cloudflared-sandbox-rehearsal.test.sh` Tier A (no Docker):** Given `BCS_TIERB=0` locally, when the suite runs, then Tier A extracts `soleur-cloudflared.service` and the `cloudflared` `.deb` pin directly from `bastion-cloud-init.yml` (asserting zero `${`/`%{` tokens with a synthetic `${foo}` negative self-test), cross-checks against `cloudflared.provenance.md`, verifies SHA256-mismatch refusal and `bcs_build_verdict` across all exit codes, accounts for `TIERB_ROWS` via `skipped` without violating `MIN_CASES`, and prints a loud local `SKIP` (`BCS-TIERB`) for Tier B; when `CI=1 BCS_TIERB=0` is set, then the suite exits non-zero (`FAIL`).
4. **`integration` — `bastion-cloudflared-sandbox-rehearsal.test.sh` Tier B Live Proof 1 (unmodified `soleur-cloudflared.service` + real `cloudflared 2026.12.2`):** Given the SHA256-verified real `cloudflared 2026.12.2` binary installed into a privileged Ubuntu 26.04 `systemd` PID 1 container with the unmodified rendered `soleur-cloudflared.service`, when started via `systemctl start --no-block soleur-cloudflared.service`, then `systemd-analyze --man=no verify` exits `0` with empty stderr (backed by a `BogusDirective=yes` negative control), `MainPID` is `/usr/bin/cloudflared`, `/proc/$MAINPID/status` reports `NoNewPrivs: 1`, `CapBnd: 0000000000000000`, `Seccomp: 2`, `Uid` == `cloudflared`, `127.0.0.1:20241/diag/tunnel` returns HTTP `200` with a UUID `connectorID`, the `api.cftunnel.com:443` stub records `GET /v1/root-ca`, `/proc/$MAINPID/mountinfo` confirms `/` `ro`, `/proc/sys` `ro`, and `/etc/ssh`, `/var/lib/cloud`, `/run/cloud-init` bind-mounted from `/systemd/inaccessible/` (`ro`), and `systemctl show` confirms effective `IPAddressDeny`, `SystemCallArchitectures`, `MemoryDenyWriteExecute`, `RestrictAddressFamilies`, and `SystemCallFilter` (`@system-service`).
5. **`integration` — `bastion-cloudflared-sandbox-rehearsal.test.sh` Tier B Live Proof 2 (`ExecStartPost=-+` + `Type=notify` `AF_UNIX`):** Given the same container with a test-only `ExecStart=` reset + Python `MainPID` notify launcher around real `/usr/bin/cloudflared` (preserving `NotifyAccess=main`, all 21 directives, and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` unchanged), when started via `systemctl start soleur-cloudflared.service`, then the service reaches `active`, `systemctl show -p ExecStartPost` contains `code=exited ; status=0`, the Sentry identity stub receives `stage=tunnel_connector`, `host_id=i-bcs-rehearsal`, `detail=connector_id=<fresh Live Proof 2 UUID>`, and the synthesized `TUNNEL_TOKEN` appears in zero logs or captures.
6. **`integration` — `bastion-cloudflared-sandbox-rehearsal.test.sh` Tier B Live Proof 3 (un-sandboxed controls + negative enforcement):** Given the same container, first an un-sandboxed control as `User=cloudflared` confirms sentinel reads, `/etc/bcs-write-probe` DAC `EACCES` (not `EROFS`), `mmap(RWX)`, `AF_INET6` socket creation, and `169.254.169.254:80` `ECONNREFUSED` succeed; then `bcs-neg-probe.service` (synthesized from extracted `[Service]` with `Type=`/`ExecStart=`/`ExecStartPost=`/`Restart*`/`Timeout*`/`Environment*` stripped and `User=cloudflared` + all 21 directives verbatim, emitting compact JSON to `stdout` read via `journalctl -o cat`) attempts to read `/etc/ssh/ssh_host_ed25519_key`, `/var/lib/cloud/instance/user-data.txt`, `/run/cloud-init/sentinel`, write `/etc/bcs-write-probe`, open `socket(AF_INET6, SOCK_DGRAM)`, TCP-connect to `169.254.169.254:80`, and `mmap(PROT_READ|PROT_WRITE|PROT_EXEC)`, and every single probe fails closed with its exact expected errno (`EACCES`/`ENOENT`, `EROFS`, `EAFNOSUPPORT`, `EPERM`, and `EPERM`/`EACCES` respectively).
7. **`unit` — Repo census & gate parity:** Given the new suite and edits, when `apt-bounded.test.sh`, `credential-persist-home-guard.test.sh`, `test-bastion-host-replace-gate.sh`, `run-registered-suites.test.sh`, `guard-vacuity-floor.test.sh`, `lint-orphan-test-suites.sh`, `web-hosts-generic.test.sh`, `c4-count-parity.test.sh`, and `lint-encryption-posture.py` run, then all exit `0`.

## Dependencies & Risks

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| `MemoryDenyWriteExecute=yes` or `RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK` causes unexpected failure in real `cloudflared 2026.12.2` (Go `1.27.5`) | Low | Medium (breaks live connector if shipped unverified) | Phase 1 runs the real SHA256-verified `cloudflared 2026.12.2` binary under real Ubuntu 26.04 `systemd` BEFORE Guard 5 freezes the set; CTO T1 authorizes dropping only a proven-incompatible single directive with captured journal/status evidence. |
| `IPAddressDeny=169.254.169.254/32` cgroup BPF behavior differs inside Docker privileged container vs bare Hetzner VM | Low | Medium (false negative or false positive in Live Proof 3) | Container uses `--privileged --cgroupns=private --cgroup-parent=docker.slice` on cgroup v2 (same flags `bastion-runcmd-rehearsal.test.sh` already uses for `bastion-heartbeat.service` / `bastion-kernel-marker.service` / `bastion-jump-log.service`); `ip addr add 169.254.169.254/32 dev lo` + un-sandboxed `ECONNREFUSED` control + sandboxed `EPERM` prove cgroup BPF enforcement directly. |
| Transient GitHub Releases download error in `deploy-script-tests` CI | Low | Low | Bounded `curl -m 60` retries + atomic `$TMPDIR/bcs-deb-cache/` + loud ADR-188 `skip_tierb` (`BCS-TIERB`) for pre-SHA256 transport faults; completely decoupled from `bastion-boot-rehearsal` / `bastion-host-replace.yml`. |
| New `*.test.sh` trips repo census guards (`apt-bounded.test.sh`, `suite-shard-legs.tsv`, `suite-durations.tsv`, `guard-vacuity-floor.test.sh`, `suite-bounds-ratchet.test.sh`, `bastion.test.sh` `SHAPE`, `web-hosts-generic.test.sh`) | Medium | Low | Explicitly register in `apt-bounded.test.sh` `SPECS`, promote in `guard-vacuity-floor.test.sh` `PROMOTED_FILES`, commit before regenerating `suite-shard-legs.tsv` + `suite-durations.tsv`, keep `APT_BUDGET_S=150` + `curl -m 60` under the `360 s` default bound, avoid `<<WORD` in comments and literal `10.0.1.10`, and verify every census gate in AC4. |

### Precedent-Diff (§4.4 Pattern-Bound Behaviors)

| Pattern Dimension | Repo Precedent (`cloud-init-inngest-provision-unit.test.sh` Tier B / `git-data-ownership.test.sh` / `bastion.test.sh`) | Planned `#14931` Implementation (`bastion-cloudflared-sandbox-rehearsal.test.sh` / `bastion.test.sh`) | Reason for Any Delta |
|---|---|---|---|
| Base image & container boot flags | `UBUNTU_BASE` read via `sed -nE` from `git-data-runcmd-rehearsal.test.sh`; `docker run -d --privileged --cgroupns=private --cgroup-parent=docker.slice -e container=docker --tmpfs /run --tmpfs /run/lock --tmpfs /tmp` | Identical | Zero delta (parity with Tier B precedent) |
| `apt-bounded.test.sh` `SPECS` & budget | `APT_BUDGET_S=150`, `SPECS`: `"${PUS}${TAB}1${TAB}W${TAB}1"`, `gd_apt_state_arm` immediately followed by mounted `docker run -v "$GD_APT_STATE:/work/apt" ... > "$W/tierb-apt.log" 2>&1`, `gd_apt_out_tail` | Identical (`"${BCS}${TAB}1${TAB}WORK${TAB}1"`, `APT_BUDGET_S=150`, `gd_apt_out_tail "$WORK/tierb-apt.log" 2`) | Zero delta |
| Whole-arm Tier B skip & `guard-vacuity-floor` ARM 5c/10d | `git-data-ownership.test.sh` (`RUNTIME_ROWS`, `PROMOTED_FILES`) + `bastion.test.sh` (`passes + fails + skipped == cases`) | `PROMOTED_FILES` + `TIERB_ROWS` (`skip_tierb()` increments `cases` and calls `arm_skip` which increments `skipped` only) + single unconditional literal `MIN_CASES` + `[FATAL] accounting` | Combines `PROMOTED_FILES` (zero-slack `MAX_DEFERRED=47`) with full ARM 10d conservation |
| Guard 5 `H1` anti-vacuity loop | `SET_RED` / `CN_RED` in `bastion.test.sh` (`for r in "${X_RED[@]}"; do check x RED true "$r"; done`) | Identical `G5_RED` loop with unique mutant filenames (`$WORK/un*.raw` / `$WORK/bc*.raw`) and pinned `${#G5_RED[@]} == G5_RED_N` | Zero delta; brings Guard 5 to `H1` parity with sibling guards |

## Alternative Approaches Considered

| Alternative | Why rejected |
|---|---|
| Run real `cloudflared 2026.12.2` inside `bastion-runcmd-rehearsal.test.sh` row `C1` (Option A in T2) | Couples the zero-bypass `bastion-boot-rehearsal` recovery gate (`BRH_SKIP_ON_GATE_EVENT`) to GitHub Releases availability and pushes Wave 3 against its `1015 s / 1080 s` ceiling (CTO T2). |
| Register the new suite in `DEDICATED_JOB_WHY` with a new workflow job | `test-infra-suite-registration.sh:603,742-768` forces every `DEDICATED_JOB_WHY` job into both `bastion-host-create.yml` and `bastion-host-replace.yml`, defeating decoupling (CTO T2). |
| Rehearse once locally and ship only static Guard 5 pins in CI | Provides zero ongoing protection against future `cloudflared` / Go runtime bumps introducing syscalls or memory patterns incompatible with the sandbox (CTO T2). |
| Limit to 17 directives (skip `SystemCallArchitectures=native`, `RestrictRealtime=yes`, `ProtectKernelLogs=yes`, `ProtectClock=yes`) | Leaves 32-bit x32/i386 seccomp bypass and realtime scheduling surfaces open for ~60 B of compressed headroom when connector-ON has ~2,816 B free (CTO T1). |
| Also harden `bastion-connector-id.service` in `#14931` | Requires root access to `0600 root:root` env + `/var/lib/cloud/data/instance-id`, couples into `F8-T1` (`test-bastion-host-replace-gate.sh`) and `credential-persist-home-guard.test.sh`, and lies outside `#14931`'s explicit scope (CTO T3). |

## References

- Target issue: `#14931`
- Sibling tracker: `#13918` (item `6b`)
- Architecture decision: `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
- Decision ledger: `knowledge-base/project/specs/feat-one-shot-14931-bastion-cloudflared-sandbox/decision-challenges.md`
- Precedent Tier B systemd matrix-leg suite: `apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh`
- Pin provenance: `apps/web-platform/infra/cloudflared.provenance.md`
