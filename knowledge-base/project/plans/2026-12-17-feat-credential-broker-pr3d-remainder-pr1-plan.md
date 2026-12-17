---
title: "feat: Credential Broker PR-3d Remainder PR 1 (PR-3d2 + PR-3d3a + PR-3d3b Part 1)"
type: feat
date: 2026-12-17
slug: feat-credential-broker-pr3d-remainder-pr1
branch: feat-one-shot-credential-broker-pr3d-remainder-11637
issue: 11637
refs: ["#11637", "#13946", "#9842"]
draft_pr: 14308
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Credential Broker PR-3d Remainder — PR 1 (`PR-3d2` + `PR-3d3a` + `PR-3d3b Part 1`)

## Enhancement Summary

**Deepened on:** 2026-12-17 against live worktree HEAD `094a3942a4` (base `2ad62b7c56`, post-PR-3d1 `#14262` `v0.462.1`).
**Key improvements verified from live source & CTO rulings (`CTO-10`, `CTO-11`, `CTO-12`):**

1. **Caught silent breakage in `sandbox-masked-proc-docker.test.sh`:** `apps/web-platform/infra/sandbox-masked-proc-docker.test.sh:156-162` parses `docker-run-tuple.py posture --tuple prod` line-by-line and fails closed on any unmapped flag. Adding `--ulimit core=0` to `docker-run-tuple.py posture` requires adding a `--ulimit core=0` mapping arm in `sandbox-masked-proc-docker.test.sh` and updating the computed 12-hex `EXPECTED_POSTURE` digest from `e959fc801d99` to `78e61dbd9b8a` in both `apps/web-platform/test/docker-run-tuple-posture.test.ts` and `apps/web-platform/infra/docker-run-tuple.test.sh` (plus bumping exact `MIN_ROWS=399` for added mutation + H1 stub rows).
2. **Prevented Guard 3 `PRODUCTION` scope creep (`CTO-10`):** Naming the Obligations 9 & 11 workflow `.github/workflows/scheduled-egress-injector-watch.yml` (script `scripts/egress-injector-watch.sh`, Sentry monitor slug `scheduled-egress-injector-watch`) keeps all five Sentry cron-monitor ledgers (`cron-monitors.tf`, `cron-monitor-alerts.tf`, `infra/sentry/README.md`, `sentry-monitors-audit.sh`, `function-registry-count.test.ts`, `model.c4`) free of any `iron-proxy` spelling, so zero Sentry IaC files widen Guard 3's `PRODUCTION` exemption in `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts:1984`.
3. **Preserved `pr-fanout-ledger.txt` job ceiling while measuring genuine container cgroup v2 `memory.peak` (`CTO-11`):** Running the container-scoped 4-concurrent-chain `memory.peak` check inside `runner-build` via `docker run --rm --memory 4096m --ulimit core=0` against the freshly loaded `egress-chain-measure:runner` image (with plain Node ESM, because `Dockerfile:327` omits `tsx`/devDeps) measures true `/sys/fs/cgroup/memory.peak` while keeping `egress-chain-measure.yml` at `5` declared jobs.
4. **Prevented stale-allowlist red on spike retirement (`CTO-12`):** Retained `inject-hosts-consistency.test.ts` decoupled from deleted spike files (preserving `Object.isFrozen`, positional tuple order for `egress-policy.ts:14-15` / `vend-agent-text.ts:35-38`, and `isGithubInjectHost` coverage) and removed its now-stale `ALLOWED_FILES` entry in `iron-proxy-image-pin.test.ts:1952` (which Guard 3 line 2069 would otherwise reject).
5. **Captured complete five-ledger Sentry + C4 parity cascade:** Verified exact `c4-count-parity.test.sh` baseline (`C1=21->22`, `C2=15->16`, `C4=30->31`, `C5=16->17` in `model.c4` + `scripts/regenerate-c4-model.sh`), `function-registry-count.test.ts` `NON_INNGEST_MONITORS`, `infra/sentry/README.md` (`30 -> 31`), `sentry-monitor-iac-parity.test.ts`, and `terraform-target-parity.test.ts` (`REVIEWERS_RATCHET` + `TEST_FLOOR` bump from `595`).

---

## Overview

Implement and ship **PR 1 (`#14308`)** of the consolidated Credential Broker PR-3d remainder, combining **`PR-3d2`**, **`PR-3d3a`**, and **`PR-3d3b Part 1`** under dark posture (`FLAG_CREDENTIAL_BROKER=0`), Ref `#11637`, Ref `#13946`, epic `#9842`.

Prerequisite PR-3d1 (`#14262`) is already merged and verified in production (`de2fbd1468decc06ef47b22fff86c7593bd6028c`, `v0.462.1`, `sentry_alert.egress_chain_flag_unreadable` `id=1624268` applied, `FLAG_CREDENTIAL_BROKER=0` in Doppler `dev`/`prd`, production `/health` green).

**Authoritative archived references (already approved by CTO, CLO, and CPO in `20261216-175850`):**

- Spec: `knowledge-base/project/specs/archive/20261216-175850-feat-credential-broker-pr3d-pr3e-11637/spec.md` (`FR2`, `FR3`, `FR4`, `TR3`, `TR4`, `TR6`)
- Brainstorm: `knowledge-base/project/brainstorms/archive/20261216-175850-2026-12-16-credential-broker-pr3d-pr3e-brainstorm.md`
- Settled rulings: `knowledge-base/project/specs/archive/20261216-175850-feat-credential-broker-pr3d-pr3e-11637/decision-challenges.md` (`CTO-2` limb 2, `CTO-5`) + PR 1 rulings in `knowledge-base/project/specs/feat-one-shot-credential-broker-pr3d-remainder-11637/decision-challenges.md` (`CTO-10`, `CTO-11`, `CTO-12`, `OP-1`, `HOLD-PR1`)

---

## Problem Statement

Before Credential Broker can be flipped on for any founder/internal org (`FLAG_CREDENTIAL_BROKER=1`) or widened in PR-3e:

1. **Core-dump & mirror-env hardening gap (`PR-3d2`, `#13946` D2 + `CTO-2` limb 2):** The three production `docker run` tuples (`canary`, `prod` in `ci-deploy.sh`; `first-boot` in `cloud-init.yml`) do not yet set `--ulimit core=0`, so a crashing egress-chain/broker process could spill in-memory installation tokens or session keys into a core file; post-swap deploy does not yet verify `Max core file size` or `/proc/sys/kernel/core_pattern`; and `ci-deploy.sh` does not yet catch the `CPO P6-a` misconfiguration (`FLAG_CREDENTIAL_BROKER=1` with empty `FLAGSMITH_ENVIRONMENT_KEY`) in `$ENV_FILE`.
2. **Unmeasured sandbox/memory behavior & retired spike debt (`PR-3d3a`, `#13946` D-trust / CPO P1+P2+P6 / item 8b):** CI (`egress-chain-measure.yml` + `session-rows.ts`) has not yet empirically measured: (i) CLI model call under `brokerLive` env + mid-session CA bundle truncation (`D-trust`), (ii) every `BROKER_LIVE_PROMPT_ADDENDUM` bullet inside the real SDK bwrap sandbox including `git push` without `github_push_branch` and a renderable `kb-sync` held line (`CPO P6 + P2`), (iii) release-asset, Actions-log redirect hosts, and `npm` registry reachability (`CPO P1` / Phase 6 fork 3), and (iv) true container cgroup v2 `memory.peak` under the live `<= 4` concurrent chain cap (`item 8b`). Meanwhile, the superseded egress-injector spike (`.github/workflows/egress-injector-spike.yml`, `apps/web-platform/test/infra/egress-injector-spike/`, `egress-injector-policy.test.ts`, `egress-injector-router.test.ts`) still sits in the tree and holds exemptions across 7 ledger/lint/baseline files.
3. **Unenforced Obligations 9 & 11 and missing FR-S2 approval environment (`PR-3d3b Part 1`, `#13946` Obligations 9 & 11 + FR-S2):** No read-only scheduled workflow currently polls `paradigmxyz/iron-proxy` releases/GHSAs, scans the pinned GHCR image for CVEs (counts-only on this public repo), and verifies GHCR `private` visibility on BOTH `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform`; and Terraform does not yet declare the `fr-s2-probe` GitHub Environment (`reviewers { users = [54279] }`, main-only branch policy) needed before PR 2 can land the `workflow_dispatch` FR-S2 probe without triggering `#6780` vacuous auto-create.

---

## Proposed Solution

Deliver all three workstreams cleanly in PR 1 (`#14308`), strictly dark (`FLAG_CREDENTIAL_BROKER=0`), with zero CLO/DPIA `r1`–`r9` triggers and zero edits to `docs/legal/**`, `TC_VERSION`, or `web-egress-disclosure.ts`:

1. **Workstream A (`PR-3d2`):** Add `--ulimit core=0` to all 3 `docker run` tuples (`canary`, `prod` in `ci-deploy.sh`, `first-boot` in `cloud-init.yml`), enforce it in `docker-run-tuple.py` (`EXPECTED_POSTURE = 78e61dbd9b8a`), map it in `sandbox-masked-proc-docker.test.sh`, update both posture tests (`docker-run-tuple-posture.test.ts` and `docker-run-tuple.test.sh`), and add two non-blocking deploy probes in `ci-deploy.sh` (`broker_mirror_env_check` per `CTO-2` limb 2 and `core_dump_posture_probe` per `D2`) with unit tests (`ci-deploy-broker-probes.test.sh`).
2. **Workstream B (`PR-3d3b Part 1`):** Create `.github/workflows/scheduled-egress-injector-watch.yml` (`contents: read`, `packages: read`, zero `id-token`, zero `issues: write`), companion script `scripts/egress-injector-watch.sh`, and test `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` (admitted by exact path in `iron-proxy-image-pin.test.ts` Guard 3, leaving `iron-proxy-image-mirror.yml` Guard 2 untouched); declare `sentry_cron_monitor.scheduled_egress_injector_watch` (unrouted in PR 1 per `#8630`) across all five Sentry/C4 ledgers; and declare `apps/web-platform/infra/fr-s2-probe-environment.tf` wired into `.github/workflows/apply-web-platform-infra.yml` and `plugins/soleur/test/terraform-target-parity.test.ts` (`REVIEWERS_RATCHET`).
3. **Workstream C (`PR-3d3a`):** Extend `apps/web-platform/test/infra/egress-chain/session-rows.ts` and `.github/workflows/egress-chain-measure.yml` with the 4 required measurement batteries (using a real-SDK driver inside `apps/web-platform/test/infra/egress-chain/` and container-scoped `/sys/fs/cgroup/memory.peak` inside `runner-build`), then fully retire `.github/workflows/egress-injector-spike.yml`, `apps/web-platform/test/infra/egress-injector-spike/**`, `egress-injector-policy.test.ts`, and `egress-injector-router.test.ts`, decoupling `inject-hosts-consistency.test.ts`, `types.test.ts`, and `iron-proxy-image-pin.test.ts` Guards 3–4, and removing all spike entries from the 7 ledger/lint/baseline/provenance files.

**Explicitly deferred to PR 2 (out of scope for PR 1):**

- FR-S2 `workflow_dispatch` probe workflow referencing `environment: fr-s2-probe` (must land ONLY after PR 1 merges and `apply-web-platform-infra.yml` creates `fr-s2-probe` on `main`).
- Moving `scheduled_egress_injector_watch` from `local.cron_monitor_alert_unrouted` into `sentry_alert.cron_monitor_failure.monitor_ids` and regenerating `alert-reference.json` (`#8630` two-PR rule).
- All PR-3e policy widening (`archive/...`, `scope-empty` public clone, `registry.npmjs.org` + `GITHUB_ACTIONS_LOG_ACCOUNTS` in `brokerLive`).

---

## Research Insights

### Premise Validation (verified 2026-12-17 against live GitHub & worktree `094a3942a4`)

