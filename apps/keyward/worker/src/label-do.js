// The label role of KeywardDO: one instance per label (prd, rehearsal, ...).
// This is the only module that touches the KEK (Guard 3) and the only caller
// of derivePassphrase (Guard 1). Every write happens only after the request is
// authenticated; a refused request mutates nothing.

import { LABELS, LIMITS } from "./config.js";
import { canonical, sha256Hex, verifySignature, derivePassphrase, newKeyMaterial, fingerprint } from "./crypto.js";
import { decideRelease, decideEnroll, decideWindow, validateWindow, validateResetLabel, decideResetLabel, LABEL_RE, SHA_RE } from "./policy.js";
import { json, refused, nowS, emit, readControl, registerLabel, authorizeAdmin, parseJson } from "./control-do.js";

const str = (v, max) => typeof v === "string" && v.length > 0 && v.length <= max;

function releaseShape(b, label) {
  return b && b.label === label && Number.isSafeInteger(b.counter) && b.counter >= 1 && str(b.boot_id, 64);
}

// Every stored record a decision rests on is compared whole at commit time,
// so a field added later cannot silently escape the re-check. Records hold
// scalars only; keys are sorted so the comparison does not depend on order.
const stable = (v) => (v && typeof v === "object" ? JSON.stringify(Object.keys(v).sort().map((k) => [k, v[k]])) : JSON.stringify(v ?? null));
const same = (a, b) => stable(a) === stable(b);

class Conflict extends Error {}
class NonceReplay extends Error {}
class TxRefusal extends Error {
  constructor(decision) {
    super(decision.reason);
    this.decision = decision;
  }
}

// A placeholder for "_control said: not locked". The pre-check runs the whole
// policy with it, so every refusal that does not depend on _control is
// answered without a subrequest: an unsigned flood never reaches _control.
// The real answer is read only after the pre-check passes.
const CONTROL_NOT_YET_READ = Object.freeze({ global_lock: null });

async function handleRelease(state, env, label, ip, sig, bodyText) {
  const s = state.storage;
  const body = parseJson(bodyText);
  if (!releaseShape(body, label)) return refused(400, "body");
  const bodySha = await sha256Hex(bodyText);
  const msg = canonical({ method: "POST", path: "/v1/release", label, counterOrNonce: String(body.counter), bodySha256: bodySha });
  const ctx = { label, source_ip: ip, counter: body.counter, boot_id: body.boot_id };
  const decide = async (control) => {
    const meta = await s.get("meta");
    const sigOk = meta?.host_pub ? await verifySignature(meta.host_pub, sig, msg) : false;
    return { meta, d: decideRelease({ meta, sigOk, sourceIp: ip, counter: body.counter, bodySha, control }) };
  };
  const refuse = (d) => {
    if (d.reason !== "not_enrolled") emit(state, env, { event: d.event, reason: d.reason, ...ctx });
    return refused(d.status, d.reason);
  };

  let { d } = await decide(CONTROL_NOT_YET_READ);
  if (d.decision === "refuse") return refuse(d);
  // Awaiting a subrequest lets other requests to this instance run, so the
  // decision is taken again, on meta read after the last subrequest.
  const control = await readControl(env);
  let meta;
  ({ meta, d } = await decide(control));
  if (d.decision === "refuse") return refuse(d);
  const conflict = () => {
    emit(state, env, { event: "refusal", reason: "conflict", ...ctx });
    return refused(503, "conflict");
  };

  const kek = await s.get("kek");
  if (!(kek instanceof Uint8Array) || kek.length !== 32) {
    emit(state, env, { event: "refusal", reason: "kek_missing", ...ctx });
    return refused(500, "kek_missing");
  }
  // Fixed per KEK, label and kek_version, so a replay re-derives the same bytes.
  const response = { passphrase: await derivePassphrase(kek, label, meta.kek_version), kek_version: meta.kek_version };

  if (d.decision === "replay") {
    // A replay writes nothing, but it is still a release and it pages.
    if (!same(await s.get("meta"), meta)) return conflict();
    emit(state, env, { event: "release", reason: "replay", replayable: true, kek_version: meta.kek_version, ...ctx });
    return json(200, response);
  }

  // D9: the audit row and the new counter commit together, or nothing is returned.
  try {
    await s.transaction(async (txn) => {
      const current = await txn.get("meta");
      if (!same(current, meta)) throw new Conflict();
      const log = (await txn.get("release_log")) ?? [];
      log.push({ at: nowS(), counter: body.counter, boot_id: body.boot_id, source_ip: ip });
      while (log.length > LIMITS.releaseLogSize) log.shift();
      await txn.put("release_log", log);
      await txn.put("meta", { ...current, last_counter: body.counter, last_body_sha: bodySha });
    });
  } catch (e) {
    if (e instanceof Conflict) return conflict();
    emit(state, env, { event: "refusal", reason: "audit_write", ...ctx });
    return refused(500, "audit_write");
  }
  emit(state, env, { event: "release", kek_version: meta.kek_version, ...ctx });
  return json(200, response);
}

