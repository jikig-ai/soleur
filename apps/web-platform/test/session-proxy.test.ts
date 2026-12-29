/**
 * Unit tests — session-proxy.ts proxying-host relay (epic #5274 Phase 3 Sub-PR
 * 3.B, CTO ruling b2). Drives proxyClientToOwner with an injected `dial` +
 * fake sockets: the control handshake (proxy_hello → proxy_ready), bidirectional
 * frame forwarding after ready, close-code forwarding both ways, and the
 * fail-safe teardown when no pinned CA is configured. The live host↔host TLS
 * transport is soak-validated at 3.D (AC7/AC8); this locks the relay LOGIC.
 */

import { EventEmitter } from "node:events";
import { randomBytes, randomUUID } from "node:crypto";
import { createServer as createHttpsServer } from "node:https";
import type { AddressInfo } from "node:net";
import { connect as tlsConnect } from "node:tls";
import { WebSocketServer } from "ws";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { WS_CLOSE_CODES } from "@/lib/types";
import { makeProxyTestTls } from "./helpers/proxy-test-tls";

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
  createProxyServer,
  proxyClientToOwner,
  normalizeProxyPeerAddress,
  parseProxyPeerAllowlist,
  __resetSessionProxyKexLogForTests,
} from "@/server/session-proxy";
import { verifyProxyHello, createReplayCache } from "@/server/proxy-hello";
import { __resetDenyReporterForTests } from "@/server/proxy-deny-report";
import { __resetProxyHelloKeyForTests } from "@/server/proxy-tls";

const TEST_CERT = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----";
const KEY_HEX = randomBytes(32).toString("hex");
const KEY = Buffer.from(KEY_HEX, "hex");
const U = randomUUID();
const W = randomUUID();

class FakeWs extends EventEmitter {
  readyState = 1; // ws.WebSocket.OPEN
  sent: unknown[] = [];
  closed?: { code: number; reason: string };
  send(data: unknown) {
    this.sent.push(data);
  }
  close(code: number, reason: string) {
    this.closed = { code, reason };
    this.readyState = 3;
  }
}

beforeEach(() => {
  vi.clearAllMocks();
  vi.unstubAllEnvs();
  vi.stubEnv("PROXY_TLS_CERT", TEST_CERT);
  vi.stubEnv("PROXY_HELLO_HMAC_KEY", KEY_HEX);
  __resetDenyReporterForTests();
  __resetProxyHelloKeyForTests();
  __resetSessionProxyKexLogForTests();
});
afterEach(() => vi.unstubAllEnvs());

// CTO ruling (3.D security): the owner proxy listener carries a token-less
// pre-authed session, and Hetzner cloud firewalls do NOT filter the private net
// (git-data.tf, resource "hcloud_firewall" "git_data" — no rule blocks), so any 10.0.1.0/24 host — including the LESS-privileged
// git-data host — could open port 8443 and take over any account. The load-bearing
// control is a guest-side peer-origin allowlist (the infra firewall can't do it).
// These lock the pure decision the connection handler uses.
describe("proxy peer-origin allowlist (3.D CTO ruling — account-takeover defense)", () => {
  test("normalizeProxyPeerAddress strips the IPv4-mapped IPv6 prefix so peers compare equal", () => {
    expect(normalizeProxyPeerAddress("::ffff:10.0.1.10")).toBe("10.0.1.10");
    expect(normalizeProxyPeerAddress("10.0.1.10")).toBe("10.0.1.10");
    expect(normalizeProxyPeerAddress(undefined)).toBe("");
    expect(normalizeProxyPeerAddress(null)).toBe("");
  });

  test("parseProxyPeerAllowlist parses trimmed, non-empty CSV entries", () => {
    const set = parseProxyPeerAllowlist(" 10.0.1.10 , 10.0.1.11 ,");
    expect(set.has("10.0.1.10")).toBe(true);
    expect(set.has("10.0.1.11")).toBe(true);
    expect(set.size).toBe(2); // trailing comma / blank dropped
  });

  test("an UNSET/empty allowlist is empty (→ createProxyServer fails closed)", () => {
    expect(parseProxyPeerAllowlist(undefined).size).toBe(0);
    expect(parseProxyPeerAllowlist("").size).toBe(0);
    expect(parseProxyPeerAllowlist("  ,  ").size).toBe(0);
  });

  test("the git-data host (10.0.1.20) is NOT a web-host peer → rejected; web hosts pass", () => {
    const allow = parseProxyPeerAllowlist("10.0.1.10,10.0.1.11");
    // The takeover vector the ruling closes: a connection from the git-data host.
    expect(allow.has(normalizeProxyPeerAddress("::ffff:10.0.1.20"))).toBe(false);
    expect(allow.has(normalizeProxyPeerAddress("10.0.1.20"))).toBe(false);
    // Legit peer web hosts pass.
    expect(allow.has(normalizeProxyPeerAddress("::ffff:10.0.1.10"))).toBe(true);
    expect(allow.has(normalizeProxyPeerAddress("10.0.1.11"))).toBe(true);
  });
});

