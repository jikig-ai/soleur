import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";

import { tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { RUNNER_WIRE_TABLE, isSignedResponse, parseReconcileReply } from "../../factory-orchestrator/contract/runner-wire.ts";
import {
  BlockingStageEngine,
  TENANT,
  TENANT_B,
  envelope,
  flush,
  isUnsigned,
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

async function boot(): Promise<TestRunner> {
  active = await startTestRunner();
  return active;
}

function blocking(t: TestRunner): BlockingStageEngine {
  if (!(t.engine instanceof BlockingStageEngine)) throw new Error("expected BlockingStageEngine");
  return t.engine;
}

async function reconcileBody(overrides: Record<string, unknown> = {}): Promise<Record<string, unknown>> {
  return {
    runId: "run-a",
    tenantIdHash: await tenantIdHash(TENANT),
    projectId: "project-a",
    stage: "implement",
    stageAttempt: 1,
    executionEpoch: 1,
    opKey: "run-a:implement",
    ...overrides,
  };
}

const observed = new Map<string, boolean>();
async function record(r: SignedResult, nowMs: number): Promise<boolean> {
  const signed = await verifySigned(r, nowMs);
  if (!signed) expect(isUnsigned(r.answer)).toBe(true);
  const code = typeof r.answer.json["code"] === "string" ? r.answer.json["code"] : null;
  observed.set(`${r.answer.status}:${code}`, signed);
  return signed;
}

describe("reconcile replies (FR-5, FR-9, FR-12, F2, T8)", () => {
  test("not_found echoes the request; signed 200 that the Worker parser accepts", async () => {
    const t = await boot();
    const r = await t.post({ route: "reconcile", body: await reconcileBody() });
    expect(r.answer.status).toBe(200);
    expect(await record(r, t.clock.now())).toBe(true);
    expect(r.answer.json).toEqual({
      status: 200,
      opKey: "run-a:implement",
      kind: "not_found",
      runId: "run-a",
      executionEpoch: 1,
      stageAttempt: 1,
      workspace: "absent",
    });
    const parsed = parseReconcileReply(r.answer.json, { opKey: "run-a:implement", runId: "run-a", executionEpoch: 1, stageAttempt: 1 });
    expect(parsed.ok).toBe(true);
  });

  test("found_running with workspace present, then found_completed with outcome and headSha", async () => {
    const t = await boot();
    await t.post({ route: "dispatch", body: envelope() });
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "running");
    const running = await t.post({ route: "reconcile", body: await reconcileBody() });
    expect(running.answer.json).toMatchObject({ kind: "found_running", workspace: "present", executionEpoch: 1, stageAttempt: 1 });
    blocking(t).release("run-a:implement", "c".repeat(40));
    await waitFor(() => t.runner.store!.countRunning() === 0, "completed");
    const done = await t.post({ route: "reconcile", body: await reconcileBody() });
    expect(done.answer.json).toEqual({
      status: 200,
      opKey: "run-a:implement",
      kind: "found_completed",
      runId: "run-a",
      executionEpoch: 1,
      stageAttempt: 1,
      outcome: "succeeded",
      headSha: "c".repeat(40),
      workspace: "absent",
    });
    expect(await verifySigned(done, t.clock.now())).toBe(true);
  });

  test("found_completed for a failed stage carries the closed reason and no headSha", async () => {
    const t = await boot();
    await t.post({ route: "dispatch", body: envelope() });
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "running");
    blocking(t).fail("run-a:implement");
    await waitFor(() => t.runner.store!.countRunning() === 0, "completed");
    const r = await t.post({ route: "reconcile", body: await reconcileBody() });
    expect(r.answer.json).toMatchObject({ kind: "found_completed", outcome: "failed", reason: "stage_error" });
    expect(r.answer.json["headSha"]).toBeUndefined();
  });

  test("reconcile returns the highest attempt (F2: an earlier running attempt reads as earlier)", async () => {
    const t = await boot();
    await t.post({ route: "dispatch", body: envelope() });
    await waitFor(() => blocking(t).isRunning("run-a:implement"), "running");
    blocking(t).fail("run-a:implement");
    await waitFor(() => t.runner.store!.countRunning() === 0, "attempt 1 done");
    await t.post({ route: "dispatch", body: envelope({ stageAttempt: 2 }) });
    const r = await t.post({ route: "reconcile", body: await reconcileBody({ stageAttempt: 3 }) });
    expect(r.answer.json).toMatchObject({ kind: "found_running", stageAttempt: 2 });
    const parsed = parseReconcileReply(r.answer.json, { opKey: "run-a:implement", runId: "run-a", executionEpoch: 1, stageAttempt: 3 });
    expect(parsed.ok && parsed.value.kind === "found_running" && parsed.value.attempt).toBe("earlier");
  });

  test("an opKey alone cannot read another tenant's row: another hash answers not_found", async () => {
    const t = await boot();
    await t.post({ route: "dispatch", body: envelope() });
    const r = await t.post({ route: "reconcile", body: await reconcileBody({ tenantIdHash: await tenantIdHash(TENANT_B) }) });
    expect(r.answer.json["kind"]).toBe("not_found");
  });

  test("410 tenant_erased is signed, answered from erased_tenants before ops, even with no ops row", async () => {
    const t = await boot();
    const hash = await tenantIdHash(TENANT);
    t.runner.store!.transaction(() => t.runner.store!.recordErasedTenant(hash, t.clock.now()));
    const r = await t.post({ route: "reconcile", body: await reconcileBody({ opKey: "run-q:implement", runId: "run-q" }) });
    expect(r.answer.status).toBe(410);
    expect(r.answer.json).toEqual({ status: 410, opKey: "run-q:implement", code: "tenant_erased" });
    expect(await record(r, t.clock.now())).toBe(true);
  });

  test("malformed reconcile is unsigned 400 invalid_envelope and writes nothing; raw tenantId is refused (T8)", async () => {
    const t = await boot();
    const before = t.runner.store!.counts();
    const raw = await t.post({ route: "reconcile", body: { ...(await reconcileBody()), tenantId: TENANT } });
    expect(raw.answer.status).toBe(400);
    expect(await record(raw, t.clock.now())).toBe(false);
    expect(t.runner.store!.counts()).toEqual(before);
  });

  test("FR-7: a replayed verified reconcile inside 300 s gets unsigned 401 nonce_replay", async () => {
    const t = await boot();
    const first = await t.post({ route: "reconcile", body: await reconcileBody() });
    expect(first.answer.status).toBe(200);
    const replay = await t.post({ route: "reconcile", body: await reconcileBody(), nonce: first.nonce });
    expect(replay.answer.status).toBe(401);
    expect(replay.answer.json).toEqual({ code: "nonce_replay" });
    expect(await record(replay, t.clock.now())).toBe(false);
    await flush();
  });

  test("FR-5: every reconcile wire-table row observed here has the stated signedness", () => {
    for (const row of RUNNER_WIRE_TABLE.reconcile) {
      const key = `${row.status}:${row.code}`;
      if (!observed.has(key)) continue;
      expect(`${key}=${String(observed.get(key))}`).toBe(`${key}=${String(row.signed)}`);
    }
    for (const key of ["200:null", "410:tenant_erased", "400:invalid_envelope", "401:nonce_replay"]) {
      expect(observed.has(key)).toBe(true);
    }
    expect(isSignedResponse("reconcile", 410, "tenant_erased")).toBe(true);
  });
});
