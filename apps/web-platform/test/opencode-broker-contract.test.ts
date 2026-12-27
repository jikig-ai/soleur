import { describe, expect, it } from "vitest";
import {
  OPENCODE_BROKER_PROTOCOL_VERSION,
  OPENCODE_BROKER_PLACEHOLDER,
  OPENCODE_BROKER_CUSTOM_PROVIDER_ID,
  OPENCODE_BROKER_MAX_CONTROL_FRAME_BYTES,
  OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES,
  OPENCODE_BROKER_FRAME_TYPES,
  OPENCODE_BROKER_ERROR_CODES,
  OPENCODE_ALLOWED_PROVIDER_OPERATIONS,
  OPENCODE_EXCLUDED_CREDENTIAL_LIFECYCLE_OPERATIONS,
  buildBrokerAttemptSocketPath,
  encodeBrokerFrame,
  createBrokerFrameDecoder,
  isAllowedProviderOperation,
  isCredentialLifecycleExcludedOperation,
  OpencodeBrokerFramingError,
} from "../server/opencode-broker-contract";

describe("opencode-broker-contract (W08 / T43 / ARCH-04)", () => {
  it("exports frozen protocol constants, frame types 0x01-0x08, and ARCH-04 closed unions", () => {
    expect(OPENCODE_BROKER_PROTOCOL_VERSION).toBe("opencode.broker.v1");
    expect(OPENCODE_BROKER_PLACEHOLDER).toBe("soleur-broker-placeholder-v1");
    expect(OPENCODE_BROKER_CUSTOM_PROVIDER_ID).toBe("soleur-openrouter");
    expect(OPENCODE_BROKER_MAX_CONTROL_FRAME_BYTES).toBe(1_048_576);
    expect(OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES).toBe(262_144);
    expect(OPENCODE_BROKER_FRAME_TYPES).toEqual({
      CONTROL_REQ: 0x01,
      CONTROL_RES: 0x02,
      STREAM_OPEN: 0x03,
      STREAM_HEAD: 0x04,
      STREAM_CHUNK: 0x05,
      STREAM_END: 0x06,
      STREAM_ERROR: 0x07,
      CANCEL: 0x08,
    });
    expect(OPENCODE_BROKER_ERROR_CODES).toContain("credential_lifecycle_required");
    expect(OPENCODE_BROKER_ERROR_CODES).toContain("attempt_mismatch");
    expect(OPENCODE_BROKER_ERROR_CODES).toContain("forbidden_retry_attempt");
    expect(OPENCODE_BROKER_ERROR_CODES).toContain("capability_rejected");
    expect(OPENCODE_ALLOWED_PROVIDER_OPERATIONS).toEqual([
      "attempt.read_local_status",
      "attempt.cancel_local",
    ]);
    expect(OPENCODE_EXCLUDED_CREDENTIAL_LIFECYCLE_OPERATIONS).toContain(
      "provider.key.revoke",
    );
    expect(OPENCODE_EXCLUDED_CREDENTIAL_LIFECYCLE_OPERATIONS).toContain(
      "provider.attempt.usage",
    );
  });

  it("round-trips binary UDS frames across arbitrary chunk splits", () => {
    const f1 = encodeBrokerFrame(
      OPENCODE_BROKER_FRAME_TYPES.CONTROL_REQ,
      Buffer.from(JSON.stringify({ op: "validate", protocol: "opencode.broker.v1" })),
    );
    const f2 = encodeBrokerFrame(
      OPENCODE_BROKER_FRAME_TYPES.STREAM_CHUNK,
      Buffer.from("data: {\"delta\":\"hi\"}\n\n"),
    );
    const f3 = encodeBrokerFrame(OPENCODE_BROKER_FRAME_TYPES.CANCEL, Buffer.alloc(0));

    const wire = Buffer.concat([f1, f2, f3]);
    const decoder = createBrokerFrameDecoder();
    const received: Array<{ frameType: number; payload: Buffer }> = [];

    // Feed 3 bytes at a time to verify partial-header and partial-payload buffering
    for (let i = 0; i < wire.length; i += 3) {
      for (const frame of decoder.push(wire.subarray(i, i + 3))) {
        received.push(frame);
      }
    }

    expect(received).toHaveLength(3);
    expect(received[0].frameType).toBe(0x01);
    expect(JSON.parse(received[0].payload.toString("utf8"))).toEqual({
      op: "validate",
      protocol: "opencode.broker.v1",
    });
    expect(received[1].frameType).toBe(0x05);
    expect(received[1].payload.toString("utf8")).toContain("hi");
    expect(received[2].frameType).toBe(0x08);
    expect(received[2].payload.length).toBe(0);
  });

  it("rejects unknown frame types and oversize frames BEFORE allocating payload buffers", () => {
    // Unknown frame type 0x99
    const badType = Buffer.alloc(5);
    badType.writeUInt32BE(1, 0);
    badType.writeUInt8(0x99, 4);
    expect(() => createBrokerFrameDecoder().push(badType)).toThrow(
      OpencodeBrokerFramingError,
    );

    // Oversize control frame (> 1 MiB)
    const bigControl = Buffer.alloc(5);
    bigControl.writeUInt32BE(OPENCODE_BROKER_MAX_CONTROL_FRAME_BYTES + 2, 0);
    bigControl.writeUInt8(OPENCODE_BROKER_FRAME_TYPES.CONTROL_REQ, 4);
    expect(() => createBrokerFrameDecoder().push(bigControl)).toThrow(
      OpencodeBrokerFramingError,
    );

    // Oversize stream chunk (> 256 KiB)
    const bigChunk = Buffer.alloc(5);
    bigChunk.writeUInt32BE(OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES + 2, 0);
    bigChunk.writeUInt8(OPENCODE_BROKER_FRAME_TYPES.STREAM_CHUNK, 4);
    expect(() => createBrokerFrameDecoder().push(bigChunk)).toThrow(
      OpencodeBrokerFramingError,
    );
  });

  it("classifies ARCH-04 provider operations fail-closed", () => {
    expect(isAllowedProviderOperation("attempt.read_local_status")).toBe(true);
    expect(isAllowedProviderOperation("attempt.cancel_local")).toBe(true);
    expect(isAllowedProviderOperation("provider.key.revoke")).toBe(false);
    expect(isCredentialLifecycleExcludedOperation("provider.key.revoke")).toBe(true);
    expect(isCredentialLifecycleExcludedOperation("provider.attempt.usage")).toBe(true);
  });

  it("buildBrokerAttemptSocketPath enforces attemptId regex, UTF-8 byte math, and < 107 byte Linux sun_path limit", () => {
    const ok = buildBrokerAttemptSocketPath(
      "/var/lib/soleur/opencode-broker-sock",
      "att_123-abc",
      "a".repeat(32),
    );
    expect(ok).toBe(
      `/var/lib/soleur/opencode-broker-sock/a-att_123-abc-${"a".repeat(32)}.sock`,
    );
    expect(Buffer.byteLength(ok, "utf8")).toBeLessThan(107);

    // Invalid attemptId characters fail closed
    expect(() =>
      buildBrokerAttemptSocketPath("/tmp", "../escape", "a".repeat(32)),
    ).toThrow(/attemptId/);

    // Multi-byte UTF-8 socketDir exceeding Linux sun_path limit fails closed
    const utf8LongDir = `/tmp/${"é".repeat(40)}`; // 5 + 80 = 85 UTF-8 bytes
    expect(() =>
      buildBrokerAttemptSocketPath(utf8LongDir, "att-1", "a".repeat(32)),
    ).toThrow(/sun_path/);
  });
});
