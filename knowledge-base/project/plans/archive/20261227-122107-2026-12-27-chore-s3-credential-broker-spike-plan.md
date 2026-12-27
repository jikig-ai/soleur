---
title: "chore(s3-credential-broker): Stage 0 Spike S3 Anthropic credential broker, offline 600s JWT refresh, & gVisor carrier re-measure (#9845)"
date: 2026-12-27
slug: chore-s3-credential-broker-spike
branch: feat-one-shot-9845-s3-credential-broker
issue: 9845
closes: [9845]
lane: single-domain
type: chore
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# Plan: Stage 0 Spike S3 — Credential Broker (`#9845`)

## Overview

Execute and measure the three remaining Stage-0 obligations keeping `#9845` (`spike(S3): credential broker - Anthropic key never enters the sandbox`) open under Epic `#9842` (`ADR-355`, `status: proposed`; `#9854` remains OPEN):

1. **Anthropic Credential-Swapping Model Broker (`S3-1`–`S3-3`):** Replace `ADR-354` `model-relay.ts`'s credential pass-through with a hop-side credential-swapping broker behind a per-session Unix domain socket (`model.sock`) bridged into a no-network gVisor `runsc` sandbox (`--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`). Verify both `api_key` (`x-api-key`) and `oauth_token` (`Authorization: Bearer`) with strict XOR env hygiene, `>= 250` real `claude` CLI streaming deltas, error/retry (`429`/`529`/`CUT_SHORT`), and exact `soleur-go-runner.ts` / `cost-writer.ts` usage/cost extraction parity (including fail-closed `NaN` unpriced sentinel).
2. **Offline `600 s` Tenant JWT Refresh (`S3-4`):** Prototype and measure the `RemoteQuery` v1.1 `jwt_refresh` frame contract (`z.strictObject`) and control-plane broker refresher matching `apps/web-platform/lib/supabase/tenant.ts`'s `600 s` TTL, `TTL/4` (`150 s` elapsed / `450 s` remaining) proactive refresh with zero online user WebSocket, singleflight coalescing, `RuntimeAuthError("rotation" | "denied_jti" | "jwt_mint")` mapping, and confirmed `denied_jti` fail-closed termination in `<= 100 ms`.
3. **gVisor Carrier Re-Measure & `ADR-325` Decision 1 Criteria 1, 5, and 6 (`S3-5`–`S3-8`):** Measure `curl`, `git` (`ls-remote`/`clone`/`push`), and Node `fetch` (`NODE_USE_ENV_PROXY=1`) inside pinned `runsc` `release-20261226.0` (`--network=none --host-uds=open`) over `egress.sock` -> per-session CONNECT router (matching `egress-forwarder.mjs` wire contract) -> pure-Node TLS-terminating hop-side injector with real P-256 ECDSA X.509 v3 CAs carrying CRITICAL RFC 5280 Name Constraints. Verify Criterion 1 (zero secret observability in sandbox with in-sandbox + outside-host positive controls), Criterion 5 (concurrent two-tenant isolation across two live `runsc` sandboxes), and Criterion 6 (`ADR-278` L3/L7 controls + zero secret/body logging).

All spike code is strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/` with zero production code edits, zero `.github/workflows/` edits, zero real credentials, zero edits to `test/gvisor-canary-spike/`, `test/kata-canary-spike/`, or `test/remote-query-spike/`, and zero public/legal wording edits (`ADR-311` Decision 6 frozen; `ADR-325` DPIA trigger `t3` `#9853` untouched because zero tenant traffic is terminated).

## Research Insights

### Premise Validation

- Verified `#9845` (`OPEN`, CTO Nov 18 ruling `#6976173553` listing the three exact owed items), `#9842` (`OPEN`), `#9854` (`OPEN`), and `#14774` (`OPEN`, deferred as conditional fallback per CTO S2 ruling `2026-12-27`).
- Verified sibling PR `#14791` (`feat-one-shot-9773-opencode-runsc-gate`) is `OPEN` (`CLEAN`, auto-merge armed) with CTO Rulings R1 & R2 (`2026-12-27`) selecting `gVisor runsc systrap --directfs=true` primary and passing `S0-OC` (`7/7`). S3 avoids touching any file in `test/gvisor-canary-spike/` and rebases `ADR-355` cleanly if `#14791` merges before ship.
- Verified production sources on `origin/main`: `apps/web-platform/server/model-relay.ts:19,67-123,207-233`, `apps/web-platform/server/agent-env.ts:138-139,242,381-403`, `apps/web-platform/server/soleur-go-runner.ts:2905,2957-2966`, `apps/web-platform/server/cost-writer.ts:251-396`, `apps/web-platform/lib/supabase/tenant.ts:81-169,624-669,957-963`, `apps/web-platform/server/egress-chain/x509.ts:1-204`, `apps/web-platform/infra/egress-forwarder.mjs:214-377`, and `apps/web-platform/test/remote-query-spike/protocol.ts:28-150`.
- Verified local toolchain: Node `v26.15.1`, Claude Code CLI `2.1.358`, git `2.56.1`, curl `8.23.0`, OpenSSL `4.1.1`, dm-crypt `ext4` `/data` block storage, and pinned `runsc` `release-20261226.0` archive/binary SHA-256 (`06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`).

### Property List (Phase 0.6b)

1. A real `claude` CLI session inside a no-network gVisor `runsc` sandbox completes streaming turns under both `api_key` and `oauth_token` schemes without the real Anthropic credential ever entering the sandbox env, FS, `/proc`, or logs.
2. Usage and cost fields emitted by `claude` CLI through the broker match the exact `soleur-go-runner.ts` / `cost-writer.ts` extraction and fail-closed unpriced `NaN` contract.
3. Short-lived `600 s` tenant JWTs refresh proactively at `TTL/4` (`150 s` elapsed) without an online user WebSocket, coalesce concurrent refreshes, and terminate fail-closed within `<= 100 ms` on `denied_jti`.
4. `curl`, `git`, and Node `fetch` inside pinned `runsc --network=none --host-uds=open` traverse `egress.sock` -> per-session CONNECT router -> TLS-terminating injector with RFC 5280 Name-Constrained per-session CA, passing `ADR-325` Criteria 1, 5, and 6.
5. All spike code stays strictly quarantined from production and from prior spike suites, enforced by an AST boundary guard with anti-vacuity floors and a 5-row mutation matrix.

### Cut List (Phase 0.6b)

- Cut: spawning `ironsh/iron-proxy` via host Docker daemon inside S3 -> Property 4 is bought by a self-contained pure-Node TLS-terminating injector + RFC 5280 Name-Constrained CA behind `egress.sock` with `egress-forwarder.mjs` wire parity (`ADR-325` already measured `iron-proxy` in `PR #12518` and `PR #13857`; CTO T3).
- Cut: editing `apps/web-platform/test/remote-query-spike/protocol.ts` -> Property 3 is bought by defining `JwtRefreshFrameSchema` inside `test/s3-credential-broker-spike/` and preserving S4's archived baseline (CTO T4).
- Cut: rootful `veth`/`nftables` netns setup -> deferred to S5 (`#9847`); Property 4 uses rootless `runsc --network=none --host-uds=open` (CTO T2).

## Open Code-Review Overlap

None (all created files are under new directory `apps/web-platform/test/s3-credential-broker-spike/` and new `knowledge-base/project/s3-credential-broker-spike-results.md`; `ADR-355` has zero open `code-review` issues).

## Scope Check

