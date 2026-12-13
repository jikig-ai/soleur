/**
 * Gate 1 Ask #2b: Sole Soleur-controlled MergeService (DIP over provider-agnostic
 * `RepositoryCoordinator`, zero Cloudflare runtime types).
 *
 * Implements CTO Ruling T3 two-tier risk-based merge admission:
 * - Tier 1: GitHub Merge Queue + required `main-guard-admission` Check Run with
 *   advisory-safe last-check latch, fail-closed unqueued-PR guard, live coordinator
 *   re-verification right before posting `success`, active Andon fail-and-`dequeuePullRequest`
 *   preserving unexpired signed `repair_lane`, and `LOCKED`-window post-merge reconciliation.
 * - Tier 2: Direct-merge with fail-closed effective `/rules/branches/{branch}`
 *   `merge_queue` preflight refusal, plus serialized-MQ fallback requiring
 *   `mergeQueueActive === true && maxEntriesToBuild === 1 && maxEntriesToMerge === 1` +
 *   unexpired, unrevoked, SHA-bound `ADR-309` `deployment` approval.
 */

import {
  GuardRefusalError,
  isTimestampExpiredOrInvalid,
  type ApprovalRecord,
  type AuthorizationLane,
  type GuardRefusalReason,
  type HealthSignal,
  type RepositoryCoordinator,
  type RollbackClass,
  type TelemetrySink,
} from "./contracts.ts";

export const MAIN_GUARD_CHECK_NAME = "main-guard-admission";

export interface CheckRunPayload {
  readonly headSha: string;
  readonly name: string;
  readonly status: "queued" | "in_progress" | "completed";
  readonly conclusion?: "success" | "failure" | "cancelled";
  readonly externalId: string;
  readonly summary: string;
}

export interface QueuedPrInfo {
  readonly prNumber: number;
  readonly headSha: string;
  readonly mergeGroupSha: string;
  readonly baseSha: string;
  readonly lane: AuthorizationLane;
  readonly runId: string;
}

export interface GitHubMergeQueuePort {
  getBranchRules(
    repoId: string,
    branch: string,
  ): Promise<{
    readonly mergeQueueActive: boolean;
    readonly maxEntriesToBuild: number;
    readonly maxEntriesToMerge: number;
  }>;
  createOrUpdateCheckRun(record: CheckRunPayload): Promise<void>;
  getMergeGroupChecks(
    prNumber: number,
  ): Promise<Readonly<Record<string, "queued" | "in_progress" | "success" | "failure">>>;
  enqueuePullRequest(
    pr: QueuedPrInfo,
    opts?: { readonly jump?: boolean },
  ): Promise<void>;
  listQueuedPullRequests(): Promise<ReadonlyArray<QueuedPrInfo>>;
  dequeuePullRequest(
    prNumber: number,
  ): Promise<{ readonly ok: true } | { readonly ok: false; readonly status: number; readonly message: string }>;
  getPullRequestState(prNumber: number): Promise<{
    readonly state: "OPEN" | "MERGED" | "CLOSED";
    readonly mergeable: "MERGEABLE" | "CONFLICTING" | "UNKNOWN";
  }>;
  mergePullRequest(input: {
    readonly prNumber: number;
    readonly expectedHeadOid: string;
  }): Promise<{ readonly merged: boolean; readonly mergeSha?: string; readonly error?: string }>;
}

export type AndonReconciliationKind =
  | "dequeued"
  | "merged_in_locked_window_remediate"
  | "already_ejected_rebase_needed"
  | "already_ejected_open"
  | "dequeue_failed_retryable";

export interface AndonReconciliationVerdict {
  readonly prNumber: number;
  readonly runId: string;
  readonly verdict: AndonReconciliationKind;
}

export interface AdmissionCheckResult {
  readonly status: "in_progress" | "completed";
  readonly conclusion?: "success" | "failure";
  readonly reason?: GuardRefusalReason;
}

function assertValidDeploymentApproval(
  approval: ApprovalRecord | undefined,
  reviewPassedSha: string,
  nowMs: number,
  runId?: string,
): ApprovalRecord {
  if (
    approval === undefined ||
    approval.approvalType !== "deployment" ||
    approval.status !== "approved" ||
    approval.revokedAtIso !== null ||
    approval.headSha !== reviewPassedSha ||
    (runId !== undefined && approval.runId !== runId) ||
    isTimestampExpiredOrInvalid(approval.expiresAtIso, nowMs)
  ) {
    throw new GuardRefusalError(
      "tier2_deployment_approval_required",
      403,
      "Tier 2 merge requires a valid, unexpired, SHA-bound ADR-309 deployment approval",
    );
  }
  return approval;
}

