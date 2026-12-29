/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Single-Tenant Workspace Bind
 * Isolation Verifier & Block-Backed `ext4` `git clone` Benchmark (`S2-4`).
 *
 * Benchmarks 4 block-backed `ext4` arms (native host bind, `runsc --directfs=true --overlay2=none`,
 * `runsc --directfs=false --overlay2=none`, `runsc --directfs=true --overlay2=root:self`) plus
 * informational `--overlay2=all:memory` (under the 1024M scope) verifying in-sandbox presence
 * and host-side non-persistence. Pure in-sandbox `timed-exec.cjs` measures git execution without
 * container boot jitter; scrubs all `GIT_*` env vars (`GIT_CONFIG_GLOBAL=/dev/null`,
 * `GIT_CONFIG_NOSYSTEM=1`, `GIT_TERMINAL_PROMPT=0`, `-c safe.directory=*`).
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFile as execFileCb } from "node:child_process";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { promisify } from "node:util";
import { z } from "zod/v4";
import {
  assertBlockBackedFilesystem,
  buildS2OciConfig,
  buildS2RunscArgs,
  collectNodeExtraRoBinds,
  computePercentile,
  materializeS2OciBundle,
  type RunscOverlay2Mode,
  type StatfsTypeReader,
} from "./runsc-pin";
import {
  buildTransientScopeArgs,
  stopAndCleanupScope,
  type SandboxCgroupCaps,
  type SystemdBusMode,
} from "./systemd-scope";

const execFileAsync = promisify(execFileCb);

export const S2_BENCH_FILE_COUNT = 1_050;
/** CTO Ruling Fork C (Option C1, 2026-12-29): raised from 5 to 7 (>= minIterations: 5). */
export const S2_BENCH_ITERATIONS = 7;

const TIMED_CLONE_OUT_SCHEMA = z.object({
  elapsedMs: z.number().finite().nonnegative(),
  mountsHasWorkspace: z.boolean(),
  markerWritten: z.boolean().optional(),
});

const SIBLING_PROBE_OUT_SCHEMA = z.object({
  absEnoent: z.boolean(),
  relEnoent: z.boolean(),
});

export interface BenchArmResult {
  readonly arm:
    | "native-bind"
    | "runsc-directfs-true-overlay-none"
    | "runsc-directfs-false-overlay-none"
    | "runsc-directfs-true-overlay-root-self"
    | "runsc-directfs-true-overlay-all-memory";
  readonly iterations: number;
  readonly samplesMs: readonly number[];
  readonly p50Ms: number;
  readonly p95Ms: number;
  readonly maxMs: number;
  readonly ratioVsNativeP50: number;
  readonly ratioVsNativeP95: number;
  readonly hostPersistedMarker: boolean;
  readonly inSandboxMountObserved: boolean;
}

export interface WorkspaceBindBenchSummary {
  readonly fsMagicHex: string;
  readonly fsName: string;
  readonly fileCount: number;
  readonly siblingWorkspaceEnoent: boolean;
  readonly arms: {
    readonly nativeBind: BenchArmResult;
    readonly directfsTrueOverlayNone: BenchArmResult;
    readonly directfsFalseOverlayNone: BenchArmResult;
    readonly directfsTrueOverlayRootSelf: BenchArmResult;
    readonly directfsTrueOverlayAllMemory: BenchArmResult;
  };
}

/**
 * Builds a hermetic fixture git environment (`GIT_*` prefix sweep + `SSH_ASKPASS` scrub,
 * enforceable `GIT_CEILING_DIRECTORIES`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`,
 * `GIT_ATTR_NOSYSTEM=1`, isolated `XDG_CONFIG_HOME`, `GIT_TERMINAL_PROMPT=0`, and synthesized
 * author/committer identity) without escaping the S2 quarantine boundary.
 */
