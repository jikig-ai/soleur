---
title: "CLO Counsel-Review Attestation — Wave 4 Post-Quantum Cryptography (#13779, Ref #13780)"
date: 2026-12-29
issue: 13779
epic: 13780
pr: 14961
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-30
signed_off_by: "soleur:legal:clo subagent (v1 internal attestation authority; operator retains optional veto; does NOT satisfy Clause C3 human-principal sign-off for public PQC claims)"
brand_survival_threshold: single-user incident
art_4_12_breach: false
art_33_triggered: false
art_34_triggered: false
---

# CLO Counsel-Review Attestation — Wave 4 Post-Quantum Cryptography (`#13779`, Ref `#13780`)

> **Internal v1 CLO-agent counsel-review attestation (conditioned on merge of PR `#14961`; void if unmerged).** This document is draft legal governance material for counsel review and internal accountability; it is not external legal advice. Per `knowledge-base/legal/public-security-claim-ledger.md` Clause C3, an agent-authored CLO review record alone does **not** authorize publishing any public post-quantum security claim — written human-principal sign-off (and satisfaction of C1, C2, C4, C5, C6, and open compliance gates) is required in follow-up Issue `#14967`.

## 1. Scope of Review & Two-PR Split (CLO Ruling L1)

This review covers all internal legal, architectural, and technical artifacts landing in `#13779` (PR `#14961`, Wave 4 of PQC Epic `#13780`):

1. **CLA archival SHA-512 hash-chain & offline re-timestamp CLI (`apps/cla-evidence/`):** `apps/cla-evidence/scripts/cla-archival-anchor.sh` (`build`, `verify-chain`, `re-timestamp-pq`), `cla-archival-anchor.test.sh`, `.github/workflows/cla-evidence-timestamp.yml`, `scripts/r2-cla-evidence-move.sh`, `plugins/soleur/test/r2-cla-evidence-move.test.sh`, `scripts/lint-bot-synthetic-completeness.sh`, and `knowledge-base/engineering/operations/runbooks/cla-signature-evidence-retrieval.md`.
2. **Keyward `v2` contract/static tests & `2027-06-30` deadline alarm (`apps/keyward/` & `scripts/followthroughs/`):** `apps/keyward/worker/test/{crypto,static}.test.js` (zero runtime edits to `worker/src/` or `bin/`), plus non-self-closing `exit 5` follow-through `scripts/followthroughs/keyward-mldsa-trigger-14965.sh` enrolled on `#14965`.
3. **ADR-343 §2 C5 whole-surface PQC claim guard & two-part C1 anti-self-certification (`scripts/pqc-public-claim-guard.test.sh`):** Scans 43 verified public-copy surfaces + structural `apps/web-platform/app/` (excluding `api/` and `internal/`) & `public/` closure + stdlib-Python CPO-3 Eleventy catalog check, and enforces merge-base ledger authority + same-PR upgrade blocking (failing closed with `ISSUE-D-PER-ROW-BINDING-REQUIRED` if `claimable_P_rows > 0` until `#14967` wires per-row `P*`-ID binding).
4. **Internal compliance & governance records:**
   - `knowledge-base/legal/public-security-claim-ledger.md` (12 `P1`–`P11` rows, ALL `Do not claim = yes`)
   - `scripts/encryption-posture-ledger.json` (all 6 `#13779` `tracking_issue` pointers and 5 stale prose fields cleanly updated across `#14964`, `#14965`, `#14966`)
   - `knowledge-base/legal/article-30-register.md` (append-only, merge-conditioned markers under Cross-Cutting Art. 32, PA-7 `(g) TOMs`, and Register Maintenance item 22)
   - `knowledge-base/legal/data-processing-agreement-template.md` (draft-only, `not_yet_executed: true`; strictly hop-scoped updates to Schedule 4 TOMs 1, 2, 13, §9 transit/at-rest bullets, and Custodian Metadata live-state check; TOM 4, TOM 7, and §9 access-control bullet untouched)
   - `knowledge-base/legal/compliance-posture.md` (merge-conditioned HTML header comment; Vendor DPA Status columns 1–5 untouched)
   - `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (dated Wave 4 addendum)
   - Paired `NOT_TRANSCRIBED` waiver in `knowledge-base/legal/breach-register.md` (`§Excluded records`) and `scripts/lint-legal-registers.sh`.

**Public legal documents intentionally untouched in `#13779` (CLO Ruling L1):** `docs/legal/{privacy-policy,data-protection-disclosure,gdpr-policy}.md`, their Eleventy mirrors in `plugins/soleur/docs/pages/legal/*`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `knowledge-base/legal/art30-reverification-triggers.yml`, `AGENTS.md`, and `knowledge-base/engineering/architecture/diagrams/*.c4`.

