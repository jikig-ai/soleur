/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355) — Offline Unit Suite for
 * `runsc-pin.ts`, `attach-candidates-bench.ts`, & `run-s9-live.ts` Helpers.
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 */
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { gunzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  ActiveContainerRegistry,
  buildCandidate1CsiStructuralMatrix,
  buildDefaultHostParityDisclosure,
  buildPhaseShiftedCanaryForms,
  buildSyntheticTgz,
  createSyntheticBareRepo,
  createSyntheticBunFixture,
  S9_DEFAULT_HOST_PARITY_CAVEATS,
  scanSurfaceMapForCanaries,
  startLocalUdsMockSseServer,
  writeInSandboxPreClaimScannerScript,
} from "./attach-candidates-bench";
import {
  CANDIDATE_1_CSI_MATRIX_SCHEMA,
  S9_EVALUATION_INPUT_SCHEMA,
  S9ReportRedactionError,
  serializeS9Report,
} from "./s9-evaluator";
import {
  auditLingeringResources,
  classifyQuarantineChangedPaths,
  measureS9QuarantineMetrics,
  signalExitCode,
} from "./run-s9-live";
import {
  assertBlockBackedFilesystem,
  assertRunscVersionOutput,
  buildS9OciConfig,
  buildS9RunscArgs,
  collectBinaryExtraRoBinds,
  computeLatencySummary,
  computePercentile,
  EXT4_SUPER_MAGIC,
  FUSE_SUPER_MAGIC,
  gitFixtureEnv,
  HUGETLBFS_MAGIC,
  materializeS9OciBundle,
  minimalHostEnv,
  NonBlockBackedStorageError,
  OciConfigValidationError,
  OVERLAYFS_SUPER_MAGIC,
  RAMFS_MAGIC,
  RunscPinVerificationError,
  TMPFS_MAGIC,
  validateOciConfigNoDevices,
  verifyInstalledRunscBinary,
} from "./runsc-pin";