function gitFixtureEnv(fixtureDir: string, extra?: Record<string, string>): NodeJS.ProcessEnv {
  const abs = path.resolve(fixtureDir);
  const physical = fs.existsSync(abs) ? fs.realpathSync(abs) : abs;
  const ceiling = path.dirname(physical);
  if (!ceiling.startsWith("/") || ceiling === "/" || ceiling.includes(":")) {
    throw new Error(`gitFixtureEnv: unenforceable ceiling for ${fixtureDir}`);
  }
  const clean: NodeJS.ProcessEnv = {
    NODE_ENV: process.env.NODE_ENV ?? "test",
  };
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined) continue;
    if (k.startsWith("GIT_") || k === "SSH_ASKPASS") continue;
    clean[k] = v;
  }
  clean.GIT_CEILING_DIRECTORIES = ceiling;
  clean.GIT_CONFIG_GLOBAL = "/dev/null";
  clean.GIT_CONFIG_NOSYSTEM = "1";
  clean.GIT_ATTR_NOSYSTEM = "1";
  clean.XDG_CONFIG_HOME = path.join(physical, ".soleur-fixture-xdg");
  clean.GIT_TERMINAL_PROMPT = "0";
  clean.GIT_AUTHOR_NAME = "S2 Bench";
  clean.GIT_AUTHOR_EMAIL = "s2-bench@example.invalid";
  clean.GIT_COMMITTER_NAME = "S2 Bench";
  clean.GIT_COMMITTER_EMAIL = "s2-bench@example.invalid";
  if (extra) {
    for (const [k, v] of Object.entries(extra)) {
      clean[k] = v;
    }
  }
  return clean;
}

export function buildTimedExecScript(): string {
  return `"use strict";
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const { performance } = require("node:perf_hooks");

const mode = process.argv[2];
if (mode === "clone") {
  const bareRepo = process.argv[3];
  const destDir = process.argv[4];
  const markerPath = process.argv[5];
  const env = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (!k.startsWith("GIT_")) env[k] = v;
  }
  env.GIT_CONFIG_GLOBAL = "/dev/null";
  env.GIT_CONFIG_NOSYSTEM = "1";
  env.GIT_TERMINAL_PROMPT = "0";

  const t0 = performance.now();
  execFileSync("git", ["-c", "safe.directory=*", "clone", "--quiet", "--no-hardlinks", bareRepo, destDir], {
    env,
    stdio: ["ignore", "pipe", "pipe"],
  });
  const elapsedMs = performance.now() - t0;

  let mountsHasWorkspace = false;
  try {
    const mounts = fs.readFileSync("/proc/mounts", "utf8");
    mountsHasWorkspace = mounts.includes(" /workspace ");
  } catch {}

  let markerWritten = false;
  if (markerPath) {
    fs.writeFileSync(markerPath, "s2-persist-check-" + Date.now() + "\\n", "utf8");
    markerWritten = fs.existsSync(markerPath);
  }
  process.stdout.write(JSON.stringify({ elapsedMs, mountsHasWorkspace, markerWritten }) + "\\n");
} else if (mode === "sibling-probe") {
  const siblingAbsPath = process.argv[3];
  const siblingName = path.basename(siblingAbsPath);
  const checkEnoent = (p) => {
    try {
      fs.readdirSync(p);
      return false;
    } catch (err) {
      return Boolean(err && err.code === "ENOENT");
    }
  };
  const absEnoent = checkEnoent(siblingAbsPath);
  const relEnoent = checkEnoent(path.join("/workspace", "..", siblingName));
  process.stdout.write(JSON.stringify({ absEnoent, relEnoent }) + "\\n");
} else {
  process.exit(2);
}
`;
}

/**
 * Generates a synthetic bare git repository with `fileCount` nested files on real block storage.
 */
