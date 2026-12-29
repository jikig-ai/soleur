import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import {
  GuardRefusalError,
  assertHashedCallbackPayload,
  assertMinimalOrchestratorPayload,
  type OrchestratorProvider,
  type StageCallbackPayload,
} from "../src/contracts.ts";
import { CloudflareR2ArtifactStore } from "../src/compounding-pipeline.ts";
import { createWorkerFetchHandler, type FactoryWorkerEnv } from "../src/index.ts";
import { FactoryRunWorkflow, terminalForCallbackReason, type FactoryRunParams } from "../src/workflow.ts";
import { CALLBACK_REASONS } from "../../contract/runner-wire.ts";
import { createCanonicalHmacHeader, projectIdHash, tenantIdHash } from "../../contract/canonical-hmac.ts";
import {
  FakeClock,
  FakeR2Bucket,
  FakeWorkflowRuntime,
  InMemoryRunStateRepository,
  InMemoryTelemetrySink,
  signedRunnerFetcher,
} from "./helpers.ts";

/**
 * ADR-352 T6 / F1 / F21 callback rules: the closed `reason` enum and its mapping, the hashed
 * identity of `hetzner_tunnel` callbacks, the required `stageAttempt`, the outcome enum, and the
 * attempt-scoped dedup key.
 */

const WORKER_ORIGIN = "https://soleur-factory-orchestrator-staging.soleur.workers.dev";
const CALLBACK_SECRET = ["synthetic", "callback-hmac", "0701", "g".repeat(12)].join("-");
const INTERNAL_SECRET = ["synthetic", "main-guard-internal", "0702", "h".repeat(12)].join("-");
const DISPATCH_SECRET = ["synthetic", "dispatch-hmac", "0703", "r".repeat(12)].join("-");
const NOW_ISO = "2026-12-20T12:00:00.000Z";

const RUN = {
  runId: "run-cb-001",
  tenantId: "tenant-cb",
  projectId: "proj-cb",
  repoId: "repo-cb",
  stage: "implement" as const,
  stageAttempt: 2,
  executionEpoch: 4,
  opKey: "run-cb-001:implement:2:4",
};

async function hashedBody(overrides: Record<string, unknown> = {}): Promise<Record<string, unknown>> {
  return {
    runId: RUN.runId,
    tenantIdHash: await tenantIdHash(RUN.tenantId),
    projectIdHash: await projectIdHash(RUN.projectId),
    stage: RUN.stage,
    stageAttempt: RUN.stageAttempt,
    executionEpoch: RUN.executionEpoch,
    opKey: RUN.opKey,
    outcome: "failed",
    ...overrides,
  };
}

function rawBody(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    runId: RUN.runId,
    tenantId: RUN.tenantId,
    projectId: RUN.projectId,
    stage: RUN.stage,
    stageAttempt: RUN.stageAttempt,
    executionEpoch: RUN.executionEpoch,
    opKey: RUN.opKey,
    outcome: "succeeded",
    ...overrides,
  };
}

describe("T6 contract: closed reason enum and identity shapes", () => {
  test("reason must be a CALLBACK_REASONS member and is refused with outcome succeeded", () => {
    for (const reason of CALLBACK_REASONS) {
      expect(assertMinimalOrchestratorPayload(rawBody({ outcome: "failed", reason }), "workflow").reason).toBe(reason);
    }
    for (const bad of ["TIMEOUT", "oom", "", 3]) {
      expect(() => assertMinimalOrchestratorPayload(rawBody({ outcome: "failed", reason: bad }), "workflow")).toThrow(
        GuardRefusalError,
      );
    }
    expect(() => assertMinimalOrchestratorPayload(rawBody({ outcome: "succeeded", reason: "timeout" }), "workflow")).toThrow(
      GuardRefusalError,
    );
  });

  test("F1/F21: a hashed callback refuses raw tenantId/projectId and malformed hashes; a raw envelope refuses hash keys", async () => {
    const ok = assertHashedCallbackPayload(await hashedBody({ reason: "timeout" }), "workflow");
    expect(ok.tenantIdHash).toBe(await tenantIdHash(RUN.tenantId));
    expect("tenantId" in ok).toBe(false);
    for (const extra of [{ tenantId: RUN.tenantId }, { projectId: RUN.projectId }]) {
      const body = await hashedBody(extra);
      expect(() => assertHashedCallbackPayload(body, "workflow")).toThrow(GuardRefusalError);
    }
    await expect(
      (async () => assertHashedCallbackPayload(await hashedBody({ tenantIdHash: "A".repeat(64) }), "workflow"))(),
    ).rejects.toBeInstanceOf(GuardRefusalError);
    await expect(
      (async () => assertHashedCallbackPayload(await hashedBody({ projectIdHash: undefined }), "workflow"))(),
    ).rejects.toBeInstanceOf(GuardRefusalError);
    expect(() =>
      assertMinimalOrchestratorPayload(rawBody({ tenantIdHash: "a".repeat(64) }), "workflow"),
    ).toThrow(GuardRefusalError);
  });

  test("hetzner_tunnel outcome outside {succeeded, failed} is refused", async () => {
    await expect(
      (async () => assertHashedCallbackPayload(await hashedBody({ outcome: "passed" }), "workflow"))(),
    ).rejects.toBeInstanceOf(GuardRefusalError);
  });

  test("terminalForCallbackReason: timeout -> timed_out/stage_timeout; others -> failed/stage_failed_<reason>", () => {
    expect(terminalForCallbackReason("timeout")).toEqual({ status: "timed_out", terminationReason: "stage_timeout" });
    expect(terminalForCallbackReason("stage_error")).toEqual({ status: "failed", terminationReason: "stage_failed_stage_error" });
    expect(terminalForCallbackReason("runner_restart_aborted")).toEqual({
      status: "failed",
      terminationReason: "stage_failed_runner_restart_aborted",
    });
  });
});

