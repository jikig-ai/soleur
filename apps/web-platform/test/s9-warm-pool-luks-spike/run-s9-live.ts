/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355) — Thin `$0.00` Live CLI Runner.
 *
 * Usage:
 *   cd apps/web-platform && ./node_modules/.bin/tsx \
 *     test/s9-warm-pool-luks-spike/run-s9-live.ts \
 *     --runsc /path/to/runsc --bench-dir /data/tmp/s9-bench-ext4 --run-id s9-local-ext4 [--out report.json]
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import {
  ActiveContainerRegistry,
  BunUnavailableError,
  runS9LiveBenchmarks,
} from "./attach-candidates-bench";
import {
  assertBlockBackedFilesystem,
  buildS9RunscArgs,
  minimalHostEnv,
  NonBlockBackedStorageError,
  round2,
  RunscPinVerificationError,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  evaluateS9Results,
  parseS9CliArgs,
  S9_CLI_USAGE,
  S9_EXIT_CODES,
  S9CliHelpSignal,
  serializeS9Report,
  type S9EvaluationInput,
} from "./s9-evaluator";

export interface AuditLingeringOptions {
  readonly runscPath: string;
  readonly runscStateRoot: string;
  readonly scratchDir: string;
  readonly socketDir: string;
  readonly checkProc?: boolean;
  readonly listRunner?: (
    runscPath: string,
    args: readonly string[],
  ) => { readonly status: number | null; readonly stdout: string; readonly error?: Error };
}

/**
 * Fail-closed lingering resource audit:
 * - Any `runsc list --quiet` non-zero exit or spawn error counts as `>= 1` lingering container.
 * - Any `/proc` read error on Linux (when `checkProc` is true) counts as `1` lingering PID.
 */
export function auditLingeringResources(
  opts: AuditLingeringOptions,
): S9EvaluationInput["s9_7"]["teardown"] {
  const minimalEnv = minimalHostEnv();

  let lingeringContainers = 0;
  if (fs.existsSync(opts.runscStateRoot)) {
    const args = buildS9RunscArgs({
      rootDir: opts.runscStateRoot,
      subcommand: "list",
      subcommandArgs: ["--quiet"],
    });
    const listRes = opts.listRunner
      ? opts.listRunner(opts.runscPath, args)
      : spawnSync(opts.runscPath, args, { encoding: "utf8", timeout: 5_000, env: minimalEnv });
    const lines = (listRes.stdout || "")
      .split("\n")
      .map((s) => s.trim())
      .filter((s) => s.length > 0);
    if (listRes.error || listRes.status !== 0) {
      lingeringContainers = Math.max(1, lines.length);
    } else {
      lingeringContainers = lines.length;
    }
  }

  let lingeringSockets = 0;
  if (fs.existsSync(opts.socketDir)) {
    for (const entry of fs.readdirSync(opts.socketDir)) {
      if (entry.endsWith(".sock")) {
        lingeringSockets += 1;
      }
    }
  }

  const lingeringScratchDirs = fs.existsSync(opts.scratchDir) ? 1 : 0;

  let lingeringPids = 0;
  if (opts.checkProc) {
    if (process.platform === "linux") {
      try {
        const procEntries = fs.readdirSync("/proc").filter((e) => /^\d+$/.test(e));
        for (const pidStr of procEntries) {
          if (Number(pidStr) === process.pid) continue;
          try {
            const cmdline = fs.readFileSync(`/proc/${pidStr}/cmdline`, "utf8");
            if (cmdline.includes(opts.scratchDir)) {
              lingeringPids += 1;
            }
          } catch {
            // process exited between readdir and readFile
          }
        }
      } catch {
        lingeringPids = 1;
      }
    }
  }

  return {
    lingeringContainers,
    lingeringSockets,
    lingeringScratchDirs,
    lingeringPids,
  };
}

export interface QuarantineGitRunnerResult {
  readonly status: number | null;
  readonly stdout: string;
  readonly error?: Error;
}

export function classifyQuarantineChangedPaths(paths: readonly string[]): {
  readonly prodRuntimeFilesEdited: number;
  readonly sharedHelperFilesEdited: number;
  readonly legalFilesEdited: number;
} {
  let prodRuntimeFilesEdited = 0;
  let sharedHelperFilesEdited = 0;
  let legalFilesEdited = 0;
  for (const file of new Set(paths)) {
    if (
      /^apps\/web-platform\/(app|components|hooks|lib|server|infra)\//.test(file) ||
      /^apps\/web-platform\/proxy\.ts$/.test(file) ||
      /^(infra|\.github\/workflows)\//.test(file) ||
      file === "knowledge-base/operations/expenses.md" ||
      (/^apps\/web-platform\/test\/s[^/]+-spike\//.test(file) &&
        !file.startsWith("apps/web-platform/test/s9-warm-pool-luks-spike/"))
    ) {
      prodRuntimeFilesEdited += 1;
    } else if (/^apps\/web-platform\/test\/(helpers|approval)\//.test(file)) {
      sharedHelperFilesEdited += 1;
    } else if (/^(docs\/legal|knowledge-base\/legal|plugins\/soleur\/docs\/pages\/legal)\//.test(file)) {
      legalFilesEdited += 1;
    }
  }
  return { prodRuntimeFilesEdited, sharedHelperFilesEdited, legalFilesEdited };
}

