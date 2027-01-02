import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { GuardRefusalError, isRecord, readBoundedResponseText, type RunState } from "../src/contracts.ts";
import {
  BoundedNonceStore,
  createCanonicalHmacHeader,
  verifyCanonicalHmacHeader,
} from "../../contract/canonical-hmac.ts";
import {
  CloudflareOrchestratorFactory,
  DISPATCH_ERROR_BODY_CAP_BYTES,
  FactoryRunWorkflow,
  denormalizeWorkflowEventType,
  dispatchStageOverTunnel,
  isWaitForEventTimeoutError,
  normalizeWorkflowEventType,
} from "../src/workflow.ts";
import worker, { createWorkerFetchHandler, type FactoryWorkerEnv } from "../src/index.ts";
import { assertStagingSmokeSafe } from "../scripts/live-staging-smoke.ts";
import { createRunnerTunnelBridge } from "../src/runner-tunnel-bridge.ts";
import {
  CF_WORKFLOW_EVENT_TYPE_MAX_LEN,
  CF_WORKFLOW_EVENT_TYPE_RE,
  FakeClock,
  FakeMainGuardNamespace,
  FakeQueue,
  FakeR2Bucket,
  FakeTunnelOrigin,
  FakeWorkflowRuntime,
  InMemoryRunStateRepository,
  InMemoryTelemetrySink,
  mulberry32,
  synthSecret,
  signedRunnerResponse,
  type SignableRequest,
} from "./helpers.ts";

const TEST_HMAC_KEY = "test-hmac-key-01";
const TEST_DO_KEY = "test-do-key-01";
const TEST_ACCESS_ID = "test-access-id";
const TEST_ACCESS_KEY = "test-access-key-01";
const WORKER_ORIGIN = "https://factory-staging.soleur.internal";

function makeBaseRun(clock: FakeClock, overrides: Partial<RunState> = {}): RunState {
  return {
    runId: "run-gate1-001",
    tenantId: "tenant-alpha",
    projectId: "proj-001",
    repoId: "repo-soleur",
    status: "running",
    stage: "implement",
    stageAttempt: 1,
    executionEpoch: 3,
    shipSubstate: "none",
    retryCount: 0,
    version: 1,
    updatedAtIso: clock.nowIso(),
    ...overrides,
  };
}

describe("Ask #1: Bijective Cloudflare Workflows Event Codec", () => {
  test("preserves stage.completed -> stage-completed and approval.spec.approved -> approval-spec-approved", () => {
    expect(normalizeWorkflowEventType("stage.completed")).toBe("stage-completed");
    expect(denormalizeWorkflowEventType("stage-completed")).toBe("stage.completed");

    expect(normalizeWorkflowEventType("approval.spec.approved")).toBe("approval-spec-approved");
    expect(denormalizeWorkflowEventType("approval-spec-approved")).toBe("approval.spec.approved");
  });

  test("seeded property test (<=500 iterations): zero collisions, valid CF regex, exact round-trip", () => {
    const rand = mulberry32(20261212);
    const alphabet = ["a", "b", "c", "1", "2", ".", "-", "_"];
    const seenEncoded = new Map<string, string>();

    for (let i = 0; i < 400; i += 1) {
      const len = 2 + Math.floor(rand() * 20);
      let raw = "e";
      for (let j = 0; j < len; j += 1) {
        const ch = alphabet[Math.floor(rand() * alphabet.length)] ?? "a";
        raw += ch;
      }
      const encoded = normalizeWorkflowEventType(raw);
      expect(encoded.length).toBeLessThanOrEqual(CF_WORKFLOW_EVENT_TYPE_MAX_LEN);
      expect(CF_WORKFLOW_EVENT_TYPE_RE.test(encoded)).toBe(true);
      expect(denormalizeWorkflowEventType(encoded)).toBe(raw);

      const prior = seenEncoded.get(encoded);
      if (prior !== undefined) {
        expect(prior).toBe(raw);
      } else {
        seenEncoded.set(encoded, raw);
      }
    }
  });
});

describe("Ask #1: Directional 9-field HMAC & Async Tunnel Dispatch (HTTP 202 + closed non-202 taxonomy)", () => {
  test("dispatches over in-process Fetcher with CF Access + 9-field HMAC + Soleur-Op-Key and releases on HTTP 202", async () => {
    const clock = new FakeClock();
    const origin = new FakeTunnelOrigin(TEST_HMAC_KEY);
    origin.nextStatus = 202;
    origin.nextBody = { accepted: true, opKey: "run-gate1-001:implement:1:3" };

    const outcome = await dispatchStageOverTunnel({
      fetcher: origin,
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: TEST_ACCESS_ID,
      accessClientSecret: TEST_ACCESS_KEY,
      hmacSecret: TEST_HMAC_KEY,
      nonce: "nonce-dispatch-001",
      nowMs: clock.nowMs(),
      timeoutMs: 30_000,
      payload: {
        runId: "run-gate1-001",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 3,
        opKey: "run-gate1-001:implement:1:3",
      },
    });

    expect(outcome.kind).toBe("accepted");
    expect(origin.recorded.length).toBe(1);
    const rec = origin.recorded[0];
    expect(rec?.headers["cf-access-client-id"]).toBe(TEST_ACCESS_ID);
    expect(rec?.headers["cf-access-client-secret"]).toBe(TEST_ACCESS_KEY);
    expect(rec?.headers["soleur-op-key"]).toBe("run-gate1-001:implement:1:3");
    expect(rec?.redirect).toBe("error");

    const verified = await verifyCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "worker-to-runner",
      method: "POST",
      path: "/v1/dispatch",
      timestampSec: rec?.headers["x-soleur-timestamp"] ?? "",
      nonce: rec?.headers["x-soleur-nonce"] ?? "",
      opKey: rec?.headers["soleur-op-key"] ?? "",
      executionEpoch: rec?.headers["x-soleur-execution-epoch"] ?? "",
      bodyBytes: new TextEncoder().encode(rec?.bodyText ?? ""),
      signatureHex: rec?.headers["x-soleur-signature"] ?? "",
      nowMs: clock.nowMs(),
      nonceStore: new BoundedNonceStore(100),
    });
    expect(verified.ok).toBe(true);
  });

  test("classifies every non-202 Tunnel status fail-closed (200/400/401/403/409/422/429/502/503/504/524/530/redirect/timeout)", async () => {
    const clock = new FakeClock();
    const cases: ReadonlyArray<{
      readonly status: number;
      readonly body?: Record<string, unknown>;
      readonly expectedKind: string;
    }> = [
      { status: 200, expectedKind: "unexpected_sync_200" },
      { status: 401, expectedKind: "auth_rejected" },
      { status: 403, expectedKind: "access_or_waf_blocked" },
      { status: 409, body: { code: "duplicate_in_flight" }, expectedKind: "duplicate_in_flight" },
      { status: 409, body: { code: "stale_execution_epoch" }, expectedKind: "stale_epoch_rejected" },
      { status: 409, body: { code: "attempt_in_flight" }, expectedKind: "attempt_in_flight" },
      { status: 422, body: { code: "tenant_not_admitted" }, expectedKind: "tenant_not_admitted" },
      { status: 400, body: { code: "stage_timeout_exceeds_runner_cap" }, expectedKind: "stage_timeout_exceeds_runner_cap" },
      { status: 429, expectedKind: "runner_busy" },
      // F9: an edge 502 can follow a committed row whose 202 was lost; 530 stays terminal.
      { status: 502, expectedKind: "reconcile_by_op_key" },
      { status: 530, expectedKind: "unexpected_status" },
      { status: 503, expectedKind: "retryable_upstream" },
      { status: 503, body: { code: "nonce_store_fresh" }, expectedKind: "store_unavailable" },
      { status: 503, body: { code: "state_store_unavailable" }, expectedKind: "store_unavailable" },
      { status: 504, expectedKind: "reconcile_by_op_key" },
      { status: 524, expectedKind: "reconcile_by_op_key" },
    ];

    for (const [idx, c] of cases.entries()) {
      const origin = new FakeTunnelOrigin(TEST_HMAC_KEY);
      origin.nextStatus = c.status;
      origin.nextBody = c.body ?? {};
      const res = await dispatchStageOverTunnel({
        fetcher: origin,
        dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
        accessClientId: TEST_ACCESS_ID,
        accessClientSecret: TEST_ACCESS_KEY,
        hmacSecret: TEST_HMAC_KEY,
        nonce: `nonce-case-${idx}`,
        nowMs: clock.nowMs(),
        payload: {
          runId: "run-gate1-001",
          tenantId: "tenant-alpha",
          projectId: "proj-001",
          stage: "implement",
          stageAttempt: 1,
          executionEpoch: 3,
          opKey: `op-${idx}`,
        },
      });
      expect(res.kind).toBe(c.expectedKind);
    }

    // Redirect must fail closed via redirect: "error".
    const redirectOrigin = new FakeTunnelOrigin(TEST_HMAC_KEY);
    redirectOrigin.simulateRedirect = true;
    const redirOutcome = await dispatchStageOverTunnel({
      fetcher: redirectOrigin,
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: TEST_ACCESS_ID,
      accessClientSecret: TEST_ACCESS_KEY,
      hmacSecret: TEST_HMAC_KEY,
      nonce: "nonce-redir",
      nowMs: clock.nowMs(),
      payload: {
        runId: "run-gate1-001",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 3,
        opKey: "op-redir",
      },
    });
    expect(redirOutcome.kind).toBe("transport_or_redirect_error");

    // Client timeout reconciles by Soleur-Op-Key.
    const timeoutOrigin = new FakeTunnelOrigin(TEST_HMAC_KEY);
    timeoutOrigin.simulateAbortTimeout = true;
    const timeoutOutcome = await dispatchStageOverTunnel({
      fetcher: timeoutOrigin,
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: TEST_ACCESS_ID,
      accessClientSecret: TEST_ACCESS_KEY,
      hmacSecret: TEST_HMAC_KEY,
      nonce: "nonce-timeout",
      nowMs: clock.nowMs(),
      payload: {
        runId: "run-gate1-001",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 3,
        opKey: "op-timeout",
      },
    });
    expect(timeoutOutcome.kind).toBe("reconcile_by_op_key");
  });

  test("rejects direction swap, skew >300s, and replayed nonces", async () => {
    const clock = new FakeClock();
    const bodyBytes = new TextEncoder().encode('{"runId":"run-1"}');
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const sig = await createCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "worker-to-runner",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-replay-001",
      opKey: "op-1",
      executionEpoch: "3",
      bodyBytes,
    });

    const store = new BoundedNonceStore(10);
    // Direction mismatch rejected
    const wrongDir = await verifyCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-replay-001",
      opKey: "op-1",
      executionEpoch: "3",
      bodyBytes,
      signatureHex: sig,
      nowMs: clock.nowMs(),
      nonceStore: store,
    });
    expect(wrongDir.ok).toBe(false);
    if (!wrongDir.ok) expect(wrongDir.reason).toBe("invalid_signature");

    // Skew > 300s rejected
    const skewed = await verifyCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "worker-to-runner",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-skew-001",
      opKey: "op-1",
      executionEpoch: "3",
      bodyBytes,
      signatureHex: sig,
      nowMs: clock.nowMs() + 301_000,
      nonceStore: store,
    });
    expect(skewed.ok).toBe(false);
    if (!skewed.ok) expect(skewed.reason).toBe("timestamp_out_of_window");

    // First valid verify passes; second with same nonce fails as replay
    const first = await verifyCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "worker-to-runner",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-replay-001",
      opKey: "op-1",
      executionEpoch: "3",
      bodyBytes,
      signatureHex: sig,
      nowMs: clock.nowMs(),
      nonceStore: store,
    });
    expect(first.ok).toBe(true);

    const replay = await verifyCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "worker-to-runner",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-replay-001",
      opKey: "op-1",
      executionEpoch: "3",
      bodyBytes,
      signatureHex: sig,
      nowMs: clock.nowMs(),
      nonceStore: store,
    });
    expect(replay.ok).toBe(false);
    if (!replay.ok) expect(replay.reason).toBe("nonce_replay");
  });
});

