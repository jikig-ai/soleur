/**
 * Stage 0 Gate S0-OC (Ref #9773, Ref #9842, ADR-355) — Local Synthetic OpenAI-Compatible
 * SSE Mock Server (`127.0.0.1:0`, zero real credentials, zero WAN traffic).
 *
 * Drives real `/usr/local/bin/opencode` v2.5.1 via `@ai-sdk/openai-compatible` on
 * `POST /v1/chat/completions` and `POST /api/v1/chat/completions`:
 *   - Rejects any non-decoy Bearer key (`403`), non-allowlisted paths (`404`), and `> 1 MiB` (`413`).
 *   - Discriminates OpenCode's title-generation request (`tools=[]` or absent) from the live
 *     agent turn (`tools` containing `shell`).
 *   - Supports `streaming_delta` (paced `chat.completion.chunk` SSE deltas + `OC_STREAM_DONE`) and
 *     `tool_roundtrip` (`shell` `tool_calls` -> `role: "tool"` result -> `OC_TOOL_TURN_COMPLETE`).
 *
 * Strictly quarantined under `apps/web-platform/test/gvisor-canary-spike/`.
 * Zero production imports, zero real credentials, zero outbound WAN traffic.
 */
import http, { type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";

/** Synthetic decoy Bearer key used exclusively with the local mock server. */
export const SYNTHETIC_OPENROUTER_DECOY_KEY = "sk-or-v1-s0-synthetic-decoy-0000000000000000";

/** Hard cap on request bodies accepted by the local mock server (1 MiB). */
export const MAX_MOCK_OPENAI_BODY_BYTES = 1024 * 1024;

const ALLOWED_OPENAI_PATHS = new Set<string>([
  "/v1/chat/completions",
  "/api/v1/chat/completions",
]);

export type MockOpenAiMode = "streaming_delta" | "tool_roundtrip";

export interface OpenAiStreamingEmission {
  readonly index: number;
  readonly emittedEpochMs: number;
  readonly token: string;
}

export interface OpenAiToolRoundtripRecord {
  readonly requestCount: number;
  readonly toolCallId: string;
  readonly toolUseDispatchedAtMs: number;
  readonly toolResultReceivedAtMs: number | null;
  readonly toolResultSnippet: string | null;
}

export interface MockOpenAiServerOptions {
  readonly deltaCount?: number;
  readonly deltaIntervalMs?: number;
  readonly toolCommand?: string;
}

export interface MockOpenAiServerHandle {
  readonly baseUrl: string;
  readonly port: number;
  readonly setMode: (mode: MockOpenAiMode, overrides?: MockOpenAiServerOptions) => void;
  readonly getEmissions: () => readonly OpenAiStreamingEmission[];
  readonly getToolRoundtrips: () => readonly OpenAiToolRoundtripRecord[];
  readonly getRequestCount: () => number;
  readonly getTitleRequestCount: () => number;
  readonly resetMetrics: () => void;
  readonly close: () => Promise<void>;
}

interface ParsedChatMessage {
  readonly role?: string;
  readonly content?: unknown;
  readonly tool_call_id?: string;
}

interface ParsedChatRequest {
  readonly model?: string;
  readonly stream?: boolean;
  readonly tools?: readonly unknown[];
  readonly messages?: readonly ParsedChatMessage[];
}

class PayloadTooLargeError extends Error {
  constructor() {
    super(`Mock OpenAI request body exceeded ${MAX_MOCK_OPENAI_BODY_BYTES} bytes`);
    this.name = "PayloadTooLargeError";
  }
}

function readRequestBody(
  req: IncomingMessage,
  maxBytes = MAX_MOCK_OPENAI_BODY_BYTES,
): Promise<string> {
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

function writeSseData(res: ServerResponse, payload: unknown): void {
  res.write(`data: ${JSON.stringify(payload)}\n\n`);
}

function writeSseDone(res: ServerResponse): void {
  res.write("data: [DONE]\n\n");
}

function extractToolRoleContent(parsed: ParsedChatRequest): string | null {
  const messages = parsed.messages ?? [];
  for (let i = messages.length - 1; i >= 0; i -= 1) {
    const msg = messages[i];
    if (!msg || msg.role !== "tool") continue;
    if (typeof msg.content === "string") return msg.content;
    return JSON.stringify(msg.content ?? "");
  }
  return null;
}

function isTitleRequest(parsed: ParsedChatRequest): boolean {
  const tools = parsed.tools;
  return !Array.isArray(tools) || tools.length === 0;
}

function isAuthorizedDecoy(req: IncomingMessage): boolean {
  const authHeader = req.headers.authorization;
  if (typeof authHeader !== "string") return false;
  return authHeader === `Bearer ${SYNTHETIC_OPENROUTER_DECOY_KEY}`;
}

export async function startMockOpenAiSseServer(
  initialOptions: MockOpenAiServerOptions = {},
): Promise<MockOpenAiServerHandle> {
  let mode: MockOpenAiMode = "streaming_delta";
  let deltaCount = initialOptions.deltaCount ?? 15;
  let deltaIntervalMs = initialOptions.deltaIntervalMs ?? 5;
  let toolCommand = initialOptions.toolCommand ?? "echo OPENCODE_RUNSC_TOOL_OK:$(uname -r)";

  let requestCount = 0;
  let titleRequestCount = 0;
  let emissions: OpenAiStreamingEmission[] = [];
  let toolRoundtrips: OpenAiToolRoundtripRecord[] = [];
  let activePendingTool: {
    requestCount: number;
    toolCallId: string;
    toolUseDispatchedAtMs: number;
  } | null = null;

  let closing = false;
  const activeCancelers = new Set<() => void>();
  const activeResponses = new Set<ServerResponse>();

  const cancelableDelay = (ms: number, res: ServerResponse): Promise<boolean> => {
    if (closing || res.destroyed) return Promise.resolve(false);
    return new Promise<boolean>((resolve) => {
      let settled = false;
      const cleanup = (): void => {
        activeCancelers.delete(cancel);
        res.off("close", cancel);
      };
      const cancel = (): void => {
        if (settled) return;
        settled = true;
        clearTimeout(t);
        cleanup();
        resolve(false);
      };
      const t = setTimeout(() => {
        if (settled) return;
        settled = true;
        cleanup();
        resolve(!closing && !res.destroyed);
      }, ms);
      t.unref();
      activeCancelers.add(cancel);
      res.once("close", cancel);
    });
  };

  const safeEndJson = (res: ServerResponse, status: number, payload: unknown): void => {
    if (res.destroyed || res.writableEnded) return;
    if (!res.headersSent) {
      res.writeHead(status, { "content-type": "application/json" });
    }
    res.end(JSON.stringify(payload));
  };

  const handleRequest = async (req: IncomingMessage, res: ServerResponse): Promise<void> => {
    activeResponses.add(res);
    res.on("close", () => {
      activeResponses.delete(res);
    });

    const pathname = (req.url ?? "/").split("?")[0];
    if (req.method !== "POST" || !ALLOWED_OPENAI_PATHS.has(pathname)) {
      safeEndJson(res, 404, { error: { message: "not_found" } });
      return;
    }

    if (!isAuthorizedDecoy(req)) {
      safeEndJson(res, 403, { error: { message: "invalid_decoy_authorization" } });
      return;
    }

    let rawBody: string;
    try {
      rawBody = await readRequestBody(req);
    } catch (err) {
      if (err instanceof PayloadTooLargeError) {
        safeEndJson(res, 413, { error: { message: "payload_too_large" } });
        req.destroy();
        return;
      }
      safeEndJson(res, 400, { error: { message: "body_read_failed" } });
      return;
    }

    let parsedRaw: unknown;
    try {
      parsedRaw = JSON.parse(rawBody);
    } catch {
      safeEndJson(res, 400, { error: { message: "invalid_json" } });
      return;
    }
    if (!parsedRaw || typeof parsedRaw !== "object" || Array.isArray(parsedRaw)) {
      safeEndJson(res, 400, { error: { message: "invalid_json_object" } });
      return;
    }
    const parsed = parsedRaw as ParsedChatRequest;

    requestCount += 1;
    const reqNum = requestCount;
    const model = parsed.model ?? "mistralai/mistral-5-flash";
    const created = Math.floor(Date.now() / 1000);
    const completionId = `chatcmpl_s0_oc_${reqNum}`;

    // Handle OpenCode's lightweight title-generation request (tools=[]) without affecting metrics.
    if (isTitleRequest(parsed)) {
      titleRequestCount += 1;
      if (parsed.stream === false) {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(
          JSON.stringify({
            id: completionId,
            object: "chat.completion",
            created,
            model,
            choices: [
              {
                index: 0,
                message: { role: "assistant", content: "S0-OC Probe" },
                finish_reason: "stop",
              },
            ],
            usage: { prompt_tokens: 10, completion_tokens: 4, total_tokens: 14 },
          }),
        );
        return;
      }
      res.writeHead(200, {
        "content-type": "text/event-stream",
        "cache-control": "no-cache",
        connection: "keep-alive",
      });
      writeSseData(res, {
        id: completionId,
        object: "chat.completion.chunk",
        created,
        model,
        choices: [{ index: 0, delta: { role: "assistant", content: "S0-OC Probe" }, finish_reason: null }],
      });
      writeSseData(res, {
        id: completionId,
        object: "chat.completion.chunk",
        created,
        model,
        choices: [{ index: 0, delta: {}, finish_reason: "stop" }],
        usage: { prompt_tokens: 10, completion_tokens: 4, total_tokens: 14 },
      });
      writeSseDone(res);
      res.end();
      return;
    }

    res.writeHead(200, {
      "content-type": "text/event-stream",
      "cache-control": "no-cache",
      connection: "keep-alive",
    });

    if (mode === "tool_roundtrip") {
      const toolResult = extractToolRoleContent(parsed);
      if (toolResult === null) {
        const toolCallId = `call_oc_${reqNum}`;
        const dispatchedAt = Date.now();
        activePendingTool = {
          requestCount: reqNum,
          toolCallId,
          toolUseDispatchedAtMs: dispatchedAt,
        };
        const argsJson = JSON.stringify({
          command: toolCommand,
          description: "S0-OC gVisor shell probe",
        });

        writeSseData(res, {
          id: completionId,
          object: "chat.completion.chunk",
          created,
          model,
          choices: [
            {
              index: 0,
              delta: {
                role: "assistant",
                content: null,
                tool_calls: [
                  {
                    index: 0,
                    id: toolCallId,
                    type: "function",
                    function: { name: "shell", arguments: "" },
                  },
                ],
              },
              finish_reason: null,
            },
          ],
        });
        writeSseData(res, {
          id: completionId,
          object: "chat.completion.chunk",
          created,
          model,
          choices: [
            {
              index: 0,
              delta: {
                tool_calls: [
                  {
                    index: 0,
                    function: { arguments: argsJson },
                  },
                ],
              },
              finish_reason: null,
            },
          ],
        });
        writeSseData(res, {
          id: completionId,
          object: "chat.completion.chunk",
          created,
          model,
          choices: [{ index: 0, delta: {}, finish_reason: "tool_calls" }],
          usage: { prompt_tokens: 32, completion_tokens: 18, total_tokens: 50 },
        });
        writeSseDone(res);
        res.end();
        return;
      }

      // Second request in tool_roundtrip carries role: "tool" result
      const receivedAt = Date.now();
      if (activePendingTool) {
        toolRoundtrips.push({
          requestCount: activePendingTool.requestCount,
          toolCallId: activePendingTool.toolCallId,
          toolUseDispatchedAtMs: activePendingTool.toolUseDispatchedAtMs,
          toolResultReceivedAtMs: receivedAt,
          toolResultSnippet: toolResult.slice(0, 240),
        });
        activePendingTool = null;
      }
      writeSseData(res, {
        id: completionId,
        object: "chat.completion.chunk",
        created,
        model,
        choices: [
          {
            index: 0,
            delta: { role: "assistant", content: "OC_TOOL_TURN_COMPLETE" },
            finish_reason: null,
          },
        ],
      });
      writeSseData(res, {
        id: completionId,
        object: "chat.completion.chunk",
        created,
        model,
        choices: [{ index: 0, delta: {}, finish_reason: "stop" }],
        usage: { prompt_tokens: 48, completion_tokens: 8, total_tokens: 56 },
      });
      writeSseDone(res);
      res.end();
      return;
    }

    // streaming_delta mode: emit paced chat.completion.chunk deltas
    writeSseData(res, {
      id: completionId,
      object: "chat.completion.chunk",
      created,
      model,
      choices: [{ index: 0, delta: { role: "assistant", content: "" }, finish_reason: null }],
    });

    for (let i = 0; i < deltaCount; i += 1) {
      if (closing || res.destroyed) return;
      if (i > 0 && deltaIntervalMs > 0) {
        const cont = await cancelableDelay(deltaIntervalMs, res);
        if (!cont || res.destroyed) return;
      }
      const emittedEpochMs = Date.now();
      const token = `[D${i}:${emittedEpochMs}] `;
      emissions.push({ index: i, emittedEpochMs, token });
      writeSseData(res, {
        id: completionId,
        object: "chat.completion.chunk",
        created,
        model,
        choices: [{ index: 0, delta: { content: token }, finish_reason: null }],
      });
    }

    if (closing || res.destroyed) return;
    writeSseData(res, {
      id: completionId,
      object: "chat.completion.chunk",
      created,
      model,
      choices: [{ index: 0, delta: { content: "OC_STREAM_DONE" }, finish_reason: null }],
    });
    writeSseData(res, {
      id: completionId,
      object: "chat.completion.chunk",
      created,
      model,
      choices: [{ index: 0, delta: {}, finish_reason: "stop" }],
      usage: { prompt_tokens: 24, completion_tokens: deltaCount + 4, total_tokens: deltaCount + 28 },
    });
    writeSseDone(res);
    res.end();
  };

  const server: Server = http.createServer((req, res) => {
    void handleRequest(req, res).catch(() => {
      if (!res.destroyed && !res.writableEnded) {
        try {
          res.destroy();
        } catch {
          /* best-effort shutdown */
        }
      }
    });
  });

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      server.off("error", reject);
      resolve();
    });
  });

  const addr = server.address();
  if (!addr || typeof addr === "string") {
    throw new Error("Mock OpenAI server did not bind to an IPv4 AddressInfo socket");
  }
  const port = (addr as AddressInfo).port;
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    baseUrl,
    port,
    setMode(nextMode: MockOpenAiMode, overrides?: MockOpenAiServerOptions): void {
      mode = nextMode;
      if (overrides?.deltaCount !== undefined) deltaCount = overrides.deltaCount;
      if (overrides?.deltaIntervalMs !== undefined) deltaIntervalMs = overrides.deltaIntervalMs;
      if (overrides?.toolCommand !== undefined) toolCommand = overrides.toolCommand;
      activePendingTool = null;
    },
    getEmissions(): readonly OpenAiStreamingEmission[] {
      return [...emissions];
    },
    getToolRoundtrips(): readonly OpenAiToolRoundtripRecord[] {
      return [...toolRoundtrips];
    },
    getRequestCount(): number {
      return requestCount;
    },
    getTitleRequestCount(): number {
      return titleRequestCount;
    },
    resetMetrics(): void {
      requestCount = 0;
      titleRequestCount = 0;
      emissions = [];
      toolRoundtrips = [];
      activePendingTool = null;
    },
    async close(): Promise<void> {
      closing = true;
      for (const cancel of [...activeCancelers]) {
        cancel();
      }
      activeCancelers.clear();
      for (const res of activeResponses) {
        try {
          res.destroy();
        } catch {
          /* best-effort shutdown */
        }
      }
      activeResponses.clear();
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
        if (typeof server.closeAllConnections === "function") {
          server.closeAllConnections();
        }
      });
    },
  };
}