describe("T6 workflow mapping of the callback reason (hetzner_tunnel, hashed identity)", () => {
  const PARAMS: FactoryRunParams = { ...RUN, timeoutMs: 600_000 };

  async function runWithCallback(payload: Record<string, unknown>) {
    const clock = new FakeClock(NOW_ISO);
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    await runRepo.createRun({
      ...RUN,
      status: "running",
      shipSubstate: "none",
      retryCount: 0,
      version: 1,
      updatedAtIso: NOW_ISO,
    });
    await runtime.create({ id: RUN.runId, params: {}, jurisdiction: "eu" });
    const inst = await runtime.get(RUN.runId);
    await inst.sendEvent({ type: "stage-completed", payload });
    const wf = new FactoryRunWorkflow({
      tunnelFetcher: signedRunnerFetcher(DISPATCH_SECRET),
      dispatchUrl: "https://factory-runner-staging.soleur.ai/v1/dispatch",
      accessClientId: "id",
      accessClientSecret: "secret",
      hmacSecret: DISPATCH_SECRET,
      runRepo,
      telemetry: new InMemoryTelemetrySink(),
      nowMs: () => clock.nowMs(),
      dispatchMode: "hetzner_tunnel",
    });
    const result = await wf.run(PARAMS, runtime.createStepForInstance(RUN.runId));
    return { result, persisted: await runRepo.getRun(RUN.runId) };
  }

  for (const [reason, status, terminationReason] of [
    ["timeout", "timed_out", "stage_timeout"],
    ["stage_error", "failed", "stage_failed_stage_error"],
    ["runner_restart_aborted", "failed", "stage_failed_runner_restart_aborted"],
    [null, "failed", "stage_failed"],
  ] as const) {
    test(`callback failed with reason ${String(reason)} -> ${status} / ${terminationReason}`, async () => {
      const { result, persisted } = await runWithCallback(await hashedBody(reason === null ? {} : { reason }));
      expect(result.status).toBe(status);
      expect(persisted?.terminationReason).toBe(terminationReason);
    });
  }

  test("a raw-identity callback in hetzner_tunnel mode is refused, never committed", async () => {
    await expect(runWithCallback(rawBody())).rejects.toBeInstanceOf(GuardRefusalError);
  });

  test("a callback hashed from another tenant is a 409 callback_field_mismatch", async () => {
    await expect(
      runWithCallback(await hashedBody({ tenantIdHash: await tenantIdHash("tenant-other") })),
    ).rejects.toMatchObject({ reason: "callback_field_mismatch" });
  });
});

