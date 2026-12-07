// keyward telemetry: Sentry envelopes over plain fetch (no SDK).
//
// buildEvent() is an allowlist. Fields outside TAGS and EXTRA are dropped, so a
// caller cannot leak the passphrase, KEK, R or age ciphertext even by mistake.

import { SENTRY_DSN, LIMITS } from "./config.js";

const TAGS = ["event", "reason", "label"];
const EXTRA = ["boot_id", "source_ip", "counter", "kek_version", "op", "key_role", "host_key_fp", "count"];
const WARN = new Set(["release", "enroll", "admin"]);

// Refusal reasons anyone on the internet can trigger without a key keyward
// trusts: a bad or absent signature, a closed window, an unknown label state,
// a malformed body, and every enroll refusal (an enroll is signed by a key the
// caller chooses). These are throttled so a flood cannot exhaust the Sentry
// project's quota. Reasons that need a trusted key (expired, key_role,
// nonce_replay, ...) and every clone_evidence, release, enroll and admin event
// are never throttled.
const UNAUTHENTICATED = new Set([
  "signature",
  "no_window",
  "not_enrolled",
  "body",
  "ip",
  "counter",
  "expect_kek",
  "kek_exists",
  "recovery_unacked",
]);
const throttleState = new Map();

// Per isolate: at most one event per (label or _control, reason) per
// LIMITS.refusalThrottleS. Returns null to suppress, else the fields to send;
// the first event after a suppressed run carries `count` = suppressed events.
export function throttle(fields, nowMs = Date.now()) {
  if (fields.event !== "refusal" || !UNAUTHENTICATED.has(fields.reason)) return fields;
  const key = `${fields.label || "_control"}|${fields.reason}`;
  const t = throttleState.get(key);
  if (t && nowMs < t.until) {
    t.suppressed++;
    return null;
  }
  throttleState.set(key, { until: nowMs + LIMITS.refusalThrottleS * 1000, suppressed: 0 });
  return t?.suppressed ? { ...fields, count: t.suppressed } : fields;
}

export function resetThrottle() {
  throttleState.clear();
}

const scalar = (v) => (typeof v === "number" && Number.isFinite(v) ? v : String(v).slice(0, 200));

export function buildEvent(fields) {
  const tags = { component: "keyward" };
  for (const k of TAGS) if (fields[k] !== undefined && fields[k] !== null) tags[k] = String(fields[k]).slice(0, 200);
  const extra = {};
  for (const k of EXTRA) if (fields[k] !== undefined && fields[k] !== null) extra[k] = scalar(fields[k]);
  return {
    event_id: crypto.randomUUID().replace(/-/g, ""),
    timestamp: Date.now() / 1000,
    platform: "javascript",
    logger: "keyward",
    level: WARN.has(fields.event) ? "warning" : "error",
    message: { formatted: `keyward ${tags.event ?? "event"}${tags.reason ? ` (${tags.reason})` : ""}${tags.label ? ` label=${tags.label}` : ""}` },
    tags,
    extra,
    fingerprint: ["keyward", tags.event ?? "-", tags.reason ?? "-", tags.label ?? "-"],
  };
}

export function parseDsn(dsn) {
  const m = typeof dsn === "string" && /^https:\/\/([a-f0-9]+)@([a-z0-9.-]+)\/([0-9]+)$/.exec(dsn);
  return m ? { key: m[1], host: m[2], projectId: m[3] } : null;
}

// Resolves true on a 2xx from Sentry, false otherwise. Never throws.
export async function sendEvent(event, dsn = SENTRY_DSN) {
  const d = parseDsn(dsn);
  if (!d) return false;
  const body = `${JSON.stringify({ event_id: event.event_id, sent_at: new Date().toISOString() })}\n${JSON.stringify({ type: "event" })}\n${JSON.stringify(event)}\n`;
  try {
    const res = await fetch(`https://${d.host}/api/${d.projectId}/envelope/`, {
      method: "POST",
      headers: {
        "content-type": "application/x-sentry-envelope",
        "x-sentry-auth": `Sentry sentry_version=7, sentry_key=${d.key}, sentry_client=keyward/1`,
      },
      body,
      signal: AbortSignal.timeout(5000),
    });
    return res.ok;
  } catch {
    return false;
  }
}
