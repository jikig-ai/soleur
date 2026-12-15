# Code Simplicity Review — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Seat: code-simplicity-reviewer (design-validity / simplicity lens)
Head: `5c3d1b2c739d7729a290b9b9c7abb83d8922d867`, range `origin/main...HEAD`
Lens question per mechanism: which requirement does it satisfy, and does a simpler
mechanism already in the repo satisfy it?

No dissent from settled decisions DC-1…DC-10. Where a finding touches DC-5
(proxy-first, env only on gauntlet measurement) it argues the code got *ahead* of
that ruling's measurement, not against the ruling.

## Simplification Analysis

### Core Purpose

Deliver, behind a default-OFF flag and synthetic-only qualification, the OpenCode
third engine: an eligibility chokepoint (Guard 1: no spawn without a CONFIRMED
cell + qualification + residency), a credential deny census (Guard 2: injected
set == denied set), a subprocess launcher/adapter mirroring the Codex precedent,
and a pinned binary. No customer data, no real credential, no enabled route in
this PR — by design (DC-3, DC-8).

### Unnecessary Complexity Found

#### P1-1. Guard 1 exists twice; the production path uses neither copy faithfully

- `resolveOpencodeRoute` (`opencode-route-config.ts:200-223`) is the stated
  chokepoint (subscription, route match, CONFIRMED, residency, cap). Its only
  callers are tests (`test/opencode-route-config.test.ts`).
- The production constructor `createOpencodeWebEngineFactories`
  (`opencode-web-runtime.ts:68-73`) re-implements a *subset* inline
  (subscription + CONFIRMED + customer-dataClass refusal) and silently drops
  residency, cap, billing-model match, and `engineId`. Its doc comment at
  line 25 says the route arrives "already resolved enabled" — if true, these
  re-checks are dead; if false, they are an incomplete second implementation.
  Either way there are now two eligibility vocabularies a second file must learn.
- `enumerateResolvableOpencodeRoutes` (`opencode-route-config.ts:226-234`) is a
  third partial copy (subscription + CONFIRMED, no residency/cap), test-only.
- Plan Guard 1 assembly text requires "a factory exists only when the route
  resolver returns an enabled route." The code does not do that.

Simplification: pick one owner. `createOpencodeWebEngineFactories` should call
`resolveOpencodeRoute([options.route], {providerId, modelId, billingModel:
options.authMode, euTenant, capWithinLimit})` (adding the two request fields to
`OpencodeWebRuntimeOptions`), and `enumerateResolvableOpencodeRoutes` should be
deleted or expressed through the resolver. One mechanism, one place to change
when a Phase 5 gate is added.

#### P2-1. Dead egress machinery copied from Codex, ahead of its own measurement

- `assertOpencodeEndpoint` (`opencode-route-config.ts:280-293`): zero callers,
  zero tests in the OpenCode tree (grep: definition only). The Codex original
  (`codex-code-adapter.ts:48`) at least has a test suite pinning it.
- `egressHosts` is populated on all 8 production routes and every test fixture,
  and read by no production code. `proxyBaseUrl` is set on no production route,
  so `writeOpencodeProxyTenantConfig` (`opencode-launcher.ts:106-129`) can never
  succeed on a production row — it is exercised only by tests with a hand-made
  loopback route.
- DC-5 settles "proxy-first, env+deny only on gauntlet measurement," and the
  stated residual is that the real-sandbox gauntlet arm was NOT RUN. Building
  the proxy config writer + endpoint assertion now freezes the unmeasured
  mechanism's shape; if the gauntlet measurement picks env for a provider, this
  surface is thrown away or, worse, kept "just in case."

Simplification: delete `assertOpencodeEndpoint` and the `egressHosts` fields
until the proxy leg has a consumer (the Phase 5 broker/proxy path that stamps
keys server-side); keep `writeOpencodeProxyTenantConfig` only if it is wired
into `createOpencodeRunTransport.spawn` — currently `spawn`
(`opencode-code-adapter.ts:230-255`) never calls it, so proxy-shape routes
spawn with a placeholder env var and no tenant config at all.

#### P2-2. Test-only wiring presented as production wiring (Guard 2 opts, production routes, flag helper)