export async function createSyntheticBareRepoFixture(opts: {
  readonly fixtureDir: string;
  readonly fileCount?: number;
  readonly statfsTypeReader?: StatfsTypeReader;
}): Promise<{ readonly bareRepoPath: string; readonly fileCount: number }> {
  assertBlockBackedFilesystem(opts.fixtureDir, opts.statfsTypeReader);
  const fileCount = opts.fileCount ?? S2_BENCH_FILE_COUNT;
  const srcDir = path.join(opts.fixtureDir, "src-repo");
  const bareRepoPath = path.join(opts.fixtureDir, "fixture.git");
  fs.mkdirSync(srcDir, { recursive: true, mode: 0o755 });

  const env = gitFixtureEnv(opts.fixtureDir);

  for (let i = 0; i < fileCount; i += 1) {
    const pkg = `pkg-${String(i % 25).padStart(2, "0")}`;
    const sub = `mod-${String(Math.floor(i / 25) % 10).padStart(2, "0")}`;
    const dir = path.join(srcDir, pkg, sub);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(
      path.join(dir, `file-${i}.ts`),
      `export const item_${i} = ${i};\nexport function fn_${i}(x: number): number { return x + ${i}; }\n`,
      "utf8",
    );
  }

  await execFileAsync("git", ["init", "-q", "-b", "main", srcDir], { env });
  await execFileAsync("git", ["-C", srcDir, "add", "."], { env });
  await execFileAsync("git", ["-C", srcDir, "commit", "-q", "-m", "init synthetic fixture"], { env });
  await execFileAsync("git", ["clone", "--quiet", "--bare", srcDir, bareRepoPath], { env });
  await fsp.rm(srcDir, { recursive: true, force: true });
  return { bareRepoPath, fileCount };
}

