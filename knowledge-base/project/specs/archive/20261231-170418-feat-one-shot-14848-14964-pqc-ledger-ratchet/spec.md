---
lane: single-domain
date: 2026-12-31
branch: feat-one-shot-14848-14964-pqc-ledger-ratchet
issue: 14848
related_issues: [14964, 13780, 14081, 14967]
---

# Feature: PQC Encryption-Posture Ledger Ratchet and 2026-12-31 Cloudflare TLS Re-evaluation

## Problem Statement

1. The live `2026-12-31` `scripts/probe-pqc-compliance.sh` run reported `verdict=upgrade` (`upgrades=3`) for `Stripe` (`tls://api.stripe.com:443`) and `Canonical` (`tls://archive.ubuntu.com:443`, `tls://security.ubuntu.com:443`), which now negotiate `X25519MLKEM768` while `scripts/encryption-posture-ledger.json` still expects `classical` (`#14848`).
2. Follow-up `#14964` requires re-evaluating Cloudflare edge `min_tls_version = "1.2"` and the Inngest `sdk_url` `classical-exception` rows (`connections[6]`, `connections[7]`, `providers[3]`). Live `2026-12-31` read-only Cloudflare GraphQL analytics show ongoing HTTP 200 TLSv1.2 traffic (`app.soleur.ai`, `soleur.ai`, `deploy.soleur.ai`), `ssl-mode = strict`, and unpinned Inngest v1.53.0 hop-1 client KEX while `#14081` holds `apps/web-platform/infra/**`.

## Goals

- Ratchet `providers[2]` (`Stripe`) and `providers[23]` (`Canonical`) endpoints and provider-level `expected_kex_group` to `"X25519MLKEM768"` in `scripts/encryption-posture-ledger.json` (`Closes #14848`).
- Record the `2026-12-31` read-only `#14964` re-evaluation on `connections[6]`, `connections[7]` (`expires_on: "2027-03-31"`, exact 90-day ADR-140 R3 cap), and `providers[3]` (`Cloudflare`, `retrieved_on: "2026-12-31"`, `verify_by: "2027-06-29"`, `notes`), keeping `#14964` OPEN (`Ref #14964`, `Ref #13780`).
- Keep `connections[18]` (`bastion -> Ubuntu apt mirrors`) at `vendor-blocked` under ADR-343 anti-overclaim.

## Non-Goals

- Any edit to `apps/web-platform/infra/**` (including `cloudflare-settings.tf` during the `#14081` production hold).
- Any edit to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/public-security-claim-ledger.md` (`#14967` C1 two-PR split).
- Closing `#14964` or discharging open `soleur:legal:clo` Cloudflare DPA checks (`Soleur Keyward`, `PA-42`).

## Functional Requirements

### FR1: Provider PQC Ratchet (`#14848`)

Update `providers[2]` (`Stripe`) and `providers[23]` (`Canonical`) `tls_endpoints[*].expected_kex_group` and top-level `expected_kex_group` to `"X25519MLKEM768"` and refresh their `notes` with `2026-12-31` measurement evidence while preserving `retrieved_on: "2026-12-09"` and `verify_by: "2027-06-07"` (CTO Ruling T3) and keeping `connections[18]` at `vendor-blocked` (CTO Ruling T2).

### FR2: Cloudflare TLS & Inngest `sdk_url` Re-evaluation (`#14964`)

Roll `connections[6]` and `connections[7]` `in_transit.pqc_exception.expires_on` to `"2027-03-31"`, append the `2026-12-31` read-only analytics + `ssl-mode = strict` + `#14081` hold evidence to `pqc_evidence`, and update `providers[3]` (`Cloudflare`) `retrieved_on` (`"2026-12-31"`), `verify_by` (`"2027-06-29"`), and `notes` (scoped to `#14964` TLS/PQC only; CTO Ruling T1).

## Technical Requirements

### TR1: Ledger & Guard Compliance

Preserve 1-space JSON indentation in `scripts/encryption-posture-ledger.json`, preserve all `does_not_defend` / `disclosed_as` / `enforced_at` / `tls` / `cert_verification` invariants checked by `scripts/lint-encryption-posture.py`, `scripts/pqc-public-claim-guard.test.sh`, `apps/web-platform/test/seo-config-rules.test.ts`, `apps/web-platform/infra/inngest-replace-preflight.test.sh`, and `apps/web-platform/infra/web-hosts-generic.test.sh` (`IP_CEIL=292`).
