import { randomBytes } from "node:crypto";
import path from "node:path";

export interface OpencodeBrokerSupervisorOptions {
  readonly socketDir: string;
}

export type AllocateAttemptSlotResult =
  | {
      readonly ok: true;
      readonly attemptId: string;
      readonly socketPath: string;
      readonly capabilityToken: string;
    }
  | {
      readonly ok: false;
      readonly code: "attempt_respawn_forbidden" | "invalid_attempt_id";
    };

/**
 * Rootless control-UDS supervisor running inside sibling container
 * `soleur-opencode-broker` (`UID/GID 1002:1002`, CTO T43).
 *
 * Allocates an unguessable per-attempt Unix socket path
 * (`a-<attemptId>-<128bit-rand>.sock`) and single-use 256-bit `capabilityToken`
 * with strict zero same-attempt respawn enforcement.
 */
export function createOpencodeBrokerSupervisor(
  opts: OpencodeBrokerSupervisorOptions,
) {
  const seenAttemptIds = new Set<string>();

  return {
    allocateAttemptSlot(attemptId: string): AllocateAttemptSlotResult {
      const trimmed = attemptId.trim();
      if (!trimmed || !/^[a-zA-Z0-9_-]{1,64}$/.test(trimmed)) {
        return { ok: false, code: "invalid_attempt_id" };
      }
      if (seenAttemptIds.has(trimmed)) {
        return { ok: false, code: "attempt_respawn_forbidden" };
      }
      seenAttemptIds.add(trimmed);
      const rand128 = randomBytes(16).toString("hex");
      const capabilityToken = randomBytes(32).toString("hex");
      // Linux sockaddr_un.sun_path hard limit is 108 bytes (107 chars + NUL).
      const maxAttemptChars = Math.max(
        1,
        Math.min(48, 104 - opts.socketDir.length - 41),
      );
      const safeAttempt = trimmed.slice(0, maxAttemptChars);
      const socketPath = path.join(
        opts.socketDir,
        `a-${safeAttempt}-${rand128}.sock`,
      );
      if (Buffer.byteLength(socketPath, "utf8") >= 107) {
        return { ok: false, code: "invalid_attempt_id" };
      }
      return {
        ok: true,
        attemptId: trimmed,
        socketPath,
        capabilityToken,
      };
    },

    hasSeenAttempt(attemptId: string): boolean {
      return seenAttemptIds.has(attemptId);
    },
  };
}
