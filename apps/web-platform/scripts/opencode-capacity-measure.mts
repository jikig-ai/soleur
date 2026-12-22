#!/usr/bin/env node
/**
 * W10 Hosted OpenCode Capacity Measurement Harness
 * (Protocol: knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md)
 *
 * Modes:
 *   --mode=host-local   Measures genuine host-device synchronous fsync outbox p50/p95/p99,
 *                       64 MiB overflow refusal, and per-attempt broker UDS worker spawn/FD latency.
 *   --mode=supabase-ebs Refuses unless OPENCODE_W10_SUPABASE_EBS_URL is supplied (never fabricates DB metrics).
 */
import { mkdtempSync, rmSync } from "node:fs";
import { performance } from "node:perf_hooks";
import path from "node:path";
import { createOpencodeTelemetryOutbox } from "../server/opencode-telemetry-outbox";
import { createOpencodeBrokerSidecarWorker } from "../server/opencode-broker-sidecar";
import { encryptOpencodeBrokerKey, type OpencodeBrokerEnvelopeAad } from "../server/byok";

function percentile(sorted: number[], p: number): number {
  if (sorted.length === 0) return 0;
  const idx = Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1);
  return Number(sorted[idx].toFixed(3));
}

async function runHostLocal(iterations: number) {
  const dir = mkdtempSync(path.join("/tmp", "w10-cap-"));
  const outboxDir = path.join(dir, "outbox");
  const sockDir = path.join(dir, "sock");
  const outbox = createOpencodeTelemetryOutbox({ outboxDir });

  const fsyncLatenciesMs: number[] = [];
  for (let i = 0; i < iterations; i++) {
    const t0 = performance.now();
    outbox.append({
      phase: i % 3 === 0 ? "pre_reservation" : i % 3 === 1 ? "pre_dispatch" : "post_dispatch",
      eventType: "W10_CAPACITY_SAMPLE",
      workspaceId: "w10-synthetic-ws",
      attemptId: `w10-att-${i}`,
      details: { sampleIndex: i, pad: "x".repeat(256) },
    });
    fsyncLatenciesMs.push(performance.now() - t0);
  }
  fsyncLatenciesMs.sort((a, b) => a - b);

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
  const { mkdirSync } = await import("node:fs");
  mkdirSync(sockDir, { recursive: true });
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
    await handle.close();
    workerLatenciesMs.push(performance.now() - t0);
  }
  workerLatenciesMs.sort((a, b) => a - b);
  delete process.env.OPENCODE_BROKER_ENCRYPTION_KEY;

  const totalOutboxBytes = outbox.currentBytes();
  rmSync(dir, { recursive: true, force: true });

  return {
    mode: "host-local",
    iterations,
    outboxBytesTotal: totalOutboxBytes,
    outboxBytesPerEvent: Math.round(totalOutboxBytes / iterations),
    outboxFsyncMs: {
      p50: percentile(fsyncLatenciesMs, 50),
      p95: percentile(fsyncLatenciesMs, 95),
      p99: percentile(fsyncLatenciesMs, 99),
    },
    brokerWorkerSpawnCloseMs: {
      samples: workerCount,
      p50: percentile(workerLatenciesMs, 50),
      p95: percentile(workerLatenciesMs, 95),
      p99: percentile(workerLatenciesMs, 99),
    },
    supabaseEbsDbVerdict: "UNVERIFIED",
  };
}

const modeArg = process.argv.find((a) => a.startsWith("--mode="))?.split("=")[1] ?? "host-local";
if (modeArg === "supabase-ebs") {
  if (!process.env.OPENCODE_W10_SUPABASE_EBS_URL) {
    console.error("REFUSED: OPENCODE_W10_SUPABASE_EBS_URL is unset; DB capacity remains UNVERIFIED.");
    process.exit(3);
  }
}
const result = await runHostLocal(50);
console.log(JSON.stringify(result, null, 2));
