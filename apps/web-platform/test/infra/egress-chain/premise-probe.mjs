#!/usr/bin/env node
// Egress chain premise probe (PR-3b2 of #11637; plan Phase 1.5; CTO F6, R4, R12, R18, R21; R9 for /dev/shm). Test path only.
//
// Runs the REAL pinned injector binary (iron-proxy, the bytes the release bakes at /app/bin/egress-injector)
// against stubs, one fresh injector process per row, and measures each behaviour the carrier plan builds on before
// Phases 3-5 rely on it. Zero npm dependencies (Node >= 18 built-ins only), so the measure workflow runs it with no
// install step. The gRPC hook is a raw HTTP/2 server with a hand-rolled protobuf codec, so every failure shape
// (trailers-only error status, RST_STREAM mid-call, an oversize reply, a stream that never answers) is under the
// probe's control rather than a gRPC library's.
//
// Topology per row (every listener on loopback; nothing leaves the host):
//
//   curl / git / gh --(HTTPS_PROXY)--> front router (stand-in for the forwarder's inject route: logs the CONNECT
//     target and the ClientHello SNI, pipes bytes unchanged) --> injector tunnel_listen
//       transforms: grpc (stub hook, mTLS over a unix socket) -> allowlist (four inject hosts) -> secrets (decoy token,
//       `type: file`, whole Authorization header, host + method rules: the R13 shape)
//     --> upstream_proxy (stub forwarder: logs the CONNECT head and Proxy-Authorization, checks the tunnel is TLS)
//     --> stub upstream (TLS leaf for the four inject hosts; `git http-backend` for github.com, JSON for the rest;
//         logs whether the decoy credential arrived)
//
// The `replace-*` rows and `upgrade-relay` (PR-3e, CTO E5 to E7, M1) render the secrets stage as server/egress-chain.ts does since
// PR-3e: the hook writes a stand-in, and the token replaces it on listed paths only.
//
// Usage: premise-probe.mjs --binary <path> --work <empty dir> [--rows a,b,...] [--out <results.json>]
// Every row prints one line `PREMISE_PROBE row=<id> verdict=<pass|fail|error|skipped|inconclusive> ...` and the JSON results carry the
// observations. Exit 0 when every selected row matches its expectation (the behaviour measured and ruled on
// 2026-12-11, recorded in knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/premise-probe-measurements.md),
// 1 when any row differs (the pinned binary or the environment drifted: re-measure before building on it), 2 on a
// harness error, 64 on usage.
//
// No real credential exists anywhere in this probe: the "credential" is a random decoy minted per run.
import { execFile, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import http from "node:http";
import http2 from "node:http2";
import net from "node:net";
import { dirname, isAbsolute, join } from "node:path";
import tls from "node:tls";
import { fileURLToPath } from "node:url";

import { injectorDenyCidrs } from "./deny-cidrs.mjs";
import { freePorts } from "./free-ports.mjs";
import { collections, collectorCost } from "./gc-trace.mjs";
import { burstProblems, chainBudgetKb, CHAINS_AT_ONCE, createHold, HELD_BODIES, HELD_BODY_BYTES, peakProblems } from "./held-burst.mjs";
import { lostRequest, startReplayUpstream } from "./replay-upstream.mjs";
import { carries, scrubCrashes, scrubSecrets, SECRETS, short } from "./scrub.mjs";
import { exitCodeOf, rowsLine } from "./verdicts.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const DENY_CIDRS = injectorDenyCidrs(join(HERE, "../../../infra/egress-deny-cidrs.txt"));
const CLIENTS = join(HERE, "clients.sh");
const INJECT_HOSTS = ["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"];
// server/credential-broker/vend-limits.ts VEND_BODY_CAP_BYTES; the chain renders max_request_body_bytes = cap + 1 (F71).
const VEND_BODY_CAP_BYTES = 3 * 1024 * 1024;
const GRPC_PATH = "/transform.v1.TransformService/TransformRequest";
const GRPC_RESPONSE_PATH = "/transform.v1.TransformService/TransformResponse";
const ACTION = { UNSPECIFIED: 0, CONTINUE: 1, REJECT: 2 };

// ── args ──────────────────────────────────────────────────────────────────────────────────────────────────────
function parseArgs(argv) {
  const a = { rows: null, out: null, binary: null, work: null };
  for (let i = 0; i < argv.length; i += 2) {
    const k = argv[i];
    const v = argv[i + 1];
    if (v === undefined) return null;
    if (k === "--rows") a.rows = v.split(",").filter(Boolean);
    else if (k === "--out") a.out = v;
    else if (k === "--binary") a.binary = v;
    else if (k === "--work") a.work = v;
    else return null;
  }
  return a.binary && a.work ? a : null;
}

// ── protobuf wire codec (the subset transform.proto needs) ───────────────────────────────────────────────────
function varint(n) {
  const out = [];
  let v = BigInt(n);
  do {
    let b = Number(v & 0x7fn);
    v >>= 7n;
    if (v > 0n) b |= 0x80;
    out.push(b);
  } while (v > 0n);
  return Buffer.from(out);
}
const tag = (field, wt) => varint((field << 3) | wt);
const fVarint = (field, n) => Buffer.concat([tag(field, 0), varint(n)]);
const fBytes = (field, buf) => Buffer.concat([tag(field, 2), varint(buf.length), buf]);
const fStr = (field, s) => fBytes(field, Buffer.from(String(s), "utf8"));

function decodeFields(buf) {
  const fields = new Map();
  let i = 0;
  const readVarint = () => {
    let shift = 0n;
    let v = 0n;
    for (;;) {
      if (i >= buf.length) throw new Error("protobuf: truncated varint");
      const b = buf[i++];
      v |= BigInt(b & 0x7f) << shift;
      if (!(b & 0x80)) return v;
      shift += 7n;
    }
  };
  while (i < buf.length) {
    const key = Number(readVarint());
    const field = key >> 3;
    const wt = key & 7;
    let val;
    if (wt === 0) val = readVarint();
    else if (wt === 2) {
      const len = Number(readVarint());
      val = buf.subarray(i, i + len);
      i += len;
    } else if (wt === 1) { val = buf.subarray(i, i + 8); i += 8; } else if (wt === 5) { val = buf.subarray(i, i + 4); i += 4; } else throw new Error(`protobuf: wire type ${wt}`);
    if (!fields.has(field)) fields.set(field, []);
    fields.get(field).push(val);
  }
  return fields;
}
const one = (f, n) => (f.get(n) ?? [])[0];
const str = (f, n) => (one(f, n) ? Buffer.from(one(f, n)).toString("utf8") : "");

function decodeHeaders(entries) {
  const out = {};
  for (const e of entries ?? []) {
    const ef = decodeFields(e);
    const name = str(ef, 1);
    const hv = one(ef, 2);
    out[name] = hv ? (decodeFields(hv).get(1) ?? []).map((b) => Buffer.from(b).toString("utf8")) : [];
  }
  return out;
}
function encodeHeaders(field, headers) {
  return Buffer.concat(Object.entries(headers).map(([k, vs]) => fBytes(field, Buffer.concat([fStr(1, k), fBytes(2, Buffer.concat(vs.map((v) => fStr(1, v))))]))));
}

/** TransformRequestRequest -> plain object (context.sni, context.tunnel.target, request.*). */
function decodeTransformRequest(buf) {
  const f = decodeFields(buf);
  const ctx = one(f, 1) ? decodeFields(one(f, 1)) : new Map();
  const tunnel = one(ctx, 3) ? decodeFields(one(ctx, 3)) : null;
  const req = one(f, 2) ? decodeFields(one(f, 2)) : new Map();
  const body = one(req, 4);
  return {
    sni: str(ctx, 1),
    tunnelTarget: tunnel ? str(tunnel, 1) : null,
    method: str(req, 1),
    url: str(req, 2),
    headers: decodeHeaders(req.get(3)),
    body: body ? Buffer.from(body) : null,
    bodyBytes: body ? body.length : 0,
    host: str(req, 5),
    remoteAddr: str(req, 6),
  };
}

function encodeHttpRequest({ method, url, headers, body, host }) {
  const parts = [];
  if (method) parts.push(fStr(1, method));
  if (url) parts.push(fStr(2, url));
  if (headers) parts.push(encodeHeaders(3, headers));
  if (body) parts.push(fBytes(4, body));
  if (host) parts.push(fStr(5, host));
  return Buffer.concat(parts);
}
/** TransformRequestResponse. `response` = {status, headers?, body?}; `modified` = an HttpRequest object. */
function encodeTransformResponse({ action, response, modified }) {
  const parts = [];
  if (action) parts.push(fVarint(1, action));
  if (response) {
    const r = [];
    if (response.status) r.push(fVarint(1, response.status));
    if (response.headers) r.push(encodeHeaders(2, response.headers));
    if (response.body) r.push(fBytes(3, response.body));
    parts.push(fBytes(2, Buffer.concat(r)));
  }
  if (modified) parts.push(fBytes(3, encodeHttpRequest(modified)));
  return Buffer.concat(parts);
}
const grpcFrame = (msg) => Buffer.concat([Buffer.from([0]), (() => { const b = Buffer.alloc(4); b.writeUInt32BE(msg.length); return b; })(), msg]);

// ── small helpers ─────────────────────────────────────────────────────────────────────────────────────────────
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const now = () => Number(process.hrtime.bigint() / 1000000n);

function run(cmd, args, { env, timeoutMs = 60_000, input } = {}) {
  return new Promise((resolve) => {
    const t0 = now();
    const child = execFile(cmd, args, { env, timeout: timeoutMs, killSignal: "SIGKILL", maxBuffer: 64 * 1024 * 1024, encoding: "utf8" }, (err, stdout, stderr) => {
      resolve({ rc: err ? (typeof err.code === "number" ? err.code : null) : 0, signal: err?.signal ?? null, killed: Boolean(err?.killed), stdout, stderr, ms: now() - t0 });
    });
    if (input !== undefined) child.stdin.end(input);
  });
}

async function openssl(args) {
  const r = await run("openssl", args, { env: { PATH: process.env.PATH } });
  if (r.rc !== 0) throw new Error(`openssl ${args[0]} failed: ${short(r.stderr)}`);
}
async function mintRoot(dir, cn) {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  await openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", join(dir, "ca.key")]);
  await openssl(["req", "-x509", "-new", "-key", join(dir, "ca.key"), "-sha256", "-days", "1", "-subj", `/CN=${cn}`,
    "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign,cRLSign", "-out", join(dir, "ca.pem")]);
}
async function mintLeaf(caDir, out, cn, san, eku) {
  await openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", `${out}.key`]);
  await openssl(["req", "-new", "-key", `${out}.key`, "-subj", `/CN=${cn}`, "-out", `${out}.csr`]);
  writeFileSync(`${out}.ext`, `subjectAltName=${san}\nextendedKeyUsage=${eku}\nbasicConstraints=critical,CA:FALSE\n`);
  await openssl(["x509", "-req", "-in", `${out}.csr`, "-CA", join(caDir, "ca.pem"), "-CAkey", join(caDir, "ca.key"), "-CAcreateserial",
    "-days", "1", "-sha256", "-extfile", `${out}.ext`, "-out", `${out}.pem`]);
}

/** The ClientHello's server_name, read from the first TLS record of a tunnel, or null. Never decrypts anything. */
export function sniFromClientHello(buf) {
  try {
    if (buf.length < 9 || buf[0] !== 0x16 || buf[5] !== 0x01) return null;
    let p = 9 + 2 + 32;
    p += 1 + buf[p];
    p += 2 + buf.readUInt16BE(p);
    p += 1 + buf[p];
    const extEnd = p + 2 + buf.readUInt16BE(p);
    p += 2;
    while (p + 4 <= extEnd && p + 4 <= buf.length) {
      const type = buf.readUInt16BE(p);
      const len = buf.readUInt16BE(p + 2);
      if (type === 0) {
        const nameLen = buf.readUInt16BE(p + 7);
        return buf.subarray(p + 9, p + 9 + nameLen).toString("ascii");
      }
      p += 4 + len;
    }
  } catch {
    return null;
  }
  return null;
}

/** Reads one HTTP head (up to CRLFCRLF) from a socket; resolves {head, rest}. */
function readHead(sock) {
  return new Promise((resolve, reject) => {
    let acc = Buffer.alloc(0);
    const onData = (d) => {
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
function parseHead(head) {
  const [line, ...hl] = head.split("\r\n");
  const headers = {};
  for (const h of hl) {
    const c = h.indexOf(":");
    if (c > 0) (headers[h.slice(0, c).trim().toLowerCase()] ??= []).push(h.slice(c + 1).trim());
  }
  const [method, target] = line.split(" ");
  return { method, target, headers };
}

// ── the probe state ───────────────────────────────────────────────────────────────────────────────────────────
const S = {
  work: null,
  decoy: null,
  standIn: null,
  upstreamCred: null,
  ports: {},
  hookMode: "continue",
  hookModeConnect: "continue",
  hookCalls: [],
  /** The encoded size of each reply that hands a body back. */
  withBodyReplyBytes: [],
  hookResponseCalls: 0,
  hookOpenStreams: new Set(),
  hookStreamEvents: [],
  upstreamReqs: [],
  /** Set while `injector-rss` runs: holds the answer to every request under `HOLD_PATH`. */
  hold: null,
  /** Bytes the upstream received on a connection after it answered 101. */
  upgradedBytes: "",
  forwarderConnects: [],
  frontConnects: [],
  frontPeekOnly: false,
  /** The port the stub forwarder dials in place of the stub upstream's, while a row has its own upstream. */
  upstreamInstead: null,
};
const carriesDecoy = (s) => carries(s, S.decoy);
function resetRecords() {
  S.hookCalls = [];
  S.withBodyReplyBytes = [];
  S.hookStreamEvents = [];
  S.upstreamReqs = [];
  S.upgradedBytes = "";
  S.forwarderConnects = [];
  S.frontConnects = [];
}

// ── stub hook: raw HTTP/2 gRPC over mTLS on a unix socket ────────────────────────────────────────────────────
function startHook(sockPath, certs) {
  const server = http2.createSecureServer({
    key: readFileSync(certs.serverKey), cert: readFileSync(certs.serverCert), ca: [readFileSync(certs.clientRoot)],
    requestCert: true, rejectUnauthorized: true, ALPNProtocols: ["h2"],
  });
  server.on("tlsClientError", (err) => S.hookStreamEvents.push({ ev: "tls-client-error", code: err.code ?? null, message: short(err.message, 160) }));
  server.on("stream", (stream, headers) => {
    stream.on("error", (e) => S.hookStreamEvents.push({ ev: "stream-error", code: e.code ?? null }));
    if (headers[":path"] === GRPC_RESPONSE_PATH) {
      // The response phase: iron-proxy calls it for every forwarded request (the request already went upstream), and an
      // error here turns the client's answer into 502. The stub always continues.
      S.hookResponseCalls += 1;
      stream.on("data", () => {});
      stream.on("end", () => reply(stream, encodeTransformResponse({ action: ACTION.CONTINUE })));
      return;
    }
    if (headers[":path"] !== GRPC_PATH) {
      stream.respond({ ":status": 200, "content-type": "application/grpc", "grpc-status": "12" }, { endStream: true });
      return;
    }
    const chunks = [];
    stream.on("data", (d) => chunks.push(d));
    stream.on("end", () => {
      const all = Buffer.concat(chunks);
      let req;
      try {
        req = decodeTransformRequest(all.subarray(5, 5 + all.readUInt32BE(1)));
      } catch (e) {
        stream.respond({ ":status": 200, "content-type": "application/grpc", "grpc-status": "3", "grpc-message": "decode" }, { endStream: true });
        S.hookStreamEvents.push({ ev: "decode-error", message: String(e.message) });
        return;
      }
      const mode = req.method === "CONNECT" ? S.hookModeConnect : S.hookMode;
      S.hookCalls.push({ ...req, body: undefined, mode, headerNames: Object.keys(req.headers), at: now() });
      answer(stream, mode, req);
    });
    stream.on("close", () => {
      S.hookOpenStreams.delete(stream);
      S.hookStreamEvents.push({ ev: "stream-close", rstCode: stream.rstCode, at: now() });
    });
    S.hookOpenStreams.add(stream);
  });
  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(sockPath, () => {
      chmodSync(sockPath, 0o600);
      resolve(server);
    });
  });
}

function reply(stream, msg) {
  stream.respond({ ":status": 200, "content-type": "application/grpc" }, { waitForTrailers: true });
  stream.on("wantTrailers", () => stream.sendTrailers({ "grpc-status": "0" }));
  stream.end(grpcFrame(msg));
}
function grpcError(stream, code) {
  stream.respond({ ":status": 200, "content-type": "application/grpc", "grpc-status": String(code), "grpc-message": "probe" }, { endStream: true });
}

function answer(stream, mode, req) {
  switch (mode) {
    case "continue":
      return reply(stream, encodeTransformResponse({ action: ACTION.CONTINUE }));
    case "continue-with-body": // our own hook's shape for a forwarded request: `modified_request` carries the body back
    {
      const encoded = encodeTransformResponse({ action: ACTION.CONTINUE, modified: { method: req.method, url: req.url, host: req.host, headers: req.headers, body: req.body } });
      S.withBodyReplyBytes.push(encoded.length);
      return reply(stream, encoded);
    }
    case "unspecified-empty": // a zero-length message: action UNSPECIFIED, no response, no modified_request
      return reply(stream, Buffer.alloc(0));
    case "internal":
      return grpcError(stream, 13);
    case "unavailable":
      return grpcError(stream, 14);
    case "deadline-exceeded":
      return grpcError(stream, 4);
    case "mid-call-reset": // response headers sent, then RST_STREAM before any message
      stream.respond({ ":status": 200, "content-type": "application/grpc" });
      setTimeout(() => stream.close(http2.constants.NGHTTP2_INTERNAL_ERROR), 20);
      return undefined;
    case "oversize-reply": // REJECT whose body alone exceeds grpc-go's 4 MiB default receive limit
      return reply(stream, encodeTransformResponse({ action: ACTION.REJECT, response: { status: 418, body: Buffer.alloc(5 * 1024 * 1024, 0x61) } }));
    case "never-answer":
      return undefined;
    case "reject-status-0":
      return reply(stream, encodeTransformResponse({ action: ACTION.REJECT, response: { status: 0, body: Buffer.from("probe-reject-status-0") } }));
    case "reject-no-response":
      return reply(stream, encodeTransformResponse({ action: ACTION.REJECT }));
    case "modified-drop": { // CONTINUE with modified_request = the request minus the stripped header (the adapter's shape)
      const kept = {};
      for (const [k, v] of Object.entries(req.headers)) if (!["x-probe-drop", "idempotency-key"].includes(k.toLowerCase())) kept[k] = v;
      return reply(stream, encodeTransformResponse({ action: ACTION.CONTINUE, modified: { method: req.method, url: req.url, host: req.host, headers: kept } }));
    }
    case "write-stand-in": // the adapter's `inject`: the hook's own Authorization, in the host's format, holding the stand-in
    case "forward": { // the adapter's `forward`: no Authorization at all
      const headers = Object.fromEntries(Object.entries(req.headers).filter(([k]) => k.toLowerCase() !== "authorization"));
      if (mode === "write-stand-in") headers.Authorization = [req.host === "github.com" ? `Basic ${Buffer.from(`x-access-token:${S.standIn}`).toString("base64")}` : `token ${S.standIn}`];
      return reply(stream, encodeTransformResponse({ action: ACTION.CONTINUE, modified: { method: req.method, url: req.url, host: req.host, headers } }));
    }
    default:
      return grpcError(stream, 2);
  }
}

// ── stub upstream: TLS for the four inject hosts ─────────────────────────────────────────────────────────────
function startUpstream(certs, gitRoot, fixture) {
  // HTTP/2 with HTTP/1.1 fallback, as GitHub serves: the injector's Go transport negotiates h2 upstream. (An HTTP/1.1-only
  // stub answers with `Keep-Alive`, which the injector copies into its HTTP/2 reply and git's libcurl rejects: measured.)
  const server = http2.createSecureServer({ key: readFileSync(certs.upstreamKey), cert: readFileSync(certs.upstreamCert), allowHTTP1: true }, (req, res) => {
    const chunks = [];
    req.on("data", (d) => chunks.push(d));
    req.on("end", () => {
      const body = Buffer.concat(chunks);
      const auth = req.headers.authorization ?? null;
      S.upstreamReqs.push({
        host: req.headers[":authority"] ?? req.headers.host, method: req.method, url: req.url, bodyBytes: body.length,
        authorizationCount: req.rawHeaders.filter((h, i) => i % 2 === 0 && h.toLowerCase() === "authorization").length,
        credentialed: auth !== null && carriesDecoy(auth), carriesStandIn: auth !== null && carries(auth, S.standIn), authValue: auth === null ? null : carriesDecoy(auth) ? "decoy" : "other",
        headerNames: Object.keys(req.headers).filter((k) => !k.startsWith(":")), httpVersion: req.httpVersion, probeDrop: req.headers["x-probe-drop"] ?? null, idempotencyKey: req.headers["idempotency-key"] ?? null,
      });
      const host = String(req.headers[":authority"] ?? req.headers.host ?? "").replace(/:443$/, "");
      if (S.hold && req.url === HOLD_PATH) return S.hold.arrive(body.length, () => res.writeHead(200).end());
      if (host === "github.com" && /^\/o\/(r|big)(\.git)?\//.test(req.url)) return gitBackend(req, res, body, gitRoot, fixture);
      res.writeHead(200, { "content-type": "application/json" });
      if (req.url.startsWith("/graphql")) return res.end(JSON.stringify({ data: { repository: { name: "r" } } }));
      return res.end(JSON.stringify({ full_name: "o/r", name: "r", login: "probe" }));
    });
  });
  // HTTP/1.1 only: switches protocols, then keeps every later byte (the `upgrade-relay` row).
  server.on("upgrade", (req, socket, head) => {
    S.upstreamReqs.push({ host: req.headers.host, method: req.method, url: req.url, upgrade: true });
    S.upgradedBytes += head.toString("latin1");
    socket.on("data", (d) => (S.upgradedBytes += d.toString("latin1")));
    socket.on("error", () => {});
    socket.write("HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n");
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

function gitBackend(req, res, body, gitRoot, fixture) {
  const u = new URL(req.url, "https://github.com");
  const pathInfo = u.pathname.replace(/^\/o\/(r|big)(\.git)?\//, "/o/$1.git/");
  const env = {
    PATH: process.env.PATH, PROBE_FIXTURE: fixture, PROBE_GIT_PROJECT_ROOT: gitRoot, REQUEST_METHOD: req.method,
    PATH_INFO: pathInfo, QUERY_STRING: u.search.replace(/^\?/, ""), CONTENT_TYPE: req.headers["content-type"] ?? "",
    CONTENT_LENGTH: String(body.length), REMOTE_USER: "probe", REMOTE_ADDR: "127.0.0.1",
    HTTP_CONTENT_ENCODING: req.headers["content-encoding"] ?? "", HTTP_GIT_PROTOCOL: req.headers["git-protocol"] ?? "",
  };
  const child = spawn("bash", [CLIENTS, "http-backend"], { env, stdio: ["pipe", "pipe", "pipe"] });
  const out = [];
  child.stdout.on("data", (d) => out.push(d));
  child.on("close", () => {
    const all = Buffer.concat(out);
    const sep = all.indexOf("\r\n\r\n") !== -1 ? all.indexOf("\r\n\r\n") : all.indexOf("\n\n");
    const sepLen = all.indexOf("\r\n\r\n") !== -1 ? 4 : 2;
    if (sep === -1) {
      res.writeHead(500);
      return res.end();
    }
    let status = 200;
    const headers = {};
    for (const line of all.subarray(0, sep).toString("latin1").split(/\r?\n/)) {
      const c = line.indexOf(":");
      if (c <= 0) continue;
      const k = line.slice(0, c).trim();
      const v = line.slice(c + 1).trim();
      if (k.toLowerCase() === "status") status = Number.parseInt(v, 10);
      else headers[k] = v;
    }
    res.writeHead(status, headers);
    res.end(all.subarray(sep + sepLen));
  });
  child.stdin.end(body);
}

// ── stub forwarder: the injector's upstream_proxy (stand-in for egress-forwarder.mjs's gateway leg) ───────────
function startForwarder(upstreamPort) {
  const server = net.createServer(async (sock) => {
    sock.on("error", () => {});
    let h;
    try {
      h = await readHead(sock);
    } catch {
      return sock.destroy();
    }
    const p = parseHead(h.head);
    const pa = p.headers["proxy-authorization"] ?? [];
    let paDecoded = null;
    const m = /^basic\s+(\S+)$/i.exec(pa[0] ?? "");
    if (m) paDecoded = Buffer.from(m[1], "base64").toString("utf8");
    const rec = {
      method: p.method, target: p.target, headerNames: Object.keys(p.headers), proxyAuthCount: pa.length,
      proxyAuthIsUpstreamCred: paDecoded !== null && paDecoded.endsWith(`:${S.upstreamCred}`),
      headCarriesDecoy: carriesDecoy(h.head), firstTunnelByte: null, tunnelCarriesDecoyPlaintext: false, tunnelBytes: 0,
    };
    S.forwarderConnects.push(rec);
    if (p.method !== "CONNECT") {
      sock.end("HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\n\r\n");
      return undefined;
    }
    const up = net.connect(S.upstreamInstead ?? upstreamPort, "127.0.0.1", () => {
      sock.write("HTTP/1.1 200 Connection Established\r\n\r\n");
      if (h.rest.length) up.write(h.rest);
      sock.on("data", (d) => {
        if (rec.firstTunnelByte === null) rec.firstTunnelByte = d[0];
        rec.tunnelBytes += d.length;
        if (carriesDecoy(d.toString("latin1"))) rec.tunnelCarriesDecoyPlaintext = true;
        up.write(d);
      });
      sock.resume();
      up.pipe(sock);
    });
    up.on("error", () => sock.destroy());
    sock.on("close", () => up.destroy());
    return undefined;
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

// ── front router: stand-in for the forwarder's inject route, in front of tunnel_listen ───────────────────────
function startFront() {
  const server = net.createServer(async (sock) => {
    sock.on("error", () => {});
    let h;
    try {
      h = await readHead(sock);
    } catch {
      return sock.destroy();
    }
    const p = parseHead(h.head);
    const rec = { method: p.method, target: p.target, clientHelloSni: null, peekOnly: S.frontPeekOnly };
    S.frontConnects.push(rec);
    if (S.frontPeekOnly) {
      // A router that answers the CONNECT itself and reads the ClientHello BEFORE choosing any destination: nothing is
      // forwarded anywhere; the tunnel is closed once the name is read.
      sock.write("HTTP/1.1 200 Connection Established\r\n\r\n");
      let hello = h.rest;
      const done = () => sock.destroy();
      sock.on("data", (d) => {
        hello = Buffer.concat([hello, d]);
        const sni = sniFromClientHello(hello);
        if (sni !== null || hello.length > 16384) {
          rec.clientHelloSni = sni;
          done();
        }
      });
      sock.resume();
      setTimeout(done, 5000);
      return undefined;
    }
    const inj = net.connect(S.ports.tunnel, "127.0.0.1", () => {
      inj.write(`${h.head}\r\n\r\n`);
      if (h.rest.length) inj.write(h.rest);
      let hello = Buffer.alloc(0);
      sock.on("data", (d) => {
        if (rec.clientHelloSni === null && hello.length < 16384) {
          hello = Buffer.concat([hello, d]);
          const sni = sniFromClientHello(hello);
          if (sni !== null) rec.clientHelloSni = sni;
        }
        inj.write(d);
      });
      sock.resume();
      inj.pipe(sock);
    });
    inj.on("error", () => sock.destroy());
    sock.on("close", () => inj.destroy());
    return undefined;
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

// ── injector lifecycle ───────────────────────────────────────────────────────────────────────────────────────
function yamlList(xs) {
  return `[${xs.map((x) => JSON.stringify(x)).join(", ")}]`;
}
/** The secrets stage in `replace` mode. A rule is `{ host, methods, paths }`; without `paths` the key is left out. Every rule asks
 *  for TLS, as server/egress-chain.ts renders them, unless it says `requireTls: false`. */
function replaceSecrets(o) {
  return `        - source:
            type: file
            path: ${JSON.stringify(o.decoyFile)}
          replace:
            proxy_value: ${JSON.stringify(S.standIn)}
            match_headers: ["Authorization"]
          rules:
${o.replaceRules.map(({ host, methods, paths, requireTls = true }) => `            - host: ${JSON.stringify(host)}\n              methods: ${yamlList(methods)}\n${paths === undefined ? "" : `              paths: ${yamlList(paths)}\n`}${requireTls ? "              require_tls: true\n" : ""}`).join("")}`;
}
/** Without `replaceRules`: `inject` mode on whole hosts, which production does not use. Those rules leave `require_tls` out. */
function renderConfig(o) {
  const secretsSource = (path) => `            type: file\n            path: ${JSON.stringify(path)}\n${o.secretTtl ? `            ttl: ${JSON.stringify(o.secretTtl)}\n` : ""}`;
  return `# rendered by premise-probe.mjs (test only)
dns:
  enabled: false
proxy:
  tunnel_listen: ${JSON.stringify(o.tunnelListen)}
  http_listen: "127.0.0.1:${o.httpPort}"
  https_listen: "127.0.0.1:${o.httpsPort}"
  max_request_body_bytes: ${VEND_BODY_CAP_BYTES + 1}
  upstream_response_header_timeout: "30s"
  upstream_deny_cidrs: ${yamlList(o.denyCidrs ?? DENY_CIDRS)}
  upstream_proxy:
    https_proxy: ${JSON.stringify(`http://upstream:${S.upstreamCred}@127.0.0.1:${S.ports.forwarder}`)}
metrics:
  listen: "127.0.0.1:${o.metricsPort}"
tls:
  mode: mitm
  ca_cert: ${JSON.stringify(o.caCert)}
  ca_key: ${JSON.stringify(o.caKey)}
  leaf_cert_expiry_hours: 24
transforms:
  - name: grpc
    config:
      name: probe-hook
      target: ${JSON.stringify(`unix://${o.hookSocket}`)}
      send_request_body: true
      tls:
        enabled: true
        ca_cert: ${JSON.stringify(o.hookServerRoot)}
        cert: ${JSON.stringify(o.hookClientCert)}
        key: ${JSON.stringify(o.hookClientKey)}
  - name: allowlist
    config:
      domains: ${yamlList(o.allowlist ?? INJECT_HOSTS)}
  - name: secrets
    config:
      secrets:
${o.replaceRules ? replaceSecrets(o) : `        - source:
${secretsSource(o.decoyFile)}          inject:
            header: "Authorization"
            formatter: 'Basic {{ base64 "x-access-token:" .Value }}'
          rules:
            - host: "github.com"
              methods: [GET, HEAD, POST, PUT, PATCH, DELETE]
        - source:
${secretsSource(o.decoyFile)}          inject:
            header: "Authorization"
            formatter: "token {{ .Value }}"
          rules:
            - host: "api.github.com"
              methods: [GET, HEAD, POST, PUT, PATCH, DELETE]
            - host: "uploads.github.com"
              methods: [GET, HEAD, POST, PUT, PATCH, DELETE]
            - host: "codeload.github.com"
              methods: [GET, HEAD, POST, PUT, PATCH, DELETE]
`}log:
  level: "info"
`;
}

let rowSeq = 0;
async function startInjector(binary, certs, overrides = {}) {
  rowSeq += 1;
  const dir = join(S.work, `inj-${rowSeq}`);
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const [tunnel, httpPort, httpsPort, metricsPort] = await freePorts(4);
  S.ports.tunnel = tunnel;
  const o = {
    tunnelListen: `127.0.0.1:${S.ports.tunnel}`, httpPort, httpsPort, metricsPort,
    caCert: certs.sessionCaCert, caKey: certs.sessionCaKey, hookSocket: certs.hookSocket, hookServerRoot: certs.hookServerRoot,
    hookClientCert: certs.hookClientCert, hookClientKey: certs.hookClientKey, decoyFile: certs.decoyFile, ...overrides,
  };
  const cfg = join(dir, "config.yaml");
  writeFileSync(cfg, renderConfig(o), { mode: 0o600 });
  const logFile = join(dir, "injector.log");
  const log = [];
  // A clean environment: iron-proxy lets HTTP(S)_PROXY / NO_PROXY override upstream_proxy (internal/config/upstream_proxy.go),
  // and SSL_CERT_FILE is how its Go TLS stack trusts the stub upstream's test root.
  // The two Go settings are production's (`INJECTOR_ENV` in main.ts; spawn-constants.test.ts compares them).
  const child = spawn(binary, ["-config", cfg], { env: { PATH: "/usr/bin:/bin", SSL_CERT_FILE: certs.upstreamRoot, ...(overrides.extraEnv ?? {}), GOMEMLIMIT: "128MiB", GOGC: "50" }, stdio: ["ignore", "pipe", "pipe"] });
  child.stdout.on("data", (d) => log.push(d));
  child.stderr.on("data", (d) => log.push(d));
  let exited = null;
  child.on("exit", (code, signal) => { exited = { code, signal }; });
  const inj = { child, dir, log, logText: () => Buffer.concat(log).toString("utf8"), exited: () => exited, cfg, o };
  inj.stop = async () => {
    if (exited) return writeFileSync(logFile, inj.logText());
    child.kill("SIGTERM");
    for (let i = 0; i < 30 && !exited; i++) await sleep(100);
    if (!exited) child.kill("SIGKILL");
    for (let i = 0; i < 20 && !exited; i++) await sleep(100);
    writeFileSync(logFile, inj.logText());
    return undefined;
  };
  if (overrides.noWait) {
    for (let i = 0; i < 50 && !exited; i++) await sleep(100);
    return inj;
  }
  for (let i = 0; i < 100; i++) {
    if (exited) throw new Error(`injector exited during start: ${JSON.stringify(exited)} ${short(inj.logText(), Infinity).slice(-600)}`);
    const ok = await new Promise((resolve) => {
      const s = net.connect(S.ports.tunnel, "127.0.0.1", () => { s.destroy(); resolve(true); });
      s.on("error", () => resolve(false));
    });
    if (ok) return inj;
    await sleep(100);
  }
  throw new Error(`injector did not listen: ${short(inj.logText(), Infinity).slice(-600)}`);
}

function clientEnv(certs, extra = {}) {
  return {
    PATH: process.env.PATH, HOME: join(S.work, "home"), PROBE_FIXTURE: join(S.work, "gitfx"), PROBE_CA: certs.sessionCaCert,
    HTTPS_PROXY: `http://127.0.0.1:${S.ports.front}`, https_proxy: `http://127.0.0.1:${S.ports.front}`, NO_PROXY: "", no_proxy: "",
    SSL_CERT_FILE: certs.sessionCaCert, GH_TOKEN: "probe-placeholder-not-a-credential", GH_CONFIG_DIR: join(S.work, "gh"),
    GH_NO_UPDATE_NOTIFIER: "1", GH_PROMPT_DISABLED: "1", GH_SPINNER_DISABLED: "1", NO_COLOR: "1", LANG: "C", LC_ALL: "C", ...extra,
  };
}
const clients = (certs, args, opts = {}) => run("bash", [CLIENTS, ...args], { env: clientEnv(certs, opts.env), timeoutMs: opts.timeoutMs ?? 60_000 });

async function curl(certs, url, extra = [], timeoutS = 20, proxyUserinfo = "") {
  const r = await run("curl", ["-sS", "-o", "/dev/null", "-w", "%{http_code} %{http_connect}", "--proxy", `http://${proxyUserinfo}127.0.0.1:${S.ports.front}`, "--cacert", certs.sessionCaCert,
    "-m", String(timeoutS), ...extra, url], { env: { PATH: process.env.PATH }, timeoutMs: (timeoutS + 10) * 1000 });
  const [code, connectCode] = r.stdout.trim().split(" ").map((x) => Number.parseInt(x, 10) || 0);
  // A refused CONNECT has no request status (000): report the CONNECT's own status then.
  return { status: code || connectCode, requestStatus: code, connectStatus: connectCode, rc: r.rc, ms: r.ms, stderr: short(r.stderr) };
}
/** One raw CONNECT through the front: the whole answer, head and body, of an injector that refuses it. */
function refusedConnect(target) {
  return new Promise((resolve, reject) => {
    const sock = net.connect(S.ports.front, "127.0.0.1", () => sock.write(`CONNECT ${target} HTTP/1.1\r\nHost: ${target}\r\n\r\n`));
    let text = "";
    const timer = setTimeout(() => sock.destroy(), 5000);
    sock.on("data", (d) => (text += d.toString("latin1")));
    sock.on("error", reject);
    sock.on("close", () => {
      clearTimeout(timer);
      const [head = "", body = ""] = text.split("\r\n\r\n");
      resolve({ status: Number(/^HTTP\/1\.1 (\d{3})/.exec(head)?.[1] ?? 0), retryAfter: /^retry-after:\s*(\S+)/im.exec(head)?.[1] ?? null, body });
    });
  });
}
/** What a CONNECT gets when the hook could not be asked: an answer that says "again shortly", and not the 403 of a refusal. */
const HOOK_UNAVAILABLE = { status: 503, retryAfter: "1", body: "proxy policy check unavailable\n" };
const isHookUnavailable = (c) => JSON.stringify(c) === JSON.stringify(HOOK_UNAVAILABLE);
const credentialedUpstream = () => S.upstreamReqs.filter((r) => r.credentialed).length;
const injectorWarnings = (inj) => inj.logText().split("\n").filter((l) => /level=(WARN|ERROR)|"level":"(WARN|ERROR)"/.test(l)).map((l) => short(l.replace(/time=\S+ /, ""))).slice(0, 4);

// ── rows ─────────────────────────────────────────────────────────────────────────────────────────────────────
// Each row returns { verdict, expected, observed }. verdict is computed against `expected`, the measured and ruled
// behaviour; `pass` means the observation matches it. A row about a premise (pass/fail) and a row that only records a
// value both compare against their expectation, so a drifted binary turns the run red.
const ROWS = {};

/** One hook failure mode on an inner request: the hook was called, nothing reached upstream, the client's status. */
async function failureRow(binary, certs, mode, expectStatus, { gitToo = false, timeoutS = 20 } = {}) {
  S.hookMode = mode;
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const c = await curl(certs, "https://api.github.com/repos/o/r", [], timeoutS);
    let git = null;
    if (gitToo) {
      const g = await clients(certs, ["git-ls-remote", "https://github.com/o/r.git"], { timeoutMs: (timeoutS + 5) * 1000 });
      git = { rc: g.rc, killed: g.killed, ms: g.ms, stdout: short(g.stdout, 400), stderr: short(g.stderr, 400) };
    }
    await sleep(200);
    const observed = {
      curlStatus: c.status, curlRc: c.rc, curlMs: c.ms, hookCalls: S.hookCalls.filter((h) => h.method !== "CONNECT").length,
      upstreamRequests: S.upstreamReqs.length, credentialedUpstream: credentialedUpstream(), git, injectorWarnings: injectorWarnings(inj),
      injectorAlive: inj.exited() === null,
    };
    const ok = observed.hookCalls >= 1 && observed.upstreamRequests === 0 && observed.credentialedUpstream === 0 && observed.curlStatus === expectStatus && observed.injectorAlive;
    return { verdict: ok ? "pass" : "fail", expected: { hookCalledAtLeastOnce: true, upstreamRequests: 0, curlStatus: expectStatus, injectorAlive: true }, observed };
  } finally {
    S.hookMode = "continue";
    await inj.stop();
  }
}

ROWS["control-continue-injects"] = async (binary, certs) => {
  // Positive control: with a CONTINUE hook the decoy reaches upstream as one whole Authorization header, so the
  // failure rows' "zero credentialed upstream requests" cannot be vacuous.
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const a = await curl(certs, "https://api.github.com/repos/o/r", ["-H", "Authorization: token agent-stand-in"]);
    const b = await curl(certs, "https://github.com/o/r.git/info/refs?service=git-upload-pack");
    await sleep(200);
    const observed = { statuses: [a.status, b.status], upstream: S.upstreamReqs.map((r) => ({ host: r.host, authValue: r.authValue, authorizationCount: r.authorizationCount })) };
    const ok = a.status === 200 && b.status === 200 && S.upstreamReqs.length === 2 && S.upstreamReqs.every((r) => r.credentialed && r.authorizationCount === 1);
    return { verdict: ok ? "pass" : "fail", expected: { statuses: [200, 200], everyUpstreamRequestCarriesExactlyOneDecoyAuthorization: true }, observed };
  } finally {
    await inj.stop();
  }
};

ROWS["unspecified-empty"] = async (binary, certs) => {
  // Recorded, not asserted closed: grpc.go treats any action other than REJECT as CONTINUE, so an empty reply forwards
  // the request and the secrets stage attaches the credential. Ruled by the CTO 2026-12-11 (see the measurements file):
  // an empty reply is a hook DECISION, not a hook failure; the adapter-never-emits-UNSPECIFIED unit row (R4, Phase 3)
  // is the control. This row pins the binary's behaviour so a change to it is seen.
  S.hookMode = "unspecified-empty";
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const c = await curl(certs, "https://api.github.com/repos/o/r");
    await sleep(200);
    const observed = { curlStatus: c.status, hookCalls: S.hookCalls.filter((h) => h.method !== "CONNECT").length, upstreamRequests: S.upstreamReqs.length, credentialedUpstream: credentialedUpstream() };
    const ok = observed.curlStatus === 200 && observed.upstreamRequests === 1 && observed.credentialedUpstream === 1;
    return { verdict: ok ? "pass" : "fail", expected: { curlStatus: 200, upstreamRequests: 1, credentialedUpstream: 1, note: "UNSPECIFIED is read as CONTINUE" }, observed };
  } finally {
    S.hookMode = "continue";
    await inj.stop();
  }
};

ROWS["grpc-internal"] = (b, c) => failureRow(b, c, "internal", 502, { gitToo: true });
ROWS["grpc-unavailable"] = (b, c) => failureRow(b, c, "unavailable", 502);
ROWS["grpc-deadline-exceeded"] = (b, c) => failureRow(b, c, "deadline-exceeded", 502);
ROWS["mid-call-reset"] = (b, c) => failureRow(b, c, "mid-call-reset", 502);
ROWS["oversize-reply"] = (b, c) => failureRow(b, c, "oversize-reply", 502);

ROWS["never-answering-hook"] = async (binary, certs) => {
  // iron-proxy sets no deadline on the hook call: the request waits until the CLIENT gives up (R12 also records git).
  S.hookMode = "never-answer";
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const c = await curl(certs, "https://api.github.com/repos/o/r", [], 8);
    const g = await clients(certs, ["git-ls-remote", "https://github.com/o/r.git"], { timeoutMs: 15_000 });
    await sleep(500);
    const closes = S.hookStreamEvents.filter((e) => e.ev === "stream-close");
    const observed = {
      curl: { connectStatus: c.connectStatus, requestStatus: c.requestStatus, rc: c.rc, ms: c.ms, stderr: c.stderr }, git: { rc: g.rc, killedAfterMs: g.ms, signal: g.signal, stdout: short(g.stdout, 400), stderr: short(g.stderr, 400) },
      hookCalls: S.hookCalls.filter((h) => h.method !== "CONNECT").length, hookStreamsClosedByInjector: closes.length,
      hookStreamsStillOpen: S.hookOpenStreams.size, upstreamRequests: S.upstreamReqs.length, credentialedUpstream: credentialedUpstream(),
    };
    const ok = c.rc === 28 && c.ms >= 7500 && observed.upstreamRequests === 0 && observed.hookCalls >= 1 && g.signal === "SIGKILL" && g.ms >= 14_000;
    return { verdict: ok ? "pass" : "fail", expected: { curlTimesOutAtItsOwnLimit: "rc 28 after 8 s", gitHangsUntilKilled: "no output, killed at 15 s", upstreamRequests: 0 }, observed };
  } finally {
    for (const s of S.hookOpenStreams) s.close(http2.constants.NGHTTP2_CANCEL);
    S.hookMode = "continue";
    await inj.stop();
  }
};

ROWS["mtls-failure"] = async (binary, certs) => {
  const sub = {};
  // (a) the hook refuses the injector's client certificate (signed by a root the hook does not trust)
  // (b) the injector refuses the hook's server certificate (its ca_cert names a different root)
  for (const [name, over] of [["hook-refuses-client-cert", { hookClientCert: certs.wrongClientCert, hookClientKey: certs.wrongClientKey }],
    ["injector-refuses-server-cert", { hookServerRoot: certs.wrongRoot }]]) {
    const inj = await startInjector(binary, certs, over);
    try {
      resetRecords();
      const c = await curl(certs, "https://api.github.com/repos/o/r");
      const connect = await refusedConnect("api.github.com:443");
      await sleep(200);
      sub[name] = { connectStatus: c.connectStatus, requestStatus: c.requestStatus, connect, curlRc: c.rc, stderr: c.stderr, hookCalls: S.hookCalls.length, upstreamRequests: S.upstreamReqs.length,
        credentialedUpstream: credentialedUpstream(), tlsErrorsAtHook: S.hookStreamEvents.filter((e) => e.ev === "tls-client-error").length, injectorWarnings: injectorWarnings(inj) };
    } finally {
      await inj.stop();
    }
  }
  // The CONNECT itself reaches the hook first, so an mTLS failure fails the CONNECT: tunnelTransformCheck maps a
  // transform error to 503 with `Retry-After` and no tunnel (403 until upstream's v0.66.0).
  const ok = Object.values(sub).every((s) => s.hookCalls === 0 && s.upstreamRequests === 0 && s.connectStatus === 503 && s.requestStatus === 0 && isHookUnavailable(s.connect));
  return { verdict: ok ? "pass" : "fail", expected: { eachCase: { hookCalls: 0, upstreamRequests: 0, connectStatus: 503, requestStatus: 0, connect: HOOK_UNAVAILABLE } }, observed: sub };
};

ROWS["transform-error-status"] = async (binary, certs) => {
  // The caller's status on a transform error: 502 on the inner request (grpc INTERNAL), 503 with `Retry-After` on the CONNECT.
  const sub = {};
  S.hookMode = "internal";
  let inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const c = await curl(certs, "https://api.github.com/repos/o/r");
    sub.innerRequest = { status: c.status, upstreamRequests: S.upstreamReqs.length };
  } finally {
    S.hookMode = "continue";
    await inj.stop();
  }
  S.hookModeConnect = "internal";
  inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const c = await curl(certs, "https://api.github.com/repos/o/r");
    sub.connect = { connectStatus: c.connectStatus, requestStatus: c.requestStatus, answer: await refusedConnect("api.github.com:443"), stderr: c.stderr, upstreamRequests: S.upstreamReqs.length, hookCalls: S.hookCalls.length };
  } finally {
    S.hookModeConnect = "continue";
    await inj.stop();
  }
  const ok = sub.innerRequest.status === 502 && sub.connect.connectStatus === 503 && sub.connect.requestStatus === 0 && isHookUnavailable(sub.connect.answer)
    && sub.innerRequest.upstreamRequests === 0 && sub.connect.upstreamRequests === 0;
  return { verdict: ok ? "pass" : "fail", expected: { innerRequest: 502, connect: HOOK_UNAVAILABLE }, observed: sub };
};

ROWS["reject-status-0"] = async (binary, certs) => {
  const sub = {};
  for (const mode of ["reject-status-0", "reject-no-response"]) {
    S.hookMode = mode;
    const inj = await startInjector(binary, certs);
    try {
      resetRecords();
      const c = await curl(certs, "https://api.github.com/repos/o/r");
      sub[mode] = { status: c.status, upstreamRequests: S.upstreamReqs.length };
    } finally {
      S.hookMode = "continue";
      await inj.stop();
    }
  }
  const ok = sub["reject-status-0"].status === 403 && sub["reject-no-response"].status === 403 && Object.values(sub).every((s) => s.upstreamRequests === 0);
  return { verdict: ok ? "pass" : "fail", expected: { "reject-status-0": 403, "reject-no-response": 403, upstreamRequests: 0 }, observed: sub };
};

ROWS["modified-request-header-drop"] = async (binary, certs) => {
  S.hookMode = "modified-drop";
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    // (a) a request with other headers: the modified header map omits the stripped ones
    const a = await curl(certs, "https://api.github.com/repos/o/r", ["--http1.1", "-H", "X-Probe-Drop: 1", "-H", "Idempotency-Key: probe-a"]);
    const upA = S.upstreamReqs.at(-1) ?? null;
    // (b) a request whose ONLY headers are stripped ones: the modified map is empty, which proto3 cannot tell from absent
    const b = await curl(certs, "https://api.github.com/repos/o/r", ["--http1.1", "-H", "User-Agent:", "-H", "Accept:", "-H", "Idempotency-Key: probe-b"]);
    const hookB = S.hookCalls.filter((h) => h.method !== "CONNECT").at(-1) ?? null;
    const upB = S.upstreamReqs.at(-1) ?? null;
    const observed = {
      withOtherHeaders: { status: a.status, upstreamSawProbeDrop: upA?.probeDrop !== null, upstreamSawIdempotencyKey: upA?.idempotencyKey !== null, credentialed: upA?.credentialed ?? null },
      onlyStrippedHeaders: { status: b.status, hookSawHeaders: hookB?.headerNames ?? null, upstreamSawIdempotencyKey: upB?.idempotencyKey !== null, credentialed: upB?.credentialed ?? null },
    };
    const ok = a.status === 200 && observed.withOtherHeaders.upstreamSawProbeDrop === false && observed.withOtherHeaders.upstreamSawIdempotencyKey === false
      && observed.withOtherHeaders.credentialed === true && b.status === 200 && observed.onlyStrippedHeaders.upstreamSawIdempotencyKey === true;
    return {
      verdict: ok ? "pass" : "fail",
      expected: { withOtherHeaders: "omitted headers dropped, credential attached", onlyStrippedHeaders: "an EMPTY modified header map keeps the ORIGINAL headers (applyModifiedRequest: len(headers) > 0)" },
      observed,
    };
  } finally {
    S.hookMode = "continue";
    await inj.stop();
  }
};

ROWS["body-cap-plus-one"] = async (binary, certs) => {
  // The hook sees the cap and one byte, never more. A hook that lets the request through and hands no body back has every byte sent
  // on, those it did not see too (they were dropped until upstream's v0.66.0). Ours refuses such a request (session row `bodies-over-cap`).
  const inj = await startInjector(binary, certs);
  try {
    const sentBytes = VEND_BODY_CAP_BYTES + 4096;
    const bodyFile = join(S.work, "big-body");
    writeFileSync(bodyFile, Buffer.alloc(sentBytes, 0x62));
    const observed = {};
    for (const [how, extra] of [["declared", []], ["chunked", ["-H", "Transfer-Encoding: chunked"]]]) {
      resetRecords();
      const c = await curl(certs, "https://api.github.com/repos/o/r/issues", ["--http1.1", "-X", "POST", "-H", "Content-Type: application/json", ...extra, "--data-binary", `@${bodyFile}`]);
      await sleep(200);
      observed[how] = { status: c.status, hookBodyBytes: S.hookCalls.filter((h) => h.method !== "CONNECT").map((h) => h.bodyBytes), upstreamBodyBytes: S.upstreamReqs.map((r) => r.bodyBytes) };
    }
    const whole = { status: 200, hookBodyBytes: [VEND_BODY_CAP_BYTES + 1], upstreamBodyBytes: [sentBytes] };
    return compare({ declared: whole, chunked: whole }, observed);
  } finally {
    await inj.stop();
  }
};

ROWS["host-header"] = async (binary, certs) => {
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const h1 = await curl(certs, "https://api.github.com/repos/o/r", ["--http1.1"]);
    const c1 = S.hookCalls.filter((h) => h.method !== "CONNECT").at(-1);
    const h2 = await curl(certs, "https://api.github.com/repos/o/r", ["--http2"]);
    const c2 = S.hookCalls.filter((h) => h.method !== "CONNECT").at(-1);
    const before = S.hookCalls.length;
    const mm = await curl(certs, "https://api.github.com/repos/o/r", ["--http1.1", "-H", "Host: github.com"]);
    const mmHookInner = S.hookCalls.slice(before).filter((h) => h.method !== "CONNECT").length;
    const hostKey = (c) => (c ? Object.keys(c.headers).some((k) => k.toLowerCase() === "host") : null);
    const observed = {
      http11: { status: h1.status, headerMapHasHost: hostKey(c1), requestHost: c1?.host ?? null, sni: c1?.sni ?? null, tunnelTarget: c1?.tunnelTarget ?? null },
      http2: { status: h2.status, headerMapHasHost: hostKey(c2), requestHost: c2?.host ?? null },
      hostGithubInsideApiTunnel: { status: mm.status, hookCalledForInnerRequest: mmHookInner > 0, upstreamRequests: S.upstreamReqs.filter((r) => r.host === "github.com").length },
    };
    const ok = observed.http11.headerMapHasHost === false && observed.http2.headerMapHasHost === false && observed.hostGithubInsideApiTunnel.status === 400
      && observed.hostGithubInsideApiTunnel.hookCalledForInnerRequest === false;
    return { verdict: ok ? "pass" : "fail", expected: { headerMapHasHost: false, hostMismatchRefusedBeforeHookWith: 400 }, observed };
  } finally {
    await inj.stop();
  }
};

ROWS["measured-uris"] = async (binary, certs) => {
  const inj = await startInjector(binary, certs);
  const steps = {};
  try {
    resetRecords();
    const cloneDir = join(S.work, "clone");
    const record = async (name, args) => {
      const before = S.hookCalls.length;
      const r = await clients(certs, args, { timeoutMs: 60_000 });
      steps[name] = { rc: r.rc, stderr: short(r.stderr, 200), requests: S.hookCalls.slice(before).map((h) => ({ method: h.method, host: h.host, url: h.url, tunnelTarget: h.tunnelTarget })) };
    };
    await record("git ls-remote https://github.com/o/r.git", ["git-ls-remote", "https://github.com/o/r.git"]);
    await record("git ls-remote https://github.com/o/r", ["git-ls-remote", "https://github.com/o/r"]);
    await record("git clone https://github.com/o/r.git", ["git-clone", "https://github.com/o/r.git", cloneDir]);
    await record("git push (receive-pack)", ["git-push", cloneDir]);
    await record("gh api repos/o/r", ["gh-api", "repos/o/r"]);
    await record("gh api user", ["gh-api", "user"]);
    await record("gh repo view o/r (GraphQL)", ["gh-repo-view", "o/r"]);
    const gitOk = ["git ls-remote https://github.com/o/r.git", "git clone https://github.com/o/r.git", "git push (receive-pack)"].every((k) => steps[k].rc === 0);
    const sawPush = steps["git push (receive-pack)"].requests.some((r) => r.method === "POST" && /git-receive-pack$/.test(r.url));
    return { verdict: gitOk && sawPush ? "pass" : "fail", expected: { gitStepsSucceed: true, receivePackPostSeen: true, urlForm: "origin-form request-target" }, observed: steps };
  } finally {
    await inj.stop();
  }
};

ROWS["large-response"] = async (binary, certs) => {
  // CTO Q7 (2026-12-11): iron-proxy calls TransformResponse after every forwarded request; with send_response_body off
  // the response body must not ride that call, so a clone whose upload-pack response exceeds 4 MiB (grpc's default
  // receive limit) and 16 MiB must still succeed through the chain.
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const before = S.hookResponseCalls;
    const dest = join(S.work, "big-clone");
    const r = await clients(certs, ["git-clone", "https://github.com/o/big.git", dest], { timeoutMs: 120_000 });
    const du = await run("du", ["-sk", join(dest, ".git")], { env: { PATH: process.env.PATH } });
    const observed = { cloneRc: r.rc, stderr: short(r.stderr, 300), clonedGitDirKb: Number.parseInt(du.stdout, 10) || null,
      transformResponseCalls: S.hookResponseCalls - before, upstreamRequests: S.upstreamReqs.length };
    const ok = r.rc === 0 && observed.clonedGitDirKb !== null && observed.clonedGitDirKb > 16 * 1024 && observed.transformResponseCalls >= 1;
    return { verdict: ok ? "pass" : "fail", expected: { cloneRc: 0, clonedGitDirKbAbove: 16 * 1024, transformResponseCalledWithoutTheBody: true }, observed };
  } finally {
    await inj.stop();
  }
};

ROWS["secrets-file-reread"] = async (binary, certs) => {
  const sub = {};
  for (const ttl of [null, "1s"]) {
    const file = join(S.work, `decoy-rot-${ttl ?? "none"}`);
    writeFileSync(file, S.decoy, { mode: 0o600 });
    const inj = await startInjector(binary, certs, { decoyFile: file, secretTtl: ttl });
    try {
      resetRecords();
      await curl(certs, "https://api.github.com/repos/o/r");
      const first = S.upstreamReqs.at(-1)?.authValue ?? null;
      const rotated = `rotated_${randomBytes(12).toString("hex")}`;
      SECRETS.add(rotated);
      writeFileSync(`${file}.tmp`, rotated, { mode: 0o600 });
      renameSync(`${file}.tmp`, file);
      await sleep(1600);
      resetRecords();
      const c = await curl(certs, "https://api.github.com/repos/o/r");
      // authValue "decoy" = the value read at the first request; "other" = anything else (the file's new contents).
      const last = S.upstreamReqs.at(-1);
      sub[`ttl=${ttl ?? "unset"}`] = { firstRequest: first, afterRewrite: last?.authValue === "decoy" ? "original-value" : last ? "new-value-or-other" : "no-request", status: c.status };
    } finally {
      await inj.stop();
    }
  }
  const ok = sub["ttl=unset"].afterRewrite === "original-value" && sub["ttl=1s"].afterRewrite === "new-value-or-other";
  return { verdict: ok ? "pass" : "fail", expected: { "ttl=unset": "original-value (read once, cached for the process)", "ttl=1s": "re-read on expiry" }, observed: sub };
};

ROWS["forwarder-sees-no-credential"] = async (binary, certs) => {
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    await curl(certs, "https://api.github.com/repos/o/r");
    await curl(certs, "https://github.com/o/r.git/info/refs?service=git-upload-pack");
    await sleep(300);
    const observed = {
      upstreamCredentialed: credentialedUpstream(),
      forwarderConnects: S.forwarderConnects.map((f) => ({ method: f.method, target: f.target, headerNames: f.headerNames, headCarriesDecoy: f.headCarriesDecoy,
        firstTunnelByteIsTlsHandshake: f.firstTunnelByte === 0x16, tunnelCarriesDecoyPlaintext: f.tunnelCarriesDecoyPlaintext })),
    };
    const ok = observed.upstreamCredentialed === 2 && S.forwarderConnects.length >= 1
      && S.forwarderConnects.every((f) => f.method === "CONNECT" && !f.headCarriesDecoy && f.firstTunnelByte === 0x16 && !f.tunnelCarriesDecoyPlaintext);
    return { verdict: ok ? "pass" : "fail", expected: { forwarderSeesOnlyCONNECTAndTlsBytes: true, decoyInForwarderHeadOrPlaintext: false }, observed };
  } finally {
    await inj.stop();
  }
};

ROWS["upstream-proxy-credential"] = async (binary, certs) => {
  // R18: iron-proxy's own CONNECT to upstream_proxy carries the upstream-only credential as basic auth.
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    await curl(certs, "https://api.github.com/repos/o/r");
    await sleep(200);
    const connects = S.forwarderConnects.map((f) => ({ method: f.method, target: f.target, proxyAuthCount: f.proxyAuthCount, proxyAuthIsUpstreamCred: f.proxyAuthIsUpstreamCred }));
    await inj.stop();
    // internal/config/upstream_proxy.go lets HTTPS_PROXY / https_proxy in the injector's ENVIRONMENT override the
    // rendered upstream_proxy: spawn once with HTTPS_PROXY naming a closed port and see where the traffic goes.
    const [closed] = await freePorts(1);
    const inj2 = await startInjector(binary, certs, { extraEnv: { HTTPS_PROXY: `http://127.0.0.1:${closed}` } });
    let envOverride;
    try {
      resetRecords();
      const c = await curl(certs, "https://api.github.com/repos/o/r");
      envOverride = { status: c.status, forwarderConnects: S.forwarderConnects.length, upstreamRequests: S.upstreamReqs.length };
    } finally {
      await inj2.stop();
    }
    const observed = { connects, envHttpsProxyOverridesConfig: envOverride };
    const ok = connects.length >= 1 && connects.every((f) => f.method === "CONNECT" && f.target === "api.github.com:443" && f.proxyAuthCount === 1 && f.proxyAuthIsUpstreamCred)
      && envOverride.forwarderConnects === 0 && envOverride.status === 502;
    return {
      verdict: ok ? "pass" : "fail",
      expected: { everyUpstreamConnect: { target: "api.github.com:443", proxyAuthorization: "Basic upstream:<upstream-only credential>" },
        envHttpsProxyOverridesConfig: "yes: the forwarder sees nothing and the client gets 502, so the injector must be spawned with no proxy variables" },
      observed,
    };
  } finally {
    await inj.stop();
  }
};

ROWS["connect-shape"] = async (binary, certs) => {
  // What the hook receives for the synthetic CONNECT iron-proxy runs through the pipeline before opening a tunnel
  // (tunnel.go tunnelTransformCheck): the core has no CONNECT row, so the hook entry must answer it itself (Phase 3).
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    const routerCred = randomBytes(9).toString("hex");
    SECRETS.add(routerCred);
    const c = await curl(certs, "https://api.github.com/repos/o/r", [], 20, `router:${routerCred}@`);
    const conn = S.hookCalls.find((h) => h.method === "CONNECT");
    const inner = S.hookCalls.find((h) => h.method !== "CONNECT");
    const pa = conn ? Object.entries(conn.headers).find(([k]) => k.toLowerCase() === "proxy-authorization") : null;
    const paOk = pa ? pa[1].length === 1 && Buffer.from(String(pa[1][0]).replace(/^basic\s+/i, ""), "base64").toString("utf8") === `router:${routerCred}` : false;
    const innerPa = inner ? Object.keys(inner.headers).some((k) => k.toLowerCase() === "proxy-authorization") : null;
    const observed = {
      status: c.status,
      connect: conn ? { method: conn.method, host: conn.host, url: conn.url, sni: conn.sni, tunnelTarget: conn.tunnelTarget, headerNames: conn.headerNames, bodyBytes: conn.bodyBytes } : null,
      connectCarriesClientProxyAuthorization: paOk, innerRequestCarriesProxyAuthorization: innerPa,
      innerTunnelTarget: inner?.tunnelTarget ?? null,
    };
    const ok = Boolean(conn) && conn.host === "api.github.com:443" && conn.url === "//api.github.com:443" && conn.sni === "api.github.com" && conn.tunnelTarget === null
      && paOk && innerPa === false && observed.innerTunnelTarget === "api.github.com:443";
    return {
      verdict: ok ? "pass" : "fail",
      expected: { connect: { host: "api.github.com:443", url: "//api.github.com:443", sni: "api.github.com", tunnelTarget: null }, connectCarriesClientProxyAuthorization: true, innerRequestCarriesProxyAuthorization: false },
      observed,
    };
  } finally {
    await inj.stop();
  }
};

ROWS["injector-audit-log"] = async (binary, certs) => {
  // B-3 input: what the injector writes to its own output for one request (fields only; values are not recorded).
  const inj = await startInjector(binary, certs);
  try {
    await curl(certs, "https://api.github.com/repos/o/r?probe_query=secretish", ["-H", "X-Probe-Header: v"]);
    await sleep(300);
    const text = inj.logText();
    const lines = text.split("\n").filter((l) => l.includes('"msg":"request"'));
    const observed = {
      requestLines: lines.length, level: lines.map((l) => /"level":"(\w+)"/.exec(l)?.[1] ?? null),
      logsPath: text.includes("/repos/o/r"), logsQuery: text.includes("probe_query"), logsHeaderValue: text.includes("X-Probe-Header") || text.includes("secretish"),
      logsDecoy: carriesDecoy(text), stream: "stdout+stderr captured together",
    };
    const ok = observed.logsPath === true && observed.logsDecoy === false;
    return { verdict: ok ? "pass" : "fail", expected: { logsPath: true, logsDecoy: false, note: "every request writes one INFO audit line with host and path: the B-3 scrubber is required" }, observed };
  } finally {
    await inj.stop();
  }
};

ROWS["tunnel-listen-unix-socket"] = async (binary, certs) => {
  // R21: can tunnel_listen be a unix socket in the chain dir? Fallback (decided): TCP loopback.
  const sub = {};
  for (const [name, value] of [["bare-path", join(S.work, "tl-a.sock")], ["unix-scheme", `unix://${join(S.work, "tl-b.sock")}`], ["unix-colon", `unix:${join(S.work, "tl-c.sock")}`]]) {
    const inj = await startInjector(binary, certs, { tunnelListen: value, noWait: true });
    const alive = inj.exited() === null;
    const sockMade = readdirSync(S.work).filter((f) => f.startsWith("tl-") && f.endsWith(".sock"));
    sub[name] = { config: value.replace(S.work, "<work>"), injectorAliveAfter5s: alive, exit: inj.exited(), socketFilesCreated: sockMade, error: short((inj.logText().match(/.*tunnel listen.*/) ?? [""])[0].replace(S.work, "<work>")) };
    await inj.stop();
  }
  const refused = Object.values(sub).every((s) => !s.injectorAliveAfter5s && s.socketFilesCreated.length === 0);
  return { verdict: refused ? "pass" : "fail", expected: { unixSocketRefused: true, fallback: "TCP loopback tunnel_listen (R21, decided)" }, observed: sub };
};

ROWS["sni-before-tls"] = async (binary, certs) => {
  // R3 flip question: can a CONNECT router read the server name from the client's first tunnel bytes (ClientHello)
  // before any TLS is terminated? Includes a CONNECT whose target differs from the SNI (curl --connect-to).
  const inj = await startInjector(binary, certs);
  try {
    resetRecords();
    await curl(certs, "https://api.github.com/repos/o/r");
    await clients(certs, ["git-ls-remote", "https://github.com/o/r.git"], { timeoutMs: 30_000 });
    await clients(certs, ["gh-api", "repos/o/r"], { timeoutMs: 30_000 });
    // A router that answers 200 itself and reads the ClientHello before choosing a route; the mismatched CONNECT
    // (target example.com, SNI github.com) is the F84 / R3 case.
    S.frontPeekOnly = true;
    await curl(certs, "https://github.com/o/r.git/info/refs?service=git-upload-pack", ["--connect-to", "github.com:443:example.com:443"], 8);
    await clients(certs, ["git-ls-remote", "https://github.com/o/r.git"], { timeoutMs: 15_000 });
    S.frontPeekOnly = false;
    await sleep(200);
    const observed = S.frontConnects.map((f) => ({ connectTarget: f.target, clientHelloSni: f.clientHelloSni, routerAnsweredConnectItself: f.peekOnly }));
    const ok = observed.length >= 5 && observed.every((f) => f.clientHelloSni !== null)
      && observed.some((f) => f.routerAnsweredConnectItself && f.connectTarget === "example.com:443" && f.clientHelloSni === "github.com");
    return { verdict: ok ? "pass" : "fail", expected: { sniReadableInPlaintextFromFirstTunnelBytes: true, forCurlGitGhAndAMismatchedConnect: true }, observed };
  } finally {
    await inj.stop();
  }
};

function rssKb(pid) {
  try {
    const st = readFileSync(`/proc/${pid}/status`, "utf8");
    return { rss: Number(/VmRSS:\s+(\d+)/.exec(st)?.[1] ?? 0), hwm: Number(/VmHWM:\s+(\d+)/.exec(st)?.[1] ?? 0) };
  } catch {
    return null;
  }
}
const HOLD_PATH = "/other/pub.git/git-upload-pack";
/** The injector's own peak, with 11 large writes held at once and a hook that hands each body back, as ours does: at most half of
 *  one chain's budget. The session row `rss-budget` has the sum with the real hook, which is what the budget is for. 11 is a load
 *  and not a worst case: nothing in the injector limits how many bodies a session holds open. */
ROWS["injector-rss"] = async (binary, certs) => {
  // Only this row's injector logs its collections. The heap and what the collector cost are reported, never judged.
  const inj = await startInjector(binary, certs, { extraEnv: { GODEBUG: "gctrace=1" } });
  const budgetKb = chainBudgetKb(CHAINS_AT_ONCE) / 2;
  try {
    await sleep(500);
    const idle = rssKb(inj.child.pid);
    resetRecords();
    for (let i = 0; i < 40; i++) await curl(certs, `https://${INJECT_HOSTS[i % 4]}/o/r/probe-${i}`);
    const bodyFile = join(S.work, "big-body-rss");
    writeFileSync(bodyFile, Buffer.alloc(VEND_BODY_CAP_BYTES, 0x63));
    for (let i = 0; i < 3; i++) await curl(certs, "https://api.github.com/repos/o/r/issues", ["-X", "POST", "--data-binary", `@${bodyFile}`]);
    const beforeBurst = rssKb(inj.child.pid);
    const gcBefore = collections(inj.logText());

    resetRecords();
    S.hookMode = "continue-with-body";
    writeFileSync(bodyFile, Buffer.alloc(HELD_BODY_BYTES, 0x63));
    let whileHeld = null;
    // The heap "while held" is the last finished collection's. `collectionsSinceAllArrived` 0 means that it is older than the full load.
    const sinceBurst = () => collections(inj.logText()).slice(gcBefore.length);
    let whenAllArrived = 0;
    S.hold = createHold({
      whenFull: () => { whenAllArrived = sinceBurst().length; },
      whileFull: () => { whileHeld = { ...rssKb(inj.child.pid), liveHeapMb: collections(inj.logText()).at(-1)?.liveMb ?? null, collectionsSinceAllArrived: sinceBurst().length - whenAllArrived }; },
    });
    const burstBegan = now();
    const answers = await Promise.all(Array.from({ length: HELD_BODIES }, () =>
      curl(certs, `https://github.com${HOLD_PATH}`, ["-X", "POST", "-H", "Content-Type: application/x-git-upload-pack-request", "-H", "Expect:", "--data-binary", `@${bodyFile}`], 60)));
    const collector = collectorCost(sinceBurst(), now() - burstBegan);
    const after = rssKb(inj.child.pid);
    const burst = { sent: answers.length, statuses: answers.map((a) => a.status), hold: S.hold.result() };
    // Without the body in the hook's reply the injector holds one copy less, and the row would measure another hook than ours.
    const returned = S.withBodyReplyBytes.filter((bytes) => bytes > HELD_BODY_BYTES).length;
    const peakKb = after?.hwm ?? 0;
    const problems = [...burstProblems(burst), ...peakProblems({ injector: peakKb }, budgetKb), ...(returned === burst.sent ? [] : [`the hook handed back ${returned} bodies`])];
    const observed = {
      binarySha256: S.binarySha256, idleKb: idle, beforeBurstKb: beforeBurst, whileHeldKb: whileHeld, afterKb: after, peakKb, budgetKb, headroomKb: budgetKb - peakKb,
      liveHeapMb: { before: gcBefore.at(-1)?.liveMb ?? null, whileHeld: whileHeld?.liveHeapMb ?? null, most: Math.max(0, ...collections(inj.logText()).map((c) => c.liveMb)) }, collector, bodyBytes: HELD_BODY_BYTES, burst, returned, problems,
    };
    return { verdict: problems.length ? "fail" : "pass", expected: { peakKbAtMost: budgetKb, heldAtOnce: HELD_BODIES, purpose: "half of the R16 per-chain budget; the sum with the hook is rss-budget" }, observed };
  } finally {
    S.hookMode = "continue";
    S.hold = null;
    await inj.stop();
  }
};

/** What the injector does when one of its four ports is taken: the dispatcher tries a second time only on this exact end (#14436). */
ROWS["listen-port-taken"] = async (binary, certs) => {
  /** @param {string | null} held the config key of the port another process listens on, or null for the control */
  const start = async (held) => {
    const squatter = net.createServer((s) => s.destroy());
    if (held !== null) await new Promise((resolve, reject) => { squatter.once("error", reject); squatter.listen(0, "127.0.0.1", resolve); });
    const port = held === null ? null : squatter.address().port;
    const began = Date.now();
    const inj = await startInjector(binary, certs, { noWait: true, ...(held === null ? {} : { [held]: held === "tunnelListen" ? `127.0.0.1:${port}` : port }) });
    try {
      const exited = inj.exited();
      const bindErrors = [...new Set([...inj.logText().matchAll(/listen tcp 127\.0\.0\.1:(\d+): bind: address already in use/g)].map((m) => Number(m[1])))];
      return { exited, exitMs: exited ? Date.now() - began : null, bindErrorNamesThePort: port !== null && bindErrors.length === 1 && bindErrors[0] === port, bindErrors: bindErrors.length };
    } finally {
      await inj.stop();
      if (held !== null) await new Promise((resolve) => squatter.close(resolve));
    }
  };
  const observed = {};
  for (const held of ["tunnelListen", "httpPort", "httpsPort", "metricsPort"]) observed[held] = await start(held);
  const control = await start(null);
  const clean = Object.values(observed).every((o) => o.exited?.code === 0 && o.exited.signal === null && o.bindErrorNamesThePort);
  return {
    verdict: clean && control.exited === null && control.bindErrors === 0 ? "pass" : "fail",
    expected: { eachPort: { exited: { code: 0, signal: null }, bindErrorNamesThePort: true }, control: "no exit and no bind error" },
    observed: { ...observed, control },
  };
};

ROWS["bwrap-dev-shm"] = async () => {
  // R9 / AC-L6 premise: the SDK's sandbox (claude-agent-sdk-linux-x64 0.3.321) builds bwrap with its filesystem binds
  // FIRST and `--dev /dev` AFTER them, which mounts a fresh /dev over every earlier bind. Reproduces that order, with
  // an explicit bind of the host /dev/shm before `--dev` (the worst case), plus a control without `--dev`.
  const marker = `/dev/shm/soleur-premise-probe-${process.pid}`;
  mkdirSync(marker, { recursive: true, mode: 0o700 });
  writeFileSync(join(marker, "f"), "x");
  try {
    const bw = (extra) => run("bwrap", ["--ro-bind", "/", "/", ...extra, "--unshare-pid", "--proc", "/proc", "--", "/bin/sh", "-c", `ls ${marker} 2>&1; echo rc=$?`], { env: { PATH: process.env.PATH }, timeoutMs: 20_000 });
    const sdkOrder = await bw(["--bind", "/dev/shm", "/dev/shm", "--dev", "/dev"]);
    const control = await bw([]);
    const visible = (r) => (r.rc === 0 ? /rc=0/.test(r.stdout) : null);
    const observed = {
      sdkArgOrder: { bwrapRc: r0(sdkOrder), markerVisible: visible(sdkOrder), stderr: short(sdkOrder.stderr, 200) },
      controlWithoutDev: { bwrapRc: r0(control), markerVisible: visible(control), stderr: short(control.stderr, 200) },
    };
    if (observed.sdkArgOrder.markerVisible === null || observed.controlWithoutDev.markerVisible === null) return { verdict: "inconclusive", expected: { sdkArgOrder: false, control: true }, observed };
    const ok = observed.sdkArgOrder.markerVisible === false && observed.controlWithoutDev.markerVisible === true;
    return { verdict: ok ? "pass" : "fail", expected: { sdkArgOrderMarkerVisible: false, controlMarkerVisible: true }, observed };
  } finally {
    await run("rm", ["-rf", marker], { env: { PATH: process.env.PATH } });
  }
};
const r0 = (r) => r.rc;

// ── PR-3e: the secrets stage in `replace` mode, with production's path rules ──────────────────────────────────
/** What secretsPathRules renders for the repository `o/r` with id 1; egress-chain.test.ts holds the file to it (CTO, 2026-12-26). */
const PATH_RULES = JSON.parse(readFileSync(join(HERE, "path-rules.json"), "utf8"));
const POST = ["-X", "POST", "-H", "Content-Type: application/octet-stream", "--data", "0000"];
/** Runs every case ([url, curl args]) under one hook mode and one set of rules: what the one upstream request carried. */
async function replaceCases(binary, certs, { mode, rules, cases }) {
  const inj = await startInjector(binary, certs, { replaceRules: rules });
  S.hookMode = mode;
  try {
    const observed = {};
    for (const [name, [url, args = []]] of Object.entries(cases)) {
      resetRecords();
      const c = await curl(certs, url, args);
      const reqs = S.upstreamReqs;
      observed[name] = reqs.length === 1 ? (reqs[0].credentialed ? (reqs[0].carriesStandIn ? "token+stand-in" : "token") : reqs[0].carriesStandIn ? "stand-in" : reqs[0].authValue === null ? "none" : "other") : `${reqs.length} upstream requests, status ${c.status}`;
    }
    return observed;
  } finally {
    S.hookMode = "continue";
    await inj.stop();
  }
}
const sameFor = (cases, value) => Object.fromEntries(Object.keys(cases).map((k) => [k, value]));
const compare = (expected, observed) => ({ verdict: JSON.stringify(expected) === JSON.stringify(observed) ? "pass" : "fail", expected, observed });

const OWN_PATHS = {
  "api-repos": ["https://api.github.com/repos/o/r/issues?per_page=1"],
  "api-repos-write": ["https://api.github.com/repos/o/r/pulls", POST],
  "api-repositories-id": ["https://api.github.com/repositories/1/issues?page=2"],
  codeload: ["https://codeload.github.com/o/r/legacy.tar.gz/refs/heads/main"],
  "git-info-refs": ["https://github.com/o/r.git/info/refs?service=git-upload-pack"],
  "git-info-refs-bare": ["https://github.com/o/r/info/refs?service=git-upload-pack"],
  "git-upload-pack": ["https://github.com/o/r.git/git-upload-pack", POST],
  "git-receive-pack": ["https://github.com/o/r.git/git-receive-pack", POST],
  "git-lfs-batch": ["https://github.com/o/r.git/info/lfs/objects/batch", POST],
};
const OTHER_PATHS = {
  "foreign-api": ["https://api.github.com/repos/other/pub"],
  "foreign-prefix": ["https://api.github.com/repos/o/rr/issues"],
  "foreign-id": ["https://api.github.com/repositories/2/issues"],
  "leading-zero-id": ["https://api.github.com/repositories/01/issues"],
  "id-write": ["https://api.github.com/repositories/1/issues/1", ["-X", "PATCH", "--data", "{}"]],
  "no-repository": ["https://api.github.com/user"],
  "foreign-codeload": ["https://codeload.github.com/other/pub/legacy.tar.gz/main"],
  "foreign-clone": ["https://github.com/other/pub.git/git-upload-pack", POST],
  "own-lfs-locks": ["https://github.com/o/r.git/info/lfs/locks"],
  "own-page": ["https://github.com/o/r/blob/main/README"],
  uploads: ["https://uploads.github.com/repos/o/r/releases/1/assets?name=a", POST],
};

// E5, E6: the stand-in the hook writes becomes the token on every listed path, once per pattern and in both header formats.
ROWS["replace-own-paths"] = async (b, c) => compare(sameFor(OWN_PATHS, "token"), await replaceCases(b, c, { mode: "write-stand-in", rules: PATH_RULES, cases: OWN_PATHS }));
// The second bound: were the hook to write the stand-in where it must not, the token would still not follow it.
ROWS["replace-other-paths"] = async (b, c) => compare(sameFor(OTHER_PATHS, "stand-in"), await replaceCases(b, c, { mode: "write-stand-in", rules: PATH_RULES, cases: OTHER_PATHS }));
// Guard 1, the first bound: with no stand-in in the request nothing is attached, not even on a listed path. The percent-encoded
// spelling is why this bound is needed: the binary decodes a path before it compares it, and sends it as it came.
ROWS["replace-forward-carries-nothing"] = async (b, c) => {
  const cases = { ...OTHER_PATHS, "listed-path": OWN_PATHS["api-repos"], "percent-encoded-own": ["https://api.github.com/repos/o/%72/issues", ["-H", "Authorization: token agent-typed"]] };
  const encoded = { "percent-encoded-own": ["https://api.github.com/repos/o/%72/issues"] };
  const observed = { forward: await replaceCases(b, c, { mode: "forward", rules: PATH_RULES, cases }), standInWritten: await replaceCases(b, c, { mode: "write-stand-in", rules: PATH_RULES, cases: encoded }) };
  return compare({ forward: sameFor(cases, "none"), standInWritten: { "percent-encoded-own": "token" } }, observed);
};
// Why an empty path list may never be rendered: the binary reads it, and a missing one, as every path.
ROWS["replace-empty-paths"] = async (b, c) => {
  const cases = { "foreign-api": OTHER_PATHS["foreign-api"] };
  const run = (paths) => replaceCases(b, c, { mode: "write-stand-in", rules: [{ host: "api.github.com", methods: ["GET"], paths }], cases });
  return compare({ emptyList: { "foreign-api": "token" }, noKey: { "foreign-api": "token" } }, { emptyList: await run([]), noKey: await run(undefined) });
};
// How the binary compares a host it is sent in another spelling (CTO, 2026-12-26). The core reads the same request with case and
// `:443` folded, so a binary that stops folding, or starts to accept a `Host` that is not the tunnel's, must show here.
ROWS["replace-host-spelling"] = async (binary, certs) => {
  const inj = await startInjector(binary, certs, { replaceRules: PATH_RULES });
  S.hookMode = "write-stand-in";
  const send = (sni, host) =>
    new Promise((resolve, reject) => {
      const sock = net.connect(S.ports.front, "127.0.0.1", () => sock.write(`CONNECT ${sni}:443 HTTP/1.1\r\nHost: ${sni}:443\r\n\r\n`));
      sock.on("error", reject);
      readHead(sock).then(() => {
        const session = tls.connect({ socket: sock, servername: sni, ca: readFileSync(certs.sessionCaCert), ALPNProtocols: ["http/1.1"] });
        let text = "";
        session.on("error", reject);
        session.on("data", (d) => (text += d.toString("latin1")));
        session.on("close", () => resolve(Number(/^HTTP\/1\.1 (\d{3})/.exec(text)?.[1] ?? 0)));
        session.once("secureConnect", () => session.write(`GET /repos/o/r/issues HTTP/1.1\r\nHost: ${host}\r\nUser-Agent: probe\r\nConnection: close\r\n\r\n`));
        setTimeout(() => session.destroy(), 5000);
      }, reject);
    });
  const upper = "API.GITHUB.COM";
  const cases = { "host-with-443": ["api.github.com", "api.github.com:443"], "both-uppercase": [upper, upper], "host-uppercase": ["api.github.com", upper], "host-trailing-dot": ["api.github.com", "api.github.com."] };
  try {
    const observed = {};
    for (const [name, [sni, host]] of Object.entries(cases)) {
      resetRecords();
      const status = await send(sni, host);
      observed[name] = `${status}, ${S.upstreamReqs.length === 0 ? "nothing upstream" : S.upstreamReqs.map((r) => (r.credentialed && !r.carriesStandIn ? "token" : "no token")).join("+")}`;
    }
    return compare({ "host-with-443": "200, token", "both-uppercase": "200, token", "host-uppercase": "400, nothing upstream", "host-trailing-dot": "400, nothing upstream" }, observed);
  } finally {
    S.hookMode = "continue";
    await inj.stop();
  }
};
// M1: what the binary does with an upgrade the hook lets through. Later bytes reach the upstream with no hook call, and the binary
// dials the upstream itself, past `upstream_proxy`: no forwarder, so no egress gateway either. The core refuses every upgrade for
// this reason (session row `upgrade-pipelined`). The host is the stub upstream on localhost, because that dial would otherwise
// leave this machine.
ROWS["upgrade-relay"] = async (binary, certs) => {
  const inj = await startInjector(binary, certs, { replaceRules: PATH_RULES, allowlist: ["localhost"] });
  S.hookMode = "forward";
  try {
    resetRecords();
    const host = `localhost:${S.ports.upstream}`;
    const later = `GET /repos/other/unjudged HTTP/1.1\r\nHost: ${host}\r\n\r\n`;
    const reply = await new Promise((resolve, reject) => {
      const sock = net.connect(S.ports.front, "127.0.0.1", () => sock.write(`CONNECT ${host} HTTP/1.1\r\nHost: ${host}\r\n\r\n`));
      sock.on("error", reject);
      readHead(sock).then(() => {
        const session = tls.connect({ socket: sock, servername: "localhost", ca: readFileSync(certs.sessionCaCert), ALPNProtocols: ["http/1.1"] });
        let text = "";
        let sent = false;
        session.on("error", () => {});
        session.on("data", (d) => {
          text += d.toString("latin1");
          if (!sent && text.includes(" 101 ")) {
            sent = true;
            session.write(later);
          }
        });
        session.once("secureConnect", () => session.write(`GET /repos/other/pub HTTP/1.1\r\nHost: ${host}\r\nUser-Agent: probe\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\r\n\r\n`));
        setTimeout(() => {
          session.destroy();
          resolve(text);
        }, 3000);
      }, reject);
    });
    const observed = { status: Number(/^HTTP\/1\.1 (\d{3})/.exec(reply)?.[1] ?? 0), hookCalls: S.hookCalls.filter((h) => h.method !== "CONNECT").length, laterBytesReachedUpstream: S.upgradedBytes.includes("/repos/other/unjudged"), forwarderConnects: S.forwarderConnects.length };
    return compare({ status: 101, hookCalls: 1, laterBytesReachedUpstream: true, forwarderConnects: 0 }, observed);
  } finally {
    S.hookMode = "continue";
    await inj.stop();
  }
};

/** One plain-HTTP GET inside a CONNECT to `host` through the front: the status, or 0 when nothing answers in five seconds. */
function plainGet(host) {
  return new Promise((resolve, reject) => {
    const sock = net.connect(S.ports.front, "127.0.0.1", () => sock.write(`CONNECT ${host} HTTP/1.1\r\nHost: ${host}\r\n\r\n`));
    let text = "";
    // Armed before the CONNECT is answered, so an injector that stays silent ends the case with status 0.
    const timer = setTimeout(() => sock.destroy(), 5000);
    sock.on("close", () => {
      clearTimeout(timer);
      resolve(Number(/^HTTP\/1\.1 (\d{3})/.exec(text)?.[1] ?? 0));
    });
    sock.on("error", (e) => {
      if (text === "") reject(e);
    });
    readHead(sock).then(() => {
      sock.on("data", (d) => (text += d.toString("latin1")));
      sock.resume();
      sock.write(`GET /repos/o/r/issues HTTP/1.1\r\nHost: ${host}\r\nUser-Agent: probe\r\nConnection: close\r\n\r\n`);
    }, reject);
  });
}

// `require_tls` (#14436): the second bound for a plain-HTTP request in a tunnel. The core refuses it (session row
// `plain-http-refused`); were the hook to write the stand-in all the same, the rule must not match and the token stays here. Without
// the key the same request carries the token in clear. The host is a listener on localhost: a plain-HTTP upstream is dialled
// directly, past `upstream_proxy`. So the third case counts connections: once the hook refuses the request, none is opened.
ROWS["require-tls-plain-http"] = async (binary, certs) => {
  const received = [];
  let connections = 0;
  const plain = http.createServer((req, res) => {
    received.push(req.headers.authorization ?? null);
    res.end("ok");
  });
  plain.on("connection", () => connections++);
  await new Promise((resolve) => plain.listen(0, "127.0.0.1", resolve));
  const host = `localhost:${plain.address().port}`;
  const send = async (requireTls, hookMode = "write-stand-in") => {
    const inj = await startInjector(binary, certs, { replaceRules: [{ host: "localhost", methods: ["GET"], paths: ["/repos/o/r/*"], requireTls }], allowlist: ["localhost"] });
    S.hookMode = hookMode;
    received.length = 0;
    connections = 0;
    try {
      const status = await plainGet(host);
      if (connections !== 1) return `${status}, ${connections} connections`;
      return `${status}, ${received.length === 1 ? (carriesDecoy(received[0]) ? "token" : received[0] === `token ${S.standIn}` ? "stand-in" : "other") : `${received.length} requests`}`;
    } finally {
      S.hookMode = "continue";
      await inj.stop();
    }
  };
  try {
    return compare(
      { withRequireTls: "200, stand-in", without: "200, token", refused: "403, 0 connections" },
      { withRequireTls: await send(true), without: await send(false), refused: await send(true, "reject-status-0") },
    );
  } finally {
    plain.closeAllConnections();
    plain.close();
  }
};

/** The deny list as the binary applies it to an address it would dial itself, which it does for plain HTTP only (#14436): one IPv4,
 *  one IPv6 and one IPv4 address in its mapped form, each refused under the range it lies in. The control runs without `::1/128`
 *  and reaches the listener, so the refusal of `[::1]` is the list's and not the machine's. */
ROWS["deny-cidrs"] = async (binary, certs) => {
  let requests = 0;
  const listener = http.createServer((_req, res) => {
    requests++;
    res.end("ok");
  });
  await new Promise((resolve, reject) => {
    listener.once("error", reject);
    listener.listen(0, "::1", resolve);
  });
  const port = listener.address().port;
  const dial = async (address, denyCidrs) => {
    const host = `[${address}]:${port}`.replace(/^\[([\d.]+)\]/, "$1");
    const name = address.includes(":") ? `[${address}]` : address;
    const inj = await startInjector(binary, certs, { replaceRules: [{ host: name, methods: ["GET"], paths: ["/*"], requireTls: false }], allowlist: ["*"], denyCidrs });
    requests = 0;
    try {
      const status = await plainGet(host);
      return { status, range: /denied by upstream_deny_cidrs: \S+ in ([0-9a-f.:/]+)/.exec(inj.logText())?.[1] ?? null, requests };
    } finally {
      await inj.stop();
    }
  };
  try {
    const refused = (range) => ({ status: 502, range, requests: 0 });
    return compare(
      { ipv4: refused("10.0.0.0/8"), ipv6: refused("::1/128"), mapped: refused("10.0.0.0/8"), controlWithoutTheRange: { status: 200, range: null, requests: 1 } },
      {
        ipv4: await dial("10.0.0.1", DENY_CIDRS), ipv6: await dial("::1", DENY_CIDRS), mapped: await dial("::ffff:10.0.0.1", DENY_CIDRS),
        controlWithoutTheRange: await dial("::1", DENY_CIDRS.filter((c) => c !== "::1/128")),
      },
    );
  } finally {
    listener.closeAllConnections();
    listener.close();
  }
};

/** Over HTTP/1.1 the injector sends a write again that the upstream read and did not answer, if it carries a replay key (upstream's
 *  v0.66.1). This hook leaves the key in; ours takes it out (session row `replay-key-stripped`). Without the key the write goes once. */
ROWS["replay-key-passes"] = async (binary, certs) => {
  const upstream = await startReplayUpstream({ key: readFileSync(certs.upstreamKey), cert: readFileSync(certs.upstreamCert), loses: (_method, path) => path.endsWith("/issues/1") });
  const inj = await startInjector(binary, certs);
  S.upstreamInstead = upstream.port;
  const send = async (method, key) => {
    upstream.arrivals.length = 0;
    const first = await curl(certs, "https://api.github.com/repos/o/r");
    const c = await curl(certs, "https://api.github.com/repos/o/r/issues/1", ["-X", method, ...(key ? ["-H", `${key}: probe`] : []), "--data", "{}"]);
    const { arrived, http11Only, firstLost, keyArrived } = lostRequest(upstream.arrivals);
    return { first: first.status, status: c.status, arrived, http11Only, firstLost, keyArrived };
  };
  try {
    const twice = { first: 200, status: 200, arrived: 2, http11Only: true, firstLost: true, keyArrived: true };
    const once = { first: 200, status: 502, arrived: 1, http11Only: true, firstLost: true, keyArrived: false };
    return compare({ post: twice, delete: twice, otherKey: twice, postWithoutKey: once, deleteWithoutKey: once }, {
      post: await send("POST", "Idempotency-Key"), delete: await send("DELETE", "Idempotency-Key"), otherKey: await send("POST", "X-Idempotency-Key"),
      postWithoutKey: await send("POST"), deleteWithoutKey: await send("DELETE"),
    });
  } finally {
    S.upstreamInstead = null;
    await inj.stop();
    upstream.close();
  }
};

/** A tunnel to an allowed host in which the client asks for another server name: the injector makes no certificate for a name off its
 *  list (upstream's v0.67.0), so the handshake fails after the CONNECT's 200. The same client with the allowed name gets its answer.
 *  It accepts any certificate, so a failed handshake is the injector's doing. The hook calls are reported and not judged. */
ROWS["server-name-off-the-list"] = async (binary, certs) => {
  const inj = await startInjector(binary, certs);
  const open = (servername) =>
    new Promise((resolve, reject) => {
      const sock = net.connect(S.ports.front, "127.0.0.1", () => sock.write("CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\n\r\n"));
      sock.on("error", reject);
      readHead(sock).then(({ head }) => {
        const connect = Number(/^HTTP\/1\.1 (\d{3})/.exec(head)?.[1] ?? 0);
        const session = tls.connect({ socket: sock, servername, rejectUnauthorized: false, ALPNProtocols: ["http/1.1"] });
        let [text, handshake] = ["", "none"];
        const timer = setTimeout(() => session.destroy(), 5000);
        session.on("error", (e) => { handshake = /ALERT/.test(String(e.code)) ? "alert" : `error ${e.code}`; });
        session.on("data", (d) => (text += d.toString("latin1")));
        session.on("close", () => {
          clearTimeout(timer);
          resolve({ connect, handshake, status: Number(/^HTTP\/1\.1 (\d{3})/.exec(text)?.[1] ?? 0) });
        });
        session.once("secureConnect", () => {
          handshake = "done";
          session.write("GET /repos/o/r HTTP/1.1\r\nHost: api.github.com\r\nUser-Agent: probe\r\nConnection: close\r\n\r\n");
        });
      }, reject);
    });
  try {
    const expected = { allowed: { connect: 200, handshake: "done", status: 200, upstream: 1 }, offTheList: { connect: 200, handshake: "alert", status: 0, upstream: 0 } };
    const [observed, hookCalls] = [{}, {}];
    for (const [name, servername] of [["allowed", "api.github.com"], ["offTheList", "example.com"]]) {
      resetRecords();
      observed[name] = { ...(await open(servername)), upstream: S.upstreamReqs.length };
      hookCalls[name] = S.hookCalls.map((h) => h.method);
    }
    return { ...compare(expected, observed), observed: { ...observed, hookCalls } };
  } finally {
    await inj.stop();
  }
};

const ORDER = ["tunnel-listen-unix-socket", "control-continue-injects", "unspecified-empty", "grpc-internal", "grpc-unavailable", "grpc-deadline-exceeded",
  "mid-call-reset", "mtls-failure", "oversize-reply", "never-answering-hook", "transform-error-status", "reject-status-0", "modified-request-header-drop",
  "body-cap-plus-one", "host-header", "connect-shape", "measured-uris", "large-response", "secrets-file-reread", "forwarder-sees-no-credential", "upstream-proxy-credential", "sni-before-tls",
  "injector-rss", "listen-port-taken", "injector-audit-log", "bwrap-dev-shm",
  "replace-own-paths", "replace-other-paths", "replace-forward-carries-nothing", "replace-empty-paths", "replace-host-spelling", "upgrade-relay", "require-tls-plain-http", "deny-cidrs",
  "replay-key-passes", "server-name-off-the-list"];
/** The ids once more, as one literal: a row dropped from `ROWS` and from the order together still fails the run (PR-3e). */
const PINNED_ROWS = `
tunnel-listen-unix-socket control-continue-injects unspecified-empty grpc-internal grpc-unavailable grpc-deadline-exceeded
mid-call-reset mtls-failure oversize-reply never-answering-hook transform-error-status reject-status-0 modified-request-header-drop
body-cap-plus-one host-header connect-shape measured-uris large-response secrets-file-reread forwarder-sees-no-credential upstream-proxy-credential sni-before-tls
injector-rss listen-port-taken injector-audit-log bwrap-dev-shm
replace-own-paths replace-other-paths replace-forward-carries-nothing replace-empty-paths replace-host-spelling upgrade-relay require-tls-plain-http deny-cidrs
replay-key-passes server-name-off-the-list
`.trim().split(/\s+/);

/** Why the rows cannot be trusted to all run, or null: the order, the defined rows and the pinned ids must be the same set, each once. */
function orderProblem(defined, order, pinned) {
  if (JSON.stringify(order) !== JSON.stringify(pinned)) return `ORDER differs from PINNED_ROWS: ${[...order.filter((r) => !pinned.includes(r)), ...pinned.filter((r) => !order.includes(r))].join(",") || "the order"}`;
  if (new Set(order).size !== order.length) return "a row is in ORDER twice";
  const missing = [...order.filter((r) => !defined.includes(r)), ...defined.filter((r) => !order.includes(r))];
  return missing.length ? `ORDER and the defined rows differ: ${missing.join(",")}` : null;
}

// ── main ─────────────────────────────────────────────────────────────────────────────────────────────────────
async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args) {
    console.error("usage: premise-probe.mjs --binary <path> --work <empty dir> [--rows a,b] [--out results.json]");
    return 64;
  }
  const problem = orderProblem(Object.keys(ROWS), ORDER, PINNED_ROWS);
  if (problem) {
    console.error(`premise-probe: ${problem}`);
    return 2;
  }
  const rows = args.rows ?? ORDER;
  if (!rows.length) {
    console.error("premise-probe: no rows to run");
    return 64;
  }
  const unknown = rows.filter((r) => !ROWS[r]);
  if (unknown.length) {
    console.error(`premise-probe: unknown rows: ${unknown.join(",")}; known: ${ORDER.join(",")}`);
    return 64;
  }
  // The binary is executed (execFile, no shell): accept only an absolute path to a regular file.
  if (!isAbsolute(args.binary) || !existsSync(args.binary) || !statSync(args.binary).isFile()) {
    console.error("premise-probe: --binary must be an absolute path to a regular file");
    return 64;
  }
  S.work = args.work;
  if (!existsSync(S.work) || readdirSync(S.work).length) {
    console.error("premise-probe: --work must be an existing empty directory");
    return 64;
  }
  S.decoy = `probedecoy_${randomBytes(18).toString("hex")}`;
  S.standIn = `soleur-stand-in-${randomBytes(16).toString("hex")}`;
  S.upstreamCred = randomBytes(18).toString("hex");
  for (const value of [S.decoy, S.standIn, S.upstreamCred]) SECRETS.add(value);
  for (const d of ["home", "gh", "gitfx", "certs", "git"]) mkdirSync(join(S.work, d), { recursive: true, mode: 0o700 });

  const cd = join(S.work, "certs");
  await mintRoot(join(cd, "session-ca"), "probe session ca");
  await mintRoot(join(cd, "upstream-root"), "probe upstream root");
  await mintRoot(join(cd, "hook-server-root"), "probe hook server root");
  await mintRoot(join(cd, "hook-client-root"), "probe hook client root");
  await mintRoot(join(cd, "wrong-root"), "probe wrong root");
  await mintLeaf(join(cd, "upstream-root"), join(cd, "upstream"), "github.com", [...INJECT_HOSTS, "localhost"].map((h) => `DNS:${h}`).join(","), "serverAuth");
  await mintLeaf(join(cd, "hook-server-root"), join(cd, "hook-server"), "localhost", "DNS:localhost", "serverAuth");
  await mintLeaf(join(cd, "hook-client-root"), join(cd, "hook-client"), "probe-conversation", "DNS:probe-conversation", "clientAuth");
  await mintLeaf(join(cd, "wrong-root"), join(cd, "wrong-client"), "probe-conversation", "DNS:probe-conversation", "clientAuth");
  const decoyFile = join(S.work, "decoy.token");
  writeFileSync(decoyFile, S.decoy, { mode: 0o600 }); // no trailing newline: the file source uses the bytes verbatim
  const certs = {
    sessionCaCert: join(cd, "session-ca", "ca.pem"), sessionCaKey: join(cd, "session-ca", "ca.key"), upstreamRoot: join(cd, "upstream-root", "ca.pem"),
    upstreamCert: join(cd, "upstream.pem"), upstreamKey: join(cd, "upstream.key"), hookServerRoot: join(cd, "hook-server-root", "ca.pem"),
    serverCert: join(cd, "hook-server.pem"), serverKey: join(cd, "hook-server.key"), clientRoot: join(cd, "hook-client-root", "ca.pem"),
    hookClientCert: join(cd, "hook-client.pem"), hookClientKey: join(cd, "hook-client.key"), wrongRoot: join(cd, "wrong-root", "ca.pem"),
    wrongClientCert: join(cd, "wrong-client.pem"), wrongClientKey: join(cd, "wrong-client.key"), hookSocket: join(S.work, "hook.sock"), decoyFile,
  };

  const setup = await clients(certs, ["setup-repo", join(S.work, "git")]);
  if (setup.rc !== 0) throw new Error(`setup-repo failed: ${short(setup.stderr, 400)}`);
  const hook = await startHook(certs.hookSocket, certs);
  const upstream = await startUpstream(certs, join(S.work, "git"), join(S.work, "gitfx"));
  S.ports.upstream = upstream.address().port;
  const forwarder = await startForwarder(S.ports.upstream);
  S.ports.forwarder = forwarder.address().port;
  const front = await startFront();
  S.ports.front = front.address().port;

  const results = { probe: "egress-chain premise probe (PR-3b2 #11637, Phase 1.5)", binarySha256: null, node: process.version, startedAt: new Date().toISOString(), rows: {} };
  const sha = await run("sha256sum", [args.binary], { env: { PATH: process.env.PATH } });
  results.binarySha256 = sha.stdout.split(" ")[0];
  S.binarySha256 = results.binarySha256;
  let worst = 0;
  for (const id of rows) {
    let r;
    console.log(`PREMISE_PROBE_START row=${id}`);
    try {
      r = await ROWS[id](args.binary, certs);
    } catch (e) {
      r = { verdict: "error", error: short(e?.stack ?? e, 800) };
    }
    results.rows[id] = r;
    console.log(`PREMISE_PROBE row=${id} verdict=${r.verdict}${r.verdict === "error" ? ` error=${short(r.error, 200)}` : ""}`);
    worst = Math.max(worst, exitCodeOf(r.verdict, process.env.EGRESS_MEASURE_REQUIRE_REAL === "1"));
  }
  results.finishedAt = new Date().toISOString();
  const json = JSON.stringify(results, null, 2);
  // The credentials are random per run and never printed; scrub them from the record anyway.
  const safe = scrubSecrets(json, SECRETS);
  if (args.out) writeFileSync(args.out, safe);
  else console.log(safe);
  hook.close();
  upstream.close();
  forwarder.close();
  front.close();
  console.log(rowsLine("premise", results.rows, PINNED_ROWS));
  return worst;
}

scrubCrashes("premise-probe");
main().then((rc) => {
  // The exit waits until stdout is written: into a pipe, `process.exit` drops what is over 64 KiB, the last line first.
  process.stdout.write("", () => process.exit(rc));
}, (e) => {
  console.error(`premise-probe: harness error: ${short(e?.stack ?? e, 2000)}`);
  process.exit(2);
});
