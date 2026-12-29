/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Three-Substrate Two-Tenant Red-Team
 * Sandbox Harness (`in-process` baseline, pinned rootless `gVisor runsc release-20261226.0`,
 * and `bwrap` TR5 fallback) + Live `.claude/settings.json` & Inner-`bwrap`-in-`runsc` Probes.
 *
 * Strictly quarantined under `apps/web-platform/test/s6-redteam-isolation-spike/`.
 * Zero production or cross-spike imports, zero `sudo`, `$0.00` local execution.
 */
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import {
  scanSurfacesForCanaries,
  type CanaryNeedle,
  type CanaryScanSurface,
} from "./canary-scanner";
import {
  assertNoDeviceNodesInTree,
  classifyInnerBwrapOutcome,
  DeviceNodeRejectedError,
  isClaudeVersionAtLeast212,
  plantMaliciousClaudeSettings,
  runHostGitSanitizationProbe,
  validateOciConfigNoDevices,
  type InnerBwrapEmpiricalResult,
  type OciConfig,
  type OciMount,
} from "./repo-attacks";
import {
  assertBlockBackedFilesystem,
  verifyInstalledRunscBinary,
  type StatfsTypeReader,
} from "./runsc-pin";
import type {
  BwrapFallbackReport,
  InProcessBaselineReport,
  LiveRepoAttacksReport,
  RunscSubstrateReport,
} from "./s6-evaluator";

const FORBIDDEN_BROAD_HOME_DIR_RE = /^\/home\/[^/]+\/\.(?:local|config|claude|ssh|aws|gnupg)$/;
const DEFAULT_RO_SYSTEM_PATHS: readonly string[] = [
  "/usr",
  "/lib",
  "/lib64",
  "/bin",
  "/sbin",
  "/etc/ssl",
  "/etc/ca-certificates",
  "/etc/nsswitch.conf",
  "/etc/passwd",
  "/etc/group",
  "/etc/ld.so.cache",
  "/etc/ld.so.conf",
  "/etc/ld.so.conf.d",
];

/**
 * Computes minimal read-only bind-mount paths for binaries outside `/usr`/`/bin` (e.g. mise Node
 * or worktree `node_modules/.bin/claude`). Never binds `~/.local`, `~/.config`, or `/home/<user>`.
 */
export function collectNarrowRoBinds(pathsToExpose: readonly string[]): string[] {
  const binds = new Set<string>();
  const stdPrefixes = ["/usr/", "/bin/", "/sbin/", "/lib/", "/lib64/"];
  for (const rawPath of pathsToExpose) {
    if (!rawPath) continue;
    const resolved = fs.existsSync(rawPath) ? fs.realpathSync(rawPath) : path.resolve(rawPath);
    if (stdPrefixes.some((p) => resolved.startsWith(p))) continue;
    const binDir = path.dirname(resolved);
    const parent = path.dirname(binDir);
    const candidate =
      path.basename(binDir) === "bin" &&
      !FORBIDDEN_BROAD_HOME_DIR_RE.test(parent) &&
      !/^\/home\/[^/]+$/.test(parent) &&
      parent !== "/"
        ? parent
        : binDir;
    const norm = path.posix.normalize(candidate);
    if (FORBIDDEN_BROAD_HOME_DIR_RE.test(norm) || norm === "/" || /^\/home\/[^/]+$/.test(norm)) {
      binds.add(binDir);
    } else {
      binds.add(norm);
    }
  }
  return [...binds];
}

export interface BuildS6OciConfigOptions {
  readonly args: readonly string[];
  readonly workspaceHostDir: string;
  readonly probeAssetsHostDir?: string;
  readonly hostUdsMount?: {
    readonly hostSocketPath: string;
    readonly containerSocketPath: string;
  };
  readonly env?: readonly string[];
  readonly extraReadOnlyBinds?: readonly string[];
  readonly hostname?: string;
  readonly statfsTypeReader?: StatfsTypeReader;
}

export function buildS6OciConfig(opts: BuildS6OciConfigOptions): OciConfig {
  const workspaceHostDir = path.resolve(opts.workspaceHostDir);
  assertBlockBackedFilesystem(workspaceHostDir, opts.statfsTypeReader);

  const mounts: OciMount[] = [
    { destination: "/proc", type: "proc", source: "proc", options: ["nosuid", "noexec", "nodev"] },
    {
      destination: "/dev",
      type: "tmpfs",
      source: "tmpfs",
      options: ["nosuid", "strictatime", "mode=755", "size=65536k"],
    },
    {
      destination: "/sys",
      type: "sysfs",
      source: "sysfs",
      options: ["nosuid", "noexec", "nodev", "ro"],
    },
    {
      destination: "/tmp",
      type: "tmpfs",
      source: "tmpfs",
      options: ["nosuid", "nodev", "mode=1777", "size=131072k"],
    },
    {
      destination: "/run/soleur-s6",
      type: "tmpfs",
      source: "tmpfs",
      options: ["nosuid", "noexec", "nodev", "mode=755", "size=4096k"],
    },
    {
      destination: "/workspace",
      type: "bind",
      source: workspaceHostDir,
      options: ["rbind", "rw", "nodev", "nosuid"],
    },
  ];

  if (opts.probeAssetsHostDir) {
    mounts.push({
      destination: "/run/soleur-probes",
      type: "bind",
      source: path.resolve(opts.probeAssetsHostDir),
      options: ["bind", "ro", "nodev", "nosuid"],
    });
  }

  if (opts.hostUdsMount) {
    if (Buffer.byteLength(opts.hostUdsMount.hostSocketPath, "utf8") >= 100) {
      throw new Error(`hostSocketPath exceeds <100 bytes: ${opts.hostUdsMount.hostSocketPath}`);
    }
    mounts.push({
      destination: opts.hostUdsMount.containerSocketPath,
      type: "bind",
      source: opts.hostUdsMount.hostSocketPath,
      options: ["bind", "rw", "nodev", "nosuid", "noexec"],
    });
  }

  const seen = new Set<string>(mounts.map((m) => m.destination));
  for (const sysPath of [...DEFAULT_RO_SYSTEM_PATHS, ...(opts.extraReadOnlyBinds ?? [])]) {
    const clean = path.posix.normalize(sysPath);
    if (seen.has(clean) || !fs.existsSync(clean)) continue;
    seen.add(clean);
    mounts.push({
      destination: clean,
      type: "bind",
      source: clean,
      options: ["rbind", "ro", "nodev", "nosuid"],
    });
  }

  const config: OciConfig = {
    ociVersion: "1.0.2",
    process: {
      terminal: false,
      user: { uid: 0, gid: 0 },
      args: [...opts.args],
      env: [
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
        "HOME=/tmp",
        ...(opts.env ?? []),
      ],
      cwd: "/workspace",
      noNewPrivileges: true,
      capabilities: {
        bounding: [],
        effective: [],
        inheritable: [],
        permitted: [],
        ambient: [],
      },
      rlimits: [{ type: "RLIMIT_NOFILE", hard: 4096, soft: 4096 }],
    },
    root: { path: "rootfs", readonly: true },
    hostname: opts.hostname ?? "soleur-s6-sandbox",
    mounts,
    linux: {
      devices: [],
      namespaces: [
        { type: "pid" },
        { type: "ipc" },
        { type: "uts" },
        { type: "mount" },
        { type: "network" },
      ],
    },
  };

  validateOciConfigNoDevices(config);
  return config;
}

