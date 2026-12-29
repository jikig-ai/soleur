---
title: "Self-Signed Cert Overlap Traps: OpenSSL X509_STORE Same-Subject-DN Collisions, Node x509.ca===false Issuing-CA Bypass, and OpenSSL 3.0 vs 4.x Fingerprint Casing"
date: 2026-12-28
category: security
tags:
  - tls
  - pqc
  - x509
  - openssl
  - cert-rotation
  - inngest
  - proxy-tls
issue: "#13778"
pr: "#14890"
related_issues:
  - "#13430"
  - "#13780"
---

# Self-Signed Cert Overlap Traps: OpenSSL `X509_STORE` Same-Subject-DN Collisions, Node `x509.ca===false` Issuing-CA Bypass, and OpenSSL 3.0 vs 4.x Fingerprint Casing

## Problem Summary

While implementing zero-downtime 2-certificate overlap rotation for Soleur's internal pinned TLS fabrics (`inngest-tls` via `NODE_EXTRA_CA_CERTS` / `ci-deploy.sh:_inngest_link_validate_ca` and `proxy-tls` via `PROXY_TLS_CA_ACCEPT_ALSO` in `apps/web-platform/server/proxy-tls.ts`, `RELAY_PROBE_JS`, and `PQC_PEER_KEX_JS`) under `#13778` / PR `#14890`, multi-agent review and live handshake experiments surfaced three subtle X.509 / OpenSSL traps that pass naïve unit tests yet break production rotations or open issuing-CA bypasses:

1. **OpenSSL `X509_STORE` same-Subject-DN collision (`DEPTH_ZERO_SELF_SIGNED_CERT`):** When two distinct self-signed `CA:FALSE` certificates share an identical Subject DN (e.g., rotating `tls_self_signed_cert.proxy_server` and `proxy_server_next` with the same `common_name` and no distinct SKI/AKI), OpenSSL's `X509_STORE` hashes trust anchors by Subject DN (`subject_hash`, case-insensitive) and resolves only the first anchor — causing every TLS handshake against the second certificate to fail with `DEPTH_ZERO_SELF_SIGNED_CERT`. Even our own `exec-forward-transport.test.ts` hit this live when calling `makeProxyTestTls()` twice (both used `/CN=relay-test`).
2. **Node `X509Certificate.ca === false` issuing-CA bypass:** An X.509v3 certificate that omits `basicConstraints` altogether while setting `keyUsage=keyCertSign` reports `x509.ca === false` in Node.js (`crypto.X509Certificate`), yet OpenSSL accepts it as an issuing CA in `tls.connect({ ca })` and trusts arbitrary leaf certificates signed by it.
3. **OpenSSL 3.0.x vs OpenSSL 4.x `-fingerprint -sha256` output casing:** Folding `-subject -fingerprint -sha256` into a single `openssl x509` call in `_inngest_link_validate_ca` used case-sensitive `grep -m1 '^sha256 Fingerprint='`, which matched local OpenSSL 4.1.1 (`sha256 Fingerprint=`) while failing closed (`_IL_WHY=parse`) on Ubuntu 24.04 OpenSSL 3.0.13 (`SHA256 Fingerprint=`) — the exact runtime on `soleur-web-platform` and CI runners.

## Root Cause & Solution

### 1. Distinct Subject DN Requirement Across All Four Validators and Both Rotation Runbooks

- **Validators (`proxy-tls.ts`, `RELAY_PROBE_JS`, `PQC_PEER_KEX_JS`, `_inngest_link_validate_ca`):** When two distinct certificates are loaded into an overlap trust store (different SHA-256 fingerprints), normalize their Subject DNs (lowercase + collapsed whitespace) and reject the second certificate if the normalized Subject DNs collide (`_IL_WHY=subject` in `ci-deploy.sh`, fail-safe drop + Sentry `loadProxyTlsClientCa.accept-also-ignored` in `proxy-tls.ts`).
- **Runbooks (`proxy-tls-rotation.md`, `inngest-server.md`):** Explicitly require every `*_next` rotation certificate to use a distinct `subject.common_name` (e.g., `soleur-web-proxy-2027` or `soleur-inngest-link-2027`) so OpenSSL `X509_STORE` always resolves both anchors cleanly.

