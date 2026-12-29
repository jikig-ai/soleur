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
import crypto from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { promisify } from "node:util";
import { z } from "zod/v4";
import {
  DEFAULT_JTI_REPLAY_CACHE_CAP,
  JtiReplayCache,
  STRICT_IDENTIFIER_RE,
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
  readonly status?: "running" | "stopped" | "created" | "unknown";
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
  readonly directfs?: boolean;
  readonly overlay2?: Exclude<RunscOverlay2Mode, "all:memory">;
  readonly bindsToService?: string;
  readonly extraReadOnlyBinds?: readonly string[];
  readonly statfsTypeReader?: StatfsTypeReader;
}

const RUNSC_LIST_ENTRY_SCHEMA = z.object({
  id: z.string().min(1),
  status: z.string().optional(),
});

const RUNSC_LIST_JSON_SCHEMA = z.array(RUNSC_LIST_ENTRY_SCHEMA).nullable();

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
      directfs: spec.directfs ?? this.opts.directfs ?? true,
      overlay2: spec.overlay2 ?? this.opts.overlay2 ?? "root:self",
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
      stdio: "ignore",
      detached: true,
    });
    let spawnErr: Error | null = null;
    child.on("error", (err) => {
      spawnErr = err;
    });
    child.once("exit", () => {
      this.children.delete(spec.containerId);
    });
    this.children.set(spec.containerId, child);
    child.unref();

    const hostPid = child.pid ?? 0;
    if (hostPid <= 0) {
      this.children.delete(spec.containerId);
      throw new Error(
        `Failed to spawn systemd-run transient scope for ${spec.containerId}: ${spawnErr ? String(spawnErr) : "no pid"}`,
      );
    }

    // Wait for runsc container state or clean early exit (fail closed on non-zero exit or timeout).
    await this.waitForContainerReadyOrExit(spec.containerId, child, () => spawnErr, 4_000);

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
    getSpawnErr: () => Error | null,
    timeoutMs: number,
  ): Promise<void> {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      const sErr = getSpawnErr();
      if (sErr) {
        throw new Error(`systemd-run spawn error for ${containerId}: ${sErr.message}`);
      }
      if (child.exitCode !== null || child.signalCode !== null) {
        if (child.exitCode === 0 && child.signalCode === null) {
          return;
        }
        throw new Error(
          `Sandbox scope exited prematurely before ready (container=${containerId}, exitCode=${String(child.exitCode)}, signal=${String(child.signalCode)})`,
        );
      }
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
    throw new Error(`Timed out after ${timeoutMs} ms waiting for runsc container ${containerId} readiness`);
  }

  async reap(handle: Pick<SandboxHandle, "containerId" | "scopeUnit">): Promise<void> {
    const child = this.children.get(handle.containerId);
    this.children.delete(handle.containerId);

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
    if (fs.existsSync(this.opts.runscRootDir)) {
      const res = await execFileAsync(
        this.opts.runscBinaryPath,
        buildS2RunscArgs({
          rootDir: this.opts.runscRootDir,
          subcommand: "list",
          subcommandArgs: ["--format", "json"],
          rootless: this.opts.rootless ?? true,
        }),
        { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
      );
      const trimmed = res.stdout.trim();
      if (trimmed.length > 0 && trimmed !== "null") {
        const parsed = RUNSC_LIST_JSON_SCHEMA.safeParse(JSON.parse(trimmed));
        if (!parsed.success) {
          throw new Error(`Invalid JSON from runsc list --format json: ${parsed.error.message}`);
        }
        for (const item of parsed.data ?? []) {
          const st =
            item.status === "running" || item.status === "stopped" || item.status === "created"
              ? item.status
              : "unknown";
          byId.set(item.id, { containerId: item.id, status: st });
        }
      }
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
        status: existing?.status ?? "unknown",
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

const STRICT_SCOPE_UNIT_RE = /^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}\.scope$/;

export const SUPERVISOR_STATE_RECORD_SCHEMA = z.strictObject({
  sessionId: z.string().regex(STRICT_IDENTIFIER_RE),
  containerId: z.string().regex(STRICT_IDENTIFIER_RE),
  scopeUnit: z.string().regex(STRICT_SCOPE_UNIT_RE),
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
  command: z.array(z.string().min(1)).min(1).max(64).optional(),
  keepOpen: z.boolean().optional(),
});

export const DEFAULT_MAX_ACTIVE_SESSIONS = 4;

export async function writeAtomicStateRecord(
  stateDir: string,
  record: SupervisorStateRecord,
): Promise<void> {
  await fsp.mkdir(stateDir, { recursive: true, mode: 0o700 });
  const finalPath = path.join(stateDir, `${record.sessionId}.json`);
  const nonce = crypto.randomBytes(6).toString("hex");
  const tmpPath = path.join(stateDir, `.${record.sessionId}.${process.pid}.${nonce}.tmp`);
  const data = `${JSON.stringify(record)}\n`;
  try {
    const fh = await fsp.open(tmpPath, "w", 0o600);
    try {
      await fh.writeFile(data, "utf8");
      await fh.sync();
    } finally {
      await fh.close();
    }
    await fsp.rename(tmpPath, finalPath);
  } catch (err) {
    await fsp.rm(tmpPath, { force: true }).catch(() => undefined);
    throw err;
  }
  // Directory fsync ensures the renamed directory entry is durable across power loss.
  try {
    const dirFh = await fsp.open(stateDir, fs.constants.O_RDONLY | fs.constants.O_DIRECTORY);
    try {
      await dirFh.sync();
    } finally {
      await dirFh.close();
    }
  } catch {
    // Some virtual filesystems omit directory fsync; best-effort after file fsync + rename.
  }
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
  readonly maxActiveSessions?: number;
  readonly expectedBootId?: string;
  readonly supervisorStartedAtMs?: number;
  readonly statfsTypeReader?: StatfsTypeReader;
  readonly isCallerAlive?: (pid: number, starttime: string) => Promise<boolean>;
  readonly postReconcilePollMs?: number;
  readonly nowMs?: () => number;
  readonly onDisconnectObserved?: (connId: number) => void;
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
  private readonly maxActiveSessions: number;
  private readonly supervisorStartedAtMs: number;
  private readonly scopeUnitPrefix: string;
  private readonly nowMs: () => number;
  private readonly isCallerAlive: (pid: number, starttime: string) => Promise<boolean>;
  private readonly activeSessions = new Map<string, SupervisorStateRecord>();
  private readonly connToSession = new Map<number, string>();
  private readonly inFlightLaunches = new Set<string>();
  private readonly inFlightLaunchConns = new Set<number>();
  private readonly inFlightLaunchPromises = new Set<Promise<unknown>>();
  private readonly disconnectedConns = new Set<number>();
  private readonly launchCancelRequested = new Set<string>();
  private readonly inFlightReaps = new Map<string, Promise<void>>();
  private readonly watchers = new Map<string, NodeJS.Timeout>();
  private server: PeercredSupervisorServer | null = null;
  private shuttingDown = false;
  private sessionSeq = 0;

  constructor(opts: SupervisorDaemonOptions) {
    if (!Array.isArray(opts.allowedCallerUids) || opts.allowedCallerUids.length === 0) {
      throw new Error("allowedCallerUids must be non-empty (fail-closed)");
    }
    const cap = opts.maxActiveSessions ?? DEFAULT_MAX_ACTIVE_SESSIONS;
    if (!Number.isInteger(cap) || cap <= 0) {
      throw new Error(`maxActiveSessions must be a positive integer (got ${cap})`);
    }
    this.opts = opts;
    this.allowedUidSet = new Set<number>(opts.allowedCallerUids);
    this.replayCache = new JtiReplayCache(opts.replayCacheCap ?? DEFAULT_JTI_REPLAY_CACHE_CAP);
    this.maxActiveSessions = cap;
    this.nowMs = opts.nowMs ?? Date.now;
    this.supervisorStartedAtMs = opts.supervisorStartedAtMs ?? this.nowMs();
    this.scopeUnitPrefix = opts.scopeUnitPrefix ?? "soleur-s2-sbx-";
    this.isCallerAlive = opts.isCallerAlive ?? defaultIsCallerProcessAlive;
  }

  private isBundleDirWithinRoot(bundleDir: string): boolean {
    const resolvedRoot = path.resolve(this.opts.bundleRoot);
    const resolvedDir = path.resolve(bundleDir);
    return resolvedDir.startsWith(`${resolvedRoot}${path.sep}`);
  }

  /**
   * Single ordered Guard 2 launch chokepoint:
   *   1. Verify allowlisted `SO_PEERCRED` UID
   *   2. Parse strict outer launch frame
   *   3. Verify domain-separated raw-byte Ed25519 launch claim & consume `jti` synchronously
   *   4. Enforce signed command binding & fail-closed `maxActiveSessions` admission cap (CTO T5/A1)
   *   5. Enforce `#9767` workspace bind-source indirection guard (workspace-root-only)
   *   6. Validate optional supervisor-fixed `brokerSocketHostDir`
   *   7. Persist durable atomic state record (`phase: "launching"`) BEFORE `backend.launch()`
   *   8. Launch sandbox via `SandboxRuntimeBackend`, re-check mid-launch disconnect/cancel, and promote state to `"running"`
   */
  async handleLaunchRequest(
    peer: PeerCredentials,
    rawLine: string,
    connId?: number,
  ): Promise<LaunchResponsePayload> {
    const p = this.handleLaunchRequestInternal(peer, rawLine, connId);
    this.inFlightLaunchPromises.add(p);
    try {
      const res = await p;
      return res.response;
    } finally {
      this.inFlightLaunchPromises.delete(p);
    }
  }

  private async handleLaunchRequestInternal(
    peer: PeerCredentials,
    rawLine: string,
    connId?: number,
  ): Promise<{ readonly response: LaunchResponsePayload; readonly keepOpen: boolean }> {
    const t0 = performance.now();
    if (connId !== undefined) {
      this.inFlightLaunchConns.add(connId);
    }

    let sessionId: string | null = null;
    let launchPromoted = false;
    let keepOpen = false;

    try {
      if (this.shuttingDown) {
        return {
          response: {
            ok: false,
            code: "daemon_shutting_down",
            reason: "Supervisor daemon is shutting down",
          },
          keepOpen: false,
        };
      }

      if (!this.allowedUidSet.has(peer.uid)) {
        return {
          response: {
            ok: false,
            code: "peercred_uid_denied",
            reason: `Peer uid=${peer.uid} is not allowlisted`,
          },
          keepOpen: false,
        };
      }

      let rawObj: unknown;
      try {
        rawObj = JSON.parse(rawLine);
      } catch {
        return {
          response: { ok: false, code: "malformed_json", reason: "Launch frame is not valid JSON" },
          keepOpen: false,
        };
      }

      const reqParsed = LAUNCH_REQUEST_WIRE_SCHEMA.safeParse(rawObj);
      if (!reqParsed.success) {
        return {
          response: {
            ok: false,
            code: "malformed_request",
            reason: "Launch request failed strict schema validation",
          },
          keepOpen: false,
        };
      }
      const req = reqParsed.data;
      keepOpen = req.keepOpen === true;

      const claimRes = verifyAndConsumeLaunchClaim({
        envelope: req.claim,
        publicKey: this.opts.verifyPublicKey,
        peerUid: peer.uid,
        peerPid: peer.pid,
        expectedBootId: this.opts.expectedBootId,
        supervisorStartedAtMs: this.supervisorStartedAtMs,
        replayCache: this.replayCache,
        nowMs: this.nowMs,
      });
      if (!claimRes.ok) {
        return {
          response: { ok: false, code: claimRes.code, reason: claimRes.reason },
          keepOpen: false,
        };
      }

      // Fail closed: supervisor launch requests must always execute an Ed25519-signed command.
      const signedCmd = claimRes.claim.command;
      if (!signedCmd || signedCmd.length === 0) {
        return {
          response: {
            ok: false,
            code: "claim_missing_command",
            reason: "Signed launch claim must include a non-empty command array",
          },
          keepOpen: false,
        };
      }
      if (
        req.command !== undefined &&
        (req.command.length !== signedCmd.length ||
          req.command.some((arg, i) => arg !== signedCmd[i]))
      ) {
        return {
          response: {
            ok: false,
            code: "command_mismatch",
            reason: "Wire command does not match Ed25519-signed claim command",
          },
          keepOpen: false,
        };
      }
      const resolvedCommand = signedCmd;

      const wsRes = validateTenantWorkspacePath({
        tenantRoot: this.opts.tenantRoot,
        tenantId: claimRes.claim.tenantId,
        workspaceId: claimRes.claim.workspaceId,
        claimedCanonicalWorkspacePath: claimRes.claim.canonicalWorkspacePath,
        subrepoRelPath: claimRes.claim.subrepoRelPath,
        statfsTypeReader: this.opts.statfsTypeReader,
      });
      if (!wsRes.ok) {
        return {
          response: { ok: false, code: wsRes.code, reason: wsRes.reason },
          keepOpen: false,
        };
      }

      let brokerDir: string | undefined;
      if (this.opts.brokerSocketHostDir) {
        const bRes = validateBrokerSocketDir(
          this.opts.brokerSocketHostDir,
          process.getuid?.() ?? 0,
        );
        if (!bRes.ok) {
          return {
            response: { ok: false, code: "invalid_broker_dir", reason: bRes.reason },
            keepOpen: false,
          };
        }
        brokerDir = bRes.canonicalPath;
      }

      // Reserve the CTO T5/A1 admission slot SYNCHRONOUSLY before any await to eliminate
      // concurrent burst TOCTOU bypasses across writeAtomicStateRecord fsyncs.
      if (this.activeSessions.size >= this.maxActiveSessions) {
        return {
          response: {
            ok: false,
            code: "admission_cap_reached",
            reason: `Active session cap (${this.maxActiveSessions}) reached (CTO T5/A1)`,
          },
          keepOpen: false,
        };
      }

      const tAuthDone = performance.now();

      this.sessionSeq += 1;
      const newSessionId = `s${this.nowMs().toString(36)}-${process.pid}-${this.sessionSeq}`;
      sessionId = newSessionId;
      const containerId = `${this.scopeUnitPrefix}${newSessionId}`;
      const scopeUnit = `${containerId}.scope`;
      const bundleDir = path.join(this.opts.bundleRoot, newSessionId);

      const launchingRecord: SupervisorStateRecord = {
        sessionId: newSessionId,
        containerId,
        scopeUnit,
        callerPid: peer.pid,
        callerStarttime: peer.starttimeTicks,
        callerCgroup: peer.cgroupPath,
        phase: "launching",
        startedAtMs: this.nowMs(),
        bundleDir,
      };

      this.activeSessions.set(newSessionId, launchingRecord);
      this.inFlightLaunches.add(newSessionId);
      if (connId !== undefined) {
        this.connToSession.set(connId, newSessionId);
      }

      const isCallerGone = (): boolean =>
        this.shuttingDown ||
        this.launchCancelRequested.has(newSessionId) ||
        (connId !== undefined && this.disconnectedConns.has(connId));

      if (isCallerGone()) {
        this.activeSessions.delete(newSessionId);
        this.inFlightLaunches.delete(newSessionId);
        return {
          response: {
            ok: false,
            code: "caller_disconnected",
            reason: "Caller disconnected before sandbox launch began",
          },
          keepOpen: false,
        };
      }

      let tFsyncDone = tAuthDone;
      let cancelledRecord: SupervisorStateRecord | null = null;
      let launchReachedBackend = false;

      try {
        // Write durable atomic state BEFORE creating bundle or calling backend.launch().
        await writeAtomicStateRecord(this.opts.stateDir, launchingRecord);
        tFsyncDone = performance.now();

        if (isCallerGone()) {
          cancelledRecord = launchingRecord;
        } else {
          launchReachedBackend = true;
          await this.opts.backend.launch({
            sessionId: newSessionId,
            containerId,
            scopeUnit,
            bundleDir,
            workspaceHostRoot: wsRes.workspaceHostRoot,
            containerCwd: wsRes.containerCwd,
            args: resolvedCommand,
            brokerSocketHostDir: brokerDir,
          });

          if (isCallerGone()) {
            cancelledRecord = launchingRecord;
          } else {
            const runningRecord: SupervisorStateRecord = {
              ...launchingRecord,
              phase: "running",
            };
            await writeAtomicStateRecord(this.opts.stateDir, runningRecord);

            // Re-check disconnect/shutdown AFTER promotion fsync so a disconnect during
            // the write cannot be overwritten by setting activeSessions to runningRecord.
            if (isCallerGone()) {
              cancelledRecord = runningRecord;
            } else {
              this.activeSessions.set(newSessionId, runningRecord);
              this.inFlightLaunches.delete(newSessionId);
              launchPromoted = true;

              // Non-keepOpen sessions close the control socket immediately after reply; attach a
              // caller-PID liveness watcher so caller exit still reaps and frees the admission slot.
              if (!keepOpen && !this.shuttingDown) {
                this.attachPostReconcileLivenessWatcher(runningRecord);
              }

              const tLaunchDone = performance.now();

              return {
                response: {
                  ok: true,
                  sessionId: newSessionId,
                  containerId,
                  scopeUnit,
                  timing: {
                    authMs: tAuthDone - t0,
                    stateFsyncMs: tFsyncDone - tAuthDone,
                    launchMs: tLaunchDone - tFsyncDone,
                    totalMs: tLaunchDone - t0,
                  },
                },
                keepOpen,
              };
            }
          }
        }
      } catch (err: unknown) {
        this.inFlightLaunches.delete(newSessionId);
        await this.reapSession(newSessionId, launchingRecord).catch(() => undefined);
        return {
          response: {
            ok: false,
            code: "launch_failed",
            reason: err instanceof Error ? err.message : String(err),
          },
          keepOpen: false,
        };
      }

      // Isolated post-try cancellation reap: never triggers catch/double-reap or misclassifies as launch_failed.
      this.inFlightLaunches.delete(newSessionId);
      await this.reapSession(newSessionId, cancelledRecord ?? launchingRecord).catch(() => undefined);
      return {
        response: {
          ok: false,
          code: "caller_disconnected",
          reason: "Caller disconnected or daemon shutting down during sandbox launch; sandbox reaped",
        },
        keepOpen: false,
      };
    } finally {
      if (sessionId !== null) {
        this.inFlightLaunches.delete(sessionId);
        this.launchCancelRequested.delete(sessionId);
        // Only drop the admission slot here if backend.launch() was never entered;
        // once backend.launch() ran, reapSession() owns releasing the slot strictly after backend.reap() succeeds.
        if (!launchPromoted && !launchReachedBackend) {
          this.activeSessions.delete(sessionId);
        }
      }
      if (connId !== undefined) {
        this.inFlightLaunchConns.delete(connId);
        this.disconnectedConns.delete(connId);
        if (!launchPromoted || !keepOpen) {
          this.connToSession.delete(connId);
        }
      }
    }
  }

  /**
   * Per-session serialized reap via `inFlightReaps` map — eliminates concurrent
   * disconnect vs. reconciler races.
   *
   * Fail-closed on `backend.reap()` failure: retains `record` (in `phase: "reaping"`) in
   * `activeSessions` and preserves `${sessionId}.json` + `bundleDir` on disk so admission cap
   * cannot fail open over a still-running container, retries stay executable, and startup
   * reconciliation retains the durable tombstone.
   */
  async reapSession(
    sessionId: string,
    fallbackRecord?: SupervisorStateRecord,
  ): Promise<void> {
    const existing = this.inFlightReaps.get(sessionId);
    if (existing) {
      await existing;
      return;
    }

    const work = (async () => {
      this.clearWatcher(sessionId);
      const record = this.activeSessions.get(sessionId) ?? fallbackRecord;
      if (record) {
        const reapingRecord: SupervisorStateRecord = {
          ...record,
          phase: "reaping",
        };
        this.activeSessions.set(sessionId, reapingRecord);
        try {
          await writeAtomicStateRecord(this.opts.stateDir, reapingRecord);
        } catch {
          // ignore if state dir already cleaned
        }
        await this.opts.backend.reap({
          containerId: record.containerId,
          scopeUnit: record.scopeUnit,
        });
        this.activeSessions.delete(sessionId);
        if (this.isBundleDirWithinRoot(record.bundleDir)) {
          await fsp.rm(record.bundleDir, { recursive: true, force: true }).catch(() => undefined);
        }
      }
      if (STRICT_IDENTIFIER_RE.test(sessionId)) {
        await fsp
          .rm(path.join(this.opts.stateDir, `${sessionId}.json`), { force: true })
          .catch(() => undefined);
      }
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
    if (this.shuttingDown) return;
    this.clearWatcher(record.sessionId);
    const pollMs = this.opts.postReconcilePollMs ?? 100;
    let checking = false;
    const timer = setInterval(() => {
      if (checking) return;
      checking = true;
      void this.isCallerAlive(record.callerPid, record.callerStarttime)
        .then(async (alive) => {
          if (this.shuttingDown) return;
          if (!alive) {
            await this.reapSession(record.sessionId);
            this.clearWatcher(record.sessionId);
          }
        })
        .catch(() => undefined)
        .finally(() => {
          checking = false;
        });
    }, pollMs);
    timer.unref();
    this.watchers.set(record.sessionId, timer);
  }

  /**
   * Startup union-sweep reconciler:
   *   - Sweeps crash-orphaned `.*.tmp` files left by `SIGKILL`.
   *   - Parses persisted state files via strict schema + filename/prefix/bundleRoot confinement
   *     (corrupt/mismatched/duplicate files are unlinked by scanned path without aborting).
   *   - Unions persisted state with `backend.listRuntimeSandboxes()`.
   *   - Reaps every phantom `launching` / `reaping` record, every untracked or stopped runtime
   *     orphan, and every running record whose `(callerPid, callerStarttime)` is dead/zombie.
   *   - Spares verified live non-zombie running peers (when `mode === "preserve-live"`) AND
   *     attaches an `.unref()`ed liveness watcher so subsequent peer death reaps in `<= 2,000 ms`.
   *   - Sweeps unreferenced bundle directories under `bundleRoot`.
   */
  async reconcileOnStartup(
    mode: "preserve-live" | "reap-all" = "preserve-live",
  ): Promise<ReconcileSummary> {
    const t0 = performance.now();
    await fsp.mkdir(this.opts.stateDir, { recursive: true, mode: 0o700 });
    await fsp.mkdir(this.opts.bundleRoot, { recursive: true, mode: 0o700 });

    const persistedByContainer = new Map<string, SupervisorStateRecord>();
    let corruptStateFilesRemoved = 0;

    const entries = await fsp.readdir(this.opts.stateDir);
    for (const file of entries) {
      const fullPath = path.join(this.opts.stateDir, file);
      if (file.startsWith(".") && file.endsWith(".tmp")) {
        await fsp.rm(fullPath, { force: true }).catch(() => undefined);
        continue;
      }
      if (!file.endsWith(".json")) continue;
      try {
        const raw = await fsp.readFile(fullPath, "utf8");
        const parsed = SUPERVISOR_STATE_RECORD_SCHEMA.safeParse(JSON.parse(raw));
        if (
          !parsed.success ||
          file !== `${parsed.data.sessionId}.json` ||
          !parsed.data.containerId.startsWith(this.scopeUnitPrefix) ||
          parsed.data.scopeUnit !== `${parsed.data.containerId}.scope` ||
          !this.isBundleDirWithinRoot(parsed.data.bundleDir) ||
          persistedByContainer.has(parsed.data.containerId)
        ) {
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
    const preservedBundleDirs = new Set<string>();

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

      const runtimeIsLive = rt !== undefined && (rt.status === undefined || rt.status === "running");
      const canPreserve =
        mode === "preserve-live" &&
        rec.phase === "running" &&
        runtimeIsLive &&
        (await this.isCallerAlive(rec.callerPid, rec.callerStarttime));

      if (canPreserve) {
        this.activeSessions.set(rec.sessionId, rec);
        this.attachPostReconcileLivenessWatcher(rec);
        preservedLiveSessions.push(rec.sessionId);
        preservedBundleDirs.add(path.resolve(rec.bundleDir));
      } else {
        this.activeSessions.set(rec.sessionId, rec);
        await this.reapSession(rec.sessionId);
        reapedContainers.push(containerId);
      }
    }

    // Sweep unreferenced bundle directories under bundleRoot.
    const bundleEntries = await fsp.readdir(this.opts.bundleRoot);
    for (const entry of bundleEntries) {
      const candidate = path.resolve(this.opts.bundleRoot, entry);
      if (this.isBundleDirWithinRoot(candidate) && !preservedBundleDirs.has(candidate)) {
        await fsp.rm(candidate, { recursive: true, force: true }).catch(() => undefined);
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
        const p = this.handleLaunchRequestInternal(ctx.peer, ctx.rawLine, ctx.connId);
        this.inFlightLaunchPromises.add(p);
        try {
          const res = await p;
          const payload: Record<string, unknown> = { ...res.response };
          return {
            response: payload,
            keepOpen: res.keepOpen,
          };
        } finally {
          this.inFlightLaunchPromises.delete(p);
        }
      },
      onPeerDisconnect: (connId) => {
        if (this.inFlightLaunchConns.has(connId)) {
          this.disconnectedConns.add(connId);
        }
        const sessionId = this.connToSession.get(connId);
        this.connToSession.delete(connId);
        if (sessionId) {
          if (this.inFlightLaunches.has(sessionId)) {
            // Launch/promotion still in flight: signal cancellation and let
            // handleLaunchRequestInternal execute the single authoritative reap.
            this.launchCancelRequested.add(sessionId);
          } else if (!this.shuttingDown) {
            void this.reapSession(sessionId).catch(() => undefined);
          }
        }
        this.opts.onDisconnectObserved?.(connId);
      },
    });
    return this.server;
  }

  async shutdown(): Promise<void> {
    this.shuttingDown = true;
    for (const sessionId of this.inFlightLaunches) {
      this.launchCancelRequested.add(sessionId);
    }
    for (const sessionId of [...this.watchers.keys()]) {
      this.clearWatcher(sessionId);
    }
    if (this.server) {
      await this.server.close();
      this.server = null;
    }
    this.connToSession.clear();
    while (this.inFlightLaunchPromises.size > 0 || this.inFlightReaps.size > 0) {
      await Promise.allSettled([...this.inFlightLaunchPromises, ...this.inFlightReaps.values()]);
    }
    this.inFlightLaunchConns.clear();
    this.disconnectedConns.clear();
  }
}
