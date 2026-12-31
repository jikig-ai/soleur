/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Pinned gVisor `runsc`
 * Supply-Chain Verifier (`O_NOFOLLOW`, binary + `gvisor_sentry` SHA-256),
 * Hardened Device-Free OCI Config & Bundle Materializer (validated
 * `/claude-config` mount + `/opt/soleur-sdk/...` RO mapped binds), Broad-Root
 * Binary RO Bind Collector, Fail-Closed `bigint` `statfs` Guard, & Latency Summary.
 *
 * Strictly quarantined under `apps/web-platform/test/s10-session-resume-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

/** Linux statfs(2) magic numbers as unsigned bigints (avoids 32-bit signed RAMFS overflow). */
export const TMPFS_MAGIC = 0x01021994n;
export const RAMFS_MAGIC = 0x858458f6n;
export const OVERLAYFS_SUPER_MAGIC = 0x794c7630n;
export const HUGETLBFS_MAGIC = 0x958458f6n;
export const FUSE_SUPER_MAGIC = 0x65735546n;
export const EXT4_SUPER_MAGIC = 0xef53n;
export const BTRFS_SUPER_MAGIC = 0x9123683en;
export const XFS_SUPER_MAGIC = 0x58465342n;

const NON_BLOCK_BACKED_FS_MAGICS = new Set<bigint>([
  TMPFS_MAGIC,
  RAMFS_MAGIC,
  OVERLAYFS_SUPER_MAGIC,
  HUGETLBFS_MAGIC,
  FUSE_SUPER_MAGIC,
]);

const KNOWN_FS_NAMES = new Map<bigint, string>([
  [TMPFS_MAGIC, "tmpfs"],
  [RAMFS_MAGIC, "ramfs"],
  [OVERLAYFS_SUPER_MAGIC, "overlayfs"],
  [HUGETLBFS_MAGIC, "hugetlbfs"],
  [FUSE_SUPER_MAGIC, "fuse"],
  [EXT4_SUPER_MAGIC, "ext4"],
  [BTRFS_SUPER_MAGIC, "btrfs"],
  [XFS_SUPER_MAGIC, "xfs"],
]);

export type SupportedRunscArch = "x86_64" | "aarch64";

export const PINNED_GVISOR_HELPER_SHA256: Readonly<Partial<Record<SupportedRunscArch, string>>> = {
  x86_64: "8e3d3ab807d599577de5798770c0a954024896c68240589414819f4398faf0e7",
};

export interface RunscReleasePin {
  readonly releaseTag: string;
  readonly publishedAtUtc: string;
  readonly cve202696812FixCommit: string;
  readonly binarySha256: Readonly<Partial<Record<SupportedRunscArch, string>>>;
  readonly helperSha256: Readonly<Partial<Record<SupportedRunscArch, string>>>;
}

export const RUNSC_PIN: RunscReleasePin = {
  releaseTag: "release-20261226.0",
  publishedAtUtc: "2026-12-26T00:37:17Z",
  cve202696812FixCommit: "573a9e73cf844f9196cbdf776d6a98836b5c0f5c",
  binarySha256: {
    x86_64: "06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4",
  },
  helperSha256: PINNED_GVISOR_HELPER_SHA256,
};

export type RunscPinErrorCode =
  | "UNSUPPORTED_ARCH"
  | "SHA256_MISMATCH"
  | "VERSION_MISMATCH"
  | "BINARY_UNREADABLE"
  | "BINARY_WRITABLE"
  | "HELPER_MISSING";

export class RunscPinVerificationError extends Error {
  readonly code: RunscPinErrorCode;

  constructor(code: RunscPinErrorCode, message: string) {
    super(message);
    this.name = "RunscPinVerificationError";
    this.code = code;
  }
}

export class NonBlockBackedStorageError extends Error {
  readonly fsMagic: bigint;
  readonly fsName: string;
  readonly targetPath: string;

  constructor(targetPath: string, fsMagic: bigint) {
    const fsName = describeFsMagic(fsMagic);
    super(
      `Refusing non-block-backed filesystem (${fsName}, magic=0x${fsMagic.toString(16)}) at ${targetPath}.`,
    );
    this.name = "NonBlockBackedStorageError";
    this.fsMagic = fsMagic;
    this.fsName = fsName;
    this.targetPath = targetPath;
  }
}

export class OciConfigValidationError extends Error {
  readonly reason: string;

  constructor(reason: string) {
    super(`S10 OCI guard rejected config: ${reason}`);
    this.name = "OciConfigValidationError";
    this.reason = reason;
  }
}

export function describeFsMagic(magic: bigint): string {
  return KNOWN_FS_NAMES.get(magic) ?? `fs_magic_0x${magic.toString(16)}`;
}

export type StatfsTypeReader = (dirPath: string) => bigint;

export function defaultStatfsTypeReader(dirPath: string): bigint {
  const stats = fs.statfsSync(dirPath, { bigint: true });
  return BigInt(stats.type);
}

/**
 * Fail-closed `bigint` statfs guard rejecting `tmpfs`, `ramfs`, `overlayfs`,
 * `hugetlbfs`, and `fuse` without signed 32-bit overflow.
 */
export function assertBlockBackedFilesystem(
  dirPath: string,
  statfsTypeReader: StatfsTypeReader = defaultStatfsTypeReader,
): { readonly fsMagic: bigint; readonly fsMagicHex: string; readonly fsName: string } {
  const resolved = path.resolve(dirPath);
  const fsMagic = statfsTypeReader(resolved);
  if (fsMagic <= 0n || NON_BLOCK_BACKED_FS_MAGICS.has(fsMagic)) {
    throw new NonBlockBackedStorageError(resolved, fsMagic);
  }
  return {
    fsMagic,
    fsMagicHex: `0x${fsMagic.toString(16)}`,
    fsName: describeFsMagic(fsMagic),
  };
}

export function normalizeRunscArch(nodeArch: string): SupportedRunscArch {
  if (nodeArch === "x64" || nodeArch === "x86_64") return "x86_64";
  if (nodeArch === "arm64" || nodeArch === "aarch64") return "aarch64";
  throw new RunscPinVerificationError(
    "UNSUPPORTED_ARCH",
    `Unsupported architecture for pinned runsc ${RUNSC_PIN.releaseTag}: ${nodeArch}`,
  );
}

export function computeFileSha256(filePath: string): {
  readonly sha256: string;
  readonly mode: number;
  readonly uid: number;
} {
  let fd: number;
  try {
    fd = fs.openSync(filePath, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
  } catch {
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Unable to open non-symlink pinned file for SHA-256 verification: ${filePath}`,
    );
  }
  try {
    const st = fs.fstatSync(fd);
    if (!st.isFile()) {
      throw new RunscPinVerificationError(
        "BINARY_UNREADABLE",
        `Expected regular file for SHA-256 verification: ${filePath}`,
      );
    }
    const hash = createHash("sha256");
    const chunk = Buffer.allocUnsafe(64 * 1024);
    for (;;) {
      const n = fs.readSync(fd, chunk, 0, chunk.length, null);
      if (n <= 0) break;
      hash.update(chunk.subarray(0, n));
    }
    return { sha256: hash.digest("hex"), mode: st.mode, uid: st.uid };
  } catch (err) {
    if (err instanceof RunscPinVerificationError) throw err;
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Failed reading file during SHA-256 verification: ${filePath}`,
    );
  } finally {
    fs.closeSync(fd);
  }
}

export function assertSha256Match(actualHex: string, expectedHex: string, label: string): void {
  const normActual = actualHex.trim().toLowerCase();
  const normExpected = expectedHex.trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(normExpected) || normActual !== normExpected) {
    throw new RunscPinVerificationError(
      "SHA256_MISMATCH",
      `SHA-256 mismatch for ${label}: expected ${normExpected}, got ${normActual}`,
    );
  }
}

export function assertRunscVersionOutput(
  versionOutput: string,
  expectedTag: string = RUNSC_PIN.releaseTag,
): string {
  const match = versionOutput.match(/^runsc version\s+(\S+)\s*$/m);
  if (!match) {
    throw new RunscPinVerificationError(
      "VERSION_MISMATCH",
      `Unable to parse runsc release tag from output: ${versionOutput.trim()}`,
    );
  }
  if (match[1] !== expectedTag) {
    throw new RunscPinVerificationError(
      "VERSION_MISMATCH",
      `Pinned runsc tag mismatch: expected ${expectedTag}, got ${match[1]}`,
    );
  }
  return match[1];
}

export interface VerifiedRunscBinary {
  readonly binaryPath: string;
  readonly binarySha256: string;
  readonly helperSha256: string | null;
  readonly releaseTag: string;
  readonly helperSiblingVerified: boolean;
  readonly pinVerified: true;
}

function isAllowedPinOwnerUid(uid: number, allowedUid: number | undefined): boolean {
  return uid === 0 || (allowedUid !== undefined && uid === allowedUid);
}

/**
 * Verifies that `dirPath` and every ancestor up to `/` is a non-symlink directory
 * owned by root or the current user, with no non-sticky group/world write bits.
 */
export function assertSafeAncestorDirs(
  dirPath: string,
  label = "directory",
  allowedUid: number | undefined = process.getuid?.(),
): void {
  const resolved = path.resolve(dirPath);
  const parts = resolved.split(path.sep).filter((p) => p.length > 0);
  let cursor: string = path.sep;

  const checkDir = (p: string, isLeaf: boolean): void => {
    let st: fs.Stats;
    try {
      st = fs.lstatSync(p);
    } catch {
      throw new RunscPinVerificationError(
        "BINARY_UNREADABLE",
        `Unable to lstat ${label} ancestor: ${p}`,
      );
    }
    if (st.isSymbolicLink() || !st.isDirectory()) {
      throw new RunscPinVerificationError(
        "BINARY_UNREADABLE",
        `${label} path component must be a non-symlink directory: ${p}`,
      );
    }
    const isSticky = (st.mode & 0o1000) !== 0;
    const writable = (st.mode & 0o022) !== 0;
    if (writable && (isLeaf || !isSticky)) {
      throw new RunscPinVerificationError(
        "BINARY_WRITABLE",
        `Refusing group/world-writable ${label} directory (mode=0${(st.mode & 0o777).toString(8)}): ${p}`,
      );
    }
    if (!isAllowedPinOwnerUid(st.uid, allowedUid)) {
      throw new RunscPinVerificationError(
        "BINARY_WRITABLE",
        `Refusing ${label} directory owned by unexpected UID ${st.uid}: ${p}`,
      );
    }
  };

  checkDir(path.sep, parts.length === 0);
  for (let i = 0; i < parts.length; i += 1) {
    cursor = path.join(cursor, parts[i]);
    checkDir(cursor, i === parts.length - 1);
  }
}

export function validateBrokerSocketDir(brokerDir: string): void {
  const resolved = path.resolve(brokerDir);
  assertSafeAncestorDirs(resolved, "broker socket dir");
  const st = fs.lstatSync(resolved);
  if (st.isSymbolicLink() || !st.isDirectory()) {
    throw new OciConfigValidationError(`broker socket dir must be a real directory: ${resolved}`);
  }
  if ((st.mode & 0o077) !== 0) {
    throw new OciConfigValidationError(
      `broker socket dir must be mode 0700 (found 0${(st.mode & 0o777).toString(8)}): ${resolved}`,
    );
  }
}

export function verifyInstalledRunscBinary(opts: {
  readonly binaryPath: string;
  readonly arch?: SupportedRunscArch;
  readonly expectedBinarySha256?: string;
  readonly expectedHelperSha256?: string;
  readonly expectedOwnerUid?: number;
  readonly requireHelperSibling?: boolean;
  readonly skipExecVersionCheck?: boolean;
}): VerifiedRunscBinary {
  const binaryPath = path.resolve(opts.binaryPath);
  const arch = opts.arch ?? normalizeRunscArch(process.arch);
  const expectedBinarySha = opts.expectedBinarySha256 ?? RUNSC_PIN.binarySha256[arch];
  if (!expectedBinarySha) {
    throw new RunscPinVerificationError(
      "UNSUPPORTED_ARCH",
      `No pinned runsc binary SHA-256 for ${arch} (${RUNSC_PIN.releaseTag})`,
    );
  }

  const allowedUid = opts.expectedOwnerUid ?? process.getuid?.();
  const binDir = path.dirname(binaryPath);
  assertSafeAncestorDirs(binDir, "runsc parent", allowedUid);

  const { sha256: binarySha256, mode, uid: binaryUid } = computeFileSha256(binaryPath);
  if ((mode & 0o022) !== 0) {
    throw new RunscPinVerificationError(
      "BINARY_WRITABLE",
      `Refusing group/world-writable runsc binary (mode=0${(mode & 0o777).toString(8)}): ${binaryPath}`,
    );
  }
  if (!isAllowedPinOwnerUid(binaryUid, allowedUid)) {
    throw new RunscPinVerificationError(
      "BINARY_WRITABLE",
      `Refusing runsc binary owned by unexpected UID ${binaryUid}: ${binaryPath}`,
    );
  }
  assertSha256Match(binarySha256, expectedBinarySha, `runsc (${arch})`);

  const requireHelper = opts.requireHelperSibling ?? true;
  const helperDir = path.join(binDir, "gvisor-bin");
  const helperPath = path.join(helperDir, "gvisor_sentry");
  let helperSiblingVerified = false;
  let helperSha256: string | null = null;
  if (requireHelper || fs.existsSync(helperPath)) {
    if (!fs.existsSync(helperPath)) {
      throw new RunscPinVerificationError(
        "HELPER_MISSING",
        `Missing full-tarball sibling gvisor-bin/gvisor_sentry next to ${binaryPath}`,
      );
    }
    assertSafeAncestorDirs(helperDir, "gvisor-bin", allowedUid);
    const helperInfo = computeFileSha256(helperPath);
    if ((helperInfo.mode & 0o022) !== 0) {
      throw new RunscPinVerificationError(
        "BINARY_WRITABLE",
        `Refusing group/world-writable gvisor helper (mode=0${(helperInfo.mode & 0o777).toString(8)}): ${helperPath}`,
      );
    }
    if (!isAllowedPinOwnerUid(helperInfo.uid, allowedUid)) {
      throw new RunscPinVerificationError(
        "BINARY_WRITABLE",
        `Refusing gvisor helper owned by unexpected UID ${helperInfo.uid}: ${helperPath}`,
      );
    }
    const expectedHelperSha = opts.expectedHelperSha256 ?? RUNSC_PIN.helperSha256[arch];
    if (!expectedHelperSha) {
      throw new RunscPinVerificationError(
        "UNSUPPORTED_ARCH",
        `No pinned gvisor helper SHA-256 for ${arch} (${RUNSC_PIN.releaseTag})`,
      );
    }
    assertSha256Match(helperInfo.sha256, expectedHelperSha, `gvisor_sentry (${arch})`);
    helperSiblingVerified = true;
    helperSha256 = helperInfo.sha256;
  }

  let releaseTag = RUNSC_PIN.releaseTag;
  if (!opts.skipExecVersionCheck) {
    let versionStdout: string;
    try {
      versionStdout = execFileSync(binaryPath, ["--version"], {
        encoding: "utf8",
        timeout: 5_000,
        env: minimalHostEnv(),
      });
    } catch {
      throw new RunscPinVerificationError(
        "BINARY_UNREADABLE",
        `Failed to execute ${binaryPath} --version`,
      );
    }
    releaseTag = assertRunscVersionOutput(versionStdout);
  }

  return {
    binaryPath,
    binarySha256,
    helperSha256,
    releaseTag,
    helperSiblingVerified,
    pinVerified: true,
  };
}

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

export interface OciRlimit {
  readonly type: string;
  readonly hard: number;
  readonly soft: number;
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
    readonly rlimits: readonly OciRlimit[];
  };
  readonly root: {
    readonly path: string;
    readonly readonly: boolean;
  };
  readonly hostname: string;
  readonly mounts: readonly OciMount[];
  readonly hooks?: unknown;
  readonly linux: {
    readonly devices: readonly OciDevice[];
    readonly namespaces: readonly { readonly type: string; readonly path?: string }[];
  };
}

export const S10_DEFAULT_RLIMIT_NPROC = 256;
export const S10_DEFAULT_RLIMIT_NOFILE = 4096;
export const SANDBOX_BROKER_DIR = "/run/soleur-broker";
export const SANDBOX_CLAUDE_CONFIG_DIR = "/claude-config";
const REQUIRED_NAMESPACES = ["pid", "ipc", "uts", "mount", "network"] as const;

function isBindMount(mount: OciMount): boolean {
  const opts = mount.options ?? [];
  return mount.type === "bind" || opts.includes("bind") || opts.includes("rbind");
}

function isForbiddenHostSource(posixPath: string): boolean {
  const norm = path.posix.normalize(posixPath);
  return (
    norm === "/" ||
    norm === "/dev" ||
    norm.startsWith("/dev/") ||
    norm === "/proc" ||
    norm.startsWith("/proc/") ||
    norm === "/sys" ||
    norm.startsWith("/sys/")
  );
}

function isCanonicalNonRootPosixPath(rawPath: string): boolean {
  if (!rawPath || !rawPath.startsWith("/") || rawPath === "/" || rawPath.endsWith("/")) {
    return false;
  }
  const norm = path.posix.normalize(rawPath);
  return norm === rawPath && !rawPath.split("/").includes("..");
}

const ALLOWED_OCI_MOUNT_TYPES = new Set<string>(["proc", "tmpfs", "sysfs", "bind"]);
const FORBIDDEN_MOUNT_PROPAGATION_OPTS = new Set<string>([
  "rbind",
  "rslave",
  "slave",
  "rshared",
  "shared",
  "runbindable",
  "unbindable",
]);

export function validateOciConfigNoDevices(config: OciConfig): void {
  if (config.hooks !== undefined) {
    throw new OciConfigValidationError("OCI lifecycle hooks are forbidden in S10 sandboxes");
  }
  if (!Array.isArray(config.linux?.devices) || config.linux.devices.length > 0) {
    throw new OciConfigValidationError(
      `linux.devices must be empty (found ${config.linux?.devices?.length ?? "missing"})`,
    );
  }
  if (config.process?.noNewPrivileges !== true) {
    throw new OciConfigValidationError("process.noNewPrivileges must be true");
  }
  if (config.root?.readonly !== true) {
    throw new OciConfigValidationError("root.readonly must be true");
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
    throw new OciConfigValidationError("all process.capabilities sets must be empty");
  }

  const namespaces = config.linux?.namespaces ?? [];
  for (const ns of namespaces) {
    if ("path" in ns && ns.path !== undefined) {
      throw new OciConfigValidationError(
        `linux.namespaces entry (${ns.type}) must not join an external namespace path`,
      );
    }
  }
  const nsTypes = new Set(namespaces.map((ns) => ns.type));
  for (const required of REQUIRED_NAMESPACES) {
    if (!nsTypes.has(required)) {
      throw new OciConfigValidationError(`missing required linux namespace: ${required}`);
    }
  }

  const nprocLimits = (config.process?.rlimits ?? []).filter((r) => r.type === "RLIMIT_NPROC");
  if (nprocLimits.length !== 1) {
    throw new OciConfigValidationError(
      `process.rlimits must contain exactly one RLIMIT_NPROC entry (found ${nprocLimits.length})`,
    );
  }
  const nprocLimit = nprocLimits[0];
  if (
    !Number.isInteger(nprocLimit.hard) ||
    !Number.isInteger(nprocLimit.soft) ||
    nprocLimit.soft <= 0 ||
    nprocLimit.hard <= 0 ||
    nprocLimit.soft > nprocLimit.hard ||
    nprocLimit.hard > 1024
  ) {
    throw new OciConfigValidationError(
      "process.rlimits RLIMIT_NPROC must be positive integers with soft <= hard <= 1024",
    );
  }

  const seenDestinations = new Set<string>();
  for (const mount of config.mounts ?? []) {
    const rawDest = mount.destination;
    const destNorm = path.posix.normalize(rawDest);
    if (!isCanonicalNonRootPosixPath(rawDest)) {
      throw new OciConfigValidationError(
        `mount destination must be canonical non-root POSIX path: ${rawDest}`,
      );
    }
    if (seenDestinations.has(destNorm)) {
      throw new OciConfigValidationError(`duplicate mount destination is forbidden: ${destNorm}`);
    }
    seenDestinations.add(destNorm);

    if (!ALLOWED_OCI_MOUNT_TYPES.has(mount.type)) {
      throw new OciConfigValidationError(
        `disallowed OCI mount type '${mount.type}' at ${destNorm}`,
      );
    }
    const opts = mount.options ?? [];
    for (const opt of opts) {
      if (FORBIDDEN_MOUNT_PROPAGATION_OPTS.has(opt)) {
        throw new OciConfigValidationError(
          `forbidden mount option '${opt}' at ${destNorm}`,
        );
      }
    }
    if (mount.type === "sysfs" && (!opts.includes("ro") || opts.includes("rw"))) {
      throw new OciConfigValidationError(`sysfs mount ${destNorm} must be read-only`);
    }
    if (opts.includes("suid") || !opts.includes("nosuid")) {
      throw new OciConfigValidationError(`mount ${destNorm} must include nosuid and omit suid`);
    }
    const bind = isBindMount(mount);
    const rawSrc = mount.source;
    const srcNorm = path.posix.normalize(rawSrc);

    if (bind && !isCanonicalNonRootPosixPath(rawSrc)) {
      throw new OciConfigValidationError(
        `bind mount source must be canonical non-root POSIX path: ${rawSrc}`,
      );
    }
    if (destNorm === "/dev/cuse" || srcNorm === "/dev/cuse") {
      throw new OciConfigValidationError(`/dev/cuse mount is forbidden (${srcNorm} -> ${destNorm})`);
    }
    if (bind && isForbiddenHostSource(srcNorm)) {
      throw new OciConfigValidationError(
        `host /, /dev, /proc, or /sys bind source is forbidden (${srcNorm} -> ${destNorm})`,
      );
    }
    if ((destNorm === "/dev" || destNorm.startsWith("/dev/")) && bind) {
      throw new OciConfigValidationError(`bind mount under /dev is forbidden (${destNorm})`);
    }

    if (destNorm === "/dev") {
      if (mount.type !== "tmpfs" || bind) {
        throw new OciConfigValidationError(`/dev must be tmpfs (found ${mount.type})`);
      }
      if (opts.includes("exec") || !opts.includes("noexec")) {
        throw new OciConfigValidationError("/dev tmpfs mount must include noexec and omit exec");
      }
    } else if (opts.includes("dev") || !opts.includes("nodev")) {
      throw new OciConfigValidationError(
        `non-/dev mount ${destNorm} must include nodev and omit dev`,
      );
    }
  }
}

export interface BuildS10OciConfigOptions {
  readonly args: readonly string[];
  readonly workspaceHostDir: string;
  readonly workspaceContainerDir?: string;
  readonly claudeConfigHostDir?: string;
  readonly cwd?: string;
  readonly env?: readonly string[];
  readonly rlimitNproc?: number;
  readonly rlimitNofile?: number;
  readonly brokerSocketHostDir?: string;
  readonly extraReadOnlyBinds?: readonly string[];
  readonly extraReadOnlyMappedBinds?: readonly {
    readonly source: string;
    readonly destination: string;
  }[];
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

export function hasErrnoCode(err: unknown, code: string): boolean {
  return (
    typeof err === "object" &&
    err !== null &&
    "code" in err &&
    (err as { readonly code?: unknown }).code === code
  );
}

export type ClaudeConfigDirValidationFailure =
  | "unreadable"
  | "symlink_or_not_dir"
  | "mode_invalid"
  | "unsafe_ancestor"
  | "overlaps_workspace";

export function validateClaudeConfigDirectory(opts: {
  readonly claudeConfigHostDir: string;
  readonly workspaceHostDir: string;
  readonly label?: string;
  readonly statfsTypeReader?: StatfsTypeReader;
  readonly onError?: (kind: ClaudeConfigDirValidationFailure, message: string) => never;
}): string {
  const label = opts.label ?? "claudeConfigHostDir";
  const fail = (kind: ClaudeConfigDirValidationFailure, message: string): never => {
    if (opts.onError) {
      return opts.onError(kind, message);
    }
    throw new OciConfigValidationError(message);
  };

  const resolvedCfg = path.resolve(opts.claudeConfigHostDir);
  let st: fs.Stats;
  try {
    st = fs.lstatSync(resolvedCfg);
  } catch {
    return fail("unreadable", `${label} unreadable: ${resolvedCfg}`);
  }
  if (st.isSymbolicLink() || !st.isDirectory()) {
    return fail("symlink_or_not_dir", `${label} must be a non-symlink directory: ${resolvedCfg}`);
  }
  if ((st.mode & 0o077) !== 0) {
    return fail(
      "mode_invalid",
      `${label} must be mode 0700 (found 0${(st.mode & 0o777).toString(8)}): ${resolvedCfg}`,
    );
  }
  try {
    assertSafeAncestorDirs(resolvedCfg, label);
  } catch (err) {
    return fail(
      "unsafe_ancestor",
      err instanceof Error ? err.message : `unsafe ancestor for ${resolvedCfg}`,
    );
  }
  assertBlockBackedFilesystem(resolvedCfg, opts.statfsTypeReader);

  const realCfg = fs.realpathSync(resolvedCfg);
  const realWs = fs.realpathSync(path.resolve(opts.workspaceHostDir));
  const wsWithSep = realWs.endsWith(path.sep) ? realWs : `${realWs}${path.sep}`;
  const cfgWithSep = realCfg.endsWith(path.sep) ? realCfg : `${realCfg}${path.sep}`;
  if (realCfg === realWs || realCfg.startsWith(wsWithSep) || realWs.startsWith(cfgWithSep)) {
    return fail(
      "overlaps_workspace",
      `${label} must be disjoint from git workspace tree (${realCfg})`,
    );
  }
  return realCfg;
}

function validateClaudeConfigMountSource(
  claudeConfigHostDir: string,
  workspaceHostDir: string,
  statfsTypeReader?: StatfsTypeReader,
): string {
  return validateClaudeConfigDirectory({
    claudeConfigHostDir,
    workspaceHostDir,
    label: "claudeConfigHostDir",
    statfsTypeReader,
  });
}

export function buildS10OciConfig(opts: BuildS10OciConfigOptions): OciConfig {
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
      options: ["nosuid", "noexec", "strictatime", "mode=755", "size=65536k"],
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
      options: ["nosuid", "noexec", "nodev", "mode=1777", "size=524288k"],
    },
    {
      destination: "/home/sandbox",
      type: "tmpfs",
      source: "tmpfs",
      options: ["nosuid", "noexec", "nodev", "mode=755", "size=262144k"],
    },
  ];

  const seenDestinations = new Set<string>(mounts.map((m) => m.destination));
  if (seenDestinations.has(workspaceContainerDir)) {
    throw new OciConfigValidationError(
      `workspaceContainerDir collides with reserved mount: ${workspaceContainerDir}`,
    );
  }

  for (const rawCandidate of [...DEFAULT_RO_SYSTEM_PATHS, ...(opts.extraReadOnlyBinds ?? [])]) {
    const resolved = path.posix.normalize(rawCandidate);
    if (seenDestinations.has(resolved)) continue;
    if (!pathExists(resolved)) continue;
    seenDestinations.add(resolved);
    mounts.push({
      destination: resolved,
      type: "bind",
      source: resolved,
      options: ["bind", "ro", "nodev", "nosuid"],
    });
  }

  mounts.push({
    destination: workspaceContainerDir,
    type: "bind",
    source: workspaceHostDir,
    options: ["bind", "rw", "nodev", "nosuid"],
  });
  seenDestinations.add(workspaceContainerDir);

  if (opts.claudeConfigHostDir) {
    const validatedCfg = validateClaudeConfigMountSource(
      opts.claudeConfigHostDir,
      workspaceHostDir,
      opts.statfsTypeReader,
    );
    if (seenDestinations.has(SANDBOX_CLAUDE_CONFIG_DIR)) {
      throw new OciConfigValidationError(`duplicate mount for ${SANDBOX_CLAUDE_CONFIG_DIR}`);
    }
    seenDestinations.add(SANDBOX_CLAUDE_CONFIG_DIR);
    mounts.push({
      destination: SANDBOX_CLAUDE_CONFIG_DIR,
      type: "bind",
      source: validatedCfg,
      options: ["bind", "rw", "nodev", "nosuid", "noexec"],
    });
  }

  if (opts.brokerSocketHostDir) {
    validateBrokerSocketDir(opts.brokerSocketHostDir);
    if (seenDestinations.has(SANDBOX_BROKER_DIR)) {
      throw new OciConfigValidationError(`duplicate mount for ${SANDBOX_BROKER_DIR}`);
    }
    seenDestinations.add(SANDBOX_BROKER_DIR);
    mounts.push({
      destination: SANDBOX_BROKER_DIR,
      type: "bind",
      source: path.resolve(opts.brokerSocketHostDir),
      options: ["bind", "ro", "nodev", "nosuid", "noexec"],
    });
  }

  for (const roMapped of opts.extraReadOnlyMappedBinds ?? []) {
    const rawDest = roMapped.destination;
    if (!isCanonicalNonRootPosixPath(rawDest)) {
      throw new OciConfigValidationError(
        `invalid extraReadOnlyMappedBinds destination: ${rawDest}`,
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
      dest === workspaceContainerDir ||
      dest === SANDBOX_BROKER_DIR ||
      dest === SANDBOX_CLAUDE_CONFIG_DIR ||
      seenDestinations.has(dest)
    ) {
      throw new OciConfigValidationError(`reserved or duplicate destination: ${dest}`);
    }
    seenDestinations.add(dest);
    mounts.push({
      destination: dest,
      type: "bind",
      source: path.resolve(roMapped.source),
      options: ["bind", "ro", "nodev", "nosuid"],
    });
  }

  const nproc = opts.rlimitNproc ?? S10_DEFAULT_RLIMIT_NPROC;
  const nofile = opts.rlimitNofile ?? S10_DEFAULT_RLIMIT_NOFILE;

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
        { type: "RLIMIT_NOFILE", hard: nofile, soft: nofile },
        { type: "RLIMIT_NPROC", hard: nproc, soft: nproc },
      ],
    },
    root: {
      path: "rootfs",
      readonly: true,
    },
    hostname: "s10-sandbox",
    mounts,
    linux: {
      devices: [],
      namespaces: REQUIRED_NAMESPACES.map((type) => ({ type })),
    },
  };

  validateOciConfigNoDevices(config);
  return config;
}

export type RunscOverlay2Mode = "none" | "root:self";
export type S10RunscSubcommand = "run" | "exec" | "delete" | "kill" | "list" | "state";

export interface BuildS10RunscArgsOptions {
  readonly rootDir: string;
  readonly subcommand: S10RunscSubcommand;
  readonly subcommandArgs?: readonly string[];
  readonly rootless?: true;
  readonly directfs?: boolean;
  readonly overlay2?: RunscOverlay2Mode;
  readonly hostUds?: "open" | "none";
}

export function buildS10RunscArgs(opts: BuildS10RunscArgsOptions): string[] {
  const hostUds = opts.hostUds ?? "open";
  const directfs = opts.directfs ?? true;
  const overlay2: string = opts.overlay2 ?? "root:self";
  const rootless: boolean = opts.rootless ?? true;

  if (!rootless) {
    throw new OciConfigValidationError("S10 forbids non-rootless runsc execution");
  }
  // Runtime guard for untyped callers passing banned "create" despite narrow S10RunscSubcommand union
  if ((opts.subcommand as string) === "create") {
    throw new OciConfigValidationError(
      "runsc --rootless rejects 'create' (exit 128); use 'run' + 'exec' instead",
    );
  }
  if (overlay2 !== "none" && overlay2 !== "root:self") {
    throw new OciConfigValidationError(
      `S10 forbids --overlay2=${overlay2} (#13173/ADR-119 ban on RAM-backed overlayfs)`,
    );
  }

  const args: string[] = [`--root=${path.resolve(opts.rootDir)}`];
  if (opts.subcommand === "run") {
    args.push(
      "--platform=systrap",
      "--ignore-cgroups",
      "--network=none",
      `--host-uds=${hostUds}`,
      `--directfs=${directfs ? "true" : "false"}`,
      `--overlay2=${overlay2}`,
    );
  }
  args.push("--rootless", opts.subcommand, ...(opts.subcommandArgs ?? []));
  return args;
}

