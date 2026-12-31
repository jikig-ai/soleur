/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Offline Unit Suite for
 * `runsc-pin.ts`, local mock UDS Anthropic SSE server, CLI argument parser,
 * and multi-encoding canary scanner.
 */
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  assertBlockBackedFilesystem,
  assertRunscVersionOutput,
  assertSafeAncestorDirs,
  buildS10OciConfig,
  buildS10RunscArgs,
  collectBinaryExtraRoBinds,
  computeLatencySummary,
  EXT4_SUPER_MAGIC,
  FUSE_SUPER_MAGIC,
  HUGETLBFS_MAGIC,
  materializeS10OciBundle,
  minimalHostEnv,
  NonBlockBackedStorageError,
  OciConfigValidationError,
  OVERLAYFS_SUPER_MAGIC,
  PINNED_GVISOR_HELPER_SHA256,
  RAMFS_MAGIC,
  RUNSC_PIN,
  RunscPinVerificationError,
  SANDBOX_CLAUDE_CONFIG_DIR,
  TMPFS_MAGIC,
  validateBrokerSocketDir,
  validateOciConfigNoDevices,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import { scanForTenantCanary } from "./resume-contract";
import { startLocalMockAnthropicUdsServer } from "./session-resume-bench";
import { parseS10CliArgs, S10CliHelpSignal } from "./run-s10-live";

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe("S10 runsc-pin: supply-chain pin, statfs guard, OCI builder, & CLI args", () => {
  it("pins exact runsc release-20261226.0 and helper SHA-256 and rejects tampered binaries or versions", () => {
    expect(RUNSC_PIN.releaseTag).toBe("release-20261226.0");
    expect(PINNED_GVISOR_HELPER_SHA256.x86_64).toMatch(/^[0-9a-f]{64}$/);
    expect(assertRunscVersionOutput("runsc version release-20261226.0\nspec: 1.1.0\n")).toBe(
      "release-20261226.0",
    );
    expect(() => assertRunscVersionOutput("runsc version release-20261226.0-dirty\n")).toThrow(
      RunscPinVerificationError,
    );

    const dir = makeTempDir("s10-pin-");
    const fakeBin = path.join(dir, "runsc");
    fs.writeFileSync(fakeBin, "fake-runsc-binary", { mode: 0o755 });
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: fakeBin,
        arch: "x86_64",
        skipExecVersionCheck: true,
      }),
    ).toThrow(RunscPinVerificationError);

    const symlinkBin = path.join(dir, "runsc-link");
    fs.symlinkSync(fakeBin, symlinkBin);
    expect(() =>
      verifyInstalledRunscBinary({
        binaryPath: symlinkBin,
        arch: "x86_64",
        skipExecVersionCheck: true,
      }),
    ).toThrow(RunscPinVerificationError);
  });

  it("rejects tmpfs, ramfs, overlayfs, hugetlbfs, and fuse via bigint statfsSync and accepts ext4", () => {
    const dir = makeTempDir("s10-statfs-");
    for (const banned of [
      TMPFS_MAGIC,
      RAMFS_MAGIC,
      OVERLAYFS_SUPER_MAGIC,
      HUGETLBFS_MAGIC,
      FUSE_SUPER_MAGIC,
    ]) {
      expect(() => assertBlockBackedFilesystem(dir, () => banned)).toThrow(
        NonBlockBackedStorageError,
      );
    }
    const ok = assertBlockBackedFilesystem(dir, () => EXT4_SUPER_MAGIC);
    expect(ok.fsName).toBe("ext4");
    expect(ok.fsMagicHex).toBe("0xef53");
  });

  it("builds device-free OCI config with validated /claude-config mount and extraReadOnlyMappedBinds without noexec", () => {
    const root = makeTempDir("s10-oci-");
    const ws = path.join(root, "ws");
    const cfgDir = path.join(root, "tenant-a-claude-cfg");
    const sdkDir = path.join(root, "fake-sdk");
    const brokerDir = path.join(root, "broker");
    fs.mkdirSync(ws, { mode: 0o755 });
    fs.mkdirSync(cfgDir, { mode: 0o700 });
    fs.mkdirSync(sdkDir, { mode: 0o755 });
    fs.mkdirSync(brokerDir, { mode: 0o700 });

    const cfg = buildS10OciConfig({
      args: ["/usr/bin/node", "-v"],
      workspaceHostDir: ws,
      claudeConfigHostDir: cfgDir,
      brokerSocketHostDir: brokerDir,
      extraReadOnlyMappedBinds: [{ source: sdkDir, destination: "/opt/soleur-sdk/claude-agent-sdk" }],
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
    });
    expect(() => validateOciConfigNoDevices(cfg)).not.toThrow();
    expect(cfg.linux.devices).toEqual([]);
    expect(cfg.root.readonly).toBe(true);
    expect(cfg.process.noNewPrivileges).toBe(true);

    const claudeMount = cfg.mounts.find((m) => m.destination === SANDBOX_CLAUDE_CONFIG_DIR);
    expect(claudeMount?.options).toEqual(["bind", "rw", "nodev", "nosuid", "noexec"]);

    const sdkMount = cfg.mounts.find((m) => m.destination === "/opt/soleur-sdk/claude-agent-sdk");
    expect(sdkMount?.options).toEqual(["bind", "ro", "nodev", "nosuid"]);

    const bundleDir = path.join(root, "bundle");
    const configPath = materializeS10OciBundle(bundleDir, cfg, () => EXT4_SUPER_MAGIC);
    expect(fs.existsSync(configPath)).toBe(true);

    // Rejects claudeConfigHostDir inside workspace git worktree
    const badInsideWs = path.join(ws, ".claude-inside");
    fs.mkdirSync(badInsideWs, { mode: 0o700 });
    expect(() =>
      buildS10OciConfig({
        args: ["/usr/bin/node", "-v"],
        workspaceHostDir: ws,
        claudeConfigHostDir: badInsideWs,
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
      }),
    ).toThrow(OciConfigValidationError);

    // Rejects non-0700 claudeConfigHostDir
    const wideCfg = path.join(root, "wide-cfg");
    fs.mkdirSync(wideCfg, { mode: 0o755 });
    expect(() =>
      buildS10OciConfig({
        args: ["/usr/bin/node", "-v"],
        workspaceHostDir: ws,
        claudeConfigHostDir: wideCfg,
        statfsTypeReader: () => EXT4_SUPER_MAGIC,
      }),
    ).toThrow(OciConfigValidationError);
  });

  it("bans rootless create, enforces global flags before subcommand, guards broad roots, and validates broker/ancestor dirs", () => {
    const dir = makeTempDir("s10-args-");
    const runArgs = buildS10RunscArgs({
      rootDir: dir,
      subcommand: "run",
      subcommandArgs: ["--bundle", dir, "cid-1"],
    });
    expect(runArgs.indexOf("--network=none")).toBeLessThan(runArgs.indexOf("run"));
    expect(runArgs.indexOf("--rootless")).toBeLessThan(runArgs.indexOf("run"));

    expect(() =>
      buildS10RunscArgs({
        rootDir: dir,
        subcommand: "create" as unknown as "run",
      }),
    ).toThrow(OciConfigValidationError);

    const binds = collectBinaryExtraRoBinds(["/usr/bin/node", path.join(os.homedir(), ".local", "bin", "custom-node")]);
    expect(binds).not.toContain(os.homedir());
    expect(binds).not.toContain(path.join(os.homedir(), ".local"));

    const broker = path.join(dir, "broker");
    fs.mkdirSync(broker, { mode: 0o700 });
    expect(() => validateBrokerSocketDir(broker)).not.toThrow();
    expect(() => assertSafeAncestorDirs(broker)).not.toThrow();
    expect(minimalHostEnv().CLAUDE_CODE_PROJECT_DIR_NAME).toBeUndefined();
    expect(minimalHostEnv().NODE_ENV).toBeTruthy();

    const summary = computeLatencySummary([10, 20, 30, 40, 50]);
    expect(summary.p50Ms).toBe(30);
    expect(summary.p95Ms).toBe(50);
  });

  it("parses S10 CLI arguments strictly and rejects missing/unknown flags", () => {
    const parsed = parseS10CliArgs([
      "--runsc",
      "/opt/runsc",
      "--bench-dir",
      "/var/lib/s10",
      "--run-id",
      "s10-unit-run",
      "--out",
      "/var/tmp/out.json",
    ]);
    expect(parsed).toEqual({
      runscPath: "/opt/runsc",
      benchDir: "/var/lib/s10",
      runId: "s10-unit-run",
      outPath: "/var/tmp/out.json",
    });
    expect(() => parseS10CliArgs(["--help"])).toThrow(S10CliHelpSignal);
    expect(() => parseS10CliArgs(["--unknown", "1"])).toThrow(/Unknown/i);
    expect(() => parseS10CliArgs(["--runsc", "/opt/runsc"])).toThrow(/--bench-dir/i);
  });
});

