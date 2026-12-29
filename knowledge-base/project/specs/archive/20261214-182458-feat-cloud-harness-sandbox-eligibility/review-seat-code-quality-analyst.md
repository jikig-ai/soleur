# Code Quality Report — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Seat: code-quality-analyst · Head `5c3d1b2c739d7729a290b9b9c7abb83d8922d867` · Range `origin/main...HEAD`
Scope: new/edited source in the 48-file list — principally `apps/web-platform/server/opencode-*.ts`, composition, sandbox-config opts, feature flag, Dockerfile-adjacent pin. Per brief, the settled Guard-1 single-mechanism duplication and the dead egress machinery (`assertOpencodeEndpoint`, `writeOpencodeProxyTenantConfig`, `opencodeDenyReadRoots` — test-only callers at HEAD) are **excluded from severity counts**; they are recorded here as excluded, not re-reported.

## Executive Summary

- Smells by severity: **P1 = 2, P2 = 6, P3 = 6** (14 counted findings).
- Overall quality: **6/10**. The mirroring of the codex precedent is disciplined (typed errors, error sanitization, mode-locked leases, gauntlet census tests), and the fail-closed intent is explicit throughout. It is held back by subprocess-lifecycle and stream-parsing correctness (Findings 1, 3, 4, 7), two silent defaults that contradict the module's own fail-closed contract (2, 5), and zero observability wiring in every new server module.
- Top 3 priority refactorings: (1) buffer NDJSON at chunk boundaries before parsing; (2) make `tenantBase`/`cwd` required — delete the `/tmp` defaults; (3) kill-on-abandon `finally` in the transport spawn generator + a guarded stderr drain.
- Dissent from settled decisions: **none** against DC-1..DC-10 as ledgered. Finding 2 dissents from the implementation's own stated contract ("Fail-closed at construction", `opencode-web-runtime.ts` factory doc), not from a ledgered decision.

## Detailed Findings

### Finding 1 — NDJSON split at chunk boundaries silently loses events — P1
- Location: `opencode-code-adapter.ts` `translateOpencodeRunStream` (loop over `raw.split("\n")`, `JSON.parse` per fragment, malformed fragments dropped via `catch { continue; }`); `opencode-launcher.ts` `stdout` async generator yields one string per raw child.stdout chunk.
- Severity: High. Node pipe chunks are arbitrary byte boundaries (typically 64 KiB); any JSON line straddling a chunk is parsed as two invalid fragments and **both are silently dropped** — text/usage/error events vanish with no signal. Only the real-sandbox gauntlet (explicitly NOT RUN) would ever see this; unit tests feed whole lines.
- Impact: reliability — silent data loss on exactly the long outputs the synthetic gauntlet is meant to exercise.
- Refactoring: introduce a line buffer (carry the trailing partial fragment to the next chunk) in the translator or launcher; flush remainder at EOF. Extract as a small pure helper so it is unit-testable.
- Risk: Low. Dependencies: none. Add a chunk-boundary regression test first (split a line mid-token across two yields).

### Finding 2 — Silent `/tmp` default for tenant roots and cwd — P1
- Location: `opencode-web-runtime.ts` — `tenantBase ?? (() => "/tmp")`, `cwd ?? "/tmp"` in the default transport/launcher wiring.
- Severity: High. Omitting `tenantBase` does not fail closed; it places per-tenant HOME/XDG roots (config naming the credential env slot, session DB, logs) under a predictable shared-temp path `join("/tmp", tenantKey)`. This contradicts the factory's documented fail-closed posture and the repo rule that silent fallbacks mirror to Sentry (no Sentry call exists here).
- Impact: security posture + operability — a wiring omission degrades silently instead of refusing to construct.
- Refactoring: make `tenantBase` (and `cwd`) required options; throw a typed `opencode_tenant_unconfigured` error when absent/empty. Mirror of the existing Model-1-unconfigured throw in the same function.
- Risk: Low (all routes are config-off at HEAD). Dependencies: update the one test that relies on the default, if any.

