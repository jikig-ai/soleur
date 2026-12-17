---
feature: feat-13199-p6-cla-evidence-r2-move
epic: "#13199"
issues: ["#13199", "#14141"]
lane: cross-domain
brand_survival_threshold: single-user incident
status: draft
date: 2026-12-16
brainstorm: knowledge-base/project/brainstorms/2026-12-16-infra-r2-p6-cla-evidence-move-brainstorm.md
decision_challenges: knowledge-base/project/specs/feat-13199-p6-cla-evidence-r2-move/decision-challenges.md
---

# Feature: Epic #13199 P6 — Move `soleur-cla-evidence` R2 Bucket to the Soleur Account

## Problem Statement

After P1–P5 of Epic `#13199`, both Terraform state buckets and both LUKS2 header escrow buckets live on the Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`). Only one active R2 bucket remains on the legacy Cloudflare account (`4d5ba6f096b2686fbdd404167dd4e125`): `soleur-cla-evidence`, which holds PA-7 off-site CLA signing evidence under a 10-year age-based Cloudflare native R2 Lock Rule (`maxAgeSeconds = 315360000`, `prefix = ""`), is written to by the **required** PR status check `.github/workflows/cla-evidence.yml` and monthly FreeTSA RFC 3161 cron `.github/workflows/cla-evidence-timestamp.yml` via Doppler `soleur/prd_cla`, and carries two unused legacy Terraform-managed API tokens in `apps/cla-evidence/infra/iam.tf` — including `cla_evidence_state_write` still scoped to legacy `soleur-terraform-state` (`#14141`, violating CLO L5).

Because copying objects to a new bucket resets R2 `LastModified` and shifts the 10-year age-based Lock Rule floor forward — and because `origin/cla-signatures:signatures/cla.json` contains a post-`2026-12-02` external signature (PR `#13271`, `2026-12-04`) not yet sealed by a monthly FreeTSA manifest — P6 required CLO Gate A clearance (`L6-1`–`L6-6`), binding CTO architecture rulings (`P6-1`–`P6-8`), and operator selection of **Model B** (`O-1`) before planning or copy.

## Goals

- Move `soleur-cla-evidence` cleanly to Soleur Cloudflare account `66d4f93f7397f196544e9fe84c3557c2` inside its dedicated Terraform root `apps/cla-evidence/infra/` (confirmed via live Class R state read `serial: 3` to have no bucket/lock resource in state), with an active, live-verified 10-year native R2 Lock Rule (`main.test.sh --live --strict-rule-count` + non-destructive `If-None-Match: *` WORM probe) and verified non-public / non-deleting posture (`L6b`, `L6c`, `L6-5a`).
- Preserve unbroken cryptographic and evidentiary chain-of-custody via CLO `L6-2`'s 4-step FreeTSA RFC 3161 provenance bridge (pre-copy legacy final seal, `L6-4c` non-signer classification stop-gate + byte-identical copy & digest proof, PII-minimized migration provenance manifest + `.tsr` stored in both Soleur R2 and `origin/cla-signatures`, and immediate post-cutover Soleur timestamp seal + off-repo Cloudflare Audit Logs).
- Cut over `soleur/prd_cla` under Strategy F1 without disabling required check `.github/workflows/cla-evidence.yml` (zero merge-queue deadlock, zero admin bypass), retire both dead legacy `iam.tf` tokens (`cla_evidence_object_write` + `cla_evidence_state_write`, closing `#14141`), and remove deprecated `R2_CLA_EVIDENCE_ADMIN_*` keys.
- Land Model B's surgical 3-doc lockstep legal update (`docs/legal/{privacy-policy,data-protection-disclosure,gdpr-policy}.md` + Eleventy mirrors + `LEGAL_DOC_SHAS`, `TC_VERSION` unchanged), append-only merge-conditioned internal register/ledger/runbook/`ADR-329`/`model.c4` updates, `soleur:gdpr-gate`, Phase 5.5 CLO counsel-review attestation, dated CLO-gated T+30 legacy deletion issue, and redacted `#13199` P6 receipt.

## Non-Goals

