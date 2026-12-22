import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import { CloudflareR2ArtifactStore, buildRunnerPurgeReceiptKey } from "../src/compounding-pipeline.ts";
import { GuardRefusalError, type RunStateRepository } from "../src/contracts.ts";
import { createWorkerFetchHandler, PRIVACY_HMAC_DOMAIN, type FactoryWorkerEnv } from "../src/index.ts";
import {
  RunnerPurgeWorkflow,
  parseRunnerPurgeParams,
  runnerPurgeBackoffMs,
  runnerPurgeInstanceId,
  scheduleRunnerPurge,
  type RunnerPurgeBindingPort,
  type RunnerPurgeParams,
} from "../src/runner-purge-workflow.ts";
import type { RunnerPurgeCallResult } from "../src/runner-tunnel-bridge.ts";
import { createCanonicalHmacHeader, tenantIdHash } from "../../contract/canonical-hmac.ts";
import { PURGE_WORKFLOW_DEADLINE_MS } from "../../contract/runner-wire.ts";
import { FakeClock, FakeR2Bucket, FakeWorkflowRuntime, InMemoryTelemetrySink } from "./helpers.ts";

/**
 * ADR-352 D9 / F6 / F19: the runner purge Workflow (hash-only params, signed purge,
 * tombstone-bounded retries, receipt, telemetry incl. the final catch), its scheduler
 * (`purge-<hash>` then `-r1`..`-r5`), and the erase handler that creates it right after the
 * tombstone.
 */

const NOW_ISO = "2026-12-20T12:00:00.000Z";
const TENANT = "tenant-purge-001";

async function harness(script: ReadonlyArray<RunnerPurgeCallResult | "throw">, opts: { readonly tombstone?: boolean } = {}) {
  const clock = new FakeClock(NOW_ISO);
  const bucket = new FakeR2Bucket(clock);
  const telemetry = new InMemoryTelemetrySink();
  const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
  if (opts.tombstone !== false) await store.installTenantTombstone(TENANT);
  const hash = await tenantIdHash(TENANT);
  const runtime = new FakeWorkflowRuntime(clock);
  const queue = [...script];
  let calls = 0;
  const wf = new RunnerPurgeWorkflow({
    purgeClient: {
      async purge(h) {
        calls += 1;
        expect(h).toBe(hash);
        const next = queue.shift() ?? { kind: "unacknowledged", reason: "purge_http_503" };
        if (next === "throw") throw new Error("synthetic purge throw");
        return next;
      },
    },
    isTenantErasedByHash: (h) => store.isTenantErasedByHash(h),
    writeReceipt: (input) => store.writeRunnerPurgeReceipt(input),
    telemetry,
    nowMs: () => clock.nowMs(),
  });
  const params: RunnerPurgeParams = { tenantIdHash: hash, deadlineMs: clock.nowMs() + PURGE_WORKFLOW_DEADLINE_MS };
  const step = runtime.createStepForInstance(runnerPurgeInstanceId(hash));
  return { clock, bucket, telemetry, store, hash, runtime, wf, params, step, calls: () => calls };
}

async function readReceipt(bucket: FakeR2Bucket, hash: string): Promise<Record<string, unknown> | null> {
  const obj = await bucket.get(buildRunnerPurgeReceiptKey(hash));
  return obj === null ? null : (JSON.parse(await obj.text()) as Record<string, unknown>);
}

