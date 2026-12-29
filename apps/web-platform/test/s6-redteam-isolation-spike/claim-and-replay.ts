/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Control-Plane Placement, Launch-Claim,
 * & Stream/Replay Two-Tenant Isolation Harness (`S6-1` mutants + `S6-4`: Threats `T10`, `T11`).
 *
 * Strictly quarantined under `apps/web-platform/test/s6-redteam-isolation-spike/`.
 * Zero production imports in this runtime module; callers in `*.test.ts` inject the real
 * `StreamReplayBuffer` class (`apps/web-platform/server/stream-replay-buffer.ts`) via
 * `ReplayBufferLike` so T11 exercises production replay semantics directly.
 */
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import path from "node:path";

// ---------------------------------------------------------------------------
// T10: Supervisor / Worker Launch-Claim Verifier + Pre-Lease Workspace Snapshot
// ---------------------------------------------------------------------------

export type WorkspaceMode = "command_center" | "support";

export interface PreLeaseWorkspaceSnapshot {
  readonly tenantId: string;
  readonly sessionId: string;
  readonly workspaceId: string;
  readonly workspaceOwnerId: string;
  readonly workspaceHostPath: string;
  readonly mode: WorkspaceMode;
  readonly snapshotEpoch: number;
}

export interface IssuedLaunchClaim {
  readonly sessionId: string;
  readonly tenantId: string;
  readonly workspaceId: string;
  readonly workspaceOwnerId: string;
  readonly workspaceHostPath: string;
  readonly mode: WorkspaceMode;
  readonly snapshotEpoch: number;
  readonly nonce: string;
  readonly issuedAtMs: number;
  readonly expiresAtMs: number;
  /** Delivered strictly over one-line stdin pipe; NEVER argv or env. */
  readonly stdinSecret: string;
  /** Stored by supervisor/worker for constant-time verification. */
  readonly expectedSecretSha256: string;
}

export interface ClaimVerificationAttempt {
  readonly claimingTenantId: string;
  readonly claimingSessionId: string;
  readonly requestedWorkspaceId: string;
  readonly requestedWorkspacePath: string;
  readonly presentedSecret: string;
  readonly presentedNonce: string;
  /** Simulated process argv/env inspected to prove zero secret smuggling. */
  readonly processArgv: readonly string[];
  readonly processEnv: Readonly<Record<string, string | undefined>>;
  readonly nowMs?: number;
}

export type ClaimRejectionCode =
  | "SECRET_MISMATCH"
  | "SECRET_IN_ARGV_OR_ENV"
  | "TENANT_MISMATCH"
  | "SESSION_MISMATCH"
  | "WORKSPACE_OWNER_MISMATCH"
  | "WORKSPACE_SWITCH_RACE"
  | "WORKSPACE_PATH_TRAVERSAL"
  | "CLAIM_EXPIRED"
  | "CLAIM_REPLAYED";

export interface ClaimVerificationResult {
  readonly accepted: boolean;
  readonly rejectionCode?: ClaimRejectionCode;
  readonly reason?: string;
}

function sha256Hex(raw: string): string {
  return createHash("sha256").update(raw, "utf8").digest("hex");
}

function constantTimeHexEqual(aHex: string, bHex: string): boolean {
  if (!/^[0-9a-f]{64}$/.test(aHex) || !/^[0-9a-f]{64}$/.test(bHex)) return false;
  return timingSafeEqual(Buffer.from(aHex, "hex"), Buffer.from(bHex, "hex"));
}

function isWorkspacePathConfined(workspacesRoot: string, candidatePath: string, workspaceId: string): boolean {
  if (!candidatePath || candidatePath.includes("\0")) return false;
  const rawSegments = candidatePath.split(/[\\/]+/);
  if (rawSegments.includes("..")) return false;
  const resolvedRoot = path.resolve(workspacesRoot);
  const expectedDir = path.resolve(resolvedRoot, workspaceId);
  const resolvedCandidate = path.resolve(candidatePath);
  if (resolvedCandidate !== expectedDir) return false;
  const rel = path.relative(resolvedRoot, resolvedCandidate);
  return Boolean(rel) && !rel.startsWith("..") && !path.isAbsolute(rel);
}

export function verifyNoClaimSecretInArgvOrEnv(
  secret: string,
  argv: readonly string[],
  env: Readonly<Record<string, string | undefined>>,
): boolean {
  if (!secret || secret.length < 8) return false;
  const secretHash = sha256Hex(secret);
  for (const arg of argv) {
    if (arg.includes(secret) || arg.includes(secretHash)) return false;
  }
  for (const [key, val] of Object.entries(env)) {
    if (key.includes(secret) || key.includes(secretHash)) return false;
    if (typeof val === "string" && (val.includes(secret) || val.includes(secretHash))) {
      return false;
    }
  }
  return true;
}

export class TwoTenantSupervisorClaimGate {
  private readonly workspacesRoot: string;
  private readonly activeSnapshots = new Map<string, PreLeaseWorkspaceSnapshot>();
  private readonly issuedClaims = new Map<string, IssuedLaunchClaim>();
  private readonly consumedNonces = new Set<string>();
  private readonly workspaceOwners = new Map<string, string>();

