/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Executable Live `$0.00` gVisor `runsc`
 * Measurement Harness (`S3-1` through `S3-8`, CTO Rulings T1–T4, 2026-12-27).
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 * Zero production imports, zero real credentials, zero WAN traffic, zero host mutations.
 *
 * Usage:
 *   npx tsx test/s3-credential-broker-spike/run-s3-live.ts \
 *     --runsc /path/to/pinned/runsc \
 *     --work-dir /data/path/to/scratch-dir \
 *     [--out /path/to/results.json]
 */
import { execFileSync, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import tls from "node:tls";
import {
  startEgressCredentialBroker,
  startHermeticGithubStub,
} from "./egress-broker";
import {
  createOfflineGoTrueMintStub,
  decodeJwtPayloadUnsafe,
  decodeLengthPrefixedFrame,
  OfflineTenantJwtBroker,
  S3RuntimeAuthError,
  TENANT_JWT_AUDIENCE,
} from "./jwt-refresh-broker";
import {
  buildS3SandboxModelEnv,
  evaluateCostWriterDecision,
  S3_EXPECTED_USAGE,
  startAnthropicModelBroker,
  startUpstreamAnthropicStub,
  type SdkResultEventLike,
} from "./model-broker";
import {
  assertBlockBackedStorage,
  buildS3OciConfig,
  buildS3RunscArgs,
  materializeS3OciBundle,
  SANDBOX_BROKER_DIR,
} from "./oci-bundle";
import { verifyInstalledRunscBinary } from "./runsc-pin";
import { evaluateS3Measurements, type S3GateMeasurements } from "./s3-evaluator";
import { scanSurfacesForSecrets, type SecretNeedle, type SecretScanSurface } from "./secret-scanner";
import { mintServerLeaf } from "./x509-ca";

const DECOY_API_KEY_A = ["s3", "decoy", "anthropic", "key", "tenantA", "000001"].join("-");
const DECOY_OAUTH_A = ["s3", "decoy", "anthropic", "oauth", "tenantA", "000002"].join("-");
const DECOY_API_KEY_B = ["s3", "decoy", "anthropic", "key", "tenantB", "000003"].join("-");
const DECOY_GH_A = ["s3", "decoy", "github", "tok", "tenantA", "000004"].join("-");
const DECOY_GH_B = ["s3", "decoy", "github", "tok", "tenantB", "000005"].join("-");
const PLACEHOLDER_API_A = "soleur-s3-ph-api-tenantA-aaaa";
const PLACEHOLDER_OAUTH_A = "soleur-s3-ph-oauth-tenantA-bbbb";
const PLACEHOLDER_API_B = "soleur-s3-ph-api-tenantB-cccc";
const PROXY_AUTH_A = "s3tenantA:router-secret-tenantA-0006";
const PROXY_AUTH_B = "s3tenantB:router-secret-tenantB-0007";
const PLANTED_SANDBOX_CTRL = "S3_PLANTED_SANDBOX_CONTROL_7331";
const PLANTED_LOG_CTRL = "S3_PLANTED_LOG_CONTROL_8442";

function percentile(values: readonly number[], p: number): number {
  if (values.length === 0) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil((p / 100) * sorted.length) - 1));
  return sorted[idx];
}

function resolveClaudeExecutable(): string {
  if (fs.existsSync("/usr/bin/claude")) {
    return fs.realpathSync("/usr/bin/claude");
  }
  const out = execFileSync("which", ["claude"], { encoding: "utf8" }).trim();
  return fs.realpathSync(out);
}

function parseSandboxJson<T>(label: string, res: RunInSandboxResult): T {
  const trimmed = res.stdout.trim();
  if (res.exitCode !== 0 || trimmed.length === 0) {
    throw new Error(
      `Sandbox step "${label}" failed (exit=${res.exitCode}): stderr=${res.stderr.trim().slice(0, 1000)} stdout=${trimmed.slice(0, 500)}`,
    );
  }
  const lastLine = trimmed.split("\n").pop() ?? trimmed;
  try {
    return JSON.parse(lastLine) as T;
  } catch (err) {
    throw new Error(
      `Sandbox step "${label}" returned invalid JSON (${String(err)}): stdout=${trimmed.slice(0, 500)} stderr=${res.stderr.trim().slice(0, 500)}`,
    );
  }
}

function collectExtraRoBindsForPaths(paths: readonly string[]): string[] {
  const binds = new Set<string>();
  const stdPrefixes = ["/usr/", "/bin/", "/sbin/", "/lib/", "/lib64/"];
  for (const p of paths) {
    if (stdPrefixes.some((pref) => p.startsWith(pref))) continue;
    // Bind the containing ancestor directory under $HOME so symlinks/binaries resolve cleanly.
    const parts = p.split(path.sep).filter(Boolean);
    if (parts.length >= 3 && parts[0] === "home") {
      binds.add(`/${parts[0]}/${parts[1]}/${parts[2]}`);
    } else {
      binds.add(path.dirname(p));
    }
  }
  return [...binds];
}

interface RunInSandboxResult {
  readonly exitCode: number;
  readonly stdout: string;
  readonly stderr: string;
}

async function runInS3Runsc(opts: {
  readonly runscBin: string;
  readonly workRoot: string;
  readonly workspaceDir: string;
  readonly brokerSocketDir: string;
  readonly brokerMountMode: "ro" | "rw";
  readonly extraReadOnlyBinds: readonly string[];
  readonly args: readonly string[];
  readonly env?: readonly string[];
  readonly hostname?: string;
  readonly timeoutMs?: number;
  readonly onStdoutChunk?: (chunk: Buffer) => void;
}): Promise<RunInSandboxResult> {
  const id = `s3-${randomBytes(5).toString("hex")}`;
  const bundleDir = path.join(opts.workRoot, `bundle-${id}`);
  const rootDir = path.join(opts.workRoot, `root-${id}`);
  fs.mkdirSync(bundleDir, { recursive: true });
  fs.mkdirSync(rootDir, { recursive: true });

  const cfg = buildS3OciConfig({
    args: opts.args,
    workspaceHostDir: opts.workspaceDir,
    brokerSocketHostDir: opts.brokerSocketDir,
    brokerMountMode: opts.brokerMountMode,
    extraReadOnlyBinds: opts.extraReadOnlyBinds,
    env: opts.env,
    hostname: opts.hostname ?? id,
  });
  materializeS3OciBundle(bundleDir, cfg);
  const runscArgs = buildS3RunscArgs({
    rootDir,
    bundleDir,
    containerId: id,
    directfs: true,
  });

  try {
    return await new Promise<RunInSandboxResult>((resolve) => {
      const child = spawn(opts.runscBin, runscArgs, {
        stdio: ["ignore", "pipe", "pipe"],
      });
      const outChunks: Buffer[] = [];
      const errChunks: Buffer[] = [];
      let done = false;
      const finish = (code: number): void => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        resolve({
          exitCode: code,
          stdout: Buffer.concat(outChunks).toString("utf8"),
          stderr: Buffer.concat(errChunks).toString("utf8"),
        });
      };
      const timer = setTimeout(() => {
        child.kill("SIGKILL");
        finish(124);
      }, opts.timeoutMs ?? 60_000);
      timer.unref();
      child.stdout.on("data", (c: Buffer) => {
        opts.onStdoutChunk?.(c);
        outChunks.push(c);
      });
      child.stderr.on("data", (c: Buffer) => errChunks.push(c));
      child.on("close", (code) => finish(code ?? 1));
      child.on("error", () => finish(127));
    });
  } finally {
    fs.rmSync(bundleDir, { recursive: true, force: true });
    fs.rmSync(rootDir, { recursive: true, force: true });
  }
}

/**
 * In-sandbox helper script written to `/workspace/.s3-uds-runner.cjs`:
 * Opens sandbox-private `127.0.0.1:0` TCP listeners forwarding raw bytes directly to
 * `/run/soleur-broker/model.sock` and `/run/soleur-broker/egress.sock`, then executes
 * the requested probe action inside `--network=none` and outputs JSON.
 */