describe("S10 local mock UDS Anthropic SSE server & multi-encoding canary scanner", () => {
  it("captures wire messages[], rejects assistant-terminated prefill with HTTP 400, and supports stop_reason=tool_use", async () => {
    const dir = makeTempDir("s10-mock-");
    const sockPath = path.join(dir, "model.sock");
    const server = await startLocalMockAnthropicUdsServer(sockPath);

    try {
      const postJson = (body: unknown): Promise<{ status: number; body: string }> =>
        new Promise((resolve, reject) => {
          const payload = JSON.stringify(body);
          const req = http.request(
            {
              socketPath: sockPath,
              path: "/v1/messages",
              method: "POST",
              headers: {
                "content-type": "application/json",
                "content-length": Buffer.byteLength(payload),
              },
            },
            (res) => {
              const chunks: Buffer[] = [];
              res.on("data", (c: Buffer) => chunks.push(c));
              res.on("end", () =>
                resolve({ status: res.statusCode ?? 0, body: Buffer.concat(chunks).toString("utf8") }),
              );
            },
          );
          req.on("error", reject);
          req.write(payload);
          req.end();
        });

      const okRes = await postJson({
        model: "claude-sonnet-4-6",
        stream: true,
        messages: [{ role: "user", content: "TURN_1_TOKEN_ALPHA" }],
      });
      expect(okRes.status).toBe(200);
      expect(okRes.body).toContain("message_start");
      expect(okRes.body).toContain("message_stop");

      const prefillRes = await postJson({
        model: "claude-sonnet-4-6",
        stream: true,
        messages: [
          { role: "user", content: "hi" },
          { role: "assistant", content: "partial tail" },
        ],
      });
      expect(prefillRes.status).toBe(400);
      expect(prefillRes.body).toContain("does not support assistant message prefill");

      const toolRes = await postJson({
        model: "claude-sonnet-4-6",
        stream: true,
        messages: [{ role: "user", content: "TRIGGER_TOOL_USE_PARK" }],
      });
      expect(toolRes.status).toBe(200);
      expect(toolRes.body).toContain("tool_use");
      expect(toolRes.body).toContain('"stop_reason":"tool_use"');

      expect(server.getStats().mockHits).toBe(3);
      expect(server.getStats().prefill400Count).toBe(1);
      expect(server.getStats().capturedRequests[0]?.messages).toHaveLength(1);
    } finally {
      await server.close();
    }
  });

  it("detects raw, 0/1/2-byte phase-shifted base64/base64url, hex, and URL-encoded canaries with zero false positives", () => {
    const canary = "S10_TENANT_A_CANARY_9f8e7d6c5b4a";
    const clean = scanForTenantCanary(["ordinary benign workspace output"], canary, true);
    expect(clean.rawHits).toBe(0);
    expect(clean.encodedHits).toBe(0);
    expect(clean.positiveControlFound).toBe(true);

    const shifted1 = Buffer.from(`X${canary}`, "utf8").toString("base64");
    const shifted2 = Buffer.from(`XY${canary}`, "utf8").toString("base64url");
    const hexed = Buffer.from(canary, "utf8").toString("hex");
    const urlEncoded = encodeURIComponent(canary);

    for (const payload of [canary, shifted1, shifted2, hexed, urlEncoded]) {
      const res = scanForTenantCanary([`prefix ${payload} suffix`], canary, true);
      expect(res.rawHits + res.encodedHits).toBeGreaterThan(0);
    }
  });
});
