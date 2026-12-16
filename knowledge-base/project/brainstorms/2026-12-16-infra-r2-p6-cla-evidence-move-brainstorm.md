---
title: "Epic #13199 P6 — Move soleur-cla-evidence R2 bucket (10-year WORM Lock Rule) to the Soleur Cloudflare account"
date: 2026-12-16
status: complete
epic: "#13199"
issues: ["#13199", "#14141"]
branch: feat-13199-p6-cla-evidence-r2-move
pr: "#14284"
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Epic #13199 P6 — Move `soleur-cla-evidence` R2 Bucket to the Soleur Account

## User-Brand Impact

- **Artifact:** The `soleur-cla-evidence` off-site CLA evidence archive R2 bucket (10-year age-based Cloudflare native R2 Lock Rule WORM floor, PA-7), its dedicated Terraform root (`apps/cla-evidence/infra/`), its Doppler runtime configuration (`soleur/prd_cla` consumed by required PR check `.github/workflows/cla-evidence.yml` and monthly FreeTSA RFC 3161 cron `.github/workflows/cla-evidence-timestamp.yml`), its retrieval/override runbook (`cla-signature-evidence-retrieval.md`), and the published legal clauses describing Lock Rule admin overrides (`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`).
- **Vector:** Silent failure — missing, corrupted, or non-WORM-locked copy of historical contributor signature evidence (including the external contributor signature on PR `#13271` dated `2026-12-04`, recorded after the `2026-12-02` monthly manifest), an unexplained RFC 3161 `last_modified` discontinuity, or affirmatively copying an unlawful non-signer commenter record (`#7813`) under a fresh 10-year lock, impairing BSL 1.1 → Apache 2.0 IP chain-of-title or GDPR Art. 5/6/15/17 compliance. Loud failure — misordered cutover or disabling required check `cla-evidence.yml` stalls every PR merge across `jikig-ai/soleur`, or leaking contributor PII / credentials into public `#13199` receipts triggers an Art. 33 breach triage.
- **Threshold:** `single-user incident`

## What We're Building

Phase P6 of Epic `#13199` moves the final active R2 bucket — `soleur-cla-evidence` — from the legacy Cloudflare account (`4d5ba6f096b2686fbdd404167dd4e125`) to the Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`), adopts **Model B** (operator decision `O-1`, CLO Gate A `L6-1`–`L6-6`, CTO rulings `P6-1`–`P6-8`), and retires both dead legacy Terraform API tokens in `apps/cla-evidence/infra/iam.tf` (closing `#14141`):

1. **Dedicated P6 migration, classification, and provenance wrapper (`scripts/r2-cla-evidence-move.sh` + `plugins/soleur/test/r2-cla-evidence-move.test.sh`):** Pure `/usr/bin/curl --aws-sigv4` (zero `aws` CLI dependency; Row-49 hardened, `/dev/shm` tmpfs-only scratch with `shred -u` cleanup, paginated `ListObjectsV2`, 5-target negative `probe-scope`, `L6-4c` in-process non-signer classification stop-gate against `origin/cla-signatures:signatures/cla.json`, per-prefix SHA-256/JSON/FreeTSA `.tsr` verification, exclusion of throwaway `bootstrap-probe/*` keys, `L6-2` Step 3 PII-minimized FreeTSA provenance manifest builder/uploader, `probe-worm`, `verify-live`, secret-first `soleur/prd_cla` Doppler overwrite with activity verification, and strict CLO `L6-5b` zero-PII closed-grammar `say()` redaction).
2. **4-Step RFC 3161 FreeTSA Provenance Bridge (`L6-2`, `P6-1`) + Workflow Hardening:**
   - Step 1: Pre-copy legacy final `cla-evidence-timestamp.yml` seal (anchors the `2026-12-04` PR `#13271` external signature on legacy before any copy).
   - Step 2: `L6-4c` non-signer stop-gate + byte-identical copy and digest verification of all canonical prefixes (`signatures/`, `allowlist/`, `tombstones/`, `timestamps/`), followed by activating and live-verifying the 10-year R2 Lock Rule (`main.test.sh --live --strict-rule-count` + non-destructive `If-None-Match: *` WORM probe) strictly before T0 (`L6-5a`, `P6-3`).
   - Step 3: PII-minimized migration provenance manifest sealed with FreeTSA RFC 3161 (`openssl ts -verify` `Verification: OK`), uploaded to Soleur `timestamps/migration-13199-p6/provenance.{jsonl,tsr}` under the active `prefix: ""` Lock Rule, and committed to `origin/cla-signatures` via PR.
   - Step 4: Immediate post-cutover Soleur `cla-evidence-timestamp.yml` seal (hardened in P6 to remove silent `|| true` on `aws s3api list-objects-v2 | jq` and assert `lines == expected + 1` + `strip(.last_modified)` set equality against Step 1) + off-repo operator archival of Cloudflare Account Audit Logs.
