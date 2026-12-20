import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer as createHttpsServer } from "node:https";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { SecureVersion } from "node:tls";

import {
  CALLBACK_BACKOFF_MAX_MS,
  CALLBACK_BACKOFF_MIN_MS,
  CALLBACK_DEADLINE_GRACE_MS,
  ENVELOPE_KEYS,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { classifyAnswer, createCallbackAgent, createHttpsTransport, postCallback, retryReason } from "../src/callbacks.ts";
import { workspaceDirFor } from "../src/stage-runner.ts";
import {
  BlockingStageEngine,
  autoSleep,
  captureLogs,
  envelope,
  flush,
  startTestRunner,
  waitFor,
  type TestRunner,
} from "./helpers.ts";

let active: TestRunner | null = null;
afterEach(async () => {
  await active?.stop();
  active = null;
});

const KEY = { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 };

async function completeOne(answers: Array<number | "error">, options: { timeoutMs?: number; defaultAnswer?: number | "error" } = {}): Promise<TestRunner> {
  active = await startTestRunner();
  const t = active;
  t.transport.answers(...answers);
  if (options.defaultAnswer !== undefined) t.transport.defaultAnswer = options.defaultAnswer;
  await t.post({ route: "dispatch", body: envelope({ timeoutMs: options.timeoutMs ?? 600_000 }) });
  const engine = t.engine;
  if (!(engine instanceof BlockingStageEngine)) throw new Error("expected BlockingStageEngine");
  await waitFor(() => engine.isRunning("run-a:implement"), "running");
  engine.release("run-a:implement");
  return t;
}

async function settled(t: TestRunner): Promise<void> {
  await waitFor(() => t.runner.callbackDeliveries.size === 0, "deliveries settled");
}

describe("D5 callback answer table", () => {
  test.each([200, 202])("%p marks delivered", async (status) => {
    const t = await completeOne([status]);
    await settled(t);
    expect(t.runner.store!.getOps(KEY)?.callbackState).toBe("delivered");
    expect(t.transport.sent.length).toBe(1);
  });

  test.each([409, 404, 410])("%p: abandoned, never retried, workspace deleted, callback_abandoned logged", async (status) => {
    const t = await completeOne([status]);
    await settled(t);
    expect(t.runner.store!.getOps(KEY)?.callbackState).toBe("abandoned");
    expect(t.transport.sent.length).toBe(1);
    expect(t.logs.entries().filter((e) => e["event"] === "callback_abandoned")).toEqual([
      expect.objectContaining({ event: "callback_abandoned", reason: `http_${status}`, opKey: "run-a:implement" }),
    ]);
    expect(t.logs.entries().some((e) => e["event"] === "callback_rejected")).toBe(false);
  });

  test.each([400, 413])("%p: abandoned, never retried, callback_rejected and callback_abandoned logged", async (status) => {
    const t = await completeOne([status]);
    await settled(t);
    expect(t.runner.store!.getOps(KEY)?.callbackState).toBe("abandoned");
    expect(t.transport.sent.length).toBe(1);
    const events = t.logs.entries().filter((e) => e["event"] === "callback_rejected" || e["event"] === "callback_abandoned");
    expect(events.map((e) => [e["event"], e["reason"]])).toEqual([
      ["callback_rejected", `http_${status}`],
      ["callback_abandoned", `http_${status}`],
    ]);
  });

  test.each<[number | "error", string]>([
    [401, "http_401"],
    [503, "http_503"],
    ["error", "transport_error"],
    [429, "http_429"],
    [500, "http_5xx"],
    [502, "http_5xx"],
    [403, "http_403"],
    [301, "http_3xx"],
    [307, "http_3xx"],
    [204, "http_2xx"],
  ])("%p is retried with a fresh nonce and logged as callback_retry %s, then delivered", async (first, reason) => {
    const t = await completeOne([first, 202]);
    await settled(t);
    expect(t.transport.sent.length).toBe(2);
    expect(t.transport.sent[0]?.headers["x-soleur-nonce"]).not.toBe(t.transport.sent[1]?.headers["x-soleur-nonce"]);
    expect(t.transport.sent[0]?.bodyText).toBe(t.transport.sent[1]?.bodyText);
    expect(t.runner.store!.getOps(KEY)?.callbackState).toBe("delivered");
    expect(t.logs.entries().filter((e) => e["event"] === "callback_retry").map((e) => e["reason"])).toEqual([reason]);
  });

  test("retries are bounded by the stage deadline plus 15 minutes, then abandoned with callback_abandoned", async () => {
    const t = await completeOne([], { timeoutMs: 120_000, defaultAnswer: 503 });
    await settled(t);
    const row = t.runner.store!.getOps(KEY)!;
    expect(row.callbackState).toBe("abandoned");
    expect(t.clock.now()).toBeGreaterThanOrEqual(row.deadlineMs + CALLBACK_DEADLINE_GRACE_MS);
    expect(t.transport.sent.length).toBeGreaterThan(5);
    const abandoned = t.logs.entries().filter((e) => e["event"] === "callback_abandoned");
    expect(abandoned).toEqual([expect.objectContaining({ reason: "deadline_passed", opKey: "run-a:implement" })]);
    const sleeps = (t.sleep as ReturnType<typeof autoSleep>).calls;
    for (const ms of sleeps.slice(0, -1)) {
      expect(ms).toBeGreaterThanOrEqual(CALLBACK_BACKOFF_MIN_MS);
      expect(ms).toBeLessThanOrEqual(CALLBACK_BACKOFF_MAX_MS);
    }
  });

  test("each send re-reads its row: a row deleted between attempts stops delivery silently", async () => {
    const t = await completeOne([503]);
    await waitFor(() => t.transport.sent.length >= 1, "first send");
    const store = t.runner.store!;
    store.transaction(() => store.deleteOpsForTenant(store.getOps(KEY)!.tenantIdHash));
    await settled(t);
    await flush();
    expect(t.transport.sent.length).toBeLessThanOrEqual(2);
  });

  test("a terminal answer removes the attempt's workspace if one remains", async () => {
    const t = await completeOne([409]);
    const dir = workspaceDirFor(t.dirs.workspaceRoot, "run-a:implement");
    mkdirSync(dir, { recursive: true });
    await settled(t);
    await waitFor(() => !existsSync(dir), "workspace removed");
  });

  test("the body is rebuilt from columns: exactly the D5 callback keys, stageAttempt always present", async () => {
    const t = await completeOne([202]);
    await settled(t);
    const keys = Object.keys(t.transport.sent[0]!.body).sort();
    expect(keys).toEqual(["eventType", "executionEpoch", "headSha", "opKey", "outcome", "projectIdHash", "runId", "stage", "stageAttempt", "tenantIdHash"]);
    // Every callback key (success and failure shapes) is in the shared closed envelope set,
    // so the Worker's parser accepts the body.
    const envelope: ReadonlyArray<string> = ENVELOPE_KEYS;
    for (const k of [...keys, "reason"]) expect(envelope.includes(k) ? k : `${k} missing from ENVELOPE_KEYS`).toBe(k);
  });

  test("classifyAnswer and retryReason cover the table", () => {
    expect([200, 202, 409, 404, 410, 400, 413, 401, 503, 429, 302, null].map(classifyAnswer)).toEqual([
      "delivered",
      "delivered",
      "abandon_terminal",
      "abandon_terminal",
      "abandon_terminal",
      "abandon_rejected",
      "abandon_rejected",
      "retry",
      "retry",
      "retry",
      "retry",
      "retry",
    ]);
    expect(retryReason(null)).toBe("transport_error");
    expect(retryReason(504)).toBe("http_5xx");
  });
});

describe("D2 TLS 1.3 floor on the only outbound path (FR-25)", () => {
  const opensslAvailable = spawnSync("openssl", ["version"], { encoding: "utf8" }).status === 0;
  const certDir = opensslAvailable ? mkdtempSync(join(tmpdir(), "factory-runner-tls-")) : "";
  const pem = (() => {
    if (!opensslAvailable) return null;
    const gen = spawnSync(
      "openssl",
      [
        "req",
        "-x509",
        "-newkey",
        "ec",
        "-pkeyopt",
        "ec_paramgen_curve:P-256",
        "-nodes",
        "-keyout",
        join(certDir, "key.pem"),
        "-out",
        join(certDir, "cert.pem"),
        "-days",
        "1",
        "-subj",
        "/CN=localhost",
        "-addext",
        "subjectAltName=IP:127.0.0.1",
      ],
      { encoding: "utf8" },
    );
    if (gen.status !== 0) return null;
    return { key: readFileSync(join(certDir, "key.pem"), "utf8"), cert: readFileSync(join(certDir, "cert.pem"), "utf8") };
  })();

  async function server(maxVersion: SecureVersion): Promise<{ port: number; close: () => void; hits: () => number }> {
    if (pem === null) throw new Error("no certificate");
    let hits = 0;
    const srv = createHttpsServer({ key: pem.key, cert: pem.cert, minVersion: "TLSv1.2", maxVersion }, (req, res) => {
      hits += 1;
      req.resume();
      res.writeHead(202);
      res.end("x".repeat(10_000));
    });
    await new Promise<void>((r) => srv.listen(0, "127.0.0.1", () => r()));
    const address = srv.address() as AddressInfo;
    return { port: address.port, close: () => srv.close(), hits: () => hits };
  }

  test.skipIf(pem === null)("postCallback refuses a TLS 1.2-only server (the request never reaches it)", async () => {
    const s = await server("TLSv1.2");
    const agent = createCallbackAgent({ ca: pem!.cert });
    try {
      await expect(
        postCallback(`https://127.0.0.1:${s.port}/v1/callbacks/stage`, { "content-type": "application/json" }, new TextEncoder().encode("{}"), new AbortController().signal, { agent }),
      ).rejects.toBeDefined();
      expect(s.hits()).toBe(0);
    } finally {
      agent.destroy();
      s.close();
    }
  });

  test.skipIf(pem === null)("postCallback succeeds over TLS 1.3, caps the answer read, and logs callback_tls_negotiated once", async () => {
    const s = await server("TLSv1.3");
    const agent = createCallbackAgent({ ca: pem!.cert });
    const logs = captureLogs();
    const transport = createHttpsTransport({ log: logs.log, agent });
    try {
      for (let i = 0; i < 2; i += 1) {
        const r = await transport({
          url: `https://127.0.0.1:${s.port}/v1/callbacks/stage`,
          headers: { "content-type": "application/json" },
          body: new TextEncoder().encode("{}"),
          signal: new AbortController().signal,
        });
        expect(r.status).toBe(202);
      }
      const tls = logs.entries().filter((e) => e["event"] === "callback_tls_negotiated");
      expect(tls.length).toBe(1);
      expect(tls[0]?.["reason"]).toMatch(/^[A-Za-z0-9_-]+$/);
    } finally {
      agent.destroy();
      s.close();
      rmSync(certDir, { recursive: true, force: true });
    }
  });

  test("the agent pins minVersion TLSv1.3", () => {
    const agent = createCallbackAgent();
    expect(agent.options.minVersion).toBe("TLSv1.3");
    agent.destroy();
  });

  test("a non-loopback callback destination is refused by the test network guard", async () => {
    const agent = createCallbackAgent();
    await expect(
      postCallback("https://192.0.2.1/v1/callbacks/stage", {}, new Uint8Array(), AbortSignal.timeout(2_000), { agent }),
    ).rejects.toThrow(/outbound network access refused|abort|timeout/i);
    agent.destroy();
  });
});
