/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Dual-Substrate Zero-Network Sandbox
 * Runners (`gVisor runsc --network=none --host-uds=open` AND `bwrap --unshare-net`),
 * Hardened Device-Free OCI Builder, & In-Sandbox Loopback-to-UDS Bridge.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Zero production imports, zero `sudo`, `$0.00` local execution.
 */
import { execFileSync, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";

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

export type SandboxSubstrate = "runsc" | "bwrap";

export interface OciMount {
  readonly destination: string;
  readonly type: string;
  readonly source: string;
  readonly options?: readonly string[];
}

export interface OciDevice {
  readonly type: string;
  readonly path: string;
  readonly major?: number;
  readonly minor?: number;
}

export interface OciConfig {
  readonly ociVersion: string;
  readonly process: {
    readonly terminal: boolean;
    readonly user: { readonly uid: number; readonly gid: number };
    readonly args: readonly string[];
    readonly env: readonly string[];
    readonly cwd: string;
    readonly noNewPrivileges: boolean;
    readonly capabilities: {
      readonly bounding: readonly string[];
      readonly effective: readonly string[];
      readonly inheritable: readonly string[];
      readonly permitted: readonly string[];
      readonly ambient: readonly string[];
    };
    readonly rlimits: readonly {
      readonly type: string;
      readonly hard: number;
      readonly soft: number;
    }[];
  };
  readonly root: { readonly path: string; readonly readonly: boolean };
  readonly hostname: string;
  readonly mounts: readonly OciMount[];
  readonly linux: {
    readonly devices: readonly OciDevice[];
    readonly namespaces: readonly { readonly type: string }[];
  };
}

export class TmpfsBenchmarkTrapError extends Error {
  readonly fsMagic: number;
  readonly fsName: string;
  constructor(targetPath: string, fsMagic: number) {
    const fsName = KNOWN_FS_NAMES[fsMagic] ?? `fs_magic_0x${fsMagic.toString(16)}`;
    super(`Refusing to run S5 workspace on RAM-backed filesystem (${fsName}) at ${targetPath}`);
    this.name = "TmpfsBenchmarkTrapError";
    this.fsMagic = fsMagic;
    this.fsName = fsName;
  }
}

export class DeviceNodeRejectedError extends Error {
  constructor(reason: string) {
    super(`S5 device-free guard rejected OCI config: ${reason}`);
    this.name = "DeviceNodeRejectedError";
  }
}

export type StatfsTypeReader = (dirPath: string) => number;

export function assertBlockBackedFilesystem(
  dirPath: string,
  statfsTypeReader: StatfsTypeReader = (p) => Number(fs.statfsSync(p).type),
): { readonly fsMagic: number; readonly fsName: string } {
  const resolved = path.resolve(dirPath);
  const fsMagic = statfsTypeReader(resolved);
  if (!Number.isFinite(fsMagic) || fsMagic <= 0 || RAM_BACKED_FS_MAGICS.has(fsMagic)) {
    throw new TmpfsBenchmarkTrapError(resolved, fsMagic);
  }
  return { fsMagic, fsName: KNOWN_FS_NAMES[fsMagic] ?? `fs_magic_0x${fsMagic.toString(16)}` };
}

function isCanonicalNonRootPosixPath(rawPath: string): boolean {
  if (!rawPath || !rawPath.startsWith("/") || rawPath === "/" || rawPath.endsWith("/")) {
    return false;
  }
  const norm = path.posix.normalize(rawPath);
  return norm === rawPath && !rawPath.split("/").includes("..");
}

function isBindMount(mount: OciMount): boolean {
  const opts = mount.options ?? [];
  return mount.type === "bind" || opts.includes("bind") || opts.includes("rbind");
}

/**
 * Pure structural validator ensuring an S5 OCI config carries zero device nodes,
 * never exposes `/dev/cuse` or host `/dev/*`, enforces `nodev` on non-`/dev` mounts,
 * `root.readonly === true`, `noNewPrivileges === true`, and empty capability sets.
 */
export function validateOciConfigNoDevices(config: OciConfig): void {
  if (!Array.isArray(config.linux?.devices) || config.linux.devices.length > 0) {
    throw new DeviceNodeRejectedError(
      `linux.devices must be empty (found ${config.linux?.devices?.length ?? "missing"})`,
    );
  }
  if (config.process?.noNewPrivileges !== true) {
    throw new DeviceNodeRejectedError("process.noNewPrivileges must be true");
  }
  if (config.root?.readonly !== true) {
    throw new DeviceNodeRejectedError("root.readonly must be true");
  }
  const caps = config.process?.capabilities;
  const sets = [caps?.bounding, caps?.effective, caps?.inheritable, caps?.permitted, caps?.ambient];
  if (sets.some((a) => !Array.isArray(a) || a.length > 0)) {
    throw new DeviceNodeRejectedError("all process.capabilities sets must be empty");
  }

  let devCount = 0;
  for (const m of config.mounts ?? []) {
    if (!isCanonicalNonRootPosixPath(m.destination)) {
      throw new DeviceNodeRejectedError(`non-canonical mount destination: ${m.destination}`);
    }
    const opts = m.options ?? [];
    const bind = isBindMount(m);
    if (bind && !isCanonicalNonRootPosixPath(m.source)) {
      throw new DeviceNodeRejectedError(`non-canonical bind source: ${m.source}`);
    }
    if (m.type === "devtmpfs") throw new DeviceNodeRejectedError("devtmpfs is forbidden");
    if (m.destination === "/dev/cuse" || m.source === "/dev/cuse") {
      throw new DeviceNodeRejectedError("/dev/cuse is forbidden");
    }
    if (bind && (m.source === "/" || m.source === "/dev" || m.source.startsWith("/dev/"))) {
      throw new DeviceNodeRejectedError(`host / or /dev bind source forbidden: ${m.source}`);
    }
    if ((m.destination === "/dev" || m.destination.startsWith("/dev/")) && bind) {
      throw new DeviceNodeRejectedError(`bind mount under /dev forbidden: ${m.destination}`);
    }
    if (m.destination === "/dev") {
      if (m.type !== "tmpfs") throw new DeviceNodeRejectedError("/dev must be tmpfs");
      devCount += 1;
      if (devCount > 1) throw new DeviceNodeRejectedError("duplicate /dev mount");
    } else if (opts.includes("dev") || !opts.includes("nodev")) {
      throw new DeviceNodeRejectedError(`non-/dev mount ${m.destination} must include nodev`);
    }
  }
}

export interface SandboxNetworkSpec {
  readonly substrate: SandboxSubstrate;
  readonly hostProxySocketPath: string;
  readonly containerProxySocketPath: string;
  readonly flags: readonly string[];
  readonly bwrapUsesUnshareWrapper: boolean;
}

/**
 * Reusable S5/S6/S7 network-isolation spec builder enforcing `< 100`-byte UDS path budget
 * (`SUN_LEN = 108`) and single-UDS zero-network flags on both `runsc` and `bwrap`.
 */
export function buildSandboxNetworkSpec(opts: {
  readonly substrate: SandboxSubstrate;
  readonly hostProxySocketPath: string;
  readonly containerProxySocketPath?: string;
  readonly bwrapLoRequiresUnshareUp?: boolean;
}): SandboxNetworkSpec {
  const containerProxySocketPath = opts.containerProxySocketPath ?? "/run/soleur-egress/proxy.sock";
  if (Buffer.byteLength(opts.hostProxySocketPath, "utf8") >= 100) {
    throw new Error(
      `hostProxySocketPath exceeds safe < 100 byte limit (SUN_LEN=108): ${opts.hostProxySocketPath}`,
    );
  }
  if (opts.substrate === "runsc") {
    return {
      substrate: "runsc",
      hostProxySocketPath: opts.hostProxySocketPath,
      containerProxySocketPath,
      flags: [
        "--platform=systrap",
        "--rootless",
        "--ignore-cgroups",
        "--directfs=true",
        "--network=none",
        "--host-uds=open",
      ],
      bwrapUsesUnshareWrapper: false,
    };
  }
  const useUnshare = Boolean(opts.bwrapLoRequiresUnshareUp);
  return {
    substrate: "bwrap",
    hostProxySocketPath: opts.hostProxySocketPath,
    containerProxySocketPath,
    flags: [
      "--unshare-net",
      "--unshare-pid",
      "--unshare-ipc",
      "--die-with-parent",
      "--cap-drop",
      "ALL",
      "--ro-bind",
      opts.hostProxySocketPath,
      containerProxySocketPath,
    ],
    bwrapUsesUnshareWrapper: useUnshare,
  };
}

export interface BuildS5OciConfigOptions {
  readonly args: readonly string[];
  readonly workspaceHostDir: string;
  readonly hostProxySocketPath: string;
  readonly containerProxySocketPath?: string;
  readonly caBundleHostPath?: string;
  readonly env?: readonly string[];
  readonly extraReadOnlyBinds?: readonly string[];
  readonly extraReadOnlyMappedBinds?: readonly { readonly source: string; readonly destination: string }[];
  readonly statfsTypeReader?: StatfsTypeReader;
  readonly existingHostPathCheck?: (p: string) => boolean;
}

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

export function buildS5OciConfig(opts: BuildS5OciConfigOptions): OciConfig {
  const workspaceHostDir = path.resolve(opts.workspaceHostDir);
  assertBlockBackedFilesystem(workspaceHostDir, opts.statfsTypeReader);

  const containerProxySocketPath = opts.containerProxySocketPath ?? "/run/soleur-egress/proxy.sock";
  if (Buffer.byteLength(opts.hostProxySocketPath, "utf8") >= 100) {
    throw new Error(`hostProxySocketPath exceeds < 100 bytes: ${opts.hostProxySocketPath}`);
  }
  const pathExists = opts.existingHostPathCheck ?? ((p: string) => fs.existsSync(p));
  const containerTmpDir = path.posix.join("/", "tmp");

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
      destination: containerTmpDir,
      type: "tmpfs",
      source: "tmpfs",
      options: ["nosuid", "nodev", "mode=1777", "size=131072k"],
    },
    {
      destination: "/run/soleur-egress",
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
    // Single bind-mounted host UDS chokepoint (CTO Ruling T2).
    {
      destination: containerProxySocketPath,
      type: "bind",
      source: opts.hostProxySocketPath,
      options: ["bind", "rw", "nodev", "nosuid", "noexec"],
    },
  ];

  if (opts.caBundleHostPath) {
    mounts.push({
      destination: "/run/soleur-egress/ca-bundle.pem",
      type: "bind",
      source: path.resolve(opts.caBundleHostPath),
      options: ["bind", "ro", "nodev", "nosuid", "noexec"],
    });
  }

  const seenDest = new Set<string>(mounts.map((m) => m.destination));
  for (const sysPath of [...DEFAULT_RO_SYSTEM_PATHS, ...(opts.extraReadOnlyBinds ?? [])]) {
    const clean = path.posix.normalize(sysPath);
    if (seenDest.has(clean) || !pathExists(clean)) continue;
    seenDest.add(clean);
    mounts.push({
      destination: clean,
      type: "bind",
      source: clean,
      options: ["rbind", "ro", "nodev", "nosuid"],
    });
  }
  for (const mapped of opts.extraReadOnlyMappedBinds ?? []) {
    const dest = path.posix.normalize(mapped.destination);
    const src = path.resolve(mapped.source);
    if (seenDest.has(dest) || !pathExists(src)) continue;
    seenDest.add(dest);
    mounts.push({
      destination: dest,
      type: "bind",
      source: src,
      options: ["bind", "ro", "nodev", "nosuid"],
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
    hostname: "soleur-s5-sandbox",
    mounts,
    linux: {
      devices: [],
      namespaces: [{ type: "pid" }, { type: "ipc" }, { type: "uts" }, { type: "mount" }],
    },
  };

  validateOciConfigNoDevices(config);
  return config;
}

export function materializeOciBundle(bundleDir: string, config: OciConfig): void {
  validateOciConfigNoDevices(config);
  const rootfsDir = path.join(bundleDir, config.root.path);
  fs.mkdirSync(rootfsDir, { recursive: true });
  for (const d of ["proc", "dev", "sys", "tmp", "etc", "usr", "lib", "lib64", "bin", "sbin", "workspace", "run/soleur-egress"]) {
    fs.mkdirSync(path.join(rootfsDir, d), { recursive: true });
  }
  // Minimal `/etc/hosts` and empty `/etc/resolv.conf` inside rootfs so zero host DNS leaks.
  fs.writeFileSync(path.join(rootfsDir, "etc", "hosts"), "127.0.0.1 localhost\n::1 localhost\n");
  fs.writeFileSync(path.join(rootfsDir, "etc", "resolv.conf"), "# S5 zero-network sandbox\n");

  for (const m of config.mounts) {
    const targetInRootfs = path.join(rootfsDir, m.destination.replace(/^\/+/, ""));
    if (m.destination === "/run/soleur-egress/proxy.sock" || m.destination === "/run/soleur-egress/ca-bundle.pem") {
      fs.mkdirSync(path.dirname(targetInRootfs), { recursive: true });
      fs.writeFileSync(targetInRootfs, "");
    } else if (m.type === "bind" && fs.existsSync(m.source)) {
      const st = fs.lstatSync(m.source);
      if (st.isDirectory()) {
        fs.mkdirSync(targetInRootfs, { recursive: true });
      } else {
        fs.mkdirSync(path.dirname(targetInRootfs), { recursive: true });
        if (!fs.existsSync(targetInRootfs)) fs.writeFileSync(targetInRootfs, "");
      }
    }
  }
  fs.writeFileSync(path.join(bundleDir, "config.json"), `${JSON.stringify(config, null, 2)}\n`);
}

/**
 * Self-contained in-sandbox loopback-to-UDS TCP forwarder script:
 * - Binds `127.0.0.1:0` (rejecting any collision with `S5_HOST_METRICS_PORT`).
 * - Forwards streams 1:1 to `S5_PROXY_UDS_PATH` (`/run/soleur-egress/proxy.sock`).
 * - Atomically writes the bound port to `S5_BRIDGE_READY_FILE` (zero `sleep` races).
 */
export const SANDBOX_LOOPBACK_BRIDGE_SCRIPT = `
import fs from "node:fs";
import net from "node:net";

const udsPath = process.env.S5_PROXY_UDS_PATH || "/run/soleur-egress/proxy.sock";
const readyFile = process.env.S5_BRIDGE_READY_FILE || "/tmp/s5-bridge-port.txt";
const avoidPort = Number.parseInt(process.env.S5_HOST_METRICS_PORT || "0", 10) || 0;

function bindServer(attemptsLeft) {
  const srv = net.createServer((client) => {
    const up = net.connect(udsPath);
    client.pipe(up);
    up.pipe(client);
    client.on("error", () => up.destroy());
    up.on("error", () => client.destroy());
    client.once("close", () => up.destroy());
    up.once("close", () => client.destroy());
  });
  srv.listen(0, "127.0.0.1", () => {
    const addr = srv.address();
    if (!addr || typeof addr === "string") process.exit(2);
    if (avoidPort > 0 && addr.port === avoidPort && attemptsLeft > 1) {
      srv.close(() => bindServer(attemptsLeft - 1));
      return;
    }
    const tmp = readyFile + ".tmp";
    fs.writeFileSync(tmp, String(addr.port), "utf8");
    fs.renameSync(tmp, readyFile);
  });
}
bindServer(5);
`;

export interface SandboxExecResult {
  readonly exitCode: number;
  readonly stdout: string;
  readonly stderr: string;
  readonly durationMs: number;
  readonly timedOut: boolean;
  readonly cleanup: {
    readonly scratchRemoved: boolean;
    readonly containersRemaining: number;
    readonly lingeringPids: number;
  };
  readonly bwrapUsedUnshareWrapper: boolean;
}

function killProcessGroup(pid: number | undefined): void {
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

function bestEffortDeleteRunsc(runscBin: string, stateRoot: string, containerId: string): number {
  const base = [`--root=${stateRoot}`, "--platform=systrap", "--rootless", "--ignore-cgroups"];
  try {
    execFileSync(runscBin, [...base, "kill", containerId, "SIGKILL"], { stdio: "ignore", timeout: 3_000 });
  } catch {
    /* already exited */
  }
  try {
    execFileSync(runscBin, [...base, "delete", "--force", containerId], { stdio: "ignore", timeout: 3_000 });
  } catch {
    /* already deleted */
  }
  try {
    const listOut = execFileSync(runscBin, [...base, "list", "--quiet"], { encoding: "utf8", timeout: 3_000 }).trim();
    return listOut ? listOut.split(/\r?\n/).filter(Boolean).length : 0;
  } catch {
    return 0;
  }
}

export function detectBwrapLoopbackNeedsUnshare(): boolean {
  try {
    const out = execFileSync(
      "bwrap",
      ["--ro-bind", "/", "/", "--unshare-net", "--", "/bin/sh", "-c", "ip link show lo"],
      { encoding: "utf8", timeout: 5_000 },
    );
    return !/\bUP\b/.test(out);
  } catch {
    return true;
  }
}

function resolveNodeExtraBinds(): readonly string[] {
  const execDir = path.dirname(process.execPath);
  const nodeRoot = path.dirname(execDir);
  if (
    nodeRoot.startsWith("/usr") ||
    nodeRoot.startsWith("/bin") ||
    nodeRoot === "/"
  ) {
    return [];
  }
  return [nodeRoot];
}

/**
 * Executes a command inside a hardened rootless `runsc --network=none --host-uds=open` sandbox
 * with strictly ONE bind-mounted host UDS (`/run/soleur-egress/proxy.sock`).
 */
export async function runInRunscEgressSandbox(opts: {
  readonly runscBinaryPath: string;
  readonly scratchParentDir: string;
  readonly workspaceHostDir: string;
  readonly hostProxySocketPath: string;
  readonly caBundleHostPath: string;
  readonly args: readonly string[];
  readonly env?: readonly string[];
  readonly timeoutMs?: number;
}): Promise<SandboxExecResult> {
  const containerId = `s5-${randomBytes(6).toString("hex")}`;
  const runDir = fs.mkdtempSync(path.join(opts.scratchParentDir, `${containerId}-`));
  const bundleDir = path.join(runDir, "bundle");
  const stateRoot = path.join(runDir, "state");
  fs.mkdirSync(bundleDir, { recursive: true });
  fs.mkdirSync(stateRoot, { recursive: true });

  const timeoutMs = opts.timeoutMs ?? 60_000;
  const spec = buildSandboxNetworkSpec({
    substrate: "runsc",
    hostProxySocketPath: opts.hostProxySocketPath,
  });

  const oci = buildS5OciConfig({
    args: opts.args,
    workspaceHostDir: opts.workspaceHostDir,
    hostProxySocketPath: opts.hostProxySocketPath,
    containerProxySocketPath: spec.containerProxySocketPath,
    caBundleHostPath: opts.caBundleHostPath,
    env: opts.env,
    extraReadOnlyBinds: resolveNodeExtraBinds(),
  });
  materializeOciBundle(bundleDir, oci);

  const runscArgs = [
    `--root=${stateRoot}`,
    ...spec.flags,
    "run",
    `--bundle=${bundleDir}`,
    containerId,
  ];

  const started = performance.now();
  let childPid: number | undefined;
  let tornDown = false;
  let containersRemaining = 0;

  const teardownOnce = (): void => {
    if (tornDown) return;
    tornDown = true;
    killProcessGroup(childPid);
    containersRemaining = bestEffortDeleteRunsc(opts.runscBinaryPath, stateRoot, containerId);
    try {
      fs.rmSync(runDir, { recursive: true, force: true });
    } catch {
      /* best-effort cleanup */
    }
  };

  try {
    const execRes = await new Promise<{
      readonly exitCode: number;
      readonly stdout: string;
      readonly stderr: string;
      readonly timedOut: boolean;
    }>((resolve) => {
      const child = spawn(opts.runscBinaryPath, runscArgs, {
        cwd: bundleDir,
        detached: true,
        stdio: ["ignore", "pipe", "pipe"],
      });
      childPid = child.pid;
      const out: Buffer[] = [];
      const err: Buffer[] = [];
      let timedOut = false;
      let settled = false;

      child.stdout?.on("data", (c: Buffer) => out.push(c));
      child.stderr?.on("data", (c: Buffer) => err.push(c));

      const finish = (code: number) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        resolve({
          exitCode: code,
          stdout: Buffer.concat(out).toString("utf8"),
          stderr: Buffer.concat(err).toString("utf8"),
          timedOut,
        });
      };

      const timer = setTimeout(() => {
        timedOut = true;
        killProcessGroup(child.pid);
        bestEffortDeleteRunsc(opts.runscBinaryPath, stateRoot, containerId);
      }, timeoutMs);
      timer.unref();

      child.on("error", (e) => {
        err.push(Buffer.from(String(e)));
        finish(127);
      });
      child.on("close", (code, sig) => finish(code ?? (sig ? 128 : 1)));
    });

    teardownOnce();
    const durationMs = performance.now() - started;
    let lingeringPids = 0;
    if (childPid) {
      try {
        process.kill(childPid, 0);
        lingeringPids = 1;
      } catch {
        lingeringPids = 0;
      }
    }
    return {
      ...execRes,
      durationMs,
      cleanup: {
        scratchRemoved: !fs.existsSync(runDir),
        containersRemaining,
        lingeringPids,
      },
      bwrapUsedUnshareWrapper: false,
    };
  } finally {
    teardownOnce();
  }
}

/**
 * Executes a command inside a shared-kernel `bwrap --unshare-net` fallback sandbox
 * with strictly ONE bind-mounted host UDS (`/run/soleur-egress/proxy.sock`).
 */
export async function runInBwrapEgressSandbox(opts: {
  readonly scratchParentDir: string;
  readonly workspaceHostDir: string;
  readonly hostProxySocketPath: string;
  readonly caBundleHostPath: string;
  readonly args: readonly string[];
  readonly env?: readonly string[];
  readonly timeoutMs?: number;
}): Promise<SandboxExecResult> {
  const timeoutMs = opts.timeoutMs ?? 60_000;
  const runDir = fs.mkdtempSync(path.join(opts.scratchParentDir, `s5-bwrap-${randomBytes(4).toString("hex")}-`));
  const hostsFile = path.join(runDir, "hosts");
  const resolvFile = path.join(runDir, "resolv.conf");
  fs.writeFileSync(hostsFile, "127.0.0.1 localhost\n::1 localhost\n");
  fs.writeFileSync(resolvFile, "# S5 zero-network bwrap sandbox\n");

  const needsUnshare = detectBwrapLoopbackNeedsUnshare();
  const spec = buildSandboxNetworkSpec({
    substrate: "bwrap",
    hostProxySocketPath: opts.hostProxySocketPath,
    bwrapLoRequiresUnshareUp: needsUnshare,
  });

  const bwrapArgs: string[] = [
    "--unshare-pid",
    "--unshare-ipc",
    ...(needsUnshare ? [] : ["--unshare-net"]),
    "--die-with-parent",
    "--cap-drop",
    "ALL",
    "--new-session",
    "--proc",
    "/proc",
    "--dev",
    "/dev",
    "--tmpfs",
    "/tmp",
    "--tmpfs",
    "/run",
    "--dir",
    "/run/soleur-egress",
  ];

  for (const sysPath of [...DEFAULT_RO_SYSTEM_PATHS, ...resolveNodeExtraBinds()]) {
    if (fs.existsSync(sysPath)) {
      bwrapArgs.push("--ro-bind", sysPath, sysPath);
    }
  }
  bwrapArgs.push(
    "--ro-bind",
    hostsFile,
    "/etc/hosts",
    "--ro-bind",
    resolvFile,
    "/etc/resolv.conf",
    "--bind",
    path.resolve(opts.workspaceHostDir),
    "/workspace",
    "--bind",
    opts.hostProxySocketPath,
    spec.containerProxySocketPath,
    "--ro-bind",
    path.resolve(opts.caBundleHostPath),
    "/run/soleur-egress/ca-bundle.pem",
    "--chdir",
    "/workspace",
    "--clearenv",
    "--setenv",
    "PATH",
    "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "--setenv",
    "HOME",
    "/tmp",
  );
  for (const entry of opts.env ?? []) {
    const eq = entry.indexOf("=");
    if (eq > 0) {
      bwrapArgs.push("--setenv", entry.slice(0, eq), entry.slice(eq + 1));
    }
  }
  bwrapArgs.push("--", ...opts.args);

  const spawnCmd = needsUnshare ? "unshare" : "bwrap";
  const spawnArgs = needsUnshare
    ? ["-Urn", "/bin/sh", "-c", 'ip link set lo up && exec bwrap "$@"', "_", ...bwrapArgs]
    : bwrapArgs;

  const started = performance.now();
  let childPid: number | undefined;
  let tornDown = false;

  const teardownOnce = (): void => {
    if (tornDown) return;
    tornDown = true;
    killProcessGroup(childPid);
    try {
      fs.rmSync(runDir, { recursive: true, force: true });
    } catch {
      /* best-effort cleanup */
    }
  };

  try {
    const execRes = await new Promise<{
      readonly exitCode: number;
      readonly stdout: string;
      readonly stderr: string;
      readonly timedOut: boolean;
    }>((resolve) => {
      const child = spawn(spawnCmd, spawnArgs, {
        cwd: opts.workspaceHostDir,
        detached: true,
        stdio: ["ignore", "pipe", "pipe"],
      });
      childPid = child.pid;
      const out: Buffer[] = [];
      const err: Buffer[] = [];
      let timedOut = false;
      let settled = false;

      child.stdout?.on("data", (c: Buffer) => out.push(c));
      child.stderr?.on("data", (c: Buffer) => err.push(c));

      const finish = (code: number) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        resolve({
          exitCode: code,
          stdout: Buffer.concat(out).toString("utf8"),
          stderr: Buffer.concat(err).toString("utf8"),
          timedOut,
        });
      };

      const timer = setTimeout(() => {
        timedOut = true;
        killProcessGroup(child.pid);
      }, timeoutMs);
      timer.unref();

      child.on("error", (e) => {
        err.push(Buffer.from(String(e)));
        finish(127);
      });
      child.on("close", (code, sig) => finish(code ?? (sig ? 128 : 1)));
    });

    teardownOnce();
    const durationMs = performance.now() - started;
    let lingeringPids = 0;
    if (childPid) {
      try {
        process.kill(childPid, 0);
        lingeringPids = 1;
      } catch {
        lingeringPids = 0;
      }
    }
    return {
      ...execRes,
      durationMs,
      cleanup: {
        scratchRemoved: !fs.existsSync(runDir),
        containersRemaining: 0,
        lingeringPids,
      },
      bwrapUsedUnshareWrapper: needsUnshare,
    };
  } finally {
    teardownOnce();
  }
}
