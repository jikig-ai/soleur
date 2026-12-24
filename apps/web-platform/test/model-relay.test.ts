import { Agent, createServer, request, type IncomingHttpHeaders, type Server } from "node:http";
import { readFileSync } from "node:fs";
import { createServer as createNetServer, Server as NetServer, type AddressInfo, type Socket } from "node:net";
import path from "node:path";
import { inspect } from "node:util";
import { afterEach, describe, expect, it, vi } from "vitest";

const obs = vi.hoisted(() => ({ mirrorWarnWithDebounce: vi.fn(), mirrorWithDebounce: vi.fn(), reportSilentFallback: vi.fn() }));
const logger = vi.hoisted(() => ({ debug: vi.fn(), info: vi.fn(), warn: vi.fn(), error: vi.fn() }));
vi.mock("@/server/logger", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/logger")>()),
  createChildLogger: () => logger,
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  ...obs,
}));

import { stripComments } from "./helpers/strip-comments";
import { AgentSessionsPausedError } from "@/server/agent-shim-enforcement";
import { applyModelRelay, MODEL_RELAY_PATHS, startModelRelay, startModelRelayAtBoot, stopModelRelay } from "@/server/model-relay";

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

/** Sent by `send`, and by the raw requests whose failure is logged. `afterEach` looks for it in what the relay's own logger and the
 *  mocked reports were given, not in `console` or other loggers. */
const SECRET = "dummy-secret";

