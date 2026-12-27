---
title: "A Node HTTP relay can end in many ways, and each way needs its own answer"
date: 2026-12-24
category: integration-issues
module: apps/web-platform/server/model-relay.ts
tags: [node-http, streaming, relay, sentry, claude-cli, test-design]
related: [ADR-354, ADR-272]
---

# Learning: a Node HTTP relay can end in many ways, and each way needs its own answer

## Problem

The loopback relay for model calls (ADR-354) is about 100 lines of forwarding code: `createServer`, one `https.request`, two
`pipe()` calls. The first version passed its tests, and every later review round found another way for a request to end that the code
did not answer. None of them shows up when a whole request meets a whole reply.

| What happened | What the first code did |
|---|---|
| The client left during its upload | The upstream request stayed open |
| The upstream answered or closed before the upload was finished | The rest of the upload was never read, so the client's connection stayed stuck |
| The upstream closed without a reply | The client waited |
| The upstream sent a status or header Node will not write | `writeHead` threw inside the event handler, which ends the server process |
| The upstream answered 101 without upgrade headers | Node emits `response`, not `upgrade`, so an `upgrade` handler alone misses it |
| The reply was cut by an orderly close | `reply.pipe(res)` ended the client's reply cleanly: a partial answer that looks whole |
| The reply was cut by a reset | It arrived as an `error` on the request, and was logged as a call that got no answer |

## Solution

1. Give every request one end that always runs. `close` on the outgoing request fires after every outcome, so the leftover upload is
   read there, and an answer is sent there if none was sent yet.
2. Decide "was the reply whole" from `reply.complete`, never from the event that arrived. An orderly close and a reset come through
   different events and mean the same thing to the client: break its stream.
3. Wrap `writeHead` for forwarded values. They come from outside and can throw.
4. Keep the running server on `globalThis` under `Symbol.for(...)`. Next bundles route handlers apart from the custom server, so one
   module can be loaded twice in a process.
5. Look at what the platform adds on both sides of the hop. Sentry's HTTP instrumentation adds trace headers to the outgoing request and keeps the
   incoming request's headers and body for later events.
6. Measure what the client changes when its address changes. The Claude CLI waits 300 s instead of 180 s on a silent stream, and
   stops asking for some beta features, when `ANTHROPIC_BASE_URL` is not the vendor's address.

## Key Insight

For code between two streams, write the test table from the ways each side can stop, not from the features: each side, times before,
during and after its message, times an orderly close, a reset and silence. Add both framings of a reply, sized and chunked. The review
rounds here filled in that table one cell at a time, and each fix changed a neighbouring cell. Writing the table first would have found most
of them in one pass.

The same goes for assertions. A failure row must compare the whole report, because a row that checks only "something was logged" stayed
green while a cut reply was reported under the wrong name.

## Session Errors

1. **A cut reply was logged under two names, depending on how the connection ended.** Recovery: one constant, used from both handlers. **Prevention:** the table above, with the expected log line as a column.
2. **The secrets check did not cover the cut-reply rows, because those rows sent no credential.** Recovery: they send one now. **Prevention:** put the marker credential in the shared request helper, so a new row cannot leave it out.
3. **The suite failed in the production image, first on a read-only mount and then on one row.** Recovery: a writable `node_modules/.vite-temp`, and `NODE_ENV=test`, because the image sets `NODE_ENV=production`. **Prevention:** pass both when running vitest in that image.
4. **The ADR number was taken by another branch during the work (353, now 354).** Recovery: renumbered at the merge from `main`. **Prevention:** already covered by `scripts/check-adr-ordinals.sh`, run after every merge from `main`.
5. **Fixes to the relay kept needing another review round.** Recovery: the last round found only minor points. **Prevention:** the table above; and fix every finding of a round in one commit.

## Related

- [Next.js double-gzips proxied streams](../2026-12-15-nextjs-sendresponse-double-gzips-proxied-streams-and-node-pipeline-z-buf-error.md)

## Tags

category: integration-issues
module: model-relay
