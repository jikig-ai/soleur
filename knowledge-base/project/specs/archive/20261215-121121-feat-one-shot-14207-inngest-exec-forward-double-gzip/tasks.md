# Tasks: feat-one-shot-14207-inngest-exec-forward-double-gzip

Plan: `knowledge-base/project/plans/2026-12-15-fix-inngest-exec-forward-double-gzip-plan.md`
Issue: #14207 | Branch: `feat-one-shot-14207-inngest-exec-forward-double-gzip`

## Phase 1: Failing Regression Tests & Guard 3 Contract Update (TDD RED)

- [x] 1.1 Update Guard 3 in `apps/web-platform/test/server/inngest/exec-placement-forward.test.ts`
  - [x] 1.1.1 Add `"accept-encoding": "gzip, br"` to `inboundHeaders`, exempt `"accept-encoding"` from verbatim equality, include `"accept-encoding"` in expected `receivedEndToEnd`, and assert `got.headers["accept-encoding"] === "identity"` (per-side control).
  - [x] 1.1.2 Add a direct `buildForwardHeaders(req)["accept-encoding"] === "identity"` assertion (for inbound `"gzip, br"`) in Guard 3's builder test so `inngest-exec-receiver.ts` cannot mask Guard Contract Mutation #1.
- [x] 1.2 Add unit and real-socket transport regression tests in `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts`
  - [x] 1.2.1 Unit tests for `buildForwardHeaders`: strips inbound `Accept-Encoding` (`gzip`, `gzip, br`, `deflate`, absent) and sets canonical `"accept-encoding": "identity"` with no duplicate casing key.
  - [x] 1.2.2 Unit tests for `resolveUpstreamEncoding`: absent, empty, `identity`, `IDENTITY, identity`, `gzip`, `GZIP`, `x-gzip`, `gzip, identity`, `deflate`, `br`, `zstd`, `compress`, `gzip, gzip`, `gzip, br`, and `string[]` multi-header values.
  - [x] 1.2.3 Raw `createHttpsServer` gzip-capable upstream test asserting `req.headers["accept-encoding"] === "identity"`, single-decode integrity (including simulated outer gzip pass mirroring Next.js `sendResponse` + `compression`), and no `content-encoding` header.
  - [x] 1.2.4 Defense-in-depth streaming decompression tests (`gzip` with `Z_SYNC_FLUSH` verifying first chunk arrives before upstream ends, `x-gzip`, `deflate`, `br` with `BROTLI_OPERATION_FLUSH`, `GZIP, identity`) verifying both `content-encoding` and `content-length` are stripped; plus `Content-Encoding: identity` test verifying `content-encoding` is stripped while `content-length` is preserved.
  - [x] 1.2.5 Fail-closed tests for unsupported (`zstd`, `compress`, `bogus`) and stacked (`gzip, gzip`, `gzip, br`) `Content-Encoding` headers (including on status `204`) rejecting with `PlacementForwardError` and destroying upstream.
  - [x] 1.2.6 Null-body response tests (`204`, `304`, `HEAD` with supported `Content-Encoding: gzip`) resolving `res.body === null` with `content-encoding` and `content-length` stripped (no `TypeError` or `Z_BUF_ERROR`).
  - [x] 1.2.7 Mid-stream corrupt gzip error test (rejects reader cleanly with no uncaught exception, destroys upstream, calls `reportSilentFallback(null, { feature: "inngest-exec-placement", op: "placement.forward_decompress_failed", ... })`) and consumer `reader.cancel()` test (closes upstream cleanly, does NOT call `reportSilentFallback`).
  - [x] 1.2.8 `startInngestExecReceiver` test verifying a marked POST arriving with `accept-encoding: gzip` is rewritten to `req.headers["accept-encoding"] === "identity"` before `httpServer.emit("request", req, res)`.
- [x] 1.3 Run `cd apps/web-platform && npx vitest run test/server/inngest/exec-forward-transport.test.ts test/server/inngest/exec-placement-forward.test.ts` and confirm new/updated assertions fail (RED).

## Phase 2: Transport Fix, Receiver Hardening & Probe Update (TDD GREEN)

- [x] 2.1 Update `apps/web-platform/server/inngest/exec-forward-client.ts`
  - [x] 2.1.1 In `buildForwardHeaders(req)`, strip `lower === "accept-encoding"` and set `out["accept-encoding"] = "identity"`.
  - [x] 2.1.2 Add exported `resolveUpstreamEncoding` and `createResponseDecoder` (`createGunzip({ flush: Z_SYNC_FLUSH })`, `createInflate({ flush: Z_SYNC_FLUSH })`, `createBrotliDecompress({ flush: BROTLI_OPERATION_FLUSH })`) with exhaustive `never` check.
  - [x] 2.1.3 In `forwardStepCall` response callback: handle already-settled `res.resume()`, wrap validation/header/stream/Response construction in pre-settle `try/catch` (destroying `res`, `bodyStream`, `upstream` on error before `fail(err)`), validate `resolveUpstreamEncoding` before null-body short-circuit, strip `content-encoding` always and `content-length` when decompressing, handle `204`/`205`/`304`/`HEAD` null-body responses, wire `stream.pipeline(res, decoder, cb)` with `consumerCancelled` + `decoder.errored?.code === "ABORT_ERR"` cancel suppression and `#8629`-safe `log.error` + `reportSilentFallback(null, ...)` on genuine mid-stream decode errors, and keep Guard 4 clean (2 `.setTimeout(` calls, 0 banned tokens).
- [x] 2.2 Update `apps/web-platform/server/inngest-exec-receiver.ts`
  - [x] 2.2.1 Set `req.headers["accept-encoding"] = "identity"` inside `if (isForwardedStepCall(req))` immediately before `params.httpServer.emit("request", req, res)` to close the `web-1`-before-`web-2` rolling-deploy window.
- [x] 2.3 Update `apps/web-platform/scripts/exec-placement-probe.sh`
  - [x] 2.3.1 Import `buildForwardHeaders` from `./server/inngest/exec-forward-client.ts`, assert inbound `accept-encoding: gzip, br` rewrites to `"identity"`, print `"exec-forward-identity:ok"` alongside `"exec-placement: ok"`, and update the top-of-file comment.

## Phase 3: Verification & Post-Incident Report

- [x] 3.1 Run affected Vitest suites: `cd apps/web-platform && npx vitest run test/server/inngest/exec-forward-transport.test.ts test/server/inngest/exec-placement-forward.test.ts test/server/inngest/exec-placement-decision.test.ts test/server/inngest/execution-placement.test.ts` (all green).
- [x] 3.2 Run typegen, typecheck, lint, and production build: `cd apps/web-platform && npx next typegen && npm run typecheck && npm run lint && npm run build` (all exit 0).
- [x] 3.3 Run discoverability probe: `bash apps/web-platform/scripts/exec-placement-probe.sh` (exits 0 in <15 s, prints `exec-placement: ok` and `exec-forward-identity:ok`).
- [x] 3.4 Author post-incident report `knowledge-base/engineering/operations/post-mortems/2026-12-15-inngest-exec-forward-double-gzip-postmortem.md` via `soleur:incident` (redaction-gated, no-SSH primary probes) to satisfy `constitution.md` Incident-PIR Gate before PR-ready.
- [ ] 3.5 Verify CI's required `test` and `guards-ruleset` checks on the pushed head.