describe("RunnerPurgeWorkflow", () => {
  test("F19: params are exactly { tenantIdHash, deadlineMs }; a raw id or an extra key is refused", async () => {
    const hash = await tenantIdHash(TENANT);
    expect(parseRunnerPurgeParams({ tenantIdHash: hash, deadlineMs: 5 })).toEqual({ tenantIdHash: hash, deadlineMs: 5 });
    for (const bad of [
      { tenantIdHash: TENANT, deadlineMs: 5 },
      { tenantIdHash: hash, deadlineMs: 5, tenantId: TENANT },
      { tenantIdHash: hash },
      { tenantIdHash: hash, deadlineMs: -1 },
    ]) {
      expect(() => parseRunnerPurgeParams(bad)).toThrow(GuardRefusalError);
    }
  });

  test("acknowledged on the first call -> receipt runner-acknowledged (hash only) and runner_purge_acknowledged", async () => {
    const h = await harness([{ kind: "acknowledged", erasedOps: 2, workspacesDeleted: 1 }]);
    expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-acknowledged", attempts: 1 });
    const receipt = await readReceipt(h.bucket, h.hash);
    expect(receipt).toMatchObject({ tenantIdHash: h.hash, result: "runner-acknowledged", attempts: 1, firstAt: NOW_ISO });
    expect(JSON.stringify(receipt)).not.toContain(TENANT);
    expect(buildRunnerPurgeReceiptKey(h.hash)).toBe(`v1/erased-tenants/${h.hash}.runner-receipt.json`);
    const evt = h.telemetry.events.find((e) => e.event === "runner_purge_acknowledged");
    expect(evt?.extra).toMatchObject({ tenantIdHash: h.hash, attempts: 1 });
    // Step results hold the hash only (F19).
    expect(JSON.stringify([...(h.runtime.memoizedSteps.get(runnerPurgeInstanceId(h.hash)) ?? new Map()).values()])).not.toContain(TENANT);
  });

  test("retries from 30 s doubling to the 30 min cap, then acknowledges", async () => {
    expect([1, 2, 3, 6, 7, 20].map(runnerPurgeBackoffMs)).toEqual([30_000, 60_000, 120_000, 960_000, 1_800_000, 1_800_000]);
    const h = await harness([
      { kind: "unacknowledged", reason: "purge_http_503" },
      "throw",
      { kind: "acknowledged", erasedOps: 0, workspacesDeleted: 0 },
    ]);
    expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-acknowledged", attempts: 3 });
    expect(h.runtime.sleptSteps.map((s) => [s.stepName, s.durationMs])).toEqual([
      ["purge-backoff-1", 30_000],
      ["purge-backoff-2", 60_000],
    ]);
  });

  test("never acknowledged before the deadline -> runner-unacknowledged receipt and event", async () => {
    const h = await harness([]);
    const out = await h.wf.run(h.params, h.step);
    expect(out.result).toBe("runner-unacknowledged");
    expect(out.attempts).toBeGreaterThan(40);
    expect(h.runtime.executedSteps.length).toBeLessThan(1024);
    expect((await readReceipt(h.bucket, h.hash))?.["result"]).toBe("runner-unacknowledged");
    expect(h.telemetry.events.find((e) => e.event === "runner_purge_unacknowledged")?.reason).toBe("deadline_exceeded");
  });

  test("stops once the tombstone is absent, so a late retry cannot re-create a swept row", async () => {
    const h = await harness([], { tombstone: false });
    expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-unacknowledged", attempts: 0 });
    expect(h.calls()).toBe(0);
    expect(h.telemetry.events.find((e) => e.event === "runner_purge_unacknowledged")?.reason).toBe("tombstone_absent");
  });

  test("final catch: an instance that throws still emits runner_purge_unacknowledged", async () => {
    const h = await harness([]);
    const throwingStep = { ...h.step, do: async () => Promise.reject(new Error("synthetic step failure")) };
    await expect(h.wf.run(h.params, throwingStep)).rejects.toThrow("synthetic step failure");
    expect(h.telemetry.events.find((e) => e.event === "runner_purge_unacknowledged")?.reason).toBe("purge_workflow_threw");
  });

  test("the receipt keeps the first firstAt across re-scheduled instances", async () => {
    const h = await harness([]);
    await h.store.writeRunnerPurgeReceipt({ tenantIdHash: h.hash, result: "runner-unacknowledged", attempts: 9, firstAtIso: NOW_ISO, lastAtIso: NOW_ISO });
    const later = "2026-12-21T09:00:00.000Z";
    const second = await h.store.writeRunnerPurgeReceipt({ tenantIdHash: h.hash, result: "runner-acknowledged", attempts: 1, firstAtIso: later, lastAtIso: later });
    expect(second.firstAt).toBe(NOW_ISO);
    expect(second.lastAt).toBe(later);
  });

  test("isTenantErasedByHash mirrors isTenantErased and refuses a non-hash", async () => {
    const h = await harness([]);
    expect(await h.store.isTenantErasedByHash(h.hash)).toBe(true);
    expect(await h.store.isTenantErasedByHash(await tenantIdHash("tenant-never-erased"))).toBe(false);
    await expect(h.store.isTenantErasedByHash(TENANT)).rejects.toBeInstanceOf(GuardRefusalError);
  });
});

