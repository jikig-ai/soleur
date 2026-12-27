import {
  OPENCODE_OUTBOX_LIMIT_VERSION,
  createOpencodeTelemetryOutbox,
  type OpencodeTelemetryOutbox,
} from "./opencode-telemetry-outbox";

export interface EmitSyntheticHeartbeatInput {
  readonly correlationId: string;
  readonly outbox?: OpencodeTelemetryOutbox;
}

export interface EmitSyntheticHeartbeatResult {
  readonly ok: true;
  readonly correlationId: string;
  readonly outboxSequence: number;
  readonly limitVersion: typeof OPENCODE_OUTBOX_LIMIT_VERSION;
  readonly payloadSha256: string;
}

let cachedDefaultOutbox: OpencodeTelemetryOutbox | null = null;

function getDefaultOutbox(): OpencodeTelemetryOutbox {
  if (!cachedDefaultOutbox) {
    const outboxDir =
      process.env.OPENCODE_TELEMETRY_OUTBOX_DIR ||
      "/var/lib/soleur/opencode-telemetry-outbox";
    cachedDefaultOutbox = createOpencodeTelemetryOutbox({ outboxDir });
  }
  return cachedDefaultOutbox;
}

/**
 * Sole W41 synthetic telemetry producer (DS-10 / CFO ARCH-08).
 *
 * Emits a synthetic heartbeat strictly through the real host-local durable
 * outbox chain (`opencode-telemetry-outbox.ts`). Neither the HTTP adapter
 * (`/api/internal/opencode-telemetry-synthetic`) nor shell/GHA callers may
 * emit independently.
 */
export function emitOpencodeTelemetrySyntheticHeartbeat(
  input: EmitSyntheticHeartbeatInput,
): EmitSyntheticHeartbeatResult {
  const correlationId = input.correlationId.trim();
  if (!correlationId || correlationId.length > 128) {
    throw new Error("Invalid synthetic heartbeat correlationId");
  }
  const outbox = input.outbox ?? getDefaultOutbox();
  const receipt = outbox.append({
    phase: "post_dispatch",
    eventType: "SYNTHETIC_HEARTBEAT",
    workspaceId: "synthetic-deadman",
    attemptId: correlationId,
    details: {
      correlationId,
      producer: "opencode-telemetry-synthetic-writer",
    },
  });
  return {
    ok: true,
    correlationId,
    outboxSequence: receipt.sequence,
    limitVersion: receipt.limitVersion,
    payloadSha256: receipt.payloadSha256,
  };
}
