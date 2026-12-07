// _control DO: global lock, registry, nonces, telemetry_failures, /health.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { makeEnv, installAdminKeys, adminPost, enrolledEnv, captureFetch, call, genKey, release, enroll, openWindow, now } from "./helpers.js";
import { ADMIN_KEYS } from "../src/config.js";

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

const health = (env) => call(env, new Request("https://keyward.soleur.ai/health"));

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
    const r = await call(env, new Request("https://keyward.soleur.ai/health"));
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
    const r = await call(env, new Request("https://keyward.soleur.ai/health"));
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
    const r = await call(env, new Request("https://keyward.soleur.ai/health"));
    expect(r.json).toEqual({ status: "degraded" });
  });
});

describe("recovery escrow alarm", () => {
  test("enroll marks the label pending in _control; ack clears it", async () => {
    const { env, admin } = await enrolledEnv();
    const c = env.__storage("_control");
    const since = (await env.__storage("prd").get("recovery")).enrolled_at;
    expect((await c.get("recovery_pending")).prd).toBe(since);
    expect((await health(env)).json).toEqual({ status: "ok" });
    expect((await adminPost(env, "ack-recovery", { label: "prd", r_sha256: "a".repeat(64) }, admin.full, { label: "prd" })).status).toBe(200);
    expect(await c.get("recovery_pending")).toEqual({});
  });

  test("/health degrades when a recovery stays unacknowledged for more than 24 h", async () => {
    const { env } = await enrolledEnv();
    const c = env.__storage("_control");
    await c.put("recovery_pending", { prd: now() - 86_401 });
    expect((await health(env)).json).toEqual({ status: "degraded" });
    await c.put("recovery_pending", { prd: now() - 86_000 });
    expect((await health(env)).json).toEqual({ status: "ok" });
  });

  test("_control reads the escrow state from the label, not from the caller", async () => {
    const { env } = await enrolledEnv();
    const c = env.__storage("_control");
    await c.put("recovery_pending", {});
    const { internalRequest, doStub } = await import("../src/control-do.js");
    const r = await doStub(env, "_control").fetch(internalRequest("control", "register", { label: "prd" }));
    expect(r.status).toBe(200);
    expect(Number.isSafeInteger((await c.get("recovery_pending")).prd)).toBe(true);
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

describe("routing", () => {
  test("unknown paths are 404 and wrong methods 405", async () => {
    const env = makeEnv();
    expect((await call(env, new Request("https://keyward.soleur.ai/v1/nope", { method: "POST", body: "{}" }))).status).toBe(404);
    expect((await call(env, new Request("https://keyward.soleur.ai/v1/release"))).status).toBe(405);
  });

  test("an oversize body is 413 before any DO is touched", async () => {
    const env = makeEnv();
    const r = await call(env, new Request("https://keyward.soleur.ai/v1/release", { method: "POST", body: "x".repeat(5000) }));
    expect(r.status).toBe(413);
    expect(env.__calls.jurisdiction.length).toBe(0);
  });

  test("an invalid label is 400 before any DO is touched", async () => {
    const env = makeEnv();
    const r = await call(
      env,
      new Request("https://keyward.soleur.ai/v1/release", { method: "POST", body: JSON.stringify({ label: "_control", counter: 1, boot_id: "x" }) }),
    );
    expect(r.status).toBe(400);
    expect(env.__calls.jurisdiction.length).toBe(0);
  });

  test("every DO id goes through jurisdiction('eu') (Guard 3 runtime half)", async () => {
    const { env, admin, host } = await enrolledEnv();
    await adminPost(env, "status", {}, admin.full);
    await call(env, new Request("https://keyward.soleur.ai/health"));
    expect(env.__calls.jurisdiction.length).toBeGreaterThan(0);
    expect(env.__calls.jurisdiction.every((j) => j === "eu")).toBe(true);
    expect(env.__calls.bareIdFromName).toEqual([]);
    expect(host).toBeTruthy();
  });
});
