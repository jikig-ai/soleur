import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { existsSync } from "node:fs";

import { tenantIdHash, verifyCanonicalHmacSignature } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { UTF8_ENCODER } from "../../factory-orchestrator/contract/bytes.ts";
import {
  ADMISSION_CAP,
  RUNNER_WIRE_TABLE,
  STAGE_KILL_MARGIN_MS,
  isSignedResponse,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { SyntheticEngine, writeSyntheticRepo } from "../src/engine/synthetic.ts";
import { workspaceDirFor } from "../src/stage-runner.ts";
import {
  BlockingStageEngine,
  CALLBACK_SECRET,
  DISPATCH_SECRET,
  NON_SYNTHETIC_TENANT,
  TENANT,
  envelope,
  flush,
  isUnsigned,
  makeDirs,
  rawRequest,
  startTestRunner,
  verifySigned,
  waitFor,
  type SignedResult,
  type TestRunner,
} from "./helpers.ts";

let active: TestRunner | null = null;
afterEach(async () => {
  await active?.stop();
  active = null;
});

async function boot(options: Parameters<typeof startTestRunner>[0] = {}): Promise<TestRunner> {
  active = await startTestRunner(options);
  return active;
}

function blocking(t: TestRunner): BlockingStageEngine {
  if (!(t.engine instanceof BlockingStageEngine)) throw new Error("expected BlockingStageEngine");
  return t.engine;
}

function counts(t: TestRunner): { ops: number; nonces: number; erased: number } {
  const store = t.runner.store;
  if (store === null) throw new Error("store not open");
  return { ...store.counts() };
}

/** Observed (route, status, code) -> signed, checked against the wire table at the end. */
const observed = new Map<string, boolean>();
async function record(result: SignedResult, nowMs: number): Promise<{ signed: boolean; code: string | null }> {
  const code = typeof result.answer.json["code"] === "string" ? result.answer.json["code"] : null;
  const signed = await verifySigned(result, nowMs);
  if (!signed) expect(isUnsigned(result.answer)).toBe(true);
  observed.set(`${result.answer.status}:${code}`, signed);
  return { signed, code };
}

describe("dispatch accept (FR-5, FR-7, FR-9)", () => {
  test("a valid dispatch gets a signed 202 bound to its request, one running row and its nonce", async () => {
    const t = await boot();
    const res = await t.post({ route: "dispatch", body: envelope() });
    expect(res.answer.status).toBe(202);
    expect(await record(res, t.clock.now())).toEqual({ signed: true, code: null });
    expect(res.answer.json).toEqual({ status: 202, opKey: "run-a:implement" });
    const store = t.runner.store!;
    const row = store.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 });
    expect(row?.state).toBe("running");
    expect(row?.deadlineMs).toBe(t.clock.now() + 600_000);
    expect(row?.tenantIdHash).toBe(await tenantIdHash(TENANT));
    expect(store.hasNonce(res.nonce)).toBe(true);
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "stage started");
    expect(existsSync(workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 }))).toBe(true);
  });

  test("a signed response delivered against another request fails verification (binding)", async () => {
    const t = await boot();
    const a = await t.post({ route: "dispatch", body: envelope() });
    const b = await t.post({ route: "dispatch", body: envelope({ runId: "run-b", opKey: "run-b:implement" }) });
    expect(await verifySigned(a, t.clock.now())).toBe(true);
    expect(await verifySigned({ ...a, ref: b.ref }, t.clock.now())).toBe(false);
  });

  test("FR-7: the ordered event log shows COMMIT before the first response byte", async () => {
    const events: string[] = [];
    const t = await boot({ extra: { trace: (e) => events.push(e) } });
    events.length = 0;
    const res = await t.post({ route: "dispatch", body: envelope() });
    expect(res.answer.status).toBe(202);
    expect(events).toEqual(["commit", "response_write"]);
  });

  test("FR-7: a fault between the ops insert and the nonce insert rolls back both", async () => {
    let armed = true;
    const t = await boot({
      extra: {
        faults: {
          afterOpsInsert: () => {
            if (armed) throw new Error("injected fault");
          },
        },
      },
    });
    const before = counts(t);
    const res = await t.post({ route: "dispatch", body: envelope() });
    expect(res.answer.status).toBe(503);
    expect(res.answer.json).toEqual({ code: "state_store_unavailable" });
    expect(isUnsigned(res.answer)).toBe(true);
    expect(counts(t)).toEqual(before);
    expect(t.runner.store!.hasNonce(res.nonce)).toBe(false);
    expect(t.logs.entries().some((e) => e["event"] === "invariant_violation")).toBe(true);
    armed = false;
    const retry = await t.post({ route: "dispatch", body: envelope() });
    expect(retry.answer.status).toBe(202);
  });
});

