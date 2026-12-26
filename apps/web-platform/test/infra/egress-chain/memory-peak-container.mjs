#!/usr/bin/env node
/**
 * Container-scoped cgroup v2 `memory.peak` measurement under the live <= 4 concurrent chain cap
 * (#11637 / #13946 item 8b, CTO-11).
 *
 * Pure Node ESM using Node built-ins ONLY (zero devDependencies / zero tsx) so it runs directly inside
 * the production `runner` image (`egress-chain-measure:runner`, which omits devDependencies):
 *
 *   docker run --rm --memory 4096m --ulimit core=0 \
 *     -v "$PWD/apps/web-platform/test/infra/egress-chain/memory-peak-container.mjs:/tmp/memory-peak-container.mjs:ro" \
 *     --entrypoint node egress-chain-measure:runner /tmp/memory-peak-container.mjs
 *
 * Uses the image's baked production artifacts:
 *   - /app/bin/egress-injector
 *   - /app/infra/egress-hook.mjs
 *   - /app/infra/egress-forwarder.mjs
 *
 * Spawns 4 concurrent live chains bounded at `HARNESS_CAP_BOUND = 4` (matching production `MAX_CONCURRENT_EGRESS_CHAINS = 4`,
 * whose real `spawnEgressChain` cap enforcement is tested in `session-rows.ts` `concurrent-4-chains-cap`),
 * drives concurrent HTTPS/CONNECT traffic across all 4 chains against an in-container stub gateway & stub upstream,
 * reads `/sys/fs/cgroup/memory.peak` fail-closed, asserts `< 4096 MiB`, records headroom against the 1024 MiB
 * R16 4-chain share, cleans up all processes and tmpfs dirs, and prints structured output.
 */
import { spawn } from "node:child_process";
import { createHash, generateKeyPairSync, randomBytes, randomUUID, sign } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import https from "node:https";
import net from "node:net";
import { join } from "node:path";
import tls from "node:tls";

const EGRESS_CHAIN_ROOT = "/dev/shm/soleur-egress-chain";
const EGRESS_INJECTOR_PATH = "/app/bin/egress-injector";
const EGRESS_HOOK_PATH = "/app/infra/egress-hook.mjs";
const EGRESS_FORWARDER_PATH = "/app/infra/egress-forwarder.mjs";
const PRLIMIT_BIN = "/usr/bin/prlimit";
const INJECT_HOSTS = Object.freeze(["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"]);
// Local harness bound matching production MAX_CONCURRENT_EGRESS_CHAINS = 4 (real production cap enforcement is tested in session-rows.ts `concurrent-4-chains-cap`).
const HARNESS_CAP_BOUND = 4;
const CONTAINER_LIMIT_BYTES = 4096 * 1024 * 1024;
const R16_FOUR_CHAIN_SHARE_MIB = 1024;
const VEND_BODY_CAP_BYTES = 3 * 1024 * 1024;
const UPSTREAM_DENY_CIDRS = ["0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16"];
const SECRET_METHODS = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"];
const CGROUP_MEMORY_PEAK_PATH = "/sys/fs/cgroup/memory.peak";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const cred = () => randomBytes(24).toString("base64url");

