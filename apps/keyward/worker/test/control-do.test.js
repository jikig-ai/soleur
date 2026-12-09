// _control DO: global lock, registry, nonces, telemetry_failures, /health.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { makeEnv, installAdminKeys, adminPost, enrolledEnv, captureFetch, call, genKey, release, enroll, openWindow, now } from "./helpers.js";
import { ADMIN_KEYS, ORIGIN } from "../src/config.js";

let cap;
let savedKeys;
beforeEach(() => {
  cap = captureFetch();
  savedKeys = { ...ADMIN_KEYS };
});
afterEach(() => {
  cap.restore();
  Object.assign(ADMIN_KEYS, savedKeys);
});

const health = (env) => call(env, new Request(`${ORIGIN}/health`));

describe("signed bytes bind ORIGIN, and keyward answers only at ORIGIN (#13799, T1b)", () => {
  const controlState = async (env) => [await env.__storage("_control").get("global_lock"), await env.__storage("_control").get("nonces")];

  test("control: a lock signed over ORIGIN and addressed to ORIGIN verifies", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await adminPost(env, "lock", { reason: "the one origin" }, admin.lock)).status).toBe(200);
    expect((await env.__storage("_control").get("global_lock")).by_key).toBe("lock");
  });
  test("a request addressed to any other origin is 404 before any DO is touched, even signed over ORIGIN", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    for (const host of ["https://keyward.example.invalid", "https://keyward.soleur.ai", "http://keyward.soleur-keyward.workers.dev", `${ORIGIN}:8443`]) {
      const r = await adminPost(env, "lock", { reason: "wrong origin" }, admin.lock, { host });
      expect([host, r.status, r.json]).toEqual([host, 404, { error: "not_found" }]);
      expect((await call(env, new Request(`${host}/health`))).status).toBe(404);
    }
    expect(env.__calls.jurisdiction.length).toBe(0);
    expect(await controlState(env)).toEqual([undefined, undefined]);
  });
  test("a signature over another origin is refused, even when addressed to ORIGIN; no nonce is consumed", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const r = await adminPost(env, "lock", { reason: "replayed from elsewhere" }, admin.lock, { signOrigin: "https://keyward.soleur.ai" });
    expect([r.status, r.json.reason]).toEqual([401, "signature"]);
    expect(await controlState(env)).toEqual([undefined, undefined]);
  });
  test("a lock signed in the v1 form (no ORIGIN, no suite) is refused; no nonce is consumed", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    for (const key of [admin.lock, admin.full]) {
      const r = await adminPost(env, "lock", { reason: "an old client" }, key, { signV1: true });
      expect([r.status, r.json.reason]).toEqual([401, "signature"]);
    }
    expect(await controlState(env)).toEqual([undefined, undefined]);
  });
});

describe("lock / arm", () => {
  test("lock-only key locks; lock-only key cannot arm; full key arms", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const l = await adminPost(env, "lock", { reason: "unexpected release" }, admin.lock);
    expect(l.status).toBe(200);
    const lock = await env.__storage("_control").get("global_lock");
    expect(lock.by_key).toBe("lock");
    expect(lock.reason).toBe("unexpected release");
    const bad = await adminPost(env, "arm", {}, admin.lock);
    expect([bad.status, bad.json.reason]).toEqual([403, "key_role"]);
    expect(await env.__storage("_control").get("global_lock")).toBeTruthy();
    expect((await adminPost(env, "arm", {}, admin.full)).status).toBe(200);
    expect(await env.__storage("_control").get("global_lock")).toBeFalsy();
  });

  test("admin actions page the operator; refusals are errors", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    await adminPost(env, "lock", {}, admin.full);
    await adminPost(env, "arm", {}, admin.lock);
    const ev = cap.events();
    expect(ev.some((e) => e.tags.event === "admin" && e.extra.op === "lock" && e.level === "warning")).toBe(true);
    expect(ev.some((e) => e.tags.event === "refusal" && e.tags.reason === "key_role" && e.level === "error")).toBe(true);
  });

  test("an unsigned or rogue-signed lock does nothing", async () => {
    const env = makeEnv();
    await installAdminKeys();
    const rogue = await genKey();
    const r = await adminPost(env, "lock", {}, rogue);
    expect([r.status, r.json.reason]).toEqual([401, "signature"]);
    expect(await env.__storage("_control").get("global_lock")).toBeFalsy();
  });

  test("nonce replay of a lock is refused", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await adminPost(env, "lock", { nonce: "replay-nonce-00001" }, admin.lock)).status).toBe(200);
    await adminPost(env, "arm", {}, admin.full);
    const r = await adminPost(env, "lock", { nonce: "replay-nonce-00001" }, admin.lock);
    expect([r.status, r.json.reason]).toEqual([409, "nonce_replay"]);
  });

  test("with no admin keys compiled in, every admin call fails closed", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    ADMIN_KEYS.full = null;
    ADMIN_KEYS.lock = null;
    const r = await adminPost(env, "lock", {}, admin.full);
    expect(r.status).toBe(401);
  });
});

