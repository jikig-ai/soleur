// Test harness for keyward: an in-memory Durable Object runtime, key helpers
// and a Sentry capture. Nothing here ships; src/ never imports it.
import { installNetworkGuard } from "./no-network.js";
import worker, { KeywardDO } from "../src/index.js";
import { ADMIN_KEYS, ORIGIN } from "../src/config.js";
import { canonical, sha256Hex, b64 } from "../src/crypto.js";
import { resetThrottle } from "../src/telemetry.js";

// The bunfig preload covers runs from this directory; this covers runs from
// the repo root, whose bunfig does not load it.
installNetworkGuard();

const enc = new TextEncoder();

export class MemStorage {
  constructor() {
    this.map = new Map();
    this.failTx = false;
    this.writes = 0;
    this.txQueue = Promise.resolve();
  }
  async get(k) {
    return structuredClone(this.map.get(k));
  }
  async put(k, v) {
    this.writes++;
    this.map.set(k, structuredClone(v));
  }
  async delete(k) {
    this.writes++;
    return this.map.delete(k);
  }
  // Hold every transaction until `n` have been requested, so concurrent
  // requests all take their decision before any of them commits. Returns
  // `{ at(k) }` resolving once `k` transactions have entered the queue, so
  // asymmetric races can deterministically control FIFO commit order.
  holdTransactions(n) {
    let open;
    const gate = new Promise((r) => (open = r));
    const waiters = new Map();
    const notify = (count) => {
      for (const [k, list] of waiters) {
        if (count >= k) {
          waiters.delete(k);
          for (const r of list) r();
        }
      }
    };
    const g = { n, requested: 0, gate, open, notify };
    this.txGate = g;
    return {
      at: (k) =>
        g.requested >= k
          ? Promise.resolve()
          : new Promise((r) => {
              const list = waiters.get(k) ?? [];
              list.push(r);
              waiters.set(k, list);
            }),
    };
  }
  // Transactions are serialized, as a Durable Object's are.
  transaction(fn) {
    const g = this.txGate;
    if (g) {
      const c = ++g.requested;
      g.notify(c);
      if (c >= g.n) {
        this.txGate = null;
        g.open();
      }
    }
    const prev = this.txQueue;
    const run = Promise.all([g ? g.gate : null, prev]).then(() => this.runTransaction(fn));
    this.txQueue = run.catch(() => {});
    return run;
  }
  async runTransaction(fn) {
    const buf = new Map();
    const dels = new Set();
    const txn = {
      get: async (k) =>
        buf.has(k) ? structuredClone(buf.get(k)) : dels.has(k) ? undefined : structuredClone(this.map.get(k)),
      put: async (k, v) => {
        dels.delete(k);
        buf.set(k, structuredClone(v));
      },
      delete: async (k) => {
        buf.delete(k);
        dels.add(k);
        return true;
      },
    };
    const out = await fn(txn);
    if (this.failTx) throw new Error("injected transaction failure");
    for (const k of dels) this.map.delete(k);
    for (const [k, v] of buf) this.map.set(k, v);
    this.writes++;
    return out;
  }
  snapshot() {
    return JSON.stringify(
      [...this.map.entries()].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => [k, v instanceof Uint8Array ? [...v] : v]),
    );
  }
}

export function makeEnv({ controlDown = false } = {}) {
  const instances = new Map();
  const storages = new Map();
  const calls = { jurisdiction: [], bareIdFromName: [] };
  const storageFor = (name) => {
    if (!storages.has(name)) storages.set(name, new MemStorage());
    return storages.get(name);
  };
  const env = {};
  const makeId = (name, jurisdiction) => ({
    name,
    jurisdiction,
    equals(other) {
      return Boolean(other) && other.name === name && other.jurisdiction === jurisdiction;
    },
  });
  const get = (id) => ({
    id,
    fetch: async (req) => {
      if (env.__controlDown && id.name === "_control") throw new Error("control unreachable (injected)");
      if (env.__down.has(id.name)) throw new Error(`${id.name} unreachable (injected)`);
      // Lets a test hold a _control call to force an interleaving.
      if (id.name === "_control" && env.__beforeControl) await env.__beforeControl(new URL(req.url).pathname);
      if (!instances.has(id.name))
        instances.set(id.name, new KeywardDO({ id, storage: storageFor(id.name), waitUntil: (p) => env.__pending.push(p) }, env));
      return instances.get(id.name).fetch(req);
    },
  });
  env.KEYWARD = {
    jurisdiction(j) {
      calls.jurisdiction.push(j);
      return {
        idFromName: (name) => makeId(name, j),
        get,
      };
    },
    idFromName(name) {
      calls.bareIdFromName.push(name);
      return makeId(name, null);
    },
    get,
  };
  env.__controlDown = controlDown;
  env.__down = new Set();
  env.__pending = [];
  env.__storage = storageFor;
  env.__calls = calls;
  return env;
}

export async function genKey() {
  const k = await crypto.subtle.generateKey({ name: "Ed25519" }, true, ["sign", "verify"]);
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", k.publicKey));
  return { privateKey: k.privateKey, pub: b64(spki) };
}

export async function signMsg(privateKey, msg) {
  return b64(new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, privateKey, enc.encode(msg))));
}

export async function installAdminKeys() {
  const full = await genKey();
  const lock = await genKey();
  ADMIN_KEYS.full = full.pub;
  ADMIN_KEYS.lock = lock.pub;
  return { full, lock };
}

export const now = () => Math.floor(Date.now() / 1000);

