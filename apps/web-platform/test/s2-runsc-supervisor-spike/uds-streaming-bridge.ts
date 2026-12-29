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
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { performance } from "node:perf_hooks";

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

const agent = new http.Agent({
  keepAlive: true,
  maxSockets: 8,
  keepAliveMsecs: 15000,
});

const server = http.createServer((req, res) => {
  if (req.socket) {
    req.socket.setNoDelay(true);
  }
  const headers = Object.assign({}, req.headers);
  delete headers.host;
  headers.host = "localhost";
  headers.connection = "keep-alive";

  const proxyReq = http.request(
    {
      socketPath,
      method: req.method,
      path: req.url,
      headers,
      agent,
    },
    (proxyRes) => {
      if (proxyRes.socket) {
        proxyRes.socket.setNoDelay(true);
      }
      res.writeHead(proxyRes.statusCode || 502, proxyRes.headers);
      res.flushHeaders();

      let finished = false;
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
        if (!finished) {
          res.write(chunk);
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

  proxyReq.on("error", () => {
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
  const scriptPath = path.join(opts.workDir, `s2-uds-bridge-${process.pid}-${Date.now()}.cjs`);
  const readyPath = path.join(opts.workDir, `s2-uds-bridge-${process.pid}-${Date.now()}.ready`);
  fs.writeFileSync(scriptPath, buildInSandboxUdsBridgeScript(), { mode: 0o600 });

  const child: ChildProcess = spawn(process.execPath, [scriptPath, opts.socketPath, readyPath], {
    stdio: ["ignore", "pipe", "pipe"],
  });

  let stderrTail = "";
  child.stderr?.setEncoding("utf8");
  child.stderr?.on("data", (chunk: string) => {
    stderrTail = (stderrTail + chunk).slice(-1024);
  });

  const timeoutMs = opts.readyTimeoutMs ?? 5_000;
  const deadline = Date.now() + timeoutMs;
  let port = 0;

  while (Date.now() < deadline) {
    if (child.exitCode !== null) {
      throw new Error(`UDS bridge exited early (code=${child.exitCode}): ${stderrTail}`);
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
    child.kill("SIGKILL");
    throw new Error(`Timed out waiting for UDS bridge ready file after ${timeoutMs} ms: ${stderrTail}`);
  }

  return {
    port,
    baseUrl: `http://127.0.0.1:${port}`,
    pid: child.pid ?? 0,
    scriptPath,
    readyPath,
    async close(): Promise<void> {
      if (child.exitCode === null) {
        await new Promise<void>((resolve) => {
          const timer = setTimeout(() => {
            if (child.exitCode === null) child.kill("SIGKILL");
          }, 1_500);
          timer.unref();
          child.once("exit", () => {
            clearTimeout(timer);
            resolve();
          });
          child.kill("SIGTERM");
        });
      }
      fs.rmSync(scriptPath, { force: true });
      fs.rmSync(readyPath, { force: true });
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

    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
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
          if (req.socket && typeof req.socket.resetAndDestroy === "function") {
            req.socket.resetAndDestroy();
          } else {
            req.socket?.destroy();
          }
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
      await new Promise<void>((resolve) => server.close(() => resolve()));
    },
  };
}

export interface UdsModelBrokerHandle {
  readonly socketPath: string;
  readonly swapsPerformed: () => number;
  close(): Promise<void>;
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
  const agent = new http.Agent({ keepAlive: true, maxSockets: 8 });
  let swaps = 0;

  if (fs.existsSync(opts.socketPath)) {
    fs.rmSync(opts.socketPath, { force: true });
  }

  const server = http.createServer((req, res) => {
    if (req.socket) req.socket.setNoDelay(true);
    const headers: http.OutgoingHttpHeaders = { ...req.headers };
    delete headers.host;
    headers.host = upstreamUrl.host;

    if (opts.placeholderKey && opts.injectedDecoyKey) {
      if (req.headers["x-api-key"] === opts.placeholderKey) {
        headers["x-api-key"] = opts.injectedDecoyKey;
        swaps += 1;
      }
    }

    const proxyReq = http.request(
      {
        hostname: upstreamUrl.hostname,
        port: Number(upstreamUrl.port),
        method: req.method,
        path: req.url,
        headers,
        agent,
      },
      (proxyRes) => {
        if (proxyRes.socket) proxyRes.socket.setNoDelay(true);
        res.writeHead(proxyRes.statusCode ?? 502, proxyRes.headers);
        res.flushHeaders();

        let finished = false;
        const failReset = (): void => {
          if (finished) return;
          finished = true;
          req.socket?.destroy();
        };

        proxyRes.on("data", (chunk: Buffer) => {
          if (!finished) res.write(chunk);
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

    proxyReq.on("error", () => {
      if (!res.headersSent) {
        res.writeHead(502, { "content-type": "application/json" });
        res.end(JSON.stringify({ error: "broker_upstream_error" }));
      } else {
        req.socket?.destroy();
      }
    });

    req.pipe(proxyReq);
  });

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

function computePercentile(values: readonly number[], pct: number): number {
  if (values.length === 0) return Number.NaN;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil((pct / 100) * sorted.length) - 1));
  return sorted[idx];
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

    const req = http.request(
      {
        hostname: url.hostname,
        port: Number(url.port),
        path: url.pathname,
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": opts.apiKey,
        },
      },
      (res) => {
        if (res.statusCode !== 200) {
          reject(new Error(`Unexpected HTTP ${res.statusCode} from streaming endpoint`));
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
        res.on("error", reject);
        res.on("end", () => resolve({ deltas, interDeltaMs }));
      },
    );

    req.on("error", reject);
    req.write(JSON.stringify({ model: "s2-mock", stream: true, expected: opts.expectedDeltas }));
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