describe("Worker callback handler rules (index.ts)", () => {
  interface Harness {
    readonly handler: { fetch(request: Request): Promise<Response> };
    readonly delivered: StageCallbackPayload[];
    readonly bucket: FakeR2Bucket;
    readonly runRepo: InMemoryRunStateRepository;
    readonly clock: FakeClock;
  }

  async function harness(mode: FactoryWorkerEnv["dispatchMode"], seedRun = true): Promise<Harness> {
    const clock = new FakeClock(NOW_ISO);
    const bucket = new FakeR2Bucket(clock);
    const runRepo = new InMemoryRunStateRepository();
    if (seedRun) {
      await runRepo.createRun({
        ...RUN,
        status: "waiting_stage",
        shipSubstate: "none",
        retryCount: 0,
        version: 1,
        updatedAtIso: NOW_ISO,
      });
    }
    const delivered: StageCallbackPayload[] = [];
    const orchestrator: OrchestratorProvider = {
      async startRun() {
        return { instanceId: "unused" };
      },
      async deliverEvent(input) {
        delivered.push(input.payload);
        return { normalizedType: "stage-completed" };
      },
      async cancelRun() {},
    } as unknown as OrchestratorProvider;
    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      orchestrator,
      runRepo,
      artifactBucket: bucket,
      telemetry: new InMemoryTelemetrySink(),
      nowMs: () => clock.nowMs(),
      ...(mode !== undefined ? { dispatchMode: mode } : {}),
    };
    return { handler: createWorkerFetchHandler(env), delivered, bucket, runRepo, clock };
  }

  let nonceCounter = 0;
  async function callback(h: Harness, body: Record<string, unknown>, opKey = RUN.opKey): Promise<Response> {
    const bodyText = JSON.stringify(body);
    const timestampSec = String(Math.floor(h.clock.nowMs() / 1000));
    const nonce = `nonce-cb-${(nonceCounter += 1)}`;
    const epoch = String(body["executionEpoch"] ?? "");
    const signature = await createCanonicalHmacHeader({
      secret: CALLBACK_SECRET,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec,
      nonce,
      opKey,
      executionEpoch: epoch,
      bodyBytes: new TextEncoder().encode(bodyText),
    });
    return h.handler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "soleur-op-key": opKey,
          "x-soleur-timestamp": timestampSec,
          "x-soleur-nonce": nonce,
          "x-soleur-execution-epoch": epoch,
          "x-soleur-signature": signature,
        },
        body: bodyText,
      }),
    );
  }

  test("hetzner_tunnel: a hashed callback is accepted and delivered without any raw id", async () => {
    const h = await harness("hetzner_tunnel");
    const res = await callback(h, await hashedBody({ reason: "timeout" }));
    expect(res.status).toBe(202);
    expect(h.delivered.length).toBe(1);
    expect(JSON.stringify(h.delivered[0])).not.toContain(RUN.tenantId);
  });

  test("hetzner_tunnel: a raw tenantId is a 400", async () => {
    const h = await harness("hetzner_tunnel");
    expect((await callback(h, rawBody())).status).toBe(400);
    expect((await callback(h, { ...(await hashedBody()), tenantId: RUN.tenantId })).status).toBe(400);
    expect(h.delivered.length).toBe(0);
  });

  test("hetzner_tunnel: a missing stageAttempt or a lower stageAttempt is a 409", async () => {
    const h = await harness("hetzner_tunnel");
    const { stageAttempt: _drop, ...noAttempt } = await hashedBody();
    expect((await callback(h, noAttempt)).status).toBe(409);
    expect((await callback(h, await hashedBody({ stageAttempt: 1 }))).status).toBe(409);
    expect(h.delivered.length).toBe(0);
  });

  test("hetzner_tunnel: a projectIdHash of another project is a 409", async () => {
    const h = await harness("hetzner_tunnel");
    expect((await callback(h, await hashedBody({ projectIdHash: await projectIdHash("proj-other") }))).status).toBe(409);
  });

  test("hetzner_tunnel: outcome outside the enum is a 400; reason with succeeded is a 400", async () => {
    const h = await harness("hetzner_tunnel");
    expect((await callback(h, await hashedBody({ outcome: "passed" }))).status).toBe(400);
    expect((await callback(h, await hashedBody({ outcome: "succeeded", reason: "timeout" }))).status).toBe(400);
  });

  test("dedup key carries the stageAttempt: a replayed callback dedups, the same attempt never double-delivers", async () => {
    const h = await harness("hetzner_tunnel");
    const body = await hashedBody();
    expect((await callback(h, body)).status).toBe(202);
    const replay = await callback(h, body);
    expect(replay.status).toBe(200);
    expect(await replay.json()).toEqual({ accepted: true, deduplicated: true });
    expect(h.delivered.length).toBe(1);
    // The run moves to the next attempt under the same opKey and epoch: its callback is a new
    // key, never deduplicated against the earlier attempt's.
    const current = await h.runRepo.getRun(RUN.runId);
    const moved = await h.runRepo.transitionRun(RUN.runId, current!.version, {
      status: "waiting_stage",
      stageAttempt: RUN.stageAttempt + 1,
      updatedAtIso: NOW_ISO,
    });
    expect(moved.ok).toBe(true);
    const next = await callback(h, await hashedBody({ stageAttempt: RUN.stageAttempt + 1 }));
    expect(next.status).toBe(202);
    expect(h.delivered.length).toBe(2);
  });

  test("F1: run-not-found reads the tombstone by hash -> 410 tenant_erased", async () => {
    const h = await harness("hetzner_tunnel", false);
    const store = new CloudflareR2ArtifactStore(h.bucket, new InMemoryTelemetrySink(), () => h.clock.nowMs());
    expect((await callback(h, await hashedBody())).status).toBe(404);
    await store.installTenantTombstone(RUN.tenantId);
    const res = await callback(h, await hashedBody());
    expect(res.status).toBe(410);
    expect(await res.json()).toEqual({ reason: "tenant_erased" });
  });

  test("staging_sink is unchanged: the raw envelope is accepted and hash keys are refused", async () => {
    const h = await harness("staging_sink");
    expect((await callback(h, rawBody())).status).toBe(202);
    const h2 = await harness(undefined);
    expect((await callback(h2, rawBody({ tenantIdHash: await tenantIdHash(RUN.tenantId) }))).status).toBe(400);
  });
});
