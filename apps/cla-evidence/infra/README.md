# cla-evidence — Terraform root

Provisions the off-site evidence archive for the CLA signature flow on the
**Soleur** Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`, moved from
the legacy account in `#13199` P6): `soleur-cla-evidence` R2 bucket (Cloudflare
Inc, US — see Region below; Cloudflare R2 Lock Rules with a 10-year age-based
retention floor providing write-once-read-many (WORM) semantics).

**Owner:** deruelle / <ops@jikigai.com>
**Issues:** #3209, #13199 (P6), #14141
**Runbook:** `knowledge-base/engineering/operations/runbooks/cla-signature-evidence-retrieval.md`
**Retention:** indefinite. The Lock Rule sets a 10-year **floor** (`maxAgeSeconds = 315360000`) from object creation — a minimum period during which an object cannot be deleted, not a ceiling. Nothing removes an object when that period expires (Art. 30 PA-7 §(f)).
**Region:** `weur` (Western Europe, best-effort per Cloudflare R2 placement). This is a **location hint, not a jurisdiction** -- the bucket sits on Cloudflare's `default` (standard, non-EU-tier) jurisdiction. Do not cite it as a data-residency or transfer safeguard: custody by Cloudflare, Inc. (US) is a Chapter V transfer regardless (Art. 30 PA-7 §(e)).

## Change-control gate

Edits to this root must:

1. Be reviewed by both CTO and COO equivalents (or the agent-domain leaders for
   `soleur:engineering` and `soleur:operations`).
2. Carry an explicit per-command ack at apply time
   (`hr-menu-option-ack-not-prod-write-auth`) — the operator runs
   `terraform plan`, the assistant shows the diff, the operator types go-ahead,
   then the assistant runs `terraform apply -auto-approve`.
3. Never relax `prevent_destroy` or the 10-year (`maxAgeSeconds = 315360000`)
   Lock Rule retention floor without paired updates to `gdpr-policy.md`
   (off-site-archive balancing test) and the inspection runbook.

## Single-writer apply

The R2 backend has no lock (per institutional learning
`2026-03-21-terraform-state-r2-migration.md` — R2 lacks S3 conditional writes
needed for `use_lockfile = true`). Two operators applying simultaneously will
overwrite each other's state. Coordinate via the standard `#ops` Slack channel
before running `terraform apply` here.

## Retention enforcement (R2 native Lock Rules)

