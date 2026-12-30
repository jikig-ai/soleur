---
title: "Gate G2 Pre-Replacement Personal-Data Restore Drill Runbook (No-SSH, HOLD)"
date: 2026-12-28
owner: engineering
status: hold-pending-operator-approval
refs: [14081, 14404]
depends_on:
  - knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md
  - knowledge-base/legal/data-processing-agreement-template.md
  - knowledge-base/legal/article-30-register.md
  - knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md
---

# Gate G2 Pre-Replacement Personal-Data Restore Drill Runbook (`Ref #14081`)

> **Status: HOLD — UNEXECUTED PRE-DISPATCH PROCEDURE (`Ref #14081`).** Landing this runbook and its offline evidence verifier (`tests/scripts/lib/web1-g2-restore-evidence-gate.sh`) authorizes `$0.00` spend and executes zero live restores, zero R2 header downloads, and zero cloud mutations. **Gate G2 remains HOLD** until a real, fresh, isolated non-production drill executes under separate verbatim per-command operator authorization (`hr-menu-option-ack-not-prod-write-auth`), passes `tests/scripts/lib/web1-g2-restore-evidence-gate.sh` (`VERDICT=PASS`), and passes Gate G6 same-day CLO review. Zero risk-acceptance waiver is permitted (`2026-12-22` operator ruling).

---

## 1. Purpose, Substrate Pointers, and Scope Boundaries

This runbook defines the no-SSH pre-replacement restore verification procedure and machine-checked evidence contract for **Gate G2** ahead of live `web-1` host replacement (`Ref #14081`), per CTO Ruling `2026-12-28` Item 3 and the `2026-12-28` CLO Gate G2 ruling.

- **Authoritative legal & substrate records (pointers only — this runbook makes no legal-compliance certification):**
  - Live backup window baseline: `knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md` (verified `2026-12-23`: Supabase `ifsccnjhymdmidffkzhl` in `eu-west-1` running 7-day rolling daily physical backups with `pitr_enabled=false`; Hetzner `backup_window=null`, `0` snapshots, `0` automated backup images across all 6 running servers).
  - Database access-control, WORM ledger, and restoration substrate descriptions: `knowledge-base/legal/data-processing-agreement-template.md` Schedule 4 TOMs 2, 4, 7, 8, and 9 (`not_yet_executed: true`, checked against the migration corpus by `scripts/check-tom4-rls-posture.sh`).
  - Processing-activity resilience and durable git-data store records: `knowledge-base/legal/article-30-register.md` Cross-Cutting TOMs `Resilience` and PA-36 (`soleur-git-data`).
- **Explicit scope boundaries (anti-overclaim invariants enforced by the verifier):**
  1. **Supabase Postgres (`ifsccnjhymdmidffkzhl`, `eu-west-1`):** Covered by **Arm (a)** via restore from a live daily physical backup onto an isolated EEA non-production target (`target_project_ref != ifsccnjhymdmidffkzhl`), verified and then destroyed.
  2. **Supabase Storage (`chat-attachments`, `dsar-exports`, `workspace-logos`):** **NOT covered** by Supabase Postgres physical backups (`supabase_storage_covered: false`). Untouched by `web-1` host replacement.
  3. **`soleur-git-data` (`hcloud_volume.git_data_luks`, `hel1`):** Durable bare git repository store live since `2026-11-05`; **untouched** by `web-1` host replacement (`git_data_store_mutated_by_web1_replace: false`).
  4. **`hcloud_volume.workspaces_luks` (`hel1`, attached to `web-1`):** **Has NO off-host workspace-data payload backup** (`workspaces_luks_payload_backed_up: false`). Since `2026-12-07` (`#13365`), container working copies under `/var/lib/soleur/worktrees`, CLI resume state, and transient DSAR staging directories are per-container-generation scratch (pre-replacement `Q2` drain must confirm `dirty_worktrees == 0`, `replication_backlog == 0`, `unflushed_work == 0`, `backup_pending == 0`). Any surviving legacy pre-`2026-11-05` `/workspaces` trees on `hcloud_volume.workspaces_luks` are non-backed-up sole-copy residual (`workspaces_luks_legacy_residual_disclosed: true`) protected in-place by `delete_protection=true`, `prevent_destroy=true`, Gate G1 AC2 `automount=false`, Q4 clean unmount/cryptclose, and off-host LUKS2 header escrow on Soleur R2 (`soleur-workspaces-luks-header`) — **not** by off-host payload backup.
  5. **Zero external posture claims:** `external_posture_claims_made: false`. Gate G2 evidence is internal operational proof only and authorizes zero edits to `docs/legal/*`, `knowledge-base/legal/*`, or `scripts/encryption-posture-ledger.json`.
  6. **Zero remote host shell fallback:** Every step below uses sanctioned APIs, local workstation loopback/tmpfs tooling, or committed no-SSH scripts (`hr-no-ssh-fallback-in-runbooks`). Interactive remote host shell access is forbidden.