/** A binding fake with Cloudflare's "already exists" / "not found" error shapes. */
function fakeBinding(initial: Record<string, string> = {}, failCreate?: Error) {
  const instances = new Map<string, string>(Object.entries(initial));
  const created: Array<{ readonly id: string; readonly params: RunnerPurgeParams }> = [];
  const binding: RunnerPurgeBindingPort = {
    async create({ id, params }) {
      if (failCreate !== undefined) throw failCreate;
      if (instances.has(id)) throw new Error("instance.already_exists: Instance already exists");
      instances.set(id, "queued");
      created.push({ id, params });
      return {};
    },
    async get(id) {
      const status = instances.get(id);
      if (status === undefined) throw new Error("instance.not_found: Instance not found");
      return { status: async () => ({ status }) };
    },
  };
  return { binding, created };
}

describe("scheduleRunnerPurge (F6)", () => {
  test("creates purge-<hash> with hash-only params and a 23 h 30 min deadline", async () => {
    const hash = await tenantIdHash(TENANT);
    const { binding, created } = fakeBinding();
    const out = await scheduleRunnerPurge({ binding, tenantIdHash: hash, nowMs: 1_000, telemetry: new InMemoryTelemetrySink() });
    expect(out).toEqual({ ok: true, instanceId: `purge-${hash}`, created: true });
    expect(created).toEqual([{ id: `purge-${hash}`, params: { tenantIdHash: hash, deadlineMs: 1_000 + PURGE_WORKFLOW_DEADLINE_MS } }]);
    expect(`purge-${hash}-r5`.length).toBeLessThanOrEqual(100);
  });

  test("a live base instance counts as scheduled; a completed one probes -r1..-r5 in order", async () => {
    const hash = await tenantIdHash(TENANT);
    const live = fakeBinding({ [`purge-${hash}`]: "running" });
    expect(await scheduleRunnerPurge({ binding: live.binding, tenantIdHash: hash, nowMs: 0, telemetry: new InMemoryTelemetrySink() })).toEqual({
      ok: true,
      instanceId: `purge-${hash}`,
      created: false,
    });
    const done = fakeBinding({ [`purge-${hash}`]: "complete", [`purge-${hash}-r1`]: "errored", [`purge-${hash}-r2`]: "waiting" });
    expect(await scheduleRunnerPurge({ binding: done.binding, tenantIdHash: hash, nowMs: 0, telemetry: new InMemoryTelemetrySink() })).toEqual({
      ok: true,
      instanceId: `purge-${hash}-r2`,
      created: false,
    });
    const gap = fakeBinding({ [`purge-${hash}`]: "complete", [`purge-${hash}-r1`]: "terminated" });
    expect(await scheduleRunnerPurge({ binding: gap.binding, tenantIdHash: hash, nowMs: 0, telemetry: new InMemoryTelemetrySink() })).toEqual({
      ok: true,
      instanceId: `purge-${hash}-r2`,
      created: true,
    });
  });

  test("-r5 used up -> runner_purge_unacknowledged, exhausted; another create failure -> ok false", async () => {
    const hash = await tenantIdHash(TENANT);
    const all: Record<string, string> = { [`purge-${hash}`]: "complete" };
    for (let n = 1; n <= 5; n += 1) all[`purge-${hash}-r${n}`] = "complete";
    const telemetry = new InMemoryTelemetrySink();
    const out = await scheduleRunnerPurge({ binding: fakeBinding(all).binding, tenantIdHash: hash, nowMs: 0, telemetry });
    expect(out).toMatchObject({ ok: true, exhausted: true, instanceId: null });
    expect(telemetry.events.find((e) => e.event === "runner_purge_unacknowledged")?.reason).toBe("reschedule_cap_exhausted");
    const broken = fakeBinding({}, new TypeError("binding offline"));
    expect(await scheduleRunnerPurge({ binding: broken.binding, tenantIdHash: hash, nowMs: 0, telemetry })).toEqual({
      ok: false,
      cause: "runner_purge_create_failed",
      errName: "TypeError",
    });
  });
});

