// The _control role of KeywardDO: global lock, label registry, admin nonces,
// telemetry_failures, the recovery-escrow alarm and /health. Also the shared
// helpers every role uses: the jurisdiction-pinned stub, admin authorization
// and telemetry emission.
//
// Admin signatures are verified HERE, inside the DO, not in the Worker: any
// Pages Function or Worker in the account could bind this class and call it
// directly, so the Worker's routing is not a security boundary (plan, insight 7).

import { ADMIN_KEYS, LABELS, LIMITS } from "./config.js";
import { canonical, sha256Hex, adminRole } from "./crypto.js";
import { decideAdmin, LABEL_RE, NONCE_RE } from "./policy.js";
import { buildEvent, sendEvent, throttle } from "./telemetry.js";

export const CONTROL = "_control";

export const nowS = () => Math.floor(Date.now() / 1000);

export const json = (status, obj) =>
  new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

export const refused = (status, reason) => json(status, { error: "refused", reason });

// Every DO id is derived in the EU jurisdiction (Guard 3).
export function doStub(env, name) {
  return env.KEYWARD.get(env.KEYWARD.jurisdiction("eu").idFromName(name));
}

export function internalRequest(kind, op, { sig = "", ip = "", label = "", bodyText = "" } = {}) {
  return new Request(`https://keyward.internal/${kind}/${op}`, {
    method: "POST",
    headers: { sig, "x-kw-ip": ip, "x-kw-label": label },
    body: bodyText,
  });
}

export function parseJson(text) {
  try {
    const v = JSON.parse(text);
    return v && typeof v === "object" && !Array.isArray(v) ? v : null;
  } catch {
    return null;
  }
}

// Verify an operator-signed admin envelope (D3). Pure apart from reading the
// caller's nonce map; the caller records the nonce in its own transaction.
export async function authorizeAdmin(storage, { op, label = "", sig, bodyText }) {
  const body = parseJson(bodyText);
  if (!body || typeof body.nonce !== "string" || !NONCE_RE.test(body.nonce)) return { refusal: { status: 400, reason: "body" } };
  const msg = canonical({ method: "POST", path: `/v1/admin/${op}`, label, counterOrNonce: body.nonce, bodySha256: await sha256Hex(bodyText) });
  const role = await adminRole(ADMIN_KEYS, sig, msg);
  const now = nowS();
  const nonces = (await storage.get("nonces")) ?? {};
  for (const [n, exp] of Object.entries(nonces)) if (exp < now) delete nonces[n];
  const d = decideAdmin({
    op,
    role,
    notAfter: body.not_after,
    now,
    nonceSeen: Object.hasOwn(nonces, body.nonce),
    maxAheadS: LIMITS.adminNotAfterMaxS,
  });
  if (d.decision !== "allow") return { refusal: d, role };
  nonces[body.nonce] = body.not_after;
  return { body, role, nonces, now };
}

async function bumpFailures(storage) {
  const tf = (await storage.get("telemetry_failures")) ?? { count: 0, last_at: null };
  await storage.put("telemetry_failures", { count: tf.count + 1, last_at: nowS() });
}

// Send one Sentry event; on failure count it in _control so /health degrades.
// Runs under waitUntil when the runtime offers it (D9). An event suppressed by
// the refusal throttle is never sent, so it is never counted as a failure.
// `state` only needs waitUntil (and storage when inControl): the Worker passes
// its ctx.
export function emit(state, env, fields, { inControl = false } = {}) {
  const sent = throttle(fields);
  if (!sent) return Promise.resolve();
  const p = (async () => {
    if (await sendEvent(buildEvent(sent))) return;
    try {
      if (inControl) await bumpFailures(state.storage);
      else await doStub(env, CONTROL).fetch(internalRequest("control", "telemetry-failure"));
    } catch {
      // _control unreachable: /health already reports degraded in that case.
    }
  })();
  if (typeof state?.waitUntil === "function") state.waitUntil(p);
  return p;
}

// Read the global lock from _control. Any failure is reported as an error so
// the release policy fails closed (Guard 1 mutation 8).
export async function readControl(env) {
  try {
    const res = await doStub(env, CONTROL).fetch(internalRequest("control", "get-lock"));
    if (!res.ok) return { error: true };
    const j = await res.json();
    return { global_lock: j.global_lock ?? null };
  } catch {
    return { error: true };
  }
}

