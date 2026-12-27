import "./no-network.ts";
/**
 * Gate 2 Production Hardening Tests:
 * 1. Durable cross-isolate nonce & callback-dedup inbox (`DoStorageCallbackInbox` + `CallbackInboxDO`)
 * 2. External `reconcile-by-opKey` probe on 504/524 in `FactoryRunWorkflow`
 * 3. Production GitHub App HTTP client (`GitHubAppMergeQueueClient`)
 * 4. Empirical G4 run-profile telemetry calibration (`calibrateRunProfileFromTelemetry`)
 */

import { describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { resolve } from "node:path";
import {
  CallbackInboxDO,
  CloudflareDurableCallbackInboxClient,
  DoStorageCallbackInbox,
  adaptCfQueueBinding,
  adaptCfR2Bucket,
  type CallbackInboxDONamespace,
  type CfNativeQueueLike,
  type CfNativeR2BucketLike,
  type DurableCallbackInboxPort,
} from "../src/cf-adapters.ts";
import { CloudflareCompoundingQueue, CloudflareR2ArtifactStore } from "../src/compounding-pipeline.ts";
import { GuardRefusalError, UTF8_ENCODER } from "../src/contracts.ts";
import { GitHubAppMergeQueueClient } from "../src/github-merge-queue-client.ts";
import { createWorkerFetchHandler } from "../src/index.ts";
import {
  WORST_CASE_3_RETRY_RUN_PROFILE,
  calibrateRunProfileFromTelemetry,
  type StageTelemetrySample,
} from "../src/metered-cogs.ts";
import { createCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
import {
  CloudflareOrchestratorAdapter,
  FactoryRunWorkflow,
  type ExternalReconcilePort,
  type TunnelFetcher,
} from "../src/workflow.ts";
import {
  FakeClock,
  FakeWorkflowRuntime,
  InMemoryRunStateRepository,
  InMemoryTelemetrySink,
  MemStorage,
  synthSecret,
  signedRunnerFetcher,
} from "./helpers.ts";

const WORKER_ORIGIN = "https://soleur-factory-orchestrator-staging.soleur.workers.dev";
const CALLBACK_SECRET = "callback-test-aaaa-bbbb";
const DISPATCH_SECRET = "dispatch-test-aaaa-bbbb";
const INTERNAL_SECRET = "internal-test-aaaa-bbbb";

function createFakeInboxNamespace(doHandler: CallbackInboxDO): {
  readonly namespace: CallbackInboxDONamespace;
  readonly jurisdictionsSeen: string[];
} {
  const jurisdictionsSeen: string[] = [];
  const namespace: CallbackInboxDONamespace = {
    jurisdiction(location: string) {
      jurisdictionsSeen.push(location);
      return {
        idFromName(name: string) {
          return { name, location };
        },
        get() {
          return {
            fetch: (input: Request | string, init?: RequestInit) =>
              doHandler.fetch(input instanceof Request ? input : new Request(input, init)),
          };
        },
      };
    },
  };
  return { namespace, jurisdictionsSeen };
}

describe("Gate 2 Hardening #1: Durable Cross-Isolate Nonce & Callback-Dedup Inbox", () => {
  test("rejects replayed nonces and deduplicates callbacks across two separate Worker isolates with zero alarms", async () => {
    const storage = new MemStorage();
    const inboxDo = new CallbackInboxDO({ storage, internalSecret: INTERNAL_SECRET });
    const { namespace, jurisdictionsSeen } = createFakeInboxNamespace(inboxDo);
    const durableInbox = new CloudflareDurableCallbackInboxClient({
      namespace,
      shardKey: "factory-inbox-eu-v1",
      internalSecret: INTERNAL_SECRET,
    });

    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const nowMs = clock.nowMs();
    const nowIso = clock.nowIso();

    await runRepo.createRun({
      runId: "run-iso-1",
      tenantId: "tenant-alpha",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      status: "running",
      shipSubstate: "none",
      stageAttempt: 1,
      retryCount: 0,
      executionEpoch: 1,
      version: 1,
      updatedAtIso: nowIso,
    });

    const orchestrator = new CloudflareOrchestratorAdapter(runtime, "eu", undefined, runRepo);
    await orchestrator.startRun({
      runId: "run-iso-1",
      tenantId: "tenant-alpha",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "op-iso-1",
      timeoutMs: 60_000,
    });

    // Two completely separate Worker isolates sharing ONLY the EU-pinned durableInbox DO.
    const isolateA = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      orchestrator,
      runRepo,
      durableInbox,
      nowMs: () => nowMs,
    });
    const isolateB = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      orchestrator,
      runRepo,
      durableInbox,
      nowMs: () => nowMs,
    });

    const bodyText = JSON.stringify({
      runId: "run-iso-1",
      tenantId: "tenant-alpha",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "op-iso-1",
      outcome: "succeeded",
    });
    const bodyBytes = UTF8_ENCODER.encode(bodyText);
    const tsSec = String(Math.floor(nowMs / 1000));

    const makeSignedReq = async (nonce: string): Promise<Request> => {
      const sig = await createCanonicalHmacHeader({
        secret: CALLBACK_SECRET,
        direction: "runner-to-worker",
        method: "POST",
        path: "/v1/callbacks/stage",
        timestampSec: tsSec,
        nonce,
        opKey: "op-iso-1",
        executionEpoch: "1",
        bodyBytes,
      });
      return new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "soleur-op-key": "op-iso-1",
          "x-soleur-timestamp": tsSec,
          "x-soleur-nonce": nonce,
          "x-soleur-execution-epoch": "1",
          "x-soleur-signature": sig,
        },
        body: bodyText,
      });
    };

    // 1. Isolate A accepts the initial callback.
    const res1 = await isolateA.fetch(await makeSignedReq("nonce-cross-1"));
    expect(res1.status).toBe(202);
    expect(await res1.json()).toEqual({ accepted: true, deduplicated: false });

    // 2. Replaying the EXACT same nonce to Isolate B fails closed (401 nonce_replay).
    const resReplay = await isolateB.fetch(await makeSignedReq("nonce-cross-1"));
    expect(resReplay.status).toBe(401);
    expect(await resReplay.json()).toEqual({ reason: "nonce_replay" });

    // 3. A fresh nonce for the SAME (runId, opKey, executionEpoch) on Isolate B deduplicates (200).
    const resDedup = await isolateB.fetch(await makeSignedReq("nonce-cross-2"));
    expect(resDedup.status).toBe(200);
    expect(await resDedup.json()).toEqual({ accepted: true, deduplicated: true });

    // 4. EU jurisdiction pinned on every RPC and zero alarms registered.
    expect(jurisdictionsSeen.length).toBeGreaterThan(0);
    expect(jurisdictionsSeen.every((j) => j === "eu")).toBe(true);
    expect(storage.alarmCalls).toBe(0);
  });

  test("releases in-flight claim when delivery fails so a legitimate retry succeeds", async () => {
    const storage = new MemStorage();
    const inbox = new DoStorageCallbackInbox(storage);
    const nowMs = 1_765_000_000_000;

    expect(await inbox.claimCallback("k1", nowMs, 60_000)).toBe("claimed");
    expect(await inbox.claimCallback("k1", nowMs + 1000, 60_000)).toBe("duplicate");
    await inbox.releaseCallbackClaim("k1");
    expect(await inbox.claimCallback("k1", nowMs + 2000, 60_000)).toBe("claimed");
    await inbox.completeCallback("k1", nowMs + 3000, 86_400_000);
    expect(await inbox.claimCallback("k1", nowMs + 4000, 60_000)).toBe("duplicate");
  });

  test("rejects raw secret header, bad HMAC signature, prototype-pollution keys, and skips unchanged writes on replay", async () => {
    const storage = new MemStorage();
    let putCount = 0;
    const countingStorage: typeof storage = Object.assign(Object.create(storage), {
      transaction: <T>(fn: (txn: import("../src/main-guard-do.ts").MainGuardStorageTxn) => Promise<T>) =>
        storage.transaction(async (txn) =>
          fn({
            get: (k) => txn.get(k),
            put: async (k, v) => {
              putCount += 1;
              await txn.put(k, v);
            },
            delete: (k) => txn.delete(k),
          }),
        ),
    });

    const inboxDo = new CallbackInboxDO({ storage: countingStorage, internalSecret: INTERNAL_SECRET });
    const body = JSON.stringify({
      op: "check_nonce",
      scope: "callback",
      nonce: "n1",
      nowMs: 1_765_000_000_000,
      ttlMs: 60_000,
    });

    // Legacy raw secret header without HMAC signature must be rejected (401).
    const rawHeaderRes = await inboxDo.fetch(
      new Request("https://do.internal/v1/inbox", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-inbox-secret": INTERNAL_SECRET,
        },
        body,
      }),
    );
    expect(rawHeaderRes.status).toBe(401);

    // Wrong HMAC signature must be rejected (401).
    const badSigRes = await inboxDo.fetch(
      new Request("https://do.internal/v1/inbox", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-inbox-signature": "00".repeat(32),
        },
        body,
      }),
    );
    expect(badSigRes.status).toBe(401);

    // Client with wrong secret surfaces GuardRefusalError(invalid_signature, 401).
    const { namespace } = createFakeInboxNamespace(inboxDo);
    const badClient = new CloudflareDurableCallbackInboxClient({
      namespace,
      shardKey: "factory-inbox-eu-v1",
      internalSecret: "wrong-internal-aaaa-bbbb",
    });
    await expect(
      badClient.checkAndRecordNonce("callback", "n1", 1_765_000_000_000, 60_000),
    ).rejects.toThrow(GuardRefusalError);

    // Prototype-pollution / oversized keys fail closed.
    const directInbox = new DoStorageCallbackInbox(countingStorage);
    await expect(
      directInbox.checkAndRecordNonce("callback", "__proto__", 1_765_000_000_000, 60_000),
    ).rejects.toThrow(GuardRefusalError);
    await expect(
      directInbox.claimCallback("k".repeat(300), 1_765_000_000_000, 60_000),
    ).rejects.toThrow(GuardRefusalError);

    // Unchanged replay/duplicate does NOT burn extra storage puts.
    const nowMs = 1_765_000_000_000;
    expect(await directInbox.checkAndRecordNonce("callback", "n-once", nowMs, 60_000)).toBe(true);
    const putsAfterFirst = putCount;
    expect(await directInbox.checkAndRecordNonce("callback", "n-once", nowMs + 1000, 60_000)).toBe(false);
    expect(putCount).toBe(putsAfterFirst);

    // T7 + cross-surface replay-cache isolation: 64-way hash-sharded buckets keep each DO value
    // strictly under 2 MB and prevent callback nonce bursts from evicting privacy nonces.
    const shardStorage = new MemStorage();
    const shardedInbox = new DoStorageCallbackInbox(shardStorage, 64);
    expect(await shardedInbox.checkAndRecordNonce("privacy", "priv-protected-1", nowMs, 600_000)).toBe(true);
    for (let i = 0; i < 200; i += 1) {
      await shardedInbox.checkAndRecordNonce("callback", `cb-burst-${i}`, nowMs, 600_000);
    }
    // Privacy nonce MUST still be rejected as a replay despite 200 callback nonces (> maxEntries)
    expect(await shardedInbox.checkAndRecordNonce("privacy", "priv-protected-1", nowMs + 1000, 600_000)).toBe(false);

    // Worst-case 256-byte keys spread across >=10 sharded buckets, each strictly < 16 KB (far below 2 MB SQLite DO cap and far below ~108 KB unsharded)
    const rawBigStorage = new MemStorage();
    const observedBuckets = new Map<string, unknown>();
    const observingStorage: MainGuardStorage = {
      get: (k) => rawBigStorage.get(k),
      put: async (k, v) => {
        observedBuckets.set(k, v);
        await rawBigStorage.put(k, v);
      },
      delete: async (k) => {
        observedBuckets.delete(k);
        return rawBigStorage.delete(k);
      },
      transaction: (fn) =>
        rawBigStorage.transaction((txn) =>
          fn({
            get: (k) => txn.get(k),
            put: async (k, v) => {
              observedBuckets.set(k, v);
              await txn.put(k, v);
            },
            delete: async (k) => {
              observedBuckets.delete(k);
              return txn.delete(k);
            },
          }),
        ),
    };
    const bigInbox = new DoStorageCallbackInbox(observingStorage, 10_000);
    for (let i = 0; i < 400; i += 1) {
      const k = `${String(i).padStart(4, "0")}-${"x".repeat(250)}`;
      await bigInbox.checkAndRecordNonce("callback", k, nowMs, 600_000);
    }
    expect(observedBuckets.size).toBeGreaterThanOrEqual(10);
    for (const [, val] of observedBuckets.entries()) {
      expect(JSON.stringify(val).length).toBeLessThan(16_000);
    }
  });

  test("does NOT release callback claim if deliverEvent succeeded and completeCallback throws", async () => {
    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const nowMs = clock.nowMs();
    await runRepo.createRun({
      runId: "run-comp-throw",
      tenantId: "tenant-alpha",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      status: "running",
      shipSubstate: "none",
      stageAttempt: 1,
      retryCount: 0,
      executionEpoch: 1,
      version: 1,
      updatedAtIso: clock.nowIso(),
    });
    const orchestrator = new CloudflareOrchestratorAdapter(runtime, "eu", undefined, runRepo);
    await orchestrator.startRun({
      runId: "run-comp-throw",
      tenantId: "tenant-alpha",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "op-comp-throw",
      timeoutMs: 60_000,
    });

    let releaseCalls = 0;
    const flakyInbox: DurableCallbackInboxPort = {
      checkAndRecordNonce: async () => true,
      claimCallback: async () => "claimed",
      completeCallback: async () => {
        throw new Error("do_transient_complete_error");
      },
      releaseCallbackClaim: async () => {
        releaseCalls += 1;
      },
    };

    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      orchestrator,
      runRepo,
      durableInbox: flakyInbox,
      nowMs: () => nowMs,
    });

    const bodyText = JSON.stringify({
      runId: "run-comp-throw",
      tenantId: "tenant-alpha",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "op-comp-throw",
      outcome: "succeeded",
    });
    const tsSec = String(Math.floor(nowMs / 1000));
    const sig = await createCanonicalHmacHeader({
      secret: CALLBACK_SECRET,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-comp-throw",
      opKey: "op-comp-throw",
      executionEpoch: "1",
      bodyBytes: UTF8_ENCODER.encode(bodyText),
    });

    await expect(
      handler.fetch(
        new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
          method: "POST",
          headers: {
            "content-type": "application/json",
            "soleur-op-key": "op-comp-throw",
            "x-soleur-timestamp": tsSec,
            "x-soleur-nonce": "nonce-comp-throw",
            "x-soleur-execution-epoch": "1",
            "x-soleur-signature": sig,
          },
          body: bodyText,
        }),
      ),
    ).rejects.toThrow("do_transient_complete_error");
    expect(releaseCalls).toBe(0);
  });

  test("native workerd R2Bucket and Queue bindings without runtime .jurisdiction work via adaptCfR2Bucket / adaptCfQueueBinding", async () => {
    const objects = new Map<string, string>();
    const uploaded = new Date(1_765_000_000_000);
    const nativeBucket: CfNativeR2BucketLike = {
      put: async (key, value, options) => {
        if (options?.onlyIf !== undefined) throw new Error("this stub does not model onlyIf");
        objects.set(key, typeof value === "string" ? value : new TextDecoder().decode(value));
        return {};
      },
      get: async (key) => {
        const val = objects.get(key);
        if (val === undefined) return null;
        return { key, size: val.length, uploaded, etag: `etag-${key}`, text: async () => val };
      },
      delete: async (keys) => {
        for (const k of Array.isArray(keys) ? keys : [keys]) objects.delete(k);
      },
      list: async () => ({
        objects: [...objects.entries()].map(([key, val]) => ({ key, size: val.length, uploaded })),
        truncated: false,
      }),
    };
    const sent: unknown[] = [];
    const nativeQueue: CfNativeQueueLike<import("../src/contracts.ts").CompoundingMessage> = {
      send: async (body) => {
        sent.push(body);
      },
    };

    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(
      adaptCfR2Bucket(nativeBucket, "eu"),
      telemetry,
      () => 1_765_000_000_000,
    );
    await store.writeArtifact({
      retentionClass: "structured-evidence",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      artifactId: "art-native",
      rawContent: "clean summary",
      redacted: true,
    });
    expect(objects.size).toBe(1);

    const queue = new CloudflareCompoundingQueue(
      adaptCfQueueBinding(nativeQueue, "eu"),
      telemetry,
    );
    await queue.enqueue({
      kind: "compound_event",
      envelope: {
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        stage: "ship",
        novel: true,
      },
    });
    expect(sent.length).toBe(1);
  });
});

