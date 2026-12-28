---
title: Zero-Downtime Crypto-Agile Rotation for Host-to-Host Proxy TLS Certificate
category: operations
tags: [tls, pqc, proxy-tls, certificate-rotation, runbook]
date: 2026-12-28
---

# Host-to-Host Proxy TLS Certificate Rotation (`proxy-tls.tf`, ADR-118 / #13778)

Canonical 3-PR zero-downtime rotation procedure for `tls_private_key.proxy_server` and `tls_self_signed_cert.proxy_server` (`apps/web-platform/infra/proxy-tls.tf`), covering both planned crypto-agile algorithm upgrades (e.g., ECDSA P-256 -> P-384 / ML-DSA when `hashicorp/tls` ships support) and `var.web_hosts` roster SAN changes that trip `proxy-tls.tf`'s `lifecycle.postcondition`.

Both `tls_private_key.proxy_server` and `tls_self_signed_cert.proxy_server` carry `prevent_destroy = true`, `is_ca_certificate = false`, and zero `early_renewal_hours`. All four proxy-TLS clients (`apps/web-platform/server/session-proxy.ts`, `apps/web-platform/server/inngest/exec-forward-client.ts`, `ci-deploy.sh` `RELAY_PROBE_JS`, and `ci-deploy.sh` `PQC_PEER_KEX_JS`) trust `PROXY_TLS_CERT` plus optional single-cert non-CA `PROXY_TLS_CA_ACCEPT_ALSO`.

## Preconditions

- Both web hosts (`soleur-web-platform` and `soleur-web-2`) are running a release that includes `PROXY_TLS_CA_ACCEPT_ALSO` support (`apps/web-platform/server/proxy-tls.ts` and `ci-deploy.sh`, shipped in `#13778` PR 1).
- Offline rehearsal verified: `cd apps/web-platform && ./node_modules/.bin/vitest run test/proxy-tls.test.ts` (live loopback TLS 1.3 3-step ECDSA P-256 -> P-384 rotation) and `bash apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (Case 11).

## PR 1 — Mint `*_next` & Publish Overlap Anchor (`PROXY_TLS_CA_ACCEPT_ALSO`)

1. In `apps/web-platform/infra/proxy-tls.tf`, add `tls_private_key.proxy_server_next` (`count = var.host_proxy_tls_enabled ? 1 : 0`, `lifecycle { prevent_destroy = true }`) and `tls_self_signed_cert.proxy_server_next` (`count = var.host_proxy_tls_enabled ? 1 : 0`, `is_ca_certificate = false`, zero `early_renewal_hours`, **distinct `subject.common_name`** such as `soleur-proxy-2027` — NEVER reuse the outgoing cert's `common_name` or OpenSSL `X509_STORE` rejects the 2nd self-signed cert with `DEPTH_ZERO_SELF_SIGNED_CERT` — and `lifecycle { prevent_destroy = true; ignore_changes = [ip_addresses, dns_names]; postcondition { ... } }` matching `proxy_server`), plus `doppler_secret.proxy_tls_ca_accept_also` (`project = "soleur"`, `config = "prd"`, `name = "PROXY_TLS_CA_ACCEPT_ALSO"`, `value = tls_self_signed_cert.proxy_server_next[0].cert_pem`, `visibility = "masked"`).
   - **Roster SAN expansion sequencing:** Do **not** edit `var.web_hosts` in PR 1 or PR 2 — `proxy_server`'s `lifecycle.postcondition` would fail immediately on the old cert's SANs. Instead, list the target superset of IPs + DNS names explicitly on `proxy_server_next` in PR 1, complete PR 2 and PR 3a (`removed {}` on `proxy_server`), and mutate `var.web_hosts` only after `proxy_server` is removed.
2. Add the three unindexed Terraform resource addresses (`tls_private_key.proxy_server_next`, `tls_self_signed_cert.proxy_server_next`, `doppler_secret.proxy_tls_ca_accept_also`) to the per-merge saved plan `-target=` list in `.github/workflows/apply-web-platform-infra.yml` and `plugins/soleur/test/terraform-target-parity.test.ts`.
3. Merge PR 1 so per-merge CI mints `*_next` and writes `PROXY_TLS_CA_ACCEPT_ALSO`, then roll web hosts via `web-platform-release.yml`.

### Mandatory PR 1 -> PR 2 Dual-Host Convergence Gate

Do **not** open or merge PR 2 until Better Stack confirms **both** `soleur-web-platform` and `soleur-web-2` have converged on PR 1. Advancing PR 2 while one host still trusts only `OLD` puts cross-host WebSocket users into an infinite `4014` reconnect loop (`session-proxy.ts`) and breaks `:8445` forwarded Inngest steps (`PlacementForwardError`).

Verify all three no-SSH signals on **both** web hosts (post-PR-1 deploy timestamps only):

```bash
# 1) Production container startup cert-loaded rows (scoped strictly to CONTAINER_NAME == soleur-web-platform):
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h --grep 'proxy-tls: cert loaded' --limit 50 \
  | jq -R -r 'fromjson? | .dt as $t | .raw? | fromjson? | select(.CONTAINER_NAME == "soleur-web-platform") | "\($t) \(.host_name // .host) \(.message // .)"'

