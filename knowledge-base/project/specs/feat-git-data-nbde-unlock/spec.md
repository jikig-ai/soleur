---
title: git-data off-provider key release (keyward)
issue: 13620
branch: feat-git-data-nbde-unlock
lane: cross-domain
brand_survival_threshold: single-user incident
brainstorm: knowledge-base/project/brainstorms/2026-12-06-git-data-off-provider-key-release-brainstorm.md
---

# Spec: git-data off-provider key release

## Problem Statement

The git-data LUKS key is reachable from four places:

- a Doppler token that never expires and reads all of `prd`, baked into `user_data`, which Hetzner stores and serves back to the host;
- `/etc/default/git-data-doppler` on the root disk;
- `random_password.git_data_luks` in Terraform state on R2;
- Doppler itself.

So Hetzner, or a legal order served on it, or a reader of the state, or a Doppler compromise can unlock every customer repository without touching the running host.

## Goals

- G1: No credential that unlocks the volume on its own remains on the host disk, in `user_data`, in Terraform state, or in Doppler.
- G2: The host still unlocks unattended on every reboot.
- G3: Every key release is visible (alert) and can be stopped (kill switch).
- G4: Unlocking needs a second provider (Cloudflare) in addition to Hetzner.
- G5: An offline recovery path exists, so losing keyward does not lose the data.

## Non-Goals

- Protecting a running host from root on that host or from hypervisor RAM access.
- Encrypting the root disk (#8620) and the web-host working copies (#13365).
- Per-tenant app-layer encryption.
- Tang/clevis, in any topology.

## Functional Requirements

- FR1: keyward (a Cloudflare Worker with a Durable Object) holds a KEK generated inside the Durable Object and never exported, and derives the volume passphrase on an authenticated request.
- FR2: A request is authenticated by a host Ed25519 signature, the server ID, the source IP, and a one-time credential. The credential rotates on every release, and the previous one stays valid until the host confirms the new one.
- FR3: Every release emits a Better Stack row and a Sentry page. Releases are rate-limited. An operator kill switch refuses all releases.
- FR4: The reopen unit tries keyward first, falls back to Doppler only in phase 1, and emits `unlock_path=keyward|doppler`.
- FR5: Enrollment uses a single-use token that expires within minutes, delivered through `user_data`.
- FR6: An offline recovery keyslot is held by the operator, and a read-back confirms it opens the volume before phase 2.
- FR7: Phase 2 removes the Doppler keyslot, the `GIT_DATA_LUKS_KEY` secret and `random_password.git_data_luks` from state.
- FR8: Phase 3 runs an online LUKS2 re-encrypt after a verified backup.

## Technical Requirements

- TR1: The KEK is never a Terraform variable or output, and never appears in state.
- TR2: The keyward Worker, Durable Object and route are Terraform-managed (`hr-all-infrastructure-provisioning-servers`).
- TR3: The git-data replacement goes through the rung-2 gate, because `user_data` is ForceNew.
- TR4: Every failure path is visible in Sentry or Better Stack without SSH (`hr-observability-as-plan-quality-gate`).
- TR5: ADR: "Off-provider authenticated key release for git-data LUKS". It records the rejection of tang+clevis and the residual of a live clone racing the real host.
- TR6: Update the legal register and privacy text per volume, without overclaiming (CLO).

## Production Acts (each needs the operator's typed go)

1. Deploy the keyward Worker and Durable Object.
2. Replace the git-data host through rung-2.
3. Reboot to verify, then confirm `unlock_path=keyward` in telemetry.
4. Phase 2 key destruction (`Operator-authorizes:`).
5. Phase 3 re-encrypt.