Cloudflare R2 does NOT implement the S3 `PutObjectLockConfiguration` API
surface — verified empirically during the 2026-05-16 bootstrap (PR #3201).
The native equivalent is the R2 Lock Rules REST endpoint:

```text
PUT /accounts/{account_id}/r2/buckets/{bucket_name}/lock
Body: {"rules":[{"id":"...","enabled":true,"prefix":"","condition":{"type":"Age","maxAgeSeconds":315360000}}]}
```

A `null_resource` in `object_lock.tf` calls this endpoint via `curl --config -`
using `var.cf_admin_token` (enforced non-empty via `lifecycle.precondition`).
The `cloudflare_r2_bucket_lock` provider resource ships only for object-key-level
rule-based age/date conditions — a different feature surface — so the `curl`
shim remains the bridge until a native TF resource for the bucket-default
endpoint ships.

### Mandatory post-apply verification (operator step)

After every `terraform apply` that touches this root, verify the live Lock Rule:

```bash
CF_ADMIN_TOKEN_BOOTSTRAP=<Soleur R2 Lock Rules token> \
CF_ACCOUNT_ID=66d4f93f7397f196544e9fe84c3557c2 \
R2_CLA_EVIDENCE_BUCKET=soleur-cla-evidence \
  bash apps/cla-evidence/infra/main.test.sh --live --strict-rule-count
```

The `--live --strict-rule-count` check GETs `/accounts/{id}/r2/buckets/<name>/lock`
and asserts exactly one enabled bucket-wide (`prefix == ""`) Age rule with
`maxAgeSeconds >= 315360000` exists. Exit code 0 confirms the WORM guarantee is
live; non-zero means the Lock Rule provisioner failed and the bucket is
unprotected.

## Runtime S3 credentials & dead-token retirement (`#14141`)

- **Runtime R2 S3 pair (`R2_CLA_EVIDENCE_ACCESS_KEY_ID`, `R2_CLA_EVIDENCE_SECRET`):**
  minted directly via the Soleur Cloudflare dashboard (**R2 → Manage R2 API Tokens**,
  Object Read & Write, scoped strictly to `soleur-cla-evidence`), staged via
  `scripts/r2-mint-receive.py`, and synced to Doppler `soleur/prd_cla` (surfaced
  to `.github/workflows/cla-evidence.yml` and `.github/workflows/cla-evidence-timestamp.yml`
  via `DOPPLER_TOKEN_CLA`). Generic `cloudflare_api_token` values cannot be used
  as R2 SigV4 HMAC credentials (`2026-05-18-cla-evidence-r2-s3-creds-not-derived.md`).
- **Permission change vs the retired `iam.tf` token (recorded, not an accident):** the retired
  `cla_evidence_object_write` token was write-only (permission group
  `Workers R2 Storage Bucket Item Write`; `iam.tf` split object-write from state-write so a
  compromised object-write token could not rewrite state). The runtime pair is **Object Read & Write**
  because its consumers read as well as write:
  `.github/workflows/cla-evidence-timestamp.yml` (`Build manifest` step) runs
  `aws s3api list-objects-v2` over `signatures/`, `allowlist/` and `tombstones/` with this pair;
  `apps/cla-evidence/scripts/inspect-evidence.sh` (the operator retrieval path) runs
  `s3api list-objects-v2` and `s3 cp s3://<bucket>/<key> -` (GET) with it; and the `#13199` P6
  cutover's `probe-legacy` / `boundary-check --live` modes list and GET with it. A write-only pair would
  fail all of these. The retired `iam.tf` token never served them (zero live consumers), and the runtime
  pair it is compared with was already Object Read & Write before P6 (`bootstrap.sh` mint instructions).
  The object-write vs state-write separation is now enforced by bucket scoping: this pair is scoped to
  `soleur-cla-evidence` only, and Terraform state (`soleur-terraform-state`) is reachable only with
  `TF_STATE_AWS_*` in `soleur-infra-privileged/prd`. The pair is dashboard-minted, so its scope and
  rotation are recorded here and in the `#13199` P6 receipt, not in Terraform.
- **Retired Terraform tokens (`#14141`, `#13199` P6):** the two legacy
  `cloudflare_api_token` resources previously declared in `iam.tf`
  (`cla_evidence_object_write` and `cla_evidence_state_write`) had zero live
  consumers and were retired via dashboard revocation and
  `removed-legacy-tokens.tf` (`lifecycle { destroy = false }`). `main.test.sh`
  enforces that `iam.tf` remains absent and zero `cloudflare_api_token`
  resources exist in this root.

## NOT in this root

- `cloudflare_api_token` resources — retired in `#14141`; runtime S3 credentials
  are dashboard-minted bucket-scoped R2 API Tokens.
- IP-allowlist on tokens — rejected at plan-review.
- Read-only standing tokens. Read access is generated ad-hoc via the Soleur
  Cloudflare dashboard at retrieval time (see retrieval runbook §3).

## PR plan matrix

This root carries `.pr-plan-skip` (#10715, updated in `#13199` P6):
`null_resource.cla_evidence_object_lock` enforces a non-empty `cf_admin_token`
precondition and carries `triggers.token_hash = sha256(var.cf_admin_token)`,
which Tier-A PR `plan` credentials do not supply. `infra-validation.yml`'s
`validate` job still runs `terraform fmt -check -recursive`, `terraform validate`,
`terraform test` (`tests/validation.tftest.hcl`), and `main.test.sh` on every PR
touching this root.
