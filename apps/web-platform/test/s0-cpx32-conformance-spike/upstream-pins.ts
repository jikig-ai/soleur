/**
 * Stage-0 Bundled S2 Phase B + S0 cpx32 Conformance (#9844, #9859, ADR-355) —
 * Cryptographically Verified Upstream Supply-Chain Pins (x86_64).
 *
 * Strictly quarantined under `apps/web-platform/test/s0-cpx32-conformance-spike/`.
 * Zero production or cross-spike imports. Every digest below was verified live on
 * 2026-12-29 against official upstream GitHub release assets / sha256sum files.
 */
import { createHash } from "node:crypto";
import fs from "node:fs";

export interface PinnedArtifact {
  readonly id: string;
  readonly version: string;
  readonly downloadUrl: string;
  readonly sha256: string;
  readonly verifiedDate: string;
  readonly verificationSource: string;
}

export const UPSTREAM_PINS = {
  gvisorArchiveX86_64: {
    id: "gvisor-x86_64.tar.zstd",
    version: "release-20261226.0",
    downloadUrl:
      "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.zstd",
    sha256: "951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab",
    verifiedDate: "2026-12-29",
    verificationSource: "github.com/gvisor/gvisor release-20261226.0 asset digest + local sha256sum",
  },
  runscBinaryX86_64: {
    id: "runsc",
    version: "release-20261226.0",
    downloadUrl:
      "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.zstd",
    sha256: "06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4",
    verifiedDate: "2026-12-29",
    verificationSource: "Extracted runsc from verified release-20261226.0 archive (CVE-2026-96812 fixed)",
  },
  containerdShimRunscV1X86_64: {
    id: "containerd-shim-runsc-v1",
    version: "release-20261226.0",
    downloadUrl:
      "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.zstd",
    sha256: "275897c132031bbd4aa6bee0a098542149eee49eaab2e504971604cda9c1a1bd",
    verifiedDate: "2026-12-29",
    verificationSource: "Extracted containerd-shim-runsc-v1 from verified release-20261226.0 archive",
  },
  gvisorSentryX86_64: {
    id: "gvisor-bin/gvisor_sentry",
    version: "release-20261226.0",
    downloadUrl:
      "https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.zstd",
    sha256: "8e3d3ab807d599577de5798770c0a954024896c68240589414819f4398faf0e7",
    verifiedDate: "2026-12-29",
    verificationSource: "Extracted gvisor-bin/gvisor_sentry from verified release-20261226.0 archive",
  },
  k3sBinaryAmd64: {
    id: "k3s",
    version: "v1.35.12+k3s1",
    downloadUrl: "https://github.com/k3s-io/k3s/releases/download/v1.35.12%2Bk3s1/k3s",
    sha256: "441bc6a6df0a6a6dae20a7519ac574b4c460676c5e910bdfe4e4218c74e33d24",
    verifiedDate: "2026-12-29",
    verificationSource: "github.com/k3s-io/k3s v1.35.12+k3s1 official sha256sum-amd64.txt",
  },
  agentSandboxManifestYaml: {
    id: "sandbox-with-extensions.yaml",
    version: "v1.0.15",
    downloadUrl:
      "https://github.com/kubernetes-sigs/agent-sandbox/releases/download/v1.0.15/sandbox-with-extensions.yaml",
    sha256: "96f2fdcbb84597aebf74dfeff190cb14e1c73ac249f52f01e13d64e99c7ca360",
    verifiedDate: "2026-12-29",
    verificationSource: "github.com/kubernetes-sigs/agent-sandbox v1.0.15 release asset digest",
  },
} as const satisfies Record<string, PinnedArtifact>;

export const SHA256_HEX_RE = /^[0-9a-f]{64}$/;

export function isValidPinnedSha256(digest: string): boolean {
  if (!SHA256_HEX_RE.test(digest)) return false;
  // Reject trivial placeholder digests (all-zero, all-same-char, sequential 0123...)
  if (/^([0-9a-f])\1{63}$/.test(digest)) return false;
  if (digest === "0123456789abcdef".repeat(4)) return false;
  return true;
}

export function sha256FileSync(filePath: string): string {
  const bytes = fs.readFileSync(filePath);
  return createHash("sha256").update(bytes).digest("hex");
}

export function verifyFilePinSync(filePath: string, pin: PinnedArtifact): void {
  if (!isValidPinnedSha256(pin.sha256)) {
    throw new Error(`Invalid pinned SHA-256 format for ${pin.id}: ${pin.sha256}`);
  }
  const actual = sha256FileSync(filePath);
  if (actual !== pin.sha256) {
    throw new Error(
      `SHA-256 mismatch for ${pin.id} (${pin.version}): expected ${pin.sha256}, got ${actual}`,
    );
  }
}
