import "./no-network.ts";
/**
 * Gate 2 Production Hardening Tests:
 * 1. Durable cross-isolate nonce & callback-dedup inbox (`DoStorageCallbackInbox` + `CallbackInboxDO`)
 * 2. External `reconcile-by-opKey` probe on 504/524 in `FactoryRunWorkflow`
 * 3. Production GitHub App HTTP client (`GitHubAppMergeQueueClient`)
 * 4. Empirical G4 run-profile telemetry calibration (`calibrateRunProfileFromTelemetry`)
 */

import { describe, expect, test } from "bun:test";
import {
  CallbackInboxDO,
  CloudflareDurableCallbackInboxClient,
  DoStorageCallbackInbox,
  type CallbackInboxDONamespace,
} from "../src/cf-adapters.ts";
import { GuardRefusalError, UTF8_ENCODER } from "../src/contracts.ts";
import { GitHubAppMergeQueueClient } from "../src/github-merge-queue-client.ts";
import { createWorkerFetchHandler } from "../src/index.ts";
import {
  WORST_CASE_3_RETRY_RUN_PROFILE,
  calibrateRunProfileFromTelemetry,
  type StageTelemetrySample,
} from "../src/metered-cogs.ts";
import {
  CloudflareOrchestratorAdapter,
  FactoryRunWorkflow,
  createCanonicalHmacHeader,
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
    const tunnelFetcher: TunnelFetcher = {
      async fetch() {
        dispatchCalls += 1;
        if (dispatchCalls === 1) {
          return new Response("gateway timeout", { status: 524 });
        }
        return new Response(JSON.stringify({ accepted: true }), { status: secondDispatchStatus });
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
    expect(getDispatchCalls()).toBe(1);
  });

  test("not_found performs bounded single re-dispatch; probe_error fails closed", async () => {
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
  });
});

describe("Gate 2 Hardening #3: GitHubAppMergeQueueClient (GitHub App Auth, Zero PAT)", () => {
  test("rejects PAT tokens and HTTP base URLs fail-closed", async () => {
    const validAppToken = synthSecret("github_ghs");
    const forbiddenPat = ["ghp", "SyntheticForbiddenPat1234567890"].join("_");
    expect(
      () =>
        new GitHubAppMergeQueueClient({
          owner: "jikig-ai",
          repo: "soleur",
          apiBaseUrl: "http://api.github.com",
          tokenProvider: { getInstallationToken: async () => validAppToken },
          fetcher: { fetch: async () => new Response("{}") },
        }),
    ).toThrow(GuardRefusalError);

    const patClient = new GitHubAppMergeQueueClient({
      owner: "jikig-ai",
      repo: "soleur",
      tokenProvider: { getInstallationToken: async () => forbiddenPat },
      fetcher: { fetch: async () => new Response("[]") },
    });
    await expect(patClient.getBranchRules("soleur", "main")).rejects.toThrow(GuardRefusalError);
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
                { name: "ci-tests", status: "completed", conclusion: "success" },
                { name: "advisory-lint", status: "completed", conclusion: "failure" },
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
    queueEnvelopeBytes: 3072,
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

  test("rejects empty sample set or negative metrics", () => {
    expect(() => calibrateRunProfileFromTelemetry([])).toThrow(RangeError);
    expect(() => calibrateRunProfileFromTelemetry([sample({ workflowSteps: -1 })])).toThrow(RangeError);
  });
});
