/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Offline Unit & Guard 2 Tests:
 * Domain-separated Ed25519 launch claims, #9767 workspace bind-source hardening,
 * multiplexed kernel SO_PEERCRED UDS server, supervisor state/reaper/reconciler,
 * and persistent pure-JS node:http UDS streaming bridge.
 */
import crypto from "node:crypto";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { z } from "zod/v4";
import {
  assertBlockBackedFilesystem,
  buildS2OciConfig,
  EXT4_SUPER_MAGIC,
  RAMFS_MAGIC,
  TMPFS_MAGIC,
  validateOciConfigNoDevices,
} from "./runsc-pin";
import {
  assertSafeAncestorDirs,
  generateLaunchClaimKeyPair,
  JtiReplayCache,
  signLaunchClaim,
  validateBrokerSocketDir,
  validateTenantWorkspacePath,
  verifyAndConsumeLaunchClaim,
  type LaunchClaimPayload,
} from "./launch-claim";
import { startPeercredSupervisorServer } from "./peercred-server";
import {
  S2SupervisorDaemon,
  type RuntimeSandboxListing,
  type SandboxHandle,
  type SandboxLaunchSpec,
  type SandboxRuntimeBackend,
} from "./supervisor-daemon";
import {
  startHermeticAnthropicSseUpstream,
  startPersistentUdsBridge,
  startUdsModelBroker,
  verifyBridgeCutShortReset,
} from "./uds-streaming-bridge";

const tmpRoots: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tmpRoots.push(dir);
  return dir;
}

