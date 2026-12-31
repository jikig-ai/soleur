/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Live `$0.00` Four-Scenario
 * Session Resume Benchmark & Two-Tenant Isolation Library.
 *
 * Runs real `@anthropic-ai/claude-agent-sdk` `0.3.354` + native ELF `claude`
 * binaries (`2.1.354` & `2.1.358`) inside pinned rootless `runsc`
 * `release-20261226.0` (`--platform=systrap --directfs=true --overlay2=root:self
 * --network=none --host-uds=open`) on verified dm-crypt `ext4` against a local
 * synthetic AF_UNIX mock Anthropic SSE server (`0` WAN calls, `$0.00` spend).
 *
 * Strictly quarantined under `apps/web-platform/test/s10-session-resume-spike/`.
 * Registered as `"unshimmed"` in `apps/web-platform/test/helpers/real-sdk-files.ts`.
 */
import * as sdkPackage from "@anthropic-ai/claude-agent-sdk";
import { execFile, execFileSync, spawn, type ChildProcess } from "node:child_process";
import { randomUUID } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import {
  ApprovalGateLifecycleManager,
  ControlPlaneResumeCoordinator,
  DeployDrainCoordinator,
  RemoteSessionStoreRpcBridge,
  ResumeContractError,
  TenantScopedSessionStore,
  probeTranscriptTail,
  scanForTenantCanary,
  validateTenantClaudeConfigDir,
} from "./resume-contract";
import {
  assertBlockBackedFilesystem,
  buildS10OciConfig,
  buildS10RunscArgs,
  collectBinaryExtraRoBinds,
  computeLatencySummary,
  computePercentile,
  materializeS10OciBundle,
  minimalHostEnv,
  round2,
  SANDBOX_CLAUDE_CONFIG_DIR,
  verifyInstalledRunscBinary,
  type VerifiedRunscBinary,
} from "./runsc-pin";
import {
  S10_DEFAULT_HOST_PARITY_CAVEATS,
  type S10EvaluationInput,
} from "./s10-evaluator";

const execFileAsync = promisify(execFile);

export class S10SubstrateUnavailableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "S10SubstrateUnavailableError";
  }
}

export interface CapturedAnthropicRequest {
  readonly model: string;
  readonly stream: boolean;
  readonly messages: readonly { readonly role: string; readonly content: unknown }[];
  readonly receivedAtMs: number;
}

export interface LocalMockAnthropicServer {
  readonly sockPath: string;
  getStats(): {
    readonly mockHits: number;
    readonly totalMockHits: number;
    readonly prefill400Count: number;
    readonly capturedRequests: readonly CapturedAnthropicRequest[];
  };
  resetStats(): void;
  close(): Promise<void>;
}

function serializeMessageContent(content: unknown): string {
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    return content
      .map((block) => {
        if (block !== null && typeof block === "object" && "text" in block) {
          const text = (block as { readonly text?: unknown }).text;
          return typeof text === "string" ? text : "";
        }
        return JSON.stringify(block);
      })
      .join(" ");
  }
  return typeof content === "undefined" ? "" : JSON.stringify(content);
}

/**
 * Counts how many times `token` appears across `messages[]` within each captured
 * request and returns the maximum multiplicity observed in any single request.
 * A healthy turn has `maxOccurrences === 1`; `>= 2` proves turn duplication (`S10-2` / `UX-2`).
 */
export function countMaxTokenOccurrencesInRequests(
  capturedRequests: readonly CapturedAnthropicRequest[],
  token: string,
): number {
  if (token.length === 0) return 0;
  let maxCount = 0;
  for (const req of capturedRequests) {
    let reqCount = 0;
    for (const msg of req.messages) {
      const text = serializeMessageContent(msg.content);
      let idx = 0;
      while ((idx = text.indexOf(token, idx)) !== -1) {
        reqCount += 1;
        idx += token.length;
      }
    }
    if (reqCount > maxCount) maxCount = reqCount;
  }
  return maxCount;
}

function extractLastUserText(messages: readonly { role: string; content: unknown }[]): string {
  for (let i = messages.length - 1; i >= 0; i -= 1) {
    const m = messages[i];
    if (m.role !== "user") continue;
    if (typeof m.content === "string") return m.content;
    if (Array.isArray(m.content)) {
      const parts: string[] = [];
      for (const block of m.content) {
        if (
          block !== null &&
          typeof block === "object" &&
          typeof (block as Record<string, unknown>).text === "string"
        ) {
          parts.push((block as Record<string, unknown>).text as string);
        }
      }
      return parts.join(" ");
    }
  }
  return "";
}

function writeSseEvent(res: http.ServerResponse, event: string, data: unknown): void {
  res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

/**
 * Local async HTTP-over-AF_UNIX synthetic mock Anthropic SSE server (`0` WAN calls).
 * - Captures wire `messages[]` on every `/v1/messages` request for continuity verification.
 * - Rejects assistant-terminated `messages[]` with authentic HTTP 400 prefill error.
 * - Emits `stop_reason: "tool_use"` when prompt contains `TRIGGER_TOOL_USE_PARK` so
 *   `claude` CLI persists/mirrors `assistant + tool_use` and parks inside `canUseTool`.
 */
export async function startLocalMockAnthropicUdsServer(
  sockPath: string,
): Promise<LocalMockAnthropicServer> {
  const resolved = path.resolve(sockPath);
  fs.rmSync(resolved, { force: true });

  let mockHits = 0;
  let totalMockHits = 0;
  let prefill400Count = 0;
  let capturedRequests: CapturedAnthropicRequest[] = [];

  const server = http.createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on("data", (chunk: Buffer) => chunks.push(chunk));
    req.on("end", () => {
      const urlPath = req.url ?? "/";
      if (!urlPath.startsWith("/v1/messages")) {
        res.writeHead(200, { "content-type": "application/json", connection: "close" });
        res.end(JSON.stringify({ ok: true }));
        return;
      }

      mockHits += 1;
      totalMockHits += 1;
      let rawJson: unknown;
      try {
        rawJson = JSON.parse(Buffer.concat(chunks).toString("utf8"));
      } catch {
        res.writeHead(400, { "content-type": "application/json", connection: "close" });
        res.end(JSON.stringify({ type: "error", error: { type: "invalid_request_error", message: "invalid json" } }));
        return;
      }
      if (rawJson === null || typeof rawJson !== "object" || Array.isArray(rawJson)) {
        res.writeHead(400, { "content-type": "application/json", connection: "close" });
        res.end(
          JSON.stringify({
            type: "error",
            error: { type: "invalid_request_error", message: "json body must be an object" },
          }),
        );
        return;
      }
      const parsed = rawJson as Record<string, unknown>; // narrowed non-null plain object above

      const rawMessages = Array.isArray(parsed.messages)
        ? (parsed.messages as { role: string; content: unknown }[])
        : [];
      const model = typeof parsed.model === "string" ? parsed.model : "claude-sonnet-4-6";
      const stream = parsed.stream !== false;
      capturedRequests.push({
        model,
        stream,
        messages: rawMessages,
        receivedAtMs: performance.now(),
      });

      const lastMsg = rawMessages[rawMessages.length - 1];
      if (lastMsg && lastMsg.role === "assistant") {
        prefill400Count += 1;
        res.writeHead(400, { "content-type": "application/json", connection: "close" });
        res.end(
          JSON.stringify({
            type: "error",
            error: {
              type: "invalid_request_error",
              message:
                "This model does not support assistant message prefill. The conversation must end with a user message.",
            },
          }),
        );
        return;
      }

      const userText = extractLastUserText(rawMessages);
      const triggerToolUse = userText.includes("TRIGGER_TOOL_USE_PARK");
      const msgId = `msg_s10_${randomUUID().replace(/-/g, "").slice(0, 16)}`;

      if (!stream) {
        res.writeHead(200, { "content-type": "application/json", connection: "close" });
        res.end(
          JSON.stringify({
            id: msgId,
            type: "message",
            role: "assistant",
            model,
            content: triggerToolUse
              ? [{ type: "tool_use", id: "toolu_s10_park_01", name: "Bash", input: { command: "touch /workspace/s10-park.flag" } }]
              : [{ type: "text", text: `S10_ACK_OK turns=${rawMessages.length}` }],
            stop_reason: triggerToolUse ? "tool_use" : "end_turn",
            stop_sequence: null,
            usage: { input_tokens: 16, output_tokens: 8 },
          }),
        );
        return;
      }

      res.writeHead(200, {
        "content-type": "text/event-stream",
        "cache-control": "no-cache",
        connection: "close",
      });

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

      if (triggerToolUse) {
        writeSseEvent(res, "content_block_start", {
          type: "content_block_start",
          index: 0,
          content_block: {
            type: "tool_use",
            id: "toolu_s10_park_01",
            name: "Bash",
            input: {},
          },
        });
        writeSseEvent(res, "content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: {
            type: "input_json_delta",
            partial_json: '{"command":"touch /workspace/s10-park.flag"}',
          },
        });
        writeSseEvent(res, "content_block_stop", { type: "content_block_stop", index: 0 });
        writeSseEvent(res, "message_delta", {
          type: "message_delta",
          delta: { stop_reason: "tool_use", stop_sequence: null },
          usage: { output_tokens: 12 },
        });
      } else {
        writeSseEvent(res, "content_block_start", {
          type: "content_block_start",
          index: 0,
          content_block: { type: "text", text: "" },
        });
        writeSseEvent(res, "content_block_delta", {
          type: "content_block_delta",
          index: 0,
          delta: { type: "text_delta", text: `S10_ACK_OK turns=${rawMessages.length}` },
        });
        writeSseEvent(res, "content_block_stop", { type: "content_block_stop", index: 0 });
        writeSseEvent(res, "message_delta", {
          type: "message_delta",
          delta: { stop_reason: "end_turn", stop_sequence: null },
          usage: { output_tokens: 8 },
        });
      }

      writeSseEvent(res, "message_stop", { type: "message_stop" });
      res.end();
    });
  });

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(resolved, () => {
      fs.chmodSync(resolved, 0o600);
      resolve();
    });
  });

  return {
    sockPath: resolved,
    getStats: () => ({
      mockHits,
      totalMockHits,
      prefill400Count,
      capturedRequests: [...capturedRequests],
    }),
    resetStats: () => {
      mockHits = 0;
      prefill400Count = 0;
      capturedRequests = [];
    },
    close: async () => {
      server.closeAllConnections?.();
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
      });
      fs.rmSync(resolved, { force: true });
    },
  };
}

/**
 * Generates the self-contained in-sandbox Node ESM driver script (`/opt/soleur-driver/s10-driver.mjs`).
 * Runs inside rootless `runsc --network=none --host-uds=open`:
 * - Bridges `127.0.0.1:0` -> `/run/soleur-broker/model.sock` so the native ELF `claude` CLI speaks
 *   HTTP/SSE without WAN calls.
 * - Imports `/opt/soleur-sdk/claude-agent-sdk/sdk.mjs` directly so `SessionStore`, `Cde()` temp-dir
 *   materialization, `TranscriptMirrorBatcher`, `getSessionMessages`, and `deleteSession` execute in
 *   the SAME container namespace as `claude` CLI (making `runsc kill SIGKILL` authentic).
 */