3. **Terraform & Credential Cleanup (`apps/cla-evidence/infra/`, `#14141`, `P6-4`, `P6-5`):** Live Class R inspection of `soleur-terraform-state/cla-evidence/terraform.tfstate` (`serial: 3`) confirmed neither `cloudflare_r2_bucket.cla_evidence` nor `null_resource.cla_evidence_object_lock` is in state — only the two legacy `cloudflare_api_token` resources (`cla_evidence_object_write` and `cla_evidence_state_write`), both verified to have zero live consumers. Keep `soleur-cla-evidence` in `apps/cla-evidence/infra/`, add anti-legacy `cf_account_id` validation and Soleur `r2_s3_endpoint` default in `variables.tf`, bump `required_version = ">= 1.7"`, retire both dead legacy tokens via legacy dashboard revoke + `removed { lifecycle { destroy = false } }` (`removed-legacy-tokens.tf`, deleted in P7), delete `iam.tf` and its dead outputs/captures, audit/revoke (if live) and delete deprecated `R2_CLA_EVIDENCE_ADMIN_*` keys from `soleur/prd_cla`, and flip `bootstrap.sh`, `cla-signature-evidence-retrieval.md`, `_r2-endpoint.test.sh`, and `main.test.sh` to `CF_ACCOUNT_ID` / Soleur.
4. **Surgical Legal Lockstep, Internal Registers, Runbook & ADR (`L6-3`, `P6-8`):**
   - Lockstep update of 3 published docs (`docs/legal/{privacy-policy.md,data-protection-disclosure.md,gdpr-policy.md}`) + 3 Eleventy mirrors (`plugins/soleur/docs/pages/legal/*`) + `apps/web-platform/lib/legal/legal-doc-shas.ts` adding a narrow *documented infrastructure-migration decommission* Lock Rule override exception (and updating `gdpr-policy.md` §6 stale Cloudflare CLA R2 verification date `2026-03-19` → `2026-12-13`; zero edits to `sub-processors.md`, `individual-cla.md`, `corporate-cla.md`, `terms-and-conditions.md`, or `TC_VERSION` `2.6.2`).
   - Append-only, merge-conditioned updates to `knowledge-base/legal/article-30-register.md` (PA-7 + Cloudflare row), `knowledge-base/legal/compliance-posture.md` (`last_updated`, top comment, Cloudflare col 6 `Notes` only — cols 1–5 preserved verbatim for `lint-encryption-posture.py`), `scripts/encryption-posture-ledger.json` (`cloudflare_r2_bucket.cla_evidence` + `r2.terraform_state_backend` stale-reader note), `knowledge-base/operations/expenses.md`, `knowledge-base/engineering/architecture/diagrams/model.c4`, `ADR-329` (dated P6 addendum), and `r2-soleur-account-move-13199.md` (`## P6`), plus `soleur:gdpr-gate` and Phase 5.5 CLO counsel-review attestation (`knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md`).
   - File the dated, CLO-gated T+30 legacy `soleur-cla-evidence` deletion issue before T0 (explicitly gating on separate typed operator go `O-2`, fresh Soleur manifest, zero active dispute/litigation hold, temporary legacy Lock Rule disable, `KeyCount=0`, P7 wrapper/`removed-legacy-tokens.tf` retirement, and CLO L5 register closure).

## Why This Approach

Three custody/migration models were evaluated by CLO Gate A (`L6-1`), CTO (`P6-1`), COO, and CPO before Operator Decision `O-1`:

| Approach | Summary | Tradeoffs | Verdict |
|---|---|---|---|
| **Model B — Full verified copy + 4-step RFC 3161 provenance bridge + narrow published migration-decommission Lock Rule exception + T+30 legacy bucket deletion (Chosen, `O-1`)** | Copy all canonical prefixes byte-for-byte to 10-year-locked Soleur bucket; seal pre-copy legacy, migration provenance, and post-cutover Soleur with FreeTSA; cut over `soleur/prd_cla` without disabling required check `cla-evidence.yml`; land surgical 3-doc lockstep override exception now; delete legacy bucket at T+30 behind separate operator go `O-2`. | **Pros:** Best GDPR Art. 5(1)(c)/(e)/(f) & Art. 15/17 posture (no 10-year duplicate contributor PII surface); unblocks complete legacy Cloudflare account closure in P7 (Q1 2027) and retires `#13198` shadow-billing risk; keeps single-bucket retrieval/override tooling. **Cons:** Requires surgical 3-doc lockstep update (`docs/legal/*` + mirrors + SHA pins) and careful T+30 legacy Lock Rule toggle behind explicit `O-2` go. | **CHOSEN** (Recommended by CLO, CTO, COO, CPO; selected by operator `O-1`) |
| **Model A — Full verified copy + provenance bridge + legacy bucket frozen untouched until ~2036-12** | Same copy & provenance bridge, but never disable legacy Lock Rule. | **Pros:** Avoids any non-Art.-17 Lock Rule override. **Cons:** Permanently blocks P7 legacy Cloudflare account closure for 10 years (payment-card/shadow-billing tax); requires dual-bucket Art. 17 erasure across both accounts and broader disclosure edits across 4 legal docs including `individual-cla.md` §0. | **Rejected** (fallback only) |
| **Model C — New-writes-only cutover + dual-read legacy & Soleur** | Leave historical objects only on legacy; point new writes at Soleur; rewrite retrieval/timestamping to read both accounts. | **Pros:** Zero object copy. **Cons:** Severe Art. 15/17 omission risk across two accounts, breaks `allowlist/<principal>/2026-q4.json` canonical uniqueness on first post-cutover PR, doubles `DOPPLER_TOKEN_CLA` credential surface, and permanently blocks legacy account closure. | **Rejected** (CLO, CTO, COO) |

## Key Decisions

