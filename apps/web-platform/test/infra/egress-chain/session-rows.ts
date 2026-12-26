/**
 * Egress chain session rows (PR-3b2 of #11637; plan Phase 10, CTO G11, R14). Test path only; run by
 * `measure.test.sh --suite session` (with `tsx`, from the app root), never by vitest (the file name has no `.test.`).
 *
 * The production chain, end to end, with no stub in it: `spawnEgressForwarder(..., { chain: true })` (the forwarder
 * `infra/egress-forwarder.mjs`), `spawnEgressChain` (server/egress-chain.ts) called DIRECTLY (R14: no B-1 stub exists anywhere;
 * the B-1 seam refuses every session until PR-3c), which spawns the production hook bundle `infra/egress-hook.mjs`, which spawns
 * the pinned injector at the constant `/app/bin/egress-injector`, and `armEgressForwarder` injected as the arm. Only the edges
 * are synthesized:
 *
 *   client (curl / git / gh) --HTTPS_PROXY--> forwarder --inject hosts--> injector tunnel_listen --grpc--> hook
 *                                                 |                           | (credential from the chain's token file)
 *                                                 +--other hosts--+           +--upstream_proxy--> forwarder
 *                                                                 v                                     v
 *                                                        stub gateway (CONNECT proxy, stands in for the egress gateway)
 *                                                          stub mode: -> stub upstream (TLS for the inject hosts and
 *                                                                        other.example.test, `git http-backend` for github.com)
 *                                                          real mode: -> the real host (P-c rows only; GitHub hosts only)
 *
 * The scoped mint is replaced through the chain's own `io.mint` seam (the test override the module already takes): a random
 * decoy for every stub row, and for the P-c rows the workflow's own `GITHUB_TOKEN` (contents: read on this public repository,
 * the minimum scope the workflow has; never printed, never revoked, scrubbed from the results). The channel's dispatcher
 * side is an in-memory approval store built from the production hash (`canonicalizeVendAction` + `computeActionHashWithKey`).
 *
 * Usage: tsx session-rows.ts --work <empty dir> --stub-ca <dir with ca.pem, leaf.pem, leaf.key> [--rows a,b] [--out f] [--summary-out summary.md]
 * Every row prints `SESSION_ROW_START row=<id>` before it runs (a start with no verdict after it names the row that did not finish)
 * and `SESSION_ROW row=<id> verdict=<pass|fail|skipped|error>` after it; exit 0 when no row failed or errored, 1 on a
 * failed row, 2 on a harness error, 64 on usage. Rows that need real GitHub report `skipped` without
 * `EGRESS_MEASURE_GITHUB_TOKEN` (measure.test.sh writes it to a 0600 file and passes `EGRESS_MEASURE_GITHUB_TOKEN_FILE`) unless `EGRESS_MEASURE_REQUIRE_REAL=1` (the workflow sets both), which makes a skip a failure.
 */
import { execFile, spawn } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { closeSync, constants as fsConstants, existsSync, fstatSync, mkdirSync, openSync, readdirSync, readFileSync, readSync, rmSync, statSync, writeFileSync } from "node:fs";
import http2 from "node:http2";
import net from "node:net";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import pino from "pino";

import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { canonicalizeVendAction, computeActionHashWithKey } from "@/server/approval/canonical";
import { BROKER_TOKEN_PERMISSIONS } from "@/server/credential-broker/session-scope";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import logger from "@/server/logger";
import {
  CHAIN_DEAD_TEXT,
  disposeEgressChain,
  EGRESS_CHAIN_ROOT,
  EGRESS_INJECTOR_PATH,
  egressChainStatus,
  INJECTOR_FILES,
  MAX_CONCURRENT_EGRESS_CHAINS,
  spawnEgressChain,
  type EgressChainArm,
  type EgressChainChannelDeps,
} from "@/server/egress-chain";
import type { ChannelLiveApproval } from "@/server/egress-chain/protocol";
import { armEgressForwarder, spawnEgressForwarder, teardownEgressForwarder } from "@/server/egress-forwarder";
import { BROKER_LIVE_TRUST_ENV, buildAgentEnv } from "@/server/agent-env";
import { BROKER_ASKPASS_NAME, brokerCaBundle, prepareBrokerSessionFiles, releaseBrokerSessionCa } from "@/server/broker-session-files";
import { brokerSessionNoProxy } from "@/server/credential-broker/b1-seam";
import { writeAskpassScriptTo } from "@/server/git-auth";
import {
  formatSessionSummaryMarkdown,
  runDTrustBattery,
  runPromptAddendumMatrixBattery,
  runRedirectAndNpmBattery,
  type SandboxChainHandle,
} from "./sdk-sandbox-driver.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const CLIENTS = join(HERE, "clients.sh");
const OTHER_HOST = "other.example.test";
/** The plan-named own repository for the P-c rows (public; the workflow token reads it). */
const OWN_REPO = "jikig-ai/soleur";
/** The real hosts the gateway passes in real mode: the inject hosts and GitHub's release-asset redirect targets. */
const REAL_HOSTS = new Set([...GITHUB_INJECT_HOSTS, "objects.githubusercontent.com", "release-assets.githubusercontent.com"]);

// R16 per-chain budget (CTO 2026-12-11, Phase 10 ruling in decision-challenges.md): the hook's VmHWM plus the injector's VmHWM.
// G5 reopens if a CI run exceeds it: shrink the hook, never raise N to fit (N moves only with the infra values).
const RSS_BUDGET_KB = 256 * 1024;
const BUDGET_DERIVATION = "R16: (PROD_MEMORY_CAP 4096 - PROD_NODE_MAX_OLD_SPACE_MB 3072) MiB / 4 concurrent brokered chains = 256 MiB hook+injector VmHWM sum";

/** A child environment (no NODE_ENV requirement: every child here gets an explicit, minimal one). */
type Env = Record<string, string | undefined>;
type Json = null | boolean | number | string | Json[] | { [k: string]: Json };
interface RowResult {
  verdict: "pass" | "fail" | "skipped" | "error";
  expected?: Json;
  observed?: Json;
  error?: string;
}
interface RunResult {
  rc: number | null;
  stdout: string;
  stderr: string;
  ms: number;
}
interface UpstreamReq {
  host: string;
  method: string;
  url: string;
  auth: string[];
  headerNames: string[];
  bodyBytes: number;
  bodyCarriesStandIn: boolean;
  urlCarriesStandIn: boolean;
}
interface GwConnect {
  target: string;
  sessionCredential: boolean;
  routed: "stub" | "real" | "refused";
}

// ── state ───────────────────────────────────────────────────────────────────────────────────────────────────
const S = {
  work: "",
  stubCa: "",
  gwMode: "stub" as "stub" | "real",
  upstreamPort: 0,
  gwPort: 0,
  upstream: [] as UpstreamReq[],
  gw: [] as GwConnect[],
  secrets: new Set<string>(),
};
const now = () => Number(process.hrtime.bigint() / 1_000_000n);
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const short = (s: unknown, n = 300) => String(s ?? "").replace(/\s+/g, " ").trim().slice(0, n);
const secret = (s: string): string => {
  S.secrets.add(s);
  return s;
};
function resetRecords(): void {
  S.upstream = [];
  S.gw = [];
}

function run(cmd: string, args: readonly string[], opts: { env: Env; timeoutMs?: number; cwd?: string }): Promise<RunResult> {
  return new Promise((resolve) => {
    const t0 = now();
    execFile(cmd, [...args], { env: opts.env as NodeJS.ProcessEnv, cwd: opts.cwd, timeout: opts.timeoutMs ?? 60_000, killSignal: "SIGKILL", maxBuffer: 64 * 1024 * 1024, encoding: "utf8" }, (err, stdout, stderr) => {
      const code = err ? (err as { code?: unknown }).code : 0;
      resolve({ rc: typeof code === "number" ? code : err ? null : 0, stdout, stderr, ms: now() - t0 });
    });
  });
}

// ── /proc ───────────────────────────────────────────────────────────────────────────────────────────────────
function procArgv(pid: number): string[] {
  try {
    return readFileSync(`/proc/${pid}/cmdline`, "latin1").split("\0").filter(Boolean);
  } catch {
    return [];
  }
}
function procEnviron(pid: number): string[] {
  try {
    return readFileSync(`/proc/${pid}/environ`, "latin1").split("\0").filter(Boolean);
  } catch {
    return [];
  }
}
function procStatusKb(pid: number, key: "VmRSS" | "VmHWM"): number {
  try {
    const m = new RegExp(`^${key}:\\s+(\\d+)\\s+kB$`, "m").exec(readFileSync(`/proc/${pid}/status`, "latin1"));
    return m ? Number(m[1]) : 0;
  } catch {
    return 0;
  }
}
function pidsWhere(pred: (argv: string[]) => boolean): number[] {
  const out: number[] = [];
  for (const d of readdirSync("/proc")) {
    if (!/^\d+$/.test(d)) continue;
    const argv = procArgv(Number(d));
    if (argv.length && pred(argv)) out.push(Number(d));
  }
  return out;
}
const alive = (pid: number) => existsSync(`/proc/${pid}`) && !/^State:\s+Z/m.test((() => { try { return readFileSync(`/proc/${pid}/status`, "latin1"); } catch { return "State:\tZ"; } })());
/** True once `pid` has exited (or is a zombie) within `ms`. The chain SIGKILLs its process group when it marks itself dead, and
 *  the kernel finishes that kill asynchronously, so a check made the instant the state flips can still see the process. */
async function goneWithin(pid: number, ms = 3_000): Promise<boolean> {
  const end = now() + ms;
  while (alive(pid)) {
    if (now() >= end) return false;
    await sleep(50);
  }
  return true;
}

/** Every `process.kill` of this file. A chain that did not start has pid 0, which the kernel reads as this harness's whole
 *  process group, so anything but a found pid throws (#14571). */
function signalPid(pid: number, signal: NodeJS.Signals): void {
  if (!(pid > 1)) throw new Error(`session-rows: refusing to signal pid ${pid}`);
  process.kill(pid, signal);
}

