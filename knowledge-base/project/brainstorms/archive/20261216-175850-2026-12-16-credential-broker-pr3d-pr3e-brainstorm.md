---
title: "Credential Broker Pre-Flag-On Readiness Bundle (PR-3d + PR-3e)"
date: 2026-12-16
lane: cross-domain
brand_survival_threshold: single-user incident
epic: "#9842"
refs:
  - "#11637"
  - "#13946"
  - "#13871"
  - "#13618"
branch: feat-credential-broker-pr3d-pr3e-11637
pr: "#14262"
---

# Credential Broker Pre-Flag-On Readiness Bundle (PR-3d + PR-3e)

## User-Brand Impact

- **Artifact:** Credential Broker pre-flag-on readiness surface (PR-3d ops/security/alerts/measurements and PR-3e read-surface policy expansion + copywriter `C4` sign-off, gating State B / Gate B-2 enablement).
- **Vector:** A missing container core-dump guard, missing `flag-unreadable` mirror-1 alert or host-wide chain cap, unverified sandbox prompt promises, or a mis-scoped uncredentialed/LFS read rule could either leak plaintext/credentials on the egress hop, OOM multi-tenant sessions, or break entitled GitHub reads and pushes across production workspaces when `FLAG_CREDENTIAL_BROKER` flips to `1`.
- **Threshold:** `single-user incident`

## What We're Building

After PR-3b2 (`#13857`, deployed `v0.456.0`) and PR-3c (`#13948`, deployed `v0.458.2`, migrations `202`/`203`, Sentry alert `egress-chain-refused` `id=1619816`, PA-43, narrow Gate A-4 lockstep, CLO attestation), the Credential Broker ships complete but **dark** (`FLAG_CREDENTIAL_BROKER=0`, zero Flagsmith overrides, zero seed rows).

This brainstorm bundles and decomposes all remaining dark pre-flag-on blockers tracked on `#13946`, `#13871`, and `#13618` (Part 1) before PR-4 executes Gate B-0 / Gate B-2 production measurement and State B operator enablement:

- **PR-3d (Ops, Security, Alerts & Measurements — `#13946`, zero CLO re-screen):**
  - **PR-3d1 — Runtime, Alert & Skill Hardening:** host-wide concurrent brokered chain cap (`<= 4`) in `apps/web-platform/server/egress-chain.ts`; `sentry_alert.egress_chain_flag_unreadable` (`trigger_conditions = []`, `mirror = 1`, `frequency_minutes = 55`); `P6-a` (`flagsmith_configured: false` guard at mirror 1); `P6-d` cold-dispatch recovery test; `P6-c` runbook wording fix in `credential-broker-alerts.md`; and `D1(i)` Doppler mirror handling for `credential-broker` in `plugins/soleur/skills/flag-set-role/scripts/flip.sh`.
  - **PR-3d2 — Deploy Core-Dump Hardening (`D2`):** `--ulimit core=0` on `canary` and `prod` `docker run` in `apps/web-platform/infra/ci-deploy.sh`, closed-world tuple update + dual `EXPECTED_POSTURE` digest pins in `apps/web-platform/infra/lib/docker-run-tuple.py`, and non-blocking post-swap read-back of container `Max core file size` and host `/proc/sys/kernel/core_pattern` (flagging piped `|...` handlers).
  - **PR-3d3b — FR-S2 & Image Supply-Chain Monitoring (`#13946` items 1 & 4):** separate read-only scheduled workflow for Obligations 9 & 11 (upstream `paradigmxyz/iron-proxy` release/GHSA poll, CVE scan, and recurring `private` GHCR visibility check on **both** `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform`, leaving `iron-proxy-image-mirror.yml` Guard 2 untouched); plus FR-S2 Terraform-managed reviewer-protected GitHub Environment (`apps/web-platform/infra/`, applied first) and `workflow_dispatch` probe under CLO `L9`.
  - **PR-3d3a — CI Measurements & Spike Retirement (`#13946` items 7, 8 `memory.peak`, `D-trust`, `CPO P6`/`P2`/`P1`):** in-sandbox CI measurement rows (`D-trust` model call + mid-session CA truncation, all `BROKER_LIVE_PROMPT_ADDENDUM` bullets incl. `git push` without `github_push_branch` + kb-sync held line, release-asset & Actions-log redirects, `npm` registry reachability, container `memory.peak` under the live `<= 4` cap) and retirement of `.github/workflows/egress-injector-spike.yml` + `apps/web-platform/test/infra/egress-injector-spike/` (decoupling `inject-hosts-consistency.test.ts`, `types.test.ts`, `iron-proxy-image-pin.test.ts` Guards 3–4, and 6 ledger/lint/baseline files).
