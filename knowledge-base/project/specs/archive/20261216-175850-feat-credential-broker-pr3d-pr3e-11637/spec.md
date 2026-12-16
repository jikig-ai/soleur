---
title: "Credential Broker Pre-Flag-On Readiness Bundle (PR-3d + PR-3e)"
date: 2026-12-16
status: draft
lane: cross-domain
brand_survival_threshold: single-user incident
epic: "#9842"
refs:
  - "#11637"
  - "#13946"
  - "#13871"
  - "#13618"
brainstorm: knowledge-base/project/brainstorms/2026-12-16-credential-broker-pr3d-pr3e-brainstorm.md
branch: feat-credential-broker-pr3d-pr3e-11637
pr: "#14262"
---

# Feature: Credential Broker Pre-Flag-On Readiness Bundle (PR-3d + PR-3e)

## Problem Statement

Credential Broker PR-3b2 (`#13857`) and PR-3c (`#13948`) landed the dark per-session egress chain, B-1/B-11 Postgres stores, production `channelDepsFactory`, Gate B-3 items 13(a)/(b), and Sentry `egress-chain-refused` alert (`#13946` item 6). However, State B / Gate B-0..B-2 enablement remains blocked by pre-flag-on safety, operational, supply-chain, measurement, read-surface policy, and copy-governance gaps tracked in `#13946`, `#13871`, and `#13618` (Part 1). Without closing these gaps in strict dark sequence, flipping `FLAG_CREDENTIAL_BROKER=1` in production risks container OOM under concurrent chains, unalerted Flagsmith outages across all production workspaces, unverified host core-dump limits, misleading sandbox refusals on public clones/`npm`/LFS, and unmeasured prompt instructions.

## Goals

- Close every dark pre-flag-on blocker on `#13946`, `#13871`, and `#13618` (Part 1) using the approved **4+1 PR split** (`PR-3d1`, `PR-3d2`, `PR-3d3b`, `PR-3d3a` → `PR-3e`).
- Keep **PR-3d** (`3d1`, `3d2`, `3d3b`, `3d3a`) strictly free of DPIA re-open triggers (`r1`–`r9`) and PR-3b2/PR-3c counsel attestation `re_evaluation_triggers`.
- Isolate all read-surface widening into **PR-3e** with empirical `iron-proxy` v0.56.0 `premise-probe.mjs` proof, copywriter `C4` sign-off, DPIA memo §17 addendum, and CLO Counsel Review Attestation — merged **before** Gate B-2 runs.
- Preserve **dark posture** (`FLAG_CREDENTIAL_BROKER=0` in Doppler `dev`/`prd`, zero Flagsmith overrides, zero PA-43 seed rows) and **Gate A-4 / ADR-311 Decision 6** (zero edits to `docs/legal/**`, `TC_VERSION`, `web-egress-disclosure.ts`, DPA Schedule 4 item 18, GDPR Policy §9, or `PA-2`/`8`/`37`/`38`) across every PR in this bundle.

## Non-Goals

- Enabling `FLAG_CREDENTIAL_BROKER=1`, creating Flagsmith overrides, delivering B-11 notices, or seeding PA-43 rows in `prd` (owned by PR-4 / Gate B-0 / B-2).
- Pulling the final 30-day prd Flagsmith stability record (`CPO P6-b`) — must execute immediately prior to PR-4's `mirror=1` flip.
- Gate B-2 production-host 9-criterion measurement, `#13618` Part 2 cards-per-task figure, `AP432` per-requester cap (`CTO F24`), Gate B-8 Article 30 amendments, and ADR-325 `adopting` → `accepted` transition (owned by PR-4).
- State C external-tenant enablement gates (`C-1`..`C-9`, `#11627`) and dedicated hook OS user (`CLO L21`, pre-State-C).
- Any new dashboard UI component, modal, banner, or `.pen` wireframe (Product/UX Gate is `NONE` across PR-3d and PR-3e).

## Functional Requirements

