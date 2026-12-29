/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Offline Unit & Guard 2 Tests:
 * Domain-separated Ed25519 launch claims, #9767 workspace bind-source hardening,
 * multiplexed kernel SO_PEERCRED UDS server, supervisor state/reaper/reconciler,
 * and persistent pure-JS node:http UDS streaming bridge.
 */
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  assertBlockBackedFilesystem,
  buildS2OciConfig,
  EXT4_SUPER_MAGIC,
  RAMFS_MAGIC,
  TMPFS_MAGIC,
  validateOciConfigNoDevices,
} from "./runsc-pin";
import {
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
  type SandboxHandle,
  type SandboxLaunchSpec,
  type SandboxRuntimeBackend,
} from "./supervisor-daemon";
import {
  startHermeticAnthropicSseUpstream,
  startPersistentUdsBridge,
  startUdsModelBroker,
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

    const server = await startPeercredSupervisorServer({
      socketPath: sockPath,
      allowedCallerUids: [myUid],
      onRequest: async (req) => ({
        ok: true,
        echoPid: req.peer.pid,
        echoUid: req.peer.uid,
        echoPayload: req.rawLine,
      }),
    });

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
              resolve(JSON.parse(buf.slice(0, nl)) as Record<string, unknown>);
            }
          });
          client.on("error", reject);
        });

      const [r1, r2] = await Promise.all([
        sendOne(JSON.stringify({ op: "ping", n: 1 })),
        sendOne(JSON.stringify({ op: "ping", n: 2 })),
      ]);
      expect(r1.ok).toBe(true);
      expect(r1.echoPid).toBe(process.pid);
      expect(r1.echoUid).toBe(myUid);
      expect(r2.ok).toBe(true);
      expect(r2.echoPid).toBe(process.pid);
    } finally {
      await server.close();
    }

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
            resolve(JSON.parse(buf.slice(0, nl)) as Record<string, unknown>);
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
  readonly active = new Map<string, { readonly containerId: string; readonly scopeUnit: string }>();

  async launch(spec: SandboxLaunchSpec): Promise<SandboxHandle> {
    this.launched.push(spec);
    this.active.set(spec.containerId, {
      containerId: spec.containerId,
      scopeUnit: spec.scopeUnit,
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

  async listRuntimeSandboxes(): Promise<readonly { readonly containerId: string; readonly scopeUnit?: string }[]> {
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
    const now = Date.now();
    const daemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [1001],
      verifyPublicKey: publicKey,
      backend,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      supervisorStartedAtMs: now - 1_000,
    });

    const peer = {
      pid: process.pid,
      uid: 1001,
      gid: 1001,
      starttimeTicks: "12345",
      cgroupPath: "0::/user.slice",
    };

    // Mutation Row 2: symlink workspace fails BEFORE bundle creation or backend.launch.
    const symlinkClaim = signLaunchClaim(
      {
        protocolVersion: 1,
        jti: "jti-sym-1",
        tenantId: "t1",
        workspaceId: "ws-sym",
        canonicalWorkspacePath: wsLink,
        callerUid: 1001,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
    const symRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: symlinkClaim, command: ["/bin/true"] }),
    );
    expect(symRes.ok).toBe(false);
    expect(symRes.code).toBe("mount_indirection_symlink");
    expect(backend.launched.length).toBe(0);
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

    // Mutation Row 5 (Non-canonical must-PASS): valid claim + subrepoRelPath -> binds workspace root, sets containerCwd.
    const goodClaim = signLaunchClaim(
      {
        protocolVersion: 1,
        jti: "jti-good-1",
        tenantId: "t1",
        workspaceId: "ws-good",
        canonicalWorkspacePath: wsGood,
        subrepoRelPath: "packages/app",
        callerUid: 1001,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
    const goodRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: goodClaim, command: ["/bin/true"] }),
    );
    expect(goodRes.ok).toBe(true);
    expect(backend.launched.length).toBe(1);
    expect(backend.launched[0].workspaceHostRoot).toBe(fs.realpathSync(wsGood));
    expect(backend.launched[0].containerCwd).toBe("/workspace/packages/app");

    // Mutation Row 1: replay rejected with 0 additional backend launches.
    const replayRes = await daemon.handleLaunchRequest(
      peer,
      JSON.stringify({ op: "launch", claim: goodClaim, command: ["/bin/true"] }),
    );
    expect(replayRes.ok).toBe(false);
    expect(replayRes.code).toBe("claim_replayed");
    expect(backend.launched.length).toBe(1);

    await daemon.shutdown();
  });

  it("reconciles orphans, corrupt state files, and phantom launching records while preserving live peers and reaping them when liveness flips", async () => {
    const root = makeTempDir("s2-reconcile-");
    const tenantRoot = path.join(root, "tenants");
    const stateDir = path.join(root, "state");
    const bundleRoot = path.join(root, "bundles");
    fs.mkdirSync(tenantRoot, { recursive: true });
    fs.mkdirSync(stateDir, { recursive: true });
    fs.mkdirSync(bundleRoot, { recursive: true });

    const { publicKey } = generateLaunchClaimKeyPair();
    const backend = new FakeRuntimeBackend();

    // Seed: (1) orphan running container whose caller is dead, (2) live peer container,
    // (3) phantom "launching" record, (4) corrupt truncated JSON state file, (5) untracked runtime orphan.
    backend.active.set("s2-dead-ctr", {
      containerId: "s2-dead-ctr",
      scopeUnit: "soleur-sandbox-dead.scope",
    });
    backend.active.set("s2-live-ctr", {
      containerId: "s2-live-ctr",
      scopeUnit: "soleur-sandbox-live.scope",
    });
    backend.active.set("s2-untracked-ctr", {
      containerId: "s2-untracked-ctr",
      scopeUnit: "soleur-sandbox-untracked.scope",
    });

    fs.writeFileSync(
      path.join(stateDir, "dead.json"),
      JSON.stringify({
        sessionId: "dead",
        containerId: "s2-dead-ctr",
        scopeUnit: "soleur-sandbox-dead.scope",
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
        containerId: "s2-live-ctr",
        scopeUnit: "soleur-sandbox-live.scope",
        callerPid: 40002,
        callerStarttime: "222",
        callerCgroup: "0::/user.slice",
        phase: "running",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "live"),
      }),
    );
    fs.writeFileSync(
      path.join(stateDir, "phantom.json"),
      JSON.stringify({
        sessionId: "phantom",
        containerId: "s2-phantom-ctr",
        scopeUnit: "soleur-sandbox-phantom.scope",
        callerPid: 40003,
        callerStarttime: "333",
        callerCgroup: "0::/user.slice",
        phase: "launching",
        startedAtMs: Date.now() - 5_000,
        bundleDir: path.join(bundleRoot, "phantom"),
      }),
    );
    fs.writeFileSync(path.join(stateDir, "corrupt.json"), "{truncated-sigkill");

    let livePeerAlive = true;
    const daemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [1001],
      verifyPublicKey: publicKey,
      backend,
      isCallerAlive: async (pid, starttime) =>
        pid === 40002 && starttime === "222" && livePeerAlive,
      postReconcilePollMs: 40,
    });

    const summary = await daemon.reconcileOnStartup();
    expect(summary.corruptStateFilesRemoved).toBe(1);
    expect([...summary.reapedContainers].sort()).toEqual([
      "s2-dead-ctr",
      "s2-phantom-ctr",
      "s2-untracked-ctr",
    ]);
    expect(summary.preservedLiveSessions).toEqual(["live"]);
    expect(backend.active.has("s2-live-ctr")).toBe(true);

    // Now simulate the spared live peer dying; the .unref() watcher must reap it promptly.
    livePeerAlive = false;
    const deadline = Date.now() + 1_500;
    while (backend.active.has("s2-live-ctr") && Date.now() < deadline) {
      await new Promise((r) => setTimeout(r, 25));
    }
    expect(backend.active.has("s2-live-ctr")).toBe(false);
    await daemon.shutdown();
  });
});