### 2. Bounded DER X.509v3 Extension Inspection (`CA:FALSE` + `!keyCertSign`)

- Added bounded ASN.1 DER TLV inspection (`readDerTlv` + `hasPositiveCaFalseAndNoKeyCertSign` in `proxy-tls.ts`, and byte-equivalent `tlv` + `leafOk` in `RELAY_PROBE_JS` and `PQC_PEER_KEX_JS`) that walks TBSCertificate `[3]` extensions (`0xa3`), enforces parent container `limit` bounds and unsigned `* 256` multi-byte length decoding (avoiding signed 32-bit `<<` overflow), requires positive `basicConstraints` (`2.5.29.19`) with `CA:FALSE`, and rejects `keyUsage` (`2.5.29.15`) bit 5 (`keyCertSign`, checking `blen >= 1 && unused <= 7`).
- Non-vacuously verified with live `node:tls` handshakes against both a `keyUsage=keyCertSign`-without-`basicConstraints` issued leaf (`KCS_NOBC_CERT`) and a `CA:FALSE` + `keyUsage=keyCertSign` cert (`CA_FALSE_KCS_CERT`).

### 3. Case-Insensitive OpenSSL Fingerprint Extraction

- Changed `_inngest_link_validate_ca` in `apps/web-platform/infra/ci-deploy.sh` to `grep -im1 -E '^sha(2-)?256 Fingerprint='` and strip the prefix via `${fp#*=}` before comparing digests. Works identically across OpenSSL 1.1.1, 3.0.13 (Ubuntu 24.04), 3.5.x, 4.x, and LibreSSL.

### 4. `inngest` `user_data` Headroom Split (`#13430` Option B1)

- Adding stunnel4 TLS 1.3 directives and bounded KEX telemetry to `cloud-init-inngest.yml` pushed rendered `user_data` below the 384 B cap-headroom floor until the shared web+inngest `infra-config-install.sh` (carrying 13 web-only paths) was split into a host-scoped `apps/web-platform/infra/inngest-config-install.sh` (`DEST_SPEC` locked bidirectionally to the 4 `inngest-config-refresh-set.txt` carriers), restoring headroom to `456 B` (`32312 / 32768 B`) and closing `#13430`.

## Session Errors

1. **Unstaged `rm -f` on retired `inngest-tls-soak-10136.*`:** Left deleted files tracked in the git index, tripping `terraform-target-parity.test.ts` and `lint-orphan-test-suites.sh` until `git rm -f` was run.
   **Prevention:** Always use `git rm -f` (never plain `rm -f`) when retiring tracked scripts or tests.
2. **Initial `inngest-link-resolver.test.sh` fixture & mutant failures (5 rows):** Comment-line grep matched `early_renewal_hours` in prose; `v-oversize.pem` exceeded the 24000-byte base64 cap; `M10h`/`M10i`/`M18i` were masked by positive `CA:FALSE` checks.
   **Prevention:** Anchor HCL greps against non-comment lines (`^[[:space:]]*key[[:space:]]*=`), size decoded-limit fixtures below the base64 cap, and verify each new guard clause with an isolated positive-control fixture.
3. **`exec-forward-client.ts:365` TS2322 on `readonly string[]`:** Passing `readonly string[]` directly to `https.request({ ca })` failed `tsc` until copied via `[...rawCa]`.
   **Prevention:** Copy `readonly string[]` to mutable `string[]` at the Node TLS boundary and run `tsc --noEmit` immediately after type widenings.
4. **Missing `scripts/lib/test-affected-paths.sh` mapping for new follow-through:** `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` referenced `betterstack-log-query.md` without an entry in `test-affected-paths.sh`.
   **Prevention:** Whenever adding a new script under `scripts/followthroughs/`, register its affected-path mapping and run `scripts/test-affected-kb-consumers.test.sh` before committing.
