/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — `ADR-161` Systemd Transient
 * Cgroup v2 Scope Manager & Non-Double-Counted `systrap` RAM Accounting.
 *
 * Strictly async (`execFile` with `AbortSignal.timeout(5_000)` and `fs.promises.readFile`)
 * so event loops hosting UDS servers never stall. Always passes `--runtime` to
 * `systemctl set-property` (never mutating `~/.config/systemd/user.control/`), never passes
 * `--collect` prior to post-exit readback, and reads hierarchical parent-slice `memory.events`
 * to eliminate transient `.scope` cgroup `rmdir` `ENOENT` races.
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFile as execFileCb } from "node:child_process";
import fs from "node:fs";
import fsp from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";

const execFileAsync = promisify(execFileCb);

export type SystemdBusMode = "user" | "system";

export const DEFAULT_LOCAL_SLICE = "soleur-s2-sandboxes.slice";
export const DEFAULT_SYSTEM_SLICE = "soleur-sandboxes.slice";
export const DEFAULT_SYSTEMCTL_TIMEOUT_MS = 5_000;

export interface SandboxCgroupCaps {
  /** `null` omits `MemoryHigh` (`infinity` / cgroup v2 `memory.high=max`) per CTO Ruling T5. */
  readonly memoryHighBytes: number | null;
  readonly memoryMaxBytes: number;
  readonly memorySwapMaxBytes: number;
  readonly tasksMax: number;
  readonly oomPolicy: "stop";
  readonly cpuWeight: number;
}

export interface SliceCgroupCaps {
  /** `null` omits `MemoryHigh` (`infinity` / cgroup v2 `memory.high=max`) per CTO Ruling T5 (amended A1). */
  readonly memoryHighBytes: number | null;
  readonly memoryMaxBytes: number;
  readonly memorySwapMaxBytes: number;
  readonly tasksMax: number;
}

/**
 * CTO Rulings T2 & T5 (amended Option A1, 2026-12-29): Stage-1 co-located 4-vCPU / 8-GiB `cpx32`
 * cgroup defaults. Both per-sandbox scopes AND `soleur-sandboxes.slice` omit `MemoryHigh`
 * (`null` -> `infinity` / `memory.high=max`) so un-reclaimable gVisor sentry allocations under
 * `MemorySwapMax=0` fail fast via `OOMPolicy=stop` rather than livelocking in
 * `mem_cgroup_handle_over_high()`, paired with `S2SupervisorDaemon`'s fail-closed
 * `maxActiveSessions=4` admission cap leaving 1,024 MiB headroom under `MemoryMax=5120M`.
 */
export const S2_STAGE1_SANDBOX_CGROUP_DEFAULTS: SandboxCgroupCaps = {
  memoryHighBytes: null,
  memoryMaxBytes: 1024 * 1024 * 1024,
  memorySwapMaxBytes: 0,
  tasksMax: 256,
  oomPolicy: "stop",
  cpuWeight: 100,
};

export const S2_STAGE1_SLICE_CGROUP_DEFAULTS: SliceCgroupCaps = {
  memoryHighBytes: null,
  memoryMaxBytes: 5120 * 1024 * 1024,
  memorySwapMaxBytes: 0,
  tasksMax: 1024,
};

export const S2_FAST_OOM_PROBE_CAPS: SandboxCgroupCaps = {
  memoryHighBytes: null,
  memoryMaxBytes: 256 * 1024 * 1024,
  memorySwapMaxBytes: 0,
  tasksMax: 256,
  oomPolicy: "stop",
  cpuWeight: 100,
};

export function computeStage2SliceCaps(hostRamBytes: number): SliceCgroupCaps {
  const hostReserve = 2 * 1024 * 1024 * 1024;
  const usable = Math.max(hostRamBytes - hostReserve, 2 * 1024 * 1024 * 1024);
  const memoryMaxBytes = Math.floor((usable * 85) / 100);
  const tasksMax = Math.max(1024, Math.floor(usable / (512 * 1024 * 1024)) * 256);
  return {
    memoryHighBytes: null,
    memoryMaxBytes,
    memorySwapMaxBytes: 0,
    tasksMax,
  };
}

export function buildSystemctlBaseArgs(bus: SystemdBusMode): string[] {
  return bus === "user" ? ["--user"] : [];
}

