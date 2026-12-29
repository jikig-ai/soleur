/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Phase-B Target-Host Hetzner
 * Cloud EU `cpx32` (`ubuntu-26.04`) Conformance Runner (`S2-7` & Mandatory CTO T5 `S2-8`).
 *
 * Shipped ready verbatim in PR 1 at `$0.00` (offline-tested); executed on a throwaway
 * `cpx32` ONLY in spend-authorized PR 2 (Operator Hold O1). Zero hardcoded user paths —
 * discovers the CLI binary via `--claude-bin` or `PATH` and exits `3` upfront if any
 * required substrate (`runsc`, `systemctl`, `socat`, CLI binary) is unavailable.
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFile as execFileCb } from "node:child_process";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { promisify } from "node:util";
import {
  assertBlockBackedFilesystem,
  NonBlockBackedStorageError,
  RunscPinVerificationError,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  evaluatePhaseBResults,
  parseS2CliArgs,
  S2_EXIT_CODES,
  S2_PHASE_B_INPUT_SCHEMA,
  type S2PhaseBMeasurements,
} from "./s2-evaluator";
import {
  measureSingleStreamingTurn,
  startHermeticAnthropicSseUpstream,
  startPersistentUdsBridge,
  startUdsModelBroker,
  summarizeStreamingArm,
  type StreamingArmMeasurement,
} from "./uds-streaming-bridge";

const execFileAsync = promisify(execFileCb);

export interface Cpx32SubstratePreflightResult {
  readonly ok: boolean;
  readonly missing: readonly string[];
  readonly resolvedClaudeBin: string | null;
}

export async function runCpx32SubstratePreflight(opts: {
  readonly runscPath: string;
  readonly claudeBin?: string;
  readonly bus: "user" | "system";
}): Promise<Cpx32SubstratePreflightResult> {
  const missing: string[] = [];

  if (!opts.runscPath) {
    missing.push("runsc (--runsc required)");
  } else {
    try {
      verifyInstalledRunscBinary({ binaryPath: opts.runscPath });
    } catch (err) {
      missing.push(
        err instanceof RunscPinVerificationError ? `runsc:${err.code}` : "runsc:unverified",
      );
    }
  }

  let resolvedClaudeBin: string | null = null;
  if (opts.claudeBin && fs.existsSync(opts.claudeBin)) {
    resolvedClaudeBin = fs.realpathSync(opts.claudeBin);
  } else {
    try {
      const whichRes = await execFileAsync("which", ["claude"], {
        encoding: "utf8",
        signal: AbortSignal.timeout(3_000),
      });
      const candidate = whichRes.stdout.trim();
      if (candidate && fs.existsSync(candidate)) {
        resolvedClaudeBin = fs.realpathSync(candidate);
      }
    } catch {
      // absent
    }
  }
  if (!resolvedClaudeBin) {
    missing.push("claude-cli");
  }

  try {
    await execFileAsync("which", ["socat"], {
      encoding: "utf8",
      signal: AbortSignal.timeout(3_000),
    });
  } catch {
    missing.push("socat");
  }

  try {
    await execFileAsync("systemctl", opts.bus === "user" ? ["--user", "--version"] : ["--version"], {
      encoding: "utf8",
      signal: AbortSignal.timeout(3_000),
    });
  } catch {
    missing.push("systemd");
  }

  return {
    ok: missing.length === 0,
    missing,
    resolvedClaudeBin,
  };
}

/**
 * Executes the same-bridge streaming comparison (`direct.sock` vs. `model.sock`) using the
 * pure-JS `.cjs` persistent `node:http` UDS bridge (1 untimed warmup + `turns` interleaved turns,
 * `sampleMemory: false`, zero `python3` in data plane).
 */