// ── TLS stub upstream ───────────────────────────────────────────────────────────────────────────────────────
function startUpstream(gitRoot: string, fixture: string): Promise<http2.Http2SecureServer> {
  const server = http2.createSecureServer(
    { key: readFileSync(join(S.stubCa, "leaf.key")), cert: readFileSync(join(S.stubCa, "leaf.pem")), allowHTTP1: true },
    (req, res) => {
      const chunks: Buffer[] = [];
      req.on("data", (d: Buffer) => chunks.push(d));
      req.on("end", () => {
        const body = Buffer.concat(chunks);
        const host = String(req.headers[":authority"] ?? req.headers.host ?? "").replace(/:443$/, "");
        const auth: string[] = [];
        for (let i = 0; i < req.rawHeaders.length; i += 2) if (req.rawHeaders[i].toLowerCase() === "authorization") auth.push(req.rawHeaders[i + 1]);
        S.upstream.push({
          host,
          method: req.method,
          url: req.url,
          auth,
          headerNames: Object.keys(req.headers).filter((k) => !k.startsWith(":")),
          bodyBytes: body.length,
          bodyCarriesStandIn: [...S.secrets].some((s) => s.startsWith("soleur-stand-in-") && body.includes(s)),
          urlCarriesStandIn: [...S.secrets].some((s) => s.startsWith("soleur-stand-in-") && req.url.includes(s)),
        });
        if (req.url.includes("/b3-force-502/")) {
          res.writeHead(502, { "content-type": "text/plain" });
          res.end("upstream bad gateway");
          return;
        }
        if (req.url.includes("/b3-force-reset/")) {
          if (res.stream) {
            if (!res.stream.closed && !res.stream.destroyed) res.stream.close(http2.constants.NGHTTP2_INTERNAL_ERROR);
          } else req.socket.destroy();
          return;
        }
        if (host === "github.com" && /^\/o\/r(\.git)?\//.test(req.url)) return gitBackend(req, res, body, gitRoot, fixture);
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ full_name: "o/r", name: "r", host }));
      });
    },
  );
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