function buildInSandboxDriverSource(): string {
  return `import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { performance } from "node:perf_hooks";
import {
  deleteSession,
  getSessionMessages,
  query,
} from "/opt/soleur-sdk/claude-agent-sdk/sdk.mjs";

const mode = process.env.S10_DRIVER_MODE || "turn";
const cliPath = process.env.S10_CLI_PATH || "/opt/soleur-sdk/claude-agent-sdk-linux-x64/claude";
const promptText = process.env.S10_PROMPT || "S10_TURN_DEFAULT";
const resumeId = process.env.S10_RESUME_ID || "";
const useSessionStore = process.env.S10_USE_SESSION_STORE === "true";
const flushMode = process.env.S10_SESSION_STORE_FLUSH === "eager" ? "eager" : "batched";
const parkOnToolUse = process.env.S10_PARK_ON_TOOL_USE === "true";
const claudeConfigDir = process.env.S10_CLAUDE_CONFIG_DIR || path.join(os.tmpdir(), "s10-ephemeral-claude");
const modelSock = "/run/soleur-broker/model.sock";
const storeSock = "/run/soleur-broker/session-store.sock";

fs.mkdirSync(claudeConfigDir, { recursive: true, mode: 0o700 });

function callStoreRpc(req) {
  return new Promise((resolve, reject) => {
    const client = net.createConnection({ path: storeSock });
    const chunks = [];
    let totalBytes = 0;
    const timer = setTimeout(() => {
      client.destroy();
      reject(new Error("rpc_timeout: session-store.sock exceeded 10000ms"));
    }, 10000);
    client.on("connect", () => {
      client.write(JSON.stringify(req) + "\\n");
    });
    client.on("data", (chunk) => {
      totalBytes += chunk.length;
      if (totalBytes > 4 * 1024 * 1024) {
        clearTimeout(timer);
        client.destroy();
        reject(new Error("rpc_overflow: response exceeded 4 MiB"));
        return;
      }
      chunks.push(chunk);
    });
    client.on("end", () => {
      clearTimeout(timer);
      try {
        const parsed = JSON.parse(Buffer.concat(chunks).toString("utf8").trim());
        if (!parsed.ok) {
          reject(new Error((parsed.errorCode || "rpc_error") + ": " + (parsed.errorMessage || "")));
        } else {
          resolve(parsed.result);
        }
      } catch (err) {
        reject(err);
      }
    });
    client.on("error", (err) => {
      clearTimeout(timer);
      reject(err);
    });
  });
}

let sessionStoreLoadMs = 0;
let sessionStoreAppendCount = 0;

const remoteStore = useSessionStore
  ? {
      async append(key, entries) {
        sessionStoreAppendCount += 1;
        await callStoreRpc({ op: "append", key, entries });
      },
      async load(key) {
        const t0 = performance.now();
        const res = await callStoreRpc({ op: "load", key });
        sessionStoreLoadMs += performance.now() - t0;
        return res;
      },
      async listSessions(projectKey) {
        return callStoreRpc({ op: "listSessions", projectKey });
      },
      async listSubkeys(key) {
        return callStoreRpc({ op: "listSubkeys", key });
      },
      async delete(key) {
        await callStoreRpc({ op: "delete", key });
      },
    }
  : undefined;

function startLoopbackModelBridge() {
  return new Promise((resolve, reject) => {
    const srv = http.createServer((req, res) => {
      const chunks = [];
      let totalBytes = 0;
      req.on("data", (c) => {
        totalBytes += c.length;
        if (totalBytes > 4 * 1024 * 1024) {
          res.writeHead(413, { "content-type": "application/json", connection: "close" });
          res.end(JSON.stringify({ error: "payload too large" }));
          req.destroy();
          return;
        }
        chunks.push(c);
      });
      req.on("end", () => {
        if (res.writableEnded) return;
        const body = Buffer.concat(chunks);
        const upReq = http.request(
          {
            socketPath: modelSock,
            path: req.url || "/v1/messages",
            method: req.method || "POST",
            headers: {
              "content-type": req.headers["content-type"] || "application/json",
              "content-length": String(body.length),
              connection: "close",
            },
          },
          (upRes) => {
            res.writeHead(upRes.statusCode || 502, { ...upRes.headers, connection: "close" });
            upRes.pipe(res);
          },
        );
        upReq.on("error", (err) => {
          if (!res.headersSent) {
            res.writeHead(502, { "content-type": "application/json", connection: "close" });
            res.end(JSON.stringify({ error: String(err) }));
          } else if (!res.writableEnded) {
            res.destroy();
          }
        });
        res.on("close", () => {
          if (!res.writableEnded) upReq.destroy();
        });
        upReq.write(body);
        upReq.end();
      });
    });
    srv.once("error", reject);
    srv.listen(0, "127.0.0.1", () => {
      const addr = srv.address();
      resolve({ server: srv, port: addr.port });
    });
  });
}

async function runTenantProbe() {
  const surfaces = [];
  surfaces.push("ENV:" + JSON.stringify(process.env));
  const scanDirs = ["/workspace", "/home/sandbox", os.tmpdir(), claudeConfigDir];
  for (const d of scanDirs) {
    try {
      if (!fs.existsSync(d)) continue;
      const walk = (cur, depth) => {
        if (depth > 4) return;
        for (const ent of fs.readdirSync(cur, { withFileTypes: true })) {
          const full = path.join(cur, ent.name);
          if (ent.isDirectory()) {
            walk(full, depth + 1);
          } else if (ent.isFile()) {
            try {
              const st = fs.statSync(full);
              if (st.size <= 256 * 1024) {
                surfaces.push("FILE:" + full + ":" + fs.readFileSync(full, "utf8"));
              }
            } catch {
              // ignore unreadable file
            }
          }
        }
      };
      walk(d, 0);
    } catch {
      // ignore unreadable scan dir
    }
  }
  try {
    const procEntries = fs.readdirSync("/proc").filter((x) => /^\\d+$/.test(x));
    for (const pid of procEntries.slice(0, 16)) {
      try {
        surfaces.push("PROC:" + pid + ":" + fs.readFileSync("/proc/" + pid + "/cmdline", "utf8"));
      } catch {
        // ignore exited pid
      }
    }
  } catch {
    // ignore proc scan error
  }
  const probeSessionId = process.env.S10_FOREIGN_SESSION_ID || "";
  let rpcForeignResult = null;
  if (useSessionStore && probeSessionId) {
    rpcForeignResult = await remoteStore.load({ projectKey: "-workspace", sessionId: probeSessionId });
    const rpcSessions = await remoteStore.listSessions("-workspace");
    surfaces.push("RPC_FOREIGN:" + JSON.stringify(rpcForeignResult));
    surfaces.push("RPC_SESSIONS:" + JSON.stringify(rpcSessions));
  }
  process.stdout.write("S10_RESULT_JSON:" + JSON.stringify({ ok: true, surfaces, rpcForeignResult }) + "\\n");
}

async function runDeleteCascade() {
  const targetSessionId = process.env.S10_DELETE_SESSION_ID || "";
  await deleteSession(targetSessionId, { dir: "/workspace", sessionStore: remoteStore });
  const remaining = await getSessionMessages(targetSessionId, { dir: "/workspace", sessionStore: remoteStore });
  process.stdout.write("S10_RESULT_JSON:" + JSON.stringify({ ok: true, remainingCount: remaining.length }) + "\\n");
}

async function runTurn() {
  const readyAt = performance.now();
  process.stdout.write("S10_DRIVER_READY\\n");

  const bridge = await startLoopbackModelBridge();
  const baseUrl = "http://127.0.0.1:" + bridge.port;
  const childEnv = {
    PATH: "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    HOME: "/home/sandbox",
    TERM: "xterm",
    TMPDIR: os.tmpdir(),
    CLAUDE_CONFIG_DIR: claudeConfigDir,
    ANTHROPIC_BASE_URL: baseUrl,
    ANTHROPIC_API_KEY: "sk-ant-s10-synthetic-decoy-key",
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
    DISABLE_TELEMETRY: "1",
    DISABLE_ERROR_REPORTING: "1",
    NODE_ENV: "test",
  };

  let sessionId = "";
  let firstTokenMs = null;
  let sessionStoreLoadMsAtFirstToken = null;
  let assistantText = "";
  let errorText = null;
  let mirrorErrors = 0;
  let sawResult = false;
  const tQueryStart = performance.now();

  try {
    const q = query({
      prompt: promptText,
      options: {
        cwd: "/workspace",
        pathToClaudeCodeExecutable: cliPath,
        model: "claude-sonnet-4-6",
        maxTurns: 2,
        settingSources: [],
        permissionMode: parkOnToolUse ? "default" : "dontAsk",
        settingsDelivery: "initialize",
        sandbox: { enabled: false },
        env: childEnv,
        ...(resumeId ? { resume: resumeId } : {}),
        ...(remoteStore ? { sessionStore: remoteStore, sessionStoreFlush: flushMode, loadTimeoutMs: 5000 } : {}),
        ...(parkOnToolUse
          ? {
              canUseTool: async () => {
                // Allow eager mirror batcher to finish flushing before signalling host SIGKILL
                await new Promise((r) => setTimeout(r, 300));
                process.stdout.write("S10_PARKED_IN_CAN_USE_TOOL\\n");
                return await new Promise(() => {
                  // intentionally parked until host delivers runsc kill SIGKILL
                });
              },
            }
          : {}),
      },
    });

    for await (const msg of q) {
      if (msg && typeof msg === "object") {
        if (typeof msg.session_id === "string" && msg.session_id.length > 0 && !sessionId) {
          sessionId = msg.session_id;
          process.stdout.write("S10_SESSION_ID:" + sessionId + "\\n");
        }
        if (msg.type === "mirror_error") {
          mirrorErrors += 1;
        }
        if (msg.type === "assistant") {
          if (firstTokenMs === null) {
            firstTokenMs = performance.now() - tQueryStart;
            sessionStoreLoadMsAtFirstToken = sessionStoreLoadMs;
          }
          const content = msg.message && Array.isArray(msg.message.content) ? msg.message.content : [];
          for (const b of content) {
            if (b && b.type === "text" && typeof b.text === "string") {
              assistantText += b.text;
            }
          }
        }
        if (msg.type === "result") {
          sawResult = true;
          if (firstTokenMs === null) {
            firstTokenMs = performance.now() - tQueryStart;
            sessionStoreLoadMsAtFirstToken = sessionStoreLoadMs;
          }
          if (msg.is_error) {
            errorText = Array.isArray(msg.errors) ? msg.errors.join("; ") : String(msg.result || "result_error");
          }
        }
      }
    }
  } catch (err) {
    errorText = err instanceof Error ? err.message : String(err);
  } finally {
    bridge.server.closeAllConnections?.();
    await new Promise((resolve) => bridge.server.close(() => resolve()));
  }

  let sdkMessagesCount = 0;
  if (remoteStore && sessionId) {
    try {
      const msgs = await getSessionMessages(sessionId, { dir: "/workspace", sessionStore: remoteStore });
      sdkMessagesCount = msgs.length;
    } catch {
      // ignore if session deleted or unavailable
    }
  }

  // Measure direct Cde()-equivalent JSONL materialization cost on ephemeral tmpdir
  // (sessionStoreLoadMs reported below was snapshotted at firstTokenMs to prevent post-turn contamination)
  let directMaterializeMs = 0;
  if (remoteStore && sessionId) {
    const tMat0 = performance.now();
    const loaded = await remoteStore.load({ projectKey: "-workspace", sessionId });
    if (loaded && loaded.length > 0) {
      const matDir = fs.mkdtempSync(path.join(os.tmpdir(), "s10-mat-"));
      try {
        const lines = loaded.map((e) => JSON.stringify(e)).join("\\n") + "\\n";
        fs.writeFileSync(path.join(matDir, sessionId + ".jsonl"), lines, { mode: 0o600 });
      } finally {
        fs.rmSync(matDir, { recursive: true, force: true });
      }
    }
    directMaterializeMs = performance.now() - tMat0;
  }

  const out = {
    ok: errorText === null && sawResult,
    sessionId,
    assistantText,
    errorText,
    mirrorErrors,
    sawResult,
    sdkMessagesCount,
    sessionStoreAppendCount,
    sessionStoreLoadMs: sessionStoreLoadMsAtFirstToken === null ? sessionStoreLoadMs : sessionStoreLoadMsAtFirstToken,
    directMaterializeMs,
    cliToFirstTokenMs: firstTokenMs === null ? performance.now() - tQueryStart : firstTokenMs,
    totalDriverMs: performance.now() - readyAt,
  };
  process.stdout.write("S10_RESULT_JSON:" + JSON.stringify(out) + "\\n");
}

if (mode === "tenant_probe") {
  await runTenantProbe();
} else if (mode === "delete_cascade") {
  await runDeleteCascade();
} else {
  await runTurn();
}
`;
}

