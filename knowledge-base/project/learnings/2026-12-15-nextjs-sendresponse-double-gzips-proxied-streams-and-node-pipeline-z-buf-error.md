---
title: "Next.js sendResponse double-gzips proxied https.request streams, and Node pipeline(res, decoder) drops Z_BUF_ERROR telemetry"
date: 2026-12-15
category: runtime-bugs
tags:
  - nextjs
  - compression
  - inngest
  - node-streams
  - zlib
  - sentry
  - exec-placement
issue: 14207
pr: 14208
---

# Next.js `sendResponse` Double-Gzips Proxied `https.request` Streams, and Node `pipeline(res, decoder)` Drops `Z_BUF_ERROR` Telemetry

## Context

On 2026-12-15, `soleur-inngest` logged 32 `error parsing SDK response stream: invalid character '\x1f' looking for beginning of value` failures on host-affine crons (`cron-content-generator`, `cron-git-data-erasure-redrive`, `cron-agent-spawn-stale-settle`). A 6-request `curl` probe against `https://app.soleur.ai/api/inngest?fnId=soleur-runtime-cron-content-generator` with `Accept-Encoding: gzip` proved that 5 of 6 responses (steered by Cloudflare LB to `web-2` and forwarded to `web-1:8445`) returned **double-gzipped** `HTTP/2 201` bodies under a single `Content-Encoding: gzip` header (`183 B -> gunzip#1 -> 157 B starting 1f8b -> gunzip#2 -> 171 B JSON`).

## Root Causes

1. **Next.js `sendResponse` assumes decoded Web `Response` bodies:** `apps/web-platform/next.config.ts` defaults `compress: true`, and `node_modules/next/dist/server/send-response.js` defines `FORBIDDEN_HEADERS = ['content-length', 'content-encoding', 'transfer-encoding']`, stripping `content-encoding` unconditionally when copying a Route Handler `Response` onto `ServerResponse`. Passing a raw `node:https` `IncomingMessage` that was already compressed by `web-1:8445` (because `buildForwardHeaders` forwarded `Accept-Encoding: gzip` verbatim) caused `web-2`'s outer `compression()` middleware to gzip the already-gzipped bytes a second time.
2. **Terminal `Transform` in Node `pipeline(res, decoder, cb)` misses readable-side `Z_BUF_ERROR`:** Passing a `zlib` `Transform` (`Gunzip`/`Inflate`/`BrotliDecompress`) as the final stream in `pipeline(res, decoder, cb)` completes `cb(undefined)` when `decoder`'s writable side finishes — *before* `decoder._flush()` throws `Z_BUF_ERROR` (`unexpected end of file`) while the consumer drains the readable side via `Readable.toWeb(decoder)`. On truncated compressed streams, the consumer stream still fails closed, but error telemetry in `pipeline`'s callback silently never fires.
3. **Custom `reader.cancel(reason)` strings bypass `ABORT_ERR` checks:** `Readable.toWeb(decoder)` passes custom cancel reasons directly into `decoder.destroy(reason)`, leaving `decoder.errored.code === undefined` rather than `"ABORT_ERR"`. Without an explicit `consumerCancelled` flag set synchronously inside the outer `ReadableStream.cancel()`, normal consumer cancellations fire false-positive Sentry decode errors.
4. **Dual Sentry events on `#8629` sites:** Calling `log.error({ ..., err })` with a live `Error` instance alongside `reportSilentFallback(null, ...)` causes `server/logger.ts` `mirrorToSentry` to emit a second untagged `feature=pino-mirror` Sentry issue in addition to the tagged `reportSilentFallback` event.

## Solution (PR #14208, Closes #14207)

1. **Client identity negotiation (`exec-forward-client.ts › buildForwardHeaders`):** Strip inbound `accept-encoding` and always set `"accept-encoding": "identity"` on the internal `web-2 -> web-1:8445` hop so `web-1` never compresses internal step calls and ADR-243 3s heartbeats flush unbuffered.
2. **Receiver rolling-deploy guard (`inngest-exec-receiver.ts`):** Set `req.headers["accept-encoding"] = "identity"` on admitted `:8445` calls before `httpServer.emit("request", req, res)` (verified Next.js `compression()` `Negotiator` reads `req.headers["accept-encoding"]`, not `rawHeaders`).
3. **Defense-in-depth streaming decompression (`exec-forward-client.ts › createDecompressedWebBody` & `resolveUpstreamEncoding`):**
   - Classify `Content-Encoding` before null-body short-circuiting and before `settled = true`; allow at most one non-identity coding in `{gzip, x-gzip, deflate, br}` and fail closed (`PlacementForwardError`) on stacked (`>1`) or unknown (`zstd`, `compress`, etc.) codings.
   - Always strip `content-encoding`; strip `content-length` only when decompressing.
   - Use `Z_SYNC_FLUSH` / `BROTLI_OPERATION_FLUSH` with `{ highWaterMark: 0 }`, a 64 MiB decompressed byte cap, and a shared once-only `reportDecodeFailure(err)` invoked from **both** `pipeline(res, decoder, cb)` and `webBody.pull()`'s `catch` (so `Z_BUF_ERROR` on truncated streams reports once with `fnId` and `host_ip`/`hostIp`).
   - Log primitive error fields (`errName`, `errCode`, `errMessage`) instead of a live `err` object on `log.error` so `#8629` emits a single tagged Sentry issue.
   - Guard `pull()` and `reportDecodeFailure` with synchronous `consumerCancelled = true` in `cancel(reason)` and release the inner reader lock idempotently across all terminal paths.
