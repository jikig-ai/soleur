<!-- Soleur-authored — see NOTICE -->
<!-- last-verified: 2026-12-16 -->

# Layer: Post-Quantum Cryptography & Art. 32 State of the Art

*Last verified: 2026-12-16 (Soleur-authored — tracked per-item in `NOTICE`, independent of upstream goSprinto `last-verified`). Portable posture reference: [pqc-posture-defaults.md](../../../plan/references/pqc-posture-defaults.md) (inside Soleur: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`).*

*Severity boundary: every check in this layer emits strictly at `Important` or `Suggestion` — NEVER `Critical`. `Critical` remains reserved exclusively for `GDPR-Art-9` special-category data.*

## When This Layer Loads

Auto-trigger inline when the gate evaluates a diff or plan touching:

- Asymmetric key-wrapping, key-encapsulation, BYOK envelope, or offline recovery escrow code (`crypto.publicEncrypt`, `RSA-OAEP`, `X25519`, `age`, `hpke`, `kms`, `wrapKey`, `envelope`)
- TLS, HTTPS, reverse-proxy, load-balancer, or SSH configuration (`tls.connect`, `https.createServer`, `ssl_protocols`, `ssl_ecdh_curve`, `ecdhCurve`, `minVersion`, `maxVersion`, `KexAlgorithms`, `stunnel`, `sshd_config`)
- Legal documents, privacy/GDPR policies, DPAs, trust/security pages, `README.md`, `llms.txt`, marketing copy, or UI strings asserting cryptographic or post-quantum security claims

Also loads during full repo scan (`--repo-scan`) over paths matching `SKILL.md` `## Path globs (canonical)`. Because `--repo-scan` and automatic triggers pre-filter via that canonical regex (excluding `docs/legal/**`, `README.md`, `llms.txt`, non-`auth` crypto modules, TLS/SSH infra configs, and non-SQL external-repo files), audit those surfaces via an explicit manual scope (`soleur:gdpr-gate "<paths-or-diff>"`) or `soleur:legal-audit` for legal documents.

---

## PQC-01: Long-Lived Asymmetric Key Wrapping Without Hybrid ML-KEM

**Severity:** Important

What to grep:

- Classical-only asymmetric wrapping on regulated/secret stores: `crypto\.publicEncrypt`, `RSA-OAEP`, `RSA_PKCS1_OAEP_PADDING`, `RSA_PKCS1_PADDING`, static/raw `X25519` wrapping (`diffieHellman`, `ecies`, `box\.seal`), classical `age` recipients (`age1[a-z0-9]{58}` without `age1pq1`)
- New BYOK or recovery escrow envelopes lacking a `version` and `alg`/`kem` discriminator header

Flag when:

- A new long-lived asymmetric key-wrapping or secret-escrow write path protecting regulated PII, credentials, or backup keys uses classical-only `RSA-OAEP`, raw/static `X25519`, or classical `age` (`age1...`) without hybrid NIST FIPS 203 ML-KEM (`age1pq1...` or a versioned crypto-agile envelope ready for hybrid ML-KEM)
- A new asymmetric BYOK or recovery envelope serializes raw ciphertext without a magic/version prefix, `alg`/`kem`, and `key_id`

**Do NOT flag (Class A anti-churn & compatibility boundaries):**

- Do **NOT** flag or recommend churning already-compliant **Class A** Grover-safe primitives (`AES-256-GCM`, `ChaCha20-Poly1305`, LUKS2 `aes-xts-plain64 --key-size 512`, `SHA-256`, `HKDF-SHA256`, `HMAC-SHA256`) — they retain ~128-bit PQ security with zero HNDL exposure.
- Do **NOT** flag short-lived session/auth tokens (`JWT`, ephemeral OAuth/webhook signatures) as HNDL vulnerabilities (Class C).
- **Node.js 20 / 22 LTS caveat:** Do not recommend unvetted JS ML-KEM polyfills on production auth paths; require a versioned envelope header (`v1` + algorithm ID) so native FIPS 203 hybrid wrapping activates cleanly later.

Why it matters: Classical-only long-lived key wrapping and offline escrow are exposed to Harvest-Now-Decrypt-Later (HNDL) capture today under GDPR Art. 32(1) ("state of the art") and Art. 25 (data protection by design).

Fix pattern:

- Use hybrid `age1pq1...` (ML-KEM-768 + X25519) on `age` v1.3+ closed loops while keeping classical compatibility where external peers cannot upgrade.
- Wrap new asymmetric key-wrapping/BYOK payloads in a versioned envelope (magic/version + `alg`/`kem` + `key_id`); keep Class A symmetric stores pinned without churn.

Regulation: GDPR Art. 32(1) & Art. 25; EU Coordinated Implementation Roadmap for Post-Quantum Cryptography (2026 inventory / 2030 critical-systems milestones); NIST FIPS 203 (ML-KEM).

---

## PQC-02: Classical-Only TLS/SSH Cipher or KEX Pins Blocking Hybrid PQC Negotiation

**Severity:** Suggestion

What to grep:

- TLS caps blocking TLS 1.3 hybrid KEX: `maxVersion.*TLSv1\.2`, `TLS_1_2_ONLY`, `ssl_protocols\s+TLSv1\.2;`, `TLSv1\.0`, `TLSv1\.1`, `SSLv3`
- Hardcoded classical-only TLS curve lists omitting `X25519MLKEM768`: `ecdhCurve\s*:`, `ssl_ecdh_curve\s+`, `curves\s*=\s*` restricted to `X25519` / `P-256` / `prime256v1` / `secp384r1`
- Hardcoded classical-only OpenSSH `KexAlgorithms` omitting `mlkem768x25519-sha256` and `sntrup761x25519-sha512@openssh.com` (or stripping them via `-alg`)

Flag when:

- A new TLS server, client, or reverse-proxy config caps negotiation at `TLSv1.2` (`maxVersion: "TLSv1.2"` or `ssl_protocols TLSv1.2;`), silently blocking TLS 1.3 `X25519MLKEM768`
- A new TLS or SSH config hardcodes a classical-only `ecdhCurve`, cipher suite, or `KexAlgorithms` list that blocks hybrid PQC KEX negotiation without a documented exception

**Do NOT flag (hybrid-first compatibility & OpenSSL < 3.5 runtime boundaries):**

- Do **NOT** recommend dropping classical fallback (`TLSv1.2+`, `X25519`, `P-256`, `curve25519-sha256`) on public, browser, webhook, BYOK, or third-party peer endpoints — hybrid-first protects peer compatibility.
- **Node.js 20 / 22 (< 22.20.0) & OpenSSL < 3.5 `ecdhCurve` caveat:** Node 20 LTS, Node 22 `< 22.20.0`, and distro builds dynamically linked against system OpenSSL `< 3.5` lack built-in `X25519MLKEM768` (official Node `22.20.0+` and Node `24+` bundle OpenSSL 3.5+). On OpenSSL `< 3.5`, hardcoding `X25519MLKEM768` in `ecdhCurve` — whether bare (`"X25519MLKEM768"`) or colon-chained (`"X25519MLKEM768:X25519"`) — throws `Failed to set ECDH curve` (`ERR_CRYPTO_OPERATION_FAILED`) at startup because OpenSSL rejects the entire list if any group is unknown. Always omit `ecdhCurve` or use `"auto"` on OpenSSL `< 3.5` runtimes and terminate hybrid PQC TLS at a PQ-capable edge/reverse proxy until OpenSSL 3.5+ is linked.

Why it matters: Hardcoding TLS 1.2 caps or classical-only KEX/cipher pins blocks automatic hybrid PQC negotiation even after runtimes or OpenSSH hosts upgrade, prolonging HNDL transit exposure against GDPR Art. 32(1).

Fix pattern:

- Allow TLS 1.3 (`minVersion: "TLSv1.2"` where legacy peers require it; never `maxVersion: "TLSv1.2"`) and prefer hybrid `X25519MLKEM768` with classical fallback on OpenSSL 3.5+ runtimes or PQ-capable edge proxies (omitting `ecdhCurve` or setting `"auto"` on OpenSSL `< 3.5`).
- On OpenSSH 9.9+/10.0+ hosts, prefer `mlkem768x25519-sha256` (or pre-FIPS-203 `sntrup761x25519-sha512@openssh.com` on OpenSSH 9.0–9.8) ahead of `curve25519-sha256` while preserving classical fallback for legacy SSH peers (e.g., Go `crypto/ssh`).

Regulation: GDPR Art. 32(1) & Art. 25; EU Coordinated Implementation Roadmap for Post-Quantum Cryptography; NIST FIPS 203 (ML-KEM) / RFC 10024.

---

## PQC-03: Unverified or Blanket Public PQC Claims in Legal or Copy Diffs

**Severity:** Important

What to grep:

- Legal documents, privacy/GDPR policies, DPAs, trust/security pages, `README.md`, `llms.txt`, marketing copy, blog posts, or UI strings matching (case-insensitive): `post[- ]?quantum`, `quantum[- ]?(safe|resistant|proof|ready|secure)`, `ML[- ]?KEM`, `X25519MLKEM768`, `ML[- ]?DSA`, `SLH[- ]?DSA`, `FIPS\s*20[345]`, or `HNDL[- ]?proof` / `harvest[- ]now[- ]decrypt[- ]later` (paired with an affirmative protection claim)

Flag when:

- A legal or copy diff asserts a blanket or unqualified PQC claim (`"post-quantum encrypted"`, `"quantum-safe"`, `"end-to-end quantum-resistant"`) without a verified ledger/evidence pointer
- A PQC claim fails to scope to exact hops/stores, conflates Class A symmetric encryption at rest (`AES-256` / LUKS2) with post-quantum transit/signature protection, or omits classical fallback and `vendor-blocked` / unexecuted-DPA sub-processor residuals
- A public PQC claim lacks live `production-image` runtime measurement (static config, IaC, design plans, and `CI-runner` probes never suffice) AND documented legal + human-principal sign-off (inside Soleur: ADR-343 C1–C6 and `disclosed_as: "not-publicly-claimed"` until discharged; in external user repos: live production telemetry + counsel/principal approval per [pqc-posture-defaults.md](../../../plan/references/pqc-posture-defaults.md))

Why it matters: Publishing unverified or over-broad PQC claims creates immediate deception and regulatory liability even without a breach under GDPR Art. 5(1)(a)/5(2)/32, FTC Act §5 (15 U.S.C. §45), and EU UCPD (2005/29/EC Art. 6).

Fix pattern:

- Remove unqualified PQC claims and keep `disclosed_as: "not-publicly-claimed"` until live `production-image` measurement, hop/residual scoping, sub-processor DPA alignment, and legal + human-principal sign-off are complete.
- Replace blanket PQC prose with factual, hop-scoped classical TLS 1.2/1.3 and verified symmetric at-rest TOM wording, and route legal-document review to `soleur:legal:legal-compliance-auditor` (`soleur:legal-audit`) and `soleur:legal:clo`.

Regulation: GDPR Art. 5(1)(a), Art. 5(2), Art. 32; FTC Act §5 (15 U.S.C. §45); EU Unfair Commercial Practices Directive 2005/29/EC Art. 6; EU Coordinated Implementation Roadmap for Post-Quantum Cryptography.