/**
 * Builds `systemctl set-property` args for a slice. ALWAYS passes `--runtime` so
 * `~/.config/systemd/user.control/` (and `/etc/systemd/system.control/`) is never mutated.
 */
export function buildSliceSetPropertyArgs(opts: {
  readonly bus: SystemdBusMode;
  readonly slice: string;
  readonly caps?: Partial<SliceCgroupCaps>;
}): string[] {
  const caps: SliceCgroupCaps = {
    ...S2_STAGE1_SLICE_CGROUP_DEFAULTS,
    ...(opts.caps ?? {}),
  };
  const args: string[] = [
    ...buildSystemctlBaseArgs(opts.bus),
    "set-property",
    "--runtime",
    opts.slice,
    "MemoryAccounting=yes",
    "TasksAccounting=yes",
    `MemoryHigh=${caps.memoryHighBytes != null ? String(caps.memoryHighBytes) : "infinity"}`,
    `MemoryMax=${caps.memoryMaxBytes}`,
    `MemorySwapMax=${caps.memorySwapMaxBytes}`,
    `TasksMax=${caps.tasksMax}`,
  ];
  return args;
}

/**
 * Builds `systemd-run --scope` args launching the command inside an `ADR-161` transient
 * scope from PID 0 (closing cgroup v2 charge-migration blind spots). Deliberately omits
 * `--collect` so post-exit `Result=oom-kill` and `MemoryPeak` remain readable before `reset-failed`.
 */
export function buildTransientScopeArgs(opts: {
  readonly bus: SystemdBusMode;
  readonly unitName: string;
  readonly slice: string;
  readonly caps?: Partial<SandboxCgroupCaps>;
  readonly bindsToService?: string;
  readonly command: readonly string[];
}): string[] {
  const caps: SandboxCgroupCaps = {
    ...S2_STAGE1_SANDBOX_CGROUP_DEFAULTS,
    ...(opts.caps ?? {}),
  };
  const args: string[] = [
    ...(opts.bus === "user" ? ["--user"] : []),
    "--scope",
    "--quiet",
    `--unit=${opts.unitName}`,
    `--slice=${opts.slice}`,
    "--property=MemoryAccounting=yes",
    "--property=TasksAccounting=yes",
    `--property=MemoryMax=${caps.memoryMaxBytes}`,
    `--property=MemorySwapMax=${caps.memorySwapMaxBytes}`,
    `--property=TasksMax=${caps.tasksMax}`,
    `--property=OOMPolicy=${caps.oomPolicy}`,
    `--property=CPUWeight=${caps.cpuWeight}`,
  ];
  if (caps.memoryHighBytes != null) {
    args.push(`--property=MemoryHigh=${caps.memoryHighBytes}`);
  }
  if (opts.bindsToService) {
    args.push(`--property=BindsTo=${opts.bindsToService}`);
  }
  args.push("--", ...opts.command);
  return args;
}

export function parseSystemctlKeyValues(stdout: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const rawLine of stdout.split("\n")) {
    const line = rawLine.trim();
    if (!line) continue;
    const eq = line.indexOf("=");
    if (eq <= 0) continue;
    out[line.slice(0, eq)] = line.slice(eq + 1);
  }
  return out;
}

export function parseProcCgroupV2Path(procCgroupContent: string): string | null {
  for (const rawLine of procCgroupContent.split("\n")) {
    const line = rawLine.trim();
    if (line.startsWith("0::")) {
      return line.slice(3);
    }
  }
  return null;
}

export function parseCgroupEventsMap(content: string): Record<string, number> {
  const map: Record<string, number> = {};
  for (const rawLine of content.split("\n")) {
    const parts = rawLine.trim().split(/\s+/);
    if (parts.length === 2) {
      const val = Number.parseInt(parts[1], 10);
      if (Number.isFinite(val)) {
        map[parts[0]] = val;
      }
    }
  }
  return map;
}

function extractExecErrorFields(err: unknown): {
  readonly stdout: string;
  readonly stderr: string;
  readonly exitCode: number;
} {
  if (err !== null && typeof err === "object") {
    const stdout = "stdout" in err && typeof err.stdout === "string" ? err.stdout : "";
    const stderr = "stderr" in err && typeof err.stderr === "string" ? err.stderr : String(err);
    const exitCode = "code" in err && typeof err.code === "number" ? err.code : 1;
    return { stdout, stderr, exitCode };
  }
  return { stdout: "", stderr: String(err), exitCode: 1 };
}

