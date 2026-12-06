// _control DO: global lock, registry, nonces, telemetry_failures, /health.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { makeEnv, installAdminKeys, adminPost, enrolledEnv, captureFetch, call, genKey } from "./helpers.js";

let cap;
beforeEach(() => {
  cap = captureFetch();
});
afterEach(() => cap.restore());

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
    const { ADMIN_KEYS } = await import("../src/config.js");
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