describe("status", () => {
  test("empty keyward returns no labels and no lock", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const r = await adminPost(env, "status", {}, admin.full);
    expect(r.status).toBe(200);
    expect(r.json.labels).toEqual([]);
    expect(r.json.global_lock).toBeNull();
    expect(r.json.telemetry_failures.count).toBe(0);
  });

  test("lists the registered labels", async () => {
    const { env, admin } = await enrolledEnv();
    const r = await adminPost(env, "status", {}, admin.full);
    expect(r.json.labels.map((l) => l.label)).toEqual(["prd"]);
  });
});

describe("/health", () => {
  test("ok by default; reveals a single field", async () => {
    const env = makeEnv();
    const r = await call(env, new Request(`${ORIGIN}/health`));
    expect(r.status).toBe(200);
    expect(r.json).toEqual({ status: "ok" });
  });

  test("the healthy body is byte-exact and carries the Better Stack monitor's required_keyword", async () => {
    const tf = readFileSync(join(import.meta.dir, "../../../web-platform/infra/uptime-alerts.tf"), "utf8");
    const block = tf.slice(tf.indexOf('resource "betteruptime_monitor" "keyward_health"'));
    const m = /required_keyword\s*=\s*"((?:[^"\\]|\\.)*)"/.exec(block.slice(0, block.indexOf("\n}")));
    expect(m).not.toBeNull();
    const keyword = m[1].replace(/\\(.)/g, "$1");
    expect(keyword.length).toBeGreaterThan(0);
    const r = await health(makeEnv());
    expect(r.text).toBe('{"status":"ok"}');
    expect(r.text).toContain(keyword);
    const bad = await health(makeEnv({ controlDown: true }));
    expect(bad.text).not.toContain(keyword);
  });

  test("degraded when _control is unreachable", async () => {
    const env = makeEnv({ controlDown: true });
    const r = await call(env, new Request(`${ORIGIN}/health`));
    expect(r.json).toEqual({ status: "degraded" });
  });

  test("degraded after a telemetry send failure in the last hour", async () => {
    cap.restore();
    cap = captureFetch({ fail: true });
    const env = makeEnv();
    const admin = await installAdminKeys();
    await adminPost(env, "lock", {}, admin.full);
    const tf = await env.__storage("_control").get("telemetry_failures");
    expect(tf.count).toBeGreaterThanOrEqual(1);
    const r = await call(env, new Request(`${ORIGIN}/health`));
    expect(r.json).toEqual({ status: "degraded" });
  });
});

