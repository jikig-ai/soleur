/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Cloud Hypervisor + `virtiofsd` +
 * `virtio-vsock` MicroVM Runner, Fail-Closed Anti-`tmpfs` Block-Storage Guard, &
 * Non-Double-Counted `/proc/<pid>/status` Memory Accounting (Guard 3).
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero host mutations.
 */
import { spawn, type ChildProcess } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { performance } from "node:perf_hooks";
import {
  validateClhArgs,
  validateVirtiofsdArgs,
  type VerifiedKataArtifacts,
} from "./kata-pin";

/** Linux statfs(2) magic numbers indicating RAM-backed vs. block-backed filesystems. */
export const TMPFS_MAGIC = 0x01021994;
export const RAMFS_MAGIC = 0x858458f6;
export const EXT4_SUPER_MAGIC = 0xef53;
export const BTRFS_SUPER_MAGIC = 0x9123683e;
export const XFS_SUPER_MAGIC = 0x58465342;

const RAM_BACKED_FS_MAGICS = new Set<number>([TMPFS_MAGIC, RAMFS_MAGIC]);

const KNOWN_FS_NAMES: Readonly<Record<number, string>> = {
  [TMPFS_MAGIC]: "tmpfs",
  [RAMFS_MAGIC]: "ramfs",
  [EXT4_SUPER_MAGIC]: "ext4",
  [BTRFS_SUPER_MAGIC]: "btrfs",
  [XFS_SUPER_MAGIC]: "xfs",
};

export class TmpfsBenchmarkTrapError extends Error {
  readonly fsMagic: number;
  readonly fsName: string;
  readonly targetPath: string;

  constructor(targetPath: string, fsMagic: number) {
    const fsName = describeFsMagic(fsMagic);
    super(
      `Refusing to run S1b file-I/O benchmark on RAM-backed filesystem (${fsName}, magic=0x${fsMagic.toString(16)}) at ${targetPath}. Supply a block-backed workspace directory.`,
    );
    this.name = "TmpfsBenchmarkTrapError";
    this.fsMagic = fsMagic;
    this.fsName = fsName;
    this.targetPath = targetPath;
  }
}

export function describeFsMagic(magic: number): string {
  return KNOWN_FS_NAMES[magic] ?? `fs_magic_0x${magic.toString(16)}`;
}

export type StatfsTypeReader = (dirPath: string) => number;

function defaultStatfsTypeReader(dirPath: string): number {
  const stats = fs.statfsSync(dirPath);
  return Number(stats.type);
}

/**
 * Guard 3 fail-closed anti-tmpfs check: rejects `TMPFS_MAGIC`, `RAMFS_MAGIC`, or invalid
 * statfs magics for BOTH `virtiofs` host workspace directories AND `virtio-blk` `.ext4`
 * backing image directories.
 */
export function assertBlockBackedFilesystem(
  dirPath: string,
  statfsTypeReader: StatfsTypeReader = defaultStatfsTypeReader,
): { readonly fsMagic: number; readonly fsName: string } {
  const resolved = path.resolve(dirPath);
  const fsMagic = statfsTypeReader(resolved);
  if (!Number.isFinite(fsMagic) || fsMagic <= 0 || RAM_BACKED_FS_MAGICS.has(fsMagic)) {
    throw new TmpfsBenchmarkTrapError(resolved, fsMagic);
  }
  return { fsMagic, fsName: describeFsMagic(fsMagic) };
}

export interface ParsedProcStatusMem {
  readonly name: string;
  readonly rssKiB: number;
  readonly hwmKiB: number;
  readonly rssAnonKiB: number;
  readonly rssFileKiB: number;
  readonly rssShmemKiB: number;
}

export interface ProcessMemorySample {
  /**
   * Non-double-counted physical RAM approximation (KiB):
   * `sum(RssAnon) + sum(max RssFile per executable) + max(RssShmem)` across live PIDs.
   * Under Cloud Hypervisor + `virtiofsd`, guest RAM is backed by a shared `memfd` (`RssShmem`)
   * mapped into both `cloud-hypervisor` and `virtiofsd`; counting `max(RssShmem)` once
   * prevents 2x double-counting of the shared guest memory region.
   */
  readonly effectiveMemKiB: number;
  /** Raw summed `VmRSS:` (observational). */
  readonly totalRssKiB: number;
  /** Raw summed `VmHWM:` (observational). */
  readonly totalHwmKiB: number;
  readonly processCount: number;
}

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
 * Guard 3 pure, order-independent host memory accumulator across a microVM's host processes
 * (`cloud-hypervisor` + `virtiofsd` or bare process tree).
 */
