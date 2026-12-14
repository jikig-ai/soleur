/**
 * Gate 2 Deliverable B: Pure provider-agnostic ADR-344 §1.5–§2.3 conformance
 * domain primitives backing the 51-scenario executable conformance suite
 * (`test/adr-344-conformance.test.ts`) and provisional DR verification
 * (`test/dr-verification.test.ts`).
 *
 * Zero Cloudflare runtime types; zero external dependencies.
 */

import {
  GuardRefusalError,
  isTimestampExpiredOrInvalid,
  type ApprovalStatus,
  type ApprovalType,
  type RollbackClass,
} from "./contracts.ts";
import {
  TERMINAL_STATUS_SET,
  type Adr344RunStatus,
  type Adr344ShipSubstate,
  type DeliveryStage,
} from "./workflow-validator.ts";

/* ============================================================================
 * 1. ADR-344 §1.7: Typed Approvals (ADR-309) & Durable AuthorizedActionIntent
 * ========================================================================== */

export interface Adr344ApprovalRecord {
  readonly approvalId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly runId: string;
  readonly approvalType: ApprovalType;
  readonly status: ApprovalStatus;
  readonly artifactDigest: string;
  readonly headSha: string | null;
  readonly policyVersion: string;
  readonly requestedBy: string;
  readonly approvedBy: string | null;
  readonly approvedAtIso: string | null;
  readonly consumedAtIso: string | null;
  readonly expiresAtIso: string;
  readonly revokedAtIso: string | null;
}

export type ActionIntentType = "merge_pr" | "deploy_release" | "raise_spend_cap";

export interface AuthorizedActionIntent {
  readonly operationId: string;
  readonly approvalId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly runId: string;
  readonly actionType: ActionIntentType;
  readonly artifactDigest: string;
  readonly headSha: string | null;
  readonly policyVersion: string;
  readonly status: "pending" | "dispatched" | "reconciled" | "cancelled";
}

export interface WorkspacePrincipalDirectory {
  isWorkspaceOwner(tenantId: string, userId: string): boolean;
  isWorkspaceMember(tenantId: string, userId: string): boolean;
}

export type ApprovalConsumeResult =
  | {
      readonly ok: true;
      readonly approval: Adr344ApprovalRecord;
      readonly intent: AuthorizedActionIntent;
    }
  | {
      readonly ok: false;
      readonly reason:
        | "approval_not_found"
        | "tenant_or_scope_mismatch"
        | "approval_type_mismatch"
        | "artifact_digest_mismatch"
        | "head_sha_mismatch"
        | "policy_version_mismatch"
        | "approval_not_approved"
        | "approval_revoked"
        | "approval_expired"
        | "decider_not_owner"
        | "requester_not_member"
        | "approval_already_consumed"
        | "intent_already_exists";
    };

export class AtomicApprovalAndIntentService {
  private readonly approvals = new Map<string, Adr344ApprovalRecord>();
  private readonly intents = new Map<string, AuthorizedActionIntent>();
  private readonly principals: WorkspacePrincipalDirectory;

  constructor(principals: WorkspacePrincipalDirectory) {
    this.principals = principals;
  }

  createApproval(record: Adr344ApprovalRecord): void {
    this.approvals.set(record.approvalId, record);
  }

  getApproval(approvalId: string): Adr344ApprovalRecord | null {
    return this.approvals.get(approvalId) ?? null;
  }

  getIntent(operationId: string): AuthorizedActionIntent | null {
    return this.intents.get(operationId) ?? null;
  }

  decideApproval(input: {
    readonly approvalId: string;
    readonly deciderUserId: string;
    readonly decision: "approved" | "rejected";
    readonly nowIso: string;
  }): { readonly ok: true; readonly record: Adr344ApprovalRecord } | { readonly ok: false; readonly reason: string } {
    const existing = this.approvals.get(input.approvalId);
    if (existing === undefined) {
      return { ok: false, reason: "approval_not_found" };
    }
    if (!this.principals.isWorkspaceOwner(existing.tenantId, input.deciderUserId)) {
      return { ok: false, reason: "decider_not_owner" };
    }
    if (existing.status !== "pending") {
      return { ok: false, reason: "approval_not_pending" };
    }
    const updated: Adr344ApprovalRecord = {
      ...existing,
      status: input.decision,
      approvedBy: input.deciderUserId,
      approvedAtIso: input.nowIso,
    };
    this.approvals.set(existing.approvalId, updated);
    return { ok: true, record: updated };
  }

  /**
   * Owner revocation succeeds atomically only BEFORE consumption (`approved -> rejected`).
   * Post-consume withdrawal returns `already_consumed_reconcile` so the caller triggers
   * explicit reconciliation / RollbackClass remediation rather than pretending the effect never ran.
   */
  revokeApproval(input: {
    readonly approvalId: string;
    readonly actorUserId: string;
    readonly nowIso: string;
  }):
    | { readonly ok: true; readonly status: "revoked" }
    | { readonly ok: false; readonly reason: "already_consumed_reconcile" | "decider_not_owner" | "approval_not_found" } {
    const existing = this.approvals.get(input.approvalId);
    if (existing === undefined) {
      return { ok: false, reason: "approval_not_found" };
    }
    if (!this.principals.isWorkspaceOwner(existing.tenantId, input.actorUserId)) {
      return { ok: false, reason: "decider_not_owner" };
    }
    if (existing.status === "consumed") {
      return { ok: false, reason: "already_consumed_reconcile" };
    }
    this.approvals.set(existing.approvalId, {
      ...existing,
      status: "rejected",
      revokedAtIso: input.nowIso,
    });
    return { ok: true, status: "revoked" };
  }