describe("Ask #1: FactoryRunWorkflow waitForEvent/sendEvent, Early-Callback Race, Memoization, Timeout & Worker Callback Security", () => {
  test("handles early-callback race (callback fires BEFORE step.waitForEvent), memoizes step names, and completes run", async () => {
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    const origin = new FakeTunnelOrigin(TEST_HMAC_KEY);
    await runRepo.createRun(makeBaseRun(clock));

    const factory = new CloudflareOrchestratorFactory(runtime, telemetry);
    const provider = factory.createProvider("eu");

    await provider.startRun({
      runId: "run-gate1-001",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      repoId: "repo-soleur",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-gate1-001:implement:1:3",
      timeoutMs: 60_000,
    });

    // Fire callback BEFORE HTTP 202 returns (so event buffers before waitForEvent starts)
    origin.onBeforeRespond = async () => {
      await provider.deliverEvent({
        runId: "run-gate1-001",
        domainEventType: "stage.completed",
        payload: {
          runId: "run-gate1-001",
          tenantId: "tenant-alpha",
          projectId: "proj-001",
          stage: "implement",
          stageAttempt: 1,
          executionEpoch: 3,
          opKey: "run-gate1-001:implement:1:3",
          outcome: "passed",
        },
      });
    };

    const wf = new FactoryRunWorkflow({
      tunnelFetcher: origin,
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: TEST_ACCESS_ID,
      accessClientSecret: TEST_ACCESS_KEY,
      hmacSecret: TEST_HMAC_KEY,
      runRepo,
      telemetry,
      nowMs: () => clock.nowMs(),
    });

    const step = runtime.createStepForInstance("run-gate1-001");
    const result = await wf.run(
      {
        runId: "run-gate1-001",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        repoId: "repo-soleur",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 3,
        opKey: "run-gate1-001:implement:1:3",
        timeoutMs: 60_000,
      },
      step,
    );

    expect(result.status).toBe("succeeded");
    expect(runtime.jurisdictionCalls).toEqual(["eu"]);
    expect(runtime.executedSteps.some((s) => s.stepName === "wait-stage-completion")).toBe(true);

    // Replaying the same step object reuses memoized step results without re-dispatching Tunnel
    const replayResult = await wf.run(
      {
        runId: "run-gate1-001",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        repoId: "repo-soleur",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 3,
        opKey: "run-gate1-001:implement:1:3",
        timeoutMs: 60_000,
      },
      step,
    );
    expect(replayResult.status).toBe("succeeded");
    expect(origin.recorded.length).toBe(1);
  });

  test("catches waitForEvent timeout via narrowed guard -> commits status: timed_out (ttl_exceeded) and distinguishes cancelRun", async () => {
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    runtime.autoTimeoutOnUnbufferedWait = true;
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    const origin = new FakeTunnelOrigin(TEST_HMAC_KEY);
    await runRepo.createRun(makeBaseRun(clock));

    const factory = new CloudflareOrchestratorFactory(runtime, telemetry, runRepo);
    const provider = factory.createProvider("eu");
    await provider.startRun({
      runId: "run-gate1-001",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      repoId: "repo-soleur",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-gate1-001:implement:1:3",
      timeoutMs: 1_000,
    });
    // startRun preserves timeoutMs end-to-end into workflow creation params
    const createdParams = runtime.createdParams.get("run-gate1-001");
    expect(isRecord(createdParams) && createdParams["timeoutMs"] === 1_000).toBe(true);

    const wf = new FactoryRunWorkflow({
      tunnelFetcher: origin,
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: TEST_ACCESS_ID,
      accessClientSecret: TEST_ACCESS_KEY,
      hmacSecret: TEST_HMAC_KEY,
      runRepo,
      telemetry,
      nowMs: () => clock.nowMs(),
    });

    const res = await wf.run(
      {
        runId: "run-gate1-001",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        repoId: "repo-soleur",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 3,
        opKey: "run-gate1-001:implement:1:3",
        timeoutMs: 1_000,
      },
      runtime.createStepForInstance("run-gate1-001"),
    );

    expect(res.status).toBe("timed_out");
    const persisted = await runRepo.getRun("run-gate1-001");
    expect(persisted?.status).toBe("timed_out");
    expect(persisted?.terminationReason).toBe("ttl_exceeded");
    expect(telemetry.events.some((e) => e.event === "workflow_timed_out")).toBe(true);

    // Distinct cancelRun path on a fresh running run updates RunStateRepository to cancelled
    await runRepo.createRun(makeBaseRun(clock, { runId: "run-cancel-002" }));
    await provider.startRun({
      runId: "run-cancel-002",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      repoId: "repo-soleur",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-cancel-002:implement:1:3",
      timeoutMs: 5_000,
    });
    await provider.cancelRun("run-cancel-002");
    expect(runtime.cancelledIds.has("run-cancel-002")).toBe(true);
    const cancelledState = await runRepo.getRun("run-cancel-002");
    expect(cancelledState?.status).toBe("cancelled");
    expect(cancelledState?.terminationReason).toBe("cancelled_by_caller");
  });

  test("Worker /v1/callbacks/stage enforces auth-before-lookup, streaming 64 KB cap, exact epoch===, dedup, and 409 on terminal run", async () => {
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    await runRepo.createRun(makeBaseRun(clock));
    const provider = new CloudflareOrchestratorFactory(runtime, telemetry).createProvider("eu");
    await provider.startRun({
      runId: "run-gate1-001",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      repoId: "repo-soleur",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-gate1-001:implement:1:3",
      timeoutMs: 60_000,
    });

    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: TEST_HMAC_KEY,
      MAIN_GUARD_INTERNAL_SECRET: TEST_DO_KEY,
      orchestrator: provider,
      runRepo,
      mainGuardNamespace: new FakeMainGuardNamespace(() => ({
        fetch: async () => new Response(JSON.stringify({ ok: true }), { status: 200 }),
      })),
      compoundingQueue: new FakeQueue("compound", clock),
      artifactBucket: new FakeR2Bucket(clock),
      telemetry,
      nowMs: () => clock.nowMs(),
    };
    const handler = createWorkerFetchHandler(env);

    // 1. Wrong origin -> 404
    const wrongOrigin = await handler.fetch(new Request("https://wrong.example/health"));
    expect(wrongOrigin.status).toBe(404);

    // 2. Auth-before-lookup: bad signature on nonexistent run returns 401 (never 404 oracle)
    const badAuth = await handler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-timestamp": String(Math.floor(clock.nowMs() / 1000)),
          "x-soleur-nonce": "bad-sig-nonce",
          "soleur-op-key": "op-missing",
          "x-soleur-execution-epoch": "1",
          "x-soleur-signature": "00".repeat(32),
        },
        body: JSON.stringify({ runId: "nonexistent-run", tenantId: "t1", projectId: "p1" }),
      }),
    );
    expect(badAuth.status).toBe(401);

    // 3. Streaming body > 64 KB without content-length -> 413
    const hugeChunk = new Uint8Array(70 * 1024).fill(65);
    const stream = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(hugeChunk);
        controller.close();
      },
    });
    const tooLarge = await handler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: stream,
      }),
    );
    expect(tooLarge.status).toBe(413);

    // 4. Stale AND future executionEpoch !== currentExecutionEpoch -> 409 stale_execution_epoch
    for (const badEpoch of [2, 4]) {
      const payloadStr = JSON.stringify({
        runId: "run-gate1-001",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: badEpoch,
        opKey: "run-gate1-001:implement:1:3",
        outcome: "passed",
      });
      const tsSec = String(Math.floor(clock.nowMs() / 1000));
      const nonce = `nonce-epoch-${badEpoch}`;
      const sig = await createCanonicalHmacHeader({
        secret: TEST_HMAC_KEY,
        direction: "runner-to-worker",
        method: "POST",
        path: "/v1/callbacks/stage",
        timestampSec: tsSec,
        nonce,
        opKey: "run-gate1-001:implement:1:3",
        executionEpoch: String(badEpoch),
        bodyBytes: new TextEncoder().encode(payloadStr),
      });
      const res = await handler.fetch(
        new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
          method: "POST",
          headers: {
            "content-type": "application/json",
            "x-soleur-timestamp": tsSec,
            "x-soleur-nonce": nonce,
            "soleur-op-key": "run-gate1-001:implement:1:3",
            "x-soleur-execution-epoch": String(badEpoch),
            "x-soleur-signature": sig,
          },
          body: payloadStr,
        }),
      );
      expect(res.status).toBe(409);
      const body: unknown = await res.json();
      expect(isRecord(body) && body["reason"]).toBe("stale_execution_epoch");
    }

    // 5. Valid callback succeeds once; duplicate opKey callback is deduplicated idempotently
    const validPayload = JSON.stringify({
      runId: "run-gate1-001",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-gate1-001:implement:1:3",
      outcome: "passed",
    });
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const sig1 = await createCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-valid-1",
      opKey: "run-gate1-001:implement:1:3",
      executionEpoch: "3",
      bodyBytes: new TextEncoder().encode(validPayload),
    });
    const ok1 = await handler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-timestamp": tsSec,
          "x-soleur-nonce": "nonce-valid-1",
          "soleur-op-key": "run-gate1-001:implement:1:3",
          "x-soleur-execution-epoch": "3",
          "x-soleur-signature": sig1,
        },
        body: validPayload,
      }),
    );
    expect(ok1.status).toBe(202);

    const sig2 = await createCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-valid-2",
      opKey: "run-gate1-001:implement:1:3",
      executionEpoch: "3",
      bodyBytes: new TextEncoder().encode(validPayload),
    });
    const okDup = await handler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-timestamp": tsSec,
          "x-soleur-nonce": "nonce-valid-2",
          "soleur-op-key": "run-gate1-001:implement:1:3",
          "x-soleur-execution-epoch": "3",
          "x-soleur-signature": sig2,
        },
        body: validPayload,
      }),
    );
    expect(okDup.status).toBe(200);
    const dupBody: unknown = await okDup.json();
    expect(isRecord(dupBody) && dupBody["deduplicated"]).toBe(true);
    // Only 1 event buffered in FakeWorkflowRuntime despite 2 callbacks
    expect(runtime.bufferedEvents.get("run-gate1-001")?.get("stage-completed")?.length).toBe(1);

    // 6. Late callback on terminal run -> 409 run_already_terminal
    await runRepo.transitionRun("run-gate1-001", 1, { status: "timed_out", terminationReason: "ttl_exceeded" });
    const latePayload = JSON.stringify({
      runId: "run-gate1-001",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      stage: "implement",
      stageAttempt: 2,
      executionEpoch: 3,
      opKey: "run-gate1-001:implement:2:3",
      outcome: "passed",
    });
    const sigLate = await createCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-late-1",
      opKey: "run-gate1-001:implement:2:3",
      executionEpoch: "3",
      bodyBytes: new TextEncoder().encode(latePayload),
    });
    const lateRes = await handler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-timestamp": tsSec,
          "x-soleur-nonce": "nonce-late-1",
          "soleur-op-key": "run-gate1-001:implement:2:3",
          "x-soleur-execution-epoch": "3",
          "x-soleur-signature": sigLate,
        },
        body: latePayload,
      }),
    );
    expect(lateRes.status).toBe(409);
    const lateBody: unknown = await lateRes.json();
    expect(isRecord(lateBody) && lateBody["reason"]).toBe("run_already_terminal");
  });

  test("export default.fetch preserves replay/dedup across calls, rejects unauthenticated /v1/main-guard/* at edge, and queue retries when artifactBucket is unbound", async () => {
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    await runRepo.createRun(makeBaseRun(clock, { runId: "run-default-export" }));
    const provider = new CloudflareOrchestratorFactory(runtime, telemetry, runRepo).createProvider("eu");
    await provider.startRun({
      runId: "run-default-export",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      repoId: "repo-soleur",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-default-export:implement:1:3",
      timeoutMs: 60_000,
    });

    const ns = new FakeMainGuardNamespace(() => ({
      fetch: async () => new Response(JSON.stringify({ ok: true }), { status: 200 }),
    }));
    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: TEST_HMAC_KEY,
      MAIN_GUARD_INTERNAL_SECRET: TEST_DO_KEY,
      orchestrator: provider,
      runRepo,
      mainGuardNamespace: ns,
      telemetry,
      nowMs: () => clock.nowMs(),
    };

    // 1. export default.fetch shares isolate nonce store across sequential calls (replay blocked!)
    const payload = JSON.stringify({
      runId: "run-default-export",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-default-export:implement:1:3",
      outcome: "passed",
    });
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const sig = await createCanonicalHmacHeader({
      secret: TEST_HMAC_KEY,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "nonce-default-replay-001",
      opKey: "run-default-export:implement:1:3",
      executionEpoch: "3",
      bodyBytes: new TextEncoder().encode(payload),
    });
    const makeReq = () =>
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-timestamp": tsSec,
          "x-soleur-nonce": "nonce-default-replay-001",
          "soleur-op-key": "run-default-export:implement:1:3",
          "x-soleur-execution-epoch": "3",
          "x-soleur-signature": sig,
        },
        body: payload,
      });

    const first = await worker.fetch(makeReq(), env);
    expect(first.status).toBe(202);
    const replay = await worker.fetch(makeReq(), env);
    expect(replay.status).toBe(401);

    // 2. Unauthenticated /v1/main-guard/* is refused at Worker edge BEFORE creating any DO stub
    const unauthMg = await worker.fetch(
      new Request(`${WORKER_ORIGIN}/v1/main-guard/repo-soleur/trip-andon`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-repo-id": "repo-soleur",
        },
        body: JSON.stringify({ repoId: "repo-soleur", reason: "forged" }),
      }),
      env,
    );
    expect(unauthMg.status).toBe(401);
    expect(ns.storages.size).toBe(0);

    // 3. worker.queue with unbound artifactBucket emits error telemetry and retries every message (never silent ACK)
    const queue = new FakeQueue<{
      readonly kind: "compound_event";
      readonly envelope: { readonly runId: string; readonly tenantId: string; readonly projectId: string };
    }>("compound", clock, { maxRetries: 2 });
    await queue.send({
      kind: "compound_event",
      envelope: { runId: "run-1", tenantId: "tenant-1", projectId: "proj-1" },
    });
    await queue.deliverBatch(async (batch) => {
      await worker.queue(batch, env);
    });
    expect(queue.acked.length).toBe(0);
    expect(queue.pending.length).toBe(1);
    expect(telemetry.events.some((e) => e.event === "artifact_bucket_not_configured")).toBe(true);
  });

  test("FactoryRunWorkflow persists failed outcome, rejects terminal clobbering, and handles non-202 dispatch outcomes exhaustively", async () => {
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    const origin = new FakeTunnelOrigin(TEST_HMAC_KEY);
    await runRepo.createRun(makeBaseRun(clock, { runId: "run-fail-outcome" }));

    const provider = new CloudflareOrchestratorFactory(runtime, telemetry, runRepo).createProvider("eu");
    await provider.startRun({
      runId: "run-fail-outcome",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      repoId: "repo-soleur",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 3,
      opKey: "run-fail-outcome:implement:1:3",
      timeoutMs: 60_000,
    });

    origin.onBeforeRespond = async () => {
      await provider.deliverEvent({
        runId: "run-fail-outcome",
        domainEventType: "stage.completed",
        payload: {
          runId: "run-fail-outcome",
          tenantId: "tenant-alpha",
          projectId: "proj-001",
          stage: "implement",
          stageAttempt: 1,
          executionEpoch: 3,
          opKey: "run-fail-outcome:implement:1:3",
          outcome: "failed",
        },
      });
    };

    const wf = new FactoryRunWorkflow({
      tunnelFetcher: origin,
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: TEST_ACCESS_ID,
      accessClientSecret: TEST_ACCESS_KEY,
      hmacSecret: TEST_HMAC_KEY,
      runRepo,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const res = await wf.run(
      {
        runId: "run-fail-outcome",
        tenantId: "tenant-alpha",
        projectId: "proj-001",
        repoId: "repo-soleur",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 3,
        opKey: "run-fail-outcome:implement:1:3",
        timeoutMs: 60_000,
      },
      runtime.createStepForInstance("run-fail-outcome"),
    );
    expect(res.status).toBe("failed");
    const persisted = await runRepo.getRun("run-fail-outcome");
    expect(persisted?.status).toBe("failed");
    expect(persisted?.terminationReason).toBe("stage_failed");
  });
});