function assertNoDeviceNodesOrSymlinksInTree(dirPath: string): void {
  if (!fs.existsSync(dirPath)) return;
  for (const entry of fs.readdirSync(dirPath)) {
    const full = path.join(dirPath, entry);
    const st = fs.lstatSync(full);
    if (st.isSymbolicLink()) {
      throw new OciConfigValidationError(`pre-existing symlink inside rootfs: ${full}`);
    }
    if (st.isCharacterDevice() || st.isBlockDevice()) {
      throw new OciConfigValidationError(`pre-existing device node inside rootfs: ${full}`);
    }
    if (st.isDirectory()) {
      assertNoDeviceNodesOrSymlinksInTree(full);
    }
  }
}

export function collectBinaryExtraRoBinds(
  binaryPaths: readonly string[],
  homeDir: string = os.homedir(),
): string[] {
  const stdPrefixes = ["/usr/", "/bin/", "/sbin/", "/lib/", "/lib64/"];
  const resolvedHome = path.resolve(homeDir);
  let realHome = resolvedHome;
  try {
    realHome = fs.realpathSync(resolvedHome);
  } catch {
    // keep resolvedHome when synthetic homeDir does not exist on disk
  }
  const containerTmpDir = path.posix.join("/", "tmp");
  const broadRoots = new Set<string>([
    "/",
    "/opt",
    "/etc",
    "/srv",
    "/data",
    "/run",
    "/home",
    "/root",
    containerTmpDir,
    "/var",
    "/var/tmp",
    "/var/lib",
    resolvedHome,
    realHome,
    path.join(resolvedHome, ".local"),
    path.join(realHome, ".local"),
    path.join(resolvedHome, ".local", "share"),
    path.join(realHome, ".local", "share"),
    path.join(resolvedHome, ".local", "bin"),
    path.join(realHome, ".local", "bin"),
  ]);

  const seen = new Set<string>();
  const binds: string[] = [];
  for (const rawExec of binaryPaths) {
    if (!rawExec) continue;
    let binPath: string;
    try {
      binPath = fs.realpathSync(rawExec);
    } catch {
      binPath = path.resolve(rawExec);
    }
    if (stdPrefixes.some((p) => binPath.startsWith(p))) continue;
    const binDir = path.dirname(binPath);
    const parent = path.dirname(binDir);
    const candidate = path.basename(binDir) === "bin" ? parent : binDir;
    const chosen = broadRoots.has(path.resolve(candidate)) ? binPath : candidate;
    if (!seen.has(chosen)) {
      seen.add(chosen);
      binds.push(chosen);
    }
  }
  return binds;
}

