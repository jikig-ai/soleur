---
title: "chore(infra): bump cloudflared pin to 2026.12.0 and refresh provenance sidecar"
type: chore
date: 2026-12-27
slug: chore-bump-cloudflared-pin-2026-12-2
branch: feat-one-shot-14782-cloudflared-pin-2026-12-2
issue: 14782
closes: 14782
lane: cross-domain
priority: P2
domain: engineering
brand_survival_threshold: none
---

# chore(infra): bump cloudflared pin to 2026.12.0 and refresh provenance sidecar

## Enhancement Summary

**Deepened on:** 2026-12-27
**Sections enhanced:** Overview, Research Insights, Proposed Solution, Files to Edit, Technical Considerations, User-Brand Impact, Observability, Encryption Posture, Scope Check, Acceptance Criteria, Test Scenarios, Out of Scope, Dependencies & Risks
**Research & review agents used:** `soleur-cto` (T1–T4 binding technical rulings), `plan-deepen-verifier` Seat 1 (`code-simplicity-reviewer` + `spec-flow-analyzer`), `plan-deepen-verifier` Seat 2 (`security-sentinel` + `architecture-strategist` + §4.45 verify-the-negative + live `cloudflare/cloudflared` source inspection)

### Key Improvements

1. **Caught P1 production time-bomb in `cloudflared 2026.12.2` (`TUN-11732`) and retargeted to `2026.12.0` (CTO ruling T4):** Upstream `cloudflare/cloudflared@2026.12.2` (`features/selector.go:132-136`, `supervisor/supervisor.go:154-198`, commit `4ca60cac`) unconditionally requires outbound `https://api.cftunnel.com:443` (`104.18.0.109`/`104.18.1.109`) before opening port `7844` whenever `TUNNEL_POST_QUANTUM=true` is set, with no opt-out. `soleur-bastion`'s `output { policy drop; }` nftables (`bastion-cloud-init.yml`, `bastion-egress.sh`, `lib/bastion-lint.py`) permits `skuid cloudflared` ONLY `7844` + locked private origins, and `bastion-runcmd-rehearsal.test.sh` uses a shell stub at `/usr/bin/cloudflared` so CI would miss the crash-loop on the next `bastion-host-replace`. Per CTO ruling T4, `#14782` pins **`2026.12.0`** (`2026-12-03T15:00:24Z`, Go `1.27.4 >= 1.24`, pre-`TUN-11732`), documents the `2026.12.2+` holdback in `cloudflared.provenance.md`, and files a dedicated follow-up issue for conditional `api.cftunnel.com:443` bastion egress + `2026.12.2+` upgrade before the `2027-01-17` 45-day `rule-audit.yml` trip point.
2. **Hardened verification coverage & fixed AC4 self-grep scope:** Scoped AC4 residual `git grep` commands to `-- .github/ apps/ scripts/` so they never self-match this plan, `tasks.md`, or archived plans; added 6 directly-affected suites from `scripts/lib/test-affected-paths.sh` (`tunnel-connector-census.test.sh`, `lint-encryption-posture.test.sh`, `pqc-provider-probe.test.sh`, `test-bastion-host-replace-workflow.sh`, `test-host-image-coherence-preflight.sh`, `check-cloudflare-token-drift.test.sh`); codified all 5 `cloudflared-pin-staleness.test.sh` regex/formatting traps.
3. **Corrected factual precision across Technical Considerations, Observability, and Encryption Posture:** Updated `apply-web-platform-infra.yml` ceiling to `488,000` B (re-arm `485,000` B; `458,062` B actual = `26,938` B headroom); traced the exact post-merge `apply-web-platform-infra.yml` Stage 1 + Stage 2 no-op path; corrected bastion tunnel env permissions (`0640 root:cloudflared` + Hetzner `user_data` metadata residual) and bastion logging truth (no Vector/journald shipper on `soleur-bastion`; narrow structured POSTs only).

### New Considerations Discovered

- `2026.12.0` (`2026-10.6` `TUN-11048`) causes `cloudflared service install` on fresh `web-2` births to enable `cloudflared-update.timer`; verified live in `cloudflare/cloudflared` `postinst.sh` + `cmd/cloudflared/updater/update.go:140,296-299` that `.deb` installs create `/usr/local/etc/cloudflared/.installedFromPackageManager`, so the updater exits `0` without mutating the pinned binary.
- `2026.12.0` keeps `PostQuantumStrict` curves `[X25519MLKEM768, P256Kyber768Draft00]` (`crypto/curves.go` verified live), matching `scripts/encryption-posture-ledger.json` verbatim.
- `2026.12.0` starts `rule-audit.yml`'s 45-day upstream-release-age clock at 24 days (2 releases behind `2026.12.2`, `< 5`), giving a ~21-day window (until `2027-01-17`) for the dedicated bastion `api.cftunnel.com:443` egress follow-up PR.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — no Next.js/React source files touched; only `apps/web-platform/infra/`, `.github/`, and `scripts/` are edited)

## Overview

Bump the pinned `cloudflared` release from `2026.10.4` to **`2026.12.0`** (published `2026-12-03T15:00:24Z`, compiled with `go 1.27.4` >= Go 1.24 per ADR-343; held below `2026.12.2` per CTO ruling T4 due to `TUN-11732`'s mandatory `https://api.cftunnel.com:443` startup bootstrap conflicting with `soleur-bastion`'s `output { policy drop; }` nftables) across `apps/web-platform/infra/cloudflared.provenance.md`, all 13 concrete `.github/` pin pairs (11 workflows), both `cf-tunnel-*-bridge` composite actions, both `apps/web-platform/infra/` cloud-init `.deb` install pairs (`cloud-init.yml`, `bastion-cloud-init.yml`), and active config-describing prose followers (`scheduled-inngest-health.yml`, `scripts/encryption-posture-ledger.json`), following `apps/web-platform/infra/cloudflared.provenance.md` §Bump procedure.

This restores `deploy-script-tests (4/4)` in `.github/workflows/infra-validation.yml`, which has been red on `main` since `2026-12-27 00:00 UTC` because `apps/web-platform/infra/cloudflared-pin-staleness.test.sh` exits `10` (`cloudflared pin analysis is 61d old (> 60d)`). Merging executes zero host mutations (`hcloud_server.web` ignores `user_data`; `hcloud_server.bastion` is excluded from per-merge `-target` via `OPERATOR_APPLIED_EXCLUSIONS`); live connector hosts (`web-2` and `soleur-bastion`) stay on compliant `2026.10.4` (`>= 2026.10.2` eMudhra floor, `PostQuantumStrict`) and pick up `2026.12.0` at their next routine replace. A dedicated follow-up issue tracks widening `soleur-bastion`'s egress allowlist for `api.cftunnel.com:443` and upgrading to `2026.12.2+` before `2027-01-17`.

## Problem Statement / Motivation

- `apps/web-platform/infra/cloudflared-pin-staleness.test.sh` fails with exit code `10` (`cloudflared pin analysis is 61d old (> 60d)`) because `Capture date (UTC)` in `apps/web-platform/infra/cloudflared.provenance.md` is `2026-10-27` against `MAX_AGE_DAYS=60`.
- Although `deploy-script-tests (4/4)` is not a required merge check, a persistent red shard hides genuine regressions across the other 45 suites in the same shard (`wg-when-tests-fail-and-are-confirmed-pre`).
- Upstream `cloudflare/cloudflared` has moved from `2026.10.4` (`2026-10-26`) into `2026.12.x` (`2026.12.0` on `2026-12-03`, `2026.12.2` on `2026-12-17`). Per `cloudflared.provenance.md` §Refresh recipe, re-stamping the capture date without bumping when upstream has moved is explicitly forbidden — §Bump procedure must be executed.
- However, upstream source inspection during deepen-plan proved that `2026.12.2` (`TUN-11732`) breaks `soleur-bastion`'s tunnel connector under its current nftables egress policy. Pinning `2026.12.0` fulfills `#14782` ("bump to 2026.12.x" + "check host replace compatibility before merging") safely without bundling an unreviewed bastion firewall policy change into an urgent red-`main` chore.
- The scheduled drift poll in `.github/workflows/rule-audit.yml` did not file a drift issue itself due to pre-existing bug `#13285` (label description over 100 chars — tracked separately, out of scope).

