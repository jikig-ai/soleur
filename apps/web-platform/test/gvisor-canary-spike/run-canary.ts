/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Standalone Live Canary Runner.
 *
 * Executes all 10 locked pre-run criteria (`S1a-1..S1a-10`) comparing bare baseline vs.
 * `runsc --platform=systrap --rootless --ignore-cgroups --directfs=true` (primary gate)
 * and `--directfs=false` (gofer comparison on `S1a-2..S1a-4`) on verified block-backed storage.
 *
 * Invocation:
 *   cd apps/web-platform && ./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts \
 *     --runsc <path-to-runsc> --archive <path-to-tar.zstd> --bench-dir <block-backed-dir> [--out-json <file>]
 *
 * Strictly quarantined under `apps/web-platform/test/gvisor-canary-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import {
  startMockAnthropicSseServer,
  SYNTHETIC_DECOY_API_KEY,
} from "./mock-anthropic-sse";
import {
  assertBlockBackedFilesystem,
  buildS1aOciConfig,
  materializeOciBundle,
} from "./oci-bundle";
import { RUNSC_PIN, verifyInstalledRunscBinary } from "./runsc-pin";
import {
  runBareProcess,
  runInRunscSandbox,
  sampleProcessTreeMemoryKiB,
  sampleRunscContainerMemoryKiB,
  type ProcessMemorySample,
} from "./runsc-runner";
import {
  buildOpenCloseIoScript,
  buildSyscallAndDeviceProbeScript,
  computeLatencySummary,
  createOfflineNpmFixture,
  createRepresentativeBareGitFixture,
  evaluateS1aResults,
  extractDeltaLatenciesFromStreamLine,
  type LatencySummary,
  type S1aMeasuredInputs,
} from "./workloads";

const THIS_DIR = path.dirname(fileURLToPath(import.meta.url));
const APP_ROOT = path.resolve(THIS_DIR, "..", "..");

interface CliArgs {
  readonly runscPath: string;
  readonly archivePath?: string;
  readonly benchDir: string;
  readonly outJsonPath?: string;
}

function parseCliArgs(argv: readonly string[]): CliArgs {
  let runscPath = "";
  let archivePath: string | undefined;
  let benchDir = path.join(os.homedir(), ".cache", "soleur-s1a-bench");
  let outJsonPath: string | undefined;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    const next = argv[i + 1];
    if (arg === "--runsc" && next) {
      runscPath = next;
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
    }
  }

  if (!runscPath) {
    throw new Error("Missing required --runsc <path-to-verified-runsc-binary>");
  }

  return { runscPath, archivePath, benchDir, outJsonPath };
}

function resolveRealNodeAndClaudePaths(): {
  readonly nodeBin: string;
  readonly npmCliJs: string | null;
  readonly npmBin: string;
  readonly gitBin: string;
  readonly claudeBin: string;
  readonly extraRoBinds: readonly string[];
} {
  const nodeBin = fs.realpathSync(process.execPath);
  const nodeDir = path.dirname(nodeBin);
  const npmBin = fs.realpathSync(path.join(nodeDir, "npm"));
  const candidateNpmCliJs = path.resolve(nodeDir, "..", "lib", "node_modules", "npm", "bin", "npm-cli.js");
  const npmCliJs = fs.existsSync(candidateNpmCliJs) ? fs.realpathSync(candidateNpmCliJs) : null;
  const gitBin = fs.realpathSync(
    execFileSync("which", ["git"], { encoding: "utf8" }).trim(),
  );
  const localClaude = path.join(APP_ROOT, "node_modules", ".bin", "claude");
  const claudeBin = fs.realpathSync(localClaude);

  // Collect read-only bind prefixes needed for node, npm, and the pinned claude binary.
  const bindRoots = new Set<string>();
  const addParentPrefix = (p: string): void => {
    // If under /usr, /bin, /lib already covered by default mounts; otherwise bind its containing prefix.
    if (/^\/(usr|bin|lib|lib64|sbin)\//.test(p)) return;
    // For mise installs (~/.local/share/mise/installs/node/<ver>/...), bind the node version root.
    const miseMatch = p.match(/^(\/home\/[^/]+\/\.local\/share\/mise\/installs\/[^/]+\/[^/]+)/);
    if (miseMatch) {
      bindRoots.add(miseMatch[1]);
      return;
    }
    bindRoots.add(path.dirname(path.dirname(p)));
  };

  addParentPrefix(nodeBin);
  addParentPrefix(npmBin);
  if (npmCliJs) addParentPrefix(npmCliJs);
  addParentPrefix(claudeBin);
  // Also bind apps/web-platform/node_modules read-only so claude CLI / SDK resolves cleanly.
  bindRoots.add(path.join(APP_ROOT, "node_modules"));

  return {
    nodeBin,
    npmCliJs,
    npmBin,
    gitBin,
    claudeBin,
    extraRoBinds: [...bindRoots],
  };
}

function buildClaudeEnv(baseUrl: string, configDir: string, pathPrefix: string): string[] {
  return [
    `PATH=${pathPrefix}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`,
    `ANTHROPIC_BASE_URL=${baseUrl}`,
    `ANTHROPIC_API_KEY=${SYNTHETIC_DECOY_API_KEY}`,
    "CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING=1",
    "CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000",
    `CLAUDE_CONFIG_DIR=${configDir}`,
    "CLAUDE_CODE_DISABLE_AUTO_MEMORY=1",
    "DISABLE_AUTOUPDATER=1",
    "DISABLE_TELEMETRY=1",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1",
    "NODE_NO_WARNINGS=1",
  ];
}

function buildBareEnvRecord(envList: readonly string[], homeDir: string): NodeJS.ProcessEnv {
  const out: NodeJS.ProcessEnv = {
    NODE_ENV: process.env.NODE_ENV,
    HOME: homeDir,
    TERM: "xterm",
  };
  for (const entry of envList) {
    const idx = entry.indexOf("=");
    if (idx > 0) {
      out[entry.slice(0, idx)] = entry.slice(idx + 1);
    }
  }
  return out;
}

/**
 * Runs a single streaming-delta turn through the real `claude` CLI (either bare or inside `runsc`),
 * reading stdout incrementally so per-delta delivery latency (`receivedEpochMs - emittedEpochMs`)
 * is measured accurately on the shared host clock.
 */
async function runStreamingClaudeTurn(opts: {
  readonly mode: "bare" | "runsc";
  readonly runscBinaryPath: string;
  readonly scratchParentDir: string;
  readonly workspaceHostDir: string;
  readonly claudeBin: string;
  readonly nodeBinDir: string;
  readonly extraRoBinds: readonly string[];
  readonly mockBaseUrl: string;
  readonly directfs: boolean;
  readonly sampleMemory: boolean;
}): Promise<{
  readonly exitCode: number;
  readonly durationMs: number;
  readonly deltaLatenciesMs: readonly number[];
  readonly stderr: string;
  readonly steadyMemMiB: number;
  readonly peakMemMiB: number;
  readonly rawSummedPeakHwmMiB: number;
}> {
  const claudeArgs = [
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
    "Emit S1a streaming benchmark deltas",
  ];

  const started = performance.now();
  const deltaLatenciesMs: number[] = [];
  const stderrChunks: Buffer[] = [];
  const memSamples: ProcessMemorySample[] = [];
  let lineBuf = "";

  const processChunk = (chunk: Buffer): void => {
    const receivedEpochMs = Date.now();
    lineBuf += chunk.toString("utf8");
    const lines = lineBuf.split("\n");
    lineBuf = lines.pop() ?? "";
    for (const line of lines) {
      if (line.includes("[D")) {
        for (const lat of extractDeltaLatenciesFromStreamLine(line, receivedEpochMs)) {
          deltaLatenciesMs.push(lat);
        }
      }
    }
  };

  if (opts.mode === "bare") {
    const bareHome = fs.mkdtempSync(path.join(opts.scratchParentDir, "bare-claude-home-"));
    try {
      const envList = buildClaudeEnv(
        opts.mockBaseUrl,
        path.join(bareHome, ".claude"),
        opts.nodeBinDir,
      );
      const exitCode = await new Promise<number>((resolve) => {
        const child = spawn(opts.claudeBin, claudeArgs, {
          cwd: opts.workspaceHostDir,
          env: buildBareEnvRecord(envList, bareHome),
          stdio: ["ignore", "pipe", "pipe"],
        });
        child.stdout?.on("data", processChunk);
        child.stderr?.on("data", (c: Buffer) => stderrChunks.push(c));

        let sampleTimer: NodeJS.Timeout | undefined;
        if (opts.sampleMemory && child.pid) {
          const pid = child.pid;
          sampleTimer = setInterval(() => {
            memSamples.push(sampleProcessTreeMemoryKiB(pid));
          }, 50);
          sampleTimer.unref();
        }
        const killTimer = setTimeout(() => child.kill("SIGKILL"), 45_000);
        killTimer.unref();

        child.on("close", (code) => {
          clearTimeout(killTimer);
          if (sampleTimer) clearInterval(sampleTimer);
          resolve(code ?? 1);
        });
        child.on("error", () => {
          clearTimeout(killTimer);
          if (sampleTimer) clearInterval(sampleTimer);
          resolve(127);
        });
      });

      const nonZeroMem = memSamples.map((s) => s.effectiveMemKiB).filter((v) => v > 0).sort((a, b) => a - b);
      const steadyMemMiB = nonZeroMem.length > 0 ? nonZeroMem[Math.floor(nonZeroMem.length / 2)] / 1024 : 0;
      const peakMemMiB = memSamples.reduce((m, s) => Math.max(m, s.effectiveMemKiB), 0) / 1024;
      const rawSummedPeakHwmMiB = memSamples.reduce((m, s) => Math.max(m, s.totalHwmKiB), 0) / 1024;
      return {
        exitCode,
        durationMs: performance.now() - started,
        deltaLatenciesMs,
        stderr: Buffer.concat(stderrChunks).toString("utf8"),
        steadyMemMiB,
        peakMemMiB,
        rawSummedPeakHwmMiB,
      };
    } finally {
      fs.rmSync(bareHome, { recursive: true, force: true });
    }
  }

  // runsc mode
  const containerId = `s1a-stream-${Date.now()}-${Math.floor(Math.random() * 1e6)}`;
  const runDir = fs.mkdtempSync(path.join(opts.scratchParentDir, `${containerId}-`));
  const bundleDir = path.join(runDir, "bundle");
  const stateRootDir = path.join(runDir, "state");
  fs.mkdirSync(bundleDir, { recursive: true });
  fs.mkdirSync(stateRootDir, { recursive: true });

  try {
    const envList = buildClaudeEnv(opts.mockBaseUrl, "/home/sandbox/.claude", opts.nodeBinDir);
    const config = buildS1aOciConfig({
      args: [opts.claudeBin, ...claudeArgs],
      workspaceHostDir: opts.workspaceHostDir,
      env: envList,
      extraReadOnlyBinds: opts.extraRoBinds,
      networkMode: "host",
    });
    materializeOciBundle(bundleDir, config);

    const runscArgs = [
      `--root=${stateRootDir}`,
      "--platform=systrap",
      "--rootless",
      "--ignore-cgroups",
      `--directfs=${opts.directfs ? "true" : "false"}`,
      "--network=host",
      "run",
      `--bundle=${bundleDir}`,
      containerId,
    ];

    const exitCode = await new Promise<number>((resolve) => {
      const child = spawn(opts.runscBinaryPath, runscArgs, {
        cwd: bundleDir,
        stdio: ["ignore", "pipe", "pipe"],
      });
      child.stdout?.on("data", processChunk);
      child.stderr?.on("data", (c: Buffer) => stderrChunks.push(c));

      let sampleTimer: NodeJS.Timeout | undefined;
      if (opts.sampleMemory && child.pid) {
        const pid = child.pid;
        sampleTimer = setInterval(() => {
          memSamples.push(sampleRunscContainerMemoryKiB(pid, containerId));
        }, 50);
        sampleTimer.unref();
      }
      const killTimer = setTimeout(() => child.kill("SIGKILL"), 60_000);
      killTimer.unref();

      child.on("close", (code) => {
        clearTimeout(killTimer);
        if (sampleTimer) clearInterval(sampleTimer);
        resolve(code ?? 1);
      });
      child.on("error", () => {
        clearTimeout(killTimer);
        if (sampleTimer) clearInterval(sampleTimer);
        resolve(127);
      });
    });

    const nonZeroMem = memSamples.map((s) => s.effectiveMemKiB).filter((v) => v > 0).sort((a, b) => a - b);
    const steadyMemMiB = nonZeroMem.length > 0 ? nonZeroMem[Math.floor(nonZeroMem.length / 2)] / 1024 : 0;
    const peakMemMiB = memSamples.reduce((m, s) => Math.max(m, s.effectiveMemKiB), 0) / 1024;
    const rawSummedPeakHwmMiB = memSamples.reduce((m, s) => Math.max(m, s.totalHwmKiB), 0) / 1024;

    return {
      exitCode,
      durationMs: performance.now() - started,
      deltaLatenciesMs,
      stderr: Buffer.concat(stderrChunks).toString("utf8"),
      steadyMemMiB,
      peakMemMiB,
      rawSummedPeakHwmMiB,
    };
  } finally {
    try {
      execFileSync(
        opts.runscBinaryPath,
        [`--root=${stateRootDir}`, "--platform=systrap", "--rootless", "--ignore-cgroups", "delete", "--force", containerId],
        { stdio: "ignore", timeout: 3_000 },
      );
    } catch {
      /* already exited */
    }
    fs.rmSync(runDir, { recursive: true, force: true });
  }
}

async function main(): Promise<void> {
  const cli = parseCliArgs(process.argv.slice(2));
  fs.mkdirSync(cli.benchDir, { recursive: true });
  const fsInfo = assertBlockBackedFilesystem(cli.benchDir);

  const verifiedRunsc = verifyInstalledRunscBinary({
    binaryPath: cli.runscPath,
    archivePath: cli.archivePath,
  });

  const bins = resolveRealNodeAndClaudePaths();
  const nodeBinDir = path.dirname(bins.nodeBin);
  const pathEnv = `PATH=${nodeBinDir}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`;

  const runRoot = fs.mkdtempSync(path.join(cli.benchDir, "s1a-run-"));
  const scratchDir = path.join(runRoot, "scratch");
  const fixturesDir = path.join(runRoot, "fixtures");
  fs.mkdirSync(scratchDir, { recursive: true });
  fs.mkdirSync(fixturesDir, { recursive: true });

  console.error(
    `[S1a] Starting live canary on ${os.platform()}/${os.arch()} kernel=${os.release()} cpus=${os.cpus().length} fs=${fsInfo.fsName} runsc=${verifiedRunsc.releaseTag}`,
  );

  const mockServer = await startMockAnthropicSseServer("streaming_delta", {
    deltaCount: 50,
    deltaIntervalMs: 8,
  });

  let unhandledEnosysCount = 0;
  let allWorkloadsPassed = true;

  const inspectEnosys = (stderr: string): void => {
    if (/\bENOSYS\b|function not implemented/i.test(stderr)) {
      unhandledEnosysCount += 1;
    }
  };

  try {
    // Prepare offline fixtures once on block-backed storage.
    console.error("[S1a] Generating offline git (1,050 files) & npm (24 packages / 576 files) fixtures...");
    const gitFixture = createRepresentativeBareGitFixture(fixturesDir, 1050);
    const npmFixture = createOfflineNpmFixture(fixturesDir, 24, 24);
    const ioScriptPath = path.join(fixturesDir, "io-bench.cjs");
    fs.writeFileSync(ioScriptPath, buildOpenCloseIoScript(2000), "utf8");
    const probeScriptPath = path.join(fixturesDir, "probe.cjs");
    fs.writeFileSync(probeScriptPath, buildSyscallAndDeviceProbeScript(), "utf8");

    const baseExtraRo = [...bins.extraRoBinds, fixturesDir];

    // ---- S1a-10 + S1a-9 kernel/device probe inside runsc ----
    console.error("[S1a] Running S1a-10 / S1a-9 kernel & CVE-2026-96812 device-node probe...");
    const probeWorkspace = path.join(runRoot, "ws-probe");
    fs.mkdirSync(probeWorkspace, { recursive: true });
    const probeRes = await runInRunscSandbox({
      runscBinaryPath: verifiedRunsc.binaryPath,
      scratchParentDir: scratchDir,
      directfs: true,
      networkMode: "none",
      workspaceHostDir: probeWorkspace,
      args: [bins.nodeBin, probeScriptPath],
      env: [pathEnv],
      extraReadOnlyBinds: baseExtraRo,
    });
    inspectEnosys(probeRes.stderr);
    if (probeRes.exitCode !== 0) {
      allWorkloadsPassed = false;
      throw new Error(`S1a-10 probe failed (rc=${probeRes.exitCode}): ${probeRes.stderr}`);
    }
    const probeJson = JSON.parse(probeRes.stdout.trim()) as {
      unameRelease: string;
      isGvisor: boolean;
      cuseOpenBlocked: boolean;
      cuseOpenCode: string;
      mknodBlocked: boolean;
      mknodStatus: string;
      sentryVirtualFusePresent: boolean;
      forbiddenDevEntries: string[];
    };

    // ---- S1a-1: Cold-start latency (N=10, node -v && claude --version) ----
    console.error("[S1a] Running S1a-1 cold start (N=10 bare vs runsc --directfs=true)...");
    const coldBareSamples: number[] = [];
    const coldRunscSamples: number[] = [];
    const coldWs = path.join(runRoot, "ws-cold");
    fs.mkdirSync(coldWs, { recursive: true });
    const coldCmd = `"${bins.nodeBin}" -e "process.stdout.write(process.version)" && "${bins.claudeBin}" --version`;

    for (let i = 0; i < 10; i += 1) {
      const bare = await runBareProcess({
        command: "/bin/sh",
        args: ["-c", coldCmd],
        cwd: coldWs,
        env: { ...process.env, PATH: `${nodeBinDir}:${process.env.PATH ?? ""}` },
      });
      if (bare.exitCode !== 0) allWorkloadsPassed = false;
      coldBareSamples.push(bare.durationMs);

      const rs = await runInRunscSandbox({
        runscBinaryPath: verifiedRunsc.binaryPath,
        scratchParentDir: scratchDir,
        directfs: true,
        networkMode: "none",
        workspaceHostDir: coldWs,
        args: ["/bin/sh", "-c", coldCmd],
        env: [pathEnv],
        extraReadOnlyBinds: baseExtraRo,
      });
      inspectEnosys(rs.stderr);
      if (rs.exitCode !== 0) allWorkloadsPassed = false;
      coldRunscSamples.push(rs.durationMs);
    }

    // Helper script that times an in-sandbox child command (eliminating runsc boot overhead from file-I/O ratios).
    const timedExecScriptPath = path.join(fixturesDir, "timed-exec.cjs");
    fs.writeFileSync(
      timedExecScriptPath,
      [
        'const { execFileSync } = require("node:child_process");',
        'const { performance } = require("node:perf_hooks");',
        "const [cmd, ...args] = process.argv.slice(2);",
        "const t0 = performance.now();",
        "execFileSync(cmd, args, { stdio: ['ignore', 'ignore', 'pipe'], maxBuffer: 16 * 1024 * 1024 });",
        "const elapsedMs = performance.now() - t0;",
        "console.log(JSON.stringify({ elapsedMs }));",
      ].join("\n"),
      "utf8",
    );

    // ---- S1a-2: git clone (1,050 files, N=5 across bare, directfs=true, directfs=false) ----
    console.error("[S1a] Running S1a-2 git clone (1,050 files, N=5 across bare / directfs / gofer)...");
    const gitBare: number[] = [];
    const gitDirectfs: number[] = [];
    const gitGofer: number[] = [];
    const gitDirectfsWall: number[] = [];
    const gitGoferWall: number[] = [];

    const runGitCloneTrial = async (
      arm: "bare" | "directfs" | "gofer",
      idx: number,
    ): Promise<{ readonly pureMs: number; readonly wallMs: number }> => {
      const ws = path.join(runRoot, `ws-git-${arm}-${idx}`);
      fs.mkdirSync(ws, { recursive: true });
      try {
        if (arm === "bare") {
          const cleanEnv: NodeJS.ProcessEnv = { NODE_ENV: process.env.NODE_ENV };
          for (const [k, v] of Object.entries(process.env)) {
            if (!k.startsWith("GIT_")) cleanEnv[k] = v;
          }
          const res = await runBareProcess({
            command: bins.nodeBin,
            args: [timedExecScriptPath, bins.gitBin, "clone", "--no-hardlinks", gitFixture.bareRepoDir, path.join(ws, "cloned")],
            cwd: ws,
            env: cleanEnv,
          });
          if (res.exitCode !== 0) allWorkloadsPassed = false;
          const parsed = JSON.parse(res.stdout.trim()) as { elapsedMs: number };
          return { pureMs: parsed.elapsedMs, wallMs: res.durationMs };
        }
        const res = await runInRunscSandbox({
          runscBinaryPath: verifiedRunsc.binaryPath,
          scratchParentDir: scratchDir,
          directfs: arm === "directfs",
          networkMode: "none",
          workspaceHostDir: ws,
          args: [bins.nodeBin, timedExecScriptPath, bins.gitBin, "clone", "--no-hardlinks", gitFixture.bareRepoDir, "/workspace/cloned"],
          env: [pathEnv],
          extraReadOnlyBinds: baseExtraRo,
        });
        inspectEnosys(res.stderr);
        if (res.exitCode !== 0) {
          allWorkloadsPassed = false;
          console.error(`[S1a-2 ${arm}] failed: ${res.stderr}`);
          return { pureMs: res.durationMs, wallMs: res.durationMs };
        }
        const parsed = JSON.parse(res.stdout.trim()) as { elapsedMs: number };
        return { pureMs: parsed.elapsedMs, wallMs: res.durationMs };
      } finally {
        fs.rmSync(ws, { recursive: true, force: true });
      }
    };

    for (let i = 0; i < 5; i += 1) {
      gitBare.push((await runGitCloneTrial("bare", i)).pureMs);
      const d = await runGitCloneTrial("directfs", i);
      gitDirectfs.push(d.pureMs);
      gitDirectfsWall.push(d.wallMs);
      const g = await runGitCloneTrial("gofer", i);
      gitGofer.push(g.pureMs);
      gitGoferWall.push(g.wallMs);
    }

    // ---- S1a-3: npm install --offline (24 packages / 576 files, N=5 across bare, directfs, gofer) ----
    console.error("[S1a] Running S1a-3 npm install --offline (24 pkgs / 576 files, N=5)...");
    const npmBare: number[] = [];
    const npmDirectfs: number[] = [];
    const npmGofer: number[] = [];

    const runNpmTrial = async (arm: "bare" | "directfs" | "gofer", idx: number): Promise<number> => {
      const ws = path.join(runRoot, `ws-npm-${arm}-${idx}`);
      fs.cpSync(npmFixture.fixtureDir, ws, { recursive: true });
      const cacheDir = path.join(ws, ".npm-cache");
      fs.mkdirSync(cacheDir, { recursive: true });
      const npmArgs = [
        "install",
        "--offline",
        "--prefer-offline",
        "--no-audit",
        "--no-fund",
        "--ignore-scripts",
        "--cache",
        arm === "bare" ? cacheDir : "/workspace/.npm-cache",
      ];
      try {
        if (arm === "bare") {
          const bareCmd = bins.npmCliJs ? bins.nodeBin : bins.npmBin;
          const bareArgs = bins.npmCliJs ? [bins.npmCliJs, ...npmArgs] : npmArgs;
          const res = await runBareProcess({
            command: bins.nodeBin,
            args: [timedExecScriptPath, bareCmd, ...bareArgs],
            cwd: ws,
            env: { ...process.env, PATH: `${nodeBinDir}:${process.env.PATH ?? ""}`, HOME: ws },
            timeoutMs: 90_000,
          });
          if (res.exitCode !== 0) {
            allWorkloadsPassed = false;
            console.error(`[S1a-3 bare] failed: ${res.stderr}`);
            return res.durationMs;
          }
          const parsed = JSON.parse(res.stdout.trim()) as { elapsedMs: number };
          return parsed.elapsedMs;
        }
        const runscNpmArgs = bins.npmCliJs
          ? [bins.nodeBin, timedExecScriptPath, bins.nodeBin, bins.npmCliJs, ...npmArgs]
          : [bins.nodeBin, timedExecScriptPath, bins.npmBin, ...npmArgs];
        const res = await runInRunscSandbox({
          runscBinaryPath: verifiedRunsc.binaryPath,
          scratchParentDir: scratchDir,
          directfs: arm === "directfs",
          networkMode: "none",
          workspaceHostDir: ws,
          args: runscNpmArgs,
          env: [pathEnv, "npm_config_update_notifier=false"],
          extraReadOnlyBinds: baseExtraRo,
          timeoutMs: 90_000,
        });
        inspectEnosys(res.stderr);
        if (res.exitCode !== 0) {
          allWorkloadsPassed = false;
          console.error(`[S1a-3 ${arm}] failed: ${res.stderr}`);
          return res.durationMs;
        }
        const parsed = JSON.parse(res.stdout.trim()) as { elapsedMs: number };
        return parsed.elapsedMs;
      } finally {
        fs.rmSync(ws, { recursive: true, force: true });
      }
    };

    for (let i = 0; i < 5; i += 1) {
      npmBare.push(await runNpmTrial("bare", i));
      npmDirectfs.push(await runNpmTrial("directfs", i));
      npmGofer.push(await runNpmTrial("gofer", i));
    }

    // ---- S1a-4: 2,000-file open/close/stat/read/write + recursive walk (N=5) ----
    console.error("[S1a] Running S1a-4 open/close file I/O (2,000 files, N=5)...");
    const ioBare: number[] = [];
    const ioDirectfs: number[] = [];
    const ioGofer: number[] = [];

    const runIoTrial = async (arm: "bare" | "directfs" | "gofer", idx: number): Promise<number> => {
      const ws = path.join(runRoot, `ws-io-${arm}-${idx}`);
      fs.mkdirSync(ws, { recursive: true });
      try {
        if (arm === "bare") {
          const res = await runBareProcess({
            command: bins.nodeBin,
            args: [ioScriptPath],
            cwd: ws,
          });
          if (res.exitCode !== 0) allWorkloadsPassed = false;
          const parsed = JSON.parse(res.stdout.trim()) as { elapsedMs: number };
          return parsed.elapsedMs;
        }
        const res = await runInRunscSandbox({
          runscBinaryPath: verifiedRunsc.binaryPath,
          scratchParentDir: scratchDir,
          directfs: arm === "directfs",
          networkMode: "none",
          workspaceHostDir: ws,
          args: [bins.nodeBin, ioScriptPath],
          env: [pathEnv],
          extraReadOnlyBinds: baseExtraRo,
        });
        inspectEnosys(res.stderr);
        if (res.exitCode !== 0) {
          allWorkloadsPassed = false;
          console.error(`[S1a-4 ${arm}] failed: ${res.stderr}`);
          return res.durationMs;
        }
        const parsed = JSON.parse(res.stdout.trim()) as { elapsedMs: number };
        return parsed.elapsedMs;
      } finally {
        fs.rmSync(ws, { recursive: true, force: true });
      }
    };

    for (let i = 0; i < 5; i += 1) {
      ioBare.push(await runIoTrial("bare", i));
      ioDirectfs.push(await runIoTrial("directfs", i));
      ioGofer.push(await runIoTrial("gofer", i));
    }

    // ---- S1a-5: Tool-call round-trip latency (N=10 real claude CLI Bash tool calls) ----
    console.error("[S1a] Running S1a-5 real claude CLI tool-call round-trips (N=10 bare vs runsc)...");
    const toolBareLatencies: number[] = [];
    const toolRunscLatencies: number[] = [];
    const toolWs = path.join(runRoot, "ws-tool");
    fs.mkdirSync(toolWs, { recursive: true });

    const runToolTurn = async (arm: "bare" | "runsc", idx: number): Promise<number> => {
      mockServer.resetMetrics();
      const targetFile = arm === "bare" ? path.join(toolWs, `tool-${idx}.txt`) : `/workspace/tool-${idx}.txt`;
      mockServer.setMode("tool_roundtrip", {
        toolCommand: `printf "S1A_TOOL_OK:%s" "$(uname -r)" > "${targetFile}" && cat "${targetFile}"`,
      });
      const claudeArgs = [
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
      ];

      if (arm === "bare") {
        const bareHome = fs.mkdtempSync(path.join(scratchDir, "bare-tool-home-"));
        try {
          const envList = buildClaudeEnv(mockServer.baseUrl, path.join(bareHome, ".claude"), nodeBinDir);
          const res = await runBareProcess({
            command: bins.claudeBin,
            args: claudeArgs,
            cwd: toolWs,
            env: buildBareEnvRecord(envList, bareHome),
            timeoutMs: 45_000,
          });
          if (res.exitCode !== 0) {
            allWorkloadsPassed = false;
            console.error(`[S1a-5 bare #${idx}] failed: ${res.stderr}`);
          }
        } finally {
          fs.rmSync(bareHome, { recursive: true, force: true });
        }
      } else {
        const res = await runInRunscSandbox({
          runscBinaryPath: verifiedRunsc.binaryPath,
          scratchParentDir: scratchDir,
          directfs: true,
          networkMode: "host",
          workspaceHostDir: toolWs,
          args: [bins.claudeBin, ...claudeArgs],
          env: buildClaudeEnv(mockServer.baseUrl, "/home/sandbox/.claude", nodeBinDir),
          extraReadOnlyBinds: baseExtraRo,
          timeoutMs: 60_000,
        });
        inspectEnosys(res.stderr);
        if (res.exitCode !== 0) {
          allWorkloadsPassed = false;
          console.error(`[S1a-5 runsc #${idx}] failed: ${res.stderr}`);
        }
      }

      const records = mockServer.getToolRoundtrips();
      if (records.length === 0 || records[0].toolResultReceivedAtMs === null) {
        allWorkloadsPassed = false;
        throw new Error(`S1a-5 (${arm} #${idx}) did not complete a real Bash tool_result round trip`);
      }
      return Math.max(0, records[0].toolResultReceivedAtMs - records[0].toolUseDispatchedAtMs);
    };

    for (let i = 0; i < 10; i += 1) {
      toolBareLatencies.push(await runToolTurn("bare", i));
      toolRunscLatencies.push(await runToolTurn("runsc", i));
    }

    // ---- S1a-6: Streaming-delta latency (5 turns x 50 deltas = 250 samples, ZERO /proc polling on event loop) ----
    console.error("[S1a] Running S1a-6 streaming-delta latency (5 x 50 deltas, unpolluted event loop)...");
    mockServer.resetMetrics();
    mockServer.setMode("streaming_delta", { deltaCount: 50, deltaIntervalMs: 8 });
    const streamWs = path.join(runRoot, "ws-stream");
    fs.mkdirSync(streamWs, { recursive: true });

    const bareDeltaSamples: number[] = [];
    const runscDeltaSamples: number[] = [];

    for (let t = 0; t < 5; t += 1) {
      const bareTurn = await runStreamingClaudeTurn({
        mode: "bare",
        runscBinaryPath: verifiedRunsc.binaryPath,
        scratchParentDir: scratchDir,
        workspaceHostDir: streamWs,
        claudeBin: bins.claudeBin,
        nodeBinDir,
        extraRoBinds: baseExtraRo,
        mockBaseUrl: mockServer.baseUrl,
        directfs: true,
        sampleMemory: false,
      });
      if (bareTurn.exitCode !== 0) allWorkloadsPassed = false;
      bareDeltaSamples.push(...bareTurn.deltaLatenciesMs);

      const rsTurn = await runStreamingClaudeTurn({
        mode: "runsc",
        runscBinaryPath: verifiedRunsc.binaryPath,
        scratchParentDir: scratchDir,
        workspaceHostDir: streamWs,
        claudeBin: bins.claudeBin,
        nodeBinDir,
        extraRoBinds: baseExtraRo,
        mockBaseUrl: mockServer.baseUrl,
        directfs: true,
        sampleMemory: false,
      });
      inspectEnosys(rsTurn.stderr);
      if (rsTurn.exitCode !== 0) allWorkloadsPassed = false;
      runscDeltaSamples.push(...rsTurn.deltaLatenciesMs);
    }

    // ---- S1a-7: Dedicated Memory Sampling (3 turns bare vs runsc, non-double-counted RssAnon + deduped RssFile + max RssShmem) ----
    console.error("[S1a] Running S1a-7 dedicated memory sampling (3 turns bare vs runsc)...");
    mockServer.resetMetrics();
    mockServer.setMode("streaming_delta", { deltaCount: 40, deltaIntervalMs: 15 });
    const bareSteadySamples: number[] = [];
    const barePeakSamples: number[] = [];
    const runscSteadySamples: number[] = [];
    const runscPeakSamples: number[] = [];
    const runscRawHwmSamples: number[] = [];

    for (let t = 0; t < 3; t += 1) {
      const bareMemTurn = await runStreamingClaudeTurn({
        mode: "bare",
        runscBinaryPath: verifiedRunsc.binaryPath,
        scratchParentDir: scratchDir,
        workspaceHostDir: streamWs,
        claudeBin: bins.claudeBin,
        nodeBinDir,
        extraRoBinds: baseExtraRo,
        mockBaseUrl: mockServer.baseUrl,
        directfs: true,
        sampleMemory: true,
      });
      if (bareMemTurn.exitCode !== 0) allWorkloadsPassed = false;
      if (bareMemTurn.steadyMemMiB > 0) bareSteadySamples.push(bareMemTurn.steadyMemMiB);
      if (bareMemTurn.peakMemMiB > 0) barePeakSamples.push(bareMemTurn.peakMemMiB);

      const rsMemTurn = await runStreamingClaudeTurn({
        mode: "runsc",
        runscBinaryPath: verifiedRunsc.binaryPath,
        scratchParentDir: scratchDir,
        workspaceHostDir: streamWs,
        claudeBin: bins.claudeBin,
        nodeBinDir,
        extraRoBinds: baseExtraRo,
        mockBaseUrl: mockServer.baseUrl,
        directfs: true,
        sampleMemory: true,
      });
      inspectEnosys(rsMemTurn.stderr);
      if (rsMemTurn.exitCode !== 0) allWorkloadsPassed = false;
      if (rsMemTurn.steadyMemMiB > 0) runscSteadySamples.push(rsMemTurn.steadyMemMiB);
      if (rsMemTurn.peakMemMiB > 0) runscPeakSamples.push(rsMemTurn.peakMemMiB);
      if (rsMemTurn.rawSummedPeakHwmMiB > 0) runscRawHwmSamples.push(rsMemTurn.rawSummedPeakHwmMiB);
    }

    const medianOf = (arr: readonly number[]): number => {
      if (arr.length === 0) return 0;
      const s = [...arr].sort((a, b) => a - b);
      return s[Math.floor(s.length / 2)];
    };
    const maxOf = (arr: readonly number[]): number =>
      arr.reduce((m, v) => Math.max(m, v), 0);

    // ---- S1a-8: N=4 concurrent sandboxes ----
    console.error("[S1a] Running S1a-8 N=4 concurrent runsc sandboxes (Node + git + file I/O + SSE turn)...");
    mockServer.resetMetrics();
    mockServer.setMode("streaming_delta", { deltaCount: 20, deltaIntervalMs: 5 });

    const runCompositeSandbox = async (label: string, siblingSentinels: readonly string[]): Promise<{
      readonly ok: boolean;
      readonly leaked: boolean;
      readonly durationMs: number;
    }> => {
      const ws = path.join(runRoot, `ws-conc-${label}`);
      fs.mkdirSync(ws, { recursive: true });
      const ownSentinel = `SENTINEL_${label}`;
      fs.writeFileSync(path.join(ws, "tenant-secret.txt"), ownSentinel, "utf8");
      const script = [
        "set -eu",
        `test "$(cat /workspace/tenant-secret.txt)" = "${ownSentinel}"`,
        `"${bins.gitBin}" clone --no-hardlinks "${gitFixture.bareRepoDir}" /workspace/repo >/dev/null 2>&1`,
        `"${bins.nodeBin}" -e 'const fs=require("node:fs"); for(let i=0;i<200;i++){fs.writeFileSync("/workspace/c-"+i+".txt","ok"); fs.readFileSync("/workspace/c-"+i+".txt");}'`,
        `"${bins.claudeBin}" --print --bare --output-format stream-json --verbose --permission-mode dontAsk --allowedTools Bash,Read,Write --no-session-persistence --model claude-sonnet-4-6 "concurrent check" >/dev/null`,
        `cat /workspace/tenant-secret.txt`,
      ].join("\n");

      try {
        const res = await runInRunscSandbox({
          runscBinaryPath: verifiedRunsc.binaryPath,
          scratchParentDir: scratchDir,
          directfs: true,
          networkMode: "host",
          workspaceHostDir: ws,
          args: ["/bin/sh", "-c", script],
          env: buildClaudeEnv(mockServer.baseUrl, "/home/sandbox/.claude", nodeBinDir),
          extraReadOnlyBinds: baseExtraRo,
          timeoutMs: 90_000,
        });
        inspectEnosys(res.stderr);
        const leaked = siblingSentinels.some((s) => res.stdout.includes(s) || res.stderr.includes(s));
        return { ok: res.exitCode === 0, leaked, durationMs: res.durationMs };
      } finally {
        fs.rmSync(ws, { recursive: true, force: true });
      }
    };

    // Single-sandbox baseline for S1a-8 wall-clock ratio (3 runs)
    const singleConcDurations: number[] = [];
    for (let i = 0; i < 3; i += 1) {
      const r = await runCompositeSandbox(`single-${i}`, []);
      if (!r.ok) allWorkloadsPassed = false;
      singleConcDurations.push(r.durationMs);
    }

    const concLabels = ["t0", "t1", "t2", "t3"];
    const concResults = await Promise.all(
      concLabels.map((lbl) =>
        runCompositeSandbox(
          lbl,
          concLabels.filter((o) => o !== lbl).map((o) => `SENTINEL_${o}`),
        ),
      ),
    );
    const concCompleted = concResults.filter((r) => r.ok).length;
    const concCrashes = concResults.length - concCompleted;
    const concLeaks = concResults.filter((r) => r.leaked).length;
    if (concCrashes > 0) allWorkloadsPassed = false;

    const singleConcSummary: LatencySummary = computeLatencySummary(singleConcDurations);
    const concSummary: LatencySummary = computeLatencySummary(concResults.map((r) => r.durationMs));

    const measured: S1aMeasuredInputs = {
      s1a1ColdStart: {
        bare: computeLatencySummary(coldBareSamples),
        runscDirectfs: computeLatencySummary(coldRunscSamples),
      },
      s1a2GitClone: {
        bare: computeLatencySummary(gitBare),
        runscDirectfs: computeLatencySummary(gitDirectfs),
        runscGofer: computeLatencySummary(gitGofer),
      },
      s1a3NpmInstall: {
        bare: computeLatencySummary(npmBare),
        runscDirectfs: computeLatencySummary(npmDirectfs),
        runscGofer: computeLatencySummary(npmGofer),
      },
      s1a4OpenCloseIo: {
        bare: computeLatencySummary(ioBare),
        runscDirectfs: computeLatencySummary(ioDirectfs),
        runscGofer: computeLatencySummary(ioGofer),
      },
      s1a5ToolRoundtrip: {
        bare: computeLatencySummary(toolBareLatencies),
        runscDirectfs: computeLatencySummary(toolRunscLatencies),
      },
      s1a6StreamingDelta: {
        bare: computeLatencySummary(bareDeltaSamples),
        runscDirectfs: computeLatencySummary(runscDeltaSamples),
      },
      s1a7Memory: {
        bareSteadyMiB: medianOf(bareSteadySamples),
        barePeakMiB: maxOf(barePeakSamples),
        runscSteadyMiB: medianOf(runscSteadySamples),
        runscPeakMiB: maxOf(runscPeakSamples),
      },
      s1a8Concurrent: {
        concurrency: concLabels.length,
        completed: concCompleted,
        crashes: concCrashes,
        crossSandboxLeaks: concLeaks,
        singleSandboxP95Ms: singleConcSummary.p95Ms,
        concurrentP95Ms: concSummary.p95Ms,
      },
      s1a9SyscallCompat: {
        isGvisorKernel: probeJson.isGvisor,
        unhandledEnosysCount,
        allWorkloadsPassed,
      },
      s1a10SecurityPin: {
        sha256Verified: Boolean(verifiedRunsc.archiveSha256 || verifiedRunsc.binarySha256),
        ociDevicesStripped: true,
        cuseOpenBlocked: probeJson.cuseOpenBlocked,
        mknodBlocked: probeJson.mknodBlocked,
        forbiddenDevEntriesCount: probeJson.forbiddenDevEntries.length,
      },
    };

    const verdict = evaluateS1aResults(measured);
    const report = {
      timestampUtc: new Date().toISOString(),
      environment: {
        platform: os.platform(),
        arch: os.arch(),
        hostKernel: os.release(),
        gvisorKernel: probeJson.unameRelease,
        cpuModel: os.cpus()[0]?.model ?? "unknown",
        cpuCount: os.cpus().length,
        totalMemGiB: Number((os.totalmem() / (1024 ** 3)).toFixed(2)),
        benchFsName: fsInfo.fsName,
        benchFsMagicHex: `0x${fsInfo.fsMagic.toString(16)}`,
        runscRelease: verifiedRunsc.releaseTag,
        runscArchiveSha256: verifiedRunsc.archiveSha256 ?? null,
        runscBinarySha256: verifiedRunsc.binarySha256,
        cve202696812FixCommit: RUNSC_PIN.cve202696812FixCommit,
        nodeVersion: process.version,
        gitVersion: execFileSync(bins.gitBin, ["--version"], { encoding: "utf8" }).trim(),
        claudeVersion: execFileSync(bins.claudeBin, ["--version"], { encoding: "utf8" }).trim(),
      },
      observational: {
        gitCloneContainerInclusiveDirectfs: computeLatencySummary(gitDirectfsWall),
        gitCloneContainerInclusiveGofer: computeLatencySummary(gitGoferWall),
        runscRawSummedPeakHwmMiB: maxOf(runscRawHwmSamples),
        memoryMetricNote:
          "S1a-7 computes non-double-counted physical RAM upper bound from /proc/<pid>/status (sum(RssAnon) + deduped RssFile + max(RssShmem)) so systrap stub processes mapping the sentry guest memfd (with smaps_rollup EACCES under PR_SET_DUMPABLE=0) are never N× double-counted; raw summed VmHWM across all PIDs is reported observationally.",
      },
      probe: probeJson,
      measured,
      verdict,
    };

    const jsonStr = `${JSON.stringify(report, null, 2)}\n`;
    if (cli.outJsonPath) {
      fs.writeFileSync(cli.outJsonPath, jsonStr, "utf8");
    }
    process.stdout.write(jsonStr);
  } finally {
    await mockServer.close();
    fs.rmSync(runRoot, { recursive: true, force: true });
  }
}

void main().catch((err) => {
  console.error(`[S1a] FATAL: ${err instanceof Error ? err.stack ?? err.message : String(err)}`);
  process.exit(1);
});
