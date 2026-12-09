---
feature: post-quantum-encryption
lane: cross-domain
brand_survival_threshold: single-user incident
epic: 13780
brainstorm: knowledge-base/project/brainstorms/2026-12-08-post-quantum-cryptography-brainstorm.md
---

# Feature: Post-Quantum Cryptography (PQC) Program

## Problem Statement

On December 2, 2026, the NSA/ONCD/CISA and major AI/cloud providers warned organizations to immediately accelerate post-quantum cryptography adoption following frontier AI lab cryptanalytic disclosures, with Cloudflare moving its corporate PQC deadline forward from 2029 to 2027.

While Soleur's symmetric at-rest encryption (BYOK AES-256-GCM, 5× LUKS2 AES-256-XTS volumes, R2/Supabase/Doppler AES-256) is already Grover-resistant, a full codebase CBOM (`origin/main` `350ec081bb`) and live Dec 8, 2026 TLS 1.3 probes identified three concrete gaps:
1. **Owned HNDL Surfaces:** `apps/web-platform/Dockerfile` runs `node:22-slim` (OpenSSL 3.0.x, no ML-KEM) and Debian Bookworm `openssh-client`; `cloudflare-settings.tf` omits `min_tls_version`/`tls_1_3`; `cloudflared` omits `--post-quantum`; Hetzner hosts run `ubuntu-24.04` (OpenSSH 9.6p1, OpenSSL 3.0.13) with no explicit hybrid `KexAlgorithms`; `apps/keyward` recovery escrow upgraded to `age1pq1...` hybrid ML-KEM-768+X25519 in merged PR `#13760` (with slice B PQ TLS & ML-DSA/keygen coupling remaining in `#13762`); CLA archival timestamps use FreeTSA RSA-4096/ECDSA-P384.
2. **Workflow & Soleur-User Plugin Gaps:** ADR-140's ledger (`scripts/encryption-posture-ledger.json`: 25 stores, 22 connections) and `lint-encryption-posture.py` check binary TLS/LUKS presence only; `preflight` Check 12 hardcodes Soleur-only scripts and fails on external user repos; `review` Semgrep rules, `verification-scaffold`, `launch-check`, `gdpr-gate`, `legal-audit`, `legal-generate`, and engineering/infra agents carry zero PQC defaults or over-claim guards.
3. **Provider Compliance Blind Spot:** No automated live TLS/SSH KEX probing or staleness-checked vendor PQC register exists across Soleur's 12+ Tier-1 and Tier-2 providers, and 5 vendor DPAs remain open/pending in `compliance-posture.md`.

## Goals

- Eliminate active Harvest-Now-Decrypt-Later (HNDL) asymmetric key-exchange and encapsulation exposures across Soleur's own components using NIST FIPS 203 hybrid PQC (`X25519MLKEM768`, `mlkem768x25519-sha256` / `sntrup761x25519`, `age1pq1...`) without breaking legacy clients or churning already-safe AES-256/SHA-256.
- Make hybrid PQC-by-default and crypto-agility the built-in standard across Soleur's workflows, skills, scripts, and agents — cleanly supporting both Soleur's own repo and external Soleur user repositories.
- Mechanically track PQC compliance across all Soleur external providers via weekly zero-secret live TLS/SSH KEX probing, monotonic ratchet alerting, and Art. 28(3) DPA / renewal integration.
- Prevent false/premature public PQC claims via a Layer A CI anti-overclaim guard and CLO-gated disclosures (`public-security-claim-ledger.md` C1–C6).

## Non-Goals

- **No symmetric-256 churn:** Do not replace working AES-256-GCM (BYOK), LUKS2 AES-256-XTS, or SHA-256/HKDF/HMAC-SHA256 primitives.
- **No pure-PQ breaking mandates:** Never strip classical TLS/SSH fallback while webhooks, browsers, or Terraform Go SSH still require it.
- **No duplication of existing open trackers:** Cross-link `#10136` (Zot private-net HTTP expiring `2027-01-31`), `#8620` (host root disks), `#6923` (Layer B at-rest reconcile), `#2612` (BYOK master-key envelope), `#7529`/`#7845`/`#7670` (vendor DPAs), and `#13762` (Keyward slice B PQ TLS & ML-DSA/keygen coupling following merged PR `#13760`).
- **No `web-1` host OS migration in this Epic:** `web-1` container upgrades via `#13769`; LUKS-pinned `web-1` host `sshd` stays on `sntrup761x25519` inside the CF Tunnel until retirement.
- **No new `AGENTS.md` rule and no new model-visible skill:** Domain-scoped per ADR-140 / `cq-agents-md-tier-gate`; `SKILL_DESCRIPTION_WORD_BUDGET` effective headroom is 1 word.
- **No public marketing campaign or `/security/` Trust page** in this Epic.

## Functional Requirements

### FR1: Governance, PQC Schema & Anti-Overclaim Gate (Wave 0 — `#13767`)
Author a PQC Architecture ADR extending ADR-140/ADR-141, extend `scripts/encryption-posture-ledger.schema.json` + `scripts/encryption-posture-ledger.json` with PQC fields (`pqc_kex`, `min_tls_version`, `symmetric_key_bits`, `asymmetric_primitives`, `providers`), and add a Layer A PQC anti-overclaim guard in `scripts/lint-encryption-posture.py`.

