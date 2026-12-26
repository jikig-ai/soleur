// Node 24 runtime leg driver (ADR-352 Guard 3, plan task 0.3). Run by test/node-runtime.test.sh
// as `node apps/factory-runner/test/node-runtime.driver.ts` inside the digest-pinned node:24
// image with the production container's confinement (read-only root, uid 10001, tmpfs /tmp and
// /workspaces, no network). Runs only node:* and repo modules: no bun, no test framework.
//
// Cases: Node major is 24; store opens in WAL with every pragma read back; the contract loads
// through type stripping and every golden vector reproduces; src/main.ts starts and /health is
// ok; a signed dispatch returns a verified 202; that commit survives SIGKILL and a restart; the
// TLS 1.3 callback agent refuses a TLS 1.2-only server and succeeds over TLS 1.3; and
// `node --test test/store.node-check.ts` passes.
import { strict as assert } from "node:assert";
import { spawn, spawnSync, type ChildProcess } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { request as httpRequest } from "node:http";
import { createServer as createHttpsServer } from "node:https";
import type { AddressInfo } from "node:net";
import { join, resolve } from "node:path";
import type { SecureVersion } from "node:tls";

import { UTF8_ENCODER } from "../../factory-orchestrator/contract/bytes.ts";
import {
  HMAC_DIRECTIONS,
  createCanonicalHmacHeader,
  tenantIdHash,
  verifyCanonicalHmacResponse,
  verifyCanonicalHmacSignature,
  type HmacDirection,
} from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { RUNNER_PATHS, parseReconcileReply } from "../../factory-orchestrator/contract/runner-wire.ts";
import { createCallbackAgent, postCallback } from "../src/callbacks.ts";
import { MOUNT_SENTINEL_NAME, STORE_FILE_NAME } from "../src/config.ts";
import { RunnerStore } from "../src/store.ts";

const RUNNER_ROOT = resolve(import.meta.dirname, "..");
const CONTRACT = resolve(RUNNER_ROOT, "..", "factory-orchestrator", "contract");
const WORK = process.env["NODE_RUNTIME_WORK"] ?? "/tmp/node-runtime";
const CERT_DIR = process.env["NODE_RUNTIME_CERT_DIR"] ?? "";
const PORT = 8787;
const WORKER_ORIGIN = "https://soleur-factory-orchestrator-staging.soleur.workers.dev";
// Synthesized test-only secrets (cq-test-fixtures-synthesized-only).
const DISPATCH_SECRET = "node-runtime-dispatch-secret-synthetic-0000000000";
const CALLBACK_SECRET = "node-runtime-callback-secret-synthetic-1111111111";
const TENANT = "tenant-staging-node24";

let passed = 0;
async function check(name: string, fn: () => Promise<void> | void): Promise<void> {
  try {
    await fn();
    passed += 1;
    process.stdout.write(`ok - ${name}\n`);
  } catch (err) {
    process.stdout.write(`not ok - ${name}\n  ${err instanceof Error ? (err.stack ?? err.message) : String(err)}\n`);
    process.exitCode = 1;
  }
}

interface HttpAnswer {
  readonly status: number;
  readonly headers: Record<string, string | string[] | undefined>;
  readonly bodyBytes: Uint8Array;
  readonly json: unknown;
}

function http(method: string, path: string, headers: Record<string, string>, body?: Uint8Array): Promise<HttpAnswer> {
  return new Promise((resolveAnswer, reject) => {
    const req = httpRequest({ host: "127.0.0.1", port: PORT, method, path, headers }, (res) => {
      const chunks: Buffer[] = [];
      res.on("data", (c: Buffer) => chunks.push(c));
      res.on("end", () => {
        const bytes = new Uint8Array(Buffer.concat(chunks));
        let json: unknown = null;
        try {
          json = JSON.parse(new TextDecoder().decode(bytes));
        } catch {
          json = null;
        }
        resolveAnswer({ status: res.statusCode ?? 0, headers: res.headers, bodyBytes: bytes, json });
      });
    });
    req.on("error", reject);
    req.end(body === undefined ? undefined : Buffer.from(body));
  });
}