- **PR-3e (Read-Surface Policy Expansion, Copywriter `C4` & CLO Re-Screen — `#13871`, `#13946` items 2, 3, 5, `npm`, `#13618` Part 1):**
  - `premise-probe.mjs` empirical verification of `iron-proxy` v0.56.0 path-scoped `secrets` rules, `G1(b)` + `R13` uncredentialed off-allowlist forwarding (with `Authorization` strip honoring CTO Q2), `P-h` chain-refused public clone fix, `G2` Git LFS download batch rule, unruled own-repo reads & `_method`-in-query-value narrowing (preserving all 3 decode readings + CLO `C1` re-check), `registry.npmjs.org` + `GITHUB_ACTIONS_LOG_ACCOUNTS` in `brokerLive` `allowedDomains` (keeping `GITHUB_INJECT_HOSTS` locked at 4 hosts), prompt reconciliation against PR-3d3a measurements, copywriter `C4` sign-off on all 10 remaining `credential-vend-copy-deck.md` rows + `D1` copy audit, DPIA memo §17 addendum, and CLO Counsel Review Attestation (`knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md`).

## Why This Approach

Operator selected **Approach A (4+1 Split: `PR-3d1`, `PR-3d2`, `PR-3d3b`, `PR-3d3a` → `PR-3e`)** over a 3+1 or monolithic 1+1 split because:

1. **Zero CLO re-screen on PR-3d:** Isolating every policy-widening change into PR-3e keeps PR-3d1/3d2/3d3a/3d3b completely outside DPIA re-open triggers (`r1`–`r9`) and PR-3b2/PR-3c counsel attestation `re_evaluation_triggers`.
2. **Independent blast radii and pipelines:** `ci-deploy.sh` + `docker-run-tuple.py` (PR-3d2), `issue-alerts.tf` + runtime `egress-chain.ts` + `flip.sh` (PR-3d1), and TF GitHub Environment + scheduled workflows (PR-3d3b) execute in parallel in Wave 1 with zero file overlap and clean rollback boundaries.
3. **Mandatory sequencing respected:** PR-3d3a runs after PR-3d1 so `memory.peak` measures the real `<= 4` cap; PR-3e merges after PR-3d3a (on the spike-free, D-trust-covered measure suite) and **before** Gate B-2 (so DPIA `r7` does not re-arm); FR-S2's Terraform environment applies before any workflow references `environment:`; any new `sentry_cron_monitor` follows the 2-PR routing rule (`#8630`).

## Key Decisions

