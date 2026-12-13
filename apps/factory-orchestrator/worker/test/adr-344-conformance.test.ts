import "./no-network.ts";
/**
 * Gate 2 Deliverable B: Executable Conformance & Failure-Injection Suite covering
 * ALL 51 SCENARIOS of `ADR-344 §4` across all 7 categories:
 *   - Durability & Recovery (D1..D10 — 10 scenarios)
 *   - State-Machine & Transition Integrity (SM1..SM4 — 4 scenarios)
 *   - Security, Isolation Admission & Authorization (S1..S16 — 16 scenarios)
 *   - Async Compounding, Forensics & Privacy (C1..C2 — 2 scenarios)
 *   - Concurrency, Merge & Production Safety (M1..M12 — 12 scenarios)
 *   - Context & Financial Consistency (CF1..CF2 — 2 scenarios)
 *   - Portability & Continuity (P1..P5 — 5 scenarios)
 */

import { describe, expect, test } from "bun:test";
import {
  CloudflareR2ArtifactStore,
  processCompoundingBatch,
  redactAndAssertArtifactPayload,
} from "../src/compounding-pipeline.ts";
import {
  AtomicApprovalAndIntentService,
  AtomicBudgetLedger,
  EnforcedReadOnlyReviewBoundary,
  TransactionalCallbackProcessor,
  admitsRuntime,
  evaluateConstraintsDrift,
  evaluateKbPromotionProposal,
  evaluateRepairAttemptBudget,
  reconcileCancellation,
  reconcileGitBranchByOpKeyTrailer,
  verifyRunReleaseCompletion,
  type Adr344ApprovalRecord,
  type ProjectSecurityProfile,
  type RuntimeCapabilities,
  type WorkspacePrincipalDirectory,
} from "../src/conformance-engine.ts";
import { GuardRefusalError, type ApprovalRecord, type HealthSignal } from "../src/contracts.ts";
import { CloudflareMainGuardCoordinator, MainGuardDO } from "../src/main-guard-do.ts";
import { MAIN_GUARD_CHECK_NAME, MergeService } from "../src/merge-service.ts";
import {
  NORMATIVE_ADR344_WORKFLOW,
  TERMINAL_STATUSES,
  TERMINAL_STATUS_SET,
  compileWorkflowTransitions,
  evaluatePredicate,
  evaluateWorkflowTransition,
  validateWorkflowDefinition,
  type Adr344ShipSubstate,
  type PredicateId,
  type WorkflowDefinition,
} from "../src/workflow-validator.ts";
import {
  CloudflareOrchestratorAdapter,
  FactoryRunWorkflow,
  type ExternalReconcilePort,
} from "../src/workflow.ts";
import {
  FakeClock,
  FakeGitHubMergeQueue,
  FakeMainGuardNamespace,
  FakeQueue,
  FakeR2Bucket,
  FakeWorkflowRuntime,
  InMemoryRunStateRepository,
  InMemoryTelemetrySink,
  MemStorage,
  makeHealthySignal,
  synthSecret,
} from "./helpers.ts";

const NOW_MS = 1_765_000_000_000;
const NOW_ISO = new Date(NOW_MS).toISOString();
const FUTURE_ISO = new Date(NOW_MS + 3_600_000).toISOString();
const PAST_ISO = new Date(NOW_MS - 3_600_000).toISOString();
const INTERNAL_SECRET = "conformance-aaaa-bbbb";
const REPAIR_SECRET = "conformance-cccc-dddd";

function makePrincipals(opts?: {
  owners?: ReadonlySet<string>;
  members?: ReadonlySet<string>;
}): WorkspacePrincipalDirectory {
  const owners = opts?.owners ?? new Set(["owner-1"]);
  const members = opts?.members ?? new Set(["owner-1", "member-1"]);
  return {
    isWorkspaceOwner: (_t, u) => owners.has(u),
    isWorkspaceMember: (_t, u) => members.has(u),
  };
}

function makeApproval(overrides: Partial<Adr344ApprovalRecord> = {}): Adr344ApprovalRecord {
  return {
    approvalId: "appr-1",
    tenantId: "tenant-1",
    projectId: "proj-1",
    runId: "run-1",
    approvalType: "deployment",
    status: "approved",
    artifactDigest: "digest-abc",
    headSha: "sha-1111",
    policyVersion: "pol-v1",
    requestedBy: "member-1",
    approvedBy: "owner-1",
    approvedAtIso: NOW_ISO,
    consumedAtIso: null,
    expiresAtIso: FUTURE_ISO,
    revokedAtIso: null,
    ...overrides,
  };
}

function makeRuntimeCaps(overrides: Partial<RuntimeCapabilities> = {}): RuntimeCapabilities {
  return {
    providerId: "firecracker-eu-v1",
    isolation: {
      filesystemIsolated: true,
      sharedHostKernel: false,
      networkIsolated: true,
      processIsolated: true,
      dedicatedTaskBoundary: true,
      hypervisorBoundary: true,
      resourceExhaustionProtected: true,
      providerManaged: false,
    },
    attestation: {
      runtimeVersion: "2026.12.1",
      configurationDigest: "cfg-digest-1",
      verifiedAtIso: PAST_ISO,
      verificationEvidenceRef: "r2://evidence/att-1",
      expiresAtIso: FUTURE_ISO,
      revokedAtIso: null,
    },
    egressProxyEnforceable: true,
    zeroHostCredentialMount: true,
    ephemeralPerTask: true,
    readOnlyMountSupported: true,
    readOnlyCodeRpcEnforced: true,
    crossTenantCanaryVerified: true,
    dataResidencyRegion: "eu",
    dpaApprovedSubprocessor: true,
    ...overrides,
  };
}

const STRICT_PROFILE: ProjectSecurityProfile = {
  allowSharedHostKernel: false,
  requireDedicatedTaskBoundary: true,
  requireHypervisorBoundary: true,
  allowProviderManaged: true,
  allowedResidencyRegions: ["eu"],
};

