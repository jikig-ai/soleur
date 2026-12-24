// Sentry instruments every HTTP request in the server process: it adds trace headers to outgoing ones and attaches the headers of an
// incoming one to any event captured while it is handled. The relay opts out of both. Real SDK, no network: events stay in memory.
import { once } from "node:events";
import { createServer, request, type IncomingHttpHeaders, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import * as Sentry from "@sentry/nextjs";
import { afterAll, beforeAll, expect, it, vi } from "vitest";

const logger = vi.hoisted(() => ({ debug: vi.fn(), info: vi.fn(), warn: vi.fn(), error: vi.fn() }));
vi.mock("@/server/logger", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/logger")>()),
  createChildLogger: () => logger,
}));

import { applyModelRelay, startModelRelay, stopModelRelay } from "@/server/model-relay";

const events: Sentry.ErrorEvent[] = [];
const servers: Server[] = [];
const seen: IncomingHttpHeaders[] = [];
let upstreamUrl = "";

async function listen(handler: Parameters<typeof createServer>[1]): Promise<string> {
  const srv = createServer(handler);
  servers.push(srv);
  await new Promise<void>((r) => srv.listen(0, "127.0.0.1", r));
  return `http://127.0.0.1:${(srv.address() as AddressInfo).port}`;
}

/** Sends one POST from outside Sentry's instrumentation, as the CLI (another process) does. */
const post = (url: string, headers: Record<string, string>, body = "{}") =>
  Sentry.suppressTracing(
    () =>
      new Promise<void>((resolve, reject) => {
        const req = request(url, { method: "POST", headers }, (res) => {
          res.resume();
          res.on("end", resolve);
        });
        req.on("error", reject);
        req.end(body);
      }),
  );

beforeAll(async () => {
  Sentry.init({
    dsn: "https://public@localhost/1",
    release: "web-platform@test",
    tracesSampleRate: 1,
    transport: () => ({ send: async () => ({}), flush: async () => true }),
    beforeSend: (event) => {
      events.push(event);
      return null;
    },
  });
  upstreamUrl = await listen((req, res) => {
    seen.push(req.headers);
    req.resume();
    res.end("{}");
  });
  await startModelRelay({ upstream: upstreamUrl });
});

afterAll(async () => {
  await stopModelRelay();
  for (const s of servers) {
    s.closeAllConnections();
    s.close();
  }
  await Sentry.close(100);
});

const relayUrl = () => {
  const env: Record<string, string> = {};
  applyModelRelay(env);
  return env.ANTHROPIC_BASE_URL;
};

it("control: a plain request from this process does carry Sentry's headers", async () => {
  seen.length = 0;
  await new Promise<void>((resolve, reject) => {
    const req = request(upstreamUrl, { method: "POST" }, (res) => {
      res.resume();
      res.on("end", resolve);
    });
    req.on("error", reject);
    req.end("{}");
  });
  expect(seen[0]).toHaveProperty("sentry-trace");
});

it("the relay forwards the caller's headers and adds none", async () => {
  seen.length = 0;
  await post(`${relayUrl()}/v1/messages`, { "x-api-key": "dummy", "anthropic-beta": "a", "content-length": "2" });
  expect(Object.keys(seen[0]).sort()).toEqual(["anthropic-beta", "connection", "content-length", "host", "x-api-key"]);
});

it("an event captured when a forwarded request has been read carries none of its headers or body", async () => {
  const headers = { "x-session-marker": "marker-value", "content-type": "application/json" };
  const body = JSON.stringify({ prompt: "body-marker" });
  events.length = 0;
  const plain = await listen((req, res) => {
    req.on("data", () => {}); // Sentry records what such a listener sees; the relay's pipe adds one too
    // A promise, so the capture runs in this request's own context and after Sentry's listener for "end", which stores the body.
    void once(req, "end").then(() => {
      Sentry.captureMessage("in a plain server");
      res.end();
    });
  });
  await post(plain, headers, body);
  // An upstream that dies once it has the body: the relay logs that from inside its own request.
  await stopModelRelay();
  const dying = await listen((req) => void req.resume().on("end", () => req.socket.destroy()));
  await startModelRelay({ upstream: dying });
  logger.warn.mockImplementationOnce(() => void Sentry.captureMessage("in the relay"));
  await post(`${relayUrl()}/v1/messages`, headers, body);
  await Sentry.flush(500);
  expect(events.map((e) => e.message)).toEqual(["in a plain server", "in the relay", "model-relay: upstream request failed"]);
  expect(JSON.stringify(events[0])).toContain("body-marker"); // control
  expect(JSON.stringify(events.slice(1))).not.toMatch(/body-marker|marker-value/);
});

it("an event captured while the relay handles a request carries nothing of that request", async () => {
  const headers = { "x-session-marker": "marker-value" };
  events.length = 0;
  const plain = await listen((_req, res) => {
    Sentry.captureMessage("in a plain server");
    res.end();
  });
  await post(plain, headers);
  logger.warn.mockImplementationOnce(() => void Sentry.captureMessage("in the relay"));
  await post(`${relayUrl()}/not-allowed`, headers);
  await Sentry.flush(500);
  expect(events.map((e) => e.message)).toEqual(["in a plain server", "in the relay"]);
  expect(JSON.stringify(events[0])).toContain("marker-value"); // control
  expect(JSON.stringify(events[1])).not.toContain("marker-value");
});
