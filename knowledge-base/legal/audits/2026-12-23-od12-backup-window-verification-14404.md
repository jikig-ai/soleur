---
title: "Live OD-12 Backup-Window Verification Record — OpenRouter Hosted OpenCode"
type: compliance-verification
status: complete
date: 2026-12-23
issue: 14404
related_issues: [13980, 14416, 14417]
brand_survival_threshold: single-user incident
---

# Live OD-12 Backup-Window Verification Record (`#14404`)

**Purpose:** Empirical read-only verification of live Supabase and Hetzner Cloud backup and snapshot retention windows required by `OD-12` (CLO L2 + CTO/CLO Owner Co-Sign Matrix, Ref `#14404`, Ref `#13980`) before publishing any `<= 30d` encrypted backup-expiry bound for revoked/deleted hosted OpenCode credentials in Stage-3 PR D.

**Regulatory basis:** GDPR Art. 5(1)(e) (storage limitation), Art. 17 (erasure propagation into backups), and Art. 32(1)(c) (restoration posture). This is an empirical retention verification record; it does not activate any Stage-3 flag (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `$0.00` spend, zero edits to `docs/legal/*`).

---

## 1. Measurement Provenance

- **Measured timestamp (UTC):** `2026-12-23T19:35:42Z`
- **Access method:** Read-only vendor REST APIs via Doppler secrets (`soleur/prd` and `soleur/prd_terraform`), bearer passed strictly on `curl --config -` stdin, zero SSH, zero mutations, zero secret values or PII logged.

### Exact Read-Only Commands Executed

```bash
# 1. Supabase Management API (production application project)
doppler run -p soleur -c prd --only-secrets SUPABASE_ACCESS_TOKEN,SUPABASE_PROJECT_REF -- bash -c '
  printf "header = \"Authorization: Bearer %s\"\n" "$SUPABASE_ACCESS_TOKEN" \
    | curl --disable --noproxy "*" -sS --max-time 30 -w "\n%{http_code}" --config - \
        "https://api.supabase.com/v1/projects/${SUPABASE_PROJECT_REF}/database/backups"
'

# 2. Hetzner Cloud API (read-only Tier-A token: servers, snapshots, backups)
doppler run -p soleur -c prd_terraform --only-secrets HCLOUD_TOKEN_READONLY -- bash -c '
  for path in "servers?per_page=50" "images?type=snapshot&per_page=50" "images?type=backup&per_page=50"; do
    printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY" \
      | curl --disable --noproxy "*" -sS --max-time 30 -w "\n%{http_code}" --config - \
          "https://api.hetzner.cloud/v1/${path}"
  done
'
```

---

## 2. Live Supabase Database Backup Window

- **HTTP status:** `200`
- **Project ref:** `ifsccnjhymdmidffkzhl` (`soleur-web-platform`)
- **Region:** `eu-west-1`
- **Point-in-time recovery (`pitr_enabled`):** `false`
- **WAL-G enabled (`wal_g_enabled`):** `null`
- **Backup count:** `8` physical daily backups (`is_physical_backup: true`), all status `COMPLETED`
- **Observed date span:** oldest `2026-12-16T03:33:41.447Z` to newest `2026-12-23T03:33:39.593Z` (**7-day rolling daily physical backup window**)

**Assessment:** Verified **7-day rolling daily physical backup window** (`7d <= 30d`). Deleted rows or NULLed `api_key_versions` ciphertext columns age out of live Supabase physical backups within 7 days.

---

## 3. Live Hetzner Cloud Backups & Snapshots

- **HTTP status:** `200` on all three endpoints (`servers?per_page=50`, `images?type=snapshot&per_page=50`, `images?type=backup&per_page=50`).
- **Automated server backups (`backup_window`):** `null` (disabled) on **all 6** running servers:

| Server ID | Name | Status | `backup_window` |
|---|---|---|---|
| `123931471` | `soleur-web-platform` | `running` | `null` (disabled) |
| `179600116` | `soleur-inngest` | `running` | `null` (disabled) |
| `180183102` | `soleur-registry` | `running` | `null` (disabled) |
| `181190882` | `soleur-web-2` | `running` | `null` (disabled) |
| `181384015` | `soleur-bastion` | `running` | `null` (disabled) |
| `182452228` | `soleur-git-data` | `running` | `null` (disabled) |

- **Manual snapshots (`images?type=snapshot`):** `count: 0` (`[]`)
- **Automated backup images (`images?type=backup`):** `count: 0` (`[]`)
- **Terraform parity (`apps/web-platform/infra/*.tf`):** `hcloud_server` definitions omit `backups = true` (provider default `false`).

**Scope caveat (`#13365` precedent):** This read proves zero live Hetzner server backup windows, zero live Hetzner snapshots, and zero live Hetzner backup images at `2026-12-23T19:35:42Z`. It does not independently prove the historical absence of any snapshot deleted outside retained API action history, nor does it cover off-host stores (such as Cloudflare R2 LUKS header escrow or Supabase, which is verified separately in Section 2 above).

---

## 4. Related Legal Corpus Alignment & Re-Evaluation Triggers

- **Immediate dark-template corrections (CLO C3, same PR):** Because live measurement confirmed `pitr_enabled=false` on Supabase and `backup_window=null` on all 6 Hetzner servers, `knowledge-base/legal/data-processing-agreement-template.md` Schedule 4 TOM 9 (Restoration) and `knowledge-base/legal/article-30-register.md` (Cross-Cutting TOMs `Resilience`) are updated in lockstep in this PR so neither document contradicts this verified live state.
- **Public legal copy (`docs/legal/*`):** Untouched in Stage-2.5a (`TC_VERSION` stays `2.6.2`). The `<= 30d` backup-expiry disclosure for hosted OpenCode credentials may be published in Stage-3 PR D (`W32`) based on this verified 7-day rolling Supabase window + disabled Hetzner backups posture.
- **Re-evaluation triggers:** Enabling Supabase PITR, changing the Supabase plan/backup retention tier, enabling `backups = true` on any `hcloud_server`, or creating persistent Hetzner snapshots invalidates this record and requires fresh measurement before any affected legal disclosure relies on it.
- **Remaining Stage-3 PR D gates:** Post-`2027-01-10` CLO live public OpenRouter DPA read-back (`#14416`), standalone `OD-08` (`#14514`), `D7` (`#9773`), and `W27`–`W40` remain required prior to enabling `FLAG_OPENCODE_OPENROUTER_BYOK` or `FLAG_OPENCODE_ENGINE`.