- **GitHub issues:** `#11637`, `#13946`, `#9842` all confirmed `OPEN`; prerequisite PR-3d1 `#14262` confirmed `MERGED` at `de2fbd1468decc06ef47b22fff86c7593bd6028c` (`2026-12-17T03:44:15Z`); draft PR `#14308` confirmed `OPEN` on `feat-one-shot-credential-broker-pr3d-remainder-11637`.
- **Collision precheck:** Zero other open PRs targeting `#11637` or `#13946`.
- **Live GitHub Environments (`gh api repos/jikig-ai/soleur/environments`):** 12 existing environments (`deploy-channel`, `DISCORD_WEBHOOK_URL`, `github-pages`, `infra-privileged`, `inngest-config-signing`, `inngest-cutover`, `key-rotate-approval`, `release-publish`, `sentry-infra-apply`, `ssh-bridge`, `web-platform-infra-apply`, `workspaces-luks-cutover`). `fr-s2-probe` does NOT exist yet -> pure Terraform creation, zero import/adoption needed.
- **Live `docker-run-tuple.py` output:** `docker-run-tuple:ok tuples=3 posture=e959fc801d99`. With `ulimit=core=0` appended to `digest()` (`sha256("apparmor=soleur-bwrap\nseccomp=/etc/docker/seccomp-profiles/soleur-bwrap.json\ntmpfs=/tmp:rw,nosuid,nodev,size=256m\nulimit=core=0\n")[:12]`), the deterministic new posture digest is **`78e61dbd9b8a`**.
- **Live `cloud-init.yml` size:** 51,439 raw bytes / 18,680 gzip bytes (`bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` passed 101/101 tests; `WEB_GZIP_BUDGET = 25_700`, `HETZNER_CAP = 32_768`). Adding `--ulimit core=0 \` adds 17 raw bytes (< 15 gzip bytes).
- **Live `c4-count-parity.test.sh`:** 13/13 PASS at baseline (`C1=21`, `C2=15`, `C4=30`, `C5=16`). Adding 1 schedule-fired Sentry heartbeat workflow + 1 `sentry_cron_monitor` increments `C1: 21->22`, `C2: 15->16`, `C4: 30->31`, `C5: 16->17`.
- **Live `terraform-target-parity.test.ts`:** `TEST_FLOOR = 595` (exact `grep -cE '^\s*test\('`), `REVIEWERS_RATCHET` pins `key_rotate_approval` and `workspaces_luks_cutover` (`users = [54279]`).
- **Live Grype & Actions SHA pins verified on `main`:**
  - `GRYPE_VERSION: 0.119.0`, `GRYPE_SHA256: 3fa2dc4b924621ab65404cf08d0b8438d896d80ab949c9d5a4ca283c36004c9b` (verified in `.github/workflows/image-cve-scan.yml` and `scripts/image-cve-scan.test.sh:962`)
  - `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (`# v4.3.1`, verified in `scheduled-keyward-host-watch.yml`, `image-cve-scan.yml`, `egress-chain-measure.yml`)
  - `docker/login-action@c94ce9fb468520275223c153574b00df6fe4bcc9` (`# v3.7.0`, verified in `image-cve-scan.yml`)
  - `./.github/actions/sentry-heartbeat` (local composite action)
- **Live `cc-dispatcher.ts` prompt assembly (`apps/web-platform/server/cc-dispatcher.ts:4414-4422`):**
  `effectiveSystemPrompt + brokerNoNetworkSuffix + (webEgress ? WEB_EGRESS_PROMPT_ADDENDUM : "") + githubReadPromptSuffix + (brokerLiveOptions ? BROKER_LIVE_PROMPT_ADDENDUM : "") + startFailedSuffix`, where `buildKbSyncHeldAgentLine` (`server/kb-sync-held-agent-line.ts`, `isRenderableHeldCount` from `@/lib/kb-sync-held-copy`) is placed in `effectiveSystemPrompt` BEFORE `BROKER_LIVE_PROMPT_ADDENDUM` so the live-chain addendum overrides generic GitHub-auth/held guidance.

### Property List & Cut List (Phase 0.6b)

- **Must-hold properties:**
  1. Every app-container `docker run` tuple (`canary`, `prod`, `first-boot`) carries `--ulimit core=0` and is verified by `docker-run-tuple.py` + `sandbox-masked-proc-docker.test.sh`.
  2. All new `ci-deploy.sh` probes (`broker_mirror_env_check`, `core_dump_posture_probe`) are non-blocking (`|| true`, zero deploy aborts, zero leaked secrets) per `wg-dark-launch-deploy-gates`.
  3. `.github/workflows/iron-proxy-image-mirror.yml` is 100% untouched (Guard 2 preserved); new `.github/workflows/scheduled-egress-injector-watch.yml` is strictly read-only (`contents: read`, `packages: read`, zero `id-token`, zero `issues: write`), prints counts-only for CVEs on this public repo, and carries zero digest/binary-sha256 literals (Guard 5 preserved).
  4. `fr-s2-probe` GitHub Environment exists in Terraform with `reviewers { users = [54279] }` and main-only deployment policy (`prevent_destroy = true`), wired in `apply-web-platform-infra.yml` and pinned in `terraform-target-parity.test.ts`; ZERO workflows reference `environment: fr-s2-probe` in PR 1.
  5. `egress-chain-measure.yml` stays at 5 declared jobs (`pr-fanout-ledger.txt`), measures all 4 new batteries (`D-trust`, `BROKER_LIVE_PROMPT_ADDENDUM` real SDK sandbox + `kb-sync` held line, redirect hosts + `npm` reachability, container cgroup v2 `memory.peak` under `<= 4` chains), and zero files from `egress-injector-spike` remain anywhere in the repo (except historical archived docs in `knowledge-base/` and Guard 4's pinned historical digest literal).
- **Cut List (intentionally excluded from PR 1):**
  - FR-S2 `workflow_dispatch` probe referencing `environment: fr-s2-probe` (PR 2, after Terraform creates the environment).
  - Routing `scheduled_egress_injector_watch` into `sentry_alert.cron_monitor_failure` + regenerating `alert-reference.json` (PR 2, `#8630` two-PR rule).
  - Blocking promotion of `broker_mirror_env_check` / `core_dump_posture_probe` (future follow-up after first green deploy observation per `wg-dark-launch-deploy-gates`).
  - All PR-3e policy widening (`archive/...`, `scope-empty` clone, `registry.npmjs.org` / `GITHUB_ACTIONS_LOG_ACCOUNTS` in `brokerLive`).
  - Any edits to `docs/legal/**`, `TC_VERSION`, `web-egress-disclosure.ts`, Flagsmith flags, Doppler values, or Supabase migrations.

---

## Open Code-Review Overlap

Scanned all 106 open `code-review` issues against every file touched by PR 1:

| Issue | Matching File | Overlap Assessment | Disposition |
|---|---|---|---|
| `#13854` — Pin every graded apply line and workflow-level keys for host-creating jobs in other workflows (`#13826` verification P3s) | `plugins/soleur/test/terraform-target-parity.test.ts` | Orthogonal: `#13854` covers host-creating jobs in other workflows (`bastion-host-create.yml`, etc.), whereas PR 1 only adds `fr_s2_probe` to `REVIEWERS_RATCHET`, pins its `-target=` lines in `apply-web-platform-infra.yml`, and bumps `TEST_FLOOR`. | **Acknowledge** (avoid disturbing adjacent host-creating-job assertions; re-verify `TEST_FLOOR` exact count). |

---

## Files to Create

- `.github/workflows/scheduled-egress-injector-watch.yml` — Read-only daily scheduled workflow (`contents: read`, `packages: read`, zero `id-token`, zero `issues: write`) implementing Obligations 9 & 11 with ADR-033 override header (`<!-- gate-override: new-scheduled-cron-prefer-inngest -->`), SHA256-pinned Grype scan (counts-only public logging), and schedule-only `actions/sentry-heartbeat`.
- `scripts/egress-injector-watch.sh` — Executable check engine invoked by `scheduled-egress-injector-watch.yml`: reads pinned tag/digest from `apps/web-platform/infra/iron-proxy-image.provenance.md`, polls `paradigmxyz/iron-proxy` upstream releases & GHSAs via `scripts/lib/bearer-curl.sh`, verifies GHCR `private` visibility on BOTH `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform` (fail-closed), and parses Grype JSON inside 0700 `$RUNNER_TEMP` scratch dir emitting counts-only verdicts.
- `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` — Contract + mutation test suite for `.github/workflows/scheduled-egress-injector-watch.yml` and `scripts/egress-injector-watch.sh` (verifies permissions, no `id-token`, no `issues: write`, no digest/binary-sha256 literals, Grype SHA256 pin parity with `image-cve-scan.yml`, counts-only CVE logging, both GHCR packages checked fail-closed, GHSA fail-closed, schedule-only heartbeat).
- `apps/web-platform/infra/fr-s2-probe-environment.tf` — Terraform declaration for `github_repository_environment.fr_s2_probe` (`reviewers { users = [54279] }`, custom branch policies) and `github_repository_environment_deployment_policy.fr_s2_probe_main` (`branch_pattern = "main"`, `prevent_destroy = true`), mirroring `key-rotate-approval-environment.tf`.
- `apps/web-platform/infra/ci-deploy-broker-probes.test.sh` — Unit & mutation test suite (auto-discovered by `apps/web-platform/infra/run-registered-suites.sh`) extracting and testing `broker_mirror_env_check` (`CTO-2` limb 2) and `core_dump_posture_probe` (`D2`) in `apps/web-platform/infra/ci-deploy.sh` with stubbed `$ENV_FILE`, `docker`, and `/proc/sys/kernel/core_pattern`.
- `apps/web-platform/test/infra/egress-chain/sdk-sandbox-driver.mts` — Production-wired real-SDK bwrap sandbox measurement driver (adapted cleanly without importing anything from retired `egress-injector-spike/`) driving `D-trust` (TLS model call + mid-session CA bundle truncation), `BROKER_LIVE_PROMPT_ADDENDUM` bullet matrix + renderable `kb-sync` held-line prompt ordering (`CPO P6 + P2`), and redirect-host / `npm` reachability (`CPO P1` / Phase 6 fork 3).
- `apps/web-platform/test/infra/egress-chain/memory-peak-container.mjs` — Plain Node ESM driver (zero `tsx`/devDep dependency) run inside `docker run --rm --memory 4096m --ulimit core=0 egress-chain-measure:runner` during `runner-build` to exercise 4 concurrent chains + 5th `spawn-failed` refusal against baked `/app/bin/egress-injector`, `/app/infra/egress-hook.mjs`, and `/app/infra/egress-forwarder.mjs` and read `/sys/fs/cgroup/memory.peak` fail-closed.

## Files to Edit

### Workstream A — PR-3d2 (Core-Dump Hardening & `CTO-2` Limb 2)

- `apps/web-platform/infra/ci-deploy.sh` — Add `--ulimit core=0 \` to `canary` (~line 6191) and `prod` (~line 6643) `docker run -d` tuples; add non-blocking `broker_mirror_env_check "$ENV_FILE" || true` right after `host_key_next_check "$ENV_FILE"` (~line 6162); add non-blocking `core_dump_posture_probe || true` beside `pqc_runtime_probe || true` (~line 6752).
- `apps/web-platform/infra/cloud-init.yml` — Add `--ulimit core=0 \` to `first-boot` `docker run -d` (~line 819) with zero added prose comments (`CTO-5`).
- `apps/web-platform/infra/lib/docker-run-tuple.py` — Add `ULIMIT_CORE = "core=0"`, add `"--ulimit"` to `VALUE_OPTS` and `_SCALARS` for all 3 tuples, parse and validate `rec.ulimit` (reject missing, duplicate, variable expansion, or wrong value), include `ulimit` in `projection_of` / `check_projection`, include `"ulimit=" + ULIMIT_CORE` in `digest()` (producing `78e61dbd9b8a`), and emit `--ulimit core=0` in `posture` subcommand.
- `apps/web-platform/infra/sandbox-masked-proc-docker.test.sh` — Add `"--ulimit core=0") POSTURE_OPTS+=(--ulimit "$pval"); POSTURE_SEEN_UL=$((POSTURE_SEEN_UL + 1)) ;;` to the `POSTURE_RAW` mapping loop (~line 156) and assert `POSTURE_SEEN_UL -eq 1`.
- `apps/web-platform/test/docker-run-tuple-posture.test.ts` — Update `EXPECTED_POSTURE` from `"e959fc801d99"` to `"78e61dbd9b8a"` and assert `--ulimit core=0` is present in `posture --tuple prod` output.
- `apps/web-platform/infra/docker-run-tuple.test.sh` — Update `EXPECTED_POSTURE` from `"e959fc801d99"` to `"78e61dbd9b8a"`, add kill rows + H1 stub rows for `--ulimit` missing (`canary`, `prod`, `first-boot`), wrong value (`--ulimit core=unlimited`, `--ulimit nofile=1024`), duplicate `--ulimit`, and variable expansion (`--ulimit "$ULIMIT"`), and update exact `MIN_ROWS` (`399` + exact added count).

### Workstream B — PR-3d3b Part 1 (Obligations 9 & 11 Watcher + FR-S2 Terraform Environment)

- `.github/workflows/apply-web-platform-infra.yml` — Add `-target=github_repository_environment.fr_s2_probe` and `-target=github_repository_environment_deployment_policy.fr_s2_probe_main` to the non-SSH `apply` stage (~line 528) and verify `plan` stage covers `apps/web-platform/infra/fr-s2-probe-environment.tf`.
- `plugins/soleur/test/terraform-target-parity.test.ts` — Add `"fr_s2_probe"` to `REVIEWERS_RATCHET`, add population/policy/`-target=` parity tests for `fr_s2_probe` + `fr_s2_probe_main`, and bump `TEST_FLOOR` from `595` to exact new `grep -cE '^\s*test\('` count.
- `apps/web-platform/infra/sentry/cron-monitors.tf` — Add `resource "sentry_cron_monitor" "scheduled_egress_injector_watch"` (`crontab = "17 6 * * *"`, `checkin_margin_minutes = 1320`, `max_runtime_minutes = 15`, `failure_issue_threshold = 1`, `recovery_threshold = 1`, `timezone = "UTC"`, zero `iron-proxy` spelling in comments).
- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` — Add `scheduled_egress_injector_watch = "route after first apply (#13946)"` to `local.cron_monitor_alert_unrouted` (two-PR rule `#8630`, zero `iron-proxy` spelling in comments).
- `apps/web-platform/infra/sentry/README.md` — Update cron monitor count prose (`30 -> 31`) in the two T25-checked locations (lines 39 & 363; zero `iron-proxy` spelling).
- `apps/web-platform/test/server/inngest/function-registry-count.test.ts` — Add `"scheduled-egress-injector-watch"` to `NON_INNGEST_MONITORS` (zero `iron-proxy` spelling).
- `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts` — Add dedicated `describe("scheduled-egress-injector-watch monitor ...")` parity block matching `scheduled-keyward-host-watch` (crontab, heartbeat slug, unrouted state).
- `knowledge-base/engineering/architecture/diagrams/model.c4` — Update the 4 C4 count parity edges (`C1: 21 -> 22`, `C2: 15 -> 16`, `C4: 30 -> 31`, `C5: 16 -> 17`) for the new `schedule:`-fired Sentry-heartbeat workflow and `sentry_cron_monitor` (zero `iron-proxy` spelling).
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — Regenerate via `bash scripts/regenerate-c4-model.sh` after editing `model.c4`.
- `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` — Register `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` if required by shard balance / orphan-suite checks (verify via `scripts/lint-orphan-test-suites.sh`).

