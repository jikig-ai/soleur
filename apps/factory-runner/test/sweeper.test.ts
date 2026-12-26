import "./no-network.ts";

import { afterEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, readdirSync } from "node:fs";
import { join } from "node:path";

import { NONCE_RETENTION_MS, OPS_RETENTION_MS, WORKSPACE_MAX_AGE_MS } from "../../factory-orchestrator/contract/runner-wire.ts";
import { workspaceDirFor, workspaceNameFor } from "../src/stage-runner.ts";
import { ERASED_TENANT_RETENTION_MS, type NewOpsRow } from "../src/store.ts";
import { sweepOnce } from "../src/sweeper.ts";
import { BlockingStageEngine, envelope, startTestRunner, waitFor, type TestRunner } from "./helpers.ts";

let active: TestRunner | null = null;
afterEach(async () => {
  await active?.stop();
  active = null;
});

const H = "d".repeat(64);
const P = "e".repeat(64);

function newRow(t: TestRunner, opKey: string, overrides: Partial<NewOpsRow> = {}): NewOpsRow {
  const now = t.clock.now();
  return {
    opKey,
    executionEpoch: 1,
    stageAttempt: 1,
    runId: opKey.split(":")[0] ?? "run-x",
    stage: "implement",
    projectIdHash: P,
    tenantIdHash: H,
    deadlineMs: now + 600_000,
    createdMs: now,
    ...overrides,
  };
}

function sweep(t: TestRunner, betweenReads?: () => void): ReturnType<typeof sweepOnce> {
  return sweepOnce({
    store: t.runner.store!,
    clock: t.clock,
    workspaceRoot: t.dirs.workspaceRoot,
    stages: t.runner.stageRunner,
    log: t.logs.log,
    onCompleted: (row) => t.runner.callbackDeliveries.enqueue(row),
    ...(betweenReads !== undefined ? { betweenReads } : {}),
  });
}