export class MergeService {
  private readonly coordinator: RepositoryCoordinator;
  private readonly github: GitHubMergeQueuePort;
  private readonly telemetry: TelemetrySink;
  private readonly nowMs: () => number;

  constructor(deps: {
    readonly coordinator: RepositoryCoordinator;
    readonly github: GitHubMergeQueuePort;
    readonly telemetry: TelemetrySink;
    readonly nowMs?: () => number;
  }) {
    this.coordinator = deps.coordinator;
    this.github = deps.github;
    this.telemetry = deps.telemetry;
    this.nowMs = deps.nowMs ?? (() => Date.now());
  }

  /**
   * Evaluates and updates the Tier 1 `main-guard-admission` Check Run with an
   * advisory-safe last-check latch: fails closed when the PR is not in the active
   * merge queue, waits in `in_progress` while any declared required sibling check
   * is incomplete (ignoring advisory checks), then re-verifies `RepositoryCoordinator`
   * live right before posting `success`.
   */
  async evaluateAdmissionCheckRun(input: {
    readonly repoId: string;
    readonly prNumber: number;
    readonly lane: AuthorizationLane;
    readonly fencingToken: number;
    readonly guardEpoch: number;
    readonly policyVersion: string;
    readonly requiredSiblingContexts: ReadonlyArray<string>;
    readonly runId?: string;
    readonly repairAttestationMac?: string;
  }): Promise<AdmissionCheckResult> {
    const queued = await this.github.listQueuedPullRequests();
    const entry = queued.find((q) => q.prNumber === input.prNumber);
    if (
      entry === undefined ||
      entry.lane !== input.lane ||
      (input.runId !== undefined && entry.runId !== input.runId)
    ) {
      this.telemetry.emit({
        event: "admission_check_entry_missing",
        level: "warning",
        reason: "merge_queue_entry_missing",
        repoId: input.repoId,
        extra: { prNumber: input.prNumber },
      });
      return {
        status: "completed",
        conclusion: "failure",
        reason: "merge_queue_entry_missing",
      };
    }

    const externalId = `${entry.mergeGroupSha}:${entry.baseSha}:${entry.headSha}:${input.policyVersion}:${input.guardEpoch}:${input.fencingToken}`;

    const siblingChecks = await this.github.getMergeGroupChecks(input.prNumber);
    const pendingRequired = input.requiredSiblingContexts.filter(
      (ctx) => siblingChecks[ctx] !== "success",
    );

    if (pendingRequired.length > 0) {
      await this.github.createOrUpdateCheckRun({
        headSha: entry.mergeGroupSha,
        name: MAIN_GUARD_CHECK_NAME,
        status: "in_progress",
        externalId,
        summary: `Last-check latch waiting on required sibling checks: ${pendingRequired.join(", ")}`,
      });
      return { status: "in_progress" };
    }

    // Re-verify live coordinator state right before posting conclusion: "success".
    const admission = await this.coordinator.verifyAdmission({
      repoId: input.repoId,
      lane: input.lane,
      fencingToken: input.fencingToken,
      guardEpoch: input.guardEpoch,
      ...(input.runId !== undefined ? { runId: input.runId } : {}),
      prNumber: input.prNumber,
      ...(input.repairAttestationMac !== undefined
        ? { repairAttestationMac: input.repairAttestationMac }
        : {}),
    });

    if (!admission.admitted) {
      await this.github.createOrUpdateCheckRun({
        headSha: entry.mergeGroupSha,
        name: MAIN_GUARD_CHECK_NAME,
        status: "completed",
        conclusion: "failure",
        externalId,
        summary: `Main Guard admission refused: ${admission.reason ?? "main_guard_paused"}`,
      });
      return {
        status: "completed",
        conclusion: "failure",
        ...(admission.reason !== undefined ? { reason: admission.reason } : {}),
      };
    }

    await this.github.createOrUpdateCheckRun({
      headSha: entry.mergeGroupSha,
      name: MAIN_GUARD_CHECK_NAME,
      status: "completed",
      conclusion: "success",
      externalId,
      summary: `Main Guard admitted (token=${admission.fencingToken}, epoch=${admission.guardEpoch})`,
    });
    return { status: "completed", conclusion: "success" };
  }

