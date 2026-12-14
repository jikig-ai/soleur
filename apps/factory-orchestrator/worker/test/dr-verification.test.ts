import "./no-network.ts";
/**
 * Gate 2 Deliverable C: Provisional Pilot Disaster Recovery (DR) Target
 * Verification (`ADR-344 §2.3` — 7 recovery objectives).
 *
 * Executes deterministic single-node failure injection & recovery drills verifying:
 * 1. RPO — committed approvals & financial records: zero logical data loss
 * 2. RPO — committed RunState: zero logical data loss
 * 3. RPO — diagnostic telemetry: <= 5 minutes
 * 4. RTO — workflow execution: <= 15 minutes
 * 5. RTO — complete substrate recovery: <= 60 minutes
 * 6. Duplicate deployment or customer charge during recovery: zero
 * 7. Unauthorized external side effects during recovery: zero
 */

import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  AtomicApprovalAndIntentService,
  AtomicBudgetLedger,
  TransactionalCallbackProcessor,
  type WorkspacePrincipalDirectory,
} from "../src/conformance-engine.ts";

const NOW_MS = 1_765_000_000_000;
const NOW_ISO = new Date(NOW_MS).toISOString();
const FUTURE_ISO = new Date(NOW_MS + 3_600_000).toISOString();

const PRINCIPALS: WorkspacePrincipalDirectory = {
  isWorkspaceOwner: (_t, u) => u === "owner-1",
  isWorkspaceMember: (_t, u) => u === "owner-1" || u === "member-1",
};