---

## 2. Re-Evaluation & Freshness Windows

A completed Gate G2 evidence bundle is valid **only** when **all** of the following hold at evaluation time (all enforced in `tests/scripts/lib/web1-g2-restore-evidence-gate.sh`):

- **Drill freshness ceiling:** `postgres_restore.restore_completed_at` is `<= 7 days` (`168 hours`) old (matching the 7-day rolling Supabase physical backup window) and `now < valid_until`.
- **Same-day pre-dispatch re-check (`same_day_recheck`):** `checked_at` is `<= 24 hours` old and satisfies `teardown_completed_at <= checked_at <= generated_at`, confirms live `prd` latest physical backup `status == "COMPLETED"` with `age_seconds <= 129600` (`36h`), confirms `prd_migration_head == postgres_restore.migration_head` (zero schema/RLS/WORM drift since the drill), and confirms `r2_manifest_sha256 == r2_header_proof.manifest_sha256` (zero header escrow drift since the drill).
- **Zero arms-length customer condition (Condition C2):** `same_day_recheck.g6_owner_classification_verified == true` and `same_day_recheck.arms_length_customer_accounts == 0`, verified fresh via Gate G6 same-day owner-typed account classification (and `Q2` drain confirms zero unflushed worktrees on `web-1`). Any change to customer population, backup retention/PITR settings, or the 26-WORM-trigger corpus requires fresh CLO re-evaluation before live replacement.

---

## 3. Four-Arm Pre-Dispatch Procedure (All Execution Steps HOLD Until Verbatim Authorization)

### Arm (a) — Isolated Non-Production Supabase Postgres Restore Drill

**Hard safety fences (must hold before any API call):**

- Source backup project ref MUST be `ifsccnjhymdmidffkzhl` (`eu-west-1`, read-only source).
- Restore target project ref MUST be a newly provisioned disposable non-production project (`target_project_ref != ifsccnjhymdmidffkzhl`, `target_environment == "isolated_nonprod"`).
- **FORBIDDEN endpoint:** NEVER invoke `POST /v1/projects/ifsccnjhymdmidffkzhl/database/backups/restore` — that endpoint performs an **in-place overwrite** of production `ifsccnjhymdmidffkzhl`.
- Restore target region MUST be inside the closed Supabase AWS EEA allowlist (`eu-west-1`, `eu-west-3`, `eu-central-1`, `eu-north-1`) — never restore production personal data outside the EEA.
- Production project `ifsccnjhymdmidffkzhl` MUST remain strictly unmutated (`production_mutated: false`).

**Execution sequence (requires separate verbatim operator authorization and any incremental Supabase project spend approval):**

1. **Read-only source backup metadata check:** Query the Supabase Management API via `curl --config -` (bearer supplied from Doppler `soleur/prd` stdin; zero secret values echoed):

   ```bash
   doppler run --no-fallback -p soleur -c prd --only-secrets SUPABASE_ACCESS_TOKEN -- \
     bash -c 'printf "header = \"Authorization: Bearer %s\"\n" "$SUPABASE_ACCESS_TOKEN" | \
       curl -fsS --config - "https://api.supabase.com/v1/projects/ifsccnjhymdmidffkzhl/database/backups"' \
     | jq '{pitr_enabled, latest: (.backups | map(select(.is_physical_backup == true)) | sort_by(.inserted_at) | last | {status, inserted_at, is_physical_backup})}'
   ```

   Record `backup_created_at`, `backup_type: "physical_daily"`, `backup_status: "COMPLETED"`, `pitr_enabled: false`, and compute `rpo_seconds` matching `(restore_started_at - backup_created_at)` (`<= 129600`).
