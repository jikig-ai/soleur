/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Pure-JS `.cjs` Persistent
 * `node:http` UDS-Native Streaming Bridge, Hermetic Mock Anthropic SSE Upstream,
 * UDS Model Broker, & Same-Bridge CTO T5 `S3-2` Streaming-Tail Probe.
 *
 * Zero `python3` in the streaming data plane: the in-sandbox bridge is a single
 * zero-dependency CommonJS Node script using `http.Agent({ keepAlive: true })`,
 * atomic write-then-rename ready-file handshake (`127.0.0.1:0`), `setNoDelay(true)`,
 * immediate chunk flush, and `req.socket?.resetAndDestroy()` on `!proxyRes.complete` /
 * `aborted` so upstream `CUT_SHORT` drops propagate as true TCP `RST` (never clean EOF).
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { spawn, type ChildProcess } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { assertSafeAncestorDirs } from "./launch-claim";
import { computePercentile } from "./runsc-pin";

const MAX_UNIX_SUN_PATH_BYTES = 100;
let bridgeInstanceSeq = 0;

const HOP_BY_HOP_HEADERS = new Set<string>([
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailers",
  "transfer-encoding",
  "upgrade",
]);

function stripHopByHopHeaders(
  incoming: http.IncomingHttpHeaders,
): http.OutgoingHttpHeaders {
  const out: http.OutgoingHttpHeaders = {};
  const extraConnTokens = new Set<string>();
  const connVal = incoming.connection;
  if (typeof connVal === "string") {
    for (const tok of connVal.split(",")) {
      const clean = tok.trim().toLowerCase();
      if (clean) extraConnTokens.add(clean);
    }
  }
  for (const [k, v] of Object.entries(incoming)) {
    const lower = k.toLowerCase();
    if (HOP_BY_HOP_HEADERS.has(lower) || extraConnTokens.has(lower)) continue;
    out[k] = v;
  }
  return out;
}

function timingSafeStringEqual(a: string, b: string): boolean {
  const aBuf = Buffer.from(a, "utf8");
  const bBuf = Buffer.from(b, "utf8");
  if (aBuf.length !== bBuf.length) return false;
  return crypto.timingSafeEqual(aBuf, bBuf);
}

/**
 * Emits a self-contained CommonJS (`node:http`) persistent UDS bridge suitable for
 * running both on host (offline tests) and inside `runsc --network=none --host-uds=open`.
 *
 * Usage: `node uds-bridge.cjs <socketPath> <readyFilePath>`
 */