- Resolving `#7668` (indefinite retention proportionality), `#7812`/`#7813`/`#7814`/`#7816` (PA-7 non-signer forward-path gate & corpus alignment), `#13480` (`pull_request_target` migration), `#13779` (PQC timestamps), or `#13475` (`soleur-ai/.github` CLA pipeline) — all remain OPEN.
- Removing P7 shared legacy surfaces (`var.cf_r2_account_id`, `var.cf_api_token_r2`, `provider "cloudflare" { alias = "r2" }`, `scripts/check-cloudflare-token-drift.sh`, `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`, `scripts/r2-{state,luks-header,cla-evidence}-move.sh`, `removed-legacy-tokens.tf`, Doppler `CF_R2_ACCOUNT_ID` / `CF_API_TOKEN_R2`) — deferred to P7 after all T+30 deletion issues (`#14104`, `#14140`, `#14259`, and P6 T+30) complete.
- Executing the T+30 legacy `soleur-cla-evidence` Lock Rule override & deletion in P6 — strictly gated on a separate typed operator go (`O-2`) at T+30.
- Any UI or `TC_VERSION` (`2.6.2`) changes, or edits to `docs/legal/{sub-processors,individual-cla,corporate-cla,terms-and-conditions}.md`.

## Functional Requirements

### FR1: Dedicated P6 Move, Classification & Provenance Wrapper (`P6-1`, `P6-2`, `P6-7`, `L6-2`, `L6-4c`, `L6-5b`)

Provide `scripts/r2-cla-evidence-move.sh` and its deterministic CI-registered test suite `plugins/soleur/test/r2-cla-evidence-move.test.sh` supporting:
- Paginated `ListObjectsV2` inventory (`NextContinuationToken` loop with strict XML parse and max-page bound) on legacy and Soleur `soleur-cla-evidence`.
- Strict prefix classification: canonical `signatures/<64-hex>.json`, `allowlist/<principal_safe>/<yyyy>-q[1-4].json`, `tombstones/<64-hex>.deleted.json`, `timestamps/<yyyy>-<mm>/manifest(-[0-9]+-[0-9]+)?\.(jsonl|tsr)` (plus `timestamps/migration-13199-p6/provenance\.(jsonl|tsr)` on Soleur), throwaway `^bootstrap-probe/[0-9]{8}T[0-9]{6}Z\.json$` classified `key_class=probe` and excluded from copy (`probe_count` reported), and fail-closed `reason=unknown-key` on any other key (`P6-2`).
- `classify-signers` (`L6-4c`): in-process, zero-PII-output inspection of every legacy `signatures/*.json` against `origin/cla-signatures:signatures/cla.json` plus sign-phrase presence, emitting aggregate counts only (`signer_count`, `non_signer_count`, `allowlist_count`, `tombstone_count`, `timestamp_count`, `probe_count`); hard-aborts before any PUT if `non_signer_count > 0`.
- Per-object integrity validation (`signatures/` content-addressed SHA-256 + `schema_version == "1.0"` + `comment_body_sha256`; `allowlist/` & `tombstones/` schema/path invariants; offline `openssl ts -verify` for every `.tsr` against `apps/cla-evidence/freetsa/{cacert.pem,tsa.crt}`).
- Streaming legacy → Soleur copy preserving `Content-Type`, sending `If-None-Match: *` + `Content-MD5` + `x-amz-content-sha256`, supporting `--delta` catch-up mode for post-T0 verification, dual-side re-download `verify` (`bytes`, `sha256`, `etag`, deterministic manifest SHA-256), and `delete-destination` (refusing WORM-locked deletes).
- `provenance-seal` (`L6-2` Step 3): builds PII-minimized provenance JSONL (`{index, key_class, key_sha256, sha256, bytes, legacy_etag, soleur_etag, legacy_last_modified, soleur_last_modified, legacy_account_prefix, soleur_account_prefix, migrated_at_utc, pre_migration_manifest_sha256}`), obtains & verifies FreeTSA `.tsr` (`Verification: OK`), and uploads `timestamps/migration-13199-p6/provenance.{jsonl,tsr}` to Soleur R2 (plus prepares the `origin/cla-signatures` PR payload).
- `key-prefixes`, `probe-legacy` (`--expect open|refused`, `--poll 300`, refusing `bb4a334a`), 5-target negative `probe-scope` (`legacy-own`, `soleur-tfstate`, `soleur-tfstate-priv`, `soleur-luks-web1`, `soleur-luks-web` + 200 own-bucket control), non-destructive `probe-worm` (`If-None-Match: *` expecting `409`/`403` `ObjectLockedByBucketPolicy`), `verify-live`, and secret-first stdin `overwrite-doppler` (`R2_CLA_EVIDENCE_SECRET` → `R2_CLA_EVIDENCE_ACCESS_KEY_ID` → `R2_CLA_EVIDENCE_ENDPOINT`) with project+config-delimited `doppler activity --json` verification (avoiding `#14209`).