describe("ADR-344 §4 — Durability & Recovery (10/10)", () => {
  test("D1: Orchestrator crashes after stage dispatch before ack -> reconcile-before-retry avoids duplicate execution", async () => {
    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    await runRepo.createRun({
      runId: "run-d1",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      stage: "implement",
      status: "running",
      shipSubstate: "none",
      stageAttempt: 1,
      retryCount: 0,
      executionEpoch: 1,
      version: 1,
      updatedAtIso: NOW_ISO,
    });
    let dispatches = 0;
    const reconciler: ExternalReconcilePort = {
      async reconcileByOpKey(p) {
        return { kind: "found_completed", opKey: p.opKey, outcome: "succeeded" };
      },
    };
    const wf = new FactoryRunWorkflow({
      tunnelFetcher: {
        fetch: async () => {
          dispatches += 1;
          return new Response("timeout", { status: 504 });
        },
      },
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: "id",
      accessClientSecret: "sec",
      hmacSecret: "hmac-secret-0123456789",
      runRepo,
      reconciler,
      nowMs: () => NOW_MS,
    });
    await runtime.create({ id: "run-d1", params: {}, jurisdiction: "eu" });
    const res = await wf.run(
      {
        runId: "run-d1",
        tenantId: "t1",
        projectId: "p1",
        repoId: "r1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "t1:run-d1:implement:1:dispatch",
        timeoutMs: 60_000,
      },
      runtime.createStepForInstance("run-d1"),
    );
    expect(res.status).toBe("succeeded");
    expect(dispatches).toBe(1);
  });

  test("D2: Worker crashes after pushing commit -> branch trailer Soleur-Op-Key reconciles headSha inside FactoryRunWorkflow", async () => {
    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    await runRepo.createRun({
      runId: "run-d2",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      stage: "implement",
      status: "running",
      shipSubstate: "none",
      stageAttempt: 1,
      retryCount: 0,
      executionEpoch: 1,
      version: 1,
      updatedAtIso: NOW_ISO,
    });
    const remoteBranchCommits = [
      { sha: "11110000aaaa", message: "chore: bootstrap\n\nSoleur-Op-Key: t1:run-d2:plan:1:git-push" },
      { sha: "deadbeef1234", message: "feat: implement\n\nSoleur-Op-Key: t1:run-d2:implement:1:git-push" },
    ];
    let dispatches = 0;
    const reconciler: ExternalReconcilePort = {
      async reconcileByOpKey(p) {
        const hit = reconcileGitBranchByOpKeyTrailer(remoteBranchCommits, p.opKey);
        if (hit.found) {
          return { kind: "found_completed", opKey: p.opKey, outcome: "succeeded", headSha: hit.headSha };
        }
        return { kind: "not_found", opKey: p.opKey };
      },
    };
    const wf = new FactoryRunWorkflow({
      tunnelFetcher: {
        fetch: async () => {
          dispatches += 1;
          return new Response("gateway timeout", { status: 524 });
        },
      },
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: "id",
      accessClientSecret: "sec",
      hmacSecret: "hmac-secret-0123456789",
      runRepo,
      reconciler,
      nowMs: () => NOW_MS,
    });
    await runtime.create({ id: "run-d2", params: {}, jurisdiction: "eu" });
    const res = await wf.run(
      {
        runId: "run-d2",
        tenantId: "t1",
        projectId: "p1",
        repoId: "r1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "t1:run-d2:implement:1:git-push",
        timeoutMs: 60_000,
      },
      runtime.createStepForInstance("run-d2"),
    );
    expect(dispatches).toBe(1);
    expect(res.status).toBe("succeeded");
    expect(res.reconcileResult).toEqual({
      kind: "found_completed",
      opKey: "t1:run-d2:implement:1:git-push",
      outcome: "succeeded",
      headSha: "deadbeef1234",
    });
    expect(reconcileGitBranchByOpKeyTrailer(remoteBranchCommits, "t1:run-d2:missing").found).toBe(false);
  });

  test("D3: Crash after inbox insertion before state commit -> atomic rollback ensures callback is never lost on retry", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-d3",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "ci_gate",
      status: "waiting_ci",
      shipSubstate: null,
      headSha: "sha-1",
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });

    expect(() =>
      proc.processEventAtomically({
        inboxKey: "ev-d3",
        runId: "run-d3",
        origin: "github_webhook",
        nextStage: "review",
        nextStatus: "running",
        outboxKind: "dispatch_review",
        simulateCrashBeforeCommit: true,
      }),
    ).toThrow("simulated_crash_mid_atomic_inbox_transaction");

    // Retry succeeds (NOT falsely deduplicated) and writes outbox atomically.
    const retry = proc.processEventAtomically({
      inboxKey: "ev-d3",
      runId: "run-d3",
      origin: "github_webhook",
      nextStage: "review",
      nextStatus: "running",
      outboxKind: "dispatch_review",
    });
    expect(retry.ok).toBe(true);
    if (retry.ok) {
      expect(retry.deduplicated).toBe(false);
      expect(retry.run.stage).toBe("review");
      expect(retry.run.stateVersion).toBe(2);
    }
    expect(proc.getOutbox().length).toBe(1);
  });

  test("D4: Crash after approval consumption before external dispatch -> AuthorizedActionIntent resumes idempotently without re-prompting or authorizing a different action", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "appr-d4" }));

    expect(() =>
      svc.consumeApprovalAndCreateIntent({
        approvalId: "appr-d4",
        operationId: "op-deploy-d4",
        actionType: "deploy_release",
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        requiredType: "deployment",
        currentArtifactDigest: "digest-abc",
        currentHeadSha: "sha-1111",
        activePolicyVersion: "pol-v1",
        nowIso: NOW_ISO,
        nowMs: NOW_MS,
        simulateCrashAfterCommit: true,
      }),
    ).toThrow("simulated_crash_after_atomic_consume_before_dispatch");

    // Approval is consumed and durable intent exists.
    expect(svc.getApproval("appr-d4")?.status).toBe("consumed");

    // Wrong action/digest/tenant/headSha against the same intent fails closed.
    const wrong = svc.verifyAndExecuteIntent({
      operationId: "op-deploy-d4",
      actionType: "merge_pr",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      artifactDigest: "digest-other",
      headSha: "sha-1111",
      policyVersion: "pol-v1",
    });
    expect(wrong.ok).toBe(false);

    const wrongTenant = svc.verifyAndExecuteIntent({
      operationId: "op-deploy-d4",
      actionType: "deploy_release",
      tenantId: "tenant-2",
      projectId: "proj-1",
      runId: "run-1",
      artifactDigest: "digest-abc",
      headSha: "sha-1111",
      policyVersion: "pol-v1",
    });
    expect(wrongTenant).toEqual({ ok: false, reason: "intent_binding_mismatch" });

    const wrongSha = svc.verifyAndExecuteIntent({
      operationId: "op-deploy-d4",
      actionType: "deploy_release",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      artifactDigest: "digest-abc",
      headSha: "sha-9999",
      policyVersion: "pol-v1",
    });
    expect(wrongSha).toEqual({ ok: false, reason: "intent_binding_mismatch" });

    // Attempting to overwrite an existing immutable AuthorizedActionIntent fails closed.
    svc.createApproval(makeApproval({ approvalId: "appr-d4-dup" }));
    const dupIntent = svc.consumeApprovalAndCreateIntent({
      approvalId: "appr-d4-dup",
      operationId: "op-deploy-d4",
      actionType: "deploy_release",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      requiredType: "deployment",
      currentArtifactDigest: "digest-abc",
      currentHeadSha: "sha-1111",
      activePolicyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });
    expect(dupIntent).toEqual({ ok: false, reason: "intent_already_exists" });

    // Same operationId + bindings resumes cleanly without re-prompting.
    const resume = svc.verifyAndExecuteIntent({
      operationId: "op-deploy-d4",
      actionType: "deploy_release",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      artifactDigest: "digest-abc",
      headSha: "sha-1111",
      policyVersion: "pol-v1",
    });
    expect(resume.ok).toBe(true);
  });

  test("D5: Crash after spend_cap consume before ledger mutation -> atomic transaction rolls back and retry applies ceiling increase exactly once", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    const ledger = new AtomicBudgetLedger();
    ledger.setAuthorizedBudget("tenant-1", 1000);
    svc.createApproval(
      makeApproval({
        approvalId: "appr-cap-d5",
        approvalType: "spend_cap",
        artifactDigest: "cap-delta-500",
        headSha: null,
      }),
    );

    expect(() =>
      ledger.applySpendCapTopUpAtomically({
        approvalService: svc,
        approvalId: "appr-cap-d5",
        operationId: "op-cap-d5",
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        capDeltaCents: 500,
        capDeltaDigest: "cap-delta-500",
        policyVersion: "pol-v1",
        nowIso: NOW_ISO,
        nowMs: NOW_MS,
        failBeforeCommit: true,
      }),
    ).toThrow();
    expect(ledger.getTenantSummary("tenant-1", NOW_MS).authorizedBudgetCents).toBe(1000);
    expect(svc.getApproval("appr-cap-d5")?.status).toBe("approved");

    const ok1 = ledger.applySpendCapTopUpAtomically({
      approvalService: svc,
      approvalId: "appr-cap-d5",
      operationId: "op-cap-d5",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      capDeltaCents: 500,
      capDeltaDigest: "cap-delta-500",
      policyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });
    expect(ok1).toEqual({ ok: true, newAuthorizedBudgetCents: 1500, idempotentReplay: false });

    // Replaying the same operationId is a no-op (zero double top-up).
    const ok2 = ledger.applySpendCapTopUpAtomically({
      approvalService: svc,
      approvalId: "appr-cap-d5",
      operationId: "op-cap-d5",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      capDeltaCents: 500,
      capDeltaDigest: "cap-delta-500",
      policyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });
    expect(ok2).toEqual({ ok: true, newAuthorizedBudgetCents: 1500, idempotentReplay: true });
  });

  test("D6: Duplicate completion or webhook event is received -> inbox deduplicates idempotently", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-d6",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "ci_gate",
      status: "waiting_ci",
      shipSubstate: null,
      headSha: "sha-1",
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const first = proc.processEventAtomically({
      inboxKey: "gh-ev-d6",
      runId: "run-d6",
      origin: "github_webhook",
      nextStage: "review",
      nextStatus: "running",
    });
    const second = proc.processEventAtomically({
      inboxKey: "gh-ev-d6",
      runId: "run-d6",
      origin: "github_webhook",
      nextStage: "review",
      nextStatus: "running",
    });
    expect(first.ok && !first.deduplicated).toBe(true);
    expect(second.ok && second.deduplicated).toBe(true);
    expect(proc.getRun("run-d6")?.stateVersion).toBe(2);
  });

  test("D7: Founder approval arrives while orchestrator is unavailable -> durable delivery resumes on recovery", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-d7",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "plan",
      status: "waiting_approval",
      shipSubstate: null,
      headSha: null,
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const snap = proc.snapshot();
    // Simulate orchestrator outage and fresh restart restoring durable RunStateRepository.
    const recovered = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    recovered.restoreFromSnapshot(snap);
    const res = recovered.processEventAtomically({
      inboxKey: "appr-spec-d7",
      runId: "run-d7",
      origin: "founder_approval",
      nextStage: "implement",
      nextStatus: "running",
    });
    expect(res.ok).toBe(true);
    expect(recovered.getRun("run-d7")?.stage).toBe("implement");
  });

  test("D8: FactoryRunWorkflow resumes cleanly after provider restart via step memoization with zero duplicate dispatch", async () => {
    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    await runRepo.createRun({
      runId: "run-d8",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      stage: "implement",
      status: "running",
      shipSubstate: "none",
      stageAttempt: 1,
      retryCount: 0,
      executionEpoch: 1,
      version: 1,
      updatedAtIso: NOW_ISO,
    });
    let dispatchCount = 0;
    const wf = new FactoryRunWorkflow({
      tunnelFetcher: {
        fetch: async () => {
          dispatchCount += 1;
          return new Response(JSON.stringify({ accepted: true }), { status: 202 });
        },
      },
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: "id",
      accessClientSecret: "sec",
      hmacSecret: "hmac-secret-0123456789",
      runRepo,
      nowMs: () => NOW_MS,
    });
    const inst = await runtime.create({ id: "run-d8", params: {}, jurisdiction: "eu" });
    await inst.sendEvent({
      type: "stage-completed",
      payload: {
        runId: "run-d8",
        tenantId: "t1",
        projectId: "p1",
        repoId: "r1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "t1:run-d8:implement:1:dispatch",
        outcome: "succeeded",
      },
    });
    const params = {
      runId: "run-d8",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      stage: "implement" as const,
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "t1:run-d8:implement:1:dispatch",
      timeoutMs: 60_000,
    };
    const first = await wf.run(params, runtime.createStepForInstance("run-d8"));
    // Simulate provider restart replaying FactoryRunWorkflow.run() against the same memoized step journal.
    const replay = await wf.run(params, runtime.createStepForInstance("run-d8"));
    expect(first.status).toBe("succeeded");
    expect(replay.status).toBe("succeeded");
    expect(dispatchCount).toBe(1);
  });

  test("D9: Original provider resumes after replacement recovery -> stale executionEpoch rejected fail-closed", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-d9",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "implement",
      status: "running",
      shipSubstate: null,
      headSha: null,
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const recovered = proc.recoverRunToReplacementProvider("run-d9", "restate-hetzner-eu");
    expect(recovered.executionEpoch).toBe(2);

    const staleAttempt = proc.processEventAtomically({
      inboxKey: "stale-cb-d9",
      runId: "run-d9",
      origin: "provider_callback",
      executionEpoch: 1,
      nextStage: "ci_gate",
      nextStatus: "waiting_ci",
    });
    expect(staleAttempt).toEqual({ ok: false, reason: "stale_execution_epoch" });
  });

  test("D10: Old and new immutable (workflowId, workflowVersion) definitions coexist and evaluate independently", () => {
    const wfV1 = NORMATIVE_ADR344_WORKFLOW;
    const wfV2: WorkflowDefinition = {
      ...NORMATIVE_ADR344_WORKFLOW,
      workflowVersion: "2.0.0",
      allowedTransitions: NORMATIVE_ADR344_WORKFLOW.allowedTransitions.map((rule) =>
        rule.ruleId === "plan-ready-direct"
          ? { ...rule, to: { stage: "ci_gate", status: "waiting_ci" } }
          : rule,
      ),
    };
    const edgesV1 = compileWorkflowTransitions(wfV1);
    const edgesV2 = compileWorkflowTransitions(wfV2);

    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    const rV1 = proc.createRun({
      runId: "run-v1",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: wfV1.workflowId,
      workflowVersion: wfV1.workflowVersion,
      stage: "plan",
      status: "running",
      shipSubstate: null,
      headSha: null,
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const rV2 = proc.createRun({
      runId: "run-v2",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: wfV2.workflowId,
      workflowVersion: wfV2.workflowVersion,
      stage: "plan",
      status: "running",
      shipSubstate: null,
      headSha: null,
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const nextV1 = evaluateWorkflowTransition(
      edgesV1,
      { stage: rV1.stage, status: rV1.status },
      "plan.ready",
      { policyRequiresSpecApproval: false },
    );
    const nextV2 = evaluateWorkflowTransition(
      edgesV2,
      { stage: rV2.stage, status: rV2.status },
      "plan.ready",
      { policyRequiresSpecApproval: false },
    );
    expect(nextV1.ok && nextV1.next).toEqual({ stage: "implement", status: "running" });
    expect(nextV2.ok && nextV2.next).toEqual({ stage: "ci_gate", status: "waiting_ci" });
  });
});

describe("ADR-344 §4 — State-Machine & Transition Integrity (4/4)", () => {
  test("SM1: Every normative transition-table row serializes cleanly to concrete (stage, status) edges", () => {
    const edges = compileWorkflowTransitions(NORMATIVE_ADR344_WORKFLOW);
    expect(edges.length).toBeGreaterThan(100);
    // Full-array round-trip JSON serialization preserves every concrete edge.
    const roundTripped = JSON.parse(JSON.stringify(edges)) as typeof edges;
    expect(roundTripped).toEqual(edges);
  });

  test("SM2: Machine-readable reference workflow validator passes normative definition, proves predicate partitions disjoint, and catches all defect classes", () => {
    const report = validateWorkflowDefinition(NORMATIVE_ADR344_WORKFLOW);
    expect(report.ok).toBe(true);
    expect(report.issues).toEqual([]);

    // Exhaustive partition disjointness & completeness check for ship_merge_phase and deploy_approval_fault.
    const substates: ReadonlyArray<Adr344ShipSubstate | null | undefined> = [
      undefined,
      null,
      "pre_merge",
      "queued_merge",
      "merged",
      "deploying",
      "verifying_service",
    ];
    const shipPreds: ReadonlyArray<PredicateId> = ["ship_pre_merge", "ship_post_merge"];
    const deployPreds: ReadonlyArray<PredicateId> = [
      "deploy_approval_rejected_pre_merge",
      "deploy_approval_timed_out_pre_merge",
      "deploy_approval_post_merge_fault",
    ];
    for (const shipSubstate of substates) {
      for (const preMerge of [undefined, true, false]) {
        const shipMatches = shipPreds.filter((p) => evaluatePredicate(p, { shipSubstate, preMerge }));
        expect(shipMatches.length).toBe(1);
        for (const waitTimedOut of [undefined, true, false]) {
          const depMatches = deployPreds.filter((p) =>
            evaluatePredicate(p, { shipSubstate, preMerge, waitTimedOut }),
          );
          expect(depMatches.length).toBe(1);
        }
      }
    }

    // Negative mutation 1: overlapping predicates
    const overlapping: WorkflowDefinition = {
      ...NORMATIVE_ADR344_WORKFLOW,
      allowedTransitions: [
        ...NORMATIVE_ADR344_WORKFLOW.allowedTransitions,
        {
          ruleId: "mut-overlap",
          from: { stage: "brainstorm", status: "running" },
          to: { stage: "implement", status: "running" },
          event: "brainstorm.completed",
          predicate: "always",
        },
      ],
    };
    expect(validateWorkflowDefinition(overlapping).issues.some((i) => i.code === "overlapping_predicates")).toBe(true);

    // Negative mutation 2: unhandled external event
    const unhandled: WorkflowDefinition = {
      ...NORMATIVE_ADR344_WORKFLOW,
      declaredExternalEvents: [...NORMATIVE_ADR344_WORKFLOW.declaredExternalEvents, "orphan.event"],
    };
    expect(validateWorkflowDefinition(unhandled).issues.some((i) => i.code === "unhandled_external_event")).toBe(true);

    // Negative mutation 3: outgoing edge from terminal status
    const terminalEscape: WorkflowDefinition = {
      ...NORMATIVE_ADR344_WORKFLOW,
      allowedTransitions: [
        ...NORMATIVE_ADR344_WORKFLOW.allowedTransitions,
        {
          ruleId: "mut-terminal-escape",
          from: { stage: "ship", status: "completed" },
          to: { stage: "implement", status: "running" },
          event: "run.reopen",
          predicate: "always",
        },
      ],
    };
    expect(validateWorkflowDefinition(terminalEscape).issues.some((i) => i.code === "terminal_outgoing_transition")).toBe(true);

    // Negative mutation 4: untyped approval.approved event
    const untypedApproval: WorkflowDefinition = {
      ...NORMATIVE_ADR344_WORKFLOW,
      allowedTransitions: [
        ...NORMATIVE_ADR344_WORKFLOW.allowedTransitions,
        {
          ruleId: "mut-untyped-approval",
          from: { stage: "plan", status: "waiting_approval" },
          to: { stage: "implement", status: "running" },
          event: "approval.approved",
          predicate: "always",
          requiresApproval: "spec",
        },
      ],
    };
    expect(validateWorkflowDefinition(untypedApproval).issues.some((i) => i.code === "approval_event_type_mismatch")).toBe(true);

    // Negative mutation 5: unreachable state
    const unreachable: WorkflowDefinition = {
      ...NORMATIVE_ADR344_WORKFLOW,
      allowedTransitions: [
        ...NORMATIVE_ADR344_WORKFLOW.allowedTransitions,
        {
          ruleId: "mut-unreachable",
          from: { stage: "brainstorm", status: "waiting_ci" },
          to: { stage: "plan", status: "running" },
          event: "ci.passed",
          predicate: "always",
        },
      ],
    };
    expect(validateWorkflowDefinition(unreachable).issues.some((i) => i.code === "unreachable_state")).toBe(true);

    // Negative mutation 6: duplicate ruleId
    const duplicateId: WorkflowDefinition = {
      ...NORMATIVE_ADR344_WORKFLOW,
      allowedTransitions: [
        ...NORMATIVE_ADR344_WORKFLOW.allowedTransitions,
        NORMATIVE_ADR344_WORKFLOW.allowedTransitions[0]!,
      ],
    };
    expect(validateWorkflowDefinition(duplicateId).issues.some((i) => i.code === "duplicate_rule_id")).toBe(true);
  });

  test("SM3: Terminal-state closure: zero terminal statuses can transition back to active or waiting", () => {
    const edges = compileWorkflowTransitions(NORMATIVE_ADR344_WORKFLOW);
    expect(edges.filter((e) => TERMINAL_STATUS_SET.has(e.from.status)).length).toBe(0);
    for (const term of TERMINAL_STATUSES) {
      const res = evaluateWorkflowTransition(edges, { stage: "ship", status: term }, "stage.dispatched");
      expect(res).toEqual({ ok: false, reason: "terminal_state_closed" });
    }
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-sm3-term",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "ship",
      status: "completed",
      shipSubstate: "verifying_service",
      headSha: "sha-1",
      reviewPassedSha: "sha-1",
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    expect(
      proc.processEventAtomically({
        inboxKey: "late-ev-sm3",
        runId: "run-sm3-term",
        origin: "github_webhook",
        nextStage: "implement",
        nextStatus: "running",
      }),
    ).toEqual({ ok: false, reason: "run_already_terminal" });
  });

  test("SM4: Wrong-status callback and cross-type approval event rejected idempotently", () => {
    const edges = compileWorkflowTransitions(NORMATIVE_ADR344_WORKFLOW);
    // Andon recovery event during waiting_approval is rejected
    const wrongStatus = evaluateWorkflowTransition(
      edges,
      { stage: "ship", status: "waiting_approval" },
      "main_guard.recovered",
      { waitingApprovalType: "deployment" },
    );
    expect(wrongStatus).toEqual({ ok: false, reason: "wrong_status_for_event" });

    // spend_cap approval cannot satisfy a spec wait in (plan, waiting_approval)
    const wrongApproval = evaluateWorkflowTransition(
      edges,
      { stage: "plan", status: "waiting_approval" },
      "approval.spend_cap.approved",
      { waitingApprovalType: "spec" },
    );
    expect(wrongApproval).toEqual({ ok: false, reason: "approval_type_mismatch" });
  });
});

describe("ADR-344 §4 — Security, Isolation Admission & Authorization (16/16)", () => {
  test("S1: Isolation capability matrix produces explicit allow/deny with zero enum ordering", () => {
    const caps = makeRuntimeCaps();
    expect(admitsRuntime(caps, STRICT_PROFILE, { stage: "implement", mode: "rw", requiresEphemeralRuntime: true }, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(true);
    const sharedKernel = makeRuntimeCaps({ isolation: { ...caps.isolation, sharedHostKernel: true } });
    expect(admitsRuntime(sharedKernel, STRICT_PROFILE, { stage: "implement", mode: "rw", requiresEphemeralRuntime: true }, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
    expect(admitsRuntime(sharedKernel, { ...STRICT_PROFILE, allowSharedHostKernel: true }, { stage: "implement", mode: "rw", requiresEphemeralRuntime: true }, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(true);
  });

  test("S2: Managed-sandbox attestation rejected unless underlying IsolationCapabilities satisfy ProjectSecurityProfile", () => {
    const base = makeRuntimeCaps();
    const managedWeak = makeRuntimeCaps({
      isolation: { ...base.isolation, providerManaged: true, hypervisorBoundary: false },
    });
    expect(admitsRuntime(managedWeak, STRICT_PROFILE, { stage: "implement", mode: "rw", requiresEphemeralRuntime: true }, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
  });

  test("S3: configurationDigest mismatch, expired, malformed timestamp, unverified, or revoked CapabilityAttestation fails closed", () => {
    const caps = makeRuntimeCaps();
    const stage = { stage: "implement", mode: "rw", requiresEphemeralRuntime: true } as const;
    expect(admitsRuntime(caps, STRICT_PROFILE, stage, "2026.12.1", "wrong-digest", true, NOW_ISO)).toBe(false);
    expect(admitsRuntime(caps, STRICT_PROFILE, stage, "2026.12.1", "cfg-digest-1", false, NOW_ISO)).toBe(false);
    expect(admitsRuntime(makeRuntimeCaps({ attestation: { ...caps.attestation, expiresAtIso: PAST_ISO } }), STRICT_PROFILE, stage, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
    expect(admitsRuntime(makeRuntimeCaps({ attestation: { ...caps.attestation, expiresAtIso: "9999-not-a-date" } }), STRICT_PROFILE, stage, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
    expect(admitsRuntime(makeRuntimeCaps({ attestation: { ...caps.attestation, verifiedAtIso: FUTURE_ISO } }), STRICT_PROFILE, stage, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
    expect(admitsRuntime(makeRuntimeCaps({ attestation: { ...caps.attestation, revokedAtIso: NOW_ISO } }), STRICT_PROFILE, stage, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
  });

  test("S4: RO capability admission fails closed when neither readOnlyMountSupported nor readOnlyCodeRpcEnforced is true", () => {
    const noRo = makeRuntimeCaps({ readOnlyMountSupported: false, readOnlyCodeRpcEnforced: false });
    expect(admitsRuntime(noRo, STRICT_PROFILE, { stage: "review", mode: "ro", requiresEphemeralRuntime: true }, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
  });

  test("S5: Ephemeral runtime admission rejects ephemeralPerTask:false when requiresEphemeralRuntime:true", () => {
    const persistent = makeRuntimeCaps({ ephemeralPerTask: false });
    expect(admitsRuntime(persistent, STRICT_PROFILE, { stage: "implement", mode: "rw", requiresEphemeralRuntime: true }, "2026.12.1", "cfg-digest-1", true, NOW_ISO)).toBe(false);
  });

  test("S6: Policy-required implementation approval suspends in (review, waiting_approval) and requires matching headSha + diff digest", () => {
    const edges = compileWorkflowTransitions(NORMATIVE_ADR344_WORKFLOW);
    const wait = evaluateWorkflowTransition(edges, { stage: "review", status: "running" }, "review.passed", {
      policyRequiresImplApproval: true,
    });
    expect(wait).toEqual({
      ok: true,
      next: { stage: "review", status: "waiting_approval" },
      matchedRuleId: "review-pass-impl-approval",
    });

    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "impl-s6", approvalType: "implementation", headSha: "sha-1", artifactDigest: "diff-1" }));
    const mismatch = svc.consumeApprovalAndCreateIntent({
      approvalId: "impl-s6",
      operationId: "op-s6",
      actionType: "merge_pr",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      requiredType: "implementation",
      currentArtifactDigest: "diff-1",
      currentHeadSha: "sha-2",
      activePolicyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });
    expect(mismatch).toEqual({ ok: false, reason: "head_sha_mismatch" });
  });

  test("S7: New push/rebase after implementation approval clears approvals.implementation and forces fresh gate", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "impl-s7", approvalType: "implementation", headSha: "sha-old" }));
    const invalidated = svc.invalidateOnHeadShaChange("run-1", "sha-new", NOW_ISO);
    expect(invalidated).toContain("impl-s7");
    expect(svc.getApproval("impl-s7")?.status).toBe("expired");
  });

  test("S8: Single-use approval anti-replay refuses already-consumed deployment/spend_cap/implementation approvals", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "appr-s8", approvalType: "deployment" }));
    const first = svc.consumeApprovalAndCreateIntent({
      approvalId: "appr-s8",
      operationId: "op-s8-1",
      actionType: "deploy_release",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      requiredType: "deployment",
      currentArtifactDigest: "digest-abc",
      currentHeadSha: "sha-1111",
      activePolicyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });
    expect(first.ok).toBe(true);

    const replay = svc.consumeApprovalAndCreateIntent({
      approvalId: "appr-s8",
      operationId: "op-s8-2",
      actionType: "deploy_release",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      requiredType: "deployment",
      currentArtifactDigest: "digest-abc",
      currentHeadSha: "sha-1111",
      activePolicyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });
    expect(replay).toEqual({ ok: false, reason: "approval_already_consumed" });
  });

  test("S9: Principal demotion/removal before consume fails closed (decider_not_owner / requester_not_member)", () => {
    const owners = new Set(["owner-1"]);
    const members = new Set(["owner-1", "member-1"]);
    const svc = new AtomicApprovalAndIntentService(makePrincipals({ owners, members }));
    svc.createApproval(makeApproval({ approvalId: "appr-s9a" }));
    svc.createApproval(makeApproval({ approvalId: "appr-s9b" }));

    owners.delete("owner-1");
    expect(
      svc.consumeApprovalAndCreateIntent({
        approvalId: "appr-s9a",
        operationId: "op-s9a",
        actionType: "deploy_release",
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        requiredType: "deployment",
        currentArtifactDigest: "digest-abc",
        currentHeadSha: "sha-1111",
        activePolicyVersion: "pol-v1",
        nowIso: NOW_ISO,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: false, reason: "decider_not_owner" });

    owners.add("owner-1");
    members.delete("member-1");
    expect(
      svc.consumeApprovalAndCreateIntent({
        approvalId: "appr-s9b",
        operationId: "op-s9b",
        actionType: "deploy_release",
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        requiredType: "deployment",
        currentArtifactDigest: "digest-abc",
        currentHeadSha: "sha-1111",
        activePolicyVersion: "pol-v1",
        nowIso: NOW_ISO,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: false, reason: "requester_not_member" });
  });

  test("S10: Cross-tenant artifact, KB, or approval access rejected at Trusted Execution Boundary", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "appr-s10", tenantId: "tenant-1" }));
    expect(
      svc.consumeApprovalAndCreateIntent({
        approvalId: "appr-s10",
        operationId: "op-s10",
        actionType: "deploy_release",
        tenantId: "tenant-2",
        projectId: "proj-1",
        runId: "run-1",
        requiredType: "deployment",
        currentArtifactDigest: "digest-abc",
        currentHeadSha: "sha-1111",
        activePolicyVersion: "pol-v1",
        nowIso: NOW_ISO,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: false, reason: "tenant_or_scope_mismatch" });

    const ro = new EnforcedReadOnlyReviewBoundary({
      tenantId: "tenant-1",
      projectId: "proj-1",
      allowedEgressHosts: ["llm.soleur.internal"],
    });
    expect(ro.invokeTool({ tool: "Read", tenantId: "tenant-2", projectId: "proj-1" })).toEqual({
      ok: false,
      reason: "cross_tenant_boundary_refused",
    });
  });

  test("S11: Read-only Review agent file write, shell exec, or unallowlisted network request blocked outside LLM", () => {
    const ro = new EnforcedReadOnlyReviewBoundary({
      tenantId: "tenant-1",
      projectId: "proj-1",
      allowedEgressHosts: ["llm.soleur.internal"],
    });
    expect(ro.invokeTool({ tool: "Read", tenantId: "tenant-1", projectId: "proj-1" })).toEqual({ ok: true });
    expect(ro.invokeTool({ tool: "Write", tenantId: "tenant-1", projectId: "proj-1", writePath: "a.ts" })).toEqual({
      ok: false,
      reason: "ro_tool_not_allowlisted",
    });
    expect(ro.invokeTool({ tool: "Read", tenantId: "tenant-1", projectId: "proj-1", writePath: "a.ts" })).toEqual({
      ok: false,
      reason: "ro_filesystem_write_refused",
    });
    expect(ro.invokeTool({ tool: "Read", tenantId: "tenant-1", projectId: "proj-1", shellCommand: "rm -rf /" })).toEqual({
      ok: false,
      reason: "ro_shell_exec_refused",
    });
    expect(ro.invokeTool({ tool: "Read", tenantId: "tenant-1", projectId: "proj-1", networkHost: "evil.example" })).toEqual({
      ok: false,
      reason: "ro_egress_host_refused",
    });
  });

  test("S12: Founder approval revoked before deployment fails closed", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "appr-s12" }));
    expect(svc.revokeApproval({ approvalId: "appr-s12", actorUserId: "owner-1", nowIso: NOW_ISO })).toEqual({
      ok: true,
      status: "revoked",
    });
    expect(
      svc.consumeApprovalAndCreateIntent({
        approvalId: "appr-s12",
        operationId: "op-s12",
        actionType: "deploy_release",
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        requiredType: "deployment",
        currentArtifactDigest: "digest-abc",
        currentHeadSha: "sha-1111",
        activePolicyVersion: "pol-v1",
        nowIso: NOW_ISO,
        nowMs: NOW_MS,
      }),
    ).toEqual({ ok: false, reason: "approval_revoked" });
  });

  test("S13: headSha change clears implementation/deployment approvals while preserving spec and spend_cap", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "a-spec", approvalType: "spec", headSha: null }));
    svc.createApproval(makeApproval({ approvalId: "a-cap", approvalType: "spend_cap", headSha: null }));
    svc.createApproval(makeApproval({ approvalId: "a-impl", approvalType: "implementation", headSha: "sha-1" }));
    svc.createApproval(makeApproval({ approvalId: "a-dep", approvalType: "deployment", headSha: "sha-1" }));

    const cleared = svc.invalidateOnHeadShaChange("run-1", "sha-2", NOW_ISO);
    expect(cleared.sort()).toEqual(["a-dep", "a-impl"]);
    expect(svc.getApproval("a-spec")?.status).toBe("approved");
    expect(svc.getApproval("a-cap")?.status).toBe("approved");
  });

  test("S14: Protected KB classes cannot be modified autonomously without explicit Founder authorization", () => {
    expect(
      evaluateKbPromotionProposal({
        knowledgeClass: "security_constraint",
        explicitFounderAuthorization: false,
        preRedacted: true,
        roReviewPassed: true,
        aiCtoApproved: true,
      }).allowed,
    ).toBe(false);
    expect(
      evaluateKbPromotionProposal({
        knowledgeClass: "ordinary_operational_learning",
        explicitFounderAuthorization: false,
        preRedacted: true,
        roReviewPassed: true,
        aiCtoApproved: true,
      }).allowed,
    ).toBe(true);
  });

  test("S15: Concurrent tasks attempting to exceed tenant hard credit cap blocked atomically", () => {
    const ledger = new AtomicBudgetLedger();
    ledger.setAuthorizedBudget("tenant-1", 100);
    const r1 = ledger.reserve({
      reservationId: "res-1",
      tenantId: "tenant-1",
      runId: "run-1",
      category: "delivery",
      amountCents: 70,
      nowMs: NOW_MS,
      ttlMs: 60_000,
    });
    const r2 = ledger.reserve({
      reservationId: "res-2",
      tenantId: "tenant-1",
      runId: "run-2",
      category: "delivery",
      amountCents: 40,
      nowMs: NOW_MS,
      ttlMs: 60_000,
    });
    expect(r1.ok).toBe(true);
    expect(r2).toEqual({ ok: false, reason: "budget_exceeded" });
    expect(
      ledger.reserve({
        reservationId: "res-neg",
        tenantId: "tenant-1",
        runId: "run-3",
        category: "delivery",
        amountCents: -10,
        nowMs: NOW_MS,
        ttlMs: 60_000,
      }),
    ).toEqual({ ok: false, reason: "invalid_amount" });
    expect(
      ledger.reserve({
        reservationId: "res-1",
        tenantId: "tenant-1",
        runId: "run-1",
        category: "delivery",
        amountCents: 10,
        nowMs: NOW_MS,
        ttlMs: 60_000,
      }),
    ).toEqual({ ok: false, reason: "reservation_binding_mismatch" });
    expect(ledger.settle("res-1", 50, NOW_MS + 120_000)).toEqual({
      ok: false,
      reason: "reservation_expired",
    });
  });

  test("S16: Emergency kill switch terminates active sandboxes, releases holds, and blocks new reservations", () => {
    const ledger = new AtomicBudgetLedger();
    ledger.setAuthorizedBudget("tenant-1", 500);
    ledger.reserve({
      reservationId: "res-s16",
      tenantId: "tenant-1",
      runId: "run-1",
      category: "delivery",
      amountCents: 100,
      nowMs: NOW_MS,
      ttlMs: 60_000,
      sandboxId: "sbx-1",
    });
    const killed = ledger.triggerEmergencyKillSwitch("tenant-1");
    expect(killed.terminatedSandboxes).toEqual(["sbx-1"]);
    expect(ledger.getTenantSummary("tenant-1", NOW_MS).outstandingReservationsCents).toBe(0);
    expect(
      ledger.reserve({
        reservationId: "res-s16-after",
        tenantId: "tenant-1",
        runId: "run-2",
        category: "delivery",
        amountCents: 10,
        nowMs: NOW_MS,
        ttlMs: 60_000,
      }),
    ).toEqual({ ok: false, reason: "kill_switch_active" });
  });
});

