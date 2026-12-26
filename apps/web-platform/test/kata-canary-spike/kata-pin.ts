/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Kata Containers 4.5.0 Supply-Chain Pin,
 * Fail-Closed Pre-Exec Open-FD SHA-256 Verifier, & `virtiofsd` / Cloud Hypervisor Arg Guards (Guard 2).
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
  readonly expectedVersionPrefix?: string;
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
      expectedVersionPrefix: "cloud-hypervisor v54.1",
      sha256: "974c496f604a67b0cb521d4560ebfb9a262a08b5b7e38eb03b6389b56476f21e",
    },
    virtiofsd: {
      logicalName: "virtiofsd",
      archiveMemberPath: "./opt/kata/libexec/virtiofsd",
      expectedVersionPrefix: "virtiofsd 1.15.0",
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
 * Computes SHA-256 from an open file descriptor after rejecting symlinks (`lstatSync` +
 * `O_NOFOLLOW`) and verifying `fstatSync(fd).isFile()` so non-regular files (directories,
 * FIFOs, device nodes, symlinks) fail closed before any execution occurs.
 */
export function verifyOpenFileSha256(filePath: string, expectedSha256: string): string {
  const normalizedExpected = expectedSha256.trim().toLowerCase();
  let lstat: fs.Stats;
  try {
    lstat = fs.lstatSync(filePath);
  } catch (err) {
    throw new KataPinVerificationError(
      "NON_REGULAR_FILE",
      `Cannot stat pinned artifact ${filePath}: ${err instanceof Error ? err.message : String(err)}`,
    );
  }

  if (lstat.isSymbolicLink() || !lstat.isFile()) {
    throw new KataPinVerificationError(
      "NON_REGULAR_FILE",
      `Refusing non-regular or symlinked artifact at ${filePath}`,
    );
  }

  const openFlags = fs.constants.O_RDONLY | (fs.constants.O_NOFOLLOW ?? 0);
  let fd: number;
  try {
    fd = fs.openSync(filePath, openFlags);
  } catch (err) {
    throw new KataPinVerificationError(
      "NON_REGULAR_FILE",
      `Cannot open pinned artifact ${filePath}: ${err instanceof Error ? err.message : String(err)}`,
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

/**
 * Verifies every pinned Kata 4.5.0 binary by open-fd SHA-256 BEFORE invoking `--version`.
 */
export function verifyInstalledKataArtifacts(params: {
  readonly extractedRootDir: string;
  readonly archivePath?: string;
}): VerifiedKataArtifacts {
  const root = path.resolve(params.extractedRootDir);
  let archiveVerified = false;
  if (params.archivePath) {
    verifyOpenFileSha256(params.archivePath, KATA_PIN.archiveSha256);
    archiveVerified = true;
  }

  const clhPath = path.join(root, "opt", "kata", "bin", "cloud-hypervisor");
  const virtiofsdPath = path.join(root, "opt", "kata", "libexec", "virtiofsd");
  const vmlinuxPath = path.join(root, "opt", "kata", "share", "kata-containers", "vmlinux-6.18.62-216");
  const shimPath = path.join(root, "opt", "kata", "runtime-rs", "bin", "containerd-shim-kata-v2");

  // Fail-closed pre-exec SHA-256 verification BEFORE spawning any binary.
  const clhDigest = verifyOpenFileSha256(clhPath, KATA_PIN.binaries["cloud-hypervisor"].sha256);
  const vfsDigest = verifyOpenFileSha256(virtiofsdPath, KATA_PIN.binaries.virtiofsd.sha256);
  const vmlinuxDigest = verifyOpenFileSha256(vmlinuxPath, KATA_PIN.binaries.vmlinux.sha256);
  const shimDigest = verifyOpenFileSha256(shimPath, KATA_PIN.binaries["containerd-shim-kata-v2"].sha256);

  const clhVersion = execFileSync(clhPath, ["--version"], { encoding: "utf8", timeout: 10_000 }).trim();
  const vfsVersion = execFileSync(virtiofsdPath, ["--version"], { encoding: "utf8", timeout: 10_000 }).trim();

  if (clhVersion !== KATA_PIN.binaries["cloud-hypervisor"].expectedVersionPrefix) {
    throw new KataPinVerificationError(
      "VERSION_MISMATCH",
      `Unexpected cloud-hypervisor version: expected "${KATA_PIN.binaries["cloud-hypervisor"].expectedVersionPrefix}", got "${clhVersion}"`,
    );
  }
  if (vfsVersion !== KATA_PIN.binaries.virtiofsd.expectedVersionPrefix) {
    throw new KataPinVerificationError(
      "VERSION_MISMATCH",
      `Unexpected virtiofsd version: expected "${KATA_PIN.binaries.virtiofsd.expectedVersionPrefix}", got "${vfsVersion}"`,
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

/**
 * Extracts all flag-value pairs supporting both `--flag=val` and `--flag val` forms.
 */
function parseFlagValues(argv: readonly string[]): Map<string, string[]> {
  const result = new Map<string, string[]>();
  const add = (flag: string, value: string): void => {
    const existing = result.get(flag);
    if (existing) existing.push(value);
    else result.set(flag, [value]);
  };

  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (!token.startsWith("--")) continue;
    const eqIdx = token.indexOf("=");
    if (eqIdx !== -1) {
      add(token.slice(0, eqIdx), token.slice(eqIdx + 1));
    } else {
      const next = argv[i + 1];
      if (next !== undefined && !next.startsWith("--")) {
        add(token, next);
        i += 1;
      } else {
        add(token, "true");
      }
    }
  }
  return result;
}

/**
 * Guard 2 validator for `virtiofsd` argv:
 *   - Requires `--sandbox=namespace` (rejects `none`, `chroot`, or missing/multiple values)
 *   - Requires `--seccomp=kill` (rejects `none`, `log`, `trap`, or missing)
 *   - Requires `--announce-submounts` (rejects `--no-announce-submounts` or missing)
 *   - Requires a canonical absolute `--shared-dir` that is not `/` or `/dev` or `/dev/*`
 *   - Requires a non-empty `--socket-path`
 */
export function validateVirtiofsdArgs(argv: readonly string[]): void {
  const flags = parseFlagValues(argv);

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

  if (flags.has("--no-announce-submounts") || !flags.has("--announce-submounts")) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      "virtiofsd must enable --announce-submounts and never pass --no-announce-submounts",
    );
  }

  const sharedDirs = flags.get("--shared-dir") ?? [];
  if (sharedDirs.length !== 1) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd must specify exactly one --shared-dir (got: ${sharedDirs.length})`,
    );
  }
  const rawShared = sharedDirs[0];
  if (!rawShared.startsWith("/")) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd --shared-dir must be an absolute path: ${rawShared}`,
    );
  }
  const normalizedShared = path.posix.normalize(rawShared);
  if (
    normalizedShared === "/" ||
    normalizedShared === "/dev" ||
    normalizedShared.startsWith("/dev/") ||
    normalizedShared === "/proc" ||
    normalizedShared.startsWith("/proc/") ||
    normalizedShared === "/sys" ||
    normalizedShared.startsWith("/sys/")
  ) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd --shared-dir refuses sensitive host root/device path: ${rawShared}`,
    );
  }

  const sockets = flags.get("--socket-path") ?? [];
  if (sockets.length !== 1 || !sockets[0].startsWith("/")) {
    throw new KataPinVerificationError(
      "VIRTIOFSD_ARGS_REJECTED",
      `virtiofsd must specify an absolute --socket-path (got: ${JSON.stringify(sockets)})`,
    );
  }
}

const FORBIDDEN_CLH_FLAGS = new Set<string>([
  "--device",
  "--vdpa",
  "--pmem",
  "--generic-vhost-user",
  "--user-device",
  "--tpm",
]);

/**
 * Guard 2 validator for Cloud Hypervisor argv:
 *   - Rejects host PCI/VFIO/vDPA/PMEM/TPM/vhost-user passthrough flags
 *   - Rejects any `--disk` path pointing to host `/dev/*`, `/proc/*`, `/sys/*`, or relative paths
 *   - Requires `--kernel` pointing to pinned `vmlinux-6.18.62-216`
 *   - Requires `--memory` with `shared=on` whenever `--fs` (virtiofs) is present
 *   - Requires `--vsock` with numeric `cid >= 3` and absolute `socket=`
 */
export function validateClhArgs(argv: readonly string[]): void {
  const flags = parseFlagValues(argv);

  for (const forbidden of FORBIDDEN_CLH_FLAGS) {
    if (flags.has(forbidden)) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor argv contains forbidden host-device passthrough flag: ${forbidden}`,
      );
    }
  }

  const kernels = flags.get("--kernel") ?? [];
  if (kernels.length !== 1 || !kernels[0].endsWith("vmlinux-6.18.62-216")) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --kernel must point to pinned vmlinux-6.18.62-216 (got: ${JSON.stringify(kernels)})`,
    );
  }

  const disks = flags.get("--disk") ?? [];
  if (disks.length === 0) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      "Cloud Hypervisor must attach at least one read-only runtime --disk image",
    );
  }
  for (const diskSpec of disks) {
    const pathPart = diskSpec
      .split(",")
      .map((part) => part.trim())
      .find((part) => part.startsWith("path="));
    if (!pathPart) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --disk entry missing path=: ${diskSpec}`,
      );
    }
    const diskPath = pathPart.slice("path=".length);
    if (!diskPath.startsWith("/")) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --disk path must be absolute: ${diskPath}`,
      );
    }
    const normDisk = path.posix.normalize(diskPath);
    if (
      normDisk === "/" ||
      normDisk === "/dev" ||
      normDisk.startsWith("/dev/") ||
      normDisk === "/proc" ||
      normDisk.startsWith("/proc/") ||
      normDisk === "/sys" ||
      normDisk.startsWith("/sys/")
    ) {
      throw new KataPinVerificationError(
        "CLH_ARGS_REJECTED",
        `Cloud Hypervisor --disk refuses host device/system path: ${diskPath}`,
      );
    }
  }

  const fsEntries = flags.get("--fs") ?? [];
  const memories = flags.get("--memory") ?? [];
  if (memories.length !== 1) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor must specify --memory exactly once (got: ${memories.length})`,
    );
  }
  if (fsEntries.length > 0 && !/(?:^|,)shared=on(?:,|$)/.test(memories[0])) {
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
  const vsockSpec = vsocks[0];
  const cidMatch = vsockSpec.match(/(?:^|,)cid=(\d+)(?:,|$)/);
  const sockMatch = vsockSpec.match(/(?:^|,)socket=([^,]+)(?:,|$)/);
  const cid = cidMatch ? Number.parseInt(cidMatch[1], 10) : NaN;
  if (!Number.isFinite(cid) || cid < 3 || !sockMatch || !sockMatch[1].startsWith("/")) {
    throw new KataPinVerificationError(
      "CLH_ARGS_REJECTED",
      `Cloud Hypervisor --vsock requires cid>=3 and absolute socket=: ${vsockSpec}`,
    );
  }
}
