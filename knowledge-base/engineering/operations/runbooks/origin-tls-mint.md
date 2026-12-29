---
title: Mint the Cloudflare Origin CA certificate for app.soleur.ai
category: operations
tags: [tls, cloudflare, origin-ca, doppler]
date: 2026-11-06
---

# Mint the Cloudflare Origin CA certificate (ADR-321, #10479)

Workflow `.github/workflows/mint-origin-ca-cert.yml`, body `scripts/mint-origin-ca-cert.sh`. It writes `ORIGIN_TLS_KEY_B64` and
`ORIGIN_TLS_CERT_B64` to Doppler `soleur/prd`. It restarts nothing and revokes nothing. Every command below is run by the owner;
no agent dispatches it without a fresh in-session go that names the command.

## Preconditions

- The listener release (slice 1, #12181) is deployed on both web hosts. Publishing the secret earlier is harmless but proves nothing.
- `CF_API_TOKEN_ORIGIN_CA` (Zone / SSL and Certificates / Edit and Zone / Zone / Read, zone `soleur.ai`; account-owned `433ca7e7`, expires 2027-02-20) is in the Tier-B project `soleur-infra-privileged/prd`; `CF_ZONE_ID` is in `soleur/prd_terraform`. A copy of the token left in `prd_terraform` is ignored.

## 1. Rehearse (read-only)

```bash
gh workflow run mint-origin-ca-cert.yml --ref main -f mode=plan
```

Read the run log for `mint-origin-ca` lines. A healthy plan on an empty `prd` ends with `verdict=plan_ok nothing_created=true`.
`existing state=` is one of `absent`, `half`, `unusable`, `expired`, `near_expiry` (at most 90 days), `valid`. A `valid` pair makes the
plan fail with `already_minted_not_expiring`, which is the answer to "do I need to mint?": no.

## 2. Mint

```bash
gh workflow run mint-origin-ca-cert.yml --ref main -f mode=apply -f confirm=MINT-ORIGIN-CA-$(date -u +%F)
```

The `mint` job waits for the `web-platform-infra-apply` reviewer approval. Success ends with `verdict=minted cert_id=... serial=...
not_after=... restart_required=true`. The containers read the value at their next start (the web-platform release redeploy).

## 3. Deliberate rotation (a still-valid certificate)

```bash
gh workflow run mint-origin-ca-cert.yml --ref main -f mode=apply -f replace=true -f confirm=MINT-ORIGIN-CA-REPLACE-$(date -u +%F)
```

The old certificate is not revoked: a running container may still serve it until restarted. Revoke it afterwards by serial
(`DELETE /client/v4/certificates/<id>` with the same token) only once both hosts run the new one. Exception: the old-zone
certificate. The old token could not read it (1101) and the current one is scoped to the new zone, so the migration runbook's
Phase 5 covers it, in a session signed in to the old account.

## Verdicts

| Verdict | Meaning | State of `prd` |
|---|---|---|
| `already_minted_not_expiring` | A valid pair with more than 90 days left exists | untouched |
| `cf_list_failed` | Token invalid, expired or missing Zone / SSL and Certificates | untouched |
| `cf_create_failed` | Cloudflare refused the create (a 403 means the token lacks Edit) | untouched |
| `cert_*` (`wrong_host`, `key_mismatch`, `short_validity`, `is_ca`, `unparseable`) | The issued certificate failed a check; its `cert_id` exists at Cloudflare and is unused | untouched |
| `doppler_write_failed`, `readback_mismatch` | A write or the read-back failed; `prd` was restored to its previous state | restored |
| `*_unrestored` | The restore could not be confirmed: read `ORIGIN_TLS_*` names in `soleur/prd` before anything else | unknown |
| `guard_stale` | The guard passed more than an hour before the apply step ran | untouched |

If Cloudflare issued a certificate that was never stored, it is harmless (the key was shredded) and can be revoked by its `cert_id`.

## Crypto-Agile PQC Rotation Readiness (ADR-343 / #13778)

The current Cloudflare Origin CA certificate is a 15-year ECC P-256 leaf (`MC_VALIDITY_DAYS=5475`, `MC_MIN_DAYS_ISSUED=5000` in `scripts/mint-origin-ca-cert.sh`), which crosses the 2030–2035 NIST PQC signature deprecation window. Zero-downtime `replace=true` overlap rotation is already implemented and rehearsed offline by `plugins/soleur/test/mint-origin-ca-cert.test.sh` (exercising both `mode=plan` and `mode=apply -f replace=true` with restore-on-failure).

- **No-SSH convergence gate before revoking old `cert_id`:** After running Step 3 (`replace=true`) and redeploying web hosts via `web-platform-release.yml`, verify in Better Stack Logs that **both** `soleur-web-platform` and `soleur-web-2` logged `"origin-tls: listening (Cloudflare strict-mode origin), certificate loaded"` with the new `fingerprint256` and `notAfter` matching the newly minted certificate before issuing `DELETE /client/v4/certificates/<old_cert_id>`:

  ```bash
  doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h --grep 'origin-tls: listening' --limit 50 \
    | jq -R -r 'fromjson? | .dt as $t | .raw? | fromjson? | select(.CONTAINER_NAME == "soleur-web-platform") | "\($t) \(.host_name // .host) \(.message // .)"'
  ```

- **ML-DSA / hybrid Origin CA switch checklist (when Cloudflare ships Origin CA PQC support):**
  1. Update `request_type` and key generation in `scripts/mint-origin-ca-cert.sh` to the Cloudflare ML-DSA / hybrid type; if Cloudflare restricts PQC Origin CA validity below 15 years, lower `MC_VALIDITY_DAYS` and `MC_MIN_DAYS_ISSUED` together in `scripts/mint-origin-ca-cert.sh` and `plugins/soleur/test/mint-origin-ca-cert.test.sh`.
  2. Rehearse with `mode=plan`, rotate zero-downtime via `mode=apply -f replace=true`, verify `fingerprint256`/`notAfter` convergence on both web hosts in Better Stack, then revoke the superseded ECC `cert_id`.
- **Tracked certificate & token calendar triggers:**
  - `2027-02-20`: `CF_API_TOKEN_ORIGIN_CA` (`soleur-infra-privileged/prd`, account-owned `433ca7e7`) expires — rotate the token before this date so emergency or PQC Origin CA rotation is never blocked by `cf_list_failed`.
  - `2029-08-15`: `CLOUDFLARE_ORIGIN_CA_ROOTS` ECC root certificate in `apps/web-platform/server/origin-tls-kex-state.ts` expires — update the pinned Origin CA root bundle before rotating onto a new Cloudflare Origin CA root.
- **Authenticated Origin Pulls coordination (`Ref #12743`):** If `#12743` enables Cloudflare Authenticated Origin Pulls (mTLS at `:3443`), configure a 2-CA client-certificate trust bundle on the origin listener so future Cloudflare AOP client-CA PQC rotations remain zero-downtime.
- **Host-to-host internal proxy cert (`proxy-tls.tf`):** See [proxy-tls-rotation.md](./proxy-tls-rotation.md) for the canonical 3-PR `PROXY_TLS_CA_ACCEPT_ALSO` zero-downtime rotation runbook.
