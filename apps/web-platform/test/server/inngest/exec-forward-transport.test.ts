// exec-forward-transport.test.ts — transport tests for the pinned-TLS forward
// client and the exec-step receiver (#9137, tasks 1.1 + 1.3). Real sockets
// against synthesized TLS material (test/helpers/proxy-test-tls.ts, SAN
// IP:127.0.0.1); no fixture files (cq-test-fixtures-synthesized-only).
//
// Covers: header/marker/query/body wire fidelity, streamed pass-through
// (first chunk before upstream completes — the behavioural Guard-3 row),
// fail-closed forward errors (no CA, untrusted CA), and receiver admission
// (peer allowlist, marker requirement, emit-to-shared-server transport).

import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer as createHttpServer, type Server as HttpServer } from "node:http";
import { createServer as createHttpsServer, request as httpsRequest } from "node:https";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { connect as tlsConnect } from "node:tls";
import {
  brotliCompressSync,
  constants as zlibConstants,
  createBrotliCompress,
  createGzip,
  deflateSync,
  gunzipSync,
  gzipSync,
} from "node:zlib";
import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { makeProxyTestTls, type ProxyTestTls } from "../../helpers/proxy-test-tls";

const { mockReport, mockLogWarn } = vi.hoisted(() => ({
  mockReport: vi.fn(),
  mockLogWarn: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReport,
  warnSilentFallback: vi.fn(),
  infoSilentFallback: vi.fn(),
}));
vi.mock("@/server/logger", async (importOriginal) => {
  const m = await importOriginal<typeof import("@/server/logger")>();
  return {
    ...m,
    createChildLogger: (name: string) => {
      const real = m.createChildLogger(name) as unknown as Record<string, unknown>;
      return new Proxy(real, {
        get(target, prop) {
          if (prop === "warn") {
            return (...a: unknown[]) => {
              mockLogWarn(...a);
              return (target.warn as (...x: unknown[]) => unknown)(...a);
            };
          }
          return target[prop as string];
        },
      });
    },
  };
});

import {
  EXEC_FORWARD_HEADER,
  EXEC_FORWARD_PORT,
} from "@/server/inngest/exec-placement";
import {
  PlacementForwardError,
  __resetExecForwardKexLogForTests,
  buildForwardHeaders,
  forwardStepCall,
  resolveUpstreamEncoding,
} from "@/server/inngest/exec-forward-client";
import { startInngestExecReceiver } from "@/server/inngest-exec-receiver";

let tls: ProxyTestTls;
beforeAll(() => {
  tls = makeProxyTestTls();
});

afterAll(() => {
  tls.cleanup();
});

afterEach(() => {
  vi.clearAllMocks();
  vi.unstubAllEnvs();
  __resetExecForwardKexLogForTests();
});

interface SeenRequest {
  method?: string;
  url?: string;
  headers: Record<string, string | string[] | undefined>;
  body: Buffer;
}

function closeAll(...servers: (HttpServer | import("node:https").Server | null | undefined)[]): Promise<void> {
  return Promise.all(
    servers.map(
      (s) =>
        new Promise<void>((resolve) => {
          if (!s) return resolve();
          s.closeAllConnections?.();
          s.close(() => resolve());
        }),
    ),
  ).then(() => undefined);
}

describe("buildForwardHeaders", () => {
  it("strips hop-by-hop + Host, keeps end-to-end headers, adds the marker", () => {
    const req = new Request("https://app.soleur.ai/api/inngest?fnId=x", {
      method: "POST",
      headers: {
        host: "app.soleur.ai",
        connection: "keep-alive, x-mock-hop",
        "x-mock-hop": "drop-me",
        "keep-alive": "timeout=5",
        "transfer-encoding": "chunked",
        "x-inngest-signature": "t=1&s=abc",
        "x-inngest-sdk": "inngest-js v4",
        "content-type": "application/json",
        "content-length": "17",
      },
    });
    const out = buildForwardHeaders(req);
    expect(out[EXEC_FORWARD_HEADER]).toBe("1");
    expect(out["x-inngest-signature"]).toBe("t=1&s=abc");
    expect(out["x-inngest-sdk"]).toBe("inngest-js v4");
    expect(out["content-type"]).toBe("application/json");
    for (const dropped of ["host", "connection", "x-mock-hop", "keep-alive", "transfer-encoding"]) {
      expect(Object.keys(out)).not.toContain(dropped);
    }
  });

  it("strips any inbound Accept-Encoding and sets canonical accept-encoding: identity (#14207)", () => {
    for (const inbound of ["gzip", "gzip, br", "deflate", undefined]) {
      const headers: Record<string, string> = {
        "x-inngest-signature": "t=1&s=abc",
        "content-type": "application/json",
      };
      if (inbound !== undefined) {
        headers["Accept-Encoding"] = inbound;
      }
      const req = new Request("https://app.soleur.ai/api/inngest?fnId=x", {
        method: "POST",
        headers,
      });
      const out = buildForwardHeaders(req);
      expect(out["accept-encoding"]).toBe("identity");
      expect(out[EXEC_FORWARD_HEADER]).toBe("1");
      const aeKeys = Object.keys(out).filter((k) => k.toLowerCase() === "accept-encoding");
      expect(aeKeys).toEqual(["accept-encoding"]);
    }
  });
});

