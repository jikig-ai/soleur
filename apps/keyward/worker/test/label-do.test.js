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
import { ORIGIN } from "../src/config.js";
import { resetHealthCache } from "../src/control-do.js";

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
    // Before the host enrolls, status and the window page both show the discard.
    const st = await adminPost(env, "status", {}, admin.full);
    expect(st.json.labels.find((l) => l.label === "prd").window.discard_unacked_recovery).toBe(true);
    const win = cap.events().filter((e) => e.tags.event === "admin" && e.extra.op === "window");
    expect(win.map((e) => e.extra.discard_unacked_recovery)).toEqual(["false", "false", "true"]);
    expect((await enroll(env, host2, { age_r: "age-ciphertext-BBBB", r_sha256: "b".repeat(64) })).status).toBe(200);
    expect((await s.get("recovery")).age_ciphertext).toBe("age-ciphertext-BBBB");
    const enrolls = cap.events().filter((e) => e.tags.event === "enroll");
    expect(enrolls.map((e) => e.tags.reason ?? null)).toEqual([null, "discarded_unacked_recovery"]);
  });

  test("an enroll over an acknowledged recovery does not report a discard; status shows discard false", async () => {
    const { env, admin } = await enrolledEnv();
    expect((await ack(env, admin)).status).toBe(200);
    expect((await openWindow(env, admin, { expect_kek: true, discard_unacked_recovery: true })).status).toBe(200);
    expect((await enroll(env, await genKey(), { r_sha256: "b".repeat(64) })).status).toBe(200);
    expect(cap.events().filter((e) => e.tags.event === "enroll").every((e) => e.tags.reason === undefined)).toBe(true);
    expect((await openWindow(env, admin, { expect_kek: true })).status).toBe(200);
    const st = await adminPost(env, "status", {}, admin.full);
    expect(st.json.labels.find((l) => l.label === "prd").window.discard_unacked_recovery).toBe(false);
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
    const sent = cap.sent.length;
    const again = await enroll(env, host);
    expect(again.status).toBe(200);
    expect(again.json).toEqual({ enrolled: true, kek_version: 1 });
    expect(s.snapshot()).toBe(before);
    expect(s.writes).toBe(writes);
    // It pages, but a captured body can be replayed: a second retry inside
    // the throttle window is answered and held, not paged again.
    expect((await enroll(env, host)).status).toBe(200);
    const ev = cap.events().slice(sent);
    expect(ev.map((e) => [e.tags.event, e.tags.reason, e.level])).toEqual([["enroll", "retry", "warning"]]);
    // Once a release has happened, the same body is no longer a retry.
    expect((await release(env, host, { counter: 1 })).status).toBe(200);
    expect((await enroll(env, host)).json.reason).toBe("no_window");
  });

  test("a retry is answered only within windowMaxS of the enroll", async () => {
    const { env, host } = await enrolledEnv();
    const s = env.__storage("prd");
    const rec = await s.get("recovery");
    await s.put("recovery", { ...rec, enrolled_at: now() - 1790 });
    expect((await enroll(env, host)).status).toBe(200);
    await s.put("recovery", { ...rec, enrolled_at: now() - 1801 });
    const sent = cap.sent.length;
    const r = await enroll(env, host);
    expect([r.status, r.json.reason]).toEqual([409, "no_window"]);
    expect(cap.events().slice(sent).map((e) => [e.tags.event, e.tags.reason])).toEqual([["refusal", "no_window"]]);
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

  test("a post-quantum age_r (an armored ML-KEM-768 + X25519 ciphertext of R is 2,360 bytes) enrolls", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    await openWindow(env, admin);
    expect((await enroll(env, await genKey(), { age_r: "x".repeat(2360) })).status).toBe(200);
  });

  test("a maximal 4 KiB age_r fits the 8 KiB body cap (the whole enroll body is over 4 KiB)", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    await openWindow(env, admin);
    expect((await enroll(env, await genKey(), { age_r: "x".repeat(4096) })).status).toBe(200);
  });

  test("an age_r larger than 4 KiB is 413", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    await openWindow(env, admin);
    const r = await enroll(env, await genKey(), { age_r: "x".repeat(4097) });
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

  // holdTransactions(2) makes both requests decide on the same meta before
  // either commits, so the in-transaction re-check is what decides the loser.
  const race = async (env, a, b) => {
    env.__storage("prd").holdTransactions(2);
    const [ra, rb] = await Promise.all([release(env, a.host, a.args), release(env, b.host, b.args)]);
    const winner = [ra, rb].filter((r) => r.status === 200);
    expect(winner.length).toBe(1);
    return { winner: winner[0], loser: winner[0] === ra ? rb : ra, loserArgs: winner[0] === ra ? b.args : a.args };
  };
  const conflictEvents = () => cap.events().filter((e) => e.tags.event === "refusal" && e.tags.reason === "conflict");

  test("concurrent counters 6 and 5 after 4: the loser is 503 conflict, last_counter is the winner's", async () => {
    const { env, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 4 })).status).toBe(200);
    const { winner, loser, loserArgs } = await race(env, { host, args: { counter: 6 } }, { host, args: { counter: 5 } });
    expect([loser.status, loser.json]).toEqual([503, { error: "refused", reason: "conflict" }]);
    const meta = await env.__storage("prd").get("meta");
    expect(meta.last_counter).toBe(loserArgs.counter === 5 ? 6 : 5);
    expect(winner.json.passphrase).toMatch(/^[0-9a-f]{64}$/);
    const ev = conflictEvents();
    expect(ev.length).toBe(1);
    expect(ev[0].extra.counter).toBe(loserArgs.counter);
  });

  test("two identical concurrent releases: one 200, one 503 conflict, and the loser's retry is a 200 replay", async () => {
    const { env, host } = await enrolledEnv();
    const args = { counter: 5, boot_id: "boot-same" };
    const { winner, loser } = await race(env, { host, args }, { host, args });
    expect([loser.status, loser.json.reason]).toEqual([503, "conflict"]);
    expect(conflictEvents().length).toBe(1);
    const retry = await release(env, host, args);
    expect(retry.status).toBe(200);
    expect(retry.json.passphrase).toBe(winner.json.passphrase);
    const last = cap.events().filter((e) => e.tags.event === "release").at(-1);
    expect(last.tags.reason).toBe("replay");
  });

  test("two boots at the same counter: the loser gets 503 conflict, then clone_evidence on retry", async () => {
    const { env, host } = await enrolledEnv();
    const { loser, loserArgs } = await race(env, { host, args: { counter: 5, boot_id: "boot-a" } }, { host, args: { counter: 5, boot_id: "boot-b" } });
    expect([loser.status, loser.json.reason]).toEqual([503, "conflict"]);
    expect(conflictEvents().length).toBe(1);
    const retry = await release(env, host, loserArgs);
    expect([retry.status, retry.json.reason]).toEqual([409, "counter"]);
    expect(retry.json.passphrase).toBeUndefined();
    expect(cap.events().some((e) => e.tags.event === "clone_evidence" && e.tags.reason === "counter" && e.extra.boot_id === loserArgs.boot_id)).toBe(true);
  });

  test("two concurrent enrolls in one window: the loser is 503 conflict and the window is consumed once", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await openWindow(env, admin, { label: "rehearsal", pinned_ipv4: null })).status).toBe(200);
    const [h1, h2] = [await genKey(), await genKey()];
    env.__storage("rehearsal").holdTransactions(2);
    const rs = await Promise.all([enroll(env, h1, { label: "rehearsal" }), enroll(env, h2, { label: "rehearsal" })]);
    expect(rs.map((r) => r.status).sort()).toEqual([200, 503]);
    const loser = rs.find((r) => r.status === 503);
    expect(loser.json.reason).toBe("conflict");
    const winnerKey = rs[0].status === 200 ? h1 : h2;
    expect((await env.__storage("rehearsal").get("meta")).host_pub).toBe(winnerKey.pub);
    expect(await env.__storage("rehearsal").get("window")).toBeUndefined();
  });

  test("an enroll during a held readControl: the in-flight release re-reads meta and is 401 signature", async () => {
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
    // The decision is retaken on meta read after readControl: the old key no
    // longer verifies. Reading meta before readControl would give 503 conflict.
    expect([r.status, r.json]).toEqual([401, { error: "refused", reason: "signature" }]);
    expect(cap.events().some((e) => e.tags.event === "refusal" && e.tags.reason === "signature" && e.extra.counter === 5)).toBe(true);
    const meta = await env.__storage("prd").get("meta");
    expect(meta.host_pub).toBe(host2.pub);
    expect(meta.last_counter).toBe(0);
    expect((await release(env, host2, { counter: 1 })).status).toBe(200);
  });

  test("a flood of unsigned releases and enrolls never reaches _control", async () => {
    const { env, admin, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 1 })).status).toBe(200);
    const controlCalls = [];
    env.__beforeControl = async (p) => {
      controlCalls.push(p);
    };
    const rogue = await genKey();
    for (let i = 0; i < 10; i++) {
      // An empty and a garbage sig header (an absent one is covered by mutation 7).
      for (const sig of ["", "AAAA"]) expect((await release(env, host, { counter: 50 + i, sig })).status).toBe(401);
      expect((await release(env, rogue, { counter: 50 + i })).status).toBe(401);
      // No window open: refused before any signature or control check.
      expect((await enroll(env, rogue)).status).toBe(409);
    }
    expect(controlCalls).toEqual([]);
    // With a window open, an enroll whose signature does not verify is refused
    // before _control too.
    env.__beforeControl = undefined;
    expect((await openWindow(env, admin, { expect_kek: true })).status).toBe(200);
    env.__beforeControl = async (p) => {
      controlCalls.push(p);
    };
    for (let i = 0; i < 10; i++) {
      const body = { label: "prd", host_pub: rogue.pub, counter: 0, age_r: "x", r_sha256: "e".repeat(64), boot_id: "b" };
      const r = await call(env, await signedPost({ path: "/v1/enroll", label: "prd", counterOrNonce: 0, body, sig: "AAAA" }));
      expect([r.status, r.json.reason]).toEqual([401, "signature"]);
    }
    expect(controlCalls).toEqual([]);
    // One event per (label, reason), not one per request.
    const reasons = cap.events().filter((e) => e.tags.event === "refusal").map((e) => e.tags.reason);
    expect(reasons.filter((r) => r === "signature").length).toBe(1);
    expect(reasons.filter((r) => r === "no_window").length).toBe(1);
  });

  test("the release ring keeps at most 64 entries", async () => {
    const { env, host } = await enrolledEnv();
    for (let c = 1; c <= 70; c++) await release(env, host, { counter: c });
    const log = await env.__storage("prd").get("release_log");
    expect(log.length).toBe(64);
    expect(log[log.length - 1].counter).toBe(70);
  });
});

