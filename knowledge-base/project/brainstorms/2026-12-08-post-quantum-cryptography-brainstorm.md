---
date: 2026-12-08
topic: post-quantum-cryptography
lane: cross-domain
brand_survival_threshold: single-user incident
epic: 13780
---

# Post-Quantum Cryptography (PQC) Program — Soleur Components, Workflows, and Provider Compliance

## User-Brand Impact

- **Artifact:** Soleur's cryptographic transport, key-escrow, and at-rest surfaces (`app.soleur.ai`, `soleur.ai`, `keyward.soleur.ai`, Hetzner fleet, `apps/web-platform`), Soleur's plugin workflows/skills/agents (`plugins/soleur/`), and Soleur's provider compliance ledger (`scripts/encryption-posture-ledger.json`).
- **Vector:** Two asymmetric brand-survival failure modes: (1) botched PQC rollout (stripping classical TLS/SSH fallback, oversized ClientHello middlebox drops, or breaking Terraform Go SSH / legacy webhooks) causing a production outage or breaking a Soleur user's app; (2) Harvest-Now-Decrypt-Later (HNDL) capture of classical key-exchange traffic / Keyward recovery escrow OR publishing unmeasured "post-quantum encrypted" claims while classical/plaintext legs remain (reproducing `#6588`/`#10136`).
- **Threshold:** `single-user incident` (tagged unconditionally per #5175; `USER_BRAND_CRITICAL=true`).

## What We're Building

Following the December 2, 2026 NSA/ONCD/CISA advisory (*"Immediate Actions to Push Toward Post-Quantum"*, backed by Amazon, Anthropic, Apple, Cloudflare, Google, Microsoft, OpenAI, and Oracle after frontier AI lab cryptanalytic disclosures) and Cloudflare accelerating its PQC target from 2029 to 2027, we scoped and filed Umbrella Epic **#13780** with **13 sequenced sub-issues (#13767–#13779)** across three pillars:

1. **Pillar 1 — Soleur Own Components:** Close urgent HNDL asymmetric key-exchange & encapsulation exposures (`node:22-slim` → Node 24/26 LTS with OpenSSL 3.5+ + Trixie `openssh-client` unlocking Origin/Proxy/Exec/outbound HTTPS `X25519MLKEM768`; Cloudflare TLS 1.3 pin + `cloudflared --post-quantum`; hybrid SSH KEX; Keyward `age` X25519 → `age1pq1...` coordinated with PR #13760 / #13762; explicit LUKS2 AES-256-XTS pinning & BYOK versioning; Ubuntu 26.04 cattle fleet OS + Inngest `stunnel4` ML-KEM; CLA archival timestamps & Keyward v2 signature agility).
2. **Pillar 2 — Soleur Workflows, Skills, Scripts & Agents (Soleur + Soleur Users):** Extend ADR-140's 3-layer encryption-posture gate and ship hybrid PQC-by-default guidance, SAST rules, portable user-repo `preflight`/`verification-scaffold` checks, and `gdpr-gate`/`legal-audit`/`legal-generate` anti-overclaim guardrails.
3. **Pillar 3 — Provider PQC Compliance Tracking:** Extend `scripts/encryption-posture-ledger.json` with a Tier-1/Tier-2 `providers[]` inventory backed by a deterministic zero-secret weekly live TLS/SSH KEX probe (monotonic ratchet, drift-only alerting, riding `.github/workflows/scheduled-terraform-drift.yml`), cross-linked to `compliance-posture.md` Vendor DPA status and 60-day renewal gates.

## Why This Approach

We evaluated three scoping approaches:
- **Approach A (Selected — Full Phased Epic, Waves 0–4):** Put high-leverage, low-blast-radius HNDL wins, Pillar 2 workflows, and Pillar 3 live provider tracking (Waves 0–2, `#13767`–`#13776`) in `Phase 4: Validate + Scale`; sequence heavier OS fleet upgrades, Inngest `stunnel4`, archival CLA re-timestamping, and gated legal updates (Waves 3–4, `#13777`–`#13779`) in `Post-MVP / Later`. Cross-link existing open issues (`#10136`, `#8620`, `#6923`, `#2612`, `#7529`, `#7845`, `#7670`) rather than duplicating them.
- **Approach B (Full Epic + Decoupled Public Trust Positioning):** Rejected for now — keeps scope focused on engineering, plugin workflows, and provider tracking without pulling a public `/security/` Trust page or blog campaign into this Epic.
- **Approach C (Lean Waves 0–2 Only):** Rejected — leaves Wave 3 Ubuntu 26.04 / Inngest ML-KEM and Wave 4 archival/legal closure untracked.

**Core Cryptographic Triage (Ruled by CTO + CLO):**
- **Class A (Symmetric ≥256-bit & SHA-256/HKDF/HMAC-SHA256):** Already Grover-safe (~128-bit PQ). **Do NOT churn** working AES-256-GCM BYOK, 5× LUKS2 AES-256-XTS volumes, or provider AES-256 at-rest stores. (CBOM confirmed zero MD5, AES-128, DES, 3DES, or RC4 in production code.)
- **Class B (Asymmetric Key Exchange & Encapsulation):** Active HNDL risk — migrate now using **hybrid PQC** (`X25519MLKEM768`, `mlkem768x25519-sha256` / `sntrup761x25519`, `age1pq1...`), keeping classical fallback ON.
- **Class C (Asymmetric Digital Signatures & PKI):** Non-HNDL except 10+ yr CLA RFC 3161 archival timestamps (FreeTSA RSA-4096/ECDSA-P384) — enforce crypto-agility and track vendor timelines.

**Baseline Live TLS 1.3 `X25519MLKEM768` Probe (Measured 2026-12-08, OpenSSL 4.1.1):**
- **Negotiating `X25519MLKEM768`:** `soleur.ai`, `app.soleur.ai`, `api.anthropic.com`, `api.openai.com`, `api.x.ai`, `api.cloudflare.com`, `api.hetzner.cloud`, `api.doppler.com`, `sentry.io`, `o450.ingest.de.sentry.io`, `in.logs.betterstack.com`, `api.resend.com`, `api.supabase.com`, `plausible.io`, `api.buttondown.com`, `mail.proton.me`.
- **Classical `X25519` only:** `api.github.com`, `api.stripe.com`, `edge.api.flagsmith.com`, `freetsa.org`, `ghcr.io`.

## Key Decisions

| Decision | Choice | Rationale |
|---|---|---|
| **Epic Scope & Pacing** | Full Phased Epic `#13780` (Waves 0–2 in `Phase 4: Validate + Scale`; Waves 3–4 in `Post-MVP / Later`) | Captures immediate HNDL protection, plugin PQC-by-default, and live vendor tracking without derailing Phase 4 validation with a premature Ubuntu 26.04 fleet rebuild. |
| **Existing Debt & `web-1`** | Cross-link `#10136`, `#8620`, `#6923`, `#2612`, `#7529`, `#7845`, `#7670`; keep `web-1` host `sshd` on `sntrup761x25519` inside CF Tunnel until retirement | Avoids duplicating active issues or forcing an unplanned LUKS-pinned `web-1` host replace (`web-1` container gets Node/OpenSSL 3.5+ immediately via `#13769`). |
| **Keyward Coordination** | Coordinate `#13772` with in-flight PR `#13760` and sibling `#13762` | PR `#13760` already opens act-1 PQ recovery recipient work; `#13772` focuses on LUKS2 explicit cipher pinning, BYOK versioning, and verifying/tracking `#13760`/`#13762`. |
| **No `AGENTS.md` Rule / No New Model-Visible Skill** | Extend ADR-140 ledger/linter + existing plugin skills (`plan`, `deepen-plan`, `preflight`, `review`, `gdpr-gate`, `verification-scaffold`, `launch-check`, `deploy`, `legal-audit`, `legal-generate`) | Enforces `cq-agents-md-tier-gate` (domain-scoped) and respects `SKILL_DESCRIPTION_WORD_BUDGET` (2566/2587; 1 word effective headroom after `compound-promote`'s 20-word reserve). |
| **Provider Tracking Architecture** | Extend `scripts/encryption-posture-ledger.json` + weekly zero-secret live probe on `.github/workflows/scheduled-terraform-drift.yml` | Eliminates manual spreadsheet rot, honors ADR-033/ADR-141, surfaces open Art. 28(3) DPA gaps alongside PQC posture, and leaves PA-8-specific `art30-reverification-triggers.yml` untouched. |
| **Public PQC Claims** | Zero claims until `production-image` live measurement + CLO attestation (`public-security-claim-ledger.md` C1–C6) + Layer A anti-overclaim guard | Prevents `#6588`/`#10136` claim-vs-reality repeats; public Trust page / blog campaign excluded from this Epic. |
| **Productize Candidate** | `pqc-crypto-lint` portable guard inside `soleur:verification-scaffold` (`#13775`) + portable `preflight` Check 12 (`#13773`) | Recurring PQC hygiene becomes reusable for all Soleur users without adding a new model-visible skill. |

## Open Questions

- **CMO Public Trust Page & News-Window Blog (out of scope):** Explicitly excluded from Epic `#13780`. Revisit if/when `#11132` (blog gate) and `#11133` (homepage register drift) close and Wave 1 live measurements are available.
- **Zot Private-Net TLS (`#10136`, parked until `2027-01-31` renewal):** Re-evaluate when the accepted-risk exception expires.
- **Resend RSA-1024 DKIM Keys (`apps/web-platform/infra/dns.tf`):** Tracked in `#13768` vendor compliance ledger for Resend DKIM key-size upgrade outreach.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering (CTO)

**Summary:** Split PQC into 3 classes — do not churn already-safe 256-bit symmetric crypto (AES-256-GCM BYOK, LUKS2 AES-256-XTS), prioritize HNDL key exchange (Node 22→24/26 OpenSSL 3.5+ unlocking 4 TLS surfaces + Trixie SSH, `cloudflared --post-quantum`, hybrid SSH KEX, Keyward `age1pq1...`), and treat signatures/PKI as crypto-agility + vendor tracking. Extend ADR-140's 3-layer gate and run zero-secret weekly live TLS/SSH KEX probes on `scheduled-terraform-drift.yml`.

### Legal (CLO)

**Summary:** GDPR Art. 32's evolving "state of the art" + EU PQC Roadmap (2026 inventory milestone) make hybrid PQC KEX and CBOMs timely, while over-claiming PQC before every hop is measured creates immediate GDPR Art. 5(1)(a)/5(2) and FTC §5 liability. Require a Layer A PQC anti-overclaim guard, keep `art30-reverification-triggers.yml` untouched, register `gdpr-gate`'s new PQC layer under `soleur-authored` in `NOTICE`, surface the 5 open Art. 28(3) vendor DPA gaps alongside PQC status, and add PQC over-claim guardrails to `legal-audit` and `legal-generate`.

### Product (CPO)

**Summary:** With 2 beta testers and 247 open Phase 4 issues, breaking production availability or users' legacy webhooks via pure-PQ mandates is a higher immediate brand-survival risk than a CRQC decrypting beta traffic tomorrow. Sequence low-blast-radius hybrid KEX wins and advisory-first plugin PQC defaults in Phase 4, defer fleet OS rebuilds to Post-MVP, and keep PQC invisible and backward-compatible for non-technical founders.

### Operations (COO)

**Summary:** Avoid a write-only compliance spreadsheet by keying a Tier-1 (12 core) / Tier-2 vendor PQC ledger directly to `expenses.md` + `compliance-posture.md`, automating 80% via weekly drift-only live TLS/SSH probes (`$0` Sentry seat), binding the remaining 20% to `verify_by` expiry + 60-day renewal gates in `ops-research`/`ops-provisioner`, and bundling Hetzner host rebuilds to minimize stock-volatility risk.

### Marketing (CMO)

**Summary:** PQC is a trust-scaffolding differentiator rather than a primary positioning pivot, and publishing blanket PQC claims while `privacy-policy.md` §11 discloses plaintext private-net links (`#10136`) would backfire. Keep public claims strictly gated on live-measured production proofs and CLO lockstep; decoupled M0/M1 blog and `/security/` Trust page options were evaluated and deferred out of this Epic.

## Capability Gaps

- **Portable user-repo encryption/PQC validator (Engineering):** `preflight` Check 12 currently invokes Soleur-only `scripts/lint-encryption-posture.py` (verified via grep of `plugins/soleur/skills/preflight/SKILL.md` and `plugins/soleur/skills/verification-scaffold/references/guardrail-audit.md`); addressed in `#13773` and `#13775`.
- **Live TLS/SSH PQC KEX probe & monotonic ratchet (Engineering / Operations):** Zero live PQC KEX probes exist in `scripts/` or `.github/workflows/` (verified via `git ls-files` and grep across `scripts/` and `.github/workflows/`); addressed in `#13768`.
- **Legal PQC over-claim auditing & Layer A PQC claim guard (Legal / Engineering):** `scripts/lint-encryption-posture.py` (`check_disclosed_as_not_encrypted`) checks only `LUKS|encrypt|TLS|verifi` on plaintext/`cert_verification: off` rows, and `legal-compliance-auditor.md` / `legal-document-generator.md` have zero PQC rules (verified by direct file inspection); addressed in `#13767` and `#13776`.

## Next Steps

→ Start with Wave 0 foundation issue **#13767** (`soleur:plan #13767`), then execute Wave 1 (`#13768`–`#13772`) and Wave 2 (`#13773`–`#13776`) in parallel.
""",Overwrite:true,Path: