---
title: "infra(bastion): allow conditional api.cftunnel.com:443 egress for skuid cloudflared and upgrade cloudflared to 2026.12.2"
type: chore
date: 2026-12-29
slug: infra-bastion-cloudflared-egress-2026-12-2
branch: feat-one-shot-14823-bastion-cloudflared-egress
issue: 14823
closes: 14823
lane: cross-domain
priority: P2
domain: engineering
brand_survival_threshold: none
---

# infra(bastion): allow conditional api.cftunnel.com:443 egress for skuid cloudflared and upgrade cloudflared to 2026.12.2

## Enhancement Summary

**Deepened on:** 2026-12-29
**Sections enhanced:** 11 (`Research Insights`, `Proposed Solution`, `Implementation Phases`, `Infrastructure (IaC)`, `Downtime & Cutover`, `Architecture Decision (ADR/C4)`, `Guard Contract`, `Technical Considerations`, `Observability`, `Encryption Posture`, `Acceptance Criteria` / `Test Scenarios`)
**Research & review agents used:** `soleur:engineering:research:learnings-researcher`, `soleur:engineering:infra:terraform-architect`, `soleur:engineering:review:security-sentinel` (initial + re-review + §4.45 Verify-the-Negative), `soleur:engineering:cto` (T1–T5), `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:observability-coverage-reviewer`, `soleur:engineering:review:test-design-reviewer`, and `research` (§4.5 Scoped Advisor + §4.4 Precedent-Diff).

### Key Improvements

1. **Closed 3 P0 harness/lint/provenance defects before coding:** Fixed `cloudflared.provenance.md` bold-date & `## Version-scoped claim register` rules matching `cloudflared-pin-staleness.test.sh`; fixed `bastion.test.sh` Row 7 (`nft -c`) connector-OFF extraction regression + added connector-ON full-batch `nft -c`; closed the `@soleur_egress_cf_bootstrap` fallthrough in `bastion-lint.py` (non-`cloudflared` rules targeting `@set`), `insert`/`replace`/`create`/`elements =` smuggling, and `off_ok` non-script connector-OFF leak detection.
2. **Eliminated 5 concrete bash & rehearsal traps:** Switched `BATCH+=` from literal `\n` to a real embedded newline (`printf '%s'`); factored one `resolve_v4()` helper (preserving `eg13_mut`'s single `| sort -u || true` anchor); used distinct `SKIP-CF:` prefix (preventing `_km_s` / `km_reads` crosstalk and surfacing boot-time skips in `tunnel_connector_start`); tightened `bad_answer()` to canonical `0..255` non-leading-zero IPv4 (admitting `104.18.0.109` and test RFC 5737/2544 IPs while rejecting `>255`, leading zeros, RFC 6598, and `224–255`); and nailed C1 rehearsal mechanics (`$WORK/stub.py` on `$PFX.24`, CA `nameConstraints`, `:80`+`:443` neighbour liveness, pre/post-refresh capture, `$C-cf`/`$C-logs` teardown).
3. **Corrected Observability & merge blast-radius honesty:** Replaced invented layer tokens with canonical 7-layer citations; fixed Sentry project attribution (`web-platform` vs non-paging `bastion-identity`), `connector_census` GitHub-issue-only alerting, and `soleur-bastion`'s lack of Vector; documented all 6 push-triggered workflows matching `#14823`'s diff (including `web-platform-release.yml` container build/mirror/deploy on merge).

### New Considerations Discovered

- Phase 1 Step 2's earlier `skuid cloudflared` header-comment wording inside `bastion-egress.sh` would have tripped Guard 1 (`CONN_ART`) — replaced with a compact zero-`CONN_ART` clause saving connector-OFF `user_data` bytes.
- `scripts/encryption-posture-ledger.json` holds `2026.12.0` on **both** `web-2` and `bastion` rows, and `guards_pqc.py` forbids `.md` paths inside `enforced_at`.
- `model.c4` describes bastion egress in **both** the `bastion` container (`model.c4:600-605`) and the `bastion -> tunnel` edge (`model.c4:1336`).

## Stack Skills

- `soleur:typescript-node` (root `tsconfig.json` and Vitest/Bun infra tests)
- `soleur:nextjs-react` (`stack=nextjs`; `dirs=apps/web-platform`)

## Overview

Implement minimal, conditional `tcp/443` egress for `skuid cloudflared` on `soleur-bastion` to `api.cftunnel.com` (required by upstream `cloudflare/cloudflared >= 2026.12.2`, commit `4ca60cac` `TUN-11732`, whenever `TUNNEL_POST_QUANTUM=true` is set), harden the bastion egress linter, unit suite, and boot rehearsal accordingly, upgrade the repository-wide `cloudflared` pin from `2026.12.0` to `2026.12.2` (Go `1.27.5`, picking up `GO-2026-7037/7038/7039/7049/7051/7052`, `TUN-11733` TLS 1.3 minimum, and `TUN-11734` `X25519MLKEM768`-only strict curve list), remove the `2026.12.2+` holdback from `apps/web-platform/infra/cloudflared.provenance.md`, and update `ADR-327`, the C4 diagram (`model.c4` + `model.likec4.json`), and `scripts/encryption-posture-ledger.json` in the same PR.

Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed; no pre-existing `spec.md` on this branch).

## Problem Statement / Motivation

During `#14782` (merged via PR `#14817` on `2026-12-28T01:17:36Z`), upstream source inspection of `cloudflare/cloudflared@2026.12.2` established that commit `4ca60cac` (`TUN-11732`, `features/selector.go:132-136` and `supervisor/supervisor.go:171-189,216`) causes `TUNNEL_POST_QUANTUM=true` to unconditionally execute two HTTPS bootstrap calls on TCP/443 before opening tunnel port `7844`:

1. `GET https://api.cftunnel.com/v1/root-ca` (`bootstrap/root_ca.go:14`)
2. `POST https://api.cftunnel.com/v1/bootstrap` (`bootstrap/metadata.go:18`, `Authorization: Bearer <token>`)

There is no opt-out flag, and `supervisor.go` retries indefinitely until HTTP 200 (also re-calling `/v1/bootstrap` on region change).

On `soleur-bastion`, `/etc/soleur/bastion-nftables.conf` enforces `chain output { policy drop; }` and currently permits `meta skuid cloudflared` ONLY:

- `tcp dport 7844` to `{ 198.41.192.0/24, 198.41.200.0/24 }`
- `udp dport 7844` to `{ 198.41.192.0/24, 198.41.200.0/24 }`
- locked private origins `{ ${bastion_connector_origin_elems} }` (`10.0.1.10:22`, `10.0.1.10:9443`, `10.0.1.30:5000`)

TCP/443 from `skuid cloudflared` is dropped. Therefore, upgrading `cloudflared` to `2026.12.2` without adding conditional `api.cftunnel.com:443` egress would cause `soleur-cloudflared.service` to crash-loop on the next `bastion-host-replace`. Meanwhile, `#14782` pinned `2026.12.0` (published `2026-12-03T15:00:24Z`), whose 45-day release-age check in `.github/workflows/rule-audit.yml` will trip on **`2027-01-17`** (or sooner if Cloudflare publishes `>= 3` newer stable releases).

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issue/PR state (verified live 2026-12-29):** `#14823` is `OPEN` (`closedByPullRequestsReferences: []`); `#14782` is `CLOSED` by merged PR `#14817` (`2026-12-28T01:17:36Z`).
- **Collision pre-check (`collision-precheck.sh 14823`):** Only PR `#14925` (this branch's own 0-file WIP draft PR) and PR `#14902` (`#13918` bastion replace guard limits, 0 files under `apps/` or `.github/`, merely cites `#14823` as out-of-scope). No duplicate implementation exists.
- **Latest upstream release (verified live 2026-12-29 via `gh api repos/cloudflare/cloudflared/releases/latest` + live asset download `sha256sum`):**
  - Tag: **`2026.12.2`** (`published_at: 2026-12-17T17:26:42Z`, `go.mod`: `go 1.27.5 >= 1.24`). No newer stable release exists as of `2026-12-29`.
  - `cloudflared-linux-amd64` SHA-256: `758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2`
  - `cloudflared-linux-amd64.deb` SHA-256: `a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9`
  - Key upstream commits in `2026.12.0..2026.12.2`: `4ca60cac` (`TUN-11732`, unconditional `api.cftunnel.com:443` bootstrap under `TUNNEL_POST_QUANTUM=true`), `7a5ff58e` (`TUN-11733`, TLS 1.3 minimum for edge connections), `1f567a7b` (`TUN-11734`, `postQuantumStrictCurves = []tls.CurveID{tls.X25519MLKEM768}` dropping `P256Kyber768Draft00`), `ecafefe3` (`x/net v0.64.0`) + `70f6284b` (Go `1.27.5`, fixing `GO-2026-7037/7038/7039/7049/7051/7052`).
- **Cloudflare firewall docs & live DNS/SNI probe:** Official Cloudflare Tunnel firewall docs (`developers.cloudflare.com/cloudflare-one/connections/connect-networks/deploy-tunnels/tunnel-with-firewall/`) list ONLY the FQDN `api.cftunnel.com` on TCP/443 with no static IPs. Live DoH A query returns `104.18.0.109` and `104.18.1.109` (TTL `300s`, AS13335 `104.16.0.0/13`). Live SNI probe (`curl --resolve <host>:443:104.18.0.109`) returns `200` for `api.cftunnel.com`, `200` for `soleur.ai`, and `302` for `uptime.betterstack.com`, confirming shared Cloudflare Anycast SNI edge.
- **Hidden pin site discovered beyond PR `#14817`'s list:** `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts:459-460` pins `"cloudflared-version": "2026.12.0"` and `"cloudflared-sha256": "55a73f40..."` for `iron-proxy-image-mirror.yml` and MUST be updated in lockstep.
- **Repo infra state & byte budgets:**
  - `apps/web-platform/infra/tunnel.tf:41` has `local.jump_holder = "web-1"` (R11 freeze is inert; no jump-drain PR needed for `bastion-host-replace`).
  - `apps/web-platform/infra/variables.tf:265` has `tunnel_connector_holders = ["web-2", "bastion"]`.
  - `apps/web-platform/infra/bastion.tf` requires **zero edits** (`bastion_tunnel_connector = local.bastion_tunnel_connector` is already passed at `bastion.tf:125`, and `bastion-egress.sh` is already enforced by the raw-script precondition at `bastion.tf:244-256`).
  - `bastion-cloud-init.yml` connector-OFF baseline: node-zlib model `~30,188 B` vs `BASTION_GZIP_BUDGET = 31_800` (`cloud-init-user-data-size.test.ts:352`, ~1,612 B model headroom); Terraform `base64gzip` stored was ~31,412 B pre-`#13771` vs 32,768 B Hetzner cap (~1,000–1,200 B real headroom after `#13771`). Connector-ON stored ~27,256 B (~5,512 B headroom). `plugins/soleur/test/cloud-init-user-data-size.test.ts` passed 105/105 on base HEAD.
  - `.github/workflows/apply-web-platform-infra.yml` is 459,995 B vs 488,000 B ceiling (485,000 B re-arm, 25,005 B headroom); +0 B delta for `2026.12.0` -> `2026.12.2`.
  - `plugins/soleur/test/c4-count-parity.test.sh` passed 13/13 on base HEAD; `bash scripts/cloudflared-compliance-probe.sh` returned `PINS_OK sites=50 version=2026.12.0 floor=2026.10.2`.
- **ADR corpus & legal sweep:** Audited `ADR-327` (dedicated bastion & egress allowlist addenda 2026-11-29, 2026-12-02, and 2026-12-07) and `ADR-343` (PQC readiness gate & ledger contract); neither rejects conditional `skuid cloudflared` bootstrap egress. Swept `knowledge-base/legal/` for `api.cftunnel`, `2026.12.0`, `soleur_egress`, and bastion egress — zero hits.

### Property List (Phase 0.6b)

1. When `bastion_tunnel_connector = true`, `soleur-bastion` allows `meta skuid cloudflared` outbound `tcp/443` exclusively to the dynamically resolved public IPv4 addresses of `api.cftunnel.com`, strictly after `169.254.169.254 drop`, refreshed every 5 minutes without dropping active tunnels or bricking boot/refresh on transient DNS failure.
2. When `bastion_tunnel_connector = false`, the rendered bastion cloud-init, `/etc/soleur/bastion-nftables.conf`, and `/etc/soleur/bastion-egress.env` contain zero connector artifacts (`CONN_ART` / Guard 1 unchanged), zero `soleur_egress_cf_bootstrap` declarations, zero `CF_BOOTSTRAP_HOST` entries, and execute zero `api.cftunnel.com` lookups.
3. No non-`cloudflared` UID (`root`, `_apt`, `soleur-jump`, `nobody`) gains `tcp/443` reachability to `api.cftunnel.com` VIPs, and `cloudflared` gains no other port (`tcp/80`, `udp/443`) or set (`soleur_egress_allow`/`beat`/`logs`).
4. Static lint (`bastion-lint.py`), unit tests (`bastion.test.sh`), and container boot rehearsal (`bastion-runcmd-rehearsal.test.sh` B1/C1) fail RED on any widening, smuggling (`BATCH+="add|insert|replace rule ..."`, static `add element`, inline `elements =`, `@set` fallthrough), connector-OFF leakage, or UID/port escape.
5. Every `cloudflared` pin site across `.github/`, `apps/web-platform/infra/`, `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`, and `apps/web-platform/infra/cloudflared.provenance.md` agrees on `2026.12.2` with independently verified SHA-256 checksums, rotates `Previous known-good pin` to `2026.12.0`, and removes the `2026.12.2+` holdback.
6. Architecture and encryption records (`ADR-327`, `model.c4` + `model.likec4.json`, `scripts/encryption-posture-ledger.json`) accurately reflect committed `2026.12.2` + `api.cftunnel.com:443` bootstrap egress + SNI residual without misrepresenting live `2026.10.4` hosts prior to post-merge replace.

### Cut List (Phase 0.6b)

- **Static IP/CIDR allowlist in `bastion-nftables.conf`** (`104.18.0.109/104.18.1.109` or `104.16.0.0/13`) -> Property 1 -> **Cut:** Dynamic DNS resolution via existing `bastion-egress.sh` + 5-min `bastion-egress.timer` already handles IPv4 set refreshes without breakage on VIP rotation or `/13` over-permissioning (CTO T1).
- **Generic env-driven dynamic `add rule` synthesis (`EXTRA_EGRESS_HOST`/`UID`/`CONSUMER`) in `bastion-egress.sh`** -> Property 1+2 -> **Cut:** Static baseline rule inside `%{ if bastion_tunnel_connector ~}` + element-only population in `bastion-egress.sh` buys Property 1+2 with stronger static lint verification and zero nft rule-injection surface (CTO T1).
- **New `bastion.tf` `templatefile()` inputs or new raw script** -> Property 2 -> **Cut:** Existing `bastion_tunnel_connector` template boolean and raw-script `bastion-egress.sh` slot already cover conditional rendering with zero 5-way `tfpin`/`tpl_exprs_ok`/`brh_keys_ok` churn.
- **Adding `api.cftunnel.com` to `bastion-connector.sh probe`** -> Property 1 -> **Cut:** A failed `probe` skips enabling `soleur-cloudflared.service`, defeating automatic self-healing after a transient boot DNS blip; `soleur-cloudflared.service` (`Restart=on-failure`, `StartLimitIntervalSec=0`) + 5-min `bastion-egress.timer` already self-heal.
- **Adding 10 unrehearsed systemd sandboxing directives to `soleur-cloudflared.service` inside `#14823`** -> Defense-in-depth -> **Cut (deferred to tracked follow-up issue):** Rehearsal C1 stubs `/usr/bin/cloudflared` with `exit 1`, so unrehearsed directives risk conflating a systemd unit error with the `2026.12.2` bootstrap rollout (CTO T3).

### Binding CTO Rulings (Persisted in `decision-challenges.md`)

All 5 technical forks were ruled by `soleur:engineering:cto` (`2026-12-29`) and recorded in `knowledge-base/project/specs/feat-one-shot-14823-bastion-cloudflared-egress/decision-challenges.md`:

- **T1 (Egress design):** Option A-baseline-rule (static `soleur_egress_cf_bootstrap` set + `skuid cloudflared` `tcp/443` rule inside `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-nftables.conf` after `169.254.169.254 drop`; `CF_BOOTSTRAP_HOST=api.cftunnel.com` inside `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-egress.env`; element-only `add element` in `bastion-egress.sh` with strict multiplicity + exact literal pin; harden `bastion-lint.py` to close `BATCH+="add ..."` and static `add element` blind spots).
- **T2 (DNS failure semantics):** Option 1 — Optional all-or-nothing `SKIP` on empty/timeout/`bad_answer` (leaves set declared and empty, writes `/run/bastion-egress.ok`, exits 0); config syntax/multiplicity violations on `CF_BOOTSTRAP_HOST` still `die` before `nft -f`.
- **T3 (SNI residual & systemd hardening):** Option 1 — accept and document `skuid cloudflared` shared Cloudflare Anycast SNI residual (`ADR-327`, `bastion-egress.sh` header, `encryption-posture-ledger.json` `does_not_defend`); keep `soleur-cloudflared.service` at its 4 Guard-5 directives and open a tracked follow-up issue for additional systemd hardening.
- **T4 (Live host rollout posture):** Do NOT block `#14823` merge; open a tracked post-merge rollout follow-up issue requiring ordered live verification (`bastion-host-replace` FIRST verified by `scripts/tunnel-connector-census.sh` `count=2`, `version_verdict=versions_ok`, `pqc_verdict=pq_strict`, `client_version=2026.12.2`, followed by `web-host-replace` on `web-2` + SSH host-key pin re-capture PR). Production-mutating authorization split to `T4a` (`operator (production-mutating)`).
- **T5 (ADR/C4/Ledger scope):** Option 1 — ship `ADR-327` addendum, `model.c4` + regenerated `model.likec4.json`, and truthful `scripts/encryption-posture-ledger.json` wording in `#14823`.

### Institutional Learnings & Precedent-Diff Applied

- `knowledge-base/project/learnings/2026-08-13-my-guard-passed-through-the-whole-regression-because-its-fixture-predated-the-widening.md` — add fixtures and RED mutants inside the newly admitted `soleur_egress_cf_bootstrap` region and just outside it (wrong UID, wrong port, wrong set, above metadata drop).
- `knowledge-base/project/learnings/2026-12-08-a-sweep-that-grows-one-pattern-per-finding-never-closes.md` & `knowledge-base/project/learnings/2026-12-22-a-guard-with-no-threat-model-grew-an-evasion-list-every-round.md` — whitelist statement prefixes in `bastion-nftables.conf` and structurally close `insert`/`replace`/`create`/`elements =`/`@set` bypasses in `bastion-lint.py`.
- `knowledge-base/project/learnings/2026-08-12-i-proved-the-transform-and-left-its-application-and-its-size-unpinned.md` — verify `user_data` size budget on both connector-OFF and connector-ON renders via `bastion.test.sh` (`BUDGET` Terraform `STORED_N`) and `cloud-init-user-data-size.test.ts`; keep `bastion-egress.sh` additions concise and prose-free.
- `knowledge-base/project/learnings/2026-12-18-reverting-every-fixed-site-at-once-proves-only-one-of-them.md` — prove every new guard check via dedicated per-check mutants in `bastion.test.sh`.
- `knowledge-base/project/learnings/2026-07-07-immutable-redeploy.md` — live rollout to `soleur-bastion` and `web-2` happens strictly via immutable host replace workflows, never in-place mutation.
- **Precedent-Diff (`CF_BOOTSTRAP_HOST` / `soleur_egress_cf_bootstrap` vs `BASTION_LOGS_INGEST_HOST` / `soleur_egress_logs`):**
  - *Intentional divergences:* `CF_BOOTSTRAP_HOST` lives inside `%{ if bastion_tunnel_connector ~}` (preserving connector-OFF byte identity); static `add set` + `add rule` live in `bastion-nftables.conf` (keeping `cloudflared` out of shared raw `bastion-egress.sh` for Guard 1 `CONN_ART` and connector-OFF `User does not exist`); strict whole-line `CF_BOOTSTRAP_HOST=api.cftunnel.com` check replaces `sed | head -1`; standalone lookup outside `ALLOW='...'` preserves `len(optional) == 1` (`bastion-kernel-marker.service`); distinct `SKIP-CF:` log prefix prevents crosstalk with `kernel_marker_first_post`'s `_km_s` `^\[bastion-egress\] SKIP:` (`tail -1` grep).
  - *Preserved invariants:* Real embedded newline inside `BATCH+="..."` (matching `bastion-egress.sh:120-121` because `printf '%s'` is used, not `%b`); single `resolve_v4()` helper keeping `| sort -u || true` at exact count `1` (`eg13_mut`); exact 6-space-indented `10.*|127.*|169.254.*` `case` prefix (`egress 21`); final `log "OK: ..."` preserving `logs ${logs_ips:-skipped} on tcp/443` verbatim (`bastion.test.sh:781`).
- **Verified formatting rules in `apps/web-platform/infra/cloudflared-pin-staleness.test.sh`:**
  1. `| Pinned version | **2026.12.2** |` and `| Capture date (UTC) | **2026-12-29** |` — bold `**...**` is **REQUIRED** (`cloudflared-pin-staleness.test.sh:169-188` exits 10 without bold); `| Upstream release date | 2026-12-17T17:26:42Z |` (matches existing ISO-8601 format at line 27).
  2. `Release tag: **2026.12.2**` — matches `^Release tag:[[:space:]]+\*\*([0-9]+\.[0-9]+\.[0-9]+)\*\*`.
  3. Asset table rows: `| cloudflared-linux-amd64 | \`758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2\` |` and `| cloudflared-linux-amd64.deb | \`a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9\` |` — no backticks on asset names, backticks on hashes, binary != `.deb` hash.
  4. `## Previous known-good pin` MUST be rotated to `2026.12.0` (`55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef` and `463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d`, superseded `2026-12-29`) — `previous == current` reds the gate.
  5. Both `.github/actions/cf-tunnel-{ssh,registry}-bridge/action.yml` `e.g. 2026.12.2` descriptions + Go comment (`2026.12.2 (Go 1.27.5)`) must match the `## Version-scoped claim register` table (`cloudflared.provenance.md:101-113`).

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` and scanned all 26 planned file paths via `jq --arg`; zero open `code-review` issues reference any planned file.

## Proposed Solution

### Architecture: Option A-baseline-rule (Conditional Static Rule + Dynamic Element-Only Refresh)

Split static rule declaration from dynamic DNS element loading cleanly along the existing `%{ if bastion_tunnel_connector ~}` template boundary:

1. **Static baseline (`apps/web-platform/infra/bastion-cloud-init.yml`, appended at the bottom of `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-nftables.conf` after `bastion_connector_origin_elems` — strictly after `169.254.169.254 drop` and preserving `G1_NFT`):**

   ```nft
   add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }
   add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"
   ```

   - Valid `nft` syntax with zero elements at initial `nftables.service` boot (empty set = fail-closed).
   - Completely absent on connector-OFF renders -> zero `User does not exist` risk, zero Guard 1 (`CONN_ART`) weakening, zero `bastion.tf` changes.

2. **Conditional env flag (`apps/web-platform/infra/bastion-cloud-init.yml`, inside `/etc/soleur/bastion-egress.env` with column-0 directives):**

   ```yaml
   %{ if bastion_tunnel_connector ~}
         CF_BOOTSTRAP_HOST=api.cftunnel.com
   %{ endif ~}
   ```

   - Connector-OFF `/etc/soleur/bastion-egress.env` stays byte-identical (`hb_render_ok` and `no_directive` preserved).
   - Also in `bastion-cloud-init.yml` `tunnel_connector_start` failure arm (`:764`), mirror `_km_s` by appending the last `^\[bastion-egress\] SKIP-CF:` line from `bastion-egress.service` (capped, fail-open) into `$D` before `_emit ... tunnel_connector_start warning`, making boot-time bootstrap DNS skips visible in Sentry `web-platform` without SSH.

3. **Element-only dynamic refresh (`apps/web-platform/infra/bastion-egress.sh`):**

   - **Zero `CONN_ART` tokens** (zero `cloudflared`, `bastion-connector`, `TUNNEL_TOKEN`, etc. anywhere including comments) and **zero `add rule` emissions** for bootstrap. Append at most one short clause (`and the optional cf-bootstrap set, ADR-327 2026-12-29`) to existing line 25 to preserve connector-OFF `user_data` headroom.
   - **Single `resolve_v4()` helper** (`timeout 10 getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sort -u || true`) shared by both the `ALLOW` loop and the `CF_BOOTSTRAP_HOST` lookup so `| sort -u || true` occurs exactly once (`bastion.test.sh` `eg13_mut` anchor).
   - **Hardened `bad_answer()` + `public_answers()`:**
     - Strict canonical IPv4 octet regex `^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$` — rejects `>255` octets (preventing an optional row from crashing `nft -c`) AND leading-zero octets (`010.0.1.20`, `198.51.010.1`) while permitting live `104.18.0.109` and test RFC 5737/2544 IPs.
     - Preserve the exact 6-space-indented `10.*|127.*|169.254.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|0.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*|22[4-9].*|23[0-9].*|24[0-9].*|25[0-5].*` `case` arm (preserving `bastion.test.sh` `egress 21` anchor & message).
     - Use `while IFS= read -r ip; do` in `public_answers()` so leading/trailing whitespace cannot be stripped before `bad_answer()`.
   - **Strict comment-stripped whole-line `CF_BOOTSTRAP_HOST` parsing:**
     - Strip comment-only lines (`grep -v '^[[:space:]]*#' "$ENV_FILE"`), count ANY line mentioning `CF_BOOTSTRAP_HOST` (`grep -c 'CF_BOOTSTRAP_HOST' || true`), assert `[[ "$cf_count" =~ ^[0-9]+$ ]] || die "failed reading CF_BOOTSTRAP_HOST from $ENV_FILE"` (handles `grep` exit 2).
     - `0` lines -> disabled (zero `resolve_v4` call, zero `add element`).
     - `>1` lines -> `die "duplicate CF_BOOTSTRAP_HOST in $ENV_FILE"` before `nft`.
     - `1` line -> extract exact line and assert exact whole-line equality `[[ "$cf_line" == "CF_BOOTSTRAP_HOST=api.cftunnel.com" ]] || die "invalid CF_BOOTSTRAP_HOST"` (rejects leading/trailing whitespace, quotes, `export`, trailing `# comment`, CR, empty value, and any other hostname in one check).
   - **Optional all-or-nothing lookup + real-newline `BATCH+=`:**
     - Resolve `api.cftunnel.com` via `resolve_v4`, validate all-or-nothing via `public_answers`.
     - Non-empty clean IPv4 set -> join comma-separated `cf_ips` and append with a **real embedded newline** (matching `bastion-egress.sh:120-121`, because line 122 uses `printf '%s'`):

       ```bash
       [[ -z "$cf_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_cf_bootstrap { ${cf_ips} }
       "
       ```

     - Empty/timeout/any `bad_answer` -> log `[bastion-egress] SKIP-CF: api.cftunnel.com` (distinct prefix — never collides with `^\[bastion-egress\] SKIP:` in `kernel_marker_first_post` / `km_reads`, zero `cloudflared` substring), omit `add element` so `soleur_egress_cf_bootstrap` stays declared and empty, load mandatory sets, write `/run/bastion-egress.ok`, exit `0`.
     - Append `${cf_host:+; cf-bootstrap ${cf_ips:-skipped}}` *after* `logs ${logs_ips:-skipped} on tcp/443` in the final `log "OK: ..."` line so connector-OFF `OK:` stays byte-identical.
   - **Defense-in-depth on connector-OFF tampering:** Even if `CF_BOOTSTRAP_HOST=api.cftunnel.com` were injected into `/etc/soleur/bastion-egress.env` on a connector-OFF host, `nft -c -f -` fails closed because `soleur_egress_cf_bootstrap` does not exist in the OFF baseline.

4. **Static linter hardening (`apps/web-platform/infra/lib/bastion-lint.py`):**

   - **Separate `base_stmts` vs `script_stmts`:** Accept `soleur_egress_cf_bootstrap` set and rule ONLY in `base_stmts` (`bastion-nftables.conf`), never in `script_stmts` (`bastion-egress.sh`).
   - **Dispatch on `@soleur_egress_cf_bootstrap` OR `CF_USER in sk_names(match, "skuid")`:** Prevents a non-`cloudflared` rule (`meta skuid _apt ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept`) from slipping past `daddrs() == []` in the generic output loop. Pin exact shape `meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443`, exact comment `soleur-egress: soleur-cloudflared.service`, `i > md_drop`, count `== 1` iff `CF_UNIT in files` (`0` when absent).
   - **Close blind spot 1 (whitelist `bastion-nftables.conf` statement prefixes):** Every non-comment, non-blank line after `#!/usr/sbin/nft -f` and `flush ruleset` must start with `add (table|chain|set|rule) inet soleur_bastion`; explicitly reject `add element`, `create element`, inline `elements\s*=`, `insert`, `replace`, `delete`, `flush`, `include`; pin exact string `add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }` (count `== 1` when `CF_UNIT in files`, `0` when absent).
   - **Close blind spot 2 (comment-stripped `bastion-egress.sh` structural check):** Strip `#` comment lines from `script`; forbid `\b(insert|create|replace|delete|flush)\s+(rule|chain|table|set|element)\b` and `\belements\s*=`; assert non-comment `\badd\s+(rule|chain|table|set)\b` count equals top-level `script_stmts` count; assert every `BATCH+=` line matches ONLY the exact two pinned `add element inet soleur_bastion soleur_egress_(logs|cf_bootstrap) \{ \$\{(logs|cf)_ips\} \}` forms; assert only the two canonical `printf '%s' "$BATCH" | nft (-c )?-f -` invocations exist (no direct `nft add ...`).
   - **Strict `bastion-egress.env` lint:** Fail closed if `/etc/soleur/bastion-egress.env` is absent from `files`; on connector-OFF (`CF_UNIT not in files`) forbid `CF_BOOTSTRAP_HOST` anywhere; on connector-ON (`CF_UNIT in files`) require exactly 1 line `CF_BOOTSTRAP_HOST=api.cftunnel.com` and 0 other lines containing `CF_BOOTSTRAP_HOST`. Keep `ALLOW='...'` at `len(optional) == 1` (`bastion-kernel-marker.service`).

5. **Unit & rehearsal coverage (`bastion.test.sh` & `bastion-runcmd-rehearsal.test.sh`):**

   - **Guard 1 / Guard 2 (`off_ok`):** Keep whole-render `CONN_ART` grep intact AND extend `off_ok` with a YAML-parsed check over every rendered field EXCEPT `/usr/local/sbin/bastion-egress.sh` (`write_files`, `bootcmd`, `runcmd`) forbidding `CF_BOOTSTRAP_HOST|soleur_egress_cf_bootstrap|api\.cftunnel\.com`; add Guard 2 mutants moving `CF_BOOTSTRAP_HOST=api.cftunnel.com`, `add set ... soleur_egress_cf_bootstrap`, or its `add rule` outside `%{ if bastion_tunnel_connector ~}` -> RED.
   - **Row 7 (`nft -c` connector-OFF) & connector-ON full-batch `nft -c`:** Exclude `soleur_egress_cf_bootstrap` from Row 7's connector-OFF `full.nft` extraction (asserting exact 1 OFF conditional line `soleur_egress_logs`), AND extend connector-ON `nft -c` to validate BOTH empty-set baseline AND populated full batch (`on.nft` + `bastion-egress.sh` `BATCH` rows + `soleur_egress_cf_bootstrap { 198.51.100.11, 198.51.100.12 }`, plus syntax mutant) + connector-OFF tampered-env `nft -c` fail-closed test.
   - **Dynamic `bastion-egress.sh` tests (3-line `STREAM`/`DGRAM`/`RAW` `getent` stub):**
     - Connector-OFF env: unchanged `eg_want`, fail if `getent` is ever queried for `api.cftunnel.com`.
     - Connector-ON env (`CF_BOOTSTRAP_HOST=api.cftunnel.com`): 3-line `STREAM`/`DGRAM`/`RAW` per IPv4, deduped sorted `add element inet soleur_bastion soleur_egress_cf_bootstrap { ... }`, zero cross-contamination into `allow`/`beat`/`logs`.
     - Config injection & syntax rejection: `evil.example.com`, `api.cftunnel.com.evil.com`, empty `CF_BOOTSTRAP_HOST=`, duplicate lines, leading space, trailing space, quotes (`"api.cftunnel.com"`), `export`, trailing `# comment` -> exit non-zero, never invoke `nft`.
     - Optional `SKIP-CF:` & `bad_answer` all-or-nothing isolation + boundary controls: NXDOMAIN, instant `exit 124` timeout (no `sleep`), `10.0.1.20`, `169.254.169.254`, `127.0.0.1`, `0.0.0.0`, `100.64.0.5`, `100.127.255.255`, `224.0.0.1`, `240.0.0.1`, `255.255.255.255`, `010.0.1.20`, `198.51.010.1`, `198.51.100.256`, `not-an-address`, AND mixed valid-first-then-poisoned `198.51.100.8 10.0.1.20` -> emit `[bastion-egress] SKIP-CF: api.cftunnel.com`, admit NONE, load mandatory sets, write `/run/bastion-egress.ok`, exit `0`; PLUS must-PASS boundary controls (`104.18.0.109`, `100.63.255.255`, `100.128.0.1`, `223.255.255.255`).
   - **Lint mutants (`CN_RED` for `$TPL` + `egress_row ... sh` / `EG_RED_N` for `$EGRESS_SH`):** Wrong UID (`root`, `{ cloudflared, root }`, `_apt`), non-`cloudflared` second rule targeting `@soleur_egress_cf_bootstrap`, wrong port (`80`, `udp 443`, `{ 80, 443 }`), wrong destination (`@soleur_egress_allow`, `104.18.0.109`, `104.16.0.0/13`), wrong consumer comment (`cloud-init`), placed above `169.254.169.254 drop`, 0 or 2 `add set` declarations, static `add element` or inline `elements =` in `bastion-nftables.conf`, wrong/missing `CF_BOOTSTRAP_HOST` in `bastion-egress.env`, smuggled `BATCH+="add rule ..."`, `BATCH+="insert rule ..."`, `BATCH+="add element ... soleur_egress_allow { 10.0.1.20 }"` in `bastion-egress.sh`, plus must-PASS `# add rule` comment in `bastion-egress.sh`; update H1 count, `EG_RED_N`, and `MIN_CASES`.
   - **Boot rehearsal (`bastion-runcmd-rehearsal.test.sh` B1 & C1):**
     - **B1 (`assert_B1`, NOT `healthy_rk`):** assert `nft list set inet soleur_bastion soleur_egress_cf_bootstrap` fails (absent) and `/etc/soleur/bastion-egress.env` lacks `CF_BOOTSTRAP_HOST`.
     - **C1 (`gather()` + `assert_C1`):** add `,permitted;DNS:api.cftunnel.com` to CA `nameConstraints` (`:482`) and mint `$WORK/pki-cf/{srv.crt,srv.key}`; reuse `$WORK/stub.py` directly on `$PFX.24` (listens on BOTH `:80` and `:443`, pinned via `--add-host "api.cftunnel.com:$PFX.24"`, `$RD/cf` created/chmodded, `"$C-cf"` + `"$C-logs"` added to `docker rm -f` in `gather()` and `run_wave()`); run neighbour liveness probes on `$PFX.24:80` AND `$PFX.24:443`; capture `c1setboot` (`soleur_egress_cf_bootstrap`, `allow`, `beat`, `logs`) BEFORE `bastion-egress-refresh.service` and `c1setrefresh` + `c1rules` (4 `skuid cloudflared` rows) AFTER refresh; hoist `probe()` from `B1` and run live kernel `setpriv` + `curl` probes proving `cloudflared` (`--reuid=cloudflared --regid=cloudflared --clear-groups`) -> `https://api.cftunnel.com/` OPEN (`rc 0` AND captured hit on `$PFX.24`), while `cloudflared` -> `http://api.cftunnel.com:80/`, `cloudflared` -> `https://$INGEST/brh-probe/cf-ingest`, `root` -> `https://api.cftunnel.com/`, `_apt` -> `https://api.cftunnel.com/`, and `nobody` -> `https://api.cftunnel.com/` are all CLOSED (`rc 28`, 0 hits); update `ROW_CASES[B1]`, `ROW_CASES[C1]`, and `MIN_CASES`.

## Implementation Phases

### Phase 1 — Bastion Conditional `api.cftunnel.com:443` Egress, Lint, Unit & Rehearsal Coverage (RED-first TDD)

1. Write failing lint/unit expectations first in `apps/web-platform/infra/bastion.test.sh` (per `cq-write-failing-tests-before`), then implement steps 2–4 and verify GREEN:
2. Edit `apps/web-platform/infra/bastion-cloud-init.yml`:
   - Append `soleur_egress_cf_bootstrap` set + `meta skuid cloudflared` `tcp dport 443` rule at the bottom of `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-nftables.conf` (after `bastion_connector_origin_elems`, preserving `G1_NFT` and `i > md_drop`).
   - Inside `/etc/soleur/bastion-egress.env`, add column-0 `%{ if bastion_tunnel_connector ~}` block with `CF_BOOTSTRAP_HOST=api.cftunnel.com`.
   - In `tunnel_connector_start` warning arm (`:764`), append last `^\[bastion-egress\] SKIP-CF:` line (capped, fail-open) to `$D` before `_emit`.
   - Bump `/usr/local/sbin/bastion-connector.sh install` call to `2026.12.2` and `a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9`.