| Decision | Owner / Basis | Choice |
|---|---|---|
| **`O-1` Legacy custody & decommission model** | Operator (`2026-12-16`) + CLO `L6-1` + COO + CPO | **Model B**: full copy + 10-year Lock Rule + 4-step FreeTSA provenance bridge + surgical 3-doc lockstep override exception + T+30 legacy deletion (gated on separate typed go `O-2` at T+30), unblocking P7 legacy account closure. |
| **`L6-2` / `P6-1` RFC 3161 provenance bridge & timestamp hardening** | CLO Gate A + Ruled by CTO agent (`2026-12-16`) | 4-step FreeTSA bridge (pre-copy legacy final seal for `2026-12-04` PR `#13271`, byte-identical copy, PII-minimized provenance manifest + `.tsr` in Soleur R2 `timestamps/migration-13199-p6/provenance.{jsonl,tsr}` AND `origin/cla-signatures`, post-cutover Soleur seal). Harden `cla-evidence-timestamp.yml` (`Build manifest`) to fail closed (remove `|| true`). |
| **`L6-4c` Pre-copy non-signer stop-gate** | CLO Gate A (`2026-12-16`) | Inspect every legacy `signatures/*.json` privately in-process against `origin/cla-signatures:signatures/cla.json` + sign-phrase presence, emitting aggregate counts only; `non_signer_count > 0` stops copy and escalates to CLO (`#7813`). |
| **`P6-2` `bootstrap-probe/` handling** | Ruled by CTO agent (`2026-12-16`) | Classify `^bootstrap-probe/[0-9]{8}T[0-9]{6}Z\.json$` as `key_class=probe` and exclude from copy (aggregate `probe_count` only); fail closed (`reason=unknown-key`) on any other unexpected key. |
| **`P6-3` / `L6-5a` Lock Rule activation order** | Ruled by CTO agent + CLO `L6-5a` (`2026-12-16`) | Option L-A: create Soleur bucket → verify posture (`L6b`/`L6c`) → copy & verify → apply 10-year Lock Rule (`object_lock.tf`) → verify `main.test.sh --live --strict-rule-count` + non-destructive `If-None-Match: *` WORM probe → upload provenance manifest under active Lock Rule → T0 cutover. |
| **`P6-4` Terraform root & live state** | Ruled by CTO agent (`2026-12-16`, Class R verified `serial: 3`) | Keep `soleur-cla-evidence` in `apps/cla-evidence/infra/` (not `r2-soleur-account.tf`); add anti-legacy `cf_account_id` validation + Soleur `r2_s3_endpoint` default; bump `required_version = ">= 1.7"`; clean Soleur bucket creation (bucket verified absent from `cla-evidence/terraform.tfstate`). |
| **`P6-5` / `L6-4b` Dead token retirement (`#14141`)** | CLO `L6-4b` + Ruled by CTO agent (`2026-12-16`) | Retire BOTH `cla_evidence_object_write` and `cla_evidence_state_write` (`#14141`) via legacy dashboard revoke + `removed { lifecycle { destroy = false } }` (`removed-legacy-tokens.tf`); delete `iam.tf` + dead outputs; audit/revoke (if live) & delete `R2_CLA_EVIDENCE_ADMIN_*` from `soleur/prd_cla`; flip `bootstrap.sh`, retrieval runbook, `_r2-endpoint.test.sh`, and `main.test.sh` to `CF_ACCOUNT_ID`; keep `.pr-plan-skip` with updated rationale. |
| **`P6-6` Zero-deadlock required-check fence** | Ruled by CTO agent (`2026-12-16`) | Keep required PR check `cla-evidence.yml` **enabled** throughout (disable only `cla-evidence-timestamp.yml`); pre-build/copy/lock Soleur before T0; T0 legacy revoke → `probe-legacy refused` → frozen re-verify (+ `--delta` if needed) → sequential stdin secret-first `soleur/prd_cla` flip → `verify-live` → Step 4 timestamp + live P6 PR `cla-evidence` green check → normal merge queue (zero admin bypass). |
| **`P6-7` / `L6-5b` Dedicated pure-curl wrapper & redaction** | Ruled by CTO agent + CLO `L6-5b` (`2026-12-16`) | Dedicated `scripts/r2-cla-evidence-move.sh` + `plugins/soleur/test/r2-cla-evidence-move.test.sh` using pure `/usr/bin/curl --aws-sigv4` (workstation lacks `aws` CLI), Row-49 hardened, `/dev/shm` tmpfs, paginated listing, 5-target negative `probe-scope`, closed-grammar `say()` emitting zero real contributor logins/IDs, PR numbers, comment bodies, full keys, or full key IDs. |
| **`L6-3` Surgical legal lockstep & registers** | CLO Gate A (`2026-12-16`) | 3 published legal docs (`privacy-policy.md` §5.11, `data-protection-disclosure.md` §2.3(n), `gdpr-policy.md` §3.4 & §6) + 3 Eleventy mirrors + `LEGAL_DOC_SHAS` (`TC_VERSION` stays `2.6.2`); append-only merge-conditioned internal registers (`article-30-register.md`, `compliance-posture.md` col 6 only, `encryption-posture-ledger.json`); mandatory `soleur:gdpr-gate` + Phase 5.5 CLO counsel-review attestation. |
| **`P6-8` Rollback, P7 boundary & ADR** | Ruled by CTO agent (`2026-12-16`) | 3 explicit rollback branches (`A`/`A2` pre-T0, `B` post-T0 `before-boundary` with explicit Lock Rule toggle, `C` `after-boundary`/`unknown` fix-forward only); keep P7 shared legacy refs untouched (`cf_r2_account_id`, `cloudflare.r2`, `check-cloudflare-token-drift.sh`, `r2-legacy-endpoint-shrink.test.ts`); dated P6 addendum on `ADR-329` (no new ADR). |
| **Productize Candidate** | Phase 2.5 checkpoint | `none` — final one-off bucket move of `#13199`; all three R2 migration wrappers retire in P7. |
| **Visual Design** | Phase 3.55 / CPO check | N/A — pure infra/CI/legal scope with zero UI surfaces (`wg-ui-feature-requires-pen-wireframe` does not trigger). |

## Open Questions