describe("S2 Phase 2 — Pure-JS .cjs Persistent node:http UDS Streaming Bridge", () => {
  it("delivers 250/250 SSE deltas with 0 drops and propagates upstream CUT_SHORT as abrupt TCP reset", async () => {
    const dir = makeTempDir("s2-bridge-");
    fs.chmodSync(dir, 0o700);
    const modelSock = path.join(dir, "model.sock");

    const upstream = await startHermeticAnthropicSseUpstream({
      deltasPerTurn: 50,
      chunkDelayMs: 1,
    });
    const broker = await startUdsModelBroker({
      socketPath: modelSock,
      upstreamBaseUrl: upstream.baseUrl,
      placeholderKey: "s2-placeholder-key",
      injectedDecoyKey: ["s2", "decoy", "upstream", "0001"].join("-"),
    });
    const bridge = await startPersistentUdsBridge({
      socketPath: modelSock,
      workDir: dir,
    });

    try {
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
        const deltaMatches = text.match(/event: content_block_delta/g) ?? [];
        totalDeltas += deltaMatches.length;
      }
      expect(totalDeltas).toBe(250);

      // CUT_SHORT fidelity: upstream socket destroy mid-stream must surface as abrupt reset/error, NEVER clean EOF.
      const cutShortOutcome = await new Promise<{ readonly aborted: boolean; readonly cleanEnd: boolean }>(
        (resolve) => {
          let settled = false;
          const finish = (aborted: boolean, cleanEnd: boolean): void => {
            if (!settled) {
              settled = true;
              resolve({ aborted, cleanEnd });
            }
          };
          const req = http.request(
            `${bridge.baseUrl}/v1/messages`,
            {
              method: "POST",
              headers: {
                "content-type": "application/json",
                "x-api-key": "s2-placeholder-key",
                "x-s2-cut-short-after": "3",
              },
            },
            (res) => {
              res.on("data", () => {
                // drain
              });
              res.on("aborted", () => finish(true, false));
              res.on("error", () => finish(true, false));
              res.on("end", () => finish(!res.complete, res.complete));
            },
          );
          req.on("error", () => finish(true, false));
          req.write(JSON.stringify({ model: "s2-mock", stream: true }));
          req.end();
        },
      );
      expect(cutShortOutcome.aborted).toBe(true);
      expect(cutShortOutcome.cleanEnd).toBe(false);
    } finally {
      await bridge.close();
      await broker.close();
      await upstream.close();
    }
  });
});
