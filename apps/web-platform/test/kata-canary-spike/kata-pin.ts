/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Kata Containers 4.5.0 Supply-Chain Pin,
 * Fail-Closed Pre-Exec Open-FD SHA-256 Verifier, & Strict Allowlist `virtiofsd` /
 * Cloud Hypervisor Arg Guards (Guard 2).
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero host mutations.
 */
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

export type SupportedKataArch = "amd64";

export interface KataBinaryPin {
  readonly logicalName: "cloud-hypervisor" | "virtiofsd" | "vmlinux" | "containerd-shim-kata-v2";
  readonly archiveMemberPath: string;
  readonly expectedVersion?: string;
  readonly sha256: string;
}

export interface KataReleasePin {
  readonly releaseTag: string;
  readonly publishedAtUtc: string;
  readonly upstreamMinVersion: string;
  readonly virtiofsdAlignCommit: string;
  readonly virtiofsdAlignSubject: string;
  readonly commitsAheadOfCommit: number;
  readonly guestKernelRelease: string;
  readonly archiveFileName: string;
  readonly archiveDownloadUrl: string;
  readonly archiveSha256: string;
  readonly binaries: Readonly<Record<KataBinaryPin["logicalName"], KataBinaryPin>>;
}

/**
 * Verified official Kata Containers 4.5.0 static release pin (`2026-12-18T16:44:04Z`),
 * `ahead_by: 2413` past `3.31.0` and `ahead_by: 2519` past commit
 * `555b7738fe2f699af6d57712cf75330f012b4e3b` ("runtime-rs: align virtiofsd args on runtime-go").
 */
export const KATA_PIN: KataReleasePin = {
  releaseTag: "4.5.0",
  publishedAtUtc: "2026-12-18T16:44:04Z",
  upstreamMinVersion: "3.31.0",
  virtiofsdAlignCommit: "555b7738fe2f699af6d57712cf75330f012b4e3b",
  virtiofsdAlignSubject: "runtime-rs: align virtiofsd args on runtime-go",
  commitsAheadOfCommit: 2519,
  guestKernelRelease: "6.18.62",
  archiveFileName: "kata-static-4.5.0-amd64.tar.zst",
  archiveDownloadUrl:
    "https://github.com/kata-containers/kata-containers/releases/download/4.5.0/kata-static-4.5.0-amd64.tar.zst",
  archiveSha256: "959bbddf993cfb1d6ea2be6f1247f580d0ce6a27e6e1f63a9622b0cb751e10ad",
  binaries: {
    "cloud-hypervisor": {
      logicalName: "cloud-hypervisor",
      archiveMemberPath: "./opt/kata/bin/cloud-hypervisor",
      expectedVersion: "cloud-hypervisor v54.1",
      sha256: "974c496f604a67b0cb521d4560ebfb9a262a08b5b7e38eb03b6389b56476f21e",
    },
    virtiofsd: {
      logicalName: "virtiofsd",
      archiveMemberPath: "./opt/kata/libexec/virtiofsd",
      expectedVersion: "virtiofsd 1.15.0",
      sha256: "008d5bae96c30a508b8ad75f743060b110abe7b9cee0112c4acb815ce6124781",
    },
    vmlinux: {
      logicalName: "vmlinux",
      archiveMemberPath: "./opt/kata/share/kata-containers/vmlinux-6.18.62-216",
      sha256: "7556d75e571de7b40dfb4ab61929d7cd83516ad0994ad94eb8230962688764d6",
    },
    "containerd-shim-kata-v2": {
      logicalName: "containerd-shim-kata-v2",
      archiveMemberPath: "./opt/kata/runtime-rs/bin/containerd-shim-kata-v2",
      sha256: "a0dd8535230571aecbd87178946b72c68ed7df4b5f98a4decd6a9630e2b267c7",
    },
  },
};

export type KataPinErrorCode =
  | "UNSUPPORTED_ARCH"
  | "NON_REGULAR_FILE"
  | "SHA256_MISMATCH"
  | "VERSION_MISMATCH"
  | "VIRTIOFSD_ARGS_REJECTED"
  | "CLH_ARGS_REJECTED";

export class KataPinVerificationError extends Error {
  readonly code: KataPinErrorCode;

  constructor(code: KataPinErrorCode, message: string) {
    super(message);
    this.name = "KataPinVerificationError";
    this.code = code;
  }
}

