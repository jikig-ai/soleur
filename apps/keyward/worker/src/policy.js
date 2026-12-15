// keyward policy: pure decisions, no storage and no I/O (ADR-341, Guard 1).
//
// decideRelease() is the release chokepoint. Its order is the protocol:
// enrolled -> signature -> IPv4 pin -> counter class -> _control reachable ->
// _control lock. A replay of the last accepted request passes every check a
// fresh request does, lock included. A request that fails any check is
// refused, and the caller mutates nothing on a refusal or a replay.

import { LIMITS } from "./config.js";

export const LABEL_RE = /^[a-z0-9][a-z0-9-]{0,31}$/;
export const NONCE_RE = /^[A-Za-z0-9_-]{16,64}$/;
export const SHA_RE = /^[0-9a-f]{64}$/;

// Admin ops that run inside a label instance and sign over the label. The
// Worker derives its admin label routes from this, and keyward-admin imports it.
export const LABEL_SCOPED_ADMIN_OPS = ["window", "ack-recovery", "reset-label"];

// Control, format, line/paragraph separator, and lone surrogate characters
// refused in operator-supplied reason strings (also imported by keyward-admin).
export const REASON_UNSAFE_RE = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Cs}]/u;

const refuse = (status, reason, event = "refusal") => ({ decision: "refuse", status, reason, event });
const ALLOW = Object.freeze({ decision: "allow" });
const REPLAY = Object.freeze({ decision: "replay" });

export function isIPv4(s) {
  if (typeof s !== "string") return false;
  const parts = s.split(".");
  return parts.length === 4 && parts.every((p) => /^(0|[1-9][0-9]{0,2})$/.test(p) && Number(p) <= 255);
}

function controlRefusal(control) {
  if (!control || control.error) return refuse(503, "control_unreachable", "control_unreachable");
  if (control.global_lock) return refuse(423, "locked");
  return null;
}

export function decideRelease({ meta, sigOk, sourceIp, counter, bodySha, control }) {
  if (!meta || !meta.host_pub || !meta.has_kek) return refuse(401, "not_enrolled");
  if (sigOk !== true) return refuse(401, "signature");
  if (meta.pinned_ipv4 && sourceIp !== meta.pinned_ipv4) return refuse(403, "ip", "clone_evidence");
  const replay = counter === meta.last_counter && typeof bodySha === "string" && bodySha === meta.last_body_sha;
  if (!replay && !(counter > meta.last_counter)) return refuse(409, "counter", "clone_evidence");
  return controlRefusal(control) ?? (replay ? REPLAY : ALLOW);
}

// A lost enroll response is retried with the same signed body. When that body
// matches what is stored, no release has happened since, and the enroll is at
// most LIMITS.windowMaxS old, the retry is answered without a window and
// without a write. The age bound stops the stored bytes from serving as a
// lasting oracle for "no release since enrollment".
function isEnrollRetry({ now, sigOk, counter, sourceIp, hostPub, rSha256, meta, recovery }) {
  return (
    sigOk === true &&
    Number.isSafeInteger(recovery?.enrolled_at) &&
    now - recovery.enrolled_at <= LIMITS.windowMaxS &&
    counter === 0 &&
    Boolean(meta?.has_kek) &&
    meta.host_pub === hostPub &&
    meta.last_counter === 0 &&
    (!meta.pinned_ipv4 || sourceIp === meta.pinned_ipv4) &&
    typeof rSha256 === "string" &&
    recovery?.r_sha256 === rSha256
  );
}