### Workstream C — PR-3d3a (In-Sandbox & `memory.peak` Measurements + Full Spike Retirement)

- `.github/workflows/egress-chain-measure.yml` — Keep 5 declared jobs (`pr-fanout-ledger.txt` ceiling `5`); add container-scoped `memory.peak` measurement step in `runner-build` invoking `memory-peak-container.mjs` inside `docker run --rm --memory 4096m --ulimit core=0 egress-chain-measure:runner`; ensure `session-rows` runs the expanded rows including `sdk-sandbox-driver.mts` (`D-trust`, `BROKER_LIVE_PROMPT_ADDENDUM` + `kb-sync` held line, redirect hosts + `npm`, and 4-chain `VmHWM` + 5th refusal); add `pull_request.paths` entries for `memory-peak-container.mjs` / `sdk-sandbox-driver.mts` (already covered by `apps/web-platform/test/infra/egress-chain/**`).
- `apps/web-platform/test/infra/egress-chain/session-rows.ts` — Add the 4 new measurement groups (4-concurrent-chains + 5th `spawn-failed` `chain-cap` + `VmHWM` sum; `D-trust` CLI TLS model call + mid-session CA bundle truncation; `BROKER_LIVE_PROMPT_ADDENDUM` bullet matrix inside real SDK bwrap sandbox with `git push` approval round-trip and `kb-sync` held-line ordering; redirect hosts `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `productionresultssa0.blob.core.windows.net`, and `registry.npmjs.org` reachability).
- `apps/web-platform/test/infra/egress-chain/measure.test.sh` — Wire execution and summary table rendering for the newly added `session-rows.ts` rows and `sdk-sandbox-driver.mts` results.
- `apps/web-platform/test/credential-broker/inject-hosts-consistency.test.ts` — Decouple from all deleted spike files (`CTO-12`): pin `Object.isFrozen(GITHUB_INJECT_HOSTS)`, exact 4-host positional order, `isGithubInjectHost` case-sensitivity/negative controls, `normalizeHost`, and production consumer agreement (`BROKER_LIVE_PROMPT_ADDENDUM`, `buildAgentSandboxConfig`).
- `apps/web-platform/server/credential-broker/inject-hosts.ts` — Update stale spike comment on lines 3–5 to point to `inject-hosts-consistency.test.ts` and production consumers.
- `apps/web-platform/test/egress-adapters/iron-proxy/types.test.ts` — Remove `SPIKE_PROTO` read (line 14) and the deleted-spike comparison test (lines 82–90); replace with an inline sha256 self-integrity pin of `server/egress-adapters/iron-proxy/transform.proto` (preserving all AST/message/enum checks).
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` — Remove `SPIKE_SIDECAR` constant (lines 29–32); in Guard 3 remove `"apps/web-platform/test/infra/egress-injector-spike/"` from `ALLOWED_PREFIXES`, remove `"apps/web-platform/test/egress-injector-policy.test.ts"`, `"apps/web-platform/test/egress-injector-router.test.ts"`, and `"apps/web-platform/test/credential-broker/inject-hosts-consistency.test.ts"` from `ALLOWED_FILES`, add `".github/workflows/scheduled-egress-injector-watch.yml"`, `"scripts/egress-injector-watch.sh"`, and `"plugins/soleur/test/scheduled-egress-injector-watch.test.sh"` to `ALLOWED_FILES`, and admit `".github/workflows/scheduled-egress-injector-watch.yml"` alongside `".github/workflows/iron-proxy-image-mirror.yml"` in the line 1984 `PRODUCTION` exemption; in Guard 4 (lines 2074–2088) replace `read(SPIKE_SIDECAR)` disk read with pinned historical spike-digest literal `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff` and `docker.io/ironsh/iron-proxy` citing `knowledge-base/project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md`.
- `apps/web-platform/infra/iron-proxy-image.provenance.md` — Update line 39 prose pointer from deleted `apps/web-platform/test/infra/egress-injector-spike/image-pin.md` to archived `knowledge-base/project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md`.
- `scripts/pr-fanout-ledger.txt` — Delete line 82 (`egress-injector-spike.yml` row) and remove the trailing `"mirroring the egress-injector-spike.yml row"` phrase on line 81 (`egress-chain-measure.yml` row; keep ceiling `5`).
- `scripts/lib/test-relevance-paths.sh` — Remove line 209 (`".github/workflows/egress-injector-spike.yml"`).
- `scripts/lint-orphan-consumed-workflows.txt` — Remove line 22 (`.github/workflows/egress-injector-spike.yml`) and add `.github/workflows/scheduled-egress-injector-watch.yml` only if it references `.test.sh` (it does NOT — verify via `scripts/lint-orphan-test-suites.sh`).
- `scripts/lint-supabase-deprecated-endpoints.sh` — Remove line 148 exemption for `injector-spike-docker.test.sh`.
- `scripts/lint-orphan-test-suites.sh` — Update comment at line 357 referencing `egress-injector-spike.yml` (verify `scripts/lint-orphan-test-suites.test.sh` passes).
- `plugins/soleur/test/fixture-env-adoption.test.sh` — Remove line 437 (`apps/web-platform/test/infra/egress-injector-spike/stub-github/server.mjs`).
- `plugins/soleur/test/fixture-relative-assert.baseline.txt` — Remove lines 323–326 (`egress-injector-spike/...`).

## Files to Delete

- `.github/workflows/egress-injector-spike.yml`
- `apps/web-platform/test/infra/egress-injector-spike/` (all 20 files in directory)
- `apps/web-platform/test/egress-injector-policy.test.ts`
- `apps/web-platform/test/egress-injector-router.test.ts`

---

## Technical Approach

### Implementation Phases

#### Phase 1 — PR-3d2: Core-Dump Hardening, Tuple Posture & `CTO-2` Limb 2

1. **Update all 3 `docker run` tuples (`CTO-5`):**
   - `apps/web-platform/infra/ci-deploy.sh`: add `--ulimit core=0 \` to `canary` (~line 6191) and `prod` (~line 6643) `docker run -d` invocations.
   - `apps/web-platform/infra/cloud-init.yml`: add `--ulimit core=0 \` to `first-boot` `docker run -d` (~line 819) with **zero added prose comments** (keeps modeled gzip inside `WEB_GZIP_BUDGET = 25_700`).
2. **Enforce `--ulimit core=0` in `docker-run-tuple.py` + posture consumers:**
   - Add `ULIMIT_CORE = "core=0"`, add `"--ulimit"` to `VALUE_OPTS` and `_SCALARS` (so it applies uniformly to all 3 tuples), add `self.ulimit: list[str] = []` to `Record`, reject variable expansion (`$`/`\``) as`UNPARSEABLE_OPTION`, reject duplicate`--ulimit` or value `!= "core=0"` as `POSTURE_VALUE`, add`tuple(rec.ulimit)` to `projection_of` + `check_projection`, append`"ulimit=" + ULIMIT_CORE` to `digest()`(`sha256`prefix = **`78e61dbd9b8a`**), and emit`--ulimit core=0` in `posture` subcommand.
   - Update `apps/web-platform/infra/sandbox-masked-proc-docker.test.sh:156-165` to accept `"--ulimit core=0"` from `POSTURE_RAW` (`POSTURE_OPTS+=(--ulimit "$pval")`) and assert `POSTURE_SEEN_UL -eq 1`.
   - Update `EXPECTED_POSTURE` to `"78e61dbd9b8a"` in BOTH `apps/web-platform/test/docker-run-tuple-posture.test.ts` and `apps/web-platform/infra/docker-run-tuple.test.sh`. Add kill rows + H1 stub rows (`classify` and `projection` arms) for missing/wrong/duplicate/variable `--ulimit` across all 3 tuples and bump exact `MIN_ROWS` in `docker-run-tuple.test.sh`.
3. **Add two non-blocking deploy probes in `apps/web-platform/infra/ci-deploy.sh` (`wg-dark-launch-deploy-gates`):**
   - **`broker_mirror_env_check "$ENV_FILE"` (`CTO-2` limb 2):** Called immediately after `host_key_next_check "$ENV_FILE"` (~line 6162) with `|| true`. Parses `$ENV_FILE` line-by-line (never `source`s it, never prints any value), implementing docker `--env-file` last-entry-wins semantics for `FLAG_CREDENTIAL_BROKER` and `FLAGSMITH_ENVIRONMENT_KEY`. If `FLAG_CREDENTIAL_BROKER` equals `1` (trimmed) and `FLAGSMITH_ENVIRONMENT_KEY` is empty/absent, logs a closed-grammar line `broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key flag_credential_broker=1 flagsmith_key_present=0` (and sends a fail-open `logger -t soleur-deploy -p user.err` event); otherwise logs `broker_mirror_env_check status=ok flag_credential_broker=<0|1|unset> flagsmith_key_present=<0|1>`. Never returns non-zero to abort deploy.
   - **`core_dump_posture_probe` (`D2`):** Called post-swap beside `pqc_runtime_probe || true` (~line 6752) with `|| true`. Reads container PID 1 `Max core file size` via bounded `timeout 8 docker exec "$PROD_CONTAINER" grep '^Max core file size' /proc/1/limits` (parsing soft & hard numeric columns; expecting `0` and `0`) and reads host `/proc/sys/kernel/core_pattern` directly on the host (classifying only closed-grammar `core_pattern_piped=true|false` based on whether the first byte is `|`, never emitting raw unbounded host text). Emits one closed-grammar line `core_dump_posture_probe status=ok|warn core_limit_soft=<val> core_limit_hard=<val> core_pattern_piped=<true|false>`. Never aborts deploy.
   - Create `apps/web-platform/infra/ci-deploy-broker-probes.test.sh` (auto-discovered by `apps/web-platform/infra/run-registered-suites.sh`) testing both functions via function extraction (mirroring `ci-deploy-pqc-probes.test.sh`) across clean, misconfigured, duplicate-key override, secret-redaction, piped `core_pattern`, nonzero `Max core file size`, and `docker exec` timeout failure modes.

