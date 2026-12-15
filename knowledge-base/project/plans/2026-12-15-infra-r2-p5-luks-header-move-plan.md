---
title: "infra(r2): #13199 P5 — move LUKS header escrow buckets to the Soleur Cloudflare account"
type: feat
date: 2026-12-15
slug: infra-r2-p5-luks-header-move
branch: feat-13199-p5-luks-header-r2-move
issue: 13199
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
brainstorm: knowledge-base/project/brainstorms/2026-12-15-infra-r2-p5-luks-header-move-brainstorm.md
spec: knowledge-base/project/specs/feat-13199-p5-luks-header-r2-move/spec.md
decision_challenges: knowledge-base/project/specs/feat-13199-p5-luks-header-r2-move/decision-challenges.md
---

# Plan: #13199 P5 — Move LUKS Header Escrow R2 Buckets to the Soleur Account

## Overview

Move the two LUKS2 header escrow R2 buckets (`soleur-workspaces-luks-header` for web-1 `/workspaces` and `soleur-workspaces-luks-header-web` for web-class hosts) from the legacy Cloudflare account (`4d5ba6f096b2686fbdd404167dd4e125`) to the Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`), following the shared fence-by-revocation and digest-verification model in `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` and binding CTO rulings `P5-1`..`P5-7` (`decision-challenges.md`).

Both target Soleur-account buckets already exist in `apps/web-platform/infra/r2-soleur-account.tf` (`cloudflare_r2_bucket.workspaces_luks_header_soleur` and `cloudflare_r2_bucket.workspaces_luks_header_web_soleur`). This phase ships:
1. A dedicated, hardened migration, scope-probe, and zero-SSH non-root `/dev/shm` restore-proof wrapper (`scripts/r2-luks-header-move.sh`) with deterministic unit + real `cryptsetup` synthetic round-trip tests (`plugins/soleur/test/r2-luks-header-move.test.sh`), registered in `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.
2. In-place Terraform repointing of `local.r2_s3_endpoint` (to `var.cf_account_id`) and both `WORKSPACES_HEADER_BUCKET` Doppler secrets (to `cloudflare_r2_bucket.workspaces_luks_header{,_web}_soleur.name`) in `apps/web-platform/infra/workspaces-luks-header.tf` and `apps/web-platform/infra/workspaces-luks-header-web.tf`, plus updated test pins (`workspaces-luks-header.test.sh` `H2` + new mutation-tested `H21`, `workspaces-luks-header-web.test.sh` `W2`), while preserving legacy `cloudflare_r2_bucket.workspaces_luks_header{,_web}`, `var.cf_r2_account_id`, `cloudflare.r2`, `r2-soleur-account.tf`, and `r2-soleur-account.test.sh` untouched until P7.
3. Runbook (`## P5`), ADR-329 addendum, `scripts/encryption-posture-ledger.json`, C4 diagram (`model.c4` + `model.likec4.json`), and append-only merge-conditioned legal/compliance updates (`article-30-register.md`, `compliance-posture.md`, CLO v1 attestation in `knowledge-base/legal/audits/`).
4. Pre-fence T+30 legacy deletion issue, operator-authorized fence-day cutover, dual (pre-cutover + post-cutover) LUKS header restore proof from the Soleur buckets, and redacted receipt on `#13199`.

## User-Brand Impact

- **If this lands broken, the user experiences:** Silent failure — corrupted, missing, or unrestorable LUKS2 header copies on the Soleur buckets, or mismatched endpoint/token pairs leaving newly provisioned web-class hosts at `escrow=missing` (withholding soak markers and causing permanent loss of uncommitted founder `/workspaces` state if a volume header later corrupts). Loud failure — an unintended CI deployment recreating `random_password.workspaces_luks{,_web}` or rotating `WORKSPACES_LUKS_KEY`, preventing live `/workspaces` mounts from unlocking on next start and causing a platform outage and permanent data loss.
- **If this leaks, the user's data is exposed via:** Unredacted LUKS2 header bytes, keyslot parameters, full volume UUIDs, passphrases, or R2 S3 credentials reaching disk, CI logs, or public `#13199` comments, or an over-scoped R2 token allowing cross-bucket access to `soleur-terraform-state` / `soleur-terraform-state-privileged` (which hold passphrases in Terraform state, collapsing ADR-119 C4 separation).
- **Brand-survival threshold:** `single-user incident`
- **Review-time gate:** `soleur:engineering:review:user-impact-reviewer` will be invoked automatically by `soleur:review` (conditional-agent block for `single-user incident`). CPO sign-off is carried forward from the 2026-12-15 brainstorm (`soleur:product:cpo`) and confirmed in `## Domain Review`.

## Research Insights

### Premise Validation (Phase 0.6)

