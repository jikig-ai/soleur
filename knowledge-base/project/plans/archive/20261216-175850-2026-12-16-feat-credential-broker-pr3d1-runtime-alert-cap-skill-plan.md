---
title: "feat(credential-broker): PR-3d1 — host-wide chain cap, flag-unreadable Sentry alert, P6-a/P6-d guards, and flip.sh org mirror"
date: 2026-12-16
slug: feat-credential-broker-pr3d1-runtime-alert-cap-skill
branch: feat-credential-broker-pr3d-pr3e-11637
issue: 13946
refs:
  - "#11637"
  - "#13946"
epic: "#9842"
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
brainstorm: knowledge-base/project/brainstorms/2026-12-16-credential-broker-pr3d-pr3e-brainstorm.md
spec: knowledge-base/project/specs/feat-credential-broker-pr3d-pr3e-11637/spec.md
pr: "#14262"
---

# feat(credential-broker): PR-3d1 — host-wide chain cap, flag-unreadable Sentry alert, P6-a/P6-d guards, and flip.sh org mirror

## Overview

PR-3d1 is Wave 1 (Slice 1 of the approved 4+1 pre-flag-on split: `PR-3d1`, `PR-3d2`, `PR-3d3b`, `PR-3d3a` → `PR-3e`) for Credential Broker `#11637` / `#13946`, shipping **dark** (`FLAG_CREDENTIAL_BROKER=0` in Doppler `dev`/`prd`, zero Flagsmith overrides, zero PA-43 seed rows). It closes four pre-flag-on runtime, alerting, availability, and flip-tooling gaps without crossing any DPIA re-open trigger (`r1`–`r9`) or PR-3b2/PR-3c counsel attestation `re_evaluation_triggers`:

1. **Host-wide concurrent chain cap (`#13946` item 8a, CTO Item 1):** Exports `MAX_CONCURRENT_EGRESS_CHAINS = 4` in `apps/web-platform/server/egress-chain.ts`, enforcing the active-chain count (`state === "starting" || state === "live"`) atomically in `spawnEgressChain` after same-conversation supersede and `scope-empty` and before `registry.chains.set` / `makeChainDir` / `mint`, refusing via existing `stage: "spawn-failed"` and closed-set `SpawnStep` `"chain-cap"` with zero new emitted fields.
2. **`CPO P6-a` & `P6-d` availability guards (`#13946`, CTO Item 2):** Adds `verifyBrokerMirrorBootPosture()` in `apps/web-platform/server/credential-broker/b1-seam.ts` (invoked non-blockingly at `server.listen` in `apps/web-platform/server/index.ts`, with `"server/index.ts": "./credential-broker/b1-seam"` sanctioned in `dark-boundary.test.ts`), firing existing `reportBrokerFlagUnreadable("fell-back", true)` when `credentialBrokerMirrorOn() && !flagsmithClientConfigured()`. Adds a test in `b1-seam.test.ts` confirming cold-dispatch recovery after `flag-unreadable` once Flagsmith answers (`P6-d`). *(Limb 2 of CTO Item 2 — the `$ENV_FILE` check in `ci-deploy.sh` — lands non-blocking in Wave-1 sibling PR-3d2 to preserve zero file overlap and `wg-dark-launch-deploy-gates`.)*
3. **`D1` Sentry `egress-chain-flag-unreadable` alert + `P6-c` runbook fix (`#13946`, CTO Item 4):** Adds `sentry_alert.egress_chain_flag_unreadable` in `apps/web-platform/infra/sentry/issue-alerts.tf` (`trigger_conditions = []`, `action_filters` `feature eq egress-chain` + `op eq flag-unreadable` + `mirror eq 1`, root-wide unused `frequency_minutes = 55`), regenerates `alert-reference.json`, updates `infra/sentry/README.md` (`69` → `70`), adds `sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts`, and updates `credential-broker-alerts.md` (promoting the 5th alert and removing the stale `"pull request"` claim per CPO `P6-c`).
4. **`D1(i)` & `P6-a` limb (3) `flip.sh --org` Doppler mirror enforcement (`#13946`, CTO Item 3):** Adds an explicit opt-in `ORG_MIRROR_FLAGS=( ["credential-broker"]=1 )` map in `plugins/soleur/skills/flag-set-role/scripts/flip.sh`, verifying non-empty `FLAGSMITH_ENVIRONMENT_KEY` in Doppler `prd` before writing `1` to Doppler `dev` and `prd` BEFORE the Flagsmith PUT on `--org on`, checking post-PUT `NEW_ORGS` and both-env `role-prd` before clearing to `0` on `--org off`, adding mandatory post-write read-back inside `doppler_mirror`, and adding function-extracted shell tests.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues/PRs (verified live 2026-12-16):** Epic `#9842` OPEN; `#11637` OPEN; `#13946` OPEN (item 6 already discharged by merged PR-3c `#13948`, deployed `v0.458.2`; remaining items open); `#13871` OPEN (assigned to PR-3e); `#13618` OPEN (Part 1 assigned to PR-3e, Part 2 to PR-4). PR-3b2 `#13857` MERGED (`v0.456.0`).
- **Collision pre-check:** `collision-precheck.sh 13946` and `13871` reported `prs=none` (zero conflicting open PRs). Foreign process `pid 1275122` (`test-all.sh` in unrelated worktree `feat-one-shot-keyward-watch-govulncheck-arch`) observed — unrelated to Credential Broker.
- **Verified code state on `bc02224c6b`:**
  - `apps/web-platform/server/egress-chain.ts`: `registry.chains` holds `starting | live | disposing | ended` tombstones with no active-chain count check; `SpawnStep` is `"root" | "tmpfs" | "certs" | "render" | "hook" | "handshake" | "readiness" | "probe" | "arm"`.
  - `apps/web-platform/server/credential-broker/b1-seam.ts`: `reportBrokerFlagUnreadable` already emits `feature: "egress-chain"`, `op: "flag-unreadable"`, `tags: { mirror, subreason }`, `extra: { flagsmith_configured }`, `fingerprint: ["egress-chain-flag-unreadable", "mirror-1"|"mirror-0", subreason]`.
  - `apps/web-platform/server/index.ts`: runs non-blocking startup self-checks at `server.listen`; `server/health.ts` stays untouched.
  - `apps/web-platform/test/credential-broker/dark-boundary.test.ts`: `SANCTIONED` allowlists every production importer of `server/credential-broker/*`; adding `"server/index.ts": "./credential-broker/b1-seam"` keeps the boundary explicit and closed.
  - `apps/web-platform/infra/sentry/issue-alerts.tf`: 68 `sentry_alert` blocks (`egress_chain_refused` uses `frequency_minutes = 54`); `frequency_minutes = 55` is unused root-wide; `README.md` (`#13559`) mandates `trigger_conditions = []` (Guard 5 rejects `event_frequency_count` in `trigger_conditions`).
  - `plugins/soleur/skills/flag-set-role/scripts/flip.sh`: `--org` branch (lines 585–723) skips `doppler_mirror` even though `<flag>-orgs` is a project-level segment active in both `dev` and `prd` Flagsmith; `doppler_mirror` lacks post-write read-back.
  - `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` line 276 still reads `"The push, pull request and read tools keep working"` (drift vs. CPO `P2`/`P3`).

