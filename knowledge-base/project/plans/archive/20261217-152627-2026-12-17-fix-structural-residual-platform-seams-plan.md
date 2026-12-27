---
title: "fix: harden structural residual platform seams around OpenCode engine construction and dispatch"
type: fix
date: 2026-12-17
slug: fix-structural-residual-platform-seams
branch: feat-one-shot-14225-structural-residual-platform-seams
issue: 14225
closes: 14225
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# fix: harden structural residual platform seams around OpenCode engine construction and dispatch

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** Research Insights, Implementation Phases (3, 5), Risks, Exported-Seam Audit, Tasks propagation
**Research agents used:** sequential inline fallback (depth-1 planning child, no subagents spawned): repo-research-analyst lens, learnings-researcher lens, typescript-reviewer lens, code-simplicity-reviewer lens, security/architecture lens. `Reviewed-Coverage: sequential-fallback` — no independent panel claimed.

### Key Improvements
1. Closed the transport spawn-callback gap with concrete wiring details: production `createOpencodeRunTransport` takes `cwd` and constructs its own runtime launcher via the verdict-gated entry (no `launcherFor` option); only `createOpencodeRunTransportForTest` retains `launcherFor`, and the ForTest path in `opencode-web-runtime.ts` routes through it.
2. Made the wrapper evidence lookup concrete: the reviewed-evidence lookup matches the production route row by `providerId`/`modelId`/`billingModel` identity, requires a reviewed record keyed by `routeId` + dataClass, and validates the record's endpoint host against that row's `egressHosts`/`proxyBaseUrl` before returning it; absence refuses `opencode_egress_evidence_unavailable` before dispatch.
3. Added explicit TypeScript implementation conventions from `soleur:typescript-node` for the implementer: named exports only, `import type` for type-only imports, no `any` (use `unknown` at boundaries), new refusals as typed `opencodeError`/`Error` codes with messages matching the plan's literals verbatim, and `Readonly`/`readonly` on inputs.
4. Documented the deepen-pass halt-gate results and live citation checks inline so the work phase does not rediscover them.

### New Considerations Discovered
- `opencode-code-adapter.ts` production transport needs `cwd` in its options once `launcherFor` is removed (currently the runtime closure supplies `cwd` at `opencode-web-runtime.ts:299`); the production entry takes `cwd: string` and passes it to `createOpencodeRuntimeLauncher`. The ForTest entry keeps the existing `launcherFor(args, env, roots)` signature.
- `createOpencodeCodeAdapter` brand check in `createReviewedEngineAdapter` must only run for `engineId === OPENCODE_ENGINE_ID`; the existing ForTest `createOpencode: () => ({})` fixtures call `factories.opencode!()` directly (not through `createReviewedEngineAdapter`), so they remain valid.
- `opencode-route-config.ts` is dependency-free and already imported by `opencode-launcher.ts`, `opencode-web-runtime.ts`, and `opencode-code-adapter.ts`, so the shared `assertOpencodeTestEnvironment()` helper belongs there with no new server module.

## Overview

PR #14216 closed the OpenCode production-dispatch seams named in issue #14188 and, in the same review cycle, a structural-enumeration seat catalogued residual platform seams that predate the OpenCode work and apply across engines. Issue #14225 is the dedicated hardening follow-up: an exported resolver can mint a branded route verdict from any caller-supplied route table (PATH-11); the shared composition helper accepts a smuggled `opencode` factory from any internal caller (PATH-12); the launcher and binary resolver are directly callable outside the resolver-gated runtime path (PATH-13); `createReviewedEngineAdapter` still has a selection-less `registry.get` fallback (PATH-15); `dispatchBoundEngineRun` / `dispatchNewEngineRun` accept a caller-supplied adapter (PATH-16); the OpenCode dispatch wrappers treat caller-asserted `selection` / `evidence` object presence as provenance (PATH-17); and production route rows were reported as shallow-frozen (PATH-19).

This plan hardens each seam at its platform chokepoint: the production resolver mints verdicts only from the frozen production route table, the shared composition helper refuses any caller-supplied OpenCode factory while the OpenCode runtime owns OpenCode registration, spawn-capable launcher/transport entry points require a resolver-minted verdict and are not directly constructible with caller paths or spawn callbacks, adapter resolution and dispatch refuse the selection-less/caller-adapter paths for OpenCode, and OpenCode wrappers derive selection and reviewed evidence instead of trusting caller objects. PATH-19 is verified as already deep-frozen on HEAD by PR #14216 and recorded closed. Claude and Codex paths keep their existing behaviour.

Reviewed-Coverage: sequential-fallback (depth-1 planning child; plan and deepen-plan ran sequentially inline, no subagents spawned, no independent panel or domain leader claimed).

Spec lacks valid `lane:` (no `spec.md` exists for this branch) — defaulted to `cross-domain` (TR2 fail-closed).

## Research Insights

### Premise Validation (plan Phase 0.6, run inline)

- Issue #14225 verified OPEN by `gh issue view 14225 --json number,title,state,body,labels`: title `review: structural residual platform seams follow-up (PR #14216)`, labels `priority/p3-low`, `domain/engineering`, `code-review`, `type/security`.
- Cited predecessor PR #14216 verified MERGED via `gh pr view 14216 --json number,state,mergedAt,title,headRefName,baseRefName`: state MERGED, mergedAt `2026-12-15T23:36:15Z`, head `feat-one-shot-14188-opencode-production-dispatch`, base `main`; commit `8149abe1d2` is on this branch's history.
- Collision pre-check (`bash /data/git-repositories/jikig-ai/soleur/plugins/soleur/scripts/collision-precheck.sh 14225`): reported open PR #14310 naming #14225. Verified with `gh pr view 14310`: head is `feat-one-shot-14225-structural-residual-platform-seams`, i.e. this branch's own pipeline draft PR, not a foreign duplicate. Also reported two foreign `test-all.sh` processes from other worktrees; noted, not a planning blocker.
- Cited file/symbol paths verified on HEAD by direct read/grep: `resolveOpencodeRoute`, `isOpencodeRouteVerdict`, `OPENCODE_PRODUCTION_ROUTES` in `apps/web-platform/server/opencode-route-config.ts`; `composeReviewedEngineFactories` in `agent-engine-adapter-composition.ts`; `resolveOpencodeBinary`/`createOpencodeLauncher` in `opencode-launcher.ts`; `createReviewedEngineAdapter` in `agent-engine-adapter-factory.ts`; `dispatchBoundEngineRun`/`dispatchNewEngineRun` in `agent-engine-dispatch.ts`; wrappers in `opencode-conversation-dispatch.ts` / `opencode-routine-dispatch.ts`.
- Mechanism-vs-ADR check: ADR-349 (`knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`) Decision 2 makes `opencode-route-config.ts` the only path from dispatch to a provider/model and Decision 5 pins the binary; this plan enforces those decisions rather than reviving a rejected alternative. No new architectural decision is made; ADR-349 needs no amendment because the target state it records is unchanged.
- `knowledge-base/project/brainstorms/` has no recent brainstorm matching this topic (latest files are unrelated; none mention OpenCode/platform seams), so no brainstorm carry-forward applies.

### Property List (plan Phase 0.6b)

- P1 (PATH-11): a branded `OpencodeRouteVerdict` can only be minted by resolving a request against the frozen production route table in production code; no production caller can mint one from a caller-supplied table.
- P2 (PATH-12): no internal caller can register an `opencode` adapter factory through the shared composition helper; OpenCode factory registration is owned by the OpenCode runtime.
- P3 (PATH-13): no internal caller can construct a launcher, resolve a binary with an override, or build a run transport with an injected spawn/launcher callback outside the resolver-gated OpenCode runtime production path.
- P4 (PATH-15): OpenCode adapter resolution never falls back to `registry.get` without a qualified selection.
- P5 (PATH-16): OpenCode dispatch through exported caller-adapter entry points is refused; OpenCode execution flows only through the reviewed-registry adapter channel, and a factory cannot return an untrusted OpenCode adapter.
- P6 (PATH-17): OpenCode wrapper dispatch provenance is structural: selection and egress evidence are derived/resolved server-side, not trusted because a caller passed objects.
- P7 (PATH-19): production route rows are deeply immutable (array, every row, every `egressHosts` array) and tampering fails.
- P8: Claude and Codex behaviour is unchanged (their adapter, composition, dispatch, and wrapper paths behave exactly as before).
- P9: every remaining export in the touched modules is audited with an explicit disposition (closed, safe with rationale, or tracked residual) in the plan's exported-seam audit.

### Cut List (plan Phase 0.6b)

- New deep-freeze mechanism for production route rows → cut: P7 is already covered on HEAD by `Object.freeze(OPENCODE_PRODUCTION_ROUTES.map((r) => Object.freeze({ ...r, egressHosts: Object.freeze([...r.egressHosts]) })))` (`opencode-route-config.ts:203-205`) and pinned by `opencode-route-config.test.ts:90-99`; the plan verifies it and adds no duplicate freeze helper.
- Removing selection-less resolution globally in `createReviewedEngineAdapter` → cut: P4 is satisfied by an OpenCode-only refusal; removing the fallback for every engine would change Codex/legacy behaviour, violating P8.
- Branding caller-supplied selection/evidence with a public mint → cut for P6: the learning `2026-12-15-seam-closure-enumerates-every-fabrication-path.md` records that a WeakSet brand over a public mint proves only that someone called the mint; the wrappers derive selection and resolve reviewed evidence instead.
- Enabling OpenCode routes/registry/flag or adding credential/request-fact stores → cut: out of scope for this hardening follow-up; routes stay config-off, registry stays disabled, no enablement change.

### Codebase findings (sequential inline research)

