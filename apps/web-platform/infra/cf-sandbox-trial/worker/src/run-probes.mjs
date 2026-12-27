#!/usr/bin/env node
// (#9859 Arm D) Zero-public-route live probe driver for `soleur-cf-sandbox-trial`.
// Launches an ephemeral loopback-only `wrangler dev` proxy bound to the deployed Worker
// via `services: [{ binding: "TRIAL", service: <worker>, remote: true }]`, drives all
// Arm D synthetic probes, stops all sessions, and verifies zero active container instances.

import { spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { verifyTrialClean } from "./inventory.mjs";

const ACCOUNT_ID = process.env.CLOUDFLARE_ACCOUNT_ID ?? "";
const API_TOKEN = process.env.CLOUDFLARE_API_TOKEN ?? "";
const CONTROL_TOKEN = process.env.TRIAL_CONTROL_TOKEN ?? "";
const WORKER_NAME = process.env.TRIAL_WORKER_NAME ?? "soleur-cf-sandbox-trial";
const WRANGLER_BIN = process.env.WRANGLER_BIN ?? "wrangler";
const PORT = Number(process.env.TRIAL_PROBE_PROXY_PORT ?? "18789");

if (!ACCOUNT_ID || !API_TOKEN || !CONTROL_TOKEN) {
  console.error("Missing CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_API_TOKEN, or TRIAL_CONTROL_TOKEN");
  process.exit(1);
}

function buildMinimalWranglerEnv() {
  const env = {
    CLOUDFLARE_ACCOUNT_ID: ACCOUNT_ID,
    CLOUDFLARE_API_TOKEN: API_TOKEN,
    NO_COLOR: "1",
    CI: "1",
  };
  for (const key of ["PATH", "HOME", "TMPDIR", "TMP", "TEMP", "XDG_CONFIG_HOME", "SSL_CERT_FILE", "NODE_EXTRA_CA_CERTS"]) {
    if (process.env[key]) env[key] = process.env[key];
  }
  return env;
}

async function startLocalRemoteProxy() {
  const dir = mkdtempSync(join(tmpdir(), "cf-trial-probe-proxy-"));
  writeFileSync(
    join(dir, "wrangler.json"),
    JSON.stringify(
      {
        name: "cf-trial-local-probe-proxy",
        main: "proxy.mjs",
        compatibility_date: "2026-10-02",
        services: [{ binding: "TRIAL", service: WORKER_NAME, remote: true }],
      },
      null,
      2,
    ),
  );
  writeFileSync(
    join(dir, "proxy.mjs"),
    "export default { fetch(req, env) { return env.TRIAL.fetch(req); } };\n",
  );

  const proc = spawn(
    WRANGLER_BIN,
    [
      "dev",
      "--config",
      join(dir, "wrangler.json"),
      "--ip",
      "127.0.0.1",
      "--port",
      String(PORT),
      "--show-interactive-dev-session=false",
    ],
    {
      cwd: dir,
      env: buildMinimalWranglerEnv(),
      stdio: ["ignore", "pipe", "pipe"],
    },
  );

  const logs = [];
  const exitPromise = new Promise((resolve) => {
    proc.once("exit", (code, signal) => resolve({ code, signal }));
  });

  let stdoutBuf = "";
  let stderrBuf = "";
  let spawnErr = null;

  const ready = await new Promise((resolve) => {
    let settled = false;
    const finish = (ok) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      proc.stdout.off("data", onStdout);
      proc.stderr.off("data", onStderr);
      resolve(ok);
    };
    const timer = setTimeout(() => finish(false), 60_000);
    const pushLine = (line) => {
      const clean = line.replace(/\r$/, "");
      if (!clean) return;
      logs.push(clean);
      if (logs.length > 80) logs.shift();
      if (clean.includes(`Ready on http://127.0.0.1:${PORT}`)) {
        finish(true);
      }
    };
    const onStdout = (chunk) => {
      stdoutBuf += chunk.toString("utf8");
      const parts = stdoutBuf.split("\n");
      stdoutBuf = parts.pop() ?? "";
      for (const line of parts) pushLine(line);
      if (stdoutBuf.includes(`Ready on http://127.0.0.1:${PORT}`)) pushLine(stdoutBuf);
    };
    const onStderr = (chunk) => {
      stderrBuf += chunk.toString("utf8");
      const parts = stderrBuf.split("\n");
      stderrBuf = parts.pop() ?? "";
      for (const line of parts) pushLine(line);
      if (stderrBuf.includes(`Ready on http://127.0.0.1:${PORT}`)) pushLine(stderrBuf);
    };
    proc.stdout.on("data", onStdout);
    proc.stderr.on("data", onStderr);
    proc.once("error", (err) => {
      spawnErr = err;
      finish(false);
    });
    proc.once("exit", () => finish(false));
  });

  // Drain streams once ready so child process cannot block on full pipe buffers.
  proc.stdout.resume();
  proc.stderr.resume();

  if (!ready) {
    proc.kill("SIGKILL");
    await Promise.race([exitPromise, new Promise((r) => setTimeout(r, 2_000))]);
    rmSync(dir, { recursive: true, force: true });
    throw new Error(
      `Local remote-binding proxy failed to start (${spawnErr ? spawnErr.message : "timeout/exit"}):\n${logs.slice(-25).join("\n")}`,
    );
  }

  return {
    baseUrl: `http://127.0.0.1:${PORT}`,
    async stop() {
      proc.kill("SIGTERM");
      const killTimer = setTimeout(() => proc.kill("SIGKILL"), 3_000);
      try {
        await Promise.race([exitPromise, new Promise((r) => setTimeout(r, 5_000))]);
      } finally {
        clearTimeout(killTimer);
        rmSync(dir, { recursive: true, force: true });
      }
    },
  };
}