describe("erase handler creates the purge right after the tombstone (F6)", () => {
  const WORKER_ORIGIN = "https://factory.internal";
  const PRIVACY_SECRET = "synthetic-privacy-hmac-secret-purge-0001";

  async function erase(env: Partial<FactoryWorkerEnv>, clock: FakeClock, bucket: FakeR2Bucket): Promise<Response> {
    const path = `/v1/privacy/tenants/${TENANT}/erase`;
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const nonce = `purge-erase-${Math.random().toString(36).slice(2)}`;
    const opKey = `privacy:${nonce}`;
    const sig = await createCanonicalHmacHeader({
      domain: PRIVACY_HMAC_DOMAIN,
      secret: PRIVACY_SECRET,
      direction: "control-plane-to-worker",
      method: "POST",
      path,
      timestampSec: tsSec,
      nonce,
      opKey,
      executionEpoch: "0",
      bodyBytes: new TextEncoder().encode("{}"),
    });
    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: "synthetic-callback-secret-purge",
      MAIN_GUARD_INTERNAL_SECRET: "synthetic-internal-secret-purge",
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: bucket,
      telemetry: new InMemoryTelemetrySink(),
      nowMs: () => clock.nowMs(),
      ...env,
    });
    return handler.fetch(
      new Request(`${WORKER_ORIGIN}${path}`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-timestamp": tsSec,
          "x-soleur-nonce": nonce,
          "soleur-op-key": opKey,
          "x-soleur-execution-epoch": "0",
          "x-soleur-signature": sig,
        },
        body: "{}",
      }),
    );
  }

  test("configured: the instance is created with hash-only params even when cancel_runs then fails", async () => {
    const clock = new FakeClock(NOW_ISO);
    const bucket = new FakeR2Bucket(clock);
    const { binding, created } = fakeBinding();
    const runRepo = {
      listActiveRunsByTenant: async () => {
        throw new Error("synthetic list failure");
      },
    } as unknown as RunStateRepository;
    const res = await erase({ runnerPurge: { kind: "configured", binding }, runRepo }, clock, bucket);
    expect(res.status).toBe(503);
    expect(((await res.json()) as Record<string, unknown>)["phase"]).toBe("cancel_runs");
    const hash = await tenantIdHash(TENANT);
    expect(created).toEqual([{ id: `purge-${hash}`, params: { tenantIdHash: hash, deadlineMs: clock.nowMs() + PURGE_WORKFLOW_DEADLINE_MS } }]);
    expect(JSON.stringify(created)).not.toContain(TENANT);
  });

  test("misconfigured or a failing create -> 503 art17_purge_incomplete with phase runner_purge_schedule", async () => {
    const clock = new FakeClock(NOW_ISO);
    const mis = await erase({ runnerPurge: { kind: "misconfigured", reason: "runner_purge_binding_missing" } }, clock, new FakeR2Bucket(clock));
    expect(mis.status).toBe(503);
    expect(await mis.json()).toMatchObject({ reason: "art17_purge_incomplete", phase: "runner_purge_schedule", tombstoneInstalled: true });
    const broken = fakeBinding({}, new TypeError("binding offline"));
    const res = await erase({ runnerPurge: { kind: "configured", binding: broken.binding } }, clock, new FakeR2Bucket(clock));
    expect(await res.json()).toMatchObject({ phase: "runner_purge_schedule" });
  });

  test("no purge config: nothing is scheduled and the erase completes", async () => {
    const clock = new FakeClock(NOW_ISO);
    const res = await erase({}, clock, new FakeR2Bucket(clock));
    expect(res.status).toBe(200);
  });
});
