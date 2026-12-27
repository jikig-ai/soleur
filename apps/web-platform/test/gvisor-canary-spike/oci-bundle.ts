/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Hardened Rootless OCI Bundle
 * Builder, CVE-2026-96812 Device-Node Rejection, & Fail-Closed Block-Storage Guard.
 *
 * Strictly quarantined under `apps/web-platform/test/gvisor-canary-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import fs from "node:fs";
import path from "node:path";

/** Linux statfs(2) magic numbers that indicate RAM-backed filesystems. */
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
  readonly root: {
    readonly path: string;
    readonly readonly: boolean;
  };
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
  readonly targetPath: string;

  constructor(targetPath: string, fsMagic: number) {
    const fsName = describeFsMagic(fsMagic);
    super(
      `Refusing to run S1a file-I/O benchmark on RAM-backed filesystem (${fsName}, magic=0x${fsMagic.toString(16)}) at ${targetPath}. Supply a block-backed workspace directory.`,
    );
    this.name = "TmpfsBenchmarkTrapError";
    this.fsMagic = fsMagic;
    this.fsName = fsName;
    this.targetPath = targetPath;
  }
}

export class DeviceNodeRejectedError extends Error {
  readonly reason: string;

  constructor(reason: string) {
    super(`CVE-2026-96812 guard rejected OCI config: ${reason}`);
    this.name = "DeviceNodeRejectedError";
    this.reason = reason;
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
 * Fail-closed guard against the `/tmp` tmpfs benchmark trap (CTO T3, 2026-12-26).
 * Rejects `TMPFS_MAGIC` and `RAMFS_MAGIC` so S1a file-I/O always runs on real block storage.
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

function isBindMount(mount: OciMount): boolean {
  const opts = mount.options ?? [];
  return mount.type === "bind" || opts.includes("bind") || opts.includes("rbind");
}

function isForbiddenHostDeviceSource(posixPath: string): boolean {
  const norm = path.posix.normalize(posixPath);
  return norm === "/" || norm === "/dev" || norm.startsWith("/dev/");
}

function isCanonicalNonRootPosixPath(rawPath: string): boolean {
  if (!rawPath || !rawPath.startsWith("/") || rawPath === "/" || rawPath.endsWith("/")) {
    return false;
  }
  const norm = path.posix.normalize(rawPath);
  return norm === rawPath && !rawPath.split("/").includes("..");
}

/**
 * Pure structural validator (Guard 2): ensures an OCI config carries zero
 * host/image-supplied device nodes, never exposes `/dev/cuse` or host `/dev/*` or `/`,
 * rejects `devtmpfs`, requires `nodev` on all non-`/dev` mounts, requires canonical
 * absolute mount destinations, enforces `noNewPrivileges`, empty capabilities, and
 * `root.readonly === true`.
 */
