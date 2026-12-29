# Tasks: harden structural residual platform seams (#14225)

Plan: `knowledge-base/project/plans/2026-12-17-fix-structural-residual-platform-seams-plan.md`

Reviewed-Coverage: sequential-fallback (depth-1 planning child; technical rulings in `decision-challenges.md` are `pending - assumed` for the pipeline leader to route to `engineering/cto`).

## Phase 1: Route-verdict provenance and deep-freeze verification (PATH-11, PATH-19)

- [x] 1.1 Add `assertOpencodeTestEnvironment()` in `apps/web-platform/server/opencode-route-config.ts`; reuse it in `opencode-web-runtime.ts` (and new ForTest helpers).
- [x] 1.2 Refactor `opencode-route-config.ts`: move matching/blocker/verdict-mint logic into module-private `resolveOpencodeRouteFromTable`; make public `resolveOpencodeRoute(request)` resolve only `OPENCODE_PRODUCTION_ROUTES`; add test-env-gated `resolveOpencodeRouteForTest(routes, request)`; keep `enumerateOpencodeEligibility` implemented through the private core with no returned verdict.
- [x] 1.3 Update `apps/web-platform/server/opencode-web-runtime.ts` to call production `resolveOpencodeRoute(request)` in production/prepared modes and `resolveOpencodeRouteForTest(options.routeTable ?? OPENCODE_PRODUCTION_ROUTES, request)` in test mode.
- [x] 1.4 Migrate fixture resolver calls in `test/opencode-route-config.test.ts`, `test/agent-engine-adapter-composition.test.ts`, and `test/opencode-code-adapter.test.ts` to `resolveOpencodeRouteForTest`; add RED test that production resolver has no caller-table path; extend import census in `test/opencode-production-seams.test.ts` to confine `resolveOpencodeRouteForTest` to tests + defining module.
- [x] 1.5 Verify PATH-19: run the existing deep-freeze test (`opencode-route-config.test.ts` "#14225 production route rows are deep-frozen"); confirm array, every row, and every `egressHosts` are frozen; add no new freeze helper.

## Phase 2: Composition chokepoint and runtime-owned OpenCode registration (PATH-12)

- [x] 2.1 In `apps/web-platform/server/agent-engine-adapter-composition.ts`: refuse any `additionalFactories` own key equal to `opencode` typed `opencode_test_seam_forbidden` before spread; remove `opencodeTransport` / `opencodeAuth` / `opencodeVerdict` / `createOpencode` parameters and registration from shared composition.
- [x] 2.2 In `apps/web-platform/server/opencode-web-runtime.ts`: construct the OpenCode factory in a runtime-local composition step after seam + resolver checks (`composeReviewedEngineFactories` for Claude/Codex/additional + runtime attaches `factories.opencode` using `options.createOpencode ?? createOpencodeCodeAdapter`); preserve `assertNoSmuggledOpencodeFactory` as defence-in-depth.
- [x] 2.3 Update `test/agent-engine-adapter-composition.test.ts`: replace the `#14228` positive registration test with the refusal test; move OpenCode composition positive assertions to runtime tests (`opencode-production-seams.test.ts` or `opencode-web-runtime.test.ts`); keep Claude/Codex/additive-factory rows unchanged and green.
- [x] 2.4 Add RED rows in `test/opencode-production-seams.test.ts`: direct composition with `additionalFactories.opencode` throws typed and rogue not called; second-member row (compliant non-opencode key then opencode key); runtime production/prepared smuggled-factory rows stay green.

## Phase 3: Launcher, binary, and transport entry-point closure (PATH-13)

- [x] 3.1 In `apps/web-platform/server/opencode-launcher.ts`: make raw `resolveOpencodeBinary` and `createOpencodeLauncher` module-private; add exported `createOpencodeRuntimeLauncher(options)` requiring branded `OpencodeRouteVerdict` (`assertOpencodeRouteVerdict`), pinned `OPENCODE_BINARY_PATH`, real `child_process.spawn`, no command/path/spawn override; add test-env-gated `resolveOpencodeBinaryForTest` and `createOpencodeLauncherForTest` preserving the current unit-test surface.
- [x] 3.2 In `apps/web-platform/server/opencode-code-adapter.ts`: split `createOpencodeRunTransport` into a production entry (branded verdict + branded sandbox + `cwd: string` required, internally wires `createOpencodeRuntimeLauncher` with `cwd` and the route endpoint allowlist when `proxyBaseUrl` exists, no `launcherFor` option) and test-env-gated `createOpencodeRunTransportForTest` (retains the current `launcherFor(args, env, roots)` seam).
- [x] 3.3 In `apps/web-platform/server/opencode-web-runtime.ts`: replace local `spawnFn`/`launcherFor` closure with production launcher/transport entries on production/prepared modes; keep `transport`/`binaryPath`/`spawnImpl`/`createOpencode` only in ForTest mode routed through `*ForTest` helpers.
- [x] 3.4 Update `test/opencode-launcher.test.ts` imports to `*ForTest`; update `test/opencode-web-runtime.test.ts` TD-F01/TD-R2-01 fixtures for the ForTest launcher/transport path; add RED rows: forged verdict refuses `createOpencodeRuntimeLauncher`, `launcherFor` refused on production transport, non-test env refuses new ForTest helpers.
- [x] 3.5 Extend `test/opencode-production-seams.test.ts` census: raw launcher/binary symbols not exported from `opencode-launcher.ts`; ForTest helper references only in `test/` and defining module; production transport options source has no `launcherFor`.