### FR2: Terraform Root, Dead Token Retirement (`#14141`) & Workflow Hardening (`P6-1`, `P6-4`, `P6-5`)

- Keep `soleur-cla-evidence` in `apps/cla-evidence/infra/` (`bucket.tf`, `object_lock.tf`, `main.tf` bumped to `required_version = ">= 1.7"`).
- Update `apps/cla-evidence/infra/variables.tf`: add 32-lowercase-hex + anti-legacy (`!= "4d5ba6f096b2686fbdd404167dd4e125"`) validation on `cf_account_id`; flip `r2_s3_endpoint` default to `"https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com"`; remove deprecated `r2_admin_access_key_id` and `r2_admin_secret_access_key`.
- Add temporary `apps/cla-evidence/infra/removed-legacy-tokens.tf` with `removed { lifecycle { destroy = false } }` for `cloudflare_api_token.cla_evidence_object_write` and `cloudflare_api_token.cla_evidence_state_write` (paired with owner revocation on the legacy Cloudflare dashboard, closing `#14141`), delete `apps/cla-evidence/infra/iam.tf`, remove the three dead token outputs from `outputs.tf` and dead captures from `bootstrap.sh`, and keep `.pr-plan-skip` with updated Soleur R2 refresh rationale.
- Flip `apps/cla-evidence/infra/bootstrap.sh`, `apps/cla-evidence/scripts/bootstrap-r2-probe.test.sh`, `apps/cla-evidence/scripts/_r2-endpoint.test.sh`, and `knowledge-base/engineering/operations/runbooks/cla-signature-evidence-retrieval.md` (§§3, 7.1, 8) from `CF_R2_ACCOUNT_ID` / legacy endpoint to `CF_ACCOUNT_ID` / Soleur endpoint; update `apps/cla-evidence/infra/main.test.sh` to enforce `CF_ACCOUNT_ID` and assert zero `cloudflare_api_token` resources in `apps/cla-evidence/infra/*.tf`.
- Harden `.github/workflows/cla-evidence-timestamp.yml` (`Build manifest`) to remove silent `|| true` so `aws s3api list-objects-v2` or `jq` failures fail closed (while still treating a valid empty prefix as 0 rows / exit 0).

### FR3: Model B Legal Lockstep, Registers, Runbook, ADR & Architecture Updates (`L6-3`, `P6-8`)

- Update in lockstep across `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, and `apps/web-platform/lib/legal/legal-doc-shas.ts`:
  - `privacy-policy.md` §5.11 and `data-protection-disclosure.md` §2.3(n): narrow clarifying exception permitting Lock Rule admin override solely for a documented infrastructure-migration decommission after byte-identical verified copy to an equivalently WORM-locked replacement bucket and RFC 3161 provenance seal (zero loss of archived evidence; no Art. 17 tombstone written because no record is erased).
  - `gdpr-policy.md` §3.4 (matching narrow migration-decommission override note) and §6 (update stale Cloudflare CLA R2 verification date `2026-03-19` → `2026-12-13`).
- Append-only, merge-conditioned updates (`void if unmerged`) to `knowledge-base/legal/article-30-register.md` (PA-7 + Cloudflare row), `knowledge-base/legal/compliance-posture.md` (`last_updated`, top comment, Cloudflare col 6 `Notes` only — preserving cols 1–5 verbatim for `lint-encryption-posture.py`), `scripts/encryption-posture-ledger.json` (`cloudflare_r2_bucket.cla_evidence` + `r2.terraform_state_backend` stale-reader note), `knowledge-base/operations/expenses.md` (at cutover), `knowledge-base/engineering/architecture/diagrams/model.c4`, `ADR-329` (dated P6 addendum), `r2-soleur-account-move-13199.md` (`## P6`), and `knowledge-base/project/learnings/2026-05-18-cla-evidence-r2-s3-creds-not-derived.md` (factual note correcting the stale `iam.tf` load-bearing claim).

### FR4: Zero-Deadlock Strategy F1 Cutover, T+30 Issue & Receipt (`P6-3`, `P6-6`, `P6-8`, `L6-2`, `L6-5`)