// ── Minimal DER X.509 minter (mirrors server/egress-chain/x509.ts, pure node:crypto) ────────────────────────
function derLen(n) {
  if (n < 0x80) return Buffer.from([n]);
  const bytes = [];
  for (let v = n; v > 0; v >>= 8) bytes.unshift(v & 0xff);
  return Buffer.from([0x80 | bytes.length, ...bytes]);
}
const tlv = (tag, ...parts) => {
  const val = Buffer.concat(parts);
  return Buffer.concat([Buffer.from([tag]), derLen(val.length), val]);
};
const seq = (...parts) => tlv(0x30, ...parts);
const set = (...parts) => tlv(0x31, ...parts);
const octets = (b) => tlv(0x04, b);
const bool = (v) => tlv(0x01, Buffer.from([v ? 0xff : 0x00]));
const bitString = (b, unused = 0) => tlv(0x03, Buffer.from([unused]), b);
const utf8 = (s) => tlv(0x0c, Buffer.from(s, "utf8"));
function integer(b) {
  let v = b;
  while (v.length > 1 && v[0] === 0x00 && (v[1] & 0x80) === 0) v = v.subarray(1);
  if ((v[0] & 0x80) !== 0) v = Buffer.concat([Buffer.from([0x00]), v]);
  return tlv(0x02, v);
}
const smallInt = (n) => integer(Buffer.from([n]));
function oid(dotted) {
  const parts = dotted.split(".").map(Number);
  const out = [40 * parts[0] + parts[1]];
  for (const p of parts.slice(2)) {
    const stack = [p & 0x7f];
    for (let v = p >>> 7; v > 0; v >>>= 7) stack.unshift((v & 0x7f) | 0x80);
    out.push(...stack);
  }
  return tlv(0x06, Buffer.from(out));
}
function derTime(d) {
  const p = (n) => String(n).padStart(2, "0");
  const body = `${p(d.getUTCMonth() + 1)}${p(d.getUTCDate())}${p(d.getUTCHours())}${p(d.getUTCMinutes())}${p(d.getUTCSeconds())}Z`;
  const y = d.getUTCFullYear();
  return y < 2050 ? tlv(0x17, Buffer.from(`${p(y % 100)}${body}`, "ascii")) : tlv(0x18, Buffer.from(`${y}${body}`, "ascii"));
}
const OID = {
  ecdsaWithSha256: "1.2.840.10045.4.3.2",
  commonName: "2.5.4.3",
  subjectKeyIdentifier: "2.5.29.14",
  keyUsage: "2.5.29.15",
  subjectAltName: "2.5.29.17",
  basicConstraints: "2.5.29.19",
  nameConstraints: "2.5.29.30",
  authorityKeyIdentifier: "2.5.29.35",
  extKeyUsage: "2.5.29.37",
  serverAuth: "1.3.6.1.5.5.7.3.1",
  clientAuth: "1.3.6.1.5.5.7.3.2",
};
const ext = (id, critical, value) => seq(oid(id), ...(critical ? [bool(true)] : []), octets(value));
const cn = (s) => seq(set(seq(oid(OID.commonName), utf8(s))));
const dnsName = (h) => tlv(0x82, Buffer.from(h, "ascii"));
const toPem = (label, der) => `-----BEGIN ${label}-----\n${der.toString("base64").replace(/(.{64})/g, "$1\n").replace(/\n$/, "")}\n-----END ${label}-----\n`;

function mintCert(subject, issuer, extensions) {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const spki = publicKey.export({ type: "spki", format: "der" });
  const keyId = createHash("sha1").update(spki.subarray(spki.length - 65)).digest();
  const serial = randomBytes(16);
  serial[0] = (serial[0] & 0x7f) | 0x01;
  const sigAlg = seq(oid(OID.ecdsaWithSha256));
  const now = Date.now();
  const allExts = [
    ...extensions,
    ext(OID.subjectKeyIdentifier, false, octets(keyId)),
    ...(issuer ? [ext(OID.authorityKeyIdentifier, false, seq(tlv(0x80, issuer.keyId)))] : []),
  ];
  const tbs = seq(
    tlv(0xa0, smallInt(2)),
    integer(serial),
    sigAlg,
    cn(issuer ? issuer.subject : subject),
    seq(derTime(new Date(now - 300_000)), derTime(new Date(now + 25 * 3600 * 1000))),
    cn(subject),
    spki,
    tlv(0xa3, seq(...allExts)),
  );
  const sig = sign("sha256", tbs, issuer ? issuer.key : privateKey);
  const cert = seq(tbs, sigAlg, bitString(sig));
  return {
    certPem: toPem("CERTIFICATE", cert),
    keyPem: privateKey.export({ type: "sec1", format: "pem" }).toString(),
    key: privateKey,
    keyId,
    subject,
  };
}
const KEY_USAGE_CA = bitString(Buffer.from([0x06]), 1);
const KEY_USAGE_LEAF = bitString(Buffer.from([0x80]), 7);
const mintRoot = (subject) =>
  mintCert(subject, null, [ext(OID.basicConstraints, true, seq(bool(true), smallInt(0))), ext(OID.keyUsage, true, KEY_USAGE_CA)]);
const mintNameConstrainedCa = (subject, hosts) => {
  const permitted = tlv(0xa0, ...hosts.map((h) => seq(dnsName(h))));
  const excluded = tlv(0xa1, seq(tlv(0x87, Buffer.alloc(8))), seq(tlv(0x87, Buffer.alloc(32))));
  return mintCert(subject, null, [
    ext(OID.basicConstraints, true, seq(bool(true), smallInt(0))),
    ext(OID.keyUsage, true, KEY_USAGE_CA),
    ext(OID.nameConstraints, true, seq(permitted, excluded)),
  ]);
};
const mintLeaf = (issuer, subject, dnsNames, usage) =>
  mintCert(subject, issuer, [
    ext(OID.basicConstraints, true, seq()),
    ext(OID.keyUsage, true, KEY_USAGE_LEAF),
    ext(OID.extKeyUsage, false, seq(oid(usage === "serverAuth" ? OID.serverAuth : OID.clientAuth))),
    ...(dnsNames.length > 0 ? [ext(OID.subjectAltName, false, seq(...dnsNames.map(dnsName)))] : []),
  ]);

// ── Network / /proc helpers ─────────────────────────────────────────────────────────────────────────────────
const claimedPorts = new Set();

