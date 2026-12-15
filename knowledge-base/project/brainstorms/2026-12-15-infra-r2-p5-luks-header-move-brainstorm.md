---
title: "Epic #13199 P5 — Move LUKS header escrow R2 buckets to the Soleur Cloudflare account"
date: 2026-12-15
status: complete
epic: "#13199"
branch: feat-13199-p5-luks-header-r2-move
pr: "#14210"
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Epic #13199 P5 — Move LUKS Header Escrow R2 Buckets to the Soleur Account

## User-Brand Impact

- **Artifact:** The two LUKS2 header escrow R2 buckets (`soleur-workspaces-luks-header` for web-1 `/workspaces` and `soleur-workspaces-luks-header-web` for web-class hosts), their Doppler credential/endpoint wiring (`soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web`), and the zero-SSH LUKS header restore proof from the Soleur account.
- **Vector:** Silent failure — corrupted, missing, or unrestorable header copy on the Soleur bucket, or mismatched endpoint/token pair leaving newly provisioned web-class hosts at `escrow=missing` (withholding soak markers and causing permanent loss of uncommitted founder `/workspaces` state if a volume header later corrupts). Loud failure — an unintended CI deployment recreating `random_password.workspaces_luks{,_web}` or rotating `WORKSPACES_LUKS_KEY`, preventing live `/workspaces` mounts from unlocking on next start and causing a platform outage and permanent data loss.
- **Threshold:** `single-user incident`

## What We're Building

Phase P5 of Epic #13199 moves the two LUKS2 header escrow R2 buckets from the legacy Cloudflare account (`4d5ba6f096b2686fbdd404167dd4e125`) to the Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`), following the shared fence-by-revocation and digest-verification model established by P3 (PR #14068) and P4 (PR #14137):

