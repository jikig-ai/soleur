/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Hop-Side Anthropic Credential-Swapping
 * Model Broker (`api_key` + `oauth_token`), Synthetic Upstream Anthropic SSE Server,
 * & `soleur-go-runner.ts` / `cost-writer.ts` Usage/Cost Parity Extractor (`S3-1`–`S3-3`).
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 * Zero production imports, zero cross-spike imports, zero real credentials.
 */
import { timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import http, {
  type IncomingHttpHeaders,
  type IncomingMessage,
  type OutgoingHttpHeaders,
  type Server,
  type ServerResponse,
} from "node:http";
import type { AddressInfo } from "node:net";
import path from "node:path";

export type AnthropicAuthScheme = "api_key" | "oauth_token";

export const S3_DEFAULT_MODEL = "claude-sonnet-4-6";

/** Matches `apps/web-platform/server/model-relay.ts:19` (`MODEL_RELAY_PATHS`). */
export const S3_MODEL_RELAY_PATHS: ReadonlySet<string> = new Set([
  "/v1/messages",
  "/v1/messages/count_tokens",
]);

/** Matches `apps/web-platform/server/model-relay.ts:207` (`OTHER_ENDPOINT_ENV`). */
export const S3_OTHER_ENDPOINT_ENV_RE =
  /^(CLAUDE_CODE_USE_.*|ANTHROPIC_UNIX_SOCKET|_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL)$/;

const HOP_BY_HOP: ReadonlySet<string> = new Set([
  "connection",
  "host",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "proxy-connection",
  "te",
  "trailer",
  "transfer-encoding",
  "upgrade",
]);

/**
 * Explicit allowlist of forwardable request headers (`model-broker` -> upstream).
 * Using a static allowlist guarantees `x-api-key`, `authorization`, hop-by-hop headers,
 * and untrusted/prototype-polluting header names never cross the boundary.
 */
const ALLOWED_REQUEST_HEADER_NAMES: readonly string[] = [
  "accept",
  "accept-encoding",
  "anthropic-beta",
  "anthropic-dangerous-direct-browser-access",
  "anthropic-version",
  "content-length",
  "content-type",
  "user-agent",
  "x-app",
  "x-stainless-arch",
  "x-stainless-helper-method",
  "x-stainless-lang",
  "x-stainless-os",
  "x-stainless-package-version",
  "x-stainless-raw-response",
  "x-stainless-read-timeout",
  "x-stainless-retry-count",
  "x-stainless-runtime",
  "x-stainless-runtime-version",
  "x-stainless-timeout",
];

/**
 * Explicit allowlist of forwardable upstream response headers (upstream -> sandbox).
 * Strips `x-api-key`, `authorization`, `set-cookie`, `location`, hop-by-hop headers,
 * and any untrusted header names by construction.
 */
const ALLOWED_RESPONSE_HEADER_NAMES: readonly string[] = [
  "content-encoding",
  "content-type",
  "content-length",
  "cache-control",
  "date",
  "etag",
  "request-id",
  "retry-after",
  "vary",
  "x-request-id",
  "x-should-retry",
  "anthropic-organization-id",
  "anthropic-ratelimit-requests-limit",
  "anthropic-ratelimit-requests-remaining",
  "anthropic-ratelimit-requests-reset",
  "anthropic-ratelimit-tokens-limit",
  "anthropic-ratelimit-tokens-remaining",
  "anthropic-ratelimit-tokens-reset",
];

export interface S3BrokerLogEntry {
  readonly event: string;
  readonly sessionId: string;
  readonly scheme?: AnthropicAuthScheme;
  readonly method?: string;
  readonly path?: string;
  readonly status?: number;
  readonly reason?: string;
}

export interface ModelBrokerSessionConfig {
  readonly sessionId: string;
  readonly authScheme: AnthropicAuthScheme;
  /** Opaque placeholder visible inside the sandbox (never the real credential). */
  readonly placeholderToken: string;
  /** Real synthetic decoy credential held EXCLUSIVELY in host broker memory. */
  readonly realDecoyCredential: string;
  /** Upstream Anthropic stub base URL (e.g., `http://127.0.0.1:<port>`). */
  readonly upstreamBaseUrl: string;
  /** Either a Unix domain socket path (`model.sock`) or omitted to listen on `127.0.0.1:0`. */
  readonly unixSocketPath?: string;
}

export interface ModelBrokerHandle {
  readonly listenTarget: string;
  readonly port: number | null;
  readonly unixSocketPath: string | null;
  readonly getLogs: () => readonly S3BrokerLogEntry[];
  readonly getStats: () => {
    readonly totalRequests: number;
    readonly swappedRequests: number;
    readonly authRejects: number;
    readonly pathRejects: number;
    readonly upgradeRejects: number;
    readonly cutShortEvents: number;
  };
  readonly close: () => Promise<void>;
}

export function constantTimeEquals(a: string, b: string): boolean {
  const bufA = Buffer.from(a, "utf8");
  const bufB = Buffer.from(b, "utf8");
  const maxLen = Math.max(bufA.length, bufB.length, 1);
  const padA = Buffer.alloc(maxLen);
  const padB = Buffer.alloc(maxLen);
  bufA.copy(padA);
  bufB.copy(padB);
  const bytesEqual = timingSafeEqual(padA, padB);
  return bytesEqual && bufA.length === bufB.length;
}

function countRawHeader(rawHeaders: readonly string[], targetLower: string): number {
  let count = 0;
  for (let i = 0; i < rawHeaders.length; i += 2) {
    if (rawHeaders[i]?.toLowerCase() === targetLower) count += 1;
  }
  return count;
}

function filterForwardableRequestHeaders(headers: IncomingHttpHeaders): OutgoingHttpHeaders {
  const connTokens = new Set(
    String(headers.connection ?? "")
      .split(",")
      .map((s) => s.trim().toLowerCase())
      .filter(Boolean),
  );
  const entries: Array<[string, string | string[]]> = [];
  for (const canonicalName of ALLOWED_REQUEST_HEADER_NAMES) {
    if (HOP_BY_HOP.has(canonicalName) || connTokens.has(canonicalName)) continue;
    if (!Object.prototype.hasOwnProperty.call(headers, canonicalName)) continue;
    const v = headers[canonicalName];
    if (v !== undefined) {
      entries.push([canonicalName, v]);
    }
  }
  return Object.fromEntries(entries);
}

function writeForwardableResponseHeaders(
  res: ServerResponse,
  status: number,
  headers: IncomingHttpHeaders,
): void {
  const connTokens = new Set(
    String(headers.connection ?? "")
      .split(",")
      .map((s) => s.trim().toLowerCase())
      .filter(Boolean),
  );
  const applied: string[] = [];
  try {
    for (const canonicalName of ALLOWED_RESPONSE_HEADER_NAMES) {
      if (HOP_BY_HOP.has(canonicalName) || connTokens.has(canonicalName)) continue;
      if (!Object.prototype.hasOwnProperty.call(headers, canonicalName)) continue;
      const v = headers[canonicalName];
      if (v !== undefined) {
        res.setHeader(canonicalName, v);
        applied.push(canonicalName);
      }
    }
    res.writeHead(status);
  } catch (err) {
    if (!res.headersSent) {
      for (const name of applied) {
        res.removeHeader(name);
      }
    }
    throw err;
  }
}

function sendJsonError(res: ServerResponse, status: number, type: string, message: string): void {
  const body = JSON.stringify({ type: "error", error: { type, message } });
  res.writeHead(status, {
    "content-type": "application/json",
    "content-length": Buffer.byteLength(body),
  });
  res.end(body);
}

/**
 * Builds the sandbox environment for Anthropic model access with strict `api_key` XOR `oauth_token`
 * hygiene (`agent-env.ts:138-139`) and `ADR-354` custom-base-URL invariants (`model-relay.ts:212-233`).
 * NEVER accepts or emits the real credential — only the opaque placeholder token.
 */
export function buildS3SandboxModelEnv(opts: {
  readonly baseEnv?: Readonly<Record<string, string | undefined>>;
  readonly localBridgeBaseUrl: string;
  readonly authScheme: AnthropicAuthScheme;
  readonly placeholderToken: string;
}): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(opts.baseEnv ?? {})) {
    if (v === undefined) continue;
    if (S3_OTHER_ENDPOINT_ENV_RE.test(k)) continue;
    if (k === "ANTHROPIC_API_KEY" || k === "CLAUDE_CODE_OAUTH_TOKEN" || k === "ANTHROPIC_AUTH_TOKEN") {
      continue;
    }
    out[k] = v;
  }

  out.ANTHROPIC_BASE_URL = opts.localBridgeBaseUrl;
  out.CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING = "1";
  out.CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS = "180000";

  if (opts.authScheme === "api_key") {
    out.ANTHROPIC_API_KEY = opts.placeholderToken;
  } else {
    out.CLAUDE_CODE_OAUTH_TOKEN = opts.placeholderToken;
  }

  return out;
}