describe("recovery escrow alarm", () => {
  const age = async (env, label, seconds) => {
    const s = env.__storage(label);
    await s.put("recovery", { ...(await s.get("recovery")), enrolled_at: now() - seconds });
  };

  test("status reads the pending escrow live from the label; ack clears it", async () => {
    const { env, admin } = await enrolledEnv();
    const since = (await env.__storage("prd").get("recovery")).enrolled_at;
    const st = await adminPost(env, "status", {}, admin.full);
    expect(st.json.recovery_pending).toEqual({ prd: since });
    expect(st.json.recovery_unreachable).toEqual([]);
    expect((await health(env)).json).toEqual({ status: "ok" });
    expect((await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64) }, admin.full, { label: "prd" })).status).toBe(200);
    expect((await adminPost(env, "status", {}, admin.full)).json.recovery_pending).toEqual({});
    // _control keeps no escrow cache that could go stale.
    expect(await env.__storage("_control").get("recovery_pending")).toBeUndefined();
  });

  test("/health degrades when a recovery stays unacknowledged for more than 24 h", async () => {
    const { env } = await enrolledEnv();
    await age(env, "prd", 86_401);
    expect((await health(env)).json).toEqual({ status: "degraded" });
    await age(env, "prd", 86_000);
    const { resetHealthCache } = await import("../src/control-do.js");
    resetHealthCache(env);
    expect((await health(env)).json).toEqual({ status: "ok" });
  });

  test("/health reuses a complete escrow read for 30 s, and never reuses one with an unreachable label", async () => {
    const { env } = await enrolledEnv();
    const { resetHealthCache, HEALTH_CACHE_MS } = await import("../src/control-do.js");
    expect(HEALTH_CACHE_MS).toBe(30_000);
    expect((await health(env)).json).toEqual({ status: "ok" });
    // Inside the window the labels are not asked again.
    env.__down.add("rehearsal");
    expect((await health(env)).json).toEqual({ status: "ok" });
    // A fresh read sees the down label and is not cached: recovery shows at once.
    resetHealthCache(env);
    expect((await health(env)).json).toEqual({ status: "degraded" });
    env.__down.delete("rehearsal");
    expect((await health(env)).json).toEqual({ status: "ok" });
    // An aged recovery is read by the next uncached call.
    await age(env, "prd", 86_401);
    resetHealthCache(env);
    expect((await health(env)).json).toEqual({ status: "degraded" });
  });

  test("a register that failed at window and enroll cannot hide the alarm", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    env.__beforeControl = async (p) => {
      if (p === "/control/register") throw new Error("register down (injected)");
    };
    expect((await openWindow(env, admin)).status).toBe(200);
    const host = await genKey();
    expect((await enroll(env, host)).status).toBe(200);
    // The exact retry does not register either.
    expect((await enroll(env, host)).status).toBe(200);
    expect(await env.__storage("_control").get("labels")).toBeUndefined();
    await age(env, "prd", 25 * 3600);
    // Sentry is healthy in this test, so telemetry_failures is not the cause.
    expect(await env.__storage("_control").get("telemetry_failures")).toBeUndefined();
    expect((await health(env)).json).toEqual({ status: "degraded" });
  });

  test("/health is degraded, and status names the label, when a label DO does not answer", async () => {
    const { env, admin } = await enrolledEnv();
    env.__down.add("rehearsal");
    expect((await health(env)).json).toEqual({ status: "degraded" });
    expect((await adminPost(env, "status", {}, admin.full)).json.recovery_unreachable).toEqual(["rehearsal"]);
  });

  test("an in-account register call cannot clear the alarm", async () => {
    const { env } = await enrolledEnv();
    await age(env, "prd", 25 * 3600);
    const { internalRequest, doStub } = await import("../src/control-do.js");
    const r = await doStub(env, "_control").fetch(internalRequest("control", "register", { label: "prd" }));
    expect(r.status).toBe(200);
    expect((await health(env)).json).toEqual({ status: "degraded" });
  });

  test("a failed register pages register_failed; the enroll still succeeds", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    env.__beforeControl = async (p) => {
      if (p === "/control/register") throw new Error("register down (injected)");
    };
    expect((await openWindow(env, admin)).status).toBe(200);
    expect((await enroll(env, await genKey())).status).toBe(200);
    expect(cap.events().filter((e) => e.tags.event === "refusal" && e.tags.reason === "register_failed").length).toBe(2);
  });
});