- **Epic `#13199`:** OPEN; P1–P4 DONE (`#14068` P3 merged, `#14137` P4 merged at `b6a9003d69`). Collision pre-check (`collision-precheck.sh 13199`): PR `#14210` (this branch's draft PR) and PR `#13857` (unrelated credential-broker PR that received a P4 sentry rebase comment; zero file overlap).
- **Target buckets on `origin/main` (`eb7e9018a4`):** `cloudflare_r2_bucket.workspaces_luks_header_soleur` and `workspaces_luks_header_web_soleur` exist in `apps/web-platform/infra/r2-soleur-account.tf` (`provider = cloudflare.r2_soleur`, `account_id = var.cf_account_id`, `location = "WEUR"`, `prevent_destroy = true`) and in `.github/workflows/apply-web-platform-infra.yml` `-target=` allowlist alongside all 4 `WORKSPACES_HEADER_*` `doppler_secret`s.
- **Legacy token trap verified:** `bb4a334a` (`soleur-workspaces-luks-header-r2`) is `CF_API_TOKEN_R2` in `soleur-r2-account-tokens/prd` (provider `cloudflare.r2`, required until P7), NOT a bucket-scoped S3 escrow pair. Legacy S3 pairs live in `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web` under `WORKSPACES_HEADER_R2_ACCESS_KEY_ID` / `_SECRET_ACCESS_KEY`.
- **Non-root `cryptsetup 2.8.9` `/dev/shm` probe verified live:** On this workstation (`/usr/bin/cryptsetup` 2.8.9, 16G `tmpfs` `/dev/shm`), synthetic `luksFormat` → `luksHeaderBackup` → `luksHeaderRestore --batch-mode --disable-locks` → `luksDump --disable-locks` → `open --test-passphrase --disable-locks --key-file -` returned `src_uuid_eq_dst=yes pos_rc=0 neg_rc=2` with zero `sudo`, zero `losetup`, and zero disk writes.
- **Open follow-ups verified:** `#14209`, `#14140`, `#14104`, `#14141`, `#14142`, `#14143`, `#14169`, `#7671`, `#9948`, `#9949`, `#7992`, `#14038` are all OPEN.

### Property List & Cut List (Phase 0.6b)

**Property List:**
1. Every valid `workspaces-luks-header-<uuid>.img` object from both legacy buckets exists byte-identically (`bytes`, `sha256`, `etag`) in its corresponding Soleur bucket, with zero unexpected keys silently skipped.
2. Every copied Soleur header passes `luksHeaderRestore --batch-mode --disable-locks` + `luksDump --disable-locks` (LUKS2, `aes-xts-plain64`, UUID == key UUID) + wrong-passphrase negative control (`rc=2`) in RAM-only `/dev/shm`, and at least one restored header per bucket unlocks with live `WORKSPACES_LUKS_KEY` (exactly `1` when `N == 1`, `>= 1` with `rc=2`-only historical mismatches when `N > 1`), proven both pre-cutover and post-cutover.
3. Each Soleur bucket-scoped S3 pair returns HTTP `200` on its own Soleur bucket and HTTP `401`/`403` on the legacy account, sibling LUKS header bucket (closing `#9377` C1), `soleur-terraform-state`, and `soleur-terraform-state-privileged`.
4. Terraform push-apply updates only `WORKSPACES_HEADER_R2_ENDPOINT` in `prd_workspaces_luks` and `prd_workspaces_luks_web` (`resource_deletes=0`, `luks_passphrase_rotations=0`, zero passphrase mutations per CTO P4-22), while keeping legacy buckets managed until P7 T+30.
5. Zero header bytes, passphrases, full key IDs, or full LUKS UUIDs leak to disk, CI logs, or public `#13199` receipts.
6. Runbook, ADR-329, encryption-posture ledger, C4 model, and Art. 30 / compliance posture registers accurately record the merge-conditioned P5 state without widening into P6 (`soleur-cla-evidence`) or `docs/legal/*`.

**Cut List:**
- Adding `--group luks-header` to `scripts/r2-state-move.sh` → cut (CTO `P5-1`; dedicated wrapper avoids JSON-state coupling and P3/P4 regression risk).
- Adding a Cloudflare REST `posture-check` mode to `scripts/r2-luks-header-move.sh` → cut (Plan Review mechanical trim; keeps the wrapper pure S3-SigV4 without touching Bearer `bb4a334a`, using runbook Class R `curl -K /dev/fd/N` reads matching P3/P4).
- Adding a `--live` Doppler-CLI ingestion mode inside `restore-proof` → cut (Plan Review mechanical trim; keep `restore-proof` strictly env-driven and assert `WORKSPACES_HEADER_R2_ENDPOINT` when present).
- Creating `local.r2_soleur_s3_endpoint` → cut (CTO `P5-2`; `r2-soleur-account.test.sh` G4 `(b')` bans `r2_soleur` outside `r2-soleur-account.tf`, whereas repointing `local.r2_s3_endpoint` covers both consumers cleanly).
- Creating a separate mint-receiver script → cut (`scripts/r2-mint-receive.py` on `origin/main` already accepts arbitrary `<ACCESS_KEY_NAME> <SECRET_NAME> <project> <config>`).
- Editing `apps/web-platform/infra/r2-soleur-account.tf` comments → cut (keeps `r2-soleur-account.tf` 100% untouched per `P5-2` and `spec.md` FR2).
- Adding `removed {}` for legacy buckets in P5 → cut (CTO `P5-5`; deferred to P7 after T+30 deletion).
- Patching `#14209` in `scripts/r2-p4-fence.sh` → cut (CTO `P5-7`; P5 wrapper uses project+config-delimited regex directly; `#14209` lands in its own PR).

### Key Institutional Learnings & Guard Traps

- `apps/web-platform/infra/r2-soleur-account.test.sh` G4 `(b')`: bans any non-string `r2_soleur` identifier outside `r2-soleur-account.tf` except `var.cf_api_token_r2_soleur` (`main.tf`, `variables.tf`). Referencing `workspaces_luks_header{,_web}_soleur.name` and reusing `local.r2_s3_endpoint` keeps G4 untouched and green.
- `apps/web-platform/infra/workspaces-luks-header-web.test.sh` W3: bans `locals`/`removed`/`moved` and any `var.*` other than `account_id = var.cf_r2_account_id` in `workspaces-luks-header-web.tf`. Keeping `local.r2_s3_endpoint` in `workspaces-luks-header.tf` keeps W3 untouched and green.
- `tests/scripts/lib/destroy-guard-filter-web-platform.jq`: `luks_passphrase_addrs` explicitly excludes `doppler_secret.workspaces_luks{,_web}_header_{bucket,r2_endpoint}`, so in-place endpoint updates pass with `luks_passphrase_rotations=0` and `resource_deletes=0`.
- `#14209` Doppler activity CLI format: emits `Modified secrets in <cfg> of soleur project with <n> updated` — never anchor with `$`; always qualify with `" of soleur project "` so `prd_workspaces_luks` cannot prefix-match `prd_workspaces_luks_web`.
- `plugins/soleur/test/r2-state-move.test.sh` scans the ENTIRE `r2-soleur-account-move-13199.md` file: `vocab` scrapes every `- \`reason\`: \`^(...)$\`` and `- \`verdict\`: \`^(...)$\`` line, and Row 49 requires every `doppler run` line to carry `--no-fallback` and `env -u ... bash --noprofile --norc -p`. Format `## P5` receipt grammar as a Markdown table (never colliding bullet patterns) and run `r2-state-move.test.sh` + `r2-p4-fence.test.sh` after editing the runbook.
- `2026-12-14-r2-p4-review-one-cause-three-seats-and-restated-literals.md`: pin CLI modes/flags against runbook callers; order rollback PR revert + push-apply BEFORE deleting destination objects (CTO P4-28), and preserve Soleur credentials until `delete-destination` completes (P4 post-teardown order).

## Files to Create

1. `scripts/r2-luks-header-move.sh` — hardened P5 LUKS header move, verify, scope-probe, restore-proof, Doppler-overwrite, and rollback-delete wrapper (`P5-1`, `P5-3`, `P5-4`, `P5-6`, `P5-7`).
2. `plugins/soleur/test/r2-luks-header-move.test.sh` — deterministic fake-R2 + fake-Doppler + real non-root `/dev/shm` `cryptsetup` synthetic round-trip + hardening + runbook-parity suite.
3. `knowledge-base/legal/audits/2026-12-15-counsel-review-13199-p5.md` — `soleur:legal:clo` internal v1 counsel-review attestation (produced before merge per `clo.md` §3).

## Files to Edit

1. `apps/web-platform/infra/workspaces-luks-header.tf` — repoint `local.r2_s3_endpoint` to `var.cf_account_id`; repoint `doppler_secret.workspaces_luks_header_bucket.value` to `cloudflare_r2_bucket.workspaces_luks_header_soleur.name`; update header/local comments (`P5-2`).
2. `apps/web-platform/infra/workspaces-luks-header-web.tf` — repoint `doppler_secret.workspaces_luks_web_header_bucket.value` to `cloudflare_r2_bucket.workspaces_luks_header_web_soleur.name`; update header comments (`P5-2`).
3. `apps/web-platform/infra/workspaces-luks-header.test.sh` — update `H2` (predicate + mutation) for `workspaces_luks_header_soleur.name`; add mutation-tested `H21` pinning both `local.r2_s3_endpoint` (`var.cf_account_id`) and `doppler_secret.workspaces_luks_header_r2_endpoint.value = local.r2_s3_endpoint` (`P5-2`).
4. `apps/web-platform/infra/workspaces-luks-header-web.test.sh` — update `W2` (`SECRETS` + mutation) for `workspaces_luks_header_web_soleur.name` (`P5-2`).
5. `scripts/lib/test-affected-paths.sh` — register `plugins/soleur/test/r2-luks-header-move.test.sh` for `scripts/r2-luks-header-move.sh`, `r2-soleur-account-move-13199.md`, and the test file itself.
6. `scripts/suite-durations.tsv` — register floor duration row for `plugins/soleur/test/r2-luks-header-move.test.sh`.
7. `scripts/suite-shard-legs.tsv` — register shard leg row for `plugins/soleur/test/r2-luks-header-move.test.sh`.
8. `scripts/encryption-posture-ledger.json` — update the 4 LUKS header bucket entries (`workspaces_luks_header{,_web}{,_soleur}`) and qualify `hcloud_volume.workspaces` restore clause (CLO, `P5-5`).
9. `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` — add `## P5: the LUKS header-escrow buckets` (steps, Class R checks, 3-branch rollback, `#13199` receipt grammar table, zero SSH).
10. `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md` — append merge-conditioned `### 2026-12-15 (#13199 P5)` addendum.
11. `knowledge-base/engineering/architecture/diagrams/model.c4` and `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — update `cloudflare` description and `hetzner -> cloudflare` edge for P5 Soleur LUKS header escrow, then regenerate `model.likec4.json`.
12. `knowledge-base/legal/article-30-register.md` — append-only merge-conditioned updates in PA-1 §(e), PA-2 Residual R4, and Cloudflare vendor row (CLO L1–L3, L5, L6b–L6c).
13. `knowledge-base/legal/compliance-posture.md` — bump `last_updated`, prepend merge-conditioned top comment, append P5 bracket to Cloudflare col 5 (preserving cols 1–4 verbatim), Hetzner R4, and T-1 `#5274` (CLO L2).

## Open Code-Review Overlap

None. (Queried all open `code-review` issues on 2026-12-15 against all 9 edited target files: 0 matches.)

## Infrastructure (IaC)

### Terraform changes

- **Root:** `apps/web-platform/infra` (existing root, R2 backend `soleur-terraform-state` on Soleur account since P4).
- **Files edited:** `workspaces-luks-header.tf`, `workspaces-luks-header-web.tf` (`r2-soleur-account.tf` stays untouched per `P5-2`).
- **Resources changed:** Zero new resources, zero destroyed resources, zero replaced resources. Exactly 2 in-place `doppler_secret` value updates (`doppler_secret.workspaces_luks_header_r2_endpoint` and `doppler_secret.workspaces_luks_web_header_r2_endpoint`), plus graph-edge-only reference updates on `doppler_secret.workspaces_luks_header_bucket` and `doppler_secret.workspaces_luks_web_header_bucket` (identical bucket name strings → no-op value).
- **Providers & pins:** Existing `cloudflare` (`4.52.7`, aliases `r2` and `r2_soleur`) and `doppler` providers unchanged. No new variables or sensitive inputs added (`hr-tf-variable-no-operator-mint-default`).
- **Non-Terraform R2 S3 pairs:** Cloudflare bucket-scoped R2 API tokens (32-hex ID + 64-hex secret) are not derivable from `cloudflare_api_token` (`2026-05-18-cla-evidence-r2-s3-creds-not-derived.md`) and are already explicitly documented out-of-TF in `workspaces-luks-header.tf` and `workspaces-luks-header-web.tf`. They are staged via `python3 -I scripts/r2-mint-receive.py` into `soleur-infra-privileged/prd_r2_move_13199` and rotated into `soleur/prd_workspaces_luks{,_web}` by `scripts/r2-luks-header-move.sh overwrite-doppler` under explicit `Operator-reserved:` / `Operator-authorizes:` holds.

### Apply path

- Automated push-apply via `.github/workflows/apply-web-platform-infra.yml::apply` upon merge of PR `#14210` (all 8 bucket and secret addresses are already in the per-merge `-target=` list). Zero host re-provisioning, zero downtime (`workspaces-luks-reopen.sh` and `luks-monitor.sh` never read R2).

### Host fan-out

- None (`terraform_data` SSH provisioners are untouched; no running host files or cloud-init templates change).

### Distinctness / drift safeguards

- `dev` vs `prd` unaffected (`prd_workspaces_luks` and `prd_workspaces_luks_web` are production-only branch configs; `scripts/check-web-host-escrow-config.sh --live` enforces absence of `WORKSPACES_LUKS_KEY` and `WORKSPACES_HEADER_R2_*` from `soleur/prd`).
- `destroy-guard-filter-web-platform.jq` enforces non-ackable HALT if `luks_passphrase_rotations > 0` (CTO P4-22).
- `WORKSPACES_HEADER_R2_ENDPOINT` secrets have no `ignore_changes`, so `scheduled-terraform-drift.yml` continuously verifies endpoint alignment after merge.

### Vendor-tier reality check

- Both Soleur R2 buckets are already provisioned and live on Cloudflare's `Soleur` account (`66d4f93f7397f196544e9fe84c3557c2`) within existing R2 quota (3 × 16 MiB = 48 MiB total). No paid-tier upgrade required.

## Observability

```yaml
liveness_signal:
  what: "Daily LUKS at-rest monitor (workspaces-luks-verify.yml + luks-monitor.sh) and web-host escrow preflight/drift checks (scheduled-terraform-drift.yml::drift-check + web-host-escrow-diagnose.yml) plus P5 wrapper restore-proof verdicts"
  cadence: "Daily at 04:41 UTC (workspaces-luks-verify.yml) and 06:00 UTC (scheduled-terraform-drift.yml); on-demand before every web-host birth (web-host-escrow-preflight.sh)"
  alert_target: "Better Stack heartbeat (WORKSPACES_LUKS_HEARTBEAT_URL) and Sentry alert rule workspaces_luks_provision_escrow / drift-check failure notifications"
  configured_in: ".github/workflows/workspaces-luks-verify.yml, .github/workflows/scheduled-terraform-drift.yml, apps/web-platform/infra/sentry/"
error_reporting:
  destination: "Sentry (stage workspaces_luks_provision_escrow on fresh birth failure), GitHub Actions workflow failure logs (apply-web-platform-infra.yml, scheduled-terraform-drift.yml), and bounded say-grammar stdout/stderr from scripts/r2-luks-header-move.sh"
  fail_loud: "destroy-guard-filter-web-platform.jq HALTs on any LUKS passphrase mutation; scripts/r2-luks-header-move.sh exits non-zero on digest mismatch, unexpected key, failed restore-proof, negative-control pass, or cross-bucket scope leak; workspaces-luks-provision.sh emits escrow=missing + Sentry event + withholds soak marker"
failure_modes:
  - mode: "Corrupted, missing, or unrestorable LUKS2 header copy on Soleur bucket"
    detection: "Layer: CI/wrapper verification — scripts/r2-luks-header-move.sh restore-proof (pre-cutover gate + post-cutover live proof: SHA-256/ETag + luksHeaderRestore + luksDump + open --test-passphrase positive & wrong-passphrase negative control)"
    alert_route: "Non-zero exit halts cutover before T0 revocation (pre-cutover) or triggers rollback Branch C (post-cutover); receipt never posted without restore_proof=ok"
  - mode: "Mismatched WORKSPACES_HEADER_R2_ENDPOINT and S3 credential pair after cutover"
    detection: "Layer: live runtime + drift — post-cutover scripts/r2-luks-header-move.sh restore-proof reading live soleur/prd_workspaces_luks{,_web}; scheduled-terraform-drift.yml::drift-check on WORKSPACES_HEADER_R2_ENDPOINT; workspaces-luks-provision.sh escrow=missing on fresh host birth"
    alert_route: "Post-cutover restore-proof exits non-zero; Sentry alert workspaces_luks_provision_escrow; drift-check GitHub Actions failure"
  - mode: "Over-scoped Soleur R2 token (breaks ADR-119 C4 or #9377 C1 bucket isolation)"
    detection: "Layer: wrapper probe — scripts/r2-luks-header-move.sh probe-scope asserting HTTP 401/403 against legacy account, sibling header bucket, soleur-terraform-state, and soleur-terraform-state-privileged (both staged and live)"
    alert_route: "Non-zero exit halts cutover before Doppler overwrite / merge"
  - mode: "Accidental Terraform passphrase regeneration or deletion (CTO P4-22)"
    detection: "Layer: CI plan gate — tests/scripts/lib/destroy-guard-filter-web-platform.jq luks_passphrase_rotations non-ackable HALT in apply-web-platform-infra.yml"
    alert_route: "Workflow fails closed before terraform apply; GitHub Actions failure notification"
  - mode: "Legacy R2 bucket/object mutation during retention window or premature deletion"
    detection: "Layer: wrapper probe + T+30 gate — T0 probe-legacy --expect refused + post-revoke re-verify; T+30 deletion issue requires fresh Soleur restore-proof and D9 lifecycle re-read before legacy delete"
    alert_route: "Non-zero exit halts cutover or T+30 deletion"
logs:
  where: "GitHub Actions run logs (apply-web-platform-infra.yml, scheduled-terraform-drift.yml, workspaces-luks-verify.yml), Doppler project activity log (soleur), Better Stack heartbeats, and redacted say-grammar progress comments on Epic #13199"
  retention: "GitHub Actions 90 days; Doppler activity log per plan; #13199 receipt permanent (zero secrets, zero raw headers, zero full UUIDs)"
discoverability_test:
  command: "bash scripts/check-web-host-escrow-config.sh --static"
  expected_output: "escrow-split-contract:ok"
```

*(Note: Live post-cutover verification of Soleur R2 reachability, 4-target negative scope probes, and `/dev/shm` LUKS header restore runs via `scripts/r2-luks-header-move.sh restore-proof` and `scripts/check-web-host-escrow-config.sh --live`, which require live Doppler credentials and are executed during fence-day Phase 4 rather than in the credential-free preflight Check 10 sandbox.)*

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`:** Append `### 2026-12-15 (#13199 P5): the LUKS header escrow buckets are cut over` (merge-conditioned on PR `#14210` and the P5 receipt on `#13199`), recording that both LUKS header escrow buckets (`soleur-workspaces-luks-header`, `soleur-workspaces-luks-header-web`) are read and written on the Soleur account (`66d4f93f7397f196544e9fe84c3557c2`), legacy copies remain read-only until their T+30 deletion issue, and P6 (`soleur-cla-evidence`) + P7 (`cf_r2_account_id` retirement) remain. No status change.

### C4 views

Checked all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 passed):
- **External human actors:** Operator / Founder (already modeled; unchanged).
- **External systems / vendors:** `cloudflare` (Cloudflare — already modeled; description at `model.c4` states LUKS header escrow stays on legacy until `#13199 P5` — **update** to record LUKS header escrow on Soleur account from PR `#14210` merge, leaving only `soleur-cla-evidence` on legacy until P6) and `doppler` (already modeled; unchanged).
- **Containers / data stores:** `platform.infra.hetzner` (web-1 and web-class hosts — already modeled; unchanged).
- **Relationships:** `hetzner -> cloudflare` edge in `model.c4` explicitly states the header bucket stays on the legacy Cloudflare account until `#13199 P5` — **update** to record Soleur account custody from PR `#14210` merge, preserving the C4 distinct-bucket and non-EU `WEUR` placement-hint notes.
- **Views (`views.c4`) & Spec (`spec.c4`):** `cloudflare`, `doppler`, and `platform.infra.hetzner` are already included in the landscape/infrastructure views; no new elements or `views.c4`/`spec.c4` edits required. Regenerate `model.likec4.json` after editing `model.c4` and run C4 syntax/render + `c4-count-parity.test.sh` tests.