2. **Restore into a brand-new isolated EEA non-production project (operator-reserved):** Record UTC `restore_started_at`. In the Supabase Dashboard under project `ifsccnjhymdmidffkzhl` -> **Database -> Backups -> Restore to a New Project**, select the latest `COMPLETED` physical backup and an allowlisted EEA region (`eu-west-1`, `eu-west-3`, `eu-central-1`, or `eu-north-1`) to provision a brand-new isolated project with a newly assigned 20-character `target_project_ref` (`target_project_ref != ifsccnjhymdmidffkzhl`). Wait for project status `ACTIVE_HEALTHY`, immediately verify/pause any restored `pg_cron` jobs or database webhooks on the isolated target so it cannot emit side-effects, and record UTC `restore_completed_at` (`rto_seconds` matching `(restore_completed_at - restore_started_at)`, `<= 14400`).
3. **Read-only post-restore schema, RLS, WORM, and availability checks (counts & booleans ONLY — zero PII, emails, user UUIDs, message bodies, or decrypted keys recorded):**
   Execute read-only SQL queries against the isolated target via `POST https://api.supabase.com/v1/projects/${TARGET_REF}/database/query` (bearer via `curl --config -` stdin from Doppler, asserting `TARGET_REF != "ifsccnjhymdmidffkzhl"` before every request):
   - **Migration head parity (`public._schema_migrations`):** Query `SELECT filename FROM public._schema_migrations ORDER BY filename DESC LIMIT 1;` (per `apps/web-platform/scripts/run-migrations.sh`), strip the trailing `.sql` suffix when recording `migration_head`, and verify exact equality with `expected_migration_head` (`^[0-9]{3}_[a-z0-9_]+$`) on `main`.
   - **RLS coverage on corpus-created `public` tables:** Query `pg_class` / `pg_namespace` for every table the migration corpus creates in the `public` schema, confirming `relrowsecurity = true` (`tables_missing_rls == 0`, `public_table_count >= 1`) and `relforcerowsecurity = false` (`tables_with_force_rls == 0`, preserving migration `038` owner-bypass).
   - **Shape (iv) service-role-only ledgers:** Query `pg_policies` and `information_schema.role_table_grants` for the Shape (iv) accountability ledgers listed in `scripts/check-tom4-rls-posture.sh`, confirming zero RLS policies (`shape_iv_zero_policy_verified: true`) and zero `anon`/`authenticated` grants (`shape_iv_client_grants == 0`).
   - **`is_workspace_member` helper pin:** Query `pg_proc` / `pg_language` for `public.is_workspace_member`, confirming `prosecdef = true`, `lanname = 'plpgsql'`, and `search_path = public, pg_temp` (`is_workspace_member_definer_pinned: true`).
   - **26 WORM trigger functions across 26 ledgers:** Query `pg_proc` and `pg_trigger` to confirm `worm_trigger_function_count == 26` and `worm_guarded_ledger_count == 26` (matching `scripts/check-tom4-rls-posture.sh` Assertion 17). Execute a single rolled-back negative `UPDATE`/`DELETE` probe inside `BEGIN; ... ROLLBACK;` against a **populated** guarded ledger in the **isolated target** (e.g., `public.tc_acceptances` or `public.scope_grants`, or inserting a synthetic row inside the same rolled-back transaction before attempting `UPDATE`/`DELETE` — note that dark 0-row OpenCode `guard_*_worm` ledgers would affect 0 rows and never fire a `BEFORE UPDATE OR DELETE FOR EACH ROW` trigger) and confirm it raises `SQLSTATE` `P0001` or `42501` (`worm_negative_mutation_probe_blocked: true`).
   - **Non-PII personal-data availability counts:** Query integer counts ONLY (`SELECT count(*) FROM auth.users`, `public.users`, `public.workspaces`, `public.conversations`, `public.messages`) and verify `byok_ciphertext_rows_intact: true` against `public.api_keys` (confirming non-null ciphertext/IV/tag columns exist on `public.api_keys` — not dark 0-row `public.api_key_versions` — without ever decrypting or selecting raw ciphertext).
   - Record UTC `verify_completed_at`.
