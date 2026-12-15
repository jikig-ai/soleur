SEAT pattern-recognition-specialist verdict=0/3/3
# Fix-round re-check — PR #14165 pattern-recognition seat

Head `e1944d667ccf19b5575b92d63f821952382a98d8`, fix range
`5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD` (fix commits `e381cf48d5`,
`e1944d667c`). Guard: `guard-scope: yes`, `guard: unsupported-harness` — canary
skipped per brief item 1. Counts below are remaining prior findings (partials
count) plus one new duplication introduced by the fix, in the fix-touched files
only. Prior report: `review-seat-pattern-recognition-specialist.md` (1/4/3).

## Fixed — not counted

- **P1-1 (Guard-1 three copies): FIXED.** `createOpencodeWebEngineFactories`
  (`opencode-web-runtime.ts:94`) now gates construction on
  `resolveOpencodeRoute([options.route], …)` and maps `{ok:false}.reason` via
  `routeUnavailable`; `enumerateResolvableOpencodeRoutes`
  (`opencode-route-config.ts:282-296`) is re-expressed as a filter over the
  resolver (residency/cap/shape included, matching its docstring), and the new
  `describeOpencodeEligibility` also derives from the resolver. The adapter
  transport's spawn-time lease↔route/shape re-check
  (`opencode-code-adapter.ts:289-308`) is a trust-boundary check on the leased
  credential — a predicate the resolver cannot express — not a substitute
  eligibility copy; not counted.
- **P2-1 (`OPENCODE_ENGINE_ID` twice): FIXED.** Single definition at
  `opencode-route-config.ts:15`; the adapter's copy is gone, and the registry
  (`agent-engine-reviewed-definitions.ts:4,42`), web-runtime binding check
  (`opencode-web-runtime.ts:14,183`), and route/decision types all consume it.
- **P2-2 main half (`"byok" | "model1"` three ways): FIXED.**
  `OpencodeAuthMode` is spelled once (`opencode-route-config.ts:39`) with
  `OpencodeBillingModel = OpencodeAuthMode` and
  `OpencodeCredentialSource = OpencodeAuthMode` aliases (lines 40-41); the
  adapter imports both instead of re-declaring.
- **P2-4 shims (2 of 3): FIXED.** The launcher's `OPENCODE_BINARY_PATH`
  re-export is deleted (pin test now imports route-config only and says so,
  `test/opencode-binary-pin.test.ts:13-14`) and the web-runtime's
  `createOpencodeCodeAdapter` re-export is gone (composition imports it from
  the adapter, `agent-engine-adapter-composition.ts:4`).
- **P2-3 internal half: FIXED.** `createOpencodeByokProvider` /
  `createOpencodeModel1Provider` no longer each re-implement
  loggedOut/loadLease/return; both delegate to the shared
  `createOpencodeLeaseProvider` skeleton
  (`opencode-credential-provider.ts:21-47`).
- **P3-2 (`OpencodeLeaseLike`): FIXED as a named duplication.** The `-Like`
  interface is deleted; `buildOpencodeEnvironment` takes an inline one-field
  structural parameter (`opencode-launcher.ts:125`), which is the minimal
  surface the launcher needs and avoids an adapter↔launcher import cycle. Not
  counted.

## Remaining P2

### R-P2-1. Credential-shape union still spelled twice (P2-2 residual)
`"env" | "proxy"` lives as `OpencodeCredentialShape`
(`opencode-route-config.ts:44`) and again inline in
`OpencodeCredentialRouteShape` (`agent-auth-env-vars.ts:37`). The byok/model1
half was aliased; this half was left, so adding a shape still means editing
two declarations in two modules (route-config already imports from
agent-auth-env-vars, so the alias could live in the dependency-free home and
be imported). Partial remains.

### R-P2-2. Cross-file credential-provider clone remains (P2-3 residual)
The Codex↔OpenCode mirroring is now explicitly deliberate
(`opencode-credential-provider.ts:16-19`), and the internal BYOK/Model-1
skeleton is deduped, but the decrypt-or-zeroize `loadToken` body
(base64 decode, `decryptKeyLegacy`/`decryptKey` branch, zeroize in `finally`,
error-code wrapping, lines 68-88) still duplicates
`codex-credential-provider.ts:31-51` line-for-line in substance. A fix to that
path in one file still will not reach the other; no shared
`decryptCredentialLease` helper was extracted into `byok.ts` (both already
import from it). Partial remains.

### R-P2-3. Route-config re-export shim remains (P2-4 residual)
`opencode-route-config.ts:13` imports `deriveOpencodeCredentialEnvVars` /
`OpencodeCredentialRouteShape` from `agent-auth-env-vars.ts` and re-exports
both at lines 328-329, still contradicting that module's "ONE derivation
point" comment. Production now correctly imports the home module
(`agent-runner-sandbox-config.ts:9`), but the gauntlet test still imports the
derivation from the shim (`test/opencode-credential-gauntlet.test.ts:24-27`),
re-enshrining the second path. The other two shims were deleted; this one was
not. Partial remains.

## Remaining P3

### R-P3-1. Same-module split imports persist, one worsened by the fix (P3-1)
`opencode-code-adapter.ts:9-15` (type-only) + `:16-22` (value) from
route-config; `opencode-launcher.ts:4-8` (value) + `:9` (type) from
route-config; `opencode-web-runtime.ts:12` (type) + `:13-18` (value) from
route-config — and the fix moved `OpencodeAuthMode` out of the merged import
into a stray separate statement at `opencode-web-runtime.ts:26`, a third
import from the same module in one file. Unchanged in substance from the
prior report, slightly worse in web-runtime.

### R-P3-2. `assertOpencodeEndpoint` placement drift unchanged (P3-3)
Still defined in `opencode-route-config.ts:384` and imported by the adapter
(`opencode-code-adapter.ts:18`) and launcher (`opencode-launcher.ts:6`),
whereas the Codex precedent defines its counterpart beside the adapter's
sanitizer. The fix changed the call sites but not the placement. Unchanged.

### R-P3-3. NEW: `describeOpencodeEligibility` resolves the first route twice
(`opencode-route-config.ts:305-330`, new in the fix). The loop already tries
every route including `routes[0]`; when none resolves (and the list is
non-empty), the function re-runs the identical resolver call for the first
route just to recover its deny reason — the `resolution.ok ? {eligible:true}`
branch there is unreachable. Keep the first failure's reason from the loop
instead of re-resolving. Minor duplication introduced by the fix itself.

## Not verified:
- No test suites were run (report-only fix-round seat; suite execution belongs to the lead per brief item 6).
- `codex-credential-provider.ts` and `agent-auth-env-vars.ts` were read only at the cited ranges (heads/grep), not in full.
- The barrel/`composition` import graph beyond the cited lines was not traced; P1-1 verdict rests on the factory + enumerator + describe call sites grepped in the fixed tree.

WROTE knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/review-seat-fix-pattern-recognition-specialist.md
