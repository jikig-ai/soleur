<!-- Soleur-authored — see NOTICE -->
<!-- last-verified: 2026-12-16 -->

# Layer: Post-Quantum Cryptography & Art. 32 State of the Art

*Last verified: 2026-12-16 (Soleur-authored — tracked per-item in `NOTICE`, independent of upstream goSprinto `last-verified`). Portable posture reference: [pqc-posture-defaults.md](${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md) (inside Soleur: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`).*

*Severity boundary: every check in this layer emits strictly at `Important` or `Suggestion` — NEVER `Critical`. `Critical` remains reserved exclusively for `GDPR-Art-9` special-category data.*

## When This Layer Loads

Auto-trigger inline when the gate is about to evaluate:

- Asymmetric key-wrapping, key-encapsulation, BYOK envelope, or offline recovery escrow code (`crypto.publicEncrypt`, `RSA-OAEP`, `X25519`, `age`, `hpke`, `kms`, `wrapKey`, `envelope`)
- TLS, HTTPS, reverse-proxy, load-balancer, or SSH configuration (`tls.connect`, `https.createServer`, `ssl_protocols`, `ssl_ecdh_curve`, `ecdhCurve`, `minVersion`, `maxVersion`, `KexAlgorithms`, `stunnel`, `sshd_config`)
- Legal documents, privacy/GDPR policies, DPAs, trust/security pages, `README.md`, `llms.txt`, marketing copy, or UI strings making cryptographic or post-quantum security claims

Also loads during full repo scan (`--repo-scan`).

---

## PQC-01: Long-Lived Asymmetric Key Wrapping Without Hybrid ML-KEM

**Severity:** Important

What to grep:

- Classical-only asymmetric key wrapping / encapsulation on regulated or secret stores: `crypto\.publicEncrypt`, `RSA-OAEP`, `RSA_PKCS1_OAEP_PADDING`, `RSA_PKCS1_PADDING`, static/raw `X25519` ECDH key wrapping (`diffieHellman`, `ecies`, `box\.seal`), classical `age` recipients (`age1[a-z0-9]{58}` without `age1pq1`)
- New BYOK or offline recovery escrow formats lacking an explicit envelope `version` and `alg`/`kem` discriminator header for non-breaking ML-KEM migration

Flag when:

- A new long-lived asymmetric key-wrapping or secret-escrow write path protecting regulated PII, credentials, or backup keys uses classical-only `RSA-OAEP`, raw/static `X25519`, or classical `age` (`age1...`) without hybrid NIST FIPS 203 ML-KEM (`age1pq1...` ML-KEM-768+X25519 HPKE or a versioned crypto-agile envelope ready for hybrid ML-KEM)
- A new asymmetric BYOK or recovery envelope serializes raw ciphertext without a magic/version prefix and algorithm identifier (`version`, `alg`/`kem`, `key_id`)

**Do NOT flag (Class A anti-churn & compatibility boundaries):**

- Do **NOT** flag or recommend churning already-compliant **Class A** Grover-safe symmetric/hash primitives: `AES-256-GCM`, `ChaCha20-Poly1305`, LUKS2 `aes-xts-plain64 --key-size 512` (256-bit effective XTS key), `SHA-256`, `HKDF-SHA256`, or `HMAC-SHA256`. They retain ~128-bit post-quantum security and have no Harvest-Now-Decrypt-Later (HNDL) exposure.
- Do **NOT** flag short-lived authentication/session tokens (`JWT` access tokens, ephemeral OAuth/webhook signatures) as HNDL vulnerabilities; they are Class C and do not block Class B key-wrapping migrations.
- **Node.js 20 / 22 LTS caveat:** Do not recommend unvetted JS ML-KEM polyfills on production auth paths; require a clean versioned envelope header (`v1` + algorithm ID) now so native FIPS 203 hybrid wrapping activates cleanly without breaking existing ciphertexts.

Why it matters: GDPR Art. 32(1) requires technical measures taking into account the evolving "state of the art" and GDPR Art. 25 requires data protection by design. Long-lived asymmetric key wrapping and offline escrow encrypted with classical-only schemes are directly exposed to Harvest-Now-Decrypt-Later (HNDL) capture today for decryption once a Cryptographically Relevant Quantum Computer (CRQC) exists. The EU Coordinated Implementation Roadmap for Post-Quantum Cryptography sets 2026 inventory/planning and 2030 critical-system transition milestones.

Fix pattern:

- For offline recovery escrow on `age` v1.3+ closed loops, use hybrid `age1pq1...` (ML-KEM-768 + X25519) recipients; preserve classical compatibility wherever external peers cannot yet upgrade.
- Wrap every new asymmetric key-wrapping or BYOK payload in a versioned envelope (explicit magic/version + `alg`/`kem` + `key_id`) so classical and FIPS 203 hybrid ML-KEM ciphertexts coexist cleanly during rollout.
- Keep already-compliant Class A symmetric stores (`AES-256-GCM`, LUKS2 `aes-xts-plain64 --key-size 512`, `SHA-256`) pinned without churning them.

Regulation: GDPR Art. 32(1) (state of the art & encryption); GDPR Art. 25 (data protection by design and by default); EU Coordinated Implementation Roadmap for Post-Quantum Cryptography (2026 inventory / 2030 critical-systems milestones); NIST FIPS 203 (ML-KEM).

---

## PQC-02: Classical-Only TLS/SSH Cipher or KEX Pins Blocking Hybrid PQC Negotiation

**Severity:** Suggestion

What to grep:

- TLS caps blocking TLS 1.3 hybrid KEX: `maxVersion.*TLSv1\.2`, `TLS_1_2_ONLY`, `ssl_protocols\s+TLSv1\.2;`, `TLSv1\.0`, `TLSv1\.1`, `SSLv3`
- Hardcoded classical-only TLS curve lists omitting `X25519MLKEM768`: `ecdhCurve\s*:`, `ssl_ecdh_curve\s+`, `curves\s*=\s*` restricted to `X25519` / `P-256` / `prime256v1` / `secp384r1`
- Hardcoded classical-only OpenSSH `KexAlgorithms` omitting `mlkem768x25519-sha256` and `sntrup761x25519-sha512@openssh.com` (or stripping them via `-alg`), or legacy cipher suites blocking AEAD/TLS 1.3

Flag when:

- A new TLS server, client, or reverse-proxy config caps negotiation at `TLSv1.2` (`maxVersion: "TLSv1.2"` or `ssl_protocols TLSv1.2;`), silently preventing TLS 1.3 `X25519MLKEM768` negotiation
- A new TLS or SSH config hardcodes a classical-only `ecdhCurve`, cipher suite, or `KexAlgorithms` list that blocks hybrid PQC KEX negotiation without a documented exception

**Do NOT flag (hybrid-first compatibility & Node 20/22 LTS boundaries):**

- Do **NOT** recommend dropping classical fallback (`TLSv1.2+`, `X25519`, `P-256`, `curve25519-sha256`) on public, browser, webhook, BYOK, or third-party peer endpoints — hybrid-first preserves compatibility so external peers never break.
- **Node.js 20 / 22 LTS `ecdhCurve` caveat:** Node 20 LTS and Node 22 LTS bundle OpenSSL 3.0.x (no built-in `X25519MLKEM768`). Hardcoding bare `ecdhCurve: "X25519MLKEM768"` throws `ERR_TLS_INVALID_ECDH_CURVE` at startup. On Node 20/22 LTS, omit `ecdhCurve` or use `"auto"` and terminate hybrid PQC TLS at a PQ-capable edge/reverse proxy (OpenSSL 3.5+ / Cloudflare) until the runtime links OpenSSL 3.5+.

Why it matters: Hardcoding TLS 1.2 caps or classical-only KEX/cipher pins blocks automatic hybrid post-quantum negotiation (`X25519MLKEM768`, `mlkem768x25519-sha256`) even after runtimes, proxies, or OpenSSH hosts upgrade, prolonging HNDL transit exposure against GDPR Art. 32(1)'s evolving "state of the art" standard.

Fix pattern:

- Allow TLS 1.3 (`minVersion: "TLSv1.2"` where legacy peers require it; never `maxVersion: "TLSv1.2"`) and prefer hybrid `X25519MLKEM768` with classical `X25519`/`P-256` fallback on OpenSSL 3.5+ runtimes or PQ-capable edge proxies (omitting `ecdhCurve` or setting `"auto"` on Node 20/22 LTS).
- On OpenSSH 9.9+/10.0+ hosts, prefer `mlkem768x25519-sha256` (or pre-FIPS-203 `sntrup761x25519-sha512@openssh.com` on OpenSSH 9.0–9.8) ahead of `curve25519-sha256` while preserving classical fallback for legacy SSH peers (e.g., Go `crypto/ssh`).

Regulation: GDPR Art. 32(1) (state of the art & transmission security); GDPR Art. 25 (data protection by design and by default); EU Coordinated Implementation Roadmap for Post-Quantum Cryptography; NIST FIPS 203 (ML-KEM) / RFC 10024.

---

## PQC-03: Unverified or Blanket Public PQC Claims in Legal or Copy Diffs

**Severity:** Important

What to grep:

- Legal documents, privacy/GDPR policies, DPAs, trust/security pages, `README.md`, `llms.txt`, marketing copy, blog posts, or UI strings containing (case-insensitive, including hyphen/space/dash variants):
  - `post[- ]?quantum`
  - `quantum[- ]?(safe|resistant|proof|ready|secure)`
  - `ML[- ]?KEM`, `X25519MLKEM768`, `ML[- ]?DSA`, `SLH[- ]?DSA`
  - `FIPS\s*20[345]`
  - `HNDL[- ]?proof`, `harvest[- ]now[- ]decrypt[- ]later` (paired with an affirmative protection claim)

Flag when:

- A legal or copy diff asserts a blanket or unqualified PQC claim (`"post-quantum encrypted"`, `"quantum-safe"`, `"end-to-end quantum-resistant"`) without a verified ledger/evidence pointer
- A PQC claim fails to scope to exact network hops or stores, conflates Class A Grover-safe symmetric encryption at rest (`AES-256` / LUKS2) with post-quantum transit/signature protection, or omits classical fallback and `vendor-blocked` / unexecuted-DPA sub-processor residuals
- A public PQC claim lacks live `production-image` runtime measurement (static config, IaC, design plans, and `CI-runner` probes never suffice) AND documented legal + human-principal sign-off (inside Soleur: ADR-343 C1–C6 and `disclosed_as: "not-publicly-claimed"` until discharged; in external user repos: live production telemetry + counsel/principal approval per [pqc-posture-defaults.md](${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md))

Why it matters: Publishing unverified or over-broad PQC claims creates immediate regulatory and deception liability even without a breach — under GDPR Art. 5(1)(a) (fairness and transparency), Art. 5(2) (accountability), Art. 32 (substantiating disclosed TOMs), FTC Act §5 (15 U.S.C. §45), and the EU Unfair Commercial Practices Directive (2005/29/EC Art. 6).

Fix pattern:

- Remove unqualified PQC claims and keep posture `disclosed_as: "not-publicly-claimed"` until live `production-image` measurement, hop/residual scoping, sub-processor DPA alignment, and legal + human-principal sign-off are complete.
- Replace blanket PQC prose with accurate, hop-scoped classical TLS 1.2/1.3 and verified symmetric at-rest TOM wording.
- Route any legal-document wording to `soleur:legal:legal-compliance-auditor` (`soleur:legal-audit`) and `soleur:legal:clo` before publication.

Regulation: GDPR Art. 5(1)(a) (fairness & transparency); GDPR Art. 5(2) (accountability); GDPR Art. 32 (security of processing); FTC Act §5 (15 U.S.C. §45 — deceptive acts or practices); EU Unfair Commercial Practices Directive 2005/29/EC Art. 6; EU Coordinated Implementation Roadmap for Post-Quantum Cryptography.