async function runSystemctl(
  args: readonly string[],
  timeoutMs: number = DEFAULT_SYSTEMCTL_TIMEOUT_MS,
): Promise<{ readonly stdout: string; readonly stderr: string; readonly exitCode: number }> {
  try {
    const res = await execFileAsync("systemctl", [...args], {
      encoding: "utf8",
      signal: AbortSignal.timeout(timeoutMs),
    });
    return { stdout: res.stdout, stderr: res.stderr, exitCode: 0 };
  } catch (err: unknown) {
    return extractExecErrorFields(err);
  }
}

export async function configureSandboxSlice(opts: {
  readonly bus: SystemdBusMode;
  readonly slice: string;
  readonly caps?: Partial<SliceCgroupCaps>;
}): Promise<{ readonly ok: boolean; readonly stderr: string }> {
  const args = buildSliceSetPropertyArgs(opts);
  const res = await runSystemctl(args);
  return { ok: res.exitCode === 0, stderr: res.stderr.trim() };
}

export async function isSwapActiveOnHost(): Promise<boolean> {
  try {
    const content = await fsp.readFile("/proc/swaps", "utf8");
    const lines = content
      .split("\n")
      .map((l) => l.trim())
      .filter((l) => l.length > 0);
    return lines.length > 1;
  } catch {
    // Fail closed: if /proc/swaps cannot be inspected, assume swap may be active.
    return true;
  }
}

export interface ScopeCgroupReadback {
  readonly unitName: string;
  readonly activeState: string;
  readonly subState: string;
  readonly oomPolicy: string;
  readonly systemdMemoryHigh: string;
  readonly systemdMemoryMax: string;
  readonly systemdMemorySwapMax: string;
  readonly systemdTasksMax: string;
  readonly procCgroupPath: string | null;
  readonly cgroupMemoryHigh: string | null;
  readonly cgroupMemoryMax: string | null;
  readonly cgroupMemorySwapMax: string | null;
  readonly cgroupMemorySwapCurrent: number;
  readonly cgroupPidsMax: string | null;
  readonly cgroupPidsPeak: number | null;
  readonly cgroupControllers: readonly string[];
  readonly swapActiveOnHost: boolean;
  readonly verified: boolean;
}

async function readTrimmedOrNull(filePath: string): Promise<string | null> {
  try {
    return (await fsp.readFile(filePath, "utf8")).trim();
  } catch {
    return null;
  }
}

