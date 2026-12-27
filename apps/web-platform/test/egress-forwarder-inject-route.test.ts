// #11637 PR-3b2 Phase 4: the forwarder's inject route (CTO R1, R18, R19, R21, R22, Q3, Q4; CTO 2026-12-11 Phase 4 forks
// A-D; CLO L19, L20). The real infra/egress-forwarder.mjs is spawned against loopback stubs: a gateway recorder and a
// `tunnel_listen` recorder. Synthesized credentials only.
//
//   - stdin `ignore` (no chain): today's behaviour and env, byte for byte (A-1, P3).
//   - chain mode (stdin `pipe` + EGRESS_INJECT_HOSTS): unarmed inject hosts 403; one arm line accepted and acknowledged,
//     any other refused and never echoed; 400/405 before 407 (F105); the routes; the latch; the SNI check; no credential in
//     argv, env, a reply or a log line.
//   - server/egress-forwarder.ts: the chain spawn and armEgressForwarder. The cross-phase contract with the hook's CONNECT
//     gate is forwarder-connect-contract.test.ts in the adapter's test directory (Guard 8 admits adapter imports there).
import { spawn, type ChildProcess } from "node:child_process";
import { randomBytes } from "node:crypto";
import { copyFileSync, mkdtempSync, readFileSync, readlinkSync, rmSync, writeFileSync } from "node:fs";
import net from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@sentry/nextjs", () => ({ captureException: vi.fn() }));
const logged = vi.hoisted(() => [] as Array<{ level: string; obj: Record<string, unknown>; msg: string }>);
vi.mock("@/server/logger", () => {
  const at = (level: string) => (obj: Record<string, unknown>, msg: string) => void logged.push({ level, obj, msg });
  const child = { debug: at("debug"), info: at("info"), warn: at("warn"), error: at("error") };
  return { default: child, createChildLogger: () => child };
});

// CTO R4: the latch event reaches the chain module with the generation the chain armed the forwarder under. The chain
// registry is stubbed to report generation 7 at arm time; everything else in the module is real.
const chainSpy = vi.hoisted(() => ({ noteRouteLatched: vi.fn(), status: vi.fn() }));
vi.mock("@/server/egress-chain", async (orig) => ({
  ...(await orig<typeof import("@/server/egress-chain")>()),
  noteRouteLatched: chainSpy.noteRouteLatched,
  egressChainStatus: chainSpy.status,
}));

import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { routerProxyAuthorizationValue } from "@/server/egress-chain/protocol";
import { armEgressForwarder, spawnEgressForwarder, teardownEgressForwarder } from "@/server/egress-forwarder";

const SOURCE = join(__dirname, "..", "infra", "egress-forwarder.mjs");
/**
 * The forwarder runs from a byte-identical copy whose path does not contain `egress-forwarder.mjs`: web-egress.test.ts calls
 * reapOrphanEgressForwarders(), which SIGTERMs every process whose cmdline names that file, and vitest runs test files in
 * parallel. The copy is the real code (pinned equal below); its name only keeps it out of the other file's reaper.
 */
const COPY_DIR = mkdtempSync(join(tmpdir(), "fwd-under-test-"));
const FORWARDER = join(COPY_DIR, "forwarder-under-test.mjs");
copyFileSync(SOURCE, FORWARDER);
afterAll(() => rmSync(COPY_DIR, { recursive: true, force: true }));
const WS = "ws-123";
const TOKEN = "tok-synthesized-session-0123456789abcdef";
const b64 = (s: string) => Buffer.from(s, "latin1").toString("base64");
const SESSION_AUTH = `Proxy-Authorization: Basic ${b64(`${WS}:${TOKEN}`)}`;
const GW_INJECTED = `Proxy-Authorization: Basic ${b64(`${WS}:${TOKEN}`)}\r\n`;
const DEAD = "The GitHub access for this session ended. Start a new session to use it again — ✓";
const cred = () => randomBytes(32).toString("base64url");
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
/** Polls `cond` every 10 ms until it holds; throws naming `what` past `timeoutMs` (no fixed wait before an assertion). */
async function until(cond: () => boolean, what: string, timeoutMs = 5000): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (!cond()) {
    if (Date.now() > deadline) throw new Error(`timed out waiting for ${what}`);
    await sleep(10);
  }
}
const reaped = (pid: number): boolean => {
  try {
    process.kill(pid, 0);
    return false;
  } catch {
    return true;
  }
};

const R407 = "HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=soleur\r\nContent-Length: 0\r\n\r\n";
const R403 = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
const R400 = "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
const R405 = "HTTP/1.1 405 Method Not Allowed\r\nAllow: CONNECT\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
const R503 = Buffer.concat([
  Buffer.from(`HTTP/1.1 503 Service Unavailable\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: ${Buffer.byteLength(DEAD)}\r\nConnection: close\r\n\r\n`),
  Buffer.from(DEAD, "utf8"),
]).toString("latin1");
const ESTABLISHED = "HTTP/1.1 200 Connection established\r\n\r\n";

// ---------------------------------------------------------------------------------------------------------------------------
// Stubs
// ---------------------------------------------------------------------------------------------------------------------------

interface Conn {
  head: string;
  tunnel: Buffer;
  closed: boolean;
  sock: net.Socket;
}
interface Recorder {
  port: number;
  conns: Conn[];
  close(): Promise<void>;
}

/** A loopback listener recording each connection's head and the bytes after it; optionally answers the head. */
async function recorder(o: { answer?: string; banner?: string; port?: number; destroyAfterHead?: boolean } = {}): Promise<Recorder> {
  const conns: Conn[] = [];
  const sockets = new Set<net.Socket>();
  const server = net.createServer((sock) => {
    sockets.add(sock);
    const c: Conn = { head: "", tunnel: Buffer.alloc(0), closed: false, sock };
    conns.push(c);
    let buf = Buffer.alloc(0);
    let headDone = false;
    sock.on("data", (d) => {
      if (headDone) {
        c.tunnel = Buffer.concat([c.tunnel, d]);
        return;
      }
      buf = Buffer.concat([buf, d]);
      const end = buf.indexOf("\r\n\r\n");
      if (end === -1) return;
      headDone = true;
      c.head = buf.subarray(0, end + 4).toString("latin1");
      c.tunnel = buf.subarray(end + 4);
      if (o.destroyAfterHead) return void sock.destroy();
      if (o.answer) sock.write(o.answer);
      if (o.banner) sock.write(o.banner);
    });
    sock.on("close", () => {
      c.closed = true;
      sockets.delete(sock);
    });
    sock.on("error", () => {});
  });
  await new Promise<void>((r) => server.listen(o.port ?? 0, "127.0.0.1", r));
  return {
    port: (server.address() as net.AddressInfo).port,
    conns,
    close: () =>
      new Promise<void>((r) => {
        for (const s of sockets) s.destroy();
        server.close(() => r());
      }),
  };
}

/** A loopback port with nothing listening on it (bound then closed). */
async function closedPort(): Promise<number> {
  const s = net.createServer();
  await new Promise<void>((r) => s.listen(0, "127.0.0.1", r));
  const { port } = s.address() as net.AddressInfo;
  await new Promise<void>((r) => s.close(() => r()));
  return port;
}