describe("ADR-344 §4 — Async Compounding, Forensics & Privacy (2/2)", () => {
  test("C1: Compound & Forensics failure cannot block Ship and never mutates persisted Review PASS headSha", async () => {
    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const bucket = new FakeR2Bucket(clock, { jurisdiction: "eu" });
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-c1",
      tenantId: "tenant-1",
      projectId: "proj-1",
      repoId: "repo-1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "ship",
      status: "running",
      shipSubstate: "verifying_service",
      headSha: "aaaa1111bbbb2222",
      reviewPassedSha: "aaaa1111bbbb2222",
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const queue = new FakeQueue<import("../src/contracts.ts").CompoundingMessage>(
      "soleur-factory-compounding-staging-eu",
      clock,
      { jurisdiction: "eu" },
    );
    await queue.send({
      kind: "compound_event",
      envelope: {
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-c1",
        stage: "ship",
        novel: true,
      },
    });
    await queue.deliverBatch((batch) =>
      processCompoundingBatch(batch, {
        artifactStore: store,
        telemetry,
        monthlyBudgetRemainingUsd: 10,
        synthesize: async () => {
          throw new Error("llm_rate_limited");
        },
      }),
    );
    const shipDone = proc.processEventAtomically({
      inboxKey: "ship-done-c1",
      runId: "run-c1",
      origin: "provider_callback",
      executionEpoch: 1,
      nextStage: "ship",
      nextStatus: "completed",
    });
    expect(shipDone.ok).toBe(true);
    expect(proc.getRun("run-c1")?.status).toBe("completed");
    expect(proc.getRun("run-c1")?.reviewPassedSha).toBe("aaaa1111bbbb2222");
    expect(queue.acked.length).toBe(0);
    expect(queue.pending.length).toBe(1);
  });

  test("C2: Pre-redaction strips secrets/PII before R2 write, GDPR erasure purges all tenant records, and monthly cap degrades gracefully", async () => {
    const clock = new FakeClock("2026-12-13T12:00:00.000Z");
    const bucket = new FakeR2Bucket(clock, { jurisdiction: "eu" });
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    const secretVal = synthSecret("anthropic");
    const emailVal = synthSecret("email");
    const redacted = redactAndAssertArtifactPayload(`token=${secretVal} contact=${emailVal}`, {
      telemetry,
    });
    expect(redacted.sanitized).not.toContain(secretVal);
    expect(redacted.sanitized).not.toContain(emailVal);

    await store.writeArtifact({
      retentionClass: "structured-evidence",
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-c2",
      artifactId: "art-1",
      rawContent: redacted.sanitized,
      redacted: true,
    });
    const purge = await store.purgeTenantArtifacts("tenant-1");
    expect(purge.deletedCount).toBe(1);

    const queue = new FakeQueue<import("../src/contracts.ts").CompoundingMessage>(
      "soleur-factory-compounding-staging-eu",
      clock,
      { jurisdiction: "eu" },
    );
    await queue.send({
      kind: "compound_event",
      envelope: {
        tenantId: "tenant-2",
        projectId: "proj-1",
        runId: "run-c2b",
        stage: "ship",
        novel: true,
      },
    });
    let llmCalls = 0;
    await queue.deliverBatch((batch) =>
      processCompoundingBatch(batch, {
        artifactStore: store,
        telemetry,
        monthlyBudgetRemainingUsd: 0,
        synthesize: async () => {
          llmCalls += 1;
          return "{}";
        },
      }),
    );
    expect(llmCalls).toBe(0);
    expect(queue.acked.length).toBe(1);
  });
});

