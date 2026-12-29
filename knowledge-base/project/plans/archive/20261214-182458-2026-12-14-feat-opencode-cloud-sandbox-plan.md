---
title: "feat: OpenCode as a Cloud Sandbox harness — BYOK/per-tenant provider keys, any model, no OpenCode subscription"
date: 2026-12-14
slug: feat-opencode-cloud-sandbox
branch: feat-cloud-harness-sandbox-eligibility
issue: 14165
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: OpenCode as a Cloud Sandbox harness — BYOK/per-tenant provider keys, any model, no OpenCode subscription

## Overview

Add OpenCode (MIT, self-hosted binary) as an `EngineAdapter` in the web-platform sandbox execution path, selectable per route (provider × model × billing model), using only per-tenant API keys (tenant BYOK or per-tenant Soleur-owned Model-1 keys) — never an OpenCode Zen/Console/subscription credential and never a hard-coded single-vendor model. The adapter ships behind a default-off eligibility gate: no route carrying real tenant credentials enables until its register cell is CONFIRMED, the ADR-272-class credential gauntlet passes for OpenCode, and the TR1 prerequisites (#9773 per-tenant executor or equivalent boundary, ADR-030 amendment) are satisfied.

This scope is a deliberate, operator-directed supersession of `spec.md`'s Non-Goal ("Building any harness adapter or routing engine (plan-stage work, after approach selection)"). OpenCode is the first adapter built under Approach B/D's vendor-neutral harness premise; the spec amendment in Phase 0 records that supersession so the eligibility spec and this plan cannot be read as contradicting each other. PR #14165 (this branch, draft) is the delivery vehicle; #14165 is a PR number, not an issue — `issue:` above carries it provisionally and finalization keeps it with this note rather than inventing a Closes target.

**Reviewed-Coverage: sequential-fallback** — this plan was produced inline in one depth-1 session (plan Phase 1/2.5 fan-outs executed sequentially by the planner, no subagents spawned, per the one-shot depth rule). No independent review is claimed.

## Research Reconciliation — Spec vs. Codebase

| Spec / brainstorm claim | Codebase reality (measured 2026-12-14) | Plan response |
|---|---|---|
| "Building any harness adapter" is a Non-Goal | A harness-abstraction layer already exists: `apps/web-platform/server/agent-engine-contract.ts` (`EngineAdapter`, `EngineBinding`, `EngineQualification`), `agent-engine-adapter-composition.ts` (`composeReviewedEngineFactories` registers `claude-code` + `codex`), and a flag-off Codex adapter (`codex-code-adapter.ts`, `codex-web-runtime.ts`, `codex-app-server-launcher.ts`) gated by `codex-engine` (`lib/feature-flags/server.ts`) | OpenCode becomes a third registered factory behind an analogous `opencode-engine` flag; no new routing substrate is invented. The spec Non-Goal is amended (Phase 0), not silently violated. |
| TR1/TR3: per-tenant HOME + egress split are prerequisites, today's substrate has "shared mutable `$HOME` CLI state" | Confirmed in code: `agent-runner-sandbox-config.ts` builds one sandbox shape for the Claude SDK path (credential `deny` census = `AGENT_AUTH_ENV_VARS` = Anthropic vars only, `agent-auth-env-vars.ts`); `sessionTranscriptDirs()` masks `~/.claude/projects` of a shared HOME. There is no per-tenant HOME boundary today (#9773 Stage 0 not passed, `exploration/prerequisites.md`) | The OpenCode adapter is built and gauntlet-tested with synthetic/decoy keys only; customer-data enablement is gated on #9773 Stage 1 (or a measured equivalent). Interim synthetic-only qualification is the honest ceiling now. |
| OpenCode "forced `--standalone` per tenant" (TR3) | Verified live against the installed binary (`opencode v2.5.1`, `/usr/bin/opencode --help`): `--standalone` = "Run with a private server instead of the background service". Reproduced the failure mode: with an isolated HOME but without `--standalone`, `opencode auth list` hit the shared managed background service ("Managed service port … already in use") | The launcher hard-codes `--standalone` on every invocation (including `auth`/`models` probes) and a test pins the argv. No managed-service path exists in the adapter. |
| Routes v0 lists a `gemini-vertex-backstop` route via "OpenCode (MIT, self-hosted)" | No OpenCode binary exists in the runner image today — and deepen-pass verification found no Codex binary either: `apps/web-platform/Dockerfile` Stage 3 installs only `@anthropic-ai/claude-code@2.1.321` and `likec4@1.60.0` (the Codex launcher's `command` is injected and has no production binary caller today, per `exploration/prerequisites.md`). No OpenCode adapter/factory exists in `server/` either | Phase 1 adds a pinned binary install to the Dockerfile (same pattern as the Claude pin at Dockerfile Stage 3) plus the adapter. Routes-v0's row is a sketch, not an existing route. |
| OpenCode eligibility = "Permitted (harness)"; model access "inherits the provider row" (brainstorm matrix) | Register (`vendor-confirmations/register.md`): OpenCode needs no letter; every provider cell it could front is SENT/UNVERIFIED as of 2026-12-14 (gate 2026-12-28) | Eligibility is modeled per (provider × billing) route, never per harness. An OpenCode route whose provider cell is UNVERIFIED stays disabled (fail-closed, routes-v0 semantics rule 1). The harness MIT status is never presented as provider eligibility. |

## Research Insights

### Premise Validation (plan Phase 0.6)

- #14165 verified live: OPEN draft PR, head `feat-cloud-harness-sandbox-eligibility` — matches the brief ("open draft PR on this branch"). No collision: no open PR other than #14165 names it; no existing plan file carries this branch (`grep -l` over `knowledge-base/project/plans/*.md` frontmatter → none), so Phase 0.7 writes a fresh plan.
- Spec, exploration set (`adr-030-amendment-draft.md`, `approach-d-routing.md`, `prerequisites.md`, `routes-v0.md`), brainstorm (2026-12-14), and the billing-matrix learning all read in full; their TR1–TR4 constraints are carried as requirements below, not re-litigated.
- Mechanism-vs-ADR check: the adapter mechanism reads ADR-030's constraint (no Soleur-held multi-tenant credential aggregation) and ADR-272's measured deny shape (claude path) — both are honored by design (per-tenant keys, proxy/broker-graduated injection, deny-census derivation) rather than contradicted. No rejected-alternative collision found.
- OpenCode capability claims verified against the installed binary, not docs memory (plan CLI-verification gate): `opencode run --help` shows `--model, -m string` ("format `provider/model#variant`"), `--format choice (default|json)`, `--session/-s`, `--agent`, `--fork`, `--auto`, `--archived`, `--thinking`; global `--standalone` and `--server` on every subcommand; `opencode auth` subcommands `list/login/logout/export/import/switch`; `opencode models`; `opencode debug paths|config`. Version measured: `opencode v2.5.1`. The hyphenated provider id `opencode-go` seen in this operator's own `~/.config/opencode` is a *subscription-billed* provider present in the operator profile — concrete evidence that a naive "whatever provider the binary lists" design would silently route through a subscription. The plan's route allowlist (FR2) exists precisely because of this observation; the exact hosted/subscription provider ids are probed in a clean-HOME Phase 1 step, not guessed here.

### Property List (plan Phase 0.6b)

1. OpenCode runs in the sandbox under a per-tenant identity: its config, data, cache, state, session DB, and auth store resolve under that tenant's isolated HOME/XDG roots, with a private (`--standalone`) server — never the shared managed service, never a sibling tenant's files.
2. Any model is selectable per tenant/run through OpenCode's own `provider/model#variant` mechanism, driven by route config — the adapter hard-codes no vendor and no model id.
3. The only credentials OpenCode can present are (a) the tenant's own BYOK key for the route's provider, or (b) a per-tenant Soleur-owned key minted for that tenant (ADR-030 addendum shape) — leased per run, capped pre-call, revocable per tenant. No OpenCode subscription/Zen credential is ever in the credential path, by construction (no such route exists to select).
4. A tenant credential must not reach OpenCode's sandboxed Bash/tool subprocesses, tenant-readable files, argv, or logs — measured with a decoy credential and a positive control (ADR-272 method), before any real tenant key is enabled.
5. CLI-process egress to the route's provider endpoint is allowed; tenant Bash egress is denied (TR3 split), and EU-residency-ineligible providers never receive EU tenant payloads (routes-v0 rule 3) — enforced in code at dispatch, not by prompt.
6. Every dispatch is auditable after the fact: route id, provider, model, billing model, register-cell state, and credential source are recorded per run.
7. No route enables on an UNVERIFIED register cell. Silence at the 2026-12-28 gate leaves cells UNVERIFIED and routes off.

### Cut List (plan Phase 0.6b)

- **New routing engine / Approach-D task-class router** → buys long-term cost/quality routing (Property List does not require it now); routes-v0's deliberately boring failover order + register gate cover properties 5–7. Cut: this plan wires one adapter into the existing composition chokepoint; task-class routing stays deferred as routes-v0 phases it.
- **`opencode acp` (Agent Client Protocol server) as the integration surface** → property 2/6 are already bought by `opencode run --format json` (verified flags above); ACP's schema is unprobed. Cut from v1; recorded as a technical ruling (DC-4) to revisit if `run` JSON events prove insufficient for approvals/streaming fidelity.
- **Writing provider keys into a materialized `auth.json` the sandbox can read** → buys nothing over env/proxy injection and directly violates property 4; the broker/proxy pattern (TR1 preference) already covers credential delivery. Cut: no key file is ever placed under a tenant-readable root (see FR4).
- **OpenCode Zen/Console hosted inference as a provider** → buys convenience, violates the operator constraint (no subscription dependency) and the hosted terms' timesharing bar. Cut by construction (FR2 allowlist).

### OpenCode storage & HOME interaction (measured)

`opencode debug paths` in an isolated HOME + XDG roots returned: `data=~/.local/share/opencode` (holds `opencode.db`, logs, repos, snapshots, tool-output), `config=~/.config/opencode` (holds `opencode.json`, CLI/plugin config — and, by OpenCode's documented auth flow, the credential store lives under data/config roots; `auth list --standalone` in the clean HOME printed "No authenticated integrations"), `cache=~/.cache/opencode`, `state=~/.local/state/opencode`. Two consequences the design must honor: (1) per-tenant isolation = per-tenant `HOME` **and** all four XDG roots (setting only `HOME` leaves `XDG_CACHE_HOME` etc. able to point back at a shared host dir — the probe's cache initially resolved to the operator's real `~/.cache/opencode` until `XDG_CACHE_HOME` was set explicitly); (2) the tenant's opencode data dir (DB + any auth material) is itself a credential-bearing store that must be deny-read from the tenant's own Bash tools (gauntlet enumerates it).

## Problem Statement / Motivation

Soleur's Segment B pivot needs an invisible, multi-provider execution engine inside per-tenant sandboxes. Claude-only is a single-vendor blast radius (§D.4 unverified); a vendor-neutral harness (Approach B) fronting permitted provider APIs removes the harness from the legal surface entirely — OpenCode is MIT and self-hostable. The operator has now selected OpenCode as the first adapter to build, under two hard constraints: (1) no dependence on OpenCode subscriptions (Zen/Go-class hosted billing is out), and (2) free model choice per tenant/run via per-tenant API keys (BYOK or Soleur-owned per-tenant keys) — never a hard-coded vendor model. The eligibility spec deliberately built no adapter; this plan is the superseding build scope, sequenced honestly against TR1 (credential isolation), TR3 (egress split), ADR-030, and #9773.

## Proposed Solution

A third `EngineAdapter` ("opencode") registered in `composeReviewedEngineFactories`, fronting the pinned OpenCode binary as a subprocess:

- **Launcher** (`server/opencode-launcher.ts`, modeled on `codex-app-server-launcher.ts`): spawns `opencode run --standalone --format json [-m provider/model#variant] [--session <id>] <message>` with an explicit minimal `environment(lease)` — no ambient inheritance — inside a per-tenant HOME/XDG root set. Stderr drained/discarded (codex launcher precedent); abort → SIGTERM then SIGKILL escalation.
- **Route config** (`server/opencode-route-config.ts`): the single chokepoint that resolves `(engineId=opencode, providerId, modelId, billingModel)` → enabled/disabled from (a) the register mirror, (b) the route table, (c) residency, (d) founder cap pre-check. Default-deny: an absent or UNVERIFIED cell disables the route. The adapter refuses any resolution whose provider is not on the route's allowlist and any route naming a subscription-billed provider (probe-derived denial set, Phase 1 step 1.2).
- **Credential delivery, graduated**: preferred = egress credential-injecting proxy (broker pattern, TR1): OpenCode is configured to call the provider through a loopback proxy (per-route `baseURL`/proxy env set by the launcher from server-side config, never tenant-writable) which stamps the leased Authorization header server-side; OpenCode's own env carries a non-secret placeholder. Fallback = provider env var present only in the OpenCode process's environment, paired with the sandbox credential-deny census extension (the ADR-272 shape) — enabled per provider only after that provider's gauntlet measurement passes. Either way the key never lands in a tenant-readable file.
- **Qualification**: `EngineQualification` records for the opencode engine start at `dataClass: "synthetic"`; promotion to `customer` requires, per route: CONFIRMED cell + gauntlet pass + ADR-030 addendum in force + #9773 boundary (or measured equivalent). The qualification check runs at factory composition, so an unqualified route cannot be constructed, let alone dispatched.

## Functional Requirements

- **FR1 (adapter)**: `createOpencodeCodeAdapter` implements `EngineAdapter` (`agent-engine-contract.ts`): `start`/`continue` drive `opencode run --format json` and translate its JSON event stream to `EngineEvent`s; `continue` resumes via `--session <nativeId>`; `cancel` aborts the subprocess; `reconcile` derives run status from exit + session existence; `erase` deletes the per-tenant opencode data root for the run; `respondToApproval` returns typed `unsupported` until the ACP/permission probe (DC-4) proves a faithful path — approvals are never silently auto-granted (`--auto` is never passed).
- **FR2 (routes, no subscription)**: route config is the only path from a dispatch to a provider/model. It contains no hosted-Zen/subscription route; a CI test enumerates every resolvable route from a fixture config and asserts none resolves to a subscription-billed provider id (denial set derived by the Phase 1 clean-HOME probe and pinned in the test, so a future probe drift reddens it).
- **FR3 (any model)**: model selection is a pass-through string `provider/model#variant` from route config into `-m`; two unit tests with two different fake providers prove no single-vendor/hard-coded model path exists (grep-level + behavioral: a route naming provider B must reach the launcher with provider B's model string).
- **FR4 (BYOK)**: tenant BYOK keys resolve through the existing encrypted per-user provider pattern (the `codex-credential-provider.ts` lease shape generalized, or the platform BYOK store): leased per run, mode-locked (`authMode` mismatch fails closed, mirroring `codex-web-runtime.ts`), never written to the tenant opencode config/data roots, never falling back to a Soleur key.
- **FR5 (Model 1)**: Soleur-owned keys are minted per tenant (one key per tenant per provider, under Soleur's vendor org), leased per run through the broker/proxy, with the founder hard cap checked before every dispatch using the existing kill-switch/cap mechanism; revocation/rotation is per-tenant without redeploy. Exists only where the ADR-030 addendum (Phase 0) is in force and the provider cell is CONFIRMED.
- **FR6 (egress split)**: OpenCode's provider calls egress via the CLI-process/proxy path; OpenCode's own Bash/tool subprocesses run under the sandbox deny posture (network denied except entitled hosts, credential env census denied, per-tenant opencode data/config roots deny-read). The bwrap integration for OpenCode-spawned tools is the Phase 3 gauntlet's subject — until measured, the qualification stays synthetic-only.
- **FR7 (audit)**: every dispatch emits a structured route-decision event `{routeId, engineId, providerId, modelId, billingModel, registerCellState, credentialSource, dataClass}` before the subprocess spawns (observability section).

## Technical Requirements

- **TR1 (isolation before scale)** — inherited verbatim: no non-Claude harness carries tenant credentials until (a) #9773 per-tenant executor/HOME or a measured equivalent boundary, and (b) the OpenCode decoy-credential gauntlet passes. Proxy/broker injection is the preferred mechanism; raw env is the measured fallback per provider.
- **TR2 (ADR-030 shape)** — per-tenant Soleur-owned keys, founder caps pre-call, credential-injecting proxy so keys never enter tenant-readable environment. The addendum draft (`exploration/adr-030-amendment-draft.md`) is adopted or superseded in Phase 0; Model-1 routes do not enable before it is in force.
- **TR3 (egress split)** — `--standalone` forced (launcher-hard-coded, test-pinned); CLI egress to the route provider allowed; tenant Bash egress denied.
- **TR4 (legal currency)** — route enablement mirrors `register.md`; a cell flip is a config change in the flipping PR, and this plan claims no eligibility beyond CONFIRMED cells. UNVERIFIED stays UNVERIFIED (no cell in this plan is asserted permitted on clause-reading alone where the register says UNVERIFIED).

## Files to Create

- `apps/web-platform/server/opencode-route-config.ts` — route table types, register mirror parsing, default-deny resolution (the eligibility chokepoint), subscription-provider denial set.
- `apps/web-platform/server/opencode-credential-provider.ts` — per-tenant lease providers (BYOK + Model-1 Soleur-owned), mode-locked, mirroring `codex-credential-provider.ts`.
- `apps/web-platform/server/opencode-launcher.ts` — subprocess launcher (standalone run, minimal lease env, per-tenant HOME/XDG roots, stderr drain, abort escalation), mirroring `codex-app-server-launcher.ts`.
- `apps/web-platform/server/opencode-code-adapter.ts` — `EngineAdapter` implementation + JSON-event translation, mirroring `codex-code-adapter.ts`.
- `apps/web-platform/server/opencode-web-runtime.ts` — factory wiring (`createOpencodeWebEngineFactories[ForBinding]`), mirroring `codex-web-runtime.ts`; qualification gate (synthetic-only until Phase 5 criteria).
- `apps/web-platform/test/opencode-route-config.test.ts` — default-deny, residency, subscription-denial, and any-model pass-through tests.
- `apps/web-platform/test/opencode-launcher.test.ts` — argv pin (`--standalone`, `-m`, no `--auto`), env minimality (no ambient inheritance), per-tenant roots.
- `apps/web-platform/test/opencode-code-adapter.test.ts` — event translation, cancel, continue-via-session, typed errors.
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — decoy-credential measurement (unit/CI form; real-sandbox arm per Phase 3).
- `knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/exploration/opencode-adapter-design.md` — probe results (clean-HOME provider census, custom-provider config verification, gauntlet outcome) recorded as the design evidence.

## Files to Edit

- `apps/web-platform/server/agent-engine-adapter-composition.ts` — register the opencode factory alongside claude-code/codex (additive, reviewed-engines only).
- `apps/web-platform/lib/feature-flags/server.ts` — `opencode-engine` flag definition + `isOpencodeEngineEnabled` reader, mirroring `codex-engine` (default OFF, fail-closed).
- `apps/web-platform/server/agent-auth-env-vars.ts` — provider credential env names enter the derived deny census only through the one derivation point (injected-set = denied-set invariant preserved); measurement-first (Phase 3 decides final shape).
- `apps/web-platform/server/agent-runner-sandbox-config.ts` — deny-read the per-tenant opencode data/config roots for opencode runs; extend the credential census derivation (no hand-copied name lists).
- `apps/web-platform/Dockerfile` — pinned `opencode` binary install in the Stage-3 global-CLI layer (version pin + pin-agreement test, mirroring the claude-code pin pattern).
- `knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/spec.md` — Phase 0 amendment: OpenCode adapter scope supersedes the Non-Goal for OpenCode only; FR/TR additions for the adapter.
- `knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/exploration/routes-v0.md` — add the opencode route rows (per provider×billing) the config mirrors; keep fail-closed semantics.
- `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md` — adopt the drafted addendum (or record the superseding decision) when Model-1 criteria are met (Phase 5 gate, authored in this plan's lifecycle).
- `knowledge-base/engineering/architecture/diagrams/model.c4` + `views.c4` — Component/Container edges for the webapp→opencode subprocess and opencode→proxy→provider path (see Architecture Decision section).

## Implementation Phases

### Phase 0 — Scope & eligibility paperwork (docs only, landable now)

1. Amend `spec.md`: OpenCode adapter in scope (supersedes the Non-Goal for OpenCode only); add FR1–FR7/TR1–TR4 adapter requirements; record that harness eligibility still inherits per-provider cells.
2. Extend `routes-v0.md` with opencode rows per (provider × billing); every row disabled except where its register cell already reads CONFIRMED (none do yet for opencode-fronted provider routes as of 2026-12-14 — the Gemini/Vertex backstop row is the documented-surface exception and stays config-off until its own re-verification).
3. CTO ruling on the ADR-030 addendum draft (adopt vs supersede) recorded as a decision-challenge row (DC-2); adoption lands with Phase 5 enablement, drafting does not wait.

*Exit: spec + routes-v0 amended; no code.*

### Phase 1 — Probes + launcher/route-config core (code, synthetic keys only)

1. **Clean-HOME probe** (recorded in `opencode-adapter-design.md`): in an isolated HOME/XDG root set, enumerate `opencode models` + `opencode debug config` output shape; derive the subscription-billed provider-id denial set empirically; verify whether a custom OpenAI-compatible provider can be configured purely by tenant config file (for the gauntlet stand-in) — if not verifiable, the gauntlet uses a real public provider's env-key path with a decoy key against a local recording proxy instead. Never read the operator's real auth store values (ids/presence only).
2. **Route config** (`opencode-route-config.ts`): types + default-deny resolver + register mirror + residency + cap pre-check hook. Unit tests (FR2/FR3) green.
3. **Launcher** (`opencode-launcher.ts`): pin binary resolution (PATH, fallback to the Dockerfile-pinned path), argv construction, lease-env minimality, per-tenant roots creation (0700), stderr drain, abort. Unit tests green.
4. **Dockerfile pin** + pin-agreement test mirroring `claude-cli-pin-knows-models.test.ts`.

*Exit: launcher + config proven against a local stand-in endpoint with decoy keys; zero real credentials anywhere.*

### Phase 2 — EngineAdapter + wiring (code, synthetic qualification only)

1. `opencode-code-adapter.ts`: JSON event translation (`--format json` stream → `EngineEvent`), status/usage mapping, typed error codes (`opencode_route_unavailable`, `opencode_credential_*` lease errors mirroring codex codes), `continue` via `--session`, `cancel` via abort, `erase` via per-run root deletion.
2. `opencode-web-runtime.ts` + composition registration + `opencode-engine` flag (default OFF). Qualification: `dataClass: synthetic` only; factories refuse `customer` data class until Phase 5 criteria are recorded in the qualification (`evidenceRef` → gauntlet/design docs).
3. Route-decision audit event (FR7) emitted pre-spawn.
4. Dispatch-path integration tests with a scripted fake `opencode` binary (argv/env/cwd assertions; the codex test suite's launcher-double pattern).

*Exit: adapter end-to-end against fakes; flag OFF in every environment.*

### Phase 3 — Credential gauntlet (the TR1 gate for OpenCode)

Mirror `exploration/prerequisites.md`'s Codex spike design, adapted to OpenCode's shape (decoy value only, synthetic):

1. Wire the lease env/proxy path with a decoy credential; assert (a) decoy present in OpenCode's own auth path (turn completes against a local stand-in provider endpoint), (b) decoy absent from every Bash-tool invocation env, `/proc/<pid>/environ` readable inside the sandbox, argv, stderr, and logs — each with a positive control (deny emptied → decoy visible), (c) every file under the per-tenant opencode data/config roots enumerated and dispositioned (deny-read or proven non-secret).
2. Decide per provider shape: proxy-stamped header (preferred) vs process-env + sandbox deny census. Record the measurement in `opencode-adapter-design.md`; extend `agent-auth-env-vars`/sandbox census only through the derived-set invariant.
3. Leave-behind guards: CI sentinel-lease test (injected-set equals denied-set for opencode leases) + real-sandbox runtime test repeating the decoy probe.

*Exit criteria: all assertions green with positive controls. Failure on any arm → route stays synthetic-only; mechanism choice (proxy vs env) follows the measurement, not preference.*

### Phase 4 — Egress split hardening

1. Per-route provider egress: proxy endpoint allowlist from route config (exact hosts, no wildcards — the `ENTITLED_EGRESS_DOMAINS` discipline); tenant Bash egress remains denied under the sandbox config.
2. Residency filter proven by test: EU tenant + DeepSeek-API-configured route → typed `ROUTE_UNAVAILABLE`, no subprocess spawned.
3. Sandbox deny-read for per-tenant opencode roots added to `buildAgentSandboxConfig` via the existing extra-deny seam; ordering pinned by the existing sandbox canary tests.

### Phase 5 — Enablement gates (per route, config-only flips)

A route flips to customer-data-capable only when **all** hold, recorded in its `EngineQualification.evidenceRef`: (a) register cell CONFIRMED (written reply or documented-surface re-verification), (b) Phase 3 gauntlet green for that provider's credential shape, (c) ADR-030 addendum in force (Model-1 routes), (d) #9773 Stage-1 per-tenant executor landed **or** a measured equivalent HOME/process boundary recorded by CTO ruling (DC-3), (e) founder cap configured for the tenant, (f) ADR/C4 updates landed (Architecture section). Until then routes resolve disabled and dispatch fails closed with a typed reason.

### Sequencing summary — what lands now vs what stays blocked

| Work | Now (this PR lifecycle) | Blocked on |
|---|---|---|
| Spec/routes amendments, probes, adapter/launcher/config code + tests, Dockerfile pin, flag OFF | ✅ | — |
| Gauntlet measurement (decoy/synthetic) | ✅ | Phase 1 probe outcomes |
| Any real tenant/provider credential in an OpenCode run | ❌ | Phase 3 green + Phase 5 (a)–(f) per route |
| Model-1 (Soleur-owned key) customer routes | ❌ | ADR-030 addendum + CONFIRMED cell |
| BYOK customer routes | ❌ | CONFIRMED cell (per provider) + (b)(d)(e)(f) |
| #9773 dependency | tracked | Epic #9842 Stages; this plan does not accelerate or claim it |

## User-Brand Impact

- **If this lands broken, the user experiences:** their cloud engineering session fails closed (`ROUTE_UNAVAILABLE`) or silently runs a different model than the route promised — a quality/cost surprise on a job they trusted Soleur to run; worst case a vendor bans the per-tenant key Soleur operated, stranding their work.
- **If this leaks, the user's [data / workflow / money] is exposed via:** a tenant provider key reaching OpenCode's Bash tools or files (env dump, `/proc`, transcripts, the opencode session DB) and being exfiltrated by prompt-injected code; or EU tenant code routed to a residency-ineligible provider — either is the single-user incident.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** matches the carried-forward brainstorm threshold (source: `2026-12-14-cloud-harness-sandbox-eligibility-brainstorm.md` §User-Brand Impact); a credential leak or residency violation harms one founder completely, so the next tier down (`aggregate pattern`) would understate it. `requires_cpo_signoff: true` is set accordingly (plan Phase 2.6); `soleur:engineering:review:user-impact-reviewer` fires at review time.

## Observability

```yaml
liveness_signal:
  what: "Per-dispatch route-decision audit event (feature=opencode-harness, op=route-decision) emitted in-process at spawn; Sentry/Better Stack visible"
  cadence: "per dispatch"
  alert_target: "Sentry issue (op=route-decision fires on every dispatch; absence-of-event alarm via existing cron-monitor pattern)"
  configured_in: "apps/web-platform/server/opencode-code-adapter.ts (emission) + infra/sentry issue-alerts (existing rule family)"
error_reporting:
  destination: "Sentry (same project/DSN env as agent-sandbox events)"
  fail_loud: "launcher spawn failure, lease errors, and gauntlet-census mismatches emit warnSilentFallback (Sentry warn + Better Stack), never a silent fallback to another engine or credential mode"
failure_modes:
  - mode: "Route resolves but binary missing/version drift in runner image"
    detection: "in-surface probe: launcher emits structured spawn-failure event {routeId, providerId, binaryResolvedPath, exitCode, signal} from the adapter (not host-only); Dockerfile pin-agreement test reddens in CI first"
    alert_route: "Sentry warn → operator"
  - mode: "Credential reaches sandboxed Bash (gauntlet regression)"
    detection: "CI sentinel-lease census test + real-sandbox decoy probe on every run; runtime event {routeId, credentialSource} joins any Bash env-denial event by runId"
    alert_route: "Sentry warn; affected route auto-disabled by qualification expiry check"
  - mode: "Residency misroute (EU payload to ineligible provider)"
    detection: "pre-spawn route-decision event carries {tenantDataClass, routeEuEligible}; a mismatch is impossible by construction and any emitted mismatch pages"
    alert_route: "Sentry warn → operator (single-user threshold)"
  - mode: "Subscription provider resolves despite denial set"
    detection: "CI route-enumeration test over fixture config; runtime route-decision event logs providerId for post-hoc audit"
    alert_route: "Sentry warn; route config removed by config edit (no deploy)"
logs:
  where: "host journald/docker logs via existing Vector pipeline (level>=40 shipped); in-sandbox OpenCode stderr is drained and discarded by the launcher, never logged"
  retention: "existing platform retention for server logs; OpenCode per-tenant session DB deleted with the run root on erase/teardown"
discoverability_test:
  command: "grep -rl opencode-harness apps/web-platform/server/opencode-code-adapter.ts"
  expected_output: "opencode-harness"
  credentials_required: "Better Stack log search for live per-dispatch route-decision events — the preflight sandbox has no log credentials and no unauthenticated live signal proves per-run routing; the grep proves the emission site exists, the credentialed query proves it fires"
```

## Encryption Posture

```yaml
at_rest:
  - store: "per-tenant OpenCode HOME/XDG roots (data: opencode.db, logs, snapshots; config: opencode.json) under the tenant workspace root"
    mechanism: "inherits the workspaces volume posture (the same device/volume encryption as every other tenant root; no new volume is introduced by this plan)"
    evidence: "apps/web-platform/server/agent-runner-sandbox-config.ts (tenant deny roots / workspace volume handling); no new store class is created"
    defends_against: "a seized or RMA'd workspace disk; sibling-tenant reads via the sandbox denyRead masking of sibling roots"
    does_not_defend: "a compromised server process or host-access adversary (keys are additionally never written here by design — no auth.json is materialized with a real key; the design keeps credentials in lease/proxy, so this store's residual secret content is session transcripts, handled by erase-on-teardown)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable: volume posture is host-level and existing; verified by the platform's existing volume checks, not re-probed here"
in_transit:
  - connection: "OpenCode subprocess -> credential-injecting proxy (loopback) -> provider API"
    enforced_at: "apps/web-platform/server/opencode-launcher.ts (proxy baseURL from server-side route config only)"
    tls: "TLS 1.2+ on the proxy->provider leg; loopback leg is plaintext on 127.0.0.1 by construction"
    cert_verification: "on"
    does_not_defend: "a same-host adversary able to connect to the loopback proxy port (bounded by the proxy's per-run token + route allowlist); a host-level MITM is out of scope and would defeat every local credential path equally"
    disclosed_as: "not-publicly-claimed"
```

## Infrastructure (IaC)

No new infrastructure resource, host, secret, or vendor account: the OpenCode binary is a pinned install in the existing runner image (`apps/web-platform/Dockerfile` Stage 3, mirroring the `@anthropic-ai/claude-code@2.1.321` pin pattern with a pin-agreement test). No Terraform change; no new TF root. Per-tenant provider keys (Model 1) are minted under Soleur's existing vendor organizations when Phase 5 criteria are met — a console/API action recorded in the route's qualification evidence, not a plan-stage provisioning step baked in here. The egress proxy reuses the existing per-dispatch forwarder pattern (`egress-forwarder.mjs`, ADR-278) rather than new host plumbing.

## Architecture Decision (ADR/C4)

### ADR

Two records, both authored in this plan's lifecycle:

1. **ADR-030 addendum** — adopt `exploration/adr-030-amendment-draft.md` text (per-tenant Soleur-owned keys, leased not ambient, spend-bounded, vendor-terms-gated, revocable) via the architecture skill when the first Model-1 route approaches enablement (Phase 5). Drafting/ruling (DC-2) happens in Phase 0; the record lands before any Model-1 key exists.
2. **New ADR (next free ordinal at authoring time — provisional)** — "OpenCode as a vendor-neutral sandbox engine: subprocess adapter, route-config eligibility chokepoint, proxy-first credential injection, synthetic-only qualification until gauntlet + register gates pass." Authored with Phase 2 (adapter shape) and amended with Phase 3's measurement outcome (proxy vs env decision per provider shape). Number is provisional per plan Phase 2.10; ship-time ordinal gate re-verifies against `origin/main`, and any renumber sweeps this plan + spec for the old ordinal in the same edit.

### C4 views

Read: `model.c4`, `views.c4`, `spec.c4` (grep + section reads, 2026-12-14).-checked: (a) external actors — founder/customer unchanged; (b) external systems — provider APIs are **not** currently modeled as webapp-egress systems (the existing `opencode` external element is the operator-side dev harness, ADR-291, with `founder -> opencode` and `opencode -> platform.plugin` edges — a different thing from the server-side sandbox engine); (c) containers/components — `egressForwarder` component exists (ADR-278) and is the reuse point; (d) access relationships — tenant Bash egress denial is modeled in prose at the sandbox component. **C4 completeness:** a `c4-count-parity` green run is required after edits (that gate is `plugins/soleur/test/c4-count-parity.test.sh`).

Change: Container view — webapp server gains a local-subprocess relationship to a pinned `opencode` binary component (inside the runner boundary, `#internal`); Component view — `opencode` adapter/launcher/route-config components added beside the codex adapter, with edges: adapter → launcher (spawn), launcher → per-tenant opencode roots (File I/O), adapter → credential proxy (loopback), proxy → provider API (`#external`, per-route hosts). The ADR-291 operator-harness `opencode` element stays; the new element is named distinctly (e.g. `opencodeEngine`) so the two are never conflated. C4 edits are made directly in the `.c4` files in this feature's lifecycle.

### Sequencing

The ADR set is authored describing the target state with `status: adopting` notes where gates are pending (qualification synthetic-only, routes disabled); status flips to accepted per route as Phase 5 criteria are recorded — not deferred to a follow-up issue.

## Guard Contract

### Guard 1 — Eligibility chokepoint (no route without CONFIRMED + qualified)

**Property.** No OpenCode dispatch can spawn a subprocess unless its route resolved through `opencode-route-config.ts` with a CONFIRMED register cell, a customer-data qualification, and a residency-eligible provider for the tenant's data class.

**Assembly.** The structural chokepoint is `composeReviewedEngineFactories` registration + `createOpencodeWebEngineFactoriesForBinding` construction: a factory exists only when the route resolver returns an enabled route, and `EngineAdapter.start` cannot be reached except through that factory (mirroring the codex binding-mismatch fail-closed shape). The register mirror is generation-checked against `vendor-confirmations/register.md` so the config cannot drift from the legal record. Every construction path — conversation dispatch, routine dispatch, and any future caller — must flow through the binding factory; a direct `createOpencodeCodeAdapter` call outside it is the bypass the census test greps for.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip a fixture route's cell to UNVERIFIED in the register mirror | RED — resolver disables the route; dispatch test fails closed |
| 2 | Remove the qualification check from the binding factory (guard's own dispatch) | RED — census test finds an unqualified `customer` construction path; suite must not report "0 checked" |
| 3 | Add a second route (compliant first route present) whose provider is subscription-billed | RED — FR2 enumeration test catches the new member |
| 4 | Route EU tenant data to a DeepSeek-API-configured route (precondition satisfied: route enabled, qualification customer) | RED — residency pre-check blocks despite enablement (X-holds-Y-fails row) |
| 5 | Harness row: relax the census grep to ignore direct-adapter call sites | RED — a planted bypass fixture must drive the census RED; a must-PASS non-canonical route config (different provider+model, CONFIRMED cell) must stay GREEN |

**Anchor.** The register file is the outside-the-commit anchor for cell state: weakening a cell requires editing `register.md` outcomes, which the parity guard derives from the letters/replies record — one diff cannot both flip a cell and weaken its guard without the parity test reddening.

### Guard 2 — Credential deny census (injected-set equals denied-set)

**Property.** Every credential env name or header the OpenCode lease path can inject is denied to OpenCode's sandboxed tool subprocesses (or never enters the process env at all when proxy-stamped), and no other secret name enters either set silently.

**Assembly.** Structural derivation point: the set of names `environment(lease)`/proxy config can emit, derived with a sentinel lease exactly as `agent-sandbox-credential-deny.test.ts` derives the Claude injected set from `buildAgentEnv`; the denied set is derived from `buildAgentSandboxConfig`'s credentials census. The property quantifies over both derivation points and the launcher env builder — three sites, named so none can drift alone.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a provider key env var to the launcher lease env without adding it to the deny census | RED — sentinel derivation mismatch |
| 2 | Empty the deny census (guard's own dispatch reports 0 entries) | RED — census floor + positive-control gauntlet arm (decoy becomes visible) |
| 3 | Add a second provider env var after a compliant first (compliant-first-then-second) | RED — derivation is set-based, not first-member |
| 4 | Proxy-stamped route: put the real key in process env anyway (precondition holds, property fails) | RED — proxy-shape test asserts env carries only the placeholder |
| 5 | Harness row: make the sentinel lease return the canonical fixture key name only | RED — must-PASS arm uses a non-canonical provider env name that the derivation must still catch; a second must-PASS arm (proxy route, no env key) stays GREEN |

**Anchor.** The derived sets themselves are the anchor (computed from the two builders at test time, never a stored list a single diff can edit alongside the code).

## Domain Review

**Domains relevant:** Legal, Engineering, Product (carried forward from the brainstorm's `## Domain Assessments`; sequential-inline assessment by the planner in place of spawned domain leaders — depth-1 constraint, disclosed in Overview)

### Legal

**Status:** reviewed (carry-forward)
**Assessment:** Harness MIT status never confers provider eligibility; every route inherits its provider×billing cell. Register cells are SENT/UNVERIFIED as of 2026-12-14 (gate 2026-12-28) — this plan enables nothing on clause-reading alone. GDPR gate (plan Phase 2.7): the plan touches credential/auth surfaces and EU-residency routing; the residency hard-filter (FR6/Phase 4) is the compliance mechanism, EU DeepSeek-API exclusion is inherited from the brainstorm's closed docs-check. No new processing activity beyond the already-scoped sandbox execution; the gdpr-gate skill invocation is recorded for the work phase against the diff.

### Engineering

**Status:** reviewed (carry-forward + planner verification)
**Assessment:** Adapter pattern is proven in-tree (Codex); the novel risks are OpenCode's own tool sandboxing (its Bash runs in its process tree — hence gauntlet-first, synthetic-only qualification) and binary provisioning. `--standalone` hard-coding plus per-tenant XDG roots are measured necessities (shared-service collision reproduced).

### Product

**Status:** reviewed (carry-forward)
**Assessment:** Harness stays invisible infrastructure (no founder-facing choice, no marketing naming); BYOK remains an exception path, not the default onboarding. Tier: **NONE** for UI purposes — no file in Files-to-Create/Edit is a UI surface (mechanical override checked: no `components/**`, `app/**/page.tsx`, or layout paths), so no Product/UX Gate or `.pen` wireframe is required.

**Brainstorm-recommended specialists:** none named beyond the domain leaders already carried forward.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "allow OpenCode to run as one of the harnesses in our Cloud Sandboxes" | FR1, Phases 1–2, opencode adapter files | mapped |
| 2 | "this must NOT depend on OpenCode subscriptions (no OpenCode Zen/paid subscription requirement)" | FR2, Phase 1 probe (denial set), Guard 1 | mapped |
| 3 | "must enable running any models freely — i.e. provider access via per-tenant API keys / BYOK and/or locally configured providers, arbitrary model selection per tenant/run through OpenCode's own provider/model configuration, never a hard-coded single vendor model or a subscription-gated path" | FR2–FR5, route config, Guard 1 row 3/5 | mapped |
| 4 | "note its Non-Goal "building any harness adapter" — this new scope deliberately supersedes that for OpenCode only" | Phase 0 spec amendment, Research Reconciliation | mapped |
| 5 | "The plan must sequence OpenCode adapter work against those prerequisites honestly — what can land now (adapter/code/docs/tests behind the eligibility gate) vs what stays blocked until prerequisites land" | Sequencing summary table, Phase 5 gates | mapped |
| 6 | "Do NOT claim legal eligibility that the matrix marks UNVERIFIED" | TR4, Guard 1, Phase 5(a) | mapped |
| 7 | "Verify OpenCode's real capabilities from local docs/code in this repo … do not invent flags. Note OpenCode's own config/auth storage and how per-tenant HOME isolation interacts with it" | Research Insights (measured CLI + storage), Phase 1 probe | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| OpenCode `EngineAdapter` + launcher | "allow OpenCode to run as one of the harnesses in our Cloud Sandboxes" | asked |
| Subscription-provider denial + route enumeration test | "must NOT depend on OpenCode subscriptions (no OpenCode Zen/paid subscription requirement)" | asked |
| Route config arbitrary provider/model pass-through | "arbitrary model selection per tenant/run through OpenCode's own provider/model configuration, never a hard-coded single vendor model" | asked |
| BYOK + Model-1 per-tenant key leases | "provider access via per-tenant API keys / BYOK and/or locally configured providers" | asked |
| Spec Non-Goal supersession (OpenCode only) | "this new scope deliberately supersedes that for OpenCode only, as the operator-selected first adapter" | asked |
| Enablement sequencing vs TR1/TR3/ADR-030/#9773 | "sequence OpenCode adapter work against those prerequisites honestly" | asked |
| Gauntlet, egress split, audit event, observability, ADR/C4, guards | — | inferred — justification: TR1/TR2/TR3 are inherited hard constraints from the eligibility spec the brief orders honored ("Key existing constraints to honor: TR1 … TR3 … ADR-030 …"); the gauntlet is TR1's own named mechanism, the audit/observability/ADR deliverables are the repo's standing plan gates for credential-bearing engine work |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform` (server/lib/Dockerfile/test), `knowledge-base` (spec/exploration/ADR/C4), `plugins/soleur` (none — no skill/agent edits; counted roots are the two with planned files)
- Planned files: 17 (7 create, 9 edit, 1 ADR/C4 diagram pair counted in edits) | Estimated changed lines: ~1,400 (adapter+launcher+config ~700, tests ~450, docs/C4 ~250)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR-1: Phase 0+1 (docs, probes, route-config/launcher/Dockerfile, tests); PR-2: Phase 2–3 (adapter, wiring, gauntlet); PR-4/5 enablement flips ride their register-gate PRs. Rationale: the gauntlet outcome can reshape Phase 2's credential shape, so binding code-complete adapter + gauntlet into one PR would freeze the wrong mechanism; the seam is the synthetic-only qualification boundary.

## Acceptance Criteria

- [ ] `spec.md` amended: OpenCode adapter scope supersedes the Non-Goal for OpenCode only; no other harness adapter is scoped by this plan.
- [ ] `opencode` factory registered in `composeReviewedEngineFactories` behind default-OFF `opencode-engine` flag; with flag OFF no opencode subprocess can spawn (test).
- [ ] Every opencode subprocess invocation carries `--standalone` and never `--auto` (argv-pinning test over the launcher builder).
- [ ] Route enumeration test: no resolvable route uses a subscription-billed provider; two fake providers both resolve and reach the launcher with their own `provider/model` strings (any-model proof).
- [ ] Clean-HOME probe recorded in `opencode-adapter-design.md` (provider census shape, denial-set derivation, custom-provider config verdict) — presence/ids only, no real credential values recorded.
- [ ] BYOK lease mode-lock: mismatched `authMode` fails closed; no fallback between BYOK and Soleur-owned credential modes (test mirroring codex-web-runtime).
- [ ] Gauntlet suite green with positive controls (decoy present in auth path, absent from Bash env/`/proc`/argv/logs/files), or the affected route's qualification remains `synthetic` with the failure recorded — no silent pass.
- [ ] Residency test: EU data class + ineligible provider route → typed `ROUTE_UNAVAILABLE`, zero subprocess spawns.
- [ ] Route-decision audit event emitted pre-spawn with the FR7 field set (test asserts field presence incl. `registerCellState`).
- [ ] Dockerfile pins opencode version; pin-agreement test green; binary absent from image → launcher fails typed, never falls back to a PATH-discovered different binary silently (resolved path is logged in the spawn-failure event).
- [ ] ADR-030 addendum adopted (or superseding ADR recorded) **before** any Model-1 route flips; new OpenCode-engine ADR authored (provisional ordinal swept at ship); C4 model/views updated with `c4-count-parity` green.
- [ ] Guard-mutation batteries for Guard 1 and Guard 2 implemented as tests (each RED row demonstrably reddens; harness rows included).
- [ ] No register cell is asserted CONFIRMED by this work; every customer-data enablement path checks the live register mirror (grep-level: no hard-coded `confirmed: true` for any opencode route in config).

## Test Scenarios

- Given flag OFF, when a dispatch requests engine `opencode`, then no factory exists and the run fails typed at selection (unit).
- Given a CONFIRMED fixture route for provider B, when dispatch runs, then the launcher argv contains `-m B/model-b` verbatim and `--standalone`, and no `--auto` (unit — any-model/non-hardcoded proof).
- Given a route naming a subscription-billed provider id from the probe denial set, when resolution runs, then disabled with typed reason regardless of cell state (unit).
- Given BYOK binding mode `byok` and a Soleur-owned lease, when construction runs, then fail-closed `auth_mode_mismatch` (unit, codex precedent).
- Given the gauntlet decoy key, when OpenCode runs a Bash-tool turn in the real sandbox, then decoy absent from tool env/`/proc`/argv/logs and present in the auth path; with deny emptied, decoy visible (positive control) (integration/e2e — real-sandbox arm).
- Given EU data class + DeepSeek-API route, when dispatch attempted, then typed refusal and zero spawns (unit).
- Given binary missing from image paths, when spawn attempted, then typed `opencode_binary_unavailable` + structured event with resolved-path field (unit).
- Given a continuing conversation binding, when the adapter continues, then `--session <nativeId>` argv present and resume events translate in sequence order (unit with fake binary).
- Property: the injected-set derivation (sentinel lease) equals the denied-set derivation for every provider env name the lease builder can emit, over a generated name alphabet (property-based, unit).

## Success Metrics

- Adapter + config + launcher merged flag-OFF with full test battery green (this PR lifecycle).
- Gauntlet measurement recorded (pass per provider shape, or explicit synthetic-only hold with the failing arm named).
- Zero customer-data OpenCode dispatches before Phase 5 criteria per route (auditable via route-decision events: `dataClass=customer` + `engineId=opencode` count stays 0 until a recorded flip).
- No OpenCode-subscription credential in any resolved route, ever (enumeration test + audit log provider ids).

## Dependencies & Risks

- **#9773 / Epic #9842** (per-tenant executor): Stage 0 not passed as of 2026-12-14; customer-data enablement waits (Phase 5d). Risk: teams may pressure to enable on shared HOME — the qualification gate is the structural refusal.
- **Register gate 2026-12-28**: all provider cells UNVERIFIED/SENT; routes stay off until written replies. Terms drift (TR4) can flip a CONFIRMED cell back — route disable is config-only by design.
- **OpenCode tool sandboxing unknown**: OpenCode's Bash executes inside its own process tree; whether `buildAgentSandboxConfig`'s bwrap shape wraps OpenCode-spawned tools at all is unmeasured — Phase 3 exists to find out; failure keeps qualification synthetic.
- **Binary supply chain**: pinned install mirrors the Claude pin discipline; version drift between dev host (v2.5.1 measured) and image pin must be reconciled in Phase 1 (probe records the pinned version's `--help` surface, since flags are version-scoped claims).
- **JSON event fidelity**: `run --format json` event taxonomy is unprobed beyond flag existence; Phase 2 includes a recorded-stream probe (fake provider) before translation is frozen.

## Alternatives Considered

| Alternative | Verdict |
|---|---|
| `opencode acp` as integration surface | Deferred (Cut List) — schema unprobed; `run --format json` flags verified. Revisit via DC-4 if approvals/streaming fidelity fails. |
| Long-lived `opencode serve` + HTTP API per tenant | Rejected for v1: a resident server per tenant multiplies the #9773 surface and the shared-service failure mode; `--standalone` per-run subprocess matches the codex launcher precedent. Server mode remains a Phase-5-era option under the per-tenant executor. |
| Materialize per-tenant `auth.json` with the real key | Rejected — violates TR1 preference and Property 4; lease/proxy delivery covers the need. |
| Hosted Zen inference as one route | Rejected by operator constraint (no subscription dependence) + hosted timesharing terms. |
| Wait for full Approach selection (A/B/C/D) before any adapter code | Superseded by operator direction selecting OpenCode first; Phase 0 records the scope change explicitly instead of leaving spec/plan in contradiction. |

## Deepen-Pass Notes (sequential-fallback, 2026-12-14)

Executed inline by the planner (depth-1; no fan-out agents — `Reviewed-Coverage: sequential-fallback` per Overview). Gate results: 4.6 User-Brand pass (single-user threshold, concrete artifact/vector); 4.7 Observability pass (5-field schema, allowlisted grep probe, literal expected output, declared `credentials_required`); 4.8 PAT sweep clean; 4.9 UI halt N/A (no UI-surface files); 4.10 Encryption pass (existing-volume inheritance + loopback/TLS legs, no boilerplate mechanism); 4.11 Guard Contract lint green (`scripts/lint-guard-contract.py`: 2 entries, rc=0); 4.12 Scope Check pass (exactly 1 unfenced section, all asks mapped, inferred rows justified); 4.13 Task-Design N/A (no new autonomous-task surface).

- **Verify-the-negative pass:** claims checked against code — composition registration (`agent-engine-adapter-composition.ts`), codex launcher no-inheritance contract (`codex-app-server-launcher.ts: environment(lease)` only), census/denied-set test existence (`test/agent-sandbox-credential-deny.test.ts`, `test/sandbox-credential-deny-runtime.test.ts`), `codex-engine` flag shape (`lib/feature-flags/server.ts`). One contradiction found and corrected in Research Reconciliation: the Dockerfile carries no Codex binary either (Stage 3 = Claude Code + LikeC4 only), so Phase 1's binary pin follows the Claude pattern, not a supposed Codex precedent.
- **Precedent diff (pattern-bound behaviors):** the adapter/launcher/lease shapes deliberately mirror the in-tree Codex precedent file-for-file (`codex-app-server-launcher.ts` → `opencode-launcher.ts`; `codex-web-runtime.ts` → `opencode-web-runtime.ts`; `codex-credential-provider.ts` → `opencode-credential-provider.ts`). One deliberate divergence: Codex's launcher has no production `environment(lease)` caller today — the OpenCode plan wires its lease builder in Phase 1 and audits it in Phase 3, closing that gap by design rather than inheriting it.
- **Post-edit self-audit:** launcher filename unified to `opencode-launcher.ts` throughout (one stray `opencode-app-server-launcher.ts` reference corrected); no other dropped-symbol references found.

## References & Research

- Eligibility spec + exploration: `knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/spec.md`, `exploration/{adr-030-amendment-draft,approach-d-routing,prerequisites,routes-v0}.md`, `vendor-confirmations/register.md`
- Brainstorm: `knowledge-base/project/brainstorms/2026-12-14-cloud-harness-sandbox-eligibility-brainstorm.md`; learning: `knowledge-base/project/learnings/2026-12-14-harness-eligibility-is-a-billing-model-matrix-not-a-vendor-list.md`
- Codebase seams: `apps/web-platform/server/agent-engine-contract.ts`, `agent-engine-adapter-composition.ts`, `codex-app-server-launcher.ts`, `codex-web-runtime.ts`, `codex-code-adapter.ts`, `agent-runner-sandbox-config.ts`, `agent-auth-env-vars.ts`, `lib/feature-flags/server.ts` (`codex-engine`)
- OpenCode CLI (verified 2026-12-14, `opencode v2.5.1`): `opencode run --help` (`-m provider/model#variant`, `--format json`, `--session`), `opencode --help` (`--standalone`), `opencode debug paths` (per-HOME XDG resolution)
- ADRs: ADR-030 (multi-tenant substrate + drafted addendum), ADR-272 (credential deny measurement), ADR-278 (egress forwarder), ADR-291 (operator-side OpenCode harness — distinct surface)
