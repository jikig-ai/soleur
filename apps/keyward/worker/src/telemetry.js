// keyward telemetry: Sentry envelopes over plain fetch (no SDK).
//
// buildEvent() is an allowlist. Fields outside TAGS and EXTRA are dropped, so a
// caller cannot leak the passphrase, KEK, R or age ciphertext even by mistake.

import { SENTRY_DSN, LABELS, LIMITS } from "./config.js";

const TAGS = ["event", "reason", "label"];
const EXTRA = ["boot_id", "source_ip", "counter", "kek_version", "op", "key_role", "host_key_fp", "count", "discard_unacked_recovery", "admin_reason"];
const WARN = new Set(["release", "enroll", "admin"]);

// Refusal reasons anyone on the internet can trigger without a key keyward
// trusts: a bad or absent signature, a closed window, an unknown label state,
// a malformed body, and every enroll refusal (an enroll is signed by a key the
// caller chooses). The 5xx reasons are here too: an anonymous flood that
// overloads a Durable Object turns into one `internal` or `do_unavailable` per
// request. These are throttled so a flood cannot exhaust the Sentry project's
// quota. A caller that knows the request carried no trusted key (every enroll
// refusal) sets `unauthenticated: true`, which throttles any reason. Reasons
// that need a trusted key (expired, key_role, nonce_replay, ...) and every
// PAGING event are never throttled.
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
  "internal",
  "do_unavailable",
]);
const PAGING = new Set(["release", "enroll", "admin", "clone_evidence"]);
const windowMs = () => LIMITS.refusalThrottleS * 1000;
const throttleState = new Map();
let failures = { held: 0, until: 0 };

// True when the event belongs to the throttled class: emit() then also holds
// its send failures locally instead of reporting each one to _control.
// `replayable` marks a paging event that a captured signed body can repeat
// (a release replay, an enroll retry): it still pages, but at most once per
// window per label, with `count` carrying the repeats.
export function isThrottled(fields) {
  if (fields.replayable === true) return true;
  if (PAGING.has(fields.event)) return false;
  return fields.unauthenticated === true || (fields.event === "refusal" && UNAUTHENTICATED.has(fields.reason));
}

// Per isolate: at most one event per (label or _control, reason) per
// LIMITS.refusalThrottleS. Returns null to suppress, else the fields to send;
// the first event after a suppressed run carries `count` = suppressed events.
// The key uses the label only when it is a served label, so a caller-chosen
// label header cannot grow the map.
export function throttle(fields, nowMs = Date.now()) {
  if (!isThrottled(fields)) return fields;
  const key = `${LABELS.includes(fields.label) ? fields.label : "_control"}|${fields.replayable === true ? `${fields.event}/` : ""}${fields.reason}`;
  const t = throttleState.get(key);
  if (t && nowMs < t.until) {
    t.suppressed++;
    return null;
  }
  throttleState.set(key, { until: nowMs + windowMs(), suppressed: 0 });
  return t?.suppressed ? { ...fields, count: t.suppressed } : fields;
}

// A failed send of a throttled-class event. Returns how many failures to
// report to _control now: the first failure reports at once (so /health
// degrades), later ones in the same window are held here and reported with
// the first failure after the window. 0 means hold.
export function takeFailureReport(nowMs = Date.now()) {
  failures.held++;
  if (nowMs < failures.until) return 0;
  const n = failures.held;
  failures = { held: 0, until: nowMs + windowMs() };
  return n;
}

export function resetThrottle() {
  throttleState.clear();
  failures = { held: 0, until: 0 };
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
