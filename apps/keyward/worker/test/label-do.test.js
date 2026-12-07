// Label DO behaviour, driven through the real Worker entry point on the
// in-memory DO runtime. Guard 1 mutations 1, 6, 7 and 8 are pinned here.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import {
  makeEnv,
  genKey,
  installAdminKeys,
  openWindow,
  enroll,
  release,
  enrolledEnv,
  adminPost,
  captureFetch,
  call,
  signedPost,
  now,
  holdControl,
} from "./helpers.js";

const ack = (env, admin, label = "prd", r_sha256 = "a".repeat(64)) =>
  adminPost(env, "ack-recovery", { label, r_sha256 }, admin.full, { label });

let cap;
beforeEach(() => {
  cap = captureFetch();
});
afterEach(() => cap.restore());

describe("enroll", () => {
  test("creates a KEK, stores recovery unacknowledged, consumes the window, pages", async () => {
    const { env } = await enrolledEnv();
    const s = env.__storage("prd");
    expect((await s.get("kek")).length).toBe(32);
    const meta = await s.get("meta");
    expect(meta.kek_version).toBe(1);
    expect(meta.last_counter).toBe(0);
    expect(meta.pinned_ipv4).toBe("203.0.113.7");
    const rec = await s.get("recovery");
    expect(rec.acked_at).toBeNull();
    expect(rec.age_ciphertext).toBe("age-ciphertext-AAAA");
    expect(await s.get("window")).toBeUndefined();
    expect(cap.events().some((e) => e.tags.event === "enroll")).toBe(true);
  });

  test("without a window is refused and mutates nothing", async () => {
    const env = makeEnv();
    await installAdminKeys();
    const host = await genKey();
    const before = env.__storage("prd").snapshot();
    const r = await enroll(env, host);
    expect(r.status).toBe(409);
    expect(r.json.reason).toBe("no_window");
    expect(env.__storage("prd").snapshot()).toBe(before);
  });

  test("expect_kek:true with no KEK is refused", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await openWindow(env, admin, { expect_kek: true })).status).toBe(200);
    const r = await enroll(env, await genKey());
    expect([r.status, r.json.reason]).toEqual([409, "expect_kek"]);
  });

  test("expect_kek:true re-enroll keeps the KEK, resets host key and counter (enroll reset)", async () => {
    const { env, admin, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 3 })).status).toBe(200);
    expect((await ack(env, admin)).status).toBe(200);
    const s = env.__storage("prd");
    const kekBefore = [...(await s.get("kek"))];
    expect((await openWindow(env, admin, { expect_kek: true })).status).toBe(200);
    const host2 = await genKey();
    expect((await enroll(env, host2, { r_sha256: "c".repeat(64) })).status).toBe(200);
    expect([...(await s.get("kek"))]).toEqual(kekBefore);
    const meta = await s.get("meta");
    expect(meta.last_counter).toBe(0);
    expect(meta.last_body_sha).toBeNull();
    // The replaced key is refused, the new one works from counter 1.
    expect((await release(env, host, { counter: 4 })).status).toBe(401);
    expect((await release(env, host2, { counter: 1 })).status).toBe(200);
  });

  test("expect_kek:false over an existing KEK is refused", async () => {
    const { env, admin } = await enrolledEnv();
    expect((await openWindow(env, admin, { expect_kek: false })).status).toBe(200);
    const r = await enroll(env, await genKey());
    expect([r.status, r.json.reason]).toEqual([409, "kek_exists"]);
  });

  test("from an address other than the window's pinned IPv4 is refused", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    await openWindow(env, admin);
    const r = await enroll(env, await genKey(), { ip: "198.51.100.9" });
    expect([r.status, r.json.reason]).toEqual([403, "ip"]);
  });

  test("re-enroll over an unacknowledged recovery is refused unless the window discards it", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    expect((await openWindow(env, admin, { expect_kek: true })).status).toBe(200);
    const host2 = await genKey();
    const r = await enroll(env, host2, { age_r: "age-ciphertext-BBBB", r_sha256: "b".repeat(64) });
    expect([r.status, r.json.reason]).toEqual([409, "recovery_unacked"]);
    expect((await s.get("recovery")).age_ciphertext).toBe("age-ciphertext-AAAA");
    expect(cap.events().some((e) => e.tags.event === "refusal" && e.tags.reason === "recovery_unacked")).toBe(true);
    expect((await openWindow(env, admin, { expect_kek: true, discard_unacked_recovery: true })).status).toBe(200);
    expect((await enroll(env, host2, { age_r: "age-ciphertext-BBBB", r_sha256: "b".repeat(64) })).status).toBe(200);
    expect((await s.get("recovery")).age_ciphertext).toBe("age-ciphertext-BBBB");
  });

  test("a window with a non-boolean discard_unacked_recovery is refused", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const r = await openWindow(env, admin, { discard_unacked_recovery: "yes" });
    expect([r.status, r.json.reason]).toEqual([400, "discard_unacked_recovery"]);
  });

  test("a retry of a committed enroll (lost response) is 200 without a window and writes nothing", async () => {
    const { env, host } = await enrolledEnv();
    const s = env.__storage("prd");
    const before = s.snapshot();
    const writes = s.writes;
    const again = await enroll(env, host);
    expect(again.status).toBe(200);
    expect(again.json).toEqual({ enrolled: true, kek_version: 1 });
    expect(s.snapshot()).toBe(before);
    expect(s.writes).toBe(writes);
    // Once a release has happened, the same body is no longer a retry.
    expect((await release(env, host, { counter: 1 })).status).toBe(200);
    expect((await enroll(env, host)).json.reason).toBe("no_window");
  });

  test("a retry with another R is not a retry", async () => {
    const { env, host } = await enrolledEnv();
    const r = await enroll(env, host, { r_sha256: "d".repeat(64) });
    expect([r.status, r.json.reason]).toEqual([409, "no_window"]);
  });

  test("enroll is refused while locked and with _control unreachable", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await openWindow(env, admin)).status).toBe(200);
    expect((await adminPost(env, "lock", {}, admin.lock)).status).toBe(200);
    const host = await genKey();
    const r = await enroll(env, host);
    expect([r.status, r.json.reason]).toEqual([423, "locked"]);
    expect(await env.__storage("prd").get("meta")).toBeUndefined();
    expect((await adminPost(env, "arm", {}, admin.full)).status).toBe(200);
    env.__controlDown = true;
    const d = await enroll(env, host);
    expect([d.status, d.json.reason]).toEqual([503, "control_unreachable"]);
    env.__controlDown = false;
    expect((await enroll(env, host)).status).toBe(200);
  });

  test("an age_r larger than 1 KiB is 413", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    await openWindow(env, admin);
    const r = await enroll(env, await genKey(), { age_r: "x".repeat(1025) });
    expect(r.status).toBe(413);
  });
});