- `apps/web-platform/server/opencode-route-config.ts:336-364`: `resolveOpencodeRoute(routes, request)` accepts any `readonly OpencodeRoute[]` and mints a WeakSet-registered `OpencodeRouteVerdict` (`:235-236`, `:361-363`). `enumerateOpencodeEligibility(routes, ctx)` (`:385-416`) calls it; `opencode-web-runtime.ts:231` calls it with `OPENCODE_PRODUCTION_ROUTES` in production and `options.routeTable` in test mode. Fixture callers exist in three test files (33 references across `opencode-route-config.test.ts`, `agent-engine-adapter-composition.test.ts`, `opencode-code-adapter.test.ts`).
- `apps/web-platform/server/opencode-route-config.ts:203-208`: `OPENCODE_PRODUCTION_ROUTES` freezes the outer array, every row, and every row's `egressHosts`; test `#14225 production route rows are deep-frozen (array, row, egressHosts)` at `opencode-route-config.test.ts:90-99` proves assignment throws.
- `apps/web-platform/server/agent-engine-adapter-composition.ts:11-46`: spreads `options.additionalFactories` at `:32`; the `#14228 FIX-2` comment at `:27-31` records that the composition-level OpenCode refusal was removed and the smuggled-factory refusal lives only in `opencode-web-runtime.ts:165-172` (`assertNoSmuggledOpencodeFactory`, private). `opencode-web-runtime.ts:145,161` calls it per mode; `agent-engine-adapter-composition.test.ts:61-71` currently pins that composition registers an `additionalFactories.opencode` key. `codex-web-runtime.ts:61-66` also calls composition.
- `apps/web-platform/server/agent-engine-adapter-composition.ts:19-25,41-44`: OpenCode registration consumes `opencodeTransport`, `opencodeAuth`, `opencodeVerdict`, and an overridable `createOpencode` callback; `opencode-web-runtime.ts:308-314` is the only production caller. Its `createOpencode` key is rejected in production/prepared modes by `opencode-web-runtime.ts:134-145`, allowed only in test mode.
- `apps/web-platform/server/opencode-launcher.ts:206-219`: `resolveOpencodeBinary` exported, accepts `exists` and `binaryPath` overrides; `:262-357`: `createOpencodeLauncher` exported, accepts `command`, `spawn`, `cwd`, `environment`, `buildArgs`, `endpoint`. `opencode-web-runtime.ts:269-306` builds a closure with `options.spawnImpl ?? spawn` and `resolveOpencodeBinary({ binaryPath: options.binaryPath })`; only runtime production/prepared callers use them today, plus tests (`opencode-launcher.test.ts:148-326`).
- `apps/web-platform/server/opencode-code-adapter.ts:327-499`: `createOpencodeRunTransport` exported, requires branded `verdict` + branded `sandboxConfig` but accepts `launcherFor` callback (test/runtime seam) which can spawn anything. `:502-556`: `createOpencodeCodeAdapter` exported; existing AST census in `opencode-credential-gauntlet.test.ts:235-480` restricts direct calls to `server/opencode-code-adapter.ts` and `server/agent-engine-adapter-composition.ts` (with named shape-envelope residuals). `opencode-code-adapter.test.ts` uses `resolveOpencodeRoute` with fixtures 3 times.
- `apps/web-platform/server/agent-engine-adapter-factory.ts:9-37`: when `selection` is absent it takes `registry.get(engineId)` (`:23-25`), skipping `registry.resolve` qualification (`:18-22`). `opencode-web-runtime.ts`/`agent-engine-reviewed-definitions.ts:37-62` currently keep OpenCode `enabledForNewRuns: false` / `enabledForExistingRuns: false`, so the selection-less path currently fails `engine_disabled` only because the definition is disabled today.
- `apps/web-platform/server/agent-engine-dispatch.ts:116-124`: `assertRemoteEngineEgress` requires `egress` for Codex and OpenCode; `:152-196` `dispatchBoundEngineRunFromRegistry` authorizes egress and resolves the adapter through `createReviewedEngineAdapter`; `:280-329` `dispatchBoundEngineRun` and `:446-468` `dispatchNewEngineRun` accept a caller `adapter` directly and only check `adapterEngineId` against the persisted binding when supplied; lifecycle functions `:354-444` accept caller adapters too. `opencode-conversation-dispatch.ts:235-246` and `opencode-routine-dispatch.ts:49-61` pass `factories: { opencode: factories.opencode }` and `egress: { selection: options.selection, evidence: options.evidence }`.
- `apps/web-platform/server/opencode-conversation-dispatch.ts:178-246` and `opencode-routine-dispatch.ts:21-62`: wrappers require `selection: EngineSelection` and `evidence: EngineDataEgressEvidence` from options; `agent-engine-data-egress-policy.ts:63-91` validates evidence fields but cannot attest that the caller did not fabricate them.
- Stack detectors run from the repo root: `detect-nextjs-react.sh` prints `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`; `detect-mastra.sh` prints `stack=none`; `detect-ai-chat.mjs` prints `AI_CHAT_SCREEN=no reason=no-ai-sdk`; `apps/web-platform/tsconfig.json` exists, so `soleur:typescript-node` applies.
- Functional-overlap check (`plan-functional-overlap.md`): depth-1 forbids spawning `soleur:engineering:discovery:functional-discovery`; no external artifact is a plausible dependency for an in-repo TypeScript hardening change, so the check is recorded as skipped under sequential-fallback, not silently claimed as run.
- Phase 1.7.5 open code-review overlap check: queried `gh issue list --label code-review --state open --json number,title,body --limit 200` and searched the planned file paths with `jq --arg`; zero matches (recorded under `## Open Code-Review Overlap`).
- External research decision (Phase 1.6): skipped — strong local context (ADR-349, the #14188 plan, the 2026-12-15 seam-closure learning, existing brand/ForTest patterns) and the change is confined to internal TypeScript chokepoints with no new external API or dependency.

### Deepen-Pass Verification (2026-12-17, run sequentially inline)

- Live citation checks: `git rev-parse --short 8149abe1d2` → `8149abe1d2`; `git merge-base --is-ancestor 8149abe1d2 origin/main` → exit 0 (ancestor); `gh pr view 14216 --json state,mergedAt,title` → `MERGED 2026-12-15T23:36:15Z`; `gh issue view 14228 --json number,state,title` → `CLOSED review fix-round 2: sandbox gate fail-open on absent config + brand mint hardening (PR #14216)` (code comments cite #14228 for the FIX-2 removal; the issue is the review-fix tracking issue, not a separate feature claim).
- Halt gates: `## User-Brand Impact` present with threshold `none` and the sensitive-path scope-out bullet; `## Observability` present with all 5 fields, `discoverability_test.command` starts with allowlisted `rg`, no `ssh`, finishes in milliseconds, `expected_output` literal `opencode_test_seam_forbidden`; PAT-shaped grep → no matches; `## Encryption Posture` not triggered (no persistent store or new cross-component connection named); `## Guard Contract` `python3 scripts/lint-guard-contract.py` → scanned 1 plan file, 4 guard entries, rc 0; `## Scope Check` unfenced count = 1, all asks mapped, split assessment `19 files / ~600 lines / single PR`; no new autonomous task surface (`## Task Design` not triggered); UI-surface scan → no UI files (no `.pen` required).
- Verify-the-negative sweep: read `opencode-launcher.ts` exports (`:206,262` raw entries), `agent-engine-adapter-composition.ts:32` spread, `agent-engine-adapter-factory.ts:23-25` `registry.get`, `opencode-conversation-dispatch.ts:135-246` caller selection/evidence, `opencode-code-adapter.ts:327-499` `launcherFor`, `opencode-route-config.ts:336-364` table parameter — all confirmed on HEAD; no contradicting call site found for "only `opencode-web-runtime.ts` attaches `factories.opencode`" (grep over `apps/web-platform/server` shows composition + runtime only, and composition loses its OpenCode branch in Phase 2).
- Post-edit symbol sweep: after the mechanical plan cleanup removed `agent-engine-data-egress-policy.ts` from `Files to Edit`, it no longer appears in scope/provenance items; the exported-seam audit still carries it explicitly as "Audited unchanged".

### Institutional learnings

- `knowledge-base/project/learnings/2026-12-15-seam-closure-enumerates-every-fabrication-path.md`: closing a named seam is not closing the seam class — enumerate every path to the same sink, delete injection seams at the lowest layer, require branded inputs minted privately, and runtime-reject smuggled keys (`as never`) per key with RED tests including each key alone. It also records that the structural-enumeration seat separated this issue's seams from pre-existing all-engine seams and filed #14225 rather than silently absorbing or dropping them.
- `knowledge-base/project/learnings/2026-12-16-opencode-stale-adapter-refresh.md`: a generated adapter tree is not the installed copy; guard-shaped contracts must state their residual honestly rather than overclaim.
- Existing brand/census pattern in `opencode-sandbox.ts` (private WeakSet mint + frozen products), `opencode-credential-provider.ts` (private Model-1 mint + froze at mint + importer census), `opencode-production-seams.test.ts:184-240` (ForTest symbol census over `server/` and `app/`, mint census), and `opencode-credential-gauntlet.test.ts:235-480` (AST census on direct `createOpencodeCodeAdapter` calls).

### Related issues / PRs

- Issue #14225 (this target; OPEN).
- PR #14216 (merged 2026-12-15): added deep-frozen `OPENCODE_PRODUCTION_ROUTES`, the shared route-blocker list, production seam rejection, branded sandbox/Model-1 mints, dispatch selection gating, and `#14228` follow-up fixes; its composition-level OpenCode refusal was reverted by FIX-2.
- PR #14310: this branch's own draft PR created by the pipeline (not a duplicate).
- ADR-349: OpenCode vendor-neutral sandbox engine (route-config chokepoint, pin-only binary, synthetic-only qualification).
- ADR-233: pluggable web agent engine boundary.

## Research Reconciliation — Spec vs. Codebase

| Issue/spec claim | Codebase reality on HEAD | Plan response |
|---|---|---|
| PATH-11: exported `resolveOpencodeRoute` mints branded verdicts from caller tables | Confirmed at `opencode-route-config.ts:336-364`; verdict WeakSet brand at `:235-236`, `:361-363`; production path passes `OPENCODE_PRODUCTION_ROUTES`, test paths pass fixture tables | Phase 1: production resolver takes only a request and resolves `OPENCODE_PRODUCTION_ROUTES`; table-taking core becomes module-private; test-gated `resolveOpencodeRouteForTest` + census |
| PATH-12: `composeReviewedEngineFactories` accepts smuggled opencode factories from any internal caller ("cheap chokepoint refusal may land with PR #14216 if trivial") | Current HEAD has NO composition refusal: `#14228 FIX-2` removed it and moved refusal to private `assertNoSmuggledOpencodeFactory` in `opencode-web-runtime.ts:165-172`; `agent-engine-adapter-composition.test.ts:61-71` positively pins the registration | Phase 2: move OpenCode registration into the runtime-owned composition step; shared composition refuses `additionalFactories.opencode` typed; update the #14228 test to a refusal test; keep runtime guard as defence-in-depth |
| PATH-13: direct launcher / `resolveOpencodeBinary` entry points | Confirmed exported at `opencode-launcher.ts:206,262`; runtime calls them from `opencode-web-runtime.ts:297-299`; `createOpencodeRunTransport` also accepts `launcherFor` | Phase 3: raw primitives module-private; production launcher entry requires branded verdict and pins binary/spawn internally; transport production entry removes `launcherFor` injection; `*ForTest` helpers gated + census |
| PATH-15: selection-less `createReviewedEngineAdapter` `registry.get` fallback | Confirmed at `agent-engine-adapter-factory.ts:18-25`; OpenCode definition disabled today (`agent-engine-reviewed-definitions.ts:37-62`) so the hole is latent until enablement | Phase 4: refuse selection-less resolution for `OPENCODE_ENGINE_ID` with `engine_selection_required`; selection-supplied path still runs `registry.resolve`; Claude/Codex unchanged |
| PATH-16: `dispatchBoundEngineRun` / `dispatchNewEngineRun` caller-adapter entry points | Confirmed at `agent-engine-dispatch.ts:280-329`, `:446-468`; bound lifecycle entries `:354-444` have the same shape; registry path at `:152-196` | Phase 4: brand adapters minted by `createOpencodeCodeAdapter`; refuse OpenCode persisted binding at caller-adapter entry points unless internal reviewed-registry flag is set; registry path still dispatches |
| PATH-17: wrapper selection/evidence provenance is caller-asserted presence | Confirmed: wrappers require caller `selection`/`evidence` (`opencode-conversation-dispatch.ts:178-246`, `opencode-routine-dispatch.ts:21-62`); `authorizeEngineDataEgress` validates fields but not origin | Phase 5: derive selection from persisted binding + execution kind + derived facts; resolve reviewed evidence fail-closed by resolved provider/route; drop caller selection/evidence from OpenCode wrapper options; Codex wrapper untouched |
| PATH-19: production route rows only shallow-frozen | Already deep-frozen on HEAD (`opencode-route-config.ts:203-208`; test `opencode-route-config.test.ts:90-99` asserts array, every row, and every `egressHosts` frozen and mutation throws) | Phase 1: verify existing test; record closed in audit; no new mechanism |
| Issue notes "No behaviour change for Claude/Codex" | Codex/Claude share composition, adapter factory, dispatch, and `assertRemoteEngineEgress`; tests pin their existing behaviour (`agent-engine-adapter-composition.test.ts:22-39,73-79`, `agent-engine-adapter-factory.test.ts:16-21`, `agent-engine-dispatch.test.ts:110-146,335-678`) | Every refusal is keyed on `OPENCODE_ENGINE_ID` or the existence of an `opencode` additionalFactories key only; regression tests assert Claude/Codex paths unchanged |

### Attack Surface Enumeration (security fix)

Paths to an OpenCode provider spawn or factory registration that the hardening quantifies over:

1. `createOpencodeWebEngineFactories*` production/prepared/test entries (`opencode-web-runtime.ts:318-381`) → closed by existing seam guards + Phase 1/2/3; ForTest gated by environment and import census.
2. `composeReviewedEngineFactories` with `additionalFactories.opencode` (`agent-engine-adapter-composition.ts:32`) → closed by Phase 2 refusal.
3. `resolveOpencodeRoute` with a caller route table (`opencode-route-config.ts:336`) → closed by Phase 1 production-table-only API; test helper gated.
4. `createReviewedEngineAdapter("opencode", factories)` with no selection (`agent-engine-adapter-factory.ts:23-25`) → closed by Phase 4 `engine_selection_required`; rogue factory output refused by adapter brand.
5. `dispatchBoundEngineRun` / `dispatchNewEngineRun` / bound lifecycle functions with caller adapter (`agent-engine-dispatch.ts:280,446,354-444`) → closed for OpenCode persisted bindings by Phase 4 reviewed-path guard.
6. `dispatchBoundEngineRunFromRegistry` / `dispatchConversationEngineRun` / `dispatchRoutineEngineRun` with caller `factories: { opencode: rogue }` and caller `egress` → adapter brand refusal (Phase 4) plus wrapper provenance derivation (Phase 5) for the OpenCode wrappers; registry selection remains the gate.
7. `createOpencodeLauncher` / `resolveOpencodeBinary` direct calls (`opencode-launcher.ts:206,262`) → raw primitives module-private; production entry requires branded verdict (Phase 3).
8. `createOpencodeRunTransport` with caller `launcherFor` (`opencode-code-adapter.ts:327-499`) → production entry wires the runtime launcher itself; `launcherFor` only on ForTest-gated entry (Phase 3).
9. Pure/no-spawn helpers (`createOpencodeTenantRoots`, `eraseOpencodeTenantRoots`, `buildOpencodeRunArgs`, `buildOpencodeEnvironment`, `buildOpencodeSandboxConfig`, `createOpencodeAuthBoundary`, `assertOpencodeEndpoint`, decision-event/predicate helpers) → audited in `## Exported-Seam Audit`; no provider spawn path, erase carries containment checks; left exported per the audit rationale.
10. Claude/Codex paths → deliberately unchanged; regression tests pin it.

## Proposed Solution

### Implementation Phases

#### Phase 1 — Route-verdict provenance and deep-freeze verification (PATH-11, PATH-19)

- In `apps/web-platform/server/opencode-route-config.ts`, split the resolver:
  - Module-private `resolveOpencodeRouteFromTable(routes, request)` holds the existing matching + blocker logic and verdict mint (WeakSet add stays module-private).
  - Public `resolveOpencodeRoute(request: OpencodeRouteRequest): OpencodeRouteResolution` resolves only against frozen `OPENCODE_PRODUCTION_ROUTES`; no routes parameter exists on the production API.
  - Export a test-env-gated `resolveOpencodeRouteForTest(routes, request)` that calls `assertOpencodeTestEnvironment()` (test-environment check shared from `opencode-route-config.ts`) before delegating to the private core; production callers fail closed outside `VITEST`/`NODE_ENV=test`.
  - Keep `enumerateOpencodeEligibility(routes, ctx)` signature for the read-only settings projection (`app/api/dashboard/settings/agent-engine/route.ts:54-60` passes `OPENCODE_PRODUCTION_ROUTES`) but implement it through the private core so it mints no returned verdict; record in the audit as no-spawn/read-only.
- In `apps/web-platform/server/opencode-web-runtime.ts`, call `resolveOpencodeRoute(request)` in production/prepared modes and `resolveOpencodeRouteForTest(options.routeTable ?? OPENCODE_PRODUCTION_ROUTES, request)` in test mode (the ForTest entry already asserts the test environment at `:330-335,374-381`).
- Migrate fixture calls in `opencode-route-config.test.ts`, `agent-engine-adapter-composition.test.ts`, and `opencode-code-adapter.test.ts` to `resolveOpencodeRouteForTest`; add a production-call RED test proving a fixture table yields a denied/typed failure rather than a branded verdict, and a census test that `resolveOpencodeRouteForTest` is referenced only by tests and `opencode-route-config.ts`.
- Verify PATH-19 by running the existing deep-freeze test; add no new freeze helper. If any new route row lands, its `egressHosts` must go through the existing frozen map.

#### Phase 2 — Composition chokepoint and runtime-owned OpenCode registration (PATH-12)

- In `apps/web-platform/server/agent-engine-adapter-composition.ts`:
  - Refuse any `OPENCODE_ENGINE_ID` own key in `options.additionalFactories` (typed `opencodeError(..., "opencode_test_seam_forbidden")`) before spreading or constructing any factory, for every caller (including `codex-web-runtime.ts` and future engines). `additionalFactories` entries for other engine ids continue to register as today.
  - Move OpenCode branch out of the shared helper: remove the `opencodeTransport` / `opencodeAuth` / `opencodeVerdict` / `createOpencode` parameters and registration from `composeReviewedEngineFactories`, so shared composition only constructs Claude, Codex, and additive non-OpenCode factories.
- In `apps/web-platform/server/opencode-web-runtime.ts`, construct the OpenCode factory in a runtime-local composition step after `assertNoProductionTestSeams` + `resolveOpencodeRoute` succeed: start from `composeReviewedEngineFactories({ additionalFactories: options.additionalFactories })` and attach `factories.opencode = () => create(transport, createOpencodeAuthBoundary(auth))`, where `create` is `options.createOpencode ?? createOpencodeCodeAdapter` (the override stays reachable only through ForTest-gated modes). This makes "constructed by the OpenCode runtime" structural: only `opencode-web-runtime.ts` can register an `opencode` factory.
- Keep the runtime's `assertNoSmuggledOpencodeFactory` as defence-in-depth (it runs before composition in every mode) and add a matching runtime test for the direct-composition refusal.
- Update `agent-engine-adapter-composition.test.ts`: replace the `#14228` positive registration test with a refusal test for `additionalFactories: { opencode: ... }`, move OpenCode verdict/transport/auth composition assertions to a runtime-owned test (`opencode-production-seams.test.ts` or `opencode-web-runtime.test.ts`), and keep the Claude/Codex composition tests green unchanged.

#### Phase 3 — Launcher, binary, and transport entry-point closure (PATH-13)

- In `apps/web-platform/server/opencode-launcher.ts`:
  - Make `resolveOpencodeBinary` and `createOpencodeLauncher` module-private (`function`, not exported); keep `createOpencodeTenantRoots`, `eraseOpencodeTenantRoots`, `buildOpencodeRunArgs`, `buildOpencodeEnvironment`, `opencodeTenantSegment`, live-run registry functions, and exported types as audited no-spawn helpers.
  - Export one production launcher entry `createOpencodeRuntimeLauncher(options: { verdict: OpencodeRouteVerdict; cwd: string; environment: () => Record<string, string>; buildArgs: () => readonly string[]; onDiagnostic?: (error: unknown) => void }): OpencodeLauncher`. It asserts the branded verdict via `assertOpencodeRouteVerdict`, resolves the pinned `OPENCODE_BINARY_PATH` with no override, and calls the private launcher with the real `child_process.spawn` and no injected spawn; no `command`/`binaryPath`/`spawn`/`exists` options exist on the production entry.
  - Export test-env-gated `resolveOpencodeBinaryForTest` and `createOpencodeLauncherForTest` (call `assertOpencodeTestEnvironment()`; retain the current option surface for launcher unit tests) with a comment naming them ForTest; extend the import census in `opencode-production-seams.test.ts` so these symbols are referenced only in `test/` and `opencode-launcher.ts`.
- In `apps/web-platform/server/opencode-code-adapter.ts`:
  - Split `createOpencodeRunTransport`: production `createOpencodeRunTransport(options)` requires the branded `verdict`, branded `sandboxConfig`, and `cwd: string`; it constructs the launcher itself through `createOpencodeRuntimeLauncher` per spawn (passing `cwd`, the callback args/env, and deriving the verdict route endpoint allowlist when `proxyBaseUrl` exists), and has NO `launcherFor` option. Export a test-env-gated `createOpencodeRunTransportForTest` that retains the current `launcherFor(args, env, roots)` seam for `opencode-code-adapter.test.ts` and the runtime ForTest path.
  - Brand adapters minted by `createOpencodeCodeAdapter` in a module-private WeakSet and export `isOpencodeCodeAdapter(value): boolean`; the adapter factory/dispatch check this brand for OpenCode (Phase 4).
- In `apps/web-platform/server/opencode-web-runtime.ts`:
  - Replace the local `spawnFn`/`launcherFor` closure (`:269-306`) with the production transport entry on production/prepared modes; keep `options.transport`, `options.binaryPath`, `options.spawnImpl`, `options.createOpencode` reachable only in test mode and route the test mode through the `*ForTest` launcher/transport helpers. Move the node `spawn` import out of runtime into the test helper path or launcher module as appropriate so the production path has one spawn site.
  - Update `opencode-web-runtime.test.ts` TD-F01/TD-R2-01 fixtures (which inject `binaryPath`/`spawnImpl` in ForTest mode) to keep working through the ForTest helper, and `opencode-launcher.test.ts` imports to `*ForTest`.
- Extend the census test to assert the raw launcher/binary symbols are not exported from `opencode-launcher.ts` (source regex: `^function resolveOpencodeBinary` / `^function createOpencodeLauncher` with no `export`) and that `createOpencodeRunTransport` production options type has no `launcherFor` property.

#### Phase 4 — Adapter factory and dispatch channel hardening (PATH-15, PATH-16)

- In `apps/web-platform/server/agent-engine-adapter-factory.ts`:
  - When `selection` is absent and `engineId === OPENCODE_ENGINE_ID`, throw coded `opencodeError("engine_selection_required", "opencode_adapter_selection_required")` before the `try`/`registry.get`; the untrusted-adapter refusal uses `opencodeError("opencode_adapter_untrusted", "opencode_adapter_untrusted")`.
  - When `engineId === OPENCODE_ENGINE_ID`, after `factory()` runs require `isOpencodeCodeAdapter(adapter)`; otherwise throw `new Error("opencode_adapter_untrusted")` (also rethrown verbatim). Claude/Codex paths never hit either check.
- In `apps/web-platform/server/agent-engine-dispatch.ts`:
  - Add a single internal guard `assertReviewedChannelForOpenCode(bindingEngineId, viaReviewedRegistry)`: if `bindingEngineId === OPENCODE_ENGINE_ID && !viaReviewedRegistry`, throw `opencodeError("OpenCode dispatch requires the reviewed registry channel", "opencode_dispatch_requires_registry")`.
  - `dispatchBoundEngineRunFromRegistry` (`:152-196`) keeps calling `createReviewedEngineAdapter` then calls a module-private `dispatchBoundEngineRunInternal(..., viaReviewedRegistry: true)`; exported `dispatchBoundEngineRun` calls the internal with `false` so an OpenCode persisted binding is refused after load and before adapter start; `dispatchNewEngineRun` refuses when `options.binding.engineId === OPENCODE_ENGINE_ID` before binding and inherits the persisted-binding check through the internal call. All bound lifecycle exports (`cancelBoundEngineRun`, `reconcileBoundEngineRun`, `continueBoundEngineRun`, `resumeBoundEngineRun`, `respondToApprovalBoundEngineRun`, `eraseBoundEngineRun`) check the loaded binding through the same guard with `viaReviewedRegistry: false` (no reviewed lifecycle channel exists today; documented in the audit).
  - Add tests in `agent-engine-dispatch.test.ts`: caller-adapter `dispatchBoundEngineRun` / `dispatchNewEngineRun` / `continueBoundEngineRun` on an OpenCode binding reject typed with `opencode_dispatch_requires_registry` and adapter methods are not called; registry path for a qualified OpenCode binding still reaches `start` (existing tests updated if needed); Claude/Codex caller-adapter tests continue unchanged.

#### Phase 5 — Wrapper provenance derivation (PATH-17)

- In `apps/web-platform/server/opencode-conversation-dispatch.ts`:
  - Remove caller-supplied `selection` and `evidence` fields from `OpencodeConversationDispatchOptions`; preserve `registry` optional override. The reviewed-evidence lookup (`resolveReviewedOpencodeEgressEvidence`) and its test-env-gated `resolveReviewedOpencodeEgressEvidenceForTest` helper live in `opencode-egress-evidence.ts` (review fix: importable/mockable independently of the wrapper module) and are shared with the routine wrapper; `agent-engine-data-egress-policy.ts` is unchanged.
  - Derive `EngineSelection` inside the wrapper after `readOpencodePersistedBinding` + `prepareOpencodeRuntimeForBinding`: `engineId: OPENCODE_ENGINE_ID`, `authMode: binding.authMode`, `operation: "existing-run"`, `workflow: "conversation"`, `dataClass: runtime.dataClass ?? "synthetic"`, `requiredCapabilities: []`, `now: Date.now()`. The derived object is constructed inside the module and passed directly to `dispatchConversationEngineRun`; callers have no selection object to assert.
  - Resolve egress evidence via a generic reviewed-evidence lookup `resolveReviewedOpencodeEgressEvidence({ providerId, modelId, authMode, dataClass })` in `opencode-egress-evidence.ts`: match the production route row through the shared `matchesOpencodeRouteIdentity` predicate from `opencode-route-config.ts`, then look up a reviewed evidence record keyed by the matched `routeId` + `dataClass`, validating the record's endpoint host against that row's `egressHosts` (or `proxyBaseUrl` host for proxy shape) and the required vendor-DPA/transfer/deletion fields; if no row or reviewed record exists, throw typed `opencode_egress_evidence_unavailable` before dispatch. No production table entries have reviewed evidence yet (all routes config-off), so production fails closed as today; tests use the module-scoped `resolveReviewedOpencodeEgressEvidenceForTest` fixture helper (census-pinned to tests) or mock the lookup module to assert call-site identity.
  - Keep `dispatchConversationEngineRun` egress authorization unchanged for Claude/Codex.
- In `apps/web-platform/server/opencode-routine-dispatch.ts`: mirror the removal/derivation with `workflow: "routine"` and the routine repository binding; import the shared lookup helper.
- Update `opencode-conversation-dispatch.test.ts` and `opencode-routine-dispatch.test.ts` fixtures: remove caller `selection`/`evidence`, use `resolveReviewedOpencodeEgressEvidenceForTest` or a test-mode runtime path, add RED tests that a route without reviewed evidence fails closed before dispatch, and test that a persisted binding with mismatched authMode/execution kind refuses typed. Existing mismatch tests (`opencode_binding_mismatch`, `opencode_cap_check_failed`, `opencode_test_seam_forbidden`, `opencode_route_unavailable`) remain and pass.
- Codex wrapper `codex-conversation-dispatch.ts` and its tests are untouched.

#### Phase 6 — Exported-seam audit and verification

- Complete the `## Exported-Seam Audit` table (below) against the final diff: every exported value/function/type from the touched modules has a disposition.
- Run from `apps/web-platform/`:
  - `npm run typecheck` (package script `tsc --noEmit`, see `apps/web-platform/package.json`)
  - Targeted vitest run for the affected suites: `opencode-route-config.test.ts`, `agent-engine-adapter-composition.test.ts`, `opencode-production-seams.test.ts`, `opencode-web-runtime.test.ts`, `opencode-launcher.test.ts`, `opencode-code-adapter.test.ts`, `opencode-credential-gauntlet.test.ts`, `agent-engine-adapter-factory.test.ts`, `agent-engine-dispatch.test.ts`, `opencode-conversation-dispatch.test.ts`, `opencode-routine-dispatch.test.ts`, `codex-web-runtime.test.ts`, `codex-conversation-dispatch.test.ts`, `codex-routine-dispatch.test.ts`.
  - `python3 scripts/lint-guard-contract.py` from repo root (plan guard contract validity).
- Confirm no changes to Claude/Codex source files (`git diff --name-only` contains no `claude-code-*`/`codex-*` server modules; tests only untouched except if shared runner imports change).

## Files to Edit

| Path | Reason | Phase |
|---|---|---|
| `apps/web-platform/server/opencode-route-config.ts` | Production-table-only `resolveOpencodeRoute`, private core, test-gated fixture resolver, shared test-env assertion helper | 1 |
| `apps/web-platform/server/agent-engine-adapter-composition.ts` | Refuse `additionalFactories.opencode` typed; remove OpenCode branch from shared composition | 2 |
| `apps/web-platform/server/opencode-web-runtime.ts` | Runtime-owned OpenCode factory registration; production resolver/transport/launcher entries; test-mode ForTest branches | 1, 2, 3 |
| `apps/web-platform/server/opencode-launcher.ts` | Private raw `resolveOpencodeBinary`/`createOpencodeLauncher`; verdict-requiring `createOpencodeRuntimeLauncher`; ForTest-gated helpers | 3 |
| `apps/web-platform/server/opencode-code-adapter.ts` | Production transport entry without `launcherFor`; ForTest transport helper; `createOpencodeCodeAdapter` WeakSet brand + `isOpencodeCodeAdapter` predicate | 3, 4 |
| `apps/web-platform/server/agent-engine-adapter-factory.ts` | OpenCode selection-less refusal; OpenCode adapter brand check | 4 |
| `apps/web-platform/server/agent-engine-dispatch.ts` | Internal reviewed-channel flag; refuse OpenCode persisted binding at caller-adapter dispatch and bound lifecycle entries | 4 |
| `apps/web-platform/server/opencode-conversation-dispatch.ts` | Derive `EngineSelection`; replace caller evidence with reviewed-evidence lookup; drop caller selection/evidence fields | 5 |
| `apps/web-platform/server/opencode-routine-dispatch.ts` | Mirror selection/evidence derivation | 5 |
| `apps/web-platform/test/opencode-route-config.test.ts` | Migrate fixture resolver calls to ForTest helper; production refusal rows; deep-freeze test stays | 1 |
| `apps/web-platform/test/agent-engine-adapter-composition.test.ts` | Flip `#14228` registration test to refusal; move OpenCode branch tests; keep Claude/Codex assertions | 1, 2 |
| `apps/web-platform/test/opencode-production-seams.test.ts` | New refusal matrix rows; ForTest/helper import census; raw export-census assertions | 1-4 |
| `apps/web-platform/test/opencode-web-runtime.test.ts` | ForTest helper migration for `binaryPath`/`spawnImpl`/`createOpencode`; runtime-owned composition assertions | 1-3 |
| `apps/web-platform/test/opencode-launcher.test.ts` | Import `resolveOpencodeBinaryForTest` / `createOpencodeLauncherForTest`; production launcher entry tests | 3 |
| `apps/web-platform/test/opencode-code-adapter.test.ts` | Migrate fixture resolver calls; transport production/ForTest split; adapter brand test | 1, 3, 4 |
| `apps/web-platform/test/agent-engine-adapter-factory.test.ts` | Selection-less OpenCode refusal; untrusted adapter refusal; Claude/Codex regressions | 4 |
| `apps/web-platform/test/agent-engine-dispatch.test.ts` | Caller-adapter OpenCode refusal rows; registry path control; Claude/Codex regressions | 4 |
| `apps/web-platform/test/opencode-conversation-dispatch.test.ts` | Remove caller selection/evidence; derived provenance + missing-reviewed-evidence refusal rows | 5 |
| `apps/web-platform/test/opencode-routine-dispatch.test.ts` | Mirror conversation wrapper provenance rows | 5 |

## Files to Create

Review fix adds one server leaf module `apps/web-platform/server/opencode-egress-evidence.ts` (reviewed-evidence lookup/types, split from the wrapper module so tests can mock the lookup without mocking the wrapper) and one test-only helper `apps/web-platform/test/helpers/opencode-test-env.ts` (centralizes VITEST/NODE_ENV save-restore). All other server changes land in existing modules and all other tests extend existing suites.

## Exported-Seam Audit

Every exported value/function/type from the touched modules, with disposition (final implementation must match this table; the implementer updates a row only with a recorded reason):

| Module | Export | Disposition |
|---|---|---|
| `agent-engine-adapter-composition.ts` | `composeReviewedEngineFactories` | Hardened (Phase 2): refuses `additionalFactories.opencode`; Claude/Codex/additional non-OpenCode keys unchanged. Caller-supplied `createClaude`/`createCodex` remain a pre-existing all-engine seam, out of #14225 scope by "No behaviour change for Claude/Codex" — audited residual, not introduced here |
| `agent-engine-adapter-factory.ts` | `createReviewedEngineAdapter`, `EngineAdapterFactory`, `ReviewedEngineRegistry` | Hardened (Phase 4) for OpenCode selection-less + untrusted adapter with coded errors `opencode_adapter_selection_required` / `opencode_adapter_untrusted`; brand predicate imported from dependency-free `opencode-route-config.ts`; types unchanged; non-OpenCode selection-less fallback audited residual by #14225's "No behaviour change for Claude/Codex" |
| `agent-engine-dispatch.ts` | `dispatchBoundEngineRunFromRegistry`, `dispatchConversationEngineRun`, `dispatchRoutineEngineRun` | Kept as reviewed-registry channel (egress + selection + adapter brand); caller-supplied `factories` map cannot execute a rogue OpenCode adapter because `isOpencodeCodeAdapter` brand is required and its sole mint is censused; caller references to all three entries are confined by a server+app source census to the engine wrappers (review fix) |
| `agent-engine-dispatch.ts` | `dispatchBoundEngineRun`, `dispatchNewEngineRun`, `cancelBoundEngineRun`, `continueBoundEngineRun`, `reconcileBoundEngineRun`, `resumeBoundEngineRun`, `respondToApprovalBoundEngineRun`, `eraseBoundEngineRun` | Hardened (Phase 4) for OpenCode persisted bindings: refused unless internal reviewed-registry flag; Claude/Codex unchanged. **Intentional residual (CTO 2026-12-17 + review DI-1/DI-4):** bound lifecycle refusal also blocks OpenCode cancel/erase while flag-OFF; a reviewed OpenCode lifecycle/erase channel is an explicit enablement blocker alongside #9773 Stage 1, and all six lifecycle refusals are pinned by tests |
| `agent-engine-dispatch.ts` | `engineEgressEvidenceError`, `EngineEgressEvidenceError` | Pure error constructor; safe |
| `opencode-route-config.ts` | `resolveOpencodeRoute` | Hardened (Phase 1): production-table-only; no routes parameter (AST contract pins one non-optional parameter) |
| `opencode-route-config.ts` | `resolveOpencodeRouteForTest` | New test-env-gated fixture resolver; census-pinned to tests and the runtime test-mode branch (no other server/app reference); fails closed outside test env |
| `opencode-route-config.ts` | `enumerateOpencodeEligibility` | Read-only eligibility rows; no verdict escape; settings route passes production table; safe (audited) |
| `opencode-route-config.ts` | `OPENCODE_PRODUCTION_ROUTES` | Deep-frozen and test-pinned (PATH-19 verified closed) |
| `opencode-route-config.ts` | `OPENCODE_ENGINE_ID`, `OPENCODE_BINARY_VERSION`, `OPENCODE_BINARY_SHA256`, `OPENCODE_BINARY_PATH`, `OPENCODE_SUBSCRIPTION_PROVIDER_IDS`, `OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS`, `OPENCODE_RESERVED_ENV_VARS`, types | Constants/types; safe |
| `opencode-route-config.ts` | `matchesOpencodeRouteIdentity`, `assertOpencodeAuthMode` | Shared route-identity and auth-mode predicates used by resolver/runtime/evidence/lookup; pure; safe |
| `opencode-route-config.ts` | `brandOpencodeCodeAdapter`, `isOpencodeCodeAdapter`, `opencodeProxyEndpoint` | Adapter brand lives in the dependency-free leaf so generic factory importers do not pull the OpenCode launcher graph; `brandOpencodeCodeAdapter` is census-confined to `opencode-code-adapter.ts`, predicate exported for factory/wrappers/tests; proxy endpoint mapping shared by production and ForTest launcher paths |
| `opencode-route-config.ts` | `isOpencodeRouteVerdict`, `assertOpencodeRouteVerdict`, `isSubscriptionProvider`, `isFixtureOpencodeModelId`, `normalizeOpencodeProviderId`, `opencodeError`, `isOpencodeCodedError`, `buildOpencodeRouteDecisionEvent`, `assertOpencodeEndpoint` | Pure predicates/checks/error builders; no construction or spawn; safe |
| `opencode-route-config.ts` | `assertOpencodeTestEnvironment` | Shared VITEST/NODE_ENV=test gate for every ForTest helper; throws typed `opencode_test_seam_forbidden` in production; safe (audited) |
| `opencode-launcher.ts` | `createOpencodeRuntimeLauncher` | New production launcher entry (Phase 3): requires resolver-minted verdict; pinned binary + internal spawn; endpoint derived from the verdict route; no path/spawn override; caller references censused to the transport |
| `opencode-launcher.ts` | `resolveOpencodeBinaryForTest`, `createOpencodeLauncherForTest` | New test-env-gated helpers; census-pinned to tests; raw primitives no longer exported |
| `opencode-launcher.ts` | `createOpencodeTenantRoots`, `eraseOpencodeTenantRoots`, `opencodeTenantSegment` | No-spawn tenant filesystem helpers with traversal/realpath containment on erase; needed by sandbox/adapter/dispatch; safe with named residual: `eraseOpencodeTenantRoots` has path containment but no caller-workspace authorization check (review DI-3; enablement-time hardening) |
| `opencode-launcher.ts` | `buildOpencodeRunArgs`, `buildOpencodeEnvironment`, `OPENCODE_PROXY_PLACEHOLDER`, live-run registry functions, types | Pure argv/env builders and run-registry bookkeeping; no spawn; safe (audited) |
| `opencode-code-adapter.ts` | `createOpencodeRunTransport` | Hardened (Phase 3): production entry enforces branded verdict at construction + branded sandbox + required cwd (typed `opencode_launcher_cwd_unconfigured` when absent), internally wires runtime launcher; no `launcherFor` |
| `opencode-code-adapter.ts` | `createOpencodeRunTransportForTest`, `OpencodeRunTransportForTestOptions` | New test-env-gated transport entry retaining `launcherFor` for fixtures; census-pinned to tests |
| `opencode-code-adapter.ts` | `createOpencodeCodeAdapter`, `isOpencodeCodeAdapter` (re-export) | Adapter brand (Phase 4) lives in dependency-free `opencode-route-config.ts`; producer remains exported but AST census over all production roots confines direct calls to adapter + runtime modules; brand check closes rogue factory output |
| `opencode-code-adapter.ts` | `createOpencodeAuthBoundary`, `runWithOpencodeRecovery`, `sanitizeOpencodeError`, `validateOpencodeEvent`, `translateOpencodeRunStream`, `createOpencodeRunTransport` types, constants | Pure/validation/translation/auth-boundary helpers; no spawn; safe (audited) |
| `opencode-web-runtime.ts` | `createOpencodeWebEngineFactories`, `createOpencodeWebEngineFactoriesForBinding`, `createOpencodeWebEngineFactoriesForBindingPrepared` | Expected production chokepoint; seam guards + production resolver + runtime-owned OpenCode factory registration (`factories.opencode` attached only here); safe (audited) |
| `opencode-web-runtime.ts` | `createOpencodeWebEngineFactoriesForTest`, `createOpencodeWebEngineFactoriesForBindingForTest` | Test-env gated; existing import census extended |
| `opencode-web-runtime.ts` | `OpencodeWebRuntimeOptions`, `OpencodeWebRuntimeInternalOptions`, `OpencodeWebRuntimePreparedOptions`, `OpencodeWebBinding` | Types; production option types carry no transport/binary/spawn/createOpencode/provider fields; safe |
| `opencode-conversation-dispatch.ts` / `opencode-routine-dispatch.ts` | `dispatchOpencodeConversationRun`, `dispatchOpencodeRoutineRun` | Hardened (Phase 5): derive selection/evidence through shared `buildOpencodeWrapperProvenance`; drop caller provenance fields; AST interface check rejects optional fields. `dataClass` defaults synthetic only while qualification is synthetic-only; persisting explicit dataClass before customer routes is an enablement blocker (review DI-2) |
| `opencode-conversation-dispatch.ts` | `deriveOpencodeRequestFacts`, `deriveOpencodeDenyReadRoots`, `prepareOpencodeRuntimeForBinding`, `readOpencodePersistedBinding` (narrows `authMode` via `assertOpencodeAuthMode`), `buildOpencodeWrapperProvenance`, `OpencodeWrapperProvenanceInput`, `OpencodeWrapperProvenance`, `OpencodeDispatchRuntimeOptions`, options types | Derived facts/binding/provenance helpers (no spawn); imports the fail-closed lookup from `opencode-egress-evidence.ts` below; safe (audited) |
| `opencode-egress-evidence.ts` | `resolveReviewedOpencodeEgressEvidence`, `resolveReviewedOpencodeEgressEvidenceForTest`, `ReviewedOpencodeEgressEvidenceInput`, `ReviewedOpencodeEgressRecord` | New leaf module for the fail-closed reviewed-evidence lookup using the shared route-identity predicate; ForTest helper environment-gated and census-pinned; production catalog empty/fail-closed; safe (audited) |
| `opencode-conversation-dispatch.ts` (re-export of `opencode-sandbox.ts`) | `buildOpencodeSandboxConfig` | Branded sandbox brand-mint helper: cannot brand an arbitrary look-alike and derives deny-read roots itself; direct use to pair an arbitrary tenantKey with a production transport still requires a resolver-minted production-table-only verdict (currently unmintable while all routes are non-CONFIRMED); cross-tenant direct construction after route confirmation is a named tracked residual to revisit at enablement (CTO ruling 2026-12-17) |
| `agent-engine-data-egress-policy.ts` | `authorizeEngineDataEgress`, evidence/decision types | Audited unchanged: wrapper passes derived/reviewed evidence; validation fields already enforce endpoint allowlist/data class/DPA/deletion/approval; Codex/Claude consumers unchanged; no edit in this plan |

## Alternative Approaches Considered

| Approach | Why not chosen |
|---|---|
| Keep `resolveOpencodeRoute(routes, request)` and validate `routes === OPENCODE_PRODUCTION_ROUTES` at runtime | Leaves a route-table parameter on the production API and a comparison site that becomes the next seam; test fixtures still need a bypass, which would be a boolean/identity check harder to audit than a distinct test-gated function |
| Restore the #14216 composition-only refusal (`opencode` key check) while keeping the OpenCode branch inside `composeReviewedEngineFactories` | Leaves `opencodeTransport`/`opencodeAuth`/`opencodeVerdict`/`createOpencode` parameters on the shared helper, so any internal caller with a verdict (including a future production verdict from an enabled route) could register its own OpenCode transport/auth. Moving registration into the runtime closes both the key and the branch |
| Add a branded `verdict` parameter to the existing exported `createOpencodeLauncher` / `resolveOpencodeBinary` | Keeps exported primitives with binary/spawn overrides reachable to any caller who can produce a branded verdict; module-private core + one verdict-requiring runtime entry is the lowest layer that cannot be bypassed |
| Remove selection-less fallback in `createReviewedEngineAdapter` for all engines | Changes Codex/Claude qualification semantics (P8 forbids); OpenCode-only refusal satisfies PATH-15 without behaviour change for Claude/Codex |
| WeakSet-brand caller-supplied `selection`/`evidence` with a public mint in the wrappers | A public mint proves only "someone called the mint"; the wrappers can derive selection structurally and resolve evidence fail-closed from a reviewed record instead |
| Build a production reviewed-evidence catalog now | No route is CONFIRMED (all config-off) and no vendor evidence record exists for OpenCode routes; the lookup fails closed with `opencode_egress_evidence_unavailable` until a reviewed record is authored in the enablement PR, matching the flag-OFF posture |
| Add a new deep-freeze helper for PATH-19 | Already landed on HEAD in PR #14216; duplicate machinery would add no property (cut in Phase 0.6b) |

## User-Brand Impact

- **If this lands broken, the user experiences:** OpenCode construction/dispatch remains fail-closed (as intended while config-off) and Claude/Codex runs would be affected only if a shared chokepoint regression leaked into their paths; guard tests pin Claude/Codex composition, adapter resolution, and dispatch unchanged.
- **If this leaks, the user's [data / workflow / money] is exposed via:** an internal caller fabricating an OpenCode route verdict/factory/adapter/selection/evidence to reach a provider spawn or dispatch without the resolver, registry qualification, or sandbox gate; today the flag is OFF and every production route is non-CONFIRMED, so the exposure is a latent enablement bypass rather than a live leak.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** no user-facing surface changes and OpenCode stays unreachable (flag OFF, registry disabled, routes config-off), while Claude/Codex paths are behaviour-preserved; hardening only removes internal fabrication capabilities.
- **Scope-out override (sensitive path):** `threshold: none, reason: hardening removes internal fabrication capabilities only; no user-facing behaviour changes and OpenCode remains flag-OFF/disabled, with Claude/Codex paths explicitly regression-tested unchanged.`

## Observability

```yaml
liveness_signal:
  what: CI-selected unit suites (opencode-production-seams.test.ts, opencode-route-config.test.ts, agent-engine-dispatch.test.ts, agent-engine-adapter-composition.test.ts, agent-engine-adapter-factory.test.ts, opencode-launcher.test.ts, opencode-conversation-dispatch.test.ts, opencode-routine-dispatch.test.ts) exercise every refusal path and the Claude/Codex regression controls
  cadence: per push and pull request in the required web-platform test lane
  alert_target: GitHub PR required check failure and CI notification to the operator
  configured_in: apps/web-platform/test/opencode-production-seams.test.ts and apps/web-platform/package.json test:ci script
error_reporting:
  destination: Sentry web-platform project via SENTRY_DSN through warnSilentFallback for opencode-harness feature events; typed coded errors surface as test/CI failures in-process
  fail_loud: typed refusal codes opencode_test_seam_forbidden, opencode_route_verdict_invalid, opencode_adapter_selection_required (message engine_selection_required), opencode_adapter_untrusted, opencode_dispatch_requires_registry, opencode_launcher_cwd_unconfigured, opencode_auth_mode_invalid, opencode_egress_evidence_unavailable throw before construction/spawn and fail the asserting test or caller
failure_modes:
  - mode: a caller-supplied OpenCode factory or route table is accepted again at composition or resolver
    detection: mutation tests in opencode-production-seams.test.ts and opencode-route-config.test.ts drive RED on restored parameters/keys; production resolver test with fixture table denies
    alert_route: required CI check failure on the PR and Sentry opencode-harness warning if a runtime path reaches the refusal
  - mode: selected adapter or dispatch entry bypasses reviewed registry / brand check for OpenCode
    detection: agent-engine-adapter-factory.test.ts selection-less and untrusted-adapter rows plus agent-engine-dispatch.test.ts caller-adapter refusal rows
    alert_route: required CI check failure; typed error code recorded in dispatch observability failureClass when thrown in production
  - mode: wrapper accepts caller-asserted selection or evidence and dispatches without reviewed evidence
    detection: opencode-conversation-dispatch.test.ts and opencode-routine-dispatch.test.ts missing-reviewed-evidence rows plus removal of caller selection/evidence fields
    alert_route: required CI check failure; opencode_egress_evidence_unavailable thrown before dispatch
  - mode: production route rows or egressHosts become mutable
    detection: opencode-route-config.test.ts deep-freeze row (#14225) iterates every row and egressHosts
    alert_route: required CI check failure
logs:
  where: GitHub Actions PHP/JS test logs for the required web-platform test lane; Sentry web-platform issues for runtime opencode-harness warnings
  retention: GitHub Actions run logs per repository retention; Sentry event retention per project settings
discoverability_test:
  command: rg -n opencode_test_seam_forbidden apps/web-platform/server/opencode-web-runtime.ts apps/web-platform/server/agent-engine-adapter-composition.ts
  expected_output: opencode_test_seam_forbidden
```

## Guard Contract

### Guard 1 — OpenCode route-verdict and factory-composition chokepoint

**Property.** In production code no caller can mint a branded OpenCode route verdict from a caller-supplied route table or register an OpenCode adapter factory through the shared composition helper.

**Assembly.** The chokepoints are the single public resolver `resolveOpencodeRoute(request)` in `opencode-route-config.ts` (resolves only `OPENCODE_PRODUCTION_ROUTES`; private `resolveOpencodeRouteFromTable`), the shared `composeReviewedEngineFactories` in `agent-engine-adapter-composition.ts` (refuses `additionalFactories.opencode` by key before spread), and the runtime-owned registration in `opencode-web-runtime.ts` (the only module that attaches `factories.opencode`). Test-only escapes are `resolveOpencodeRouteForTest` and the existing `*ForTest` factories, gated by `assertOpencodeTestEnvironment` and covered by an import census over `server/` and `app/`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reintroduce a `routes` parameter on public `resolveOpencodeRoute` and pass a fixture table from `server/` | Production resolver fixture-table row in `opencode-route-config.test.ts` fails / typed refusal test reds |
| 2 | Delete the `additionalFactories.opencode` refusal in `composeReviewedEngineFactories` while leaving other guards intact | `agent-engine-adapter-composition.test.ts` direct-composition refusal row reds while Claude/Codex composition rows stay green |
| 3 | Guard dispatch mutation: make the refusal check read `additionalFactories.opencode` only on an empty object so the guard reports zero keys checked | A second-member row supplies one compliant non-opencode key first and an `opencode` key second; refusal row reds |
| 4 | Second-member mutation: attach an OpenCode factory after registering a compliant Claude factory through the runtime composition path without the resolver verdict | `opencode-production-seams.test.ts` runtime composition refusal row reds (factory not attached) |
| 5 | Harness must-PASS: register a non-OpenCode additive factory (`grok-build`) plus Claude/Codex composition with no OpenCode inputs | `agent-engine-adapter-composition.test.ts` additive/Claude/Codex rows stay green |
| 6 | Harness RED: make the census walker skip all files (`walk` returns early) so it reports zero hits | Census own-dispatch row in `opencode-production-seams.test.ts` asserts a planted `resolveOpencodeRouteForTest` reference under `server/` is found and reds |

### Guard 2 — Launcher, binary, and transport construction chokepoint

**Property.** No production caller can construct an OpenCode launcher, resolve an overridden binary, or build a run transport with a caller-injected spawn/launcher outside the resolver-verdict-gated runtime entry.

**Assembly.** The chokepoint is the module-private launcher/binary core in `opencode-launcher.ts` reached only through `createOpencodeRuntimeLauncher` (requires `assertOpencodeRouteVerdict`, pinned `OPENCODE_BINARY_PATH`, real spawn) and the production `createOpencodeRunTransport` in `opencode-code-adapter.ts` (no `launcherFor`, branded verdict + branded sandbox). Test-only entries are `resolveOpencodeBinaryForTest`, `createOpencodeLauncherForTest`, `createOpencodeRunTransportForTest`, gated by `assertOpencodeTestEnvironment` and covered by export/census assertions scanning `opencode-launcher.ts` and `server/`/`app/`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-export `resolveOpencodeBinary` or `createOpencodeLauncher` with its current override options | Export-census row in `opencode-production-seams.test.ts` reds; launcher production test cannot pass a `binaryPath`/`spawn` option |
| 2 | Remove `assertOpencodeRouteVerdict` from `createOpencodeRuntimeLauncher` (or accept a forged verdict object) | Production launcher forged-verdict row reds typed `opencode_route_verdict_invalid` |
| 3 | Add a `launcherFor` field to the production `createOpencodeRunTransport` options and wire it to spawn | Type/source contract assertion and runtime spawn-capture row red; only ForTest entry may accept `launcherFor` |
| 4 | Guard dispatch mutation: make `assertOpencodeTestEnvironment` return instead of throwing in production so ForTest helpers are reachable | Non-test-env ForTest refusal row (existing `ForTest factories refuse outside a test environment` model) reds for the new helpers |
| 5 | Second-member mutation: add a second ForTest helper import after a compliant test-only import in `server/` | Import census row reds listing the second import site |
| 6 | Harness must-PASS: production runtime path constructs the launcher through the verdict entry in test mode with the fake process injection routed through the ForTest helper | TD-R2-01 positive control stays green (spawn occurs via injected fake process) |

### Guard 3 — OpenCode adapter and dispatch channel chokepoint

**Property.** For an OpenCode engine, adapter resolution requires a qualified selection and returns only an adapter minted by `createOpencodeCodeAdapter`; exported caller-adapter dispatch and bound-lifecycle entry points refuse a persisted OpenCode binding, and the reviewed-registry dispatch channel remains gated by selection, egress policy, the adapter brand, and a caller census.

**Assembly.** The chokepoints are `createReviewedEngineAdapter` in `agent-engine-adapter-factory.ts` (OpenCode selection-less throws coded `engine_selection_required`/`opencode_adapter_selection_required`; OpenCode result checked by boolean `isOpencodeCodeAdapter` from the dependency-free route-config leaf, with no type-level import cycle) and the module-private internal dispatch implementation plus `assertReviewedChannelForOpenCode` in `agent-engine-dispatch.ts` (exported `dispatchBoundEngineRun`, `dispatchNewEngineRun`, and all bound lifecycle entries pass `viaReviewedRegistry: false`; `dispatchBoundEngineRunFromRegistry` alone passes `true` directly, while `dispatchConversationEngineRun` / `dispatchRoutineEngineRun` are the exported engine wrappers that delegate to it and are confined by an AST caller census over all production roots — `server`, `app`, `lib`, `components`, `hooks`, `scripts` and root TS files — with no re-export aliases and one exact internal `true`-channel call). `brandOpencodeCodeAdapter` in `opencode-route-config.ts` is the sole brand mint (censused to `opencode-code-adapter.ts`); the direct-adapter AST census over all production roots confines factory calls. Claude/Codex paths skip both OpenCode-only checks.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the `engine_selection_required` branch in `createReviewedEngineAdapter` for `OPENCODE_ENGINE_ID` (leaving the selection-supplied path) | `agent-engine-adapter-factory.test.ts` selection-less OpenCode refusal row reds even with an enabled injected registry definition |
| 2 | Make `createReviewedEngineAdapter` accept a plain `{}` adapter from a rogue `factories.opencode` factory for OpenCode | Untrusted-adapter row reds typed `opencode_adapter_untrusted`; start not reached |
| 3 | Flip `dispatchBoundEngineRun` / `dispatchNewEngineRun` to pass `viaReviewedRegistry: true` (or delete the guard) | Caller-adapter OpenCode refusal rows in `agent-engine-dispatch.test.ts` red; adapter.start not called |
| 4 | Guard dispatch mutation: make `assertReviewedChannelForOpenCode` return early for all bindings (`bindingEngineId` ignored) | OpenCode caller-adapter rows red; Claude/Codex caller-adapter rows stay green |
| 5 | Second-member mutation: leave `dispatchBoundEngineRun` guarded but unguard `continueBoundEngineRun` (second lifecycle entry after a compliant start entry) | Bound lifecycle OpenCode refusal row reds |
| 6 | Harness must-PASS: qualified OpenCode selection through `dispatchBoundEngineRunFromRegistry` with a branded adapter and valid egress | Existing OpenCode selection-gating control rows (disabled/unqualified throw; qualified path reaches adapter) stay green |

### Guard 4 — OpenCode wrapper provenance derivation

**Property.** OpenCode conversation and routine wrappers obtain `EngineSelection` and egress evidence only by server-side derivation from the persisted binding, execution kind, derived facts, and a reviewed evidence record keyed by the resolved route — never from caller-supplied object presence.

**Assembly.** Both wrappers `dispatchOpencodeConversationRun` in `opencode-conversation-dispatch.ts` and `dispatchOpencodeRoutineRun` in `opencode-routine-dispatch.ts` drop `selection`/`evidence` from their option types, derive selection + lookup identity through the shared `buildOpencodeWrapperProvenance` after `readOpencodePersistedBinding` (which narrows `authMode` once) + `prepareOpencodeRuntimeForBinding`, and call `resolveReviewedOpencodeEgressEvidence` (production lookup fail-closed `opencode_egress_evidence_unavailable`; test-env-gated fixture lookup). AST interface checks reject optional `selection?`/`evidence?` fields. The Codex wrapper is untouched and out of the assembly.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-add `selection` or `evidence` to either wrapper's option type and pass it through to dispatch | Type/source assertion and wrapper test red; caller-supplied selection cannot be injected |
| 2 | Delete the reviewed-evidence lookup and fall back to a fabricated/empty evidence object | Missing-reviewed-evidence refusal row in `opencode-conversation-dispatch.test.ts` / `opencode-routine-dispatch.test.ts` reds `opencode_egress_evidence_unavailable` |
| 3 | Guard dispatch mutation: make `resolveReviewedOpencodeEgressEvidence` return a hardcoded synthetic evidence for every input in production | Route-not-reviewed row with a production route (non-CONFIRMED) / test fixture without record reds |
| 4 | Second-member mutation: derive selection for conversation but pass `workflow: "conversation"` for the routine wrapper too (second execution kind after a compliant first) | Routine wrapper workflow derivation row reds |
| 5 | Harness must-PASS: persisted OpenCode binding with derived facts + test-env reviewed evidence fixture reaches the existing route-missing/denied refusal path without caller selection/evidence | Existing wrapper refusal rows (`opencode_binding_mismatch`, `opencode_cap_check_failed`, `opencode_route_unavailable`, `opencode_test_seam_forbidden`) stay green |
| 6 | Harness RED: stub the test-env gate open in `server/` so the fixture lookup is callable in production | Fixture-helper census row reds listing the non-test reference |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "exported resolveOpencodeRoute mints branded verdicts from caller tables (PATH-11)" | FR-1 / Phase 1 / `opencode-route-config.ts`, `opencode-web-runtime.ts` | mapped |
| 2 | "composeReviewedEngineFactories accepts smuggled opencode factories from any internal caller (PATH-12 — cheap chokepoint refusal may land with PR #14216 if trivial)" | FR-2 / Phase 2 / `agent-engine-adapter-composition.ts`, `opencode-web-runtime.ts` | mapped |
| 3 | "direct launcher/resolveOpencodeBinary entry points (PATH-13)" | FR-3 / Phase 3 / `opencode-launcher.ts`, `opencode-code-adapter.ts`, `opencode-web-runtime.ts` | mapped |
| 4 | "selection-less createReviewedEngineAdapter registry.get fallback (PATH-15)" | FR-4 / Phase 4 / `agent-engine-adapter-factory.ts` | mapped |
| 5 | "dispatchBoundEngineRun/dispatchNewEngineRun caller-adapter entry points (PATH-16)" | FR-5 / Phase 4 / `agent-engine-dispatch.ts`, `opencode-code-adapter.ts` | mapped |
| 6 | "wrapper selection/evidence provenance is caller-asserted presence (PATH-17)" | FR-6 / Phase 5 / `opencode-conversation-dispatch.ts`, `opencode-routine-dispatch.ts` | mapped |
| 7 | "production route rows only shallow-frozen (PATH-19)" | FR-7 / Phase 1 verification (already deep-frozen on HEAD, test pinned) | mapped |
| 8 | "Harden at platform chokepoints in a dedicated PR: refuse opencode in composeReviewedEngineFactories unless constructed by the OpenCode runtime" | FR-2 / Phase 2 / `agent-engine-adapter-composition.ts` refusal + runtime-owned registration | mapped |
| 9 | "deep-freeze production route rows" | FR-7 / Phase 1 verification / `opencode-route-config.ts:203-208` + test | mapped |
| 10 | "audit remaining exported seams" | Phase 6 + `## Exported-Seam Audit` table over all touched modules | mapped |
| 11 | "No behaviour change for Claude/Codex." | Every refusal keyed on `OPENCODE_ENGINE_ID` or `opencode` key; Phase 6 Claude/Codex regression suites | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1 resolver API (`opencode-route-config.ts`) | "exported resolveOpencodeRoute mints branded verdicts from caller tables (PATH-11)" | asked |
| Phase 1 deep-freeze verification (PATH-19) | "production route rows only shallow-frozen (PATH-19)" / "deep-freeze production route rows" | asked |
| Phase 2 composition refusal + runtime-owned registration | "refuse opencode in composeReviewedEngineFactories unless constructed by the OpenCode runtime" | asked |
| Phase 3 launcher/binary/transport closure | "direct launcher/resolveOpencodeBinary entry points (PATH-13)" / "audit remaining exported seams" | asked |
| Phase 4 selection-less refusal (`agent-engine-adapter-factory.ts`) | "selection-less createReviewedEngineAdapter registry.get fallback (PATH-15)" | asked |
| Phase 4 caller-adapter dispatch + lifecycle refusal (`agent-engine-dispatch.ts`) | "dispatchBoundEngineRun/dispatchNewEngineRun caller-adapter entry points (PATH-16)" / "audit remaining exported seams" | asked |
| Phase 4 adapter brand (`createOpencodeCodeAdapter` WeakSet) | "audit remaining exported seams" / "No behaviour change for Claude/Codex." | asked |
| Phase 5 wrapper provenance derivation | "wrapper selection/evidence provenance is caller-asserted presence (PATH-17)" | asked |
| Phase 5 reviewed-evidence lookup (`resolveReviewedOpencodeEgressEvidence`) | "wrapper selection/evidence provenance is caller-asserted presence (PATH-17)" | asked |
| Phase 6 audit table + verification | "audit remaining exported seams" / "No behaviour change for Claude/Codex." | asked |
| Test files updates in `## Files to Edit` | "Harden at platform chokepoints in a dedicated PR" / "No behaviour change for Claude/Codex." | asked |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform` (server modules + tests under `apps/web-platform/test`)
- Planned files: 19 | Estimated changed lines: ~600
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — one subsystem root (web-platform server), 19 files under the 25-file threshold, ~600 lines under the 800-line threshold; all seams share the OpenCode chokepoint and are coherent in one hardening PR per issue #14225 ("in a dedicated PR")

## Acceptance Criteria

### Functional Requirements

- [ ] FR-1 (PATH-11): public `resolveOpencodeRoute` accepts only an `OpencodeRouteRequest` and resolves against frozen `OPENCODE_PRODUCTION_ROUTES`; no production-callable path mints a branded verdict from a caller-supplied route table; fixture resolution exists only behind a test-environment-gated helper with an import census.
- [ ] FR-2 (PATH-12): `composeReviewedEngineFactories` throws typed `opencode_test_seam_forbidden` for any `additionalFactories` containing an `opencode` key, for every caller; shared composition contains no OpenCode transport/auth/verdict/createOpencode parameters; only `opencode-web-runtime.ts` attaches `factories.opencode`; Claude/Codex/additive non-OpenCode composition stays green.
- [ ] FR-3 (PATH-13): raw `resolveOpencodeBinary` and `createOpencodeLauncher` are not exported; the production launcher entry requires a resolver-minted verdict and pins binary + real spawn with no path/spawn override; `createOpencodeRunTransport` production entry has no `launcherFor` option and requires branded verdict + branded sandbox; `*ForTest` helpers are environment-gated and census-pinned.
- [ ] FR-4 (PATH-15): `createReviewedEngineAdapter("opencode", ...)` without a selection throws coded `opencode_adapter_selection_required` with message `engine_selection_required` before `registry.get`; with a selection it still validates via `registry.resolve`; OpenCode adapter results must satisfy `isOpencodeCodeAdapter` (brand minted only by `createOpencodeCodeAdapter`) or throw `opencode_adapter_untrusted`; Claude/Codex behaviour unchanged.
- [ ] FR-5 (PATH-16): exported `dispatchBoundEngineRun`, `dispatchNewEngineRun`, and bound lifecycle entries refuse an OpenCode persisted binding typed `opencode_dispatch_requires_registry` unless the internal reviewed-registry flag is set; registry-routed OpenCode dispatch still reaches the authenticated adapter path; Claude/Codex caller-adapter dispatch behaves unchanged.
- [ ] FR-6 (PATH-17): OpenCode conversation/routine wrapper options no longer accept caller `selection` or `evidence`; selection is derived from persisted binding + execution kind + derived facts; evidence is resolved from a fail-closed reviewed lookup keyed by the resolved route (typed `opencode_egress_evidence_unavailable` when absent; test-env-gated fixture helper for tests); Codex wrapper unchanged.
- [ ] FR-7 (PATH-19): existing deep-freeze test (`opencode-route-config.test.ts` "#14225 production route rows are deep-frozen") passes; `OPENCODE_PRODUCTION_ROUTES` array, every row, and every `egressHosts` are frozen and mutation throws.
- [ ] FR-8 (audit): `## Exported-Seam Audit` table covers every export of every touched module with disposition, and the final implementation matches it; any newly exported symbol is added to the table.
- [ ] FR-9 (no behaviour change): Claude and Codex server modules are untouched; their composition, adapter-factory, dispatch, and wrapper suites pass unchanged (only shared imports/types adjusted if needed).

### Non-Functional Requirements

- [ ] Security: every refusal runs before construction/spawn/factory invocation and throws a typed coded error; no new plaintext/credential handling or new data store.
- [ ] Performance: no measurable hot-path overhead; all new checks are O(1) key/WeakSet checks plus existing resolver lookups.
- [ ] Typecheck: `apps/web-platform` `typecheck` (`tsc --noEmit`) passes.
- [ ] Plan contract lint: `python3 scripts/lint-guard-contract.py` passes on this plan; `## Scope Check` has no BLOCKED marker; `## Observability` and `## User-Brand Impact` are complete.

### Quality Gates

- [ ] Targeted vitest suites listed in Phase 6 pass, including all new RED-first refusal rows and Claude/Codex regression controls.
- [ ] `opencode-credential-gauntlet.test.ts` AST census and `opencode-production-seams.test.ts` import/mint/export census remain green (updated where symbols changed).
- [ ] No new file under `apps/web-platform/server/` exports a raw spawn-capable entry point; review-added `opencode-egress-evidence.ts` exports only the fail-closed lookup/ForTest helper/types and is recorded in the audit.
- [ ] Review panel passes; any taste/technical ruling surfaced is recorded in `decision-challenges.md`.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- Given a caller in production code passes a fixture route table to the route resolver, when resolving a request, then no branded verdict is minted (production API has no table parameter; fixture attempt is denied/typed) — unit.
- Given `composeReviewedEngineFactories({ additionalFactories: { opencode: () => rogue } })`, when called directly from any module, then it throws typed `opencode_test_seam_forbidden` and `rogue` is not invoked — unit.
- Given `composeReviewedEngineFactories` with a compliant non-OpenCode additional factory followed by an `opencode` key, when called, then the opencode key throws (second-member check) while the compliant factory is accepted when opencode is absent — unit.
- Given the OpenCode runtime production/prepared test path, when a smuggled `opencode` additionalFactory is supplied, then the runtime guard throws before composition and `rogue` is not invoked (existing rows plus new direct-composition row) — unit.
- Given a production caller imports `opencode-launcher` and attempts to access raw `resolveOpencodeBinary`/`createOpencodeLauncher`, when inspecting exports, then neither is exported; `createOpencodeRuntimeLauncher` with a forged/unbranded verdict throws `opencode_route_verdict_invalid` before resolving binary or spawning — unit.
- Given a production caller constructs `createOpencodeRunTransport` with a `launcherFor` option cast via `as never`, when building the transport, then the seam is refused typed and no spawn occurs; the ForTest entry accepts it only under the test environment — unit.
- Given a non-test environment, when calling any new `*ForTest` resolver/launcher/transport helper, then it throws typed `opencode_test_seam_forbidden`; census asserts no `server/` or `app/` file references the ForTest helpers except their defining modules — unit.
- Given `createReviewedEngineAdapter("opencode", { opencode: () => adapter })` without a selection and an injected enabled OpenCode registry definition, when called, then it throws `engine_selection_required` (code `opencode_adapter_selection_required`) before `registry.get` — unit.
- Given `createReviewedEngineAdapter("opencode", { opencode: () => plainAdapter }, "existing-run", registry, validSelection)`, when called, then it throws `opencode_adapter_untrusted`; with a factory returning `createOpencodeCodeAdapter(...)` the branded adapter is returned — unit.
- Given a persisted OpenCode binding and an exported caller-adapter entry (`dispatchBoundEngineRun`, `dispatchNewEngineRun`, `continueBoundEngineRun`), when invoked with a fake adapter, then it rejects typed `opencode_dispatch_requires_registry` and adapter methods are never called — unit.
- Given a persisted OpenCode binding with a qualified selection and valid egress, when dispatched through `dispatchBoundEngineRunFromRegistry` with a branded adapter, then the existing selection/egress gates run and a qualified control reaches adapter start (or the existing disabled/unqualified rows throw) — unit.
- Given an OpenCode conversation/routine wrapper call with a persisted binding, when invoked without caller selection/evidence, then selection is derived (`engineId`, `authMode`, `operation: "existing-run"`, workflow conversation/routine, dataClass synthetic) and evidence lookup fails closed `opencode_egress_evidence_unavailable` when no reviewed record exists — unit/integration.
- Given a test-env fixture evidence record for a resolved route, when the wrapper dispatches, then the existing route-missing/denied and binding-mismatch/cap-failure refusals still occur with no caller selection/evidence accepted — integration.
- Given `OPENCODE_PRODUCTION_ROUTES`, when attempting to assign `registerCellState` or mutate `egressHosts` on every row, then each assignment throws and values remain unchanged (existing deep-freeze test) — unit.

### Regression Tests

- Given Claude and Codex composition/factory/dispatch inputs, when running their existing suites, then behaviour is unchanged (selection-less Claude resolution, Codex `engine_disabled`/egress requirements, Codex wrapper pass-through) — unit.
- Given the existing `#14228` runtime smuggled-factory tests (production, prepared, ForTest), when running, then they still refuse typed and `rogue` is not called — unit.
- Given the existing `opencode-credential-gauntlet.test.ts` env/proxy/sandbox/credential tests and AST census, when running, then all pass with any import path updates only — unit.

### Edge Cases

- Given an `additionalFactories` object with a non-OpenCode key after a compliant first key, when composed, then only OpenCode is refused; the non-OpenCode additive key registers — unit.
- Given a caller omits `additionalFactories` entirely, when composing or constructing runtime, then no refusal fires and OpenCode registration is runtime-owned as before — unit.
- Given a test-mode `createOpencodeWebEngineFactoriesForTest` fixture that passes `createOpencode: () => ({})` (TD-F01/TD-R2-01 style), when the factory is constructed, then the ForTest path still allows the fixture and spawn-capture assertions pass through ForTest helpers — unit.
- Given an OpenCode persisted binding with `authMode` missing or mismatched vs derived selection, when the wrapper runs, then `opencode_binding_mismatch` or `opencode_auth_mode_invalid` refuses before dispatch — unit.
- Given a route table fixture in a test file still calling old `resolveOpencodeRoute(table, request)`, when migrated, then tests compile and pass against the test-gated resolver only under vitest env — unit.

## Success Metrics

- Zero production-callable paths from a caller-supplied route table, factory map, launcher/binary option, or selection-less resolution to an OpenCode adapter construction or dispatch (verified by the mutation matrices and census tests).
- All targeted suites green plus typecheck; no regression in Claude/Codex suites.
- `lint-guard-contract.py` passes with 4 guard entries; scope check has zero BLOCKED rows; audit table has 100% of touched-module exports dispositioned.

## Dependencies & Risks

- Risks: changing `resolveOpencodeRoute` signature touches 33 test references and 2 production call sites; migration is mechanical via the test-gated helper, and `opencode-web-runtime.ts` is the only production caller.
- Risk: moving OpenCode composition into runtime could affect test fixtures that call `composeReviewedEngineFactories` with opencode params; tests are migrated to runtime-owned or refusal rows, and Claude/Codex composition stays untouched.
- Risk: the transport/launcher split affects TD-F01/TD-R2-01 tests that inject `binaryPath`/`spawnImpl`; ForTest-gated launcher/transport entries keep those valid while production stays pinned. The production transport entry adds `cwd` (previously supplied by the runtime's `launcherFor` closure at `opencode-web-runtime.ts:299`), so `opencode-web-runtime.ts` must pass `options.cwd!` on production/prepared modes and the ForTest helper signature stays compatible.
- Implementation conventions (`soleur:typescript-node`): named exports only, `import type` for type-only imports, no `any` (narrow `unknown` at boundaries), new refusal messages/codes spelled exactly as in this plan (grep the plan before naming a code), and `readonly`/`Readonly` on new option inputs.
- Risk: reviewed-evidence lookup has no production records (routes config-off); wrappers fail closed by design, preserving flag-OFF posture; tests use the gated fixture helper.
- Dependency: none external. Each technical design fork is recorded as `pending - assumed` in `decision-challenges.md` for the pipeline leader to route to the CTO; no operator question is raised.

## Documentation Plan

- No user-facing docs change. Plan/tasks/decision-challenges commit carries the rationale; code comments at each refusal name the issue id (#14225) and the chokepoint property.

## Domain Review

**Domains relevant:** engineering

Reviewed-Coverage: sequential-fallback (depth-1 planning child; domain leader spawn unavailable; technical rulings below are recorded as `pending - assumed` rows in `knowledge-base/project/specs/feat-one-shot-14225-structural-residual-platform-seams/decision-challenges.md` for the pipeline leader to route to `engineering/cto`).

### Engineering

**Status:** error
**Assessment:** Sequential inline review of the 7 residual seams against HEAD; codebase findings, attack-surface enumeration, and exported-seam audit are complete. CTO ratification is pending for the 6 technical design rows in `decision-challenges.md` (composition chokepoint shape, resolver API shape, launcher/transport closure, adapter-channel enforcement, wrapper provenance shape, audit disposition); no implementation should treat an assumed row as ratified. Product/UX Gate: NONE (no UI-surface files in `Files to Create`/`Files to Edit`; mechanical UI override does not fire).

## Open Code-Review Overlap

None — `gh issue list --label code-review --state open --json number,title,body --limit 200` searched against every planned file path with `jq --arg path` returned zero matches.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## References & Research

### Internal References

- `apps/web-platform/server/opencode-route-config.ts:203-208` (frozen production routes), `:235-246` (verdict brand), `:336-364` (resolver), `:385-416` (enumeration)
- `apps/web-platform/server/agent-engine-adapter-composition.ts:27-45` (composition comment + branch)
- `apps/web-platform/server/opencode-web-runtime.ts:121-172` (seam + smuggled factory guards), `:192-315` (factory internal), `:318-381` (entries)
- `apps/web-platform/server/opencode-launcher.ts:206-219` (binary), `:262-357` (launcher)
- `apps/web-platform/server/opencode-code-adapter.ts:327-499` (transport), `:502-556` (adapter)
- `apps/web-platform/server/agent-engine-adapter-factory.ts:9-37` (selection fallback)
- `apps/web-platform/server/agent-engine-dispatch.ts:116-124`, `:152-196`, `:280-329`, `:354-444`, `:446-468`
- `apps/web-platform/server/opencode-conversation-dispatch.ts:135-170`, `:178-246`; `opencode-routine-dispatch.ts:21-62`
- `apps/web-platform/server/agent-engine-data-egress-policy.ts:63-91`
- Tests: `opencode-production-seams.test.ts:67-74,184-240`; `agent-engine-adapter-composition.test.ts:61-71`; `opencode-route-config.test.ts:90-99`; `agent-engine-dispatch.test.ts:175-243`; `opencode-credential-gauntlet.test.ts:235-480`
- ADR-349 `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- Learnings: `knowledge-base/project/learnings/2026-12-15-seam-closure-enumerates-every-fabrication-path.md`; `knowledge-base/project/learnings/2026-12-16-opencode-stale-adapter-refresh.md`
- Predecessor plan: `knowledge-base/project/plans/archive/20261215-154621-2026-12-15-feat-opencode-production-dispatch-plan.md`

### External References

- None — no new external API, dependency, or framework behavior; local ADR/learning corpus is authoritative.

### Related Work

- Issue #14225; PR #14216 (merged 2026-12-15, commit `8149abe1d2`); PR #14310 (this branch's pipeline draft); ADR-349; ADR-233.