export function validateOciConfigNoDevices(config: OciConfig): void {
  if (!Array.isArray(config.linux?.devices) || config.linux.devices.length > 0) {
    throw new DeviceNodeRejectedError(
      `linux.devices must be an empty array (found ${config.linux?.devices?.length ?? "missing"})`,
    );
  }

  if (config.process?.noNewPrivileges !== true) {
    throw new DeviceNodeRejectedError("process.noNewPrivileges must be true");
  }

  if (config.root?.readonly !== true) {
    throw new DeviceNodeRejectedError("root.readonly must be true");
  }

  const caps = config.process?.capabilities;
  const capSets = [
    caps?.bounding,
    caps?.effective,
    caps?.inheritable,
    caps?.permitted,
    caps?.ambient,
  ];
  if (capSets.some((arr) => !Array.isArray(arr) || arr.length > 0)) {
    throw new DeviceNodeRejectedError("all process.capabilities sets must be empty (CAP_MKNOD forbidden)");
  }

  let devTmpfsCount = 0;
  for (const mount of config.mounts ?? []) {
    const rawDest = mount.destination;
    const destNorm = path.posix.normalize(rawDest);
    if (!isCanonicalNonRootPosixPath(rawDest)) {
      throw new DeviceNodeRejectedError(
        `mount destination must be a non-root canonical absolute POSIX path without trailing slash: ${rawDest}`,
      );
    }

    const rawSrc = mount.source;
    const srcNorm = path.posix.normalize(rawSrc);
    const opts = mount.options ?? [];
    const bind = isBindMount(mount);

    if (bind) {
      if (!isCanonicalNonRootPosixPath(rawSrc)) {
        throw new DeviceNodeRejectedError(
          `bind mount source must be a non-root canonical absolute POSIX path without trailing slash: ${rawSrc}`,
        );
      }
    }

    if (mount.type === "devtmpfs") {
      throw new DeviceNodeRejectedError(`devtmpfs mount is forbidden (${destNorm})`);
    }
    if (destNorm === "/dev/cuse" || srcNorm === "/dev/cuse") {
      throw new DeviceNodeRejectedError(`explicit /dev/cuse mount is forbidden (${srcNorm} -> ${destNorm})`);
    }
    if (bind && isForbiddenHostDeviceSource(srcNorm)) {
      throw new DeviceNodeRejectedError(`host / or /dev bind source is forbidden (${srcNorm} -> ${destNorm})`);
    }
    if (srcNorm === "/dev" || srcNorm.startsWith("/dev/")) {
      throw new DeviceNodeRejectedError(`host /dev mount source is forbidden (${srcNorm} -> ${destNorm})`);
    }
    if ((destNorm === "/dev" || destNorm.startsWith("/dev/")) && bind) {
      throw new DeviceNodeRejectedError(`bind mount at or under /dev is forbidden (${srcNorm} -> ${destNorm})`);
    }

    if (destNorm === "/dev") {
      if (mount.type !== "tmpfs" || bind) {
        throw new DeviceNodeRejectedError(`/dev must be a non-bind tmpfs mount (found type=${mount.type})`);
      }
      devTmpfsCount += 1;
      if (devTmpfsCount > 1) {
        throw new DeviceNodeRejectedError("duplicate /dev mount is forbidden");
      }
    } else {
      if (opts.includes("dev") || !opts.includes("nodev")) {
        throw new DeviceNodeRejectedError(`non-/dev mount ${destNorm} must include "nodev" and omit "dev"`);
      }
    }
  }
}

export interface BuildS1aOciConfigOptions {
  readonly args: readonly string[];
  readonly workspaceHostDir: string;
  readonly workspaceContainerDir?: string;
  readonly cwd?: string;
  readonly env?: readonly string[];
  readonly extraReadOnlyBinds?: readonly string[];
  readonly extraReadOnlyMappedBinds?: readonly { readonly source: string; readonly destination: string }[];
  readonly extraReadWriteBinds?: readonly { readonly source: string; readonly destination: string }[];
  readonly networkMode?: "none" | "host";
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
  "/etc/resolv.conf",
  "/etc/hosts",
  "/etc/nsswitch.conf",
  "/etc/passwd",
  "/etc/group",
  "/etc/ld.so.cache",
  "/etc/ld.so.conf",
  "/etc/ld.so.conf.d",
];

/**
 * Builds a hardened rootless OCI `config.json` for `runsc --platform=systrap`.
 * - Always verifies `workspaceHostDir` is on real block-backed storage (fail-closed `statfs`).
 * - Bind-mounts only the session's own block-backed host workspace at `/workspace`.
 * - Bind-mounts host runtime/Node/`claude` paths read-only (`ro`, `nodev`, `nosuid`).
 * - Provides sandbox-private `/proc`, `/dev` (tmpfs), `/sys` (ro), `/tmp` (tmpfs), and `/home/sandbox` (tmpfs).
 * - Validates zero device nodes (`validateOciConfigNoDevices`) before returning.
 */