async function signedPost(route: "dispatch" | "reconcile", body: Record<string, unknown>, opKey: string, executionEpoch: string): Promise<{ answer: HttpAnswer; ok: boolean }> {
  const bodyBytes = UTF8_ENCODER.encode(JSON.stringify(body));
  const nonce = `node24-${randomBytes(16).toString("hex")}`;
  const timestampSec = String(Math.floor(Date.now() / 1000));
  const path = RUNNER_PATHS[route];
  const signature = await createCanonicalHmacHeader({
    secret: DISPATCH_SECRET,
    direction: "worker-to-runner",
    method: "POST",
    path,
    timestampSec,
    nonce,
    opKey,
    executionEpoch,
    bodyBytes,
  });
  const answer = await http("POST", path, {
    "content-type": "application/json",
    "x-soleur-timestamp": timestampSec,
    "x-soleur-nonce": nonce,
    "x-soleur-signature": signature,
    "soleur-op-key": opKey,
    "x-soleur-execution-epoch": executionEpoch,
  }, bodyBytes);
  const sig = answer.headers["x-soleur-signature"];
  const ts = answer.headers["x-soleur-timestamp"];
  const verdict = await verifyCanonicalHmacResponse({
    secret: DISPATCH_SECRET,
    request: { method: "POST", path, nonce, opKey, executionEpoch },
    status: answer.status,
    timestampSec: typeof ts === "string" ? ts : null,
    signatureHex: typeof sig === "string" ? sig : null,
    bodyBytes: answer.bodyBytes,
    nowMs: Date.now(),
  });
  return { answer, ok: verdict.ok };
}

const stateDir = join(WORK, "state");
const workspaceRoot = join(WORK, "workspaces");
const configPath = join(WORK, "runner.conf");
const secretsPath = join(WORK, "runner.secrets");

interface Started {
  readonly child: ChildProcess;
  readonly stdout: string[];
  readonly stderr: string[];
}

async function startMain(): Promise<Started> {
  const child = spawn(process.execPath, [join(RUNNER_ROOT, "src", "main.ts"), `--config=${configPath}`], { stdio: ["ignore", "pipe", "pipe"] });
  const stdout: string[] = [];
  const stderr: string[] = [];
  child.stdout?.on("data", (c: Buffer) => stdout.push(c.toString("utf8")));
  child.stderr?.on("data", (c: Buffer) => stderr.push(c.toString("utf8")));
  const deadline = Date.now() + 20_000;
  while (Date.now() < deadline) {
    if (child.exitCode !== null) throw new Error(`main.ts exited ${child.exitCode}: ${stdout.join("")}${stderr.join("")}`);
    try {
      const h = await http("GET", "/health", {});
      if (h.status === 200) return { child, stdout, stderr };
    } catch {
      // not listening yet
    }
    await new Promise((r) => setTimeout(r, 100));
  }
  child.kill("SIGKILL");
  throw new Error(`main.ts never reported /health ok: ${stdout.join("")}${stderr.join("")}`);
}

function exited(child: ChildProcess): Promise<number | null> {
  return new Promise((r) => {
    if (child.exitCode !== null || child.signalCode !== null) r(child.exitCode);
    else child.once("exit", (code) => r(code));
  });
}

/** stderr may carry only Node's own ExperimentalWarning for SQLite, nothing else. */
function assertQuietStderr(stderr: string[]): void {
  const lines = stderr.join("").split("\n").filter((l) => l.trim().length > 0);
  const unexpected = lines.filter((l) => !/ExperimentalWarning: SQLite is an experimental feature|--trace-warnings/.test(l));
  assert.deepEqual(unexpected, []);
}

await check("node major is 24 (the production base image)", () => {
  assert.equal(process.versions.node.split(".")[0], "24", `running ${process.version}`);
});

await check("0.3: the store opens in WAL with synchronous FULL, secure_delete and temp_store MEMORY read back", () => {
  const dir = join(WORK, "pragma");
  mkdirSync(dir, { recursive: true });
  const opened = RunnerStore.open(join(dir, STORE_FILE_NAME), Date.now());
  assert.ok(opened.ok, opened.ok ? "" : opened.reason);
  assert.deepEqual(opened.store.readPragmas(), { journalMode: "wal", synchronous: 2, secureDelete: 1, tempStore: 2 });
  opened.store.close();
  assert.ok(existsSync(join(dir, `${STORE_FILE_NAME}-wal`)) || existsSync(join(dir, STORE_FILE_NAME)));
});

