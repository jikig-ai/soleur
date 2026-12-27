# Agent-Native Review — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Seat: `agent-native-reviewer` · Lens: action/context parity for operator- and
tenant-facing surfaces. The harness itself is invisible infrastructure by
settled DC-1 and is excluded from grading. No dissent from DC-1–DC-10 except
as noted under Finding 3 (parity consequence, not a re-litigation).

## Summary

This PR adds no new tenant- or operator-facing surface of its own: OpenCode
enters as a server-side `EngineAdapter` factory behind the existing
engine-settings API, the existing `api_keys` BYOK store, and a new
default-off Flagsmith/env flag. That is the parity-friendly shape — every
surface that does exist (engine selection, BYOK association for
anthropic/openai) is an authenticated HTTP API over the same store the UI
uses, so an agent with API access can do and see exactly what the settings
UI can. The gaps are at the edges the PR creates but does not expose:
per-route eligibility state (register cell, deny reason, data class) is
computed in server code and visible nowhere, one advertised route (xAI BYOK)
has no key-association write path, and model/route selection exists only as
code constants flipped by PR. All routes are config-off and synthetic-only,
so none of this bites a user today; all of it bites at the first enablement.

## Capability Map

| Surface | User/operator action | Agent equivalent | Status |
|---|---|---|---|
| Engine selection | `GET/PUT /api/dashboard/settings/agent-engine` (existing route; PR adds the `opencode` row via `agent-engine-reviewed-definitions.ts`) | Same authenticated API; PUT validates `enabledForNewRuns`, rollout flag, and `authModes` server-side (`route.ts:63-73`) | ✅ parity (same surface as claude-code/codex) |
| Engine rollout flag | Operator flips `opencode-engine` in Flagsmith / `FLAG_OPENCODE_ENGINE` env mirror (`lib/feature-flags/server.ts:90,312`) | Operator agent via the repo's existing flag skills/API; tenant agent can *read* `rolloutEnabled` in the settings GET | ✅ by design (operator-scope, DC-9 class) |
| BYOK key association (anthropic, openai) | `POST /api/keys` stores encrypted row in `api_keys`; OpenCode provider reads the same store (`opencode-credential-provider.ts:79-86`) | Same API; shared workspace, no parallel agent-only store | ✅ parity |
| BYOK key association (xai) | Route `opencode-xai-byok` exists (`opencode-route-config.ts:148-159`) and its provider queries `api_keys.provider='xai'` — but `POST /api/keys` rejects any provider other than anthropic/openai (`app/api/keys/route.ts:133-151`) | None — no write path exists for user or agent | ❌ Finding 1 |
| Model selection | None. `modelId` is a hard-coded fixture per route (`opencode-route-config.ts:73,86,…`); changing it is a code edit + PR + deploy | None — `resolveOpencodeRoute`/`enumerateResolvableOpencodeRoutes` are server-internal and test-only | ⚠️ Finding 3 |
| Route enable/disable | None at runtime. Enablement = register-cell flip in `register.md` + route row edit in the flipping PR (`opencode-route-config.ts:62-67`) + flag flip | Operator agent can do the PR/flag steps; tenant agent cannot enable, and cannot even read why a route is off | ⚠️ Finding 2 |
| Qualification / eligibility state | Engine row shows `enabledForNewRuns=false` + `rolloutEnabled` only (`route.ts:41-42`); `qualifications[]` (synthetic-only, evidence ref) in the definition is never serialized | Same blind spot: deny reasons (`register_unverified`, `residency`, `cap_exceeded`, `subscription_provider`) exist only as server return values | ❌ Finding 2 |
| Run audit (route decision) | `buildOpencodeRouteDecisionEvent` emits route/provider/model/billing/register/credential-source per run (`opencode-route-config.ts:239-261`, emitted in `opencode-code-adapter.ts:236`) | No reader surface — no API, log consumer, or prompt context wired in this PR (`onRouteDecision` has no production caller) | ⚠️ Finding 2 |
| In-product agent tool to switch engine/model | None (true for claude-code/codex today as well) | The sandbox agent cannot self-switch harness — correct under DC-1; a chat agent with HTTP tooling can call the settings API | ✅ parity with baseline |

## Findings

### P2-1 — xAI BYOK route has no key-association path (orphan route)

- Location: `server/opencode-route-config.ts:148-159` (route) vs
  `app/api/keys/route.ts:133-151` (write allowlist: anthropic, openai only);
  read side `server/opencode-credential-provider.ts:79-86`.
- Impact: When register#6 confirms, `opencode-xai-byok` can resolve yet no
  tenant can ever store the credential it leases — the route is dead by
  construction, and the failure surfaces only as
  `opencode_credentials_missing` at run time. User and agent are equally
  blocked, which is parity of a broken capability.
- Fix: Before register#6 enables, extend the `/api/keys` allowlist (and
  `validateToken`) to `xai`, or annotate the route row unreachable-until-then
  so the enumeration surface doesn't advertise it. Anthropic/openai BYOK and
  all Model-1 routes are unaffected.