describe("resolveUpstreamEncoding (#14207)", () => {
  it("classifies identity, single supported, stacked, whitespace, and unknown Content-Encoding headers", () => {
    expect(resolveUpstreamEncoding(undefined)).toEqual({ kind: "identity" });
    expect(resolveUpstreamEncoding("")).toEqual({ kind: "identity" });
    expect(resolveUpstreamEncoding("   ")).toEqual({ kind: "identity" });
    expect(resolveUpstreamEncoding(", , ")).toEqual({ kind: "identity" });
    expect(resolveUpstreamEncoding("identity")).toEqual({ kind: "identity" });
    expect(resolveUpstreamEncoding("IDENTITY, identity")).toEqual({ kind: "identity" });

    expect(resolveUpstreamEncoding("gzip")).toEqual({ kind: "decompress", encoding: "gzip" });
    expect(resolveUpstreamEncoding("\tgzip\t")).toEqual({ kind: "decompress", encoding: "gzip" });
    expect(resolveUpstreamEncoding("GZIP")).toEqual({ kind: "decompress", encoding: "gzip" });
    expect(resolveUpstreamEncoding("x-gzip")).toEqual({ kind: "decompress", encoding: "gzip" });
    expect(resolveUpstreamEncoding("gzip, identity")).toEqual({ kind: "decompress", encoding: "gzip" });
    expect(resolveUpstreamEncoding(["gzip", "identity"])).toEqual({ kind: "decompress", encoding: "gzip" });
    expect(resolveUpstreamEncoding("deflate")).toEqual({ kind: "decompress", encoding: "deflate" });
    expect(resolveUpstreamEncoding("br")).toEqual({ kind: "decompress", encoding: "br" });

    expect(resolveUpstreamEncoding("zstd")).toEqual({ kind: "unsupported", raw: "zstd" });
    expect(resolveUpstreamEncoding("compress")).toEqual({ kind: "unsupported", raw: "compress" });
    expect(resolveUpstreamEncoding("gzip;q=1")).toEqual({ kind: "unsupported", raw: "gzip;q=1" });
    expect(resolveUpstreamEncoding("gzip, gzip")).toEqual({ kind: "unsupported", raw: "gzip, gzip" });
    expect(resolveUpstreamEncoding(["gzip", "gzip"])).toEqual({ kind: "unsupported", raw: "gzip, gzip" });
    expect(resolveUpstreamEncoding("gzip, br")).toEqual({ kind: "unsupported", raw: "gzip, br" });
    expect(resolveUpstreamEncoding(["gzip", "br"])).toEqual({ kind: "unsupported", raw: "gzip, br" });
  });
});