describe("S9 runsc-pin, bench, and live-runner helpers", () => {
  let tmpRoot = "";

  beforeEach(() => {
    tmpRoot = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "s9-pin-test-")));
    fs.chmodSync(tmpRoot, 0o700);
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    if (tmpRoot && fs.existsSync(tmpRoot)) {
      fs.rmSync(tmpRoot, { recursive: true, force: true });
    }
  });

  it("verifies pinned runsc + gvisor_sentry SHA-256 via O_NOFOLLOW and rejects missing/writable/symlinked/wrong-UID binaries and dirs", () => {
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

    // Wrong binary digest & wrong sentry digest
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: "0".repeat(64),
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(RunscPinVerificationError);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: runscSha,
        expectedSentrySha256: "0".repeat(64),
        skipExecVersionCheck: true,
      }),
    ).toThrow(/gvisor_sentry/);

    // Writable binary, writable sentry, writable binDir, unexpected owner UID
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

    fs.chmodSync(sentryPath, 0o777);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: runscSha,
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(/group\/world-writable gvisor_sentry/);
    fs.chmodSync(sentryPath, 0o755);

    fs.chmodSync(binDir, 0o775);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: runscSha,
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(/group\/world-writable runsc parent/);
    fs.chmodSync(binDir, 0o700);

    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: runscSha,
        expectedSentrySha256: sentrySha,
        expectedOwnerUid: 999_999,
        skipExecVersionCheck: true,
      }),
    ).toThrow(/unexpected UID/);

    // Symlink binary & missing sentry sibling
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

    fs.unlinkSync(sentryPath);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: runscPath,
        arch: "x86_64",
        expectedBinarySha256: runscSha,
        expectedSentrySha256: sentrySha,
        skipExecVersionCheck: true,
      }),
    ).toThrow(/Missing full-tarball sibling/);

    expect(assertRunscVersionOutput("runsc version release-20261226.0\nspec: 1.1.0\n")).toBe(
      "release-20261226.0",
    );
    expect(() => assertRunscVersionOutput("runsc version release-20250101.0\n")).toThrow(
      RunscPinVerificationError,
    );
  });

  it("enforces fail-closed bigint statfs, hardened OCI constraints, bundle symlink/statfs guards, and runsc arg guards", () => {
    expect(assertBlockBackedFilesystem(tmpRoot, () => EXT4_SUPER_MAGIC).fsName).toBe("ext4");
    for (const badMagic of [
      TMPFS_MAGIC,
      RAMFS_MAGIC,
      OVERLAYFS_SUPER_MAGIC,
      HUGETLBFS_MAGIC,
      FUSE_SUPER_MAGIC,
    ]) {
      expect(() => assertBlockBackedFilesystem(tmpRoot, () => badMagic)).toThrow(
        NonBlockBackedStorageError,
      );
    }

    const wsDir = path.join(tmpRoot, "ws");
    const bundleDir = path.join(tmpRoot, "bundle");
    fs.mkdirSync(wsDir, { recursive: true, mode: 0o700 });

    const cfg = buildS9OciConfig({
      args: ["/usr/bin/sleep", "3600"],
      workspaceHostDir: wsDir,
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(cfg.linux.devices).toEqual([]);
    expect(cfg.process.noNewPrivileges).toBe(true);
    expect(cfg.root.readonly).toBe(true);
    expect(cfg.process.rlimits.find((r) => r.type === "RLIMIT_NPROC")?.hard).toBe(256);
    expect(cfg.mounts.find((m) => m.destination === "/tmp")?.options).toContain("noexec");

    // Non-empty devices, rbind, rslave, overlay mount type, writable sysfs, RLIMIT_NPROC > 1024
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
    ).toThrow(/rbind/);
    expect(() =>
      validateOciConfigNoDevices({
        ...cfg,
        mounts: [
          ...cfg.mounts,
          { destination: "/extra", type: "bind", source: wsDir, options: ["bind", "rslave", "ro", "nodev", "nosuid"] },
        ],
      }),
    ).toThrow(/rslave/);
    expect(() =>
      validateOciConfigNoDevices({
        ...cfg,
        mounts: [
          ...cfg.mounts,
          { destination: "/extra", type: "overlay", source: "overlay", options: ["ro", "nodev", "nosuid"] },
        ],
      }),
    ).toThrow(/disallowed OCI mount type/);
    expect(() =>
      validateOciConfigNoDevices({
        ...cfg,
        mounts: cfg.mounts.map((m) =>
          m.destination === "/sys" ? { ...m, options: ["nosuid", "noexec", "nodev", "rw"] } : m,
        ),
      }),
    ).toThrow(/sysfs/);
    expect(() =>
      validateOciConfigNoDevices({
        ...cfg,
        process: {
          ...cfg.process,
          rlimits: [{ type: "RLIMIT_NPROC", hard: 2048, soft: 2048 }],
        },
      }),
    ).toThrow(/RLIMIT_NPROC/);

    // Materialize rejects symlinked rw mount & non-block-backed rw mount
    const cfgPath = materializeS9OciBundle(bundleDir, cfg, () => EXT4_SUPER_MAGIC);
    expect(fs.existsSync(cfgPath)).toBe(true);
    expect(() =>
      materializeS9OciBundle(path.join(tmpRoot, "bundle-tmpfs"), cfg, () => TMPFS_MAGIC),
    ).toThrow(NonBlockBackedStorageError);

    const symWs = path.join(tmpRoot, "ws-symlink");
    fs.symlinkSync(wsDir, symWs);
    const symCfg = {
      ...cfg,
      mounts: cfg.mounts.map((m) => (m.destination === "/workspace" ? { ...m, source: symWs } : m)),
    };
    expect(() =>
      materializeS9OciBundle(path.join(tmpRoot, "bundle-sym"), symCfg, () => EXT4_SUPER_MAGIC),
    ).toThrow(/symlink forbidden/);

    // buildS9RunscArgs places global flags before subcommand, omits creation flags on exec,
    // and rejects overlay2=all:memory, rootless=false, and rootless create
    const runArgs = buildS9RunscArgs({
      rootDir: tmpRoot,
      subcommand: "run",
      subcommandArgs: ["--bundle", bundleDir, "cid-1"],
    });
    expect(runArgs.indexOf("--directfs=true")).toBeLessThan(runArgs.indexOf("run"));
    const execArgs = buildS9RunscArgs({
      rootDir: tmpRoot,
      subcommand: "exec",
      subcommandArgs: ["cid-1", "/bin/true"],
    });
    expect(execArgs).not.toContain("--directfs=true");
    expect(execArgs).toContain("exec");
    expect(() =>
      buildS9RunscArgs({
        rootDir: tmpRoot,
        subcommand: "run",
        overlay2: "all:memory" as never,
      }),
    ).toThrow(/overlay2/);
    expect(() =>
      buildS9RunscArgs({
        rootDir: tmpRoot,
        subcommand: "run",
        rootless: false as never,
      }),
    ).toThrow(/rootless/);
    expect(() =>
      buildS9RunscArgs({
        rootDir: tmpRoot,
        subcommand: "create" as never,
      }),
    ).toThrow(/create/);
  });

  it("collectBinaryExtraRoBinds protects broad host roots including /home/<user>, ~/.local/bin, ~/.bun, /tmp, and /var/tmp", () => {
    const fakeHome = path.join(tmpRoot, "home-user");
    const miseNode = path.join(fakeHome, ".local", "share", "mise", "installs", "node", "26", "bin", "node");
    const localBinBun = path.join(fakeHome, ".local", "bin", "bun");
    const dotBunBin = path.join(fakeHome, ".bun", "bin", "bun");
    const tmpBin = "/tmp/bin/custom-tool";
    const binds = collectBinaryExtraRoBinds(
      [miseNode, localBinBun, dotBunBin, tmpBin, "/usr/bin/node"],
      fakeHome,
    );
    expect(binds).toContain(path.join(fakeHome, ".local", "share", "mise", "installs", "node", "26"));
    expect(binds).toContain(localBinBun);
    expect(binds).toContain(dotBunBin);
    expect(binds).toContain(tmpBin);
    expect(binds).not.toContain(path.join(fakeHome, ".bun"));
    expect(binds).not.toContain("/tmp");
    expect(binds).not.toContain(fakeHome);
    expect(binds).not.toContain(path.join(fakeHome, ".local"));
    expect(binds).not.toContain("/usr");
  });

  it("gitFixtureEnv uses a strict allowlist (excluding seeded ambient secrets/GIT_*) and computeLatencySummary validates bounds", () => {
    vi.stubEnv("GIT_DIR", "/seeded/git-dir");
    vi.stubEnv("SSH_ASKPASS", "/seeded/askpass");
    vi.stubEnv("ANTHROPIC_API_KEY", "sk-ant-seeded-secret-value");
    vi.stubEnv("GITHUB_TOKEN", "ghp_seeded_secret_value");
    const env = gitFixtureEnv({ CUSTOM_KEY: "ok" }, tmpRoot);
    expect(env.GIT_DIR).toBeUndefined();
    expect(env.SSH_ASKPASS).toBeUndefined();
    expect(env.ANTHROPIC_API_KEY).toBeUndefined();
    expect(env.GITHUB_TOKEN).toBeUndefined();
    expect(env.GIT_TERMINAL_PROMPT).toBe("0");
    expect(env.GIT_CEILING_DIRECTORIES).toBe(path.resolve(tmpRoot));
    expect(env.CUSTOM_KEY).toBe("ok");

    expect(computeLatencySummary([50, 10, 30, 40, 20])).toEqual({
      count: 5,
      minMs: 10,
      p50Ms: 30,
      p95Ms: 50,
      maxMs: 50,
      meanMs: 30,
    });
    expect(() => computeLatencySummary([])).toThrow();
    expect(() => computeLatencySummary([-1])).toThrow();
    expect(() => computeLatencySummary([Number.NaN])).toThrow();
    expect(() => computePercentile([10, 20], Number.NaN)).toThrow(RangeError);
    expect(() => computePercentile([10, 20], 101)).toThrow(RangeError);
  });

  it("detects raw, 0/1/2-byte phase-shifted base64/base64url, hex, and %XX percent-encoded canaries and enforces planted-file preclaim scanner negative control", () => {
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

    // Missing positive control reports false
    const missingPos = scanSurfaceMapForCanaries({ env: "clean" }, [canary], posCtrl);
    expect(missingPos.positiveControlFound).toBe(false);

    // Raw hit does NOT double-count into encodedHits
    const rawLeak = scanSurfaceMapForCanaries(
      { workspace: `leaked ${canary}`, positive_control: posCtrl },
      [canary],
      posCtrl,
    );
    expect(rawLeak.rawHits).toBe(1);
    expect(rawLeak.encodedHits).toBe(0);

    // 0/1/2-byte shifted base64, base64url, hex, and %XX percent-encoded hits
    const forms = buildPhaseShiftedCanaryForms(canary);
    expect(forms.encodedForms.length).toBeGreaterThanOrEqual(7);
    const fullPct = Array.from(Buffer.from(canary, "utf8"))
      .map((b) => `%${b.toString(16).toUpperCase().padStart(2, "0")}`)
      .join("");
    for (const payload of [
      Buffer.from(canary, "utf8").toString("base64"),
      Buffer.from(`X${canary}ZZZ`, "utf8").toString("base64"),
      Buffer.from(`XX${canary}ZZZ`, "utf8").toString("base64url"),
      Buffer.from(canary, "utf8").toString("hex"),
      fullPct,
    ]) {
      const hit = scanSurfaceMapForCanaries(
        { surf: payload, positive_control: posCtrl },
        [canary],
        posCtrl,
      );
      expect(hit.encodedHits).toBeGreaterThanOrEqual(1);
    }

    // Negative control for writeInSandboxPreClaimScannerScript:
    // (a) reads real planted pos-control file (missing file -> positiveControlFound=false)
    // (b) reads recursive file contents in scanned dir (planted secret.txt -> rawHits >= 1)
    const scannerPath = path.join(tmpRoot, "preclaim-scan.cjs");
    const posFile = path.join(tmpRoot, "pos-control.txt");
    const syntheticWsDir = path.join(tmpRoot, "synthetic-ws");
    fs.mkdirSync(syntheticWsDir, { recursive: true, mode: 0o700 });
    writeInSandboxPreClaimScannerScript(scannerPath);
    fs.writeFileSync(posFile, `${posCtrl}\n`);
    const scannerEnv = minimalHostEnv();
    const outClean = JSON.parse(
      execFileSync(
        process.execPath,
        [scannerPath, path.join(tmpRoot, "nonexistent"), posFile, syntheticWsDir],
        { encoding: "utf8", env: scannerEnv },
      ),
    ) as { surfaces: Record<string, string>; siblingEnoent: boolean };
    expect(outClean.siblingEnoent).toBe(true);
    const cleanScan = scanSurfaceMapForCanaries(outClean.surfaces, [canary], posCtrl);
    expect(cleanScan.positiveControlFound).toBe(true);
    expect(cleanScan.rawHits).toBe(0);

    // Plant a tenant secret file inside scanned workspace -> scanner MUST read file contents and flag rawHits >= 1
    fs.writeFileSync(path.join(syntheticWsDir, "secret.txt"), `tenant-file=${canary}\n`);
    const outLeaked = JSON.parse(
      execFileSync(
        process.execPath,
        [scannerPath, path.join(tmpRoot, "nonexistent"), posFile, syntheticWsDir],
        { encoding: "utf8", env: scannerEnv },
      ),
    ) as { surfaces: Record<string, string>; siblingEnoent: boolean };
    const leakedScan = scanSurfaceMapForCanaries(outLeaked.surfaces, [canary], posCtrl);
    expect(leakedScan.rawHits).toBeGreaterThanOrEqual(1);

    // Missing pos-control file -> positiveControlFound === false
    const outMissing = JSON.parse(
      execFileSync(
        process.execPath,
        [
          scannerPath,
          path.join(tmpRoot, "nonexistent"),
          path.join(tmpRoot, "missing-pos.txt"),
          syntheticWsDir,
        ],
        { encoding: "utf8", env: scannerEnv },
      ),
    ) as { surfaces: Record<string, string>; siblingEnoent: boolean };
    expect(
      scanSurfaceMapForCanaries(outMissing.surfaces, [canary], posCtrl).positiveControlFound,
    ).toBe(false);
  });

  it("builds synthetic bare git repo (with pushed checkpoint ref) and valid USTAR .tgz Bun fixtures offline", () => {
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
    const cpSha = execFileSync("git", ["--git-dir", bareDir, "rev-parse", "refs/checkpoints/cp-001"], {
      encoding: "utf8",
      env: gitFixtureEnv({}, tmpRoot),
    }).trim();
    expect(cpSha).toBe(repo.headSha);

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

  it("exercises UDS mock SSE server, ActiveContainerRegistry, and fail-closed run-s9-live teardown audit offline", async () => {
    const sockDir = path.join(tmpRoot, "uds-broker");
    const sse = await startLocalUdsMockSseServer(sockDir);
    try {
      const body = await new Promise<string>((resolve, reject) => {
        const req = http.request(
          { socketPath: sse.socketPath, path: "/v1/messages", method: "POST" },
          (res) => {
            let data = "";
            res.setEncoding("utf8");
            res.on("data", (chunk) => {
              data += chunk;
            });
            res.on("end", () => resolve(data));
          },
        );
        req.on("error", reject);
        req.end();
      });
      expect(body).toContain("s9-first-token");
      expect(sse.getLastConnectionTimestampMs()).not.toBeNull();
    } finally {
      await sse.close();
    }
    expect(fs.existsSync(sse.socketPath)).toBe(false);

    // ActiveContainerRegistry tracking
    const reg = new ActiveContainerRegistry();
    reg.register({ rootDir: tmpRoot, containerId: "cid-test" });
    expect(reg.size()).toBe(1);
    reg.unregister(tmpRoot, "cid-test");
    expect(reg.size()).toBe(0);

    // Fail-closed auditLingeringResources when runsc list fails
    const stateRoot = path.join(tmpRoot, "state-root");
    fs.mkdirSync(stateRoot, { mode: 0o700 });
    const failClosedAudit = auditLingeringResources({
      runscPath: "/nonexistent/runsc",
      runscStateRoot: stateRoot,
      scratchDir: tmpRoot,
      socketDir: sockDir,
      checkProc: false,
      listRunner: () => ({ status: 1, stdout: "", error: new Error("runsc failed") }),
    });
    expect(failClosedAudit.lingeringContainers).toBe(1);
    expect(failClosedAudit.lingeringScratchDirs).toBe(1);

    const cleanAudit = auditLingeringResources({
      runscPath: "/nonexistent/runsc",
      runscStateRoot: stateRoot,
      scratchDir: path.join(tmpRoot, "deleted-scratch"),
      socketDir: sockDir,
      checkProc: false,
      listRunner: () => ({ status: 0, stdout: "" }),
    });
    expect(cleanAudit).toEqual({
      lingeringContainers: 0,
      lingeringSockets: 0,
      lingeringScratchDirs: 0,
      lingeringPids: 0,
    });

    // Positive lingering socket + non-empty container listing detection
    fs.writeFileSync(path.join(sockDir, "stale.sock"), "");
    const lingeringDetected = auditLingeringResources({
      runscPath: "/nonexistent/runsc",
      runscStateRoot: stateRoot,
      scratchDir: tmpRoot,
      socketDir: sockDir,
      checkProc: false,
      listRunner: () => ({ status: 0, stdout: "cid-1\ncid-2\n" }),
    });
    expect(lingeringDetected.lingeringContainers).toBe(2);
    expect(lingeringDetected.lingeringSockets).toBe(1);
    fs.unlinkSync(path.join(sockDir, "stale.sock"));

    // Quarantine metrics: fails closed on git error and flags all S9-7 restricted paths
    expect(
      classifyQuarantineChangedPaths([
        "apps/web-platform/test/s9-warm-pool-luks-spike/runsc-pin.ts",
        "infra/main.tf",
        "apps/web-platform/test/s2-fs-io-bench-spike/runsc-pin.ts",
        "apps/web-platform/test/helpers/real-sdk-files.ts",
        "docs/legal/gdpr-policy.md",
      ]),
    ).toEqual({
      prodRuntimeFilesEdited: 2,
      sharedHelperFilesEdited: 1,
      legalFilesEdited: 1,
    });

    const failClosedMetrics = measureS9QuarantineMetrics(tmpRoot, {
      gitRunner: () => ({ status: 128, stdout: "" }),
      vitestRunner: () => ({ passed: true, durationMs: 1200 }),
    });
    expect(failClosedMetrics.prodRuntimeFilesEdited).toBe(1);

    expect(signalExitCode("SIGINT")).toBe(130);
    expect(signalExitCode("SIGTERM")).toBe(143);
  });

  it("validates default host-parity disclosure and Candidate 1 structural matrix against strict schema, CLO C2 redaction, negative controls, and wiring", () => {
    const disclosure = buildDefaultHostParityDisclosure();
    const parsedDisclosure =
      S9_EVALUATION_INPUT_SCHEMA.shape.hostParityDisclosure.parse(disclosure);
    expect(parsedDisclosure.caveats).toEqual([...S9_DEFAULT_HOST_PARITY_CAVEATS]);

    const c1Matrix = buildCandidate1CsiStructuralMatrix();
    const parsedC1 = CANDIDATE_1_CSI_MATRIX_SCHEMA.parse(c1Matrix);

    // CLO C2 redaction check: default caveats & C1 matrix must serialize with zero PII/host-path hits.
    const serialized = serializeS9Report({
      hostParityDisclosure: parsedDisclosure,
      candidate1Csi: parsedC1,
    });
    expect(serialized.sha256).toMatch(/^[0-9a-f]{64}$/);

    // Negative controls: >240-char caveat, >200-char C1 disqualifier, and host-path caveat must fail.
    expect(() =>
      S9_EVALUATION_INPUT_SCHEMA.shape.hostParityDisclosure.parse({
        ...disclosure,
        caveats: ["x".repeat(241), ...disclosure.caveats.slice(1)],
      }),
    ).toThrow(/<=240/);
    expect(() =>
      CANDIDATE_1_CSI_MATRIX_SCHEMA.parse({
        ...c1Matrix,
        disqualifiers: ["x".repeat(201), ...c1Matrix.disqualifiers.slice(1)],
      }),
    ).toThrow(/<=200/);
    expect(() =>
      serializeS9Report({
        hostParityDisclosure: {
          ...disclosure,
          caveats: [
            "Leaked /home/alice/.cache/soleur/runsc host path in caveat.",
            ...disclosure.caveats.slice(1),
          ],
        },
      }),
    ).toThrow(S9ReportRedactionError);

    // Source-wiring pin: runS9LiveBenchmarks must call buildDefaultHostParityDisclosure()
    // rather than inlining raw caveats that bypass this regression test.
    const benchSrc = fs
      .readFileSync(path.join(__dirname, "attach-candidates-bench.ts"), "utf8")
      .replace(/\/\*[\s\S]*?\*\//g, "")
      .replace(/^\s*\/\/.*$/gm, "");
    expect(benchSrc).toMatch(/^\s*hostParityDisclosure:\s*buildDefaultHostParityDisclosure\(\),$/m);
  });
});
