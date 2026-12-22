#!/usr/bin/env node
/**
 * W10 Hosted OpenCode Capacity Measurement Harness
 * (Protocol: knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md)
 *
 * Modes:
 *   --mode=host-local --outbox-dir=<real-block-device-path>
 *     Measures genuine host block-device synchronous fsync outbox p50/p95/p99
 *     (fail-closed if target filesystem is tmpfs/ramfs), verifies exact 64 MiB
 *     overflow refusal with zero silent drops, computes S1/S2 outage-buffer
 *     retention hours vs the 49h incident baseline, and measures per-attempt
 *     broker UDS worker bind/close latency and open FD count.
 *   --mode=supabase-ebs
 *     Unconditionally refuses (exit 3) in Stage-2 PR C because the Supabase EBS
 *     benchmark driver is not yet wired; never fabricates DB capacity metrics.
 */
import { execFileSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { performance } from "node:perf_hooks";
import {
  OPENCODE_OUTBOX_DEFAULT_MAX_BYTES,
  OpencodeOutboxFullError,
  createOpencodeTelemetryOutbox,
} from "../server/opencode-telemetry-outbox";
import { createOpencodeBrokerSidecarWorker } from "../server/opencode-broker-sidecar";
import {
  encryptOpencodeBrokerKey,
  type OpencodeBrokerEnvelopeAad,
} from "../server/byok";

const OUTBOX_FSYNC_P99_BUDGET_MS = 60;
const INCIDENT_OUTAGE_FLOOR_HOURS = 49;
const S1_EVENTS_PER_DAY = 300; // 100 req/day * 3 outbox events/req
const S2_EVENTS_PER_DAY = 3000; // 1,000 req/day * 3 outbox events/req

function percentile(sorted: number[], p: number): number {
  if (sorted.length === 0) return 0;
  const idx = Math.min(
    sorted.length - 1,
    Math.ceil((p / 100) * sorted.length) - 1,
  );
  return Number(sorted[idx].toFixed(3));
}

function readFsType(dirPath: string): string {
  return execFileSync("stat", ["-f", "-c", "%T", dirPath], {
    encoding: "utf8",
  }).trim();
}

function readOpenFdCount(): number | null {
  try {
    return readdirSync("/proc/self/fd").length;
  } catch {
    return null;
  }
}

async function runHostLocal(outboxBaseDir: string, iterations: number) {
  mkdirSync(outboxBaseDir, { recursive: true, mode: 0o700 });
  const fsType = readFsType(outboxBaseDir);
  if (
    !fsType ||
    fsType === "tmpfs" ||
    fsType === "ramfs" ||
    fsType === "UNKNOWN"
  ) {
    console.error(
      `REFUSED: --outbox-dir (${outboxBaseDir}) is on '${fsType}' (RAM-backed). ` +
        `W10 host-local fsync benchmark requires real block storage (e.g., ext4/xfs).`,
    );
    process.exit(2);
  }

  const runRoot = mkdtempSync(path.join(outboxBaseDir, "w10-cap-"));
  const outboxDir = path.join(runRoot, "outbox");
  const overflowDir = path.join(runRoot, "overflow");
  // Broker UDS socket path stays under os.tmpdir() to satisfy Linux sun_path <= 104 bytes.
  const sockDir = mkdtempSync(path.join(tmpdir(), "w10-sock-"));

  try {
    const outbox = createOpencodeTelemetryOutbox({ outboxDir });

    const fsyncLatenciesMs: number[] = [];
    for (let i = 0; i < iterations; i++) {
      const t0 = performance.now();
      outbox.append({
        phase:
          i % 3 === 0
            ? "pre_reservation"
            : i % 3 === 1
              ? "pre_dispatch"
              : "post_dispatch",
        eventType: "W10_CAPACITY_SAMPLE",
        workspaceId: "w10-synthetic-ws",
        attemptId: `w10-att-${i}`,
        details: { sampleIndex: i, pad: "x".repeat(256) },
      });
      fsyncLatenciesMs.push(performance.now() - t0);
    }
    fsyncLatenciesMs.sort((a, b) => a - b);

    // Measure genuine 64 MiB overflow refusal on real block storage.
    mkdirSync(overflowDir, { recursive: true, mode: 0o700 });
    const overflowOutbox = createOpencodeTelemetryOutbox({
      outboxDir: overflowDir,
      maxBytes: OPENCODE_OUTBOX_DEFAULT_MAX_BYTES,
    });
    const fillerBytes = OPENCODE_OUTBOX_DEFAULT_MAX_BYTES - 128;
    writeFileSync(overflowOutbox.filePath, Buffer.alloc(fillerBytes, 0x20), {
      mode: 0o600,
    });
    let overflowRefusedCleanly = false;
    try {
      overflowOutbox.append({
        phase: "pre_dispatch",
        eventType: "W10_OVERFLOW_PROBE",
        workspaceId: "w10-synthetic-ws",
        attemptId: "w10-overflow-1",
        details: { pad: "y".repeat(256) },
      });
    } catch (err) {
      overflowRefusedCleanly =
        err instanceof OpencodeOutboxFullError &&
        overflowOutbox.currentBytes() === fillerBytes;
    }

    // Measure real broker UDS worker bind + close turnaround (0 live upstream calls)
    process.env.OPENCODE_BROKER_ENCRYPTION_KEY =
      "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    const aad: OpencodeBrokerEnvelopeAad = {
      organizationId: "11111111-1111-4111-8111-111111111111",
      workspaceId: "22222222-2222-4222-8222-222222222222",
      credentialOwnerUserId: "33333333-3333-4333-8333-333333333333",
      credentialId: "44444444-4444-4444-8444-444444444444",
      credentialVersion: 1,
      keyPurpose: "byok_inference",
      provider: "openrouter",
      contentScopeId: "scope:repo:w10/synth",
      encryptionEnvelopeVersion: 1,
    };
    const sealed = encryptOpencodeBrokerKey("sk-or-v1-w10-synthetic-only", aad);
    const workerLatenciesMs: number[] = [];
    const workerCount = Math.min(20, iterations);
    const fdsBefore = readOpenFdCount();
    let fdsPeakDuringWorker = fdsBefore ?? 0;

    for (let i = 0; i < workerCount; i++) {
      const t0 = performance.now();
      const handle = await createOpencodeBrokerSidecarWorker({
        socketDir: sockDir,
        attemptId: `w10-w-${i}`,
        capabilityToken: `${i.toString(16).padStart(64, "0")}`,
        sealedEnvelope: sealed,
        envelopeAad: aad,
        allowedUpstreamUrl: "https://openrouter.ai/api/v1/chat/completions",
      });
      const fdNow = readOpenFdCount();
      if (fdNow !== null && fdNow > fdsPeakDuringWorker) {
        fdsPeakDuringWorker = fdNow;
      }
      await handle.close();
      workerLatenciesMs.push(performance.now() - t0);
    }
    workerLatenciesMs.sort((a, b) => a - b);
    const fdsAfter = readOpenFdCount();
    delete process.env.OPENCODE_BROKER_ENCRYPTION_KEY;

    const totalOutboxBytes = outbox.currentBytes();
    const bytesPerEvent = Math.round(totalOutboxBytes / iterations);
    const maxEventsIn64MiB = Math.floor(
      OPENCODE_OUTBOX_DEFAULT_MAX_BYTES / Math.max(1, bytesPerEvent),
    );
    const s1RetentionHours = Number(
      ((maxEventsIn64MiB / S1_EVENTS_PER_DAY) * 24).toFixed(1),
    );
    const s2RetentionHours = Number(
      ((maxEventsIn64MiB / S2_EVENTS_PER_DAY) * 24).toFixed(1),
    );
    const p99Ms = percentile(fsyncLatenciesMs, 99);

    return {
      mode: "host-local",
      outboxFilesystemType: fsType,
      iterations,
      outboxBytesTotal: totalOutboxBytes,
      outboxBytesPerEvent: bytesPerEvent,
      outboxMaxBytes: OPENCODE_OUTBOX_DEFAULT_MAX_BYTES,
      outboxOverflow64MiBRefusedCleanly: overflowRefusedCleanly,
      outboxFsyncMs: {
        p50: percentile(fsyncLatenciesMs, 50),
        p95: percentile(fsyncLatenciesMs, 95),
        p99: p99Ms,
        protocolBudgetP99Ms: OUTBOX_FSYNC_P99_BUDGET_MS,
        meetsProtocolBudget: p99Ms <= OUTBOX_FSYNC_P99_BUDGET_MS,
      },
      outageBufferRetentionHours: {
        incidentFloorHours: INCIDENT_OUTAGE_FLOOR_HOURS,
        s1_100ReqPerDayHours: s1RetentionHours,
        s2_1000ReqPerDayHours: s2RetentionHours,
        exceeds49hFloorAtS1AndS2:
          s1RetentionHours >= INCIDENT_OUTAGE_FLOOR_HOURS &&
          s2RetentionHours >= INCIDENT_OUTAGE_FLOOR_HOURS,
      },
      brokerWorkerSpawnCloseMs: {
        samples: workerCount,
        p50: percentile(workerLatenciesMs, 50),
        p95: percentile(workerLatenciesMs, 95),
        p99: percentile(workerLatenciesMs, 99),
        openFdsBefore: fdsBefore,
        openFdsPeakDuringWorker: fdsPeakDuringWorker,
        openFdsAfter: fdsAfter,
        fdLeakDelta:
          fdsBefore !== null && fdsAfter !== null ? fdsAfter - fdsBefore : null,
      },
      supabaseEbsDbVerdict: "UNVERIFIED",
    };
  } finally {
    rmSync(runRoot, { recursive: true, force: true });
    rmSync(sockDir, { recursive: true, force: true });
  }
}

