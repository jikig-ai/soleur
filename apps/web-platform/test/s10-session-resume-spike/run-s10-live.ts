/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Thin `$0.00` Live Runner CLI.
 *
 * Executes `runS10LiveSuite` on verified dm-crypt `ext4` with pinned rootless `runsc`,
 * enforces recursive `preDeleteAudit` + `postDeleteAudit` teardown verification
 * (`0/0/0/0`), writes the CLO-C2-redacted `s10.resume.v1` JSON atomically
 * (`O_NOFOLLOW`, mode `0o600`), and emits:
 *   `S10_CONFORMANCE_VERDICT=<PASS|FAIL> S10_CONFORMANCE_SHA256=<64-hex> PASSED=<n>/7`
 *
 * Exit codes:
 *   0 = PASS
 *   1 = CRITERIA_OR_VACUITY_FAIL
 *   2 = CONFIG_OR_STORAGE_GUARD_FAIL
 *   3 = SUBSTRATE_UNAVAILABLE
 */
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import {
  assertBlockBackedFilesystem,
  minimalHostEnv,
  NonBlockBackedStorageError,
  OciConfigValidationError,
  round2,
  RunscPinVerificationError,
} from "./runsc-pin";
import {
  evaluateS10Results,
  S10_EXIT_CODES,
  S10_RUN_ID_RE,
  serializeS10Report,
} from "./s10-evaluator";
import {
  forceKillAndDeleteContainer,
  listRunscContainers,
  runS10LiveSuite,
  type ActiveContainerRegistry,
} from "./session-resume-bench";

export class S10CliHelpSignal extends Error {
  constructor() {
    super("S10 CLI help requested");
    this.name = "S10CliHelpSignal";
  }
}

export interface ParsedS10CliArgs {
  readonly runscPath: string;
  readonly benchDir: string;
  readonly runId: string;
  readonly outPath: string | null;
}

export const S10_CLI_USAGE = [
  "Usage: ./node_modules/.bin/tsx test/s10-session-resume-spike/run-s10-live.ts \\",
  "  --runsc <path/to/runsc> --bench-dir <block-backed-ext4-dir> [--run-id <id>] [--out <report.json>]",
  "",
  "Exit codes: 0=PASS, 1=CRITERIA_OR_VACUITY_FAIL, 2=CONFIG_OR_STORAGE_GUARD_FAIL, 3=SUBSTRATE_UNAVAILABLE",
].join("\n");

export function parseS10CliArgs(argv: readonly string[]): ParsedS10CliArgs {
  let runscPath = "";
  let benchDir = "";
  let runId = "s10-local-ext4";
  let outPath: string | null = null;

  for (let i = 0; i < argv.length; i += 1) {
    const raw = argv[i];
    if (raw === "--help" || raw === "-h") {
      throw new S10CliHelpSignal();
    }
    let flag = raw;
    let inlineVal: string | undefined;
    const eqIdx = raw.indexOf("=");
    if (raw.startsWith("--") && eqIdx > 2) {
      flag = raw.slice(0, eqIdx);
      inlineVal = raw.slice(eqIdx + 1);
    }

    const takeValue = (): string => {
      if (inlineVal !== undefined) {
        if (inlineVal.length === 0) {
          throw new Error(`Empty value for CLI argument: ${flag}`);
        }
        return inlineVal;
      }
      const next = argv[i + 1];
      if (!next || next.startsWith("--")) {
        throw new Error(`Missing value for CLI argument: ${flag}`);
      }
      i += 1;
      return next;
    };

    if (flag === "--runsc") {
      runscPath = takeValue();
    } else if (flag === "--bench-dir") {
      benchDir = takeValue();
    } else if (flag === "--run-id") {
      runId = takeValue();
    } else if (flag === "--out") {
      outPath = takeValue();
    } else {
      throw new Error(`Unknown or incomplete CLI argument: ${raw}`);
    }
  }

  if (!runscPath) {
    throw new Error("Missing required --runsc <path> argument");
  }
  if (!benchDir) {
    throw new Error("Missing required --bench-dir <block-backed-dir> argument");
  }
  if (!S10_RUN_ID_RE.test(runId)) {
    throw new Error(`Invalid --run-id '${runId}' (must match ${S10_RUN_ID_RE.source})`);
  }
  return { runscPath, benchDir, runId, outPath };
}