export function normalizeKataArch(nodeArch: string): SupportedKataArch {
  if (nodeArch === "x64" || nodeArch === "x86_64" || nodeArch === "amd64") {
    return "amd64";
  }
  throw new KataPinVerificationError(
    "UNSUPPORTED_ARCH",
    `Unsupported architecture for pinned Kata ${KATA_PIN.releaseTag}: ${nodeArch}`,
  );
}

/**
 * Computes SHA-256 directly from an open file descriptor opened atomically with
 * `O_RDONLY | O_NOFOLLOW | O_NONBLOCK` (zero check-then-open TOCTOU race and zero
 * FIFO open-block hazard), verifying `fstatSync(fd).isFile()` before reading any bytes.
 */
export function verifyOpenFileSha256(filePath: string, expectedSha256: string): string {
  const normalizedExpected = expectedSha256.trim().toLowerCase();
  if (!/^[a-f0-9]{64}$/.test(normalizedExpected)) {
    throw new KataPinVerificationError(
      "SHA256_MISMATCH",
      `Invalid expected SHA-256 digest format for ${filePath}`,
    );
  }

  const noFollow = fs.constants.O_NOFOLLOW;
  if (typeof noFollow !== "number" || noFollow === 0) {
    throw new KataPinVerificationError(
      "NON_REGULAR_FILE",
      `Platform lacks O_NOFOLLOW support required to safely open ${filePath}`,
    );
  }
  const openFlags = fs.constants.O_RDONLY | noFollow | (fs.constants.O_NONBLOCK ?? 0);

  let fd: number;
  try {
    fd = fs.openSync(filePath, openFlags);
  } catch (err) {
    throw new KataPinVerificationError(
      "NON_REGULAR_FILE",
      `Cannot safely open pinned regular file ${filePath}: ${err instanceof Error ? err.message : String(err)}`,
    );
  }

  try {
    const stat = fs.fstatSync(fd);
    if (!stat.isFile()) {
      throw new KataPinVerificationError(
        "NON_REGULAR_FILE",
        `Open file descriptor for ${filePath} is not a regular file`,
      );
    }

    const hash = createHash("sha256");
    const chunk = Buffer.allocUnsafe(64 * 1024);
    let offset = 0;
    for (;;) {
      const bytesRead = fs.readSync(fd, chunk, 0, chunk.length, offset);
      if (bytesRead === 0) break;
      hash.update(chunk.subarray(0, bytesRead));
      offset += bytesRead;
    }

    const actual = hash.digest("hex");
    if (actual !== normalizedExpected) {
      throw new KataPinVerificationError(
        "SHA256_MISMATCH",
        `SHA-256 mismatch for ${filePath}: expected ${normalizedExpected}, got ${actual}`,
      );
    }
    return actual;
  } finally {
    fs.closeSync(fd);
  }
}

export interface VerifiedKataArtifacts {
  readonly releaseTag: string;
  readonly cloudHypervisorPath: string;
  readonly cloudHypervisorVersion: string;
  readonly virtiofsdPath: string;
  readonly virtiofsdVersion: string;
  readonly vmlinuxPath: string;
  readonly shimPath: string;
  readonly archiveVerified: boolean;
  readonly digests: Readonly<Record<KataBinaryPin["logicalName"], string>>;
}