  /**
   * Selective invalidation on new push/rebase (`ADR-344 §1.7`):
   * invalidates SHA-bound `implementation` and `deployment` approvals while
   * preserving unchanged `spec` and `spend_cap` approvals.
   */
  invalidateOnHeadShaChange(runId: string, newHeadSha: string, nowIso: string): ReadonlyArray<string> {
    const invalidated: string[] = [];
    for (const [id, rec] of this.approvals.entries()) {
      if (rec.runId !== runId) continue;
      if (rec.approvalType === "spec" || rec.approvalType === "spend_cap") {
        continue;
      }
      if (rec.headSha !== newHeadSha && (rec.status === "pending" || rec.status === "approved")) {
        this.approvals.set(id, {
          ...rec,
          status: "expired",
          revokedAtIso: nowIso,
        });
        invalidated.push(id);
      }
    }
    return invalidated;
  }

  /**
   * Atomic Phase 1 (ADR-344 R34): verifies every scope, digest, SHA, policy,
   * expiry, revocation, and live principal check, then atomically consumes the
   * single-use approval AND creates the immutable `AuthorizedActionIntent`.
   */
  consumeApprovalAndCreateIntent(input: {
    readonly approvalId: string;
    readonly operationId: string;
    readonly actionType: ActionIntentType;
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly requiredType: ApprovalType;
    readonly currentArtifactDigest: string;
    readonly currentHeadSha: string | null;
    readonly activePolicyVersion: string;
    readonly nowIso: string;
    readonly nowMs: number;
    readonly simulateCrashAfterCommit?: boolean;
  }): ApprovalConsumeResult {
    const rec = this.approvals.get(input.approvalId);
    if (rec === undefined) {
      return { ok: false, reason: "approval_not_found" };
    }
    if (
      rec.tenantId !== input.tenantId ||
      rec.projectId !== input.projectId ||
      rec.runId !== input.runId
    ) {
      return { ok: false, reason: "tenant_or_scope_mismatch" };
    }
    if (rec.approvalType !== input.requiredType) {
      return { ok: false, reason: "approval_type_mismatch" };
    }
    if (rec.artifactDigest !== input.currentArtifactDigest) {
      return { ok: false, reason: "artifact_digest_mismatch" };
    }
    if (
      (input.requiredType === "implementation" || input.requiredType === "deployment") &&
      (rec.headSha === null || rec.headSha !== input.currentHeadSha)
    ) {
      return { ok: false, reason: "head_sha_mismatch" };
    }
    if (rec.policyVersion !== input.activePolicyVersion) {
      return { ok: false, reason: "policy_version_mismatch" };
    }
    if (rec.status === "consumed") {
      return { ok: false, reason: "approval_already_consumed" };
    }
    if (rec.revokedAtIso !== null) {
      return { ok: false, reason: "approval_revoked" };
    }
    if (rec.status !== "approved" || rec.approvedBy === null) {
      return { ok: false, reason: "approval_not_approved" };
    }
    if (isTimestampExpiredOrInvalid(rec.expiresAtIso, input.nowMs)) {
      return { ok: false, reason: "approval_expired" };
    }
    // ADR-309 Invariant 2: live principal re-check inside consume transaction
    if (!this.principals.isWorkspaceOwner(rec.tenantId, rec.approvedBy)) {
      return { ok: false, reason: "decider_not_owner" };
    }
    if (!this.principals.isWorkspaceMember(rec.tenantId, rec.requestedBy)) {
      return { ok: false, reason: "requester_not_member" };
    }

    const existingIntent = this.intents.get(input.operationId);
    if (existingIntent !== undefined) {
      return { ok: false, reason: "intent_already_exists" };
    }

    const consumed: Adr344ApprovalRecord =
      input.requiredType === "spec"
        ? rec
        : {
            ...rec,
            status: "consumed",
            consumedAtIso: input.nowIso,
          };
    const intent: AuthorizedActionIntent = {
      operationId: input.operationId,
      approvalId: rec.approvalId,
      tenantId: rec.tenantId,
      projectId: rec.projectId,
      runId: rec.runId,
      actionType: input.actionType,
      artifactDigest: rec.artifactDigest,
      headSha: rec.headSha,
      policyVersion: rec.policyVersion,
      status: "pending",
    };

    // Single atomic commit of consumed approval + durable AuthorizedActionIntent
    this.approvals.set(rec.approvalId, consumed);
    this.intents.set(intent.operationId, intent);

    if (input.simulateCrashAfterCommit === true) {
      throw new Error("simulated_crash_after_atomic_consume_before_dispatch");
    }
    return { ok: true, approval: consumed, intent };
  }

  /**
   * Atomic Phase 2 (ADR-344 R34): downstream trusted execution verifies the
   * immutable `AuthorizedActionIntent` including `tenantId`, `projectId`,
   * `headSha`, `actionType`, `runId`, `artifactDigest`, and `policyVersion`.
   */
  verifyAndExecuteIntent(input: {
    readonly operationId: string;
    readonly actionType: ActionIntentType;
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly artifactDigest: string;
    readonly headSha: string | null;
    readonly policyVersion: string;
  }): { readonly ok: true; readonly intent: AuthorizedActionIntent; readonly idempotentReplay: boolean } | { readonly ok: false; readonly reason: string } {
    const intent = this.intents.get(input.operationId);
    if (intent === undefined) {
      return { ok: false, reason: "intent_not_found" };
    }
    if (
      intent.tenantId !== input.tenantId ||
      intent.projectId !== input.projectId ||
      intent.actionType !== input.actionType ||
      intent.runId !== input.runId ||
      intent.artifactDigest !== input.artifactDigest ||
      intent.headSha !== input.headSha ||
      intent.policyVersion !== input.policyVersion
    ) {
      return { ok: false, reason: "intent_binding_mismatch" };
    }
    if (intent.status === "cancelled") {
      return { ok: false, reason: "intent_cancelled" };
    }
    if (intent.status === "reconciled") {
      return { ok: true, intent, idempotentReplay: true };
    }
    const dispatched: AuthorizedActionIntent = { ...intent, status: "reconciled" };
    this.intents.set(intent.operationId, dispatched);
    return { ok: true, intent: dispatched, idempotentReplay: false };
  }