### Finding 3 — No kill-on-abandon in transport spawn; `active` entry overwritten per runId — P2
- Location: `opencode-code-adapter.ts` `createOpencodeRunTransport.spawn` — `yield* translateOpencodeRunStream(...)` with no `try/finally`; `active.set(context.runId, proc)` overwrites any prior entry for the same run.
- Severity: Medium. If the consumer breaks out of iteration early (or the generator throws), nothing kills the child or removes the `active` entry; the subprocess and its lease env live until `dispose()`. A second spawn for the same runId orphans the first from the map, so `cancel`/`dispose` can no longer reach it.
- Impact: reliability/resource leak; orphaned provider processes holding tenant roots.
- Refactoring: wrap the `yield*` in `try/finally { proc.kill(); active.delete(...) }`; guard `active.set` against an existing live entry (kill or throw typed).
- Risk: Low–Medium (must preserve normal-exit paths). Dependencies: Finding 4's exit notification should fire the finally exactly once — coordinate.

### Finding 4 — Launcher: stderr drain can reject unhandled; spawn `error` conflated with `exit` — P2
- Location: `opencode-launcher.ts` `createOpencodeLauncher.spawnRun` — `void (async () => { for await (const _chunk of child.stderr) {} })()` with no catch; `child.on("error", notifyExit)` shares the exit path.
- Severity: Medium. A stderr stream error becomes an unhandled rejection (process-fatal under Node defaults). A spawn failure (`error` event, e.g. ENOENT racing the existence check) is reported to exit listeners as a normal exit with `code === undefined`, and the stdout generator may never terminate, so the adapter's stream hangs instead of failing typed.
- Impact: reliability — crash/hang instead of a typed `opencode_binary_unavailable`-class failure.
- Refactoring: `.catch()` the drain (log via the Finding 5 observability seam, never crash); separate `error` handling — reject/terminate the stdout generator and surface a typed error to `onExit` consumers.
- Risk: Medium (child_process event semantics). Dependencies: Finding 5 seam first.