function resolveMemberPath(root: string, logicalName: KataBinaryPin["logicalName"]): string {
  const rel = KATA_PIN.binaries[logicalName].archiveMemberPath.replace(/^\.\//, "");
  return path.join(root, rel);
}

/**
 * Verifies host architecture and every pinned Kata 4.5.0 binary by open-fd SHA-256
 * BEFORE invoking `--version`.
 */
export function verifyInstalledKataArtifacts(params: {
  readonly extractedRootDir: string;
  readonly archivePath?: string;
}): VerifiedKataArtifacts {
  normalizeKataArch(process.arch);
  const root = path.resolve(params.extractedRootDir);
  let archiveVerified = false;
  if (params.archivePath) {
    verifyOpenFileSha256(params.archivePath, KATA_PIN.archiveSha256);
    archiveVerified = true;
  }

  const clhPath = resolveMemberPath(root, "cloud-hypervisor");
  const virtiofsdPath = resolveMemberPath(root, "virtiofsd");
  const vmlinuxPath = resolveMemberPath(root, "vmlinux");
  const shimPath = resolveMemberPath(root, "containerd-shim-kata-v2");

  // Fail-closed pre-exec SHA-256 verification BEFORE spawning any binary.
  const clhDigest = verifyOpenFileSha256(clhPath, KATA_PIN.binaries["cloud-hypervisor"].sha256);
  const vfsDigest = verifyOpenFileSha256(virtiofsdPath, KATA_PIN.binaries.virtiofsd.sha256);
  const vmlinuxDigest = verifyOpenFileSha256(vmlinuxPath, KATA_PIN.binaries.vmlinux.sha256);
  const shimDigest = verifyOpenFileSha256(
    shimPath,
    KATA_PIN.binaries["containerd-shim-kata-v2"].sha256,
  );

  let clhVersion: string;
  let vfsVersion: string;
  try {
    clhVersion = execFileSync(clhPath, ["--version"], { encoding: "utf8", timeout: 10_000 }).trim();
    vfsVersion = execFileSync(virtiofsdPath, ["--version"], {
      encoding: "utf8",
      timeout: 10_000,
    }).trim();
  } catch (err) {
    throw new KataPinVerificationError(
      "VERSION_MISMATCH",
      `Failed to query pinned Kata binary version: ${err instanceof Error ? err.message : String(err)}`,
    );
  }

  if (clhVersion !== KATA_PIN.binaries["cloud-hypervisor"].expectedVersion) {
    throw new KataPinVerificationError(
      "VERSION_MISMATCH",
      `Unexpected cloud-hypervisor version: expected "${KATA_PIN.binaries["cloud-hypervisor"].expectedVersion}", got "${clhVersion}"`,
    );
  }
  if (vfsVersion !== KATA_PIN.binaries.virtiofsd.expectedVersion) {
    throw new KataPinVerificationError(
      "VERSION_MISMATCH",
      `Unexpected virtiofsd version: expected "${KATA_PIN.binaries.virtiofsd.expectedVersion}", got "${vfsVersion}"`,
    );
  }

  return {
    releaseTag: KATA_PIN.releaseTag,
    cloudHypervisorPath: clhPath,
    cloudHypervisorVersion: clhVersion,
    virtiofsdPath,
    virtiofsdVersion: vfsVersion,
    vmlinuxPath,
    shimPath,
    archiveVerified,
    digests: {
      "cloud-hypervisor": clhDigest,
      virtiofsd: vfsDigest,
      vmlinux: vmlinuxDigest,
      "containerd-shim-kata-v2": shimDigest,
    },
  };
}

const SENSITIVE_HOST_ROOTS = new Set<string>([
  "/",
  "/dev",
  "/proc",
  "/sys",
  "/etc",
  "/root",
  "/home",
  "/var",
  "/run",
  "/usr",
  "/boot",
]);

function assertSafeCanonicalHostPath(
  rawPath: string,
  code: "VIRTIOFSD_ARGS_REJECTED" | "CLH_ARGS_REJECTED",
  label: string,
): string {
  if (!rawPath || !rawPath.startsWith("/")) {
    throw new KataPinVerificationError(code, `${label} must be an absolute path: ${rawPath}`);
  }
  if (rawPath.split("/").includes("..")) {
    throw new KataPinVerificationError(
      code,
      `${label} must not contain parent traversal segments (..): ${rawPath}`,
    );
  }
  const norm = path.posix.normalize(rawPath).replace(/\/+$/, "") || "/";
  if (SENSITIVE_HOST_ROOTS.has(norm)) {
    throw new KataPinVerificationError(
      code,
      `${label} refuses sensitive host root/system path: ${rawPath}`,
    );
  }
  for (const forbiddenPrefix of ["/dev/", "/proc/", "/sys/", "/etc/", "/root/", "/boot/"]) {
    if (norm.startsWith(forbiddenPrefix)) {
      throw new KataPinVerificationError(
        code,
        `${label} refuses sensitive host device/system path: ${rawPath}`,
      );
    }
  }
  return norm;
}

/**
 * Strict allowlist argv parser: rejects any unknown flag, single-dash flag (`-o`, etc.),
 * unexpected value on a bare boolean flag, or stray positional token (closing Cloud Hypervisor
 * variadic `--disk` / `virtiofsd -o` bypasses).
 */
function parseStrictAllowlistedArgv(
  argv: readonly string[],
  spec: {
    readonly valueFlags: ReadonlySet<string>;
    readonly boolFlags: ReadonlySet<string>;
    readonly errorCode: "VIRTIOFSD_ARGS_REJECTED" | "CLH_ARGS_REJECTED";
    readonly toolName: string;
  },
): Map<string, string[]> {
  const result = new Map<string, string[]>();
  const add = (flag: string, value: string): void => {
    const existing = result.get(flag);
    if (existing) existing.push(value);
    else result.set(flag, [value]);
  };

  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (!token.startsWith("--")) {
      throw new KataPinVerificationError(
        spec.errorCode,
        `${spec.toolName} argv contains unexpected short flag or positional token: ${token}`,
      );
    }
    const eqIdx = token.indexOf("=");
    if (eqIdx !== -1) {
      const flag = token.slice(0, eqIdx);
      const val = token.slice(eqIdx + 1);
      if (spec.boolFlags.has(flag)) {
        throw new KataPinVerificationError(
          spec.errorCode,
          `${spec.toolName} boolean flag ${flag} must not carry an =value suffix: ${token}`,
        );
      }
      if (!spec.valueFlags.has(flag)) {
        throw new KataPinVerificationError(
          spec.errorCode,
          `${spec.toolName} argv contains non-allowlisted flag: ${flag}`,
        );
      }
      add(flag, val);
    } else if (spec.boolFlags.has(token)) {
      add(token, "true");
    } else if (spec.valueFlags.has(token)) {
      const next = argv[i + 1];
      if (next === undefined || next.startsWith("-")) {
        throw new KataPinVerificationError(
          spec.errorCode,
          `${spec.toolName} flag ${token} is missing its value`,
        );
      }
      add(token, next);
      i += 1;
    } else {
      throw new KataPinVerificationError(
        spec.errorCode,
        `${spec.toolName} argv contains non-allowlisted flag: ${token}`,
      );
    }
  }

  return result;
}