describe("Gate 2 Hardening #2: External reconcile-by-opKey Probe on 504/524", () => {
  async function runWith524(reconciler: ExternalReconcilePort, secondDispatchStatus = 202) {
    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    const nowMs = clock.nowMs();

    await runRepo.createRun({
      runId: "run-rec-1",
      tenantId: "tenant-alpha",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      status: "running",
      shipSubstate: "none",
      stageAttempt: 1,
      retryCount: 0,
      executionEpoch: 1,
      version: 1,
      updatedAtIso: clock.nowIso(),
    });

    let dispatchCalls = 0;
    const signedAnswer = signedRunnerFetcher(DISPATCH_SECRET, {
      status: secondDispatchStatus,
      fields: secondDispatchStatus === 202 ? { accepted: true } : { code: "stale_execution_epoch" },
    });
    const tunnelFetcher: TunnelFetcher = {
      async fetch(input, init) {
        dispatchCalls += 1;
        if (dispatchCalls === 1) {
          return new Response("gateway timeout", { status: 524 });
        }
        return signedAnswer.fetch(input, init);
      },
    };

    const wf = new FactoryRunWorkflow({
      tunnelFetcher,
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: "cf-access-id",
      accessClientSecret: "cf-access-secret",
      hmacSecret: DISPATCH_SECRET,
      runRepo,
      telemetry,
      reconciler,
      nowMs: () => nowMs,
    });

    const instance = await runtime.create({
      id: "run-rec-1",
      params: {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        timeoutMs: 60_000,
      },
      jurisdiction: "eu",
    });

    return { wf, runtime, runRepo, instance, getDispatchCalls: () => dispatchCalls };
  }

  test("found_completed adopts remote completion with ZERO duplicate dispatch", async () => {
    const reconciler: ExternalReconcilePort = {
      async reconcileByOpKey(p) {
        return { kind: "found_completed", opKey: p.opKey, outcome: "succeeded", headSha: "abcdef123456" };
      },
    };
    const { wf, runtime, runRepo, getDispatchCalls } = await runWith524(reconciler);
    const result = await wf.run(
      {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        timeoutMs: 60_000,
      },
      runtime.createStepForInstance("run-rec-1"),
    );

    expect(result.status).toBe("succeeded");
    expect(result.reconcileResult?.kind).toBe("found_completed");
    expect(getDispatchCalls()).toBe(1);
    expect((await runRepo.getRun("run-rec-1"))?.status).toBe("succeeded");
  });

  test("found_running awaits completion callback without re-dispatching", async () => {
    const reconciler: ExternalReconcilePort = {
      async reconcileByOpKey(p) {
        return { kind: "found_running", opKey: p.opKey };
      },
    };
    const { wf, runtime, instance, getDispatchCalls } = await runWith524(reconciler);
    await instance.sendEvent({
      type: "stage-completed",
      payload: {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        outcome: "succeeded",
      },
    });

    const result = await wf.run(
      {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        timeoutMs: 60_000,
      },
      runtime.createStepForInstance("run-rec-1"),
    );
    expect(result.status).toBe("succeeded");
    expect(result.reconcileResult?.kind).toBe("found_running");
    expect(result.dispatchOutcome.kind).toBe("reconcile_by_op_key");
    expect(getDispatchCalls()).toBe(1);
  });

  test("not_found performs bounded single re-dispatch; probe_error, opKey mismatch, and throwing reconciler fail closed", async () => {
    const notFoundReconciler: ExternalReconcilePort = {
      async reconcileByOpKey(p) {
        return { kind: "not_found", opKey: p.opKey };
      },
    };
    const env1 = await runWith524(notFoundReconciler, 202);
    await env1.instance.sendEvent({
      type: "stage-completed",
      payload: {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        outcome: "succeeded",
      },
    });
    const res1 = await env1.wf.run(
      {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        timeoutMs: 60_000,
      },
      env1.runtime.createStepForInstance("run-rec-1"),
    );
    expect(res1.status).toBe("succeeded");
    expect(res1.reconcileResult?.kind).toBe("not_found");
    expect(res1.dispatchOutcome.kind).toBe("accepted");
    expect(env1.getDispatchCalls()).toBe(2);

    const errReconciler: ExternalReconcilePort = {
      async reconcileByOpKey() {
        return { kind: "probe_error", reason: "runner_unreachable" };
      },
    };
    const env2 = await runWith524(errReconciler);
    const res2 = await env2.wf.run(
      {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        timeoutMs: 60_000,
      },
      env2.runtime.createStepForInstance("run-rec-1"),
    );
    expect(res2.status).toBe("failed");
    expect(env2.getDispatchCalls()).toBe(1);

    // Mismatched opKey returned by reconciler fails closed.
    const mismatchReconciler: ExternalReconcilePort = {
      async reconcileByOpKey() {
        return { kind: "found_completed", opKey: "op-WRONG", outcome: "succeeded" };
      },
    };
    const env3 = await runWith524(mismatchReconciler);
    const res3 = await env3.wf.run(
      {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        timeoutMs: 60_000,
      },
      env3.runtime.createStepForInstance("run-rec-1"),
    );
    expect(res3.status).toBe("failed");
    expect(res3.reconcileResult?.kind).toBe("probe_error");

    // Throwing reconciler converts to probe_error and fails closed cleanly.
    const throwingReconciler: ExternalReconcilePort = {
      async reconcileByOpKey() {
        throw new Error("network_reset");
      },
    };
    const env4 = await runWith524(throwingReconciler);
    const res4 = await env4.wf.run(
      {
        runId: "run-rec-1",
        tenantId: "tenant-alpha",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-rec-1",
        timeoutMs: 60_000,
      },
      env4.runtime.createStepForInstance("run-rec-1"),
    );
    expect(res4.status).toBe("failed");
    expect(res4.reconcileResult).toEqual({ kind: "probe_error", reason: "reconcile_probe_threw" });
  });
});