**Existing `docs/legal/*` overclaim audit (`2026-12-29`):** Verified **zero** existing PQC overclaims and **zero** urgent PQC inaccuracies in `docs/legal/{privacy-policy,data-protection-disclosure,gdpr-policy}.md` via both `scripts/lint-encryption-posture.py --repo-sweep` and direct inspection (`privacy-policy.md` §4.5/§5.7/§5.8/§5.11/§11, `data-protection-disclosure.md` §2.3(n)/§6.4/§8.1(c), `gdpr-policy.md` §2.2/§3.4).

## 2. Negative GDPR Art. 4(12) / Art. 33 / Art. 34 Determination

- **Limb 1 (breach of security leading to accidental or unlawful destruction, loss, alteration, unauthorised disclosure of, or access to personal data): NOT MET.**
- Wave 4 (`#13779`) introduces preventive cryptographic integrity controls (cumulative SHA-512 hash-chaining over aggregate CLA archive manifests), test-only contract pinning for Keyward `v2`, CI public-claim anti-overclaim enforcement, and internal governance documentation.
- `timestamps/<YYYY-MM>/chain-anchor.json` enforces a strict closed 9-key schema containing aggregate file SHA-256/SHA-512 digests and `YYYY-MM` month metadata only — **zero** contributor names, GitHub logins, email addresses, or comment bodies — preserving PA-7's hash-only non-recipient boundary. No new Art. 4(1) personal-data category, no new recipient or sub-processor, and no new Chapter V international transfer is introduced.
- Offline CLI `apps/cla-evidence/scripts/cla-archival-anchor.sh re-timestamp-pq` is not wired to any live external TSA in `#13779`.
- **Outcome:** No Art. 4(12) personal-data breach occurred; neither Art. 33 supervisory-authority notification nor Art. 34 data-subject communication is engaged (`art_4_12_breach: false`, `art_33_triggered: false`, `art_34_triggered: false`). Accordingly, this audit is waived via paired `NOT_TRANSCRIBED` entries in `knowledge-base/legal/breach-register.md` (`§Excluded records`) and `scripts/lint-legal-registers.sh`.

## 3. `#13780` Founder-Stated End-of-Epic Check — Reconciliation (`kind: judgement` / `needs-your-eyes`)

**Verbatim founder-stated check (`#13780`, `2026-12-08`):**

> *"We fully moved everything to PQ encryption, including but not limited to encryption at rest, encryption in transit, keys for all of our services and services from our 3rd party providers"*

**VERDICT: FALSE / NOT MET — MUST NOT BE DECLARED TRUE.**

Declaring the verbatim check true would be factually false on every cryptographic axis and, if repeated externally, would create immediate regulatory misrepresentation liability under French *Code de la consommation* Art. L.121-2, *Code civil* Art. 1112-1, and GDPR Art. 5(1)(a) & Art. 32.

### Itemized Live Accounting Table (`2026-12-29`, verified against `scripts/encryption-posture-ledger.json`)