  /**
   * Trips the Main Guard Andon cord and actively sweeps ALL queued non-repair PRs
   * (failing `main-guard-admission` + calling `dequeuePullRequest`), preserving only
   * an unexpired signed active `repair_lane` PR and reconciling any `LOCKED`-window race.
   */
  async handleAndonTrip(input: {
    readonly repoId: string;
    readonly reason: string;
    readonly failingSignal?: HealthSignal;
  }): Promise<ReadonlyArray<AndonReconciliationVerdict>> {
    const state = await this.coordinator.tripAndon({
      repoId: input.repoId,
      reason: input.reason,
      ...(input.failingSignal !== undefined ? { failingSignal: input.failingSignal } : {}),
    });

    const nowMs = this.nowMs();
    const queued = await this.github.listQueuedPullRequests();
    const verdicts: AndonReconciliationVerdict[] = [];

    for (const pr of queued) {
      // Preserve only an UNEXPIRED authorized active repair_lane PR so recovery never deadlocks.
      const lease = state.activeRepairLease;
      const isAuthorizedRepair =
        lease !== null &&
        !isTimestampExpiredOrInvalid(lease.expiresAtIso, nowMs) &&
        pr.lane === "repair" &&
        pr.prNumber === lease.prNumber &&
        pr.runId === lease.runId;
      if (isAuthorizedRepair) {
        continue;
      }

      try {
        await this.github.createOrUpdateCheckRun({
          headSha: pr.mergeGroupSha,
          name: MAIN_GUARD_CHECK_NAME,
          status: "completed",
          conclusion: "failure",
          externalId: `${pr.mergeGroupSha}:${pr.baseSha}:${pr.headSha}:andon:${state.guardEpoch}:${state.fencingToken}`,
          summary: `Main Guard Andon tripped (${input.reason}); dequeuing PR #${pr.prNumber}`,
        });

        const dq = await this.github.dequeuePullRequest(pr.prNumber);
        if (dq.ok) {
          verdicts.push({ prNumber: pr.prNumber, runId: pr.runId, verdict: "dequeued" });
          continue;
        }

        // Only reconcile via PR state on explicit GitHub "not in merge queue" 422 responses.
        const isNotInQueue422 =
          dq.status === 422 && /not currently in a merge queue/i.test(dq.message);
        if (!isNotInQueue422) {
          this.telemetry.emit({
            event: "andon_dequeue_failed",
            level: "error",
            repoId: input.repoId,
            runId: pr.runId,
            extra: { prNumber: pr.prNumber, status: dq.status },
          });
          verdicts.push({
            prNumber: pr.prNumber,
            runId: pr.runId,
            verdict: "dequeue_failed_retryable",
          });
          continue;
        }

        const prState = await this.github.getPullRequestState(pr.prNumber);
        if (prState.state === "MERGED") {
          this.telemetry.emit({
            event: "locked_window_merge_detected",
            level: "error",
            repoId: input.repoId,
            runId: pr.runId,
            extra: { prNumber: pr.prNumber, guardEpoch: state.guardEpoch },
          });
          verdicts.push({
            prNumber: pr.prNumber,
            runId: pr.runId,
            verdict: "merged_in_locked_window_remediate",
          });
        } else if (prState.state === "OPEN" && prState.mergeable === "CONFLICTING") {
          verdicts.push({
            prNumber: pr.prNumber,
            runId: pr.runId,
            verdict: "already_ejected_rebase_needed",
          });
        } else {
          verdicts.push({
            prNumber: pr.prNumber,
            runId: pr.runId,
            verdict: "already_ejected_open",
          });
        }
      } catch {
        this.telemetry.emit({
          event: "andon_dequeue_exception",
          level: "error",
          repoId: input.repoId,
          runId: pr.runId,
          extra: { prNumber: pr.prNumber },
        });
        verdicts.push({
          prNumber: pr.prNumber,
          runId: pr.runId,
          verdict: "dequeue_failed_retryable",
        });
      }
    }

    return verdicts;
  }