### Property List & Cut List (Phase 0.6b)

**Property List:**

1. At most 4 concurrent active brokered chains (`starting | live`) can exist in one web-platform process; a 5th concurrent conversation fails closed without falling back to an unscoped token, without leaking occupancy info, and recovers on cold dispatch once a slot frees.
2. A container booted with `FLAG_CREDENTIAL_BROKER=1` and no Flagsmith client configured immediately emits `feature:egress-chain op:flag-unreadable mirror:1` with `flagsmith_configured: false` without crashing unrelated routes or exposing flag topology on `/health`.
3. Every `feature:egress-chain op:flag-unreadable mirror:1` event pages issue owners via a Sentry workflow rule compliant with Guard 5 (`#13559`), and the runbook reflects the 5th alert and accurate platform-tool capabilities.
4. A conversation refused at `flag-unreadable` acquires a fresh posture on its next cold dispatch once Flagsmith answers.
5. Flipping `credential-broker` via `flip.sh --org` keeps Doppler `FLAG_CREDENTIAL_BROKER` synchronized (writing `1` before Flagsmith PUT on `on`, verifying non-empty `FLAGSMITH_ENVIRONMENT_KEY` in `prd`, clearing to `0` on `off` only when no org and no `role-prd` override remains), and every `doppler_mirror` write fails closed if post-write read-back disagrees.

**Cut List (mechanisms rejected before implementation):**

- New `CHAIN_REFUSED_STAGES` member or `cap`/`active_chains` telemetry field → Property 1 → already bought by `stage: "spawn-failed"` + closed-set `SpawnStep` `"chain-cap"` with zero DPIA `r3` drift.
- New `/health` JSON key for `flagsmith_configured` → Property 2 → already bought by `verifyBrokerMirrorBootPosture()` emitting existing `reportBrokerFlagUnreadable("fell-back", true)` + Sentry alert, avoiding `/health` topology leakage.
- `event_frequency_count` in `trigger_conditions` (stale PR-3b2 fr2 R2 prose) → Property 3 → already bought by `trigger_conditions = []` + `action_filters` + `frequency_minutes = 55`, avoiding Sentry HTTP 400 and Guard 5 rejection.
- Editing `apps/web-platform/infra/ci-deploy.sh` in PR-3d1 for `P6-a` limb (2) → Property 2 (deploy-time) → routed to Wave-1 sibling PR-3d2 (non-blocking first per `wg-dark-launch-deploy-gates`) to keep zero file overlap between PR-3d1 and PR-3d2.

### Institutional Learnings & Binding Rulings Applied

- **Binding CTO Rulings (`decision-challenges.md`, 2026-12-16):** Items 1–4 govern PR-3d1 verbatim; Items 5–9 are recorded in the same file for PR-3d2 and PR-3e.
- **Sentry Guard 5 (`2026-12-05-sentry-refuses-frequency-as-trigger-empty-group-pages-every-event.md`):** Use `trigger_conditions = []`, never `event_frequency_count` in `trigger_conditions`, never `first_seen_event`. Re-verify `frequency_minutes = 55` after any rebase onto `origin/main`.
- **`flip.sh` testing (`2026-10-23-an-update-arm-shipped-unexercised-because-every-stub-answered-200-and-the-typed-yes-suites-cannot-run-in-an-agent-session.md`):** Extract functions by content anchor and drive with stubbed `doppler`/`curl` binaries that reject invalid payloads; never add a `--skip-tty-guard` bypass.
- **Post-write read-back (`2026-05-29-pre-flight-integrity-check-through-unremoved-fallback-gives-false-confidence.md`):** Read back `doppler secrets get` AFTER `doppler secrets set`, failing closed with exit 4 on mismatch.

## Proposed Solution & Architecture

### Phase 1 — Host-Wide Concurrent Chain Cap & `P6-d` Cold-Dispatch Recovery