| Surface | Total | Verified PQ or Grover-Safe | Classical Exception / Classical-Only | Unverified / Disabled / Not Deployed | Plaintext / No TLS | Vendor-Blocked | Held / Open Trackers |
|---|---:|---:|---:|---:|---:|---:|---|
| **Encryption at rest (`stores[]`)** | **31** | **17** (`symmetric-256-grover-safe`: `web-1` `workspaces_luks` live-probed; `byok.encryption_envelope` code-verified; `factory_runner_state` unprovisioned; 14 provider-attested 256-bit stores — Supabase x2, R2 x9, DO x2, Doppler x1) | **0** | **10** `unverified` (`web-2` `workspaces`, `git_data_luks`, `container_writable_layer`, `inngest_redis_luks`, `registry`, `betterstack.logs`, `cloudflare_pages_project.docs`, 3 rehearsal LUKS volumes) | **4** `plaintext-exception` (`git_data`, `inngest`, `bastion` baked credentials + `rehearsal` volume) | **0** | `#14388`, `#14370`, `#8624`, `#13173`, `#2612`, `#14326` |
| **Encryption in transit (`connections[]`)** | **37** | **9** (`8` `hybrid-mlkem` + `1` `hybrid-sntrup`: `web-2`/`bastion` `cloudflared`, `web-1 <-> web-2` `:8443`/`:8445`, `web-1`/CI `-> git-data` SSH, `git-data -> keyward` `[prod-unmeasured]`, unprovisioned `factory-runner-staging` tunnel, CI `-> web-1` `sntrup`) | **12** (`Cloudflare -> origin` `min_tls_version=1.2`, Inngest `stunnel4` `:8443` & `sdk_url`, bastion SSH x3, deploy webhook `:9443`, operator `-> keyward`, factory-orchestrator/runner x4) | **0** | **3** (`web hosts -> zot :5000`, `CI -> zot :5000`, `cloudflared -> factory-runner 127.0.0.1:8787`) | **13** (Supabase PostgREST x2, Better Stack x4, Sentry x2, GitHub HTTPS x2, Terraform Go `crypto/ssh`, Ubuntu apt, Cloudflare API) | `#13778` held behind `#14331`; `#14964`; `#12867`; `#12871`; `#14368`; `#14327`; `#13762` |
| **Public Soleur endpoints (`soleur_endpoints[]`)** | **8** | **7** active (`soleur.ai`, `app.soleur.ai`, `api.soleur.ai`, `ssh.soleur.ai`, `deploy.soleur.ai`, `registry.soleur.ai`, `dispatch-staging.soleur.ai` probed `X25519MLKEM768` from CI runner) | **0** | **1** `not-yet-deployed` (`keyward.soleur.ai`) | **0** | **0** | `#13620`; `#14964` (`min_tls_version=1.2` fallback) |
| **Keys & asymmetric primitives (`asymmetric_primitives[]`)** | **8** | **1** (`keyward.age_recovery_escrow` `age1pq1` ML-KEM-768+X25519) | **1** (`keyward.ed25519_envelopes` `classical-only`, `keyward/v2` ready) | **1** `disabled` (`cloudflare.dnssec_soleur_ai`) | **0** | **5** (`github_app.rs256_jwt`, `cosign_sigstore.keyless_signatures`, `freetsa.rfc3161_cla_timestamps`, `web_push.vapid_ecdsa_p256`, `resend.dkim_rsa1024`) | `#14965` (`2027-06-30` / CF GA); `#14966` (PQ TSA); `#12982` (DNSSEC); `#13768` |
| **Third-party providers (`providers[]`)** | **24** | **19** probed `X25519MLKEM768` (`18/23` excluding blocked `OpenAI`; CI-runner TLS probes only, vendor at-rest/signing unverified) | **5** `classical` (`Stripe`, `GitHub`, `Flagsmith`, `FreeTSA`, `Canonical`) | **4** open Art. 28(3) vendor DPAs (`Doppler`, `GitHub`, `Proton AG` `#7845`, `Plausible`) | **0** | Vendor TLS/signing roadmaps outside Soleur control | `#13768` weekly probe ratchet; `#7845`; `#7670`; `#14964`; `#14966` |

## 4. Proposed Hop-Scoped Public Wording for Issue `#14967` (C3 Human-Principal Sign-Off Required — NOT Published in `#13779`)

The wording below is recorded strictly as a **proposed draft** for future C3 human-principal written sign-off and atomic C4 publication in `#14967`. It MUST NOT be copied onto any public surface until:

