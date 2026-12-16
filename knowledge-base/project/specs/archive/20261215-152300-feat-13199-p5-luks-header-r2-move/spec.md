---
feature: feat-13199-p5-luks-header-r2-move
epic: "#13199"
lane: cross-domain
brand_survival_threshold: single-user incident
status: draft
date: 2026-12-15
brainstorm: knowledge-base/project/brainstorms/2026-12-15-infra-r2-p5-luks-header-move-brainstorm.md
decision_challenges: knowledge-base/project/specs/feat-13199-p5-luks-header-r2-move/decision-challenges.md
---

# Feature: Epic #13199 P5 — Move LUKS Header Escrow R2 Buckets to the Soleur Account

## Problem Statement

After P1–P4 of Epic #13199, both Terraform state groups (`soleur-terraform-state-privileged` and `soleur-terraform-state`) live on the Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`), and both target LUKS header escrow buckets (`cloudflare_r2_bucket.workspaces_luks_header_soleur` and `cloudflare_r2_bucket.workspaces_luks_header_web_soleur`) are provisioned there (`apps/web-platform/infra/r2-soleur-account.tf`). However, the live LUKS2 header backup objects, bucket-scoped R2 S3 tokens (`soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web`), and Terraform-managed `WORKSPACES_HEADER_BUCKET` / `WORKSPACES_HEADER_R2_ENDPOINT` secrets still point to the legacy Cloudflare account (`4d5ba6f096b2686fbdd404167dd4e125`), and no LUKS header restore has yet been proven from the Soleur-account buckets.

## Goals