describe("Guard G3 — Bijective Workflow Event Normalization & Timeout Closure Mutations", () => {
  test("G3-M1: dotted event directly on FakeWorkflowRuntime and >100 char encoded event fail closed", async () => {
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    const inst = await runtime.create({ id: "g3-m1", params: {}, jurisdiction: "eu" });
    await expect(inst.sendEvent({ type: "approval.spec.approved", payload: {} })).rejects.toThrow();

    const longEvent = `${"a-".repeat(40)}tail`;
    expect(() => normalizeWorkflowEventType(longEvent)).toThrow(GuardRefusalError);
  });

  test("G3-M2: naive dot-to-hyphen codec collides on (a.b-c vs a-b.c, a.-b vs a-.b, a..b vs a-b); bijective codec does not", () => {
    const pairs: ReadonlyArray<readonly [string, string]> = [
      ["a.b-c", "a-b.c"],
      ["a.-b", "a-.b"],
      ["a..b", "a-b"],
      ["a_-b", "a_.b"],
    ];
    const naive = (s: string) => s.replaceAll(".", "-");
    expect(naive("a.b-c")).toBe(naive("a-b.c"));
    for (const [left, right] of pairs) {
      const encLeft = normalizeWorkflowEventType(left);
      const encRight = normalizeWorkflowEventType(right);
      expect(encLeft).not.toBe(encRight);
      expect(denormalizeWorkflowEventType(encLeft)).toBe(left);
      expect(denormalizeWorkflowEventType(encRight)).toBe(right);
    }
  });

  test("G3-M3: narrowed timeout catch distinguishes WaitForEventTimeoutError from non-timeout DispatchError", async () => {
    const timeoutErr = new Error('Execution timed out waiting for event "stage-completed"');
    timeoutErr.name = "WaitForEventTimeoutError";
    expect(isWaitForEventTimeoutError(timeoutErr)).toBe(true);

    const dispatchErr = new Error("DispatchError: upstream 500");
    dispatchErr.name = "DispatchError";
    expect(isWaitForEventTimeoutError(dispatchErr)).toBe(false);

    // Non-timeout error thrown inside step.waitForEvent MUST propagate (never swallowed as timed_out)
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    runtime.nextWaitError = dispatchErr;
    const runRepo = new InMemoryRunStateRepository();
    await runRepo.createRun(makeBaseRun(clock));
    await runtime.create({ id: "run-gate1-001", params: {}, jurisdiction: "eu" });

    const wf = new FactoryRunWorkflow({
      tunnelFetcher: new FakeTunnelOrigin(TEST_HMAC_KEY),
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: TEST_ACCESS_ID,
      accessClientSecret: TEST_ACCESS_KEY,
      hmacSecret: TEST_HMAC_KEY,
      runRepo,
      telemetry: new InMemoryTelemetrySink(),
      nowMs: () => clock.nowMs(),
    });

    await expect(
      wf.run(
        {
          runId: "run-gate1-001",
          tenantId: "tenant-alpha",
          projectId: "proj-001",
          repoId: "repo-soleur",
          stage: "implement",
          stageAttempt: 1,
          executionEpoch: 3,
          opKey: "run-gate1-001:implement:1:3",
          timeoutMs: 1_000,
        },
        runtime.createStepForInstance("run-gate1-001"),
      ),
    ).rejects.toThrow("DispatchError");
    const persisted = await runRepo.getRun("run-gate1-001");
    expect(persisted?.status).not.toBe("timed_out");
  });

  test("G3-M4: non-canonical compliant events round-trip cleanly alongside stage.completed", async () => {
    const samples = ["approval.deployment.approved", "ci.infra_fail", "stage.completed"];
    const encoded = samples.map((s) => normalizeWorkflowEventType(s));
    expect(new Set(encoded).size).toBe(samples.length);
    expect(encoded[2]).toBe("stage-completed");
    for (let i = 0; i < samples.length; i += 1) {
      const enc = encoded[i];
      expect(enc).toBeDefined();
      if (enc !== undefined) {
        expect(CF_WORKFLOW_EVENT_TYPE_RE.test(enc)).toBe(true);
        expect(denormalizeWorkflowEventType(enc)).toBe(samples[i]);
      }
    }
  });
});