async function freePort() {
  for (let attempt = 0; attempt < 64; attempt++) {
    const port = await new Promise((resolve, reject) => {
      const s = net.createServer();
      s.once("error", reject);
      s.listen(0, "127.0.0.1", () => {
        const { port: p } = s.address();
        s.close(() => resolve(p));
      });
    });
    if (!claimedPorts.has(port)) {
      claimedPorts.add(port);
      return port;
    }
  }
  throw new Error("failed to claim a distinct ephemeral port after 64 attempts");
}

function loopbackConnects(port) {
  return new Promise((resolve) => {
    const s = net.connect({ host: "127.0.0.1", port, timeout: 1000 }, () => {
      s.destroy();
      resolve(true);
    });
    const no = () => {
      s.destroy();
      resolve(false);
    };
    s.once("error", no);
    s.once("timeout", no);
  });
}

function procArgv(pid) {
  try {
    return readFileSync(`/proc/${pid}/cmdline`, "latin1").split("\0").filter(Boolean);
  } catch {
    return [];
  }
}

function procVmHwmKb(pid) {
  if (!pid || pid <= 0) return 0;
  try {
    const m = /^VmHWM:\s+(\d+)\s+kB$/m.exec(readFileSync(`/proc/${pid}/status`, "latin1"));
    return m ? Number(m[1]) : 0;
  } catch {
    return 0;
  }
}

function findInjectorPid(dir) {
  const cfg = join(dir, "injector.yaml");
  for (const e of readdirSync("/proc")) {
    if (!/^\d+$/.test(e)) continue;
    const pid = Number(e);
    const argv = procArgv(pid);
    if (argv[0] === EGRESS_INJECTOR_PATH && argv.includes(cfg)) return pid;
  }
  return 0;
}

function renderInjectorConfig(o) {
  const q = (s) => JSON.stringify(String(s));
  const qList = (xs) => `[${xs.map((x) => q(x)).join(", ")}]`;
  const f = (name) => q(join(o.dir, name));
  // The one repository of the handshake below, as server/egress-chain.ts's secretsPathRules renders it.
  const git = ["/o/r", "/o/r.git"].flatMap((r) => [`${r}/info/refs`, `${r}/git-upload-pack`, `${r}/git-receive-pack`, `${r}/info/lfs/objects/batch`]);
  const rules = [
    ["api.github.com", SECRET_METHODS, ["/repos/o/r/*"]],
    ["api.github.com", ["GET", "HEAD"], ["/repositories/1/*"]],
    ["codeload.github.com", ["GET", "HEAD"], ["/o/r/*"]],
    ["github.com", ["GET", "POST"], git],
  ];
  return [
    "dns:",
    "  enabled: false",
    "proxy:",
    `  tunnel_listen: ${q(`127.0.0.1:${o.tunnelPort}`)}`,
    `  http_listen: ${q(`127.0.0.1:${o.httpPort}`)}`,
    `  https_listen: ${q(`127.0.0.1:${o.httpsPort}`)}`,
    `  max_request_body_bytes: ${VEND_BODY_CAP_BYTES + 1}`,
    `  upstream_response_header_timeout: "30s"`,
    `  upstream_deny_cidrs: ${qList(UPSTREAM_DENY_CIDRS)}`,
    "  upstream_proxy:",
    `    https_proxy: ${q(`http://upstream:${o.upstreamCredential}@127.0.0.1:${o.forwarderPort}`)}`,
    "metrics:",
    `  listen: ${q(`127.0.0.1:${o.metricsPort}`)}`,
    "tls:",
    "  mode: mitm",
    `  ca_cert: ${f("session-ca.crt")}`,
    `  ca_key: ${f("session-ca.key")}`,
    "  leaf_cert_expiry_hours: 24",
    "transforms:",
    "  - name: grpc",
    "    config:",
    "      name: soleur-egress-hook",
    `      target: ${q(`unix://${join(o.dir, "hook.sock")}`)}`,
    "      send_request_body: true",
    "      tls:",
    "        enabled: true",
    `        ca_cert: ${f("hook-server-root.crt")}`,
    `        cert: ${f("hook-client.crt")}`,
    `        key: ${f("hook-client.key")}`,
    "  - name: allowlist",
    "    config:",
    `      domains: ${qList(INJECT_HOSTS)}`,
    "  - name: secrets",
    "    config:",
    "      secrets:",
    "        - source:",
    "            type: file",
    `            path: ${f("github-token")}`,
    "          replace:",
    `            proxy_value: ${q(o.credentialStandIn)}`,
    '            match_headers: ["Authorization"]',
    "          rules:",
    ...rules.flatMap(([host, methods, paths]) => [`            - host: ${q(host)}`, `              methods: ${qList(methods)}`, `              paths: ${qList(paths)}`]),
    "log:",
    '  level: "info"',
    "",
  ].join("\n");
}