async function callTrial(baseUrl, path, { method = "GET", body, auth = true, timeoutMs = 90_000 } = {}) {
  const headers = {};
  if (auth) headers.Authorization = `Bearer ${CONTROL_TOKEN}`;
  if (body !== undefined) headers["Content-Type"] = "application/json";
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(timeoutMs),
  });
  const text = await res.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = null;
  }
  return { status: res.status, json, text: json ? undefined : text.slice(0, 500) };
}

async function runExecWithBootRetry(baseUrl, sessionId, probeId, bootOriginMs, maxAttempts = 10) {
  let last = null;
  for (let i = 1; i <= maxAttempts; i++) {
    last = await callTrial(baseUrl, "/probe/session/exec", {
      method: "POST",
      body: { sessionId, probeId },
    });
    if (last.status === 200 && last.json?.exitCode === 0) {
      return { ...last, attempts: i, readyWallMs: Date.now() - bootOriginMs };
    }
    const msg = `${last.json?.error ?? ""} ${last.json?.stderr ?? ""}`;
    if (i < maxAttempts && (last.status >= 500 || /not ready|starting|connect|refused|unavailable/i.test(msg))) {
      await new Promise((r) => setTimeout(r, 2_500));
      continue;
    }
    return { ...last, attempts: i, readyWallMs: Date.now() - bootOriginMs };
  }
  return { ...last, attempts: maxAttempts, readyWallMs: Date.now() - bootOriginMs };
}

const report = {
  event: "cf_trial.probe_report",
  timestamp: new Date().toISOString(),
  workerName: WORKER_NAME,
  checks: {},
};

const sessionA = `probe-a-${randomBytes(4).toString("hex")}`;
const sessionB = `probe-b-${randomBytes(4).toString("hex")}`;
const sessionC = `probe-c-${randomBytes(4).toString("hex")}`;
const decoyA = `trial-decoy-a-${randomBytes(12).toString("hex")}`;
const decoyB = `trial-decoy-b-${randomBytes(12).toString("hex")}`;
const decoyC = `trial-decoy-c-${randomBytes(12).toString("hex")}`;

