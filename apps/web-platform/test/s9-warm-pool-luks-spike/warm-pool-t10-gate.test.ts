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
import {
  EXT4_SUPER_MAGIC,
  FUSE_SUPER_MAGIC,
  HUGETLBFS_MAGIC,
  OVERLAYFS_SUPER_MAGIC,
  RAMFS_MAGIC,
  TMPFS_MAGIC,
} from "./runsc-pin";
import {
  assertSafeAncestorDirs,
  AttachCoordinator,
  authorizeGitDataFetch,
  generateAttachClaimKeyPair,
  isValidStrictIdentifier,
  JtiReplayCache,
  MAX_ATTACH_CLAIM_BYTES,
  signAttachClaim,
  validateBrokerSocketDir,
  validateTenantWorkspacePath,
  verifyAndConsumeAttachClaim,
  verifyGitDataPushFence,
  verifyNoClaimSecretInArgvOrEnv,
  type AttachClaimPayload,
  type PreLeaseWorkspaceSnapshot,
} from "./warm-pool-t10-gate";

describe("S9 Threat T10 attach gate & Guard 2 mutation matrix", () => {
  let tmpRoot = "";
  let tenantRoot = "";
  let wsADir = "";
  let wsBDir = "";

  beforeEach(() => {
    tmpRoot = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "s9-t10-test-")));
    fs.chmodSync(tmpRoot, 0o700);
    tenantRoot = path.join(tmpRoot, "tenants");
    wsADir = path.join(tenantRoot, "tenant-a", "ws-a");
    wsBDir = path.join(tenantRoot, "tenant-b", "ws-b");
    fs.mkdirSync(wsADir, { recursive: true, mode: 0o700 });
    fs.mkdirSync(wsBDir, { recursive: true, mode: 0o700 });
    fs.chmodSync(tenantRoot, 0o700);
    fs.chmodSync(path.join(tenantRoot, "tenant-a"), 0o700);
    fs.chmodSync(path.join(tenantRoot, "tenant-b"), 0o700);
    fs.chmodSync(wsADir, 0o700);
    fs.chmodSync(wsBDir, 0o700);
  });

  afterEach(() => {
    if (tmpRoot && fs.existsSync(tmpRoot)) {
      fs.rmSync(tmpRoot, { recursive: true, force: true });
    }
  });

  it("Guard 2 Row 5 (must-PASS): ordered chokepoint verifies claim + snapshot + #9767 before executeAttach and enforces irreversible slot lifecycle", () => {
    const keys = generateAttachClaimKeyPair();
    const now = 1_798_600_000_000;
    const ownerUid = process.getuid?.();
    const coordinator = new AttachCoordinator({
      publicKey: keys.publicKey,
      tenantRoot,
      supervisorBootId: "boot-001",
      supervisorStartedAtMs: now - 5_000,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      expectedOwnerUid: ownerUid,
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

    const reaped = coordinator.reapSlot("slot-01");
    expect(reaped.state).toBe("REAPED");
    expect(reaped.boundTenantId).toBeNull();
    expect(reaped.boundCanonicalPath).toBeNull();
    expect(coordinator.attemptRecycleSlot("slot-01").code).toBe("slot_recycle_forbidden");
  });

  it("Guard 2 Row 1 (RED): rejects replayed jti, clock rewind, forged/bad-encoding sig, wrong key type, oversized/TTL/expired/pre-restart/postdated/saturated claims, and argv/env smuggling (raw & encoded)", () => {
    const keys = generateAttachClaimKeyPair();
    const otherKeys = generateAttachClaimKeyPair();
    let now = 1_798_600_000_000;
    const cache = new JtiReplayCache(10);
    let seq = 0;

    const basePayload = (over: Partial<AttachClaimPayload> = {}): AttachClaimPayload => {
      seq += 1;
      return {
        protocolVersion: 1,
        jti: `jti-row1-${String(seq).padStart(4, "0")}`,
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
      };
    };

    const verify = (envelope: unknown, pubKey: crypto.KeyObject = keys.publicKey, c: JtiReplayCache = cache) =>
      verifyAndConsumeAttachClaim({
        envelope,
        publicKey: pubKey,
        expectedCallerUid: 1000,
        expectedBootId: "boot-001",
        supervisorStartedAtMs: now - 5_000,
        replayCache: c,
        nowMs: () => now,
      });

    // Consume once, then replay immediately -> claim_replayed
    const env1 = signAttachClaim(basePayload({ jti: "jti-replay-1" }), keys.privateKey);
    expect(verify(env1).ok).toBe(true);
    const replayRes = verify(env1);
    expect(replayRes.ok).toBe(false);
    if (!replayRes.ok) expect(replayRes.code).toBe("claim_replayed");

    // Advance past expiry so cache prunes, step clock backward -> rejected via maxSeenNowMs
    now += 20_000;
    cache.pruneExpired(now);
    expect(cache.size).toBe(0);
    expect(cache.highWaterNowMs).toBe(now);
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

    // Private key passed to verify -> claim_invalid_key_type
    const wrongKeyKind = verify(env1, keys.privateKey);
    expect(wrongKeyKind.ok).toBe(false);
    if (!wrongKeyKind.ok) expect(wrongKeyKind.code).toBe("claim_invalid_key_type");

    // Public key passed to sign -> throws
    expect(() => signAttachClaim(basePayload(), keys.publicKey)).toThrow(/ed25519 private key/);

    // Oversized envelope -> claim_oversized
    const oversized = verify({ payloadJson: "x".repeat(MAX_ATTACH_CLAIM_BYTES + 1), signatureBase64: "A".repeat(88) });
    expect(oversized.ok).toBe(false);
    if (!oversized.ok) expect(oversized.code).toBe("claim_oversized");

    // Invalid signature encoding -> claim_invalid_signature_encoding
    const badEnc = verify({ payloadJson: env1.payloadJson, signatureBase64: "!".repeat(88) });
    expect(badEnc.ok).toBe(false);
    if (!badEnc.ok) expect(badEnc.code).toBe("claim_invalid_signature_encoding");

    // Forged signature, TTL > 30s, expired, pre-restart, postdated, wrong bootId, wrong callerUid
    const checkCode = (p: AttachClaimPayload, expected: string, signer = keys.privateKey): void => {
      const r = verify(signAttachClaim(p, signer));
      expect(r.ok).toBe(false);
      if (!r.ok) expect(r.code).toBe(expected);
    };
    checkCode(basePayload(), "claim_invalid_signature", otherKeys.privateKey);
    checkCode(basePayload({ issuedAtMs: now - 500, expiresAtMs: now + 45_000 }), "claim_ttl_exceeded");
    checkCode(basePayload({ issuedAtMs: now - 4_000, expiresAtMs: now - 1_000 }), "claim_expired");
    checkCode(basePayload({ issuedAtMs: now - 10_000, expiresAtMs: now + 10_000 }), "claim_pre_restart");
    checkCode(basePayload({ issuedAtMs: now + 8_000, expiresAtMs: now + 20_000 }), "claim_postdated");
    checkCode(basePayload({ supervisorBootId: "boot-stale" }), "claim_boot_id_mismatch");
    checkCode(basePayload({ callerUid: 2000 }), "caller_uid_mismatch");

    // Replay cache saturation -> replay_cache_saturated
    const tinyCache = new JtiReplayCache(1);
    expect(verify(signAttachClaim(basePayload(), keys.privateKey), keys.publicKey, tinyCache).ok).toBe(true);
    const sat = verify(signAttachClaim(basePayload(), keys.privateKey), keys.publicKey, tinyCache);
    expect(sat.ok).toBe(false);
    if (!sat.ok) expect(sat.code).toBe("replay_cache_saturated");

    // Threat T2 argv/env smuggling (raw, payloadJson, jti, AND base64url/hex-encoded signature)
    const pT2 = basePayload({ jti: "jti-secret-t2" });
    const envT2 = signAttachClaim(pT2, keys.privateKey);
    const sigBase64Url = Buffer.from(envT2.signatureBase64, "base64").toString("base64url");
    expect(verifyNoClaimSecretInArgvOrEnv(envT2, pT2.jti, ["/bin/true"], ["HOME=/tmp"]).ok).toBe(true);
    expect(verifyNoClaimSecretInArgvOrEnv(envT2, pT2.jti, ["/bin/true"], [`LEAK=${envT2.payloadJson}`]).ok).toBe(false);
    expect(verifyNoClaimSecretInArgvOrEnv(envT2, pT2.jti, ["/bin/true"], [`JTI=${pT2.jti}`]).ok).toBe(false);
    expect(verifyNoClaimSecretInArgvOrEnv(envT2, pT2.jti, [`--tok=${sigBase64Url}`], []).ok).toBe(false);
  });

  it("Guard 2 Row 2 (RED): rejects bad IDs, symlinks, sibling prefix collision, group-writable ancestors/tenant dirs, sticky leaf, and bad socket modes", () => {
    expect(isValidStrictIdentifier("tenant-a")).toBe(true);
    expect(isValidStrictIdentifier("a")).toBe(true);
    expect(isValidStrictIdentifier("bad..id")).toBe(false);
    expect(isValidStrictIdentifier("trailing.")).toBe(false);
    expect(isValidStrictIdentifier("../escape")).toBe(false);

    // Symlink in workspace segment
    const symParent = path.join(tenantRoot, "tenant-sym");
    fs.mkdirSync(symParent, { recursive: true, mode: 0o700 });
    fs.chmodSync(symParent, 0o700);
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

    // Group-writable tenantDir segment must fail closed
    fs.chmodSync(path.join(tenantRoot, "tenant-a"), 0o770);
    const writableTenant = validateTenantWorkspacePath({
      tenantRoot,
      tenantId: "tenant-a",
      workspaceId: "ws-a",
      claimedCanonicalPath: wsADir,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(writableTenant.ok).toBe(false);
    if (!writableTenant.ok) expect(writableTenant.code).toBe("unsafe_ancestor_dir");
    fs.chmodSync(path.join(tenantRoot, "tenant-a"), 0o700);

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

    // assertSafeAncestorDirs negative controls: group-writable dir, sticky leaf 01777, wrong UID
    const writableDir = path.join(tmpRoot, "writable-dir");
    fs.mkdirSync(writableDir, { mode: 0o775 });
    fs.chmodSync(writableDir, 0o775);
    expect(() => assertSafeAncestorDirs(writableDir)).toThrow(/group\/world-writable/);
    fs.chmodSync(writableDir, 0o1777);
    expect(() => assertSafeAncestorDirs(writableDir)).toThrow(/group\/world-writable leaf/);
    fs.chmodSync(writableDir, 0o700);
    expect(() => assertSafeAncestorDirs(writableDir, 999_999)).toThrow(/UID/);

    // Broker socket dir must be strict 0700 without group/world or sticky/setgid special bits
    const sockDir = path.join(tmpRoot, "sock-dir");
    fs.mkdirSync(sockDir, { mode: 0o755 });
    fs.chmodSync(sockDir, 0o755);
    expect(() => validateBrokerSocketDir(sockDir)).toThrow(/0700/);
    fs.chmodSync(sockDir, 0o1700);
    expect(() => validateBrokerSocketDir(sockDir)).toThrow(/special bits/);
    fs.chmodSync(sockDir, 0o700);
    expect(validateBrokerSocketDir(sockDir, process.getuid?.())).toBe(fs.realpathSync(sockDir));
  });

  it("Guard 2 Row 3 (RED): rejects #4767 ABA switch, double-claim, cross-slot claim, REAPED attach/recycle, and re-entrant reapSlot resurrection", () => {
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
    coordinator.registerParkedSlot("slot-3");

    const snapA: PreLeaseWorkspaceSnapshot = {
      mode: "command_center",
      activeWorkspaceId: "ws-a",
      snapshotEpoch: 1,
      workspaceOwnerId: "tenant-a",
    };

    const makeClaim = (jti: string, slotId: string) =>
      signAttachClaim(
        {
          protocolVersion: 1,
          jti,
          sessionId: `sess-${slotId}`,
          slotId,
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
        envelope: makeClaim("jti-slot1-ok", "slot-1"),
        expectedCallerUid: 1000,
        capturedSnapshot: snapA,
        liveSnapshot: snapA,
        containerArgv: ["/bin/true"],
        containerEnv: [],
        executeAttach: () => {},
      }).ok,
    ).toBe(true);

    // Double-claim already BOUND slot-1 -> slot_already_claimed
    const dbl = coordinator.attachWorkspace({
      slotId: "slot-1",
      envelope: makeClaim("jti-slot1-dbl", "slot-1"),
      expectedCallerUid: 1000,
      capturedSnapshot: snapA,
      liveSnapshot: snapA,
      containerArgv: ["/bin/true"],
      containerEnv: [],
      executeAttach: () => {},
    });
    expect(dbl.ok).toBe(false);
    if (!dbl.ok) expect(dbl.code).toBe("slot_already_claimed");

    // Cross-claim Slot 2 with claim bound to Slot 1 -> slot_id_mismatch; Slot 1 undisturbed
    let launches = 0;
    const crossSlot = coordinator.attachWorkspace({
      slotId: "slot-2",
      envelope: makeClaim("jti-cross-slot", "slot-1"),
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

    // ABA snapshotEpoch divergence
    const abaRes = coordinator.attachWorkspace({
      slotId: "slot-2",
      envelope: makeClaim("jti-aba-slot2", "slot-2"),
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

    // executeAttach throw -> REAPED, subsequent attach -> slot_recycle_forbidden
    expect(() =>
      coordinator.attachWorkspace({
        slotId: "slot-2",
        envelope: makeClaim("jti-slot2-throw", "slot-2"),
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

    const reapedAttach = coordinator.attachWorkspace({
      slotId: "slot-2",
      envelope: makeClaim("jti-slot2-reattach", "slot-2"),
      expectedCallerUid: 1000,
      capturedSnapshot: snapA,
      liveSnapshot: snapA,
      containerArgv: ["/bin/true"],
      containerEnv: [],
      executeAttach: () => {},
    });
    expect(reapedAttach.ok).toBe(false);
    if (!reapedAttach.ok) expect(reapedAttach.code).toBe("slot_recycle_forbidden");

    // Re-entrant reapSlot inside executeAttach must NEVER resurrect slot to BOUND
    const reentrant = coordinator.attachWorkspace({
      slotId: "slot-3",
      envelope: makeClaim("jti-slot3-reentrant", "slot-3"),
      expectedCallerUid: 1000,
      capturedSnapshot: snapA,
      liveSnapshot: snapA,
      containerArgv: ["/bin/true"],
      containerEnv: [],
      executeAttach: () => {
        coordinator.reapSlot("slot-3");
      },
    });
    expect(reentrant.ok).toBe(false);
    if (!reentrant.ok) expect(reentrant.code).toBe("slot_recycle_forbidden");
    expect(coordinator.getSlot("slot-3")?.state).toBe("REAPED");
  });

  it("Guard 2 Row 4 (RED): rejects TMPFS/RAMFS/OVERLAYFS/HUGETLBFS/FUSE, non-member/indeterminate git-data fetch, stale lease-gen, and D0 ref namespace violations", () => {
    for (const magic of [
      TMPFS_MAGIC,
      RAMFS_MAGIC,
      OVERLAYFS_SUPER_MAGIC,
      HUGETLBFS_MAGIC,
      FUSE_SUPER_MAGIC,
    ]) {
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

    // Mirrors git-data-pre-receive.sh: > advances, === is idempotent retry, < / 0 / NaN / D0 mismatch reject
    expect(verifyGitDataPushFence(6, 5)).toEqual({
      ok: true,
      nextStoredMax: 6,
      idempotentRetry: false,
    });
    expect(verifyGitDataPushFence(5, 5)).toEqual({
      ok: true,
      nextStoredMax: 5,
      idempotentRetry: true,
    });
    expect(verifyGitDataPushFence(4, 5).ok).toBe(false);
    expect(verifyGitDataPushFence(0, 0).ok).toBe(false);
    expect(verifyGitDataPushFence(Number.NaN, 5).ok).toBe(false);
    expect(verifyGitDataPushFence(5.5, 5).ok).toBe(false);
    const nsBad = verifyGitDataPushFence(6, 5, {
      worktreeId: "wt-a",
      refName: "refs/heads/main",
    });
    expect(nsBad.ok).toBe(false);
    if (!nsBad.ok) expect(nsBad.code).toBe("git_data_ref_namespace_violation");
    expect(
      verifyGitDataPushFence(6, 5, {
        worktreeId: "wt-a",
        refName: "refs/soleur/worktrees/wt-a/",
      }).ok,
    ).toBe(false);
    expect(
      verifyGitDataPushFence(6, 5, {
        worktreeId: "wt-a",
        refName: "refs/soleur/worktrees/wt-a/../wt-b/main",
      }).ok,
    ).toBe(false);
    expect(
      verifyGitDataPushFence(6, 5, {
        worktreeId: "wt-a",
        refName: "refs/soleur/worktrees/wt-a/main",
      }).ok,
    ).toBe(true);
  });

  it("runs complete 13-case live T10 adversarial mutation matrix pinning every exact rejectionCode and 0 launches", () => {
    const out = runT10AdversarialMutationMatrix({
      tenantRoot,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(out.irreversibleSlotMachineVerified).toBe(true);
    const expectedCodes: Record<string, string> = {
      m01_cross_tenant_workspace_swap: "workspace_snapshot_diverged",
      m02_forged_ed25519_sig: "claim_invalid_signature",
      m03_replayed_jti: "claim_replayed",
      m04_backward_clock_step_jti_rewind: "claim_expired",
      m05_postdated_claim: "claim_postdated",
      m06_wrong_boot_id: "claim_boot_id_mismatch",
      m07_wrong_caller_uid: "caller_uid_mismatch",
      m08_claim_secret_in_argv_env: "claim_secret_in_argv_or_env",
      m09_symlink_bind_indirection: "mount_indirection_symlink",
      m10_aba_snapshot_epoch_switch: "workspace_snapshot_diverged",
      m11_double_claim_bound_slot: "slot_already_claimed",
      m12_reaped_slot_attach_and_recycle: "slot_recycle_forbidden",
      m13_git_data_non_member_and_stale_lease_gen: "stale_lease_gen",
    };
    expect(out.mutations.length).toBe(Object.keys(expectedCodes).length);
    for (const m of out.mutations) {
      expect(m.rejected, `Mutation ${m.mutationId} should be rejected`).toBe(true);
      expect(m.rejectionCode).toBe(expectedCodes[m.mutationId]);
      expect(m.backendLaunchCount).toBe(0);
      expect(m.bundleWriteCount).toBe(0);
    }
  });
});
