/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355) — Offline Unit Suite for
 * `runsc-pin.ts` & `attach-candidates-bench.ts` Helpers (SHA-256/`O_NOFOLLOW`,
 * `collectBinaryExtraRoBinds`, Device-Free OCI, `bigint` `statfs`, `gitFixtureEnv`,
 * Phase-Shifted Multi-Encoding Canary Scanner, & Lightweight Repo/Tgz Builders).
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 */
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { gunzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import {
  buildPhaseShiftedCanaryForms,
  buildSyntheticTgz,
  createSyntheticBareRepo,
  createSyntheticBunFixture,
  scanSurfaceMapForCanaries,
} from "./attach-candidates-bench";
import {
  assertBlockBackedFilesystem,
  assertRunscVersionOutput,
  buildS9OciConfig,
  buildS9RunscArgs,
  collectBinaryExtraRoBinds,
  computeLatencySummary,
  EXT4_SUPER_MAGIC,
  gitFixtureEnv,
  materializeS9OciBundle,
  NonBlockBackedStorageError,
  OciConfigValidationError,
  RAMFS_MAGIC,
  RunscPinVerificationError,
  TMPFS_MAGIC,
  validateOciConfigNoDevices,
  verifyInstalledRunscBinary,
} from "./runsc-pin";

describe("S9 runsc-pin & bench helpers", () => {
  let tmpRoot = "";

  beforeEach(() => {
    tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), "s9-pin-test-"));
    fs.chmodSync(tmpRoot, 0o700);
  });

  afterEach(() => {
    if (tmpRoot && fs.existsSync(tmpRoot)) {
      fs.rmSync(tmpRoot, { recursive: true, force: true });
    }
  });

  it("verifies pinned runsc + gvisor_sentry SHA-256 via O_NOFOLLOW and rejects writable files/dirs or symlinks", () => {
    const binDir = path.join(tmpRoot, "runsc-dir");
    const sentryDir = path.join(binDir, "gvisor-bin");
    fs.mkdirSync(sentryDir, { recursive: true, mode: 0o700 });
    fs.chmodSync(binDir, 0o700);
    fs.chmodSync(sentryDir, 0o700);

    const runscPath = path.join(binDir, "runsc");
    const sentryPath = path.join(sentryDir, "gvisor_sentry");
    fs.writeFileSync(runscPath, "synthetic-runsc-bytes", { mode: 0o755 });
    fs.writeFileSync(sentryPath, "synthetic-sentry-bytes", { mode: 0o755 });
    const runscSha = createHash("sha256").update("synthetic-runsc-bytes").digest("hex");
    const sentrySha = createHash("sha256").update("synthetic-sentry-bytes").digest("hex");

    const ok = verifyInstalledRunscBinary({
      binaryPath: runscPath,
      arch: "x86_64",
      expectedBinarySha256: runscSha,
      expectedSentrySha256: sentrySha,
      skipExecVersionCheck: true,
    });
    expect(ok.pinVerified).toBe(true);
    expect(ok.sentrySiblingVerified).toBe(true);

    // Wrong digest
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: "0".repeat(64),
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(RunscPinVerificationError);

    // Group/world-writable binary
    fs.chmodSync(runscPath, 0o777);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: runscSha,
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(/group\/world-writable/);
    fs.chmodSync(runscPath, 0o755);

    // Symlink binary fails O_NOFOLLOW
    const symRunsc = path.join(binDir, "runsc-link");
    fs.symlinkSync(runscPath, symRunsc);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: symRunsc,
        arch: "x86_64",
        expectedBinarySha256: runscSha,
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(RunscPinVerificationError);

    expect(assertRunscVersionOutput("runsc version release-20261226.0\nspec: 1.1.0\n")).toBe(
      "release-20261226.0",
    );
    expect(() => assertRunscVersionOutput("runsc version release-20250101.0\n")).toThrow(
      RunscPinVerificationError,
    );
  });

  it("enforces fail-closed bigint statfs and builds hardened device-free OCI bundles", () => {
    expect(assertBlockBackedFilesystem(tmpRoot, () => EXT4_SUPER_MAGIC).fsName).toBe("ext4");
    expect(() => assertBlockBackedFilesystem(tmpRoot, () => TMPFS_MAGIC)).toThrow(
      NonBlockBackedStorageError,
    );
    expect(() => assertBlockBackedFilesystem(tmpRoot, () => RAMFS_MAGIC)).toThrow(
      NonBlockBackedStorageError,
    );

    const wsDir = path.join(tmpRoot, "ws");
    const bundleDir = path.join(tmpRoot, "bundle");
    fs.mkdirSync(wsDir, { recursive: true, mode: 0o700 });

    const cfg = buildS9OciConfig({
      args: ["/usr/bin/sleep", "300"],
      workspaceHostDir: wsDir,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(cfg.linux.devices).toEqual([]);
    expect(cfg.process.noNewPrivileges).toBe(true);
    expect(cfg.root.readonly).toBe(true);
    expect(cfg.process.rlimits.find((r) => r.type === "RLIMIT_NPROC")?.hard).toBe(256);

    // Non-empty linux.devices or rbind mount rejected
    expect(() =>
      validateOciConfigNoDevices({
        ...cfg,
        linux: { ...cfg.linux, devices: [{ type: "c", path: "/dev/cuse", major: 10, minor: 203 }] },
      }),
    ).toThrow(OciConfigValidationError);

    expect(() =>
      validateOciConfigNoDevices({
        ...cfg,
        mounts: [
          ...cfg.mounts,
          { destination: "/extra", type: "bind", source: wsDir, options: ["rbind", "ro", "nodev", "nosuid"] },
        ],
      }),
    ).toThrow(OciConfigValidationError);

    const cfgPath = materializeS9OciBundle(bundleDir, cfg);
    expect(fs.existsSync(cfgPath)).toBe(true);

    // buildS9RunscArgs places global flags before subcommand and omits creation flags on exec
    const createArgs = buildS9RunscArgs({
      rootDir: tmpRoot,
      subcommand: "create",
      subcommandArgs: ["--bundle", bundleDir, "cid-1"],
    });
    expect(createArgs.indexOf("--directfs=true")).toBeLessThan(createArgs.indexOf("create"));
    const execArgs = buildS9RunscArgs({
      rootDir: tmpRoot,
      subcommand: "exec",
      subcommandArgs: ["cid-1", "/bin/true"],
    });
    expect(execArgs).not.toContain("--directfs=true");
    expect(execArgs).toContain("exec");
  });

  it("collectBinaryExtraRoBinds protects broad host roots like /home/<user> and ~/.local/bin", () => {
    const fakeHome = path.join(tmpRoot, "home-user");
    const miseNode = path.join(fakeHome, ".local", "share", "mise", "installs", "node", "26", "bin", "node");
    const localBinBun = path.join(fakeHome, ".local", "bin", "bun");
    const binds = collectBinaryExtraRoBinds([miseNode, localBinBun, "/usr/bin/node"], fakeHome);
    expect(binds).toContain(path.join(fakeHome, ".local", "share", "mise", "installs", "node", "26"));
    expect(binds).toContain(localBinBun);
    expect(binds).not.toContain(fakeHome);
    expect(binds).not.toContain(path.join(fakeHome, ".local"));
    expect(binds).not.toContain("/usr");
  });

  it("gitFixtureEnv strips ambient GIT_* and SSH_ASKPASS and computeLatencySummary computes percentiles", () => {
    const prevGitDir = process.env.GIT_DIR;
    const prevAskpass = process.env.SSH_ASKPASS;
    try {
      process.env.GIT_DIR = "/should/be/stripped";
      process.env.SSH_ASKPASS = "/should/be/stripped";
      const env = gitFixtureEnv({ CUSTOM_KEY: "ok" }, tmpRoot);
      expect(env.GIT_DIR).toBeUndefined();
      expect(env.SSH_ASKPASS).toBeUndefined();
      expect(env.GIT_TERMINAL_PROMPT).toBe("0");
      expect(env.GIT_CEILING_DIRECTORIES).toBe(path.resolve(tmpRoot));
      expect(env.CUSTOM_KEY).toBe("ok");
    } finally {
      if (prevGitDir === undefined) delete process.env.GIT_DIR;
      else process.env.GIT_DIR = prevGitDir;
      if (prevAskpass === undefined) delete process.env.SSH_ASKPASS;
      else process.env.SSH_ASKPASS = prevAskpass;
    }

    const summary = computeLatencySummary([10, 20, 30, 40, 50]);
    expect(summary).toEqual({
      count: 5,
      minMs: 10,
      p50Ms: 30,
      p95Ms: 50,
      maxMs: 50,
      meanMs: 30,
    });
  });

  it("detects raw and 0/1/2-byte phase-shifted base64/hex/url canaries with positive control and 0 false hits on clean surfaces", () => {
    const canary = "S9_SECRET_TENANT_CANARY_ABCDEF123456";
    const posCtrl = "S9_POS_CTRL_MARKER_999";

    const clean = scanSurfaceMapForCanaries(
      { env: "PATH=/usr/bin", positive_control: posCtrl, workspace: "empty" },
      [canary],
      posCtrl,
    );
    expect(clean.rawHits).toBe(0);
    expect(clean.encodedHits).toBe(0);
    expect(clean.positiveControlFound).toBe(true);

    // Phase-shifted base64 (1-byte prefix before canary)
    const shifted1 = Buffer.from(`X${canary}ZZZ`, "utf8").toString("base64");
    const forms = buildPhaseShiftedCanaryForms(canary);
    expect(forms.encodedForms.length).toBeGreaterThanOrEqual(6);

    const leaked = scanSurfaceMapForCanaries(
      { env: shifted1, positive_control: posCtrl },
      [canary],
      posCtrl,
    );
    expect(leaked.encodedHits).toBeGreaterThanOrEqual(1);
    expect(leaked.positiveControlFound).toBe(true);
  });

  it("builds lightweight synthetic bare git repo and valid USTAR .tgz Bun fixtures offline", () => {
    const bareDir = path.join(tmpRoot, "mini.git");
    const repo = createSyntheticBareRepo({
      bareDir,
      fileCount: 5,
      ceilingDir: tmpRoot,
      includeCheckpointRef: true,
    });
    expect(repo.headSha).toMatch(/^[0-9a-f]{40}$/);
    expect(repo.fileCount).toBe(5);
    expect(fs.readFileSync(path.join(bareDir, "HEAD"), "utf8").trim()).toBe("ref: refs/heads/main");

    const tgz = buildSyntheticTgz({ "package/package.json": `{"name":"x","version":"1.0.0"}` });
    const tar = gunzipSync(tgz);
    expect(tar.subarray(257, 262).toString("ascii")).toBe("ustar");

    const bunDir = path.join(tmpRoot, "bun-mini");
    const meta = createSyntheticBunFixture({
      fixtureDir: bunDir,
      packageCount: 2,
      filesPerPackage: 3,
      testFileCount: 2,
    });
    expect(meta).toEqual({ packageCount: 2, extractedFileCount: 6, testFileCount: 2 });
    expect(fs.existsSync(path.join(bunDir, "package.json"))).toBe(true);
    expect(fs.existsSync(path.join(bunDir, "vendor-pkgs", "s9-pkg-00.tgz"))).toBe(true);
  });
});