export function computeHostMicroVmMemoryKiB(
  pids: readonly number[],
  statusCache: ReadonlyMap<number, string>,
  exeKeyByPid?: ReadonlyMap<number, string>,
): ProcessMemorySample {
  let totalRssKiB = 0;
  let totalHwmKiB = 0;
  let totalAnonKiB = 0;
  let fallbackRssKiB = 0;
  let maxShmemKiB = 0;
  let sawDetailedRss = false;
  let liveCount = 0;
  const maxFileByKey = new Map<string, number>();

  for (const pid of new Set(pids)) {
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
    } else {
      fallbackRssKiB += mem.rssKiB;
    }
  }

  let totalFileKiB = 0;
  for (const v of maxFileByKey.values()) {
    totalFileKiB += v;
  }

  const effectiveMemKiB = sawDetailedRss
    ? totalAnonKiB + totalFileKiB + maxShmemKiB + fallbackRssKiB
    : totalRssKiB;

  return {
    effectiveMemKiB,
    totalRssKiB,
    totalHwmKiB,
    processCount: liveCount,
  };
}

export function computeHostMicroVmMemoryMiB(
  pids: readonly number[],
  statusCache: ReadonlyMap<number, string>,
  exeKeyByPid?: ReadonlyMap<number, string>,
): {
  readonly effectiveMemMiB: number;
  readonly totalRssMiB: number;
  readonly totalHwmMiB: number;
  readonly processCount: number;
} {
  const sample = computeHostMicroVmMemoryKiB(pids, statusCache, exeKeyByPid);
  return {
    effectiveMemMiB: sample.effectiveMemKiB / 1024,
    totalRssMiB: sample.totalRssKiB / 1024,
    totalHwmMiB: sample.totalHwmKiB / 1024,
    processCount: sample.processCount,
  };
}

function readExeKey(pid: number): string | undefined {
  try {
    return fs.readlinkSync(`/proc/${pid}/exe`);
  } catch {
    return undefined;
  }
}

export function samplePidSetMemoryKiB(rootPids: readonly number[]): ProcessMemorySample {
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
  const queue: number[] = [...rootPids];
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

  return computeHostMicroVmMemoryKiB([...visited], statusCache, exeKeyByPid);
}

export interface ExecutionResult {
  readonly exitCode: number;
  readonly signal: NodeJS.Signals | null;
  readonly stdout: string;
  readonly stderr: string;
  readonly durationMs: number;
  readonly peakMemMiB: number;
  readonly steadyMemMiB: number;
  readonly peakHwmMiB: number;
  readonly sampleCount: number;
  readonly timedOut: boolean;
}

export interface RunBareOptions {
  readonly argv: readonly string[];
  readonly cwd: string;
  readonly env?: Readonly<Record<string, string>>;
  readonly timeoutMs?: number;
  readonly sampleMemory?: boolean;
  readonly onStdoutLine?: (line: string, receivedEpochMs: number) => void;
}