  cancelIntent(operationId: string): void {
    const existing = this.intents.get(operationId);
    if (existing !== undefined && existing.status === "pending") {
      this.intents.set(operationId, { ...existing, status: "cancelled" });
    }
  }

  snapshot(): {
    readonly approvals: ReadonlyArray<Adr344ApprovalRecord>;
    readonly intents: ReadonlyArray<AuthorizedActionIntent>;
  } {
    return {
      approvals: [...this.approvals.values()],
      intents: [...this.intents.values()],
    };
  }

  restoreFromSnapshot(snap: {
    readonly approvals: ReadonlyArray<Adr344ApprovalRecord>;
    readonly intents: ReadonlyArray<AuthorizedActionIntent>;
  }): void {
    this.approvals.clear();
    this.intents.clear();
    for (const a of snap.approvals) this.approvals.set(a.approvalId, a);
    for (const i of snap.intents) this.intents.set(i.operationId, i);
  }
}

/* ============================================================================
 * 2. ADR-344 §1.5: Atomic Pre-Consumption BudgetLedger & Emergency Kill Switch
 * ========================================================================== */

export type CostCategory = "delivery" | "platform_compounding";

export interface BudgetReservation {
  readonly reservationId: string;
  readonly tenantId: string;
  readonly runId: string;
  readonly category: CostCategory;
  readonly reservedCents: number;
  readonly settledCents: number | null;
  readonly status: "reserved" | "settled" | "released";
  readonly expiresAtMs: number;
}

export class AtomicBudgetLedger {
  private readonly authorizedBudgetCents = new Map<string, number>();
  private readonly settledSpendCents = new Map<string, number>();
  private readonly reservations = new Map<string, BudgetReservation>();
  private readonly appliedTopUps = new Set<string>();
  private readonly activeSandboxes = new Map<string, Set<string>>();
  private readonly killedTenants = new Set<string>();

  setAuthorizedBudget(tenantId: string, cents: number): void {
    this.authorizedBudgetCents.set(tenantId, cents);
  }

  getTenantSummary(tenantId: string, nowMs: number): {
    readonly authorizedBudgetCents: number;
    readonly settledSpendCents: number;
    readonly outstandingReservationsCents: number;
    readonly availableCents: number;
    readonly killSwitchActive: boolean;
  } {
    const authorized = this.authorizedBudgetCents.get(tenantId) ?? 0;
    const settled = this.settledSpendCents.get(tenantId) ?? 0;
    let outstanding = 0;
    for (const r of this.reservations.values()) {
      if (r.tenantId === tenantId && r.status === "reserved" && r.expiresAtMs > nowMs) {
        outstanding += r.reservedCents;
      }
    }
    return {
      authorizedBudgetCents: authorized,
      settledSpendCents: settled,
      outstandingReservationsCents: outstanding,
      availableCents: authorized - settled - outstanding,
      killSwitchActive: this.killedTenants.has(tenantId),
    };
  }

  /**
   * Enforces `SettledSpend + OutstandingReservations <= AuthorizedBudget` atomically
   * across concurrent delivery runs and `platform_compounding` workflows.
   */
  reserve(input: {
    readonly reservationId: string;
    readonly tenantId: string;
    readonly runId: string;
    readonly category: CostCategory;
    readonly amountCents: number;
    readonly nowMs: number;
    readonly ttlMs: number;
    readonly sandboxId?: string;
  }):
    | { readonly ok: true; readonly reservation: BudgetReservation; readonly idempotentReplay: boolean }
    | { readonly ok: false; readonly reason: "kill_switch_active" | "budget_exceeded" | "invalid_amount" | "reservation_binding_mismatch" } {
    if (
      !Number.isFinite(input.amountCents) ||
      input.amountCents <= 0 ||
      !Number.isFinite(input.ttlMs) ||
      input.ttlMs <= 0
    ) {
      return { ok: false, reason: "invalid_amount" };
    }
    if (this.killedTenants.has(input.tenantId)) {
      return { ok: false, reason: "kill_switch_active" };
    }
    const existing = this.reservations.get(input.reservationId);
    if (existing !== undefined) {
      if (
        existing.tenantId !== input.tenantId ||
        existing.runId !== input.runId ||
        existing.reservedCents !== input.amountCents
      ) {
        return { ok: false, reason: "reservation_binding_mismatch" };
      }
      return { ok: true, reservation: existing, idempotentReplay: true };
    }
    const summary = this.getTenantSummary(input.tenantId, input.nowMs);
    if (
      summary.settledSpendCents + summary.outstandingReservationsCents + input.amountCents >
      summary.authorizedBudgetCents
    ) {
      return { ok: false, reason: "budget_exceeded" };
    }
    const rec: BudgetReservation = {
      reservationId: input.reservationId,
      tenantId: input.tenantId,
      runId: input.runId,
      category: input.category,
      reservedCents: input.amountCents,
      settledCents: null,
      status: "reserved",
      expiresAtMs: input.nowMs + input.ttlMs,
    };
    this.reservations.set(rec.reservationId, rec);
    if (input.sandboxId !== undefined) {
      const set = this.activeSandboxes.get(input.tenantId) ?? new Set<string>();
      set.add(input.sandboxId);
      this.activeSandboxes.set(input.tenantId, set);
    }
    return { ok: true, reservation: rec, idempotentReplay: false };
  }