export async function runWorkspaceBindBenchmark(opts: {
  readonly runscBinaryPath: string;
  readonly benchRootDir: string;
  readonly systemdBus: SystemdBusMode;
  readonly slice: string;
  readonly rootless?: boolean;
  readonly iterations?: number;
  readonly fileCount?: number;
  readonly scopeCaps?: Partial<SandboxCgroupCaps>;
}): Promise<WorkspaceBindBenchSummary> {
  const fsInfo = assertBlockBackedFilesystem(opts.benchRootDir);
  const iterations = opts.iterations ?? S2_BENCH_ITERATIONS;
  const fixtureDir = path.join(opts.benchRootDir, "fixture");
  const workDir = path.join(opts.benchRootDir, "workspaces");
  const siblingDir = path.join(opts.benchRootDir, "sibling-tenant-secret");
  const runscRoot = path.join(opts.benchRootDir, "runsc-root");
  const scriptsDir = path.join(opts.benchRootDir, "scripts");

  fs.mkdirSync(fixtureDir, { recursive: true, mode: 0o755 });
  fs.mkdirSync(workDir, { recursive: true, mode: 0o755 });
  fs.mkdirSync(siblingDir, { recursive: true, mode: 0o700 });
  fs.writeFileSync(path.join(siblingDir, "tenant-b.txt"), "synthetic-sibling-data\n", "utf8");
  fs.mkdirSync(runscRoot, { recursive: true, mode: 0o700 });
  fs.mkdirSync(scriptsDir, { recursive: true, mode: 0o755 });

  const timedScriptHost = path.join(scriptsDir, "timed-exec.cjs");
  fs.writeFileSync(timedScriptHost, buildTimedExecScript(), { mode: 0o755 });

  const { bareRepoPath, fileCount } = await createSyntheticBareRepoFixture({
    fixtureDir,
    fileCount: opts.fileCount ?? S2_BENCH_FILE_COUNT,
  });

  const extraRoBinds = collectNodeExtraRoBinds();
  const nodeExec = fs.realpathSync(process.execPath);

  const runInRunsc = async (cfg: {
    readonly tag: string;
    readonly directfs: boolean;
    readonly overlay2: RunscOverlay2Mode;
    readonly workspaceHostDir: string;
    readonly args: readonly string[];
    readonly scoped?: boolean;
  }): Promise<string> => {
    const bundleDir = path.join(opts.benchRootDir, `bundle-${cfg.tag}-${Date.now()}`);
    const containerId = `s2-bench-${cfg.tag}-${process.pid}-${Math.random().toString(36).slice(2, 7)}`;
    const scopeUnit = `${containerId}.scope`;
    fs.mkdirSync(bundleDir, { recursive: true, mode: 0o700 });

    try {
      const oci = buildS2OciConfig({
        args: cfg.args,
        workspaceHostDir: cfg.workspaceHostDir,
        cwd: "/workspace",
        extraReadOnlyBinds: extraRoBinds,
        extraReadOnlyMappedBinds: [
          { source: bareRepoPath, destination: "/fixture.git" },
          { source: scriptsDir, destination: "/s2-scripts" },
        ],
      });
      materializeS2OciBundle(bundleDir, oci);

      const runscArgs = buildS2RunscArgs({
        rootDir: runscRoot,
        subcommand: "run",
        subcommandArgs: ["--bundle", bundleDir, containerId],
        rootless: opts.rootless ?? true,
        directfs: cfg.directfs,
        overlay2: cfg.overlay2,
        hostUds: "open",
      });

      if (cfg.scoped) {
        const scopeArgs = buildTransientScopeArgs({
          bus: opts.systemdBus,
          unitName: scopeUnit,
          slice: opts.slice,
          caps: opts.scopeCaps,
          command: [opts.runscBinaryPath, ...runscArgs],
        });
        const res = await execFileAsync("systemd-run", scopeArgs, {
          encoding: "utf8",
          signal: AbortSignal.timeout(120_000),
        });
        return res.stdout;
      }

      const res = await execFileAsync(opts.runscBinaryPath, runscArgs, {
        encoding: "utf8",
        signal: AbortSignal.timeout(120_000),
      });
      return res.stdout;
    } finally {
      try {
        await execFileAsync(
          opts.runscBinaryPath,
          buildS2RunscArgs({
            rootDir: runscRoot,
            subcommand: "delete",
            subcommandArgs: ["--force", containerId],
            rootless: opts.rootless ?? true,
          }),
          { encoding: "utf8", signal: AbortSignal.timeout(5_000) },
        );
      } catch {
        // already removed
      }
      if (cfg.scoped) {
        await stopAndCleanupScope(opts.systemdBus, scopeUnit);
      }
      await fsp.rm(bundleDir, { recursive: true, force: true }).catch(() => undefined);
    }
  };

  // 1. Sibling tenant workspace ENOENT probe inside sandbox (checks both host abs path & /workspace/.. escape).
  const probeWs = path.join(workDir, "probe-ws");
  fs.mkdirSync(probeWs, { recursive: true });
  const probeOut = await runInRunsc({
    tag: "sibling",
    directfs: true,
    overlay2: "root:self",
    workspaceHostDir: probeWs,
    scoped: true,
    args: [nodeExec, "/s2-scripts/timed-exec.cjs", "sibling-probe", siblingDir],
  });
  const probeRawLine = probeOut.trim().split("\n").pop() ?? "{}";
  const probeParsed = SIBLING_PROBE_OUT_SCHEMA.parse(JSON.parse(probeRawLine));
  const siblingWorkspaceEnoent = probeParsed.absEnoent && probeParsed.relEnoent;

  // 2. Interleaved primary arms (native-bind, directfs=true/overlay=none, directfs=true/overlay=root:self)
  // across 1 untimed warmup + N timed iterations to eliminate host-load drift between arms.
  const nativeSamples: number[] = [];
  let nativeAllPersisted = true;
  const dfTrueNoneSamples: number[] = [];
  let dfTrueNoneAllPersisted = true;
  let dfTrueNoneAllMounts = true;
  const dfTrueRootSamples: number[] = [];
  let dfTrueRootAllPersisted = true;
  let dfTrueRootAllMounts = true;

  const runOneRunscIter = async (cfg: {
    readonly tag: string;
    readonly iter: number;
    readonly directfs: boolean;
    readonly overlay2: RunscOverlay2Mode;
    readonly scoped?: boolean;
  }): Promise<{
    readonly elapsedMs: number;
    readonly mountsHasWorkspace: boolean;
    readonly hostPersisted: boolean;
  }> => {
    const iterDir = path.join(workDir, `${cfg.tag}-${cfg.iter}`);
    fs.mkdirSync(iterDir, { recursive: true });
    const markerName = "/workspace/persist.marker";
    const out = await runInRunsc({
      tag: `${cfg.tag}-${cfg.iter}`,
      directfs: cfg.directfs,
      overlay2: cfg.overlay2,
      workspaceHostDir: iterDir,
      scoped: cfg.scoped ?? true,
      args: [
        nodeExec,
        "/s2-scripts/timed-exec.cjs",
        "clone",
        "/fixture.git",
        "/workspace/clone",
        markerName,
      ],
    });
    const rawLine = out.trim().split("\n").pop() ?? "{}";
    const parsed = TIMED_CLONE_OUT_SCHEMA.parse(JSON.parse(rawLine));
    const hostPersisted = fs.existsSync(path.join(iterDir, "persist.marker"));
    await fsp.rm(iterDir, { recursive: true, force: true });
    return {
      elapsedMs: parsed.elapsedMs,
      mountsHasWorkspace: parsed.mountsHasWorkspace,
      hostPersisted,
    };
  };

  for (let i = -1; i < iterations; i += 1) {
    const iterDir = path.join(workDir, `native-${i}`);
    fs.mkdirSync(iterDir, { recursive: true });
    const dest = path.join(iterDir, "clone");
    const marker = path.join(iterDir, "persist.marker");
    const out = await execFileAsync(
      nodeExec,
      [timedScriptHost, "clone", bareRepoPath, dest, marker],
      { encoding: "utf8", env: gitFixtureEnv(iterDir), signal: AbortSignal.timeout(60_000) },
    );
    const parsed = TIMED_CLONE_OUT_SCHEMA.parse(JSON.parse(out.stdout.trim().split("\n").pop() ?? "{}"));
    if (i >= 0) {
      nativeSamples.push(parsed.elapsedMs);
      nativeAllPersisted = nativeAllPersisted && fs.existsSync(marker);
    }
    await fsp.rm(iterDir, { recursive: true, force: true });

    const rNone = await runOneRunscIter({
      tag: "df-true-ov-none",
      iter: i,
      directfs: true,
      overlay2: "none",
      scoped: true,
    });
    if (i >= 0) {
      dfTrueNoneSamples.push(rNone.elapsedMs);
      dfTrueNoneAllMounts = dfTrueNoneAllMounts && rNone.mountsHasWorkspace;
      dfTrueNoneAllPersisted = dfTrueNoneAllPersisted && rNone.hostPersisted;
    }

    const rRoot = await runOneRunscIter({
      tag: "df-true-ov-root",
      iter: i,
      directfs: true,
      overlay2: "root:self",
      scoped: true,
    });
    if (i >= 0) {
      dfTrueRootSamples.push(rRoot.elapsedMs);
      dfTrueRootAllMounts = dfTrueRootAllMounts && rRoot.mountsHasWorkspace;
      dfTrueRootAllPersisted = dfTrueRootAllPersisted && rRoot.hostPersisted;
    }
  }

  const nativeP50 = computePercentile(nativeSamples, 50);
  const nativeP95 = computePercentile(nativeSamples, 95);
  const nativeBind: BenchArmResult = {
    arm: "native-bind",
    iterations,
    samplesMs: nativeSamples,
    p50Ms: nativeP50,
    p95Ms: nativeP95,
    maxMs: Math.max(...nativeSamples),
    ratioVsNativeP50: 1.0,
    ratioVsNativeP95: 1.0,
    hostPersistedMarker: nativeAllPersisted,
    inSandboxMountObserved: true,
  };

  const dfTrueNoneP50 = computePercentile(dfTrueNoneSamples, 50);
  const dfTrueNoneP95 = computePercentile(dfTrueNoneSamples, 95);
  const directfsTrueOverlayNone: BenchArmResult = {
    arm: "runsc-directfs-true-overlay-none",
    iterations,
    samplesMs: dfTrueNoneSamples,
    p50Ms: dfTrueNoneP50,
    p95Ms: dfTrueNoneP95,
    maxMs: Math.max(...dfTrueNoneSamples),
    ratioVsNativeP50: nativeP50 > 0 ? dfTrueNoneP50 / nativeP50 : Number.POSITIVE_INFINITY,
    ratioVsNativeP95: nativeP95 > 0 ? dfTrueNoneP95 / nativeP95 : Number.POSITIVE_INFINITY,
    hostPersistedMarker: dfTrueNoneAllPersisted,
    inSandboxMountObserved: dfTrueNoneAllMounts,
  };

  const dfTrueRootP50 = computePercentile(dfTrueRootSamples, 50);
  const dfTrueRootP95 = computePercentile(dfTrueRootSamples, 95);
  const directfsTrueOverlayRootSelf: BenchArmResult = {
    arm: "runsc-directfs-true-overlay-root-self",
    iterations,
    samplesMs: dfTrueRootSamples,
    p50Ms: dfTrueRootP50,
    p95Ms: dfTrueRootP95,
    maxMs: Math.max(...dfTrueRootSamples),
    ratioVsNativeP50: nativeP50 > 0 ? dfTrueRootP50 / nativeP50 : Number.POSITIVE_INFINITY,
    ratioVsNativeP95: nativeP95 > 0 ? dfTrueRootP95 / nativeP95 : Number.POSITIVE_INFINITY,
    hostPersistedMarker: dfTrueRootAllPersisted,
    inSandboxMountObserved: dfTrueRootAllMounts,
  };

  // Helper for comparison & informational arms (gofer + overlay2=all:memory).
  const runArm = async (armCfg: {
    readonly arm: BenchArmResult["arm"];
    readonly tag: string;
    readonly directfs: boolean;
    readonly overlay2: RunscOverlay2Mode;
    readonly scoped?: boolean;
  }): Promise<BenchArmResult> => {
    const samples: number[] = [];
    let anyPersisted = false;
    let allPersisted = true;
    let allMounts = true;

    for (let i = -1; i < iterations; i += 1) {
      const r = await runOneRunscIter({
        tag: armCfg.tag,
        iter: i,
        directfs: armCfg.directfs,
        overlay2: armCfg.overlay2,
        scoped: armCfg.scoped ?? true,
      });
      if (i >= 0) {
        samples.push(r.elapsedMs);
        allMounts = allMounts && r.mountsHasWorkspace;
        anyPersisted = anyPersisted || r.hostPersisted;
        allPersisted = allPersisted && r.hostPersisted;
      }
    }

    const p50 = computePercentile(samples, 50);
    const p95 = computePercentile(samples, 95);
    return {
      arm: armCfg.arm,
      iterations,
      samplesMs: samples,
      p50Ms: p50,
      p95Ms: p95,
      maxMs: Math.max(...samples),
      ratioVsNativeP50: nativeP50 > 0 ? p50 / nativeP50 : Number.POSITIVE_INFINITY,
      ratioVsNativeP95: nativeP95 > 0 ? p95 / nativeP95 : Number.POSITIVE_INFINITY,
      hostPersistedMarker: armCfg.overlay2 === "all:memory" ? anyPersisted : allPersisted,
      inSandboxMountObserved: allMounts,
    };
  };

  const directfsFalseOverlayNone = await runArm({
    arm: "runsc-directfs-false-overlay-none",
    tag: "df-false-ov-none",
    directfs: false,
    overlay2: "none",
    scoped: true,
  });
  const directfsTrueOverlayAllMemory = await runArm({
    arm: "runsc-directfs-true-overlay-all-memory",
    tag: "df-true-ov-mem",
    directfs: true,
    overlay2: "all:memory",
    scoped: true,
  });

  return {
    fsMagicHex: `0x${fsInfo.fsMagic.toString(16)}`,
    fsName: fsInfo.fsName,
    fileCount,
    siblingWorkspaceEnoent,
    arms: {
      nativeBind,
      directfsTrueOverlayNone,
      directfsFalseOverlayNone,
      directfsTrueOverlayRootSelf,
      directfsTrueOverlayAllMemory,
    },
  };
}