/**
 * Starts the host-side Anthropic credential-swapping broker for a single session.
 * - Authenticates the sandbox by per-session socket identity PLUS constant-time
 *   verification of the scheme-appropriate placeholder header (`x-api-key` or `Authorization: Bearer`).
 * - Strips BOTH inbound auth headers before injecting ONLY the session's real decoy header.
 * - Enforces `S3_MODEL_RELAY_PATHS` (`404`), `101` upgrade refusal (`502`), and `CUT_SHORT`
 *   client socket destruction (`res.destroy()`), matching `apps/web-platform/server/model-relay.ts`.
 * - Emits closed-field structured logs with ZERO secret values and ZERO request/response bodies.
 */
export async function startAnthropicModelBroker(
  cfg: ModelBrokerSessionConfig,
): Promise<ModelBrokerHandle> {
  if (!cfg.placeholderToken || !cfg.realDecoyCredential) {
    throw new Error("model-broker: placeholderToken and realDecoyCredential must be non-empty");
  }
  const upstream = new URL(cfg.upstreamBaseUrl);
  if (upstream.protocol !== "http:") {
    throw new Error(`model-broker: unsupported upstream protocol (expected http:): ${upstream.protocol}`);
  }
  const logs: S3BrokerLogEntry[] = [];
  let totalRequests = 0;
  let swappedRequests = 0;
  let authRejects = 0;
  let pathRejects = 0;
  let upgradeRejects = 0;
  let cutShortEvents = 0;

  const server: Server = http.createServer((req: IncomingMessage, res: ServerResponse) => {
    totalRequests += 1;
    const rawTarget = req.url ?? "";
    const pathname = rawTarget.split("?", 1)[0] ?? "";

    // Unnormalized POST-only allowlist matching model-relay.ts:67-73.
    if (req.method !== "POST" || !S3_MODEL_RELAY_PATHS.has(pathname)) {
      pathRejects += 1;
      logs.push({
        event: "model_broker_path_refused",
        sessionId: cfg.sessionId,
        method: req.method,
        path: pathname.slice(0, 120),
        status: 404,
      });
      req.resume();
      sendJsonError(res, 404, "not_found_error", "Not available through the model broker");
      return;
    }

    // Extract and verify scheme-specific placeholder token in constant time.
    // Also reject duplicate x-api-key or authorization headers via rawHeaders.
    const apiKeyHeaderCount = countRawHeader(req.rawHeaders, "x-api-key");
    const authHeaderCount = countRawHeader(req.rawHeaders, "authorization");
    const rawApiKey = typeof req.headers["x-api-key"] === "string" ? req.headers["x-api-key"] : null;
    const rawAuth = typeof req.headers.authorization === "string" ? req.headers.authorization : null;
    const bearerMatch = rawAuth ? /^Bearer\s+(\S+)$/i.exec(rawAuth) : null;
    const presentedBearer = bearerMatch ? bearerMatch[1] : null;

    let placeholderValid = false;
    if (cfg.authScheme === "api_key") {
      // Strictly require single matching x-api-key placeholder and refuse ANY Authorization header.
      placeholderValid =
        apiKeyHeaderCount === 1 &&
        authHeaderCount === 0 &&
        rawApiKey !== null &&
        rawAuth === null &&
        constantTimeEquals(rawApiKey, cfg.placeholderToken);
    } else {
      // Strictly require single matching Bearer placeholder and refuse ANY x-api-key header.
      placeholderValid =
        authHeaderCount === 1 &&
        apiKeyHeaderCount === 0 &&
        presentedBearer !== null &&
        rawApiKey === null &&
        constantTimeEquals(presentedBearer, cfg.placeholderToken);
    }

    if (!placeholderValid) {
      authRejects += 1;
      logs.push({
        event: "model_broker_auth_refused",
        sessionId: cfg.sessionId,
        scheme: cfg.authScheme,
        path: pathname,
        status: 401,
        reason: "invalid_or_mismatched_placeholder",
      });
      req.resume();
      sendJsonError(res, 401, "authentication_error", "Invalid session credential placeholder");
      return;
    }

    // Build upstream headers: strict allowlist strips x-api-key and authorization, then inject ONLY session decoy.
    const upstreamHeaders: OutgoingHttpHeaders = {
      ...filterForwardableRequestHeaders(req.headers),
      host: upstream.host,
    };
    if (cfg.authScheme === "api_key") {
      upstreamHeaders["x-api-key"] = cfg.realDecoyCredential;
    } else {
      upstreamHeaders.authorization = `Bearer ${cfg.realDecoyCredential}`;
    }
    swappedRequests += 1;

    const out = http.request({
      hostname: upstream.hostname,
      port: upstream.port ? Number(upstream.port) : 80,
      method: "POST",
      path: rawTarget,
      headers: upstreamHeaders,
    });

    let upstreamStatus: number | undefined;

    out.on("response", (reply) => {
      upstreamStatus = reply.statusCode;
      if (upstreamStatus === 101) {
        upgradeRejects += 1;
        logs.push({
          event: "model_broker_upgrade_refused",
          sessionId: cfg.sessionId,
          path: pathname,
          status: 502,
          reason: "status_101_refused",
        });
        out.destroy();
        return;
      }

      try {
        writeForwardableResponseHeaders(res, upstreamStatus ?? 502, reply.headers);
      } catch {
        out.destroy();
        return;
      }
      res.flushHeaders();

      logs.push({
        event: "model_broker_forwarded",
        sessionId: cfg.sessionId,
        scheme: cfg.authScheme,
        path: pathname,
        status: upstreamStatus ?? 502,
      });

      reply.on("error", () => {});
      reply.on("close", () => {
        if (reply.complete || res.destroyed) return;
        cutShortEvents += 1;
        logs.push({
          event: "model_broker_cut_short",
          sessionId: cfg.sessionId,
          path: pathname,
          status: upstreamStatus,
          reason: "upstream_reply_cut_short",
        });
        res.destroy();
      });
      reply.pipe(res);
    });

    out.on("upgrade", (reply, socket) => {
      upstreamStatus = reply.statusCode;
      upgradeRejects += 1;
      socket.destroy();
    });

    out.on("close", () => {
      req.unpipe(out);
      req.resume();
      if (!res.headersSent && !res.destroyed) {
        sendJsonError(res, 502, "api_error", "The model API sent an invalid reply");
      }
    });

    out.on("error", () => {
      if (res.destroyed) return;
      if (res.headersSent) {
        cutShortEvents += 1;
        res.destroy();
      } else {
        sendJsonError(res, 502, "api_error", "The model API could not be reached");
      }
    });

    res.on("close", () => {
      if (!res.writableFinished || !out.writableFinished) out.destroy();
    });

    req.on("error", () => out.destroy());
    req.pipe(out);
  });

  server.keepAliveTimeout = 120_000;

  let port: number | null = null;
  let unixSocketPath: string | null = null;

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    if (cfg.unixSocketPath) {
      const resolvedSock = path.resolve(cfg.unixSocketPath);
      unixSocketPath = resolvedSock;
      fs.mkdirSync(path.dirname(resolvedSock), { recursive: true, mode: 0o700 });
      try {
        fs.unlinkSync(resolvedSock);
      } catch {
        /* absent */
      }
      server.listen(resolvedSock, () => {
        server.off("error", reject);
        server.on("error", () => {});
        try {
          fs.chmodSync(resolvedSock, 0o600);
          resolve();
        } catch (err) {
          server.close();
          reject(err);
        }
      });
    } else {
      server.listen(0, "127.0.0.1", () => {
        server.off("error", reject);
        server.on("error", () => {});
        port = (server.address() as AddressInfo).port;
        resolve();
      });
    }
  });

  return {
    listenTarget: unixSocketPath ?? `http://127.0.0.1:${port}`,
    port,
    unixSocketPath,
    getLogs: () => [...logs],
    getStats: () => ({
      totalRequests,
      swappedRequests,
      authRejects,
      pathRejects,
      upgradeRejects,
      cutShortEvents,
    }),
    close: async () => {
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
        server.closeAllConnections();
      });
      if (unixSocketPath) {
        try {
          fs.unlinkSync(unixSocketPath);
        } catch {
          /* already removed */
        }
      }
    },
  };
}