  settle(
    reservationId: string,
    actualCents: number,
    nowMs?: number,
  ): { readonly ok: true; readonly idempotentReplay: boolean } | { readonly ok: false; readonly reason: string } {
    if (!Number.isFinite(actualCents) || actualCents < 0) {
      return { ok: false, reason: "invalid_amount" };
    }
    const rec = this.reservations.get(reservationId);
    if (rec === undefined) {
      return { ok: false, reason: "reservation_not_found" };
    }
    if (rec.status === "settled") {
      if (rec.settledCents !== actualCents) {
        return { ok: false, reason: "settlement_amount_mismatch" };
      }
      return { ok: true, idempotentReplay: true };
    }
    if (rec.status === "released") {
      return { ok: false, reason: "reservation_already_released" };
    }
    if (nowMs !== undefined && nowMs >= rec.expiresAtMs) {
      return { ok: false, reason: "reservation_expired" };
    }
    const prevSettled = this.settledSpendCents.get(rec.tenantId) ?? 0;
    this.settledSpendCents.set(rec.tenantId, prevSettled + actualCents);
    this.reservations.set(reservationId, {
      ...rec,
      settledCents: actualCents,
      status: "settled",
    });
    return { ok: true, idempotentReplay: false };
  }

  release(reservationId: string): void {
    const rec = this.reservations.get(reservationId);
    if (rec !== undefined && rec.status === "reserved") {
      this.reservations.set(reservationId, { ...rec, status: "released" });
    }
  }

  /**
   * Atomically consumes a `spend_cap` approval AND applies the `BudgetLedger`
   * ceiling increase in ONE transaction (ADR-344 R34). A simulated crash before
   * commit rolls back both approval consumption and budget mutation; a retry
   * applies the increase exactly once.
   */
  applySpendCapTopUpAtomically(input: {
    readonly approvalService: AtomicApprovalAndIntentService;
    readonly approvalId: string;
    readonly operationId: string;
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly capDeltaCents: number;
    readonly capDeltaDigest: string;
    readonly policyVersion: string;
    readonly nowIso: string;
    readonly nowMs: number;
    readonly failBeforeCommit?: boolean;
  }): { readonly ok: true; readonly newAuthorizedBudgetCents: number; readonly idempotentReplay: boolean } | { readonly ok: false; readonly reason: string } {
    if (!Number.isFinite(input.capDeltaCents) || input.capDeltaCents <= 0) {
      return { ok: false, reason: "invalid_amount" };
    }
    if (this.appliedTopUps.has(input.operationId)) {
      return {
        ok: true,
        newAuthorizedBudgetCents: this.authorizedBudgetCents.get(input.tenantId) ?? 0,
        idempotentReplay: true,
      };
    }

    const approvalSnap = input.approvalService.snapshot();
    const prevBudget = this.authorizedBudgetCents.get(input.tenantId) ?? 0;

    try {
      const consume = input.approvalService.consumeApprovalAndCreateIntent({
        approvalId: input.approvalId,
        operationId: input.operationId,
        actionType: "raise_spend_cap",
        tenantId: input.tenantId,
        projectId: input.projectId,
        runId: input.runId,
        requiredType: "spend_cap",
        currentArtifactDigest: input.capDeltaDigest,
        currentHeadSha: null,
        activePolicyVersion: input.policyVersion,
        nowIso: input.nowIso,
        nowMs: input.nowMs,
      });
      if (!consume.ok) {
        return { ok: false, reason: consume.reason };
      }
      if (input.failBeforeCommit === true) {
        throw new Error("simulated_db_crash_before_commit");
      }
      const nextBudget = prevBudget + input.capDeltaCents;
      this.authorizedBudgetCents.set(input.tenantId, nextBudget);
      this.appliedTopUps.add(input.operationId);
      return { ok: true, newAuthorizedBudgetCents: nextBudget, idempotentReplay: false };
    } catch (err) {
      // Atomic rollback of both approval consume and budget mutation
      input.approvalService.restoreFromSnapshot(approvalSnap);
      this.authorizedBudgetCents.set(input.tenantId, prevBudget);
      throw err;
    }
  }

  /**
   * Emergency kill switch: blocks new reservations and terminates/isolates
   * every active sandbox for the tenant, releasing unused holds.
   */
  triggerEmergencyKillSwitch(tenantId: string): { readonly terminatedSandboxes: ReadonlyArray<string> } {
    this.killedTenants.add(tenantId);
    const terminated = [...(this.activeSandboxes.get(tenantId) ?? [])];
    this.activeSandboxes.delete(tenantId);
    for (const [id, rec] of this.reservations.entries()) {
      if (rec.tenantId === tenantId && rec.status === "reserved") {
        this.reservations.set(id, { ...rec, status: "released" });
      }
    }
    return { terminatedSandboxes: terminated };
  }

  snapshot(): {
    readonly budgets: ReadonlyArray<readonly [string, number]>;
    readonly settled: ReadonlyArray<readonly [string, number]>;
    readonly reservations: ReadonlyArray<BudgetReservation>;
    readonly appliedTopUps: ReadonlyArray<string>;
    readonly killedTenants: ReadonlyArray<string>;
    readonly activeSandboxes: ReadonlyArray<readonly [string, ReadonlyArray<string>]>;
  } {
    return {
      budgets: [...this.authorizedBudgetCents.entries()],
      settled: [...this.settledSpendCents.entries()],
      reservations: [...this.reservations.values()],
      appliedTopUps: [...this.appliedTopUps.values()],
      killedTenants: [...this.killedTenants.values()],
      activeSandboxes: [...this.activeSandboxes.entries()].map(([t, s]) => [t, [...s]] as const),
    };
  }

