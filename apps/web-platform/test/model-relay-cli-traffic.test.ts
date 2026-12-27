// The unit tests prove the address is set. This one starts the installed CLI with the production options and watches where it
// connects. A recording proxy stands in for the network: a connection to any outside host shows up there as a CONNECT, and is
// refused, so nothing leaves the machine. Without the relay the same setup must see such a connection, or it proves nothing.
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import path from "node:path";
import { query } from "@anthropic-ai/claude-agent-sdk";
import { afterEach, describe, expect, it } from "vitest";

import { buildAgentQueryOptions } from "@/server/agent-runner-query-options";
import { startModelRelay, stopModelRelay } from "@/server/model-relay";
import { resolveWorkspaceMode } from "@/server/workspace-mode";

const cleanups: Array<() => void> = [];
afterEach(async () => {
  await stopModelRelay();
  for (const c of cleanups.splice(0)) c();
});

async function listen(srv: Server): Promise<string> {
  await new Promise<void>((r) => srv.listen(0, "127.0.0.1", r));
  cleanups.push(() => {
    srv.closeAllConnections();
    srv.close();
  });
  return `http://127.0.0.1:${(srv.address() as AddressInfo).port}`;
}

const event = (type: string, data: object) => `event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`;
const REPLY = [
  event("message_start", { message: { id: "msg_1", type: "message", role: "assistant", model: "m", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } } }),
  event("content_block_start", { index: 0, content_block: { type: "text", text: "" } }),
  event("content_block_delta", { index: 0, delta: { type: "text_delta", text: "ok" } }),
  event("content_block_stop", { index: 0 }),
  event("message_delta", { delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 1 } }),
  event("message_stop", {}),
].join("");

async function run(scheme: "api_key" | "oauth_token", relay: boolean) {
  const outside: string[] = [];
  const relayed: string[] = [];
  const api = createServer((req, res) => {
    relayed.push(`${req.method} ${(req.url ?? "").split("?")[0]}`);
    req.resume();
    req.on("end", () => {
      res.writeHead(200, { "content-type": "text/event-stream" });
      res.end(REPLY);
    });
  });
  const network = createServer((req, res) => {
    outside.push(req.url ?? "");
    res.writeHead(502).end();
  });
  network.on("connect", (req, socket) => {
    outside.push(req.url ?? "");
    socket.end("HTTP/1.1 502 Bad Gateway\r\n\r\n");
  });
  const apiUrl = await listen(api);
  const networkUrl = await listen(network);
  if (relay) await startModelRelay({ upstream: apiUrl });

  const root = mkdtempSync(path.join(tmpdir(), "model-relay-"));
  cleanups.push(() => rmSync(root, { recursive: true, force: true }));
  const plugin = path.join(root, "plugin");
  const workspace = path.join(root, "workspace");
  const home = path.join(root, "home");
  for (const d of [path.join(plugin, ".claude-plugin"), workspace, home]) mkdirSync(d, { recursive: true });
  writeFileSync(path.join(plugin, ".claude-plugin", "plugin.json"), '{"name":"fixture","version":"0.0.0"}');

  const abort = new AbortController();
  const opts = buildAgentQueryOptions({
    workspacePath: workspace,
    pluginPath: plugin,
    mode: resolveWorkspaceMode("command_center"),
    credential: { value: scheme === "api_key" ? "sk-ant-api03-dummy" : "sk-ant-oat01-dummy", scheme },
    serviceTokens: {},
    systemPrompt: "Reply ok.",
    maxTurns: 1,
    abortController: abort,
    canUseTool: async () => ({ behavior: "deny", message: "no tool runs here" }),
  } as unknown as Parameters<typeof buildAgentQueryOptions>[0]);
  // No command runs in this test, and a CI runner has no shim: only the network path is under test.
  delete opts.sandbox;
  opts.env = { ...opts.env, HOME: home, HTTPS_PROXY: networkUrl, HTTP_PROXY: networkUrl, NO_PROXY: "127.0.0.1" };

  // Without the relay nothing can answer, so stop at the first outside connection instead of waiting out the CLI's retries.
  const poll = setInterval(() => {
    if (!relay && outside.length > 0) abort.abort();
  }, 50);
  let result: string | undefined;
  try {
    for await (const msg of query({ prompt: "hi", options: opts })) if (msg.type === "result") result = msg.subtype;
  } catch (err) {
    if (!abort.signal.aborted) throw err;
  } finally {
    clearInterval(poll);
  }
  return { outside, relayed, result };
}

describe.each(["api_key", "oauth_token"] as const)("the installed CLI with a %s credential", (scheme) => {
  it("reaches the model through the relay and connects to nothing else", async () => {
    const { outside, relayed, result } = await run(scheme, true);
    expect(result).toBe("success");
    expect(relayed.length).toBeGreaterThan(0);
    expect(new Set(relayed)).toEqual(new Set(["POST /v1/messages"]));
    expect(outside).toEqual([]);
  }, 60_000);

  it("positive control: without the relay the same setup sees it contact the API host", async () => {
    const { outside } = await run(scheme, false);
    expect(outside).toContain("api.anthropic.com:443");
  }, 60_000);
});