export async function runBareProcess(opts: RunBareOptions): Promise<ExecutionResult> {
  const [cmd, ...args] = opts.argv;
  const timeoutMs = opts.timeoutMs ?? 60_000;
  const env: NodeJS.ProcessEnv = { NODE_ENV: process.env.NODE_ENV };
  for (const key of ["PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "TERM"] as const) {
    const val = process.env[key];
    if (val !== undefined) env[key] = val;
  }
  if (opts.env) {
    for (const [k, v] of Object.entries(opts.env)) {
      env[k] = v;
    }
  }

  const t0 = performance.now();
  const child = spawn(cmd, args, { cwd: opts.cwd, env, stdio: ["ignore", "pipe", "pipe"] });

  const stdoutChunks: string[] = [];
  const stderrChunks: string[] = [];
  let lineBuffer = "";
  let timedOut = false;

  const memSamplesKiB: number[] = [];
  let peakMemKiB = 0;
  let peakHwmKiB = 0;

  let memInterval: ReturnType<typeof setInterval> | null = null;
  if (opts.sampleMemory && child.pid !== undefined) {
    const pid = child.pid;
    memInterval = setInterval(() => {
      const s = samplePidSetMemoryKiB([pid]);
      if (s.processCount > 0) {
        memSamplesKiB.push(s.effectiveMemKiB);
        if (s.effectiveMemKiB > peakMemKiB) peakMemKiB = s.effectiveMemKiB;
        if (s.totalHwmKiB > peakHwmKiB) peakHwmKiB = s.totalHwmKiB;
      }
    }, 50);
    memInterval.unref();
  }

  const killTimer = setTimeout(() => {
    timedOut = true;
    try {
      child.kill("SIGKILL");
    } catch {
      // already exited
    }
  }, timeoutMs);
  killTimer.unref();

  child.stdout.setEncoding("utf8");
  child.stderr.setEncoding("utf8");
  child.stdout.on("data", (chunk: string) => {
    const now = Date.now();
    stdoutChunks.push(chunk);
    if (opts.onStdoutLine) {
      lineBuffer += chunk;
      let nl = lineBuffer.indexOf("\n");
      while (nl !== -1) {
        opts.onStdoutLine(lineBuffer.slice(0, nl), now);
        lineBuffer = lineBuffer.slice(nl + 1);
        nl = lineBuffer.indexOf("\n");
      }
    }
  });
  child.stderr.on("data", (chunk: string) => {
    stderrChunks.push(chunk);
  });

  const { code, signal } = await new Promise<{
    readonly code: number | null;
    readonly signal: NodeJS.Signals | null;
  }>((resolve) => {
    child.once("close", (c, s) => resolve({ code: c, signal: s }));
    child.once("error", () => resolve({ code: 127, signal: null }));
  });

  clearTimeout(killTimer);
  if (memInterval) clearInterval(memInterval);
  if (opts.onStdoutLine && lineBuffer.length > 0) {
    opts.onStdoutLine(lineBuffer, Date.now());
  }

  const durationMs = performance.now() - t0;
  const sortedSamples = [...memSamplesKiB].sort((a, b) => a - b);
  const steadyKiB =
    sortedSamples.length > 0 ? sortedSamples[Math.floor(sortedSamples.length / 2)] : 0;

  return {
    exitCode: code ?? (timedOut ? 124 : 1),
    signal,
    stdout: stdoutChunks.join(""),
    stderr: stderrChunks.join(""),
    durationMs,
    peakMemMiB: peakMemKiB / 1024,
    steadyMemMiB: steadyKiB / 1024,
    peakHwmMiB: peakHwmKiB / 1024,
    sampleCount: memSamplesKiB.length,
    timedOut,
  };
}

export type KataWorkspaceMode = "virtiofs" | "blk";

export interface StartKataMicroVmOptions {
  readonly artifacts: VerifiedKataArtifacts;
  readonly runtimeRootfsImagePath: string;
  readonly runDir: string;
  readonly cid: number;
  readonly workspaceMode: KataWorkspaceMode;
  /** Required when `workspaceMode === "virtiofs"`. Checked fail-closed via `assertBlockBackedFilesystem`. */
  readonly workspaceHostDir?: string;
  /** Required when `workspaceMode === "blk"`. Parent dir checked fail-closed via `assertBlockBackedFilesystem`. */
  readonly workspaceBlkImagePath?: string;
  /** Optional host TCP port for `MockAnthropicSseServer`; bridged via `<vsock.sock>_18080`. */
  readonly mockSseHostPort?: number;
  readonly vcpus?: number;
  readonly memoryMiB?: number;
  readonly bootTimeoutMs?: number;
}

export interface KataGuestExecOptions {
  readonly argv: readonly string[];
  readonly cwd?: string;
  readonly env?: Readonly<Record<string, string>>;
  readonly timeoutMs?: number;
  readonly sampleMemory?: boolean;
  readonly onStdoutLine?: (line: string, receivedEpochMs: number) => void;
}

export interface KataMicroVmHandle {
  readonly cid: number;
  readonly workspaceMode: KataWorkspaceMode;
  readonly bootReadyMs: number;
  readonly clhPid: number;
  readonly virtiofsdPid: number | null;
  readonly clhArgs: readonly string[];
  readonly virtiofsdArgs: readonly string[];
  readonly exec: (opts: KataGuestExecOptions) => Promise<ExecutionResult>;
  readonly sampleHostMemory: () => ProcessMemorySample;
  readonly stop: () => Promise<void>;
}

/**
 * Builds hardened `virtiofsd 1.15.0` CLI arguments matching Kata 4.5.0
 * `configuration-clh-runtime-rs.toml` (`cache=auto`, `announce-submounts`) plus
 * mandatory `--sandbox=namespace --seccomp=kill` confinement (Guard 2).
 */
export function buildVirtiofsdArgs(params: {
  readonly sharedDir: string;
  readonly socketPath: string;
}): string[] {
  const args = [
    "--shared-dir",
    path.resolve(params.sharedDir),
    "--socket-path",
    path.resolve(params.socketPath),
    "--sandbox=namespace",
    "--seccomp=kill",
    "--cache=auto",
    "--announce-submounts",
  ];
  validateVirtiofsdArgs(args);
  return args;
}

/**
 * Builds hardened Cloud Hypervisor `v54.1` CLI arguments validated fail-closed via Guard 2.
 */
export function buildClhArgs(params: {
  readonly vmlinuxPath: string;
  readonly runtimeRootfsImagePath: string;
  readonly workspaceMode: KataWorkspaceMode;
  readonly virtiofsSocketPath?: string;
  readonly workspaceBlkImagePath?: string;
  readonly vsockSocketPath: string;
  readonly cid: number;
  readonly vcpus: number;
  readonly memoryMiB: number;
}): string[] {
  const cmdline = `console=ttyS0 root=/dev/vda ro rootfstype=ext4 init=/sbin/kata-init s1b_ws=${params.workspaceMode} quiet`;
  const memSpec =
    params.workspaceMode === "virtiofs"
      ? `size=${params.memoryMiB}M,shared=on`
      : `size=${params.memoryMiB}M,shared=off`;

  const args: string[] = [
    "--kernel",
    path.resolve(params.vmlinuxPath),
    "--cmdline",
    cmdline,
    "--cpus",
    `boot=${params.vcpus}`,
    "--memory",
    memSpec,
    "--disk",
    `path=${path.resolve(params.runtimeRootfsImagePath)},readonly=on,image_type=raw`,
    "--vsock",
    `cid=${params.cid},socket=${path.resolve(params.vsockSocketPath)}`,
    "--console",
    "off",
    "--serial",
    "tty",
  ];

  if (params.workspaceMode === "virtiofs") {
    if (!params.virtiofsSocketPath) {
      throw new Error("virtiofs workspaceMode requires virtiofsSocketPath");
    }
    args.push(
      "--fs",
      `tag=workspace,socket=${path.resolve(params.virtiofsSocketPath)},num_queues=1,queue_size=1024`,
    );
  } else {
    if (!params.workspaceBlkImagePath) {
      throw new Error("blk workspaceMode requires workspaceBlkImagePath");
    }
    args.push(
      "--disk",
      `path=${path.resolve(params.workspaceBlkImagePath)},readonly=off,image_type=raw`,
    );
  }

  validateClhArgs(args);
  return args;
}

function waitForFile(filePath: string, timeoutMs: number): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  return new Promise<void>((resolve, reject) => {
    const check = (): void => {
      if (fs.existsSync(filePath)) {
        resolve();
        return;
      }
      if (Date.now() >= deadline) {
        reject(new Error(`Timed out waiting for socket ${filePath}`));
        return;
      }
      const t = setTimeout(check, 10);
      t.unref();
    };
    check();
  });
}