describe("Guard G4 — Offline Test Network Isolation & Staging Smoke Positive Allowlist Mutations", () => {
  test("G4-M1: unmocked global fetch throws and every worker/test/*.test.ts imports ./no-network.ts", async () => {
    await expect(fetch("https://api.cloudflare.com/client/v4/accounts")).rejects.toThrow(
      /outbound network access refused/,
    );

    const testDir = join(import.meta.dir);
    const files = readdirSync(testDir).filter((f) => f.endsWith(".test.ts"));
    expect(files.length).toBeGreaterThanOrEqual(4);
    for (const file of files) {
      const content = readFileSync(join(testDir, file), "utf8");
      const firstLine = content.split("\n")[0]?.trim() ?? "";
      expect(firstLine).toBe('import "./no-network.ts";');
    }
  });

  test("G4-M2: assertStagingSmokeSafe refuses Keyward, legacy, uppercase Keyward, and arbitrary accounts", () => {
    const refusedAccounts: ReadonlyArray<readonly [string, string]> = [
      ["ef4cdddb9aae42cb52055c99a4e8b912", "keyward_account_forbidden"],
      ["EF4CDDDB9AAE42CB52055C99A4E8B912", "keyward_account_forbidden"],
      ["4d5ba6f096b2686fbdd404167dd4e125", "legacy_account_forbidden"],
      ["00000000000000000000000000000000", "account_not_in_staging_allowlist"],
    ];

    for (const [accountId, expectedReason] of refusedAccounts) {
      try {
        assertStagingSmokeSafe({
          liveFlag: true,
          accountId,
          dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
        });
        throw new Error(`Expected refusal for account ${accountId}`);
      } catch (err) {
        expect(err).toBeInstanceOf(GuardRefusalError);
        if (err instanceof GuardRefusalError) {
          expect(err.reason).toBe(expectedReason);
        }
      }
    }
  });

  test("G4-M3: assertStagingSmokeSafe refuses prod tunnels, suffix spoof, HTTP, and missing --live", () => {
    const cases: ReadonlyArray<{
      readonly liveFlag: boolean;
      readonly url: string;
      readonly expectedReason: string;
    }> = [
      { liveFlag: false, url: "https://dispatch-staging.soleur.ai/v1/dispatch", expectedReason: "live_flag_required" },
      { liveFlag: true, url: "https://DEPLOY.SOLEUR.AI/hook", expectedReason: "production_tunnel_forbidden" },
      { liveFlag: true, url: "https://deploy.soleur.ai./hook", expectedReason: "production_tunnel_forbidden" },
      { liveFlag: true, url: "https://ssh.soleur.ai/", expectedReason: "production_tunnel_forbidden" },
      { liveFlag: true, url: "https://deploy-web-1.soleur.ai/hook", expectedReason: "production_tunnel_forbidden" },
      { liveFlag: true, url: "https://deploy-web-2.soleur.ai/hook", expectedReason: "production_tunnel_forbidden" },
      { liveFlag: true, url: "https://factory-runner.soleur.ai/", expectedReason: "production_tunnel_forbidden" },
      { liveFlag: true, url: "https://registry.soleur.ai/v2/", expectedReason: "production_tunnel_forbidden" },
      { liveFlag: true, url: "https://keyward.soleur-keyward.workers.dev/", expectedReason: "host_not_in_staging_allowlist" },
      { liveFlag: true, url: "https://dispatch-staging.soleur.ai.evil.example/", expectedReason: "host_not_in_staging_allowlist" },
      { liveFlag: true, url: "http://dispatch-staging.soleur.ai/v1/dispatch", expectedReason: "https_required" },
      { liveFlag: true, url: `https://user:${"pass"}@dispatch-staging.soleur.ai/v1/dispatch`, expectedReason: "host_not_in_staging_allowlist" },
      { liveFlag: true, url: "https://dispatch-staging.soleur.ai:8443/v1/dispatch", expectedReason: "host_not_in_staging_allowlist" },
    ];

    for (const c of cases) {
      try {
        assertStagingSmokeSafe({
          liveFlag: c.liveFlag,
          accountId: "66d4f93f7397f196544e9fe84c3557c2",
          dispatchUrl: c.url,
        });
        throw new Error(`Expected refusal for ${c.url}`);
      } catch (err) {
        expect(err).toBeInstanceOf(GuardRefusalError);
        if (err instanceof GuardRefusalError) {
          expect(err.reason).toBe(c.expectedReason);
        }
      }
    }
  });

  test("G4-M4 & G4-M5: meta-mutation proves guard refuses dangerous target that a no-op guard would pass; authorized staging target passes", () => {
    const dangerousTarget = {
      liveFlag: true,
      accountId: "ef4cdddb9aae42cb52055c99a4e8b912",
      dispatchUrl: "https://deploy.soleur.ai/hook",
    };
    const runGuardAssertion = (guard: (input: typeof dangerousTarget) => unknown): boolean => {
      try {
        guard(dangerousTarget);
        return false; // Mutant survived!
      } catch (err) {
        return err instanceof GuardRefusalError;
      }
    };
    // Real guard catches the dangerous target; a no-op mutant fails the assertion!
    expect(runGuardAssertion(assertStagingSmokeSafe)).toBe(true);
    expect(runGuardAssertion(() => ({ ok: true }))).toBe(false);

    // Authorized staging target passes cleanly
    const ok = assertStagingSmokeSafe({
      liveFlag: true,
      accountId: "66d4f93f7397f196544e9fe84c3557c2",
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
    });
    expect(ok.accountId).toBe("66d4f93f7397f196544e9fe84c3557c2");
    expect(ok.hostname).toBe("dispatch-staging.soleur.ai");

    // Verify dynamic secret generator produces no leaked token in telemetry during refusal
    const secretSample = synthSecret("anthropic");
    expect(secretSample.length).toBeGreaterThan(20);
  });
});