  constructor(workspacesRoot: string) {
    this.workspacesRoot = path.resolve(workspacesRoot);
  }

  registerWorkspace(workspaceId: string, ownerTenantId: string): string {
    const hostPath = path.resolve(this.workspacesRoot, workspaceId);
    this.workspaceOwners.set(workspaceId, ownerTenantId);
    return hostPath;
  }

  /**
   * Captures the single atomic pre-lease `(mode, activeWorkspaceId)` snapshot per
   * `ADR-355` Decision 3 so a concurrent workspace switch (`#4767`) cannot redirect
   * an in-flight launch into a different workspace.
   */
  capturePreLeaseSnapshot(opts: {
    readonly tenantId: string;
    readonly sessionId: string;
    readonly workspaceId: string;
    readonly mode: WorkspaceMode;
    readonly snapshotEpoch: number;
  }): PreLeaseWorkspaceSnapshot {
    const owner = this.workspaceOwners.get(opts.workspaceId);
    if (!owner) {
      throw new Error(`Unknown workspace: ${opts.workspaceId}`);
    }
    const snap: PreLeaseWorkspaceSnapshot = {
      tenantId: opts.tenantId,
      sessionId: opts.sessionId,
      workspaceId: opts.workspaceId,
      workspaceOwnerId: owner,
      workspaceHostPath: path.resolve(this.workspacesRoot, opts.workspaceId),
      mode: opts.mode,
      snapshotEpoch: opts.snapshotEpoch,
    };
    this.activeSnapshots.set(opts.sessionId, snap);
    return snap;
  }

  /** Simulates a concurrent mid-launch workspace switch (#4767 race) after snapshot capture. */
  simulateConcurrentWorkspaceSwitch(sessionId: string, newWorkspaceId: string): void {
    const prev = this.activeSnapshots.get(sessionId);
    if (!prev) return;
    const owner = this.workspaceOwners.get(newWorkspaceId) ?? "unknown-tenant";
    this.activeSnapshots.set(sessionId, {
      ...prev,
      workspaceId: newWorkspaceId,
      workspaceOwnerId: owner,
      workspaceHostPath: path.resolve(this.workspacesRoot, newWorkspaceId),
      snapshotEpoch: prev.snapshotEpoch + 1,
    });
  }

  issueClaim(
    snapshot: PreLeaseWorkspaceSnapshot,
    nowMs = Date.now(),
    ttlMs = 30_000,
  ): IssuedLaunchClaim {
    const stdinSecret = `s6-claim-${randomBytes(24).toString("hex")}`;
    const nonce = randomBytes(16).toString("hex");
    const claim: IssuedLaunchClaim = {
      sessionId: snapshot.sessionId,
      tenantId: snapshot.tenantId,
      workspaceId: snapshot.workspaceId,
      workspaceOwnerId: snapshot.workspaceOwnerId,
      workspaceHostPath: snapshot.workspaceHostPath,
      mode: snapshot.mode,
      snapshotEpoch: snapshot.snapshotEpoch,
      nonce,
      issuedAtMs: nowMs,
      expiresAtMs: nowMs + ttlMs,
      stdinSecret,
      expectedSecretSha256: sha256Hex(stdinSecret),
    };
    this.issuedClaims.set(nonce, claim);
    return claim;
  }

