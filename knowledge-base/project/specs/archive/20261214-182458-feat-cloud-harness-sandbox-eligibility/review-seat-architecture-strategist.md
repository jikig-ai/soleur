# Review seat — architecture-strategist (design-validity pass) — PR #14165

Head: `5c3d1b2c739d7729a290b9b9c7abb83d8922d867` · Range: `origin/main...HEAD` · Lens: per-mechanism
"which requirement, and does a simpler mechanism already satisfy it?"; composition tracing; C4/ADR fidelity.

## Architecture overview (relevant slice)

Reviewed-engine dispatch already had three gates before this diff: feature flag
(`isEngineRolloutEnabled` in `lib/feature-flags/server.ts`), registry
enabled/qualification (`agent-engine-registry.ts:resolve`, checked in
`agent-engine-adapter-factory.ts:createReviewedEngineAdapter`), and factory
composition (`agent-engine-adapter-composition.ts:composeReviewedEngineFactories`).
This diff adds a fourth: `opencode-route-config.ts` route resolution
(`resolveOpencodeRoute`), wired — partially — through a new
`opencode-web-runtime.ts`. ADR-349 names the route config "the eligibility
chokepoint" and the plan's Guard 1 claims: "a factory exists only when the route
resolver returns an enabled route, and `EngineAdapter.start` cannot be reached
except through that factory."

## Findings

### P1-1 — The claimed chokepoint is not on any production path, and the path that exists re-implements a weaker subset over a trusted object

- `resolveOpencodeRoute` (`opencode-route-config.ts:200`) has **zero production
  callers** (grep: only `test/opencode-route-config.test.ts`). Guard 1's
  "no spawn without CONFIRMED + residency + cap" therefore holds nowhere in
  server code today.
- `createOpencodeWebEngineFactories` (`opencode-web-runtime.ts:60`) instead
  re-checks two of the resolver's five conditions (subscription provider,
  `registerCellState === "CONFIRMED"`) plus the customer-data refusal, and
  silently drops the other three: EU residency (`euTenant`/`euEligible`),
  founder-cap (`capWithinLimit`), and — not even in the resolver's request
  shape at this layer — route `billingModel` vs selected `authMode`. A
  `byok` routeobject paired with a Model-1 provider (or vice versa) passes
  construction; only `auth.mode === options.authMode` is checked (:82).
- The `route` parameter is a plain caller-supplied `OpencodeRoute` object.
  The doc comment "A route already resolved enabled by opencode-route-config"
  (:25) is a trust assumption, not a mechanism: any caller can fabricate
  `{ registerCellState: "CONFIRMED", … }` and construction proceeds. The
  resolver is thus neither necessary (bypassed by object fabrication) nor
  sufficient (its residency/cap arms are dropped downstream).

Simpler mechanism that satisfies the same requirement: make
`createOpencodeWebEngineFactories` call `resolveOpencodeRoute(
OPENCODE_PRODUCTION_ROUTES, …)` itself (threading `euTenant`/`capWithinLimit`
through its options) and delete the duplicated subset checks; or return an
opaque/branded resolved-route type only the resolver can mint. Either makes
Guard 1 a property of the code instead of a comment. As-is, safety today rests
on the absence of any production caller (`isOpencodeEngineEnabled` also has no
server caller) and on `enabledForNewRuns: false` — i.e. on non-wiring, not on
the chokepoint the ADR advertises.

### P1-2 — Qualification/enablement do not gate factory composition; the census allowlist legitimizes the bypass-capable paths

- Plan Guard 1: "a direct `createOpencodeCodeAdapter` call outside [the binding
  factory] is the bypass the census test greps for." The census
  (`test/opencode-credential-gauntlet.test.ts:198`) allowlists exactly
  `agent-engine-adapter-composition.ts` — the generic composition function that
  registers `factories.opencode` for **any** caller supplying
  `opencodeTransport + opencodeAuth`, with no route, registry, or qualification
  lookup (`agent-engine-adapter-composition.ts:28-31`). Census-green therefore
  certifies the bypass path as canonical.