describe("forwardStepCall", () => {
  it("forwards method/path/query/headers/body verbatim + marker over pinned TLS", async () => {
    const seen: SeenRequest[] = [];
    const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (req, res) => {
      const chunks: Buffer[] = [];
      req.on("data", (c) => chunks.push(c));
      req.on("end", () => {
        seen.push({
          method: req.method,
          url: req.url,
          headers: req.headers,
          body: Buffer.concat(chunks),
        });
        res.writeHead(201, { "content-type": "application/json" });
        res.end('{"ok":true}');
      });
    });
    await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
    const port = (upstream.address() as AddressInfo).port;

    const body = '{"event":{"name":"app/test"},"ctx":{"fn_id":"x"},"steps":{}}';
    const req = new Request(
      "https://app.soleur.ai/api/inngest?fnId=soleur-runtime-agent-on-spawn-requested&stepId=s&deployId=d",
      {
        method: "POST",
        headers: {
          "x-inngest-signature": "t=1700000000&s=deadbeef",
          "x-inngest-sdk": "inngest-js v4",
          "x-request-id": "rid-1",
          "content-type": "application/json",
          "content-length": String(body.length),
        },
        body,
      },
    );
    const res = await forwardStepCall(req, {
      ca: tls.CERT,
      target: `https://127.0.0.1:${port}/api/inngest`,
    });
    expect(res.status).toBe(201);
    expect(await res.text()).toBe('{"ok":true}');

    expect(seen).toHaveLength(1);
    const got = seen[0];
    expect(got.method).toBe("POST");
    expect(got.url).toBe(
      "/api/inngest?fnId=soleur-runtime-agent-on-spawn-requested&stepId=s&deployId=d",
    );
    expect(got.body.toString()).toBe(body);
    expect(got.headers["x-inngest-signature"]).toBe("t=1700000000&s=deadbeef");
    expect(got.headers["x-request-id"]).toBe("rid-1");
    expect(got.headers[EXEC_FORWARD_HEADER]).toBe("1");
    expect(got.headers.host).toBe(`127.0.0.1:${port}`); // target's own Host
    await closeAll(upstream);
  });

  it("streams the response: the first chunk arrives before the upstream completes", async () => {
    const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
      res.writeHead(201, { "content-type": "application/json" });
      res.write("chunk-1 ");
      setTimeout(() => {
        res.write("chunk-2");
        res.end();
      }, 150);
    });
    await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
    const port = (upstream.address() as AddressInfo).port;

    const res = await forwardStepCall(
      new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
      { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
    );
    expect(res.status).toBe(201);
    const reader = res.body!.getReader();
    const first = await reader.read(); // resolves while the upstream is still open
    expect(new TextDecoder().decode(first.value)).toContain("chunk-1");
    const rest: Uint8Array[] = [];
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      if (value) rest.push(value);
    }
    const tail = Buffer.concat(rest.map((c) => Buffer.from(c))).toString();
    expect(tail).toContain("chunk-2");
    await closeAll(upstream);
  });

  it("an untrusted CA fails closed with placement.forward_failed (never insecure)", async () => {
    const other = makeProxyTestTls();
    const upstream = createHttpsServer({ key: other.KEY, cert: other.CERT }, (_req, res) => {
      res.writeHead(200);
      res.end("ok");
    });
    await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
    const port = (upstream.address() as AddressInfo).port;
    await expect(
      forwardStepCall(
        new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
        { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
      ),
    ).rejects.toBeInstanceOf(PlacementForwardError);
    await closeAll(upstream);
    other.cleanup();
  });

  it("no pinned CA → placement.forward_failed before any dial", async () => {
    vi.stubEnv("PROXY_TLS_CERT", "");
    await expect(
      forwardStepCall(
        new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
        { target: "https://127.0.0.1:1/api/inngest" },
      ),
    ).rejects.toBeInstanceOf(PlacementForwardError);
  });

  it("exec host unreachable → placement.forward_failed (fail-closed, never local)", async () => {
    await expect(
      forwardStepCall(
        new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
        {
          ca: tls.CERT,
          target: "https://127.0.0.1:1/api/inngest",
          connectTimeoutMs: 2000,
        },
      ),
    ).rejects.toBeInstanceOf(PlacementForwardError);
  });

  it("requests accept-encoding: identity from a gzip-capable upstream so outer gzip produces single-decode JSON (#14207)", async () => {
    const seenAcceptEncoding: (string | string[] | undefined)[] = [];
    const payload = JSON.stringify({ status: 401, headers: { "x-inngest-sdk-handled": "true" }, body: "unauth" });
    const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (req, res) => {
      seenAcceptEncoding.push(req.headers["accept-encoding"]);
      const ae = String(req.headers["accept-encoding"] ?? "");
      if (ae.includes("gzip")) {
        const gz = gzipSync(payload);
        res.writeHead(201, {
          "content-type": "application/json",
          "content-encoding": "gzip",
          "content-length": String(gz.length),
        });
        res.end(gz);
      } else {
        res.writeHead(201, {
          "content-type": "application/json",
          "content-length": String(Buffer.byteLength(payload)),
        });
        res.end(payload);
      }
    });
    await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
    const port = (upstream.address() as AddressInfo).port;

    try {
      const req = new Request("https://app.soleur.ai/api/inngest?fnId=soleur-runtime-cron-content-generator", {
        method: "POST",
        headers: {
          "accept-encoding": "gzip, br",
          "content-type": "application/json",
          "x-inngest-signature": "t=1&s=0",
        },
        body: "{}",
      });
      const res = await forwardStepCall(req, {
        ca: tls.CERT,
        target: `https://127.0.0.1:${port}/api/inngest`,
      });
      expect(seenAcceptEncoding).toEqual(["identity"]);
      expect(res.status).toBe(201);
      expect(res.headers.get("content-encoding")).toBeNull();
      const rawBody = Buffer.from(await res.arrayBuffer());
      // Simulate Next.js sendResponse + outer compression() middleware on web-2:
      const outerCompressed = gzipSync(rawBody);
      const clientDecoded = gunzipSync(outerCompressed);
      expect(clientDecoded.subarray(0, 2).toString("hex")).not.toBe("1f8b");
      expect(JSON.parse(clientDecoded.toString("utf8"))).toEqual(JSON.parse(payload));
    } finally {
      await closeAll(upstream);
    }
  });

  it("defense-in-depth stream-decompresses gzip with Z_SYNC_FLUSH before upstream ends and strips content-encoding (#14207)", async () => {
    let releaseChunk2!: () => void;
    const chunk2Gate = new Promise<void>((r) => {
      releaseChunk2 = r;
    });
    const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
      res.writeHead(201, {
        "content-type": "application/json",
        "content-encoding": "gzip",
      });
      const gz = createGzip({ flush: zlibConstants.Z_SYNC_FLUSH });
      gz.pipe(res);
      gz.write("chunk-1 ");
      void chunk2Gate.then(() => {
        gz.end("chunk-2");
      });
    });
    await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
    const port = (upstream.address() as AddressInfo).port;

    try {
      const res = await forwardStepCall(
        new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
        { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
      );
      expect(res.status).toBe(201);
      expect(res.headers.get("content-encoding")).toBeNull();
      expect(res.headers.get("content-length")).toBeNull();

      const reader = res.body!.getReader();
      // Deterministic streaming gate: chunk-1 must arrive while chunk-2 is still held.
      const first = await reader.read();
      expect(first.done).toBe(false);
      const firstText = new TextDecoder().decode(first.value);
      expect(firstText).toContain("chunk-1");
      expect(firstText).not.toContain("chunk-2");

      releaseChunk2();
      const rest: Uint8Array[] = [];
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        if (value) rest.push(value);
      }
      const full = firstText + Buffer.concat(rest.map((c) => Buffer.from(c))).toString();
      expect(full).toBe("chunk-1 chunk-2");
    } finally {
      releaseChunk2();
      await closeAll(upstream);
    }
  });

  it("defense-in-depth stream-decompresses brotli with BROTLI_OPERATION_FLUSH before upstream ends (#14207)", async () => {
    let releaseChunk2!: () => void;
    const chunk2Gate = new Promise<void>((r) => {
      releaseChunk2 = r;
    });
    const brStreamUpstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
      res.writeHead(201, { "content-type": "application/json", "content-encoding": "br" });
      const br = createBrotliCompress({
        params: { [zlibConstants.BROTLI_PARAM_QUALITY]: 1 },
        flush: zlibConstants.BROTLI_OPERATION_FLUSH,
      });
      br.pipe(res);
      br.write("br-1 ");
      void chunk2Gate.then(() => {
        br.end("br-2");
      });
    });
    await new Promise<void>((r) => brStreamUpstream.listen(0, "127.0.0.1", r));
    const brPort = (brStreamUpstream.address() as AddressInfo).port;
    try {
      const res = await forwardStepCall(
        new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
        { ca: tls.CERT, target: `https://127.0.0.1:${brPort}/api/inngest` },
      );
      expect(res.headers.get("content-encoding")).toBeNull();
      expect(res.headers.get("content-length")).toBeNull();
      const reader = res.body!.getReader();
      // Deterministic streaming gate: fails if BROTLI_OPERATION_FLUSH is removed.
      const first = await reader.read();
      expect(first.done).toBe(false);
      const firstText = new TextDecoder().decode(first.value);
      expect(firstText).toContain("br-1");
      expect(firstText).not.toContain("br-2");

      releaseChunk2();
      const rest: Uint8Array[] = [];
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        if (value) rest.push(value);
      }
      expect(firstText + Buffer.concat(rest.map((b) => Buffer.from(b))).toString()).toBe("br-1 br-2");
    } finally {
      releaseChunk2();
      await closeAll(brStreamUpstream);
    }
  });

  it.each([
    { header: "gzip", compress: (s: string) => gzipSync(s) },
    { header: "x-gzip", compress: (s: string) => gzipSync(s) },
    { header: "deflate", compress: (s: string) => deflateSync(s) },
    { header: "br", compress: (s: string) => brotliCompressSync(s) },
    { header: "GZIP, identity", compress: (s: string) => gzipSync(s) },
  ])(
    "defense-in-depth decompresses $header and strips content-encoding + content-length (#14207)",
    async ({ header, compress }) => {
      const payload = '{"ok":true,"encoding":"tested"}';
      const body = compress(payload);
      const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
        res.writeHead(201, {
          "content-type": "application/json",
          "content-encoding": header,
          "content-length": String(body.length),
        });
        res.end(body);
      });
      await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
      const port = (upstream.address() as AddressInfo).port;
      try {
        const res = await forwardStepCall(
          new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
          { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
        );
        expect(res.headers.get("content-encoding")).toBeNull();
        expect(res.headers.get("content-length")).toBeNull();
        expect(await res.text()).toBe(payload);
      } finally {
        await closeAll(upstream);
      }
    },
  );

  it("strips content-encoding: identity while preserving accurate content-length (#14207)", async () => {
    const payload = '{"identity":true}';
    const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
      res.writeHead(200, {
        "content-type": "application/json",
        "content-encoding": "identity",
        "content-length": String(Buffer.byteLength(payload)),
      });
      res.end(payload);
    });
    await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
    const port = (upstream.address() as AddressInfo).port;

    try {
      const res = await forwardStepCall(
        new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
        { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
      );
      expect(res.headers.get("content-encoding")).toBeNull();
      expect(res.headers.get("content-length")).toBe(String(Buffer.byteLength(payload)));
      expect(await res.text()).toBe(payload);
    } finally {
      await closeAll(upstream);
    }
  });

  it.each([
    { status: 201, encoding: "zstd" },
    { status: 201, encoding: "compress" },
    { status: 201, encoding: "bogus" },
    { status: 201, encoding: "gzip, gzip" },
    { status: 201, encoding: "gzip, br" },
    { status: 204, encoding: "zstd" },
  ])(
    "fails closed with PlacementForwardError on unsupported/stacked Content-Encoding ($status $encoding) (#14207)",
    async ({ status, encoding }) => {
      const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
        res.writeHead(status, {
          "content-type": "application/json",
          "content-encoding": encoding,
        });
        res.end(status === 204 ? undefined : "raw");
      });
      await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
      const port = (upstream.address() as AddressInfo).port;

      try {
        await expect(
          forwardStepCall(
            new Request("https://app.soleur.ai/api/inngest?fnId=x", {
              method: "POST",
              body: '{"step":"payload"}',
            }),
            { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
          ),
        ).rejects.toBeInstanceOf(PlacementForwardError);
      } finally {
        await closeAll(upstream);
      }
    },
  );

  it.each([
    { method: "POST", status: 204 },
    { method: "POST", status: 205 },
    { method: "POST", status: 304 },
    { method: "HEAD", status: 200 },
  ])(
    "handles null-body response ($method $status) with supported Content-Encoding: gzip cleanly (#14207)",
    async ({ method, status }) => {
      const upstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
        res.writeHead(status, {
          "content-encoding": "gzip",
          "content-length": "42",
        });
        res.end();
      });
      await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
      const port = (upstream.address() as AddressInfo).port;
      try {
        const res = await forwardStepCall(
          new Request("https://app.soleur.ai/api/inngest?fnId=x", { method }),
          { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
        );
        expect(res.status).toBe(status);
        expect(res.body).toBeNull();
        expect(res.headers.get("content-encoding")).toBeNull();
        expect(res.headers.get("content-length")).toBeNull();
      } finally {
        await closeAll(upstream);
      }
    },
  );

  it("reports mid-stream corrupt gzip (Z_DATA_ERROR) with fnId to Sentry without crashing (#14207)", async () => {
    const corruptUpstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
      res.writeHead(201, {
        "content-type": "application/json",
        "content-encoding": "gzip",
      });
      res.end(Buffer.from("not-valid-gzip-bytes-at-all"));
    });
    await new Promise<void>((r) => corruptUpstream.listen(0, "127.0.0.1", r));
    const corruptPort = (corruptUpstream.address() as AddressInfo).port;
    try {
      const res = await forwardStepCall(
        new Request(
          "https://app.soleur.ai/api/inngest?fnId=soleur-runtime-cron-content-generator",
          { method: "POST" },
        ),
        { ca: tls.CERT, target: `https://127.0.0.1:${corruptPort}/api/inngest` },
      );
      await expect(res.text()).rejects.toMatchObject({ code: "Z_DATA_ERROR" });
      await vi.waitFor(() => {
        expect(mockReport).toHaveBeenCalledTimes(1);
        expect(mockReport).toHaveBeenCalledWith(
          null,
          expect.objectContaining({
            feature: "inngest-exec-placement",
            op: "placement.forward_decompress_failed",
            extra: expect.objectContaining({
              fnId: "soleur-runtime-cron-content-generator",
              encoding: "gzip",
              errCode: "Z_DATA_ERROR",
            }),
          }),
        );
      });
    } finally {
      await closeAll(corruptUpstream);
    }
  });

  it("reports truncated gzip stream (Z_BUF_ERROR) once with fnId to Sentry (#14207)", async () => {
    const validGzip = gzipSync('{"status":200,"body":"hello-world-truncated"}');
    const truncated = validGzip.subarray(0, validGzip.length - 6);
    const truncUpstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
      res.writeHead(201, {
        "content-type": "application/json",
        "content-encoding": "gzip",
      });
      res.end(truncated);
    });
    await new Promise<void>((r) => truncUpstream.listen(0, "127.0.0.1", r));
    const truncPort = (truncUpstream.address() as AddressInfo).port;
    try {
      const res = await forwardStepCall(
        new Request(
          "https://app.soleur.ai/api/inngest?fnId=soleur-runtime-cron-content-generator",
          { method: "POST" },
        ),
        { ca: tls.CERT, target: `https://127.0.0.1:${truncPort}/api/inngest` },
      );
      await expect(res.text()).rejects.toMatchObject({ code: "Z_BUF_ERROR" });
      expect(mockReport).toHaveBeenCalledTimes(1);
      expect(mockReport).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "inngest-exec-placement",
          op: "placement.forward_decompress_failed",
          extra: expect.objectContaining({
            fnId: "soleur-runtime-cron-content-generator",
            encoding: "gzip",
            errCode: "Z_BUF_ERROR",
          }),
        }),
      );
    } finally {
      await closeAll(truncUpstream);
    }
  });

  it("suppresses consumer reader.cancel() on a live compressed stream with zero Sentry noise (#14207)", async () => {
    let upstreamClosed = false;
    const cancelUpstream = createHttpsServer({ key: tls.KEY, cert: tls.CERT }, (_req, res) => {
      res.writeHead(201, {
        "content-type": "application/json",
        "content-encoding": "gzip",
      });
      const gz = createGzip({ flush: zlibConstants.Z_SYNC_FLUSH });
      gz.pipe(res);
      gz.write("first-chunk ");
      res.on("close", () => {
        upstreamClosed = true;
        gz.destroy();
      });
    });
    await new Promise<void>((r) => cancelUpstream.listen(0, "127.0.0.1", r));
    const cancelPort = (cancelUpstream.address() as AddressInfo).port;
    try {
      const res = await forwardStepCall(
        new Request("https://app.soleur.ai/api/inngest?fnId=x", { method: "POST" }),
        { ca: tls.CERT, target: `https://127.0.0.1:${cancelPort}/api/inngest` },
      );
      const reader = res.body!.getReader();
      const first = await reader.read();
      expect(new TextDecoder().decode(first.value)).toContain("first-chunk");
      // Cancel while a second read is suspended (the heartbeat-stream case).
      const pendingRead = reader.read();
      await reader.cancel("consumer-done");
      await expect(pendingRead).resolves.toEqual({ value: undefined, done: true });
      await vi.waitFor(() => {
        expect(upstreamClosed).toBe(true);
      });
      await new Promise<void>((r) => setImmediate(r));
      expect(mockReport).not.toHaveBeenCalled();
    } finally {
      await closeAll(cancelUpstream);
    }
  });
});