## Research Insights

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

### Premise Validation (Phase 0.6)

- **Issue `#14782`:** Confirmed `OPEN` (`gh issue view 14782 --json state,title,closedByPullRequestsReferences`; `closedByPullRequestsReferences: []`). Reproducing locally confirms `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh` exits `10` (`18 passed, 1 failed`: `cloudflared pin analysis is 61d old (> 60d)`).
- **Related issues:** `#13285` (`OPEN`, `rule-audit` label description > 100 chars), `#10835` (`OPEN`, `infra: drift detected in web-platform`), `#14368` (`OPEN`, zot private-network acceptance), `#12867` (`OPEN`, bastion step 3), `#13770` (`CLOSED`, PQC TLS & tunnel). All verified live via `gh issue view`.
- **Collision pre-check:** `collision-precheck.sh 14782` returned PR `#14817` (this branch's own WIP draft PR `feat-one-shot-14782-cloudflared-pin-2026-12-2`, 0 files), PR `#14793` (`chore(infra): remove the last references to the retired Inngest arm token`, 0 cloudflared files), and PR `#14725` (`fix(web): push the approved commit from a private, complete copy`, 0 cloudflared files). No foreign duplicate exists.
- **Upstream release verification (live, 2026-12-27):**
  - `2026.12.2` (`published_at: 2026-12-17T17:26:42Z`, `go1.27.5`) was inspected in source (`features/selector.go:132-136`, `supervisor/supervisor.go:154-198`, commit `4ca60cac` `TUN-11732`) and **disqualified for `soleur-bastion`** without a bastion nftables egress change (`https://api.cftunnel.com:443` dropped by `output { policy drop; }`).
  - **`2026.12.0`** verified live via `gh api repos/cloudflare/cloudflared/releases/tags/2026.12.0`: `published_at: "2026-12-03T15:00:24Z"`, `go.mod`: `go 1.27.4` (`>= Go 1.24`, ADR-343), `features/selector.go` verified free of `shouldEnableTunnelBootstrap`, `crypto/curves.go` verified `postQuantumStrictCurves = [tls.X25519MLKEM768, P256Kyber768Draft00]`.
  - Real downloaded `2026.12.0` asset hashes measured live via `curl -sSfL <url> | sha256sum` on `2026-12-27`:
    - `cloudflared-linux-amd64` (40,420,102 B): `55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef` (64-hex)
    - `cloudflared-linux-amd64.deb` (19,994,584 B): `463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d` (64-hex)
  - Implementer re-verifies both hashes via `curl -sSfL <url> | sha256sum` at work time per §Bump procedure step 3 before editing.
- **Previous pin (rollback target):** `2026.10.4` — binary sha256 `ae5e8add7884b0531d66bbca4570d1de491ff6da51e4ebe7eb160cdf241d9e42`, `.deb` sha256 `3d73cd9f085de5a947fce8a72d0acc34a6a18cb23f369549b1cd0efc51121e98`.
- **ADR corpus check:** Verified ADR-008, ADR-114, ADR-304, ADR-327, ADR-343, ADR-346, and ADR-352 exist. No ADR rejects bumping the pin to `2026.12.0`; ADR-343 requires Go >= 1.24 (`go 1.27.4` satisfies it); ADR-327 preserves `soleur-bastion`'s zero-`tcp/443` `skuid cloudflared` egress boundary.

### Property List & Cut List (Phase 0.6b)

**Property List (observable outcomes required):**
1. `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh` exits `0` (`>= 19` assertions) with `Pinned version` = `2026.12.0`, `Capture date (UTC)` = `2026-12-27`, both asset sha256s matching real `2026.12.0` downloads, `## Previous known-good pin` rotated to `2026.10.4` (`ae5e8add...`), both composite-action `e.g. 2026.12.0` claims coherent, and the `2026.12.2+` (`TUN-11732`) holdback documented.
2. Every `.github/` pin site (all 13 concrete pairs across 11 workflows; `sites=50` censused token lines including `${{ env.* }}` and `${{ inputs.* }}` forwards) equals canonical `2026.12.0` + binary sha256 `55a73f40...`, verified by `bash scripts/cloudflared-compliance-probe.sh` (`PINS_OK`) and `bun test plugins/soleur/test/terraform-target-parity.test.ts`.
3. Both `apps/web-platform/infra/` `.deb` install pairs (`cloud-init.yml` and `bastion-cloud-init.yml`) match `2026.12.0` + `.deb` sha256 `463f9762...`, staying within `cloud-init-user-data-size.test.ts` and `bastion.test.sh` (`BUDGET`, `SETTLE`, `CONNECTOR`, `R11`) gates AND booting cleanly on the next `bastion-host-replace` without `api.cftunnel.com:443` nftables drops.
4. Go >= 1.24 PQ co-invariant (`bash plugins/soleur/test/cloudflare-pqc-guard.test.sh`) and encryption-posture ledger (`python3 scripts/lint-encryption-posture.py` + `bash scripts/lint-encryption-posture.test.sh`) stay green.
5. Host-replace & drift impact (`#14782` explicit ask) is verified against Terraform `ignore_changes`, per-merge `-target` exclusions, and upstream release compatibility: zero live host destroy/replace on merge; deferred pickup on next routine replace; expected untargeted drift (`#10835`) documented; follow-up issue filed for `api.cftunnel.com:443` bastion egress + `2026.12.2+` upgrade before `2027-01-17`.

**Cut List (mechanisms cut before design):**
- New guard/workflow/lint script → buys no property; existing `cloudflared-pin-staleness.test.sh`, `cloudflared-compliance-probe.sh`, `terraform-target-parity.test.ts` Guard 1, `cloudflare-pqc-guard.test.sh`, and `bastion.test.sh` already enforce every invariant.
- Widening `soleur-bastion` nftables egress for `api.cftunnel.com:443` inside `#14782` → cut per CTO ruling T4 (security-boundary expansion touching `bastion-egress.sh`, `lib/bastion-lint.py`, `bastion.test.sh`, and `bastion-runcmd-rehearsal.test.sh` belongs in its own security-reviewed PR).
- Fixing `#13285` (`.github/workflows/rule-audit.yml` label description length) → separate tracked issue (`#13285`), not requested by `#14782`.
- Bumping `apps/factory-runner/host/bootstrap.sh` + `apps/factory-runner/host/host.test.sh` → cut per CTO ruling T1 (unprovisioned host, uncoupled from `cloudflared.provenance.md`, already compliant at `2026.10.4`).
- Editing synthetic test fixtures (`apps/web-platform/infra/bastion-connector.test.sh`, `apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh`, `scripts/tunnel-connector-census.test.sh`, `tests/scripts/test-web1-mgmt-failover-gate.sh`) → buys no property; those fixtures test the `2026.10.2` advisory floor using `2026.10.4` as an arbitrary above-floor string.

### CTO Technical Rulings (Persisted in `decision-challenges.md`)

- **T1 (`apps/factory-runner/` scope):** Ruled by CTO agent, 2026-12-27: keep `apps/factory-runner/` out of scope for `#14782` (no live host; `runner_stage = "none"`, `runner_enabled = false`; uncoupled from `cloudflared.provenance.md`; `2026.10.4` is compliant `>= 2026.10.2`, Go `1.27.3`).
- **T2 (live host replace posture):** Ruled by CTO agent, 2026-12-27: defer live host rollout to the next routine replace (no immediate `bastion-host-replace` or `web-host-replace` hold). Merge executes zero host mutations; both live connectors (`web-2`, `bastion`) run compliant `2026.10.4` with `PostQuantumStrict`; document the expected `hcloud_server.bastion` `user_data` diff (`-/+`) on untargeted drift issue `#10835`.
- **T3 (active prose/metadata followers):** Ruled by CTO agent, 2026-12-27: update active config-describing prose in lockstep (`cloudflared.provenance.md` site count + Go version, both bridge `action.yml` inline Go comments, `scheduled-inngest-health.yml` remediation prose, and `scripts/encryption-posture-ledger.json` `enforced_at`), while keeping historical `pqc_evidence` and synthetic test fixtures untouched.
- **T4 (`2026.12.2` `TUN-11732` holdback -> pin `2026.12.0`):** Ruled by CTO agent, 2026-12-27: pin `#14782` to `2026.12.0` (Go `1.27.4`), document the `TUN-11732` (`api.cftunnel.com:443`) holdback inline in `apps/web-platform/infra/cloudflared.provenance.md`, and file a dedicated tracked follow-up issue for conditional `api.cftunnel.com:443` bastion egress + `2026.12.2+` upgrade (purely technical; no `operator (scope)` or `operator (production-mutating)` row needed).

### Relevant Institutional Learnings

- `knowledge-base/project/learnings/security-issues/2026-10-27-cloudflared-emudhra-connector-migration-not-in-place-patch.md`: Never patch running hosts in place (`hr-prod-host-config-change-immutable-redeploy`); connector version bumps land via deterministic pinned `.deb` + `sha256sum -c` on next host birth/replace.
- `knowledge-base/project/learnings/2026-12-10-cloudflared-pq-timeout-and-followthrough-api-filters.md`: `cloudflared` PQ-strict (`TUNNEL_POST_QUANTUM=true`) relies on Go >= 1.24 and `TimeoutStartSec=60` drop-in (`soleur-host-bootstrap.sh`, `bastion-cloud-init.yml`); keep `access tcp` flags unchanged (no `--post-quantum`).

## Proposed Solution

Execute `apps/web-platform/infra/cloudflared.provenance.md` §Bump procedure for target **`2026.12.0`** (per CTO ruling T4) in exact order:

1. **Step 1 — Rotate `## Previous known-good pin` first** in `apps/web-platform/infra/cloudflared.provenance.md`: replace the `2026.5.0` row with `2026.10.4` (`ae5e8add7884b0531d66bbca4570d1de491ff6da51e4ebe7eb160cdf241d9e42`, `(2026.10.4)`, superseded `2026-12-27`), and update the rollback note (rolling back to `2026.10.4` remains above the `2026.10.2` eMudhra floor and on Go `1.27.3 >= 1.24`). **Formatting invariant:** keep `(2026.10.4)` as the FIRST parenthesized `X.Y.Z` in `## Previous known-good pin` (no other `(X.Y.Z)` ahead of it — `cloudflared-pin-staleness.test.sh` reads `grep -oE '\([0-9]+\.[0-9]+\.[0-9]+\)' | head -1`).
2. **Step 2 & 3 — Re-verify target release `2026.12.0` and recompute both asset sha256s live** via `curl -sSfL` + `sha256sum` before editing any pin site (confirming `cloudflared-linux-amd64` = `55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef` and `cloudflared-linux-amd64.deb` = `463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d`, and Go `1.27.4 >= 1.24`).
3. **Step 4 — Update all `.github/` pin sites and composite-action claims together:**
   - All 6 env-form `CLOUDFLARED_VERSION` / `CLOUDFLARED_SHA256` pairs and all 7 call-site literal `cloudflared-version` / `cloudflared-sha256` pairs across 11 workflows (13 concrete sites total) to `2026.12.0` + binary sha256 `55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef`.
   - Both composite actions' `e.g. 2026.12.0` input description claims AND inline Go-version comments (`# 2026.12.0 (Go 1.27.4) ...`), leaving `cloudflared access tcp` flags and `unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` untouched.
4. **Step 5 — Update both `apps/web-platform/infra/` `.deb` install pairs:**
   - `apps/web-platform/infra/cloud-init.yml` (`CLOUDFLARED_VERSION="2026.12.0"` + `CLOUDFLARED_SHA256="463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d"`, no trailing comments/spaces).
   - `apps/web-platform/infra/bastion-cloud-init.yml` (`/usr/local/sbin/bastion-connector.sh install 2026.12.0 463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d > $D 2>&1 || _emit ...` — single spaces, single line).
5. **Step 6 — Re-stamp `apps/web-platform/infra/cloudflared.provenance.md` and active prose followers (CTO T3 + T4):**
   - Update header table (`Pinned version` = `**2026.12.0**`, `Upstream release date` = `2026-12-03T15:00:24Z`, `Capture date (UTC)` = `**2026-12-27**` with exact single spaces around `|`, `Superseded` = `2026.10.4` routine 60-day freshness refresh; eMudhra advisory floor stays `2026.10.2`; held at `2026.12.0` below `2026.12.2` due to `TUN-11732`).
   - Update intro site census prose (`13 sites in 11 workflows: 6 env-form pairs + 7 call-site literals`) and Go co-invariant note (`2026.12.0` ships on `Go 1.27.4`, preserving positive `Go >= 1.24`, `X25519MLKEM768`, and `TUNNEL_POST_QUANTUM=true` with zero negation tokens on those lines per `cloudflare-pqc-guard.test.sh`).
   - Update `## Current pin` (`Release tag: **2026.12.0**` as first bold semver, both backticked asset hashes, both `2026.12.0` download URLs, and note that both `cloud-init.yml` and `bastion-cloud-init.yml` install the `.deb`).
   - Add a dedicated `## Holdback: 2026.12.2+ (TUN-11732)` section AFTER `## Previous known-good pin` (so `cur_section` and `prev_section` `awk` slices in `cloudflared-pin-staleness.test.sh` remain unambiguous) recording why `2026.12.2` is held until `soleur-bastion` allows `api.cftunnel.com:443` and linking the follow-up issue number.
   - Update `## Version-scoped claim register` rows (`e.g. 2026.12.0`, `Re-stamped at the 2026.12.0 bump`).
   - Update `.github/workflows/scheduled-inngest-health.yml` remediation prose (`CLOUDFLARED_VERSION="2026.12.0"`).
   - Update `scripts/encryption-posture-ledger.json` `enforced_at` strings on the `web-2 cloudflared connector` and `bastion cloudflared connector` connections (`pinned cloudflared 2026.12.0 .deb`), leaving `pqc_evidence` historical live-measurement paragraphs untouched.
6. **Step 7 — File the tracked follow-up issue (CTO T4):** Create a GitHub issue (`--label domain/engineering --label priority/p2-medium --label type/chore --milestone "Post-MVP / Later"`) tracking conditional `api.cftunnel.com:443` bastion egress + `2026.12.2+` upgrade before the `2027-01-17` 45-day `rule-audit.yml` trip point, and reference its issue number in `cloudflared.provenance.md` `## Holdback: 2026.12.2+ (TUN-11732)`.
7. **Step 8 — Verify all affected offline gates and host-template budgets:** Run all verification suites listed in Acceptance Criteria AC1–AC6.

## Files to Edit

1. `apps/web-platform/infra/cloudflared.provenance.md` — rotate `## Previous known-good pin` to `2026.10.4`; update header table (`Pinned version`, `Upstream release date`, `Capture date (UTC)`), intro site count (`13 sites in 11 workflows: 6 env-form pairs + 7 call-site literals`), Go `1.27.4` note, `## Current pin` (`2026.12.0` tag, binary sha, `.deb` sha, download URLs), add `## Holdback: 2026.12.2+ (TUN-11732)` after `## Previous known-good pin`, and update `## Version-scoped claim register`.
2. `apps/web-platform/infra/cloud-init.yml` — update `CLOUDFLARED_VERSION` and `CLOUDFLARED_SHA256` to `2026.12.0` + `.deb` sha256 `463f9762...`.
3. `apps/web-platform/infra/bastion-cloud-init.yml` — update `/usr/local/sbin/bastion-connector.sh install <ver> <deb-sha256>` inside the `%{ if bastion_tunnel_connector ~}` block to `2026.12.0` + `463f9762...`.
4. `.github/actions/cf-tunnel-ssh-bridge/action.yml` — update `cloudflared-version` input description (`e.g. 2026.12.0`) and inline Go-version comment (`# 2026.12.0 (Go 1.27.4) ...`).
5. `.github/actions/cf-tunnel-registry-bridge/action.yml` — update `cloudflared-version` input description (`e.g. 2026.12.0`) and inline Go-version comment (`# 2026.12.0 (Go 1.27.4) ...`).
6. `.github/workflows/apply-web-platform-infra.yml` — update canonical env pair (`CLOUDFLARED_VERSION`/`CLOUDFLARED_SHA256`) and call-site literal pair (`cloudflared-version`/`cloudflared-sha256`) to `2026.12.0` + binary sha256 `55a73f40...`.
7. `.github/workflows/apply-deploy-pipeline-fix.yml` — update env pair (`CLOUDFLARED_VERSION`/`CLOUDFLARED_SHA256`) to `2026.12.0` + binary sha256 `55a73f40...`.
8. `.github/workflows/build-inngest-bootstrap-image.yml` — update call-site literal pair (`cloudflared-version`/`cloudflared-sha256`) to `2026.12.0` + binary sha256 `55a73f40...`.
9. `.github/workflows/build-inngest-config-bundle.yml` — update call-site literal pair (`cloudflared-version`/`cloudflared-sha256`) to `2026.12.0` + binary sha256 `55a73f40...`.
10. `.github/workflows/git-data-cutover.yml` — update env pair (`CLOUDFLARED_VERSION`/`CLOUDFLARED_SHA256`) to `2026.12.0` + binary sha256 `55a73f40...`.
11. `.github/workflows/iron-proxy-image-mirror.yml` — update both call-site literal pairs (`cloudflared-version`/`cloudflared-sha256`, 2 sites) to `2026.12.0` + binary sha256 `55a73f40...`.
12. `.github/workflows/jump-dial-probe.yml` — update env pair (`CLOUDFLARED_VERSION`/`CLOUDFLARED_SHA256`) to `2026.12.0` + binary sha256 `55a73f40...`.
13. `.github/workflows/registry-zot-inventory.yml` — update call-site literal pair (`cloudflared-version`/`cloudflared-sha256`) to `2026.12.0` + binary sha256 `55a73f40...`.
14. `.github/workflows/reusable-release.yml` — update call-site literal pair (`cloudflared-version`/`cloudflared-sha256`) to `2026.12.0` + binary sha256 `55a73f40...`.
15. `.github/workflows/workspaces-luks-cutover.yml` — update env pair (`CLOUDFLARED_VERSION`/`CLOUDFLARED_SHA256`) to `2026.12.0` + binary sha256 `55a73f40...`.
16. `.github/workflows/workspaces-luks-verify.yml` — update env pair (`CLOUDFLARED_VERSION`/`CLOUDFLARED_SHA256`) to `2026.12.0` + binary sha256 `55a73f40...`.
17. `.github/workflows/scheduled-inngest-health.yml` — update remediation prose (`CLOUDFLARED_VERSION="2026.12.0"`) per CTO T3.
18. `scripts/encryption-posture-ledger.json` — update `enforced_at` version text (`pinned cloudflared 2026.12.0 .deb`) on both web-2 and bastion connector rows per CTO T3 (`pqc_evidence` untouched).

**Files to Create:** None.

## Technical Considerations

### Host Replace, Terraform Plan, and Lockfile Impact (Verified per `#14782` Ask)

- **Web hosts (`hcloud_server.web["web-1"]`, `hcloud_server.web["web-2"]`):** `apps/web-platform/infra/server.tf` (`lifecycle { ignore_changes = [user_data, ssh_keys, image, placement_group_id] }`) ignores `user_data`. Editing `apps/web-platform/infra/cloud-init.yml` causes **zero Terraform plan diff** on any running web host. Fresh cattle births and the next `web-host-replace` on `web-2` will install `cloudflared 2026.12.0`. Note: upstream `2026.10.6` (`TUN-11048`) makes `cloudflared service install` enable `cloudflared-update.timer`; verified in `cloudflare/cloudflared` `postinst.sh` + `cmd/cloudflared/updater/update.go:140,296-299` that `.deb` installs create `/usr/local/etc/cloudflared/.installedFromPackageManager`, so `cloudflared update` refuses to self-update and returns `0` — pinned `web-2` will not drift off `2026.12.0`.
- **Dedicated bastion (`hcloud_server.bastion`):**
  - `apps/web-platform/infra/bastion.tf` pins `lifecycle { ignore_changes = [ssh_keys] }` — `user_data` is **not** ignored.
  - Because `var.tunnel_connector_holders` (`apps/web-platform/infra/variables.tf`) is `["web-2", "bastion"]`, `local.bastion_tunnel_connector` is `true`, so editing the `bastion-connector.sh install` line inside `%{ if bastion_tunnel_connector ~}` changes `local.bastion_user_data`.
  - **Per-merge push-apply (`apply-web-platform-infra.yml`):** Verified end-to-end across Stage 1 (non-SSH targeted plan/apply) and Stage 2 (post-bridge SSH `terraform_data` targeted plan/apply): `hcloud_server.bastion` is in `tests/scripts/lib/bastion-resources.txt` (`OPERATOR_APPLIED_EXCLUSIONS`, enforced by `terraform-target-parity.test.ts`), `tunnel.tf` references only `local.bastion_private_ip` and `local.bastion_connector_origins` (never `hcloud_server.bastion`), zero `terraform_data` resources reference any of the 18 edited files, and `hcloud_server.web` ignores `user_data`. Result on merge: **clean `0 to add, 0 to change, 0 to destroy` no-op**, while Stage 2's `CF Tunnel SSH bridge` immediately smoke-tests the new `2026.12.0` binary live over `ssh.soleur.ai`. (`.github/workflows/apply-deploy-pipeline-fix.yml` does not trigger on these files.)
  - **Untargeted drift detection (`scheduled-terraform-drift.yml`, open issue `#10835`):** Twice-daily full-root `terraform plan -detailed-exitcode` will list `hcloud_server.bastion` `user_data` changed (`-/+` must be replaced) until the next routine `bastion-host-replace`. Per CTO ruling T2, this is accepted without an immediate bastion replace because both live connectors (`web-2` and `bastion`) run compliant `2026.10.4` (`>= 2026.10.2` floor, `PostQuantumStrict`).
  - **Next `bastion-host-replace` compatibility (CTO T4):** `2026.12.0` predates `TUN-11732`, so `soleur-cloudflared.service` (`User=cloudflared`, `Environment=TUNNEL_POST_QUANTUM=true`) dials `198.41.192.0/24, 198.41.200.0/24` on `tcp/udp 7844` directly with zero `api.cftunnel.com:443` call, preserving `soleur-bastion`'s existing nftables ruleset.
  - **Lockfiles & R11 freeze:** `bastion-jump-inputs.lock` (`jump_targets`, `ssh_source_ip`) and `bastion-connector-origins.lock` are **unchanged** (`bastion.test.sh` `JUMP` and `R11` freeze checks are unaffected; `local.jump_holder` is `"web-1"` in `apps/web-platform/infra/tunnel.tf`, so R11 is also inert).
  - **Raw-script & template-expression guards (`bastion.test.sh`):** No template `${...}` expressions, directives (`%{ if ... ~}`), or raw `write_files` scripts are added or altered — only literal version + sha256 arguments on the single `bastion-connector.sh install` command line.
- **Byte budgets (`user_data` & workflow size):**
  - `2026.10.4` → `2026.12.0` is 9 bytes → 9 bytes (`0 B` raw delta) and 64-hex → 64-hex (`0 B` raw delta). `cloud-init-user-data-size.test.ts` (Hetzner 32,768 B `base64gzip` cap) and `bastion.test.sh` `BUDGET` vary by only a few bytes of gzip entropy; both suites are run explicitly to verify headroom.
  - `.github/workflows/apply-web-platform-infra.yml` stands at `458,062` bytes vs `488,000` B per-file ceiling (`485,000` B re-arm; `490,000` B shared gate in `plugins/soleur/test/workflow-file-size.test.ts`) = `26,938` B headroom to re-arm, `0 B` net delta.
- **CI bridges & Go >= 1.24 PQC co-invariant:** `cloudflared 2026.12.0` is compiled with `go 1.27.4` (`>= Go 1.24`, ADR-343), preserving default `X25519MLKEM768` KEX on `cloudflared access tcp` (`cmd/cloudflared/access/` unchanged) and `TUNNEL_POST_QUANTUM=true` (`PostQuantumStrict`: `[X25519MLKEM768, P256Kyber768Draft00]`) on `cloudflared tunnel run`. Bridge argv flags and `unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` remain byte-identical (`bridge-run-bodies.test.sh`, `cloudflare-pqc-guard.test.sh`).
- **Downtime:** Zero merge-time downtime (`hcloud_server.web` ignores `user_data`; `hcloud_server.bastion` excluded from per-merge apply; no host replace dispatched per CTO T2).

### Research Insights — `cloudflared-pin-staleness.test.sh` Formatting Invariants

Five strict regex contracts verified directly in `apps/web-platform/infra/cloudflared-pin-staleness.test.sh` that implementers must preserve verbatim:

1. **`## Previous known-good pin` `prev_ver`:** Extracted by `grep -oE '\([0-9]+\.[0-9]+\.[0-9]+\)' | tr -d '()' | head -1`. Keep `(2026.10.4)` as the FIRST parenthesized `X.Y.Z` in that section (no `(1.27.3)` or `(2026.12.2)` before it).
2. **Header table `Capture date (UTC)`:** Matched with exact single spaces around `|`: `Capture date (UTC) | **2026-12-27**` (no column-alignment padding; UTC date must not be in the future).
3. **`## Current pin` first bold semver & backticked sha cells:** `prov_ver` reads the first `**X.Y.Z**` (`Release tag: **2026.12.0**`), and asset rows require ``| cloudflared-linux-amd64 | `<64-hex>` `` and ``| cloudflared-linux-amd64.deb | `<64-hex>` ``. Place `## Holdback: 2026.12.2+ (TUN-11732)` in its own `## ` section AFTER `## Previous known-good pin`.
4. **`cloud-init.yml` & `bastion-cloud-init.yml` line shapes:** `CLOUDFLARED_VERSION="2026.12.0"` and `CLOUDFLARED_SHA256="<64-hex>"` must have no trailing comments/spaces; `bastion-cloud-init.yml` must remain a single line `/usr/local/sbin/bastion-connector.sh install 2026.12.0 <64-hex> > $D 2>&1 || _emit ...` with single spaces.
5. **`cloudflare-pqc-guard.test.sh` positive co-invariant lines:** `cloudflared.provenance.md` lines containing `Go >= 1.24`, `X25519MLKEM768`, and `TUNNEL_POST_QUANTUM=true` must remain free of negation tokens (`not required`, `no longer required`, `deprecated`, `do not use`).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly — every failure mode is management-plane-only and fail-closed (`sha256sum -c` aborts CI bridges before any prod contact; `cloud-init.yml` aborts fresh cattle boot at `cloudflared_checksum` fatal; `bastion-cloud-init.yml` logs `tunnel_connector_install` or `tunnel_connector_start` warning while `web-2` continues serving the tunnel; live `web-2` and `bastion` are untouched on merge). `app.soleur.ai` is a direct Cloudflare-proxied A record (`apps/web-platform/infra/dns.tf`) and never traverses the tunnel.
- **If this leaks, the user's data / workflow / money is exposed via:** no new exposure vector — only public release version strings and SHA-256 digests of upstream GitHub release assets are edited; no secret, credential, firewall rule, or serving surface is added or altered.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Routine freshness bump of an already-pinned public upstream client binary (`2026.10.4` -> `2026.12.0`, above `2026.10.2` floor, zero bastion egress change); worst-case defect is a loud, fail-closed CI bridge abort or deferred cattle boot warning with zero user-serving impact.
- *Scope-out override:* `threshold: none, reason: the diff touches apps/web-platform/infra and deploy/release workflows (sensitive paths) exclusively to bump public cloudflared release tags and sha256 digests to 2026.12.0, whose worst-case failure is a fail-closed CI bridge abort or deferred cattle boot error with zero reach into user data, workspaces, or app.soleur.ai serving traffic.`

## Observability

```yaml
liveness_signal:
  what:            "Offline pin freshness + coherence gate (cloudflared-pin-staleness.test.sh) + .github/ pin parity census (cloudflared-compliance-probe.sh / terraform-target-parity.test.ts) + 15-min live connector version-floor & count census (tunnel-connector-census.sh)"
  cadence:         "Per-PR & main push (infra-validation.yml deploy-script-tests shard 4/4, ci.yml); 1st & 15th monthly (rule-audit.yml); every 15 min for live connectors (scheduled-inngest-health.yml)"
  alert_target:    "CI status check failure on PR/main; GitHub issue labelled cloudflared-pin-drift + action-required (rule-audit.yml); ci/tunnel-connector-version & ci/tunnel-connector-drift + action-required (scheduled-inngest-health.yml)"
  configured_in:   "apps/web-platform/infra/cloudflared-pin-staleness.test.sh, scripts/cloudflared-compliance-probe.sh, plugins/soleur/test/terraform-target-parity.test.ts (Guard 1), .github/workflows/rule-audit.yml (Detect cloudflared pin staleness), .github/workflows/scheduled-inngest-health.yml (tunnel connector census)"

error_reporting:
  destination:     "GitHub Actions workflow step logs + Sentry (soleur-boot-emit cloudflared_checksum fatal on fresh web boot; tunnel_connector_install / tunnel_connector_start warning on fresh bastion boot)"
  fail_loud:       "cloudflared-pin-staleness.test.sh exits 10 (drift) or 2 (detector failure); cloudflared-compliance-probe.sh prints named verdicts (PINS_DRIFT / PINS_BELOW_FLOOR / PINS_HALF_PAIR / PINS_DANGLING_REF / PINS_VACUOUS) and exits non-zero; bridge & cloud-init sha256sum -c aborts fail-closed"

failure_modes:
  - mode:          "Partial pin bump leaves any .github/ workflow or composite action on 2026.10.4"
    detection:     "terraform-target-parity.test.ts Guard 1 census + scripts/cloudflared-compliance-probe.sh (PINS_DRIFT) — layer: per-PR CI gate (ci.yml) + offline probe"
    alert_route:   "Required CI failure on PR"
  - mode:          "Bare binary sha256 accidentally pasted into cloud-init.yml or bastion-cloud-init.yml (or vice versa)"
    detection:     "cloudflared-pin-staleness.test.sh §3 distinct-sha assertion + §8 .deb parity checks (exit 10) + sha256sum -c on boot/bridge — layer: per-PR CI gate (infra-validation.yml) + runtime checksum verification"
    alert_route:   "deploy-script-tests (4/4) failure / Sentry boot fatal"
  - mode:          "soleur-cloudflared.service fails startup on a future bastion-host-replace (e.g. blocked egress or bad binary)"
    detection:     "bastion-cloud-init.yml emits tunnel_connector_install / tunnel_connector_start Sentry warning + 15-min scheduled-inngest-health.yml tunnel-connector-census.sh detects connector count drop (2 -> 1) — layer: boot Sentry event + 15-min scheduled census"
    alert_route:   "Sentry boot warning + ci/tunnel-connector-drift action-required issue"
  - mode:          "Capture date ages past 60 days or 2026.12.0 ages past 45 days (2027-01-17) / >= 5 releases behind"
    detection:     "cloudflared-pin-staleness.test.sh MAX_AGE_DAYS=60 (exit 10) + rule-audit.yml Detect cloudflared pin staleness poll — layer: per-PR CI gate + scheduled workflow (note: #13285 tracks rule-audit label filing defect)"
    alert_route:   "deploy-script-tests (4/4) failure / cloudflared-pin-drift action-required issue"
  - mode:          "Go toolchain regression (< 1.24) breaks default X25519MLKEM768 or TUNNEL_POST_QUANTUM=true"
    detection:     "cloudflare-pqc-guard.test.sh static co-invariant check + scheduled-inngest-health.yml classify_conn_pqc (pqc_verdict != pq_strict) + weekly probe-pqc-compliance.sh — layer: per-PR CI gate + 15-min live census + weekly TLS probe"
    alert_route:   "CI failure / ci/tunnel-connector-pqc action-required issue"

logs:
  where:           "GitHub Actions run logs (infra-validation.yml, ci.yml, rule-audit.yml, scheduled-inngest-health.yml); web-2 journald via Vector -> Better Stack Logs (source 2457081); soleur-bastion runs no Vector/journald shipper — boot-stage events go to Sentry and narrow structured events (bastion-kernel-marker.service, bastion-jump-log.service) POST to Better Stack Logs (soleur-bastion-logs-prd)"
  retention:       "GitHub Actions 90d; Better Stack Logs 90d; Sentry per project retention"

discoverability_test:
  command:         bash scripts/cloudflared-compliance-probe.sh
  expected_output: "PINS_OK"
```

## Encryption Posture

(Triggered by `cloud-init.*\.ya?ml$` in `## Files to Edit`; no new persistent store or new cross-component connection is introduced — existing tunnel connections retain their verified posture with `cloudflared` bumped to `2026.12.0` / `go 1.27.4`.)

```yaml
at_rest:
  - store:            cloudflare_zero_trust_tunnel_cloudflared.web.tunnel_token (R2 Terraform state + host env files + Hetzner user_data metadata)
    mechanism:        provider-managed: Cloudflare-issued tunnel credential stored in R2 Terraform state backend (existing, unchanged by this bump), root-owned host files (web-2: cloudflared systemd unit/token; soleur-bastion: /etc/soleur/bastion-tunnel.env mode 0640 root:cloudflared per bastion-cloud-init.yml), and Hetzner user_data metadata / /var/lib/cloud/instance/user-data.txt
    evidence:         apps/web-platform/infra/tunnel.tf (cloudflare_zero_trust_tunnel_cloudflared.web), apps/web-platform/infra/bastion.tf (bastion_tunnel_token_env_b64), apps/web-platform/infra/bastion-cloud-init.yml (/etc/soleur/bastion-tunnel.env)
    defends_against:  unauthorized unprivileged-user read on host; R2 bucket access controls on Terraform state
    does_not_defend:  compromised Terraform state reader, root or cloudflared-group compromise on soleur-bastion, or Hetzner metadata service access by root (documented in bastion.tf and scripts/encryption-posture-ledger.json)
    disclosed_as:     not-publicly-claimed
    live_verification: available — connector registration and PQ feature flags verified every 15 min via scripts/tunnel-connector-census.sh

in_transit:
  - connection:        web-2 & bastion cloudflared connectors -> Cloudflare edge (soleur-web-platform tunnel)
    enforced_at:       apps/web-platform/infra/cloud-init.yml (pinned 2026.12.0 .deb + sha256sum -c), apps/web-platform/infra/bastion-cloud-init.yml (bastion-connector.sh install 2026.12.0), apps/web-platform/infra/soleur-host-bootstrap.sh (10-post-quantum.conf Environment=TUNNEL_POST_QUANTUM=true)
    tls:               TLS 1.3 PostQuantumStrict (X25519MLKEM768 / P256Kyber768Draft00 only, no classical fallback, over QUIC UDP/7844 or HTTP/2 TCP/7844; Go 1.27.4 >= 1.24, verified in cloudflare/cloudflared@2026.12.0 crypto/curves.go)
    cert_verification: on
    does_not_defend:   Cloudflare edge termination (disclosed processor); compromised connector host or leaked tunnel token; private-net zot :5000 cleartext leg tracked under #14368
    disclosed_as:      not-publicly-claimed
  - connection:        GitHub Actions CI bridges (cf-tunnel-ssh-bridge, cf-tunnel-registry-bridge) -> Cloudflare Access edge
    enforced_at:       .github/actions/cf-tunnel-ssh-bridge/action.yml and .github/actions/cf-tunnel-registry-bridge/action.yml (sha256-verified 2026.12.0 binary + unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM before cloudflared access tcp)
    tls:               TLS 1.3 with default X25519MLKEM768 hybrid PQ KEX under Go 1.27.4 crypto/tls
    cert_verification: on
    does_not_defend:   compromised GitHub Actions runner or stolen CF Access service token
    disclosed_as:      not-publicly-claimed
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[issue #14782] Upstream has moved: pinned 2026.10.4, latest 2026.12.2 (released 2026-12-17). So use \"Bump procedure\" in `apps/web-platform/infra/cloudflared.provenance.md`, not the \"pin unchanged\" refresh. Do not only re-stamp the date." | Proposed Solution Steps 1–6; Files to Edit #1–16; AC1–AC5 (bumped to `2026.12.0`, the newest `2026.12.x` release compatible with `soleur-bastion`'s nftables egress per CTO T4) | mapped |
| 2 | "[issue #14782] A bump may change what the hosts run at their next replace or apply; check that in the plan before merging." | Technical Considerations §Host Replace, Terraform Plan, and Lockfile Impact; CTO rulings T2 & T4 (`decision-challenges.md`); AC7, AC8 | mapped |
| 3 | "[issue #14782] `deploy-script-tests (4/4)` of `infra-validation.yml` is red on `main` since 2026-12-27 00:00 UTC... `apps/web-platform/infra/cloudflared-pin-staleness.test.sh` exits 10" | Proposed Solution Step 8; AC1, AC6 | mapped |
| 4 | "[brief] refresh the cloudflared pin provenance sidecar per apps/web-platform/infra/cloudflared.provenance.md section 'Bump procedure' (2026.10.4 -> 2026.12.2)" | Proposed Solution Steps 1–8; Files to Edit #1–18; AC1–AC8 (target refined from `2026.12.2` to `2026.12.0` per CTO T4 after `TUN-11732` bastion incompatibility check; `#14782` title is `2026.12.x`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/web-platform/infra/cloudflared.provenance.md` (Steps 1, 6) | Asks 1, 3, 4 ("use \"Bump procedure\" in `apps/web-platform/infra/cloudflared.provenance.md`") | asked |
| 11 `.github/workflows/*.yml` pin files (Files #6–16, Step 4) | Asks 1, 4 (§Bump procedure step 4: "Update every `.github/` pin site together") | asked |
| `.github/actions/cf-tunnel-{ssh,registry}-bridge/action.yml` `e.g.` claims (Files #4–5, Step 4) | Asks 1, 4 (§Bump procedure step 4: "Both `e.g.` claim comments in the two composite actions move with the bump") | asked |
| `apps/web-platform/infra/cloud-init.yml` & `apps/web-platform/infra/bastion-cloud-init.yml` (Files #2–3, Step 5) | Asks 1, 2, 4 (§Bump procedure step 5: "Update the two `.deb` install pairs outside `.github/`") | asked |
| `.github/actions/cf-tunnel-{ssh,registry}-bridge/action.yml` inline Go-version comments (`Go 1.27.4`), `.github/workflows/scheduled-inngest-health.yml` remediation prose, and `scripts/encryption-posture-ledger.json` `enforced_at` (Files #4–5, #17–18) | — | inferred — justification: CTO ruling T3 (2026-12-27) requires keeping active config-describing prose and operational remediation text truthful to the committed `2026.12.0` / `Go 1.27.4` pin instead of leaving stale `2026.10.4` / `Go 1.27.3` claims in files already touched or describing `cloud-init.yml` / `bastion-cloud-init.yml`. |
| `## Holdback: 2026.12.2+ (TUN-11732)` note in `cloudflared.provenance.md` + tracked follow-up issue (Step 7, AC8) | Ask 2 ("A bump may change what the hosts run at their next replace or apply; check that in the plan before merging.") | asked |

### Split Assessment

- Subsystems touched: 3 — `.github`, `apps/web-platform`, `scripts`
- Planned files: 18 | Estimated changed lines: ~70
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 — Staleness & coherence gate passes:** `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh` exits `0` (`>= 19` assertions passed, `0 failed`), confirming `Pinned version` = `2026.12.0`, `Capture date (UTC)` = `2026-12-27`, distinct 64-hex binary and `.deb` sha256s matching real `2026.12.0` downloads, release URLs at `2026.12.0`, `## Previous known-good pin` rotated to `2026.10.4` (`ae5e8add...`), both composite-action `e.g. 2026.12.0` claims updated, both `.deb` cloud-init install pairs equal to `2026.12.0` + `.deb` sha256, and `## Holdback: 2026.12.2+ (TUN-11732)` documented after `## Previous known-good pin`.
- [ ] **AC2 — Live asset hashes verified before commit:** Both `https://github.com/cloudflare/cloudflared/releases/download/2026.12.0/cloudflared-linux-amd64` (`55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef`, 64-hex) and `https://github.com/cloudflare/cloudflared/releases/download/2026.12.0/cloudflared-linux-amd64.deb` (`463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d`, 64-hex) are re-downloaded and hashed via `curl -sSfL <url> | sha256sum` during implementation; Go toolchain version of `2026.12.0` (`go 1.27.4`) is `>= 1.24` (ADR-343).
- [ ] **AC3 — All `.github/` pin sites coherent & above advisory floor:** `bash scripts/cloudflared-compliance-probe.sh` exits `0` and prints `PINS_OK` with `version=2026.12.0 floor=2026.10.2 sha256=55a73f40dfac…` (`sites=50`); `bun test plugins/soleur/test/terraform-target-parity.test.ts` passes with `0` failures.
- [ ] **AC4 — Zero residual `2026.10.4` or superseded sha256s in `.github/`, `apps/`, and `scripts/` active pin/prose sites (self-grep-safe scope):**
  - `git grep -n "ae5e8add7884b0531d66bbca4570d1de491ff6da51e4ebe7eb160cdf241d9e42" -- .github/ apps/ scripts/` matches ONLY `apps/web-platform/infra/cloudflared.provenance.md` (`## Previous known-good pin`).
  - `git grep -n "3d73cd9f085de5a947fce8a72d0acc34a6a18cb23f369549b1cd0efc51121e98" -- .github/ apps/ scripts/` matches ONLY `apps/factory-runner/host/bootstrap.sh` (out of scope per CTO T1).
  - `git grep -n "2026\.10\.4" -- .github/` returns 0 hits.
- [ ] **AC5 — PQC, encryption-posture, census, token-drift, and bridge invariants stay green:**
  - `bash plugins/soleur/test/cloudflare-pqc-guard.test.sh` exits `0`
  - `python3 scripts/lint-encryption-posture.py` exits `0` (`0 failing checks -> PASS`)
  - `bash scripts/lint-encryption-posture.test.sh` exits `0`
  - `bash plugins/soleur/test/pqc-provider-probe.test.sh` exits `0`
  - `bash scripts/tunnel-connector-census.test.sh` exits `0`
  - `bash scripts/check-cloudflare-token-drift.test.sh` exits `0`
  - `bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` exits `0`
  - `bun test plugins/soleur/test/workflow-file-size.test.ts` passes
- [ ] **AC6 — Cloud-init user_data budgets, host coherence & bastion invariants stay green:**
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` passes (`0` failures)
  - `bash apps/web-platform/infra/bastion.test.sh` passes (`0` failures, `BUDGET` within 32,768 B cap, `SETTLE`/`CONNECTOR`/`JUMP`/`R11` green; ~2m24s measured)
  - `bash tests/scripts/test-bastion-host-replace-workflow.sh` exits `0`
  - `bash tests/scripts/test-host-image-coherence-preflight.sh` exits `0`
- [ ] **AC7 — Host-replace & drift posture documented in PR body:** PR body includes `Closes #14782` (per `wg-use-closes-n-in-pr-body-not-title-to`) and explicitly states (per CTO T2 + T4) that merge performs zero host mutations (`hcloud_server.web` ignores `user_data`; `hcloud_server.bastion` is in `OPERATOR_APPLIED_EXCLUSIONS`), live `web-2` and `bastion` remain compliant on `2026.10.4` until their next routine replace, untargeted drift issue `#10835` will include `hcloud_server.bastion` `user_data` until then, and `2026.12.2` is held back for `TUN-11732` (`api.cftunnel.com:443`) under the follow-up issue from AC8.
- [ ] **AC8 — Follow-up issue filed for `2026.12.2+` bastion egress (`TUN-11732`):** A GitHub issue is created (`gh issue create --label domain/engineering --label priority/p2-medium --label type/chore --milestone "Post-MVP / Later"`) tracking conditional `api.cftunnel.com:443` egress for `skuid cloudflared` in `bastion-egress.sh` / `lib/bastion-lint.py` / `bastion.test.sh` / `bastion-runcmd-rehearsal.test.sh` + bumping `cloudflared` to `2026.12.2+` before `2027-01-17` (when `2026.12.0` reaches 45 days old in `rule-audit.yml`), and its issue number is linked in `apps/web-platform/infra/cloudflared.provenance.md` `## Holdback: 2026.12.2+ (TUN-11732)`.

## Test Scenarios

- **[unit] Pin freshness & coherence gate:** Given all 18 files updated to `2026.12.0` with `Capture date (UTC)` = `2026-12-27`, `## Previous known-good pin` rotated to `2026.10.4`, and `## Holdback: 2026.12.2+ (TUN-11732)` placed after `## Previous known-good pin`, when running `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh`, then all `>= 19` assertions pass and exit code is `0`.
- **[unit] `.github/` census & compliance floor:** Given all 13 concrete pin pairs across 11 workflows updated to `2026.12.0` + `55a73f40...`, when running `bash scripts/cloudflared-compliance-probe.sh`, then stdout prints `PINS_OK sites=50 version=2026.12.0 floor=2026.10.2 sha256=55a73f40dfac…` and exit code is `0`; and when running `bun test plugins/soleur/test/terraform-target-parity.test.ts`, then Guard 1 census + mutation battery pass.
- **[unit] PQC co-invariant, encryption posture & census suites:** Given `cloudflared.provenance.md` naming `Go >= 1.24` (`Go 1.27.4`), both bridge `action.yml` files preserving `unset GODEBUG ...` and no `--post-quantum`, `scheduled-inngest-health.yml` remediation prose updated, and `scripts/encryption-posture-ledger.json` `enforced_at` updated, when running `bash plugins/soleur/test/cloudflare-pqc-guard.test.sh`, `python3 scripts/lint-encryption-posture.py`, `bash scripts/lint-encryption-posture.test.sh`, `bash plugins/soleur/test/pqc-provider-probe.test.sh`, `bash scripts/tunnel-connector-census.test.sh`, and `bash scripts/check-cloudflare-token-drift.test.sh`, then all exit `0`.
- **[unit] Cloud-init, bastion user_data budgets & replace/coherence guards:** Given `cloud-init.yml` and `bastion-cloud-init.yml` updated to `2026.12.0` + `.deb` sha256 `463f9762...`, when running `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`, `bash apps/web-platform/infra/bastion.test.sh`, `bash tests/scripts/test-bastion-host-replace-workflow.sh`, `bash tests/scripts/test-host-image-coherence-preflight.sh`, and `bun test plugins/soleur/test/workflow-file-size.test.ts`, then all pass within their byte caps and structural invariants.
- **[integration] SSH bridge execution harness:** Given `.github/actions/cf-tunnel-ssh-bridge/action.yml` updated for `e.g. 2026.12.0` and `Go 1.27.4`, when running `bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`, then all bridge execution rows pass with `0` failures.
- **[unit] Residual sweep verification (self-grep-safe):** Given the completed edit set, when running `git grep -n "2026\.10\.4" -- .github/`, then stdout is empty; when running `git grep -n "ae5e8add7884b0531d66bbca4570d1de491ff6da51e4ebe7eb160cdf241d9e42" -- .github/ apps/ scripts/`, then only `apps/web-platform/infra/cloudflared.provenance.md` matches; when running `git grep -n "3d73cd9f085de5a947fce8a72d0acc34a6a18cb23f369549b1cd0efc51121e98" -- .github/ apps/ scripts/`, then only `apps/factory-runner/host/bootstrap.sh` matches.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed (CTO agent, 2026-12-27)
**Assessment:** Routine 60-day freshness bump following `cloudflared.provenance.md` §Bump procedure, retargeted from `2026.12.2` to `2026.12.0` after upstream source audit uncovered `TUN-11732`'s mandatory `api.cftunnel.com:443` startup bootstrap conflicting with `soleur-bastion`'s `output { policy drop; }` nftables. Technical forks T1 (`apps/factory-runner/` out of scope), T2 (defer live host rollout to next routine replace; zero merge-time mutation; document expected `#10835` bastion `user_data` drift), T3 (update active config-describing prose followers in lockstep while preserving historical `pqc_evidence` and synthetic test fixtures), and T4 (pin `2026.12.0`, document `TUN-11732` holdback, file dedicated follow-up issue for `api.cftunnel.com:443` bastion egress + `2026.12.2+` upgrade) ruled and persisted in `knowledge-base/project/specs/feat-one-shot-14782-cloudflared-pin-2026-12-2/decision-challenges.md`. No other domains (Product, Marketing, Legal, Finance, Sales, Support, Operations) are impacted: zero UI/copy changes, zero new vendor/cost/sub-processor, zero firewall-policy change, zero regulated-data surface changes.

## Open Code-Review Overlap

None — per-file `jq` query across open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) returned zero issues naming any of the 18 planned file paths.

## Out of Scope

- **`api.cftunnel.com:443` bastion egress + `2026.12.2+` upgrade (CTO T4):** Widening `soleur-bastion` nftables for `skuid cloudflared` (`bastion-egress.sh`, `lib/bastion-lint.py`, `bastion.test.sh`, `bastion-runcmd-rehearsal.test.sh`, SNI residual review) is tracked by the dedicated follow-up issue created in AC8 (target: before `2027-01-17`).
- **`#13285` (`rule-audit.yml` label description > 100 chars):** Pre-existing bug explaining why `rule-audit.yml` did not file a drift issue automatically; tracked independently by `#13285`.
- **`apps/factory-runner/host/bootstrap.sh` & `apps/factory-runner/host/host.test.sh`:** Unprovisioned (`runner_stage = "none"`, `runner_enabled = false`), uncoupled from `cloudflared.provenance.md`, and compliant at `2026.10.4` (CTO ruling T1). Follow-up alignment belongs with A2 birth readiness or a dedicated freshness-gate enrollment issue.
- **Live host replaces (`web-host-replace` / `bastion-host-replace`):** Both live connectors (`web-2`, `bastion`) remain compliant on `2026.10.4` (`>= 2026.10.2`, `PostQuantumStrict`); deferred to next routine replace (CTO ruling T2).
- **Synthetic test fixtures naming `"2026.10.4"`:** `apps/web-platform/infra/bastion-connector.test.sh`, `apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh`, `scripts/tunnel-connector-census.test.sh`, `tests/scripts/test-web1-mgmt-failover-gate.sh` test the `2026.10.2` floor with an arbitrary above-floor version string.

## Dependencies & Risks

- **Risk — Short `rule-audit.yml` runway on `2026.12.0` (~21 days):** `2026.12.0` was released `2026-12-03`, so `rule-audit.yml`'s 45-day release-age check will trip on `2027-01-17` (and `>= 5` releases behind if Cloudflare cuts 3 more releases first). *Mitigation:* AC8 files a tracked `priority/p2-medium` issue targeting `api.cftunnel.com:443` bastion egress + `2026.12.2+` upgrade before `2027-01-17`.
- **Risk — Mixing binary vs `.deb` sha256:** Pasting the bare binary sha256 into `cloud-init.yml` or `bastion-cloud-init.yml` (or the `.deb` sha256 into `.github/workflows/`) would break boot/bridge downloads. *Mitigation:* `cloudflared-pin-staleness.test.sh` asserts distinctness between binary and `.deb` sha256s and pins `.github/` to binary sha256 while pinning `cloud-init.yml` + `bastion-cloud-init.yml` to `.deb` sha256.
- **Risk — Untargeted drift noise on `#10835`:** `hcloud_server.bastion` does not ignore `user_data`, so `scheduled-terraform-drift.yml` will report `hcloud_server.bastion` `user_data` diff until the next routine `bastion-host-replace`. *Mitigation:* Accepted per CTO ruling T2 and documented explicitly in PR body so `#10835` triage distinguishes intentional deferred rollout from unexpected drift.
- **Risk — Upstream release asset mutation:** Releases can theoretically be re-pushed. *Mitigation:* Re-run `curl -sSfL <url> | sha256sum` at implementation time against both `2026.12.0` URLs before editing (AC2).

## References & Research

- Issue: `#14782` (open); related `#13285` (open), `#10835` (open drift tracker), `#14368` (open), `#12867` (open), `#13770` (closed)
- Provenance sidecar: `apps/web-platform/infra/cloudflared.provenance.md` (§Bump procedure)
- Enforcement gates: `apps/web-platform/infra/cloudflared-pin-staleness.test.sh`, `scripts/cloudflared-compliance-probe.sh`, `plugins/soleur/test/terraform-target-parity.test.ts` (Guard 1), `plugins/soleur/test/cloudflare-pqc-guard.test.sh`, `apps/web-platform/infra/bastion.test.sh`, `plugins/soleur/test/cloud-init-user-data-size.test.ts`, `scripts/lint-encryption-posture.py`
- Upstream releases: [cloudflare/cloudflared 2026.12.0](https://github.com/cloudflare/cloudflared/releases/tag/2026.12.0) (published `2026-12-03T15:00:24Z`, `go 1.27.4`); [cloudflare/cloudflared 2026.12.2](https://github.com/cloudflare/cloudflared/releases/tag/2026.12.2) (held back for `TUN-11732`)
- Prior precedent: `knowledge-base/project/plans/archive/20261027-123548-2026-10-27-fix-cloudflared-emudhra-upgrade-plan.md`
- Decision rulings: `knowledge-base/project/specs/feat-one-shot-14782-cloudflared-pin-2026-12-2/decision-challenges.md`