export function materializeS10OciBundle(
  bundleDir: string,
  config: OciConfig,
  statfsTypeReader: StatfsTypeReader = defaultStatfsTypeReader,
): string {
  validateOciConfigNoDevices(config);
  const rootfsDir = path.resolve(bundleDir, "rootfs");
  fs.mkdirSync(rootfsDir, { recursive: true });
  assertNoDeviceNodesOrSymlinksInTree(rootfsDir);

  const materializedMounts: OciMount[] = [];

  for (const mount of config.mounts) {
    const relDest = mount.destination.replace(/^\/+/, "");
    if (!relDest) {
      materializedMounts.push(mount);
      continue;
    }
    const targetPath = path.resolve(rootfsDir, relDest);
    const relCheck = path.relative(rootfsDir, targetPath);
    if (relCheck.startsWith("..") || path.isAbsolute(relCheck)) {
      throw new OciConfigValidationError(`mount destination escapes rootfs: ${mount.destination}`);
    }

    if (isBindMount(mount)) {
      const mountOpts = mount.options ?? [];
      const isRw = mountOpts.includes("rw") || !mountOpts.includes("ro");
      const isBrokerMount = mount.destination === SANDBOX_BROKER_DIR;
      let linkStat: fs.Stats;
      let realSrc: string;
      let realStat: fs.Stats;
      try {
        linkStat = fs.lstatSync(mount.source);
        realSrc = fs.realpathSync(mount.source);
        realStat = fs.statSync(realSrc);
      } catch {
        throw new OciConfigValidationError(`bind mount source unreadable: ${mount.source}`);
      }
      if ((isRw || isBrokerMount) && linkStat.isSymbolicLink()) {
        throw new OciConfigValidationError(
          `symlink forbidden on writable/broker bind mount source: ${mount.source}`,
        );
      }
      if (realStat.isCharacterDevice() || realStat.isBlockDevice()) {
        throw new OciConfigValidationError(`bind mount source is a device node: ${realSrc}`);
      }
      if (isForbiddenHostSource(realSrc)) {
        throw new OciConfigValidationError(`resolved bind source is forbidden: ${realSrc}`);
      }
      if (isRw) {
        assertBlockBackedFilesystem(realSrc, statfsTypeReader);
      }
      if (realStat.isDirectory()) {
        fs.mkdirSync(targetPath, { recursive: true });
      } else {
        fs.mkdirSync(path.dirname(targetPath), { recursive: true });
        try {
          fs.writeFileSync(targetPath, "", { mode: 0o600, flag: "wx" });
        } catch (err) {
          if (!hasErrnoCode(err, "EEXIST")) {
            throw err;
          }
        }
      }
      materializedMounts.push({
        ...mount,
        source: realSrc,
      });
    } else {
      fs.mkdirSync(targetPath, { recursive: true });
      materializedMounts.push(mount);
    }
  }

  const finalConfig: OciConfig = {
    ...config,
    mounts: materializedMounts,
  };
  validateOciConfigNoDevices(finalConfig);

  const configPath = path.join(path.resolve(bundleDir), "config.json");
  fs.writeFileSync(configPath, `${JSON.stringify(finalConfig, null, 2)}\n`, { mode: 0o600 });
  return configPath;
}

