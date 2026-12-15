# Encryption & Hybrid PQC Review Rubric

Linked from [review/SKILL.md](../SKILL.md). Used by `soleur:engineering:review:security-sentinel` whenever a diff touches persistent stores, cross-component/network connections, TLS/SSH config, BYOK/crypto code, or encryption-posture ledgers (ADR-140 & ADR-343).

## 1. At-Rest & In-Transit Evidence Verification (ADR-140)

For every new or modified `hcloud_volume`, R2 bucket, Supabase table/DB, queue, cache, or cross-component connection in the diff, require `security-sentinel` to verify:

1. **Concrete at-rest mechanism & evidence chain:** For LUKS, trace the actual `device_binding` (volume + attachment + mapper) — never infer encryption from resource name similarity. For app-layer envelopes, verify the concrete cipher + key size resolves in application code.
2. **Certificate verification provably ON:** Check the connecting code's verify flag explicitly; flag `sslmode=require` (encrypts without verifying), `rejectUnauthorized: false`, `InsecureSkipVerify: true`, `verify=False`, and `curl -k` unless backed by an unexpired ledgered exception with a `tracking_issue`.
3. **Explicit `does_not_defend`:** Confirm the posture states concretely what the encryption does NOT defend against (e.g., leaked credentials, RLS bypass, SSRF, compromised unlocked host).
4. **Ledger alignment (Soleur monorepo):** Confirm `scripts/encryption-posture-ledger.json` and `scripts/lint-encryption-posture.py --repo-sweep` cover the change; in external user repos, check portable `preflight` Check 12 output without requiring Soleur's internal ledger.

## 2. Hybrid PQC Verification Checklist (ADR-343)

1. **Class A (Symmetric >=256-bit & SHA-256) — Anti-Churn:**
   - Reject weak symmetric ciphers (`AES-128`, `DES`, `3DES`, `RC4`) and crypto `MD5` / auth-KDF-signing `SHA-1`.
   - Flag unnecessary churn rewriting already-compliant `AES-256-GCM`, `ChaCha20-Poly1305`, LUKS2 `aes-xts-plain64 --key-size 512`, or `SHA-256`/`HKDF-SHA256`/`HMAC-SHA256` code.
   - Allow protocol-mandated non-crypto SHA-1 (Git object IDs, RFC 4122 UUIDv5).
2. **Class B (Asymmetric Key Exchange & Encapsulation) — Hybrid-First:**
   - Verify TLS 1.3 + `X25519MLKEM768` is NOT blocked by `maxVersion: "TLSv1.2"` or classical-only `ecdhCurve`.
   - Verify OpenSSH configs prefer `mlkem768x25519-sha256` / `sntrup761x25519-sha512@openssh.com` rather than hardcoded classical-only `KexAlgorithms`.
   - **Classical fallback preservation:** Reject changes that drop classical TLS 1.2+ / X25519 / `curve25519-sha256` fallback on compatibility-sensitive external/user paths unless backed by a dedicated accepted closed-loop ADR.
3. **Class C & Key-Wrapping Crypto-Agility:**
   - Verify new RSA-OAEP / X25519 key-wrapping or BYOK envelopes carry a version + algorithm ID header (e.g., `SBYK`-style) so future ML-KEM hybrid upgrades are non-breaking.
4. **Zero Premature Public PQC Claims (C1–C6 Anti-Overclaim):**
   - Block any PR adding public PQC security claims to legal docs, trust pages, marketing copy, `README.md`, `llms.txt`, or UI without live `production-image` measurement + CLO/human-principal sign-off (`disclosed_as` must stay `"not-publicly-claimed"`).