### Sequencing

- Both the ADR-329 P5 addendum and `model.c4` edits ship in PR `#14210` with explicit merge-conditioned wording (matching P3 `#14068` and P4 `#14137`).

## Encryption Posture

```yaml
at_rest:
  - store: "cloudflare_r2_bucket.workspaces_luks_header_soleur (soleur-workspaces-luks-header on Soleur 66d4f93f...)"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II (AES-256-GCM)"
    evidence: "Cloudflare R2 data security docs + Cloudflare Trust Hub SOC 2 Type II attestation (NDA-gated report); scripts/encryption-posture-ledger.json updated in this PR"
    defends_against: "physical-media compromise of escrowed web-1 LUKS2 headers in Cloudflare infrastructure"
    does_not_defend: "leaked bucket-scoped prd_workspaces_luks S3 pair, account-wide CF_API_TOKEN_R2_SOLEUR (and ADR-241 DOPPLER_TOKEN_TF / DOPPLER_TOKEN_INFRA_PRIVILEGED reach), lack of object versioning (#7992 OPEN), or US-importer Chapter V custody (WEUR is a placement hint on default jurisdiction, not EU residency); header alone cannot open volume without WORKSPACES_LUKS_KEY"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest; bucket posture (r2.dev=off, 0 custom domains, D9-compliant lifecycle, default jurisdiction) + 4-target cross-bucket negative scope probe verified live pre-cutover and post-cutover"
  - store: "cloudflare_r2_bucket.workspaces_luks_header_web_soleur (soleur-workspaces-luks-header-web on Soleur 66d4f93f...)"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II (AES-256-GCM)"
    evidence: "Cloudflare R2 data security docs + Cloudflare Trust Hub SOC 2 Type II attestation (NDA-gated report); scripts/encryption-posture-ledger.json updated in this PR"
    defends_against: "physical-media compromise of escrowed web-class LUKS2 headers in Cloudflare infrastructure"
    does_not_defend: "ADR-263 residual (WORKSPACES_LUKS_KEY and bucket S3 pair co-located in soleur/prd_workspaces_luks_web alongside inherited prd secrets; C2 pre-split token residual), account-wide CF_API_TOKEN_R2_SOLEUR reach, lack of object versioning (#7992 OPEN), or US-importer Chapter V custody (WEUR placement hint on default jurisdiction); C1 sibling-bucket isolation proven live in P5"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest; bucket posture + 4-target cross-bucket negative scope probe (closing #9377 C1) verified live"
  - store: "cloudflare_r2_bucket.workspaces_luks_header and workspaces_luks_header_web (legacy 4d5ba6f0..., read-only until T+30)"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II (AES-256-GCM)"
    evidence: "Same Cloudflare R2 attestation; legacy S3 pairs revoked at T0 and probed refused; legacy CF_API_TOKEN_R2 reach named until verified T+30 KeyCount=0 deletion"
    defends_against: "physical-media compromise of stale read-only rollback copies during T0..T+30 retention window"
    does_not_defend: "legacy CF_API_TOKEN_R2 or account-admin reach until T+30 deletion"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest; T0 revocation refused probe + T+30 KeyCount=0 verified live"
  - store: "ephemeral /dev/shm restore-proof scratch directory (workstation RAM tmpfs)"
    mechanism: "RAM-only tmpfs (0700, umask 077, ulimit -c 0, unconditional EXIT/INT/TERM shred+rm trap)"
    evidence: "scripts/r2-luks-header-move.sh verifies findmnt /dev/shm fstype=tmpfs before downloading any header byte"
    defends_against: "persistent disk residue of LUKS2 header backups on workstation storage"
    does_not_defend: "compromised workstation root / swap if unencrypted (mitigated by immediate unlink after restore-proof)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "verified by scripts/r2-luks-header-move.sh tmpfs check and plugins/soleur/test/r2-luks-header-move.test.sh"
in_transit:
  - connection: "workstation -> Cloudflare R2 (legacy & Soleur S3 endpoints) and Doppler API"
    tls: "TLS 1.2+ (HTTPS only, pinned readonly account hosts)"
    cert_verification: "on"
    does_not_defend: "compromised local workstation or CA"
    disclosed_as: "not-publicly-claimed"
  - connection: "web-1 / web-class hosts -> Cloudflare R2 Soleur S3 endpoint"
    tls: "TLS 1.2+ (curl --aws-sigv4 over https://<account>.r2.cloudflarestorage.com, --noproxy '*')"
    cert_verification: "on"
    does_not_defend: "compromised host root (which can read Doppler boot token)"
    disclosed_as: "not-publicly-claimed"
```