describe("proxyClientToOwner", () => {
  test("no pinned CA → closes the client non-transiently and never dials (never MITM)", async () => {
    vi.stubEnv("PROXY_TLS_CERT", "");
    const client = new FakeWs();
    const dial = vi.fn();
    await proxyClientToOwner({
      clientWs: client as never,
      ownerAddress: "10.0.1.12",
      userId: U,
      workspaceId: W,
      dial: dial as never,
    });
    expect(dial).not.toHaveBeenCalled();
    expect(client.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_UNAVAILABLE);
  });

  test("dials with the pinned CA + rejectUnauthorized:true and sends proxy_hello on open", async () => {
    const client = new FakeWs();
    const owner = new FakeWs();
    const dial = vi.fn((_url: string, _opts: { ca: string | string[]; rejectUnauthorized: true }) => owner);
    await proxyClientToOwner({
      clientWs: client as never,
      ownerAddress: "10.0.1.12",
      userId: U,
      workspaceId: W,
      dial: dial as never,
    });
    expect(dial).toHaveBeenCalledTimes(1);
    const [url, opts] = dial.mock.calls[0]!;
    expect(url).toContain("wss://10.0.1.12");
    expect(opts).toMatchObject({ ca: [TEST_CERT], rejectUnauthorized: true });

    owner.emit("open");
    const sent = JSON.parse(owner.sent[0] as string);
    expect(Object.keys(sent).sort()).toEqual(["mac", "nonce", "ts", "type", "userId", "workspaceId"]);
    expect(sent).toMatchObject({ type: "proxy_hello", userId: U, workspaceId: W });
    // The hello verifies under the same key through the REAL verifier (sender and verifier agree).
    expect(verifyProxyHello(Buffer.from(owner.sent[0] as string), false, { current: KEY, acceptAlso: null }, createReplayCache())).toEqual({
      ok: true,
      userId: U,
      workspaceId: W,
    });
  });

  test("two sends differ in nonce (fresh randomness per hello)", async () => {
    const nonces: string[] = [];
    for (let i = 0; i < 2; i++) {
      const owner = new FakeWs();
      await proxyClientToOwner({
        clientWs: new FakeWs() as never,
        ownerAddress: "10.0.1.12",
        userId: U,
        workspaceId: W,
        dial: (() => owner) as never,
      });
      owner.emit("open");
      nonces.push(JSON.parse(owner.sent[0] as string).nonce);
    }
    expect(nonces[0]).not.toBe(nonces[1]);
  });

  test.each([
    ["absent", ""],
    ["63 hex", "a".repeat(63)],
    ["uppercase", "A".repeat(64)],
  ])("hello key %s -> client closed ROUTING_UNAVAILABLE, never dials, one bounded no-hello-key event", async (_n, value) => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", value);
    const client = new FakeWs();
    const dial = vi.fn();
    await proxyClientToOwner({ clientWs: client as never, ownerAddress: "10.0.1.12", userId: U, workspaceId: W, dial: dial as never });
    expect(dial).not.toHaveBeenCalled();
    expect(client.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_UNAVAILABLE);
    expect(mockReport.mock.calls.map((c) => c[1].op)).toEqual(["proxyClientToOwner.no-hello-key"]);
    expect(JSON.stringify(mockReport.mock.calls)).not.toContain(value || "\u0000never");
  });

  test.each([
    ["non-UUID userId", "user-42", W],
    ["non-UUID workspaceId", U, "ws-9"],
    ["uppercase userId", U.toUpperCase(), W],
  ])("%s -> client closed, never dials, bounded bad-ids event", async (_n, uid, wid) => {
    const client = new FakeWs();
    const dial = vi.fn();
    await proxyClientToOwner({ clientWs: client as never, ownerAddress: "10.0.1.12", userId: uid, workspaceId: wid, dial: dial as never });
    expect(dial).not.toHaveBeenCalled();
    expect(client.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_UNAVAILABLE);
    expect(mockReport.mock.calls.map((c) => c[1].op)).toEqual(["proxyClientToOwner.bad-ids"]);
  });

  test("a burst of 20 refused sends reports at most 5 events", async () => {
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", "");
    for (let i = 0; i < 20; i++) {
      await proxyClientToOwner({ clientWs: new FakeWs() as never, ownerAddress: "10.0.1.12", userId: U, workspaceId: W, dial: vi.fn() as never });
    }
    expect(mockReport.mock.calls.filter((c) => c[1].op === "proxyClientToOwner.no-hello-key")).toHaveLength(5);
  });

  test("after proxy_ready, forwards frames BOTH ways; forwards owner close code to the client", async () => {
    const client = new FakeWs();
    const owner = new FakeWs();
    await proxyClientToOwner({
      clientWs: client as never,
      ownerAddress: "10.0.1.12",
      userId: U,
      workspaceId: W,
      dial: (() => owner) as never,
    });
    owner.emit("open");
    owner.sent.length = 0; // drop the proxy_hello

    // Owner acks → relay becomes ready.
    owner.emit("message", JSON.stringify({ type: "proxy_ready" }));

    // client → owner
    client.emit("message", "client-frame", false);
    expect(owner.sent).toContain("client-frame");
    // owner → client
    owner.emit("message", "owner-frame", false);
    expect(client.sent).toContain("owner-frame");

    // A drain close from the owner must reach the client with the SAME code.
    owner.emit("close", WS_CLOSE_CODES.ROUTING_MIGRATED, Buffer.from("draining"));
    expect(client.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_MIGRATED);
  });

  test.each([1005, 1006, 1015, 999, 2000])(
    "an owner leg that ends with an unsendable status code (%i, e.g. an owner-side terminate) closes the client with the retryable 4014",
    async (code) => {
      const client = new FakeWs();
      const owner = new FakeWs();
      await proxyClientToOwner({ clientWs: client as never, ownerAddress: "10.0.1.12", userId: U, workspaceId: W, dial: (() => owner) as never });
      owner.emit("open");
      owner.emit("message", JSON.stringify({ type: "proxy_ready" }));
      owner.emit("close", code, Buffer.alloc(0));
      expect(client.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_UNAVAILABLE);
    },
  );

  test("a close(code) that ws refuses to send terminates the peer instead of leaving it open", async () => {
    // Real ws throws for a status code it cannot send; a swallowed throw used to strand the socket in CLOSING.
    class ThrowingWs extends FakeWs {
      terminated = false;
      close(code: number, reason: string) {
        if (code === 1006) throw new TypeError("First argument must be a valid error code number");
        super.close(code, reason);
      }
      terminate() {
        this.terminated = true;
      }
    }
    const client = new FakeWs();
    const owner = new ThrowingWs();
    await proxyClientToOwner({ clientWs: client as never, ownerAddress: "10.0.1.12", userId: U, workspaceId: W, dial: (() => owner) as never });
    owner.emit("open");
    owner.emit("message", JSON.stringify({ type: "proxy_ready" }));
    client.emit("close", 1006, Buffer.alloc(0)); // the browser dropped abnormally
    expect(owner.terminated).toBe(true);
  });

  test("owner sends a non-ready control frame first → tears down both sockets", async () => {
    const client = new FakeWs();
    const owner = new FakeWs();
    await proxyClientToOwner({
      clientWs: client as never,
      ownerAddress: "10.0.1.12",
      userId: U,
      workspaceId: W,
      dial: (() => owner) as never,
    });
    owner.emit("open");
    owner.emit("message", JSON.stringify({ type: "nope" }));
    expect(client.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_UNAVAILABLE);
    expect(owner.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_UNAVAILABLE);
  });

  test("pre-ready client frames are NOT forwarded (owner not yet serving)", async () => {
    const client = new FakeWs();
    const owner = new FakeWs();
    await proxyClientToOwner({
      clientWs: client as never,
      ownerAddress: "10.0.1.12",
      userId: U,
      workspaceId: W,
      dial: (() => owner) as never,
    });
    owner.emit("open");
    owner.sent.length = 0;
    // A client frame arriving before proxy_ready must be dropped, not leaked.
    client.emit("message", "premature", false);
    expect(owner.sent).not.toContain("premature");
  });

  test("handles mock upgrade event with missing res.socket safely without throwing", async () => {
    const client = new FakeWs();
    const owner = new FakeWs();
    await proxyClientToOwner({
      clientWs: client as never,
      ownerAddress: "10.0.1.12",
      userId: U,
      workspaceId: W,
      dial: (() => owner) as never,
    });
    expect(() => owner.emit("upgrade", undefined)).not.toThrow();
    expect(() => owner.emit("upgrade", {})).not.toThrow();
    const kexCalls = mockLogWarn.mock.calls.filter(
      (c) => typeof c[0] === "object" && (c[0] as Record<string, unknown>)?.event === "session_proxy_kex",
    );
    expect(kexCalls).toHaveLength(1);
    expect(kexCalls[0][0]).toEqual({
      event: "session_proxy_kex",
      peer: "10.0.1.12",
      tlsProtocol: "unknown",
      kexGroup: "unknown",
    });
  });
});

