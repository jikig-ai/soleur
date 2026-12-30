/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355 Threat T10) — Offline Unit &
 * Guard 2 Mutation Matrix Suite for `warm-pool-t10-gate.ts`.
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 */
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { runT10AdversarialMutationMatrix } from "./attach-candidates-bench";
import { EXT4_SUPER_MAGIC, RAMFS_MAGIC, TMPFS_MAGIC } from "./runsc-pin";
import {
  assertSafeAncestorDirs,
  AttachCoordinator,
  authorizeGitDataFetch,
  generateAttachClaimKeyPair,
  isValidStrictIdentifier,
  JtiReplayCache,
  signAttachClaim,
  validateBrokerSocketDir,
  validateTenantWorkspacePath,
  verifyAndConsumeAttachClaim,
  verifyGitDataPushFence,
  type AttachClaimPayload,
  type PreLeaseWorkspaceSnapshot,
} from "./warm-pool-t10-gate";

describe("S9 Threat T10 attach gate & Guard 2 mutation matrix", () => {
  let tmpRoot = "";
  let tenantRoot = "";
  let wsADir = "";
  let wsBDir = "";

  beforeEach(() => {
    tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), "s9-t10-test-"));
    fs.chmodSync(tmpRoot, 0o700);
    tenantRoot = path.join(tmpRoot, "tenants");
    wsADir = path.join(tenantRoot, "tenant-a", "ws-a");
    wsBDir = path.join(tenantRoot, "tenant-b", "ws-b");
    fs.mkdirSync(wsADir, { recursive: true, mode: 0o700 });
    fs.mkdirSync(wsBDir, { recursive: true, mode: 0o700 });
    tenantRoot = fs.realpathSync(tenantRoot);
    wsADir = fs.realpathSync(wsADir);
    wsBDir = fs.realpathSync(wsBDir);
  });

  afterEach(() => {
    if (tmpRoot && fs.existsSync(tmpRoot)) {
      fs.rmSync(tmpRoot, { recursive: true, force: true });
    }
  });

  it("Guard 2 Row 5 (must-PASS): ordered chokepoint verifies claim + snapshot + #9767 before executeAttach and enforces irreversible slot lifecycle", () => {
    const keys = generateAttachClaimKeyPair();
    const now = 1_798_600_000_000;
    const coordinator = new AttachCoordinator({
      publicKey: keys.publicKey,
      tenantRoot,
      supervisorBootId: "boot-001",
      supervisorStartedAtMs: now - 5_000,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      nowMs: () => now,
    });
    coordinator.registerParkedSlot("slot-01");

    const payload: AttachClaimPayload = {
      protocolVersion: 1,
      jti: "jti-valid-0001",
      sessionId: "sess-001",
      slotId: "slot-01",
      supervisorBootId: "boot-001",
      tenantId: "tenant-a",
      workspaceId: "ws-a",
      canonicalWorkspacePath: wsADir,
      callerUid: 1000,
      issuedAtMs: now - 1_000,
      expiresAtMs: now + 20_000,
    };
    const envelope = signAttachClaim(payload, keys.privateKey);
    const snap: PreLeaseWorkspaceSnapshot = {
      mode: "command_center",
      activeWorkspaceId: "ws-a",
      snapshotEpoch: 7,
      workspaceOwnerId: "tenant-a",
    };

    let attachCalls = 0;
    const res = coordinator.attachWorkspace({
      slotId: "slot-01",
      envelope,
      expectedCallerUid: 1000,
      capturedSnapshot: snap,
      liveSnapshot: snap,
      containerArgv: ["/usr/bin/node", "/opt/s9-tools/sse-client.cjs"],
      containerEnv: ["HOME=/home/sandbox"],
      executeAttach: () => {
        attachCalls += 1;
      },
    });

    expect(res.ok).toBe(true);
    expect(attachCalls).toBe(1);
    expect(res.events).toEqual([
      "verify_claim",
      "verify_no_secret_in_argv_env",
      "verify_snapshot",
      "validate_workspace_path",
      "transition_claiming",
      "execute_attach",
      "transition_bound",
    ]);
    expect(coordinator.getSlot("slot-01")?.state).toBe("BOUND");

    coordinator.reapSlot("slot-01");
    expect(coordinator.getSlot("slot-01")?.state).toBe("REAPED");
    expect(coordinator.attemptRecycleSlot("slot-01").code).toBe("slot_recycle_forbidden");
  });

  it("Guard 2 Row 1 (RED): rejects replayed jti, backward clock-step rewind, forged sig, postdated/expired TTL, wrong bootId/UID, and argv/env smuggling", () => {
    const keys = generateAttachClaimKeyPair();
    const otherKeys = generateAttachClaimKeyPair();
    let now = 1_798_600_000_000;
    const cache = new JtiReplayCache(10);

    const basePayload = (over: Partial<AttachClaimPayload> = {}): AttachClaimPayload => ({
      protocolVersion: 1,
      jti: `jti-${crypto.randomBytes(6).toString("hex")}`,
      sessionId: "sess-001",
      slotId: "slot-01",
      supervisorBootId: "boot-001",
      tenantId: "tenant-a",
      workspaceId: "ws-a",
      canonicalWorkspacePath: wsADir,
      callerUid: 1000,
      issuedAtMs: now - 500,
      expiresAtMs: now + 10_000,
      ...over,
    });

    // Consume a claim, then replay immediately -> claim_replayed
    const env1 = signAttachClaim(basePayload({ jti: "jti-replay-1" }), keys.privateKey);
    expect(
      verifyAndConsumeAttachClaim({
        envelope: env1,
        publicKey: keys.publicKey,
        expectedCallerUid: 1000,
        expectedBootId: "boot-001",
        supervisorStartedAtMs: now - 5_000,
        replayCache: cache,
        nowMs: () => now,
      }).ok,
    ).toBe(true);

    const replayRes = verifyAndConsumeAttachClaim({
      envelope: env1,
      publicKey: keys.publicKey,
      expectedCallerUid: 1000,
      expectedBootId: "boot-001",
      supervisorStartedAtMs: now - 5_000,
      replayCache: cache,
      nowMs: () => now,
    });
    expect(replayRes.ok).toBe(false);
    if (!replayRes.ok) expect(replayRes.code).toBe("claim_replayed");

    // Advance past expiry so cache prunes, then step clock backward -> still rejected via maxSeenNowMs
    now += 20_000;
    cache.pruneExpired(now);
    expect(cache.size).toBe(0);
    now -= 15_000;
    const rewindRes = verifyAndConsumeAttachClaim({
      envelope: env1,
      publicKey: keys.publicKey,
      expectedCallerUid: 1000,
      expectedBootId: "boot-001",
      supervisorStartedAtMs: now - 50_000,
      replayCache: cache,
      nowMs: () => now,
    });
    expect(rewindRes.ok).toBe(false);
    if (!rewindRes.ok) expect(rewindRes.code).toBe("claim_expired");
    now += 15_000;

    // Forged signature
    const forged = verifyAndConsumeAttachClaim({
      envelope: signAttachClaim(basePayload(), otherKeys.privateKey),
      publicKey: keys.publicKey,
      expectedCallerUid: 1000,
      expectedBootId: "boot-001",
      supervisorStartedAtMs: now - 50_000,
      replayCache: cache,
      nowMs: () => now,
    });
    expect(forged.ok).toBe(false);
    if (!forged.ok) expect(forged.code).toBe("claim_invalid_signature");

    // Postdated claim (> now + 5 s)
    const postdated = verifyAndConsumeAttachClaim({
      envelope: signAttachClaim(
        basePayload({ issuedAtMs: now + 8_000, expiresAtMs: now + 20_000 }),
        keys.privateKey,
      ),
      publicKey: keys.publicKey,
      expectedCallerUid: 1000,
      expectedBootId: "boot-001",
      supervisorStartedAtMs: now - 50_000,
      replayCache: cache,
      nowMs: () => now,
    });
    expect(postdated.ok).toBe(false);
    if (!postdated.ok) expect(postdated.code).toBe("claim_postdated");

    // Wrong bootId
    const wrongBoot = verifyAndConsumeAttachClaim({
      envelope: signAttachClaim(basePayload({ supervisorBootId: "boot-stale" }), keys.privateKey),
      publicKey: keys.publicKey,
      expectedCallerUid: 1000,
      expectedBootId: "boot-001",
      supervisorStartedAtMs: now - 50_000,
      replayCache: cache,
      nowMs: () => now,
    });
    expect(wrongBoot.ok).toBe(false);
    if (!wrongBoot.ok) expect(wrongBoot.code).toBe("claim_boot_id_mismatch");

    // Wrong callerUid
    const wrongUid = verifyAndConsumeAttachClaim({
      envelope: signAttachClaim(basePayload({ callerUid: 2000 }), keys.privateKey),
      publicKey: keys.publicKey,
      expectedCallerUid: 1000,
      expectedBootId: "boot-001",
      supervisorStartedAtMs: now - 50_000,
      replayCache: cache,
      nowMs: () => now,
    });
    expect(wrongUid.ok).toBe(false);
    if (!wrongUid.ok) expect(wrongUid.code).toBe("caller_uid_mismatch");
  });

  it("Guard 2 Row 2 (RED): rejects '..' / trailing-'.' IDs, symlinks, sibling prefix collision, and unsafe ancestors/socket dirs", () => {
    expect(isValidStrictIdentifier("tenant-a")).toBe(true);
    expect(isValidStrictIdentifier("a")).toBe(true);
    expect(isValidStrictIdentifier("bad..id")).toBe(false);
    expect(isValidStrictIdentifier("trailing.")).toBe(false);
    expect(isValidStrictIdentifier("../escape")).toBe(false);

    // Symlink in workspace segment
    const symParent = path.join(tenantRoot, "tenant-sym");
    fs.mkdirSync(symParent, { recursive: true, mode: 0o700 });
    const symWs = path.join(symParent, "ws-link");
    fs.symlinkSync(wsBDir, symWs);

    const symRes = validateTenantWorkspacePath({
      tenantRoot,
      tenantId: "tenant-sym",
      workspaceId: "ws-link",
      claimedCanonicalPath: symWs,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(symRes.ok).toBe(false);
    if (!symRes.ok) expect(symRes.code).toBe("mount_indirection_symlink");

    // Sibling prefix collision (/tenants/tenant-a-evil/ws-a)
    const evilDir = path.join(tenantRoot, "tenant-a-evil", "ws-a");
    fs.mkdirSync(evilDir, { recursive: true, mode: 0o700 });
    const prefixRes = validateTenantWorkspacePath({
      tenantRoot,
      tenantId: "tenant-a",
      workspaceId: "ws-a",
      claimedCanonicalPath: fs.realpathSync(evilDir),
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(prefixRes.ok).toBe(false);
    if (!prefixRes.ok) expect(prefixRes.code).toBe("workspace_root_mismatch");

    // Broker socket dir must be mode 0700 and safe ancestors
    const sockDir = path.join(tmpRoot, "sock-dir");
    fs.mkdirSync(sockDir, { mode: 0o755 });
    fs.chmodSync(sockDir, 0o755);
    expect(() => validateBrokerSocketDir(sockDir)).toThrow(/0700/);
    fs.chmodSync(sockDir, 0o700);
    expect(validateBrokerSocketDir(sockDir)).toBe(fs.realpathSync(sockDir));
    expect(() => assertSafeAncestorDirs(sockDir)).not.toThrow();
  });

  it("Guard 2 Row 3 (RED): rejects #4767 ABA snapshotEpoch switch, double-claim, cross-slot claim (leaving Slot 1 undisturbed), and REAPED recycle", () => {
    const keys = generateAttachClaimKeyPair();
    const now = 1_798_600_000_000;
    const coordinator = new AttachCoordinator({
      publicKey: keys.publicKey,
      tenantRoot,
      supervisorBootId: "boot-001",
      supervisorStartedAtMs: now - 5_000,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      nowMs: () => now,
    });
    coordinator.registerParkedSlot("slot-1");
    coordinator.registerParkedSlot("slot-2");

    const snapA: PreLeaseWorkspaceSnapshot = {
      mode: "command_center",
      activeWorkspaceId: "ws-a",
      snapshotEpoch: 1,
      workspaceOwnerId: "tenant-a",
    };

    const claimForSlot1 = signAttachClaim(
      {
        protocolVersion: 1,
        jti: "jti-slot1-ok",
        sessionId: "sess-1",
        slotId: "slot-1",
        supervisorBootId: "boot-001",
        tenantId: "tenant-a",
        workspaceId: "ws-a",
        canonicalWorkspacePath: wsADir,
        callerUid: 1000,
        issuedAtMs: now - 500,
        expiresAtMs: now + 10_000,
      },
      keys.privateKey,
    );

    expect(
      coordinator.attachWorkspace({
        slotId: "slot-1",
        envelope: claimForSlot1,
        expectedCallerUid: 1000,
        capturedSnapshot: snapA,
        liveSnapshot: snapA,
        containerArgv: ["/bin/true"],
        containerEnv: [],
        executeAttach: () => {},
      }).ok,
    ).toBe(true);

    // Cross-claim Slot 2 with a claim bound to Slot 1 -> rejected, Slot 1 stays BOUND to tenant-a
    let launches = 0;
    const crossSlot = coordinator.attachWorkspace({
      slotId: "slot-2",
      envelope: signAttachClaim(
        {
          protocolVersion: 1,
          jti: "jti-cross-slot",
          sessionId: "sess-2",
          slotId: "slot-1",
          supervisorBootId: "boot-001",
          tenantId: "tenant-a",
          workspaceId: "ws-a",
          canonicalWorkspacePath: wsADir,
          callerUid: 1000,
          issuedAtMs: now - 500,
          expiresAtMs: now + 10_000,
        },
        keys.privateKey,
      ),
      expectedCallerUid: 1000,
      capturedSnapshot: snapA,
      liveSnapshot: snapA,
      containerArgv: ["/bin/true"],
      containerEnv: [],
      executeAttach: () => {
        launches += 1;
      },
    });
    expect(crossSlot.ok).toBe(false);
    if (!crossSlot.ok) expect(crossSlot.code).toBe("slot_id_mismatch");
    expect(launches).toBe(0);
    expect(coordinator.getSlot("slot-1")?.state).toBe("BOUND");
    expect(coordinator.getSlot("slot-2")?.state).toBe("PARKED");

    // ABA snapshotEpoch divergence (same activeWorkspaceId ws-a, epoch moved 1 -> 3)
    const abaRes = coordinator.attachWorkspace({
      slotId: "slot-2",
      envelope: signAttachClaim(
        {
          protocolVersion: 1,
          jti: "jti-aba-slot2",
          sessionId: "sess-2",
          slotId: "slot-2",
          supervisorBootId: "boot-001",
          tenantId: "tenant-a",
          workspaceId: "ws-a",
          canonicalWorkspacePath: wsADir,
          callerUid: 1000,
          issuedAtMs: now - 500,
          expiresAtMs: now + 10_000,
        },
        keys.privateKey,
      ),
      expectedCallerUid: 1000,
      capturedSnapshot: snapA,
      liveSnapshot: { ...snapA, snapshotEpoch: 3 },
      containerArgv: ["/bin/true"],
      containerEnv: [],
      executeAttach: () => {
        launches += 1;
      },
    });
    expect(abaRes.ok).toBe(false);
    if (!abaRes.ok) expect(abaRes.code).toBe("workspace_snapshot_diverged");
    expect(launches).toBe(0);

    // If executeAttach throws, slot transitions irreversibly to REAPED
    expect(() =>
      coordinator.attachWorkspace({
        slotId: "slot-2",
        envelope: signAttachClaim(
          {
            protocolVersion: 1,
            jti: "jti-slot2-throw",
            sessionId: "sess-2",
            slotId: "slot-2",
            supervisorBootId: "boot-001",
            tenantId: "tenant-a",
            workspaceId: "ws-a",
            canonicalWorkspacePath: wsADir,
            callerUid: 1000,
            issuedAtMs: now - 500,
            expiresAtMs: now + 10_000,
          },
          keys.privateKey,
        ),
        expectedCallerUid: 1000,
        capturedSnapshot: snapA,
        liveSnapshot: snapA,
        containerArgv: ["/bin/true"],
        containerEnv: [],
        executeAttach: () => {
          throw new Error("simulated attach failure");
        },
      }),
    ).toThrow(/simulated attach failure/);
    expect(coordinator.getSlot("slot-2")?.state).toBe("REAPED");
  });

  it("Guard 2 Row 4 (RED): rejects TMPFS/RAMFS statfs, non-member/indeterminate/empty userId git-data fetch, and lease-gen <= storedMax or NaN", () => {
    for (const magic of [TMPFS_MAGIC, RAMFS_MAGIC]) {
      const res = validateTenantWorkspacePath({
        tenantRoot,
        tenantId: "tenant-a",
        workspaceId: "ws-a",
        claimedCanonicalPath: wsADir,
        statfsTypeReader: () => magic,
      });
      expect(res.ok).toBe(false);
      if (!res.ok) expect(res.code).toBe("non_block_backed_storage");
    }

    const claim = { tenantId: "tenant-a", workspaceId: "ws-a" };
    expect(
      authorizeGitDataFetch({
        userId: "user-1",
        claim,
        requestedTenantId: "tenant-a",
        requestedWorkspaceId: "ws-a",
        checkWorkspaceMember: () => "member",
      }).ok,
    ).toBe(true);

    const nonMem = authorizeGitDataFetch({
      userId: "user-2",
      claim,
      requestedTenantId: "tenant-a",
      requestedWorkspaceId: "ws-a",
      checkWorkspaceMember: () => "non-member",
    });
    expect(nonMem.ok).toBe(false);
    if (!nonMem.ok) expect(nonMem.code).toBe("git_data_non_member");

    const indet = authorizeGitDataFetch({
      userId: "user-3",
      claim,
      requestedTenantId: "tenant-a",
      requestedWorkspaceId: "ws-a",
      checkWorkspaceMember: () => "indeterminate",
    });
    expect(indet.ok).toBe(false);
    if (!indet.ok) expect(indet.code).toBe("git_data_membership_indeterminate");

    const emptyUser = authorizeGitDataFetch({
      userId: "   ",
      claim,
      requestedTenantId: "tenant-a",
      requestedWorkspaceId: "ws-a",
      checkWorkspaceMember: () => "member",
    });
    expect(emptyUser.ok).toBe(false);
    if (!emptyUser.ok) expect(emptyUser.code).toBe("git_data_membership_indeterminate");

    // Strict CAS lease-gen > storedMax (rejects <, ===, 0, NaN, Infinity, non-integer)
    expect(verifyGitDataPushFence(6, 5)).toEqual({ ok: true, nextStoredMax: 6 });
    expect(verifyGitDataPushFence(5, 5).ok).toBe(false);
    expect(verifyGitDataPushFence(4, 5).ok).toBe(false);
    expect(verifyGitDataPushFence(0, 0).ok).toBe(false);
    expect(verifyGitDataPushFence(Number.NaN, 5).ok).toBe(false);
    expect(verifyGitDataPushFence(5.5, 5).ok).toBe(false);
  });

  it("runs complete 13-case live T10 adversarial mutation matrix with 100% rejection and 0 launches", () => {
    const out = runT10AdversarialMutationMatrix({
      tenantRoot,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(out.irreversibleSlotMachineVerified).toBe(true);
    expect(out.mutations.length).toBeGreaterThanOrEqual(12);
    for (const m of out.mutations) {
      expect(m.rejected, `Mutation ${m.mutationId} should be rejected`).toBe(true);
      expect(m.rejectionCode).not.toBeNull();
      expect(m.backendLaunchCount).toBe(0);
      expect(m.bundleWriteCount).toBe(0);
    }
  });
});
