---
title: "ADR-354 — Agent sessions reach the model API through a loopback relay with a path allowlist"
status: active
date: 2026-12-23
related: [ADR-075, ADR-272]
---

# ADR-354 — Agent sessions reach the model API through a loopback relay with a path allowlist

## Context

The web server starts the Claude CLI for each agent session and for the PDF chapter router. Each of those processes connected to
`api.anthropic.com` itself.

## Decision

- `apps/web-platform/server/model-relay.ts` listens on a free port on `127.0.0.1` inside the server process and forwards
  `POST /v1/messages` and `POST /v1/messages/count_tokens` to `https://api.anthropic.com`. Every other method or path gets a 404
  and is not forwarded.
- `buildAgentQueryOptions` and `pdf-chapter-router.ts` set `ANTHROPIC_BASE_URL` to it, over any value already in the environment.
- The caller's own credential passes through in its headers. The relay holds none, and it logs no header and no body.
  It opts out of Sentry's HTTP instrumentation, which would add headers to the forwarded request and attach the caller's headers and body to events.
- There is no direct mode for model calls. In production a session is refused while the relay is down, with the founder-facing pause text and the
  Sentry op `shim-not-enforced` (tag `check=model_relay`), which already has an alert rule.

## Consequences

- The credential crosses the container's loopback interface in plain HTTP. Sandboxed commands run in their own network namespace
  and cannot reach the listener.
- A reply that cannot be passed on (a protocol switch, or a status or header Node will not write) becomes a 502 `api_error` and one warning
  in the log that names the status only. The CLI retries it, through the relay.
- The relay sets no time limit on a reply, because long model calls are normal. If the API accepts a request and then goes silent, the wait
  ends when the CLI gives up, as it would on a direct connection.
- The relay fails with the server process, which is already the parent of every one of these sessions.
- The CLI drops some first-party behaviour when the address is not the vendor's. Measured on 2.1.321 by comparing the same request
  sent both ways: four beta features are no longer requested (cache diagnosis, prompt-cache scope, mid-conversation system clear,
  thinking-binding controls), as are its request-tracing headers. Fine-grained tool streaming is switched back on by the relay's
  environment, because a long file write would otherwise stream nothing and look like a stalled turn.
- Tests: `model-relay.test.ts` (behaviour and refusal), `model-relay-wiring.test.ts` (both launch paths),
  `model-relay-cli-traffic.test.ts` (the installed CLI's model calls go through the relay, with a control that sees a direct
  connection without it), `model-relay-sentry.test.ts` (nothing added, nothing recorded) and the launch-site census in `sdk-query-sites.test.ts`.
- Scope: agent sessions and the PDF chapter router.
- C4: no new container or external system. The relay is a component of the web server.