export async function readScopeCgroupReadback(opts: {
  readonly bus: SystemdBusMode;
  readonly unitName: string;
  readonly pid: number;
  readonly expectedCaps: SandboxCgroupCaps;
}): Promise<ScopeCgroupReadback> {
  const showRes = await runSystemctl([
    ...buildSystemctlBaseArgs(opts.bus),
    "show",
    opts.unitName,
    "-p",
    "ActiveState",
    "-p",
    "SubState",
    "-p",
    "OOMPolicy",
    "-p",
    "MemoryHigh",
    "-p",
    "MemoryMax",
    "-p",
    "MemorySwapMax",
    "-p",
    "TasksMax",
    "-p",
    "ControlGroup",
  ]);
  const kv = parseSystemctlKeyValues(showRes.stdout);
  const swapActiveOnHost = await isSwapActiveOnHost();

  const procCgRaw = await readTrimmedOrNull(`/proc/${opts.pid}/cgroup`);
  const procCgroupPath = procCgRaw ? parseProcCgroupV2Path(procCgRaw) : null;
  const effectiveCgPath = procCgroupPath ?? (kv.ControlGroup || null);

  let cgroupMemoryHigh: string | null = null;
  let cgroupMemoryMax: string | null = null;
  let cgroupMemorySwapMax: string | null = null;
  let cgroupMemorySwapCurrent = 0;
  let swapCurrentParseOk = true;
  let cgroupPidsMax: string | null = null;
  let cgroupPidsPeak: number | null = null;
  let cgroupControllers: string[] = [];

  if (effectiveCgPath) {
    const cgDir = path.posix.join("/sys/fs/cgroup", effectiveCgPath.replace(/^\/+/, ""));
    cgroupMemoryHigh = await readTrimmedOrNull(path.posix.join(cgDir, "memory.high"));
    cgroupMemoryMax = await readTrimmedOrNull(path.posix.join(cgDir, "memory.max"));
    cgroupMemorySwapMax = await readTrimmedOrNull(path.posix.join(cgDir, "memory.swap.max"));
    const swapCurrRaw = await readTrimmedOrNull(path.posix.join(cgDir, "memory.swap.current"));
    if (swapCurrRaw !== null) {
      if (/^\d+$/.test(swapCurrRaw)) {
        cgroupMemorySwapCurrent = Number.parseInt(swapCurrRaw, 10);
      } else {
        swapCurrentParseOk = false;
      }
    } else if (swapActiveOnHost) {
      swapCurrentParseOk = false;
    }
    cgroupPidsMax = await readTrimmedOrNull(path.posix.join(cgDir, "pids.max"));
    const pidsPeakRaw = await readTrimmedOrNull(path.posix.join(cgDir, "pids.peak"));
    if (pidsPeakRaw) {
      const parsedPeak = Number.parseInt(pidsPeakRaw, 10);
      if (Number.isFinite(parsedPeak)) cgroupPidsPeak = parsedPeak;
    }
    const parentCgDir = path.posix.dirname(cgDir);
    const ctrlsRaw =
      (await readTrimmedOrNull(path.posix.join(parentCgDir, "cgroup.controllers"))) ??
      (await readTrimmedOrNull(path.posix.join(cgDir, "cgroup.controllers")));
    if (ctrlsRaw) {
      cgroupControllers = ctrlsRaw.split(/\s+/).filter((c) => c.length > 0);
    }
  }

  const systemdSwapCapOk = kv.MemorySwapMax === String(opts.expectedCaps.memorySwapMaxBytes);
  const swapCapOk =
    systemdSwapCapOk &&
    (cgroupMemorySwapMax === String(opts.expectedCaps.memorySwapMaxBytes) ||
      (!swapActiveOnHost && cgroupMemorySwapMax === null));

  const memHighOk =
    opts.expectedCaps.memoryHighBytes == null
      ? (kv.MemoryHigh === "infinity" || kv.MemoryHigh === "18446744073709551615") &&
        cgroupMemoryHigh === "max"
      : kv.MemoryHigh === String(opts.expectedCaps.memoryHighBytes) &&
        cgroupMemoryHigh === String(opts.expectedCaps.memoryHighBytes);

  const unitSegmentMatches =
    procCgroupPath !== null &&
    (procCgroupPath === `/${opts.unitName}` || procCgroupPath.endsWith(`/${opts.unitName}`));

  const verified =
    kv.ActiveState === "active" &&
    kv.OOMPolicy === opts.expectedCaps.oomPolicy &&
    memHighOk &&
    kv.MemoryMax === String(opts.expectedCaps.memoryMaxBytes) &&
    kv.TasksMax === String(opts.expectedCaps.tasksMax) &&
    unitSegmentMatches &&
    cgroupMemoryMax === String(opts.expectedCaps.memoryMaxBytes) &&
    cgroupPidsMax === String(opts.expectedCaps.tasksMax) &&
    swapCapOk &&
    swapCurrentParseOk &&
    cgroupMemorySwapCurrent === 0 &&
    cgroupControllers.includes("memory") &&
    cgroupControllers.includes("pids");

  return {
    unitName: opts.unitName,
    activeState: kv.ActiveState ?? "",
    subState: kv.SubState ?? "",
    oomPolicy: kv.OOMPolicy ?? "",
    systemdMemoryHigh: kv.MemoryHigh ?? "",
    systemdMemoryMax: kv.MemoryMax ?? "",
    systemdMemorySwapMax: kv.MemorySwapMax ?? "",
    systemdTasksMax: kv.TasksMax ?? "",
    procCgroupPath,
    cgroupMemoryHigh,
    cgroupMemoryMax,
    cgroupMemorySwapMax,
    cgroupMemorySwapCurrent,
    cgroupPidsMax,
    cgroupPidsPeak,
    cgroupControllers,
    swapActiveOnHost,
    verified,
  };
}