describe("session-proxy TLS 1.3 enforcement & KEX telemetry (#13769)", () => {
  const proxyTls = makeProxyTestTls();

  test("createProxyServer rejects a TLS 1.2-only client at handshake", async () => {
    vi.stubEnv("PROXY_TLS_KEY", proxyTls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", proxyTls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "127.0.0.1");
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", KEY_HEX);
    __resetProxyHelloKeyForTests();

    const server = createProxyServer({
      onProxiedSession: vi.fn(),
      port: 0,
      bindAddress: "127.0.0.1",
      privateBindPrefix: "127.0.0.",
    });
    expect(server).not.toBeNull();
    await new Promise<void>((r) => server!.once("listening", r));
    const port = (server!.address() as AddressInfo).port;

    try {
      await expect(
        new Promise<void>((resolve, reject) => {
          const sock = tlsConnect({
            host: "127.0.0.1",
            port,
            ca: proxyTls.CERT,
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

      // Positive control: a TLS 1.3 client handshakes cleanly against the same server.
      const proto = await new Promise<string | null>((resolve, reject) => {
        const sock = tlsConnect({
          host: "127.0.0.1",
          port,
          ca: proxyTls.CERT,
          rejectUnauthorized: true,
          minVersion: "TLSv1.3",
        });
        sock.once("secureConnect", () => {
          const p = sock.getProtocol();
          sock.end();
          resolve(p);
        });
        sock.once("error", reject);
      });
      expect(proto).toBe("TLSv1.3");
    } finally {
      server!.closeAllConnections?.();
      await new Promise<void>((r) => server!.close(() => r()));
    }
  });

  test("proxyClientToOwner rejects a TLS 1.2-only server at handshake", async () => {
    vi.stubEnv("PROXY_TLS_CERT", proxyTls.CERT);
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", KEY_HEX);
    __resetProxyHelloKeyForTests();

    const tls12Server = createHttpsServer({
      key: proxyTls.KEY,
      cert: proxyTls.CERT,
      minVersion: "TLSv1.2",
      maxVersion: "TLSv1.2",
    });
    const wss = new WebSocketServer({ server: tls12Server, path: "/ws-proxy" });
    await new Promise<void>((r) => tls12Server.listen(0, "127.0.0.1", r));
    const port = (tls12Server.address() as AddressInfo).port;

    try {
      const client = new FakeWs();
      const closedPromise = new Promise<void>((resolve) => {
        const origClose = client.close.bind(client);
        client.close = (code: number, reason: string) => {
          origClose(code, reason);
          resolve();
        };
      });
      await proxyClientToOwner({
        clientWs: client as never,
        ownerAddress: "127.0.0.1",
        port,
        userId: U,
        workspaceId: W,
      });
      await closedPromise;
      expect(client.closed?.code).toBe(WS_CLOSE_CODES.ROUTING_UNAVAILABLE);
      expect(mockReport).toHaveBeenCalled();
    } finally {
      wss.close();
      tls12Server.closeAllConnections?.();
      await new Promise<void>((r) => tls12Server.close(() => r()));
    }
  });

  test("proxyClientToOwner negotiates TLS 1.3 + X25519MLKEM768, deduplicates session_proxy_kex, and resets via test seam", async () => {
    vi.stubEnv("PROXY_TLS_KEY", proxyTls.KEY);
    vi.stubEnv("PROXY_TLS_CERT", proxyTls.CERT);
    vi.stubEnv("SOLEUR_PROXY_BIND", "127.0.0.1");
    vi.stubEnv("SOLEUR_PROXY_PEER_ALLOWLIST", "127.0.0.1");
    vi.stubEnv("PROXY_HELLO_HMAC_KEY", KEY_HEX);
    __resetProxyHelloKeyForTests();

    const tls13Server = createHttpsServer({
      key: proxyTls.KEY,
      cert: proxyTls.CERT,
      minVersion: "TLSv1.3",
    });
    const wss = new WebSocketServer({ server: tls13Server, path: "/ws-proxy" });
    wss.on("connection", (ws) => {
      ws.once("message", () => {
        ws.send(JSON.stringify({ type: "proxy_ready" }));
      });
    });
    await new Promise<void>((r) => tls13Server.listen(0, "127.0.0.1", r));
    const port = (tls13Server.address() as AddressInfo).port;

    const dialOnce = async () => {
      const client = new FakeWs();
      await new Promise<void>((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error("timed out waiting for upgrade")), 5000);
        // Wait for server to accept and send proxy_ready, then close deterministically (no sleep).
        wss.once("connection", (srvWs) => {
          srvWs.once("message", () => {
            srvWs.once("close", () => {
              clearTimeout(timer);
              resolve();
            });
            queueMicrotask(() => client.emit("close", 1000, Buffer.from("done")));
          });
        });
        void proxyClientToOwner({
          clientWs: client as never,
          ownerAddress: "127.0.0.1",
          port,
          userId: U,
          workspaceId: W,
        });
      });
    };

    try {
      await dialOnce();
      await dialOnce();
      const kexCallsBeforeReset = mockLogWarn.mock.calls.filter(
        (c) => typeof c[0] === "object" && (c[0] as Record<string, unknown>)?.event === "session_proxy_kex",
      );
      expect(kexCallsBeforeReset).toHaveLength(1);
      expect(kexCallsBeforeReset[0][0]).toEqual({
        event: "session_proxy_kex",
        peer: "127.0.0.1",
        tlsProtocol: "TLSv1.3",
        kexGroup: "X25519MLKEM768",
      });

      __resetSessionProxyKexLogForTests();
      await dialOnce();
      const kexCallsAfterReset = mockLogWarn.mock.calls.filter(
        (c) => typeof c[0] === "object" && (c[0] as Record<string, unknown>)?.event === "session_proxy_kex",
      );
      expect(kexCallsAfterReset).toHaveLength(2);
    } finally {
      wss.close();
      tls13Server.closeAllConnections?.();
      await new Promise<void>((r) => tls13Server.close(() => r()));
    }
  });
});
