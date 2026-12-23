import {
  closeSync,
  constants as fsConstants,
  fsyncSync,
  mkdirSync,
  openSync,
  readdirSync,
  renameSync,
  statSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import path from "node:path";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";
import { redactEmailAddresses } from "./pii-redact";
import { SENSITIVE_LOWER } from "./sensitive-keys";
import { hashUserIdValue } from "./userid-pseudonymize";
import { reportSilentFallback } from "./observability";

const USER_ID_KEYS_LOWER = new Set([
  "userid",
  "user_id",
  "founderid",
  "actoruserid",
  "actor_user_id",
  "credentialowneruserid",
  "credential_owner_user_id",
]);

export const OPENCODE_OUTBOX_LIMIT_VERSION = "w17-outbox-v2" as const;
// 512 MiB (2.50% of 20 GiB volume; OD-12 / W10 remediation clearing >49h S1/S2 floor even at 1.2 KiB/event)
export const OPENCODE_OUTBOX_DEFAULT_MAX_BYTES = 512 * 1024 * 1024;
export const OPENCODE_OUTBOX_DEFAULT_SEGMENT_MAX_BYTES = 32 * 1024 * 1024;

/**
 * Closed static observability op registry for hosted OpenCode production
 * alerts and tag-filtered Sentry monitors (W17 / OBS-02).
 */
export const OPENCODE_OBSERVABILITY_OP_REGISTRY = Object.freeze([
  Object.freeze({
    feature: "opencode-credential-lifecycle",
    op: "mint-candidate",
  }),
  Object.freeze({
    feature: "opencode-credential-lifecycle",
    op: "store-candidate",
  }),
  Object.freeze({
    feature: "opencode-credential-lifecycle",
    op: "promote-version",
  }),
  Object.freeze({
    feature: "opencode-credential-lifecycle",
    op: "revoke-or-delete-local",
  }),
  Object.freeze({
    feature: "opencode-credential-lifecycle",
    op: "read-authoritative-version",
  }),
  Object.freeze({
    feature: "opencode-credential-lifecycle",
    op: "expire-stale-candidates",
  }),
  Object.freeze({
    feature: "opencode-residency-policy",
    op: "load-active-policy",
  }),
  Object.freeze({
    feature: "opencode-residency-policy",
    op: "validate-policy-row",
  }),
  Object.freeze({
    feature: "opencode-residency-policy",
    op: "write-policy",
  }),
  Object.freeze({
    feature: "customer-authorization",
    op: "read-grant",
  }),
  Object.freeze({
    feature: "customer-authorization",
    op: "fresh-membership-db-error",
  }),
  Object.freeze({
    feature: "customer-authorization",
    op: "resolve-workspace-org",
  }),
  Object.freeze({
    feature: "customer-authorization",
    op: "issue-validation-grant",
  }),
  Object.freeze({
    feature: "customer-authorization",
    op: "record-inference-instruction",
  }),
  Object.freeze({
    feature: "customer-authorization",
    op: "withdraw-grant",
  }),
  Object.freeze({
    feature: "opencode-cap-ledger",
    op: "write-budget-policy",
  }),
  Object.freeze({
    feature: "opencode-cap-ledger",
    op: "reserve-cap",
  }),
  Object.freeze({
    feature: "opencode-cap-ledger",
    op: "mark-dispatched",
  }),
  Object.freeze({
    feature: "opencode-cap-ledger",
    op: "settle-cap",
  }),
  Object.freeze({
    feature: "opencode-cap-ledger",
    op: "release-cap",
  }),
  Object.freeze({
    feature: "opencode-telemetry-outbox",
    op: "init-dir-failed",
  }),
  Object.freeze({
    feature: "opencode-telemetry-outbox",
    op: "append-failed",
  }),
  Object.freeze({
    feature: "opencode-telemetry-outbox",
    op: "rotate-failed",
  }),
  Object.freeze({
    feature: "opencode-telemetry-outbox",
    op: "prune-failed",
  }),
  Object.freeze({
    feature: "opencode-telemetry-outbox",
    op: "synthetic-heartbeat-failed",
  }),
] as const);

export type OpencodeOutboxPhase =
  | "pre_reservation"
  | "pre_dispatch"
  | "post_dispatch";

export interface OpencodeOutboxEventInput {
  readonly phase: OpencodeOutboxPhase;
  readonly eventType: string;
  readonly workspaceId: string;
  readonly attemptId: string;
  readonly details: Record<string, unknown>;
}

export interface OpencodeOutboxAppendReceipt {
  readonly sequence: number;
  readonly limitVersion: typeof OPENCODE_OUTBOX_LIMIT_VERSION;
  readonly bytesWritten: number;
  readonly totalBytes: number;
  readonly payloadSha256: string;
}

export interface OpencodeOutboxRotatedSegment {
  readonly filePath: string;
  readonly fileName: string;
  readonly maxSequence: number;
  readonly bytes: number;
}

export interface OpencodeOutboxPruneResult {
  readonly removedCount: number;
  readonly reclaimedBytes: number;
}

export class OpencodeOutboxFullError extends Error {
  readonly code = "opencode_outbox_full" as const;

  constructor(currentBytes: number, maxBytes: number) {
    super(
      `Host-local OpenCode telemetry outbox full (${currentBytes}/${maxBytes} bytes); refusing new requests fail-closed`,
    );
    this.name = "OpencodeOutboxFullError";
  }
}

// Escape-only control and Unicode line separator sanitizer (cq-regex-unicode-separators-escape-only, Security MECH-2).
// eslint-disable-next-line no-control-regex
const JSONL_FORBIDDEN_CHARS_RE = /[\x00-\x1f\x7f\u2028\u2029]/g;

export function sanitizeOutboxJsonlField(value: string): string {
  const scrubbed = redactEmailAddresses(value);
  return scrubbed.replace(JSONL_FORBIDDEN_CHARS_RE, " ");
}

function sanitizeRecursive(value: unknown, depth = 0): unknown {
  if (depth > 8) return "[depth-limit]";
  if (typeof value === "string") return sanitizeOutboxJsonlField(value);
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) {
    return value.map((v) => sanitizeRecursive(v, depth + 1));
  }
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
    const cleanKey = sanitizeOutboxJsonlField(k);
    const lowerKey = cleanKey.toLowerCase();
    if (SENSITIVE_LOWER.has(lowerKey)) {
      out[cleanKey] = "[REDACTED]";
    } else if (USER_ID_KEYS_LOWER.has(lowerKey) && typeof v === "string" && v.length > 0) {
      out[cleanKey] = hashUserIdValue(v);
    } else {
      out[cleanKey] = sanitizeRecursive(v, depth + 1);
    }
  }
  return out;
}