- **`apps/web-platform/server/egress-chain.ts`:**
  - Export `MAX_CONCURRENT_EGRESS_CHAINS = 4`.
  - Add `"chain-cap"` to the closed-set `SpawnStep` union (logged in `spawn-step-failed`, never in Sentry).
  - Add `maxConcurrentChains: number` to `EgressChainIo` (defaulting to `MAX_CONCURRENT_EGRESS_CHAINS` in `defaultIo()`).
  - In `spawnEgressChain`, immediately after same-conversation supersede and the `scope-empty` guard — and synchronously before `registry.generation += 1` / `registry.chains.set` / `makeChainDir` / `mint` — count active records in `registry.chains.values()` where `r.state === "starting" || r.state === "live"`.
  - When `activeCount >= io.maxConcurrentChains`: log `log.warn({ feature: "egress-chain", op: "spawn-step-failed", session: conversationId, step: "chain-cap" }, "egress chain spawn failed")`, call `refuseEgressChain(conversationId, "spawn-failed")`, and return `{ ok: false, stage: "spawn-failed" }`. Zero new field names on either `spawn-step-failed` or `chain-refused`.
- **`apps/web-platform/test/egress-chain.test.ts`:**
  - Failing-first unit tests proving: (i) 4 concurrent `starting`/`live` chains succeed and a 5th refuses `{ ok: false, stage: "spawn-failed" }` with `spawn-step-failed` (`step: "chain-cap"`) and `chain-refused` (`stage: "spawn-failed"`, zero extra keys, zero `mint`/`makeChainDir` calls); (ii) `ended` and `disposing` tombstones do not count toward the cap; (iii) same-conversation re-spawn while 4 chains are live supersedes its own slot and succeeds; (iv) concurrent `Promise.all` spawns of 6 distinct conversations admit at most 4; (v) after one active chain disposes, a previously refused 5th conversation succeeds on its next cold dispatch.
- **`apps/web-platform/test/credential-broker/b1-seam.test.ts` (`CPO P6-d`):**
  - Failing-first test proving a conversation refused at `flag-unreadable` (while `FLAG_CREDENTIAL_BROKER=1` and Flagsmith fails/falls back) receives a fresh posture (both `kind: "off"` for a non-broker workspace and `kind: "admitted"` for a B-1-admitted workspace) on its next cold dispatch once Flagsmith answers, without carrying over the prior refusal.

### Phase 2 — `CPO P6-a` Boot-Time Mirror Self-Check

- **`apps/web-platform/server/credential-broker/b1-seam.ts`:**
  - Export `verifyBrokerMirrorBootPosture(): void`: evaluates `credentialBrokerMirrorOn()` and `flagsmithClientConfigured()` inside a non-throwing `try/catch`; when `mirror === true && !configured`, calls `reportBrokerFlagUnreadable("fell-back", true)`. Silent no-op when `mirror === false` or `configured === true`.
- **`apps/web-platform/server/index.ts`:**
  - Import `verifyBrokerMirrorBootPosture` from `./credential-broker/b1-seam` and invoke it inside the `server.listen` startup self-check block (beside `verifyAgentSandboxHardening` / `verifyC4RenderSandboxOnce`).
- **`apps/web-platform/test/credential-broker/dark-boundary.test.ts`:**
  - Add `"server/index.ts": "./credential-broker/b1-seam"` to `SANCTIONED` citing CTO Item 2 (2026-12-16).
- **`apps/web-platform/test/credential-broker/b1-seam.test.ts`:**
  - Unit tests covering all 4 `(mirror, flagsmithClientConfigured)` combinations and proving `verifyBrokerMirrorBootPosture()` never throws even if `flagsmithClientConfigured()` throws.

### Phase 3 — Sentry `egress-chain-flag-unreadable` Alert & `P6-c` Runbook Sync

- **`apps/web-platform/infra/sentry/issue-alerts.tf`:**
  - Update header rule counts (`68` → `69` in file, `69` → `70` root-wide).
  - Add `resource "sentry_alert" "egress_chain_flag_unreadable"` with `name = "egress-chain-flag-unreadable"`, `enabled = true`, `frequency_minutes = 55`, `monitor_ids = [data.sentry_project_issue_stream_monitor.web_platform.id]`, `trigger_conditions = []`, `action_filters` (`logic_type = "all"`, `feature eq egress-chain`, `op eq flag-unreadable`, `mirror eq 1`, `email` `issue_owners` / `ActiveMembers`), `lifecycle { ignore_changes = [environment] }`.
- **`apps/web-platform/infra/sentry/alert-reference.json` & `apps/web-platform/infra/sentry/README.md`:**
  - Add matching `egress-chain-flag-unreadable` entry to `alert-reference.json`.
  - Update `README.md` rule counts (`69` → `70` total, `67` → `68` Terraform-owned, `66` → `67` in `issue-alerts.tf`).
- **`apps/web-platform/test/sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts`:**
  - Mirror `sentry-egress-chain-refused-alert-op-contract.test.ts`: verify `reportBrokerFlagUnreadable` emitter contract (`mirrorWithDebounce(null, ...)`, `feature: "egress-chain"`, `op: "flag-unreadable"`, `tags: { mirror, subreason }`, `extra: { flagsmith_configured }`, per-mirror/subreason fingerprint), rule shape (`trigger_conditions = []`, `frequency_minutes = 55` unique root-wide, `mirror eq 1` admits mirror-1 and rejects mirror-0), `alert-reference.json` parity, and negative-control mutation assertions.
