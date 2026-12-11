// #11637 PR-3b2 cross-phase contract (CTO 2026-12-11 Q3 and Phase 4 fork B; CLO L20): the forwarder sends to the injector's
// `tunnel_listen` exactly the `Proxy-Authorization` value whose sha256 the dispatcher puts in the hook's handshake
// (`routerCredentialVerifier(routerProxyAuthorizationValue(credential))`), and the hook's CONNECT gate admits those bytes and
// nothing else. The real infra/egress-forwarder.mjs, spawned and armed through server/egress-forwarder.ts, against a loopback
// recorder standing in for `tunnel_listen`. Synthesized credentials only.
import { randomBytes } from "node:crypto";
import { copyFileSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import net from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@sentry/nextjs", () => ({ captureException: vi.fn() }));

import { admitsConnect } from "@/server/egress-adapters/iron-proxy/connect";
import type { TransformRequestRequest } from "@/server/egress-adapters/iron-proxy/types";
import { routerCredentialVerifier, routerProxyAuthorizationValue } from "@/server/egress-chain/protocol";
import { armEgressForwarder, spawnEgressForwarder, teardownEgressForwarder } from "@/server/egress-forwarder";

const SOURCE = join(__dirname, "..", "..", "..", "infra", "egress-forwarder.mjs");
// A byte-identical copy under another name: web-egress.test.ts's reaper SIGTERMs every process whose cmdline names
// egress-forwarder.mjs, and test files run in parallel.
const COPY_DIR = mkdtempSync(join(tmpdir(), "fwd-under-test-"));
const FORWARDER = join(COPY_DIR, "forwarder-under-test.mjs");
copyFileSync(SOURCE, FORWARDER);
afterAll(() => rmSync(COPY_DIR, { recursive: true, force: true }));
const cred = () => randomBytes(32).toString("base64url");
const b64 = (s: string) => Buffer.from(s, "latin1").toString("base64");

/** A loopback listener that records the head of each connection and answers 200. */
async function headRecorder(): Promise<{ port: number; heads: string[]; close(): Promise<void> }> {
  const heads: string[] = [];
  const sockets = new Set<net.Socket>();
  const server = net.createServer((sock) => {
    sockets.add(sock);
    let buf = "";
    let done = false;
    sock.on("data", (d) => {
      if (done) return;
      buf += d.toString("latin1");
      const end = buf.indexOf("\r\n\r\n");
      if (end === -1) return;
      done = true;
      heads.push(buf.slice(0, end + 4));
      sock.write("HTTP/1.1 200 Connection established\r\n\r\n");
    });
    sock.on("close", () => sockets.delete(sock));
    sock.on("error", () => {});
  });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  return {
    port: (server.address() as net.AddressInfo).port,
    heads,
    close: () =>
      new Promise<void>((r) => {
        for (const s of sockets) s.destroy();
        server.close(() => r());
      }),
  };
}

function connectThrough(port: number, head: string): Promise<string> {
  return new Promise((resolve) => {
    let out = "";
    const s = net.connect(port, "127.0.0.1", () => s.write(head));
    s.on("data", (d) => {
      out += d.toString("latin1");
      if (out.includes("\r\n\r\n")) {
        s.destroy();
        resolve(out);
      }
    });
    s.on("error", () => resolve(out));
    setTimeout(() => {
      s.destroy();
      resolve(out);
    }, 2000);
  });
}

describe("forwarder -> tunnel_listen -> hook CONNECT gate (cross-phase contract)", () => {
  let tokenDir: string;
  let gw: net.Server;
  let tunnel: Awaited<ReturnType<typeof headRecorder>>;

  beforeEach(async () => {
    tokenDir = mkdtempSync(join(tmpdir(), "egress-tokens-"));
    gw = net.createServer((s) => s.on("error", () => {}));
    await new Promise<void>((r) => gw.listen(0, "127.0.0.1", r));
    tunnel = await headRecorder();
    vi.stubEnv("EGRESS_TOKEN_DIR", tokenDir);
    vi.stubEnv("EGRESS_FORWARDER_PATH", FORWARDER);
    vi.stubEnv("EGRESS_GW_HOST", "127.0.0.1");
    vi.stubEnv("EGRESS_GW_PORT", String((gw.address() as net.AddressInfo).port));
  });

  afterEach(async () => {
    teardownEgressForwarder("conv-contract", "session-end");
    vi.unstubAllEnvs();
    await tunnel.close();
    await new Promise<void>((r) => gw.close(() => r()));
    rmSync(tokenDir, { recursive: true, force: true });
  });

  it("the hook admits exactly the head the forwarder sends, under the verifier the dispatcher derives", async () => {
    expect(readFileSync(FORWARDER).equals(readFileSync(SOURCE))).toBe(true);
    const h = await spawnEgressForwarder("conv-contract", "ws-123", undefined, { chain: true });
    const router = cred();
    const upstream = cred();
    await armEgressForwarder("conv-contract", { routerCredential: router, upstreamCredential: upstream, tunnelPath: `127.0.0.1:${tunnel.port}`, deadText: "synthesized dead text" });
    const reply = await connectThrough(h.port, `CONNECT API.GitHub.com.:443 HTTP/1.1\r\nProxy-Authorization: Basic ${b64(`ws-123:${h.token}`)}\r\nX-Client: one\r\n\r\n`);
    expect(reply.startsWith("HTTP/1.1 200")).toBe(true);
    expect(tunnel.heads).toHaveLength(1);
    const head = tunnel.heads[0];

    // Negative rows (fork B): exactly one Proxy-Authorization, no client header, no session token.
    const auth = head.split("\r\n").filter((l) => /^proxy-authorization:/i.test(l));
    expect(auth).toHaveLength(1);
    expect(head).not.toContain(h.token);
    expect(head).not.toContain(b64(`ws-123:${h.token}`));
    expect(head).not.toContain("X-Client");
    const value = auth[0].slice(auth[0].indexOf(":") + 1).trim();
    expect(value).toBe(routerProxyAuthorizationValue(router));

    // What the injector hands the hook for this CONNECT (measured shape, premise-probe row `connect-shape`): the CONNECT
    // target as `host`, `//host` as `url`, the host as SNI, the client's Proxy-Authorization verbatim, no tunnel, no body.
    const target = head.split("\r\n")[0].split(" ")[1];
    expect(target).toBe("api.github.com:443");
    const msg: TransformRequestRequest = {
      context: { sni: "api.github.com", tunnel: null },
      request: { method: "CONNECT", host: target, url: `//${target}`, headers: { "Proxy-Authorization": { values: [value] } }, body: new Uint8Array(0), remote_addr: "127.0.0.1:41000" },
    };
    const verifier = (c: string) => Buffer.from(routerCredentialVerifier(routerProxyAuthorizationValue(c)), "hex");
    expect(routerCredentialVerifier(value)).toBe(routerCredentialVerifier(routerProxyAuthorizationValue(router)));
    expect(admitsConnect(msg, verifier(router))).toBe(true);
    // Another chain's router credential, and this chain's upstream-only credential, are not admitted.
    expect(admitsConnect(msg, verifier(cred()))).toBe(false);
    expect(admitsConnect(msg, verifier(upstream))).toBe(false);
  }, 15000);
});