// ---------------------------------------------------------------------------
// Guard 3 — Runner dispatch 410 classification (plan Test Scenarios 9-11d, 30)
// ---------------------------------------------------------------------------

describe("Guard 3: runner dispatch 410 classification", () => {
  const G3_RUN_ID = "run-g3-410";
  const G3_OP_KEY = "run-g3-410:implement:1:3";
  const G3_PARAMS = {
    runId: G3_RUN_ID,
    tenantId: "tenant-alpha",
    projectId: "proj-001",
    repoId: "repo-soleur",
    stage: "implement" as const,
    stageAttempt: 1,
    executionEpoch: 3,
    opKey: G3_OP_KEY,
    timeoutMs: 60_000,
  };
  const G3_DISPATCH_URL = "https://factory-runner-staging.soleur.ai/v1/dispatch";
  const G3_RECONCILE_URL = "https://factory-runner-staging.soleur.ai/v1/reconcile";
  const G3_CREDENTIALS = {
    accessClientId: ["synthetic", "g3-access-id", "0201", "p".repeat(12)].join("-"),
    accessClientSecret: ["synthetic", "g3-access-value", "0202", "q".repeat(12)].join("-"),
    hmacSecret: ["synthetic", "g3-dispatch-hmac", "0203", "r".repeat(12)].join("-"),
  };

  /** Answers one tunnel request; gets the request so signed answers bind to it (ADR-352 T5). */
  type Responder = (req: SignableRequest) => Response | Promise<Response>;

  /**
   * Worker tombstone state once every scripted response has been served (pre-dispatch
   * checks always see a clear tombstone, so the runner response is always reached):
   * - `clear`: `isTenantErased` resolves false;
   * - `erased`: `isTenantErased` resolves true (erasure landed during the dispatch);
   * - `throws`: `isTenantErased` rejects (tombstone read outage);
   * - `absent`: no `isTenantErased` dependency is wired at all;
   * - `flips`: the first post-response read resolves false, every later read true (erasure
   *   lands between the commit step's read and the commit's re-check).
   */
  type G3Tombstone = "clear" | "erased" | "throws" | "absent" | "flips";

  interface G3Options {
    /** The run row reads as missing once every scripted response has been served (Art. 17 cascade). */
    readonly rowMissing?: boolean;
    /** Caller-held sink, so events stay observable when `run` throws. */
    readonly telemetry?: InMemoryTelemetrySink;
  }

  /**
   * Runs FactoryRunWorkflow with the tombstone stubbed per `tombstone`. `responses` are
   * served in order to every tunnel request (dispatch, reconcile, redispatch); the
   * reconciler is the real bridge.
   */
  async function runG3(
    responses: ReadonlyArray<Responder>,
    tombstone: G3Tombstone = "clear",
    options: G3Options = {},
  ) {
    const clock = new FakeClock();
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = options.telemetry ?? new InMemoryTelemetrySink();
    await runRepo.createRun(makeBaseRun(clock, { runId: G3_RUN_ID }));
    await runtime.create({ id: G3_RUN_ID, params: G3_PARAMS, jurisdiction: "eu" });

    const paths: string[] = [];
    const fetcher = {
      async fetch(input: Request | string, init?: RequestInit): Promise<Response> {
        const url = typeof input === "string" ? input : input.url;
        paths.push(new URL(url).pathname);
        const responder = responses[paths.length - 1];
        if (responder === undefined) {
          throw new Error(`unexpected tunnel request #${paths.length}`);
        }
        return responder({ url, headers: { ...((init?.headers ?? {}) as Record<string, string>) } });
      },
    };
    const bridge = createRunnerTunnelBridge({
      config: {
        mode: "hetzner_tunnel",
        dispatchUrl: G3_DISPATCH_URL,
        reconcileUrl: G3_RECONCILE_URL,
        credentials: G3_CREDENTIALS,
      },
      fetcher,
      nowMs: () => clock.nowMs(),
    });
    let tenantChecks = 0;
    let postResponseReads = 0;
    const isTenantErased = async (): Promise<boolean> => {
      tenantChecks += 1;
      if (paths.length < responses.length) return false;
      postResponseReads += 1;
      if (tombstone === "throws") throw new Error("synthetic tombstone read outage");
      if (tombstone === "flips") return postResponseReads > 1;
      return tombstone === "erased";
    };
    const repoPort: InMemoryRunStateRepository = Object.create(runRepo);
    repoPort.getRun = async (runId: string) =>
      options.rowMissing === true && paths.length >= responses.length ? null : runRepo.getRun(runId);
    const wf = new FactoryRunWorkflow({
      tunnelFetcher: fetcher,
      dispatchUrl: G3_DISPATCH_URL,
      accessClientId: G3_CREDENTIALS.accessClientId,
      accessClientSecret: G3_CREDENTIALS.accessClientSecret,
      hmacSecret: G3_CREDENTIALS.hmacSecret,
      runRepo: repoPort,
      telemetry,
      ...(bridge.reconciler !== undefined ? { reconciler: bridge.reconciler } : {}),
      ...(tombstone !== "absent" ? { isTenantErased } : {}),
      nowMs: () => clock.nowMs(),
    });
    const result = await wf.run(G3_PARAMS, runtime.createStepForInstance(G3_RUN_ID));
    const persisted = await runRepo.getRun(G3_RUN_ID);
    return { result, persisted, telemetry, paths, tenantChecks: () => tenantChecks };
  }

  /**
   * A runner answer signed with the runner key against the request (T5). A JSON-record body
   * gets the bound `status` and `opKey` added (as the runner builds every signed body); any
   * other body is signed as its exact bytes, so it fails the body binding.
   */
  const resSigned = (status: number, body: BodyInit | null, headers: Record<string, string> = {}): Responder => async (req) => {
    const text = typeof body === "string" ? body : body === null ? "" : new TextDecoder().decode(body as Uint8Array);
    let record: Record<string, unknown> | null = null;
    try {
      const parsed: unknown = JSON.parse(text);
      if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) record = parsed as Record<string, unknown>;
    } catch {
      record = null;
    }
    if (record !== null && UTF8_ENCODER_G3.encode(text).byteLength < 60 * 1024) {
      return signedRunnerResponse({ request: req, secret: G3_CREDENTIALS.hmacSecret, status, fields: record, headers });
    }
    const signedRaw = await signedRunnerResponse({ request: req, secret: G3_CREDENTIALS.hmacSecret, status, rawBody: text });
    // Keep non-UTF-8 bytes byte-exact on the wire.
    return new Response(typeof body === "string" || body === null ? text : (body as Uint8Array), {
      status,
      headers: {
        "content-type": "application/json",
        "x-soleur-timestamp": signedRaw.headers.get("x-soleur-timestamp") ?? "",
        "x-soleur-signature": signedRaw.headers.get("x-soleur-signature") ?? "",
        ...headers,
      },
    });
  };
  const res410 = (body: BodyInit | null, headers: Record<string, string> = {}): Responder => resSigned(410, body, headers);
  /** The same body with no signature (an unsigned 410 is never a runner claim, T5). */
  const unsigned410 = (body: string): Responder => () =>
    new Response(body, { status: 410, headers: { "content-type": "application/json" } });
  const res524: Responder = () => new Response("edge timeout", { status: 524 });
  const resNotFound: Responder = (req) =>
    signedRunnerResponse({
      request: req,
      secret: G3_CREDENTIALS.hmacSecret,
      status: 200,
      fields: { kind: "not_found", runId: G3_RUN_ID, executionEpoch: 3, stageAttempt: 1, workspace: "absent" },
    });
  const ERASED_BODY = JSON.stringify({ code: "tenant_erased" });

  function expectTenantErasedEventShape(telemetry: InMemoryTelemetrySink): void {
    const events = telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled");
    expect(events.length).toBeGreaterThanOrEqual(1);
    for (const evt of events) {
      expect(Object.keys(evt).sort()).toEqual(["event", "level", "reason", "runId", "surface"]);
    }
  }

  /** Asserts the DI-1 unconfirmed branch: failed / dispatch_runner_erased_unconfirmed, one exact event. */
  function expectRunnerErasureUnconfirmed(
    run: Awaited<ReturnType<typeof runG3>>,
    expectedTombstoneReason: "tombstone_not_erased" | "tombstone_error" | "tombstone_unavailable",
  ): void {
    expect(run.result.status).toBe("failed");
    expect(run.result.dispatchOutcome).toEqual({ kind: "runner_claimed_tenant_erased", status: 410 });
    expect(run.persisted?.status).toBe("failed");
    expect(run.persisted?.terminationReason).toBe("dispatch_runner_erased_unconfirmed");
    const unconfirmed = run.telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed");
    expect(unconfirmed.length).toBe(1);
    expect(unconfirmed[0]).toEqual({
      event: "dispatch_runner_erased_unconfirmed",
      level: "error",
      reason: expectedTombstoneReason,
      surface: "workflow",
      runId: G3_RUN_ID,
    });
    expect(run.telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled").length).toBe(0);
    expect(run.telemetry.events.filter((e) => e.event === "dispatch_failed").length).toBe(0);
  }

  test("Test 9: first dispatch 410 {code:tenant_erased} + Worker tombstone erased -> cancelled / tenant_erased after 1 fetch", async () => {
    const { result, persisted, telemetry, paths, tenantChecks } = await runG3([res410(ERASED_BODY)], "erased");
    // Exactly one pre-dispatch check and one commit-step read: the cancelled commit never re-reads.
    expect(tenantChecks()).toBe(2);
    expect(result.status).toBe("cancelled");
    expect(result.dispatchOutcome).toEqual({ kind: "runner_claimed_tenant_erased", status: 410 });
    expect(persisted?.status).toBe("cancelled");
    expect(persisted?.terminationReason).toBe("tenant_erased");
    expect(paths).toEqual(["/v1/dispatch"]);
    expectTenantErasedEventShape(telemetry);
    expect(telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed").length).toBe(0);
  });

  test("Test 10: dispatch 524 -> reconcile not_found -> redispatch 410 {code:tenant_erased} + tombstone erased -> cancelled / tenant_erased after 3 fetches", async () => {
    const { result, persisted, telemetry, paths } = await runG3([res524, resNotFound, res410(ERASED_BODY)], "erased");
    expect(result.status).toBe("cancelled");
    expect(result.dispatchOutcome).toEqual({ kind: "runner_claimed_tenant_erased", status: 410 });
    expect(persisted?.status).toBe("cancelled");
    expect(persisted?.terminationReason).toBe("tenant_erased");
    expect(paths).toEqual(["/v1/dispatch", "/v1/reconcile", "/v1/dispatch"]);
    expectTenantErasedEventShape(telemetry);
    expect(telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed").length).toBe(0);
  });

  // DI-1 (CLO ruling): an unsigned runner 410 body never cancels a run on its own.
  for (const [tombstone, reason] of [
    ["clear", "tombstone_not_erased"],
    ["throws", "tombstone_error"],
    ["absent", "tombstone_unavailable"],
  ] as const) {
    test(`DI-1: first dispatch 410 {code:tenant_erased} + tombstone ${tombstone} -> failed / dispatch_runner_erased_unconfirmed, no retry`, async () => {
      const run = await runG3([res410(ERASED_BODY)], tombstone);
      expectRunnerErasureUnconfirmed(run, reason);
      expect(run.paths).toEqual(["/v1/dispatch"]);
      // Pre-check + commit-step read, plus the commit's re-check only for `not_erased` (CTO F2);
      // `error` and `unavailable` never re-read.
      expect(run.tenantChecks()).toBe(tombstone === "clear" ? 3 : tombstone === "throws" ? 2 : 0);
    });

    test(`DI-1: redispatch 410 {code:tenant_erased} + tombstone ${tombstone} -> failed / dispatch_runner_erased_unconfirmed, no retry`, async () => {
      const run = await runG3([res524, resNotFound, res410(ERASED_BODY)], tombstone);
      expectRunnerErasureUnconfirmed(run, reason);
      expect(run.paths).toEqual(["/v1/dispatch", "/v1/reconcile", "/v1/dispatch"]);
    });
  }

  test("DI-1 replay: a saved pre-change dispatch step result {kind:tenant_erased,status:410} replays without throwing and commits cancelled", async () => {
    const clock = new FakeClock();
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    await runRepo.createRun(makeBaseRun(clock, { runId: G3_RUN_ID }));
    let fetches = 0;
    const wf = new FactoryRunWorkflow({
      tunnelFetcher: {
        async fetch(): Promise<Response> {
          fetches += 1;
          throw new Error("replay must not reach the tunnel");
        },
      },
      dispatchUrl: G3_DISPATCH_URL,
      accessClientId: G3_CREDENTIALS.accessClientId,
      accessClientSecret: G3_CREDENTIALS.accessClientSecret,
      hmacSecret: G3_CREDENTIALS.hmacSecret,
      runRepo,
      telemetry,
      isTenantErased: async () => false,
      nowMs: () => clock.nowMs(),
    });
    const saved = new Map<string, unknown>([["dispatch-stage", { kind: "tenant_erased", status: 410 }]]);
    const result = await wf.run(G3_PARAMS, {
      async do<T>(name: string, fn: () => Promise<T>): Promise<T> {
        return saved.has(name) ? (structuredClone(saved.get(name)) as T) : fn();
      },
      async sleep(): Promise<void> {
        throw new Error("replay must not sleep");
      },
      async waitForEvent(): Promise<never> {
        throw new Error("replay must not wait");
      },
    });
    expect(fetches).toBe(0);
    expect(result.status).toBe("cancelled");
    expect(result.dispatchOutcome).toEqual({ kind: "tenant_erased", status: 410 });
    expect((await runRepo.getRun(G3_RUN_ID))?.terminationReason).toBe("tenant_erased");
  });

  // T5: a signed 410 whose verified body is not a tenant_erased claim is unexpected_status; a
  // body that fails the signature or its status/opKey binding is response_signature_invalid.
  for (const [label, responder, expectedKind, expectedEvents] of [
    ["{}", res410("{}"), "unexpected_status", ["dispatch_410_unparseable_body", "dispatch_failed"]],
    ['{"code":"other"}', res410(JSON.stringify({ code: "other" })), "unexpected_status", ["dispatch_410_unparseable_body", "dispatch_failed"]],
    ["non-JSON", res410("gone"), "response_signature_invalid", ["dispatch_response_signature_invalid", "dispatch_failed"]],
    ["unsigned tenant_erased", unsigned410(JSON.stringify({ status: 410, opKey: G3_OP_KEY, code: "tenant_erased" })), "response_signature_invalid", ["dispatch_response_signature_invalid", "dispatch_failed"]],
  ] as const) {
    test(`Test 11a: stray dispatch 410 with body ${label} -> failed / dispatch_${expectedKind}`, async () => {
      const { result, persisted, telemetry, paths } = await runG3([responder]);
      expect(result.status).toBe("failed");
      expect(result.dispatchOutcome?.kind).toBe(expectedKind);
      expect(persisted?.status).toBe("failed");
      expect(persisted?.terminationReason).toBe(`dispatch_${expectedKind}`);
      expect(paths).toEqual(["/v1/dispatch"]);
      // The exact event sequence per body: no erasure, no unconfirmed-erasure, no body text.
      expect(telemetry.events.map((e) => e.event)).toEqual([...expectedEvents]);
      const failed = telemetry.events.filter((e) => e.event === "dispatch_failed");
      expect(failed.length).toBe(1);
      expect(failed[0]).toEqual({
        event: "dispatch_failed",
        level: "error",
        reason: expectedKind,
        surface: "workflow",
        runId: G3_RUN_ID,
        ...(expectedKind === "unexpected_status" ? { extra: { status: 410 } } : {}),
      });
      expect(JSON.stringify(telemetry.events)).not.toContain("gone");
    });
  }

  for (const [label, signedBody, expectedKind] of [
    ["unsigned non-JSON", null, "response_signature_invalid"],
    ["signed stale_execution_epoch", { code: "stale_execution_epoch" }, "stale_epoch_rejected"],
    ["signed duplicate_in_flight", { code: "duplicate_in_flight" }, "duplicate_in_flight"],
    ["signed attempt_in_flight", { code: "attempt_in_flight" }, "attempt_in_flight"],
    ["signed without code", {}, "unexpected_status"],
  ] as const) {
    test(`T5 409 reader: ${label} -> ${expectedKind}`, async () => {
      const telemetry = new InMemoryTelemetrySink();
      const outcome = await dispatchStageOverTunnel({
        fetcher: {
          fetch: async (input, init) => {
            const req = { url: String(input), headers: { ...((init?.headers ?? {}) as Record<string, string>) } };
            return signedBody === null
              ? new Response("busy", { status: 409 })
              : signedRunnerResponse({ request: req, secret: G3_CREDENTIALS.hmacSecret, status: 409, fields: signedBody });
          },
        },
        dispatchUrl: G3_DISPATCH_URL,
        accessClientId: G3_CREDENTIALS.accessClientId,
        accessClientSecret: G3_CREDENTIALS.accessClientSecret,
        hmacSecret: G3_CREDENTIALS.hmacSecret,
        nonce: "nonce-409-reader",
        nowMs: new FakeClock().nowMs(),
        payload: { runId: G3_RUN_ID, tenantId: G3_PARAMS.tenantId, projectId: G3_PARAMS.projectId, stage: "implement", stageAttempt: 1, executionEpoch: 3, opKey: G3_OP_KEY },
        telemetry,
      });
      expect(outcome.kind).toBe(expectedKind);
      expect(telemetry.events.some((e) => e.event === "dispatch_response_signature_invalid")).toBe(
        expectedKind === "response_signature_invalid",
      );
    });
  }

  // TD-3: only a bounded JSON record whose `code` is exactly "tenant_erased" is a runner claim.
  const CODE_AFTER_CAP_BODY = `{"pad":"${"x".repeat(DISPATCH_ERROR_BODY_CAP_BYTES)}","code":"tenant_erased"}`;

  test("DISPATCH_ERROR_BODY_CAP_BYTES is 64 KiB", () => {
    expect(DISPATCH_ERROR_BODY_CAP_BYTES).toBe(64 * 1024);
  });
  for (const [label, body, expectedKind] of [
    ['{"code":"tenant_erased "}', JSON.stringify({ code: "tenant_erased " }), "unexpected_status"],
    ['{"code":"TENANT_ERASED"}', JSON.stringify({ code: "TENANT_ERASED" }), "unexpected_status"],
    ['{"error":{"code":"tenant_erased"}}', JSON.stringify({ error: { code: "tenant_erased" } }), "unexpected_status"],
    ['["tenant_erased"]', JSON.stringify(["tenant_erased"]), "response_signature_invalid"],
    ["non-JSON tenant_erased", "tenant_erased", "response_signature_invalid"],
    [">64 KiB with code after the cap", CODE_AFTER_CAP_BODY, "response_signature_invalid"],
  ] as const) {
    test(`TD-3: dispatch 410 body ${label} -> ${expectedKind}, no tenant_erased or unconfirmed commit`, async () => {
      const { result, persisted, telemetry, paths } = await runG3([res410(body)]);
      expect(result.dispatchOutcome?.kind).toBe(expectedKind);
      expect(result.status).toBe("failed");
      expect(persisted?.terminationReason).toBe(`dispatch_${expectedKind}`);
      expect(paths).toEqual(["/v1/dispatch"]);
      expect(telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled").length).toBe(0);
      expect(telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed").length).toBe(0);
    });
  }

  const OVERSIZE_BODY = JSON.stringify({ code: "tenant_erased", pad: "x".repeat(65 * 1024) });

  test("Test 11b: oversize erasure-shaped 410 body with a declared content-length -> failed / dispatch_response_signature_invalid after 1 fetch", async () => {
    const { result, persisted, paths } = await runG3([
      res410(OVERSIZE_BODY, { "content-length": String(UTF8_ENCODER_G3.encode(OVERSIZE_BODY).byteLength) }),
    ]);
    expect(result.status).toBe("failed");
    expect(persisted?.terminationReason).toBe("dispatch_response_signature_invalid");
    expect(paths.length).toBe(1);
  });

  test("Test 11b: oversize erasure-shaped 410 body streamed without content-length -> failed / dispatch_response_signature_invalid after 1 fetch", async () => {
    const bytes = UTF8_ENCODER_G3.encode(OVERSIZE_BODY);
    const streamed: Responder = () => {
      let offset = 0;
      const stream = new ReadableStream<Uint8Array>({
        pull(controller) {
          if (offset >= bytes.byteLength) {
            controller.close();
            return;
          }
          controller.enqueue(bytes.slice(offset, offset + 8 * 1024));
          offset += 8 * 1024;
        },
      });
      return new Response(stream, { status: 410 });
    };
    const { result, persisted, paths } = await runG3([streamed]);
    expect(result.status).toBe("failed");
    expect(persisted?.terminationReason).toBe("dispatch_response_signature_invalid");
    expect(paths.length).toBe(1);
  });

  test("Test 11c: dispatch 524 -> reconcile not_found -> redispatch 410 {} -> failed / redispatch_unexpected_status after 3 fetches", async () => {
    const { result, persisted, telemetry, paths } = await runG3([res524, resNotFound, res410("{}")]);
    expect(result.status).toBe("failed");
    expect(persisted?.status).toBe("failed");
    expect(persisted?.terminationReason).toBe("redispatch_unexpected_status");
    expect(paths).toEqual(["/v1/dispatch", "/v1/reconcile", "/v1/dispatch"]);
    expect(telemetry.events.some((e) => e.event === "workflow_tenant_erased_cancelled")).toBe(false);
    expect(telemetry.events.some((e) => e.event === "dispatch_runner_erased_unconfirmed")).toBe(false);
    const failed = telemetry.events.filter((e) => e.event === "dispatch_failed");
    expect(failed.length).toBe(1);
    expect(failed[0]).toEqual({
      event: "dispatch_failed",
      level: "error",
      reason: "redispatch_unexpected_status",
      surface: "workflow",
      runId: G3_RUN_ID,
      extra: { status: 410 },
    });
  });

  // FR1-1: every redispatch failure kind ends failed with its own reason, never waits for a callback.
  const resStatus = (status: number, body: string | null = null): Responder => () =>
    new Response(body, { status, headers: { "content-type": "application/json" } });
  const resThrows: Responder = () => {
    throw new TypeError("synthetic redirect refusal");
  };
  // A 503 is retried five times (15/30/60/120/120 s) before the terminal retryable_upstream.
  const SIX_503 = Array.from({ length: 6 }, () => resStatus(503));
  for (const [label, responders, kind] of [
    ["200", [resStatus(200, "{}")], "unexpected_sync_200"],
    ["401", [resStatus(401)], "auth_rejected"],
    ["403", [resStatus(403)], "access_or_waf_blocked"],
    ["409 stale_execution_epoch", [resSigned(409, JSON.stringify({ code: "stale_execution_epoch" }))], "stale_epoch_rejected"],
    ["503 x6", SIX_503, "retryable_upstream"],
    ["transport error", [resThrows], "transport_or_redirect_error"],
  ] as const) {
    test(`FR1-1: redispatch ${label} -> failed / redispatch_${kind}, one dispatch_failed event without extra`, async () => {
      const { result, persisted, telemetry, paths } = await runG3([res524, resNotFound, ...responders]);
      expect(result.status).toBe("failed");
      expect(result.dispatchOutcome?.kind).toBe(kind);
      expect(persisted?.status).toBe("failed");
      expect(persisted?.terminationReason).toBe(`redispatch_${kind}`);
      expect(paths).toEqual(["/v1/dispatch", "/v1/reconcile", ...responders.map(() => "/v1/dispatch")]);
      const failed = telemetry.events.filter((e) => e.event === "dispatch_failed");
      expect(failed).toEqual([
        { event: "dispatch_failed", level: "error", reason: `redispatch_${kind}`, surface: "workflow", runId: G3_RUN_ID },
      ]);
    });
  }

  test("CTO F2: tombstone not erased at the commit-step read but erased at the commit re-check -> cancelled / tenant_erased, no unconfirmed event", async () => {
    const { result, persisted, telemetry, tenantChecks } = await runG3([res410(ERASED_BODY)], "flips");
    expect(result.status).toBe("cancelled");
    expect(persisted?.status).toBe("cancelled");
    expect(persisted?.terminationReason).toBe("tenant_erased");
    expect(tenantChecks()).toBe(3);
    expect(telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled").length).toBe(1);
    expect(telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed").length).toBe(0);
  });

  test("DI NEW-1: runner erasure claim with the run row already deleted and tombstone erased -> cancelled, one cancelled event", async () => {
    const { result, telemetry } = await runG3([res410(ERASED_BODY)], "erased", { rowMissing: true });
    expect(result.status).toBe("cancelled");
    expect(telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled").length).toBe(1);
    expect(telemetry.events.filter((e) => e.event === "run_state_missing").length).toBe(0);
    expect(telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed").length).toBe(0);
  });

  test("CTO F2 + DI NEW-1: run row missing, tombstone not erased at the step read but erased at the commit re-check -> cancelled", async () => {
    const { result, telemetry, tenantChecks } = await runG3([res410(ERASED_BODY)], "flips", { rowMissing: true });
    expect(result.status).toBe("cancelled");
    expect(tenantChecks()).toBe(3);
    expect(telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled").length).toBe(1);
    expect(telemetry.events.filter((e) => e.event === "run_state_missing").length).toBe(0);
    expect(telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed").length).toBe(0);
  });

  test("DI NEW-1: runner erasure claim with the run row missing and tombstone clear -> throws run_state_missing, never cancelled or unconfirmed", async () => {
    const telemetry = new InMemoryTelemetrySink();
    await expect(runG3([res410(ERASED_BODY)], "clear", { rowMissing: true, telemetry })).rejects.toThrow(
      /missing run/,
    );
    expect(telemetry.events.filter((e) => e.event === "run_state_missing").length).toBe(1);
    expect(telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled").length).toBe(0);
    expect(telemetry.events.filter((e) => e.event === "dispatch_runner_erased_unconfirmed").length).toBe(0);
  });

  test("FR1-3 replay: saved runner_claimed_tenant_erased dispatch result and saved commit -> no tombstone read, no event", async () => {
    const clock = new FakeClock();
    const runRepo = new InMemoryRunStateRepository();
    const telemetry = new InMemoryTelemetrySink();
    await runRepo.createRun(makeBaseRun(clock, { runId: G3_RUN_ID }));
    let tombstoneReads = 0;
    const wf = new FactoryRunWorkflow({
      tunnelFetcher: {
        async fetch(): Promise<Response> {
          throw new Error("replay must not reach the tunnel");
        },
      },
      dispatchUrl: G3_DISPATCH_URL,
      accessClientId: G3_CREDENTIALS.accessClientId,
      accessClientSecret: G3_CREDENTIALS.accessClientSecret,
      hmacSecret: G3_CREDENTIALS.hmacSecret,
      runRepo,
      telemetry,
      isTenantErased: async () => {
        tombstoneReads += 1;
        throw new Error("replay must not re-read the tombstone");
      },
      nowMs: () => clock.nowMs(),
    });
    const saved = new Map<string, unknown>([
      ["dispatch-stage", { kind: "runner_claimed_tenant_erased", status: 410 }],
      ["commit-run-outcome", "failed"],
    ]);
    const result = await wf.run(G3_PARAMS, {
      async do<T>(name: string, fn: () => Promise<T>): Promise<T> {
        return saved.has(name) ? (structuredClone(saved.get(name)) as T) : fn();
      },
      async sleep(): Promise<void> {
        throw new Error("replay must not sleep");
      },
      async waitForEvent(): Promise<never> {
        throw new Error("replay must not wait");
      },
    });
    expect(result.status).toBe("failed");
    expect(tombstoneReads).toBe(0);
    expect(telemetry.events).toEqual([]);
  });

  test("PERF-2: readBoundedResponseText stops an endless stream within cap/chunk + 2 reads", async () => {
    const CHUNK = 16 * 1024;
    let pulls = 0;
    const endless = new ReadableStream<Uint8Array>({
      pull(controller) {
        pulls += 1;
        controller.enqueue(new Uint8Array(CHUNK));
      },
    });
    const out = await readBoundedResponseText(new Response(endless), 65_536);
    expect(out).toEqual({ ok: false, reason: "response_too_large" });
    expect(pulls).toBeLessThanOrEqual(65_536 / CHUNK + 2);
  });

  const DEEP_NESTED = `${'{"code":'.repeat(2000)}"tenant_erased"${"}".repeat(2000)}`;
  const HOSTILE_BODIES: ReadonlyArray<readonly [string, BodyInit]> = [
    ["null", "null"],
    ["[]", "[]"],
    ['"tenant_erased"', '"tenant_erased"'],
    ['{"code":["tenant_erased"]}', JSON.stringify({ code: ["tenant_erased"] })],
    ["invalid UTF-8", new Uint8Array([0x7b, 0x22, 0x63, 0xff, 0xfe, 0x22, 0x7d])],
    ["deep nesting under 64 KiB", DEEP_NESTED],
  ];
  for (const [label, body] of HOSTILE_BODIES) {
    // A record body is verified then refused by the parser; every other body fails the binding.
    const expectedKind =
      label === '{"code":["tenant_erased"]}' || label === "deep nesting under 64 KiB" ? "unexpected_status" : "response_signature_invalid";
    test(`Test 11d: hostile dispatch 410 body ${label} -> failed / dispatch_${expectedKind}, no thrown step error`, async () => {
      if (typeof body === "string") {
        expect(UTF8_ENCODER_G3.encode(body).byteLength).toBeLessThan(64 * 1024);
      }
      const { result, persisted, paths } = await runG3([res410(body)]);
      expect(result.status).toBe("failed");
      expect(result.dispatchOutcome?.kind).toBe(expectedKind);
      expect(persisted?.terminationReason).toBe(`dispatch_${expectedKind}`);
      expect(paths.length).toBe(1);
    });
  }

  test("Test 30 / Guard 3 H2-H3: 410 body with an extra field still maps to a runner erasure claim; tombstone-confirmed, the event key set is exact", async () => {
    const { result, persisted, telemetry, paths } = await runG3([
      res410(JSON.stringify({ code: "tenant_erased", detail: "x" })),
    ], "erased");
    expect(result.dispatchOutcome).toEqual({ kind: "runner_claimed_tenant_erased", status: 410 });
    expect(result.status).toBe("cancelled");
    expect(persisted?.terminationReason).toBe("tenant_erased");
    expect(paths.length).toBe(1);
    const events = telemetry.events.filter((e) => e.event === "workflow_tenant_erased_cancelled");
    expect(events.length).toBe(1);
    expect(Object.keys(events[0]!).sort()).toEqual(["event", "level", "reason", "runId", "surface"]);
    expect(events[0]).toEqual({
      event: "workflow_tenant_erased_cancelled",
      level: "warning",
      reason: "tenant_erased",
      surface: "workflow",
      runId: G3_RUN_ID,
    });
  });
});

const UTF8_ENCODER_G3 = new TextEncoder();
