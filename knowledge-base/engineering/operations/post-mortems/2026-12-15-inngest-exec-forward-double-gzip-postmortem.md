---
title: "Post-Incident Report: Inngest exec-forward double-gzip breaking host-affine crons"
date: 2026-12-15
severity: p1-high
brand_survival_threshold: single-user incident
status: resolved
issue: 14207
pr: 14208
owner: engineering
---

# Incident Overview

**Slug:** `inngest-exec-forward-double-gzip`
**Date:** 2026-12-15
**Source PR:** #14208 · **Work target:** #14207 (Ref #13980, Ref #9137)

## Status

Resolved in PR #14208 (`Closes #14207`). Fixed at three layers (`buildForwardHeaders` identity negotiation, `inngest-exec-receiver` `:8445` identity rewrite closing rolling-deploy skew, and defense-in-depth streaming decompression with fail-closed `PlacementForwardError` in `forwardStepCall`). Live production verification runs at postmerge (6/6 single-decode `Accept-Encoding: gzip` requests on `https://app.soleur.ai/api/inngest`).

## Symptom

On 2026-12-15 starting at `09:04:45Z`, `soleur-inngest` logged 32 `ERROR` rows in Better Stack:

```
error parsing SDK response stream: error reading response body to check for status code: invalid character '\x1f' looking for beginning of value
```

