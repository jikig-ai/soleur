---
title: "fix(inngest): exec-forward double-gzips forwarded /api/inngest step responses, breaking host-affine crons"
type: fix
date: 2026-12-15
slug: fix-inngest-exec-forward-double-gzip
branch: feat-one-shot-14207-inngest-exec-forward-double-gzip
issue: 14207
closes: 14207
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# fix(inngest): exec-forward double-gzips forwarded /api/inngest step responses, breaking host-affine crons

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-15
**Sections enhanced:** Proposed Solution, Implementation Phases, Technical Considerations, Research Insights, Observability, Guard Contract, Acceptance Criteria, Test Scenarios
**Research agents used:** CTO (`soleur:engineering:cto`), CPO (`soleur:product:cpo`), SpecFlow + Learnings (`soleur:product:spec-flow-analyzer` + `learnings-researcher`), Plan Review Panel (`code-simplicity-reviewer` + `typescript-reviewer` + `architecture-strategist`), Deepen-Plan Pass (`security-sentinel` + `observability-coverage-reviewer` + verify-the-negative)

### Key Improvements

1. **Live-verified consumer-cancel error suppression (`ECONNRESET` vs `ABORT_ERR`):** Empirical Node verification showed that `reader.cancel()` on `Readable.toWeb(decoder)` sets `decoder.errored.code === "ABORT_ERR"` while `stream.pipeline` destroys `res` and delivers `ECONNRESET` to its callback. Checking `(decoder.errored as NodeJS.ErrnoException | null)?.code === "ABORT_ERR"` alongside `ERR_STREAM_PREMATURE_CLOSE` / `ABORT_ERR` prevents false-positive Sentry reports on normal client disconnects.
2. **Exact response validation & null-body ordering:** `resolveUpstreamEncoding` now runs *before* the `204`/`205`/`304`/`HEAD` null-body short-circuit (so unsupported/stacked encodings fail closed uniformly even on null-body responses), while `bodyStream?.destroy()` cleans up in-flight uploads on early rejection and `if (settled) { res.resume(); return; }` prevents socket leaks on timeout races.
3. **Eliminated Guard 3 mutation-masking & `#8629` Sentry deduplication trap:** Added a direct `buildForwardHeaders` identity assertion inside Guard 3 so `inngest-exec-receiver.ts`'s rolling-deploy guard cannot mask Guard Contract Mutation #1; used `reportSilentFallback(null, ...)` with a dedicated static `message` alongside `log.error({ err })` so Sentry's `Dedupe` integration does not drop the `feature=inngest-exec-placement, op=placement.forward_decompress_failed` tags; corrected `liveness_signal` to reflect `app_container_warn_filter` (`level_int >= 40`).

### New Considerations Discovered

- `apps/web-platform/package.json` `"@types/node": "^22.14.0"` resolves to `@types/node@22.19.15` (which does declare `createZstdDecompress`); cutting `zstd` stands purely because Next.js 16.4.6 `compression` middleware only negotiates `["gzip", "deflate", "identity"]` and `{gzip, x-gzip, deflate, br}` avoids speculative decoding surface.
- `createBrotliDecompress({ flush: zlibConstants.BROTLI_OPERATION_FLUSH })` guarantees incremental chunk flush parity with `Z_SYNC_FLUSH` on `createGunzip`/`createInflate`.
- Typecheck-verified reference implementation (`strict: true`, `0` diagnostics, Guard 4 clean: 2 `.setTimeout(` calls, 0 banned tokens) is embedded in Proposed Solution.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Overview

In production (`app.soleur.ai`), when the Cloudflare load balancer routes an Inngest `host-affine` or `volume-bound` step POST (`POST /api/inngest?fnId=...`) to a non-exec host (`web-2`), `apps/web-platform/server/inngest/exec-forward-client.ts` forwards the inbound `accept-encoding: gzip` header to the exec host (`web-1:8445`) and passes the resulting raw gzipped `IncomingMessage` stream verbatim into a Web `Response`. Next.js 16.4.6's `sendResponse` strips `content-encoding`, `content-length`, and `transfer-encoding` (`FORBIDDEN_HEADERS`) before piping the body to Node's `ServerResponse`, causing `web-2`'s `compression` middleware to gzip the already-gzipped stream a second time while emitting a single `Content-Encoding: gzip` header. `soleur-inngest` gunzips once, receives inner gzip magic bytes (`0x1f 0x8b ...`), and fails with `invalid character '\x1f' looking for beginning of value`.

This plan fixes the internal forwarding hop at three layers:

1. **Primary request-side fix (`buildForwardHeaders`):** strip any inbound `accept-encoding` header and set `"accept-encoding": "identity"` so `web-1` sends uncompressed, unbuffered streaming bytes over the internal `web-2 -> web-1:8445` hop (also preserving ADR-243 3-second heartbeat delivery without internal zlib buffering).
2. **Rolling-deploy receiver hardening (`startInngestExecReceiver`):** rewrite `req.headers["accept-encoding"] = "identity"` on admitted forwarded step calls on `web-1:8445` before re-emitting onto `httpServer`, eliminating the `web-1`-before-`web-2` rolling-deploy exposure window while old `web-2` is still draining.
3. **Defense-in-depth response-side streaming decompression (`forwardStepCall`):** normalize upstream `Content-Encoding`, always strip `content-encoding`, transparently stream-decompress single-layer `gzip`/`x-gzip`, `deflate`, or `br` via `node:stream` `pipeline` while stripping stale `content-length`, handle null-body statuses (`204`/`205`/`304`/`HEAD`), and fail closed with `PlacementForwardError` on unsupported or stacked encodings before settling the promise.

## Problem Statement / Motivation