async function handleEnroll(state, env, label, ip, sig, bodyText) {
  const s = state.storage;
  const b = parseJson(bodyText);
  if (b && typeof b.age_r === "string" && b.age_r.length > LIMITS.maxAgeRBytes) return refused(413, "age_r_too_large");
  if (
    !b ||
    b.label !== label ||
    !str(b.host_pub, 200) ||
    !Number.isSafeInteger(b.counter) ||
    !str(b.age_r, LIMITS.maxAgeRBytes) ||
    typeof b.r_sha256 !== "string" ||
    !SHA_RE.test(b.r_sha256) ||
    !str(b.boot_id, 64)
  )
    return refused(400, "body");
  const msg = canonical({ method: "POST", path: "/v1/enroll", label, counterOrNonce: String(b.counter), bodySha256: await sha256Hex(bodyText) });
  const sigOk = await verifySignature(b.host_pub, sig, msg);
  const ctx = { label, source_ip: ip, boot_id: b.boot_id };
  const decide = async (control) => {
    const window = await s.get("window");
    const meta = await s.get("meta");
    const recovery = await s.get("recovery");
    const now = nowS();
    const d = decideEnroll({ window, now, sourceIp: ip, sigOk, counter: b.counter, hostPub: b.host_pub, rSha256: b.r_sha256, meta, recovery, control });
    return { window, meta, recovery, now, d };
  };
  const answer = async ({ meta, d }) => {
    if (d.decision === "already_enrolled") {
      // Signed by the enrolled host key: it writes nothing and pages, throttled
      // per label because a captured body can be replayed inside the window.
      emit(state, env, { event: "enroll", reason: "retry", replayable: true, kek_version: meta.kek_version, host_key_fp: await fingerprint(b.host_pub), ...ctx });
      return json(200, { enrolled: true, kek_version: meta.kek_version });
    }
    // An enroll is signed by a key the caller chooses: every refusal is
    // reachable without a trusted key, so every one is throttled.
    emit(state, env, { event: d.event, reason: d.reason, unauthenticated: true, ...ctx });
    return refused(d.status, d.reason);
  };

  let v = await decide(CONTROL_NOT_YET_READ);
  if (v.d.decision !== "allow") return answer(v);
  const control = await readControl(env);
  v = await decide(control);
  if (v.d.decision !== "allow") return answer(v);
  const { window, meta, recovery, now } = v;
  const hasKek = Boolean(meta?.has_kek);
  const nextVersion = Number.isSafeInteger(meta?.next_kek_version) && meta.next_kek_version >= 1 ? meta.next_kek_version : 1;
  const kekVersion = hasKek ? meta.kek_version : nextVersion;
  const discarded = Boolean(recovery && !recovery.acked_at);
  try {
    await s.transaction(async (txn) => {
      if (!same(await txn.get("window"), window) || !same(await txn.get("meta"), meta) || !same(await txn.get("recovery"), recovery)) throw new Conflict();
      if (!hasKek) await txn.put("kek", newKeyMaterial());
      await txn.put("meta", {
        host_pub: b.host_pub,
        has_kek: true,
        kek_version: kekVersion,
        pinned_ipv4: window.pinned_ipv4 ?? null,
        last_counter: 0,
        last_body_sha: null,
      });
      await txn.put("recovery", { age_ciphertext: b.age_r, r_sha256: b.r_sha256, acked_at: null, enrolled_at: now });
      await txn.delete("window");
    });
  } catch (e) {
    const reason = e instanceof Conflict ? "conflict" : "enroll_write";
    emit(state, env, { event: "refusal", reason, unauthenticated: true, ...ctx });
    return refused(e instanceof Conflict ? 503 : 500, reason);
  }
  await registerLabel(state, env, label);
  emit(state, env, {
    event: "enroll",
    // The window allowed this enroll to overwrite the only escrow of an R
    // nobody acknowledged: say so in the page.
    ...(discarded ? { reason: "discarded_unacked_recovery" } : {}),
    kek_version: kekVersion,
    host_key_fp: await fingerprint(b.host_pub),
    ...ctx,
  });
  return json(200, { enrolled: true, kek_version: kekVersion });
}

