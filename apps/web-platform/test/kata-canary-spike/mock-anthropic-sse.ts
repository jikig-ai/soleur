/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Local Synthetic Anthropic Messages
 * SSE Mock Server (`127.0.0.1:0`, zero real credentials, ADR-354 path contract).
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero outbound WAN traffic.
 */
import http, { type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";

/** Synthetic decoy key used exclusively with the local mock server (never a real credential). */
export const SYNTHETIC_DECOY_API_KEY = "sk-ant-s1b-synthetic-decoy-0000000000000000";

/** Hard cap on request bodies accepted by the local synthetic mock server (1 MiB). */
export const MAX_MOCK_REQUEST_BODY_BYTES = 1024 * 1024;

/** Allowlisted paths matching ADR-354 (`MODEL_RELAY_PATHS`). */
const ALLOWED_MODEL_PATHS = new Set<string>(["/v1/messages", "/v1/messages/count_tokens"]);

export type MockScenarioMode = "streaming_delta" | "tool_roundtrip";

export interface StreamingDeltaEmission {
  readonly index: number;
  readonly emittedEpochMs: number;
  readonly token: string;
}

export interface ToolRoundtripRecord {
  readonly requestCount: number;
  readonly toolUseDispatchedAtMs: number;
  readonly toolResultReceivedAtMs: number | null;
  readonly toolResultSnippet: string | null;
}

export interface MockAnthropicServerOptions {
  readonly deltaCount?: number;
  readonly deltaIntervalMs?: number;
  readonly toolCommand?: string;
}

export interface MockAnthropicServerHandle {
  readonly baseUrl: string;
  readonly port: number;
  readonly setMode: (mode: MockScenarioMode, overrides?: MockAnthropicServerOptions) => void;
  readonly getEmissions: () => readonly StreamingDeltaEmission[];
  readonly getToolRoundtrips: () => readonly ToolRoundtripRecord[];
  readonly getRequestCount: () => number;
  readonly resetMetrics: () => void;
  readonly close: () => Promise<void>;
}

interface ParsedMessageRequest {
  readonly model?: string;
  readonly stream?: boolean;
  readonly messages?: readonly {
    readonly role?: string;
    readonly content?: unknown;
  }[];
}

class PayloadTooLargeError extends Error {
  constructor() {
    super(`Mock request body exceeded ${MAX_MOCK_REQUEST_BODY_BYTES} bytes`);
    this.name = "PayloadTooLargeError";
  }
}

function readRequestBody(req: IncomingMessage, maxBytes = MAX_MOCK_REQUEST_BODY_BYTES): Promise<string> {
  return new Promise<string>((resolve, reject) => {
    const chunks: Buffer[] = [];
    let totalBytes = 0;
    let done = false;

    const fail = (err: Error): void => {
      if (done) return;
      done = true;
      reject(err);
    };

    req.on("data", (chunk: Buffer) => {
      if (done) return;
      totalBytes += chunk.length;
      if (totalBytes > maxBytes) {
        fail(new PayloadTooLargeError());
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => {
      if (done) return;
      done = true;
      resolve(Buffer.concat(chunks).toString("utf8"));
    });
    req.on("aborted", () => fail(new Error("request aborted")));
    req.on("error", (err) => fail(err));
  });
}

function writeSseEvent(res: ServerResponse, event: string, data: unknown): void {
  res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

function extractToolResultContent(parsed: ParsedMessageRequest): string | null {
  const messages = parsed.messages ?? [];
  for (let i = messages.length - 1; i >= 0; i -= 1) {
    const msg = messages[i];
    if (!msg || msg.role !== "user") continue;
    if (Array.isArray(msg.content)) {
      for (const block of msg.content) {
        if (
          block &&
          typeof block === "object" &&
          (block as { type?: unknown }).type === "tool_result"
        ) {
          const content = (block as { content?: unknown }).content;
          if (typeof content === "string") return content;
          return JSON.stringify(content ?? "");
        }
      }
    }
  }
  return null;
}

export async function startMockAnthropicSseServer(
  initialMode: MockScenarioMode = "streaming_delta",
  initialOpts: MockAnthropicServerOptions = {},
): Promise<MockAnthropicServerHandle> {
  let mode: MockScenarioMode = initialMode;
  let options: MockAnthropicServerOptions = { ...initialOpts };
  let requestCount = 0;
  let messageSeq = 0;
  let closing = false;
  const emissions: StreamingDeltaEmission[] = [];
  const toolRoundtrips: ToolRoundtripRecord[] = [];
  let activeToolRoundtrip: {
    requestCount: number;
    toolUseDispatchedAtMs: number;
    toolResultReceivedAtMs: number | null;
    toolResultSnippet: string | null;
  } | null = null;

  const activeCancelers = new Set<() => void>();

  const scheduleDelay = (ms: number): Promise<void> => {
    if (closing) return Promise.resolve();
    return new Promise<void>((resolve) => {
      let settled = false;
      const finish = (): void => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        activeCancelers.delete(finish);
        resolve();
      };
      const timer = setTimeout(finish, ms);
      timer.unref();
      activeCancelers.add(finish);
    });
  };

  const server: Server = http.createServer((req, res) => {
    void (async () => {
      const rawUrl = req.url ?? "/";
      const pathname = rawUrl.split("?")[0] ?? "/";

      if (req.method !== "POST" || !ALLOWED_MODEL_PATHS.has(pathname)) {
        res.statusCode = 404;
        res.setHeader("content-type", "application/json");
        res.end(
          JSON.stringify({
            type: "error",
            error: { type: "not_found_error", message: "Path not allowlisted" },
          }),
        );
        return;
      }

      // Fail-closed defense against accidental real-key or OAuth Bearer leakage:
      // require exact synthetic decoy key on x-api-key and reject any non-decoy Authorization header.
      const apiKeyHeader = req.headers["x-api-key"];
      const authHeader = req.headers.authorization;
      const decoyKeyOk = apiKeyHeader === SYNTHETIC_DECOY_API_KEY;
      const authHeaderBad =
        authHeader !== undefined && authHeader !== `Bearer ${SYNTHETIC_DECOY_API_KEY}`;
      if (!decoyKeyOk || authHeaderBad) {
        res.statusCode = 403;
        res.setHeader("content-type", "application/json");
        res.end(
          JSON.stringify({
            type: "error",
            error: {
              type: "permission_error",
              message: "Missing or non-decoy credential rejected by S1b synthetic mock",
            },
          }),
        );
        return;
      }

      let rawBody: string;
      try {
        rawBody = await readRequestBody(req);
      } catch (err) {
        if (err instanceof PayloadTooLargeError) {
          res.statusCode = 413;
          res.setHeader("content-type", "application/json");
          res.end(
            JSON.stringify({
              type: "error",
              error: { type: "invalid_request_error", message: "Payload too large" },
            }),
          );
          req.destroy();
          return;
        }
        return;
      }

      let parsed: ParsedMessageRequest = {};
      try {
        parsed = JSON.parse(rawBody) as ParsedMessageRequest;
      } catch {
        res.statusCode = 400;
        res.setHeader("content-type", "application/json");
        res.end(
          JSON.stringify({
            type: "error",
            error: { type: "invalid_request_error", message: "Invalid JSON" },
          }),
        );
        return;
      }

      if (pathname === "/v1/messages/count_tokens") {
        res.statusCode = 200;
        res.setHeader("content-type", "application/json");
        res.end(JSON.stringify({ input_tokens: 42 }));
        return;
      }

      requestCount += 1;
      messageSeq += 1;
      const msgId = `msg_s1b_${messageSeq}`;
      const model = parsed.model ?? "claude-sonnet-4-6";
      const wantsStream = parsed.stream !== false;

      if (!wantsStream) {
        res.statusCode = 200;
        res.setHeader("content-type", "application/json");
        res.end(
          JSON.stringify({
            id: msgId,
            type: "message",
            role: "assistant",
            model,
            content: [{ type: "text", text: "S1B_SYNC_OK" }],
            stop_reason: "end_turn",
            stop_sequence: null,
            usage: { input_tokens: 12, output_tokens: 4 },
          }),
        );
        return;
      }

      res.statusCode = 200;
      res.setHeader("content-type", "text/event-stream; charset=utf-8");
      res.setHeader("cache-control", "no-cache");
      res.setHeader("connection", "keep-alive");
      res.flushHeaders();

      if (mode === "tool_roundtrip") {
        const toolResult = extractToolResultContent(parsed);
        if (toolResult === null) {
          const toolUseId = `toolu_s1b_${messageSeq}`;
          const cmd =
            options.toolCommand ??
            'printf "S1B_TOOL_OK:%s" "$(uname -r)" > /workspace/s1b-tool-probe.txt && cat /workspace/s1b-tool-probe.txt';
          activeToolRoundtrip = {
            requestCount,
            toolUseDispatchedAtMs: Date.now(),
            toolResultReceivedAtMs: null,
            toolResultSnippet: null,
          };

          writeSseEvent(res, "message_start", {
            type: "message_start",
            message: {
              id: msgId,
              type: "message",
              role: "assistant",
              model,
              content: [],
              stop_reason: null,
              stop_sequence: null,
              usage: { input_tokens: 24, output_tokens: 1 },
            },
          });
          writeSseEvent(res, "content_block_start", {
            type: "content_block_start",
            index: 0,
            content_block: {
              type: "tool_use",
              id: toolUseId,
              name: "Bash",
              input: {},
            },
          });
          writeSseEvent(res, "content_block_delta", {
            type: "content_block_delta",
            index: 0,
            delta: {
              type: "input_json_delta",
              partial_json: JSON.stringify({ command: cmd }),
            },
          });
          writeSseEvent(res, "content_block_stop", {
            type: "content_block_stop",
            index: 0,
          });
          writeSseEvent(res, "message_delta", {
            type: "message_delta",
            delta: { stop_reason: "tool_use", stop_sequence: null },
            usage: { output_tokens: 18 },
          });
          writeSseEvent(res, "message_stop", { type: "message_stop" });
          res.end();
          return;
        }

        if (activeToolRoundtrip) {
          activeToolRoundtrip.toolResultReceivedAtMs = Date.now();
          activeToolRoundtrip.toolResultSnippet = toolResult.slice(0, 120);
          toolRoundtrips.push({ ...activeToolRoundtrip });
          activeToolRoundtrip = null;
        }

        writeSseEvent(res, "message_start", {
          type: "message_start",
          message: {
            id: msgId,
            type: "message",
            role: "assistant",
            model,
            content: [],
            stop_reason: null,
            stop_sequence: null,
            usage: { input_tokens: 48, output_tokens: 1 },
          },
        });
        writeSseEvent(res, "content_block_start", {
          type: "content_block_start",
          index: 0,
          content_block: { type: "text", text: "" },
        });
        writeSseEvent(res, "content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: { type: "text_delta", text: "S1B_TOOL_TURN_COMPLETE" },
        });
        writeSseEvent(res, "content_block_stop", { type: "content_block_stop", index: 0 });
        writeSseEvent(res, "message_delta", {
          type: "message_delta",
          delta: { stop_reason: "end_turn", stop_sequence: null },
          usage: { output_tokens: 8 },
        });
        writeSseEvent(res, "message_stop", { type: "message_stop" });
        res.end();
        return;
      }

      const deltaCount = options.deltaCount ?? 50;
      const deltaIntervalMs = options.deltaIntervalMs ?? 8;

      writeSseEvent(res, "message_start", {
        type: "message_start",
        message: {
          id: msgId,
          type: "message",
          role: "assistant",
          model,
          content: [],
          stop_reason: null,
          stop_sequence: null,
          usage: { input_tokens: 16, output_tokens: 1 },
        },
      });
      writeSseEvent(res, "content_block_start", {
        type: "content_block_start",
        index: 0,
        content_block: { type: "text", text: "" },
      });

      for (let i = 0; i < deltaCount; i += 1) {
        if (closing || res.destroyed || res.writableEnded) break;
        const emittedEpochMs = Date.now();
        const token = `[D${i}:${emittedEpochMs}] `;
        emissions.push({ index: i, emittedEpochMs, token });
        writeSseEvent(res, "content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: { type: "text_delta", text: token },
        });
        if (i + 1 < deltaCount && deltaIntervalMs > 0) {
          await scheduleDelay(deltaIntervalMs);
        }
      }

      if (!res.destroyed && !res.writableEnded) {
        if (!closing) {
          writeSseEvent(res, "content_block_stop", { type: "content_block_stop", index: 0 });
          writeSseEvent(res, "message_delta", {
            type: "message_delta",
            delta: { stop_reason: "end_turn", stop_sequence: null },
            usage: { output_tokens: deltaCount },
          });
          writeSseEvent(res, "message_stop", { type: "message_stop" });
        }
        res.end();
      }
    })().catch(() => {
      if (!res.headersSent) {
        res.statusCode = 500;
        res.end("internal mock error");
      } else if (!res.writableEnded) {
        res.end();
      }
    });
  });

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      server.removeListener("error", reject);
      resolve();
    });
  });

  const addr = server.address() as AddressInfo;
  const baseUrl = `http://127.0.0.1:${addr.port}`;

  return {
    baseUrl,
    port: addr.port,
    setMode(nextMode, overrides) {
      mode = nextMode;
      options = { ...options, ...overrides };
    },
    getEmissions() {
      return [...emissions];
    },
    getToolRoundtrips() {
      return [...toolRoundtrips];
    },
    getRequestCount() {
      return requestCount;
    },
    resetMetrics() {
      emissions.length = 0;
      toolRoundtrips.length = 0;
      activeToolRoundtrip = null;
      requestCount = 0;
    },
    async close() {
      closing = true;
      for (const cancel of [...activeCancelers]) {
        cancel();
      }
      activeCancelers.clear();
      const closePromise = new Promise<void>((resolve) => {
        server.close(() => resolve());
      });
      server.closeAllConnections?.();
      await closePromise;
    },
  };
}
