/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Runtime-Agnostic Host-Level
 * Supervisor Daemon, `SandboxRuntimeBackend` Seam (`DirectRunscBackend`), Pre-Spawn
 * Atomic State Persistence, Parent-Death Reaper, & Crash-Restart Union Reconciler.
 *
 * Implements Guard 2's single ordered launch chokepoint:
 *   `handleLaunchRequest -> verifyPeerCred -> verifyAndConsumeLaunchClaim ->
 *    validateTenantWorkspacePath -> persistAtomicState(launching) -> backend.launch`.
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFile as execFileCb, spawn, type ChildProcess } from "node:child_process";
import type crypto from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { promisify } from "node:util";
import { z } from "zod/v4";
import {
  DEFAULT_JTI_REPLAY_CACHE_CAP,
  JtiReplayCache,
  validateBrokerSocketDir,
  validateTenantWorkspacePath,
  verifyAndConsumeLaunchClaim,
} from "./launch-claim";
import {
  startPeercredSupervisorServer,
  type PeerCredentials,
  type PeercredSupervisorServer,
} from "./peercred-server";
import {
  buildS2OciConfig,
  buildS2RunscArgs,
  materializeS2OciBundle,
  type RunscOverlay2Mode,
  type StatfsTypeReader,
} from "./runsc-pin";
import {
  buildTransientScopeArgs,
  DEFAULT_LOCAL_SLICE,
  listActiveSandboxScopes,
  measureSystrapProcessTreeRamBytes,
  stopAndCleanupScope,
  type SandboxCgroupCaps,
  type SystemdBusMode,
} from "./systemd-scope";

const execFileAsync = promisify(execFileCb);

export interface SandboxLaunchSpec {
  readonly sessionId: string;
  readonly containerId: string;
  readonly scopeUnit: string;
  readonly bundleDir: string;
  readonly workspaceHostRoot: string;
  readonly containerCwd: string;
  readonly args: readonly string[];
  readonly env?: readonly string[];
  readonly brokerSocketHostDir?: string;
  readonly directfs?: boolean;
  readonly overlay2?: RunscOverlay2Mode;
  readonly rlimitNproc?: number;
  readonly cgroupCaps?: Partial<SandboxCgroupCaps>;
  readonly bindsToService?: string;
}

export interface SandboxHandle {
  readonly sessionId: string;
  readonly containerId: string;
  readonly scopeUnit: string;
  readonly hostPid: number;
}

export interface RuntimeSandboxListing {
  readonly containerId: string;
  readonly scopeUnit?: string;
}

/**
 * CTO Ruling T1 (2026-12-29) & TASTE-1: runtime-agnostic 4-method seam isolating
 * supervisor authN, state persistence, reaping, and reconciliation from `runsc`/`systemd`
 * mechanics (enabling S0 `#9859` comparison with `containerd` or `agent-sandbox`).
 */
export interface SandboxRuntimeBackend {
  launch(spec: SandboxLaunchSpec): Promise<SandboxHandle>;
  reap(handle: Pick<SandboxHandle, "containerId" | "scopeUnit">): Promise<void>;
  listRuntimeSandboxes(): Promise<readonly RuntimeSandboxListing[]>;
  inspectResources?(handle: SandboxHandle): Promise<Record<string, unknown>>;
}

export interface DirectRunscBackendOptions {
  readonly runscBinaryPath: string;
  readonly runscRootDir: string;
  readonly systemdBus: SystemdBusMode;
  readonly slice?: string;
  readonly scopeUnitPrefix?: string;
  readonly rootless?: boolean;
  readonly bindsToService?: string;
  readonly extraReadOnlyBinds?: readonly string[];
  readonly statfsTypeReader?: StatfsTypeReader;
}

/**
 * Direct pinned `runsc` (`--ignore-cgroups`) backend launched inside per-session
 * `ADR-161` systemd transient scopes from PID 0.
 */
export class DirectRunscBackend implements SandboxRuntimeBackend {
  private readonly opts: DirectRunscBackendOptions;
  private readonly slice: string;
  private readonly scopeUnitPrefix: string;
  private readonly children = new Map<string, ChildProcess>();

  constructor(opts: DirectRunscBackendOptions) {
    this.opts = opts;
    this.slice = opts.slice ?? DEFAULT_LOCAL_SLICE;
    this.scopeUnitPrefix = opts.scopeUnitPrefix ?? "soleur-s2-sbx-";
  }