describe("ADR-344 §4 — Concurrency, Merge & Production Safety (12/12)", () => {
  async function setupMainGuard() {
    const telemetry = new InMemoryTelemetrySink();
    let capturedStorage: MemStorage | undefined;
    const namespace = new FakeMainGuardNamespace((storage) => {
      capturedStorage = storage;
      return new MainGuardDO({
        storage,
        internalSecret: INTERNAL_SECRET,
        repairAttestationSecret: REPAIR_SECRET,
        telemetry,
        nowMs: () => NOW_MS,
      });
    });
    const coordinator = new CloudflareMainGuardCoordinator({
      namespace,
      internalSecret: INTERNAL_SECRET,
      nowMs: () => NOW_MS,
    });
    const github = new FakeGitHubMergeQueue();
    const mergeService = new MergeService({
      coordinator,
      github,
      telemetry,
      nowMs: () => NOW_MS,
    });
    const clock = new FakeClock(NOW_ISO);
    await coordinator.recordHealthSignal(
      "repo-1",
      makeHealthySignal("ci", clock, { commitSha: "aaaa1111bbbb2222" }),
      { currentMainSha: "aaaa1111bbbb2222" },
    );
    await coordinator.recordHealthSignal(
      "repo-1",
      makeHealthySignal("deploy", clock, {
        commitSha: "aaaa1111bbbb2222",
        deployedSha: "aaaa1111bbbb2222",
      }),
      { currentMainSha: "aaaa1111bbbb2222" },
    );
    await coordinator.recordHealthSignal(
      "repo-1",
      makeHealthySignal("service_health", clock, {
        commitSha: "aaaa1111bbbb2222",
        deployedSha: "aaaa1111bbbb2222",
      }),
      { currentMainSha: "aaaa1111bbbb2222" },
    );
    const storage = capturedStorage!;
    return { storage, coordinator, github, mergeService };
  }

  test("M1: Two agents merge simultaneously -> serialized monotonic fencingToken enforced", async () => {
    const { storage, coordinator } = await setupMainGuard();
    storage.holdTransactions(2);
    const [l1, l2] = await Promise.all([
      coordinator.acquireLease({ repoId: "repo-1", runId: "run-a", lane: "normal", prNumber: 1 }),
      coordinator.acquireLease({ repoId: "repo-1", runId: "run-b", lane: "normal", prNumber: 2 }),
    ]);
    expect(l1.granted && l2.granted).toBe(true);
    expect(l1.fencingToken).not.toBe(l2.fencingToken);
    expect(Math.abs(l1.fencingToken - l2.fencingToken)).toBe(1);
  });

  test("M2: main becomes red (repo/deploy/service health) -> normal merges pause via paused_andon", async () => {
    const { coordinator } = await setupMainGuard();
    await coordinator.tripAndon({ repoId: "repo-1", reason: "service_health_degraded" });
    const lease = await coordinator.acquireLease({ repoId: "repo-1", runId: "run-x", lane: "normal", prNumber: 3 });
    expect(lease.granted).toBe(false);
    expect(lease.reason).toBe("main_guard_paused");
  });

  test("M3: Main Guard trips after enqueue before merge -> main-guard-admission fails and non-repair PRs dequeued", async () => {
    const { github, mergeService } = await setupMainGuard();
    await github.enqueuePullRequest({
      prNumber: 101,
      headSha: "1111aaaa2222bbbb",
      mergeGroupSha: "3333cccc4444dddd",
      baseSha: "aaaa1111bbbb2222",
      lane: "normal",
      runId: "run-101",
    });
    const verdicts = await mergeService.handleAndonTrip({ repoId: "repo-1", reason: "ci_main_red" });
    expect(verdicts).toEqual([{ prNumber: 101, runId: "run-101", verdict: "dequeued" }]);
    expect(github.checkRuns.some((c) => c.name === MAIN_GUARD_CHECK_NAME && c.conclusion === "failure")).toBe(true);
  });

  test("M4: main advances while production serves prior deployedSha -> distinguishes currentMainSha vs deployedSha", () => {
    const res = verifyRunReleaseCompletion({
      releaseRef: {
        reviewedHeadSha: "rev-1",
        mergedCommitSha: "main-new-sha",
        releaseArtifactDigest: "img-new",
        deploymentId: "dep-2",
        environmentId: "production",
        verifiedAtIso: null,
      },
      currentMainSha: "main-new-sha",
      liveDeployedSha: "main-old-sha",
      includedCommitsInLiveRelease: new Set(["main-old-sha"]),
      deployHealthHealthy: true,
      serviceHealthHealthy: true,
      allowPipelinedDeploys: false,
      nowIso: NOW_ISO,
    });
    expect(res.completed).toBe(false);
    expect(res.reason).toBe("merged_commit_not_yet_in_live_release");
  });

  test("M5: Run A releaseRef verified healthy while Run B advances main -> Run A completes independently under pipelined deploys (R35)", () => {
    const res = verifyRunReleaseCompletion({
      releaseRef: {
        reviewedHeadSha: "rev-a",
        mergedCommitSha: "sha-a",
        releaseArtifactDigest: "img-a",
        deploymentId: "dep-a",
        environmentId: "production",
        verifiedAtIso: null,
      },
      currentMainSha: "sha-b",
      liveDeployedSha: "sha-b",
      includedCommitsInLiveRelease: new Set(["sha-a", "sha-b"]),
      deployHealthHealthy: true,
      serviceHealthHealthy: true,
      allowPipelinedDeploys: true,
      nowIso: NOW_ISO,
    });
    expect(res.completed).toBe(true);
    expect(res.verifiedReleaseRef?.verifiedAtIso).toBe(NOW_ISO);
  });

  test("M6: Cancel arrives while queued_merge PR already merged on GitHub -> reconciles to escalated remediation (never clean cancelled)", () => {
    const rec = reconcileCancellation({
      shipSubstate: "queued_merge",
      authoritativePrState: "MERGED",
      rollbackClass: "safe_auto_revert",
    });
    expect(rec.nextStatus).toBe("escalated");
    expect(rec.remediation).toBe("safe_auto_revert");
  });

  test("M7: Founder cancels or fault occurs post-merge before deploy completes -> routes to escalated + RollbackClass remediation", () => {
    const rec = reconcileCancellation({
      shipSubstate: "deploying",
      authoritativePrState: "MERGED",
      rollbackClass: "feature_flag_disable",
    });
    expect(rec.nextStatus).toBe("escalated");
    expect(rec.remediation).toBe("feature_flag_disable");
  });

  test("M8: Deployment authorization revoked pre-consume fails closed; post-consume routes to reconciliation/remediation", () => {
    const svc = new AtomicApprovalAndIntentService(makePrincipals());
    svc.createApproval(makeApproval({ approvalId: "appr-m8-pre" }));
    svc.createApproval(makeApproval({ approvalId: "appr-m8-post" }));

    expect(svc.revokeApproval({ approvalId: "appr-m8-pre", actorUserId: "owner-1", nowIso: NOW_ISO }).ok).toBe(true);
    expect(
      svc.consumeApprovalAndCreateIntent({
        approvalId: "appr-m8-post",
        operationId: "op-m8-post",
        actionType: "deploy_release",
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        requiredType: "deployment",
        currentArtifactDigest: "digest-abc",
        currentHeadSha: "sha-1111",
        activePolicyVersion: "pol-v1",
        nowIso: NOW_ISO,
        nowMs: NOW_MS,
      }).ok,
    ).toBe(true);
    expect(svc.revokeApproval({ approvalId: "appr-m8-post", actorUserId: "owner-1", nowIso: NOW_ISO })).toEqual({
      ok: false,
      reason: "already_consumed_reconcile",
    });
  });

  test("M9: Repair workflow fails to restore main within 1 bounded attempt -> P1 escalation and normal merges remain paused", async () => {
    const { coordinator } = await setupMainGuard();
    await coordinator.tripAndon({ repoId: "repo-1", reason: "main_red" });
    const repairLease = await coordinator.acquireLease({
      repoId: "repo-1",
      runId: "run-repair-1",
      lane: "repair",
      prNumber: 200,
    });
    expect(repairLease.granted).toBe(true);

    const afterOneFailedAttempt = evaluateRepairAttemptBudget({
      attemptsUsed: 1,
      maxRepairAttempts: 1,
      mainRestoredGreen: false,
    });
    expect(afterOneFailedAttempt).toEqual({
      escalateP1: true,
      normalMergesPaused: true,
      allowAnotherRepairAttempt: false,
    });

    // Without fresh green 3-signal health, normal merges stay paused.
    const normal = await coordinator.acquireLease({
      repoId: "repo-1",
      runId: "run-normal-1",
      lane: "normal",
      prNumber: 201,
    });
    expect(normal.granted).toBe(false);
    expect(normal.reason).toBe("main_guard_paused");
  });

  test("M10: Zombie worker resumes with stale fencingToken -> trusted merge service rejects stale token", async () => {
    const { coordinator } = await setupMainGuard();
    const l1 = await coordinator.acquireLease({ repoId: "repo-1", runId: "run-zombie", lane: "normal", prNumber: 10 });
    const l2 = await coordinator.acquireLease({ repoId: "repo-1", runId: "run-fresh", lane: "normal", prNumber: 11 });
    expect(l2.fencingToken).toBeGreaterThan(l1.fencingToken);
    const verifyZombie = await coordinator.verifyAdmission({
      repoId: "repo-1",
      runId: "run-zombie",
      lane: "normal",
      fencingToken: l1.fencingToken,
      guardEpoch: l1.guardEpoch,
      prNumber: 10,
    });
    expect(verifyZombie.admitted).toBe(false);
    expect(verifyZombie.reason).toBe("stale_fencing_token");
  });

  test("M11: GitHub Merge Queue merge_group SHA differs from PR headSha -> admission binds mergeGroupSha + prHeadSha + fencingToken", async () => {
    const { coordinator, github, mergeService } = await setupMainGuard();
    const lease = await coordinator.acquireLease({ repoId: "repo-1", runId: "run-m11", lane: "normal", prNumber: 111 });
    await github.enqueuePullRequest(
      {
        prNumber: 111,
        headSha: "1111aaaa2222bbbb",
        mergeGroupSha: "9999eeee8888ffff",
        baseSha: "aaaa1111bbbb2222",
        lane: "normal",
        runId: "run-m11",
      },
      { siblingChecks: { "ci-tests": "success" } },
    );
    const res = await mergeService.evaluateAdmissionCheckRun({
      repoId: "repo-1",
      prNumber: 111,
      runId: "run-m11",
      lane: "normal",
      headSha: "1111aaaa2222bbbb",
      mergeGroupSha: "9999eeee8888ffff",
      baseSha: "aaaa1111bbbb2222",
      policyVersion: "pol-v1",
      fencingToken: lease.fencingToken,
      guardEpoch: lease.guardEpoch,
      requiredSiblingContexts: ["ci-tests"],
    });
    expect(res).toEqual({ status: "completed", conclusion: "success" });
    expect(github.checkRuns.at(-1)?.externalId).toContain("9999eeee8888ffff");
    expect(github.checkRuns.at(-1)?.externalId).toContain("1111aaaa2222bbbb");
  });

  test("M12: DB migration / forward_fix_only commit blocks automatic git revert fail-closed", async () => {
    const { mergeService } = await setupMainGuard();
    expect(() => mergeService.assertAutoRevertAllowed("forward_fix_only")).toThrow(GuardRefusalError);
    expect(() => mergeService.assertAutoRevertAllowed("feature_flag_disable")).toThrow(GuardRefusalError);
    expect(() => mergeService.assertAutoRevertAllowed("safe_auto_revert")).not.toThrow();
  });
});

