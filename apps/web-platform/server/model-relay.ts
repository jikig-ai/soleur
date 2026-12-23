// Every Agent SDK session started by this server reaches the model API through this relay: a listener on 127.0.0.1 that forwards
// the two model endpoints to one fixed host and refuses every other path. The CLI is pointed at it with ANTHROPIC_BASE_URL.
//
// It adds nothing and keeps nothing: the caller's credential passes through in its own headers, and no header or body is logged.
// There is no direct mode. In production a session is refused while the relay is down (AgentSessionsPausedError), like a session
// without the sandbox shim.
import { createServer, request as httpRequest, type IncomingHttpHeaders, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { Agent as HttpsAgent, request as httpsRequest } from "node:https";
import type { AddressInfo } from "node:net";

import { AgentSessionsPausedError, SHIM_NOT_ENFORCED_OP } from "./agent-shim-enforcement";
import { createChildLogger } from "./logger";
import { mirrorWithDebounce, reportSilentFallback, type SilentFallbackOptions } from "./observability";

const log = createChildLogger("model-relay");

export const MODEL_RELAY_UPSTREAM = "https://api.anthropic.com";
const ALLOWED_PATHS: ReadonlySet<string> = new Set(["/v1/messages", "/v1/messages/count_tokens"]);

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
type State = { server: Server; port: number };
const store = globalThis as unknown as Record<symbol, State | undefined>;

function forwardable(headers: IncomingHttpHeaders): IncomingHttpHeaders {
  const named = new Set((headers.connection ?? "").split(",").map((h) => h.trim().toLowerCase()));
  return Object.fromEntries(Object.entries(headers).filter(([name]) => !HOP_BY_HOP.has(name) && !named.has(name)));
}

function refuse(res: ServerResponse, status: number, type: string, message: string): void {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify({ type: "error", error: { type, message } }));
}

function relay(upstream: URL, agent: HttpsAgent, req: IncomingMessage, res: ServerResponse): void {
  const target = req.url ?? "";
  // Compared as sent, never normalised: an encoded or dotted spelling of an allowed path is simply not on the list.
  const path = target.split("?", 1)[0];
  if (req.method !== "POST" || !ALLOWED_PATHS.has(path)) {
    log.warn({ method: req.method, path: path.slice(0, 120) }, "model-relay: refused a request that is not a model call");
    req.resume();
    refuse(res, 404, "not_found_error", "Not available through the model relay");
    return;
  }

  const secure = upstream.protocol === "https:";
  const out = (secure ? httpsRequest : httpRequest)({
    hostname: upstream.hostname,
    port: upstream.port || (secure ? 443 : 80),
    method: "POST",
    path: target,
    headers: { ...forwardable(req.headers), host: upstream.host },
    ...(secure ? { agent } : {}),
  });
  out.on("response", (reply) => {
    res.writeHead(reply.statusCode ?? 502, forwardable(reply.headers));
    res.flushHeaders();
    reply.on("error", () => res.destroy());
    // A reply cut short must break the client's stream too: ending it cleanly would pass a partial answer off as a whole one.
    reply.on("close", () => {
      if (!reply.complete) res.destroy();
    });
    reply.pipe(res);
  });
  out.on("error", (err) => {
    if (res.destroyed) return; // the client left first; this is our own abort
    log.warn({ code: (err as NodeJS.ErrnoException).code }, "model-relay: upstream request failed");
    if (res.headersSent) res.destroy();
    else refuse(res, 502, "api_error", "The model API could not be reached");
  });
  res.on("close", () => {
    if (!res.writableFinished) out.destroy();
  });
  req.on("error", () => out.destroy());
  req.pipe(out);
}

/** Starts the relay on a free loopback port. A second call while one runs does nothing. `upstream` is for tests. */
export async function startModelRelay(opts: { upstream?: string } = {}): Promise<void> {
  if (store[STATE_KEY]) return;
  const upstream = new URL(opts.upstream ?? MODEL_RELAY_UPSTREAM);
  const agent = new HttpsAgent({ keepAlive: true });
  const server = createServer((req, res) => relay(upstream, agent, req, res));
  // Longer than a client keeps an idle connection, so the relay is not the side that closes one about to be reused.
  server.keepAliveTimeout = 120_000;
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  server.on("error", (err) => log.error({ code: (err as NodeJS.ErrnoException).code }, "model-relay: listener error"));
  server.on("close", () => {
    agent.destroy();
    if (store[STATE_KEY]?.server === server) store[STATE_KEY] = undefined;
  });
  const { port } = server.address() as AddressInfo;
  store[STATE_KEY] = { server, port };
  log.info({ port }, "SOLEUR_MODEL_RELAY state=listening");
}

/** Boot call. Never throws and is not awaited: until the relay listens, and if it cannot, production sessions are refused. */
export function startModelRelayAtBoot(): void {
  void startModelRelay().catch((err) => reportSilentFallback(null, { ...RELAY_DOWN, extra: { err: String(err) } }));
}

export async function stopModelRelay(): Promise<void> {
  const state = store[STATE_KEY];
  if (!state) return;
  state.server.closeAllConnections();
  await new Promise<void>((resolve) => state.server.close(() => resolve()));
}

/** Points a session's environment at the relay, replacing any address already there. Throws in production when it is not running;
 *  outside production a process without a relay (a unit test, a script) keeps its environment. */
export function applyModelRelay(env: Record<string, string | undefined>): void {
  const state = store[STATE_KEY];
  if (state) {
    env.ANTHROPIC_BASE_URL = `http://127.0.0.1:${state.port}`;
    // Off by default for a custom address; without it a long file write streams nothing and can look like a stalled turn.
    env.CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING = "1";
    return;
  }
  if (process.env.NODE_ENV !== "production") return;
  mirrorWithDebounce(null, RELAY_DOWN, SHIM_NOT_ENFORCED_OP, `${SHIM_NOT_ENFORCED_OP}:model_relay`);
  throw new AgentSessionsPausedError("model_relay");
}