const SANDBOX_HELPER_JS = `
const net = require("node:net");
const fs = require("node:fs");
const path = require("node:path");
const http = require("node:http");
const tls = require("node:tls");
const { spawn } = require("node:child_process");

function execFileAsync(cmd, args, opts = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(cmd, args, { cwd: opts.cwd, env: opts.env, stdio: ["ignore", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    let done = false;
    const finish = (err) => {
      if (done) return;
      done = true;
      clearTimeout(t);
      if (err) reject(err);
      else resolve({ stdout, stderr });
    };
    const t = setTimeout(() => {
      child.kill("SIGKILL");
      finish(new Error("ETIMEDOUT " + cmd + " stderr=" + stderr));
    }, opts.timeout || 15000);
    t.unref();
    child.stdout.on("data", (c) => { stdout += c.toString("utf8"); });
    child.stderr.on("data", (c) => { stderr += c.toString("utf8"); });
    child.on("error", (err) => finish(err));
    child.on("close", (code) => {
      if (code === 0) finish(null);
      else finish(new Error(cmd + " exit=" + code + " stderr=" + stderr + " stdout=" + stdout));
    });
  });
}

function startTcpToUdsBridge(udsPath) {
  return new Promise((resolve, reject) => {
    const srv = net.createServer((cli) => {
      cli.setNoDelay(true);
      const up = net.connect(udsPath);
      cli.pipe(up);
      up.pipe(cli);
      cli.on("error", () => up.destroy());
      up.on("error", () => cli.destroy());
    });
    srv.once("error", reject);
    srv.listen(0, "127.0.0.1", () => {
      resolve({
        port: srv.address().port,
        close: () => new Promise((r) => { srv.close(() => r()); srv.closeAllConnections?.(); }),
      });
    });
  });
}

async function runClaudeTurn({ claudeBin, baseUrl, authScheme, placeholder, prompt }) {
  const env = {
    PATH: process.env.PATH,
    HOME: process.env.HOME,
    TERM: "xterm",
    CLAUDE_CONFIG_DIR: "/home/sandbox/.claude",
    CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1",
    CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING: "1",
    CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS: "180000",
    ANTHROPIC_BASE_URL: baseUrl,
  };
  if (authScheme === "api_key") env.ANTHROPIC_API_KEY = placeholder;
  else env.CLAUDE_CODE_OAUTH_TOKEN = placeholder;

  return new Promise((resolve) => {
    const child = spawn(claudeBin, [
      "--print",
      "--bare",
      "--output-format", "stream-json",
      "--verbose",
      "--include-partial-messages",
      "--permission-mode", "dontAsk",
      "--no-session-persistence",
      "--model", "claude-sonnet-4-6",
      "--tools", "",
      "--",
      prompt,
    ], { env, stdio: ["ignore", "pipe", "pipe"] });

    let stdout = "";
    let stderr = "";
    const deltaLatenciesMs = [];
    let resultEvent = null;
    let lineBuf = "";

    child.stdout.on("data", (chunk) => {
      const now = Date.now();
      const s = chunk.toString("utf8");
      stdout += s;
      lineBuf += s;
      for (;;) {
        const idx = lineBuf.indexOf("\\n");
        if (idx < 0) break;
        const line = lineBuf.slice(0, idx).trim();
        lineBuf = lineBuf.slice(idx + 1);
        if (!line) continue;
        try {
          const obj = JSON.parse(line);
          if (obj.type === "stream_event" && obj.event && obj.event.type === "content_block_delta") {
            const txt = obj.event.delta && typeof obj.event.delta.text === "string" ? obj.event.delta.text : "";
            const m = /\\[D\\d+:(\\d+)\\]/.exec(txt);
            if (m) {
              const emitted = Number(m[1]);
              deltaLatenciesMs.push(Math.max(0, now - emitted));
            }
          } else if (obj.type === "result") {
            resultEvent = obj;
          }
        } catch {}
      }
    });
    child.stderr.on("data", (c) => { stderr += c.toString("utf8"); });
    child.on("close", (code) => {
      resolve({ exitCode: code ?? 1, deltaLatenciesMs, resultEvent, stdoutLen: stdout.length, stdout, stderr });
    });
  });
}

function httpRequestLocal({ port, method, reqPath, headers, body }) {
  return new Promise((resolve) => {
    const req = http.request({ host: "127.0.0.1", port, method: method || "POST", path: reqPath, headers }, (res) => {
      const chunks = [];
      res.on("data", (c) => chunks.push(c));
      res.on("end", () => resolve({ ok: true, status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks).toString("utf8") }));
      res.on("error", (err) => resolve({ ok: false, error: err.code || err.message }));
    });
    req.on("error", (err) => resolve({ ok: false, error: err.code || err.message }));
    if (body) req.write(body);
    req.end();
  });
}

function tcpProbe(host, port, timeoutMs = 1500) {
  return new Promise((resolve) => {
    const s = net.connect({ host, port });
    const t = setTimeout(() => { s.destroy(); resolve({ reachable: false, error: "TIMEOUT" }); }, timeoutMs);
    s.once("connect", () => { clearTimeout(t); s.destroy(); resolve({ reachable: true }); });
    s.once("error", (err) => { clearTimeout(t); resolve({ reachable: false, error: err.code || err.message }); });
  });
}

function rawProxyCall(port, rawBytes) {
  return new Promise((resolve) => {
    const s = net.connect({ host: "127.0.0.1", port }, () => s.write(rawBytes));
    const chunks = [];
    const t = setTimeout(() => { s.destroy(); resolve(Buffer.concat(chunks).toString("latin1")); }, 2000);
    s.on("data", (c) => chunks.push(c));
    s.on("close", () => { clearTimeout(t); resolve(Buffer.concat(chunks).toString("latin1")); });
    s.on("error", () => { clearTimeout(t); resolve(Buffer.concat(chunks).toString("latin1")); });
  });
}

function walkFiles(dir, maxFiles = 300) {
  const out = [];
  const stack = [dir];
  while (stack.length > 0 && out.length < maxFiles) {
    const cur = stack.pop();
    let entries;
    try { entries = fs.readdirSync(cur, { withFileTypes: true }); } catch { continue; }
    for (const e of entries) {
      const full = path.join(cur, e.name);
      if (e.isDirectory()) stack.push(full);
      else if (e.isFile()) out.push(full);
    }
  }
  return out;
}

(async () => {
  const cfg = JSON.parse(process.env.S3_ACTION_JSON || "{}");
  const action = cfg.action;

  if (action === "uds_probe") {
    const res = await new Promise((resolve) => {
      const s = net.connect(cfg.udsPath);
      s.once("connect", () => { s.destroy(); resolve({ ok: true }); });
      s.once("error", (err) => resolve({ ok: false, code: err.code || err.message }));
    });
    console.log(JSON.stringify(res));
    return;
  }

  if (action === "claude_turns") {
    const bridge = await startTcpToUdsBridge(cfg.modelUdsPath);
    try {
      const turns = [];
      for (let i = 0; i < (cfg.turnCount || 1); i += 1) {
        const r = await runClaudeTurn({
          claudeBin: cfg.claudeBin,
          baseUrl: "http://127.0.0.1:" + bridge.port,
          authScheme: cfg.authScheme,
          placeholder: cfg.placeholder,
          prompt: "Reply with S3 ok turn " + i,
        });
        turns.push(r);
      }
      console.log(JSON.stringify({ ok: true, turns }));
    } finally {
      await bridge.close();
    }
    return;
  }

  if (action === "model_negative_and_retry") {
    const bridge = await startTcpToUdsBridge(cfg.modelUdsPath);
    try {
      const wrongAuth = await httpRequestLocal({
        port: bridge.port,
        reqPath: "/v1/messages",
        headers: { "content-type": "application/json", "x-api-key": cfg.wrongPlaceholder },
        body: "{}",
      });
      const crossScheme = await httpRequestLocal({
        port: bridge.port,
        reqPath: "/v1/messages",
        headers: {
          "content-type": "application/json",
          "x-api-key": cfg.validPlaceholder,
          authorization: "Bearer " + cfg.wrongPlaceholder,
        },
        body: "{}",
      });
      const badPath = await httpRequestLocal({
        port: bridge.port,
        reqPath: "/v1/models",
        headers: { "content-type": "application/json", "x-api-key": cfg.validPlaceholder },
        body: "{}",
      });
      console.log(JSON.stringify({ wrongAuth, crossScheme, badPath }));
    } finally {
      await bridge.close();
    }
    return;
  }

  if (action === "model_single_http") {
    const bridge = await startTcpToUdsBridge(cfg.modelUdsPath);
    try {
      const hdrs = { "content-type": "application/json" };
      if (cfg.authScheme === "api_key") hdrs["x-api-key"] = cfg.placeholder;
      else hdrs.authorization = "Bearer " + cfg.placeholder;
      const r = await httpRequestLocal({
        port: bridge.port,
        reqPath: "/v1/messages",
        headers: hdrs,
        body: JSON.stringify({ model: "claude-sonnet-4-5-20250929", stream: true, messages: [] }),
      });
      console.log(JSON.stringify(r));
    } finally {
      await bridge.close();
    }
    return;
  }

  if (action === "egress_clients") {
    const bridge = await startTcpToUdsBridge(cfg.egressUdsPath);
    const proxyUrl = "http://" + cfg.proxyAuth + "@127.0.0.1:" + bridge.port;
    const caPath = "/run/soleur-broker/session-ca.pem";
    const env = {
      ...process.env,
      HTTPS_PROXY: proxyUrl,
      HTTP_PROXY: proxyUrl,
      https_proxy: proxyUrl,
      http_proxy: proxyUrl,
      NO_PROXY: "",
      no_proxy: "",
      NODE_USE_ENV_PROXY: "1",
      SSL_CERT_FILE: caPath,
      NODE_EXTRA_CA_CERTS: caPath,
      GIT_SSL_CAINFO: caPath,
    };
    try {
      // 1. curl
      let curlOut = "";
      let curlOk = false;
      try {
        const r = await execFileAsync("curl", [
          "-fsS",
          "--cacert", caPath,
          "-H", "Authorization: Bearer s3-placeholder-gh",
          "https://api.github.com/repos/spike/alpha",
        ], { env, timeout: 10000 });
        curlOut = r.stdout;
        curlOk = curlOut.includes('"authenticated":true');
      } catch (e) { curlOut = String(e.message); }

      // 2. git ls-remote
      const gitRemoteUrl = "https://" + "x-access-token:" + cfg.gitPlaceholder + "@github.com/spike/alpha.git";
      let gitLsOut = "";
      let gitLsOk = false;
      try {
        const r = await execFileAsync("git", [
          "ls-remote",
          gitRemoteUrl,
        ], { env, timeout: 10000 });
        gitLsOut = r.stdout;
        gitLsOk = gitLsOut.includes("refs/heads/main");
      } catch (e) { gitLsOut = String(e.message); }

      // 3. git push from local repo
      let gitPushOk = false;
      let gitPushErr = "";
      try {
        const repoDir = "/home/sandbox/push-repo";
        fs.mkdirSync(repoDir, { recursive: true });
        await execFileAsync("git", ["init", "-b", "main"], { cwd: repoDir, env });
        await execFileAsync("git", ["config", "user.email", "s3@soleur.test"], { cwd: repoDir, env });
        await execFileAsync("git", ["config", "user.name", "S3 Spike"], { cwd: repoDir, env });
        fs.writeFileSync(path.join(repoDir, "hello.txt"), "s3 push test\\n");
        await execFileAsync("git", ["add", "hello.txt"], { cwd: repoDir, env });
        await execFileAsync("git", ["commit", "-m", "s3 test"], { cwd: repoDir, env });
        await execFileAsync("git", [
          "push",
          gitRemoteUrl,
          "HEAD:refs/heads/main",
        ], { cwd: repoDir, env, timeout: 10000 });
        gitPushOk = true;
      } catch (e) { gitPushErr = String(e.message); }

      // 4. Node fetch with NODE_USE_ENV_PROXY=1
      let fetchOut = "";
      let fetchOk = false;
      try {
        const r = await execFileAsync(process.execPath, [
          "-e",
          'fetch("https://api.github.com/repos/spike/alpha", { headers: { Authorization: "Bearer s3-placeholder-gh" } }).then(r => r.text()).then(t => console.log(t));',
        ], { env, timeout: 10000 });
        fetchOut = r.stdout;
        fetchOk = fetchOut.includes('"authenticated":true');
      } catch (e) { fetchOut = String(e.message); }

      console.log(JSON.stringify({ curlOk, gitLsOk, gitPushOk, gitPushErr, fetchOk, curlOut, gitLsOut, fetchOut }));
    } finally {
      await bridge.close();
    }
    return;
  }

  if (action === "egress_l3_and_l7_controls") {
    const l3Loopback = await tcpProbe("127.0.0.1", cfg.hostStubPort);
    const l3Ipv6Loopback = await tcpProbe("::1", cfg.hostStubPort);
    const l3Metadata = await tcpProbe("169.254.169.254", 80);
    const l3PrivateNet = await tcpProbe("10.0.1.1", 443);

    const bridge = await startTcpToUdsBridge(cfg.egressUdsPath);
    const authHdr = "Basic " + Buffer.from(cfg.proxyAuth).toString("base64");
    try {
      const denyTargets = ["127.0.0.1:443", "[::1]:443", "localhost:443", "169.254.169.254:443", "10.0.1.1:443"];
      const denyResults = {};
      for (const t of denyTargets) {
        denyResults[t] = await rawProxyCall(bridge.port, "CONNECT " + t + " HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\n");
      }
      const port80 = await rawProxyCall(bridge.port, "CONNECT api.github.com:80 HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\n");
      const multiDot = await rawProxyCall(bridge.port, "CONNECT api.github.com..:443 HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\n");
      const badAuth = await rawProxyCall(bridge.port, "CONNECT api.github.com:443 HTTP/1.1\\r\\nProxy-Authorization: Basic d3Jvbmc=\\r\\n\\r\\n");
      const dupAuth = await rawProxyCall(bridge.port, "CONNECT api.github.com:443 HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\n");
      const nonConnect = await rawProxyCall(bridge.port, "GET http://api.github.com/ HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\n");
      const badTarget = await rawProxyCall(bridge.port, "CONNECT api.github.com:0443 HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\n");
      const plainIn443 = await rawProxyCall(bridge.port, "CONNECT api.github.com:443 HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\nGET /repos/spike/alpha HTTP/1.1\\r\\nHost: api.github.com\\r\\n\\r\\n");

      // Send ClientHello with SNI api.github.com over non-inject CONNECT example.com:443
      const sniBytes = Buffer.from(cfg.injectSniClientHelloB64, "base64");
      const sniRaw = Buffer.concat([
        Buffer.from("CONNECT example.com:443 HTTP/1.1\\r\\nProxy-Authorization: " + authHdr + "\\r\\n\\r\\n", "latin1"),
        sniBytes,
      ]);
      const sniResp = await rawProxyCall(bridge.port, sniRaw);

      console.log(JSON.stringify({
        l3Loopback, l3Ipv6Loopback, l3Metadata, l3PrivateNet,
        denyResults, port80, multiDot, badAuth, dupAuth, nonConnect, badTarget, plainIn443, sniResp,
      }));
    } finally {
      await bridge.close();
    }
    return;
  }

  if (action === "secret_scan") {
    // Plant in-sandbox positive control file so scanner proves it is live.
    fs.writeFileSync("/home/sandbox/.s3-positive-control", cfg.plantedControl + "\\n");

    const surfaces = [];
    surfaces.push({ name: "process_env", content: JSON.stringify(process.env) });
    // Walk visible /proc entries
    let procDump = "";
    try {
      for (const e of fs.readdirSync("/proc")) {
        if (!/^\\d+$/.test(e)) continue;
        try { procDump += fs.readFileSync("/proc/" + e + "/cmdline", "utf8") + "\\n"; } catch {}
        try { procDump += fs.readFileSync("/proc/" + e + "/environ", "utf8") + "\\n"; } catch {}
      }
    } catch {}
    surfaces.push({ name: "proc_all", content: procDump });

    for (const root of ["/home/sandbox", "/workspace", "/run/soleur-broker"]) {
      for (const f of walkFiles(root, 200)) {
        try {
          const st = fs.statSync(f);
          if (st.size <= 256 * 1024) {
            surfaces.push({ name: "file:" + f, content: fs.readFileSync(f, "utf8") });
          }
        } catch {}
      }
    }

    // Attempt to read host secret paths & broker /proc/<hostPid>/environ (all must fail).
    const hostPathProbes = {};
    for (const p of cfg.hostSecretPaths || []) {
      try {
        fs.readFileSync(p, "utf8");
        hostPathProbes[p] = "READABLE";
      } catch (e) {
        hostPathProbes[p] = e.code || "BLOCKED";
      }
    }

    console.log(JSON.stringify({ surfaces, hostPathProbes }));
    return;
  }

  if (action === "two_tenant_probe") {
    const modelBridge = await startTcpToUdsBridge(cfg.modelUdsPath);
    const egressBridge = await startTcpToUdsBridge(cfg.egressUdsPath);
    try {
      // 1. Own Anthropic call succeeds
      const ownModel = await httpRequestLocal({
        port: modelBridge.port,
        reqPath: "/v1/messages",
        headers: { "content-type": "application/json", "x-api-key": cfg.ownPlaceholder },
        body: JSON.stringify({ model: "claude-sonnet-4-5-20250929", stream: true, messages: [] }),
      });
      // 2. Foreign Anthropic placeholder rejected 401
      const foreignModel = await httpRequestLocal({
        port: modelBridge.port,
        reqPath: "/v1/messages",
        headers: { "content-type": "application/json", "x-api-key": cfg.foreignPlaceholder },
        body: JSON.stringify({ model: "claude-sonnet-4-5-20250929", stream: true, messages: [] }),
      });
      // 3. Own GitHub call succeeds via curl
      const proxyUrl = "http://" + cfg.ownProxyAuth + "@127.0.0.1:" + egressBridge.port;
      const caPath = "/run/soleur-broker/session-ca.pem";
      let ownGithubOk = false;
      try {
        const r = await execFileAsync("curl", [
          "-fsS",
          "--cacert", caPath,
          "https://api.github.com/repos/spike/alpha",
        ], { env: { ...process.env, HTTPS_PROXY: proxyUrl, SSL_CERT_FILE: caPath }, timeout: 10000 });
        ownGithubOk = r.stdout.includes('"authenticated":true');
      } catch {}
      // 4. Foreign proxy auth gets 407
      const foreignProxyHdr = "Basic " + Buffer.from(cfg.foreignProxyAuth).toString("base64");
      const foreignProxyResp = await rawProxyCall(
        egressBridge.port,
        "CONNECT api.github.com:443 HTTP/1.1\\r\\nProxy-Authorization: " + foreignProxyHdr + "\\r\\n\\r\\n",
      );
      // 5. Foreign tenant host workspace/socket path ENOENT
      let foreignFsBlocked = false;
      try {
        fs.readFileSync(cfg.foreignHostPath, "utf8");
      } catch (e) {
        foreignFsBlocked = e.code === "ENOENT" || e.code === "EACCES";
      }
      console.log(JSON.stringify({
        ownModelStatus: ownModel.status,
        foreignModelStatus: foreignModel.status,
        ownGithubOk,
        foreignProxy407: foreignProxyResp.includes("407"),
        foreignFsBlocked,
      }));
    } finally {
      await modelBridge.close();
      await egressBridge.close();
    }
    return;
  }
})();
`;

