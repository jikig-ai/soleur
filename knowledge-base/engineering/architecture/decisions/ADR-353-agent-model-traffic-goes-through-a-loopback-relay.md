---
title: "ADR-353 — Agent sessions reach the model API through a loopback relay with a path allowlist"
status: active
date: 2026-12-23
related: [ADR-075, ADR-272]
---

# ADR-353 — Agent sessions reach the model API through a loopback relay with a path allowlist

## Context

The web server starts the Claude CLI for each agent session and for the PDF chapter router. Each of those processes connected to
`api.anthropic.com` itself and could use any path there. The platform needs one of them: the model call.

## Decision

- `apps/web-platform/server/model-relay.ts` listens on a free port on `127.0.0.1` inside the server process and forwards
  `POST /v1/messages` and `POST /v1/messages/count_tokens` to `https://api.anthropic.com`. Every other method or path gets a 404
  and is not forwarded.
- `buildAgentQueryOptions` and `pdf-chapter-router.ts` set `ANTHROPIC_BASE_URL` to it, over any value already there.
- The caller's own credential passes through in its headers. The relay holds none, and logs no header and no body.
- There is no direct mode. In production a session is refused while the relay is down, with the founder-facing pause text and the
  Sentry op `shim-not-enforced` (tag `check=model_relay`), which already has an alert rule.

## Consequences

- The credential crosses the container's loopback interface in plain HTTP. Sandboxed commands run in their own network namespace
  and cannot reach the listener.
- The relay fails with the server process, which is already the parent of every one of these sessions.
- The CLI drops some first-party behaviour when the address is not the vendor's. Measured on 2.1.321 by comparing the same request
  sent both ways: four beta features are no longer requested (cache diagnosis, prompt-cache scope, mid-conversation system clear,
  thinking-binding controls), as are its request-tracing headers. Fine-grained tool streaming is switched back on by the relay's
  environment, because a long file write would otherwise stream nothing and look like a stalled turn.
- The scheduled agents (`server/inngest/functions/`) use the company credential and are not covered yet.
- Tests: `model-relay.test.ts` (behaviour and refusal), `model-relay-wiring.test.ts` (both launch paths),
  `model-relay-cli-traffic.test.ts` (the installed CLI connects to nothing but the relay, with a control that sees a direct
  connection without it) and the launch-site census in `sdk-query-sites.test.ts`.
- C4: no new container or external system. The relay is a component of the web server.
