---
title: "PQC ledger ratchet: live probe discovery, DPA freshness clock separation, and TLS denominator accuracy"
date: 2026-12-31
category: security-issues
tags: [pqc, encryption-posture, cloudflare, tls, ledger, review]
refs: [14848, 14964, 13780]
---

# PQC ledger ratchet: live probe discovery, DPA freshness clock separation, and TLS denominator accuracy

## Context

While executing PR #15083 (`Closes #14848`, `Ref #14964`, `Ref #13780`) to ratchet `scripts/encryption-posture-ledger.json` for newly PQC-capable provider endpoints and record the `2026-12-31` read-only re-evaluation of Cloudflare edge `min_tls_version = "1.2"` and Inngest `sdk_url`, four subtle integrity and accuracy invariants surfaced across live probing, CTO consultation, and the 4-seat review panel.

## Key Learnings

1. **Always run `scripts/probe-pqc-compliance.sh` live before scoping a ratchet PR.** Issue `#14848` named only `Stripe` (`api.stripe.com:443`), but running `bash scripts/probe-pqc-compliance.sh` live on `2026-12-31` revealed that both `Canonical` endpoints (`archive.ubuntu.com:443`, `security.ubuntu.com:443`) had also upgraded to `X25519MLKEM768`. Ratcheting all three brought the live probe from `upgrades=3` to `verdict=clean targets=40 regressions=0 errors=0 upgrades=0`.
2. **Do not bump `retrieved_on` / `verify_by` during a TLS-only provider ratchet (CTO Ruling T3).** `scripts/lib/encryption_posture/guards_providers.py` (`MB-P4b`) couples `retrieved_on` to joint DPA + PQC posture verification. Bumping `retrieved_on` on `Stripe` or `Canonical` after a TLS-only probe would silently extend the 180-day DPA freshness clock without a DPA review. Refresh `retrieved_on` / `verify_by` only when an explicit review occurred (`Cloudflare` `#14964`), and scope `notes` explicitly so open CLO DPA verifications (`Soleur Keyward`, `PA-42`) are never misrepresented as discharged.
3. **Preserve server-vs-client anti-overclaim polarity (CTO Ruling T2).** Ratcheting `Canonical` mirror server endpoints in `providers[]` does not prove that bastion's `apt` (GnuTLS) client negotiates `X25519MLKEM768`; the `bastion -> Ubuntu apt mirrors` connection row stays `vendor-blocked` until measured on host.
4. **Qualify TLS denominators and avoid positional array indices in ledger prose.** When summarizing Cloudflare GraphQL `clientSSLMap`, state both the TLS-only denominator (`TLSv1.3 + TLSv1.2`) and `clientSSLProtocol=none` out of total requests so percentages are unambiguous, and reference sibling connection rows by stable `connection` labels rather than brittle `connections[N]` array indices.

## Session Errors

1. **Wrong Better Stack table name on initial read-only query (`t487018_soleur_hetzner_logs` -> `CLUSTER_DOESNT_EXIST`)** — *Recurring?* One-off — *Recovery:* Checked `BS_TABLE` default (`t520508_soleur_inngest_vector_prd_3_logs`) in `scripts/betterstack-query.sh` and re-ran cleanly. — **Prevention:** Read `BS_TABLE` from `scripts/betterstack-query.sh` before composing any `SELECT count()` query.
2. **Deprecated Hetzner `/v1/datacenters` endpoint returned HTTP 410** — *Recurring?* One-off — *Recovery:* Queried `/v1/server_types` `.locations` instead to verify `hel1` availability cleanly. — **Prevention:** Query `/v1/server_types` `.locations` rather than `/v1/datacenters` for per-location stock checks.
3. **`bun test test/seo-config-rules.test.ts` failed with filter mismatch** — *Recurring?* One-off — *Recovery:* Ran `(cd apps/web-platform && npx vitest run test/seo-config-rules.test.ts)` (`115/115` pass) and updated `plan.md` AC5/TS-5 inline. — **Prevention:** Check `apps/web-platform/package.json` (`vitest`) before prescribing `bun test` for `apps/web-platform/test/**` suites in plans.
4. **Initial ledger prose omitted `clientSSLProtocol=none` denominator and used positional `connections[6]`/`[7]`/`[18]` indices (review P2-1 & P2-2)** — *Recurring?* One-off — *Recovery:* Qualified all denominators (`487,889 / 488,237` TLS requests + `6,278` `none` out of `494,515` total) and replaced positional indices with stable row labels; both fix-round verifiers passed `0/0/0`. — **Prevention:** Include total/unencrypted counts alongside TLS ratios and cross-reference ledger rows by stable label rather than array index.