1. `#13779` (PR `#14961`) is merged on `origin/main` (C1 merge-base);
2. A predecessor PR promotes the relied-upon `P*` row(s) in `knowledge-base/legal/public-security-claim-ledger.md` from `Do not claim = yes` to `no` on fresh C2-verified `production-image` evidence (with `#14967` wiring per-row `P*`-ID binding in `scripts/pqc-public-claim-guard.test.sh` so `ISSUE-D-PER-ROW-BINDING-REQUIRED` is discharged cleanly);
3. The human principal signs the exact wording in writing (C3) and dispositions the 4 open Art. 28(3) vendor DPAs (`Doppler`, `GitHub`, `Proton AG` `#7845`, `Plausible`) gating any claimed path;
4. Merge ordering with draft PR `#14811` is resolved and Guard 1 anchor separation is respected (never placing PQC terms on existing `disclosed_as` lines cited by `classical-exception` or `unverified` ledger rows).

- **Class B — Encryption in transit (hop-scoped, classical fallbacks & residuals stated inline):**
  > *"For `app.soleur.ai`, Cloudflare's edge supports TLS 1.3 hybrid post-quantum key exchange (`X25519MLKEM768`) for compatible browsers while retaining TLS 1.2 classical fallback; internal web-host-to-web-host links (`:8443`/`:8445`), our `cloudflared` origin tunnels, and web-host-to-repository-store SSH links use hybrid post-quantum key exchange (`X25519MLKEM768` / `mlkem768x25519-sha256`). We do not claim post-quantum encryption for all transport links: Cloudflare-to-origin fallback remains TLS 1.2+, some private-network links remain classical or unencrypted (including the job-scheduler link pending host replacement and container-registry pulls), and third-party sub-processor connections remain governed by each provider's own TLS support (several providers, including Stripe, GitHub HTTPS, Flagsmith, and Supabase PostgREST, currently negotiate classical key exchange)."*
- **Class A — Encryption at rest (Grover-resistance scope & unverified/host-passphrase residuals stated inline):**
  > *"User API keys are encrypted at the application layer with AES-256-GCM (256-bit symmetric encryption), and our primary Helsinki web server's workspace volume uses LUKS2 `aes-xts-plain64` with a 512-bit XTS key (256-bit effective symmetric strength), which provides ~128-bit post-quantum symmetric security against Grover's algorithm subject to our existing host-held-passphrase qualification. Active cipher/key-size verification is still pending on secondary web-server, repository-store, and container-layer volumes, and host-baked credential files on certain infrastructure hosts remain unencrypted at rest."*
- **Class C — Digital signatures & CLA archival timestamps (explicit non-claim):**
  > *"Digital signatures and monthly CLA RFC 3161 timestamps (`FreeTSA`) currently remain classical (Ed25519 / RSA / ECDSA); we do not claim post-quantum digital signatures or post-quantum RFC 3161 timestamps."*

## 5. Path-Keyed Re-Evaluation Triggers

This audit and its paired `NOT_TRANSCRIBED` waiver are strictly keyed to `knowledge-base/legal/audits/2026-12-29-counsel-review-13779-pqc-wave4.md` and the Wave 4 `#13779` changeset. A **new** audit file (and breach-register row if an Art. 4(12) fact pattern arises — never by reopening this path-keyed waiver) is required upon any of:

1. Any unauthorized disclosure, tampering, or inclusion of contributor PII in `timestamps/<YYYY-MM>/chain-anchor.json` or outbound requests from `apps/cla-evidence/scripts/cla-archival-anchor.sh` (routes immediately to 72-hour Art. 33 breach-notice triage).
2. Connecting `cla-archival-anchor.sh re-timestamp-pq` to any live external NIST FIPS 204/205 RFC 3161 TSA (`#14966`), requiring pre-wiring verification of the hash-only non-recipient boundary, TLS posture, and operator-IP/vendor terms.
3. Promoting any `P*` row in `knowledge-base/legal/public-security-claim-ledger.md` from `Do not claim = yes` to `no` or publishing any PQC sentence in `docs/legal/*` (`#14967`).
4. Executing a bilateral Customer DPA / Design Partner Agreement using `knowledge-base/legal/data-processing-agreement-template.md` Schedule 4 TOMs 1, 2, or 13 prior to re-verifying `#14331`/`#13778`, `#14368`, unverified LUKS volumes, and the 4 open Art. 28(3) vendor DPAs.
5. Activating hybrid Ed25519+ML-DSA-65 signing in Keyward (`#14965`) on Cloudflare `webcrypto_modern_algorithms` GA or `2027-06-30`.
