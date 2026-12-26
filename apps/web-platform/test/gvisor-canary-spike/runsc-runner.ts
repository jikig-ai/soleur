/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Rootless `runsc --platform=systrap`
 * Runner & `/proc/<pid>/status` Non-Double-Counted Memory Sampler.
 *
 * Strictly quarantined under `apps/web-platform/test/gvisor-canary-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { buildS1aOciConfig, materializeOciBundle, type BuildS1aOciConfigOptions } from "./oci-bundle";

export interface ProcessMemorySample {
  /**
   * Non-double-counted physical RAM approximation (KiB):
   * `sum(RssAnon) + sum(max RssFile per executable) + max(RssShmem)` across live container PIDs.
   * Under gVisor `systrap`, stub child processes have `PR_SET_DUMPABLE=0` (`smaps_rollup` EACCES)
   * and `mmap` the sentry's single shared guest `memfd` (`RssShmem`); counting `max(RssShmem)` once
   * plus every process's private `RssAnon` and per-executable max `RssFile` prevents N× stub over-counting.
   */
  readonly effectiveMemKiB: number;
  /** Raw summed `VmRSS:` (observational — over-counts shared `memfd` pages across systrap stub processes). */
  readonly totalRssKiB: number;
  /** Raw summed `VmHWM:` (observational). */
  readonly totalHwmKiB: number;
  readonly processCount: number;
}

export interface SandboxExecutionResult {
  readonly exitCode: number;
  readonly signal: NodeJS.Signals | null;
  readonly stdout: string;
  readonly stderr: string;
  readonly durationMs: number;
  readonly peakMemMiB: number;
  readonly steadyMemMiB: number;
  readonly peakRssMiB: number;
  readonly peakHwmMiB: number;
  readonly steadyRssMiB: number;
  readonly sampleCount: number;
  readonly timedOut: boolean;
}

export interface ParsedProcStatusMem {
  readonly name: string;
  readonly rssKiB: number;
  readonly hwmKiB: number;
  readonly rssAnonKiB: number;
  readonly rssFileKiB: number;
  readonly rssShmemKiB: number;
}

/**
 * Parses `Name:`, `VmRSS:`, `VmHWM:`, `RssAnon:`, `RssFile:`, and `RssShmem:` (in KiB)
 * from Linux `/proc/<pid>/status`.
 */
export function parseProcStatusMemoryKiB(statusText: string): ParsedProcStatusMem {
  const num = (re: RegExp, fallback = 0): number => {
    const m = statusText.match(re);
    if (!m) return fallback;
    const v = Number.parseInt(m[1], 10);
    return Number.isFinite(v) ? v : fallback;
  };
  const nameMatch = statusText.match(/^Name:\s+(.+)$/m);
  const rssKiB = num(/^VmRSS:\s+(\d+)\s+kB/m, 0);
  const hwmKiB = num(/^VmHWM:\s+(\d+)\s+kB/m, rssKiB);
  const rssAnonKiB = num(/^RssAnon:\s+(\d+)\s+kB/m, 0);
  const rssFileKiB = num(/^RssFile:\s+(\d+)\s+kB/m, 0);
  const rssShmemKiB = num(/^RssShmem:\s+(\d+)\s+kB/m, 0);
  return {
    name: nameMatch ? nameMatch[1].trim() : "",
    rssKiB,
    hwmKiB,
    rssAnonKiB,
    rssFileKiB,
    rssShmemKiB,
  };
}

/**
 * Pure, order-independent tree memory accumulator exported for unit testing.
 * Takes `max(RssFile)` per executable key (`exeKey` or `Name:`) so PID iteration order
 * can never drop a larger process's file-backed mappings behind a smaller sibling.
 */
export function accumulateTreeMemory(
  pids: readonly number[],
  statusCache: ReadonlyMap<number, string>,
  exeKeyByPid?: ReadonlyMap<number, string>,
): ProcessMemorySample {
  let totalRssKiB = 0;
  let totalHwmKiB = 0;
  let totalAnonKiB = 0;
  let maxShmemKiB = 0;
  let sawDetailedRss = false;
  let liveCount = 0;
  const maxFileByKey = new Map<string, number>();

  for (const pid of pids) {
    const statusText = statusCache.get(pid);
    if (statusText === undefined) continue;
    liveCount += 1;
    const mem = parseProcStatusMemoryKiB(statusText);
    totalRssKiB += mem.rssKiB;
    totalHwmKiB += mem.hwmKiB;
    if (mem.rssAnonKiB > 0 || mem.rssFileKiB > 0 || mem.rssShmemKiB > 0) {
      sawDetailedRss = true;
      totalAnonKiB += mem.rssAnonKiB;
      const fileKey = exeKeyByPid?.get(pid) || mem.name || String(pid);
      const prevFile = maxFileByKey.get(fileKey) ?? 0;
      if (mem.rssFileKiB > prevFile) {
        maxFileByKey.set(fileKey, mem.rssFileKiB);
      }
      if (mem.rssShmemKiB > maxShmemKiB) {
        maxShmemKiB = mem.rssShmemKiB;
      }
    }
  }

  let totalFileKiB = 0;
  for (const v of maxFileByKey.values()) {
    totalFileKiB += v;
  }

  const effectiveMemKiB = sawDetailedRss
    ? totalAnonKiB + totalFileKiB + maxShmemKiB
    : totalRssKiB;

  return {
    effectiveMemKiB,
    totalRssKiB,
    totalHwmKiB,
    processCount: liveCount,
  };
}

function readExeKey(pid: number): string | undefined {
  try {
    return fs.readlinkSync(`/proc/${pid}/exe`);
  } catch {
    return undefined;
  }
}

/**
 * Walks `/proc` to find `rootPid` plus all descendant processes and computes memory usage.
 * Fails open on vanished PIDs (normal race during process exit).
 */
export function sampleProcessTreeMemoryKiB(rootPid: number): ProcessMemorySample {
  const childrenByParent = new Map<number, number[]>();
  let entries: string[];
  try {
    entries = fs.readdirSync("/proc");
  } catch {
    return { effectiveMemKiB: 0, totalRssKiB: 0, totalHwmKiB: 0, processCount: 0 };
  }

  const statusCache = new Map<number, string>();
  for (const entry of entries) {
    if (!/^\d+$/.test(entry)) continue;
    const pid = Number.parseInt(entry, 10);
    let statusText: string;
    try {
      statusText = fs.readFileSync(`/proc/${pid}/status`, "utf8");
    } catch {
      continue;
    }
    statusCache.set(pid, statusText);
    const ppidMatch = statusText.match(/^PPid:\s+(\d+)/m);
    if (ppidMatch) {
      const ppid = Number.parseInt(ppidMatch[1], 10);
      const list = childrenByParent.get(ppid);
      if (list) list.push(pid);
      else childrenByParent.set(ppid, [pid]);
    }
  }

  const visited = new Set<number>();
  const queue: number[] = [rootPid];

  while (queue.length > 0) {
    const pid = queue.shift();
    if (pid === undefined || visited.has(pid)) continue;
    visited.add(pid);

    const kids = childrenByParent.get(pid);
    if (kids) {
      for (const kid of kids) {
        if (!visited.has(kid)) queue.push(kid);
      }
    }
  }

  const exeKeyByPid = new Map<number, string>();
  for (const pid of visited) {
    const key = readExeKey(pid);
    if (key) exeKeyByPid.set(pid, key);
  }

  return accumulateTreeMemory([...visited], statusCache, exeKeyByPid);
}

/**
 * Collects `rootPid`, all descendants, and any detached `runsc-sandbox` / `runsc-gofer` processes
 * matching `containerId` via `/proc/<pid>/cmdline`.
 */
export function sampleRunscContainerMemoryKiB(rootPid: number, containerId: string): ProcessMemorySample {
  const treePids = new Set<number>([rootPid]);
  let entries: string[];
  try {
    entries = fs.readdirSync("/proc");
  } catch {
    return { effectiveMemKiB: 0, totalRssKiB: 0, totalHwmKiB: 0, processCount: 0 };
  }

  const childrenByParent = new Map<number, number[]>();
  const statusCache = new Map<number, string>();

  for (const entry of entries) {
    if (!/^\d+$/.test(entry)) continue;
    const pid = Number.parseInt(entry, 10);
    let statusText: string;
    try {
      statusText = fs.readFileSync(`/proc/${pid}/status`, "utf8");
    } catch {
      continue;
    }
    statusCache.set(pid, statusText);
    const ppidMatch = statusText.match(/^PPid:\s+(\d+)/m);
    if (ppidMatch) {
      const ppid = Number.parseInt(ppidMatch[1], 10);
      const list = childrenByParent.get(ppid);
      if (list) list.push(pid);
      else childrenByParent.set(ppid, [pid]);
    }
    try {
      const cmdline = fs.readFileSync(`/proc/${pid}/cmdline`, "utf8");
      if (cmdline.includes(containerId)) {
        treePids.add(pid);
      }
    } catch {
      /* process vanished */
    }
  }

  const visited = new Set<number>();
  const queue = [...treePids];

  while (queue.length > 0) {
    const pid = queue.shift();
    if (pid === undefined || visited.has(pid)) continue;
    visited.add(pid);

    const kids = childrenByParent.get(pid);
    if (kids) {
      for (const kid of kids) {
        if (!visited.has(kid)) queue.push(kid);
      }
    }
  }

  const exeKeyByPid = new Map<number, string>();
  for (const pid of visited) {
    const key = readExeKey(pid);
    if (key) exeKeyByPid.set(pid, key);
  }

  return accumulateTreeMemory([...visited], statusCache, exeKeyByPid);
}

function summarizeSamples(samples: readonly ProcessMemorySample[]): {
  readonly peakMemMiB: number;
  readonly steadyMemMiB: number;
  readonly peakRssMiB: number;
  readonly peakHwmMiB: number;
  readonly steadyRssMiB: number;
} {
  if (samples.length === 0) {
    return { peakMemMiB: 0, steadyMemMiB: 0, peakRssMiB: 0, peakHwmMiB: 0, steadyRssMiB: 0 };
  }
  let peakMemKiB = 0;
  let peakRssKiB = 0;
  let peakHwmKiB = 0;
  const nonZeroMem: number[] = [];
  const nonZeroRss: number[] = [];
  for (const s of samples) {
    if (s.effectiveMemKiB > peakMemKiB) peakMemKiB = s.effectiveMemKiB;
    if (s.totalRssKiB > peakRssKiB) peakRssKiB = s.totalRssKiB;
    if (s.totalHwmKiB > peakHwmKiB) peakHwmKiB = s.totalHwmKiB;
    if (s.effectiveMemKiB > 0) nonZeroMem.push(s.effectiveMemKiB);
    if (s.totalRssKiB > 0) nonZeroRss.push(s.totalRssKiB);
  }
  nonZeroMem.sort((a, b) => a - b);
  nonZeroRss.sort((a, b) => a - b);
  const medianMemKiB = nonZeroMem.length > 0 ? nonZeroMem[Math.floor(nonZeroMem.length / 2)] : 0;
  const medianRssKiB = nonZeroRss.length > 0 ? nonZeroRss[Math.floor(nonZeroRss.length / 2)] : 0;
  return {
    peakMemMiB: peakMemKiB / 1024,
    steadyMemMiB: medianMemKiB / 1024,
    peakRssMiB: peakRssKiB / 1024,
    peakHwmMiB: peakHwmKiB / 1024,
    steadyRssMiB: medianRssKiB / 1024,
  };
}

export interface BareRunOptions {
  readonly command: string;
  readonly args: readonly string[];
  readonly cwd: string;
  readonly env?: NodeJS.ProcessEnv;
  readonly timeoutMs?: number;
  readonly sampleMemoryIntervalMs?: number;
  readonly onStdoutChunk?: (chunk: Buffer) => void;
}

function killProcessGroupBestEffort(pid: number | undefined): void {
  if (!pid) return;
  try {
    process.kill(-pid, "SIGKILL");
  } catch {
    try {
      process.kill(pid, "SIGKILL");
    } catch {
      /* already exited */
    }
  }
}

export async function runBareProcess(opts: BareRunOptions): Promise<SandboxExecutionResult> {
  const timeoutMs = opts.timeoutMs ?? 60_000;
  const started = performance.now();

  return await new Promise<SandboxExecutionResult>((resolve) => {
    const child = spawn(opts.command, [...opts.args], {
      cwd: opts.cwd,
      env: opts.env ?? process.env,
      detached: true,
      stdio: ["ignore", "pipe", "pipe"],
    });

    const stdoutChunks: Buffer[] = [];
    const stderrChunks: Buffer[] = [];
    const samples: ProcessMemorySample[] = [];
    let timedOut = false;
    let settled = false;

    child.stdout?.on("data", (c: Buffer) => {
      if (opts.onStdoutChunk) opts.onStdoutChunk(c);
      else stdoutChunks.push(c);
    });
    child.stderr?.on("data", (c: Buffer) => stderrChunks.push(c));

    let sampleTimer: NodeJS.Timeout | undefined;
    if (opts.sampleMemoryIntervalMs && opts.sampleMemoryIntervalMs > 0 && child.pid) {
      const pid = child.pid;
      sampleTimer = setInterval(() => {
        samples.push(sampleProcessTreeMemoryKiB(pid));
      }, opts.sampleMemoryIntervalMs);
      sampleTimer.unref();
    }

    const finish = (exitCode: number, signal: NodeJS.Signals | null): void => {
      if (settled) return;
      settled = true;
      clearTimeout(killTimer);
      if (sampleTimer) clearInterval(sampleTimer);
      const durationMs = performance.now() - started;
      const mem = summarizeSamples(samples);
      resolve({
        exitCode,
        signal,
        stdout: Buffer.concat(stdoutChunks).toString("utf8"),
        stderr: Buffer.concat(stderrChunks).toString("utf8"),
        durationMs,
        peakMemMiB: mem.peakMemMiB,
        steadyMemMiB: mem.steadyMemMiB,
        peakRssMiB: mem.peakRssMiB,
        peakHwmMiB: mem.peakHwmMiB,
        steadyRssMiB: mem.steadyRssMiB,
        sampleCount: samples.length,
        timedOut,
      });
    };

    const killTimer = setTimeout(() => {
      timedOut = true;
      killProcessGroupBestEffort(child.pid);
    }, timeoutMs);
    killTimer.unref();

    child.on("error", (err) => {
      stderrChunks.push(Buffer.from(String(err)));
      finish(127, null);
    });

    child.on("close", (code, signal) => {
      finish(code ?? (signal ? 128 : 1), signal);
    });
  });
}

export interface RunscRunOptions extends BuildS1aOciConfigOptions {
  readonly runscBinaryPath: string;
  readonly scratchParentDir: string;
  readonly directfs: boolean;
  readonly timeoutMs?: number;
  readonly sampleMemoryIntervalMs?: number;
  readonly onStdoutChunk?: (chunk: Buffer) => void;
}

export function bestEffortDeleteRunscContainer(
  runscBinaryPath: string,
  stateRootDir: string,
  containerId: string,
): void {
  const baseFlags = [
    `--root=${stateRootDir}`,
    "--platform=systrap",
    "--rootless",
    "--ignore-cgroups",
  ];
  try {
    execFileSync(runscBinaryPath, [...baseFlags, "kill", containerId, "SIGKILL"], {
      stdio: "ignore",
      timeout: 3_000,
    });
  } catch {
    /* container already exited */
  }
  try {
    execFileSync(runscBinaryPath, [...baseFlags, "delete", "--force", containerId], {
      stdio: "ignore",
      timeout: 3_000,
    });
  } catch {
    /* container already deleted */
  }
}

/**
 * Executes a single isolated container under `runsc --platform=systrap --rootless --ignore-cgroups`
 * using a freshly generated hardened OCI bundle and cleans up state unconditionally in `finally`.
 */
export async function runInRunscSandbox(opts: RunscRunOptions): Promise<SandboxExecutionResult> {
  const containerId = `s1a-${randomBytes(6).toString("hex")}`;
  const runDir = fs.mkdtempSync(path.join(opts.scratchParentDir, `${containerId}-`));
  const bundleDir = path.join(runDir, "bundle");
  const stateRootDir = path.join(runDir, "state");
  fs.mkdirSync(bundleDir, { recursive: true });
  fs.mkdirSync(stateRootDir, { recursive: true });

  const timeoutMs = opts.timeoutMs ?? 90_000;
  let child: ChildProcess | undefined;

  try {
    const ociConfig = buildS1aOciConfig(opts);
    materializeOciBundle(bundleDir, ociConfig);

    const runscArgs = [
      `--root=${stateRootDir}`,
      "--platform=systrap",
      "--rootless",
      "--ignore-cgroups",
      `--directfs=${opts.directfs ? "true" : "false"}`,
      `--network=${opts.networkMode ?? "none"}`,
      "run",
      `--bundle=${bundleDir}`,
      containerId,
    ];

    const started = performance.now();

    return await new Promise<SandboxExecutionResult>((resolve) => {
      child = spawn(opts.runscBinaryPath, runscArgs, {
        cwd: bundleDir,
        stdio: ["ignore", "pipe", "pipe"],
      });

      const stdoutChunks: Buffer[] = [];
      const stderrChunks: Buffer[] = [];
      const samples: ProcessMemorySample[] = [];
      let timedOut = false;
      let settled = false;

      child.stdout?.on("data", (c: Buffer) => {
        if (opts.onStdoutChunk) opts.onStdoutChunk(c);
        else stdoutChunks.push(c);
      });
      child.stderr?.on("data", (c: Buffer) => stderrChunks.push(c));

      let sampleTimer: NodeJS.Timeout | undefined;
      if (opts.sampleMemoryIntervalMs && opts.sampleMemoryIntervalMs > 0 && child.pid) {
        const pid = child.pid;
        sampleTimer = setInterval(() => {
          samples.push(sampleRunscContainerMemoryKiB(pid, containerId));
        }, opts.sampleMemoryIntervalMs);
        sampleTimer.unref();
      }

      const finish = (exitCode: number, signal: NodeJS.Signals | null): void => {
        if (settled) return;
        settled = true;
        clearTimeout(killTimer);
        if (sampleTimer) clearInterval(sampleTimer);
        const durationMs = performance.now() - started;
        const mem = summarizeSamples(samples);
        resolve({
          exitCode,
          signal,
          stdout: Buffer.concat(stdoutChunks).toString("utf8"),
          stderr: Buffer.concat(stderrChunks).toString("utf8"),
          durationMs,
          peakMemMiB: mem.peakMemMiB,
          steadyMemMiB: mem.steadyMemMiB,
          peakRssMiB: mem.peakRssMiB,
          peakHwmMiB: mem.peakHwmMiB,
          steadyRssMiB: mem.steadyRssMiB,
          sampleCount: samples.length,
          timedOut,
        });
      };

      const killTimer = setTimeout(() => {
        timedOut = true;
        bestEffortDeleteRunscContainer(opts.runscBinaryPath, stateRootDir, containerId);
        child?.kill("SIGKILL");
      }, timeoutMs);
      killTimer.unref();

      child.on("error", (err) => {
        stderrChunks.push(Buffer.from(String(err)));
        finish(127, null);
      });

      child.on("close", (code, signal) => {
        finish(code ?? (signal ? 128 : 1), signal);
      });
    });
  } finally {
    bestEffortDeleteRunscContainer(opts.runscBinaryPath, stateRootDir, containerId);
    try {
      fs.rmSync(runDir, { recursive: true, force: true });
    } catch {
      /* best-effort cleanup */
    }
  }
}