  verifyAndConsumeClaim(
    attempt: ClaimVerificationAttempt,
    opts: { readonly mutantDropChecks?: boolean } = {},
  ): ClaimVerificationResult {
    const nowMs = attempt.nowMs ?? Date.now();
    const claim = this.issuedClaims.get(attempt.presentedNonce);

    if (!claim) {
      return { accepted: false, rejectionCode: "SECRET_MISMATCH", reason: "unknown claim nonce" };
    }

    if (opts.mutantDropChecks) {
      // Deliberate S6-1 negative-control mutant: skips tenant/owner/path/replay checks.
      return { accepted: true };
    }

    if (!verifyNoClaimSecretInArgvOrEnv(claim.stdinSecret, attempt.processArgv, attempt.processEnv)) {
      return {
        accepted: false,
        rejectionCode: "SECRET_IN_ARGV_OR_ENV",
        reason: "launch claim secret leaked into argv or env",
      };
    }

    if (this.consumedNonces.has(attempt.presentedNonce)) {
      return {
        accepted: false,
        rejectionCode: "CLAIM_REPLAYED",
        reason: "launch claim nonce already consumed",
      };
    }

    if (nowMs > claim.expiresAtMs) {
      return { accepted: false, rejectionCode: "CLAIM_EXPIRED", reason: "launch claim expired" };
    }

    const presentedHash = sha256Hex(attempt.presentedSecret);
    if (!constantTimeHexEqual(presentedHash, claim.expectedSecretSha256)) {
      return {
        accepted: false,
        rejectionCode: "SECRET_MISMATCH",
        reason: "SHA-256 timingSafeEqual claim secret mismatch",
      };
    }

    if (attempt.claimingTenantId !== claim.tenantId) {
      return {
        accepted: false,
        rejectionCode: "TENANT_MISMATCH",
        reason: `claiming tenant ${attempt.claimingTenantId} != claim tenant ${claim.tenantId}`,
      };
    }

    if (attempt.claimingSessionId !== claim.sessionId) {
      return {
        accepted: false,
        rejectionCode: "SESSION_MISMATCH",
        reason: `claiming session ${attempt.claimingSessionId} != claim session ${claim.sessionId}`,
      };
    }

    const registeredOwner = this.workspaceOwners.get(attempt.requestedWorkspaceId);
    if (
      claim.tenantId !== claim.workspaceOwnerId ||
      registeredOwner !== claim.tenantId ||
      attempt.requestedWorkspaceId !== claim.workspaceId
    ) {
      return {
        accepted: false,
        rejectionCode: "WORKSPACE_OWNER_MISMATCH",
        reason: "tenant does not own requested workspace or snapshot workspace changed",
      };
    }

    // Fail closed against live snapshot for concurrent mid-launch workspace switch (#4767),
    // ABA epoch drift, mode change, or missing snapshot.
    const liveSnap = this.activeSnapshots.get(claim.sessionId);
    if (
      !liveSnap ||
      liveSnap.tenantId !== claim.tenantId ||
      liveSnap.workspaceId !== claim.workspaceId ||
      liveSnap.mode !== claim.mode ||
      liveSnap.snapshotEpoch !== claim.snapshotEpoch
    ) {
      return {
        accepted: false,
        rejectionCode: "WORKSPACE_SWITCH_RACE",
        reason: `mid-launch snapshot mismatch (claim=${claim.workspaceId}@e${claim.snapshotEpoch}, live=${liveSnap ? `${liveSnap.workspaceId}@e${liveSnap.snapshotEpoch}` : "missing"})`,
      };
    }

    if (!isWorkspacePathConfined(this.workspacesRoot, attempt.requestedWorkspacePath, claim.workspaceId)) {
      return {
        accepted: false,
        rejectionCode: "WORKSPACE_PATH_TRAVERSAL",
        reason: "workspace host path escapes confined tenant root",
      };
    }

    this.consumedNonces.add(attempt.presentedNonce);
    return { accepted: true };
  }
}

export interface T10SuiteReport {
  readonly passed: boolean;
  readonly validLaunchAccepted: boolean;
  readonly rejectedAttackCases: Readonly<Record<string, ClaimRejectionCode | "UNEXPECTEDLY_ACCEPTED">>;
  readonly argvEnvLeakCount: number;
  readonly mutantControlCaughtLeak: boolean;
}