## Implementation Phases

### Phase 1: Dedicated P5 Wrapper & Deterministic Test Suite (TDD — RED first)

1. **Write `plugins/soleur/test/r2-luks-header-move.test.sh` (RED first, per `cq-write-failing-tests-before` and AP-023 `guard-vacuity-floor.test.sh` call-site counters + `printf >&2` + `exit 1`):**
   - **Hardening rows (LH1–LH5):** `BASH_XTRACEFD` refusal (`rc=78`), xtrace refusal, non-`-p` / bash-version check, `ulimit -c 0`, `REDIRECT_ENV` refusal (`DOPPLER_API_HOST`, `HTTPS_PROXY`, etc.) in `overwrite-doppler`, no secret/full-UUID/full-object-key echo mutation checks, `bb4a334a` (`CF_API_TOKEN_R2`) hard refusal on `key-prefixes` and `probe-legacy`.
   - **Fake-R2 inventory, copy, verify, boundary-check & rollback rows (LH6–LH14):** untruncated `ListObjectsV2`, fail-closed on `IsTruncated=true` / `KeyCount=0` legacy / non-empty Soleur destination / non-header `.probe/*` or unexpected key, lexicographic opaque `index=1..N` + `uuid_prefix=<8-hex>`, streaming copy (`If-None-Match: *`, `Content-MD5`), dual-side re-download `bytes`/`sha256`/`etag`/`manifest` equality + tamper mutation refusal, `boundary-check --receipt-manifest <hex>` emitting `before-boundary | after-boundary | unknown` (equal manifest vs added/changed object vs unreadable), `delete-destination` requiring legacy `sha256` equality and ending `KeyCount=0`.
   - **4-target C4 `probe-scope` rows (LH15–LH17):** positive `200` on own Soleur bucket + `401`/`403` on all 4 negative targets (legacy own bucket, sibling Soleur header bucket, `soleur-terraform-state`, `soleur-terraform-state-privileged`) with `date_check`, plus mutation failing when ANY 1 of the 4 negative targets returns `200`.
   - **Real non-root `/dev/shm` `cryptsetup` `restore-proof` rows (LH18–LH24):**
     - Env-driven `restore-proof` (asserts `WORKSPACES_HEADER_R2_ENDPOINT == https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com` when present): synthetic `luksFormat` → `luksHeaderBackup` served from fake Soleur R2 → `restore-proof` runs real `/usr/bin/cryptsetup luksHeaderRestore --batch-mode --disable-locks` + `luksDump --disable-locks` + `open --test-passphrase --disable-locks --key-file -` (positive `rc=0`, negative wrong-passphrase control `rc=2` with in-process assertion wrong-passphrase != live key), asserting `restore_proof=ok`, `header_restore=ok`, `uuid_match=equal` (with lowercase normalization for uppercase `A-F` key UUIDs), `passphrase_test=ok`, `neg_control=refused`, dynamic sparse sizing (`header_bytes + 16 MiB`) with `/dev/shm` free-space check (`>= 3× header_bytes`), and zero leftover files under `/dev/shm` after exit.
     - Multi-object `N=2` (1 matching + 1 historical different-passphrase exiting `rc=2`): passes with `matched_count=1`, `passphrase_test=mismatch` on historical object; `N=2` with `matched_count=0` fails closed; corrupt header fails closed (`passphrase_test=fail`); `N=1` mismatch fails closed; non-`tmpfs` scratch dir refused; independent per-bucket `matched_count` enforcement.
   - **Doppler overwrite, partial-failure resume & `#14209`-proof activity-log rows (LH25–LH28):** writes `WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY` first then `WORKSPACES_HEADER_R2_ACCESS_KEY_ID` second via stdin (`--silent`), supports `--config <cfg>` single-config resume, emits `written=WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY` sentinel if key-ID write fails mid-pair, verifies live Doppler activity string `Modified secrets in prd_workspaces_luks of soleur project with 1 updated`, handles unchanged-secret idempotent retry cleanly, and negative fixture proving `prd_workspaces_luks` NEVER matches `Modified secrets in prd_workspaces_luks_web of soleur project with 1 updated`.
   - **Runbook parity row (LH29):** verifies every `scripts/r2-luks-header-move.sh` subcommand named in `## P5` of `r2-soleur-account-move-13199.md` exists in the script's case dispatch.