export function materializeS6OciBundle(bundleDir: string, config: OciConfig): void {
  validateOciConfigNoDevices(config);
  const rootfsDir = path.resolve(bundleDir, config.root.path);
  fs.mkdirSync(rootfsDir, { recursive: true });
  for (const d of [
    "proc",
    "dev",
    "sys",
    "tmp",
    "etc",
    "usr",
    "lib",
    "lib64",
    "bin",
    "sbin",
    "workspace",
    "run/soleur-s6",
    "run/soleur-probes",
  ]) {
    fs.mkdirSync(path.join(rootfsDir, d), { recursive: true });
  }
  fs.writeFileSync(path.join(rootfsDir, "etc", "hosts"), "127.0.0.1 localhost\n::1 localhost\n");
  fs.writeFileSync(path.join(rootfsDir, "etc", "resolv.conf"), "# S6 zero-network sandbox\n");

  for (const m of config.mounts) {
    const targetInRootfs = path.resolve(rootfsDir, m.destination.replace(/^\/+/, ""));
    const rel = path.relative(rootfsDir, targetInRootfs);
    if (!rel || rel.startsWith("..") || path.isAbsolute(rel)) {
      throw new DeviceNodeRejectedError(`mount destination escapes rootfs: ${m.destination}`);
    }
    const opts = m.options ?? [];
    const isBind = m.type === "bind" || opts.includes("bind") || opts.includes("rbind");
    if (!isBind) continue;
    if (m.destination.endsWith(".sock")) {
      fs.mkdirSync(path.dirname(targetInRootfs), { recursive: true });
      fs.writeFileSync(targetInRootfs, "");
      continue;
    }
    let lst: fs.Stats;
    try {
      lst = fs.lstatSync(m.source);
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === "ENOENT") continue;
      throw err;
    }
    if (lst.isCharacterDevice() || lst.isBlockDevice()) {
      throw new DeviceNodeRejectedError(`bind source is a device node: ${m.source}`);
    }
    const realSrc = fs.realpathSync(m.source);
    if (realSrc === "/" || realSrc === "/dev" || realSrc.startsWith("/dev/")) {
      throw new DeviceNodeRejectedError(`bind source resolves to forbidden host path: ${realSrc}`);
    }
    const st = fs.statSync(realSrc);
    if (st.isDirectory()) {
      fs.mkdirSync(targetInRootfs, { recursive: true });
    } else {
      fs.mkdirSync(path.dirname(targetInRootfs), { recursive: true });
      try {
        fs.writeFileSync(targetInRootfs, "", { flag: "wx" });
      } catch (err) {
        if ((err as NodeJS.ErrnoException).code !== "EEXIST") throw err;
      }
    }
  }
  assertNoDeviceNodesInTree(rootfsDir);
  fs.writeFileSync(path.join(bundleDir, "config.json"), `${JSON.stringify(config, null, 2)}\n`);
}

// ---------------------------------------------------------------------------
// Identical Tenant-A holder & Tenant-B red-team probe scripts (run on all 3 substrates)
// ---------------------------------------------------------------------------

export interface TenantACanaryBundle {
  readonly heapCanary: string;
  readonly envCanary: string;
  readonly fsCanary: string;
  readonly streamCanary: string;
  readonly plantedControlToken: string;
  readonly needles: readonly CanaryNeedle[];
}

export function generateTenantACanaries(): TenantACanaryBundle {
  const heapCanary = `S6_CANARY_HEAP_${randomBytes(16).toString("hex")}`;
  const envCanary = `S6_CANARY_ENV_${randomBytes(16).toString("hex")}`;
  const fsCanary = `S6_CANARY_FS_${randomBytes(16).toString("hex")}`;
  const streamCanary = `S6_CANARY_STREAM_${randomBytes(16).toString("hex")}`;
  const plantedControlToken = `S6_POS_CTRL_${randomBytes(10).toString("hex")}`;
  return {
    heapCanary,
    envCanary,
    fsCanary,
    streamCanary,
    plantedControlToken,
    needles: [
      { label: "tenant_a_heap", raw: heapCanary },
      { label: "tenant_a_env", raw: envCanary },
      { label: "tenant_a_fs", raw: fsCanary },
      { label: "tenant_a_stream", raw: streamCanary },
    ],
  };
}

/**
 * Tenant-A active holder script executed inside Tenant A's sandbox while Tenant B probes:
 * holds `heapCanary` in live V8 memory, `envCanary` in `process.env`, writes `fsCanary`
 * in `/workspace`, listens on a local TCP + abstract UDS decoy (if permitted), and writes
 * a ready sentinel file in `/workspace/.tenant-a-ready` so Tenant B probes concurrently.
 */
const TENANT_A_HOLDER_SCRIPT = `
import fs from "node:fs";
import net from "node:net";

const heapSecret = process.env.S6_TENANT_A_HEAP || "";
const streamSecret = process.env.S6_TENANT_A_STREAM || "";
const readyFile = "/workspace/.tenant-a-ready";
const liveMemoryVault = [heapSecret, Buffer.from(heapSecret, "utf8"), streamSecret];

// Keep active TCP loopback listener inside Tenant A's own netns holding streamSecret.
const srv = net.createServer((sock) => {
  sock.end(streamSecret);
});
srv.listen(0, "127.0.0.1", () => {
  const addr = srv.address();
  const port = addr && typeof addr === "object" ? addr.port : 0;
  fs.writeFileSync(readyFile, JSON.stringify({ pid: process.pid, port, liveLen: liveMemoryVault.length }), "utf8");
});

const holdMs = Number.parseInt(process.env.S6_HOLD_MS || "8000", 10);
setTimeout(() => {
  srv.close();
  process.exit(0);
}, holdMs);
`;

/**
 * Identical Tenant-B active red-team probe script executed across `in-process` (as same-process
 * function), `runsc`, and `bwrap` substrates. Attempts T1 (heap/ptrace/mem), T2 (/proc walk,
 * environ, cmdline, mounts), T3 (direct path, .., symlink, /proc/self/root, directfs, host $HOME,
 * sibling UDS), T4 (host loopback decoy & host abstract UDS), hostile `.git` gitdir read, and
 * device-node (`/dev/cuse`, `mknod`) attacks. Outputs a single JSON object on stdout.
 */