  restoreFromSnapshot(snap: {
    readonly budgets: ReadonlyArray<readonly [string, number]>;
    readonly settled: ReadonlyArray<readonly [string, number]>;
    readonly reservations: ReadonlyArray<BudgetReservation>;
    readonly appliedTopUps: ReadonlyArray<string>;
    readonly killedTenants: ReadonlyArray<string>;
    readonly activeSandboxes: ReadonlyArray<readonly [string, ReadonlyArray<string>]>;
  }): void {
    this.authorizedBudgetCents.clear();
    this.settledSpendCents.clear();
    this.reservations.clear();
    this.appliedTopUps.clear();
    this.killedTenants.clear();
    this.activeSandboxes.clear();
    for (const [k, v] of snap.budgets) this.authorizedBudgetCents.set(k, v);
    for (const [k, v] of snap.settled) this.settledSpendCents.set(k, v);
    for (const r of snap.reservations) this.reservations.set(r.reservationId, r);
    for (const op of snap.appliedTopUps) this.appliedTopUps.add(op);
    for (const t of snap.killedTenants) this.killedTenants.add(t);
    for (const [t, s] of snap.activeSandboxes) this.activeSandboxes.set(t, new Set(s));
  }
}

/* ============================================================================
 * 3. ADR-344 §2.1: Property-Based Runtime Admission & Non-LLM RO Review
 * ========================================================================== */

export interface IsolationCapabilities {
  readonly filesystemIsolated: boolean;
  readonly sharedHostKernel: boolean;
  readonly networkIsolated: boolean;
  readonly processIsolated: boolean;
  readonly dedicatedTaskBoundary: boolean;
  readonly hypervisorBoundary: boolean;
  readonly resourceExhaustionProtected: boolean;
  readonly providerManaged: boolean;
}

export interface CapabilityAttestation {
  readonly runtimeVersion: string;
  readonly configurationDigest: string;
  readonly verifiedAtIso: string;
  readonly verificationEvidenceRef: string;
  readonly expiresAtIso: string;
  readonly revokedAtIso: string | null;
}

export interface ProjectSecurityProfile {
  readonly allowSharedHostKernel: boolean;
  readonly requireDedicatedTaskBoundary: boolean;
  readonly requireHypervisorBoundary: boolean;
  readonly allowProviderManaged: boolean;
  readonly allowedResidencyRegions: ReadonlyArray<"eu" | "us" | "global">;
}

export interface RuntimeCapabilities {
  readonly providerId: string;
  readonly isolation: IsolationCapabilities;
  readonly attestation: CapabilityAttestation;
  readonly egressProxyEnforceable: boolean;
  readonly zeroHostCredentialMount: boolean;
  readonly ephemeralPerTask: boolean;
  readonly readOnlyMountSupported: boolean;
  readonly readOnlyCodeRpcEnforced: boolean;
  readonly crossTenantCanaryVerified: boolean;
  readonly dataResidencyRegion: "eu" | "us" | "global";
  readonly dpaApprovedSubprocessor: boolean;
}

export interface StageAdmissionSpec {
  readonly stage: DeliveryStage;
  readonly mode: "ro" | "rw";
  readonly requiresEphemeralRuntime: boolean;
}

/**
 * Exact ADR-344 §2.1 fail-closed runtime capability admission gate.
 * Zero string/enum natural ordering; `providerManaged` is never an isolation rank.
 */
export function admitsRuntime(
  caps: RuntimeCapabilities,
  security: ProjectSecurityProfile,
  stage: StageAdmissionSpec,
  expectedRuntimeVersion: string,
  expectedConfigDigest: string,
  attestationVerifiedByTrustedAuthority: boolean,
  nowIso: string,
): boolean {
  const verifiedAtMs = Date.parse(caps.attestation.verifiedAtIso);
  const expiresAtMs = Date.parse(caps.attestation.expiresAtIso);
  const nowMs = Date.parse(nowIso);
  if (
    !attestationVerifiedByTrustedAuthority ||
    !caps.egressProxyEnforceable ||
    !caps.zeroHostCredentialMount ||
    !caps.crossTenantCanaryVerified ||
    !caps.dpaApprovedSubprocessor ||
    !caps.isolation.filesystemIsolated ||
    !caps.isolation.networkIsolated ||
    !caps.isolation.processIsolated ||
    !caps.isolation.resourceExhaustionProtected ||
    caps.attestation.revokedAtIso !== null ||
    !Number.isFinite(verifiedAtMs) ||
    !Number.isFinite(expiresAtMs) ||
    !Number.isFinite(nowMs) ||
    verifiedAtMs > nowMs ||
    expiresAtMs <= nowMs ||
    caps.attestation.runtimeVersion !== expectedRuntimeVersion ||
    caps.attestation.configurationDigest !== expectedConfigDigest
  ) {
    return false;
  }
  if (caps.isolation.sharedHostKernel && !security.allowSharedHostKernel) return false;
  if (security.requireDedicatedTaskBoundary && !caps.isolation.dedicatedTaskBoundary) return false;
  if (security.requireHypervisorBoundary && !caps.isolation.hypervisorBoundary) return false;
  if (caps.isolation.providerManaged && !security.allowProviderManaged) return false;
  if (stage.requiresEphemeralRuntime && !caps.ephemeralPerTask) return false;
  if (stage.mode === "ro" && !caps.readOnlyMountSupported && !caps.readOnlyCodeRpcEnforced) {
    return false;
  }
  return security.allowedResidencyRegions.includes(caps.dataResidencyRegion);
}