export function buildInSandboxUdsBridgeScript(): string {
  return `"use strict";
const fs = require("node:fs");
const http = require("node:http");

const socketPath = process.argv[2];
const readyPath = process.argv[3];
if (!socketPath || !readyPath) {
  process.stderr.write("usage: node uds-bridge.cjs <socketPath> <readyPath>\\n");
  process.exit(2);
}

const HOP_BY_HOP = new Set([
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailers",
  "transfer-encoding",
  "upgrade",
]);

const agent = new http.Agent({
  keepAlive: true,
  maxSockets: 64,
  keepAliveMsecs: 15000,
});

const server = http.createServer((req, res) => {
  if (req.socket) {
    req.socket.setNoDelay(true);
  }
  const headers = {};
  const extraConn = new Set();
  if (typeof req.headers.connection === "string") {
    for (const tok of req.headers.connection.split(",")) {
      const clean = tok.trim().toLowerCase();
      if (clean) extraConn.add(clean);
    }
  }
  for (const [k, v] of Object.entries(req.headers)) {
    const lower = k.toLowerCase();
    if (lower === "host" || HOP_BY_HOP.has(lower) || extraConn.has(lower)) continue;
    headers[k] = v;
  }
  headers.host = "localhost";
  headers.connection = "keep-alive";

  let proxyResRef = null;
  let finished = false;
  const proxyReq = http.request(
    {
      socketPath,
      method: req.method,
      path: req.url,
      headers,
      agent,
    },
    (proxyRes) => {
      proxyResRef = proxyRes;
      if (proxyRes.socket) {
        proxyRes.socket.setNoDelay(true);
      }
      const resHeaders = {};
      for (const [k, v] of Object.entries(proxyRes.headers)) {
        const lower = k.toLowerCase();
        if (HOP_BY_HOP.has(lower)) continue;
        resHeaders[k] = v;
      }
      res.writeHead(proxyRes.statusCode || 502, resHeaders);
      res.flushHeaders();

      const failWithReset = () => {
        if (finished) return;
        finished = true;
        if (req.socket && typeof req.socket.resetAndDestroy === "function") {
          req.socket.resetAndDestroy();
        } else if (req.socket) {
          req.socket.destroy(new Error("upstream_cut_short"));
        }
      };

      proxyRes.on("data", (chunk) => {
        if (finished) return;
        if (!res.write(chunk)) {
          proxyRes.pause();
          res.once("drain", () => proxyRes.resume());
        }
      });
      proxyRes.on("aborted", failWithReset);
      proxyRes.on("error", failWithReset);
      proxyRes.on("close", () => {
        if (!proxyRes.complete) {
          failWithReset();
        }
      });
      proxyRes.on("end", () => {
        if (!proxyRes.complete) {
          failWithReset();
          return;
        }
        if (!finished) {
          finished = true;
          res.end();
        }
      });
    }
  );

  res.on("close", () => {
    if (!finished) {
      finished = true;
      proxyReq.destroy();
      if (proxyResRef) proxyResRef.destroy();
    }
  });

  proxyReq.on("error", () => {
    if (finished) return;
    finished = true;
    if (!res.headersSent) {
      res.writeHead(502, { "content-type": "application/json" });
      res.end(JSON.stringify({ error: "uds_bridge_upstream_error" }));
    } else if (req.socket && typeof req.socket.resetAndDestroy === "function") {
      req.socket.resetAndDestroy();
    } else if (req.socket) {
      req.socket.destroy();
    }
  });

  req.pipe(proxyReq);
});

server.keepAliveTimeout = 30000;
server.listen(0, "127.0.0.1", () => {
  const addr = server.address();
  const port = typeof addr === "object" && addr ? addr.port : 0;
  const tmp = readyPath + ".tmp." + process.pid;
  fs.writeFileSync(tmp, String(port), "utf8");
  fs.renameSync(tmp, readyPath);
});

const shutdown = () => {
  agent.destroy();
  if (typeof server.closeAllConnections === "function") {
    server.closeAllConnections();
  }
  server.close(() => process.exit(0));
};
process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
`;
}

export interface RunningUdsBridge {
  readonly port: number;
  readonly baseUrl: string;
  readonly pid: number;
  readonly scriptPath: string;
  readonly readyPath: string;
  close(): Promise<void>;
}

export async function startPersistentUdsBridge(opts: {
  readonly socketPath: string;
  readonly workDir: string;
  readonly readyTimeoutMs?: number;
}): Promise<RunningUdsBridge> {
  fs.mkdirSync(opts.workDir, { recursive: true, mode: 0o700 });
  bridgeInstanceSeq += 1;
  const nonce = `${process.pid}-${Date.now()}-${bridgeInstanceSeq}-${crypto.randomBytes(4).toString("hex")}`;
  const scriptPath = path.join(opts.workDir, `s2-uds-bridge-${nonce}.cjs`);
  const readyPath = path.join(opts.workDir, `s2-uds-bridge-${nonce}.ready`);
  fs.writeFileSync(scriptPath, buildInSandboxUdsBridgeScript(), { mode: 0o600 });

  const child: ChildProcess = spawn(process.execPath, [scriptPath, opts.socketPath, readyPath], {
    stdio: ["ignore", "ignore", "pipe"],
  });

  let spawnErr: Error | null = null;
  let exited = false;
  child.on("error", (err) => {
    spawnErr = err;
  });
  child.once("exit", () => {
    exited = true;
  });

  let stderrTail = "";
  child.stderr?.setEncoding("utf8");
  child.stderr?.on("data", (chunk: string) => {
    stderrTail = (stderrTail + chunk).slice(-1024);
  });

  const timeoutMs = opts.readyTimeoutMs ?? 5_000;
  const deadline = Date.now() + timeoutMs;
  let port = 0;

  try {
    while (Date.now() < deadline) {
      if (spawnErr) {
        throw new Error(`UDS bridge spawn error: ${String(spawnErr)}`);
      }
      if (exited || child.exitCode !== null || child.signalCode !== null) {
        throw new Error(
          `UDS bridge exited early (code=${String(child.exitCode)}, signal=${String(child.signalCode)}): ${stderrTail}`,
        );
      }
      if (fs.existsSync(readyPath)) {
        const raw = fs.readFileSync(readyPath, "utf8").trim();
        const parsed = Number.parseInt(raw, 10);
        if (Number.isFinite(parsed) && parsed > 0) {
          port = parsed;
          break;
        }
      }
      await new Promise((r) => setTimeout(r, 15));
    }

    if (port <= 0) {
      if (!exited && child.exitCode === null && child.signalCode === null) {
        child.kill("SIGKILL");
      }
      throw new Error(`Timed out waiting for UDS bridge ready file after ${timeoutMs} ms: ${stderrTail}`);
    }
  } catch (err) {
    if (!exited && child.exitCode === null && child.signalCode === null) {
      child.kill("SIGKILL");
    }
    fs.rmSync(scriptPath, { force: true });
    fs.rmSync(readyPath, { force: true });
    throw err;
  }

  let closePromise: Promise<void> | null = null;

  return {
    port,
    baseUrl: `http://127.0.0.1:${port}`,
    pid: child.pid ?? 0,
    scriptPath,
    readyPath,
    close(): Promise<void> {
      if (closePromise) return closePromise;
      closePromise = (async () => {
        if (!exited && child.exitCode === null && child.signalCode === null) {
          await new Promise<void>((resolve) => {
            const done = (): void => {
              clearTimeout(timer);
              resolve();
            };
            const timer = setTimeout(() => {
              if (!exited && child.exitCode === null && child.signalCode === null) {
                child.kill("SIGKILL");
              }
              resolve();
            }, 1_500);
            timer.unref();
            child.once("exit", done);
            child.kill("SIGTERM");
          });
        }
        fs.rmSync(scriptPath, { force: true });
        fs.rmSync(readyPath, { force: true });
      })();
      return closePromise;
    },
  };
}