async function adminRefusal(state, env, label, op, a) {
  if (a.refusal.reason !== "body") emit(state, env, { event: "refusal", reason: a.refusal.reason, label, op, key_role: a.role });
  return refused(a.refusal.status, a.refusal.reason);
}

async function handleWindow(state, env, label, sig, bodyText) {
  const s = state.storage;
  // Before authorizeAdmin: no subrequest may sit between reading the nonce
  // map and writing it back.
  const control = await readControl(env);
  const a = await authorizeAdmin(s, { op: "window", label, sig, bodyText });
  if (a.refusal) return adminRefusal(state, env, label, "window", a);
  const w = {
    label: a.body.label,
    expect_kek: a.body.expect_kek,
    pinned_ipv4: a.body.pinned_ipv4 ?? null,
    discard_unacked_recovery: a.body.discard_unacked_recovery,
    window_not_after: a.body.window_not_after,
  };
  const bad = w.label !== label ? "label" : validateWindow({ ...w, now: a.now, maxS: LIMITS.windowMaxS });
  if (bad) {
    emit(state, env, { event: "refusal", reason: bad, label, op: "window" });
    return refused(400, bad);
  }
  const d = decideWindow({ control });
  if (d.decision !== "allow") {
    emit(state, env, { event: d.event, reason: d.reason, label, op: "window", key_role: a.role });
    return refused(d.status, d.reason);
  }
  try {
    await s.transaction(async (txn) => {
      await recordNonce(txn, a);
      await txn.put("window", {
        not_after: w.window_not_after,
        expect_kek: w.expect_kek,
        pinned_ipv4: w.pinned_ipv4,
        discard_unacked_recovery: w.discard_unacked_recovery === true,
      });
    });
  } catch (e) {
    if (e instanceof NonceReplay) {
      emit(state, env, { event: "refusal", reason: "nonce_replay", label, op: "window", key_role: a.role });
      return refused(409, "nonce_replay");
    }
    throw e;
  }
  await registerLabel(state, env, label);
  emit(state, env, {
    event: "admin",
    op: "window",
    label,
    key_role: a.role,
    discard_unacked_recovery: w.discard_unacked_recovery === true,
  });
  return json(200, { window: true, not_after: w.window_not_after });
}

