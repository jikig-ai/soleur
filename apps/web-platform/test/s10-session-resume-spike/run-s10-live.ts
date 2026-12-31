/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Thin `$0.00` Live Runner CLI.
 *
 * Executes `runS10LiveSuite` on verified dm-crypt `ext4` with pinned rootless `runsc`,
 * enforces recursive `preDeleteAudit` + `postDeleteAudit` teardown verification
 * (`0/0/0/0`), writes the CLO-C2-redacted `s10.resume.v1` JSON atomically
 * (`O_NOFOLLOW`, mode `0o600`), writes canonical JSON exclusively to `stdout`,
 * and emits on `stderr`:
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
  hasErrnoCode,
  minimalHostEnv,
  NonBlockBackedStorageError,
  OciConfigValidationError,
  round2,
  RunscPinVerificationError,
  verifyInstalledRunscBinary,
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
  S10SubstrateUnavailableError,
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
    if (
      norm.startsWith("docs/legal/") ||
      norm.startsWith("knowledge-base/legal/") ||
      norm.startsWith("plugins/soleur/docs/pages/legal/")
    ) {
      legalFilesEdited += 1;
      continue;
    }
    if (
      norm.startsWith("apps/web-platform/test/helpers/") ||
      norm.startsWith("apps/web-platform/test/approval/")
    ) {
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

function countLingeringRunscPidsForRoots(rootDirs: readonly string[]): number {
  let count = 0;
  let entries: string[];
  try {
    entries = fs.readdirSync("/proc");
  } catch {
    // Fail closed if /proc cannot be audited
    return 1;
  }
  for (const entry of entries) {
    if (!/^\d+$/.test(entry)) continue;
    try {
      const cmdline = fs.readFileSync(`/proc/${entry}/cmdline`, "utf8");
      if (rootDirs.some((d) => d.length > 0 && cmdline.includes(d))) {
        count += 1;
      }
    } catch {
      // process exited while scanning /proc
    }
  }
  return count;
}

function writeReportAtomicNoFollow(outPath: string, content: string): void {
  const resolved = path.resolve(outPath);
  const parent = path.dirname(resolved);
  fs.mkdirSync(parent, { recursive: true, mode: 0o700 });
  const tmpPath = path.join(parent, `.s10-report-${randomUUID()}.tmp`);
  let renamed = false;
  try {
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
        throw new Error(`Refusing to overwrite symlink --out path: ${resolved}`);
      }
    } catch (err) {
      if (!hasErrnoCode(err, "ENOENT")) {
        throw err;
      }
    }
    fs.renameSync(tmpPath, resolved);
    renamed = true;
  } finally {
    if (!renamed) {
      fs.rmSync(tmpPath, { force: true });
    }
  }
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
  const workspaceRoot = path.resolve(appRoot, "..", "..");

  // Fail closed on git errors; resolve merge-base against origin/main first so
  // committed + staged + unstaged branch edits are audited without blaming unrelated
  // upstream commits merged to origin/main after this branch forked.
  const mergeBase = execFileSync("git", ["merge-base", "origin/main", "HEAD"], {
    cwd: workspaceRoot,
    encoding: "utf8",
    timeout: 10_000,
    env: minimalHostEnv(),
  }).trim();
  if (!mergeBase) {
    throw new Error("git merge-base origin/main HEAD returned empty output");
  }
  const trackedOut = execFileSync("git", ["diff", "--name-only", "--no-renames", mergeBase], {
    cwd: workspaceRoot,
    encoding: "utf8",
    timeout: 10_000,
    env: minimalHostEnv(),
  });
  const untrackedOut = execFileSync("git", ["ls-files", "--others", "--exclude-standard"], {
    cwd: workspaceRoot,
    encoding: "utf8",
    timeout: 10_000,
    env: minimalHostEnv(),
  });
  const changedPaths = Array.from(
    new Set([...trackedOut.split(/\r?\n/), ...untrackedOut.split(/\r?\n/)].filter(Boolean)),
  );

  const counts = classifyQuarantineChangedPaths(changedPaths);

  let adr355RemainsProposed = false;
  try {
    const adrDiskPath = path.join(
      workspaceRoot,
      "knowledge-base",
      "engineering",
      "architecture",
      "decisions",
      "ADR-355-tenant-sandboxed-executor-topology.md",
    );
    const adrText = fs.readFileSync(adrDiskPath, "utf8");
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

  let runscRootDir: string;
  try {
    const benchBase = path.resolve(cli.benchDir);
    fs.mkdirSync(benchBase, { recursive: true, mode: 0o700 });
    assertBlockBackedFilesystem(benchBase);
    runscRootDir = fs.mkdtempSync(path.join(benchBase, "s10-runsc-root-"));
    fs.chmodSync(runscRootDir, 0o700);
  } catch (err) {
    process.stderr.write(`${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(S10_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  }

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
    process.exit(sig === "SIGTERM" ? 143 : 130);
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  try {
    // Fail fast on substrate pin before spending 15-30s running offline Vitest
    verifyInstalledRunscBinary({ binaryPath: cli.runscPath });

    const quarantineProbe = probeQuarantineAndOfflineSuite();
    const artifacts = await runS10LiveSuite({
      runscPath: cli.runscPath,
      benchDir: cli.benchDir,
      runId: cli.runId,
      registry,
      offlineSuiteDurationMs: quarantineProbe.offlineSuiteDurationMs,
      onRunRootCreated: (dir) => {
        runRootDirToClean = dir;
      },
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

    // Pre-delete teardown audit (BEFORE rmSync, fail-closed on runsc list error)
    const preContainers = listRunscContainers(registry.runscPath, registry.rootDir, {
      failClosed: true,
    }).length;
    const preSockets = artifacts.socketDirs.reduce((sum, d) => sum + countSocketsRecursive(d), 0);

    // Unlink scratch directories
    fs.rmSync(artifacts.runRootDir, { recursive: true, force: true });
    runRootDirToClean = null;
    fs.rmSync(runscRootDir, { recursive: true, force: true });

    // Post-delete teardown audit (AFTER rmSync)
    const postContainers = fs.existsSync(registry.rootDir)
      ? listRunscContainers(registry.runscPath, registry.rootDir, { failClosed: true }).length
      : 0;
    const postSockets = artifacts.socketDirs.reduce((sum, d) => sum + countSocketsRecursive(d), 0);
    const lingeringScratchDirs =
      (fs.existsSync(artifacts.runRootDir) ? 1 : 0) + (fs.existsSync(runscRootDir) ? 1 : 0);
    const lingeringPids = countLingeringRunscPidsForRoots([runscRootDir, artifacts.runRootDir]);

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

    process.stderr.write(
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
    if (
      err instanceof RunscPinVerificationError ||
      err instanceof S10SubstrateUnavailableError
    ) {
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
  void main().catch((err: unknown) => {
    process.stderr.write(`${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(S10_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  });
}
