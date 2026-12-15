# Pattern-recognition seat — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `5c3d1b2c739d7729a290b9b9c7abb83d8922d867`, range `origin/main...HEAD`.
Lens: duplication/drift vs the Codex precedent and sibling shapes in the 5 new
`apps/web-platform/server/opencode-*.ts` files. Guard-scoped: canary skipped
(`guard: unsupported-harness`).

## Pattern summary (what follows the precedent well)

- Adapter skeleton mirrors `codex-code-adapter.ts` faithfully and consistently:
  `sanitizeOpencodeError`/`sanitizeCodexError`, `validateOpencodeEvent`/`validateCodexEvent`,
  `createOpencodeAuthBoundary`, `runWithOpencodeRecovery`, lease/provider/boundary
  interfaces, `createOpencodeCodeAdapter` + trailing `type OpencodeCodeAdapter = EngineAdapter`.
- Web-runtime mirrors `codex-web-runtime.ts` (`createOpencodeWebEngineFactories`,
  `...ForBinding`, binding-mismatch/auth-mode-invalid errors, `composeReviewedEngineFactories`
  delegation). The one divergence — opencode requires transport+auth in composition
  (`agent-engine-adapter-composition.ts`, `opencodeTransport && opencodeAuth`) where Codex
  checks transport only then force-unwraps auth — is a *safer* divergence, no complaint.
- Flag wiring mirrors Codex exactly (`opencode-engine` registry entry,
  `ENGINE_ROLLOUT_FLAGS.opencode`, `isOpencodeEngineEnabled`).

## P1

