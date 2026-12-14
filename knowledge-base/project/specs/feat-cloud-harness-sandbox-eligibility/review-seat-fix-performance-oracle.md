SEAT performance-oracle verdict=0/1/4

# Performance review (fix round) — PR #14165

Seat: performance-oracle · Head `e1944d667ccf19b5575b92d63f821952382a98d8` · Range `5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD`
Scope: performance/scalability defects introduced or left by the FIX diff only (launcher spawn/drain, census derivation in the sandbox builder, register-parity/eligibility derivation, route-decision/Sentry emission). Prior-panel findings outside the fix diff are not re-counted.

## Performance Summary

The fix's hot-path additions are small in absolute terms at today's scale (route table ≈10 rows, one sandbox build and one spawn per run, settings GETs are human-rate). No P1s. One genuine algorithmic defect landed with the chunk-boundary fix: the NDJSON line buffer rescans and copies quadratically and has no size cap. The remaining findings are per-spawn/per-request recomputation of pure functions over frozen tables and un-latched timer churn — each microseconds-to-sub-millisecond today, all cheap to hoist, all latent quadratic or linear-in-table-size costs if the route table grows.

Checked and not counted: `OPENCODE_SYNTHETIC_QUALIFICATION_EXPIRES_AT` `Date.parse` runs once at module load; `assertOpencodeEndpoint` is parsed twice per spawn (transport gate + launcher) but that is two `new URL()` parses per run — negligible; the stderr drain consuming unbounded stderr volume is CPU-proportional-to-bytes by design (pre-fix shape, fix only added the `.catch`), and draining is what prevents pipe deadlock.

## Findings (fix diff only)

### F1 — NDJSON line buffer: unbounded retention + O(n²) rescan/copy per long line — P2
- Location: `opencode-code-adapter.ts` `translateOpencodeRunStream` (fix-introduced `buffered` accumulator: `buffered += raw`, `buffered.indexOf("\n")` from position 0 on every chunk, `buffered.slice(0, newline)` / `buffered.slice(newline + 1)` per line).
- Current impact: for a line spanning k chunks, `indexOf` rescans the whole accumulated buffer on every chunk (and flattening a rope string copies it), and each per-line `slice` copies the entire remainder of the chunk. Cost is O(L²/chunkSize) time and O(L) retained memory for a single line of length L, with **no cap**: a provider that emits a newline-less stream (runaway/buggy binary, binary garbage on stdout) grows `buffered` without bound in the shared web-server process until OOM — taking down unrelated tenants' sessions in the same process, not just the offending run.
- Projected impact at scale: normal opencode events are small text deltas, so today's lines (≪64 KiB pipe chunk) cost one scan each — invisible. A single legitimate 10 MB line (large file echo in one record) already costs ~160 chunk rescans averaging 5 MB ≈ 800 MB of scanning plus rope-flatten copies, i.e. seconds of event-loop-blocking CPU in the adapter generator. At 1000× runs the pathological-tail cost, not the mean, is the exposure.
- Recommended solution: keep chunks in an array and scan only from a remembered offset (search for `\n` starting at `max(0, prevLen - 1)`), joining only complete lines; and cap the partial-line buffer (e.g. drop-and-kill or typed-error the run past a bound like 1–4 MiB, mirroring the byte caps used elsewhere in the sandbox layer). Expected gain: linear-time translation, bounded memory; complexity small (the buffer is already isolated in this one generator).

### F2 — Pure derivations over the frozen route table recomputed per call — P3
- Locations: `agent-runner-sandbox-config.ts` `buildAgentSandboxConfig` calls `deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)` (filter + `Set` + `sort` allocation) on every sandbox build, then dedups with `.includes` scans; `opencode-route-config.ts` `describeOpencodeEligibility` re-resolves every route through `resolveOpencodeRoute` (each an O(R) `find` with per-comparison `normalizeOpencodeProviderId` allocations, plus `isSubscriptionProvider` re-normalizing the constant list per call) on every settings `GET` (`app/api/dashboard/settings/agent-engine/route.ts`), and re-resolves `routes[0]` a second time after the loop to recover the deny reason; `enumerateResolvableOpencodeRoutes` has the same O(R²) shape (test-only caller today).
- Current impact: R≈10 → tens of microseconds per sandbox build / settings GET. Not measurable today; the sandbox build already dwarfs it (process/seccomp setup).
- Projected impact at scale: cost is O(R²) in the one table that is designed to grow route-by-route (register cells confirming over time). At R=1,000 a settings GET would burn ~10⁶ normalize/find operations synchronously on the event loop per request. The results are pure functions of a frozen constant (`OPENCODE_PRODUCTION_ROUTES` is `Object.freeze`d) plus, for eligibility, constants — nothing per-request varies.
- Recommended solution: hoist `deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)` to a module-level `const` in the builder (or memoize in `agent-auth-env-vars.ts` keyed by the frozen array identity); memoize `describeOpencodeEligibility()`'s default-table result the same way and capture the first deny reason during the existing loop instead of re-resolving `routes[0]`. Expected gain: removes per-request/per-build allocation churn now, removes the latent O(R²)-per-request term permanently; complexity trivial.

