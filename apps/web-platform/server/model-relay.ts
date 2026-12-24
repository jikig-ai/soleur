// In production every Agent SDK session started by this server reaches the model API through this relay: a listener on 127.0.0.1 that
// forwards the two model endpoints to one fixed host and refuses every other path. The CLI is pointed at it with ANTHROPIC_BASE_URL.
//
// It adds nothing and keeps nothing: the caller's credential passes through in its own headers, and no header or body is logged or
// attached to a Sentry event. In production there is no direct mode for model calls: a session is refused while the relay is down
// (AgentSessionsPausedError), like a session without the sandbox shim. Elsewhere a session without a relay connects directly.
import { createServer, request as httpRequest, type IncomingHttpHeaders, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { Agent as HttpsAgent, request as httpsRequest } from "node:https";
import type { AddressInfo } from "node:net";
import * as Sentry from "@sentry/nextjs";

import { AgentSessionsPausedError, SHIM_NOT_ENFORCED_OP } from "./agent-shim-enforcement";
import { createChildLogger } from "./logger";
import { mirrorWarnWithDebounce, mirrorWithDebounce, reportSilentFallback, type SilentFallbackOptions } from "./observability";

const log = createChildLogger("model-relay");

export const MODEL_RELAY_UPSTREAM = "https://api.anthropic.com";
export const MODEL_RELAY_PATHS: ReadonlySet<string> = new Set(["/v1/messages", "/v1/messages/count_tokens"]);

/** Same op as the shim refusal, so the alert rule `shim-not-enforced` pages for this one too; `check` tells them apart. */
const RELAY_DOWN: SilentFallbackOptions = {
  feature: "agent-sandbox",
  op: SHIM_NOT_ENFORCED_OP,
  tags: { check: "model_relay" },
  message: "agent-sandbox: the model relay is not running (model_relay)",
};

/** Per-connection headers (RFC 9110 7.6.1), which must not be forwarded, plus `host`, which names the relay. */
const HOP_BY_HOP: ReadonlySet<string> = new Set([
  "connection", "host", "keep-alive", "proxy-authenticate", "proxy-authorization", "proxy-connection", "te", "trailer",
  "transfer-encoding", "upgrade",
]);

// Next bundles route handlers apart from the custom server, so one module can be loaded twice in the process. The running relay is
// kept on globalThis, or a session started from a route would not see it.
const STATE_KEY = Symbol.for("soleur.model-relay");
type State = { server: Server; listening: Promise<void> };
const store = globalThis as unknown as Record<symbol, State | undefined>;

function forwardable(headers: IncomingHttpHeaders): IncomingHttpHeaders {
  const named = new Set((headers.connection ?? "").split(",").map((h) => h.trim().toLowerCase()));
  return Object.fromEntries(Object.entries(headers).filter(([name]) => !HOP_BY_HOP.has(name) && !named.has(name)));
}

function refuse(res: ServerResponse, status: number, type: string, message: string): void {
  const body = JSON.stringify({ type: "error", error: { type, message } });
  // The length is stated, so that one left over from a reply Node would not write cannot stand in for it.
  res.writeHead(status, { "content-type": "application/json", "content-length": Buffer.byteLength(body) });
  res.end(body);
}

/** A model call that failed between this relay and the API: a log line each time, and a Sentry warning (which logs once more) at most
 *  every five minutes per kind. No alert: the CLI tries again, or shows the person an error (ADR-354). */
function upstreamFailed(what: string, detail: { code?: string; status?: number }): void {
  const message = `model-relay: ${what}`;
  log.warn(detail, message);
  mirrorWarnWithDebounce(null, { feature: "model-relay", op: "model-relay-upstream", message, extra: detail }, "model-relay", what);
}

/** A reset arrives as an error on the request, an orderly close only as `close` on the reply. */
const CUT_SHORT = "upstream reply cut short";

function relay(upstream: URL, agent: HttpsAgent, req: IncomingMessage, res: ServerResponse): void {
  const target = req.url ?? "";
  // Compared as sent, never normalised: an encoded or dotted spelling of an allowed path is simply not on the list.
  const path = target.split("?", 1)[0];
  if (req.method !== "POST" || !MODEL_RELAY_PATHS.has(path)) {
    log.warn({ method: req.method, path: path.slice(0, 120) }, "model-relay: refused a request that is not a model call");
    req.resume();
    refuse(res, 404, "not_found_error", "Not available through the model relay");
    return;
  }

  const secure = upstream.protocol === "https:";
  // Suppressed, or Sentry adds its trace headers to the request (test/model-relay-sentry.test.ts).
  const out = Sentry.suppressTracing(() =>
    (secure ? httpsRequest : httpRequest)({
      hostname: upstream.hostname,
      port: upstream.port || (secure ? 443 : 80),
      method: "POST",
      path: target,
      headers: { ...forwardable(req.headers), host: upstream.host },
      ...(secure ? { agent } : {}),
    }),
  );
  let status: number | undefined;
  out.on("response", (reply) => {
    status = reply.statusCode;
    // A reply refused here is answered by the close handler below.
    if (status === 101) {
      // Without upgrade headers Node hands a protocol switch over as an ordinary reply, not as an `upgrade` event.
      out.destroy();
      return;
    }
    try {
      res.writeHead(status ?? 502, forwardable(reply.headers));
    } catch {
      // A status or header Node will not write. Thrown out of this handler it would end the server process.
      out.destroy();
      return;
    }
    res.flushHeaders();
    reply.on("error", () => {}); // `close` follows
    // A reply cut short must break the client's stream too: ending it cleanly would pass a partial answer off as a whole one.
    reply.on("close", () => {
      if (reply.complete || res.destroyed) return;
      upstreamFailed(CUT_SHORT, { status });
      res.destroy();
    });
    reply.pipe(res);
  });
  out.on("upgrade", (reply, socket) => {
    status = reply.statusCode;
    socket.destroy(); // a protocol switch is no answer to a model call
  });
  out.on("close", () => {
    // Closed with the upload unfinished: read the rest, or the client's connection stays stuck behind it.
    req.unpipe(out);
    req.resume();
    // Closed without an error or a reply passed on: the reply was refused above.
    if (!res.headersSent && !res.destroyed) {
      upstreamFailed("refused an invalid upstream reply", { status });
      refuse(res, 502, "api_error", "The model API sent an invalid reply");
    }
  });
  out.on("error", (err) => {
    if (res.destroyed) return; // the client left first; this is our own abort
    upstreamFailed(res.headersSent ? CUT_SHORT : "upstream request failed", { code: (err as NodeJS.ErrnoException).code, status });
    if (res.headersSent) res.destroy();
    else refuse(res, 502, "api_error", "The model API could not be reached");
  });
  res.on("close", () => {
    // The second half: the upstream answered early, with the upload unfinished.
    if (!res.writableFinished || !out.writableFinished) out.destroy();
  });
  req.on("error", () => out.destroy());
  req.pipe(out);
}

/** Starts the relay on a free loopback port. Called again, it returns the first start's result. `upstream` is for tests. */
export function startModelRelay(opts: { upstream?: string } = {}): Promise<void> {
  const running = store[STATE_KEY];
  if (running) return running.listening;
  const upstream = new URL(opts.upstream ?? MODEL_RELAY_UPSTREAM);
  const agent = new HttpsAgent({ keepAlive: true });
  const server = createServer((req, res) => {
    // Sentry keeps the headers of the request being handled, and its body once it has been read, to attach them to any event
    // captured meanwhile.
    const scope = Sentry.getIsolationScope();
    const forgetRequest = () => void scope.setSDKProcessingMetadata({ normalizedRequest: undefined });
    forgetRequest();
    req.on("end", forgetRequest);
    relay(upstream, agent, req, res);
  });
  // Long, so that the relay is seldom the side that closes an idle connection the client is about to reuse.
  server.keepAliveTimeout = 120_000;
  const forget = () => {
    agent.destroy();
    if (store[STATE_KEY]?.server === server) store[STATE_KEY] = undefined;
  };
  server.on("close", forget);
  const listening = new Promise<void>((resolve, reject) => {
    server.on("error", (err) => {
      log.error({ code: (err as NodeJS.ErrnoException).code }, "model-relay: listener error");
      if (!server.listening) forget();
      reject(err); // does nothing once the relay listens
    });
    server.listen(0, "127.0.0.1", () => {
      // Once per server start, and at warn: the log shipper drops lower levels.
      log.warn({ port: (server.address() as AddressInfo).port }, "SOLEUR_MODEL_RELAY state=listening");
      resolve();
    });
  });
  store[STATE_KEY] = { server, listening };
  return listening;
}

/** Boot call: whether the relay listens. Never rejects. The server does not wait for it to accept requests: until the relay
 *  listens, and if it cannot, production sessions are refused. */
export async function startModelRelayAtBoot(): Promise<boolean> {
  try {
    await startModelRelay();
    return true;
  } catch (err) {
    reportSilentFallback(null, { ...RELAY_DOWN, extra: { phase: "boot", err: String(err) } });
    return false;
  }
}

/** For tests. In production the relay ends with the server process. */
export async function stopModelRelay(): Promise<void> {
  const state = store[STATE_KEY];
  if (!state) return;
  store[STATE_KEY] = undefined; // at once, so a start during the stop opens a new relay
  await state.listening.catch(() => {});
  if (!state.server.listening) return;
  const closed = new Promise<void>((resolve) => state.server.close(() => resolve()));
  state.server.closeAllConnections();
  await closed;
}

/** Variables that make the CLI connect elsewhere than ANTHROPIC_BASE_URL. The provider switches (`CLAUDE_CODE_USE_BEDROCK` and the
 *  like) go by their prefix, so one that a later CLI adds is covered. The prefix also takes a few settings that are no provider;
 *  this server sets none of them. */
const OTHER_ENDPOINT_ENV = /^(CLAUDE_CODE_USE_.*|ANTHROPIC_UNIX_SOCKET|_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL)$/;

/** The relay's port, or null outside production when none runs (a unit test, a script). Throws in production when it is down. */
export function requireModelRelay(): number | null {
  const server = store[STATE_KEY]?.server;
  if (server?.listening) return (server.address() as AddressInfo).port;
  if (process.env.NODE_ENV !== "production") return null;
  mirrorWithDebounce(
    null,
    { ...RELAY_DOWN, extra: { phase: "refusal" } },
    SHIM_NOT_ENFORCED_OP,
    `${SHIM_NOT_ENFORCED_OP}:model_relay`,
  );
  throw new AgentSessionsPausedError("model_relay");
}

/** Points a session's environment at the relay, replacing any address already there. Without a relay it throws in production and
 *  leaves the environment alone elsewhere. */
export function applyModelRelay(env: Record<string, string | undefined>): void {
  const port = requireModelRelay();
  if (port === null) return;
  for (const name of Object.keys(env)) if (OTHER_ENDPOINT_ENV.test(name)) delete env[name];
  env.ANTHROPIC_BASE_URL = `http://127.0.0.1:${port}`;
  // Off by default for a custom address; without it a long file write streams nothing and can look like a stalled turn.
  env.CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING = "1";
  // How long the CLI waits on a stream that has gone silent. For a custom address it would be 300 s instead of these 180 s.
  env.CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS = "180000";
}