3. Edit `apps/web-platform/infra/bastion-egress.sh`:
   - Factor single `resolve_v4()` helper (preserving `eg13_mut`'s single `| sort -u || true` anchor).
   - Harden `bad_answer()` with strict canonical `0..255` non-leading-zero regex and exact RFC 6598 + `224–255` ranges (preserving `egress 21`'s 6-space `10.*|127.*|169.254.*` anchor) + `IFS= read -r ip` in `public_answers()`.
   - Add strict comment-stripped whole-line `CF_BOOTSTRAP_HOST=api.cftunnel.com` parser + optional all-or-nothing lookup logging `[bastion-egress] SKIP-CF: api.cftunnel.com` + real-newline `BATCH+="add element inet soleur_bastion soleur_egress_cf_bootstrap { ${cf_ips} }"` + backward-compatible `OK:` log suffix + concise zero-`CONN_ART` clause on line 25.
4. Edit `apps/web-platform/infra/lib/bastion-lint.py` (separate `base_stmts`/`script_stmts`, `@soleur_egress_cf_bootstrap` OR `CF_USER` dispatch, statement-prefix whitelist + `elements =` ban in `bastion-nftables.conf`, comment-stripped smuggling ban + exact `BATCH+=` pin in `bastion-egress.sh`, strict `bastion-egress.env` check).
5. Finalize `apps/web-platform/infra/bastion.test.sh` (Row 7 OFF filter + ON full-batch `nft -c`, `off_ok` non-egress scan, 3-line `getent` stub, dynamic + boundary + injection tests, `CN_RED` + `EG_RED_N` mutants, `MIN_CASES`) and `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` (B1 `assert_B1` checks, C1 `$PFX.24` `stub.py` + CA `nameConstraints` + `:80`/`:443` neighbour liveness + pre/post-refresh capture + 4-rule `c1rules` + `setpriv` matrix + `$C-cf`/`$C-logs` cleanup + `ROW_CASES`/`MIN_CASES`).

### Phase 2 — Repository-Wide `cloudflared` Pin Upgrade (`2026.12.0` -> `2026.12.2`)

1. Update `apps/web-platform/infra/cloudflared.provenance.md`:
   - Update `| Pinned version | **2026.12.2** |`, `| Upstream release date | 2026-12-17T17:26:42Z |`, `| Capture date (UTC) | **2026-12-29** |`, `Release tag: **2026.12.2**`, Go `1.27.5 >= 1.24`, both SHA-256 checksums, and download URLs.
   - Rotate `## Previous known-good pin` to `2026.12.0` (`55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef` and `463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d`, superseded `2026-12-29`).
   - Remove `## Holdback: 2026.12.2+ (TUN-11732)` and record the `2026.12.2` resolution (`TUN-11732` satisfied via `soleur_egress_cf_bootstrap`, `TUN-11733`, `TUN-11734`, `GO-2026-7037/7038/7039/7049/7051/7052`).
   - Re-stamp `## Version-scoped claim register` (`e.g. 2026.12.2`).
2. Update `apps/web-platform/infra/cloud-init.yml` (`CLOUDFLARED_VERSION="2026.12.2"`, `CLOUDFLARED_SHA256="a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9"`).
3. Update both composite actions (`.github/actions/cf-tunnel-ssh-bridge/action.yml` and `.github/actions/cf-tunnel-registry-bridge/action.yml`): `e.g. 2026.12.2` description and `2026.12.2 (Go 1.27.5)` comment.
4. Update all 12 GitHub workflows (`apply-deploy-pipeline-fix.yml`, `apply-web-platform-infra.yml` both sites, `build-inngest-bootstrap-image.yml`, `build-inngest-config-bundle.yml`, `git-data-cutover.yml`, `iron-proxy-image-mirror.yml`, `jump-dial-probe.yml`, `registry-zot-inventory.yml`, `reusable-release.yml`, `workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`, and `scheduled-inngest-health.yml` remediation prose) to `2026.12.2` + `758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2` (no extra comments in `apply-web-platform-infra.yml` to keep `+0 B` size delta).
5. Update `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (`"cloudflared-version": "2026.12.2"`, `"cloudflared-sha256": "758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2"`).

### Phase 3 — Architecture Records, Encryption Posture Ledger & Tracked Follow-Up Issues

1. Append `2026-12-29` addendum to `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` documenting `soleur_egress_cf_bootstrap`, `CF_BOOTSTRAP_HOST=api.cftunnel.com`, optional `SKIP-CF:` semantics outside `ALLOW='...'` (preserving `len(optional) == 1` inside `ALLOW`), the refresh-time DNS-outage emptying window, measured post-edit connector-OFF/ON `BUDGET` byte counts, the accepted `skuid cloudflared` shared-CDN SNI residual, and cross-reference to the `2026-12-07` owner-only/base-check rules for T4 replace.
2. Update `knowledge-base/engineering/architecture/diagrams/model.c4` at BOTH `model.c4:600-605` (`bastion` container description) AND `model.c4:1336` (`bastion -> tunnel` edge technology + description to include `api.cftunnel.com tcp/443` bootstrap alongside `udp+tcp/7844, TUNNEL_POST_QUANTUM=true`), then regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.
3. Update `scripts/encryption-posture-ledger.json` truthfully on **both** `web-2` and `bastion` tunnel connector rows (CTO T5): update `enforced_at` to `cloudflared 2026.12.2 .deb` and `apps/web-platform/infra/bastion-egress.sh` / `soleur_egress_cf_bootstrap` (`api.cftunnel.com:443`) with zero `.md` paths inside `enforced_at` (per `guards_pqc.py:725-727`), distinguish committed `2026.12.2` (`X25519MLKEM768`-only via `TUN-11734`) from live `2026.10.4` hosts until post-merge replace, add the `skuid cloudflared` shared-CDN SNI residual (citing `ADR-327`) to `does_not_defend`, and keep historical `pqc_evidence` live replace receipts intact.
4. Create two tracked GitHub follow-up issues (per `wg-when-deferring-a-capability-create-a` and CTO T3/T4):
   - **T3 follow-up:** `chore(bastion): rehearse and harden soleur-cloudflared.service systemd sandbox directives` (labels: `domain/engineering`, `priority/p2-medium`, `type/chore`; re-evaluation trigger: real-binary C1 rehearsal of `cloudflared 2026.12.2` under systemd).
   - **T4 follow-up:** `chore(infra): ordered live replace of soleur-bastion then web-2 onto cloudflared 2026.12.2` (labels: `domain/engineering`, `priority/p2-medium`, `type/chore`, `action-required`; ordered verification: `bastion-host-replace` first verified via `tunnel-connector-census.sh` `count=2`, `version_verdict=versions_ok`, `pqc_verdict=pq_strict`, `client_version=2026.12.2`, then `web-host-replace` on `web-2` + SSH host-key pin re-capture PR; requires explicit typed authorization `T4a`).

### Phase 4 — Verification

Run every targeted lint, unit, size-budget, C4, ledger, and rehearsal suite listed in `## Acceptance Criteria`, verify zero stale `2026.12.0` / old-SHA hits outside `cloudflared.provenance.md` `## Previous known-good pin`, and confirm clean `git status`.

## Files to Edit

### Bastion Egress, Lint & Tests (5 files)

- `apps/web-platform/infra/bastion-cloud-init.yml` — append conditional `soleur_egress_cf_bootstrap` set + rule at bottom of `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-nftables.conf`, add conditional `CF_BOOTSTRAP_HOST=api.cftunnel.com` in `/etc/soleur/bastion-egress.env`, surface `SKIP-CF:` in `tunnel_connector_start` warning detail, bump `.deb` pin to `2026.12.2` + `a260a36f...`.
- `apps/web-platform/infra/bastion-egress.sh` — factor `resolve_v4()`, harden `bad_answer()` + `public_answers()`, parse `CF_BOOTSTRAP_HOST` whole-line comment-stripped, emit real-newline element-only `add element` (or optional `SKIP-CF:`), append `OK:` suffix, add terse zero-`CONN_ART` clause on line 25.
- `apps/web-platform/infra/lib/bastion-lint.py` — separate `base_stmts`/`script_stmts`, dispatch on `@soleur_egress_cf_bootstrap` OR `CF_USER`, whitelist `bastion-nftables.conf` statement prefixes + ban `elements =`, close comment-stripped `add|insert|replace|create|delete|flush` smuggling + exact `BATCH+=` pin in `bastion-egress.sh`, strict `bastion-egress.env` check.
- `apps/web-platform/infra/bastion.test.sh` — fix Row 7 OFF extraction + add ON full-batch `nft -c`, extend `off_ok` non-egress scan, upgrade `getent` stub to 3-line multi-IP shape, add dynamic + boundary + injection + tampered-OFF tests, `CN_RED` + `EG_RED_N` mutants, update H1 count and `MIN_CASES`.
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` — add `assert_B1` absence assertions, C1 `$PFX.24` `stub.py` + CA `nameConstraints` + `:80`/`:443` neighbour liveness + pre/post-refresh set capture + 4-rule `c1rules` + `setpriv` OPEN/CLOSED isolation matrix + `$C-cf`/`$C-logs` cleanup, update `ROW_CASES`/`MIN_CASES`.

### Cloudflared Pin, Provenance & Workflow Sites (17 files)

- `apps/web-platform/infra/cloudflared.provenance.md` — bump to `**2026.12.2**` / `**2026-12-29**`, rotate `Previous known-good pin` to `2026.12.0`, remove `TUN-11732` holdback, re-stamp `## Version-scoped claim register`.
- `apps/web-platform/infra/cloud-init.yml` — bump `CLOUDFLARED_VERSION` / `CLOUDFLARED_SHA256` (`.deb`).
- `.github/actions/cf-tunnel-ssh-bridge/action.yml` — update `e.g. 2026.12.2` and Go `1.27.5` comment.
- `.github/actions/cf-tunnel-registry-bridge/action.yml` — update `e.g. 2026.12.2` and Go `1.27.5` comment.
- `.github/workflows/apply-deploy-pipeline-fix.yml` — bump `CLOUDFLARED_VERSION` / `CLOUDFLARED_SHA256`.
- `.github/workflows/apply-web-platform-infra.yml` — bump both `CLOUDFLARED_VERSION` / `CLOUDFLARED_SHA256` and `cloudflared-version` / `cloudflared-sha256` sites (+0 B delta).
- `.github/workflows/build-inngest-bootstrap-image.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/build-inngest-config-bundle.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/git-data-cutover.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/iron-proxy-image-mirror.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/jump-dial-probe.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/registry-zot-inventory.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/reusable-release.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/workspaces-luks-cutover.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/workspaces-luks-verify.yml` — bump `cloudflared-version` / `cloudflared-sha256`.
- `.github/workflows/scheduled-inngest-health.yml` — update `CLOUDFLARED_VERSION="2026.12.2"` remediation string.
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` — update expected `"cloudflared-version"` and `"cloudflared-sha256"`.

### Architecture Records & Encryption Posture Ledger (4 files)

- `scripts/encryption-posture-ledger.json` — update BOTH `web-2` and `bastion` connector rows (`enforced_at`, committed-vs-live `tls` wording, and `does_not_defend` SNI residual) while preserving `pqc_evidence` and keeping `.md` paths out of `enforced_at`.
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` — append `2026-12-29` addendum for `soleur_egress_cf_bootstrap`, `SKIP-CF:` semantics, refresh emptying window, byte budgets, and SNI residual.
- `knowledge-base/engineering/architecture/diagrams/model.c4` — update `bastion` container description (`:600-605`) and `bastion -> tunnel` edge (`:1336`) to include `api.cftunnel.com tcp/443`.
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerated by `scripts/regenerate-c4-model.sh`.

## Files to Create

None.

## Infrastructure (IaC)

### Terraform changes

- **`apps/web-platform/infra/bastion.tf` requires ZERO edits.** `local.bastion_tunnel_connector = contains(var.tunnel_connector_holders, "bastion")` is already passed to `templatefile()` (`bastion.tf:67,125`), and `/usr/local/sbin/bastion-egress.sh` is already enforced by the raw-script precondition (`bastion.tf:244-256`). Adding zero new template inputs and zero new raw scripts avoids 5-way lockstep churn across `tfpin`, `tpl_exprs_ok`, `brh_keys_ok`, `terraform-target-parity.test.ts`, and `cloud-init-user-data-size.test.ts`.
- **Providers & pins unchanged:** `hcloud ~> 1.49`, `cloudflare ~> 4.0` (`apps/web-platform/infra/main.tf`). Zero new Terraform resources, zero new sensitive variables.

### Apply path

- **Chosen path:** `terraform apply -replace` via existing automated GitHub Actions replace workflows (immutable redeploy per `hr-prod-host-config-change-immutable-redeploy`, zero in-place host mutation), executed post-merge under the tracked T4 follow-up issue.
- **Exact merge-time push-triggered workflow census (verified across all `.github/workflows/*.yml` `on.push.paths`):**
  1. **`.github/workflows/web-platform-release.yml` — FIRES & DEPLOYS CONTAINER:** matches `apps/web-platform/**` (8 edited files); builds and pushes a new `soleur-web-platform` container image, mirrors it to zot via `reusable-release.yml` (immediately exercising `cloudflared 2026.12.2` `access tcp` on the CI bridge), and rolls out the container to `web-1` and `web-2` after CI succeeds. Does NOT touch host VMs or host `cloudflared` binaries.
  2. **`.github/workflows/apply-web-platform-infra.yml` — FIRES (0 Terraform resource diffs):** Stage 1 excludes all 5 bastion resources (`OPERATOR_APPLIED_EXCLUSIONS`) and `hcloud_server.web` ignores `user_data` (`server.tf:725-726`). Stage 2 opens `./.github/actions/cf-tunnel-ssh-bridge` (immediately exercising `cloudflared 2026.12.2` on the CI SSH bridge) with 0 Terraform resource diffs.
  3. **`.github/workflows/mint-inngest-bootstrap-tag.yml` — FIRES (`result=noop`):** matches `.github/workflows/build-inngest-bootstrap-image.yml`, but `cloudflared-version`/`cloudflared-sha256` sits outside the tracked Dockerfile/copy inputs so 0 tags or builds are dispatched.
  4. **`.github/workflows/registry-zot-inventory.yml` — FIRES (skipped):** `jobs.inventory.if: github.event_name == 'workflow_dispatch'` skips all steps on push.
  5. **`.github/workflows/infra-validation.yml` & `.github/workflows/validate-vector-config.yml` — FIRE (read-only validation).**
  6. **Does NOT fire:** `registry-host-replace-dispatch.yml`, `bastion-host-replace.yml`, `web-host-replace`. Therefore merging `#14823` executes **zero Terraform/VM/cloud-init mutations** on live `soleur-bastion` or `web-2` (both stay on host `cloudflared 2026.10.4` until T4 replaces), while automatically rebuilding/deploying the `soleur-web-platform` container and exercising `cloudflared 2026.12.2` on the CI bridges.
- **Interim drift behavior:** Until the post-merge `bastion-host-replace` runs, twice-daily `.github/workflows/scheduled-terraform-drift.yml` will intentionally report `hcloud_server.bastion` `userDataHashSum` drift (exit 2) and clear automatically once `bastion-host-replace` completes.
- **Post-merge live host rollout order (tracked in T4 follow-up issue):**
  1. `bastion-host-replace` (`plan_only=true` rehearsal + `plan_only=false` real replace with reviewer approval) FIRST — proves `cloudflared 2026.12.2` + `soleur_egress_cf_bootstrap` live while `web-2` keeps the tunnel serving on `2026.10.4`. Verify `fresh_boot_ready` (Sentry `web-platform`), zero connector warning stages, new Sentry `bastion-identity` `tunnel_connector` `connector_id`, and `scripts/tunnel-connector-census.sh` reporting `count=2`, `version_verdict=versions_ok`, `pqc_verdict=pq_strict`, `client_version=2026.12.2`.
  2. `web-host-replace` for `web-2` SECOND — preserves `hcloud_volume.workspaces["web-2"]` (`prevent_destroy = true`), followed by `web-2-ssh-host-key.pub` re-capture PR (`scripts/capture-web-2-host-key.sh`). `web-1` is untouched (`web_tunnel_connector = false`).

### Host fan-out

- **Zero** `terraform_data` SSH provisioners target `soleur-bastion` (cloud-init-only).
- **Zero** of the `web-1`/`web-2` `terraform_data` SSH provisioners touch `cloudflared`, `bastion-cloud-init.yml`, `bastion-egress.sh`, or `cloud-init.yml`.
- Neither `bastion-egress.sh` nor `bastion-cloud-init.yml` is in `local.host_script_files` (`server.tf:214-377`), so `local.host_scripts_content_hash` is unchanged (the automatic `web-platform-release.yml` container build on merge is triggered solely by `apps/web-platform/**` path matching, not host-script hash change).

### Distinctness / drift safeguards

- **Hetzner `user_data` 32,768 B cap:** `bastion.tf:234-237` enforces `<= 32768 B` plan-time; `plugins/soleur/test/cloud-init-user-data-size.test.ts:352` enforces `BASTION_GZIP_BUDGET = 31_800` (node-zlib connector-OFF ~30,188 B; real Terraform `base64gzip` stored ~31,412 B pre-`#13771`, ~1,000–1,200 B real headroom under 32,768 B; connector-ON ~27,256 B, ~5,512 B headroom) and `WEB_GZIP_BUDGET = 25_900` (~25,660 B, +0 ± 12 B delta). Keep `bastion-egress.sh` additions concise and prose-free, and confirm Terraform `STORED_N` via `bastion.test.sh` (`BUDGET`).
- **`.github/workflows/apply-web-platform-infra.yml` 488,000 B cap (485,000 B re-arm):** Current size 459,995 B; `#14823` delta is `+0 B`.
- **Lockfiles unchanged:** `bastion-jump-inputs.lock`, `bastion-connector-origins.lock` (private origins only — `api.cftunnel.com:443` is NOT added), and `tunnel-connector-holders.lock` stay unchanged. R11 freeze is inert (`local.jump_holder = "web-1"` in `tunnel.tf:41`).

### Vendor-tier reality check

- **Hetzner Cloud:** `cpx12`/`cpx22` stock preflight runs in `bastion-host-replace.yml`/`web-host-replace`; like-for-like replacement has €0 monthly cost delta. `soleur-bastion` is IPv4-only (`ipv6_enabled = false`), so `getent ahostsv4` via allowlisted Hetzner DNS (`185.12.64.1/2`) is mandatory.
- **Cloudflare Zero Trust Tunnel:** Multi-connector HA (`web-2` + `soleur-bastion`) and `TUNNEL_POST_QUANTUM=true` run on the existing tier with €0 cost delta.
- **Better Stack / Sentry:** Zero new resources, quotas, or monitors.

## Downtime & Cutover

- **Offline-inducing operation:** Post-merge replacement of `hcloud_server.bastion` (`bastion-host-replace`) and `hcloud_server.web["web-2"]` (`web-host-replace`), which power off and recreate one VM at a time. (Merging `#14823` itself triggers `web-platform-release.yml`'s standard rolling web-container deploy on `web-1`/`web-2` and executes zero VM/cloud-init mutations.)
- **Zero-downtime cutover path (default):**
  1. `local.jump_holder = "web-1"` (`apps/web-platform/infra/tunnel.tf:41`) and `var.tunnel_connector_holders = ["web-2", "bastion"]` (`apps/web-platform/infra/variables.tf:265`).
  2. Replace `soleur-bastion` FIRST: `web-2` serves `deploy.`, `ssh.`, and `registry.` continuously while `soleur-bastion` drains (`shutdown_before_deletion = true`, `--grace-period 30s`) and rebuilds (~3 min typical vs 9-min Better Stack heartbeat threshold). `app.soleur.ai` is served directly and unaffected. Verify `count=2`, `version_verdict=versions_ok`, `pqc_verdict=pq_strict`, `client_version=2026.12.2` via `scripts/tunnel-connector-census.sh` before proceeding.
  3. Replace `web-2` SECOND: the freshly verified `soleur-bastion` (`2026.12.2`) serves the tunnel continuously while `web-2` rebuilds (preserving `hcloud_volume.workspaces["web-2"]`).
  4. **Rollback:** If `soleur-bastion` fails `fresh_boot_ready` or `tunnel_connector` registration during step 2, `web-2` stays online with zero management-plane downtime; revert `#14823` (rotating back to `Previous known-good pin` `2026.12.0` per `cloudflared.provenance.md` rollback procedure) and re-run `bastion-host-replace`.
- **Residual downtime:** None (0 s management-plane or user-facing downtime; no maintenance window required).

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-327`** (`knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`) via an append-only `2026-12-29` addendum (in-scope deliverable per `wg-architecture-decision-is-a-plan-deliverable`, CTO T5):
  - Record Option A-baseline-rule (`soleur_egress_cf_bootstrap` IPv4 set + `meta skuid cloudflared` `tcp/443` rule strictly after `169.254.169.254 drop`, gated by `bastion_tunnel_connector` + `CF_BOOTSTRAP_HOST=api.cftunnel.com`, element-only dynamic refresh with optional all-or-nothing `SKIP-CF:` outside `ALLOW='...'` preserving `len(optional) == 1` inside `ALLOW='...'`).
  - Record the refresh-time DNS-outage emptying window (because `bastion-egress.sh` reloads `include "$BASELINE"` atomically every 5 min, an `api.cftunnel.com` DNS outage after boot leaves `soleur_egress_cf_bootstrap` empty until recovery while established `7844` tunnels stay up).
  - Record measured post-edit connector-OFF and connector-ON `BUDGET` byte counts, the accepted `skuid cloudflared` shared Cloudflare Anycast SNI residual (parallel to the `2026-11-29` Better Stack addendum, narrower because bound to unprivileged `skuid cloudflared`), rejected alternatives (static IPs, static `/13` CIDR, generic `add rule` synthesis, mandatory DNS failure mode), and cross-reference to the `2026-12-07` owner-only/base-check rules for T4 replace.

### C4 views

- Read all three `.c4` files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS on base HEAD):
  - **External human actors:** unchanged (operator/developer SSH jump flow already modeled).
  - **External systems / vendors:** Cloudflare Zero Trust Tunnel (`tunnel`) and GitHub Actions (`github`) already modeled (`#external`); `api.cftunnel.com` is Cloudflare's tunnel control-plane bootstrap endpoint inside the existing `tunnel` external system (no new vendor or external system node).
  - **Containers / data stores touched:** `bastion` container already modeled; no new container or data store.
  - **Actor/container/edge descriptions changed:** Update BOTH `knowledge-base/engineering/architecture/diagrams/model.c4:600-605` (`bastion` container egress description) AND `knowledge-base/engineering/architecture/diagrams/model.c4:1336` (`bastion -> tunnel` edge technology + description) to include conditional `soleur_egress_cf_bootstrap` (`api.cftunnel.com tcp/443` bootstrap) alongside `udp+tcp/7844, TUNNEL_POST_QUANTUM=true`. Keep `views.c4` and `spec.c4` unchanged (`bastion` and `tunnel` are already included in `views.c4:91,94`), and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.
  - Validate with `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash plugins/soleur/test/c4-model-freshness.test.sh`, and `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts`.

### Sequencing

- The `ADR-327` addendum, `model.c4` edit, and `model.likec4.json` regeneration land in this `#14823` PR alongside the bastion egress and `2026.12.2` pin changes. Live hosts (`soleur-bastion` and `web-2`) remain on `2026.10.4` until the post-merge T4 follow-up replace workflows complete; `scripts/encryption-posture-ledger.json` states this committed-vs-live distinction explicitly on both rows.

## Guard Contract

### Guard 1 — Bastion connector bootstrap egress lint and static smuggling guard

**Property.** When `soleur-cloudflared.service` is installed on a rendered bastion (`CF_UNIT in files`), the bastion admits `tcp/443` egress for `skuid cloudflared` exclusively via one statically declared `@soleur_egress_cf_bootstrap` set and rule in `bastion-nftables.conf` placed strictly after `169.254.169.254 drop`, referenced by no other UID or rule, populated exclusively from exact-literal `CF_BOOTSTRAP_HOST=api.cftunnel.com` public IPv4 DNS answers, with zero static elements (`add element` / `create element` / inline `elements =`) in `bastion-nftables.conf` and zero smuggled nft rule/chain/table/set/element mutations in `bastion-egress.sh`.

**Assembly.** Structural chokepoint across three artifacts checked together by `apps/web-platform/infra/lib/bastion-lint.py` (`egress()`), keeping `base_stmts` and `script_stmts` strictly separate: (1) `/etc/soleur/bastion-nftables.conf` parsed as an ordered statement sequence whitelisting `flush ruleset` and `add (table|chain|set|rule) inet soleur_bastion`, pinning `md_drop`, exact `add set` (`{ type ipv4_addr; }`), exact `@soleur_egress_cf_bootstrap` / `CF_USER` rule dispatch, and banning `add|create element` and `elements =`; (2) `/etc/soleur/bastion-egress.env` parsed line-by-line for `CF_BOOTSTRAP_HOST` multiplicity and exact value; (3) comment-stripped `/usr/local/sbin/bastion-egress.sh` scanned for banned nft mutation verbs (`insert|create|replace|delete|flush`), `elements =`, non-canonical `nft` calls, exact top-level `add (rule|chain|table|set)` parity, and exact allowlisted `BATCH+=` forms (`soleur_egress_logs`, `soleur_egress_cf_bootstrap`). Exercised by `apps/web-platform/infra/bastion.test.sh` against both Terraform-rendered `on` and `off` cloud-init fixtures (`CN_RED` for `$TPL`, `egress_row ... sh` / `EG_RED_N` for `$EGRESS_SH`, plus connector-ON full-batch `nft -c`).

**Threat model.** Accidental or adversarial widening of bastion egress by: (a) granting `tcp/443` to a broader UID set (`root`, `_apt`, `{ cloudflared, root }`) or adding a second rule targeting `@soleur_egress_cf_bootstrap` for a non-`cloudflared` UID (exploiting `daddrs() == []` fallthrough) or widening destination/port (`104.18.0.109`, `/13`, `@soleur_egress_allow`, `80`, `udp/443`) or citing the wrong consumer; (b) placing the bootstrap rule above `169.254.169.254 drop`; (c) smuggling a static `add element` / `create element` / inline `elements = { 10.0.1.20 }` into `bastion-nftables.conf` to bypass `bad_answer()`; (d) smuggling an unlinted `BATCH+="add|insert|replace rule ..."` or `BATCH+="add element ... soleur_egress_allow { 10.0.1.20 }"` inside `bastion-egress.sh`; or (e) mutating `CF_BOOTSTRAP_HOST` to an attacker-controlled hostname, quoting/indenting it, or duplicating the key. Out of scope (accepted residual): TLS SNI spoofing by a compromised `cloudflared` process against Cloudflare's shared Anycast edge IPs (`104.18.x.x`), bounded to unprivileged `skuid cloudflared` and documented in `ADR-327`.

**Mutation matrix:**

| Mutation | Target | Expected | Class |
|---|---|---|---|
| Replace `meta skuid cloudflared` with `meta skuid { cloudflared, root }` or `meta skuid _apt` on the bootstrap rule, or change comment to `"soleur-egress: cloud-init"` | `bastion-nftables.conf` | RED (`bastion-lint.py`) | UID / consumer widening |
| Keep the compliant `cloudflared` bootstrap rule AND append `add rule inet soleur_bastion output meta skuid _apt ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: bastion-egress.service"` | `bastion-nftables.conf` | RED (`bastion-lint.py`) | Second-member cross-UID `@set` fallthrough |
| Change bootstrap destination to `104.18.0.109` / `104.16.0.0/13` / `@soleur_egress_allow` or port to `udp dport 443` / `tcp dport { 80, 443 }`, or declare 0 or 2 `soleur_egress_cf_bootstrap` sets | `bastion-nftables.conf` | RED (`bastion-lint.py`) | Destination/port widening & set cardinality |
| Move the bootstrap rule above `add rule inet soleur_bastion output ip daddr 169.254.169.254 drop` | `bastion-nftables.conf` | RED (`bastion-lint.py`) | Order / metadata-drop bypass |
| Add static `add element inet soleur_bastion soleur_egress_cf_bootstrap { 10.0.1.20 }` OR inline `elements = { 10.0.1.20 };` inside `add set` while `bastion-egress.sh` still passes `bad_answer()` | `bastion-nftables.conf` | RED (`bastion-lint.py`) | Pre-condition holds, property fails (static element bypass) |
| Append `BATCH+="add rule ..."`, `BATCH+="insert rule ..."`, or `BATCH+="add element inet soleur_bastion soleur_egress_allow { 10.0.1.20 }"` inside `bastion-egress.sh` | `bastion-egress.sh` | RED (`bastion-lint.py` via `egress_row ... sh`) | Smuggled rule / element bypass |
| Change `CF_BOOTSTRAP_HOST=api.cftunnel.com` to `evil.example.com`, `"api.cftunnel.com"`, indented/exported, trailing `# comment`, or duplicate the line | `bastion-egress.env` | RED (`bastion-lint.py` + `bastion-egress.sh` non-zero before `nft`) | Env host injection / syntax / multiplicity |
| Force `bastion-lint.py` to exit 0 with empty findings on a mutated `CN_RED`/`EG_RED_N` fixture or drop a `bastion.test.sh` case below `MIN_CASES` | `bastion.test.sh` harness | RED (`MIN_CASES` / `CN_RED` / `EG_RED_N` assertion) | Dispatch vacuity / harness integrity |
| Must-PASS non-canonical: add `# note: static add rule lives in bastion-nftables.conf` comment in `bastion-egress.sh` and resolve `api.cftunnel.com` to `104.18.0.109` + `198.51.100.12` | `bastion-egress.sh` + `bastion-lint.py` | GREEN | Must-PASS non-canonical (comment normalization + `.0.` octet) |

### Guard 2 — Bastion connector-off zero-artifact parity

**Property.** When `bastion_tunnel_connector = false`, the rendered bastion cloud-init contains zero `CONN_ART` tokens anywhere, zero `CF_BOOTSTRAP_HOST`, `soleur_egress_cf_bootstrap`, or `api.cftunnel.com` tokens in any rendered field outside raw `/usr/local/sbin/bastion-egress.sh`, fails closed under `nft -c` if `CF_BOOTSTRAP_HOST` is injected into a connector-OFF host's env, and executes zero `api.cftunnel.com` DNS lookups at runtime.

**Assembly.** Structural chokepoint over the full connector-OFF render produced from `apps/web-platform/infra/bastion-cloud-init.yml`, verified by: (1) extended `off_ok` in `apps/web-platform/infra/bastion.test.sh` (whole-render `CONN_ART` grep PLUS YAML-parsed scan of every rendered field other than `write_files[/usr/local/sbin/bastion-egress.sh]` forbidding `CF_BOOTSTRAP_HOST|soleur_egress_cf_bootstrap|api\.cftunnel\.com`); (2) `egress()` in `apps/web-platform/infra/lib/bastion-lint.py` (`CF_UNIT not in files`); (3) dynamic `bastion-egress.sh` execution with stubbed `getent` + connector-OFF `nft -c` Row 7 + tampered-env `nft -c` check; and (4) container boot rehearsal `assert_B1` in `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`.

**Threat model.** A connector-only directive or `cloudflared` literal leaking outside `%{ if bastion_tunnel_connector ~}` or into raw `bastion-egress.sh`, causing `nft -c -f` `Error: User does not exist` (FAULT-A) on connector-OFF boots or leaving dormant env/nftables surface on a non-connector bastion. Out of scope: runtime root tampering on an already-compromised host (mitigated in depth because `nft -c -f -` rejects `add element ... soleur_egress_cf_bootstrap` against the connector-OFF baseline).

**Mutation matrix:**

| Mutation | Target | Expected | Class |
|---|---|---|---|
| Move `CF_BOOTSTRAP_HOST=api.cftunnel.com` outside `%{ if bastion_tunnel_connector ~}` in `bastion-cloud-init.yml` | `bastion-cloud-init.yml` | RED (`off_ok` non-script scan, `hb_render_ok`, `bastion-lint.py`) | Connector-OFF env leakage |
| Move `add set ... soleur_egress_cf_bootstrap` or its `add rule` outside `%{ if bastion_tunnel_connector ~}` in `bastion-cloud-init.yml` | `bastion-cloud-init.yml` | RED (`off_ok` non-script scan + `CONN_ART` on rule, `bastion-lint.py`) | Connector-OFF set/rule leakage |
| Add a literal `cloudflared` token (even in a header comment) inside `bastion-egress.sh` | `bastion-egress.sh` | RED (Guard 1 mutant 2a `off_ok` `CONN_ART`) | Shared raw-script `CONN_ART` contamination |
| Remove the `CF_BOOTSTRAP_HOST` zero-count guard in `bastion-egress.sh` so `api.cftunnel.com` is queried unconditionally | `bastion-egress.sh` | RED (`bastion.test.sh` stub-`getent` OFF test) | Unconditional OFF lookup |
| Inject `CF_BOOTSTRAP_HOST=api.cftunnel.com` into a connector-OFF `/etc/soleur/bastion-egress.env` fixture | `bastion-egress.env` (OFF fixture) | RED (`bastion-lint.py` + `nft -c` missing set) | Fail-closed OFF tampering |
| Skip invoking `off_ok` or `assert_B1` (`ROW_CASES[B1]` / `MIN_CASES` deficit) | `bastion.test.sh` / rehearsal harness | RED (`MIN_CASES` / `ROW_CASES[B1]` floor) | Dispatch vacuity / harness integrity |
| Must-PASS non-canonical: connector-OFF render with custom `bastion_egress_heartbeat_host` and unrelated blank/comment lines in `bastion-egress.env` | `bastion-egress.sh` + `bastion-lint.py` | GREEN | Must-PASS non-canonical |

### Guard 3 — Bastion runtime egress isolation and optional-SKIP resilience

**Property.** Under a live kernel nftables ruleset on connector-ON rehearsal C1 (both post-boot and post-`bastion-egress-refresh.service`), `skuid cloudflared` reaches `https://api.cftunnel.com:443` while `tcp/80`, non-bootstrap HTTPS destinations, and every non-`cloudflared` UID (`root`, `_apt`, `nobody`) are dropped by kernel nftables (against neighbour-verified live `:80` and `:443` listeners); and on DNS failure, timeout, or any `bad_answer` for `api.cftunnel.com`, `bastion-egress.sh` admits zero elements into `soleur_egress_cf_bootstrap`, logs `SKIP-CF:` without colliding with `^\[bastion-egress\] SKIP:`, loads mandatory sets, and writes `/run/bastion-egress.ok`.

**Assembly.** Two complementary chokepoints: (1) dynamic execution of `apps/web-platform/infra/bastion-egress.sh` with 3-line `STREAM`/`DGRAM`/`RAW` stubbed `getent` and `nft` in `apps/web-platform/infra/bastion.test.sh` asserting exact `nft` batch output across clean, boundary-public (`104.18.0.109`, `100.63.255.255`, `100.128.0.1`, `223.255.255.255`), NXDOMAIN, instant `exit 124` timeout, private/link-local/RFC6598/multicast/reserved/leading-zero/`>255`, and valid-first-then-poisoned mixed answers; (2) kernel-enforced `setpriv` + `curl` probes (backed by neighbour liveness on `$PFX.24:80` and `:443`) and pre/post-refresh `nft -n list chain/set` inspection in `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` C1.

**Threat model.** (a) A syntactic rule passing static lint while failing to load or isolate traffic in kernel nftables (wrong set lookup, wrong UID match, refresh wiping the bootstrap set, or CLOSED probes passing vacuously against an unbound `:80` port); (b) partial-admission bug where a valid-first-then-poisoned DNS answer (`198.51.100.8 10.0.1.20`) admits the poisoned IP, or an octet `>255` crashes `nft -c` on an optional row; (c) availability DoS where a transient `api.cftunnel.com` DNS error bricks `egress_load` or hijacks `kernel_marker_first_post`'s `SKIP:` detail. Out of scope: live upstream `cloudflared 2026.12.2` binary handshake against Cloudflare's production edge (rehearsal C1 stubs `/usr/bin/cloudflared`; live proof is required in the post-merge T4 follow-up replace).

**Mutation matrix:**

| Mutation | Target | Expected | Class |
|---|---|---|---|
| Remove `public_answers` / `bad_answer` call on `api.cftunnel.com` answers and feed valid-first-then-poisoned `198.51.100.8 10.0.1.20` (or `198.51.100.256`) | `bastion-egress.sh` | RED (`bastion.test.sh` mixed-answer & `>255` tests) | Pre-condition holds (valid IP present), property fails (private/invalid IP admitted) |
| Change `api.cftunnel.com` NXDOMAIN / `exit 124` / `bad_answer` handler from `SKIP-CF:` to `die`, or log `[bastion-egress] SKIP:` instead of `SKIP-CF:` | `bastion-egress.sh` | RED (`bastion.test.sh` optional-SKIP & non-collision assertions) | Mandatory regression / `_km_s` crosstalk |
| Omit `add element ... soleur_egress_cf_bootstrap` during boot or `bastion-egress-refresh.service` | `bastion-egress.sh` | RED (C1 `c1setboot` / `c1setrefresh` + `curl` OPEN probe + capture log hit) | Order / lifetime window (boot + refresh preservation) |
| Add a second `skuid cloudflared` accept rule or open `tcp/443` to `root`/`_apt` in C1 nftables | `bastion-nftables.conf` | RED (C1 `c1rules` count != 4 + `setpriv` CLOSED probe) | Second-member / cross-UID escape |
| Drop a C1 `setpriv` probe, neighbour liveness check, or lower `ROW_CASES[C1]` below expected count | `bastion-runcmd-rehearsal.test.sh` | RED (`ROW_CASES` / `MIN_CASES` floor) | Dispatch vacuity / harness integrity |
| Must-PASS non-canonical: `api.cftunnel.com` returns 3 public IPv4 addresses (`104.18.0.109`, `100.63.255.255`, `223.255.255.255`) in shuffled 3-line `STREAM`/`DGRAM`/`RAW` order with duplicates | `bastion-egress.sh` | GREEN (deduped sorted element set, `nft -c` valid) | Must-PASS non-canonical (fixture shape + boundary direction) |

## Technical Considerations

- **IPv4-only bastion:** `hcloud_server.bastion` sets `ipv6_enabled = false`; `bastion-egress.sh` resolves `api.cftunnel.com` strictly via shared `resolve_v4()` (`timeout 10 getent ahostsv4`).
- **Single atomic `nft -f` swap:** The baseline (`bastion-nftables.conf`) and all `add element` lines (including `soleur_egress_cf_bootstrap` when populated, appended with a real embedded newline) load in one `nft -f` transaction after `nft -c -f -` pre-validation.
- **Zero `CONN_ART` tokens in `bastion-egress.sh`:** Every code line, log line (`[bastion-egress] SKIP-CF: api.cftunnel.com`), and comment in `bastion-egress.sh` MUST avoid every `CONN_ART` token (`cloudflared|bastion-connector|TUNNEL_TOKEN|TUNNEL_POST_QUANTUM|dport 7844|connector_id|bastion_tunnel|webhook-tls-ca`) so Guard 1 stays intact.
- **Byte budget headroom:** Connector-OFF `bastion-cloud-init.yml` has ~1,000–1,200 B real Terraform headroom under Hetzner's 32,768 B cap (`BASTION_GZIP_BUDGET = 31_800` model). Keep edits to `bastion-egress.sh` compact (~20–30 lines, single clause on line 25) and verify both Terraform `STORED_N` (`bastion.test.sh` `BUDGET`) and `cloud-init-user-data-size.test.ts`.
- **C1 fixture CA `nameConstraints` & teardown:** `bastion-runcmd-rehearsal.test.sh:482` sets `nameConstraints=critical,permitted;DNS:...` — add `,permitted;DNS:api.cftunnel.com`, mint `$WORK/pki-cf`, reuse `$WORK/stub.py` (dual `:80`/`:443`) on `$PFX.24`, verify neighbour liveness on both ports, and add `"$C-cf"` + `"$C-logs"` to `docker rm -f` in `gather()` and `run_wave()`.
- **No `bastion-connector.sh probe` coupling:** Do NOT probe `api.cftunnel.com` inside `bastion-connector.sh probe`, because a failed `probe` skips `systemctl enable --now soleur-cloudflared.service` and would prevent automatic self-healing after a transient boot-time DNS outage.
- **Bash strict-mode safety (`set -euo pipefail`):** Count `CF_BOOTSTRAP_HOST` on comment-stripped `$ENV_FILE` with `|| true` AND verify `[[ "$cf_count" =~ ^[0-9]+$ ]] || die ...` so `grep` exit 2 (I/O error) never silently evaluates as `0`.

## User-Brand Impact

- **If this lands broken, the user experiences:** Merging `#14823` triggers `web-platform-release.yml` (rolling container build, zot mirror using bumped `cloudflared 2026.12.2`, and container deploy to `web-1`/`web-2`) and `apply-web-platform-infra.yml` Stage 2 (CI SSH bridge using `cloudflared 2026.12.2` with zero Terraform diffs), while performing zero VM/cloud-init mutations on live `soleur-bastion` or `web-2`. If the CI bridge pin were broken, zot mirror or Stage 2 CI would fail loudly before container rollout (`app.soleur.ai` stays live on the previous container). If the bastion egress rule were broken on a future `bastion-host-replace`, `soleur-bastion`'s backup tunnel connector fails to register (caught by `bastion_boot_verify`, Sentry `web-platform` `tunnel_connector_start warning`, and `connector_census` `under_expected` while `web-2` keeps `deploy.`/`ssh.`/`registry.` online).
- **If this leaks, the user's data / workflow / money is exposed via:** No end-user PII, workspace data, auth tokens, or payment secrets live on `soleur-bastion` (`soleur-cloudflared.service` holds only `TUNNEL_TOKEN` under unprivileged `skuid cloudflared` and cannot read SSH host keys, jump logs, or metadata `169.254.169.254`). A compromised `cloudflared` process already holds `TUNNEL_TOKEN` and port `7844`; the incremental SNI residual on shared Cloudflare Anycast `104.18.x.x:443` exposes no user data.
- **Brand-survival threshold:** `none`
- `threshold: none, reason: Infrastructure-only bastion egress allowlist and cloudflared binary pin maintenance touching zero end-user auth, tenant data, billing, or public webapp paths, with zero VM/cloud-init mutations on merge and HA tunnel failover on web-2.`

## Observability

```yaml
liveness_signal:
  what: "cloudflared pin parity across provenance, workflows, actions, cloud-init templates, and bastion egress lint; post-replace live tunnel connector count/floor/PQC census (count=2, versions_ok, pq_strict, 2026.12.2)"
  cadence: "per-PR CI + daily scheduled-rule-audit (45-day release-age check) + every-15-min scheduled-inngest-health connector_census + 5-min bastion-egress.timer on bastion"
  alert_target: "GitHub Actions workflow run log / required CI check, Sentry web-platform project (boot/connector warning and fatal events; bastion-identity holds non-paging connector_id info only), Better Stack soleur-bastion-prd heartbeat (egress stamp + ssh.service), and scheduled-inngest-health action-required GitHub issues ([ci/tunnel-connector-drift], [ci/tunnel-connector-version])"
  configured_in: "scripts/cloudflared-compliance-probe.sh; .github/workflows/rule-audit.yml; .github/workflows/scheduled-inngest-health.yml; apps/web-platform/infra/bastion-cloud-init.yml"
error_reporting:
  destination: "GitHub Actions workflow run log (Layer 6), Sentry web-platform project (boot/connector warning and fatal _emit events; bastion-identity has default_rules=false and receives only non-paging tunnel_connector info), and scheduled-inngest-health GitHub issues"
  fail_loud: "Config/multiplicity errors on CF_BOOTSTRAP_HOST die before nft -f (failing bastion-egress.service -> Sentry web-platform fresh_boot_not_ready_egress_load); runtime DNS failures log [bastion-egress] SKIP-CF: api.cftunnel.com to local volatile journald (bastion runs no Vector) and leave soleur_egress_cf_bootstrap empty; boot-time connector start failures extract the last SKIP-CF: line into Sentry web-platform tunnel_connector_start warning detail, and sustained connector loss files [ci/tunnel-connector-drift] via scheduled-inngest-health.yml"
failure_modes:
  - mode: "Pin drift between cloudflared.provenance.md, workflows, composite actions, cloud-init templates, or iron-proxy-image-pin.test.ts"
    detection: "Layer 6 workflow run log / ::error:: — scripts/cloudflared-compliance-probe.sh and apps/web-platform/infra/cloudflared-pin-staleness.test.sh exit non-zero in CI"
    alert_route: "GitHub Actions required CI failure blocking merge (workflow run log)"
  - mode: "Bastion egress widening, connector-OFF artifact leak, static add element / elements =, or smuggled add/insert/replace rule"
    detection: "Layer 6 workflow run log / ::error:: — apps/web-platform/infra/lib/bastion-lint.py, apps/web-platform/infra/bastion.test.sh, and apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh fail RED in CI"
    alert_route: "GitHub Actions required CI failure blocking merge (workflow run log)"
  - mode: "Transient or persistent api.cftunnel.com DNS lookup failure or poisoned private IP answer on soleur-bastion"
    detection: "At boot, bastion-cloud-init.yml extracts [bastion-egress] SKIP-CF: api.cftunnel.com from local bastion-egress.service journald (unshipped; bastion runs no vector) into Sentry web-platform tunnel_connector_start warning detail (Sentry monitor / release context); at steady state, persistent connector loss triggers scheduled-inngest-health.yml connector_census under_expected (Layer 6 workflow run log / ::error::)"
    alert_route: "Sentry web-platform boot-stage warning + scheduled-inngest-health.yml action-required GitHub issue [ci/tunnel-connector-drift] (no Better Stack page on connector_census; soleur-bastion-prd Better Stack heartbeat covers egress stamp + ssh.service only)"
  - mode: "Live connector runs below the 2026.10.2 eMudhra advisory floor or remains on 2026.10.4 / non-PQC after replace"
    detection: "Layer 6 workflow run log / ::error:: — scripts/tunnel-connector-census.sh in scheduled-inngest-health.yml checks Cloudflare Tunnel connections API; below-floor (<2026.10.2) files [ci/tunnel-connector-version]; pqc_verdict and exact client_version=2026.12.2 are non-paging SOLEUR_ORIGIN_HOST_CHURN workflow run log breadcrumbs verified explicitly during the T4 post-replace gate"
    alert_route: "scheduled-inngest-health.yml action-required GitHub issue [ci/tunnel-connector-version] for <2026.10.2; T4 follow-up verification gate for 2026.12.2 + pq_strict"
logs:
  where: "GitHub Actions workflow run log (CI + scheduled-inngest-health.yml); Sentry web-platform (boot/connector warnings & errors) and bastion-identity (non-paging connector_id info); local volatile systemd journald on soleur-bastion (unshipped — no Vector)"
  retention: "GitHub Actions 90 days; Sentry 30 days; bastion journald volatile/local bounded until next host replace"
discoverability_test:
  command: "bash scripts/cloudflared-compliance-probe.sh"
  expected_output: "PINS_OK"
```

## Encryption Posture

```yaml
at_rest:
  - store: "soleur-bastion root disk (/etc/soleur/bastion-egress.env, /etc/soleur/bastion-nftables.conf, /etc/soleur/bastion-tunnel.env)"
    mechanism: "Hetzner Cloud ephemeral root volume without LUKS; /etc/soleur/bastion-tunnel.env is mode 0640 root:cloudflared and /etc/soleur/bastion-egress.env is mode 0644 root:root containing only non-secret public hostnames"
    evidence: "apps/web-platform/infra/bastion-cloud-init.yml (/etc/soleur/bastion-egress.env, /etc/soleur/bastion-tunnel.env, /etc/soleur/bastion-nftables.conf); scripts/encryption-posture-ledger.json (bastion entries)"
    defends_against: "Cross-user local secret disclosure on bastion via POSIX file permissions, non-root User=cloudflared isolation, and immutable cattle rebuilds"
    does_not_defend: "Physical disk seizure or Hetzner host-hypervisor inspection of ephemeral bastion root disk (contains TUNNEL_TOKEN and SSH host key; no end-user PII or workspace data)"
    disclosed_as: "Internal infrastructure host documented in ADR-327 and scripts/encryption-posture-ledger.json; no end-user data stored"
    live_verification: "bash apps/web-platform/infra/bastion.test.sh && python3 scripts/lint-encryption-posture.py"
in_transit:
  - connection: "soleur-bastion (skuid cloudflared) -> api.cftunnel.com:443 (TUN-11732 post-quantum bootstrap /v1/root-ca and /v1/bootstrap)"
    tls: "TLS 1.2+ (negotiates TLS 1.3 + X25519MLKEM768 via Go 1.27.5 crypto/tls default; TUN-11733 enforces TLS 1.3 minimum on edge port 7844)"
    cert_verification: "on (standard system/Go root CA verification of api.cftunnel.com certificate; Bearer TUNNEL_TOKEN transmitted only over verified HTTPS)"
    does_not_defend: "TLS SNI spoofing by a compromised cloudflared process dialing another Cloudflare-proxied domain hosted on the same shared Anycast VIPs (104.18.0.109/104.18.1.109); DNS poisoning of api.cftunnel.com to an arbitrary public IP (mitigated at TLS layer because the attacker lacks a valid api.cftunnel.com certificate)"
    disclosed_as: "Internal Cloudflare Tunnel control-plane bootstrap documented in ADR-327 (2026-12-29 addendum) and scripts/encryption-posture-ledger.json"
  - connection: "soleur-bastion and web-2 (cloudflared) -> Cloudflare edge udp+tcp/7844 (TUNNEL_POST_QUANTUM=true)"
    tls: "TLS 1.3 + X25519MLKEM768 strict (committed 2026.12.2 templates via TUN-11733/TUN-11734; live hosts remain on 2026.10.4 X25519MLKEM768/P256Kyber768Draft00 until post-merge T4 host replace)"
    cert_verification: "on (Cloudflare Tunnel edge certificate + pinned /etc/soleur/webhook-tls-ca.pem origin probe)"
    does_not_defend: "Compromise of Cloudflare edge termination or TUNNEL_TOKEN theft on a running host"
    disclosed_as: "scripts/encryption-posture-ledger.json (web-2 and bastion tunnel connector rows)"
```

## Scope Check

### Ask Mapping

| Quoted ask (from `#14823`) | Plan item | Status |
|---|---|---|
| "Evaluate and design minimal conditional `tcp/443` egress for `skuid cloudflared` to `api.cftunnel.com` (`104.18.0.109` / `104.18.1.109` or narrowest Cloudflare-documented CIDR/set, with security-sentinel + CTO review of SNI/shared-CDN residual)" | Phase 1 (Option A-baseline-rule in `bastion-cloud-init.yml`, `bastion-egress.sh`), Security Sentinel review, CTO Rulings T1–T3 persisted in `decision-challenges.md` | mapped |
| "across: `apps/web-platform/infra/bastion-egress.sh`, `apps/web-platform/infra/lib/bastion-lint.py`, `apps/web-platform/infra/bastion.test.sh`, `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`" | Phase 1 edits to all four files plus `bastion-cloud-init.yml` (required to declare the conditional set/rule/env without weakening Guard 1) | mapped |
| "Bump the `cloudflared` pin from `2026.12.0` to `2026.12.2` (or latest `>= 2026.12.2`) per `apps/web-platform/infra/cloudflared.provenance.md` §Bump procedure and remove the `## Holdback: 2026.12.2+ (TUN-11732)` section." | Phase 2 (verified `2026.12.2` is latest live release; updates `cloudflared.provenance.md`, removes holdback, rotates `Previous known-good pin`, bumps all 15 `.github/` + 2 `cloud-init` + `iron-proxy-image-pin.test.ts` pin sites) | mapped |
| "Complete before `2027-01-17` (45-day release-age trip point for `2026.12.0` in `.github/workflows/rule-audit.yml`)." | Phase 2 updates `Upstream release date` to `2026-12-17T17:26:42Z` (resetting the 45-day window to `2027-01-31`) | mapped |

### Plan-Item Provenance

| Plan item | Origin | Justification (for `inferred` items) |
|---|---|---|
| `apps/web-platform/infra/bastion-egress.sh`, `lib/bastion-lint.py`, `bastion.test.sh`, `bastion-runcmd-rehearsal.test.sh` | asked | Directly enumerated in `#14823` §Proposed Fix item 1. |
| `apps/web-platform/infra/bastion-cloud-init.yml` | asked | Named in `#14823` §Problem and required both for the `.deb` pin bump (§Proposed Fix item 2) and for Option A-baseline-rule conditional set/rule/env placement inside `%{ if bastion_tunnel_connector ~}` to preserve Guard 1 (`CONN_ART`). |
| `apps/web-platform/infra/cloudflared.provenance.md`, `cloud-init.yml`, 2 composite actions, 12 `.github/workflows/*.yml` | asked | Required by `#14823` §Proposed Fix item 2 ("per `apps/web-platform/infra/cloudflared.provenance.md` §Bump procedure") and enforced atomically by `apps/web-platform/infra/cloudflared-pin-staleness.test.sh` and `scripts/cloudflared-compliance-probe.sh`. |
| `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` | inferred | Hardcodes `"cloudflared-version": "2026.12.0"` and `"cloudflared-sha256": "55a73f40..."` against `iron-proxy-image-mirror.yml`; CI fails immediately if not updated in lockstep with Phase 2. |
| `bastion-lint.py` closing `BATCH+="add\|insert\|replace ..."` and static `add element` / `elements =` / `@set` fallthrough blind spots | inferred | Safety/guard integrity finding from Security Sentinel + CTO T1 + Plan Review: without closing these blind spots, the new `soleur_egress_cf_bootstrap` mechanism could be bypassed by a static element, inline `elements =`, cross-UID `@set` rule, or `BATCH+=` rule injection. |
| `ADR-327` addendum, `model.c4`, `model.likec4.json` | inferred | Mandated in-PR by `wg-architecture-decision-is-a-plan-deliverable` + CTO T5 because widening `soleur-bastion`'s egress boundary changes `ADR-327` and falsifies `model.c4:600-605,1336` (`udp+tcp/7844` only); `c4-model-freshness.test.sh` requires regenerating `model.likec4.json`. |
| `scripts/encryption-posture-ledger.json` (both `web-2` and `bastion` rows) | inferred | Mandated by CTO T5 + `scripts/lint-encryption-posture.py`: both rows currently cite `cloudflared 2026.12.0` (and bastion cites `udp/tcp 7844` only); must stay truthful to committed `2026.12.2` + `api.cftunnel.com:443` + SNI residual without misstating live `2026.10.4` hosts. |
| Two tracked GitHub follow-up issues (T3 systemd hardening, T4 ordered live replace) | inferred | Mandated by `wg-when-deferring-a-capability-create-a` and CTO T3/T4 so neither unrehearsed systemd hardening nor live host verification is silently dropped. |

### Split Assessment

- Subsystem roots touched: `4` (`apps/web-platform`, `.github`, `scripts`, `knowledge-base`)
- Total files edited/created: `26` edited, `0` created (`26` total)
- Recommendation: **single PR** — Although 4 roots / 26 files crosses the advisory split threshold, the change is one atomic unit requested by `#14823`: `apps/web-platform/infra/cloudflared-pin-staleness.test.sh` and `scripts/cloudflared-compliance-probe.sh` enforce that all 17 pin files across `.github/` and `apps/web-platform/` move together in one commit; the bastion egress change is the direct prerequisite for the `2026.12.2` pin bump (`TUN-11732`); and `wg-architecture-decision-is-a-plan-deliverable` prohibits deferring the 3 `knowledge-base/` ADR/C4 files to a follow-up PR. Splitting would either ship a red pin-parity gate or leave `cloudflared` un-bumped across two cycles for zero risk reduction.

## Acceptance Criteria

- [ ] **AC1 (Conditional baseline & env):** `apps/web-platform/infra/bastion-cloud-init.yml` appends `add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }` and `add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"` at the bottom of `%{ if bastion_tunnel_connector ~}` strictly after `add rule inet soleur_bastion output ip daddr 169.254.169.254 drop`, writes `CF_BOOTSTRAP_HOST=api.cftunnel.com` inside `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-egress.env`, extracts `^\[bastion-egress\] SKIP-CF:` into `tunnel_connector_start` failure detail, and pins `bastion-connector.sh install 2026.12.2 a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9`. `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/bastion.tf` exits `0`.
- [ ] **AC2 (Element-only dynamic refresh & strict parsing):** `apps/web-platform/infra/bastion-egress.sh` contains zero `CONN_ART` tokens (zero `cloudflared`, even in comments) and zero `add rule` emissions for bootstrap; uses one shared `resolve_v4()` helper; rejects duplicate, quoted, indented, exported, trailing-comment, empty, or non-`api.cftunnel.com` `CF_BOOTSTRAP_HOST` values before `nft` (handling `grep` exit 2); resolves `api.cftunnel.com` ONLY when `CF_BOOTSTRAP_HOST=api.cftunnel.com` is present; rejects `>255`, leading-zero, private/loopback/link-local/RFC6598/multicast/reserved/non-IPv4 answers all-or-nothing (logging `[bastion-egress] SKIP-CF: api.cftunnel.com`, admitting zero elements, loading mandatory sets, writing `/run/bastion-egress.ok`, exiting `0`) while admitting `104.18.0.109` and test RFC 5737/2544 IPs; and appends `add element inet soleur_bastion soleur_egress_cf_bootstrap { ... }` with a real embedded newline when clean IPv4 answers exist.
- [ ] **AC3 (Linter hardening & Guard 1–3 unit/lint suites):** `apps/web-platform/infra/lib/bastion-lint.py` enforces separate `base_stmts`/`script_stmts`, `@soleur_egress_cf_bootstrap` OR `CF_USER` dispatch, `bastion-nftables.conf` statement-prefix whitelist + `elements =` ban, comment-stripped smuggling ban + exact `BATCH+=` pin in `bastion-egress.sh`, and strict `bastion-egress.env` ON/OFF parity. `bash apps/web-platform/infra/bastion.test.sh`, `bash apps/web-platform/infra/bastion-connector.test.sh`, and `bash apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh` all exit `0` (including Row 7 OFF + ON full-batch `nft -c`, extended `off_ok`, 3-line `getent` stub, boundary controls, `CN_RED`/`EG_RED_N` mutants, `BUDGET`, and bumped `MIN_CASES`).
- [ ] **AC4 (Boot rehearsal B1/C1 isolation):** `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` updates `assert_B1` (asserts `soleur_egress_cf_bootstrap` and `CF_BOOTSTRAP_HOST` absent) and C1 (CA `nameConstraints` + `$WORK/pki-cf`, `$WORK/stub.py` on `$PFX.24`, `:80`+`:443` neighbour liveness, `c1setboot` pre-refresh + `c1setrefresh`/`c1rules` 4-row post-refresh, live `setpriv`+`curl` OPEN for `cloudflared` -> `https://api.cftunnel.com/` with `$PFX.24` hit and CLOSED for `cloudflared` -> `:80` / `$INGEST/brh-probe/cf-ingest` and `root`/`_apt`/`nobody` -> `https://api.cftunnel.com/`, `$C-cf`/`$C-logs` teardown, updated `ROW_CASES`/`MIN_CASES`), and passes cleanly (locally if container runtime available, and via required CI job on PR).
- [ ] **AC5 (Repository-wide `2026.12.2` pin parity & zero stale pins):**
  - `bash scripts/cloudflared-compliance-probe.sh` exits `0` and prints `PINS_OK`.
  - `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh` exits `0`.
  - `bash plugins/soleur/test/cloudflare-pqc-guard.test.sh` exits `0`.
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/infra/iron-proxy-image-pin.test.ts` exits `0`.
  - Self-grep-safe zero-stale check: `git grep -n -E '2026\.12\.0|55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef|463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d' -- apps/ .github/ scripts/ ':!apps/web-platform/infra/cloudflared.provenance.md'` returns **0 lines**; and `apps/web-platform/infra/cloudflared.provenance.md` contains `2026.12.0` ONLY inside `## Previous known-good pin` and has zero `## Holdback: 2026.12.2+` heading.
- [ ] **AC6 (Byte budgets & target parity):**
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` exits `0` (both connector-OFF and connector-ON under budget).
  - `bun test plugins/soleur/test/workflow-file-size.test.ts` exits `0` (`apply-web-platform-infra.yml` remains well below 485,000 B re-arm).
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts` exits `0`.
- [ ] **AC7 (ADR-327, C4 model, Encryption Posture Ledger):**
  - `ADR-327` carries the `2026-12-29` addendum (CTO T1–T3, T5, refresh emptying window, measured byte budgets).
  - `knowledge-base/engineering/architecture/diagrams/model.c4` updates both `bastion` (`:600-605`) and `bastion -> tunnel` (`:1336`), `model.likec4.json` is regenerated, and `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash plugins/soleur/test/c4-model-freshness.test.sh`, and `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts` all exit `0`.
  - `scripts/encryption-posture-ledger.json` updates both `web-2` and `bastion` connector rows truthfully (committed `2026.12.2` `X25519MLKEM768`-only + `soleur_egress_cf_bootstrap` + SNI residual vs live `2026.10.4` hosts until post-merge replace; zero `.md` paths inside `enforced_at`), and `python3 scripts/lint-encryption-posture.py && bash scripts/lint-encryption-posture.test.sh` exits `0`.
- [ ] **AC8 (Tracked follow-up issues created):** Both deferred/post-merge items (T3 `soleur-cloudflared.service` systemd hardening rehearsal; T4 ordered live `bastion-host-replace` then `web-host-replace` rollout) are filed as GitHub issues with verified labels (`domain/engineering`, `priority/p2-medium`, `type/chore`; plus `action-required` on T4) and linked in the PR description.
- [ ] **AC9 (Diff-scope integrity):** Final PR diff is confined to the 26 files listed in `## Files to Edit` plus pipeline-managed planning/spec artifacts (`knowledge-base/project/plans/2026-12-29-infra-bastion-cloudflared-egress-2026-12-2-plan.md` and `knowledge-base/project/specs/feat-one-shot-14823-bastion-cloudflared-egress/{decision-challenges,tasks,session-state}.md`).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed (CTO agent, `2026-12-29`, binding rulings T1–T5; plus Security Sentinel, Terraform Architect, SpecFlow Analyzer, Code Simplicity Reviewer, Architecture Strategist, Observability Coverage Reviewer, and Test Design Reviewer)
**Assessment:** Approved Option A-baseline-rule (T1), optional all-or-nothing DNS `SKIP-CF:` semantics (T2), accepted `skuid cloudflared` shared Cloudflare Anycast SNI residual with tracked follow-up for unrehearsed systemd directives (T3), non-blocking merge with tracked ordered post-merge live replace issue (T4/T4a), and in-PR `ADR-327` + `model.c4`/`model.likec4.json` + truthful `encryption-posture-ledger.json` updates (T5). All mechanical findings from the 7-agent review/deepen panel are folded directly into Phases 1–4 and Guards 1–3; `code-simplicity-reviewer` F5 (`$BASELINE` grep vs `CF_BOOTSTRAP_HOST` env flag) is persisted as a `taste` note in `decision-challenges.md` while retaining CTO T1.

*(Other domains assessed as not relevant: Product/UX = `NONE` — zero UI/copy files in `## Files to Edit` or `## Files to Create`; Legal = `NONE` — zero regulated-data surfaces touched and `knowledge-base/legal/` sweep returned 0 hits; Finance/Operations = `NONE` — €0 cost delta, zero new vendors/accounts/monitors, no pricing or billing changes; Marketing/Sales/Customer Success = `NONE`.)*

## Test Scenarios

1. **`unit` — `bastion-egress.sh` connector-OFF (no `CF_BOOTSTRAP_HOST`) & Row 7 `nft -c`:** Stub `getent` fails if queried for `api.cftunnel.com`; output batch matches unchanged 3-set `eg_want`; Row 7 connector-OFF `full.nft` excludes `soleur_egress_cf_bootstrap` and parses cleanly; tampered connector-OFF env with `CF_BOOTSTRAP_HOST=api.cftunnel.com` fails `nft -c`; exit `0`.
2. **`unit` — `bastion-egress.sh` connector-ON (`CF_BOOTSTRAP_HOST=api.cftunnel.com`, clean IPv4 + boundary must-PASS):** Stub `getent ahostsv4 api.cftunnel.com` emits realistic 3-line `STREAM`/`DGRAM`/`RAW` rows per IP for `104.18.0.109`, `100.63.255.255`, `100.128.0.1`, `223.255.255.255`; output batch appends deduped sorted `add element inet soleur_bastion soleur_egress_cf_bootstrap { ... }` with real newline and zero cross-contamination into `allow`/`beat`/`logs`; connector-ON full-batch `nft -c` passes (both empty-set baseline and populated set); exit `0`.
3. **`unit` — `bastion-egress.sh` config injection, syntax & multiplicity rejection:** `evil.example.com`, `api.cftunnel.com.evil.com`, empty `CF_BOOTSTRAP_HOST=`, duplicate `CF_BOOTSTRAP_HOST` lines, leading space, trailing space, quoted `"api.cftunnel.com"`, `export CF_BOOTSTRAP_HOST=...`, and trailing `# comment` each exit non-zero and never invoke `nft`.
4. **`unit` — `bastion-egress.sh` optional `SKIP-CF:` & `bad_answer` all-or-nothing isolation:** NXDOMAIN, instant `exit 124` timeout stub (zero `sleep`), `10.0.1.20`, `169.254.169.254`, `127.0.0.1`, `0.0.0.0`, `100.64.0.5`, `100.127.255.255`, `224.0.0.1`, `240.0.0.1`, `255.255.255.255`, `010.0.1.20`, `198.51.010.1`, `198.51.100.256`, `not-an-ip`, and valid-first-then-poisoned `198.51.100.8 10.0.1.20` all emit `[bastion-egress] SKIP-CF: api.cftunnel.com` (never matching `^\[bastion-egress\] SKIP:`), admit zero elements into `soleur_egress_cf_bootstrap`, load mandatory sets, write `/run/bastion-egress.ok`, and exit `0`.
5. **`unit` — `bastion-lint.py` Guard 1 & Guard 2 mutation matrix (`bastion.test.sh`):** All `CN_RED`, `EG_RED_N`, and Guard 1/2 mutants (wrong UID, cross-UID `@soleur_egress_cf_bootstrap` second rule, wrong port, static IP/CIDR, `@soleur_egress_allow`, wrong consumer comment, rule above `169.254.169.254 drop`, 0/2 `add set`, static `add element` or inline `elements =` in `bastion-nftables.conf`, `BATCH+="add|insert|replace rule ..."` or `BATCH+="add element ... soleur_egress_allow { 10.0.1.20 }"` in `bastion-egress.sh`, leaked `CF_BOOTSTRAP_HOST`/set/rule on OFF render, `cloudflared` in `bastion-egress.sh`) fail RED; non-canonical valid fixtures (including `# add rule` comment in `bastion-egress.sh`) pass GREEN.
6. **`unit` — Offline pin parity, PQC guard, ledger lint, C4 syntax/count parity, and byte budgets:** `scripts/cloudflared-compliance-probe.sh`, `apps/web-platform/infra/cloudflared-pin-staleness.test.sh`, `plugins/soleur/test/cloudflare-pqc-guard.test.sh`, `apps/web-platform/infra/bastion-connector.test.sh`, `apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh`, `iron-proxy-image-pin.test.ts`, `cloud-init-user-data-size.test.ts`, `workflow-file-size.test.ts`, `terraform-target-parity.test.ts`, `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, `c4-render.test.ts`, `lint-encryption-posture.py`, and `lint-encryption-posture.test.sh` all exit `0`.
7. **`integration` — C4 LikeC4 model freshness:** `bash plugins/soleur/test/c4-model-freshness.test.sh` exits `0` confirming `model.likec4.json` matches regenerated `model.c4`.
8. **`e2e` (`pyramid-justified`: requires real Linux kernel nftables + systemd container namespace to prove per-UID `meta skuid` enforcement and `bastion-egress-refresh.service` atomicity) — `bastion-runcmd-rehearsal.test.sh` B1 & C1:** `assert_B1` proves `soleur_egress_cf_bootstrap` and `CF_BOOTSTRAP_HOST` are absent on connector-OFF boot. C1 proves neighbour liveness on `$PFX.24:80` and `:443`, `soleur_egress_cf_bootstrap` holds `$PFX.24` (and zero cross-contamination) both pre-refresh (`c1setboot`) and post-refresh (`c1setrefresh`), `c1rules` has 4 `skuid cloudflared` rows, `cloudflared` (`--reuid=cloudflared --regid=cloudflared --clear-groups`) -> `https://api.cftunnel.com/` succeeds (`rc 0` + `$PFX.24` capture hit), and `cloudflared` -> `:80` / `$INGEST/brh-probe/cf-ingest` plus `root`/`_apt`/`nobody` -> `https://api.cftunnel.com/` all time out (`rc 28`, 0 stub hits).

## Dependencies & Risks

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Connector-OFF `bastion-cloud-init.yml` crosses `BASTION_GZIP_BUDGET = 31_800` or 32,768 B Hetzner cap (~1,000–1,200 B real headroom post-`#13771`) | Low | High (blocks replace) | Keep `bastion-egress.sh` edits compact (~20–30 lines, single clause on line 25, zero extra header paragraph); verify both Terraform `STORED_N` (`bastion.test.sh` `BUDGET`) and `cloud-init-user-data-size.test.ts`. |
| Upstream `cloudflared 2026.12.2` dials an additional undocumented endpoint beyond `api.cftunnel.com:443` under `TUNNEL_POST_QUANTUM=true` | Low (source audited: `bootstrap/{client,metadata,root_ca}.go`, `features/selector.go`, `supervisor/supervisor.go`) | Medium (bastion backup connector fails to register on replace) | T4 orders `bastion-host-replace` FIRST while `web-2` keeps the tunnel 100% online; `tunnel-connector-census.sh` verifies live `2026.12.2` registration before `web-2` is touched. |
| `web-platform-release.yml` zot mirror or `apply-web-platform-infra.yml` Stage 2 hits unexpected behavior in `cloudflared 2026.12.2` `access tcp` on merge | Low (unrestricted TCP/443 on GitHub runners; `access tcp` unchanged by `TUN-11732`) | Medium (blocks container rollout until pin reverted) | `cloudflared.provenance.md` retains `2026.12.0` in `## Previous known-good pin` for 1-PR revert; `app.soleur.ai` continues serving on previous release if zot mirror fails. |
| Transient `api.cftunnel.com` DNS glitch during boot or 5-min refresh empties `soleur_egress_cf_bootstrap` | Low | Low | Optional `SKIP-CF:` (CTO T2) keeps `bastion-egress.service`, `sshd`, and established `7844` tunnels up; boot skips surface in Sentry `web-platform` `tunnel_connector_start`; `bastion-egress.timer` (5 min) + `soleur-cloudflared.service` (`Restart=on-failure`, `StartLimitIntervalSec=0`) self-heal automatically. |

## Alternative Approaches Considered

| Alternative | Why rejected |
|---|---|
| **Option A-generic-env (`EXTRA_EGRESS_HOST`/`UID`/`CONSUMER` emitting dynamic `add rule` from `bastion-egress.sh`)** | Weakens static rule verification in `bastion-lint.py` and introduces nft rule-injection surface via env files (CTO T1). |
| **Option B (Static pinned IPs `104.18.0.109, 104.18.1.109` in `bastion-nftables.conf`)** | Cloudflare publishes no static IPs for `api.cftunnel.com` (TTL 300s); unannounced VIP rotation breaks `soleur-cloudflared.service` until a PR + bastion replace (CTO T1). |
| **Option C (Static CIDR `104.16.0.0/13` in `bastion-nftables.conf`)** | Opens 524,288 Anycast IPs unconditionally and still breaks if `api.cftunnel.com` rotates to `172.64.0.0/13` or `162.159.0.0/16` (CTO T1). |
| **Mandatory DNS lookup for `api.cftunnel.com`** | Turns an external Cloudflare DNS glitch into a fatal `egress_load` failure (bricking `bastion-host-replace`) or freezes mandatory Sentry/apt/heartbeat refreshes (CTO T2). |
| **Bundling 10 unrehearsed systemd sandboxing directives into `soleur-cloudflared.service` in `#14823`** | Rehearsal C1 stubs `/usr/bin/cloudflared` with `exit 1`; bundling unrehearsed unit restrictions risks conflating a unit start failure with `2026.12.2` bootstrap on first live replace. Deferred to a tracked follow-up issue (CTO T3). |
| **Blocking `#14823` merge on live replaces / deferring live rollout with no tracker** | Merging `#14823` executes zero VM/cloud-init mutations, while unscheduled deferral leaves 6 Go/`x/net` fixes and `2026.12.2` unverified indefinitely; tracked T4 follow-up issue resolves both (CTO T4). |
