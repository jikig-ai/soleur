/**
 * Authoritative `opencode.broker.v1` wire protocol, length-prefixed binary UDS
 * framing codec (`[u32be length][u8 frameType][payload]`), and closed ARCH-04
 * error & provider-operation unions (CTO T43 / ARCH-04 / ARCH-05).
 *
 * Pure leaf module: imports ZERO app/Sentry/Supabase/Next/encryption modules so
 * supervisor, sidecar, plugin, and app client closures stay strictly minimal.
 */
export const OPENCODE_BROKER_PROTOCOL_VERSION = "opencode.broker.v1" as const;
export const OPENCODE_BROKER_PLACEHOLDER =
  "soleur-broker-placeholder-v1" as const;
export const OPENCODE_BROKER_CUSTOM_PROVIDER_ID = "soleur-openrouter" as const;

export const OPENCODE_BROKER_MAX_CONTROL_FRAME_BYTES = 1_048_576; // 1 MiB
export const OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES = 262_144; // 256 KiB

export const OPENCODE_BROKER_FRAME_TYPES = Object.freeze({
  CONTROL_REQ: 0x01,
  CONTROL_RES: 0x02,
  STREAM_OPEN: 0x03,
  STREAM_HEAD: 0x04,
  STREAM_CHUNK: 0x05,
  STREAM_END: 0x06,
  STREAM_ERROR: 0x07,
  CANCEL: 0x08,
} as const);

export type OpencodeBrokerFrameType =
  (typeof OPENCODE_BROKER_FRAME_TYPES)[keyof typeof OPENCODE_BROKER_FRAME_TYPES];

const VALID_FRAME_TYPES = new Set<number>(
  Object.values(OPENCODE_BROKER_FRAME_TYPES),
);

export const OPENCODE_BROKER_ERROR_CODES = Object.freeze([
  "credential_lifecycle_required",
  "capability_rejected",
  "attempt_mismatch",
  "attempt_respawn_forbidden",
  "forbidden_retry_attempt",
  "provider_substitution_denied",
  "model_substitution_denied",
  "baseurl_substitution_denied",
  "egress_path_denied",
  "websocket_transport_denied",
  "non_placeholder_key_denied",
  "cap_reservation_denied",
  "broker_framing_error",
  "broker_unavailable",
  "upstream_error",
] as const);

export type OpencodeBrokerErrorCode =
  (typeof OPENCODE_BROKER_ERROR_CODES)[number];

/**
 * ARCH-04 closed set of allowed non-credential-bearing local operations in v1.
 */
export const OPENCODE_ALLOWED_PROVIDER_OPERATIONS = Object.freeze([
  "attempt.read_local_status",
  "attempt.cancel_local",
] as const);

export type OpencodeAllowedProviderOperation =
  (typeof OPENCODE_ALLOWED_PROVIDER_OPERATIONS)[number];

/**
 * ARCH-04 closed set of credential-bearing provider admin operations excluded
 * until a separately reviewed `credential_lifecycle` scope exists.
 */
export const OPENCODE_EXCLUDED_CREDENTIAL_LIFECYCLE_OPERATIONS = Object.freeze([
  "provider.key.read",
  "provider.key.revoke",
  "provider.key.delete",
  "provider.attempt.cancel",
  "provider.attempt.usage",
] as const);

export type OpencodeExcludedProviderOperation =
  (typeof OPENCODE_EXCLUDED_CREDENTIAL_LIFECYCLE_OPERATIONS)[number];

const ALLOWED_PROVIDER_OPS_SET = new Set<string>(
  OPENCODE_ALLOWED_PROVIDER_OPERATIONS,
);
const EXCLUDED_PROVIDER_OPS_SET = new Set<string>(
  OPENCODE_EXCLUDED_CREDENTIAL_LIFECYCLE_OPERATIONS,
);