/**
 * Measures live `S9-7` quarantine & offline CI metrics (committed + working-tree git diff
 * categories failing closed on git errors, `ADR-355` `status: proposed` frontmatter, and real
 * timed Vitest execution of `test/s9-warm-pool-luks-spike/`).
 */
export function measureS9QuarantineMetrics(
  appRoot: string,
  overrides?: {
    readonly gitRunner?: (args: readonly string[], cwd: string) => QuarantineGitRunnerResult;
    readonly vitestRunner?: (appRoot: string) => { readonly passed: boolean; readonly durationMs: number };
  },
): Omit<S9EvaluationInput["s9_7"], "teardown"> {
  const workspaceBase = path.dirname(path.dirname(appRoot));
  const minimalEnv = minimalHostEnv();

  let adr355RemainsProposed = false;
  const adrPath = path.join(
    workspaceBase,
    "knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md",
  );
  if (fs.existsSync(adrPath)) {
    const head = fs.readFileSync(adrPath, "utf8").slice(0, 1024);
    adr355RemainsProposed = /^status:\s*proposed\s*$/m.test(head);
  }

  const runGit =
    overrides?.gitRunner ??
    ((args: readonly string[], cwd: string): QuarantineGitRunnerResult => {
      const r = spawnSync("git", args, {
        cwd,
        encoding: "utf8",
        timeout: 10_000,
        env: minimalEnv,
      });
      return { status: r.status, stdout: r.stdout || "", error: r.error };
    });

  const diffRes = runGit(["diff", "--name-only", "origin/main...HEAD"], workspaceBase);
  const statusRes = runGit(["status", "--porcelain"], workspaceBase);

  let prodRuntimeFilesEdited = 0;
  let sharedHelperFilesEdited = 0;
  let legalFilesEdited = 0;

  if (diffRes.error || diffRes.status !== 0 || statusRes.error || statusRes.status !== 0) {
    // Fail closed when git diff/status cannot be verified.
    prodRuntimeFilesEdited = 1;
  } else {
    const committedPaths = diffRes.stdout
      .split("\n")
      .map((s) => s.trim())
      .filter((s) => s.length > 0);
    const workingTreePaths = statusRes.stdout
      .split("\n")
      .map((line) => line.slice(3).trim())
      .filter((s) => s.length > 0);
    const classified = classifyQuarantineChangedPaths([...committedPaths, ...workingTreePaths]);
    prodRuntimeFilesEdited = classified.prodRuntimeFilesEdited;
    sharedHelperFilesEdited = classified.sharedHelperFilesEdited;
    legalFilesEdited = classified.legalFilesEdited;
  }

  let offlineSuiteDurationMs: number;
  let boundaryGuardPassed: boolean;
  if (overrides?.vitestRunner) {
    const v = overrides.vitestRunner(appRoot);
    offlineSuiteDurationMs = round2(v.durationMs);
    boundaryGuardPassed = v.passed;
  } else {
    const vitestBin = path.join(appRoot, "node_modules", ".bin", "vitest");
    const t0 = performance.now();
    const vitestRes = spawnSync(
      vitestBin,
      ["run", "test/s9-warm-pool-luks-spike/", "--maxWorkers=1"],
      {
        cwd: appRoot,
        encoding: "utf8",
        timeout: 60_000,
        env: minimalHostEnv({
          NO_UPDATE_NOTIFIER: "1",
          npm_config_update_notifier: "false",
        }),
      },
    );
    offlineSuiteDurationMs = round2(performance.now() - t0);
    boundaryGuardPassed = vitestRes.status === 0;
  }

  return {
    prodRuntimeFilesEdited,
    sharedHelperFilesEdited,
    legalFilesEdited,
    boundaryGuardPassed,
    offlineSuiteDurationMs,
    incrementalSpendUsd: 0,
    adr355RemainsProposed,
  };
}

export function signalExitCode(sig: NodeJS.Signals): number {
  if (sig === "SIGINT") return 130;
  if (sig === "SIGTERM") return 143;
  return 128;
}