export interface HermeticUpstreamHandle {
  readonly port: number;
  readonly baseUrl: string;
  readonly observedApiKeys: string[];
  close(): Promise<void>;
}

/**
 * Minimal self-contained mock Anthropic SSE upstream (`POST /v1/messages`).
 * Emits `deltasPerTurn` paced `content_block_delta` SSE chunks and supports
 * `x-s2-cut-short-after: <N>` to destroy the TCP socket mid-stream for `CUT_SHORT` tests.
 */
export async function startHermeticAnthropicSseUpstream(opts?: {
  readonly deltasPerTurn?: number;
  readonly chunkDelayMs?: number;
}): Promise<HermeticUpstreamHandle> {
  const deltasPerTurn = opts?.deltasPerTurn ?? 50;
  const chunkDelayMs = opts?.chunkDelayMs ?? 1;
  const observedApiKeys: string[] = [];

  const server = http.createServer((req, res) => {
    if (req.socket) req.socket.setNoDelay(true);
    const keyHeader = req.headers["x-api-key"];
    if (typeof keyHeader === "string") {
      observedApiKeys.push(keyHeader);
    }

    req.resume();
    req.on("end", () => {
      if (req.method !== "POST" || req.url !== "/v1/messages") {
        res.writeHead(404, { "content-type": "application/json" });
        res.end(JSON.stringify({ error: "not_found" }));
        return;
      }

      const cutAfterRaw = req.headers["x-s2-cut-short-after"];
      const cutAfter =
        typeof cutAfterRaw === "string" ? Number.parseInt(cutAfterRaw, 10) : Number.NaN;

      res.writeHead(200, {
        "content-type": "text/event-stream",
        "cache-control": "no-cache",
        connection: "keep-alive",
      });
      res.flushHeaders();

      const msgId = `msg_s2_${Date.now()}`;
      res.write(
        `event: message_start\ndata: ${JSON.stringify({
          type: "message_start",
          message: {
            id: msgId,
            type: "message",
            role: "assistant",
            model: "s2-mock-model",
            content: [],
            usage: { input_tokens: 10, output_tokens: 0 },
          },
        })}\n\n`,
      );
      res.write(
        `event: content_block_start\ndata: ${JSON.stringify({
          type: "content_block_start",
          index: 0,
          content_block: { type: "text", text: "" },
        })}\n\n`,
      );

      let sent = 0;
      const sendNext = (): void => {
        if (res.destroyed) return;
        if (Number.isFinite(cutAfter) && sent >= cutAfter) {
          // Brief flush yield ensures HTTP 200 headers + initial SSE deltas reach the peer
          // before TCP RST even when chunkDelayMs === 0.
          setTimeout(() => {
            if (res.destroyed) return;
            if (req.socket && typeof req.socket.resetAndDestroy === "function") {
              req.socket.resetAndDestroy();
            } else {
              req.socket?.destroy();
            }
          }, 15);
          return;
        }
        if (sent >= deltasPerTurn) {
          res.write(
            `event: content_block_stop\ndata: ${JSON.stringify({
              type: "content_block_stop",
              index: 0,
            })}\n\n`,
          );
          res.write(
            `event: message_delta\ndata: ${JSON.stringify({
              type: "message_delta",
              delta: { stop_reason: "end_turn", stop_sequence: null },
              usage: { output_tokens: deltasPerTurn },
            })}\n\n`,
          );
          res.write(
            `event: message_stop\ndata: ${JSON.stringify({ type: "message_stop" })}\n\n`,
          );
          res.end();
          return;
        }
        sent += 1;
        res.write(
          `event: content_block_delta\ndata: ${JSON.stringify({
            type: "content_block_delta",
            index: 0,
            delta: { type: "text_delta", text: `tok${sent} ` },
          })}\n\n`,
        );
        if (chunkDelayMs > 0) {
          setTimeout(sendNext, chunkDelayMs);
        } else {
          setImmediate(sendNext);
        }
      };

      sendNext();
    });
  });

  server.keepAliveTimeout = 35_000;
  await new Promise<void>((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve());
  });
  const addr = server.address();
  const port = typeof addr === "object" && addr ? addr.port : 0;

  return {
    port,
    baseUrl: `http://127.0.0.1:${port}`,
    observedApiKeys,
    async close(): Promise<void> {
      server.closeAllConnections?.();
      await new Promise<void>((resolve) => server.close(() => resolve()));
    },
  };
}