async function handleAckRecovery(state, env, label, sig, bodyText) {
  const s = state.storage;
  const a = await authorizeAdmin(s, { op: "ack-recovery", label, sig, bodyText });
  if (a.refusal) return adminRefusal(state, env, label, "ack-recovery", a);
  const rec = await s.get("recovery");
  if (!rec) return refused(404, "no_recovery");
  if (rec.acked_at) return refused(409, "already_acked");
  if (typeof a.body.r_sha256 !== "string" || a.body.r_sha256.toLowerCase() !== rec.r_sha256) {
    emit(state, env, { event: "refusal", reason: "hash_mismatch", label, op: "ack-recovery" });
    return refused(409, "hash_mismatch");
  }
  try {
    await s.transaction(async (txn) => {
      await recordNonce(txn, a);
      await txn.put("recovery", { r_sha256: rec.r_sha256, acked_at: a.now, enrolled_at: rec.enrolled_at });
    });
  } catch (e) {
    if (e instanceof NonceReplay) {
      emit(state, env, { event: "refusal", reason: "nonce_replay", label, op: "ack-recovery", key_role: a.role });
      return refused(409, "nonce_replay");
    }
    throw e;
  }
  // The /health escrow alarm clears by itself (it is read live); this only
  // heals a status listing an earlier failed register left out.
  await registerLabel(state, env, label);
  emit(state, env, { event: "admin", op: "ack-recovery", label, key_role: a.role });
  return json(200, { acked: true });
}

// Re-check and merge the caller's nonce inside the DO transaction so concurrent
// label-DO admin ops (window, ack-recovery, reset-label) cannot clobber each
// other's nonces in either commit order. Prunes with a.now (not nowS()) so a
// 1 s tick between authorizeAdmin and s.transaction cannot drop a valid nonce.
async function prepareNonce(txn, a) {
  const cur = (await txn.get("nonces")) ?? {};
  for (const [n, exp] of Object.entries(cur)) if (exp < a.now) delete cur[n];
  if (Object.hasOwn(cur, a.body.nonce)) throw new NonceReplay();
  cur[a.body.nonce] = a.body.not_after;
  return cur;
}

async function recordNonce(txn, a) {
  await txn.put("nonces", await prepareNonce(txn, a));
}

// Reset a label's KEK, host authorization, and open enrollment window while
// preserving recovery and release_log (ADR-341 amendment 2026-12-15, CTO T1-T5).
// Allowed while globally locked (no _control gate) so a compromised KEK can be
// revoked without opening an arm-to-reset release window.
async function handleResetLabel(state, env, label, sig, bodyText) {
  const s = state.storage;
  const a = await authorizeAdmin(s, { op: "reset-label", label, sig, bodyText });
  if (a.refusal) return adminRefusal(state, env, label, "reset-label", a);
  if (a.body.label !== label) {
    emit(state, env, { event: "refusal", reason: "label", label, op: "reset-label", key_role: a.role });
    return refused(400, "label");
  }
  const bad = validateResetLabel({ expect_kek_version: a.body.expect_kek_version, reason: a.body.reason });
  if (bad) {
    emit(state, env, { event: "refusal", reason: bad, label, op: "reset-label", key_role: a.role });
    return refused(400, bad);
  }
  let result;
  let prevHostPub = null;
  try {
    await s.transaction(async (txn) => {
      const curNonces = await prepareNonce(txn, a);
      const meta = await txn.get("meta");
      const hasKekKey = (await txn.get("kek")) !== undefined;
      const d = decideResetLabel({ meta, hasKekKey, expectKekVersion: a.body.expect_kek_version });
      if (d.decision !== "allow") throw new TxRefusal(d);
      prevHostPub = meta?.host_pub ?? null;
      result = d;
      await txn.delete("kek");
      await txn.delete("window");
      await txn.put("meta", {
        host_pub: null,
        has_kek: false,
        kek_version: null,
        next_kek_version: d.next_kek_version,
        pinned_ipv4: null,
        last_counter: null,
        last_body_sha: null,
      });
      await txn.put("nonces", curNonces);
    });
  } catch (e) {
    if (e instanceof NonceReplay) {
      emit(state, env, { event: "refusal", reason: "nonce_replay", label, op: "reset-label", key_role: a.role });
      return refused(409, "nonce_replay");
    }
    if (e instanceof TxRefusal) {
      emit(state, env, { event: "refusal", reason: e.decision.reason, label, op: "reset-label", key_role: a.role });
      return refused(e.decision.status, e.decision.reason);
    }
    throw e;
  }
  const prevHostFp = prevHostPub ? await fingerprint(prevHostPub) : null;
  await registerLabel(state, env, label);
  emit(state, env, {
    event: "admin",
    op: "reset-label",
    label,
    key_role: a.role,
    ...(result.previous_kek_version !== null ? { kek_version: result.previous_kek_version } : {}),
    ...(prevHostFp ? { host_key_fp: prevHostFp } : {}),
    ...(a.body.reason !== undefined ? { admin_reason: a.body.reason } : {}),
  });
  return json(200, { reset: true, previous_kek_version: result.previous_kek_version, next_kek_version: result.next_kek_version });
}

