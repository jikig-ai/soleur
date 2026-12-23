import { createServer, request, type IncomingHttpHeaders, type Server } from "node:http";
import { readFileSync } from "node:fs";
import { Server as NetServer, type AddressInfo } from "node:net";
import path from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";

const obs = vi.hoisted(() => ({ mirrorWithDebounce: vi.fn(), reportSilentFallback: vi.fn() }));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  ...obs,
}));

import { stripComments } from "./helpers/strip-comments";
import { AgentSessionsPausedError } from "@/server/agent-shim-enforcement";
import { applyModelRelay, MODEL_RELAY_UPSTREAM, startModelRelay, startModelRelayAtBoot, stopModelRelay } from "@/server/model-relay";

interface Seen { method?: string; url?: string; headers: IncomingHttpHeaders; body: string }
const open: Server[] = [];

/** A stand-in for the API host, so no test leaves the machine. */
async function upstream(reply: (seen: Seen, res: import("node:http").ServerResponse) => void) {
  const seen: Seen[] = [];
  const srv = createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      const s = { method: req.method, url: req.url, headers: req.headers, body };
      seen.push(s);
      reply(s, res);
    });
  });
  open.push(srv);
  await new Promise<void>((r) => srv.listen(0, "127.0.0.1", r));
  return { seen, url: `http://127.0.0.1:${(srv.address() as AddressInfo).port}` };
}

const base = () => {
  const env: Record<string, string> = {};
  applyModelRelay(env);
  return env.ANTHROPIC_BASE_URL;
};

function send(path: string, opts: { method?: string; headers?: Record<string, string>; body?: string } = {}) {
  return new Promise<{ status: number; headers: IncomingHttpHeaders; body: string }>((resolve, reject) => {
    const req = request(`${base()}${path}`, { method: opts.method ?? "POST", headers: opts.headers }, (res) => {
      let body = "";
      res.on("data", (c) => (body += c));
      res.on("end", () => resolve({ status: res.statusCode ?? 0, headers: res.headers, body }));
      res.on("error", reject);
    });
    req.on("error", reject);
    req.end(opts.body);
  });
}

afterEach(async () => {
  await stopModelRelay();
  for (const s of open.splice(0)) {
    s.closeAllConnections();
    s.close();
  }
  vi.unstubAllEnvs();
  vi.clearAllMocks();
});

