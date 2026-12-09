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

- FR1: keyward (a Cloudflare Worker with a Durable Object) holds a KEK generated inside the Durable Object, never a Terraform input or output, and derives the volume passphrase on an authenticated request. *Amended 2026-12-06 (CTO D1):* any credential that can deploy code to the keyward script can read the KEK, so deploy custody equals KEK custody; the deploy is attended from the operator machine only.
- FR2: A request is authenticated by a host Ed25519 signature, a gap-tolerant strictly increasing counter (an exact replay of the last accepted request returns the cached response), and (prd) the source IPv4 of a stable primary IP carried in the signed enrollment window. *Amended 2026-12-06 (CTO D4, C1, C2):* the server ID, timestamp and rotating credential are dropped; Hetzner alone (root disk plus IP routing) can obtain one release, which is detected and paged, not prevented.
- FR3: Every release emits a paged Sentry event. A lower counter or a valid signature from the wrong IP is refused and paged as clone evidence. An operator-signed global lock (laptop key or a lock-only phone key) refuses all releases; only the laptop key re-arms. *Amended 2026-12-06 (CTO C1, C3, C5):* no rate limit, no automatic self-lock, no Better Stack sink from the Worker.
- FR4: The reopen unit tries keyward first, falls back to Doppler only in phase 1, and emits `unlock_path=keyward|doppler`.
- FR5: Enrollment happens inside an operator-signed window (label, expiry of at most 30 min, replace/new_kek flags, nonce) opened right before the attended replace. *Amended 2026-12-06 (CTO D4):* no ticket rides in `user_data`, which Hetzner can read and which the reviewer-less replace job renders.
- FR6: An offline recovery keyslot R is generated on the host; age(R) and sha256(R) reach keyward before R is added to a keyslot; the operator decrypts it locally, checks the hash and acknowledges an offline copy (`keyward-admin ack-recovery`), after which keyward deletes the ciphertext. Break-glass is a one-shot replace carrying R, then a fresh bind and killing the exposed R slot. *Amended 2026-12-06 (CTO C3):* no Cloudflare-hosted escrow bucket and no recovery-import.
- FR7: Phase 2 removes the Doppler keyslot, the `GIT_DATA_LUKS_KEY` secret and `random_password.git_data_luks` from state.
- FR8: Phase 3 runs an online LUKS2 re-encrypt after a verified backup. *Amended 2026-12-06 (CTO D8):* deferred to #13633, blocked on #13350; promoted to required if the R2 state bucket kept old state versions.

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
<!-- lint-infra-ignore start: keyward custody design (ADR-341, CTO D2): these are threat-model properties and the attended-by-design deploy/unlock path, not operator runbook steps -->
4. Phase 2 key destruction (`Operator-authorizes:`).
<!-- lint-infra-ignore end -->
5. Phase 3 re-encrypt.
