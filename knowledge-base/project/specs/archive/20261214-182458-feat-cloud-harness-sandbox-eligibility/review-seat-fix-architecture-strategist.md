SEAT architecture-strategist verdict=1/3/1

# Fix-round re-check — architecture-strategist — PR #14165

Head: `e1944d667ccf19b5575b92d63f821952382a98d8` · Range: `5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD`
Prior: `review-seat-architecture-strategist.md` (2/3/2). Counts below = remaining
issues in the FIX diff only, re-running the prior repros (resolver callers,
composition registration, qualification gate, C4/ADR edges, binary resolution).

## Fixed since prior report (credit)

- Resolver subset (prior P1-1, subset arm): `createOpencodeWebEngineFactories`
  now calls `resolveOpencodeRoute` (`opencode-web-runtime.ts:94-101`), threading
  `euTenant`/`capWithinLimit`/`billingModel`, rejects billing≠authMode
  (`opencode-web-runtime.ts:124-127`), and flag-OFF returns no opencode factory
  (`opencode-web-runtime.ts:87-93`). Residency/cap/subscription/CONFIRMED are
  decided in one resolver (`opencode-route-config.ts:252-276`).
- Synthetic qualification expiry (prior P2-3): finite bound
  `2026-12-28T00:00:00Z` (`agent-engine-reviewed-definitions.ts:13,54`), no
  longer `Number.MAX_SAFE_INTEGER`; adapterVersion embeds pinned binary version.
- Duplicated engine id (prior P3-1, main arm): single definition
  `opencode-route-config.ts:15`; adapter no longer defines its own
  (`opencode-code-adapter.ts:16-22` imports only), definitions import from
  route-config (`agent-engine-reviewed-definitions.ts:4`).
- Dead audit `enabled` + unwired endpoint assertion (prior P3-2, main arms):
  `buildOpencodeRouteDecisionEvent` carries `enabled` (`opencode-route-config.ts:371`);
  adapter emits deny/allow (`opencode-code-adapter.ts:279,309`);
  `assertOpencodeEndpoint` has production callers (`opencode-launcher.ts:228`,
  `opencode-code-adapter.ts:304`).

## Remaining findings (FIX diff only)

### P1-1 — Chokepoint invoked by web-runtime, but still not the sole construction gate; no production caller

- No production caller: grep of `apps/web-platform` for
  `createOpencodeWebEngineFactories(` / `...ForBinding(` hits only the
  definitions (`opencode-web-runtime.ts:74,180,191`) and
  `test/opencode-web-runtime.test.ts`. The resolver is therefore still not on
  any production dispatch path; Guard 1 holds only for a caller who chooses
  this factory.
- Bypassable composition registration remains: the exported generic composer
  registers `factories.opencode` on a caller-supplied boolean alone —
  `opencodeEnabled === true` + transport + auth
  (`agent-engine-adapter-composition.ts:18,32-34`) — with no resolver result,
  route, or qualification lookup. Any holder can call
  `composeReviewedEngineFactories({opencodeEnabled:true,…})` directly, or
  invoke a returned `factories.opencode()` without
  `createReviewedEngineAdapter`. The census still allowlists exactly this
  module (`test/opencode-credential-gauntlet.test.ts:213`,
  `allowed = {opencode-code-adapter.ts, agent-engine-adapter-composition.ts}`),
  certifying the bypass-capable path as canonical (prior P1-2, narrowed).
- Trust object unchanged: `route` is a plain caller-supplied object and
  `euTenant`/`capWithinLimit` are caller booleans
  (`opencode-web-runtime.ts:33,38-39,94-101`); no opaque/branded mint exists.
  A caller fabricating `{registerCellState:"CONFIRMED",…}` + `true` flags
  passes construction. The mechanism is convention at the web-runtime seam,
  not a property of composition.

### P2-1 — Qualification gate still optional on the normal dispatch path

