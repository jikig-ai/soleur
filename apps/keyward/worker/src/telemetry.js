// keyward telemetry: Sentry envelopes over plain fetch (no SDK).
//
// buildEvent() is an allowlist. Fields outside TAGS and EXTRA are dropped, so a
// caller cannot leak the passphrase, KEK, R or age ciphertext even by mistake.

import { SENTRY_DSN } from "./config.js";

const TAGS = ["event", "reason", "label"];
const EXTRA = ["boot_id", "source_ip", "counter", "kek_version", "status", "op", "key_role", "host_key_fp", "count"];
const WARN = new Set(["release", "enroll", "admin"]);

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