await check("0.3: the contract loads through type stripping and every golden vector reproduces", async () => {
  const fixture = JSON.parse(readFileSync(join(CONTRACT, "fixtures", "canonical-hmac-golden-vectors.json"), "utf8")) as {
    vectors: ReadonlyArray<{
      id: string;
      omitDomainInCall: boolean;
      domain: string;
      direction: HmacDirection;
      method: string;
      path: string;
      timestampSec: string;
      nonce: string;
      opKey: string;
      executionEpoch: string;
      body: string;
      bodySha256Hex: string;
      hmacMaterial: string;
      expectedHex: string;
    }>;
  };
  assert.equal(fixture.vectors.length, 18);
  assert.deepEqual([...new Set(fixture.vectors.map((v) => v.direction))].sort(), Object.keys(HMAC_DIRECTIONS).sort());
  for (const v of fixture.vectors) {
    assert.equal(createHash("sha256").update(v.body, "utf8").digest("hex"), v.bodySha256Hex, v.id);
    const fields = {
      ...(v.omitDomainInCall ? {} : { domain: v.domain }),
      direction: v.direction,
      method: v.method,
      path: v.path,
      timestampSec: v.timestampSec,
      nonce: v.nonce,
      opKey: v.opKey,
      executionEpoch: v.executionEpoch,
      secret: v.hmacMaterial,
      bodyBytes: UTF8_ENCODER.encode(v.body),
    };
    assert.equal(await createCanonicalHmacHeader(fields), v.expectedHex, v.id);
    const verdict = await verifyCanonicalHmacSignature({ ...fields, signatureHex: v.expectedHex, nowMs: Number(v.timestampSec) * 1000 });
    assert.deepEqual(verdict, { ok: true }, v.id);
  }
});

// The service's own state layout, inside the container's tmpfs.
mkdirSync(stateDir, { recursive: true, mode: 0o700 });
mkdirSync(workspaceRoot, { recursive: true, mode: 0o700 });
writeFileSync(join(stateDir, MOUNT_SENTINEL_NAME), "");
writeFileSync(
  configPath,
  [
    "FACTORY_RUNNER_LISTEN_HOST=127.0.0.1",
    `FACTORY_RUNNER_PORT=${PORT}`,
    `WORKER_ORIGIN=${WORKER_ORIGIN}`,
    `FACTORY_RUNNER_STATE_DIR=${stateDir}`,
    `FACTORY_RUNNER_WORKSPACE_ROOT=${workspaceRoot}`,
    `FACTORY_RUNNER_SECRETS_FILE=${secretsPath}`,
    "",
  ].join("\n"),
);
writeFileSync(secretsPath, `FACTORY_RUNNER_DISPATCH_HMAC_SECRET=${DISPATCH_SECRET}\nCALLBACK_HMAC_SECRET=${CALLBACK_SECRET}\n`, { mode: 0o600 });
// An existing store (created 400 s ago) so the fresh-store window does not refuse dispatch.
{
  const pre = RunnerStore.open(join(stateDir, STORE_FILE_NAME), Date.now() - 400_000);
  assert.ok(pre.ok);
  pre.store.close();
}

const hash = await tenantIdHash(TENANT);
const opKey = "run-node24:implement";
const dispatchBody = {
  runId: "run-node24",
  tenantId: TENANT,
  projectId: "project-node24",
  repoId: "repo-node24",
  stage: "implement",
  stageAttempt: 1,
  executionEpoch: 1,
  opKey,
  timeoutMs: 600_000,
};

let first: Started | null = null;
await check("src/main.ts starts under Node 24 (no flags) and /health is ok with a quiet stderr", async () => {
  first = await startMain();
  const h = await http("GET", "/health", {});
  assert.equal(h.status, 200);
  assert.deepEqual(
    { ...(h.json as Record<string, unknown>), workspace_tmpfs_used_pct: 0 },
    { status: "ok", store: "mounted", secrets: "loaded", fresh_store: false, admission: "0/4", workspace_tmpfs_used_pct: 0 },
  );
  assertQuietStderr(first.stderr);
});

