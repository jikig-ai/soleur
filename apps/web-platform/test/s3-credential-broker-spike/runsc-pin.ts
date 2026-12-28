/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Self-Contained gVisor `runsc`
 * Supply-Chain Pin & Fail-Closed SHA-256 Verifier.
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 * Zero production imports, zero cross-spike imports, zero real credentials.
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
  readonly deviceFixCommit: string;
  readonly commitsAheadOfFix: number;
  readonly binarySha256: Readonly<Partial<Record<SupportedRunscArch, string>>>;
  readonly assets: Readonly<Record<string, RunscReleaseAsset>>;
}

export const S3_RUNSC_PIN: RunscReleasePin = {
  releaseTag: "release-20261226.0",
  publishedAtUtc: "2026-12-26T00:37:17Z",
  deviceFixCommit: "573a9e73cf844f9196cbdf776d6a98836b5c0f5c",
  commitsAheadOfFix: 2798,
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
    `Unsupported architecture for pinned runsc release ${S3_RUNSC_PIN.releaseTag}: ${nodeArch}`,
  );
}

export function computeFileSha256(filePath: string): string {
  let fd: number;
  try {
    fd = fs.openSync(filePath, "r");
  } catch {
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Unable to open pinned file for SHA-256 verification: ${filePath}`,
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

export function assertRunscVersionOutput(
  versionOutput: string,
  expectedTag: string = S3_RUNSC_PIN.releaseTag,
): string {
  const match = versionOutput.match(/^runsc version\s+(\S+)\s*$/m);
  if (!match) {
    throw new RunscPinVerificationError(
      "VERSION_MISMATCH",
      `Unable to parse pinned runsc release tag from version output: ${versionOutput.trim()}`,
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
  readonly releaseTag: string;
  readonly pinVerified: true;
}

/**
 * Verifies an installed `runsc` binary SHA-256 BEFORE invoking `--version`.
 * Fail-closed: refuses to execute any unverified binary.
 */
export function verifyInstalledRunscBinary(opts: {
  readonly binaryPath: string;
  readonly arch?: SupportedRunscArch;
  readonly expectedBinarySha256?: string;
}): VerifiedRunscBinary {
  const binaryPath = path.resolve(opts.binaryPath);
  const arch = opts.arch ?? normalizeRunscArch(process.arch);
  const expectedSha = opts.expectedBinarySha256 ?? S3_RUNSC_PIN.binarySha256[arch];
  if (!expectedSha) {
    throw new RunscPinVerificationError(
      "UNSUPPORTED_ARCH",
      `No pinned runsc binary SHA-256 configured for ${arch}`,
    );
  }

  const binarySha256 = computeFileSha256(binaryPath);
  assertSha256Match(binarySha256, expectedSha, `runsc (${arch})`);

  let versionStdout: string;
  try {
    versionStdout = execFileSync(binaryPath, ["--version"], {
      encoding: "utf8",
      timeout: 5_000,
    });
  } catch {
    throw new RunscPinVerificationError(
      "BINARY_UNREADABLE",
      `Failed to execute ${binaryPath} --version`,
    );
  }

  const releaseTag = assertRunscVersionOutput(versionStdout);
  return {
    binaryPath,
    binarySha256,
    releaseTag,
    pinVerified: true,
  };
}