### FR2: Automated Provider & Endpoint PQC Compliance Tracker (Wave 1 — `#13768`)
Populate Tier-1 (12+) and Tier-2 providers in `scripts/encryption-posture-ledger.json` cross-linked with `compliance-posture.md` Vendor DPA status; ship a deterministic zero-secret weekly TLS/SSH KEX probe riding `.github/workflows/scheduled-terraform-drift.yml` with monotonic ratchet alerting (regression → `action-required`; upgrade → chore ratchet) and 60-day renewal intake gates in `ops-research`/`ops-provisioner`.

### FR3: Soleur Own Components HNDL Migration (Wave 1 — `#13769`–`#13772`; Wave 3 — `#13777`–`#13778`)
Upgrade `apps/web-platform/Dockerfile` to Node 24/26 LTS (OpenSSL 3.5+) + Trixie `openssh-client` with origin/proxy/exec TLS 1.3 ML-KEM telemetry (`#13769`); pin Cloudflare TLS 1.3 and enable `cloudflared --post-quantum` after UDP/7844 verify (`#13770`); enforce hybrid PQ SSH KEX Stage 1 (`#13771`); pin LUKS2 AES-256-XTS explicitly, version BYOK envelopes, and verify Keyward `age1pq1...` (merged in PR `#13760`) alongside `#13762` (`#13772`); upgrade cattle hosts to Ubuntu 26.04 LTS + `mlkem768x25519-sha256` (`#13777`) and Inngest `stunnel4` to TLS 1.3 `X25519MLKEM768` (`#13778`).

### FR4: Soleur Plugin Workflows, Skills, Agents & User Guardrails (Wave 2 — `#13773`–`#13776`)
Upgrade `plan`, `deepen-plan`, `preflight` (including a portable `${CLAUDE_PLUGIN_ROOT}` validator for external user repos), `review` (Semgrep PQC rules), `launch-check`, `deploy`, and `incident/scripts/redact-engine.py` (`#13773`); embed hybrid PQC defaults & anti-symmetric-churn rules in engineering/infra agents (`#13774`); add a portable, bite-proofed `pqc-crypto-lint` guard to `verification-scaffold` (`#13775`); add a `soleur-authored` `crypto-pqc.md` layer to `gdpr-gate` (preserving `NOTICE` pins) plus PQC over-claim guardrails to `legal-audit` and `legal-generate` (`#13776`).

### FR5: Archival Integrity, Signature Agility & Measured Legal Closure (Wave 4 — `#13779`)
Design CLA archival PQC re-timestamping/anchoring (FreeTSA), add `keyward/v2` signature algorithm agility, and execute one atomic CLO-attested legal disclosure update (`docs/legal/*`, Eleventy mirrors, `legal-doc-shas.ts`, `article-30-register.md`, DPA Schedule 4) only after live `production-image` measurements satisfy `public-security-claim-ledger.md` C1–C6.

## Technical Requirements

### TR1: Cryptographic Standards & Interoperability
- Key exchange / encapsulation: NIST FIPS 203 hybrid modes (`X25519MLKEM768` for TLS 1.3; `mlkem768x25519-sha256` with `sntrup761x25519-sha512@openssh.com` + classical fallback for OpenSSH; `age1pq1...` ML-KEM-768+X25519 for offline escrow).
- Symmetric & hash floor: ≥256-bit symmetric keys (`AES-256-GCM`, `AES-256-XTS` 512-bit XTS key, `SHA-256`/`HKDF-SHA256`/`HMAC-SHA256`).
- Compatibility: hybrid fallback MUST remain active on public endpoints and SSH servers until telemetry / Terraform Go SSH confirms zero breakage.

### TR2: CI, Budget & Governance Constraints
- Layer A (`scripts/lint-encryption-posture.py`) MUST stay 100% hermetic and offline; `vendor-blocked` SaaS rows MUST NOT carry 90-day repo-wide merge-freeze clocks.
- `knowledge-base/legal/art30-reverification-triggers.yml` MUST NOT be modified (PA-8 log-retention only).
- `plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET`), `scripts/lint-skill-body-budget.py`, `vendor-pin-integrity.test.sh`, and `manifest.test.sh` MUST remain green.
- Scheduled provider probing MUST ride `.github/workflows/scheduled-terraform-drift.yml` (ADR-033/ADR-141, zero new bare GHA crons, zero secrets).

### TR3: Epic & Sub-Issue Map
- **Umbrella Epic:** `#13780`
- **Wave 0 (`Phase 4: Validate + Scale`):** `#13767`
- **Wave 1 (`Phase 4: Validate + Scale`):** `#13768`, `#13769`, `#13770`, `#13771`, `#13772`
- **Wave 2 (`Phase 4: Validate + Scale`):** `#13773`, `#13774`, `#13775`, `#13776`
- **Wave 3 (`Post-MVP / Later`):** `#13777`, `#13778`
- **Wave 4 (`Post-MVP / Later`):** `#13779`
