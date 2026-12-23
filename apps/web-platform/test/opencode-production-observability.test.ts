import { afterEach, describe, expect, it } from "vitest";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import {
  OPENCODE_OUTBOX_LIMIT_VERSION,
  OPENCODE_OUTBOX_DEFAULT_MAX_BYTES,
  sanitizeOutboxJsonlField,
  createOpencodeTelemetryOutbox,
  OpencodeOutboxFullError,
} from "../server/opencode-telemetry-outbox";
import { emitOpencodeTelemetrySyntheticHeartbeat } from "../server/opencode-telemetry-synthetic-writer";
import { scrubSentryEvent } from "../server/sentry-scrub";
import { REDACTED_OPENROUTER_KEY } from "../server/pii-redact";

const cleanupDirs: string[] = [];

afterEach(() => {
  while (cleanupDirs.length > 0) {
    rmSync(cleanupDirs.pop()!, { recursive: true, force: true });
  }
});

describe("opencode-telemetry-outbox & scrubbing (W17 / W41 / Security MECH-2)", () => {
  it("strips control characters and U+2028/U+2029 line separators from JSONL fields", () => {
    const raw = "ok\nline2\r\t\u0000\u001f\u007f\u2028sep\u2029end";
    const clean = sanitizeOutboxJsonlField(raw);
    // eslint-disable-next-line no-control-regex -- intentional verification of C0/DEL + Unicode separator strip
    expect(clean).not.toMatch(/[\x00-\x1f\x7f\u2028\u2029]/);
    expect(clean).toContain("ok");
    expect(clean).toContain("end");
  });

  it("appends durable fsync'd pre-reservation, pre-dispatch, and post-dispatch JSONL records and fails closed at 512 MiB default limit", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "opencode-outbox-"));
    cleanupDirs.push(dir);
    expect(OPENCODE_OUTBOX_LIMIT_VERSION).toBe("w17-outbox-v2");
    expect(OPENCODE_OUTBOX_DEFAULT_MAX_BYTES).toBe(512 * 1024 * 1024);

    const outbox = createOpencodeTelemetryOutbox({
      outboxDir: dir,
      maxBytes: 1024,
    });

    const r1 = outbox.append({
      phase: "pre_reservation",
      eventType: "AUTHORIZATION_CHECKED",
      workspaceId: "ws-1",
      attemptId: "att-1",
      details: {
        note: "line1\nwith sk-or-v1-should-be-scrubbed-now",
        founderId: "33333333-3333-4333-8333-333333333333",
      },
    });
    const r2 = outbox.append({
      phase: "pre_dispatch",
      eventType: "DISPATCH_INTENT",
      workspaceId: "ws-1",
      attemptId: "att-1",
      details: { reservationId: "res-1" },
    });
    const r3 = outbox.append({
      phase: "post_dispatch",
      eventType: "SETTLEMENT_RECORDED",
      workspaceId: "ws-1",
      attemptId: "att-1",
      details: { status: "SETTLED" },
    });

    expect(r1.sequence).toBe(1);
    expect(r2.sequence).toBe(2);
    expect(r3.sequence).toBe(3);

    const rawLog = readFileSync(outbox.filePath, "utf8");
    const lines = rawLog.trim().split("\n");
    expect(lines).toHaveLength(3);
    expect(rawLog).not.toContain("sk-or-v1-should-be-scrubbed-now");
    expect(rawLog).not.toContain("33333333-3333-4333-8333-333333333333");
    expect(rawLog).toContain(REDACTED_OPENROUTER_KEY);

    // Exhaust 1024-byte cap -> must refuse fail-closed with OpencodeOutboxFullError
    expect(() => {
      for (let i = 0; i < 20; i++) {
        outbox.append({
          phase: "pre_dispatch",
          eventType: "DISPATCH_INTENT",
          workspaceId: "ws-1",
          attemptId: `att-overflow-${i}`,
          details: { pad: "x".repeat(120) },
        });
      }
    }).toThrow(OpencodeOutboxFullError);
  });

  it("rotates segments without silently dropping undrained bytes and reclaims only explicitly drained segments", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "opencode-outbox-rot-"));
    cleanupDirs.push(dir);

    const outbox = createOpencodeTelemetryOutbox({
      outboxDir: dir,
      maxBytes: 2400,
      segmentMaxBytes: 700,
    });

    const receipts = [];
    for (let i = 0; i < 5; i++) {
      receipts.push(
        outbox.append({
          phase: "pre_dispatch",
          eventType: "ROTATION_SAMPLE",
          workspaceId: "ws-rot",
          attemptId: `att-rot-${i}`,
          details: {
            idx: i,
            note: "sk-or-v1-must-stay-scrubbed-across-segments",
            founderId: "33333333-3333-4333-8333-333333333333",
            pad: "r".repeat(120),
          },
        }),
      );
    }

    const rotatedBefore = outbox.listRotatedSegments();
    expect(rotatedBefore.length).toBeGreaterThanOrEqual(2);
    // Every rotated segment retains scrubbing and pseudonymization parity.
    for (const seg of rotatedBefore) {
      const text = readFileSync(seg.filePath, "utf8");
      expect(text).not.toContain("sk-or-v1-must-stay-scrubbed-across-segments");
      expect(text).not.toContain("33333333-3333-4333-8333-333333333333");
      expect(text).toContain(REDACTED_OPENROUTER_KEY);
    }

    // Total undrained bytes across active + rotated segments still enforce maxBytes fail-closed (no silent overwrite).
    const bytesBeforeOverflow = outbox.currentBytes();
    expect(bytesBeforeOverflow).toBeGreaterThan(700);
    expect(() => {
      for (let i = 0; i < 10; i++) {
        outbox.append({
          phase: "post_dispatch",
          eventType: "ROTATION_OVERFLOW",
          workspaceId: "ws-rot",
          attemptId: `att-rot-over-${i}`,
          details: { pad: "z".repeat(250) },
        });
      }
    }).toThrow(OpencodeOutboxFullError);
    expect(outbox.listRotatedSegments().length).toBeGreaterThanOrEqual(rotatedBefore.length);

    // Explicit drain acknowledgment reclaims only segments whose maxSequence <= upToSequence.
    const drainedBoundary = rotatedBefore[0].maxSequence;
    const pruned = outbox.pruneDrainedSegments(drainedBoundary);
    expect(pruned.removedCount).toBe(1);
    expect(pruned.reclaimedBytes).toBeGreaterThan(0);
    expect(outbox.currentBytes()).toBeLessThan(2400);

    // After reclaiming drained space, appends succeed again.
    const afterPrune = outbox.append({
      phase: "post_dispatch",
      eventType: "POST_PRUNE_OK",
      workspaceId: "ws-rot",
      attemptId: "att-post-prune",
      details: { ok: true },
    });
    expect(afterPrune.sequence).toBeGreaterThan(receipts[receipts.length - 1].sequence);
  });

  it("W41 sole synthetic producer writes through the real outbox chain with deterministic heartbeat id", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "opencode-synth-"));
    cleanupDirs.push(dir);
    const outbox = createOpencodeTelemetryOutbox({ outboxDir: dir });

    const hb = emitOpencodeTelemetrySyntheticHeartbeat({
      outbox,
      correlationId: "w41-heartbeat-2026-12-22T22:00:00Z",
    });
    expect(hb.ok).toBe(true);
    expect(hb.outboxSequence).toBe(1);
    expect(hb.limitVersion).toBe(OPENCODE_OUTBOX_LIMIT_VERSION);

    const lines = readFileSync(outbox.filePath, "utf8").trim().split("\n");
    expect(lines).toHaveLength(1);
    const parsed = JSON.parse(lines[0]) as { eventType: string; details: { correlationId: string } };
    expect(parsed.eventType).toBe("SYNTHETIC_HEARTBEAT");
    expect(parsed.details.correlationId).toBe("w41-heartbeat-2026-12-22T22:00:00Z");
  });

  it("Security MECH-2: sentry-scrub scrubs sk-or- keys and pseudonymizes actorUserId & credentialOwnerUserId", () => {
    const scrubbed = scrubSentryEvent({
      message: "Broker failure with sk-or-v1-0123456789abcdef and user@example.test",
      extra: {
        actorUserId: "33333333-3333-4333-8333-333333333333",
        credentialOwnerUserId: "44444444-4444-4444-8444-444444444444",
        OPENROUTER_API_KEY: "sk-or-v1-secret",
        capabilityToken: "a".repeat(64),
        rawKey: "sk-or-v1-raw",
      },
    });
    expect(scrubbed.message).not.toContain("sk-or-v1-");
    expect(scrubbed.message).toContain(REDACTED_OPENROUTER_KEY);
    expect(scrubbed.message).not.toContain("user@example.test");
    const extra = scrubbed.extra as Record<string, unknown>;
    expect(extra.actorUserId).toBeUndefined();
    expect(extra.credentialOwnerUserId).toBeUndefined();
    expect(typeof extra.actorUserIdHash).toBe("string");
    expect(typeof extra.credentialOwnerUserIdHash).toBe("string");
    expect(extra.OPENROUTER_API_KEY).toBe("[Redacted]");
    expect(extra.capabilityToken).toBe("[Redacted]");
    expect(extra.rawKey).toBe("[Redacted]");
  });
});
