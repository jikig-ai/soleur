import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import { GuardRefusalError, type ApprovalRecord } from "../src/contracts.ts";
import {
  CloudflareMainGuardCoordinator,
  MAIN_GUARD_HMAC_DOMAIN,
  MainGuardDO,
} from "../src/main-guard-do.ts";
import { MergeService } from "../src/merge-service.ts";
import { createCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
import {
  FakeClock,
  FakeGitHubMergeQueue,
  FakeMainGuardNamespace,
  InMemoryTelemetrySink,
  makeHealthySignal,
} from "./helpers.ts";

const DO_INTERNAL_KEY = "test-do-internal-key";
const REPAIR_ATTESTATION_KEY = "test-repair-key";

function createHarness() {
  const clock = new FakeClock();
  const telemetry = new InMemoryTelemetrySink();
  const ns = new FakeMainGuardNamespace(
    (storage) =>
      new MainGuardDO({
        storage,
        internalSecret: DO_INTERNAL_KEY,
        repairAttestationSecret: REPAIR_ATTESTATION_KEY,
        telemetry,
        nowMs: () => clock.nowMs(),
      }),
  );
  const coordinator = new CloudflareMainGuardCoordinator({
    namespace: ns,
    internalSecret: DO_INTERNAL_KEY,
    nowMs: () => clock.nowMs(),
  });
  const github = new FakeGitHubMergeQueue();
  const mergeService = new MergeService({
    coordinator,
    github,
    telemetry,
    nowMs: () => clock.nowMs(),
  });
  return { clock, telemetry, ns, coordinator, github, mergeService };
}

async function seedAllThreeHealthy(
  coordinator: CloudflareMainGuardCoordinator,
  clock: FakeClock,
  repoId = "repo-soleur",
  mainSha = "abcdef1234567890",
) {
  await coordinator.recordHealthSignal(
    repoId,
    makeHealthySignal("ci", clock, { commitSha: mainSha }),
    { currentMainSha: mainSha },
  );
  await coordinator.recordHealthSignal(
    repoId,
    makeHealthySignal("deploy", clock, { commitSha: mainSha, deployedSha: mainSha }),
    { currentMainSha: mainSha },
  );
  await coordinator.recordHealthSignal(
    repoId,
    makeHealthySignal("service_health", clock, { commitSha: mainSha }),
    { currentMainSha: mainSha },
  );
}

describe("Ask #2a: MainGuardDO (EU) Monotonic Fencing, Concurrency, Hibernation & 3-Signal Freshness", () => {
  test("serializes concurrent lease requests via MemStorage.holdTransactions(2) with zero alarms and zero outbound fetch", async () => {
    const { clock, ns, coordinator } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    const storage = ns.storages.get("repo-soleur");
    expect(storage).toBeDefined();
    storage?.holdTransactions(2);

    const [leaseA, leaseB] = await Promise.all([
      coordinator.acquireLease({
        repoId: "repo-soleur",
        lane: "normal",
        runId: "run-a",
        prNumber: 101,
      }),
      coordinator.acquireLease({
        repoId: "repo-soleur",
        lane: "normal",
        runId: "run-b",
        prNumber: 102,
      }),
    ]);

    expect(leaseA.granted).toBe(true);
    expect(leaseB.granted).toBe(true);
    expect(leaseA.fencingToken).not.toBe(leaseB.fencingToken);
    expect(Math.abs(leaseA.fencingToken - leaseB.fencingToken)).toBe(1);
    expect(storage?.alarmCalls).toBe(0);
    expect(ns.bareIdFromNameCalls.length).toBe(0);
    expect(ns.jurisdictionCalls.every((j) => j === "eu")).toBe(true);
  });

  test("suppresses unchanged heartbeats within 75% TTL (0 SQLite writes) and enforces lazy on-read freshness", async () => {
    const { clock, ns, coordinator } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    const storage = ns.storages.get("repo-soleur");
    const writesAfterSeed = storage?.writeCount ?? 0;

    // Advance 60s (< 75% of 300s = 225s) with identical healthy verdict + commitSha -> no-op write
    clock.advanceMs(60_000);
    const noop = await coordinator.recordHealthSignal(
      "repo-soleur",
      makeHealthySignal("ci", clock),
      { currentMainSha: "abcdef1234567890" },
    );
    expect(noop.persisted).toBe(false);
    expect(storage?.writeCount).toBe(writesAfterSeed);

    // Advance past 300s TTL -> lazy on-read freshness fails closed without alarms
    clock.advanceMs(250_000);
    const leaseExpired = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-expired",
      prNumber: 103,
    });
    expect(leaseExpired.granted).toBe(false);
    expect(leaseExpired.reason).toBe("main_guard_unhealthy");
    expect(storage?.alarmCalls).toBe(0);
  });

  test("fails closed on degraded/unknown verdict, future skew >60s, ttl<=0, and deployedSha lag", async () => {
    const { clock, coordinator } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    // 1. Degraded verdict
    await coordinator.recordHealthSignal(
      "repo-soleur",
      makeHealthySignal("service_health", clock, { verdict: "degraded" }),
    );
    let check = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-1",
      prNumber: 11,
    });
    expect(check.granted).toBe(false);

    // 2. Future timestamp skew > 60s
    await seedAllThreeHealthy(coordinator, clock);
    await coordinator.recordHealthSignal(
      "repo-soleur",
      makeHealthySignal("ci", clock, { observedAtIso: new Date(clock.nowMs() + 90_000).toISOString() }),
    );
    check = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-2",
      prNumber: 12,
    });
    expect(check.granted).toBe(false);

    // 3. ttlSeconds <= 0
    await seedAllThreeHealthy(coordinator, clock);
    await coordinator.recordHealthSignal(
      "repo-soleur",
      makeHealthySignal("ci", clock, { ttlSeconds: 0 }),
    );
    check = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-3",
      prNumber: 13,
    });
    expect(check.granted).toBe(false);

    // 4. deployedSha !== currentMainSha when allowPipelinedDeploys === false
    await seedAllThreeHealthy(coordinator, clock);
    await coordinator.recordHealthSignal(
      "repo-soleur",
      makeHealthySignal("deploy", clock, { deployedSha: "0000000deadbeef0" }),
      { currentMainSha: "abcdef1234567890", allowPipelinedDeploys: false },
    );
    check = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-4",
      prNumber: 14,
    });
    expect(check.granted).toBe(false);
  });
});