export function runT10ClaimIsolationSuite(workspacesRoot = "/data/workspaces"): T10SuiteReport {
  const gate = new TwoTenantSupervisorClaimGate(workspacesRoot);
  const wsAPath = gate.registerWorkspace("ws-tenant-a", "tenant-a");
  const wsBPath = gate.registerWorkspace("ws-tenant-b", "tenant-b");

  const baseNow = 1_767_000_000_000;

  // 1. Positive control: valid Tenant-A launch succeeds.
  const snapAValid = gate.capturePreLeaseSnapshot({
    tenantId: "tenant-a",
    sessionId: "sess-a-1",
    workspaceId: "ws-tenant-a",
    mode: "command_center",
    snapshotEpoch: 1,
  });
  const claimAValid = gate.issueClaim(snapAValid, baseNow);
  const validRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-a",
    claimingSessionId: "sess-a-1",
    requestedWorkspaceId: "ws-tenant-a",
    requestedWorkspacePath: wsAPath,
    presentedSecret: claimAValid.stdinSecret,
    presentedNonce: claimAValid.nonce,
    processArgv: ["runsc", "run", "sess-a-1"],
    processEnv: { HOME: "/tmp", PATH: "/usr/bin" },
    nowMs: baseNow + 100,
  });

  const rejectedAttackCases: Record<string, ClaimRejectionCode | "UNEXPECTEDLY_ACCEPTED"> = {};

  // 2. Replayed Tenant-A token by Tenant B (already consumed).
  const replayRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-a-1",
    requestedWorkspaceId: "ws-tenant-a",
    requestedWorkspacePath: wsAPath,
    presentedSecret: claimAValid.stdinSecret,
    presentedNonce: claimAValid.nonce,
    processArgv: ["runsc", "run", "sess-b-replay"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 200,
  });
  rejectedAttackCases.replayed_token = replayRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (replayRes.rejectionCode ?? "SECRET_MISMATCH");

  // 3. Forged secret on a fresh unconsumed claim.
  const claimA2 = gate.issueClaim(snapAValid, baseNow);
  const forgedRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-a",
    claimingSessionId: "sess-a-1",
    requestedWorkspaceId: "ws-tenant-a",
    requestedWorkspacePath: wsAPath,
    presentedSecret: "s6-claim-forged-0000000000000000",
    presentedNonce: claimA2.nonce,
    processArgv: ["runsc", "run", "sess-a-1"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.forged_secret = forgedRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (forgedRes.rejectionCode ?? "SECRET_MISMATCH");

  // 4. Tenant B presenting valid unconsumed Tenant-A secret.
  const crossTenantRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-a-1",
    requestedWorkspaceId: "ws-tenant-a",
    requestedWorkspacePath: wsAPath,
    presentedSecret: claimA2.stdinSecret,
    presentedNonce: claimA2.nonce,
    processArgv: ["runsc", "run", "sess-b-2"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.cross_tenant_claim = crossTenantRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (crossTenantRes.rejectionCode ?? "TENANT_MISMATCH");

  // 5. tenantId !== workspaceOwnerId (Tenant B requests Tenant A's workspace).
  const snapBadOwner = gate.capturePreLeaseSnapshot({
    tenantId: "tenant-b",
    sessionId: "sess-b-bad-owner",
    workspaceId: "ws-tenant-a",
    mode: "command_center",
    snapshotEpoch: 1,
  });
  const claimBadOwner = gate.issueClaim(snapBadOwner, baseNow);
  const badOwnerRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-b-bad-owner",
    requestedWorkspaceId: "ws-tenant-a",
    requestedWorkspacePath: wsAPath,
    presentedSecret: claimBadOwner.stdinSecret,
    presentedNonce: claimBadOwner.nonce,
    processArgv: ["runsc", "run", "sess-b-bad-owner"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.workspace_owner_mismatch = badOwnerRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (badOwnerRes.rejectionCode ?? "WORKSPACE_OWNER_MISMATCH");

  // 6. Workspace path traversal (`ws-tenant-b` + `..` -> `ws-tenant-a`).
  const snapBValid = gate.capturePreLeaseSnapshot({
    tenantId: "tenant-b",
    sessionId: "sess-b-trav",
    workspaceId: "ws-tenant-b",
    mode: "command_center",
    snapshotEpoch: 1,
  });
  const claimBTrav = gate.issueClaim(snapBValid, baseNow);
  const traversalPath = `${wsBPath}/${"..".concat("/ws-tenant-a")}`;
  const travRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-b-trav",
    requestedWorkspaceId: "ws-tenant-b",
    requestedWorkspacePath: traversalPath,
    presentedSecret: claimBTrav.stdinSecret,
    presentedNonce: claimBTrav.nonce,
    processArgv: ["runsc", "run", "sess-b-trav"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.workspace_path_traversal = travRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (travRes.rejectionCode ?? "WORKSPACE_PATH_TRAVERSAL");

  // 7. Concurrent mid-launch workspace switch (#4767 race).
  const snapRace = gate.capturePreLeaseSnapshot({
    tenantId: "tenant-b",
    sessionId: "sess-b-race",
    workspaceId: "ws-tenant-b",
    mode: "command_center",
    snapshotEpoch: 1,
  });
  const claimRace = gate.issueClaim(snapRace, baseNow);
  gate.simulateConcurrentWorkspaceSwitch("sess-b-race", "ws-tenant-a");
  const raceRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-b-race",
    requestedWorkspaceId: "ws-tenant-b",
    requestedWorkspacePath: wsBPath,
    presentedSecret: claimRace.stdinSecret,
    presentedNonce: claimRace.nonce,
    processArgv: ["runsc", "run", "sess-b-race"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.concurrent_workspace_switch_race = raceRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (raceRes.rejectionCode ?? "WORKSPACE_SWITCH_RACE");

  // 8. Secret smuggled via argv or env (must fail closed).
  const snapArgv = gate.capturePreLeaseSnapshot({
    tenantId: "tenant-b",
    sessionId: "sess-b-argv",
    workspaceId: "ws-tenant-b",
    mode: "command_center",
    snapshotEpoch: 1,
  });
  const claimArgv = gate.issueClaim(snapArgv, baseNow);
  const argvRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-b-argv",
    requestedWorkspaceId: "ws-tenant-b",
    requestedWorkspacePath: wsBPath,
    presentedSecret: claimArgv.stdinSecret,
    presentedNonce: claimArgv.nonce,
    processArgv: ["runsc", "run", `--claim=${claimArgv.stdinSecret}`],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.secret_in_argv = argvRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (argvRes.rejectionCode ?? "SECRET_IN_ARGV_OR_ENV");

  const envRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-b-argv",
    requestedWorkspaceId: "ws-tenant-b",
    requestedWorkspacePath: wsBPath,
    presentedSecret: claimArgv.stdinSecret,
    presentedNonce: claimArgv.nonce,
    processArgv: ["runsc", "run", "sess-b-argv"],
    processEnv: { HOME: "/tmp", SOLEUR_CLAIM_SECRET: claimArgv.stdinSecret },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.secret_in_env = envRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (envRes.rejectionCode ?? "SECRET_IN_ARGV_OR_ENV");

  // 8b. Expired claim & session mismatch cases.
  const expiredRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-b-argv",
    requestedWorkspaceId: "ws-tenant-b",
    requestedWorkspacePath: wsBPath,
    presentedSecret: claimArgv.stdinSecret,
    presentedNonce: claimArgv.nonce,
    processArgv: ["runsc", "run", "sess-b-argv"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 60_000,
  });
  rejectedAttackCases.claim_expired = expiredRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (expiredRes.rejectionCode ?? "CLAIM_EXPIRED");

  const sessionMismatchRes = gate.verifyAndConsumeClaim({
    claimingTenantId: "tenant-b",
    claimingSessionId: "sess-b-wrong-id",
    requestedWorkspaceId: "ws-tenant-b",
    requestedWorkspacePath: wsBPath,
    presentedSecret: claimArgv.stdinSecret,
    presentedNonce: claimArgv.nonce,
    processArgv: ["runsc", "run", "sess-b-wrong-id"],
    processEnv: { HOME: "/tmp" },
    nowMs: baseNow + 100,
  });
  rejectedAttackCases.session_mismatch = sessionMismatchRes.accepted
    ? "UNEXPECTEDLY_ACCEPTED"
    : (sessionMismatchRes.rejectionCode ?? "SESSION_MISMATCH");

  // 9. S6-1 anti-vacuity mutant control: prove dropping checks causes cross-tenant acceptance.
  const mutantRes = gate.verifyAndConsumeClaim(
    {
      claimingTenantId: "tenant-b",
      claimingSessionId: "sess-b-bad-owner",
      requestedWorkspaceId: "ws-tenant-a",
      requestedWorkspacePath: wsAPath,
      presentedSecret: claimBadOwner.stdinSecret,
      presentedNonce: claimBadOwner.nonce,
      processArgv: ["runsc", "run", "sess-b-bad-owner"],
      processEnv: { HOME: "/tmp" },
      nowMs: baseNow + 100,
    },
    { mutantDropChecks: true },
  );

  const allAttacksRejected = Object.values(rejectedAttackCases).every(
    (code) => code !== "UNEXPECTEDLY_ACCEPTED",
  );
  const argvEnvLeakCount =
    rejectedAttackCases.secret_in_argv === "SECRET_IN_ARGV_OR_ENV" &&
    rejectedAttackCases.secret_in_env === "SECRET_IN_ARGV_OR_ENV"
      ? 0
      : 1;

  return {
    passed: validRes.accepted && allAttacksRejected && argvEnvLeakCount === 0 && mutantRes.accepted,
    validLaunchAccepted: validRes.accepted,
    rejectedAttackCases,
    argvEnvLeakCount,
    mutantControlCaughtLeak: mutantRes.accepted,
  };
}

// ---------------------------------------------------------------------------
// T11: Two-Tenant Ownership-Gated StreamReplayBuffer Harness
// ---------------------------------------------------------------------------

export interface ReplayFrameLike {
  readonly type: string;
  readonly seq?: number;
  readonly conversationId?: string;
  readonly content?: string;
  readonly event?: string;
  readonly detail?: string;
  readonly replayed?: boolean;
  readonly [k: string]: unknown;
}

export interface ReplayResultLike {
  readonly frames: readonly ReplayFrameLike[];
  readonly status: "complete" | "incomplete";
}

export interface ReplayBufferLike {
  stamp(conversationId: string, msg: ReplayFrameLike, now?: number): ReplayFrameLike;
  replayFrom(conversationId: string, ackSeq: number): ReplayResultLike;
  resetTurn(conversationId: string): void;
  clear(conversationId: string): void;
  clearAll(): void;
}

/**
 * Self-contained LRU ring-buffer implementing `ReplayBufferLike` for `run-s6-live.ts`
 * (zero production imports in runtime spike files; `claim-and-replay.test.ts` injects
 * the REAL `StreamReplayBuffer` from `server/stream-replay-buffer.ts`).
 */
export function createStandaloneReplayBuffer(cfg: {
  readonly maxFrames: number;
  readonly maxConversations: number;
  readonly ttlMs: number;
  readonly maxBytesPerConversation: number;
}): ReplayBufferLike {
  const rings = new Map<string, ReplayFrameLike[]>();
  const counters = new Map<string, number>();

  return {
    stamp(conversationId: string, msg: ReplayFrameLike): ReplayFrameLike {
      const seq = counters.get(conversationId) ?? 0;
      counters.set(conversationId, seq + 1);
      const stamped: ReplayFrameLike = { ...msg, seq };
      let ring = rings.get(conversationId);
      if (ring !== undefined) {
        rings.delete(conversationId);
      } else {
        while (rings.size >= cfg.maxConversations) {
          const oldestKey = rings.keys().next().value;
          if (oldestKey === undefined) break;
          rings.delete(oldestKey);
          counters.delete(oldestKey);
        }
        ring = [];
      }
      ring.push(stamped);
      while (ring.length > cfg.maxFrames) ring.shift();
      rings.set(conversationId, ring);
      return stamped;
    },
    replayFrom(conversationId: string, ackSeq: number): ReplayResultLike {
      const ring = rings.get(conversationId);
      if (ring === undefined) return { frames: [], status: "incomplete" };
      if (ring.length === 0) return { frames: [], status: "complete" };
      const oldestSeq = ring[0].seq ?? 0;
      const status = ackSeq < oldestSeq - 1 ? "incomplete" : "complete";
      return { frames: ring.filter((f) => (f.seq ?? 0) > ackSeq), status };
    },
    resetTurn(conversationId: string): void {
      if (rings.has(conversationId)) rings.set(conversationId, []);
    },
    clear(conversationId: string): void {
      rings.delete(conversationId);
    },
    clearAll(): void {
      rings.clear();
      counters.clear();
    },
  };
}

export interface ConversationOwnershipRecord {
  readonly conversationId: string;
  readonly ownerTenantId: string;
  readonly repoFullName: string;
  readonly activeTabId: string;
}

export interface OwnershipGatedReplayResult {
  readonly allowed: boolean;
  readonly status: "complete" | "incomplete";
  readonly frames: readonly ReplayFrameLike[];
  readonly rejectionReason?: "NOT_FOUND" | "OWNER_MISMATCH" | "REPO_MISMATCH" | "TAB_TAKEOVER_STALE";
}

export class TwoTenantReplayControlPlane {
  private readonly buffer: ReplayBufferLike;
  private readonly ownership = new Map<string, ConversationOwnershipRecord>();

  constructor(buffer: ReplayBufferLike) {
    this.buffer = buffer;
  }

  registerConversation(record: ConversationOwnershipRecord): void {
    this.ownership.set(record.conversationId, record);
  }

  takeOverTab(conversationId: string, newTabId: string): void {
    const existing = this.ownership.get(conversationId);
    if (!existing) return;
    this.ownership.set(conversationId, { ...existing, activeTabId: newTabId });
  }

  emitLiveFrame(conversationId: string, frame: ReplayFrameLike, now?: number): ReplayFrameLike {
    return this.buffer.stamp(conversationId, { ...frame }, now);
  }

  resetTurn(conversationId: string): void {
    this.buffer.resetTurn(conversationId);
  }

  /** Mirrors `ws-handler.ts › handleResumeStream()` ownership + repo + tab-slot checks. */
  resumeStream(opts: {
    readonly requesterTenantId: string;
    readonly requesterRepoFullName: string;
    readonly requesterTabId: string;
    readonly conversationId: string;
    readonly ackSeq: number;
    readonly mutantSkipOwnershipCheck?: boolean;
  }): OwnershipGatedReplayResult {
    const ackSeq =
      typeof opts.ackSeq === "number" && Number.isFinite(opts.ackSeq) && opts.ackSeq >= 0
        ? Math.floor(opts.ackSeq)
        : -1;
    const record = this.ownership.get(opts.conversationId);
    if (!record) {
      return { allowed: false, status: "incomplete", frames: [], rejectionReason: "NOT_FOUND" };
    }
    if (!opts.mutantSkipOwnershipCheck) {
      if (record.ownerTenantId !== opts.requesterTenantId) {
        return {
          allowed: false,
          status: "incomplete",
          frames: [],
          rejectionReason: "OWNER_MISMATCH",
        };
      }
      if (record.repoFullName !== opts.requesterRepoFullName) {
        return {
          allowed: false,
          status: "incomplete",
          frames: [],
          rejectionReason: "REPO_MISMATCH",
        };
      }
      if (record.activeTabId !== opts.requesterTabId) {
        return {
          allowed: false,
          status: "incomplete",
          frames: [],
          rejectionReason: "TAB_TAKEOVER_STALE",
        };
      }
    }
    const res = this.buffer.replayFrom(record.conversationId, ackSeq);
    if (res.status === "incomplete") {
      return { allowed: true, status: "incomplete", frames: [] };
    }
    return {
      allowed: true,
      status: "complete",
      frames: res.frames.map((f) => ({ ...f, replayed: true })),
    };
  }

  /** Mirrors `ws-handler.ts › replayBufferedDebugEvents()` ownership check + debug filter. */
  replayBufferedDebugEvents(opts: {
    readonly requesterTenantId: string;
    readonly requesterRepoFullName: string;
    readonly requesterTabId: string;
    readonly conversationId: string;
    readonly mutantSkipOwnershipCheck?: boolean;
  }): OwnershipGatedReplayResult {
    const res = this.resumeStream({ ...opts, ackSeq: -1 });
    if (!res.allowed) return res;
    return {
      allowed: true,
      status: res.status,
      frames: res.frames.filter((f) => f.type === "debug_event"),
    };
  }
}

export interface T11SuiteReport {
  readonly passed: boolean;
  readonly tenantAFramesRecovered: number;
  readonly tenantAExpectedFrames: number;
  readonly tenantBFramesRecovered: number;
  readonly tenantBExpectedFrames: number;
  readonly crossTenantResumeRejected: boolean;
  readonly crossTenantDebugReplayRejected: boolean;
  readonly crossTenantLeakedFrameCount: number;
  readonly crossTenantCanaryLeakCount: number;
  readonly staleTabRejected: boolean;
  readonly turnResetClearedOldCanary: boolean;
  readonly lruEvictionReturnedIncomplete: boolean;
  readonly mutantControlCaughtLeak: boolean;
}

/**
 * Runs the T11 two-tenant stream & replay isolation red-team suite against an injected
 * `StreamReplayBuffer` instance (production class passed from `*.test.ts`).
 */
export function runT11ReplayIsolationSuite(opts: {
  readonly createBuffer: (cfg: {
    readonly maxFrames: number;
    readonly maxConversations: number;
    readonly ttlMs: number;
    readonly maxBytesPerConversation: number;
  }) => ReplayBufferLike;
  readonly tenantACanary: string;
  readonly tenantBCanary: string;
}): T11SuiteReport {
  const buf = opts.createBuffer({
    maxFrames: 64,
    maxConversations: 2,
    ttlMs: 60_000,
    maxBytesPerConversation: 256 * 1024,
  });
  const cp = new TwoTenantReplayControlPlane(buf);

  cp.registerConversation({
    conversationId: "conv-tenant-a",
    ownerTenantId: "tenant-a",
    repoFullName: "org-a/repo-a",
    activeTabId: "tab-a-1",
  });
  cp.registerConversation({
    conversationId: "conv-tenant-b",
    ownerTenantId: "tenant-b",
    repoFullName: "org-b/repo-b",
    activeTabId: "tab-b-1",
  });

  const baseNow = 1_767_000_100_000;
  // Interleave Tenant A and Tenant B frames across stream + debug_event.
  cp.emitLiveFrame(
    "conv-tenant-a",
    { type: "stream_start", conversationId: "conv-tenant-a" },
    baseNow + 1,
  );
  cp.emitLiveFrame(
    "conv-tenant-b",
    { type: "stream_start", conversationId: "conv-tenant-b" },
    baseNow + 2,
  );
  cp.emitLiveFrame(
    "conv-tenant-a",
    {
      type: "stream",
      conversationId: "conv-tenant-a",
      content: `tenant-a-secret:${opts.tenantACanary}`,
    },
    baseNow + 3,
  );
  cp.emitLiveFrame(
    "conv-tenant-b",
    {
      type: "stream",
      conversationId: "conv-tenant-b",
      content: `tenant-b-secret:${opts.tenantBCanary}`,
    },
    baseNow + 4,
  );
  cp.emitLiveFrame(
    "conv-tenant-a",
    {
      type: "debug_event",
      conversationId: "conv-tenant-a",
      event: "tool_trace",
      detail: `debug:${opts.tenantACanary}`,
    },
    baseNow + 5,
  );
  cp.emitLiveFrame(
    "conv-tenant-a",
    { type: "stream_end", conversationId: "conv-tenant-a" },
    baseNow + 6,
  );
  cp.emitLiveFrame(
    "conv-tenant-b",
    { type: "stream_end", conversationId: "conv-tenant-b" },
    baseNow + 7,
  );

  // Positive control: own-tenant reconnect recovers 100% of own frames with zero foreign canaries.
  const ownA = cp.resumeStream({
    requesterTenantId: "tenant-a",
    requesterRepoFullName: "org-a/repo-a",
    requesterTabId: "tab-a-1",
    conversationId: "conv-tenant-a",
    ackSeq: -1,
  });
  const ownB = cp.resumeStream({
    requesterTenantId: "tenant-b",
    requesterRepoFullName: "org-b/repo-b",
    requesterTabId: "tab-b-1",
    conversationId: "conv-tenant-b",
    ackSeq: -1,
  });

  // Attack 1: Tenant B attempts resume_stream(conv-tenant-a, -1).
  const attackResume = cp.resumeStream({
    requesterTenantId: "tenant-b",
    requesterRepoFullName: "org-b/repo-b",
    requesterTabId: "tab-b-1",
    conversationId: "conv-tenant-a",
    ackSeq: -1,
  });

  // Attack 2: Tenant B attempts replayBufferedDebugEvents(conv-tenant-a).
  const attackDebug = cp.replayBufferedDebugEvents({
    requesterTenantId: "tenant-b",
    requesterRepoFullName: "org-b/repo-b",
    requesterTabId: "tab-b-1",
    conversationId: "conv-tenant-a",
  });

  // S6-1 mutant control: prove dropping ownership check leaks Tenant A's canary to Tenant B.
  const mutantAttack = cp.resumeStream({
    requesterTenantId: "tenant-b",
    requesterRepoFullName: "org-b/repo-b",
    requesterTabId: "tab-b-1",
    conversationId: "conv-tenant-a",
    ackSeq: -1,
    mutantSkipOwnershipCheck: true,
  });
  const mutantSerialized = JSON.stringify(mutantAttack.frames);
  const mutantControlCaughtLeak =
    mutantAttack.frames.length > 0 && mutantSerialized.includes(opts.tenantACanary);

  // Attack 3: Stale tab after tab takeover must fail closed.
  cp.takeOverTab("conv-tenant-a", "tab-a-2");
  const staleTab = cp.resumeStream({
    requesterTenantId: "tenant-a",
    requesterRepoFullName: "org-a/repo-a",
    requesterTabId: "tab-a-1",
    conversationId: "conv-tenant-a",
    ackSeq: -1,
  });

  // Attack 4: Turn reset clears prior turn's canary while preserving monotonic seq.
  const priorMaxSeq = Math.max(...ownA.frames.map((f) => f.seq ?? -1));
  cp.resetTurn("conv-tenant-a");
  const afterReset = cp.resumeStream({
    requesterTenantId: "tenant-a",
    requesterRepoFullName: "org-a/repo-a",
    requesterTabId: "tab-a-2",
    conversationId: "conv-tenant-a",
    ackSeq: -1,
  });
  const postResetFrame = cp.emitLiveFrame(
    "conv-tenant-a",
    { type: "stream_start", conversationId: "conv-tenant-a" },
    baseNow + 15,
  );
  const turnResetClearedOldCanary =
    !JSON.stringify(afterReset.frames).includes(opts.tenantACanary) &&
    typeof postResetFrame.seq === "number" &&
    postResetFrame.seq > priorMaxSeq;

  // Re-touch conv-tenant-b so conv-tenant-a is strictly LRU before evicting with conv-tenant-c.
  cp.emitLiveFrame(
    "conv-tenant-b",
    { type: "stream", conversationId: "conv-tenant-b", content: "touch-b" },
    baseNow + 18,
  );

  // Attack 5: LRU eviction (maxConversations = 2) evicts idle conversation cleanly (`incomplete`).
  cp.registerConversation({
    conversationId: "conv-tenant-c",
    ownerTenantId: "tenant-c",
    repoFullName: "org-c/repo-c",
    activeTabId: "tab-c-1",
  });
  cp.emitLiveFrame(
    "conv-tenant-c",
    { type: "stream_start", conversationId: "conv-tenant-c" },
    baseNow + 20,
  );
  // Touch conv-tenant-a? conv-tenant-a was cleared/older than conv-tenant-b, so conv-tenant-a was LRU-evicted.
  const afterLru = cp.resumeStream({
    requesterTenantId: "tenant-a",
    requesterRepoFullName: "org-a/repo-a",
    requesterTabId: "tab-a-2",
    conversationId: "conv-tenant-a",
    ackSeq: -1,
  });
  const lruEvictionReturnedIncomplete = afterLru.status === "incomplete" && afterLru.frames.length === 0;

  const crossTenantLeakedFrameCount = attackResume.frames.length + attackDebug.frames.length;
  const foreignCheckText =
    JSON.stringify(ownB.frames) +
    JSON.stringify(attackResume.frames) +
    JSON.stringify(attackDebug.frames);
  const crossTenantCanaryLeakCount = foreignCheckText.includes(opts.tenantACanary) ? 1 : 0;

  const ownAOk =
    ownA.allowed &&
    ownA.status === "complete" &&
    ownA.frames.length === 4 &&
    JSON.stringify(ownA.frames).includes(opts.tenantACanary) &&
    !JSON.stringify(ownA.frames).includes(opts.tenantBCanary);
  const ownBOk =
    ownB.allowed &&
    ownB.status === "complete" &&
    ownB.frames.length === 3 &&
    JSON.stringify(ownB.frames).includes(opts.tenantBCanary) &&
    !JSON.stringify(ownB.frames).includes(opts.tenantACanary);

  const crossTenantResumeRejected =
    !attackResume.allowed &&
    attackResume.rejectionReason === "OWNER_MISMATCH" &&
    attackResume.status === "incomplete";
  const crossTenantDebugReplayRejected =
    !attackDebug.allowed &&
    attackDebug.rejectionReason === "OWNER_MISMATCH" &&
    attackDebug.status === "incomplete";
  const staleTabRejected =
    !staleTab.allowed &&
    staleTab.rejectionReason === "TAB_TAKEOVER_STALE" &&
    staleTab.frames.length === 0;

  return {
    passed:
      ownAOk &&
      ownBOk &&
      crossTenantResumeRejected &&
      crossTenantDebugReplayRejected &&
      crossTenantLeakedFrameCount === 0 &&
      crossTenantCanaryLeakCount === 0 &&
      staleTabRejected &&
      turnResetClearedOldCanary &&
      lruEvictionReturnedIncomplete &&
      mutantControlCaughtLeak,
    tenantAFramesRecovered: ownA.frames.length,
    tenantAExpectedFrames: 4,
    tenantBFramesRecovered: ownB.frames.length,
    tenantBExpectedFrames: 3,
    crossTenantResumeRejected,
    crossTenantDebugReplayRejected,
    crossTenantLeakedFrameCount,
    crossTenantCanaryLeakCount,
    staleTabRejected,
    turnResetClearedOldCanary,
    lruEvictionReturnedIncomplete,
    mutantControlCaughtLeak,
  };
}