export interface UdsModelBrokerHandle {
  readonly socketPath: string;
  readonly swapsPerformed: () => number;
  close(): Promise<void>;
}

function assertSafeBrokerSocketPath(socketPath: string): void {
  const resolved = path.resolve(socketPath);
  if (Buffer.byteLength(resolved, "utf8") >= MAX_UNIX_SUN_PATH_BYTES) {
    throw new Error(`Broker socket path exceeds ${MAX_UNIX_SUN_PATH_BYTES}-byte sun_path limit: ${resolved}`);
  }
  const parentDir = path.dirname(resolved);
  const st = fs.lstatSync(parentDir);
  if (st.isSymbolicLink() || !st.isDirectory()) {
    throw new Error(`Broker socket parent must be a non-symlink directory: ${parentDir}`);
  }
  const myUid = process.getuid?.() ?? 0;
  if (st.uid !== myUid) {
    throw new Error(`Broker socket parent uid=${st.uid} does not match process uid=${myUid}`);
  }
  const perms = st.mode & 0o777;
  if ((perms & 0o077) !== 0) {
    throw new Error(`Broker socket parent mode 0${perms.toString(8)} must be 0700`);
  }
  const anc = assertSafeAncestorDirs(parentDir, myUid);
  if (!anc.ok) {
    throw new Error(anc.reason);
  }
  try {
    const existing = fs.lstatSync(resolved);
    if (!existing.isSocket()) {
      throw new Error(`Refusing to unlink non-socket path at broker socket location: ${resolved}`);
    }
    fs.unlinkSync(resolved);
  } catch (err: unknown) {
    if (err !== null && typeof err === "object" && "code" in err && err.code === "ENOENT") {
      return;
    }
    throw err;
  }
}

/**
 * Host-side UDS model broker (and direct pass-through mode when `injectedDecoyKey` is omitted)
 * swapping sandbox placeholder tokens to the upstream decoy credential at the hop.
 */