export async function readSliceCgroupEvents(opts: {
  readonly bus: SystemdBusMode;
  readonly slice: string;
}): Promise<{
  readonly controlGroup: string | null;
  readonly oom: number;
  readonly oomKill: number;
  readonly pidsMaxEvents: number;
  readonly swapCurrentBytes: number;
}> {
  const showRes = await runSystemctl([
    ...buildSystemctlBaseArgs(opts.bus),
    "show",
    opts.slice,
    "-p",
    "ControlGroup",
  ]);
  const kv = parseSystemctlKeyValues(showRes.stdout);
  const cg = kv.ControlGroup || null;
  if (!cg) {
    return { controlGroup: null, oom: 0, oomKill: 0, pidsMaxEvents: 0, swapCurrentBytes: 0 };
  }
  const cgDir = path.posix.join("/sys/fs/cgroup", cg.replace(/^\/+/, ""));
  const memEventsRaw = await readTrimmedOrNull(path.posix.join(cgDir, "memory.events"));
  const pidsEventsRaw = await readTrimmedOrNull(path.posix.join(cgDir, "pids.events"));
  const swapCurrRaw = await readTrimmedOrNull(path.posix.join(cgDir, "memory.swap.current"));
  const memEvents = memEventsRaw ? parseCgroupEventsMap(memEventsRaw) : {};
  const pidsEvents = pidsEventsRaw ? parseCgroupEventsMap(pidsEventsRaw) : {};
  return {
    controlGroup: cg,
    oom: memEvents.oom ?? 0,
    oomKill: memEvents.oom_kill ?? 0,
    pidsMaxEvents: pidsEvents.max ?? 0,
    swapCurrentBytes: swapCurrRaw ? Number.parseInt(swapCurrRaw, 10) || 0 : 0,
  };
}

export interface ScopePostExitStatus {
  readonly unitName: string;
  readonly result: string;
  readonly subState: string;
  readonly activeState: string;
  readonly memoryPeakBytes: number | null;
}

export async function readScopePostExitStatus(
  bus: SystemdBusMode,
  unitName: string,
): Promise<ScopePostExitStatus> {
  const res = await runSystemctl([
    ...buildSystemctlBaseArgs(bus),
    "show",
    unitName,
    "-p",
    "Result",
    "-p",
    "SubState",
    "-p",
    "ActiveState",
    "-p",
    "MemoryPeak",
  ]);
  const kv = parseSystemctlKeyValues(res.stdout);
  const rawMemPeak = kv.MemoryPeak?.trim() ?? "";
  const isUnsetPeak =
    !rawMemPeak ||
    rawMemPeak === "[not set]" ||
    rawMemPeak === "infinity" ||
    rawMemPeak === "18446744073709551615";
  const memPeakNum =
    !isUnsetPeak && /^\d+$/.test(rawMemPeak) ? Number.parseInt(rawMemPeak, 10) : Number.NaN;
  return {
    unitName,
    result: kv.Result ?? "",
    subState: kv.SubState ?? "",
    activeState: kv.ActiveState ?? "",
    memoryPeakBytes: Number.isSafeInteger(memPeakNum) ? memPeakNum : null,
  };
}

export async function stopAndCleanupScope(bus: SystemdBusMode, unitName: string): Promise<void> {
  await runSystemctl([...buildSystemctlBaseArgs(bus), "stop", unitName]);
  await runSystemctl([...buildSystemctlBaseArgs(bus), "reset-failed", unitName]);
}

export async function listActiveSandboxScopes(
  bus: SystemdBusMode,
  unitPrefix: string,
): Promise<string[]> {
  const res = await runSystemctl([
    ...buildSystemctlBaseArgs(bus),
    "list-units",
    "--type=scope",
    "--all",
    "--no-legend",
    "--no-pager",
  ]);
  if (res.exitCode !== 0) {
    throw new Error(
      `systemctl list-units failed (bus=${bus}, exit=${res.exitCode}): ${res.stderr.trim()}`,
    );
  }
  const matches: string[] = [];
  for (const rawLine of res.stdout.split("\n")) {
    const trimmed = rawLine.trim().replace(/^[●*×]\s*/, "");
    if (!trimmed) continue;
    const unit = trimmed.split(/\s+/)[0];
    if (unit && unit.startsWith(unitPrefix) && unit.endsWith(".scope")) {
      matches.push(unit);
    }
  }
  return matches.sort();
}