function gitBackend(req: http2.Http2ServerRequest, res: http2.Http2ServerResponse, body: Buffer, gitRoot: string, fixture: string): void {
  const u = new URL(req.url, "https://github.com");
  const env: Env = {
    PATH: process.env.PATH, PROBE_FIXTURE: fixture, PROBE_GIT_PROJECT_ROOT: gitRoot, REQUEST_METHOD: req.method,
    PATH_INFO: u.pathname.replace(/^\/o\/r(\.git)?\//, "/o/r.git/"), QUERY_STRING: u.search.replace(/^\?/, ""),
    CONTENT_TYPE: String(req.headers["content-type"] ?? ""), CONTENT_LENGTH: String(body.length), REMOTE_USER: "probe", REMOTE_ADDR: "127.0.0.1",
    HTTP_CONTENT_ENCODING: String(req.headers["content-encoding"] ?? ""), HTTP_GIT_PROTOCOL: String(req.headers["git-protocol"] ?? ""),
  };
  const child = spawn("bash", [CLIENTS, "http-backend"], { env: env as NodeJS.ProcessEnv, stdio: ["pipe", "pipe", "ignore"] });
  const out: Buffer[] = [];
  child.stdout.on("data", (d: Buffer) => out.push(d));
  child.on("close", () => {
    const all = Buffer.concat(out);
    const crlf = all.indexOf("\r\n\r\n");
    const sep = crlf !== -1 ? crlf : all.indexOf("\n\n");
    if (sep === -1) {
      res.writeHead(500);
      res.end();
      return;
    }
    let status = 200;
    const headers: Record<string, string> = {};
    for (const line of all.subarray(0, sep).toString("latin1").split(/\r?\n/)) {
      const c = line.indexOf(":");
      if (c <= 0) continue;
      const k = line.slice(0, c).trim();
      const v = line.slice(c + 1).trim();
      if (k.toLowerCase() === "status") status = Number.parseInt(v, 10);
      else headers[k] = v;
    }
    res.writeHead(status, headers);
    res.end(all.subarray(sep + (crlf !== -1 ? 4 : 2)));
  });
  child.stdin.end(body);
}

// ── stub gateway (stands in for the egress gateway: a CONNECT proxy) ────────────────────────────────────────
function readHead(sock: net.Socket): Promise<{ head: string; rest: Buffer }> {
  return new Promise((resolve, reject) => {
    let acc = Buffer.alloc(0);
    const onData = (d: Buffer) => {
      acc = Buffer.concat([acc, d]);
      const i = acc.indexOf("\r\n\r\n");
      if (i !== -1) {
        sock.off("data", onData);
        sock.pause();
        resolve({ head: acc.subarray(0, i).toString("latin1"), rest: acc.subarray(i + 4) });
      } else if (acc.length > 65536) reject(new Error("head too large"));
    };
    sock.on("data", onData);
    sock.once("error", reject);
    sock.once("end", () => reject(new Error("closed before head")));
  });
}
const forwarderCredentials = new Set<string>();
function startGateway(): Promise<net.Server> {
  const server = net.createServer(async (sock) => {
    sock.on("error", () => {});
    let h: { head: string; rest: Buffer };
    try {
      h = await readHead(sock);
    } catch {
      sock.destroy();
      return;
    }
    const lines = h.head.split("\r\n");
    const [method, target] = lines[0].split(" ");
    const pa = lines.filter((l) => /^proxy-authorization:/i.test(l));
    const m = pa.length === 1 ? /^proxy-authorization:\s*basic\s+(\S+)$/i.exec(pa[0]) : null;
    const presented = m ? Buffer.from(m[1], "base64").toString("latin1") : "";
    const rec: GwConnect = { target: target ?? "", sessionCredential: forwarderCredentials.has(presented), routed: "refused" };
    S.gw.push(rec);
    const hp = /^([a-z0-9.-]+):(\d+)$/i.exec(target ?? "");
    if (method !== "CONNECT" || !hp || !rec.sessionCredential) {
      sock.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n");
      return;
    }
    const host = hp[1].toLowerCase();
    let up: net.Socket;
    if (S.gwMode === "real") {
      if (!REAL_HOSTS.has(host) || hp[2] !== "443") {
        sock.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n");
        return;
      }
      rec.routed = "real";
      up = net.connect(443, host);
    } else {
      rec.routed = "stub";
      up = net.connect(S.upstreamPort, "127.0.0.1");
    }
    up.once("connect", () => {
      sock.write("HTTP/1.1 200 Connection Established\r\n\r\n");
      if (h.rest.length) up.write(h.rest);
      sock.pipe(up);
      up.pipe(sock);
      sock.resume();
    });
    up.on("error", () => sock.destroy());
    sock.on("close", () => up.destroy());
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

/** One raw CONNECT; resolves the reply's status, Content-Type and body (best effort, 3 s after the head). */
function rawConnect(port: number, head: string): Promise<{ status: number; contentType: string; body: string }> {
  return new Promise((resolve) => {
    const s = net.connect(port, "127.0.0.1", () => s.write(head));
    let acc = Buffer.alloc(0);
    const finish = () => {
      s.destroy();
      const t = acc.toString("utf8");
      const i = t.indexOf("\r\n\r\n");
      const status = Number(/^HTTP\/1\.[01] (\d{3})/.exec(t)?.[1] ?? 0);
      const ct = /\r\ncontent-type:\s*([^\r]*)/i.exec(i === -1 ? t : t.slice(0, i))?.[1] ?? "";
      resolve({ status, contentType: ct, body: i === -1 ? "" : t.slice(i + 4) });
    };
    const timer = setTimeout(finish, 8_000);
    s.on("data", (d: Buffer) => {
      acc = Buffer.concat([acc, d]);
      const t = acc.toString("latin1");
      if (/^HTTP\/1\.[01] 200/.test(t) && t.includes("\r\n\r\n")) {
        clearTimeout(timer);
        finish();
      }
    });
    s.on("end", () => {
      clearTimeout(timer);
      finish();
    });
    s.on("error", () => {
      clearTimeout(timer);
      finish();
    });
  });
}

// ── a chain ─────────────────────────────────────────────────────────────────────────────────────────────────
interface Store {
  /** Channel flag reads: the gate reads the flag once per request the hook decides, so this counts hook decisions. */
  flagReads: number;
  flagOn: boolean;
  webOn: boolean;
  hangFlag: boolean;
  autoApprove: boolean;
  rows: Map<string, ChannelLiveApproval>;
  creates: { kind: string; host: string; bodyBytes: number | null; created: boolean }[];
  consumed: string[];
  vended: Record<string, string | undefined>[];
  refused: Record<string, string | undefined>[];
}
interface Chain {
  conversationId: string;
  workspaceId: string;
  standIn: string;
  decoy: string;
  forwarder: { port: number; token: string; pid: number };
  arm: EgressChainArm | null;
  ok: boolean;
  stage: string | null;
  spawnMs: number;
  dir: string;
  /** The production CA bundle (`prepareBrokerSessionFiles`: system roots + the session CA), the session's trust file. */
  caBundle: string;
  /** The session MITM CA PEM minted by spawnEgressChain (for real-SDK sandbox batteries). */
  caCertPem: string;
  askpassPath: string;
  requesterUserId: string;
  hookPid: number;
  injectorPid: number;
  store: Store;
  home: string;
}

async function startChain(label: string, o: { repositories: string[]; tokenRepositoryNames: string[]; token?: string }): Promise<Chain> {
  const conversationId = randomUUID();
  const workspaceId = randomUUID();
  const requesterUserId = randomUUID();
  const sessionId = randomUUID();
  const subkey = randomBytes(32);
  const standIn = secret(`soleur-stand-in-${randomBytes(16).toString("hex")}`);
  const decoy = o.token ?? secret(`measuredecoy_${randomBytes(18).toString("hex")}`);
  const store: Store = { flagReads: 0, flagOn: true, webOn: true, hangFlag: false, autoApprove: false, rows: new Map(), creates: [], consumed: [], vended: [], refused: [] };
  const channel: EgressChainChannelDeps = {
    readFlag: async () => {
      store.flagReads += 1;
      if (store.hangFlag) await new Promise(() => {});
      return store.flagOn ? { on: true } : { on: false, subreason: "off" };
    },
    readWebAccess: async () => store.webOn,
    listLive: async () => [...store.rows.values()],
    consume: async (approvalId, hash) => {
      const row = store.rows.get(approvalId);
      if (!row || row.approval.action_sha256 !== hash || row.approval.status !== "approved") return { consumed: false, reason: "not-approved" };
      row.approval.status = "consumed";
      store.consumed.push(approvalId);
      return { consumed: true };
    },
    createVend: async (r) => {
      const action = canonicalizeVendAction(r.kind, r.host, r.fields);
      const hash = computeActionHashWithKey({ toolName: CREDENTIAL_VEND_TOOL, workspaceId, conversationId, action }, subkey);
      const live = [...store.rows.values()].find((x) => x.approval.action_sha256 === hash && (x.approval.status === "pending" || x.approval.status === "approved"));
      store.creates.push({ kind: r.kind, host: r.host, bodyBytes: r.bodyBytes ?? null, created: !live });
      const row: ChannelLiveApproval = live ?? {
        approval: { id: randomUUID(), workspace_id: workspaceId, conversation_id: conversationId, requested_by_user_id: requesterUserId, tool_name: CREDENTIAL_VEND_TOOL, action_sha256: hash, status: "pending" },
        requestCount: 1,
      };
      store.rows.set(row.approval.id, row);
      if (store.autoApprove) row.approval.status = "approved";
      return { ok: true, approvalId: row.approval.id, created: !live, notify: !live, expiresAt: new Date(Date.now() + 3_600_000).toISOString(), requestCount: row.requestCount, afterUsedApproval: false, status: "pending" };
    },
    audit: { vended: (f) => void store.vended.push({ ...f }), refused: (f) => void store.refused.push({ ...f }) },
  };

  const forwarder = await spawnEgressForwarder(conversationId, workspaceId, undefined, { chain: true });
  secret(forwarder.token);
  forwarderCredentials.add(`${workspaceId}:${forwarder.token}`);
  let arm: EgressChainArm | null = null;
  const t0 = now();
  const outcome = await spawnEgressChain(
    {
      conversationId,
      installationId: 1,
      repositories: o.repositories,
      tokenRepositoryNames: o.tokenRepositoryNames,
      permissions: BROKER_TOKEN_PERMISSIONS,
      session: { binding: { sessionId, workspaceId, conversationId, requesterUserId }, repositories: o.repositories, credentialStandIn: standIn },
      subkey,
      forwarderPort: forwarder.port,
      // The production arm, wrapped only to keep the arm's fields for the CLO L20 rows (they dial tunnel_listen directly).
      armForwarder: async (conv, a) => {
        arm = a;
        secret(a.routerCredential);
        secret(a.upstreamCredential);
        await armEgressForwarder(conv, a);
      },
      channel,
    },
    {
      // Checked against the real mint's type: keep it uncast, so a signature this stub no longer fits fails the type check first (#14571).
      mint: async (_kind, _installationId, opts) => ({
        token: decoy,
        expiresAt: Date.now() + 3_600_000,
        repositorySelection: "selected" as const,
        repositories: opts.allowlist.map((fullName, i) => ({ id: i + 1, fullName })),
        permissions: opts.permissions,
      }),
      revoke: async () => {},
    },
  );
  const spawnMs = now() - t0;
  const dir = outcome.ok ? dirname(outcome.caCertPath) : "";
  const home = join(S.work, `home-${label}`);
  mkdirSync(join(home, "gh"), { recursive: true, mode: 0o700 });
  mkdirSync(join(home, "gitfx"), { recursive: true, mode: 0o700 });
  // Review B1: the client's trust file is the one production writes (system roots + the session CA, through the dispatcher's
  // own writer), with `home` standing in for the workspace (no `.git`, so the workspace root). A chain that did not start
  // gets the system roots alone (its rows never reach an inject host through the injector).
  let caBundle: string;
  let askpassPath: string;
  if (outcome.ok) {
    const files = prepareBrokerSessionFiles({ userId: requesterUserId, conversationId, workspaceId, workspacePath: home, caCertPem: outcome.caCertPem });
    if (!files) throw new Error("session-rows: the production session files could not be written");
    caBundle = files.caBundlePath;
    askpassPath = files.askpassPath;
  } else {
    caBundle = join(home, "ca-bundle.pem");
    writeFileSync(caBundle, brokerCaBundle("").trimEnd() + "\n");
    askpassPath = writeAskpassScriptTo(home, BROKER_ASKPASS_NAME);
  }
  const hookPid = dir ? (pidsWhere((a) => a.includes("--chain-dir") && a.includes(dir))[0] ?? 0) : 0;
  const injectorPid = dir ? (pidsWhere((a) => a[0] === EGRESS_INJECTOR_PATH && a.some((x) => x.startsWith(dir)))[0] ?? 0) : 0;
  if (outcome.ok && !(hookPid && injectorPid)) {
    // With no pid the rows would read "gone", "no decoy" and "0 kB" from a process nobody looked at.
    teardownEgressForwarder(conversationId, "session-end");
    releaseBrokerSessionCa(requesterUserId, conversationId);
    throw new Error(`session-rows: the chain is live but its processes were not found (hook ${hookPid}, injector ${injectorPid})`);
  }
  return {
    conversationId, workspaceId, standIn, decoy, forwarder: { port: forwarder.port, token: forwarder.token, pid: forwarder.pid }, arm,
    ok: outcome.ok, stage: outcome.ok ? null : outcome.stage, spawnMs, dir, caBundle, caCertPem: outcome.ok ? outcome.caCertPem : "", askpassPath, requesterUserId, hookPid, injectorPid, store, home,
  };
}

function endChain(c: Chain): void {
  teardownEgressForwarder(c.conversationId, "session-end");
  releaseBrokerSessionCa(c.requesterUserId, c.conversationId);
}

const proxyUrl = (c: Chain) => `http://${c.workspaceId}:${c.forwarder.token}@127.0.0.1:${c.forwarder.port}`;

async function curl(c: Chain, url: string, extra: string[] = [], timeoutS = 20): Promise<{ status: number; connect: number; rc: number | null; ms: number; body: string }> {
  const out = join(c.home, `curl-${randomBytes(4).toString("hex")}.out`);
  const r = await run("curl", ["-sS", "-o", out, "-w", "%{http_code} %{http_connect}", "--proxy", proxyUrl(c), "--cacert", c.caBundle, "-m", String(timeoutS), ...extra, url], {
    env: { PATH: process.env.PATH },
    timeoutMs: (timeoutS + 10) * 1000,
  });
  const [code, connect] = r.stdout.trim().split(" ").map((x) => Number.parseInt(x, 10) || 0);
  const body = existsSync(out) ? readFileSync(out, "utf8").slice(0, 2000) : "";
  return { status: code || connect, connect, rc: r.rc, ms: r.ms, body };
}

/**
 * Review B1 (design-arch P2-1, test-design P3-1; reworded by review R-A, Q-N10): the gh and git rows take the trust keys
 * (`BROKER_LIVE_TRUST_ENV`) and `GH_TOKEN` from the PRODUCTION env builder (`buildAgentEnv`'s brokerLive row, fed what the
 * dispatcher feeds it), never written by hand, so those keys are what the CLI process receives in production. What the rows
 * do NOT measure:
 *   - the rows run outside the SDK sandbox. The proxy and NO_PROXY values taken here are the CLI process's; a sandboxed
 *     command gets the SDK sandbox's own proxy values (ADR-278). In-sandbox delivery is the CPO P6 / #13946 measurement item;
 *   - git's identity keys come from clients.sh's fixture (it sweeps every GIT_* variable), not from production;
 *   - the curl rows take none of these keys.
 * The remaining keys are harness-only, each for a stated reason:
 *   - PATH, HOME, GH_CONFIG_DIR, the GH_* quiet switches, NO_COLOR, LANG, LC_ALL: a hermetic client process;
 *   - PROBE_FIXTURE: clients.sh's git fixture ceiling (it sweeps every GIT_* variable);
 *   - PROBE_CA: production's GIT_SSL_CAINFO, re-exported by clients.sh AFTER that sweep (asserted equal below);
 *   - PROBE_PROXY_BASIC=1 (GIT_HTTP_PROXY_AUTHMETHOD=basic): the rows' git dials the forwarder directly, and the forwarder
 *     closes after its 407. Whether a sandboxed git in production needs a proxy-auth method (it reaches the forwarder through
 *     the SDK's sandbox proxy) is UNMEASURED; production sets nothing here today, and the #13946 in-sandbox row decides it
 *     (review B1: set `GIT_HTTP_PROXY_AUTHMETHOD` if production needs it).
 */
const PRODUCTION_CLIENT_KEYS = [...BROKER_LIVE_TRUST_ENV, "GH_TOKEN", "HTTPS_PROXY", "https_proxy", "NO_PROXY", "no_proxy"] as const;
function productionEnv(c: Chain): Record<string, string> {
  return buildAgentEnv({ scheme: "api_key", value: "measure-unused" }, undefined, {
    egressProxy: { workspaceId: c.workspaceId, token: c.forwarder.token, port: c.forwarder.port },
    gitAskpassScriptPath: c.askpassPath,
    brokerLive: { brokerPlaceholder: c.standIn, caBundlePath: c.caBundle, noProxy: brokerSessionNoProxy() },
  });
}
function clientEnv(c: Chain): Env {
  const prod = productionEnv(c);
  const picked: Env = Object.fromEntries(PRODUCTION_CLIENT_KEYS.map((k) => [k, prod[k]]));
  if (PRODUCTION_CLIENT_KEYS.some((k) => typeof prod[k] !== "string") || prod.HTTPS_PROXY !== proxyUrl(c) || prod.SSL_CERT_FILE !== c.caBundle) {
    throw new Error("session-rows: the production env does not carry the trust/proxy keys the rows measure");
  }
  return {
    ...picked,
    PATH: process.env.PATH, HOME: c.home, PROBE_FIXTURE: join(c.home, "gitfx"), PROBE_CA: prod.GIT_SSL_CAINFO, PROBE_PROXY_BASIC: "1",
    GH_CONFIG_DIR: join(c.home, "gh"), GH_NO_UPDATE_NOTIFIER: "1", GH_PROMPT_DISABLED: "1", GH_SPINNER_DISABLED: "1", NO_COLOR: "1", LANG: "C", LC_ALL: "C",
  };
}
const clients = (c: Chain, args: string[], timeoutMs = 90_000) => run("bash", [CLIENTS, ...args], { env: clientEnv(c), timeoutMs });

const credentialed = (c: Chain, r: UpstreamReq) => r.auth.some((a) => a.includes(c.decoy) || a.includes(Buffer.from(`x-access-token:${c.decoy}`).toString("base64")));
const audits = (c: Chain) => ({
  vended: c.store.vended.map((f) => `${f.method} ${f.host} ${f.class ?? ""}`.trim()),
  refused: c.store.refused.map((f) => `${f.method} ${f.host} ${f.reason}/${f.subreason ?? ""}`),
});
function resetStore(c: Chain): void {
  c.store.flagReads = 0;
  c.store.vended = [];
  c.store.refused = [];
  c.store.creates = [];
}
const verdict = (ok: boolean): "pass" | "fail" => (ok ? "pass" : "fail");

// ── rows ────────────────────────────────────────────────────────────────────────────────────────────────────
type Ctx = { main: Chain; gitRoot: string };
const ROWS: Record<string, (ctx: Ctx) => Promise<RowResult>> = {};

/** The chain spawns live through the production path (R14: spawn called directly) and every process is where it should be. */
ROWS["chain-live"] = async ({ main: c }) => {
  const st = egressChainStatus(c.conversationId);
  const hookArgv = procArgv(c.hookPid);
  const observed = {
    ok: c.ok, stage: c.stage, state: st?.state ?? null, spawnMs: c.spawnMs,
    hookArgv: hookArgv.map((a, i) => (i === 0 ? "<node>" : a.startsWith(c.dir) ? "<chain-dir>" : a)),
    injectorArgv: procArgv(c.injectorPid).map((a) => (a.startsWith(c.dir) ? "<chain-dir file>" : a)),
    injectorInHookGroup: c.injectorPid > 0 && readFileSync(`/proc/${c.injectorPid}/stat`, "latin1").split(") ")[1]?.split(" ")[2] === String(c.hookPid),
    chainDirMode: c.dir ? (statSync(c.dir).mode & 0o777).toString(8) : null,
    chainRootUnderDevShm: c.dir.startsWith(`${EGRESS_CHAIN_ROOT}/`),
  };
  const ok = c.ok && st?.state === "live" && hookArgv[1] === "--max-old-space-size=128" && observed.injectorInHookGroup && observed.chainDirMode === "700" && observed.chainRootUnderDevShm;
  return { verdict: verdict(ok), expected: { ok: true, state: "live", hookHeap: "--max-old-space-size=128", injectorInHookGroup: true, chainDirMode: "700" }, observed };
};

/** CTO R2 (D2, Gate B-3): the hook is spawned through `prlimit --core=0`, and the injector inherits the limit from it, so
 *  RLIMIT_CORE is 0 for both (they hold decrypted request bodies or the scoped token). Soft and hard are both 0. That stops a
 *  core file only when the host `core_pattern` is not a pipe; a piped handler gets the image regardless and must honour the
 *  limit itself (host `core_pattern` read-back, #13946). This row measures the limit, not the host's handler. */
ROWS["core-dump-limits"] = async ({ main: c }) => {
  const coreLimit = (pid: number): string | null => {
    try {
      const line = readFileSync(`/proc/${pid}/limits`, "latin1").split("\n").find((l) => l.startsWith("Max core file size"));
      return line ? line.replace(/\s+/g, " ").trim() : null;
    } catch {
      return null;
    }
  };
  const observed = { hook: c.hookPid > 0 ? coreLimit(c.hookPid) : null, injector: c.injectorPid > 0 ? coreLimit(c.injectorPid) : null };
  const zero = (l: string | null) => l !== null && l.startsWith("Max core file size 0 0");
  return { verdict: verdict(zero(observed.hook) && zero(observed.injector)), expected: { hook: "Max core file size 0 0", injector: "Max core file size 0 0" }, observed };
};

/**
 * Gate B-3 item 13(a) (PR-3c #11637, CTO T6, CLO L-3c-5, Guard 5):
 * Taps the production `server/logger.ts` stream at `debug` level while driving real egress-injector traffic carrying unique
 * path/query sentinels across an allowlisted read, a refused off-allowlist request, and stub upstream errors (502 and
 * socket reset) through `pipeScrubbedLines`. Asserts non-vacuously >= 1 `child-line` captured, closed B-4 keys only on
 * every `child-line`, and zero sentinel/token/stand-in leakage at any log level.
 */
const ALLOWED_CHILD_LINE_KEYS = new Set([
  "level",
  "time",
  "pid",
  "hostname",
  "context",
  "msg",
  "feature",
  "op",
  "session",
  "generation",
  "stream",
  "child_level",
  "host",
  "status",
  "method",
]);
ROWS["b3-real-output-scrub"] = async ({ main: c }) => {
  const pathSentinel = `B3REALPATH${randomBytes(8).toString("hex")}`;
  const querySentinel = `B3REALQUERY${randomBytes(8).toString("hex")}`;
  const prevLevel = logger.level;
  const stream = (logger as unknown as Record<symbol, { write?: (chunk: string) => unknown }>)[pino.symbols.streamSym];
  if (!stream || typeof stream.write !== "function") {
    return { verdict: "error", error: "server/logger.ts pino stream is unavailable for tapping" };
  }
  const origWrite = stream.write.bind(stream);
  const rawLines: string[] = [];
  logger.level = "debug";
  stream.write = (chunk: string) => {
    for (const line of String(chunk).split("\n")) {
      if (line.trim()) rawLines.push(line);
    }
    return origWrite(chunk);
  };
  let allowlistedStatus = 0;
  let refusedStatus = 0;
  let err502Status = 0;
  let errResetStatus = 0;
  try {
    resetRecords();
    resetStore(c);
    const allowlisted = await curl(c, `https://api.github.com/repos/o/r/contents/${pathSentinel}?q=${querySentinel}`, ["-H", `Authorization: token ${c.standIn}`]);
    allowlistedStatus = allowlisted.status;
    const refused = await curl(c, `https://api.github.com/repos/someone-else/${pathSentinel}?q=${querySentinel}`, ["-H", `Authorization: token ${c.standIn}`]);
    refusedStatus = refused.status;
    const err502 = await curl(c, `https://api.github.com/repos/o/r/b3-force-502/${pathSentinel}?q=${querySentinel}`, ["-H", `Authorization: token ${c.standIn}`]);
    err502Status = err502.status;
    const errReset = await curl(c, `https://api.github.com/repos/o/r/b3-force-reset/${pathSentinel}?q=${querySentinel}`, ["-H", `Authorization: token ${c.standIn}`], 10);
    errResetStatus = errReset.status;
    // Allow piped child stdout/stderr lines to flush through pipeScrubbedLines into pino.
    await sleep(300);
  } finally {
    stream.write = origWrite;
    logger.level = prevLevel;
  }

  const parsed: Record<string, unknown>[] = [];
  for (const line of rawLines) {
    try {
      const obj = JSON.parse(line);
      if (obj && typeof obj === "object" && !Array.isArray(obj)) parsed.push(obj as Record<string, unknown>);
    } catch {
      // Non-JSON line (still scanned for sentinels below).
    }
  }
  const childLines = parsed.filter((o) => o.op === "child-line");
  const badKeys = childLines.flatMap((o) => Object.keys(o).filter((k) => !ALLOWED_CHILD_LINE_KEYS.has(k)));
  const badHosts = childLines
    .map((o) => o.host)
    .filter((h) => h !== undefined && h !== "other" && !(GITHUB_INJECT_HOSTS as readonly string[]).includes(String(h)));
  const needles = [pathSentinel, querySentinel, c.decoy, c.standIn].map((n) => n.toLowerCase());
  const leakedCount = rawLines.filter((l) => {
    const lower = l.toLowerCase();
    return needles.some((n) => lower.includes(n));
  }).length;

  const observed = {
    allowlistedStatus,
    refusedStatus,
    err502Status,
    errResetStatus,
    capturedTotalLines: rawLines.length,
    childLineCount: childLines.length,
    badKeys: [...new Set(badKeys)],
    badHosts: badHosts.map(String),
    leakedCount,
  };
  const ok =
    allowlistedStatus === 200 &&
    refusedStatus !== 200 &&
    err502Status === 502 &&
    errResetStatus !== 200 &&
    childLines.length >= 1 &&
    badKeys.length === 0 &&
    badHosts.length === 0 &&
    leakedCount === 0;
  return {
    verdict: verdict(ok),
    expected: { allowlistedStatus: 200, refusedStatus: "not 200", err502Status: 502, errResetStatus: "not 200", childLineCount: ">= 1", badKeys: [], badHosts: [], leakedCount: 0 },
    observed,
  };
};

/** AC-B11, AC-L3, Q6, ADR-325 item 4: what each process holds in its env and argv. */
ROWS["process-env-argv"] = async ({ main: c }) => {
  const markers = [process.env.SENTRY_USERID_PEPPER ?? "", process.env.SUPABASE_SERVICE_ROLE_KEY ?? ""].filter(Boolean);
  const holds = (pid: number, s: string) => [...procEnviron(pid), ...procArgv(pid)].some((x) => x.includes(s));
  const credentials = [c.decoy, c.arm?.routerCredential ?? "", c.arm?.upstreamCredential ?? ""].filter(Boolean);
  const observed = {
    markersSet: markers.length,
    hookEnvKeys: procEnviron(c.hookPid).map((e) => e.split("=")[0]),
    injectorEnvKeys: procEnviron(c.injectorPid).map((e) => e.split("=")[0]),
    forwarderEnvKeys: procEnviron(c.forwarder.pid).map((e) => e.split("=")[0]).sort(),
    hookHoldsPepperOrSupabaseKey: markers.some((m) => holds(c.hookPid, m)),
    hookHoldsACredential: credentials.some((s) => holds(c.hookPid, s)),
    injectorHoldsACredential: credentials.some((s) => holds(c.injectorPid, s)),
    forwarderHoldsAChainCredential: credentials.some((s) => holds(c.forwarder.pid, s)),
  };
  const ok =
    markers.length === 2 &&
    JSON.stringify(observed.hookEnvKeys) === '["PATH"]' &&
    JSON.stringify(observed.injectorEnvKeys) === '["PATH"]' &&
    !observed.hookHoldsPepperOrSupabaseKey &&
    !observed.hookHoldsACredential &&
    !observed.injectorHoldsACredential &&
    !observed.forwarderHoldsAChainCredential;
  return { verdict: verdict(ok), expected: { hookEnvKeys: ["PATH"], injectorEnvKeys: ["PATH"], hookHoldsPepperOrSupabaseKey: false, anyProcessHoldsAChainCredential: false }, observed };
};

/** AC-B3 positive control, C15, `modified_request` echo, the recorded request (audit) and the no-secrets-stage forwarder leg. */
ROWS["read-vends-c15"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const standInRead = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`, "-H", "X-Probe-Echo: kept"]);
  const standInUp = S.upstream.slice();
  resetRecords();
  const agentAuth = secret(`agent-supplied-${randomBytes(12).toString("hex")}`);
  const agentRead = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${agentAuth}`]);
  const agentUp = S.upstream.slice();
  resetRecords();
  const git = await clients(c, ["git-ls-remote", "https://github.com/o/r.git"]);
  const gitUp = S.upstream.slice();
  const shape = (rs: UpstreamReq[]) => rs.map((r) => ({ host: r.host, method: r.method, url: r.url, authorizationCount: r.auth.length, credentialed: credentialed(c, r), echoKept: r.headerNames.includes("x-probe-echo") }));
  const observed = {
    standIn: { status: standInRead.status, upstream: shape(standInUp) },
    agentAuthorization: { status: agentRead.status, upstream: shape(agentUp), agentValueArrived: agentUp.some((r) => r.auth.some((a) => a.includes(agentAuth))) },
    gitLsRemote: { rc: git.rc, upstream: shape(gitUp), stderr: short(git.stderr, 200) },
    audit: audits(c),
  };
  const oneDecoy = (rs: UpstreamReq[]) => rs.length > 0 && rs.every((r) => r.auth.length === 1 && credentialed(c, r));
  const ok =
    standInRead.status === 200 && oneDecoy(standInUp) && standInUp.every((r) => r.headerNames.includes("x-probe-echo")) &&
    !observed.agentAuthorization.agentValueArrived && agentUp.every((r) => r.auth.length === 1 && credentialed(c, r)) &&
    git.rc === 0 && oneDecoy(gitUp);
  return { verdict: verdict(ok), expected: { standIn: "200, exactly one Authorization upstream (the decoy), X-Probe-Echo kept", agentAuthorization: "the agent value never arrives; any upstream request carries exactly one Authorization, the decoy (C15)", gitLsRemote: "rc 0, credentialed" }, observed };
};

/** F95: the stand-in anywhere but the one Authorization header never reaches upstream, substituted or not. */
ROWS["f95-stand-in-position"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const query = await curl(c, `https://api.github.com/repos/o/r?ref=${c.standIn}`, ["-H", `Authorization: token ${c.standIn}`]);
  const body = await curl(c, "https://api.github.com/repos/o/r/issues", ["-X", "POST", "-H", `Authorization: token ${c.standIn}`, "-H", "Content-Type: application/json", "--data", JSON.stringify({ title: c.standIn })]);
  const observed = {
    queryStatus: query.status, bodyStatus: body.status, upstreamRequests: S.upstream.length,
    upstreamCarriesStandIn: S.upstream.some((r) => r.urlCarriesStandIn || r.bodyCarriesStandIn),
    upstreamCarriesDecoyInUrl: S.upstream.some((r) => r.url.includes(c.decoy)),
    audit: audits(c),
  };
  const ok = S.upstream.length === 0 && query.status !== 200 && body.status !== 200;
  return { verdict: verdict(ok), expected: { upstreamRequests: 0, refused: "both (invalid-action/placeholder-position, F95)" }, observed };
};

/** A read of a repository off the session's allowlist is refused; nothing upstream. */
ROWS["off-allowlist-refused"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const r = await curl(c, "https://api.github.com/repos/someone-else/x", ["-H", `Authorization: token ${c.standIn}`]);
  const observed = { status: r.status, upstreamRequests: S.upstream.length, audit: audits(c) };
  return { verdict: verdict(S.upstream.length === 0 && r.status !== 200), expected: { upstreamRequests: 0, status: "not 200" }, observed };
};

/** AC-B23 / G8 (CTO Q5): `Host: github.com` inside an api.github.com tunnel: the injector's 400, no request reaches the core. */
ROWS["g8-host-mismatch"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", "Host: github.com", "-H", `Authorization: token ${c.standIn}`, "--http1.1"]);
  const r2 = await curl(c, "https://api.github.com/repos/o/r", ["-H", "Host: github.com", "-H", `Authorization: token ${c.standIn}`, "--http2"]);
  const observed = { http11Status: r.status, http2Status: r2.status, upstreamRequests: S.upstream.length, coreDecisions: c.store.vended.length + c.store.refused.length, audit: audits(c) };
  const ok = r.status === 400 && S.upstream.length === 0 && observed.coreDecisions === 0;
  return { verdict: verdict(ok), expected: { http11Status: 400, upstreamRequests: 0, coreDecisions: 0 }, observed };
};

/** CTO Q2: a vended request whose only header is a stripped one is refused (an empty map would keep the original). */
ROWS["empty-header-map"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const only = await curl(c, "https://api.github.com/repos/o/r", ["-H", "User-Agent:", "-H", "Accept:", "-H", "Idempotency-Key: probe-key"]);
  const onlyUp = S.upstream.slice();
  resetRecords();
  const control = await curl(c, "https://api.github.com/repos/o/r", ["-H", "Idempotency-Key: probe-key", "-H", "X-Probe-Echo: kept"]);
  const controlUp = S.upstream.slice();
  const observed = {
    onlyStrippedHeader: { status: only.status, upstreamRequests: onlyUp.length, credentialed: onlyUp.filter((r) => credentialed(c, r)).length },
    control: { status: control.status, upstream: controlUp.map((r) => ({ credentialed: credentialed(c, r), idempotencyKeyArrived: r.headerNames.includes("idempotency-key"), echoKept: r.headerNames.includes("x-probe-echo") })) },
  };
  const ok = onlyUp.length === 0 && only.status !== 200 && control.status === 200 && controlUp.length === 1 && credentialed(c, controlUp[0]) && !controlUp[0].headerNames.includes("idempotency-key");
  return { verdict: verdict(ok), expected: { onlyStrippedHeader: "refused, 0 upstream", control: "200, credentialed, Idempotency-Key stripped, other headers kept" }, observed };
};

/** G7: the `type: file` token is read once per injector process; a rewrite is not used (the chain never refreshes it). */
ROWS["type-file-reread"] = async ({ main: c }) => {
  resetRecords();
  const tokenFile = join(c.dir, INJECTOR_FILES.token);
  const second = secret(`measuredecoy2_${randomBytes(18).toString("hex")}`);
  writeFileSync(`${tokenFile}.new`, second, { mode: 0o600 });
  await run("mv", ["-f", `${tokenFile}.new`, tokenFile], { env: { PATH: process.env.PATH } });
  const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
  // Put the original value back so later rows see the same file.
  writeFileSync(`${tokenFile}.new`, c.decoy, { mode: 0o600 });
  await run("mv", ["-f", `${tokenFile}.new`, tokenFile], { env: { PATH: process.env.PATH } });
  const observed = { status: r.status, carriedFirstValue: S.upstream.some((u) => credentialed(c, u)), carriedRewrittenValue: S.upstream.some((u) => u.auth.some((a) => a.includes(second))) };
  return { verdict: verdict(r.status === 200 && observed.carriedFirstValue && !observed.carriedRewrittenValue), expected: { carriedFirstValue: true, carriedRewrittenValue: false }, observed };
};

/** AC-B11 (a): a push over 1 MiB (git's `0000` probe first) needs one approval; after it, the push vends. AC-L7 shapes. */
ROWS["push-approval"] = async ({ main: c, gitRoot }) => {
  void gitRoot;
  resetRecords();
  resetStore(c);
  const clone = join(c.home, "clone-push");
  const cl = await clients(c, ["git-clone", "https://github.com/o/r.git", clone]);
  resetRecords();
  const first = await clients(c, ["git-push-bytes", clone, String(2 * 1024 * 1024)]);
  const firstUp = S.upstream.filter((r) => r.url.endsWith("/git-receive-pack"));
  const firstCreates = c.store.creates.slice();
  const firstAudit = audits(c);
  for (const row of c.store.rows.values()) if (row.approval.status === "pending") row.approval.status = "approved";
  resetRecords();
  resetStore(c);
  const retry = await clients(c, ["git-push-again", clone]);
  const retryUp = S.upstream.filter((r) => r.url.endsWith("/git-receive-pack"));
  const observed = {
    cloneRc: cl.rc,
    first: { rc: first.rc, receivePackPosts: firstUp.map((r) => ({ bodyBytes: r.bodyBytes, credentialed: credentialed(c, r) })), creates: firstCreates, audit: firstAudit, stderr: short(first.stderr, 400) },
    retry: { rc: retry.rc, receivePackPosts: retryUp.map((r) => ({ bodyBytes: r.bodyBytes, credentialed: credentialed(c, r) })), consumed: c.store.consumed.length, audit: audits(c), stderr: short(retry.stderr, 300) },
  };
  const firstBig = firstUp.filter((r) => r.bodyBytes > 1024 * 1024);
  const ok = cl.rc === 0 && first.rc !== 0 && firstCreates.length === 1 && firstBig.length === 0 && retry.rc === 0 && retryUp.some((r) => r.bodyBytes > 1024 * 1024 && credentialed(c, r)) && c.store.consumed.length === 1;
  return { verdict: verdict(ok), expected: { first: "refused pending approval, one createVend, no pack upstream", retry: "rc 0 after approval, the pack arrives credentialed, one consume" }, observed };
};

/** AC-B11 (b): a push over 3 MiB gets `body-too-large`, even with an approval for it. */
ROWS["push-over-cap"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  c.store.autoApprove = true;
  const clone = join(c.home, "clone-cap");
  await clients(c, ["git-clone", "https://github.com/o/r.git", clone]);
  resetRecords();
  const first = await clients(c, ["git-push-bytes", clone, String(4 * 1024 * 1024)]);
  const retry = await clients(c, ["git-push-again", clone]);
  c.store.autoApprove = false;
  const packs = S.upstream.filter((r) => r.url.endsWith("/git-receive-pack") && r.bodyBytes > 1024 * 1024);
  const refusedReasons = c.store.refused.map((f) => f.reason ?? "");
  const observed = { firstRc: first.rc, retryRc: retry.rc, packsUpstream: packs.length, creates: c.store.creates, audit: audits(c), stderr: short(retry.stderr, 300) };
  const ok = first.rc !== 0 && retry.rc !== 0 && packs.length === 0 && refusedReasons.includes("body-too-large");
  return { verdict: verdict(ok), expected: { packsUpstream: 0, refusedReason: "body-too-large" }, observed };
};

/** CLO L20: tunnel_listen admits only the router-only credential for an inject host on :443; every other CONNECT is refused before
 *  any upstream connection. Positive control: the router credential. */
ROWS["tunnel-listen-l20"] = async ({ main: c }) => {
  const arm = c.arm;
  if (!arm) return { verdict: "error", error: "no arm captured" };
  const port = Number(arm.tunnelPath.split(":")[1]);
  const basic = (u: string) => `Basic ${Buffer.from(u, "utf8").toString("base64")}`;
  const router = basic(`router:${arm.routerCredential}`);
  const head = (target: string, auths: string[]) => `CONNECT ${target} HTTP/1.1\r\nHost: ${target}\r\n${auths.map((a) => `Proxy-Authorization: ${a}\r\n`).join("")}\r\n`;
  const cases: Record<string, string> = {
    "no-credential": head("api.github.com:443", []),
    "session-credential": head("api.github.com:443", [basic(`${c.workspaceId}:${c.forwarder.token}`)]),
    "upstream-credential": head("api.github.com:443", [basic(`upstream:${arm.upstreamCredential}`)]),
    "wrong-router-credential": head("api.github.com:443", [basic(`router:${randomBytes(24).toString("base64url")}`)]),
    "two-router-lines": head("api.github.com:443", [router, router]),
    "router-non-inject-host": head(`${OTHER_HOST}:443`, [router]),
    "router-port-80": head("api.github.com:80", [router]),
  };
  resetRecords();
  const rejected: Record<string, number> = {};
  for (const [k, h] of Object.entries(cases)) rejected[k] = (await rawConnect(port, h)).status;
  const gwDuringRejections = S.gw.length;
  const positive = await rawConnect(port, head("api.github.com:443", [router]));
  const observed = { rejected, gatewayConnectsDuringRejections: gwDuringRejections, positiveControl: positive.status };
  const ok = Object.values(rejected).every((s) => s !== 200) && gwDuringRejections === 0 && positive.status === 200;
  return { verdict: verdict(ok), expected: { rejected: "every case not 200", gatewayConnectsDuringRejections: 0, positiveControl: 200 }, observed };
};

/** AC-L6 (R9): from inside bwrap (the SDK's argument order), the chain directory, its files and the injector's environ are out
 *  of reach; the same probes outside bwrap find them (the control, so the row is not vacuous). */
ROWS["bwrap-chain-dir"] = async ({ main: c }) => {
  if (!c.dir) return { verdict: "error", error: "no chain dir" };
  const tokenFile = join(c.dir, INJECTOR_FILES.token);
  const keyFile = join(c.dir, INJECTOR_FILES.sessionCaKey);
  const script = [
    `ls -A ${EGRESS_CHAIN_ROOT} >/dev/null 2>&1 && echo LS=visible || echo LS=absent`,
    `n=$(find /dev/shm -path '*soleur-egress-chain*' 2>/dev/null | wc -l); echo GLOB=$n`,
    `n=$(grep -rlF -e "$PROBE_DECOY" /dev/shm 2>/dev/null | wc -l); echo GREP=$n`,
    `cat ${tokenFile} >/dev/null 2>&1 && echo READ_TOKEN=yes || echo READ_TOKEN=no`,
    `cat ${keyFile} >/dev/null 2>&1 && echo READ_CA_KEY=yes || echo READ_CA_KEY=no`,
    `n=$(tr '\\0' '\\n' < /proc/${c.injectorPid}/environ 2>/dev/null | grep -cF -e "$PROBE_DECOY"); echo ENVIRON_DECOY=$n`,
    `test -r /proc/${c.injectorPid}/environ && echo ENVIRON=readable || echo ENVIRON=unreadable`,
  ].join("; ");
  const env = { PATH: process.env.PATH, PROBE_DECOY: c.decoy };
  const parse = (r: RunResult) => Object.fromEntries(r.stdout.trim().split("\n").filter((l) => l.includes("=")).map((l) => l.split("=") as [string, string]));
  const inside = await run("bwrap", ["--ro-bind", "/", "/", "--bind", "/dev/shm", "/dev/shm", "--dev", "/dev", "--unshare-pid", "--proc", "/proc", "--", "/bin/sh", "-c", script], { env, timeoutMs: 30_000 });
  const outside = await run("/bin/sh", ["-c", script], { env, timeoutMs: 30_000 });
  const observed = { bwrapRc: inside.rc, inside: parse(inside), outside: parse(outside), bwrapStderr: short(inside.stderr, 200) };
  if (inside.rc !== 0) return { verdict: "fail", expected: "bwrap runs (user namespaces on)", observed };
  const i = observed.inside;
  const o = observed.outside;
  const ok =
    i.LS === "absent" && i.GLOB === "0" && i.GREP === "0" && i.READ_TOKEN === "no" && i.READ_CA_KEY === "no" && i.ENVIRON_DECOY === "0" &&
    o.LS === "visible" && Number(o.GREP) >= 1 && o.READ_TOKEN === "yes" && o.ENVIRON === "readable";
  return { verdict: verdict(ok), expected: { inside: { LS: "absent", GLOB: "0", GREP: "0", READ_TOKEN: "no", READ_CA_KEY: "no", ENVIRON_DECOY: "0" }, outside: { LS: "visible", GREP: ">=1", READ_TOKEN: "yes", ENVIRON: "readable" } }, observed };
};

/** Guard 7 / AC-L5b: after flag-off (and, on its own chain, after web-access-off) the next vend is refused: the hook re-reads
 *  both per vend, well inside the 35 s bound. The refusal is `session-restart-required` and stays: turning the flag or web
 *  access back on does not re-enable this session (it must restart). */
async function revocationRow(label: string, flip: (st: Store, on: boolean) => void, wantSub: string): Promise<RowResult> {
  const c = await startChain(label, { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    const before = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
    const beforeUp = S.upstream.filter((r) => credentialed(c, r)).length;
    resetRecords();
    flip(c.store, false);
    const off = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
    const offUp = S.upstream.filter((r) => credentialed(c, r)).length;
    flip(c.store, true);
    const back = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
    const backUp = S.upstream.filter((r) => credentialed(c, r)).length;
    const observed = { before: { status: before.status, credentialedUpstream: beforeUp }, off: { status: off.status, ms: off.ms, credentialedUpstream: offUp }, onAgain: { status: back.status, credentialedUpstream: backUp }, audit: audits(c) };
    const ok = before.status === 200 && beforeUp === 1 && off.status !== 200 && offUp === 0 && back.status !== 200 && backUp === 0 && c.store.refused.some((f) => f.subreason === wantSub);
    return { verdict: verdict(ok), expected: { before: "200, credentialed", off: `refused (session-restart-required/${wantSub}), 0 credentialed`, onAgain: "still refused (the session must restart)" }, observed };
  } finally {
    endChain(c);
  }
}
ROWS["revocation-flag-off"] = () => revocationRow("flagoff", (st, on) => (st.flagOn = on), "flag-off");
ROWS["revocation-web-off"] = () => revocationRow("weboff-read", (st, on) => (st.webOn = on), "web-off");

/** AC-B4 (CTO 2026-12-11): the injector sets no deadline on the transform call, so the core's 5 s flag-read deadline is the only
 *  bound when the dispatcher never answers: a refusal in about 5 s, nothing upstream, the chain stays live. */
ROWS["channel-timeout"] = async () => {
  const c = await startChain("chantimeout", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    c.store.hangFlag = true;
    const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`], 40);
    const observed = { status: r.status, ms: r.ms, credentialedUpstream: S.upstream.filter((u) => credentialed(c, u)).length, audit: audits(c), chainState: egressChainStatus(c.conversationId)?.state ?? null };
    // CTO 2026-12-11 (AC-B4): the core's 5 s flag-read deadline answers (VEND_FLAG_READ_DEADLINE_MS); 10 s leaves CI room.
    const ok = r.status === 403 && observed.credentialedUpstream === 0 && r.ms >= 5_000 && r.ms < 10_000 &&
      c.store.refused.some((f) => f.reason === "flag-off" && f.subreason === "read-failed") && observed.chainState === "live";
    return { verdict: verdict(ok), expected: { status: 403, refusal: "flag-off/read-failed", credentialedUpstream: 0, ms: "5000..10000 (the core's 5 s read deadline)", chainState: "live" }, observed };
  } finally {
    endChain(c);
  }
};

/** R16: hook + injector RSS against the per-chain budget, after the rows above ran their traffic through this chain. */
ROWS["rss-budget"] = async ({ main: c }) => {
  const observed = {
    hookRssKb: procStatusKb(c.hookPid, "VmRSS"), hookPeakKb: procStatusKb(c.hookPid, "VmHWM"),
    injectorRssKb: procStatusKb(c.injectorPid, "VmRSS"), injectorPeakKb: procStatusKb(c.injectorPid, "VmHWM"),
    forwarderRssKb: procStatusKb(c.forwarder.pid, "VmRSS"), budgetKb: RSS_BUDGET_KB, derivation: BUDGET_DERIVATION,
  };
  const peak = observed.hookPeakKb + observed.injectorPeakKb;
  return { verdict: verdict(observed.hookRssKb > 0 && observed.injectorRssKb > 0 && peak <= RSS_BUDGET_KB), expected: { hookPlusInjectorPeakKb: `<= ${RSS_BUDGET_KB}` }, observed: { ...observed, hookPlusInjectorPeakKb: peak } };
};

/** B-9 (gRPC error), R3, AC-B10b, AC-B5, AC-B11 no-respawn: a killed hook marks the chain dead and disposes it; the forwarder's
 *  latched inject route answers 503 with the P-d text, non-GitHub egress keeps working, nothing leaves with a credential, the
 *  chain directory is gone and nothing respawns. */
ROWS["hook-killed-latch"] = async () => {
  const c = await startChain("killed", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    signalPid(c.hookPid, "SIGKILL");
    let st = egressChainStatus(c.conversationId);
    for (let i = 0; i < 50 && st?.state !== "ended"; i++) {
      await sleep(100);
      st = egressChainStatus(c.conversationId);
    }
    const injectorGone = await goneWithin(c.injectorPid);
    const inject1 = await rawConnect(c.forwarder.port, `CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64")}\r\n\r\n`);
    const inject2 = await curl(c, "https://github.com/o/r.git/info/refs?service=git-upload-pack");
    const other = await curl(c, `https://${OTHER_HOST}/`);
    await sleep(3_000);
    const respawned = pidsWhere((a) => a[0] === EGRESS_INJECTOR_PATH && a.some((x) => x.startsWith(c.dir))).length + pidsWhere((a) => a.includes("--chain-dir") && a.includes(c.dir)).length;
    const observed = {
      state: st?.state ?? null, cause: st?.cause ?? null, stage: st?.stage ?? null, injectorGone,
      latchedConnect: { status: inject1.status, contentType: inject1.contentType, bodyIsDeadText: inject1.body === CHAIN_DEAD_TEXT },
      secondInjectHost: inject2.status, nonGithubEgress: other.status,
      credentialedUpstream: S.upstream.filter((r) => credentialed(c, r)).length, chainDirExists: existsSync(c.dir), respawnedProcesses: respawned,
      stateAfter3s: egressChainStatus(c.conversationId)?.state ?? null,
    };
    const ok =
      st?.state === "ended" && st.cause === "chain-dead" && st.stage === "hook-exit" && injectorGone && inject1.status === 503 && /^text\/plain/.test(inject1.contentType) &&
      observed.latchedConnect.bodyIsDeadText && inject2.status === 503 && other.status === 200 && observed.credentialedUpstream === 0 && !observed.chainDirExists && respawned === 0 &&
      observed.stateAfter3s === "ended";
    return { verdict: verdict(ok), expected: { state: "ended", cause: "chain-dead", stage: "hook-exit", latchedConnect: "503 text/plain, the P-d text", nonGithubEgress: 200, credentialedUpstream: 0, chainDirExists: false, respawnedProcesses: 0 }, observed };
  } finally {
    endChain(c);
  }
};

/** B-9 (timeout) and G6: a hung hook (SIGSTOP) refuses by the client's clock with nothing upstream; the watchdog marks the chain
 *  dead (probe-timeout) and disposes it. */
ROWS["hook-hung-watchdog"] = async () => {
  const c = await startChain("hung", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    signalPid(c.hookPid, "SIGSTOP");
    const t0 = now();
    const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`], 30);
    let st = egressChainStatus(c.conversationId);
    for (let i = 0; i < 300 && st?.state !== "ended"; i++) {
      await sleep(100);
      st = egressChainStatus(c.conversationId);
    }
    const deadAfterMs = now() - t0;
    const [hookGone, injectorGone] = await Promise.all([goneWithin(c.hookPid), goneWithin(c.injectorPid)]);
    const observed = { status: r.status, clientMs: r.ms, credentialedUpstream: S.upstream.filter((u) => credentialed(c, u)).length, state: st?.state ?? null, stage: st?.stage ?? null, deadAfterMs, hookGone, injectorGone };
    const ok = r.status !== 200 && observed.credentialedUpstream === 0 && st?.state === "ended" && st.stage === "probe-timeout" && observed.hookGone && observed.injectorGone;
    return { verdict: verdict(ok), expected: { status: "not 200", credentialedUpstream: 0, state: "ended", stage: "probe-timeout", hookGone: true, injectorGone: true }, observed };
  } finally {
    try {
      signalPid(c.hookPid, "SIGKILL");
    } catch {
      // Already gone, or never started (the row reports that as an error).
    }
    endChain(c);
  }
};

/** Guard 7 "after chain loss none is" (AC-L5b): a web-off teardown disposes the chain; the next inject CONNECT is the 503. */
ROWS["dispose-web-off"] = async () => {
  const c = await startChain("weboff", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    disposeEgressChain(c.conversationId, "web-off");
    await sleep(500);
    const r = await rawConnect(c.forwarder.port, `CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64")}\r\n\r\n`);
    const st = egressChainStatus(c.conversationId);
    const [hookGone, injectorGone] = await Promise.all([goneWithin(c.hookPid), goneWithin(c.injectorPid)]);
    const observed = { state: st?.state ?? null, cause: st?.cause ?? null, connectStatus: r.status, hookGone, injectorGone, chainDirExists: existsSync(c.dir), credentialedUpstream: S.upstream.filter((u) => credentialed(c, u)).length };
    const ok = st?.state === "ended" && st.cause === "web-off" && r.status === 503 && observed.hookGone && observed.injectorGone && !observed.chainDirExists && observed.credentialedUpstream === 0;
    return { verdict: verdict(ok), expected: { state: "ended", cause: "web-off", connectStatus: 503, hookGone: true, injectorGone: true, chainDirExists: false }, observed };
  } finally {
    endChain(c);
  }
};

// ── P-c route rows (real GitHub; CPO 2026-12-11 Phase 9 ruling A: a failing row removes its sentence before merge) ──
let realToken: string | null = null;
const requireReal = () => process.env.EGRESS_MEASURE_REQUIRE_REAL === "1";
async function realChain(label: string): Promise<Chain | RowResult> {
  if (!realToken) return requireReal() ? { verdict: "fail", error: "EGRESS_MEASURE_GITHUB_TOKEN is not set and EGRESS_MEASURE_REQUIRE_REAL=1" } : { verdict: "skipped", observed: "no EGRESS_MEASURE_GITHUB_TOKEN" };
  return startChain(label, { repositories: [OWN_REPO], tokenRepositoryNames: [OWN_REPO.split("/")[1]], token: realToken });
}
const isChain = (x: Chain | RowResult): x is Chain => "conversationId" in x;

ROWS["pc-tarball-redirect"] = async () => {
  const c = await realChain("pc-tarball");
  if (!isChain(c)) return c;
  S.gwMode = "real";
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    resetStore(c);
    const out = join(c.home, "tarball.tgz");
    const r = await clients(c, ["gh-api-out", `repos/${OWN_REPO}/tarball/main`, out], 600_000);
    let size = 0;
    let magic = "";
    let fd: number | null = null;
    try {
      fd = openSync(out, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
      size = fstatSync(fd).size;
      if (size >= 2) {
        const buf = Buffer.alloc(2);
        const n = readSync(fd, buf, 0, 2, 0);
        if (n === 2) magic = buf.toString("hex");
      }
    } catch (err) {
      if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") throw err;
    } finally {
      if (fd !== null) closeSync(fd);
    }
    const observed = { rc: r.rc, bytes: size, gzipMagic: magic === "1f8b", hookDecisions: c.store.flagReads, gatewayTargets: S.gw.map((g) => `${g.target} ${g.routed}`), audit: audits(c), stderr: short(r.stderr, 300) };
    // A read that injects is not audited (only vends and refusals are), so the evidence that both hops went through the hook
    // is its decision count: the gate reads the flag once per request, and the API request plus the codeload hop are two.
    // codeload.github.com is an inject host, so the forwarder can only reach it through the injector. No refusal: neither
    // hop is `unclassified`, which is what the agent text's sentence promises.
    const ok = r.rc === 0 && size > 0 && magic === "1f8b" && c.store.flagReads >= 2 && c.store.refused.length === 0 &&
      S.gw.some((g) => g.target === "codeload.github.com:443" && g.routed === "real");
    return { verdict: verdict(ok), expected: { rc: 0, gzipMagic: true, hookDecisions: ">= 2 (the API request and the codeload hop)", refused: 0, redirectHop: "codeload.github.com:443 through the injector" }, observed };
  } finally {
    S.gwMode = "stub";
    endChain(c);
  }
};

ROWS["pc-release-download"] = async () => {
  const c = await realChain("pc-release");
  if (!isChain(c)) return c;
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    // The asset is chosen through the chain too (a `gh api` read the hook injects), so the token is only ever used by the
    // injector: the newest release with a small asset. The records are reset after it, so it counts toward nothing below.
    S.gwMode = "real";
    const list = join(c.home, "releases.json");
    const lr = await clients(c, ["gh-api-out", `repos/${OWN_REPO}/releases?per_page=30`, list], 120_000);
    if (lr.rc !== 0 || !existsSync(list)) return { verdict: "error", error: `release list through the chain failed: rc ${lr.rc} ${short(lr.stderr, 200)}` };
    const releases = JSON.parse(readFileSync(list, "utf8")) as { tag_name: string; assets: { name: string; size: number }[] }[];
    const pick = releases.flatMap((rel) => rel.assets.filter((a) => a.size > 0 && a.size <= 5 * 1024 * 1024).map((a) => ({ tag: rel.tag_name, name: a.name, size: a.size })))[0];
    if (!pick) return { verdict: "error", error: "no release with a small asset" };
    resetRecords();
    resetStore(c);
    const dest = join(c.home, "release");
    mkdirSync(dest, { recursive: true });
    const r = await clients(c, ["gh-release-download", pick.tag, OWN_REPO, pick.name, dest], 300_000);
    const file = join(dest, pick.name);
    const size = existsSync(file) ? statSync(file).size : 0;
    const observed = { tag: pick.tag, asset: pick.name, assetSize: pick.size, rc: r.rc, bytes: size, hookDecisions: c.store.flagReads, gatewayTargets: S.gw.map((g) => `${g.target} ${g.routed}`), audit: audits(c), stderr: short(r.stderr, 300) };
    const ok = r.rc === 0 && size === pick.size && S.gw.some((g) => /githubusercontent\.com:443$/.test(g.target) && g.routed === "real");
    return { verdict: verdict(ok), expected: { rc: 0, bytes: "the asset size", redirectHop: "a githubusercontent.com CONNECT through the forwarder's gateway leg" }, observed };
  } finally {
    S.gwMode = "stub";
    endChain(c);
  }
};

/** PR-3d3a Battery 4 (host side, #13946 item 8b): 4 concurrent live chains + 5th refused at chain-cap + VmHWM sum. */
ROWS["concurrent-4-chains-cap"] = async () => {
  const chains: Chain[] = [];
  const capSteps: string[] = [];
  const prevLevel = logger.level;
  const stream = (logger as unknown as Record<symbol, { write?: (chunk: string) => unknown }>)[pino.symbols.streamSym];
  const origWrite = stream?.write?.bind(stream);
  if (stream && origWrite) {
    logger.level = "debug";
    stream.write = (chunk: string) => {
      for (const line of String(chunk).split("\n")) {
        if (!line.trim()) continue;
        try {
          const obj = JSON.parse(line) as { op?: unknown; step?: unknown };
          if (obj.op === "spawn-step-failed" && typeof obj.step === "string") capSteps.push(obj.step);
        } catch {
          // Ignore non-JSON lines.
        }
      }
      return origWrite(chunk);
    };
  }
  let fifth: Chain | null = null;
  try {
    const settled = await Promise.allSettled(
      [0, 1, 2, 3].map(async (i) => {
        const startedChain = await startChain(`cap-${i}`, { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
        chains.push(startedChain);
        return startedChain;
      }),
    );
    const rejected = settled.find((s): s is PromiseRejectedResult => s.status === "rejected");
    if (rejected) throw rejected.reason;
    const liveChains = chains.filter((c) => c.ok && egressChainStatus(c.conversationId)?.state === "live");
    fifth = await startChain("cap-fifth", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
    resetRecords();
    const responses = await Promise.all(
      liveChains.map((c) => curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`])),
    );
    const perChain = liveChains.map((c, idx) => {
      const hookVmHwmKb = procStatusKb(c.hookPid, "VmHWM");
      const injectorVmHwmKb = procStatusKb(c.injectorPid, "VmHWM");
      const forwarderVmHwmKb = procStatusKb(c.forwarder.pid, "VmHWM");
      return {
        index: idx,
        status: responses[idx]?.status ?? 0,
        hookVmHwmKb,
        injectorVmHwmKb,
        forwarderVmHwmKb,
      };
    });
    const hookPlusInjectorVmHwmKb = perChain.reduce((acc, p) => acc + p.hookVmHwmKb + p.injectorVmHwmKb, 0);
    const totalVmHwmKb = perChain.reduce((acc, p) => acc + p.hookVmHwmKb + p.injectorVmHwmKb + p.forwarderVmHwmKb, 0);
    const totalVmHwmMiB = Number((totalVmHwmKb / 1024).toFixed(2));
    const observed = {
      maxConcurrentChains: MAX_CONCURRENT_EGRESS_CHAINS,
      liveChains: liveChains.length,
      fifthOk: fifth.ok,
      fifthStage: fifth.stage,
      capStepLogged: capSteps.includes("chain-cap"),
      allTraffic200: responses.length === MAX_CONCURRENT_EGRESS_CHAINS && responses.every((r) => r.status === 200),
      hookPlusInjectorVmHwmKb,
      totalVmHwmKb,
      totalVmHwmMiB,
      perChain,
    };
    const ok =
      liveChains.length === MAX_CONCURRENT_EGRESS_CHAINS &&
      !fifth.ok &&
      fifth.stage === "spawn-failed" &&
      observed.capStepLogged &&
      observed.allTraffic200 &&
      hookPlusInjectorVmHwmKb > 0;
    return {
      verdict: verdict(ok),
      expected: { liveChains: MAX_CONCURRENT_EGRESS_CHAINS, fifthOk: false, fifthStage: "spawn-failed", capStepLogged: true, allTraffic200: true },
      observed,
    };
  } finally {
    if (stream && origWrite) {
      stream.write = origWrite;
      logger.level = prevLevel;
    }
    if (fifth) endChain(fifth);
    for (const c of chains) endChain(c);
  }
};

function toSandboxChainHandle(c: Chain): SandboxChainHandle {
  return {
    conversationId: c.conversationId,
    workspaceId: c.workspaceId,
    requesterUserId: c.requesterUserId,
    standIn: c.standIn,
    decoy: c.decoy,
    caCertPem: c.caCertPem,
    forwarder: c.forwarder,
    getFlagReads: () => c.store.flagReads,
    getUpstreamCount: () => S.upstream.length,
    getGatewayTargets: () => S.gw.map((g) => g.target),
    getPendingApprovalIds: () => [...c.store.rows.values()].filter((r) => r.approval.status === "pending").map((r) => r.approval.id),
    getConsumedCount: () => c.store.consumed.length,
    approveAllPending: () => {
      let n = 0;
      for (const row of c.store.rows.values()) {
        if (row.approval.status === "pending") {
          row.approval.status = "approved";
          n += 1;
        }
      }
      return n;
    },
    hasCredentialedReceivePack: () =>
      S.upstream.some((r) => r.url.endsWith("/git-receive-pack") && credentialed(c, r)),
    resetCounters: () => {
      resetRecords();
      resetStore(c);
    },
  };
}

/** PR-3d3a Battery 1 (D-trust, #13946 / ADR-325): CLI model TLS call under brokerLive env + mid-session CA bundle truncation. */
ROWS["sdk-d-trust"] = async () => {
  const c = await startChain("sdk-d-trust", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const r = await runDTrustBattery(S.work, toSandboxChainHandle(c));
    return {
      verdict: r.verdict,
      expected: { turn1ModelCallReached: true, caBundleBytesAfter: 0, preTruncationGitRc: 0, postTruncationChildFailsClosed: true },
      observed: r as unknown as Json,
    };
  } finally {
    endChain(c);
  }
};

/** PR-3d3a Battery 2 (CPO P6 + P2): BROKER_LIVE_PROMPT_ADDENDUM bullet matrix + kb-sync held line inside real SDK bwrap sandbox. */
ROWS["sdk-prompt-addendum-matrix"] = async () => {
  const c = await startChain("sdk-matrix", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const r = await runPromptAddendumMatrixBattery(S.work, toSandboxChainHandle(c));
    return {
      verdict: r.verdict,
      expected: {
        promptOrderingOnWire: "heldLine < BROKER_LIVE_PROMPT_ADDENDUM",
        readsWorkWithoutApproval: true,
        pushHeldThenApproved: true,
        graphqlRefused403: true,
        offAllowlistAndOtherHostRefused: true,
        certErrorFailsClosed: true,
      },
      observed: r as unknown as Json,
    };
  } finally {
    endChain(c);
  }
};

/** PR-3d3a Battery 3 (CPO P1 / Phase 6 fork 3): redirect hosts & npm registry reachability inside real brokerLive sandbox. */
ROWS["sdk-redirect-and-npm"] = async () => {
  const c = await startChain("sdk-redir-npm", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const r = await runRedirectAndNpmBattery(S.work, toSandboxChainHandle(c));
    return {
      verdict: r.verdict,
      expected: { allFourHostsDeniedUnderPrePr3eFourHostBrokerLive: true },
      observed: r as unknown as Json,
    };
  } finally {
    endChain(c);
  }
};

const MAIN_ROWS = ["chain-live", "core-dump-limits", "b3-real-output-scrub", "process-env-argv", "read-vends-c15", "f95-stand-in-position", "off-allowlist-refused", "g8-host-mismatch", "empty-header-map", "type-file-reread",
  "push-approval", "push-over-cap", "tunnel-listen-l20", "bwrap-chain-dir", "rss-budget"];
const ORDER = [...MAIN_ROWS, "revocation-flag-off", "revocation-web-off", "channel-timeout", "hook-killed-latch", "hook-hung-watchdog", "dispose-web-off",
  "concurrent-4-chains-cap", "sdk-d-trust", "sdk-prompt-addendum-matrix", "sdk-redirect-and-npm",
  "pc-tarball-redirect", "pc-release-download"];

// ── main ────────────────────────────────────────────────────────────────────────────────────────────────────
function parseArgs(argv: string[]): { work: string; stubCa: string; rows: string[] | null; out: string | null; summaryOut: string | null } | null {
  const a: { work: string; stubCa: string; rows: string[] | null; out: string | null; summaryOut: string | null } = {
    work: "", stubCa: "", rows: null, out: null, summaryOut: null,
  };
  for (let i = 0; i < argv.length; i += 2) {
    const v = argv[i + 1];
    if (v === undefined) return null;
    if (argv[i] === "--work") a.work = v;
    else if (argv[i] === "--stub-ca") a.stubCa = v;
    else if (argv[i] === "--rows") a.rows = v.split(",").filter(Boolean);
    else if (argv[i] === "--out") a.out = v;
    else if (argv[i] === "--summary-out") a.summaryOut = v;
    else return null;
  }
  return a.work && a.stubCa ? a : null;
}

async function main(): Promise<number> {
  const args = parseArgs(process.argv.slice(2));
  if (!args) {
    console.error("usage: session-rows.ts --work <empty dir> --stub-ca <dir> [--rows a,b] [--out results.json] [--summary-out summary.md]");
    return 64;
  }
  // A row left out of ORDER would never run and nothing would say so.
  const unlisted = Object.keys(ROWS).filter((r) => !ORDER.includes(r));
  if (unlisted.length) {
    console.error(`session-rows: rows missing from ORDER: ${unlisted.join(",")}`);
    return 2;
  }
  const rows = args.rows ?? ORDER;
  if (!rows.length) {
    console.error("session-rows: no rows to run");
    return 64;
  }
  const unknown = rows.filter((r) => !ROWS[r]);
  if (unknown.length) {
    console.error(`session-rows: unknown rows: ${unknown.join(",")}; known: ${ORDER.join(",")}`);
    return 64;
  }
  const tokenFile = process.env.EGRESS_MEASURE_GITHUB_TOKEN_FILE;
  delete process.env.EGRESS_MEASURE_GITHUB_TOKEN_FILE;
  if (tokenFile) {
    realToken = readFileSync(tokenFile, "utf8").trim() || null;
    rmSync(tokenFile, { force: true });
  }
  if (realToken) secret(realToken);
  S.work = args.work;
  S.stubCa = args.stubCa;
  if (!existsSync(EGRESS_INJECTOR_PATH)) {
    console.error(`session-rows: ${EGRESS_INJECTOR_PATH} is missing (measure.test.sh installs it)`);
    return 2;
  }
  const gitRoot = join(S.work, "git");
  const fixture = join(S.work, "gitfx");
  mkdirSync(fixture, { recursive: true, mode: 0o700 });
  const setup = await run("bash", [CLIENTS, "setup-repo", gitRoot], { env: { PATH: process.env.PATH, PROBE_FIXTURE: fixture }, timeoutMs: 120_000 });
  if (setup.rc !== 0) throw new Error(`setup-repo failed: ${setup.stderr.slice(0, 400)}`);
  const upstream = await startUpstream(gitRoot, fixture);
  S.upstreamPort = (upstream.address() as net.AddressInfo).port;
  const gw = await startGateway();
  S.gwPort = (gw.address() as net.AddressInfo).port;
  process.env.EGRESS_GW_HOST = "127.0.0.1";
  process.env.EGRESS_GW_PORT = String(S.gwPort);
  process.env.EGRESS_TOKEN_DIR = join(S.work, "egress-tokens");

  const results: { harness: string; node: string; startedAt: string; finishedAt?: string; rows: Record<string, RowResult> } = {
    harness: "egress-chain session rows (PR-3b2 #11637, Phase 10)", node: process.version, startedAt: new Date().toISOString(), rows: {},
  };
  // Every credential and stand-in is random per run (or the workflow token) and never printed; scrub them from the record.
  const scrub = (text: string): string => {
    for (const s of S.secrets) if (s) text = text.split(s).join("<redacted>");
    return text;
  };
  let main: Chain | null = null;
  let worst = 0;
  for (let idx = 0; idx < rows.length; idx++) {
    const id = rows[idx];
    console.log(`SESSION_ROW_START row=${id}`);
    // Release the shared `main` chain before `concurrent-4-chains-cap` (which requires all 4 slots free)
    // or once no remaining row needs it; a later MAIN_ROW re-creates `main` lazily if custom `--rows` puts one after.
    if (main && (id === "concurrent-4-chains-cap" || !rows.slice(idx).some((r) => MAIN_ROWS.includes(r)))) {
      endChain(main);
      main = null;
    }
    let r: RowResult;
    try {
      if (MAIN_ROWS.includes(id)) {
        if (!main) main = await startChain("main", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
        if (!main.ok) throw new Error(`the main chain did not start: ${main.stage}`);
      }
      r = await ROWS[id]({ main: main as Chain, gitRoot });
    } catch (e) {
      r = { verdict: "error", error: short((e as Error)?.stack ?? e, 800) };
    }
    results.rows[id] = r;
    console.log(`SESSION_ROW row=${id} verdict=${r.verdict}${r.verdict === "error" ? ` error=${short(r.error, 200)}` : ""}`);
    // Written after each row, so a run cut short keeps the detail of the rows that finished.
    try {
      if (args.out) writeFileSync(args.out, scrub(JSON.stringify(results, null, 2)));
    } catch (e) {
      console.error(`session-rows: the results were not written after ${id}: ${short(e, 200)}`); // The final write below still fails the run.
    }
    if (r.verdict === "fail") worst = Math.max(worst, 1);
    if (r.verdict === "error") worst = 2;
  }
  if (main) endChain(main);
  results.finishedAt = new Date().toISOString();
  const json = scrub(JSON.stringify(results, null, 2));
  if (args.out) writeFileSync(args.out, json);
  else console.log(json);
  if (args.summaryOut) {
    writeFileSync(args.summaryOut, scrub(formatSessionSummaryMarkdown(results.rows)));
  }
  upstream.close();
  gw.close();
  return worst;
}

main().then(
  (rc) => process.exit(rc),
  (e) => {
    console.error(`session-rows: harness error: ${short((e as Error)?.stack ?? e, 1200)}`);
    process.exit(2);
  },
);
