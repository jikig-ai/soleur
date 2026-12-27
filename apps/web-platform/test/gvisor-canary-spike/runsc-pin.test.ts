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
  materializeOciBundle,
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
  verifyInstalledRunscBinary,
} from "./runsc-pin";

describe("S1a Guard 2 — runsc supply-chain pin & CVE-2026-96812 provenance", () => {
  it("pins release-20261226.0 and x86_64 binary SHA-256 past CVE-2026-96812 commit 573a9e73cf844f9196cbdf776d6a98836b5c0f5c", () => {
    expect(RUNSC_PIN.releaseTag).toBe("release-20261226.0");
    expect(RUNSC_PIN.cve202696812FixCommit).toBe("573a9e73cf844f9196cbdf776d6a98836b5c0f5c");
    expect(RUNSC_PIN.commitsAheadOfFix).toBeGreaterThan(0);
    expect(RUNSC_PIN.binarySha256.x86_64).toMatch(/^[0-9a-f]{64}$/);

    const x64 = getPinnedAsset("x86_64", "zstd");
    expect(x64.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(x64.downloadUrl).toContain("release-20261226.0");

    const arm64 = getPinnedAsset("aarch64", "zstd");
    expect(arm64.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(normalizeRunscArch("x64")).toBe("x86_64");
    expect(normalizeRunscArch("arm64")).toBe("aarch64");
  });

  it("Mutation 1 (RED): rejects mismatched SHA-256, unsupported arch, and -dirty version suffix fail-closed", () => {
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
    expect(() =>
      assertRunscVersionOutput("runsc version release-20261226.0-dirty\nspec: 1.2.1"),
    ).toThrow(RunscPinVerificationError);
    expect(assertRunscVersionOutput("runsc version release-20261226.0\nspec: 1.2.1")).toBe(
      "release-20261226.0",
    );
  });

  it("Mutation 1b (RED): verifyInstalledRunscBinary checks binary SHA-256 BEFORE executing the binary", () => {
    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s1a-preexec-pin-"));
    try {
      const markerFile = path.join(scratch, "executed.marker");
      const fakeBin = path.join(scratch, "fake-runsc");
      fs.writeFileSync(
        fakeBin,
        `#!/bin/sh\necho executed > "${markerFile}"\necho "runsc version ${RUNSC_PIN.releaseTag}"\n`,
        { mode: 0o755 },
      );

      // Tampered/unpinned binary must throw SHA256_MISMATCH without ever executing fakeBin.
      expect(() =>
        verifyInstalledRunscBinary({ binaryPath: fakeBin, arch: "x86_64" }),
      ).toThrow(RunscPinVerificationError);
      expect(fs.existsSync(markerFile)).toBe(false);

      // When expectedBinarySha256 explicitly matches the fixture, it verifies and runs cleanly.
      const matchingSha = computeFileSha256(fakeBin);
      const verified = verifyInstalledRunscBinary({
        binaryPath: fakeBin,
        arch: "x86_64",
        expectedBinarySha256: matchingSha,
      });
      expect(verified.pinVerified).toBe(true);
      expect(verified.releaseTag).toBe(RUNSC_PIN.releaseTag);
      expect(fs.existsSync(markerFile)).toBe(true);
    } finally {
      fs.rmSync(scratch, { recursive: true, force: true });
    }
  });

  it("computes deterministic file SHA-256 and fails closed on missing files or directories", () => {
    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s1a-pin-test-"));
    try {
      const target = path.join(scratch, "sample.bin");
      const bytes = Buffer.from("deterministic-s1a-bytes", "utf8");
      fs.writeFileSync(target, bytes);
      expect(computeFileSha256(target)).toBe(computeBufferSha256(bytes));
      expect(() => computeFileSha256(path.join(scratch, "absent.bin"))).toThrow(
        RunscPinVerificationError,
      );
      expect(() => computeFileSha256(scratch)).toThrow(RunscPinVerificationError);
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

  it("Mutation 4 (PASS): produces hardened OCI config with zero linux.devices, empty caps, noNewPrivileges, and readonly rootfs", () => {
    const cfg = buildCleanConfig();
    expect(cfg.linux.devices).toEqual([]);
    expect(cfg.process.noNewPrivileges).toBe(true);
    expect(cfg.root.readonly).toBe(true);
    expect(cfg.process.capabilities.bounding).toEqual([]);
    expect(() => validateOciConfigNoDevices(cfg)).not.toThrow();
  });

  it("Mutation 2 (RED): rejects /dev/cuse, type:none+rbind, devtmpfs, source:/, missing nodev, caps, and non-canonical paths", () => {
    const base = buildCleanConfig();

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        linux: {
          ...base.linux,
          devices: [{ type: "c", path: "/dev/cuse", major: 10, minor: 203 }],
        },
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/dev/cuse", type: "bind", source: "/dev/cuse", options: ["bind"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/host-dev", type: "none", source: "/dev", options: ["rbind", "nodev"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/host-root", type: "bind", source: "/", options: ["rbind", "ro", "nodev"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/alt-dev", type: "devtmpfs", source: "devtmpfs", options: ["nodev"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: base.mounts.map((m) =>
          m.destination === "/workspace" ? { ...m, options: ["rbind", "rw"] } : m,
        ),
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/workspace/../etc", type: "tmpfs", source: "tmpfs", options: ["nodev"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/", type: "bind", source: "/data/s1a-fake", options: ["rbind", "ro", "nodev"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/dev/", type: "tmpfs", source: "tmpfs", options: ["nodev"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        mounts: [
          ...base.mounts,
          { destination: "/rel", type: "bind", source: "./link-to-dev", options: ["rbind", "ro", "nodev"] },
        ],
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      validateOciConfigNoDevices({
        ...base,
        process: {
          ...base.process,
          capabilities: { ...base.process.capabilities, permitted: ["CAP_MKNOD"] },
        },
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      buildS1aOciConfig({
        args: ["/usr/bin/node", "-v"],
        workspaceHostDir: "/data/s1a-fake-workspace",
        workspaceContainerDir: "/dev",
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      }),
    ).toThrow(DeviceNodeRejectedError);
  });

  it("Mutation 2b (RED): materializeOciBundle rejects bind sources symlinking into /dev", () => {
    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s1a-oci-sym-"));
    try {
      const symlinkToDevNull = path.join(scratch, "sneaky-dev");
      fs.symlinkSync("/dev/null", symlinkToDevNull);
      const bundleDir = path.join(scratch, "bundle");
      const base = buildCleanConfig();
      const withSymlinkBind: OciConfig = {
        ...base,
        mounts: [
          ...base.mounts,
          {
            destination: "/sneaky",
            type: "bind",
            source: symlinkToDevNull,
            options: ["rbind", "ro", "nodev"],
          },
        ],
      };
      expect(() => materializeOciBundle(bundleDir, withSymlinkBind)).toThrow(
        DeviceNodeRejectedError,
      );
    } finally {
      fs.rmSync(scratch, { recursive: true, force: true });
    }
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

  it("Mutation 4b (RED): rejects noNewPrivileges=false or root.readonly=false", () => {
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

  it("Mutation 2c (RED/PASS): validates extraReadOnlyMappedBinds fail-closed on /dev, symlinks, and reserved/duplicate destinations", () => {
    // Must-PASS: non-reserved canonical mapped read-only bind
    const okConfig = buildS1aOciConfig({
      args: ["/usr/local/bin/opencode", "--version"],
      workspaceHostDir: "/data/s0-oc-workspace",
      extraReadOnlyMappedBinds: [
        { source: "/data/extract/usr-local", destination: "/usr/local" },
      ],
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: (p) => p === "/usr" || p === "/lib",
    });
    const mapped = okConfig.mounts.find((m) => m.destination === "/usr/local");
    expect(mapped).toBeDefined();
    expect(mapped?.source).toBe("/data/extract/usr-local");
    expect(mapped?.options).toContain("ro");
    expect(mapped?.options).toContain("nodev");
    expect(mapped?.options).toContain("nosuid");

    // RED: /dev bind source
    expect(() =>
      buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: "/data/s0-oc-workspace",
        extraReadOnlyMappedBinds: [{ source: "/dev", destination: "/usr/local" }],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      }),
    ).toThrow(DeviceNodeRejectedError);

    // RED: reserved destination collision (/dev, /proc, /workspace)
    expect(() =>
      buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: "/data/s0-oc-workspace",
        extraReadOnlyMappedBinds: [{ source: "/data/ok", destination: "/dev" }],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: "/data/s0-oc-workspace",
        extraReadOnlyMappedBinds: [{ source: "/data/ok", destination: "/workspace" }],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      }),
    ).toThrow(DeviceNodeRejectedError);

    // RED: duplicate mapped destination fails closed (never silently skipped)
    expect(() =>
      buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: "/data/s0-oc-workspace",
        extraReadOnlyMappedBinds: [
          { source: "/data/extract/a", destination: "/usr/local" },
          { source: "/data/extract/b", destination: "/usr/local" },
        ],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      }),
    ).toThrow(DeviceNodeRejectedError);

    // RED: reserved /proc/* and /sys/* sub-paths and empty source rejected
    expect(() =>
      buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: "/data/s0-oc-workspace",
        extraReadOnlyMappedBinds: [{ source: "/data/ok", destination: "/proc/self" }],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      }),
    ).toThrow(DeviceNodeRejectedError);

    expect(() =>
      buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: "/data/s0-oc-workspace",
        extraReadOnlyMappedBinds: [{ source: "", destination: "/usr/local" }],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      }),
    ).toThrow(DeviceNodeRejectedError);

    // PASS (positive control) + RED (symlink to /dev/null) at materializeOciBundle
    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "s0-oc-mapped-sym-"));
    try {
      const okUsrLocal = path.join(scratch, "usr-local-ok");
      const okWs = path.join(scratch, "ws-ok");
      fs.mkdirSync(path.join(okUsrLocal, "bin"), { recursive: true });
      fs.mkdirSync(okWs, { recursive: true });
      const okMatCfg = buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: okWs,
        extraReadOnlyMappedBinds: [{ source: okUsrLocal, destination: "/usr/local" }],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      });
      const okBundleDir = path.join(scratch, "bundle-ok");
      const configPath = materializeOciBundle(okBundleDir, okMatCfg);
      expect(fs.existsSync(configPath)).toBe(true);
      expect(fs.existsSync(path.join(okBundleDir, "rootfs", "usr", "local"))).toBe(true);

      const sym = path.join(scratch, "usr-local-sym");
      fs.symlinkSync("/dev/null", sym);
      const cfg = buildS1aOciConfig({
        args: ["/usr/local/bin/opencode", "--version"],
        workspaceHostDir: okWs,
        extraReadOnlyMappedBinds: [{ source: sym, destination: "/usr/local" }],
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
        existingHostPathCheck: () => false,
      });
      expect(() => materializeOciBundle(path.join(scratch, "bundle"), cfg)).toThrow(
        DeviceNodeRejectedError,
      );
    } finally {
      fs.rmSync(scratch, { recursive: true, force: true });
    }
  });
});