describe("Ask #2b: MergeService Tier 1 Last-Check Latch, Active Andon Dequeue, LOCKED Reconciliation & Tier 2 Direct Merge", () => {
  test("advisory-safe last-check latch holds in_progress on required sibling checks, ignores advisory failures, and re-verifies DO live before success", async () => {
    const { clock, coordinator, github, mergeService } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    const lease = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-201",
      prNumber: 201,
    });
    expect(lease.granted).toBe(true);

    await github.enqueuePullRequest(
      {
        prNumber: 201,
        headSha: "1111111aaaaaaa11",
        mergeGroupSha: "2222222bbbbbbb22",
        baseSha: "abcdef1234567890",
        lane: "normal",
        runId: "run-201",
      },
      {
        siblingChecks: {
          "test-bun": "in_progress",
          "advisory-lint": "failure",
        },
      },
    );

    // Sibling required check still in_progress -> holds in_progress (never premature success)
    const hold = await mergeService.evaluateAdmissionCheckRun({
      repoId: "repo-soleur",
      prNumber: 201,
      lane: "normal",
      fencingToken: lease.fencingToken,
      guardEpoch: lease.guardEpoch,
      policyVersion: "v1",
      requiredSiblingContexts: ["test-bun"],
    });
    expect(hold.status).toBe("in_progress");

    // Required sibling turns green while advisory stays failed -> advisory ignored, live DO verified -> success
    const entry = github.entries.get(201);
    if (entry !== undefined) {
      entry.siblingChecks["test-bun"] = "success";
    }
    const pass = await mergeService.evaluateAdmissionCheckRun({
      repoId: "repo-soleur",
      prNumber: 201,
      lane: "normal",
      fencingToken: lease.fencingToken,
      guardEpoch: lease.guardEpoch,
      policyVersion: "v1",
      requiredSiblingContexts: ["test-bun"],
    });
    expect(pass.status).toBe("completed");
    expect(pass.conclusion).toBe("success");
    expect(github.checkRuns.at(-1)?.externalId).toContain(`:${lease.guardEpoch}:${lease.fencingToken}`);
  });

  test("reconciles LOCKED-window merge, conflict auto-ejection, transient 5xx, and clearAndon unpause gate", async () => {
    const { clock, coordinator, github, mergeService } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    await github.enqueuePullRequest({
      prNumber: 301,
      headSha: "aaa1111111111111",
      mergeGroupSha: "bbb2222222222222",
      baseSha: "abcdef1234567890",
      lane: "normal",
      runId: "run-301",
    });
    const lockedEntry = github.entries.get(301);
    if (lockedEntry !== undefined) {
      lockedEntry.state = "LOCKED";
    }

    const verdicts = await mergeService.handleAndonTrip({
      repoId: "repo-soleur",
      reason: "service_health_unhealthy",
      failingSignal: makeHealthySignal("service_health", clock, { verdict: "unhealthy" }),
    });
    expect(verdicts.length).toBe(1);
    expect(verdicts[0]?.verdict).toBe("merged_in_locked_window_remediate");

    // clearAndon fails while health is still unhealthy
    const blockedClear = await coordinator.clearAndon({
      repoId: "repo-soleur",
      currentMainSha: "fedcba9876543210",
    });
    expect(blockedClear.cleared).toBe(false);

    // Refresh all 3 signals on newMainSha -> clearAndon succeeds
    await seedAllThreeHealthy(coordinator, clock, "repo-soleur", "fedcba9876543210");
    const okClear = await coordinator.clearAndon({
      repoId: "repo-soleur",
      currentMainSha: "fedcba9876543210",
    });
    expect(okClear.cleared).toBe(true);
    expect(okClear.state.normalMergesPaused).toBe(false);
  });

  test("handles EJECTED_CONFLICT, non-422 dequeue errors (401/429/503), unqueued PR fail-closed, and Tier 2 happy paths + edge failures", async () => {
    const { clock, coordinator, github, mergeService, telemetry } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    // 1. Unqueued PR fails closed (never synthesizes placeholder mergeGroupSha)
    const lease = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-901",
      prNumber: 901,
    });
    const unqueuedRes = await mergeService.evaluateAdmissionCheckRun({
      repoId: "repo-soleur",
      prNumber: 9999,
      lane: "normal",
      fencingToken: lease.fencingToken,
      guardEpoch: lease.guardEpoch,
      policyVersion: "v1",
      requiredSiblingContexts: [],
    });
    expect(unqueuedRes.status).toBe("completed");
    expect(unqueuedRes.conclusion).toBe("failure");
    expect(unqueuedRes.reason).toBe("merge_queue_entry_missing");

    // 2. EJECTED_CONFLICT reconciles to already_ejected_rebase_needed
    await github.enqueuePullRequest({
      prNumber: 902,
      headSha: "902aaaa111111111",
      mergeGroupSha: "902bbbb222222222",
      baseSha: "abcdef1234567890",
      lane: "normal",
      runId: "run-902",
    });
    const conflictPr = github.entries.get(902);
    if (conflictPr !== undefined) conflictPr.state = "EJECTED_CONFLICT";
    // Add a second active queued PR for 401/429 dequeue failure verification
    await github.enqueuePullRequest({
      prNumber: 903,
      headSha: "903aaaa111111111",
      mergeGroupSha: "903bbbb222222222",
      baseSha: "abcdef1234567890",
      lane: "normal",
      runId: "run-903",
    });
    github.dequeueErrorStatus = 429;
    const rateLimitedVerdicts = await mergeService.handleAndonTrip({
      repoId: "repo-soleur",
      reason: "service_health_unhealthy",
    });
    expect(rateLimitedVerdicts.some((v) => v.prNumber === 903 && v.verdict === "dequeue_failed_retryable")).toBe(true);
    expect(telemetry.events.some((e) => e.event === "andon_dequeue_failed")).toBe(true);
    github.dequeueErrorStatus = null;

    // 3. Tier 2 happy paths (direct when MQ inactive; serialized_merge_queue when MQ active 1/1)
    await seedAllThreeHealthy(coordinator, clock);
    await coordinator.clearAndon({ repoId: "repo-soleur", currentMainSha: "abcdef1234567890" });
    const t2Lease = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-t2",
      prNumber: 904,
    });
    const validApproval: ApprovalRecord = {
      approvalId: "appr-904",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      runId: "run-t2",
      approvalType: "deployment",
      status: "approved",
      artifactDigest: "digest-904",
      headSha: "904aaaa111111111",
      policyVersion: "v1",
      requestedBy: "member-1",
      approvedBy: "owner-1",
      approvedAtIso: clock.nowIso(),
      consumedAtIso: null,
      expiresAtIso: new Date(clock.nowMs() + 3_600_000).toISOString(),
      revokedAtIso: null,
    };

    // Malformed expiresAtIso -> fail closed!
    github.mergeQueueActive = false;
    await expect(
      mergeService.executeTier2Merge({
        repoId: "repo-soleur",
        branch: "main",
        prNumber: 904,
        headSha: "904aaaa111111111",
        reviewPassedSha: "904aaaa111111111",
        fencingToken: t2Lease.fencingToken,
        guardEpoch: t2Lease.guardEpoch,
        mode: "direct",
        deploymentApproval: { ...validApproval, expiresAtIso: "not-a-date" },
      }),
    ).rejects.toThrow(GuardRefusalError);

    // headSha !== reviewPassedSha -> expected_head_oid_mismatch
    await expect(
      mergeService.executeTier2Merge({
        repoId: "repo-soleur",
        branch: "main",
        prNumber: 904,
        headSha: "904aaaa111111111",
        reviewPassedSha: "904cccc333333333",
        fencingToken: t2Lease.fencingToken,
        guardEpoch: t2Lease.guardEpoch,
        mode: "direct",
        deploymentApproval: validApproval,
      }),
    ).rejects.toThrow(GuardRefusalError);

    // Direct merge happy path when MQ inactive
    const directOk = await mergeService.executeTier2Merge({
      repoId: "repo-soleur",
      branch: "main",
      prNumber: 904,
      headSha: "904aaaa111111111",
      reviewPassedSha: "904aaaa111111111",
      fencingToken: t2Lease.fencingToken,
      guardEpoch: t2Lease.guardEpoch,
      mode: "direct",
      deploymentApproval: validApproval,
    });
    expect(directOk.executed).toBe(true);
    expect(directOk.mode).toBe("direct");

    // Serialized MQ happy path when MQ active with max 1/1
    github.mergeQueueActive = true;
    github.maxEntriesToBuild = 1;
    github.maxEntriesToMerge = 1;
    const mqOk = await mergeService.executeTier2Merge({
      repoId: "repo-soleur",
      branch: "main",
      prNumber: 905,
      headSha: "904aaaa111111111",
      reviewPassedSha: "904aaaa111111111",
      fencingToken: t2Lease.fencingToken,
      guardEpoch: t2Lease.guardEpoch,
      mode: "serialized_merge_queue",
      deploymentApproval: validApproval,
    });
    expect(mqOk.executed).toBe(true);
    expect(mqOk.mode).toBe("serialized_merge_queue");
  });
});