- `buildAgentSandboxConfig` gained `opencodeCredentialEnvVars` /
  `opencodeDenyReadRoots` opts (`agent-runner-sandbox-config.ts:472-475,640,787`).
  No production caller passes them — only `test/opencode-credential-gauntlet.test.ts:59,184`.
  The one production callsite (`agent-runner-query-options.ts:444`) does not.
- `OPENCODE_PRODUCTION_ROUTES` has zero production callers (grep over
  `server/ lib/ app/` returns only its definition). Nothing derives the Guard 2
  census from it in a real dispatch.
- `isOpencodeEngineEnabled` (`lib/feature-flags/server.ts:347`) has no caller
  (the generic `ENGINE_ROLLOUT_FLAGS["opencode"]` entry is the reusable part and
  matches the Codex precedent, whose named helper is likewise test-only today).

This is defensible scaffolding for the synthetic phase, but as shipped the
Guard 2 "wiring" is a test exercising an opt nobody supplies. Simpler and more
honest: either derive at the existing callsite —
`deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)` is already a
one-line, dependency-free call in `agent-auth-env-vars.ts`, the file
`buildAgentSandboxConfig` already imports — or defer the two opts to the
dispatch-wiring change and let the gauntlet call the derivation directly.
Carrying both the derivation point *and* a caller-supplied opt doubles the
surface a maintainer must keep consistent.

#### P2-3. Production routes carry spawnable-looking fixture modelIds

All 8 rows of `OPENCODE_PRODUCTION_ROUTES` use placeholder modelIds
(`anthropic/claude-opus-fixture`, `openai/gpt-fixture`, `xai/grok-fixture`,
`gemini-vertex/gemini-fixture`, `deepseek/deepseek-fixture`), and
`buildOpencodeRunArgs` passes `route.modelId` verbatim to `-m`. The plan's
enablement story is "a cell flip changes exactly the flipped route's state" —
flipping a cell to CONFIRMED (the one-line Phase 5 change) would make a
nonexistent model resolvable and spawnable. The placeholder pretends to be a
real, launchable configuration; the all-off property currently rests on cell
state alone, one field away from a broken-but-enabled route.

Simplification: make the placeholder structurally inert — e.g. modelIds that
cannot be a real `provider/model#variant` (`fixture://…` or empty until the
flip PR supplies the probed real id), or a resolver assertion that a CONFIRMED
route's modelId is not a `*-fixture`. The flip PR then has to touch the model
field consciously, which is the correct forcing function.

#### P2-4. One engine id, two definitions, three import paths

`OPENCODE_ENGINE_ID` is defined independently at `opencode-route-config.ts:15`
and `opencode-code-adapter.ts:20`. `agent-engine-reviewed-definitions.ts:4`
imports it from the adapter; the launcher and resolver use the route-config
copy. The Codex precedent defines its id once (`codex-code-adapter.ts:11`) and
everyone imports that. Two literals can drift silently — the reviewed registry
and the resolver would then disagree about which engine a route belongs to,
with no type error. Same class, smaller: `opencode-launcher.ts:6` re-exports
`OPENCODE_BINARY_PATH` from route-config, and `opencode-web-runtime.ts:125`
re-exports `createOpencodeCodeAdapter`, giving a second import path for both
symbols (and forcing the gauntlet bypass census to allowlist a re-export file).

Simplification: define `OPENCODE_ENGINE_ID` once in `opencode-route-config.ts`
(the adapter already imports that module), import it in the adapter, and drop
both re-export lines. Net: fewer canonical sources, census allowlist shrinks.

### Code to Remove

- `opencode-route-config.ts:280-293` — `assertOpencodeEndpoint`, no caller/test. (−14)
- `opencode-route-config.ts` `egressHosts` field + 8 row values — no prod reader. (−9)
- `opencode-route-config.ts:253-259` — `enabled` opt on
  `buildOpencodeRouteDecisionEvent`, immediately `void`ed; sole caller passes
  the constant `true` (`opencode-code-adapter.ts:240`). A parameter that is
  documented-by-void is a trap for the next caller. (−3)