async function main(): Promise<void> {
  let cliArgs: ReturnType<typeof parseS9CliArgs>;
  try {
    cliArgs = parseS9CliArgs(process.argv.slice(2));
  } catch (err) {
    if (err instanceof S9CliHelpSignal) {
      process.stdout.write(`${S9_CLI_USAGE}\n`);
      process.exit(S9_EXIT_CODES.PASS);
    }
    process.stderr.write(`${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(S9_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  }

  let verifiedRunsc: ReturnType<typeof verifyInstalledRunscBinary>;
  try {
    verifiedRunsc = verifyInstalledRunscBinary({ binaryPath: cliArgs.runscPath });
  } catch (err) {
    if (err instanceof RunscPinVerificationError) {
      process.stderr.write(`RUNSC_PIN_ERROR[${err.code}]: ${err.message}\n`);
      process.exit(S9_EXIT_CODES.SUBSTRATE_UNAVAILABLE);
    }
    throw err;
  }

  let canonicalBenchDir: string;
  try {
    fs.mkdirSync(cliArgs.benchDir, { recursive: true, mode: 0o700 });
    canonicalBenchDir = fs.realpathSync(cliArgs.benchDir);
    assertBlockBackedFilesystem(canonicalBenchDir);
  } catch (err) {
    if (err instanceof NonBlockBackedStorageError) {
      process.stderr.write(`STORAGE_GUARD_ERROR: ${err.message}\n`);
      process.exit(S9_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
    }
    process.stderr.write(
      `BENCH_DIR_ERROR: ${err instanceof Error ? err.message : String(err)}\n`,
    );
    process.exit(S9_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  }

  const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
  const s9_7Measured = measureS9QuarantineMetrics(appRoot);

  const registry = new ActiveContainerRegistry();
  let scratchDirToClean: string | null = null;

  const onSignal = (sig: NodeJS.Signals): void => {
    registry.cleanupAll(verifiedRunsc.binaryPath);
    if (scratchDirToClean && fs.existsSync(scratchDirToClean)) {
      fs.rmSync(scratchDirToClean, { recursive: true, force: true });
    }
    process.stderr.write(`S9_SIGNAL_CLEANUP signal=${sig}\n`);
    process.exit(signalExitCode(sig));
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  let runResult: Awaited<ReturnType<typeof runS9LiveBenchmarks>>;
  try {
    runResult = await runS9LiveBenchmarks({
      verifiedRunsc,
      benchRootDir: canonicalBenchDir,
      runId: cliArgs.runId,
      registry,
      s9_7Measured,
      onScratchDirCreated: (dir) => {
        scratchDirToClean = dir;
      },
    });
  } catch (err) {
    await registry.cleanupAllAsync(verifiedRunsc.binaryPath);
    if (scratchDirToClean && fs.existsSync(scratchDirToClean)) {
      fs.rmSync(scratchDirToClean, { recursive: true, force: true });
    }
    if (err instanceof BunUnavailableError) {
      process.stderr.write(`BUN_SUBSTRATE_ERROR: ${err.message}\n`);
      process.exit(S9_EXIT_CODES.SUBSTRATE_UNAVAILABLE);
    }
    throw err;
  } finally {
    await registry.cleanupAllAsync(verifiedRunsc.binaryPath);
  }

  // Audit lingering runsc containers and UDS sockets BEFORE deleting scratchDir,
  // then delete scratchDir and verify 0 remaining scratch dirs and /proc PIDs.
  const preDeleteAudit = auditLingeringResources({
    runscPath: verifiedRunsc.binaryPath,
    runscStateRoot: runResult.runscStateRoot,
    scratchDir: runResult.scratchDir,
    socketDir: runResult.socketDir,
    checkProc: false,
  });
  if (fs.existsSync(runResult.scratchDir)) {
    fs.rmSync(runResult.scratchDir, { recursive: true, force: true });
  }
  scratchDirToClean = null;
  const postDeleteAudit = auditLingeringResources({
    runscPath: verifiedRunsc.binaryPath,
    runscStateRoot: runResult.runscStateRoot,
    scratchDir: runResult.scratchDir,
    socketDir: runResult.socketDir,
    checkProc: true,
  });
  const teardownAudit: S9EvaluationInput["s9_7"]["teardown"] = {
    lingeringContainers: preDeleteAudit.lingeringContainers,
    lingeringSockets: preDeleteAudit.lingeringSockets,
    lingeringScratchDirs: postDeleteAudit.lingeringScratchDirs,
    lingeringPids: postDeleteAudit.lingeringPids,
  };

  const finalInput: S9EvaluationInput = {
    ...runResult.evaluationInput,
    s9_7: {
      ...runResult.evaluationInput.s9_7,
      teardown: teardownAudit,
    },
  };

  const report = evaluateS9Results(finalInput);
  const { canonicalJson, sha256 } = serializeS9Report(report);

  if (cliArgs.outPath) {
    const resolvedOut = path.resolve(cliArgs.outPath);
    fs.mkdirSync(path.dirname(resolvedOut), { recursive: true });
    // Atomic O_NOFOLLOW write prevents following both existing and dangling symlinks.
    const fd = fs.openSync(
      resolvedOut,
      fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_TRUNC | fs.constants.O_NOFOLLOW,
      0o600,
    );
    try {
      fs.writeFileSync(fd, canonicalJson, { encoding: "utf8" });
    } finally {
      fs.closeSync(fd);
    }
  }
  process.stdout.write(canonicalJson);
  process.stderr.write(
    `S9_CONFORMANCE_VERDICT=${report.verdict} S9_CONFORMANCE_SHA256=${sha256} PASSED=${report.passedGates}/${report.evaluatedGates}\n`,
  );

  process.exit(
    report.verdict === "PASS" ? S9_EXIT_CODES.PASS : S9_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL,
  );
}

const isDirectEntry =
  process.argv[1] !== undefined &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);

if (isDirectEntry) {
  main().catch((err) => {
    process.stderr.write(`S9_FATAL: ${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(S9_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL);
  });
}