interface Dialed {
  reply: string;
  closed: boolean;
  sock: net.Socket;
}
/**
 * Dial the forwarder, write each chunk (with a gap), and collect what comes back until it closes. With `waitMs` it waits
 * exactly that long otherwise; without it, it returns 150 ms after every chunk is written and a whole reply head arrived
 * (at most 5 s), so a loaded machine slows it down instead of reading an empty reply.
 */
function dial(port: number, chunks: Array<string | Buffer>, o: { gapMs?: number; waitMs?: number } = {}): Promise<Dialed> {
  return new Promise((resolve) => {
    const out: Buffer[] = [];
    let closed = false;
    let written = false;
    let settled = false;
    const finish = () => {
      if (settled) return;
      settled = true;
      resolve({ reply: Buffer.concat(out).toString("latin1"), closed, sock });
    };
    const settleSoon = () => {
      if (o.waitMs === undefined && written && Buffer.concat(out).includes("\r\n\r\n")) setTimeout(finish, 150);
    };
    const sock = net.connect(port, "127.0.0.1", async () => {
      for (const [i, c] of chunks.entries()) {
        if (i > 0 && o.gapMs) await sleep(o.gapMs);
        if (!sock.destroyed) sock.write(typeof c === "string" ? Buffer.from(c, "latin1") : c);
      }
      written = true;
      settleSoon();
    });
    sock.on("data", (d) => {
      out.push(d);
      settleSoon();
    });
    sock.on("close", () => {
      closed = true;
      finish();
    });
    sock.on("error", () => {});
    setTimeout(finish, o.waitMs ?? 5000);
  });
}

const connectHead = (target: string, auth: string | null = SESSION_AUTH, extra = "") =>
  `CONNECT ${target} HTTP/1.1\r\nHost: ${target}\r\n${auth ? `${auth}\r\n` : ""}${extra}\r\n`;
const upstreamAuth = (c: string) => `Proxy-Authorization: Basic ${b64(`upstream:${c}`)}`;

// ---------------------------------------------------------------------------------------------------------------------------
// TLS ClientHello fixtures (synthesized)
// ---------------------------------------------------------------------------------------------------------------------------

function sniExtension(names: Array<Buffer | string>, nameType = 0): Buffer {
  const entries = Buffer.concat(
    names.map((n) => {
      const b = typeof n === "string" ? Buffer.from(n, "latin1") : n;
      const e = Buffer.alloc(3);
      e[0] = nameType;
      e.writeUInt16BE(b.length, 1);
      return Buffer.concat([e, b]);
    }),
  );
  const list = Buffer.alloc(2);
  list.writeUInt16BE(entries.length);
  const data = Buffer.concat([list, entries]);
  const h = Buffer.alloc(4);
  h.writeUInt16BE(0x0000, 0);
  h.writeUInt16BE(data.length, 2);
  return Buffer.concat([h, data]);
}

/** A ClientHello handshake message; `exts` null = no extensions block at all. */
function helloMessage(exts: Buffer[] | null, type = 0x01): Buffer {
  const parts = [Buffer.from([0x03, 0x03]), Buffer.alloc(32, 7), Buffer.from([0]), Buffer.from([0, 2, 0x13, 0x01]), Buffer.from([1, 0])];
  if (exts) {
    // A supported_versions extension beside the SNI, as a real client sends.
    const all = Buffer.concat([...exts, Buffer.from([0x00, 0x2b, 0x00, 0x03, 0x02, 0x03, 0x04])]);
    const len = Buffer.alloc(2);
    len.writeUInt16BE(all.length);
    parts.push(len, all);
  }
  const body = Buffer.concat(parts);
  const hdr = Buffer.alloc(4);
  hdr[0] = type;
  hdr.writeUIntBE(body.length, 1, 3);
  return Buffer.concat([hdr, body]);
}

function record(fragment: Buffer, type = 0x16): Buffer {
  const h = Buffer.from([type, 0x03, 0x01, 0, 0]);
  h.writeUInt16BE(fragment.length, 3);
  return Buffer.concat([h, fragment]);
}

const hello = (sni: Buffer | string | null): Buffer => record(helloMessage(sni === null ? [] : [sniExtension([sni])]));

// ---------------------------------------------------------------------------------------------------------------------------
// The forwarder process
// ---------------------------------------------------------------------------------------------------------------------------

interface Fwd {
  proc: ChildProcess;
  port: number;
  stdout: () => string;
  stderr: () => string;
  /** Write a line to stdin and wait for the next arm verdict line. */
  arm: (line: string) => Promise<"armed" | "refused" | "none">;
}

const live: ChildProcess[] = [];

async function startForwarder(o: { chain: boolean; gwPort: number; injectEnv?: string }): Promise<Fwd> {
  const env: NodeJS.ProcessEnv = {
    PATH: process.env.PATH,
    NODE_ENV: process.env.NODE_ENV,
    EGRESS_SESSION_TOKEN: TOKEN,
    EGRESS_WORKSPACE_ID: WS,
    EGRESS_GW_HOST: "127.0.0.1",
    EGRESS_GW_PORT: String(o.gwPort),
  };
  if (o.chain) env.EGRESS_INJECT_HOSTS = o.injectEnv ?? GITHUB_INJECT_HOSTS.join(",");
  const proc: ChildProcess = spawn(process.execPath, [FORWARDER], { env, stdio: [o.chain ? "pipe" : "ignore", "pipe", "pipe"] });
  live.push(proc);
  let out = "";
  let err = "";
  proc.stdout!.on("data", (d: Buffer) => (out += d.toString("utf8")));
  proc.stderr!.on("data", (d: Buffer) => (err += d.toString("utf8")));
  proc.stdin?.on("error", () => {});
  const port = await new Promise<number>((resolve, reject) => {
    const t = setTimeout(() => reject(new Error("no bind")), 5000);
    const check = () => {
      const m = /egress-forwarder-listening (\d+)/.exec(out);
      if (m) {
        clearTimeout(t);
        resolve(Number(m[1]));
      }
    };
    proc.stdout!.on("data", check);
    proc.once("exit", (code) => {
      clearTimeout(t);
      reject(new Error(`exited ${code}`));
    });
  });
  const verdicts = () => (out.match(/^egress-forwarder-arm(?:ed|-refused)$/gm) ?? []).length;
  return {
    proc,
    port,
    stdout: () => out,
    stderr: () => err,
    arm: async (line: string) => {
      const before = verdicts();
      proc.stdin!.write(line);
      const deadline = Date.now() + 2000;
      while (verdicts() === before && Date.now() < deadline) await sleep(10);
      const all = out.match(/^egress-forwarder-arm(?:ed|-refused)$/gm) ?? [];
      if (all.length === before) return "none";
      return all[all.length - 1] === "egress-forwarder-armed" ? "armed" : "refused";
    },
  };
}

interface ArmFields {
  routerCredential: string;
  upstreamCredential: string;
  tunnelPath: string;
  injectHosts: string[];
  deadText: string;
}
const armLine = (f: Partial<ArmFields> & { tunnelPath: string }, extra: Record<string, unknown> = {}) =>
  `${JSON.stringify({ routerCredential: cred(), upstreamCredential: cred(), injectHosts: [...GITHUB_INJECT_HOSTS], deadText: DEAD, ...f, ...extra })}\n`;

let gw: Recorder;
let tunnel: Recorder;