let proxy = null;
try {
  proxy = await startLocalRemoteProxy();

  // 1. Unauthenticated rejection
  report.checks.unauthRejected = await callTrial(proxy.baseUrl, "/probe/zlib", { auth: false });

  // 2. workerd node:zlib compatibility
  report.checks.workerdZlib = await callTrial(proxy.baseUrl, "/probe/zlib");

  // 3. Runtime & ctx.container API introspection
  report.checks.runtime = await callTrial(proxy.baseUrl, "/probe/runtime");

  // 4. Start Tenant A (slot 1) + cold start timing
  const tStartA = Date.now();
  report.checks.startA = await callTrial(proxy.baseUrl, "/probe/session/start", {
    method: "POST",
    body: { sessionId: sessionA, tenantId: "tenant-a", decoyCredential: decoyA },
  });
  report.checks.startARpcMs = Date.now() - tStartA;

  // 5. Duplicate sessionId -> 409
  report.checks.duplicateA = await callTrial(proxy.baseUrl, "/probe/session/start", {
    method: "POST",
    body: { sessionId: sessionA, tenantId: "tenant-a", decoyCredential: decoyA },
  });

  // 6. Start Tenant B (slot 2)
  const tStartB = Date.now();
  report.checks.startB = await callTrial(proxy.baseUrl, "/probe/session/start", {
    method: "POST",
    body: { sessionId: sessionB, tenantId: "tenant-b", decoyCredential: decoyB },
  });
  report.checks.startBRpcMs = Date.now() - tStartB;

  // 7. 3rd concurrent session -> 429 max_instances_reached
  report.checks.slotCapC = await callTrial(proxy.baseUrl, "/probe/session/start", {
    method: "POST",
    body: { sessionId: sessionC, tenantId: "tenant-c", decoyCredential: decoyC },
  });

  // 8. In-container probes on Tenant A (with boot retry on first exec measuring true boot-to-ready)
  const probesA = [
    "env-secret-check",
    "ca-inspect",
    "claude-version",
    "egress-trace",
    "https-curl-default",
    "https-curl-ca",
    "https-curl-deny",
    "https-curl-hold",
    "https-node-stream",
    "https-node-default",
    "https-node-ca",
    "https-git-default",
    "https-git-ca",
    "https-gh-default",
    "https-gh-ca",
    "workspace-io",
  ];
  report.checks.execA = {};
  for (let i = 0; i < probesA.length; i++) {
    const probeId = probesA[i];
    report.checks.execA[probeId] = i === 0
      ? await runExecWithBootRetry(proxy.baseUrl, sessionA, probeId, tStartA)
      : await callTrial(proxy.baseUrl, "/probe/session/exec", {
          method: "POST",
          body: { sessionId: sessionA, probeId },
        });
  }

  // 9. Tenant B probes (C5 two-tenant isolation + C9 CA uniqueness across concurrent slots)
  report.checks.execB = {
    "ca-inspect": await runExecWithBootRetry(proxy.baseUrl, sessionB, "ca-inspect", tStartB),
    "https-curl-ca": await callTrial(proxy.baseUrl, "/probe/session/exec", {
      method: "POST",
      body: { sessionId: sessionB, probeId: "https-curl-ca" },
    }),
  };
} catch (err) {
  report.fatalError = err instanceof Error ? err.message : String(err);
} finally {
  if (proxy) {
    // Always stop all three synthetic session IDs (stop is idempotent if a session never started).
    report.checks.stopA = await callTrial(proxy.baseUrl, "/probe/session/stop", {
      method: "POST",
      body: { sessionId: sessionA },
    }).catch((e) => ({ error: e.message }));
    report.checks.stopB = await callTrial(proxy.baseUrl, "/probe/session/stop", {
      method: "POST",
      body: { sessionId: sessionB },
    }).catch((e) => ({ error: e.message }));
    report.checks.stopC = await callTrial(proxy.baseUrl, "/probe/session/stop", {
      method: "POST",
      body: { sessionId: sessionC },
    }).catch((e) => ({ error: e.message }));
    await proxy.stop();
  }
}

// 10. Verify zero lingering active container instances via Containers Inventory v2.
report.checks.inventoryCleanAfterStop = await verifyTrialClean({
  accountId: ACCOUNT_ID,
  token: API_TOKEN,
  prefix: WORKER_NAME,
  waitSeconds: 60,
}).catch((e) => ({ clean: false, error: e.message }));

const serialized = JSON.stringify(report, null, 2);
for (const secret of [CONTROL_TOKEN, API_TOKEN, decoyA, decoyB, decoyC]) {
  if (secret && serialized.includes(secret)) {
    console.error("REFUSED: probe report contained a secret or decoy credential.");
    process.exit(1);
  }
}
console.log(serialized);

const coreOk =
  !report.fatalError &&
  report.checks.unauthRejected?.status === 403 &&
  report.checks.startA?.status === 200 &&
  report.checks.duplicateA?.status === 409 &&
  report.checks.startB?.status === 200 &&
  report.checks.slotCapC?.status === 429 &&
  report.checks.inventoryCleanAfterStop?.clean === true;

if (!coreOk) {
  process.exitCode = 1;
}