export function buildS1aOciConfig(opts: BuildS1aOciConfigOptions): OciConfig {
  const workspaceHostDir = path.resolve(opts.workspaceHostDir);
  assertBlockBackedFilesystem(workspaceHostDir, opts.statfsTypeReader);

  const workspaceContainerDir = opts.workspaceContainerDir ?? "/workspace";
  const pathExists = opts.existingHostPathCheck ?? ((p: string) => fs.existsSync(p));
  const containerTmpDir = path.posix.join("/", "tmp");

  const mounts: OciMount[] = [
    {
      destination: "/proc",
      type: "proc",
      source: "proc",
      options: ["nosuid", "noexec", "nodev"],
    },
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
      options: ["nosuid", "nodev", "mode=1777", "size=524288k"],
    },
    {
      destination: "/home/sandbox",
      type: "tmpfs",
      source: "tmpfs",
      options: ["nosuid", "nodev", "mode=755", "size=262144k"],
    },
  ];

  const seenDestinations = new Set<string>(mounts.map((m) => m.destination));
  if (seenDestinations.has(workspaceContainerDir)) {
    throw new DeviceNodeRejectedError(
      `workspaceContainerDir collides with reserved mount destination: ${workspaceContainerDir}`,
    );
  }

  const roCandidates = [...DEFAULT_RO_SYSTEM_PATHS, ...(opts.extraReadOnlyBinds ?? [])];

  for (const rawCandidate of roCandidates) {
    const resolved = path.posix.normalize(rawCandidate);
    if (seenDestinations.has(resolved)) continue;
    if (!pathExists(resolved)) continue;
    seenDestinations.add(resolved);
    mounts.push({
      destination: resolved,
      type: "bind",
      source: resolved,
      options: ["rbind", "ro", "nodev", "nosuid"],
    });
  }

  mounts.push({
    destination: workspaceContainerDir,
    type: "bind",
    source: workspaceHostDir,
    options: ["rbind", "rw", "nodev", "nosuid"],
  });
  seenDestinations.add(workspaceContainerDir);

  for (const roMapped of opts.extraReadOnlyMappedBinds ?? []) {
    const rawDest = roMapped.destination;
    if (!isCanonicalNonRootPosixPath(rawDest)) {
      throw new DeviceNodeRejectedError(
        `extraReadOnlyMappedBinds destination must be a non-root canonical absolute POSIX path: ${rawDest}`,
      );
    }
    if (!roMapped.source || !roMapped.source.trim()) {
      throw new DeviceNodeRejectedError(
        `extraReadOnlyMappedBinds source must be a non-empty path (dest=${rawDest})`,
      );
    }
    const dest = path.posix.normalize(rawDest);
    if (
      dest === "/dev" ||
      dest.startsWith("/dev/") ||
      dest === "/proc" ||
      dest.startsWith("/proc/") ||
      dest === "/sys" ||
      dest.startsWith("/sys/") ||
      dest === containerTmpDir ||
      dest === "/home/sandbox" ||
      dest === workspaceContainerDir
    ) {
      throw new DeviceNodeRejectedError(
        `extraReadOnlyMappedBinds destination collides with reserved mount destination: ${dest}`,
      );
    }
    if (seenDestinations.has(dest)) {
      throw new DeviceNodeRejectedError(
        `extraReadOnlyMappedBinds destination collides with an already-mounted destination: ${dest}`,
      );
    }
    seenDestinations.add(dest);
    mounts.push({
      destination: dest,
      type: "bind",
      source: path.resolve(roMapped.source),
      options: ["rbind", "ro", "nodev", "nosuid"],
    });
  }

  for (const rwBind of opts.extraReadWriteBinds ?? []) {
    const dest = path.posix.normalize(rwBind.destination);
    if (seenDestinations.has(dest)) continue;
    seenDestinations.add(dest);
    mounts.push({
      destination: dest,
      type: "bind",
      source: path.resolve(rwBind.source),
      options: ["rbind", "rw", "nodev", "nosuid"],
    });
  }

  const namespaces: { readonly type: string }[] = [
    { type: "pid" },
    { type: "ipc" },
    { type: "uts" },
    { type: "mount" },
  ];
  if (opts.networkMode !== "host") {
    namespaces.push({ type: "network" });
  }

  const config: OciConfig = {
    ociVersion: "1.0.2",
    process: {
      terminal: false,
      user: { uid: 0, gid: 0 },
      args: [...opts.args],
      env: [
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
        "HOME=/home/sandbox",
        "TERM=xterm",
        ...(opts.env ?? []),
      ],
      cwd: opts.cwd ?? workspaceContainerDir,
      noNewPrivileges: true,
      capabilities: {
        bounding: [],
        effective: [],
        inheritable: [],
        permitted: [],
        ambient: [],
      },
      rlimits: [
        { type: "RLIMIT_NOFILE", hard: 4096, soft: 4096 },
      ],
    },
    root: {
      path: "rootfs",
      readonly: true,
    },
    hostname: "s1a-sandbox",
    mounts,
    linux: {
      devices: [],
      namespaces,
    },
  };

  validateOciConfigNoDevices(config);
  return config;
}

