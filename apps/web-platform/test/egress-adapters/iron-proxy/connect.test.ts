// #11637 PR-3b2 (CTO 2026-12-11 Q3; CLO L20, memo section 15 items 2, 3 and 11): the hook's CONNECT gate, the only gate on
// the injector's unauthenticated TCP loopback `tunnel_listen`. A tunnel is admitted only for the measured synthetic CONNECT
// shape with exactly one Proxy-Authorization whose sha256 equals the handshake's verifier (constant time); every other
// CONNECT is refused. Synthesized credentials only.
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { admitsConnect, isConnectRequest } from "@/server/egress-adapters/iron-proxy/connect";
import type { TransformRequestRequest } from "@/server/egress-adapters/iron-proxy/types";
import { routerCredentialVerifier } from "@/server/egress-chain/protocol";

const ROUTER = "Basic cm91dGVyOnN5bnRoZXNpemVkLXJvdXRlci1jcmVkZW50aWFs"; // router:synthesized-router-credential
const UPSTREAM = "Basic dXBzdHJlYW06c3ludGhlc2l6ZWQtdXBzdHJlYW0="; // upstream:synthesized-upstream=
const OTHER_CHAIN = "Basic cm91dGVyOm90aGVyLWNoYWluLWNyZWRlbnRpYWw="; // router:other-chain-credential
const VERIFIER = Buffer.from(routerCredentialVerifier(ROUTER), "hex");

/** The measured synthetic CONNECT (premise-probe row `connect-shape`). */
function connect(over: { host?: string; url?: string; sni?: string; method?: string; headers?: Record<string, { values: string[] }>; body?: Uint8Array; tunnel?: { target: string } | null } = {}): TransformRequestRequest {
  const host = over.host ?? "api.github.com:443";
  return {
    context: { sni: over.sni ?? host.replace(/:443$/, ""), tunnel: over.tunnel ?? null },
    request: {
      method: over.method ?? "CONNECT",
      url: over.url ?? `//${host}`,
      host,
      headers: over.headers ?? { "Proxy-Connection": { values: ["Keep-Alive"] }, "Proxy-Authorization": { values: [ROUTER] }, "User-Agent": { values: ["git/2.56.1"] } },
      body: over.body ?? new Uint8Array(0),
      remote_addr: "127.0.0.1:41000",
    },
  };
}

describe("admitsConnect: the positive control", () => {
  it.each(["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"])("admits %s:443 with the router credential", (h) => {
    expect(admitsConnect(connect({ host: `${h}:443` }), VERIFIER)).toBe(true);
  });
  it("the header name in any case", () => {
    expect(admitsConnect(connect({ headers: { "proxy-authorization": { values: [ROUTER] } } }), VERIFIER)).toBe(true);
    expect(admitsConnect(connect({ headers: { "PROXY-AUTHORIZATION": { values: [ROUTER] } } }), VERIFIER)).toBe(true);
  });
});

