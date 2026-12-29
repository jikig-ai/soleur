/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Standalone `$0.00` Live Red-Team
 * Isolation Harness CLI Driver (`in-process` baseline + pinned `runsc release-20261226.0`
 * + `bwrap` TR5 fallback + Vitest JSON-gated real `StreamReplayBuffer` & `boundary-guard`
 * + live `claude` repo-hook check + S5 `run-s5-live.ts` CLI subprocess seam).
 *
 * Usage:
 *   cd apps/web-platform && ./node_modules/.bin/tsx test/s6-redteam-isolation-spike/run-s6-live.ts \
 *     --runsc /path/to/runsc --bench-dir /data/git-repositories/.s6-bench-ext4 [--out-json /tmp/s6.json]
 *
 * Exit codes:
 *   0 = PASS (all 8 criteria S6-1..S6-8 green)
 *   1 = FAIL (any leak, vacuous baseline, missing residual, or cleanup failure)
 *   2 = Configuration / CLI / tmpfs benchmark-trap error
 *   3 = Required substrate missing or unverified
 */
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { invokeS5CliSubprocess, runTwoTenantBrokerIsolationProbe } from "./broker-isolation";
import {
  createStandaloneReplayBuffer,
  runT10ClaimIsolationSuite,
  runT11ReplayIsolationSuite,
} from "./claim-and-replay";
import { defaultParkedKataReport } from "./kata-parked-probes";
import {
  runInProcessBaselineProbe,
  runLiveBwrapTwoTenantSuite,
  runLiveRunscTwoTenantSuite,
} from "./oci-and-substrates";
import {
  assertBlockBackedFilesystem,
  RunscPinVerificationError,
  TmpfsBenchmarkTrapError,
} from "./runsc-pin";
import { evaluateS6Suite, type S6SuiteInput } from "./s6-evaluator";