function fsyncDirectory(dirPath: string): void {
  let dirFd: number | null = null;
  try {
    const dirFlags =
      fsConstants.O_RDONLY |
      (fsConstants.O_DIRECTORY ?? 0) |
      (fsConstants.O_NOFOLLOW ?? 0);
    dirFd = openSync(dirPath, dirFlags);
    fsyncSync(dirFd);
  } catch {
    // Some tmpfs/virtual filesystems return EINVAL on directory fsync; file fsync already completed.
  } finally {
    if (dirFd !== null) {
      try {
        closeSync(dirFd);
      } catch {
        // ignore close error
      }
    }
  }
}

function escapeRegExp(literal: string): string {
  return literal.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

export interface OpencodeTelemetryOutboxOptions {
  readonly outboxDir: string;
  readonly fileName?: string;
  readonly maxBytes?: number;
  readonly segmentMaxBytes?: number;
}

export interface OpencodeTelemetryOutbox {
  readonly filePath: string;
  readonly maxBytes: number;
  readonly segmentMaxBytes: number;
  append(input: OpencodeOutboxEventInput): OpencodeOutboxAppendReceipt;
  currentBytes(): number;
  listRotatedSegments(): OpencodeOutboxRotatedSegment[];
  pruneDrainedSegments(upToSequence: number): OpencodeOutboxPruneResult;
}

/**
 * Host-local durable synchronous-fsync JSONL telemetry outbox (W17 / F07 / w17-outbox-v2).
 *
 * Enforces synchronous `writeSync` + `fsyncSync(fd)` + directory fsync,
 * scrubs OpenRouter keys / emails / control chars / U+2028 / U+2029 across
 * active and rotated segments, supports explicit drained-segment reclamation
 * via `pruneDrainedSegments()`, and fails closed with `OpencodeOutboxFullError`
 * when total undrained bytes (active + unpruned rotated segments) would exceed
 * `maxBytes` (default 512 MiB; zero silent overwrite of undrained events).
 */
export function createOpencodeTelemetryOutbox(
  opts: OpencodeTelemetryOutboxOptions,
): OpencodeTelemetryOutbox {
  const maxBytes = opts.maxBytes ?? OPENCODE_OUTBOX_DEFAULT_MAX_BYTES;
  const segmentMaxBytes = Math.min(
    maxBytes,
    opts.segmentMaxBytes ?? OPENCODE_OUTBOX_DEFAULT_SEGMENT_MAX_BYTES,
  );
  const fileName = opts.fileName ?? "opencode-telemetry-outbox.jsonl";
  if (
    !fileName ||
    fileName.includes("/") ||
    fileName.includes("\\") ||
    fileName.includes("..")
  ) {
    throw new Error("Invalid outbox fileName (must be a plain basename)");
  }
  if (!Number.isSafeInteger(maxBytes) || maxBytes <= 0) {
    throw new Error("Invalid outbox maxBytes (must be positive safe integer)");
  }
  if (!Number.isSafeInteger(segmentMaxBytes) || segmentMaxBytes <= 0) {
    throw new Error("Invalid outbox segmentMaxBytes (must be positive safe integer)");
  }
  const filePath = path.join(opts.outboxDir, fileName);
  const ext = path.extname(fileName);
  const stem = ext ? fileName.slice(0, -ext.length) : fileName;
  const segmentPattern = new RegExp(
    `^${escapeRegExp(stem)}\\.seg-(\\d{12})${escapeRegExp(ext)}$`,
  );

  try {
    mkdirSync(opts.outboxDir, { recursive: true, mode: 0o700 });
  } catch (err) {
    reportSilentFallback(null, {
      feature: "opencode-telemetry-outbox",
      op: "init-dir-failed",
      message: "Failed to create host-local OpenCode telemetry outbox directory",
      extra: { code: (err as { code?: string })?.code ?? "mkdir_error" },
    });
    throw err;
  }

  let sequence = 0;

  function listRotatedSegments(): OpencodeOutboxRotatedSegment[] {
    let entries: string[];
    try {
      entries = readdirSync(opts.outboxDir);
    } catch {
      return [];
    }
    const segments: OpencodeOutboxRotatedSegment[] = [];
    for (const entry of entries) {
      const m = segmentPattern.exec(entry);
      if (!m) continue;
      const maxSequence = Number.parseInt(m[1], 10);
      if (!Number.isSafeInteger(maxSequence)) continue;
      const segPath = path.join(opts.outboxDir, entry);
      try {
        const st = statSync(segPath);
        if (st.isFile()) {
          segments.push({
            filePath: segPath,
            fileName: entry,
            maxSequence,
            bytes: st.size,
          });
        }
      } catch {
        // Segment may have been concurrently removed; omit.
      }
    }
    segments.sort((a, b) => a.maxSequence - b.maxSequence);
    return segments;
  }

  // Resume monotonic sequence past any already-rotated segments on disk.
  const existingSegments = listRotatedSegments();
  if (existingSegments.length > 0) {
    sequence = existingSegments[existingSegments.length - 1].maxSequence;
  }

  function readActiveState(): { exists: boolean; size: number } {
    try {
      return { exists: true, size: statSync(filePath).size };
    } catch {
      return { exists: false, size: 0 };
    }
  }

  function readTotalUndrainedBytes(): number {
    const activeSize = readActiveState().size;
    let rotatedBytes = 0;
    for (const seg of listRotatedSegments()) {
      rotatedBytes += seg.bytes;
    }
    return activeSize + rotatedBytes;
  }

  function rotateActiveFile(lastSeq: number): void {
    const segName = `${stem}.seg-${String(lastSeq).padStart(12, "0")}${ext}`;
    const segPath = path.join(opts.outboxDir, segName);
    try {
      renameSync(filePath, segPath);
      fsyncDirectory(opts.outboxDir);
    } catch (err) {
      reportSilentFallback(null, {
        feature: "opencode-telemetry-outbox",
        op: "rotate-failed",
        message: "Failed to rotate host-local OpenCode telemetry outbox segment",
        extra: { code: (err as { code?: string })?.code ?? "rename_error" },
      });
      throw err;
    }
  }

  return {
    filePath,
    maxBytes,
    segmentMaxBytes,
    currentBytes: readTotalUndrainedBytes,
    listRotatedSegments,

    pruneDrainedSegments(upToSequence: number): OpencodeOutboxPruneResult {
      if (!Number.isSafeInteger(upToSequence) || upToSequence < 0) {
        throw new Error("Invalid upToSequence (must be non-negative safe integer)");
      }
      const segments = listRotatedSegments();
      let removedCount = 0;
      let reclaimedBytes = 0;
      for (const seg of segments) {
        if (seg.maxSequence > upToSequence) continue;
        try {
          unlinkSync(seg.filePath);
          removedCount += 1;
          reclaimedBytes += seg.bytes;
        } catch (err) {
          reportSilentFallback(null, {
            feature: "opencode-telemetry-outbox",
            op: "prune-failed",
            message: "Failed to prune drained OpenCode telemetry outbox segment",
            extra: { code: (err as { code?: string })?.code ?? "unlink_error" },
          });
          throw err;
        }
      }
      if (removedCount > 0) {
        fsyncDirectory(opts.outboxDir);
      }
      return { removedCount, reclaimedBytes };
    },

    append(input: OpencodeOutboxEventInput): OpencodeOutboxAppendReceipt {
      const sanitizedRecord = {
        limitVersion: OPENCODE_OUTBOX_LIMIT_VERSION,
        sequence: sequence + 1,
        timestamp: new Date().toISOString(),
        phase: input.phase,
        eventType: sanitizeOutboxJsonlField(input.eventType),
        workspaceId: sanitizeOutboxJsonlField(input.workspaceId),
        attemptId: sanitizeOutboxJsonlField(input.attemptId),
        details: sanitizeRecursive(input.details) as Record<string, unknown>,
      };

      const digest = hashOpencodeCanonicalPayload(
        "opencode.outbox.v1",
        sanitizedRecord,
      );
      const line = `${JSON.stringify({ ...sanitizedRecord, payloadSha256: digest.sha256Hex })}\n`;
      const lineBuf = Buffer.from(line, "utf8");

      const totalUndrainedBytes = readTotalUndrainedBytes();
      if (totalUndrainedBytes + lineBuf.length > maxBytes) {
        reportSilentFallback(null, {
          feature: "opencode-telemetry-outbox",
          op: "append-failed",
          message: "Host-local OpenCode telemetry outbox full; failing closed",
          extra: { currentBytes: totalUndrainedBytes, maxBytes },
        });
        throw new OpencodeOutboxFullError(
          totalUndrainedBytes + lineBuf.length,
          maxBytes,
        );
      }

      let activeState = readActiveState();
      if (
        activeState.exists &&
        activeState.size > 0 &&
        sequence > 0 &&
        activeState.size + lineBuf.length > segmentMaxBytes
      ) {
        rotateActiveFile(sequence);
        activeState = readActiveState();
      }

      const openFlags =
        fsConstants.O_WRONLY |
        fsConstants.O_CREAT |
        fsConstants.O_APPEND |
        (fsConstants.O_NOFOLLOW ?? 0);
      let fd: number;
      try {
        fd = openSync(filePath, openFlags, 0o600);
      } catch (err) {
        reportSilentFallback(null, {
          feature: "opencode-telemetry-outbox",
          op: "append-failed",
          message: "Failed to open host-local OpenCode telemetry outbox",
          extra: { code: (err as { code?: string })?.code ?? "open_error" },
        });
        throw err;
      }
      try {
        let offset = 0;
        while (offset < lineBuf.length) {
          const written = writeSync(fd, lineBuf, offset, lineBuf.length - offset);
          if (written <= 0) {
            throw new Error("Short write (0 bytes) to OpenCode telemetry outbox");
          }
          offset += written;
        }
        fsyncSync(fd);
      } catch (err) {
        reportSilentFallback(null, {
          feature: "opencode-telemetry-outbox",
          op: "append-failed",
          message: "Failed to write/fsync host-local OpenCode telemetry outbox",
          extra: { code: (err as { code?: string })?.code ?? "write_error" },
        });
        throw err;
      } finally {
        closeSync(fd);
      }
      if (!activeState.exists) {
        fsyncDirectory(opts.outboxDir);
      }
      sequence += 1;

      return {
        sequence,
        limitVersion: OPENCODE_OUTBOX_LIMIT_VERSION,
        bytesWritten: lineBuf.length,
        totalBytes: totalUndrainedBytes + lineBuf.length,
        payloadSha256: digest.sha256Hex,
      };
    },
  };
}