export async function startUdsModelBroker(opts: {
  readonly socketPath: string;
  readonly upstreamBaseUrl: string;
  readonly placeholderKey?: string;
  readonly injectedDecoyKey?: string;
}): Promise<UdsModelBrokerHandle> {
  const upstreamUrl = new URL(opts.upstreamBaseUrl);
  const agent = new http.Agent({ keepAlive: true, maxSockets: 64 });
  let swaps = 0;

  assertSafeBrokerSocketPath(opts.socketPath);

  const server = http.createServer((req, res) => {
    if (req.socket) req.socket.setNoDelay(true);

    if (req.method !== "POST" || req.url !== "/v1/messages") {
      req.resume();
      res.writeHead(404, { "content-type": "application/json" });
      res.end(JSON.stringify({ error: "not_found" }));
      return;
    }

    const headers = stripHopByHopHeaders(req.headers);
    delete headers.host;
    headers.host = upstreamUrl.host;

    if (opts.placeholderKey && opts.injectedDecoyKey) {
      const incomingKey = req.headers["x-api-key"];
      if (typeof incomingKey !== "string" || !timingSafeStringEqual(incomingKey, opts.placeholderKey)) {
        req.resume();
        res.writeHead(401, { "content-type": "application/json" });
        res.end(JSON.stringify({ error: "unauthorized_placeholder_key" }));
        return;
      }
      headers["x-api-key"] = opts.injectedDecoyKey;
      swaps += 1;
    }

    let proxyResRef: http.IncomingMessage | null = null;
    let finished = false;
    const proxyReq = http.request(
      {
        hostname: upstreamUrl.hostname,
        port: upstreamUrl.port ? Number(upstreamUrl.port) : undefined,
        method: req.method,
        path: req.url,
        headers,
        agent,
      },
      (proxyRes) => {
        proxyResRef = proxyRes;
        if (proxyRes.socket) proxyRes.socket.setNoDelay(true);
        res.writeHead(proxyRes.statusCode ?? 502, stripHopByHopHeaders(proxyRes.headers));
        res.flushHeaders();

        const failReset = (): void => {
          if (finished) return;
          finished = true;
          req.socket?.destroy();
        };

        proxyRes.on("data", (chunk: Buffer) => {
          if (finished) return;
          if (!res.write(chunk)) {
            proxyRes.pause();
            res.once("drain", () => proxyRes.resume());
          }
        });
        proxyRes.on("aborted", failReset);
        proxyRes.on("error", failReset);
        proxyRes.on("close", () => {
          if (!proxyRes.complete) failReset();
        });
        proxyRes.on("end", () => {
          if (!proxyRes.complete) {
            failReset();
            return;
          }
          if (!finished) {
            finished = true;
            res.end();
          }
        });
      },
    );

    res.on("close", () => {
      if (!finished) {
        finished = true;
        proxyReq.destroy();
        proxyResRef?.destroy();
      }
    });

    proxyReq.on("error", () => {
      if (finished) return;
      finished = true;
      if (!res.headersSent) {
        res.writeHead(502, { "content-type": "application/json" });
        res.end(JSON.stringify({ error: "broker_upstream_error" }));
      } else {
        req.socket?.destroy();
      }
    });

    req.pipe(proxyReq);
  });

  server.keepAliveTimeout = 35_000;
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(opts.socketPath, () => {
      fs.chmodSync(opts.socketPath, 0o600);
      resolve();
    });
  });

  return {
    socketPath: opts.socketPath,
    swapsPerformed: () => swaps,
    async close(): Promise<void> {
      agent.destroy();
      server.closeAllConnections?.();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      fs.rmSync(opts.socketPath, { force: true });
    },
  };
}

export interface StreamingArmMeasurement {
  readonly bridgeKind: "socat" | "uds-native";
  readonly turnsCompleted: number;
  readonly totalDeltas: number;
  readonly droppedDeltas: number;
  readonly p50Ms: number;
  readonly directP95Ms: number;
  readonly brokeredP95Ms: number;
  readonly incP95Ms: number;
  readonly sampleMemory: false;
  readonly cutShortResetVerified: boolean;
}

/**
 * Runs a single HTTP streaming turn against `baseUrl/v1/messages` and measures
 * per-delta inter-arrival intervals (`sampleMemory: false` — never polls `/proc` during stream).
 */
export async function measureSingleStreamingTurn(opts: {
  readonly baseUrl: string;
  readonly apiKey: string;
  readonly expectedDeltas: number;
}): Promise<{ readonly deltas: number; readonly interDeltaMs: readonly number[] }> {
  return new Promise((resolve, reject) => {
    const url = new URL("/v1/messages", opts.baseUrl);
    const interDeltaMs: number[] = [];
    let deltas = 0;
    let lastDeltaAt = performance.now();
    let lineBuf = "";
    let settled = false;
    const finishErr = (err: Error): void => {
      if (!settled) {
        settled = true;
        reject(err);
      }
    };

    const req = http.request(
      {
        hostname: url.hostname,
        port: url.port ? Number(url.port) : undefined,
        path: url.pathname,
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": opts.apiKey,
        },
      },
      (res) => {
        if (res.statusCode !== 200) {
          res.resume();
          finishErr(new Error(`Unexpected HTTP ${res.statusCode} from streaming endpoint`));
          return;
        }
        res.setEncoding("utf8");
        res.on("data", (chunk: string) => {
          lineBuf += chunk;
          let nl = lineBuf.indexOf("\n");
          while (nl >= 0) {
            const line = lineBuf.slice(0, nl).trim();
            lineBuf = lineBuf.slice(nl + 1);
            if (line === "event: content_block_delta") {
              const now = performance.now();
              deltas += 1;
              if (deltas > 1) {
                interDeltaMs.push(now - lastDeltaAt);
              }
              lastDeltaAt = now;
            }
            nl = lineBuf.indexOf("\n");
          }
        });
        res.on("aborted", () => finishErr(new Error("Streaming response aborted mid-stream")));
        res.on("error", finishErr);
        res.on("end", () => {
          if (!res.complete) {
            finishErr(new Error("Streaming response ended incomplete"));
            return;
          }
          if (!settled) {
            settled = true;
            resolve({ deltas, interDeltaMs });
          }
        });
      },
    );

    req.on("error", finishErr);
    req.write(JSON.stringify({ model: "s2-mock", stream: true, expected: opts.expectedDeltas }));
    req.end();
  });
}

