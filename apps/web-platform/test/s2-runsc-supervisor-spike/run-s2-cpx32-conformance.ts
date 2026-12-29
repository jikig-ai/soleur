/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Phase-B Substrate Preflight &
 * Persistent UDS-Native Streaming-Bridge Conformance Probe (CTO Ruling T4 / Fork B Option B1).
 *
 * Scope in PR 1 ($0.00):
 *   - Verifies target-host substrate availability (`runsc` pinned SHA-256 + `gvisor_sentry`,
 *     executable `claude` CLI binary on `PATH` or `--claude-bin`, executable `socat`, and live
 *     `systemctl [--user] show-environment` bus connectivity), exiting `3` if absent.
 *   - Executes the hermetic `uds-native` persistent pure-JS `.cjs` `node:http` streaming-bridge
 *     probe (`direct.sock` vs. `model.sock`, 1 warmup + N interleaved turns, `sampleMemory: false`)
 *     including a real `x-s2-cut-short-after` TCP `RST` fidelity check and broker swap assertion.
 *   - Emits closed-schema, CLO C2-redacted canonical JSON (`s2.phase-b-bridge-probe.v1`) +
 *     `S2_CONFORMANCE_SHA256=<hex>`, honoring `--out` and failing closed (`exit 1`) on breach.
 *
 * Full `S2-7` (`--bus=system` `BindsTo=` + `S1a-2/6/8`) and `S2-8` (`socat` vs. `uds-native`
 * inside `runsc --network=none --host-uds=open`) live orchestration lands in spend-authorized PR 2
 * alongside the zero-SSH Hetzner `cpx32` Terraform root and CI workflow (Operator Hold O1).
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFile as execFileCb } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { promisify } from "node:util";
import { z } from "zod/v4";
import {
  assertBlockBackedFilesystem,
  NonBlockBackedStorageError,
  RunscPinVerificationError,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import {
  assertNoPiiOrSecretsRecursive,
  evaluatePhaseBResults,
  parseS2CliArgs,
  S2_8_BRIDGE_ARM_SCHEMA,
  S2_EXIT_CODES,
  S2_PHASE_B_INPUT_SCHEMA,
  S2_THRESHOLDS,
  stringifyCanonicalJson,
  type S2PhaseBMeasurements,
} from "./s2-evaluator";
import {
  measureSingleStreamingTurn,
  startHermeticAnthropicSseUpstream,
  startPersistentUdsBridge,
  startUdsModelBroker,
  summarizeStreamingArm,
  verifyBridgeCutShortReset,
  type StreamingArmMeasurement,
} from "./uds-streaming-bridge";

const execFileAsync = promisify(execFileCb);

export const S2_BRIDGE_PROBE_SCHEMA_VERSION = "s2.phase-b-bridge-probe.v1" as const;

export const S2_BRIDGE_PROBE_REPORT_SCHEMA = z
  .strictObject({
    schemaVersion: z.literal(S2_BRIDGE_PROBE_SCHEMA_VERSION),
    runId: z.string().regex(/^[a-zA-Z0-9._-]{3,80}$/),
    recordedAtUtc: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/),
    bus: z.enum(["user", "system"]),
    bindsToService: z.string().min(1).max(128).nullable(),
    claudeBinPresent: z.boolean(),
    brokerSwapsVerified: z.boolean(),
    passed: z.boolean(),
    failureReasons: z.array(z.string().min(1).max(256)),
    udsNativeArm: S2_8_BRIDGE_ARM_SCHEMA.extend({ bridgeKind: z.literal("uds-native") }),
  })
  .superRefine((val, ctx) => {
    if (val.passed !== (val.failureReasons.length === 0)) {
      ctx.addIssue({
        code: "custom",
        path: ["passed"],
        message: "passed must equal (failureReasons.length === 0)",
      });
    }
    if (
      val.passed &&
      (!val.brokerSwapsVerified ||
        val.udsNativeArm.turnsCompleted < 1 ||
        val.udsNativeArm.totalDeltas < 1 ||
        val.udsNativeArm.droppedDeltas !== 0 ||
        !val.udsNativeArm.cutShortResetVerified ||
        val.udsNativeArm.sampleMemory !== false ||
        val.udsNativeArm.p50Ms > S2_THRESHOLDS.s2_8.maxP50Ms ||
        val.udsNativeArm.incP95Ms > S2_THRESHOLDS.s2_8.maxBrokerHopIncP95Ms ||
        val.udsNativeArm.brokeredP95Ms > S2_THRESHOLDS.s2_8.maxTotalBrokeredP95Ms)
    ) {
      ctx.addIssue({
        code: "custom",
        path: ["passed"],
        message:
          "passed=true requires brokerSwapsVerified, >=1 turn/delta, 0 droppedDeltas, cutShortResetVerified, sampleMemory=false, and S2-8 latency bounds",
      });
    }
  });

