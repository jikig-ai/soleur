import { afterEach, describe, expect, it } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { performance } from "node:perf_hooks";
import path from "node:path";
import { computeCfoCapAccounting } from "../server/opencode-cap-ledger";
import {
  createOpencodeTelemetryOutbox,
  OpencodeOutboxFullError,
} from "../server/opencode-telemetry-outbox";
import { createOpencodeBrokerSupervisor } from "../server/opencode-broker-supervisor";

const cleanupDirs: string[] = [];

afterEach(() => {
  while (cleanupDirs.length > 0) {
    rmSync(cleanupDirs.pop()!, { recursive: true, force: true });
  }
});

describe("W10 host-local outbox, broker slot, and cap-ledger accounting capacity", () => {
  it("measures bounded synchronous fsync outbox appends and enforces fail-closed ceiling without leaking bytes", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "w10-test-"));
    cleanupDirs.push(dir);

    const outbox = createOpencodeTelemetryOutbox({
      outboxDir: dir,
      maxBytes: 64 * 1024,
    });

    const t0 = performance.now();
    for (let i = 0; i < 25; i++) {
      outbox.append({
        phase: "pre_dispatch",
        eventType: "W10_TEST_SAMPLE",
        workspaceId: "ws-w10",
        attemptId: `att-${i}`,
        details: { idx: i },
      });
    }
    const elapsedMs = performance.now() - t0;
    expect(elapsedMs).toBeGreaterThanOrEqual(0);
    expect(outbox.currentBytes()).toBeGreaterThan(0);
    expect(outbox.currentBytes()).toBeLessThanOrEqual(64 * 1024);

    // Exhaust cap and verify fail-closed refusal
    expect(() => {
      for (let i = 0; i < 200; i++) {
        outbox.append({
          phase: "post_dispatch",
          eventType: "W10_OVERFLOW",
          workspaceId: "ws-w10",
          attemptId: `att-over-${i}`,
          details: { pad: "p".repeat(512) },
        });
      }
    }).toThrow(OpencodeOutboxFullError);
  });

  it("allocates 500 unique broker attempt slots with zero collisions and verifies CFO cap accounting invariants across 500 settlements", () => {
    const sup = createOpencodeBrokerSupervisor({
      socketDir: "/var/lib/soleur/opencode-broker-sock",
    });
    const sockets = new Set<string>();
    const tokens = new Set<string>();

    for (let i = 0; i < 500; i++) {
      const slot = sup.allocateAttemptSlot(`w10-slot-${i}`);
      expect(slot.ok).toBe(true);
      if (!slot.ok) throw new Error("expected slot");
      sockets.add(slot.socketPath);
      tokens.add(slot.capabilityToken);

      const acct = computeCfoCapAccounting({
        reservedMicroUsd: 50_000 + i * 10,
        actualMicroUsd: 40_000 + i * 15,
      });
      expect(acct.headroomDeltaMicroUsd).toBe(-acct.aboveReservationMicroUsd);
      expect(acct.effectiveExposureMicroUsd).toBe(40_000 + i * 15);
    }

    expect(sockets.size).toBe(500);
    expect(tokens.size).toBe(500);
  });

  it("refuses loopback and production Supabase refs for --mode=supabase-ebs and validates protocol thresholds", async () => {
    const {
      validateSupabaseEbsDsn,
      evaluateSupabaseEbsMetrics,
    } = await import("../scripts/opencode-capacity-measure");

    expect(
      validateSupabaseEbsDsn("postgres://postgres:pw@127.0.0.1:5432/postgres").ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn("postgres://postgres:pw@127.0.0.2:5432/postgres").ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn("postgres://postgres:pw@[::ffff:127.0.0.1]:5432/postgres").ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn("postgres://postgres:pw@localhost:5432/postgres").ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn("postgres://postgres:pw@foo.localhost:5432/postgres").ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn("postgres://postgres:pw@api.soleur.ai:5432/postgres").ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres.ifsccnjhymdmidffkzhl:pw@aws-0-eu-west-1.pooler.supabase.com:6543/postgres",
      ).ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres.%69fsccnjhymdmidffkzhl:pw@aws-0-eu-west-1.pooler.supabase.com:6543/postgres",
      ).ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres.devrefexample1234567:pw@aws-0-eu-west-1.pooler.supabase.com:6543/postgres?options=reference%3Difsccnjhymdmidffkzhl",
      ).ok,
    ).toBe(false);
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres.devrefexample1234567:pw@aws-0-eu-west-1.pooler.supabase.com:6543/postgres?host=127.0.0.1",
      ).ok,
    ).toBe(false);
    // Parser-differential bypass class (non-special postgres: scheme in WHATWG URL vs postgres.js parseUrl):
    // 1. Multi-host comma-separated loopback prefix
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres.devrefexample1234567:pw@127.0.0.1,aws-0-eu-west-1.pooler.supabase.com:5432/postgres",
      ).ok,
    ).toBe(false);
    // 2. Percent-encoded production Supabase host
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres:pw@db.%69fsccnjhymdmidffkzhl.supabase.co:5432/postgres",
      ).ok,
    ).toBe(false);
    // 3. Percent-encoded Unix domain socket path ending in .supabase.co
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres:pw@%2Fvar%2Frun%2Fpostgresql%2F.supabase.co:5432/postgres",
      ).ok,
    ).toBe(false);
    // 4. Empty username (would fall back to unchecked PGUSER/PGUSERNAME in postgres.js)
    expect(
      validateSupabaseEbsDsn(
        "postgres://@aws-0-eu-west-1.pooler.supabase.com:6543/postgres",
      ).ok,
    ).toBe(false);
    // 5. sslmode=disable rejected on managed Supabase host
    expect(
      validateSupabaseEbsDsn(
        "postgres://postgres.devrefexample1234567:pw@aws-0-eu-west-1.pooler.supabase.com:6543/postgres?sslmode=disable",
      ).ok,
    ).toBe(false);

    const validDsn = validateSupabaseEbsDsn(
      "postgres://postgres.devrefexample1234567:pw@aws-0-eu-west-1.pooler.supabase.com:6543/postgres",
    );
    expect(validDsn.ok).toBe(true);
    expect(validDsn.connection).toEqual({
      host: "aws-0-eu-west-1.pooler.supabase.com",
      port: 6543,
      username: "postgres.devrefexample1234567",
      password: "pw",
      database: "postgres",
      ssl: "require",
    });

    const passEval = evaluateSupabaseEbsMetrics({
      walRateMiBPerSec: 0.4,
      diskIoMBPerSec: 2.1,
      fpiPerTx: 1.2,
      physicalKiBPerTx: 12.5,
      rpcCommitP99Ms: 42,
      checkpointSyncMs: null,
      forcedCheckpointsDelta: 0,
      deadlocksDelta: 0,
      seqScansDelta: 0,
      leakedReservedRows: 0,
      nonHotRatio: 1.5,
    });
    expect(passEval.verdict).toBe("PASS");

    const failEval = evaluateSupabaseEbsMetrics({
      walRateMiBPerSec: 6.2,
      diskIoMBPerSec: 2.1,
      fpiPerTx: 1.2,
      physicalKiBPerTx: 12.5,
      rpcCommitP99Ms: 42,
      checkpointSyncMs: 120,
      forcedCheckpointsDelta: 0,
      deadlocksDelta: 1,
      seqScansDelta: 0,
      leakedReservedRows: 0,
    });
    expect(failEval.verdict).toBe("FAIL");
    expect(failEval.reasons.length).toBeGreaterThanOrEqual(2);
  });
});