/**
 * Executes a real `x-s2-cut-short-after` probe through the streaming bridge and verifies
 * HTTP 200 + >= 1 delta observed before abrupt TCP reset (`aborted === true`, `cleanEnd === false`).
 */
export async function verifyBridgeCutShortReset(opts: {
  readonly baseUrl: string;
  readonly apiKey: string;
  readonly cutShortAfter?: number;
}): Promise<{
  readonly statusCode: number;
  readonly deltasObserved: number;
  readonly aborted: boolean;
  readonly cleanEnd: boolean;
  readonly verified: boolean;
}> {
  const cutAfter = opts.cutShortAfter ?? 3;
  return new Promise((resolve) => {
    const url = new URL("/v1/messages", opts.baseUrl);
    let settled = false;
    let statusCode = 0;
    let deltasObserved = 0;
    let lineBuf = "";
    const finish = (aborted: boolean, cleanEnd: boolean): void => {
      if (!settled) {
        settled = true;
        resolve({
          statusCode,
          deltasObserved,
          aborted,
          cleanEnd,
          verified: statusCode === 200 && deltasObserved >= 1 && aborted && !cleanEnd,
        });
      }
    };
    const req = http.request(
      {
        hostname: url.hostname,
        port: url.port ? Number(url.port) : undefined,
        path: url.pathname,
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": opts.apiKey,
          "x-s2-cut-short-after": String(cutAfter),
        },
      },
      (res) => {
        statusCode = res.statusCode ?? 0;
        res.setEncoding("utf8");
        res.on("data", (chunk: string) => {
          lineBuf += chunk;
          let nl = lineBuf.indexOf("\n");
          while (nl >= 0) {
            if (lineBuf.slice(0, nl).trim() === "event: content_block_delta") {
              deltasObserved += 1;
            }
            lineBuf = lineBuf.slice(nl + 1);
            nl = lineBuf.indexOf("\n");
          }
        });
        res.on("aborted", () => finish(true, false));
        res.on("error", () => finish(true, false));
        res.on("end", () => finish(!res.complete, res.complete));
      },
    );
    req.on("error", () => finish(true, false));
    req.write(JSON.stringify({ model: "s2-mock", stream: true }));
    req.end();
  });
}

export function summarizeStreamingArm(opts: {
  readonly bridgeKind: "socat" | "uds-native";
  readonly turnsCompleted: number;
  readonly expectedDeltasPerTurn: number;
  readonly directInterDeltaMs: readonly number[];
  readonly brokeredInterDeltaMs: readonly number[];
  readonly totalObservedBrokeredDeltas: number;
  readonly cutShortResetVerified: boolean;
}): StreamingArmMeasurement {
  const expectedTotal = opts.turnsCompleted * opts.expectedDeltasPerTurn;
  const droppedDeltas = Math.max(0, expectedTotal - opts.totalObservedBrokeredDeltas);
  const directP95Ms = computePercentile(opts.directInterDeltaMs, 95);
  const brokeredP95Ms = computePercentile(opts.brokeredInterDeltaMs, 95);
  const p50Ms = computePercentile(opts.brokeredInterDeltaMs, 50);
  const incP95Ms = brokeredP95Ms - directP95Ms;
  return {
    bridgeKind: opts.bridgeKind,
    turnsCompleted: opts.turnsCompleted,
    totalDeltas: opts.totalObservedBrokeredDeltas,
    droppedDeltas,
    p50Ms,
    directP95Ms,
    brokeredP95Ms,
    incP95Ms,
    sampleMemory: false,
    cutShortResetVerified: opts.cutShortResetVerified,
  };
}