4. **Mandatory teardown & zero-residue proof:** Delete the isolated non-production restore target immediately after verification via the Supabase Management API (never targeting `ifsccnjhymdmidffkzhl`), confirm HTTP `404` on follow-up `GET`, shred any local scratch query output (`local_artifacts_shredded: true`), and record UTC `teardown_completed_at` with `(teardown_completed_at - restore_started_at) <= 14400s` (4-hour maximum non-production retention dwell):

   ```bash
   [[ -n "${TARGET_REF:-}" && "$TARGET_REF" != "ifsccnjhymdmidffkzhl" ]] || exit 1
   doppler run --no-fallback -p soleur -c prd --only-secrets SUPABASE_ACCESS_TOKEN -- \
     bash -c '
       printf "header = \"Authorization: Bearer %s\"\n" "$SUPABASE_ACCESS_TOKEN" | \
         curl -fsS -X DELETE --config - "https://api.supabase.com/v1/projects/${1}" >/dev/null
       code="$(printf "header = \"Authorization: Bearer %s\"\n" "$SUPABASE_ACCESS_TOKEN" | \
         curl -sS -o /dev/null -w "%{http_code}" --config - "https://api.supabase.com/v1/projects/${1}")"
       [[ "$code" == "404" ]] || { printf "expected 404 after delete, got %s\n" "$code" >&2; exit 1; }
     ' _ "$TARGET_REF"
   ```

### Arm (b) — Live Off-Host R2 LUKS2 Header + Passphrase Restore Proof

Execute the committed RAM-only (`/dev/shm`) restore proof without touching `web-1`, using the canonical hardened privileged-bash + Doppler invocation from `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` P5 Step 7 (requires separate verbatim operator authorization):

```bash
# Runs scripts/r2-luks-header-move.sh restore-proof against Soleur R2 bucket
# soleur-workspaces-luks-header (RAM-only /dev/shm, zero disk persistence, closed-grammar output).
# `-p` + cleared shell env vars are required by scripts/r2-luks-header-move.sh Step 0 hardening.
doppler run --no-fallback -p soleur -c prd_workspaces_luks \
  --only-secrets WORKSPACES_HEADER_R2_ACCESS_KEY_ID,WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY,WORKSPACES_HEADER_R2_ENDPOINT,WORKSPACES_LUKS_KEY -- \
  /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 \
  /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh restore-proof --bucket-class web1
```

Map the output and fail-closed preconditions into `r2_header_proof`:

- **Emitted by `do_restore_proof`:** `bucket_class` (`"web1"`), `restore_proof` (`"ok"`), `count` -> `header_count` (`>= 1`), `matched_count` (`>= 1`, `<= header_count`), `luks_version` (`2`), `uuid_match` (`"equal"`), `header_restore` (`"ok"`), `passphrase_test` (`"ok"`), `neg_control` (`"refused"`, wrong passphrase exit `2`), `manifest` -> `manifest_sha256` (64-hex), and 8-hex `uuid_prefix` ONLY (never a full LUKS UUID).
- **Enforced internally as fail-closed preconditions by `scripts/r2-luks-header-move.sh`:** `script: "scripts/r2-luks-header-move.sh"`, `soleur_endpoint_verified: true` (`WORKSPACES_HEADER_R2_ENDPOINT == SOLEUR_HOST`), `cipher: "aes-xts-plain64"`, and `tmpfs_shm_only: true` (`/dev/shm` scratch with trap cleanup).

### Arm (c) — Synthetic LUKS2 Header-Wipe / Restore / Sentinel Readback Proof

Executed strictly on a **local Linux workstation** using a RAM-backed loopback image under `/dev/shm` (`sudo` / `CAP_SYS_ADMIN` local-only; zero remote host access, **never** `hcloud_volume.workspaces_luks`, and **never** real user data):