5. **`fixture-relative-assert` & `fixture-dir-operand-assert` failures:** (a) Inline `assert_fixture_dir()` differed slightly from `plugins/soleur/test/test-helpers.sh`; (b) `run_bq()` redirected `> "$out_file"` via a function parameter instead of `> "$WORK/$out_name"`.
   **Prevention:** Copy `assert_fixture_dir()` byte-for-byte from `test-helpers.sh` and always root shell test/script redirections explicitly under `$WORK/` (created by `mktemp -d`).
6. **`ci-deploy.test.sh` `DOCKER_TRACE:exec` & `PE-5` `-----BEGIN` failures:** New `pqc_inngest_kex_probe` added a `docker exec` call to fragment 01's mock, and literal `-----BEGIN` inside inline JS tripped `PE-5`'s argv leak regex.
   **Prevention:** Update `ci-deploy-test-01-bootstrap-and-mocks.sh` for every new `docker exec` helper and split `"-----"+"BEGIN "` in inline JS strings passed on `docker exec` argv.
7. **Equivalent mutant `M10n-nonalt-allowed` (`if (inb) exit 2`):** Mutating `if (inb) exit 2` was caught downstream by `if (!inb) exit 3` and `openssl x509` for every 1–2 cert non-alternating permutation.
   **Prevention:** Check downstream defense-in-depth before writing a mutant; target load-bearing loop bounds (`M10n-second-cert-loop-skipped`) instead of shadowed early exits.
8. **Case-sensitive `^sha256 Fingerprint=` grep in `_inngest_link_validate_ca` (Fix-Round 1 P1):** Matched local OpenSSL 4.1.1 but broke Ubuntu 24.04 OpenSSL 3.0.13 (`SHA256 Fingerprint=`).
   **Prevention:** Always match `openssl x509 -fingerprint -sha256` case-insensitively (`grep -im1 -E '^sha(2-)?256 Fingerprint='`) and strip `${fp#*=}`.
9. **Subshell `BG_PIDS+=("$p")` leak in `ci-deploy-pqc-probes.test.sh` (Fix-Round 1 P2):** Calling `start_ov_srv` inside `$(...)` lost background server PIDs from the parent cleanup array.
   **Prevention:** Never register background PIDs inside a command substitution `$(...)`; run the starter in the parent shell and return values via `printf -v <varname>`.
10. **Duplicate `/CN=relay-test` Subject DN in `exec-forward-transport.test.ts` multi-CA test:** Calling `makeProxyTestTls()` twice tripped OpenSSL `X509_STORE`'s `DEPTH_ZERO_SELF_SIGNED_CERT` on slot 1.
    **Prevention:** Multi-CA self-signed overlap fixtures must always synthesize distinct Subject DNs (and distinct SKI/AKI when testing Subject-DN collision guards non-vacuously).
11. **Wrong Sentry URL/Doppler config/argv-token in `proxy-tls-rotation.md` (Fix-Round 1 P2):** Drafted `sentry.io` / `prd_terraform` / `-H Authorization` instead of `jikigai-eu.sentry.io` / `soleur/prd` / `curl --config -`.
    **Prevention:** Copy canonical Sentry read commands verbatim from existing runbooks (`origin-tls-strict-flip.md`), always using `soleur/prd`, `jikigai-eu.sentry.io`, and `curl --config -`.
12. **Stray untracked file `24` in worktree root:** Left by a shell command during verification; caught by `git status --short` and removed before push.
    **Prevention:** Always check `git status --short` before staging and pushing, and never use `git add -A`.

## References

- PR `#14890` (`Ref #13778`, `Closes #13430`)
- `apps/web-platform/server/proxy-tls.ts`
- `apps/web-platform/infra/ci-deploy.sh`
- `apps/web-platform/infra/inngest-config-install.sh`
- `knowledge-base/engineering/operations/runbooks/proxy-tls-rotation.md`
- `knowledge-base/engineering/operations/runbooks/inngest-server.md`