/**
 * Parses a comma-separated Cloud Hypervisor `k=v,...` spec, rejecting duplicate keys or
 * malformed pairs so suffix overrides (`path=/ok,path=/dev/nvme0n1`) fail closed.
 */
function parseCommaKv(
  rawSpec: string,
  flagName: string,
): Map<string, string> {
  const map = new Map<string, string>();
  const parts = rawSpec.split(",");
  for (const rawPart of parts) {
    const part = rawPart.trim();
    const eq = part.indexOf("=");
    if (eq <= 0) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor ${flagName} contains malformed key=value segment: ${part}`,
      );
    }
    const key = part.slice(0, eq);
    const value = part.slice(eq + 1);
    if (map.has(key)) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor ${flagName} contains duplicate key "${key}": ${rawSpec}`,
      );
    }
    map.set(key, value);
  }
  return map;
}

const ALLOWED_VIRTIOFSD_VALUE_FLAGS = new Set<string>([
  "--shared-dir",
  "--socket-path",
  "--sandbox",
  "--seccomp",
  "--cache",
]);

const ALLOWED_VIRTIOFSD_BOOL_FLAGS = new Set<string>(["--announce-submounts"]);

/**
 * Guard 2 strict allowlist validator for `virtiofsd` argv:
 *   - Rejects any non-allowlisted flag, `-o` compat flag, or stray positional token
 *   - Requires `--sandbox=namespace` exactly once
 *   - Requires `--seccomp=kill` exactly once
 *   - Requires bare `--announce-submounts` exactly once (rejects `=false` or missing)
 *   - Requires canonical absolute non-sensitive `--shared-dir` and `--socket-path`
 */
