---
title: "feat: wire OpenCode engine production dispatch — close seams, derive euTenant/cap, deny-read roots, enumeration API"
date: 2026-12-15
slug: feat-opencode-production-dispatch
branch: feat-one-shot-14188-opencode-production-dispatch
issue: 14188
---

## Overview

Wire the first production dispatch caller for the OpenCode sandbox engine
(landed flag-OFF in the merged cloud-sandbox work, #14165) so the seams that
are safe only while no production caller exists are closed at the same time:
the factory must refuse caller-fabricated route tables and binary paths in
production mode, the residency and founder-cap request facts must be derived
by the wiring caller from workspace state rather than asserted by callers,
OpenCode dispatch must pass through engine selection so registry
qualification gates it, tenant deny-read roots must be wired at the seam that
owns the tenant base, and a read-only per-route eligibility enumeration must
answer "why is OpenCode off?" from the settings API. The engine stays
flag-OFF throughout: no route enablement, no register-cell flip, no
credential-shape approval, and no picker UI land in this change.

Reviewed-Coverage: sequential-fallback (depth-1 planning child; plan and
deepen-plan research/review steps run sequentially inline, no subagents
spawned, no independent panel claimed).

## Research Insights

### Premise Validation (plan Phase 0.6, run inline)

- Issue #14188 verified OPEN via `gh issue view 14188 --json state,title`
  (title matches). Predecessor #14165 merged (commit `aa2980cd63` on this
  branch's history). No stale-premise re-scoping needed.
- Collision pre-check (`collision-precheck.sh 14188`): open PR #14216 names
  #14188 — verified via `gh pr view 14216` to be this branch's own WIP PR
  (`headRefName: feat-one-shot-14188-opencode-production-dispatch`), not a
  foreign duplicate. One foreign `test-all.sh` process from another worktree
  was also reported by the pre-check; noted, not a planning blocker.
- Cited symbols verified present on HEAD by `git grep`: `createOpencodeWebEngineFactories`
  and `createOpencodeWebEngineFactoriesForBinding` in
  `apps/web-platform/server/opencode-web-runtime.ts`; `OPENCODE_PRODUCTION_ROUTES`,
  `resolveOpencodeRoute`, `enumerateResolvableOpencodeRoutes`,
  `describeOpencodeEligibility` in `opencode-route-config.ts`.
- Mechanism-vs-ADR check: ADR-349
  (`knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`)
  Decision 2/4 already mandates the route chokepoint, EU residency pre-spawn,
  founder-cap pre-check, and synthetic-only qualification — this plan
  implements that ADR's wiring step; no rejected alternative is being revived.
  Register cells remain SENT/UNVERIFIED/EXCLUDED per the route table header.

### Property List (plan Phase 0.6b)

- P1: Production construction of OpenCode factories cannot accept a
  caller-fabricated route table (production default `OPENCODE_PRODUCTION_ROUTES` only).
- P2: Production construction cannot accept a caller-fabricated binary path
  (pin-only resolution at `OPENCODE_BINARY_PATH` only).
- P3: `euTenant` and `capWithinLimit` reach the resolver only as values
  derived by the wiring caller from workspace/tenant state and the cap
  mechanism — never caller-asserted, never defaulted to pass.
- P4: OpenCode dispatch goes through engine selection + egress evidence, so
  `registry.resolve` qualification (enabled flags, auth mode, qualification
  window/capabilities) gates every dispatch; skipping selection is impossible
  on the OpenCode dispatch paths.
- P5: OpenCode tenant roots are deny-read in sandbox config for OpenCode
  runs, derived at the seam that owns the tenant base.
- P6: A read-only settings surface enumerates per-route eligibility with deny
  reasons, computed from derived facts, so "why is OpenCode off?" is
  answerable without reading code.
- P7: The dead test-only export `enumerateResolvableOpencodeRoutes` is gone
  or consumed by the new enumeration surface — no orphan export remains.
- P8: The engine remains fully OFF after wiring: flag default off, registry
  disabled for new/existing runs, env-shape gauntlet set empty, no
  register-cell CONFIRMED flip.

### Cut List (mechanisms cut before research, with what covers the property)

- Picker/settings UI component → cut: P6 is satisfied by the read-only API
  enumeration; the issue explicitly sequences enumeration before any picker UI.
- New `eu_tenant`/`region` column migration on workspaces → cut for this PR:
  no such column exists today (verified in
  `supabase/migrations/053_organizations_and_workspace_members.sql` —
  `workspaces`/`organizations` carry no region/EU field); the wiring caller
  derives through an injected workspace-state loader whose production
  implementation fails closed (see Phase 2). Inventing a column without a
  write path would fabricate the fact P3 forbids asserting.
- New founder-cap store/RPC → cut: no per-tenant Model-1 cap store exists
  (verified: `opencode-credential-provider.ts` header states no production
  key/cap store exists yet; `byok-cap-rpc.ts` is the BYOK audit RPC with a
  solo-workspace N2 invariant, not a Model-1 founder cap; `cc-cost-caps.ts`
  holds runner env caps, not per-tenant caps). P3 is satisfied by an injected
  cap callback wired fail-closed; building the cap store is enablement work.
- ws-handler/cc-dispatcher routing integration → cut: the Codex precedent
  wrappers (`codex-conversation-dispatch.ts`, `codex-routine-dispatch.ts`)
  themselves have no ws-handler caller today (grep: only tests import them);
  routing OpenCode into live conversation dispatch is the enablement step,
  which is blocked (no CONFIRMED cell, no ADR-030 addendum in force, no
  founder caps). This PR lands the dispatch modules at the same structural
  position as the Codex wrappers.
- Credential-injecting proxy, real-sandbox gauntlet run → cut/deferred per
  binding operator decisions: proxy is a later phase; the gauntlet
  real-sandbox arm is gated on the Stage-1 sandbox epic, so the attempt is
  recorded and the env-shape approved set stays empty.

### Codebase findings (sequential inline research)

- Factory seams today (`opencode-web-runtime.ts`): `routeTable?` (line 42,
  defaults to `OPENCODE_PRODUCTION_ROUTES` at line 91), `binaryPath?`
  (line 51, passed to `resolveOpencodeBinary` at line 190), `capWithinLimit?`
  (line 47), `euTenant: boolean` (line 49, required but caller-asserted),
  plus injection opts `transport`, `spawnImpl`, `createOpencode`,
  `byokProvider`/`model1Provider`, `additionalFactories`.
- Resolver (`opencode-route-config.ts` `resolveOpencodeRoute`): already
  fail-closed — omitted/non-boolean `euTenant` denies `residency`,
  `capWithinLimit !== true` denies `cap_exceeded` for every billing model;
  branded verdict mint prevents forged allow-verdicts.
- Selection/qualification (`agent-engine-adapter-factory.ts`): 
  `createReviewedEngineAdapter` calls `registry.resolve(selection)` ONLY
  when a selection is supplied; without one it falls back to `registry.get`
  (qualification skipped). `agent-engine-dispatch.ts` `assertRemoteEngineEgress`
  requires egress evidence only for `codex` (line 103-107) — OpenCode is the
  architecture-seat P2 gap named in the issue.
- Registry definition (`agent-engine-reviewed-definitions.ts`): OpenCode
  `enabledForNewRuns: false`, `enabledForExistingRuns: false`, one synthetic
  BYOK qualification expiring 2026-12-28. With selection enforced, resolve
  currently throws `engine_disabled` — the correct flag-OFF behaviour.
- Codex production-caller precedent: `codex-conversation-dispatch.ts` /
  `codex-routine-dispatch.ts` read the persisted binding, call
  `createCodexWebEngineFactoriesForBinding`, then dispatch via
  `dispatchConversationEngineRun`/`dispatchRoutineEngineRun` with
  `egress: { selection, evidence }`. No other production caller exists for
  either engine today (grep-verified).
- Deny-read precedent: `buildAgentSandboxConfig` in
  `agent-runner-sandbox-config.ts` carries `denyReadExtra`; the deleted
  `opencodeDenyReadRoots` opt comment (lines 475-481) records that the opt
  was deleted because the query-options seam has no OpenCode tenant base —
  wire at the seam that owns the base. Tenant roots derive from
  `createOpencodeTenantRoots(base, tenantKey)` in `opencode-launcher.ts`.
- Settings surface today (`app/api/dashboard/settings/agent-engine/route.ts`
  GET): already emits a single `eligibilityDenyReason` via
  `describeOpencodeEligibility()`, which hardcodes `euTenant: false,
  capWithinLimit: true` and returns only the first route's reason — a
  misleading summary the per-route enumeration replaces.
- Binary pin: `resolveOpencodeBinary` in `opencode-launcher.ts` is pin-only
  by default (`OPENCODE_BINARY_PATH`); the `binaryPath` opt is the test seam.
- Flag: `FLAG_OPENCODE_ENGINE=0` in `.env.example`, mapped in
  `lib/feature-flags/server.ts` (`opencode-engine`). Must stay 0.
- Deferred predecessor proposals p1-p5 and blocked residuals (real-sandbox
  gauntlet arm, credential-injecting proxy, any enablement flip) stay blocked
  per binding operator decisions; this plan does not implement them.

## Scope Check

### Ask Mapping

| Ask (issue #14188) | Plan item | Status |
|---|---|---|
| Remove/test-gate `routeTable` seam (production default `OPENCODE_PRODUCTION_ROUTES`) | Phase 1 | mapped |
| Remove/test-gate `binaryPath` injection seam (pin-only production contract) | Phase 1 | mapped |
| Derive `euTenant`/`capWithinLimit` from tenant/workspace state + founder-cap mechanism, never defaulted | Phase 2 | mapped |
| Route opencode dispatch through selection so `registry.resolve` qualification gates it | Phase 3 | mapped |
| First production dispatch caller for `createOpencodeWebEngineFactories` | Phase 4 | mapped |
| Reintroduce `opencodeDenyReadRoots` wired at the tenant-base-owning seam; gauntlet real-sandbox arm attempted there | Phase 5 | mapped |
| Read-only eligibility enumeration API with per-route deny reasons (settings, before picker UI) | Phase 6 | mapped |
| Delete or consume dead test-only `enumerateResolvableOpencodeRoutes` | Phase 6 | mapped |
| Each seam closure lands with discriminating fabrication-rejection test in production mode | Phases 1-3 RED tests + Acceptance Criteria | mapped |

### Plan-Item Provenance

| Plan item | Provenance | Justification |
|---|---|---|
| Production-mode runtime rejection of smuggled seam keys (`as never`) | asked | Issue requires fabrication tests to redden in production mode; TS-only removal is bypassable by JS callers |
| Refuse smuggled `opencode` key via `additionalFactories` | asked | Same fabrication class named in predecessor review G1-08; seam closure incomplete without it |
| Fail-closed production EU/cap loaders (no store invented) | asked | Issue requires derivation from real mechanisms; verified none exist, so fail-closed loader is the honest derivation |
| ws-handler routing, picker UI, EU-column migration, founder-cap store, proxy, gauntlet pass | descoped — justification: blocked residuals per binding operator decisions; enablement prerequisites (CONFIRMED cell, ADR-030 addendum, founder caps, Stage-1 epic) absent | |

### Split Assessment

- Recommendation: single PR. The seams are only meaningfully closed when the
  first production caller lands against the closed factory; splitting caller
  and seam closure would recreate the unguarded window. File counts derived
  from Files to Create (5) + Files to Edit (10) above.

## Files to Create

- `apps/web-platform/server/opencode-conversation-dispatch.ts` — production
  dispatch caller (conversation), mirroring `codex-conversation-dispatch.ts`:
  persisted-binding check, fact derivation, `createOpencodeWebEngineFactoriesForBinding`,
  `dispatchConversationEngineRun` with required selection+egress evidence.
- `apps/web-platform/server/opencode-routine-dispatch.ts` — same for routine
  runs, mirroring `codex-routine-dispatch.ts`.
- `apps/web-platform/test/opencode-conversation-dispatch.test.ts` — dispatch
  wiring tests (binding mismatch, selection required, derived facts reach
  resolver, flag-off refusal).
- `apps/web-platform/test/opencode-routine-dispatch.test.ts` — routine twin.
- `apps/web-platform/test/opencode-production-seams.test.ts` — production-mode
  fabrication rejection suite (routeTable/binaryPath/euTenant/cap fabrications).

## Files to Edit

- `apps/web-platform/server/opencode-web-runtime.ts` — remove `routeTable`
  and `binaryPath` from the public production options; runtime-reject their
  presence in production mode with a typed error; keep an internal
  test-seam construction path not exported for production callers; derive
  request facts via the wiring caller's injected loaders (Phase 2 contract).
- `apps/web-platform/server/opencode-route-config.ts` — delete
  `enumerateResolvableOpencodeRoutes`; add per-route eligibility enumeration
  returning `{ routeId, eligible, reason? }` per row computed through
  `resolveOpencodeRoute` (single mechanism, no drift); retire or re-express
  `describeOpencodeEligibility` on the enumeration so only one summary path exists.
- `apps/web-platform/server/agent-engine-dispatch.ts` — extend
  `assertRemoteEngineEgress` to OpenCode (`OPENCODE_ENGINE_ID` alongside
  `codex`): egress selection+evidence required before adapter creation.
- `apps/web-platform/server/agent-runner-sandbox-config.ts` — reintroduce
  deny-read derivation for OpenCode tenant roots at the base-owning seam:
  the OpenCode dispatch module passes roots derived from
  `createOpencodeTenantRoots(tenantBase(), tenantKey)`; generic Claude
  query-options path unchanged.
- `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts` —
  GET returns per-route OpenCode eligibility (routeId, eligible, deny
  reason) computed with facts derived for the caller's workspace; read-only,
  no PUT behaviour change, no secrets/provider internals leaked.
- `apps/web-platform/test/opencode-web-runtime.test.ts` — migrate fixture
  route-table tests to the internal test seam; add production-mode
  fabrication-rejection rows.
- `apps/web-platform/test/opencode-route-config.test.ts` — replace
  `enumerateResolvableOpencodeRoutes` assertions with the new enumeration;
  assert per-route deny reasons for every production row.
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — deny-read
  arm now asserts OpenCode tenant roots present via the base-owning seam;
  real-sandbox arm attempted and recorded as blocked (Stage-1 gated), env-shape
  set assertion unchanged (empty).
- `apps/web-platform/test/server/settings-agent-engine-route.test.ts` —
  assert per-route eligibility payload shape and deny reasons on GET.
- `apps/web-platform/test/agent-engine-dispatch.test.ts` — OpenCode without
  egress evidence refuses; with selection, unqualified/disabled definition refuses.

## Implementation Phases

### Phase 1 — Close routeTable/binaryPath seams (production-mode rejection)

Production mode is the public factory contract: `createOpencodeWebEngineFactories`
and `...ForBinding` accept no route table and no binary path. Default route
table is `OPENCODE_PRODUCTION_ROUTES`; binary resolves pin-only via
`resolveOpencodeBinary({})`.

1. RED tests first (`opencode-production-seams.test.ts`): passing a fixture
   `routeTable` (`as never`) to the production factory throws a typed
   `opencode_*` error; passing a fabricated `binaryPath` throws typed and
   never reaches spawn; a fabricated CONFIRMED route object cannot resolve
   against the production table (`route_missing`/`register_unverified`).
   These tests must redden against today's factory (seams silently accepted)
   before the fix — gate evidence for the brief.
2. Remove `routeTable`/`binaryPath` from `OpencodeWebRuntimeOptions`;
   runtime-guard: if either key is present at runtime in production
   construction, throw typed `opencode_test_seam_forbidden` (JS callers can
   still smuggle keys past the type). Move fixture-table/binary injection to
   a non-production test-only construction path used by existing tests.
3. Also refuse an `opencode` key smuggled via `additionalFactories` in
   production construction (the flag-off pass-through noted in review G1-08):
   composition must never register a caller-supplied OpenCode factory.
4. Migrate `opencode-web-runtime.test.ts` fixtures to the test seam; keep
   every existing resolver assertion (mode-lock, residency, cap, env-shape).

### Phase 2 — Derive euTenant/capWithinLimit in the wiring caller

The production dispatch modules (Phase 4) are the only callers allowed to
supply these facts, and they must derive them:

1. Define in the dispatch module a derivation step:
   `deriveOpencodeRequestFacts(workspaceId, loaders)` returning explicit
   `{ euTenant: boolean, capWithinLimit: boolean }` — both fields always
   present, derived, never defaulted-by-omission.
2. `euTenant`: injected workspace-state loader. Production loader reads
   workspace/tenant state; since no EU/region column exists on
   `workspaces`/`organizations` today (verified), the production loader
   returns fail-closed `true` (unknown ⇒ treat as EU tenant ⇒
   EU-ineligible routes denied; the resolver already denies non-boolean).
   Recorded as a technical ruling (`decision-challenges.md`): when a real
   residency source lands, only the loader changes. RED test: loader
   returning `true` denies an `euEligible:false` route; the factory/wiring
   caller never substitutes its own default when the loader yields nothing
   (absent ⇒ dispatch refuses before construction).
3. `capWithinLimit`: injected async founder-cap callback. Production wiring
   passes a fail-closed check (`false`) until a per-tenant founder-cap store
   exists — checked-and-rejected reuse candidates: `byok-cap-rpc.ts`
   (BYOK audit RPC, solo N2 invariant `workspaceId === founderId`, wrong
   mechanism for Model-1 founder cap) and `cc-cost-caps.ts` (runner env
   caps, not per-tenant). RED tests: cap callback `false` ⇒ `cap_exceeded`
   denial with zero construction for both billing models; callback throw ⇒
   refusal propagates typed, never treated as within-limit.
4. The Model-1 lease provider path (`createOpencodeModel1Provider`'s
   `capWithinLimit` callback) is wired from the same derived callback in the
   dispatch module — one derivation, consumed by both resolver and lease.

### Phase 3 — Qualification through selection for OpenCode dispatch

1. RED tests: `dispatchBoundEngineRunFromRegistry` with an `opencode`
   binding and no egress selection throws (today: silently proceeds via
   `registry.get`, skipping `resolve`); OpenCode dispatch with selection +
   disabled definition throws `engine_disabled` (current registry state);
   expired synthetic qualification (after 2026-12-28) throws
   `engine_unqualified` for a synthetic selection.
2. In `agent-engine-dispatch.ts`, extend `assertRemoteEngineEgress` to
   require egress (selection + evidence) for `OPENCODE_ENGINE_ID` exactly as
   for `codex`.
3. In the OpenCode dispatch modules, `selection` and `evidence` are required
   options (not optional): every dispatch flows
   `createReviewedEngineAdapter(..., selection)` → `registry.resolve` →
   qualification + enabled checks. No selection-less OpenCode path exists.
4. Registry definition unchanged: `enabledForNewRuns`/`enabledForExistingRuns`
   stay `false`; the wiring therefore fails closed at resolve until a future
   enablement PR — which is the required flag-OFF posture, not a gap.

### Phase 4 — Production dispatch caller modules

Create `opencode-conversation-dispatch.ts` and `opencode-routine-dispatch.ts`
mirroring the Codex wrappers file-for-file:

1. Read persisted run/conversation/routine binding; refuse non-OpenCode
   bindings typed (`opencode_binding_mismatch` family, mirroring Codex).
2. Derive request facts (Phase 2) from workspace/tenant state via injected
   loaders; construct factories via `createOpencodeWebEngineFactoriesForBinding`
   with production options only (no routeTable/binaryPath/transport/spawn seams).
3. Require `factories.opencode` present, else typed refusal (flag-off ⇒
   refusal, never silent fallback to another engine).
4. Dispatch via `dispatchConversationEngineRun` / `dispatchRoutineEngineRun`
   with `egress: { selection, evidence }` mandatory.
5. Event mapping for the conversation path mirrors `codex-ws-events.ts`
   shape only if the existing OpenCode adapter event mapping already
   provides it; otherwise the wrapper yields `EngineEvent`s like the
   routine path. (Implementer confirms against `opencode-code-adapter.ts`
   event surface at work time; do not invent a second translator.)
6. Tenant base/cwd: injected by the dispatch caller (the base-owning seam);
   absent ⇒ typed `opencode_tenant_base_unconfigured` refusal (existing
   factory behaviour preserved).

Honesty note: like the Codex wrappers today, these modules are the
production dispatch entry points but are not yet routed from ws-handler;
live routing belongs to the blocked enablement step. The plan does not claim
end-user reachability.

### Phase 5 — Deny-read roots at the base-owning seam

1. Reintroduce deny-read derivation owned by the OpenCode dispatch module:
   from `createOpencodeTenantRoots(tenantBase(), tenantKey)` derive the
   tenant root set (dataDir/configDir/XDG roots) and pass them as
   `denyReadExtra` into `buildAgentSandboxConfig` for OpenCode runs —
   replacing the deleted test-only `opencodeDenyReadRoots` opt with wiring at
   the seam that knows the real base (per the residual recorded in
   `agent-runner-sandbox-config.ts` and the adapter design doc).
2. Generic Claude/query-options sandbox path unchanged; no OpenCode roots
   derived where no base exists.
3. Gauntlet: attempt the real-sandbox deny-read arm in
   `opencode-credential-gauntlet.test.ts` at this seam; it remains gated on
   the Stage-1 sandbox epic, so the arm records its blocked state and
   `OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS` stays empty. RED test:
   config built through the OpenCode seam contains every derived tenant
   root in `denyRead`; sibling-tenant root is denied, own workspace is not
   blanket-denied by the parent-root rule.

### Phase 6 — Read-only eligibility enumeration API; delete dead export

1. Add `enumerateOpencodeEligibility(routes, ctx)` in
   `opencode-route-config.ts`: for every route row, run
   `resolveOpencodeRoute` with derived ctx and return
   `{ routeId, providerId, modelId, billingModel, eligible, reason? }`.
   Single mechanism — enumeration can never drift from the factory gate.
2. Delete `enumerateResolvableOpencodeRoutes` (only test consumers today);
   migrate its test assertions to the new enumeration. Re-express or delete
   `describeOpencodeEligibility` so the settings route uses exactly one path.
3. Settings GET (`app/api/dashboard/settings/agent-engine/route.ts`): for the
   OpenCode engine entry, attach `routeEligibility: [...]` computed with
   facts derived for the caller's workspace (Phase 2 loaders, synthetic data
   class). Read-only: GET only; PUT untouched; response carries ids, states
   and deny reasons only — no credentials, no provider internals beyond the
   route table's public rows.
4. Census test: `enumerateResolvableOpencodeRoutes` has zero remaining
   references in `apps/web-platform/server` and `apps/web-platform/app`.

## Test Scenarios

Production-mode fabrication rejection (Phase 1, must redden pre-fix):

- Fabricated `routeTable` with CONFIRMED cell passed to production factory
  ⇒ typed throw, zero factories constructed.
- Fabricated `binaryPath` (e.g. `/tmp/evil/opencode`) in production mode ⇒
  typed throw; spawn never invoked with it.
- `additionalFactories: { opencode: rogue }` in production mode ⇒ rogue
  factory never registered/reachable.
- Prod defaults intact: no-table construction resolves only against
  `OPENCODE_PRODUCTION_ROUTES` (fixture model ⇒ `route_missing` /
  `register_unverified` on today's rows).

Derivation (Phase 2):

- EU loader `true` + EU-ineligible route ⇒ `residency` denial; loader absent
  ⇒ wiring refuses before factory construction.
- Cap callback `false` ⇒ `cap_exceeded` for byok and model1; callback throws
  ⇒ typed refusal, not within-limit.

Selection/qualification (Phase 3):

- OpenCode binding, no egress selection ⇒ throws before adapter creation.
- Selection present + registry disabled (today) ⇒ `engine_disabled`.
- Selection with customer dataClass ⇒ `engine_unqualified`/
  `qualification_unavailable` path; expired synthetic window ⇒ refusal.

Dispatch wrappers (Phase 4): non-OpenCode persisted binding refused;
flag-off ⇒ `factories.opencode` absent ⇒ typed refusal, no fallback engine;
happy-path synthetic fixture (test seam) dispatches events end-to-end.

Deny-read (Phase 5): OpenCode-seam sandbox config `denyRead` contains all
derived tenant roots; generic config unchanged; gauntlet arm records blocked
real-sandbox state with env-shape set still empty.

Enumeration (Phase 6): every production row returns `eligible:false` with
its current reason (`register_unverified`, `credential_shape_env`,
`fixture_model` ordering per resolver); settings GET payload shape asserted;
dead-export census zero.

Flag-off invariants (all phases): `FLAG_OPENCODE_ENGINE=0` default
unchanged; registry enabled flags false; no register cell flipped to
CONFIRMED; `OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS` empty.

## Affected Test Suites

- `test/opencode-production-seams.test.ts` (new)
- `test/opencode-conversation-dispatch.test.ts` (new)
- `test/opencode-routine-dispatch.test.ts` (new)
- `test/opencode-web-runtime.test.ts`, `test/opencode-route-config.test.ts`,
  `test/opencode-launcher.test.ts`, `test/opencode-binary-pin.test.ts`,
  `test/opencode-code-adapter.test.ts`, `test/opencode-credential-provider.test.ts`,
  `test/opencode-credential-gauntlet.test.ts`
- `test/agent-engine-dispatch.test.ts`, `test/agent-engine-adapter-factory.test.ts`,
  `test/agent-engine-registry.test.ts`, `test/agent-engine-data-egress-policy.test.ts`
- `test/server/settings-agent-engine-route.test.ts`, `test/agent-engine-settings.test.tsx`
- `test/codex-conversation-dispatch.test.ts`, `test/codex-routine-dispatch.test.ts` (regression mirror)
- Run: `bunx vitest run` on the listed files from `apps/web-platform/`
  (package `test` script is `vitest`; `test:ci` is `vitest run`).

## Acceptance Criteria

- [ ] Production factory rejects fabricated `routeTable`/`binaryPath`/
  smuggled `opencode` factory with typed errors; RED-first evidence recorded
  (tests fail on pre-change factory, pass after).
- [ ] `euTenant` and `capWithinLimit` are supplied only by the dispatch
  modules' derivation step (explicit booleans, fail-closed production
  loaders); no factory/dispatch default passes residency or cap.
- [ ] OpenCode dispatch without selection+egress evidence throws before
  adapter creation; with selection it is gated by `registry.resolve`
  (disabled today ⇒ `engine_disabled`).
- [ ] `opencode-conversation-dispatch.ts` and `opencode-routine-dispatch.ts`
  exist as the production caller modules mirroring the Codex wrappers, using
  production construction only.
- [ ] Sandbox config for OpenCode runs deny-reads every derived tenant root
  from the base-owning seam; generic path unchanged; gauntlet real-sandbox
  arm attempted-and-recorded-blocked, env-shape approved set remains empty.
- [ ] Settings GET returns per-route OpenCode eligibility with deny reasons
  derived for the caller's workspace; read-only; no secrets leaked.
- [ ] `enumerateResolvableOpencodeRoutes` deleted (zero references in server/app).
- [ ] Flag stays OFF: `FLAG_OPENCODE_ENGINE=0`, registry disabled flags
  unchanged, no register-cell flip, no ADR-349 status flip in this PR.
- [ ] All affected suites pass; no behaviour change for Claude/Codex paths.

## Risks

- Test-seam migration may churn `opencode-web-runtime.test.ts` fixtures
  heavily; keep the internal seam minimal so production surface stays clean.
- `createReviewedEngineAdapter` selection-less fallback remains for other
  engines; this plan removes it only for OpenCode dispatch paths (wrappers
  require selection; dispatch egress gate covers the registry entry point).
  A future caller bypassing the wrappers is contained by the egress gate in
  `dispatchBoundEngineRunFromRegistry`, not by convention.
- EU/cap production loaders are fail-closed placeholders; whoever lands the
  residency source or cap store later swaps loader internals only — flagged
  in `decision-challenges.md` as assumed technical rulings.
- The 2026-12-28 synthetic qualification expiry is near: tests must inject
  `now` rather than depend on wall-clock (existing registry tests' pattern).

## Open Code-Review Overlap

None. Checked at deepen-plan: open `code-review` issues (limit 200) whose
bodies mention `opencode-web-runtime`, `opencode-route-config`,
`agent-engine-dispatch`, `settings/agent-engine`, or
`agent-runner-sandbox-config` — zero matches.

## User-Brand Impact

- **Brand-survival threshold:** none
- threshold: none, reason: the change wires a flag-OFF engine behind existing fail-closed gates (registry disabled, resolver default-deny, flag default 0); no user-facing surface changes and no tenant becomes able to reach OpenCode through it.
- Scope-out for sensitive paths (`apps/web-platform/server`, `app/api`): reason — every touched path either already ships fail-closed (resolver, registry, sandbox builder) or gains a refusal (seam rejection, egress gate); the diff removes caller capabilities rather than adding any, and the engine remains unreachable until the separate blocked enablement step.

## Observability

liveness_signal:
  what: "Existing OpenCode route-decision audit events (`feature: opencode-harness, op: route-decision`) emitted on every allow and deny at factory construction, plus Sentry mirror via warnSilentFallback on route-denied (#14180, already shipped)."
error_reporting:
  what: "Typed opencode_* errors and EngineEligibilityError codes; route denials mirror to Sentry via warnSilentFallback in opencode-web-runtime; new seam rejections throw typed coded errors at the same boundary."
failure_modes:
  what: "Fabricated seam keys -> typed throw pre-construction; missing selection/evidence -> engine_egress_evidence_required; disabled registry definition -> engine_disabled; cap callback throw -> typed refusal, never within-limit."
logs:
  what: "Route-decision events carry ids/states/reason only, never secrets; settings enumeration is read-only and emits no new log surface."
discoverability_test:
  command: "grep -n route-decision apps/web-platform/server/opencode-web-runtime.ts"
  expected_output: "route-decision"

## Guard Contract

### Guard: production seam rejection + selection gate

**Property.** No production construction path can register an OpenCode
adapter from caller-fabricated inputs (route table, binary path, extra
factory), and no OpenCode dispatch can reach `adapter.start` without
passing `registry.resolve` via a selection.

**Assembly.** The factory entry is the single chokepoint: seam-key rejection
runs at `createOpencodeWebEngineFactories` entry before candidate lookup or
transport construction; production defaults (`OPENCODE_PRODUCTION_ROUTES`,
pin-only binary) are module constants, not options. Dispatch egress
(`assertRemoteEngineEgress` in `agent-engine-dispatch.ts`) is the structural
gate every registry-routed dispatch flows through. The census tests walk
`server/` so new call sites cannot bypass either chokepoint.

**Mutation matrix.**

| Mutation | Expected RED |
|---|---|
| Restore `routeTable` option passthrough in production factory | `opencode-production-seams.test.ts` fabricated-table test stops throwing |
| Pass `binaryPath` through to `resolveOpencodeBinary` in production path | fabricated binaryPath test stops throwing / spawn-capture sees rogue path |
| Remove `OPENCODE_ENGINE_ID` from `assertRemoteEngineEgress` | OpenCode-without-egress dispatch test proceeds instead of throwing |
| Remove seam-key runtime guard (rely on types only) | `as never` smuggled-key tests fail to throw |
| Re-add `enumerateResolvableOpencodeRoutes` export | dead-export census test finds a reference in server/ |

## Deepen-Pass Findings (sequential inline, Reviewed-Coverage: sequential-fallback)

- Precedent-diff (Phase 4.4): dispatch wrappers diffed against
  `codex-conversation-dispatch.ts`/`codex-routine-dispatch.ts` — binding
  check, ForBinding construction, factory-presence refusal, egress-required
  dispatch. Two recorded divergences from Codex: facts are derived inside
  the wrapper (Codex runtime options are caller-supplied), and selection is
  required-typed (Codex wrappers accept optional registry/selection plumbing
  from their caller).
- Verify-the-negative pass: plan claims "fabricated route cannot resolve"
  (confirmed — resolver matches against the table it is given; production
  table is the only input after Phase 1), "spawn never invoked with
  fabricated binary" (holds only if seam rejection executes at factory
  entry before launcher construction — implementer must place the guard
  first, before candidate lookup), "enumeration cannot drift" (holds: per-row
  `resolveOpencodeRoute` calls share the factory mechanism).
- Post-edit self-audit: plan references to `opencodeDenyReadRoots` and
  `enumerateResolvableOpencodeRoutes` are intentional (reintroduction /
  deletion targets), not stale references to retained symbols.
- PAT sweep (Phase 4.8): clean. UI halt (4.9): no UI-surface files — pass.
  Encryption posture (4.10): no new store or cross-component connection —
  pass silently. Network-outage (4.5) and downtime/cutover (4.55): no
  trigger pattern in plan body, no migration/infra change — pass silently.
- Open question carried to work: conversation-path event mapping surface in
  `opencode-code-adapter.ts` (Phase 4 step 5) — confirm at implementation,
  do not invent a translator.

## Domain Review

No new user-facing page/component is created (Files to Create contain no
`.tsx` page/component; the only HTTP surface is the existing settings GET
route). Product/UX tier: NONE. No wireframe required. Domain sweep and
specialist steps run sequentially inline at deepen-plan with
Reviewed-Coverage: sequential-fallback disclosure.