### FR1: Runtime, Alert & Skill Hardening (`PR-3d1` — Wave 1)

- **FR1.1 Host-wide concurrent chain cap (`#13946` item 8a, CTO R16):** Cap concurrent active brokered chains at `<= 4` in `apps/web-platform/server/egress-chain.ts` (counting only `state === "starting" || state === "live"` after same-conversation supersede). A 5th concurrent session fails closed with `stage: "spawn-failed"` and closed-set `SpawnStep` (`"chain-cap"`), never falls back to an unscoped token, reuses `EGRESS_CHAIN_NOTICES.refused` + `GH_UNAVAILABLE_PROMPT_ADDENDUM` (no occupancy side-channel), keeps platform tools working, and recovers on next cold dispatch once a slot frees.
- **FR1.2 `op:flag-unreadable` mirror-1 Sentry alert (`#13946` D1):** Add `sentry_alert.egress_chain_flag_unreadable` in `apps/web-platform/infra/sentry/issue-alerts.tf` (`trigger_conditions = []`, `action_filters`: `feature eq egress-chain`, `op eq flag-unreadable`, `mirror eq 1`, `frequency_minutes = 55`), update `alert-reference.json`, `infra/sentry/README.md` (`69` → `70`), op-contract test, and `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` (including fixing the `P6-c` copy drift by removing the "pull request" tool claim).
- **FR1.3 `P6-a` & `P6-d` availability guards (`#13946`):** Add CTO-selected pre/post-deploy check confirming zero `op:flag-unreadable` events with `extra.flagsmith_configured: false` at mirror 1 (`P6-a`), and add a test proving a conversation refused at `flag-unreadable` acquires a fresh posture on its next cold dispatch once Flagsmith answers (`P6-d`).
- **FR1.4 `D1(i)` per-org Doppler mirror enforcement (`#13946`):** Update `plugins/soleur/skills/flag-set-role/scripts/flip.sh` (and function-extracted unit tests) so flipping `credential-broker` on for a `prd` org sets and reads back Doppler `prd` `FLAG_CREDENTIAL_BROKER=1`, preventing silent mirror-0 fallback.

### FR2: Deploy Core-Dump Hardening (`PR-3d2` — Wave 1, parallel)

- **FR2.1 Container `--ulimit core=0` (`#13946` D2):** Add `--ulimit core=0` to `canary` and `prod` `docker run` blocks in `apps/web-platform/infra/ci-deploy.sh` (plus `cloud-init.yml` `first-boot` iff CTO Fork 2 rules it within byte budget), and update closed-world tuple pins in `apps/web-platform/infra/lib/docker-run-tuple.py` + dual `EXPECTED_POSTURE` hashes in `docker-run-tuple-posture.test.ts` and `docker-run-tuple.test.sh`.
- **FR2.2 Non-blocking post-swap read-back (`#13946` D2, `wg-dark-launch-deploy-gates`):** Add a non-blocking post-swap probe in `ci-deploy.sh` that reads back and emits the running container's `Max core file size` and host `/proc/sys/kernel/core_pattern` (explicitly flagging any piped `|...` handler that bypasses `RLIMIT_CORE`).

### FR3: FR-S2 & Image Supply-Chain Monitoring (`PR-3d3b` — Wave 1, parallel)

- **FR3.1 Image freshness, CVE & GHCR visibility monitor (`#13946` item 1, Obligations 9 & 11, CLO L2/L3/L24):** Add a **separate** read-only scheduled GitHub Actions workflow (`contents: read`, `packages: read`, no `id-token`, leaving `.github/workflows/iron-proxy-image-mirror.yml` Guard 2 untouched) polling `paradigmxyz/iron-proxy` upstream releases/GHSAs, scanning the pinned image for CVEs, and verifying **both** `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform` GHCR packages read `private`. Admit the new workflow by exact path in `iron-proxy-image-pin.test.ts` Guard 3. *(If a `sentry_cron_monitor` is declared, route it in a dedicated 2nd PR per `#8630`.)*
- **FR3.2 FR-S2 fork-object read probe (`#13946` item 4, CLO L9):** Provision a Terraform-managed reviewer-protected `github_repository_environment` (`reviewers { users = [54279] }`) in `apps/web-platform/infra/`, add it to `-target=` in `apply-web-platform-infra.yml` and `REVIEWERS_RATCHET` in `terraform-target-parity.test.ts`, apply it **before** any workflow references `environment:`, and ship the `workflow_dispatch` FR-S2 probe using a dedicated dev-App-only credential, one named Jikigai test repo + fork, `::add-mask::`, `if: always()` token revoke, and zero uploaded log artifacts.