// Build a signed POST exactly as a client would.
// `host` is where the request is addressed; `signOrigin` replaces the ORIGIN line of the
// signed bytes (a client signing for another deployment). Both default to ORIGIN.
// `signV1` signs the pre-#13799 v1 form instead: "keyward/v1" then the request fields,
// with no ORIGIN and no suite line (a client that was never upgraded).
export async function signedPost({ path, label, counterOrNonce, body, key, ip = "203.0.113.7", sig, host = ORIGIN, signOrigin, signV1 = false }) {
  const raw = typeof body === "string" ? body : JSON.stringify(body);
  const fields = { method: "POST", path, label, counterOrNonce: String(counterOrNonce), bodySha256: await sha256Hex(raw) };
  let msg = canonical(fields);
  if (signV1) {
    if (signOrigin !== undefined) throw new Error("signedPost: signV1 has no ORIGIN line to replace");
    msg = ["keyward/v1", fields.method, fields.path, fields.label ?? "", fields.counterOrNonce, fields.bodySha256].join("\n");
  } else if (signOrigin !== undefined) {
    const lines = msg.split("\n");
    if (lines[1] !== ORIGIN) throw new Error("signedPost: canonical line 2 is not ORIGIN");
    lines[1] = signOrigin;
    msg = lines.join("\n");
  }
  const headers = { "content-type": "application/json", "cf-connecting-ip": ip };
  if (sig !== undefined) headers.sig = sig;
  else if (key) headers.sig = await signMsg(key.privateKey, msg);
  return new Request(`${host}${path}`, { method: "POST", headers, body: raw });
}

export function makeCtx() {
  const pending = [];
  return { waitUntil: (p) => pending.push(p), pending, settle: () => Promise.all(pending.splice(0)) };
}

export async function call(env, req) {
  const ctx = makeCtx();
  const res = await worker.fetch(req, env, ctx);
  await ctx.settle();
  // Drain DO-level waitUntil work (telemetry), including work it schedules.
  while (env.__pending.length) await Promise.all(env.__pending.splice(0));
  let json = null;
  const text = await res.text();
  try {
    json = JSON.parse(text);
  } catch {}
  return { status: res.status, json, text };
}

// Capture every outbound fetch (Sentry envelopes) made by the worker.
// Also resets the per-isolate refusal throttle, so each test sees its first event.
export function captureFetch({ fail = false } = {}) {
  resetThrottle();
  const sent = [];
  const orig = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    sent.push({ url: String(url), body: init?.body ? String(init.body) : "", headers: init?.headers });
    if (fail) throw new Error("sentry down (injected)");
    return new Response("{}", { status: 200 });
  };
  return {
    sent,
    events: () =>
      sent.map((s) => {
        const lines = s.body.split("\n").filter(Boolean);
        return JSON.parse(lines[lines.length - 1]);
      }),
    restore: () => {
      globalThis.fetch = orig;
    },
  };
}

// Full flow helpers.
export async function adminPost(env, op, body, key, { label = "", ip, host, signOrigin, signV1 } = {}) {
  const nonce = body.nonce ?? `n-${crypto.randomUUID()}`;
  const full = { nonce, not_after: now() + 300, ...body };
  return call(env, await signedPost({ path: `/v1/admin/${op}`, label, counterOrNonce: nonce, body: full, key, ip, host, signOrigin, signV1 }));
}

export async function openWindow(env, admin, { label = "prd", expect_kek = false, pinned_ipv4 = "203.0.113.7", ttl = 900, ...extra } = {}) {
  return adminPost(env, "window", { label, expect_kek, pinned_ipv4, window_not_after: now() + ttl, ...extra }, admin.full, { label });
}

// Hold the next _control call to `path` until the returned release() runs.
export function holdControl(env, path) {
  let release;
  const gate = new Promise((r) => (release = r));
  let reached;
  const arrived = new Promise((r) => (reached = r));
  let armed = true;
  env.__beforeControl = async (p) => {
    if (!armed || p !== path) return;
    armed = false;
    reached();
    await gate;
  };
  return { arrived, release: () => release() };
}

export async function enroll(
  env,
  host,
  { label = "prd", ip = "203.0.113.7", age_r = "age-ciphertext-AAAA", r_sha256 = "a".repeat(64), signOrigin, signV1 } = {},
) {
  const body = { label, host_pub: host.pub, counter: 0, age_r, r_sha256, boot_id: "boot-0" };
  return call(env, await signedPost({ path: "/v1/enroll", label, counterOrNonce: 0, body, key: host, ip, signOrigin, signV1 }));
}

export async function release(env, host, { label = "prd", counter, ip = "203.0.113.7", boot_id = "boot-1", sig, signOrigin, signV1 } = {}) {
  const body = { label, counter, boot_id };
  return call(env, await signedPost({ path: "/v1/release", label, counterOrNonce: counter, body, key: host, ip, sig, signOrigin, signV1 }));
}

export async function enrolledEnv({ label = "prd", pinned_ipv4 = "203.0.113.7" } = {}) {
  const env = makeEnv();
  const admin = await installAdminKeys();
  const host = await genKey();
  const w = await openWindow(env, admin, { label, pinned_ipv4 });
  if (w.status !== 200) throw new Error(`fixture: window ${w.status} ${w.text}`);
  const e = await enroll(env, host, { label, ip: pinned_ipv4 ?? "198.51.100.1" });
  if (e.status !== 200) throw new Error(`fixture: enroll ${e.status} ${e.text}`);
  return { env, admin, host };
}