export function classifyQuarantineChangedPaths(paths: readonly string[]): {
  readonly prodRuntimeFilesEdited: number;
  readonly realSdkCensusFileEdited: number;
  readonly otherSharedHelperFilesEdited: number;
  readonly legalFilesEdited: number;
} {
  let prodRuntimeFilesEdited = 0;
  let realSdkCensusFileEdited = 0;
  let otherSharedHelperFilesEdited = 0;
  let legalFilesEdited = 0;

  for (const p of paths) {
    const norm = p.trim();
    if (!norm) continue;
    if (norm === "apps/web-platform/test/helpers/real-sdk-files.ts") {
      realSdkCensusFileEdited += 1;
      continue;
    }
    if (
      norm.startsWith("apps/web-platform/test/s10-session-resume-spike/") ||
      norm === "knowledge-base/project/s10-session-resume-results.md" ||
      norm === "knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md" ||
      norm.startsWith("knowledge-base/project/plans/") ||
      norm.startsWith("knowledge-base/project/specs/")
    ) {
      continue;
    }
    if (norm.startsWith("docs/legal/") || norm.startsWith("knowledge-base/legal/")) {
      legalFilesEdited += 1;
      continue;
    }
    if (norm.startsWith("apps/web-platform/test/helpers/")) {
      otherSharedHelperFilesEdited += 1;
      continue;
    }
    prodRuntimeFilesEdited += 1;
  }

  return {
    prodRuntimeFilesEdited,
    realSdkCensusFileEdited,
    otherSharedHelperFilesEdited,
    legalFilesEdited,
  };
}

function countSocketsRecursive(dirPath: string): number {
  if (!fs.existsSync(dirPath)) return 0;
  let count = 0;
  for (const entry of fs.readdirSync(dirPath, { withFileTypes: true })) {
    const full = path.join(dirPath, entry.name);
    if (entry.isSocket()) {
      count += 1;
    } else if (entry.isDirectory()) {
      count += countSocketsRecursive(full);
    }
  }
  return count;
}

function countLingeringRunscPidsForRoot(rootDir: string): number {
  let count = 0;
  try {
    for (const entry of fs.readdirSync("/proc")) {
      if (!/^\d+$/.test(entry)) continue;
      try {
        const cmdline = fs.readFileSync(`/proc/${entry}/cmdline`, "utf8");
        if (cmdline.includes(rootDir)) {
          count += 1;
        }
      } catch {
        // process exited while scanning /proc
      }
    }
  } catch {
    // /proc unavailable
  }
  return count;
}

function writeReportAtomicNoFollow(outPath: string, content: string): void {
  const resolved = path.resolve(outPath);
  const parent = path.dirname(resolved);
  fs.mkdirSync(parent, { recursive: true, mode: 0o700 });
  const tmpPath = path.join(parent, `.s10-report-${randomUUID()}.tmp`);
  const fd = fs.openSync(
    tmpPath,
    fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_EXCL | fs.constants.O_NOFOLLOW,
    0o600,
  );
  try {
    fs.writeFileSync(fd, content, "utf8");
  } finally {
    fs.closeSync(fd);
  }
  try {
    const existing = fs.lstatSync(resolved);
    if (existing.isSymbolicLink()) {
      fs.rmSync(tmpPath, { force: true });
      throw new Error(`Refusing to overwrite symlink --out path: ${resolved}`);
    }
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "ENOENT") {
      fs.rmSync(tmpPath, { force: true });
      throw err;
    }
  }
  fs.renameSync(tmpPath, resolved);
}