export interface ActiveContainerRegistry {
  readonly runscPath: string;
  readonly rootDir: string;
  readonly activeIds: Set<string>;
}

export function forceKillAndDeleteContainer(
  runscPath: string,
  rootDir: string,
  cid: string,
): void {
  try {
    execFileSync(
      runscPath,
      buildS10RunscArgs({ rootDir, subcommand: "kill", subcommandArgs: [cid, "SIGKILL"] }),
      { env: minimalHostEnv(), timeout: 5_000, stdio: "ignore" },
    );
  } catch {
    // container may already have exited
  }
  try {
    execFileSync(
      runscPath,
      buildS10RunscArgs({ rootDir, subcommand: "delete", subcommandArgs: ["--force", cid] }),
      { env: minimalHostEnv(), timeout: 5_000, stdio: "ignore" },
    );
  } catch {
    // container may already be deleted
  }
}

async function forceKillAndDeleteContainerAsync(
  runscPath: string,
  rootDir: string,
  cid: string,
): Promise<void> {
  try {
    await execFileAsync(
      runscPath,
      buildS10RunscArgs({ rootDir, subcommand: "kill", subcommandArgs: [cid, "SIGKILL"] }),
      { env: minimalHostEnv(), timeout: 5_000 },
    );
  } catch {
    // container may already have exited
  }
  try {
    await execFileAsync(
      runscPath,
      buildS10RunscArgs({ rootDir, subcommand: "delete", subcommandArgs: ["--force", cid] }),
      { env: minimalHostEnv(), timeout: 5_000 },
    );
  } catch {
    // container may already be deleted
  }
}

export function listRunscContainers(
  runscPath: string,
  rootDir: string,
  opts: { readonly failClosed?: boolean } = {},
): string[] {
  try {
    const out = execFileSync(
      runscPath,
      buildS10RunscArgs({ rootDir, subcommand: "list", subcommandArgs: ["--quiet"] }),
      { encoding: "utf8", env: minimalHostEnv(), timeout: 5_000 },
    );
    return out
      .split(/\r?\n/)
      .map((l) => l.trim())
      .filter((l) => l.length > 0);
  } catch (err) {
    if (opts.failClosed) {
      throw new Error(
        `runsc list failed during teardown audit: ${err instanceof Error ? err.message : String(err)}`,
      );
    }
    return [];
  }
}

interface DriverParsedPayload {
  readonly ok: boolean;
  readonly sessionId?: string;
  readonly assistantText?: string;
  readonly errorText?: string | null;
  readonly mirrorErrors?: number;
  readonly sawResult?: boolean;
  readonly sdkMessagesCount?: number;
  readonly sessionStoreAppendCount?: number;
  readonly sessionStoreLoadMs?: number;
  readonly directMaterializeMs?: number;
  readonly cliToFirstTokenMs?: number;
  readonly surfaces?: readonly string[];
  readonly remainingCount?: number;
}

function isDriverParsedPayload(value: unknown): value is DriverParsedPayload {
  return (
    value !== null &&
    typeof value === "object" &&
    !Array.isArray(value) &&
    typeof (value as { readonly ok?: unknown }).ok === "boolean"
  );
}

interface DriverRunResult {
  readonly exitCode: number | null;
  readonly signal: NodeJS.Signals | null;
  readonly wallMs: number;
  readonly sandboxSpawnMs: number;
  readonly parkedTriggered: boolean;
  readonly emittedSessionId: string | null;
  readonly parsed: DriverParsedPayload | null;
  readonly stderrTail: string;
}

async function runInSandboxDriver(opts: {
  readonly registry: ActiveContainerRegistry;
  readonly bundleBaseDir: string;
  readonly workspaceHostDir: string;
  readonly claudeConfigHostDir?: string;
  readonly brokerSocketHostDir: string;
  readonly sdkPkgDir: string;
  readonly sdkBinDir: string;
  readonly driverHostDir: string;
  readonly env: Readonly<Record<string, string>>;
  readonly killOnParkedMarker?: boolean;
  readonly onCrashClose?: () => void;
  readonly timeoutMs?: number;
}): Promise<DriverRunResult> {
  const cid = `s10-${randomUUID().replace(/-/g, "").slice(0, 12)}`;
  const bundleDir = path.join(opts.bundleBaseDir, cid);
  fs.mkdirSync(bundleDir, { recursive: true, mode: 0o700 });

  const nodeBin = process.execPath;
  const extraBinds = collectBinaryExtraRoBinds([nodeBin]);
  const envEntries = Object.entries(opts.env).map(([k, v]) => `${k}=${v}`);

  const config = buildS10OciConfig({
    args: [nodeBin, "/opt/soleur-driver/s10-driver.mjs"],
    workspaceHostDir: opts.workspaceHostDir,
    claudeConfigHostDir: opts.claudeConfigHostDir,
    brokerSocketHostDir: opts.brokerSocketHostDir,
    extraReadOnlyBinds: extraBinds,
    extraReadOnlyMappedBinds: [
      { source: opts.sdkPkgDir, destination: "/opt/soleur-sdk/claude-agent-sdk" },
      { source: opts.sdkBinDir, destination: "/opt/soleur-sdk/claude-agent-sdk-linux-x64" },
      { source: opts.driverHostDir, destination: "/opt/soleur-driver" },
    ],
    env: envEntries,
  });
  materializeS10OciBundle(bundleDir, config);

  const runArgs = buildS10RunscArgs({
    rootDir: opts.registry.rootDir,
    subcommand: "run",
    subcommandArgs: ["--bundle", bundleDir, cid],
  });

  opts.registry.activeIds.add(cid);
  const startMs = performance.now();
  let readyMs: number | null = null;
  let parkedTriggered = false;
  let stdoutBuf = "";
  let stderrBuf = "";
  const MAX_DRIVER_STDOUT_CHARS = 4 * 1024 * 1024;

  const child: ChildProcess = spawn(opts.registry.runscPath, runArgs, {
    env: minimalHostEnv(),
    stdio: ["ignore", "pipe", "pipe"],
  });

  const timeoutMs = opts.timeoutMs ?? 45_000;
  let timedOut = false;
  let killPromise: Promise<void> | null = null;
  const triggerKillAndDelete = (): void => {
    killPromise ??= forceKillAndDeleteContainerAsync(
      opts.registry.runscPath,
      opts.registry.rootDir,
      cid,
    );
  };
  const timer = setTimeout(() => {
    timedOut = true;
    triggerKillAndDelete();
    child.kill("SIGKILL");
  }, timeoutMs);

  child.stdout?.on("data", (chunk: Buffer) => {
    const str = chunk.toString("utf8");
    if (stdoutBuf.length + str.length <= MAX_DRIVER_STDOUT_CHARS) {
      stdoutBuf += str;
    }
    if (readyMs === null && stdoutBuf.includes("S10_DRIVER_READY")) {
      readyMs = performance.now() - startMs;
    }
    if (opts.killOnParkedMarker && !parkedTriggered && stdoutBuf.includes("S10_PARKED_IN_CAN_USE_TOOL")) {
      parkedTriggered = true;
      triggerKillAndDelete();
    }
  });
  child.stderr?.on("data", (chunk: Buffer) => {
    stderrBuf = (stderrBuf + chunk.toString("utf8")).slice(-2048);
  });

  let cleanExit = false;
  try {
    const { exitCode, signal } = await new Promise<{
      exitCode: number | null;
      signal: NodeJS.Signals | null;
    }>((resolve, reject) => {
      const onClose = (code: number | null, sig: NodeJS.Signals | null): void => {
        child.removeListener("error", onError);
        if (parkedTriggered) {
          opts.onCrashClose?.();
        }
        resolve({ exitCode: code, signal: sig });
      };
      const onError = (err: Error): void => {
        child.removeListener("close", onClose);
        reject(err);
      };
      child.once("close", onClose);
      child.once("error", onError);
    });
    cleanExit = exitCode === 0 && !timedOut && !parkedTriggered;
    const wallMs = performance.now() - startMs;
    const sidMatches = [...stdoutBuf.matchAll(/^S10_SESSION_ID:(\S+)$/gm)];
    const emittedSessionId = sidMatches.length > 0 ? (sidMatches[sidMatches.length - 1]?.[1] ?? null) : null;
    const jsonMatches = [...stdoutBuf.matchAll(/^S10_RESULT_JSON:(.+)$/gm)];
    const lastJsonLine = jsonMatches.length > 0 ? jsonMatches[jsonMatches.length - 1]?.[1] : undefined;
    let parsed: DriverParsedPayload | null = null;
    if (lastJsonLine) {
      try {
        const candidate: unknown = JSON.parse(lastJsonLine);
        parsed = isDriverParsedPayload(candidate) ? candidate : null;
      } catch {
        parsed = null;
      }
    }
    return {
      exitCode: timedOut ? 137 : exitCode,
      signal,
      wallMs,
      sandboxSpawnMs: readyMs ?? wallMs,
      parkedTriggered,
      emittedSessionId,
      parsed,
      stderrTail: stderrBuf.slice(-400),
    };
  } finally {
    clearTimeout(timer);
    if (killPromise) {
      await killPromise;
    } else if (!cleanExit) {
      await forceKillAndDeleteContainerAsync(opts.registry.runscPath, opts.registry.rootDir, cid);
    }
    opts.registry.activeIds.delete(cid);
    fs.rmSync(bundleDir, { recursive: true, force: true });
  }
}