function assertNoDeviceNodesInTree(dirPath: string): void {
  if (!fs.existsSync(dirPath)) return;
  for (const entry of fs.readdirSync(dirPath)) {
    const full = path.join(dirPath, entry);
    const st = fs.lstatSync(full);
    if (st.isCharacterDevice() || st.isBlockDevice()) {
      throw new DeviceNodeRejectedError(`pre-existing device node inside rootfs: ${full}`);
    }
    if (st.isDirectory()) {
      assertNoDeviceNodesInTree(full);
    }
  }
}

/**
 * Materializes the minimal read-only rootfs skeleton and `config.json` inside `bundleDir`.
 * Rejects any pre-existing device nodes inside `rootfs/`, any path traversal outside `rootfs/`,
 * and any bind source (including resolved symlink targets) pointing to a device node, `/`, or `/dev/*`.
 */
export function materializeOciBundle(bundleDir: string, config: OciConfig): string {
  validateOciConfigNoDevices(config);
  const rootfsDir = path.resolve(bundleDir, "rootfs");
  fs.mkdirSync(rootfsDir, { recursive: true });
  assertNoDeviceNodesInTree(rootfsDir);

  for (const mount of config.mounts) {
    const relDest = mount.destination.replace(/^\/+/, "");
    if (!relDest) continue;
    const targetPath = path.resolve(rootfsDir, relDest);
    const relCheck = path.relative(rootfsDir, targetPath);
    if (relCheck.startsWith("..") || path.isAbsolute(relCheck)) {
      throw new DeviceNodeRejectedError(
        `mount destination escapes bundle rootfs: ${mount.destination}`,
      );
    }

    if (isBindMount(mount) && fs.existsSync(mount.source)) {
      const lstat = fs.lstatSync(mount.source);
      if (lstat.isCharacterDevice() || lstat.isBlockDevice()) {
        throw new DeviceNodeRejectedError(`bind source is a device node: ${mount.source}`);
      }
      const realSrc = fs.realpathSync(mount.source);
      if (isForbiddenHostDeviceSource(realSrc)) {
        throw new DeviceNodeRejectedError(
          `resolved bind source targets forbidden host device path: ${mount.source} -> ${realSrc}`,
        );
      }
      const realStat = fs.statSync(realSrc);
      if (realStat.isCharacterDevice() || realStat.isBlockDevice()) {
        throw new DeviceNodeRejectedError(
          `resolved bind source is a device node: ${mount.source} -> ${realSrc}`,
        );
      }
      if (realStat.isDirectory()) {
        fs.mkdirSync(targetPath, { recursive: true });
      } else {
        fs.mkdirSync(path.dirname(targetPath), { recursive: true });
        fs.writeFileSync(targetPath, "");
      }
    } else {
      fs.mkdirSync(targetPath, { recursive: true });
    }
  }

  const configPath = path.join(bundleDir, "config.json");
  fs.writeFileSync(configPath, `${JSON.stringify(config, null, 2)}\n`, "utf8");
  return configPath;
}