// ---------------------------------------------------------------------------
// Synthetic Upstream Anthropic SSE Server (verifies real decoy headers + usage)
// ---------------------------------------------------------------------------

export type UpstreamMockScenario =
  | "streaming_delta"
  | "retry_429_then_ok"
  | "retry_529_then_ok"
  | "cut_short"
  | "upgrade_101";

export interface ExpectedUsageTokens {
  readonly input_tokens: number;
  readonly output_tokens: number;
  readonly cache_read_input_tokens: number;
  readonly cache_creation_input_tokens: number;
}

export interface UpstreamObservedRequest {
  readonly path: string;
  readonly receivedApiKey: string | null;
  readonly receivedAuthorization: string | null;
  readonly authValid: boolean;
  readonly statusReturned: number;
}

export interface StreamingDeltaEmission {
  readonly index: number;
  readonly emittedEpochMs: number;
}

export interface UpstreamAnthropicStubHandle {
  readonly baseUrl: string;
  readonly port: number;
  readonly setScenario: (scenario: UpstreamMockScenario, opts?: { deltaCount?: number; deltaIntervalMs?: number }) => void;
  readonly getObservedRequests: () => readonly UpstreamObservedRequest[];
  readonly getEmissions: () => readonly StreamingDeltaEmission[];
  readonly resetMetrics: () => void;
  readonly close: () => Promise<void>;
}

