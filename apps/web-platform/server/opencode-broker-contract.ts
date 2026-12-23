import { randomBytes } from "node:crypto";
import path from "node:path";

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
export const OPENCODE_BROKER_MAX_SUN_PATH_BYTES = 107;
export const OPENCODE_BROKER_ATTEMPT_ID_PATTERN = /^[a-zA-Z0-9_-]{1,64}$/;
const BROKER_RAND_HEX_PATTERN = /^[0-9a-f]{32}$/;

/**
 * Derive an unguessable per-attempt Unix socket path
 * (`a-<attemptId>-<128bit-rand>.sock`) bounded strictly below Linux's 108-byte
 * `sockaddr_un.sun_path` limit (107 UTF-8 bytes + NUL).
 */
export function buildBrokerAttemptSocketPath(
  socketDir: string,
  attemptId: string,
  randHex?: string,
): string {
  if (typeof socketDir !== "string" || !socketDir || socketDir.includes("\0")) {
    throw new Error("Broker socketDir must be a non-empty path without NUL");
  }
  if (
    typeof attemptId !== "string" ||
    !OPENCODE_BROKER_ATTEMPT_ID_PATTERN.test(attemptId)
  ) {
    throw new Error(
      "Broker attemptId must match /^[a-zA-Z0-9_-]{1,64}$/",
    );
  }
  const hex = randHex ?? randomBytes(16).toString("hex");
  if (!BROKER_RAND_HEX_PATTERN.test(hex)) {
    throw new Error("Broker randHex must be 32 lowercase hex characters");
  }

  const dirBytes = Buffer.byteLength(socketDir, "utf8");
  // Reserve 41 bytes for `/a-` + `-<32 hex>.sock` inside a 104-byte budget.
  const maxAttemptChars = Math.max(1, Math.min(48, 104 - dirBytes - 41));
  const safeAttempt = attemptId.slice(0, maxAttemptChars);
  const socketPath = path.join(socketDir, `a-${safeAttempt}-${hex}.sock`);
  if (Buffer.byteLength(socketPath, "utf8") >= OPENCODE_BROKER_MAX_SUN_PATH_BYTES) {
    throw new Error(
      `Broker socketDir '${socketDir}' too long for Linux sun_path (${OPENCODE_BROKER_MAX_SUN_PATH_BYTES}-byte limit)`,
    );
  }
  return socketPath;
}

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
 * frame-type and payload-length enforcement (T43) and O(N) chunk accumulation.
 */
export function createBrokerFrameDecoder() {
  let chunks: Buffer[] = [];
  let headOffset = 0;
  let bufferedBytes = 0;
  const headerScratch = Buffer.allocUnsafe(5);

  const reset = () => {
    chunks = [];
    headOffset = 0;
    bufferedBytes = 0;
  };

  return {
    push(chunk: Buffer): DecodedBrokerFrame[] {
      if (chunk.length === 0) return [];
      const pushedIndex = chunks.length;
      chunks.push(chunk);
      bufferedBytes += chunk.length;

      let chunkIdx = 0;
      const advance = (count: number, dest?: Buffer) => {
        let remaining = count;
        let destOffset = 0;
        while (remaining > 0) {
          const c = chunks[chunkIdx];
          const avail = c.length - headOffset;
          const take = Math.min(remaining, avail);
          if (dest) {
            c.copy(dest, destOffset, headOffset, headOffset + take);
            destOffset += take;
          }
          headOffset += take;
          remaining -= take;
          if (headOffset === c.length) {
            chunkIdx++;
            headOffset = 0;
          }
        }
        bufferedBytes -= count;
      };

      const frames: DecodedBrokerFrame[] = [];
      while (bufferedBytes >= 5) {
        let bodyLen: number;
        let frameType: number;
        const first = chunks[chunkIdx];
        if (first.length - headOffset >= 5) {
          bodyLen = first.readUInt32BE(headOffset);
          frameType = first.readUInt8(headOffset + 4);
        } else {
          let copied = 0;
          let ci = chunkIdx;
          let off = headOffset;
          while (copied < 5) {
            const c = chunks[ci];
            const take = Math.min(5 - copied, c.length - off);
            c.copy(headerScratch, copied, off, off + take);
            copied += take;
            ci++;
            off = 0;
          }
          bodyLen = headerScratch.readUInt32BE(0);
          frameType = headerScratch.readUInt8(4);
        }

        if (bodyLen < 1) {
          reset();
          throw new OpencodeBrokerFramingError(
            "Invalid zero-length broker frame",
          );
        }
        if (!VALID_FRAME_TYPES.has(frameType)) {
          reset();
          throw new OpencodeBrokerFramingError(
            `Unknown broker frame type 0x${frameType.toString(16)}`,
          );
        }
        const payloadLen = bodyLen - 1;
        const maxPayload = maxPayloadBytesForFrameType(
          frameType as OpencodeBrokerFrameType,
        );
        if (payloadLen > maxPayload) {
          reset();
          throw new OpencodeBrokerFramingError(
            `Broker frame payload ${payloadLen} exceeds max ${maxPayload}`,
          );
        }

        const totalFrameLen = 4 + bodyLen;
        if (bufferedBytes < totalFrameLen) {
          break;
        }

        advance(5);
        const payload =
          payloadLen === 0 ? Buffer.alloc(0) : Buffer.allocUnsafe(payloadLen);
        if (payloadLen > 0) {
          advance(payloadLen, payload);
        }

        frames.push({
          frameType: frameType as OpencodeBrokerFrameType,
          payload,
        });
      }

      if (bufferedBytes === 0) {
        chunks = [];
        headOffset = 0;
      } else {
        if (chunkIdx > 0) {
          chunks = chunks.slice(chunkIdx);
        }
        const pushedNowAt = pushedIndex - chunkIdx;
        if (headOffset > 0) {
          chunks[0] = Buffer.from(chunks[0].subarray(headOffset));
          headOffset = 0;
          if (pushedNowAt > 0 && pushedNowAt < chunks.length) {
            chunks[pushedNowAt] = Buffer.from(chunks[pushedNowAt]);
          }
        } else if (pushedNowAt >= 0 && pushedNowAt < chunks.length) {
          chunks[pushedNowAt] = Buffer.from(chunks[pushedNowAt]);
        }
      }

      return frames;
    },
  };
}