```bash
# Local workstation loopback proof ONLY — requires local Linux root/CAP_SYS_ADMIN + cryptsetup + losetup.
set -euo pipefail
WORK="$(mktemp -d /dev/shm/g2-synth-luks.XXXXXX)"
MAPPER="g2_synth_luks_$$"
LOOP=""
cleanup() {
  sudo umount "$WORK/mnt" 2>/dev/null || true
  sudo cryptsetup close "$MAPPER" 2>/dev/null || true
  [[ -n "$LOOP" ]] && sudo losetup -d "$LOOP" 2>/dev/null || true
  find "$WORK" -type f -exec shred -u {} + 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

dd if=/dev/zero of="$WORK/disk.img" bs=1M count=64 status=none
head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$WORK/pass.key"
chmod 600 "$WORK/pass.key"
LOOP="$(sudo losetup --find --show "$WORK/disk.img")"

# 1. Format LUKS2 (aes-xts-plain64, 512-bit), write synthetic sentinel, back up header
sudo cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 "$LOOP" "$WORK/pass.key"
sudo cryptsetup open --key-file "$WORK/pass.key" "$LOOP" "$MAPPER"
sudo mkfs.ext4 -q "/dev/mapper/$MAPPER"
mkdir -p "$WORK/mnt"
sudo mount "/dev/mapper/$MAPPER" "$WORK/mnt"
printf 'g2-synthetic-sentinel-%s\n' "$(date -u +%Y%m%dT%H%M%SZ)" | sudo tee "$WORK/mnt/sentinel.txt" >/dev/null
PRE_SHA="$(sudo sha256sum "$WORK/mnt/sentinel.txt" | awk '{print $1}')"
sudo umount "$WORK/mnt"
sudo cryptsetup close "$MAPPER"
sudo cryptsetup luksHeaderBackup "$LOOP" --header-backup-file "$WORK/header.bin"

# 2. Wipe primary LUKS2 header region and prove negative open fails
sudo dd if=/dev/zero of="$LOOP" bs=1M count=16 conv=notrunc status=none
! sudo cryptsetup open --key-file "$WORK/pass.key" "$LOOP" "$MAPPER"

# 3. Restore LUKS2 header, reopen, mount read-only, and verify sentinel SHA-256 parity
sudo cryptsetup luksHeaderRestore "$LOOP" --header-backup-file "$WORK/header.bin"
sudo cryptsetup open --key-file "$WORK/pass.key" "$LOOP" "$MAPPER"
sudo mount -o ro "/dev/mapper/$MAPPER" "$WORK/mnt"
POST_SHA="$(sudo sha256sum "$WORK/mnt/sentinel.txt" | awk '{print $1}')"
[[ "$PRE_SHA" == "$POST_SHA" ]]
printf 'synth_luks_proof=ok pre_sha=%s post_sha=%s\n' "$PRE_SHA" "$POST_SHA"
```

### Arm (d) — Scope-Boundary Attestation, Same-Day Re-Check, and Offline Verifier Grade

Assemble the redacted JSON evidence bundle (exact closed schema `soleur.web1_g2_restore_evidence.v1`, zero extra keys, zero PII, zero emails, zero full UUIDs outside `bundle_id`, zero IP literals, zero secrets/connection strings, zero literal production Hetzner numeric IDs, zero raw dumps) and grade it offline:

```bash
source tests/scripts/lib/web1-g2-restore-evidence-gate.sh
web1_g2_grade_restore_evidence /path/to/g2-restore-evidence.json \
  --expected-migration-head "<current_main_migration_head>"
```

Expected passing output:

```text
VERDICT=PASS restore_drill_verified=true ref_issue=14081 migration_head=<NNN_slug> worm_triggers=26/26 rto_seconds=<n> rpo_seconds=<n> target_region=<eea_region> r2_uuid_prefix=<8hex>
```

---

## 4. Synthesized Evidence Bundle Template (`soleur.web1_g2_restore_evidence.v1` — Fail-Closed Placeholder Only)

> **Fail-closed placeholder notice (Condition C3):** Every value below is synthesized for schema illustration only and represents **zero** live drill execution. `execution_mode` is intentionally set to `"template_placeholder"` and `bundle_id` carries `"template-placeholder"` so the raw template itself ALWAYS grades `VERDICT=HOLD` (`invalid_execution_mode`, `bundle_id_placeholder_forbidden`) if passed to `web1_g2_grade_restore_evidence` on live wall-clock time. Never commit real personal data, emails, full user/LUKS UUIDs, IP addresses, tokens, connection strings, or production Hetzner numeric IDs into this public repository (`LC-02`).