describe("Gate 2 Hardening #3: GitHubAppMergeQueueClient (GitHub App Auth, Zero PAT)", () => {
  test("rejects PAT/OAuth tokens, non-api.github.com hosts, URL credentials/query, invalid branch/prNumber/sha fail-closed", async () => {
    const validAppToken = synthSecret("github_ghs");
    for (const badUrl of [
      "http://api.github.com",
      "https://evil.example",
      "https://user:pass@api.github.com",
      "https://api.github.com?foo=bar",
      "https://api.github.com:8443",
    ]) {
      expect(
        () =>
          new GitHubAppMergeQueueClient({
            owner: "jikig-ai",
            repo: "soleur",
            apiBaseUrl: badUrl,
            tokenProvider: { getInstallationToken: async () => validAppToken },
            fetcher: { fetch: async () => new Response("{}") },
          }),
      ).toThrow(GuardRefusalError);
    }

    for (const prefix of ["ghp", "github_pat", "gho", "ghu", "ghr"]) {
      const forbiddenToken = [prefix, "SyntheticForbiddenToken1234567890"].join("_");
      const badTokClient = new GitHubAppMergeQueueClient({
        owner: "jikig-ai",
        repo: "soleur",
        tokenProvider: { getInstallationToken: async () => forbiddenToken },
        fetcher: { fetch: async () => new Response("[]") },
      });
      await expect(badTokClient.getBranchRules("soleur", "main")).rejects.toThrow(GuardRefusalError);
    }

    const client = new GitHubAppMergeQueueClient({
      owner: "jikig-ai",
      repo: "soleur",
      tokenProvider: { getInstallationToken: async () => validAppToken },
      fetcher: { fetch: async () => new Response(JSON.stringify({ head: { sha: "not-a-sha" } })) },
    });
    await expect(client.getBranchRules("soleur", "..")).rejects.toThrow(GuardRefusalError);
    await expect(client.getMergeGroupChecks(0)).rejects.toThrow(GuardRefusalError);
    await expect(client.getMergeGroupChecks(-5)).rejects.toThrow(GuardRefusalError);
    await expect(client.getMergeGroupChecks(42)).rejects.toThrow("invalid head.sha");
  });

  test("implements all 8 GitHubMergeQueuePort methods with redirect:error and 422 LOCKED classification", async () => {
    const calls: Array<{ url: string; method: string; redirect: string | undefined }> = [];
    const fetcher: TunnelFetcher = {
      async fetch(input, init) {
        const url = typeof input === "string" ? input : input.url;
        const method = init?.method ?? "GET";
        calls.push({ url, method, redirect: init?.redirect });

        if (url.endsWith("/rules/branches/main")) {
          return new Response(
            JSON.stringify([
              {
                type: "merge_queue",
                parameters: { max_entries_to_build: 1, max_entries_to_merge: 3 },
              },
            ]),
            { status: 200 },
          );
        }
        if (url.endsWith("/check-runs") && method === "POST") {
          return new Response(JSON.stringify({ id: 1 }), { status: 201 });
        }
        if (url.endsWith("/pulls/42")) {
          return new Response(JSON.stringify({ head: { sha: "aaaa1111bbbb2222" } }), { status: 200 });
        }
        if (url.includes("/commits/aaaa1111bbbb2222/check-runs")) {
          return new Response(
            JSON.stringify({
              check_runs: [
                { id: 100, name: "ci-tests", status: "completed", conclusion: "failure" },
                { id: 200, name: "ci-tests", status: "completed", conclusion: "success" },
                { id: 300, name: "advisory-lint", status: "completed", conclusion: "success" },
                { id: 400, name: "advisory-lint", status: "completed", conclusion: "failure" },
              ],
            }),
            { status: 200 },
          );
        }
        if (url.endsWith("/pulls/42/merge") && method === "PUT") {
          return new Response(JSON.stringify({ merged: true, sha: "cccc3333dddd4444" }), { status: 200 });
        }
        if (url.endsWith("/graphql")) {
          const parsed = JSON.parse(String(init?.body ?? "{}")) as { query: string };
          if (parsed.query.includes("pullRequest(number: $number) { id }")) {
            return new Response(
              JSON.stringify({ data: { repository: { pullRequest: { id: "PR_node_42" } } } }),
              { status: 200 },
            );
          }
          if (parsed.query.includes("enqueuePullRequest")) {
            return new Response(
              JSON.stringify({ data: { enqueuePullRequest: { mergeQueueEntry: { id: "MQE_1" } } } }),
              { status: 200 },
            );
          }
          if (parsed.query.includes("dequeuePullRequest")) {
            return new Response(
              JSON.stringify({
                errors: [{ message: "Pull request is not currently in a merge queue" }],
              }),
              { status: 200 },
            );
          }
          if (parsed.query.includes("mergeQueue {")) {
            return new Response(
              JSON.stringify({
                data: {
                  repository: {
                    mergeQueue: {
                      entries: {
                        nodes: [
                          {
                            baseCommit: { oid: "base1111" },
                            headCommit: { oid: "mg2222" },
                            pullRequest: {
                              number: 42,
                              headRefOid: "aaaa1111bbbb2222",
                              labels: { nodes: [{ name: "soleur:repair-lane" }] },
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              }),
              { status: 200 },
            );
          }
          if (parsed.query.includes("mergeable")) {
            return new Response(
              JSON.stringify({
                data: {
                  repository: { pullRequest: { state: "MERGED", mergeable: "MERGEABLE" } },
                },
              }),
              { status: 200 },
            );
          }
        }
        return new Response("unexpected", { status: 500 });
      },
    };

    const client = new GitHubAppMergeQueueClient({
      owner: "jikig-ai",
      repo: "soleur",
      tokenProvider: { getInstallationToken: async () => synthSecret("github_ghs") },
      fetcher,
    });

    const rules = await client.getBranchRules("soleur", "main");
    expect(rules).toEqual({ mergeQueueActive: true, maxEntriesToBuild: 1, maxEntriesToMerge: 3 });

    await client.createOrUpdateCheckRun({
      headSha: "aaaa1111bbbb2222",
      name: "main-guard-admission",
      status: "completed",
      conclusion: "success",
      externalId: "ext-1",
      summary: "ok",
    });

    const checks = await client.getMergeGroupChecks(42);
    expect(checks["ci-tests"]).toBe("success");
    expect(checks["advisory-lint"]).toBe("failure");

    await client.enqueuePullRequest(
      {
        prNumber: 42,
        headSha: "aaaa1111bbbb2222",
        mergeGroupSha: "mg2222",
        baseSha: "base1111",
        lane: "repair",
        runId: "run-42",
      },
      { jump: true },
    );

    const queued = await client.listQueuedPullRequests();
    expect(queued.length).toBe(1);
    expect(queued[0]?.lane).toBe("repair");

    const deq = await client.dequeuePullRequest(42);
    expect(deq.ok).toBe(false);
    if (!deq.ok) {
      expect(deq.status).toBe(422);
    }

    const prState = await client.getPullRequestState(42);
    expect(prState).toEqual({ state: "MERGED", mergeable: "MERGEABLE" });

    const mergeRes = await client.mergePullRequest({
      prNumber: 42,
      expectedHeadOid: "aaaa1111bbbb2222",
    });
    expect(mergeRes).toEqual({ merged: true, mergeSha: "cccc3333dddd4444" });
    expect(calls.every((c) => c.redirect === "error")).toBe(true);
  });
});

describe("Gate 2 Hardening #4: Empirical G4 Run-Profile Telemetry Calibration", () => {
  const sample = (overrides: Partial<StageTelemetrySample> = {}): StageTelemetrySample => ({
    runId: "run-emp-1",
    workflowSteps: 80,
    workerRequests: 20,
    workerCpuMs: 120,
    workflowStateGbMonth: 0.0004,
    doRequests: 75,
    doActiveMsPerRequest: 4,
    doRowsRead: 400,
    doRowsWritten: 160,
    doSqliteGbMonth: 0.00001,
    queueMessages: 5,
    queuePayloadBytes: 3072,
    queueRetriesPerMessage: 2,
    r2ClassAOps: 18,
    r2ClassBOps: 36,
    r2ForensicTranscriptMb30d: 6,
    r2StructuredEvidenceMb90d: 1.5,
    ...overrides,
  });

  test("calibrates p95 profile cleanly within G4a <= 2.0% and raises driftWarning when empirical usage spikes", () => {
    const healthyReport = calibrateRunProfileFromTelemetry([
      sample({ runId: "r1" }),
      sample({ runId: "r2", workflowSteps: 95 }),
      sample({ runId: "r3", workflowSteps: 100 }),
    ]);
    expect(healthyReport.sampleCount).toBe(3);
    expect(healthyReport.g4aPassProFloor).toBe(true);
    expect(healthyReport.g4aPassSegmentB).toBe(true);
    expect(healthyReport.driftWarning).toBe(false);
    expect(healthyReport.calibratedProfile.workflowStepsPerRun).toBe(100);

    const driftedReport = calibrateRunProfileFromTelemetry([
      sample({ runId: "d1", workflowSteps: 220, r2ForensicTranscriptMb30d: 16 }),
      sample({ runId: "d2", workflowSteps: 240, r2ForensicTranscriptMb30d: 18 }),
    ]);
    expect(driftedReport.driftWarning).toBe(true);
    expect(driftedReport.calibratedMarginalCogsUsdPerTenant).toBeGreaterThan(
      driftedReport.baselineMarginalCogsUsdPerTenant,
    );
    expect(WORST_CASE_3_RETRY_RUN_PROFILE.workflowStepsPerRun).toBe(100);
  });

  test("enforces Cloudflare Queues 128 KB hard limit on p100 max(queuePayloadBytes) and rejects invalid bounds", () => {
    const samples: StageTelemetrySample[] = Array.from({ length: 24 }, (_, idx) =>
      sample({ runId: `ok-${idx}`, queuePayloadBytes: 2048 }),
    );
    samples.push(sample({ runId: "tail-spike", queuePayloadBytes: 150_000 }));
    const tailReport = calibrateRunProfileFromTelemetry(samples, { quantile: 0.95 });
    expect(tailReport.calibratedProfile.queuePayloadBytes).toBe(2048);
    expect(tailReport.maxQueuePayloadBytes).toBe(150_000);
    expect(tailReport.maxQueueHardLimitExceeded).toBe(true);
    expect(tailReport.g4aPassProFloor).toBe(false);
    expect(tailReport.g4aPassSegmentB).toBe(false);

    expect(() => calibrateRunProfileFromTelemetry([])).toThrow(RangeError);
    expect(() => calibrateRunProfileFromTelemetry([sample({ workflowSteps: -1 })])).toThrow(RangeError);
    expect(() => calibrateRunProfileFromTelemetry([sample()], { quantile: 0 })).toThrow(RangeError);
    expect(() => calibrateRunProfileFromTelemetry([sample()], { quantile: 1.5 })).toThrow(RangeError);
    expect(() => calibrateRunProfileFromTelemetry([sample()], { quantile: Number.NaN })).toThrow(RangeError);
    expect(() =>
      calibrateRunProfileFromTelemetry([sample()], { stormRunsPerTenantPerMonth: 0 }),
    ).toThrow(RangeError);
  });
});

describe("Gate 2 Build Artifact Parity: dist/index.js & dist/dispatch-sink.js match build-worker.ts --check", () => {
  test("committed Worker bundles exist and are reproducible with zero drift", () => {
    const workerRoot = resolve(import.meta.dir, "..");
    expect(existsSync(resolve(workerRoot, "dist/index.js"))).toBe(true);
    expect(existsSync(resolve(workerRoot, "dist/dispatch-sink.js"))).toBe(true);
    const res = spawnSync(process.execPath, [resolve(workerRoot, "scripts/build-worker.ts"), "--check"], {
      cwd: workerRoot,
      encoding: "utf8",
    });
    expect(res.status).toBe(0);
    expect(res.stdout).toContain("dist/index.js matches src/cf-entrypoint.ts");
    expect(res.stdout).toContain("dist/dispatch-sink.js matches src/dispatch-sink.ts");
  });
});