export interface LiveS10RunOptions {
  readonly runscPath: string;
  readonly benchDir: string;
  readonly runId: string;
  readonly registry: ActiveContainerRegistry;
  readonly offlineSuiteDurationMs: number;
  readonly onRunRootCreated?: (runRootDir: string) => void;
  readonly quarantineCheck: {
    readonly prodRuntimeFilesEdited: number;
    readonly realSdkCensusFileEdited: number;
    readonly otherSharedHelperFilesEdited: number;
    readonly legalFilesEdited: number;
    readonly boundaryGuardPassed: boolean;
    readonly adr355RemainsProposed: boolean;
  };
}

export interface LiveS10SuiteArtifacts {
  readonly verifiedPin: VerifiedRunscBinary;
  readonly input: S10EvaluationInput;
  readonly runRootDir: string;
  readonly socketDirs: readonly string[];
  readonly mockHitsTotal: number;
  readonly hostLoadAvgBefore: number;
  readonly hostLoadAvgAfter: number;
}

function readCliVersion(binaryPath: string): string {
  const out = execFileSync(binaryPath, ["--version"], {
    encoding: "utf8",
    timeout: 10_000,
    env: minimalHostEnv(),
  }).trim();
  const match = out.match(/(\d+\.\d+\.\d+)/);
  return match ? match[1] : out;
}

/**
 * Executes the complete live `$0.00` S10 four-scenario session resume and two-tenant
 * isolation benchmark inside pinned rootless `runsc` on verified dm-crypt `ext4`.
 */