describe("dispatch refusals: decided before any write (FR-9, FR-24, F21, D11)", () => {
  interface Case {
    readonly name: string;
    readonly setup?: (t: TestRunner) => Promise<void>;
    readonly body: (t: TestRunner) => Record<string, unknown> | string;
    readonly status: number;
    readonly code: string;
    readonly signed: boolean;
    readonly secret?: string;
    readonly skewMs?: number;
    readonly headers?: Record<string, string>;
    readonly signOpKey?: string;
  }
  const releaseFirst = async (t: TestRunner, overrides: Record<string, unknown> = {}): Promise<void> => {
    const first = await t.post({ route: "dispatch", body: envelope(overrides) });
    expect(first.answer.status).toBe(202);
    const opKey = String(envelope(overrides)["opKey"]);
    await waitFor(() => blocking(t).isRunning(opKey), "first stage running");
  };
  const fourRunning = async (t: TestRunner): Promise<void> => {
    for (let i = 0; i < ADMISSION_CAP; i += 1) {
      const res = await t.post({ route: "dispatch", body: envelope({ runId: `run-busy-${i}`, opKey: `run-busy-${i}:implement` }) });
      expect(res.answer.status).toBe(202);
    }
  };
  const cases: Case[] = [
    { name: "missing field", body: () => ({ ...envelope(), runId: undefined }), status: 400, code: "invalid_envelope", signed: false },
    { name: "unknown key", body: () => envelope({ extraKey: "x" }), status: 400, code: "invalid_envelope", signed: false },
    { name: "body not JSON", body: () => "{not json", status: 400, code: "invalid_envelope", signed: false },
    { name: "timeoutMs below the 120 s floor", body: () => envelope({ timeoutMs: 119_999 }), status: 400, code: "invalid_envelope", signed: false },
    {
      name: "F21: opKey embeds the raw tenant id",
      body: () => envelope({ opKey: `run-a:${TENANT}` }),
      status: 400,
      code: "invalid_envelope",
      signed: false,
    },
    { name: "F21: opKey embeds the tenant id in upper case", body: () => envelope({ opKey: `run-a:${TENANT.toUpperCase()}` }), status: 400, code: "invalid_envelope", signed: false },
    { name: "F21: runId embeds the raw tenant id", body: () => envelope({ runId: `r-${TENANT}`, opKey: "r-x:implement" }), status: 400, code: "invalid_envelope", signed: false },
    { name: "F21: projectId embeds the raw tenant id", body: () => envelope({ projectId: `p-${TENANT}` }), status: 400, code: "invalid_envelope", signed: false },
    { name: "F21: stage embeds the raw tenant id", body: () => envelope({ stage: `s-${TENANT}`, opKey: "run-a:s" }), status: 400, code: "invalid_envelope", signed: false },
    {
      name: "soleur-op-key header differs from the body",
      body: () => envelope(),
      headers: { "soleur-op-key": "run-z:implement" },
      status: 401,
      code: "invalid_signature",
      signed: false,
    },
    {
      name: "signed soleur-op-key differs from the body opKey",
      body: () => envelope(),
      signOpKey: "run-z:implement",
      status: 400,
      code: "invalid_envelope",
      signed: false,
    },
    {
      name: "tenant_erased",
      setup: async (t) => {
        const hash = await tenantIdHash(TENANT);
        t.runner.store!.transaction(() => t.runner.store!.recordErasedTenant(hash, t.clock.now()));
      },
      body: () => envelope(),
      status: 410,
      code: "tenant_erased",
      signed: true,
    },
    { name: "FR-24 tenant_not_admitted", body: () => envelope({ tenantId: NON_SYNTHETIC_TENANT }), status: 422, code: "tenant_not_admitted", signed: true },
    {
      name: "stage_timeout_exceeds_runner_cap",
      body: () => envelope({ timeoutMs: 82_800_001 }),
      status: 400,
      code: "stage_timeout_exceeds_runner_cap",
      signed: true,
    },
    {
      name: "stale_execution_epoch (a higher epoch exists)",
      setup: (t) => releaseFirst(t, { executionEpoch: 2 }),
      body: () => envelope({ executionEpoch: 1 }),
      status: 409,
      code: "stale_execution_epoch",
      signed: true,
    },
    {
      name: "stale_execution_epoch (same epoch, higher attempt exists)",
      setup: (t) => releaseFirst(t, { stageAttempt: 3 }),
      body: () => envelope({ stageAttempt: 2 }),
      status: 409,
      code: "stale_execution_epoch",
      signed: true,
    },
    {
      name: "duplicate_in_flight (running)",
      setup: (t) => releaseFirst(t),
      body: () => envelope(),
      status: 409,
      code: "duplicate_in_flight",
      signed: true,
    },
    {
      name: "attempt_in_flight writes no row",
      setup: (t) => releaseFirst(t),
      body: () => envelope({ stageAttempt: 2 }),
      status: 409,
      code: "attempt_in_flight",
      signed: true,
    },
    {
      name: "invariant: another opKey for the same (runId, stage)",
      setup: (t) => releaseFirst(t),
      body: () => envelope({ opKey: "run-a:implement:fallback" }),
      status: 400,
      code: "invalid_envelope",
      signed: false,
    },
    { name: "runner_busy", setup: fourRunning, body: () => envelope(), status: 429, code: "runner_busy", signed: false },
    { name: "invalid_signature (wrong secret)", body: () => envelope(), secret: CALLBACK_SECRET, status: 401, code: "invalid_signature", signed: false },
    { name: "invalid_signature (skew beyond 300 s)", body: () => envelope(), skewMs: 301_000, status: 401, code: "invalid_signature", signed: false },
  ];

  for (const c of cases) {
    test(`${c.name}: ${c.status} ${c.code} ${c.signed ? "signed" : "unsigned"}; rows unchanged; nonce ${c.signed ? "recorded" : "not written"}`, async () => {
      const t = await boot();
      await c.setup?.(t);
      const before = counts(t);
      const logCount = t.logs.lines.length;
      const res = await t.post({
        route: "dispatch",
        body: c.body(t),
        nowMs: t.clock.now() + (c.skewMs ?? 0),
        ...(c.secret !== undefined ? { secret: c.secret } : {}),
        ...(c.headers !== undefined ? { headers: c.headers } : {}),
        ...(c.signOpKey !== undefined ? { opKey: c.signOpKey } : {}),
      });
      expect(res.answer.status).toBe(c.status);
      expect(res.answer.json["code"]).toBe(c.code);
      const seen = await record(res, t.clock.now());
      expect(seen.signed).toBe(c.signed);
      expect(isSignedResponse("dispatch", c.status, c.code)).toBe(c.signed);
      const after = counts(t);
      expect(after.ops).toBe(before.ops);
      expect(after.nonces).toBe(before.nonces + (c.signed ? 1 : 0));
      if (c.signed) expect(res.answer.json).toEqual({ status: c.status, opKey: res.ref.opKey, code: c.code });
      else expect(res.answer.json).toEqual({ code: c.code });
      if (c.code === "runner_busy") expect(res.answer.headers["retry-after"]).toBe("30");
      const refused = t.logs.entries().slice(0).filter((e, i) => i >= logCount && e["event"] === "request_refused");
      expect(refused).toEqual([{ level: "warn", event: "request_refused", reason: c.code, route: "/v1/dispatch" }]);
    });
  }

  test("pipeline refusals are unsigned and logged: 404, 405, 415, 413", async () => {
    const t = await boot();
    const a = await rawRequest(t.port, { method: "POST", path: "/v1/other", headers: { "content-type": "application/json" }, body: "{}" });
    expect([a.status, a.json["code"]]).toEqual([404, "route_not_found"]);
    const b = await rawRequest(t.port, { method: "GET", path: "/v1/dispatch" });
    expect([b.status, b.json["code"]]).toEqual([405, "method_not_allowed"]);
    const c = await rawRequest(t.port, { method: "POST", path: "/v1/dispatch", headers: { "content-type": "text/plain" }, body: "{}" });
    expect([c.status, c.json["code"]]).toEqual([415, "unsupported_media_type"]);
    const d = await rawRequest(t.port, {
      method: "POST",
      path: "/v1/dispatch",
      headers: { "content-type": "application/json" },
      body: "x".repeat(65_537),
    });
    expect([d.status, d.json["code"]]).toEqual([413, "payload_too_large"]);
    for (const r of [a, b, c, d]) expect(isUnsigned(r)).toBe(true);
    const reasons = t.logs.entries().filter((e) => e["event"] === "request_refused").map((e) => e["reason"]);
    expect(reasons).toEqual(["route_not_found", "method_not_allowed", "unsupported_media_type", "payload_too_large"]);
    expect(counts(t).nonces).toBe(0);
  });

  test("FR-5: every dispatch wire-table row was observed with the signedness the table states", () => {
    const missing: string[] = [];
    for (const row of RUNNER_WIRE_TABLE.dispatch) {
      if (row.code === "nonce_store_fresh" || row.code === "state_store_unavailable" || row.code === "nonce_replay") continue; // nonce-fresh, state-mount, below
      const key = `${row.status}:${row.code}`;
      if (!observed.has(key)) missing.push(key);
      else expect(`${key}=${String(observed.get(key))}`).toBe(`${key}=${String(row.signed)}`);
    }
    expect(missing).toEqual([]);
  });
});