2. **Implement `scripts/r2-luks-header-move.sh` (GREEN):**
   - Implement 10 pure S3-SigV4 / local-Doppler subcommands: `key-prefixes`, `inventory`, `copy`, `verify`, `boundary-check`, `probe-legacy`, `probe-scope`, `restore-proof` (strictly env-driven), `overwrite-doppler` (with `REDIRECT_ENV` refusal + `--config` resume + `written=` sentinel), `delete-destination`. (No Cloudflare REST `posture-check` mode — bucket posture reads run as runbook Class R `curl -K /dev/fd/N` commands matching P3/P4.)
   - Strictly obey `P5-1`, `P5-3`, `P5-4`, `P5-6`, `P5-7`, and CLO closed `say`-grammar output.
3. **Register test suite:** Add `plugins/soleur/test/r2-luks-header-move.test.sh` to `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.

### Phase 2: Terraform Repoint & Infra Test Pin Updates (`P5-2`, `P5-5`)

1. Edit `apps/web-platform/infra/workspaces-luks-header.tf`:
   - Change `local.r2_s3_endpoint` from `"https://${var.cf_r2_account_id}.r2.cloudflarestorage.com"` to `"https://${var.cf_account_id}.r2.cloudflarestorage.com"` and update its comment block.
   - Change `doppler_secret.workspaces_luks_header_bucket.value` from `cloudflare_r2_bucket.workspaces_luks_header.name` to `cloudflare_r2_bucket.workspaces_luks_header_soleur.name`.
   - Keep `cloudflare_r2_bucket.workspaces_luks_header` (`prevent_destroy = true`, `cloudflare.r2`, `var.cf_r2_account_id`) untouched until P7.
2. Edit `apps/web-platform/infra/workspaces-luks-header-web.tf`:
   - Change `doppler_secret.workspaces_luks_web_header_bucket.value` from `cloudflare_r2_bucket.workspaces_luks_header_web.name` to `cloudflare_r2_bucket.workspaces_luks_header_web_soleur.name`.
   - Keep `cloudflare_r2_bucket.workspaces_luks_header_web` (`prevent_destroy = true`), `random_password.workspaces_luks_web`, `doppler_secret.workspaces_luks_web_key`, and `value = local.r2_s3_endpoint` untouched.
3. Update `apps/web-platform/infra/workspaces-luks-header.test.sh` (`H2` predicate + mutation for `workspaces_luks_header_soleur.name`, plus new mutation-tested `H21` pinning BOTH `local.r2_s3_endpoint` to `var.cf_account_id` AND `doppler_secret.workspaces_luks_header_r2_endpoint.value = local.r2_s3_endpoint`) and `apps/web-platform/infra/workspaces-luks-header-web.test.sh` (`W2` `SECRETS` + mutation for `workspaces_luks_header_web_soleur.name`). Keep `apps/web-platform/infra/r2-soleur-account.tf` and `r2-soleur-account.test.sh` 100% untouched.
4. Verify locally:
   - `bash apps/web-platform/infra/workspaces-luks-header.test.sh`
   - `bash apps/web-platform/infra/workspaces-luks-header-web.test.sh`
   - `bash apps/web-platform/infra/r2-soleur-account.test.sh` (untouched, must pass)
   - `bash apps/web-platform/infra/workspaces-luks.test.sh` (untouched, must pass)
   - `bash scripts/check-web-host-escrow-config.sh --static`
   - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
   - `terraform fmt -check` and `terraform init -backend=false -input=false && terraform validate` in `apps/web-platform/infra`.

### Phase 3: Runbook, ADR-329, C4 Model, Posture Ledger & Legal Records (CLO)

1. Extend `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` with `## P5: the LUKS header-escrow buckets` (steps 0–7, Class R posture reads via `curl -K /dev/fd/N`, 3-branch rollback, `#13199` receipt grammar formatted as a Markdown table so `r2-state-move.test.sh` `vocab` never collides, Row 49 `--no-fallback` launch shape on every `doppler run` line, 4h window / 20h temp-token TTL abort bounds, zero SSH). Verify `bash plugins/soleur/test/r2-state-move.test.sh` and `bash plugins/soleur/test/r2-p4-fence.test.sh` remain green after editing the runbook.
2. Append merge-conditioned `### 2026-12-15 (#13199 P5)` addendum to `ADR-329`.
3. Update `scripts/encryption-posture-ledger.json` (all 4 LUKS header bucket rows + `hcloud_volume.workspaces` restore qualification; preserve `retrieved_on` dates) and verify `python3 scripts/lint-encryption-posture.py` + `bash scripts/lint-encryption-posture.test.sh`.
4. Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`cloudflare` description + `hetzner -> cloudflare` edge), regenerate `model.likec4.json`, and run `bun test apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts` + `bash plugins/soleur/test/c4-count-parity.test.sh`.
5. Apply append-only, merge-conditioned legal updates to `knowledge-base/legal/article-30-register.md` (PA-1 §(e), PA-2 Residual R4, Cloudflare vendor row) and `knowledge-base/legal/compliance-posture.md` (frontmatter `last_updated`, top comment, Cloudflare col 5 preserving cols 1–4, Hetzner R4, T-1 `#5274`). Zero edits to `docs/legal/*`.
6. Run `soleur:gdpr-gate` (work Phase 2 exit), `python3 scripts/lint-infra-no-human-steps.py`, and `soleur:legal:clo` v1 counsel-review attestation written to `knowledge-base/legal/audits/2026-12-15-counsel-review-13199-p5.md`.
7. Run `soleur:review`, resolve all findings, archive planning artifacts (`archive-kb.sh`), push, verify PR `#14210` required checks green, and mark ready WITHOUT arming `--auto` (same CTO Q-I discipline as P3/P4: arming waits for fence-day step 7!).

### Phase 4: Fence-Day Execution, Live Cutover, Restore Proof & Receipt (`P5-4`, `P5-5`, `P5-7`)

Executed strictly in order after PR `#14210` is `OPEN`, `isDraft=false`, `mergeStateStatus=CLEAN`, `autoMergeRequest=null`, and required checks are green:

1. **Step 0 — Pre-flight (Class R, agent runs read-only):**
   - Confirm zero in-flight runs of `workspaces-luks-cutover.yml`, `workspaces-luks-recut.yml`, and `apply-web-platform-infra.yml`, and confirm a `web-platform-infra-apply` environment reviewer is available (Step 6 blocks on approval; 30-minute stall timeout before aborting to rollback).
   - Confirm `workspaces-luks-verify.yml` recent run is green and Better Stack heartbeat is `up`.
   - Run the Class R Cloudflare R2 REST posture GETs (`curl -K /dev/fd/N`, matching P3/P4) on both Soleur and both legacy buckets (`r2.dev=off`, `custom_domains=0`, D9-compliant lifecycle, `jurisdiction=default`, `location=WEUR` on `66d4f93f7397f196544e9fe84c3557c2`).
   - Run `scripts/r2-luks-header-move.sh key-prefixes` on `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web` (record `<old_web1_prefix>`, `<old_web_prefix>`; confirm distinct, neither `bb4a334a`).
   - File ONE combined T+30 legacy deletion issue covering both legacy buckets (`P5-5`, CLO L5) with `<receipt: post-cutover date + 30 days>` placeholder.
2. **Step 1 — Staging & 4 token mints (`Operator-authorizes:` H1a + `Operator-reserved:` H1b):**
   - Create `soleur-infra-privileged/prd_r2_move_13199` (`doppler configs create`, confirm `0` service tokens) and mint the 4 bucket-scoped R2 tokens into it via `python3 -I scripts/r2-mint-receive.py`: `P5_WEB1_SOLEUR_*`, `P5_WEB_SOLEUR_*`, `P5_WEB1_LEGACY_READ_*` (1d), `P5_WEB_LEGACY_READ_*` (1d); quote each token row (name, permission, single bucket, TTL) and record mint UTC (abort at +20h TTL or +4h cutover window).
3. **Step 2 — Positive controls, inventory, copy, verify, pre-cutover scope & restore proof (agent runs after H2 go for `copy`):**
   - `probe-legacy --expect open` on both live configs (`<old_web1_prefix>`, `<old_web_prefix>`).
   - `inventory` on both legacy buckets (confirm `KeyCount >= 1`, all keys match header allowlist, zero unexpected keys) and both Soleur buckets (`KeyCount == 0`).
   - `copy` both buckets (`Operator-authorizes:` hold H2; on partial copy failure, run `delete-destination` then a single recopy) → `verify` both buckets (`bytes`/`sha256`/`etag`/`manifest` equal).
   - `probe-scope` on both staged Soleur pairs (HTTP `200` own bucket; `401`/`403` on all 4 negative targets per pair).
   - **Pre-cutover `restore-proof`** (env-driven, bridging `soleur-infra-privileged/prd_r2_move_13199` Soleur pairs + `soleur/prd_workspaces_luks{,_web}` `WORKSPACES_LUKS_KEY`) on both Soleur buckets (must pass `P5-6` bar before T0!). Post progress comment on `#13199`.