- **`knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`:**
  - Update top summary ("Four" → "Five Sentry issue alerts", frequency list adding `55`), add `egress-chain-flag-unreadable` row to the alert table, update the `egress-chain-refused` and non-alerted cross-references, and fix `P6-c` line 276: `"The push, pull request and read tools keep working"` → `"The push and read tools keep working"`.

### Phase 4 — `D1(i)` & `P6-a` Limb (3) `flip.sh --org` Doppler Mirror + Read-Back

- **`plugins/soleur/skills/flag-set-role/scripts/flip.sh`:**
  - Define `declare -A ORG_MIRROR_FLAGS=( ["credential-broker"]=1 )` and small extracted helpers:
    - `is_org_mirror_flag()`
    - `verify_prd_flagsmith_key_present()` — checks `doppler secrets get FLAGSMITH_ENVIRONMENT_KEY -p soleur -c prd --plain` has non-zero length (never echoes value), failing closed with exit 4 if empty/missing.
    - `doppler_mirror()` — after `doppler secrets set`, immediately runs `doppler secrets get "${ENV_VAR}" -p soleur -c "$config" --plain` and verifies exact equality with `$val`, failing closed with exit 4 on mismatch (shared by both role-prd and org-mirror paths).
    - `compute_org_mirror_value()` — on `on` returns `1`; on `off` returns `0` iff `NEW_ORGS` is empty AND `role-prd` override in BOTH `FLAGSMITH_ENV_DEV_ID` and `FLAGSMITH_ENV_PRD_ID` is not `"true"` (failing closed to `1` if `role-prd` cannot be read).
    - `apply_org_doppler_mirror()` — writes `dev` then `prd` via `doppler_mirror`.
  - In the `--org` branch when `is_org_mirror_flag "$FLAG"`:
    - Show the planned Doppler mirror action in `--dry-run` and pre-confirmation summary.
    - On `on`: call `verify_prd_flagsmith_key_present` and `apply_org_doppler_mirror "1"` **BEFORE** the Flagsmith segment PUT (after `gate_or_confirm` and `audit_append`).
    - On `off`: execute Flagsmith segment PUT + eval-verify first, then compute target via `compute_org_mirror_value` and call `apply_org_doppler_mirror "$TARGET_MIRROR"`.
- **`plugins/soleur/skills/flag-set-role/SKILL.md`:**
  - Document the `ORG_MIRROR_FLAGS` (`credential-broker`) exception and mandatory post-write read-back.
- **`plugins/soleur/test/flip-credential-broker-org-mirror.test.sh`:**
  - Function-extraction test suite (matching `flip-update-existing-override.test.sh`) with stubbed `doppler` and `curl` binaries verifying: (i) non-opted-in org flags (`byok-delegations`) do not mirror; (ii) `credential-broker` `--org on` checks `FLAGSMITH_ENVIRONMENT_KEY` (fails closed when empty), writes `dev` then `prd`, reads back, and fails closed with exit 4 on read-back mismatch; (iii) `--org off` with another org still remaining keeps `1`; (iv) `--org off` with empty `NEW_ORGS` and `role-prd=true` keeps `1`; (v) `--org off` with empty `NEW_ORGS` and `role-prd=false` in both envs clears to `0`; (vi) `--org off` when `role-prd` read fails fails closed to `1`; (vii) CLI `--dry-run` prints the planned Doppler mirror for `credential-broker` and does not print it for `byok-delegations`.

## Files to Create

- `apps/web-platform/test/sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts`
- `plugins/soleur/test/flip-credential-broker-org-mirror.test.sh`

## Files to Edit

- `apps/web-platform/server/egress-chain.ts`
- `apps/web-platform/server/credential-broker/b1-seam.ts`
- `apps/web-platform/server/index.ts`
- `apps/web-platform/test/egress-chain.test.ts`
- `apps/web-platform/test/credential-broker/b1-seam.test.ts`
- `apps/web-platform/test/credential-broker/dark-boundary.test.ts`
- `apps/web-platform/infra/sentry/issue-alerts.tf`
- `apps/web-platform/infra/sentry/alert-reference.json`
- `apps/web-platform/infra/sentry/README.md`
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `plugins/soleur/skills/flag-set-role/scripts/flip.sh`
- `plugins/soleur/skills/flag-set-role/SKILL.md`

## User-Brand Impact

Carried forward from `knowledge-base/project/brainstorms/2026-12-16-credential-broker-pr3d-pr3e-brainstorm.md`:

- **If this lands broken, the user experiences:** Uncapped concurrent chains OOM-crashing active web-platform sessions on the host, a silent Flagsmith outage at `mirror=1` refusing in-sandbox GitHub across all production workspaces without paging, a permanently wedged conversation after a transient `flag-unreadable` refusal, or an org-scoped `credential-broker` enablement silently running with `FLAG_CREDENTIAL_BROKER=0` fallback (handing out unscoped tokens on Flagsmith failure).
- **If this leaks, the user's workflow and credentials are exposed via:** Unscoped GitHub installation token issuance during a Flagsmith outage when `FLAG_CREDENTIAL_BROKER` was left at `0`, or cross-tenant occupancy side-channels if chain-cap refusals leaked active-chain counts.
- **Brand-survival threshold:** `single-user incident`
- **Plan-time CPO sign-off:** Covered by brainstorm Phase 0.5 CPO assessment (`2026-12-16`); `soleur:engineering:review:user-impact-reviewer` will run at review time (`requires_cpo_signoff: true`).

## Infrastructure (IaC)

### Terraform changes