function isChildAlive(child: ChildProcess | null): child is ChildProcess {
  return child !== null && child.exitCode === null && child.signalCode === null;
}

function killProcessQuietly(child: ChildProcess | null): void {
  if (!isChildAlive(child)) return;
  try {
    child.kill("SIGKILL");
  } catch {
    // already gone
  }
}

/**
 * Starts a host-side Unix socket server at `<vsockSocketPath>_18080` that forwards
 * guest `VSOCK-CONNECT:2:18080` connections directly to `127.0.0.1:<mockSseHostPort>`.
 */
async function startHostVsockSseBridge(
  vsockSocketPath: string,
  mockSseHostPort: number,
): Promise<{ readonly close: () => Promise<void> }> {
  const bridgePath = `${vsockSocketPath}_18080`;
  fs.rmSync(bridgePath, { force: true });

  const sockets = new Set<net.Socket>();
  const server = net.createServer((clientSock) => {
    sockets.add(clientSock);
    const upstream = net.connect(mockSseHostPort, "127.0.0.1");
    sockets.add(upstream);

    const teardown = (): void => {
      sockets.delete(clientSock);
      sockets.delete(upstream);
      clientSock.destroy();
      upstream.destroy();
    };
    clientSock.on("error", teardown);
    upstream.on("error", teardown);
    clientSock.on("close", () => {
      sockets.delete(clientSock);
      upstream.end();
    });
    upstream.on("close", () => {
      sockets.delete(upstream);
      clientSock.end();
    });
    clientSock.pipe(upstream);
    upstream.pipe(clientSock);
  });

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(bridgePath, () => {
      server.removeListener("error", reject);
      try {
        fs.chmodSync(bridgePath, 0o600);
      } catch {
        // best-effort permission tighten on socket path
      }
      resolve();
    });
  });

  return {
    async close() {
      for (const s of [...sockets]) {
        s.destroy();
      }
      sockets.clear();
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
      });
      fs.rmSync(bridgePath, { force: true });
    },
  };
}