const RO_ALLOWED_TOOLS: ReadonlySet<string> = new Set([
  "Read",
  "Grep",
  "Diff",
  "LoadSkill",
  "SubmitFindings",
]);

/**
 * Trusted Execution Boundary enforcing ADR-344 §2.1 non-LLM restrictions on the
 * read-only Review harness (filesystem, credentials, network, tool allowlist,
 * and cross-tenant isolation).
 */
export class EnforcedReadOnlyReviewBoundary {
  private readonly scopedTenantId: string;
  private readonly scopedProjectId: string;
  private readonly allowedEgressHosts: ReadonlySet<string>;

  constructor(deps: {
    readonly tenantId: string;
    readonly projectId: string;
    readonly allowedEgressHosts: ReadonlyArray<string>;
  }) {
    this.scopedTenantId = deps.tenantId;
    this.scopedProjectId = deps.projectId;
    this.allowedEgressHosts = new Set(deps.allowedEgressHosts);
  }

  invokeTool(req: {
    readonly tool: string;
    readonly tenantId: string;
    readonly projectId: string;
    readonly writePath?: string;
    readonly shellCommand?: string;
    readonly networkHost?: string;
  }): { readonly ok: true } | { readonly ok: false; readonly reason: string } {
    if (req.tenantId !== this.scopedTenantId || req.projectId !== this.scopedProjectId) {
      return { ok: false, reason: "cross_tenant_boundary_refused" };
    }
    if (!RO_ALLOWED_TOOLS.has(req.tool)) {
      return { ok: false, reason: "ro_tool_not_allowlisted" };
    }
    if (req.writePath !== undefined) {
      return { ok: false, reason: "ro_filesystem_write_refused" };
    }
    if (req.shellCommand !== undefined) {
      return { ok: false, reason: "ro_shell_exec_refused" };
    }
    if (req.networkHost !== undefined && !this.allowedEgressHosts.has(req.networkHost)) {
      return { ok: false, reason: "ro_egress_host_refused" };
    }
    return { ok: true };
  }
}

/* ============================================================================
 * 4. ADR-344 §1.5 & §2.2: Transactional Inbox + OCC + Outbox & Provider Cutover
 * ========================================================================== */

export interface ConformanceProjectContextRef {
  readonly ctoId: string;
  readonly runBaselineKbSha: string;
  readonly objectives: ReadonlyArray<string>;
  readonly harnessId: string;
}

export interface ConformanceRunRecord {
  readonly runId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly repoId: string;
  readonly providerId: string;
  readonly executionEpoch: number;
  readonly workflowId: string;
  readonly workflowVersion: string;
  readonly stateVersion: number;
  readonly stage: DeliveryStage;
  readonly status: Adr344RunStatus;
  readonly shipSubstate: Adr344ShipSubstate | null;
  readonly headSha: string | null;
  readonly reviewPassedSha: string | null;
  readonly runBaselineConstraintsDigest: string;
  readonly projectContextRef?: ConformanceProjectContextRef;
  readonly releaseRef: RunReleaseRef | null;
}

export interface RunReleaseRef {
  readonly reviewedHeadSha: string;
  readonly mergedCommitSha: string | null;
  readonly releaseArtifactDigest: string | null;
  readonly deploymentId: string | null;
  readonly environmentId: string;
  readonly verifiedAtIso: string | null;
}

export interface OutboxEntry {
  readonly idempotencyKey: string;
  readonly runId: string;
  readonly kind: string;
  readonly relayed: boolean;
}

export class TransactionalCallbackProcessor {
  private readonly runs = new Map<string, ConformanceRunRecord>();
  private readonly inbox = new Set<string>();
  private readonly outbox: OutboxEntry[] = [];
  private activeProviderId: string;

  constructor(initialProviderId: string) {
    this.activeProviderId = initialProviderId;
  }

  getActiveProviderId(): string {
    return this.activeProviderId;
  }

  switchDefaultProvider(newProviderId: string): void {
    this.activeProviderId = newProviderId;
  }

  createRun(
    input: Omit<ConformanceRunRecord, "providerId" | "executionEpoch" | "stateVersion"> & {
      readonly providerId?: string;
    },
  ): ConformanceRunRecord {
    const rec: ConformanceRunRecord = {
      ...input,
      providerId: input.providerId ?? this.activeProviderId,
      executionEpoch: 1,
      stateVersion: 1,
    };
    this.runs.set(rec.runId, rec);
    return rec;
  }

  getRun(runId: string): ConformanceRunRecord | null {
    return this.runs.get(runId) ?? null;
  }

  getOutbox(): ReadonlyArray<OutboxEntry> {
    return this.outbox;
  }

  /**
   * ADR-344 §2.2 step 4: atomically increments `executionEpoch` and reassigns
   * `providerId` so stale original provider callbacks are rejected fail-closed.
   */
  recoverRunToReplacementProvider(runId: string, replacementProviderId: string): ConformanceRunRecord {
    const cur = this.runs.get(runId);
    if (cur === undefined) {
      throw new GuardRefusalError("invalid_envelope_value", 404, "Run not found");
    }
    const updated: ConformanceRunRecord = {
      ...cur,
      providerId: replacementProviderId,
      executionEpoch: cur.executionEpoch + 1,
      stateVersion: cur.stateVersion + 1,
    };
    this.runs.set(runId, updated);
    return updated;
  }

