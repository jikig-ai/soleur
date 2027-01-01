# infra/rundevoo-run

Terraform root for the `rundevoo.run` Cloudflare zone — parked domain for a
future Soleur test/product surface (issue #12971; the product shape is the
deferred follow-up #12972). Phase 1 ships a safe-by-default DNS posture only:

- RFC 7505 null MX (`MX 0 .`), `v=spf1 -all`, DMARC `p=reject`, DNSSEC.
- No site, no app, no mail-sending surface.

## Backend

R2 (`soleur-terraform-state-pr-readable`, key `rundevoo-run/terraform.tfstate`,
`use_lockfile = false` — R2 has no S3 conditional writes; the apply workflow's
`concurrency` group is the single-writer mechanism). Pattern copied from
`apps/cla-evidence/infra/main.tf` and moved to the PR-readable bucket in `#14331` PR C.

## Credential tiers

| Tier | Credential | Scope | Where |
|---|---|---|---|
| Persistent (CF API) | `CF_API_TOKEN_RUNDEVOO` → `TF_VAR_cf_api_token_rundevoo` | Zone Read + DNS Write + Zone Settings Write on `rundevoo.run` only | Doppler `soleur/prd_terraform`; no default in `variables.tf` — fail closed |
| Ephemeral (CF bootstrap) | `CF_ADMIN_TOKEN_BOOTSTRAP` (1h dashboard mint) | User → API Tokens → Edit + Zone → Zone → Read | `bootstrap.sh` only; trap-revoked on EXIT |
| R2 state Tier A (read-only) | `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` (post-O2 pair `6034323d`) | Object Read only on `soleur-terraform-state-pr-readable` | Doppler `soleur/prd_terraform`; used by `rundevoo-destroy-required` and sufficient for local read-only `terraform plan` |
| R2 state Tier B (read/write) | `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY` (pair `f5eadf32`) | Object Read & Write on `soleur-terraform-state` and `soleur-terraform-state-pr-readable` | Doppler `soleur-infra-privileged/prd`; used by `apply-rundevoo-infra.yml::apply` (which refuses Tier-A fallback) and `scheduled-terraform-drift.yml` |

Local read-only plan invocation (never apply locally — `use_lockfile = false`):

```bash
cd infra/rundevoo-run
export TF_VAR_cf_api_token_rundevoo="$(doppler secrets get CF_API_TOKEN_RUNDEVOO --plain -p soleur -c prd_terraform)"
export AWS_ACCESS_KEY_ID="$(doppler secrets get AWS_ACCESS_KEY_ID --plain -p soleur -c prd_terraform)"
export AWS_SECRET_ACCESS_KEY="$(doppler secrets get AWS_SECRET_ACCESS_KEY --plain -p soleur -c prd_terraform)"
terraform init -input=false
terraform plan
```

**ADR-320 / `G9b` closed allowlist (`tests/scripts/test-infra-privileged-tier-census.sh`):**
Because this root's state is PR-readable (`soleur-terraform-state-pr-readable`), CI
permits only `cloudflare_zone`, `cloudflare_record`, and `cloudflare_zone_dnssec`
resources (plus `variable "cf_api_token_rundevoo"` and zero `data`, `output`,
`module`, `ephemeral`, `check`, `provisioner`, `.tf.json`, `.tofu*`, `*override*`,
auto-loaded var files, subdirectories, symlinks, BOM, `/* */` block comments,
`<<` heredocs, `\u`/`\U` escapes, or multi-line block headers). Verify edits locally with
`bash tests/scripts/test-infra-privileged-tier-census.sh`.

There is deliberately **no** `cloudflare_api_token` resource or
`data.cloudflare_api_token_permission_groups` in this root — that data source
needs `User → API Tokens → Read`, which the zone-scoped token lacks, and
declaring it makes `rundevoo-destroy-required` (`.github/workflows/apply-rundevoo-infra.yml`)
and `scheduled-terraform-drift.yml` permanently red. Separately, this root carries
`.pr-plan-skip` so `infra-validation.yml`'s stateless PR `plan` matrix skips it
while `rundevoo-destroy-required` plans it against its own state (Ref `#14331`).

DNSSEC is covered by **DNS Write** — `PATCH /zones/{id}/dnssec`'s accepted
permission per the API reference — not a separate group.

## Bootstrap

```bash
CF_ADMIN_TOKEN_BOOTSTRAP=<1h token> bash infra/rundevoo-run/bootstrap.sh
```

Mints the zone-scoped token (name `soleur-tf-rundevoo-run`), writes it to
Doppler `prd_terraform` as `CF_API_TOKEN_RUNDEVOO` with a byte-exact read-back,
and verifies coverage by live probe (GET zone/records/dnssec + a
create-delete TXT write probe + a negative probe against the soleur.ai zone
id). Re-run to rotate; the script revokes the previous same-named token and
self-revokes the admin token on EXIT.

**Cross-app coupling:** sources
`apps/cla-evidence/scripts/_cf-admin-token.sh` for the verify / self-revoke /
confined-curl helpers. If that file moves or is deleted, this script breaks —
update the `source` line and this note together.

## Apply path

The zone pre-exists (Cloudflare Registrar created it at purchase) and is
adopted by the committed `import {}` block in `zone.tf` with the literal zone
id — `terraform apply` from empty state reproduces zone + records with no
extra steps. Post-merge apply runs via
`.github/workflows/apply-rundevoo-infra.yml`; scheduled drift via the 4th
`scheduled-terraform-drift.yml` matrix leg, which also runs
`scripts/rundevoo-dns-set-equality.sh` (a refreshing plan cannot see
out-of-band *added* records — the REST whole-list probe covers that).

## Failure modes

- **Zone deleted/recreated:** the zone id changes. On a fresh backend the
  committed `import {}` read of the stale id hard-fails; with state present
  the import block is skipped and the zone plans as a CREATE (name-collision
  error or duplicate pending zone) — loud either way, and the set-equality
  probe fails closed on the stale literal id. Fix by updating `zone.tf`.
- **Cloudflare API token revoked/expired (`401/403` during provider plan/apply or `rundevoo-dns-set-equality.sh`):** re-run `bootstrap.sh` to rotate `CF_API_TOKEN_RUNDEVOO`.
- **R2 S3 backend `403` (`terraform init` or state write):** do **not** run `bootstrap.sh`; check the R2 state credentials on `soleur-terraform-state-pr-readable` — Tier-A `soleur/prd_terraform` `AWS_*` (post-O2 read-only pair `6034323d`) for `rundevoo-destroy-required`/local plans, or Tier-B `soleur-infra-privileged/prd` `TF_STATE_AWS_*` for `apply-rundevoo-infra.yml::apply`/drift.
- **Out-of-band DNS edit:** drift plan (`-detailed-exitcode`) reds on changes
  Terraform manages; the set-equality probe reds on added records.
- **Serving surface ≠ DNS enumeration:** the probe watches the record set
  only. Zone-config objects that need no DNS record — Worker routes
  (without custom domains), Snippets, redirect/transform rules — are
  dormant without a record but outside the probe's set. The zone-scoped
  token cannot create them (no Workers scope), so the residual requires
  account-level compromise; noted so a future phase doesn't mistake DNS
  equality for complete serving-surface coverage.
- **DNSSEC disable out-of-band:** invisible to plan (`status` is
  computed-only) — the probe asserts `GET /zones/{id}/dnssec` is
  `active|pending`.