### P2-2 — Eligibility state is computed but invisible: no read parity for "why is OpenCode off?"

- Location: `server/opencode-route-config.ts:200-234` (`resolveOpencodeRoute`,
  `enumerateResolvableOpencodeRoutes` — no production caller, test-only);
  `app/api/dashboard/settings/agent-engine/route.ts:41-42` (serializes only
  `enabledForNewRuns` + `rolloutEnabled`); decision event emitted but
  unconsumed (`opencode-code-adapter.ts:236`, `onRouteDecision` unused in prod).
- Impact: A tenant (or their agent) asking "why can't I use the OpenCode
  engine / this model?" gets one opaque boolean. The three independent gates
  (registry `enabledForNewRuns`, Flagsmith rollout, per-route register cell +
  residency + cap) collapse into one bit with no reason, no data-class
  (synthetic-only) disclosure, and no per-route list. Context parity fails:
  the server knows the answer in structured form and shows it to no one.
  (Also note, per the settled Guard-1 finding: the factory re-checks only a
  subset — subscription, register, data class — so even internally the
  explanation differs by entry point.)
- Fix: Serialize the existing `qualifications[]` summary and a coarse
  unavailable-reason per engine in the settings GET (the data already
  exists in `agent-engine-reviewed-definitions.ts:38-49`), and wire
  `onRouteDecision` to the existing run-audit/observability sink so the
  decision event is at least operator-readable. No new write surface needed.

### P3-1 — Model/route selection is code-only; no enumeration surface for user or agent

- Location: `server/opencode-route-config.ts:68-173` (fixture `modelId`s,
  config-off rows); enablement procedure stated at lines 62-67.
- Impact: "Any model freely" (plan row 3) is currently operator-PR-by-hand:
  there is no API — for UI or agent — to list eligible routes/models or to
  select one per tenant/run. Consistent with the settled DCs (cells are
  data, flips land in PRs), so this is filed as a parity observation with a
  forward requirement rather than a defect: the first PR that adds a model
  picker UI without a preceding read API creates an orphan feature.
- Fix (at first enablement, not now): expose a read-only routes/models
  listing (the resolver + enumeration function already exist) before any
  picker; selection itself appropriately stays operator-gated.

### P3-2 — Flag/runtime wiring is observable but not yet reachable

- Location: `lib/feature-flags/server.ts:347-352` (`isOpencodeEngineEnabled`
  — no production caller; consumed indirectly via `isEngineRolloutEnabled`
  in the settings route); `server/opencode-web-runtime.ts:60-108`
  (`createOpencodeWebEngineFactories` — no production caller).
- Impact: Parity-wise the flag flip *is* tenant-observable (`rolloutEnabled`
  in settings GET), which is better than codex-era invisibility. But no
  user or agent action can reach the factory until session wiring calls it,
  so today "enable the flag" would change what settings display without
  changing what runs. Pre-existing codex pattern; noted so the wiring PR
  treats flag+registry+route as one discoverable act.
- Fix: In the wiring change, gate factory construction on the same
  `isEngineRolloutEnabled` read the settings route uses (one mechanism —
  also the settled Guard-1 direction), so display state and dispatch state
  cannot diverge.

## What's working well

- Engine selection reuses the existing authenticated API + persisted binding;
  the runtime explicitly refuses client-selected auth mode and reads the
  persisted mode (`opencode-web-runtime.ts:110-122`) — action parity without
  a trust-boundary regression.
- BYOK leases read the exact `api_keys` store the settings UI writes
  (shared workspace; no agent-only shadow store, no key materialization).
- The route-decision event is well-shaped for future context injection
  (ids and states, never secrets) — the P2-2 fix is wiring, not redesign.
- Default-off everywhere (`enabledForNewRuns: false`, flag mirror `=0`,
  every register cell UNVERIFIED/EXCLUDED/UNKNOWN) means the parity gaps
  above are enablement-time, not user-facing today.

## Agent-Native Score

- **4/8 capabilities agent-accessible** (engine select, flag read,
  anthropic/openai BYOK write+read, run dispatch via API-driven binding);
  2 partial (route audit emitted-not-readable, flag observable-not-reachable);
  2 missing (xai BYOK write path, eligibility/route read surface).
- **Verdict: NEEDS WORK at enablement time; PASS as a synthetic-only,
  default-off substrate.** No P1: nothing user-visible is broken today
  because nothing is enabled.

## Recommendations (prioritized)

1. (P2-1) Either add `xai` to the `/api/keys` allowlist+validation or mark
   `opencode-xai-byok` unreachable in the route table until that lands.
2. (P2-2) Surface qualification summary + unavailable-reason in settings GET;
   wire `onRouteDecision` to an existing audit sink.
3. (P3-1) Land a read-only routes/models enumeration API before any picker UI.
4. (P3-2) Wire dispatch through the same rollout read the settings route uses.