### P1-1. Guard-1 eligibility logic exists in three partial copies; the canonical resolver is test-only
`resolveOpencodeRoute` (`opencode-route-config.ts:200`, full check set: subscription,
missing, register, residency, cap) has **no production caller** — grep finds it only in
`test/opencode-route-config.test.ts`. Production instead re-implements subsets:
`opencode-web-runtime.ts:68-73` re-checks subscription + register only, and
`enumerateResolvableOpencodeRoutes` (`opencode-route-config.ts:226`) re-checks the same two
and nothing else, despite its docstring "Every route that would currently resolve" (it omits
residency/billing/cap, so its semantics silently differ from the resolver's). The adapter
transport (`opencode-code-adapter.ts:225`) checks nothing and trusts the caller. This is the
settled design-validity dissent (Guard 1 must be ONE mechanism, factory gated on
`resolveOpencodeRoute`), recorded here from the pattern lens: three copies of one predicate
set is exactly how a future check (e.g. a new deny reason) lands in two of three places.
Fix shape: factory calls the resolver and rejects on `{ok:false}` (mapping `reason` to the
existing `routeUnavailable`), delete the hand-rolled subset.

## P2

### P2-1. `OPENCODE_ENGINE_ID` is defined twice, creating two import paths for one identity
`opencode-code-adapter.ts:20` and `opencode-route-config.ts:15` both declare
`export const OPENCODE_ENGINE_ID = "opencode" as const`. Codex has exactly one definition
(`codex-code-adapter.ts:11`, consumed by `agent-engine-reviewed-definitions.ts`). Here the
registry entry id comes from the adapter's copy while `OpencodeRoute.engineId` /
decision-event `engineId` use `typeof` the route-config copy. Both are the literal type
`"opencode"`, so TypeScript structurally conflates them and no compile error fires if one
copy is renamed/changed — drift is silent. Fix: define once in `opencode-route-config.ts`
(the dependency-free chokepoint the adapter already imports) and import it in the adapter;
or define in the adapter per Codex and import into route-config (would invert the stated
dependency direction — prefer the former).

### P2-2. One union spelled three ways (plus a fourth copy of the credential-shape union)
`"byok" | "model1"` is declared independently as `OpencodeAuthMode`
(`opencode-code-adapter.ts:21`), `OpencodeBillingModel` (`opencode-route-config.ts:37`) and
`OpencodeCredentialSource` (`opencode-route-config.ts:41`), with no aliasing between them.
Codex precedent has a single `CodexAuthMode`. Adding a billing model means editing three
unrelated declarations and hoping conversions line up. Same defect for `"env" | "proxy"`:
declared as `OpencodeCredentialShape` (`opencode-route-config.ts:40`) and again inline in
`OpencodeCredentialRouteShape` (`agent-auth-env-vars.ts:37`). Fix: one exported alias each,
reused (`export type OpencodeBillingModel = OpencodeAuthMode` or a single
`OpencodeBillingModel` imported by the adapter).

### P2-3. `opencode-credential-provider.ts` is a wholesale clone of `codex-credential-provider.ts`
Normalized diff (Codex→Opencode rename) shows ~55 of Codex's 81 lines carried over verbatim:
`DEFAULT_LEASE_TTL_MS`, `Encrypted*CredentialRow`, `credentialError`, the
decrypt/`decryptKeyLegacy`/zeroize `loadLease` body, and the RLS `...ForUser` loader,
including the same error-code shapes. Intentional divergences (parameterized `providerId`
vs hardcoded `"openai"`, lease carries `credentialSource`/`providerId`) are legitimate, but
a fix to the decrypt-or-zeroize path in one file will not reach the other — for credential
handling code that is the highest-drift-risk duplication in the diff. The new file also
duplicates the skeleton internally (`createOpencodeByokProvider` and
`createOpencodeModel1Provider` each re-implement loggedOut/loadLease/return). Fix shape:
extract a shared `decryptCredentialLease` helper (row → plaintext token, zeroize in
`finally`) used by both providers; the Model-1 loader can share the loggedOut/lease wrapper.

### P2-4. Three re-export shims create second import paths, contradicting the stated single-source points
- `opencode-route-config.ts:236-237` re-exports `deriveOpencodeCredentialEnvVars` and
  `OpencodeCredentialRouteShape` from `agent-auth-env-vars.ts` — the file whose comment
  declares itself "the ONE derivation point". The gauntlet test imports the derivation from
  the shim (`test/opencode-credential-gauntlet.test.ts:24`), so the census does not pin the
  home module it claims to.
- `opencode-launcher.ts:6` re-exports `OPENCODE_BINARY_PATH` from route-config; the pin test
  imports both paths and asserts equality (`test/opencode-binary-pin.test.ts:13,32`) —
  the shim is enshrined by its own drift test instead of deleted.
- `opencode-web-runtime.ts:125` re-exports `createOpencodeCodeAdapter`, which nothing
  imports from there (composition imports it from the adapter; the web-runtime itself never
  calls it). `codex-web-runtime.ts` has no equivalent re-export.
Fix: delete all three shims; point consumers at the defining module.

## P3

### P3-1. Same-module imports split across two statements, three times
`opencode-code-adapter.ts:9-10`, `opencode-launcher.ts:3-4`, `opencode-web-runtime.ts:14-15`
each import type-only and value members from one module in two separate imports. Harmless
but inconsistent with other files in the diff that merge them; a formatter pass will churn.

### P3-2. `OpencodeLeaseLike` duplicates the adapter's lease type under a `-Like` name
`opencode-launcher.ts:11` re-declares `{accessToken, expiresAt}` instead of importing
`OpencodeCredentialLease` (`opencode-code-adapter.ts:23`). The avoidance is understandable
(adapter imports launcher, so the reverse would cycle), but the `-Like` suffix names the
duplication rather than resolving it; a small shared lease type in route-config or
agent-auth-env-vars would give one name. Minor.

### P3-3. `assertOpencodeEndpoint` is a near-clone of `assertCodexEndpoint` placed in a different layer
Codex's lives in `codex-code-adapter.ts:48`; the OpenCode copy lives in
`opencode-route-config.ts:280` (with a justified loopback-HTTP delta). Placement drift means
a reader following the Codex precedent looks in the adapter and finds nothing. Consider
moving it beside `sanitizeOpencodeError` in the adapter, or accept and note the divergence.

## Notes on non-findings
- No TODO/FIXME/HACK in the new server or test files.
- Hardcoded `"opencode"` literals (`factories.opencode`, binding check in
  `opencode-web-runtime.ts:114`, rollout-flag key) follow the existing Codex literals
  (`factories.codex`, `"codex"` binding check) — precedent-consistent, not flagged; the P2-1
  fix is about the two *definitions*, not usages.
- The launcher having no Codex file-level counterpart is justified: Codex spawns an
  app-server over stdio (`codex-app-server-launcher.ts`, 64 lines, interface-based) whereas
  OpenCode is a one-shot CLI subprocess with tenant HOME/XDG roots — different mechanism,
  different shape is expected.