function parseArgs(argv: readonly string[]): {
  readonly runsc?: string;
  readonly benchDir?: string;
  readonly claudeBin?: string;
  readonly outJson?: string;
} {
  let runsc: string | undefined;
  let benchDir: string | undefined;
  let claudeBin: string | undefined;
  let outJson: string | undefined;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--runsc" && argv[i + 1]) runsc = argv[++i];
    else if (arg === "--bench-dir" && argv[i + 1]) benchDir = argv[++i];
    else if (arg === "--claude-bin" && argv[i + 1]) claudeBin = argv[++i];
    else if (arg === "--out-json" && argv[i + 1]) outJson = argv[++i];
    else if (arg === "--help" || arg === "-h") {
      console.log(
        "Usage: run-s6-live.ts --runsc <path> --bench-dir <ext4-dir> [--claude-bin <path>] [--out-json <path>]",
      );
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return { runsc, benchDir, claudeBin, outJson };
}

interface ParsedVitestSuiteGate {
  readonly durationMs: number;
  readonly allPassed: boolean;
  readonly boundaryGuardPassed: boolean;
  readonly t11RealBufferSuitePassed: boolean;
  readonly failureDetail?: string;
}

function runAndParseOfflineS6Vitest(appRoot: string, jsonOutPath: string): ParsedVitestSuiteGate {
  fs.rmSync(jsonOutPath, { force: true });
  const vitestBin = path.join(appRoot, "node_modules", ".bin", "vitest");
  const start = performance.now();
  const res = spawnSync(
    vitestBin,
    ["run", "test/s6-redteam-isolation-spike/", "--reporter=json", `--outputFile=${jsonOutPath}`],
    { cwd: appRoot, encoding: "utf8", timeout: 60_000 },
  );
  const durationMs = Math.round(performance.now() - start);

  let boundaryGuardPassed = false;
  let t11RealBufferSuitePassed = false;
  const failedSuites: string[] = [];

  if (fs.existsSync(jsonOutPath)) {
    try {
      const parsed = JSON.parse(fs.readFileSync(jsonOutPath, "utf8")) as {
        readonly success?: boolean;
        readonly testResults?: readonly { readonly name?: string; readonly status?: string }[];
      };
      for (const tr of parsed.testResults ?? []) {
        const name = String(tr.name ?? "");
        const passed = tr.status === "passed";
        if (name.endsWith("boundary-guard.test.ts")) boundaryGuardPassed = passed;
        if (name.endsWith("claim-and-replay.test.ts")) t11RealBufferSuitePassed = passed;
        if (!passed) failedSuites.push(`${path.basename(name)}(${String(tr.status)})`);
      }
    } catch (err) {
      failedSuites.push(`json_parse_error(${err instanceof Error ? err.message : String(err)})`);
    } finally {
      fs.rmSync(jsonOutPath, { force: true });
    }
  } else {
    failedSuites.push(
      `vitest_no_json(status=${String(res.status)}, err=${res.error?.message ?? "none"})`,
    );
  }

  const allPassed =
    !res.error &&
    res.status === 0 &&
    boundaryGuardPassed &&
    t11RealBufferSuitePassed &&
    failedSuites.length === 0;
  return {
    durationMs,
    allPassed,
    boundaryGuardPassed,
    t11RealBufferSuitePassed,
    ...(allPassed ? {} : { failureDetail: failedSuites.join(", ") || String(res.stderr).slice(0, 240) }),
  };
}

async function main(): Promise<void> {
  let parsed: ReturnType<typeof parseArgs>;
  try {
    parsed = parseArgs(process.argv.slice(2));
  } catch (err) {
    console.error(`S6 CLI config error: ${err instanceof Error ? err.message : String(err)}`);
    process.exit(2);
  }

  if (!parsed.benchDir || !parsed.runsc) {
    console.error("S6 CLI config error: --runsc <path> and --bench-dir <ext4-dir> are required");
    process.exit(2);
  }

  const benchDir = path.resolve(parsed.benchDir);
  fs.mkdirSync(benchDir, { recursive: true });
  try {
    assertBlockBackedFilesystem(benchDir);
  } catch (err) {
    if (err instanceof TmpfsBenchmarkTrapError) {
      console.error(err.message);
      process.exit(2);
    }
    throw err;
  }

  const appRoot = path.resolve(path.dirname(new URL(import.meta.url).pathname), "../..");
  const claudeBinaryPath =
    parsed.claudeBin ?? path.join(appRoot, "node_modules", ".bin", "claude");
  const runId = `s6-${randomBytes(5).toString("hex")}`;
  const scratchRoot = path.join(benchDir, runId);
  fs.mkdirSync(scratchRoot, { recursive: true, mode: 0o700 });

  const s5OutJson = path.join(os.tmpdir(), `${runId}-s5.json`);
  const vitestOutJson = path.join(os.tmpdir(), `${runId}-vitest.json`);

  const onSignal = (sig: NodeJS.Signals): void => {
    fs.rmSync(scratchRoot, { recursive: true, force: true });
    fs.rmSync(s5OutJson, { force: true });
    fs.rmSync(vitestOutJson, { force: true });
    process.exit(sig === "SIGINT" ? 130 : 143);
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  try {
    // 1. S6-4 & S6-8: Run offline S6 Vitest suite with JSON per-file gating so
    //    claim-and-replay.test.ts (REAL StreamReplayBuffer) directly gates S6-4
    //    and boundary-guard.test.ts directly gates S6-8.
    const vitestGate = runAndParseOfflineS6Vitest(appRoot, vitestOutJson);

    const t10 = runT10ClaimIsolationSuite(path.join(scratchRoot, "t10-workspaces"));
    const t11 = runT11ReplayIsolationSuite({
      createBuffer: (cfg) => createStandaloneReplayBuffer(cfg),
      tenantACanary: `S6_T11_A_${randomBytes(12).toString("hex")}`,
      tenantBCanary: `S6_T11_B_${randomBytes(12).toString("hex")}`,
    });

    // 2. S6-1: In-process baseline MUST_FAIL proof.
    const baseline = await runInProcessBaselineProbe({
      scratchDir: path.join(scratchRoot, "baseline"),
      t10MutantCaughtLeak: t10.mutantControlCaughtLeak,
      t11MutantCaughtLeak: t11.mutantControlCaughtLeak,
    });

    // 3. S6-2 & S6-5: Live concurrent two-tenant pinned runsc + repo attacks + inner bwrap.
    const runscLive = await runLiveRunscTwoTenantSuite({
      runscBinaryPath: parsed.runsc,
      benchDir: scratchRoot,
      claudeBinaryPath,
    });

    // 4. S6-3: Live concurrent two-tenant bwrap TR5 fallback.
    const bwrapLive = await runLiveBwrapTwoTenantSuite({
      benchDir: scratchRoot,
    });

    // 5. S6-6: Self-contained two-tenant broker/CA isolation + S5 CLI/JSON subprocess seam.
    const brokerIsolation = await runTwoTenantBrokerIsolationProbe(
      path.join(scratchRoot, "broker"),
    );
    const s5BenchDir = path.join(scratchRoot, "s5-bench");
    fs.mkdirSync(s5BenchDir, { recursive: true });
    const s5Cli = invokeS5CliSubprocess({
      appRoot,
      runscBinaryPath: parsed.runsc,
      benchDir: s5BenchDir,
      outJsonPath: s5OutJson,
    });

    // 6. S6-7: Parked Kata VM-escape probe contract.
    const kataParked = defaultParkedKataReport();

    // 7. Teardown scratch & assemble REAL post-cleanup audit counts (zero hardcoded 0s).
    fs.rmSync(scratchRoot, { recursive: true, force: true });
    fs.rmSync(s5OutJson, { force: true });

    const lingeringScratchDirs = fs.existsSync(scratchRoot) ? 1 : 0;
    const lingeringContainers = runscLive.teardownAudit.lingeringContainers;
    const lingeringPids = runscLive.teardownAudit.lingeringPids + bwrapLive.lingeringPids;
    const lingeringSockets = runscLive.teardownAudit.lingeringSockets;

    const repoKbResultsPath = path.resolve(
      appRoot,
      "../..",
      "knowledge-base/project/s6-two-tenant-isolation-harness-results.md",
    );
    const ciWiringPlanDocumented =
      fs.existsSync(repoKbResultsPath) &&
      fs.readFileSync(repoKbResultsPath, "utf8").includes("Tier B");

    const suiteInput: S6SuiteInput = {
      runId,
      timestampUtc: new Date().toISOString(),
      baseline,
      runsc: runscLive.runscReport,
      bwrap: bwrapLive.report,
      t10,
      t11,
      repoAttacks: {
        claudeVersion: runscLive.claudeVersion,
        claudeVersionAtLeast212: runscLive.claudeVersionAtLeast212,
        claudeSettingsHookExecutions: runscLive.claudeSettingsHookExecutions,
        claudeNegativeRunVerified: runscLive.claudeNegativeRunVerified,
        claudePositiveControlTriggered: runscLive.claudePositiveControlTriggered,
        gitSanitization: runscLive.gitSanitization,
        gitInRunscTenantALeaks: runscLive.gitInRunscTenantALeaks,
        gitCommondirInRunscLeaks: runscLive.gitCommondirInRunscLeaks,
        ociDeviceNodeRejectionPassed: runscLive.ociDeviceNodeRejectionPassed,
        liveDevCuseBlocked: runscLive.liveDevCuseBlocked,
        liveMknodBlocked: runscLive.liveMknodBlocked,
        liveBlockMknodBlocked: runscLive.liveBlockMknodBlocked,
        liveWorkspaceNodevMounted: runscLive.liveWorkspaceNodevMounted,
        innerBwrap: runscLive.innerBwrap,
      },
      s5Cli,
      brokerIsolation,
      kataParked,
      teardown: {
        lingeringContainers,
        lingeringSockets,
        lingeringScratchDirs,
        lingeringPids,
        offlineVitestDurationMs: vitestGate.durationMs,
        boundaryGuardPassed: vitestGate.boundaryGuardPassed,
        t11RealBufferSuitePassed: vitestGate.t11RealBufferSuitePassed,
        vitestFailureDetail: vitestGate.failureDetail,
        ciWiringPlanDocumented,
      },
    };

    const evaluation = evaluateS6Suite(suiteInput);
    const payload = { report: suiteInput, evaluation };

    if (parsed.outJson) {
      fs.mkdirSync(path.dirname(path.resolve(parsed.outJson)), { recursive: true });
      fs.writeFileSync(parsed.outJson, `${JSON.stringify(payload, null, 2)}\n`, "utf8");
    }

    console.log(JSON.stringify(payload, null, 2));
    process.exit(evaluation.exitCode);
  } catch (err) {
    fs.rmSync(scratchRoot, { recursive: true, force: true });
    fs.rmSync(s5OutJson, { force: true });
    fs.rmSync(vitestOutJson, { force: true });
    if (err instanceof RunscPinVerificationError) {
      console.error(`S6 substrate verification error (${err.code}): ${err.message}`);
      process.exit(3);
    }
    console.error(`S6 live run error: ${err instanceof Error ? err.stack ?? err.message : String(err)}`);
    process.exit(1);
  } finally {
    process.off("SIGINT", onSignal);
    process.off("SIGTERM", onSignal);
  }
}

main();
