// The label role of KeywardDO: one instance per label (prd, rehearsal, ...).
// This is the only module that touches the KEK (Guard 3) and the only caller
// of derivePassphrase (Guard 1). Every write happens only after the request is
// authenticated; a refused request mutates nothing.

import { LIMITS } from "./config.js";
import { canonical, sha256Hex, verifySignature, derivePassphrase, newKeyMaterial, fingerprint, equalHex } from "./crypto.js";
import { decideRelease, decideEnroll, validateWindow, LABEL_RE, SHA_RE } from "./policy.js";
import { json, refused, nowS, emit, readControl, registerLabel, authorizeAdmin, parseJson } from "./control-do.js";

const str = (v, max) => typeof v === "string" && v.length > 0 && v.length <= max;

function releaseShape(b, label) {
  return b && b.label === label && Number.isSafeInteger(b.counter) && b.counter >= 1 && str(b.boot_id, 64);
}

async function handleRelease(state, env, label, ip, sig, bodyText) {
  const s = state.storage;
  const body = parseJson(bodyText);
  if (!releaseShape(body, label)) return refused(400, "body");
  const bodySha = await sha256Hex(bodyText);
  const meta = await s.get("meta");
  const msg = canonical({ method: "POST", path: "/v1/release", label, counterOrNonce: String(body.counter), bodySha256: bodySha });
  const sigOk = meta?.host_pub ? await verifySignature(meta.host_pub, sig, msg) : false;
  const control = await readControl(env);
  const d = decideRelease({ meta, sigOk, sourceIp: ip, counter: body.counter, bodySha, control });
  const ctx = { label, source_ip: ip, counter: body.counter, boot_id: body.boot_id };

  if (d.decision === "replay") {
    const cached = await s.get("last_response");
    if (cached) return json(200, cached);
    emit(state, env, { event: "clone_evidence", reason: "counter", ...ctx });
    return refused(409, "counter");
  }
  if (d.decision !== "allow") {
    if (d.reason !== "not_enrolled") emit(state, env, { event: d.event, reason: d.reason, ...ctx });
    return refused(d.status, d.reason);
  }

  const kek = await s.get("kek");
  if (!(kek instanceof Uint8Array) || kek.length !== 32) {
    emit(state, env, { event: "refusal", reason: "kek_missing", ...ctx });
    return refused(500, "kek_missing");
  }
  const response = { passphrase: await derivePassphrase(kek, label, meta.kek_version), kek_version: meta.kek_version };
  // D9: the audit row, the new counter and the cached response commit together,
  // or nothing is returned.
  try {
    await s.transaction(async (txn) => {
      const log = (await txn.get("release_log")) ?? [];
      log.push({ at: nowS(), counter: body.counter, boot_id: body.boot_id, source_ip: ip });
      while (log.length > LIMITS.releaseLogSize) log.shift();
      await txn.put("release_log", log);
      await txn.put("meta", { ...meta, last_counter: body.counter, last_body_sha: bodySha, has_last_response: true });
      await txn.put("last_response", response);
    });
  } catch {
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
  const now = nowS();
  const msg = canonical({ method: "POST", path: "/v1/enroll", label, counterOrNonce: String(b.counter), bodySha256: await sha256Hex(bodyText) });
  const sigOk = await verifySignature(b.host_pub, sig, msg);
  const window = await s.get("window");
  const meta = await s.get("meta");
  const hasKek = Boolean(meta?.has_kek);
  const d = decideEnroll({ window, now, sourceIp: ip, sigOk, counter: b.counter, hasKek });
  const ctx = { label, source_ip: ip, boot_id: b.boot_id };
  if (d.decision !== "allow") {
    emit(state, env, { event: d.event, reason: d.reason, ...ctx });
    return refused(d.status, d.reason);
  }
  const kekVersion = hasKek ? meta.kek_version : 1;
  try {
    await s.transaction(async (txn) => {
      if (!hasKek) await txn.put("kek", newKeyMaterial());
      await txn.put("meta", {
        host_pub: b.host_pub,
        has_kek: true,
        kek_version: kekVersion,
        pinned_ipv4: window.pinned_ipv4 ?? null,
        last_counter: 0,
        last_body_sha: null,
        has_last_response: false,
      });
      await txn.delete("last_response");
      await txn.put("recovery", { age_ciphertext: b.age_r, r_sha256: b.r_sha256, acked_at: null, enrolled_at: now });
      await txn.delete("window");
    });
  } catch {
    emit(state, env, { event: "refusal", reason: "enroll_write", ...ctx });
    return refused(500, "enroll_write");
  }
  await registerLabel(env, label);
  emit(state, env, { event: "enroll", kek_version: kekVersion, host_key_fp: await fingerprint(b.host_pub), ...ctx });
  return json(200, { enrolled: true, kek_version: kekVersion });
}

async function adminRefusal(state, env, label, op, a) {
  if (a.refusal.reason !== "body") emit(state, env, { event: "refusal", reason: a.refusal.reason, label, op, key_role: a.role });
  return refused(a.refusal.status, a.refusal.reason);
}

async function handleWindow(state, env, label, sig, bodyText) {
  const s = state.storage;
  const a = await authorizeAdmin(s, { op: "window", label, sig, bodyText });
  if (a.refusal) return adminRefusal(state, env, label, "window", a);
  const w = { label: a.body.label, expect_kek: a.body.expect_kek, pinned_ipv4: a.body.pinned_ipv4 ?? null, window_not_after: a.body.window_not_after };
  const bad = w.label !== label ? "label" : validateWindow({ ...w, now: a.now, maxS: LIMITS.windowMaxS });
  if (bad) {
    emit(state, env, { event: "refusal", reason: bad, label, op: "window" });
    return refused(400, bad);
  }
  await s.transaction(async (txn) => {
    await txn.put("window", { not_after: w.window_not_after, expect_kek: w.expect_kek, pinned_ipv4: w.pinned_ipv4, nonce: a.body.nonce });
    await txn.put("nonces", a.nonces);
  });
  await registerLabel(env, label);
  emit(state, env, { event: "admin", op: "window", label, key_role: a.role });
  return json(200, { window: true, not_after: w.window_not_after });
}

async function handleAckRecovery(state, env, label, sig, bodyText) {
  const s = state.storage;
  const a = await authorizeAdmin(s, { op: "ack-recovery", label, sig, bodyText });
  if (a.refusal) return adminRefusal(state, env, label, "ack-recovery", a);
  const rec = await s.get("recovery");
  if (!rec) return refused(404, "no_recovery");
  if (rec.acked_at) return refused(409, "already_acked");
  if (typeof a.body.r_sha256 !== "string" || !equalHex(a.body.r_sha256, rec.r_sha256)) {
    emit(state, env, { event: "refusal", reason: "hash_mismatch", label, op: "ack-recovery" });
    return refused(409, "hash_mismatch");
  }
  await s.transaction(async (txn) => {
    await txn.put("recovery", { r_sha256: rec.r_sha256, acked_at: a.now, enrolled_at: rec.enrolled_at });
    await txn.put("nonces", a.nonces);
  });
  emit(state, env, { event: "admin", op: "ack-recovery", label, key_role: a.role });
  return json(200, { acked: true });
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
    window: w ? { open: w.not_after > a.now, not_after: w.not_after, expect_kek: w.expect_kek, pinned_ipv4: w.pinned_ipv4 } : null,
    recovery: rec
      ? { acked: Boolean(rec.acked_at), acked_at: rec.acked_at, r_sha256: rec.r_sha256, ...(rec.acked_at ? {} : { age_r: rec.age_ciphertext }) }
      : null,
    releases: log.slice(-LIMITS.statusReleases),
  });
}

export async function handleLabel(state, env, op, req) {
  const label = req.headers.get("x-kw-label") ?? "";
  if (!LABEL_RE.test(label)) return refused(400, "label");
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
    case "status":
      return handleStatus(state, label, sig, bodyText);
    case "window-open": {
      const w = await state.storage.get("window");
      return json(200, { open: Boolean(w && w.not_after > nowS()) });
    }
    default:
      return json(404, { error: "not_found" });
  }
}