export function isAllowedProviderOperation(
  op: string,
): op is OpencodeAllowedProviderOperation {
  return ALLOWED_PROVIDER_OPS_SET.has(op);
}

export function isCredentialLifecycleExcludedOperation(
  op: string,
): op is OpencodeExcludedProviderOperation {
  return EXCLUDED_PROVIDER_OPS_SET.has(op);
}

export class OpencodeBrokerFramingError extends Error {
  readonly code = "broker_framing_error" as const;

  constructor(message: string) {
    super(message);
    this.name = "OpencodeBrokerFramingError";
  }
}

export interface DecodedBrokerFrame {
  readonly frameType: OpencodeBrokerFrameType;
  readonly payload: Buffer;
}

function maxPayloadBytesForFrameType(frameType: OpencodeBrokerFrameType): number {
  if (frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_CHUNK) {
    return OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES;
  }
  return OPENCODE_BROKER_MAX_CONTROL_FRAME_BYTES;
}

/**
 * Encode one frame as `[u32be length][u8 frameType][payload]`, where `length`
 * equals `1 + payload.length` (the frameType byte plus payload bytes).
 */
export function encodeBrokerFrame(
  frameType: OpencodeBrokerFrameType,
  payload: Buffer,
): Buffer {
  if (!VALID_FRAME_TYPES.has(frameType)) {
    throw new OpencodeBrokerFramingError(
      `Unsupported broker frame type 0x${frameType.toString(16)}`,
    );
  }
  const maxPayload = maxPayloadBytesForFrameType(frameType);
  if (payload.length > maxPayload) {
    throw new OpencodeBrokerFramingError(
      `Broker frame payload ${payload.length} exceeds limit ${maxPayload}`,
    );
  }
  const header = Buffer.allocUnsafe(5);
  header.writeUInt32BE(1 + payload.length, 0);
  header.writeUInt8(frameType, 4);
  return payload.length === 0 ? header : Buffer.concat([header, payload]);
}

/**
 * Streaming length-prefixed binary UDS frame decoder with strict pre-allocation
 * frame-type and payload-length enforcement (T43).
 */
export function createBrokerFrameDecoder() {
  let buffered: Buffer = Buffer.alloc(0);

  return {
    push(chunk: Buffer): DecodedBrokerFrame[] {
      if (chunk.length === 0) return [];
      buffered =
        buffered.length === 0
          ? Buffer.from(chunk)
          : Buffer.concat([buffered, chunk]);

      const frames: DecodedBrokerFrame[] = [];
      while (buffered.length >= 5) {
        const bodyLen = buffered.readUInt32BE(0);
        if (bodyLen < 1) {
          buffered = Buffer.alloc(0);
          throw new OpencodeBrokerFramingError(
            "Invalid zero-length broker frame",
          );
        }
        const frameType = buffered.readUInt8(4);
        if (!VALID_FRAME_TYPES.has(frameType)) {
          buffered = Buffer.alloc(0);
          throw new OpencodeBrokerFramingError(
            `Unknown broker frame type 0x${frameType.toString(16)}`,
          );
        }
        const payloadLen = bodyLen - 1;
        const maxPayload = maxPayloadBytesForFrameType(
          frameType as OpencodeBrokerFrameType,
        );
        if (payloadLen > maxPayload) {
          buffered = Buffer.alloc(0);
          throw new OpencodeBrokerFramingError(
            `Broker frame payload ${payloadLen} exceeds max ${maxPayload}`,
          );
        }

        const totalFrameLen = 4 + bodyLen;
        if (buffered.length < totalFrameLen) {
          break;
        }
        const payload = Buffer.from(buffered.subarray(5, totalFrameLen));
        buffered =
          buffered.length === totalFrameLen
            ? Buffer.alloc(0)
            : Buffer.from(buffered.subarray(totalFrameLen));

        frames.push({
          frameType: frameType as OpencodeBrokerFrameType,
          payload,
        });
      }
      return frames;
    },
  };
}