On 2026-12-15 between `09:04:45Z` and `10:15:00Z`, Better Stack recorded 32 `soleur-inngest` SDK response-stream parse errors (`invalid character '\x1f' looking for beginning of value`), causing `cron-content-generator` (Ref #13980), `cron-git-data-erasure-redrive`, and `cron-agent-spawn-stale-settle` to fail, and exposing founder-facing `volume-bound` BYOK leader-loop steps (`agent-on-spawn-requested`) whenever Cloudflare LB steers step POSTs to `web-2`.

Direct live reproduction against `https://app.soleur.ai/api/inngest?fnId=soleur-runtime-cron-content-generator` with `Accept-Encoding: gzip` confirmed:

- 1 of 6 requests (landed directly on `web-1`): `HTTP/2 201`, `Content-Encoding: gzip`, 158 bytes → 1× gunzip → valid JSON (`171` bytes).
- 5 of 6 requests (landed on `web-2` → forwarded to `web-1:8445`): `HTTP/2 201`, `Content-Encoding: gzip`, 183 bytes → 1× gunzip → 157 bytes starting with `1f8b08000000` → 2× gunzip → valid JSON (`171` bytes).

## Proposed Solution

### 1. Request-side identity negotiation (`exec-forward-client.ts › buildForwardHeaders()`)

- In `buildForwardHeaders(req)`, skip `lower === "accept-encoding"` alongside `HOP_BY_HOP` and `connTokens`, and unconditionally set `out["accept-encoding"] = "identity"` next to `out[EXEC_FORWARD_HEADER] = "1"`.
- Keep `HOP_BY_HOP` strictly RFC 7230 §6.1 + `host` so its semantics stay exact on both request and response paths.

### 2. Rolling-deploy receiver guard (`inngest-exec-receiver.ts › startInngestExecReceiver()`)

- Inside the `isForwardedStepCall(req)` branch before `params.httpServer.emit("request", req, res)`, set `req.headers["accept-encoding"] = "identity"`.
- Because `ci-deploy.sh` upgrades primary `web-1` before `fan_out_to_peers` upgrades `web-2`, and Next.js's `compression` middleware (`Negotiator`) reads `req.headers["accept-encoding"]` (not `rawHeaders`), this closes the rolling-deploy skew window immediately once `web-1` rolls, even while an older `web-2` still forwards `accept-encoding: gzip`.

### 3. Defense-in-depth response decoding (`exec-forward-client.ts › forwardStepCall()`)

- Extract an exported pure helper `resolveUpstreamEncoding(rawHeader: string | string[] | undefined)` inline in `exec-forward-client.ts` returning a discriminated union:
  - `{ kind: "identity" }` when absent, empty, or containing only `"identity"` tokens (case-insensitive, trimmed, comma-split across single or multi-value headers);
  - `{ kind: "decompress"; encoding: "gzip" | "deflate" | "br" }` when exactly one non-identity token remains in `{ "gzip", "x-gzip", "deflate", "br" }` (`"x-gzip"` maps to `"gzip"`);
  - `{ kind: "unsupported"; raw: string }` when `> 1` non-identity tokens remain (stacked encodings such as `"gzip, gzip"` or `"gzip, br"`, per CTO ruling T1) or any unknown token appears (including `"zstd"`, per CTO ruling T2).
- **Pre-settle validation & exact ordering (`settled` flag ordering fix):** inside the `httpsRequest` response callback:
  1. If `settled` is already `true` (e.g., connect-timeout race), call `res.resume(); return;`.
  2. Inside `try { ... } catch (err) { res.destroy(); bodyStream?.destroy(); if (!upstream.destroyed) upstream.destroy(); fail(err); return; }`:
     - Run `resolveUpstreamEncoding(res.headers["content-encoding"])` FIRST — throw `PlacementForwardError` on `kind === "unsupported"` even for null-body statuses.
     - Build response `Headers`: skip `HOP_BY_HOP`, `connTokens`, `lower === "content-encoding"` (always, per CTO ruling T3), and `lower === "content-length"` when `resolved.kind === "decompress"` (CTO ruling T3).
     - Check null-body responses (`req.method.toUpperCase() === "HEAD" || status === 204 || status === 205 || status === 304`): call `res.resume()`, skip decoder construction, and construct `new Response(null, { status, statusText, headers })`.
     - Otherwise, if `resolved.kind === "decompress"`, create the streaming decoder via exhaustive `switch (resolved.encoding)` (`createGunzip({ flush: zlibConstants.Z_SYNC_FLUSH })`, `createInflate({ flush: zlibConstants.Z_SYNC_FLUSH })`, `createBrotliDecompress({ flush: zlibConstants.BROTLI_OPERATION_FLUSH })`), wire `pipeline(res, decoder, cb)`, and wrap `Readable.toWeb(decoder)`.
     - Otherwise (`identity`), wrap `Readable.toWeb(res)`.
     - Set `settled = true` ONLY immediately before `resolve(response)`.
- **Mid-stream error & consumer-cancel handling in `pipeline(res, decoder, (err) => { ... })`:**
  - If `!err`, return.
  - Always tear down the upstream socket: `if (!upstream.destroyed) upstream.destroy()`.
  - Suppress error reporting on normal consumer cancellation: treat `code === "ERR_STREAM_PREMATURE_CLOSE" || code === "ABORT_ERR" || decoderErrCode === "ABORT_ERR"` (where `decoderErrCode = (decoder.errored as NodeJS.ErrnoException | null)?.code`) as consumer abort and return silently. (Verified live on Node: `reader.cancel()` aborts `decoder` with `ABORT_ERR`, which causes `pipeline` to destroy `res` and deliver `ECONNRESET` to `cb`.)
  - For genuine mid-stream decompression/upstream errors (per CTO ruling T4 + `#8629` deduplication fix): emit `log.error({ op: EXEC_PLACEMENT_FEATURE, event: "exec_forward_decompress_failed", encoding: resolved.encoding, statusCode: res.statusCode, err }, "placement_decision: forward_decompress_failed")` AND `reportSilentFallback(null, { feature: EXEC_PLACEMENT_FEATURE, op: "placement.forward_decompress_failed", message: "inngest exec forward mid-stream decompression failed", extra: { encoding: resolved.encoding, statusCode: res.statusCode, errCode: code ?? null, errMessage: err instanceof Error ? err.message : String(err) } })` so Sentry receives both the stack trace (Layer 2 pino-mirror) and the tagged `feature=inngest-exec-placement, op=placement.forward_decompress_failed` event without Sentry `Dedupe` dropping the tags.
- **Guard 4 compliance (`exec-placement-forward.test.ts`):** do NOT add any third `.setTimeout(` call or any banned token (`AbortSignal`, `headersTimeout`, `requestTimeout`, `keepAliveTimeout`, `timeout:`) to `exec-forward-client.ts`.

### Reference Implementation Sketch (typecheck-verified, `strict: true`, Guard 4 clean)

```ts
import { Readable, pipeline, type Transform } from "node:stream";
import {
  constants as zlibConstants,
  createBrotliDecompress,
  createGunzip,
  createInflate,
} from "node:zlib";

export type SupportedUpstreamEncoding = "gzip" | "deflate" | "br";
export type ResolvedUpstreamEncoding =
  | { kind: "identity" }
  | { kind: "decompress"; encoding: SupportedUpstreamEncoding }
  | { kind: "unsupported"; raw: string };

/**
 * Normalize an upstream `Content-Encoding` header for the pinned internal hop.
 * Supports at most one non-identity coding in {gzip, x-gzip, deflate, br};
 * stacked (>1) or unknown encodings return `unsupported` (fail-closed, #14207).
 */
export function resolveUpstreamEncoding(
  rawHeader: string | string[] | undefined,
): ResolvedUpstreamEncoding {
  const raw = Array.isArray(rawHeader) ? rawHeader.join(", ") : (rawHeader ?? "");
  const tokens = raw
    .split(",")
    .map((t) => t.trim().toLowerCase())
    .filter((t) => t.length > 0 && t !== "identity");

  if (tokens.length === 0) return { kind: "identity" };
  if (tokens.length > 1) return { kind: "unsupported", raw };

  const token = tokens[0];
  if (token === "gzip" || token === "x-gzip") {
    return { kind: "decompress", encoding: "gzip" };
  }
  if (token === "deflate") {
    return { kind: "decompress", encoding: "deflate" };
  }
  if (token === "br") {
    return { kind: "decompress", encoding: "br" };
  }
  return { kind: "unsupported", raw };
}

function createResponseDecoder(encoding: SupportedUpstreamEncoding): Transform {
  switch (encoding) {
    case "gzip":
      return createGunzip({ flush: zlibConstants.Z_SYNC_FLUSH });
    case "deflate":
      return createInflate({ flush: zlibConstants.Z_SYNC_FLUSH });
    case "br":
      return createBrotliDecompress({ flush: zlibConstants.BROTLI_OPERATION_FLUSH });
    default: {
      const _exhaustive: never = encoding;
      throw new Error(`unexpected encoding: ${String(_exhaustive)}`);
    }
  }
}

export function buildForwardHeaders(req: Request): Record<string, string> {
  const connTokens = connectionTokens(req.headers.get("connection"));
  const out: Record<string, string> = {};
  for (const [name, value] of req.headers) {
    const lower = name.toLowerCase();
    if (HOP_BY_HOP.has(lower) || connTokens.has(lower) || lower === "accept-encoding") {
      continue;
    }
    out[name] = value;
  }
  out["accept-encoding"] = "identity";
  out[EXEC_FORWARD_HEADER] = "1";
  return out;
}
```

Inside `forwardStepCall`, track `let bodyStream: Readable | undefined;` (assigned when `req.body` is present) so early response rejection destroys any in-flight upload stream alongside `res` and `upstream`:

```ts
(res: IncomingMessage) => {
  if (settled) {
    res.resume();
    return;
  }
  try {
    const resolved = resolveUpstreamEncoding(res.headers["content-encoding"]);
    if (resolved.kind === "unsupported") {
      throw new PlacementForwardError(
        `placement.forward_failed: unsupported upstream content-encoding: ${resolved.raw}`,
      );
    }

    const connTokens = connectionTokens(
      typeof res.headers.connection === "string" ? res.headers.connection : undefined,
    );
    const headers = new Headers();
    for (let i = 0; i + 1 < res.rawHeaders.length; i += 2) {
      const name = res.rawHeaders[i];
      const lower = name.toLowerCase();
      if (HOP_BY_HOP.has(lower) || connTokens.has(lower)) continue;
      if (lower === "content-encoding") continue;
      if (lower === "content-length" && resolved.kind === "decompress") continue;
      headers.append(name, res.rawHeaders[i + 1]);
    }

    const status = res.statusCode ?? 502;
    const isNullBody =
      req.method.toUpperCase() === "HEAD" ||
      status === 204 ||
      status === 205 ||
      status === 304;

    let response: Response;
    if (isNullBody) {
      res.resume();
      response = new Response(null, {
        status,
        statusText: res.statusMessage,
        headers,
      });
    } else if (resolved.kind === "decompress") {
      const decoder = createResponseDecoder(resolved.encoding);
      pipeline(res, decoder, (err) => {
        if (!err) return;
        if (!upstream.destroyed) upstream.destroy();
        const code = (err as NodeJS.ErrnoException).code;
        const decoderErrCode = (decoder.errored as NodeJS.ErrnoException | null)?.code;
        if (
          code === "ERR_STREAM_PREMATURE_CLOSE" ||
          code === "ABORT_ERR" ||
          decoderErrCode === "ABORT_ERR"
        ) {
          return;
        }
        log.error(
          {
            op: EXEC_PLACEMENT_FEATURE,
            event: "exec_forward_decompress_failed",
            encoding: resolved.encoding,
            statusCode: res.statusCode,
            err,
          },
          "placement_decision: forward_decompress_failed",
        );
        reportSilentFallback(null, {
          feature: EXEC_PLACEMENT_FEATURE,
          op: "placement.forward_decompress_failed",
          message: "inngest exec forward mid-stream decompression failed",
          extra: {
            encoding: resolved.encoding,
            statusCode: res.statusCode,
            errCode: code ?? null,
            errMessage: err instanceof Error ? err.message : String(err),
          },
        });
      });
      const webBody = Readable.toWeb(decoder) as unknown as ReadableStream;
      response = new Response(webBody, {
        status,
        statusText: res.statusMessage,
        headers,
      });
    } else {
      const webBody = Readable.toWeb(res) as unknown as ReadableStream;
      response = new Response(webBody, {
        status,
        statusText: res.statusMessage,
        headers,
      });
    }

    settled = true;
    resolve(response);
  } catch (err) {
    res.destroy();
    bodyStream?.destroy();
    if (!upstream.destroyed) upstream.destroy();
    fail(err);
  }
}
```

### 4. Tests, Guard 3 parity, probe, and PIR

- Update Guard 3 in `apps/web-platform/test/server/inngest/exec-placement-forward.test.ts`:
  - Include `"accept-encoding": "gzip, br"` in `inboundHeaders`, exempt `"accept-encoding"` from verbatim equality, include it in expected `receivedEndToEnd`, and explicitly assert `got.headers["accept-encoding"] === "identity"` (per-side control).
  - Also assert `buildForwardHeaders(req)["accept-encoding"] === "identity"` directly inside Guard 3's builder test (line 709) so `inngest-exec-receiver.ts`'s rolling-deploy guard cannot mask Guard Contract Mutation #1.
- Add unit and real-socket transport regression tests in `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts` covering `buildForwardHeaders`, `resolveUpstreamEncoding`, gzip-capable raw `createHttpsServer` upstream single-decode + streaming chunk delivery, `x-gzip`/`deflate`/`br` decompression, `identity`/mixed-case/whitespace headers, null-body `204`/`304`/`HEAD` (both supported gzip and unsupported `zstd` fail-closed), stacked & unknown `Content-Encoding` fail-closed `PlacementForwardError`, corrupt mid-stream gzip error propagation + Sentry mirror, consumer `reader.cancel()` silent cleanup, and receiver `accept-encoding` normalization.
- Extend `apps/web-platform/scripts/exec-placement-probe.sh` (~12 lines, updating header comment) to import `buildForwardHeaders` and verify `accept-encoding: gzip, br` rewrites to `"identity"`, printing `"exec-forward-identity:ok"` alongside `"exec-placement: ok"`.
- Author the post-incident report (`knowledge-base/engineering/operations/post-mortems/2026-12-15-inngest-exec-forward-double-gzip-postmortem.md`) via `soleur:incident` so `soleur:ship` Phase 5.5 Incident-PIR Gate is satisfied before merge.

## Files to Edit

- `apps/web-platform/server/inngest/exec-forward-client.ts` (~85 LOC changed)
- `apps/web-platform/server/inngest-exec-receiver.ts` (~4 LOC changed)
- `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts` (~200 LOC added)
- `apps/web-platform/test/server/inngest/exec-placement-forward.test.ts` (~30 LOC changed)
- `apps/web-platform/scripts/exec-placement-probe.sh` (~14 LOC added)

## Files to Create

- `knowledge-base/engineering/operations/post-mortems/2026-12-15-inngest-exec-forward-double-gzip-postmortem.md` (~80 LOC — PIR for the 2026-12-15 production outage per `constitution.md` Incident-PIR Gate)

## Implementation Phases

### Phase 1: Failing Regression Tests & Guard 3 Contract Update (TDD RED)

- Update Guard 3 in `apps/web-platform/test/server/inngest/exec-placement-forward.test.ts` (`inboundHeaders` includes `"accept-encoding": "gzip, br"`, asserts `got.headers["accept-encoding"] === "identity"` and all other end-to-end headers verbatim; builder test directly asserts `buildForwardHeaders(req)["accept-encoding"] === "identity"`).
- Add failing unit + transport tests in `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts` covering all Acceptance Criteria and Test Scenarios (including receiver `accept-encoding` rewrite test and raw `createHttpsServer` client-only tests).
- Confirm targeted tests fail before implementation (`cd apps/web-platform && npx vitest run test/server/inngest/exec-forward-transport.test.ts test/server/inngest/exec-placement-forward.test.ts`).

### Phase 2: Transport Fix, Receiver Hardening & Probe Update (TDD GREEN)

- Implement `accept-encoding: identity` override in `exec-forward-client.ts › buildForwardHeaders()`.
- Implement `resolveUpstreamEncoding`, `createResponseDecoder`, pre-settle `try/catch` with `res.resume()` guard on already-settled responses and `bodyStream?.destroy()` on rejection, null-body handling (after encoding validation), header stripping, `stream.pipeline` streaming decompression (`gzip`/`x-gzip`, `deflate`, `br`), consumer-cancel suppression (`decoder.errored?.code === "ABORT_ERR"`), and mid-stream error logging + `reportSilentFallback(null, ...)` in `exec-forward-client.ts › forwardStepCall()`.
- Add `req.headers["accept-encoding"] = "identity"` before `params.httpServer.emit("request", req, res)` in `inngest-exec-receiver.ts › startInngestExecReceiver()`.
- Extend `apps/web-platform/scripts/exec-placement-probe.sh` with the `buildForwardHeaders` identity check and `"exec-forward-identity:ok"` output.

### Phase 3: Verification & Post-Incident Report

- Run targeted Vitest suites: `exec-forward-transport.test.ts`, `exec-placement-forward.test.ts`, `exec-placement-decision.test.ts`, `execution-placement.test.ts`.
- Run `cd apps/web-platform && npx next typegen && npm run typecheck && npm run lint && npm run build`.
- Run `bash apps/web-platform/scripts/exec-placement-probe.sh` and confirm both `"exec-placement: ok"` and `"exec-forward-identity:ok"` print in <15 s.
- Author `knowledge-base/engineering/operations/post-mortems/2026-12-15-inngest-exec-forward-double-gzip-postmortem.md` via `soleur:incident` (redaction-gated, no-SSH primary probes, follow-ups filed only if passing `wg-defer-only-after-inline-triage`).

## Technical Considerations

- **Framework & runtime versions (`soleur:nextjs-react`):** `apps/web-platform/package.json` pins `next: ~16.4.6`, `react: ^19.1.0`, `@types/node: ^22.14.0` (resolves to `22.19.15`), `inngest: ^4.26.0`; Node runtime is `v26.15.0` locally (`node:24-trixie-slim` in prod Docker). Change touches App Router Route Handler helper (`app/api/inngest/route.ts` → `server/inngest/exec-forward-client.ts`) and custom server ingress (`server/inngest-exec-receiver.ts`). No new routes, no Client Components, no Server Actions, no caching changes.
- **CTO Rulings (2026-12-15 — persisted in `decision-challenges.md`):**
  - **T1 (Stacked `Content-Encoding`):** Fail-closed with `PlacementForwardError` whenever `> 1` non-`identity` encoding token appears after comma-splitting, trimming, lowercasing, and removing `"identity"` tokens.
  - **T2 (Supported decoding set):** Support `{ "gzip", "x-gzip", "deflate", "br" }` only; reject `zstd` and any unknown token with `PlacementForwardError` (Next.js 16.4.6 `compression` only negotiates `["gzip", "deflate", "identity"]`, and limiting to `{gzip, x-gzip, deflate, br}` matches #14207 with zero speculative decoding surface).
  - **T3 (Response header stripping):** Always strip `content-encoding`; strip `content-length` ONLY when decompressing (preserving accurate `content-length` on identity responses).
  - **T4 (Mid-stream decompression error observability):** Emit `log.error` + `reportSilentFallback(null, { feature: EXEC_PLACEMENT_FEATURE, op: "placement.forward_decompress_failed", message: "inngest exec forward mid-stream decompression failed", extra: { encoding, statusCode, errCode, errMessage } })` in the `stream.pipeline` callback for genuine mid-stream errors, suppressing normal consumer aborts (`ERR_STREAM_PREMATURE_CLOSE`, `ABORT_ERR`, or `decoder.errored?.code === "ABORT_ERR"`).
- **Empirical Node v26.15.0 findings:**
  - `stream.compose(src, createGunzip())` **deadlocks indefinitely** on a 0-byte compressed stream (`Warning: Detected unsettled top-level await`), whereas `stream.pipeline(res, decoder, cb)` + `Readable.toWeb(decoder)` handles 0-byte streams (`Z_BUF_ERROR`), incremental flushed streaming chunks (`Z_SYNC_FLUSH` / `BROTLI_OPERATION_FLUSH`), upstream errors, corrupt bytes (`Z_DATA_ERROR`), and consumer `reader.cancel()` without hanging or leaking uncaught `'error'` events.
  - On `reader.cancel()`, `Readable.toWeb(decoder)` sets `decoder.errored.code === "ABORT_ERR"` while `pipeline` destroys `res` and passes `ECONNRESET` to `cb(err)` — checking `decoder.errored?.code === "ABORT_ERR"` is therefore load-bearing to avoid false-positive Sentry reports.
  - RFC 9110 `deflate` in Next.js `compression` uses `zlib.createDeflate()` (RFC 1950 zlib-wrapped), so `createInflate({ flush: zlibConstants.Z_SYNC_FLUSH })` is exact (raw deflate fails closed with `Z_DATA_ERROR`).
- **No ADR amendment needed (CTO ruling):** Restores compliance with Next.js's decoded-`Response` contract on the existing `#9137` surface without changing ADR-033 placement semantics or ADR-243 streaming invariants.
- **Security, trust boundary & NFR impact:** `forwardStepCall` dials ONLY the hardcoded private-IP literal `EXEC_FORWARD_URL` (`https://10.0.1.10:8445/api/inngest`) with pinned CA, `rejectUnauthorized: true`, and `INTERNAL_TLS_MIN_VERSION` (`TLSv1.3`), and `web-1:8445` enforces `SOLEUR_PROXY_PEER_ALLOWLIST` pre-TLS — external attackers cannot inject compressed responses on this hop. Defense-in-depth still bounds memory and DoS risk: stacked encodings (`>1`) fail closed before reading a byte, `pipeline` + `Readable.toWeb` enforces streaming backpressure (~16 KiB `highWaterMark`, zero full-body buffering), and errors/cancellations destroy both `res` and `upstream`.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified live via `gh issue view`:** `#14207` `OPEN` (`priority/p1-high`, `type/bug`, `domain/engineering`); `#13980` `OPEN` (Segment B realignment context, not a blocker); `#9137` `CLOSED` (introduced `exec-forward-client.ts`).
- **Collision pre-check (`collision-precheck.sh 14207`):** matched only PR `#14208` (`WIP: feat-one-shot-14207-inngest-exec-forward-double-gzip`, draft PR on this exact branch; `foreign=none`).
- **Codebase & installed Next.js verification:**
  - `apps/web-platform/next.config.ts` omits `compress`, so Next.js 16.4.6 (`node_modules/next/dist/server/config-shared.js:114`) defaults `compress: true` and `router-server.js:143-145,318-327` attaches `compression()` middleware to every `ServerResponse`.
  - `node_modules/next/dist/server/send-response.js:18-22,49-51` (verbatim): `const FORBIDDEN_HEADERS = ['content-length', 'content-encoding', 'transfer-encoding'];` — unconditionally skipped when copying Route Handler `Response.headers` onto `ServerResponse`, because Next.js assumes Web `Response` bodies are already decoded (like `fetch`). When `exec-forward-client.ts` returned raw gzip bytes from `https.request`, `web-2`'s `compression` middleware saw no `Content-Encoding` header and compressed the stream a second time.
  - `node_modules/next/dist/compiled/compression/index.js:22` confirms `Negotiator` reads `req.headers["accept-encoding"]` (not `rawHeaders`) and skips compression (`nocompress("not acceptable")`) when `accept-encoding: identity` is set.
  - Sibling proxy sweep (`rg` across `apps/web-platform/server/` and `apps/web-platform/app/`): `exec-forward-client.ts` is the sole `https.request`/`http.request` Route Handler proxy (`credential-broker/classify.ts:278` already validates `content-encoding`; `session-proxy.ts` is WebSocket TCP/TLS framing).
  - Sibling test sweep: only `exec-forward-transport.test.ts` and `exec-placement-forward.test.ts` reference `exec-forward-client.ts`. Guard 3 in `exec-placement-forward.test.ts:648-674` asserts strict `receivedEndToEnd` equality against `new Set([...inboundEndToEnd, EXEC_FORWARD_HEADER])` and MUST be updated alongside `buildForwardHeaders`. Guard 4 (`exec-placement-forward.test.ts:901-925`) asserts `.setTimeout(` count === 2 and bans `AbortSignal`/`headersTimeout`/`requestTimeout`/`keepAliveTimeout`/`timeout:`.

### Mechanism Minimality (Phase 0.6b)

- **Property List:**
  1. **P1 (Uncompressed internal hop):** Forwarded step POSTs (`web-2 -> web-1:8445`) request `accept-encoding: identity` so `web-1` streams uncompressed, unbuffered bytes (preventing double-gzip and preserving ADR-243 3s heartbeats).
  2. **P2 (Single-decode integrity):** Any compressed upstream response arriving on `forwardStepCall` is transparently stream-decompressed with `content-encoding` and stale `content-length` stripped, ensuring Next.js compresses at most once for the client.
  3. **P3 (Streaming & lifecycle safety):** Both identity and decompressed paths stream chunk-by-chunk without buffering, propagating upstream/decompression errors and consumer cancellations cleanly without process-crashing unhandled `'error'` events or leaked sockets.
  4. **P4 (Fail-closed encoding boundary):** Unsupported, unknown, or stacked (`>1` non-identity) `Content-Encoding` headers destroy the upstream socket and reject with `PlacementForwardError` before settling.
- **Cut List:**
  - Disabling Next.js compression globally (`compress: false` in `next.config.ts`) → degrades public page/API compression; unnecessary because `accept-encoding: identity` + response decompression fixes the internal hop cleanly.
  - Creating a brand-new discoverability probe script → cut; `apps/web-platform/scripts/exec-placement-probe.sh` already exists on `origin/main` and extends cleanly in ~14 lines.
  - Supporting `zstd` decompression → cut per CTO ruling T2 (Next.js 16.4.6 `compression` middleware only negotiates `["gzip", "deflate", "identity"]`; avoids speculative decoding surface).

### Institutional Learnings & Advisory Gates

- **`integration-issues/2026-09-23-cloudflare-524-made-every-long-inngest-step-run-twice-and-commit-nothing.md` (ADR-243):** never buffer streamed step responses; unhandled stream errors trigger `server/crash-handlers.ts` `process.exit(1)`.
- **`logic-errors/2026-11-10-empty-probe-param-is-a-run-request-sdk-truthiness-parity.md` (#9137):** verify installed framework semantics directly (`send-response.js` + `compression` verified above).
- **`security-issues/2026-12-09-node24-trixie-bwrap-stderr-and-betterstack-mode1-stub-blindspot.md` (#13769):** `ci-deploy.sh` updates `web-1` before `fan_out_to_peers` updates `web-2`; receiver-side `accept-encoding: identity` closes that rolling-deploy window.
- **`2026-10-31-an-exempted-code-in-a-header-comparison-needs-one-control-per-side.md`:** Guard 3 header-set exemption for `accept-encoding` carries an explicit per-side control (inbound `"gzip, br"` → upstream `"identity"`).
- **GDPR Gate (Phase 2.7, triggered by `brand_survival_threshold: single-user incident`):** Advisory check ran (`days-stale = 8`, fresh). Zero regulated-data paths match the canonical regex; zero findings across `GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, and `GDPR-Art-9`. Fixing this bug restores `cron-git-data-erasure-redrive` (Art. 17 erasure redrive).

## Open Code-Review Overlap

None — verified on 2026-12-15 against all open `code-review`-labeled GitHub issues for `exec-forward-client.ts`, `inngest-exec-receiver.ts`, `exec-forward-transport.test.ts`, and `exec-placement-forward.test.ts`.

## User-Brand Impact

- **If this lands broken, the user experiences:** Founder-facing `volume-bound` BYOK leader-loop steps (`agent-on-spawn-requested`, `agent-on-spawn-settle`) and all `host-affine` crons (`cron-content-generator`, `cron-git-data-erasure-redrive`, `cron-agent-spawn-stale-settle`, `cron-daily-triage`, `cron-community-monitor`) fail whenever Cloudflare LB routes step POSTs through `web-2` — either via double-gzipped stream parse errors (`invalid character '\x1f'`), false-positive `PlacementForwardError` 502s, buffered heartbeat 524 timeouts, or mid-stream crashes that cause `soleur-inngest` to retry already-executed BYOK steps and double-bill a founder's Anthropic key.
- **If this leaks, the user's [data / workflow / money] is exposed via:** BYOK step-call payloads (workspace IDs, prompt content, run metadata) traversing the internal `web-2 -> web-1:8445` hop if TLS pinning (`ca` + `rejectUnauthorized: true` + TLS 1.3) or fail-closed refusal were weakened, or unintended double-billing of a founder's BYOK key if streaming heartbeats or response decoding fail after `web-1` completes a step.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Matches ADR-243 and #9137 because `/api/inngest` carries the founder-facing BYOK leader loop (`agent-on-spawn-requested`) where a single broken forward or retried step directly breaks and double-bills an individual founder's session, rather than only degrading aggregate background telemetry.
- **Sign-off:** `requires_cpo_signoff: true` in frontmatter; CPO sign-off obtained (`approved` — see `## Domain Review`); `soleur:engineering:review:user-impact-reviewer` will run at review time per `plugins/soleur/skills/review/SKILL.md`.

## Observability

```yaml
liveness_signal:
  what: "Per-function Sentry cron monitor check-ins (Layer 1) and zero soleur-inngest SDK stream parse errors in Better Stack (Layer 3); WARN/ERROR placement fault rows (level >= 40) ship through Vector app_container_warn_filter while healthy info-level placement_decision rows stay in local container stdout"
  cadence: per request (errors) and per cron schedule (Sentry monitors)
  alert_target: "Sentry issue alerts + Sentry cron monitor alerts + Better Stack inngest_step_524 exploration alert"
  configured_in: "apps/web-platform/server/inngest/exec-forward-client.ts, apps/web-platform/infra/betterstack-logs-alerts.tf, apps/web-platform/infra/sentry/cron-monitors.tf"
error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (reportSilentFallback + Pino breadcrumb/exception mirror, Layer 2) and Better Stack via Vector journald shipper (Layer 3)"
  fail_loud: "HTTP 502 { error: 'placement.forward_failed' } + pino logger.error + reportSilentFallback(feature='inngest-exec-placement', op='placement.forward_failed') on unsupported/stacked Content-Encoding or pre-header failure; pino logger.error + reportSilentFallback(null, { feature: 'inngest-exec-placement', op: 'placement.forward_decompress_failed', message: 'inngest exec forward mid-stream decompression failed' }) on mid-stream decode failure"
failure_modes:
  - mode: "Upstream emits unsupported or stacked Content-Encoding (e.g., zstd, compress, or gzip, gzip)"
    detection: "Layer 2 (pino logger.error + Sentry reportSilentFallback op=placement.forward_failed) and Layer 5 (Sentry release tag on web-platform@<version>+<sha>)"
    alert_route: "Sentry web-platform error issue (feature=inngest-exec-placement, op=placement.forward_failed) + HTTP 502 to soleur-inngest triggering Layer 1 (sentry-correlation / Sentry monitor) if retries exhaust"
  - mode: "Corrupt or truncated compressed upstream stream fails mid-response during decompression"
    detection: "Layer 2 (pino logger.error event=exec_forward_decompress_failed + Sentry reportSilentFallback(null) op=placement.forward_decompress_failed with encoding, statusCode, errCode) + aborted Web ReadableStream"
    alert_route: "Sentry web-platform error issue (feature=inngest-exec-placement, op=placement.forward_decompress_failed) + Layer 3 (vector journald shipper for inngest-server.service stream-parse errors)"
  - mode: "Regression re-introduces double-gzipped /api/inngest response on web-2"
    detection: "Layer 3 (vector journald shipper capturing inngest-server.service 'error parsing SDK response stream' / invalid character '\\x1f') and Layer 1 (Sentry monitor missed/error check-ins on host-affine crons)"
    alert_route: "Sentry cron monitor alerts (apps/web-platform/infra/sentry/cron-monitor-alerts.tf) + Better Stack logs alerts (apps/web-platform/infra/betterstack-logs-alerts.tf)"
  - mode: "Buffered internal compression stalls 3s ADR-243 streaming heartbeats causing Cloudflare 524"
    detection: "Layer 3 (vector journald shipper -> Better Stack inngest_step_524 alert matching 'invalid status code: 524' and dropped-stream needles)"
    alert_route: "Better Stack soleur-inngest-step-524-prd alert (apps/web-platform/infra/betterstack-logs-alerts.tf)"
logs:
  where: "pino JSON -> Docker stdout/journald -> Vector (app_container_warn_filter keeps WARN/ERROR level >= 40) -> Better Stack; inngest-server.service journald -> Vector -> Better Stack"
  retention: "Better Stack standard log retention + Sentry 90-day issue/event retention"
discoverability_test:
  command: bash apps/web-platform/scripts/exec-placement-probe.sh
  expected_output: "exec-forward-identity:ok"
```

## Guard Contract

### Guard 1 — Internal forward-hop identity-encoding & single-decode integrity

**Property.** Every forwarded pinned Inngest step POST leaves `web-2` and enters `web-1` with `accept-encoding: identity`, and every `forwardStepCall` response delivers uncompressed bytes with no `content-encoding` header while failing closed (`PlacementForwardError`) on unsupported or stacked encodings.

**Assembly.** All forwarded step POSTs pass through exactly three structural chokepoints: outbound header construction in `apps/web-platform/server/inngest/exec-forward-client.ts › buildForwardHeaders()`, private-TLS ingress admission in `apps/web-platform/server/inngest-exec-receiver.ts › startInngestExecReceiver()`, and upstream response framing in `apps/web-platform/server/inngest/exec-forward-client.ts › forwardStepCall()`. Guard 3 in `exec-placement-forward.test.ts` (end-to-end + direct builder assertion) plus raw-upstream transport tests in `exec-forward-transport.test.ts` bind all three chokepoints over real synthesized-TLS sockets, and `exec-placement-probe.sh` asserts the header invariant locally.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `accept-encoding: identity` override in `buildForwardHeaders` so inbound `accept-encoding: gzip, br` is copied verbatim (tested directly on `buildForwardHeaders` in Guard 3 and against a raw `createHttpsServer` in `exec-forward-transport.test.ts` so `inngest-exec-receiver.ts` cannot mask it) | RED |
| 2 | Skip `content-encoding` stripping or stream decompression in `forwardStepCall` so compressed bytes pass through raw | RED |
| 3 | Return raw bytes instead of rejecting with `PlacementForwardError` when upstream sends an unsupported (`zstd`/`bogus`) or stacked (`gzip, gzip`) `Content-Encoding` header | RED |
| 4 | Bypass Guard 3 header-set check by dropping `inboundHeaders` verification or leaving `receivedEndToEnd` unchecked (own-dispatch vacuity check: dropping a second non-exempt header in `buildForwardHeaders` MUST also fail RED) | RED |
| 5 | Send a second non-identity encoding token after a valid first token (`Content-Encoding: gzip, br`) when a naive parser only inspects the first token | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "In `buildForwardHeaders(req)` (`apps/web-platform/server/inngest/exec-forward-client.ts`): strip inbound `accept-encoding` and set `\"accept-encoding\": \"identity\"` so the internal `web-2 -> web-1:8445` hop always transfers uncompressed bytes (also preserving unbuffered 3s streaming heartbeats per ADR-243)." | Proposed Solution §1 / Phase 2 / `apps/web-platform/server/inngest/exec-forward-client.ts` | mapped |
| 2 | "Defense-in-depth on the upstream response path in `forwardStepCall`: strip `content-encoding` and `content-length` and transparently stream-decompress (`zlib.createGunzip` / `createInflate` / `createBrotliDecompress`) if an upstream response still arrives compressed (e.g., during rolling deploys or unexpected middleware compression), failing closed via `PlacementForwardError` on unsupported encodings." | Proposed Solution §3 / Phase 2 / `apps/web-platform/server/inngest/exec-forward-client.ts` | mapped |
| 3 | "Add unit + transport regression tests in `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts` (including a gzip-capable upstream server asserting identity request header AND single-decode integrity)." | Proposed Solution §4 / Phase 1 / `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/inngest/exec-forward-client.ts` | asks 1–2 (`buildForwardHeaders` identity override + `forwardStepCall` defense-in-depth decompression and fail-closed `PlacementForwardError`) | asked |
| `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts` | ask 3 ("Add unit + transport regression tests in `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts` (including a gzip-capable upstream server asserting identity request header AND single-decode integrity).") | asked |
| `apps/web-platform/test/server/inngest/exec-placement-forward.test.ts` | — | inferred — justification: Guard 3 (`exec-placement-forward.test.ts:648-674`) asserts exact `receivedEndToEnd === inboundEndToEnd ∪ {EXEC_FORWARD_HEADER}` and breaks deterministically when `buildForwardHeaders` adds `"accept-encoding": "identity"`; updating Guard 3 with a per-side `gzip, br` → `identity` control plus direct builder assertion keeps the contract green and unmasked. |
| `apps/web-platform/server/inngest-exec-receiver.ts` | — | inferred — justification: `ci-deploy.sh` updates `web-1` before `fan_out_to_peers` updates `web-2` (CPO + SpecFlow rollout risk); 1-line `req.headers["accept-encoding"] = "identity"` on `:8445` eliminates the rolling-deploy double-gzip window while old `web-2` is still running. |
| `apps/web-platform/scripts/exec-placement-probe.sh` | — | inferred — justification: `hr-observability-as-plan-quality-gate` requires a fast (<15 s), no-SSH, allowlisted-verb `discoverability_test.command` with a whitespace-free literal `expected_output`; extending the existing probe (~14 LOC) satisfies preflight Check 10 without inventing a new script. |
| `knowledge-base/engineering/operations/post-mortems/2026-12-15-inngest-exec-forward-double-gzip-postmortem.md` | — | inferred — justification: `constitution.md` Incident-PIR Gate (`soleur:ship` Phase 5.5) mandates a post-incident report before merging a fix for a confirmed live production outage (32 `soleur-inngest` errors + failed crons on 2026-12-15). |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 6 | Estimated changed lines: 413
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (`exec-forward-client.ts › buildForwardHeaders()`):** Any inbound `accept-encoding` header (any case, single or comma-separated such as `gzip`, `gzip, br`, `deflate`) is stripped, and the returned header map always sets `"accept-encoding": "identity"` alongside `x-soleur-exec-forward: "1"` while preserving all other end-to-end headers verbatim.
- [ ] **AC2 (`inngest-exec-receiver.ts › startInngestExecReceiver()`):** Admitted forwarded step calls on `:8445` set `req.headers["accept-encoding"] = "identity"` before `params.httpServer.emit("request", req, res)`, preventing `web-1` from compressing forwarded responses even when an older `web-2` peer sends `accept-encoding: gzip`.
- [ ] **AC3 (`exec-forward-client.ts › forwardStepCall()`):** When an upstream response has no `Content-Encoding` or only `identity` (case-insensitive, trimmed), `forwardStepCall` strips `content-encoding`, preserves accurate `content-length`, and streams the body untouched.
- [ ] **AC4 (`exec-forward-client.ts › forwardStepCall()`):** When an upstream response carries a single supported non-identity encoding (`gzip`, `x-gzip`, `deflate`, or `br`, case-insensitive, optionally paired with `identity`), `forwardStepCall` strips both `content-encoding` and `content-length` and transparently stream-decompresses via `node:stream` `pipeline` (`createGunzip` / `createInflate` / `createBrotliDecompress`) so the first chunk resolves before upstream ends (ADR-243 streaming parity).
- [ ] **AC5 (`exec-forward-client.ts › forwardStepCall()`):** When an upstream response carries an unsupported encoding (e.g., `zstd`, `compress`, `bogus`) or stacked non-identity encodings (`gzip, br`, `gzip, gzip`), `forwardStepCall` validates BEFORE the null-body short-circuit and BEFORE setting `settled = true`, destroys `res`, `bodyStream`, and `upstream`, and rejects with `PlacementForwardError` (never hanging, never passing raw compressed bytes through, never falling back to local execution).
- [ ] **AC6 (`exec-forward-client.ts › forwardStepCall()`):** For null-body responses (`204`, `205`, `304`, or `HEAD` request) carrying identity or supported `Content-Encoding`, `forwardStepCall` drains `res.resume()`, skips decoder creation, and returns `new Response(null, { status, statusText, headers })` without throwing `TypeError` or `Z_BUF_ERROR`.
- [ ] **AC7 (`exec-forward-client.ts › forwardStepCall()`):** Mid-stream decompression errors (corrupt compressed bytes) reject the returned Web `ReadableStream` consumer, destroy `upstream`, and emit `log.error` + `reportSilentFallback(null, { feature: EXEC_PLACEMENT_FEATURE, op: "placement.forward_decompress_failed", message: "inngest exec forward mid-stream decompression failed", extra: { encoding, statusCode, errCode, errMessage } })` without throwing an unhandled `'error'` event; consumer `reader.cancel()` destroys `res` and `upstream` without emitting a false-positive error report (checking `decoder.errored?.code === "ABORT_ERR"` as well as `ERR_STREAM_PREMATURE_CLOSE` / `ABORT_ERR`).

### Non-Functional Requirements

- [ ] **AC8 (ADR-243 & Guard 4 timeout invariant):** `exec-forward-client.ts` retains exactly two `.setTimeout(` calls (`connectTimeoutMs` and `idleTimeoutMs`), zero banned timeout tokens (`AbortSignal`, `headersTimeout`, `requestTimeout`, `keepAliveTimeout`, `timeout:`), and pinned TLS (`ca` + `rejectUnauthorized: true` + `INTERNAL_TLS_MIN_VERSION`).
- [ ] **AC9 (Observability probe):** `bash apps/web-platform/scripts/exec-placement-probe.sh` exits 0 in <15 s and prints both `exec-placement: ok` and `exec-forward-identity:ok` without SSH or credentials.
- [ ] **AC10 (Incident PIR):** `knowledge-base/engineering/operations/post-mortems/2026-12-15-inngest-exec-forward-double-gzip-postmortem.md` is committed via `soleur:incident` before PR-ready.

### Quality Gates

- [ ] **AC11 (Test & build verification):** `cd apps/web-platform && npx vitest run test/server/inngest/exec-forward-transport.test.ts test/server/inngest/exec-placement-forward.test.ts test/server/inngest/exec-placement-decision.test.ts test/server/inngest/execution-placement.test.ts` passes with 0 failures, and `npx next typegen && npm run typecheck && npm run lint && npm run build` exits 0.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) verified the Next.js 16.4.6 `sendResponse` `FORBIDDEN_HEADERS` contract mismatch and issued binding technical rulings T1–T4: (T1) fail-closed with `PlacementForwardError` on stacked (`>1`) non-identity encodings; (T2) support `{gzip, x-gzip, deflate, br}` only (matching Next.js 16.4.6 `compression` outputs, fail-closed on `zstd`/unknown); (T3) strip `content-encoding` always, strip `content-length` only when decompressing; (T4) emit `log.error` + `reportSilentFallback(op="placement.forward_decompress_failed")` on genuine mid-stream decode errors (refined in deepen-plan to pass `null` + dedicated `message` per `#8629` and suppress `decoder.errored?.code === "ABORT_ERR"` on consumer cancel) and ensure consumer cancel destroys `upstream`. Confirmed no ADR amendment is required.

### Product

**Status:** reviewed
**Assessment:** CPO (`soleur:product:cpo`) confirmed `brand_survival_threshold: single-user incident` (matching ADR-243 and #9137 due to `agent-on-spawn-requested` founder BYOK exposure + potential double-billing on retry), issued **CPO Sign-Off: `approved`**, confirmed UI-surface tier is `NONE` (no UI files touched), and flagged two rollout guardrails adopted by this plan: (1) close `web-1`-before-`web-2` rolling-deploy skew via receiver-side `accept-encoding: identity` + post-deploy multi-request `Accept-Encoding: gzip` verification, and (2) satisfy the `constitution.md` Incident-PIR Gate before merge.

### Product/UX Gate

**Tier:** none (no UI surface touched; mechanical UI-surface override did not fire)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit]** Given a `Request` carrying `Accept-Encoding: gzip, br` (or `accept-encoding: deflate`, or no `accept-encoding`), when `buildForwardHeaders(req)` runs, then `out["accept-encoding"]` is `"identity"`, no duplicate casing key exists, `out[EXEC_FORWARD_HEADER]` is `"1"`, and all other end-to-end headers are preserved verbatim.
- **[unit]** Given raw `Content-Encoding` header values (`undefined`, `""`, `"identity"`, `"IDENTITY, identity"`, `"gzip"`, `"GZIP"`, `"x-gzip"`, `"gzip, identity"`, `"deflate"`, `"br"`, `"zstd"`, `"compress"`, `"gzip, gzip"`, `"gzip, br"`, `["gzip", "br"]`), when `resolveUpstreamEncoding` runs, then each resolves to the exact expected discriminated union variant (`identity` / `decompress` / `unsupported`).
- **[integration]** Given a real TLS gzip-capable raw `createHttpsServer` upstream that compresses when `req.headers["accept-encoding"]` contains `gzip` and sends uncompressed JSON when `accept-encoding === "identity"`, when `forwardStepCall` forwards a POST whose inbound request carries `Accept-Encoding: gzip`, then the upstream observes `req.headers["accept-encoding"] === "identity"`, returns uncompressed JSON, and `forwardStepCall` resolves a `201` `Response` with valid JSON and no `content-encoding` header.
- **[integration]** Given a real TLS upstream server that ignores `accept-encoding: identity` and responds with `Content-Encoding: gzip` (and a compressed `Content-Length`) streaming two `Z_SYNC_FLUSH`-flushed chunks separated by a 100 ms delay, when `forwardStepCall` runs, then `res.headers.get("content-encoding")` is `null`, `res.headers.get("content-length")` is `null`, the first decompressed chunk resolves BEFORE the upstream finishes, and the concatenated body equals the exact uncompressed JSON.
- **[integration]** Given real TLS upstream servers returning `Content-Encoding: x-gzip`, `Content-Encoding: deflate`, `Content-Encoding: br` (including flushed streaming `br`), and `Content-Encoding: GZIP, identity`, when `forwardStepCall` runs on each, then every response decodes to exact uncompressed bytes with `content-encoding` and `content-length` stripped.
- **[integration]** Given `startInngestExecReceiver` receiving a marked POST with `accept-encoding: gzip` (simulating an unpatched `web-2` during `web-1`-first rolling deploy), when the request is re-emitted onto `httpServer`, then the inner app observes `req.headers["accept-encoding"] === "identity"`.

### Regression Tests

- **[integration]** Given Guard 3 in `exec-placement-forward.test.ts` with `inboundHeaders` carrying `"accept-encoding": "gzip, br"`, when forwarded through `forwardStepCall` + `startInngestExecReceiver`, then `got.headers["accept-encoding"] === "identity"` while every other end-to-end header matches `inboundHeaders` verbatim and the response still streams chunk-1 before chunk-2; AND Guard 3's direct `buildForwardHeaders` test independently asserts `out["accept-encoding"] === "identity"` for inbound `"gzip, br"` (unmasked by receiver).
- **[integration]** Given a gzip-compressed response forwarded through `forwardStepCall` and then wrapped by a second simulated outer gzip compressor (mirroring Next.js `sendResponse` + `compression`), when a client sends `Accept-Encoding: gzip` and performs exactly ONE gunzip pass, then the output is valid JSON (never `0x1f 0x8b` double-gzip bytes).

### Edge Cases

- **[integration]** Given an upstream returning `Content-Encoding: identity` with a valid `Content-Length`, when `forwardStepCall` runs, then `content-encoding` is stripped, `content-length` is preserved, and the body passes through uncompressed.
- **[integration]** Given an upstream returning unsupported (`Content-Encoding: zstd`, `Content-Encoding: compress`, `Content-Encoding: bogus`) or stacked (`Content-Encoding: gzip, gzip`, `Content-Encoding: gzip, br`) encodings — including on a `204` response — when `forwardStepCall` runs, then the promise rejects with `PlacementForwardError` (never hangs, never returns raw compressed bytes) and the upstream request is destroyed.
- **[integration]** Given an upstream returning status `204` or `304` (or a `HEAD` request) with supported `Content-Encoding: gzip`, when `forwardStepCall` runs, then it resolves with `res.body === null`, `content-encoding` and `content-length` stripped, and the expected status without throwing `TypeError` or `Z_BUF_ERROR`.
- **[integration]** Given an upstream sending `Content-Encoding: gzip` followed by corrupt non-gzip bytes mid-stream, when the caller reads `res.body`, then the reader rejects with a zlib error (no uncaught exception), `upstream` is destroyed, and `reportSilentFallback` is called with `(null, expect.objectContaining({ feature: "inngest-exec-placement", op: "placement.forward_decompress_failed" }))`.
- **[integration]** Given an upstream streaming a compressed response, when the consumer calls `reader.cancel()`, then the upstream socket closes cleanly and `reportSilentFallback` is NOT called (proving the `decoder.errored?.code === "ABORT_ERR"` filter suppresses `ECONNRESET`).

### Integration Verification (for `soleur:qa`)

- **Local transport & guard suites:** `cd apps/web-platform && npx vitest run test/server/inngest/exec-forward-transport.test.ts test/server/inngest/exec-placement-forward.test.ts test/server/inngest/exec-placement-decision.test.ts test/server/inngest/execution-placement.test.ts`
- **Local discoverability probe:** `bash apps/web-platform/scripts/exec-placement-probe.sh` expects `exec-placement: ok` and `exec-forward-identity:ok`
- **Post-deploy live probe (postmerge):** send 6 requests to `https://app.soleur.ai/api/inngest?fnId=soleur-runtime-cron-content-generator` with `Accept-Encoding: gzip` and dummy `x-inngest-signature: t=1&s=0`, verifying 6/6 responses decode to valid JSON (`{"status":401,...}`) in a single gunzip pass (0 double-gzip `1f8b` payloads).

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Set `compress: false` in `apps/web-platform/next.config.ts` | Disables HTTP compression globally for all public web-platform pages and API routes; wrong blast radius for an internal single-hop proxy bug. |
| Only fix `buildForwardHeaders` (omit response decompression) | Leaves a gap if any intermediate layer or unexpected upstream configuration ever returns compressed bytes (which Next.js `sendResponse` would silently double-encode because it strips `Content-Encoding`). |
| Only fix `forwardStepCall` decompression (leave `accept-encoding: gzip` forwarded) | Wastes CPU gzipping → gunzipping → re-gzipping over the private LAN and allows `web-1`'s `compression` middleware to buffer ADR-243 3-second streaming heartbeats inside zlib. |
| Use `node:stream` `compose(res, decoder)` instead of `pipeline` | Empirically verified on Node v26.15.0 to deadlock indefinitely on 0-byte compressed bodies. |

## Dependencies & Risks

- **Rolling deploy verification:** `ci-deploy.sh` updates `web-1` before `fan_out_to_peers` updates `web-2`. The 1-line receiver hardening in `inngest-exec-receiver.ts` mitigates double-gzip as soon as `web-1` rolls, and post-deploy verification must still confirm `web-2` peer-deploy completion plus 6/6 single-decode responses on `app.soleur.ai`.
- **In-flight transition retries:** Any `agent-on-spawn-requested` step already double-gzipped before deploy may retry after deploy; monitor `SOLEUR_CLAUDE_COST` `attempt > 0` markers in Better Stack post-deploy.
- **Sharp Edges note:** Any edit to `## User-Brand Impact`, `## Observability`, `## Guard Contract`, or `## Scope Check` must preserve non-placeholder concrete values, whitespace-free `expected_output` literals, and exact verbatim ask quotes to pass `deepen-plan` and `preflight` checks.

## References

- Issue: #14207 (Ref #13980, Ref #9137)
- Draft PR: #14208
- Architecture: [ADR-243](../../../engineering/architecture/decisions/ADR-243-inngest-steps-cross-the-cloudflare-proxy-and-must-stream.md), [ADR-033](../../../engineering/architecture/decisions/ADR-033-inngest-cron-functions-invoke-claude-code-via-child-process-spawn.md)
- Implementation targets: `apps/web-platform/server/inngest/exec-forward-client.ts`, `apps/web-platform/server/inngest-exec-receiver.ts`, `apps/web-platform/test/server/inngest/exec-forward-transport.test.ts`, `apps/web-platform/test/server/inngest/exec-placement-forward.test.ts`, `apps/web-platform/scripts/exec-placement-probe.sh`
- Next.js 16.4.6 runtime source: `apps/web-platform/node_modules/next/dist/server/send-response.js` (`FORBIDDEN_HEADERS`), `apps/web-platform/node_modules/next/dist/server/lib/router-server.js` (`compression()`), `apps/web-platform/node_modules/next/dist/compiled/compression/index.js`