- `createReviewedEngineAdapter` only enforces `enabledFor*Runs` (and
  `registry.resolve` qualification checks) if the caller routes through it
  *with* a `selection`; without `selection` it skips qualification entirely
  (`agent-engine-adapter-factory.ts:18-25`). Nothing stops a holder of the
  `Partial<Record<string, EngineAdapterFactory>>` returned by
  `createOpencodeWebEngineFactories` from invoking `factories.opencode()`
  directly — no enabled check, no qualification check, spawn reached.
- `createOpencodeLauncher` and `createOpencodeRunTransport` are exported
  spawn-capable constructors outside the census's regex (`createOpencodeCodeAdapter\(`),
  and `opencode-web-runtime.ts:125` re-exports `createOpencodeCodeAdapter` as a
  public surface of the runtime module.

So the answer to "does qualification actually gate at factory composition as
claimed?" is no: composition is qualification-blind; gating exists only at a
downstream dispatch helper that composition's consumers are not forced to use.
The pre-existing registry+flag mechanism already provided this gate; the diff
adds a parallel construction path beside it rather than through it.

### P2-1 — C4 / ADR-349 draw a credential-proxy component and an adapter→route-config resolution edge that the code does not implement

- `model.c4` adds `opencodeCredentialProxy` and edges
  `opencodeLauncher -> opencodeCredentialProxy` ("Loopback proxy baseURL") and
  `opencodeCredentialProxy -> platform.webapp.egressForwarder` "(ADR-278 pattern)".
  In code there is no proxy server, no instantiation of any egress forwarder for
  OpenCode, and every production route in `OPENCODE_PRODUCTION_ROUTES` has
  `credentialShape: "proxy"` with **no `proxyBaseUrl`** — `writeOpencodeProxyTenantConfig`
  throws `opencode_proxy_unconfigured` for all of them. `assertOpencodeEndpoint`
  (the claimed exact-host assertion) likewise has no production caller. ADR-349
  §3 ("stamped server-side at a loopback credential-injecting proxy") and the C4
  container description describe a component that exists only as a config shape
  and a placeholder env value.