- **Root:** `apps/web-platform/infra/sentry/` (existing R2 remote backend; zero new providers or sensitive variables).
- **Resource added:** `resource "sentry_alert" "egress_chain_flag_unreadable"` in `apps/web-platform/infra/sentry/issue-alerts.tf` (`frequency_minutes = 55`, `trigger_conditions = []`, `action_filters`: `feature eq egress-chain`, `op eq flag-unreadable`, `mirror eq 1`), paired with `alert-reference.json` and `README.md`.
- **Plan-time Guard 5:** Verified compliant with `scripts/sentry-issue-alert-create-tripwire.sh` (`trigger_conditions = []`).

### Apply path

- Automated push-to-main apply via `.github/workflows/apply-sentry-infra.yml` after PR merge. Zero downtime, zero host reprovisioning, zero SSH or dashboard steps.

### Host fan-out

- No `terraform_data` SSH provisioners modified; no fleet fan-out.

### Distinctness / drift safeguards

- `lifecycle { ignore_changes = [environment] }` matches all 67 Terraform-owned rules in `issue-alerts.tf`.
- `sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts` pins `.tf`, `alert-reference.json`, and emitter parity; `frequency_minutes = 55` uniqueness is asserted root-wide.

### Vendor-tier reality check

- Sentry Team/SaaS issue alert workflows support unlimited workflow rules with empty `trigger_conditions` (already verified live on 67 existing rules in this root).

## Observability

```yaml
liveness_signal:
  what: "Sentry issue alert egress-chain-flag-unreadable (feature=egress-chain, op=flag-unreadable, mirror=1) and existing egress-chain-refused (stage in mint-failed,spawn-failed) plus pino warn op=spawn-step-failed step=chain-cap"
  cadence: "event-driven on boot misconfiguration (verifyBrokerMirrorBootPosture), cold-dispatch flag-unreadable at mirror=1, or 5th concurrent chain cap hit; Sentry alert throttled per issue at frequency_minutes=55 (flag-unreadable) and 54 (chain-refused)"
  alert_target: "email:issue_owners:ActiveMembers via Sentry issue alerts"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf (sentry_alert.egress_chain_flag_unreadable, sentry_alert.egress_chain_refused)"
error_reporting:
  destination: "Sentry (feature=egress-chain, ops flag-unreadable and chain-refused) + Better Stack (pino warn op=spawn-step-failed)"
  fail_loud: "reportBrokerFlagUnreadable mirrors error-level to Sentry with mirror=1 tag and flagsmith_configured extra; spawnEgressChain logs warn spawn-step-failed step=chain-cap and calls reportEgressChainRefused(conversationId, 'spawn-failed')"
failure_modes:
  - mode: "5th concurrent brokered chain attempted on host"
    detection: "in-surface app-layer pino warn op=spawn-step-failed step=chain-cap (Better Stack) + Sentry feature=egress-chain op=chain-refused stage=spawn-failed (Sentry alert layer)"
    alert_route: "sentry_alert.egress_chain_refused -> email:issue_owners:ActiveMembers"
  - mode: "Process booted or cold-dispatched with FLAG_CREDENTIAL_BROKER=1 and unconfigured/failing Flagsmith client"
    detection: "in-surface app-layer verifyBrokerMirrorBootPosture / resolveBrokerPosture emitting Sentry feature=egress-chain op=flag-unreadable tags mirror=1,subreason extra flagsmith_configured (Sentry alert layer)"
    alert_route: "sentry_alert.egress_chain_flag_unreadable -> email:issue_owners:ActiveMembers"
  - mode: "Doppler mirror drift or missing FLAGSMITH_ENVIRONMENT_KEY during flip.sh --org credential-broker"
    detection: "flip.sh verify_prd_flagsmith_key_present and post-write doppler_mirror read-back failing closed with exit 4 (CLI stderr layer)"
    alert_route: "immediate non-zero exit 4 aborting flip before Flagsmith PUT on enable"
logs:
  where: "Better Stack via journald + Vector app_container_warn_filter (warn/error lines: spawn-step-failed, flag-unreadable) and Sentry EU issue stream"
  retention: "Better Stack 30 days; Sentry EU 90 days"
discoverability_test:
  command: "grep -n 'resource \"sentry_alert\" \"egress_chain_flag_unreadable\"' apps/web-platform/infra/sentry/issue-alerts.tf"
  expected_output: "egress_chain_flag_unreadable"
```

## Encryption Posture

PR-3d1 introduces zero new persistent data stores and zero new network connections; `.tf` touches Sentry alert routing only.

```yaml
at_rest:
  - store: "Terraform state for apps/web-platform/infra/sentry/ (Cloudflare R2 soleur-terraform-state bucket)"
    mechanism: "Existing R2 server-side AES-256 encryption on soleur-terraform-state (ADR-140)"
    evidence: "apps/web-platform/infra/sentry/main.tf backend configuration"
    defends_against: "offline storage media exposure of Sentry alert rule metadata"
    does_not_defend: "compromise of Cloudflare R2 bucket credentials or GitHub Actions apply runner memory"
    disclosed_as: "internal infrastructure state (no customer personal data)"
    live_verification: "apply-sentry-infra.yml terraform plan/apply green on main"
in_transit:
  - connection: "flip.sh -> Doppler API and Flagsmith Admin/Edge APIs"
    tls: "HTTPS (TLS 1.2+ via curl and doppler CLI default system CA bundle)"
    cert_verification: "on"
    does_not_defend: "compromise of the operator workstation executing flip.sh or compromised vendor endpoint"
    disclosed_as: "internal operator CLI configuration management (no tenant payload transmitted)"
```

## Guard Contract