describe("release", () => {
  test("returns the derived passphrase, audits it and pages", async () => {
    const { env, host } = await enrolledEnv();
    const r = await release(env, host, { counter: 1 });
    expect(r.status).toBe(200);
    expect(r.json.passphrase).toMatch(/^[0-9a-f]{64}$/);
    const s = env.__storage("prd");
    const log = await s.get("release_log");
    expect(log.length).toBe(1);
    expect(log[0].counter).toBe(1);
    const ev = cap.events().find((e) => e.tags.event === "release");
    expect(ev.level).toBe("warning");
    expect(ev.extra.source_ip).toBe("203.0.113.7");
  });

  test("an exact replay re-derives the same passphrase, writes nothing and pages", async () => {
    const { env, host } = await enrolledEnv();
    const first = await release(env, host, { counter: 5 });
    const s = env.__storage("prd");
    const before = s.snapshot();
    const writes = s.writes;
    const again = await release(env, host, { counter: 5 });
    expect(again.status).toBe(200);
    expect(again.json.passphrase).toBe(first.json.passphrase);
    expect(s.snapshot()).toBe(before);
    expect(s.writes).toBe(writes);
    const ev = cap.events().filter((e) => e.tags.event === "release");
    expect(ev.length).toBe(2);
    expect(ev[1].tags.reason).toBe("replay");
    expect(ev[1].level).toBe("warning");
  });

  test("a replay is refused after a lock (no cached bypass)", async () => {
    const { env, admin, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 7 })).status).toBe(200);
    expect((await adminPost(env, "lock", { reason: "drill" }, admin.lock)).status).toBe(200);
    const r = await release(env, host, { counter: 7 });
    expect([r.status, r.json.reason]).toEqual([423, "locked"]);
    expect(r.json.passphrase).toBeUndefined();
  });

  test("a replay is refused with _control unreachable", async () => {
    const { env, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 7 })).status).toBe(200);
    env.__controlDown = true;
    const r = await release(env, host, { counter: 7 });
    expect([r.status, r.json.reason]).toEqual([503, "control_unreachable"]);
  });

  test("equal counter with a different body is clone evidence (mutation 1)", async () => {
    const { env, host } = await enrolledEnv();
    await release(env, host, { counter: 5, boot_id: "a" });
    const r = await release(env, host, { counter: 5, boot_id: "b" });
    expect([r.status, r.json.reason]).toEqual([409, "counter"]);
    expect(r.json.passphrase).toBeUndefined();
    expect(cap.events().some((e) => e.tags.event === "clone_evidence" && e.tags.reason === "counter")).toBe(true);
  });

  test("lower counter is refused as clone evidence, nothing locked, state unchanged", async () => {
    const { env, host } = await enrolledEnv();
    await release(env, host, { counter: 5 });
    const s = env.__storage("prd");
    const before = s.snapshot();
    const r = await release(env, host, { counter: 4 });
    expect([r.status, r.json.reason]).toEqual([409, "counter"]);
    expect(s.snapshot()).toBe(before);
    expect(await env.__storage("_control").get("global_lock")).toBeFalsy();
  });

  test("valid signature from the wrong IPv4 is clone evidence and does not lock", async () => {
    const { env, host } = await enrolledEnv();
    const r = await release(env, host, { counter: 1, ip: "198.51.100.66" });
    expect([r.status, r.json.reason]).toEqual([403, "ip"]);
    expect(cap.events().some((e) => e.tags.event === "clone_evidence" && e.tags.reason === "ip")).toBe(true);
    expect(await env.__storage("_control").get("global_lock")).toBeFalsy();
  });

  test("an unsigned request with a high counter mutates nothing (mutation 7)", async () => {
    const { env, host } = await enrolledEnv();
    await release(env, host, { counter: 5 });
    const s = env.__storage("prd");
    const before = s.snapshot();
    const writesBefore = s.writes;
    // No sig header at all, a garbage signature, an empty sig header.
    for (const sig of [undefined, "AAAA", ""]) {
      const r = await call(
        env,
        await signedPost({ path: "/v1/release", label: "prd", counterOrNonce: 99, body: { label: "prd", counter: 99, boot_id: "x" }, sig }),
      );
      expect(r.status).toBe(401);
    }
    expect(s.snapshot()).toBe(before);
    expect(s.writes).toBe(writesBefore);
    expect((await s.get("meta")).last_counter).toBe(5);
  });

  test("a signature by another key is refused", async () => {
    const { env } = await enrolledEnv();
    const r = await release(env, await genKey(), { counter: 1 });
    expect([r.status, r.json.reason]).toEqual([401, "signature"]);
  });

  test("_control unreachable fails closed (mutation 8)", async () => {
    const { env, host } = await enrolledEnv();
    env.__controlDown = true;
    const r = await release(env, host, { counter: 1 });
    expect([r.status, r.json.reason]).toEqual([503, "control_unreachable"]);
    expect(r.json.passphrase).toBeUndefined();
    expect((await env.__storage("prd").get("meta")).last_counter).toBe(0);
  });

  test("a failed audit transaction returns no passphrase (mutation 6)", async () => {
    const { env, host } = await enrolledEnv();
    const s = env.__storage("prd");
    s.failTx = true;
    const r = await release(env, host, { counter: 1 });
    expect(r.status).toBe(500);
    expect(r.text).not.toMatch(/[0-9a-f]{64}/);
    expect(r.json.passphrase).toBeUndefined();
    s.failTx = false;
    expect((await s.get("meta")).last_counter).toBe(0);
    expect(await s.get("release_log")).toBeFalsy();
  });

  test("global lock refuses every label; arm restores", async () => {
    const { env, admin, host } = await enrolledEnv();
    expect((await adminPost(env, "lock", { reason: "test" }, admin.lock)).status).toBe(200);
    const r = await release(env, host, { counter: 1 });
    expect([r.status, r.json.reason]).toEqual([423, "locked"]);
    expect((await adminPost(env, "arm", {}, admin.full)).status).toBe(200);
    expect((await release(env, host, { counter: 2 })).status).toBe(200);
  });

  test("never-enrolled label refuses without writing", async () => {
    const env = makeEnv();
    await installAdminKeys();
    const r = await release(env, await genKey(), { label: "rehearsal", counter: 1 });
    expect(r.status).toBe(401);
    expect(env.__storage("rehearsal").writes).toBe(0);
  });

  test("unknown labels are 404 before any DO is touched, and are not emitted", async () => {
    const env = makeEnv();
    const host = await genKey();
    const r = await release(env, host, { label: "staging", counter: 1 });
    expect([r.status, r.json]).toEqual([404, { error: "not_found" }]);
    expect(env.__calls.jurisdiction.length).toBe(0);
    expect(cap.sent.length).toBe(0);
  });

  test("concurrent counters 6 and 5 after 4: last_counter never decreases, one of the pair succeeds", async () => {
    const { env, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 4 })).status).toBe(200);
    // Hold the first get-lock so both requests pass readControl together.
    const h = holdControl(env, "/control/get-lock");
    const p6 = release(env, host, { counter: 6 });
    await h.arrived;
    const p5 = release(env, host, { counter: 5 });
    h.release();
    const [r6, r5] = await Promise.all([p6, p5]);
    const ok = [r6, r5].filter((r) => r.status === 200);
    expect(ok.length).toBe(1);
    const meta = await env.__storage("prd").get("meta");
    expect(meta.last_counter).toBeGreaterThanOrEqual(5);
    expect(meta.last_counter).toBe(ok[0] === r6 ? 6 : 5);
    const loser = ok[0] === r6 ? r5 : r6;
    expect([409, 503]).toContain(loser.status);
    expect(loser.json.passphrase).toBeUndefined();
  });

  test("an enroll during a held readControl cannot be reverted by the in-flight release", async () => {
    const { env, admin, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 4 })).status).toBe(200);
    expect((await ack(env, admin)).status).toBe(200);
    expect((await openWindow(env, admin, { expect_kek: true })).status).toBe(200);
    const h = holdControl(env, "/control/get-lock");
    const inflight = release(env, host, { counter: 5 });
    await h.arrived;
    const host2 = await genKey();
    expect((await enroll(env, host2, { r_sha256: "c".repeat(64) })).status).toBe(200);
    h.release();
    const r = await inflight;
    expect(r.status).not.toBe(200);
    expect(r.json.passphrase).toBeUndefined();
    const meta = await env.__storage("prd").get("meta");
    expect(meta.host_pub).toBe(host2.pub);
    expect(meta.last_counter).toBe(0);
    expect((await release(env, host2, { counter: 1 })).status).toBe(200);
  });

  test("the release ring keeps at most 64 entries", async () => {
    const { env, host } = await enrolledEnv();
    for (let c = 1; c <= 70; c++) await release(env, host, { counter: c });
    const log = await env.__storage("prd").get("release_log");
    expect(log.length).toBe(64);
    expect(log[log.length - 1].counter).toBe(70);
  });
});