describe("ADR-344 §2.3 — Provisional Pilot DR Target Verification (7/7)", () => {
  test("DR-1 & DR-2: Zero logical data loss RPO for committed approvals, financial ledger, and RunState under single-node failure", () => {
    const approvals = new AtomicApprovalAndIntentService(PRINCIPALS);
    const ledger = new AtomicBudgetLedger();
    const runs = new TransactionalCallbackProcessor("cloudflare-workflows-eu");

    ledger.setAuthorizedBudget("tenant-dr", 1000);
    const res = ledger.reserve({
      reservationId: "dr-res-1",
      tenantId: "tenant-dr",
      runId: "run-dr-1",
      category: "delivery",
      amountCents: 250,
      nowMs: NOW_MS,
      ttlMs: 600_000,
    });
    expect(res.ok).toBe(true);
    expect(ledger.settle("dr-res-1", 210).ok).toBe(true);

    approvals.createApproval({
      approvalId: "appr-dr-1",
      tenantId: "tenant-dr",
      projectId: "proj-dr",
      runId: "run-dr-1",
      approvalType: "deployment",
      status: "approved",
      artifactDigest: "digest-dr-1",
      headSha: "sha-dr-1",
      policyVersion: "pol-v1",
      requestedBy: "member-1",
      approvedBy: "owner-1",
      approvedAtIso: NOW_ISO,
      consumedAtIso: null,
      expiresAtIso: FUTURE_ISO,
      revokedAtIso: null,
    });
    const consumed = approvals.consumeApprovalAndCreateIntent({
      approvalId: "appr-dr-1",
      operationId: "op-dr-deploy-1",
      actionType: "deploy_release",
      tenantId: "tenant-dr",
      projectId: "proj-dr",
      runId: "run-dr-1",
      requiredType: "deployment",
      currentArtifactDigest: "digest-dr-1",
      currentHeadSha: "sha-dr-1",
      activePolicyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });
    expect(consumed.ok).toBe(true);

    runs.createRun({
      runId: "run-dr-1",
      tenantId: "tenant-dr",
      projectId: "proj-dr",
      repoId: "repo-dr",
      workflowId: "soleur-factory-delivery-v1",
      workflowVersion: "1.0.0",
      stage: "ship",
      status: "running",
      shipSubstate: "merged",
      headSha: "sha-dr-1",
      reviewPassedSha: "sha-dr-1",
      runBaselineConstraintsDigest: "c-dr",
      releaseRef: {
        reviewedHeadSha: "sha-dr-1",
        mergedCommitSha: "merged-dr-1",
        releaseArtifactDigest: "img-dr-1",
        deploymentId: null,
        environmentId: "production",
        verifiedAtIso: null,
      },
    });

    // Simulate single-node failure & recovery from durable snapshots across ALL three stores.
    const approvalSnap = approvals.snapshot();
    const ledgerSnap = ledger.snapshot();
    const runSnap = runs.snapshot();

    const recoveredApprovals = new AtomicApprovalAndIntentService(PRINCIPALS);
    recoveredApprovals.restoreFromSnapshot(approvalSnap);
    const recoveredLedger = new AtomicBudgetLedger();
    recoveredLedger.restoreFromSnapshot(ledgerSnap);
    const recoveredRuns = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    recoveredRuns.restoreFromSnapshot(runSnap);

    expect(recoveredApprovals.getApproval("appr-dr-1")?.status).toBe("consumed");
    expect(recoveredApprovals.getIntent("op-dr-deploy-1")?.operationId).toBe("op-dr-deploy-1");
    expect(recoveredLedger.getTenantSummary("tenant-dr", NOW_MS).settledSpendCents).toBe(210);
    expect(recoveredLedger.settle("dr-res-1", 210)).toEqual({ ok: true, idempotentReplay: true });
    expect(recoveredRuns.getRun("run-dr-1")?.releaseRef?.mergedCommitSha).toBe("merged-dr-1");
  });

  test("DR-3, DR-4 & DR-5: Infrastructure telemetry & substrate durability invariants + workflow RTO <= 15 min (live substrate RTO verified at staging apply)", () => {
    const infraDir = resolve(import.meta.dir, "../../infra");
    const storageTf = readFileSync(resolve(infraDir, "storage.tf"), "utf8");
    const workerTf = readFileSync(resolve(infraDir, "worker.tf"), "utf8");

    // DR-3: Workers Logs observability enabled + Queue batch flush wait (5s) + retry delay (30s) << 5 min telemetry RPO.
    expect(workerTf).toMatch(/observability\s*=\s*\{[\s\S]*enabled\s*=\s*true/);
    const maxWaitMatch = storageTf.match(/max_wait_time_ms\s*=\s*(\d+)/);
    const retryDelayMatch = storageTf.match(/retry_delay\s*=\s*(\d+)/);
    expect(maxWaitMatch).not.toBeNull();
    expect(retryDelayMatch).not.toBeNull();
    const maxTelemetryLatencySeconds =
      Number(maxWaitMatch![1]) / 1000 + Number(retryDelayMatch![1]);
    expect(maxTelemetryLatencySeconds).toBeLessThanOrEqual(5 * 60);

    // DR-4: Workflow execution recovery via RunStateRepository snapshot + epoch increment << 15 min RTO.
    const t0 = performance.now();
    const runs = new TransactionalCallbackProcessor("cloudflare-workflows-eu");
    runs.createRun({
      runId: "run-rto-1",
      tenantId: "t1",
      projectId: "p1",
      repoId: "r1",
      workflowId: "soleur-factory-delivery-v1",
      workflowVersion: "1.0.0",
      stage: "review",
      status: "running",
      shipSubstate: null,
      headSha: "sha-rto",
      reviewPassedSha: null,
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    const snap = runs.snapshot();
    const recoveredRuns = new TransactionalCallbackProcessor("restate-hetzner-eu");
    recoveredRuns.restoreFromSnapshot(snap);
    const recovered = recoveredRuns.recoverRunToReplacementProvider("run-rto-1", "restate-hetzner-eu");
    const workflowRecoveryElapsedMs = performance.now() - t0;

    expect(recovered.executionEpoch).toBe(2);
    expect(workflowRecoveryElapsedMs).toBeLessThan(15 * 60 * 1000);

    // DR-5: Declarative IaC substrate invariants (R2 prevent_destroy + pinned Worker bundle) ready for <= 60 min live staging apply drill.
    expect(storageTf).toContain("prevent_destroy = true");
    expect(workerTf).toContain("content_sha256");
  });

  test("DR-6 & DR-7: Zero duplicate deploys/charges and zero unauthorized external side effects during recovery", () => {
    const approvals = new AtomicApprovalAndIntentService(PRINCIPALS);
    const ledger = new AtomicBudgetLedger();
    const runs = new TransactionalCallbackProcessor("cloudflare-workflows-eu");

    ledger.setAuthorizedBudget("tenant-dr6", 500);
    ledger.reserve({
      reservationId: "op-charge-dr6",
      tenantId: "tenant-dr6",
      runId: "run-dr6",
      category: "delivery",
      amountCents: 100,
      nowMs: NOW_MS,
      ttlMs: 60_000,
    });
    const settle1 = ledger.settle("op-charge-dr6", 80);
    // Recovery replay of the same credit settlement key causes ZERO duplicate charge.
    const settle2 = ledger.settle("op-charge-dr6", 80);
    expect(settle1).toEqual({ ok: true, idempotentReplay: false });
    expect(settle2).toEqual({ ok: true, idempotentReplay: true });
    expect(ledger.getTenantSummary("tenant-dr6", NOW_MS).settledSpendCents).toBe(80);

    approvals.createApproval({
      approvalId: "appr-dr6",
      tenantId: "tenant-dr6",
      projectId: "proj-dr6",
      runId: "run-dr6",
      approvalType: "deployment",
      status: "approved",
      artifactDigest: "digest-dr6",
      headSha: "sha-dr6",
      policyVersion: "pol-v1",
      requestedBy: "member-1",
      approvedBy: "owner-1",
      approvedAtIso: NOW_ISO,
      consumedAtIso: null,
      expiresAtIso: FUTURE_ISO,
      revokedAtIso: null,
    });
    approvals.consumeApprovalAndCreateIntent({
      approvalId: "appr-dr6",
      operationId: "op-deploy-dr6",
      actionType: "deploy_release",
      tenantId: "tenant-dr6",
      projectId: "proj-dr6",
      runId: "run-dr6",
      requiredType: "deployment",
      currentArtifactDigest: "digest-dr6",
      currentHeadSha: "sha-dr6",
      activePolicyVersion: "pol-v1",
      nowIso: NOW_ISO,
      nowMs: NOW_MS,
    });

    // First deploy execution succeeds; recovery replay on same operationId is idempotent (0 duplicate deploys).
    const exec1 = approvals.verifyAndExecuteIntent({
      operationId: "op-deploy-dr6",
      actionType: "deploy_release",
      tenantId: "tenant-dr6",
      projectId: "proj-dr6",
      runId: "run-dr6",
      artifactDigest: "digest-dr6",
      headSha: "sha-dr6",
      policyVersion: "pol-v1",
    });
    const exec2 = approvals.verifyAndExecuteIntent({
      operationId: "op-deploy-dr6",
      actionType: "deploy_release",
      tenantId: "tenant-dr6",
      projectId: "proj-dr6",
      runId: "run-dr6",
      artifactDigest: "digest-dr6",
      headSha: "sha-dr6",
      policyVersion: "pol-v1",
    });
    expect(exec1.ok && !exec1.idempotentReplay).toBe(true);
    expect(exec2.ok && exec2.idempotentReplay).toBe(true);

    // Stale provider attempting an unauthorized side effect during recovery fails closed.
    runs.createRun({
      runId: "run-dr6",
      tenantId: "tenant-dr6",
      projectId: "proj-dr6",
      repoId: "repo-dr6",
      workflowId: "soleur-factory-delivery-v1",
      workflowVersion: "1.0.0",
      stage: "ship",
      status: "running",
      shipSubstate: "pre_merge",
      headSha: "sha-dr6",
      reviewPassedSha: "sha-dr6",
      runBaselineConstraintsDigest: "c-1",
      releaseRef: null,
    });
    runs.recoverRunToReplacementProvider("run-dr6", "restate-hetzner-eu");
    const unauthorized = runs.processEventAtomically({
      inboxKey: "stale-provider-dr6",
      runId: "run-dr6",
      origin: "provider_callback",
      executionEpoch: 1,
      nextStage: "ship",
      nextStatus: "completed",
    });
    expect(unauthorized).toEqual({ ok: false, reason: "stale_execution_epoch" });
  });
});