// Read-only. Called by _control with the operator's signed status envelope,
// which is re-verified here; the nonce was already consumed by _control.
async function handleStatus(state, label, sig, bodyText) {
  const s = state.storage;
  const a = await authorizeAdmin(s, { op: "status", sig, bodyText });
  if (a.refusal) return refused(a.refusal.status, a.refusal.reason);
  const meta = (await s.get("meta")) ?? null;
  const rec = (await s.get("recovery")) ?? null;
  const w = (await s.get("window")) ?? null;
  const log = (await s.get("release_log")) ?? [];
  return json(200, {
    label,
    has_kek: Boolean(meta?.has_kek),
    kek_version: meta?.kek_version ?? null,
    host_key_fp: meta?.host_pub ? await fingerprint(meta.host_pub) : null,
    last_counter: meta?.last_counter ?? null,
    pinned_ipv4: meta?.pinned_ipv4 ?? null,
    window: w
      ? {
          open: w.not_after > a.now,
          not_after: w.not_after,
          expect_kek: w.expect_kek,
          pinned_ipv4: w.pinned_ipv4,
          discard_unacked_recovery: w.discard_unacked_recovery === true,
        }
      : null,
    recovery: rec
      ? { acked: Boolean(rec.acked_at), acked_at: rec.acked_at, r_sha256: rec.r_sha256, ...(rec.acked_at ? {} : { age_r: rec.age_ciphertext }) }
      : null,
    releases: log.slice(-LIMITS.statusReleases),
  });
}

export async function handleLabel(state, env, op, req) {
  const label = req.headers.get("x-kw-label") ?? "";
  if (!LABEL_RE.test(label) || !LABELS.includes(label)) return refused(400, "label");
  const ip = req.headers.get("x-kw-ip") ?? "";
  const sig = req.headers.get("sig") ?? "";
  const bodyText = await req.text();
  switch (op) {
    case "release":
      return handleRelease(state, env, label, ip, sig, bodyText);
    case "enroll":
      return handleEnroll(state, env, label, ip, sig, bodyText);
    case "window":
      return handleWindow(state, env, label, sig, bodyText);
    case "ack-recovery":
      return handleAckRecovery(state, env, label, sig, bodyText);
    case "reset-label":
      return handleResetLabel(state, env, label, sig, bodyText);
    case "status":
      return handleStatus(state, label, sig, bodyText);
    case "recovery-pending": {
      // Read by _control for /health and status: a timestamp, nothing else.
      const rec = await state.storage.get("recovery");
      return json(200, { since: rec && !rec.acked_at ? rec.enrolled_at : null });
    }
    case "window-open": {
      const w = await state.storage.get("window");
      return json(200, { open: Boolean(w && w.not_after > nowS()) });
    }
    default:
      return json(404, { error: "not_found" });
  }
}