// Ask _control to (re)read this label: it lists the label in status and pulls
// the label's recovery-escrow state for the /health alarm. Enroll, window and
// ack succeed without it, but a failure pages: an unregistered pending escrow
// would never raise the alarm.
export async function registerLabel(state, env, label) {
  let ok = false;
  try {
    ok = (await doStub(env, CONTROL).fetch(internalRequest("control", "register", { label }))).ok;
  } catch {
    ok = false;
  }
  if (!ok) emit(state, env, { event: "refusal", reason: "register_failed", label });
  return ok;
}

// _control pulls the escrow state from the label instance itself rather than
// trusting the caller, so no in-account caller can clear the alarm.
async function register(s, env, label) {
  if (!LABEL_RE.test(label) || !LABELS.includes(label)) return refused(400, "label");
  const r = await doStub(env, label).fetch(internalRequest("label", "recovery-pending", { label }));
  if (!r.ok) return json(502, { error: "label_unreachable" });
  const { since } = await r.json();
  const labels = (await s.get("labels")) ?? [];
  const pending = (await s.get("recovery_pending")) ?? {};
  if (Number.isSafeInteger(since)) pending[label] = since;
  else delete pending[label];
  await s.transaction(async (txn) => {
    if (!labels.includes(label)) await txn.put("labels", [...labels, label].sort());
    await txn.put("recovery_pending", pending);
  });
  return json(200, { ok: true });
}

async function degraded(s) {
  const now = nowS();
  const tf = await s.get("telemetry_failures");
  if (tf?.last_at && tf.last_at > now - LIMITS.telemetryDegradedS) return true;
  const pending = (await s.get("recovery_pending")) ?? {};
  return Object.values(pending).some((since) => since < now - LIMITS.recoveryPendingMaxS);
}

async function adminControl(state, env, op, req) {
  const s = state.storage;
  const sig = req.headers.get("sig") ?? "";
  const bodyText = await req.text();
  const a = await authorizeAdmin(s, { op, sig, bodyText });
  if (a.refusal) {
    if (a.refusal.reason !== "body") emit(state, env, { event: "refusal", reason: a.refusal.reason, op, key_role: a.role }, { inControl: true });
    return refused(a.refusal.status, a.refusal.reason);
  }
  if (op === "lock") {
    const reason = typeof a.body.reason === "string" ? a.body.reason.slice(0, 200) : null;
    await s.transaction(async (txn) => {
      await txn.put("global_lock", { at: a.now, by_key: a.role, reason });
      await txn.put("nonces", a.nonces);
    });
    emit(state, env, { event: "admin", op, key_role: a.role, reason }, { inControl: true });
    return json(200, { locked: true });
  }
  if (op === "arm") {
    await s.transaction(async (txn) => {
      await txn.delete("global_lock");
      await txn.put("nonces", a.nonces);
    });
    emit(state, env, { event: "admin", op, key_role: a.role }, { inControl: true });
    return json(200, { locked: false });
  }
  // status
  await s.put("nonces", a.nonces);
  const labels = [];
  for (const label of (await s.get("labels")) ?? []) {
    try {
      const r = await doStub(env, label).fetch(internalRequest("label", "status", { sig, label, bodyText }));
      labels.push(r.ok ? await r.json() : { label, error: `status_${r.status}` });
    } catch {
      labels.push({ label, error: "unreachable" });
    }
  }
  emit(state, env, { event: "admin", op, key_role: a.role }, { inControl: true });
  return json(200, {
    global_lock: (await s.get("global_lock")) ?? null,
    telemetry_failures: (await s.get("telemetry_failures")) ?? { count: 0, last_at: null },
    recovery_pending: (await s.get("recovery_pending")) ?? {},
    labels,
  });
}

export async function handleControl(state, env, op, req) {
  const s = state.storage;
  switch (op) {
    case "get-lock":
      return json(200, { global_lock: (await s.get("global_lock")) ?? null });
    case "health":
      return json(200, { degraded: await degraded(s) });
    case "register":
      return register(s, env, req.headers.get("x-kw-label") ?? "");
    case "telemetry-failure":
      await bumpFailures(s);
      return json(200, { ok: true });
    case "lock":
    case "arm":
    case "status":
      return adminControl(state, env, op, req);
    default:
      return json(404, { error: "not_found" });
  }
}