describe("silent 5xx are emitted", () => {
  test("an exception inside a DO is 500 and emits refusal/internal", async () => {
    const { env, host } = await enrolledEnv();
    env.__storage("prd").get = async () => {
      throw new Error("storage exploded (injected)");
    };
    const r = await release(env, host, { counter: 1 });
    expect([r.status, r.json]).toEqual([500, { error: "internal" }]);
    const ev = cap.events().find((e) => e.tags.reason === "internal");
    expect(ev.tags).toMatchObject({ event: "refusal", label: "prd" });
  });

  test("an unreachable label DO is 503 and the Worker emits refusal/do_unavailable", async () => {
    const { env, host } = await enrolledEnv();
    env.__down.add("prd");
    const r = await release(env, host, { counter: 1 });
    expect(r.status).toBe(503);
    const ev = cap.events().find((e) => e.tags.reason === "do_unavailable");
    expect(ev.tags).toMatchObject({ event: "refusal", label: "prd" });
  });

  test("an unreachable prd DO behind /v1/window-open is 503 and emits refusal/do_unavailable", async () => {
    const env = makeEnv();
    env.__down.add("prd");
    const r = await call(env, new Request(`${ORIGIN}/v1/window-open?label=prd`));
    expect([r.status, r.json]).toEqual([503, { error: "unavailable" }]);
    const ev = cap.events().filter((e) => e.tags.reason === "do_unavailable");
    expect(ev.length).toBe(1);
    expect(ev[0].tags).toMatchObject({ event: "refusal", label: "prd" });
    expect(ev[0].extra.op).toBe("window-open");
  });

  test("a 5xx flood is throttled, and a Sentry outage reports its failures to _control once per window", async () => {
    cap.restore();
    cap = captureFetch({ fail: true });
    const { env, host } = await enrolledEnv();
    const c = env.__storage("_control");
    const base = (await c.get("telemetry_failures")).count;
    const controlCalls = [];
    env.__beforeControl = async (p) => {
      controlCalls.push(p);
    };
    env.__down.add("prd");
    const rogue = await genKey();
    const sentBefore = cap.sent.length;
    for (let i = 0; i < 20; i++) {
      // Three throttle keys: prd|do_unavailable, rehearsal|no_window, _control|signature.
      expect((await release(env, host, { counter: 1 })).status).toBe(503);
      expect((await call(env, new Request(`${ORIGIN}/v1/window-open?label=prd`))).status).toBe(503);
      expect((await enroll(env, rogue, { label: "rehearsal" })).status).toBe(409);
      expect((await adminPost(env, "lock", {}, rogue)).status).toBe(401);
    }
    // One Sentry attempt per (label, reason) per window, not one per request.
    expect(cap.sent.length - sentBefore).toBe(3);
    // Three failed sends, one report to _control: the rest are held in the isolate.
    expect(controlCalls.filter((p) => p === "/control/telemetry-failure").length).toBeLessThanOrEqual(1);
    expect((await c.get("telemetry_failures")).count).toBe(base + 1);
  });
});

describe("unauthenticated refusal throttle", () => {
  test("a flood of bad signatures emits one event per minute, then one carrying the suppressed count", async () => {
    const { env, admin } = await enrolledEnv();
    const rogue = await genKey();
    const before = cap.sent.length;
    for (let i = 0; i < 5; i++) expect((await adminPost(env, "lock", {}, rogue)).status).toBe(401);
    const sig = cap.events().slice(before).filter((e) => e.tags.reason === "signature");
    expect(sig.length).toBe(1);
    expect(sig[0].extra.count).toBeUndefined();
    // Suppressed events are not telemetry failures.
    expect(await env.__storage("_control").get("telemetry_failures")).toBeUndefined();
    // Authenticated events are never throttled.
    for (let i = 0; i < 3; i++) await adminPost(env, "lock", {}, admin.lock);
    expect(cap.events().filter((e) => e.tags.event === "admin" && e.extra.op === "lock").length).toBe(3);
  });
});

describe("test harness", () => {
  test("with no captureFetch installed, fetch rejects with the no-network guard", async () => {
    cap.restore();
    expect(globalThis.fetch.keywardGuard).toBe(true);
    await expect(fetch("https://example.invalid/")).rejects.toThrow(/keyward tests: network access refused/);
    cap = captureFetch();
  });
});

describe("routing", () => {
  test("unknown paths are 404 and wrong methods 405", async () => {
    const env = makeEnv();
    expect((await call(env, new Request(`${ORIGIN}/v1/nope`, { method: "POST", body: "{}" }))).status).toBe(404);
    expect((await call(env, new Request(`${ORIGIN}/v1/release`))).status).toBe(405);
  });

  test("an oversize body is 413 before any DO is touched", async () => {
    const env = makeEnv();
    const r = await call(env, new Request(`${ORIGIN}/v1/release`, { method: "POST", body: "x".repeat(9000) }));
    expect(r.status).toBe(413);
    expect(env.__calls.jurisdiction.length).toBe(0);
  });

  test("an invalid label is 400 before any DO is touched", async () => {
    const env = makeEnv();
    const r = await call(
      env,
      new Request(`${ORIGIN}/v1/release`, { method: "POST", body: JSON.stringify({ label: "_control", counter: 1, boot_id: "x" }) }),
    );
    expect(r.status).toBe(400);
    expect(env.__calls.jurisdiction.length).toBe(0);
  });

  test("every DO id goes through jurisdiction('eu') (Guard 3 runtime half)", async () => {
    const { env, admin, host } = await enrolledEnv();
    await adminPost(env, "status", {}, admin.full);
    await call(env, new Request(`${ORIGIN}/health`));
    expect(env.__calls.jurisdiction.length).toBeGreaterThan(0);
    expect(env.__calls.jurisdiction.every((j) => j === "eu")).toBe(true);
    expect(env.__calls.bareIdFromName).toEqual([]);
    expect(host).toBeTruthy();
  });
});