`createReviewedEngineAdapter` skips `registry.resolve` entirely when no
`selection` is supplied, falling back to `registry.get`
(`agent-engine-adapter-factory.ts:18-25`); it then checks only
`enabledFor*Runs` (`:33-34`). Dispatch supplies a selection only via the
optional `egress` field (`agent-engine-dispatch.ts:141,162-168`), and the
egress requirement fires only for `codex`
(`agent-engine-dispatch.ts:103-107`). For opencode (local transport) the
ordinary paths (`dispatchConversationEngineRun`/`dispatchRoutineEngineRun`,
`agent-engine-dispatch.ts:206-216,220-231`) therefore never consult the
recorded qualification — expiry, capabilities, authMode/dataClass
(`agent-engine-reviewed-definitions.ts:48-61`). `enabledForNewRuns:false`
currently masks this (prior P2-3/P1-2 compound), but qualification does not
gate factory composition or dispatch as claimed; flipping the enable flag
alone would activate an unqualified-by-selection path.

### P2-2 — C4 / ADR-349 credential-proxy component and adapter→route-config edge still drawn as built

Unchanged in the fix tree: `model.c4:242-245` draws `opencodeCredentialProxy`
as a built loopback proxy; edges at `model.c4:530-531`
(`opencodeLauncher -> opencodeCredentialProxy -> egressForwarder`) and
`model.c4:527` (`opencodeAdapter -> opencodeRouteConfig` "Resolves only
CONFIRMED, residency-eligible, non-subscription routes before spawn").
In code there is still no proxy server/e­gress-forwarder instantiation for
OpenCode; production routes are `credentialShape:"proxy"` with no
`proxyBaseUrl` (`opencode-route-config.ts:108,134,160,173`, no `proxyBaseUrl`
in those rows) and spawn refuses them (`opencode-code-adapter.ts:299-301`).
The adapter imports only `assertOpencodeEndpoint`/
`buildOpencodeRouteDecisionEvent`/`normalize…` from route-config
(`opencode-code-adapter.ts:16-22`) — never `resolveOpencodeRoute`; the actual
resolver call lives in `opencode-web-runtime.ts:94`, a module with no C4
component. ADR-349 §3 (`ADR-349…md:26`) still asserts the loopback proxy as
decision state. The misattributed edge and unbuilt proxy remain (prior P2-1).

### P2-3 — Binary resolution still contradicts ADR-349 §5 pinned-only claim

ADR-349 §5: binary "resolved from the pinned image path first; absence fails
typed, never silently falls back to a PATH-discovered binary"
(`ADR-349…md:28`). Code unchanged in substance:
`BINARY_CANDIDATES = [OPENCODE_BINARY_PATH, "/usr/bin/opencode"]`
(`opencode-launcher.ts:143`) and an `OPENCODE_BIN` env candidate is placed
*ahead* of the pinned path (`opencode-launcher.ts:157-160`). Absence of the
pinned binary therefore falls back to a host/env binary instead of failing
typed; the docstring (`opencode-launcher.ts:145-149`) rewrites the claim to
"pinned first, then the host path" without an ADR amendment (prior P2-2).

### P3-1 — Residual dead/misstated surface

`enumerateResolvableOpencodeRoutes` (`opencode-route-config.ts:282-297`) still
has no server caller (grep: definition + `test/opencode-route-config.test.ts`
only). The route-config header still claims "Dependency-free on purpose"
(`opencode-route-config.ts:2-4`) while importing/re-exporting
`agent-auth-env-vars` (`opencode-route-config.ts:13,328`). Minor drift, same
class as prior P3-1/P3-2 residue.

## Not verified:

- No test suites run by this seat (static repro re-run only; run discipline).
- Full FIX-diff file list/stat (no `git diff` run — guard `unsupported-harness`;
  remaining-gaps scoped by the five named repro areas and the files they touch).
- `model.likec4.json` regeneration state vs `model.c4`, ADR-272/278 texts,
  Dockerfile stages beyond the pin, and credential-provider internals.
- Whether a production caller of the web-runtime factories exists outside
  `apps/web-platform/{server,app,test}` (grep covered that tree).