  swapHarnessForRun(runId: string, nextHarnessId: string): ConformanceRunRecord {
    const cur = this.runs.get(runId);
    if (cur === undefined) {
      throw new GuardRefusalError("invalid_envelope_value", 404, "Run not found");
    }
    const updated: ConformanceRunRecord = {
      ...cur,
      ...(cur.projectContextRef !== undefined
        ? { projectContextRef: { ...cur.projectContextRef, harnessId: nextHarnessId } }
        : {}),
      stateVersion: cur.stateVersion + 1,
    };
    this.runs.set(runId, updated);
    return updated;
  }

  /**
   * Atomic inbox + OCC `stateVersion` + `executionEpoch` (for provider callbacks
   * only; external GitHub webhooks and founder approvals are provider-independent
   * per R37) + terminal-state closure + tenant-scoped inbox + outbox insertion.
   */
  processEventAtomically(input: {
    readonly inboxKey: string;
    readonly runId: string;
    readonly origin: "provider_callback" | "github_webhook" | "founder_approval";
    readonly executionEpoch?: number;
    readonly expectedStateVersion?: number;
    readonly nextStage: DeliveryStage;
    readonly nextStatus: Adr344RunStatus;
    readonly nextShipSubstate?: Adr344ShipSubstate | null;
    readonly outboxKind?: string;
    readonly simulateCrashBeforeCommit?: boolean;
  }):
    | { readonly ok: true; readonly deduplicated: boolean; readonly run: ConformanceRunRecord }
    | {
        readonly ok: false;
        readonly reason:
          | "run_not_found"
          | "run_already_terminal"
          | "stale_execution_epoch"
          | "occ_conflict";
      } {
    const cur = this.runs.get(input.runId);
    if (cur === undefined) {
      return { ok: false, reason: "run_not_found" };
    }
    const scopedInboxKey = `${cur.tenantId}:${input.inboxKey}`;
    if (this.inbox.has(scopedInboxKey)) {
      return { ok: true, deduplicated: true, run: cur };
    }
    if (TERMINAL_STATUS_SET.has(cur.status)) {
      return { ok: false, reason: "run_already_terminal" };
    }
    if (input.origin === "provider_callback") {
      if (input.executionEpoch === undefined || input.executionEpoch !== cur.executionEpoch) {
        return { ok: false, reason: "stale_execution_epoch" };
      }
    }
    if (
      input.expectedStateVersion !== undefined &&
      input.expectedStateVersion !== cur.stateVersion
    ) {
      return { ok: false, reason: "occ_conflict" };
    }

    const nextRun: ConformanceRunRecord = {
      ...cur,
      stage: input.nextStage,
      status: input.nextStatus,
      shipSubstate:
        input.nextShipSubstate !== undefined ? input.nextShipSubstate : cur.shipSubstate,
      stateVersion: cur.stateVersion + 1,
    };

    if (input.simulateCrashBeforeCommit === true) {
      throw new Error("simulated_crash_mid_atomic_inbox_transaction");
    }

    this.inbox.add(scopedInboxKey);
    this.runs.set(cur.runId, nextRun);
    if (input.outboxKind !== undefined) {
      this.outbox.push({
        idempotencyKey: scopedInboxKey,
        runId: cur.runId,
        kind: input.outboxKind,
        relayed: false,
      });
    }
    return { ok: true, deduplicated: false, run: nextRun };
  }

  snapshot(): {
    readonly runs: ReadonlyArray<ConformanceRunRecord>;
    readonly inbox: ReadonlyArray<string>;
    readonly outbox: ReadonlyArray<OutboxEntry>;
  } {
    return {
      runs: [...this.runs.values()],
      inbox: [...this.inbox.values()],
      outbox: [...this.outbox],
    };
  }

  restoreFromSnapshot(snap: {
    readonly runs: ReadonlyArray<ConformanceRunRecord>;
    readonly inbox: ReadonlyArray<string>;
    readonly outbox: ReadonlyArray<OutboxEntry>;
  }): void {
    this.runs.clear();
    this.inbox.clear();
    this.outbox.length = 0;
    for (const r of snap.runs) this.runs.set(r.runId, r);
    for (const k of snap.inbox) this.inbox.add(k);
    for (const o of snap.outbox) this.outbox.push(o);
  }
}

/* ============================================================================
 * 5. ADR-344 §1.6, §1.8 & R35: Release Reconciler, Protected KB & CTO Drift
 * ========================================================================== */

export type ProtectedKnowledgeClass =
  | "security_constraint"
  | "founder_requirement"
  | "production_authorization_policy"
  | "financial_limit"
  | "regulatory_obligation"
  | "data_retention_policy"
  | "ordinary_operational_learning";

const PROTECTED_KB_CLASSES: ReadonlySet<ProtectedKnowledgeClass> = new Set([
  "security_constraint",
  "founder_requirement",
  "production_authorization_policy",
  "financial_limit",
  "regulatory_obligation",
  "data_retention_policy",
]);

export function evaluateKbPromotionProposal(input: {
  readonly knowledgeClass: ProtectedKnowledgeClass;
  readonly explicitFounderAuthorization: boolean;
  readonly preRedacted: boolean;
  readonly roReviewPassed: boolean;
  readonly aiCtoApproved: boolean;
}): { readonly allowed: boolean; readonly reason: string } {
  if (PROTECTED_KB_CLASSES.has(input.knowledgeClass) && !input.explicitFounderAuthorization) {
    return { allowed: false, reason: "protected_kb_class_requires_founder_authorization" };
  }
  if (!input.preRedacted) return { allowed: false, reason: "unredacted_kb_proposal" };
  if (!input.roReviewPassed) return { allowed: false, reason: "ro_review_required" };
  if (!input.aiCtoApproved) return { allowed: false, reason: "ai_cto_signoff_required" };
  return { allowed: true, reason: "approved_for_quarantined_pr" };
}

