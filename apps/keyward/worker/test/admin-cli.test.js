// keyward-admin builds the exact envelopes the DO verifies: round-trip them
// through the in-memory Worker rather than re-deriving the canonical bytes.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { AdminError, adminKeysCommitted, adminRequest, assertHttps, loadPrivateKey, newKeyPair, parseArgs, readSecretFile } from "../../bin/keyward-admin.ts";
import { ADMIN_KEYS } from "../src/config.js";
import { call, makeEnv } from "./helpers.js";

let dir;
let saved;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "kw-cli-"));
  saved = { ...ADMIN_KEYS };
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
  Object.assign(ADMIN_KEYS, saved);
});

async function cliKeys() {
  const full = await newKeyPair();
  const lock = await newKeyPair();
  ADMIN_KEYS.full = full.pubB64;
  ADMIN_KEYS.lock = lock.pubB64;
  const fp = join(dir, "full.key");
  const lp = join(dir, "lock.key");
  writeFileSync(fp, full.privB64, { mode: 0o600 });
  writeFileSync(lp, lock.privB64, { mode: 0o600 });
  return { full: await loadPrivateKey(fp), lock: await loadPrivateKey(lp) };
}

const BASE = "https://keyward.soleur.ai";

describe("keyward-admin envelopes", () => {
  test("window, lock, arm and status are accepted by the DO", async () => {
    const env = makeEnv();
    const k = await cliKeys();
    const now = Math.floor(Date.now() / 1000);
    const w = await call(env, await adminRequest("window", { label: "prd", expect_kek: false, pinned_ipv4: "203.0.113.7", window_not_after: now + 600 }, k.full, { base: BASE }));
    expect(w.status).toBe(200);
    expect((await call(env, await adminRequest("lock", { reason: "drill" }, k.lock, { base: BASE }))).status).toBe(200);
    expect((await call(env, await adminRequest("arm", {}, k.full, { base: BASE }))).status).toBe(200);
    const st = await call(env, await adminRequest("status", {}, k.full, { base: BASE }));
    expect(st.status).toBe(200);
    expect(st.json.labels.map((l) => l.label)).toEqual(["prd"]);
    expect(st.json.global_lock).toBeNull();
  });

  test("the lock-only key cannot arm or open a window", async () => {
    const env = makeEnv();
    const k = await cliKeys();
    const now = Math.floor(Date.now() / 1000);
    expect((await call(env, await adminRequest("arm", {}, k.lock, { base: BASE }))).status).toBe(403);
    const w = await call(env, await adminRequest("window", { label: "prd", expect_kek: false, pinned_ipv4: "203.0.113.7", window_not_after: now + 600 }, k.lock, { base: BASE }));
    expect(w.status).toBe(403);
  });

  test("a window envelope signed for one label is refused for another", async () => {
    const env = makeEnv();
    const k = await cliKeys();
    const req = await adminRequest("window", { label: "prd", expect_kek: false, pinned_ipv4: "203.0.113.7", window_not_after: Math.floor(Date.now() / 1000) + 600 }, k.full, { base: BASE });
    const body = (await req.text()).replace('"label":"prd"', '"label":"rehearsal"');
    const forged = new Request(req.url, { method: "POST", headers: req.headers, body });
    expect((await call(env, forged)).status).toBe(401);
  });
});

describe("keyward-admin safety", () => {
  test("refuses non-https URLs", () => {
    expect(() => assertHttps("http://keyward.soleur.ai")).toThrow(AdminError);
    expect(() => assertHttps("not a url")).toThrow(AdminError);
    expect(assertHttps("https://keyward.soleur.ai/x")).toBe("https://keyward.soleur.ai");
  });

  test("refuses key files readable by group or others", () => {
    const p = join(dir, "k");
    writeFileSync(p, "secret", { mode: 0o600 });
    expect(readSecretFile(p)).toBe("secret");
    for (const mode of [0o640, 0o604, 0o644]) {
      chmodSync(p, mode);
      expect(() => readSecretFile(p)).toThrow(/readable by group or others/);
    }
    expect(() => readSecretFile(join(dir, "missing"))).toThrow(/missing/);
  });

  test("deploy refuses while ADMIN_KEYS are null or identical", () => {
    expect(adminKeysCommitted({ full: null, lock: null })).toBe(false);
    expect(adminKeysCommitted({ full: "a", lock: "a" })).toBe(false);
    expect(adminKeysCommitted({ full: "a", lock: "b" })).toBe(true);
  });

  test("parseArgs", () => {
    expect(parseArgs(["lock", "--lock-key", "--reason", "drill"])).toEqual({ cmd: "lock", flags: { "lock-key": true, reason: "drill" } });
    expect(() => parseArgs(["lock", "stray"])).toThrow(AdminError);
  });
});