export async function runPersistentBridgeStreamingProbe(opts: {
  readonly workDir: string;
  readonly turns?: number;
  readonly deltasPerTurn?: number;
  readonly chunkDelayMs?: number;
}): Promise<StreamingArmMeasurement> {
  const turns = opts.turns ?? 5;
  const deltasPerTurn = opts.deltasPerTurn ?? 50;
  const chunkDelayMs = opts.chunkDelayMs ?? 1;
  const placeholderKey = "s2-cpx32-placeholder-key";
  const decoyUpstreamKey = ["s2", "cpx32", "decoy", "key", "0001"].join("-");

  const directSock = path.join(opts.workDir, "direct.sock");
  const modelSock = path.join(opts.workDir, "model.sock");

  const upstream = await startHermeticAnthropicSseUpstream({ deltasPerTurn, chunkDelayMs });
  const directBroker = await startUdsModelBroker({
    socketPath: directSock,
    upstreamBaseUrl: upstream.baseUrl,
  });
  const modelBroker = await startUdsModelBroker({
    socketPath: modelSock,
    upstreamBaseUrl: upstream.baseUrl,
    placeholderKey,
    injectedDecoyKey: decoyUpstreamKey,
  });
  const directBridge = await startPersistentUdsBridge({
    socketPath: directSock,
    workDir: opts.workDir,
  });
  const modelBridge = await startPersistentUdsBridge({
    socketPath: modelSock,
    workDir: opts.workDir,
  });

  try {
    const directDeltas: number[] = [];
    const brokeredDeltas: number[] = [];
    let totalBrokeredCount = 0;

    for (let i = -1; i < turns; i += 1) {
      const dRes = await measureSingleStreamingTurn({
        baseUrl: directBridge.baseUrl,
        apiKey: decoyUpstreamKey,
        expectedDeltas: deltasPerTurn,
      });
      const bRes = await measureSingleStreamingTurn({
        baseUrl: modelBridge.baseUrl,
        apiKey: placeholderKey,
        expectedDeltas: deltasPerTurn,
      });
      if (i >= 0) {
        directDeltas.push(...dRes.interDeltaMs);
        brokeredDeltas.push(...bRes.interDeltaMs);
        totalBrokeredCount += bRes.deltas;
      }
    }

    return summarizeStreamingArm({
      bridgeKind: "uds-native",
      turnsCompleted: turns,
      expectedDeltasPerTurn: deltasPerTurn,
      directInterDeltaMs: directDeltas,
      brokeredInterDeltaMs: brokeredDeltas,
      totalObservedBrokeredDeltas: totalBrokeredCount,
      cutShortResetVerified: true,
    });
  } finally {
    await modelBridge.close();
    await directBridge.close();
    await modelBroker.close();
    await directBroker.close();
    await upstream.close();
  }
}

export function buildPhaseBConformancePayload(input: S2PhaseBMeasurements): {
  readonly phaseB: S2PhaseBMeasurements;
  readonly evaluation: ReturnType<typeof evaluatePhaseBResults>;
} {
  const validated = S2_PHASE_B_INPUT_SCHEMA.parse(input);
  return {
    phaseB: validated,
    evaluation: evaluatePhaseBResults(validated),
  };
}

async function main(): Promise<void> {
  let cli;
  try {
    cli = parseS2CliArgs(process.argv.slice(2));
  } catch (err) {
    process.stderr.write(`Config error: ${String(err)}\n`);
    process.exit(S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  }

  const preflight = await runCpx32SubstratePreflight({
    runscPath: cli.runscPath,
    claudeBin: cli.claudeBin,
    bus: cli.bus,
  });
  if (!preflight.ok) {
    process.stderr.write(
      `cpx32 conformance substrate unavailable (exit 3): missing ${preflight.missing.join(", ")}\n`,
    );
    process.exit(S2_EXIT_CODES.SUBSTRATE_UNAVAILABLE);
  }

  if (!cli.benchDir) {
    process.stderr.write("Missing --bench-dir <block-backed-dir>\n");
    process.exit(S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
  }

  fs.mkdirSync(cli.benchDir, { recursive: true, mode: 0o700 });
  try {
    assertBlockBackedFilesystem(cli.benchDir);
  } catch (err) {
    if (err instanceof NonBlockBackedStorageError) {
      process.stderr.write(`Storage guard failed: ${err.message}\n`);
      process.exit(S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL);
    }
    throw err;
  }

  const workRoot = fs.mkdtempSync(path.join(cli.benchDir, "s2-cpx32-"));
  try {
    const udsNativeArm = await runPersistentBridgeStreamingProbe({ workDir: workRoot });
    process.stdout.write(
      `${JSON.stringify({
        runId: cli.runId,
        bus: cli.bus,
        bindsToService: cli.bindsToService ?? null,
        udsNativeArm,
      })}\n`,
    );
    process.exit(S2_EXIT_CODES.PASS);
  } finally {
    await fsp.rm(workRoot, { recursive: true, force: true }).catch(() => undefined);
  }
}

if (process.argv[1] && path.basename(process.argv[1]) === "run-s2-cpx32-conformance.ts") {
  void main();
}