describe("startInngestExecReceiver", () => {
  it("inert without TLS material → null, no throw", () => {
    vi.stubEnv("PROXY_TLS_KEY", "");
    vi.stubEnv("PROXY_TLS_CERT", "");
    expect(startInngestExecReceiver({ httpServer: createHttpServer() })).toBeNull();
  });

  it("inert without a bind → null + Sentry report", () => {
    vi.stubEnv("PROXY_TLS_KEY", tls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", tls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "");
    expect(startInngestExecReceiver({ httpServer: createHttpServer() })).toBeNull();
    expect(mockReport).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({ feature: "inngest-exec-placement" }),
    );
  });

  it("inert without a peer allowlist → null + Sentry report", () => {
    vi.stubEnv("PROXY_TLS_KEY", tls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", tls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "");
    expect(startInngestExecReceiver({ httpServer: createHttpServer() })).toBeNull();
    expect(mockReport).toHaveBeenCalled();
  });

  it("emits a marked POST /api/inngest onto the shared server — marker preserved, response streamed back", async () => {
    vi.stubEnv("PROXY_TLS_KEY", tls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", tls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "127.0.0.1");

    const appSeen: SeenRequest[] = [];
    const app = createHttpServer((req, res) => {
      const chunks: Buffer[] = [];
      req.on("data", (c) => chunks.push(c));
      req.on("end", () => {
        appSeen.push({
          method: req.method,
          url: req.url,
          headers: req.headers,
          body: Buffer.concat(chunks),
        });
        res.writeHead(201, { "content-type": "application/json" });
        res.write("part-a ");
        setTimeout(() => res.end("part-b"), 60);
      });
    });
    await new Promise<void>((r) => app.listen(0, "127.0.0.1", r));

    const receiver = startInngestExecReceiver({
      httpServer: app,
      port: 0,
      privateBindPrefix: "127.0.0.",
    });
    expect(receiver).not.toBeNull();
    await new Promise<void>((r) => receiver!.once("listening", r));
    const port = (receiver!.address() as AddressInfo).port;

    const body = "step-payload-bytes";
    const response = await new Promise<{ status: number; text: string }>((resolve, reject) => {
      const r = httpsRequest(
        `https://127.0.0.1:${port}/api/inngest?fnId=soleur-runtime-agent-on-spawn-requested`,
        {
          method: "POST",
          ca: tls.CERT,
          rejectUnauthorized: true,
          headers: {
            [EXEC_FORWARD_HEADER]: "1",
            "x-inngest-signature": "t=1&s=f",
            "content-type": "application/json",
            "content-length": String(body.length),
          },
        },
        (res) => {
          const chunks: Buffer[] = [];
          res.on("data", (c) => chunks.push(c));
          res.on("end", () =>
            resolve({ status: res.statusCode ?? 0, text: Buffer.concat(chunks).toString() }),
          );
        },
      );
      r.on("error", reject);
      r.end(body);
    });

    expect(response.status).toBe(201);
    expect(response.text).toBe("part-a part-b");
    expect(appSeen).toHaveLength(1);
    expect(appSeen[0].method).toBe("POST");
    expect(appSeen[0].url).toBe(
      "/api/inngest?fnId=soleur-runtime-agent-on-spawn-requested",
    );
    expect(appSeen[0].headers[EXEC_FORWARD_HEADER]).toBe("1");
    expect(appSeen[0].headers["x-inngest-signature"]).toBe("t=1&s=f");
    expect(appSeen[0].body.toString()).toBe(body);
    await closeAll(receiver, app);
  });

  it("rewrites accept-encoding: gzip to identity on admitted :8445 calls to close rolling-deploy skew (#14207)", async () => {
    vi.stubEnv("PROXY_TLS_KEY", tls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", tls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "127.0.0.1");

    const seenAcceptEncoding: (string | string[] | undefined)[] = [];
    const app = createHttpServer((req, res) => {
      seenAcceptEncoding.push(req.headers["accept-encoding"]);
      req.resume();
      req.on("end", () => {
        res.writeHead(201, { "content-type": "application/json" });
        res.end('{"ok":true}');
      });
    });
    let receiver: ReturnType<typeof startInngestExecReceiver> = null;
    try {
      await new Promise<void>((r) => app.listen(0, "127.0.0.1", r));
      receiver = startInngestExecReceiver({
        httpServer: app,
        port: 0,
        privateBindPrefix: "127.0.0.",
      });
      await new Promise<void>((r) => receiver!.once("listening", r));
      const port = (receiver!.address() as AddressInfo).port;

      const status = await new Promise<number>((resolve, reject) => {
        const r = httpsRequest(
          `https://127.0.0.1:${port}/api/inngest?fnId=soleur-runtime-cron-content-generator`,
          {
            method: "POST",
            ca: tls.CERT,
            rejectUnauthorized: true,
            headers: {
              [EXEC_FORWARD_HEADER]: "1",
              "accept-encoding": "gzip, br",
              "x-inngest-signature": "t=1&s=f",
            },
          },
          (res) => {
            res.resume();
            res.on("end", () => resolve(res.statusCode ?? 0));
          },
        );
        r.on("error", reject);
        r.end("{}");
      });
      expect(status).toBe(201);
      expect(seenAcceptEncoding).toEqual(["identity"]);
    } finally {
      await closeAll(receiver, app);
    }
  });

  it("unmarked or non-/api/inngest requests get a flat 404 — the transport only serves forwarded calls", async () => {
    vi.stubEnv("PROXY_TLS_KEY", tls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", tls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "127.0.0.1");
    const app = createHttpServer((_req, res) => res.end("app"));
    await new Promise<void>((r) => app.listen(0, "127.0.0.1", r));
    const receiver = startInngestExecReceiver({
      httpServer: app,
      port: 0,
      privateBindPrefix: "127.0.0.",
    });
    await new Promise<void>((r) => receiver!.once("listening", r));
    const port = (receiver!.address() as AddressInfo).port;

    const get404 = (path: string, marked: boolean) =>
      new Promise<number>((resolve, reject) => {
        const r = httpsRequest(
          `https://127.0.0.1:${port}${path}`,
          {
            method: "POST",
            ca: tls.CERT,
            rejectUnauthorized: true,
            headers: marked ? { [EXEC_FORWARD_HEADER]: "1" } : {},
          },
          (res) => {
            res.resume();
            res.on("end", () => resolve(res.statusCode ?? 0));
          },
        );
        r.on("error", reject);
        r.end("x");
      });

    expect(await get404("/api/inngest?fnId=x", false)).toBe(404); // unmarked
    expect(await get404("/health", true)).toBe(404); // marked but wrong path
    await closeAll(receiver, app);
  });

  it("a non-allowlisted peer is destroyed before TLS — no request reaches the app", async () => {
    vi.stubEnv("PROXY_TLS_KEY", tls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", tls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "10.0.1.99");
    const app = createHttpServer((_req, res) => res.end("app"));
    await new Promise<void>((r) => app.listen(0, "127.0.0.1", r));
    const receiver = startInngestExecReceiver({
      httpServer: app,
      port: 0,
      privateBindPrefix: "127.0.0.",
    });
    await new Promise<void>((r) => receiver!.once("listening", r));
    const port = (receiver!.address() as AddressInfo).port;

    await expect(
      new Promise((resolve, reject) => {
        const r = httpsRequest(
          `https://127.0.0.1:${port}/api/inngest`,
          { method: "POST", ca: tls.CERT, rejectUnauthorized: true, headers: { [EXEC_FORWARD_HEADER]: "1" } },
          (res) => {
            res.resume();
            res.on("end", resolve);
          },
        );
        r.on("error", reject);
        r.end("x");
      }),
    ).rejects.toThrow();
    await closeAll(receiver, app);
  });

  it("receiver default port constant is 8445 (not the deliberately-wrong 8444 fixture port)", () => {
    expect(EXEC_FORWARD_PORT).toBe(8445);
  });

  it("startInngestExecReceiver rejects a TLS 1.2-only client at handshake (#13769)", async () => {
    vi.stubEnv("PROXY_TLS_KEY", tls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", tls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "127.0.0.1");
    const app = createHttpServer((_req, res) => res.end("app"));
    await new Promise<void>((r) => app.listen(0, "127.0.0.1", r));
    const receiver = startInngestExecReceiver({
      httpServer: app,
      port: 0,
      privateBindPrefix: "127.0.0.",
    });
    await new Promise<void>((r) => receiver!.once("listening", r));
    const port = (receiver!.address() as AddressInfo).port;

    try {
      await expect(
        new Promise<void>((resolve, reject) => {
          const sock = tlsConnect({
            host: "127.0.0.1",
            port,
            ca: tls.CERT,
            rejectUnauthorized: true,
            minVersion: "TLSv1.2",
            maxVersion: "TLSv1.2",
          });
          sock.once("secureConnect", () => {
            sock.destroy();
            resolve();
          });
          sock.once("error", reject);
        }),
      ).rejects.toMatchObject({
        code: expect.stringMatching(/ERR_SSL_TLSV1_ALERT_PROTOCOL_VERSION|ERR_SSL_UNSUPPORTED_PROTOCOL|ECONNRESET/),
      });
    } finally {
      await closeAll(receiver, app);
    }
  });

  it("forwardStepCall rejects a TLS 1.2-only server at handshake (#13769)", async () => {
    const tls12Upstream = createHttpsServer(
      { key: tls.KEY, cert: tls.CERT, minVersion: "TLSv1.2", maxVersion: "TLSv1.2" },
      (_req, res) => {
        res.writeHead(200);
        res.end("ok");
      },
    );
    await new Promise<void>((r) => tls12Upstream.listen(0, "127.0.0.1", r));
    const port = (tls12Upstream.address() as AddressInfo).port;

    try {
      const req = new Request("https://app.soleur.ai/api/inngest?fnId=x", {
        method: "POST",
        body: "{}",
      });
      await expect(
        forwardStepCall(req, {
          ca: tls.CERT,
          target: `https://127.0.0.1:${port}/api/inngest`,
        }),
      ).rejects.toThrow(PlacementForwardError);
    } finally {
      await closeAll(tls12Upstream);
    }
  });

  it("forwardStepCall negotiates TLS 1.3 + X25519MLKEM768, deduplicates exec_forward_kex across distinct handshakes, and resets via test seam (#13769)", async () => {
    // Two distinct ephemeral servers guarantee two fresh TLS handshakes (no globalAgent keep-alive reuse).
    const makeUpstream = () =>
      createHttpsServer({ key: tls.KEY, cert: tls.CERT, minVersion: "TLSv1.3" }, (_req, res) => {
        res.writeHead(201, { "content-type": "application/json", connection: "close" });
        res.end('{"ok":true}');
      });
    const upstreamA = makeUpstream();
    const upstreamB = makeUpstream();
    await new Promise<void>((r) => upstreamA.listen(0, "127.0.0.1", r));
    await new Promise<void>((r) => upstreamB.listen(0, "127.0.0.1", r));
    const portA = (upstreamA.address() as AddressInfo).port;
    const portB = (upstreamB.address() as AddressInfo).port;

    try {
      const callPort = async (port: number) => {
        const req = new Request("https://app.soleur.ai/api/inngest?fnId=x", {
          method: "POST",
          body: "{}",
        });
        const res = await forwardStepCall(req, {
          ca: tls.CERT,
          target: `https://127.0.0.1:${port}/api/inngest`,
        });
        expect(res.status).toBe(201);
        expect(await res.text()).toBe('{"ok":true}');
      };

      await callPort(portA);
      await callPort(portB);
      const kexCallsBeforeReset = mockLogWarn.mock.calls.filter(
        (c) => typeof c[0] === "object" && (c[0] as Record<string, unknown>)?.event === "exec_forward_kex",
      );
      expect(kexCallsBeforeReset).toHaveLength(1);
      expect(kexCallsBeforeReset[0][0]).toEqual({
        event: "exec_forward_kex",
        peer: "127.0.0.1",
        tlsProtocol: "TLSv1.3",
        kexGroup: "X25519MLKEM768",
      });

      __resetExecForwardKexLogForTests();
      await callPort(portB);
      const kexCallsAfterReset = mockLogWarn.mock.calls.filter(
        (c) => typeof c[0] === "object" && (c[0] as Record<string, unknown>)?.event === "exec_forward_kex",
      );
      expect(kexCallsAfterReset).toHaveLength(2);
    } finally {
      await closeAll(upstreamA, upstreamB);
    }
  });

  it("forwardStepCall emits exec_forward_kex even on reused keep-alive sockets after reset without leaking socket timeout listeners (#13769)", async () => {
    const keepAliveUpstream = createHttpsServer(
      { key: tls.KEY, cert: tls.CERT, minVersion: "TLSv1.3" },
      (_req, res) => {
        res.writeHead(200, { "content-type": "application/json", connection: "keep-alive" });
        res.end('{"keepAlive":true}');
      },
    );
    await new Promise<void>((r) => keepAliveUpstream.listen(0, "127.0.0.1", r));
    const port = (keepAliveUpstream.address() as AddressInfo).port;

    try {
      const callOnce = async () => {
        const res = await forwardStepCall(
          new Request("https://app.soleur.ai/api/inngest?fnId=ka", { method: "POST", body: "{}" }),
          { ca: tls.CERT, target: `https://127.0.0.1:${port}/api/inngest` },
        );
        expect(res.status).toBe(200);
        await res.text();
      };

      await callOnce();
      __resetExecForwardKexLogForTests();
      await callOnce();
      const kexCalls = mockLogWarn.mock.calls.filter(
        (c) => typeof c[0] === "object" && (c[0] as Record<string, unknown>)?.event === "exec_forward_kex",
      );
      expect(kexCalls).toHaveLength(2);
      expect(kexCalls[1][0]).toEqual({
        event: "exec_forward_kex",
        peer: "127.0.0.1",
        tlsProtocol: "TLSv1.3",
        kexGroup: "X25519MLKEM768",
      });
    } finally {
      await closeAll(keepAliveUpstream);
    }
  });

  it("forwardStepCall fails closed on empty ca array before dialing and accepts 2-element readonly string[] multi-CA overlap (#13778)", async () => {
    let serverHits = 0;
    const upstream = createHttpsServer(
      { key: tls.KEY, cert: tls.CERT, minVersion: "TLSv1.3" },
      (_req, res) => {
        serverHits += 1;
        res.writeHead(200, { "content-type": "application/json" });
        res.end('{"multiCa":true}');
      },
    );
    await new Promise<void>((r) => upstream.listen(0, "127.0.0.1", r));
    const port = (upstream.address() as AddressInfo).port;
    try {
      // Non-vacuous empty-CA refusal against the live TLS server: must reject with the explicit
      // no-PROXY_TLS_CERT error BEFORE opening any socket (zero hits on live upstream).
      await expect(
        forwardStepCall(
          new Request("https://app.soleur.ai/api/inngest?fnId=empty-ca", { method: "POST", body: "{}" }),
          { ca: [], target: `https://127.0.0.1:${port}/api/inngest` },
        ),
      ).rejects.toThrow(/no PROXY_TLS_CERT/);
      expect(serverHits).toBe(0);

      // Non-vacuous 2-element frozen readonly string[] overlap: unrelated distinct-CN cert in slot 0,
      // live upstream cert in slot 1 (proves all elements are copied, not truncated to ca[0], and uses
      // distinct Subject DN so OpenSSL X509_STORE resolves both self-signed certs).
      const otherDir = mkdtempSync(join(tmpdir(), "relay-test-other-"));
      try {
        execFileSync(
          "openssl",
          [
            "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
            "-keyout", join(otherDir, "k.pem"), "-out", join(otherDir, "c.pem"), "-days", "1",
            "-subj", "/CN=relay-test-other", "-addext", "basicConstraints=critical,CA:FALSE",
            "-addext", "subjectAltName=IP:127.0.0.1",
          ],
          { stdio: "ignore" },
        );
        const unrelatedCert = readFileSync(join(otherDir, "c.pem"), "utf8");
        const frozenCas: readonly string[] = Object.freeze([unrelatedCert, tls.CERT]);
        const res = await forwardStepCall(
          new Request("https://app.soleur.ai/api/inngest?fnId=multi-ca", { method: "POST", body: "{}" }),
          { ca: frozenCas, target: `https://127.0.0.1:${port}/api/inngest` },
        );
        expect(res.status).toBe(200);
        expect(await res.text()).toBe('{"multiCa":true}');
        expect(serverHits).toBe(1);
      } finally {
        rmSync(otherDir, { recursive: true, force: true });
      }
    } finally {
      await closeAll(upstream);
    }
  });
});
