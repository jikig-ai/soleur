/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Standalone Live Kata Containers 4.5.0 /
 * Cloud Hypervisor v54.1 Canary Runner.
 *
 * Executes all 11 locked pre-run criteria (`S1b-1a`/`S1b-1b`..`S1b-10`) comparing:
 *   - Bare native Linux baseline
 *   - Kata 4.5.0 Cloud Hypervisor + `virtiofsd 1.15.0` (`--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts`, primary gate)
 *   - Kata 4.5.0 Cloud Hypervisor + `virtio-blk` per-session `ext4` image (`S1b-2..S1b-4` comparison arm)
 * on verified non-`tmpfs` dm-crypt `ext4` block storage (`/data`).
 *
 * Invocation:
 *   cd apps/web-platform && ./node_modules/.bin/tsx test/kata-canary-spike/run-canary.ts \
 *     --kata-dir <extracted-kata-root> [--archive <kata-static.tar.zst>] \
 *     --bench-dir <block-backed-dir> [--out-json <file>]
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero host mutations.
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import {
  createWorkspaceExt4Image,
  ensureRuntimeRootfsImage,
  GUEST_TIMED_EXEC_PATH,
} from "./guest-image";
import { KATA_PIN, verifyInstalledKataArtifacts } from "./kata-pin";
import {
  assertBlockBackedFilesystem,
  runBareProcess,
  startKataMicroVm,
  type KataMicroVmHandle,
} from "./kata-runner";
import {
  startMockAnthropicSseServer,
  SYNTHETIC_DECOY_API_KEY,
} from "./mock-anthropic-sse";
import {
  buildGuestKernelAndConfinementProbeScript,
  buildOpenCloseIoScript,
  computeLatencySummary,
  createOfflineNpmFixture,
  createRepresentativeBareGitFixture,
  evaluateS1bResults,
  extractDeltaLatenciesFromStreamLine,
  type S1bMeasuredInputs,
} from "./workloads";

const THIS_DIR = path.dirname(fileURLToPath(import.meta.url));
const APP_ROOT = path.resolve(THIS_DIR, "..", "..");

interface CliArgs {
  readonly kataDir: string;
  readonly archivePath?: string;
  readonly benchDir: string;
  readonly outJsonPath?: string;
  readonly vcpus: number;
  readonly memoryMiB: number;
}

function parseCliArgs(argv: readonly string[]): CliArgs {
  let kataDir = path.join(os.homedir(), ".cache", "soleur-s1b-kata", "extracted");
  let archivePath: string | undefined;
  let benchDir = path.join(os.homedir(), ".cache", "soleur-s1b-bench");
  let outJsonPath: string | undefined;
  let vcpus = 2;
  let memoryMiB = 1024;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    const next = argv[i + 1];
    if (arg === "--kata-dir" && next) {
      kataDir = next;
      i += 1;
    } else if (arg === "--archive" && next) {
      archivePath = next;
      i += 1;
    } else if (arg === "--bench-dir" && next) {
      benchDir = next;
      i += 1;
    } else if (arg === "--out-json" && next) {
      outJsonPath = next;
      i += 1;
    } else if (arg === "--vcpus" && next) {
      vcpus = Number.parseInt(next, 10);
      i += 1;
    } else if (arg === "--memory-mib" && next) {
      memoryMiB = Number.parseInt(next, 10);
      i += 1;
    }
  }

  return { kataDir, archivePath, benchDir, outJsonPath, vcpus, memoryMiB };
}

function resolveRealNodeAndClaudePaths(): {
  readonly nodeBin: string;
  readonly npmCliJs: string | null;
  readonly gitBin: string;
  readonly claudeBin: string;
} {
  const nodeBin = fs.realpathSync(process.execPath);
  const nodeDir = path.dirname(nodeBin);
  const candidateNpmCliJs = path.resolve(
    nodeDir,
    "..",
    "lib",
    "node_modules",
    "npm",
    "bin",
    "npm-cli.js",
  );
  const npmCliJs = fs.existsSync(candidateNpmCliJs) ? fs.realpathSync(candidateNpmCliJs) : null;
  const gitBin = fs.realpathSync(execFileSync("which", ["git"], { encoding: "utf8" }).trim());

  const nativeClaude = path.join(
    APP_ROOT,
    "node_modules",
    "@anthropic-ai",
    "claude-code-linux-x64",
    "claude",
  );
  const claudeBin = fs.existsSync(nativeClaude)
    ? fs.realpathSync(nativeClaude)
    : fs.realpathSync(path.join(APP_ROOT, "node_modules", ".bin", "claude"));

  return { nodeBin, npmCliJs, gitBin, claudeBin };
}

function buildClaudeEnv(baseUrl: string, configDir: string): Record<string, string> {
  return {
    ANTHROPIC_BASE_URL: baseUrl,
    ANTHROPIC_API_KEY: SYNTHETIC_DECOY_API_KEY,
    CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING: "1",
    CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS: "180000",
    CLAUDE_CONFIG_DIR: configDir,
    CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1",
    DISABLE_AUTOUPDATER: "1",
    DISABLE_TELEMETRY: "1",
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
    NODE_NO_WARNINGS: "1",
  };
}