## Phase 4: Adapter factory and dispatch channel hardening (PATH-15, PATH-16)

- [x] 4.1 In `apps/web-platform/server/opencode-code-adapter.ts`: add module-private WeakSet brand in `createOpencodeCodeAdapter`, export `isOpencodeCodeAdapter(value)`; keep AST census allowed paths unchanged.
- [x] 4.2 In `apps/web-platform/server/agent-engine-adapter-factory.ts`: when `selection` is absent and `engineId === OPENCODE_ENGINE_ID` throw `engine_selection_required` before `registry.get`; when `engineId === OPENCODE_ENGINE_ID` require `isOpencodeCodeAdapter(adapter)` after `factory()` or throw `opencode_adapter_untrusted`; add both error messages to the rethrow allowlist.
- [x] 4.3 In `apps/web-platform/server/agent-engine-dispatch.ts`: add `assertReviewedChannelForOpenCode(bindingEngineId, viaReviewedRegistry)`; split module-private `dispatchBoundEngineRunInternal` with flag; `dispatchBoundEngineRunFromRegistry` calls internal with `true`; exported `dispatchBoundEngineRun`, `dispatchNewEngineRun` (also pre-bind check on `binding.engineId`), and bound lifecycle entries call with `false`.
- [x] 4.4 Update `test/agent-engine-adapter-factory.test.ts`: selection-less OpenCode refusal with enabled injected definition; untrusted plain adapter refusal; branded adapter positive control; Claude/Codex rows unchanged.
- [x] 4.5 Update `test/agent-engine-dispatch.test.ts`: caller-adapter OpenCode refusal rows for `dispatchBoundEngineRun`, `dispatchNewEngineRun`, `continueBoundEngineRun` (typed `opencode_dispatch_requires_registry`, adapter methods not called); registry-path qualified control; Claude/Codex caller-adapter rows unchanged.

## Phase 5: Wrapper provenance derivation (PATH-17)

- [x] 5.1 In `apps/web-platform/server/opencode-conversation-dispatch.ts`: remove caller `selection`/`evidence` from `OpencodeConversationDispatchOptions`; derive `EngineSelection` from `readOpencodePersistedBinding` + execution kind "conversation" + `prepareOpencodeRuntimeForBinding` facts/dataClass with `operation: "existing-run"`, `now: Date.now()`; add `resolveReviewedOpencodeEgressEvidence` (match production route row by normalized providerId/modelId/billingModel, require reviewed record keyed routeId+dataClass, validate endpoint host against row egressHosts/proxyBaseUrl host and vendor-DPA/transfer/deletion fields, else typed `opencode_egress_evidence_unavailable`) and test-env-gated `resolveReviewedOpencodeEgressEvidenceForTest` fixture helper.
- [x] 5.2 In `apps/web-platform/server/opencode-routine-dispatch.ts`: mirror removal/derivation with execution kind "routine"; import shared lookup helper.
- [x] 5.3 Update `test/opencode-conversation-dispatch.test.ts` and `test/opencode-routine-dispatch.test.ts`: remove caller selection/evidence from fixtures; add RED rows for missing reviewed evidence refusal, derived selection workflow (conversation vs routine), persisted binding mismatch/cap failures preserved; use ForTest evidence helper gated + census-pinned.
- [x] 5.4 Confirm `codex-conversation-dispatch.ts` and Codex tests are untouched.

## Phase 6: Exported-seam audit and verification

- [x] 6.1 Update `## Exported-Seam Audit` in the plan/PR to match final exports of every touched module; no new un-audited export.
- [x] 6.2 From `apps/web-platform/`: run `npm run typecheck` (package script `tsc --noEmit`) and targeted vitest suites: `opencode-route-config.test.ts`, `agent-engine-adapter-composition.test.ts`, `opencode-production-seams.test.ts`, `opencode-web-runtime.test.ts`, `opencode-launcher.test.ts`, `opencode-code-adapter.test.ts`, `opencode-credential-gauntlet.test.ts`, `agent-engine-adapter-factory.test.ts`, `agent-engine-dispatch.test.ts`, `opencode-conversation-dispatch.test.ts`, `opencode-routine-dispatch.test.ts`, `codex-web-runtime.test.ts`, `codex-conversation-dispatch.test.ts`, `codex-routine-dispatch.test.ts`.
- [x] 6.3 From repo root: run `python3 scripts/lint-guard-contract.py` and confirm pass (4 guard entries).
- [ ] 6.4 Confirm `git diff --name-only` shows no Claude/Codex server module edits and no unintended new server exports; verify CI's required `test` check on the pushed head.