1. **Dedicated P5 migration & restore-proof wrapper (`scripts/r2-luks-header-move.sh` + `plugins/soleur/test/r2-luks-header-move.test.sh`):** Dynamic `ListObjectsV2` discovery of `workspaces-luks-header-<uuid>.img` objects in both buckets, streaming copy with SHA-256 + ETag + byte-size verification, 4-target C4 cross-bucket negative scope probes (also closing `#9377` C1), zero-SSH non-root `/dev/shm` `cryptsetup luksHeaderRestore` + `luksDump` + `open --test-passphrase` restore proof (pre-cutover gate and post-cutover live proof), leak-free Doppler overwrite with real CLI activity verification (avoiding `#14209`'s `$`-anchor bug), and bounded `say`-grammar output meeting CLO public-repo redaction rules.
2. **Terraform endpoint & bucket-reference cutover (`apps/web-platform/infra/workspaces-luks-header.tf` and `workspaces-luks-header-web.tf`):** Repoint `local.r2_s3_endpoint` in place from `var.cf_r2_account_id` to `var.cf_account_id`, repoint both `WORKSPACES_HEADER_BUCKET` Doppler secrets to `cloudflare_r2_bucket.workspaces_luks_header{,_web}_soleur.name`, keep both legacy `cloudflare_r2_bucket` resources (`prevent_destroy = true`), `var.cf_r2_account_id`, and `cloudflare.r2` untouched until P7, and update the pinned suites (`workspaces-luks-header.test.sh` H2 + new mutation-tested `H21`, `workspaces-luks-header-web.test.sh` W2) while leaving `r2-soleur-account.test.sh` untouched and green.
3. **Runbook, ADR, posture ledger, and legal/compliance records:** Extend `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` with `## P5: the LUKS header-escrow buckets`, append a merge-conditioned P5 addendum to `ADR-329`, update `scripts/encryption-posture-ledger.json` (all 4 LUKS header bucket rows + `hcloud_volume.workspaces` restore clause), update `knowledge-base/legal/article-30-register.md` and `knowledge-base/legal/compliance-posture.md` (append-only, merge-conditioned), update `knowledge-base/engineering/architecture/diagrams/model.c4`, and file one combined T+30 legacy deletion issue covering both legacy buckets.
4. **Live fence-day execution & receipt:** Execute the operator-authorized mints (4 tokens into `soleur-infra-privileged/prd_r2_move_13199` via `scripts/r2-mint-receive.py`), copy, digest verify, pre-cutover restore proof, legacy S3 pair revocations (explicitly refusing `bb4a334a` / `CF_API_TOKEN_R2`), live Doppler S3 credential overwrites, P5 PR merge + `apply-web-platform-infra.yml` push-apply (`resource_deletes=0`, `luks_passphrase_rotations=0`), post-cutover live restore proof, and redacted P5 receipt on `#13199`.

## Why This Approach

Three approaches were evaluated before binding CTO rulings `P5-1`..`P5-7`:

| Approach | Summary | Tradeoffs | Verdict |
|---|---|---|---|
| **A. Dedicated `scripts/r2-luks-header-move.sh` + in-place `local.r2_s3_endpoint` repoint + non-root `/dev/shm` restore proof (Recommended)** | Purpose-built binary LUKS2 move/verify/restore wrapper; repoint `local.r2_s3_endpoint` to `var.cf_account_id` and bucket refs to `*_soleur.name`; stage mints in `soleur-infra-privileged/prd_r2_move_13199`; keep legacy TF buckets until P7 T+30. | Duplicates ~150 lines of curl/SigV4 plumbing from `r2-state-move.sh` (both retire in P7), but zero regression risk to P3/P4 tooling, zero `r2-soleur-account.test.sh` G4 churn, zero `sudo`/SSH, and proven non-root `cryptsetup 2.8.9` `/dev/shm` round-trip (`pos_rc=0`, `neg_rc=2`). | **Selected (Ruled by CTO agent, 2026-12-15: `P5-1`..`P5-7`)** |
| **B. Extend `scripts/r2-state-move.sh` with `--group luks-header` + add `local.r2_soleur_s3_endpoint`** | Reuse P3/P4 wrapper and introduce a new Soleur-named endpoint local. | Bloats 1,406-line JSON-state wrapper with binary `cryptsetup`/multi-bucket logic (risks P3/P4 CLI drift), and naming `r2_soleur_s3_endpoint` directly trips `r2-soleur-account.test.sh` G4 `(b')` identifier census. | **Rejected (`P5-1`, `P5-2`)** |
| **C. Immediate `removed {}` of legacy buckets in P5 + post-cutover-only restore proof** | Drop legacy `cloudflare_r2_bucket` blocks in P5 and test restore only after swapping live creds. | Loses Terraform/guard tracking during the 30-day retention window and risks revoking legacy S3 pairs before proving the Soleur copies are restorable. | **Rejected (`P5-3`, `P5-5`)** |

## Key Decisions

All 7 technical forks were ruled by `soleur:engineering:cto` (`hr-technical-fork-is-not-an-operator-question`); legal boundaries were set by `soleur:legal:clo`; scope and user-impact posture were set by `soleur:product:cpo`. Full rationale and dissent records live in `knowledge-base/project/specs/feat-13199-p5-luks-header-r2-move/decision-challenges.md`.

| Decision | Owner / Authority | Ruling |
|---|---|---|
| **P5-1 Wrapper architecture** | Ruled by CTO agent, 2026-12-15 | Dedicated `scripts/r2-luks-header-move.sh` + `plugins/soleur/test/r2-luks-header-move.test.sh` + `## P5` section in `r2-soleur-account-move-13199.md`. Keep `scripts/r2-state-move.sh` untouched. Both retire in P7. |
| **P5-2 Terraform wiring** | Ruled by CTO agent, 2026-12-15 | Repoint `local.r2_s3_endpoint` in place (`workspaces-luks-header.tf`) from `var.cf_r2_account_id` to `var.cf_account_id`. Repoint `WORKSPACES_HEADER_BUCKET` in both files to `cloudflare_r2_bucket.workspaces_luks_header{,_web}_soleur.name`. Keep `var.cf_r2_account_id`, `cloudflare.r2`, `r2-soleur-account.tf`, and `r2-soleur-account.test.sh` untouched until P7. Update `workspaces-luks-header.test.sh` (`H2` + new mutation-tested `H21`) and `workspaces-luks-header-web.test.sh` (`W2`). |
| **P5-3 Zero-SSH restore proof** | Ruled by CTO agent, 2026-12-15 (verified live on local workstation `cryptsetup 2.8.9` `/dev/shm`: `src_uuid_eq_dst=yes pos_rc=0 neg_rc=2`) | Non-root RAM-only `/dev/shm` (`0700`, `tmpfs` asserted, `EXIT`/`INT`/`TERM` shred+rm trap) `luksHeaderRestore --batch-mode --disable-locks` + `luksDump --disable-locks` (`Version: 2`, `aes-xts-plain64`, UUID == key UUID) + `open --test-passphrase --disable-locks --key-file -` (positive + wrong-passphrase negative control rc `2`). Run TWICE: pre-cutover gate (staged creds) AND post-cutover live proof (live `soleur/prd_workspaces_luks{,_web}` creds + TF-applied endpoint). |
| **P5-4 Staging, token ID & cutover order** | Ruled by CTO agent, 2026-12-15 | Stage 4 tokens in `soleur-infra-privileged/prd_r2_move_13199` (never `soleur`) via `python3 -I scripts/r2-mint-receive.py`. Identify legacy S3 pairs by 8-hex prefix from `soleur/prd_workspaces_luks{,_web}`, explicitly refusing `bb4a334a` (`CF_API_TOKEN_R2`). Run 4-target C4 cross-bucket negative probes per Soleur pair (closes `#9377` C1). Cutover order: copy+verify → pre-cutover scope+restore proof → T0 revoke legacy S3 pairs → re-verify → overwrite Doppler S3 creds (secret-first) → live scope probe + teardown staging → merge P5 PR + push-apply → post-cutover live restore proof + receipt. |
| **P5-5 Legacy TF buckets & T+30 issue** | Ruled by CTO agent, 2026-12-15 + CLO L5 | Keep legacy `cloudflare_r2_bucket.workspaces_luks_header{,_web}` in Terraform (`prevent_destroy = true`) until P7 (`removed { lifecycle { destroy = false } }`). File ONE combined T+30 deletion issue before T0 gated on a fresh Soleur `restore-proof`, CTO D9-amended lifecycle re-read, `KeyCount=0` verify, P7 script retirement, and CLO L5 register updates. |
| **P5-6 Multi-object restore policy** | Ruled by CTO agent, 2026-12-15 | Strict key-shape allowlist (`^workspaces-luks-header-<uuid>\.img$`; any other key fails closed). Copy + SHA-256/ETag verify + `luksHeaderRestore`/`luksDump` + negative control on EVERY object `1..N`. Passphrase pass bar: `matched_count == 1` when `N == 1`; `matched_count >= 1` when `N > 1`, with any non-matching object required to exit specifically rc `2` (`passphrase_test=mismatch`, historical header preserved verbatim) and any other non-zero exit failing closed. |
| **P5-7 Rollback & `#14209` scope** | Ruled by CTO agent, 2026-12-15 | 3-branch rollback enforcing CTO P4-28 (revert P5 PR + push-apply BEFORE deleting Soleur copies; never repoint back on `after-boundary`). P5 script uses project+config-delimited Doppler activity regex (`secrets in <cfg> of soleur project `); `#14209` on `scripts/r2-p4-fence.sh` stays out of scope for P5. |
| **CTO P4-22 passphrase invariant** | Inherited from P4 | Hard never-apply rule if any plan/drift shows create/replace of `random_password.*luks*` or create/update/replace of `doppler_secret.*luks*_key` (`luks_passphrase_rotations` MUST be `0`). |
| **Legal, ledger & public redaction** | Ruled by CLO agent, 2026-12-15 | Append-only, merge-conditioned updates to `article-30-register.md`, `compliance-posture.md` (preserving Vendor table cols 1–4), `scripts/encryption-posture-ledger.json` (4 bucket rows + `hcloud_volume.workspaces`), and `ADR-329`. Keep `#7671`, `#9948`, `#9949`, `#7992`, `#14038` OPEN. No `docs/legal/*` edits. Run `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit; CLO v1 attestation in `knowledge-base/legal/audits/` before merge. Public `#13199` receipts forbid raw headers, `luksDump`, salts/digests, passphrases, full key IDs, and full LUKS UUIDs/object keys (emit only opaque `index`, `uuid_prefix=<8-hex>`, `bytes`, `sha256`, `etag`, closed-enum verdicts). P6 (`soleur-cla-evidence`) strictly out of scope. |
| **UI surfaces** | Verified (`ui-surface-terms.md`) | None (pure infra/ops cutover). Phase 3.55 Visual Design genuinely skips. |

### Operator Authorizations (Fence Day — Non-Delegable)

1. Create `soleur-infra-privileged/prd_r2_move_13199` and mint the 4 R2 API tokens into it via `python3 -I scripts/r2-mint-receive.py` (+ quote token rows).
2. Revoke ONLY the 2 legacy bucket-scoped S3 tokens matching `<old_web1_prefix>` and `<old_web_prefix>` (never `bb4a334a`).
3. Authorize/execute overwriting `WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY` + `WORKSPACES_HEADER_R2_ACCESS_KEY_ID` in `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web`.
4. Delete the 2 temporary 1-day legacy Object Read tokens in the Cloudflare dashboard.
5. Explicit merge go on the P5 PR via `soleur:ship`.

## Open Questions

All P5 design decisions are resolved (CTO `P5-1`..`P5-7`, CLO, CPO). The following adjacent items are explicitly **parked (out of scope)** with existing OPEN GitHub issues:

- **P6 (`soleur-cla-evidence` 10-year object lock + `#14141` `cla_evidence_state_write`)** *(out of scope)* — requires its own CLO Gate A clearance before any copy (CLO L6d, `#7668`, `#13199`).
- **P7 (cleanup & legacy account closure `#13201`)** *(out of scope)* — removes `cf_r2_account_id`, `cloudflare.r2`, legacy bucket `removed {}` blocks, `r2-legacy-endpoint-shrink.test.ts`, `scripts/r2-state-move.sh`, `scripts/r2-p4-fence.sh`, `scripts/r2-luks-header-move.sh`, and executes T+30 deletions (`#14104` >= 2027-01-13, `#14140` >= 2027-01-14, plus P5's T+30 issue).
- **`#14209` (`scripts/r2-p4-fence.sh` Doppler activity regex)** *(out of scope — tracked in OPEN `#14209`)* — P5 avoids the bug in its own wrapper; patching P4's script lands separately so P5 revert surface stays clean.
- **`#14142` (durable LUKS passphrase guard), `#14143` (Art. 30(1)(c) shared-state roots), `#14169` (`r2-state-move.sh` PII allowlist)** *(out of scope — tracked in OPEN issues)*.
- **`#7671` (LUKS header Art. 4(1) classification), `#9948` (passphrase-loss recovery), `#9949` (`escrow=missing` re-escrow), `#7992` (R2 versioning), `#14038` (Cloudflare DPA snapshot EC-1)** *(out of scope — tracked in OPEN issues, remain OPEN through P5)*.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

**Summary:** `soleur:engineering:cto` assessed runtime blast radius as low (live reopen and daily `luks-monitor.sh` never read R2) and recovery-integrity risk as high, then issued binding rulings `P5-1`..`P5-7`: dedicated `scripts/r2-luks-header-move.sh`, in-place repoint of `local.r2_s3_endpoint` to `var.cf_account_id` + bucket refs to `*_soleur.name` (preserving `r2-soleur-account.test.sh` G4 and `workspaces-luks-header-web.test.sh` W3, zero `luks_passphrase_rotations`), dual pre-/post-cutover non-root `/dev/shm` `cryptsetup` restore proof (verified locally on `cryptsetup 2.8.9`), staging under `soleur-infra-privileged/prd_r2_move_13199`, 4-target C4 negative scope probes, legacy TF buckets kept until P7 T+30, multi-object `matched_count >= 1` (rc `2`-only mismatch) policy, and CTO P4-28 rollback ordering.

### Legal

**Summary:** `soleur:legal:clo` confirmed P5 engages GDPR Art. 32(1)(a)/(b)/(c) and Art. 30(1) while leaving `#7671` (Art. 4(1) LUKS header classification) OPEN, prescribed append-only merge-conditioned updates to `article-30-register.md`, `compliance-posture.md`, `scripts/encryption-posture-ledger.json`, and `ADR-329` (zero `docs/legal/*` edits), required `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit plus CLO v1 attestation before merge, set strict public-repo redaction rules for `#13199` receipts (opaque indices + 8-hex UUID prefixes only), and confirmed P6 (`soleur-cla-evidence`) stays strictly outside P5 pending CLO Gate A clearance.

### Product

**Summary:** `soleur:product:cpo` affirmed the `single-user incident` brand-survival threshold (silent header corruption/unrestorability or `escrow=missing` breaks encrypted `/workspaces` recovery; loud passphrase rotation locks live volumes), confirmed zero UI/user-facing surfaces, and enforced tight scope discipline under Program Governance's soft freeze (P5 only; defer P6, P7, `#14142`, `#14143`, and `#14209`).

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