beforeEach(async () => {
  gw = await recorder({ answer: ESTABLISHED });
  tunnel = await recorder({ answer: ESTABLISHED });
});

afterEach(async () => {
  for (const p of live.splice(0)) p.kill("SIGKILL");
  await gw.close();
  await tunnel.close();
});

/** A chain-mode forwarder armed with fresh credentials against the `tunnel` recorder. */
async function armedForwarder(): Promise<Fwd & { router: string; upstream: string }> {
  const f = await startForwarder({ chain: true, gwPort: gw.port });
  const router = cred();
  const upstream = cred();
  expect(await f.arm(armLine({ routerCredential: router, upstreamCredential: upstream, tunnelPath: `127.0.0.1:${tunnel.port}` }))).toBe("armed");
  return { ...f, router, upstream };
}

// ---------------------------------------------------------------------------------------------------------------------------
// stdin ignore: today's behaviour, byte for byte
// ---------------------------------------------------------------------------------------------------------------------------

describe("stdin ignore (no chain): today's behaviour, byte for byte (A-1, P3)", () => {
  it("prints exactly one line and nothing on stderr; stdin is /dev/null, never read", async () => {
    const f = await startForwarder({ chain: false, gwPort: gw.port });
    await dial(f.port, [connectHead("example.com:443")]);
    expect(f.stdout()).toBe(`egress-forwarder-listening ${f.port}\n`);
    expect(f.stderr()).toBe("");
    expect(readlinkSync(`/proc/${f.proc.pid}/fd/0`)).toBe("/dev/null");
  }, 15000);

  it("golden over CONNECT heads: 407 bytes, and every authenticated head reaches the gateway rewritten, inject hosts included", async () => {
    const f = await startForwarder({ chain: false, gwPort: gw.port });
    expect((await dial(f.port, [connectHead("example.com:443", null)])).reply).toBe(R407);
    const heads = [
      connectHead("github.com:443"),
      connectHead("API.GitHub.com.:443"),
      connectHead("github.com:22"),
      connectHead("example.com:443", SESSION_AUTH, "X-Custom: keep\r\n"),
      `GET http://example.com/ HTTP/1.1\r\nHost: example.com\r\n${SESSION_AUTH}\r\n\r\n`,
      `NOT A REQUEST LINE\r\n${SESSION_AUTH}\r\n\r\n`,
    ];
    for (const h of heads) {
      const before = gw.conns.length;
      const d = await dial(f.port, [h]);
      expect(d.reply, h).toBe(ESTABLISHED);
      expect(gw.conns.length, h).toBe(before + 1);
      const without = h.slice(0, -4).split("\r\n").filter((l) => !/^proxy-authorization:/i.test(l)).join("\r\n");
      expect(gw.conns[before].head, h).toBe(`${without}\r\n${GW_INJECTED}\r\n`);
    }
    expect(tunnel.conns).toHaveLength(0);
  }, 20000);

  it("no SNI check: a ClientHello naming an inject host inside an example.com tunnel reaches the gateway unchanged", async () => {
    const f = await startForwarder({ chain: false, gwPort: gw.port });
    const ch = hello("github.com");
    await dial(f.port, [connectHead("example.com:443"), ch], { gapMs: 100, waitMs: 1000 });
    expect(gw.conns[0].tunnel.equals(ch)).toBe(true);
    expect(f.stderr()).toBe("");
  }, 15000);

  it("spawnEgressForwarder without a chain: the env is today's six keys and stdin is /dev/null", async () => {
    const tokenDir = mkdtempSync(join(tmpdir(), "egress-tokens-"));
    vi.stubEnv("EGRESS_TOKEN_DIR", tokenDir);
    vi.stubEnv("EGRESS_FORWARDER_PATH", FORWARDER);
    vi.stubEnv("EGRESS_GW_HOST", "127.0.0.1");
    vi.stubEnv("EGRESS_GW_PORT", String(gw.port));
    try {
      const h = await spawnEgressForwarder("conv-golden", WS);
      const keys = readFileSync(`/proc/${h.pid}/environ`, "latin1").split("\0").filter(Boolean).map((kv) => kv.split("=")[0]);
      expect(keys.sort()).toEqual(["EGRESS_GW_HOST", "EGRESS_GW_PORT", "EGRESS_SESSION_TOKEN", "EGRESS_WORKSPACE_ID", "NODE_ENV", "PATH"].sort());
      expect(readlinkSync(`/proc/${h.pid}/fd/0`)).toBe("/dev/null");
      await expect(armEgressForwarder("conv-golden", { routerCredential: cred(), upstreamCredential: cred(), tunnelPath: `127.0.0.1:${tunnel.port}`, deadText: DEAD })).rejects.toThrow(
        /no chain-mode forwarder/,
      );
    } finally {
      teardownEgressForwarder("conv-golden", "session-end");
      vi.unstubAllEnvs();
      rmSync(tokenDir, { recursive: true, force: true });
    }
  }, 15000);
});

// ---------------------------------------------------------------------------------------------------------------------------
// Chain mode: startup, unarmed, the arm line
// ---------------------------------------------------------------------------------------------------------------------------

describe("chain mode: the inject set at spawn (CTO fork A)", () => {
  it.each([
    ["empty", ""],
    ["three hosts", GITHUB_INJECT_HOSTS.slice(0, 3).join(",")],
    ["five hosts", [...GITHUB_INJECT_HOSTS, "gist.github.com"].join(",")],
    ["a duplicate", [...GITHUB_INJECT_HOSTS.slice(0, 3), GITHUB_INJECT_HOSTS[0]].join(",")],
    ["upper case", GITHUB_INJECT_HOSTS.map((h) => h.toUpperCase()).join(",")],
    ["a trailing dot", GITHUB_INJECT_HOSTS.map((h, i) => (i === 0 ? `${h}.` : h)).join(",")],
  ])("a malformed EGRESS_INJECT_HOSTS (%s) exits 1 before listening", async (_what, value) => {
    await expect(startForwarder({ chain: true, gwPort: gw.port, injectEnv: value })).rejects.toThrow(/exited 1/);
  }, 15000);
});

describe("chain mode, unarmed (R19)", () => {
  it("inject hosts in any accepted spelling get 403 and reach neither the gateway nor tunnel_listen", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    for (const h of GITHUB_INJECT_HOSTS) {
      for (const t of [`${h}:443`, `${h.toUpperCase()}:443`, `${h}.:443`, `${h}:80`]) {
        expect((await dial(f.port, [connectHead(t)])).reply, t).toBe(R403);
      }
    }
    expect(gw.conns).toHaveLength(0);
    expect(tunnel.conns).toHaveLength(0);
  }, 30000);

  it("every other host reaches the gateway exactly as today", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    const h = connectHead("example.com:443", SESSION_AUTH, "X-Custom: keep\r\n");
    expect((await dial(f.port, [h])).reply).toBe(ESTABLISHED);
    expect(gw.conns[0].head).toBe(`CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\nX-Custom: keep\r\n${GW_INJECTED}\r\n`);
  }, 15000);

  it("400/405 come before the 407 check; an upstream-only credential before the arm is 407", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    expect((await dial(f.port, ["HELLO\r\n\r\n"])).reply).toBe(R400);
    expect((await dial(f.port, ["GET http://example.com/ HTTP/1.1\r\nHost: example.com\r\n\r\n"])).reply).toBe(R405);
    expect((await dial(f.port, [connectHead("example.com:443", upstreamAuth(cred()))])).reply).toBe(R407);
    expect(gw.conns).toHaveLength(0);
  }, 15000);

  it("the SNI check runs unarmed too (CTO fork C)", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    const d = await dial(f.port, [connectHead("example.com:443"), hello("github.com")], { gapMs: 100, waitMs: 3000 });
    expect(d.closed).toBe(true);
    expect(gw.conns[0].tunnel.length).toBe(0);
  }, 15000);
});