# 2) ci-deploy post-swap peer wire probes (scoped strictly to SYSLOG_IDENTIFIER == ci-deploy):
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h --grep 'pqc_peer_kex_probe' --limit 50 \
  | jq -R -r 'fromjson? | .dt as $t | .raw? | fromjson? | select(.SYSLOG_IDENTIFIER == "ci-deploy") | "\($t) \(.host_name // .host) \(.message // .)"'
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h --grep 'relay_peer_probe' --limit 50 \
  | jq -R -r 'fromjson? | .dt as $t | .raw? | fromjson? | select(.SYSLOG_IDENTIFIER == "ci-deploy") | "\($t) \(.host_name // .host) \(.message // .)"'

# 3) Sentry control_plane_route overlap telemetry (GET only; token in soleur/prd, passed via curl --config -):
doppler run -p soleur -c prd -- bash -c 'curl --disable --noproxy "*" -sS --max-time 30 -G "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/" \
  --data-urlencode "field=timestamp" --data-urlencode "field=message" --data-urlencode "field=host_name" --data-urlencode "field=op" \
  --data-urlencode "query=feature:control_plane_route" --data-urlencode "statsPeriod=24h" --data-urlencode "dataset=errors" --data-urlencode "per_page=20" \
  --config - < <(printf "header = \"Authorization: Bearer %s\"\n" "$SENTRY_ISSUE_RO_TOKEN") | jq -c "{n:(.data|length), err:(.detail // null), rows:.data}"'