describe("duplicate re-send, replay and the opKey invariant (FR-7, FR-9)", () => {
  test("a completed duplicate is signed 409 duplicate_in_flight and re-sends the stored callback; its replay gets 401 nonce_replay and no re-send", async () => {
    const t = await boot();
    const first = await t.post({ route: "dispatch", body: envelope() });
    expect(first.answer.status).toBe(202);
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "running");
    blocking(t).release("run-a:implement", "b".repeat(40));
    await waitFor(() => t.transport.sent.length === 1, "first callback");
    await waitFor(() => t.runner.store!.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })?.callbackState === "delivered", "delivered");

    const dup = await t.post({ route: "dispatch", body: envelope() });
    expect(dup.answer.status).toBe(409);
    expect(dup.answer.json["code"]).toBe("duplicate_in_flight");
    expect(await verifySigned(dup, t.clock.now())).toBe(true);
    await waitFor(() => t.transport.sent.length === 2, "re-sent callback");
    expect(t.transport.sent[1]?.body["headSha"]).toBe("b".repeat(40));
    expect(t.transport.sent[1]?.headers["x-soleur-nonce"]).not.toBe(t.transport.sent[0]?.headers["x-soleur-nonce"]);

    const replay = await t.post({ route: "dispatch", body: envelope(), nonce: dup.nonce });
    expect(replay.answer.status).toBe(401);
    expect(replay.answer.json).toEqual({ code: "nonce_replay" });
    expect(isUnsigned(replay.answer)).toBe(true);
    await flush(10);
    expect(t.transport.sent.length).toBe(2);
  });

  test("a later attempt is admitted once the earlier one completes; the row count grows by one", async () => {
    const t = await boot();
    await t.post({ route: "dispatch", body: envelope() });
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "running");
    blocking(t).fail("run-a:implement");
    await waitFor(() => t.runner.store!.countRunning() === 0, "first completed");
    const second = await t.post({ route: "dispatch", body: envelope({ stageAttempt: 2 }) });
    expect(second.answer.status).toBe(202);
    expect(t.runner.store!.rowsForOpKey("run-a:implement").map((r) => r.stageAttempt)).toEqual([2, 1]);
  });
});