export function decideEnroll({ window, now, sourceIp, sigOk, counter, hostPub, rSha256, meta, recovery, control }) {
  if (isEnrollRetry({ now, sigOk, counter, sourceIp, hostPub, rSha256, meta, recovery })) return { decision: "already_enrolled" };
  const hasKek = Boolean(meta?.has_kek);
  if (!window || !(window.not_after > now)) return refuse(409, "no_window");
  if (sigOk !== true) return refuse(401, "signature");
  if (window.pinned_ipv4 && sourceIp !== window.pinned_ipv4) return refuse(403, "ip");
  if (counter !== 0) return refuse(400, "counter");
  if (window.expect_kek === true && !hasKek) return refuse(409, "expect_kek");
  if (window.expect_kek !== true && hasKek) return refuse(409, "kek_exists");
  // An unacknowledged age_r is the only escrow of the current R: overwriting
  // it needs an explicit operator decision recorded in the window.
  if (recovery && !recovery.acked_at && window.discard_unacked_recovery !== true) return refuse(409, "recovery_unacked");
  return controlRefusal(control) ?? ALLOW;
}

// D3 + C5: every admin op needs the full key, except lock, which also takes
// the lock-only key.
export function decideAdmin({ op, role, notAfter, now, nonceSeen, maxAheadS = LIMITS.adminNotAfterMaxS }) {
  if (role !== "full" && role !== "lock") return refuse(401, "signature");
  if (op !== "lock" && role !== "full") return refuse(403, "key_role");
  if (!Number.isSafeInteger(notAfter) || notAfter <= now) return refuse(401, "expired");
  if (notAfter > now + maxAheadS) return refuse(400, "not_after_too_far");
  if (nonceSeen) return refuse(409, "nonce_replay");
  return ALLOW;
}

// A window may itself be refused by the lock or an unreachable _control.
export function decideWindow({ control }) {
  return controlRefusal(control) ?? ALLOW;
}

// Returns null when valid, else a reason string. Every label except
// "rehearsal" must pin the enrolling host's IPv4.
export function validateWindow({ label, expect_kek, pinned_ipv4, discard_unacked_recovery, window_not_after, now, maxS = LIMITS.windowMaxS }) {
  if (typeof expect_kek !== "boolean") return "expect_kek";
  if (discard_unacked_recovery !== undefined && typeof discard_unacked_recovery !== "boolean") return "discard_unacked_recovery";
  if (pinned_ipv4 !== null && !isIPv4(pinned_ipv4)) return "pinned_ipv4";
  if (label !== "rehearsal" && pinned_ipv4 === null) return "pinned_ipv4_required";
  if (!Number.isSafeInteger(window_not_after) || window_not_after <= now) return "window_expired";
  if (window_not_after > now + maxS) return "window_too_long";
  return null;
}

// Returns null when valid, else a closed refusal reason token.
export function validateResetLabel({ expect_kek_version, reason }) {
  if (expect_kek_version !== null && (!Number.isSafeInteger(expect_kek_version) || expect_kek_version < 1 || expect_kek_version >= Number.MAX_SAFE_INTEGER)) {
    return "expect_kek_version";
  }
  if (reason !== undefined && (typeof reason !== "string" || reason.length > 200 || reason.trim().length === 0 || REASON_UNSAFE_RE.test(reason))) return "reason";
  return null;
}

// Pure label-reset decision (ADR-341 amendment 2026-12-15, CTO T2).
// Presence is checked before version equality so an empty or already-reset
// label always returns no_kek rather than kek_version_mismatch.
export function decideResetLabel({ meta, hasKekKey, expectKekVersion }) {
  if (!Boolean(meta?.has_kek) && !hasKekKey) return refuse(409, "no_kek");
  const currentVersion =
    Number.isSafeInteger(meta?.kek_version) && meta.kek_version >= 1 && meta.kek_version < Number.MAX_SAFE_INTEGER ? meta.kek_version : null;
  if (expectKekVersion !== currentVersion) return refuse(409, "kek_version_mismatch");
  const priorNext = Number.isSafeInteger(meta?.next_kek_version) && meta.next_kek_version >= 2 ? meta.next_kek_version : 2;
  const next_kek_version = Math.max(priorNext, currentVersion !== null ? currentVersion + 1 : 2);
  return { decision: "allow", previous_kek_version: currentVersion, next_kek_version };
}