### FR4: CI Measurements & Spike Retirement (`PR-3d3a` — Wave 2, after `PR-3d1`)

- **FR4.1 In-sandbox & memory CI measurement rows (`#13946` D-trust, CPO P6 + P2 ext, CPO P1, item 8b):** Add rows to `apps/web-platform/test/infra/egress-chain/session-rows.ts` / `.github/workflows/egress-chain-measure.yml` measuring: (i) CLI model call under `brokerLive` env + mid-session CA bundle truncation (`D-trust`); (ii) every `BROKER_LIVE_PROMPT_ADDENDUM` bullet inside the real SDK sandbox from the production agent env, including `git push` without `github_push_branch` and with a renderable kb-sync held line (`CPO P6` + `P2`); (iii) release-asset, Actions-log redirect hosts, and `npm` registry reachability (`CPO P1` / Phase 6 fork 3); and (iv) container `memory.peak` under the live `<= 4` concurrent chain cap (`item 8b`).
- **FR4.2 Retire egress injector spike (`#13946` item 7, CTO G11):** Decouple `inject-hosts-consistency.test.ts`, `types.test.ts`, and `iron-proxy-image-pin.test.ts` (replacing Guard 4's `SPIKE_SIDECAR` disk read with a pinned historical spike-digest literal citing the archived spike results note, and removing stale Guard 3 allowlist entries), update the 6 ledger/lint/baseline files (`pr-fanout-ledger.txt`, `test-relevance-paths.sh`, `lint-orphan-consumed-workflows.txt`, `lint-supabase-deprecated-endpoints.sh`, `lint-orphan-test-suites.sh`, `fixture-env-adoption.test.sh` / `fixture-relative-assert.baseline.txt`), and delete `.github/workflows/egress-injector-spike.yml`, `apps/web-platform/test/infra/egress-injector-spike/`, `egress-injector-policy.test.ts`, and `egress-injector-router.test.ts`.

### FR5: Read-Surface Policy Expansion, Copywriter `C4` & CLO Re-Screen (`PR-3e` — Wave 2b, after `PR-3d3a`, before Gate B-2)

- **FR5.1 Uncredentialed off-allowlist forwarding + path-scoped `secrets` (`#13871` item 1, `#13946` items 2 & 5, CTO G1(b)/R13, CPO P-h):** Prove `iron-proxy` v0.56.0 `secrets` `paths:` matching in `premise-probe.mjs`; add transport-neutral uncredentialed-forward verdict (distinct from `passthrough`), strip `Authorization` honoring CTO Q2 empty-header fail-closed, render path-scoped `secrets` rules in `renderInjectorConfig`, and resolve the flag-on chain-refused public `git clone` regression (`P-h`, per CTO Fork 5).
- **FR5.2 Git LFS download batch & unruled own-repo reads (`#13871` item 2, `#13946` item 3, CTO G2):** Implement pre-ruled `POST …/info/lfs/objects/batch` (`operation === "download"`, strict JSON/headers) and own-repo reads (`/archive/`, and per CTO Forks 3–4: `releases/download` and `api.github.com/repositories/<id>/…`).
- **FR5.3 `_method`-in-query-value narrowing (`#13871` item 3):** Narrow `isMethodOverrideQuery` (`classify.ts`) from value-substring refusal on reads while preserving all 3 decode readings (`decodePercent`, `INVISIBLE_CHARS`-stripped, `decodePercentRunsLegacy`), nested/bracketed key refusals, and CLO `C1` floor; update `verdict-freeze.test.ts` and `conformance/` tables.
- **FR5.4 `registry.npmjs.org` & Actions-log `brokerLive` `allowedDomains` (`#13946` Phase 6 fork 3):** Widen `buildAgentSandboxConfig` `brokerLive` `allowedDomains` per CTO Fork 6 while keeping `GITHUB_INJECT_HOSTS` locked at 4 hosts (zero `r1` / Gate B-10 drift).
- **FR5.5 Prompt reconciliation, Copywriter `C4` (`#13618` Part 1), `D1` copy audit & CLO Attestation:** Reconcile `BROKER_LIVE_PROMPT_ADDENDUM` and refusal texts against PR-3d3a empirical results; run `soleur:marketing:copywriter` across all 10 remaining `C4` rows in `credential-vend-copy-deck.md` (incl. `forcePushUnconfirmed`) and verify `D1` copy accuracy; complete full CLO re-screen, append DPIA memo §17 addendum, check `b11-v1` accuracy (bump to `b11-v2` if needed before any row exists), and commit `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md`.

## Technical Requirements

### TR1: Zero-Trigger Telemetry Boundary (PR-3d)

PR-3d1 MUST NOT add any new field name to `chain-refused`, `spawn-step-failed`, or `reportBrokerFlagUnreadable`, MUST NOT add any new `B1_REFUSAL_CONDITIONS` member, and MUST NOT modify `resolveBrokerPosture` refusal predicates.

### TR2: Sentry Alert Invariants (PR-3d1)

`sentry_alert.egress_chain_flag_unreadable` MUST use `trigger_conditions = []` (Sentry Guard 5 `#13559`), an unused `frequency_minutes` verified against fresh `origin/main` (`55` at branch time), and co-ship regenerated `alert-reference.json`, `README.md` totals, op-contract test, and runbook sync.

### TR3: Closed-World Deploy Tuple & Dark-Launch Gate (PR-3d2)

`--ulimit core=0` MUST be pinned in `docker-run-tuple.py` with updated dual `EXPECTED_POSTURE` digests; the post-swap `Max core file size` + `/proc/sys/kernel/core_pattern` check MUST ship non-blocking (`wg-dark-launch-deploy-gates`).

### TR4: Environment-Before-Workflow Ordering & `L9` Containment (PR-3d3b)

FR-S2's `github_repository_environment` MUST be applied via `apply-web-platform-infra.yml` BEFORE any committed workflow references `environment:`. Every FR-S2 workflow run MUST satisfy all 6 CLO `L9` rules. Obligation 11 MUST check both `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform`.

### TR5: Transport Boundary & Four-Host Lock (PR-3e)

No carrier/vendor type or `iron-proxy` literal may enter `apps/web-platform/server/credential-broker/` (`transport-boundary.test.ts` and `iron-proxy-image-pin.test.ts` Guard 3). `GITHUB_INJECT_HOSTS` MUST remain locked at exactly 4 hosts (`inject-hosts-consistency.test.ts`, Gate B-10, DPIA `r1`).

### TR6: Gate A-4 & Dark Posture Preservation (All PRs)

Every PR in this bundle ships with `FLAG_CREDENTIAL_BROKER=0` in Doppler `dev`/`prd`, zero Flagsmith overrides, zero PA-43 seed rows, and zero edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `TC_VERSION`, `LEGAL_DOC_SHAS`, `web-egress-disclosure.ts`, DPA Schedule 4 item 18, GDPR Policy §9, or `PA-2`/`8`/`37`/`38`.

### TR7: Pre-Plan Technical Rulings

Before implementation of each owning PR, `soleur:plan` MUST obtain binding CTO rulings (`soleur:engineering:cto` Rule interface) for Open Questions Forks 1–6 and record them in `decision-challenges.md`.
