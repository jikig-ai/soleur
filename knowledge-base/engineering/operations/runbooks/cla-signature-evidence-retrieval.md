---
category: legal
tags: [cla, evidence, r2, rfc-3161, gdpr, dmca, freetsa]
date: 2026-05-16
---

# CLA Signature Evidence Retrieval

Operations runbook for the off-site CLA evidence archive (`soleur-cla-evidence` R2 bucket, R2 Lock Rules age-based retention with a 10-year floor providing write-once-read-many (WORM) semantics). The bucket carries a `WEUR` location hint, which is a placement preference and **not** a jurisdictional restriction -- the bucket sits on Cloudflare's default, non-EU-tier jurisdiction, and custody by Cloudflare, Inc. (US) is a third-country transfer under Chapter V safeguarded by DPF + SCCs + CBPR (Art. 30 PA-7 §(e)). Covers IP-dispute response, DMCA notice handling, GDPR Article 17 erasure requests, and contributor-revocation flows.

**Cross-references:**

- Architecture: `apps/cla-evidence/infra/` (Terraform) + `apps/cla-evidence/scripts/` (helpers) + `.github/workflows/cla-evidence.yml` (sidecar) + `.github/workflows/cla-evidence-timestamp.yml` (monthly RFC 3161).
- Legal posture: [Privacy Policy §4.5 + §5.11](/docs/legal/privacy-policy.md), [DPD §2.3(d)+(n)](/docs/legal/data-protection-disclosure.md), [GDPR Policy §3.4](/docs/legal/gdpr-policy.md), CLA preambles §0.
- Adjacent runbook: [cloudflare-service-token-rotation.md](./cloudflare-service-token-rotation.md) (sibling read-token workflow for the Web Platform CDN tokens).

**Fixtures used in examples below are synthetic.** No real signer login, comment ID, or PR number appears in this document; substitute your real values per-incident. See `cq-test-fixtures-synthesized-only`.

---

## 1. Trigger

Open this runbook when ANY of the following occurs:

| Trigger | Typical urgency | Lead actor |
|---|---|---|
| DMCA takedown notice naming a Soleur contribution | 24h response window | CLO + ops |
| IP dispute (third-party claim that a contributor's submission infringes) | Per case; usually 7d initial response | CLO |
| GDPR Article 17 erasure request from a contributor | 30 days (Art. 12(3)) | CLO + ops |
| Contributor-initiated revocation of CLA signature | No statutory deadline; respond within 14d | CLO |
| FreeTSA monthly cron failure persists ≥3 consecutive months | Operational; switch to paid TSA | ops |

The first three are legal triggers — always loop in the CLO before any data movement (Section 2). The last two are operational.

---

## 2. Pre-step: confirm scope with CLO

Before generating any credentials or fetching any evidence:

1. Capture the request artifact (forwarded email, DMCA notice PDF, GDPR DSAR ticket) in the legal counsel's case folder.
2. CLO confirms in writing:
   - The legal basis for the response (DMCA, Art. 17, IP dispute).
   - The specific signers / PR numbers / time window in scope.
   - Whether the Art. 17(3)(e) defense-of-claims carveout applies (relevant for erasure requests only; see GDPR Policy §3.4).
3. Document the CLO sign-off in the incident ticket before proceeding. If the trigger is a GDPR erasure, the CLO sign-off must explicitly state whether the carveout is invoked or whether the deletion proceeds.

**Do not skip this step.** The off-site archive is the canonical evidence chain; ad-hoc reads still leave audit log entries (Section 8) and create a window where over-broad disclosure is possible. CLO scope-confirmation is the legal safeguard.

---

## 3. Read-token generation (ad-hoc, 24h TTL)

The runtime R2 S3 pair in Doppler `soleur/prd_cla` is a dashboard-minted, bucket-scoped Object Read & Write token on the Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`; the two legacy `iam.tf` tokens were retired in `#14141` / `#13199` P6). For ad-hoc inspection outside CI, operators generate a temporary 24-hour read-only token in the **Soleur** Cloudflare dashboard:

1. Navigate to **Cloudflare dashboard → R2 → Manage R2 API Tokens → Create API Token**.
2. Configure:
   - **Permissions:** Object Read (for the `soleur-cla-evidence` bucket only — set the bucket-level scope).
   - **TTL:** 24 hours (the dashboard default; do not extend).
   - **Specify bucket:** `soleur-cla-evidence`.
3. Copy the Access Key ID and Secret. **Do NOT add to Doppler.** Export to your local shell only:

   ```bash
   export R2_CLA_EVIDENCE_ACCESS_KEY_ID="<from dashboard>"
   export R2_CLA_EVIDENCE_SECRET="<from dashboard>"
   export R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence"
   export R2_CLA_EVIDENCE_ENDPOINT="https://<account>.r2.cloudflarestorage.com"
   ```

4. After the inspection is complete, revoke the token from the same dashboard page (**Manage R2 API Tokens → … → Delete**). Do NOT wait for the 24h TTL to expire.

---

## 4. Retrieve evidence by contributor

Use `apps/cla-evidence/scripts/inspect-evidence.sh` (the third schema-version consumer per learning #18; exits 3 on schema mismatch).

```bash
bash apps/cla-evidence/scripts/inspect-evidence.sh by-contributor <login>
```

Example (synthetic):

```bash
bash apps/cla-evidence/scripts/inspect-evidence.sh by-contributor synthetic-signer-1 \
  | tee /tmp/cla-evidence-contributor-synthetic-signer-1.json
```

Each record is emitted as one JSON object on stdout with a `_key` field appended showing the content-addressed R2 key. Pipe to `jq` for filtering (e.g., `jq 'select(.pr_of_record.number == 9999)'`).

If the script exits 3, the bucket contains a record with a `schema_version` other than `"1.0"` — file a P1 issue immediately; the evidence chain integrity is at risk.

---

## 5. Retrieve evidence by PR

```bash
bash apps/cla-evidence/scripts/inspect-evidence.sh by-pr <pr-number>
```

Example (synthetic):

```bash
bash apps/cla-evidence/scripts/inspect-evidence.sh by-pr 9999 \
  | tee /tmp/cla-evidence-pr-9999.json
```

Records are written content-addressed at `signatures/<sha>.json`. `by-pr` mode lists the full `signatures/` prefix and filters server-side by `.pr_of_record.number` matching the PR number — this avoids a second R2 PUT per sign event (no pointer prefix is maintained at write-time). The output is the same JSON shape as `by-contributor` with a `_key` field appended.

For allowlist-bypass records (bot accounts):

```bash
bash apps/cla-evidence/scripts/inspect-evidence.sh by-quarter 2026-q2
```

Note that `github-actions[bot]` (DB-id 41898282) is filtered upstream and will not appear in bypass records by design (per learning #2).

---

## 6. Notarized export for legal counsel

When evidence is being handed to outside counsel, bundle it with a fresh RFC 3161 timestamp so counsel can independently verify the chain:

1. Assemble the subset on local disk (output of Section 4 or 5):

   ```bash
   mkdir -p /tmp/cla-export/records
   bash apps/cla-evidence/scripts/inspect-evidence.sh by-pr <n> > /tmp/cla-export/records/pr-<n>.json
   ```

2. Build a fresh manifest of the subset and submit to FreeTSA:

   ```bash
   cd /tmp/cla-export
   sha256sum records/*.json > manifest.txt
   openssl ts -query -data manifest.txt -sha256 -cert -no_nonce -out request.tsq
   curl -sS --max-time 30 \
     -H "Content-Type: application/timestamp-query" \
     --data-binary @request.tsq \
     -o response.tsr \
     https://freetsa.org/tsr
   ```

3. Verify the export-time timestamp locally before sending:

   ```bash
   openssl ts -verify -in response.tsr -data manifest.txt \
     -CAfile <repo>/apps/cla-evidence/freetsa/cacert.pem \
     -untrusted <repo>/apps/cla-evidence/freetsa/tsa.crt
   ```

   Output must contain `Verification: OK`.

4. Bundle into a tarball and hash it. Also include the LATEST monthly RFC 3161 manifest+`.tsr` from the bucket (`timestamps/<yyyy-mm>/`) so counsel can verify the historical chain back to the original sign event:

   ```bash
   cp records/*.json .
   # Fetch the most-recent monthly manifest+.tsr pair. Keys under the month
   # prefix are per-run versioned (manifest-<run_id>-<run_attempt>.jsonl and
   # manifest-<run_id>-<run_attempt>.tsr); the transition month and earlier
   # months may also hold the legacy fixed pair manifest.jsonl and
   # manifest.tsr — this recipe resolves both shapes. Take the newest
   # manifest-*.jsonl by LastModified whose same-stem .tsr also exists: a
   # .jsonl without its sibling marks an incomplete run — skip it and take
   # the previous complete pair. A month prefix holds ~2 objects per run
   # attempt, so a single unpaginated listing is sufficient.
   PREFIX="timestamps/$(date -u +%Y-%m)/"
   LIST=$(aws --endpoint-url "$R2_CLA_EVIDENCE_ENDPOINT" s3api list-objects-v2      --bucket "$R2_CLA_EVIDENCE_BUCKET" --prefix "$PREFIX" --output json)
   [ -n "$LIST" ] || { echo "list-objects-v2 returned nothing for $PREFIX — transport/credential failure, not an empty month"; exit 1; }
   JSONL_KEY=$(printf '%s' "$LIST" | jq -r '
     [.Contents[]?.Key] as $all
     | [.Contents[]? | select(.Key | test("/manifest(-[0-9]+-[0-9]+)?\\.jsonl$"))]
     | sort_by(.LastModified) | reverse
     | first(.[] | select(.Key | sub("\\.jsonl$"; ".tsr") as $t | $all | index($t) != null))
     | .Key // empty')
   [ -n "$JSONL_KEY" ] || { echo "no complete monthly pair under $PREFIX — nothing to bundle"; exit 1; }
   TSR_KEY="${JSONL_KEY%.jsonl}.tsr"
   aws --endpoint-url "$R2_CLA_EVIDENCE_ENDPOINT" s3 cp \
     "s3://${R2_CLA_EVIDENCE_BUCKET}/${JSONL_KEY}" monthly.jsonl
   aws --endpoint-url "$R2_CLA_EVIDENCE_ENDPOINT" s3 cp \
     "s3://${R2_CLA_EVIDENCE_BUCKET}/${TSR_KEY}" monthly.tsr
   # Trust-anchor cross-check: the canonical latest manifest also lives on
   # the cla-signatures branch (the R2 token cannot write git). A sha256
   # mismatch means a non-workflow writer touched timestamps/ or a run's
   # git persist is still in flight — stop and flag; do NOT bundle.
   sha256sum monthly.jsonl | awk '{print $1}'
   git show "origin/cla-signatures:timestamps/$(date -u +%Y-%m)/manifest.jsonl" \
     | sha256sum | awk '{print $1}'
   tar czf /tmp/cla-export.tar.gz records/*.json manifest.txt request.tsq response.tsr monthly.tsr monthly.jsonl
   sha256sum /tmp/cla-export.tar.gz | tee /tmp/cla-export.tar.gz.sha256
   ```

5. Deliver to counsel: the tarball + the SHA-256 (out-of-band, e.g. by phone) so counsel can confirm the tarball was not modified in transit. Document the delivery (recipient, channel, timestamp) in the incident ticket.

6. Counsel verifies offline using only the bundled FreeTSA cacert (from the repo, also independently downloadable from `https://freetsa.org/files/cacert.pem`) — no Soleur infrastructure required.

---

## 7. GDPR Article 17 admin-override procedure (with tombstone protocol)

Use this procedure ONLY when the CLO has confirmed in writing that Article 17(3)(e) defense-of-claims **does NOT** apply (i.e., the contributor's data is not materially related to a live or reasonably anticipated legal claim). Resolves spec-flow gap #10.

### 7.1 Generate one-time admin token

Mint a 1-hour Cloudflare admin token whose scopes let the override driver edit
the bucket Lock Rule list AND self-revoke at the end. The token is operator-
minted per-incident (NEVER persisted in Doppler) and lives only in the
operator's local shell.

1. **Cloudflare dashboard → My Profile → API Tokens → Create Token → Create
   Custom Token**.
2. Configure:
   - **Permissions:**
     - `Account → Cloudflare R2 → Edit` (mutates the Lock Rule list).
     - `User → API Tokens → Edit` (lets the driver DELETE the token itself
       at the end — closes the residual-window risk).
   - **Account Resources:** the Soleur account (`66d4f93f7397f196544e9fe84c3557c2`) only.
   - **TTL:** 1 hour. Do not extend.
3. Copy the token value, then export it to the local shell alongside the
   other required vars (see `gdpr-override.sh --help` for the full list and
   exit-code matrix):

   ```bash
   export CF_ADMIN_TOKEN="<paste from dashboard>"
   # #13199 P6 (ADR-329 addendum): soleur-cla-evidence moved to the Soleur account (CF_ACCOUNT_ID).
   export CF_ACCOUNT_ID="$(doppler secrets get CF_ACCOUNT_ID -p soleur -c prd_terraform --plain)"
   export R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence"
   export R2_CLA_EVIDENCE_ENDPOINT="https://${CF_ACCOUNT_ID}.r2.cloudflarestorage.com"
   export TARGET_KEY="signatures/<sha>.json"      # output of §7.2
   export PRIOR_SHA="<sha>"                       # 64-char lowercase hex
   export GDPR_REQUEST_REF="<DSAR-or-incident-id>"
   export OVERRIDE_REASON="GDPR Article 17 erasure — Art. 17(3)(e) carveout confirmed inapplicable by CLO on <date>"
   export ADMIN_ACTOR="$(git config user.email)"
   ```

4. Sanity-check via `bash apps/cla-evidence/scripts/gdpr-override.sh --help`
   — the help text enumerates the exit-code semantics (0 success; 1 pre-PUT
   abort; 2 DELETE failed; 3 PUT-restore failed AFTER DELETE; 64 usage).
   Re-read these before invoking the override step in §7.3.

The driver self-revokes the admin token at the end of a successful run; if
the run aborts at exit code 3 (restore failed) the token is deliberately
left active so the operator can manually restore — revoke it via the same
dashboard page (My Profile → API Tokens → Roll/Delete) once the bucket is
back to canonical.

### 7.2 Locate the offending object

```bash
bash apps/cla-evidence/scripts/inspect-evidence.sh by-contributor <login> \
  | jq -r 'select(.pr_of_record.number == <pr>) | ._key'
# Example output: signatures/<sha>.json
```

Capture this key and the full record body — both are needed for the tombstone.

### 7.3 Delete the object via Lock Rule edit (driver-mediated)

The override is a single driver invocation. With the env vars from §7.1
exported, run:

```bash
doppler run -p soleur -c prd_cla -- \
  bash apps/cla-evidence/scripts/gdpr-override.sh --shape=enabled-false
```

The `doppler run -p soleur -c prd_cla --` wrapper supplies the R2 S3-compat
HMAC pair (the 32-char access key + 64-char SHA-256-derived secret) ONLY to
the DELETE / tombstone steps; the 53-char Cloudflare bearer admin token
flows separately to the curl-based lock-rule edits via `CF_ADMIN_TOKEN`.
Crossing the wires reproduces the `Credential access key has length 53,
should be 32` failure from PR #3919's first cron run — the driver enforces
the separation by construction.

What the driver does (mirrors `bash gdpr-override.sh --help`):

1. **Verify the admin token** via `GET /user/tokens/verify`; capture
   `result.id` for the self-revoke at the end.
2. **GET the current Lock Rule list** and snapshot it (byte-equal restore
   body). Aborts if `success != true`, `rule_count < 1`, or `maxAgeSeconds
   < 315360000` (mirrors `apps/cla-evidence/infra/main.test.sh:96-110`).
3. **PUT a temporarily-modified list** per `--shape=`. Default
   `--shape=enabled-false` flips `rules[0].enabled = false`. Fallbacks:
   `--shape=age-1s` (drops `maxAgeSeconds` to 1) and `--shape=narrow-prefix`
   (adds an override rule for `TARGET_KEY`; gated behind
   `--I-have-verified-precedence` because R2 multi-rule precedence is not
   yet empirically verified on the live bucket).
4. **DELETE the object** via `aws s3api delete-object` running under the
   `prd_cla` Doppler HMAC env. NO bypass-flag argument — the rule itself is
   temporarily disabled. If DELETE fails, the driver best-effort PUT-restores
   the snapshot, self-revokes the token, and exits 2 without writing a
   tombstone.
5. **PUT-restore the snapshot** (byte-equal), then verify via `bash
   apps/cla-evidence/infra/main.test.sh --live --strict-rule-count` —
   asserts the bucket is back to exactly one rule, age-floor intact. If
   PUT-restore FAILS the driver emits a `::error::CRITICAL` annotation and
   exits 3 WITHOUT self-revoking (operator needs the token to manually
   restore) and WITHOUT writing a tombstone (the bucket state is degraded;
   tombstoning would silently fold the incident into the next monthly RFC
   3161 manifest).
6. **Write the tombstone** per §7.4 (driver writes `{schema_version:"1.0",
   deleted_at, admin_actor, gdpr_request_ref, prior_object_sha,
   override_reason}` at `tombstones/<sha>.deleted.json` via the same `prd_cla` HMAC
   env). PRIOR_SHA is validated against `^[0-9a-f]{64}$` at entry — a
   malformed value breaks the third-consumer schema invariant at
   `inspect-evidence.sh`.
7. **Self-revoke** the admin token via `DELETE /user/tokens/{id}` (skipped
   only on exit 3 per step 5).

Exit codes: 0 success; 1 pre-PUT abort (token verify or GET failed; revoke
ran); 2 DELETE failed (restore + revoke ran; no tombstone); 3 PUT-restore
FAILED (no revoke, no tombstone — CRITICAL); 64 usage / config error.

If all three shapes fail empirically against the live bucket, the operator
can fall back to executing the underlying steps directly via curl + `aws
s3api` — the driver source at `apps/cla-evidence/scripts/gdpr-override.sh`
is the authoritative command sequence. Always pair a manual override with
the tombstone in §7.4 and the revoke in §7.6; the integrity of the
timestamp chain depends on it.

### 7.4 Tombstone protocol (mandatory)

The driver writes the tombstone automatically in step 6 of §7.3. The
schema below is the canonical contract — also referenced by
`inspect-evidence.sh` (the third consumer-boundary per learning
`2026-05-04-cla-evidence-sidecar-pattern.md` §3; `schema_version: "1.0"`
is load-bearing). The tombstone is what keeps the timestamp chain
coherent — the next monthly RFC 3161 manifest (Phase 5 step 2.b lists
`tombstones/` along with `signatures/` and `allowlist/`) will include
the tombstone, so auditors see "object H replaced by tombstone T at
month M+1" rather than "object H vanished."

If the driver's step 6 fails (network blip after a successful restore in
step 5 — the driver surfaces this as a non-fatal `::error::tombstone PUT
failed` and continues to self-revoke), write the tombstone manually
using the same `prd_cla` HMAC envelope:

```bash
tombstone_key="tombstones/<sha>.deleted.json"
tombstone_body=$(jq -n \
  --arg schema_version "1.0" \
  --arg deleted_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg admin_actor "$(git config user.email)" \
  --arg gdpr_request_ref "<incident-ticket-or-DSAR-id>" \
  --arg prior_object_sha "<sha>" \
  --arg override_reason "GDPR Article 17 erasure -- carveout 17(3)(e) confirmed inapplicable by CLO on <date>" \
  '{schema_version: $schema_version, deleted_at: $deleted_at, admin_actor: $admin_actor, gdpr_request_ref: $gdpr_request_ref, prior_object_sha: $prior_object_sha, override_reason: $override_reason}')

doppler run -p soleur -c prd_cla -- \
  aws --endpoint-url "$R2_CLA_EVIDENCE_ENDPOINT" s3api put-object \
    --bucket "$R2_CLA_EVIDENCE_BUCKET" \
    --key "$tombstone_key" \
    --body /dev/stdin \
    --content-type application/json <<< "$tombstone_body"
```

Tombstones contain **no contributor PII** — only the SHA-256 of the deleted record, the timestamp, the admin actor's email (operator, not contributor), the GDPR request reference, and the override reason. This satisfies the right-to-erasure obligation without breaking the chain.

### 7.5 DPA log update

Append a private log entry (no PII) to the internal DPA-override log:

```
DATE: <ISO timestamp>
REQUEST_REF: <incident-ticket-or-DSAR-id>
PRIOR_SHA: <sha>
TOMBSTONE_KEY: tombstones/<sha>.deleted.json
CLO_SIGNOFF: <name, date>
```

This log is for internal audit (Article 5(2) accountability). It is NOT the public branch — store it in the secure incident ticket only.

### 7.6 Revoke the admin token

The driver self-revokes the admin token at the end of a successful run
(step 7 of §7.3). The only case where the operator must revoke manually is
exit code 3 (PUT-restore failed) — the driver deliberately leaves the
token active so the operator can manually restore the lock-rule list,
then revoke via Cloudflare dashboard (My Profile → API Tokens → Delete).
Do NOT wait for the 1-hour TTL.

### 7.7 Confirm in the next monthly manifest

After the next month's `cla-evidence-timestamp.yml` run, verify the tombstone is in the manifest. The month's object keys are per-run versioned, so select the latest complete manifest as in §6 step 4 (newest `manifest-*.jsonl` by `LastModified` under `timestamps/<next-month>/` whose same-stem `.tsr` also exists — a `.jsonl` without its sibling `.tsr` marks an incomplete run; read the previous complete pair instead):

```bash
PREFIX="timestamps/<next-month>/"
LIST=$(aws --endpoint-url "$R2_CLA_EVIDENCE_ENDPOINT" s3api list-objects-v2 \
  --bucket "$R2_CLA_EVIDENCE_BUCKET" --prefix "$PREFIX" --output json)
[ -n "$LIST" ] || { echo "list-objects-v2 returned nothing for $PREFIX — transport/credential failure, not an empty month"; exit 1; }
JSONL_KEY=$(printf '%s' "$LIST" | jq -r '
  [.Contents[]?.Key] as $all
  | [.Contents[]? | select(.Key | test("/manifest(-[0-9]+-[0-9]+)?\\.jsonl$"))]
  | sort_by(.LastModified) | reverse
  | first(.[] | select(.Key | sub("\\.jsonl$"; ".tsr") as $t | $all | index($t) != null))
  | .Key // empty')
[ -n "$JSONL_KEY" ] || { echo "no manifest pair under $PREFIX yet — the monthly run has not landed; re-check after it, do NOT file P1"; exit 1; }
aws --endpoint-url "$R2_CLA_EVIDENCE_ENDPOINT" s3 cp \
  "s3://${R2_CLA_EVIDENCE_BUCKET}/${JSONL_KEY}" - \
  | grep "tombstones/<sha>.deleted.json"
```

If the tombstone is missing, the chain has a gap; file P1 and re-run the timestamp workflow.

---

## 8. Audit-log read

Every operation against the bucket (read, write, delete, governance bypass) is recorded in the Cloudflare account audit log. After any admin-override (Section 7) or notarized export (Section 6), pull the audit log entries and attach to the incident ticket:

**Option A — dashboard (interactive):**

1. **Cloudflare dashboard → Manage Account → Audit Log**.
2. Filter:
   - **Action:** R2 (Object operations).
   - **Time range:** the window of your operations.
3. Export to CSV. Attach to the incident ticket.

**Option B — API (scriptable, preferred for incidents):**

```bash
# Replace the placeholders. The token must have "Account Audit Logs: Read".
# #13199 P6: R2 events for soleur-cla-evidence are on the Soleur account
# (CF_ACCOUNT_ID exported in §7.1 from prd_terraform). Historical pre-cutover
# events remain in the archived legacy account audit log export.
curl -sS \
  -H "Authorization: Bearer $CF_API_TOKEN" \
  "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT_ID/audit_logs?since=2026-01-01T00:00:00Z&before=2026-01-31T23:59:59Z&action.type=write&per_page=1000" \
  | jq '.result[] | select(.resource.type | test("r2|bucket"))' \
  > audit-log.json
```

Pagination: response includes `result_info.next_page` when more entries exist; iterate by appending `&page=<n>`. Reference: <https://developers.cloudflare.com/api/operations/audit-logs-get-account-audit-logs>.

The audit log captures: API token ID used, operation (Read/Write/Delete + BypassGovernance flag), key, timestamp, source IP. This is the operator-side counterpart to the tombstone — both must reconcile.

---

## 9. Paid-TSA fallback (when FreeTSA fails 3 consecutive months)

The monthly cron (`cla-evidence-timestamp.yml`) files a tracking issue per failed month (Kieran F9). If three consecutive monthly issues remain open, switch to a paid RFC 3161 TSA:

**Options (per plan):**

- **DigiCert** — RFC 3161 service, requires a DigiCert account + paid TSA endpoint. Approximate cost: $10-20/timestamp at low volume.
- **GlobalSign** — RFC 3161 service, requires GlobalSign account. Comparable cost.

**Switch procedure (manual, one-time):**

1. Operator creates account at chosen TSA vendor (DigiCert or GlobalSign).
2. Obtain:
   - TSA endpoint URL (replaces `https://freetsa.org/tsr` in the workflow).
   - Vendor's root CA bundle (`cacert.pem` equivalent — replaces `apps/cla-evidence/freetsa/cacert.pem`).
   - Vendor's TSA signing certificate (`tsa.crt` equivalent — replaces `apps/cla-evidence/freetsa/tsa.crt`).
   - Authentication credentials if required (DigiCert uses an API key; GlobalSign uses a client cert).
3. Open a PR updating:
   - `.github/workflows/cla-evidence-timestamp.yml` — swap the curl endpoint; add the auth header if required; bump the `Auto-file tracking issue` runbook reference.
   - `apps/cla-evidence/freetsa/{cacert.pem,tsa.crt}` — replace with vendor bundles. Rename the directory to `apps/cla-evidence/tsa/` (or vendor-specific) if the rename improves clarity.
   - `apps/cla-evidence/scripts/timestamp.test.sh` — re-capture the fixture `.tsr` from the new TSA.
   - This runbook — update Section 6 (notarized export) to reference the new vendor cert paths.
4. Document the switch in `knowledge-base/operations/expenses.md` (new line item for the paid TSA).
5. Close the three open `cla-evidence,timestamp-failure` issues with a comment linking the switch PR.

### 9.1 Cumulative SHA-512 archival hash chain and future PQ re-timestamping (`#13779`)

Each monthly `cla-evidence-timestamp.yml` run keeps `manifest.jsonl` (`schema_version: "1.0"`) and FreeTSA `manifest.tsr` byte-identical and writes a sibling closed-9-key `timestamps/<YYYY-MM>/chain-anchor.json` on `origin/cla-signatures` (plus versioned `timestamps/<YYYY-MM>/chain-anchor-<run_id>-<attempt>.json` in R2) via `apps/cla-evidence/scripts/cla-archival-anchor.sh`.

- **Honest trust boundary:** Before a vetted NIST FIPS 204/205 (ML-DSA / SLH-DSA) RFC 3161 TSA is wired (tracked in `#14966`), `chain-anchor.json` is an **un-timestamped, R2-WORM hash-link index** binding each month's FreeTSA-signed `manifest.jsonl` and `manifest.tsr` to the preceding month with Grover-safe SHA-512 (sealed against overwrite by the 10-year R2 Lock Rule). It carries aggregate file digests and month identifiers only — zero contributor PII.
- **Offline verification (`verify-chain`):** Check out or archive `origin/cla-signatures:timestamps/` into a local directory and verify the full unbroken chain (months prior to the first `GENESIS` anchor are verified as `pre-genesis` FreeTSA pairs; non-`YYYY-MM` folders such as `migration-13199-p6/` are skipped):

  ```bash
  bash apps/cla-evidence/scripts/cla-archival-anchor.sh verify-chain \
    --timestamps-dir /path/to/timestamps \
    --freetsa-ca apps/cla-evidence/freetsa/cacert.pem \
    --freetsa-tsa apps/cla-evidence/freetsa/tsa.crt
  ```

  If FreeTSA later rotates its TSA signing certificate, pass a concatenated PEM bundle containing both the historical and current TSA certificates to `--freetsa-tsa` (and corresponding CAs to `--freetsa-ca`) so older pre-rotation `.tsr` receipts continue verifying offline alongside newer ones. When any month carries a `chain-anchor.pq.tsr`, pass `--pq-ca` and `--pq-tsa` as well; `verify-chain` checks both `openssl ts -verify` and that the `.pq.tsr` uses `sha512`/`sha3-512`.

- **Future PQ re-timestamping (`re-timestamp-pq`, tracked in `#14966`):** Once a NIST FIPS 204/205 RFC 3161 TSA is available and passes the `gdpr-gate` `DT-EU-CB` boundary review (hash-only payload, TLS posture, and whether any operator/runner IP or vendor account requires an Art. 30 / sub-processor entry), a single PQ timestamp over the latest `chain-anchor.json` transitively anchors the entire prior SHA-512 chain:

  ```bash
  bash apps/cla-evidence/scripts/cla-archival-anchor.sh re-timestamp-pq \
    --anchor /path/to/timestamps/<YYYY-MM>/chain-anchor.json \
    --tsa-url https://<vetted-pq-tsa>/tsr \
    --ca-file /path/to/pq-ca.pem \
    --tsa-cert /path/to/pq-tsa.crt \
    --out-tsr /path/to/timestamps/<YYYY-MM>/chain-anchor.pq.tsr
  ```

  `re-timestamp-pq` pre-validates the closed 9-key hash-only schema before contacting any network endpoint, binds the `-sha512` TSQ digest via `-queryfile`, refuses HTTP / redirects / downgrade, and writes `--out-tsr` atomically only after offline verification passes.

---

## 10. Corporate CLA — recording and withdrawing a designation

Sections 1-9 concern the *Individual* CLA evidence archive in R2. A Corporate
CLA is recorded differently and deliberately so: it lives in a git-tracked
coverage map, `apps/cla-evidence/roster/ccla-roster.json`, with the executed
instrument held off-repo. Nothing in this section touches R2.

**Read this first.** The roster is tracked in a **public** repository. Every row
committed to it is world-readable, is copied into every clone and fork, and
**cannot afterwards be erased**. That is why the schema carries no name, title,
email address or postal address — permanently, not pending a decision — and why
the CLO ruling of 2026-09-04
(`knowledge-base/legal/audits/2026-09-04-clo-ruling-ccla-register-siting-and-coverage-map-basis-3210.md`)
governs what may go in it.

### 10.1 Before you record anything

**Two events, typically months apart.** Recording a Corporate CLA is not one
action, and treating it as one is how the instrument ends up recorded nowhere
but the encrypted drive.

| | Event A — the instrument is executed | Event B — a designated representative's Individual CLA signature lands |
|---|---|---|
| What you write | the row in `knowledge-base/legal/ccla-register.md` | the row in `apps/cla-evidence/roster/ccla-roster.json`, via `ccla-add.sh add` |
| When | the day it arrives | whenever that account signs — § 10.6 tells you |
| Why not both at A | | `ccla-add.sh` **refuses** an account that has not signed (exit 4), so it cannot run at A |

Do A when A happens. B waits, and § 10.6 is the watch that tells you when it
has arrived.

#### At event A — the instrument arrives

1. The executed instrument has arrived at `legal@jikigai.com` and has been moved
   to the encrypted operator drive. The mailbox is transport; the drive is
   custody, and it is the surface an Art. 15 or Art. 17 request is answered
   against.
2. Compute the instrument digest: `sha256sum < <instrument>` — **with the
   redirect**. `sha256sum <instrument>` prefixes its output line with a
   backslash when the filename contains one, which shifts the fields.
3. Add the row to `knowledge-base/legal/ccla-register.md` using the next free
   `Record ref`, with the digest from step 2. That file's schema section states
   the correction convention: a landed row is never rewritten.

Nothing here touches the coverage map, and nothing here is blocked on anybody
signing anything.

#### At event B — you can record the designation

4. **Each account you are about to record has itself signed the Individual CLA
   on a pull request here, at or after the coverage-map notice epoch.** This is
   contribution-triggered entry and it is not a formality — the Art. 6(1)(f)
   balancing, the Art. 13 notice route and the Art. 17(3)(e) ground all rest on
   it. `ccla-add.sh` refuses to write an account that has not signed, and CI
   refuses it a second time. If someone has not signed yet, ask them to; the
   roster catches up afterwards. Their pull request is not blocked in the
   meantime. § 10.6 is how you learn this happened.
5. **Open the instrument and check the counterparty's CURRENT designation list
   against every `--login` you are about to pass.** That list is § 4(c) of the
   executed instrument **as amended by any § 5 change notice on file** — § 4(c)
   alone is only its first version, and Corporate CLA § 5 makes the list
   amendable by email. Recording against § 4(c) alone can publish a permanent
   association about a representative the organisation has since **removed**.

   The script cannot do this — it verifies that an account signed the Individual
   CLA, not that the organisation designated *that* account — so this is the
   only control standing between a typo and a false published association about
   a real person.

   The list names usernames while the roster stores numeric ids, and a released
   handle re-registered by a stranger binds the stranger. The script now refuses
   an account whose `created_at` is later than `--authorized-from` (exit 2) — it
   fetches the date with the id, so you do not check it by hand. That check is
   **necessary and not sufficient**: a long-lived account that later took a
   freed handle passes it. Treat a pass as the absence of the cheapest failure,
   not as proof of identity, and read the `resolved <login> -> <id> (created
   ...)` line — it says explicitly when the check could not run. Record in the
   pull request that you compared against the current designation list.
6. Do **not** compute the instrument hash by hand for the coverage map. Pass the
   file to the script with
   `--instrument-file /absolute/path/on/the/encrypted/drive`, and it hashes the
   bytes as received. That second, independent computation is what makes the
   lint's register/roster comparison mean anything; copying the register cell
   forward would make the two stores agree by construction and corroborate
   nothing.

   The path must be **absolute** and must resolve **outside** this repository —
   the instrument is never committed. `--instrument-sha256 <64-hex>` remains for
   the case where only the digest is to hand.

   The script echoes the resolved path, byte size, mtime and computed hash to
   stderr, and then a second `provenance:` line carrying the size, mtime and
   hash **without the path**. **Read the first line; paste only the second.**
   The path may itself be a legal name, and a pull request body is public and
   permanent — the same reason nothing else in this section is published. The
   stderr lines are the only check on SELECTION error: the script proves the
   hash matches the file it was given, never that the file is the instrument
   that was executed, and a re-exported copy differs in both size and mtime.
   Note that the path also lands in your shell history and in
   `/proc/<pid>/cmdline`.

### 10.2 Record a designation

Dry-run first. It resolves logins to numeric ids, enforces the ledger check,
validates against the schema, and writes nothing:

```bash
CCLA_ADD_DRY_RUN=1 bash apps/cla-evidence/scripts/ccla-add.sh add \
  --record-ref CCLA-0001 \
  --org "Example SARL" \
  --signed-at 2026-09-04T00:00:00Z \
  --authorized-from 2026-09-04T00:00:00Z \
  --instrument-file /media/operator/encrypted/ccla/CCLA-0001-executed.pdf \
  --login octocat --login hubot
```

Re-run without `CCLA_ADD_DRY_RUN=1` to open a single-file pull request.

`--instrument-sha256 <64-hex>` is the fallback when only the digest is to hand;
the two flags are mutually exclusive and exactly one is required.

Where the counterparty's legal name **is** a natural person's name — a sole
trader, or anyone trading under their own name — pass `--sole-trader` instead
of `--org`. The legal name is then held off-repo with the instrument and only
the opaque `Record ref` is published (CLO amendment B1-c-2).

### 10.3 Withdraw a designation

Corporate CLA §5 makes withdrawal an email. Record it the same day it arrives:

```bash
bash apps/cla-evidence/scripts/ccla-add.sh remove \
  --record-ref CCLA-0001 --login octocat --withdrawn-at 2026-09-05T00:00:00Z
```

**This is not erasure and must never be described as one**, to the data subject
or in any document. It records that the organisation's designation of that
account ended on a date. The earlier association remains in git history and in
every copy of the repository. Do not call it a "tombstone" either — that word
already denotes something erasure-shaped here (the `tombstones/<sha>.deleted.json`
objects in §7's R2 override protocol), and reusing it is how a false statement
about erasure reaches a data subject.

### 10.4 Exit codes

| Code | Meaning |
|---|---|
| 0 | Written (pull request opened), or dry-run emitted |
| 2 | Pre-flight failure — `gh` unavailable or unauthenticated, a required binary (`jq`, `realpath`, `sha256sum`, `stat`, `date`) missing from `PATH`, dirty working tree, unreadable ledger, an `--instrument-file` that resolves **inside** this repository (custody: the instrument is held off-repo), or an account whose `created_at` is later than `--authorized-from` (handle reuse — see § 10.1 step 5) |
| 3 | The roster failed schema validation; nothing was written |
| 4 | An account has not signed the Individual CLA; nothing was written |
| 64 | Usage error — including both instrument flags together, neither of them, a relative `--instrument-file`, or one that is missing, a directory, empty or unreadable (each with its own message) |

### 10.5 If an Art. 17 request arrives for a roster account

Do not reach for `gdpr-override.sh` — that drives the R2 archive and has no
effect on a git-tracked file. There is no erasure route for this surface, and
saying otherwise is the failure this section exists to prevent. Route the
request to the CLO. Art. 17(3)(b) is **not** available (no statute obliges a
contributor roster; the obligation is contractual and self-imposed).
Art. 17(3)(e) **is** available per record for an account whose association
evidences that a merged commit was covered. Record the ground relied on.

### 10.6 The watch: when can I record the row?

Step 3 of § 10.1 ("each account has itself signed the Individual CLA") stopped
being answerable by eye once the entry gate became **temporal**. An account
enters the roster only if its signature is dated at or after the coverage-map
notice epoch — and that epoch is derived from git history, not written down
anywhere. Every signature in the ledger today predates it, so "have they
signed?" is the wrong question and the right one cannot be checked by looking.

`scripts/followthroughs/ccla-representative-icla-7922.sh` answers it daily. It
is enrolled in the follow-through sweeper, which posts its output as a comment
on #7922 every sweep. You do not run it; you read the comment.

It reports a **count** and names no one — no login, no id, no timestamp. That is
deliberate: the comment is public and permanent, and the ledger it measures is
public and git-versioned, so a dated transition next to an organisation's name
would be a join rather than a hint.

| Heading you see | What it means | What to do |
|---|---|---|
| `TRANSIENT (exit 2, ...)` | `NOT YET` — measured, nothing qualifies yet | Nothing. This is the normal daily state. |
| `TRANSIENT (exit 5, ...)` | `ACTION` — at least one signature now satisfies the temporal gate and no roster row covers it | Go to § 10.1. |
| `TRANSIENT (exit 3, ...)` | `CANNOT ESTABLISH` — the probe could not measure, and says why | Read the line. It ends in an addressee tag saying whether there is anything for you to do. |

**A PASS is not authority to record.** The probe can say that *somebody*
qualifying signed; it cannot say *who* is a designated representative. The
counterparty's CURRENT designation list — § 4(c) of the executed instrument as
amended by any § 5 change notice on file, held on the encrypted drive — is the
authority for which account to record, which is why § 10.1 step 5 exists.

**The probe never closes #7922.** Exit 0 is the sweeper's close verb and this
probe never takes it: the epoch is recent and every contributor to this repo
must sign, so the first unrelated signer would otherwise latch a PASS that never
clears and close a legal tracker for good. Close #7922 by hand when the row is
recorded.

**ACTION latches, and that is a known cost of the same design.** The probe
counts post-epoch signatures no roster row covers. It cannot tell a designated
representative from any other contributor — that is exactly the identification
it refuses to publish — so the first *unrelated* contributor to sign after the
epoch moves it to `exit 5` and it stays there until a roster row covers that
account, which will never happen. Once you have read one ACTION and confirmed
against the designation list that it is not your representative, the daily
comment stops carrying information.

The affordance for that is
`scripts/followthroughs/ccla-representative-icla-7922.acknowledged`, a
git-tracked high-water mark. It holds a count; ACTION fires only when the number
of uncovered post-epoch signatures **exceeds** it. Raise it to the count the
probe just reported, in a normal pull request, and the watch returns to NOT YET
until the *next* signature arrives. Do not raise it to a number the probe has
not reported — that is how a real signature gets skipped. Every NOT YET line
prints how many are already triaged, so the number is never a guess.

**Telling "waiting" from "broken":**

```bash
bash scripts/followthroughs/ccla-representative-icla-7922.sh --print-epoch
```

It prints the derived epoch, or refuses with a reason. **It exits 2 on success**
— this probe never exits 0, `--print-epoch` included, so a shell checking `$?`
here reads a working probe as broken. Judge it by what it printed. A refusal
almost always means the checkout lacks full history — the derivation needs it, which is
why the sweeper workflow pins `fetch-depth: 0`.

## Appendix A: Sharp edges

- **Tokens are config-pinned in Doppler** (learning #9). `DOPPLER_TOKEN_CLA` works only against the `prd_cla` config. Read tokens generated for inspection live in your local shell only, never in Doppler.
- **The CLA Required ruleset is Terraform-managed** (as of #6072). To modify it, edit `infra/github/ruleset-cla-required.tf` and let `apply-github-infra.yml` apply on merge. `scripts/create-cla-required-ruleset.sh` is now a DR-only restore skeleton (used only to re-create the ruleset from scratch after a total loss, then reconciled back via `terraform import` + apply); do not use it for routine edits.
- **R2 backend has no lock** (learning #8). Concurrent `terraform apply` against `apps/cla-evidence/infra/` is unsafe. Single-writer only.
- **The runbook itself must NOT contain real signer PII.** All examples in this document use synthetic logins / PR numbers; preserve that convention per `cq-test-fixtures-synthesized-only`.
- **`[skip ci]` deadlocks required Check Runs** (learning #12). If you author a manual commit related to this runbook, never include `[skip ci]` in the message.
- **The admin-override is operator-only, ack-required.** Per `hr-menu-option-ack-not-prod-write-auth`, every `gdpr-override.sh` invocation must be explicitly approved by the operator at the prompt — no "approve all destructive ops" mode. The driver also requires `--I-have-verified-precedence` as a separate ack before `--shape=narrow-prefix` can run, because R2 multi-rule precedence semantics are not yet empirically verified on this bucket.