export type S2BridgeProbeReport = z.infer<typeof S2_BRIDGE_PROBE_REPORT_SCHEMA>;

export interface Cpx32SubstratePreflightResult {
  readonly ok: boolean;
  readonly missing: readonly string[];
  readonly resolvedClaudeBin: string | null;
}

export interface Cpx32PreflightDeps {
  readonly verifyRunsc?: typeof verifyInstalledRunscBinary;
  readonly checkExecutable?: (candidate: string) => boolean;
  readonly resolveRealpath?: (candidate: string) => string;
  readonly pathEnv?: string;
  readonly checkSystemdBus?: (bus: "user" | "system") => Promise<boolean>;
}

function defaultIsExecutableFile(candidate: string): boolean {
  try {
    const st = fs.statSync(candidate);
    if (!st.isFile()) return false;
    fs.accessSync(candidate, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

function findExecutableOnPath(
  name: string,
  pathEnv: string,
  checkExecutable: (candidate: string) => boolean,
): string | null {
  for (const dir of pathEnv.split(path.delimiter)) {
    if (!dir) continue;
    const candidate = path.join(dir, name);
    if (checkExecutable(candidate)) {
      return candidate;
    }
  }
  return null;
}

async function defaultCheckSystemdBus(bus: "user" | "system"): Promise<boolean> {
  try {
    await execFileAsync(
      "systemctl",
      bus === "user" ? ["--user", "show-environment"] : ["show-environment"],
      {
        encoding: "utf8",
        signal: AbortSignal.timeout(3_000),
      },
    );
    return true;
  } catch {
    return false;
  }
}

export async function runCpx32SubstratePreflight(
  opts: {
    readonly runscPath: string;
    readonly claudeBin?: string;
    readonly bus: "user" | "system";
  },
  deps?: Cpx32PreflightDeps,
): Promise<Cpx32SubstratePreflightResult> {
  const verifyRunsc = deps?.verifyRunsc ?? verifyInstalledRunscBinary;
  const checkExec = deps?.checkExecutable ?? defaultIsExecutableFile;
  const realpathFn = deps?.resolveRealpath ?? ((p: string) => fs.realpathSync(p));
  const pathEnv = deps?.pathEnv ?? process.env.PATH ?? "/usr/local/bin:/usr/bin:/bin";
  const checkSystemd = deps?.checkSystemdBus ?? defaultCheckSystemdBus;

  const missing: string[] = [];

  if (!opts.runscPath) {
    missing.push("runsc (--runsc required)");
  } else {
    try {
      verifyRunsc({ binaryPath: opts.runscPath });
    } catch (err) {
      missing.push(
        err instanceof RunscPinVerificationError ? `runsc:${err.code}` : "runsc:unverified",
      );
    }
  }

  let resolvedClaudeBin: string | null = null;
  if (opts.claudeBin) {
    if (checkExec(opts.claudeBin)) {
      try {
        resolvedClaudeBin = realpathFn(opts.claudeBin);
      } catch {
        resolvedClaudeBin = null;
      }
    }
  } else {
    const found = findExecutableOnPath("claude", pathEnv, checkExec);
    if (found) {
      try {
        resolvedClaudeBin = realpathFn(found);
      } catch {
        resolvedClaudeBin = null;
      }
    }
  }
  if (!resolvedClaudeBin) {
    missing.push("claude-cli");
  }

  const socatBin = findExecutableOnPath("socat", pathEnv, checkExec);
  if (!socatBin) {
    missing.push("socat");
  }

  const systemdOk = await checkSystemd(opts.bus);
  if (!systemdOk) {
    missing.push(`systemd-${opts.bus}-bus`);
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
 * `sampleMemory: false`, zero `python3` in data plane) plus a real `x-s2-cut-short-after`
 * TCP `RST` fidelity probe and broker credential-swap verification.
 */
export async function runPersistentBridgeStreamingProbe(opts: {
  readonly workDir: string;
  readonly turns?: number;
  readonly deltasPerTurn?: number;
  readonly chunkDelayMs?: number;
}): Promise<{
  readonly measurement: StreamingArmMeasurement & { readonly bridgeKind: "uds-native" };
  readonly brokerSwapsVerified: boolean;
}> {
  const turns = opts.turns ?? 5;
  const deltasPerTurn = opts.deltasPerTurn ?? 50;
  const chunkDelayMs = opts.chunkDelayMs ?? 1;
  const placeholderKey = "s2-cpx32-placeholder-key";
  const decoyUpstreamKey = ["s2", "cpx32", "decoy", "key", "0001"].join("-");

  fs.mkdirSync(opts.workDir, { recursive: true, mode: 0o700 });
  fs.chmodSync(opts.workDir, 0o700);
  const directSock = path.join(opts.workDir, "direct.sock");
  const modelSock = path.join(opts.workDir, "model.sock");

  let upstream: Awaited<ReturnType<typeof startHermeticAnthropicSseUpstream>> | null = null;
  let directBroker: Awaited<ReturnType<typeof startUdsModelBroker>> | null = null;
  let modelBroker: Awaited<ReturnType<typeof startUdsModelBroker>> | null = null;
  let directBridge: Awaited<ReturnType<typeof startPersistentUdsBridge>> | null = null;
  let modelBridge: Awaited<ReturnType<typeof startPersistentUdsBridge>> | null = null;

  try {
    upstream = await startHermeticAnthropicSseUpstream({ deltasPerTurn, chunkDelayMs });
    directBroker = await startUdsModelBroker({
      socketPath: directSock,
      upstreamBaseUrl: upstream.baseUrl,
    });
    modelBroker = await startUdsModelBroker({
      socketPath: modelSock,
      upstreamBaseUrl: upstream.baseUrl,
      placeholderKey,
      injectedDecoyKey: decoyUpstreamKey,
    });
    directBridge = await startPersistentUdsBridge({
      socketPath: directSock,
      workDir: opts.workDir,
    });
    modelBridge = await startPersistentUdsBridge({
      socketPath: modelSock,
      workDir: opts.workDir,
    });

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

    const cutShort = await verifyBridgeCutShortReset({
      baseUrl: modelBridge.baseUrl,
      apiKey: placeholderKey,
      cutShortAfter: 3,
    });

    // 1 warmup + `turns` timed + 1 cut-short request through modelBroker; upstream never sees placeholderKey.
    const expectedSwaps = turns + 2;
    const brokerSwapsVerified =
      modelBroker.swapsPerformed() === expectedSwaps &&
      upstream.observedApiKeys.every((k) => k === decoyUpstreamKey);

    const summary = summarizeStreamingArm({
      bridgeKind: "uds-native",
      turnsCompleted: turns,
      expectedDeltasPerTurn: deltasPerTurn,
      directInterDeltaMs: directDeltas,
      brokeredInterDeltaMs: brokeredDeltas,
      totalObservedBrokeredDeltas: totalBrokeredCount,
      cutShortResetVerified: cutShort.verified,
    });

    return {
      measurement: { ...summary, bridgeKind: "uds-native" },
      brokerSwapsVerified,
    };
  } finally {
    await Promise.allSettled([
      modelBridge ? modelBridge.close() : Promise.resolve(),
      directBridge ? directBridge.close() : Promise.resolve(),
      modelBroker ? modelBroker.close() : Promise.resolve(),
      directBroker ? directBroker.close() : Promise.resolve(),
      upstream ? upstream.close() : Promise.resolve(),
    ]);
  }
}

export function serializeBridgeProbeReport(report: S2BridgeProbeReport): {
  readonly canonicalJson: string;
  readonly sha256: string;
} {
  const parsed = S2_BRIDGE_PROBE_REPORT_SCHEMA.parse(report);
  assertNoPiiOrSecretsRecursive(parsed, "$");
  const canonicalJson = stringifyCanonicalJson(parsed);
  const sha256 = createHash("sha256").update(canonicalJson, "utf8").digest("hex");
  return { canonicalJson, sha256 };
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

async function main(): Promise<number> {
  let cli;
  try {
    cli = parseS2CliArgs(process.argv.slice(2));
  } catch (err) {
    process.stderr.write(`Config error: ${String(err)}\n`);
    return S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL;
  }

  if (!cli.runscPath || !cli.benchDir) {
    process.stderr.write(
      "Usage: run-s2-cpx32-conformance.ts --runsc <path> --bench-dir <block-backed-dir> [--run-id <id>] [--bus user|system] [--binds-to-service <unit>] [--claude-bin <path>] [--out <file>]\n",
    );
    return S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL;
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
    return S2_EXIT_CODES.SUBSTRATE_UNAVAILABLE;
  }

  fs.mkdirSync(cli.benchDir, { recursive: true, mode: 0o700 });
  try {
    assertBlockBackedFilesystem(cli.benchDir);
  } catch (err) {
    if (err instanceof NonBlockBackedStorageError) {
      process.stderr.write(`Storage guard failed: ${err.message}\n`);
      return S2_EXIT_CODES.CONFIG_OR_STORAGE_GUARD_FAIL;
    }
    throw err;
  }

  const workRoot = fs.mkdtempSync(path.join(cli.benchDir, "s2-cpx32-"));
  let signalExitCode: number | null = null;
  const onSignal = (sig: NodeJS.Signals): void => {
    signalExitCode = sig === "SIGTERM" ? 143 : 130;
    process.exitCode = signalExitCode;
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  try {
    const { measurement, brokerSwapsVerified } = await runPersistentBridgeStreamingProbe({
      workDir: workRoot,
    });
    if (signalExitCode !== null) {
      return signalExitCode;
    }
    const failureReasons: string[] = [];
    if (!brokerSwapsVerified) failureReasons.push("broker credential swap verification failed");
    if (measurement.droppedDeltas !== 0) {
      failureReasons.push(`droppedDeltas=${measurement.droppedDeltas} != 0`);
    }
    if (!measurement.cutShortResetVerified) {
      failureReasons.push("CUT_SHORT TCP RST fidelity not verified");
    }
    if (measurement.p50Ms > S2_THRESHOLDS.s2_8.maxP50Ms) {
      failureReasons.push(`p50Ms=${measurement.p50Ms.toFixed(2)} > ${S2_THRESHOLDS.s2_8.maxP50Ms}`);
    }
    if (measurement.incP95Ms > S2_THRESHOLDS.s2_8.maxBrokerHopIncP95Ms) {
      failureReasons.push(
        `incP95Ms=${measurement.incP95Ms.toFixed(2)} > ${S2_THRESHOLDS.s2_8.maxBrokerHopIncP95Ms}`,
      );
    }
    if (measurement.brokeredP95Ms > S2_THRESHOLDS.s2_8.maxTotalBrokeredP95Ms) {
      failureReasons.push(
        `brokeredP95Ms=${measurement.brokeredP95Ms.toFixed(2)} > ${S2_THRESHOLDS.s2_8.maxTotalBrokeredP95Ms}`,
      );
    }

    const report: S2BridgeProbeReport = {
      schemaVersion: S2_BRIDGE_PROBE_SCHEMA_VERSION,
      runId: cli.runId,
      recordedAtUtc: new Date().toISOString(),
      bus: cli.bus,
      bindsToService: cli.bindsToService ?? null,
      claudeBinPresent: preflight.resolvedClaudeBin !== null,
      brokerSwapsVerified,
      passed: failureReasons.length === 0,
      failureReasons,
      udsNativeArm: measurement,
    };

    const { canonicalJson, sha256 } = serializeBridgeProbeReport(report);
    if (signalExitCode !== null) {
      return signalExitCode;
    }
    if (cli.outPath) {
      fs.writeFileSync(cli.outPath, canonicalJson, "utf8");
    }
    process.stdout.write(`S2_CONFORMANCE_SHA256=${sha256}\n`);
    process.stdout.write(`${canonicalJson}\n`);

    return report.passed ? S2_EXIT_CODES.PASS : S2_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL;
  } finally {
    process.removeListener("SIGINT", onSignal);
    process.removeListener("SIGTERM", onSignal);
    await fsp.rm(workRoot, { recursive: true, force: true }).catch(() => undefined);
  }
}

if (process.argv[1] && path.basename(process.argv[1]) === "run-s2-cpx32-conformance.ts") {
  void main()
    .then((code) => {
      if (process.exitCode === undefined) {
        process.exitCode = code;
      }
    })
    .catch((err: unknown) => {
      process.stderr.write(`Fatal error: ${err instanceof Error ? err.message : String(err)}\n`);
      if (process.exitCode === undefined) {
        process.exitCode = S2_EXIT_CODES.CRITERIA_OR_VACUITY_FAIL;
      }
    });
}