function probeQuarantineAndOfflineSuite(): {
  readonly prodRuntimeFilesEdited: number;
  readonly realSdkCensusFileEdited: number;
  readonly otherSharedHelperFilesEdited: number;
  readonly legalFilesEdited: number;
  readonly boundaryGuardPassed: boolean;
  readonly adr355RemainsProposed: boolean;
  readonly offlineSuiteDurationMs: number;
} {
  const thisDir = path.dirname(fileURLToPath(import.meta.url));
  const appRoot = path.resolve(thisDir, "..", "..");

  let changedPaths: string[] = [];
  try {
    const out = execFileSync("git", ["diff", "--name-only", "origin/main...HEAD"], {
      cwd: appRoot,
      encoding: "utf8",
      timeout: 10_000,
      env: minimalHostEnv(),
    });
    const untracked = execFileSync("git", ["ls-files", "--others", "--exclude-standard"], {
      cwd: appRoot,
      encoding: "utf8",
      timeout: 10_000,
      env: minimalHostEnv(),
    });
    changedPaths = [...out.split(/\r?\n/), ...untracked.split(/\r?\n/)].filter(Boolean);
  } catch {
    changedPaths = [];
  }

  const counts = classifyQuarantineChangedPaths(changedPaths);

  let adr355RemainsProposed = false;
  try {
    const adrText = execFileSync(
      "git",
      ["show", "HEAD:knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md"],
      { cwd: appRoot, encoding: "utf8", timeout: 10_000, env: minimalHostEnv() },
    );
    adr355RemainsProposed = /^status:\s*proposed\s*$/m.test(adrText.slice(0, 600));
  } catch {
    adr355RemainsProposed = false;
  }

  const vitestStart = performance.now();
  let boundaryGuardPassed = false;
  try {
    execFileSync(
      path.join(appRoot, "node_modules", ".bin", "vitest"),
      ["run", "test/s10-session-resume-spike/"],
      { cwd: appRoot, stdio: "pipe", timeout: 30_000, env: minimalHostEnv() },
    );
    boundaryGuardPassed = true;
  } catch {
    boundaryGuardPassed = false;
  }
  const offlineSuiteDurationMs = round2(performance.now() - vitestStart);

  return {
    ...counts,
    boundaryGuardPassed,
    adr355RemainsProposed,
    offlineSuiteDurationMs,
  };
}