  async launch(spec: SandboxLaunchSpec): Promise<SandboxHandle> {
    fs.mkdirSync(spec.bundleDir, { recursive: true, mode: 0o700 });
    fs.mkdirSync(this.opts.runscRootDir, { recursive: true, mode: 0o700 });

    const ociConfig = buildS2OciConfig({
      args: spec.args,
      workspaceHostDir: spec.workspaceHostRoot,
      cwd: spec.containerCwd,
      env: spec.env,
      rlimitNproc: spec.rlimitNproc,
      brokerSocketHostDir: spec.brokerSocketHostDir,
      extraReadOnlyBinds: this.opts.extraReadOnlyBinds,
      statfsTypeReader: this.opts.statfsTypeReader,
    });
    materializeS2OciBundle(spec.bundleDir, ociConfig);

    const runscArgs = buildS2RunscArgs({
      rootDir: this.opts.runscRootDir,
      subcommand: "run",
      subcommandArgs: ["--bundle", spec.bundleDir, spec.containerId],
      rootless: this.opts.rootless ?? true,
      directfs: spec.directfs ?? true,
      overlay2: spec.overlay2 ?? "root:self",
      hostUds: "open",
    });

    const scopeArgs = buildTransientScopeArgs({
      bus: this.opts.systemdBus,
      unitName: spec.scopeUnit,
      slice: this.slice,
      caps: spec.cgroupCaps,
      bindsToService: spec.bindsToService ?? this.opts.bindsToService,
      command: [this.opts.runscBinaryPath, ...runscArgs],
    });

    const child = spawn("systemd-run", scopeArgs, {
      stdio: ["ignore", "pipe", "pipe"],
      detached: true,
    });
    this.children.set(spec.containerId, child);
    child.unref();

    const hostPid = child.pid ?? 0;
    if (hostPid <= 0) {
      throw new Error(`Failed to spawn systemd-run transient scope for ${spec.containerId}`);
    }

    // Wait briefly for runsc container state or early exit.
    await this.waitForContainerReadyOrExit(spec.containerId, child, 4_000);

    return {
      sessionId: spec.sessionId,
      containerId: spec.containerId,
      scopeUnit: spec.scopeUnit,
      hostPid,
    };
  }