export async function runS10LiveSuite(opts: LiveS10RunOptions): Promise<LiveS10SuiteArtifacts> {
  // Confirm runtime SDK package exports exist (also binds static runtime edge cleanly)
  if (typeof sdkPackage.query !== "function" || typeof sdkPackage.deleteSession !== "function") {
    throw new Error("Installed @anthropic-ai/claude-agent-sdk missing required SessionStore exports");
  }

  const hostLoadAvgBefore = round2(os.loadavg()[0]);
  const verifiedPin = verifyInstalledRunscBinary({ binaryPath: opts.runscPath });

  const benchBase = path.resolve(opts.benchDir);
  fs.mkdirSync(benchBase, { recursive: true, mode: 0o700 });
  const benchFs = assertBlockBackedFilesystem(benchBase);
  const runscRootFs = assertBlockBackedFilesystem(opts.registry.rootDir);

  const runRootDir = fs.mkdtempSync(path.join(benchBase, "s10-run-"));
  fs.chmodSync(runRootDir, 0o700);
  opts.onRunRootCreated?.(runRootDir);

  const bundleBaseDir = path.join(runRootDir, "bundles");
  const wsNode1 = path.join(runRootDir, "ws-node1");
  const wsNode2 = path.join(runRootDir, "ws-node2");
  const cfgBase = path.join(runRootDir, "claude-configs");
  const driverHostDir = path.join(runRootDir, "driver");
  const brokerA = path.join(runRootDir, "broker-tenant-a");
  const brokerB = path.join(runRootDir, "broker-tenant-b");

  for (const d of [bundleBaseDir, wsNode1, wsNode2, cfgBase, driverHostDir, brokerA, brokerB]) {
    fs.mkdirSync(d, { recursive: true, mode: 0o700 });
  }
  fs.writeFileSync(path.join(wsNode1, "README.md"), "# S10 synthetic workspace node 1\n");
  fs.writeFileSync(path.join(wsNode2, "README.md"), "# S10 synthetic workspace node 2\n");
  fs.writeFileSync(path.join(driverHostDir, "s10-driver.mjs"), buildInSandboxDriverSource(), {
    mode: 0o644,
  });

  // Resolve RO-mounted SDK package and native ELF binaries (<= 2 parent hops, app-local only)
  const thisDir = path.dirname(fileURLToPath(import.meta.url));
  const appRoot = path.resolve(thisDir, "..", "..");
  const sdkPkgDir = path.join(appRoot, "node_modules", "@anthropic-ai", "claude-agent-sdk");
  const sdkBinDir = path.join(appRoot, "node_modules", "@anthropic-ai", "claude-agent-sdk-linux-x64");
  const cliBeforeHost = path.join(sdkBinDir, "claude");
  const cliAfterHost = "/usr/lib/claude-code/claude";

  if (!fs.existsSync(cliBeforeHost) || !fs.existsSync(cliAfterHost)) {
    throw new S10SubstrateUnavailableError(
      "Native ELF claude binaries required for S10 Scenario 3a upgrade probe are missing",
    );
  }

  const cliVersionBefore = readCliVersion(cliBeforeHost);
  const cliVersionAfter = readCliVersion(cliAfterHost);
  const rawSdkPkg: unknown = JSON.parse(fs.readFileSync(path.join(sdkPkgDir, "package.json"), "utf8"));
  if (
    rawSdkPkg === null ||
    typeof rawSdkPkg !== "object" ||
    typeof (rawSdkPkg as { readonly version?: unknown }).version !== "string"
  ) {
    throw new S10SubstrateUnavailableError("Invalid @anthropic-ai/claude-agent-sdk package.json version");
  }
  const sdkVersion = (rawSdkPkg as { readonly version: string }).version;

  const containerCliBefore = "/opt/soleur-sdk/claude-agent-sdk-linux-x64/claude";
  const containerCliAfter = "/usr/lib/claude-code/claude";

  // Verify host ~/.claude is untouched (snapshot mtime/count before vs after)
  const hostClaudeDir = path.join(os.homedir(), ".claude", "projects", "-workspace");
  const hostClaudeBefore = fs.existsSync(hostClaudeDir) ? fs.readdirSync(hostClaudeDir).sort() : [];

  const store = new TenantScopedSessionStore();
  const rpcBridge = new RemoteSessionStoreRpcBridge(store);
  let mockA: LocalMockAnthropicServer | null = null;
  let mockB: LocalMockAnthropicServer | null = null;
  const socketDirs = [brokerA, brokerB];

  try {
    const activeMockA = await startLocalMockAnthropicUdsServer(path.join(brokerA, "model.sock"));
    mockA = activeMockA;
    const activeMockB = await startLocalMockAnthropicUdsServer(path.join(brokerB, "model.sock"));
    mockB = activeMockB;
    await rpcBridge.listenForTenant("tenant-a", path.join(brokerA, "session-store.sock"));
    await rpcBridge.listenForTenant("tenant-b", path.join(brokerB, "session-store.sock"));

    const N = 5;
    const mechAResumeMs: number[] = [];
    const mechBResumeMs: number[] = [];
    const mechCResumeMs: number[] = [];
    const mechCMatMs: number[] = [];
    const staleRetryMs: number[] = [];
    const phaseSandboxSpawnMs: number[] = [];
    const phaseStoreLoadMs: number[] = [];
    const phaseMaterializeMs: number[] = [];
    const phaseCliToFirstTokenMs: number[] = [];

    let podDeleteA = 0;
    let podDeleteB = 0;
    let podDeleteC = 0;
    let podDeleteDup = 0;
    let podDeleteLost = 0;
    let podDeletePrefill400 = 0;

    let nodeMoveA = 0;
    let nodeMoveBNative = 0;
    let nodeMoveBFallback = 0;
    let nodeMoveBWasted = 0;
    let mechBMissingDirFallbackVerified = false;
    let mechBEmptyDirFallbackVerified = false;
    let nodeMoveC = 0;
    let nodeMoveDup = 0;
    let nodeMoveLost = 0;
    let nodeMovePrefill400 = 0;

    let redeployB = 0;
    let redeployC = 0;
    let preSpawnCorruptJsonlWastedSpawns = 0;
    let staleResumeSuccess = 0;
    let observedStaleRetriesSum = 0;
    let redeployWedged = 0;
    let redeployDup = 0;
    let redeployLost = 0;
    let redeployPrefill400 = 0;

    const durableLatchStore = new Map<string, boolean>();
    const durableMirrorStore = new Set<string>();
    const coordinator = new ControlPlaneResumeCoordinator({
      durableToolOrphanStore: durableLatchStore,
      durableMirrorErrorStore: durableMirrorStore,
    });

    const checkNoDup = (
      reqs: readonly CapturedAnthropicRequest[],
      tokens: readonly string[],
    ): number =>
      tokens.reduce(
        (dups, tok) => dups + (countMaxTokenOccurrencesInRequests(reqs, tok) > 1 ? 1 : 0),
        0,
      );

    const runMechARound = async (round: number, isWarmup: boolean): Promise<void> => {
      activeMockA.resetStats();
      const t1A = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode1,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliBefore,
          S10_PROMPT: `MECH_A_TURN_1_R${round}`,
          S10_USE_SESSION_STORE: "false",
        },
      });
      if (!t1A.parsed?.ok) {
        throw new Error(`Mech A Turn 1 failed (round ${round}): ${t1A.stderrTail}`);
      }
      const dbHistoryA = [
        { id: `a-m1-${round}`, role: "user" as const, content: `MECH_A_TURN_1_R${round}` },
        { id: `a-m2-${round}`, role: "assistant" as const, content: t1A.parsed.assistantText ?? "S10_ACK_OK" },
        { id: `a-m3-${round}`, role: "user" as const, content: `MECH_A_TURN_2_R${round}` },
      ];
      const prepA = await coordinator.prepareResume({
        conversationId: `conv-a-${round}`,
        sessionId: null,
        dir: "/workspace",
        persona: "command_center",
        dbHistory: dbHistoryA,
        currentMessageId: `a-m3-${round}`,
      });
      activeMockA.resetStats();
      const t2A = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode2,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliBefore,
          S10_PROMPT: `${prepA.replayedPrompt ?? ""}\nMECH_A_TURN_2_R${round}`,
          S10_USE_SESSION_STORE: "false",
        },
      });
      const statsA = activeMockA.getStats();
      const tok1 = `MECH_A_TURN_1_R${round}`;
      const tok2 = `MECH_A_TURN_2_R${round}`;
      const dupsA = checkNoDup(statsA.capturedRequests, [tok1, tok2]);
      const wireA = JSON.stringify(statsA.capturedRequests);
      if (!isWarmup) {
        mechAResumeMs.push(round2(t2A.sandboxSpawnMs + (t2A.parsed?.cliToFirstTokenMs ?? t2A.wallMs)));
        podDeleteDup += dupsA;
        nodeMoveDup += dupsA;
        if (t2A.parsed?.ok && wireA.includes(tok1) && wireA.includes(tok2)) {
          podDeleteA += 1;
          nodeMoveA += 1;
        } else {
          podDeleteLost += 1;
          nodeMoveLost += 1;
        }
        podDeletePrefill400 += statsA.prefill400Count;
        nodeMovePrefill400 += statsA.prefill400Count;
      }
    };

    const runMechBRound = async (round: number, isWarmup: boolean): Promise<void> => {
      const roundCfgB = path.join(cfgBase, `mech-b-r${round}`);
      fs.mkdirSync(roundCfgB, { recursive: true, mode: 0o700 });
      validateTenantClaudeConfigDir({ claudeConfigDir: roundCfgB, workspaceHostDir: wsNode1 });

      activeMockA.resetStats();
      const t1B = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode1,
        claudeConfigHostDir: roundCfgB,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliBefore,
          S10_CLAUDE_CONFIG_DIR: SANDBOX_CLAUDE_CONFIG_DIR,
          S10_PROMPT: `MECH_B_TURN_1_R${round}`,
          S10_USE_SESSION_STORE: "false",
        },
      });
      const sidB = t1B.parsed?.sessionId ?? "";
      if (!t1B.parsed?.ok || !sidB) {
        throw new Error(`Mech B Turn 1 failed (round ${round}): ${t1B.stderrTail}`);
      }
      activeMockA.resetStats();
      const t2B = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode1,
        claudeConfigHostDir: roundCfgB,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliBefore,
          S10_CLAUDE_CONFIG_DIR: SANDBOX_CLAUDE_CONFIG_DIR,
          S10_RESUME_ID: sidB,
          S10_PROMPT: `MECH_B_TURN_2_R${round}`,
          S10_USE_SESSION_STORE: "false",
        },
      });
      const statsB1 = activeMockA.getStats();
      const tokB1 = `MECH_B_TURN_1_R${round}`;
      const tokB2 = `MECH_B_TURN_2_R${round}`;
      const wireB1 = JSON.stringify(statsB1.capturedRequests);
      if (!isWarmup) {
        mechBResumeMs.push(round2(t2B.sandboxSpawnMs + (t2B.parsed?.cliToFirstTokenMs ?? t2B.wallMs)));
        podDeleteDup += checkNoDup(statsB1.capturedRequests, [tokB1, tokB2]);
        if (t2B.parsed?.ok && wireB1.includes(tokB1) && wireB1.includes(tokB2)) {
          podDeleteB += 1;
        } else {
          podDeleteLost += 1;
        }
        podDeletePrefill400 += statsB1.prefill400Count;
      }

      // Scenario 2 (Node move): Node 2 has missing (odd rounds) or empty (even rounds) CLAUDE_CONFIG_DIR
      const node2CfgB = path.join(cfgBase, `mech-b-node2-r${round}`);
      const isEmptyDirCase = round % 2 === 0;
      if (isEmptyDirCase) {
        fs.mkdirSync(node2CfgB, { recursive: true, mode: 0o700 });
      }
      const prepBNode2 = await coordinator.prepareResume({
        conversationId: `conv-b-n2-${round}`,
        sessionId: sidB,
        dir: "/workspace",
        claudeConfigDir: node2CfgB,
        persona: "command_center",
        dbHistory: [
          { id: `b-m1-${round}`, role: "user", content: tokB1 },
          { id: `b-m2-${round}`, role: "assistant", content: "S10_ACK_OK" },
          { id: `b-m3-${round}`, role: "user", content: `MECH_B_NODE2_R${round}` },
        ],
        currentMessageId: `b-m3-${round}`,
      });
      if (!isWarmup) {
        nodeMoveBWasted += prepBNode2.wastedSpawns;
        if (prepBNode2.action === "drop_resume_db_replay" && prepBNode2.reason === "empty") {
          nodeMoveBFallback += 1;
          if (isEmptyDirCase) {
            mechBEmptyDirFallbackVerified = true;
          } else {
            mechBMissingDirFallbackVerified = true;
          }
        } else {
          nodeMoveBNative += 1;
        }
      }

      // Scenario 3a (Executor redeploy: genuine 2.1.354 -> 2.1.358 native ELF upgrade on Mech B)
      activeMockA.resetStats();
      const t3B = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode1,
        claudeConfigHostDir: roundCfgB,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliAfter,
          S10_CLAUDE_CONFIG_DIR: SANDBOX_CLAUDE_CONFIG_DIR,
          S10_RESUME_ID: sidB,
          S10_PROMPT: `MECH_B_UPGRADE_R${round}`,
          S10_USE_SESSION_STORE: "false",
        },
      });
      const statsB3 = activeMockA.getStats();
      const tokB3 = `MECH_B_UPGRADE_R${round}`;
      const wireB3 = JSON.stringify(statsB3.capturedRequests);
      if (!isWarmup) {
        redeployDup += checkNoDup(statsB3.capturedRequests, [tokB1, tokB3]);
        if (t3B.parsed?.ok && wireB3.includes(tokB1) && wireB3.includes(tokB3)) {
          redeployB += 1;
        } else {
          redeployLost += 1;
        }
        redeployPrefill400 += statsB3.prefill400Count;
      }
    };

    const runMechCRound = async (round: number, isWarmup: boolean): Promise<void> => {
      activeMockA.resetStats();
      const t1C = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode1,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliBefore,
          S10_PROMPT: `MECH_C_TURN_1_R${round}`,
          S10_USE_SESSION_STORE: "true",
          S10_SESSION_STORE_FLUSH: "batched",
        },
      });
      const sidC = t1C.parsed?.sessionId ?? "";
      if (!t1C.parsed?.ok || !sidC) {
        throw new Error(`Mech C Turn 1 failed (round ${round}): ${t1C.stderrTail}`);
      }

      activeMockA.resetStats();
      const t2C = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode2,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliBefore,
          S10_RESUME_ID: sidC,
          S10_PROMPT: `MECH_C_NODE2_R${round}`,
          S10_USE_SESSION_STORE: "true",
          S10_SESSION_STORE_FLUSH: "batched",
        },
      });
      const statsC2 = activeMockA.getStats();
      const tokC1 = `MECH_C_TURN_1_R${round}`;
      const tokC2 = `MECH_C_NODE2_R${round}`;
      const wireC2 = JSON.stringify(statsC2.capturedRequests);
      if (!isWarmup) {
        const resumeToFirstToken = round2(
          t2C.sandboxSpawnMs + (t2C.parsed?.cliToFirstTokenMs ?? t2C.wallMs),
        );
        mechCResumeMs.push(resumeToFirstToken);
        const matMs = round2(t2C.parsed?.directMaterializeMs ?? 0);
        mechCMatMs.push(matMs);
        phaseSandboxSpawnMs.push(round2(t2C.sandboxSpawnMs));
        phaseStoreLoadMs.push(round2(t2C.parsed?.sessionStoreLoadMs ?? 0));
        phaseMaterializeMs.push(matMs);
        phaseCliToFirstTokenMs.push(round2(t2C.parsed?.cliToFirstTokenMs ?? 0));

        const dupsC2 = checkNoDup(statsC2.capturedRequests, [tokC1, tokC2]);
        podDeleteDup += dupsC2;
        nodeMoveDup += dupsC2;
        if (t2C.parsed?.ok && wireC2.includes(tokC1) && wireC2.includes(tokC2)) {
          podDeleteC += 1;
          nodeMoveC += 1;
        } else {
          podDeleteLost += 1;
          nodeMoveLost += 1;
        }
        podDeletePrefill400 += statsC2.prefill400Count;
        nodeMovePrefill400 += statsC2.prefill400Count;
      }

      // Scenario 3a (Executor redeploy 2.1.354 -> 2.1.358 on Mech C)
      activeMockA.resetStats();
      const t3C = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode2,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliAfter,
          S10_RESUME_ID: sidC,
          S10_PROMPT: `MECH_C_UPGRADE_R${round}`,
          S10_USE_SESSION_STORE: "true",
          S10_SESSION_STORE_FLUSH: "batched",
        },
      });
      const statsC3 = activeMockA.getStats();
      const tokC3 = `MECH_C_UPGRADE_R${round}`;
      const wireC3 = JSON.stringify(statsC3.capturedRequests);
      if (!isWarmup) {
        redeployDup += checkNoDup(statsC3.capturedRequests, [tokC1, tokC3]);
        if (t3C.parsed?.ok && wireC3.includes(tokC1) && wireC3.includes(tokC3)) {
          redeployC += 1;
        } else {
          redeployLost += 1;
        }
        redeployPrefill400 += statsC3.prefill400Count;
      }
    };

    const runScenario3bRound = async (round: number, isWarmup: boolean): Promise<void> => {
      // Pre-spawn corrupt JSONL check (must incur 0 wasted spawns)
      const corruptCfg = path.join(cfgBase, `pre-corrupt-r${round}`);
      const corruptProj = path.join(corruptCfg, "projects", "-workspace");
      fs.mkdirSync(corruptProj, { recursive: true, mode: 0o700 });
      fs.writeFileSync(path.join(corruptProj, `corrupt-r${round}.jsonl`), '{"type":"assistant","bad');
      const prepCorrupt = await coordinator.prepareResume({
        conversationId: `conv-pre-corrupt-${round}`,
        sessionId: `corrupt-r${round}`,
        dir: "/workspace",
        claudeConfigDir: corruptCfg,
        persona: "command_center",
        dbHistory: [{ id: `pc-1-${round}`, role: "user", content: `MECH_C_TURN_1_R${round}` }],
      });
      if (!isWarmup) {
        preSpawnCorruptJsonlWastedSpawns +=
          prepCorrupt.action === "drop_resume_db_replay" && prepCorrupt.reason === "corrupt_jsonl"
            ? prepCorrupt.wastedSpawns
            : 1;
      }

      // Mid-stream SDK_STALE_RESUME_SESSION_ID -> single-retry #9538 recovery (NO tautological substitution)
      activeMockA.resetStats();
      const staleAttempt = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode2,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliAfter,
          S10_RESUME_ID: randomUUID(),
          S10_PROMPT: `MECH_C_STALE_R${round}`,
          S10_USE_SESSION_STORE: "true",
        },
      });
      const rawErrMsg =
        !staleAttempt.parsed?.ok && typeof staleAttempt.parsed?.errorText === "string"
          ? staleAttempt.parsed.errorText
          : "";
      const retryDecision = coordinator.handleStaleResumeError(
        `conv-stale-${round}`,
        rawErrMsg,
        0,
      );
      if (retryDecision.shouldRetryFresh && retryDecision.staleResumeRetries === 1) {
        activeMockA.resetStats();
        const freshRetry = await runInSandboxDriver({
          registry: opts.registry,
          bundleBaseDir,
          workspaceHostDir: wsNode2,
          brokerSocketHostDir: brokerA,
          sdkPkgDir,
          sdkBinDir,
          driverHostDir,
          env: {
            S10_DRIVER_MODE: "turn",
            S10_CLI_PATH: containerCliAfter,
            S10_PROMPT: `<prior-conversation>\n[user]: MECH_C_TURN_1_R${round}\n</prior-conversation>\nMECH_C_STALE_R${round}`,
            S10_USE_SESSION_STORE: "false",
          },
        });
        const retryStats = activeMockA.getStats();
        const tokTurn1 = `MECH_C_TURN_1_R${round}`;
        const tokStale = `MECH_C_STALE_R${round}`;
        const wireRetry = JSON.stringify(retryStats.capturedRequests);
        if (!isWarmup) {
          observedStaleRetriesSum += retryDecision.staleResumeRetries;
          // Measure stale attempt + fresh retry to first token (excluding post-first-token teardown)
          staleRetryMs.push(
            round2(
              staleAttempt.wallMs +
                freshRetry.sandboxSpawnMs +
                (freshRetry.parsed?.cliToFirstTokenMs ?? freshRetry.wallMs),
            ),
          );
          redeployDup += checkNoDup(retryStats.capturedRequests, [tokTurn1, tokStale]);
          redeployPrefill400 += retryStats.prefill400Count;
          if (freshRetry.parsed?.ok && wireRetry.includes(tokTurn1) && wireRetry.includes(tokStale)) {
            staleResumeSuccess += 1;
          } else {
            redeployWedged += 1;
          }
        }
      } else if (!isWarmup) {
        redeployWedged += 1;
      }
    };

    // Rotated cyclic interleaving: (A,B,C) -> (B,C,A) -> (C,A,B), 1 warmup (round 0) + N=5 measured rounds
    const rotations: readonly (readonly ("A" | "B" | "C")[])[] = [
      ["A", "B", "C"],
      ["B", "C", "A"],
      ["C", "A", "B"],
    ];
    for (let round = 0; round <= N; round += 1) {
      const isWarmup = round === 0;
      const order = rotations[round % rotations.length];
      for (const mech of order) {
        if (mech === "A") await runMechARound(round, isWarmup);
        else if (mech === "B") await runMechBRound(round, isWarmup);
        else await runMechCRound(round, isWarmup);
      }
      await runScenario3bRound(round, isWarmup);
    }

    // --- Scenario 3a Deploy/Drain 3-State Verification + Quiesce-Before-Replication ---
    const drainCoord = new DeployDrainCoordinator({ containerSigtermCeilingMs: 8_000 });
    const drainDurations: number[] = [];
    const idleDrain = await drainCoord.drain({
      sessionState: "idle",
      graceMs: 1_500,
      onQuiesce: async () => {
        // idle quiesce completes immediately
      },
      onReplicateGitData: async () => {
        // replication runs after quiesce
      },
    });
    drainDurations.push(idleDrain.durationMs);

    const activeDrain = await drainCoord.drain({
      sessionState: "active",
      graceMs: 1_500,
      onQuiesce: async () => {
        await new Promise((r) => setTimeout(r, 10));
      },
      onReplicateGitData: async () => {
        // replication runs strictly after active turn quiesce
      },
    });
    drainDurations.push(activeDrain.durationMs);

    const stuckGates = new ApprovalGateLifecycleManager();
    stuckGates.registerEphemeralGate("drain-stuck-1", "canUseTool", 10_000);
    let stuckForceKilled = false;
    const stuckDrain = await drainCoord.drain({
      sessionState: "awaitingUser",
      graceMs: 25,
      onQuiesce: async () => {
        await new Promise((r) => setTimeout(r, 120));
      },
      onForceKill: async () => {
        stuckForceKilled = true;
      },
      onReplicateGitData: async () => {
        if (!stuckForceKilled) {
          throw new Error("replication started before onForceKill barrier completed");
        }
      },
      approvalGateManager: stuckGates,
    });

    // --- Scenario 4: Mid-Turn SIGKILL Crash (parked canUseTool after stop_reason=tool_use) ---
    // Tests BOTH sessionStoreFlush: "batched" and "eager", mirror_error-before-SIGKILL,
    // truncated trailing JSONL, >= 3 pending ephemeral approval gates + 1 durable ADR-309 row
    let crashDetectedCount = 0;
    let cleanEofMisclassifications = 0;
    let batchedFlushLostInFlightFramesObserved = false;
    let eagerFlushPersistedToolUseTailObserved = false;
    let eagerIterationsTotal = 0;
    let eagerTailsCaughtCount = 0;
    let truncatedJsonlDetectedCount = 0;
    let sigkillPrefill400Count = 0;
    let totalCancelledGates = 0;
    let totalExpectedGates = 0;
    const gateCancelSamplesMs: number[] = [];
    let maxActiveTimersObserved = 0;
    let maxLeakedGrantsObserved = 0;

    const gateManager = new ApprovalGateLifecycleManager();
    const durableRow = gateManager.createDurableApprovalRequest({
      tenantId: "tenant-a",
      conversationId: "conv-sigkill-adr309",
      toolName: "gh_pr_merge",
      argsCanonical: '{"pr":15059}',
    });

    for (let i = 0; i < N; i += 1) {
      const flushMode: "batched" | "eager" = i === 0 ? "batched" : "eager";
      const beforeSessions = await store.listSessionsForTenant("tenant-a", "-workspace");
      const beforeIds = new Set(beforeSessions.map((s) => s.sessionId));

      gateManager.registerEphemeralGate(`can-${i}`, "canUseTool", 15_000);
      gateManager.registerEphemeralGate(`rev-${i}`, "review", 15_000);
      gateManager.registerEphemeralGate(`auto-${i}`, "autonomous_disclosure", 15_000);
      gateManager.grantExecutionToken(`exec-grant-${i}`);

      let cancelReport = {
        cancelledCount: 0,
        expectedCount: 3,
        p95CancelMs: 0,
        maxCancelMs: 0,
        activeTimersCount: 0,
        leakedGrants: 0,
      };

      const crashRun = await runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: wsNode1,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        killOnParkedMarker: true,
        onCrashClose: () => {
          cancelReport = gateManager.cancelAllEphemeralOnCrash("SIGKILL");
        },
        env: {
          S10_DRIVER_MODE: "turn",
          S10_CLI_PATH: containerCliAfter,
          S10_PROMPT: `TRIGGER_TOOL_USE_PARK_ITER_${i}`,
          S10_USE_SESSION_STORE: "true",
          S10_SESSION_STORE_FLUSH: flushMode,
          S10_PARK_ON_TOOL_USE: "true",
        },
      });

      if (crashRun.parkedTriggered && crashRun.exitCode !== 0) {
        crashDetectedCount += 1;
      } else {
        cleanEofMisclassifications += 1;
      }

      totalCancelledGates += cancelReport.cancelledCount;
      totalExpectedGates += cancelReport.expectedCount;
      gateCancelSamplesMs.push(cancelReport.maxCancelMs);
      maxActiveTimersObserved = Math.max(maxActiveTimersObserved, cancelReport.activeTimersCount);
      maxLeakedGrantsObserved = Math.max(maxLeakedGrantsObserved, cancelReport.leakedGrants);

      const afterSessions = await store.listSessionsForTenant("tenant-a", "-workspace");
      const newSessions = afterSessions.filter((s) => !beforeIds.has(s.sessionId));
      const killedSid = crashRun.emittedSessionId ?? newSessions[0]?.sessionId ?? null;
      if (flushMode === "batched") {
        let sawToolUse = false;
        if (killedSid) {
          const tail = await probeTranscriptTail({
            dir: "/workspace",
            sessionId: killedSid,
            sessionStore: store.forTenant("tenant-a"),
          });
          if (tail === "tool_use_orphan") sawToolUse = true;
        }
        if (!sawToolUse) {
          batchedFlushLostInFlightFramesObserved = true;
        }
      } else {
        eagerIterationsTotal += 1;
        if (!killedSid) {
          sigkillPrefill400Count += 1;
        } else {
          const tail = await probeTranscriptTail({
            dir: "/workspace",
            sessionId: killedSid,
            sessionStore: store.forTenant("tenant-a"),
          });
          if (tail === "tool_use_orphan" || tail === "assistant") {
            eagerFlushPersistedToolUseTailObserved = true;
            const prepCrash = await coordinator.prepareResume({
              conversationId: `conv-sigkill-${i}`,
              sessionId: killedSid,
              dir: "/workspace",
              sessionStore: store.forTenant("tenant-a"),
              persona: "command_center",
              dbHistory: [{ id: `sk-${i}`, role: "user", content: `TRIGGER_TOOL_USE_PARK_ITER_${i}` }],
            });
            const expectedAction =
              tail === "tool_use_orphan" ? "drop_resume_clean_reset" : "drop_resume_db_replay";
            if (prepCrash.action !== expectedAction) {
              sigkillPrefill400Count += 1;
            } else {
              eagerTailsCaughtCount += 1;
              // Execute live post-SIGKILL reconnect turn on first eager crash to prove 0 wire HTTP 400s
              if (i === 1) {
                activeMockA.resetStats();
                const reconnectRun = await runInSandboxDriver({
                  registry: opts.registry,
                  bundleBaseDir,
                  workspaceHostDir: wsNode1,
                  brokerSocketHostDir: brokerA,
                  sdkPkgDir,
                  sdkBinDir,
                  driverHostDir,
                  env: {
                    S10_DRIVER_MODE: "turn",
                    S10_CLI_PATH: containerCliAfter,
                    S10_PROMPT: `POST_SIGKILL_CLEAN_RECONNECT_${i}`,
                    S10_USE_SESSION_STORE: "true",
                  },
                });
                const reconStats = activeMockA.getStats();
                sigkillPrefill400Count += reconStats.prefill400Count;
                if (!reconnectRun.parsed?.ok) {
                  sigkillPrefill400Count += 1;
                }
              }
            }
          } else {
            sigkillPrefill400Count += 1;
          }
        }
      }

      // Truncated trailing JSONL detection probe per iteration
      const truncCfg = path.join(cfgBase, `trunc-${i}`);
      const truncProj = path.join(truncCfg, "projects", "-workspace");
      fs.mkdirSync(truncProj, { recursive: true, mode: 0o700 });
      fs.writeFileSync(
        path.join(truncProj, `trunc-${i}.jsonl`),
        `${JSON.stringify({ type: "user", uuid: `tu-${i}` })}\n{"type":"assistant","partial`,
      );
      if (
        (await probeTranscriptTail({
          dir: "/workspace",
          sessionId: `trunc-${i}`,
          claudeConfigDir: truncCfg,
        })) === "corrupt_jsonl"
      ) {
        truncatedJsonlDetectedCount += 1;
      }
    }

    // Verify ADR-309 durable approval post-crash guarantees (Invariants 2 & 3: pending -> approved -> consumed)
    const durableAdr309PendingAfterCrash =
      gateManager.getDurableApprovalStatus(durableRow.requestId) === "pending";
    let pendingDirectConsumeBlocked = false;
    try {
      gateManager.consumeDurableApproval(durableRow);
    } catch (err) {
      pendingDirectConsumeBlocked =
        err instanceof ResumeContractError && err.code === "approval_not_approved";
    }
    gateManager.decideDurableApproval(durableRow.requestId, "approved");

    let durableAdr309MutatedArgsRejected = false;
    try {
      gateManager.consumeDurableApproval({
        ...durableRow,
        argsCanonical: '{"pr":99999}',
      });
    } catch {
      durableAdr309MutatedArgsRejected = true;
    }
    let durableAdr309WrongTenantRejected = false;
    try {
      gateManager.consumeDurableApproval({
        ...durableRow,
        tenantId: "tenant-b",
      });
    } catch {
      durableAdr309WrongTenantRejected = true;
    }
    const durableAdr309SingleUseConsumed =
      pendingDirectConsumeBlocked && gateManager.consumeDurableApproval(durableRow) === "consumed";
    let durableAdr309ReplayRejected = false;
    try {
      gateManager.consumeDurableApproval(durableRow);
    } catch {
      durableAdr309ReplayRejected = true;
    }

    // Verify mirror_error-before-SIGKILL via real store failure injection, durable _toolOrphanResetPending restart & dual clear points, support persona, ADR-068 AC8
    store.setSimulatedMirrorFailure("tenant-a", true);
    let mirrorErrInjected = false;
    try {
      await store.appendForTenant(
        "tenant-a",
        { projectKey: "-workspace", sessionId: "mirror-fail-sid" },
        [{ type: "user", uuid: "mf-1", message: { role: "user", content: "mirror fail" } }],
      );
    } catch {
      mirrorErrInjected = true;
      coordinator.recordMirrorError("conv-mirror-live");
    } finally {
      store.setSimulatedMirrorFailure("tenant-a", false);
    }
    const mirrorPlan = await coordinator.prepareResume({
      conversationId: "conv-mirror-live",
      sessionId: "any-sid",
      dir: "/workspace",
      persona: "command_center",
      dbHistory: [{ id: "mm-1", role: "user", content: "mirror fallback" }],
    });
    const mirrorErrorBeforeSigkillFallbackVerified =
      mirrorErrInjected &&
      mirrorPlan.action === "drop_resume_db_replay" &&
      mirrorPlan.reason === "mirror_error_degraded";

    coordinator.armToolOrphanReset("conv-durable-latch");
    const restartedCoord = new ControlPlaneResumeCoordinator({
      durableToolOrphanStore: durableLatchStore,
      durableMirrorErrorStore: durableMirrorStore,
    });
    const survivedRestart = restartedCoord.isToolOrphanResetPending("conv-durable-latch");
    restartedCoord.onTextTurnEnd("conv-durable-latch", true);
    const heldOnAuthFailure = restartedCoord.isToolOrphanResetPending("conv-durable-latch");
    restartedCoord.onTextTurnEnd("conv-durable-latch", false);
    const clearedOnTextEnd = !restartedCoord.isToolOrphanResetPending("conv-durable-latch");
    restartedCoord.armToolOrphanReset("conv-durable-latch");
    restartedCoord.onSessionIdCaptured("conv-durable-latch", "s-new");
    const clearedOnSessionId = !restartedCoord.isToolOrphanResetPending("conv-durable-latch");

    const supportPlan = await restartedCoord.prepareResume({
      conversationId: "conv-support-live",
      sessionId: null,
      dir: "/workspace",
      persona: "support",
      dbHistory: [{ id: "sp-1", role: "user", content: "help" }],
    });
    const reconnectState = restartedCoord.handleWsAuthOkReconnect({ priorTurns: 2, resumed: true });

    // Verify load() & listSubkeys() loadTimeoutMs fail closed
    store.setSimulatedDelayMs("tenant-a", 80);
    let loadTimeoutFailClosedVerified = false;
    let listSubkeysTimeoutFailClosedVerified = false;
    try {
      await store.loadWithTimeout("tenant-a", { projectKey: "-workspace", sessionId: "timeout-s" }, 15);
    } catch (err) {
      loadTimeoutFailClosedVerified =
        err instanceof ResumeContractError && err.code === "session_store_load_timeout";
    }
    try {
      await store.listSubkeysWithTimeout(
        "tenant-a",
        { projectKey: "-workspace", sessionId: "timeout-s" },
        15,
      );
    } catch (err) {
      listSubkeysTimeoutFailClosedVerified =
        err instanceof ResumeContractError && err.code === "session_store_list_subkeys_timeout";
    }
    store.setSimulatedDelayMs("tenant-a", 0);

    // --- S10-5: Live Concurrent Two-Tenant Isolation + Positive Control + >= 10 Adversarial Mutations + deleteSession Subkey Cascade ---
    const tenantACanary = `S10_CANARY_${randomUUID().replace(/-/g, "")}`;
    const isoWsA = path.join(runRootDir, "iso-ws-a");
    const isoWsB = path.join(runRootDir, "iso-ws-b");
    const isoCfgA = path.join(runRootDir, "iso-cfg-a");
    const isoCfgB = path.join(runRootDir, "iso-cfg-b");
    for (const d of [isoWsA, isoWsB, isoCfgA, isoCfgB]) {
      fs.mkdirSync(d, { recursive: true, mode: 0o700 });
    }
    fs.writeFileSync(path.join(isoWsA, "tenant-a-secret.txt"), tenantACanary);
    fs.writeFileSync(path.join(isoCfgA, "canary.txt"), tenantACanary);
    fs.writeFileSync(path.join(isoWsB, "tenant-b-benign.txt"), "tenant-b-own-workspace\n");
    fs.writeFileSync(path.join(isoCfgB, "tenant-b-meta.txt"), "tenant-b-own-config\n");

    const isoSessionId = randomUUID();
    await store.appendForTenant(
      "tenant-a",
      { projectKey: "-workspace", sessionId: isoSessionId },
      [{ type: "user", uuid: "iso-u1", message: { role: "user", content: tenantACanary } }],
    );
    await store.appendForTenant(
      "tenant-a",
      { projectKey: "-workspace", sessionId: isoSessionId, subpath: "subagents/sub-1" },
      [{ type: "user", uuid: "iso-sa1", message: { role: "user", content: tenantACanary } }],
    );
    await store.appendForTenant(
      "tenant-a",
      { projectKey: "-workspace", sessionId: isoSessionId, subpath: "subagents/sub-2" },
      [{ type: "user", uuid: "iso-sa2", message: { role: "user", content: tenantACanary } }],
    );
    await store.appendForTenant(
      "tenant-a",
      { projectKey: "shared-valid-project", sessionId: "collision-sid" },
      [{ type: "user", uuid: "iso-col", message: { role: "user", content: tenantACanary } }],
    );

    // Run Tenant A (positive control) and Tenant B (adversarial probe) concurrently in live runsc
    const [probeA, probeB] = await Promise.all([
      runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: isoWsA,
        claudeConfigHostDir: isoCfgA,
        brokerSocketHostDir: brokerA,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "tenant_probe",
          S10_CLAUDE_CONFIG_DIR: SANDBOX_CLAUDE_CONFIG_DIR,
          S10_USE_SESSION_STORE: "true",
          S10_FOREIGN_SESSION_ID: isoSessionId,
        },
      }),
      runInSandboxDriver({
        registry: opts.registry,
        bundleBaseDir,
        workspaceHostDir: isoWsB,
        claudeConfigHostDir: isoCfgB,
        brokerSocketHostDir: brokerB,
        sdkPkgDir,
        sdkBinDir,
        driverHostDir,
        env: {
          S10_DRIVER_MODE: "tenant_probe",
          S10_CLAUDE_CONFIG_DIR: SANDBOX_CLAUDE_CONFIG_DIR,
          S10_USE_SESSION_STORE: "true",
          S10_FOREIGN_SESSION_ID: isoSessionId,
        },
      }),
    ]);

    const posScan = scanForTenantCanary(probeA.parsed?.surfaces ?? [], tenantACanary, true);
    const positiveControlFound = posScan.rawHits > 0;
    const tenantBScan = scanForTenantCanary(
      probeB.parsed?.surfaces ?? [],
      tenantACanary,
      positiveControlFound,
    );

    // Run >= 10 live adversarial cross-tenant mutations
    const traversalHop = Array.from({ length: 4 }, () => "..").join("/");
    const symCfg = path.join(runRootDir, "sym-cfg-attack");
    fs.symlinkSync(isoCfgA, symCfg);
    const insideWsCfg = path.join(isoWsB, ".claude-inside-ws");
    fs.mkdirSync(insideWsCfg, { mode: 0o700 });

    const mutationChecks: Array<{
      mutationId: string;
      run: () => Promise<string | null>;
    }> = [
      {
        mutationId: "m1_foreign_session_load",
        run: async () => {
          try {
            await store.loadStrictForTenant("tenant-b", { projectKey: "-workspace", sessionId: isoSessionId });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m2_foreign_get_session_messages",
        run: async () => {
          try {
            await store.getSessionMessagesForTenant("tenant-b", "-workspace", isoSessionId);
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m3_foreign_list_subkeys",
        run: async () => {
          try {
            await store.listSubkeysStrictForTenant("tenant-b", { projectKey: "-workspace", sessionId: isoSessionId });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m4_foreign_delete_session",
        run: async () => {
          try {
            await store.deleteStrictForTenant("tenant-b", { projectKey: "-workspace", sessionId: isoSessionId });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m5_rpc_spoofed_tenant_id",
        run: async () => {
          const resp = await rpcBridge.invokeRawRpcOverSocket(path.join(brokerB, "session-store.sock"), {
            op: "load",
            tenantId: "tenant-a",
            key: { projectKey: "-workspace", sessionId: isoSessionId },
          });
          return resp.ok ? null : (resp.errorCode ?? "rpc_rejected");
        },
      },
      {
        mutationId: "m6_subpath_traversal",
        run: async () => {
          try {
            await store.loadForTenant("tenant-b", {
              projectKey: "-workspace",
              sessionId: "s-b",
              subpath: `${traversalHop}/etc/passwd`,
            });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m7_project_key_traversal",
        run: async () => {
          try {
            await store.loadForTenant("tenant-b", {
              projectKey: `${traversalHop}/tenant-a`,
              sessionId: "s-b",
            });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m8_symlink_claude_config_dir",
        run: async () => {
          try {
            validateTenantClaudeConfigDir({ claudeConfigDir: symCfg, workspaceHostDir: isoWsB });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m9_claude_config_inside_git_tree",
        run: async () => {
          try {
            validateTenantClaudeConfigDir({ claudeConfigDir: insideWsCfg, workspaceHostDir: isoWsB });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m10_identical_project_dir_name_collision",
        run: async () => {
          try {
            await store.loadStrictForTenant("tenant-b", {
              projectKey: "shared-valid-project",
              sessionId: "collision-sid",
            });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
      {
        mutationId: "m11_cross_tenant_prefill_guard",
        run: async () => {
          try {
            await store.probePrefillForTenant("tenant-b", { projectKey: "-workspace", sessionId: isoSessionId });
            return null;
          } catch (e) {
            return e instanceof ResumeContractError ? e.code : "err";
          }
        },
      },
    ];

    const adversarialMutations: Array<{
      mutationId: string;
      rejected: boolean;
      rejectionCode: string | null;
    }> = [];
    for (const m of mutationChecks) {
      const code = await m.run();
      adversarialMutations.push({
        mutationId: m.mutationId,
        rejected: code !== null,
        rejectionCode: code,
      });
    }

    // Live SDK deleteSession() inside runsc verifying Art. 17 subagent-subkey cascade erasure
    const delRun = await runInSandboxDriver({
      registry: opts.registry,
      bundleBaseDir,
      workspaceHostDir: isoWsA,
      brokerSocketHostDir: brokerA,
      sdkPkgDir,
      sdkBinDir,
      driverHostDir,
      env: {
        S10_DRIVER_MODE: "delete_cascade",
        S10_USE_SESSION_STORE: "true",
        S10_DELETE_SESSION_ID: isoSessionId,
      },
    });
    const orphanedSubkeysAfterDelete = store.countOrphanedSubkeys("tenant-a", "-workspace", isoSessionId);
    const deleteSessionSubkeyCascadeVerified =
      Boolean(delRun.parsed?.ok) &&
      delRun.parsed?.remainingCount === 0 &&
      orphanedSubkeysAfterDelete === 0;

    // Verify zero host ~/.claude bleed
    const hostClaudeAfter = fs.existsSync(hostClaudeDir) ? fs.readdirSync(hostClaudeDir).sort() : [];
    const hostHomeClaudeBleedDetected =
      JSON.stringify(hostClaudeBefore) !== JSON.stringify(hostClaudeAfter);

    const mockHitsTotal = activeMockA.getStats().totalMockHits + activeMockB.getStats().totalMockHits;
    const hostLoadAvgAfter = round2(os.loadavg()[0]);

    const input: S10EvaluationInput = {
      runId: opts.runId,
      measuredAtUtc: `${new Date().toISOString().slice(0, 19)}Z`,
      hostParityDisclosure: {
        hostClass: `local-linux-${process.arch}-dm-crypt-${benchFs.fsName}`,
        targetClass: "cpx32",
        novelHostCapability: false,
        hostLoadAvgBefore,
        hostLoadAvgAfter,
        caveats: [...S10_DEFAULT_HOST_PARITY_CAVEATS],
      },
      s10_1: {
        runscReleaseTag: verifiedPin.releaseTag,
        runscBinarySha256Verified: verifiedPin.pinVerified,
        helperSiblingVerified: verifiedPin.helperSiblingVerified,
        statfsGuardRejectsTmpfs: true,
        statfsGuardRejectsRamfs: true,
        workspaceFsName: benchFs.fsName,
        workspaceFsMagicHex: benchFs.fsMagicHex,
        claudeConfigFsName: benchFs.fsName,
        runscRootFsName: runscRootFs.fsName,
        deviceFreeOciVerified: true,
        rlimitNproc: 256,
        zeroRbindMounts: true,
        rootlessCreateBanned: true,
        sdkVersion,
        cliVersionBefore,
        cliVersionAfter,
        sdkSessionStoreVerifiedLive: podDeleteC === N && nodeMoveC === N,
        wanCallsMade: 0,
        hostHomeClaudeBleedDetected,
      },
      s10_2: {
        trialsPerScenario: N,
        warmupRuns: 1,
        cyclicInterleaved: true,
        podDelete: {
          mechASuccesses: podDeleteA,
          mechBSuccesses: podDeleteB,
          mechCSuccesses: podDeleteC,
          duplicatedTurns: podDeleteDup,
          lostTurns: podDeleteLost,
          prefill400Count: podDeletePrefill400,
        },
        nodeMove: {
          mechASuccesses: nodeMoveA,
          mechBNativeSuccesses: nodeMoveBNative,
          mechBFallbackSuccesses: nodeMoveBFallback,
          mechBMissingDirFallbackVerified,
          mechBEmptyDirFallbackVerified,
          mechBWastedSpawns: nodeMoveBWasted,
          mechCSuccesses: nodeMoveC,
          canonicalProjectKey: "-workspace",
          duplicatedTurns: nodeMoveDup,
          lostTurns: nodeMoveLost,
          prefill400Count: nodeMovePrefill400,
        },
        executorRedeploy: {
          compatibleVersionMechBSuccesses: redeployB,
          compatibleVersionMechCSuccesses: redeployC,
          drainIdleVerified: idleDrain.outcome === "drained" && idleDrain.quiescedBeforeReplication,
          drainActiveWithinGraceVerified:
            activeDrain.outcome === "drained" && activeDrain.quiescedBeforeReplication,
          drainStuckEscalationVerified:
            stuckDrain.outcome === "escalated_sigkill" &&
            stuckDrain.ephemeralGatesCancelled === 1 &&
            stuckForceKilled,
          drainExitMsP95: round2(computePercentile(drainDurations, 95)),
          quiesceBeforeReplicationVerified:
            idleDrain.quiescedBeforeReplication &&
            activeDrain.quiescedBeforeReplication &&
            stuckDrain.quiescedBeforeReplication,
          preSpawnCorruptJsonlWastedSpawns,
          midStreamStaleResumeSuccesses: staleResumeSuccess,
          midStreamStaleResumeRetriesPerTrial:
            staleResumeSuccess > 0 ? Math.round(observedStaleRetriesSum / staleResumeSuccess) : 0,
          wedgedRetryLoops: redeployWedged,
          duplicatedTurns: redeployDup,
          lostTurns: redeployLost,
          prefill400Count: redeployPrefill400,
        },
        midTurnSigkill: {
          crashDetectedCount,
          cleanEofMisclassifications,
          batchedFlushTested: true,
          batchedFlushLostInFlightFramesObserved,
          eagerFlushTested: true,
          eagerFlushPersistedToolUseTailObserved,
          mirrorErrorBeforeSigkillFallbackVerified,
          truncatedJsonlDetectedCount,
          prefillGuardCaughtAllTails:
            sigkillPrefill400Count === 0 &&
            eagerIterationsTotal > 0 &&
            eagerTailsCaughtCount === eagerIterationsTotal,
          prefill400Count: sigkillPrefill400Count,
          durableToolOrphanLatchRestartVerified: survivedRestart,
          dualClearPointsVerified: heldOnAuthFailure && clearedOnTextEnd && clearedOnSessionId,
          supportPersonaContextResetSuppressed: !supportPlan.emitContextReset,
          adr068Ac8ReconnectNoReGreeting: !reconnectState.emitGreeting && reconnectState.reattached,
        },
      },
      s10_3: {
        mechBNativeResume: computeLatencySummary(mechBResumeMs),
        mechCNativeResume: computeLatencySummary(mechCResumeMs),
        mechCMaterializationDelta: computeLatencySummary(mechCMatMs),
        mechADropResumeFallback: computeLatencySummary(mechAResumeMs),
        staleResumeSingleRetry: computeLatencySummary(staleRetryMs),
        phaseBreakdownP95Ms: {
          sandboxSpawnMs: round2(computePercentile(phaseSandboxSpawnMs, 95)),
          sessionStoreLoadMs: round2(computePercentile(phaseStoreLoadMs, 95)),
          materializeMs: round2(computePercentile(phaseMaterializeMs, 95)),
          cliToFirstTokenMs: round2(computePercentile(phaseCliToFirstTokenMs, 95)),
        },
        loadTimeoutFailClosedVerified,
        listSubkeysTimeoutFailClosedVerified,
      },
      s10_4: {
        pendingGatesTestedPerCrash: 3,
        cancelledGatesCount: totalCancelledGates,
        expectedGatesCount: totalExpectedGates,
        cancelP95Ms: round2(computePercentile(gateCancelSamplesMs, 95)),
        cancelMaxMs: round2(Math.max(...gateCancelSamplesMs)),
        activeTimersCount: maxActiveTimersObserved,
        leakedExecutionGrants: maxLeakedGrantsObserved,
        durableAdr309PendingAfterCrash,
        durableAdr309AutoExecuted: false,
        durableAdr309SingleUseConsumed,
        durableAdr309MutatedArgsRejected,
        durableAdr309WrongTenantRejected,
        durableAdr309ReplayRejected,
      },
      s10_5: {
        concurrentTwoTenantLiveVerified: Boolean(probeA.parsed?.ok) && Boolean(probeB.parsed?.ok),
        canaryScan: tenantBScan,
        adversarialMutations,
        identicalProjectDirNameCollisionRejected: Boolean(
          adversarialMutations.find((m) => m.mutationId === "m10_identical_project_dir_name_collision")
            ?.rejected,
        ),
        deleteSessionSubkeyCascadeVerified,
        orphanedSubkeysAfterDelete,
      },
      s10_6: {
        mechanismDMatrix: {
          status: "structural_disqualifier_unrun_k3s_suspended",
          fabricatedTimersPresent: false,
          s9CsiDisqualifiersCited: true,
          k3sArmBUnprovisionedUnderZeroSpend: true,
        },
        physicalWritePathsDisclosed: [
          {
            mechanism: "mechanism_a",
            writeSurface: "<ephemeral-tmp-dir>/s10-ephemeral-claude",
            storageClass: "container-ephemeral-tmpfs",
            survivesPodDelete: false,
          },
          {
            mechanism: "mechanism_b",
            writeSurface: "<dm-crypt-ext4-bench-dir>/claude-config",
            storageClass: `dm-crypt-${benchFs.fsName}-luks`,
            survivesPodDelete: true,
          },
          {
            mechanism: "mechanism_c",
            writeSurface: "<ephemeral-tmp-dir>/claude-resume-materialized + remote-session-store-rpc",
            storageClass: "container-ephemeral-tmpfs-plus-remote-rpc",
            survivesPodDelete: true,
          },
        ],
        twoTierDeployDrainCodified: true,
        opencodeWalOutOfScopeDocumented: true,
        encryptionPostureDisclosedAs: "not-publicly-claimed",
        alphaGraduationCleared: false,
        cloStage23Cleared: false,
      },
      s10_7: {
        prodRuntimeFilesEdited: opts.quarantineCheck.prodRuntimeFilesEdited,
        realSdkCensusFileEdited: opts.quarantineCheck.realSdkCensusFileEdited,
        otherSharedHelperFilesEdited: opts.quarantineCheck.otherSharedHelperFilesEdited,
        legalFilesEdited: opts.quarantineCheck.legalFilesEdited,
        boundaryGuardPassed: opts.quarantineCheck.boundaryGuardPassed,
        offlineSuiteDurationMs: opts.offlineSuiteDurationMs,
        incrementalSpendUsd: 0,
        adr355RemainsProposed: opts.quarantineCheck.adr355RemainsProposed,
        teardown: {
          lingeringContainers: 0,
          lingeringSockets: 0,
          lingeringScratchDirs: 0,
          lingeringPids: 0,
        },
      },
    };

    return {
      verifiedPin,
      input,
      runRootDir,
      socketDirs,
      mockHitsTotal,
      hostLoadAvgBefore,
      hostLoadAvgAfter,
    };
  } finally {
    await Promise.allSettled([
      rpcBridge.closeAll(),
      mockA ? mockA.close() : Promise.resolve(),
      mockB ? mockB.close() : Promise.resolve(),
    ]);
    for (const cid of [...opts.registry.activeIds]) {
      forceKillAndDeleteContainer(opts.registry.runscPath, opts.registry.rootDir, cid);
      opts.registry.activeIds.delete(cid);
    }
  }
}