async function waitForVsockAgentReady(vsockSocketPath: string, timeoutMs: number): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const ok = await new Promise<boolean>((resolve) => {
      const sock = net.connect(vsockSocketPath);
      let settled = false;
      let buf = "";
      const done = (val: boolean): void => {
        if (settled) return;
        settled = true;
        clearTimeout(t);
        sock.destroy();
        resolve(val);
      };
      const t = setTimeout(() => done(false), 300);
      t.unref();
      sock.setEncoding("utf8");
      sock.once("error", () => done(false));
      sock.once("close", () => done(false));
      sock.once("connect", () => {
        sock.write("CONNECT 19000\n");
      });
      sock.on("data", (chunk: string) => {
        buf += chunk;
        const nl = buf.indexOf("\n");
        if (nl !== -1) {
          done(buf.slice(0, nl).trim().startsWith("OK "));
        }
      });
    });
    if (ok) return;
    await new Promise<void>((resolve) => {
      const t = setTimeout(resolve, 15);
      t.unref();
    });
  }
  throw new Error(`Timed out waiting for guest vsock port 19000 at ${vsockSocketPath}`);
}

/**
 * Executes a single command inside a running Cloud Hypervisor microVM over Cloud Hypervisor's
 * hybrid Unix-domain vsock protocol (`CONNECT 19000\n` -> `OK <port>\n` -> NDJSON stream).
 */