export function snapshotUserControlDir(homeDir: string = os.homedir()): string[] {
  const controlDir = path.join(homeDir, ".config", "systemd", "user.control");
  if (!fs.existsSync(controlDir)) return [];
  try {
    return fs.readdirSync(controlDir).sort();
  } catch {
    return [];
  }
}

export interface SystrapRamSample {
  readonly rssAnonBytes: number;
  readonly rssFileDedupedBytes: number;
  readonly rssShmemMaxBytes: number;
  readonly totalNonDoubleCountedBytes: number;
  readonly processCount: number;
}

const PROC_STATUS_KB_PATTERNS = {
  RssAnon: /^RssAnon:\s+(\d+)\s+kB/m,
  RssFile: /^RssFile:\s+(\d+)\s+kB/m,
  RssShmem: /^RssShmem:\s+(\d+)\s+kB/m,
} as const;

type ProcStatusKbKey = keyof typeof PROC_STATUS_KB_PATTERNS;

function parseProcStatusKb(content: string, key: ProcStatusKbKey): number {
  const match = content.match(PROC_STATUS_KB_PATTERNS[key]);
  return match ? Number.parseInt(match[1], 10) * 1024 : 0;
}

async function collectDescendantPids(rootPid: number): Promise<number[]> {
  const seen = new Set<number>([rootPid]);
  const queue = [rootPid];
  while (queue.length > 0) {
    const pid = queue.shift();
    if (pid === undefined) continue;
    try {
      const taskDir = `/proc/${pid}/task`;
      const tids = await fsp.readdir(taskDir);
      for (const tid of tids) {
        const childrenRaw = await readTrimmedOrNull(`${taskDir}/${tid}/children`);
        if (!childrenRaw) continue;
        for (const tok of childrenRaw.split(/\s+/)) {
          const childPid = Number.parseInt(tok, 10);
          if (Number.isFinite(childPid) && childPid > 0 && !seen.has(childPid)) {
            seen.add(childPid);
            queue.push(childPid);
          }
        }
      }
    } catch {
      // process may exit mid-walk
    }
  }
  return [...seen];
}

async function readScopeCgroupProcs(cgroupPath: string): Promise<number[] | null> {
  const cgProcs = path.posix.join("/sys/fs/cgroup", cgroupPath.replace(/^\/+/, ""), "cgroup.procs");
  const raw = await readTrimmedOrNull(cgProcs);
  if (!raw) return null;
  const pids: number[] = [];
  for (const tok of raw.split(/\s+/)) {
    const pid = Number.parseInt(tok, 10);
    if (Number.isFinite(pid) && pid > 0) pids.push(pid);
  }
  return pids.length > 0 ? pids : null;
}

/**
 * Computes non-double-counted `systrap` RAM across a sandbox scope/process tree:
 * `sum(RssAnon) + max(RssFile) + max(RssShmem)` (prefers scope `cgroup.procs` so
 * reparented/daemonized sentry/gofer processes are included; falls back to `/proc` tree walk).
 */
export async function measureSystrapProcessTreeRamBytes(
  rootPid: number,
  cgroupPath?: string,
): Promise<SystrapRamSample> {
  let effectiveCg = cgroupPath;
  if (!effectiveCg) {
    const procCg = await readTrimmedOrNull(`/proc/${rootPid}/cgroup`);
    effectiveCg = procCg ? (parseProcCgroupV2Path(procCg) ?? undefined) : undefined;
  }
  const pids =
    (effectiveCg ? await readScopeCgroupProcs(effectiveCg) : null) ??
    (await collectDescendantPids(rootPid));
  let rssAnonBytes = 0;
  let rssFileMax = 0;
  let rssShmemMax = 0;
  let counted = 0;

  for (const pid of pids) {
    const status = await readTrimmedOrNull(`/proc/${pid}/status`);
    if (!status) continue;
    counted += 1;
    rssAnonBytes += parseProcStatusKb(status, "RssAnon");
    rssFileMax = Math.max(rssFileMax, parseProcStatusKb(status, "RssFile"));
    rssShmemMax = Math.max(rssShmemMax, parseProcStatusKb(status, "RssShmem"));
  }

  return {
    rssAnonBytes,
    rssFileDedupedBytes: rssFileMax,
    rssShmemMaxBytes: rssShmemMax,
    totalNonDoubleCountedBytes: rssAnonBytes + rssFileMax + rssShmemMax,
    processCount: counted,
  };
}