- Copy every valid `workspaces-luks-header-<uuid>.img` object from legacy `soleur-workspaces-luks-header` and `soleur-workspaces-luks-header-web` to the same-named buckets on Soleur account `66d4f93f7397f196544e9fe84c3557c2` with byte-size, SHA-256, and ETag parity proofs.
- Prove LUKS2 header restoreability from both Soleur buckets via a zero-SSH, non-root, RAM-only `/dev/shm` `cryptsetup luksHeaderRestore` + `luksDump` + `open --test-passphrase` (positive + wrong-passphrase negative control) both before revoking legacy S3 pairs and after live cutover (satisfying Epic #13199 "Done when: a LUKS header restore is proven from the new bucket").
- Repoint Terraform (`workspaces-luks-header.tf`, `workspaces-luks-header-web.tf`) and live Doppler credentials (`soleur/prd_workspaces_luks`, `soleur/prd_workspaces_luks_web`) to the Soleur buckets and bucket-scoped R2 S3 pairs with 4-target C4 cross-bucket negative scope proofs (closing `#9377` C1) and zero LUKS passphrase mutations (CTO P4-22 / `luks_passphrase_rotations=0`).
- Update the runbook, `ADR-329`, `scripts/encryption-posture-ledger.json`, `article-30-register.md`, `compliance-posture.md`, and `model.c4` (append-only, merge-conditioned), file one combined T+30 legacy deletion issue, and post a redacted P5 receipt on `#13199`.

## Non-Goals

- Moving `soleur-cla-evidence` or touching `apps/cla-evidence/**` / `#14141` (P6, separately gated on CLO Gate A clearance).
- Removing `var.cf_r2_account_id`, `provider "cloudflare" { alias = "r2" }`, legacy `cloudflare_r2_bucket.workspaces_luks_header{,_web}` resources, `r2-legacy-endpoint-shrink.test.ts`, or `scripts/r2-state-move.sh` / `r2-p4-fence.sh` / `r2-luks-header-move.sh` (P7 cleanup after T+30 gates).
- Fixing `#14209` in `scripts/r2-p4-fence.sh` (handled in its own PR; P5 avoids the bug in its own wrapper).
- Implementing `#14142`, `#14143`, `#14169`, or resolving `#7671`, `#9948`, `#9949`, `#7992`, `#14038` (all remain OPEN).
- Any UI or `docs/legal/*` public-page changes.

## Functional Requirements

### FR1: Dedicated P5 Move, Verify, Scope-Probe & Restore-Proof Wrapper (`P5-1`, `P5-3`, `P5-6`)

Provide `scripts/r2-luks-header-move.sh` (and its deterministic test suite `plugins/soleur/test/r2-luks-header-move.test.sh` registered in CI) supporting:
- Untruncated `ListObjectsV2` inventory on both `soleur-workspaces-luks-header` (web-1) and `soleur-workspaces-luks-header-web` (web-class), fail-closed on `IsTruncated=true`, empty legacy listing, non-empty pre-copy Soleur listing, or any key not matching `^workspaces-luks-header-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.img$`.
- Lexicographic opaque indexing (`index=1..N`), streaming legacy→Soleur copy (`If-None-Match: *`, `Content-MD5`), dual-side re-download verification (`bytes`, `sha256`, `etag`, deterministic `manifest`), and `delete-destination` rollback mode (requiring legacy `sha256` equality before any DELETE, ending `KeyCount=0`).
- `key-prefixes` and `probe-legacy` (`--expect open|refused`, `--poll`) explicitly refusing `bb4a334a` (`CF_API_TOKEN_R2`).
- `probe-scope` asserting HTTP `200` on own Soleur bucket and HTTP `401`/`403` (with `date_check`) against all 4 negative targets per pair: (1) legacy account + own bucket name, (2) sibling Soleur LUKS header bucket, (3) Soleur `soleur-terraform-state`, (4) Soleur `soleur-terraform-state-privileged`.
- `restore-proof` executing inside a `0700` RAM-only `/dev/shm` scratch dir (`tmpfs` verified, `EXIT`/`INT`/`TERM` shred+rm trap): `luksHeaderRestore --batch-mode --disable-locks` onto a sparse file, `luksDump --disable-locks` (`Version: 2`, `aes-xts-plain64`, UUID == object-key UUID), `open --test-passphrase --disable-locks --key-file -` (stdin only) positive + wrong-passphrase negative control (`rc=2`). Pass bar: structural restore + dump + negative control on EVERY `1..N`; `matched_count == 1` when `N == 1`, `matched_count >= 1` when `N > 1` with any mismatch required to exit specifically `rc=2` (`passphrase_test=mismatch`) and any other non-zero exit failing closed.
- Live Doppler overwrite helper writing `WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY` first and `WORKSPACES_HEADER_R2_ACCESS_KEY_ID` second into `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web`, verifying write timestamps via `doppler activity --json` using the project+config-delimited regex `secrets in <cfg> of soleur project ` (avoiding `#14209` and prefix collision between `prd_workspaces_luks` and `prd_workspaces_luks_web`).

### FR2: Terraform Endpoint & Bucket-Reference Repoint (`P5-2`, `P5-5`)

- Update `apps/web-platform/infra/workspaces-luks-header.tf` so `local.r2_s3_endpoint = "https://${var.cf_account_id}.r2.cloudflarestorage.com"` and `doppler_secret.workspaces_luks_header_bucket.value = cloudflare_r2_bucket.workspaces_luks_header_soleur.name`.
- Update `apps/web-platform/infra/workspaces-luks-header-web.tf` so `doppler_secret.workspaces_luks_web_header_bucket.value = cloudflare_r2_bucket.workspaces_luks_header_web_soleur.name` (continuing to consume `local.r2_s3_endpoint`).
- Keep `cloudflare_r2_bucket.workspaces_luks_header`, `cloudflare_r2_bucket.workspaces_luks_header_web` (`prevent_destroy = true`), `var.cf_r2_account_id`, `provider "cloudflare" { alias = "r2" }`, `r2-soleur-account.tf`, and `r2-soleur-account.test.sh` untouched.
- Update `apps/web-platform/infra/workspaces-luks-header.test.sh` (`H2` + new mutation-tested `H21` pinning `local.r2_s3_endpoint` to `var.cf_account_id`) and `apps/web-platform/infra/workspaces-luks-header-web.test.sh` (`W2`).

### FR3: Runbook, ADR-329, Posture Ledger, Legal Registers & Architecture Diagram (`P5-1`, `P5-5`, CLO L1–L6)

- Extend `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` with `## P5: the LUKS header-escrow buckets` covering pre-flight, staging/mints, copy+verify, pre-cutover restore proof, T0 revoke, live Doppler overwrite, merge + push-apply, post-cutover live restore proof, 3-branch rollback (`P5-7`), and `#13199` progress/receipt grammar.
- Append merge-conditioned `### 2026-12-15 (#13199 P5)` addendum to `ADR-329`.
- Update `scripts/encryption-posture-ledger.json` (all 4 LUKS header bucket rows + `hcloud_volume.workspaces` restore qualification; pass `scripts/lint-encryption-posture.py`).
- Append merge-conditioned updates to `knowledge-base/legal/article-30-register.md` (PA-1 §(e), PA-2 Residual R4, Cloudflare vendor row) and `knowledge-base/legal/compliance-posture.md` (top comment, `last_updated`, Cloudflare row col 5 only, Hetzner R4, T-1 `#5274`). Keep `#7671`, `#9948`, `#9949`, `#7992`, `#14038` OPEN; zero edits to `docs/legal/*`.
- Update `knowledge-base/engineering/architecture/diagrams/model.c4` (and regenerated/synced `model.likec4.json` if checked by CI) to reflect Soleur-account LUKS header escrow after P5.

### FR4: Pre-Fence T+30 Issue, Fence-Day Execution & Receipt (`P5-4`, `P5-5`, `P5-7`)

- File one combined T+30 deletion issue covering both legacy buckets before T0 (gated on fresh Soleur `restore-proof`, D9-amended lifecycle re-read, `KeyCount=0` verify, P7 script retirement, and CLO L5 register updates).
- Execute the operator-authorized fence sequence (`P5-4`), verify push-apply (`resource_deletes=0`, `luks_passphrase_rotations=0`), run post-cutover live `restore-proof` + `scripts/check-web-host-escrow-config.sh --live`, post the redacted P5 receipt on `#13199`, and populate the earliest T+30 date in the T+30 issue.

## Technical Requirements

### TR1: Credential & Memory Hardening (`P5-1`, `P5-3`, `P5-4`)

- `scripts/r2-luks-header-move.sh` MUST enforce xtrace refusal + `-p` ahead of `set -euo pipefail`, `BASH_XTRACEFD` refusal, bash >= 5.0 check, `ulimit -c 0`, `TZ=UTC0`, `-K /dev/fd/N` curl credential delivery, absolute tool paths (`/usr/bin/curl`, `/usr/bin/cryptsetup`, `/usr/bin/sha256sum`, `/usr/bin/md5sum`, `/usr/bin/jq`), and staging strictly inside `soleur-infra-privileged/prd_r2_move_13199` via `python3 -I scripts/r2-mint-receive.py`.
- Zero header or passphrase bytes ever written to persistent disk, argv, stdout, stderr, or git worktree; `/dev/shm` `tmpfs` check mandatory before `restore-proof`.

### TR2: Terraform Safety Invariants (`P5-2`, CTO P4-22)

- Plan/apply against `apps/web-platform/infra` MUST produce `luks_passphrase_rotations=0`, `resource_deletes=0`, zero create/replace of `random_password.*luks*`, zero create/update/replace of `doppler_secret.*luks*_key`, and exactly 2 in-place `update` actions (`doppler_secret.workspaces_luks_header_r2_endpoint` and `doppler_secret.workspaces_luks_web_header_r2_endpoint`).
- All registered infra suites (`apps/web-platform/infra/run-registered-suites.sh`), `terraform test`, `scripts/lint-encryption-posture.py`, `scripts/check-web-host-escrow-config.sh --static`, and `plugins/soleur/test/terraform-target-parity.test.ts` MUST pass.

### TR3: Public-Repo Redaction & Compliance Gates (CLO)

- Every stdout line emitted by `scripts/r2-luks-header-move.sh` and every `#13199` comment/receipt MUST obey a closed `say`-grammar allowlist: never emit raw headers, `luksDump`, keyslot salts/digests, passphrases, full R2 key IDs, or full LUKS UUIDs/object keys (emit only opaque `index`, `uuid_prefix=<8-hex>`, `bytes`, `sha256`, `etag`, and closed-enum verdicts).
- Run `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit; obtain `soleur:legal:clo` v1 counsel-review attestation in `knowledge-base/legal/audits/` before merge.
- No SSH anywhere in scripts or runbooks (`hr-no-ssh-fallback-in-runbooks`).