### Guard 1 — `egress-chain-flag-unreadable` Alert Op-Contract (`sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts`)

**Property.** Every `mirror=1` `feature:egress-chain` `op:flag-unreadable` event emitted by `reportBrokerFlagUnreadable` matches `sentry_alert.egress_chain_flag_unreadable` (empty trigger group, root-wide unique `frequency_minutes = 55`, matching `alert-reference.json`), and no `mirror=0` event pages.

**Assembly.** Structural chokepoint: `reportBrokerFlagUnreadable` in `apps/web-platform/server/credential-broker/b1-seam.ts` (verified as the sole `op: "flag-unreadable"` emitter across `apps/web-platform/server/`), `resource "sentry_alert" "egress_chain_flag_unreadable"` in `apps/web-platform/infra/sentry/issue-alerts.tf`, all `frequency_minutes` declarations across `apps/web-platform/infra/sentry/*.tf`, and `apps/web-platform/infra/sentry/alert-reference.json`.

**Mutation matrix.**

| # | Mutation | Expected Outcome |
|---|---|---|
| 1 | Add a non-empty `trigger_conditions` element (e.g., `first_seen_event` or `event_frequency_count`) to `egress_chain_flag_unreadable` | RED (`shapeViolations` rejects non-empty triggers / Guard 5) |
| 2 | Drop the `mirror eq 1` condition from `action_filters` (or change `mirror` to `0`) | RED (`groupAdmits` mirror-0 rejection fails and `canonGroups` mismatches) |
| 3 | Duplicate `frequency_minutes = 55` on a second rule in `issue-alerts.tf` | RED (root-wide uniqueness count > 1) |
| 4 | Add a second `op: "flag-unreadable"` emitter in another `server/*.ts` file after the compliant one | RED (single-emitter server-tree walk fails) |
| 5 | Suite-level harness check: remove `egress-chain-flag-unreadable` from `alert-reference.json` | RED (`referenceDriftViolations` reports missing reference) |
| 6 | Must-PASS non-canonical input: reorder the three `all` filter conditions (`mirror`, `op`, `feature`) inside the same group | PASS (`canonGroups` normalizes order within an `all` group) |

**Anchor.** `alert-reference.json` is cross-checked by `apply-sentry-infra.yml` live-apply drift and `scripts/sentry-issue-alert-create-tripwire.sh` Guard 5 in CI; weakening the emitter or rule breaks the paired Terraform plan/apply contract.

### Guard 2 — Host-Wide Concurrent Chain Cap & Zero-Field-Drift Invariant (`apps/web-platform/test/egress-chain.test.ts`)

**Property.** `spawnEgressChain` never permits more than `MAX_CONCURRENT_EGRESS_CHAINS` (`4`) active (`starting | live`) chains simultaneously, refuses excess chains before `makeChainDir`/`mint` with `stage: "spawn-failed"` and `step: "chain-cap"`, and emits zero new field names on `chain-refused` or `spawn-step-failed`.

**Assembly.** Structural chokepoint: `spawnEgressChain` and `registry.chains` on `globalThis[Symbol.for("soleur.egressChains")]` in `apps/web-platform/server/egress-chain.ts` (the single production chain spawner, enforced by Guard 12 in `b1-seam.test.ts`).

**Mutation matrix.**

| # | Mutation | Expected Outcome |
|---|---|---|
| 1 | Move the active-count check after `makeChainDir` or `io.mint` (reorder mutation) | RED (test asserts `io.mint` and `makeChainDir` call count === 0 on 5th chain refusal) |
| 2 | Count `registry.chains.size` instead of filtering `starting \| live` | RED (test with 4 `ended` tombstones + 1 new chain fails when tombstone blocks spawn) |
| 3 | Run the cap check before same-conversation supersede | RED (test re-spawning one of 4 live conversations fails instead of superseding) |
| 4 | Add an extra field (e.g., `cap` or `active_chains`) to `spawn-step-failed` or `chain-refused` | RED (strict key-set assertion on logged/mirrored payload fails) |
| 5 | Must-PASS non-canonical input: 4 live chains + 1 disposed + 1 new distinct conversation via `ioOverrides.maxConcurrentChains` | PASS (slot reuse succeeds cleanly) |

**Anchor.** Guard 12 AST + full-tree scan in `b1-seam.test.ts` pins `startBrokerChain` → `spawnEgressChain` as the sole production spawn chokepoint, so no sibling path can bypass the cap.

### Guard 3 — `flip.sh --org` Doppler Mirror & Read-Back Contract (`plugins/soleur/test/flip-credential-broker-org-mirror.test.sh`)

**Property.** Any `flip.sh --org` enable of a flag in `ORG_MIRROR_FLAGS` (`credential-broker`) verifies non-empty `FLAGSMITH_ENVIRONMENT_KEY` in Doppler `prd` and writes + reads back `1` in Doppler `dev` and `prd` BEFORE mutating Flagsmith, and any `--org off` clears Doppler to `0` ONLY when `NEW_ORGS` is empty and `role-prd` is not enabled in either Flagsmith env.

**Assembly.** Structural chokepoint: `ORG_MIRROR_FLAGS`, `verify_prd_flagsmith_key_present`, `doppler_mirror`, `compute_org_mirror_value`, and `apply_org_doppler_mirror` in `plugins/soleur/skills/flag-set-role/scripts/flip.sh`.

**Mutation matrix.**