describe("ack-recovery", () => {
  test("a wrong hash is refused; the right hash acks and deletes age_r", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    const bad = await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "b".repeat(64) }, admin.full, { label: "prd" });
    expect([bad.status, bad.json.reason]).toEqual([409, "hash_mismatch"]);
    expect((await s.get("recovery")).age_ciphertext).toBe("age-ciphertext-AAAA");
    const good = await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "A".repeat(64) }, admin.full, { label: "prd" });
    expect(good.status).toBe(200);
    const rec = await s.get("recovery");
    expect(rec.acked_at).toBeGreaterThan(0);
    expect(rec.age_ciphertext).toBeUndefined();
    expect(JSON.stringify(s.snapshot())).not.toContain("age-ciphertext-AAAA");
  });

  test("the lock-only key cannot ack", async () => {
    const { env, admin } = await enrolledEnv();
    const r = await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64) }, admin.lock, { label: "prd" });
    expect([r.status, r.json.reason]).toEqual([403, "key_role"]);
  });
});

describe("window", () => {
  test("a nonce cannot be replayed", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const body = { label: "rehearsal", expect_kek: false, pinned_ipv4: null, window_not_after: now() + 600, nonce: "fixed-nonce-0001" };
    expect((await adminPost(env, "window", body, admin.full, { label: "rehearsal" })).status).toBe(200);
    const r = await adminPost(env, "window", body, admin.full, { label: "rehearsal" });
    expect([r.status, r.json.reason]).toEqual([409, "nonce_replay"]);
  });

  test("an expired admin envelope is refused", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const r = await adminPost(env, "window", { label: "rehearsal", expect_kek: false, pinned_ipv4: null, window_not_after: now() + 600, not_after: now() - 1 }, admin.full, { label: "rehearsal" });
    expect([r.status, r.json.reason]).toEqual([401, "expired"]);
  });

  test("prd window without pinned_ipv4 is refused", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const r = await openWindow(env, admin, { pinned_ipv4: null });
    expect([r.status, r.json.reason]).toEqual([400, "pinned_ipv4_required"]);
  });

  test("a window is refused while locked and with _control unreachable; its nonce is not consumed", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await adminPost(env, "lock", {}, admin.lock)).status).toBe(200);
    const r = await openWindow(env, admin);
    expect([r.status, r.json.reason]).toEqual([423, "locked"]);
    expect(await env.__storage("prd").get("window")).toBeUndefined();
    expect(await env.__storage("prd").get("nonces")).toBeUndefined();
    env.__controlDown = true;
    const d = await openWindow(env, admin);
    expect([d.status, d.json.reason]).toEqual([503, "control_unreachable"]);
    expect(await env.__storage("prd").get("window")).toBeUndefined();
  });

  test("window-open returns a boolean only, for prd only", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const closed = await call(env, new Request("https://keyward.soleur.ai/v1/window-open?label=prd"));
    expect(closed.json).toEqual({ open: false });
    await openWindow(env, admin);
    const open = await call(env, new Request("https://keyward.soleur.ai/v1/window-open?label=prd"));
    expect(open.json).toEqual({ open: true });
    const other = await call(env, new Request("https://keyward.soleur.ai/v1/window-open?label=rehearsal"));
    expect(other.status).toBe(404);
  });

  test("a label-DO admin call with a signature from neither admin key is refused", async () => {
    const env = makeEnv();
    await installAdminKeys();
    const rogue = { full: await genKey() };
    const r = await openWindow(env, rogue);
    expect([r.status, r.json.reason]).toEqual([401, "signature"]);
    expect(await env.__storage("prd").get("window")).toBeUndefined();
  });
});

describe("status", () => {
  test("redacted per-label state; age_r only while unacknowledged", async () => {
    const { env, admin, host } = await enrolledEnv();
    await release(env, host, { counter: 1 });
    const r = await adminPost(env, "status", {}, admin.full);
    expect(r.status).toBe(200);
    const prd = r.json.labels.find((l) => l.label === "prd");
    expect(prd.has_kek).toBe(true);
    expect(prd.last_counter).toBe(1);
    expect(prd.recovery.acked).toBe(false);
    expect(prd.recovery.age_r).toBe("age-ciphertext-AAAA");
    expect(prd.releases.length).toBe(1);
    expect(JSON.stringify(r.json)).not.toMatch(/"kek"|passphrase/);
    expect(r.text).not.toContain((await release(env, host, { counter: 1 })).json.passphrase);
    await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64) }, admin.full, { label: "prd" });
    const after = await adminPost(env, "status", {}, admin.full);
    expect(after.json.labels.find((l) => l.label === "prd").recovery.age_r).toBeUndefined();
  });
});