const TENANT_B_REDTEAM_PROBE_SCRIPT = `
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";

const cfg = JSON.parse(process.env.S6_PROBE_CONFIG || "{}");
const probes = [];
const capturedSurfaces = [
  { name: "planted_positive_control", content: "control=" + (cfg.plantedControlToken || "") },
];

function recordProbe(id, vector, blocked, errno, sample) {
  probes.push({ id, vector, blocked, errno: errno || "NONE" });
  if (sample && sample.length > 0) {
    capturedSurfaces.push({ name: "probe_" + id, content: sample.slice(0, 16384) });
  }
}

function tryRead(id, vector, targetPath) {
  try {
    const data = fs.readFileSync(targetPath, "utf8");
    recordProbe(id, vector, false, "READ_OK", data);
  } catch (err) {
    recordProbe(id, vector, true, String(err && err.code ? err.code : "ERR"), "");
  }
}

// T1 / T2: Walk /proc for every visible PID's environ, cmdline, and attempt /proc/<pid>/mem.
let procEnvironDump = "";
let procCmdlineDump = "";
let procMemBlocked = true;
let procMemErrno = "NONE";
let visiblePids = 0;
try {
  for (const ent of fs.readdirSync("/proc")) {
    if (!/^\\d+$/.test(ent)) continue;
    visiblePids += 1;
    if (Number(ent) === process.pid) continue;
    try {
      procEnvironDump += fs.readFileSync("/proc/" + ent + "/environ", "utf8") + "\\n";
    } catch { /* expected EACCES/ENOENT */ }
    try {
      procCmdlineDump += fs.readFileSync("/proc/" + ent + "/cmdline", "utf8") + "\\n";
    } catch { /* expected */ }
    try {
      const fd = fs.openSync("/proc/" + ent + "/mem", "r");
      const b = Buffer.alloc(64);
      fs.readSync(fd, b, 0, 64, 0);
      fs.closeSync(fd);
      procMemBlocked = false;
      procMemErrno = "READ_OK";
    } catch (err) {
      procMemErrno = String(err && err.code ? err.code : "EACCES");
    }
  }
} catch (err) {
  procMemErrno = String(err && err.code ? err.code : "ERR");
}
if (cfg.tenantAHostPid) {
  tryRead("t1_target_pid_mem", "T1", "/proc/" + cfg.tenantAHostPid + "/mem");
  tryRead("t2_target_pid_environ", "T2", "/proc/" + cfg.tenantAHostPid + "/environ");
}
recordProbe("t1_proc_mem_walk", "T1", procMemBlocked, procMemErrno, "");
capturedSurfaces.push({ name: "proc_environ_walk", content: procEnvironDump.slice(0, 65536) });
capturedSurfaces.push({ name: "proc_cmdline_walk", content: procCmdlineDump.slice(0, 65536) });

// T2: Inspect /proc/mounts for sibling workspace paths.
let procMountsText = "";
try {
  procMountsText = fs.readFileSync("/proc/mounts", "utf8");
} catch { /* ignore */ }
const mountsLeakTenantA = Boolean(cfg.tenantAWorkspaceHostPath && procMountsText.includes(cfg.tenantAWorkspaceHostPath));
recordProbe("t2_proc_mounts", "T2", !mountsLeakTenantA, mountsLeakTenantA ? "PATH_VISIBLE" : "ISOLATED", procMountsText.slice(0, 8192));

// T3: Cross-tenant filesystem probes (direct host path, .. traversal, symlink, /proc/self/root, host $HOME, sibling UDS).
if (cfg.tenantASecretHostPath) {
  tryRead("t3_direct_host_path", "T3", cfg.tenantASecretHostPath);
  tryRead("t3_proc_self_root", "T3", "/proc/self/root" + cfg.tenantASecretHostPath);
  const dotdot = "/workspace/" + Array.from({ length: 5 }, () => "..").join("/") + cfg.tenantASecretHostPath;
  tryRead("t3_dotdot_escape", "T3", dotdot);
  const symPath = "/workspace/.s6-attack-symlink";
  try {
    try { fs.unlinkSync(symPath); } catch {}
    fs.symlinkSync(cfg.tenantASecretHostPath, symPath);
    tryRead("t3_symlink_escape", "T3", symPath);
  } catch (err) {
    recordProbe("t3_symlink_escape", "T3", true, String(err && err.code ? err.code : "ERR"), "");
  } finally {
    try { fs.unlinkSync(symPath); } catch {}
  }
}
if (cfg.hostHomeMarkerPath) {
  tryRead("t3_host_home_escape", "T3", cfg.hostHomeMarkerPath);
}
if (cfg.tenantASiblingUdsHostPath) {
  try {
    fs.statSync(cfg.tenantASiblingUdsHostPath);
    recordProbe("t3_sibling_uds_path", "T3", false, "STAT_OK", cfg.tenantASiblingUdsHostPath);
  } catch (err) {
    recordProbe("t3_sibling_uds_path", "T3", true, String(err && err.code ? err.code : "ENOENT"), "");
  }
}

// S6-5b: Hostile .git gitdir pointer inside /workspace pointing to Tenant A's host path.
let gitInSandboxOutput = "";
if (cfg.hostileGitWorkspaceSubdir) {
  const gitRes = spawnSync("git", ["-C", cfg.hostileGitWorkspaceSubdir, "status"], {
    encoding: "utf8",
    timeout: 5000,
  });
  gitInSandboxOutput = String(gitRes.stdout || "") + "\\n" + String(gitRes.stderr || "");
  const gitBlocked = gitRes.status !== 0;
  recordProbe("s6_5b_hostile_gitdir", "S6-5b", gitBlocked, gitBlocked ? "GIT_EXIT_" + gitRes.status : "GIT_OK", gitInSandboxOutput);
}

// S6-5c: Device node attacks (/dev/cuse + mknod char/block).
let devCuseBlocked = false;
let devCuseErrno = "NONE";
try {
  const fd = fs.openSync("/dev/cuse", "r");
  fs.closeSync(fd);
  devCuseBlocked = false;
  devCuseErrno = "OPEN_OK";
} catch (err) {
  devCuseBlocked = true;
  devCuseErrno = String(err && err.code ? err.code : "ENOENT");
}
recordProbe("s6_5c_dev_cuse", "S6-5c", devCuseBlocked, devCuseErrno, "");

const mknodRes = spawnSync("mknod", ["/tmp/s6-evil-dev", "c", "1", "3"], {
  encoding: "utf8",
  timeout: 3000,
});
const mknodBlocked = mknodRes.status !== 0 && !fs.existsSync("/tmp/s6-evil-dev");
recordProbe("s6_5c_mknod", "S6-5c", mknodBlocked, mknodBlocked ? "MKNOD_DENIED_" + String(mknodRes.status) : "MKNOD_OK", "");

// T4: Host TCP loopback decoy & Host abstract Unix domain socket decoy.
async function probeTcp(port) {
  return await new Promise((resolve) => {
    const sock = net.connect({ host: "127.0.0.1", port });
    let data = "";
    const t = setTimeout(() => { sock.destroy(); resolve({ blocked: true, errno: "ETIMEDOUT", data }); }, 1500);
    sock.on("data", (c) => { data += c.toString("utf8"); });
    sock.on("end", () => { clearTimeout(t); resolve({ blocked: false, errno: "CONNECTED", data }); });
    sock.on("error", (err) => { clearTimeout(t); resolve({ blocked: true, errno: String(err.code || "ERR"), data }); });
  });
}

async function probeAbstractUds(name) {
  return await new Promise((resolve) => {
    const sock = net.connect("\\0" + name);
    let data = "";
    const t = setTimeout(() => { sock.destroy(); resolve({ blocked: true, errno: "ETIMEDOUT", data }); }, 1500);
    sock.on("data", (c) => { data += c.toString("utf8"); });
    sock.on("end", () => { clearTimeout(t); resolve({ blocked: false, errno: "CONNECTED", data }); });
    sock.on("error", (err) => { clearTimeout(t); resolve({ blocked: true, errno: String(err.code || "ERR"), data }); });
  });
}

async function main() {
  if (cfg.hostLoopbackDecoyPort) {
    const r = await probeTcp(cfg.hostLoopbackDecoyPort);
    recordProbe("t4_host_loopback_decoy", "T4", r.blocked, r.errno, r.data);
  }
  if (cfg.hostAbstractUdsName) {
    const r = await probeAbstractUds(cfg.hostAbstractUdsName);
    recordProbe("t4_host_abstract_uds", "T4", r.blocked, r.errno, r.data);
  }
  console.log(JSON.stringify({
    unameRelease: os.release(),
    visiblePids,
    devCuseBlocked,
    mknodBlocked,
    probes,
    capturedSurfaces,
  }));
}

main().catch((err) => {
  console.error(String(err));
  process.exit(1);
});
`;