- Ask mapping: `#9845` (three remaining CTO Nov 18 obligations) -> `S3-1..S3-8` locked in `ADR-355`, quarantined harness + unit/guard suites in `apps/web-platform/test/s3-credential-broker-spike/`, live `runsc` measurement script + verbatim scoreboard in `knowledge-base/project/s3-credential-broker-spike-results.md`.
- Split assessment: Single cohesive Stage-0 spike PR closing `#9845` (`Ref #9842, #9854`).

## Domain Review

- **Engineering (CTO):** Binding rulings `S1`, `S2`, `T1`, `T2`, `T3`, `T4` (`2026-12-27`) recorded in `decision-challenges.md`.
- **Legal (CLO):** No production TLS termination, no tenant data, no public/legal wording changes (`ADR-311` Decision 6 remains frozen; `ADR-325` DPIA trigger `t3` `#9853` remains an explicit Stage-1 production gate).
- **Product/UX Gate:** `NONE` (zero UI files in Files to Create / Files to Edit).

## Files to Create

- `apps/web-platform/test/s3-credential-broker-spike/runsc-pin.ts` — self-contained `release-20261226.0` SHA-256 pin & fail-closed binary verifier.
- `apps/web-platform/test/s3-credential-broker-spike/oci-bundle.ts` — hardened rootless `runsc --network=none --host-uds=open` OCI bundle builder with `/run/soleur-broker` mount, zero device nodes, and block-storage `statfs` guard.
- `apps/web-platform/test/s3-credential-broker-spike/x509-ca.ts` — pure-Node P-256 ECDSA X.509 v3 DER encoder with CRITICAL RFC 5280 Name Constraints (permitted inject DNS hosts, excluded IPv4/IPv6).
- `apps/web-platform/test/s3-credential-broker-spike/model-broker.ts` — hop-side Anthropic credential-swapping broker (`api_key` + `oauth_token`, XOR hygiene, timing-safe SHA-256 placeholder verify, `MODEL_RELAY_PATHS`, `101` refusal, `CUT_SHORT` stream destroy, zero-secret structured logger) + synthetic upstream mock Anthropic SSE server (with usage/cost + `429`/`529`/truncation modes) + `cost-writer` usage/cost parity extractor.
- `apps/web-platform/test/s3-credential-broker-spike/egress-broker.ts` — per-session `egress.sock` CONNECT router (matching `egress-forwarder.mjs`: single `Proxy-Authorization`, `400`/`403`/`405`/`407`, multi-trailing-dot inject spellings, ClientHello SNI pre-inspection, deny-CIDR/IPv6 `::1`/port-80/plain-HTTP-in-443 refusals) + pure-Node TLS-terminating hop-side GitHub injector + synthetic HTTPS GitHub stub (REST + git smart-HTTP `info/refs` / `git-upload-pack` / `git-receive-pack`).
- `apps/web-platform/test/s3-credential-broker-spike/jwt-refresh-broker.ts` — `RemoteQuery` v1.1 `JwtRefreshFrameSchema` (`z.strictObject`) + offline `600 s` / `TTL/4` (`150 s` elapsed) control-plane broker refresher, singleflight coalescing, `denied_jti` fail-closed revocation (`<= 100 ms`), and `RuntimeAuthError` mapping.
- `apps/web-platform/test/s3-credential-broker-spike/secret-scanner.ts` — live secret & log scanner with mandatory planted positive-control verification (`0` secret leaks across all 5 decoy classes).
- `apps/web-platform/test/s3-credential-broker-spike/s3-evaluator.ts` — pure pre-run threshold evaluator for `S3-1`..`S3-8` matching `ADR-355`.
- `apps/web-platform/test/s3-credential-broker-spike/run-s3-live.ts` — executable `$0.00` live `runsc` measurement harness (runs real `claude` CLI, `curl`, `git`, Node `fetch`, concurrent 2-tenant sandboxes, secret scan, and emits raw JSON + Markdown summary).
- `apps/web-platform/test/s3-credential-broker-spike/boundary-guard.test.ts` — Guard 1 AST quarantine & zero-production-leakage suite (Scan 1 + Scan 2 + anti-vacuity floors + 5-row mutation matrix).
- `apps/web-platform/test/s3-credential-broker-spike/model-broker.test.ts` — offline unit & integration tests covering `S3-1`–`S3-3`, `api_key`/`oauth_token` swap, XOR, `429`/`529`/`CUT_SHORT`, `101`/`404`, usage/cost + `NaN` parity, and secret-scanner positive controls.
- `apps/web-platform/test/s3-credential-broker-spike/jwt-refresh-broker.test.ts` — offline unit & integration tests covering `S3-4` (`600 s` TTL, `150 s` elapsed `TTL/4` refresh with zero online WS, singleflight coalescing, `<= 100 ms` `denied_jti` fail-closed revocation, rate-limit `rotation`, zero service-role/OTP leakage).
- `apps/web-platform/test/s3-credential-broker-spike/egress-broker.test.ts` — offline unit & integration tests covering `S3-5`–`S3-8` (RFC 5280 Name Constraints CA rejection of non-inject & IP certs, `egress-forwarder.mjs` CONNECT/SNI/trailing-dot/deny-CIDR/plain-HTTP-in-443 parity, two-tenant credential isolation, `S3-1..S3-8` evaluator mutation rows).
- `knowledge-base/project/s3-credential-broker-spike-results.md` — verbatim measured S3 scoreboard, Stage-1 `RemoteQuery` v1.1 `jwt_refresh` & `model.sock`/`egress.sock` broker design note, `iron-proxy` Stage-1 carrier parity disclosure, and `#9543`/`ADR-311` Decision 6 reconciliation.
- `knowledge-base/project/learnings/2026-12-27-s3-credential-broker-gvisor-uds-carrier-and-jwt-refresh-findings.md` — durable compound learning captured before ship.

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` — lock pre-run `S3-1..S3-8` criteria table (committed BEFORE running live S3) and update the S3 status row in `Reserved Stage-0 Criteria Tables` after measurement (`status: proposed` preserved, `#9854` OPEN).

