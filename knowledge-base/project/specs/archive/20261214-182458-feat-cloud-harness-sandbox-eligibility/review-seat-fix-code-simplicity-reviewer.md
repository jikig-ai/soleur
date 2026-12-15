SEAT code-simplicity-reviewer verdict=0/1/3

# Code Simplicity Review — FIX ROUND, PR #14165

Seat: code-simplicity-reviewer. Head `e1944d667ccf19b5575b92d63f821952382a98d8`,
fix range `5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD` (fix commit
`e381cf48d5` + docs `e1944d667c`). Verdict counts remaining issues whose locus
is in the fix diff only; pre-existing untouched lines are listed separately
and not counted (see "Not counted").

## Prior findings re-checked

| Prior finding | State after fix | Evidence |
|---|---|---|
| P1 Guard 1 triplication | **Fixed** | Factory now calls `resolveOpencodeRoute` (`opencode-web-runtime.ts`, `resolution = resolveOpencodeRoute([options.route], …)` with provider/model/billing/euTenant/cap/dataClass); `enumerateResolvableOpencodeRoutes` is re-expressed through the resolver (`opencode-route-config.ts`); composition registers the opencode factory only when `opencodeEnabled === true` (`agent-engine-adapter-composition.ts`). One resolver owns subscription/register/qualification/residency/cap/billing/shape. |
| P2-1 dead egress machinery | **Partially fixed — see P2-1 below** | `writeOpencodeProxyTenantConfig` deleted; `assertOpencodeEndpoint` (`opencode-route-config.ts:384`) now has production callers in adapter and launcher; `egressHosts`/`proxyBaseUrl` are read. But the path is asserted twice and still cannot succeed on any shipped row (below). |
| P2-2 test-only Guard 2 wiring | **Fixed for the credential census** | `opencodeCredentialEnvVars` opt deleted; `buildAgentSandboxConfig` derives inside the builder: `deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)` (`agent-runner-sandbox-config.ts:786`), and `OPENCODE_PRODUCTION_ROUTES` now has that production caller. The sibling `opencodeDenyReadRoots` opt (`:471`, `:636`) remains test-only — not counted, rationale under "Not counted". |
| P2-3 fixture modelIds | **Fixed** | `isFixtureOpencodeModelId` (`opencode-route-config.ts:235`) refuses empty and `-fixture` modelIds; resolver denies `fixture_model` even on a CONFIRMED flip, so the one-line cell flip can no longer strand a spawnable fixture. Rows keep fixture strings, now structurally inert. |
| P2-4 duplicated constants | **Fixed (value constants)** | Single `OPENCODE_ENGINE_ID` definition (`opencode-route-config.ts:15`, grep-confirmed unique `= "opencode"`); adapter copy deleted; `opencode-launcher.ts` `OPENCODE_BINARY_PATH` re-export and `opencode-web-runtime.ts` `createOpencodeCodeAdapter` re-export deleted. Type-level duplication introduced by the fix is counted as P3-2. |

Also re-checked from the prior report's smaller items: `enabled` void **fixed**
(recorded, with `reason`/`tenantId`/`runId` on
`buildOpencodeRouteDecisionEvent`); `Number.MAX_SAFE_INTEGER` expiry **fixed**
(finite `OPENCODE_SYNTHETIC_QUALIFICATION_EXPIRES_AT` in
`agent-engine-reviewed-definitions.ts`); BYOK/Model-1 lease skeleton
duplication **fixed** (`createOpencodeLeaseProvider` in
`opencode-credential-provider.ts`); `Object.assign(Error,{code})` casts
consolidated into `opencodeError`.

## Simplification Analysis

### Core Purpose

Same as prior round: default-OFF, synthetic-only OpenCode third engine behind
one eligibility chokepoint and one credential census. The fix correctly
collapses the eligibility copies; its remaining simplicity debt is that it
then re-copies two of the resolver's gates downstream, in triplicate.

### Unnecessary Complexity Found

#### P2-1. Egress/proxy gating is now wired — twice — and still shape-incoherent

