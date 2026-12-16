# Hybrid Post-Quantum Cryptography (PQC) Posture Defaults

Linked from [plan/SKILL.md](../SKILL.md) §2.11 and [deepen-plan/SKILL.md](../../deepen-plan/SKILL.md) §4.10. Grounded in ADR-343 (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`) and ADR-140.

Applies to **both** Soleur's own infrastructure/codebase and external Soleur user repositories.

## 1. Three-Class Cryptographic Triage (Anti-Churn Contract)

Classify every cryptographic primitive introduced or touched by a plan into exactly one class before proposing changes:

| Class | Primitives | Threat Posture | Default Action |
|---|---|---|---|
| **Class A — Symmetric >=256-bit & SHA-256** | AES-256-GCM, ChaCha20-Poly1305, LUKS2 `aes-xts-plain64` (`--key-size 512`, 256-bit effective XTS key), SHA-256, HKDF-SHA256, HMAC-SHA256 | Grover-resistant (~128-bit PQ security). No HNDL exposure. | **Verify and pin; do NOT churn.** Reject weak symmetric ciphers (AES-128, DES, 3DES, RC4) and crypto MD5/SHA-1 auth/KDF/signing; never rewrite already-compliant AES-256/SHA-256 storage or envelopes. |
| **Class B — Asymmetric Key Exchange & Encapsulation** | TLS 1.3 KEX (`X25519MLKEM768`, IANA `0x11ec` / RFC 10024), OpenSSH KEX (`mlkem768x25519-sha256` on OpenSSH 9.9+/10.0+; `sntrup761x25519-sha512@openssh.com` on OpenSSH 9.0+), offline escrow (`age1pq1...` ML-KEM-768+X25519 HPKE) | **Active HNDL priority.** Traffic or escrow captured today can be decrypted once a CRQC exists. | **Default to hybrid PQC KEX while preserving classical fallback** (`TLS 1.2+` / `X25519` / `curve25519-sha256`) so browsers, user webhooks, BYOK callers, and legacy SSH clients never break. Only enforce fail-closed PQ-only when a dedicated ADR mandates it on a closed loop. |
| **Class C — Asymmetric Digital Signatures & PKI** | JWT signing (RS256/ES256/EdDSA), Cosign/Sigstore, TLS leaf/CA certs, SSH host/user keys, VAPID, DKIM, RFC 3161 archival timestamps | Short-lived auth/signing tokens are non-HNDL. **Exception:** 10+ year archival timestamps or legal proofs require long-term durability. | **Design for crypto-agility** (versioned envelopes, algorithm identifiers, rotatable keys) and track vendor PQ roadmaps without blocking Class B HNDL migrations on ecosystem-blocked PKI. |

## 2. HNDL Horizon Check

For every new or modified encrypted channel, escrow, or key-wrapping design, evaluate Mosca's inequality:

`data_sensitivity_lifetime + migration_time > CRQC_horizon`

- If **true** (or unknown for regulated/customer/credential payloads): **Class B hybrid PQC KEX is required by default.**
- Never cap TLS at `maxVersion: "TLSv1.2"` — capping TLS 1.2 silently blocks TLS 1.3 `X25519MLKEM768` negotiation. Prefer TLS 1.3 with hybrid PQC KEX enabled and `minVersion: "TLSv1.2"` fallback only where legacy peer compatibility requires it.
- Never hardcode classical-only `ecdhCurve` or `KexAlgorithms` lists that omit hybrid PQ algorithms (`X25519MLKEM768`, `mlkem768x25519-sha256`, `sntrup761x25519-sha512@openssh.com`).
- Wrap new asymmetric key-encapsulation or BYOK payloads in a **versioned envelope** (explicit magic/version + algorithm ID header) so future ML-KEM hybrid upgrades are non-breaking.

## 3. Required `## Encryption Posture` Schema & Exception Polarity

Use the YAML block in `plan-issue-templates.md` preserving top-level keys `at_rest:`, `in_transit:`, and `exception:`:

- **`at_rest` fields:** `store`, `mechanism`, `symmetric_key_bits` (>=256 for symmetric stores; omit on `plaintext-exception` / `unverified` / `classical-only`), `pqc_status` (`symmetric-256-grover-safe` | `hybrid-pqc` | `classical-only` | `unverified` | `plaintext-exception`; `pqc-only` applies to `asymmetric_primitives[]`), `evidence`, `defends_against`, `does_not_defend`, `disclosed_as`, `live_verification`.
- **`in_transit` fields:** `connection`, `enforced_at`, `tls`, `min_tls_version` (`"1.3"` | `"1.2"` | `"ssh-2"` | `"none"`), `cert_verification` (`on` | `off`; `sslmode=require` is `off`), `pqc_kex` (`hybrid-mlkem` | `hybrid-sntrup` | `classical-exception` | `vendor-blocked` | `n/a-plaintext-exception`), `pqc_evidence` (>= 8 chars; required for `hybrid-mlkem`, `hybrid-sntrup`, and `vendor-blocked`), optional `pqc_exception`, `does_not_defend`, `disclosed_as`.
- **Exception polarity (strict):**
  - `mechanism: plaintext-exception` or `cert_verification: off` (paired bidirectionally with `pqc_kex: n/a-plaintext-exception`) -> requires top-level `exception` block (`justification`, `tracking_issue`, `reevaluate_when`, `expires_on <= 90 days`).
  - Owned `pqc_kex: classical-exception` -> requires `pqc_exception` (`justification`, `tracking_issue`, `reevaluate_when`, `expires_on <= 90 days`).
  - External `pqc_kex: vendor-blocked` -> **must NOT** carry `pqc_exception` (avoid rubber-stamp 90-day freezes on vendor timelines); requires concrete `pqc_evidence` (>= 8 chars) naming the vendor/endpoint and tracking signal.

## 4. Claimability Contract (Zero Premature Public PQC Claims)

- Default `disclosed_as: "not-publicly-claimed"` on every store and connection.
- **Never** publish public PQC security claims in legal documents, trust pages, marketing copy, `README.md`, `llms.txt`, or UI until live `production-image` measurements pass every clause of ADR-343 C1–C6 and receive human-principal + CLO sign-off.

## 5. Deepen-Plan §4.10 Reject Conditions

Halt and require plan revision if ANY of the following holds when detection fires:

1. `## Encryption Posture` section is missing.
2. Any required `at_rest` or `in_transit` field is absent, empty, or matches placeholder tokens (`TODO`, `TBD`, `N/A`, `placeholder`).
3. `mechanism` or `at_rest` prose uses the boilerplate ban-list (case-insensitive: `provider handles`, `handled by the provider`, `encrypted by default` with no named attestation, `supports TLS`).
4. `does_not_defend` is empty, `none`, or `n/a` (judge semantic adequacy, not regex wording similarity to `defends_against`).
5. `exception` or `pqc_exception` is missing `tracking_issue` or `expires_on` when required, OR `vendor-blocked` erroneously carries a `pqc_exception` / omits `pqc_evidence`.
6. Class B KEX/TLS/SSH config drops classical fallback without an accepted closed-loop ADR, caps TLS at `1.2`, hardcodes classical-only KEX without exception, or proposes unnecessary churn on already-compliant AES-256 / SHA-256 primitives.
7. A public PQC claim is proposed without live `production-image` evidence and CLO sign-off (must stay `disclosed_as: "not-publicly-claimed"`).

## 6. External User-Repo Boundary

Soleur's internal ledger (`scripts/encryption-posture-ledger.json`) and repo-local linter (`scripts/lint-encryption-posture.py`) apply only inside `jikig-ai/soleur`. For external Soleur user repositories, apply Sections 1–4 generically and advisory-first without requiring Soleur-internal ledger files.