### F3 — Launcher `killChild` arms a fresh SIGKILL escalation timer per kill call, latched only by settle — P3
- Location: `opencode-launcher.ts` `createOpencodeLauncher.spawnRun` `killChild` (`setTimeout` per invocation, guarded only by `if (settled)`), reachable from explicit `kill()`, the stdout generator's `finally`, the adapter's abandon-`finally`, and the adapter `erase` path (up to ~3 timers per run); the stdout `finally` also invokes it on every normal stream completion where the `exit` event has not yet settled, arming a 2 s timer per ordinary run.
- Current impact: a handful of unref'd timers per run, each retained up to `killEscalationMs` (default 2 s) doing nothing. Sub-millisecond churn per spawn; invisible at current run rates.
- Projected impact at scale: timer churn scales linearly with runs and with abandon/erase retries; a client that repeatedly aborts can stack timers on one spawn. No correctness impact (each callback re-checks `settled`), purely allocation/retention noise — but it is per-run garbage on the hottest launcher path.
- Recommended solution: latch with a `killInitiated` boolean so only the first pre-settle kill arms the escalation timer. Expected gain: exactly ≤1 timer per spawn; complexity one line.

### F4 — Tenant-roots derivation redoes synchronous FS work on every spawn and erase — P3
- Location: `opencode-code-adapter.ts` transport `rootsFor(options.tenantBase(), options.tenantKey)` called per `spawn` and per `erase`; `opencode-launcher.ts` `createOpencodeTenantRoots` (fix-added `root` mkdir, 8× `mkdirSync` recursive, 8× `chmodSync` each guarded by try/catch, one SHA-256 `opencodeTenantSegment` hash, `resolve()` calls) — all synchronous, on the server event loop.
- Current impact: ~16 sync syscalls + hash per run start, ~50–200 µs, against a ≥50 ms process spawn — noise today. The transport's `tenantKey` is fixed per transport instance, so all but the `tenantBase()` result are already known-stable.
- Projected impact at scale: run-start bursts (fan-out, retries after an outage) serialize this sync FS work on the event loop for all concurrent requests; the per-directory `chmodSync` try/catch also pays exception construction on any pre-existing-dir-ownership mismatch, per spawn, forever.
- Recommended solution: memoize roots in the transport closure keyed by the `tenantBase()` string (recompute only when it changes), keeping `createOpencodeTenantRoots` as the cold path. Expected gain: steady-state spawns drop to one map lookup; complexity small.

### F5 — New per-attempt Sentry emissions are undebounced — P3
- Locations: `opencode-code-adapter.ts` `denySpawn` and the lease-acquire catch call `warnSilentFallback` per spawn attempt; `opencode-web-runtime.ts` denial paths likewise; `opencode-launcher.ts` default `report` calls `warnSilentFallback` on spawn sync-throw, child `error`, and stderr-drain rejection.
- Current impact: each emit runs `redactErrorForEmit` (regex over the error) plus a Sentry capture (enqueue + quota). Bounded today by run rate — runs are expensive LLM calls, and the feature is flag-OFF/config-off, so these paths currently fire only in tests/gauntlets.
- Projected impact at scale: a persistently misconfigured route (lease mismatch, missing binary) converts every retry into a Sentry event with no coalescing — the exact flood shape the sibling `mirrorWithDebounce` helper exists for (its docstring cites the #4571 login Flagsmith-timeout flood). At high run/ retry volume this becomes quota spend and per-event serialization CPU rather than signal.
- Recommended solution: route the repetitive denial/spawn-error sites through `mirrorWarnWithDebounce` (one debounced key per site+error class, per the observability module's own guidance), keeping the route-decision event itself (cheap, structured, and the actual audit record) per attempt. Expected gain: bounded Sentry volume under misconfiguration storms; complexity small.

## Scalability Assessment

- Data volume: the only unbounded structure in the fix is F1's partial-line buffer; everything else is O(runs × small-constant) or O(R²) over a ~10-row frozen table.
- Concurrency: F4 puts 16 synchronous syscalls on the shared event loop per run start; F1's quadratic scan is generator-driven and therefore also event-loop-blocking when it triggers. Both are tail-latency risks under fan-out, not mean-throughput risks.
- At 10×/100×/1000× current volume with the route table unchanged, total added cost stays proportional to runs with a small constant except F1's pathological-line tail (quadratic in line length, unbounded in retention).

## Recommended Actions (priority order)

1. F1: offset-tracked chunk scan + partial-line cap in `translateOpencodeRunStream` (only finding with process-level blast radius).
2. F2: module-level memoization of the credential-env census and default-table eligibility; drop the duplicate `routes[0]` resolve.
3. F5: debounce the repetitive `warnSilentFallback` sites.
4. F3 + F4: kill-timer latch; transport-level roots memoization. (Batchable micro-fixes; do opportunistically, not as blockers.)

## Not verified:

- No test suites run by this seat (report-only review; no suite was named for this seat) — all costs above are derived from the fix diff by inspection and complexity analysis, not measured.
- Real-sandbox gauntlet (residual NOT RUN per plan): actual opencode stdout chunk sizes, line-length distribution, and stderr volume from binary v2.5.1 were not observed; F1's projection uses the Node pipe chunk size (~64 KiB) as the chunk unit.
- `warnSilentFallback`/`redactErrorForEmit` internals read only at the call contract (debounce helper docstring and emit boundary), not benchmarked; F5's per-emit cost is qualitative.
- `buildAgentSandboxConfig` call frequency taken from its single production caller in `agent-runner-query-options.ts`; per-tool-call vs per-run frequency in the runner was not traced further (does not change F2's ranking at R≈10).
- Prior-panel performance-relevant findings outside the fix range (e.g. pre-existing per-spawn `resolveOpencodeBinary()` exists-check) were not re-graded, per the fix-diff-only verdict scope.