// ── In-container stub upstream + stub CONNECT gateway ───────────────────────────────────────────────────────
function readHead(sock) {
  return new Promise((resolve, reject) => {
    let acc = Buffer.alloc(0);
    const onData = (d) => {
      acc = Buffer.concat([acc, d]);
      const idx = acc.indexOf("\r\n\r\n");
      if (idx !== -1) {
        sock.off("data", onData);
        sock.pause();
        resolve({ head: acc.subarray(0, idx).toString("latin1"), rest: acc.subarray(idx + 4) });
      } else if (acc.length > 65536) {
        reject(new Error("head too large"));
      }
    };
    sock.on("data", onData);
    sock.once("error", reject);
    sock.once("end", () => reject(new Error("eof before head")));
  });
}

async function startStubInfra() {
  const upstreamCa = mintRoot("soleur container measure stub upstream ca");
  const upstreamLeaf = mintLeaf(upstreamCa, "other.example.test", ["other.example.test", ...INJECT_HOSTS], "serverAuth");
  const upstream = https.createServer({ key: upstreamLeaf.keyPem, cert: upstreamLeaf.certPem }, (req, res) => {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ ok: true, host: req.headers.host ?? "", url: req.url ?? "/" }));
  });
  await new Promise((r) => upstream.listen(0, "127.0.0.1", r));
  const upstreamPort = upstream.address().port;
  claimedPorts.add(upstreamPort);

  const validCreds = new Set();
  const gwConnects = [];
  const gateway = net.createServer(async (sock) => {
    sock.on("error", () => {});
    let h;
    try {
      h = await readHead(sock);
    } catch {
      sock.destroy();
      return;
    }
    const lines = h.head.split("\r\n");
    const [method, target] = lines[0].split(" ");
    const pa = lines.find((l) => /^proxy-authorization:/i.test(l));
    const m = pa ? /^proxy-authorization:\s*basic\s+(\S+)$/i.exec(pa) : null;
    const presented = m ? Buffer.from(m[1], "base64").toString("latin1") : "";
    if (method !== "CONNECT" || !target || !validCreds.has(presented)) {
      sock.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n");
      return;
    }
    gwConnects.push({ target, workspace: presented.split(":")[0] });
    const up = net.connect(upstreamPort, "127.0.0.1");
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
  await new Promise((r) => gateway.listen(0, "127.0.0.1", r));
  const gwPort = gateway.address().port;
  claimedPorts.add(gwPort);
  return { upstream, gateway, gwPort, upstreamCaPem: upstreamCa.certPem, validCreds, gwConnects };
}

// ── HTTPS over CONNECT proxy client (pure node:net + node:tls) ──────────────────────────────────────────────
function httpsViaProxy({ proxyPort, proxyAuth, targetHost, path, method = "GET", headers = {}, caPem }) {
  return new Promise((resolve, reject) => {
    const sock = net.connect(proxyPort, "127.0.0.1");
    const timer = setTimeout(() => {
      sock.destroy();
      reject(new Error(`timeout dialing ${targetHost}${path}`));
    }, 15_000);
    sock.once("error", (err) => {
      clearTimeout(timer);
      reject(err);
    });
    sock.once("connect", () => {
      const auth = Buffer.from(proxyAuth, "utf8").toString("base64");
      sock.write(`CONNECT ${targetHost}:443 HTTP/1.1\r\nHost: ${targetHost}:443\r\nProxy-Authorization: Basic ${auth}\r\n\r\n`);
    });
    let headBuf = Buffer.alloc(0);
    const onProxyData = (chunk) => {
      headBuf = Buffer.concat([headBuf, chunk]);
      const sep = headBuf.indexOf("\r\n\r\n");
      if (sep === -1) return;
      sock.off("data", onProxyData);
      const statusLine = headBuf.subarray(0, sep).toString("latin1").split("\r\n")[0];
      const connectStatus = Number(/^HTTP\/1\.[01] (\d{3})/.exec(statusLine)?.[1] ?? 0);
      if (connectStatus !== 200) {
        clearTimeout(timer);
        sock.destroy();
        resolve({ connectStatus, httpStatus: 0, body: "" });
        return;
      }
      const tlsSock = tls.connect({ socket: sock, servername: targetHost, ca: caPem, rejectUnauthorized: true });
      tlsSock.once("error", (err) => {
        clearTimeout(timer);
        reject(err);
      });
      tlsSock.once("secureConnect", () => {
        const hdrLines = Object.entries(headers).map(([k, v]) => `${k}: ${v}\r\n`).join("");
        tlsSock.write(`${method} ${path} HTTP/1.1\r\nHost: ${targetHost}\r\nConnection: close\r\n${hdrLines}\r\n`);
      });
      const respChunks = [];
      tlsSock.on("data", (d) => respChunks.push(d));
      tlsSock.on("end", () => {
        clearTimeout(timer);
        const raw = Buffer.concat(respChunks).toString("utf8");
        const rSep = raw.indexOf("\r\n\r\n");
        const httpStatus = Number(/^HTTP\/1\.[01] (\d{3})/.exec(raw)?.[1] ?? 0);
        const body = rSep === -1 ? "" : raw.slice(rSep + 4, rSep + 504);
        resolve({ connectStatus, httpStatus, body });
      });
    };
    sock.on("data", onProxyData);
  });
}

// ── Real chain lifecycle using baked /app/infra/egress-forwarder.mjs + /app/infra/egress-hook.mjs + /app/bin/egress-injector ─
const activeChains = new Map();

async function spawnRealChain(index, infra) {
  if (activeChains.size >= HARNESS_CAP_BOUND) {
    return { ok: false, stage: "harness-bound", step: "harness-cap" };
  }
  const conversationId = randomUUID();
  const workspaceId = randomUUID();
  const requesterUserId = randomUUID();
  const sessionId = randomUUID();
  const forwarderToken = cred();
  const routerCredential = cred();
  let upstreamCredential = cred();
  while (upstreamCredential === routerCredential) upstreamCredential = cred();
  const standIn = `soleur-stand-in-${randomBytes(16).toString("hex")}`;
  const decoy = `containerdecoy_${randomBytes(18).toString("hex")}`;
  const subkey = randomBytes(32);

  infra.validCreds.add(`${workspaceId}:${forwarderToken}`);

  let fwd = null;
  let hook = null;
  let chainDir = null;
  try {
    // 1. Spawn baked forwarder in chain mode
    fwd = spawn(process.execPath, [EGRESS_FORWARDER_PATH], {
      env: {
        PATH: process.env.PATH ?? "/usr/local/bin:/usr/bin:/bin",
        EGRESS_GW_HOST: "127.0.0.1",
        EGRESS_GW_PORT: String(infra.gwPort),
        EGRESS_SESSION_TOKEN: forwarderToken,
        EGRESS_WORKSPACE_ID: workspaceId,
        EGRESS_INJECT_HOSTS: INJECT_HOSTS.join(","),
      },
      stdio: ["pipe", "pipe", "pipe"],
    });
    fwd.stdin.on("error", () => {});
    let fwdPort = 0;
    let armedResolve = null;
    let fwdBuf = "";
    const listenPromise = new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error(`chain ${index}: forwarder listen timeout`)), 8000);
      fwd.stdout.setEncoding("utf8");
      fwd.stdout.on("data", (d) => {
        fwdBuf += d;
        let nl;
        while ((nl = fwdBuf.indexOf("\n")) !== -1) {
          const line = fwdBuf.slice(0, nl).trim();
          fwdBuf = fwdBuf.slice(nl + 1);
          const m = /^egress-forwarder-listening (\d+)$/.exec(line);
          if (m) {
            clearTimeout(t);
            fwdPort = Number(m[1]);
            claimedPorts.add(fwdPort);
            resolve(fwdPort);
          } else if (line === "egress-forwarder-armed" && armedResolve) {
            armedResolve(true);
            armedResolve = null;
          } else if (line === "egress-forwarder-arm-refused" && armedResolve) {
            armedResolve(false);
            armedResolve = null;
          }
        }
      });
      fwd.once("exit", (code) => {
        clearTimeout(t);
        if (!fwdPort) reject(new Error(`chain ${index}: forwarder exited early code=${code}`));
      });
    });
    await listenPromise;

    // 2. Prepare /dev/shm tmpfs chain dir + certs + injector config
    mkdirSync(EGRESS_CHAIN_ROOT, { recursive: true, mode: 0o700 });
    chainDir = join(EGRESS_CHAIN_ROOT, `mempeak-${index}-${randomBytes(8).toString("hex")}`);
    mkdirSync(chainDir, { mode: 0o700 });
    chmodSync(chainDir, 0o700);

    const sessionCa = mintNameConstrainedCa("soleur egress chain session ca", INJECT_HOSTS);
    const serverRoot = mintRoot("soleur egress hook server root");
    const clientRoot = mintRoot("soleur egress hook client root");
    const hookServer = mintLeaf(serverRoot, "soleur egress hook", ["localhost"], "serverAuth");
    const hookClient = mintLeaf(clientRoot, "soleur egress injector", [], "clientAuth");

    const tunnelPort = await freePort();
    const httpPort = await freePort();
    const httpsPort = await freePort();
    const metricsPort = await freePort();

    const writeSecret = (name, content) => {
      const p = join(chainDir, name);
      writeFileSync(p, content, { mode: 0o600, flag: "wx" });
      chmodSync(p, 0o600);
    };
    writeSecret("session-ca.crt", sessionCa.certPem);
    writeSecret("session-ca.key", sessionCa.keyPem);
    writeSecret("hook-server-root.crt", serverRoot.certPem);
    writeSecret("hook-client.crt", hookClient.certPem);
    writeSecret("hook-client.key", hookClient.keyPem);
    writeSecret("hook-server.crt", hookServer.certPem);
    writeSecret("hook-server.key", hookServer.keyPem);
    writeSecret("hook-client-root.crt", clientRoot.certPem);
    writeSecret("github-token", decoy);
    writeSecret(
      "injector.yaml",
      renderInjectorConfig({ dir: chainDir, tunnelPort, httpPort, httpsPort, metricsPort, forwarderPort: fwdPort, upstreamCredential, credentialStandIn: standIn }),
    );

    // 3. Spawn baked hook bundle through prlimit --core=0
    const usePrlimit = existsSync(PRLIMIT_BIN);
    const spawnCmd = usePrlimit ? PRLIMIT_BIN : process.execPath;
    const spawnArgs = usePrlimit
      ? ["--core=0", "--", process.execPath, "--max-old-space-size=128", EGRESS_HOOK_PATH, "--chain-dir", chainDir]
      : ["--max-old-space-size=128", EGRESS_HOOK_PATH, "--chain-dir", chainDir];
    hook = spawn(spawnCmd, spawnArgs, {
      detached: true,
      env: { PATH: "/usr/local/bin:/usr/bin:/bin" },
      stdio: ["ignore", "pipe", "pipe", "pipe"],
    });
    hook.stdout.resume();
    hook.stderr.resume();
    const channel = hook.stdio[3];
    channel.on("error", () => {});
    let flagReads = 0;
    let refusedAudits = 0;
    let probeResolve = null;
    let chBuf = "";
    channel.setEncoding("utf8");
    channel.on("data", (chunk) => {
      chBuf += chunk;
      let nl;
      while ((nl = chBuf.indexOf("\n")) !== -1) {
        const line = chBuf.slice(0, nl);
        chBuf = chBuf.slice(nl + 1);
        if (!line) continue;
        let msg;
        try {
          msg = JSON.parse(line);
        } catch {
          continue;
        }
        if (msg.type === "probe.ok" && probeResolve) {
          probeResolve();
          probeResolve = null;
        } else if (msg.type === "readFlag") {
          flagReads += 1;
          channel.write(`${JSON.stringify({ v: 1, type: "readFlag.res", id: msg.id, flag: { on: true } })}\n`);
        } else if (msg.type === "readWebAccess") {
          channel.write(`${JSON.stringify({ v: 1, type: "readWebAccess.res", id: msg.id, on: true })}\n`);
        } else if (msg.type === "listLive") {
          channel.write(`${JSON.stringify({ v: 1, type: "listLive.res", id: msg.id, rows: [] })}\n`);
        } else if (msg.type === "consume") {
          channel.write(`${JSON.stringify({ v: 1, type: "consume.res", id: msg.id, result: { consumed: false, reason: "not-approved" } })}\n`);
        } else if (msg.type === "audit.refused") {
          refusedAudits += 1;
        }
      }
    });

    // 4. Send handshake
    const routerAuthVal = `Basic ${Buffer.from(`router:${routerCredential}`, "utf8").toString("base64")}`;
    const routerVerifier = createHash("sha256").update(routerAuthVal, "utf8").digest("hex");
    channel.write(
      `${JSON.stringify({
        v: 1,
        type: "handshake",
        session: {
          binding: { sessionId, workspaceId, conversationId, requesterUserId },
          repositories: ["o/r"],
          repositoryIds: [1],
          credentialStandIn: standIn,
        },
        subkey: subkey.toString("base64"),
        routerVerifier,
      })}\n`,
    );

    // 5. Wait for injector readiness on tunnelPort
    const deadline = Date.now() + 15_000;
    let injectorPid = 0;
    let ready = false;
    while (Date.now() < deadline) {
      if (!injectorPid) injectorPid = findInjectorPid(chainDir);
      if (injectorPid > 0 && (await loopbackConnects(tunnelPort))) {
        ready = true;
        break;
      }
      await sleep(50);
    }
    if (!ready) throw new Error(`chain ${index}: injector did not become ready on 127.0.0.1:${tunnelPort}`);

    // 6. Probe hook round-trip
    await new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error(`chain ${index}: hook probe timeout`)), 5000);
      probeResolve = () => {
        clearTimeout(t);
        resolve();
      };
      channel.write(`${JSON.stringify({ v: 1, type: "probe", id: 1 })}\n`);
    });

    // 7. Arm forwarder
    const armed = await new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error(`chain ${index}: forwarder arm timeout`)), 5000);
      armedResolve = (ok) => {
        clearTimeout(t);
        resolve(ok);
      };
      fwd.stdin.write(
        `${JSON.stringify({
          routerCredential,
          upstreamCredential,
          tunnelPath: `127.0.0.1:${tunnelPort}`,
          injectHosts: [...INJECT_HOSTS],
          deadText: "egress chain dead",
        })}\n`,
      );
    });
    if (!armed) throw new Error(`chain ${index}: forwarder refused arm line`);

    const handle = {
      index,
      conversationId,
      workspaceId,
      forwarderToken,
      standIn,
      fwd,
      fwdPort,
      hook,
      hookPid: hook.pid ?? 0,
      injectorPid,
      chainDir,
      sessionCaPem: sessionCa.certPem,
      getFlagReads: () => flagReads,
      getRefusedAudits: () => refusedAudits,
    };
    activeChains.set(conversationId, handle);
    return { ok: true, handle };
  } catch (err) {
    try {
      hook?.stdio?.[3]?.destroy();
    } catch { /* best-effort teardown */ }
    try {
      if (hook?.pid && hook.pid > 0) process.kill(-hook.pid, "SIGKILL");
    } catch { /* best-effort teardown */ }
    try {
      hook?.kill("SIGKILL");
    } catch { /* best-effort teardown */ }
    try {
      fwd?.kill("SIGKILL");
    } catch { /* best-effort teardown */ }
    try {
      if (chainDir) rmSync(chainDir, { recursive: true, force: true });
    } catch { /* best-effort teardown */ }
    throw err;
  }
}

