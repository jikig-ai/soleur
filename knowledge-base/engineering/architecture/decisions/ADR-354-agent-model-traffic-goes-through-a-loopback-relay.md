---
title: "ADR-354 — Agent sessions reach the model API through a loopback relay with a path allowlist"
status: active
date: 2026-12-23
related: [ADR-075, ADR-272, ADR-278]
---

# ADR-354 — Agent sessions reach the model API through a loopback relay with a path allowlist

## Context

The web server starts the Claude CLI for each agent session and for the PDF chapter router. Each of those processes connected to
`api.anthropic.com` itself.

## Decision

- `apps/web-platform/server/model-relay.ts` listens on a free port on `127.0.0.1` inside the server process and forwards
  `POST /v1/messages` and `POST /v1/messages/count_tokens` to `https://api.anthropic.com`. Every other method or path gets a 404
  and is not forwarded.
- `buildAgentQueryOptions` and `pdf-chapter-router.ts` set `ANTHROPIC_BASE_URL` to it, over any value already in the environment. They remove
  the variables that select another endpoint (`CLAUDE_CODE_USE_*`, `ANTHROPIC_UNIX_SOCKET`, `_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL`).
- The caller's own credential passes through in its headers. The relay holds none, and it logs no header and no body.
  It opts out of Sentry's HTTP instrumentation, which would add headers to the forwarded request and attach the caller's headers and body to events.
- In production there is no direct mode for model calls: a session is refused while the relay is down, with the founder-facing pause text and the
  Sentry op `shim-not-enforced` (tag `check=model_relay`), which already has an alert rule. Elsewhere (development, tests) a session without a relay connects directly.

## Consequences

- The credential crosses the container's loopback interface in plain HTTP. Sandboxed commands run in their own network namespace
  and cannot reach the listener.
- A reply that cannot be passed on (a protocol switch, or a status Node will not write) and an API that cannot be reached both become a
  502 `api_error`. A reply cut in the middle breaks the client's stream. Each is logged with the status or error code only, and
  Sentry gets a warning (op `model-relay-upstream`) at most every five minutes per kind. There is no alert rule: the CLI retries a 502 and a
  stream cut before any output, and a reply cut later stays as a partial answer, followed by an error message that says so (read in the code
  of 2.1.321, not run). An error status from the API is passed on and not logged.
- The relay sets no time limit on a reply, because long model calls are normal. If the API goes silent, the wait ends when the CLI gives up
  or the session's own limits end the turn. The CLI's limits depend on the address. Measured on 2.1.321 and 2.1.354 against a silent local
  server: a stream that stops is dropped after 300 s at a custom address, where its code has 180 s for the vendor's. The relay's environment
  sets `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000`, and that variable was measured to work. The wait for a first byte was 360 s on 2.1.321 and
  304 s on 2.1.354. Neither that variable nor `CLAUDE_STREAM_FIRST_BYTE_TIMEOUT_MS` shortens it; `API_TIMEOUT_MS` does, but would also cut long calls that do not stream.
- The relay fails with the server process, which is already the parent of every one of these sessions.
- The CLI drops some first-party behaviour when the address is not the vendor's. Measured on 2.1.321 by comparing the same request
  sent both ways: four beta features are no longer requested (cache diagnosis, prompt-cache scope, mid-conversation system clear,
  thinking-binding controls), as are its request-tracing headers. Fine-grained tool streaming is switched back on by the relay's
  environment, because a long file write would otherwise stream nothing and look like a stalled turn. This list covers what the requests
  contain. Cost was not compared, nor was behaviour that shows only in a long conversation.
- Tests: `model-relay.test.ts` (behaviour and refusal), `model-relay-upstream.test.ts` (the production host, over verified HTTPS), `model-relay-wiring.test.ts` (both launch paths),
  `model-relay-cli-traffic.test.ts` (the installed CLI's model calls go through the relay, with a control that sees a direct
  connection without it), `model-relay-sentry.test.ts` (nothing added, nothing recorded) and the launch-site census in `sdk-query-sites.test.ts`.
- Scope: agent sessions and the PDF chapter router.
- C4: no new container or external system. The relay is a component of the web server.