- `OpencodeRoute.engineId` field + 8 row literals + resolver filter
  (`opencode-route-config.ts:45,215`) — in a module that only ever holds
  OpenCode routes, `r.engineId === OPENCODE_ENGINE_ID` is dead generality. (−10)
- `opencode-launcher.ts:6`, `opencode-web-runtime.ts:125` — re-export shims. (−2)
- `opencode-launcher.ts:131,146` — `/usr/bin/opencode` host fallback and the
  `OPENCODE_BIN` env override in `resolveOpencodeBinary`: no production caller
  passes `env`; the Dockerfile contract is one pinned path
  (`/usr/local/bin/opencode`, SHA-verified). A second, unpinned host binary
  source contradicts the pin discipline the Dockerfile and
  `test/opencode-binary-pin.test.ts` exist to enforce. Keep the `exists` test
  seam if needed; drop the extra candidates. (−5)
- Estimated total: ~43 prod lines, plus matching fixture churn (~5% of the
  ~1,120 new production lines). Bigger than the line count: every item above
  is a second place a future editor must look.

### Simplification Recommendations

1. Collapse Guard 1 into the resolver (P1-1). Current: three partial copies.
   Proposed: one resolver, called by the web-runtime factory; delete
   `enumerateResolvableOpencodeRoutes` or re-express it via the resolver.
   Impact: −1 mechanism to learn; Phase 5 gates (residency/cap) then cannot be
   forgotten in a second copy.
2. Delete-or-wire the egress/proxy surface (P2-1). Current: assertion + hosts +
   config writer with no production path. Proposed: remove until the Phase 5
   proxy consumer exists, or call the writer from `spawn` for proxy routes and
   assert the endpoint against `egressHosts` there. Impact: removes a frozen
   guess ahead of the gauntlet measurement DC-5 says must decide the shape.
3. Derive, don't pass, the Guard 2 census (P2-2). Current: caller-supplied opts
   with no caller. Proposed: `buildAgentSandboxConfig` derives from
   `OPENCODE_PRODUCTION_ROUTES` via the existing `deriveOpencodeCredentialEnvVars`
   (already dependency-free in `agent-auth-env-vars.ts`), or the opts land with
   the dispatch wiring that will supply them. Impact: one derivation point
   actually exercised in production, not only in the gauntlet test.
4. Make placeholder modelIds inert (P2-3) and single-source the engine id (P2-4).
   Impact: the Phase 5 "config-only flip" becomes incapable of enabling a
   fixture model by accident.

### YAGNI Violations

- `assertOpencodeEndpoint` + `egressHosts` — copied from Codex ("mirror") with
  no consumer; Codex's copy is at least test-pinned and sits on a live egress
  path. Mirror-the-shape is not a requirement.
- `createOpencodeLauncher` thunk opts (`environment: () => env`,
  `buildArgs: () => args` at `opencode-web-runtime.ts:97-98`): the single
  production caller wraps plain values in closures to satisfy a
  function-shaped interface, and `killEscalationMs` exists only for tests.
  Passing `args`/`env` values directly is strictly simpler; keep the spawn
  seam, drop the thunk layer. (P3)
- BYOK and Model-1 providers duplicate the lease-arming skeleton
  (`loggedOut` latch, TTL default, try/decrypt/zeroize → lease object) in
  `opencode-credential-provider.ts:24-70` and `:103-137`. One internal
  `armLease(mode, providerId, loadToken)` would remove ~15 lines and one copy
  of the logout/TTL contract. (P3)
- `OpencodeWebRuntimeOptions.spawnImpl`, `rootsFor`, `additionalFactories`,
  `createOpencode` test seams are consistent with the Codex precedent and are
  exercised by tests; not flagged — precedent-shared seams are the cheap kind.

### Hidden Assumptions

- Synthetic qualification never expires: `expiresAt: Number.MAX_SAFE_INTEGER`
  (`agent-engine-reviewed-definitions.ts`, opencode entry). "Synthetic-only"
  therefore rests entirely on `enabledForNewRuns: false` + the web-runtime
  customer refusal, not on expiry. If either is relaxed in a future flip, the
  synthetic evidence silently becomes a perpetual customer qualification.
  Suggested fix: a finite synthetic expiry, or an inline comment naming the two
  load-bearing gates (the registry comment gestures at this; make it explicit
  at the `expiresAt` line).