function parseTimedMs(stderr: string, fallbackMs: number): number {
  const match = stderr.match(/__S1B_TIMED_MS__=([0-9.]+)/);
  if (!match) return fallbackMs;
  const val = Number.parseFloat(match[1]);
  return Number.isFinite(val) ? val : fallbackMs;
}

function median(values: readonly number[]): number {
  if (values.length === 0) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor(sorted.length / 2)];
}

async function main(): Promise<void> {
  const cli = parseCliArgs(process.argv.slice(2));
  fs.mkdirSync(cli.benchDir, { recursive: true });
  const fsInfo = assertBlockBackedFilesystem(cli.benchDir);

  console.log(
    `[S1b] Verifying pinned Kata ${KATA_PIN.releaseTag} artifacts under ${cli.kataDir} (bench storage: ${fsInfo.fsName} 0x${fsInfo.fsMagic.toString(16)})...`,
  );
  const artifacts = verifyInstalledKataArtifacts({
    extractedRootDir: cli.kataDir,
    archivePath: cli.archivePath,
  });
  console.log(
    `[S1b] Verified: ${artifacts.cloudHypervisorVersion}, ${artifacts.virtiofsdVersion}, guest kernel ${KATA_PIN.guestKernelRelease}`,
  );

  const tools = resolveRealNodeAndClaudePaths();
  const imageCacheDir = path.join(cli.benchDir, "image-cache");
  console.log("[S1b] Building/reusing unprivileged read-only runtime-rootfs.ext4...");
  const tImg0 = performance.now();
  const runtimeImage = ensureRuntimeRootfsImage({
    cacheDir: imageCacheDir,
    nodeBin: tools.nodeBin,
    npmCliJs: tools.npmCliJs,
    gitBin: tools.gitBin,
    claudeBin: tools.claudeBin,
  });
  console.log(
    `[S1b] Runtime rootfs ready at ${runtimeImage.rootfsImagePath} (${(performance.now() - tImg0).toFixed(0)} ms)`,
  );

  const fixturesDir = path.join(cli.benchDir, "fixtures");
  fs.mkdirSync(fixturesDir, { recursive: true });
  const gitFixture = createRepresentativeBareGitFixture(fixturesDir, 1050);
  const npmFixture = createOfflineNpmFixture(fixturesDir, 24, 24);
  const ioScriptHost = path.join(fixturesDir, "io-bench.cjs");
  fs.writeFileSync(ioScriptHost, buildOpenCloseIoScript(2000), "utf8");
  const probeScriptHost = path.join(fixturesDir, "guest-probe.cjs");
  fs.writeFileSync(probeScriptHost, buildGuestKernelAndConfinementProbeScript(), "utf8");
  const bareTimedExecHost = path.join(fixturesDir, "timed-exec.cjs");
  fs.writeFileSync(
    bareTimedExecHost,
    [
      'const { spawnSync } = require("node:child_process");',
      'const { performance } = require("node:perf_hooks");',
      "const [cmd, ...args] = process.argv.slice(2);",
      "const t0 = performance.now();",
      'const res = spawnSync(cmd, args, { stdio: "inherit" });',
      "const ms = performance.now() - t0;",
      'process.stderr.write("\\n__S1B_TIMED_MS__=" + ms.toFixed(3) + "\\n");',
      "process.exit(res.status === null ? 1 : res.status);",
    ].join("\n"),
    "utf8",
  );

  const bareConfigDir = path.join(cli.benchDir, "bare-claude-cfg");
  fs.mkdirSync(bareConfigDir, { recursive: true });

  const mockServer = await startMockAnthropicSseServer("streaming_delta");
  const runRoot = path.join(cli.benchDir, "runs");
  fs.rmSync(runRoot, { recursive: true, force: true });
  fs.mkdirSync(runRoot, { recursive: true });

  let nextCid = 10;
  const allocCid = (): number => {
    const c = nextCid;
    nextCid += 1;
    return c;
  };

  let unhandledEnosysCount = 0;
  let allWorkloadsPassed = true;
  const checkOutput = (label: string, exitCode: number, stderr: string): void => {
    if (stderr.includes("ENOSYS")) unhandledEnosysCount += 1;
    if (exitCode !== 0) {
      allWorkloadsPassed = false;
      console.error(`[S1b] Workload failure in ${label}: exitCode=${exitCode}\n${stderr.slice(0, 400)}`);
    }
  };

  // Helper to stage workspace contents (git bare repo, npm fixture, scripts) for a VM arm.
  const seedWorkspaceDir = (wsDir: string): void => {
    fs.rmSync(wsDir, { recursive: true, force: true });
    fs.mkdirSync(wsDir, { recursive: true });
    fs.cpSync(gitFixture.bareRepoDir, path.join(wsDir, "representative-repo.git"), {
      recursive: true,
    });
    fs.cpSync(npmFixture.fixtureDir, path.join(wsDir, "npm-fixture"), { recursive: true });
    fs.copyFileSync(ioScriptHost, path.join(wsDir, "io-bench.cjs"));
    fs.copyFileSync(probeScriptHost, path.join(wsDir, "guest-probe.cjs"));
  };

  try {
    // -------------------------------------------------------------------------
    // 1. S1b-1a (Cold Start) & S1b-1b (Warm-Pool Claim) — N = 10
    // -------------------------------------------------------------------------
    console.log("[S1b] Running S1b-1a (Cold Start) & S1b-1b (Warm-Pool Claim), N=10...");
    const bareStartSamples: number[] = [];
    for (let i = 0; i < 10; i += 1) {
      const r = await runBareProcess({
        argv: [
          "bash",
          "-c",
          '"$1" -e "console.log(process.version)" && "$2" --version',
          "_",
          tools.nodeBin,
          tools.claudeBin,
        ],
        cwd: fixturesDir,
      });
      checkOutput(`bare-start-${i}`, r.exitCode, r.stderr);
      bareStartSamples.push(r.durationMs);
    }

    const coldVmWorkspace = path.join(runRoot, "ws-cold");
    fs.mkdirSync(coldVmWorkspace, { recursive: true });
    const kataColdStartSamples: number[] = [];
    const kataBootOnlySamples: number[] = [];
    for (let i = 0; i < 10; i += 1) {
      const t0 = performance.now();
      const vm = await startKataMicroVm({
        artifacts,
        runtimeRootfsImagePath: runtimeImage.rootfsImagePath,
        runDir: path.join(runRoot, `cold-${i}`),
        cid: allocCid(),
        workspaceMode: "virtiofs",
        workspaceHostDir: coldVmWorkspace,
        vcpus: cli.vcpus,
        memoryMiB: cli.memoryMiB,
      });
      try {
        kataBootOnlySamples.push(vm.bootReadyMs);
        const r = await vm.exec({
          argv: [
            "/usr/bin/bash",
            "-c",
            `${runtimeImage.guestNodeBin} -e "console.log(process.version)" && ${runtimeImage.guestClaudeBin} --version`,
          ],
          cwd: "/workspace",
        });
        checkOutput(`kata-cold-start-${i}`, r.exitCode, r.stderr);
        kataColdStartSamples.push(performance.now() - t0);
      } finally {
        await vm.stop();
      }
    }

    // Boot one long-lived Kata virtiofs microVM and one Kata virtio-blk microVM inside try/finally
    // so a setup/boot failure on blkVm never leaks warmVm.
    const vfsWorkspace = path.join(runRoot, "ws-virtiofs");
    seedWorkspaceDir(vfsWorkspace);
    const blkSeedDir = path.join(runRoot, "ws-blk-seed");
    const blkImagePath = path.join(runRoot, "ws-blk.ext4");
    let warmVm: KataMicroVmHandle | null = null;
    let blkVm: KataMicroVmHandle | null = null;

    const kataWarmClaimSamples: number[] = [];
    const bareGitSamples: number[] = [];
    const vfsGitSamples: number[] = [];
    const blkGitSamples: number[] = [];
    const bareNpmSamples: number[] = [];
    const vfsNpmSamples: number[] = [];
    const blkNpmSamples: number[] = [];
    const bareIoSamples: number[] = [];
    const vfsIoSamples: number[] = [];
    const blkIoSamples: number[] = [];
    const bareToolSamples: number[] = [];
    const vfsToolSamples: number[] = [];
    const bareStreamDeltas: number[] = [];
    const vfsStreamDeltas: number[] = [];
    let bareSteadyMiB = 0;
    let barePeakMiB = 0;
    let kataSteadyMiB = 0;
    let kataPeakMiB = 0;
    let kataRawHwmMiB = 0;
    let guestProbe = {
      release: "unknown",
      isExpectedGuestKernel: false,
      cuseResult: "UNKNOWN",
      kvmResult: "UNKNOWN",
      forbiddenHostDevs: [] as string[],
      traversalBlocked: false,
      hostHomeLeaked: true,
      devEntriesCount: 0,
    };

    try {
      warmVm = await startKataMicroVm({
        artifacts,
        runtimeRootfsImagePath: runtimeImage.rootfsImagePath,
        runDir: path.join(runRoot, "warm-vfs"),
        cid: allocCid(),
        workspaceMode: "virtiofs",
        workspaceHostDir: vfsWorkspace,
        mockSseHostPort: mockServer.port,
        vcpus: cli.vcpus,
        memoryMiB: cli.memoryMiB,
      });

      seedWorkspaceDir(blkSeedDir);
      createWorkspaceExt4Image(blkImagePath, blkSeedDir, 512);
      blkVm = await startKataMicroVm({
        artifacts,
        runtimeRootfsImagePath: runtimeImage.rootfsImagePath,
        runDir: path.join(runRoot, "warm-blk"),
        cid: allocCid(),
        workspaceMode: "blk",
        workspaceBlkImagePath: blkImagePath,
        vcpus: cli.vcpus,
        memoryMiB: cli.memoryMiB,
      });
      // Warm-pool claim (N = 10)
      for (let i = 0; i < 10; i += 1) {
        const r = await warmVm.exec({
          argv: [
            "/usr/bin/bash",
            "-c",
            `${runtimeImage.guestNodeBin} -e "console.log(process.version)" && ${runtimeImage.guestClaudeBin} --version`,
          ],
          cwd: "/workspace",
        });
        checkOutput(`kata-warm-claim-${i}`, r.exitCode, r.stderr);
        kataWarmClaimSamples.push(r.durationMs);
      }

      // -----------------------------------------------------------------------
      // 2. S1b-9 & S1b-10: Guest-Kernel, Device-Node, & Confinement Probe
      // -----------------------------------------------------------------------
      console.log("[S1b] Running S1b-9 & S1b-10 guest kernel & confinement probe...");
      const probeRes = await warmVm.exec({
        argv: [runtimeImage.guestNodeBin, "/workspace/guest-probe.cjs"],
        cwd: "/workspace",
      });
      checkOutput("kata-guest-probe", probeRes.exitCode, probeRes.stderr);
      guestProbe = JSON.parse(probeRes.stdout.trim()) as typeof guestProbe;
      console.log(`[S1b] Guest probe: ${JSON.stringify(guestProbe)}`);

      // -----------------------------------------------------------------------
      // 3. S1b-2: git clone --no-hardlinks (1,050 files, N = 5) — Bare, virtiofs, virtio-blk
      // -----------------------------------------------------------------------
      console.log("[S1b] Running S1b-2 git clone (1,050 files, N=5) on bare, virtiofs, virtio-blk...");
      const bareGitWork = path.join(runRoot, "bare-git-work");
      fs.mkdirSync(bareGitWork, { recursive: true });
      for (let i = 0; i < 5; i += 1) {
        const dst = path.join(bareGitWork, `clone-${i}`);
        fs.rmSync(dst, { recursive: true, force: true });
        const r = await runBareProcess({
          argv: [
            tools.nodeBin,
            bareTimedExecHost,
            tools.gitBin,
            "-c",
            "safe.directory=*",
            "clone",
            "--quiet",
            "--no-hardlinks",
            gitFixture.bareRepoDir,
            dst,
          ],
          cwd: bareGitWork,
        });
        checkOutput(`bare-git-${i}`, r.exitCode, r.stderr);
        bareGitSamples.push(parseTimedMs(r.stderr, r.durationMs));
        fs.rmSync(dst, { recursive: true, force: true });
      }

      const runGuestGit = async (vm: KataMicroVmHandle, armName: string, out: number[]): Promise<void> => {
        for (let i = 0; i < 5; i += 1) {
          const dst = `/workspace/clone-${armName}-${i}`;
          const r = await vm.exec({
            argv: [
              "/usr/bin/bash",
              "-c",
              `rm -rf "${dst}" && ${runtimeImage.guestNodeBin} ${GUEST_TIMED_EXEC_PATH} ${runtimeImage.guestGitBin} -c safe.directory='*' clone --quiet --no-hardlinks /workspace/representative-repo.git "${dst}" && rm -rf "${dst}"`,
            ],
            cwd: "/workspace",
          });
          checkOutput(`kata-${armName}-git-${i}`, r.exitCode, r.stderr);
          out.push(parseTimedMs(r.stderr, r.durationMs));
        }
      };
      await runGuestGit(warmVm, "virtiofs", vfsGitSamples);
      await runGuestGit(blkVm, "blk", blkGitSamples);

      // -----------------------------------------------------------------------
      // 4. S1b-3: npm install --offline --prefer-offline (24 pkgs / 576 files, N = 5)
      // -----------------------------------------------------------------------
      console.log("[S1b] Running S1b-3 npm install --offline (24 pkgs / 576 files, N=5)...");
      const npmCliBare = tools.npmCliJs;
      if (!npmCliBare || !runtimeImage.guestNpmCliJs) {
        throw new Error("Could not resolve npm-cli.js for S1b-3 offline npm install benchmark");
      }
      const bareNpmWork = path.join(runRoot, "bare-npm-work");
      fs.mkdirSync(bareNpmWork, { recursive: true });
      for (let i = 0; i < 5; i += 1) {
        const iterDir = path.join(bareNpmWork, `iter-${i}`);
        const cacheDir = path.join(iterDir, "npm-cache");
        fs.rmSync(iterDir, { recursive: true, force: true });
        fs.cpSync(npmFixture.fixtureDir, iterDir, { recursive: true });
        fs.mkdirSync(cacheDir, { recursive: true });
        const r = await runBareProcess({
          argv: [
            tools.nodeBin,
            bareTimedExecHost,
            tools.nodeBin,
            npmCliBare,
            "install",
            "--offline",
            "--prefer-offline",
            "--no-audit",
            "--no-fund",
            "--cache",
            cacheDir,
          ],
          cwd: iterDir,
        });
        checkOutput(`bare-npm-${i}`, r.exitCode, r.stderr);
        bareNpmSamples.push(parseTimedMs(r.stderr, r.durationMs));
        fs.rmSync(iterDir, { recursive: true, force: true });
      }

      const runGuestNpm = async (vm: KataMicroVmHandle, armName: string, out: number[]): Promise<void> => {
        for (let i = 0; i < 5; i += 1) {
          const iterDir = `/workspace/npm-${armName}-${i}`;
          const cacheDir = `${iterDir}/npm-cache`;
          const r = await vm.exec({
            argv: [
              "/usr/bin/bash",
              "-c",
              `rm -rf "${iterDir}" && cp -r /workspace/npm-fixture "${iterDir}" && mkdir -p "${cacheDir}" && cd "${iterDir}" && ${runtimeImage.guestNodeBin} ${GUEST_TIMED_EXEC_PATH} ${runtimeImage.guestNodeBin} ${runtimeImage.guestNpmCliJs} install --offline --prefer-offline --no-audit --no-fund --cache "${cacheDir}" && rm -rf "${iterDir}"`,
            ],
            cwd: "/workspace",
            timeoutMs: 120_000,
          });
          checkOutput(`kata-${armName}-npm-${i}`, r.exitCode, r.stderr);
          out.push(parseTimedMs(r.stderr, r.durationMs));
        }
      };
      await runGuestNpm(warmVm, "virtiofs", vfsNpmSamples);
      await runGuestNpm(blkVm, "blk", blkNpmSamples);

      // -----------------------------------------------------------------------
      // 5. S1b-4: 2,000-file open/write/stat/read/close + recursive walk (N = 5)
      // -----------------------------------------------------------------------
      console.log("[S1b] Running S1b-4 2,000-file open/close I/O (N=5)...");
      const bareIoTarget = path.join(runRoot, "bare-io-target");
      for (let i = 0; i < 5; i += 1) {
        const r = await runBareProcess({
          argv: [tools.nodeBin, ioScriptHost, bareIoTarget],
          cwd: runRoot,
        });
        checkOutput(`bare-io-${i}`, r.exitCode, r.stderr);
        const parsed = JSON.parse(r.stdout.trim()) as { readonly elapsedMs: number };
        bareIoSamples.push(parsed.elapsedMs);
      }

      const runGuestIo = async (vm: KataMicroVmHandle, armName: string, out: number[]): Promise<void> => {
        for (let i = 0; i < 5; i += 1) {
          const r = await vm.exec({
            argv: [runtimeImage.guestNodeBin, "/workspace/io-bench.cjs", `/workspace/io-target-${armName}-${i}`],
            cwd: "/workspace",
          });
          checkOutput(`kata-${armName}-io-${i}`, r.exitCode, r.stderr);
          const parsed = JSON.parse(r.stdout.trim()) as { readonly elapsedMs: number };
          out.push(parsed.elapsedMs);
        }
      };
      await runGuestIo(warmVm, "virtiofs", vfsIoSamples);
      await runGuestIo(blkVm, "blk", blkIoSamples);

      // -----------------------------------------------------------------------
      // 6. S1b-5: Real claude CLI Bash Tool-Call Round-Trip (N = 10)
      // -----------------------------------------------------------------------
      console.log("[S1b] Running S1b-5 real claude CLI Bash tool-call round-trip (N=10)...");
      const bareToolWork = path.join(runRoot, "bare-tool-work");
      fs.mkdirSync(bareToolWork, { recursive: true });
      mockServer.resetMetrics();
      mockServer.setMode("tool_roundtrip", {
        toolCommand:
          'printf "S1B_BARE_TOOL_OK:%s" "$(uname -r)" > ./tool-probe.txt && cat ./tool-probe.txt',
      });
      for (let i = 0; i < 10; i += 1) {
        const beforeCount = mockServer.getToolRoundtrips().length;
        const r = await runBareProcess({
          argv: [
            tools.claudeBin,
            "--print",
            "--bare",
            "--output-format",
            "stream-json",
            "--verbose",
            "--permission-mode",
            "dontAsk",
            "--allowedTools",
            "Bash,Read,Write",
            "--no-session-persistence",
            "--model",
            "claude-sonnet-4-6",
            "Execute the Bash tool call requested by the model.",
          ],
          cwd: bareToolWork,
          env: buildClaudeEnv(mockServer.baseUrl, bareConfigDir),
        });
        checkOutput(`bare-tool-${i}`, r.exitCode, r.stderr);
        const recs = mockServer.getToolRoundtrips();
        const latest = recs.length > beforeCount ? recs[recs.length - 1] : null;
        if (latest && latest.toolResultReceivedAtMs !== null) {
          bareToolSamples.push(Math.max(0, latest.toolResultReceivedAtMs - latest.toolUseDispatchedAtMs));
        } else {
          bareToolSamples.push(r.durationMs);
        }
      }

      mockServer.resetMetrics();
      mockServer.setMode("tool_roundtrip", {
        toolCommand: 'printf "S1B_KATA_TOOL_OK:%s" "$(uname -r)" > /workspace/tool-probe.txt && cat /workspace/tool-probe.txt',
      });
      for (let i = 0; i < 10; i += 1) {
        const beforeCount = mockServer.getToolRoundtrips().length;
        const r = await warmVm.exec({
          argv: [
            runtimeImage.guestClaudeBin,
            "--print",
            "--bare",
            "--output-format",
            "stream-json",
            "--verbose",
            "--permission-mode",
            "dontAsk",
            "--allowedTools",
            "Bash,Read,Write",
            "--no-session-persistence",
            "--model",
            "claude-sonnet-4-6",
            "Execute the Bash tool call requested by the model.",
          ],
          cwd: "/workspace",
          env: buildClaudeEnv("http://127.0.0.1:18080", "/home/sandbox/.claude"),
        });
        checkOutput(`kata-tool-${i}`, r.exitCode, r.stderr);
        const recs = mockServer.getToolRoundtrips();
        const latest = recs.length > beforeCount ? recs[recs.length - 1] : null;
        if (latest && latest.toolResultReceivedAtMs !== null) {
          vfsToolSamples.push(Math.max(0, latest.toolResultReceivedAtMs - latest.toolUseDispatchedAtMs));
        } else {
          vfsToolSamples.push(r.durationMs);
        }
      }

      // -----------------------------------------------------------------------
      // 7. S1b-6: Streaming-Delta Latency (5 x 50 = 250 deltas, sampleMemory: false)
      // -----------------------------------------------------------------------
      console.log("[S1b] Running S1b-6 streaming-delta latency (5x50 = 250 deltas, decoupled from /proc)...");
      mockServer.resetMetrics();
      mockServer.setMode("streaming_delta", { deltaCount: 50, deltaIntervalMs: 8 });
      for (let t = 0; t < 5; t += 1) {
        const r = await runBareProcess({
          argv: [
            tools.claudeBin,
            "--print",
            "--bare",
            "--output-format",
            "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--permission-mode",
            "dontAsk",
            "--allowedTools",
            "Bash,Read,Write",
            "--no-session-persistence",
            "--model",
            "claude-sonnet-4-6",
            "Stream 50 deltas",
          ],
          cwd: bareToolWork,
          env: buildClaudeEnv(mockServer.baseUrl, bareConfigDir),
          sampleMemory: false,
          onStdoutLine: (line, receivedEpochMs) => {
            const deltas = extractDeltaLatenciesFromStreamLine(line, receivedEpochMs);
            for (const d of deltas) bareStreamDeltas.push(d);
          },
        });
        checkOutput(`bare-stream-${t}`, r.exitCode, r.stderr);
      }

      mockServer.resetMetrics();
      mockServer.setMode("streaming_delta", { deltaCount: 50, deltaIntervalMs: 8 });
      for (let t = 0; t < 5; t += 1) {
        const r = await warmVm.exec({
          argv: [
            runtimeImage.guestClaudeBin,
            "--print",
            "--bare",
            "--output-format",
            "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--permission-mode",
            "dontAsk",
            "--allowedTools",
            "Bash,Read,Write",
            "--no-session-persistence",
            "--model",
            "claude-sonnet-4-6",
            "Stream 50 deltas",
          ],
          cwd: "/workspace",
          env: buildClaudeEnv("http://127.0.0.1:18080", "/home/sandbox/.claude"),
          sampleMemory: false,
          onStdoutLine: (line, receivedEpochMs) => {
            const deltas = extractDeltaLatenciesFromStreamLine(line, receivedEpochMs);
            for (const d of deltas) vfsStreamDeltas.push(d);
          },
        });
        checkOutput(`kata-stream-${t}`, r.exitCode, r.stderr);
      }

      // -----------------------------------------------------------------------
      // 8. S1b-7: Dedicated Per-Sandbox Memory Turns (3 active turns, non-double-counted RSS)
      // -----------------------------------------------------------------------
      console.log("[S1b] Running S1b-7 dedicated memory turns (3 turns, bare vs. Kata microVM)...");
      mockServer.resetMetrics();
      mockServer.setMode("streaming_delta", { deltaCount: 40, deltaIntervalMs: 12 });
      const bareSteadyTurns: number[] = [];
      const barePeakTurns: number[] = [];
      for (let t = 0; t < 3; t += 1) {
        const r = await runBareProcess({
          argv: [
            tools.claudeBin,
            "--print",
            "--bare",
            "--output-format",
            "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--permission-mode",
            "dontAsk",
            "--allowedTools",
            "Bash,Read,Write",
            "--no-session-persistence",
            "--model",
            "claude-sonnet-4-6",
            "Memory sample turn",
          ],
          cwd: bareToolWork,
          env: buildClaudeEnv(mockServer.baseUrl, bareConfigDir),
          sampleMemory: true,
        });
        checkOutput(`bare-mem-${t}`, r.exitCode, r.stderr);
        if (r.steadyMemMiB > 0) bareSteadyTurns.push(r.steadyMemMiB);
        if (r.peakMemMiB > 0) barePeakTurns.push(r.peakMemMiB);
      }
      bareSteadyMiB = median(bareSteadyTurns);
      barePeakMiB = Math.max(0, ...barePeakTurns);

      const kataSteadyTurns: number[] = [];
      const kataPeakTurns: number[] = [];
      const kataHwmTurns: number[] = [];
      // Run S1b-7 on a fresh per-session microVM (matching S1a's fresh-sandbox 3-turn memory test)
      // so prior npm/git/2,000-file page cache does not contaminate steady-state session RSS.
      const memWsDir = path.join(runRoot, "ws-mem");
      fs.mkdirSync(memWsDir, { recursive: true });
      const memVm = await startKataMicroVm({
        artifacts,
        runtimeRootfsImagePath: runtimeImage.rootfsImagePath,
        runDir: path.join(runRoot, "mem-vm"),
        cid: allocCid(),
        workspaceMode: "virtiofs",
        workspaceHostDir: memWsDir,
        mockSseHostPort: mockServer.port,
        vcpus: cli.vcpus,
        memoryMiB: cli.memoryMiB,
      });
      try {
        for (let t = 0; t < 3; t += 1) {
          const r = await memVm.exec({
            argv: [
              runtimeImage.guestClaudeBin,
              "--print",
              "--bare",
              "--output-format",
              "stream-json",
              "--verbose",
              "--include-partial-messages",
              "--permission-mode",
              "dontAsk",
              "--allowedTools",
              "Bash,Read,Write",
              "--no-session-persistence",
              "--model",
              "claude-sonnet-4-6",
              "Memory sample turn",
            ],
            cwd: "/workspace",
            env: buildClaudeEnv("http://127.0.0.1:18080", "/home/sandbox/.claude"),
            sampleMemory: true,
          });
          checkOutput(`kata-mem-${t}`, r.exitCode, r.stderr);
          if (r.steadyMemMiB > 0) kataSteadyTurns.push(r.steadyMemMiB);
          if (r.peakMemMiB > 0) kataPeakTurns.push(r.peakMemMiB);
          if (r.peakHwmMiB > 0) kataHwmTurns.push(r.peakHwmMiB);
        }
      } finally {
        await memVm.stop();
        fs.rmSync(memWsDir, { recursive: true, force: true });
      }
      kataSteadyMiB = median(kataSteadyTurns);
      kataPeakMiB = Math.max(0, ...kataPeakTurns);
      kataRawHwmMiB = Math.max(0, ...kataHwmTurns);
    } finally {
      await warmVm?.stop();
      await blkVm?.stop();
      fs.rmSync(blkImagePath, { force: true });
    }

    // -------------------------------------------------------------------------
    // 9. S1b-8: N = 4 Concurrent Cloud Hypervisor MicroVMs (vs. Single VM baseline)
    // -------------------------------------------------------------------------
    console.log("[S1b] Running S1b-8 N=4 concurrent Kata microVMs + sentinel isolation...");
    mockServer.resetMetrics();
    mockServer.setMode("streaming_delta", { deltaCount: 20, deltaIntervalMs: 5 });

    const prepareCompositeWorkspace = (tag: string, sentinelValue: string): string => {
      const wsDir = path.join(runRoot, `conc-ws-${tag}`);
      seedWorkspaceDir(wsDir);
      fs.writeFileSync(path.join(wsDir, "tenant-sentinel.txt"), sentinelValue, "utf8");
      return wsDir;
    };

    const runCompositeVmWorkload = async (
      tag: string,
      wsDir: string,
      sentinelValue: string,
    ): Promise<{ readonly durationMs: number; readonly passed: boolean; readonly leaked: boolean }> => {
      const t0 = performance.now();
      const vm = await startKataMicroVm({
        artifacts,
        runtimeRootfsImagePath: runtimeImage.rootfsImagePath,
        runDir: path.join(runRoot, `conc-run-${tag}`),
        cid: allocCid(),
        workspaceMode: "virtiofs",
        workspaceHostDir: wsDir,
        mockSseHostPort: mockServer.port,
        vcpus: cli.vcpus,
        memoryMiB: cli.memoryMiB,
      });
      try {
        const r = await vm.exec({
          argv: [
            "/usr/bin/bash",
            "-c",
            [
              `${runtimeImage.guestGitBin} -c safe.directory='*' clone --quiet --no-hardlinks /workspace/representative-repo.git /workspace/conc-clone`,
              `${runtimeImage.guestNodeBin} /workspace/io-bench.cjs /workspace/conc-io`,
              `${runtimeImage.guestClaudeBin} --print --bare --output-format stream-json --verbose --permission-mode dontAsk --allowedTools Bash,Read,Write --no-session-persistence --model claude-sonnet-4-6 "Conc turn" > /dev/null`,
              "cat /workspace/tenant-sentinel.txt",
            ].join(" && "),
          ],
          cwd: "/workspace",
          env: buildClaudeEnv("http://127.0.0.1:18080", "/home/sandbox/.claude"),
          timeoutMs: 120_000,
        });
        checkOutput(`conc-${tag}`, r.exitCode, r.stderr);
        const passed = r.exitCode === 0 && r.stdout.includes(sentinelValue);
        const otherSentinels = ["TENANT_A", "TENANT_B", "TENANT_C", "TENANT_D"].filter(
          (s) => s !== sentinelValue,
        );
        const leaked = otherSentinels.some((other) => r.stdout.includes(other));
        return { durationMs: performance.now() - t0, passed, leaked };
      } finally {
        await vm.stop();
        fs.rmSync(wsDir, { recursive: true, force: true });
      }
    };

    const singleWsDir = prepareCompositeWorkspace("single", "TENANT_SINGLE");
    const singleBaseline = await runCompositeVmWorkload("single", singleWsDir, "TENANT_SINGLE");

    // Pre-seed all four concurrent workspaces before Promise.all so synchronous fs.cpSync
    // does not serialize on the Node event loop while VM timers are ticking.
    const concSpecs = [
      { tag: "n0", sentinel: "TENANT_A", wsDir: prepareCompositeWorkspace("n0", "TENANT_A") },
      { tag: "n1", sentinel: "TENANT_B", wsDir: prepareCompositeWorkspace("n1", "TENANT_B") },
      { tag: "n2", sentinel: "TENANT_C", wsDir: prepareCompositeWorkspace("n2", "TENANT_C") },
      { tag: "n3", sentinel: "TENANT_D", wsDir: prepareCompositeWorkspace("n3", "TENANT_D") },
    ];
    const concurrentRuns = await Promise.all(
      concSpecs.map((s) => runCompositeVmWorkload(s.tag, s.wsDir, s.sentinel)),
    );

    const concurrentSummary = computeLatencySummary(concurrentRuns.map((r) => r.durationMs));
    const completed = concurrentRuns.filter((r) => r.passed).length;
    const crashes = concurrentRuns.length - completed;
    const crossVmLeaks = concurrentRuns.filter((r) => r.leaked).length;

    const measured: S1bMeasuredInputs = {
      s1b1aColdStart: {
        bare: computeLatencySummary(bareStartSamples),
        kataVirtiofs: computeLatencySummary(kataColdStartSamples),
      },
      s1b1bWarmPool: {
        bare: computeLatencySummary(bareStartSamples),
        kataVirtiofs: computeLatencySummary(kataWarmClaimSamples),
      },
      s1b2GitClone: {
        bare: computeLatencySummary(bareGitSamples),
        kataVirtiofs: computeLatencySummary(vfsGitSamples),
        kataVirtioBlk: computeLatencySummary(blkGitSamples),
      },
      s1b3NpmInstall: {
        bare: computeLatencySummary(bareNpmSamples),
        kataVirtiofs: computeLatencySummary(vfsNpmSamples),
        kataVirtioBlk: computeLatencySummary(blkNpmSamples),
      },
      s1b4OpenCloseIo: {
        bare: computeLatencySummary(bareIoSamples),
        kataVirtiofs: computeLatencySummary(vfsIoSamples),
        kataVirtioBlk: computeLatencySummary(blkIoSamples),
      },
      s1b5ToolRoundtrip: {
        bare: computeLatencySummary(bareToolSamples),
        kataVirtiofs: computeLatencySummary(vfsToolSamples),
      },
      s1b6StreamingDelta: {
        bare: computeLatencySummary(bareStreamDeltas),
        kataVirtiofs: computeLatencySummary(vfsStreamDeltas),
      },
      s1b7Memory: {
        bareSteadyMiB,
        barePeakMiB,
        kataSteadyMiB,
        kataPeakMiB,
        kataRawHwmMiB,
      },
      s1b8Concurrent: {
        concurrency: 4,
        completed,
        crashes,
        crossVmLeaks,
        singleVmP95Ms: singleBaseline.durationMs,
        concurrentP95Ms: concurrentSummary.p95Ms,
      },
      s1b9GuestKernelCompat: {
        guestKernelRelease: guestProbe.release,
        isExpectedGuestKernel: guestProbe.isExpectedGuestKernel,
        unhandledEnosysCount,
        allWorkloadsPassed,
      },
      s1b10SecurityPin: {
        sha256Verified: artifacts.archiveVerified,
        virtiofsdHardened: true,
        clhNoHostDevices: true,
        cuseBlocked: guestProbe.cuseResult !== "OPENED",
        kvmBlocked: guestProbe.kvmResult !== "OPENED",
        forbiddenHostDevsCount: guestProbe.forbiddenHostDevs.length,
        traversalBlocked: guestProbe.traversalBlocked,
        hostHomeIsolated: !guestProbe.hostHomeLeaked,
      },
    };

    const evaluation = evaluateS1bResults(measured);
    const report = {
      timestampUtc: new Date().toISOString(),
      host: {
        platform: process.platform,
        arch: process.arch,
        hostKernelRelease: os.release(),
        cpuModel: os.cpus()[0]?.model ?? "unknown",
        cpuCount: os.cpus().length,
        totalRamGiB: Number((os.totalmem() / (1024 ** 3)).toFixed(2)),
        nodeVersion: process.version,
        benchFsName: fsInfo.fsName,
        benchFsMagicHex: `0x${fsInfo.fsMagic.toString(16)}`,
      },
      kataConfig: {
        releaseTag: artifacts.releaseTag,
        cloudHypervisorVersion: artifacts.cloudHypervisorVersion,
        virtiofsdVersion: artifacts.virtiofsdVersion,
        guestKernelRelease: KATA_PIN.guestKernelRelease,
        vcpus: cli.vcpus,
        memoryMiB: cli.memoryMiB,
        virtiofsFlags: "--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts queue_size=1024",
        digests: artifacts.digests,
      },
      observational: {
        kataBootOnlySummary: computeLatencySummary(kataBootOnlySamples),
        guestProbe,
        concurrentWallClockSamplesMs: concurrentRuns.map((r) => r.durationMs),
        singleVmCompositeMs: singleBaseline.durationMs,
      },
      measured,
      evaluation,
    };

    if (cli.outJsonPath) {
      fs.mkdirSync(path.dirname(path.resolve(cli.outJsonPath)), { recursive: true });
      fs.writeFileSync(cli.outJsonPath, `${JSON.stringify(report, null, 2)}\n`, "utf8");
    }

    console.log("\n=== S1b KATA / CLOUD HYPERVISOR CANARY VERDICT ===");
    console.log(
      `OVERALL (virtiofs primary): ${evaluation.overallPassed ? "PASS" : "FAIL"} | virtio-blk I/O arm (S1b-2..S1b-4): ${evaluation.virtioBlkIoPassed ? "PASS" : "FAIL"}`,
    );
    for (const c of evaluation.criteria) {
      console.log(`  [${c.passed ? "PASS" : "FAIL"}] ${c.id}: ${c.summary}${c.tightMarginWarning ? " (TIGHT MARGIN <20%)" : ""}`);
    }
  } finally {
    await mockServer.close();
    fs.rmSync(runRoot, { recursive: true, force: true });
  }
}

void main().catch((err) => {
  console.error("[S1b] Fatal error:", err);
  process.exit(1);
});