const modeArg =
  process.argv.find((a) => a.startsWith("--mode="))?.split("=")[1] ??
  "host-local";
const outboxDirArg = process.argv
  .find((a) => a.startsWith("--outbox-dir="))
  ?.slice("--outbox-dir=".length);
const iterArg = Number(
  process.argv.find((a) => a.startsWith("--iterations="))?.split("=")[1] ??
    "100",
);

if (modeArg === "supabase-ebs") {
  console.error(
    "REFUSED: --mode=supabase-ebs benchmark driver is not wired in Stage-2 PR C; Supabase EBS DB capacity remains UNVERIFIED.",
  );
  process.exit(3);
}

if (modeArg !== "host-local") {
  console.error(`REFUSED: unknown --mode=${modeArg} (expected host-local|supabase-ebs)`);
  process.exit(2);
}

if (!outboxDirArg || !path.isAbsolute(outboxDirArg)) {
  console.error(
    "REFUSED: --mode=host-local requires --outbox-dir=<absolute-path-on-real-block-device>",
  );
  process.exit(2);
}

const iterations =
  Number.isSafeInteger(iterArg) && iterArg >= 10 && iterArg <= 1000
    ? iterArg
    : 100;

const result = await runHostLocal(outboxDirArg, iterations);
console.log(JSON.stringify(result, null, 2));