- `buildOpencodeRouteDecisionEvent.enabled` assumed the caller might emit for a
  disabled route; the `void` hides that no caller does. Removing the opt (above)
  makes the assumption visible instead of encoded.
- `resolveOpencodeBinary`'s candidate list assumes `/usr/bin/opencode` on a
  host is the same pinned binary as the image's — unasserted and unversioned.
  If the host path is kept, assert `OPENCODE_BINARY_VERSION` against it; simpler
  to drop (above).

### Goal Verification

- [Criterion: Guard 1 — no spawn without CONFIRMED cell + qualification + residency (plan §Assembly, spec FR1/FR2/FR6)]
  [Verdict: unmet as assembled] [Evidence: resolver exists
  (`opencode-route-config.ts:200`) but production factory re-checks only a
  subset (`opencode-web-runtime.ts:68-73`); residency/cap/billing checks have
  no production caller.]
- [Criterion: Guard 2 — injected-set == denied-set census (`agent-auth-env-vars.ts` derivation, sandbox deny)]
  [Verdict: met in test, unmet in production wiring] [Evidence: derivation is a
  single point (`deriveOpencodeCredentialEnvVars`), but the sandbox opts that
  consume it are supplied only by `test/opencode-credential-gauntlet.test.ts:59`.]
- [Criterion: DC-4 v1 surface `opencode run --standalone --format json -m provider/model#variant`]
  [Verdict: met] [Evidence: `buildOpencodeRunArgs` (`opencode-launcher.ts:64-73`)
  hard-codes `--standalone --format json`, passes model verbatim, never `--auto`.]
- [Criterion: FR7 audit event pre-spawn with the specified fields (spec.md:69)]
  [Verdict: met, with dead weight] [Evidence: emitted in `spawn`
  (`opencode-code-adapter.ts:236-241`); carries both `billingModel` and
  `credentialSource`, which every provider guarantees equal — acceptable as an
  audit shape, but the `enabled` input is voided dead code.]
- [Criterion: mode-locked credentials, BYOK never falls back to a Soleur key (FR4/FR5, DC-2/DC-3)]
  [Verdict: met] [Evidence: `opencode-web-runtime.ts:74-86`; Model-1 provider is
  loader-injected and unconstructible with a real store, matching the stated
  residual. No finding — this is placeholder-as-fail-closed done right, unlike P2-3.]
- [Criterion: composition registration mirrors Codex, no new routing substrate (plan Research Insights)]
  [Verdict: met] [Evidence: `agent-engine-adapter-composition.ts` +8 lines
  follows the codex arm exactly. The per-engine file mirroring (adapter,
  credential provider, web runtime) is the repo's established shape for
  claude-code/codex alike; generalizing a shared engine framework here would
  be the YAGNI violation, and is not recommended.]
- [Criterion: pinned binary, one source of truth (Dockerfile + pin test)]
  [Verdict: partially met] [Evidence: pin agreement is tested, but
  `resolveOpencodeBinary` adds an unpinned `/usr/bin` fallback and an
  env override with no production setter.]

### Final Assessment

Total potential LOC reduction: ~5% of new production code (~43 lines), plus
one whole mechanism (the duplicate eligibility subset) and one frozen guess
(proxy/egress surface) removed from the vocabulary a second file must learn.
Complexity score: Medium — the diff legitimately mirrors a proven precedent,
but spends that mirroring budget partly on copies of *checks* rather than
copies of *seams*, and on surfaces whose consumers (dispatch wiring, Phase 5
proxy) do not exist yet.
Recommended action: Minor tweaks only, with P1-1 fixed before merge if the
lead accepts that Guard 1's assembly text is normative; P2-1/P2-2 may be
either fixed or explicitly deferred to the wiring PR with the deferral
recorded, since DC-8 already scopes this PR as the synthetic-boundary vehicle.
Nothing here argues against the adapter/launcher/route-config architecture,
the Codex mirroring, or any settled DC ruling.