await check("a signed dispatch returns a 202 whose response signature verifies", async () => {
  assert.ok(first !== null);
  const r = await signedPost("dispatch", dispatchBody, opKey, "1");
  assert.equal(r.answer.status, 202);
  assert.ok(r.ok, "response signature did not verify");
});

await check("the dispatch commit survives SIGKILL and a restart (durable WAL commit), reconciled as found_completed", async () => {
  assert.ok(first !== null);
  const started: Started = first;
  started.child.kill("SIGKILL");
  await exited(started.child);
  const second = await startMain();
  try {
    const reconcileBody = { runId: "run-node24", tenantIdHash: hash, stage: "implement", stageAttempt: 1, executionEpoch: 1, opKey };
    const r = await signedPost("reconcile", reconcileBody, opKey, "1");
    assert.equal(r.answer.status, 200);
    assert.ok(r.ok, "reconcile response signature did not verify");
    const parsed = parseReconcileReply(r.answer.json, { runId: "run-node24", executionEpoch: 1, stageAttempt: 1, opKey });
    assert.ok(parsed.ok, JSON.stringify(r.answer.json));
    assert.equal(parsed.value.kind, "found_completed");
    for (const line of [...started.stdout, ...second.stdout].join("").split("\n").filter((l) => l.length > 0)) {
      assert.ok(!line.includes(TENANT), "a log line carried the raw tenant id");
      assert.ok(!line.includes(DISPATCH_SECRET) && !line.includes(CALLBACK_SECRET), "a log line carried a secret");
    }
    assertQuietStderr(second.stderr);
  } finally {
    second.child.kill("SIGTERM");
    assert.equal(await exited(second.child), 0);
  }
});

async function tlsServer(maxVersion: SecureVersion, key: string, cert: string): Promise<{ port: number; close: () => void; hits: () => number }> {
  let hits = 0;
  const srv = createHttpsServer({ key, cert, minVersion: "TLSv1.2", maxVersion }, (req, res) => {
    hits += 1;
    req.resume();
    res.writeHead(202);
    res.end();
  });
  await new Promise<void>((r) => srv.listen(0, "127.0.0.1", () => r()));
  return { port: (srv.address() as AddressInfo).port, close: () => srv.close(), hits: () => hits };
}

await check("the TLS 1.3 callback agent refuses a TLS 1.2-only server and succeeds over TLS 1.3", async () => {
  assert.ok(CERT_DIR.length > 0 && existsSync(join(CERT_DIR, "cert.pem")), "no certificate mounted (NODE_RUNTIME_CERT_DIR)");
  const key = readFileSync(join(CERT_DIR, "key.pem"), "utf8");
  const cert = readFileSync(join(CERT_DIR, "cert.pem"), "utf8");
  const body = UTF8_ENCODER.encode("{}");
  const old = await tlsServer("TLSv1.2", key, cert);
  const modern = await tlsServer("TLSv1.3", key, cert);
  const agent = createCallbackAgent({ ca: cert });
  try {
    await assert.rejects(postCallback(`https://127.0.0.1:${old.port}/v1/callbacks/stage`, {}, body, new AbortController().signal, { agent }));
    assert.equal(old.hits(), 0);
    let group: string | null = null;
    const answer = await postCallback(`https://127.0.0.1:${modern.port}/v1/callbacks/stage`, {}, body, new AbortController().signal, {
      agent,
      onSecureConnect: (g: string) => {
        group = g;
      },
    });
    assert.equal(answer.status, 202);
    process.stdout.write(`# negotiated key-exchange group: ${String(group)}\n`);
  } finally {
    agent.destroy();
    old.close();
    modern.close();
  }
});

await check("node --test test/store.node-check.ts", () => {
  const res = spawnSync(process.execPath, ["--test", join(RUNNER_ROOT, "test", "store.node-check.ts")], { encoding: "utf8", timeout: 120_000 });
  process.stdout.write(res.stdout.split("\n").map((l) => `#   ${l}`).join("\n") + "\n");
  assert.equal(res.status, 0, res.stderr);
});

process.stdout.write(`node-runtime: ${passed} passed, exit ${process.exitCode ?? 0}\n`);