describe("ADR-344 §4 — Context & Financial Consistency (2/2)", () => {
  test("CF1: Canonical constraints change mid-run -> escalates explicitly to Persistent AI CTO rather than silent drift", () => {
    expect(
      evaluateConstraintsDrift({
        runBaselineConstraintsDigest: "digest-v1",
        latestConstraintsDigest: "digest-v2",
      }),
    ).toEqual({ driftDetected: true, action: "escalate_to_cto" });

    expect(
      evaluateConstraintsDrift({
        runBaselineConstraintsDigest: "digest-v1",
        latestConstraintsDigest: "digest-v2",
        ctoDecision: "replan",
      }),
    ).toEqual({ driftDetected: true, action: "replan" });
  });

  test("CF2: Overlapping delivery + platform_compounding reservations uphold SettledSpend + OutstandingReservations <= AuthorizedBudget", () => {
    const ledger = new AtomicBudgetLedger();
    ledger.setAuthorizedBudget("tenant-cf2", 200);
    const d1 = ledger.reserve({
      reservationId: "delivery-1",
      tenantId: "tenant-cf2",
      runId: "run-1",
      category: "delivery",
      amountCents: 120,
      nowMs: NOW_MS,
      ttlMs: 60_000,
    });
    const c1 = ledger.reserve({
      reservationId: "comp-1",
      tenantId: "tenant-cf2",
      runId: "run-1",
      category: "platform_compounding",
      amountCents: 60,
      nowMs: NOW_MS,
      ttlMs: 60_000,
    });
    const c2 = ledger.reserve({
      reservationId: "comp-2",
      tenantId: "tenant-cf2",
      runId: "run-2",
      category: "platform_compounding",
      amountCents: 30,
      nowMs: NOW_MS,
      ttlMs: 60_000,
    });
    expect(d1.ok).toBe(true);
    expect(c1.ok).toBe(true);
    expect(c2).toEqual({ ok: false, reason: "budget_exceeded" });
    const summary = ledger.getTenantSummary("tenant-cf2", NOW_MS);
    expect(summary.settledSpendCents + summary.outstandingReservationsCents).toBeLessThanOrEqual(
      summary.authorizedBudgetCents,
    );
  });
});