async function main(): Promise<void> {
  let cli: ParsedS10CliArgs;
  try {
    cli = parseS10CliArgs(process.argv.slice(2));
  } catch (err) {
    if (err instanceof S10CliHelpSignal) {
      process.stdout.write(`${S10_CLI_USAGE}\n`);
      process.exit(0);
    }
    process.stderr.write(`${err instanceof Error ? err.message : String(err)}\n${S10_CLI_USAGE}\n`);
    process.exit(S10_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  }

  const benchBase = path.resolve(cli.benchDir);
  fs.mkdirSync(benchBase, { recursive: true, mode: 0o700 });
  try {
    assertBlockBackedFilesystem(benchBase);
  } catch (err) {
    process.stderr.write(`${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(S10_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  }

  const runscRootDir = fs.mkdtempSync(path.join(benchBase, "s10-runsc-root-"));
  fs.chmodSync(runscRootDir, 0o700);
  const registry: ActiveContainerRegistry = {
    runscPath: path.resolve(cli.runscPath),
    rootDir: runscRootDir,
    activeIds: new Set<string>(),
  };

  let runRootDirToClean: string | null = null;
  const cleanupActive = (): void => {
    for (const cid of [...registry.activeIds]) {
      forceKillAndDeleteContainer(registry.runscPath, registry.rootDir, cid);
      registry.activeIds.delete(cid);
    }
  };
  const onSignal = (sig: NodeJS.Signals): void => {
    cleanupActive();
    if (runRootDirToClean) {
      fs.rmSync(runRootDirToClean, { recursive: true, force: true });
    }
    fs.rmSync(runscRootDir, { recursive: true, force: true });
    process.stderr.write(`S10 live runner terminated by ${sig}; cleaned up active sandboxes.\n`);
    process.exit(130);
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  try {
    const quarantineProbe = probeQuarantineAndOfflineSuite();
    const artifacts = await runS10LiveSuite({
      runscPath: cli.runscPath,
      benchDir: cli.benchDir,
      runId: cli.runId,
      registry,
      offlineSuiteDurationMs: quarantineProbe.offlineSuiteDurationMs,
      quarantineCheck: {
        prodRuntimeFilesEdited: quarantineProbe.prodRuntimeFilesEdited,
        realSdkCensusFileEdited: quarantineProbe.realSdkCensusFileEdited,
        otherSharedHelperFilesEdited: quarantineProbe.otherSharedHelperFilesEdited,
        legalFilesEdited: quarantineProbe.legalFilesEdited,
        boundaryGuardPassed: quarantineProbe.boundaryGuardPassed,
        adr355RemainsProposed: quarantineProbe.adr355RemainsProposed,
      },
    });
    runRootDirToClean = artifacts.runRootDir;

    // Pre-delete teardown audit (BEFORE rmSync)
    const preContainers = listRunscContainers(registry.runscPath, registry.rootDir).length;
    const preSockets = artifacts.socketDirs.reduce((sum, d) => sum + countSocketsRecursive(d), 0);

    // Unlink scratch directories
    fs.rmSync(artifacts.runRootDir, { recursive: true, force: true });
    runRootDirToClean = null;
    fs.rmSync(runscRootDir, { recursive: true, force: true });

    // Post-delete teardown audit (AFTER rmSync)
    const postContainers = listRunscContainers(registry.runscPath, registry.rootDir).length;
    const postSockets = artifacts.socketDirs.reduce((sum, d) => sum + countSocketsRecursive(d), 0);
    const lingeringScratchDirs =
      (fs.existsSync(artifacts.runRootDir) ? 1 : 0) + (fs.existsSync(runscRootDir) ? 1 : 0);
    const lingeringPids = countLingeringRunscPidsForRoot(runscRootDir);

    const finalInput = {
      ...artifacts.input,
      s10_7: {
        ...artifacts.input.s10_7,
        teardown: {
          lingeringContainers: Math.max(preContainers, postContainers),
          lingeringSockets: Math.max(preSockets, postSockets),
          lingeringScratchDirs,
          lingeringPids,
        },
      },
    };

    const evaluated = evaluateS10Results(finalInput);
    const { canonicalJson, sha256 } = serializeS10Report(evaluated);

    if (cli.outPath) {
      writeReportAtomicNoFollow(cli.outPath, canonicalJson);
    }

    process.stdout.write(
      `S10_CONFORMANCE_VERDICT=${evaluated.verdict} S10_CONFORMANCE_SHA256=${sha256} PASSED=${evaluated.passedGates}/${evaluated.evaluatedGates} LOADAVG=${artifacts.hostLoadAvgBefore}->${artifacts.hostLoadAvgAfter} MOCK_HITS=${artifacts.mockHitsTotal}\n`,
    );
    process.stdout.write(canonicalJson);

    process.exit(
      evaluated.verdict === "PASS" ? S10_EXIT_CODES.PASS : S10_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL,
    );
  } catch (err) {
    cleanupActive();
    if (runRootDirToClean) {
      fs.rmSync(runRootDirToClean, { recursive: true, force: true });
    }
    fs.rmSync(runscRootDir, { recursive: true, force: true });
    process.stderr.write(`${err instanceof Error ? err.message : String(err)}\n`);
    if (
      err instanceof NonBlockBackedStorageError ||
      err instanceof OciConfigValidationError
    ) {
      process.exit(S10_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
    }
    if (err instanceof RunscPinVerificationError) {
      process.exit(S10_EXIT_CODES.SUBSTRATE_UNAVAILABLE);
    }
    process.exit(S10_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL);
  } finally {
    process.removeListener("SIGINT", onSignal);
    process.removeListener("SIGTERM", onSignal);
  }
}

const isMain =
  typeof process.argv[1] === "string" &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  void main();
}