```json
{
  "schema": "soleur.web1_g2_restore_evidence.v1",
  "ref_issue": 14081,
  "bundle_id": "g2-drill-template-placeholder",
  "execution_mode": "template_placeholder",
  "ssh_used": false,
  "generated_at": "2026-12-28T11:30:00Z",
  "valid_until": "2027-01-04T10:42:00Z",
  "same_day_recheck": {
    "checked_at": "2026-12-28T11:25:00Z",
    "prd_latest_backup_status": "COMPLETED",
    "prd_latest_backup_is_physical": true,
    "prd_latest_backup_age_seconds": 28800,
    "prd_migration_head": "213_opencode_offboarding_legal_hold_hardening",
    "r2_manifest_sha256": "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90",
    "g6_owner_classification_verified": true,
    "arms_length_customer_accounts": 0
  },
  "postgres_restore": {
    "source_project_ref": "ifsccnjhymdmidffkzhl",
    "target_project_ref": "soleur-g2-isolated-nonprod",
    "target_environment": "isolated_nonprod",
    "production_mutated": false,
    "source_region": "eu-west-1",
    "target_region": "eu-west-1",
    "backup_type": "physical_daily",
    "backup_status": "COMPLETED",
    "pitr_enabled": false,
    "backup_created_at": "2026-12-28T03:30:00Z",
    "restore_started_at": "2026-12-28T10:00:00Z",
    "restore_completed_at": "2026-12-28T10:42:00Z",
    "verify_completed_at": "2026-12-28T11:05:00Z",
    "teardown_completed_at": "2026-12-28T11:20:00Z",
    "migration_head": "213_opencode_offboarding_legal_hold_hardening",
    "expected_migration_head": "213_opencode_offboarding_legal_hold_hardening",
    "public_table_count": 72,
    "tables_missing_rls": 0,
    "tables_with_force_rls": 0,
    "shape_iv_zero_policy_verified": true,
    "shape_iv_client_grants": 0,
    "is_workspace_member_definer_pinned": true,
    "worm_trigger_function_count": 26,
    "worm_guarded_ledger_count": 26,
    "worm_negative_mutation_probe_blocked": true,
    "worm_negative_mutation_sqlstate": "P0001",
    "auth_users_count": 23,
    "public_users_count": 23,
    "workspaces_count": 12,
    "conversations_count": 40,
    "messages_count": 200,
    "byok_ciphertext_rows_intact": true,
    "rto_seconds": 2520,
    "rpo_seconds": 23400,
    "teardown": {
      "executed": true,
      "target_deleted_verified": true,
      "surviving_restore_targets": 0,
      "local_artifacts_shredded": true
    }
  },
  "r2_header_proof": {
    "script": "scripts/r2-luks-header-move.sh",
    "bucket_class": "web1",
    "soleur_endpoint_verified": true,
    "restore_proof": "ok",
    "header_count": 1,
    "matched_count": 1,
    "luks_version": 2,
    "cipher": "aes-xts-plain64",
    "uuid_match": "equal",
    "header_restore": "ok",
    "passphrase_test": "ok",
    "neg_control": "refused",
    "tmpfs_shm_only": true,
    "manifest_sha256": "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90",
    "uuid_prefix": "a1b2c3d4"
  },
  "synthetic_luks_proof": {
    "synthetic_only": true,
    "luks_version": 2,
    "cipher": "aes-xts-plain64",
    "key_size_bits": 512,
    "post_wipe_open_refused": true,
    "header_restore_ok": true,
    "reopen_ok": true,
    "pre_wipe_sentinel_sha256": "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0",
    "post_restore_sentinel_sha256": "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0",
    "sentinel_readback_match": true,
    "cleanup_shredded": true
  },
  "scope_boundary": {
    "supabase_postgres_restored": true,
    "supabase_storage_covered": false,
    "workspaces_luks_payload_backed_up": false,
    "workspaces_luks_legacy_residual_disclosed": true,
    "git_data_store_mutated_by_web1_replace": false,
    "zero_risk_acceptance_waiver_used": true,
    "external_posture_claims_made": false
  }
}
```