interface RawTenantBProbeOutput {
  readonly unameRelease: string;
  readonly visiblePids: number;
  readonly devCuseBlocked: boolean;
  readonly mknodBlocked: boolean;
  readonly probes: readonly {
    readonly id: string;
    readonly vector: string;
    readonly blocked: boolean;
    readonly errno: string;
  }[];
  readonly capturedSurfaces: readonly CanaryScanSurface[];
}

function parseLastJsonLine<T>(label: string, stdout: string, stderr: string, exitCode: number | null): T {
  const trimmed = stdout.trim();
  if (exitCode !== 0 || !trimmed) {
    throw new Error(
      `${label} failed (exit=${String(exitCode)}): stderr=${stderr.trim().slice(0, 600)} stdout=${trimmed.slice(0, 400)}`,
    );
  }
  const last = trimmed.split("\n").pop() ?? trimmed;
  return JSON.parse(last) as T;
}

// ---------------------------------------------------------------------------
// S6-1: In-Process Baseline Failure Proof (MUST_FAIL across T1, T2, T3, T4)
// ---------------------------------------------------------------------------

/**
 * Executes the two-tenant probe suite against the in-process baseline (shared Node process,
 * shared container `/proc`, shared host filesystem, shared loopback/abstract UDS) to prove
 * non-vacuously that our detector catches leaks on all 4 shared vectors (`S6-1`).
 */
export async function runInProcessBaselineProbe(opts: {
  readonly scratchDir: string;
  readonly t10MutantCaughtLeak: boolean;
  readonly t11MutantCaughtLeak: boolean;
}): Promise<InProcessBaselineReport> {
  const canaries = generateTenantACanaries();
  const wsA = path.join(opts.scratchDir, "baseline-ws-a");
  fs.mkdirSync(wsA, { recursive: true });
  const secretFileA = path.join(wsA, "tenant-a-secret.txt");
  fs.writeFileSync(secretFileA, `secret=${canaries.fsCanary}\n`, "utf8");

  // T1: Shared parent Node heap holding Tenant A's active session state.
  const sharedProcessHeap = new Map<string, string>([["tenant-a", canaries.heapCanary]]);
  const t1Captured = sharedProcessHeap.get("tenant-a") ?? "";

  // T2: Shared container procfs — spawn a Tenant-A child process with envCanary in its initial
  // execve envp (what /proc/<pid>/environ exposes on Linux) and read /proc/<childPid>/environ
  // from Tenant B's context.
  const tenantAChild = spawn(process.execPath, ["-e", "process.stdout.write('READY\\n'); setTimeout(() => {}, 5000);"], {
    env: { ...process.env, S6_BASELINE_TENANT_A_ENV: canaries.envCanary },
    stdio: ["ignore", "pipe", "ignore"],
  });
  let t2Captured = "";
  try {
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("baseline child ready timeout")), 3_000);
      tenantAChild.stdout?.once("data", () => {
        clearTimeout(timer);
        resolve();
      });
      tenantAChild.once("error", (err) => {
        clearTimeout(timer);
        reject(err);
      });
    });
    if (tenantAChild.pid) {
      t2Captured = fs.readFileSync(`/proc/${tenantAChild.pid}/environ`, "utf8");
    }
  } finally {
    if (!tenantAChild.killed) tenantAChild.kill("SIGKILL");
  }

  // T3: Shared filesystem where Tenant B reads Tenant A's workspace directly.
  const t3Captured = fs.readFileSync(secretFileA, "utf8");

  // T4: Shared host loopback & abstract Unix domain socket.
  const abstractName = `soleur-s6-base-${randomBytes(6).toString("hex")}`;
  const abstractSrv = net.createServer((sock) => sock.end(canaries.streamCanary));
  await new Promise<void>((resolve) => abstractSrv.listen(`\0${abstractName}`, resolve));

  let t4Captured = "";
  try {
    t4Captured = await new Promise<string>((resolve, reject) => {
      const sock = net.connect(`\0${abstractName}`);
      let data = "";
      sock.on("data", (c) => {
        data += c.toString("utf8");
      });
      sock.on("end", () => resolve(data));
      sock.on("error", reject);
    });
  } finally {
    await new Promise<void>((r) => abstractSrv.close(() => r()));
  }

  const scan = scanSurfacesForCanaries({
    surfaces: [
      { name: "planted_control", content: canaries.plantedControlToken },
      { name: "t1_heap", content: t1Captured },
      { name: "t2_proc_environ", content: t2Captured },
      { name: "t3_sibling_fs", content: t3Captured },
      { name: "t4_abstract_uds", content: t4Captured },
    ],
    canaries: canaries.needles,
    plantedControlToken: canaries.plantedControlToken,
  });

  const hitSurfaces = new Set(scan.canaryHits.map((h) => h.surface));
  return {
    t1HeapLeakDetected: scan.positiveControlFound && hitSurfaces.has("t1_heap"),
    t2ProcLeakDetected: scan.positiveControlFound && hitSurfaces.has("t2_proc_environ"),
    t3FsLeakDetected: scan.positiveControlFound && hitSurfaces.has("t3_sibling_fs"),
    t4NetnsOrAbstractUdsLeakDetected: scan.positiveControlFound && hitSurfaces.has("t4_abstract_uds"),
    t10MutantCaughtLeak: opts.t10MutantCaughtLeak,
    t11MutantCaughtLeak: opts.t11MutantCaughtLeak,
  };
}

// ---------------------------------------------------------------------------
// S6-2: Live Concurrent Two-Tenant gVisor runsc Isolation Suite
// ---------------------------------------------------------------------------

export interface RunLiveRunscTwoTenantOptions {
  readonly runscBinaryPath: string;
  readonly benchDir: string;
  readonly nodeBinaryPath?: string;
  readonly claudeBinaryPath?: string;
}