afterEach(() => {
  while (tmpRoots.length > 0) {
    const dir = tmpRoots.pop();
    if (dir && fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe("S2 Phase 1 — Ed25519 Launch Claims & #9767 Bind-Source Hardening", () => {
  it("verifies valid domain-separated raw-byte Ed25519 claim and rejects replay, tamper, expiry, post-dating, pre-restart, and UID mismatch", () => {
    const { privateKey, publicKey } = generateLaunchClaimKeyPair();
    const now = 1_767_000_000_000;
    const supervisorStartedAtMs = now - 10_000;
    const replayCache = new JtiReplayCache(10_000);

    const basePayload: LaunchClaimPayload = {
      protocolVersion: 1,
      jti: "jti-0001",
      tenantId: "tenant-alpha",
      workspaceId: "ws-01",
      canonicalWorkspacePath: "/data/tenants/tenant-alpha/ws-01",
      callerUid: 1001,
      issuedAtMs: now - 1_000,
      expiresAtMs: now + 20_000,
    };

    const envelope = signLaunchClaim(basePayload, privateKey);

    const verified = verifyAndConsumeLaunchClaim({
      envelope,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(verified.ok).toBe(true);
    if (verified.ok) {
      expect(verified.claim.jti).toBe("jti-0001");
      expect(verified.claim.tenantId).toBe("tenant-alpha");
    }

    // Mutation Row 1a: immediate replay of consumed jti fails closed.
    const replayed = verifyAndConsumeLaunchClaim({
      envelope,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now + 10,
    });
    expect(replayed.ok).toBe(false);
    if (!replayed.ok) expect(replayed.code).toBe("claim_replayed");

    // Mutation Row 1b: tampered payload bytes fail signature check BEFORE JSON.parse.
    const tampered = {
      payloadJson: envelope.payloadJson.replace("ws-01", "ws-02"),
      signatureBase64: envelope.signatureBase64,
    };
    const tamperedRes = verifyAndConsumeLaunchClaim({
      envelope: tampered,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(tamperedRes.ok).toBe(false);
    if (!tamperedRes.ok) expect(tamperedRes.code).toBe("claim_invalid_signature");

    // Mutation Row 1c: pre-restart claim (issuedAtMs < supervisorStartedAtMs) fails closed.
    const preRestartEnv = signLaunchClaim(
      {
        ...basePayload,
        jti: "jti-pre-restart",
        issuedAtMs: supervisorStartedAtMs - 1,
        expiresAtMs: supervisorStartedAtMs + 20_000,
      },
      privateKey,
    );
    const preRestartRes = verifyAndConsumeLaunchClaim({
      envelope: preRestartEnv,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(preRestartRes.ok).toBe(false);
    if (!preRestartRes.ok) expect(preRestartRes.code).toBe("claim_pre_restart");

    // Mutation Row 1d: post-dated claim (issuedAtMs > now + 5_000) fails closed.
    const postDatedEnv = signLaunchClaim(
      {
        ...basePayload,
        jti: "jti-post-dated",
        issuedAtMs: now + 6_000,
        expiresAtMs: now + 26_000,
      },
      privateKey,
    );
    const postDatedRes = verifyAndConsumeLaunchClaim({
      envelope: postDatedEnv,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(postDatedRes.ok).toBe(false);
    if (!postDatedRes.ok) expect(postDatedRes.code).toBe("claim_postdated");

    // Mutation Row 1e: TTL > 30_000 ms fails closed.
    const longTtlEnv = signLaunchClaim(
      {
        ...basePayload,
        jti: "jti-long-ttl",
        issuedAtMs: now,
        expiresAtMs: now + 31_000,
      },
      privateKey,
    );
    const longTtlRes = verifyAndConsumeLaunchClaim({
      envelope: longTtlEnv,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(longTtlRes.ok).toBe(false);
    if (!longTtlRes.ok) expect(longTtlRes.code).toBe("claim_ttl_exceeded");

    // Mutation Row 3a: SO_PEERCRED UID mismatch fails closed without consuming jti.
    const uidEnv = signLaunchClaim({ ...basePayload, jti: "jti-uid-mismatch" }, privateKey);
    const uidRes = verifyAndConsumeLaunchClaim({
      envelope: uidEnv,
      publicKey,
      peerUid: 1002,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(uidRes.ok).toBe(false);
    if (!uidRes.ok) expect(uidRes.code).toBe("peercred_uid_mismatch");
    // Prove jti-uid-mismatch was NOT consumed by the failed UID check.
    const uidRetryOk = verifyAndConsumeLaunchClaim({
      envelope: uidEnv,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(uidRetryOk.ok).toBe(true);

    // Expired claim fails closed with claim_expired.
    const expiredEnv = signLaunchClaim(
      {
        ...basePayload,
        jti: "jti-expired-1",
        issuedAtMs: supervisorStartedAtMs + 100,
        expiresAtMs: supervisorStartedAtMs + 500,
      },
      privateKey,
    );
    const expiredRes = verifyAndConsumeLaunchClaim({
      envelope: expiredEnv,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(expiredRes.ok).toBe(false);
    if (!expiredRes.ok) expect(expiredRes.code).toBe("claim_expired");

    // Signed callerPid enforced unconditionally (fail closed on mismatch or missing peerPid).
    const pidEnv = signLaunchClaim({ ...basePayload, jti: "jti-pid-1", callerPid: 4242 }, privateKey);
    const pidMismatch = verifyAndConsumeLaunchClaim({
      envelope: pidEnv,
      publicKey,
      peerUid: 1001,
      peerPid: 9999,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(pidMismatch.ok).toBe(false);
    if (!pidMismatch.ok) expect(pidMismatch.code).toBe("peercred_pid_mismatch");

    const missingPidWhenEnforced = verifyAndConsumeLaunchClaim({
      envelope: signLaunchClaim({ ...basePayload, jti: "jti-pid-req" }, privateKey),
      publicKey,
      peerUid: 1001,
      peerPid: 4242,
      enforceCallerPid: true,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(missingPidWhenEnforced.ok).toBe(false);
    if (!missingPidWhenEnforced.ok) expect(missingPidWhenEnforced.code).toBe("peercred_pid_mismatch");

    // Positive control: matching callerPid with enforceCallerPid=true succeeds.
    const pidMatchOk = verifyAndConsumeLaunchClaim({
      envelope: pidEnv,
      publicKey,
      peerUid: 1001,
      peerPid: 4242,
      enforceCallerPid: true,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(pidMatchOk.ok).toBe(true);

    // Boot ID mismatch fails closed when expectedBootId is set; positive control succeeds.
    const bootMismatch = verifyAndConsumeLaunchClaim({
      envelope: signLaunchClaim(
        { ...basePayload, jti: "jti-boot-1", supervisorBootId: "boot-old" },
        privateKey,
      ),
      publicKey,
      peerUid: 1001,
      expectedBootId: "boot-new",
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(bootMismatch.ok).toBe(false);
    if (!bootMismatch.ok) expect(bootMismatch.code).toBe("claim_boot_id_mismatch");

    const bootMatchOk = verifyAndConsumeLaunchClaim({
      envelope: signLaunchClaim(
        { ...basePayload, jti: "jti-boot-ok", supervisorBootId: "boot-new" },
        privateKey,
      ),
      publicKey,
      peerUid: 1001,
      expectedBootId: "boot-new",
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(bootMatchOk.ok).toBe(true);

    // Monotonic JtiReplayCache blocks backward clock jump replay and non-finite expiresAtMs.
    const monoCache = new JtiReplayCache(4);
    expect(monoCache.tryConsume("jti-m1", 1000, 500).ok).toBe(true);
    monoCache.pruneExpired(2000);
    expect(monoCache.size).toBe(0);
    const backJump = monoCache.tryConsume("jti-m1", 1000, 600);
    expect(backJump.ok).toBe(false);
    if (!backJump.ok) expect(backJump.code).toBe("claim_expired");
    expect(monoCache.tryConsume("jti-nan", Number.NaN, 2000).ok).toBe(false);

    // Replay cache saturation fails closed instead of evicting live jtis.
    const tinyCache = new JtiReplayCache(1);
    const envA = signLaunchClaim({ ...basePayload, jti: "jti-cap-1" }, privateKey);
    const envB = signLaunchClaim({ ...basePayload, jti: "jti-cap-2" }, privateKey);
    expect(
      verifyAndConsumeLaunchClaim({
        envelope: envA,
        publicKey,
        peerUid: 1001,
        supervisorStartedAtMs,
        replayCache: tinyCache,
        nowMs: () => now,
      }).ok,
    ).toBe(true);
    const satRes = verifyAndConsumeLaunchClaim({
      envelope: envB,
      publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache: tinyCache,
      nowMs: () => now,
    });
    expect(satRes.ok).toBe(false);
    if (!satRes.ok) expect(satRes.code).toBe("replay_cache_saturated");

    // Non-Ed25519 key rejected fail-closed.
    const rsaPair = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
    const badKeyRes = verifyAndConsumeLaunchClaim({
      envelope: signLaunchClaim({ ...basePayload, jti: "jti-rsa" }, privateKey),
      publicKey: rsaPair.publicKey,
      peerUid: 1001,
      supervisorStartedAtMs,
      replayCache,
      nowMs: () => now,
    });
    expect(badKeyRes.ok).toBe(false);
    if (!badKeyRes.ok) expect(badKeyRes.code).toBe("claim_invalid_key_type");
  });

  it("enforces #9767 ID regex, supervisor-parented workspace-root binding, downward lstatSync, trailing-sep prefix check, and subrepo cwd confinement", () => {
    const root = makeTempDir("s2-tenants-");
    const wsA = path.join(root, "tenant-a", "ws-1");
    const subrepo = path.join(wsA, "packages", "app");
    fs.mkdirSync(subrepo, { recursive: true });
    const wsB = path.join(root, "tenant-a", "ws-2");
    fs.mkdirSync(wsB, { recursive: true });
    const prefixEvil = path.join(root, "tenant-a-evil", "ws-1");
    fs.mkdirSync(prefixEvil, { recursive: true });
    const symlinkWs = path.join(root, "tenant-a", "ws-link");
    fs.symlinkSync("/", symlinkWs);

    const ext4Statfs = () => EXT4_SUPER_MAGIC;

    const ok = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "tenant-a",
      workspaceId: "ws-1",
      claimedCanonicalWorkspacePath: wsA,
      subrepoRelPath: "packages/app",
      statfsTypeReader: ext4Statfs,
    });
    expect(ok.ok).toBe(true);
    if (ok.ok) {
      expect(ok.workspaceHostRoot).toBe(fs.realpathSync(wsA));
      expect(ok.containerCwd).toBe("/workspace/packages/app");
    }

    const linkRes = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "tenant-a",
      workspaceId: "ws-link",
      claimedCanonicalWorkspacePath: symlinkWs,
      statfsTypeReader: ext4Statfs,
    });
    expect(linkRes.ok).toBe(false);
    if (!linkRes.ok) expect(linkRes.code).toBe("mount_indirection_symlink");

    const swapRes = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "tenant-a",
      workspaceId: "ws-1",
      claimedCanonicalWorkspacePath: wsB,
      statfsTypeReader: ext4Statfs,
    });
    expect(swapRes.ok).toBe(false);
    if (!swapRes.ok) expect(swapRes.code).toBe("workspace_root_mismatch");

    const prefixRes = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "tenant-a",
      workspaceId: "ws-1",
      claimedCanonicalWorkspacePath: prefixEvil,
      statfsTypeReader: ext4Statfs,
    });
    expect(prefixRes.ok).toBe(false);
    if (!prefixRes.ok) expect(prefixRes.code).toBe("workspace_root_mismatch");

    const badIdRes = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "../escape",
      workspaceId: "ws-1",
      claimedCanonicalWorkspacePath: wsA,
      statfsTypeReader: ext4Statfs,
    });
    expect(badIdRes.ok).toBe(false);
    if (!badIdRes.ok) expect(badIdRes.code).toBe("invalid_identifier");

    const tmpfsRes = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "tenant-a",
      workspaceId: "ws-1",
      claimedCanonicalWorkspacePath: wsA,
      statfsTypeReader: () => TMPFS_MAGIC,
    });
    expect(tmpfsRes.ok).toBe(false);
    if (!tmpfsRes.ok) expect(tmpfsRes.code).toBe("non_block_backed_storage");

    // subrepoRelPath traversal and symlink inside workspace rejected fail-closed.
    const subTraversal = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "tenant-a",
      workspaceId: "ws-1",
      claimedCanonicalWorkspacePath: wsA,
      subrepoRelPath: "../ws-2",
      statfsTypeReader: ext4Statfs,
    });
    expect(subTraversal.ok).toBe(false);
    if (!subTraversal.ok) expect(subTraversal.code).toBe("invalid_subrepo_path");

    const subSym = path.join(wsA, "packages", "escape-link");
    fs.symlinkSync(wsB, subSym);
    const subSymRes = validateTenantWorkspacePath({
      tenantRoot: root,
      tenantId: "tenant-a",
      workspaceId: "ws-1",
      claimedCanonicalWorkspacePath: wsA,
      subrepoRelPath: "packages/escape-link",
      statfsTypeReader: ext4Statfs,
    });
    expect(subSymRes.ok).toBe(false);
    if (!subSymRes.ok) expect(subSymRes.code).toBe("mount_indirection_symlink");

    const brokerDir = path.join(root, "broker");
    fs.mkdirSync(brokerDir, { mode: 0o700 });
    expect(validateBrokerSocketDir(brokerDir, process.getuid?.() ?? 0).ok).toBe(true);
    const badBroker = path.join(root, "broker-world");
    fs.mkdirSync(badBroker, { mode: 0o777 });
    fs.chmodSync(badBroker, 0o777);
    expect(validateBrokerSocketDir(badBroker, process.getuid?.() ?? 0).ok).toBe(false);
  });

  it("extracts kernel SO_PEERCRED (=iII) and double-stat /proc starttime across concurrent clients, rejecting non-allowlisted UIDs", async () => {
    const dir = makeTempDir("s2-peercred-");
    fs.chmodSync(dir, 0o700);
    const sockPath = path.join(dir, "sup.sock");
    const myUid = process.getuid?.() ?? 0;

    const disconnects: { readonly connId: number; readonly reason: string }[] = [];
    const server = await startPeercredSupervisorServer({
      socketPath: sockPath,
      allowedCallerUids: [myUid],
      onRequest: async (req) => ({
        response: {
          ok: true,
          echoPid: req.peer.pid,
          echoUid: req.peer.uid,
          echoPayload: req.rawLine,
        },
        keepOpen: req.rawLine.includes('"keep":true'),
      }),
      onPeerDisconnect: (connId, _peer, reason) => {
        disconnects.push({ connId, reason });
      },
    });

    const jsonObjSchema = z.record(z.string(), z.unknown());

    try {
      const sendOne = (line: string) =>
        new Promise<Record<string, unknown>>((resolve, reject) => {
          const client = net.createConnection(sockPath, () => {
            client.write(`${line}\n`);
          });
          let buf = "";
          client.setEncoding("utf8");
          client.on("data", (chunk) => {
            buf += chunk;
            const nl = buf.indexOf("\n");
            if (nl >= 0) {
              client.end();
              resolve(jsonObjSchema.parse(JSON.parse(buf.slice(0, nl))));
            }
          });
          client.on("error", reject);
        });

      const [r1, r2, oversized, trailing] = await Promise.all([
        sendOne(JSON.stringify({ op: "ping", n: 1 })),
        sendOne(JSON.stringify({ op: "ping", n: 2 })),
        sendOne("x".repeat(70_000)),
        new Promise<Record<string, unknown>>((resolve, reject) => {
          const client = net.createConnection(sockPath, () => {
            client.write('{"op":"ping"}\ntrailing-bytes');
          });
          let buf = "";
          client.setEncoding("utf8");
          client.on("data", (chunk) => {
            buf += chunk;
            const nl = buf.indexOf("\n");
            if (nl >= 0) {
              client.end();
              resolve(jsonObjSchema.parse(JSON.parse(buf.slice(0, nl))));
            }
          });
          client.on("error", reject);
        }),
      ]);
      expect(r1.ok).toBe(true);
      expect(r1.echoPid).toBe(process.pid);
      expect(r1.echoUid).toBe(myUid);
      expect(r2.ok).toBe(true);
      expect(r2.echoPid).toBe(process.pid);
      expect(oversized.code).toBe("frame_oversized");
      expect(trailing.code).toBe("unexpected_trailing_bytes");

      // Keep-open disconnect triggers onPeerDisconnect promptly on EOF.
      await new Promise<void>((resolve, reject) => {
        const client = net.createConnection(sockPath, () => {
          client.write('{"op":"ping","keep":true}\n');
        });
        let buf = "";
        client.setEncoding("utf8");
        client.on("data", (chunk) => {
          buf += chunk;
          if (buf.includes("\n")) {
            client.destroy();
            resolve();
          }
        });
        client.on("error", reject);
      });
      const discDeadline = Date.now() + 1_500;
      while (disconnects.length === 0 && Date.now() < discDeadline) {
        await new Promise((r) => setTimeout(r, 20));
      }
      expect(disconnects.length).toBeGreaterThanOrEqual(1);
    } finally {
      await server.close();
    }

    // Refuse non-socket path at socketPath and permissive parent directory.
    const notSockPath = path.join(dir, "regular-file.sock");
    fs.writeFileSync(notSockPath, "not-a-socket", "utf8");
    await expect(
      startPeercredSupervisorServer({
        socketPath: notSockPath,
        allowedCallerUids: [myUid],
        onRequest: async () => ({ ok: true }),
      }),
    ).rejects.toThrow(/existing_path_not_socket/);

    const permDir = makeTempDir("s2-peercred-perm-");
    fs.chmodSync(permDir, 0o777);
    await expect(
      startPeercredSupervisorServer({
        socketPath: path.join(permDir, "s.sock"),
        allowedCallerUids: [myUid],
        onRequest: async () => ({ ok: true }),
      }),
    ).rejects.toThrow(/too permissive/);

    let handlerCalls = 0;
    const lockedServer = await startPeercredSupervisorServer({
      socketPath: sockPath,
      allowedCallerUids: [myUid + 9999],
      onRequest: async () => {
        handlerCalls += 1;
        return { ok: true };
      },
    });
    try {
      const denied = await new Promise<Record<string, unknown>>((resolve, reject) => {
        const client = net.createConnection(sockPath, () => {
          client.write(`${JSON.stringify({ op: "ping" })}\n`);
        });
        let buf = "";
        client.setEncoding("utf8");
        client.on("data", (chunk) => {
          buf += chunk;
          const nl = buf.indexOf("\n");
          if (nl >= 0) {
            client.end();
            resolve(jsonObjSchema.parse(JSON.parse(buf.slice(0, nl))));
          }
        });
        client.on("error", reject);
      });
      expect(denied.ok).toBe(false);
      expect(denied.code).toBe("peercred_uid_denied");
      expect(handlerCalls).toBe(0);
    } finally {
      await lockedServer.close();
    }
  });
});

describe("S2 Phase 1 — runsc-pin OCI RLIMIT_NPROC, no-rbind, and bigint statfs", () => {
  it("rejects tmpfs and ramfs via bigint statfs without 32-bit signed overflow", () => {
    expect(() => assertBlockBackedFilesystem("/any", () => TMPFS_MAGIC)).toThrow();
    expect(() => assertBlockBackedFilesystem("/any", () => RAMFS_MAGIC)).toThrow();
    expect(assertBlockBackedFilesystem("/any", () => EXT4_SUPER_MAGIC).fsName).toBe("ext4");
  });

  it("builds hardened OCI config with RLIMIT_NPROC=256, non-rbind workspace bind, and required namespaces", () => {
    const cfg = buildS2OciConfig({
      args: ["/bin/true"],
      workspaceHostDir: "/data/tenants/t1/ws1",
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: (p) => p === "/usr" || p === "/bin",
    });
    expect(() => validateOciConfigNoDevices(cfg)).not.toThrow();
    expect(cfg.process.rlimits.some((r) => r.type === "RLIMIT_NPROC" && r.hard === 256)).toBe(true);
    const wsMount = cfg.mounts.find((m) => m.destination === "/workspace");
    expect(wsMount?.options).toContain("bind");
    expect(wsMount?.options).not.toContain("rbind");
    expect(wsMount?.options).toContain("nodev");
    expect(wsMount?.options).toContain("nosuid");
  });
});

class FakeRuntimeBackend implements SandboxRuntimeBackend {
  readonly launched: SandboxLaunchSpec[] = [];
  readonly reaped: { readonly containerId: string; readonly scopeUnit: string }[] = [];
  readonly active = new Map<string, RuntimeSandboxListing>();
  onLaunchHook?: (spec: SandboxLaunchSpec) => Promise<void>;

  async launch(spec: SandboxLaunchSpec): Promise<SandboxHandle> {
    if (this.onLaunchHook) {
      await this.onLaunchHook(spec);
    }
    fs.mkdirSync(spec.bundleDir, { recursive: true, mode: 0o700 });
    fs.writeFileSync(path.join(spec.bundleDir, "config.json"), "{}\n", "utf8");
    this.launched.push(spec);
    this.active.set(spec.containerId, {
      containerId: spec.containerId,
      scopeUnit: spec.scopeUnit,
      status: "running",
    });
    return {
      sessionId: spec.sessionId,
      containerId: spec.containerId,
      scopeUnit: spec.scopeUnit,
      hostPid: 99999,
    };
  }

  async reap(handle: Pick<SandboxHandle, "containerId" | "scopeUnit">): Promise<void> {
    this.reaped.push({ containerId: handle.containerId, scopeUnit: handle.scopeUnit });
    this.active.delete(handle.containerId);
  }

  async listRuntimeSandboxes(): Promise<readonly RuntimeSandboxListing[]> {
    return [...this.active.values()];
  }
}

describe("S2 Phase 2 — Guard 2 Chokepoint, Atomic State, & Union-Sweep Reconciler", () => {
  it("enforces ordered Guard 2 chokepoint (0 backend launches & 0 bundle writes on rejected claims/symlinks) and passes compliant subrepo cwd", async () => {
    const root = makeTempDir("s2-sup-");
    const tenantRoot = path.join(root, "tenants");
    const wsGood = path.join(tenantRoot, "t1", "ws-good");
    const subrepo = path.join(wsGood, "packages", "app");
    fs.mkdirSync(subrepo, { recursive: true });
    const wsLink = path.join(tenantRoot, "t1", "ws-sym");
    fs.symlinkSync("/", wsLink);
    const stateDir = path.join(root, "state");
    const bundleRoot = path.join(root, "bundles");
    fs.mkdirSync(stateDir, { recursive: true });
    fs.mkdirSync(bundleRoot, { recursive: true });

    const { privateKey, publicKey } = generateLaunchClaimKeyPair();
    const backend = new FakeRuntimeBackend();
    const now = 1_767_000_000_000;
    const daemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [1001],
      verifyPublicKey: publicKey,
      backend,
      maxActiveSessions: 1,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      supervisorStartedAtMs: now - 1_000,
      nowMs: () => now,
      isCallerAlive: async () => true,
    });

    const peer = {
      pid: process.pid,
      uid: 1001,
      gid: 1001,
      starttimeTicks: "12345",
      cgroupPath: "0::/user.slice",
    };

    let brokerDaemon: S2SupervisorDaemon | null = null;
    try {

    // Denied UID fails before claim verification, state write, or bundle write.
    const deniedUidRes = await daemon.handleLaunchRequest(
      { ...peer, uid: 9999 },
      JSON.stringify({ op: "launch", claim: "ignored" }),
    );
    expect(deniedUidRes.ok).toBe(false);
    expect(deniedUidRes.code).toBe("peercred_uid_denied");
    expect(fs.readdirSync(stateDir).length).toBe(0);
    expect(fs.readdirSync(bundleRoot).length).toBe(0);

    // Unsigned wire command without signed claim.command fails closed.
    const unsignedCmdClaim = signLaunchClaim(
      {
        protocolVersion: 1,
        jti: "jti-missing-cmd",
        tenantId: "t1",
        workspaceId: "ws-good",
        canonicalWorkspacePath: wsGood,
        callerUid: 1001,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
    const missingCmdRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: unsignedCmdClaim, command: ["/bin/true"] }),
    );
    expect(missingCmdRes.ok).toBe(false);
    expect(missingCmdRes.code).toBe("claim_missing_command");
    expect(backend.launched.length).toBe(0);

    // Unsigned wire command override rejected when claim signs a different command.
    const signedCmdClaim = signLaunchClaim(
      {
        protocolVersion: 1,
        jti: "jti-cmd-mismatch",
        tenantId: "t1",
        workspaceId: "ws-good",
        canonicalWorkspacePath: wsGood,
        command: ["/bin/true"],
        callerUid: 1001,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
    const cmdMismatchRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: signedCmdClaim, command: ["/bin/sh", "-c", "id"] }),
    );
    expect(cmdMismatchRes.ok).toBe(false);
    expect(cmdMismatchRes.code).toBe("command_mismatch");
    expect(backend.launched.length).toBe(0);
    expect(fs.readdirSync(stateDir).length).toBe(0);

    // Mutation Row 2: symlink workspace fails BEFORE state write, bundle creation, or backend.launch.
    const symlinkClaim = signLaunchClaim(
      {
        protocolVersion: 1,
        jti: "jti-sym-1",
        tenantId: "t1",
        workspaceId: "ws-sym",
        canonicalWorkspacePath: wsLink,
        command: ["/bin/true"],
        callerUid: 1001,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
    const symRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: symlinkClaim }),
    );
    expect(symRes.ok).toBe(false);
    expect(symRes.code).toBe("mount_indirection_symlink");
    expect(backend.launched.length).toBe(0);
    expect(fs.readdirSync(stateDir).length).toBe(0);
    expect(fs.readdirSync(bundleRoot).length).toBe(0);

    // Mutation Row 4: constructor fails closed on empty allowedCallerUids.
    expect(
      () =>
        new S2SupervisorDaemon({
          tenantRoot,
          stateDir,
          bundleRoot,
          allowedCallerUids: [],
          verifyPublicKey: publicKey,
          backend,
        }),
    ).toThrow(/allowedCallerUids/);

    // Mutation Row 5 (Non-canonical must-PASS): valid claim + subrepoRelPath -> binds workspace root, writes bundle + state.
    const goodClaim = signLaunchClaim(
      {
        protocolVersion: 1,
        jti: "jti-good-1",
        tenantId: "t1",
        workspaceId: "ws-good",
        canonicalWorkspacePath: wsGood,
        subrepoRelPath: "packages/app",
        command: ["/bin/true"],
        callerUid: 1001,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
    const goodRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: goodClaim }),
    );
    expect(goodRes.ok).toBe(true);
    expect(backend.launched.length).toBe(1);
    expect(backend.launched[0].workspaceHostRoot).toBe(fs.realpathSync(wsGood));
    expect(backend.launched[0].containerCwd).toBe("/workspace/packages/app");
    expect(fs.readdirSync(bundleRoot).length).toBe(1);
    expect(fs.readdirSync(stateDir).length).toBe(1);

    // CTO T5/A1 admission cap: second launch fails closed with admission_cap_reached.
    const secondClaim = signLaunchClaim(
      {
        protocolVersion: 1,
        jti: "jti-cap-second",
        tenantId: "t1",
        workspaceId: "ws-good",
        canonicalWorkspacePath: wsGood,
        command: ["/bin/true"],
        callerUid: 1001,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
    const capRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: secondClaim }),
    );
    expect(capRes.ok).toBe(false);
    expect(capRes.code).toBe("admission_cap_reached");
    expect(backend.launched.length).toBe(1);

    // Mutation Row 1: replay rejected with 0 additional backend launches.
    const replayRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: goodClaim }),
    );
    expect(replayRes.ok).toBe(false);
    expect(replayRes.code).toBe("claim_replayed");
    expect(backend.launched.length).toBe(1);

    // Invalid broker dir fails closed before state or bundle write.
    const badBrokerDir = path.join(root, "bad-broker");
    const brokerStateDir = path.join(root, "state-broker");
    const brokerBundleRoot = path.join(root, "bundles-broker");
    fs.mkdirSync(brokerStateDir, { recursive: true });
    fs.mkdirSync(brokerBundleRoot, { recursive: true });
    fs.mkdirSync(badBrokerDir, { mode: 0o777 });
    fs.chmodSync(badBrokerDir, 0o777);
    brokerDaemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir: brokerStateDir,
      bundleRoot: brokerBundleRoot,
      allowedCallerUids: [1001],
      verifyPublicKey: publicKey,
      backend,
      brokerSocketHostDir: badBrokerDir,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      supervisorStartedAtMs: now - 1_000,
      nowMs: () => now,
      isCallerAlive: async () => true,
    });
    const brokerRes = await brokerDaemon.handleLaunchRequest(
      peer,
      JSON.stringify({
        op: "launch",
        claim: signLaunchClaim(
          {
            protocolVersion: 1,
            jti: "jti-bad-broker",
            tenantId: "t1",
            workspaceId: "ws-good",
            canonicalWorkspacePath: wsGood,
            command: ["/bin/true"],
            callerUid: 1001,
            issuedAtMs: now,
            expiresAtMs: now + 20_000,
          },
          privateKey,
        ),
      }),
    );
    expect(brokerRes.ok).toBe(false);
    expect(brokerRes.code).toBe("invalid_broker_dir");
    expect(fs.readdirSync(brokerStateDir).length).toBe(0);
    expect(fs.readdirSync(brokerBundleRoot).length).toBe(0);

    // assertSafeAncestorDirs rejects symlink and world-writable non-sticky ancestors.
    const symAnc = path.join(root, "sym-anc");
    fs.symlinkSync(wsGood, symAnc);
    expect(assertSafeAncestorDirs(path.join(symAnc, "child")).ok).toBe(false);
    const wwAnc = path.join(root, "ww-anc");
    fs.mkdirSync(wwAnc, { mode: 0o777 });
    fs.chmodSync(wwAnc, 0o777);
    expect(assertSafeAncestorDirs(path.join(wwAnc, "child")).ok).toBe(false);
    } finally {
      if (brokerDaemon) await brokerDaemon.shutdown();
      await daemon.shutdown();
    }
  });

  it("reaps keepOpen:false sessions via liveness watcher on caller exit and frees maxActiveSessions slot", async () => {
    const root = makeTempDir("s2-keepopen-false-");
    const tenantRoot = path.join(root, "tenants");
    const wsGood = path.join(tenantRoot, "t1", "ws-good");
    fs.mkdirSync(wsGood, { recursive: true });
    const stateDir = path.join(root, "state");
    const bundleRoot = path.join(root, "bundles");
    fs.mkdirSync(stateDir, { recursive: true });
    fs.mkdirSync(bundleRoot, { recursive: true });

    const { privateKey, publicKey } = generateLaunchClaimKeyPair();
    const backend = new FakeRuntimeBackend();
    const now = 1_767_000_000_000;
    let callerAlive = true;
    const daemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [1001],
      verifyPublicKey: publicKey,
      backend,
      maxActiveSessions: 1,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      supervisorStartedAtMs: now - 1_000,
      nowMs: () => now,
      isCallerAlive: async () => callerAlive,
      postReconcilePollMs: 25,
    });
    const peer = {
      pid: process.pid,
      uid: 1001,
      gid: 1001,
      starttimeTicks: "12345",
      cgroupPath: "0::/user.slice",
    };

    try {
      const makeReq = (jti: string): string =>
        JSON.stringify({
          op: "launch",
          claim: signLaunchClaim(
            {
              protocolVersion: 1,
              jti,
              tenantId: "t1",
              workspaceId: "ws-good",
              canonicalWorkspacePath: wsGood,
              command: ["/bin/true"],
              callerUid: 1001,
              issuedAtMs: now,
              expiresAtMs: now + 20_000,
            },
            privateKey,
          ),
        });

      const first = await daemon.handleLaunchRequest(peer, makeReq("jti-kf-1"));
      expect(first.ok).toBe(true);
      const blocked = await daemon.handleLaunchRequest(peer, makeReq("jti-kf-2"));
      expect(blocked.ok).toBe(false);
      expect(blocked.code).toBe("admission_cap_reached");

      // Flip caller liveness -> watcher reaps and frees the single admission slot.
      callerAlive = false;
      const deadline = Date.now() + 1_500;
      while (
        (backend.active.size > 0 ||
          fs.readdirSync(stateDir).length > 0 ||
          fs.readdirSync(bundleRoot).length > 0) &&
        Date.now() < deadline
      ) {
        await new Promise((r) => setTimeout(r, 20));
      }
      expect(backend.active.size).toBe(0);
      expect(fs.readdirSync(stateDir).length).toBe(0);
      expect(fs.readdirSync(bundleRoot).length).toBe(0);

      callerAlive = true;
      const second = await daemon.handleLaunchRequest(peer, makeReq("jti-kf-3"));
      expect(second.ok).toBe(true);

      // When backend.reap() throws, reapSession fails closed: admission slot stays held and
      // phase="reaping" tombstone + bundle remain intact until a retry succeeds.
      const origReap = backend.reap.bind(backend);
      backend.reap = async () => {
        throw new Error("simulated reap failure");
      };
      await expect(daemon.reapSession(second.sessionId ?? "")).rejects.toThrow(/simulated reap failure/);
      const blockedDuringFailedReap = await daemon.handleLaunchRequest(peer, makeReq("jti-kf-blocked"));
      expect(blockedDuringFailedReap.ok).toBe(false);
      expect(blockedDuringFailedReap.code).toBe("admission_cap_reached");
      expect(fs.readdirSync(stateDir).length).toBe(1);
      expect(fs.readFileSync(path.join(stateDir, `${second.sessionId}.json`), "utf8")).toContain(
        '"phase":"reaping"',
      );
      expect(fs.readdirSync(bundleRoot).length).toBe(1);

      // Once backend.reap() recovers, retry reapSession cleans state/bundle and frees the slot.
      backend.reap = origReap;
      await daemon.reapSession(second.sessionId ?? "");
      expect(fs.readdirSync(stateDir).length).toBe(0);
      expect(fs.readdirSync(bundleRoot).length).toBe(0);

      // Slot is free after successful reap, and shutdown() rejects subsequent launches fail-closed.
      const third = await daemon.handleLaunchRequest(peer, makeReq("jti-kf-4"));
      expect(third.ok).toBe(true);
      await daemon.shutdown();
      const postShutdown = await daemon.handleLaunchRequest(peer, makeReq("jti-kf-5"));
      expect(postShutdown.ok).toBe(false);
      expect(postShutdown.code).toBe("daemon_shutting_down");
    } finally {
      await daemon.shutdown();
    }
  });

  it("enforces maxActiveSessions synchronously under concurrent burst launches without TOCTOU overshoot", async () => {
    const root = makeTempDir("s2-burst-cap-");
    const tenantRoot = path.join(root, "tenants");
    const wsGood = path.join(tenantRoot, "t1", "ws-good");
    fs.mkdirSync(wsGood, { recursive: true });
    const stateDir = path.join(root, "state");
    const bundleRoot = path.join(root, "bundles");
    fs.mkdirSync(stateDir, { recursive: true });
    fs.mkdirSync(bundleRoot, { recursive: true });

    const { privateKey, publicKey } = generateLaunchClaimKeyPair();
    const backend = new FakeRuntimeBackend();
    const now = 1_767_000_000_000;
    const daemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [1001],
      verifyPublicKey: publicKey,
      backend,
      maxActiveSessions: 2,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      supervisorStartedAtMs: now - 1_000,
      nowMs: () => now,
    });
    const peer = {
      pid: process.pid,
      uid: 1001,
      gid: 1001,
      starttimeTicks: "12345",
      cgroupPath: "0::/user.slice",
    };

    try {
      const results = await Promise.all(
        Array.from({ length: 6 }, (_, idx) => {
          const claim = signLaunchClaim(
            {
              protocolVersion: 1,
              jti: `jti-burst-${idx}`,
              tenantId: "t1",
              workspaceId: "ws-good",
              canonicalWorkspacePath: wsGood,
              command: ["/bin/true"],
              callerUid: 1001,
              issuedAtMs: now,
              expiresAtMs: now + 20_000,
            },
            privateKey,
          );
          return daemon.handleLaunchRequest(
            peer,
            JSON.stringify({ op: "launch", claim, keepOpen: true }),
          );
        }),
      );
      const okCount = results.filter((r) => r.ok).length;
      const cappedCount = results.filter((r) => !r.ok && r.code === "admission_cap_reached").length;
      expect(okCount).toBe(2);
      expect(cappedCount).toBe(4);
      expect(backend.launched.length).toBe(2);
    } finally {
      await daemon.shutdown();
    }
  });

  it("cancels and reaps mid-launch disconnect instead of promoting to running (zero orphan bundle/container)", async () => {
    const root = makeTempDir("s2-midlaunch-");
    const tenantRoot = path.join(root, "tenants");
    const wsGood = path.join(tenantRoot, "t1", "ws-good");
    fs.mkdirSync(wsGood, { recursive: true });
    const stateDir = path.join(root, "state");
    const bundleRoot = path.join(root, "bundles");
    const sockDir = path.join(root, "sock");
    fs.mkdirSync(stateDir, { recursive: true });
    fs.mkdirSync(bundleRoot, { recursive: true });
    fs.mkdirSync(sockDir, { recursive: true, mode: 0o700 });
    fs.chmodSync(sockDir, 0o700);

    const myUid = process.getuid?.() ?? 0;
    const { privateKey, publicKey } = generateLaunchClaimKeyPair();
    const backend = new FakeRuntimeBackend();
    const launchEntered = Promise.withResolvers<void>();
    const releaseLaunch = Promise.withResolvers<void>();
    backend.onLaunchHook = async () => {
      launchEntered.resolve();
      await releaseLaunch.promise;
    };

    const fixedNow = 1_767_000_000_000;
    const disconnectObserved = Promise.withResolvers<void>();
    const daemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [myUid],
      verifyPublicKey: publicKey,
      backend,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      supervisorStartedAtMs: fixedNow - 1_000,
      nowMs: () => fixedNow,
      onDisconnectObserved: () => disconnectObserved.resolve(),
    });
    const sockPath = path.join(sockDir, "mid.sock");
    await daemon.listen(sockPath);

    try {
      const claim = signLaunchClaim(
        {
          protocolVersion: 1,
          jti: "jti-mid-disconnect",
          tenantId: "t1",
          workspaceId: "ws-good",
          canonicalWorkspacePath: wsGood,
          command: ["/bin/sleep", "10"],
          callerUid: myUid,
          issuedAtMs: fixedNow,
          expiresAtMs: fixedNow + 20_000,
        },
        privateKey,
      );

      const client = net.createConnection(sockPath, () => {
        client.write(`${JSON.stringify({ op: "launch", claim, keepOpen: true })}\n`);
      });
      await launchEntered.promise;
      // Caller dies abruptly while backend.launch() is still in flight.
      // Wait deterministically for daemon-side onPeerDisconnect receipt (zero fixed sleep):
      // inFlightLaunches must defer reaping until backend.launch() settles, and persisted
      // state must stay at phase="launching" (never promoted to "running").
      client.destroy();
      await disconnectObserved.promise;
      expect(backend.reaped.length).toBe(0);
      const stateFilesBeforeRelease = fs.readdirSync(stateDir).filter((f) => f.endsWith(".json"));
      expect(stateFilesBeforeRelease.length).toBe(1);
      expect(fs.readFileSync(path.join(stateDir, stateFilesBeforeRelease[0]), "utf8")).toContain(
        '"phase":"launching"',
      );

      releaseLaunch.resolve();

      const deadline = Date.now() + 2_000;
      while (
        (backend.active.size > 0 ||
          fs.readdirSync(stateDir).length > 0 ||
          fs.readdirSync(bundleRoot).length > 0) &&
        Date.now() < deadline
      ) {
        await new Promise((r) => setTimeout(r, 20));
      }
      expect(backend.active.size).toBe(0);
      expect(backend.reaped.length).toBe(1);
      expect(fs.readdirSync(stateDir).length).toBe(0);
      expect(fs.readdirSync(bundleRoot).length).toBe(0);
    } finally {
      releaseLaunch.resolve();
      await daemon.shutdown();
    }
  });

  it("reconciles orphans, corrupt/out-of-prefix state files, and phantom launching records while preserving live peers and supporting reap-all", async () => {
    const root = makeTempDir("s2-reconcile-");
    const tenantRoot = path.join(root, "tenants");
    const stateDir = path.join(root, "state");
    const bundleRoot = path.join(root, "bundles");
    fs.mkdirSync(tenantRoot, { recursive: true });
    fs.mkdirSync(stateDir, { recursive: true });
    fs.mkdirSync(bundleRoot, { recursive: true });

    const { publicKey } = generateLaunchClaimKeyPair();
    const backend = new FakeRuntimeBackend();
    const prefix = "soleur-s2-sbx-";

    // Seed: (1) orphan running container whose caller is dead, (2) live peer container,
    // (3) stopped runtime container, (4) untracked runtime orphan, (5) phantom "launching",
    // (6) corrupt JSON, (7) mismatched filename, (8) out-of-prefix scopeUnit (must NOT reap).
    backend.active.set(`${prefix}dead-ctr`, {
      containerId: `${prefix}dead-ctr`,
      scopeUnit: `${prefix}dead-ctr.scope`,
      status: "running",
    });
    backend.active.set(`${prefix}live-ctr`, {
      containerId: `${prefix}live-ctr`,
      scopeUnit: `${prefix}live-ctr.scope`,
      status: "running",
    });
    backend.active.set(`${prefix}stopped-ctr`, {
      containerId: `${prefix}stopped-ctr`,
      scopeUnit: `${prefix}stopped-ctr.scope`,
      status: "stopped",
    });
    backend.active.set(`${prefix}untracked-ctr`, {
      containerId: `${prefix}untracked-ctr`,
      scopeUnit: `${prefix}untracked-ctr.scope`,
      status: "running",
    });
    fs.mkdirSync(path.join(bundleRoot, "orphan-bundle"), { recursive: true });
    fs.writeFileSync(path.join(stateDir, ".stale.1234.tmp"), "partial");

    fs.writeFileSync(
      path.join(stateDir, "dead.json"),
      JSON.stringify({
        sessionId: "dead",
        containerId: `${prefix}dead-ctr`,
        scopeUnit: `${prefix}dead-ctr.scope`,
        callerPid: 40001,
        callerStarttime: "111",
        callerCgroup: "0::/user.slice",
        phase: "running",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "dead"),
      }),
    );
    fs.writeFileSync(
      path.join(stateDir, "live.json"),
      JSON.stringify({
        sessionId: "live",
        containerId: `${prefix}live-ctr`,
        scopeUnit: `${prefix}live-ctr.scope`,
        callerPid: 40002,
        callerStarttime: "222",
        callerCgroup: "0::/user.slice",
        phase: "running",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "live"),
      }),
    );
    fs.writeFileSync(
      path.join(stateDir, "stopped.json"),
      JSON.stringify({
        sessionId: "stopped",
        containerId: `${prefix}stopped-ctr`,
        scopeUnit: `${prefix}stopped-ctr.scope`,
        callerPid: 40002,
        callerStarttime: "222",
        callerCgroup: "0::/user.slice",
        phase: "running",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "stopped"),
      }),
    );
    fs.writeFileSync(
      path.join(stateDir, "phantom.json"),
      JSON.stringify({
        sessionId: "phantom",
        containerId: `${prefix}phantom-ctr`,
        scopeUnit: `${prefix}phantom-ctr.scope`,
        callerPid: 40003,
        callerStarttime: "333",
        callerCgroup: "0::/user.slice",
        phase: "launching",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "phantom"),
      }),
    );
    fs.writeFileSync(path.join(stateDir, "corrupt.json"), "{truncated-sigkill");
    fs.writeFileSync(
      path.join(stateDir, "mismatched.json"),
      JSON.stringify({
        sessionId: "other-id",
        containerId: `${prefix}other-ctr`,
        scopeUnit: `${prefix}other-ctr.scope`,
        callerPid: 40002,
        callerStarttime: "222",
        callerCgroup: "0::/user.slice",
        phase: "running",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "other"),
      }),
    );
    fs.writeFileSync(
      path.join(stateDir, "foreign.json"),
      JSON.stringify({
        sessionId: "foreign",
        containerId: "foreign-app-ctr",
        scopeUnit: "foreign-app-ctr.scope",
        callerPid: 40002,
        callerStarttime: "222",
        callerCgroup: "0::/user.slice",
        phase: "running",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "foreign"),
      }),
    );
    fs.writeFileSync(
      path.join(stateDir, "spoof.json"),
      JSON.stringify({
        sessionId: "spoof",
        containerId: `${prefix}spoof-ctr`,
        scopeUnit: "unrelated.scope",
        callerPid: 40002,
        callerStarttime: "222",
        callerCgroup: "0::/user.slice",
        phase: "running",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "spoof"),
      }),
    );

    let livePeerAlive = true;
    const daemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [1001],
      verifyPublicKey: publicKey,
      backend,
      scopeUnitPrefix: prefix,
      isCallerAlive: async (pid, starttime) =>
        pid === 40002 && starttime === "222" && livePeerAlive,
      postReconcilePollMs: 40,
    });

    try {
      const summary = await daemon.reconcileOnStartup();
      expect(summary.corruptStateFilesRemoved).toBe(4);
      expect([...summary.reapedContainers].sort()).toEqual([
        `${prefix}dead-ctr`,
        `${prefix}phantom-ctr`,
        `${prefix}stopped-ctr`,
        `${prefix}untracked-ctr`,
      ]);
      expect(backend.reaped.some((r) => r.containerId === "foreign-app-ctr")).toBe(false);
      expect(backend.reaped.some((r) => r.scopeUnit === "unrelated.scope")).toBe(false);
      expect(summary.preservedLiveSessions).toEqual(["live"]);
      expect(backend.active.has(`${prefix}live-ctr`)).toBe(true);
      expect(fs.existsSync(path.join(stateDir, ".stale.1234.tmp"))).toBe(false);
      expect(fs.existsSync(path.join(bundleRoot, "orphan-bundle"))).toBe(false);

      // Explicit reap-all mode reaps even live peers unconditionally.
      const reapAllSummary = await daemon.reconcileOnStartup("reap-all");
      expect(reapAllSummary.preservedLiveSessions).toEqual([]);
      expect(reapAllSummary.reapedContainers).toContain(`${prefix}live-ctr`);
      expect(backend.active.has(`${prefix}live-ctr`)).toBe(false);

      // Verify preserve-live watcher still reaps when liveness flips on a fresh live session.
      backend.active.set(`${prefix}watch-ctr`, {
        containerId: `${prefix}watch-ctr`,
        scopeUnit: `${prefix}watch-ctr.scope`,
        status: "running",
      });
      fs.writeFileSync(
        path.join(stateDir, "watch.json"),
        JSON.stringify({
          sessionId: "watch",
          containerId: `${prefix}watch-ctr`,
          scopeUnit: `${prefix}watch-ctr.scope`,
          callerPid: 40002,
          callerStarttime: "222",
          callerCgroup: "0::/user.slice",
          phase: "running",
          startedAtMs: Date.now() - 5_000,
          bundleDir: path.join(bundleRoot, "watch"),
        }),
      );
      const watchSummary = await daemon.reconcileOnStartup("preserve-live");
      expect(watchSummary.preservedLiveSessions).toEqual(["watch"]);
      livePeerAlive = false;
      const deadline = Date.now() + 1_500;
      while (backend.active.has(`${prefix}watch-ctr`) && Date.now() < deadline) {
        await new Promise((r) => setTimeout(r, 25));
      }
      expect(backend.active.has(`${prefix}watch-ctr`)).toBe(false);
    } finally {
      await daemon.shutdown();
    }
  });
});

