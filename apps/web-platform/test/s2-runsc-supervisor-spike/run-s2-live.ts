/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Live `$0.00` Phase-A Runner
 * (`S2-1` through `S2-6`, CTO Rulings T1–T4, 2026-12-29).
 *
 * Usage:
 *   cd apps/web-platform && ./node_modules/.bin/tsx \
 *     test/s2-runsc-supervisor-spike/run-s2-live.ts \
 *     --runsc /path/to/pinned/runsc \
 *     --bench-dir /data/path/to/ext4-dir \
 *     --run-id s2-phase-a-local \
 *     [--out /path/to/report.json]
 *
 * Exit codes:
 *   0 = PHASE-A PASS (6/6; PENDING PHASE-B CPX32 CONFORMANCE)
 *   1 = Criteria or anti-vacuity FAIL
 *   2 = Config or block-storage guard FAIL
 *   3 = Substrate unavailable (missing runsc / systemd / ext4)
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFile as execFileCb, spawn } from "node:child_process";
import fs from "node:fs";
import fsp from "node:fs/promises";
import net from "node:net";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { z } from "zod/v4";
import {
  generateLaunchClaimKeyPair,
  signLaunchClaim,
  validateTenantWorkspacePath,
  type LaunchClaimPayload,
} from "./launch-claim";
import {
  assertBlockBackedFilesystem,
  buildS2OciConfig,
  buildS2RunscArgs,
  collectNodeExtraRoBinds,
  computePercentile,
  materializeS2OciBundle,
  NonBlockBackedStorageError,
  RunscPinVerificationError,
  TMPFS_MAGIC,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  evaluateS2Results,
  parseS2CliArgs,
  S2_EXIT_CODES,
  serializeS2ConformanceReport,
  type S2PhaseAMeasurements,
} from "./s2-evaluator";
import {
  DirectRunscBackend,
  S2SupervisorDaemon,
  writeAtomicStateRecord,
} from "./supervisor-daemon";
import {
  buildTransientScopeArgs,
  configureSandboxSlice,
  DEFAULT_LOCAL_SLICE,
  DEFAULT_SYSTEM_SLICE,
  listActiveSandboxScopes,
  readScopeCgroupReadback,
  readScopePostExitStatus,
  readSliceCgroupEvents,
  S2_FAST_OOM_PROBE_CAPS,
  S2_STAGE1_SANDBOX_CGROUP_DEFAULTS,
  snapshotUserControlDir,
  stopAndCleanupScope,
  type SystemdBusMode,
} from "./systemd-scope";
import { runWeb1PostureAudit } from "./web1-posture-audit";
import { runWorkspaceBindBenchmark } from "./workspace-bind-bench";

const execFileAsync = promisify(execFileCb);
const HERE = path.dirname(fileURLToPath(import.meta.url));
const APP_ROOT = path.resolve(HERE, "..", "..");

const LAUNCH_TIMING_SCHEMA = z.object({
  authMs: z.number().finite().nonnegative(),
  stateFsyncMs: z.number().finite().nonnegative(),
  launchMs: z.number().finite().nonnegative(),
});

const GUEST_FORK_OUT_SCHEMA = z.object({
  spawnedOk: z.number().int().nonnegative(),
  eagainCount: z.number().int().nonnegative(),
  blocked: z.boolean(),
});

const HOST_FORK_OUT_SCHEMA = z.object({
  eagain: z.boolean(),
});

const CONTROL_RESPONSE_SCHEMA = z.record(z.string(), z.unknown());

async function sendRawControlLine(
  sockPath: string,
  rawLine: string,
  keepOpen: boolean = false,
  timeoutMs: number = 10_000,
): Promise<{ readonly response: Record<string, unknown>; readonly client?: net.Socket }> {
  return new Promise((resolve, reject) => {
    let settled = false;
    const client = net.createConnection(sockPath, () => {
      client.write(`${rawLine}\n`);
    });
    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        client.destroy();
        reject(new Error(`Timed out after ${timeoutMs} ms waiting for supervisor response`));
      }
    }, timeoutMs);
    timer.unref();

    const finishErr = (err: Error): void => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        client.destroy();
        reject(err);
      }
    };

    let buf = "";
    client.setEncoding("utf8");
    client.on("data", (chunk: string) => {
      buf += chunk;
      const nl = buf.indexOf("\n");
      if (nl >= 0 && !settled) {
        settled = true;
        clearTimeout(timer);
        const line = buf.slice(0, nl);
        let parsed: Record<string, unknown>;
        try {
          parsed = CONTROL_RESPONSE_SCHEMA.parse(JSON.parse(line));
        } catch (err: unknown) {
          client.destroy();
          reject(err instanceof Error ? err : new Error(String(err)));
          return;
        }
        if (!keepOpen) {
          client.end();
          resolve({ response: parsed });
        } else {
          resolve({ response: parsed, client });
        }
      }
    });
    client.on("end", () => {
      if (!settled) finishErr(new Error("Supervisor closed socket before sending response frame"));
    });
    client.on("close", () => {
      if (!settled) finishErr(new Error("Supervisor socket closed before sending response frame"));
    });
    client.on("error", finishErr);
  });
}

async function sendControlFrame(
  sockPath: string,
  payload: Record<string, unknown>,
  keepOpen: boolean = false,
): Promise<{ readonly response: Record<string, unknown>; readonly client?: net.Socket }> {
  return sendRawControlLine(sockPath, JSON.stringify(payload), keepOpen);
}