- The edge `opencodeAdapter -> opencodeRouteConfig` ("Resolves only CONFIRMED,
  residency-eligible, non-subscription routes before spawn") misattributes the
  (partial) check: the adapter imports only `buildOpencodeRouteDecisionEvent`
  from route-config and never calls `resolveOpencodeRoute`; the checks that do
  exist live in `opencode-web-runtime.ts`, which is not a C4 component at all.
  The C4 model thus certifies two edges the code does not have, while the module
  that actually performs the (subset) gating is undrawn.

Per the repo's own C4 discipline (layouted model fed from prose), drawing
unbuilt components as built is a fidelity defect, not a style one: the diagram
is the artifact future readers will trust for the egress/credential boundary.

### P2-2 — Binary resolution contradicts ADR-349 §5's pinned-only claim

ADR-349 §5: the binary "is resolved from the pinned image path first; absence
fails typed, never silently falls back to a PATH-discovered binary." Code:
`BINARY_CANDIDATES = [OPENCODE_BINARY_PATH, "/usr/bin/opencode"]`
(`opencode-launcher.ts`), plus an `OPENCODE_BIN` env override candidate ahead
of both. Either fallback accepts an unpinned, unverified binary in place of the
SHA256-pinned Stage-3 artifact. If a host fallback is a deliberate dev
convenience, the ADR sentence (or the candidates) should say so; as written the
ADR asserts a property the code violates.

### P2-3 — A resolve()-passing synthetic qualification is recorded before the gauntlet that is its evidence, with a never-expiring horizon

`agent-engine-reviewed-definitions.ts:38-49` records a `byok`/synthetic
qualification with `expiresAt: Number.MAX_SAFE_INTEGER` and
`evidenceRef` pointing at the adapter-design exploration doc. The residuals
state the real-sandbox gauntlet arm is NOT RUN. Structurally, `registry.resolve`
will treat this as a live qualification forever (expiry check `q.expiresAt >
selection.now` always true). The `enabledForNewRuns: false` flag is currently
the only thing keeping it inert — which compounds P1-2: the qualification
record is written to be permanent and evidence-thin, so the day enablement
flips, there is no expiry forcing re-measurement. A bounded expiry tied to the
Phase-5 gauntlet would make the qualification mechanism earn its place; a
never-expiring synthetic entry is ceremony.

### P3-1 — Duplicated `OPENCODE_ENGINE_ID` definitions; "dependency-free" route-config imports the agent graph's edge

`OPENCODE_ENGINE_ID` is defined independently in `opencode-route-config.ts:15`
and `opencode-code-adapter.ts:20` (same literal, `as const`), and
`agent-engine-reviewed-definitions.ts` imports it from the *adapter*.
`opencode-route-config.ts` also imports `deriveOpencodeCredentialEnvVars` from
`agent-auth-env-vars.ts`, despite its header "Dependency-free on purpose" and
that file's own "structural input (no import of the route-config module) keeps
this file dependency-free" rationale. No cycle today, but two sources of truth
for the engine id plus a mis-stated dependency claim is exactly the drift the
pin-agreement discipline elsewhere in this diff guards against. One definition,
imported by the other, is the simpler mechanism.

### P3-2 — Dead/exported-but-unconsumed mechanism surface

`buildOpencodeRouteDecisionEvent` accepts `enabled: boolean` and `void`s it —
a dead parameter on the audit path (the transport hard-codes `enabled: true`,
`opencode-code-adapter.ts:240`, so the FR7 event cannot represent a denied
decision). `assertOpencodeEndpoint` and `enumerateResolvableOpencodeRoutes`
are exported, tested, and have no production consumer. Each is small; together
they are mechanism built for a wiring that P1-1 shows does not exist yet —
prefer deleting or wiring over carrying.

## What holds (credit where due)

- Production route table is genuinely default-deny: all eight rows are
  non-CONFIRMED, modelIds are fixtures, and the enumeration test pins
  `enumerateResolvableOpencodeRoutes(OPENCODE_PRODUCTION_ROUTES) === []`.
- Sandbox-config additions are additive-optional (absent opts ⇒ byte-identical
  config), and the Guard-2 derivation point (`deriveOpencodeCredentialEnvVars`)
  is a single source — the right shape, whatever its wiring gaps.
- Dockerfile pin + pin-agreement test mirror the Claude precedent faithfully.

## Compliance check

- ADR-349 exists and is thorough; deviations above are between the ADR's claims
  and the code (P1-1, P2-1, P2-2), i.e. the ADR is currently *aspirational* on
  the chokepoint (§2), proxy (§3), and binary resolution (§5) — its own status
  line ("target state") partially covers this, the plan's Guard 1 assembly claim does not.
- No new circular dependency found; `agent-auth-env-vars` remains a leaf.
- Layering: route-config-as-leaf is sound intent, undermined only by the
  duplicated constant (P3-1).
- Principles register: not read this pass (see Not verified) — no AP-NNN claim made.

## Recommendations (priority order)

1. Wire `resolveOpencodeRoute` as the sole construction gate inside
   `createOpencodeWebEngineFactories` (residency + cap + billing-mode match
   included), and brand/opaque the resolved route so fabrication is impossible.
2. Make composition registry-aware for `opencode` (or remove `opencode` from
   the generic composition allowlist): a factory should be constructible only
   through the binding factory, and a census that allowlists the generic
   composer is certifying the bypass.
3. Either build the loopback proxy + forwarder leg or draw it in C4/ADR-349 as
   unbuilt (planned component, dashed/absent), and fix the
   adapter→route-config edge to originate at the web-runtime module.
4. Drop the `/usr/bin/opencode` / `OPENCODE_BIN` fallbacks, or amend ADR-349 §5.
5. Bound the synthetic qualification's `expiresAt` to the Phase-5 gauntlet;
   de-duplicate `OPENCODE_ENGINE_ID`; drop the dead `enabled` audit parameter.

## Not verified

- Test suites: none run by this seat (run discipline: suites named by the lead's
  question only; this pass was static tracing). Semgrep receipt taken as given.
- `knowledge-base/engineering/architecture/principles-register.md` (if present),
  the ADR-030 diff body, ADR-272/278 texts, credential-provider internals,
  Dockerfile stages beyond the Stage-3 pin hunk shown, and all test files beyond
  the gauntlet-census and web-runtime excerpts cited.
- Whether any production caller of `createOpencodeWebEngineFactories` /
  `isOpencodeEngineEnabled` exists outside the grepped trees (`server/`, `app/`,
  `components/`, `lib/` under `apps/web-platform`) — grep covered those; other
  trees (scripts, workers) not searched.
