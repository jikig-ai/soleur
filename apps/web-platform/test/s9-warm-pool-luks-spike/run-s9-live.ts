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
import {
  ActiveContainerRegistry,
  runS9LiveBenchmarks,
} from "./attach-candidates-bench";
import {
  assertBlockBackedFilesystem,
  buildS9RunscArgs,
  minimalHostEnv,
  NonBlockBackedStorageError,
  RunscPinVerificationError,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  evaluateS9Results,
  parseS9CliArgs,
  S9_EXIT_CODES,
  serializeS9Report,
  type S9EvaluationInput,
} from "./s9-evaluator";

function auditLingeringResources(opts: {
  readonly runscPath: string;
  readonly runscStateRoot: string;
  readonly scratchDir: string;
  readonly socketDir: string;
}): S9EvaluationInput["s9_7"]["teardown"] {
  const minimalEnv = minimalHostEnv();

  let lingeringContainers = 0;
  if (fs.existsSync(opts.runscStateRoot)) {
    const listRes = spawnSync(
      opts.runscPath,
      buildS9RunscArgs({
        rootDir: opts.runscStateRoot,
        subcommand: "list",
        subcommandArgs: ["--quiet"],
      }),
      { encoding: "utf8", timeout: 5_000, env: minimalEnv },
    );
    const lines = (listRes.stdout || "")
      .split("\n")
      .map((s) => s.trim())
      .filter((s) => s.length > 0);
    lingeringContainers = lines.length;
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
        // process exited during walk
      }
    }
  } catch {
    // non-Linux fallback
  }

  return {
    lingeringContainers,
    lingeringSockets,
    lingeringScratchDirs,
    lingeringPids,
  };
}

async function main(): Promise<void> {
  let cliArgs: ReturnType<typeof parseS9CliArgs>;
  try {
    cliArgs = parseS9CliArgs(process.argv.slice(2));
  } catch (err) {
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

  try {
    fs.mkdirSync(cliArgs.benchDir, { recursive: true, mode: 0o700 });
    assertBlockBackedFilesystem(cliArgs.benchDir);
  } catch (err) {
    if (err instanceof NonBlockBackedStorageError) {
      process.stderr.write(`STORAGE_GUARD_ERROR: ${err.message}\n`);
      process.exit(S9_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
    }
    throw err;
  }

  const registry = new ActiveContainerRegistry();
  let scratchDirToClean: string | null = null;

  const onSignal = (sig: NodeJS.Signals): void => {
    registry.cleanupAll(verifiedRunsc.binaryPath);
    if (scratchDirToClean && fs.existsSync(scratchDirToClean)) {
      fs.rmSync(scratchDirToClean, { recursive: true, force: true });
    }
    process.stderr.write(`S9_SIGNAL_CLEANUP signal=${sig}\n`);
    process.exit(128);
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  let runResult: Awaited<ReturnType<typeof runS9LiveBenchmarks>>;
  try {
    runResult = await runS9LiveBenchmarks({
      runscPath: verifiedRunsc.binaryPath,
      runscReleaseTag: verifiedRunsc.releaseTag,
      benchRootDir: path.resolve(cliArgs.benchDir),
      runId: cliArgs.runId,
      registry,
    });
    scratchDirToClean = runResult.scratchDir;
  } finally {
    registry.cleanupAll(verifiedRunsc.binaryPath);
  }

  // Audit lingering runsc containers and UDS sockets BEFORE deleting scratchDir,
  // then delete scratchDir and verify 0 remaining scratch dirs and /proc PIDs.
  const preDeleteAudit = auditLingeringResources({
    runscPath: verifiedRunsc.binaryPath,
    runscStateRoot: runResult.runscStateRoot,
    scratchDir: runResult.scratchDir,
    socketDir: runResult.socketDir,
  });
  if (fs.existsSync(runResult.scratchDir)) {
    fs.rmSync(runResult.scratchDir, { recursive: true, force: true });
  }
  const postDeleteAudit = auditLingeringResources({
    runscPath: verifiedRunsc.binaryPath,
    runscStateRoot: runResult.runscStateRoot,
    scratchDir: runResult.scratchDir,
    socketDir: runResult.socketDir,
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
    fs.mkdirSync(path.dirname(path.resolve(cliArgs.outPath)), { recursive: true });
    fs.writeFileSync(cliArgs.outPath, canonicalJson, { mode: 0o600 });
  }
  process.stdout.write(canonicalJson);
  process.stderr.write(
    `S9_CONFORMANCE_VERDICT=${report.verdict} S9_CONFORMANCE_SHA256=${sha256} PASSED=${report.passedGates}/${report.evaluatedGates}\n`,
  );

  process.exit(
    report.verdict === "PASS" ? S9_EXIT_CODES.PASS : S9_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL,
  );
}

main().catch((err) => {
  process.stderr.write(`S9_FATAL: ${err instanceof Error ? err.message : String(err)}\n`);
  process.exit(S9_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL);
});
