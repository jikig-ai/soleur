import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import {
  CloudflareR2ArtifactStore,
  ERASED_TENANT_TOMBSTONE_TTL_MS,
  TOMBSTONE_PREFIX,
  buildRunnerPurgeReceiptKey,
  type RunnerPurgeReceipt,
} from "../src/compounding-pipeline.ts";
import { adaptCfR2Bucket, type CfNativeR2BucketLike } from "../src/cf-adapters.ts";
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

const ACK: RunnerPurgeCallResult = { kind: "acknowledged", erasedOps: 1, workspacesDeleted: 1 };
/** A repeated purge finds nothing left to delete. */
const ACK_AGAIN: RunnerPurgeCallResult = { kind: "acknowledged", erasedOps: 0, workspacesDeleted: 0 };

type ScriptEntry = RunnerPurgeCallResult | "throw" | (() => Promise<RunnerPurgeCallResult>);

async function harness(
  script: ReadonlyArray<ScriptEntry>,
  opts: { readonly tombstone?: boolean; readonly bucket?: (clock: FakeClock) => FakeR2Bucket } = {},
) {
  const clock = new FakeClock(NOW_ISO);
  const bucket = opts.bucket?.(clock) ?? new FakeR2Bucket(clock);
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
        return typeof next === "function" ? next() : next;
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
    const receipt = await readReceipt(h.bucket, h.hash);
    expect(receipt).toMatchObject({ result: "runner-unacknowledged", firstAt: NOW_ISO });
    // lastAt is the start of the last attempt, close to the 23 h 30 min deadline.
    expect(Date.parse(String(receipt?.["lastAt"]))).toBeGreaterThan(Date.parse(at(22 * 60)));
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

/** `NOW_ISO` shifted by whole minutes. */
function at(minutes: number): string {
  return new Date(Date.parse(NOW_ISO) + minutes * 60_000).toISOString();
}

/** Writes the tombstone of an erase at `erasedAtIso`, replacing any earlier one. */
async function seedTombstone(bucket: FakeR2Bucket, hash: string, erasedAtIso: string): Promise<void> {
  const expiresAtIso = new Date(Date.parse(erasedAtIso) + ERASED_TENANT_TOMBSTONE_TTL_MS).toISOString();
  await bucket.put(`${TOMBSTONE_PREFIX}${hash}.tombstone`, JSON.stringify({ tenantIdHash: hash, erasedAtIso, expiresAtIso }));
}

function receiptOf(hash: string, result: RunnerPurgeReceipt["result"], firstAt: string, lastAt: string): RunnerPurgeReceipt {
  return { tenantIdHash: hash, result, attempts: 1, firstAt, lastAt };
}

async function seedReceipt(bucket: FakeR2Bucket, receipt: RunnerPurgeReceipt): Promise<string> {
  const text = JSON.stringify(receipt);
  await bucket.put(buildRunnerPurgeReceiptKey(receipt.tenantIdHash), text);
  return text;
}

async function rawReceipt(bucket: FakeR2Bucket, hash: string): Promise<string | undefined> {
  return (await bucket.get(buildRunnerPurgeReceiptKey(hash)))?.text();
}

/** Runs `onRead` once, right after the first read of a receipt key. */
class RacingR2Bucket extends FakeR2Bucket {
  onRead: (() => Promise<void>) | null = null;

  override async get(key: string): ReturnType<FakeR2Bucket["get"]> {
    const obj = await super.get(key);
    const race = this.onRead;
    if (race !== null && key.endsWith(".runner-receipt.json")) {
      this.onRead = null;
      await race();
    }
    return obj;
  }
}

describe("DI-4: the receipt keeps an acknowledgement within its erasure cycle", () => {
  const unacked = (h: { readonly hash: string }, minutes: number) => ({
    tenantIdHash: h.hash,
    result: "runner-unacknowledged" as const,
    attempts: 3,
    firstAtIso: at(minutes),
    lastAtIso: at(minutes),
  });

  test("T1: a later instance of the same cycle that gives up leaves the acknowledged receipt byte for byte", async () => {
    const h = await harness([ACK]);
    expect((await h.wf.run(h.params, h.step)).result).toBe("runner-acknowledged");
    const before = await rawReceipt(h.bucket, h.hash);
    expect(before).toContain("runner-acknowledged");
    const second = await h.wf.run(h.params, h.runtime.createStepForInstance(runnerPurgeInstanceId(h.hash, 1)));
    expect(second.result).toBe("runner-unacknowledged");
    expect(await rawReceipt(h.bucket, h.hash)).toBe(before);
    const events = h.telemetry.events.filter((e) => e.event === "runner_purge_unacknowledged");
    expect(events.map((e) => [e.level, e.reason, e.extra?.["storedResult"]])).toEqual([["error", "deadline_exceeded", "runner-acknowledged"]]);
  });

  test("T2: an acknowledgement of an earlier cycle is replaced, and firstAt starts over", async () => {
    const h = await harness([]);
    await seedReceipt(h.bucket, receiptOf(h.hash, "runner-acknowledged", at(-60), at(-50)));
    const out = await h.store.writeRunnerPurgeReceipt(unacked(h, 5));
    expect(out).toMatchObject({ result: "runner-unacknowledged", firstAt: at(5), lastAt: at(5) });
    expect(await readReceipt(h.bucket, h.hash)).toEqual({ ...out });
  });

  test("T3: lastAt, not the carried firstAt, names the receipt's cycle", async () => {
    const h = await harness([]);
    const kept = await seedReceipt(h.bucket, receiptOf(h.hash, "runner-acknowledged", at(-60), at(1)));
    expect((await h.store.writeRunnerPurgeReceipt(unacked(h, 5))).result).toBe("runner-acknowledged");
    expect(await rawReceipt(h.bucket, h.hash)).toBe(kept);
  });

  /** An acknowledgement of a purge that was on the wire while a newer erase landed. */
  const earlyAck = (h: Awaited<ReturnType<typeof harness>>, seeded?: RunnerPurgeReceipt) => async () => {
    h.clock.advanceMs(60_000);
    await seedTombstone(h.bucket, h.hash, at(1));
    if (seeded !== undefined) await seedReceipt(h.bucket, seeded);
    h.clock.advanceMs(60_000);
    return ACK;
  };
  const newCycleCases = [["no receipt of the new cycle", false], ["an unacknowledged receipt of the new cycle", true]] as const;
  const unackedSeed = (hash: string, seeded: boolean) => (seeded ? receiptOf(hash, "runner-unacknowledged", at(1), at(1)) : undefined);
  const eventsOf = (h: { readonly telemetry: InMemoryTelemetrySink }, event: string) => h.telemetry.events.filter((e) => e.event === event);

  test.each(newCycleCases)(
    "T4: after an acknowledgement of a purge that started before the current erase, the instance purges again (%s)",
    async (_name, seeded) => {
      const h = await harness([async () => earlyAck(h, unackedSeed(h.hash, seeded))(), ACK_AGAIN]);
      expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-acknowledged", attempts: 2 });
      const receipt = await readReceipt(h.bucket, h.hash);
      expect(receipt).toMatchObject({ result: "runner-acknowledged", attempts: 2 });
      expect(Date.parse(String(receipt?.["lastAt"]))).toBeGreaterThan(Date.parse(at(1)));
      expect(eventsOf(h, "runner_purge_unacknowledged")).toEqual([]);
      // The counts are those of the last attempt, not of the one that came too early.
      expect(eventsOf(h, "runner_purge_acknowledged").map((e) => [e.level, e.extra])).toEqual([
        ["info", { tenantIdHash: h.hash, attempts: 2, erasedOps: 0, workspacesDeleted: 0 }],
      ]);
    },
  );

  test.each(newCycleCases)(
    "T4: an acknowledgement of a purge that started before the current erase is not stored as one at give-up (%s)",
    async (_name, seeded) => {
      const h = await harness([async () => earlyAck(h, unackedSeed(h.hash, seeded))()]);
      // Shorter than the first backoff, so there is no second attempt.
      const params = { ...h.params, deadlineMs: h.clock.nowMs() + 1_000 };
      expect(await h.wf.run(params, h.step)).toEqual({ result: "runner-unacknowledged", attempts: 1 });
      expect(h.calls()).toBe(1);
      // The older attempt does not replace a receipt of the new cycle.
      expect(await readReceipt(h.bucket, h.hash)).toMatchObject({ result: "runner-unacknowledged", lastAt: seeded ? at(1) : NOW_ISO });
      expect(eventsOf(h, "runner_purge_acknowledged")).toEqual([]);
      expect(eventsOf(h, "runner_purge_unacknowledged")).toEqual([
        expect.objectContaining({
          level: "error",
          reason: "acknowledged_before_erase",
          extra: { tenantIdHash: h.hash, attempts: 1, storedResult: "runner-unacknowledged" },
        }),
      ]);
    },
  );

  test("T4: an early acknowledgement, then 503 until the deadline, gives the later failure's reason", async () => {
    const h = await harness([async () => earlyAck(h)()]);
    const out = await h.wf.run(h.params, h.step);
    expect(out.result).toBe("runner-unacknowledged");
    expect(out.attempts).toBeGreaterThan(40);
    expect(eventsOf(h, "runner_purge_unacknowledged").map((e) => e.reason)).toEqual(["deadline_exceeded"]);
  });

  test("T4: the backoffs after early acknowledgements count against the deadline", async () => {
    const plain = await harness([]);
    const { attempts } = await plain.wf.run(plain.params, plain.step);
    // Every attempt meets a newer erase; more entries than attempts, so only the deadline can end the loop.
    const h = await harness(
      Array.from({ length: attempts + 20 }, () => async () => {
        h.clock.advanceMs(1);
        await seedTombstone(h.bucket, h.hash, new Date(h.clock.nowMs()).toISOString());
        return ACK;
      }),
    );
    expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-unacknowledged", attempts });
    expect(eventsOf(h, "runner_purge_unacknowledged").map((e) => e.reason)).toEqual(["acknowledged_before_erase"]);
  });

  test("T4: a finished instance that runs again makes no call and leaves the receipt unchanged", async () => {
    const h = await harness([async () => earlyAck(h)(), ACK]);
    const first = await h.wf.run(h.params, h.step);
    const receipt = await rawReceipt(h.bucket, h.hash);
    const steps = h.runtime.executedSteps.length;
    h.clock.advanceMs(60_000);
    expect(await h.wf.run(h.params, h.step)).toEqual(first);
    expect(h.calls()).toBe(2);
    expect(h.runtime.executedSteps.length).toBe(steps);
    expect(await rawReceipt(h.bucket, h.hash)).toBe(receipt);
  });

  // 4: the instance's own count (1) cannot pass for the stored one. 1: an equal count does not make the receipt its own.
  test.each([4, 1])("T4: an acknowledged receipt that another instance wrote gives the reduced event (attempts %d)", async (attempts) => {
    const h = await harness([
      async () => earlyAck(h, { ...receiptOf(h.hash, "runner-acknowledged", at(1), at(1)), attempts })(),
    ]);
    expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-acknowledged", attempts: 1 });
    expect(eventsOf(h, "runner_purge_unacknowledged")).toEqual([]);
    expect(eventsOf(h, "runner_purge_acknowledged").map((e) => [e.level, e.extra])).toEqual([
      ["info", { tenantIdHash: h.hash, attempts, receipt: "earlier" }],
    ]);
  });

  test("T4: a backoff that throws after an early acknowledgement does not report instanceResult", async () => {
    const h = await harness([async () => earlyAck(h)()]);
    const failingSleep = {
      ...h.step,
      sleep: async (name: string) => Promise.reject(new Error(`synthetic sleep failure ${name}`)),
    };
    await expect(h.wf.run(h.params, failingSleep)).rejects.toThrow("synthetic sleep failure purge-backoff-1");
    const events = eventsOf(h, "runner_purge_unacknowledged");
    expect(events.map((e) => e.reason)).toEqual(["purge_workflow_threw"]);
    expect(Object.keys(events[0]?.extra ?? {}).sort()).toEqual(["attempts", "errName", "tenantIdHash"]);
  });

  test("T4: a replay keeps the start of the acknowledged attempt, so a newer erase is not covered by it", async () => {
    class FlakyR2Bucket extends FakeR2Bucket {
      refuse = true;

      override async putIfUnchanged(key: string, value: string, etag: string | null): Promise<boolean> {
        return this.refuse ? false : super.putIfUnchanged(key, value, etag);
      }
    }
    let flaky: FlakyR2Bucket | undefined;
    const h = await harness([ACK, ACK], { bucket: (clock) => (flaky = new FlakyR2Bucket(clock)) });
    await expect(h.wf.run(h.params, h.step)).rejects.toThrow("receipt changed during the write");
    flaky!.refuse = false;
    await seedTombstone(h.bucket, h.hash, at(1));
    h.clock.advanceMs(120_000);
    expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-acknowledged", attempts: 2 });
    // The first attempt is replayed, not called again; only the second one is new.
    expect(h.calls()).toBe(2);
    expect(h.runtime.memoizedSteps.get(runnerPurgeInstanceId(h.hash))?.get("purge-receipt-1")).toEqual({
      result: "runner-unacknowledged",
      attempts: 1,
      lastAt: NOW_ISO,
    });
    const receipt = await readReceipt(h.bucket, h.hash);
    expect(receipt).toMatchObject({ result: "runner-acknowledged", firstAt: NOW_ISO });
    expect(Date.parse(String(receipt?.["lastAt"]))).toBeGreaterThan(Date.parse(at(1)));
  });

  test("T4: a second attempt that starts after the current erase is stored as acknowledged", async () => {
    const h = await harness([
      async () => {
        await seedTombstone(h.bucket, h.hash, at(1));
        h.clock.advanceMs(120_000);
        return { kind: "unacknowledged", reason: "purge_http_503" };
      },
      ACK,
    ]);
    expect(await h.wf.run(h.params, h.step)).toEqual({ result: "runner-acknowledged", attempts: 2 });
    const receipt = await readReceipt(h.bucket, h.hash);
    expect(receipt?.["result"]).toBe("runner-acknowledged");
    expect(Date.parse(String(receipt?.["lastAt"]))).toBeGreaterThanOrEqual(Date.parse(at(2)));
  });

  test.each([["create", false], ["replace", true]] as const)(
    "T5: an acknowledgement that lands between the read and the put is not overwritten (%s)",
    async (mode, seeded) => {
      let racing: RacingR2Bucket | undefined;
      const h = await harness([], { bucket: (clock) => (racing = new RacingR2Bucket(clock)) });
      if (seeded) await seedReceipt(h.bucket, receiptOf(h.hash, "runner-unacknowledged", at(1), at(1)));
      const acked = receiptOf(h.hash, "runner-acknowledged", at(1), at(2));
      racing!.onRead = async () => {
        await seedReceipt(h.bucket, acked);
      };
      await expect(h.store.writeRunnerPurgeReceipt(unacked(h, 5))).rejects.toThrow("receipt changed during the write");
      expect(h.telemetry.events.filter((e) => e.event === "runner_purge_receipt_conflict")).toEqual([
        expect.objectContaining({
          level: "warning",
          reason: "runner_purge_receipt_conflict",
          surface: "runner_purge",
          extra: { tenantIdHash: h.hash, mode },
        }),
      ]);
      // The step's retry reads again and keeps the acknowledgement.
      expect(await h.store.writeRunnerPurgeReceipt(unacked(h, 5))).toEqual(acked);
      expect(await readReceipt(h.bucket, h.hash)).toEqual({ ...acked });
    },
  );

  test("T6: an acknowledged purge whose every put is refused still names the tenant hash and the outcome", async () => {
    class RefusingR2Bucket extends FakeR2Bucket {
      override async putIfUnchanged(): Promise<boolean> {
        return false;
      }
    }
    const h = await harness([ACK], { bucket: (clock) => new RefusingR2Bucket(clock) });
    await expect(h.wf.run(h.params, h.step)).rejects.toThrow("receipt changed during the write");
    expect(h.telemetry.events.filter((e) => e.event === "runner_purge_unacknowledged")).toEqual([
      expect.objectContaining({
        level: "error",
        reason: "purge_workflow_threw",
        extra: { attempts: 1, errName: "Error", tenantIdHash: h.hash, instanceResult: "runner-acknowledged" },
      }),
    ]);
  });

  test("T7: with no tombstone, a corrupt one or one without erasedAtIso, the unacknowledged write wins", async () => {
    const expiresAtIso = at(60);
    for (const tombstone of [null, "not json", "no-erased-at", "bad-erased-at"]) {
      const h = await harness([], { tombstone: false });
      const body: Record<string, unknown> = { tenantIdHash: h.hash, expiresAtIso };
      if (tombstone === "bad-erased-at") body["erasedAtIso"] = "not-a-date";
      if (tombstone !== null) {
        await h.bucket.put(`${TOMBSTONE_PREFIX}${h.hash}.tombstone`, tombstone === "not json" ? tombstone : JSON.stringify(body));
      }
      await seedReceipt(h.bucket, receiptOf(h.hash, "runner-acknowledged", at(1), at(2)));
      const out = await h.store.writeRunnerPurgeReceipt(unacked(h, 5));
      expect({ tombstone, result: out.result, firstAt: out.firstAt }).toEqual({ tombstone, result: "runner-unacknowledged", firstAt: at(5) });
    }
  });

  test("T7: an expired tombstone without erasedAtIso is still expired, not corrupt", async () => {
    const h = await harness([], { tombstone: false });
    await h.bucket.put(`${TOMBSTONE_PREFIX}${h.hash}.tombstone`, JSON.stringify({ tenantIdHash: h.hash, expiresAtIso: at(-1) }));
    expect(await h.store.isTenantErased(TENANT)).toBe(false);
    expect(h.telemetry.events.filter((e) => e.event === "tombstone_parse_fail_closed")).toEqual([]);
  });

  test("an expired but readable tombstone still names its cycle", async () => {
    const h = await harness([]);
    const kept = await seedReceipt(h.bucket, receiptOf(h.hash, "runner-acknowledged", at(1), at(2)));
    h.clock.advanceMs(ERASED_TENANT_TOMBSTONE_TTL_MS + 1);
    expect(await h.store.isTenantErasedByHash(h.hash)).toBe(false);
    await h.store.writeRunnerPurgeReceipt(unacked(h, 5));
    expect(await rawReceipt(h.bucket, h.hash)).toBe(kept);
  });

  test.each<[string, Record<string, unknown> | string]>([
    ["tenantIdHash", { tenantIdHash: "0".repeat(64) }],
    ["result", { result: "acknowledged" }],
    ["attempts negative", { attempts: -1 }],
    ["attempts text", { attempts: "1" }],
    ["firstAt", { firstAt: "not-a-date" }],
    ["firstAt number", { firstAt: 2100 }],
    ["lastAt number", { lastAt: 2100 }],
    ["not JSON", "{"],
  ])("T8: a receipt with a bad field (%s) counts as unreadable and is replaced", async (_name, bad) => {
    const h = await harness([]);
    const good = receiptOf(h.hash, "runner-acknowledged", at(1), at(2));
    await h.bucket.put(buildRunnerPurgeReceiptKey(h.hash), typeof bad === "string" ? bad : JSON.stringify({ ...good, ...bad }));
    const out = await h.store.writeRunnerPurgeReceipt(unacked(h, 5));
    expect(out).toEqual({ tenantIdHash: h.hash, result: "runner-unacknowledged", attempts: 3, firstAt: at(5), lastAt: at(5) });
    expect(await readReceipt(h.bucket, h.hash)).toEqual({ ...out });
  });

  test("T9: adaptCfR2Bucket maps the etag to onlyIf and a null answer to false", async () => {
    const puts: Array<Parameters<CfNativeR2BucketLike["put"]>[2]> = [];
    let answer: object | null = {};
    const native: CfNativeR2BucketLike = {
      put: async (_key, _value, options) => {
        puts.push(options);
        return answer;
      },
      get: async () => null,
      delete: async () => undefined,
      list: async () => ({ objects: [], truncated: false }),
    };
    const bucket = adaptCfR2Bucket(native, "eu");
    expect(await bucket.putIfUnchanged("k", "v", "etag-1")).toBe(true);
    expect(puts[0]).toEqual({ onlyIf: { etagMatches: "etag-1" } });
    expect(await bucket.putIfUnchanged("k", "v", null)).toBe(true);
    const onlyIf = puts[1]?.onlyIf;
    expect(onlyIf instanceof Headers ? [...onlyIf.entries()] : onlyIf).toEqual([["if-none-match", "*"]]);
    answer = null;
    expect(await bucket.putIfUnchanged("k", "v", "etag-1")).toBe(false);
    expect(await bucket.putIfUnchanged("k", "v", null)).toBe(false);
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