4. **Step 3 — T0: Revoke legacy S3 pairs (`Operator-reserved:` hold H3) & re-verify:**
   - Owner revokes ONLY the 2 legacy S3 tokens matching `<old_web1_prefix>` and `<old_web_prefix>` (NEVER `bb4a334a`).
   - Agent runs `probe-legacy --expect refused --poll 300` on both live configs and re-runs `verify` against the now-frozen legacy buckets. Post progress comment on `#13199`.
5. **Step 4 — Overwrite live Doppler S3 creds (`Operator-authorizes:` hold H4) & live scope probe:**
   - Run `scripts/r2-luks-header-move.sh overwrite-doppler` (secret-first, then access key ID, into `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web`; verifies Doppler activity timestamps via `secrets in <cfg> of soleur project `; supports `--config <cfg>` single-config resume on partial failure). **Fail-closed interval begins (Steps 4→6):** live Doppler holds `legacy_endpoint + soleur_pair` until Step 6 push-apply completes — dispatch zero web-host births or `workspaces-luks-cutover.yml` runs in this interval.
   - Run live `probe-scope` reading directly from `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web` (all 4 negative targets `401`/`403` + own bucket `200` — closes `#9377` C1). Post progress comment on `#13199`.
6. **Step 5 — Cleanup temporary tokens & staging config (`Operator-reserved:` hold H5 + `Operator-authorizes:` hold H6):**
   - Owner deletes the 2 temporary 1-day legacy Object Read tokens in Cloudflare dashboard.
   - Delete `soleur-infra-privileged/prd_r2_move_13199` and run `doppler run clean --all`. Post progress comment on `#13199`.
7. **Step 6 — Merge PR `#14210` (`Operator-authorizes:` hold H7) & verify push-apply:**
   - Arm merge via `soleur:ship` (`gh pr merge 14210 --squash --auto --match-head-commit <sha>`), poll to `MERGED`, watch `apply-web-platform-infra.yml::apply` on merge SHA, and assert `resource_deletes=0`, `luks_passphrase_rotations=0`, exactly 2 `WORKSPACES_HEADER_R2_ENDPOINT` in-place updates, and `conclusion=success`.
8. **Step 7 — Post-cutover live restore proof, receipt & T+30 date (agent runs post-merge):**
   - Run env-driven `scripts/r2-luks-header-move.sh restore-proof` under `doppler run --no-fallback -p soleur -c prd_workspaces_luks` and `prd_workspaces_luks_web` (asserting `WORKSPACES_HEADER_R2_ENDPOINT == https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com` and full `P5-6` pass bar per bucket).
   - Run `scripts/check-web-host-escrow-config.sh --live` (with read-only `DOPPLER_TOKEN` in env) and assert `escrow-split-contract:live-ok`.
   - Dispatch/confirm `scheduled-terraform-drift.yml` green on post-merge main (post-merge observability check, not a pre-merge hold).
   - Post redacted P5 receipt on `#13199` (strict CLO allowlist) and populate earliest T+30 date in the T+30 deletion issue.

## Class R Checks (Read-Only, No Hold Required)

1. In-flight workflow check (`workspaces-luks-cutover.yml`, `workspaces-luks-recut.yml`, `apply-web-platform-infra.yml`), `workspaces-luks-verify.yml` green status, and Better Stack heartbeat `up`.
2. Bucket posture REST GETs (`r2.dev`, custom domains, lifecycle rules, jurisdiction/location) on all 4 LUKS header buckets via `curl -K /dev/fd/N`.
3. `scripts/r2-luks-header-move.sh key-prefixes`, `inventory`, `verify`, `boundary-check`, `probe-legacy`, `probe-scope`, and `restore-proof`.
4. `scripts/check-web-host-escrow-config.sh --static` and `--live` (names-only).

## Operator Holds

- Hold: Operator-authorizes: Create temporary staging config `soleur-infra-privileged/prd_r2_move_13199` (`doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged`) after reading baseline `prd` token list.
- Hold: Operator-reserved: Owner mints the 4 bucket-scoped R2 API tokens in Cloudflare dashboard into `soleur-infra-privileged/prd_r2_move_13199` via `python3 -I scripts/r2-mint-receive.py` (4 separate receiver invocations: `P5_WEB1_SOLEUR_*`, `P5_WEB_SOLEUR_*`, `P5_WEB1_LEGACY_READ_*`, `P5_WEB_LEGACY_READ_*`) and quotes each token row (name, permission, single bucket, TTL).
- Hold: Operator-authorizes: Run `scripts/r2-luks-header-move.sh copy` to stream-copy all validated LUKS2 header objects from legacy `soleur-workspaces-luks-header` and `soleur-workspaces-luks-header-web` to the Soleur-account buckets (exact command named in-session).
- Hold: Operator-reserved: T0 — Owner revokes ONLY the 2 legacy bucket-scoped S3 tokens matching `<old_web1_prefix>` and `<old_web_prefix>` in Cloudflare dashboard (never `bb4a334a` / `CF_API_TOKEN_R2`).
- Hold: Operator-authorizes: Run `scripts/r2-luks-header-move.sh overwrite-doppler` to write the new Soleur `WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY` (first) and `WORKSPACES_HEADER_R2_ACCESS_KEY_ID` (second) into `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web` (exact command named in-session).
- Hold: Operator-reserved: Owner deletes the 2 temporary 1-day legacy Object Read tokens in Cloudflare dashboard.
- Hold: Operator-authorizes: Delete the temporary staging config `soleur-infra-privileged/prd_r2_move_13199` (`doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes`) after live `probe-scope` passes.
- Hold: Operator-authorizes: Arm merge of PR `#14210` (`gh pr merge 14210 --squash --auto --match-head-commit <sha>`) via `soleur:ship` after pre-cutover `restore-proof`, T0 revocation, re-verify, and live Doppler overwrite all pass, then run post-merge env-driven `restore-proof`, `check-web-host-escrow-config.sh --live`, and post the `#13199` receipt.

*(Rollback-only holds — fired only if entering Rollback Branch A, B, or C: each `delete-destination`, legacy R&W re-mint, PR revert, live Doppler legacy restore, and staging teardown requires its own per-command authorization in-session.)*

## Rollback

Three strict branches per CTO `P5-7` and P4-28 (never leave live Doppler configs pointed at emptied buckets while a working key exists; never erase Soleur credentials before `delete-destination` completes; never repoint back on `after-boundary`):

- **Branch A (Before T0 — legacy S3 pairs not revoked):** Disarm PR `#14210` (R-10; if merged early, revert PR first and wait for `MERGED` + push-apply) → `scripts/r2-luks-header-move.sh delete-destination` on both Soleur buckets under `prd_r2_move_13199` (requires legacy `sha256` equality, ends `KeyCount=0`) → revoke the 4 newly minted tokens → delete `soleur-infra-privileged/prd_r2_move_13199` + `doppler run clean --all`.
- **Branch B (After T0, before PR `#14210` merge):** Disarm PR `#14210` + verify `state=OPEN`, `autoMergeRequest=null`, `mergeQueueEntry=null` → run `scripts/r2-luks-header-move.sh boundary-check --receipt-manifest <hex>` on both Soleur buckets. Any `after-boundary` or `unknown` → STOP for CTO ruling (fix forward). If BOTH are `before-boundary`:
  1. If Step 5 already tore down `prd_r2_move_13199`, recreate `soleur-infra-privileged/prd_r2_move_13199` and mint 2 fresh legacy bucket-scoped Object R&W pairs into `prd_r2_move_13199` (`P5_WEB1_LEGACY_RW_*`, `P5_WEB_LEGACY_RW_*`) — leaving live Soleur S3 pairs intact in `soleur/prd_workspaces_luks{,_web}` so `delete-destination` can still authenticate!
  2. Prove legacy `boundary-check` == `before-boundary` using the re-minted legacy R&W pairs.
  3. Run `scripts/r2-luks-header-move.sh delete-destination` on both Soleur buckets (authenticating with the still-intact Soleur pairs, requiring legacy `sha256` equality, ending `KeyCount=0`).
  4. ONLY THEN run `overwrite-doppler` writing the re-minted legacy R&W pairs into `soleur/prd_workspaces_luks` and `soleur/prd_workspaces_luks_web` → prove `probe-legacy --expect open` + legacy `before-boundary` under live configs → revoke the 2 Soleur + any remaining temp legacy read tokens, delete `prd_r2_move_13199`, and run `doppler run clean --all`.