describe("stage lifecycle", () => {
  test("D11: a stage is killed at timeoutMs - 60 s with reason timeout, its workspace deleted and a timeout callback sent", async () => {
    const t = await boot();
    await t.post({ route: "dispatch", body: envelope({ timeoutMs: 120_000 }) });
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "running");
    const dir = workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 });
    expect(existsSync(dir)).toBe(true);
    t.clock.advance(120_000 - STAGE_KILL_MARGIN_MS - 1);
    await flush();
    expect(blocking(t).isRunning("run-a:implement")).toBe(true);
    t.clock.advance(1);
    await waitFor(() => t.transport.sent.length === 1, "timeout callback");
    const row = t.runner.store!.getOps({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 });
    expect(row).toMatchObject({ state: "completed", outcome: "failed", reason: "timeout" });
    expect(t.transport.sent[0]?.body).toMatchObject({ outcome: "failed", reason: "timeout", stageAttempt: 1 });
    expect(existsSync(dir)).toBe(false);
  });

  test("synthetic engine end to end: signed runner-to-worker callback with stageAttempt and the deterministic headSha", async () => {
    const dirs = makeDirs();
    const t = await boot({ engine: new SyntheticEngine(), dirs });
    const res = await t.post({ route: "dispatch", body: envelope() });
    expect(res.answer.status).toBe(202);
    await waitFor(() => t.transport.sent.length === 1, "callback");
    const sent = t.transport.sent[0]!;
    const scratch = makeDirs();
    const expected = writeSyntheticRepo(scratch.workspaceRoot, "run-a:implement");
    scratch.cleanup();
    expect(sent.body).toEqual({
      runId: "run-a",
      tenantIdHash: await tenantIdHash(TENANT),
      projectIdHash: sent.body["projectIdHash"],
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "run-a:implement",
      eventType: "stage.completed",
      outcome: "succeeded",
      headSha: expected,
    });
    expect(sent.url).toBe("https://soleur-factory-orchestrator-staging.soleur.workers.dev/v1/callbacks/stage");
    const verdict = await verifyCanonicalHmacSignature({
      secret: CALLBACK_SECRET,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: sent.headers["x-soleur-timestamp"] ?? "",
      nonce: sent.headers["x-soleur-nonce"] ?? "",
      opKey: sent.headers["soleur-op-key"] ?? "",
      executionEpoch: sent.headers["x-soleur-execution-epoch"] ?? "",
      bodyBytes: UTF8_ENCODER.encode(sent.bodyText),
      signatureHex: sent.headers["x-soleur-signature"] ?? "",
      nowMs: t.clock.now(),
    });
    expect(verdict.ok).toBe(true);
    expect(sent.bodyText.includes(TENANT)).toBe(false);
    expect(DISPATCH_SECRET).not.toBe(CALLBACK_SECRET);
    await waitFor(() => !existsSync(workspaceDirFor(dirs.workspaceRoot, { opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })), "workspace removed");
    await t.stop();
    active = null;
    dirs.cleanup();
  });
});