| # | Mutation | Expected Outcome |
|---|---|---|
| 1 | Reorder `--org on` so Flagsmith PUT runs before `apply_org_doppler_mirror` | RED (ordering assertion against call-sequence log fails) |
| 2 | Remove post-write `doppler secrets get` read-back check in `doppler_mirror` | RED (stub returning stale `0` after `set 1` must exit 4; succeeds if read-back deleted) |
| 3 | Drop `role-prd` check on `--org off` when `NEW_ORGS` is empty | RED (test with empty `NEW_ORGS` and `role-prd=true` fails if mirror clears to `0`) |
| 4 | Mirror a non-opted-in flag (`byok-delegations`) on `--org on` | RED (stub `doppler` asserts zero writes for non-`ORG_MIRROR_FLAGS` flag) |
| 5 | Must-PASS non-canonical input: `--org off` removing 1 of 2 orgs leaves 1 org remaining | PASS (`compute_org_mirror_value` returns `1`, keeping mirror active) |

**Anchor.** `plugins/soleur/test/` runs in required CI (`scripts/test-all.sh`); stubbed `doppler` and `curl` reject invalid arguments rather than returning unconditional 200.

## Architecture Decision (ADR/C4)

### ADR

- **No new ADR or ADR-325 amendment required for PR-3d1.** PR-3d1 implements already-recorded pre-flag-on safety controls (`CTO R16` 4-chain cap, `CTO R1`/`R2` mirror-1 `flag-unreadable` alert and `flip.sh` mirror enforcement, `CPO P6-a`/`c`/`d`) without introducing a new architectural boundary, trust boundary, or ADR divergence.

### C4 views

- **No C4 edit required**, verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 passed on `ed00b922c7`):
  - **External human actors checked:** `founder` (workspace Owner / operator — already modeled).
  - **External systems checked:** `sentry`, `doppler`, `flagsmith` — all already modeled.
  - **Containers/components checked:** `platform.webapp.api`, `platform.webapp.egressForwarder`, `platform.webapp.egressInjector`, `platform.webapp.egressHook` — all already modeled (`views.c4` `egressChainFlagOn` unchanged).
  - **Derived counts checked:** `c4-count-parity.test.sh` counts cron monitors (30) and workflow check-ins (21), NOT `sentry_alert` issue-alert rules — adding `sentry_alert.egress_chain_flag_unreadable` changes zero embedded C4 cardinalities.

### Sequencing

- PR-3d1 merges in **Wave 1** (parallel with PR-3d2 and PR-3d3b), unlocking Wave 2 (`PR-3d3a` `memory.peak` under the live 4-chain cap → `PR-3e` read-surface policy expansion).

## Domain Review

**Domains relevant:** Engineering, Legal, Product (carried forward from brainstorm `2026-12-16-credential-broker-pr3d-pr3e-brainstorm.md` + binding CTO rulings in `decision-challenges.md`).

### Engineering

**Status:** reviewed
**Assessment:** Binding CTO rulings Items 1–4 issued 2026-12-16 (`decision-challenges.md`): atomic `MAX_CONCURRENT_EGRESS_CHAINS = 4` check in `spawnEgressChain` with `SpawnStep` `"chain-cap"` and `EgressChainIo.maxConcurrentChains`; `verifyBrokerMirrorBootPosture()` at `server.listen` (with `dark-boundary.test.ts` `SANCTIONED` entry and `ci-deploy.sh` limb routed to PR-3d2); `ORG_MIRROR_FLAGS` + pre-PUT write + post-write read-back in `flip.sh`; and `sentry_alert.egress_chain_flag_unreadable` using `trigger_conditions = []` + `frequency_minutes = 55` (superseding stale PR-3b2 fr2 R2 trigger prose due to Guard 5 `#13559`).

### Legal

**Status:** reviewed
**Assessment:** CLO confirmed zero CLO re-screen, zero DPIA addendum, and zero `soleur:gdpr-gate` regex match for PR-3d1 strictly conditioned on: zero new emitted field names on `chain-refused`, `spawn-step-failed`, or `reportBrokerFlagUnreadable`; zero new `B1_REFUSAL_CONDITIONS` members; zero changes to `resolveBrokerPosture` refusal predicates; dark posture (`FLAG_CREDENTIAL_BROKER=0`, zero overrides, zero seed rows); and Gate A-4 / ADR-311 Decision 6 intact (zero edits to `docs/legal/**`, `TC_VERSION`, `web-egress-disclosure.ts`, or `PA-2`/`8`/`37`/`38`).

### Product

**Status:** reviewed (Product/UX Gate tier: `NONE`, `.pen` wireframe: `N/A (no UI surface)`)
**Assessment:** CPO sign-off (`requires_cpo_signoff: true`) satisfied via brainstorm triad assessment: 5th concurrent session reuses generic `EGRESS_CHAIN_NOTICES.refused` + `GH_UNAVAILABLE_PROMPT_ADDENDUM` (no cross-tenant occupancy side-channel) and recovers on cold dispatch once a slot frees; `P6-a` boot check + `P6-d` recovery test + `P6-c` runbook wording fix (dropping `"pull request"`) all land in PR-3d1. `soleur:engineering:review:user-impact-reviewer` runs at PR review.

## Operator Holds & Merge Conditions

- **Hold: Operator-authorizes: merging PR-3d1** — merging triggers `apply-sentry-infra.yml` (creating `sentry_alert.egress_chain_flag_unreadable` in production Sentry) and `web-platform-release.yml` (deploying updated server code, dark with `FLAG_CREDENTIAL_BROKER=0`).
- **Dark posture verification:** Confirm `FLAG_CREDENTIAL_BROKER=0` in Doppler `dev`/`prd`, zero Flagsmith overrides on `credential-broker`, and zero PA-43 seed rows before merge.

## Acceptance Criteria