async function runS2_1(opts: {
  readonly runscBinaryPath: string;
  readonly workRoot: string;
  readonly bus: SystemdBusMode;
  readonly slice: string;
  readonly extraRoBinds: readonly string[];
}): Promise<S2PhaseAMeasurements["s2_1"]> {
  const tenantRoot = path.join(opts.workRoot, "s2-1-tenants");
  const wsDir = path.join(tenantRoot, "tenant-s2", "ws-main");
  const symDir = path.join(tenantRoot, "tenant-s2", "ws-symlink");
  const stateDir = path.join(opts.workRoot, "s2-1-state");
  const bundleRoot = path.join(opts.workRoot, "s2-1-bundles");
  const runscRoot = path.join(opts.workRoot, "s2-1-runsc");
  const sockDir = path.join(opts.workRoot, "s2-1-sock");
  fs.mkdirSync(wsDir, { recursive: true, mode: 0o755 });
  fs.symlinkSync("/", symDir);
  fs.mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  fs.mkdirSync(bundleRoot, { recursive: true, mode: 0o700 });
  fs.mkdirSync(runscRoot, { recursive: true, mode: 0o700 });
  fs.mkdirSync(sockDir, { recursive: true, mode: 0o700 });

  const myUid = process.getuid?.() ?? 0;
  const { privateKey, publicKey } = generateLaunchClaimKeyPair();
  const supervisorStartedAtMs = Date.now() - 500;
  const backend = new DirectRunscBackend({
    runscBinaryPath: opts.runscBinaryPath,
    runscRootDir: runscRoot,
    systemdBus: opts.bus,
    slice: opts.slice,
    scopeUnitPrefix: "soleur-s2-t1-",
    rootless: opts.bus === "user",
    extraReadOnlyBinds: opts.extraRoBinds,
  });

  const daemon = new S2SupervisorDaemon({
    tenantRoot,
    stateDir,
    bundleRoot,
    allowedCallerUids: [myUid],
    verifyPublicKey: publicKey,
    backend,
    scopeUnitPrefix: "soleur-s2-t1-",
    supervisorStartedAtMs,
  });

  const sockPath = path.join(sockDir, "control.sock");
  await daemon.listen(sockPath);

  const makeClaim = (overrides: Partial<LaunchClaimPayload> = {}) => {
    const now = Date.now();
    return signLaunchClaim(
      {
        protocolVersion: 1,
        jti: `jti-${now}-${Math.random().toString(36).slice(2, 8)}`,
        tenantId: "tenant-s2",
        workspaceId: "ws-main",
        canonicalWorkspacePath: wsDir,
        command: ["/bin/true"],
        callerUid: myUid,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
        ...overrides,
      },
      privateKey,
    );
  };

  try {
    // Negative authN matrix (10 distinct failure modes with exact rejection code assertions).
    let passedCases = 0;

    const validForReplay = makeClaim({ jti: "jti-replay-live-1" });
    const firstValid = await sendControlFrame(sockPath, {
      op: "launch",
      claim: validForReplay,
    });
    if (firstValid.response.ok === true && typeof firstValid.response.sessionId === "string") {
      await daemon.reapSession(firstValid.response.sessionId);
    } else {
      throw new Error(`Initial valid S2-1 launch failed: ${JSON.stringify(firstValid.response)}`);
    }

    const negCases: readonly {
      readonly name: string;
      readonly expectedCode: string;
      readonly rawLine: string;
    }[] = [
      {
        name: "replay",
        expectedCode: "claim_replayed",
        rawLine: JSON.stringify({ op: "launch", claim: validForReplay }),
      },
      {
        name: "tampered",
        expectedCode: "claim_invalid_signature",
        rawLine: JSON.stringify({
          op: "launch",
          claim: {
            payloadJson: validForReplay.payloadJson.replace("ws-main", "ws-evil"),
            signatureBase64: validForReplay.signatureBase64,
          },
        }),
      },
      {
        name: "ttl-exceeded",
        expectedCode: "claim_ttl_exceeded",
        rawLine: JSON.stringify({
          op: "launch",
          claim: makeClaim({ issuedAtMs: Date.now(), expiresAtMs: Date.now() + 35_000 }),
        }),
      },
      {
        name: "expired",
        expectedCode: "claim_expired",
        rawLine: JSON.stringify({
          op: "launch",
          claim: makeClaim({
            issuedAtMs: supervisorStartedAtMs + 1,
            expiresAtMs: supervisorStartedAtMs + 10,
          }),
        }),
      },
      {
        name: "postdated",
        expectedCode: "claim_postdated",
        rawLine: JSON.stringify({
          op: "launch",
          claim: makeClaim({ issuedAtMs: Date.now() + 10_000, expiresAtMs: Date.now() + 25_000 }),
        }),
      },
      {
        name: "pre-restart",
        expectedCode: "claim_pre_restart",
        rawLine: JSON.stringify({
          op: "launch",
          claim: makeClaim({
            issuedAtMs: supervisorStartedAtMs - 10,
            expiresAtMs: supervisorStartedAtMs + 15_000,
          }),
        }),
      },
      {
        name: "wrong-uid",
        expectedCode: "peercred_uid_mismatch",
        rawLine: JSON.stringify({ op: "launch", claim: makeClaim({ callerUid: myUid + 1 }) }),
      },
      {
        name: "symlink-workspace",
        expectedCode: "mount_indirection_symlink",
        rawLine: JSON.stringify({
          op: "launch",
          claim: makeClaim({ workspaceId: "ws-symlink", canonicalWorkspacePath: symDir }),
        }),
      },
      {
        name: "malformed",
        expectedCode: "claim_malformed_envelope",
        rawLine: JSON.stringify({ op: "launch", claim: "not-an-envelope" }),
      },
      {
        name: "oversized-frame",
        expectedCode: "frame_oversized",
        rawLine: "x".repeat(70_000),
      },
    ];
    const totalCases = negCases.length;

    for (const c of negCases) {
      const res = await sendRawControlLine(sockPath, c.rawLine);
      if (res.response.ok === false && res.response.code === c.expectedCode) {
        passedCases += 1;
      }
    }

    // Interleaved launch latency: 1 untimed warmup + 10 timed pairs (bare runsc vs supervised).
    const trials = 10;
    const bareSamples: number[] = [];
    const supSamples: number[] = [];
    const authSamples: number[] = [];
    const fsyncSamples: number[] = [];
    const launchSamples: number[] = [];

    const runBareOnce = async (idx: number): Promise<number> => {
      const bDir = path.join(bundleRoot, `bare-${idx}`);
      const cid = `s2-bare-${process.pid}-${idx}`;
      fs.mkdirSync(bDir, { recursive: true, mode: 0o700 });
      const oci = buildS2OciConfig({
        args: ["/bin/true"],
        workspaceHostDir: wsDir,
        extraReadOnlyBinds: opts.extraRoBinds,
      });
      materializeS2OciBundle(bDir, oci);
      const t0 = performance.now();
      await execFileAsync(
        opts.runscBinaryPath,
        buildS2RunscArgs({
          rootDir: runscRoot,
          subcommand: "run",
          subcommandArgs: ["--bundle", bDir, cid],
          rootless: opts.bus === "user",
          directfs: true,
          overlay2: "root:self",
        }),
        { encoding: "utf8", signal: AbortSignal.timeout(15_000) },
      );
      const elapsed = performance.now() - t0;
      await execFileAsync(
        opts.runscBinaryPath,
        buildS2RunscArgs({
          rootDir: runscRoot,
          subcommand: "delete",
          subcommandArgs: ["--force", cid],
          rootless: opts.bus === "user",
        }),
        { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
      ).catch(() => undefined);
      await fsp.rm(bDir, { recursive: true, force: true }).catch(() => undefined);
      return elapsed;
    };

    const runSupervisedOnce = async (): Promise<{
      readonly totalMs: number;
      readonly authMs: number;
      readonly stateFsyncMs: number;
      readonly launchMs: number;
    }> => {
      const t0 = performance.now();
      const res = await sendControlFrame(sockPath, {
        op: "launch",
        claim: makeClaim(),
      });
      const totalMs = performance.now() - t0;
      if (res.response.ok !== true || typeof res.response.sessionId !== "string") {
        throw new Error(`Supervised launch trial failed: ${JSON.stringify(res.response)}`);
      }
      const timing = LAUNCH_TIMING_SCHEMA.parse(res.response.timing);
      await daemon.reapSession(res.response.sessionId);
      return {
        totalMs,
        authMs: timing.authMs,
        stateFsyncMs: timing.stateFsyncMs,
        launchMs: timing.launchMs,
      };
    };

    for (let i = -1; i < trials; i += 1) {
      const bareMs = await runBareOnce(i);
      const sup = await runSupervisedOnce();
      if (i >= 0) {
        bareSamples.push(bareMs);
        supSamples.push(sup.totalMs);
        authSamples.push(sup.authMs);
        fsyncSamples.push(sup.stateFsyncMs);
        launchSamples.push(sup.launchMs);
      }
    }

    const bareP95 = computePercentile(bareSamples, 95);
    const supP95 = computePercentile(supSamples, 95);
    return {
      authRejectionsPassed: passedCases === totalCases,
      authRejectionCasesPassed: passedCases,
      authRejectionCasesTotal: totalCases,
      trials,
      bareRunscReadyP95Ms: bareP95,
      supervisedReadyP95Ms: supP95,
      supervisedReadyMaxMs: Math.max(...supSamples),
      orchestrationDeltaP95Ms: supP95 - bareP95,
      stageBreakdownP95Ms: {
        authMs: computePercentile(authSamples, 95),
        stateFsyncMs: computePercentile(fsyncSamples, 95),
        launchMs: computePercentile(launchSamples, 95),
      },
    };
  } finally {
    await daemon.shutdown();
  }
}

async function runS2_2(opts: {
  readonly runscBinaryPath: string;
  readonly workRoot: string;
  readonly bus: SystemdBusMode;
  readonly slice: string;
  readonly extraRoBinds: readonly string[];
}): Promise<S2PhaseAMeasurements["s2_2"]> {
  const userControlBefore = snapshotUserControlDir();
  const sliceRes = await configureSandboxSlice({ bus: opts.bus, slice: opts.slice });
  if (!sliceRes.ok) {
    throw new Error(`Failed configuring ${opts.slice}: ${sliceRes.stderr}`);
  }

  const wsDir = path.join(opts.workRoot, "s2-2-ws");
  const runscRoot = path.join(opts.workRoot, "s2-2-runsc");
  fs.mkdirSync(wsDir, { recursive: true, mode: 0o755 });
  fs.mkdirSync(runscRoot, { recursive: true, mode: 0o700 });
  const nodeExec = fs.realpathSync(process.execPath);

  // 1. Default cap readback (`MemoryHigh=infinity/1024M/0/256/OOMPolicy=stop`, CTO T5) behind readiness probe.
  const readbackUnit = `soleur-s2-cg-rb-${process.pid}.scope`;
  const readbackBundle = path.join(opts.workRoot, "s2-2-bundle-rb");
  const readbackCid = `s2-cg-rb-${process.pid}`;
  fs.mkdirSync(readbackBundle, { recursive: true, mode: 0o700 });
  materializeS2OciBundle(
    readbackBundle,
    buildS2OciConfig({
      args: [nodeExec, "-e", "setTimeout(() => process.exit(0), 5000)"],
      workspaceHostDir: wsDir,
      extraReadOnlyBinds: opts.extraRoBinds,
    }),
  );

  const rbChild = spawn(
    "systemd-run",
    buildTransientScopeArgs({
      bus: opts.bus,
      unitName: readbackUnit,
      slice: opts.slice,
      caps: S2_STAGE1_SANDBOX_CGROUP_DEFAULTS,
      command: [
        opts.runscBinaryPath,
        ...buildS2RunscArgs({
          rootDir: runscRoot,
          subcommand: "run",
          subcommandArgs: ["--bundle", readbackBundle, readbackCid],
          rootless: opts.bus === "user",
        }),
      ],
    }),
    { stdio: "ignore" },
  );
  rbChild.on("error", () => {
    // handled by readbackVerified remaining false
  });

  let readbackVerified = false;
  let swapCurrentBytes = 0;
  try {
    const rbDeadline = Date.now() + 4_000;
    while (Date.now() < rbDeadline && rbChild.exitCode === null) {
      if (rbChild.pid) {
        const rb = await readScopeCgroupReadback({
          bus: opts.bus,
          unitName: readbackUnit,
          pid: rbChild.pid,
          expectedCaps: S2_STAGE1_SANDBOX_CGROUP_DEFAULTS,
        });
        swapCurrentBytes = rb.cgroupMemorySwapCurrent;
        if (rb.verified) {
          readbackVerified = true;
          break;
        }
      }
      await new Promise((r) => setTimeout(r, 80));
    }
  } finally {
    if (rbChild.exitCode === null) rbChild.kill("SIGKILL");
    await stopAndCleanupScope(opts.bus, readbackUnit);
    await execFileAsync(
      opts.runscBinaryPath,
      buildS2RunscArgs({
        rootDir: runscRoot,
        subcommand: "delete",
        subcommandArgs: ["--force", readbackCid],
        rootless: opts.bus === "user",
      }),
      { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
    ).catch(() => undefined);
  }

  // 2a. Guest RLIMIT_NPROC=256 fork-bomb probe inside runsc (counts real spawned PIDs without clamping).
  const guestForkUnit = `soleur-s2-cg-gfork-${process.pid}.scope`;
  const guestForkBundle = path.join(opts.workRoot, "s2-2-bundle-gfork");
  const guestForkCid = `s2-cg-gfork-${process.pid}`;
  fs.mkdirSync(guestForkBundle, { recursive: true, mode: 0o700 });
  const guestForkJs = `
    const { spawn } = require("node:child_process");
    const kids = [];
    let spawnedOk = 0;
    let eagainCount = 0;
    for (let i = 0; i < 320; i++) {
      try {
        const c = spawn("/bin/sleep", ["30"], { stdio: "ignore" });
        if (typeof c.pid === "number" && c.pid > 0) {
          spawnedOk += 1;
        }
        c.on("error", (err) => {
          if (err && (err.code === "EAGAIN" || err.code === "ENOMEM")) {
            eagainCount += 1;
          }
        });
        kids.push(c);
      } catch (err) {
        if (err && (err.code === "EAGAIN" || err.code === "ENOMEM")) {
          eagainCount += 1;
        }
        break;
      }
    }
    setTimeout(() => {
      for (const c of kids) { try { c.kill("SIGKILL"); } catch {} }
      process.stdout.write(JSON.stringify({ spawnedOk, eagainCount, blocked: eagainCount > 0 && spawnedOk <= 256 }) + "\\n");
      process.exit(0);
    }, 600);
  `;
  materializeS2OciBundle(
    guestForkBundle,
    buildS2OciConfig({
      args: [nodeExec, "-e", guestForkJs],
      workspaceHostDir: wsDir,
      rlimitNproc: 256,
      extraReadOnlyBinds: opts.extraRoBinds,
    }),
  );

  let guestRlimitNprocBlocked = false;
  let guestPidsPeak = 0;
  try {
    const gfRes = await execFileAsync(
      "systemd-run",
      buildTransientScopeArgs({
        bus: opts.bus,
        unitName: guestForkUnit,
        slice: opts.slice,
        caps: S2_STAGE1_SANDBOX_CGROUP_DEFAULTS,
        command: [
          opts.runscBinaryPath,
          ...buildS2RunscArgs({
            rootDir: runscRoot,
            subcommand: "run",
            subcommandArgs: ["--bundle", guestForkBundle, guestForkCid],
            rootless: opts.bus === "user",
          }),
        ],
      }),
      { encoding: "utf8", signal: AbortSignal.timeout(20_000) },
    );
    const parsed = GUEST_FORK_OUT_SCHEMA.parse(
      JSON.parse(gfRes.stdout.trim().split("\n").pop() ?? "{}"),
    );
    guestRlimitNprocBlocked = parsed.blocked && parsed.eagainCount > 0;
    guestPidsPeak = parsed.spawnedOk;
  } catch {
    // Fail closed: an unexpected execution failure must never satisfy the fork-bomb proof.
    guestRlimitNprocBlocked = false;
    guestPidsPeak = 9999;
  } finally {
    await stopAndCleanupScope(opts.bus, guestForkUnit);
    await execFileAsync(
      opts.runscBinaryPath,
      buildS2RunscArgs({
        rootDir: runscRoot,
        subcommand: "delete",
        subcommandArgs: ["--force", guestForkCid],
        rootless: opts.bus === "user",
      }),
      { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
    ).catch(() => undefined);
  }

  // 2b. Host cgroup v2 `pids.max` EAGAIN probe directly inside transient scope under slice.
  const eventsBeforePids = await readSliceCgroupEvents({ bus: opts.bus, slice: opts.slice });
  const hostForkUnit = `soleur-s2-cg-hfork-${process.pid}.scope`;
  let hostCgroupPidsMaxBlocked = false;
  const hostForkJs = `
    const { spawnSync } = require("node:child_process");
    const { spawn } = require("node:child_process");
    const kids = [];
    let eagain = false;
    for (let i = 0; i < 40; i++) {
      const c = spawn("/bin/sleep", ["5"], { stdio: "ignore" });
      c.on("error", () => { eagain = true; });
      kids.push(c);
    }
    const probe = spawnSync("/bin/true");
    if (probe.error) eagain = true;
    setTimeout(() => {
      for (const c of kids) { try { c.kill("SIGKILL"); } catch {} }
      process.stdout.write(JSON.stringify({ eagain }) + "\\n");
      process.exit(0);
    }, 300);
  `;
  try {
    const hfRes = await execFileAsync(
      "systemd-run",
      buildTransientScopeArgs({
        bus: opts.bus,
        unitName: hostForkUnit,
        slice: opts.slice,
        caps: { ...S2_STAGE1_SANDBOX_CGROUP_DEFAULTS, tasksMax: 24 },
        command: [nodeExec, "-e", hostForkJs],
      }),
      { encoding: "utf8", signal: AbortSignal.timeout(15_000) },
    );
    const parsed = HOST_FORK_OUT_SCHEMA.parse(
      JSON.parse(hfRes.stdout.trim().split("\n").pop() ?? "{}"),
    );
    hostCgroupPidsMaxBlocked = parsed.eagain;
  } catch {
    hostCgroupPidsMaxBlocked = false;
  } finally {
    await stopAndCleanupScope(opts.bus, hostForkUnit);
  }
  const eventsAfterPids = await readSliceCgroupEvents({ bus: opts.bus, slice: opts.slice });
  const hostPidsMaxEventsDelta = Math.max(
    0,
    eventsAfterPids.pidsMaxEvents - eventsBeforePids.pidsMaxEvents,
  );
  if (hostPidsMaxEventsDelta >= 1) {
    hostCgroupPidsMaxBlocked = true;
  }

  // 3. Fast live `MemoryMax` OOM probe (CTO T5: `MemoryHigh=infinity`, `MemoryMax=256M`, `MemorySwapMax=0`, `OOMPolicy=stop`).
  const eventsBeforeOom = await readSliceCgroupEvents({ bus: opts.bus, slice: opts.slice });
  const oomUnit = `soleur-s2-cg-oom-${process.pid}.scope`;
  const oomBundle = path.join(opts.workRoot, "s2-2-bundle-oom");
  const oomCid = `s2-cg-oom-${process.pid}`;
  fs.mkdirSync(oomBundle, { recursive: true, mode: 0o700 });
  const oomPy = [
    "bufs = []",
    "for i in range(128):",
    "  b = bytearray(8 * 1024 * 1024)",
    "  b[0::4096] = bytes([0xaa] * (len(b) // 4096))",
    "  bufs.append(b)",
  ].join("\n");
  materializeS2OciBundle(
    oomBundle,
    buildS2OciConfig({
      args: ["/usr/bin/python3", "-c", oomPy],
      workspaceHostDir: wsDir,
      extraReadOnlyBinds: opts.extraRoBinds,
    }),
  );

  let watchdogTimedOut = false;
  let oomResultObserved = "unknown";
  let sliceOomKillDelta = 0;
  try {
    try {
      await execFileAsync(
        "systemd-run",
        buildTransientScopeArgs({
          bus: opts.bus,
          unitName: oomUnit,
          slice: opts.slice,
          caps: S2_FAST_OOM_PROBE_CAPS,
          command: [
            opts.runscBinaryPath,
            ...buildS2RunscArgs({
              rootDir: runscRoot,
              subcommand: "run",
              subcommandArgs: ["--bundle", oomBundle, oomCid],
              rootless: opts.bus === "user",
            }),
          ],
        }),
        { encoding: "utf8", signal: AbortSignal.timeout(30_000) },
      );
    } catch (err: unknown) {
      if (
        err !== null &&
        typeof err === "object" &&
        (("name" in err && err.name === "AbortError") ||
          ("code" in err && err.code === "ABORT_ERR"))
      ) {
        watchdogTimedOut = true;
      }
    }

    // Read post-exit Result verbatim BEFORE reset-failed (never passed --collect).
    const postExit = await readScopePostExitStatus(opts.bus, oomUnit);
    const eventsAfterOom = await readSliceCgroupEvents({ bus: opts.bus, slice: opts.slice });
    sliceOomKillDelta = Math.max(0, eventsAfterOom.oomKill - eventsBeforeOom.oomKill);
    swapCurrentBytes = Math.max(swapCurrentBytes, eventsAfterOom.swapCurrentBytes);
    oomResultObserved = postExit.result || "unknown";
  } finally {
    await stopAndCleanupScope(opts.bus, oomUnit);
    await execFileAsync(
      opts.runscBinaryPath,
      buildS2RunscArgs({
        rootDir: runscRoot,
        subcommand: "delete",
        subcommandArgs: ["--force", oomCid],
        rootless: opts.bus === "user",
      }),
      { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
    ).catch(() => undefined);
  }

  const lingeringScopes = await listActiveSandboxScopes(opts.bus, "soleur-s2-cg-");
  const userControlAfter = snapshotUserControlDir();
  const userControlDirUnchanged =
    JSON.stringify(userControlBefore) === JSON.stringify(userControlAfter);

  return {
    cgroupV2ReadbackVerified: readbackVerified,
    userControlDirUnchanged,
    guestRlimitNprocBlocked,
    guestPidsPeak,
    hostCgroupPidsMaxBlocked,
    hostPidsMaxEventsDelta,
    oomResultObserved,
    sliceOomKillDelta,
    swapCurrentBytes,
    watchdogTimedOut,
    lingeringScopesAfterExit: lingeringScopes.length,
  };
}

async function runS2_3(opts: {
  readonly runscBinaryPath: string;
  readonly workRoot: string;
  readonly bus: SystemdBusMode;
  readonly slice: string;
  readonly extraRoBinds: readonly string[];
}): Promise<S2PhaseAMeasurements["s2_3"]> {
  const tenantRoot = path.join(opts.workRoot, "s2-3-tenants");
  const wsDir = path.join(tenantRoot, "tenant-s2", "ws-reap");
  const stateDir = path.join(opts.workRoot, "s2-3-state");
  const bundleRoot = path.join(opts.workRoot, "s2-3-bundles");
  const runscRoot = path.join(opts.workRoot, "s2-3-runsc");
  const sockDir = path.join(opts.workRoot, "s2-3-sock");
  fs.mkdirSync(wsDir, { recursive: true, mode: 0o755 });
  fs.mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  fs.mkdirSync(bundleRoot, { recursive: true, mode: 0o700 });
  fs.mkdirSync(runscRoot, { recursive: true, mode: 0o700 });
  fs.mkdirSync(sockDir, { recursive: true, mode: 0o700 });

  const myUid = process.getuid?.() ?? 0;
  const { privateKey, publicKey } = generateLaunchClaimKeyPair();
  const scopePrefix = `soleur-s2-r3-${process.pid}-`;
  const backend = new DirectRunscBackend({
    runscBinaryPath: opts.runscBinaryPath,
    runscRootDir: runscRoot,
    systemdBus: opts.bus,
    slice: opts.slice,
    scopeUnitPrefix: scopePrefix,
    rootless: opts.bus === "user",
    extraReadOnlyBinds: opts.extraRoBinds,
  });

  const daemon = new S2SupervisorDaemon({
    tenantRoot,
    stateDir,
    bundleRoot,
    allowedCallerUids: [myUid],
    verifyPublicKey: publicKey,
    backend,
    scopeUnitPrefix: scopePrefix,
    supervisorStartedAtMs: Date.now() - 1_000,
    postReconcilePollMs: 50,
  });

  const sockPath = path.join(sockDir, "reap.sock");
  await daemon.listen(sockPath);

  const makeClaim = () => {
    const now = Date.now();
    return signLaunchClaim(
      {
        protocolVersion: 1,
        jti: `jti-r3-${now}-${Math.random().toString(36).slice(2, 8)}`,
        tenantId: "tenant-s2",
        workspaceId: "ws-reap",
        canonicalWorkspacePath: wsDir,
        command: ["/bin/sleep", "30"],
        callerUid: myUid,
        issuedAtMs: now,
        expiresAtMs: now + 20_000,
      },
      privateKey,
    );
  };

  // Part A: 3 trials of child-PID-only parent SIGKILL -> reap in <= 2,000 ms.
  const parentReapTimes: number[] = [];
  const spawnedChildren: ReturnType<typeof spawn>[] = [];
  let restartedDaemon: S2SupervisorDaemon | null = null;
  const clientHelperJs = `
    const net = require("node:net");
    const sock = process.argv[1];
    const line = process.argv[2];
    const c = net.createConnection(sock, () => c.write(line + "\\n"));
    let buf = "";
    c.setEncoding("utf8");
    c.on("data", (d) => {
      buf += d;
      const nl = buf.indexOf("\\n");
      if (nl >= 0) {
        process.stdout.write(buf.slice(0, nl) + "\\n");
        // Stay alive holding socket open until SIGKILL
        setInterval(() => {}, 10000);
      }
    });
  `;

  const spawnCallerAndLaunch = async (): Promise<{
    readonly child: ReturnType<typeof spawn>;
    readonly containerId: string;
  }> => {
    const reqLine = JSON.stringify({
      op: "launch",
      claim: makeClaim(),
      keepOpen: true,
    });
    const child = spawn(process.execPath, ["-e", clientHelperJs, sockPath, reqLine], {
      stdio: ["ignore", "pipe", "pipe"],
    });
    spawnedChildren.push(child);
    const reply = await new Promise<Record<string, unknown>>((resolve, reject) => {
      let settled = false;
      let out = "";
      let errOut = "";
      const timer = setTimeout(() => {
        if (!settled) {
          settled = true;
          reject(new Error(`Timed out waiting for S2-3 caller launch reply: ${errOut.trim()}`));
        }
      }, 10_000);
      timer.unref();
      child.stdout.setEncoding("utf8");
      child.stderr.setEncoding("utf8");
      child.stderr.on("data", (chunk: string) => {
        errOut += chunk;
      });
      child.stdout.on("data", (chunk: string) => {
        out += chunk;
        const nl = out.indexOf("\n");
        if (nl >= 0 && !settled) {
          settled = true;
          clearTimeout(timer);
          try {
            resolve(CONTROL_RESPONSE_SCHEMA.parse(JSON.parse(out.slice(0, nl))));
          } catch (err: unknown) {
            reject(err instanceof Error ? err : new Error(String(err)));
          }
        }
      });
      child.once("error", (err) => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          reject(err);
        }
      });
      child.once("exit", (code) => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          reject(new Error(`caller exited early: code=${String(code)} stderr=${errOut.trim()}`));
        }
      });
    });
    if (reply.ok !== true || typeof reply.containerId !== "string") {
      throw new Error(`S2-3 launch failed: ${JSON.stringify(reply)}`);
    }
    return { child, containerId: reply.containerId };
  };

  try {
    for (let i = 0; i < 3; i += 1) {
      const { child: callerChild, containerId: targetCid } = await spawnCallerAndLaunch();

      const tKill = performance.now();
      callerChild.kill("SIGKILL");
      const deadline = Date.now() + 3_000;
      while (Date.now() < deadline) {
        const remaining = await backend.listRuntimeSandboxes();
        if (!remaining.some((r) => r.containerId === targetCid)) {
          break;
        }
        await new Promise((r) => setTimeout(r, 30));
      }
      parentReapTimes.push(performance.now() - tKill);
    }

    const postParentRemaining = await backend.listRuntimeSandboxes();
    const postParentScopes = await listActiveSandboxScopes(opts.bus, scopePrefix);

    // Part B: Crash-restart reconciliation with 1 dead caller orphan, 1 phantom launching record,
    // and 1 live non-zombie caller child (positive liveness control + subsequent SIGKILL).
    const deadPeer = await spawnCallerAndLaunch();
    const livePeer = await spawnCallerAndLaunch();

    // Shut down supervisor abruptly (closing acceptor without reaping active sandboxes).
    await daemon.shutdown();

    // Kill the dead peer while supervisor is down, and plant a phantom "launching" record.
    deadPeer.child.kill("SIGKILL");
    await new Promise((r) => setTimeout(r, 150));
    const phantomCid = `${scopePrefix}phantom`;
    await writeAtomicStateRecord(stateDir, {
      sessionId: "phantom",
      containerId: phantomCid,
      scopeUnit: `${phantomCid}.scope`,
      callerPid: deadPeer.child.pid ?? 999999,
      callerStarttime: "0",
      callerCgroup: "0::/user.slice",
      phase: "launching",
      startedAtMs: Date.now() - 2_000,
      bundleDir: path.join(bundleRoot, "phantom"),
    });

    // Fresh restarted supervisor runs startup union-sweep reconciler.
    restartedDaemon = new S2SupervisorDaemon({
      tenantRoot,
      stateDir,
      bundleRoot,
      allowedCallerUids: [myUid],
      verifyPublicKey: publicKey,
      backend,
      scopeUnitPrefix: scopePrefix,
      supervisorStartedAtMs: Date.now(),
      postReconcilePollMs: 50,
    });

    const summary = await restartedDaemon.reconcileOnStartup();
    const afterReconcile = await backend.listRuntimeSandboxes();
    const livePeerPreserved =
      summary.preservedLiveSessions.length === 1 &&
      afterReconcile.some((r) => r.containerId === livePeer.containerId);
    const deadReaped = !afterReconcile.some((r) => r.containerId === deadPeer.containerId);
    const phantomLaunchingCleaned = !fs.existsSync(path.join(stateDir, "phantom.json"));

    // Now kill the spared live peer and measure post-reconcile watcher reap latency.
    const tLiveKill = performance.now();
    livePeer.child.kill("SIGKILL");
    const liveDeadline = Date.now() + 3_000;
    while (Date.now() < liveDeadline) {
      const rem = await backend.listRuntimeSandboxes();
      if (!rem.some((r) => r.containerId === livePeer.containerId)) {
        break;
      }
      await new Promise((r) => setTimeout(r, 30));
    }
    const postReconcileReapMs = performance.now() - tLiveKill;
    const finalRemaining = await backend.listRuntimeSandboxes();
    const finalScopes = await listActiveSandboxScopes(opts.bus, scopePrefix);
    await restartedDaemon.shutdown();
    restartedDaemon = null;

    return {
      parentDeathReapP95Ms: computePercentile(parentReapTimes, 95),
      parentDeathReapMaxMs: Math.max(...parentReapTimes),
      orphanedPidsAfterParentKill: postParentRemaining.length,
      orphanedContainersAfterParentKill: postParentRemaining.length,
      orphanedScopesAfterParentKill: postParentScopes.length,
      crashReconcileElapsedMs: summary.elapsedMs,
      orphansAfterCrashReconcile: (deadReaped ? 0 : 1) + finalRemaining.length + finalScopes.length,
      phantomLaunchingCleaned,
      livePeerPreserved,
      postReconcileReapMs,
      reapTargetsScopeAndContainer:
        postParentRemaining.length === 0 &&
        postParentScopes.length === 0 &&
        finalRemaining.length === 0 &&
        finalScopes.length === 0,
    };
  } finally {
    for (const c of spawnedChildren) {
      if (c.exitCode === null) c.kill("SIGKILL");
    }
    if (restartedDaemon) {
      await restartedDaemon.shutdown().catch(() => undefined);
    }
    await daemon.shutdown().catch(() => undefined);
  }
}