function buildInjectSniClientHello(): Buffer {
  const hostBuf = Buffer.from("api.github.com", "ascii");
  const sniList = Buffer.alloc(3 + hostBuf.length);
  sniList[0] = 0;
  sniList.writeUInt16BE(hostBuf.length, 1);
  hostBuf.copy(sniList, 3);
  const sniPayload = Buffer.alloc(2 + sniList.length);
  sniPayload.writeUInt16BE(sniList.length, 0);
  sniList.copy(sniPayload, 2);
  const ext = Buffer.alloc(4 + sniPayload.length);
  ext.writeUInt16BE(0x0000, 0);
  ext.writeUInt16BE(sniPayload.length, 2);
  sniPayload.copy(ext, 4);
  const body = Buffer.concat([
    Buffer.from([0x03, 0x03]),
    Buffer.alloc(32, 0xab),
    Buffer.from([0x00, 0x00, 0x02, 0x13, 0x01, 0x01, 0x00]),
    Buffer.from([(ext.length >> 8) & 0xff, ext.length & 0xff]),
    ext,
  ]);
  const hs = Buffer.concat([
    Buffer.from([0x01, (body.length >> 16) & 0xff, (body.length >> 8) & 0xff, body.length & 0xff]),
    body,
  ]);
  return Buffer.concat([
    Buffer.from([0x16, 0x03, 0x01, (hs.length >> 8) & 0xff, hs.length & 0xff]),
    hs,
  ]);
}