/** Minimal explicit host env keeping `CLAUDE_CODE_PROJECT_DIR_NAME` unset by default. */
export function minimalHostEnv(
  extra: Readonly<Record<string, string>> = {},
): NodeJS.ProcessEnv {
  return {
    NODE_ENV: process.env.NODE_ENV ?? "test",
    PATH: process.env.PATH ?? "/usr/bin:/bin",
    ...extra,
  };
}

export function round2(n: number): number {
  return Math.round(n * 100) / 100;
}

export interface LatencySummary {
  readonly count: number;
  readonly minMs: number;
  readonly p50Ms: number;
  readonly p95Ms: number;
  readonly maxMs: number;
  readonly meanMs: number;
}

export function computePercentile(values: readonly number[], pct: number): number {
  if (!Number.isFinite(pct) || pct < 0 || pct > 100) {
    throw new RangeError(`Percentile must be a finite number in [0, 100] (got ${String(pct)})`);
  }
  if (values.length === 0) return Number.NaN;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.min(
    sorted.length - 1,
    Math.max(0, Math.ceil((pct / 100) * sorted.length) - 1),
  );
  return sorted[idx];
}

export function computeLatencySummary(values: readonly number[]): LatencySummary {
  if (values.length === 0) {
    throw new Error("computeLatencySummary requires at least one measurement");
  }
  for (const v of values) {
    if (!Number.isFinite(v) || v < 0) {
      throw new Error(`Invalid latency sample: ${String(v)}`);
    }
  }
  const sorted = [...values].sort((a, b) => a - b);
  const sum = sorted.reduce((acc, n) => acc + n, 0);
  return {
    count: sorted.length,
    minMs: round2(sorted[0]),
    p50Ms: round2(computePercentile(sorted, 50)),
    p95Ms: round2(computePercentile(sorted, 95)),
    maxMs: round2(sorted[sorted.length - 1]),
    meanMs: round2(sum / sorted.length),
  };
}