async function verifyPhaseASubstrate(bus: SystemdBusMode): Promise<readonly string[]> {
  const missing: string[] = [];
  for (const [cmd, args, label] of [
    ["systemctl", bus === "user" ? ["--user", "show-environment"] : ["show-environment"], `systemd-${bus}-bus`],
    ["systemd-run", ["--version"], "systemd-run"],
    ["python3", ["--version"], "python3"],
  ] as const) {
    try {
      await execFileAsync(cmd, [...args], {
        encoding: "utf8",
        signal: AbortSignal.timeout(3_000),
      });
    } catch {
      missing.push(label);
    }
  }
  return missing;
}

function isAllowedS2PhaseAPath(repoRelPath: string): boolean {
  return (
    repoRelPath.startsWith("apps/web-platform/test/s2-runsc-supervisor-spike/") ||
    repoRelPath === "apps/web-platform/test/helpers/real-sdk-files.ts" ||
    repoRelPath.startsWith("knowledge-base/")
  );
}

async function main(): Promise<number> {
  let cli;
  try {
    cli = parseS2CliArgs(process.argv.slice(2));
  } catch (err) {
    process.stderr.write(`Config error: ${String(err)}\n`);
    return S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL;
  }

  if (!cli.runscPath || !cli.benchDir) {
    process.stderr.write("Usage: run-s2-live.ts --runsc <path> --bench-dir <ext4-dir> [--run-id <id>] [--out <file>]\n");
    return S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL;
  }

  try {
    verifyInstalledRunscBinary({ binaryPath: cli.runscPath });
  } catch (err) {
    if (err instanceof RunscPinVerificationError) {
      process.stderr.write(`runsc substrate verification failed (${err.code}): ${err.message}\n`);
      return S2_EXIT_CODES.SUBSTRATE_UNAVAILABLE;
    }
    throw err;
  }

  const missingSubstrate = await verifyPhaseASubstrate(cli.bus);
  if (missingSubstrate.length > 0) {
    process.stderr.write(`Phase-A substrate unavailable (exit 3): missing ${missingSubstrate.join(", ")}\n`);
    return S2_EXIT_CODES.SUBSTRATE_UNAVAILABLE;
  }

  fs.mkdirSync(cli.benchDir, { recursive: true, mode: 0o700 });
  try {
    assertBlockBackedFilesystem(cli.benchDir);
  } catch (err) {
    if (err instanceof NonBlockBackedStorageError) {
      process.stderr.write(`Storage guard failed: ${err.message}\n`);
      return S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL;
    }
    throw err;
  }

  const workRoot = fs.mkdtempSync(path.join(cli.benchDir, "s2-live-"));
  let signalExitCode: number | null = null;
  const onSignal = (sig: NodeJS.Signals): void => {
    signalExitCode = sig === "SIGTERM" ? 143 : 130;
    process.exitCode = signalExitCode;
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  const extraRoBinds = collectNodeExtraRoBinds();
  const slice = cli.bus === "system" ? DEFAULT_SYSTEM_SLICE : DEFAULT_LOCAL_SLICE;

  try {
    const s2_1 = await runS2_1({
      runscBinaryPath: cli.runscPath,
      workRoot,
      bus: cli.bus,
      slice,
      extraRoBinds,
    });
    if (signalExitCode !== null) return signalExitCode;
    const s2_2 = await runS2_2({
      runscBinaryPath: cli.runscPath,
      workRoot,
      bus: cli.bus,
      slice,
      extraRoBinds,
    });
    if (signalExitCode !== null) return signalExitCode;
    const s2_3 = await runS2_3({
      runscBinaryPath: cli.runscPath,
      workRoot,
      bus: cli.bus,
      slice,
      extraRoBinds,
    });
    if (signalExitCode !== null) return signalExitCode;

    const benchRoot = path.join(workRoot, "s2-4-bench");
    fs.mkdirSync(benchRoot, { recursive: true, mode: 0o755 });
    const bench = await runWorkspaceBindBenchmark({
      runscBinaryPath: cli.runscPath,
      benchRootDir: benchRoot,
      systemdBus: cli.bus,
      slice,
      rootless: cli.bus === "user",
    });
    if (signalExitCode !== null) return signalExitCode;

    // Verify #9767 pre-launch symlink & tmpfs rejection directly.
    let statfsGuardRejectsTmpfs = false;
    try {
      assertBlockBackedFilesystem(workRoot, () => TMPFS_MAGIC);
    } catch {
      statfsGuardRejectsTmpfs = true;
    }
    const symCheckRoot = path.join(workRoot, "s2-4-sym");
    fs.mkdirSync(path.join(symCheckRoot, "t1"), { recursive: true });
    fs.symlinkSync("/", path.join(symCheckRoot, "t1", "ws-bad"));
    const bindIndir = validateTenantWorkspacePath({
      tenantRoot: symCheckRoot,
      tenantId: "t1",
      workspaceId: "ws-bad",
      claimedCanonicalWorkspacePath: path.join(symCheckRoot, "t1", "ws-bad"),
    });

    const audit = runWeb1PostureAudit();
    const s2_4: S2PhaseAMeasurements["s2_4"] = {
      fsName: bench.fsName,
      fsMagicHex: bench.fsMagicHex,
      statfsGuardRejectsTmpfs,
      siblingWorkspaceEnoent: bench.siblingWorkspaceEnoent,
      bindIndirectionRejectedBeforeLaunch: !bindIndir.ok && bindIndir.code === "mount_indirection_symlink",
      fileCount: bench.fileCount,
      iterations: bench.arms.nativeBind.iterations,
      nativeBind: {
        p50Ms: bench.arms.nativeBind.p50Ms,
        p95Ms: bench.arms.nativeBind.p95Ms,
        maxMs: bench.arms.nativeBind.maxMs,
        ratioVsNativeP50: bench.arms.nativeBind.ratioVsNativeP50,
        ratioVsNativeP95: bench.arms.nativeBind.ratioVsNativeP95,
        hostPersistedMarker: bench.arms.nativeBind.hostPersistedMarker,
        inSandboxMountObserved: bench.arms.nativeBind.inSandboxMountObserved,
      },
      directfsTrueOverlayNone: {
        p50Ms: bench.arms.directfsTrueOverlayNone.p50Ms,
        p95Ms: bench.arms.directfsTrueOverlayNone.p95Ms,
        maxMs: bench.arms.directfsTrueOverlayNone.maxMs,
        ratioVsNativeP50: bench.arms.directfsTrueOverlayNone.ratioVsNativeP50,
        ratioVsNativeP95: bench.arms.directfsTrueOverlayNone.ratioVsNativeP95,
        hostPersistedMarker: bench.arms.directfsTrueOverlayNone.hostPersistedMarker,
        inSandboxMountObserved: bench.arms.directfsTrueOverlayNone.inSandboxMountObserved,
      },
      directfsFalseOverlayNone: {
        p50Ms: bench.arms.directfsFalseOverlayNone.p50Ms,
        p95Ms: bench.arms.directfsFalseOverlayNone.p95Ms,
        maxMs: bench.arms.directfsFalseOverlayNone.maxMs,
        ratioVsNativeP50: bench.arms.directfsFalseOverlayNone.ratioVsNativeP50,
        ratioVsNativeP95: bench.arms.directfsFalseOverlayNone.ratioVsNativeP95,
        hostPersistedMarker: bench.arms.directfsFalseOverlayNone.hostPersistedMarker,
        inSandboxMountObserved: bench.arms.directfsFalseOverlayNone.inSandboxMountObserved,
      },
      directfsTrueOverlayRootSelf: {
        p50Ms: bench.arms.directfsTrueOverlayRootSelf.p50Ms,
        p95Ms: bench.arms.directfsTrueOverlayRootSelf.p95Ms,
        maxMs: bench.arms.directfsTrueOverlayRootSelf.maxMs,
        ratioVsNativeP50: bench.arms.directfsTrueOverlayRootSelf.ratioVsNativeP50,
        ratioVsNativeP95: bench.arms.directfsTrueOverlayRootSelf.ratioVsNativeP95,
        hostPersistedMarker: bench.arms.directfsTrueOverlayRootSelf.hostPersistedMarker,
        inSandboxMountObserved: bench.arms.directfsTrueOverlayRootSelf.inSandboxMountObserved,
      },
      directfsTrueOverlayAllMemory: {
        p50Ms: bench.arms.directfsTrueOverlayAllMemory.p50Ms,
        p95Ms: bench.arms.directfsTrueOverlayAllMemory.p95Ms,
        maxMs: bench.arms.directfsTrueOverlayAllMemory.maxMs,
        ratioVsNativeP50: bench.arms.directfsTrueOverlayAllMemory.ratioVsNativeP50,
        ratioVsNativeP95: bench.arms.directfsTrueOverlayAllMemory.ratioVsNativeP95,
        hostPersistedMarker: bench.arms.directfsTrueOverlayAllMemory.hostPersistedMarker,
        inSandboxMountObserved: bench.arms.directfsTrueOverlayAllMemory.inSandboxMountObserved,
      },
    };

    const s2_5: S2PhaseAMeasurements["s2_5"] = {
      dockerTupleCheckPassed: audit.dockerTupleCheckPassed,
      dockerTupleCount: audit.dockerTupleCount,
      dockerTuplePostureHash: audit.dockerTuplePostureHash,
      capAddCountAcrossTuples: audit.capAddCountAcrossTuples,
      bootstrapControlsDelivered:
        audit.bootstrapSeccompDelivered &&
        audit.bootstrapAppArmorDelivered &&
        audit.bootstrapAppArmorParsedFailClosed &&
        audit.bootstrapUsernsSysctlDelivered &&
        audit.bootstrapUsernsServiceEnabled,
      web1Image: audit.web1Image ?? "unknown",
      web2Image: audit.web2Image ?? "unknown",
    };

    // Measure S2-6 genuinely after live benchmarks finish (zero contention with S2-1..S2-4).
    const tVitest0 = performance.now();
    let boundaryGuardPassed = false;
    try {
      await execFileAsync(
        path.join(APP_ROOT, "node_modules", ".bin", "vitest"),
        ["run", "test/s2-runsc-supervisor-spike/"],
        { cwd: APP_ROOT, encoding: "utf8", signal: AbortSignal.timeout(30_000) },
      );
      boundaryGuardPassed = true;
    } catch {
      boundaryGuardPassed = false;
    }
    const offlineSuiteDurationMs = performance.now() - tVitest0;
    if (signalExitCode !== null) return signalExitCode;

    // Fail closed (`9999`) if git inspection fails; check committed diff + working tree against AC-8 allowlist.
    let prodRuntimeFilesEdited = 9999;
    let adr355RemainsProposed = false;
    try {
      const topRes = await execFileAsync("git", ["rev-parse", "--show-toplevel"], {
        cwd: APP_ROOT,
        encoding: "utf8",
        signal: AbortSignal.timeout(5_000),
      });
      const gitTop = topRes.stdout.trim();
      const [diffRes, statusRes] = await Promise.all([
        execFileAsync("git", ["diff", "--name-only", "origin/main...HEAD"], {
          cwd: gitTop,
          encoding: "utf8",
          signal: AbortSignal.timeout(5_000),
        }),
        execFileAsync("git", ["status", "--porcelain"], {
          cwd: gitTop,
          encoding: "utf8",
          signal: AbortSignal.timeout(5_000),
        }),
      ]);
      const allChanged = new Set<string>();
      for (const line of diffRes.stdout.split("\n")) {
        const p = line.trim();
        if (p) allChanged.add(p);
      }
      for (const line of statusRes.stdout.split("\n")) {
        const raw = line.slice(3).trim();
        if (!raw) continue;
        if (raw.includes(" -> ")) {
          for (const part of raw.split(" -> ")) {
            const trimmed = part.trim();
            if (trimmed) allChanged.add(trimmed);
          }
        } else {
          allChanged.add(raw);
        }
      }
      prodRuntimeFilesEdited = [...allChanged].filter((p) => !isAllowedS2PhaseAPath(p)).length;
      const adrPath = path.join(
        gitTop,
        "knowledge-base",
        "engineering",
        "architecture",
        "decisions",
        "ADR-355-tenant-sandboxed-executor-topology.md",
      );
      const adrHead = fs.readFileSync(adrPath, "utf8").slice(0, 600);
      adr355RemainsProposed = /^status:\s*proposed\s*$/m.test(adrHead);
    } catch {
      prodRuntimeFilesEdited = 9999;
      adr355RemainsProposed = false;
    }

    const s2_6: S2PhaseAMeasurements["s2_6"] = {
      prodRuntimeFilesEdited,
      boundaryGuardPassed,
      offlineSuiteDurationMs,
      adr355RemainsProposed,
    };

    const report = evaluateS2Results({
      runId: cli.runId,
      phaseA: { s2_1, s2_2, s2_3, s2_4, s2_5, s2_6 },
      phaseB: null,
    });

    const { canonicalJson, sha256 } = serializeS2ConformanceReport(report);
    if (signalExitCode !== null) return signalExitCode;
    if (cli.outPath) {
      fs.writeFileSync(cli.outPath, canonicalJson, "utf8");
    }
    process.stdout.write(`S2_CONFORMANCE_SHA256=${sha256}\n`);
    process.stdout.write(`${canonicalJson}\n`);

    return report.verdict === "PHASE-A PASS (PENDING PHASE-B CPX32 CONFORMANCE)"
      ? S2_EXIT_CODES.PASS
      : S2_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL;
  } finally {
    process.removeListener("SIGINT", onSignal);
    process.removeListener("SIGTERM", onSignal);
    await fsp.rm(workRoot, { recursive: true, force: true }).catch(() => undefined);
  }
}

void main()
  .then((code) => {
    if (process.exitCode === undefined) {
      process.exitCode = code;
    }
  })
  .catch((err: unknown) => {
    process.stderr.write(`Fatal error: ${err instanceof Error ? err.message : String(err)}\n`);
    if (process.exitCode === undefined) {
      process.exitCode = S2_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL;
    }
  });