## Acceptance Criteria

1. Pre-run numeric thresholds `S3-1`..`S3-8` (CTO T1–T4) are committed into `ADR-355` BEFORE live S3 execution.
2. All offline unit, integration, and boundary-guard Vitest suites in `apps/web-platform/test/s3-credential-broker-spike/` pass cleanly with zero skipped/env-gated tests (`lint-integration-env-gates.sh` clean), zero production imports, and zero `test/gvisor-canary-spike/` / `test/kata-canary-spike/` / `test/remote-query-spike/` imports.
3. Live `$0.00` `runsc` `release-20261226.0` (`--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`) execution of `run-s3-live.ts` records verbatim measurements for `S3-1`..`S3-8` (real `claude` CLI `api_key` + `oauth_token` streaming & usage/cost, offline `600 s` `jwt_refresh`, `curl`/`git`/Node `fetch` over `egress.sock` with Name-Constrained CA, Criterion 1 secret scan + positive controls, Criterion 5 two-tenant concurrent sandboxes, Criterion 6 L3/L7 controls & log scan) into `knowledge-base/project/s3-credential-broker-spike-results.md` and `ADR-355`.
4. `tsc --noEmit --incremental false`, ESLint on changed TS files, `repo-wide-containment.test.ts`, `pre-push-ratchet-lane.sh`, `lint-cve-safe-status.py`, `lint-infra-no-human-steps.py --changed`, `lint-integration-env-gates.sh`, `lint-trap-tempfile-ownership.py --check-highwater`, and `gitleaks` all pass.
5. `ADR-355` remains `status: proposed`, `#9854` and `#9842` remain OPEN, PR closes ONLY `#9845` (`Closes #9845`, `Ref #9842, #9854`), merges via the `main` merge queue, and passes `deploy-arm.sh` + `soleur:postmerge`.