#### Phase 2 — PR-3d3b Part 1: Obligations 9 & 11 Watcher + FR-S2 Terraform Environment

1. **Obligations 9 & 11 Scheduled Watcher (`CTO-10`):**
   - Create `.github/workflows/scheduled-egress-injector-watch.yml`:
     - Top comment: `# <!-- gate-override: new-scheduled-cron-prefer-inngest -->` with ADR-033 rationale (requires Grype binary + GHCR `packages: read` token + `paradigmxyz/iron-proxy` GitHub API, unavailable in the Inngest runtime; matches `scheduled-keyward-host-watch.yml`).
     - Triggers: `schedule: - cron: '17 6 * * *'` (daily 06:17 UTC, offset from `scheduled-keyward-host-watch.yml` `23 5 * * *` and `image-cve-scan.yml`) + `workflow_dispatch: {}`.
     - Top-level permissions: `contents: read`, `packages: read` ONLY (zero `id-token`, zero `issues: write`).
     - `concurrency: { group: scheduled-egress-injector-watch, cancel-in-progress: false }`.
     - `watch` job (`runs-on: ubuntu-24.04`, `timeout-minutes: 15`, `env:` carrying `GRYPE_VERSION: "0.119.0"` and `GRYPE_SHA256: "3fa2dc4b924621ab65404cf08d0b8438d896d80ab949c9d5a4ca283c36004c9b"` matching `image-cve-scan.yml`):
       1. `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (`persist-credentials: false`).
       2. `docker/login-action@c94ce9fb468520275223c153574b00df6fe4bcc9` (`registry: ghcr.io`, `username: ${{ github.actor }}`, `password: ${{ secrets.GITHUB_TOKEN }}`).
       3. Install SHA256-verified Grype tarball (`echo "${GRYPE_SHA256}  ${dir}/grype.tgz" | sha256sum -c -`).
       4. Run `bash scripts/egress-injector-watch.sh` passing `GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}` (uses `scripts/lib/bearer-curl.sh`, ADR-280).
     - `heartbeat` job (`needs: [watch]`, `if: always() && github.event_name == 'schedule'`, `permissions: { contents: read }`): runs `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` + `uses: ./.github/actions/sentry-heartbeat` with `monitor-slug: scheduled-egress-injector-watch`, `status: ${{ needs.watch.result == 'success' && 'ok' || 'error' }}`, `sentry-dsn: ${{ secrets.SENTRY_DSN }}`.
   - Create `scripts/egress-injector-watch.sh`:
     - Parses pinned upstream tag, release date, and mirror digest from `apps/web-platform/infra/iron-proxy-image.provenance.md` (single source of truth; script carries ZERO digest or binary-sha256 literals — Guard 5!).
     - **Check 1 (Obligation 9 — upstream release & GHSA poll):** Calls `https://api.github.com/repos/paradigmxyz/iron-proxy/releases/latest` and `https://api.github.com/repos/paradigmxyz/iron-proxy/security-advisories` via `bearer-curl.sh`. Fails closed (exit 1 + `::error::`) on API error, non-JSON payload, or any published GHSA affecting the pinned version; records newer upstream tag or `>= 90` days since latest upstream release as structured status line (`upstream_release_status=current|newer_available|stale_90d`) and fails loud on `ghsa_open_count > 0`.
     - **Check 2 (Obligation 9 — pinned GHCR image CVE scan, public-repo counts-only):** Creates `0700` scratch dir under `${RUNNER_TEMP}` with `EXIT` cleanup trap, runs `grype "registry:ghcr.io/jikig-ai/iron-proxy@${PIN_DIGEST}" -o json --file "${scratch}/grype.json"`, parses ONLY severity counts (`critical`, `high`, `medium`, `low`, `negligible`, `fixable_critical`, `fixable_high`) via `jq`. **NEVER prints CVE IDs, package names, or versions to stdout, stderr, or `$GITHUB_STEP_SUMMARY`, and NEVER uploads `grype.json` as an artifact.** Fails closed (exit 1 + `::error::EGRESS_INJECTOR_WATCH_CVE critical=<N> high=<N> fixable_critical=<N> fixable_high=<N>`) when `fixable_critical + fixable_high > 0` or Grype fails.
     - **Check 3 (Obligation 11 / CLO L3, L24 — recurring GHCR `private` visibility on BOTH packages):** Calls `https://api.github.com/orgs/jikig-ai/packages/container/iron-proxy` AND `https://api.github.com/orgs/jikig-ai/packages/container/soleur-web-platform` via `bearer-curl.sh` (`packages: read`). Fails closed unless BOTH return HTTP 200 with `.visibility == "private"`.
   - Create `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` verifying workflow YAML invariants, Grype SHA256 pin parity with `image-cve-scan.yml`, no digest/binary-sha256 literals, no `id-token`/`issues: write`, and exercising `scripts/egress-injector-watch.sh` against stubbed `curl`/`grype` fixtures for every pass & fail-closed branch (including verifying stdout/stderr never leak a planted sentinel advisory ID or package name `planted-secret-pkg`).
2. **Sentry Cron Monitor Five-Ledger Update (`#8630` two-PR rule, `CTO-10`):**
   - `apps/web-platform/infra/sentry/cron-monitors.tf`: declare `resource "sentry_cron_monitor" "scheduled_egress_injector_watch"` (`name = "scheduled-egress-injector-watch"`, `schedule = { crontab = "17 6 * * *" }`, `checkin_margin_minutes = 1320`, `max_runtime_minutes = 15`, `failure_issue_threshold = 1`, `recovery_threshold = 1`, `timezone = "UTC"`).
   - `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`: add `scheduled_egress_injector_watch = "route after first apply (#13946)"` in `local.cron_monitor_alert_unrouted`.
   - `apps/web-platform/infra/sentry/README.md`: update `30` -> `31` cron monitors prose.
   - `apps/web-platform/test/server/inngest/function-registry-count.test.ts`: add `"scheduled-egress-injector-watch"` to `NON_INNGEST_MONITORS`.
   - `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts`: add parity block asserting workflow crontab === Terraform crontab, heartbeat slug === monitor name, `if: always() && github.event_name == 'schedule'`, and unrouted ledger entry.
   - `knowledge-base/engineering/architecture/diagrams/model.c4`: update `C1: 21->22`, `C2: 15->16`, `C4: 30->31`, `C5: 16->17`, then run `bash scripts/regenerate-c4-model.sh` to sync `model.likec4.json`.
   - **Zero `iron-proxy` spelling in any of the six files above** (`CTO-10`).
3. **FR-S2 Terraform Environment (`apps/web-platform/infra/fr-s2-probe-environment.tf`):**
   - Declare `github_repository_environment.fr_s2_probe` (`repository = "soleur"`, `environment = "fr-s2-probe"`, `reviewers { users = [54279] }`, `deployment_branch_policy { protected_branches = false; custom_branch_policies = true }`) and `github_repository_environment_deployment_policy.fr_s2_probe_main` (`repository = "soleur"`, `environment = github_repository_environment.fr_s2_probe.environment`, `branch_pattern = "main"`, `lifecycle { prevent_destroy = true }`).
   - Add `-target=github_repository_environment.fr_s2_probe` and `-target=github_repository_environment_deployment_policy.fr_s2_probe_main` in `.github/workflows/apply-web-platform-infra.yml` (~line 528).
   - Update `plugins/soleur/test/terraform-target-parity.test.ts`: add `"fr_s2_probe"` to `REVIEWERS_RATCHET`, add `fr_s2_probe` + `fr_s2_probe_main` target/policy/prevent-destroy assertions, and bump `TEST_FLOOR` from `595` to exact measured `test(` count.
   - **Confirm zero workflows reference `environment: fr-s2-probe` in PR 1** (stays in PR 2).

#### Phase 3 — PR-3d3a: In-Sandbox & `memory.peak` CI Measurements + Full Spike Retirement

1. **Add the 4 measurement batteries (`CTO-11`):**
   - **Battery 1 — `D-trust` (CLI model call under `brokerLive` env + mid-session CA bundle truncation):** In `apps/web-platform/test/infra/egress-chain/sdk-sandbox-driver.mts` (invoked from `session-rows.ts` / `measure.test.sh`), start an in-process HTTPS stub Messages API signed by a test root CA bundled with the session CA bundle created by `prepareBrokerSessionFiles`, run the real `@anthropic-ai/claude-agent-sdk` `query()` under `buildAgentEnv(..., { brokerLive })` (`SSL_CERT_FILE`, `GIT_SSL_CAINFO`, `NODE_EXTRA_CA_CERTS`) + `buildAgentSandboxConfig(..., { allowWebEgress: true, brokerChainRoot, brokerLiveHosts: GITHUB_INJECT_HOSTS })`. Verify turn 1 model call succeeds over TLS; then truncate the session CA bundle file to 0 bytes mid-session and execute turn 2 model call + sandboxed `git`/`gh` probe, recording exact pass/fail outcome for both the CLI model connection and sandboxed child process (empirically resolving the ADR-325 `broker-session-files.ts:35` truncation question).
   - **Battery 2 — `BROKER_LIVE_PROMPT_ADDENDUM` bullet matrix + `kb-sync` held line (`CPO P6 + P2`):** Inside the same real SDK bwrap sandbox (`sdk-sandbox-driver.mts`), assemble `systemPrompt` using the exact production ordering from `cc-dispatcher.ts:4414-4422` including a renderable `buildKbSyncHeldAgentLine(...)` BEFORE `BROKER_LIVE_PROMPT_ADDENDUM`. Assert prompt order (`indexOf(heldLine) < indexOf(BROKER_LIVE_PROMPT_ADDENDUM)`), then exercise every bullet inside the real sandbox:
     - Read operations (`git fetch`, `git ls-remote`, `gh api repos/owner/repo/...`) succeed without approval; record whether `GIT_HTTP_PROXY_AUTHMETHOD` is needed for sandboxed `git` (closing `session-rows.ts:533`).
     - `git push origin <branch>` without `github_push_branch` is held/refused with the exact `pending-approval` guidance text, and succeeds on retry after approval mint.
     - GraphQL command (`gh pr view` / `gh pr list`) returns the expected `403` refusal.
     - Off-allowlist / other-repo command returns refusal (`403` / blocked host).
     - Certificate-error behavior (untrusted leaf / revoked CA) fails closed without credential leak.
   - **Battery 3 — Redirect hosts & `npm` registry reachability (`CPO P1` / Phase 6 fork 3):** Inside the real `brokerLive` sandbox, probe `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `productionresultssa0.blob.core.windows.net`, and `registry.npmjs.org`, recording exact `SandboxNetworkAccess` `canUseTool` verdict + forwarder/injector status (establishing the empirical pre-PR-3e baseline: all 4 currently denied under 4-host `brokerLiveHosts` before PR-3e widens `allowedDomains`).
   - **Battery 4 — Container `memory.peak` under live `<= 4` concurrent chain cap (`item 8b`, `CTO-11`):**
     - In `session-rows.ts`: spawn 4 concurrent live chains simultaneously (reaching `MAX_CONCURRENT_EGRESS_CHAINS = 4`), assert a 5th concurrent spawn refuses with `stage: "spawn-failed"` (`step: "chain-cap"`), drive requests across all 4 chains, and record sum of per-process `VmHWM` across all 4 chains before clean disposal.
     - In `.github/workflows/egress-chain-measure.yml` inside existing `runner-build` job (preserving `5` declared jobs in `scripts/pr-fanout-ledger.txt`): run `docker run --rm --memory 4096m --ulimit core=0 -v "$PWD/apps/web-platform/test/infra/egress-chain/memory-peak-container.mjs:/tmp/memory-peak-container.mjs:ro" --entrypoint node egress-chain-measure:runner /tmp/memory-peak-container.mjs` to spawn 4 concurrent chains using the image's baked `/app/bin/egress-injector`, `/app/infra/egress-hook.mjs`, and `/app/infra/egress-forwarder.mjs`, verify 5th refusal, drive traffic, read `/sys/fs/cgroup/memory.peak` fail-closed, assert `< 4096 MiB`, and print bytes/MiB + headroom vs 1024 MiB R16 4-chain share into `$GITHUB_STEP_SUMMARY`.
2. **Full Spike Retirement & Decoupling (`CTO-12`):**
   - Delete `.github/workflows/egress-injector-spike.yml`, `apps/web-platform/test/infra/egress-injector-spike/` (all 20 files), `apps/web-platform/test/egress-injector-policy.test.ts`, and `apps/web-platform/test/egress-injector-router.test.ts`.
   - Decouple `inject-hosts-consistency.test.ts` (and update `inject-hosts.ts:3-5`), `types.test.ts`, `iron-proxy-image-pin.test.ts` (Guards 3 & 4 — replacing Guard 4's `SPIKE_SIDECAR` disk read with pinned historical digest `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff` citing `knowledge-base/project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md`), and `iron-proxy-image.provenance.md:39`.
   - Clean all 7 ledger/lint/baseline files (`pr-fanout-ledger.txt`, `test-relevance-paths.sh`, `lint-orphan-consumed-workflows.txt`, `lint-supabase-deprecated-endpoints.sh`, `lint-orphan-test-suites.sh`, `fixture-env-adoption.test.sh`, `fixture-relative-assert.baseline.txt`).
   - Run `git grep -l 'egress-injector-spike\|egress-injector-policy\|egress-injector-router\|injector-spike-docker' -- ':!knowledge-base/'` and confirm **zero** non-comment/non-archive hits remain.

#### Phase 4 — Verification & Gate Matrix

- Run all unit, contract, parity, and lint suites locally before pushing:
  - `python3 -I apps/web-platform/infra/lib/docker-run-tuple.py check` (expects `docker-run-tuple:ok tuples=3 posture=78e61dbd9b8a`)
  - `bash apps/web-platform/infra/docker-run-tuple.test.sh`
  - `bash apps/web-platform/infra/ci-deploy-broker-probes.test.sh`
  - `cd apps/web-platform && bunx vitest run test/docker-run-tuple-posture.test.ts test/credential-broker/inject-hosts-consistency.test.ts test/credential-broker/inject-host-census.test.ts test/credential-broker/dark-boundary.test.ts test/egress-adapters/iron-proxy/types.test.ts test/infra/iron-proxy-image-pin.test.ts test/server/inngest/function-registry-count.test.ts test/server/inngest/sentry-monitor-iac-parity.test.ts test/server/inngest/sentry-cron-monitor-routing-parity.test.ts`
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/terraform-target-parity.test.ts`
  - `bash plugins/soleur/test/scheduled-egress-injector-watch.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash plugins/soleur/test/fixture-env-adoption.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/lint-supabase-deprecated-endpoints.sh`
  - `terraform fmt -check` and `terraform validate` in `apps/web-platform/infra` and `apps/web-platform/infra/sentry`