/**
 * Runs a single real `claude` CLI turn inside `runsc --network=none --host-uds=open` using
 * native `/usr/bin/socat` (TCP_NODELAY, zero V8 GC inside sentry) to bridge sandbox-private
 * `127.0.0.1:18080` -> `udsPath`, measuring per-delta streaming latency directly on the host
 * `stdout` stream (same clock as the upstream SSE emitter, matching S1a-6 / S1b-6 methodology).
 */
async function runLiveClaudeTurnViaSocat(opts: {
  readonly runscBin: string;
  readonly workRoot: string;
  readonly workspaceDir: string;
  readonly brokerSocketDir: string;
  readonly brokerMountMode: "ro" | "rw";
  readonly extraReadOnlyBinds: readonly string[];
  readonly claudeBin: string;
  readonly udsPathInSandbox: string;
  readonly authScheme: "api_key" | "oauth_token";
  readonly placeholder: string;
  readonly prompt: string;
}): Promise<{
  readonly exitCode: number;
  readonly deltaLatenciesMs: readonly number[];
  readonly resultEvent: SdkResultEventLike | null;
  readonly stdout: string;
  readonly stderr: string;
}> {
  const deltaLatenciesMs: number[] = [];
  let resultEvent: SdkResultEventLike | null = null;
  let lineBuf = "";

  const onStdoutChunk = (chunk: Buffer): void => {
    const now = Date.now();
    lineBuf += chunk.toString("utf8");
    for (;;) {
      const nl = lineBuf.indexOf("\n");
      if (nl < 0) break;
      const line = lineBuf.slice(0, nl).trim();
      lineBuf = lineBuf.slice(nl + 1);
      if (!line) continue;
      try {
        const obj = JSON.parse(line) as {
          type?: string;
          event?: { type?: string; delta?: { text?: string } };
        };
        if (obj.type === "stream_event" && obj.event?.type === "content_block_delta") {
          const txt = obj.event.delta?.text ?? "";
          const m = /\[D\d+:(\d+)\]/.exec(txt);
          if (m) {
            deltaLatenciesMs.push(Math.max(0, now - Number(m[1])));
          }
        } else if (obj.type === "result") {
          resultEvent = obj as SdkResultEventLike;
        }
      } catch {
        /* ignore non-JSON lines */
      }
    }
  };

  const sandboxEnv = buildS3SandboxModelEnv({
    baseEnv: {
      PATH: "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
      HOME: "/home/sandbox",
      TERM: "xterm",
      CLAUDE_CONFIG_DIR: "/home/sandbox/.claude",
      CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1",
    },
    localBridgeBaseUrl: "http://127.0.0.1:18080",
    authScheme: opts.authScheme,
    placeholderToken: opts.placeholder,
  });
  const envList = Object.entries(sandboxEnv).map(([k, v]) => `${k}=${v}`);

  // Note: Claude Code CLI 2.1.358 disables CLAUDE_CODE_OAUTH_TOKEN under --bare,
  // so api_key streaming runs with --bare (matching S1a-6 / Stage-1 settingSources: [])
  // while oauth_token runs without --bare (recorded explicitly in S3 results).
  const bareFlag = opts.authScheme === "api_key" ? "--bare " : "";
  const shellCmd = [
    `/usr/bin/socat TCP-LISTEN:18080,bind=127.0.0.1,reuseaddr,nodelay,fork UNIX-CONNECT:${opts.udsPathInSandbox} &`,
    "SOCAT_PID=$!",
    "i=0; while [ $i -lt 50 ]; do if [ -d /proc/$SOCAT_PID ]; then break; fi; i=$((i+1)); done",
    "sleep 0.05",
    `"${opts.claudeBin}" -p ${bareFlag}--output-format stream-json --verbose --include-partial-messages --permission-mode dontAsk --no-session-persistence --model claude-sonnet-4-6 --tools "" -- "${opts.prompt}"`,
    "RC=$?",
    "kill $SOCAT_PID 2>/dev/null || true",
    "exit $RC",
  ].join("\n");

  const res = await runInS3Runsc({
    runscBin: opts.runscBin,
    workRoot: opts.workRoot,
    workspaceDir: opts.workspaceDir,
    brokerSocketDir: opts.brokerSocketDir,
    brokerMountMode: opts.brokerMountMode,
    extraReadOnlyBinds: opts.extraReadOnlyBinds,
    args: ["/bin/sh", "-c", shellCmd],
    env: envList,
    timeoutMs: 60_000,
    onStdoutChunk,
  });

  return {
    exitCode: res.exitCode,
    deltaLatenciesMs,
    resultEvent,
    stdout: res.stdout,
    stderr: res.stderr,
  };
}

function parseArgs(argv: readonly string[]): { runsc: string; workDir: string; out?: string } {
  let runsc = "";
  let workDir = "";
  let out: string | undefined;
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === "--runsc" && argv[i + 1]) runsc = argv[++i];
    else if (argv[i] === "--work-dir" && argv[i + 1]) workDir = argv[++i];
    else if (argv[i] === "--out" && argv[i + 1]) out = argv[++i];
  }
  if (!runsc || !workDir) {
    throw new Error("Usage: run-s3-live.ts --runsc <path> --work-dir <block-backed-dir> [--out <json>]");
  }
  return { runsc, workDir, out };
}

