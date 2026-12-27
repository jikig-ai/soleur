# TypeScript reviewer seat — PR #14165 (head 5c3d1b2c739d)

Lens: typescript-node skill Review checklist + nextjs-react review-checklist
(server/lib diffs in `apps/web-platform`). Project config on base wins:
`tsconfig.json` is `strict:true`, `module:bundler`, `isolatedModules` — no
`verbatimModuleSyntax`/`noUncheckedIndexedAccess`, so absence of those flags
is not flagged. No production `.tsx` changes; no route.ts, `"use client"` /
`"use server"` changes in scope. Scan receipt noted: semgrep 23 findings over
22 files (not triaged by this seat).

## TS-1 (P1) Guard 1 is three mechanisms, none gated on `resolveOpencodeRoute`
- `apps/web-platform/server/opencode-web-runtime.ts:60-73,87-107`
- `apps/web-platform/server/agent-engine-adapter-composition.ts:28-31`
- `apps/web-platform/server/opencode-route-config.ts:200-223`
Rule: typescript-node "Validate external input once at the boundary";
settled design-validity pass (factory gated on `resolveOpencodeRoute`, ONE mechanism).
Why: `resolveOpencodeRoute` has zero production callers (grep over
`apps/web-platform/{server,lib,app}` finds only its definition and tests in
`test/opencode-route-config.test.ts`). `createOpencodeWebEngineFactories`
accepts a plain structural `OpencodeRoute` — any caller can fabricate
`{ registerCellState: "CONFIRMED", providerId: "anthropic", … }` without a
resolution ever occurring — and re-implements only a subset of the resolver's
checks (subscription provider, CONFIRMED, customer-data refusal), omitting
resolver checks at `opencode-route-config.ts:219-221`: EU residency,
Model-1 cap pre-check, and any `billingModel` ↔ `authMode` correspondence
(a `model1`-billed route with a BYOK provider selected via `authMode:"byok"`
composes successfully). Separately, `composeReviewedEngineFactories` registers
the `opencode` factory on mere presence of transport+auth, with no route gate
at all. TypeScript structural typing cannot express "this route was resolved";
the current exported signatures therefore do not enforce the settled Guard 1.
Fix: make provenance part of the type, e.g.
`type ResolvedOpencodeRoute = OpencodeRoute & { readonly __opencodeResolved: unique symbol }`
returned only by `resolveOpencodeRoute`; require it in
`createOpencodeWebEngineFactories`, delete the duplicated partial checks there
(keep fail-closed construction checks that are not route eligibility), and
gate the `opencode` registration in composition on the same resolved route
(or restrict composition's opencode branch to the web-runtime path).

## TS-2 (P1) Unsafe `JSON.parse` cast — a `null` NDJSON line crashes the generator
- `apps/web-platform/server/opencode-code-adapter.ts:165-168`
Rule: typescript-node Types — no `as` casts at trust boundaries; `unknown` + narrow.
Why: `record = JSON.parse(line) as typeof record` asserts the parsed value is
`{ type?: unknown; part?: OpencodePartLike }`. For the line `null`,
`record.part` at line 167 throws `TypeError`, and the `try/catch` covers only
the parse, so the throw escapes `translateOpencodeRunStream`. The subprocess
is the trust boundary here (its stdout is adversarial/malformed-prone); field
checks below (`typeof part.text`, `typeof part.tokens?.input`) mitigate
wrong-typed fields but not a non-object record or non-object `part`.
Fix: narrow at the boundary —
`const parsed: unknown = JSON.parse(line); if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) continue;`
then derive `part` only when it is a non-null, non-array object, else `{}`.

## TS-3 (P1) Floating stderr-drain promise with no rejection handler
- `apps/web-platform/server/opencode-launcher.ts:207-209`
Rule: typescript-node Functions — every promise awaited, returned, or explicitly handled.
Why: `void (async () => { for await (const _chunk of child.stderr) {} })()`
has no `.catch`. If the stderr async iterator rejects (stream destroyed on
kill/spawn-error paths), this is an unhandled rejection, which terminates a
Node process by default — the drain that exists to protect the host can kill it.
Fix: append `.catch(() => { /* drain only; exit path reports failure */ })`.

## TS-4 (P2) `notifyExit(...unknown[])` casts a spawn `Error` as `number | null`
- `apps/web-platform/server/opencode-launcher.ts:200-206`
Rule: typescript-node Types — avoid `as` casts; a cast that lies about a runtime value.
Why: `child.on("error", notifyExit)` delivers an `Error` as first argument;
line 203 casts `args[0] as number | null` and hands it to
`OpencodeRunProcess.onExit` handlers typed `(code?: number | null, …) => void`.
Today the only consumer (`opencode-code-adapter.ts:250-253`) compares
`code === 0`, so impact is contained, but any future handler doing arithmetic
or string comparison on `code` operates on an `Error` object the type says
cannot exist. (Shape mirrored from `codex-app-server-launcher.ts`.)
Fix: register separate listeners — `child.on("exit", (code, signal) => notifyExit(code, signal))`
and `child.on("error", () => notifyExit(null, null))` (or widen the handler
type with an error variant) — and drop the `unknown[]` cast.

## TS-5 (P2) `spawn … as never` bypasses the launcher's spawn contract
- `apps/web-platform/server/opencode-web-runtime.ts:99`
Rule: typescript-node Types — `as` overrides the checker instead of checking.
Why: `(options.spawnImpl ?? spawn) as never` is assignable to anything, so
the compiler never verifies that Node's `spawn` overloads satisfy the
launcher's narrower `(command, args, opts) => ChildProcessLike` signature
(`opencode-launcher.ts:188`), whose `stdin.write(chunk, callback)` shape in
particular differs from the real `Writable` signature. If `ChildProcessLike`
drifts from reality, the failure surfaces at runtime in the sandbox host.
Fix: type `spawnImpl` as the launcher's spawn parameter type and adapt the
real `spawn` through a small typed wrapper, or assert the real function
`satisfies` the option type at the call site so drift is a compile error.

## TS-6 (P2) Error `code` is untyped — `Object.assign(new Error, {code})` plus repeated casts
- `apps/web-platform/server/opencode-code-adapter.ts:30-35,59-65,82-88`
- `apps/web-platform/server/opencode-credential-provider.ts:58-60`
Rule: typescript-node Functions — narrow `catch (err: unknown)`; attach context with typed errors.
Why: every coded error is built by `Object.assign(new Error(...), { code })`,
whose static type is `Error` with no `code`. Every read site therefore casts
(`error as { code?: unknown } | null`), and the cast sites cannot distinguish
this module's coded errors from arbitrary values. The sharp edge is
`opencode-credential-provider.ts:59`: `if (error instanceof Error && "code" in error) throw error`
rethrows ANY coded error from the decrypt block verbatim — including Node
crypto/OS errors carrying `code` (e.g. `ERR_OSSL_*`) — instead of mapping them
to the sanitized `opencode_credentials_invalid`. The adapter boundary
sanitizes later (`sanitizeOpencodeError`), which bounds today's impact.
Fix: one `class OpencodeError extends Error { readonly code: string }` (or a
shared coded-error factory returning that type) and one
`errorCode(error: unknown): string | undefined` guard (`typeof error === "object" && error !== null && "code" in error && typeof … === "string"`);
in the credential provider, rethrow only `error instanceof OpencodeError`.

## TS-7 (P2) Duplicate `OPENCODE_ENGINE_ID` — two sources of truth for the engine id
- `apps/web-platform/server/opencode-route-config.ts:15`
- `apps/web-platform/server/opencode-code-adapter.ts:20`
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts:4,27,54`
Rule: typescript-node Modules — one definition, imported; project header contract.
Why: `opencode-route-config.ts` declares itself the dependency-free module
"all read route shape from here without pulling the agent graph", yet defines
its own `OPENCODE_ENGINE_ID` while `opencode-code-adapter.ts` defines a second
literal `"opencode"`. `agent-engine-reviewed-definitions.ts` imports the
adapter's copy (pulling the launcher/`fs` graph into the settings route's
module graph), while `resolveOpencodeRoute` compares against the config
copy. If one literal ever changes, definitions and resolver disagree silently.
Fix: define the constant once in `opencode-route-config.ts`, import it in the
adapter (which already imports values from route-config), and have
reviewed-definitions import it from route-config too; re-export from the
adapter only if existing importers need it.

## TS-8 (P2) Secret-reading server modules lack `import "server-only"`
- `apps/web-platform/server/opencode-credential-provider.ts:1-3` (decrypt + tenant Supabase client)
- `apps/web-platform/server/opencode-launcher.ts:1-2` (`fs`/`path`, subprocess env builder)
Rule: nextjs-react checklist — "A module that reads secrets or the database without `import "server-only"`" (P2).
Why: no current client import exists (importers are server route/factory/tests),
so there is no live exposure; the guard is what keeps a future client import
from bundling decrypt/tenant code into a client chunk with a build error at
best. Note the mirrored `codex-credential-provider.ts` has the same omission —
project precedent is mixed (several `server/*.ts` files do carry the import).
Fix: add `import "server-only";` as line 1 of the credential provider (and
launcher/web-runtime if the lead accepts the sweep), matching the existing
files that already use it.

## TS-9 (P3) Stringly-typed persisted binding at the trust boundary
- `apps/web-platform/server/opencode-web-runtime.ts:42-45,111-119`
Why: `OpencodeWebBinding { engineId: string; authMode: string }` lets any
string pass type-checking; correctness rests entirely on the runtime narrowing
at lines 114-119 (which is correct). Typing the fields as
`typeof OPENCODE_ENGINE_ID` and `OpencodeAuthMode` would let malformed
persisted values fail at the parse site instead of the factory.
Fix: narrow the interface fields; keep the runtime checks for genuinely
untyped (DB/JSON) input parsed through `unknown`.

## TS-10 (P3) Dead session map, unnecessary cast, non-null assertions in composition
- `apps/web-platform/server/opencode-code-adapter.ts:228,252` — `lastSessionByRun` is never `.set()`; only deleted on exit 0. Continue actually resumes via `session.resumeHandle` (line 259). Remove the map or wire the recording it implies.
- `apps/web-platform/server/opencode-code-adapter.ts:271` — `as EngineEvent` on a literal that already satisfies `EngineEvent`; drop the cast.
- `apps/web-platform/server/agent-engine-adapter-composition.ts:30` — `options.opencodeTransport!` / `options.opencodeAuth!` inside the factory closure (mirrors the pre-existing claude/codex pattern on lines 22/26). Destructuring to consts before the closure removes the assertions; consistent with the typescript-node "avoid `!`" rule if the lead wants the sweep.

## Verdict
3 P1, 5 P2, 2 P3 (TS-9/TS-10 grouped). Not ready from a TypeScript standpoint
until TS-1 (Guard 1 provenance — also the settled design dissent) and TS-2/TS-3
are resolved; TS-4–TS-8 are contained today by call-graph narrowness and
mirrored Codex precedent but should not be carried into a second engine.
Clean areas, plainly: no `any`, no `@ts-ignore`/`@ts-expect-error`, no default
exports, `import type` used correctly, no component/route-file issues under
the Next.js checklist, discriminated-union result for route resolution, and
exported functions carry explicit return types throughout the new modules.
The test-side cast at `test/opencode-launcher.test.ts:114`
(`e as Error & { resolvedCandidates?: string[] }`) is a test-only narrowing of
a caught unknown with a runtime-produced error — acceptable, not counted.
