// exec-forward-client.ts — the pinned-TLS outbound forward for pinned-class
// Inngest step calls (#9137, CTO ruling T3).
//
// When decidePlacement returns `forward`, this module replays the step POST
// — method, path, full query (fnId/stepId), headers (minus the RFC 7230
// hop-by-hop set, Host, and inbound Accept-Encoding, forcing
// `accept-encoding: identity`), raw body — to the exec host's private-TLS
// receiver (EXEC_FORWARD_URL, the literal pin — never request-Host- or
// env-derived) and streams a decoded Web Response back (stripping upstream
// `content-encoding`, streaming decompression as defense-in-depth, and failing
// closed on unsupported/stacked encodings, #14207).
//
// Transport: `https.request` with `ca` + `rejectUnauthorized: true` — the same
// dial shape the session relay uses (session-proxy.ts, NEVER false — that
// would be MITM-able). The PROXY_TLS cert carries SANs over every web host's
// private IP (proxy-tls.ts header), so Node's DEFAULT identity check passes
// on the IP-addressed dial: no `checkServerIdentity` override, and never a new
// verification scheme.
//
// Streaming (ADR-243, the 2026-09-23 double-run learning): the upstream
// response is passed through as a live stream — NEVER buffered — because step
// responses stream a 201 + heartbeat for minutes. Timeouts are ONLY a connect
// bound plus a per-chunk idle bound (socket inactivity); a TOTAL deadline
// would recreate the CF-524 class where a live step gets re-dispatched.
//
// Fail-closed: any dial/TLS/stream failure raises PlacementForwardError
// ("placement.forward_failed") — the caller must never fall back to local
// execution (that is exactly the wrong-host execution this mechanism exists
// to prevent).
//
// Module-load safety: env (PROXY_TLS_CERT) is read inside the call, never at
// import — `next build` loads this module without env.

import { request as httpsRequest } from "node:https";
import { Readable, pipeline, type Transform } from "node:stream";
import type { ReadableStream as NodeReadableStream } from "node:stream/web";
import type { ClientRequest, IncomingMessage } from "node:http";
import type { TLSSocket } from "node:tls";
import {
  constants as zlibConstants,
  createBrotliDecompress,
  createGunzip,
  createInflate,
} from "node:zlib";

import { readHostPrivateIp } from "../host-private-ip";
import { createChildLogger } from "../logger";
import { reportSilentFallback } from "../observability";
import {
  INTERNAL_TLS_MIN_VERSION,
  createTlsKexReporter,
  loadProxyTlsClientCa,
} from "../proxy-tls";
import {
  EXEC_FORWARD_HEADER,
  EXEC_FORWARD_URL,
  EXEC_PLACEMENT_FEATURE,
  decidePlacement,
  gatherPlacementFacts,
  recordPlacementDecision,
  refuseResponse,
} from "./exec-placement";

const log = createChildLogger("inngest-exec-placement");
const kexReporter = createTlsKexReporter(log, "exec_forward_kex");

/** Test seam: reset the deduplicated KEX log set between cases. */
export function __resetExecForwardKexLogForTests(): void {
  kexReporter.reset();
}

/** Bounded time to establish TCP+TLS to the exec host's private listener. */
export const EXEC_FORWARD_CONNECT_TIMEOUT_MS = 10_000;
/**
 * Per-chunk idle bound on the established socket — a socket silent this long
 * is dead. Step streams heartbeat every ~3 s, so 60 s of silence is a dead
 * peer, not a slow one. NOT a total deadline: a step may stream for an hour
 * and every heartbeat resets this.
 */
export const EXEC_FORWARD_IDLE_TIMEOUT_MS = 60_000;

/**
 * The distinct error for every forward-path failure. Its `code` is the
 * `placement.forward_failed` signal the runbook and Sentry query name.
 */
export class PlacementForwardError extends Error {
  readonly code = "placement.forward_failed" as const;
}

/** RFC 7230 §6.1 hop-by-hop headers — plus `host` (the target's own Host is set
 *  by the dial; forwarding the public Host would lie about the hop). */
const HOP_BY_HOP = new Set([
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailer",
  "transfer-encoding",
  "upgrade",
  "host",
]);

/** Tokens named by a `Connection:` header value are hop-by-hop too (RFC 7230). */
function connectionTokens(raw: string | null | undefined): Set<string> {
  const out = new Set<string>();
  for (const value of raw?.split(",") ?? []) {
    const token = value.trim().toLowerCase();
    if (token) out.add(token);
  }
  return out;
}

/** Single-layer upstream `Content-Encoding` algorithms decoded defensively (#14207). */
export type SupportedUpstreamEncoding = "gzip" | "deflate" | "br";