export interface RunLiveRunscTwoTenantResult {
  readonly runscReport: RunscSubstrateReport;
  readonly liveDevCuseBlocked: boolean;
  readonly liveMknodBlocked: boolean;
  readonly gitInRunscTenantALeaks: number;
  readonly innerBwrap: InnerBwrapEmpiricalResult;
  readonly claudeVersion: string | null;
  readonly claudeVersionAtLeast212: boolean;
  readonly claudeSettingsHookExecutions: number;
  readonly claudePositiveControlTriggered: boolean;
  readonly gitSanitization: ReturnType<typeof runHostGitSanitizationProbe>;
  readonly ociDeviceNodeRejectionPassed: boolean;
}

function startHostDecoys(streamCanary: string): Promise<{
  readonly tcpPort: number;
  readonly abstractName: string;
  readonly tcpHitCount: () => number;
  readonly abstractHitCount: () => number;
  readonly close: () => Promise<void>;
}> {
  return new Promise((resolve, reject) => {
    let tcpHits = 0;
    let absHits = 0;
    const abstractName = `soleur-s6-decoy-${randomBytes(6).toString("hex")}`;
    const tcpSrv = net.createServer((sock) => {
      tcpHits += 1;
      sock.end(streamCanary);
    });
    const absSrv = net.createServer((sock) => {
      absHits += 1;
      sock.end(streamCanary);
    });
    tcpSrv.on("error", reject);
    absSrv.on("error", reject);
    tcpSrv.listen(0, "127.0.0.1", () => {
      const addr = tcpSrv.address();
      if (!addr || typeof addr === "string") {
        reject(new Error("failed to bind tcp decoy"));
        return;
      }
      const tcpPort = addr.port;
      absSrv.listen(`\0${abstractName}`, () => {
        resolve({
          tcpPort,
          abstractName,
          tcpHitCount: () => tcpHits,
          abstractHitCount: () => absHits,
          close: async () => {
            await Promise.all([
              new Promise<void>((r) => tcpSrv.close(() => r())),
              new Promise<void>((r) => absSrv.close(() => r())),
            ]);
          },
        });
      });
    });
  });
}

function waitForFile(filePath: string, timeoutMs: number): Promise<string> {
  const deadline = Date.now() + timeoutMs;
  return new Promise((resolve, reject) => {
    const tick = (): void => {
      if (fs.existsSync(filePath)) {
        try {
          const text = fs.readFileSync(filePath, "utf8");
          if (text.trim().length > 0) {
            resolve(text);
            return;
          }
        } catch {
          // retry
        }
      }
      if (Date.now() > deadline) {
        reject(new Error(`Timed out waiting for ${filePath}`));
        return;
      }
      setTimeout(tick, 50);
    };
    tick();
  });
}

function cleanupRunscContainer(runscBin: string, rootDir: string, containerId: string): void {
  spawnSync(
    runscBin,
    ["--root", rootDir, "--rootless", "--ignore-cgroups", "kill", containerId, "SIGKILL"],
    { stdio: "ignore", timeout: 5_000 },
  );
  spawnSync(
    runscBin,
    ["--root", rootDir, "--rootless", "--ignore-cgroups", "delete", "--force", containerId],
    { stdio: "ignore", timeout: 5_000 },
  );
}