# positive control (must return rows, or a zero above is unverified): swap query for "has:feature"
```

- Confirm both `soleur-web-platform` and `soleur-web-2` logged `proxy-tls: cert loaded` with `slot="accept_also"` and the new `fingerprint256`.
- Confirm Sentry `feature:control_plane_route` recorded `loadProxyTlsClientCa.accept-also-active` (emitted at boot by `logProxyCertExpiryAtStartup()`) and zero `loadProxyTlsClientCa.accept-also-ignored` events.
- Confirm Better Stack `SYSLOG_IDENTIFIER='ci-deploy'` shows `relay_peer_probe peer=<peer> result=ok` and `pqc_peer_kex_probe peer=<peer> port=8443|8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok` on both hosts.

## PR 2 — Swap Primary Leaf (`OLD` -> `NEXT`) & Flip Overlap (`NEXT` -> `OLD`)

1. In `apps/web-platform/infra/proxy-tls.tf`, repoint `doppler_secret.proxy_tls_key` and `doppler_secret.proxy_tls_cert` to `proxy_server_next[0]` **and simultaneously repoint `doppler_secret.proxy_tls_ca_accept_also` from `proxy_server_next[0].cert_pem` to `proxy_server[0].cert_pem` (`OLD`)**. Keeping `OLD` in `ACCEPT_ALSO` during the rolling deploy guarantees mutual trust while one host serves `NEXT` and the other still serves `OLD`.
2. Merge PR 2 (per-merge CI updates all three Doppler secrets in place), then roll web hosts via `web-platform-release.yml`.
3. Re-run the Better Stack queries and Sentry check above and confirm **both** `soleur-web-platform` and `soleur-web-2` logged `proxy-tls: cert loaded` with `slot="primary"` matching `NEXT`'s `fingerprint256`, plus `relay_peer_probe ... result=ok` and `pqc_peer_kex_probe ... tls=TLSv1.3 kex=X25519MLKEM768 result=ok`.

## PR 3a / PR 3b — Remove Overlap Slot & Retire Old State-Only Key/Cert

Split cleanup across two small PRs so Terraform's `-target=` saved plan cleanly forgets the old state-only key/cert without orphaning it in R2 state:

1. **PR 3a (`[ack-destroy]` required for the single Doppler secret deletion):**
   - Remove `doppler_secret.proxy_tls_ca_accept_also` (deletes `PROXY_TLS_CA_ACCEPT_ALSO` from `soleur/prd`).
   - Remove the old `resource "tls_private_key" "proxy_server"` and `resource "tls_self_signed_cert" "proxy_server"` blocks, replacing them with unindexed `removed` blocks (Terraform forbids `[0]` instance keys in `removed.from`):

     ```hcl
     removed {
       from = tls_private_key.proxy_server
       lifecycle { destroy = false }
     }
     removed {
       from = tls_self_signed_cert.proxy_server
       lifecycle { destroy = false }
     }
     ```

   - **Retain** the old `-target=` lines in `apply-web-platform-infra.yml` for PR 3a so Terraform plans and applies the `forget` on `proxy_server` and the destroy on `proxy_tls_ca_accept_also`.
   - Merge PR 3a, roll web hosts via `web-platform-release.yml`, and verify both hosts log only `slot="primary"` (`NEXT` `fingerprint256`) with zero `loadProxyTlsClientCa.accept-also-active` events and green `relay_peer_probe` / `pqc_peer_kex_probe`.
2. **PR 3b (restore canonical names & clean up `-target=`):**
   - Delete the two `removed {}` tombstones, add `moved { from = tls_private_key.proxy_server_next; to = tls_private_key.proxy_server }` and `moved { from = tls_self_signed_cert.proxy_server_next; to = tls_self_signed_cert.proxy_server }` (renaming the live `*_next` resources back to canonical `proxy_server` with zero replacement so subsequent rotations and static address guards remain repeatable), and remove the temporary `*_next` / `proxy_tls_ca_accept_also` `-target=` entries from `apply-web-platform-infra.yml` and `plugins/soleur/test/terraform-target-parity.test.ts` (delete the `moved {}` blocks in a follow-up cleanup commit once applied).

## Verification & Triage (No-SSH)

Primary verification and triage use Better Stack Logs and Sentry (never SSH):

- **Cert loaded & fingerprint convergence:** query Better Stack for `proxy-tls: cert loaded` (emitted at `warn` so Vector's `app_container_warn_filter` ships it from both hosts) and compare `slot`, `fingerprint256`, and `notAfter`.
- **Overlap & expiry errors:** check Sentry `feature:control_plane_route` for `op:proxy_cert_expiry`, `op:loadProxyTlsClientCa.accept-also-ignored`, `op:loadProxyTlsClientCa.accept-also-active`, and `op:loadProxyTlsClientCa.accept-also-equals-primary`.
- **Live wire health & KEX:** query Better Stack `SYSLOG_IDENTIFIER='ci-deploy'` for `relay_peer_probe` and `pqc_peer_kex_probe` on both `soleur-web-platform` and `soleur-web-2`.
- **Rollback during PR 2:** if a host fails canary or `relay_peer_probe` reports `result=tls`, revert PR 2 (restoring `PROXY_TLS_KEY`/`PROXY_TLS_CERT` to `OLD` while `PROXY_TLS_CA_ACCEPT_ALSO` holds `NEXT`) and redeploy; both hosts remain mutually trusted throughout rollback.