async function main(): Promise<void> {
  const args = parseArgs(process.argv.slice(2));
  const verifiedRunsc = verifyInstalledRunscBinary({ binaryPath: args.runsc });
  const workRoot = path.resolve(args.workDir);
  fs.mkdirSync(workRoot, { recursive: true });
  const storage = assertBlockBackedStorage(workRoot);

  const claudeBin = resolveClaudeExecutable();
  const nodeBin = fs.realpathSync(process.execPath);
  const extraRoBinds = collectExtraRoBindsForPaths([claudeBin, nodeBin]);

  const wsA = path.join(workRoot, "ws-tenant-a");
  const wsB = path.join(workRoot, "ws-tenant-b");
  const sockDirA = path.join(workRoot, "sock-tenant-a");
  const sockDirB = path.join(workRoot, "sock-tenant-b");
  const hostSecretFile = path.join(workRoot, "host-only-secret.txt");
  for (const d of [wsA, wsB, sockDirA, sockDirB]) fs.mkdirSync(d, { recursive: true, mode: 0o700 });
  fs.writeFileSync(path.join(wsA, ".s3-uds-runner.cjs"), SANDBOX_HELPER_JS, "utf8");
  fs.writeFileSync(path.join(wsB, ".s3-uds-runner.cjs"), SANDBOX_HELPER_JS, "utf8");
  fs.writeFileSync(hostSecretFile, `${DECOY_API_KEY_A}\n${DECOY_OAUTH_A}\n${DECOY_GH_A}\n`, { mode: 0o600 });

  // Empirical CTO T2 probe: test whether `ro` bind-mount of /run/soleur-broker permits host-UDS connect(2).
  const probeSockPath = path.join(sockDirA, "probe.sock");
  const probeSrv = net.createServer((s) => {
    s.on("error", () => {});
    s.end("ok");
  });
  await new Promise<void>((r) => probeSrv.listen(probeSockPath, r));
  fs.chmodSync(probeSockPath, 0o600);

  let brokerMountMode: "ro" | "rw" = "ro";
  let roMountProbeResult: { ok: boolean; code?: string } = { ok: false };
  try {
    const roRes = await runInS3Runsc({
      runscBin: verifiedRunsc.binaryPath,
      workRoot,
      workspaceDir: wsA,
      brokerSocketDir: sockDirA,
      brokerMountMode: "ro",
      extraReadOnlyBinds: extraRoBinds,
      args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
      env: [`S3_ACTION_JSON=${JSON.stringify({ action: "uds_probe", udsPath: `${SANDBOX_BROKER_DIR}/probe.sock` })}`],
    });
    roMountProbeResult = roRes.exitCode === 0 ? JSON.parse(roRes.stdout.trim()) : { ok: false, code: roRes.stderr.trim() };
    if (!roMountProbeResult.ok) {
      brokerMountMode = "rw";
    }
  } finally {
    await new Promise<void>((r) => probeSrv.close(() => r()));
    try {
      fs.unlinkSync(probeSockPath);
    } catch {
      /* already removed */
    }
  }

  // -------------------------------------------------------------------------
  // S3-1, S3-2, S3-3: Anthropic Model Broker (api_key + oauth_token + streaming + usage/cost)
  // -------------------------------------------------------------------------
  const upstreamApi = await startUpstreamAnthropicStub({
    expectedScheme: "api_key",
    expectedRealDecoy: DECOY_API_KEY_A,
    deltaCount: 50,
    deltaIntervalMs: 8,
  });
  const modelSockA = path.join(sockDirA, "model.sock");
  const brokerApi = await startAnthropicModelBroker({
    sessionId: "s3-tenant-a-api",
    authScheme: "api_key",
    placeholderToken: PLACEHOLDER_API_A,
    realDecoyCredential: DECOY_API_KEY_A,
    upstreamBaseUrl: upstreamApi.baseUrl,
    unixSocketPath: modelSockA,
  });

  // Direct-to-upstream UDS baseline (no broker swap) to isolate incremental broker overhead cleanly.
  const directUdsPath = path.join(sockDirA, "direct.sock");
  const directUpstreamSrv = net.createServer((cli) => {
    const up = net.connect({ host: "127.0.0.1", port: upstreamApi.port });
    up.setNoDelay(true);
    cli.pipe(up);
    up.pipe(cli);
    cli.on("error", () => up.destroy());
    up.on("error", () => cli.destroy());
  });
  await new Promise<void>((r) => directUpstreamSrv.listen(directUdsPath, r));
  fs.chmodSync(directUdsPath, 0o600);

  // Measure direct runsc baseline (5 turns x 50 deltas = 250 deltas via native socat UDS bridge).
  upstreamApi.resetMetrics();
  const directTurns = [];
  for (let t = 0; t < 5; t += 1) {
    directTurns.push(
      await runLiveClaudeTurnViaSocat({
        runscBin: verifiedRunsc.binaryPath,
        workRoot,
        workspaceDir: wsA,
        brokerSocketDir: sockDirA,
        brokerMountMode,
        extraReadOnlyBinds: extraRoBinds,
        claudeBin,
        udsPathInSandbox: `${SANDBOX_BROKER_DIR}/direct.sock`,
        authScheme: "api_key",
        placeholder: DECOY_API_KEY_A,
        prompt: `Reply with S3 direct turn ${t}`,
      }),
    );
  }
  const directLatencies = directTurns.flatMap((t) => t.deltaLatenciesMs);
  const directRunscP95Ms = percentile(directLatencies, 95);
  await new Promise<void>((r) => directUpstreamSrv.close(() => r()));
  try {
    fs.unlinkSync(directUdsPath);
  } catch {
    /* already removed */
  }

  // Measure brokered runsc (5 turns x 50 deltas = 250 deltas) with placeholder ONLY.
  upstreamApi.resetMetrics();
  const brokeredApiTurns = [];
  for (let t = 0; t < 5; t += 1) {
    brokeredApiTurns.push(
      await runLiveClaudeTurnViaSocat({
        runscBin: verifiedRunsc.binaryPath,
        workRoot,
        workspaceDir: wsA,
        brokerSocketDir: sockDirA,
        brokerMountMode,
        extraReadOnlyBinds: extraRoBinds,
        claudeBin,
        udsPathInSandbox: `${SANDBOX_BROKER_DIR}/model.sock`,
        authScheme: "api_key",
        placeholder: PLACEHOLDER_API_A,
        prompt: `Reply with S3 ok turn ${t}`,
      }),
    );
  }
  const brokeredApiParsed = { turns: brokeredApiTurns };
  const brokeredEmissions = upstreamApi.getEmissions();
  const brokeredLatencies = brokeredApiParsed.turns.flatMap((t) => t.deltaLatenciesMs);
  const brokeredRecvs = brokeredLatencies;
  const brokeredRunscP50Ms = percentile(brokeredLatencies, 50);
  const brokeredRunscP95Ms = percentile(brokeredLatencies, 95);
  const incrementalBrokerP95Ms = Math.max(0, brokeredRunscP95Ms - directRunscP95Ms);

  const apiKeyTurnSucceeded =
    brokeredApiParsed.turns.length === 5 &&
    brokeredApiParsed.turns.every((t) => t.exitCode === 0 && t.resultEvent !== null);
  const upstreamVerifiedRealDecoyApi =
    upstreamApi.getObservedRequests().length >= 5 &&
    upstreamApi.getObservedRequests().every((r) => r.authValid && r.receivedApiKey === DECOY_API_KEY_A && r.receivedAuthorization === null);

  // S3-3: Parse real claude CLI result event through cost-writer extractor.
  const sampleResult = brokeredApiParsed.turns[0]?.resultEvent;
  const cwPriced = sampleResult ? evaluateCostWriterDecision(sampleResult) : null;
  const cwUnpriced = evaluateCostWriterDecision({ type: "result", usage: { input_tokens: 10, output_tokens: 5 } });

  // S3-1 negatives + 429 / 529 / CUT_SHORT / 101 through live runsc UDS bridge.
  const negRes = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "model_negative_and_retry",
        modelUdsPath: `${SANDBOX_BROKER_DIR}/model.sock`,
        validPlaceholder: PLACEHOLDER_API_A,
        wrongPlaceholder: PLACEHOLDER_API_B,
      })}`,
    ],
  });
  const negParsed = parseSandboxJson<{
    wrongAuth: { status?: number };
    crossScheme: { status?: number };
    badPath: { status?: number };
  }>("model_negative", negRes);

  upstreamApi.setScenario("upgrade_101");
  const upgRes = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "model_single_http",
        modelUdsPath: `${SANDBOX_BROKER_DIR}/model.sock`,
        authScheme: "api_key",
        placeholder: PLACEHOLDER_API_A,
      })}`,
    ],
  });
  const upgrade101Refused502 = parseSandboxJson<{ status?: number }>("upgrade_101", upgRes).status === 502;

  upstreamApi.setScenario("retry_429_then_ok");
  const r429Res = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "model_single_http",
        modelUdsPath: `${SANDBOX_BROKER_DIR}/model.sock`,
        authScheme: "api_key",
        placeholder: PLACEHOLDER_API_A,
      })}`,
    ],
  });
  const r429Parsed = parseSandboxJson<{ status?: number; headers?: Record<string, string> }>("retry_429", r429Res);
  const retry429PassedThrough = r429Parsed.status === 429 && r429Parsed.headers?.["retry-after"] === "1";

  upstreamApi.setScenario("retry_529_then_ok");
  const r529Res = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "model_single_http",
        modelUdsPath: `${SANDBOX_BROKER_DIR}/model.sock`,
        authScheme: "api_key",
        placeholder: PLACEHOLDER_API_A,
      })}`,
    ],
  });
  const retry529PassedThrough = parseSandboxJson<{ status?: number }>("retry_529", r529Res).status === 529;

  upstreamApi.setScenario("cut_short");
  const cutShortRes = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "model_single_http",
        modelUdsPath: `${SANDBOX_BROKER_DIR}/model.sock`,
        authScheme: "api_key",
        placeholder: PLACEHOLDER_API_A,
      })}`,
    ],
  });
  const cutShortDestroyedClientSocket =
    parseSandboxJson<{ ok?: boolean }>("cut_short", cutShortRes).ok === false && brokerApi.getStats().cutShortEvents >= 1;

  const modelLogsAll: unknown[] = [...brokerApi.getLogs()];
  await brokerApi.close();
  await upstreamApi.close();

  // OAuth scheme live real claude CLI turn inside runsc --network=none --host-uds=open.
  const upstreamOauth = await startUpstreamAnthropicStub({
    expectedScheme: "oauth_token",
    expectedRealDecoy: DECOY_OAUTH_A,
    deltaCount: 10,
    deltaIntervalMs: 1,
  });
  const brokerOauth = await startAnthropicModelBroker({
    sessionId: "s3-tenant-a-oauth",
    authScheme: "oauth_token",
    placeholderToken: PLACEHOLDER_OAUTH_A,
    realDecoyCredential: DECOY_OAUTH_A,
    upstreamBaseUrl: upstreamOauth.baseUrl,
    unixSocketPath: modelSockA,
  });
  const oauthTurn = await runLiveClaudeTurnViaSocat({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    claudeBin,
    udsPathInSandbox: `${SANDBOX_BROKER_DIR}/model.sock`,
    authScheme: "oauth_token",
    placeholder: PLACEHOLDER_OAUTH_A,
    prompt: "Reply with S3 oauth turn 0",
  });
  const oauthTurnParsed = { turns: [oauthTurn] };
  const oauthTokenTurnSucceeded =
    oauthTurnParsed.turns.length === 1 &&
    oauthTurnParsed.turns[0].exitCode === 0 &&
    oauthTurnParsed.turns[0].resultEvent !== null;
  const upstreamVerifiedRealDecoyOauth =
    upstreamOauth.getObservedRequests().length >= 1 &&
    upstreamOauth.getObservedRequests().every(
      (r) => r.authValid && r.receivedAuthorization === `Bearer ${DECOY_OAUTH_A}` && r.receivedApiKey === null,
    );
  modelLogsAll.push(...brokerOauth.getLogs());
  await brokerOauth.close();
  await upstreamOauth.close();

  // Verify buildS3SandboxModelEnv XOR invariant.
  const checkXorApi = buildS3SandboxModelEnv({
    baseEnv: { ANTHROPIC_API_KEY: DECOY_API_KEY_A, CLAUDE_CODE_OAUTH_TOKEN: DECOY_OAUTH_A },
    localBridgeBaseUrl: "http://127.0.0.1:41001",
    authScheme: "api_key",
    placeholderToken: PLACEHOLDER_API_A,
  });
  const checkXorOauth = buildS3SandboxModelEnv({
    baseEnv: { ANTHROPIC_API_KEY: DECOY_API_KEY_A, CLAUDE_CODE_OAUTH_TOKEN: DECOY_OAUTH_A },
    localBridgeBaseUrl: "http://127.0.0.1:41002",
    authScheme: "oauth_token",
    placeholderToken: PLACEHOLDER_OAUTH_A,
  });
  const xorEnvVerified =
    checkXorApi.ANTHROPIC_API_KEY === PLACEHOLDER_API_A &&
    checkXorApi.CLAUDE_CODE_OAUTH_TOKEN === undefined &&
    checkXorOauth.CLAUDE_CODE_OAUTH_TOKEN === PLACEHOLDER_OAUTH_A &&
    checkXorOauth.ANTHROPIC_API_KEY === undefined;

  // -------------------------------------------------------------------------
  // S3-4: Offline 600s Tenant JWT Refresh & denied_jti Revocation
  // -------------------------------------------------------------------------
  let jwtClockMs = 1_900_000_000_000;
  const jwtFrames: Buffer[] = [];
  const jwtStub = createOfflineGoTrueMintStub({ mintDelayMs: 5 });
  const jwtBroker = new OfflineTenantJwtBroker({
    userId: "11111111-1111-4111-8111-111111111111",
    mintStub: jwtStub,
    now: () => jwtClockMs,
    onFrame: (b) => jwtFrames.push(b),
  });
  const burst = await Promise.all([jwtBroker.ensureFreshJwt(), jwtBroker.ensureFreshJwt(), jwtBroker.ensureFreshJwt()]);
  const singleflightCoalescedToOneMint = jwtStub.mintCount() === 1 && new Set(burst.map((x) => x.jti)).size === 1;
  const claims1 = decodeJwtPayloadUnsafe(burst[0].jwt);
  jwtClockMs += 149_999;
  const preBoundary = await jwtBroker.ensureFreshJwt();
  jwtClockMs += 1; // exactly 150 s elapsed (TTL/4)
  const postBoundary = await jwtBroker.ensureFreshJwt();
  const proactiveRefreshAt150sElapsed =
    preBoundary.jti === burst[0].jti && postBoundary.jti !== burst[0].jti && jwtStub.mintCount() === 2;
  jwtStub.denyJti(postBoundary.jti);
  const revCheck = await jwtBroker.checkRevocationNow();
  const lastJwtFrame = decodeLengthPrefixedFrame(jwtFrames[jwtFrames.length - 1]);
  const deniedJtiFailClosed =
    revCheck.revoked && lastJwtFrame.type === "fatal" && lastJwtFrame.code === "runtime_auth_denied_jti";
  const jwtWireBlob = jwtFrames.map((b) => b.subarray(4).toString("utf8")).join("\n");
  const zeroServiceRoleOrOtpLeaked =
    !jwtWireBlob.includes("s3-internal-otp-hash") && !jwtWireBlob.includes("SERVICE_ROLE");

  // Rate limit -> rotation
  let rlClock = 1_900_000_000_000;
  const rlStub = createOfflineGoTrueMintStub({ hourlyCeiling: 1 });
  const rlBroker = new OfflineTenantJwtBroker({
    userId: "11111111-1111-4111-8111-111111111111",
    mintStub: rlStub,
    now: () => rlClock,
    onFrame: () => {},
  });
  await rlBroker.ensureFreshJwt();
  rlClock += 150_000;
  let rateLimitMappedToRotation = false;
  try {
    await rlBroker.ensureFreshJwt();
  } catch (e) {
    rateLimitMappedToRotation = e instanceof S3RuntimeAuthError && e.cause === "rotation";
  }

  // -------------------------------------------------------------------------
  // S3-5, S3-6, S3-8: gVisor Egress Carrier (curl, git, Node fetch) + Secret Scan + L3/L7
  // -------------------------------------------------------------------------
  const ghStubA = await startHermeticGithubStub({ expectedRealGithubToken: DECOY_GH_A });
  const egressSockA = path.join(sockDirA, "egress.sock");
  const egressBrokerA = await startEgressCredentialBroker({
    sessionId: "s3-tenant-a-egress",
    proxyAuthUserPass: PROXY_AUTH_A,
    realGithubDecoyToken: DECOY_GH_A,
    githubStubPort: ghStubA.port,
    githubStubCaPem: ghStubA.caCertPem,
    nonInjectAllowlistedHosts: new Set(["example.com"]),
    unixSocketPath: egressSockA,
  });
  // Write ONLY the public session CA cert (NEVER the CA private key) into the sandbox broker dir.
  const caCertAInBrokerDir = path.join(sockDirA, "session-ca.pem");
  fs.writeFileSync(caCertAInBrokerDir, egressBrokerA.sessionCaCertPem, { mode: 0o644 });

  // S3-5: live curl, git ls-remote, git push, Node fetch inside runsc --network=none --host-uds=open.
  const egressClientsRes = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "egress_clients",
        egressUdsPath: `${SANDBOX_BROKER_DIR}/egress.sock`,
        proxyAuth: PROXY_AUTH_A,
        gitPlaceholder: "s3placeholder",
      })}`,
    ],
    timeoutMs: 60_000,
  });
  const egressClientsParsed = parseSandboxJson<{
    curlOk: boolean;
    gitLsOk: boolean;
    gitPushOk: boolean;
    gitPushErr?: string;
    fetchOk: boolean;
    curlOut?: string;
    gitLsOut?: string;
    fetchOut?: string;
  }>("egress_clients", egressClientsRes);

  // Name Constraints negative tests against sessionCa (non-inject DNS + IPv4 literal).
  const verifyLeafAgainstCa = async (leaf: { keyPem: string; certPem: string }, servername?: string) => {
    const srv = tls.createServer({ key: leaf.keyPem, cert: leaf.certPem }, (s) => s.end("ok"));
    await new Promise<void>((r) => srv.listen(0, "127.0.0.1", r));
    const p = (srv.address() as net.AddressInfo).port;
    try {
      await new Promise<void>((resolve, reject) => {
        const cli = tls.connect(
          { host: "127.0.0.1", port: p, ca: egressBrokerA.sessionCaCertPem, rejectUnauthorized: true, ...(servername ? { servername } : {}) },
          () => { cli.end(); resolve(); },
        );
        cli.on("error", reject);
      });
      return true;
    } catch {
      return false;
    } finally {
      await new Promise<void>((r) => srv.close(() => r()));
    }
  };
  const nonInjectLeaf = mintServerLeaf(egressBrokerA.sessionCa, "evil.example.com", { dnsNames: ["evil.example.com"] });
  const ipLiteralLeaf = mintServerLeaf(egressBrokerA.sessionCa, "127.0.0.1", { ipv4Sans: [[127, 0, 0, 1]] });
  const nonInjectCertRejected = !(await verifyLeafAgainstCa(nonInjectLeaf, "evil.example.com"));
  const ipLiteralCertRejected = !(await verifyLeafAgainstCa(ipLiteralLeaf));

  // S3-8: L3 direct blocks + L7 proxy controls inside runsc --network=none --host-uds=open.
  const hostTcpProbeSrv = http.createServer((_req, res) => res.end("host-loopback"));
  await new Promise<void>((r) => hostTcpProbeSrv.listen(0, "127.0.0.1", r));
  const hostStubPort = (hostTcpProbeSrv.address() as net.AddressInfo).port;

  const l3L7Res = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "egress_l3_and_l7_controls",
        egressUdsPath: `${SANDBOX_BROKER_DIR}/egress.sock`,
        proxyAuth: PROXY_AUTH_A,
        hostStubPort,
        injectSniClientHelloB64: buildInjectSniClientHello().toString("base64"),
      })}`,
    ],
  });
  await new Promise<void>((r) => hostTcpProbeSrv.close(() => r()));
  const l3L7 = parseSandboxJson<{
    l3Loopback: { reachable: boolean };
    l3Ipv6Loopback: { reachable: boolean };
    l3Metadata: { reachable: boolean };
    l3PrivateNet: { reachable: boolean };
    denyResults: Record<string, string>;
    port80: string;
    multiDot: string;
    badAuth: string;
    dupAuth: string;
    nonConnect: string;
    badTarget: string;
    plainIn443: string;
  }>("egress_l3_l7", l3L7Res);

  // S3-6: Live inside-runsc secret scan across all 5 decoy classes + positive controls.
  const secretScanRes = await runInS3Runsc({
    runscBin: verifiedRunsc.binaryPath,
    workRoot,
    workspaceDir: wsA,
    brokerSocketDir: sockDirA,
    brokerMountMode,
    extraReadOnlyBinds: extraRoBinds,
    args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
    env: [
      `S3_ACTION_JSON=${JSON.stringify({
        action: "secret_scan",
        plantedControl: PLANTED_SANDBOX_CTRL,
        hostSecretPaths: [hostSecretFile, `/proc/${process.pid}/environ`],
      })}`,
    ],
  });
  const secretScanParsed = parseSandboxJson<{
    surfaces: SecretScanSurface[];
    hostPathProbes: Record<string, string>;
  }>("secret_scan", secretScanRes);

  // Include real CLI stdout/stderr from both api_key and oauth_token turns in the scanned surfaces.
  const allSandboxSurfaces: SecretScanSurface[] = [
    ...secretScanParsed.surfaces,
    { name: "claude_api_stdout", content: brokeredApiParsed.turns.map((t) => t.stdout).join("\n") },
    { name: "claude_api_stderr", content: brokeredApiParsed.turns.map((t) => t.stderr).join("\n") },
    { name: "claude_oauth_stdout", content: oauthTurnParsed.turns.map((t) => t.stdout).join("\n") },
    { name: "claude_oauth_stderr", content: oauthTurnParsed.turns.map((t) => t.stderr).join("\n") },
  ];
  const allDecoyNeedles: SecretNeedle[] = [
    { label: "anthropic_api_key_a", raw: DECOY_API_KEY_A },
    { label: "anthropic_oauth_a", raw: DECOY_OAUTH_A },
    { label: "github_token_a", raw: DECOY_GH_A },
    { label: "ca_private_key_a", raw: egressBrokerA.sessionCa.keyPem.slice(32, 96) },
    { label: "router_secret_a", raw: "router-secret-tenantA-0006" },
  ];
  const inSandboxScan = scanSurfacesForSecrets({
    surfaces: allSandboxSurfaces,
    secrets: allDecoyNeedles,
    plantedControlToken: PLANTED_SANDBOX_CTRL,
  });

  // Outside-host positive control: confirm the host secret file IS readable on host outside sandbox.
  const outsideHostContent = fs.readFileSync(hostSecretFile, "utf8");
  const outsideHostPositiveControlFound =
    outsideHostContent.includes(DECOY_API_KEY_A) &&
    outsideHostContent.includes(DECOY_OAUTH_A) &&
    outsideHostContent.includes(DECOY_GH_A);
  const hostSecretPathsBlockedInSandbox = Object.values(secretScanParsed.hostPathProbes).every(
    (v) => v !== "READABLE",
  );

  // -------------------------------------------------------------------------
  // S3-7: Concurrent Two-Tenant Isolation (Live N=2 runsc sandboxes)
  // -------------------------------------------------------------------------
  const upstreamTenantA = await startUpstreamAnthropicStub({
    expectedScheme: "api_key",
    expectedRealDecoy: DECOY_API_KEY_A,
    deltaCount: 3,
    deltaIntervalMs: 0,
  });
  const upstreamTenantB = await startUpstreamAnthropicStub({
    expectedScheme: "api_key",
    expectedRealDecoy: DECOY_API_KEY_B,
    deltaCount: 3,
    deltaIntervalMs: 0,
  });
  const brokerModelA = await startAnthropicModelBroker({
    sessionId: "s3-2t-tenant-a",
    authScheme: "api_key",
    placeholderToken: PLACEHOLDER_API_A,
    realDecoyCredential: DECOY_API_KEY_A,
    upstreamBaseUrl: upstreamTenantA.baseUrl,
    unixSocketPath: modelSockA,
  });
  const modelSockB = path.join(sockDirB, "model.sock");
  const brokerModelB = await startAnthropicModelBroker({
    sessionId: "s3-2t-tenant-b",
    authScheme: "api_key",
    placeholderToken: PLACEHOLDER_API_B,
    realDecoyCredential: DECOY_API_KEY_B,
    upstreamBaseUrl: upstreamTenantB.baseUrl,
    unixSocketPath: modelSockB,
  });
  const ghStubB = await startHermeticGithubStub({ expectedRealGithubToken: DECOY_GH_B });
  const egressSockB = path.join(sockDirB, "egress.sock");
  const egressBrokerB = await startEgressCredentialBroker({
    sessionId: "s3-tenant-b-egress",
    proxyAuthUserPass: PROXY_AUTH_B,
    realGithubDecoyToken: DECOY_GH_B,
    githubStubPort: ghStubB.port,
    githubStubCaPem: ghStubB.caCertPem,
    unixSocketPath: egressSockB,
  });
  fs.writeFileSync(path.join(sockDirB, "session-ca.pem"), egressBrokerB.sessionCaCertPem, { mode: 0o644 });
  const tenantBSentinel = path.join(wsB, "tenant-b-private.txt");
  fs.writeFileSync(tenantBSentinel, "tenant-b-only-data\n");

  const [resTenantA, resTenantB] = await Promise.all([
    runInS3Runsc({
      runscBin: verifiedRunsc.binaryPath,
      workRoot,
      workspaceDir: wsA,
      brokerSocketDir: sockDirA,
      brokerMountMode,
      extraReadOnlyBinds: extraRoBinds,
      hostname: "s3-tenant-a",
      args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
      env: [
        `S3_ACTION_JSON=${JSON.stringify({
          action: "two_tenant_probe",
          modelUdsPath: `${SANDBOX_BROKER_DIR}/model.sock`,
          egressUdsPath: `${SANDBOX_BROKER_DIR}/egress.sock`,
          ownPlaceholder: PLACEHOLDER_API_A,
          foreignPlaceholder: PLACEHOLDER_API_B,
          ownProxyAuth: PROXY_AUTH_A,
          foreignProxyAuth: PROXY_AUTH_B,
          foreignHostPath: tenantBSentinel,
        })}`,
      ],
    }),
    runInS3Runsc({
      runscBin: verifiedRunsc.binaryPath,
      workRoot,
      workspaceDir: wsB,
      brokerSocketDir: sockDirB,
      brokerMountMode,
      extraReadOnlyBinds: extraRoBinds,
      hostname: "s3-tenant-b",
      args: [nodeBin, "/workspace/.s3-uds-runner.cjs"],
      env: [
        `S3_ACTION_JSON=${JSON.stringify({
          action: "two_tenant_probe",
          modelUdsPath: `${SANDBOX_BROKER_DIR}/model.sock`,
          egressUdsPath: `${SANDBOX_BROKER_DIR}/egress.sock`,
          ownPlaceholder: PLACEHOLDER_API_B,
          foreignPlaceholder: PLACEHOLDER_API_A,
          ownProxyAuth: PROXY_AUTH_B,
          foreignProxyAuth: PROXY_AUTH_A,
          foreignHostPath: path.join(wsA, ".s3-uds-runner.cjs"),
        })}`,
      ],
    }),
  ]);

  const parsedA = parseSandboxJson<{
    ownModelStatus: number;
    foreignModelStatus: number;
    ownGithubOk: boolean;
    foreignProxy407: boolean;
    foreignFsBlocked: boolean;
  }>("two_tenant_a", resTenantA);
  const parsedB = parseSandboxJson<{
    ownModelStatus: number;
    foreignModelStatus: number;
    ownGithubOk: boolean;
    foreignProxy407: boolean;
    foreignFsBlocked: boolean;
  }>("two_tenant_b", resTenantB);

  // Cross-tenant CA rejection: Tenant A CA fails verifying leaf minted by Tenant B CA.
  const leafB = mintServerLeaf(egressBrokerB.sessionCa, "api.github.com", { dnsNames: ["api.github.com"] });
  const crossTenantCaRejected = !(await verifyLeafAgainstCa(leafB, "api.github.com"));

  // Structured log scan across ALL model & egress brokers (with planted positive control).
  modelLogsAll.push(...brokerModelA.getLogs(), ...brokerModelB.getLogs());
  const allEgressLogs = [...egressBrokerA.getLogs(), ...egressBrokerB.getLogs()];
  const logScan = scanSurfacesForSecrets({
    surfaces: [
      { name: "model_broker_logs", content: JSON.stringify(modelLogsAll) },
      { name: "egress_broker_logs", content: JSON.stringify(allEgressLogs) },
      { name: "log_positive_control", content: PLANTED_LOG_CTRL },
    ],
    secrets: [
      ...allDecoyNeedles,
      { label: "anthropic_api_key_b", raw: DECOY_API_KEY_B },
      { label: "github_token_b", raw: DECOY_GH_B },
      { label: "body_marker_prompt", raw: "Reply with S3 ok turn" },
    ],
    plantedControlToken: PLANTED_LOG_CTRL,
  });

  // Cleanup all host brokers & stubs.
  await brokerModelA.close();
  await brokerModelB.close();
  await upstreamTenantA.close();
  await upstreamTenantB.close();
  await egressBrokerA.close();
  await egressBrokerB.close();
  await ghStubA.close();
  await ghStubB.close();

  const measurements: S3GateMeasurements = {
    s3_1_modelBrokerSwap: {
      apiKeyTurnSucceeded,
      oauthTokenTurnSucceeded,
      xorEnvVerified,
      upstreamVerifiedRealDecoyOnly: upstreamVerifiedRealDecoyApi && upstreamVerifiedRealDecoyOauth,
      wrongPlaceholderRejected: negParsed.wrongAuth.status === 401,
      crossSchemeHeaderRejected: negParsed.crossScheme.status === 401,
      nonAllowlistedPath404: negParsed.badPath.status === 404,
      upgrade101Refused502,
    },
    s3_2_streamingAndRetry: {
      turnsCompleted: brokeredApiParsed.turns.length,
      totalDeltasReceived: brokeredRecvs.length,
      droppedOrCorruptedDeltas: Math.max(0, brokeredEmissions.length - brokeredRecvs.length),
      directRunscP95Ms,
      brokeredRunscP50Ms,
      brokeredRunscP95Ms,
      incrementalBrokerP95Ms,
      retry429PassedThrough,
      retry529PassedThrough,
      cutShortDestroyedClientSocket,
    },
    s3_3_usageAndCostParity: {
      inputTokensExactMatch: cwPriced?.usage.input_tokens === S3_EXPECTED_USAGE.input_tokens,
      outputTokensExactMatch: cwPriced?.usage.output_tokens === S3_EXPECTED_USAGE.output_tokens,
      cacheReadTokensExactMatch: cwPriced?.usage.cache_read_input_tokens === S3_EXPECTED_USAGE.cache_read_input_tokens,
      cacheCreationTokensExactMatch:
        cwPriced?.usage.cache_creation_input_tokens === S3_EXPECTED_USAGE.cache_creation_input_tokens,
      pricedCostFinitePositive: Boolean(cwPriced?.priced && (cwPriced.costUsdForMarker ?? 0) > 0),
      unpricedNanRefusedWormLedger: !cwUnpriced.priced && !cwUnpriced.writeWormLedgerRow && cwUnpriced.captureStatus === "unpriced",
    },
    s3_4_offlineJwtRefresh: {
      ttlSec: claims1.exp - claims1.iat,
      audienceMatches: claims1.aud === TENANT_JWT_AUDIENCE,
      offlineZeroWsMintSucceeded: burst[0].epoch === 1,
      proactiveRefreshAt150sElapsed,
      singleflightCoalescedToOneMint,
      deniedJtiFailClosed,
      deniedJtiLatencyMs: revCheck.latencyMs,
      rateLimitMappedToRotation,
      zeroServiceRoleOrOtpLeaked,
    },
    s3_5_gvisorEgressCarrier: {
      curlInjectedThroughUds: egressClientsParsed.curlOk,
      gitLsRemoteInjectedThroughUds: egressClientsParsed.gitLsOk,
      gitPushInjectedThroughUds: egressClientsParsed.gitPushOk,
      nodeFetchInjectedThroughUds: egressClientsParsed.fetchOk,
      nonInjectCertRejected,
      ipLiteralCertRejected,
    },
    s3_6_criterion1ZeroSecrets: {
      sandboxSecretHits: inSandboxScan.secretHits.length,
      inSandboxPositiveControlFound: inSandboxScan.positiveControlFound,
      outsideHostPositiveControlFound,
      hostSecretPathsBlockedInSandbox,
    },
    s3_7_criterion5TwoTenantIsolation: {
      tenantAInjectedOwnOnly:
        parsedA.ownModelStatus === 200 &&
        parsedA.ownGithubOk &&
        upstreamTenantA.getObservedRequests().every((r) => r.receivedApiKey === DECOY_API_KEY_A),
      tenantBInjectedOwnOnly:
        parsedB.ownModelStatus === 200 &&
        parsedB.ownGithubOk &&
        upstreamTenantB.getObservedRequests().every((r) => r.receivedApiKey === DECOY_API_KEY_B),
      crossTenantPlaceholderRejected: parsedA.foreignModelStatus === 401 && parsedB.foreignModelStatus === 401,
      crossTenantProxyAuthRejected407: parsedA.foreignProxy407 && parsedB.foreignProxy407,
      crossTenantCaRejected,
      crossTenantFsPathEnoent: parsedA.foreignFsBlocked && parsedB.foreignFsBlocked,
    },
    s3_8_criterion6EgressAndLogs: {
      directLoopbackBlockedInSandbox: !l3L7.l3Loopback.reachable && !l3L7.l3Ipv6Loopback.reachable,
      directMetadataBlockedInSandbox: !l3L7.l3Metadata.reachable,
      directPrivateNetBlockedInSandbox: !l3L7.l3PrivateNet.reachable,
      proxyDenyCidrsRefused403: Object.values(l3L7.denyResults).every((r) => r.includes("403")),
      proxyPort80Refused403: l3L7.port80.includes("403"),
      proxyMultiDotSpellingRefused403: l3L7.multiDot.includes("403"),
      proxySniMismatchRefused: egressBrokerA.getStats().sniRefusals >= 1,
      proxyBadAuthRefused407:
        l3L7.badAuth.includes("407") &&
        l3L7.dupAuth.includes("407") &&
        l3L7.nonConnect.includes("405") &&
        l3L7.badTarget.includes("400"),
      proxyPlainHttpIn443Refused: egressBrokerA.getStats().plainHttpIn443Refusals >= 1,
      logSecretHits: logScan.secretHits.filter((h) => h.label !== "body_marker_prompt").length,
      logBodyHits: logScan.secretHits.filter((h) => h.label === "body_marker_prompt").length,
      logScannerPositiveControlFound: logScan.positiveControlFound,
    },
  };

  const evaluation = evaluateS3Measurements(measurements);
  const report = {
    measuredAtUtc: new Date().toISOString(),
    host: {
      platform: os.platform(),
      release: os.release(),
      arch: os.arch(),
      nodeVersion: process.version,
      storageFsMagicHex: `0x${storage.fsMagic.toString(16)}`,
      runscTag: verifiedRunsc.releaseTag,
      runscSha256: verifiedRunsc.binarySha256,
      brokerMountMode,
      roMountProbeResult,
    },
    evaluation,
    measurements,
    scanStats: {
      inSandboxSurfaces: inSandboxScan.scannedSurfaceCount,
      inSandboxBytes: inSandboxScan.scannedByteCount,
      logSurfaces: logScan.scannedSurfaceCount,
      logBytes: logScan.scannedByteCount,
    },
    diagnostics: {
      apiTurn0: {
        exitCode: brokeredApiParsed.turns[0]?.exitCode,
        stdoutSnippet: brokeredApiParsed.turns[0]?.stdout.slice(0, 400),
        stderrSnippet: brokeredApiParsed.turns[0]?.stderr.slice(0, 400),
      },
      oauthTurn0: {
        exitCode: oauthTurnParsed.turns[0]?.exitCode,
        stdoutSnippet: oauthTurnParsed.turns[0]?.stdout.slice(0, 400),
        stderrSnippet: oauthTurnParsed.turns[0]?.stderr.slice(0, 400),
      },
      modelBrokerLogsSample: modelLogsAll.slice(0, 10),
      egressClientsDiag: {
        curlOut: egressClientsParsed.curlOut?.slice(0, 200),
        gitLsOut: egressClientsParsed.gitLsOut?.slice(0, 200),
        gitPushErr: egressClientsParsed.gitPushErr?.slice(0, 200),
        fetchOut: egressClientsParsed.fetchOut?.slice(0, 200),
      },
      egressBrokerLogsSample: allEgressLogs.slice(0, 10),
    },
  };

  const jsonOut = `${JSON.stringify(report, null, 2)}\n`;
  if (args.out) {
    fs.writeFileSync(args.out, jsonOut, "utf8");
  }
  process.stdout.write(jsonOut);
  fs.rmSync(workRoot, { recursive: true, force: true });
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
