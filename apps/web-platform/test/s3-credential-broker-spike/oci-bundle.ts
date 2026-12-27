/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Hardened Rootless gVisor OCI Bundle
 * Builder for `--network=none --host-uds=open` with Per-Session `/run/soleur-broker` Mount.
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 * Zero production imports, zero cross-spike imports, zero real credentials.
 */
import fs from "node:fs";
import path from "node:path";

export const TMPFS_MAGIC = 0x01021994;
export const RAMFS_MAGIC = 0x858458f6;
export const EXT4_SUPER_MAGIC = 0xef53;
export const BTRFS_SUPER_MAGIC = 0x9123683e;
export const XFS_SUPER_MAGIC = 0x58465342;

const RAM_BACKED_FS_MAGICS = new Set<number>([TMPFS_MAGIC, RAMFS_MAGIC]);

export const SANDBOX_BROKER_DIR = "/run/soleur-broker";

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

export class S3OciConfigError extends Error {
  constructor(message: string) {
    super(`S3 OCI guard rejected config: ${message}`);
    this.name = "S3OciConfigError";
  }
}

export type StatfsTypeReader = (dirPath: string) => number;

function defaultStatfsTypeReader(dirPath: string): number {
  return Number(fs.statfsSync(dirPath).type);
}

export function assertBlockBackedStorage(
  dirPath: string,
  reader: StatfsTypeReader = defaultStatfsTypeReader,
): { readonly fsMagic: number } {
  const resolved = path.resolve(dirPath);
  const fsMagic = reader(resolved);
  if (!Number.isFinite(fsMagic) || fsMagic <= 0 || RAM_BACKED_FS_MAGICS.has(fsMagic)) {
    throw new S3OciConfigError(
      `Refusing RAM-backed workspace storage (magic=0x${fsMagic.toString(16)}) at ${resolved}`,
    );
  }
  return { fsMagic };
}

function isBindMount(mount: OciMount): boolean {
  const opts = mount.options ?? [];
  return mount.type === "bind" || opts.includes("bind") || opts.includes("rbind");
}

const FORBIDDEN_BROAD_LOCAL_RE = /^(?:\/home\/[^/]+|\/root)\/\.local\/?$/;
const FORBIDDEN_HOME_SECRET_SUBTREE_RE =
  /^(?:\/home\/[^/]+|\/root)\/\.(?:config|claude|ssh|aws|gnupg)(?:\/|$)/;

function isForbiddenHostSource(posixPath: string): boolean {
  const norm = path.posix.normalize(posixPath);
  return (
    norm === "/" ||
    norm === "/dev" ||
    norm.startsWith("/dev/") ||
    norm === "/run" ||
    norm.startsWith("/run/") ||
    norm === "/var/run" ||
    norm.startsWith("/var/run/") ||
    norm === "/proc" ||
    norm.startsWith("/proc/") ||
    norm === "/sys" ||
    norm.startsWith("/sys/") ||
    FORBIDDEN_BROAD_LOCAL_RE.test(norm) ||
    FORBIDDEN_HOME_SECRET_SUBTREE_RE.test(norm)
  );
}

/**
 * Validates zero device nodes, no host `/dev`, `/run`, or `/`, `nodev` on all non-`/dev` mounts,
 * `noNewPrivileges`, empty capabilities, `root.readonly === true`, and isolated network namespace.
 */
export function validateS3OciConfig(config: OciConfig): void {
  if (!Array.isArray(config.linux?.devices) || config.linux.devices.length > 0) {
    throw new S3OciConfigError("linux.devices must be empty");
  }
  if (config.process?.noNewPrivileges !== true) {
    throw new S3OciConfigError("process.noNewPrivileges must be true");
  }
  if (config.root?.readonly !== true) {
    throw new S3OciConfigError("root.readonly must be true");
  }
  const caps = config.process?.capabilities;
  const sets = [caps?.bounding, caps?.effective, caps?.inheritable, caps?.permitted, caps?.ambient];
  if (sets.some((s) => !Array.isArray(s) || s.length > 0)) {
    throw new S3OciConfigError("all capabilities sets must be empty");
  }
  if (!config.linux.namespaces.some((ns) => ns.type === "network")) {
    throw new S3OciConfigError("network namespace must be isolated (--network=none)");
  }

  for (const mount of config.mounts) {
    const rawDest = mount.destination;
    const destNorm = path.posix.normalize(rawDest);
    if (!rawDest.startsWith("/") || rawDest === "/" || rawDest.endsWith("/") || destNorm !== rawDest) {
      throw new S3OciConfigError(`invalid mount destination: ${rawDest}`);
    }
    const opts = mount.options ?? [];
    const bind = isBindMount(mount);
    if (mount.type === "devtmpfs") {
      throw new S3OciConfigError(`devtmpfs mount is forbidden (${destNorm})`);
    }
    if (bind && isForbiddenHostSource(mount.source)) {
      throw new S3OciConfigError(`forbidden host bind source: ${mount.source}`);
    }
    if (destNorm === "/dev") {
      if (mount.type !== "tmpfs" || bind) {
        throw new S3OciConfigError("/dev must be a non-bind tmpfs");
      }
    } else if (opts.includes("dev") || !opts.includes("nodev")) {
      throw new S3OciConfigError(`non-/dev mount ${destNorm} must carry nodev`);
    }
    if (destNorm === SANDBOX_BROKER_DIR && (!opts.includes("noexec") || !opts.includes("nosuid") || !opts.includes("nodev"))) {
      throw new S3OciConfigError(`${SANDBOX_BROKER_DIR} must carry nodev,nosuid,noexec`);
    }
  }
}

