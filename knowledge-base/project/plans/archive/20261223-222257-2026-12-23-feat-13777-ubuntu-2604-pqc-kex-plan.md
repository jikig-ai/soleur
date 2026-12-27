---
title: "feat(pqc): upgrade Hetzner cattle hosts to Ubuntu 26.04 LTS (OpenSSL 3.5+ / OpenSSH 9.9+) and prepend mlkem768x25519-sha256 SSH KEX"
type: feat
date: 2026-12-23
slug: feat-13777-ubuntu-2604-pqc-kex
branch: feat-one-shot-13777-ubuntu-2604-pqc-kex
issue: 13777
closes: none
lane: cross-domain
priority: p2-medium
domain: [engineering, operations]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): upgrade Hetzner cattle hosts to Ubuntu 26.04 LTS (OpenSSL 3.5+ / OpenSSH 9.9+) and prepend mlkem768x25519-sha256 SSH KEX

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed; `spec.md` absent for branch `feat-one-shot-13777-ubuntu-2604-pqc-kex`).

## Enhancement Summary

**Deepened on:** 2026-12-23
**Sections enhanced:** Overview, Hypotheses (L3–L7 Network-Outage Deep-Dive), Infrastructure (IaC), Downtime & Cutover, Guard Contract (Precedent-Diff & Threat Model), Research Insights, Acceptance Criteria
**Research & review agents used:** Engineering CTO agent (binding rulings T1–T5), Cross-Domain & SpecFlow Review agent (COO, CLO + `soleur:gdpr-gate`, CPO conditional sign-off, SpecFlow), live `ubuntu:26.04` container empirical verification, institutional learnings sweep, and mechanical plan linters (`lint-infra-no-human-steps.py`, `lint-guard-contract.py`, `lint-credential-path-literals.py`, `technical-ruling-gate.sh`, `hold-gate-eval.sh`, `probe-verb-gate.sh`).

### Key Improvements
1. **Isolated `registry-host-replace-dispatch.yml` auto-replace hazard (CTO T1):** Split `zot-registry.tf` and `cloud-init-registry.yml` into PR 2 so PR 1 executes zero live host replaces and €0 cloud spend on merge, preventing an ungated auto-replace of the fleet's sole OCI registry (`#7071`) before `ubuntu-26.04` / `docker.io 29.1.3` is proven in `inngest-provision-rehearsal`.
2. **Mechanical `web-1` protection (CPO Condition 1):** Added `image = optional(string, "ubuntu-26.04")` to `var.web_hosts` with `"web-1"` explicitly pinned to `"ubuntu-24.04"` and `"web-2"` to `"ubuntu-26.04"` (single-line entries) rather than relying solely on `ignore_changes = [image]`.
3. **Empirically verified `ubuntu:26.04` runtime & precedent-aligned guards (CTO T2–T5):** Measured multi-arch 64-char digest `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd` (`OpenSSH_10.2p1`, `OpenSSL 3.5.5`, `AppArmor 5.0.2` parse OK, `mke2fs 1.47.2` 15/15 ext4 features `in-tree`, `docker.io 29.1.3`, Docker CE `resolute` HTTP 200) and grounded Guard 3 directly on the sibling block-scoped `server_type` check in `git-data-rung2-rehearsal.test.sh`.

### New Considerations Discovered
- All 16 cited issue/PR numbers (`#13777`, `#13780`, `#12615`, `#13769`, `#13771`, `#13778`, `#8620`, `#10136`, `#12867`, `#6964`, `#7071`, `#13365`, PR `#14484`, PR `#13965`, PR `#14583`, PR `#14601`) were verified live via `gh`; `#8620` (host root-disk rebuild-window encryption) and `#10136` (private-network in-transit exceptions) were disambiguated from Hetzner SKU stock volatility.
- `apps/web-platform/scripts/lint-fixture-content.mjs` flags vendor-suffixed KEX names (`@openssh.com`, `@libssh.org`) as real-looking emails in `knowledge-base/project/learnings/*.md` (not in `plans/`/`specs/`); recorded as a Sharp Edge for post-merge compound capture.
- Every mechanical plan gate (`lint-infra-no-human-steps.py`, `lint-guard-contract.py`, `lint-credential-path-literals.py`, `technical-ruling-gate.sh`, `hold-gate-eval.sh`, `probe-verb-gate.sh`, PAT scan, rule-ID check) passed with exit `0`.

## Overview

Epic `#13780` Wave 3.1 (`Ref #13777`) upgrades Soleur's replaceable Hetzner cattle hosts (`bastion`, `web-2`, `git-data`, `inngest`, `registry`, `grok-dogfood`) from `ubuntu-24.04` (OpenSSL 3.0.13 / OpenSSH 9.6p1) to **`ubuntu-26.04`** (Ubuntu 26.04.1 LTS Resolute Raccoon — measured live as OpenSSL 3.5.5 / OpenSSH 10.2p1) and prepends NIST FIPS 203 **`mlkem768x25519-sha256`** ahead of `sntrup761x25519-sha512@openssh.com` in `/etc/ssh/sshd_config.d/01-hardening.conf` while retaining classical elliptic-curve fallback for Terraform Go `crypto/ssh`.

**Standing Epic `#13780` boundaries (non-negotiable):**

1. **LUKS-pinned `web-1` host `sshd` is EXPLICITLY OUT OF SCOPE:** `web-1` stays on `ubuntu-24.04` and `sntrup761x25519-sha512@openssh.com` until `web-1` retirement/migration (`#6964`). Its container already runs Node 24 / OpenSSL 3.5.9 and Debian Trixie `OpenSSH_10.0p2` from Wave 1.2 (`#13769` / PR `#14484`).
2. **Zero public PQC claims:** Every affected ledger row keeps `disclosed_as: "not-publicly-claimed"` (ADR-343 C1–C6). No legal, marketing, README, `llms.txt`, or UI files are edited.
3. **Hybrid-first with classical fallback preserved:** Every upgraded host retains `curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521` after the PQ prefix so Terraform 1.10.5 Go `crypto/ssh` continues connecting cleanly.
4. **Explicit per-command go-ahead for any host replace, cloud rehearsal spend, or prod write (CTO T1 two-PR split):** Because `.github/workflows/registry-host-replace-dispatch.yml` auto-dispatches a live production `registry-host-replace` on push to `main` with no reviewer gate whenever `zot-registry.tf` or `cloud-init-registry.yml` changes, **this PR (PR 1)** prepares both rehearsal roots (`rung2-rehearsal`, `inngest-provision-rehearsal`), the 5 non-auto-replacing cattle host definitions/templates (`bastion`, `web-2`, `git-data`, `inngest`, `grok-dogfood`), `git-data-container-probe.sh`, `bastion-hostkey-proof.sh`, `bastion-lint.py`, the pinned `ubuntu:26.04` container rehearsal harness (`UBUNTU_BASE` + 8 consumers + `apt-bounded.sh` + `rule-audit.yml`), and the `01-hardening.conf` ML-KEM KEX guard — executing **zero** live host replaces and **zero** cloud spend on merge. **PR 2** lands `zot-registry.tf` + `cloud-init-registry.yml` + `scripts/encryption-posture-ledger.json` `hybrid-mlkem` promotion ONLY after live `rung2-rehearsal` and `inngest-provision-rehearsal` pass on `ubuntu-26.04` and live `jump-dial-probe.yml` proves `mlkem768x25519-sha256` on the upgraded hosts.

## Premise Validation & Mechanism Minimality

### Premise Validation (Phase 0.6)

- **Cited issues verified live (2026-12-23):**
  - `#13777` is `OPEN` (Epic `#13780` Wave 3.1; comment `7630248483` records W1.4 deferred items: `cloud-init-registry.yml`, `cloud-init-inngest.yml`, and `git-data-container-probe.sh`).
  - `#13780` is `OPEN` (Waves 0, 1, and 2 COMPLETE; Wave 3.1 `#13777` next).
  - `#13769` (Wave 1.2) and `#13771` (Wave 1.4, PR `#13965` + PR `#14583`) are `CLOSED` — blockers discharged.
  - `#12615` is `OPEN` (`infra: evaluate migrating prod hosts to the newer Ubuntu LTS`), recording Ubuntu 26.04 migration risks (`bwrap` `kernel.apparmor_restrict_unprivileged_userns=0`, Docker 29.x compatibility, cloud-init, AppArmor profile, LUKS paths).
- **Live Hetzner API & Docker Hub image availability verified (2026-12-23):**
  - Hetzner API reports `ubuntu-26.04` `available` on both `arm` and `x86` (`deprecated=no`).
  - `docker buildx imagetools inspect ubuntu:26.04` returns multi-arch OCI index `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd` (`Ubuntu 26.04.1 LTS (Resolute Raccoon)`, `VERSION_CODENAME=resolute`, `linux/amd64` + `linux/arm64/v8`).
  - Live package probe inside that container confirms: `openssh-server 1:10.2p1-2ubuntu3.8` (`OpenSSH_10.2p1`, `ssh -Q kex` includes `mlkem768x25519-sha256`, `sntrup761x25519-sha512@openssh.com`, `curve25519-sha256`, `curve25519-sha256@libssh.org`, `ecdh-sha2-nistp256/384/521`; `/usr/lib/systemd/system/sshd.service -> ssh.service`), `openssl 3.5.5-1ubuntu3.8`, `nftables 1.1.6-1`, `bubblewrap 0.11.1-1ubuntu0.3`, `docker.io 29.1.3-0ubuntu4.1`, `cryptsetup 2:2.8.4-1ubuntu4`, `stunnel4 3:5.77-1`, `e2fsprogs 1.47.2-3ubuntu4` (`mke2fs 1.47.2`, emitting 15 ext4 features all already classified `in-tree` in `apps/web-platform/infra/git-data-birth-fs-fingerprint.txt`), `apparmor_parser 5.0.2` (`APPARMOR_PARSE_OK` on `apparmor-soleur-bwrap.profile`), `visudo -cf` (`VISUDO_OK` on `deploy-inngest-bootstrap.sudoers`).
  - `curl -fsSI https://download.docker.com/linux/ubuntu/dists/resolute/Release` returns `HTTP/2 200`.