export const S3_EXPECTED_USAGE: ExpectedUsageTokens = {
  input_tokens: 1_234,
  output_tokens: 321,
  cache_read_input_tokens: 4_567,
  cache_creation_input_tokens: 890,
};

function writeSse(res: ServerResponse, event: string, data: unknown): void {
  res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

export async function startUpstreamAnthropicStub(opts: {
  readonly expectedScheme: AnthropicAuthScheme;
  readonly expectedRealDecoy: string;
  readonly usage?: ExpectedUsageTokens;
  readonly initialScenario?: UpstreamMockScenario;
  readonly deltaCount?: number;
  readonly deltaIntervalMs?: number;
}): Promise<UpstreamAnthropicStubHandle> {
  let scenario: UpstreamMockScenario = opts.initialScenario ?? "streaming_delta";
  let deltaCount = opts.deltaCount ?? 50;
  let deltaIntervalMs = opts.deltaIntervalMs ?? 2;
  let retryOnceArmed = true;
  let msgSeq = 0;
  let closing = false;
  const usage = opts.usage ?? S3_EXPECTED_USAGE;
  const observed: UpstreamObservedRequest[] = [];
  const emissions: StreamingDeltaEmission[] = [];

  const sleep = (ms: number): Promise<void> =>
    closing || ms <= 0
      ? Promise.resolve()
      : new Promise((resolve) => {
          const t = setTimeout(resolve, ms);
          t.unref();
        });

  const server = http.createServer((req, res) => {
    res.socket?.setNoDelay(true);
    res.on("error", () => {});
    void (async () => {
      try {
      const pathname = (req.url ?? "/").split("?", 1)[0] ?? "/";
      const receivedApiKey = typeof req.headers["x-api-key"] === "string" ? req.headers["x-api-key"] : null;
      const receivedAuthorization =
        typeof req.headers.authorization === "string" ? req.headers.authorization : null;

      // Consume request body cleanly and check whether client requested streaming.
      const bodyChunks: Buffer[] = [];
      await new Promise<void>((resolve) => {
        let settled = false;
        const done = (): void => {
          if (settled) return;
          settled = true;
          resolve();
        };
        req.on("data", (c: Buffer) => bodyChunks.push(c));
        req.on("end", done);
        req.on("error", done);
        req.on("close", done);
      });
      if (res.destroyed) return;
      let wantsStream = true;
      try {
        const parsed = JSON.parse(Buffer.concat(bodyChunks).toString("utf8")) as { stream?: boolean };
        if (parsed.stream === false) wantsStream = false;
      } catch {
        /* ignore non-JSON test probe bodies */
      }

      const authValid =
        opts.expectedScheme === "api_key"
          ? receivedApiKey === opts.expectedRealDecoy && receivedAuthorization === null
          : receivedAuthorization === `Bearer ${opts.expectedRealDecoy}` && receivedApiKey === null;

      if (!authValid) {
        observed.push({
          path: pathname,
          receivedApiKey,
          receivedAuthorization,
          authValid: false,
          statusReturned: 401,
        });
        sendJsonError(res, 401, "authentication_error", "Upstream decoy credential mismatch");
        return;
      }

      if (pathname === "/v1/messages/count_tokens") {
        observed.push({
          path: pathname,
          receivedApiKey,
          receivedAuthorization,
          authValid: true,
          statusReturned: 200,
        });
        const body = JSON.stringify({ input_tokens: usage.input_tokens });
        res.writeHead(200, { "content-type": "application/json", "content-length": Buffer.byteLength(body) });
        res.end(body);
        return;
      }

      if (scenario === "upgrade_101") {
        observed.push({ path: pathname, receivedApiKey, receivedAuthorization, authValid: true, statusReturned: 101 });
        res.writeHead(101, { "content-type": "text/plain" });
        res.end();
        return;
      }

      if (scenario === "retry_429_then_ok" && retryOnceArmed) {
        retryOnceArmed = false;
        observed.push({ path: pathname, receivedApiKey, receivedAuthorization, authValid: true, statusReturned: 429 });
        const body = JSON.stringify({ type: "error", error: { type: "rate_limit_error", message: "Rate limited" } });
        res.writeHead(429, {
          "content-type": "application/json",
          "retry-after": "1",
          "content-length": Buffer.byteLength(body),
        });
        res.end(body);
        return;
      }

      if (scenario === "retry_529_then_ok" && retryOnceArmed) {
        retryOnceArmed = false;
        observed.push({ path: pathname, receivedApiKey, receivedAuthorization, authValid: true, statusReturned: 529 });
        const body = JSON.stringify({ type: "error", error: { type: "overloaded_error", message: "Overloaded" } });
        res.writeHead(529, {
          "content-type": "application/json",
          "content-length": Buffer.byteLength(body),
        });
        res.end(body);
        return;
      }

      observed.push({ path: pathname, receivedApiKey, receivedAuthorization, authValid: true, statusReturned: 200 });
      msgSeq += 1;

      if (!wantsStream) {
        const syncBody = JSON.stringify({
          id: `msg_s3_sync_${msgSeq}`,
          type: "message",
          role: "assistant",
          model: S3_DEFAULT_MODEL,
          content: [{ type: "text", text: "S3_SYNC_OK" }],
          stop_reason: "end_turn",
          stop_sequence: null,
          usage: { input_tokens: 12, output_tokens: 4 },
        });
        res.writeHead(200, {
          "content-type": "application/json",
          "content-length": Buffer.byteLength(syncBody),
        });
        res.end(syncBody);
        return;
      }

      res.writeHead(200, {
        "content-type": "text/event-stream; charset=utf-8",
        "cache-control": "no-cache",
      });
      res.flushHeaders();

      writeSse(res, "message_start", {
        type: "message_start",
        message: {
          id: `msg_s3_${msgSeq}`,
          type: "message",
          role: "assistant",
          model: S3_DEFAULT_MODEL,
          content: [],
          stop_reason: null,
          stop_sequence: null,
          usage: {
            input_tokens: usage.input_tokens,
            cache_creation_input_tokens: usage.cache_creation_input_tokens,
            cache_read_input_tokens: usage.cache_read_input_tokens,
            output_tokens: 1,
          },
        },
      });
      writeSse(res, "content_block_start", {
        type: "content_block_start",
        index: 0,
        content_block: { type: "text", text: "" },
      });

      if (scenario === "cut_short") {
        writeSse(res, "content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: { type: "text_delta", text: "partial-" },
        });
        await sleep(5);
        // Abruptly destroy socket mid-chunked-stream without ending cleanly (triggers CUT_SHORT).
        res.socket?.destroy();
        return;
      }

      for (let i = 0; i < deltaCount; i += 1) {
        if (closing || res.destroyed) return;
        const emittedEpochMs = Date.now();
        emissions.push({ index: i, emittedEpochMs });
        writeSse(res, "content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: { type: "text_delta", text: `[D${i}:${emittedEpochMs}] ` },
        });
        if (deltaIntervalMs > 0 && i < deltaCount - 1) {
          await sleep(deltaIntervalMs);
        }
      }

      if (closing || res.destroyed) return;
      writeSse(res, "content_block_stop", { type: "content_block_stop", index: 0 });
      writeSse(res, "message_delta", {
        type: "message_delta",
        delta: { stop_reason: "end_turn", stop_sequence: null },
        usage: { output_tokens: usage.output_tokens },
      });
      writeSse(res, "message_stop", { type: "message_stop" });
      res.end();
      } catch {
        if (!res.destroyed) res.destroy();
      }
    })();
  });

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      server.off("error", reject);
      server.on("error", () => {});
      resolve();
    });
  });
  const port = (server.address() as AddressInfo).port;

  return {
    baseUrl: `http://127.0.0.1:${port}`,
    port,
    setScenario: (next, overrides) => {
      scenario = next;
      retryOnceArmed = true;
      if (overrides?.deltaCount !== undefined) deltaCount = overrides.deltaCount;
      if (overrides?.deltaIntervalMs !== undefined) deltaIntervalMs = overrides.deltaIntervalMs;
    },
    getObservedRequests: () => [...observed],
    getEmissions: () => [...emissions],
    resetMetrics: () => {
      observed.length = 0;
      emissions.length = 0;
      retryOnceArmed = true;
    },
    close: async () => {
      closing = true;
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
        server.closeAllConnections();
      });
    },
  };
}