| Decision | Outcome | Rationale / Source |
|---|---|---|
| PR split shape | **Approach A: 4+1 (`PR-3d1`, `PR-3d2`, `PR-3d3b`, `PR-3d3a` → `PR-3e`)** | Operator confirmed 2026-12-16; CTO blast-radius isolation + CLO zero-re-screen boundary on PR-3d |
| Chain-cap refusal telemetry | Enforce inside `spawnEgressChain`, reuse `stage: "spawn-failed"` + closed-set `SpawnStep` (`"chain-cap"`), **zero new fields** | Satisfies CTO Fork 1(A), CLO zero-`r3` constraint, and CPO no-occupancy-side-channel rule simultaneously |
| `op:flag-unreadable` alert trigger | `trigger_conditions = []`, `action_filters` (`feature=egress-chain`, `op=flag-unreadable`, `mirror=1`), `frequency_minutes = 55` | Overrides stale `#13946` prose (`event_frequency_count` rejected by Sentry HTTP 400 + Guard 5 `#13559`) |
| `flip.sh --org` mirror gap (`D1(i)`) | Close in PR-3d1 (`credential-broker` mirror handling + readback) | Verified live in `flip.sh`: `--org` currently skips `doppler_mirror`, violating CTO fix-round-1 `R1` |
| Obligations 9 & 11 workflow | Separate read-only scheduled workflow monitoring **both** `iron-proxy` and `soleur-web-platform` | Preserves `iron-proxy-image-mirror.yml` Guard 2 (`F44`) and CLO `L3`/`L24` private-reproduction invariant |
| Spike retirement Guard 4 | Replace disk read of `SPIKE_SIDECAR` with pinned historical spike-digest literal citing archived results note | Preserves digest-continuity check while deleting `test/infra/egress-injector-spike/` (CLO Sharp Edge #6) |
| Gate A-4 & UI posture | Zero edits to `docs/legal/**`, `TC_VERSION`, `web-egress-disclosure.ts`, `PA-2/8/37/38`; Product/UX Gate = `NONE` (no `.pen`) | ADR-311 Decision 6 & DPIA Gate A-4 intact; PR-3d/3e ship dark (`FLAG_CREDENTIAL_BROKER=0`) |
| Copywriter `C4` (`#13618` Part 1) | Land in PR-3e across all 10 remaining `C4` rows (after PR-3d3a measurements settle prompt bullets) | Avoids re-signing copy twice; `#13618` Part 2 (B-2 cards-per-task) stays in PR-4 |
| Phase 2.5 Productize check | No productize candidate | One-time Gate B readiness decomposition for `#11637`, not a recurring scheduled workflow pattern |

## Open Questions

All open questions are **technical forks** (zero operator questions remain). Each receives a binding CTO ruling (`soleur:engineering:cto` Rule interface) during `soleur:plan` for its owning PR:

1. **Fork 1 (PR-3d1 — settled by triad convergence, formalize in plan):** Confirm exact `SpawnStep` literal (`"chain-cap"` vs `"concurrency-cap"`) and `P6-a` deploy/process guard mechanism for `flagsmith_configured: false`.
2. **Fork 2 (PR-3d2 — `D2`):** Whether `--ulimit core=0` lands on `canary` + `prod` in `ci-deploy.sh` only or also on `first-boot` in `cloud-init.yml` (subject to Hetzner 32,768-byte `cloud-init-user-data-size.test.ts` headroom).
3. **Fork 3 (PR-3e — `#13871` + `G2`):** Whether signed-blob redirect hosts (`objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `github-cloud.githubusercontent.com`) join uncredentialed `brokerLive` `allowedDomains` (strictly outside `GITHUB_INJECT_HOSTS` and verified against `cron-egress-allowlist.txt` / Squid ACL) or `releases/download` / LFS blob transfer stays deferred while `/archive/` (via `codeload.github.com`) enables.
4. **Fork 4 (PR-3e — `#13871`):** Resolve allowlisted numeric `repositoryIds` at chain spawn into the handshake (`protocol.ts` + `InterceptSession`) vs. uncredentialed forwarding for `/repositories/<id>/...`.
5. **Fork 5 (PR-3e — CPO `P-h` / item 5):** Exact non-chain forwarder + `NO_PROXY` routing for uncredentialed public `git clone` when `FLAG_CREDENTIAL_BROKER=1` and the chain is refused (`scope-empty` vs. all refusal stages).
6. **Fork 6 (PR-3e — `npm` + Actions logs):** Confirm exact `buildAgentSandboxConfig` `brokerLive` `allowedDomains` widening (`[...brokerLiveHosts, "registry.npmjs.org", ...GITHUB_ACTIONS_LOG_ACCOUNTS]`) while keeping `GITHUB_INJECT_HOSTS` locked at 4 hosts.

*Parked (out of scope for PR-3d/PR-3e — owned by PR-4 / State B / State C):* `P6-b` fresh 30-day prd Flagsmith stability pull (must run immediately before PR-4 `FLAG_CREDENTIAL_BROKER=1` flip), B-11 notice delivery & PA-43 seeding, Gate B-2 production-host 9-criterion measurement & `#13618` Part 2 cards-per-task, `AP432` per-requester cap (`F24`), Gate B-8 Article 30 amendments (`PA-2`/`8`/`37`/`38`), CLO `L21` dedicated hook OS user (pre-State-C), and Gates C-1..C-9 (`#11627`).

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

**Summary:** Recommended splitting PR-3d into 4 blast-radius-isolated PRs (`PR-3d1` runtime/alert/cap/skill, `PR-3d2` deploy core-dump D2, `PR-3d3b` FR-S2 + Obligations 9/11, `PR-3d3a` CI measurements + spike retirement) followed by 1 cohesive `PR-3e` (read-surface policy expansion). Surfaced Sentry Guard 5 (`trigger_conditions = []`, `frequency_minutes = 55`), `docker-run-tuple.py` closed-world posture digest pins, 3 hidden test couplings in spike retirement, `iron-proxy-image-mirror.yml` Guard 2 isolation, `registry.chains` tombstone counting trap, and 6 technical forks for plan-time CTO rulings.

### Legal

**Summary:** Confirmed zero CLO re-screen or DPIA addendum is required for PR-3d provided the host-wide chain cap reuses `stage: "spawn-failed"` + closed-set `SpawnStep` with zero new emitted fields, Obligation 11 polls **both** `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform`, FR-S2 obeys all 6 `L9` rules, and Guard 4 retains a pinned historical spike-digest literal. Confirmed PR-3e requires a full CLO re-screen, DPIA memo §17 addendum, `b11-v1` accuracy check, and CLO Counsel Review Attestation before Gate B-2 (avoiding `r7` re-arm), while Gate A-4 and ADR-311 Decision 6 stay strictly intact across all PRs.

### Product

**Summary:** Assessed `single-user incident` brand-survival risk across all open CPO conditions (`P1`, `P2`, `P6`/`P6-a`..`P6-e`, `P-h`, `C4`, `D1`). Confirmed Product/UX Gate `NONE` (no `.pen` wireframe) for PR-3d, PR-3e, and PR-4; caught `credential-broker-alerts.md` `P6-c` copy drift ("pull request" tool still named after `P2`/`P3` removed it); verified `npm` failures currently hit misleading `SandboxNetworkAccess` copy; defined the 5th-session fail-closed UX contract (generic `EGRESS_CHAIN_NOTICES.refused`, no occupancy side-channel, cold-dispatch recovery); and sequenced all 10 remaining `C4` copy-deck rows into PR-3e.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