function disposeRealChain(handle) {
  activeChains.delete(handle.conversationId);
  try {
    handle.hook.stdio[3]?.destroy();
  } catch { /* best-effort teardown */ }
  try {
    if (handle.hookPid > 0) process.kill(-handle.hookPid, "SIGKILL");
  } catch { /* best-effort teardown */ }
  try {
    handle.hook.kill("SIGKILL");
  } catch { /* best-effort teardown */ }
  try {
    handle.fwd.kill("SIGKILL");
  } catch { /* best-effort teardown */ }
  try {
    rmSync(handle.chainDir, { recursive: true, force: true });
  } catch { /* best-effort teardown */ }
}

function readMemoryPeakBytesFailClosed() {
  if (!existsSync(CGROUP_MEMORY_PEAK_PATH)) {
    throw new Error(`fail-closed: ${CGROUP_MEMORY_PEAK_PATH} does not exist (cgroup v2 required)`);
  }
  const raw = readFileSync(CGROUP_MEMORY_PEAK_PATH, "utf8").trim();
  if (!/^\d+$/.test(raw)) {
    throw new Error(`fail-closed: ${CGROUP_MEMORY_PEAK_PATH} is non-numeric: ${JSON.stringify(raw)}`);
  }
  const bytes = Number(raw);
  if (!Number.isSafeInteger(bytes) || bytes <= 0) {
    throw new Error(`fail-closed: ${CGROUP_MEMORY_PEAK_PATH} parsed invalid byte count: ${raw}`);
  }
  return bytes;
}