  private async waitForContainerReadyOrExit(
    containerId: string,
    child: ChildProcess,
    timeoutMs: number,
  ): Promise<void> {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (child.exitCode !== null) return;
      try {
        const res = await execFileAsync(
          this.opts.runscBinaryPath,
          buildS2RunscArgs({
            rootDir: this.opts.runscRootDir,
            subcommand: "state",
            subcommandArgs: [containerId],
            rootless: this.opts.rootless ?? true,
          }),
          { encoding: "utf8", signal: AbortSignal.timeout(1_500) },
        );
        if (res.stdout.includes('"running"') || res.stdout.includes('"stopped"')) {
          return;
        }
      } catch {
        // not created yet
      }
      await new Promise((r) => setTimeout(r, 25));
    }
  }

  async reap(handle: Pick<SandboxHandle, "containerId" | "scopeUnit">): Promise<void> {
    const child = this.children.get(handle.containerId);
    this.children.delete(handle.containerId);

    if (handle.scopeUnit) {
      await stopAndCleanupScope(this.opts.systemdBus, handle.scopeUnit);
    }

    try {
      await execFileAsync(
        this.opts.runscBinaryPath,
        buildS2RunscArgs({
          rootDir: this.opts.runscRootDir,
          subcommand: "delete",
          subcommandArgs: ["--force", handle.containerId],
          rootless: this.opts.rootless ?? true,
        }),
        { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
      );
    } catch {
      // Idempotent cleanup: container may already be absent.
    }

    if (child && child.exitCode === null && child.pid) {
      try {
        process.kill(child.pid, "SIGKILL");
      } catch {
        // already dead
      }
    }

    if (handle.scopeUnit) {
      await stopAndCleanupScope(this.opts.systemdBus, handle.scopeUnit);
    }
  }

  async listRuntimeSandboxes(): Promise<readonly RuntimeSandboxListing[]> {
    const byId = new Map<string, RuntimeSandboxListing>();
    try {
      const res = await execFileAsync(
        this.opts.runscBinaryPath,
        buildS2RunscArgs({
          rootDir: this.opts.runscRootDir,
          subcommand: "list",
          subcommandArgs: ["--quiet"],
          rootless: this.opts.rootless ?? true,
        }),
        { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
      );
      for (const rawLine of res.stdout.split("\n")) {
        const cid = rawLine.trim();
        if (cid) {
          byId.set(cid, { containerId: cid });
        }
      }
    } catch {
      // empty root dir returns clean empty list
    }

    const activeScopes = await listActiveSandboxScopes(
      this.opts.systemdBus,
      this.scopeUnitPrefix,
    );
    for (const scopeUnit of activeScopes) {
      const inferredCid = scopeUnit.replace(/\.scope$/, "");
      const existing = byId.get(inferredCid);
      byId.set(inferredCid, {
        containerId: existing?.containerId ?? inferredCid,
        scopeUnit,
      });
    }

    return [...byId.values()];
  }

  async inspectResources(handle: SandboxHandle): Promise<Record<string, unknown>> {
    const ram = await measureSystrapProcessTreeRamBytes(handle.hostPid);
    return {
      hostPid: handle.hostPid,
      scopeUnit: handle.scopeUnit,
      ...ram,
    };
  }
}

export const SUPERVISOR_STATE_RECORD_SCHEMA = z.strictObject({
  sessionId: z.string().min(1).max(128),
  containerId: z.string().min(1).max(128),
  scopeUnit: z.string().min(1).max(160),
  callerPid: z.number().int().positive(),
  callerStarttime: z.string().min(1),
  callerCgroup: z.string(),
  phase: z.enum(["launching", "running", "reaping"]),
  startedAtMs: z.number().int().nonnegative(),
  bundleDir: z.string().min(1),
});

export type SupervisorStateRecord = z.infer<typeof SUPERVISOR_STATE_RECORD_SCHEMA>;

const LAUNCH_REQUEST_WIRE_SCHEMA = z.strictObject({
  op: z.literal("launch"),
  claim: z.unknown(),
  command: z.array(z.string().min(1)).min(1).max(64),
  keepOpen: z.boolean().optional(),
  directfs: z.boolean().optional(),
  overlay2: z.enum(["none", "root:self", "all:memory"]).optional(),
});

export async function writeAtomicStateRecord(
  stateDir: string,
  record: SupervisorStateRecord,
): Promise<void> {
  await fsp.mkdir(stateDir, { recursive: true, mode: 0o700 });
  const finalPath = path.join(stateDir, `${record.sessionId}.json`);
  const tmpPath = path.join(stateDir, `.${record.sessionId}.${process.pid}.tmp`);
  const data = `${JSON.stringify(record)}\n`;
  const fh = await fsp.open(tmpPath, "w", 0o600);
  try {
    await fh.writeFile(data, "utf8");
    await fh.sync();
  } finally {
    await fh.close();
  }
  await fsp.rename(tmpPath, finalPath);
}

/**
 * Checks `/proc/<pid>/stat` asynchronously to verify the process exists, is NOT a zombie (`Z`),
 * and matches the recorded kernel `starttime` ticks (closing PID-reuse races).
 */
export async function defaultIsCallerProcessAlive(
  pid: number,
  expectedStarttime: string,
): Promise<boolean> {
  try {
    const raw = await fsp.readFile(`/proc/${pid}/stat`, "utf8");
    const rp = raw.lastIndexOf(")");
    if (rp < 0) return false;
    const fields = raw.slice(rp + 2).trim().split(/\s+/);
    if (fields.length <= 19) return false;
    const state = fields[0];
    const starttime = fields[19];
    if (state === "Z" || state === "X" || state === "x") return false;
    return starttime === expectedStarttime;
  } catch {
    return false;
  }
}

export interface SupervisorDaemonOptions {
  readonly tenantRoot: string;
  readonly stateDir: string;
  readonly bundleRoot: string;
  readonly allowedCallerUids: readonly number[];
  readonly verifyPublicKey: crypto.KeyObject;
  readonly backend: SandboxRuntimeBackend;
  readonly brokerSocketHostDir?: string;
  readonly scopeUnitPrefix?: string;
  readonly replayCacheCap?: number;
  readonly supervisorStartedAtMs?: number;
  readonly statfsTypeReader?: StatfsTypeReader;
  readonly isCallerAlive?: (pid: number, starttime: string) => Promise<boolean>;
  readonly postReconcilePollMs?: number;
  readonly nowMs?: () => number;
}

export interface LaunchResponsePayload {
  readonly ok: boolean;
  readonly code?: string;
  readonly reason?: string;
  readonly sessionId?: string;
  readonly containerId?: string;
  readonly scopeUnit?: string;
  readonly timing?: {
    readonly authMs: number;
    readonly stateFsyncMs: number;
    readonly launchMs: number;
    readonly totalMs: number;
  };
}

export interface ReconcileSummary {
  readonly reapedContainers: readonly string[];
  readonly preservedLiveSessions: readonly string[];
  readonly corruptStateFilesRemoved: number;
  readonly elapsedMs: number;
}

export class S2SupervisorDaemon {
  private readonly opts: SupervisorDaemonOptions;
  private readonly allowedUidSet: Set<number>;
  private readonly replayCache: JtiReplayCache;
  private readonly supervisorStartedAtMs: number;
  private readonly scopeUnitPrefix: string;
  private readonly nowMs: () => number;
  private readonly isCallerAlive: (pid: number, starttime: string) => Promise<boolean>;
  private readonly activeSessions = new Map<string, SupervisorStateRecord>();
  private readonly connToSession = new Map<number, string>();
  private readonly inFlightReaps = new Map<string, Promise<void>>();
  private readonly watchers = new Map<string, NodeJS.Timeout>();
  private server: PeercredSupervisorServer | null = null;
  private sessionSeq = 0;

  constructor(opts: SupervisorDaemonOptions) {
    if (!Array.isArray(opts.allowedCallerUids) || opts.allowedCallerUids.length === 0) {
      throw new Error("allowedCallerUids must be non-empty (fail-closed)");
    }
    this.opts = opts;
    this.allowedUidSet = new Set<number>(opts.allowedCallerUids);
    this.replayCache = new JtiReplayCache(opts.replayCacheCap ?? DEFAULT_JTI_REPLAY_CACHE_CAP);
    this.nowMs = opts.nowMs ?? Date.now;
    this.supervisorStartedAtMs = opts.supervisorStartedAtMs ?? this.nowMs();
    this.scopeUnitPrefix = opts.scopeUnitPrefix ?? "soleur-s2-sbx-";
    this.isCallerAlive = opts.isCallerAlive ?? defaultIsCallerProcessAlive;
  }

  /**
   * Single ordered Guard 2 launch chokepoint:
   *   1. Verify allowlisted `SO_PEERCRED` UID
   *   2. Parse strict outer launch frame
   *   3. Verify domain-separated raw-byte Ed25519 launch claim & consume `jti` synchronously
   *   4. Enforce `#9767` workspace bind-source indirection guard (workspace-root-only)
   *   5. Validate optional supervisor-fixed `brokerSocketHostDir`
   *   6. Persist durable atomic state record (`phase: "launching"`) BEFORE `backend.launch()`
   *   7. Launch sandbox via `SandboxRuntimeBackend` and promote state to `"running"`
   */
  async handleLaunchRequest(
    peer: PeerCredentials,
    rawLine: string,
    connId?: number,
  ): Promise<LaunchResponsePayload> {
    const t0 = performance.now();

    if (!this.allowedUidSet.has(peer.uid)) {
      return {
        ok: false,
        code: "peercred_uid_denied",
        reason: `Peer uid=${peer.uid} is not allowlisted`,
      };
    }

    let rawObj: unknown;
    try {
      rawObj = JSON.parse(rawLine);
    } catch {
      return { ok: false, code: "malformed_json", reason: "Launch frame is not valid JSON" };
    }

    const reqParsed = LAUNCH_REQUEST_WIRE_SCHEMA.safeParse(rawObj);
    if (!reqParsed.success) {
      return {
        ok: false,
        code: "malformed_request",
        reason: "Launch request failed strict schema validation",
      };
    }
    const req = reqParsed.data;

    const claimRes = verifyAndConsumeLaunchClaim({
      envelope: req.claim,
      publicKey: this.opts.verifyPublicKey,
      peerUid: peer.uid,
      peerPid: peer.pid,
      supervisorStartedAtMs: this.supervisorStartedAtMs,
      replayCache: this.replayCache,
      nowMs: this.nowMs,
    });
    if (!claimRes.ok) {
      return { ok: false, code: claimRes.code, reason: claimRes.reason };
    }

    const wsRes = validateTenantWorkspacePath({
      tenantRoot: this.opts.tenantRoot,
      tenantId: claimRes.claim.tenantId,
      workspaceId: claimRes.claim.workspaceId,
      claimedCanonicalWorkspacePath: claimRes.claim.canonicalWorkspacePath,
      subrepoRelPath: claimRes.claim.subrepoRelPath,
      statfsTypeReader: this.opts.statfsTypeReader,
    });
    if (!wsRes.ok) {
      return { ok: false, code: wsRes.code, reason: wsRes.reason };
    }

    let brokerDir: string | undefined;
    if (this.opts.brokerSocketHostDir) {
      const bRes = validateBrokerSocketDir(this.opts.brokerSocketHostDir, process.getuid?.() ?? 0);
      if (!bRes.ok) {
        return { ok: false, code: "invalid_broker_dir", reason: bRes.reason };
      }
      brokerDir = bRes.canonicalPath;
    }

    const tAuthDone = performance.now();

    this.sessionSeq += 1;
    const sessionId = `s${this.nowMs().toString(36)}-${process.pid}-${this.sessionSeq}`;
    const containerId = `${this.scopeUnitPrefix}${sessionId}`;
    const scopeUnit = `${containerId}.scope`;
    const bundleDir = path.join(this.opts.bundleRoot, sessionId);

    const launchingRecord: SupervisorStateRecord = {
      sessionId,
      containerId,
      scopeUnit,
      callerPid: peer.pid,
      callerStarttime: peer.starttimeTicks,
      callerCgroup: peer.cgroupPath,
      phase: "launching",
      startedAtMs: this.nowMs(),
      bundleDir,
    };

    // Write durable atomic state BEFORE creating bundle or calling backend.launch().
    await writeAtomicStateRecord(this.opts.stateDir, launchingRecord);
    const tFsyncDone = performance.now();

    this.activeSessions.set(sessionId, launchingRecord);
    if (connId !== undefined) {
      this.connToSession.set(connId, sessionId);
    }

    try {
      await this.opts.backend.launch({
        sessionId,
        containerId,
        scopeUnit,
        bundleDir,
        workspaceHostRoot: wsRes.workspaceHostRoot,
        containerCwd: wsRes.containerCwd,
        args: req.command,
        brokerSocketHostDir: brokerDir,
        directfs: req.directfs,
        overlay2: req.overlay2,
      });

      const runningRecord: SupervisorStateRecord = {
        ...launchingRecord,
        phase: "running",
      };
      await writeAtomicStateRecord(this.opts.stateDir, runningRecord);
      this.activeSessions.set(sessionId, runningRecord);
      const tLaunchDone = performance.now();

      return {
        ok: true,
        sessionId,
        containerId,
        scopeUnit,
        timing: {
          authMs: tAuthDone - t0,
          stateFsyncMs: tFsyncDone - tAuthDone,
          launchMs: tLaunchDone - tFsyncDone,
          totalMs: tLaunchDone - t0,
        },
      };
    } catch (err: unknown) {
      await this.reapSession(sessionId);
      return {
        ok: false,
        code: "launch_failed",
        reason: err instanceof Error ? err.message : String(err),
      };
    }
  }

  /**
   * Per-session serialized reap via `inFlightReaps` map — eliminates concurrent
   * disconnect vs. reconciler races.
   */
  async reapSession(sessionId: string): Promise<void> {
    const existing = this.inFlightReaps.get(sessionId);
    if (existing) {
      await existing;
      return;
    }

    const work = (async () => {
      this.clearWatcher(sessionId);
      const record = this.activeSessions.get(sessionId);
      if (record) {
        try {
          await writeAtomicStateRecord(this.opts.stateDir, {
            ...record,
            phase: "reaping",
          });
        } catch {
          // ignore if state dir already cleaned
        }
        await this.opts.backend.reap({
          containerId: record.containerId,
          scopeUnit: record.scopeUnit,
        });
        await fsp.rm(record.bundleDir, { recursive: true, force: true }).catch(() => undefined);
        this.activeSessions.delete(sessionId);
      }
      await fsp
        .rm(path.join(this.opts.stateDir, `${sessionId}.json`), { force: true })
        .catch(() => undefined);
    })().finally(() => {
      this.inFlightReaps.delete(sessionId);
    });

    this.inFlightReaps.set(sessionId, work);
    await work;
  }

  private clearWatcher(sessionId: string): void {
    const timer = this.watchers.get(sessionId);
    if (timer) {
      clearInterval(timer);
      this.watchers.delete(sessionId);
    }
  }

  private attachPostReconcileLivenessWatcher(record: SupervisorStateRecord): void {
    this.clearWatcher(record.sessionId);
    const pollMs = this.opts.postReconcilePollMs ?? 100;
    const timer = setInterval(() => {
      void this.isCallerAlive(record.callerPid, record.callerStarttime).then((alive) => {
        if (!alive) {
          this.clearWatcher(record.sessionId);
          void this.reapSession(record.sessionId);
        }
      });
    }, pollMs);
    timer.unref();
    this.watchers.set(record.sessionId, timer);
  }

  /**
   * Startup union-sweep reconciler:
   *   - Parses persisted state files via `safeParse` (corrupt/truncated files after `SIGKILL`
   *     are cleaned up without aborting reconciliation).
   *   - Unions persisted state with `backend.listRuntimeSandboxes()`.
   *   - Reaps every phantom `launching` / `reaping` record, every untracked runtime orphan,
   *     and every running record whose `(callerPid, callerStarttime)` is dead/zombie.
   *   - Spares verified live non-zombie peers AND attaches an `.unref()`ed liveness watcher
   *     so subsequent peer death still reaps in `<= 2,000 ms`.
   */
  async reconcileOnStartup(): Promise<ReconcileSummary> {
    const t0 = performance.now();
    await fsp.mkdir(this.opts.stateDir, { recursive: true, mode: 0o700 });

    const persistedByContainer = new Map<string, SupervisorStateRecord>();
    let corruptStateFilesRemoved = 0;

    const entries = await fsp.readdir(this.opts.stateDir);
    for (const file of entries) {
      if (!file.endsWith(".json")) continue;
      const fullPath = path.join(this.opts.stateDir, file);
      try {
        const raw = await fsp.readFile(fullPath, "utf8");
        const parsed = SUPERVISOR_STATE_RECORD_SCHEMA.safeParse(JSON.parse(raw));
        if (!parsed.success) {
          corruptStateFilesRemoved += 1;
          await fsp.rm(fullPath, { force: true });
          continue;
        }
        persistedByContainer.set(parsed.data.containerId, parsed.data);
      } catch {
        corruptStateFilesRemoved += 1;
        await fsp.rm(fullPath, { force: true }).catch(() => undefined);
      }
    }

    const runtimeSandboxes = await this.opts.backend.listRuntimeSandboxes();
    const runtimeByContainer = new Map<string, RuntimeSandboxListing>();
    for (const item of runtimeSandboxes) {
      runtimeByContainer.set(item.containerId, item);
    }

    const allContainerIds = new Set<string>([
      ...persistedByContainer.keys(),
      ...runtimeByContainer.keys(),
    ]);

    const reapedContainers: string[] = [];
    const preservedLiveSessions: string[] = [];

    for (const containerId of allContainerIds) {
      const rec = persistedByContainer.get(containerId);
      const rt = runtimeByContainer.get(containerId);

      if (!rec) {
        await this.opts.backend.reap({
          containerId,
          scopeUnit: rt?.scopeUnit ?? `${containerId}.scope`,
        });
        reapedContainers.push(containerId);
        continue;
      }

      const canPreserve =
        rec.phase === "running" &&
        rt !== undefined &&
        (await this.isCallerAlive(rec.callerPid, rec.callerStarttime));

      if (canPreserve) {
        this.activeSessions.set(rec.sessionId, rec);
        this.attachPostReconcileLivenessWatcher(rec);
        preservedLiveSessions.push(rec.sessionId);
      } else {
        this.activeSessions.set(rec.sessionId, rec);
        await this.reapSession(rec.sessionId);
        reapedContainers.push(containerId);
      }
    }

    return {
      reapedContainers,
      preservedLiveSessions,
      corruptStateFilesRemoved,
      elapsedMs: performance.now() - t0,
    };
  }

  async listen(socketPath: string): Promise<PeercredSupervisorServer> {
    this.server = await startPeercredSupervisorServer({
      socketPath,
      allowedCallerUids: this.opts.allowedCallerUids,
      onRequest: async (ctx) => {
        const res = await this.handleLaunchRequest(ctx.peer, ctx.rawLine, ctx.connId);
        let keepOpen = false;
        if (res.ok) {
          try {
            const parsed = JSON.parse(ctx.rawLine) as { keepOpen?: boolean };
            keepOpen = parsed.keepOpen === true;
          } catch {
            keepOpen = false;
          }
        }
        return {
          response: res as unknown as Record<string, unknown>,
          keepOpen,
        };
      },
      onPeerDisconnect: (connId) => {
        const sessionId = this.connToSession.get(connId);
        this.connToSession.delete(connId);
        if (sessionId) {
          void this.reapSession(sessionId);
        }
      },
    });
    return this.server;
  }

  async shutdown(): Promise<void> {
    for (const sessionId of [...this.watchers.keys()]) {
      this.clearWatcher(sessionId);
    }
    if (this.server) {
      await this.server.close();
      this.server = null;
    }
  }
}