- **ADR corpus checked:** `ADR-343` (PQC triage, claimability C1–C6, Layer A ledger contract), `ADR-140` / `ADR-141` (encryption posture), `ADR-068` / `ADR-143` / `ADR-327` (web cluster & bastion), `ADR-080` / `ADR-152` (cloud-init `base64gzip` budgets), `ADR-149` / `ADR-231` (rung-2 & inngest-provision rehearsals), `ADR-190` (`registry-host-replace-dispatch.yml`). Zero rejected-alternative conflicts; `ADR-343` §2 C1 explicitly mandates live post-replace wire proof before ledger promotion.
- **Collision pre-check (`collision-precheck.sh 13777`):** Reported open draft PR `#14601` (this branch's own draft PR) and two foreign `test-all.sh` processes (`pid 588177`, `588272`) in a sibling prepush worktree — no duplicate PR or competing `#13777` branch exists.

### Mechanism Minimality (Phase 0.6b)

**Property List (observable outcomes required by `#13777`):**

1. Both live Hetzner rehearsal roots (`rung2-rehearsal`, `inngest-provision-rehearsal`) target `ubuntu-26.04` and stay dispatch-gated (zero automatic cloud spend on merge).
2. All 5 non-auto-replacing cattle host definitions (`bastion`, `web-2`, `git-data`, `inngest`, `grok-dogfood`) target `ubuntu-26.04` with `resolute` apt suites where pinned, while `web-1` remains mechanically pinned to `ubuntu-24.04`.
3. Every upgraded cattle host template pins `mlkem768x25519-sha256` ahead of `sntrup761x25519-sha512@openssh.com` and classical EC fallback in `/etc/ssh/sshd_config.d/01-hardening.conf`, and `git-data-container-probe.sh` prepends `mlkem768x25519-sha256`.
4. Real `ubuntu:26.04` container rehearsals (`git-data-runcmd-rehearsal.test.sh`, `bastion-runcmd-rehearsal.test.sh`) and static guards (`cloud-init-user-data-size.test.ts`, `bastion-hostkey-proof.sh`, `bastion-lint.py`, `git-data-rung2-rehearsal.test.sh`) verify `sshd -t`/`-T`, live loopback `mlkem768x25519-sha256` negotiation, `user_data` cap compliance, and prod-vs-rehearsal `image` parity in CI.
5. `soleur-registry` (`zot-registry.tf` + `cloud-init-registry.yml`) is NOT auto-replaced on PR 1 merge, and `scripts/encryption-posture-ledger.json` is promoted to `hybrid-mlkem` only after live post-replace wire proof (`jump-dial-probe.yml`).

**Cut List (mechanisms rejected before research/design):**

- *New follow-through probe script (`scripts/followthroughs/ubuntu-2604-pqc-kex-13777.sh`)* → property: live post-replace `mlkem768x25519-sha256` wire verification → already covered by `.github/workflows/jump-dial-probe.yml` + `apps/web-platform/infra/scripts/jump-dial-probe.sh` (already emits `SOLEUR_JUMP_DIAL ... kex=<alg>` and has no wall-clock soak criterion under Plan §2.9.1; avoids 7+ files of probe/test/registry scaffolding).
- *New workflow for Ubuntu 26.04 rehearsals* → property: live Hetzner rehearsal of `ubuntu-26.04` bootstrap → already covered by `.github/workflows/git-data-rung2-rehearsal.yml` and `.github/workflows/inngest-provision-rehearsal.yml`.
- *Shell-derived `VERSION_CODENAME` in `cloud-init.yml` and `bastion-cloud-init.yml`* → property: apt repo codename matches Ubuntu 26.04 → cut per CTO T5 (breaks declarative `write_files` YAML in `bastion-cloud-init.yml` and wastes ~45 raw bytes against `WEB_GZIP_BUDGET`); literal `resolute` covers it at +3 bytes.

## Research Reconciliation — Spec vs. Codebase

| `#13777` / Brief Claim | Verified Codebase Reality (`HEAD` `6a75d2c42872`) | Plan Response |
|---|---|---|
| "All 6 Hetzner host Terraform definitions pin `image = \"ubuntu-24.04\"`" | True for `apps/web-platform/infra/` (`server.tf:429`, `bastion.tf:151`, `git-data.tf:427`, `inngest-host.tf:511`, `zot-registry.tf:446`, `grok-dogfood.tf:19`), PLUS 2 rehearsal roots (`rung2-rehearsal/rehearsal.tf:212`, `inngest-provision-rehearsal/rehearsal.tf:270`). `server.tf:429` is a single `for_each = var.web_hosts` resource shared by `web-1` and `web-2` (with `ignore_changes = [user_data, ssh_keys, image, placement_group_id]`). A 7th server exists in a separate app root (`apps/factory-orchestrator/infra/runner-host.tf:80`, staging runner) outside `#13777`. | Add per-host `image = optional(string, "ubuntu-26.04")` to `var.web_hosts` (`web-1` pinned `"ubuntu-24.04"`, `web-2` `"ubuntu-26.04"`), update `server.tf` + 4 other non-auto-replacing hosts + 2 rehearsal roots in PR 1; keep `factory-runner-stg` explicitly out of scope. |
| "Upgrade cattle hosts (`bastion`, `web-2`, `git-data`, `inngest`, `registry`, `grok-dogfood`) via immutable Terraform `-replace`" | `.github/workflows/registry-host-replace-dispatch.yml:29-46,512-519` triggers automatically on push to `main` touching `cloud-init-registry.yml` or `zot-registry.tf` and dispatches a live `registry-host-replace` with NO reviewer gate. Editing `registry` in PR 1 would auto-replace the fleet's sole OCI registry on untested `ubuntu-26.04` / `docker.io 29.1.3` before rehearsals run. | Per CTO T1: defer `zot-registry.tf` and `cloud-init-registry.yml` to PR 2 (merged only after `inngest-provision-rehearsal` passes on `ubuntu-26.04` and explicit per-command go-ahead). |
| "Prepend `mlkem768x25519-sha256` ahead of `sntrup761x25519-sha512@openssh.com` in `01-hardening.conf`" | Only 3 templates currently carry `KexAlgorithms` (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`); `cloud-init-inngest.yml:68` and `cloud-init-registry.yml:30` omit `KexAlgorithms`; `cloud-init-grok-dogfood.yml` has no `01-hardening.conf` at all; `bastion-lint.py:440-445` (`HARDENING_TEXT`) and `cloud-init-user-data-size.test.ts:2607-2995` pin the old `24.04` string and forbid `mlkem768x25519-sha256`. | Per CTO T2: update all 5 PR-1 templates (`bastion`, `git-data`, `web`, `inngest`, `grok-dogfood`), `bastion-lint.py`, `bastion-hostkey-proof.sh`, `git-data-container-probe.sh`, and `cloud-init-user-data-size.test.ts` (keeping `cloud-init-registry.yml` in PR 2). |
| "`ubuntu-26.04` cloud-init & container rehearsals" | `bastion-cloud-init.yml:152,158` hardcodes `Suites: noble ...`, `cloud-init.yml:490` hardcodes Docker CE `noble stable`, `lib/apt-bounded.sh:187,348` hardcodes `noble`, and `git-data-runcmd-rehearsal.test.sh:77` + 8 consumers pin `UBUNTU_BASE='ubuntu:24.04@sha256:...'` (whose `OpenSSH_9.6p1` rejects `mlkem768x25519-sha256` with rc=255). | Per CTO T4 & T5: bump `UBUNTU_BASE` to `ubuntu:26.04@sha256:a8417def...` across all 9 files + `rule-audit.yml` + `lib/apt-bounded.sh` (`resolute`) + `bastion-cloud-init.yml` (`resolute`) + `cloud-init.yml` (`resolute`) + `git-data-birth-fs-fingerprint.txt` metadata in PR 1. |
| "`scripts/encryption-posture-ledger.json` updated with verified `hybrid-mlkem` SSH evidence" | `ADR-343` §2 C1 forbids promoting ledger rows before live post-replace wire verification, and `web-1` remains on `24.04` (`sntrup761x25519-sha512@openssh.com`). | Per CTO T3: keep `scripts/encryption-posture-ledger.json` untouched in PR 1; promote eligible `hybrid-mlkem` rows in PR 2 after live `jump-dial-probe.yml` proves `kex=mlkem768x25519-sha256` (leaving `web-1` jump-holder at `hybrid-sntrup`). |

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

## Hypotheses

Per `hr-ssh-diagnosis-verify-firewall` (plan Phase 1.4 / deepen-plan Phase 4.5 — triggered because this feature modifies SSH `KexAlgorithms` and host SSH provisioning), L3–L7 verification state is recorded in strict L3 → L7 order before any service-layer SSH hypothesis:

1. **L3 — Firewall allow-list:**
   - Local client egress IP measured 2026-12-23 via `curl -s --max-time 5 https://ifconfig.me/ip`: `2a01:e0a:b64:2100:a220:f90f:ce:8d6c`.
   - `hcloud` CLI is absent in this planning sandbox (`hcloud_absent`), so live `hcloud firewall describe` was **not verified** locally. Production SSH paths for `bastion`, `web-2`, `git-data`, `inngest`, and `registry` do NOT traverse public port 22 (`bastion`, `git-data`, `inngest`, and `registry` carry zero-rule deny-all public firewalls; CI SSH traverses Cloudflare Tunnel `ssh.soleur.ai` over `cloudflared` + private subnet `10.0.1.0/24`). Only `grok-dogfood` (`count = 0`, disabled) allows `var.admin_ips` on TCP/22. Before any live post-replace SSH probe fails as `unreachable`, `hcloud firewall describe` + Cloudflare Tunnel connector health MUST be verified before diagnosing `sshd`.
2. **L3 — DNS / routing:**
   - `dig` binary is absent in this planning sandbox (`dig: command not found`), so live DNS resolution for `app.soleur.ai` and `ssh.soleur.ai` was **not verified** locally; private-network targets (`10.0.1.10`, `10.0.1.11`, `10.0.1.20`, `10.0.1.30`, `10.0.1.40`, `10.0.1.70`) are static RFC1918 addresses declared in `apps/web-platform/infra/variables.tf` and `*.tf` (no DNS lookup on private hops).
3. **L7 — TLS / proxy layer (Cloudflare Tunnel SSH bridge):**
   - Verified in repo config and ledger (`scripts/encryption-posture-ledger.json`): `ssh.soleur.ai` terminates via Cloudflare Access + `cloudflared` connectors (`web-2`, `bastion`, `TUNNEL_POST_QUANTUM=true`, `hybrid-mlkem` verified live 2026-12-17 in `scheduled-inngest-health.yml` run `50144948389`). Not re-probed live in this planning sandbox because no production write or outage diagnosis is in flight.
4. **L7 — Application / `sshd` layer (service-specific):**
   - Verified empirically in `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`: `OpenSSH_10.2p1 Ubuntu-2ubuntu3.8` (`OpenSSL 3.5.5`) natively advertises `mlkem768x25519-sha256`, `sntrup761x25519-sha512@openssh.com`, `curve25519-sha256`, `curve25519-sha256@libssh.org`, and `ecdh-sha2-nistp256/384/521`, and ships `/usr/lib/systemd/system/sshd.service -> ssh.service`. Failure mode under test in CI: any Ubuntu 24.04 `OpenSSH_9.6p1` daemon would exit 255 on `mlkem768x25519-sha256`; moving `$UBUNTU_BASE` and the cattle hosts to `ubuntu-26.04` together ensures `sshd -t`/`-T` and loopback KEX pass deterministically.

### Network-Outage Deep-Dive (Deepen-Plan §4.5)

- **L3 firewall allow-list:** not verified locally (`hcloud` binary absent in planning sandbox; egress IP `2a01:e0a:b64:2100:a220:f90f:ce:8d6c` recorded; production targets use deny-all public firewalls + Cloudflare Tunnel / `10.0.1.0/24`). *Gap before live replaces:* verify `hcloud firewall describe` / connector census if any post-replace SSH probe reports `unreachable`.
- **L3 DNS / routing:** not verified locally (`dig` binary absent in planning sandbox; private targets use static RFC1918 `10.0.1.0/24` addresses in `variables.tf`/`*.tf`). *Gap before live replaces:* confirm `ssh.soleur.ai` resolves cleanly from CI runners via `jump-dial-probe.yml`.
- **L7 TLS / proxy:** verified in repo ledger (`scripts/encryption-posture-ledger.json`, `TUNNEL_POST_QUANTUM=true`, `scheduled-inngest-health.yml` run `50144948389`); not re-probed live pre-merge.
- **L7 application (`sshd`):** verified empirically in `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd` (`OpenSSH_10.2p1`, `ssh -Q kex` supports all 7 canonical KEX tokens, `sshd.service -> ssh.service` present); live host wire proof runs post-replace via `jump-dial-probe.yml`.

## Problem Statement & Proposed Solution

All 6 Hetzner cattle host definitions and both live rehearsal roots under `apps/web-platform/infra/` currently pin `image = "ubuntu-24.04"` (OpenSSL 3.0.13 / OpenSSH 9.6p1), preventing NIST FIPS 203 `mlkem768x25519-sha256` SSH KEX and OpenSSL 3.5+ host TLS (`stunnel4` Wave 3.2 `#13778`). Additionally, Wave 1.4 (`#13771`) deferred `KexAlgorithms` pinning on `cloud-init-inngest.yml` and `cloud-init-registry.yml` as well as `mlkem768x25519-sha256` preference in `git-data-container-probe.sh`.

### Binding CTO Rulings (2026-12-23)

All five technical architecture forks were routed to the Engineering CTO agent (`hr-technical-fork-is-not-an-operator-question`) and persisted in `knowledge-base/project/specs/feat-one-shot-13777-ubuntu-2604-pqc-kex/decision-challenges.md`:

- **T1 (PR Staging & Registry Auto-Replace Isolation):** Ruled by CTO agent, 2026-12-23: Option A (Two-PR Split — defer `apps/web-platform/infra/zot-registry.tf` and `apps/web-platform/infra/cloud-init-registry.yml` to PR 2, merged only after live `inngest-provision-rehearsal.yml` passes on `ubuntu-26.04` and explicit go-ahead is granted) - `.github/workflows/registry-host-replace-dispatch.yml:29-46,512-519` auto-dispatches live `registry-host-replace` on push to `main` with no reviewer gate against the fleet's sole OCI registry (`#7071`), whereas all 5 other cattle hosts and both rehearsal roots execute zero live replaces on merge.
- **T2 (Canonical Ubuntu 26.04 KEX, `grok-dogfood`, `git-data-container-probe.sh`, `bastion_kex_proof`):** Ruled by CTO agent, 2026-12-23: Option A (Pin `KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521` across `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `cloud-init-inngest.yml`, and new `01-hardening.conf` in `cloud-init-grok-dogfood.yml` plus `cloud-init-registry.yml` in PR 2; prepend `mlkem768x25519-sha256,` in `git-data-container-probe.sh:140`; tighten `bastion-hostkey-proof.sh:47` to require `a[1] == "mlkem768x25519-sha256"`) - OpenSSH 10.2p1 supports all tokens, classical EC fallback keeps Terraform Go SSH working, Trixie container `OpenSSH_10.0p2` supports ML-KEM while remaining backwards-compatible against pre-replace 24.04 `git-data`, and tightening `bastion_kex_proof` prevents silent downgrade to `sntrup761`-first.
- **T3 (Encryption Posture Ledger Promotion Timing):** Ruled by CTO agent, 2026-12-23: Option A (Keep `scripts/encryption-posture-ledger.json` untouched in PR 1; promote eligible SSH rows to `hybrid-mlkem` only after live post-replace `jump-dial-probe.yml` proves `kex=mlkem768x25519-sha256`, while keeping the `web-1` jump-holder row at `hybrid-sntrup` until `#12867` J-b2 or `web-1` retirement) - preserves ADR-343 §2 C1 live-measurement discipline and avoids premature posture claims before hosts run Ubuntu 26.04.
- **T4 (`UBUNTU_BASE` Container Pin, `apt-bounded.sh`, and Rung-2 Image Parity Guard):** Ruled by CTO agent, 2026-12-23: Option A (Bump `UBUNTU_BASE` across `git-data-runcmd-rehearsal.test.sh`, all 8 consumers, `bastion-runcmd-rehearsal.test.sh`, `.github/workflows/rule-audit.yml`, and `git-data-birth-fs-fingerprint.txt` metadata to `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`; pin `resolute` cleanly in `apps/web-platform/infra/lib/apt-bounded.sh` and `apt-bounded.test.sh` without cross-feeding suites; add an `image`-literal parity guard in `git-data-rung2-rehearsal.test.sh` comparing `git-data.tf` and `rung2-rehearsal/rehearsal.tf`) - `24.04` `OpenSSH_9.6p1` rejects `mlkem768x25519-sha256` with rc=255, and image parity blocks future cross-OS rehearsal drift.
- **T5 (`docker.list` & `ubuntu.sources` Literal `resolute` Pin and `web-2` `bwrap`/Docker 29.x Gate):** Ruled by CTO agent, 2026-12-23: Option A (Pin literal `resolute` in `cloud-init.yml:490` and `bastion-cloud-init.yml:152,158`, and verify `bwrap` + AppArmor + Docker 29.x on replaced `web-2` via fail-closed `soleur-host-bootstrap.sh` + `ci-deploy.sh` / `web-bash-synthetic.sh` while `web-2` stays at `lb_weight = 0`) - preserves `WEB_GZIP_BUDGET` headroom (+3 raw bytes) and declarative YAML validity while isolating `#12615` verification to drained standby `web-2`.

## Infrastructure (IaC)

### Terraform changes

- **Existing root modified (`apps/web-platform/infra/` — R2 backend `soleur-terraform-state`, key `web-platform/terraform.tfstate`, provider `hetznercloud/hcloud` v1.63.0 pinned in `.terraform.lock.hcl`):**
  - `apps/web-platform/infra/variables.tf`: extend `var.web_hosts` object type with `image = optional(string, "ubuntu-26.04")`; set `"web-1"` default entry to `image = "ubuntu-24.04"` and `"web-2"` default entry to `image = "ubuntu-26.04"` (single-line entries preserved for `bastion-lint.py` `derived_jump` and ADR-327 generic host rules).
  - `apps/web-platform/infra/server.tf`: change `hcloud_server.web` `image = "ubuntu-24.04"` → `image = each.value.image` (`lifecycle { ignore_changes = [user_data, ssh_keys, image, placement_group_id] }` unchanged).
  - `apps/web-platform/infra/bastion.tf`: change `hcloud_server.bastion` `image = "ubuntu-24.04"` → `image = "ubuntu-26.04"`.
  - `apps/web-platform/infra/git-data.tf`: change `hcloud_server.git_data` `image = "ubuntu-24.04"` → `image = "ubuntu-26.04"`.
  - `apps/web-platform/infra/inngest-host.tf`: change `hcloud_server.inngest` `image = "ubuntu-24.04"` → `image = "ubuntu-26.04"`.
  - `apps/web-platform/infra/grok-dogfood.tf`: change `hcloud_server.grok_dogfood` `image = "ubuntu-24.04"` → `image = "ubuntu-26.04"`.
  - *(Deferred to PR 2 per CTO T1: `apps/web-platform/infra/zot-registry.tf` and `apps/web-platform/infra/cloud-init-registry.yml` stay untouched in PR 1.)*
- **Existing rehearsal roots modified (isolated R2 state keys, excluded from `apply-web-platform-infra.yml` push trigger):**
  - `apps/web-platform/infra/rung2-rehearsal/rehearsal.tf`: change `hcloud_server.rehearsal` `image = "ubuntu-24.04"` → `image = "ubuntu-26.04"`.
  - `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf`: change `hcloud_server.rehearsal` `image = "ubuntu-24.04"` → `image = "ubuntu-26.04"`.
- **Sensitive variables:** Zero new Terraform variables or secrets introduced; existing Doppler Tier-B (`DOPPLER_TOKEN_INFRA_PRIVILEGED`) and `prd_terraform` credentials are reused unchanged. Zero PAT-shaped variables (`hr-github-app-auth-not-pat`).

### Apply path

- **Chosen path:** Immutable cloud-init + Terraform `-replace` via existing guarded GitHub Actions `workflow_dispatch` routes (`hr-prod-host-config-change-immutable-redeploy`, `hr-all-infrastructure-provisioning-servers`, `hr-fresh-host-provisioning-reachable-from-terraform-apply`):
  - **PR 1 merge:** Executes **zero** server replaces and **zero** cloud rehearsal spend (`apply-web-platform-infra.yml` push `-target` list contains no `hcloud_server.*`; `registry-host-replace-dispatch.yml` wakes on `variables.tf` and exits `deliver=false` because `registry_server_type`/`registry_location`/`registry_volume_size` are unchanged; push-triggered `web-platform-release.yml`, `apply-deploy-pipeline-fix.yml`, and `mint-inngest-bootstrap-tag.yml` do not replace hosts on `infra/` changes). Stale Ubuntu 24.04 `apps/web-platform/infra/git-data-rung2-boot-evidence.env` is removed (`git rm`) in PR 1 so `git_data_rung2_rehearsal_gate` re-arms until live Ubuntu 26.04 rung-2 rehearsal evidence is committed.
  - **Post-PR-1 live execution (each step gated on explicit per-command authorization):**
    1. `.github/workflows/git-data-rung2-rehearsal.yml` (`dry_run=false`, `environment: web-platform-infra-apply`) → commit `git-data-rung2-boot-evidence.env` in an evidence PR so `git_data_rung2_rehearsal_gate` releases for `ubuntu-26.04`.
    2. `.github/workflows/inngest-provision-rehearsal.yml` (`dry_run=false`, `environment: web-platform-infra-apply`) → proves `ubuntu-26.04` + `docker.io 29.1.3` + `cryptsetup 2.8.4` + `systemd` on live Hetzner hardware.
    3. Sequential cattle replaces via `.github/workflows/apply-web-platform-infra.yml` (`plan_only=true` first, live `stock-preflight-gate.sh`, then `plan_only=false`): `web-host-replace` (`web_host_key=web-2`) → `bastion-host-replace` → `inngest-host-replace` → `git-data-host-replace`.
    4. PR 2 (`zot-registry.tf` + `cloud-init-registry.yml`) merged only after steps 1–3 pass and explicit go-ahead for `registry-host-replace-dispatch.yml`, followed by live `jump-dial-probe.yml` verification and `scripts/encryption-posture-ledger.json` `hybrid-mlkem` promotion.

### Host fan-out

No new `terraform_data` SSH provisioner is added or modified under `apps/web-platform/infra/`. All changes in PR 1 deliver exclusively via fresh-boot cloud-init (`user_data`) and Hetzner `image = "ubuntu-26.04"` on host replace:

- `web-1`: **Explicitly out of scope** (`role-only` / LUKS-pinned primary; `var.web_hosts["web-1"].image = "ubuntu-24.04"` + `web-host-replace` refuses `web-1` by name).
- `web-2`, `bastion`, `git-data`, `inngest`, `grok-dogfood`: Receive `ubuntu-26.04` + `mlkem768x25519-sha256` `01-hardening.conf` via immutable birth/replace cloud-init (zero SSH hot-delivery).
- `registry`: Deferred to PR 2 (`registry-host-replace-dispatch.yml` immutable replace).

### Distinctness / drift safeguards

- `dev != prd` Supabase distinctness is unaffected (zero DB or Doppler project changes).
- `lifecycle { ignore_changes = [user_data, ssh_keys, image, placement_group_id] }` on `hcloud_server.web` stays intact so `web-1` and `web-2` see zero unintended diff on merge; `web-1` is additionally pinned to `"ubuntu-24.04"` in `var.web_hosts` (CPO Condition 1).
- `bastion`, `git_data`, and `inngest` deliberately omit `image`/`user_data` from `ignore_changes`, so `scheduled-terraform-drift.yml` (06:00/18:00 UTC) will report `exit_code=2` (pending replace) between PR 1 merge and their dispatched replaces without paging Sentry (`exit_code` 0 and 2 both check in `ok`). Keep the PR 1 → live-replaces window tight so pending replaces do not mask unrelated drift on the `infra-drift` issue.
- `cloud-init-user-data-size.test.ts`, `inngest-userdata-budget.sh` (900 B headroom — watch closely!), `git-data-userdata-budget.sh`, and `bastion.test.sh` enforce Hetzner's 32,768 B `base64gzip` cap pre-merge.

### Vendor-tier reality check

- Hetzner Cloud (`ubuntu-26.04` image): included at €0 image surcharge on existing `cpx12`/`cpx22` SKUs (`available` on `arm` and `x86`, `deprecated=no`).
- Hetzner SKU stock volatility (unreserved `cpx22`/`cpx12` capacity between destroy and create — see `knowledge-base/project/learnings/bug-fixes/2026-07-13-warm-standby-cross-dc-and-replace-capacity-footgun.md`; `#13777` also notes bundling with planned rebuild windows alongside `#8620` root-disk encryption and `#10136` private-network exceptions): live `stock-preflight-gate.sh` (reading `.server_types.available` per target DC) runs immediately before every replace.
- Cloud rehearsal spend: 2 throwaway `cpx22` instances (~€0.03/hr each, < €0.10 normal run, capped < €1.50 by `scheduled-terraform-drift.yml` orphan sweep). Zero spend on PR 1 merge.

## Downtime & Cutover

Per deepen-plan Phase 4.55 (Zero-Downtime-First — triggered because `image = "ubuntu-26.04"` plans `-/+ must be replaced` on Hetzner hosts):

- **Serving web surface (`app.soleur.ai` / `web-1`):** **ZERO DOWNTIME.** `web-1` is explicitly out of scope, remains pinned to `image = "ubuntu-24.04"`, and is never replaced or rebooted.
- **Standby web host (`web-2`):** **ZERO USER-FACING DOWNTIME.** `web-2` sits at `lb_weight = 0` (drained standby, guarded by `lb-weight-gate.sh`). Because `web-2` shares Cloudflare Tunnel connector duty with `bastion` (`var.tunnel_connector_holders = ["web-2", "bastion"]`), `bastion` maintains continuous tunnel ingress (`deploy.`/`ssh.`/`registry.`) during `web-2`'s replace (`bastion_connector_guard_live` verifies live connector redundancy before replace). Post-replace verification: `soleur-host-bootstrap.sh` AppArmor (`aa-status` `soleur-bwrap`) + `bwrap-userns-sysctl.service` + `ci-deploy.sh` / `web-bash-synthetic.sh` real `bwrap` canary under Docker CE 29.x while `web-2` stays at `lb_weight = 0`.
- **Dedicated bastion (`soleur-bastion`):** **ZERO USER-FACING DOWNTIME.** `local.jump_holder` is currently `web-1`, and `web-2` holds a second Cloudflare Tunnel connector, so replacing `bastion` (`shutdown_before_deletion = true`, 30s `cloudflared` grace drain) causes zero user impact and zero tunnel loss. Verified via `bastion-boot-rehearsal` pre-replace + `bastion_kex_proof` (`mlkem768x25519-sha256` required) + `scheduled-inngest-health.yml` connector census post-replace.
- **Singleton hosts requiring bounded maintenance windows (zero-downtime blue-green is structurally unavailable because each singleton binds a sole LUKS persistent volume with `prevent_destroy = true` and a fixed private IP/hostname):**
  1. **`soleur-inngest` (`10.0.1.40`):** ~10–15 min scheduler pause during `inngest-host-replace` (Redis LUKS volume preserved and re-opened at boot; schedule outside 06:00/18:00 UTC drift cron fire windows). Verified via `inngest-provision-rehearsal.yml` BEFORE replace + `inngest-boot-phone-home.sh` & Better Stack heartbeat post-replace.
  2. **`soleur-git-data` (`10.0.1.20`):** ~8–15 min workspace git push/pull/clone pause during `git-data-host-replace` (LUKS volume + primary IP preserved; `git_data_rung2_rehearsal_gate` requires passing `ubuntu-26.04` rung-2 evidence committed first). Verified via `boot_complete` Better Stack/Sentry trail + `jump-dial-probe.yml` (`kex=mlkem768x25519-sha256`).
  3. **`soleur-registry` (`10.0.1.30`, PR 2 only):** ~8–12 min deploy-blocking window (GHCR fallback retracted `#7071`; zero active-user impact; volume preserved with `store_destroyed==0`). **Hard sequencing rule:** NEVER replace `registry` concurrently with `web-2` or `inngest` (both pull boot images from `10.0.1.30:5000`).
- **Rollback path:** Revert the `ubuntu-26.04` commit(s) (`image = "ubuntu-24.04"`, `KexAlgorithms`, `resolute` → `noble`) and dispatch the target host's `-replace` workflow (another bounded 8–15 min window + fresh `stock-preflight-gate.sh` probe). All persistent data volumes survive with `prevent_destroy = true`.

## Architecture Decision (ADR/C4)

### ADR

- **No new ADR required.** `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`, status: `accepted`) already governs Wave 3.1 (`#13777`) under Class B (Asymmetric Key Exchange — NIST FIPS 203 `mlkem768x25519-sha256` with classical fallback preserved, C1–C6 claimability contract, zero public claims until measured). No ownership boundary, tenancy model, trust boundary, or ADR decision is reversed or newly introduced.

### C4 views

- **No C4 edit required** — verified by reading all three LikeC4 files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (13 passed, 0 failed):
  - **External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — unchanged (zero new actors).
  - **External systems/vendors checked:** `github`, `cloudflare`, `doppler`, `betterstack`, `sentry`, `dockerHub`, `ghcr`, `projectZot`, `inngestReleases` — unchanged (Ubuntu 26.04 and Docker CE apt mirrors already exist as host OS update sources; no new vendor).
  - **Containers/data stores checked:** `platform.infra.hetzner`, `platform.infra.bastion`, `platform.infra.gitDataStore`, `platform.infra.inngest`, `platform.infra.inngestRedis`, `platform.infra.workspacesVolume`, `zotRegistry` — all already modeled; OS version bump (`24.04` → `26.04`) and SSH KEX algorithm preference change no container topology, store, or count.
  - **Actor↔surface access relationships checked:** Zero change to who accesses which container or volume.
  - **Derived-count parity checked:** `bash plugins/soleur/test/c4-count-parity.test.sh` exited `0` (13/13 PASS; zero new workflows or cron monitors added).

## Files to Edit

All 30 paths verified tracked in git (`git ls-files --error-unmatch`):

### Terraform Host & Rehearsal Definitions (8 files)
1. `apps/web-platform/infra/rung2-rehearsal/rehearsal.tf` — `image = "ubuntu-26.04"`
2. `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` — `image = "ubuntu-26.04"`
3. `apps/web-platform/infra/variables.tf` — add `image = optional(string, "ubuntu-26.04")` to `var.web_hosts`; pin `"web-1"` to `"ubuntu-24.04"` and `"web-2"` to `"ubuntu-26.04"` (single-line entries)
4. `apps/web-platform/infra/server.tf` — `image = each.value.image` on `hcloud_server.web`
5. `apps/web-platform/infra/bastion.tf` — `image = "ubuntu-26.04"`
6. `apps/web-platform/infra/git-data.tf` — `image = "ubuntu-26.04"`
7. `apps/web-platform/infra/inngest-host.tf` — `image = "ubuntu-26.04"`
8. `apps/web-platform/infra/grok-dogfood.tf` — `image = "ubuntu-26.04"`

### Cloud-Init Templates, Probes & Bastion/Apt Libraries (9 files)
9. `apps/web-platform/infra/bastion-cloud-init.yml` — prepend `mlkem768x25519-sha256,` in `01-hardening.conf`; update `ubuntu.sources` `Suites:` from `noble` to `resolute` (`resolute resolute-updates resolute-backports` + `resolute-security`)
10. `apps/web-platform/infra/cloud-init-git-data.yml` — prepend `mlkem768x25519-sha256,` in `01-hardening.conf`
11. `apps/web-platform/infra/cloud-init.yml` — prepend `mlkem768x25519-sha256,` in `01-hardening.conf`; update `docker.list` codename `noble` → `resolute`
12. `apps/web-platform/infra/cloud-init-inngest.yml` — add canonical `KexAlgorithms mlkem768x25519-sha256,...` line to `01-hardening.conf` (zero inline comments; preserve `inngest-userdata-budget.sh` headroom)
13. `apps/web-platform/infra/cloud-init-grok-dogfood.yml` — add `/etc/ssh/sshd_config.d/01-hardening.conf` with canonical `KexAlgorithms mlkem768x25519-sha256,...` + hardening (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin prohibit-password`, `MaxAuthTries 3`, `LoginGraceTime 30`) and `systemctl restart ssh` in `runcmd`
14. `apps/web-platform/infra/git-data-container-probe.sh` — prepend `mlkem768x25519-sha256,` to static `-o KexAlgorithms=`
15. `apps/web-platform/infra/bastion-hostkey-proof.sh` — tighten `bastion_kex_proof` to require `a[1] == "mlkem768x25519-sha256"`
16. `apps/web-platform/infra/lib/bastion-lint.py` — update `HARDENING_TEXT` to match `mlkem768x25519-sha256,` prefix in `bastion-cloud-init.yml`
17. `apps/web-platform/infra/lib/apt-bounded.sh` — update `_gd_apt_write_sources` `Suites:` and `_os_code` check from `noble` to `resolute`

### Container Rehearsal Pin, Fingerprint, Test Suites & CI Drift Monitor (13 files)
18. `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` — bump `UBUNTU_BASE` to `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`, update R1-PIN `ubuntu:26\.04` regex and S1 `_s1_want_kex` to `mlkem768x25519-sha256,...`
19. `apps/web-platform/infra/git-data-birth-fs-fingerprint.txt` — annotate `mke2fs_measured: 1.47.2 [ubuntu:26.04]` and `e2fsprogs 1.47.2-3ubuntu4` while preserving `#7204` (`#7197`) `fetched: 2026-08-03` / `expires_on: 2026-12-31` and 24.04 kernel/manifest baseline until live `ubuntu-26.04` rung-2 rehearsal re-measures them, without weakening any feature row
20. `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` — update `UBUNTU_BASE` reader regex (`ubuntu:26\.04`), `https.sources`/probe URLs (`noble` → `resolute`), `sshdT.out` KEX expectation (`mlkem768x25519-sha256,...`), and `JF KEX` default client expectation (`mlkem768x25519-sha256`)
21. `apps/web-platform/infra/bastion-hostkey-proof.test.sh` — update `bastion_kex_proof` test matrix so `mlkem768x25519-sha256` passes and `sntrup761*`-first returns `1 kex_not_pq`
22. `apps/web-platform/infra/apt-bounded.test.sh` — update `UBUNTU_BASE` reader regex and `resolute` fixture expectations (preserving `G4-14` non-resolute fallback checks)
23. `apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh` — update `UBUNTU_BASE` reader regex (`ubuntu:26\.04`)
24. `apps/web-platform/infra/git-data-cutover-access.test.sh` — update `UBUNTU_BASE` reader regex (`ubuntu:26\.04`) and unit assertion for `-o KexAlgorithms=mlkem768x25519-sha256,...`
25. `apps/web-platform/infra/git-data-ownership.test.sh` — update `UBUNTU_BASE` reader regex (`ubuntu:26\.04`)
26. `apps/web-platform/infra/htpasswd-stdin.test.sh` — update `UBUNTU_BASE` reader regex (`ubuntu:26\.04`) and P1 regex
27. `apps/web-platform/infra/inngest.test.sh` — update `DASH_UBUNTU` reader regex (`ubuntu:26\.04`)
28. `apps/web-platform/infra/git-data-rung2-rehearsal.test.sh` — add Guard 3 (`git-data.tf` vs `rung2-rehearsal/rehearsal.tf` `image` literal parity + mutation rows)
29. `plugins/soleur/test/cloud-init-user-data-size.test.ts` — update Guard 1 (`01-hardening.conf` KEX contract) to require `mlkem768x25519-sha256` first across all 5 PR-1 templates (`bastion`, `git-data`, `web`, `inngest`, `grok-dogfood`), keeping ONLY `cloud-init-registry.yml` excluded until PR 2; adjust budget constants ONLY if measured render exceeds current bracket
30. `.github/workflows/rule-audit.yml` — update `UBUNTU_BASE` digest-drift monitor from `ubuntu:24.04` to `ubuntu:26.04`
31. `apps/web-platform/infra/git-data-rung2-boot-evidence.env` (deleted via `git rm`) — remove stale Ubuntu 24.04 rung-2 evidence so `git_data_rung2_rehearsal_gate` re-arms until live Ubuntu 26.04 rung-2 rehearsal evidence lands (matching `#14016`/`#14534`)
32. Review & CI lockstep updates: `apps/web-platform/test/git-auth.test.ts` (ML-KEM-first Trixie `git-data-container-probe.sh` parity), `apps/web-platform/infra/web-ghcr-deny.test.sh` (`web-2` `variables.tf` anchor), `apps/web-platform/infra/bastion-jump-log.sh` + `bastion-jump-log.test.sh` (OpenSSH 10.2p1 `/usr/lib/openssh/sshd-auth` split binary), `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` (prod-vs-rehearsal `image` parity), `apps/web-platform/infra/git-data-store-device-census.test.sh` (OpenSSH 10.2p1 `AcceptEnv COLORTERM NO_COLOR` + comment-stripped/live `awk` verification)

## Files to Create

1. `apps/web-platform/infra/lib/hcl-server-image.py` — shared comment-/heredoc-/string-aware HCL `hcloud_server.*.image` literal extractor and Terraform override/JSON (`override.tf`, `*_override.tf`, `*.tf.json`) refusal helper used by both `git-data-rung2-rehearsal.test.sh` and `inngest-provision-rehearsal.test.sh` (extracted during review to eliminate duplicated inline Python).

## Implementation Phases

### Phase 1: Terraform OS Image Pins & Rung-2 Image Parity Guard (RED → GREEN)

1. Write RED test assertions first in `apps/web-platform/infra/git-data-rung2-rehearsal.test.sh` asserting comment-stripped `image` literal parity between `hcloud_server.git_data` (`apps/web-platform/infra/git-data.tf`) and `hcloud_server.rehearsal` (`apps/web-platform/infra/rung2-rehearsal/rehearsal.tf`) plus mutation coverage (Guard 3).
2. Update `apps/web-platform/infra/variables.tf` (`var.web_hosts` `image = optional(string, "ubuntu-26.04")`, `"web-1"` pinned `"ubuntu-24.04"`, `"web-2"` `"ubuntu-26.04"` on single lines) and `apps/web-platform/infra/server.tf` (`image = each.value.image`).
3. Update `image = "ubuntu-26.04"` in `apps/web-platform/infra/rung2-rehearsal/rehearsal.tf`, `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf`, `apps/web-platform/infra/bastion.tf`, `apps/web-platform/infra/git-data.tf`, `apps/web-platform/infra/inngest-host.tf`, and `apps/web-platform/infra/grok-dogfood.tf`. Confirm `apps/web-platform/infra/zot-registry.tf` and `apps/web-platform/infra/cloud-init-registry.yml` remain unmodified (`git diff` empty for both).
4. Verify `terraform validate` / `tftest` / `web-hosts-generic.test.sh` / `git-data-rung2-rehearsal.test.sh` / `inngest-host.test.sh`.

### Phase 2: Ubuntu 26.04 Cloud-Init Hardening, `resolute` Repos & SSH KEX Prepending (RED → GREEN)

1. Update `plugins/soleur/test/cloud-init-user-data-size.test.ts` (Guard 1 RED) and `apps/web-platform/infra/bastion-hostkey-proof.test.sh` (Guard 2 RED) to require `mlkem768x25519-sha256` as first KEX token across all 5 PR-1 templates (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `cloud-init-inngest.yml`, `cloud-init-grok-dogfood.yml`, with `cloud-init-registry.yml` sole exclusion until PR 2) and in `bastion_kex_proof`.
2. Update `01-hardening.conf` in `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `cloud-init-inngest.yml`, and add `01-hardening.conf` + `systemctl restart ssh` to `cloud-init-grok-dogfood.yml` using canonical `KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521`.
3. Update `Suites:` `noble` → `resolute` in `bastion-cloud-init.yml` and `docker.list` `noble` → `resolute` in `cloud-init.yml`.
4. Update `apps/web-platform/infra/lib/bastion-lint.py` (`HARDENING_TEXT`), `apps/web-platform/infra/bastion-hostkey-proof.sh` (`bastion_kex_proof`), and `apps/web-platform/infra/git-data-container-probe.sh` (`-o KexAlgorithms=mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org`).
5. Run authoritative byte-budget scripts (`inngest-userdata-budget.sh`, `git-data-userdata-budget.sh`, `bastion.test.sh`, and `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`); confirm zero cap breaches and adjust model bracket constants ONLY if measured bytes exceed existing sub-cap warning thresholds (documenting exact TF + local measurements).

### Phase 3: Container Rehearsal Pin (`UBUNTU_BASE` → `ubuntu:26.04`) & Affected Suites

1. Update `apps/web-platform/infra/lib/apt-bounded.sh` (`Suites: resolute ...`, `[ "$_os_code" = "resolute" ]`) and `apps/web-platform/infra/apt-bounded.test.sh`.
2. Bump `UBUNTU_BASE` in `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` to `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`; update R1-PIN regex, S1 `_s1_want_kex`, and `apps/web-platform/infra/git-data-birth-fs-fingerprint.txt` context metadata (`mke2fs_measured: 1.47.2 [ubuntu:26.04]`, preserving `#7204` `fetched`/`expires_on`).
3. Update all remaining `UBUNTU_BASE` readers and expectations in lockstep:
   - `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` (`UBUNTU_BASE` regex, `resolute` apt sources/probe URLs, `sshdT.out` & `JF KEX` `mlkem768x25519-sha256` assertions)
   - `apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh`
   - `apps/web-platform/infra/git-data-cutover-access.test.sh` (including line 3284 `-o KexAlgorithms=mlkem768x25519-sha256,...`)
   - `apps/web-platform/infra/git-data-ownership.test.sh`
   - `apps/web-platform/infra/htpasswd-stdin.test.sh`
   - `apps/web-platform/infra/inngest.test.sh`
   - `.github/workflows/rule-audit.yml`

### Phase 4: Local & CI Verification (Affected Gate + `soleur:gdpr-gate`)

1. Run `bash -n` on every modified shell script and `python3 -m py_compile apps/web-platform/infra/lib/bastion-lint.py`.
2. Run affected test suites locally:
   - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`
   - `bash apps/web-platform/infra/bastion-hostkey-proof.test.sh`
   - `bash apps/web-platform/infra/bastion.test.sh`
   - `bash apps/web-platform/infra/apt-bounded.test.sh`
   - `bash apps/web-platform/infra/git-data-rung2-rehearsal.test.sh`
   - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
   - `bash apps/web-platform/infra/inngest-host.test.sh`
   - `bash apps/web-platform/infra/inngest-userdata-budget.sh`
   - `bash apps/web-platform/infra/git-data-userdata-budget.sh --min-headroom 512`
   - `bash apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` (real `ubuntu:26.04` `sshd -t`/`-T` + ext4 R1)
   - `bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` (real `ubuntu:26.04` cloud-init + loopback `mlkem768x25519-sha256` negotiation)
   - `bash apps/web-platform/infra/git-data-cutover-access.test.sh`
   - `python3 scripts/lint-encryption-posture.py --repo-sweep`
3. Run `soleur:gdpr-gate` at work Phase 2 exit (`brand_survival_threshold: single-user incident`).
4. Verify CI's required `test` check and `infra-validation.yml` (`bastion-boot-rehearsal`, `inngest-userdata-budget`, `validate`) pass green on the pushed head.

## Post-Merge Rollout & Operator Authorization Boundary

Every step below executes **only after PR 1 merges to `main`** and requires **explicit per-command authorization** naming the exact command (`hr-menu-option-ack-not-prod-write-auth` — never auto-dispatched by PR 1, never a bare menu ack):

1. **Confirm `deliver=false` on PR 1's `registry-host-replace-dispatch.yml` push run** (read-only check via `gh run list --workflow=registry-host-replace-dispatch.yml`).
2. **Cloud rehearsal 1 (`git-data-rung2-rehearsal.yml` on `ubuntu-26.04`):** Dispatch `dry_run=true` first, then `dry_run=false` after explicit authorization (spends 1 throwaway `cpx22`, < €0.05; gated on `environment: web-platform-infra-apply`), then commit the captured `apps/web-platform/infra/git-data-rung2-boot-evidence.env` in an evidence PR so `git_data_rung2_rehearsal_gate` releases for `ubuntu-26.04`.
3. **Cloud rehearsal 2 (`inngest-provision-rehearsal.yml` on `ubuntu-26.04`):** Dispatch `dry_run=true`, then `dry_run=false` after explicit authorization (spends 1 throwaway `cpx22`, < €0.05; proves `docker.io 29.1.3` + `cryptsetup 2.8.4` + `systemd` on live Hetzner `ubuntu-26.04`).
4. **Sequential cattle host replaces (lowest blast radius first; live `stock-preflight-gate.sh` + `plan_only=true` before every `plan_only=false`):**
   - `web-2`: `apply-web-platform-infra.yml` `apply_target=web-host-replace`, `web_host_key=web-2` (verify `bwrap` + AppArmor `soleur-bwrap` + `ci-deploy.sh` / `web-bash-synthetic.sh` under Docker CE 29.x while `lb_weight = 0`).
   - `bastion`: `apply-web-platform-infra.yml` `apply_target=bastion-host-replace` (verify `bastion_kex_proof` `mlkem768x25519-sha256` + connector census).
   - `inngest`: `apply-web-platform-infra.yml` `apply_target=inngest-host-replace` (bounded off-peak window, outside 06:00/18:00 UTC drift cron).
   - `git-data`: `apply-web-platform-infra.yml` `apply_target=git-data-host-replace` (bounded off-peak window; LUKS volume + primary IP preserved).
5. **PR 2 (`zot-registry.tf` + `cloud-init-registry.yml` + `scripts/encryption-posture-ledger.json`):** Open and merge PR 2 only after steps 2–4 are verified green and explicit go-ahead is given for `registry-host-replace-dispatch.yml` (NEVER concurrent with `web-2` or `inngest` replaces); note `.github/workflows/jump-dial-probe.yml` currently runs on `ubuntu-24.04` (`OpenSSH_9.6p1`) and must use an OpenSSH >= 9.9 client/container in PR 2 to capture live `kex=mlkem768x25519-sha256` wire evidence, then promote eligible `scripts/encryption-posture-ledger.json` rows to `hybrid-mlkem` (keeping `web-1` jump-holder at `hybrid-sntrup` per Epic `#13780` Scope #4), then close `#13777` (and reassess `#12615`).

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Include `zot-registry.tf` and `cloud-init-registry.yml` in PR 1 | Rejected per CTO T1: `.github/workflows/registry-host-replace-dispatch.yml` auto-dispatches a live production `registry-host-replace` on merge to `main` with no reviewer gate, violating per-command go-ahead and risking the fleet's sole OCI registry on untested `docker.io 29.1.3`. |
| Upgrade `apps/factory-orchestrator/infra/runner-host.tf` (`factory-runner-stg`) in `#13777` | Out of scope: `#13777` explicitly enumerates the 6 `apps/web-platform/infra/` cattle hosts (`bastion`, `web-2`, `git-data`, `inngest`, `registry`, `grok-dogfood`); `factory-runner-stg` lives in a separate Terraform root and app lifecycle. Track separately if/when factory runner upgrades. |
| Keep `hcloud_server.web` as a single `image = "ubuntu-24.04"` → `"ubuntu-26.04"` literal relying only on `ignore_changes = [image]` | Rejected per CPO Condition 1 & SpecFlow analysis: adding per-host `image` on `var.web_hosts` (`web-1` pinned `"ubuntu-24.04"`, `web-2` `"ubuntu-26.04"`) mechanically protects `web-1` even if `ignore_changes` ever changes. |
| Promote `scripts/encryption-posture-ledger.json` SSH rows to `hybrid-mlkem` in PR 1 with `[prod-unmeasured]` | Rejected per CTO T3 & ADR-343 §2 C1: ledger promotions require live post-replace wire evidence (`jump-dial-probe.yml`), matching Wave 1.2 (`#13769`) and Wave 1.4 (`#13771`). |
| Keep `bastion_kex_proof` permissive of `sntrup761*` and omit `01-hardening.conf` from `cloud-init-grok-dogfood.yml` | Rejected per CTO T2: permits silent downgrade back to Wave 1 KEX on `bastion` and leaves public-SSH `grok-dogfood` unhardened. |

## Open Code-Review Overlap

Checked open `code-review` issues via `gh issue list --label code-review --state open --json number,title,body --limit 200` against all 30 planned file paths; 5 issues matched by filename substring:

- `#10243` (`review: nft comment correction on PR 8945`) — **Acknowledge:** touches an unrelated nftables comment; orthogonal to Ubuntu 26.04 OS & SSH KEX migration.
- `#8920` (`review: #8900 lint-shell-capture-exit S3/S4 — 10-seat panel, all P1/P2 resolved inline`) — **Acknowledge:** archival review summary; no unaddressed defect on our edited lines.
- `#3216` (`review: PR fix-dpf-regex-canary-bundle-3068 — code-quality + architecture findings (resolved inline)`) — **Acknowledge:** resolved inline on canary bundle; orthogonal to this PR.
- `#3053` (`review: empty-mount window during ci-deploy seed (Ref #3045)`) — **Acknowledge:** `ci-deploy.sh` seed mount window is not edited by PR 1; remains tracked under `#3053`.
- `#2197` (`refactor(billing): SubscriptionStatus type + hoist single-instance throttle doc + Sentry breadcrumb UUID policy`) — **Acknowledge:** billing/application TypeScript refactor; zero overlap with `apps/web-platform/infra/`.

## User-Brand Impact

- **If this lands broken, the user experiences:** On PR 1 merge, zero immediate user impact (zero live hosts replaced). During subsequent live replaces, a broken `ubuntu-26.04` bootstrap on `git-data` fails active workspace git push/pull/clone; a broken `inngest` bootstrap stalls scheduled routines; a broken `registry` replace (PR 2) blocks deploys; a broken `bwrap`/AppArmor profile on `web-2` would fail sandboxed agent Bash execution if `web-2` ever took serving weight (`web-1` remains untouched and serves 100% of live traffic).
- **If this leaks, the user's [data / workflow / money] is exposed via:** Misconfigured SSH hardening or KEX downgrade on `bastion`/`git-data`/`web-2`/`inngest`/`grok-dogfood` exposes internal git-transport and host-management SSH handshakes to Harvest-Now-Decrypt-Later (HNDL) collection or public-SSH brute force (`grok-dogfood`), while accidental `web-1` replacement would risk the sole LUKS-encrypted `/workspaces` volume (`prevent_destroy = true`).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Upgrading cattle host OS images and SSH KEX touches the single-copy `git-data` host, sole `inngest` scheduler, sole `registry`, and `web-2` standby where a misconfigured boot or KEX lockout immediately breaks a single live user's workspace or deploy pipeline, warranting `single-user incident` (requiring CPO sign-off + `soleur:engineering:review:user-impact-reviewer` at review time) rather than `aggregate pattern`.

## Observability

```yaml
liveness_signal:
  what: "GitHub Actions infra-validation.yml (bastion-boot-rehearsal + git-data-runcmd-rehearsal + inngest-userdata-budget) pre-merge; post-replace Better Stack boot trails (soleur-git-data, soleur-inngest, soleur-web-2, soleur-bastion), Better Stack heartbeats, and jump-dial-probe.yml SOLEUR_JUMP_DIAL kex=mlkem768x25519-sha256"
  cadence: "Per-PR and push-to-main (CI rehearsals); 60s host heartbeats; on-demand post-replace jump-dial-probe.yml"
  alert_target: "GitHub Actions required check failure + Better Stack uptime/Logs alerts + Sentry web-platform & bastion-identity projects"
  configured_in: ".github/workflows/infra-validation.yml, .github/workflows/jump-dial-probe.yml, apps/web-platform/infra/bastion-cloud-init.yml, apps/web-platform/infra/cloud-init-git-data.yml, apps/web-platform/infra/cloud-init-inngest.yml, apps/web-platform/infra/cloud-init.yml"

error_reporting:
  destination: "Sentry projects web-platform (SENTRY_DSN) and bastion-identity (bastion_identity_dsn) plus Better Stack Logs ingest"
  fail_loud: "CI fails closed on sshd -t/-T exit 255, non-mlkem768 KexAlgorithms, or user_data > 32,768 B; live host boots emit fatal stage events (sshd_config, ssh_hostkey kex_not_pq, apparmor-load) and refuse to start sshd or docker"

failure_modes:
  - mode: "Cloud-init 01-hardening.conf KexAlgorithms omits mlkem768x25519-sha256 or drops classical EC fallback"
    detection: "Layer 6 (workflow run log ::error::): plugins/soleur/test/cloud-init-user-data-size.test.ts Guard 1 + git-data-runcmd-rehearsal.test.sh S1 sshd -T + bastion-runcmd-rehearsal.test.sh JF KEX fail CI before merge"
    alert_route: "PR required check `test` and `infra-validation.yml` block merge"
  - mode: "Bastion ssh.service starts with regressed non-ML-KEM KexAlgorithms on live host"
    detection: "Layer 3 (Vector journald shipper) & Layer 6 (workflow run log): bastion-hostkey-proof.sh ExecStartPre gate refuses ssh.service start with verdict kex_not_pq and bastion-cloud-init.yml on_err emits fatal to Sentry bastion-identity"
    alert_route: "Sentry issue + Better Stack bastion heartbeat absence alert"
  - mode: "Inngest or web-2 user_data exceeds Hetzner 32,768 B cap after KexAlgorithms addition"
    detection: "Layer 6 (workflow run log ::error::): inngest-userdata-budget.sh / git-data-userdata-budget.sh / bastion.test.sh / cloud-init-user-data-size.test.ts fail CI and Terraform lifecycle.precondition aborts plan before destroy"
    alert_route: "PR required check `infra-validation.yml` + pre-destroy Terraform plan abort"
  - mode: "Ubuntu 26.04 AppArmor 5.0.2 / bwrap / Docker 29.x incompatibility on replaced web-2"
    detection: "Layer 3 (Vector journald shipper) & Layer 5 (Sentry release context) & Layer 6 (workflow run log): soleur-host-bootstrap.sh fails closed at apparmor-load / apparmor-loaded (fatal Sentry event) and ci-deploy.sh / web-bash-synthetic.sh bwrap canary fails synchronously while web-2 stays drained at lb_weight=0"
    alert_route: "Sentry fatal alert + web-host-replace workflow failure; zero user traffic affected"
  - mode: "git-data.tf and rung2-rehearsal/rehearsal.tf diverge on OS image literal"
    detection: "Layer 6 (workflow run log ::error::): git-data-rung2-rehearsal.test.sh Guard 3 image-parity check fails CI before merge"
    alert_route: "PR required check `test` blocks merge"

logs:
  where: "GitHub Actions run logs (rehearsals, jump-dial-probe.yml); Better Stack Logs (soleur-web-2, soleur-git-data, soleur-inngest, soleur-bastion); Sentry web-platform & bastion-identity"
  retention: "GitHub Actions 90 days; Better Stack Logs 30 days; Sentry 90 days"

discoverability_test:
  command: >
    python3 -c 'print("MLKEM_TEMPLATES=" + str(sum(bool(__import__("re").search(r"(?m)^[ \t]*KexAlgorithms[ \t]+mlkem768x25519-sha256,", __import__("pathlib").Path(p).read_text())) for p in ("apps/web-platform/infra/bastion-cloud-init.yml","apps/web-platform/infra/cloud-init-git-data.yml","apps/web-platform/infra/cloud-init.yml","apps/web-platform/infra/cloud-init-inngest.yml","apps/web-platform/infra/cloud-init-grok-dogfood.yml"))))'
  expected_output: "MLKEM_TEMPLATES=5"
```

## Encryption Posture

```yaml
at_rest:
  - store: hcloud_volume.git_data_luks
    mechanism: luks
    evidence: "apps/web-platform/infra/cloud-init-git-data.yml (cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 512 + luksOpen -> /dev/mapper/git-data); device binding unchanged across Ubuntu 26.04 upgrade"
    defends_against: "Seized or RMA'd Hetzner storage media, raw volume snapshots, and host-root exposure without unlock key"
    does_not_defend: "A compromised unlocked git-data host, leaked Keyward/Doppler unlock material, or root-disk /tmp artifacts"
    disclosed_as: not-publicly-claimed
    live_verification: available
  - store: hcloud_volume.inngest_redis_luks
    mechanism: luks
    evidence: "apps/web-platform/infra/cloud-init-inngest.yml (cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 512 + luksOpen -> /dev/mapper/inngest-redis); device binding unchanged across Ubuntu 26.04 upgrade"
    defends_against: "Seized or RMA'd Hetzner storage media and raw volume snapshots of Inngest Redis AOF state"
    does_not_defend: "A compromised unlocked inngest host or leaked Doppler prd_inngest_redis_luks passphrase"
    disclosed_as: not-publicly-claimed
    live_verification: available
  - store: hcloud_volume.workspaces_web_2
    mechanism: luks
    evidence: "apps/web-platform/infra/workspaces-luks-provision.sh (guest-side LUKS2 aes-xts-plain64 512-bit -> /dev/mapper/workspaces, web-2 standby); web-1 sole copy hcloud_volume.workspaces_luks is untouched"
    defends_against: "Seized or RMA'd Hetzner storage media and raw volume snapshots of web-2 /workspaces volume"
    does_not_defend: "A compromised unlocked web-2 host, container writable layer on root disk (WORKTREE_ROOT, #13365), or leaked prd_workspaces_luks_web token"
    disclosed_as: not-publicly-claimed
    live_verification: available

in_transit:
  - connection: "CI SSH bridge / web container -> upgraded Ubuntu 26.04 cattle hosts (bastion, web-2, git-data, inngest, grok-dogfood) tcp/22"
    enforced_at: "apps/web-platform/infra/bastion-cloud-init.yml, apps/web-platform/infra/cloud-init-git-data.yml, apps/web-platform/infra/cloud-init.yml, apps/web-platform/infra/cloud-init-inngest.yml, apps/web-platform/infra/cloud-init-grok-dogfood.yml (01-hardening.conf KexAlgorithms mlkem768x25519-sha256 first), apps/web-platform/infra/bastion-hostkey-proof.sh (bastion_kex_proof), apps/web-platform/infra/git-data-container-probe.sh (-o KexAlgorithms=mlkem768x25519-sha256,...)"
    tls: "SSH-2 hybrid post-quantum KEX (mlkem768x25519-sha256 preferred, sntrup761x25519-sha512@openssh.com secondary, curve25519-sha256/ECDH classical fallback for Terraform Go crypto/ssh)"
    cert_verification: on
    does_not_defend: "Classical fallback negotiation by Terraform 1.10.5 Go crypto/ssh (vendor-blocked), classical Ed25519/ECDSA SSH host/user key signatures (ADR-343 Class C), or a compromised jump host"
    disclosed_as: not-publicly-claimed
```

## Guard Contract

### Guard 1 — Cloud-init `01-hardening.conf` ML-KEM-first KEX Contract (`plugins/soleur/test/cloud-init-user-data-size.test.ts`)

**Property.** Every PR-1 Ubuntu 26.04 Hetzner cattle cloud-init template writes exactly one `/etc/ssh/sshd_config.d/01-hardening.conf` drop-in (with zero `00-*.conf` shadowing drop-ins) declaring exactly one `KexAlgorithms` line headed by `mlkem768x25519-sha256`, followed by `sntrup761x25519-sha512@openssh.com` and classical `curve25519-sha256` fallback.

**Assembly.** Dynamic directory discovery (`readdirSync(INFRA)` filtering `*cloud-init*.yml` minus the single explicit PR-2 exclusion `cloud-init-registry.yml`) piped through `extractHardeningKex()` and `checkHardeningKexContract()` in `plugins/soleur/test/cloud-init-user-data-size.test.ts`, paired with real `ubuntu:26.04` `sshd -t`/`-T` in `git-data-runcmd-rehearsal.test.sh` (S1) and `bastion-runcmd-rehearsal.test.sh` (B1/JF KEX).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Dispatch vacuity: invoke `checkHardeningKexContract([])` with empty template list (0 checked) | RED |
| 2 | Second-member check: keep `bastion-cloud-init.yml` compliant, remove or reorder `KexAlgorithms` (e.g., `sntrup761x25519-sha512@openssh.com` first or `curve25519-sha256` first) in `cloud-init-inngest.yml` or `cloud-init.yml` | RED |
| 3 | Classical fallback stripped: remove `curve25519-sha256` from `cloud-init.yml` (breaks Terraform Go SSH) | RED |
| 4 | Harness anchor & shadowing: comment-only `# KexAlgorithms mlkem768x25519-sha256,...`, duplicate `01-hardening.conf`, or shadowing `/etc/ssh/sshd_config.d/00-kex.conf` | RED |
| 5 | Non-canonical must-PASS: valid 5-template set where `01-hardening.conf` uses `KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,ecdh-sha2-nistp256` (subset of EC curves, non-canonical tail) | PASS |

### Guard 2 — Bastion Runtime `bastion_kex_proof` ML-KEM Gate (`apps/web-platform/infra/bastion-hostkey-proof.sh`)

**Property.** `bastion_kex_proof` accepts `sshd -T` output only when there is exactly one `kexalgorithms` directive with `NF == 2` whose first comma-separated algorithm is strictly `mlkem768x25519-sha256` (case-insensitive).

**Assembly.** Single chokepoint function `bastion_kex_proof()` in `apps/web-platform/infra/bastion-hostkey-proof.sh`, invoked by `bastion_proof()` (cloud-init stage `ssh_hostkey`) and `bastion_gate()` (`ssh.service` `ExecStartPre` and `ExecReload`), extracted at column 0 and verified by `apps/web-platform/infra/bastion-hostkey-proof.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Dispatch vacuity: `sed 's/bastion_kex_proof "\$_bp_dump"/echo ok/'` bypasses `bastion_kex_proof` call inside `bastion_proof` | RED |
| 2 | Wave-1 regression: `sshd -T` emits `kexalgorithms sntrup761x25519-sha512@openssh.com,mlkem768x25519-sha256,curve25519-sha256` (sntrup761 first instead of ML-KEM) | RED |
| 3 | Second-member / duplicate directive: two `kexalgorithms` lines (first `mlkem768x25519-sha256`, second `curve25519-sha256`) or prefix-spoofed `mlkem768x25519-sha256-fake` | RED |
| 4 | Non-canonical must-PASS: mixed-case `  KexAlgorithms\t\tMLKEM768X25519-SHA256,curve25519-sha256\r\n` | PASS |

### Guard 3 — Git-Data Prod vs Rung-2 Rehearsal OS Image Parity (`apps/web-platform/infra/git-data-rung2-rehearsal.test.sh`)

**Property.** Comment-stripped `image` attributes on `resource "hcloud_server" "git_data"` (`apps/web-platform/infra/git-data.tf`) and `resource "hcloud_server" "rehearsal"` (`apps/web-platform/infra/rung2-rehearsal/rehearsal.tf`) exist as single string literals and are identical.

**Assembly.** Block-scoped HCL extractor in `apps/web-platform/infra/git-data-rung2-rehearsal.test.sh` directly mirroring the existing sibling `_srv_drift` (`server_type`) block extractor in the same file (`sed 's/[[:space:]]#.*$//; s/^[[:space:]]*#.*$//'` + `awk -v r="$_res" '$0 ~ "^resource \"hcloud_server\" \""r"\"" {i=1} i; i&&/^}/{exit}'`) over `resource "hcloud_server" "git_data"` (`git-data.tf`) and `resource "hcloud_server" "rehearsal"` (`rung2-rehearsal/rehearsal.tf`), so neither comments nor sibling resources can satisfy the match. *Precedent-diff & threat model (deepen-plan §4.4):* identical extraction mechanism to the existing `server_type` parity check in `git-data-rung2-rehearsal.test.sh`, extended to strip `//` comments as well; threat model is *accidental OS-image regression* between prod and rehearsal roots (deliberate obfuscated HCL is mitigated by PR review + `terraform validate` / CI plan).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Dispatch vacuity: empty or missing `hcloud_server` block (0 image literals extracted) | RED |
| 2 | Cross-OS drift: `git-data.tf` declares `image = "ubuntu-26.04"` while `rung2-rehearsal/rehearsal.tf` retains `image = "ubuntu-24.04"` | RED |
| 3 | Second-member / comment decoy: comment `# image = "ubuntu-26.04"` above `image = "ubuntu-24.04"`, or a second sibling `hcloud_server` carrying `image = "ubuntu-26.04"` while `rehearsal` carries `image = "ubuntu-24.04"` | RED |
| 4 | Non-canonical must-PASS: both files declare identical `image = "ubuntu-28.04"` (proves parity check is not hardcoded solely to `"ubuntu-26.04"`) | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13777] Validate `ubuntu-26.04` image availability in Hetzner `hel1`/`fsn1` and rehearse full host bootstrap (`bubblewrap`, `nftables`, `cloud-init`, `cryptsetup`, `vector`, `stunnel4`, `docker`, `cloudflared`) via `rung2-rehearsal` and `inngest-provision-rehearsal`." | Phase 1 (`rung2-rehearsal/rehearsal.tf`, `inngest-provision-rehearsal/rehearsal.tf`), Phase 3 (`UBUNTU_BASE` `ubuntu:26.04` container rehearsals), Post-Merge Rollout steps 2–3 | mapped |
| 2 | "[issue #13777] Upgrade cattle hosts (`bastion`, `web-2`, `git-data`, `inngest`, `registry`, `grok-dogfood`) via immutable Terraform `-replace` (bundling with planned rebuild windows to avoid extra Hetzner SKU stock volatility; `Ref #8620`, `Ref #10136`)." | Phase 1 (`bastion.tf`, `server.tf`/`variables.tf`, `git-data.tf`, `inngest-host.tf`, `grok-dogfood.tf`), Post-Merge Rollout steps 4–5 (`registry` staged in PR 2 per CTO T1 so PR 1 merge triggers zero live replaces) | mapped |
| 3 | "[issue #13777] Prepend NIST FIPS 203 `mlkem768x25519-sha256` ahead of `sntrup761x25519-sha512@openssh.com` in `01-hardening.conf` across all upgraded hosts (retaining Terraform Go SSH compatibility until Terraform upgrades)." | Phase 2 (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `cloud-init-inngest.yml`, `cloud-init-grok-dogfood.yml`, `bastion-lint.py`, `bastion-hostkey-proof.sh`, `cloud-init-user-data-size.test.ts`; `cloud-init-registry.yml` in PR 2 per CTO T1) | mapped |
| 4 | "[issue #13777] Explicitly out of scope (per Epic decision): LUKS-pinned `web-1` host `sshd` stays on `sntrup761x25519-sha512@openssh.com` inside the Cloudflare Tunnel until `web-1` retirement/migration" | Phase 1 (`var.web_hosts["web-1"].image = "ubuntu-24.04"` + `ignore_changes` preserved; `web-1` untouched) | mapped |
| 5 | "[issue #13777 comment] `apps/web-platform/infra/cloud-init-registry.yml` and `apps/web-platform/infra/cloud-init-inngest.yml` were kept out of scope for #13771 ... and are deferred to Wave 3.1 (#13777)" | Phase 2 (`cloud-init-inngest.yml` in PR 1); PR 2 (`cloud-init-registry.yml` per CTO T1) | mapped |
| 6 | "[issue #13777 comment] `apps/web-platform/infra/git-data-container-probe.sh` static `-o KexAlgorithms=` ... should also be upgraded to prefer `mlkem768x25519-sha256` once the Ubuntu 26.04 LTS fleet upgrade lands." | Phase 2 (`git-data-container-probe.sh` + `git-data-cutover-access.test.sh`) | mapped |
| 7 | "[issue #13777] `scripts/encryption-posture-ledger.json` updated with verified `hybrid-mlkem` SSH evidence." | Post-Merge Rollout step 5 / PR 2 (deferred out of PR 1 per CTO T3 & ADR-343 §2 C1 — zero unmeasured promotions before live post-replace `jump-dial-probe.yml` proof) | descoped — justification: ADR-343 §2 C1 and CTO T3 forbid promoting `scripts/encryption-posture-ledger.json` to `hybrid-mlkem` before live post-replace wire measurement (`jump-dial-probe.yml`); PR 1 executes zero live host replaces so ledger promotion lands in PR 2 after live proof. |
| 8 | "[brief] requiring explicit per-command operator go-ahead for any host replace or prod write" | CTO T1 two-PR split (zero live host replaces on PR 1 merge, zero `zot-registry.tf`/`cloud-init-registry.yml` edits in PR 1) + Post-Merge Rollout authorization boundary | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1 Terraform `image = "ubuntu-26.04"` on `rung2-rehearsal`, `inngest-provision-rehearsal`, `bastion`, `git-data`, `inngest`, `grok-dogfood` | asks 1–2 | asked |
| Phase 1 `var.web_hosts` per-host `image` (`web-1` `"ubuntu-24.04"`, `web-2` `"ubuntu-26.04"`) + `server.tf` `each.value.image` | asks 2, 4 | asked |
| Phase 2 `01-hardening.conf` `mlkem768x25519-sha256` prepending (`bastion`, `git-data`, `web`, `inngest`, `grok-dogfood`) + `git-data-container-probe.sh` | asks 3, 5, 6 | asked |
| Phase 2 `bastion-cloud-init.yml` `ubuntu.sources` `resolute` & `cloud-init.yml` `docker.list` `resolute` | — | inferred — justification: mandatory OS-codename dependency (CTO T5); leaving `noble` on an `ubuntu-26.04` host installs Ubuntu 24.04 packages/Docker CE onto Ubuntu 26.04 and breaks `bastion-runcmd-rehearsal.test.sh` apt checks. |
| Phase 2 `bastion-lint.py` (`HARDENING_TEXT`), `bastion-hostkey-proof.sh` (`bastion_kex_proof` ML-KEM tightening), `bastion-hostkey-proof.test.sh`, `cloud-init-user-data-size.test.ts` | asks 3, 5 | inferred — justification: enforcement-contract lockstep (CTO T2); `bastion-lint.py` and `cloud-init-user-data-size.test.ts` reject `mlkem768x25519-sha256` on `main` today, so updating them is required for CI green and regression prevention. |
| Phase 3 `UBUNTU_BASE` bump (`ubuntu:26.04@sha256:...`) across `git-data-runcmd-rehearsal.test.sh`, its 8 readers (`bastion-runcmd-rehearsal.test.sh`, `apt-bounded.test.sh`, `cloud-init-inngest-provision-unit.test.sh`, `git-data-cutover-access.test.sh`, `git-data-ownership.test.sh`, `htpasswd-stdin.test.sh`, `inngest.test.sh`, `.github/workflows/rule-audit.yml`), `lib/apt-bounded.sh`, and `git-data-birth-fs-fingerprint.txt` metadata | asks 1, 3 | inferred — justification: hard CI runtime dependency (CTO T4); `ubuntu:24.04` (`OpenSSH_9.6p1`) exits 255 on `sshd -t` when `01-hardening.conf` contains `mlkem768x25519-sha256`, and all 8 consumers read `UBUNTU_BASE` via anchored `ubuntu:24\.04` regexes. |
| Phase 1 `git-data-rung2-rehearsal.test.sh` Guard 3 (`git-data.tf` vs `rung2-rehearsal/rehearsal.tf` `image` parity) | asks 1, 2 | inferred — justification: safety guard (CTO T4); `git_data_rung2_rehearsal_gate` hashes templates/payloads but not `image`, so parity testing closes silent cross-OS rehearsal drift. |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `plugins/soleur`, `.github`
- Planned files: 30 | Estimated changed lines: ~380
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — **PR 1** (this branch: 30 files — rehearsal roots + 5 non-auto-replacing cattle host definitions/templates + atomic `UBUNTU_BASE` 26.04 container harness + ML-KEM KEX guards, zero prod replaces on merge) / **PR 2** (`zot-registry.tf` + `cloud-init-registry.yml` + `cloud-init-user-data-size.test.ts` final 6-template sweep + `scripts/encryption-posture-ledger.json` `hybrid-mlkem` promotion, merged only after live rehearsals + cattle replaces + explicit go-ahead for `registry-host-replace-dispatch.yml`). PR 1's 30-file count exceeds 25 solely because bumping `UBUNTU_BASE` from `24.04` to `26.04` is atomic across its 8 regex-pinned readers and cannot be split from `01-hardening.conf` `mlkem768x25519-sha256` (which fails `24.04` `sshd -t` with rc=255).

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Rehearsal roots on `ubuntu-26.04`):** `apps/web-platform/infra/rung2-rehearsal/rehearsal.tf` and `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` both pin `image = "ubuntu-26.04"`, and Guard 3 in `apps/web-platform/infra/git-data-rung2-rehearsal.test.sh` enforces identical `image` literals between `git-data.tf` and `rung2-rehearsal/rehearsal.tf` (with all 4 mutation rows passing).
- [ ] **AC-2 (5 non-auto-replacing cattle hosts on `ubuntu-26.04`; `web-1` pinned `ubuntu-24.04`):** `bastion.tf`, `git-data.tf`, `inngest-host.tf`, and `grok-dogfood.tf` pin `image = "ubuntu-26.04"`; `variables.tf` adds `image = optional(string, "ubuntu-26.04")` to `var.web_hosts` with `"web-1"` pinned `"ubuntu-24.04"` and `"web-2"` pinned `"ubuntu-26.04"`, and `server.tf` uses `image = each.value.image` while retaining `ignore_changes = [user_data, ssh_keys, image, placement_group_id]`.
- [ ] **AC-3 (Registry untouched in PR 1):** `git diff origin/main -- apps/web-platform/infra/zot-registry.tf apps/web-platform/infra/cloud-init-registry.yml` is empty (zero risk of ungated `registry-host-replace-dispatch.yml` auto-replace on PR 1 merge).
- [ ] **AC-4 (ML-KEM-first `01-hardening.conf` across all 5 PR-1 templates):** `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `cloud-init-inngest.yml`, and `cloud-init-grok-dogfood.yml` each write `/etc/ssh/sshd_config.d/01-hardening.conf` with `KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521`; `bastion-lint.py` (`HARDENING_TEXT`) matches verbatim; `git-data-container-probe.sh` prepends `mlkem768x25519-sha256,`.
- [ ] **AC-5 (`resolute` apt codenames):** `bastion-cloud-init.yml` (`ubuntu.sources`) and `cloud-init.yml` (`docker.list`) pin `resolute`, and `lib/apt-bounded.sh` pins `resolute` cleanly (no `noble` apt repo references remaining in those three files).
- [ ] **AC-6 (`bastion_kex_proof` ML-KEM floor):** `apps/web-platform/infra/bastion-hostkey-proof.sh` (`bastion_kex_proof`) accepts `mlkem768x25519-sha256` as first KEX token and rejects `sntrup761*`-first with exit `1` and stdout `kex_not_pq` (proven by `bastion-hostkey-proof.test.sh`).
- [ ] **AC-7 (`ubuntu:26.04` container rehearsal harness):** `UBUNTU_BASE` in `git-data-runcmd-rehearsal.test.sh` is pinned to `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`; all 8 consumers (`bastion-runcmd-rehearsal.test.sh`, `apt-bounded.test.sh`, `cloud-init-inngest-provision-unit.test.sh`, `git-data-cutover-access.test.sh`, `git-data-ownership.test.sh`, `htpasswd-stdin.test.sh`, `inngest.test.sh`, `.github/workflows/rule-audit.yml`) read the 26.04 pin cleanly; `git-data-runcmd-rehearsal.test.sh` S1 (`sshd -t`/`-T` + ext4 R1) and `bastion-runcmd-rehearsal.test.sh` (live loopback `mlkem768x25519-sha256` negotiation) pass green.

### Non-Functional Requirements

- [ ] **NFR-1 (Hetzner 32,768 B `user_data` cap):** `inngest-userdata-budget.sh`, `git-data-userdata-budget.sh --min-headroom 512`, `bastion.test.sh` budget line, and `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` all pass green.
- [ ] **NFR-2 (Zero premature ledger claims & zero public PQC claims):** `git diff origin/main -- scripts/encryption-posture-ledger.json docs/legal/ plugins/soleur/docs/pages/legal/` is empty and `python3 scripts/lint-encryption-posture.py --repo-sweep` exits `0`.
- [ ] **NFR-3 (NFR register assessment):** Assessed against `knowledge-base/engineering/architecture/nfr-register.md` — NFR-001/002/003 observability preserved via existing Better Stack/Sentry/CI rehearsal surfaces; zero new unmonitored containers or links introduced; GDPR Art. 32 cryptographic floor strengthened without altering EU residency (`hel1`/`fsn1`/`nbg1`).

### Quality Gates

- [ ] **QG-1:** `bash -n` passes on all edited shell scripts and `python3 -m py_compile apps/web-platform/infra/lib/bastion-lint.py` exits `0`.
- [ ] **QG-2:** `soleur:gdpr-gate` runs at `soleur:work` Phase 2 exit (`brand_survival_threshold: single-user incident`).
- [ ] **QG-3:** All affected test suites pass locally and CI's required `test` + `infra-validation.yml` checks pass green on the pushed head, with `soleur:review` (including `soleur:engineering:review:user-impact-reviewer`) completed and all findings resolved before merge.

## Domain Review

**Domains relevant:** Engineering (CTO), Operations (COO), Legal (CLO), Product (CPO — required by `brand_survival_threshold: single-user incident`).

### Engineering (CTO)

**Status:** reviewed (binding rulings T1–T5 recorded above and in `decision-challenges.md`)
**Assessment:** Ruled on all 5 technical forks: two-PR split isolating `registry-host-replace-dispatch.yml` (T1), canonical `mlkem768x25519-sha256`-first KEX + `grok-dogfood` hardening + `bastion_kex_proof` tightening (T2), ADR-343 C1 live-measurement gating before ledger promotion (T3), atomic `UBUNTU_BASE` 26.04 bump + clean `resolute` pin in `apt-bounded.sh` + rung-2 `image` parity guard (T4), and literal `resolute` apt pins + drained `web-2` `bwrap`/Docker 29.x verification (T5).

### Operations (COO)

**Status:** reviewed
**Assessment:** Live SKU stock volatility (`cpx12`/`cpx22`) has no Hetzner reservation between destroy and create — run fresh `stock-preflight-gate.sh` immediately before every replace. Rehearsal spend is < €0.10 total for both throwaway `cpx22` runs (< €1.50 worst-case orphan cap) and €0 on PR 1 merge. Sequence replaces lowest-blast-radius first (`rehearsals` → `web-2` → `bastion` → `inngest` → `git-data` → PR 2 `registry`), avoiding 06:00/18:00 UTC drift cron windows and never overlapping `registry` with `web-2`/`inngest`. Verify `registry-host-replace-dispatch.yml` prints `deliver=false` on PR 1 merge (`variables.tf` path wake).

### Legal (CLO + `soleur:gdpr-gate`)

**Status:** reviewed
**Assessment:** Advisory `soleur:gdpr-gate` found **0 regulated-data path matches** and **0 findings** across GDPR-Art-6, Art-5e, Art-17, Chapter-V, and Art-9. Zero public PQC claims (`disclosed_as: "not-publicly-claimed"` preserved across all legal/marketing/docs surfaces per ADR-343 C1–C6). EU residency unchanged (`nbg1`/`fsn1`/`hel1` validation preserved). Strictly positive GDPR Art. 32 security-of-processing upgrade.

### Product (CPO Sign-Off)

**Status:** reviewed — **CONDITIONAL APPROVE** (`requires_cpo_signoff: true`)
**Assessment:** Zero UI files touched (Product/UX Gate tier: **NONE** — no `.pen` wireframe required). Approved subject to 4 conditions, all incorporated into this plan: (1) mechanically pin `web-1` to `"ubuntu-24.04"` in `var.web_hosts` (Phase 1); (2) live `rung2-rehearsal` and `inngest-provision-rehearsal` pass on `ubuntu-26.04` before any production host replace or PR 2 merge; (3) singleton replaces run sequentially in bounded off-peak windows with explicit per-command authorization and zero concurrent `registry` + `{web-2, inngest}` overlap; (4) zero public PQC claims in PR 1 or PR 2.

## Test Scenarios

### Unit Tests (`unit`)

- **U1 (`unit` — `cloud-init-user-data-size.test.ts` Guard 1):** Given all 5 PR-1 cloud-init templates (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `cloud-init-inngest.yml`, `cloud-init-grok-dogfood.yml`), when `checkHardeningKexContract()` runs, then all 5 pass with `mlkem768x25519-sha256` first, `sntrup761x25519-sha512@openssh.com` second, and `curve25519-sha256` fallback; and all 5 mutation rows (empty array, reordered/removed KEX on a second member, stripped `curve25519-sha256`, comment-only/duplicate/`00-*.conf` shadow, plus non-canonical valid subset) produce expected RED/PASS verdicts.
- **U2 (`unit` — `bastion-hostkey-proof.test.sh` Guard 2):** Given `sshd -T` output with `kexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256`, when `bastion_kex_proof` runs, then it exits `0` printing `ok`; when `sntrup761x25519-sha512@openssh.com` is first, duplicate `kexalgorithms` lines appear, or prefix-spoofed tokens appear, it exits `1` printing `kex_not_pq`.
- **U3 (`unit` — `git-data-rung2-rehearsal.test.sh` Guard 3):** Given `git-data.tf` and `rung2-rehearsal/rehearsal.tf` both declaring `image = "ubuntu-26.04"`, when the image-parity check runs, then it passes; when one drifts to `"ubuntu-24.04"`, carries only a commented `# image =`, or has an empty block, it fails RED; when both declare `"ubuntu-28.04"`, it passes (non-canonical must-PASS).
- **U4 (`unit` — `apt-bounded.test.sh`):** Given `ID=ubuntu` + `VERSION_CODENAME=resolute` on `x86_64` with `APT_CONFIG` unset, when `_gd_apt_write_sources` and `gd_apt_install_bounded` run, then `ubuntu.sources` carries `Suites: resolute resolute-updates resolute-backports resolute-security` and warm-skip key reads `__default__:ubuntu:resolute:x86_64`; non-resolute (`noble`, Debian `bookworm`, `aarch64`, missing `os-release`) suppresses the `sourcelist` override cleanly.
- **U5 (`unit` — `bastion.test.sh` & `web-hosts-generic.test.sh`):** Given updated `bastion-cloud-init.yml`, `bastion-lint.py`, `variables.tf`, and `server.tf`, when `bastion.test.sh` and `web-hosts-generic.test.sh` run, then `HARDENING_TEXT`, `derived_jump`, `web-1` `"ubuntu-24.04"` pin, and `web-2` `"ubuntu-26.04"` pin all pass with zero regressions.
- **U6 (`unit` — `git-data-cutover-access.test.sh`):** Given updated `git-data-container-probe.sh`, when the probe argv assertion runs, then `-o KexAlgorithms=mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org` is emitted.

### Integration & Container Rehearsal Tests (`integration` / `e2e`)

- **I1 (`integration` — `inngest-userdata-budget.sh` & `git-data-userdata-budget.sh`):** When Terraform renders `cloud-init-inngest.yml` and `cloud-init-git-data.yml` through `base64gzip()`, both stored payloads stay strictly under Hetzner's 32,768 B cap and above required headroom floors (`inngest` <= 32,384 B; `git-data` >= 512 B headroom).
- **E1 (`e2e` — `git-data-runcmd-rehearsal.test.sh`, `pyramid-justified: real OpenSSH 10.2p1 sshd -t/-T and e2fsprogs 1.47.2 ext4 feature classification in pinned ubuntu:26.04 container`):** Given `UBUNTU_BASE='ubuntu:26.04@sha256:a8417def...'`, when S1 and R1 run, then `git-data` and `web` `01-hardening.conf` pass real `OpenSSH_10.2p1` `sshd -t`/`-T` reporting `mlkem768x25519-sha256,...` and R1 classifies all `mke2fs 1.47.2` ext4 features as `in-tree`.
- **E2 (`e2e` — `bastion-runcmd-rehearsal.test.sh`, `pyramid-justified: real cloud-init + systemd + nftables + OpenSSH 10.2p1 loopback KEX negotiation in pinned ubuntu:26.04 container`):** Given `UBUNTU_BASE='ubuntu:26.04@sha256:a8417def...'`, when B1 and JF KEX run, then default OpenSSH client negotiates `kex=mlkem768x25519-sha256` with `auth >= 1`, and classical-only client (`-o KexAlgorithms=curve25519-sha256`) negotiates `kex=curve25519-sha256` with `auth >= 1` (proving Terraform Go SSH fallback).

## Research Insights

- **Live Ubuntu 26.04.1 LTS Container Measurements (2026-12-23):**
  - Manifest-list digest: `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd` (`MediaType: application/vnd.oci.image.index.v1+json`, `amd64` + `arm64/v8`, `VERSION_CODENAME=resolute`).
  - `OpenSSH_10.2p1 Ubuntu-2ubuntu3.8, OpenSSL 3.5.5 27 Jan 2026`; `/usr/lib/systemd/system/sshd.service -> ssh.service` symlink present.
  - `nftables 1.1.6-1`, `bubblewrap 0.11.1-1ubuntu0.3`, `docker.io 29.1.3-0ubuntu4.1`, `cryptsetup 2:2.8.4-1ubuntu4`, `stunnel4 3:5.77-1`, `e2fsprogs 1.47.2-3ubuntu4` (`mke2fs 1.47.2`).
  - `AppArmor parser version 5.0.2`: `apparmor_parser -Q apps/web-platform/infra/apparmor-soleur-bwrap.profile` exited `0` (`APPARMOR_PARSE_OK`).
  - `visudo -cf apps/web-platform/infra/deploy-inngest-bootstrap.sudoers` exited `0` (`VISUDO_OK`); note Hetzner cloud images may ship `sudo-rs`, so live `web-2`/`inngest`/`git-data` rehearsals also confirm sudoers execution on the live cloud image.
  - `curl -fsSI https://download.docker.com/linux/ubuntu/dists/resolute/Release` returned `HTTP/2 200`.
- **Byte-Budget Watchpoints:**
  - `cloud-init-inngest.yml` is the tightest template (`31,868 B` stored vs `32,768 B` cap, `900 B` headroom, hard CI floor `384 B`); keep zero inline comments on the added `KexAlgorithms` line and measure immediately with `inngest-userdata-budget.sh`.
  - `bastion-cloud-init.yml` (`31,412`–`31,528 B` stored vs `31,800 B` model budget) and `cloud-init.yml` (`25,660 B` CI vs `25,900 B` sub-cap tripwire) have ~240–388 B of headroom; place all rationale comments in `.tf` files, never inside cloud-init templates.
- **Applicable Institutional Learnings:**
  - `knowledge-base/project/learnings/2026-12-11-ubuntu-2404-openssh-96p1-hybrid-pq-kex-and-debug1-auth-matching.md` — OpenSSH `DEBUG1` auth line (`Authenticated to ... using "publickey".`) and real-container `sshd -t`/`-T` verification.
  - `knowledge-base/project/learnings/bug-fixes/2026-07-13-warm-standby-cross-dc-and-replace-capacity-footgun.md` — unreserved Hetzner SKU stock race between destroy and create.
  - `knowledge-base/project/learnings/test-failures/2026-10-06-which-files-feed-user-data-with-no-ignore-changes-decides-whether-a-mechanical-edit-is-a-host-replace.md` — why `zot-registry.tf` / `cloud-init-registry.yml` must be isolated from PR 1.
- **Sharp Edges:**
  - A plan whose `## User-Brand Impact` section is empty, placeholder-only, or omits the threshold fails `deepen-plan` Phase 4.6.
  - Editing `apps/web-platform/infra/variables.tf` wakes `.github/workflows/registry-host-replace-dispatch.yml` on merge to `main`; confirm `deliver=false` post-merge because `registry_server_type`, `registry_location`, and `registry_volume_size` are unchanged.
  - Never use auto-close keywords targeting `#13777` in PR 1's title or body (`wg-use-closes-n-in-pr-body-not-title-to`) — use `Ref #13777` until live rehearsals, cattle replaces, and PR 2 ledger promotion complete.
  - `apps/web-platform/scripts/lint-fixture-content.mjs` scans `knowledge-base/project/learnings/**/*.md` (via `lefthook.yml` and `secret-scan.yml`) and flags vendor-suffixed KEX names (`@openssh.com`, `@libssh.org`) as real-looking emails — if capturing a post-merge learning under `knowledge-base/project/learnings/`, describe the vendor suffix in prose rather than writing raw `@openssh.com` / `@libssh.org` literals.

## References

- Issue: `#13777` (Parent Epic: `#13780`, Wave 3.1)
- Related issues & PRs: `#12615` (Ubuntu 26.04 LTS evaluation risks), `#13769` / PR `#14484` (Wave 1.2 Node 24 / Trixie), `#13771` / PR `#13965` / PR `#14583` (Wave 1.4 hybrid-PQ SSH KEX), `#8620`, `#10136`, `#12867`, `#13778`
- Architecture Decision: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`
- Decision Challenges: `knowledge-base/project/specs/feat-one-shot-13777-ubuntu-2604-pqc-kex/decision-challenges.md`
- Tasks: `knowledge-base/project/specs/feat-one-shot-13777-ubuntu-2604-pqc-kex/tasks.md`