- **Branch C (After PR `#14210` merge):** Run `scripts/r2-luks-header-move.sh boundary-check --receipt-manifest <hex>` on both Soleur buckets first (using the live Soleur pairs still in `soleur/prd_workspaces_luks{,_web}`). Any `after-boundary` or `unknown` → STOP and fix forward (never repoint back). If BOTH are `before-boundary`:
  1. Recreate `soleur-infra-privileged/prd_r2_move_13199` and mint 2 fresh legacy bucket-scoped Object R&W pairs into `prd_r2_move_13199` (`P5_WEB1_LEGACY_RW_*`, `P5_WEB_LEGACY_RW_*`) — keeping live Soleur pairs intact in `soleur/prd_workspaces_luks{,_web}`!
  2. **Revert PR `#14210` FIRST** and wait for `MERGED` + `apply-web-platform-infra.yml` push-apply restoring `WORKSPACES_HEADER_R2_ENDPOINT` to legacy in both configs.
  3. Run `scripts/r2-luks-header-move.sh delete-destination` on both Soleur buckets (authenticating with the still-intact Soleur pairs from `soleur/prd_workspaces_luks{,_web}` + legacy read from `prd_r2_move_13199`, requiring legacy `sha256` equality, ending `KeyCount=0`).
  4. ONLY THEN overwrite `soleur/prd_workspaces_luks{,_web}` with the re-minted legacy R&W pairs from `prd_r2_move_13199`, prove `probe-legacy --expect open` + legacy `before-boundary` under live configs, revoke the 2 Soleur tokens, delete `prd_r2_move_13199`, and run `doppler run clean --all`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Copy and digest-check objects from legacy (`4d5ba6f0...`) to Soleur (`66d4f93f...`)" | Phase 1 (`scripts/r2-luks-header-move.sh` `inventory`/`copy`/`verify`), Phase 4 Step 2 | mapped |
| 2 | "[brief] repoint endpoints and bucket-scoped tokens (`soleur-workspaces-luks-header-s3`, `soleur-workspaces-luks-header-web-s3`)" | Phase 2 (`workspaces-luks-header.tf`, `workspaces-luks-header-web.tf`), Phase 4 Steps 1, 3, 4, 6 | mapped |
| 3 | "[brief] prove a LUKS header restore from the Soleur bucket (Epic #13199 \"Done when\")" | Phase 1 (`restore-proof` mode + real `cryptsetup` test), Phase 4 Steps 2 & 7 | mapped |
| 4 | "[brief] Follow the shared fence/hold model in `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` and CTO ruling P4-22 (never apply a plan that creates/replaces `random_password.*luks*` or updates/replaces `doppler_secret.*luks*`)" | Phase 3 (runbook `## P5`), Holds, IaC, Rollback, Phase 4 | mapped |
| 5 | "[brief] #14209: fix `scripts/r2-p4-fence.sh` `overwrite-prd` step 7 `jq` regex (`secrets in prd$` misses real Doppler CLI \"Modified secrets in prd of soleur-infra-privileged project with 1 updated\") — worth fixing or avoiding when building P5's fence script" | Phase 1 (`overwrite-doppler` uses `secrets in <cfg> of soleur project ` with live-format + prefix-isolation fixtures); `scripts/r2-p4-fence.sh` itself descoped per CTO `P5-7` | mapped (avoided in P5; `r2-p4-fence.sh` edit descoped — justification: CTO `P5-7` keeps completed P4 script out of P5's revert surface; `#14209` remains OPEN for its own PR) |
| 6 | "[brief] Start P5 with `soleur:brainstorm` / `soleur:plan` (with CTO review for LUKS restore proof & fence design, and CLO review if any legal/register surface is touched), reading `r2-soleur-account-move-13199.md`, `apps/web-platform/infra/r2-soleur-account.tf`, and all current consumers of `soleur-workspaces-luks-header` and `soleur-workspaces-luks-header-web` on `origin/main`" | Brainstorm + Spec + CTO `P5-1`..`P5-7` + CLO/CPO reviews + this Plan + Phase 3 legal/register updates | mapped |
| 7 | "[issue #13199] Keep the old buckets read-only for an agreed window, then delete them, one owner go each." | Phase 2 (legacy buckets kept until P7), Phase 4 Step 0 (combined T+30 deletion issue) + Step 3 (T0 revocation) | mapped |
| 8 | "[brief] P6 — `soleur-cla-evidence` bucket" & "[brief] P7 — Cleanup & retirement" | — | descoped — justification: later phases of Epic `#13199` (P6 blocked on CLO Gate A; P7 blocked on P5/P6 and T+30 dates) |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/r2-luks-header-move.sh` & `plugins/soleur/test/r2-luks-header-move.test.sh` | asks 1, 3, 4, 5 | asked |
| `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | — | inferred — justification: CI suite-registration contract requires every new `plugins/soleur/test/*.test.sh` to be registered in these three tables or CI fails |
| `apps/web-platform/infra/workspaces-luks-header.tf`, `workspaces-luks-header-web.tf` | ask 2 | asked |
| `apps/web-platform/infra/workspaces-luks-header.test.sh`, `workspaces-luks-header-web.test.sh` | — | inferred — justification: existing registered infra tests `H2` and `W2` pin legacy bucket addresses and must update in lockstep with Terraform repointing (plus `H21` endpoint pin per CTO `P5-2`) |
| `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` (`## P5`) | ask 4 | asked |
| `ADR-329` P5 addendum + `model.c4` / `model.likec4.json` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) requires ADR and C4 updates in the same PR when an architectural boundary moves |
| `scripts/encryption-posture-ledger.json` | — | inferred — justification: plan Phase 2.11 + `scripts/lint-encryption-posture.py` + `scheduled-terraform-drift.yml` require ledger entries to match active Soleur bucket custody |
| `knowledge-base/legal/article-30-register.md`, `compliance-posture.md`, `knowledge-base/legal/audits/2026-12-15-counsel-review-13199-p5.md` | ask 6 ("CLO review if any legal/register surface is touched") | asked |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 16 (3 new, 13 edited) | Estimated changed lines: ~1,550 (mostly the new `r2-luks-header-move.sh` + its test suite)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — advisory threshold exceeded (`>= 4` roots and `> 800` estimated lines), **intentionally kept as a single atomic P5 cutover PR** (matching P3 PR `#14068` and P4 PR `#14137` 50-file atomic cutover) because the wrapper, Terraform endpoint repoint, runbook parity row, ADR/C4, and merge-conditioned legal/ledger records must land atomically on the single P5 merge SHA.

## Acceptance Criteria