### Finding 5 — Zero observability in the new server modules; silent drops and recoveries — P2
- Location: all five new `opencode-*.ts` server files (grep: no `Sentry`/`captureMessage`/logger import in any of them), covering: malformed-line drop in the translator, auth refresh-once recovery in `createOpencodeCodeAdapter.stream`/`runWithOpencodeRecovery`, skipped unknown record types, and the `/usr/bin/opencode` host-path fallback in `resolveOpencodeBinary`.
- Severity: Medium. The sibling `agent-runner-sandbox-config.ts` mirrors every silent fallback to Sentry with tagged captures; the new code drops or recovers silently. The malformed-line drop is also the exact mechanism that would hide Finding 1 in production.
- Impact: operability — provider-side corruption and auth-recovery events are invisible.
- Refactoring: add one tagged capture per drop/recovery site (count/aggregate-friendly; never untrusted text, per the translator's own no-forward rule). No new dependency — `@sentry/nextjs` is already imported by the sibling module.
- Risk: Low. Dependencies: none; Finding 4's drain catch should use the same seam.

### Finding 6 — `enumerateResolvableOpencodeRoutes` overstates resolvability — P2
- Location: `opencode-route-config.ts` `enumerateResolvableOpencodeRoutes` — filters only subscription-provider + `CONFIRMED`; omits the EU-residency and founder-cap checks that `resolveOpencodeRoute` applies (and its own docstring promises "would currently resolve").
- Severity: Medium. A Model-1 route is enumerated as resolvable with no cap check, and a residency-ineligible route for an EU tenant likewise — the enumeration surface disagrees with the resolver it is named after.
- Impact: correctness of any enablement/UI surface built on enumeration; latent route-identity divergence.
- Refactoring: either delegate to `resolveOpencodeRoute` per candidate (with explicit request context) or rename/re-document to "registered-and-confirmed" and drop the resolvability claim.
- Risk: Low. Dependencies: none (no production caller at HEAD — verified by grep).

### Finding 7 — Unchecked `JSON.parse` cast: null record crashes the stream — P2
- Location: `opencode-code-adapter.ts` translator — `record = JSON.parse(line) as typeof record` then `record.part ?? {}`.
- Severity: Medium. `JSON.parse("null")` yields `null`; property access on it throws a raw `TypeError` out of the generator (surfaced upstream only as a generic provider error). Non-object `part`, array records, and negative/non-finite token counts are similarly unvalidated (`typeof part.tokens?.input === "number"` admits negatives).
- Impact: robustness/type safety — the cast asserts a shape the wire does not guarantee.
- Refactoring: parse to `unknown`, narrow with a record guard (`typeof === "object" && !== null && !Array.isArray`), validate part/tokens before use; treat non-records like malformed lines (Finding 5 seam).
- Risk: Low. Dependencies: Finding 1's buffer helper lands in the same function — sequence 1 before 7 or together.

### Finding 8 — `tenantKey` is an unsanitized path segment; erase is a recursive `rm` on the joined path — P2
- Location: `opencode-launcher.ts` `createOpencodeTenantRoots` (`join(base, tenantKey)`) and `eraseOpencodeTenantRoots` (`rmSync(join(roots.home, ".."), { recursive: true, force: true })`).
- Severity: Medium. A `tenantKey` containing `../` escapes `base`; erase then recursively deletes outside the tenant base. Current callers pass a userId, so this is latent — but the exported function enforces nothing, and erase is reached from the adapter's `erase` verb.
- Impact: safety — a future caller passing unvalidated input turns erase into an arbitrary recursive delete under `base`'s parent.
- Refactoring: validate `tenantKey` as a single path segment (reject separators/`..`/empty) at construction; assert the resolved root is within `base` before `rmSync`.
- Risk: Low. Dependencies: none. Add a traversal test.

### Finding 9 — Dead `lastSessionByRun` map; questionable `cancel`/`reconcile` defaults — P3
- Location: `opencode-code-adapter.ts` transport — `lastSessionByRun.set` appears nowhere in the tree (grep-verified); only `delete` on exit 0. `cancel` returns `"confirmed"` when no process is tracked; `reconcile` returns `"failed"` for any inactive run (including a successfully completed one).
- Severity: Low. Dead state misleads readers into believing session resumption is recorded here (continuation actually uses `session.resumeHandle`); the two defaults report definitive states for runs that were never started or already finished.
- Refactoring: remove the map (or wire it if a consumer needs it); document or adjust the default returns against the `EngineAdapter` contract.
- Risk: Low. Dependencies: none.

### Finding 10 — Dead `enabled` parameter on the route-decision event builder — P3
- Location: `opencode-route-config.ts` `buildOpencodeRouteDecisionEvent` — `void input.enabled;`; sole caller in the transport hardcodes `enabled: true`.
- Severity: Low. An audit event emitted "pre-spawn" always claims enabled regardless of the actual gate outcome; the parameter is speculative generality.
- Refactoring: drop the parameter, or thread the real resolution outcome through. (Distinct from the settled Guard-1 gate duplication, which is excluded.)
- Risk: Low. Dependencies: none.

### Finding 11 — `spawnImpl` cast through `as never` defeats the launcher seam's type check — P3
- Location: `opencode-web-runtime.ts` — `spawn: (options.spawnImpl ?? spawn) as never`.
- Severity: Low. The cast silences the mismatch between `typeof spawn` and the launcher's structural `ChildProcessLike` (e.g. async-iterable stdout/stderr, `once`/`on` signatures), so seam drift surfaces at runtime, not compile time.
- Refactoring: type the launcher's `spawn` option against the real `ChildProcess` surface or add a narrow adapter function; remove `as never`.
- Risk: Low–Medium (type-level). Dependencies: none.

### Finding 12 — BYOK loader: `.limit(1).maybeSingle()` fails on duplicate valid rows — P3
- Location: `opencode-credential-provider.ts` `createOpencodeByokProviderForUser` — `maybeSingle()` errors when more than one row matches, surfacing as `opencode_credentials_lookup_failed` even though a valid credential exists.
- Severity: Low (requires duplicate valid rows; no uniqueness evidence read either way). Lookup failure is indistinguishable from a real outage.
- Refactoring: fetch the list and take the first row deterministically, or enforce/handle ambiguity with a distinct typed code.
- Risk: Low. Dependencies: none.

### Finding 13 — Two sources of truth for `OPENCODE_ENGINE_ID` — P3
- Location: `opencode-route-config.ts:15` and `opencode-code-adapter.ts:20` both export `OPENCODE_ENGINE_ID = "opencode"`; reviewed-definitions imports the adapter's copy while the route resolver compares against its own.
- Severity: Low. This is distinct from the settled Guard-1 gate-check duplication (excluded per brief) — it is a plain duplicated constant that can drift silently, since the comparison sites use different copies.
- Refactoring: define once (route-config is the dependency-free module — the natural home) and re-export from the adapter.
- Risk: Low. Dependencies: none.

### Finding 14 — Composition silently omits the factory on partial wiring — P3
- Location: `agent-engine-adapter-composition.ts` — `if (options.opencodeTransport && options.opencodeAuth)` registers nothing (no error) when only one is supplied; same shape as the pre-existing codex branch.
- Severity: Low. A wiring mistake degrades to "engine unavailable" with no diagnostic, in a codebase whose other constructors throw typed errors for exactly this.
- Refactoring: throw a typed error when exactly one of the pair is present (opencode branch at minimum).
- Risk: Low. Dependencies: none.

## Refactoring Roadmap (sequenced)

1. **Finding 1 + 7 together** (buffer + record guard in the translator) — Low risk, highest impact; both touch the same loop. Regression tests first: mid-line chunk split, `null`/array/non-object records, negative tokens.
2. **Finding 2** (`/tmp` defaults → required-or-throw) — Low risk while all routes are config-off; do before any caller wires a real `tenantBase`.
3. **Finding 5 seam, then Finding 4** (Sentry capture helper → guarded stderr drain + distinct spawn-error path) — the drain catch needs somewhere to report.
4. **Finding 3** (kill-on-abandon finally) — after Finding 4's exit semantics are settled, so exit notification fires exactly once.
5. **Finding 8** (tenantKey validation) — independent, Low risk, anytime before erase gains a production caller.
6. **Finding 6** (enumeration semantics) — independent; before any enumeration consumer exists.
7. **Findings 9–14** (dead state/params, casts, duplicate constant, loader shape, composition throw) — batch as one Low-risk cleanup; Finding 13's dedupe should precede any future engine-id change.

## Metrics

- Effort: Findings 1, 2, 5, 6, 8, 9, 10, 13, 14 = Small each; Findings 3, 4, 7, 11 = Small–Medium; Finding 12 = Small. Total ≈ 2–3 focused days including tests.
- Expected quality after roadmap: 6/10 → 8/10 (pass on the three load-bearing axes: stream integrity, subprocess lifecycle, observability). The score is capped until the real-sandbox gauntlet runs — by residual, not by this diff's unit evidence.
- Test quality (positive evidence): 7 opencode test files, 55 `it()` cases at HEAD; census-equality gauntlet tests, sentinel-decoy absence checks, mode-lock both-directions tests, and tamper-reddens tests are strong and specific. No `expect(true)`-class weak asserts, skips, or `as any` found in the new tests (grep). Gaps are exactly the untested behaviors in Findings 1, 3, 7, 8 and the `/tmp` default in Finding 2.

## Suites run by this seat

- `bunx vitest run` over 6 opencode unit files (adapter, launcher, route-config, credential-provider, web-runtime, binary-pin): **40 passed, 6 files passed** (observed output; pipe tail rc=0). The credential-gauntlet file was not in this run — see Not verified in the reply.

## Not verified

- Real-sandbox gauntlet (residual: NOT RUN per brief); binary behavior of v2.5.1 against the translator's assumed record shapes.
- `opencode-credential-gauntlet.test.ts`, `test/c4-*.test.tsx`, feature-flag provider tests, and the edited `agent-runner-sandbox-config.ts` suite — not run by this seat.
- Route table body (`OPENCODE_PRODUCTION_ROUTES`, lines ~68–175) read only in part; placeholder modelIds and all-config-off residual taken from the brief, not re-derived cell by cell.
- Dockerfile, ADR-349/ADR-030 bodies, and C4 model/views — inventoried from the changed-file list; not quality-graded by this seat (docs/ADR lens belongs to other seats).
- Typecheck (`tsc`) and lint — not run; Finding 11 is graded from the cast site, not a compiler run.
- DB uniqueness of `(user_id, provider, is_valid)` rows behind Finding 12 — no schema read; severity assumes duplicates are possible.