- The env-shape gate exists at the resolver
  (`OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS`, empty set,
  `opencode-route-config.ts:70`, checked in `resolveOpencodeRoute`), again
  verbatim in adapter `spawn` (`opencode-code-adapter.ts:295`, same set, same
  normalized provider), and a third time implicitly via the factory. The
  lease↔route binding in `spawn` is genuinely new information (the lease);
  the env-shape re-check is a pure copy of the resolver's.
- The endpoint assertion runs twice per proxy spawn with identical
  arguments: adapter `assertOpencodeEndpoint(route.proxyBaseUrl,
  route.egressHosts)` (`opencode-code-adapter.ts:304`) and launcher
  `assertOpencodeEndpoint(options.endpoint.url,
  options.endpoint.allowedHosts)` (`opencode-launcher.ts:228`), fed the same
  pair from `opencode-web-runtime.ts:165-166`.
- The wired path still cannot succeed on a shipped row: every production
  proxy row has no `proxyBaseUrl`, so `spawn` denies before asserting; and
  the proven proxy shape in tests must override
  `egressHosts: ["127.0.0.1"]` (adapter/launcher/gauntlet tests), i.e.
  `egressHosts` means "proxy host" for proxy rows but "provider API host"
  (`api.anthropic.com` etc.) on the shipped rows. A flip that merely adds a
  loopback `proxyBaseUrl` to a shipped row fails the assert against the
  provider host. One field, two meanings — the overloaded-vocabulary defect
  from the prior round, preserved inside the fix.
- Minor companion: launcher `onDiagnostic` opt (`opencode-launcher.ts:218`)
  has no production caller (default `warnSilentFallback` is the wire); a
  test-only seam added by the fix.

Simplification: assert once, in the launcher, against an allowlist derived
from the proxy URL itself (`127.0.0.1`/`localhost`); delete the adapter's
env-shape and endpoint re-checks (keep lease binding); either drop
`egressHosts` or rename/split it so proxy rows name the proxy host. Net:
one gate per concern, and the field means one thing.

#### P3-1. `describeOpencodeEligibility` resolves everything twice

`opencode-route-config.ts:301` loops all routes through the resolver, then
re-runs the identical request literal for `routes[0]` to recover its reason.
The duplicated request object is the exact drift shape the fix removed
elsewhere, and "first route's reason stands for the table" is an unstated
invariant. One pass collecting the first denial reason removes the second
loop body. Companion wart: the settings contract carries the reason as
untyped `eligibilityDenyReason?: string` (`agent-engine-contract.ts:36`),
discarding the `OpencodeRouteDenyReason` union the fix just built, and no
client consumer of the field was found in `app/`/`components/` (server
route only).

#### P3-2. One union, three names, used inconsistently

The fix spells the auth-mode union once — then exports it under three names
(`OpencodeAuthMode`, `OpencodeBillingModel = OpencodeAuthMode`,
`OpencodeCredentialSource = OpencodeAuthMode`,
`opencode-route-config.ts:39-41`) and imports different aliases in
different files (adapter uses both `OpencodeAuthMode` and
`OpencodeCredentialSource`; credential provider uses `OpencodeAuthMode`;
route rows use `OpencodeBillingModel`). Three vocabularies for one type is
the duplicated-constant defect at type level. Pick one name; aliases are
free to delete.

#### P3-3. Two deny-decision wrappers and overloaded deny literals

`opencode-web-runtime.ts` (`decision`) and `opencode-code-adapter.ts`
(`routeDecision` + `denySpawn`) independently wrap
`buildOpencodeRouteDecisionEvent` + `warnSilentFallback` with near-identical
`route-denied` payloads — two copies of the denial-emission contract. The
reason literals are reused across meanings: `"route_missing"` for
Model-1-unconfigured and tenant-base/cwd-unconfigured
(`opencode-web-runtime.ts`), `"credential_shape_env"` for env-shape,
proxy-missing-`proxyBaseUrl`, and egress-assert failures
(`opencode-code-adapter.ts:301,304`). A reader must learn both wrappers and
disambiguate three meanings per literal. One shared
`emitRouteDenial(event, reason, extra)` helper and one literal per meaning
(or drop the reason from non-resolver denials) removes the second copy.