describe("admitsConnect: CLO L20 rejection rows", () => {
  it("no verifier yet (before the handshake): every CONNECT is refused", () => {
    expect(admitsConnect(connect(), null)).toBe(false);
    expect(admitsConnect(connect(), new Uint8Array(31))).toBe(false);
  });
  it("no Proxy-Authorization header", () => {
    expect(admitsConnect(connect({ headers: { "User-Agent": { values: ["git/2.56.1"] } } }), VERIFIER)).toBe(false);
    expect(admitsConnect(connect({ headers: {} }), VERIFIER)).toBe(false);
  });
  it("a wrong value (one byte off, a different scheme case, trailing space)", () => {
    for (const value of [`${ROUTER.slice(0, -1)}x`, ROUTER.replace("Basic", "basic"), `${ROUTER} `, ROUTER.slice("Basic ".length)]) {
      expect(admitsConnect(connect({ headers: { "Proxy-Authorization": { values: [value] } } }), VERIFIER), value).toBe(false);
    }
  });
  it("two headers: two values under one name, or the same value under two spellings", () => {
    expect(admitsConnect(connect({ headers: { "Proxy-Authorization": { values: [ROUTER, ROUTER] } } }), VERIFIER)).toBe(false);
    expect(admitsConnect(connect({ headers: { "Proxy-Authorization": { values: [ROUTER] }, "proxy-authorization": { values: [ROUTER] } } }), VERIFIER)).toBe(false);
    expect(admitsConnect(connect({ headers: { "Proxy-Authorization": { values: [UPSTREAM, ROUTER] } } }), VERIFIER)).toBe(false);
  });
  it("another chain's router credential", () => {
    expect(admitsConnect(connect({ headers: { "Proxy-Authorization": { values: [OTHER_CHAIN] } } }), VERIFIER)).toBe(false);
  });
  it("the upstream-only credential (R18: it never opens the inject route)", () => {
    expect(admitsConnect(connect({ headers: { "Proxy-Authorization": { values: [UPSTREAM] } } }), VERIFIER)).toBe(false);
  });
  it("the verifier itself presented as the credential (the digest is not a key)", () => {
    expect(admitsConnect(connect({ headers: { "Proxy-Authorization": { values: [routerCredentialVerifier(ROUTER)] } } }), VERIFIER)).toBe(false);
  });
});

describe("admitsConnect: the shape rows", () => {
  it.each([
    ["a non-inject host", { host: "example.com:443" }],
    ["an inject host on another port", { host: "api.github.com:8443" }],
    ["no port", { host: "api.github.com", url: "//api.github.com", sni: "api.github.com" }],
    ["upper case (the forwarder sends the canonical spelling)", { host: "API.GITHUB.COM:443" }],
    ["a trailing dot", { host: "api.github.com.:443", sni: "api.github.com." }],
    ["fullwidth", { host: "api．github.com:443" }],
    ["an IP literal", { host: "140.82.112.6:443", sni: "140.82.112.6" }],
    ["userinfo", { host: "x@api.github.com:443" }],
    ["url not //<host>", { url: "/" }],
    ["url naming another host", { url: "//github.com:443" }],
    ["SNI naming another inject host", { sni: "github.com" }],
    ["no SNI", { sni: "" }],
    ["a tunnel context (an inner request, not the synthetic CONNECT)", { tunnel: { target: "api.github.com:443" } }],
    ["an empty tunnel context", { tunnel: { target: "" } }],
    ["a body", { body: new Uint8Array([1]) }],
    ["a lower-case method", { method: "connect" }],
    ["another method", { method: "GET" }],
  ] as const)("refuses %s", (_n, over) => {
    expect(admitsConnect(connect(over as Parameters<typeof connect>[0]), VERIFIER)).toBe(false);
  });
  it("a malformed message is a refusal, never a throw", () => {
    for (const m of [{}, { request: null }, { request: { method: "CONNECT" } }, null, undefined] as unknown as TransformRequestRequest[]) {
      expect(admitsConnect(m, VERIFIER)).toBe(false);
    }
  });
});

describe("isConnectRequest", () => {
  it("any case of CONNECT is gated (never decided by the core)", () => {
    expect(isConnectRequest(connect())).toBe(true);
    expect(isConnectRequest(connect({ method: "connect" }))).toBe(true);
    expect(isConnectRequest(connect({ method: "GET" }))).toBe(false);
    expect(isConnectRequest({} as TransformRequestRequest)).toBe(false);
  });
});

describe("source guarantees", () => {
  const src = readFileSync(join(__dirname, "../../../server/egress-adapters/iron-proxy/connect.ts"), "utf8");
  it("compares in constant time and keeps nothing (no module-level state, no log)", () => {
    expect(src).toMatch(/timingSafeEqual\(/);
    expect(src).not.toMatch(/digest\s*[!=]==|[!=]==\s*digest|\.equals\(|Buffer\.compare/);
    expect(src).not.toMatch(/console\.|logger|^let\s/m);
  });
});