function send(path: string, opts: { method?: string; headers?: Record<string, string>; body?: string } = {}) {
  return new Promise<{ status: number; headers: IncomingHttpHeaders; body: string }>((resolve, reject) => {
    const req = request(`${base()}${path}`, { method: opts.method ?? "POST", headers: { "x-api-key": SECRET, ...opts.headers } }, (res) => {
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
  // `inspect`, because JSON leaves out what an Error says.
  const calls = [...Object.values(logger), ...Object.values(obs)].map((f) => f.mock.calls);
  const written = inspect(calls, { depth: null, maxArrayLength: null, maxStringLength: null });
  vi.clearAllMocks();
  expect(written).not.toContain(SECRET);
});

describe("model relay", () => {
  it("forwards two paths and no other", () => {
    expect([...MODEL_RELAY_PATHS]).toEqual(["/v1/messages", "/v1/messages/count_tokens"]);
  });

  it("listens on loopback only", async () => {
    const listen = vi.spyOn(NetServer.prototype, "listen");
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    const bound = (listen.mock.contexts[0] as NetServer).address() as AddressInfo;
    listen.mockRestore();
    expect(bound.address).toBe("127.0.0.1");
    expect(base()).toBe(`http://127.0.0.1:${bound.port}`);
  });

  it("logs no header, query string or body, on a served, a refused and a failed request", async () => {
    const up = await upstream((_s, res) => res.end("{}"));
    await startModelRelay({ upstream: up.url });
    const opts = { headers: { authorization: `Bearer ${SECRET}` }, body: `{"m":"${SECRET}"}` };
    expect((await send("/v1/messages", opts)).status).toBe(200);
    expect((await send(`/v1/models?k=${SECRET}`, opts)).status).toBe(404);
    const srv = open.pop()!;
    srv.closeAllConnections();
    await new Promise((r) => srv.close(r));
    expect((await send(`/v1/messages?k=${SECRET}`, opts)).status).toBe(502);
    const logged = JSON.stringify(logger.warn.mock.calls); // the refusal and the failure did log something; afterEach reads it all
    expect(logged).toContain("refused a request");
    expect(logged).toContain("upstream request failed");
  });

  it("does not forward per-connection headers, or the ones `Connection` names, in either direction", async () => {
    const up = await upstream((_s, res) => {
      res.writeHead(200, { connection: "x-hop-reply", "x-hop-reply": "1", "x-kept-reply": "1" });
      res.end("{}");
    });
    await startModelRelay({ upstream: up.url });
    const out = await send("/v1/messages", {
      headers: { connection: "x-hop", "x-hop": "1", te: "trailers", "proxy-authorization": "dummy", "x-kept": "1" },
      body: "{}",
    });
    expect(up.seen[0].headers).toMatchObject({ "x-kept": "1" });
    for (const h of ["x-hop", "te", "proxy-authorization"]) expect(up.seen[0].headers, h).not.toHaveProperty(h);
    expect(out.headers).toMatchObject({ "x-kept-reply": "1" });
    expect(out.headers).not.toHaveProperty("x-hop-reply");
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
    ["PUT", "/v1/messages"],
    ["POST", "/v1/models"],
    ["POST", "/v1/messages/count_tokens/x"],
    ["POST", "/v1/models/../messages"],
    ["POST", "http://elsewhere.invalid/v1/messages"],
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

  it.each(["before the reply", "during the reply"])("closes the upstream request when the client leaves %s, and reports no fault", async (when) => {
    let closed: () => void;
    const upstreamClosed = new Promise<void>((r) => (closed = r));
    let leave = () => {};
    const up = await upstream((_s, res) => {
      res.on("close", () => closed());
      if (when === "before the reply") return leave();
      res.writeHead(200);
      res.write("x");
    });
    await startModelRelay({ upstream: up.url });
    logger.warn.mockClear(); // the start logs too
    const req = request(`${base()}/v1/messages`, { method: "POST", headers: { "x-api-key": SECRET } }, (res) => {
      res.on("error", () => {});
      res.once("data", () => leave());
    });
    leave = () => void req.destroy();
    req.on("error", () => {});
    req.end("{}");
    await upstreamClosed;
    expect((await send("/v1/messages/x")).status).toBe(404); // a round trip, so the relay has seen the close as well
    expect(logger.warn.mock.calls.map((c) => c[1])).toEqual(["model-relay: refused a request that is not a model call"]);
  });

  it("releases the upstream request after an early answer, with the upload unfinished", async () => {
    let released: () => void;
    const upstreamReleased = new Promise<void>((r) => (released = r));
    const srv = createServer((req, res) => {
      req.on("error", () => {});
      req.socket.on("close", () => released());
      res.writeHead(413);
      res.end("{}"); // before the body has arrived
    });
    srv.keepAliveTimeout = 0; // or this server would close the idle socket itself, and the test would pass without the relay's help
    open.push(srv);
    await new Promise<void>((r) => srv.listen(0, "127.0.0.1", r));
    await startModelRelay({ upstream: `http://127.0.0.1:${(srv.address() as AddressInfo).port}` });
    await new Promise<void>((resolve) => {
      const req = request(`${base()}/v1/messages`, { method: "POST", headers: { "content-length": "1000" } }, (res) => {
        res.on("error", () => {});
        res.resume();
        res.on("end", () => {
          req.destroy();
          resolve();
        });
      });
      req.on("error", () => {});
      req.write("{");
    });
    await upstreamReleased;
  });

  it.each([
    ["answers before the body has arrived", 413],
    ["cannot be reached", 502],
  ])("still reads the rest of an upload when the upstream %s, so the client's connection is usable again", async (_name, status) => {
    const srv = createNetServer((socket) => {
      socket.on("error", () => {});
      socket.once("data", () => {
        socket.pause(); // and reads no more of the upload
        socket.write("HTTP/1.1 413 Too Large\r\ncontent-length: 2\r\n\r\n{}");
      });
    });
    await new Promise<void>((r) => srv.listen(0, "127.0.0.1", r));
    const url = `http://127.0.0.1:${(srv.address() as AddressInfo).port}`;
    if (status === 502) await new Promise((r) => srv.close(r));
    await startModelRelay({ upstream: url });
    const agent = new Agent({ keepAlive: true, maxSockets: 1 });
    const post = (body: Buffer) =>
      new Promise<number>((resolve, reject) => {
        const req = request(`${base()}/v1/messages`, { method: "POST", agent }, (res) => {
          res.resume();
          res.on("end", () => resolve(res.statusCode ?? 0));
        });
        req.on("error", reject);
        req.end(body);
      });
    try {
      // More than the socket buffers hold, so the second request waits until the first upload has been read.
      expect(await Promise.all([post(Buffer.alloc(8_000_000)), post(Buffer.from("{}"))])).toEqual([status, status]);
    } finally {
      agent.destroy();
      srv.close();
    }
  });

  it.each([
    ["a protocol switch with upgrade headers", "101 Switching Protocols\r\nconnection: upgrade\r\nupgrade: x", 101],
    ["a protocol switch without upgrade headers", "101 Switching Protocols", 101],
    ["a status no HTTP reply may carry", "099 Odd\r\ncontent-length: 0", 99],
  ])("answers 502 to %s, logs it, closes the upstream connection and keeps running", async (_name, head, status) => {
    let closed!: () => void;
    const upstreamClosed = new Promise<void>((r) => (closed = r));
    const raw = createNetServer((socket) => {
      socket.on("error", () => {});
      socket.on("close", closed);
      socket.once("data", () => socket.write(`HTTP/1.1 ${head}\r\n\r\n`));
    });
    await new Promise<void>((r) => raw.listen(0, "127.0.0.1", r));
    try {
      await startModelRelay({ upstream: `http://127.0.0.1:${(raw.address() as AddressInfo).port}` });
      logger.warn.mockClear(); // the start logs too
      const out = await send("/v1/messages", { body: "{}" });
      expect(out.status).toBe(502);
      expect(JSON.parse(out.body)).toMatchObject({ type: "error", error: { type: "api_error" } });
      const message = "model-relay: refused an invalid upstream reply";
      expect(logger.warn.mock.calls).toEqual([[{ status }, message]]);
      expect(obs.mirrorWarnWithDebounce.mock.calls).toEqual([
        [null, { feature: "model-relay", op: "model-relay-upstream", message, extra: { status } }, "model-relay", "refused an invalid upstream reply"],
      ]);
      await upstreamClosed;
      expect((await send("/v1/models")).status).toBe(404);
    } finally {
      raw.close();
    }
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

  const close = (s: Socket) => void s.end();
  const reset = (s: Socket) => void s.resetAndDestroy();
  const sized = "content-length: 100\r\n\r\nabc";
  const chunked = "transfer-encoding: chunked\r\n\r\n3\r\nabc\r\n"; // as a streamed answer comes
  it.each([
    ["closes", "sized", close, sized, { status: 200 }],
    ["closes", "chunked", close, chunked, { status: 200 }],
    ["resets", "sized", reset, sized, { status: 200, code: "ECONNRESET" }],
    ["resets", "chunked", reset, chunked, { status: 200, code: "ECONNRESET" }],
  ])("breaks the client's stream and says so once when the upstream %s in the middle of a %s reply", async (_how, _framing, cut, reply, detail) => {
    let socket!: Socket;
    const raw = createNetServer((s) => {
      socket = s;
      s.on("error", () => {});
      s.once("data", () => s.write(`HTTP/1.1 200 OK\r\n${reply}`));
    });
    await new Promise<void>((r) => raw.listen(0, "127.0.0.1", r));
    try {
      await startModelRelay({ upstream: `http://127.0.0.1:${(raw.address() as AddressInfo).port}` });
      logger.warn.mockClear(); // the start logs too
      await expect(
        new Promise((resolve, reject) => {
          const req = request(`${base()}/v1/messages`, { method: "POST", headers: { "x-api-key": SECRET } }, (res) => {
            res.once("data", () => cut(socket)); // only once the relay has passed the beginning on
            res.on("end", resolve);
            res.on("error", reject);
          });
          req.on("error", reject);
          req.end("{}");
        }),
      ).rejects.toThrow();
      const message = "model-relay: upstream reply cut short";
      expect(logger.warn.mock.calls).toEqual([[detail, message]]);
      expect(obs.mirrorWarnWithDebounce.mock.calls).toEqual([
        [null, { feature: "model-relay", op: "model-relay-upstream", message, extra: detail }, "model-relay", "upstream reply cut short"],
      ]);
    } finally {
      raw.close();
    }
  });
});

describe("starting and stopping", () => {
  it("two starts at once open one listener", async () => {
    const listen = vi.spyOn(NetServer.prototype, "listen");
    await Promise.all([startModelRelay({ upstream: "http://127.0.0.1:9" }), startModelRelay({ upstream: "http://127.0.0.1:9" })]);
    const calls = listen.mock.calls.length;
    listen.mockRestore();
    expect(calls).toBe(1);
  });

  it("a stop during a start leaves nothing running", async () => {
    const starting = startModelRelay({ upstream: "http://127.0.0.1:9" });
    await stopModelRelay();
    await starting;
    vi.stubEnv("NODE_ENV", "production");
    expect(() => applyModelRelay({})).toThrow(AgentSessionsPausedError);
  });

  it("a start during a stop leaves the relay running", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    const stopping = stopModelRelay();
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    await stopping;
    vi.stubEnv("NODE_ENV", "production");
    expect(() => applyModelRelay({})).not.toThrow();
  });

  it("can start after a failed start", async () => {
    const listen = vi.spyOn(NetServer.prototype, "listen").mockImplementationOnce(function (this: NetServer) {
      queueMicrotask(() => this.emit("error", new Error("EMFILE")));
      return this;
    });
    await expect(startModelRelay({ upstream: "http://127.0.0.1:9" })).rejects.toThrow("EMFILE");
    listen.mockRestore();
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    expect(base()).toMatch(/^http:/);
  });

  it("is visible to a second copy of the module in the same process, as in a Next route bundle", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    vi.resetModules();
    const second = await import("@/server/model-relay");
    expect(second.applyModelRelay).not.toBe(applyModelRelay);
    const env: Record<string, string> = {};
    second.applyModelRelay(env);
    expect(env.ANTHROPIC_BASE_URL).toBe(base());
  });
});

describe("applyModelRelay", () => {
  it("removes the variables that would make the CLI ignore the address", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    const env: Record<string, string> = {
      ANTHROPIC_UNIX_SOCKET: "/x",
      ...Object.fromEntries(
        ["BEDROCK", "VERTEX", "FOUNDRY", "ANTHROPIC_AWS", "ANTHROPIC_GOOGLE_CLOUD", "MANTLE", "A_LATER_PROVIDER"].map((p) => [`CLAUDE_CODE_USE_${p}`, "1"]),
      ),
      _CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL: "1",
      PATH: "/usr/bin",
    };
    applyModelRelay(env);
    expect(Object.keys(env).sort()).toEqual([
      "ANTHROPIC_BASE_URL", "CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS", "CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING", "PATH",
    ]);
  });

  it("overrides any address already in the environment", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    const env = { ANTHROPIC_BASE_URL: "https://elsewhere.invalid" };
    applyModelRelay(env);
    expect(env.ANTHROPIC_BASE_URL).toMatch(/^http:\/\/127\.0\.0\.1:/);
  });

  it("keeps fine-grained tool streaming and the limit on a silent stream, which the CLI changes for a custom address", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    const env: Record<string, string> = {};
    applyModelRelay(env);
    expect(env.CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING).toBe("1");
    expect(env.CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS).toBe("180000");
  });

  it("refuses a production session while the relay is still starting", async () => {
    vi.stubEnv("NODE_ENV", "production");
    const starting = startModelRelay({ upstream: "http://127.0.0.1:9" });
    expect(() => applyModelRelay({})).toThrow(AgentSessionsPausedError);
    await starting;
  });

  it("refuses a production session when the relay is not running, and reports it", () => {
    vi.stubEnv("NODE_ENV", "production");
    expect(() => applyModelRelay({})).toThrow(AgentSessionsPausedError);
    expect(obs.mirrorWithDebounce).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "agent-sandbox", tags: { check: "model_relay" }, extra: { phase: "refusal" } }),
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
    expect(await startModelRelayAtBoot()).toBe(false);
    listen.mockRestore();
    expect(obs.reportSilentFallback).toHaveBeenCalledTimes(1);
    expect(obs.reportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ op: "shim-not-enforced", tags: { check: "model_relay" }, extra: { phase: "boot", err: "Error: EMFILE" } }),
    );
  });

  it("reports a start that throws before it listens, and does not throw either", async () => {
    const create = vi.spyOn(NetServer.prototype, "on").mockImplementation(() => {
      throw new Error("no listener");
    });
    let started: Promise<boolean> | undefined;
    try {
      started = startModelRelayAtBoot();
    } finally {
      create.mockRestore();
    }
    expect(await started).toBe(false);
    expect(obs.reportSilentFallback).toHaveBeenCalledWith(null, expect.objectContaining({ extra: { phase: "boot", err: "Error: no listener" } }));
  });

  it("is started once by the server's boot block, and the outer-wrap probe runs only once it is up", () => {
    const src = stripComments(readFileSync(path.join(__dirname, "../server/index.ts"), "utf8"), "server/index.ts");
    expect(src.match(/^ {2}const relayStarted = startModelRelayAtBoot\(\);$/gm)).toHaveLength(1);
    expect(src.match(/^ {6}void relayStarted\n {8}\.then\(\(up\) => \(up \? verifyOuterWrapInterpose\(\) : undefined\)\)$/gm)).toHaveLength(1);
  });
});