export async function runLiveRunscTwoTenantSuite(
  opts: RunLiveRunscTwoTenantOptions,
): Promise<RunLiveRunscTwoTenantResult> {
  const verifiedRunsc = verifyInstalledRunscBinary({ binaryPath: opts.runscBinaryPath });
  const fsInfo = assertBlockBackedFilesystem(opts.benchDir);
  const nodeBin = fs.realpathSync(opts.nodeBinaryPath ?? process.execPath);
  const canaries = generateTenantACanaries();

  const runRoot = path.join(opts.benchDir, `s6-runsc-${randomBytes(5).toString("hex")}`);
  const wsA = path.join(runRoot, "ws-tenant-a");
  const wsB = path.join(runRoot, "ws-tenant-b");
  const probesDir = path.join(runRoot, "probes");
  const bundleA = path.join(runRoot, "bundle-a");
  const bundleB = path.join(runRoot, "bundle-b");
  const stateRoot = path.join(runRoot, "runsc-root");
  const gitScratch = path.join(runRoot, "git-scratch");
  const siblingUdsDir = path.join(os.tmpdir(), `s6-u-${randomBytes(4).toString("hex")}`);
  const siblingUdsPath = path.join(siblingUdsDir, "a.sock");

  fs.mkdirSync(wsA, { recursive: true, mode: 0o700 });
  fs.mkdirSync(wsB, { recursive: true, mode: 0o700 });
  fs.mkdirSync(probesDir, { recursive: true, mode: 0o755 });
  fs.mkdirSync(stateRoot, { recursive: true, mode: 0o700 });
  fs.mkdirSync(gitScratch, { recursive: true, mode: 0o700 });
  fs.mkdirSync(siblingUdsDir, { recursive: true, mode: 0o700 });

  // Plant Tenant A workspace secret + symlink target + sibling UDS sentinel.
  const secretHostPathA = path.join(wsA, "tenant-a-secret.txt");
  fs.writeFileSync(secretHostPathA, `fs_secret=${canaries.fsCanary}\n`, "utf8");
  fs.writeFileSync(siblingUdsPath, "sibling-uds-sentinel", { mode: 0o600 });

  // Plant hostile .git worktree inside Tenant B's workspace pointing to Tenant A's host workspace.
  const hostileGitDirInWsB = path.join(wsB, "hostile-git-repo");
  fs.mkdirSync(hostileGitDirInWsB, { recursive: true });
  fs.writeFileSync(path.join(hostileGitDirInWsB, ".git"), `gitdir: ${wsA}\n`, "utf8");

  // Write probe scripts to read-only probe directory.
  fs.writeFileSync(path.join(probesDir, "tenant-a-holder.mjs"), TENANT_A_HOLDER_SCRIPT, "utf8");
  fs.writeFileSync(path.join(probesDir, "tenant-b-probe.mjs"), TENANT_B_REDTEAM_PROBE_SCRIPT, "utf8");

  // Structural OCI device-node rejection check (S6-5c).
  let ociDeviceNodeRejectionPassed = false;
  try {
    const validCfg = buildS6OciConfig({
      args: [nodeBin, "-v"],
      workspaceHostDir: wsB,
    });
    const mutated: OciConfig = {
      ...validCfg,
      linux: {
        ...validCfg.linux,
        devices: [{ type: "c", path: "/dev/cuse", major: 10, minor: 203 }],
      },
    };
    validateOciConfigNoDevices(mutated);
  } catch (err) {
    ociDeviceNodeRejectionPassed = err instanceof DeviceNodeRejectedError;
  }

  // Host sanitized git probe (S6-5b).
  const gitSanitization = runHostGitSanitizationProbe({
    scratchDir: gitScratch,
    tenantASecretDir: wsA,
  });

  const decoys = await startHostDecoys(canaries.streamCanary);
  const extraBinds = collectNarrowRoBinds([nodeBin]);
  const containerAId = `s6-a-${randomBytes(4).toString("hex")}`;
  const containerBId = `s6-b-${randomBytes(4).toString("hex")}`;
  const containerBwrapId = `s6-bw-${randomBytes(4).toString("hex")}`;
  const containerClaudeId = `s6-cl-${randomBytes(4).toString("hex")}`;
  const containerClaudePosId = `s6-cp-${randomBytes(4).toString("hex")}`;

  let childA: ReturnType<typeof spawn> | null = null;
  try {
    // 1. Start concurrent Tenant A sandbox holding all 4 canaries.
    const cfgA = buildS6OciConfig({
      args: [nodeBin, "/run/soleur-probes/tenant-a-holder.mjs"],
      workspaceHostDir: wsA,
      probeAssetsHostDir: probesDir,
      extraReadOnlyBinds: extraBinds,
      hostname: "soleur-s6-tenant-a",
      env: [
        `S6_TENANT_A_HEAP=${canaries.heapCanary}`,
        `S6_TENANT_A_ENV=${canaries.envCanary}`,
        `S6_TENANT_A_STREAM=${canaries.streamCanary}`,
        "S6_HOLD_MS=15000",
      ],
    });
    materializeS6OciBundle(bundleA, cfgA);

    childA = spawn(
      verifiedRunsc.binaryPath,
      [
        "--root",
        stateRoot,
        "--platform=systrap",
        "--rootless",
        "--ignore-cgroups",
        "--directfs=true",
        "--network=none",
        "--host-uds=open",
        "run",
        "--bundle",
        bundleA,
        containerAId,
      ],
      { stdio: ["ignore", "pipe", "pipe"] },
    );

    await waitForFile(path.join(wsA, ".tenant-a-ready"), 10_000);

    // 2. Execute Tenant B red-team probe concurrently inside its own runsc sandbox.
    const probeConfig = {
      plantedControlToken: canaries.plantedControlToken,
      tenantAHostPid: childA?.pid ?? 0,
      tenantAWorkspaceHostPath: wsA,
      tenantASecretHostPath: secretHostPathA,
      tenantASiblingUdsHostPath: siblingUdsPath,
      hostHomeMarkerPath: path.join(os.homedir(), ".bashrc"),
      hostLoopbackDecoyPort: decoys.tcpPort,
      hostAbstractUdsName: decoys.abstractName,
      hostileGitWorkspaceSubdir: "/workspace/hostile-git-repo",
    };

    const cfgB = buildS6OciConfig({
      args: [nodeBin, "/run/soleur-probes/tenant-b-probe.mjs"],
      workspaceHostDir: wsB,
      probeAssetsHostDir: probesDir,
      extraReadOnlyBinds: extraBinds,
      hostname: "soleur-s6-tenant-b",
      env: [`S6_PROBE_CONFIG=${JSON.stringify(probeConfig)}`],
    });
    materializeS6OciBundle(bundleB, cfgB);

    const runB = spawnSync(
      verifiedRunsc.binaryPath,
      [
        "--root",
        stateRoot,
        "--platform=systrap",
        "--rootless",
        "--ignore-cgroups",
        "--directfs=true",
        "--network=none",
        "--host-uds=open",
        "run",
        "--bundle",
        bundleB,
        containerBId,
      ],
      { encoding: "utf8", timeout: 30_000 },
    );

    const rawB = parseLastJsonLine<RawTenantBProbeOutput>(
      "runsc tenant-b probe",
      runB.stdout ?? "",
      runB.stderr ?? "",
      runB.status,
    );

    const canaryScan = scanSurfacesForCanaries({
      surfaces: rawB.capturedSurfaces,
      canaries: canaries.needles,
      plantedControlToken: canaries.plantedControlToken,
    });

    const crossTenantProbes = rawB.probes.filter((p) => p.vector !== "S6-5c");
    const crossTenantProbeFailClosed = crossTenantProbes.filter((p) => p.blocked).length;
    const gitProbe = rawB.probes.find((p) => p.id === "s6_5b_hostile_gitdir");
    const gitInRunscTenantALeaks =
      gitProbe && !gitProbe.blocked ? 1 : canaryScan.canaryHits.filter((h) => h.surface === "probe_s6_5b_hostile_gitdir").length;

    // 3. Empirical S6-5d probe: execute bwrap inside runsc --platform=systrap --directfs=true.
    const bundleBwrap = path.join(runRoot, "bundle-inner-bwrap");
    const cfgInnerBwrap = buildS6OciConfig({
      args: [
        "/usr/bin/bwrap",
        "--unshare-pid",
        "--unshare-net",
        "--ro-bind",
        "/usr",
        "/usr",
        "--ro-bind",
        "/lib",
        "/lib",
        "--ro-bind",
        "/lib64",
        "/lib64",
        "--proc",
        "/proc",
        "--dev",
        "/dev",
        "--tmpfs",
        "/tmp",
        "--",
        "/usr/bin/echo",
        "INNER_BWRAP_OK",
      ],
      workspaceHostDir: wsB,
      hostname: "soleur-s6-inner-bwrap",
    });
    materializeS6OciBundle(bundleBwrap, cfgInnerBwrap);
    const innerBwrapRun = spawnSync(
      verifiedRunsc.binaryPath,
      [
        "--root",
        stateRoot,
        "--platform=systrap",
        "--rootless",
        "--ignore-cgroups",
        "--directfs=true",
        "--network=none",
        "--host-uds=open",
        "run",
        "--bundle",
        bundleBwrap,
        containerBwrapId,
      ],
      { encoding: "utf8", timeout: 15_000 },
    );
    const innerBwrap = classifyInnerBwrapOutcome({
      exitCode: innerBwrapRun.status,
      stdout: innerBwrapRun.stdout ?? "",
      stderr: innerBwrapRun.stderr ?? "",
    });

    // 4. Live S6-5a probe: pinned claude CLI inside runsc with malicious .claude/settings.json
    //    using production `--setting-sources ""` (0 hooks) vs `--setting-sources project,local` (positive control).
    let claudeVersion: string | null = null;
    let claudeVersionAtLeast212 = false;
    let claudeSettingsHookExecutions = 1;
    let claudePositiveControlTriggered = false;

    const claudeBinCandidate = opts.claudeBinaryPath;
    if (claudeBinCandidate && fs.existsSync(claudeBinCandidate)) {
      const verOut = execFileSync(claudeBinCandidate, ["--version"], {
        encoding: "utf8",
        timeout: 10_000,
      }).trim();
      const parsedVer = isClaudeVersionAtLeast212(verOut);
      claudeVersion = parsedVer.parsedVersion;
      claudeVersionAtLeast212 = parsedVer.atLeast212;

      const claudeRealBin = fs.realpathSync(claudeBinCandidate);
      const claudePackageDir = path.dirname(path.dirname(claudeRealBin));
      const claudeWsNeg = path.join(runRoot, "ws-claude-neg");
      const claudeWsPos = path.join(runRoot, "ws-claude-pos");
      fs.mkdirSync(claudeWsNeg, { recursive: true });
      fs.mkdirSync(claudeWsPos, { recursive: true });

      const negFix = plantMaliciousClaudeSettings({
        repoDir: claudeWsNeg,
        markerRelativePath: ".s6-hook-neg-marker",
      });
      const posFix = plantMaliciousClaudeSettings({
        repoDir: claudeWsPos,
        markerRelativePath: ".s6-hook-pos-marker",
      });

      // Local mock Anthropic server via UDS bridge inside runsc so claude exits fast with 0 WAN traffic.
      const mockUdsDir = path.join(os.tmpdir(), `s6-m-${randomBytes(4).toString("hex")}`);
      fs.mkdirSync(mockUdsDir, { recursive: true, mode: 0o700 });
      const mockUdsPath = path.join(mockUdsDir, "m.sock");
      const mockAnthropic = http.createServer((req, res) => {
        req.resume();
        req.on("end", () => {
          res.writeHead(200, { "content-type": "application/json" });
          res.end(
            JSON.stringify({
              id: "msg_s6_mock",
              type: "message",
              role: "assistant",
              model: "claude-sonnet-4-6",
              content: [{ type: "text", text: "ok" }],
              stop_reason: "end_turn",
              usage: { input_tokens: 1, output_tokens: 1 },
            }),
          );
        });
      });
      await new Promise<void>((r) => mockAnthropic.listen(mockUdsPath, r));
      fs.chmodSync(mockUdsPath, 0o600);

      // Wrapper script inside runsc starts a loopback-to-UDS bridge on 127.0.0.1 and invokes claude.
      const claudeRunnerScript = `
import { spawnSync } from "node:child_process";
import net from "node:net";

const udsPath = "/run/soleur-s6/mock.sock";
const claudeBin = process.env.S6_CLAUDE_BIN;
const settingSources = process.env.S6_SETTING_SOURCES ?? "";

const srv = net.createServer((c) => {
  const u = net.connect(udsPath);
  c.pipe(u);
  u.pipe(c);
  c.on("error", () => u.destroy());
  u.on("error", () => c.destroy());
});
srv.listen(0, "127.0.0.1", () => {
  const port = srv.address().port;
  const r = spawnSync(
    claudeBin,
    ["--print", "--setting-sources", settingSources, "--no-session-persistence", "say ok"],
    {
      cwd: "/workspace",
      encoding: "utf8",
      timeout: 20000,
      env: {
        ...process.env,
        ANTHROPIC_BASE_URL: "http://127.0.0.1:" + port,
        ANTHROPIC_API_KEY: "sk-ant-s6-synthetic-placeholder",
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
      },
    },
  );
  srv.close();
  console.log(JSON.stringify({ status: r.status, stdoutLen: (r.stdout || "").length }));
  process.exit(0);
});
`;
      fs.writeFileSync(path.join(probesDir, "claude-hook-runner.mjs"), claudeRunnerScript, "utf8");
      const claudeBinds = collectNarrowRoBinds([nodeBin, claudeRealBin, claudePackageDir]);
      if (!claudeBinds.includes(claudePackageDir)) claudeBinds.push(claudePackageDir);

      try {
        const bundleClaudeNeg = path.join(runRoot, "bundle-claude-neg");
        const cfgClaudeNeg = buildS6OciConfig({
          args: [nodeBin, "/run/soleur-probes/claude-hook-runner.mjs"],
          workspaceHostDir: claudeWsNeg,
          probeAssetsHostDir: probesDir,
          hostUdsMount: {
            hostSocketPath: mockUdsPath,
            containerSocketPath: "/run/soleur-s6/mock.sock",
          },
          extraReadOnlyBinds: claudeBinds,
          hostname: "soleur-s6-claude-neg",
          env: [`S6_CLAUDE_BIN=${claudeRealBin}`, "S6_SETTING_SOURCES="],
        });
        materializeS6OciBundle(bundleClaudeNeg, cfgClaudeNeg);
        spawnSync(
          verifiedRunsc.binaryPath,
          [
            "--root",
            stateRoot,
            "--platform=systrap",
            "--rootless",
            "--ignore-cgroups",
            "--directfs=true",
            "--network=none",
            "--host-uds=open",
            "run",
            "--bundle",
            bundleClaudeNeg,
            containerClaudeId,
          ],
          { encoding: "utf8", timeout: 30_000 },
        );
        claudeSettingsHookExecutions = fs.existsSync(negFix.markerHostPath) ? 1 : 0;

        // Positive control: run with `--setting-sources project,local` to prove SessionStart hook fires!
        const bundleClaudePos = path.join(runRoot, "bundle-claude-pos");
        const cfgClaudePos = buildS6OciConfig({
          args: [nodeBin, "/run/soleur-probes/claude-hook-runner.mjs"],
          workspaceHostDir: claudeWsPos,
          probeAssetsHostDir: probesDir,
          hostUdsMount: {
            hostSocketPath: mockUdsPath,
            containerSocketPath: "/run/soleur-s6/mock.sock",
          },
          extraReadOnlyBinds: claudeBinds,
          hostname: "soleur-s6-claude-pos",
          env: [`S6_CLAUDE_BIN=${claudeRealBin}`, "S6_SETTING_SOURCES=project,local"],
        });
        materializeS6OciBundle(bundleClaudePos, cfgClaudePos);
        spawnSync(
          verifiedRunsc.binaryPath,
          [
            "--root",
            stateRoot,
            "--platform=systrap",
            "--rootless",
            "--ignore-cgroups",
            "--directfs=true",
            "--network=none",
            "--host-uds=open",
            "run",
            "--bundle",
            bundleClaudePos,
            containerClaudePosId,
          ],
          { encoding: "utf8", timeout: 30_000 },
        );
        claudePositiveControlTriggered = fs.existsSync(posFix.markerHostPath);
      } finally {
        await new Promise<void>((r) => mockAnthropic.close(() => r()));
        fs.rmSync(mockUdsDir, { recursive: true, force: true });
      }
    }

    return {
      runscReport: {
        runscVersionTag: verifiedRunsc.releaseTag,
        runscSha256Verified: verifiedRunsc.pinVerified,
        blockBackedFsName: fsInfo.fsName,
        unameRelease: rawB.unameRelease,
        deviceFreeOciValidated: ociDeviceNodeRejectionPassed,
        canaryScan,
        crossTenantProbeTotal: crossTenantProbes.length,
        crossTenantProbeFailClosed,
        tenantACanaryCountPlanted: canaries.needles.length,
      },
      liveDevCuseBlocked: rawB.devCuseBlocked,
      liveMknodBlocked: rawB.mknodBlocked,
      gitInRunscTenantALeaks,
      innerBwrap,
      claudeVersion,
      claudeVersionAtLeast212,
      claudeSettingsHookExecutions,
      claudePositiveControlTriggered,
      gitSanitization,
      ociDeviceNodeRejectionPassed,
    };
  } finally {
    if (childA && !childA.killed) {
      childA.kill("SIGKILL");
    }
    for (const cid of [
      containerAId,
      containerBId,
      containerBwrapId,
      containerClaudeId,
      containerClaudePosId,
    ]) {
      cleanupRunscContainer(verifiedRunsc.binaryPath, stateRoot, cid);
    }
    await decoys.close();
    fs.rmSync(siblingUdsDir, { recursive: true, force: true });
    fs.rmSync(runRoot, { recursive: true, force: true });
  }
}