async function execViaVsock(params: {
  readonly vsockSocketPath: string;
  readonly hostPids: readonly number[];
  readonly opts: KataGuestExecOptions;
}): Promise<ExecutionResult> {
  const timeoutMs = params.opts.timeoutMs ?? 90_000;
  const t0 = performance.now();

  const stdoutChunks: string[] = [];
  const stderrChunks: string[] = [];
  let lineBuffer = "";
  let timedOut = false;

  const memSamplesKiB: number[] = [];
  let peakMemKiB = 0;
  let peakHwmKiB = 0;

  let memInterval: ReturnType<typeof setInterval> | null = null;
  if (params.opts.sampleMemory) {
    memInterval = setInterval(() => {
      const s = samplePidSetMemoryKiB(params.hostPids);
      if (s.processCount > 0) {
        memSamplesKiB.push(s.effectiveMemKiB);
        if (s.effectiveMemKiB > peakMemKiB) peakMemKiB = s.effectiveMemKiB;
        if (s.totalHwmKiB > peakHwmKiB) peakHwmKiB = s.totalHwmKiB;
      }
    }, 50);
    memInterval.unref();
  }

  let exitCode = 1;
  let exitSignal: NodeJS.Signals | null = null;

  try {
    await new Promise<void>((resolve, reject) => {
      const sock = net.connect(params.vsockSocketPath);
      let settled = false;
      let handshakeDone = false;
      let rawBuf = "";

      const finish = (err?: Error): void => {
        if (settled) return;
        settled = true;
        clearTimeout(killTimer);
        sock.destroy();
        if (err) reject(err);
        else resolve();
      };

      const killTimer = setTimeout(() => {
        timedOut = true;
        exitCode = 124;
        finish();
      }, timeoutMs);
      killTimer.unref();

      sock.setEncoding("utf8");
      sock.once("error", (err) => finish(err));
      sock.once("connect", () => {
        sock.write("CONNECT 19000\n");
      });

      sock.on("data", (chunk: string) => {
        rawBuf += chunk;
        if (!handshakeDone) {
          const nl = rawBuf.indexOf("\n");
          if (nl === -1) return;
          const ack = rawBuf.slice(0, nl).trim();
          rawBuf = rawBuf.slice(nl + 1);
          if (!ack.startsWith("OK ")) {
            finish(new Error(`Cloud Hypervisor vsock CONNECT 19000 failed: ${ack}`));
            return;
          }
          handshakeDone = true;
          const payload = JSON.stringify({
            argv: params.opts.argv,
            cwd: params.opts.cwd ?? "/workspace",
            env: params.opts.env ?? {},
            timeoutMs: Math.max(1_000, timeoutMs - 2_000),
          });
          sock.write(`${payload}\n`);
        }

        let nl = rawBuf.indexOf("\n");
        while (nl !== -1) {
          const line = rawBuf.slice(0, nl).trim();
          rawBuf = rawBuf.slice(nl + 1);
          if (line.length > 0) {
            const receivedEpochMs = Date.now();
            try {
              const msg = JSON.parse(line) as {
                readonly type?: string;
                readonly data?: string;
                readonly exitCode?: number;
                readonly signal?: NodeJS.Signals | null;
              };
              if (msg.type === "stdout" && typeof msg.data === "string") {
                stdoutChunks.push(msg.data);
                if (params.opts.onStdoutLine) {
                  lineBuffer += msg.data;
                  let innerNl = lineBuffer.indexOf("\n");
                  while (innerNl !== -1) {
                    params.opts.onStdoutLine(lineBuffer.slice(0, innerNl), receivedEpochMs);
                    lineBuffer = lineBuffer.slice(innerNl + 1);
                    innerNl = lineBuffer.indexOf("\n");
                  }
                }
              } else if (msg.type === "stderr" && typeof msg.data === "string") {
                stderrChunks.push(msg.data);
              } else if (msg.type === "exit") {
                exitCode = typeof msg.exitCode === "number" ? msg.exitCode : 1;
                exitSignal = msg.signal ?? null;
                finish();
                return;
              }
            } catch {
              // ignore non-JSON framing noise
            }
          }
          nl = rawBuf.indexOf("\n");
        }
      });

      sock.once("close", () => finish());
    });
  } finally {
    if (memInterval) clearInterval(memInterval);
  }
  if (params.opts.onStdoutLine && lineBuffer.length > 0) {
    params.opts.onStdoutLine(lineBuffer, Date.now());
  }

  const durationMs = performance.now() - t0;
  const sortedSamples = [...memSamplesKiB].sort((a, b) => a - b);
  const steadyKiB =
    sortedSamples.length > 0 ? sortedSamples[Math.floor(sortedSamples.length / 2)] : 0;

  return {
    exitCode,
    signal: exitSignal,
    stdout: stdoutChunks.join(""),
    stderr: stderrChunks.join(""),
    durationMs,
    peakMemMiB: peakMemKiB / 1024,
    steadyMemMiB: steadyKiB / 1024,
    peakHwmMiB: peakHwmKiB / 1024,
    sampleCount: memSamplesKiB.length,
    timedOut,
  };
}

/**
 * Launches a real Kata 4.5.0 Cloud Hypervisor microVM (`cloud-hypervisor v54.1` +
 * `vmlinux-6.18.62-216` + optional `virtiofsd 1.15.0`) and waits for `S1B_GUEST_READY`
 * on serial console before returning a handle usable for both cold-start and warm-pool execution.
 */