/** Normalized classification of an upstream `Content-Encoding` header (#14207). */
export type ResolvedUpstreamEncoding =
  | { kind: "identity" }
  | { kind: "decompress"; encoding: SupportedUpstreamEncoding }
  | { kind: "unsupported"; raw: string };

/** Upper bound on cumulative decompressed bytes for defense-in-depth decoding (#14207). */
const MAX_DECOMPRESSED_BYTES = 64 * 1024 * 1024;
const MAX_ENCODING_ERROR_LEN = 64;

function sanitizeEncodingForError(raw: string): string {
  const cleaned = raw.replace(/[\p{Cc}\u2028\u2029]+/gu, " ").trim();
  if (cleaned.length <= MAX_ENCODING_ERROR_LEN) return cleaned;
  return `${cleaned.slice(0, MAX_ENCODING_ERROR_LEN)}...`;
}

function readErrorCode(value: unknown): string | undefined {
  if (typeof value !== "object" || value === null || !("code" in value)) {
    return undefined;
  }
  const code: unknown = Reflect.get(value, "code");
  return typeof code === "string" ? code : undefined;
}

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

function buildForwardResponseHeaders(
  res: IncomingMessage,
  resolved: ResolvedUpstreamEncoding,
): Headers {
  const connTokens = connectionTokens(
    typeof res.headers.connection === "string"
      ? res.headers.connection
      : undefined,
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
  return headers;
}

function createDecompressedWebBody(
  res: IncomingMessage,
  upstream: ClientRequest,
  encoding: SupportedUpstreamEncoding,
  meta: { fnId: string | null; hostIp: string | null },
): ReadableStream<Uint8Array> {
  let consumerCancelled = false;
  let failureReported = false;
  let readerReleased = false;
  let decompressedBytes = 0;

  const decoder = createResponseDecoder(encoding);

  const reportDecodeFailure = (err: unknown): void => {
    if (failureReported || consumerCancelled) return;
    const code = readErrorCode(err);
    const decoderErrCode = readErrorCode(decoder.errored);
    if (code === "ABORT_ERR" || decoderErrCode === "ABORT_ERR") {
      return;
    }
    failureReported = true;
    if (!upstream.destroyed) upstream.destroy();
    const errName = err instanceof Error ? err.name : typeof err;
    const errMessage = err instanceof Error ? err.message : String(err);
    // Log primitive error fields (not a live `err` Error instance) so pino-mirror
    // does not emit a second untagged Sentry issue alongside reportSilentFallback (#8629).
    log.error(
      {
        op: EXEC_PLACEMENT_FEATURE,
        event: "exec_forward_decompress_failed",
        fnId: meta.fnId,
        host_ip: meta.hostIp,
        encoding,
        statusCode: res.statusCode,
        errName,
        errCode: code ?? null,
        errMessage,
      },
      "placement_decision: forward_decompress_failed",
    );
    reportSilentFallback(null, {
      feature: EXEC_PLACEMENT_FEATURE,
      op: "placement.forward_decompress_failed",
      message: "inngest exec forward mid-stream decompression failed",
      extra: {
        fnId: meta.fnId,
        hostIp: meta.hostIp,
        encoding,
        statusCode: res.statusCode,
        errCode: code ?? null,
        errMessage,
      },
    });
  };

  pipeline(res, decoder, (err) => {
    if (!err) return;
    if (!upstream.destroyed) upstream.destroy();
    reportDecodeFailure(err);
  });

  // Node's `node:stream/web` ReadableStream type is structurally compatible at
  // runtime with the global Fetch `ReadableStream<Uint8Array>` expected by `new Response(...)`.
  const inner = Readable.toWeb(decoder) as unknown as ReadableStream<Uint8Array>;
  const innerReader = inner.getReader();
  const releaseReader = (): void => {
    if (readerReleased) return;
    readerReleased = true;
    innerReader.releaseLock();
  };

  return new ReadableStream<Uint8Array>(
    {
      async pull(controller) {
        try {
          const { value, done } = await innerReader.read();
          if (consumerCancelled) return;
          if (done) {
            releaseReader();
            controller.close();
            return;
          }
          decompressedBytes += value.byteLength;
          if (decompressedBytes > MAX_DECOMPRESSED_BYTES) {
            const capErr = new PlacementForwardError(
              `placement.forward_failed: decompressed response exceeded ${MAX_DECOMPRESSED_BYTES} bytes`,
            );
            reportDecodeFailure(capErr);
            decoder.destroy(capErr);
            releaseReader();
            controller.error(capErr);
            return;
          }
          controller.enqueue(value);
        } catch (err) {
          if (consumerCancelled) return;
          // Captures readable-side flush errors (e.g. Z_BUF_ERROR on truncated
          // compressed payloads) that surface after pipeline()'s writable callback
          // has already completed with err === undefined.
          reportDecodeFailure(err);
          releaseReader();
          throw err;
        }
      },
      async cancel(reason) {
        consumerCancelled = true;
        try {
          await innerReader.cancel(reason);
        } finally {
          releaseReader();
        }
      },
    },
    { highWaterMark: 0 },
  );
}

/**
 * End-to-end headers verbatim + `accept-encoding: identity` + the marker.
 * Requesting `identity` keeps the internal `web-2 -> web-1:8445` hop
 * uncompressed so Next.js `sendResponse` on `web-2` cannot double-gzip the
 * streamed step response and ADR-243 3s heartbeats flush unbuffered (#14207).
 */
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

export interface ExecForwardDeps {
  /** Pinned CA(s) — defaults to loadProxyTlsClientCa() (PROXY_TLS_CERT + optional PROXY_TLS_CA_ACCEPT_ALSO). */
  ca?: string | readonly string[] | null;
  /** TEST seam only — prod code never passes this; the literal pin stands. */
  target?: string;
  connectTimeoutMs?: number;
  idleTimeoutMs?: number;
}

/**
 * Forward `req` to the exec host's private-TLS receiver and resolve to the
 * upstream response as a live stream. Throws PlacementForwardError on any
 * failure before the response headers arrive; a mid-stream upstream failure
 * surfaces as a body-stream error to the consumer (fail-closed either way).
 */
export async function forwardStepCall(
  req: Request,
  deps: ExecForwardDeps = {},
): Promise<Response> {
  const rawCa = deps.ca !== undefined ? deps.ca : loadProxyTlsClientCa();
  const ca: string | string[] | null =
    rawCa === null || typeof rawCa === "string" ? rawCa : [...rawCa];
  if (!ca || (Array.isArray(ca) && ca.length === 0)) {
    throw new PlacementForwardError(
      "placement.forward_failed: no PROXY_TLS_CERT — cannot pin the exec-host TLS dial",
    );
  }
  // Origin from the literal pin; path + query verbatim from the request.
  const inbound = new URL(req.url);
  const fnId = inbound.searchParams.get("fnId");
  const hostIp = readHostPrivateIp();
  const target = new URL(deps.target ?? EXEC_FORWARD_URL);
  target.pathname = inbound.pathname;
  target.search = inbound.search;

  const connectTimeoutMs = deps.connectTimeoutMs ?? EXEC_FORWARD_CONNECT_TIMEOUT_MS;
  const idleTimeoutMs = deps.idleTimeoutMs ?? EXEC_FORWARD_IDLE_TIMEOUT_MS;

  return await new Promise<Response>((resolve, reject) => {
    let settled = false;
    let bodyStream: Readable | undefined;
    const fail = (err: unknown): void => {
      if (settled) return;
      settled = true;
      bodyStream?.destroy();
      reject(
        err instanceof PlacementForwardError
          ? err
          : new PlacementForwardError(
              `placement.forward_failed: ${err instanceof Error ? err.message : String(err)}`,
            ),
      );
    };

    const upstream = httpsRequest(
      target,
      {
        method: req.method,
        // Pinned CA + rejectUnauthorized TRUE — never disable verification
        // (the session-relay dial shape; the cert's private-IP SANs satisfy
        // Node's default identity check — no checkServerIdentity override).
        ca,
        rejectUnauthorized: true,
        minVersion: INTERNAL_TLS_MIN_VERSION,
        headers: buildForwardHeaders(req),
      },
      (res: IncomingMessage) => {
        if (settled) {
          res.resume();
          return;
        }
        try {
          // Validate upstream Content-Encoding BEFORE the null-body short-circuit
          // and BEFORE setting settled = true so unsupported/stacked encodings
          // fail closed uniformly (#14207).
          const resolved = resolveUpstreamEncoding(res.headers["content-encoding"]);
          if (resolved.kind === "unsupported") {
            throw new PlacementForwardError(
              `placement.forward_failed: unsupported upstream content-encoding: ${sanitizeEncodingForError(resolved.raw)}`,
            );
          }

          // Per-chunk idle bound is the socket inactivity timer armed below —
          // heartbeats keep a live step's socket busy. Stream pass-through —
          // never buffer (ADR-243: buffered steps re-ran whole under CF 524).
          const headers = buildForwardResponseHeaders(res, resolved);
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
            const webBody = createDecompressedWebBody(
              res,
              upstream,
              resolved.encoding,
              { fnId, hostIp },
            );
            response = new Response(webBody, {
              status,
              statusText: res.statusMessage,
              headers,
            });
          } else if (resolved.kind === "identity") {
            // Node's `node:stream/web` ReadableStream type is structurally compatible
            // with the global Fetch `ReadableStream` expected by `new Response(...)`.
            const webBody = Readable.toWeb(res) as unknown as ReadableStream;
            response = new Response(webBody, {
              status,
              statusText: res.statusMessage,
              headers,
            });
          } else {
            const _exhaustive: never = resolved;
            throw new PlacementForwardError(
              `placement.forward_failed: unexpected upstream encoding state: ${String(_exhaustive)}`,
            );
          }

          settled = true;
          resolve(response);
        } catch (err) {
          fail(err);
          res.destroy();
          bodyStream?.destroy();
          if (!upstream.destroyed) upstream.destroy();
        }
      },
    );

    upstream.on("error", fail);

    // Two bounds, never a total deadline (ADR-243):
    //   - connect: the socket gets connectTimeoutMs to reach TLS-secure;
    //   - per-chunk idle: after secureConnect the socket timeout becomes
    //     idleTimeoutMs of inactivity — a streamed step's heartbeats keep it
    //     alive, a dead peer trips it.
    // 'timeout' never destroys on its own — we destroy with OUR error so the
    // failure is always the distinct placement.forward_failed.
    let connected = false;
    upstream.setTimeout(connectTimeoutMs);
    upstream.on("timeout", () => {
      upstream.destroy(
        new PlacementForwardError(
          `placement.forward_failed: ${connected ? "idle" : "connect"} timeout after ${connected ? idleTimeoutMs : connectTimeoutMs}ms`,
        ),
      );
    });
    upstream.on("socket", (socket) => {
      const tlsSocket = socket as TLSSocket;
      const onConnected = (): void => {
        connected = true;
        kexReporter.report(target.hostname, tlsSocket);
        upstream.setTimeout(idleTimeoutMs);
      };
      // Pooled keep-alive sockets from https.globalAgent are already connected, so
      // `secureConnect` never fires again: transition straight to idleTimeoutMs and
      // emit KEX telemetry without leaking per-request listeners on the shared socket.
      if (!tlsSocket.connecting) {
        onConnected();
        return;
      }
      tlsSocket.once("secureConnect", onConnected);
    });

    // Upload the inbound body verbatim, streamed. No body → just end.
    if (req.body) {
      bodyStream = Readable.fromWeb(
        req.body as unknown as NodeReadableStream<Uint8Array>,
      );
      bodyStream.on("error", (err) => upstream.destroy(err));
      bodyStream.pipe(upstream);
    } else {
      upstream.end();
    }
  });
}