The `\x1f` byte is the gzip magic header (`0x1f 0x8b`). `cron-content-generator` (Tuesday `10:00Z` Segment B article run, Ref #13980) produced no PR, no audit issue, and no `public.routine_runs` row; `cron-git-data-erasure-redrive` (`08:45Z`) and `cron-agent-spawn-stale-settle` (`08:00Z`) also reported Sentry cron failures.

## Incident Timeline

| When (UTC) | What |
|---|---|
| 2026-12-15 03:55 | `web-platform` `v0.453.0` deployed (`49457099717`). |
| 2026-12-15 04:00 | `cron-daily-triage` (`run_id 01M9VXPWMJAQ2N1D00M301TA5P`) started and logged `WEB-PLATFORM-9V` (`04:02:39Z`) without writing a terminal `routine_runs` row. |
| 2026-12-15 08:00–08:45 | Sentry recorded cron failures for `scheduled-agent-spawn-stale-settle` (`08:00Z`) and `scheduled-git-data-erasure-redrive` (`08:45Z`). |
| 2026-12-15 09:04:45 | First `soleur-inngest` `error parsing SDK response stream: invalid character '\x1f'` error recorded in Better Stack (`17` errors in `09:00` hour, `13` in `10:00` hour, `2` in `10:15` bucket). |
| 2026-12-15 10:00:00 | `cron-content-generator` scheduled tick fired; step POSTs steered by Cloudflare LB to `web-2` returned double-gzipped `HTTP/2 201` responses and failed SDK stream parsing. |
| 2026-12-15 10:10–10:23 | Operator-requested inspection of the `10:00Z` Segment B article run pulled prod Supabase (`routine_runs`, `routine_run_progress`), Sentry, and Better Stack Logs (no SSH). Direct 6-request `curl` probe against `https://app.soleur.ai/api/inngest?fnId=soleur-runtime-cron-content-generator` reproduced 5/6 double-gzipped `HTTP/2 201` responses (`183 B -> gunzip#1 -> 157 B (1f8b...) -> gunzip#2 -> 171 B JSON`). |
| 2026-12-15 10:25–10:50 | Filed #14207, opened PR #14208, completed CTO/CPO plan + deepen-plan, implemented three-layer fix with 183 passing Vitest tests + `exec-placement-probe.sh` (`exec-forward-identity:ok`). |

## Participants and Systems Involved

`apps/web-platform/server/inngest/exec-forward-client.ts` (`buildForwardHeaders`, `forwardStepCall`), `apps/web-platform/server/inngest-exec-receiver.ts` (`startInngestExecReceiver` on `:8445`), Next.js `16.4.6` (`send-response.js` `FORBIDDEN_HEADERS` + `compression()` middleware), Cloudflare Load Balancer (`web-1` / `web-2`), `soleur-inngest`, Better Stack Logs, Sentry (`jikigai-eu/web-platform`).

## Detection (+ MTTD)

**MTTD:** ~1 h 15 min from first `09:04:45Z` `soleur-inngest` parse error to `10:23Z` root-cause confirmation during the scheduled post-`10:00Z` Segment B content-generator inspection. Diagnosed entirely via no-SSH primary probes (`scripts/betterstack-query.sh`, Sentry API, prod Supabase `DATABASE_URL_POOLER` read-only queries, and live `curl` header/body inspection).

## GDPR Art. 33 / Art. 34 Assessment

**No personal-data breach occurred.** Affected responses carried internal Inngest step envelopes over TLS 1.3 (`web-2 -> web-1:8445`) and returned malformed double-compressed payloads to `soleur-inngest` (availability/integrity defect only; zero unauthorized disclosure, zero customer data exposure, zero statutory 72-hour notification trigger). Fixing this defect restores `cron-git-data-erasure-redrive` (Art. 17 erasure redrive).

## Root Cause(s) — 5-Whys

1. **Why did `host-affine` Inngest crons fail with `invalid character '\x1f'`?** `soleur-inngest` received a double-gzipped `HTTP/2 201` body under a single `Content-Encoding: gzip` header, so one gunzip pass yielded raw inner gzip magic bytes (`0x1f 0x8b`).
2. **Why was the response gzipped twice?** Both `web-1` and `web-2` run Next.js `16.4.6` with `compress: true` (default). `web-1` gzipped the response on `:8445`, and `web-2` gzipped the forwarded `Response` stream a second time.
3. **Why did `web-1` compress an internal private-net hop?** `exec-forward-client.ts › buildForwardHeaders()` copied all non-hop-by-hop request headers verbatim, forwarding the inbound `Accept-Encoding: gzip` header to `web-1:8445`.
4. **Why did `web-2` compress an already-gzipped `Response`?** Next.js `sendResponse` (`node_modules/next/dist/server/send-response.js`) unconditionally strips `content-encoding`, `content-length`, and `transfer-encoding` (`FORBIDDEN_HEADERS`) because it assumes Web `Response` bodies are already decoded (like `fetch`). Passing a raw `https.request` `IncomingMessage` with gzipped bytes violated that contract.
5. **Why did existing transport tests miss this?** `exec-forward-transport.test.ts` and Guard 3 in `exec-placement-forward.test.ts` used raw Node `http`/`https` fixtures that never compressed responses on `Accept-Encoding: gzip` and never simulated Next.js `sendResponse` + outer `compression()`.

## Resolution

1. **`exec-forward-client.ts › buildForwardHeaders()`:** strip inbound `accept-encoding` and always set `"accept-encoding": "identity"` on the internal `web-2 -> web-1:8445` hop.
2. **`inngest-exec-receiver.ts › startInngestExecReceiver()`:** force `req.headers["accept-encoding"] = "identity"` on admitted `:8445` calls before `httpServer.emit("request", req, res)` to close the `web-1`-before-`web-2` rolling-deploy skew window.
3. **`exec-forward-client.ts › forwardStepCall()`:** add defense-in-depth `resolveUpstreamEncoding` + streaming decompression (`node:stream` `pipeline` with `Z_SYNC_FLUSH` / `BROTLI_OPERATION_FLUSH` for single-layer `{gzip, x-gzip, deflate, br}`), always strip `content-encoding`, strip `content-length` when decompressing, handle null-body statuses (`204`/`205`/`304`/`HEAD`), fail closed (`PlacementForwardError`) on stacked/unknown encodings, and mirror genuine mid-stream decode failures via `#8629`-safe `reportSilentFallback(null, { feature: "inngest-exec-placement", op: "placement.forward_decompress_failed", ... })` while suppressing consumer cancellations.
4. **Guards & probe:** updated Guard 3 (`exec-placement-forward.test.ts`) with a per-side `gzip, br` -> `identity` control and direct builder check, added 9 transport regression tests in `exec-forward-transport.test.ts`, and extended `apps/web-platform/scripts/exec-placement-probe.sh` (`exec-forward-identity:ok`).

## Lessons Learned

1. **Next.js Route Handler `Response` objects must carry decoded bytes:** `sendResponse` strips `Content-Encoding` unconditionally; any `node:http`/`node:https` stream proxied into `new Response(...)` MUST negotiate `accept-encoding: identity` upstream and decode any compressed upstream response before returning it.
2. **`stream.compose` deadlocks on 0-byte compressed streams in local Node 26 (prod runs Node 24 LTS); `stream.pipeline` + `consumerCancelled` handles every lifecycle cleanly:** tracking explicit consumer cancellation inside the Web `ReadableStream` `cancel(reason)` callback prevents custom cancel reasons from firing false-positive Sentry decode errors, and sharing an idempotent error reporter across `pipeline` and `webBody.pull()` captures readable-side `Z_BUF_ERROR` on truncated compressed streams.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #14207 | Ship PR #14208, verify 6/6 single-decode responses on live `app.soleur.ai`, and verify `cron-content-generator` Segment B article PR against Guard 1 (Ref #13980) | In progress (PR #14208) |