async function main() {
  for (const required of [EGRESS_INJECTOR_PATH, EGRESS_HOOK_PATH, EGRESS_FORWARDER_PATH]) {
    if (!existsSync(required)) {
      throw new Error(`missing baked runner artifact: ${required}`);
    }
  }
  const infra = await startStubInfra();
  const spawned = [];
  try {
    // Spawn 4 concurrent live chains simultaneously (matching production MAX_CONCURRENT_EGRESS_CHAINS = 4)
    const outcomes = await Promise.all([0, 1, 2, 3].map((i) => spawnRealChain(i, infra)));
    for (const o of outcomes) {
      if (!o.ok) throw new Error(`expected 4 concurrent chains to spawn; failed stage=${o.stage}`);
      spawned.push(o.handle);
    }

    // Local harness bound check (production MAX_CONCURRENT_EGRESS_CHAINS = 4 enforcement is tested in session-rows.ts `concurrent-4-chains-cap`)
    const fifth = await spawnRealChain(4, infra);
    if (fifth.ok || fifth.stage !== "harness-bound" || fifth.step !== "harness-cap") {
      throw new Error(`expected 5th spawn to stop at harness cap bound; got ${JSON.stringify(fifth)}`);
    }

    // Drive concurrent HTTP/CONNECT requests across all 4 chains simultaneously
    const traffic = await Promise.all(
      spawned.map(async (c) => {
        const proxyAuth = `${c.workspaceId}:${c.forwarderToken}`;
        // 1. Non-inject host via forwarder -> stub gateway -> stub upstream (200 OK)
        const nonInject = await httpsViaProxy({
          proxyPort: c.fwdPort,
          proxyAuth,
          targetHost: "other.example.test",
          path: "/health",
          caPem: infra.upstreamCaPem,
        });
        // 2. A change to another repository (a read of one is forwarded) via forwarder -> injector MITM -> gRPC mTLS hook -> 403
        const offAllowlist = await httpsViaProxy({
          proxyPort: c.fwdPort,
          proxyAuth,
          targetHost: "api.github.com",
          path: "/repos/someone-else/other",
          method: "DELETE",
          headers: { Authorization: `token ${c.standIn}` },
          caPem: c.sessionCaPem,
        });
        // 3. Inject host allowlisted read via forwarder -> injector MITM -> gRPC mTLS hook (CONTINUE) -> upstream_proxy -> forwarder -> stub gateway
        const allowlisted = await httpsViaProxy({
          proxyPort: c.fwdPort,
          proxyAuth,
          targetHost: "api.github.com",
          path: "/repos/o/r",
          headers: { Authorization: `token ${c.standIn}` },
          caPem: c.sessionCaPem,
        });
        return {
          index: c.index,
          nonInjectStatus: nonInject.httpStatus,
          offAllowlistStatus: offAllowlist.httpStatus,
          allowlistedStatus: allowlisted.httpStatus,
          flagReads: c.getFlagReads(),
          refusedAudits: c.getRefusedAudits(),
          hookVmHwmKb: procVmHwmKb(c.hookPid),
          injectorVmHwmKb: procVmHwmKb(c.injectorPid),
          forwarderVmHwmKb: procVmHwmKb(c.fwd.pid ?? 0),
        };
      }),
    );

    const apiGwConnects = infra.gwConnects.filter((g) => g.target === "api.github.com:443").length;
    const memoryPeakBytes = readMemoryPeakBytesFailClosed();
    const memoryPeakMiB = Number((memoryPeakBytes / (1024 * 1024)).toFixed(2));
    const headroomVsContainerMiB = Number((4096 - memoryPeakMiB).toFixed(2));
    const headroomVsR16ShareMiB = Number((R16_FOUR_CHAIN_SHARE_MIB - memoryPeakMiB).toFixed(2));
    const sumHookInjectorVmHwmKb = traffic.reduce((acc, t) => acc + t.hookVmHwmKb + t.injectorVmHwmKb, 0);
    const sumAllChainsVmHwmKb = traffic.reduce((acc, t) => acc + t.hookVmHwmKb + t.injectorVmHwmKb + t.forwarderVmHwmKb, 0);

    // `allowlistedStatus` is expected to be 502 because the unprivileged container cannot install stub `upstreamCa` into `/etc/ssl/certs` and the hook strips env to `PATH`, so `apiGwConnects >= 4` + `flagReads >= 2` is the `CONTINUE` proof.
    const trafficOk =
      traffic.length === 4 &&
      traffic.every((t) => t.nonInjectStatus === 200 && t.offAllowlistStatus === 403 && t.flagReads >= 2 && t.refusedAudits >= 1 && t.hookVmHwmKb > 0 && t.injectorVmHwmKb > 0) &&
      apiGwConnects >= 4;
    const memoryOk = memoryPeakBytes < CONTAINER_LIMIT_BYTES;
    const verdict = trafficOk && memoryOk ? "pass" : "fail";

    const report = {
      row: "memory-peak-container",
      verdict,
      liveChains: spawned.length,
      harnessCapBound: HARNESS_CAP_BOUND,
      harnessFifthCheck: { stage: fifth.stage, step: fifth.step },
      apiGatewayConnectsFromInjectors: apiGwConnects,
      cgroupMemoryPeakPath: CGROUP_MEMORY_PEAK_PATH,
      memoryPeakBytes,
      memoryPeakMiB,
      containerLimitBytes: CONTAINER_LIMIT_BYTES,
      containerLimitMiB: 4096,
      r16FourChainShareMiB: R16_FOUR_CHAIN_SHARE_MIB,
      headroomVsContainerMiB,
      headroomVsR16ShareMiB,
      sumHookInjectorVmHwmKb,
      sumAllChainsVmHwmKb,
      perChain: traffic,
    };

    console.log(JSON.stringify(report, null, 2));
    console.log(
      `EGRESS_CHAIN_MEASURE row=memory-peak-container verdict=${verdict} chains=${spawned.length} harness_cap_bound=${HARNESS_CAP_BOUND} memory_peak_bytes=${memoryPeakBytes} memory_peak_mib=${memoryPeakMiB} headroom_4096_mib=${headroomVsContainerMiB} headroom_r16_1024_mib=${headroomVsR16ShareMiB}`,
    );
    if (verdict !== "pass") process.exitCode = 1;
  } finally {
    for (const c of [...activeChains.values()]) disposeRealChain(c);
    try {
      rmSync(EGRESS_CHAIN_ROOT, { recursive: true, force: true });
    } catch { /* best-effort teardown */ }
    infra.gateway.close();
    infra.upstream.close();
  }
}

main().catch((err) => {
  console.error(`EGRESS_CHAIN_MEASURE_FAIL row=memory-peak-container error=${String(err?.stack ?? err).replace(/\s+/g, " ").slice(0, 600)}`);
  process.exit(1);
});