describe("chain mode: the arm line (R19, CLO L19)", () => {
  it("is accepted once and acknowledged; a second line is refused and the first arm stands", async () => {
    const f = await armedForwarder();
    const other = await recorder({ answer: ESTABLISHED });
    try {
      expect(await f.arm(armLine({ tunnelPath: `127.0.0.1:${other.port}` }))).toBe("refused");
      expect((await dial(f.port, [connectHead("api.github.com:443")])).reply).toBe(ESTABLISHED);
      expect(tunnel.conns).toHaveLength(1);
      expect(other.conns).toHaveLength(0);
      expect(f.stdout().match(/^egress-forwarder-armed$/gm)).toHaveLength(1);
    } finally {
      await other.close();
    }
  }, 15000);

  const tp = () => `127.0.0.1:${tunnel.port}`;
  const bad: Array<[string, () => string]> = [
    ["not JSON", () => "router=x\n"],
    ["an array", () => "[]\n"],
    ["an extra key", () => armLine({ tunnelPath: tp() }, { extra: 1 })],
    ["a missing key", () => `${JSON.stringify({ routerCredential: cred(), upstreamCredential: cred(), tunnelPath: tp(), injectHosts: [...GITHUB_INJECT_HOSTS] })}\n`],
    ["a short router credential", () => armLine({ tunnelPath: tp(), routerCredential: "short" })],
    ["a credential outside base64url", () => armLine({ tunnelPath: tp(), upstreamCredential: `${cred()}+/=` })],
    ["equal credentials", () => {
      const c = cred();
      return armLine({ tunnelPath: tp(), routerCredential: c, upstreamCredential: c });
    }],
    ["a non-loopback tunnelPath", () => armLine({ tunnelPath: `10.0.0.1:${tunnel.port}` })],
    ["a unix socket tunnelPath", () => armLine({ tunnelPath: "/dev/shm/chain/tunnel.sock" })],
    ["port 0", () => armLine({ tunnelPath: "127.0.0.1:0" })],
    ["gist.github.com added (Guard 6 row 1)", () => armLine({ tunnelPath: tp(), injectHosts: [...GITHUB_INJECT_HOSTS, "gist.github.com"] })],
    ["a host missing", () => armLine({ tunnelPath: tp(), injectHosts: GITHUB_INJECT_HOSTS.slice(0, 3) })],
    ["a host duplicated", () => armLine({ tunnelPath: tp(), injectHosts: [...GITHUB_INJECT_HOSTS.slice(0, 3), GITHUB_INJECT_HOSTS[0]] })],
    ["a CR in deadText", () => armLine({ tunnelPath: tp(), deadText: "line one\r\nline two" })],
    ["deadText over 1 KiB", () => armLine({ tunnelPath: tp(), deadText: "é".repeat(513) })],
    ["an empty deadText", () => armLine({ tunnelPath: tp(), deadText: "" })],
  ];
  it.each(bad)("refuses %s, never echoes it, and accepts no later line", async (_what, line) => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    const l = line();
    expect(await f.arm(l)).toBe("refused");
    expect(await f.arm(armLine({ tunnelPath: tp() }))).toBe("refused");
    expect((await dial(f.port, [connectHead("api.github.com:443")])).reply).toBe(R403);
    expect(tunnel.conns).toHaveLength(0);
    for (const piece of l.match(/[A-Za-z0-9_-]{16,}/g) ?? []) {
      expect(f.stdout()).not.toContain(piece);
      expect(f.stderr()).not.toContain(piece);
    }
    expect(f.stderr()).toMatch(/^egress-forwarder-event arm-refused$/m);
  }, 15000);

  it("a line over 8 KiB without a newline is refused", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    f.proc.stdin!.write("x".repeat(9 * 1024));
    const deadline = Date.now() + 2000;
    while (!/egress-forwarder-arm-refused/.test(f.stdout()) && Date.now() < deadline) await sleep(10);
    expect(f.stdout()).toMatch(/^egress-forwarder-arm-refused$/m);
    expect(await f.arm(armLine({ tunnelPath: tp() }))).toBe("refused");
  }, 15000);

  it("must-PASS: the hosts in a different order arm (Guard 6)", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    expect(await f.arm(armLine({ tunnelPath: tp(), injectHosts: [...GITHUB_INJECT_HOSTS].reverse() }))).toBe("armed");
  }, 15000);

  it("the .mjs spells no host: its inject set comes from the env and the arm line only (Guard 6 row 1)", () => {
    expect(readFileSync(FORWARDER).equals(readFileSync(SOURCE))).toBe(true);
    const src = readFileSync(SOURCE, "utf8");
    for (const h of GITHUB_INJECT_HOSTS) expect(src).not.toContain(h);
    expect(src.toLowerCase()).not.toContain("github");
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Armed routes
// ---------------------------------------------------------------------------------------------------------------------------

describe("chain mode, armed: the routes (R1, R18, R21, F105)", () => {
  it("each inject host on :443 goes to tunnel_listen with a fresh head carrying only the router-only credential", async () => {
    const f = await armedForwarder();
    for (const [i, h] of GITHUB_INJECT_HOSTS.entries()) {
      const d = await dial(f.port, [connectHead(`${h}:443`, SESSION_AUTH, "X-Custom: leak\r\nUser-Agent: git/2.47.0\r\n")]);
      expect(d.reply).toBe(ESTABLISHED);
      expect(tunnel.conns[i].head).toBe(`CONNECT ${h}:443 HTTP/1.1\r\nHost: ${h}:443\r\nProxy-Authorization: ${routerProxyAuthorizationValue(f.router)}\r\n\r\n`);
      expect(tunnel.conns[i].head).not.toContain(TOKEN);
      expect(tunnel.conns[i].head).not.toContain(b64(`${WS}:${TOKEN}`));
    }
    expect(gw.conns).toHaveLength(0);
  }, 20000);

  it("the target is lowercased and one trailing dot stripped; more dots are 403 (CTO fork C)", async () => {
    const f = await armedForwarder();
    expect((await dial(f.port, [connectHead("API.GitHub.COM.:443")])).reply).toBe(ESTABLISHED);
    expect(tunnel.conns[0].head.split("\r\n")[0]).toBe("CONNECT api.github.com:443 HTTP/1.1");
    expect((await dial(f.port, [connectHead("api.github.com..:443")])).reply).toBe(R403);
    expect(tunnel.conns).toHaveLength(1);
    expect(gw.conns).toHaveLength(0);
  }, 15000);

  it("the tunnel carries bytes both ways, the client's early bytes included", async () => {
    const f = await armedForwarder();
    const ch = hello("api.github.com");
    const d = await dial(f.port, [Buffer.concat([Buffer.from(connectHead("api.github.com:443"), "latin1"), ch]), Buffer.from("more")], { gapMs: 100, waitMs: 1000 });
    expect(d.reply).toBe(ESTABLISHED);
    expect(tunnel.conns[0].tunnel.equals(Buffer.concat([ch, Buffer.from("more")]))).toBe(true);
  }, 15000);

  it("an inject host on another port gets 403 and goes nowhere", async () => {
    const f = await armedForwarder();
    for (const t of ["github.com:80", "api.github.com:8443", "uploads.github.com:22", "codeload.github.com:444"]) {
      expect((await dial(f.port, [connectHead(t)])).reply, t).toBe(R403);
    }
    expect(tunnel.conns).toHaveLength(0);
    expect(gw.conns).toHaveLength(0);
  }, 15000);

  it("the upstream-only credential always reaches the gateway, inject host or not, never tunnel_listen (R18)", async () => {
    const f = await armedForwarder();
    const d = await dial(f.port, [connectHead("api.github.com:443", upstreamAuth(f.upstream))]);
    expect(d.reply).toBe(ESTABLISHED);
    expect(gw.conns[0].head).toBe(`CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\n${GW_INJECTED}\r\n`);
    // The injector's own upstream TLS carries the inject host's SNI: not SNI-checked on this route.
    await dial(f.port, [connectHead("github.com:443", upstreamAuth(f.upstream)), hello("github.com")], { gapMs: 100, waitMs: 1000 });
    expect(gw.conns[1].tunnel.equals(hello("github.com"))).toBe(true);
    expect((await dial(f.port, [connectHead("example.com:443", upstreamAuth(f.upstream))])).reply).toBe(ESTABLISHED);
    expect(tunnel.conns).toHaveLength(0);
  }, 15000);

  it("407: the router-only credential presented inbound, a wrong value, two Proxy-Authorization lines, none", async () => {
    const f = await armedForwarder();
    for (const auth of [
      `Proxy-Authorization: Basic ${b64(`router:${f.router}`)}`,
      `Proxy-Authorization: Basic ${b64(`${WS}:not-the-token`)}`,
      `Proxy-Authorization: Basic ${b64(`upstream:${cred()}`)}`,
      `${SESSION_AUTH}\r\n${SESSION_AUTH}`,
      `Proxy-Authorization: Bearer ${TOKEN}`,
      null,
    ]) {
      const d = await dial(f.port, [connectHead("api.github.com:443", auth)]);
      expect(d.reply, String(auth)).toBe(R407);
      expect(d.reply).not.toContain(f.router);
    }
    expect(tunnel.conns).toHaveLength(0);
    expect(gw.conns).toHaveLength(0);
  }, 15000);

  it("an unparseable head is 400 and a non-CONNECT method 405, before the 407 check (F105)", async () => {
    const f = await armedForwarder();
    for (const [h, want] of [
      ["NOT A REQUEST LINE\r\n\r\n", R400],
      ["CONNECT HTTP/1.1\r\n\r\n", R400],
      ["CONNECT api.github.com HTTP/1.1\r\n\r\n", R400],
      ["CONNECT api.github.com:99999 HTTP/1.1\r\n\r\n", R400],
      ["CONNECT codeload.github.com:0443 HTTP/1.1\r\n\r\n", R400],
      ["CONNECT example.com:0 HTTP/1.1\r\n\r\n", R400],
      ["CONNECT :443 HTTP/1.1\r\n\r\n", R400],
      [Buffer.from("CONNECT ａｐｉ.github.com:443 HTTP/1.1\r\n\r\n", "utf8"), R400],
      ["CONNECT api.github.com:443 HTTP/2.0\r\n\r\n", R400],
      ["GET https://api.github.com/user HTTP/1.1\r\nHost: api.github.com\r\n\r\n", R405],
      ["connect api.github.com:443 HTTP/1.1\r\n\r\n", R405],
    ] as const) {
      expect((await dial(f.port, [h])).reply, String(h)).toBe(want);
    }
    expect(tunnel.conns).toHaveLength(0);
    expect(gw.conns).toHaveLength(0);
  }, 15000);

  it("every other host goes to the gateway as today (head rewritten, our credential injected)", async () => {
    const f = await armedForwarder();
    const h = connectHead("example.com:443", SESSION_AUTH, "X-Custom: keep\r\n");
    expect((await dial(f.port, [h])).reply).toBe(ESTABLISHED);
    expect(gw.conns[0].head).toBe(`CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\nX-Custom: keep\r\n${GW_INJECTED}\r\n`);
    expect((await dial(f.port, [connectHead("[::1]:443")])).reply).toBe(ESTABLISHED);
    expect(tunnel.conns).toHaveLength(0);
  }, 15000);
});

describe("chain mode, armed: the dead-route latch (R21, CTO fork D, Guard 7 rows 3, 3b)", () => {
  it("a refused connect to tunnel_listen latches: 503 with the dead text, later inject CONNECTs never dial, other hosts keep working", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    const port = await closedPort();
    expect(await f.arm(armLine({ tunnelPath: `127.0.0.1:${port}` }))).toBe("armed");
    const first = await dial(f.port, [connectHead("github.com:443")]);
    expect(first.reply).toBe(R503);
    expect(first.closed).toBe(true);
    expect(f.stderr()).toMatch(/^egress-forwarder-event inject-route-latched$/m);
    // A listener appears on that port: the latch is read before any dial, so it sees nothing.
    const late = await recorder({ answer: ESTABLISHED, port });
    try {
      for (const h of GITHUB_INJECT_HOSTS) expect((await dial(f.port, [connectHead(`${h}:443`)])).reply).toBe(R503);
      expect(late.conns).toHaveLength(0);
      expect(gw.conns).toHaveLength(0); // no fallback route for an inject host
      expect((await dial(f.port, [connectHead("example.com:443")])).reply).toBe(ESTABLISHED);
      expect(gw.conns).toHaveLength(1);
      expect(f.stderr().match(/inject-route-latched/g)).toHaveLength(1);
    } finally {
      await late.close();
    }
  }, 20000);

  it("a tunnel_listen that goes away after the chain was disposed latches on the next connect", async () => {
    const f = await armedForwarder();
    expect((await dial(f.port, [connectHead("api.github.com:443")])).reply).toBe(ESTABLISHED);
    await tunnel.close();
    expect((await dial(f.port, [connectHead("api.github.com:443")])).reply).toBe(R503);
    tunnel = await recorder({ answer: ESTABLISHED }); // for afterEach
  }, 15000);

  it("an error after the tunnel is up latches nothing (the hook's REJECT path, a reset)", async () => {
    const reset = await recorder({ destroyAfterHead: true });
    try {
      const f = await startForwarder({ chain: true, gwPort: gw.port });
      expect(await f.arm(armLine({ tunnelPath: `127.0.0.1:${reset.port}` }))).toBe("armed");
      const d = await dial(f.port, [connectHead("api.github.com:443")]);
      expect(d.closed).toBe(true);
      expect(d.reply).toBe("");
      await dial(f.port, [connectHead("api.github.com:443")]);
      expect(reset.conns).toHaveLength(2);
      expect(f.stderr()).not.toContain("inject-route-latched");
    } finally {
      await reset.close();
    }
  }, 15000);

  it("the 503 carries Content-Length in bytes and the dead text as UTF-8 text/plain", async () => {
    const f = await startForwarder({ chain: true, gwPort: gw.port });
    expect(await f.arm(armLine({ tunnelPath: `127.0.0.1:${await closedPort()}` }))).toBe("armed");
    const raw = await new Promise<Buffer>((resolve) => {
      const out: Buffer[] = [];
      const s = net.connect(f.port, "127.0.0.1", () => s.write(connectHead("github.com:443")));
      s.on("data", (d) => out.push(d));
      s.on("close", () => resolve(Buffer.concat(out)));
    });
    const sep = raw.indexOf("\r\n\r\n");
    const head = raw.subarray(0, sep).toString("latin1");
    expect(head).toContain("Content-Type: text/plain; charset=utf-8");
    expect(head).toContain(`Content-Length: ${Buffer.byteLength(DEAD)}`);
    expect(raw.subarray(sep + 4).toString("utf8")).toBe(DEAD);
  }, 15000);
});

// ---------------------------------------------------------------------------------------------------------------------------
// The SNI check (R3 flip, CTO Q4, fork C)
// ---------------------------------------------------------------------------------------------------------------------------

describe("chain mode, armed: the SNI check on non-inject CONNECTs (CTO Q4)", () => {
  const closes: Array<[string, string, () => Buffer[], string]> = [
    ["case", "example.com:443", () => [hello("API.GitHub.COM")], "sni-inject-host"],
    ["a trailing dot", "example.com:443", () => [hello("github.com.")], "sni-inject-host"],
    ["two trailing dots", "example.com:443", () => [hello("github.com..")], "sni-inject-host"],
    ["fullwidth", "example.com:443", () => [hello(Buffer.from("ｇｉｔｈｕｂ.com", "utf8"))], "sni-malformed"],
    ["an IP literal with SNI api.github.com", "140.82.112.3:443", () => [hello("api.github.com")], "sni-inject-host"],
    ["example.com with SNI github.com", "example.com:443", () => [hello("github.com")], "sni-inject-host"],
    ["on another port", "example.com:8443", () => [hello("codeload.github.com")], "sni-inject-host"],
    ["split ClientHello (TCP)", "example.com:443", () => {
      const h = hello("uploads.github.com");
      return [h.subarray(0, 3), h.subarray(3, 40), h.subarray(40)];
    }, "sni-inject-host"],
    ["split ClientHello (two TLS records)", "example.com:443", () => {
      const m = helloMessage([sniExtension(["api.github.com"])]);
      return [record(m.subarray(0, 20)), record(m.subarray(20))];
    }, "sni-inject-host"],
    ["two server_name extensions", "example.com:443", () => [record(helloMessage([sniExtension(["example.com"]), sniExtension(["github.com"])]))], "sni-malformed"],
    ["two names in one extension", "example.com:443", () => [record(helloMessage([sniExtension(["example.com", "github.com"])]))], "sni-malformed"],
    ["a name_type other than host_name", "example.com:443", () => [record(helloMessage([sniExtension(["example.com"], 1)]))], "sni-malformed"],
    ["an empty name after the dots", "example.com:443", () => [hello("...")], "sni-malformed"],
    ["not a ClientHello", "example.com:443", () => [record(helloMessage([sniExtension(["example.com"])], 0x02))], "sni-malformed"],
    ["a non-handshake record before the ClientHello is whole", "example.com:443", () => {
      const m = helloMessage([sniExtension(["example.com"])]);
      return [Buffer.concat([record(m.subarray(0, 20)), record(Buffer.from([1, 0]), 0x15)])];
    }, "sni-malformed"],
    ["incomplete past 16 KiB", "example.com:443", () => {
      const h = Buffer.from([0x16, 0x03, 0x01, 0x40, 0x00, 0x01, 0x00, 0x40, 0x00]);
      // A 16 KiB record still one byte short of whole when the hold passes 16 KiB.
      return [h, Buffer.alloc(8000), Buffer.alloc(8378)];
    }, "sni-incomplete"],
  ];

  it.each(closes)("%s: both sides close, nothing reaches the gateway's tunnel", async (_what, target, flight, op) => {
    const f = await armedForwarder();
    const d = await dial(f.port, [connectHead(target), ...flight()], { gapMs: 60, waitMs: 3000 });
    expect(d.closed).toBe(true);
    expect(gw.conns).toHaveLength(1);
    expect(gw.conns[0].tunnel.length).toBe(0);
    await until(() => gw.conns[0].closed, "the gateway side to close");
    expect(gw.conns[0].closed).toBe(true);
    expect(tunnel.conns).toHaveLength(0);
    expect(f.stderr()).toMatch(new RegExp(`^egress-forwarder-event ${op}$`, "m"));
    // A constant line: never the SNI.
    expect(f.stderr().toLowerCase()).not.toContain("github");
  }, 15000);

  it("incomplete within 5 s: both sides close", async () => {
    const f = await armedForwarder();
    const h = hello("example.com");
    const d = await dial(f.port, [connectHead("example.com:443"), h.subarray(0, 10)], { gapMs: 60, waitMs: 6500 });
    expect(d.closed).toBe(true);
    expect(gw.conns[0].tunnel.length).toBe(0);
    expect(f.stderr()).toMatch(/^egress-forwarder-event sni-incomplete$/m);
  }, 15000);

  const passes: Array<[string, string, () => Buffer[]]> = [
    ["a non-inject SNI", "example.com:443", () => [hello("example.com")]],
    ["a subdomain that is not an inject host", "example.com:443", () => [hello("gist.github.com")]],
    ["no SNI extension (recorded residual)", "example.com:443", () => [hello(null)]],
    ["no extensions block", "example.com:443", () => [record(helloMessage(null))]],
    ["a first byte that is not TLS", "example.com:443", () => [Buffer.from("GET / HTTP/1.1\r\n\r\n")]],
    ["split ClientHello, non-inject SNI", "example.com:443", () => {
      const h = hello("example.org");
      return [h.subarray(0, 7), h.subarray(7)];
    }],
  ];

  it.each(passes)("%s: the held bytes reach the gateway in order and the tunnel stays open", async (_what, target, flight) => {
    const f = await armedForwarder();
    const bytes = flight();
    const d = await dial(f.port, [connectHead(target), ...bytes, Buffer.from("after")], { gapMs: 60, waitMs: 1500 });
    expect(d.closed).toBe(false);
    expect(d.reply).toBe(ESTABLISHED);
    expect(gw.conns[0].tunnel.equals(Buffer.concat([...bytes, Buffer.from("after")]))).toBe(true);
    expect(f.stderr()).not.toMatch(/egress-forwarder-event sni-/);
    d.sock.destroy();
  }, 15000);

  it("a server-first protocol is untouched: the banner flows, the client's later bytes pass", async () => {
    const smtp = await recorder({ answer: ESTABLISHED, banner: "220 synthesized ESMTP\r\n" });
    try {
      const f = await startForwarder({ chain: true, gwPort: smtp.port });
      expect(await f.arm(armLine({ tunnelPath: `127.0.0.1:${tunnel.port}` }))).toBe("armed");
      const sock = net.connect(f.port, "127.0.0.1", () => sock.write(connectHead("mail.example.com:25")));
      let got = "";
      sock.on("data", (d) => (got += d.toString("latin1")));
      const deadline = Date.now() + 3000;
      while (!got.includes("220 synthesized") && Date.now() < deadline) await sleep(20);
      expect(got).toBe(`${ESTABLISHED}220 synthesized ESMTP\r\n`);
      sock.write("EHLO client.example\r\n");
      await until(() => (smtp.conns[0]?.tunnel.length ?? 0) >= "EHLO client.example\r\n".length, "the client's bytes to reach the tunnel");
      expect(smtp.conns[0].tunnel.toString("latin1")).toBe("EHLO client.example\r\n");
      sock.destroy();
    } finally {
      await smtp.close();
    }
  }, 15000);
});

// ---------------------------------------------------------------------------------------------------------------------------
// server/egress-forwarder.ts: the chain spawn, armEgressForwarder, and the cross-phase contract
// ---------------------------------------------------------------------------------------------------------------------------

describe("server/egress-forwarder.ts: chain spawn and armEgressForwarder (R19)", () => {
  let tokenDir: string;
  beforeEach(() => {
    tokenDir = mkdtempSync(join(tmpdir(), "egress-tokens-"));
    vi.stubEnv("EGRESS_TOKEN_DIR", tokenDir);
    vi.stubEnv("EGRESS_FORWARDER_PATH", FORWARDER);
    vi.stubEnv("EGRESS_GW_HOST", "127.0.0.1");
    vi.stubEnv("EGRESS_GW_PORT", String(gw.port));
    logged.length = 0;
    chainSpy.noteRouteLatched.mockClear();
    chainSpy.status.mockReset().mockReturnValue({ generation: 7, state: "starting", cause: null, stage: null });
  });
  afterEach(() => {
    teardownEgressForwarder("conv-chain", "session-end");
    vi.unstubAllEnvs();
    rmSync(tokenDir, { recursive: true, force: true });
  });

  const arm = (o: Partial<{ routerCredential: string; upstreamCredential: string; tunnelPath: string; deadText: string }> = {}) => ({
    routerCredential: cred(),
    upstreamCredential: cred(),
    tunnelPath: `127.0.0.1:${tunnel.port}`,
    deadText: DEAD,
    ...o,
  });

  it("stdin is a pipe and the env is today's six keys plus EGRESS_INJECT_HOSTS = the inject-hosts.ts tuple", async () => {
    const h = await spawnEgressForwarder("conv-chain", WS, undefined, { chain: true });
    expect(readlinkSync(`/proc/${h.pid}/fd/0`)).toMatch(/^(socket|pipe):/);
    const env = Object.fromEntries(
      readFileSync(`/proc/${h.pid}/environ`, "latin1").split("\0").filter(Boolean).map((kv) => [kv.slice(0, kv.indexOf("=")), kv.slice(kv.indexOf("=") + 1)]),
    );
    expect(Object.keys(env).sort()).toEqual(["EGRESS_GW_HOST", "EGRESS_GW_PORT", "EGRESS_INJECT_HOSTS", "EGRESS_SESSION_TOKEN", "EGRESS_WORKSPACE_ID", "NODE_ENV", "PATH"].sort());
    expect(env.EGRESS_INJECT_HOSTS.split(",")).toEqual([...GITHUB_INJECT_HOSTS]);
  }, 15000);

  it("arms once: resolves on the acknowledgement, every tuple host then routes to tunnel_listen; a second call rejects without a write", async () => {
    const h = await spawnEgressForwarder("conv-chain", WS, undefined, { chain: true });
    const a = arm();
    await armEgressForwarder("conv-chain", a);
    for (const host of GITHUB_INJECT_HOSTS) {
      expect((await dial(h.port, [`CONNECT ${host}:443 HTTP/1.1\r\nProxy-Authorization: Basic ${b64(`${WS}:${h.token}`)}\r\n\r\n`])).reply).toBe(ESTABLISHED);
    }
    expect(tunnel.conns.map((c) => c.head.split("\r\n")[0])).toEqual(GITHUB_INJECT_HOSTS.map((host) => `CONNECT ${host}:443 HTTP/1.1`));
    await expect(armEgressForwarder("conv-chain", arm())).rejects.toThrow(/already sent/);
  }, 15000);

  it("rejects when the forwarder refuses the line, with a message that carries no part of it", async () => {
    await spawnEgressForwarder("conv-chain", WS, undefined, { chain: true });
    const a = arm({ tunnelPath: "10.1.2.3:443" });
    const err = await armEgressForwarder("conv-chain", a).catch((e: Error) => e);
    expect(err).toBeInstanceOf(Error);
    expect((err as Error).message).toBe("egress forwarder refused the arm line");
    expect((err as Error).message).not.toContain(a.routerCredential);
  }, 15000);

  it("rejects with no forwarder, and when the forwarder exited", async () => {
    await expect(armEgressForwarder("conv-none", arm())).rejects.toThrow(/no chain-mode forwarder/);
    const h = await spawnEgressForwarder("conv-chain", WS, undefined, { chain: true });
    process.kill(h.pid, "SIGKILL");
    // Reaped means the parent saw the exit (its exit handler has run).
    await until(() => reaped(h.pid), "the forwarder to be reaped");
    await expect(armEgressForwarder("conv-chain", arm())).rejects.toThrow(/egress forwarder/);
  }, 15000);

  it("no credential in argv, env, a reply or a log line", async () => {
    const h = await spawnEgressForwarder("conv-chain", WS, undefined, { chain: true });
    const a = arm({ tunnelPath: `127.0.0.1:${await closedPort()}` });
    await armEgressForwarder("conv-chain", a);
    const sessionAuth = `Proxy-Authorization: Basic ${b64(`${WS}:${h.token}`)}`;
    const replies = [
      (await dial(h.port, [`CONNECT github.com:443 HTTP/1.1\r\n${sessionAuth}\r\n\r\n`])).reply, // 503 (latched)
      (await dial(h.port, [`CONNECT github.com:80 HTTP/1.1\r\n${sessionAuth}\r\n\r\n`])).reply, // 403
      (await dial(h.port, [`CONNECT github.com:443 HTTP/1.1\r\nProxy-Authorization: Basic ${b64(`router:${a.routerCredential}`)}\r\n\r\n`])).reply, // 407
      (await dial(h.port, ["BAD\r\n\r\n"])).reply, // 400
    ];
    // The latch event reaches the parent through the child's stderr: wait for it instead of a fixed sleep (TD P3-4).
    await until(() => chainSpy.noteRouteLatched.mock.calls.length > 0, "the route-latched event");
    const places = [
      readFileSync(`/proc/${h.pid}/cmdline`, "latin1"),
      readFileSync(`/proc/${h.pid}/environ`, "latin1"),
      ...replies,
      JSON.stringify(logged),
    ];
    for (const secret of [a.routerCredential, a.upstreamCredential, routerProxyAuthorizationValue(a.routerCredential), b64(`upstream:${a.upstreamCredential}`)]) {
      for (const p of places) expect(p).not.toContain(secret);
    }
    // The latch event reached the pino log at warn (so it ships; CTO R4) with the session and a closed-set op only, and the
    // chain module was told, with the generation captured when that chain armed this forwarder.
    expect(logged).toContainEqual({ level: "warn", obj: { feature: "egress-forwarder", op: "inject-route-latched", session: "conv-chain" }, msg: "egress-forwarder: chain route event" });
    expect(chainSpy.noteRouteLatched.mock.calls).toEqual([["conv-chain", 7]]);
  }, 15000);

  // CTO fix-round R4 (3): a latch is chain-dead only for the chain that armed this forwarder while it is starting or live. After
  // that chain ended (token-expiry, flag-off, supersede) the 503 is the correct fail-closed answer: an info line, no chain-dead.
  it.each([
    ["live, the arming generation", { generation: 7, state: "live" }, "warn", true],
    ["ended", { generation: 7, state: "ended" }, "info", false],
    ["a later generation", { generation: 8, state: "live" }, "info", false],
    ["no record", undefined, "info", false],
  ] as const)("a latch when the chain is %s", async (_what, status, level, noted) => {
    const h = await spawnEgressForwarder("conv-chain", WS, undefined, { chain: true });
    await armEgressForwarder("conv-chain", arm({ tunnelPath: `127.0.0.1:${await closedPort()}` }));
    chainSpy.status.mockReturnValue(status === undefined ? undefined : { ...status, cause: null, stage: null });
    await dial(h.port, [`CONNECT github.com:443 HTTP/1.1\r\nProxy-Authorization: Basic ${b64(`${WS}:${h.token}`)}\r\n\r\n`]);
    await until(() => logged.some((l) => l.obj.op === "inject-route-latched"), "the route-latched event");
    const lines = logged.filter((l) => l.obj.op === "inject-route-latched");
    expect(lines).toEqual([
      level === "warn"
        ? { level: "warn", obj: { feature: "egress-forwarder", op: "inject-route-latched", session: "conv-chain" }, msg: "egress-forwarder: chain route event" }
        : { level: "info", obj: { feature: "egress-forwarder", op: "inject-route-latched", session: "conv-chain", chain: "ended" }, msg: "egress-forwarder: chain route event" },
    ]);
    expect(chainSpy.noteRouteLatched.mock.calls).toEqual(noted ? [["conv-chain", 7]] : []);
  }, 15000);
});

// CTO fix-round R4 (1, 2, 4): the forwarder's route events are debounced per forwarder entry, per op. A stand-in forwarder (it
// binds, then writes the scripted event lines to stderr) drives the parent's stderr handler with 1,000 lines without 1,000
// connections; the real forwarder's lines are the same constant `egress-forwarder-event <op>` (pinned above).
describe("server/egress-forwarder.ts: route events are debounced per forwarder, per op (CTO fix-round R4)", () => {
  const FAKE = join(COPY_DIR, "fake-forwarder.mjs");
  const EVENTS = join(COPY_DIR, "fake-events.txt");
  writeFileSync(
    FAKE,
    [
      'import { readFileSync, writeSync } from "node:fs";',
      `const events = readFileSync(${JSON.stringify(EVENTS)}, "utf8").split("\\n").filter(Boolean);`,
      'process.stdout.write("egress-forwarder-listening 1\\n");',
      'for (const op of events) writeSync(2, `egress-forwarder-event ${op}\\n`);',
      "setInterval(() => {}, 1 << 30);",
      "",
    ].join("\n"),
  );
  let tokenDir: string;
  beforeEach(() => {
    tokenDir = mkdtempSync(join(tmpdir(), "egress-tokens-"));
    vi.stubEnv("EGRESS_TOKEN_DIR", tokenDir);
    vi.stubEnv("EGRESS_FORWARDER_PATH", FAKE);
    vi.stubEnv("EGRESS_GW_HOST", "127.0.0.1");
    vi.stubEnv("EGRESS_GW_PORT", String(gw.port));
    logged.length = 0;
    chainSpy.status.mockReset().mockReturnValue(undefined);
  });
  afterEach(() => {
    teardownEgressForwarder("conv-a", "session-end");
    teardownEgressForwarder("conv-b", "session-end");
    vi.unstubAllEnvs();
    rmSync(tokenDir, { recursive: true, force: true });
  });
  const routeWarns = (session: string) => logged.filter((l) => l.level === "warn" && l.obj.session === session && l.msg === "egress-forwarder: chain route event");
  const spawnWith = async (session: string, events: string[]) => {
    writeFileSync(EVENTS, `${events.join("\n")}\n`);
    const handle = await spawnEgressForwarder(session, WS, undefined, { chain: true });
    // `arm-refused` is written last: once its first warn is logged, every earlier line was handled.
    await until(() => routeWarns(session).some((l) => l.obj.op === "arm-refused"), `${session}'s events`);
    return handle;
  };
  const suppressedLine = (session: string) => logged.filter((l) => l.obj.op === "route-events-suppressed" && l.obj.session === session);

  it("1,000 sni-inject-host lines on one forwarder: one warn, and teardown logs a count of 999", async () => {
    await spawnWith("conv-a", [...Array.from({ length: 1000 }, () => "sni-inject-host"), "arm-refused"]);
    expect(routeWarns("conv-a").map((l) => l.obj.op)).toEqual(["sni-inject-host", "arm-refused"]);
    expect(suppressedLine("conv-a")).toEqual([]);
    teardownEgressForwarder("conv-a", "session-end");
    expect(suppressedLine("conv-a")).toEqual([
      {
        level: "warn",
        obj: { feature: "egress-forwarder", op: "route-events-suppressed", session: "conv-a", route_events_suppressed: { "sni-inject-host": 999 } },
        msg: "egress-forwarder: chain route events suppressed",
      },
    ]);
  }, 15000);

  it("two different ops: two warns; a second forwarder (another session) gets its own first warn; no count, no line", async () => {
    await spawnWith("conv-a", ["sni-inject-host", "sni-malformed", "arm-refused"]);
    await spawnWith("conv-b", ["sni-inject-host", "arm-refused"]);
    expect(routeWarns("conv-a").map((l) => l.obj.op)).toEqual(["sni-inject-host", "sni-malformed", "arm-refused"]);
    expect(routeWarns("conv-b").map((l) => l.obj.op)).toEqual(["sni-inject-host", "arm-refused"]);
    teardownEgressForwarder("conv-a", "session-end");
    teardownEgressForwarder("conv-b", "session-end");
    expect(logged.filter((l) => l.obj.op === "route-events-suppressed")).toEqual([]);
  }, 15000);

  // Review fr2 OB2-2 / CQ2-F4 / SE2-3: a forwarder that exits on its own (here killed from outside, never through teardown)
  // still writes its suppressed counts, once; a teardown after it finds no entry and writes nothing more.
  it("a forwarder that exits by itself writes the suppressed counts once, and a later teardown does not repeat them", async () => {
    const { pid } = await spawnWith("conv-a", ["sni-inject-host", "sni-inject-host", "sni-inject-host", "arm-refused"]);
    expect(pid).toBeGreaterThan(0);
    expect(suppressedLine("conv-a")).toEqual([]);
    process.kill(pid!, "SIGKILL");
    await until(() => logged.some((l) => l.obj.op === "forwarder-exit" && l.obj.conversationId === "conv-a"), "conv-a's forwarder exit");
    const expected = [
      {
        level: "warn",
        obj: { feature: "egress-forwarder", op: "route-events-suppressed", session: "conv-a", route_events_suppressed: { "sni-inject-host": 2 } },
        msg: "egress-forwarder: chain route events suppressed",
      },
    ];
    expect(suppressedLine("conv-a")).toEqual(expected);
    teardownEgressForwarder("conv-a", "session-end");
    expect(suppressedLine("conv-a")).toEqual(expected);
  }, 15000);
});