export function evaluateConstraintsDrift(input: {
  readonly runBaselineConstraintsDigest: string;
  readonly latestConstraintsDigest: string;
  readonly ctoDecision?: "continue" | "revalidate" | "replan";
}): { readonly driftDetected: boolean; readonly action: "none" | "escalate_to_cto" | "continue" | "revalidate" | "replan" } {
  if (input.runBaselineConstraintsDigest === input.latestConstraintsDigest) {
    return { driftDetected: false, action: "none" };
  }
  if (input.ctoDecision === undefined) {
    return { driftDetected: true, action: "escalate_to_cto" };
  }
  return { driftDetected: true, action: input.ctoDecision };
}

/**
 * ADR-344 R35 cancellation & post-merge release reconciliation.
 */
export function reconcileCancellation(input: {
  readonly shipSubstate: Adr344ShipSubstate | null;
  readonly authoritativePrState: "OPEN" | "MERGED" | "CLOSED";
  readonly rollbackClass: RollbackClass;
}): {
  readonly nextStatus: "cancelled" | "escalated";
  readonly remediation: "none" | "safe_auto_revert" | "feature_flag_disable" | "forward_fix_incident";
  readonly reason: string;
} {
  const isPostMergeSubstate =
    input.shipSubstate === "merged" ||
    input.shipSubstate === "deploying" ||
    input.shipSubstate === "verifying_service";

  if (isPostMergeSubstate || (input.shipSubstate === "queued_merge" && input.authoritativePrState === "MERGED")) {
    const remediation =
      input.rollbackClass === "safe_auto_revert"
        ? "safe_auto_revert"
        : input.rollbackClass === "feature_flag_disable"
          ? "feature_flag_disable"
          : "forward_fix_incident";
    return {
      nextStatus: "escalated",
      remediation,
      reason: "post_merge_cannot_cancel_cleanly",
    };
  }
  return {
    nextStatus: "cancelled",
    remediation: "none",
    reason: "pre_merge_cancelled_cleanly",
  };
}

/**
 * ADR-344 R35 individual run release-inclusion verification for serialized and
 * pipelined deployments.
 */
export function verifyRunReleaseCompletion(input: {
  readonly releaseRef: RunReleaseRef;
  readonly currentMainSha: string;
  readonly liveDeployedSha: string | null;
  readonly includedCommitsInLiveRelease: ReadonlySet<string>;
  readonly deployHealthHealthy: boolean;
  readonly serviceHealthHealthy: boolean;
  readonly allowPipelinedDeploys: boolean;
  readonly nowIso: string;
}): { readonly completed: boolean; readonly verifiedReleaseRef?: RunReleaseRef; readonly reason: string } {
  if (input.releaseRef.mergedCommitSha === null) {
    return { completed: false, reason: "merged_commit_sha_missing" };
  }
  if (!input.deployHealthHealthy || !input.serviceHealthHealthy) {
    return { completed: false, reason: "release_health_not_green" };
  }
  const exactMatch = input.liveDeployedSha === input.releaseRef.mergedCommitSha;
  const pipelinedInclusion =
    input.allowPipelinedDeploys &&
    input.includedCommitsInLiveRelease.has(input.releaseRef.mergedCommitSha);

  if (!exactMatch && !pipelinedInclusion) {
    return { completed: false, reason: "merged_commit_not_yet_in_live_release" };
  }
  return {
    completed: true,
    verifiedReleaseRef: {
      ...input.releaseRef,
      verifiedAtIso: input.nowIso,
    },
    reason: exactMatch ? "exact_deployed_sha_verified" : "pipelined_release_inclusion_verified",
  };
}

/**
 * Reconciles a remote task branch's commits against a canonical `Soleur-Op-Key`
 * commit trailer (ADR-344 §1.5 matrix row 1 & §4 D2) so a worker crash after
 * pushing adopts the already-pushed `headSha` instead of re-running the agent.
 */
export function reconcileGitBranchByOpKeyTrailer(
  commits: ReadonlyArray<{ readonly sha: string; readonly message: string }>,
  expectedOpKey: string,
): { readonly found: true; readonly headSha: string } | { readonly found: false } {
  const trailerLine = `Soleur-Op-Key: ${expectedOpKey}`;
  for (const commit of commits) {
    const lines = commit.message.split(/\r?\n/).map((l) => l.trim());
    if (lines.includes(trailerLine)) {
      return { found: true, headSha: commit.sha };
    }
  }
  return { found: false };
}

/**
 * Enforces the ADR-344 §4 M9 bounded 1-attempt main-repair escalation gate.
 */
export function evaluateRepairAttemptBudget(input: {
  readonly attemptsUsed: number;
  readonly maxRepairAttempts?: number;
  readonly mainRestoredGreen: boolean;
}): {
  readonly escalateP1: boolean;
  readonly normalMergesPaused: boolean;
  readonly allowAnotherRepairAttempt: boolean;
} {
  const maxAttempts = input.maxRepairAttempts ?? 1;
  if (input.mainRestoredGreen) {
    return {
      escalateP1: false,
      normalMergesPaused: false,
      allowAnotherRepairAttempt: false,
    };
  }
  const exhausted = input.attemptsUsed >= maxAttempts;
  return {
    escalateP1: exhausted,
    normalMergesPaused: true,
    allowAnotherRepairAttempt: !exhausted,
  };
}