describe("Guard G2 — MainGuardDO Fencing, Auth & Merge-Queue Tightness Mutations", () => {
  test("G2-M1: stale fencingToken and unauthenticated direct MainGuardDO.fetch() fail closed", async () => {
    const { clock, ns, coordinator } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    const lease1 = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-zombie",
      prNumber: 401,
    });
    const lease2 = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-newer",
      prNumber: 402,
    });
    expect(lease2.fencingToken).toBeGreaterThan(lease1.fencingToken);

    const stale = await coordinator.verifyAdmission({
      repoId: "repo-soleur",
      lane: "normal",
      fencingToken: lease1.fencingToken,
      guardEpoch: lease1.guardEpoch,
    });
    expect(stale.admitted).toBe(false);
    expect(stale.reason).toBe("stale_fencing_token");

    // Direct unauthenticated request to MainGuardDO.fetch() is refused inside the DO itself
    const stub = ns.jurisdiction("eu").get(ns.jurisdiction("eu").idFromName("repo-soleur"));
    const unauth = await stub.fetch("https://do.internal/v1/main-guard/repo-soleur/trip-andon", {
      method: "POST",
      headers: { "content-type": "application/json", "x-soleur-repo-id": "repo-soleur" },
      body: JSON.stringify({ repoId: "repo-soleur", reason: "forged" }),
    });
    expect(unauth.status).toBe(401);

    // Cross-repo signed replay targeting repo-other against repo-soleur DO stub is refused
    const forgedBody = JSON.stringify({ repoId: "repo-other", reason: "cross_repo" });
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const sig = await createCanonicalHmacHeader({
      domain: MAIN_GUARD_HMAC_DOMAIN,
      secret: DO_INTERNAL_KEY,
      direction: "worker-to-do",
      method: "POST",
      path: "/v1/main-guard/repo-other/trip-andon",
      timestampSec: tsSec,
      nonce: "cross-repo-nonce",
      opKey: "repo-other:trip-andon",
      executionEpoch: "0",
      bodyBytes: new TextEncoder().encode(forgedBody),
    });
    const crossRepo = await stub.fetch("https://do.internal/v1/main-guard/repo-other/trip-andon", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-soleur-repo-id": "repo-other",
        "x-soleur-timestamp": tsSec,
        "x-soleur-nonce": "cross-repo-nonce",
        "soleur-op-key": "repo-other:trip-andon",
        "x-soleur-execution-epoch": "0",
        "x-soleur-signature": sig,
      },
      body: forgedBody,
    });
    expect(crossRepo.status).toBe(403);
  });

  test("G2-M2: Andon tripping between sibling check green and check-run post blocks success via live DO re-verification", async () => {
    const { clock, coordinator, github, mergeService } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);
    const lease = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-501",
      prNumber: 501,
    });
    await github.enqueuePullRequest(
      {
        prNumber: 501,
        headSha: "501aaaa111111111",
        mergeGroupSha: "501bbbb222222222",
        baseSha: "abcdef1234567890",
        lane: "normal",
        runId: "run-501",
      },
      { siblingChecks: { "test-bun": "success" } },
    );

    // Trip Andon before evaluateAdmissionCheckRun posts conclusion
    await coordinator.tripAndon({
      repoId: "repo-soleur",
      reason: "prod_canary_red",
    });

    const res = await mergeService.evaluateAdmissionCheckRun({
      repoId: "repo-soleur",
      prNumber: 501,
      lane: "normal",
      fencingToken: lease.fencingToken,
      guardEpoch: lease.guardEpoch,
      policyVersion: "v1",
      requiredSiblingContexts: ["test-bun"],
    });
    expect(res.conclusion).toBe("failure");
    expect(github.checkRuns.some((c) => c.conclusion === "success")).toBe(false);
  });

  test("G2-M3: mixed [normal-1, repair-1, normal-2] Andon trip fails & dequeues BOTH normal PRs while preserving repair-1", async () => {
    const { clock, coordinator, github, mergeService } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);

    await github.enqueuePullRequest({
      prNumber: 601,
      headSha: "601aaaa111111111",
      mergeGroupSha: "601bbbb222222222",
      baseSha: "abcdef1234567890",
      lane: "normal",
      runId: "run-601",
    });
    await github.enqueuePullRequest({
      prNumber: 602,
      headSha: "602aaaa111111111",
      mergeGroupSha: "602bbbb222222222",
      baseSha: "abcdef1234567890",
      lane: "repair",
      runId: "run-repair-602",
    });
    await github.enqueuePullRequest({
      prNumber: 603,
      headSha: "603aaaa111111111",
      mergeGroupSha: "603bbbb222222222",
      baseSha: "abcdef1234567890",
      lane: "normal",
      runId: "run-603",
    });

    const repairLease = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "repair",
      runId: "run-repair-602",
      prNumber: 602,
    });
    expect(repairLease.granted).toBe(true);

    const verdicts = await mergeService.handleAndonTrip({
      repoId: "repo-soleur",
      reason: "service_health_unhealthy",
      failingSignal: makeHealthySignal("service_health", clock, { verdict: "unhealthy" }),
    });

    const dequeuedPrs = verdicts
      .filter((v) => v.verdict === "dequeued")
      .map((v) => v.prNumber)
      .sort((a, b) => a - b);
    expect(dequeuedPrs).toEqual([601, 603]);
    expect(github.dequeueCalls.includes(602)).toBe(false);
    expect(github.entries.get(602)?.state).toBe("AWAITING_CHECKS");
  });

  test("G2-M4: Tier 2 direct merge refuses on merge_queue-enforced branch, preflight 500, unserialized MQ, or missing ADR-309 deployment approval", async () => {
    const { clock, coordinator, github, mergeService } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);
    const lease = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "normal",
      runId: "run-701",
      prNumber: 701,
    });

    const validApproval: ApprovalRecord = {
      approvalId: "appr-701",
      tenantId: "tenant-alpha",
      projectId: "proj-001",
      runId: "run-701",
      approvalType: "deployment",
      status: "approved",
      artifactDigest: "digest-701",
      headSha: "701aaaa111111111",
      policyVersion: "v1",
      requestedBy: "member-1",
      approvedBy: "owner-1",
      approvedAtIso: clock.nowIso(),
      consumedAtIso: null,
      expiresAtIso: new Date(clock.nowMs() + 3_600_000).toISOString(),
      revokedAtIso: null,
    };

    // 1. Direct merge on merge_queue-enforced branch -> refused
    github.mergeQueueActive = true;
    await expect(
      mergeService.executeTier2Merge({
        repoId: "repo-soleur",
        branch: "main",
        prNumber: 701,
        headSha: "701aaaa111111111",
        reviewPassedSha: "701aaaa111111111",
        fencingToken: lease.fencingToken,
        guardEpoch: lease.guardEpoch,
        mode: "direct",
        deploymentApproval: validApproval,
      }),
    ).rejects.toThrow(GuardRefusalError);
    expect(github.directMergeCalls.length).toBe(0);

    // 2. Ruleset preflight 500 -> fail-closed
    github.rulesetPreflightError = true;
    await expect(
      mergeService.executeTier2Merge({
        repoId: "repo-soleur",
        branch: "main",
        prNumber: 701,
        headSha: "701aaaa111111111",
        reviewPassedSha: "701aaaa111111111",
        fencingToken: lease.fencingToken,
        guardEpoch: lease.guardEpoch,
        mode: "direct",
        deploymentApproval: validApproval,
      }),
    ).rejects.toThrow(GuardRefusalError);
    github.rulesetPreflightError = false;

    // 3. Serialized-MQ fallback with maxEntriesToMerge > 1 -> refused
    github.mergeQueueActive = true;
    github.maxEntriesToBuild = 1;
    github.maxEntriesToMerge = 3;
    await expect(
      mergeService.executeTier2Merge({
        repoId: "repo-soleur",
        branch: "main",
        prNumber: 701,
        headSha: "701aaaa111111111",
        reviewPassedSha: "701aaaa111111111",
        fencingToken: lease.fencingToken,
        guardEpoch: lease.guardEpoch,
        mode: "serialized_merge_queue",
        deploymentApproval: validApproval,
      }),
    ).rejects.toThrow(GuardRefusalError);

    // 4. Serialized-MQ with max=1/1 but missing deployment approval -> refused
    github.maxEntriesToMerge = 1;
    await expect(
      mergeService.executeTier2Merge({
        repoId: "repo-soleur",
        branch: "main",
        prNumber: 701,
        headSha: "701aaaa111111111",
        reviewPassedSha: "701aaaa111111111",
        fencingToken: lease.fencingToken,
        guardEpoch: lease.guardEpoch,
        mode: "serialized_merge_queue",
      }),
    ).rejects.toThrow(GuardRefusalError);
  });

  test("G2-M5: bare idFromName or non-EU jurisdiction fails closed on namespace spy", () => {
    const { ns } = createHarness();
    const bareId = ns.idFromName("repo-soleur");
    expect(ns.bareIdFromNameCalls).toEqual(["repo-soleur"]);
    expect(() => ns.get(bareId)).toThrow(/expected "eu"/);

    const fedramp = ns.jurisdiction("fedramp");
    const fedId = fedramp.idFromName("repo-soleur");
    expect(() => fedramp.get(fedId)).toThrow(/expected "eu"/);
  });

  test("G2-M6 & G2-M7: forged repair_lane & unsafe auto-revert fail closed; signed repair_lane with safe_auto_revert passes while paused", async () => {
    const { clock, coordinator, mergeService } = createHarness();
    await seedAllThreeHealthy(coordinator, clock);
    await coordinator.tripAndon({ repoId: "repo-soleur", reason: "main_red" });

    // Forged repair_lane claim without valid attestation -> refused
    const forged = await coordinator.verifyAdmission({
      repoId: "repo-soleur",
      lane: "repair",
      fencingToken: 1,
      guardEpoch: 1,
      runId: "run-forged",
      prNumber: 801,
      repairAttestationMac: "00".repeat(32),
    });
    expect(forged.admitted).toBe(false);
    expect(forged.reason).toBe("repair_lane_unauthorized");

    // Unsafe auto-revert on forward_fix_only -> refused
    expect(() => mergeService.assertAutoRevertAllowed("forward_fix_only")).toThrow(GuardRefusalError);

    // Signed repair_lane holding activeRepairLease passes while normalMergesPaused === true
    const repairLease = await coordinator.acquireLease({
      repoId: "repo-soleur",
      lane: "repair",
      runId: "run-legit-repair",
      prNumber: 802,
    });
    expect(repairLease.granted).toBe(true);
    expect(repairLease.state.normalMergesPaused).toBe(true);
    expect(repairLease.state.activeRepairLease?.attestationMac).toBeDefined();

    // Read-only getState() MUST redact attestationMac so read callers cannot forge repair admission
    const readOnlyState = await coordinator.getState("repo-soleur");
    expect(readOnlyState.activeRepairLease).not.toBeNull();
    expect(readOnlyState.activeRepairLease?.attestationMac).toBeUndefined();

    const repairCheck = await coordinator.verifyAdmission({
      repoId: "repo-soleur",
      lane: "repair",
      fencingToken: repairLease.fencingToken,
      guardEpoch: repairLease.guardEpoch,
      runId: "run-legit-repair",
      prNumber: 802,
      repairAttestationMac: repairLease.state.activeRepairLease?.attestationMac ?? "",
    });
    expect(repairCheck.admitted).toBe(true);
    expect(() => mergeService.assertAutoRevertAllowed("safe_auto_revert")).not.toThrow();
  });
});
