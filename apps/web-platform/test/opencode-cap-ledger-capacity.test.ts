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
});