- **Live legacy bucket inventory & `L6-4c` non-signer classification count** *(resolved at pre-cutover execution)*: Exact live object count beyond the `2026-11-30` snapshot (including the `2026-12-04` PR `#13271` signature and any `bootstrap-probe/*` objects) and confirmation that `non_signer_count == 0` are verified live during execution; `non_signer_count > 0` halts copy and escalates to CLO.
- **Live audit of deprecated `R2_CLA_EVIDENCE_ADMIN_*` token** *(resolved at pre-T0 operator token-list check)*: Operator confirms whether the corresponding legacy Cloudflare R2 token is still active and revokes it before T0 closes.
- **T+30 legacy deletion authorization (`O-2`)** *(deferred to the T+30 deletion issue)*: Separate explicit typed operator go at T+30 (not pre-authorized in P6), gated on zero active IP/DMCA/Art. 17 dispute or litigation hold (`L6-6`).
- **Indefinite retention proportionality (`#7668`)** *(out of scope)*: Orthogonal counsel policy question; remains OPEN.
- **PA-7 non-signer capture & corpus alignment (`#7812`, `#7813`, `#7814`, `#7816`)** *(out of scope)*: Forward-path workflow/corpus remediation; remains OPEN (guarded by `L6-4c` stop-gate for existing objects).
- **Adjacent CLA & PQC work (`#13480`, `#13779`, `#13475`)** *(out of scope)*: Tracked in their own open issues.
- **P7 shared legacy retirement & legacy account closure (`#13199` P7, `#13198`)** *(out of scope)*: Blocked until `#14104` (P3), `#14140` (P4, ≥`2027-01-14`), `#14259` (P5, ≥`2027-01-15`), and the P6 T+30 deletion issue complete.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Legal

**Summary:** Mandatory CLO Gate A review (`L6-1`–`L6-6`, draft internal v1 authority) recommends **Model B** (full copy + 10-year Lock Rule on Soleur + 4-step RFC 3161 FreeTSA provenance bridge anchoring the `2026-12-04` PR `#13271` signature + surgical lockstep edits to `privacy-policy.md` §5.11, `data-protection-disclosure.md` §2.3(n), and `gdpr-policy.md` §3.4 & §6 + T+30 legacy deletion behind separate go `O-2`). Mandates `#14141` retirement (`L6-4b`), `L6-4c` pre-copy non-signer stop-gate, live pre-cutover Lock Rule verification (`L6-5a`), carried-forward `L1`/`L3`/`L5`/`L6b`/`L6c`, `soleur:gdpr-gate`, Phase 5.5 CLO counsel-review attestation, and zero-PII public `#13199` receipts (`L6-5b`); `#7668` is orthogonal and external counsel is not required unless a litigation/dispute, Art. 9 non-signer hit, or integrity/public-access trigger fires (`L6-6`).

### Engineering

**Summary:** CTO assessed and issued binding technical rulings `P6-1`–`P6-8` grounded in live Class R verification of `cla-evidence/terraform.tfstate` (`serial: 3` — bucket and lock absent; only the 2 dead legacy tokens present) and workstation tooling (`aws` CLI absent). Prescribes keeping `soleur-cla-evidence` in `apps/cla-evidence/infra/`, retiring both unused `iam.tf` tokens via legacy dashboard revoke + `removed { lifecycle { destroy = false } }` (`#14141`), deleting dead `R2_CLA_EVIDENCE_ADMIN_*` keys, hardening `cla-evidence-timestamp.yml` (`|| true` removal), keeping required PR check `cla-evidence.yml` enabled during Strategy F1 cutover, building a dedicated pure-`curl --aws-sigv4` Row-49-hardened wrapper `scripts/r2-cla-evidence-move.sh`, recording 3 rollback branches, and appending a dated P6 addendum to `ADR-329`.

### Product

**Summary:** CPO affirmed `Brand-survival threshold: single-user incident` (IP chain-of-title defensibility for future BSL 1.1 → Apache 2.0 relicensing and due diligence, zero broken required PR checks, strict truthfulness against published legal copy). Recommended executing P6 now inside `#13199` with `#14141` folded in while strictly excluding `#7668`, `#7816`, `#13480`, and `#13779`, and confirmed zero UI surfaces are touched.

### Operations

**Summary:** COO confirmed `soleur-cla-evidence` (~50 KB) stays at `$0.00/mo` within R2 free tier on either account, strongly recommended Model B single-bucket cutover + T+30 legacy deletion over keeping the legacy Cloudflare account open for 10 years (which risks recurring shadow billing per `#13198` and 10-year dual-account DSAR/Art. 17 friction), and flagged `R2_CLA_EVIDENCE_ADMIN_*` cleanup, retrieval runbook account updates, and `expenses.md` update at cutover.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