  /**
   * Executes Tier 2 high-risk merge admission:
   * - Requires a valid, unexpired, unrevoked, SHA-bound `ADR-309` `deployment` approval.
   * - `direct`: fails closed if `/rules/branches/{branch}` reports `merge_queue` active or errors.
   * - `serialized_merge_queue`: requires `mergeQueueActive === true && maxEntriesToBuild === 1 && maxEntriesToMerge === 1`.
   */
  async executeTier2Merge(input: {
    readonly repoId: string;
    readonly branch: string;
    readonly prNumber: number;
    readonly headSha: string;
    readonly reviewPassedSha: string;
    readonly fencingToken: number;
    readonly guardEpoch: number;
    readonly mode: "direct" | "serialized_merge_queue";
    readonly deploymentApproval?: ApprovalRecord;
    readonly runId?: string;
  }): Promise<{ readonly executed: true; readonly mode: "direct" | "serialized_merge_queue"; readonly mergeSha?: string }> {
    if (input.headSha !== input.reviewPassedSha) {
      throw new GuardRefusalError(
        "expected_head_oid_mismatch",
        409,
        "PR headSha does not match reviewPassedSha",
      );
    }

    let rules: {
      readonly mergeQueueActive: boolean;
      readonly maxEntriesToBuild: number;
      readonly maxEntriesToMerge: number;
    };
    try {
      rules = await this.github.getBranchRules(input.repoId, input.branch);
    } catch {
      this.telemetry.emit({
        event: "ruleset_preflight_unavailable",
        level: "error",
        reason: "ruleset_preflight_unavailable",
        repoId: input.repoId,
        extra: { prNumber: input.prNumber },
      });
      throw new GuardRefusalError(
        "ruleset_preflight_unavailable",
        503,
        "Effective branch ruleset preflight failed; refusing Tier 2 merge fail-closed",
      );
    }

    const admission = await this.coordinator.verifyAdmission({
      repoId: input.repoId,
      lane: "normal",
      fencingToken: input.fencingToken,
      guardEpoch: input.guardEpoch,
    });
    if (!admission.admitted) {
      throw new GuardRefusalError(
        admission.reason ?? "main_guard_paused",
        409,
        "Main Guard refused Tier 2 merge admission",
      );
    }

    if (input.mode === "direct") {
      if (rules.mergeQueueActive) {
        throw new GuardRefusalError(
          "merge_queue_direct_merge_refused",
          409,
          "Branch enforces merge_queue; direct mergePullRequest is forbidden",
        );
      }
      assertValidDeploymentApproval(
        input.deploymentApproval,
        input.reviewPassedSha,
        this.nowMs(),
        input.runId,
      );
      const res = await this.github.mergePullRequest({
        prNumber: input.prNumber,
        expectedHeadOid: input.reviewPassedSha,
      });
      if (!res.merged) {
        throw new GuardRefusalError(
          "merge_queue_direct_merge_refused",
          409,
          res.error ?? "Direct merge rejected by GitHub",
        );
      }
      return {
        executed: true,
        mode: "direct",
        ...(res.mergeSha !== undefined ? { mergeSha: res.mergeSha } : {}),
      };
    }

    // Tier 2 serialized merge queue fallback
    if (!rules.mergeQueueActive || rules.maxEntriesToBuild !== 1 || rules.maxEntriesToMerge !== 1) {
      throw new GuardRefusalError(
        "merge_queue_not_serialized_for_tier2",
        409,
        "Tier 2 serialized merge queue requires active merge_queue with maxEntriesToBuild=1 and maxEntriesToMerge=1",
      );
    }

    const approval = assertValidDeploymentApproval(
      input.deploymentApproval,
      input.reviewPassedSha,
      this.nowMs(),
      input.runId,
    );

    await this.github.enqueuePullRequest({
      prNumber: input.prNumber,
      headSha: input.headSha,
      mergeGroupSha: `mg-${input.headSha.slice(0, 12)}`,
      baseSha: admission.currentMainSha,
      lane: "normal",
      runId: input.runId ?? approval.runId,
    });
    return { executed: true, mode: "serialized_merge_queue" };
  }

  /**
   * Enforces ADR-344 §1.6 RollbackClass invariant: automatic `git revert` is
   * strictly forbidden unless `rollbackClass === "safe_auto_revert"`.
   */
  assertAutoRevertAllowed(rollbackClass: RollbackClass): void {
    if (rollbackClass !== "safe_auto_revert") {
      throw new GuardRefusalError(
        "unsafe_auto_revert_refused",
        409,
        `Automatic revert refused for RollbackClass=${rollbackClass}`,
        { rollbackClass },
      );
    }
  }
}
