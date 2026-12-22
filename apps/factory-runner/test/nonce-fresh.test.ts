import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";

import { tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { FRESH_STORE_WINDOW_MS } from "../../factory-orchestrator/contract/runner-wire.ts";
import { RunnerStore } from "../src/store.ts";
import { storePath } from "../src/state-mount.ts";
import { FakeClock, T0, TENANT, envelope, isUnsigned, makeDirs, startTestRunner, type TestRunner } from "./helpers.ts";

let active: TestRunner | null = null;
afterEach(async () => {
  await active?.stop();
  active = null;
});

describe("D6 fresh-store refusal and durable nonces (FR-7)", () => {
  test("given a fresh store created at T, a valid dispatch timestamped T+10 s gets unsigned 503 nonce_store_fresh and no row", async () => {
    const clock = new FakeClock(T0);
    active = await startTestRunner({ fresh: true, clock });
    const t = active;
    expect(t.runner.store!.createdAtMs).toBe(T0);
    clock.advance(10_000);
    const r = await t.post({ route: "dispatch", body: envelope() });
    expect(r.answer.status).toBe(503);
    expect(r.answer.json).toEqual({ code: "nonce_store_fresh" });
    expect(isUnsigned(r.answer)).toBe(true);
    expect(t.runner.store!.counts()).toEqual({ ops: 0, nonces: 0, erased: 0 });
    expect(t.logs.entries().filter((e) => e["event"] === "request_refused")).toEqual([
      { level: "warn", event: "request_refused", reason: "nonce_store_fresh", route: "/v1/dispatch" },
    ]);
  });

  test("F3: reconcile is refused in the fresh window too; purge is exempt", async () => {
    const clock = new FakeClock(T0);
    active = await startTestRunner({ fresh: true, clock });
    const t = active;
    clock.advance(1_000);
    const hash = await tenantIdHash(TENANT);
    const rec = await t.post({
      route: "reconcile",
      body: { runId: "run-a", tenantIdHash: hash, stage: "implement", stageAttempt: 1, executionEpoch: 1, opKey: "run-a:implement" },
    });
    expect(rec.answer.json).toEqual({ code: "nonce_store_fresh" });
    const purge = await t.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(purge.answer.status).toBe(200);
  });

  test("boundary: a request timestamped exactly created_at + 300 s is accepted; one second earlier is refused", async () => {
    const clock = new FakeClock(T0);
    active = await startTestRunner({ fresh: true, clock });
    const t = active;
    clock.set(T0 + FRESH_STORE_WINDOW_MS);
    const early = await t.post({ route: "dispatch", body: envelope(), nowMs: T0 + FRESH_STORE_WINDOW_MS - 1_000 });
    expect(early.answer.json["code"]).toBe("nonce_store_fresh");
    const onTime = await t.post({ route: "dispatch", body: envelope() });
    expect(onTime.answer.status).toBe(202);
  });

  test("created_at survives a reopen (never updated): a restart does not reopen the fresh window", async () => {
    const dirs = makeDirs();
    const clock = new FakeClock(T0);
    const first = await startTestRunner({ fresh: true, clock, dirs });
    await first.stop();
    clock.advance(3_600_000);
    active = await startTestRunner({ fresh: true, clock, dirs });
    expect(active.runner.store!.createdAtMs).toBe(T0);
    const r = await active.post({ route: "dispatch", body: envelope() });
    expect(r.answer.status).toBe(202);
    await active.stop();
    active = null;
    const reopened = RunnerStore.open(storePath(dirs.stateDir), T0 + 9_999_999);
    expect(reopened.ok && reopened.store.createdAtMs).toBe(T0);
    if (reopened.ok) reopened.store.close();
    dirs.cleanup();
  });

  test("a nonce recorded before a restart is still a replay after it (durable)", async () => {
    const dirs = makeDirs();
    const clock = new FakeClock(T0);
    const first = await startTestRunner({ clock, dirs });
    const hash = await tenantIdHash(TENANT);
    const ok = await first.post({ route: "purge", body: { tenantIdHash: hash } });
    expect(ok.answer.status).toBe(200);
    await first.stop();
    active = await startTestRunner({ fresh: true, clock, dirs });
    const replay = await active.post({ route: "purge", body: { tenantIdHash: hash }, nonce: ok.nonce });
    expect(replay.answer.json).toEqual({ code: "nonce_replay" });
    await active.stop();
    active = null;
    dirs.cleanup();
  });
});