- After push to PR `#14308`, wait for green CI including `.github/workflows/egress-chain-measure.yml` (all 5 jobs green, citing the measured `D-trust`, `BROKER_LIVE_PROMPT_ADDENDUM`, redirect/npm, and container `memory.peak` results in the PR body).

---

## Infrastructure (IaC)

- **Terraform roots touched:**
  1. `apps/web-platform/infra/fr-s2-probe-environment.tf` — adds `github_repository_environment.fr_s2_probe` (`reviewers { users = [54279] }`, custom branch policy) and `github_repository_environment_deployment_policy.fr_s2_probe_main` (`branch_pattern = "main"`, `prevent_destroy = true`). Applied automatically on merge to `main` via `.github/workflows/apply-web-platform-infra.yml` using explicit `-target=` pins (`hr-all-infrastructure-provisioning-servers`).
  2. `apps/web-platform/infra/sentry/cron-monitors.tf` + `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` — adds `sentry_cron_monitor.scheduled_egress_injector_watch` (unrouted in `local.cron_monitor_alert_unrouted` in PR 1 per `#8630`). Applied automatically on merge to `main` via `.github/workflows/apply-sentry-infra.yml`.
- **Cloud-init / host deploy changes:** `apps/web-platform/infra/cloud-init.yml` adds `--ulimit core=0 \` to `first-boot` (zero `ForceNew` via `ignore_changes = [user_data]`; fits inside `WEB_GZIP_BUDGET = 25_700`). Running hosts receive `--ulimit core=0` on the next `web-platform-release.yml` -> `ci-deploy.sh` rollout; fresh hosts receive it from `cloud-init.yml`.
- **Host fan-out:** `fr_s2_probe` (GitHub API resource) and `scheduled_egress_injector_watch` (Sentry SaaS resource) have zero host fan-out. `ci-deploy.sh` runs on every web-platform host during normal release rollout.
- **Drift safeguards:** Both new Terraform resources are guarded by `terraform-target-parity.test.ts` (`REVIEWERS_RATCHET`, `prevent_destroy`, `-target=` parity), `sentry-monitor-iac-parity.test.ts`, `sentry-cron-monitor-routing-parity.test.ts`, and `scheduled-terraform-drift.yml`.
- **Auth posture:** Zero PATs (`hr-github-app-auth-not-pat`); `apply-web-platform-infra.yml` uses the existing GitHub App installation token (`app_auth`), and `scheduled-egress-injector-watch.yml` uses only the scoped job `GITHUB_TOKEN` (`contents: read`, `packages: read`).
- **Vendor tier check:** Zero new vendors or paid tiers; GitHub Environments and Sentry cron monitors are already provisioned in existing Terraform roots (Sentry monitor count `30 -> 31`, well inside existing plan quota).

---

## Architecture Decision (ADR/C4)

- **ADR alignment:** Implements ADR-325 (Credential Broker per-session egress chain & `broker-session-files` CA trust verification), ADR-241 / ADR-311 (dark-launch safety and Gate A-4 legal isolation), ADR-033 (explicit documented override header for GHA scheduled workflow requiring Grype + GHCR `packages: read`), and ADR-031 (`#8630` Sentry cron-monitor IaC two-PR routing rule). No new ADR is needed because no new architectural boundary or storage layer is introduced.
- **C4 completeness enumeration (all 3 `.c4` files checked under `knowledge-base/engineering/architecture/diagrams/`):**
  - `spec.c4`: No new element kinds or relationship kinds needed (existing `github -> sentry` heartbeat edge kind covers the new monitor).
  - `model.c4`: Update the 4 count-parity labels (`C1: 21 -> 22`, `C2: 15 -> 16`, `C4: 30 -> 31`, `C5: 16 -> 17`) for adding 1 `schedule:`-fired `actions/sentry-heartbeat` workflow and 1 `sentry_cron_monitor`, then regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and verify `bash plugins/soleur/test/c4-count-parity.test.sh` passes 13/13.
  - `views.c4`: No view filter changes required (existing deployment/observability views render `model.c4`'s updated `github -> sentry` relationship directly).

---

## User-Brand Impact

- **Brand survival threshold:** `single-user incident` (carried forward from archived brainstorm `20261216-175850`).
- **User-facing risk if unhardened:** A single unhandled crash with core dumps enabled could write an active GitHub installation token to disk (`PR-3d2`); a silently flipped public GHCR package or unpatched critical CVE in the baked injector binary could expose private mirror artifacts or allow token exfiltration (`PR-3d3b Part 1`); unmeasured CA truncation, sandbox prompt overrides, or OOM under 4 concurrent chains could cause silent agent failures or cross-session memory exhaustion once flipped on (`PR-3d3a`).
- **Dark-launch safety invariant:** `FLAG_CREDENTIAL_BROKER=0` across `dev` and `prd` throughout PR 1; all new deploy probes are non-blocking (`wg-dark-launch-deploy-gates`); zero changes to legal disclosures (`docs/legal/**`, `TC_VERSION`, `web-egress-disclosure.ts`).
- **Public-repo exposure control:** CVE scan output in `.github/workflows/scheduled-egress-injector-watch.yml` logs severity counts only, never CVE IDs, package names, or versions, so public GHA logs never publish an exploitation target list.

---

## Observability

```yaml
liveness_signal:
  - "ci-deploy.sh post-swap probe emits `core_dump_posture_probe status=ok core_limit_soft=0 core_limit_hard=0 core_pattern_piped=<true|false>` and pre-canary probe emits `broker_mirror_env_check status=ok ...` to the deploy log / journald (layer: deploy-pipeline / web-platform host journald)"
  - "scheduled-egress-injector-watch.yml sends daily `ok` check-in to Sentry cron monitor `scheduled-egress-injector-watch` via `.github/actions/sentry-heartbeat` on `github.event_name == 'schedule'` (layer: CI / Sentry Cron Monitors)"
  - "egress-chain-measure.yml uploads structured measurement summary (`D-trust`, `BROKER_LIVE_PROMPT_ADDENDUM`, redirect/npm reachability, 4-chain `VmHWM` + container `/sys/fs/cgroup/memory.peak`) in `$GITHUB_STEP_SUMMARY` on every PR touching egress-chain paths (layer: CI / GitHub Actions)"
error_reporting:
  - "scheduled-egress-injector-watch.yml checks in `error` to Sentry cron monitor `scheduled-egress-injector-watch` on non-zero exit (GHSA found, fixable critical/high CVE, GHCR package not private, or API/Grype error) and emits counts-only `::error::` annotations in GHA logs; routed to Sentry issue-owner email in PR 2 per #8630 (layer: CI -> Sentry Cron Monitors)"
  - "ci-deploy.sh emits `broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key` via `logger -t soleur-deploy -p user.err` and deploy log (layer: deploy-pipeline / syslog-journald; pairs with PR-3d1 runtime `sentry_alert.egress_chain_flag_unreadable` id=1624268 in Sentry)"
  - "ci-deploy.sh emits `core_dump_posture_probe status=warn ...` in deploy log if `Max core file size` != 0 or probe times out (layer: deploy-pipeline)"
failure_modes:
  - "docker-run-tuple.py posture drift (missing or non-zero `--ulimit core=0` on canary/prod/first-boot): caught pre-merge by `docker-run-tuple-posture.test.ts`, `docker-run-tuple.test.sh`, and `sandbox-masked-proc-docker.test.sh` (layer: CI unit/static tests)"
  - "GHCR package visibility flips from `private` on either `jikig-ai/iron-proxy` or `jikig-ai/soleur-web-platform`: caught within <=24h by `scheduled-egress-injector-watch.yml` Check 3 failing closed + Sentry cron monitor error check-in (layer: CI -> Sentry Cron Monitors)"
  - "Upstream `paradigmxyz/iron-proxy` GHSA or fixable critical/high CVE in pinned digest: caught within <=24h by `scheduled-egress-injector-watch.yml` Checks 1-2 failing closed with counts-only log + Sentry cron monitor error check-in (layer: CI -> Sentry Cron Monitors)"
  - "Silent workflow disablement or cron drop >22h (`checkin_margin_minutes = 1320`): caught by Sentry cron monitor missed check-in (layer: Sentry Cron Monitors)"
  - "Container `memory.peak` exceeds 4096 MiB ceiling or 5th concurrent chain fails to refuse at `chain-cap`: caught pre-merge by `egress-chain-measure.yml` `runner-build` + `session-rows` jobs (layer: CI)"
logs:
  - "GitHub Actions run logs for `web-platform-release.yml` (`broker_mirror_env_check`, `core_dump_posture_probe`), `scheduled-egress-injector-watch.yml` (counts-only CVE summary + release/GHSA/visibility status), `egress-chain-measure.yml` (step summary + row verdicts), `apply-web-platform-infra.yml` (`fr_s2_probe` creation), and `apply-sentry-infra.yml` (`scheduled_egress_injector_watch` creation) (layer: GitHub Actions)"
discoverability_test:
  command: "python3 -I apps/web-platform/infra/lib/docker-run-tuple.py check"
  expected_output: "docker-run-tuple:ok tuples=3 posture=78e61dbd9b8a"
```

Note on `hr-no-ssh-fallback-in-runbooks` & `hr-observability-layer-citation`: Every post-deploy signal is inspectable without SSH via GitHub Actions logs (`gh run view`), Sentry Cron Monitors / Alert `#1624268`, and Terraform state/apply runs (`apply-web-platform-infra.yml`, `apply-sentry-infra.yml`).

---

## Encryption Posture

Triggered by edits to `apps/web-platform/infra/cloud-init.yml`, `apps/web-platform/infra/fr-s2-probe-environment.tf`, `apps/web-platform/infra/sentry/cron-monitors.tf`, and `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`:

| Surface / Connection / Store | Transport / At-Rest Mechanism | Cert / Key Verification | Secret / Data Exposure Boundary | `does_not_defend` |
|---|---|---|---|---|
| `scheduled-egress-injector-watch.yml` -> GitHub API (`api.github.com`) & GHCR (`ghcr.io`) | HTTPS TLS 1.2+ via `scripts/lib/bearer-curl.sh` (`--proto =https --tlsv1.2`) and `docker/login-action` + Grype registry pull | `cert_verification: on` (system CA bundle, no `-k`/`--insecure`); `GITHUB_TOKEN` passed via `curl -K -` stdin config (never argv) | Read-only `contents: read` + `packages: read` token; raw Grype JSON restricted to `0700` `$RUNNER_TEMP` scratch dir deleted on exit; stdout logs counts-only | Does not defend against compromise of GitHub Actions runner host memory or upstream Anchore Grype vulnerability DB poisoning (mitigated separately by SHA256-pinned Grype binary + DB canary check). |
| `scheduled-egress-injector-watch.yml` -> Sentry Cron Check-In (`ingest.de.sentry.io`) | HTTPS TLS 1.2+ via `.github/actions/sentry-heartbeat` (`SENTRY_DSN` secret) | `cert_verification: on` | Monitor check-in metadata only (`ok`/`error`, monitor slug, duration); zero repo code, CVE IDs, or credentials transmitted | Does not defend against Sentry SaaS outage delaying missed-check-in pages (GHA run failure notifications remain secondary). |
| `apps/web-platform/infra/fr-s2-probe-environment.tf` & `infra/sentry/*.tf` -> Terraform State (Cloudflare R2) & GitHub / Sentry APIs | HTTPS TLS 1.2+ (R2 S3-compatible backend, SSE-S3 at rest); GitHub App short-lived token (`apply-web-platform-infra.yml`) & Sentry token (`apply-sentry-infra.yml`) | `cert_verification: on`; state carries environment IDs and reviewer numeric user ID `54279` (no secrets) | Zero PATs (`hr-github-app-auth-not-pat`); `fr_s2_probe` reviewer ID is public GitHub user ID | Does not defend against compromise of `infra-privileged` / `web-platform-infra-apply` GitHub App credentials or R2 state bucket credentials. |
| `apps/web-platform/infra/cloud-init.yml` & `ci-deploy.sh` (`--ulimit core=0`) | Kernel process resource limit (`RLIMIT_CORE = 0`) enforced by Docker daemon on `canary`, `prod`, and `first-boot` containers | Verified statically by `docker-run-tuple.py` (`posture=78e61dbd9b8a`) and dynamically post-swap via `/proc/1/limits` + `/proc/sys/kernel/core_pattern` probe | Prevents crash-time core files from persisting container memory (GitHub installation tokens, session CA keys) onto container/host filesystem | Does not defend against root-level host memory inspection (`/proc/<pid>/mem`, `ptrace` by host root) or a piped host `core_pattern` (`|...`) if a privileged crash handler ignores`RLIMIT_CORE=0` (which is why `core_dump_posture_probe` explicitly inspects and logs `core_pattern_piped=true|false`). |
| `egress-chain-measure.yml` `D-trust` test stub TLS (`127.0.0.1`) | Loopback TLS 1.2+ signed by ephemeral per-run test root CA bundled into `prepareBrokerSessionFiles` CA file | `cert_verification: on` (explicitly tests fail-closed rejection when CA bundle is truncated mid-session) | Ephemeral CI-only test keys and decoy tokens on `ubuntu-24.04` runner; zero production secrets | Does not defend against real upstream TLS MITM outside CI; measures client CA-bundle caching semantics only. |

---

## Task Design

Triggered by creating a new scheduled workflow (`.github/workflows/scheduled-egress-injector-watch.yml`):

```yaml
tasks:
  - name: "scheduled-egress-injector-watch"
    trigger: "GitHub Actions schedule (`17 6 * * *`, daily 06:17 UTC) + manual `workflow_dispatch` (ADR-033 override: requires SHA256-pinned Grype binary + GHCR `packages: read` token unavailable in Inngest)"
    timeout: "15m job timeout (`timeout-minutes: 15`), per-HTTP call bounded by `bearer-curl.sh` `--connect-timeout 10 --max-time 30`, Grype invocation bounded by `timeout 300`"
    retries: "None automatic at workflow level (daily schedule retries naturally on next tick; transient single-call HTTP errors retried inside `bearer-curl.sh` with bounded backoff <= 3 attempts)"
    dedupe: "Stateless read-only check writing zero GitHub issues/PRs/DB rows; workflow concurrency group `scheduled-egress-injector-watch` (`cancel-in-progress: false`) serializes overlapping manual/scheduled runs, and semantic deduplication of alert noise is enforced by Sentry cron monitor `scheduled-egress-injector-watch` (1 check-in per scheduled run via `if: always() && github.event_name == 'schedule'`, deduplicated into a single open Sentry issue per outage window until `recovery_threshold = 1`)"
    failure_behavior: "Fail-closed on any unreadable API response, GHSA affecting pinned version, fixable critical/high CVE, non-private GHCR package visibility on either `jikig-ai/iron-proxy` or `jikig-ai/soleur-web-platform`, or Grype error: exits 1 with counts-only `::error::` annotation and sends terminal `error` check-in to Sentry cron monitor `scheduled-egress-injector-watch` (routed to Sentry issue-owner email in PR 2 per #8630)"
    observability: "Daily `ok`/`error` check-ins to Sentry cron monitor `scheduled-egress-injector-watch` (`checkin_margin_minutes = 1320`, `failure_issue_threshold = 1`); counts-only status summary in GHA run log (`upstream_release_status`, `ghsa_open_count`, `cve_counts`, `ghcr_visibility_iron_proxy`, `ghcr_visibility_web_platform`)"
```

---

## Guard Contract

### Guard 1 — `docker-run-tuple.py` `--ulimit core=0` enforcement across all 3 app-container tuples

**Property.** Every app-container `docker run` invocation (`canary` and `prod` in `apps/web-platform/infra/ci-deploy.sh`, and `first-boot` in `apps/web-platform/infra/cloud-init.yml`) carries exactly one `--ulimit core=0` option with no shell variable expansion, reflected identically in `docker-run-tuple.py` posture digest (`78e61dbd9b8a`) and mapped without error by `sandbox-masked-proc-docker.test.sh`.

**Assembly.** `apps/web-platform/infra/lib/docker-run-tuple.py` parses every `docker run` site across `apps/web-platform/infra/ci-deploy.sh` and `apps/web-platform/infra/cloud-init.yml` (`tuples=3`), enforces `ULIMIT_CORE = "core=0"` in `check_options` (`VALUE_OPTS`, `_SCALARS`) and `check_projection` (`projection_of`), and exports `--ulimit core=0` via `posture --tuple prod`. Pinned by `apps/web-platform/infra/docker-run-tuple.test.sh` (with H1 arm-stubbing and exact `MIN_ROWS` anti-vacuity floor), `apps/web-platform/test/docker-run-tuple-posture.test.ts`, and `apps/web-platform/infra/sandbox-masked-proc-docker.test.sh` (`POSTURE_RAW` mapping loop).

**Mutation matrix.**

| # | Mutant | Expected Verdict | Armed By |
|---|---|---|---|
| 1 | Remove `--ulimit core=0` from `prod` tuple in `ci-deploy.sh` | RED (`POSTURE_DRIFT` / `MISSING_OPTION`) | `docker-run-tuple.test.sh` (`projection` + `classify` rows) |
| 2 | Second-member check: remove `--ulimit core=0` from `first-boot` in `cloud-init.yml` while `canary` and `prod` stay compliant | RED (`POSTURE_DRIFT` / `MISSING_OPTION`) | `docker-run-tuple.test.sh` (`first-boot` mutation row) |
| 3 | Replace `--ulimit core=0` with `--ulimit core=unlimited` or `--ulimit "$ULIMIT"` in `canary` tuple | RED (`POSTURE_VALUE` / `UNPARSEABLE_OPTION`) | `docker-run-tuple.test.sh` (`classify` mutation rows) |
| 4 | Dispatch / arm-vacuity control (H1): stub `check_projection` or `check_options` to return `[]` | RED (`NOT KILLED` on stubbed helper confirms real arm catches rows) | `docker-run-tuple.test.sh` H1 stub harness + exact `MIN_ROWS` floor |
| 5 | Must-PASS non-canonical control: reorder `--ulimit core=0` before `--tmpfs` on `canary` tuple | PASS (`docker-run-tuple:ok tuples=3 posture=78e61dbd9b8a`) | `docker-run-tuple.test.sh` must-PASS row |

### Guard 2 — `iron-proxy-image-pin.test.ts` Guards 3 & 4 post-spike-retirement and watcher admission

**Property.** No tracked file outside the exact reviewed allowlist names `iron-proxy`, the pinned mirror digest, or the baked binary sha256; Guard 3's `PRODUCTION` exemption admits only `.github/workflows/scheduled-egress-injector-watch.yml` (beside `iron-proxy-image-mirror.yml` and `PRODUCTION_REFERENCES`) with zero Sentry IaC files admitted and zero stale allowlist entries; and Guard 4 pins the production digest to the retired spike's historical measured digest literal without reading any deleted file from disk.

**Assembly.** `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` runs `git grep -lIiE "iron[^a-z0-9]{0,3}proxy|${hex}|${binarySha()}"` over the entire tracked repository tree (`REPO_ROOT`), checks every hit against `ALLOWED_FILES`, `IRON_PROXY_ADAPTER_FILES`, and `ALLOWED_PREFIXES` (rejecting both unreviewed hits and stale entries at line 2069), checks every allowlisted path against `PRODUCTION` (line 1980), enforces Guard 5 digest/binary-sha256 exclusivity across `PRODUCTION` (lines 1991–2000), and verifies Guard 4 against the pinned historical digest literal citing `knowledge-base/project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md`.

**Mutation matrix.**

| # | Mutant | Expected Verdict | Armed By |
|---|---|---|---|
| 1 | Add an `iron-proxy` comment to `apps/web-platform/infra/sentry/cron-monitors.tf` | RED (unreviewed hit in `git grep` + `PRODUCTION` gate rejects `apps/web-platform/infra/sentry/`) | `iron-proxy-image-pin.test.ts` Guard 3 (`unreviewed` + `PRODUCTION` assertions) |
| 2 | Second-member check: embed the pin digest hex directly inside `.github/workflows/scheduled-egress-injector-watch.yml` | RED (Guard 5 `prod(hex)` returns workflow beside `fetch-iron-proxy-binary.sh`) | `iron-proxy-image-pin.test.ts` Guard 5 (line 1998) |
| 3 | Leave stale `"apps/web-platform/test/credential-broker/inject-hosts-consistency.test.ts"` in `ALLOWED_FILES` after decoupling spike imports | RED (`stale allowlist entries` non-empty) | `iron-proxy-image-pin.test.ts` Guard 3 (line 2069) |
| 4 | Dispatch / vacuity control: change `iron-proxy-image.provenance.md` digest without updating Guard 4's pinned historical digest literal | RED (Guard 4 `expect(pin.digest).toBe(HISTORICAL_SPIKE_DIGEST)`) | `iron-proxy-image-pin.test.ts` Guard 4 |

### Guard 3 — `terraform-target-parity.test.ts` FR-S2 Environment `REVIEWERS_RATCHET` & `-target=` Parity

**Property.** `github_repository_environment.fr_s2_probe` and `github_repository_environment_deployment_policy.fr_s2_probe_main` carry `reviewers { users = [54279] }`, custom `main`-only branch policy, `prevent_destroy = true`, explicit `-target=` pins in `.github/workflows/apply-web-platform-infra.yml`, and zero PR-1 workflow `environment: fr-s2-probe` references.

**Assembly.** `plugins/soleur/test/terraform-target-parity.test.ts` statically parses `apps/web-platform/infra/*.tf` (`fr-s2-probe-environment.tf`), `.github/workflows/apply-web-platform-infra.yml` `-target=` arguments, and `REVIEWERS_RATCHET` entries, with exact `TEST_FLOOR` anti-vacuity check matching `grep -cE '^\s*test\('`.

**Mutation matrix.**

| # | Mutant | Expected Verdict | Armed By |
|---|---|---|---|
| 1 | Remove `reviewers { users = [54279] }` from `apps/web-platform/infra/fr-s2-probe-environment.tf` | RED (`REVIEWERS_RATCHET` failure) | `terraform-target-parity.test.ts` `REVIEWERS_RATCHET` test |
| 2 | Second-member check: omit `-target=github_repository_environment_deployment_policy.fr_s2_probe_main` from `apply-web-platform-infra.yml` while keeping `fr_s2_probe` | RED (untargeted Terraform resource failure) | `terraform-target-parity.test.ts` `-target=` parity sweep |
| 3 | Remove `prevent_destroy = true` or widen `branch_pattern` from `"main"` in `fr-s2-probe-environment.tf` | RED (policy/lifecycle assertion failure) | `terraform-target-parity.test.ts` FR-S2 policy pin |
| 4 | Dispatch / vacuity control: delete a `test(...)` block without updating `TEST_FLOOR` | RED (`TEST_FLOOR` count mismatch) | `terraform-target-parity.test.ts` `TEST_FLOOR` gate |

### Guard 4 — `scheduled-egress-injector-watch.test.sh` Read-Only, Counts-Only & Fail-Closed Contract

**Property.** `.github/workflows/scheduled-egress-injector-watch.yml` holds strictly read-only permissions (`contents: read`, `packages: read`, zero `id-token`, zero `issues: write`), pins Grype identically to `image-cve-scan.yml`, emits counts-only CVE output (never leaking CVE IDs/packages), fails closed on any non-private visibility for BOTH `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform` or any open GHSA/fixable critical-high CVE, and sends Sentry heartbeats strictly on `github.event_name == 'schedule'`.

**Assembly.** `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` inspects `.github/workflows/scheduled-egress-injector-watch.yml` (YAML AST via `python3`) against `.github/workflows/image-cve-scan.yml` and executes `scripts/egress-injector-watch.sh` against stubbed `curl`/`grype` fixtures in a `mktemp -d` harness. Paired with `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh` for Sentry/C4 parity.

**Mutation matrix.**

| # | Mutant | Expected Verdict | Armed By |
|---|---|---|---|
| 1 | Add `issues: write` or `id-token: write` to `.github/workflows/scheduled-egress-injector-watch.yml` | RED (permissions closed-set check fails) | `scheduled-egress-injector-watch.test.sh` YAML permissions test |
| 2 | Second-member check: stub `jikig-ai/iron-proxy` as `private` and `jikig-ai/soleur-web-platform` as `public` | RED (script exits non-zero with visibility error) | `scheduled-egress-injector-watch.test.sh` dual-package visibility fixture |
| 3 | Plant a planted sentinel advisory ID + `planted-secret-pkg` in stubbed Grype JSON with 1 fixable High vulnerability | RED exit 1 from script AND test asserts neither the planted sentinel advisory ID nor `planted-secret-pkg` appears in stdout/stderr | `scheduled-egress-injector-watch.test.sh` counts-only redaction test |
| 4 | Must-PASS control: both packages `private`, 0 GHSAs, 0 fixable Critical/High CVEs (1 Low CVE present) | PASS (exit 0, counts-only summary emitted, 0 leaked CVE IDs) | `scheduled-egress-injector-watch.test.sh` clean fixture |

### Guard 5 — `ci-deploy-broker-probes.test.sh` Non-Blocking & Redaction Contract

**Property.** `broker_mirror_env_check` and `core_dump_posture_probe` in `apps/web-platform/infra/ci-deploy.sh` never exit non-zero to abort a deploy (`wg-dark-launch-deploy-gates`), never print `$ENV_FILE` secret values, correctly apply docker `--env-file` last-entry-wins semantics, and emit closed-grammar diagnostics for misconfigured mirror-1 env, non-zero `Max core file size`, and piped `/proc/sys/kernel/core_pattern`.

**Assembly.** `apps/web-platform/infra/ci-deploy-broker-probes.test.sh` (auto-discovered by `apps/web-platform/infra/run-registered-suites.sh`) extracts both functions directly from `apps/web-platform/infra/ci-deploy.sh` (plus verifies their `|| true` call-site placement after `host_key_next_check` and beside `pqc_runtime_probe`) and runs them against isolated temp fixtures and stubbed `docker`/`logger`.

**Mutation matrix.**

| # | Mutant | Expected Verdict | Armed By |
|---|---|---|---|
| 1 | Fixture `$ENV_FILE` has `FLAG_CREDENTIAL_BROKER=1` and empty `FLAGSMITH_ENVIRONMENT_KEY=` with a planted unrelated secret `DOPPLER_SECRET=super-secret-value-999` | PASS exit 0, emits `status=misconfigured reason=missing_flagsmith_key`, and asserts `super-secret-value-999` is absent from stdout/stderr | `ci-deploy-broker-probes.test.sh` misconfigured + redaction row |
| 2 | Second-member check: stub `docker exec` returns `Max core file size 1048576 unlimited bytes` and `/proc/sys/kernel/core_pattern` starts with `\|/usr/share/apport/apport` | PASS exit 0, emits `status=warn core_limit_soft=1048576 core_limit_hard=unlimited core_pattern_piped=true` without raw `/usr/share/apport/apport` text | `ci-deploy-broker-probes.test.sh` core-dump warn row |
| 3 | Harness / dispatch check: remove `\|\| true` at either call site in `ci-deploy.sh` (tested via copied script fixture) | RED (call-site non-blocking guard fails) | `ci-deploy-broker-probes.test.sh` call-site placement & `\|\| true` check |
| 4 | Must-PASS control: `$ENV_FILE` has `FLAG_CREDENTIAL_BROKER=0` (and override case `FLAG_CREDENTIAL_BROKER=1` followed by `FLAG_CREDENTIAL_BROKER=0`), `Max core file size 0 0 bytes`, `core_pattern=core` | PASS exit 0, emits `status=ok` for both probes | `ci-deploy-broker-probes.test.sh` clean + last-entry-wins rows |

---

## Scope Check

### Ask Mapping

| User / Operator Ask Item | Plan Section / Phase | Covered? |
|---|---|---|
| PR-3d2: `--ulimit core=0` on `canary`/`prod` (`ci-deploy.sh`) + `first-boot` (`cloud-init.yml`) per `CTO-5` | Phase 1 (steps 1–2), Guard 1 | Yes |
| PR-3d2: `docker-run-tuple.py` + dual `EXPECTED_POSTURE` pins (`docker-run-tuple-posture.test.ts` & `docker-run-tuple.test.sh`) | Phase 1 (step 2), Guard 1 | Yes |
| PR-3d2: non-blocking post-swap `Max core file size` + `/proc/sys/kernel/core_pattern` probe | Phase 1 (step 3), Guard 5 | Yes |
| PR-3d2: `CTO-2` `P6-a` limb 2 non-blocking `$ENV_FILE` check (`FLAG_CREDENTIAL_BROKER=1` with empty `FLAGSMITH_ENVIRONMENT_KEY`) | Phase 1 (step 3), Guard 5 | Yes |
| PR-3d3a: `D-trust` CLI model call under `brokerLive` env + mid-session CA bundle truncation | Phase 3 (Battery 1) | Yes |
| PR-3d3a: every `BROKER_LIVE_PROMPT_ADDENDUM` bullet inside real SDK sandbox incl. `git push` without `github_push_branch` + renderable `kb-sync` held line (`CPO P6 + P2`) | Phase 3 (Battery 2) | Yes |
| PR-3d3a: release-asset, Actions-log redirect hosts, and `npm` registry reachability (`CPO P1` / Phase 6 fork 3) | Phase 3 (Battery 3) | Yes |
| PR-3d3a: container `memory.peak` under live `<= 4` concurrent chain cap (`item 8b`) | Phase 3 (Battery 4, `CTO-11`) | Yes |
| PR-3d3a: full retirement of `egress-injector-spike.yml`, `apps/web-platform/test/infra/egress-injector-spike/`, `egress-injector-policy.test.ts`, `egress-injector-router.test.ts`, decoupling `inject-hosts-consistency.test.ts`, `types.test.ts`, `iron-proxy-image-pin.test.ts` Guards 3–4, and all ledger/lint/baseline files | Phase 3 (step 2), Guard 2 (`CTO-12`) | Yes |
| PR-3d3b Part 1: separate read-only Obligations 9 & 11 scheduled workflow (`contents: read`, `packages: read`, no `id-token`, `iron-proxy-image-mirror.yml` Guard 2 untouched) checking upstream releases/GHSAs, pinned image CVEs, and GHCR `private` visibility on BOTH `iron-proxy` and `soleur-web-platform`, admitted by exact path in Guard 3 | Phase 2 (step 1), Guards 2 & 4 (`CTO-10`) | Yes |
| PR-3d3b Part 1: unrouted `sentry_cron_monitor` in `local.cron_monitor_alert_unrouted` per `#8630` + full five-ledger/C4 parity | Phase 2 (step 2) | Yes |
| PR-3d3b Part 1: FR-S2 Terraform `github_repository_environment` (`reviewers { users = [54279] }`) + `-target=` in `apply-web-platform-infra.yml` + `REVIEWERS_RATCHET` in `terraform-target-parity.test.ts` | Phase 2 (step 3), Guard 3 | Yes |
| Out of scope stays in PR 2: FR-S2 `workflow_dispatch` probe referencing `environment:` + routing `sentry_cron_monitor` | Cut List, Proposed Solution | Yes |

### Plan-Item Provenance

| Plan Item | Source | Justification |
|---|---|---|
| `apps/web-platform/infra/sandbox-masked-proc-docker.test.sh` `--ulimit core=0` mapping | Mechanical CI dependency discovered during inspection (line 161 fails closed on unmapped `posture` flags) | Required so Phase 1's `docker-run-tuple.py posture` update does not break existing masked-`/proc` regression suite |
| `apps/web-platform/infra/sentry/README.md`, `function-registry-count.test.ts`, `sentry-monitor-iac-parity.test.ts`, `model.c4`, `model.likec4.json` | Five-ledger Sentry cron monitor parity contract (`apps/web-platform/infra/sentry/README.md:375-382` + `c4-count-parity.test.sh`) | Required so adding `sentry_cron_monitor.scheduled_egress_injector_watch` passes all pre-merge and post-merge parity gates |
| `apps/web-platform/server/credential-broker/inject-hosts.ts:3-5` & `apps/web-platform/infra/iron-proxy-image.provenance.md:39` comment/pointer updates | Spike-retirement census (`git grep` hit cleanup, `CTO-12`) | Removes dangling pointers to deleted `apps/web-platform/test/infra/egress-injector-spike/` files |
| `apps/web-platform/infra/ci-deploy-broker-probes.test.sh` & `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` | Repo test-contract standard (`cq-write-failing-tests-before`, Guard Contracts 4 & 5) | Verifies new deploy probes and scheduled security watcher via mutation/redaction batteries |

### Split Assessment

- **Consolidated PR 1 (`PR-3d2` + `PR-3d3a` + `PR-3d3b Part 1`) vs further splitting:** The archived brainstorm (`20261216-175850`) originally proposed a 4+1 split (`PR-3d1`, `PR-3d2`, `PR-3d3b`, `PR-3d3a` -> `PR-3e`). After PR-3d1 (`#14262`) landed cleanly, scope override `OP-1` consolidated `PR-3d2` + `PR-3d3a` + `PR-3d3b Part 1` into PR 1 (`#14308`) because: (a) all three share dark posture (`FLAG_CREDENTIAL_BROKER=0`) and zero legal/DPIA triggers, (b) consolidating removes two redundant merge-queue/release cycles while preserving the hard two-PR ordering boundary for PR 2 (which requires `fr-s2-probe` and `scheduled_egress_injector_watch` to be provisioned on `main` by `.github/workflows/apply-web-platform-infra.yml` and `.github/workflows/apply-sentry-infra.yml`), and (c) the three workstreams have disjoint file sets except `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` Guard 3 (which benefits from one coherent update retiring spike entries and admitting the new watcher simultaneously).

---

## Operator Holds

- Hold: Operator-authorizes: merging PR 1 (`#14308`) — merging triggers `.github/workflows/apply-web-platform-infra.yml` (creates `fr-s2-probe` GitHub Environment), `.github/workflows/apply-sentry-infra.yml` (creates unrouted `sentry_cron_monitor.scheduled_egress_injector_watch`), and `.github/workflows/web-platform-release.yml` (deploys dark app container with `--ulimit core=0` and non-blocking deploy probes), and modifies `.github/workflows/**` (`UNTRUSTED-CI`).

---

## Acceptance Criteria

- [ ] **AC-1 (`PR-3d2` tuple posture):** `canary` and `prod` in `apps/web-platform/infra/ci-deploy.sh` and `first-boot` in `apps/web-platform/infra/cloud-init.yml` all carry `--ulimit core=0`; `python3 -I apps/web-platform/infra/lib/docker-run-tuple.py check` outputs `docker-run-tuple:ok tuples=3 posture=78e61dbd9b8a`; `docker-run-tuple-posture.test.ts`, `docker-run-tuple.test.sh` (with exact bumped `MIN_ROWS`), `sandbox-masked-proc-docker.test.sh` static mapping, and `cloud-init-user-data-size.test.ts` (101+ tests, under `WEB_GZIP_BUDGET = 25_700`) all pass.
- [ ] **AC-2 (`PR-3d2` deploy probes):** `broker_mirror_env_check` (`CTO-2` limb 2) and `core_dump_posture_probe` (`D2`) run non-blocking (`|| true`) in `ci-deploy.sh`, leak zero `$ENV_FILE` secrets or unbounded host strings, and pass `apps/web-platform/infra/ci-deploy-broker-probes.test.sh`.
- [ ] **AC-3 (`PR-3d3b Part 1` Obligations 9 & 11 watcher):** `.github/workflows/scheduled-egress-injector-watch.yml` is strictly read-only (`contents: read`, `packages: read`, zero `id-token`, zero `issues: write`), leaves `.github/workflows/iron-proxy-image-mirror.yml` completely untouched (Guard 2 intact), checks upstream `paradigmxyz/iron-proxy` releases/GHSAs, runs SHA256-pinned Grype counts-only scan on `ghcr.io/jikig-ai/iron-proxy@<pinned digest>`, verifies GHCR `private` visibility on BOTH `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform`, carries zero digest/binary-sha256 literals (Guard 5 intact), and passes `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`.
- [ ] **AC-4 (`PR-3d3b Part 1` Sentry cron monitor & C4 parity):** `sentry_cron_monitor.scheduled_egress_injector_watch` is declared in `cron-monitors.tf`, listed in `local.cron_monitor_alert_unrouted` (`cron-monitor-alerts.tf`), registered in `function-registry-count.test.ts` (`NON_INNGEST_MONITORS`) and `sentry-monitor-iac-parity.test.ts`, updated in `infra/sentry/README.md` (`30 -> 31`) and `model.c4` + `model.likec4.json` (`C1=22, C2=16, C4=31, C5=17`), with zero `iron-proxy` spelling in Sentry IaC files and all Sentry + C4 parity tests green.
- [ ] **AC-5 (`PR-3d3b Part 1` FR-S2 Terraform environment):** `apps/web-platform/infra/fr-s2-probe-environment.tf` declares `fr_s2_probe` (`reviewers { users = [54279] }`) and `fr_s2_probe_main` (`branch_pattern = "main"`, `prevent_destroy = true`), wired via `-target=` in `.github/workflows/apply-web-platform-infra.yml` and pinned in `terraform-target-parity.test.ts` (`REVIEWERS_RATCHET` + exact bumped `TEST_FLOOR`), with zero workflows referencing `environment: fr-s2-probe` in PR 1.
- [ ] **AC-6 (`PR-3d3a` CI measurements):** `.github/workflows/egress-chain-measure.yml` stays at 5 declared jobs (`pr-fanout-ledger.txt`), executes and passes on PR `#14308` recording empirical results for: (i) `D-trust` CLI TLS model call + mid-session CA bundle truncation, (ii) all `BROKER_LIVE_PROMPT_ADDENDUM` bullets inside the real SDK bwrap sandbox including `git push` approval round-trip and `kb-sync` held-line ordering, (iii) redirect hosts (`objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `productionresultssa0.blob.core.windows.net`) and `registry.npmjs.org` reachability, and (iv) 4-concurrent-chains `VmHWM` + 5th `chain-cap` refusal + container cgroup v2 `/sys/fs/cgroup/memory.peak` (`< 4096 MiB`) inside `runner-build`.
- [ ] **AC-7 (`PR-3d3a` full spike retirement):** `.github/workflows/egress-injector-spike.yml`, `apps/web-platform/test/infra/egress-injector-spike/`, `egress-injector-policy.test.ts`, and `egress-injector-router.test.ts` are deleted; `inject-hosts-consistency.test.ts`, `types.test.ts`, and `iron-proxy-image-pin.test.ts` Guards 3–4 are decoupled and green; all 7 ledger/lint/baseline/provenance files are cleaned; `git grep -l 'egress-injector-spike\|egress-injector-policy\|egress-injector-router\|injector-spike-docker' -- ':!knowledge-base/'` returns zero hits.
- [ ] **AC-8 (Dark & Legal invariants):** `FLAG_CREDENTIAL_BROKER=0` unchanged, zero Flagsmith/Doppler/PA-43 mutations, zero edits to `docs/legal/**`, `TC_VERSION`, or `web-egress-disclosure.ts`, PR body uses `Ref #11637` / `Ref #13946` (never `Closes`).

---

## Test Scenarios

- **`unit`:** `apps/web-platform/test/docker-run-tuple-posture.test.ts`, `apps/web-platform/infra/docker-run-tuple.test.sh` (tuple posture + `--ulimit core=0` mutations + H1 stubs), `apps/web-platform/infra/ci-deploy-broker-probes.test.sh` (`CTO-2` limb 2 + `D2` probe extraction & redaction), `apps/web-platform/test/credential-broker/inject-hosts-consistency.test.ts` (`CTO-12`), `apps/web-platform/test/egress-adapters/iron-proxy/types.test.ts`, `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` (Guard 4 fixtures + redaction).
- **`integration`:** `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (Guards 1–5 repo-wide scan + Guard 4 historical literal), `plugins/soleur/test/terraform-target-parity.test.ts` (`REVIEWERS_RATCHET` + `apply-web-platform-infra.yml` `-target=` parity), `plugins/soleur/test/cloud-init-user-data-size.test.ts` (gzip budget + hardening parity), `apps/web-platform/test/server/inngest/function-registry-count.test.ts`, `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts`, `apps/web-platform/test/server/inngest/sentry-cron-monitor-routing-parity.test.ts`, `plugins/soleur/test/c4-count-parity.test.sh`, `scripts/lint-orphan-test-suites.sh`, `scripts/lint-supabase-deprecated-endpoints.sh`, `plugins/soleur/test/fixture-env-adoption.test.sh`, `terraform validate` on both Terraform roots.
- **`e2e`:** `.github/workflows/egress-chain-measure.yml` on PR `#14308` head (all 5 jobs: `injector-key`, `runner-build` incl. container cgroup v2 `memory.peak` under 4 concurrent chains, `release-fetch-preflight`, `premise-probe`, `session-rows` incl. real SDK bwrap sandbox `D-trust` / `BROKER_LIVE_PROMPT_ADDENDUM` / `kb-sync` held line / redirect hosts + `npm` reachability).

---

## Domain Review

Carried forward from approved brainstorm `20261216-175850` (plus PR 1 CTO rulings `CTO-10`, `CTO-11`, `CTO-12`):

- **Engineering (CTO):** Approved (`CTO-2` limb 2, `CTO-5`, `CTO-10`, `CTO-11`, `CTO-12`); zero unresolved technical forks.
- **Legal (CLO):** Zero CLO re-screen required for PR 1 — zero DPIA `r1`–`r9` triggers, zero policy widening, dark posture (`FLAG_CREDENTIAL_BROKER=0`), Gate A-4 / ADR-311 Decision 6 untouched (`docs/legal/**`, `TC_VERSION`, `web-egress-disclosure.ts`), and Obligations 9 & 11 (CLO L3/L24) directly satisfied by `.github/workflows/scheduled-egress-injector-watch.yml`.
- **Product (CPO):** `CPO P6-a` limb 2 (`ci-deploy.sh` `$ENV_FILE` check), `CPO P6 + P2` (`BROKER_LIVE_PROMPT_ADDENDUM` + `kb-sync` held line real-sandbox verification), and `CPO P1` (redirect hosts + `npm` reachability baseline) all directly covered. **`Product/UX Gate: NONE`** (no `.pen` wireframe; zero UI/copy changes).

---

## Alternative Approaches Considered

1. **Name Obligations 9 & 11 watcher `scheduled-iron-proxy-watch.yml`:** Rejected under `CTO-10` because Guard 3 (`iron-proxy-image-pin.test.ts:1980-2072`) would force all Sentry Terraform/audit files (`cron-monitors.tf`, `cron-monitor-alerts.tf`, `README.md`, `function-registry-count.test.ts`) into Guard 3's `PRODUCTION` exemption.
2. **Add a 6th CI job in `egress-chain-measure.yml` for `memory.peak` or measure host `VmHWM` only:** Rejected under `CTO-11` — a 6th job reverses the `scripts/pr-fanout-ledger.txt` job ratchet (`5`), while host-only `VmHWM` misses container cgroup v2 tmpfs/page-cache/slab accounting. Running `memory-peak-container.mjs` inside `runner-build` delivers real container cgroup v2 `memory.peak` at zero added job fan-out.
3. **Delete `inject-hosts-consistency.test.ts` on spike retirement:** Rejected under `CTO-12` because `inject-host-census.test.ts` sorts `GITHUB_INJECT_HOSTS` and does not test `Object.isFrozen`, positional tuple order (load-bearing for index destructuring in `egress-policy.ts:14-15` and `vend-agent-text.ts:35-38`), or `isGithubInjectHost`.
4. **Land FR-S2 `workflow_dispatch` probe in PR 1:** Rejected because referencing `environment: fr-s2-probe` before `apply-web-platform-infra.yml` runs on `main` triggers `#6780` vacuous auto-create without reviewer protection; stays strictly in PR 2.

---

## Dependencies & Risks

- **Risk 1 — `cloud-init.yml` gzip budget (`WEB_GZIP_BUDGET = 25_700`):** Mitigated by adding `--ulimit core=0 \` with zero prose comments (`CTO-5`, < 15 gzip bytes) and gating on `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`.
- **Risk 2 — `runner-build` lacks `tsx` / devDependencies (`Dockerfile:327`):** Mitigated under `CTO-11` by writing `memory-peak-container.mjs` as zero-devDep plain Node ESM (or invoking only runtime `node_modules` already baked into `/app`).
- **Risk 3 — `egress-chain-measure.yml` `D-trust` CA truncation behavior:** The CLI (`node`/`undici`/`openssl`) may cache `NODE_EXTRA_CA_CERTS` / `SSL_CERT_FILE` at startup while sandboxed child commands (`git`/`gh`) re-read the file per invocation. `sdk-sandbox-driver.mts` records BOTH observations explicitly rather than assuming one outcome, giving PR-3e exact empirical ground truth.
- **Risk 4 — `scripts/pr-fanout-ledger.txt` / `scripts/lint-orphan-test-suites.sh` drift on workflow add/delete:** Mitigated by keeping `egress-chain-measure.yml` at `5` jobs, deleting `egress-injector-spike.yml` from all 7 ledger/lint/baseline files, and verifying `scheduled-egress-injector-watch.yml` (which does not trigger on `pull_request` and does not invoke `.test.sh`) against `lint-orphan-test-suites.sh` and `pr-fanout-ledger` tests.
- **Risk 5 — Public-repo CVE disclosure in GHA logs:** Mitigated by `0700` `$RUNNER_TEMP` scratch dir with `EXIT` cleanup trap, counts-only `jq` output, zero artifact upload, and planted-sentinel redaction test (planted sentinel advisory ID / `planted-secret-pkg`) in `scheduled-egress-injector-watch.test.sh`.
