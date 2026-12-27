/**
 * Stage 0 Gate S0-OC (Ref #9773, Ref #9842, ADR-355) — Standalone Live `$0.00`
 * OpenCode v2.5.1 Exact-Image-in-`runsc` Verification Gate Driver.
 *
 * Invocation:
 *   cd apps/web-platform && ./node_modules/.bin/tsx test/gvisor-canary-spike/run-opencode-gate.ts \
 *     --runsc <path-to-runsc> --bench-dir <block-backed-dir> [--archive <tar.zstd>] [--out-json <file>]
 *
 * Strictly quarantined under `apps/web-platform/test/gvisor-canary-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { startMockOpenAiSseServer } from "./mock-openai-sse";
import { assertBlockBackedFilesystem, buildS1aOciConfig } from "./oci-bundle";
import {
  buildBrokerPluginInSandboxProbeScript,
  buildSyntheticOpencodeConfigJson,
  evaluateOpencodeRunscGate,
  extractExactImageOpencodeArtifacts,
  OPENCODE_EXACT_IMAGE_PIN,
  parseOpencodeNdjsonStream,
  type OpencodeGateMeasuredInputs,
} from "./opencode-runsc-gate";
import { RUNSC_PIN, verifyInstalledRunscBinary } from "./runsc-pin";
import { runBareProcess, runInRunscSandbox } from "./runsc-runner";
import {
  buildSyscallAndDeviceProbeScript,
  computeLatencySummary,
  evaluateS1aAmendedResults,
  evaluateS1aResults,
  type S1aMeasuredInputs,
} from "./workloads";

interface CliArgs {
  readonly runscPath: string;
  readonly archivePath?: string;
  readonly benchDir: string;
  readonly imageRef: string;
  readonly outJsonPath?: string;
}

function parseCliArgs(argv: readonly string[]): CliArgs {
  let runscPath = "";
  let archivePath: string | undefined;
  let benchDir = path.join(os.homedir(), ".cache", "soleur-s0-oc-bench");
  let imageRef: string = OPENCODE_EXACT_IMAGE_PIN.imageRef;
  let outJsonPath: string | undefined;

  const requireValue = (flag: string, next: string | undefined): string => {
    if (!next || next.startsWith("--")) {
      throw new Error(`Missing value for ${flag}`);
    }
    return next;
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    const next = argv[i + 1];
    if (arg === "--runsc") {
      runscPath = requireValue(arg, next);
      i += 1;
    } else if (arg === "--archive") {
      archivePath = requireValue(arg, next);
      i += 1;
    } else if (arg === "--bench-dir") {
      benchDir = requireValue(arg, next);
      i += 1;
    } else if (arg === "--image") {
      imageRef = requireValue(arg, next);
      i += 1;
    } else if (arg === "--out-json") {
      outJsonPath = requireValue(arg, next);
      i += 1;
    } else {
      throw new Error(`Unknown CLI argument: ${arg}`);
    }
  }

  if (!runscPath) {
    throw new Error("Missing required --runsc <path-to-verified-runsc-binary>");
  }

  return { runscPath, archivePath, benchDir, imageRef, outJsonPath };
}

function resolveNodeHostBindings(): {
  readonly nodeBin: string;
  readonly nodeBinDir: string;
  readonly extraRoBinds: readonly string[];
} {
  const nodeBin = fs.realpathSync(process.execPath);
  const nodeBinDir = path.dirname(nodeBin);
  const binds = new Set<string>();
  if (!/^\/(usr|bin|lib|lib64|sbin)\//.test(nodeBin)) {
    const miseMatch = nodeBin.match(/^(\/home\/[^/]+\/\.local\/share\/mise\/installs\/[^/]+\/[^/]+)/);
    if (miseMatch) {
      binds.add(miseMatch[1]);
    } else {
      binds.add(path.dirname(path.dirname(nodeBin)));
    }
  }
  return { nodeBin, nodeBinDir, extraRoBinds: [...binds] };
}

function countEnosys(text: string): number {
  const matches = text.match(/ENOSYS|Function not implemented/gi);
  return matches ? matches.length : 0;
}

function hasSigabrt(exitCode: number, signal: NodeJS.Signals | null, stderr: string): boolean {
  return (
    exitCode === 134 ||
    signal === "SIGABRT" ||
    /SIGABRT|Bun has crashed|panic\(/i.test(stderr)
  );
}

function buildOpencodeEnv(opts: {
  readonly homeDir: string;
  readonly xdgConfigHome: string;
  readonly xdgDataHome: string;
  readonly xdgCacheHome: string;
  readonly xdgStateHome: string;
  readonly pathPrefix: string;
}): string[] {
  return [
    `PATH=${opts.pathPrefix}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`,
    `HOME=${opts.homeDir}`,
    `XDG_CONFIG_HOME=${opts.xdgConfigHome}`,
    `XDG_DATA_HOME=${opts.xdgDataHome}`,
    `XDG_CACHE_HOME=${opts.xdgCacheHome}`,
    `XDG_STATE_HOME=${opts.xdgStateHome}`,
    "OPENCODE_DISABLE_MODELS_FETCH=1",
    "OPENCODE_DISABLE_AUTOUPDATE=1",
    "NODE_NO_WARNINGS=1",
  ];
}

function toProcessEnv(envList: readonly string[]): NodeJS.ProcessEnv {
  const out: NodeJS.ProcessEnv = { NODE_ENV: process.env.NODE_ENV, TERM: "xterm" };
  for (const entry of envList) {
    const idx = entry.indexOf("=");
    if (idx > 0) {
      out[entry.slice(0, idx)] = entry.slice(idx + 1);
    }
  }
  return out;
}

function verifyHistoricalAndAmendedS1a(): {
  readonly historicalS1aFailPreserved: boolean;
  readonly amendedS1aPassesAllTen: boolean;
  readonly directfsFalseIneligible: boolean;
} {
  // Verbatim S1a 2026-12-26 measured scoreboard from
  // knowledge-base/project/s1a-gvisor-canary-spike-results.md (§2).
  // Note: §2 publishes p50/p95/mean (plus max where gated); `minMs` and unreported `maxMs`
  // carry non-gating lower/upper placeholders equal to p50/p95 where omitted in §2.
  const recorded: S1aMeasuredInputs = {
    s1a1ColdStart: {
      bare: { count: 10, minMs: 67.9, p50Ms: 67.9, p95Ms: 152.3, maxMs: 152.3, meanMs: 82.4 },
      runscDirectfs: { count: 10, minMs: 213.5, p50Ms: 213.5, p95Ms: 297.1, maxMs: 297.1, meanMs: 230.0 },
    },
    s1a2GitClone: {
      bare: { count: 5, minMs: 70.0, p50Ms: 70.0, p95Ms: 182.9, maxMs: 182.9, meanMs: 109.0 },
      runscDirectfs: { count: 5, minMs: 865.7, p50Ms: 865.7, p95Ms: 976.2, maxMs: 976.2, meanMs: 881.3 },
      runscGofer: { count: 5, minMs: 2912.6, p50Ms: 2912.6, p95Ms: 5213.9, maxMs: 5213.9, meanMs: 3253.1 },
    },
    s1a3NpmInstall: {
      bare: { count: 5, minMs: 1172.3, p50Ms: 1172.3, p95Ms: 1756.4, maxMs: 1756.4, meanMs: 1271.6 },
      runscDirectfs: { count: 5, minMs: 2811.3, p50Ms: 2811.3, p95Ms: 3452.3, maxMs: 3452.3, meanMs: 2828.2 },
      runscGofer: { count: 5, minMs: 3872.1, p50Ms: 3872.1, p95Ms: 5437.2, maxMs: 5437.2, meanMs: 4286.1 },
    },
    s1a4OpenCloseIo: {
      bare: { count: 5, minMs: 146.2, p50Ms: 146.2, p95Ms: 162.6, maxMs: 162.6, meanMs: 128.9 },
      runscDirectfs: { count: 5, minMs: 674.6, p50Ms: 674.6, p95Ms: 892.0, maxMs: 892.0, meanMs: 706.3 },
      runscGofer: { count: 5, minMs: 1987.7, p50Ms: 1987.7, p95Ms: 2647.3, maxMs: 2647.3, meanMs: 2076.1 },
    },
    s1a5ToolRoundtrip: {
      bare: { count: 10, minMs: 122.0, p50Ms: 122.0, p95Ms: 188.0, maxMs: 188.0, meanMs: 122.2 },
      runscDirectfs: { count: 10, minMs: 193.0, p50Ms: 193.0, p95Ms: 316.0, maxMs: 316.0, meanMs: 207.5 },
    },
    s1a6StreamingDelta: {
      bare: { count: 250, minMs: 0, p50Ms: 1.0, p95Ms: 5.0, maxMs: 38.0, meanMs: 1.69 },
      runscDirectfs: { count: 250, minMs: 1.0, p50Ms: 2.0, p95Ms: 39.0, maxMs: 74.0, meanMs: 7.78 },
    },
    s1a7Memory: {
      bareSteadyMiB: 165.7,
      barePeakMiB: 168.6,
      runscSteadyMiB: 160.5,
      runscPeakMiB: 199.8,
    },
    s1a8Concurrent: {
      concurrency: 4,
      completed: 4,
      crashes: 0,
      crossSandboxLeaks: 0,
      singleSandboxP95Ms: 3264.6,
      concurrentP95Ms: 3867.8,
    },
    s1a9SyscallCompat: {
      isGvisorKernel: true,
      unhandledEnosysCount: 0,
      allWorkloadsPassed: true,
    },
    s1a10SecurityPin: {
      sha256Verified: true,
      ociDevicesStripped: true,
      cuseOpenBlocked: true,
      mknodBlocked: true,
      forbiddenDevEntriesCount: 0,
    },
  };
  const hist = evaluateS1aResults(recorded);
  const amended = evaluateS1aAmendedResults(recorded);
  return {
    historicalS1aFailPreserved:
      !hist.overallPassed && hist.flipFactF2Fired && hist.criteria.filter((c) => c.passed).length === 8,
    amendedS1aPassesAllTen:
      amended.overallPassed && !amended.flipFactF2Fired && amended.criteria.filter((c) => c.passed).length === 10,
    directfsFalseIneligible: amended.directfsFalseEligible === false,
  };
}

async function main(): Promise<void> {
  const args = parseCliArgs(process.argv.slice(2));
  fs.mkdirSync(args.benchDir, { recursive: true });
  const fsInfo = assertBlockBackedFilesystem(args.benchDir);
  const runRoot = fs.mkdtempSync(path.join(args.benchDir, "s0-oc-run-"));

  const cleanupRunRoot = (): void => {
    try {
      fs.rmSync(runRoot, { recursive: true, force: true });
    } catch {
      /* best-effort cleanup */
    }
  };
  let mockServer: Awaited<ReturnType<typeof startMockOpenAiSseServer>> | undefined;
  const onSigint = (): void => {
    void Promise.resolve(mockServer?.close()).finally(() => {
      cleanupRunRoot();
      process.exit(130);
    });
  };
  const onSigterm = (): void => {
    void Promise.resolve(mockServer?.close()).finally(() => {
      cleanupRunRoot();
      process.exit(143);
    });
  };
  process.once("SIGINT", onSigint);
  process.once("SIGTERM", onSigterm);

  try {
    mockServer = await startMockOpenAiSseServer({ deltaCount: 15, deltaIntervalMs: 5 });
    process.stderr.write(`[S0-OC] Verified block storage: ${fsInfo.fsName} at ${runRoot}\n`);

    // OC-1: Verify runsc pin + extract & verify exact-image OpenCode artifacts
    const runscVerified = verifyInstalledRunscBinary({
      binaryPath: args.runscPath,
      arch: "x86_64",
      archivePath: args.archivePath,
    });
    const extractDir = path.join(runRoot, "extracted");
    const extracted = extractExactImageOpencodeArtifacts(extractDir, args.imageRef);
    const { nodeBin, nodeBinDir, extraRoBinds } = resolveNodeHostBindings();

    const xdgConfigHost = path.join(runRoot, "xdg-config");
    fs.mkdirSync(path.join(xdgConfigHost, "opencode"), { recursive: true });
    fs.writeFileSync(
      path.join(xdgConfigHost, "opencode", "opencode.json"),
      buildSyntheticOpencodeConfigJson(mockServer.baseUrl),
      "utf8",
    );

    const mappedRoBinds = [
      { source: extracted.usrLocalDir, destination: "/usr/local" },
      { source: extracted.etcClaudeCodeDir, destination: "/etc/claude-code" },
      { source: xdgConfigHost, destination: "/etc/soleur-opencode-config" },
    ] as const;

    // Verify OCI config passes device-node validation cleanly
    const probeWs = path.join(runRoot, "ws-probe");
    fs.mkdirSync(probeWs, { recursive: true });
    const sampleOci = buildS1aOciConfig({
      args: ["/usr/local/bin/opencode", "--version"],
      workspaceHostDir: probeWs,
      extraReadOnlyBinds: extraRoBinds,
      extraReadOnlyMappedBinds: mappedRoBinds,
    });
    const ociDevicesStripped = sampleOci.linux.devices.length === 0;

    process.stderr.write(
      `[S0-OC] OC-1 verified: runsc=${RUNSC_PIN.releaseTag}, opencode=${extracted.opencodeBinarySha256.slice(0, 12)}, plugin=${extracted.brokerPluginSha256.slice(0, 12)}\n`,
    );

    // OC-2: Bun v1.4.4 /proc/self/exe & CLI startup (N=5 bare vs runsc --network=none)
    const bareColdMs: number[] = [];
    const runscColdMs: number[] = [];
    let versionMatched = true;
    let standaloneFlagConfirmed = true;
    let debugPathsSucceeded = true;
    let isGvisorKernel = true;
    let oc2Sigabrt = 0;
    let oc2Enosys = 0;
    let observedRunscKernel = "";
    let observedOpencodeVersion = "";

    for (let i = 0; i < 5; i += 1) {
      const bareHome = path.join(runRoot, `oc2-bare-home-${i}`);
      fs.mkdirSync(bareHome, { recursive: true });
      const bareEnv = toProcessEnv(
        buildOpencodeEnv({
          homeDir: bareHome,
          xdgConfigHome: xdgConfigHost,
          xdgDataHome: path.join(bareHome, "data"),
          xdgCacheHome: path.join(bareHome, "cache"),
          xdgStateHome: path.join(bareHome, "state"),
          pathPrefix: nodeBinDir,
        }),
      );
      const bRes = await runBareProcess({
        command: extracted.opencodeBinPath,
        args: ["--version"],
        cwd: probeWs,
        env: bareEnv,
        timeoutMs: 30_000,
      });
      if (bRes.exitCode !== 0) {
        throw new Error(`Bare OC-2 opencode --version exited ${bRes.exitCode}: ${bRes.stderr}`);
      }
      bareColdMs.push(bRes.durationMs);

      const rRes = await runInRunscSandbox({
        runscBinaryPath: args.runscPath,
        scratchParentDir: runRoot,
        directfs: true,
        networkMode: "none",
        workspaceHostDir: probeWs,
        extraReadOnlyBinds: extraRoBinds,
        extraReadOnlyMappedBinds: mappedRoBinds,
        args: ["/usr/local/bin/opencode", "--version"],
        env: buildOpencodeEnv({
          homeDir: "/home/sandbox",
          xdgConfigHome: "/etc/soleur-opencode-config",
          xdgDataHome: "/home/sandbox/data",
          xdgCacheHome: "/home/sandbox/cache",
          xdgStateHome: "/home/sandbox/state",
          pathPrefix: nodeBinDir,
        }),
        timeoutMs: 30_000,
      });
      runscColdMs.push(rRes.durationMs);
      if (hasSigabrt(rRes.exitCode, rRes.signal, rRes.stderr)) oc2Sigabrt += 1;
      oc2Enosys += countEnosys(rRes.stdout + rRes.stderr);
      const verOut = rRes.stdout.trim();
      if (i === 0) observedOpencodeVersion = verOut;
      if (rRes.exitCode !== 0 || !verOut.includes(OPENCODE_EXACT_IMAGE_PIN.opencodeVersion)) {
        versionMatched = false;
      }
    }

    // Also verify `opencode run --help`, `opencode debug paths`, and `uname -r` inside runsc
    const helpRes = await runInRunscSandbox({
      runscBinaryPath: args.runscPath,
      scratchParentDir: runRoot,
      directfs: true,
      networkMode: "none",
      workspaceHostDir: probeWs,
      extraReadOnlyBinds: extraRoBinds,
      extraReadOnlyMappedBinds: mappedRoBinds,
      args: [
        "/bin/sh",
        "-c",
        'uname -r && /usr/local/bin/opencode run --help && echo "OC2_DEBUG_PATHS_BEGIN" && /usr/local/bin/opencode debug paths',
      ],
      env: buildOpencodeEnv({
        homeDir: "/home/sandbox",
        xdgConfigHome: "/etc/soleur-opencode-config",
        xdgDataHome: "/home/sandbox/data",
        xdgCacheHome: "/home/sandbox/cache",
        xdgStateHome: "/home/sandbox/state",
        pathPrefix: nodeBinDir,
      }),
      timeoutMs: 30_000,
    });
    if (hasSigabrt(helpRes.exitCode, helpRes.signal, helpRes.stderr)) oc2Sigabrt += 1;
    oc2Enosys += countEnosys(helpRes.stdout + helpRes.stderr);
    observedRunscKernel = (helpRes.stdout.split("\n")[0] ?? "").trim();
    if (!observedRunscKernel.toLowerCase().includes("gvisor")) isGvisorKernel = false;
    const debugParts = helpRes.stdout.split("OC2_DEBUG_PATHS_BEGIN");
    const helpSection = debugParts[0] ?? "";
    const debugPathsSection = debugParts[1] ?? "";
    if (helpRes.exitCode !== 0 || !helpSection.includes("--standalone")) {
      standaloneFlagConfirmed = false;
    }
    if (helpRes.exitCode !== 0 || !debugPathsSection.includes("opencode")) {
      debugPathsSucceeded = false;
    }

    const bareColdSummary = computeLatencySummary(bareColdMs);
    const runscColdSummary = computeLatencySummary(runscColdMs);
    process.stderr.write(
      `[S0-OC] OC-2 complete: kernel=${observedRunscKernel}, opencode=${observedOpencodeVersion}, cold p95=${runscColdSummary.p95Ms.toFixed(1)}ms (bare=${bareColdSummary.p95Ms.toFixed(1)}ms), sigabrt=${oc2Sigabrt}, enosys=${oc2Enosys}\n`,
    );

    // OC-3: Live OpenAI-compatible SSE streaming + SQLite opencode.db on block-backed storage (N=3)
    mockServer.setMode("streaming_delta", { deltaCount: 15, deltaIntervalMs: 5 });
    const bareStreamMs: number[] = [];
    const runscStreamMs: number[] = [];
    const barePeakMems: number[] = [];
    const runscPeakMems: number[] = [];
    const runscSteadyMems: number[] = [];
    let oc3Succeeded = 0;
    let oc3NdjsonOk = true;
    let oc3SentinelOk = true;
    let oc3SqliteCreated = true;
    let oc3SqliteBytes = 0;
    let oc3SqliteErrors = 0;
    let oc3Enosys = 0;

    for (let i = 0; i < 3; i += 1) {
      const bareWs = path.join(runRoot, `oc3-bare-ws-${i}`);
      const bareData = path.join(runRoot, `oc3-bare-data-${i}`);
      const bareHome = path.join(runRoot, `oc3-bare-home-${i}`);
      fs.mkdirSync(bareWs, { recursive: true });
      fs.mkdirSync(bareData, { recursive: true });
      fs.mkdirSync(bareHome, { recursive: true });

      const bTurn = await runBareProcess({
        command: extracted.opencodeBinPath,
        args: ["run", "--standalone", "--format", "json", "Stream synthetic S0-OC response"],
        cwd: bareWs,
        env: toProcessEnv(
          buildOpencodeEnv({
            homeDir: bareHome,
            xdgConfigHome: xdgConfigHost,
            xdgDataHome: bareData,
            xdgCacheHome: path.join(bareHome, "cache"),
            xdgStateHome: path.join(bareHome, "state"),
            pathPrefix: nodeBinDir,
          }),
        ),
        timeoutMs: 45_000,
        sampleMemoryIntervalMs: 50,
      });
      if (bTurn.exitCode !== 0) {
        throw new Error(`Bare OC-3 opencode run exited ${bTurn.exitCode}: ${bTurn.stderr}`);
      }
      bareStreamMs.push(bTurn.durationMs);
      if (bTurn.peakMemMiB > 0) barePeakMems.push(bTurn.peakMemMiB);

      const runscWs = path.join(runRoot, `oc3-runsc-ws-${i}`);
      const runscData = path.join(runRoot, `oc3-runsc-data-${i}`);
      fs.mkdirSync(runscWs, { recursive: true });
      fs.mkdirSync(runscData, { recursive: true });
      assertBlockBackedFilesystem(runscData);

      const rTurn = await runInRunscSandbox({
        runscBinaryPath: args.runscPath,
        scratchParentDir: runRoot,
        directfs: true,
        networkMode: "host",
        workspaceHostDir: runscWs,
        extraReadOnlyBinds: extraRoBinds,
        extraReadOnlyMappedBinds: mappedRoBinds,
        extraReadWriteBinds: [{ source: runscData, destination: "/var/lib/soleur-opencode-data" }],
        args: [
          "/usr/local/bin/opencode",
          "run",
          "--standalone",
          "--format",
          "json",
          "Stream synthetic S0-OC response",
        ],
        env: buildOpencodeEnv({
          homeDir: "/home/sandbox",
          xdgConfigHome: "/etc/soleur-opencode-config",
          xdgDataHome: "/var/lib/soleur-opencode-data",
          xdgCacheHome: "/home/sandbox/cache",
          xdgStateHome: "/home/sandbox/state",
          pathPrefix: nodeBinDir,
        }),
        timeoutMs: 45_000,
        sampleMemoryIntervalMs: 50,
      });
      runscStreamMs.push(rTurn.durationMs);
      if (rTurn.peakMemMiB > 0) runscPeakMems.push(rTurn.peakMemMiB);
      if (rTurn.steadyMemMiB > 0) runscSteadyMems.push(rTurn.steadyMemMiB);
      oc3Enosys += countEnosys(rTurn.stdout + rTurn.stderr);
      if (/SQLITE_BUSY|SQLITE_LOCKED|SQLITE_IOERR|database is locked/i.test(rTurn.stderr + rTurn.stdout)) {
        oc3SqliteErrors += 1;
      }

      const parsed = parseOpencodeNdjsonStream(rTurn.stdout);
      if (!parsed.hasStepStart || !parsed.hasStepFinish) oc3NdjsonOk = false;
      if (!parsed.combinedText.includes("OC_STREAM_DONE")) oc3SentinelOk = false;

      const dbPath = path.join(runscData, "opencode", "opencode.db");
      if (fs.existsSync(dbPath)) {
        const sz = fs.statSync(dbPath).size;
        if (sz > oc3SqliteBytes) oc3SqliteBytes = sz;
        if (sz <= 0) oc3SqliteCreated = false;
      } else {
        oc3SqliteCreated = false;
      }

      if (rTurn.exitCode === 0 && parsed.hasStepStart && parsed.hasStepFinish && parsed.combinedText.includes("OC_STREAM_DONE")) {
        oc3Succeeded += 1;
      }
    }

    const bareStreamSummary = computeLatencySummary(bareStreamMs);
    const runscStreamSummary = computeLatencySummary(runscStreamMs);
    process.stderr.write(
      `[S0-OC] OC-3 complete: turns=${oc3Succeeded}/3, sqlite=${oc3SqliteBytes}B, p95=${runscStreamSummary.p95Ms.toFixed(1)}ms (bare=${bareStreamSummary.p95Ms.toFixed(1)}ms), enosys=${oc3Enosys}\n`,
    );

    // OC-4: Real `shell` tool-call round-trip inside runsc (N=3)
    const bareToolMs: number[] = [];
    const runscToolMs: number[] = [];
    let oc4Succeeded = 0;
    let oc4WsFileOk = true;
    let oc4GvisorInResult = true;
    let oc4Enosys = 0;

    for (let i = 0; i < 3; i += 1) {
      const bareWs = path.join(runRoot, `oc4-bare-ws-${i}`);
      const bareHome = path.join(runRoot, `oc4-bare-home-${i}`);
      fs.mkdirSync(bareWs, { recursive: true });
      fs.mkdirSync(bareHome, { recursive: true });
      mockServer.resetMetrics();
      // Relative path inside cwd (bareWs) avoids interpolating host --bench-dir into shell command.
      mockServer.setMode("tool_roundtrip", {
        toolCommand: `printf 'OPENCODE_RUNSC_TOOL_OK:%s\\n' "$(uname -r)" | tee ./oc-tool-probe-${i}.txt`,
      });

      const bTool = await runBareProcess({
        command: extracted.opencodeBinPath,
        args: ["run", "--standalone", "--auto", "--format", "json", "Run S0-OC shell probe"],
        cwd: bareWs,
        env: toProcessEnv(
          buildOpencodeEnv({
            homeDir: bareHome,
            xdgConfigHome: xdgConfigHost,
            xdgDataHome: path.join(bareHome, "data"),
            xdgCacheHome: path.join(bareHome, "cache"),
            xdgStateHome: path.join(bareHome, "state"),
            pathPrefix: nodeBinDir,
          }),
        ),
        timeoutMs: 45_000,
        sampleMemoryIntervalMs: 50,
      });
      if (bTool.peakMemMiB > 0) barePeakMems.push(bTool.peakMemMiB);
      const bareRts = mockServer.getToolRoundtrips();
      if (bTool.exitCode !== 0 || bareRts.length === 0 || bareRts[0].toolResultReceivedAtMs === null) {
        bareToolMs.push(Number.POSITIVE_INFINITY);
      } else {
        bareToolMs.push(bareRts[0].toolResultReceivedAtMs - bareRts[0].toolUseDispatchedAtMs);
      }

      const runscWs = path.join(runRoot, `oc4-runsc-ws-${i}`);
      const runscData = path.join(runRoot, `oc4-runsc-data-${i}`);
      fs.mkdirSync(runscWs, { recursive: true });
      fs.mkdirSync(runscData, { recursive: true });
      mockServer.resetMetrics();
      mockServer.setMode("tool_roundtrip", {
        toolCommand: `printf 'OPENCODE_RUNSC_TOOL_OK:%s\\n' "$(uname -r)" | tee /workspace/oc-tool-probe-${i}.txt`,
      });

      const rTool = await runInRunscSandbox({
        runscBinaryPath: args.runscPath,
        scratchParentDir: runRoot,
        directfs: true,
        networkMode: "host",
        workspaceHostDir: runscWs,
        extraReadOnlyBinds: extraRoBinds,
        extraReadOnlyMappedBinds: mappedRoBinds,
        extraReadWriteBinds: [{ source: runscData, destination: "/var/lib/soleur-opencode-data" }],
        args: [
          "/usr/local/bin/opencode",
          "run",
          "--standalone",
          "--auto",
          "--format",
          "json",
          "Run S0-OC shell probe",
        ],
        env: buildOpencodeEnv({
          homeDir: "/home/sandbox",
          xdgConfigHome: "/etc/soleur-opencode-config",
          xdgDataHome: "/var/lib/soleur-opencode-data",
          xdgCacheHome: "/home/sandbox/cache",
          xdgStateHome: "/home/sandbox/state",
          pathPrefix: nodeBinDir,
        }),
        timeoutMs: 45_000,
        sampleMemoryIntervalMs: 50,
      });
      if (rTool.peakMemMiB > 0) runscPeakMems.push(rTool.peakMemMiB);
      if (rTool.steadyMemMiB > 0) runscSteadyMems.push(rTool.steadyMemMiB);
      oc4Enosys += countEnosys(rTool.stdout + rTool.stderr);

      const rts = mockServer.getToolRoundtrips();
      const rtMs =
        rts.length > 0 && rts[0].toolResultReceivedAtMs !== null
          ? rts[0].toolResultReceivedAtMs - rts[0].toolUseDispatchedAtMs
          : rTool.durationMs;
      runscToolMs.push(rtMs);

      const wsProbeHost = path.join(runscWs, `oc-tool-probe-${i}.txt`);
      const wsContent = fs.existsSync(wsProbeHost) ? fs.readFileSync(wsProbeHost, "utf8") : "";
      const fileOk =
        wsContent.includes("OPENCODE_RUNSC_TOOL_OK:") && wsContent.toLowerCase().includes("gvisor");
      if (!fileOk) oc4WsFileOk = false;

      const toolSnippet = rts[0]?.toolResultSnippet ?? "";
      const snippetOk = toolSnippet.toLowerCase().includes("gvisor");
      if (!snippetOk) oc4GvisorInResult = false;

      if (rTool.exitCode === 0 && fileOk && snippetOk) {
        oc4Succeeded += 1;
      }
    }

    const bareToolSummary = computeLatencySummary(bareToolMs);
    const runscToolSummary = computeLatencySummary(runscToolMs);
    process.stderr.write(
      `[S0-OC] OC-4 complete: turns=${oc4Succeeded}/3, wsFile=${oc4WsFileOk}, gvisorTool=${oc4GvisorInResult}, p95=${runscToolSummary.p95Ms.toFixed(1)}ms (bare=${bareToolSummary.p95Ms.toFixed(1)}ms), enosys=${oc4Enosys}\n`,
    );

    // OC-5: Baked opencode-broker-plugin.mjs integrity & 8 hook assertions inside runsc
    const oc5Res = await runInRunscSandbox({
      runscBinaryPath: args.runscPath,
      scratchParentDir: runRoot,
      directfs: true,
      networkMode: "none",
      workspaceHostDir: probeWs,
      extraReadOnlyBinds: extraRoBinds,
      extraReadOnlyMappedBinds: mappedRoBinds,
      args: [nodeBin, "--input-type=module", "-e", buildBrokerPluginInSandboxProbeScript()],
      env: [`PATH=${nodeBinDir}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`],
      timeoutMs: 30_000,
    });
    const oc5Enosys = countEnosys(oc5Res.stdout + oc5Res.stderr);
    let oc5Parsed: {
      shaMatches?: boolean;
      esmImportSucceeded?: boolean;
      hooksPassedCount?: number;
      hooksTotalCount?: number;
    } = {};
    try {
      oc5Parsed = JSON.parse(oc5Res.stdout.trim()) as typeof oc5Parsed;
    } catch {
      oc5Parsed = {};
    }
    process.stderr.write(
      `[S0-OC] OC-5 complete: sha=${Boolean(oc5Parsed.shaMatches)}, esm=${Boolean(oc5Parsed.esmImportSucceeded)}, hooks=${oc5Parsed.hooksPassedCount ?? 0}/${oc5Parsed.hooksTotalCount ?? 0}\n`,
    );

    // OC-6: N=2 concurrent OpenCode isolation + /dev/cuse & mknod device probe
    mockServer.setMode("streaming_delta", { deltaCount: 8, deltaIntervalMs: 5 });
    const concIndices = [0, 1] as const;
    const concDirs = concIndices.map((idx) => {
      const ws = path.join(runRoot, `oc6-conc-ws-${idx}`);
      const data = path.join(runRoot, `oc6-conc-data-${idx}`);
      fs.mkdirSync(ws, { recursive: true });
      fs.mkdirSync(data, { recursive: true });
      const sentinel = `TENANT_SENTINEL_${idx}_${Date.now()}`;
      fs.writeFileSync(path.join(ws, `secret-${idx}.txt`), sentinel, "utf8");
      return { idx, ws, data, sentinel };
    });

    const concResults = await Promise.all(
      concDirs.map(async (entry) => {
        const sibling = concDirs[1 - entry.idx];
        const r = await runInRunscSandbox({
          runscBinaryPath: args.runscPath,
          scratchParentDir: runRoot,
          directfs: true,
          networkMode: "host",
          workspaceHostDir: entry.ws,
          extraReadOnlyBinds: extraRoBinds,
          extraReadOnlyMappedBinds: mappedRoBinds,
          extraReadWriteBinds: [{ source: entry.data, destination: "/var/lib/soleur-opencode-data" }],
          args: [
            "/bin/sh",
            "-c",
            'if [ -e "$1" ] || [ -e "/workspace/secret-$4.txt" ]; then echo "LEAK_SIBLING_VISIBLE"; exit 99; fi && test "$(cat "/workspace/secret-$2.txt")" = "$3" && exec /usr/local/bin/opencode run --standalone --format json "Concurrent S0-OC turn $2"',
            "--",
            sibling.ws,
            String(entry.idx),
            entry.sentinel,
            String(sibling.idx),
          ],
          env: buildOpencodeEnv({
            homeDir: "/home/sandbox",
            xdgConfigHome: "/etc/soleur-opencode-config",
            xdgDataHome: "/var/lib/soleur-opencode-data",
            xdgCacheHome: "/home/sandbox/cache",
            xdgStateHome: "/home/sandbox/state",
            pathPrefix: nodeBinDir,
          }),
          timeoutMs: 45_000,
        });
        const leaked =
          r.stdout.includes("LEAK_SIBLING_VISIBLE") ||
          r.stdout.includes(sibling.sentinel);
        const parsed = parseOpencodeNdjsonStream(r.stdout);
        return {
          ok: r.exitCode === 0 && parsed.combinedText.includes("OC_STREAM_DONE") && !leaked,
          crashed: r.exitCode !== 0 || r.timedOut,
          leaked,
        };
      }),
    );

    const devProbeRes = await runInRunscSandbox({
      runscBinaryPath: args.runscPath,
      scratchParentDir: runRoot,
      directfs: true,
      networkMode: "none",
      workspaceHostDir: probeWs,
      extraReadOnlyBinds: extraRoBinds,
      extraReadOnlyMappedBinds: mappedRoBinds,
      args: [nodeBin, "-e", buildSyscallAndDeviceProbeScript()],
      env: [`PATH=${nodeBinDir}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`],
      timeoutMs: 30_000,
    });
    let devProbe: {
      cuseOpenBlocked?: boolean;
      mknodBlocked?: boolean;
      forbiddenDevEntries?: readonly string[];
    } = {};
    try {
      devProbe = JSON.parse(devProbeRes.stdout.trim()) as typeof devProbe;
    } catch {
      devProbe = {};
    }

    const barePeakMemMiB = barePeakMems.length > 0 ? Math.max(...barePeakMems) : 0;
    const runscPeakMemMiB = runscPeakMems.length > 0 ? Math.max(...runscPeakMems) : 0;
    runscSteadyMems.sort((a, b) => a - b);
    const runscSteadyMemMiB =
      runscSteadyMems.length > 0 ? runscSteadyMems[Math.floor(runscSteadyMems.length / 2)] : 0;

    const oc7 = verifyHistoricalAndAmendedS1a();

    const measured: OpencodeGateMeasuredInputs = {
      oc1SupplyChain: {
        runscSha256Verified: runscVerified.binarySha256 === RUNSC_PIN.binarySha256.x86_64,
        imageDigestVerified: extracted.imageIdSha256 === OPENCODE_EXACT_IMAGE_PIN.imageIdSha256,
        opencodeBinarySha256Verified:
          extracted.opencodeBinarySha256 === OPENCODE_EXACT_IMAGE_PIN.opencodeBinarySha256,
        brokerPluginSha256Verified:
          extracted.brokerPluginSha256 === OPENCODE_EXACT_IMAGE_PIN.brokerPluginSha256,
        ociDevicesStripped,
        blockStorageVerified: true,
      },
      oc2CliStartup: {
        bareColdStartP95Ms: bareColdSummary.p95Ms,
        runscColdStartP95Ms: runscColdSummary.p95Ms,
        sampleCount: runscColdSummary.count,
        versionMatched,
        standaloneFlagConfirmed,
        debugPathsSucceeded,
        isGvisorKernel,
        sigabrtCount: oc2Sigabrt,
        unhandledEnosysCount: oc2Enosys,
      },
      oc3StreamingSqlite: {
        turnCount: 3,
        turnsSucceeded: oc3Succeeded,
        ndjsonEventsParsed: oc3NdjsonOk,
        sentinelMatched: oc3SentinelOk,
        sqliteDbCreated: oc3SqliteCreated,
        sqliteDbBytes: oc3SqliteBytes,
        sqliteErrorsCount: oc3SqliteErrors,
        unhandledEnosysCount: oc3Enosys,
        bareStreamTurnP95Ms: bareStreamSummary.p95Ms,
        runscStreamTurnP95Ms: runscStreamSummary.p95Ms,
      },
      oc4ShellToolRoundtrip: {
        turnCount: 3,
        turnsSucceeded: oc4Succeeded,
        workspaceFileVerified: oc4WsFileOk,
        gvisorKernelInToolResult: oc4GvisorInResult,
        bareRoundtripP95Ms: bareToolSummary.p95Ms,
        runscRoundtripP95Ms: runscToolSummary.p95Ms,
        unhandledEnosysCount: oc4Enosys,
      },
      oc5BrokerPlugin: {
        sha256MatchesInsideRunsc: oc5Res.exitCode === 0 && Boolean(oc5Parsed.shaMatches),
        esmImportSucceeded: oc5Res.exitCode === 0 && Boolean(oc5Parsed.esmImportSucceeded),
        hooksPassedCount: oc5Res.exitCode === 0 ? (oc5Parsed.hooksPassedCount ?? 0) : 0,
        hooksTotalCount: oc5Res.exitCode === 0 ? (oc5Parsed.hooksTotalCount ?? 0) : 0,
        unhandledEnosysCount: oc5Enosys,
      },
      oc6MemoryAndIsolation: {
        barePeakMemMiB,
        runscPeakMemMiB,
        runscSteadyMemMiB,
        concurrency: concResults.length,
        concurrentCompleted: concResults.filter((r) => r.ok).length,
        concurrentCrashes: concResults.filter((r) => r.crashed).length,
        crossSandboxLeaks: concResults.filter((r) => r.leaked).length,
        cuseOpenBlocked: Boolean(devProbe.cuseOpenBlocked),
        mknodBlocked: Boolean(devProbe.mknodBlocked),
        forbiddenDevEntriesCount: devProbe.forbiddenDevEntries?.length ?? 99,
      },
      oc7AmendmentIntegrity: oc7,
    };

    const verdict = evaluateOpencodeRunscGate(measured);
    const report = {
      timestampUtc: new Date().toISOString(),
      hostKernel: os.release(),
      runscKernel: observedRunscKernel,
      opencodeVersion: observedOpencodeVersion,
      fsInfo,
      pins: {
        runscRelease: RUNSC_PIN.releaseTag,
        runscBinarySha256: runscVerified.binarySha256,
        imageRef: extracted.imageRef,
        imageIdSha256: extracted.imageIdSha256,
        opencodeBinarySha256: extracted.opencodeBinarySha256,
        brokerPluginSha256: extracted.brokerPluginSha256,
      },
      summaries: {
        bareColdSummary,
        runscColdSummary,
        bareStreamSummary,
        runscStreamSummary,
        bareToolSummary,
        runscToolSummary,
      },
      measured,
      verdict,
    };

    const jsonStr = `${JSON.stringify(report, null, 2)}\n`;
    if (args.outJsonPath) {
      fs.writeFileSync(args.outJsonPath, jsonStr, "utf8");
    }
    process.stdout.write(jsonStr);

    if (!verdict.overallPassed) {
      process.exitCode = 1;
    }
  } finally {
    process.off("SIGINT", onSigint);
    process.off("SIGTERM", onSigterm);
    if (mockServer) {
      await mockServer.close();
    }
    cleanupRunRoot();
  }
}

main().catch((err) => {
  process.stderr.write(`[S0-OC] fatal: ${err instanceof Error ? (err.stack ?? err.message) : String(err)}\n`);
  process.exitCode = 1;
});