### Code to Remove

- `opencode-code-adapter.ts` env-shape block in `spawn` (~5 lines) —
  duplicate of resolver gate. P2-1.
- One of the two identical `assertOpencodeEndpoint` calls (adapter or
  launcher) (~3 lines + the `endpoint` opt plumbing). P2-1.
- `opencode-route-config.ts` second resolution pass in
  `describeOpencodeEligibility` (~12 lines). P3-1.
- Two of the three auth-mode type aliases (2 lines). P3-2.
- `onDiagnostic` launcher opt (~3 lines; default reporter suffices). P2-1.
- Estimated: ~25 lines plus one field-meaning ambiguity removed.

### Hidden Assumptions

- `describeOpencodeEligibility` assumes the first production route's deny
  reason represents the table; with mixed cell states it silently reports
  row 1's reason. Amplified by P3-1's second pass hiding the assumption.
- `"route_missing"`/`"credential_shape_env"` reuse assumes consumers key on
  the error `code`, not the audit `reason`; the FR7 event now carries
  `reason`, so the overload is recorded to the audit trail. P3-3.

### Goal Verification

- [Guard 1: one resolver owns factory + enumeration + composition]
  [Verdict: met] [Evidence: factory calls `resolveOpencodeRoute`;
  `enumerateResolvableOpencodeRoutes` filters through it; composition gates
  on `opencodeEnabled`.]
- [Guard 2: injected == denied census derived in production builder]
  [Verdict: met for credential env vars]
  [Evidence: `deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)`
  inside `buildAgentSandboxConfig`, `agent-runner-sandbox-config.ts:786`;
  caller-supplied opt deleted.]
- [Fixture modelIds structurally inert] [Verdict: met]
  [Evidence: `isFixtureOpencodeModelId` + `fixture_model` deny in resolver,
  `opencode-route-config.ts:235`.]
- [Single-sourced engine id / no re-export shims] [Verdict: met for values]
  [Evidence: unique `OPENCODE_ENGINE_ID` definition at
  `opencode-route-config.ts:15`; both re-export lines gone. Type aliases:
  see P3-2.]
- [Egress machinery deleted-or-wired (prior P2-1 alternative)] [Verdict:
  partially met] [Evidence: writer deleted, assert wired — but asserted
  twice and `egressHosts` still means provider host on shipped proxy rows;
  see P2-1.]

### Not counted (re-checked, pre-existing untouched lines)

These prior items survive on lines the fix diff does not touch; per the
brief they are excluded from the verdict but recorded for the lead:
`isOpencodeEngineEnabled` still caller-less
(`lib/feature-flags/server.ts:347`); `opencodeDenyReadRoots` opt still
test-only (`agent-runner-sandbox-config.ts:471,636`, sole caller the
gauntlet test); `/usr/bin/opencode` candidate + `OPENCODE_BIN` env override
still in `resolveOpencodeBinary` (`opencode-launcher.ts`);
`OpencodeRoute.engineId` field + per-row `"opencode"` literals + resolver
filter still present; launcher `environment: () => env` /
`buildArgs: () => args` thunks still in `opencode-web-runtime.ts`.

### Final Assessment

Total potential LOC reduction: ~25 lines in the fix diff, plus removing the
last duplicated eligibility/egress copies. Complexity score: Low-Medium —
the fix genuinely achieves the prior round's main ask (one Guard 1, derived
Guard 2 census, inert fixtures, single-sourced constants); what remains is
the fix re-introducing small copies one layer downstream. Recommended
action: minor tweaks only; P2-1 is the one item worth fixing before merge
because the double assert + `egressHosts` overload will otherwise be the
shape the Phase 5 proxy flip inherits.

Not verified: no test suites run (report-only seat; diff/grep/read only);
test files inspected only via grep hits, not read in full; client-side
consumption of `eligibilityDenyReason` checked by grep over
`app/`/`components/`/`lib/` only; canary skipped (`guard: unsupported-harness`).