describe("signed bytes bind v2 and ORIGIN (#13799, T1b)", () => {
  // Every row is an otherwise-valid request by the right key; only the signed form differs.
  const FOREIGN = "https://keyward.soleur.ai";

  for (const [name, opts] of [
    ["the v1 form (no ORIGIN, no suite)", { signV1: true }],
    [`another origin (${FOREIGN})`, { signOrigin: FOREIGN }],
  ]) {
    test(`release: a request signed over ${name} is refused and changes nothing`, async () => {
      const { env, host } = await enrolledEnv();
      const s = env.__storage("prd");
      const before = s.snapshot();
      const writes = s.writes;
      const r = await release(env, host, { counter: 1, ...opts });
      expect([r.status, r.json.reason]).toEqual([401, "signature"]);
      expect(r.json.passphrase).toBeUndefined();
      expect(s.snapshot()).toBe(before);
      expect(s.writes).toBe(writes);
      expect((await s.get("meta")).last_counter).toBe(0);
      // Control: the same request signed over v2 and ORIGIN is released.
      expect((await release(env, host, { counter: 1 })).status).toBe(200);
    });

    test(`enroll: a request signed over ${name} is refused and leaves the window open`, async () => {
      const env = makeEnv();
      const admin = await installAdminKeys();
      expect((await openWindow(env, admin)).status).toBe(200);
      const s = env.__storage("prd");
      const before = s.snapshot();
      const host = await genKey();
      const r = await enroll(env, host, opts);
      expect([r.status, r.json.reason]).toEqual([401, "signature"]);
      expect(s.snapshot()).toBe(before);
      expect(await s.get("meta")).toBeUndefined();
      expect(await s.get("kek")).toBeUndefined();
      // Control: the same enroll signed over v2 and ORIGIN succeeds.
      expect((await enroll(env, host)).status).toBe(200);
    });
  }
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
    const closed = await call(env, new Request(`${ORIGIN}/v1/window-open?label=prd`));
    expect(closed.json).toEqual({ open: false });
    await openWindow(env, admin);
    const open = await call(env, new Request(`${ORIGIN}/v1/window-open?label=prd`));
    expect(open.json).toEqual({ open: true });
    const other = await call(env, new Request(`${ORIGIN}/v1/window-open?label=rehearsal`));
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

describe("reset-label (#13895)", () => {
  const reset = (env, admin, body = {}, opts = {}) => {
    const label = opts.label ?? body.label ?? "prd";
    return adminPost(env, "reset-label", { label, expect_kek_version: 1, ...body }, opts.key ?? admin.full, { label, ...opts });
  };

  test("happy path: deletes kek & window, preserves recovery & release_log, keeps status schema unchanged, refuses old host & retry, emits admin page", async () => {
    const { env, admin, host } = await enrolledEnv();
    expect((await release(env, host, { counter: 1 })).status).toBe(200);
    expect((await openWindow(env, admin, { expect_kek: true, discard_unacked_recovery: true })).status).toBe(200);
    expect((await call(env, new Request(`${ORIGIN}/v1/window-open?label=prd`))).json).toEqual({ open: true });

    const s = env.__storage("prd");
    const recBefore = await s.get("recovery");
    const logBefore = await s.get("release_log");
    const sentBefore = cap.sent.length;

    const r = await reset(env, admin, { expect_kek_version: 1, reason: "suspected compromise" });
    expect(r.status).toBe(200);
    expect(r.json).toEqual({ reset: true, previous_kek_version: 1, next_kek_version: 2 });

    expect(await s.get("kek")).toBeUndefined();
    expect(await s.get("window")).toBeUndefined();
    expect(await s.get("recovery")).toEqual(recBefore);
    expect(await s.get("release_log")).toEqual(logBefore);
    expect((await call(env, new Request(`${ORIGIN}/v1/window-open?label=prd`))).json).toEqual({ open: false });

    // Old host release and enroll-retry both refused
    const rel = await release(env, host, { counter: 2 });
    expect([rel.status, rel.json.reason]).toEqual([401, "not_enrolled"]);
    const retry = await enroll(env, host);
    expect([retry.status, retry.json.reason]).toEqual([409, "no_window"]);

    // Status returns exact unchanged schema (no next_kek_version leaked)
    const st = await adminPost(env, "status", {}, admin.full);
    const prd = st.json.labels.find((l) => l.label === "prd");
    expect(prd).toMatchObject({
      label: "prd",
      has_kek: false,
      kek_version: null,
      host_key_fp: null,
      last_counter: null,
      pinned_ipv4: null,
      window: null,
    });
    expect(Object.hasOwn(prd, "next_kek_version")).toBe(false);
    expect(prd.recovery.acked).toBe(false);
    expect(prd.releases.length).toBe(1);

    // Telemetry page
    const ev = cap.events().slice(sentBefore).find((e) => e.tags.event === "admin" && e.extra.op === "reset-label");
    expect(ev).toBeDefined();
    expect(ev.level).toBe("warning");
    expect(ev.tags).toEqual({ component: "keyward", event: "admin", label: "prd" });
    expect(ev.extra.key_role).toBe("full");
    expect(ev.extra.kek_version).toBe(1);
    expect(ev.extra.host_key_fp).toMatch(/^[0-9a-f]{16}$/);
    expect(ev.extra.admin_reason).toBe("suspected compromise");
    expect(ev.extra.source_ip).toBeUndefined();
  });

  test("full re-enrollment cycle: v1 -> reset -> v2 (distinct P2 !== P1) -> reset -> v3", async () => {
    const { env, admin, host } = await enrolledEnv();
    const p1 = (await release(env, host, { counter: 1 })).json.passphrase;

    expect((await reset(env, admin, { expect_kek_version: 1 })).json).toEqual({ reset: true, previous_kek_version: 1, next_kek_version: 2 });
    expect((await openWindow(env, admin, { expect_kek: false, discard_unacked_recovery: true })).status).toBe(200);
    const host2 = await genKey();
    const e2 = await enroll(env, host2, { r_sha256: "b".repeat(64) });
    expect([e2.status, e2.json]).toEqual([200, { enrolled: true, kek_version: 2 }]);
    expect((await env.__storage("prd").get("kek")).length).toBe(32);
    const p2 = (await release(env, host2, { counter: 1 })).json.passphrase;
    expect(p2).not.toBe(p1);
    expect(Object.hasOwn(await env.__storage("prd").get("meta"), "next_kek_version")).toBe(false);

    expect((await reset(env, admin, { expect_kek_version: 2 })).json).toEqual({ reset: true, previous_kek_version: 2, next_kek_version: 3 });
    expect((await openWindow(env, admin, { expect_kek: false, discard_unacked_recovery: true })).status).toBe(200);
    const host3 = await genKey();
    const e3 = await enroll(env, host3, { r_sha256: "c".repeat(64) });
    expect([e3.status, e3.json]).toEqual([200, { enrolled: true, kek_version: 3 }]);
    const p3 = (await release(env, host3, { counter: 1 })).json.passphrase;
    expect(p3).not.toBe(p2);
    expect(p3).not.toBe(p1);
  });

  test("kek_missing recovery: meta.has_kek true with deleted kek resets and re-enrolls at v2", async () => {
    const { env, admin, host } = await enrolledEnv();
    await env.__storage("prd").delete("kek");
    expect([(await release(env, host, { counter: 1 })).status, (await release(env, host, { counter: 2 })).json.reason]).toEqual([500, "kek_missing"]);

    const r = await reset(env, admin, { expect_kek_version: 1, reason: "kek_missing" });
    expect([r.status, r.json]).toEqual([200, { reset: true, previous_kek_version: 1, next_kek_version: 2 }]);
    expect((await openWindow(env, admin, { expect_kek: false, discard_unacked_recovery: true })).status).toBe(200);
    const e = await enroll(env, await genKey(), { r_sha256: "d".repeat(64) });
    expect([e.status, e.json]).toEqual([200, { enrolled: true, kek_version: 2 }]);
  });

  test("orphan-kek recovery: kek present with meta absent resets with expect_kek_version: null -> next 2", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const s = env.__storage("prd");
    await s.put("kek", new Uint8Array(32).fill(7));

    const bad = await reset(env, admin, { expect_kek_version: 1 });
    expect([bad.status, bad.json.reason]).toEqual([409, "kek_version_mismatch"]);

    const r = await reset(env, admin, { expect_kek_version: null, reason: "orphan recovery" });
    expect([r.status, r.json]).toEqual([200, { reset: true, previous_kek_version: null, next_kek_version: 2 }]);
    expect(await s.get("kek")).toBeUndefined();
    expect((await openWindow(env, admin, { expect_kek: false })).status).toBe(200);
    const e = await enroll(env, await genKey());
    expect([e.status, e.json]).toEqual([200, { enrolled: true, kek_version: 2 }]);
  });

  test("succeeds while globally locked and while _control is unreachable (CTO T3)", async () => {
    const { env, admin } = await enrolledEnv();
    expect((await adminPost(env, "lock", { reason: "compromise" }, admin.lock)).status).toBe(200);
    const r1 = await reset(env, admin, { expect_kek_version: 1 });
    expect([r1.status, r1.json]).toEqual([200, { reset: true, previous_kek_version: 1, next_kek_version: 2 }]);

    // Re-enroll after arming, then take _control down
    expect((await adminPost(env, "arm", {}, admin.full)).status).toBe(200);
    expect((await openWindow(env, admin, { expect_kek: false, discard_unacked_recovery: true })).status).toBe(200);
    expect((await enroll(env, await genKey(), { r_sha256: "b".repeat(64) })).status).toBe(200);
    env.__controlDown = true;
    const sentBefore = cap.sent.length;
    const r2 = await reset(env, admin, { expect_kek_version: 2 });
    expect([r2.status, r2.json]).toEqual([200, { reset: true, previous_kek_version: 2, next_kek_version: 3 }]);
    expect(cap.events().slice(sentBefore).some((e) => e.tags.event === "refusal" && e.tags.reason === "register_failed")).toBe(true);
  });

  test("post-reset ack-recovery succeeds and clears /health degradation", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    const rec = await s.get("recovery");
    await s.put("recovery", { ...rec, enrolled_at: now() - 90_000 });
    resetHealthCache(env);
    expect((await call(env, new Request(`${ORIGIN}/health`))).json).toEqual({ status: "degraded" });

    expect((await reset(env, admin, { expect_kek_version: 1 })).status).toBe(200);
    // Recovery is still unacked, so /health stays degraded until acked
    resetHealthCache(env);
    expect((await call(env, new Request(`${ORIGIN}/health`))).json).toEqual({ status: "degraded" });
    expect((await ack(env, admin)).status).toBe(200);
    expect((await s.get("recovery")).acked_at).toBeGreaterThan(0);
    resetHealthCache(env);
    expect((await call(env, new Request(`${ORIGIN}/health`))).json).toEqual({ status: "ok" });
  });

  test("auth, role, origin, v1, expiry, label-mismatch, reason, double-reset, and replay refusals mutate nothing and leave refusal nonces unconsumed", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    const snap = s.snapshot();
    const w0 = s.writes;

    const lockRes = await reset(env, admin, { expect_kek_version: 1 }, { key: admin.lock });
    expect([lockRes.status, lockRes.json.reason]).toEqual([403, "key_role"]);

    const rogueRes = await reset(env, admin, { expect_kek_version: 1 }, { key: await genKey() });
    expect([rogueRes.status, rogueRes.json.reason]).toEqual([401, "signature"]);

    const originRes = await reset(env, admin, { expect_kek_version: 1 }, { signOrigin: "https://keyward.soleur.ai" });
    expect([originRes.status, originRes.json.reason]).toEqual([401, "signature"]);

    const v1Res = await reset(env, admin, { expect_kek_version: 1 }, { signV1: true });
    expect([v1Res.status, v1Res.json.reason]).toEqual([401, "signature"]);

    const expRes = await reset(env, admin, { expect_kek_version: 1, not_after: now() - 1 });
    expect([expRes.status, expRes.json.reason]).toEqual([401, "expired"]);

    const badReasonNonce = "reusable-refusal-nonce-01";
    const badReason = await reset(env, admin, { expect_kek_version: 1, reason: "bad\nline", nonce: badReasonNonce });
    expect([badReason.status, badReason.json.reason]).toEqual([400, "reason"]);

    const mismatchNonce = "reusable-mismatch-nonce-02";
    const mismatch = await reset(env, admin, { expect_kek_version: 2, nonce: mismatchNonce });
    expect([mismatch.status, mismatch.json.reason]).toEqual([409, "kek_version_mismatch"]);

    // Label mismatch at edge (routed to body.label=rehearsal while signed for prd -> 401 signature)
    const badLabel = await adminPost(env, "reset-label", { label: "rehearsal", expect_kek_version: 1 }, admin.full, { label: "prd" });
    expect([badLabel.status, badLabel.json.reason]).toEqual([401, "signature"]);

    // Direct in-account DO call with x-kw-label=prd but body.label=rehearsal -> 400 label
    const directBody = JSON.stringify({ label: "rehearsal", expect_kek_version: 1, nonce: "direct-label-mismatch-01", not_after: now() + 300 });
    const directSigned = await signedPost({ path: "/v1/admin/reset-label", label: "prd", counterOrNonce: "direct-label-mismatch-01", body: directBody, key: admin.full });
    const directRes = await env.KEYWARD.get(env.KEYWARD.jurisdiction("eu").idFromName("prd")).fetch(
      new Request("https://keyward.internal/label/reset-label", {
        method: "POST",
        headers: { sig: directSigned.headers.get("sig"), "x-kw-label": "prd" },
        body: directBody,
      }),
    );
    expect([directRes.status, (await directRes.json()).reason]).toEqual([400, "label"]);

    expect(s.snapshot()).toBe(snap);
    expect(s.writes).toBe(w0);

    // Nonce from refused mismatch request was NOT consumed and succeeds when fixed
    const ok = await reset(env, admin, { expect_kek_version: 1, nonce: mismatchNonce });
    expect(ok.status).toBe(200);

    // Replaying the committed nonce fails 409 nonce_replay
    const wAfter = s.writes;
    const replay = await reset(env, admin, { expect_kek_version: 1, nonce: mismatchNonce });
    expect([replay.status, replay.json.reason]).toEqual([409, "nonce_replay"]);
    expect(s.writes).toBe(wAfter);

    // Double-reset with fresh nonce returns 409 no_kek with zero writes and nonce unconsumed
    const freshNonce = "fresh-double-reset-nonce-03";
    const dbl = await reset(env, admin, { expect_kek_version: null, nonce: freshNonce });
    expect([dbl.status, dbl.json.reason]).toEqual([409, "no_kek"]);
    expect(s.writes).toBe(wAfter);
    expect(Object.hasOwn((await s.get("nonces")) ?? {}, freshNonce)).toBe(false);
  });

  test("concurrent same-nonce reset-label: one 200, one 409 nonce_replay", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    const h = s.holdTransactions(2);
    const body = { label: "prd", expect_kek_version: 1, nonce: "same-race-nonce-0001" };
    const p1 = adminPost(env, "reset-label", body, admin.full, { label: "prd" });
    await h.at(1);
    const p2 = adminPost(env, "reset-label", body, admin.full, { label: "prd" });
    const [r1, r2] = await Promise.all([p1, p2]);
    expect([r1.status, r2.status]).toEqual([200, 409]);
    expect(r2.json.reason).toBe("nonce_replay");
  });

  test("concurrent distinct-nonce reset-label: winner 200, loser 409 no_kek with loser nonce unconsumed", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    const h = s.holdTransactions(2);
    const p1 = reset(env, admin, { expect_kek_version: 1, nonce: "race-reset-nonce-001" });
    await h.at(1);
    const p2 = reset(env, admin, { expect_kek_version: 1, nonce: "race-reset-nonce-002" });
    const [r1, r2] = await Promise.all([p1, p2]);
    expect([r1.status, r2.status]).toEqual([200, 409]);
    expect(r2.json.reason).toBe("no_kek");
    const nonces = await s.get("nonces");
    expect(Object.hasOwn(nonces, "race-reset-nonce-001")).toBe(true);
    expect(Object.hasOwn(nonces, "race-reset-nonce-002")).toBe(false);
  });

  test("concurrent window + reset-label in BOTH commit orders preserves BOTH nonces", async () => {
    // Order A: window commits first, reset-label commits second
    {
      const { env, admin } = await enrolledEnv();
      const s = env.__storage("prd");
      const h = s.holdTransactions(2);
      const wn = "win-first-nonce-0001";
      const rn = "rst-second-nonce-001";
      const p1 = openWindow(env, admin, { expect_kek: true, nonce: wn });
      await h.at(1);
      const p2 = reset(env, admin, { expect_kek_version: 1, nonce: rn });
      const [r1, r2] = await Promise.all([p1, p2]);
      expect([r1.status, r2.status]).toEqual([200, 200]);
      const nonces = await s.get("nonces");
      expect(Object.hasOwn(nonces, wn)).toBe(true);
      expect(Object.hasOwn(nonces, rn)).toBe(true);
      expect(await s.get("window")).toBeUndefined();
      // Replaying window's nonce fails 409 nonce_replay
      expect([(await openWindow(env, admin, { expect_kek: false, nonce: wn })).status, (await reset(env, admin, { expect_kek_version: null, nonce: rn })).json.reason]).toEqual([409, "nonce_replay"]);
    }
    // Order B: reset-label commits first, window commits second (tests handleWindow recordNonce merge)
    {
      const { env, admin } = await enrolledEnv();
      const s = env.__storage("prd");
      const h = s.holdTransactions(2);
      const rn = "rst-first-nonce-0002";
      const wn = "win-second-nonce-002";
      const p1 = reset(env, admin, { expect_kek_version: 1, nonce: rn });
      await h.at(1);
      const p2 = openWindow(env, admin, { expect_kek: false, nonce: wn });
      const [r1, r2] = await Promise.all([p1, p2]);
      expect([r1.status, r2.status]).toEqual([200, 200]);
      const nonces = await s.get("nonces");
      expect(Object.hasOwn(nonces, rn)).toBe(true);
      expect(Object.hasOwn(nonces, wn)).toBe(true);
      expect((await reset(env, admin, { expect_kek_version: null, nonce: rn })).json.reason).toBe("nonce_replay");
    }
  });

  test("concurrent release + reset-label in BOTH commit orders", async () => {
    // Release commits first -> reset-label STILL revokes KEK (200)
    {
      const { env, admin, host } = await enrolledEnv();
      const s = env.__storage("prd");
      const h = s.holdTransactions(2);
      const p1 = release(env, host, { counter: 1 });
      await h.at(1);
      const p2 = reset(env, admin, { expect_kek_version: 1 });
      const [r1, r2] = await Promise.all([p1, p2]);
      expect([r1.status, r2.status]).toEqual([200, 200]);
      expect(await s.get("kek")).toBeUndefined();
    }
    // Reset commits first -> release aborts 503 conflict
    {
      const { env, admin, host } = await enrolledEnv();
      const s = env.__storage("prd");
      const h = s.holdTransactions(2);
      const p1 = reset(env, admin, { expect_kek_version: 1 });
      await h.at(1);
      const p2 = release(env, host, { counter: 1 });
      const [r1, r2] = await Promise.all([p1, p2]);
      expect([r1.status, r2.status, r2.json.reason]).toEqual([200, 503, "conflict"]);
      expect(r2.json.passphrase).toBeUndefined();
    }
    // Reset commits between release's decide(control) and s.get("kek") -> 503 conflict, NOT 500 kek_missing
    {
      const { env, admin, host } = await enrolledEnv();
      const s = env.__storage("prd");
      const sentBefore = cap.sent.length;
      const origGet = s.get.bind(s);
      let resetDone = false;
      let resetRes;
      s.get = async (k) => {
        if (k === "kek" && !resetDone) {
          resetDone = true;
          resetRes = await reset(env, admin, { expect_kek_version: 1 });
        }
        return origGet(k);
      };
      let rel;
      try {
        rel = await release(env, host, { counter: 1 });
      } finally {
        s.get = origGet;
      }
      expect([resetRes.status, rel.status, rel.json.reason]).toEqual([200, 503, "conflict"]);
      expect(rel.json.passphrase).toBeUndefined();
      const evs = cap.events().slice(sentBefore);
      expect(evs.some((e) => e.tags.event === "refusal" && e.tags.reason === "conflict")).toBe(true);
      expect(evs.some((e) => e.tags.reason === "kek_missing")).toBe(false);
    }
  });

  test("concurrent enroll (first) + reset-label (expect_kek_version: null) refuses 409 kek_version_mismatch with nonce unconsumed", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const s = env.__storage("prd");
    await s.put("kek", new Uint8Array(32).fill(5));
    expect((await openWindow(env, admin, { expect_kek: false })).status).toBe(200);
    const h = s.holdTransactions(2);
    const host = await genKey();
    const p1 = enroll(env, host);
    await h.at(1);
    const rn = "enroll-race-reset-nonce-01";
    const p2 = reset(env, admin, { expect_kek_version: null, nonce: rn });
    const [r1, r2] = await Promise.all([p1, p2]);
    expect([r1.status, r2.status, r2.json.reason]).toEqual([200, 409, "kek_version_mismatch"]);
    expect(Object.hasOwn((await s.get("nonces")) ?? {}, rn)).toBe(false);
  });

  test("s.failTx = true rolls back atomically: 500 internal, snapshot unchanged, no event:admin emitted", async () => {
    const { env, admin } = await enrolledEnv();
    expect((await openWindow(env, admin, { expect_kek: true })).status).toBe(200);
    const s = env.__storage("prd");
    const before = s.snapshot();
    const sentBefore = cap.sent.length;
    s.failTx = true;
    const r = await reset(env, admin, { expect_kek_version: 1 });
    s.failTx = false;
    expect([r.status, r.json]).toEqual([500, { error: "internal" }]);
    expect(s.snapshot()).toBe(before);
    const evs = cap.events().slice(sentBefore);
    expect(evs.some((e) => e.tags.event === "admin")).toBe(false);
    expect(evs.some((e) => e.tags.event === "refusal" && e.tags.reason === "internal")).toBe(true);
  });

  test("direct-DO cross-label replay: valid rehearsal-signed reset-label sent to prd DO is refused 400 label", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    const snap = s.snapshot();
    const body = JSON.stringify({ label: "rehearsal", expect_kek_version: 1, nonce: "cross-label-replay-0001", not_after: now() + 300 });
    const signed = await signedPost({ path: "/v1/admin/reset-label", label: "rehearsal", counterOrNonce: "cross-label-replay-0001", body, key: admin.full });
    const res = await env.KEYWARD.get(env.KEYWARD.jurisdiction("eu").idFromName("prd")).fetch(
      new Request("https://keyward.internal/label/reset-label", {
        method: "POST",
        headers: { sig: signed.headers.get("sig"), "x-kw-label": "rehearsal" },
        body,
      }),
    );
    expect([res.status, (await res.json()).reason]).toEqual([400, "label"]);
    expect(s.snapshot()).toBe(snap);
  });

  test("concurrent enroll (second) + reset-label (first): in-flight enroll aborts 503 conflict and cannot resurrect KEK", async () => {
    const { env, admin } = await enrolledEnv();
    expect((await openWindow(env, admin, { expect_kek: true, discard_unacked_recovery: true })).status).toBe(200);
    const s = env.__storage("prd");
    const h = s.holdTransactions(2);
    const p1 = reset(env, admin, { expect_kek_version: 1 });
    await h.at(1);
    const p2 = enroll(env, await genKey(), { r_sha256: "b".repeat(64) });
    const [r1, r2] = await Promise.all([p1, p2]);
    expect([r1.status, r2.status, r2.json.reason]).toEqual([200, 503, "conflict"]);
    expect(await s.get("kek")).toBeUndefined();
    expect((await s.get("meta")).has_kek).toBe(false);
  });

  test("concurrent ack-recovery + reset-label in BOTH commit orders preserves both nonces, deletes KEK, and acks recovery", async () => {
    for (const order of ["ack-first", "reset-first"]) {
      const { env, admin } = await enrolledEnv();
      const s = env.__storage("prd");
      const h = s.holdTransactions(2);
      const an = `ack-nonce-${order}-001`;
      const rn = `rst-nonce-${order}-001`;
      const p1 = order === "ack-first"
        ? adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: an }, admin.full, { label: "prd" })
        : reset(env, admin, { expect_kek_version: 1, nonce: rn });
      await h.at(1);
      const p2 = order === "ack-first"
        ? reset(env, admin, { expect_kek_version: 1, nonce: rn })
        : adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: an }, admin.full, { label: "prd" });
      const [r1, r2] = await Promise.all([p1, p2]);
      expect([r1.status, r2.status], order).toEqual([200, 200]);
      const nonces = await s.get("nonces");
      expect(Object.hasOwn(nonces, an), order).toBe(true);
      expect(Object.hasOwn(nonces, rn), order).toBe(true);
      expect(await s.get("kek"), order).toBeUndefined();
      expect((await s.get("recovery")).acked_at, order).toBeGreaterThan(0);
      expect((await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: an }, admin.full, { label: "prd" })).json.reason, order).toBe("nonce_replay");
      expect((await reset(env, admin, { expect_kek_version: null, nonce: rn })).json.reason, order).toBe("nonce_replay");
    }
  });

  test("concurrent same-nonce window and concurrent same-nonce ack-recovery return 409 nonce_replay (not 500)", async () => {
    // window same-nonce race
    {
      const env = makeEnv();
      const admin = await installAdminKeys();
      const s = env.__storage("prd");
      const h = s.holdTransactions(2);
      const wn = "same-win-nonce-0001";
      const p1 = openWindow(env, admin, { nonce: wn });
      await h.at(1);
      const p2 = openWindow(env, admin, { nonce: wn });
      const [r1, r2] = await Promise.all([p1, p2]);
      expect([r1.status, r2.status, r2.json.reason]).toEqual([200, 409, "nonce_replay"]);
      expect(cap.events().some((e) => e.tags.event === "refusal" && e.tags.reason === "nonce_replay" && e.extra.op === "window")).toBe(true);
    }
    // ack-recovery same-nonce race
    {
      const { env, admin } = await enrolledEnv();
      const s = env.__storage("prd");
      const h = s.holdTransactions(2);
      const an = "same-ack-nonce-0001";
      const p1 = adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: an }, admin.full, { label: "prd" });
      await h.at(1);
      const p2 = adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: an }, admin.full, { label: "prd" });
      const [r1, r2] = await Promise.all([p1, p2]);
      expect([r1.status, r2.status, r2.json.reason]).toEqual([200, 409, "nonce_replay"]);
      expect(cap.events().some((e) => e.tags.event === "refusal" && e.tags.reason === "nonce_replay" && e.extra.op === "ack-recovery")).toBe(true);
    }
  });

  test("handleAckRecovery TOCTOU: concurrent enroll (first) + ack-recovery refuses 409 hash_mismatch, preserves new age_r, leaves ack nonce unconsumed", async () => {
    const { env, admin } = await enrolledEnv();
    expect((await openWindow(env, admin, { expect_kek: true, discard_unacked_recovery: true })).status).toBe(200);
    const s = env.__storage("prd");
    const h = s.holdTransactions(2);
    const p1 = enroll(env, await genKey(), { age_r: "age-ciphertext-NEW", r_sha256: "b".repeat(64) });
    await h.at(1);
    const an = "ack-race-enroll-nonce-01";
    const p2 = adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: an }, admin.full, { label: "prd" });
    const [r1, r2] = await Promise.all([p1, p2]);
    expect([r1.status, r2.status, r2.json.reason]).toEqual([200, 409, "hash_mismatch"]);
    const rec = await s.get("recovery");
    expect(rec.age_ciphertext).toBe("age-ciphertext-NEW");
    expect(rec.r_sha256).toBe("b".repeat(64));
    expect(rec.acked_at).toBeNull();
    expect(Object.hasOwn((await s.get("nonces")) ?? {}, an)).toBe(false);
  });

  test("handleAckRecovery TOCTOU: two concurrent distinct-nonce ack-recovery calls -> 200 + 409 already_acked with loser nonce unconsumed", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    const h = s.holdTransactions(2);
    const p1 = adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: "ack-distinct-nonce-01" }, admin.full, { label: "prd" });
    await h.at(1);
    const p2 = adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64), nonce: "ack-distinct-nonce-02" }, admin.full, { label: "prd" });
    const [r1, r2] = await Promise.all([p1, p2]);
    expect([r1.status, r2.status, r2.json.reason]).toEqual([200, 409, "already_acked"]);
    const nonces = await s.get("nonces");
    expect(Object.hasOwn(nonces, "ack-distinct-nonce-01")).toBe(true);
    expect(Object.hasOwn(nonces, "ack-distinct-nonce-02")).toBe(false);
  });

  test("prepareNonce prunes expired nonces while keeping unexpired ones on commit", async () => {
    const { env, admin } = await enrolledEnv();
    const s = env.__storage("prd");
    await s.put("nonces", { "expired-nonce-0001": now() - 10, "live-nonce-0000001": now() + 300 });
    expect((await reset(env, admin, { expect_kek_version: 1, nonce: "fresh-prune-nonce-01" })).status).toBe(200);
    const nonces = await s.get("nonces");
    expect(Object.hasOwn(nonces, "expired-nonce-0001")).toBe(false);
    expect(Object.hasOwn(nonces, "live-nonce-0000001")).toBe(true);
    expect(Object.hasOwn(nonces, "fresh-prune-nonce-01")).toBe(true);
  });
});
