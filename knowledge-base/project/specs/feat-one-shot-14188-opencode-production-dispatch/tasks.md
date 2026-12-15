# Tasks — feat-one-shot-14188-opencode-production-dispatch

Plan: knowledge-base/project/plans/2026-12-15-feat-opencode-production-dispatch-plan.md
Issue: #14188
Reviewed-Coverage: sequential-fallback (depth-1; plan/deepen ran sequentially inline)

## Phase 1 — Close routeTable/binaryPath seams (production-mode rejection)

- [x] RED tests first in `test/opencode-production-seams.test.ts`: fabricated `routeTable`, `binaryPath`, and smuggled `opencode` via `additionalFactories` throw typed errors in production mode; record RED against pre-change factory
- [x] Remove `routeTable`/`binaryPath` from public production options in `server/opencode-web-runtime.ts`; runtime-reject smuggled keys (`as never`) with typed `opencode_test_seam_forbidden`; refuse smuggled `opencode` factory
- [x] Move fixture injection to a non-production test-only construction path; migrate `test/opencode-web-runtime.test.ts` fixtures

## Phase 2 — Derive euTenant/capWithinLimit in the wiring caller

- [x] `deriveOpencodeRequestFacts(workspaceId, loaders)`: explicit booleans, never defaulted-by-omission; absent loader output refuses before construction
- [x] Production euTenant loader fail-closed `true` (no EU column exists — verified migration 053); cap callback fail-closed `false` (no per-tenant Model-1 cap store — byok-cap-rpc/cc-cost-caps rejected with reasons)
- [x] Same derived cap callback feeds resolver and Model-1 lease provider; RED tests for residency/cap denial and callback-throw refusal

## Phase 3 — Qualification through selection for OpenCode dispatch

- [x] RED tests: OpenCode binding without egress selection throws before adapter creation; selection + disabled definition throws `engine_disabled`; expired synthetic qualification throws
- [x] Extend `assertRemoteEngineEgress` in `server/agent-engine-dispatch.ts` to `OPENCODE_ENGINE_ID` (selection + evidence required, as for codex)
- [x] Registry definition unchanged (disabled); flag stays OFF

## Phase 4 — Production dispatch caller modules

- [x] Create `server/opencode-conversation-dispatch.ts` mirroring `codex-conversation-dispatch.ts` (persisted-binding check, fact derivation, production construction only, mandatory selection+evidence, typed refusals, no fallback engine)
- [x] Create `server/opencode-routine-dispatch.ts` mirroring `codex-routine-dispatch.ts`
- [x] Tests: `opencode-conversation-dispatch.test.ts`, `opencode-routine-dispatch.test.ts` (binding mismatch, selection required, derived facts reach resolver, flag-off refusal)

## Phase 5 — Deny-read roots at the base-owning seam

- [x] Dispatch module derives tenant roots via `createOpencodeTenantRoots(tenantBase(), tenantKey)` and passes `denyReadExtra` to `buildAgentSandboxConfig` for OpenCode runs
- [x] Gauntlet (`opencode-credential-gauntlet.test.ts`): deny-read arm asserts OpenCode tenant roots present via the seam; real-sandbox arm attempted-and-recorded-blocked (Stage-1 gated); env-shape approved set remains empty

## Phase 6 — Read-only eligibility enumeration API; delete dead export

- [x] Add `enumerateOpencodeEligibility` in `server/opencode-route-config.ts` (per-route `{routeId, eligible, reason?}` through `resolveOpencodeRoute`); retire/re-express `describeOpencodeEligibility` on it
- [x] Delete `enumerateResolvableOpencodeRoutes`; migrate test assertions; census zero references in `server/` and `app/`
- [x] Settings GET (`app/api/dashboard/settings/agent-engine/route.ts`) returns per-route eligibility with deny reasons, derived for caller's workspace; read-only, no secrets; test in `settings-agent-engine-route.test.ts`

## Invariants (all phases)

- [x] `FLAG_OPENCODE_ENGINE=0` default unchanged; registry enabled flags false; no register-cell flip; no ADR-349 status flip
- [x] No behaviour change for Claude/Codex paths; affected suites pass (listed in plan Affected Test Suites)
- [x] No enablement, no proxy, no picker UI, no retro p1-p5 in this PR; blocked residuals stay blocked