describe("S2 Phase 2 — Pure-JS .cjs Persistent node:http UDS Streaming Bridge", () => {
  it("delivers 250/250 SSE deltas with 0 drops, swaps placeholder key fail-closed, and propagates upstream CUT_SHORT as abrupt TCP reset", async () => {
    const dir = makeTempDir("s2-bridge-");
    fs.chmodSync(dir, 0o700);
    const modelSock = path.join(dir, "model.sock");
    const decoyKey = ["s2", "decoy", "upstream", "0001"].join("-");

    const upstream = await startHermeticAnthropicSseUpstream({
      deltasPerTurn: 50,
      chunkDelayMs: 0,
    });
    const broker = await startUdsModelBroker({
      socketPath: modelSock,
      upstreamBaseUrl: upstream.baseUrl,
      placeholderKey: "s2-placeholder-key",
      injectedDecoyKey: decoyKey,
    });
    const bridge = await startPersistentUdsBridge({
      socketPath: modelSock,
      workDir: dir,
    });

    try {
      // Wrong placeholder key fails closed with 401 (never forwarded upstream).
      const unauth = await fetch(`${bridge.baseUrl}/v1/messages`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": "wrong-key",
        },
        body: JSON.stringify({ model: "s2-mock", stream: true }),
      });
      expect(unauth.status).toBe(401);
      expect(broker.swapsPerformed()).toBe(0);

      let totalDeltas = 0;
      for (let turn = 0; turn < 5; turn += 1) {
        const res = await fetch(`${bridge.baseUrl}/v1/messages`, {
          method: "POST",
          headers: {
            "content-type": "application/json",
            "x-api-key": "s2-placeholder-key",
          },
          body: JSON.stringify({ model: "s2-mock", stream: true, turn }),
        });
        expect(res.status).toBe(200);
        const text = await res.text();
        expect(text).not.toContain(decoyKey);
        const deltaMatches = text.match(/event: content_block_delta/g) ?? [];
        totalDeltas += deltaMatches.length;
      }
      expect(totalDeltas).toBe(250);
      expect(broker.swapsPerformed()).toBe(5);
      expect(upstream.observedApiKeys).toEqual(Array.from({ length: 5 }, () => decoyKey));

      // CUT_SHORT fidelity: HTTP 200 + >= 1 delta before abrupt reset (NEVER clean EOF).
      const cutShortOutcome = await verifyBridgeCutShortReset({
        baseUrl: bridge.baseUrl,
        apiKey: "s2-placeholder-key",
        cutShortAfter: 3,
      });
      expect(cutShortOutcome.statusCode).toBe(200);
      expect(cutShortOutcome.deltasObserved).toBeGreaterThanOrEqual(1);
      expect(cutShortOutcome.aborted).toBe(true);
      expect(cutShortOutcome.cleanEnd).toBe(false);
      expect(cutShortOutcome.verified).toBe(true);
    } finally {
      await bridge.close();
      await broker.close();
      await upstream.close();
    }
  });
});