- File the dated, CLO-gated T+30 legacy `soleur-cla-evidence` deletion issue before T0 (documenting `O-2` authorization, fresh Soleur manifest proof, zero active dispute/litigation hold, temporary legacy Lock Rule disable, `KeyCount=0` confirmation, P7 retirement of `r2-cla-evidence-move.sh` + test + `removed-legacy-tokens.tf`, and CLO L5 register closure).
- Execute Strategy F1 (keeping `cla-evidence.yml` enabled; disabling only `cla-evidence-timestamp.yml`): pre-copy legacy final timestamp (`L6-2` Step 1) → Soleur bucket create (`-target`) + `L6b`/`L6c` posture checks → `L6-4c` `classify-signers` + copy + verify → full Terraform apply (`object_lock.tf` + `removed-legacy-tokens.tf`) → `main.test.sh --live --strict-rule-count` + `probe-worm` → `L6-2` Step 3 provenance upload & `origin/cla-signatures` PR → T0 revoke legacy S3 pair + legacy `iam.tf` tokens + any active `R2_CLA_EVIDENCE_ADMIN_*` → `probe-legacy refused` → frozen re-verify (+ `--delta` if needed) → sequential stdin `soleur/prd_cla` flip & delete `R2_CLA_EVIDENCE_ADMIN_*` → `verify-live` → re-enable & dispatch `cla-evidence-timestamp.yml` (`L6-2` Step 4, asserting `lines == expected + 1` & `strip(.last_modified)` parity) → archive Cloudflare Audit Logs off-repo → merge P6 PR via normal merge queue once `cla-evidence` check is green against Soleur → post redacted P6 receipt on `#13199`.

## Technical Requirements

### TR1: Credential, Memory & Workstation Hardening (`P6-7`, `L6-5b`)

- `scripts/r2-cla-evidence-move.sh` MUST use pure `/usr/bin/curl --aws-sigv4 "aws:amz:auto:s3"` (no `aws` CLI dependency), enforce Row-49 hardening (`bash --noprofile --norc -p`, xtrace/`BASH_XTRACEFD` exit 78, `umask 077`, `ulimit -c 0`, redirect-env guard, pinned absolute tool paths, `/dev/shm` tmpfs-only scratch with `shred -u` cleanup trap, `-K /dev/fd/3` + `env -i`, `FORBIDDEN_ADMIN_PREFIX="bb4a334a"`, `python3 -I scripts/r2-mint-receive.py`, fixture-sentinel test seam), and never persist contributor PII or secrets to disk.
- No SSH anywhere in scripts or runbooks (`hr-no-ssh-fallback-in-runbooks`).

### TR2: Public-Repo PII Redaction & Legal CI Gates (`L6-3`, `L6-5b`)

- Every stdout line of `scripts/r2-cla-evidence-move.sh` and every `#13199` comment/receipt MUST obey a closed `say`-grammar allowlist emitting ONLY `key_class`, opaque `index`, `key_hash_prefix=<8-hex>`, `bytes`, `sha256`, `etag`, `manifest`, aggregate counts, `key_prefix=<8-hex>`, and closed-enum verdicts — zero real external contributor logins/IDs, PR numbers, `comment_body`, `override_reason`, raw JSON payloads, full object keys, full access key IDs, or raw Cloudflare Audit Logs.
- All 5 `docs/legal/**` CI gates (`lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `check-tc-document-sha.sh`, `legal-doc-consistency.test.ts`, `EXPECTED_COUNT`), `scripts/lint-encryption-posture.py`, `scripts/lint-subprocessors-parity.py`, `apps/cla-evidence/infra/main.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, and `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` MUST pass.
- Run `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit; obtain `soleur:legal:clo` v1 counsel-review attestation (`knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md`) before merge.

### TR3: Three-Branch Rollback & Scope Guard (`P6-8`)

- Runbook `## P6` MUST specify Branch `A`/`A2` (pre-T0 before/after Lock Rule), Branch `B` (post-T0 `before-boundary`, explicitly naming the operator-authorized temporary `enabled=false` Lock Rule toggle on Soleur), and Branch `C` (`after-boundary`/`unknown`: HALT and FIX FORWARD only).
- Zero modifications to P7 shared legacy surfaces (`apps/web-platform/infra/variables.tf` `var.cf_r2_account_id`, `apps/web-platform/infra/main.tf` `cloudflare.r2`, `scripts/check-cloudflare-token-drift.sh`, `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`).