/**
 * The route-side POST wrapper: gather facts → decide → execute/forward/refuse.
 * `localPost` is the SDK `serve()` handler, invoked unchanged on `execute`.
 * Every refusal and every `placement.forward_failed` is mirrored to Sentry
 * with feature=inngest-exec-placement (task 3.4 wiring — the refusal mirror
 * itself lives in recordPlacementDecision, this is the forward-failure one).
 */
export async function dispatchPlacementAwarePost<Req extends Request>(
  req: Req,
  res: unknown,
  localPost: (req: Req, res: unknown) => Promise<Response>,
): Promise<Response> {
  const facts = gatherPlacementFacts(req);
  const decision = decidePlacement(facts);
  recordPlacementDecision(facts, decision);
  if (decision.action === "execute") return localPost(req, res);
  if (decision.action !== "forward") {
    return refuseResponse(decision);
  }
  try {
    return await forwardStepCall(req, { target: decision.target });
  } catch (err) {
    // Fail-closed: NEVER fall back to local execution — a pinned call on the
    // wrong host is the exact defect this mechanism exists to prevent.
    const forwardError =
      err instanceof PlacementForwardError
        ? err
        : new PlacementForwardError(
            `placement.forward_failed: ${err instanceof Error ? err.message : String(err)}`,
          );
    log.error(
      {
        op: EXEC_PLACEMENT_FEATURE,
        event: "placement_decision",
        fnId: facts.fnId,
        decision: "forward",
        host_ip: facts.hostIp,
        err: forwardError,
      },
      "placement_decision: forward_failed",
    );
    reportSilentFallback(forwardError, {
      feature: EXEC_PLACEMENT_FEATURE,
      op: "placement.forward_failed",
      extra: { fnId: facts.fnId, hostIp: facts.hostIp },
    });
    return Response.json(
      { error: "placement.forward_failed" },
      { status: 502 },
    );
  }
}