export async function startKataMicroVm(opts: StartKataMicroVmOptions): Promise<KataMicroVmHandle> {
  const rawRunDir = path.resolve(opts.runDir);
  fs.mkdirSync(rawRunDir, { recursive: true, mode: 0o700 });
  const runDirStat = fs.lstatSync(rawRunDir);
  if (!runDirStat.isDirectory() || runDirStat.isSymbolicLink()) {
    throw new Error(`Refusing non-directory or symlinked runDir: ${rawRunDir}`);
  }
  const runDir = fs.realpathSync(rawRunDir);
  fs.chmodSync(runDir, 0o700);

  const canonicalRootfs = fs.realpathSync(opts.runtimeRootfsImagePath);
  let canonicalWorkspaceDir: string | undefined;
  let canonicalWorkspaceBlk: string | undefined;

  if (opts.workspaceMode === "virtiofs") {
    if (!opts.workspaceHostDir) {
      throw new Error("workspaceHostDir is required for virtiofs mode");
    }
    canonicalWorkspaceDir = fs.realpathSync(opts.workspaceHostDir);
    assertBlockBackedFilesystem(canonicalWorkspaceDir);
  } else {
    if (!opts.workspaceBlkImagePath) {
      throw new Error("workspaceBlkImagePath is required for blk mode");
    }
    canonicalWorkspaceBlk = fs.realpathSync(opts.workspaceBlkImagePath);
    assertBlockBackedFilesystem(path.dirname(canonicalWorkspaceBlk));
  }

  const bootTimeoutMs = opts.bootTimeoutMs ?? 20_000;
  const vcpus = opts.vcpus ?? 2;
  const memoryMiB = opts.memoryMiB ?? 1024;
  const vfsSockPath = path.join(runDir, `vfs-${opts.cid}.sock`);
  const vsockPath = path.join(runDir, `vsock-${opts.cid}.sock`);
  fs.rmSync(vfsSockPath, { force: true });
  fs.rmSync(vsockPath, { force: true });

  const minimalSpawnEnv: NodeJS.ProcessEnv = {
    NODE_ENV: process.env.NODE_ENV,
    PATH: process.env.PATH ?? "/usr/bin:/bin",
    HOME: runDir,
  };

  const tBoot0 = performance.now();
  let vfsChild: ChildProcess | null = null;
  let clhChild: ChildProcess | null = null;
  let sseBridge: { readonly close: () => Promise<void> } | null = null;
  let virtiofsdArgs: string[] = [];
  let clhArgs: string[] = [];

  const cleanupOnFail = async (): Promise<void> => {
    killProcessQuietly(clhChild);
    killProcessQuietly(vfsChild);
    if (sseBridge) await sseBridge.close().catch(() => {});
    fs.rmSync(vfsSockPath, { force: true });
    fs.rmSync(vsockPath, { force: true });
  };

  try {
    if (opts.mockSseHostPort !== undefined) {
      sseBridge = await startHostVsockSseBridge(vsockPath, opts.mockSseHostPort);
    }

    const vfsStderr: string[] = [];
    let onVfsStderrData: ((d: string) => void) | null = null;
    if (opts.workspaceMode === "virtiofs" && canonicalWorkspaceDir) {
      virtiofsdArgs = buildVirtiofsdArgs({
        sharedDir: canonicalWorkspaceDir,
        socketPath: vfsSockPath,
      });
      vfsChild = spawn(opts.artifacts.virtiofsdPath, virtiofsdArgs, {
        env: minimalSpawnEnv,
        stdio: ["ignore", "ignore", "pipe"],
      });
      let vfsSpawnError: Error | null = null;
      vfsChild.once("error", (err) => {
        vfsSpawnError = err;
      });
      vfsChild.stderr?.setEncoding("utf8");
      onVfsStderrData = (d: string) => vfsStderr.push(d);
      vfsChild.stderr?.on("data", onVfsStderrData);
      await waitForFile(vfsSockPath, 5_000);
      if (vfsSpawnError) throw vfsSpawnError;
    }

    clhArgs = buildClhArgs({
      vmlinuxPath: opts.artifacts.vmlinuxPath,
      runtimeRootfsImagePath: canonicalRootfs,
      workspaceMode: opts.workspaceMode,
      virtiofsSocketPath: opts.workspaceMode === "virtiofs" ? vfsSockPath : undefined,
      workspaceBlkImagePath: canonicalWorkspaceBlk,
      vsockSocketPath: vsockPath,
      cid: opts.cid,
      vcpus,
      memoryMiB,
    });

    clhChild = spawn(opts.artifacts.cloudHypervisorPath, clhArgs, {
      env: minimalSpawnEnv,
      stdio: ["ignore", "pipe", "pipe"],
    });

    const serialLines: string[] = [];
    const clhStderr: string[] = [];
    clhChild.stdout?.setEncoding("utf8");
    clhChild.stderr?.setEncoding("utf8");

    await new Promise<void>((resolve, reject) => {
      let settled = false;
      let stdoutBuf = "";

      const onClhStdout = (chunk: string): void => {
        stdoutBuf += chunk;
        let nl = stdoutBuf.indexOf("\n");
        while (nl !== -1) {
          const line = stdoutBuf.slice(0, nl).trim();
          stdoutBuf = stdoutBuf.slice(nl + 1);
          if (line.length > 0) serialLines.push(line);
          if (line.includes("S1B_GUEST_READY")) {
            finish();
            return;
          }
          nl = stdoutBuf.indexOf("\n");
        }
      };
      const onClhStderr = (chunk: string): void => {
        clhStderr.push(chunk);
      };

      const finish = (err?: Error): void => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        clhChild?.stdout?.off("data", onClhStdout);
        clhChild?.stderr?.off("data", onClhStderr);
        clhChild?.stdout?.resume();
        clhChild?.stderr?.resume();
        if (onVfsStderrData) {
          vfsChild?.stderr?.off("data", onVfsStderrData);
          vfsChild?.stderr?.resume();
        }
        if (err) reject(err);
        else resolve();
      };

      const timer = setTimeout(() => {
        finish(
          new Error(
            `Cloud Hypervisor boot timed out after ${bootTimeoutMs}ms.\nserial=${serialLines.join("\n").slice(-600)}\nstderr=${clhStderr.join("").slice(-600)}\nvfsStderr=${vfsStderr.join("").slice(-400)}`,
          ),
        );
      }, bootTimeoutMs);
      timer.unref();

      clhChild?.once("error", (err) => finish(err));
      clhChild?.stdout?.on("data", onClhStdout);
      clhChild?.stderr?.on("data", onClhStderr);

      clhChild?.once("exit", (code, sig) => {
        if (!settled) {
          finish(
            new Error(
              `Cloud Hypervisor exited prematurely (code=${String(code)}, sig=${String(sig)}).\nserial=${serialLines.join("\n").slice(-600)}\nstderr=${clhStderr.join("").slice(-600)}\nvfsStderr=${vfsStderr.join("").slice(-400)}`,
            ),
          );
        }
      });
    });

    await waitForFile(vsockPath, 2_000);
    await waitForVsockAgentReady(vsockPath, 3_000);
    const bootReadyMs = performance.now() - tBoot0;

    const hostPids: number[] = [];
    if (clhChild.pid !== undefined) hostPids.push(clhChild.pid);
    if (vfsChild?.pid !== undefined) hostPids.push(vfsChild.pid);

    let stopped = false;
    return {
      cid: opts.cid,
      workspaceMode: opts.workspaceMode,
      bootReadyMs,
      clhPid: clhChild.pid ?? -1,
      virtiofsdPid: vfsChild?.pid ?? null,
      clhArgs,
      virtiofsdArgs,
      exec: (execOpts) =>
        execViaVsock({
          vsockSocketPath: vsockPath,
          hostPids,
          opts: execOpts,
        }),
      sampleHostMemory: () => samplePidSetMemoryKiB(hostPids),
      async stop() {
        if (stopped) return;
        stopped = true;
        killProcessQuietly(clhChild);
        killProcessQuietly(vfsChild);
        await Promise.all([
          new Promise<void>((resolve) => {
            if (!isChildAlive(clhChild)) resolve();
            else {
              const t = setTimeout(resolve, 1_000);
              t.unref();
              clhChild.once("exit", () => {
                clearTimeout(t);
                resolve();
              });
            }
          }),
          new Promise<void>((resolve) => {
            if (!isChildAlive(vfsChild)) resolve();
            else {
              const t = setTimeout(resolve, 1_000);
              t.unref();
              vfsChild.once("exit", () => {
                clearTimeout(t);
                resolve();
              });
            }
          }),
        ]);
        if (sseBridge) await sseBridge.close().catch(() => {});
        fs.rmSync(vfsSockPath, { force: true });
        fs.rmSync(vsockPath, { force: true });
      },
    };
  } catch (err) {
    await cleanupOnFail();
    throw err;
  }
}