4. **Deterministic streaming tests & Guard 3:** Use Promise gates (`chunk2Gate` / `releaseChunk2`) asserting chunk 1 arrives without chunk 2 (eliminating wall-clock timing flakes and proving `BROTLI_OPERATION_FLUSH` is exercised), test both `Z_DATA_ERROR` and truncated `Z_BUF_ERROR`, and pin `accept-encoding: identity` in both Guard 3 and `exec-placement-probe.sh`.

## Prevention Checklist

- Whenever proxying a `node:http`/`node:https` response into a Next.js Route Handler `new Response(...)`, always request `accept-encoding: identity` upstream, strip `content-encoding`, and either decode or fail closed on compressed upstream responses.
- Never rely solely on `pipeline(src, transform, cb)` to observe `Z_BUF_ERROR` on a terminal `Transform` (`zlib` decoder); invoke an idempotent error reporter from both `pipeline`'s callback and the readable consumer `catch` (or terminate the pipeline in a `PassThrough`).
- On `#8629` sites that call `reportSilentFallback(null, ...)`, pass primitive `errName`/`errCode`/`errMessage` fields to `log.error` rather than a live `err: Error` to avoid duplicate untagged `pino-mirror` Sentry captures.
- Test streaming flush behavior with Promise gates asserting chunk-1 excludes chunk-2, never wall-clock `Date.now()` vs `setTimeout` margins.

## Session Errors

1. **Cloudflare HTTP 403 (`error code: 1010`) on Python `urllib.request` probe against `https://app.soleur.ai/api/inngest`.**
   **Prevention:** Use `curl` (wrapped by Python only for hex/gunzip parsing) when probing Cloudflare-fronted production URLs from scripts.
2. **Sentry `/events/` API returned HTTP 400 (`transactions/discover/events datasets no longer available`).**
   **Prevention:** Query Sentry `/issues/` for issue metadata and use Better Stack ClickHouse SQL (`scripts/betterstack-query.sh`) + prod Supabase read-only queries for event-level forensics.
3. **`technical-ruling-gate.sh --branch` failed (`bad-ruling-shape`) on `decision-challenges.md:10` due to parenthetical text before `:`.**
   **Prevention:** Keep ruling lines strictly in `Ruled by <Role> agent, <YYYY-MM-DD>: <decision> - <rationale>` format and run `technical-ruling-gate.sh --branch` immediately after editing `decision-challenges.md`.
4. **Initial TDD GREEN hit two transport-test failures: custom `reader.cancel("consumer-done")` bypassed `ABORT_ERR` check, and a fake `content-length: 9999` on a chunked gzip test caused Node `Error: aborted`.**
   **Prevention:** Always track consumer cancellation synchronously in the outer `ReadableStream.cancel()` wrapper, and only set `content-length` on complete buffered payloads (`gzipSync`), never on chunked streaming fixtures.
5. **Terminal `Transform` in `pipeline(res, decoder, cb)` dropped `Z_BUF_ERROR` observability on truncated compressed payloads (surfaced by 4 parallel review seats).**
   **Prevention:** Share an idempotent `reportDecodeFailure` helper across both `pipeline` callback and `ReadableStream.pull()` `catch`, and include a truncated-gzip (`Z_BUF_ERROR`) regression test in every streaming decompression suite.
6. **Wrong script path/flag guesses from memory (`redact-sentinel.sh`, `prepush-secret-scan.sh`, `review-scan-gate.sh`, `fix-round-seats.sh --since`, `pipeline-tally.sh add-seats`).**
   **Prevention:** Check script locations under `skills/<name>/scripts/` or read the script's top usage header before invoking unfamiliar flags.
7. **`log.error({ ..., err })` alongside `reportSilentFallback(null, ...)` emitted duplicate `pino-mirror` Sentry events (surfaced by `pattern-recognition-specialist`).**
   **Prevention:** On `#8629` sites that call `reportSilentFallback(null, ...)`, pass primitive error fields (`errName`, `errCode`, `errMessage`) to `log.error` instead of a live `Error` object under key `err`.