export interface BuildS3OciConfigOptions {
  readonly args: readonly string[];
  readonly workspaceHostDir: string;
  readonly brokerSocketHostDir: string;
  readonly brokerMountMode?: "ro" | "rw";
  readonly cwd?: string;
  readonly env?: readonly string[];
  readonly extraReadOnlyBinds?: readonly string[];
  readonly hostname?: string;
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
 * Builds a hardened rootless `--network=none` OCI config that bind-mounts ONLY:
 * - read-only system runtime paths,
 * - the session's own block-backed `/workspace`,
 * - the session's own `/run/soleur-broker` socket directory (`nodev,nosuid,noexec`).
 * Host `/run`, `/var/run`, `/dev`, and sibling session directories are absent.
 */
export function buildS3OciConfig(opts: BuildS3OciConfigOptions): OciConfig {
  const workspaceHostDir = path.resolve(opts.workspaceHostDir);
  const brokerSocketHostDir = path.resolve(opts.brokerSocketHostDir);
  assertBlockBackedStorage(workspaceHostDir, opts.statfsTypeReader);

  const pathExists = opts.existingHostPathCheck ?? ((p: string) => fs.existsSync(p));
  const containerTmpDir = path.posix.join("/", "tmp");
  const brokerMode = opts.brokerMountMode ?? "ro";

  const mounts: OciMount[] = [
    { destination: "/proc", type: "proc", source: "proc", options: ["nosuid", "noexec", "nodev"] },
    {
      destination: "/dev",
      type: "tmpfs",
      source: "tmpfs",
      options: ["nosuid", "strictatime", "mode=755", "size=65536k"],
    },
    { destination: "/sys", type: "sysfs", source: "sysfs", options: ["nosuid", "noexec", "nodev", "ro"] },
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

  const seen = new Set<string>(mounts.map((m) => m.destination));
  for (const raw of [...DEFAULT_RO_SYSTEM_PATHS, ...(opts.extraReadOnlyBinds ?? [])]) {
    const resolved = path.posix.normalize(raw);
    if (seen.has(resolved) || !pathExists(resolved)) continue;
    seen.add(resolved);
    mounts.push({
      destination: resolved,
      type: "bind",
      source: resolved,
      options: ["rbind", "ro", "nodev", "nosuid"],
    });
  }

  mounts.push({
    destination: "/workspace",
    type: "bind",
    source: workspaceHostDir,
    options: ["rbind", "rw", "nodev", "nosuid"],
  });
  mounts.push({
    destination: SANDBOX_BROKER_DIR,
    type: "bind",
    source: brokerSocketHostDir,
    options: ["bind", brokerMode, "nodev", "nosuid", "noexec"],
  });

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
      cwd: opts.cwd ?? "/workspace",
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
    hostname: opts.hostname ?? "s3-sandbox",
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

  validateS3OciConfig(config);
  return config;
}

export function materializeS3OciBundle(bundleDir: string, config: OciConfig): string {
  validateS3OciConfig(config);
  const rootfsDir = path.resolve(bundleDir, "rootfs");
  fs.mkdirSync(rootfsDir, { recursive: true });

  for (const mount of config.mounts) {
    const relDest = mount.destination.replace(/^\/+/, "");
    if (!relDest) continue;
    const targetPath = path.resolve(rootfsDir, relDest);
    const relCheck = path.relative(rootfsDir, targetPath);
    if (relCheck.startsWith("..") || path.isAbsolute(relCheck)) {
      throw new S3OciConfigError(`mount destination escapes rootfs: ${mount.destination}`);
    }
    if (isBindMount(mount) && fs.existsSync(mount.source)) {
      const realStat = fs.statSync(fs.realpathSync(mount.source));
      if (realStat.isCharacterDevice() || realStat.isBlockDevice()) {
        throw new S3OciConfigError(`bind source is a device node: ${mount.source}`);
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

/**
 * Returns the exact rootless `runsc` argv for S3 (`--host-uds=open`, NEVER `create` or `all`).
 */
export function buildS3RunscArgs(opts: {
  readonly rootDir: string;
  readonly bundleDir: string;
  readonly containerId: string;
  readonly directfs?: boolean;
}): readonly string[] {
  return [
    `--root=${opts.rootDir}`,
    "--platform=systrap",
    "--rootless",
    "--ignore-cgroups",
    `--directfs=${opts.directfs ?? true ? "true" : "false"}`,
    "--network=none",
    "--host-uds=open",
    "run",
    `--bundle=${opts.bundleDir}`,
    opts.containerId,
  ];
}