// ---------------------------------------------------------------------------
// Cost-Writer / Soleur-Go-Runner Extraction & Unpriced NaN Parity (S3-3)
// ---------------------------------------------------------------------------

export interface SdkResultEventLike {
  readonly type: "result";
  readonly total_cost_usd?: number | null;
  readonly usage?: {
    readonly input_tokens?: number | null;
    readonly output_tokens?: number | null;
    readonly cache_read_input_tokens?: number | null;
    readonly cache_creation_input_tokens?: number | null;
  } | null;
}

export interface CostWriterDecision {
  readonly priced: boolean;
  readonly captureStatus: "ok" | "unpriced";
  readonly costUsdForMarker: number | null;
  readonly costDeltaForConversation: number;
  readonly writeWormLedgerRow: boolean;
  readonly unitCostCents: number | null;
  readonly totalTokens: number;
  readonly usage: ExpectedUsageTokens;
}

/**
 * Replicates the exact extraction + fail-closed unpriced sentinel semantics of:
 * - `apps/web-platform/server/soleur-go-runner.ts:2905,2957-2966` (`msg.total_cost_usd ?? Number.NaN`, `?? 0` coercion)
 * - `apps/web-platform/server/cost-writer.ts:251-265,303-336,389-396` (`Number.isFinite(totalCostUsd)` refuses `$0` WORM ledger row)
 */
export function evaluateCostWriterDecision(msg: SdkResultEventLike): CostWriterDecision {
  const totalCostUsd = msg.total_cost_usd ?? Number.NaN;
  const usage: ExpectedUsageTokens = {
    input_tokens: msg.usage?.input_tokens ?? 0,
    output_tokens: msg.usage?.output_tokens ?? 0,
    cache_read_input_tokens: msg.usage?.cache_read_input_tokens ?? 0,
    cache_creation_input_tokens: msg.usage?.cache_creation_input_tokens ?? 0,
  };
  const priced = Number.isFinite(totalCostUsd);
  const costDelta = priced ? totalCostUsd : 0;
  const totalTokens =
    usage.input_tokens +
    usage.output_tokens +
    usage.cache_read_input_tokens +
    usage.cache_creation_input_tokens;

  return {
    priced,
    captureStatus: priced ? "ok" : "unpriced",
    costUsdForMarker: priced ? costDelta : null,
    costDeltaForConversation: costDelta,
    writeWormLedgerRow: priced,
    unitCostCents: priced ? Math.round(costDelta * 100) : null,
    totalTokens,
    usage,
  };
}