describe("model relay", () => {
  it("has one fixed production upstream", () => {
    expect(MODEL_RELAY_UPSTREAM).toBe("https://api.anthropic.com");
  });

  it("listens on loopback only", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    expect(base()).toMatch(/^http:\/\/127\.0\.0\.1:\d+$/);
  });

  it.each(["/v1/messages", "/v1/messages?beta=true", "/v1/messages/count_tokens?beta=true"])(
    "passes POST %s through unchanged",
    async (path) => {
      const up = await upstream((_s, res) => {
        res.writeHead(200, { "content-type": "application/json", "request-id": "req_1" });
        res.end('{"ok":true}');
      });
      await startModelRelay({ upstream: up.url });
      const out = await send(path, {
        headers: { "x-api-key": "dummy", "anthropic-beta": "a,b", "content-type": "application/json" },
        body: '{"model":"m"}',
      });
      expect(out).toMatchObject({ status: 200, body: '{"ok":true}' });
      expect(out.headers["request-id"]).toBe("req_1");
      expect(up.seen).toHaveLength(1);
      expect(up.seen[0]).toMatchObject({ method: "POST", url: path, body: '{"model":"m"}' });
      expect(up.seen[0].headers).toMatchObject({ "x-api-key": "dummy", "anthropic-beta": "a,b", host: new URL(up.url).host });
    },
  );

  it.each([
    ["GET", "/v1/messages"],
    ["POST", "/v1/models"],
    ["POST", "/v1/messages/"],
    ["POST", "/v1/messages/batches"],
    ["POST", "/v1/messages/../models"],
    ["POST", "//v1/messages"],
    ["POST", "/v1/%6dessages"],
    ["GET", "/api/anything"],
  ])("refuses %s %s without contacting the upstream", async (method, path) => {
    const up = await upstream((_s, res) => res.end());
    await startModelRelay({ upstream: up.url });
    const port = Number(new URL(base()).port);
    const status = await new Promise<number>((resolve, reject) => {
      // `path` is sent raw: a URL object would normalise the traversal away before it reached the relay.
      const req = request({ host: "127.0.0.1", port, method, path }, (res) => {
        res.resume();
        resolve(res.statusCode ?? 0);
      });
      req.on("error", reject);
      req.end();
    });
    expect(status).toBe(404);
    expect(up.seen).toHaveLength(0);
  });

  it.each([401, 429, 529])("passes a %s and its headers through", async (status) => {
    const up = await upstream((_s, res) => {
      res.writeHead(status, { "retry-after": "7" });
      res.end('{"type":"error"}');
    });
    await startModelRelay({ upstream: up.url });
    const out = await send("/v1/messages", { body: "{}" });
    expect(out).toMatchObject({ status, body: '{"type":"error"}' });
    expect(out.headers["retry-after"]).toBe("7");
  });

  it("delivers a stream event before the upstream finishes", async () => {
    let finish = () => {};
    const up = await upstream((_s, res) => {
      res.writeHead(200, { "content-type": "text/event-stream" });
      res.write("event: ping\n\n");
      finish = () => res.end("event: message_stop\n\n");
    });
    await startModelRelay({ upstream: up.url });
    const chunks: string[] = [];
    await new Promise<void>((resolve, reject) => {
      const req = request(`${base()}/v1/messages`, { method: "POST" }, (res) => {
        res.on("data", (c) => {
          chunks.push(String(c));
          if (chunks.length === 1) finish(); // only reached if the first event was not held back
        });
        res.on("end", resolve);
      });
      req.on("error", reject);
      req.end("{}");
    });
    expect(chunks[0]).toBe("event: ping\n\n");
    expect(chunks.join("")).toBe("event: ping\n\nevent: message_stop\n\n");
  });

  it("closes the upstream request when the client aborts", async () => {
    let closed: () => void;
    const upstreamClosed = new Promise<void>((r) => (closed = r));
    const up = await upstream((_s, res) => {
      res.writeHead(200);
      res.write("x");
      res.on("close", () => closed());
    });
    await startModelRelay({ upstream: up.url });
    await new Promise<void>((resolve) => {
      const req = request(`${base()}/v1/messages`, { method: "POST" }, (res) => {
        res.on("error", () => {});
        res.once("data", () => {
          req.destroy();
          resolve();
        });
      });
      req.on("error", () => {});
      req.end("{}");
    });
    await upstreamClosed;
  });

  it("answers 502 when the upstream cannot be reached", async () => {
    const up = await upstream(() => {});
    const dead = open.pop()!;
    await new Promise((r) => dead.close(r));
    await startModelRelay({ upstream: up.url });
    const out = await send("/v1/messages", { body: "{}" });
    expect(out.status).toBe(502);
    expect(JSON.parse(out.body)).toMatchObject({ type: "error", error: { type: "api_error" } });
  });

  it("breaks the client's stream when the upstream breaks, so a cut reply is never read as complete", async () => {
    const up = await upstream((_s, res) => {
      res.writeHead(200);
      res.write("partial", () => res.destroy());
    });
    await startModelRelay({ upstream: up.url });
    await expect(send("/v1/messages", { body: "{}" })).rejects.toThrow();
  });
});

describe("applyModelRelay", () => {
  it("overrides any address already in the environment", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    const env = { ANTHROPIC_BASE_URL: "https://elsewhere.invalid" };
    applyModelRelay(env);
    expect(env.ANTHROPIC_BASE_URL).toMatch(/^http:\/\/127\.0\.0\.1:/);
  });

  it("keeps fine-grained tool streaming, which the CLI turns off for a custom address", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    const env: Record<string, string> = {};
    applyModelRelay(env);
    expect(env.CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING).toBe("1");
  });

  it("refuses a production session when the relay is not running, and reports it", () => {
    vi.stubEnv("NODE_ENV", "production");
    expect(() => applyModelRelay({})).toThrow(AgentSessionsPausedError);
    expect(obs.mirrorWithDebounce).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "agent-sandbox", tags: { check: "model_relay" } }),
      expect.any(String),
      expect.any(String),
    );
  });

  it("refuses again after the relay stops", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    vi.stubEnv("NODE_ENV", "production");
    expect(() => applyModelRelay({})).not.toThrow();
    await stopModelRelay();
    expect(() => applyModelRelay({})).toThrow(AgentSessionsPausedError);
  });

  it("leaves the environment alone outside production when no relay runs", () => {
    const env: Record<string, string> = {};
    applyModelRelay(env);
    expect(env).toEqual({});
  });

  it("reports a relay that cannot start at boot, and does not throw", async () => {
    const listen = vi.spyOn(NetServer.prototype, "listen").mockImplementation(function (this: NetServer) {
      queueMicrotask(() => this.emit("error", new Error("EMFILE")));
      return this;
    });
    startModelRelayAtBoot();
    await vi.waitFor(() => expect(obs.reportSilentFallback).toHaveBeenCalledTimes(1));
    listen.mockRestore();
    expect(obs.reportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ op: "shim-not-enforced", tags: { check: "model_relay" }, extra: { err: "Error: EMFILE" } }),
    );
  });

  it("is started once by the server's boot block", () => {
    const src = stripComments(readFileSync(path.join(__dirname, "../server/index.ts"), "utf8"), "server/index.ts");
    expect(src.match(/^ {2}startModelRelayAtBoot\(\);$/gm)).toHaveLength(1);
  });
});
