/**
 * W10 Hosted OpenCode Capacity Measurement Harness
 * (Protocol: knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md)
 *
 * Usage:
 *   cd apps/web-platform && npx tsx scripts/opencode-capacity-measure.ts \
 *     --mode=host-local --outbox-dir=<abs-block-device-path> [--iterations=100]
 *
 *   doppler run -p soleur -c dev --only-secrets DATABASE_URL_POOLER -- bash -c '
 *     cd apps/web-platform && npx tsx scripts/opencode-capacity-measure.ts \
 *       --mode=supabase-ebs [--iterations=30]
 *   '
 *
 * Modes:
 *   --mode=host-local --outbox-dir=<real-block-device-path>
 *     Measures genuine host block-device synchronous fsync outbox p50/p95/p99
 *     (fail-closed if target filesystem is tmpfs/ramfs), verifies exact 512 MiB
 *     overflow refusal via truncateSync (zero 512 MiB heap spike) plus explicit
 *     drained-segment rotation/pruning, computes S1/S2 outage-buffer retention
 *     hours against the protocol rates (w10-measurement-protocol.md §2 & §3.3)
 *     and conservative 1.2 KiB/event projection vs the 49h incident floor and
 *     72h OD-12 cap-revision trigger, and measures per-attempt broker UDS worker
 *     bind/close latency and open FD count.
 *   --mode=supabase-ebs
 *     Connects to Supabase EBS-backed dev compute (soleur-dev via
 *     OPENCODE_W10_SUPABASE_EBS_URL / DATABASE_URL_POOLER / DATABASE_URL),
 *     strictly refusing loopback hosts and production Supabase refs
 *     (ifsccnjhymdmidffkzhl), executes real 211_opencode_request_cap_ledger RPC
 *     transactions (reserve -> mark_dispatched -> settle), and evaluates PG 17
 *     pg_stat_wal, pg_stat_io, pg_stat_checkpointer, pg_stat_database,
 *     pg_stat_user_tables, pg_stat_activity, and EXPLAIN (ANALYZE, BUFFERS)
 *     deltas against w10-measurement-protocol.md §3.1 thresholds.
 */
import { execFileSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import {
  mkdirSync,
  mkdtempSync,
  readdirSync,
  rmSync,
  truncateSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import postgres from "postgres";
import {
  OPENCODE_OUTBOX_DEFAULT_MAX_BYTES,
  OPENCODE_OUTBOX_LIMIT_VERSION,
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
const OD12_CAP_REVISION_WARN_HOURS = 72;
// Protocol rates from w10-measurement-protocol.md §2 & §3.3:
// S1 steady = 12 req/min × 1440 min/day × 3 outbox events/req = 51,840 events/day.
// S2 3× burst = 36 req/min × 1440 min/day × 3 outbox events/req = 155,520 events/day.
const S1_EVENTS_PER_DAY = 51_840;
const S2_EVENTS_PER_DAY = 155_520;
const CONSERVATIVE_BYTES_PER_EVENT = 1.2 * 1024; // 1.2 KiB/event (1,228.8 B)

// Production Supabase project ref (soleur-web-platform) — strictly forbidden as benchmark target.
const FORBIDDEN_PROD_REFS = new Set(["ifsccnjhymdmidffkzhl", "pigsfuxruiopinouvjwy"]);
const FORBIDDEN_LOOPBACK_HOSTS = new Set(["localhost", "127.0.0.1", "::1", "[::1]", "0.0.0.0"]);

export interface SupabaseEbsDsnValidation {
  readonly ok: boolean;
  readonly reason?: string;
  readonly host?: string;
}

export function validateSupabaseEbsDsn(dsn: string): SupabaseEbsDsnValidation {
  const trimmed = (dsn ?? "").trim();
  if (!trimmed) {
    return { ok: false, reason: "empty DSN (set OPENCODE_W10_SUPABASE_EBS_URL or DATABASE_URL_POOLER)" };
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return { ok: false, reason: "unparseable Postgres URL" };
  }
  if (parsed.protocol !== "postgres:" && parsed.protocol !== "postgresql:") {
    return { ok: false, reason: `unsupported protocol '${parsed.protocol}'` };
  }
  const host = parsed.hostname.toLowerCase();
  if (!host || FORBIDDEN_LOOPBACK_HOSTS.has(host) || host.endsWith(".local")) {
    return {
      ok: false,
      reason: `refusing loopback/local host '${host}' — local NVMe is forbidden as Supabase EBS certification`,
    };
  }
  const lowerAll = `${parsed.username}:${host}:${parsed.pathname}`.toLowerCase();
  for (const prodRef of FORBIDDEN_PROD_REFS) {
    if (lowerAll.includes(prodRef)) {
      return {
        ok: false,
        reason: `refusing production Supabase ref '${prodRef}' — W10 benchmark must target soleur-dev only`,
      };
    }
  }
  return { ok: true, host };
}

export interface SupabaseEbsMetricsInput {
  readonly walRateMiBPerSec: number;
  readonly diskIoMBPerSec: number;
  readonly fpiPerTx: number;
  readonly physicalKiBPerTx: number;
  readonly rpcCommitP99Ms: number;
  readonly checkpointSyncMs: number;
  readonly forcedCheckpointsDelta: number;
  readonly deadlocksDelta: number;
  readonly seqScansDelta: number;
  readonly leakedReservedRows: number;
}

export interface SupabaseEbsEvaluation {
  readonly verdict: "PASS" | "WARN" | "FAIL";
  readonly reasons: string[];
}

export function evaluateSupabaseEbsMetrics(
  m: SupabaseEbsMetricsInput,
): SupabaseEbsEvaluation {
  const failReasons: string[] = [];
  const warnReasons: string[] = [];

  if (m.walRateMiBPerSec > 5.0) {
    failReasons.push(`walRateMiBPerSec=${m.walRateMiBPerSec} > 5.0 FAIL`);
  } else if (m.walRateMiBPerSec > 2.0) {
    warnReasons.push(`walRateMiBPerSec=${m.walRateMiBPerSec} > 2.0 WARN`);
  }

  if (m.diskIoMBPerSec > 50.0) {
    failReasons.push(`diskIoMBPerSec=${m.diskIoMBPerSec} > 50.0 FAIL`);
  } else if (m.diskIoMBPerSec > 25.0) {
    warnReasons.push(`diskIoMBPerSec=${m.diskIoMBPerSec} > 25.0 WARN`);
  }

  if (m.fpiPerTx > 10.0) {
    failReasons.push(`fpiPerTx=${m.fpiPerTx} > 10.0 FAIL`);
  } else if (m.fpiPerTx > 6.0) {
    warnReasons.push(`fpiPerTx=${m.fpiPerTx} > 6.0 WARN`);
  }

  if (m.physicalKiBPerTx > 64.0) {
    failReasons.push(`physicalKiBPerTx=${m.physicalKiBPerTx} > 64.0 FAIL`);
  }

  if (m.rpcCommitP99Ms > 350.0) {
    failReasons.push(`rpcCommitP99Ms=${m.rpcCommitP99Ms} > 350.0 FAIL`);
  } else if (m.rpcCommitP99Ms > 200.0) {
    warnReasons.push(`rpcCommitP99Ms=${m.rpcCommitP99Ms} > 200.0 WARN`);
  }

  if (m.checkpointSyncMs >= 1500.0) {
    failReasons.push(`checkpointSyncMs=${m.checkpointSyncMs} >= 1500.0 FAIL`);
  } else if (m.checkpointSyncMs >= 500.0) {
    warnReasons.push(`checkpointSyncMs=${m.checkpointSyncMs} >= 500.0 WARN`);
  }

  if (m.forcedCheckpointsDelta > 0) {
    failReasons.push(`forcedCheckpointsDelta=${m.forcedCheckpointsDelta} > 0 FAIL`);
  }
  if (m.deadlocksDelta > 0) {
    failReasons.push(`deadlocksDelta=${m.deadlocksDelta} > 0 FAIL`);
  }
  if (m.seqScansDelta > 0) {
    failReasons.push(`seqScansDelta=${m.seqScansDelta} > 0 FAIL`);
  }
  if (m.leakedReservedRows > 0) {
    failReasons.push(`leakedReservedRows=${m.leakedReservedRows} > 0 FAIL`);
  }

  if (failReasons.length > 0) {
    return { verdict: "FAIL", reasons: [...failReasons, ...warnReasons] };
  }
  if (warnReasons.length > 0) {
    return { verdict: "WARN", reasons: warnReasons };
  }
  return { verdict: "PASS", reasons: [] };
}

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

function computeRetentionHours(bytesPerEvent: number, eventsPerDay: number): number {
  const maxEventsInCap = Math.floor(
    OPENCODE_OUTBOX_DEFAULT_MAX_BYTES / Math.max(1, bytesPerEvent),
  );
  return Number(((maxEventsInCap / eventsPerDay) * 24).toFixed(1));
}

function countPlanSeqScans(planNode: unknown): number {
  if (!planNode || typeof planNode !== "object") return 0;
  const node = planNode as Record<string, unknown>;
  let count = node["Node Type"] === "Seq Scan" ? 1 : 0;
  const subplans = node["Plans"];
  if (Array.isArray(subplans)) {
    for (const child of subplans) {
      count += countPlanSeqScans(child);
    }
  }
  return count;
}

function sha256Hex(input: string): string {
  return createHash("sha256").update(input).digest("hex");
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
  const rotationDir = path.join(runRoot, "rotation");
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

    // Measure genuine 512 MiB overflow refusal on real block storage using truncateSync (zero 512 MiB heap spike).
    mkdirSync(overflowDir, { recursive: true, mode: 0o700 });
    const overflowOutbox = createOpencodeTelemetryOutbox({
      outboxDir: overflowDir,
      maxBytes: OPENCODE_OUTBOX_DEFAULT_MAX_BYTES,
    });
    const fillerBytes = OPENCODE_OUTBOX_DEFAULT_MAX_BYTES - 128;
    writeFileSync(overflowOutbox.filePath, "", { mode: 0o600 });
    truncateSync(overflowOutbox.filePath, fillerBytes);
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

    // Verify drained-segment rotation + reclamation on real block storage.
    mkdirSync(rotationDir, { recursive: true, mode: 0o700 });
    const rotOutbox = createOpencodeTelemetryOutbox({
      outboxDir: rotationDir,
      maxBytes: 4096,
      segmentMaxBytes: 900,
    });
    for (let i = 0; i < 4; i++) {
      rotOutbox.append({
        phase: "pre_dispatch",
        eventType: "W10_ROTATION_PROBE",
        workspaceId: "w10-synthetic-ws",
        attemptId: `w10-rot-${i}`,
        details: { pad: "r".repeat(200) },
      });
    }
    const segsBefore = rotOutbox.listRotatedSegments();
    const pruneRes =
      segsBefore.length > 0
        ? rotOutbox.pruneDrainedSegments(segsBefore[0].maxSequence)
        : { removedCount: 0, reclaimedBytes: 0 };
    const drainedSegmentRotationVerified =
      segsBefore.length >= 1 &&
      pruneRes.removedCount === 1 &&
      pruneRes.reclaimedBytes > 0;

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
    const s1RetentionHours = computeRetentionHours(
      bytesPerEvent,
      S1_EVENTS_PER_DAY,
    );
    const s2RetentionHours = computeRetentionHours(
      bytesPerEvent,
      S2_EVENTS_PER_DAY,
    );
    const conservativeS1Hours = computeRetentionHours(
      CONSERVATIVE_BYTES_PER_EVENT,
      S1_EVENTS_PER_DAY,
    );
    const conservativeS2Hours = computeRetentionHours(
      CONSERVATIVE_BYTES_PER_EVENT,
      S2_EVENTS_PER_DAY,
    );
    const p99Ms = percentile(fsyncLatenciesMs, 99);

    return {
      mode: "host-local",
      outboxLimitVersion: OPENCODE_OUTBOX_LIMIT_VERSION,
      outboxFilesystemType: fsType,
      iterations,
      outboxBytesTotal: totalOutboxBytes,
      outboxBytesPerEvent: bytesPerEvent,
      outboxMaxBytes: OPENCODE_OUTBOX_DEFAULT_MAX_BYTES,
      outboxOverflow512MiBRefusedCleanly: overflowRefusedCleanly,
      drainedSegmentRotationVerified,
      outboxFsyncMs: {
        p50: percentile(fsyncLatenciesMs, 50),
        p95: percentile(fsyncLatenciesMs, 95),
        p99: p99Ms,
        protocolBudgetP99Ms: OUTBOX_FSYNC_P99_BUDGET_MS,
        meetsProtocolBudget: p99Ms <= OUTBOX_FSYNC_P99_BUDGET_MS,
      },
      outageBufferRetentionHours: {
        incidentFloorHours: INCIDENT_OUTAGE_FLOOR_HOURS,
        od12CapRevisionWarnThresholdHours: OD12_CAP_REVISION_WARN_HOURS,
        s1EventsPerDay: S1_EVENTS_PER_DAY,
        s2EventsPerDay: S2_EVENTS_PER_DAY,
        s1RetentionHours,
        s2RetentionHours,
        triggersOd12CapRevisionWarn:
          s1RetentionHours < OD12_CAP_REVISION_WARN_HOURS,
        exceeds49hFloorAtS1AndS2:
          s1RetentionHours >= INCIDENT_OUTAGE_FLOOR_HOURS &&
          s2RetentionHours >= INCIDENT_OUTAGE_FLOOR_HOURS,
        conservative1_2KiBPerEventProjection: {
          bytesPerEvent: CONSERVATIVE_BYTES_PER_EVENT,
          s1RetentionHours: conservativeS1Hours,
          s2RetentionHours: conservativeS2Hours,
          triggersOd12CapRevisionWarn:
            conservativeS1Hours < OD12_CAP_REVISION_WARN_HOURS,
          exceeds49hFloorAtS1AndS2:
            conservativeS1Hours >= INCIDENT_OUTAGE_FLOOR_HOURS &&
            conservativeS2Hours >= INCIDENT_OUTAGE_FLOOR_HOURS,
        },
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
    };
  } finally {
    rmSync(runRoot, { recursive: true, force: true });
    rmSync(sockDir, { recursive: true, force: true });
  }
}

interface PgStatSnapshot {
  walBytes: number;
  walFpi: number;
  ioBytes: number;
  cpSyncTimeMs: number;
  cpNumTimed: number;
  cpNumRequested: number;
  cpBuffersWritten: number;
  deadlocks: number;
  capResUpdates: number;
  capResHotUpdates: number;
  capResSeqScan: number;
}

async function readPgStatSnapshot(sql: postgres.Sql): Promise<PgStatSnapshot> {
  const [wal] = await sql`
    SELECT wal_bytes::bigint AS wal_bytes, wal_fpi::bigint AS wal_fpi
    FROM pg_stat_wal
  `;
  const [io] = await sql`
    SELECT COALESCE(SUM((COALESCE(reads, 0) + COALESCE(writes, 0) + COALESCE(extends, 0)) * COALESCE(op_bytes, 0)), 0)::bigint AS io_bytes
    FROM pg_stat_io
  `;
  const [cp] = await sql`
    SELECT
      COALESCE(sync_time, 0)::double precision AS sync_time_ms,
      COALESCE(num_timed, 0)::bigint AS num_timed,
      COALESCE(num_requested, 0)::bigint AS num_requested,
      COALESCE(buffers_written, 0)::bigint AS buffers_written
    FROM pg_stat_checkpointer
  `;
  const [db] = await sql`
    SELECT COALESCE(deadlocks, 0)::bigint AS deadlocks
    FROM pg_stat_database
    WHERE datname = current_database()
  `;
  const [ut] = await sql`
    SELECT
      COALESCE(n_tup_upd, 0)::bigint AS n_tup_upd,
      COALESCE(n_tup_hot_upd, 0)::bigint AS n_tup_hot_upd,
      COALESCE(seq_scan, 0)::bigint AS seq_scan
    FROM pg_stat_user_tables
    WHERE relname = 'opencode_cap_reservations'
  `;

  return {
    walBytes: Number(wal?.wal_bytes ?? 0),
    walFpi: Number(wal?.wal_fpi ?? 0),
    ioBytes: Number(io?.io_bytes ?? 0),
    cpSyncTimeMs: Number(cp?.sync_time_ms ?? 0),
    cpNumTimed: Number(cp?.num_timed ?? 0),
    cpNumRequested: Number(cp?.num_requested ?? 0),
    cpBuffersWritten: Number(cp?.buffers_written ?? 0),
    deadlocks: Number(db?.deadlocks ?? 0),
    capResUpdates: Number(ut?.n_tup_upd ?? 0),
    capResHotUpdates: Number(ut?.n_tup_hot_upd ?? 0),
    capResSeqScan: Number(ut?.seq_scan ?? 0),
  };
}

async function runSupabaseEbs(dsn: string, iterations: number) {
  const validation = validateSupabaseEbsDsn(dsn);
  if (!validation.ok) {
    console.error(`REFUSED: --mode=supabase-ebs DSN rejected: ${validation.reason}`);
    process.exit(3);
  }

  const sql = postgres(dsn, { max: 4, prepare: false, idle_timeout: 10 });
  const runId = randomUUID();
  const billingPeriod = "2099-01";
  let keyVersionId: string | null = null;
  let grantId: string | null = null;
  let engineRunId: string | null = null;

  try {
    const [verRow] = await sql`SELECT current_setting('server_version') AS pg_version`;
    const pgVersion = String(verRow?.pg_version ?? "unknown");

    // Verify required PG 17 stat views are readable (fail-closed UNVERIFIED if unreadable).
    let beforeSnap: PgStatSnapshot;
    try {
      beforeSnap = await readPgStatSnapshot(sql);
    } catch (err) {
      console.error(
        `UNVERIFIED: required PG 17 stat views unreadable on target compute: ${(err as Error).message}`,
      );
      process.exit(3);
    }

    // Locate an existing dev owner workspace (zero real customers exist on soleur-dev).
    const [wsRow] = await sql`
      SELECT w.id AS workspace_id, w.organization_id, wm.user_id
      FROM public.workspaces w
      JOIN public.workspace_members wm ON wm.workspace_id = w.id
      WHERE wm.role = 'owner'
        AND w.organization_id IS NOT NULL
      ORDER BY w.created_at ASC
      LIMIT 1
    `;
    if (!wsRow) {
      console.error("UNVERIFIED: no dev owner workspace found on soleur-dev to run synthetic cap-ledger benchmark.");
      process.exit(3);
    }
    const orgId = String(wsRow.organization_id);
    const workspaceId = String(wsRow.workspace_id);
    const ownerUserId = String(wsRow.user_id);

    // Ensure an active budget policy with generous synthetic cap exists for this workspace.
    const [existingPolicy] = await sql`
      SELECT policy_version, monthly_cap_micro_usd
      FROM public.opencode_budget_policies
      WHERE workspace_id = ${workspaceId}::uuid AND is_active = true
      LIMIT 1
    `;
    const expectedVersion = existingPolicy ? Number(existingPolicy.policy_version) : 0;
    const minCapMicroUsd = 500_000_000; // $500 synthetic ceiling for 2099-01
    if (!existingPolicy || Number(existingPolicy.monthly_cap_micro_usd) < minCapMicroUsd) {
      await sql`
        SELECT public.upsert_opencode_budget_policy(
          ${orgId}::uuid,
          ${workspaceId}::uuid,
          ${expectedVersion}::integer,
          ${minCapMicroUsd}::bigint,
          ${minCapMicroUsd}::bigint,
          ${ownerUserId}::uuid,
          ${sha256Hex(`w10-budget-${runId}`)}
        )
      `;
    }

    // Seed synthetic ACTIVE api_key_version (zero ciphertext), ACTIVE inference grant, and agent_engine_run.
    const credentialId = randomUUID();
    const [kvRow] = await sql`
      INSERT INTO public.api_key_versions (
        credential_id, credential_version, organization_id, workspace_id,
        credential_owner_user_id, provider, key_purpose, content_scope_id,
        encryption_envelope_version, status, local_state, provider_state,
        key_fingerprint_sha256, validated_at, promoted_at
      ) VALUES (
        ${credentialId}::uuid, 1, ${orgId}::uuid, ${workspaceId}::uuid,
        ${ownerUserId}::uuid, 'openrouter', 'byok_inference', ${`scope:w10:${runId}`},
        1, 'ACTIVE', 'confirmed', 'validated',
        ${sha256Hex(`w10-key-${runId}`)}, now(), now()
      )
      RETURNING id
    `;
    keyVersionId = String(kvRow.id);

    const [grRow] = await sql`
      INSERT INTO public.customer_authorization_grants (
        organization_id, workspace_id, actor_user_id, actor_pseudonym_hmac,
        api_key_version_id, credential_id, credential_version,
        encryption_envelope_version, key_purpose, grant_scope, grant_version,
        content_scope_id, allowed_boundaries, terms_version, terms_digest_sha256,
        idempotency_key, payload_sha256, status, expires_at
      ) VALUES (
        ${orgId}::uuid, ${workspaceId}::uuid, ${ownerUserId}::uuid, ${sha256Hex(`w10-actor-${runId}`)},
        ${keyVersionId}::uuid, ${credentialId}::uuid, 1,
        1, 'byok_inference', 'inference', 1,
        ${`scope:w10:${runId}`}, ARRAY['repo_context']::text[], '2.6.2', ${sha256Hex("w10-terms")},
        ${`w10-grant-${runId}`}, ${sha256Hex(`w10-grant-payload-${runId}`)}, 'ACTIVE', now() + interval '1 hour'
      )
      RETURNING id
    `;
    grantId = String(grRow.id);

    const [runRow] = await sql`
      INSERT INTO public.agent_engine_runs (
        workspace_id, execution_kind, routine_id, routine_run_id,
        engine_id, auth_mode, adapter_version,
        status, created_by, authorization_grant_id
      ) VALUES (
        ${workspaceId}::uuid, 'routine', 'w10-capacity-bench', ${runId},
        'opencode', 'customer_byok_openrouter', 'w10-synth-v1',
        'running', ${ownerUserId}::uuid, ${grantId}::uuid
      )
      RETURNING id
    `;
    engineRunId = String(runRow.id);

    // Warm pool connections and measure baseline SELECT 1 RTT before timed RPC workload
    // so p99 measures transaction commit latency rather than cold TCP/TLS/SCRAM handshakes.
    await Promise.all([1, 2, 3].map(() => sql`SELECT 1`));
    const rttSamplesMs: number[] = [];
    for (let i = 0; i < 9; i++) {
      const t0 = performance.now();
      await sql`SELECT 1`;
      rttSamplesMs.push(performance.now() - t0);
    }
    rttSamplesMs.sort((a, b) => a - b);

    // Re-snapshot immediately before timed RPC workload so seed DDL/DML doesn't skew workload metrics.
    beforeSnap = await readPgStatSnapshot(sql);
    const tBenchStart = performance.now();
    const rpcLatenciesMs: number[] = [];
    let peakActiveConnections = 0;

    // Run iterations as 3-step committed transactions: reserve -> mark_dispatched -> settle.
    // First half sequential (S1 steady shape), second half concurrency=3 (S2 3x burst shape).
    const half = Math.floor(iterations / 2);
    const runOneLifecycle = async (idx: number): Promise<void> => {
      const attemptId = `w10-${runId.slice(0, 8)}-${idx}`;
      const idempKey = `w10-idemp-${runId}-${idx}`;

      const t1 = performance.now();
      const [res] = await sql`
        SELECT id FROM public.reserve_opencode_cap(
          ${orgId}::uuid,
          ${workspaceId}::uuid,
          ${ownerUserId}::uuid,
          ${keyVersionId}::uuid,
          ${grantId}::uuid,
          ${engineRunId}::uuid,
          ${attemptId},
          ${idempKey},
          ${billingPeriod},
          ${10_000}::bigint,
          ${sha256Hex(`w10-res-${runId}-${idx}`)}
        )
      `;
      rpcLatenciesMs.push(performance.now() - t1);

      const t2 = performance.now();
      await sql`
        SELECT id FROM public.mark_opencode_cap_dispatched(
          ${String(res.id)}::uuid,
          ${sha256Hex(`w10-disp-${runId}-${idx}`)}
        )
      `;
      rpcLatenciesMs.push(performance.now() - t2);

      const t3 = performance.now();
      await sql`
        SELECT id FROM public.settle_opencode_cap(
          ${String(res.id)}::uuid,
          'reported',
          'reported',
          ${8_500}::bigint,
          ${420}::integer,
          ${180}::integer,
          ${sha256Hex(`w10-settle-${runId}-${idx}`)}
        )
      `;
      rpcLatenciesMs.push(performance.now() - t3);
    };

    for (let i = 0; i < half; i++) {
      await runOneLifecycle(i);
    }
    const [actMid] = await sql`
      SELECT count(*)::int AS active_conns
      FROM pg_stat_activity
      WHERE datname = current_database()
    `;
    peakActiveConnections = Math.max(peakActiveConnections, Number(actMid?.active_conns ?? 0));

    for (let i = half; i < iterations; i += 3) {
      const batch: Promise<void>[] = [];
      for (let j = i; j < Math.min(i + 3, iterations); j++) {
        batch.push(runOneLifecycle(j));
      }
      await Promise.all(batch);
    }
    const [actPeak] = await sql`
      SELECT count(*)::int AS active_conns
      FROM pg_stat_activity
      WHERE datname = current_database()
    `;
    peakActiveConnections = Math.max(peakActiveConnections, Number(actPeak?.active_conns ?? 0));

    const elapsedSec = Math.max(0.001, (performance.now() - tBenchStart) / 1000);
    const afterSnap = await readPgStatSnapshot(sql);

    // Verify hot exposure query plan uses an index (0 Seq Scans) via EXPLAIN (ANALYZE, BUFFERS).
    const explainRows = await sql`
      EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
      SELECT COALESCE(SUM(effective_exposure_micro_usd), 0)
      FROM public.opencode_cap_reservations
      WHERE workspace_id = ${workspaceId}::uuid
        AND billing_period_yyyymm = ${billingPeriod}
        AND status IN ('RESERVED', 'DISPATCHED', 'SETTLED', 'UNKNOWN_EXPOSURE')
    `;
    const explainDoc = explainRows[0]?.["QUERY PLAN"] as Array<{ Plan?: unknown }> | undefined;
    const hotQuerySeqScans = countPlanSeqScans(explainDoc?.[0]?.Plan);

    // Check leaked RESERVED rows for this benchmark run.
    const [leakedRow] = await sql`
      SELECT count(*)::int AS leaked
      FROM public.opencode_cap_reservations
      WHERE workspace_id = ${workspaceId}::uuid
        AND attempt_id LIKE ${`w10-${runId.slice(0, 8)}-%`}
        AND status = 'RESERVED'
    `;
    const leakedReservedRows = Number(leakedRow?.leaked ?? 0);

    rpcLatenciesMs.sort((a, b) => a - b);
    const logicalTx = iterations * 3;
    const walBytesDelta = Math.max(0, afterSnap.walBytes - beforeSnap.walBytes);
    const walFpiDelta = Math.max(0, afterSnap.walFpi - beforeSnap.walFpi);
    const ioBytesDelta = Math.max(0, afterSnap.ioBytes - beforeSnap.ioBytes);
    const cpBuffersDelta = Math.max(0, afterSnap.cpBuffersWritten - beforeSnap.cpBuffersWritten);
    const cpCountDelta =
      Math.max(0, afterSnap.cpNumTimed - beforeSnap.cpNumTimed) +
      Math.max(0, afterSnap.cpNumRequested - beforeSnap.cpNumRequested);
    const cpSyncTimeDeltaMs = Math.max(0, afterSnap.cpSyncTimeMs - beforeSnap.cpSyncTimeMs);
    const checkpointSyncMsPerCp =
      cpCountDelta > 0 ? Number((cpSyncTimeDeltaMs / cpCountDelta).toFixed(2)) : 0;
    const forcedCheckpointsDelta = Math.max(0, afterSnap.cpNumRequested - beforeSnap.cpNumRequested);
    const deadlocksDelta = Math.max(0, afterSnap.deadlocks - beforeSnap.deadlocks);
    const updatesDelta = Math.max(0, afterSnap.capResUpdates - beforeSnap.capResUpdates);
    const hotUpdatesDelta = Math.max(0, afterSnap.capResHotUpdates - beforeSnap.capResHotUpdates);

    const walRateMiBPerSec = Number((walBytesDelta / (1024 * 1024) / elapsedSec).toFixed(4));
    const diskIoMBPerSec = Number((ioBytesDelta / (1024 * 1024) / elapsedSec).toFixed(4));
    const fpiPerTx = Number((walFpiDelta / Math.max(1, logicalTx)).toFixed(3));
    const physicalKiBPerTx = Number(
      ((walBytesDelta + cpBuffersDelta * 8192) / 1024 / Math.max(1, logicalTx)).toFixed(2),
    );
    const rpcCommitP99Ms = percentile(rpcLatenciesMs, 99);

    const evaluation = evaluateSupabaseEbsMetrics({
      walRateMiBPerSec,
      diskIoMBPerSec,
      fpiPerTx,
      physicalKiBPerTx,
      rpcCommitP99Ms,
      checkpointSyncMs: checkpointSyncMsPerCp,
      forcedCheckpointsDelta,
      deadlocksDelta,
      seqScansDelta: hotQuerySeqScans,
      leakedReservedRows,
    });

    return {
      mode: "supabase-ebs",
      targetHost: validation.host,
      pgVersion,
      measuredAtUtc: new Date().toISOString(),
      iterations,
      logicalTransactions: logicalTx,
      elapsedSeconds: Number(elapsedSec.toFixed(3)),
      baselineSelect1RttMs: {
        samples: rttSamplesMs.length,
        p50: percentile(rttSamplesMs, 50),
        p95: percentile(rttSamplesMs, 95),
        p99: percentile(rttSamplesMs, 99),
      },
      rpcCommitLatencyMs: {
        samples: rpcLatenciesMs.length,
        p50: percentile(rpcLatenciesMs, 50),
        p95: percentile(rpcLatenciesMs, 95),
        p99: rpcCommitP99Ms,
      },
      pgStatDeltas: {
        walBytesDelta,
        walRateMiBPerSec,
        walFpiDelta,
        fpiPerTx,
        ioBytesDelta,
        diskIoMBPerSec,
        physicalKiBPerTx,
        checkpointCountDelta: cpCountDelta,
        checkpointSyncMsPerCp,
        forcedCheckpointsDelta,
        deadlocksDelta,
        capReservationsUpdatesDelta: updatesDelta,
        capReservationsHotUpdatesDelta: hotUpdatesDelta,
        hotQuerySeqScans,
        peakActiveConnections,
        leakedReservedRows,
      },
      supabaseEbsDbVerdict: evaluation.verdict,
      verdictReasons: evaluation.reasons,
    };
  } finally {
    // Clean up synthetic active credentials/grants/runs (never disable WORM triggers).
    try {
      if (engineRunId) {
        await sql`DELETE FROM public.agent_engine_runs WHERE id = ${engineRunId}::uuid`;
      }
      if (grantId) {
        await sql`
          UPDATE public.customer_authorization_grants
          SET status = 'CONSUMED'
          WHERE id = ${grantId}::uuid AND status = 'ACTIVE'
        `;
      }
      if (keyVersionId) {
        await sql`
          UPDATE public.api_key_versions
          SET status = 'DELETED',
              local_state = 'deleted',
              encrypted_key = NULL,
              iv = NULL,
              auth_tag = NULL,
              ciphertext_nulled_at = now(),
              updated_at = now()
          WHERE id = ${keyVersionId}::uuid AND status = 'ACTIVE'
        `;
      }
    } catch (cleanupErr) {
      console.error(`WARN: synthetic benchmark cleanup error: ${(cleanupErr as Error).message}`);
    }
    await sql.end();
  }
}

async function main() {
  const modeArg =
    process.argv.find((a) => a.startsWith("--mode="))?.split("=")[1] ??
    "host-local";
  const outboxDirArg = process.argv
    .find((a) => a.startsWith("--outbox-dir="))
    ?.slice("--outbox-dir=".length);
  const iterArg = Number(
    process.argv.find((a) => a.startsWith("--iterations="))?.split("=")[1] ??
      (modeArg === "supabase-ebs" ? "30" : "100"),
  );

  if (modeArg === "supabase-ebs") {
    const dsn =
      process.env.OPENCODE_W10_SUPABASE_EBS_URL ??
      process.env.DATABASE_URL_POOLER ??
      process.env.DATABASE_URL ??
      "";
    const iterations =
      Number.isSafeInteger(iterArg) && iterArg >= 6 && iterArg <= 500
        ? iterArg
        : 30;
    const result = await runSupabaseEbs(dsn, iterations);
    console.log(JSON.stringify(result, null, 2));
    if (result.supabaseEbsDbVerdict === "FAIL") {
      process.exit(1);
    }
    return;
  }

  if (modeArg !== "host-local") {
    console.error(
      `REFUSED: unknown --mode=${modeArg} (expected host-local|supabase-ebs)`,
    );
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
}

const isMainModule =
  Boolean(process.argv[1]) &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);

if (isMainModule) {
  main().catch((err) => {
    console.error(err);
    process.exit(1);
  });
}