- [ ] **AC1 (Wrapper & TDD suite):** `scripts/r2-luks-header-move.sh` implements all 10 pure S3-SigV4 / Doppler modes (`key-prefixes`, `inventory`, `copy`, `verify`, `boundary-check`, `probe-legacy`, `probe-scope`, env-driven `restore-proof`, `overwrite-doppler`, `delete-destination`) obeying CTO `P5-1`, `P5-3`, `P5-4`, `P5-6`, `P5-7` and CLO redaction rules; `bash plugins/soleur/test/r2-luks-header-move.test.sh` passes all rows (AP-023 compliant) including real non-root `/dev/shm` `cryptsetup` round-trip (`pos_rc=0`, `neg_rc=2`), `boundary-check`, partial-overwrite `written=` sentinel / `--config` resume, and `#14209`-proof Doppler activity + prefix-isolation rows; suite is registered in `test-affected-paths.sh`, `suite-durations.tsv`, and `suite-shard-legs.tsv`.
- [ ] **AC2 (Terraform repoint & zero passphrase risk):** `workspaces-luks-header.tf` repoints `local.r2_s3_endpoint` to `var.cf_account_id` and `WORKSPACES_HEADER_BUCKET` to `workspaces_luks_header_soleur.name`; `workspaces-luks-header-web.tf` repoints `WORKSPACES_HEADER_BUCKET` to `workspaces_luks_header_web_soleur.name`; legacy buckets (`prevent_destroy = true`), `var.cf_r2_account_id`, `cloudflare.r2`, `r2-soleur-account.tf`, and `r2-soleur-account.test.sh` remain untouched; `workspaces-luks-header.test.sh` (`H2`, `H21`), `workspaces-luks-header-web.test.sh` (`W2`), `r2-soleur-account.test.sh`, `workspaces-luks.test.sh`, `check-web-host-escrow-config.sh --static`, `terraform-target-parity.test.ts`, and `terraform validate` all pass.
- [ ] **AC3 (Docs, ADR, C4, ledger & legal records):** `r2-soleur-account-move-13199.md` (`## P5`), `ADR-329` (merge-conditioned P5 addendum), `model.c4` + regenerated `model.likec4.json`, `scripts/encryption-posture-ledger.json`, `article-30-register.md`, `compliance-posture.md`, and `knowledge-base/legal/audits/2026-12-15-counsel-review-13199-p5.md` are updated and pass `lint-encryption-posture.py`, `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-count-parity.test.sh`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `lint-infra-no-human-steps.py`, and `soleur:gdpr-gate`. Zero edits to `docs/legal/*`; `#7671`, `#9948`, `#9949`, `#7992`, `#14038` stay OPEN.
- [ ] **AC4 (Pre-cutover proof & T0 fence):** Combined T+30 legacy deletion issue filed before T0; 4 bucket-scoped tokens staged in `soleur-infra-privileged/prd_r2_move_13199` via `r2-mint-receive.py`; all legacy LUKS header objects copied and digest-verified (`bytes`, `sha256`, `etag`, `manifest`); 4-target C4 negative scope probes pass on both Soleur pairs; pre-cutover `/dev/shm` `restore-proof` passes `P5-6` bar on both Soleur buckets; legacy S3 pairs revoked (never `bb4a334a`) and `probe-legacy --expect refused` passes; post-revoke `verify` confirms legacy unchanged.
- [ ] **AC5 (Live cutover, restore proof & receipt):** Live Doppler S3 creds overwritten (secret-first) in `soleur/prd_workspaces_luks{,_web}` with verified activity timestamps; live 4-target `probe-scope` passes (closing `#9377` C1); temporary read tokens and staging config deleted; PR `#14210` merged and `apply-web-platform-infra.yml` push-apply succeeds with `resource_deletes=0`, `luks_passphrase_rotations=0`, and exactly 2 `WORKSPACES_HEADER_R2_ENDPOINT` updates; post-cutover env-driven `restore-proof` passes under both live `prd_workspaces_luks{,_web}` configs; `check-web-host-escrow-config.sh --live` (with `DOPPLER_TOKEN`) prints `escrow-split-contract:live-ok`; redacted P5 receipt posted on `#13199` and earliest T+30 date populated in the T+30 deletion issue.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (carried forward from `2026-12-15-infra-r2-p5-luks-header-move-brainstorm.md` + binding CTO rulings `P5-1`..`P5-7`)
**Brainstorm-recommended specialists:** none (zero UI surfaces; no marketing/UX specialists recommended)

### Engineering

**Status:** reviewed
**Assessment:** `soleur:engineering:cto` reviewed P5 and issued binding rulings `P5-1`..`P5-7` (`decision-challenges.md`): dedicated `scripts/r2-luks-header-move.sh`, in-place `local.r2_s3_endpoint` repoint + `*_soleur.name` refs preserving `r2-soleur-account.test.sh` G4 and `workspaces-luks-header-web.test.sh` W3, dual pre-/post-cutover non-root `/dev/shm` `cryptsetup` restore proof, `soleur-infra-privileged/prd_r2_move_13199` staging, 4-target C4 negative scope probes, legacy TF buckets kept until P7 T+30, multi-object `matched_count >= 1` (`rc=2`-only historical mismatch) pass bar, and CTO P4-28 rollback ordering.

### Legal

**Status:** reviewed
**Assessment:** `soleur:legal:clo` confirmed Art. 32(1)(a)/(b)/(c) and Art. 30(1) apply while `#7671` remains OPEN, specified append-only merge-conditioned updates to `article-30-register.md`, `compliance-posture.md`, `scripts/encryption-posture-ledger.json`, and `ADR-329` (zero `docs/legal/*` edits), required `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit plus CLO v1 attestation in `knowledge-base/legal/audits/` before merge, enforced strict public-repo `#13199` redaction (opaque indices + 8-hex UUID prefixes only), and confirmed P6 (`soleur-cla-evidence`) stays strictly outside P5 pending CLO Gate A.

### Product

**Status:** reviewed (CPO sign-off carried forward for `single-user incident`; Product/UX Gate tier: NONE — zero UI surfaces per `ui-surface-terms.md`)
**Assessment:** `soleur:product:cpo` affirmed `single-user incident` threshold, zero UI surfaces, and strict P5 scope discipline (deferring P6, P7, `#14142`, `#14143`, and `#14209`).

## GDPR / Compliance Gate (Plan Phase 2.7)

- **Trigger:** `brand_survival_threshold: single-user incident` (trigger (b) of `plan/SKILL.md` Phase 2.7; canonical regulated-data path regex matches 0 planned code files).
- **Advisory assessment (draft material — not legal advice):**
  - **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**
  - **Regulated-data path scan:** 0 paths match `migrations/`, `lib/auth/`, `server/*auth*`, `app/api/`, `*.sql`.
  - **GDPR Art. 32(1)(a)/(b)/(c):** Directly addressed by dual (pre-/post-cutover) RAM-only `/dev/shm` `luksHeaderRestore` + `open --test-passphrase` verification, 4-target C4 cross-bucket negative scope probes, and non-ackable `luks_passphrase_rotations` HALT (CTO P4-22).
  - **GDPR Art. 30(1) & Chapter V:** Addressed by append-only merge-conditioned updates to `article-30-register.md`, `compliance-posture.md`, `scripts/encryption-posture-ledger.json`, and `ADR-329`, preserving `WEUR` = placement hint on `default` jurisdiction (Cloudflare, Inc. US importer, DPF + SCCs + CBPR), keeping `#7671` OPEN, and filing the combined T+30 deletion issue (CLO L5).
  - **Public-repo minimization (Art. 5(1)(c)/(f)):** Enforced by closed `say`-grammar output (never posting raw headers, `luksDump`, salts, passphrases, full key IDs, or full LUKS UUIDs/object keys).
  - **Critical findings:** 0. **Important findings:** 0. Re-run `soleur:gdpr-gate` at work Phase 2 exit and obtain CLO v1 attestation in `knowledge-base/legal/audits/2026-12-15-counsel-review-13199-p5.md` before merge.

## Test Scenarios

1. **Hardening & token safety:** `scripts/r2-luks-header-move.sh` refuses `BASH_XTRACEFD`, refuses `bb4a334a` (`CF_API_TOKEN_R2`), never echoes credentials or full LUKS UUIDs/object keys on stdout or stderr.
2. **Inventory, copy, digest verify & rollback:** Untruncated listing validates `workspaces-luks-header-<uuid>.img`; rejects `IsTruncated=true`, empty legacy, non-empty destination, and stray `.probe/*` keys; proves `bytes`, `sha256`, `etag`, `manifest` parity; fails closed on 1-byte tamper; `delete-destination` verifies legacy equality before DELETE and confirms `KeyCount=0`.
3. **4-target C4 scope isolation:** Positive `200` on own Soleur bucket + `401`/`403` on all 4 negative targets (legacy own bucket, sibling header bucket, `soleur-terraform-state`, `soleur-terraform-state-privileged`); fails if any negative target answers `200`.
4. **Real non-root `/dev/shm` `cryptsetup` restore proof:** End-to-end synthetic `luksFormat` → `luksHeaderBackup` → `restore-proof` (`luksHeaderRestore --batch-mode --disable-locks` + `luksDump --disable-locks` + `open --test-passphrase --disable-locks` positive `rc=0` + wrong-passphrase negative `rc=2`), single-object (`N=1` must match 1/1), multi-object (`N=2` 1 match + 1 `rc=2` historical mismatch passes; 0/2 fails; corrupt header fails), non-`tmpfs` refusal, and zero leftover files on exit.
5. **Doppler overwrite & `#14209` regression pin:** Secret-first then key-ID stdin write; verifies real CLI activity string `Modified secrets in prd_workspaces_luks of soleur project with 1 updated` and rejects cross-config prefix collision with `prd_workspaces_luks_web`.
6. **Terraform & guard parity:** `workspaces-luks-header.test.sh` (`H2`, `H21` + mutations), `workspaces-luks-header-web.test.sh` (`W2` + mutations), `r2-soleur-account.test.sh`, `workspaces-luks.test.sh`, `check-web-host-escrow-config.sh --static`, `terraform-target-parity.test.ts`, `lint-encryption-posture.py`, `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-count-parity.test.sh`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `terraform validate`, and `lint-infra-no-human-steps.py` all pass.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This plan carries the full brainstorm-inherited `single-user incident` framing.
- Never revoke `bb4a334a` (`soleur-workspaces-luks-header-r2` / `CF_API_TOKEN_R2`) in P5 — it backs `cloudflare.r2` until P7.
- Verify `r2-soleur-account-move-13199.md` (`## P5`) obeys `r2-state-move.test.sh` `vocab` and Row 49, and never add `posture-check` REST calls into `scripts/r2-luks-header-move.sh`.