- [ ] **AC-3d1-1 (Chain cap — CTO Item 1, `#13946` item 8a):** `MAX_CONCURRENT_EGRESS_CHAINS = 4` is exported from `apps/web-platform/server/egress-chain.ts`; `spawnEgressChain` enforces `activeCount >= io.maxConcurrentChains` (`starting | live` only, after same-conversation supersede and `scope-empty`, before `makeChainDir`/`mint`), refuses with `stage: "spawn-failed"` and `SpawnStep` `"chain-cap"`, emits zero new field names on `spawn-step-failed` / `chain-refused`, and allows recovery on cold dispatch once a slot frees.
- [ ] **AC-3d1-2 (`CPO P6-d` recovery):** Unit/integration test in `b1-seam.test.ts` proves a conversation refused at `flag-unreadable` receives a fresh posture (`off` or `admitted`) on its next cold dispatch once Flagsmith answers.
- [ ] **AC-3d1-3 (`CPO P6-a` boot check — CTO Item 2 limb 1):** `verifyBrokerMirrorBootPosture()` in `b1-seam.ts` is invoked non-blockingly at `server.listen` in `server/index.ts` (with `"server/index.ts": "./credential-broker/b1-seam"` sanctioned in `dark-boundary.test.ts`), emits `reportBrokerFlagUnreadable("fell-back", true)` iff `credentialBrokerMirrorOn() && !flagsmithClientConfigured()`, never throws, and leaves `server/health.ts` untouched.
- [ ] **AC-3d1-4 (`D1` Sentry alert — CTO Item 4):** `sentry_alert.egress_chain_flag_unreadable` lands in `issue-alerts.tf` with `trigger_conditions = []`, `action_filters` (`feature eq egress-chain`, `op eq flag-unreadable`, `mirror eq 1`), and root-wide unique `frequency_minutes = 55`, with synced `alert-reference.json`, `README.md` (`70` / `68` / `67`), and green `sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts` (including Guard 5 / negative-control mutations).
- [ ] **AC-3d1-5 (`CPO P6-c` runbook sync):** `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` lists all 5 broker alerts (including `egress-chain-flag-unreadable` at frequency `55`) and removes the stale `"pull request"` tool claim from the `flag-unreadable` user-effect sentence.
- [ ] **AC-3d1-6 (`D1(i)` + `P6-a` limb 3 `flip.sh` — CTO Item 3):** `plugins/soleur/skills/flag-set-role/scripts/flip.sh` defines `ORG_MIRROR_FLAGS=( ["credential-broker"]=1 )`, checks non-empty `FLAGSMITH_ENVIRONMENT_KEY` in Doppler `prd` and writes + reads back `FLAG_CREDENTIAL_BROKER=1` in Doppler `dev` and `prd` BEFORE Flagsmith PUT on `--org on`, clears to `0` on `--org off` only when `NEW_ORGS` is empty and `role-prd` is off in both envs (fail-closed on unreadable `role-prd`), performs mandatory read-back inside `doppler_mirror` (exit 4 on mismatch), leaves non-opted-in org flags unmirrored, and passes `plugins/soleur/test/flip-credential-broker-org-mirror.test.sh` + `--dry-run`.
- [ ] **AC-3d1-7 (Dark & Gate A-4 preservation):** Zero edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `TC_VERSION`, `LEGAL_DOC_SHAS`, `web-egress-disclosure.ts`, DPA Schedule 4 item 18, GDPR Policy §9, or `PA-2`/`8`/`37`/`38`; `FLAG_CREDENTIAL_BROKER=0` unchanged.
- [ ] **AC-3d1-8 (Tests & lints green):** All new and existing unit, contract, dark-boundary, shell, Terraform validation, and markdownlint suites pass locally and in CI.

## Test Scenarios

- **`[unit]` `apps/web-platform/test/egress-chain.test.ts`:** 4-chain cap reached → 5th distinct conversation refused `spawn-failed` / `step: "chain-cap"` with 0 mint/dir calls and strict B-4 key set; tombstones (`ended`/`disposing`) ignored; same-conversation supersede at cap succeeds; `Promise.all` of 6 concurrent spawns admits `<= 4`; disposal frees slot for next cold dispatch.
- **`[unit]` `apps/web-platform/test/credential-broker/b1-seam.test.ts`:** `verifyBrokerMirrorBootPosture()` matrix across `(mirror: false|true) x (configured: false|true|throws)`; `P6-d` cold-dispatch sequence (`flag-unreadable` refusal → Flagsmith recovers → next cold dispatch resolves `off` for non-broker workspace and `admitted` for B-1 workspace).
- **`[contract]` `apps/web-platform/test/credential-broker/dark-boundary.test.ts`:** `"server/index.ts": "./credential-broker/b1-seam"` passes and any second unsanctioned specifier fails.
- **`[contract]` `apps/web-platform/test/sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts`:** Emitter contract, rule shape (`trigger_conditions = []`, `frequency_minutes = 55` unique root-wide, `mirror=1` admitted / `mirror=0` rejected), `alert-reference.json` parity, and negative controls.
- **`[shell]` `plugins/soleur/test/flip-credential-broker-org-mirror.test.sh`:** Function-extracted helper tests + `--dry-run` CLI checks covering `ORG_MIRROR_FLAGS` isolation, `FLAGSMITH_ENVIRONMENT_KEY` missing abort, pre-PUT ordering on `on`, post-write read-back mismatch exit 4, `off` with remaining orgs, `off` with `role-prd=true`, `off` with unreadable `role-prd`, and `off` clean clear to `0`.