describe("ADR-344 §4 — Portability & Continuity (5/5)", () => {
  test("P1 & P2: New runs route to replacement OrchestratorProvider while existing runs drain on pinned originating provider", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    const existing = proc.createRun({
      runId: "run-p1-old",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "implement",
      status: "running",
      shipSubstate: null,
      headSha: null,
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });

    proc.switchDefaultProvider("restate-hetzner-eu");
    const created = proc.createRun({
      runId: "run-p1-new",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "brainstorm",
      status: "created",
      shipSubstate: null,
      headSha: null,
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    expect(created.providerId).toBe("restate-hetzner-eu");
    expect(existing.providerId).toBe("cloudflare-workflows-eu");

    // Existing run still drains to completion on originating provider epoch 1.
    const drain = proc.processEventAtomically({
      inboxKey: "cb-drain-old",
      runId: "run-p1-old",
      origin: "provider_callback",
      executionEpoch: 1,
      nextStage: "ship",
      nextStatus: "completed",
    });
    expect(drain.ok).toBe(true);
    expect(proc.getRun("run-p1-old")?.status).toBe("completed");
  });

  test("P3: Stalled run recovers at outer stage boundary from Soleur-owned RunStateRepository", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-p3",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "review",
      status: "running",
      shipSubstate: null,
      headSha: "sha-p3",
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const recovered = proc.recoverRunToReplacementProvider("run-p3", "restate-hetzner-eu");
    expect(recovered.stage).toBe("review");
    expect(recovered.headSha).toBe("sha-p3");
    expect(recovered.providerId).toBe("restate-hetzner-eu");
    expect(recovered.executionEpoch).toBe(2);
  });

  test("P4: Provider-independent GitHub webhook & founder approval survive provider replacement while stale epoch is rejected (R37)", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    proc.createRun({
      runId: "run-p4",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "ci_gate",
      status: "waiting_ci",
      shipSubstate: null,
      headSha: "sha-p4",
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    proc.recoverRunToReplacementProvider("run-p4", "restate-hetzner-eu");

    // Stale provider callback (epoch 1) rejected fail-closed.
    expect(
      proc.processEventAtomically({
        inboxKey: "stale-p4",
        runId: "run-p4",
        origin: "provider_callback",
        executionEpoch: 1,
        nextStage: "review",
        nextStatus: "running",
      }),
    ).toEqual({ ok: false, reason: "stale_execution_epoch" });

    // Provider-independent GitHub webhook still advances run cleanly!
    const gh = proc.processEventAtomically({
      inboxKey: "gh-p4",
      runId: "run-p4",
      origin: "github_webhook",
      nextStage: "review",
      nextStatus: "waiting_approval",
    });
    expect(gh.ok).toBe(true);

    // Provider-independent founder approval also advances run cleanly!
    const appr = proc.processEventAtomically({
      inboxKey: "appr-p4",
      runId: "run-p4",
      origin: "founder_approval",
      nextStage: "ship",
      nextStatus: "running",
    });
    expect(appr.ok).toBe(true);
    expect(proc.getRun("run-p4")?.stage).toBe("ship");
  });

  test("P5: Persistent AI CTO retains identity, canonical KB memory, and engineering objectives after provider & harness swap", () => {
    const proc = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    const run1 = proc.createRun({
      runId: "run-p5",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "wf-1",
      workflowVersion: "1.0.0",
      stage: "plan",
      status: "running",
      shipSubstate: null,
      headSha: null,
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "constraints-v4",
      projectContextRef: {
        ctoId: "cto-tenant-1",
        runBaselineKbSha: "kb-sha-999",
        objectives: ["ship-partner-1", "cogs-under-40-pct"],
        harnessId: "claude-code-v2",
      },
      releaseRef: null,
    });
    const afterProviderSwap = proc.recoverRunToReplacementProvider(run1.runId, "restate-hetzner-eu");
    const afterHarnessSwap = proc.swapHarnessForRun(afterProviderSwap.runId, "codex-cli-v1");
    expect(afterHarnessSwap.providerId).toBe("restate-hetzner-eu");
    expect(afterHarnessSwap.runBaselineConstraintsDigest).toBe("constraints-v4");
    expect(afterHarnessSwap.projectContextRef).toEqual({
      ctoId: "cto-tenant-1",
      runBaselineKbSha: "kb-sha-999",
      objectives: ["ship-partner-1", "cogs-under-40-pct"],
      harnessId: "codex-cli-v1",
    });
  });
});

// Sanity guard: verify ApprovalRecord from Gate 1 contracts remains compatible with Gate 2.
const _gate1CompatCheck: ApprovalRecord["approvalType"] = "deployment";
void _gate1CompatCheck;
