/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Self-Contained gVisor `runsc`
 * Supply-Chain Pin, Fail-Closed Pre-Exec SHA-256 Verifier, & Block-Backed Filesystem Guard.
 *
 * Strictly quarantined under `apps/web-platform/test/s6-redteam-isolation-spike/`.
 * Zero production or cross-spike imports. Mirrors pinned `release-20261226.0` digests
 * locked in `ADR-355` (`S1a-10`, `OC-1`, `S5-1`, `S6-2`).
 */
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

export type SupportedRunscArch = "x86_64" | "aarch64";

export interface RunscReleasePin {
  readonly releaseTag: string;
  readonly publishedAtUtc: string;
  readonly cve202696812FixCommit: string;
  readonly binarySha256: Readonly<Partial<Record<SupportedRunscArch, string>>>;
}

export const RUNSC_PIN: RunscReleasePin = {
  releaseTag: "release-20261226.0",
  publishedAtUtc: "2026-12-26T00:37:17Z",
  cve202696812FixCommit: "573a9e73cf844f9196cbdf776d6a98836b5c0f5c",
  binarySha256: {
    x86_64: "06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4",
  },
};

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

export class RunscPinVerificationError extends Error {
  readonly code: "UNSUPPORTED_ARCH" | "SHA256_MISMATCH" | "VERSION_MISMATCH" | "BINARY_UNREADABLE";

  constructor(
    code: "UNSUPPORTED_ARCH" | "SHA256_MISMATCH" | "VERSION_MISMATCH" | "BINARY_UNREADABLE",
    message: string,
  ) {
    super(message);
    this.name = "RunscPinVerificationError";
    this.code = code;
  }
}

export class TmpfsBenchmarkTrapError extends Error {
  readonly fsMagic: number;
  readonly fsName: string;

  constructor(targetPath: string, fsMagic: number) {
    const fsName = KNOWN_FS_NAMES[fsMagic] ?? `fs_magic_0x${fsMagic.toString(16)}`;
    super(`Refusing to run S6 workspace on RAM-backed filesystem (${fsName}) at ${targetPath}`);
    this.name = "TmpfsBenchmarkTrapError";
    this.fsMagic = fsMagic;
    this.fsName = fsName;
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

export function normalizeRunscArch(nodeArch: string): SupportedRunscArch {
  if (nodeArch === "x64" || nodeArch === "x86_64") return "x86_64";
  if (nodeArch === "arm64" || nodeArch === "aarch64") return "aarch64";
  throw new RunscPinVerificationError(
    "UNSUPPORTED_ARCH",
    `Unsupported architecture for pinned runsc ${RUNSC_PIN.releaseTag}: ${nodeArch}`,
  );
}

export function computeFileSha256(filePath: string): string {
  let fd: number;
  try {
    fd = fs.openSync(filePath, "r");
  } catch (err) {
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Unable to open file for SHA-256 verification: ${filePath} (${err instanceof Error ? err.message : String(err)})`,
    );
  }
  try {
    const st = fs.fstatSync(fd);
    if (!st.isFile()) {
      throw new RunscPinVerificationError("BINARY_UNREADABLE", `Not a regular file: ${filePath}`);
    }
    const hash = createHash("sha256");
    const buf = Buffer.allocUnsafe(64 * 1024);
    for (;;) {
      const n = fs.readSync(fd, buf, 0, buf.length, null);
      if (n <= 0) break;
      hash.update(buf.subarray(0, n));
    }
    return hash.digest("hex");
  } finally {
    fs.closeSync(fd);
  }
}

export function assertRunscVersionOutput(stdout: string): string {
  const m = stdout.match(/runsc version\s+(release-\d{8}\.\d+)(?:\s|$)/i);
  if (!m) {
    throw new RunscPinVerificationError(
      "VERSION_MISMATCH",
      `Unable to parse runsc release tag from output: ${stdout.trim().slice(0, 160)}`,
    );
  }
  if (m[1] !== RUNSC_PIN.releaseTag) {
    throw new RunscPinVerificationError(
      "VERSION_MISMATCH",
      `runsc version ${m[1]} != pinned ${RUNSC_PIN.releaseTag}`,
    );
  }
  return m[1];
}

export interface VerifiedRunscBinary {
  readonly binaryPath: string;
  readonly binarySha256: string;
  readonly releaseTag: string;
  readonly pinVerified: true;
}

export function verifyInstalledRunscBinary(opts: {
  readonly binaryPath: string;
  readonly arch?: SupportedRunscArch;
}): VerifiedRunscBinary {
  const arch = opts.arch ?? normalizeRunscArch(process.arch);
  const expectedSha = RUNSC_PIN.binarySha256[arch];
  if (!expectedSha) {
    throw new RunscPinVerificationError(
      "UNSUPPORTED_ARCH",
      `No pinned binary SHA-256 configured for ${arch}`,
    );
  }

  const binaryPath = path.resolve(opts.binaryPath);
  const binarySha256 = computeFileSha256(binaryPath);
  if (binarySha256 !== expectedSha) {
    throw new RunscPinVerificationError(
      "SHA256_MISMATCH",
      `runsc (${arch}) SHA-256 mismatch: expected ${expectedSha}, got ${binarySha256}`,
    );
  }

  let versionStdout: string;
  try {
    versionStdout = execFileSync(binaryPath, ["--version"], { encoding: "utf8", timeout: 5_000 });
  } catch (err) {
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Failed to execute ${binaryPath} --version (${err instanceof Error ? err.message : String(err)})`,
    );
  }
  const releaseTag = assertRunscVersionOutput(versionStdout);
  return { binaryPath, binarySha256, releaseTag, pinVerified: true };
}