describe("D11 sweeper", () => {
  test("deletes workspace directories outside the running set and keeps running ones; ignores foreign names", async () => {
    active = await startTestRunner();
    const t = active;
    const store = t.runner.store!;
    store.transaction(() => store.insertRunning(newRow(t, "run-live:implement")));
    const live = workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-live:implement", executionEpoch: 1, stageAttempt: 1 });
    const stale = workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-gone:implement", executionEpoch: 1, stageAttempt: 1 });
    const foreign = join(t.dirs.workspaceRoot, "lost+found");
    for (const d of [live, stale, foreign]) mkdirSync(d, { recursive: true });
    const result = await sweep(t);
    expect(result.workspacesRemoved).toBe(1);
    expect(existsSync(live)).toBe(true);
    expect(existsSync(stale)).toBe(false);
    expect(existsSync(foreign)).toBe(true);
  });

  test("reads the workspace directory before the running set: a dispatch landing between the reads keeps its workspace", async () => {
    active = await startTestRunner();
    const t = active;
    const store = t.runner.store!;
    const late = workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-late:implement", executionEpoch: 1, stageAttempt: 1 });
    await sweep(t, () => {
      store.transaction(() => store.insertRunning(newRow(t, "run-late:implement")));
      mkdirSync(late, { recursive: true });
    });
    expect(existsSync(late)).toBe(true);
  });

  test("a running row older than 23 h 30 min goes through completeIfRunning(failed, timeout), loses its workspace and queues its callback (past its delivery deadline, so abandoned and logged)", async () => {
    active = await startTestRunner();
    const t = active;
    const store = t.runner.store!;
    store.transaction(() => store.insertRunning(newRow(t, "run-stuck:implement", { deadlineMs: t.clock.now() + 82_800_000 })));
    const dir = workspaceDirFor(t.dirs.workspaceRoot, { opKey: "run-stuck:implement", executionEpoch: 1, stageAttempt: 1 });
    mkdirSync(dir, { recursive: true });
    t.clock.advance(WORKSPACE_MAX_AGE_MS);
    expect((await sweep(t)).stuckRowsFailed).toBe(0);
    t.clock.advance(1);
    expect((await sweep(t)).stuckRowsFailed).toBe(1);
    expect(store.getOps({ opKey: "run-stuck:implement", executionEpoch: 1, stageAttempt: 1 })).toMatchObject({
      state: "completed",
      outcome: "failed",
      reason: "timeout",
    });
    expect(existsSync(dir)).toBe(false);
    // timeoutMs <= 23 h, so a 23 h 30 min old row is always past deadline + 15 min: the queued
    // delivery abandons it at once; reconcile still reads found_completed / timeout (D7).
    await waitFor(() => t.runner.callbackDeliveries.size === 0, "delivery settled");
    expect(t.transport.sent).toEqual([]);
    expect(store.getOps({ opKey: "run-stuck:implement", executionEpoch: 1, stageAttempt: 1 })?.callbackState).toBe("abandoned");
    expect(t.logs.entries().filter((e) => e["event"] === "callback_abandoned").map((e) => e["reason"])).toEqual(["deadline_passed_unsent"]);
  });

  test("ops rows are deleted 30 days after completion (strict boundary)", async () => {
    active = await startTestRunner();
    const t = active;
    const store = t.runner.store!;
    const key = { opKey: "run-old:implement", executionEpoch: 1, stageAttempt: 1 };
    store.transaction(() => store.insertRunning(newRow(t, key.opKey)));
    store.completeIfRunning(key, { outcome: "failed", reason: "stage_error" }, t.clock.now());
    t.clock.advance(OPS_RETENTION_MS);
    expect((await sweep(t)).opsDeleted).toBe(0);
    t.clock.advance(1);
    expect((await sweep(t)).opsDeleted).toBe(1);
    expect(store.getOps(key)).toBeUndefined();
  });

  test("nonces are pruned once max(seen_ms, ts_ms) + 600 s is strictly past (boundary), using the later of the two", async () => {
    active = await startTestRunner();
    const t = active;
    const store = t.runner.store!;
    const now = t.clock.now();
    store.transaction(() => {
      store.insertNonce("nonce-boundary-seen-000000000000001", now, now - 5_000);
      store.insertNonce("nonce-boundary-ts-00000000000000002", now - 5_000, now + 120_000);
    });
    t.clock.set(now + NONCE_RETENTION_MS);
    expect((await sweep(t)).noncesDeleted).toBe(0);
    t.clock.set(now + NONCE_RETENTION_MS + 1);
    expect((await sweep(t)).noncesDeleted).toBe(1);
    expect(store.hasNonce("nonce-boundary-ts-00000000000000002")).toBe(true);
    t.clock.set(now + 120_000 + NONCE_RETENTION_MS + 1);
    expect((await sweep(t)).noncesDeleted).toBe(1);
  });

  test("expired erased_tenants rows are deleted; unexpired rows stay", async () => {
    active = await startTestRunner();
    const t = active;
    const store = t.runner.store!;
    store.transaction(() => store.recordErasedTenant(H, t.clock.now()));
    t.clock.advance(ERASED_TENANT_RETENTION_MS - 1);
    expect((await sweep(t)).erasedDeleted).toBe(0);
    t.clock.advance(1);
    expect((await sweep(t)).erasedDeleted).toBe(1);
    expect(t.logs.entries().filter((e) => e["event"] === "sweeper_run").length).toBeGreaterThanOrEqual(2);
  });

  test("the interval sweeper runs, is unref'd, and is cleared on shutdown (no leaked timer)", async () => {
    active = await startTestRunner({ extra: { sweepIntervalMs: 10 } });
    const t = active;
    await waitFor(() => t.logs.entries().filter((e) => e["event"] === "sweeper_run").length >= 3, "interval sweeps");
    await t.stop();
    active = null;
    const count = t.logs.entries().filter((e) => e["event"] === "sweeper_run").length;
    await new Promise((r) => setTimeout(r, 50));
    expect(t.logs.entries().filter((e) => e["event"] === "sweeper_run").length).toBe(count);
  });

  test("a live stage's workspace survives a sweep pass end to end", async () => {
    active = await startTestRunner();
    const t = active;
    await t.post({ route: "dispatch", body: envelope() });
    const engine = t.engine as BlockingStageEngine;
    await waitFor(() => engine.isRunning("run-a:implement"), "running");
    await t.runner.sweepNow();
    expect(readdirSync(t.dirs.workspaceRoot)).toEqual([workspaceNameFor({ opKey: "run-a:implement", executionEpoch: 1, stageAttempt: 1 })]);
  });
});
