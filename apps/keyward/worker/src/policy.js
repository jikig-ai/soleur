// keyward policy: pure decisions, no storage and no I/O (ADR-341, Guard 1).
//
// decideRelease() is the release chokepoint. Its order is the protocol:
// enrolled -> signature -> IPv4 pin -> counter -> _control lock. A request that
// fails any check is refused, and the caller mutates nothing on a refusal.

export const LABEL_RE = /^[a-z0-9][a-z0-9-]{0,31}$/;
export const NONCE_RE = /^[A-Za-z0-9_-]{16,64}$/;
export const SHA_RE = /^[0-9a-f]{64}$/;

const refuse = (status, reason, event = "refusal") => ({ decision: "refuse", status, reason, event });
const ALLOW = Object.freeze({ decision: "allow" });

export function isIPv4(s) {
  if (typeof s !== "string") return false;
  const parts = s.split(".");
  return parts.length === 4 && parts.every((p) => /^(0|[1-9][0-9]{0,2})$/.test(p) && Number(p) <= 255);
}

export function decideRelease({ meta, sigOk, sourceIp, counter, bodySha, control }) {
  if (!meta || !meta.host_pub || !meta.has_kek) return refuse(401, "not_enrolled");
  if (sigOk !== true) return refuse(401, "signature");
  if (meta.pinned_ipv4 && sourceIp !== meta.pinned_ipv4) return refuse(403, "ip", "clone_evidence");
  if (counter === meta.last_counter) {
    if (bodySha === meta.last_body_sha && meta.has_last_response === true) return { decision: "replay" };
    return refuse(409, "counter", "clone_evidence");
  }
  if (!(counter > meta.last_counter)) return refuse(409, "counter", "clone_evidence");
  if (!control || control.error) return refuse(503, "control_unreachable", "control_unreachable");
  if (control.global_lock) return refuse(423, "locked");
  return ALLOW;
}

export function decideEnroll({ window, now, sourceIp, sigOk, counter, hasKek }) {
  if (!window || !(window.not_after > now)) return refuse(409, "no_window");
  if (sigOk !== true) return refuse(401, "signature");
  if (window.pinned_ipv4 && sourceIp !== window.pinned_ipv4) return refuse(403, "ip");
  if (counter !== 0) return refuse(400, "counter");
  if (window.expect_kek === true && !hasKek) return refuse(409, "expect_kek");
  if (window.expect_kek !== true && hasKek) return refuse(409, "kek_exists");
  return ALLOW;
}

// D3 + C5: every admin op needs the full key, except lock, which also takes
// the lock-only key.
export function decideAdmin({ op, role, notAfter, now, nonceSeen, maxAheadS = 600 }) {
  if (role !== "full" && role !== "lock") return refuse(401, "signature");
  if (op !== "lock" && role !== "full") return refuse(403, "key_role");
  if (!Number.isSafeInteger(notAfter) || notAfter <= now) return refuse(401, "expired");
  if (notAfter > now + maxAheadS) return refuse(400, "not_after_too_far");
  if (nonceSeen) return refuse(409, "nonce_replay");
  return ALLOW;
}

// Returns null when valid, else a reason string.
export function validateWindow({ label, expect_kek, pinned_ipv4, window_not_after, now, maxS = 1800 }) {
  if (typeof expect_kek !== "boolean") return "expect_kek";
  if (pinned_ipv4 !== null && !isIPv4(pinned_ipv4)) return "pinned_ipv4";
  if (label === "prd" && pinned_ipv4 === null) return "prd_requires_pinned_ipv4";
  if (!Number.isSafeInteger(window_not_after) || window_not_after <= now) return "window_expired";
  if (window_not_after > now + maxS) return "window_too_long";
  return null;
}