export function validateVirtiofsdArgs(argv: readonly string[]): void {
  const flags = parseStrictAllowlistedArgv(argv, {
    valueFlags: ALLOWED_VIRTIOFSD_VALUE_FLAGS,
    boolFlags: ALLOWED_VIRTIOFSD_BOOL_FLAGS,
    errorCode: "VIRTIOFSD_ARGS_REJECTED",
    toolName: "virtiofsd",
  });

  const sandboxes = flags.get("--sandbox") ?? [];
  if (sandboxes.length !== 1 || sandboxes[0] !== "namespace") {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd must specify --sandbox=namespace exactly once (got: ${JSON.stringify(sandboxes)})`,
    );
  }

  const seccomps = flags.get("--seccomp") ?? [];
  if (seccomps.length !== 1 || seccomps[0] !== "kill") {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd must specify --seccomp=kill exactly once (got: ${JSON.stringify(seccomps)})`,
    );
  }

  const announce = flags.get("--announce-submounts") ?? [];
  if (announce.length !== 1 || announce[0] !== "true") {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      "virtiofsd must enable --announce-submounts exactly once",
    );
  }

  const caches = flags.get("--cache") ?? [];
  if (caches.length > 1 || (caches.length === 1 && !["auto", "always", "never", "metadata"].includes(caches[0]))) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd --cache policy invalid: ${JSON.stringify(caches)}`,
    );
  }

  const sharedDirs = flags.get("--shared-dir") ?? [];
  if (sharedDirs.length !== 1) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd must specify exactly one --shared-dir (got: ${sharedDirs.length})`,
    );
  }
  assertSafeCanonicalHostPath(sharedDirs[0], "VIRTIOFSD_ARGS_REJECTED", "virtiofsd --shared-dir");

  const sockets = flags.get("--socket-path") ?? [];
  if (sockets.length !== 1) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd must specify exactly one --socket-path (got: ${sockets.length})`,
    );
  }
  assertSafeCanonicalHostPath(sockets[0], "VIRTIOFSD_ARGS_REJECTED", "virtiofsd --socket-path");
}

const ALLOWED_CLH_VALUE_FLAGS = new Set<string>([
  "--kernel",
  "--cmdline",
  "--cpus",
  "--memory",
  "--disk",
  "--fs",
  "--vsock",
  "--console",
  "--serial",
]);

const ALLOWED_CLH_BOOL_FLAGS = new Set<string>();

/**
 * Guard 2 strict allowlist validator for Cloud Hypervisor argv:
 *   - Allowlists ONLY `--kernel`, `--cmdline`, `--cpus`, `--memory`, `--disk`, `--fs`,
 *     `--vsock`, `--console`, `--serial` (automatically rejecting `--device`, `--vdpa`,
 *     `--pmem`, `--api-socket`, `--seccomp`, `--net`, `--memory-zone`, and variadic/positional injections)
 *   - Rejects duplicate comma keys inside `--disk`, `--fs`, `--memory`, `--vsock`, `--cpus`
 *   - Requires canonical absolute `--kernel` with exact basename `vmlinux-6.18.62-216`
 *   - Requires `--console=off` and `--serial=tty` (blocks `--serial file=/host/path`)
 *   - Validates `--cmdline` mounts `root=/dev/vda ro` with `init=/sbin/kata-init`
 *   - Requires `image_type=raw`, safe host paths, zero `vhost_user`/`fd`/`socket` on `--disk`,
 *     and at least one `readonly=on` rootfs disk
 *   - Requires `--memory ...,shared=on` whenever `--fs` is attached
 *   - Requires `--vsock` with `cid >= 3` and safe canonical `socket=`
 */
export function validateClhArgs(argv: readonly string[]): void {
  const flags = parseStrictAllowlistedArgv(argv, {
    valueFlags: ALLOWED_CLH_VALUE_FLAGS,
    boolFlags: ALLOWED_CLH_BOOL_FLAGS,
    errorCode: "CLH_ARGS_REJECTED",
    toolName: "Cloud Hypervisor",
  });

  const kernels = flags.get("--kernel") ?? [];
  if (kernels.length !== 1) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor must specify --kernel exactly once (got: ${kernels.length})`,
    );
  }
  const normKernel = assertSafeCanonicalHostPath(
    kernels[0],
    "CLH_ARGS_REJECTED",
    "Cloud Hypervisor --kernel",
  );
  if (path.posix.basename(normKernel) !== "vmlinux-6.18.62-216") {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --kernel basename must be vmlinux-6.18.62-216 (got: ${normKernel})`,
    );
  }

  const cmdlines = flags.get("--cmdline") ?? [];
  if (cmdlines.length !== 1) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor must specify --cmdline exactly once (got: ${cmdlines.length})`,
    );
  }
  const ALLOWED_CMDLINE_TOKENS = new Set<string>([
    "console=ttyS0",
    "root=/dev/vda",
    "ro",
    "rootfstype=ext4",
    "init=/sbin/kata-init",
    "s1b_ws=virtiofs",
    "s1b_ws=blk",
    "quiet",
  ]);
  const rawCmdTokens = cmdlines[0].trim().split(/\s+/);
  const cmdTokens = new Set<string>();
  for (const tok of rawCmdTokens) {
    if (!ALLOWED_CMDLINE_TOKENS.has(tok) || cmdTokens.has(tok)) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --cmdline contains disallowed or duplicate token: ${tok}`,
      );
    }
    cmdTokens.add(tok);
  }
  const wsModeCount = (cmdTokens.has("s1b_ws=virtiofs") ? 1 : 0) + (cmdTokens.has("s1b_ws=blk") ? 1 : 0);
  if (
    !cmdTokens.has("root=/dev/vda") ||
    !cmdTokens.has("ro") ||
    !cmdTokens.has("init=/sbin/kata-init") ||
    wsModeCount !== 1
  ) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --cmdline missing required hardened boot tokens: ${cmdlines[0]}`,
    );
  }

  const cpus = flags.get("--cpus") ?? [];
  if (cpus.length !== 1) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor must specify --cpus exactly once (got: ${cpus.length})`,
    );
  }
  const cpuKv = parseCommaKv(cpus[0], "--cpus");
  const bootCpuStr = cpuKv.get("boot") ?? "";
  const bootCpus = /^\d+$/.test(bootCpuStr) ? Number.parseInt(bootCpuStr, 10) : NaN;
  if (!Number.isFinite(bootCpus) || bootCpus < 1) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --cpus requires numeric boot>=1: ${cpus[0]}`,
    );
  }

  const consoles = flags.get("--console") ?? [];
  if (consoles.length !== 1 || consoles[0] !== "off") {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --console must be off (got: ${JSON.stringify(consoles)})`,
    );
  }

  const serials = flags.get("--serial") ?? [];
  if (serials.length !== 1 || serials[0] !== "tty") {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --serial must be tty (got: ${JSON.stringify(serials)})`,
    );
  }

  const disks = flags.get("--disk") ?? [];
  if (disks.length === 0) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      "Cloud Hypervisor must attach at least one read-only runtime --disk image",
    );
  }
  for (let idx = 0; idx < disks.length; idx += 1) {
    const diskSpec = disks[idx];
    const kv = parseCommaKv(diskSpec, "--disk");
    if (kv.has("vhost_user") || kv.has("fd") || kv.has("socket")) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --disk forbids vhost_user/fd/socket overrides: ${diskSpec}`,
      );
    }
    const diskPath = kv.get("path");
    if (!diskPath) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --disk entry missing path=: ${diskSpec}`,
      );
    }
    assertSafeCanonicalHostPath(diskPath, "CLH_ARGS_REJECTED", "Cloud Hypervisor --disk");
    if (kv.get("image_type") !== "raw") {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --disk requires image_type=raw: ${diskSpec}`,
      );
    }
    if (idx === 0 && kv.get("readonly") !== "on") {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor primary rootfs --disk (disks[0]) must have readonly=on: ${diskSpec}`,
      );
    }
  }

  const fsEntries = flags.get("--fs") ?? [];
  for (const fsSpec of fsEntries) {
    const kv = parseCommaKv(fsSpec, "--fs");
    const fsSock = kv.get("socket");
    if (!fsSock) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --fs missing socket=: ${fsSpec}`,
      );
    }
    assertSafeCanonicalHostPath(fsSock, "CLH_ARGS_REJECTED", "Cloud Hypervisor --fs socket");
  }

  const memories = flags.get("--memory") ?? [];
  if (memories.length !== 1) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor must specify --memory exactly once (got: ${memories.length})`,
    );
  }
  const memKv = parseCommaKv(memories[0], "--memory");
  if (fsEntries.length > 0 && memKv.get("shared") !== "on") {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --fs (virtiofs) requires --memory ...,shared=on (got: ${memories[0]})`,
    );
  }

  const vsocks = flags.get("--vsock") ?? [];
  if (vsocks.length !== 1) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor must specify --vsock exactly once (got: ${vsocks.length})`,
    );
  }
  const vsockKv = parseCommaKv(vsocks[0], "--vsock");
  const cidStr = vsockKv.get("cid") ?? "";
  const cid = /^\d+$/.test(cidStr) ? Number.parseInt(cidStr, 10) : NaN;
  const vsockSock = vsockKv.get("socket") ?? "";
  if (!Number.isFinite(cid) || cid < 3) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --vsock requires numeric cid>=3: ${vsocks[0]}`,
    );
  }
  assertSafeCanonicalHostPath(vsockSock, "CLH_ARGS_REJECTED", "Cloud Hypervisor --vsock socket");
}
