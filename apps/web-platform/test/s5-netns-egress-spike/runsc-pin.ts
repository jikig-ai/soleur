/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Self-Contained gVisor `runsc`
 * Supply-Chain Pin & Fail-Closed Pre-Exec SHA-256 Verifier.
 *
 * Strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/`.
 * Zero cross-spike or production imports. Mirrors pinned `release-20261226.0` digests
 * locked in `ADR-355` (`S1a-10`, `OC-1`, `S5-1`).
 */
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

export type SupportedRunscArch = "x86_64" | "aarch64";
export type SupportedArchiveFormat = "zstd" | "bz2";

export interface RunscReleaseAsset {
  readonly arch: SupportedRunscArch;
  readonly format: SupportedArchiveFormat;
  readonly fileName: string;
  readonly downloadUrl: string;
  readonly sha256: string;
}

export interface RunscReleasePin {
  readonly releaseTag: string;
  readonly publishedAtUtc: string;
  readonly cve202696812FixCommit: string;
  readonly binarySha256: Readonly<Partial<Record<SupportedRunscArch, string>>>;
  readonly assets: Readonly<Record<string, RunscReleaseAsset>>;
}

export const RUNSC_PIN: RunscReleasePin = {
  releaseTag: "release-20261226.0",
  publishedAtUtc: "2026-12-26T00:37:17Z",
  cve202696812FixCommit: "573a9e73cf844f9196cbdf776d6a98836b5c0f5c",
  binarySha256: {
    x86_64: "06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4",
  },
  assets: {
    "x86_64:zstd": {
      arch: "x86_64",
      format: "zstd",
      fileName: "gvisor-x86_64.tar.zstd",
      downloadUrl:
        "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.zstd",
      sha256: "951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab",
    },
    "x86_64:bz2": {
      arch: "x86_64",
      format: "bz2",
      fileName: "gvisor-x86_64.tar.bz2",
      downloadUrl:
        "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.bz2",
      sha256: "6b8ecf65d857759fb55a8dbf265d902873a4156de016e6c7185813b7985209a2",
    },
    "aarch64:zstd": {
      arch: "aarch64",
      format: "zstd",
      fileName: "gvisor-aarch64.tar.zstd",
      downloadUrl:
        "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-aarch64.tar.zstd",
      sha256: "a8c21358e41d75912a5e037504552dc11b927ccba54938fc3e1b5fb6be7f26fc",
    },
    "aarch64:bz2": {
      arch: "aarch64",
      format: "bz2",
      fileName: "gvisor-aarch64.tar.bz2",
      downloadUrl:
        "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-aarch64.tar.bz2",
      sha256: "0bb5dc82c06d6f27b4266808d7aff71a9b897f2cebf0424eed94f0272a16331c",
    },
  },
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

export function normalizeRunscArch(nodeArch: string): SupportedRunscArch {
  if (nodeArch === "x64" || nodeArch === "x86_64") return "x86_64";
  if (nodeArch === "arm64" || nodeArch === "aarch64") return "aarch64";
  throw new RunscPinVerificationError(
    "UNSUPPORTED_ARCH",
    `Unsupported architecture for pinned runsc ${RUNSC_PIN.releaseTag}: ${nodeArch}`,
  );
}

export function getPinnedAsset(
  arch: SupportedRunscArch,
  format: SupportedArchiveFormat = "zstd",
): RunscReleaseAsset {
  const asset = RUNSC_PIN.assets[`${arch}:${format}`];
  if (!asset) {
    throw new RunscPinVerificationError("UNSUPPORTED_ARCH", `No pinned asset for ${arch}:${format}`);
  }
  return asset;
}

export function computeFileSha256(filePath: string): string {
  let fd: number;
  try {
    fd = fs.openSync(filePath, "r");
  } catch {
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Unable to open file for SHA-256 verification: ${filePath}`,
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
    return hash.digest("hex");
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
      `SHA-256 verification failed for ${label}: expected ${normExpected}, got ${normActual}`,
    );
  }
}

export function verifyArchiveFileSha256(
  archivePath: string,
  arch: SupportedRunscArch,
  format: SupportedArchiveFormat = "zstd",
): RunscReleaseAsset {
  const asset = getPinnedAsset(arch, format);
  assertSha256Match(computeFileSha256(archivePath), asset.sha256, asset.fileName);
  return asset;
}

export function assertRunscVersionOutput(
  versionOutput: string,
  expectedTag: string = RUNSC_PIN.releaseTag,
): string {
  const match = versionOutput.match(/^runsc version\s+(\S+)\s*$/m);
  if (!match || match[1] !== expectedTag) {
    throw new RunscPinVerificationError(
      "VERSION_MISMATCH",
      `Pinned runsc tag mismatch: expected ${expectedTag}, got ${match ? match[1] : versionOutput.trim()}`,
    );
  }
  return match[1];
}

export interface VerifiedRunscBinary {
  readonly binaryPath: string;
  readonly binarySha256: string;
  readonly releaseTag: string;
  readonly archiveSha256?: string;
  readonly pinVerified: boolean;
}

export function verifyInstalledRunscBinary(opts: {
  readonly binaryPath: string;
  readonly archivePath?: string;
  readonly arch?: SupportedRunscArch;
  readonly format?: SupportedArchiveFormat;
  readonly expectedBinarySha256?: string;
}): VerifiedRunscBinary {
  const binaryPath = path.resolve(opts.binaryPath);
  const arch = opts.arch ?? normalizeRunscArch(process.arch);
  const expectedBinarySha = opts.expectedBinarySha256 ?? RUNSC_PIN.binarySha256[arch];
  if (!expectedBinarySha) {
    throw new RunscPinVerificationError(
      "UNSUPPORTED_ARCH",
      `No pinned binary SHA-256 configured for ${arch}`,
    );
  }

  // Fail closed BEFORE executing the binary.
  const binarySha256 = computeFileSha256(binaryPath);
  assertSha256Match(binarySha256, expectedBinarySha, `runsc (${arch})`);

  let archiveSha256: string | undefined;
  if (opts.archivePath) {
    const asset = verifyArchiveFileSha256(opts.archivePath, arch, opts.format ?? "zstd");
    archiveSha256 = asset.sha256;
  }

  let versionStdout: string;
  try {
    versionStdout = execFileSync(binaryPath, ["--version"], { encoding: "utf8", timeout: 5_000 });
  } catch {
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Failed to execute ${binaryPath} --version`,
    );
  }
  const releaseTag = assertRunscVersionOutput(versionStdout);
  return { binaryPath, binarySha256, releaseTag, archiveSha256, pinVerified: true };
}
