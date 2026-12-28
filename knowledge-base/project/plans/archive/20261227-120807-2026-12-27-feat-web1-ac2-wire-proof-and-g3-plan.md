---
title: "feat(infra): add AC2 Layer 1 loopback hcloud provider wire-proof harness and discharge Gate G3 (Ref #14081)"
type: feat
date: 2026-12-27
slug: feat-web1-ac2-wire-proof-and-g3
branch: feat-one-shot-14081-ac2-wire-proof-and-g3
issue: 14081
refs: [14081, 14797, 14743, 14792]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

# Add AC2 Layer 1 Loopback `hcloud` Provider Wire-Proof Harness & Discharge Gate G3 (Ref #14081)

## Overview

Per binding CTO Technical Rulings Items 1–3 (`2026-12-27`), this strictly non-mutating PR-1 advances Epic `#14081` (`Ref #14081` — **NEVER `Closes #14081`**) while preserving the active production and cloud mutation HOLD (zero edits under `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, or `tests/scripts/lib/apply-refusals.sh`, so zero `apply-web-platform-infra.yml` push runs fire on merge):

1. **AC2 Layer 1 deterministic loopback `HCLOUD_ENDPOINT` wire-capture proof (`scripts/web1-ac2-hcloud-wire-proof.py` + `tests/scripts/test-web1-ac2-wire-proof.sh`):** Extracts the exact `registry.terraform.io/hetznercloud/hcloud` `v1.63.0` version and lockfile hashes from `apps/web-platform/infra/.terraform.lock.hcl`, cryptographically initializes that exact provider binary via `terraform init -input=false -lockfile=readonly`, and executes four synthetic loopback `127.0.0.1` `HCLOUD_ENDPOINT` wire-capture scenarios (`automount = false`, negative mutant `automount = true`, omitted `automount` baseline, and Phase F attachment `destroy`), proving the exact wire payload bytes emitted by pinned `v1.63.0` (`POST /v1/volumes/<id>/actions/attach` with `{"server":<id>}` and `"automount"` omitted when `automount = false`, vs `{"server":<id>,"automount":true}` when `automount = true`, and `POST /v1/volumes/<id>/actions/detach` with zero volume deletion on `destroy`).
2. **Gate G3 diagnosis & discharge (`knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` + follow-up `#14797`):** Documents the verified read-only Better Stack ClickHouse + Doppler root cause of `soleur-web-platform` `fetch_rc=93` (2026-12-25 `06:55:52Z` simultaneous `systemd-resolved` + `soleur-webhook-tls.service` daemon restart during automated OS upgrades → unretried `_doppler_get` failed on `127.0.0.53:53` → `die 93` preserved valid tmpfs cert and latched `fetch.rc=93` on both web hosts until `web-2` rebuilt cleanly on 2026-12-26 with the same single `webhook-tls-web-read` token), records CTO discharge of Gate G3, links `#14797` for post-HOLD hardening, and records CTO two-layer AC2 proof + PR-1/PR-2 Gate G4 sequencing.

## Technical Approach

- **Zero production or cloud mutation:** All Terraform runs point exclusively at `http://127.0.0.1:<ephemeral_port>/v1` with synthetic IDs (`900001`, `900002`) and a synthetic 64-hex placeholder token (`0000...`). Zero literal production Hetzner numeric server/volume IDs, zero real tokens, zero PII.
- **Anti-vacuity & fail-closed grading:** `scripts/web1-ac2-hcloud-wire-proof.py` exposes both live loopback capture (`--output-json`) and standalone `--grade-report <path>` verification so `tests/scripts/test-web1-ac2-wire-proof.sh` exercises both real pinned `v1.63.0` Terraform wire capture and mutated-report fail-closed refusal cases.
- **CI suite registration:** Register `tests/scripts/web1-ac2-wire-proof` in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.

## User-Brand Impact

- **Worst the target user experiences if this fails (silently or loudly):** If a future provider bump or lockfile drift silently caused `hcloud_volume_attachment` to send `"automount": true` during web-1 replacement, Hetzner's automount path could attempt to mount or modify `/etc/fstab` against the sole-copy LUKS volume. Fail-closed loopback wire capture + lockfile-hash verification prevents silent wire-contract drift before any live replacement is ever authorized; zero runtime/prod surface is touched in this PR.

## Observability

- **liveness_signal:** `soleur.ac2_provider_wire_proof.v1` JSON report (`verdict: "PASS"|"FAIL"`, `provider_version`, `provider_binary_sha256`, per-scenario wire captures) emitted by `scripts/web1-ac2-hcloud-wire-proof.py` and gated by `tests/scripts/test-web1-ac2-wire-proof.sh` in CI `test-scripts`.
- **credentials_required:** None (offline loopback `127.0.0.1` + public `registry.terraform.io` provider fetch/cache only; zero Doppler/Hetzner/Cloudflare/GitHub secrets).
- **discoverability_test:**
  - `command`: `bash tests/scripts/test-web1-ac2-wire-proof.sh`
  - `expected`: `test-web1-ac2-wire-proof: PASS` with exit code `0` and `verdict=PASS` on pinned `v1.63.0` wire capture.
- **failure_modes:**
  - Provider lockfile pin drifts or binary hash mismatches → `terraform init -input=false -lockfile=readonly` exits non-zero, surfaced by CI `test-scripts` (`tests/scripts/web1-ac2-wire-proof`).
  - Provider emits `"automount": true` for `automount = false` or fails to emit `"automount": true` for the negative mutant → `grade_wire_proof()` fails closed with non-zero exit in CI `test-scripts`.
  - Attachment `destroy` triggers volume `DELETE` instead of `POST /actions/detach` → `grade_wire_proof()` fails closed in CI `test-scripts`.
  - Runbook regression (human-run SSH/Terraform step or literal production ID leak) → `lint-infra-no-human-steps.py` + `tests/scripts/test-web1-ac2-wire-proof.sh` fail closed in CI.

## Guard Contract

### Guard 1 — Lockfile-pinned loopback wire-capture proof and anti-vacuity refusal

**Property.** `scripts/web1-ac2-hcloud-wire-proof.py` cryptographically verifies the exact `registry.terraform.io/hetznercloud/hcloud` provider block from `apps/web-platform/infra/.terraform.lock.hcl` (`-lockfile=readonly`), binds strictly to `127.0.0.1`, proves `automount = false` omits `"automount"` on wire while `automount = true` sends `"automount": true`, proves attachment `destroy` emits `POST /actions/detach` with zero volume deletes, redacts `Authorization`, and fails closed in `--grade-report` on every defect class.

**Assembly.** `scripts/web1-ac2-hcloud-wire-proof.py`, `tests/scripts/test-web1-ac2-wire-proof.sh`, `apps/web-platform/infra/.terraform.lock.hcl`, `apps/web-platform/infra/workspaces-luks.tf`, `tests/scripts/lib/web-host-replace-gate.sh`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`.

**Threat model.** accidental drift (provider version bump, lockfile mismatch, SDKv2 `automount` serialization regression, vacuous report grader, or accidental token/prod-ID leak in captured wire reports). Residual accepted: live Hetzner server-side handling of omitted `"automount"` is outside loopback scope and separately gated by AC2 Layer 2 disposable rehearsal under G5.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| `m1-automount-true-on-false`: inject `"automount": true` into `phase_r_automount_false.attach_body` | RED (`--grade-report` exits non-zero) |
| `m2-missing-mutant-automount-true`: drop `"automount": true` from `negative_mutant_automount_true.attach_body` | RED (`--grade-report` exits non-zero) |
| `m4-destroy-volume-delete`: set `phase_f_attachment_destroy.volume_delete_count = 1` | RED (`--grade-report` exits non-zero) |
| `m7-non-loopback-endpoint` / `m9-bearer-leak-in-report`: non-loopback `endpoint_host` or `Authorization` header leak | RED (`--grade-report` exits non-zero) |

## Acceptance Criteria

- [ ] **AC1:** `scripts/web1-ac2-hcloud-wire-proof.py` runs end-to-end against lockfile-pinned `hetznercloud/hcloud` `v1.63.0` on loopback `127.0.0.1`, proving all 4 wire scenarios (`automount = false`, negative mutant `automount = true`, omitted baseline, Phase F `destroy`) and emitting `soleur.ac2_provider_wire_proof.v1` with `verdict: "PASS"`.
- [ ] **AC2:** `tests/scripts/test-web1-ac2-wire-proof.sh` passes end-to-end plus all fail-closed mutant/hygiene assertions and is registered in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.
- [ ] **AC3:** `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` records CTO G3 discharge (`#14797`), CTO G1 two-layer AC2 split (Layer 1 verified, Layer 2 HOLD pending G5), and CTO G4 PR-1/PR-2 split with zero literal production IDs, PII, tokens, or SSH/manual-Terraform steps.
- [ ] **AC4:** Zero edits touch `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, or `tests/scripts/lib/apply-refusals.sh`.

## Test Scenarios

- **TS1 (Live pinned `v1.63.0` loopback capture):** Run `python3 scripts/web1-ac2-hcloud-wire-proof.py --output-json <tmp>` and assert exit `0`, `verdict == "PASS"`, `provider_version == "1.63.0"`, `phase_r_automount_false` wire body `{"server": 900002}` (`automount` absent), `negative_mutant_automount_true` wire body `{"server": 900002, "automount": true}`, `baseline_automount_omitted` wire body `{"server": 900002}`, `phase_f_attachment_destroy` 1 detach & 0 volume deletes.
- **TS2 (Fail-closed report grading mutants):** Mutate the generated JSON report across 8+ defect classes (automount=true on false scenario, missing automount=true on mutant, missing lockfile hash, mismatched provider version, volume DELETE in destroy scenario, non-loopback endpoint, Authorization header leak, literal prod ID leak) and assert `--grade-report` exits non-zero on every mutant.
- **TS3 (Repo contract & lint parity):** Run `lint-trap-tempfile-ownership.py`, `lint-infra-no-human-steps.py`, `lint-guard-contract.py`, `technical-ruling-gate.sh --branch`, and `web-hosts-generic.test.sh` / affected tests.
