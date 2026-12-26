/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Guard 2: Supply-Chain Pin,
 * CVE-2026-96812 Device-Node Rejection, & Fail-Closed Block-Storage Guard.
 *
 * Always-on, 100% offline, zero `runsc` binary dependency, zero network calls.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  assertBlockBackedFilesystem,
  BTRFS_SUPER_MAGIC,
  buildS1aOciConfig,
  DeviceNodeRejectedError,
  EXT4_SUPER_MAGIC,
  RAMFS_MAGIC,
  TMPFS_MAGIC,
  TmpfsBenchmarkTrapError,
  validateOciConfigNoDevices,
  type OciConfig,
} from "./oci-bundle";
import {
  assertRunscVersionOutput,
  assertSha256Match,
  computeBufferSha256,
  computeFileSha256,
  getPinnedAsset,
  normalizeRunscArch,
  RUNSC_PIN,
  RunscPinVerificationError,
} from "./runsc-pin";

describe("S1a Guard 2 — runsc supply-chain pin & CVE-2026-96812 provenance", () => {
  it("pins release-20261226.0 past CVE-2026-96812 commit 573a9e73cf844f9196cbdf776d6a98836b5c0f5c", () => {
    expect(RUNSC_PIN.releaseTag).toBe("release-20261226.0");
    expect(RUNSC_PIN.cve202696812FixCommit).toBe("573a9e73cf844f9196cbdf776d6a98836b5c0f5c");
    expect(RUNSC_PIN.commitsAheadOfFix).toBeGreaterThan(0);

    const x64 = getPinnedAsset("x86_64", "zstd");
    expect(x64.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(x64.downloadUrl).toContain("release-20261226.0");

    const arm64 = getPinnedAsset("aarch64", "zstd");
    expect(arm64.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(normalizeRunscArch("x64")).toBe("x86_64");
    expect(normalizeRunscArch("arm64")).toBe("aarch64");
  });

  it("Mutation 1 (RED): rejects mismatched SHA-256 digest and unsupported architectures fail-closed", () => {
    const sampleBuf = Buffer.from("s1a-pinned-binary-fixture", "utf8");
    const realHash = computeBufferSha256(sampleBuf);
    expect(() => assertSha256Match(realHash, realHash, "fixture")).not.toThrow();

    const tamperedHash = `${realHash.slice(0, -1)}${realHash.endsWith("0") ? "1" : "0"}`;
    expect(() => assertSha256Match(realHash, tamperedHash, "fixture")).toThrow(
      RunscPinVerificationError,
    );
    expect(() => normalizeRunscArch("mips64")).toThrow(RunscPinVerificationError);
    expect(() => assertRunscVersionOutput("runsc version release-20260101.0\nspec: 1.2.1")).toThrow(
      RunscPinVerificationError,
    );
    expect(assertRunscVersionOutput("runsc version release-20261226.0\nspec: 1.2.1")).toBe(
      "release-20261226.0",
    );
  });

  it("computes deterministic file SHA-256 and fails closed on missing files", () => {
    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s1a-pin-test-"));
    try {
      const target = path.join(scratch, "sample.bin");
      const bytes = Buffer.from("deterministic-s1a-bytes", "utf8");
      fs.writeFileSync(target, bytes);
      expect(computeFileSha256(target)).toBe(computeBufferSha256(bytes));
      expect(() => computeFileSha256(path.join(scratch, "absent.bin"))).toThrow(
        RunscPinVerificationError,
      );
    } finally {
      fs.rmSync(scratch, { recursive: true, force: true });
    }
  });
});

describe("S1a Guard 2 — OCI device-node rejection & non-tmpfs block-storage guard", () => {
  const buildCleanConfig = (): OciConfig =>
    buildS1aOciConfig({
      args: ["/usr/bin/node", "-v"],
      workspaceHostDir: "/data/s1a-fake-workspace",
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: (p) => p === "/usr" || p === "/lib" || p === "/bin",
    });

  it("produces a hardened OCI config with zero linux.devices, noNewPrivileges, and readonly rootfs", () => {
    const cfg = buildCleanConfig();
    expect(cfg.linux.devices).toEqual([]);
    expect(cfg.process.noNewPrivileges).toBe(true);
    expect(cfg.root.readonly).toBe(true);
    expect(() => validateOciConfigNoDevices(cfg)).not.toThrow();
  });

  it("Mutation 2 (RED): rejects /dev/cuse or any device node in linux.devices or bind mounts", () => {
    const base = buildCleanConfig();

    const withCuseDevice: OciConfig = {
      ...base,
      linux: {
        ...base.linux,
        devices: [{ type: "c", path: "/dev/cuse", major: 10, minor: 203 }],
      },
    };
    expect(() => validateOciConfigNoDevices(withCuseDevice)).toThrow(DeviceNodeRejectedError);

    const withHostDevBind: OciConfig = {
      ...base,
      mounts: [
        ...base.mounts,
        { destination: "/dev/cuse", type: "bind", source: "/dev/cuse", options: ["bind"] },
      ],
    };
    expect(() => validateOciConfigNoDevices(withHostDevBind)).toThrow(DeviceNodeRejectedError);

    const withDevOptionOnWorkspace: OciConfig = {
      ...base,
      mounts: base.mounts.map((m) =>
        m.destination === "/workspace" ? { ...m, options: ["rbind", "rw", "dev"] } : m,
      ),
    };
    expect(() => validateOciConfigNoDevices(withDevOptionOnWorkspace)).toThrow(
      DeviceNodeRejectedError,
    );
  });

  it("Mutation 3 (RED): rejects TMPFS_MAGIC and RAMFS_MAGIC fail-closed, accepts ext4/btrfs", () => {
    expect(() =>
      assertBlockBackedFilesystem("/var/cache/fake-tmpfs", () => TMPFS_MAGIC),
    ).toThrow(TmpfsBenchmarkTrapError);

    expect(() =>
      assertBlockBackedFilesystem("/var/cache/fake-ramfs", () => RAMFS_MAGIC),
    ).toThrow(TmpfsBenchmarkTrapError);

    expect(assertBlockBackedFilesystem("/data/ws", () => EXT4_SUPER_MAGIC)).toEqual({
      fsMagic: EXT4_SUPER_MAGIC,
      fsName: "ext4",
    });
    expect(assertBlockBackedFilesystem("/home/ws", () => BTRFS_SUPER_MAGIC)).toEqual({
      fsMagic: BTRFS_SUPER_MAGIC,
      fsName: "btrfs",
    });
  });

  it("Mutation 4 (RED): rejects buildS1aOciConfig when noNewPrivileges or root.readonly is weakened", () => {
    const base = buildCleanConfig();
    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        process: { ...base.process, noNewPrivileges: false },
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        root: { ...base.root, readonly: false },
      }),
    ).toThrow(DeviceNodeRejectedError);
  });
});