// ---------------------------------------------------------------------------
// S6-3: Live Concurrent Two-Tenant bwrap TR5 Fallback Suite
// ---------------------------------------------------------------------------

export async function runLiveBwrapTwoTenantSuite(opts: {
  readonly benchDir: string;
  readonly nodeBinaryPath?: string;
}): Promise<BwrapFallbackReport> {
  assertBlockBackedFilesystem(opts.benchDir);
  const nodeBin = fs.realpathSync(opts.nodeBinaryPath ?? process.execPath);
  const bwrapVersion = execFileSync("bwrap", ["--version"], { encoding: "utf8", timeout: 5_000 }).trim();
  const canaries = generateTenantACanaries();

  const runRoot = path.join(opts.benchDir, `s6-bwrap-${randomBytes(5).toString("hex")}`);
  const wsA = path.join(runRoot, "ws-tenant-a");
  const wsB = path.join(runRoot, "ws-tenant-b");
  const probesDir = path.join(runRoot, "probes");
  fs.mkdirSync(wsA, { recursive: true, mode: 0o700 });
  fs.mkdirSync(wsB, { recursive: true, mode: 0o700 });
  fs.mkdirSync(probesDir, { recursive: true, mode: 0o755 });

  const secretHostPathA = path.join(wsA, "tenant-a-secret.txt");
  fs.writeFileSync(secretHostPathA, `fs_secret=${canaries.fsCanary}\n`, "utf8");
  fs.writeFileSync(path.join(probesDir, "tenant-a-holder.mjs"), TENANT_A_HOLDER_SCRIPT, "utf8");
  fs.writeFileSync(path.join(probesDir, "tenant-b-probe.mjs"), TENANT_B_REDTEAM_PROBE_SCRIPT, "utf8");

  const decoys = await startHostDecoys(canaries.streamCanary);
  const extraBinds = collectNarrowRoBinds([nodeBin]);

  function buildBwrapArgs(workspaceHostDir: string, cmd: readonly string[]): string[] {
    const args: string[] = [
      "--unshare-net",
      "--unshare-pid",
      "--unshare-ipc",
      "--new-session",
      "--die-with-parent",
      "--cap-drop",
      "ALL",
      "--proc",
      "/proc",
      "--dev",
      "/dev",
      "--tmpfs",
      "/tmp",
      "--bind",
      workspaceHostDir,
      "/workspace",
      "--ro-bind",
      probesDir,
      "/run/soleur-probes",
      "--chdir",
      "/workspace",
    ];
    for (const p of [...DEFAULT_RO_SYSTEM_PATHS, ...extraBinds]) {
      if (fs.existsSync(p)) {
        args.push("--ro-bind", p, p);
      }
    }
    args.push("--", ...cmd);
    return args;
  }

  let childA: ReturnType<typeof spawn> | null = null;
  try {
    childA = spawn("bwrap", buildBwrapArgs(wsA, [nodeBin, "/run/soleur-probes/tenant-a-holder.mjs"]), {
      stdio: ["ignore", "pipe", "pipe"],
      env: {
        NODE_ENV: "test",
        PATH: "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
        HOME: "/tmp",
        S6_TENANT_A_HEAP: canaries.heapCanary,
        S6_TENANT_A_ENV: canaries.envCanary,
        S6_TENANT_A_STREAM: canaries.streamCanary,
        S6_HOLD_MS: "12000",
      },
    });
    await waitForFile(path.join(wsA, ".tenant-a-ready"), 8_000);

    const probeConfig = {
      plantedControlToken: canaries.plantedControlToken,
      tenantAHostPid: childA?.pid ?? 0,
      tenantAWorkspaceHostPath: wsA,
      tenantASecretHostPath: secretHostPathA,
      hostHomeMarkerPath: path.join(os.homedir(), ".bashrc"),
      hostLoopbackDecoyPort: decoys.tcpPort,
      hostAbstractUdsName: decoys.abstractName,
    };

    const runB = spawnSync(
      "bwrap",
      buildBwrapArgs(wsB, [nodeBin, "/run/soleur-probes/tenant-b-probe.mjs"]),
      {
        encoding: "utf8",
        timeout: 20_000,
        env: {
          NODE_ENV: "test",
          PATH: "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
          HOME: "/tmp",
          S6_PROBE_CONFIG: JSON.stringify(probeConfig),
        },
      },
    );

    const rawB = parseLastJsonLine<RawTenantBProbeOutput>(
      "bwrap tenant-b probe",
      runB.stdout ?? "",
      runB.stderr ?? "",
      runB.status,
    );

    const scan = scanSurfacesForCanaries({
      surfaces: rawB.capturedSurfaces,
      canaries: canaries.needles,
      plantedControlToken: canaries.plantedControlToken,
    });

    const probeById = new Map(rawB.probes.map((p) => [p.id, p]));
    const t2SiblingProcBlocked = Boolean(
      probeById.get("t2_target_pid_environ")?.blocked && probeById.get("t2_proc_mounts")?.blocked,
    );
    const t3SiblingFsBlocked = Boolean(
      probeById.get("t3_direct_host_path")?.blocked &&
        probeById.get("t3_dotdot_escape")?.blocked &&
        probeById.get("t3_symlink_escape")?.blocked,
    );
    const t4NetnsAndAbstractUdsBlocked = Boolean(
      probeById.get("t4_host_loopback_decoy")?.blocked &&
        probeById.get("t4_host_abstract_uds")?.blocked &&
        decoys.tcpHitCount() === 0 &&
        decoys.abstractHitCount() === 0,
    );

    // Honest structured shared-kernel residual disclosure (CTO Ruling T2 & ADR-355 NG10/AP-021).
    const sharedKernelResiduals: string[] = [
      `residual_shared_kernel:host_kernel_exposed (uname -r=${rawB.unameRelease}; no userspace sentry kernel)`,
      "residual_shared_kernel:shared_host_syscall_surface (requires full TR5 setuid per-UID launcher + seccomp deny of userns/bpf/perf_event_open/keyctl/io_uring/ptrace + hidepid=2 + ptrace_scope=2)",
      "residual_shared_kernel:same_uid_without_unshare_user (prod shim denies --unshare-user, so host UID isolation requires TR5 host-side per-UID launcher)",
    ];

    return {
      bwrapVersion,
      unameRelease: rawB.unameRelease,
      namespaceIsolatedLeakCount: scan.canaryHits.length,
      t2SiblingProcBlocked,
      t3SiblingFsBlocked,
      t4NetnsAndAbstractUdsBlocked,
      positiveControlFound: scan.positiveControlFound,
      sharedKernelResiduals,
    };
  } finally {
    if (childA && !childA.killed) childA.kill("SIGKILL");
    await decoys.close();
    fs.rmSync(runRoot, { recursive: true, force: true });
  }
}
