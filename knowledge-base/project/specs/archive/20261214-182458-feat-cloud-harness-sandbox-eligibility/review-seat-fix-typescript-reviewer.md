SEAT typescript-reviewer verdict=0/3/1
# TypeScript reviewer seat — PR #14165 fix round (head e1944d667ccf)

Scope: prior repros TS-1..TS-8 re-run against range
5c3d1b2c739d..e1944d667ccf (fix commit e381cf48d5). Verdict counts are
remaining issues attributable to the fix diff only. Targeted suites run:
`bunx vitest run test/opencode-code-adapter.test.ts
test/opencode-launcher.test.ts test/opencode-web-runtime.test.ts
test/agent-engine-adapter-composition.test.ts` — 4 files, 44 tests, rc=0.

## TS-1 — FIXED as P1; residual type provenance (P2)
- `opencode-web-runtime.ts:94-112,124-127,170-176`: the factory now runs
  the candidate route through `resolveOpencodeRoute` (subscription denial,
  CONFIRMED, residency, cap, qualification, credential shape —
  `opencode-route-config.ts:243-277`) and checks billingModel ↔ authMode
  before composing; `opencodeEnabled: true` is set only on that path.
  Composition registers `opencode` only when `opencodeEnabled === true`
  (`agent-engine-adapter-composition.ts:32`); grep shows no other
  production caller passing opencode deps (codex runtime passes none).
  The fabricated-route / missing-EU/cap/billing repro no longer composes
  through the production path.
- Residual (P2): provenance is a plain exported `boolean`, not a resolved-
  route type. Any future in-repo caller of the exported
  `composeReviewedEngineFactories` can pass `opencodeEnabled: true` with
  fabricated transport+auth and no resolution (the composition test does
  exactly this). No branded `ResolvedOpencodeRoute` type was introduced.
  Fix (hardening, not a live bypass): accept the resolver's `route`/
  resolution object in composition, or keep the gate unexported to the
  web-runtime module.

## TS-2 — crash FIXED; residual part-shape cast (P3)
- `opencode-code-adapter.ts:177-182`: `parsed: unknown` narrowed
  (null/non-object/array return early) before the cast; the prior `null`
  NDJSON repro now skips instead of throwing (covered by
  `test/opencode-code-adapter.test.ts:104`, suite green above).
- Residual (P3): `record.part ?? {}` does not narrow `part` to a non-null
  object (prior suggested fix), and line 181 still asserts
  `part?: OpencodePartLike`. No crash results — every field read is
  `typeof`-guarded or optional-chained (lines 183-204) and primitives
  tolerate property access — but the cast still asserts shape at the
  boundary. Fix: derive `part` only when it is a non-null, non-array
  object, else `{}`.

## TS-3 — FIXED
- `opencode-launcher.ts:274-278`: stderr drain now ends
  `.catch((error) => report(error))`; no floating rejection.

## TS-4 — FIXED
- `opencode-launcher.ts:249-266`: separate `exit`/`error` listeners feed a
  discriminated `OpencodeExitResult` (`kind:"exit"` with typeof-narrowed
  code/signal, `kind:"spawn_error"` with the raw error). The
  `notifyExit(...unknown[])` + `as number | null` cast is gone.

## TS-5 — FIXED
- `opencode-web-runtime.ts:53,132-152`: `spawnImpl?: typeof spawn` (no
  `as never`); a typed `OpencodeSpawnFn` wrapper adapts the real child
  structurally (`stdin/stdout/stderr` passthrough, narrowed `kill`).
  Remaining casts are the two documented node-boundary ones
  (`env as unknown as NodeJS.ProcessEnv`, kill signal) — contained, not
  wholesale. `ChildProcessLike` drift now surfaces at the wrapper.

## TS-6 — PARTIALLY FIXED; sharp edge remains (P2)
- Fixed half: `opencodeError(...)` factory + `OpencodeCodedError`
  interface (`opencode-route-config.ts:46-57`) replaces the repeated
  `Object.assign` sites in adapter/credential-provider/launcher/
  web-runtime; reads go through the typed factory result.
- Residual (P2): `opencode-credential-provider.ts:85` is verbatim:
  `if (error instanceof Error && "code" in error) throw error;` — any
  coded error from the decrypt block (e.g. Node crypto `ERR_OSSL_*`) is
  rethrown verbatim instead of mapped to `opencode_credentials_invalid`;
  downstream `sanitizeOpencodeError` (`opencode-code-adapter.ts:41-46`)
  replaces the message but its regex accepts such codes through.
  `sanitizeOpencodeError` also still casts `error as { code?: unknown }`.
  Fix: rethrow only errors carrying this module's own code set (or check
  `error instanceof Error` + code prefix/allowlist) and add a typed
  `errorCode(error: unknown)` guard shared by both sites.

## TS-7 — FIXED
- Single definition `OPENCODE_ENGINE_ID` in `opencode-route-config.ts:15`;
  `agent-engine-reviewed-definitions.ts:4,42` imports it from there;
  `opencode-code-adapter.ts` no longer defines its own literal (grep:
  no matches). The `"opencode"` factory key in composition is a registry
  key literal, on par with `factories.codex`.

## TS-8 — NOT FIXED (P2)
- No `import "server-only"` in `opencode-credential-provider.ts:1-4`
  (decrypt + tenant Supabase client) or `opencode-launcher.ts:1-10`
  (`fs`/`path`, subprocess env), unchanged by the fix. Per prior report
  there is no live client import today; this remains the guard that
  keeps a future client import from bundling decrypt/tenant code. Fix:
  add `import "server-only";` line 1 of the credential provider (and
  launcher/web-runtime if the lead accepts the sweep), subject to the
  vitest-resolution caveat noted for some modules in this codebase.

## Verdict
0 P1 / 3 P2 / 1 P3 remaining in the fix diff (TS-1 residual provenance,
TS-6 credential rethrow, TS-8 server-only; TS-2 part-cast residual).
TS-3/TS-4/TS-5/TS-7 fixed outright; TS-1 and TS-2 runtime repros pass.
No TS-specific blocker remains from a runtime standpoint; the three P2s
are contained-by-call-graph hardening items, of which TS-6's rethrow is
the one with a reachable (if sanitized-downstream) wrong-code path.

Not verified:
- tsc / lint / format — not run per typescript-reviewer role §4 (tooling
  configs are part of the change); CI type-check results belong to lead.
- TS-9/TS-10 (prior P3s) — outside the mandated TS-1..TS-8 re-run set,
  not counted.
- Full test battery beyond the 4 targeted files named above.
- `gh`/CI status, Doppler/SSH — out of scope per brief (guard-scope: no,
  guard: unsupported-harness).
