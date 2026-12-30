// keyward-admin builds the exact envelopes the DO verifies: round-trip them
// through the in-memory Worker rather than re-deriving the canonical bytes.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, linkSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, statSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { homedir, tmpdir, userInfo } from "node:os";
import { spawnSync } from "node:child_process";
import { join } from "node:path";
import { EventEmitter } from "node:events";
import {
  AGE_RECIPIENT_RE,
  APPLY_NOHUP,
  AdminError,
  AdminRefusal,
  CF_TOKEN_RE,
  FIRST_MIGRATIONS,
  HELP,
  KEYGEN_TEMP_MIN_AGE_MS,
  PQ_REFUSED_ENV,
  PROMOTE_CMD,
  PROMOTE_RETRIES,
  PROMOTE_RETRY_MS,
  PostApplyError,
  STATE_BUCKET,
  STATE_KEY,
  SpawnFailed,
  WATCH_TRIGGER_EVENT,
  WORKSPACE_STATE_RE,
  Unmeasured,
  UsageError,
  ackRecoveryCore,
  adminKeysCommitted,
  adminRequest,
  appliedMessage,
  applyWithRepin,
  assertHttps,
  assertKeywardHome,
  classifyKey,
  assertOriginPinned,
  baseUrl,
  capCodePoints,
  deployCore,
  derivePublicKey,
  exitCodeFor,
  formatFatal,
  gitEnv,
  loadPrivateKey,
  main,
  newKeyPair,
  parseArgs,
  pastedRMatches,
  planRefusal,
  pqCurlArgs,
  pqPostApply,
  pqPreflight,
  preflightCore,
  promoteCore,
  r2StateStore,
  readPin,
  readResponse,
  readSecretFile,
  realDeps,
  realPromoteDeps,
  recheckState,
  recoveryRToBase64,
  refuseInterceptionEnv,
  remoteJson,
  resetLabelBody,
  resetLabelCore,
  resolveDeployAccount,
  rotateCore,
  rotationMode,
  sanitizeRemote,
  run as runCommand,
  smokeCore,
  stateGuard,
  sweepKeygenTemps,
  tfvarsFiles,
  toolEnv,
  ttyLine,
  verifiesCommitted,
  windowBody,
  windowCore,
  withRotationHint,
  withSignalCleanup,
  writeKeyFile,
  writePin,
} from "../../bin/keyward-admin.ts";
import { ADMIN_KEYS, CF_ACCOUNT_ID, ORIGIN } from "../src/config.js";
import { b64, sha256Hex, verifySignature } from "../src/crypto.js";
import { call, captureFetch, enroll, genKey, makeEnv } from "./helpers.js";

// Taken once at module load (a beforeEach snapshot would adopt a leak as its baseline):
// the last test of this file checks no suite left ADMIN_KEYS changed.
const ADMIN_KEYS_AT_LOAD = Object.freeze({ ...ADMIN_KEYS });
// The preload's network guard replaces globalThis.fetch; routeOrigin reaches its
// loopback fake Worker through Bun.fetch, and only there: anything else throws.
const LOCAL_FETCH = (req, init) => {
  const u = typeof req === "string" ? req : req.url;
  if (!/^http:\/\/(localhost|127\.0\.0\.1):\d+\//.test(u)) throw new Error(`LOCAL_FETCH: refusing ${u}`);
  return Bun.fetch(req, init);
};
// Every interception variable unset, in both cases (refuseInterceptionEnv checks both),
// so a test of a production path that reads process.env is hermetic.
const CLEAN_ENV = Object.fromEntries(PQ_REFUSED_ENV.flatMap((n) => [[n, undefined], [n.toLowerCase(), undefined]]));
// The first sentence of a help paragraph: a dot ends it only before whitespace or the
// end, so the dot inside a file name (admin-lock.key) does not.
const firstSentence = (t) => t.split(/\.(?=\s|$)/)[0];

// A local Bun.serve stand-in for keyward, listening on 127.0.0.1 only (never on every
// interface): each request is forwarded to the in-memory Worker (env) at its ORIGIN
// path; edit(path, r, n) may return another Response (r is the Worker's own answer, n
// counts requests); serve(path) may answer a path itself, before the Worker sees it.
function fakeWorker(env, { edit, serve } = {}) {
  const seen = [];
  const srv = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    async fetch(req) {
      const u = new URL(req.url);
      const body = await req.text();
      seen.push(u.pathname);
      const own = serve?.(u.pathname);
      if (own) return own;
      const sig = req.headers.get("sig");
      const r = await call(env, new Request(`${ORIGIN}${u.pathname}`, { method: req.method, headers: { "content-type": "application/json", ...(sig ? { sig } : {}) }, body }));
      const over = edit?.(u.pathname, r, seen.length);
      return over ?? new Response(r.text, { status: r.status, headers: { "content-type": "application/json" } });
    },
  });
  return { srv, seen, url: `http://127.0.0.1:${srv.port}` };
}
// While fn runs, this process's requests to ORIGIN go to the fake Worker at url; any
// other URL (the Worker's own Sentry telemetry) goes to the previous fetch (the capture).
async function routeOrigin(url, fn) {
  const prev = globalThis.fetch;
  globalThis.fetch = (input, init) => {
    const u = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    if (!u.startsWith(`${ORIGIN}/`)) return prev(input, init);
    const to = `${url}${u.slice(ORIGIN.length)}`;
    return typeof input === "string" || input instanceof URL ? LOCAL_FETCH(to, init) : LOCAL_FETCH(new Request(to, input), init);
  };
  try {
    return await fn();
  } finally {
    globalThis.fetch = prev;
  }
}
// console.log and process.stderr.write captured while fn runs; the error (if any) is returned.
async function captureIo(fn) {
  const stdout = [];
  const stderr = [];
  const log = console.log;
  const write = process.stderr.write;
  console.log = (...a) => stdout.push(a.join(" "));
  process.stderr.write = (x) => (stderr.push(String(x)), true);
  let e;
  let v;
  try {
    v = await fn();
  } catch (x) {
    e = x;
  } finally {
    console.log = log;
    process.stderr.write = write;
  }
  return { v, e, stdout, stderr: stderr.join("") };
}

let dir;
let saved;
let cap;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "kw-cli-"));
  saved = { ...ADMIN_KEYS };
  // Every telemetry emit lands here: no test may reach the real Sentry.
  cap = captureFetch();
});
afterEach(() => {
  cap.restore();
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

const BASE = ORIGIN;
const IP = "203.0.113.7";
// A 401 signature refusal as the CLI prints it, and withRotationHint's hint (CTO RV11).
const JSON401 = '{"error":"refused","status":401,"reason":"signature"}';
// X9: lock --lock-key is agent-safe, but the step it names is operator-only.
const HINT = `a rotation is pending; operator: run ${PROMOTE_CMD}`;
// X1c: the longest string a regex on the unsafe class (\p{Cc}) was run over by replace,
// replaceAll, split, match or matchAll while fn ran: any whole-body strip shows here.
async function longestUnsafeRegexRun(fn) {
  const syms = [Symbol.replace, Symbol.split, Symbol.match, Symbol.matchAll];
  const orig = syms.map((s) => RegExp.prototype[s]);
  let longest = 0;
  syms.forEach((s, i) => {
    RegExp.prototype[s] = function (str, ...rest) {
      if (this.source.includes("\\p{Cc}")) longest = Math.max(longest, String(str).length);
      return orig[i].call(this, str, ...rest);
    };
  });
  try {
    await fn();
  } finally {
    syms.forEach((s, i) => (RegExp.prototype[s] = orig[i]));
  }
  return longest;
}

// A real `bun keyward-admin` child process. The preload (test-only) gives the child this
// test's ADMIN_KEYS (KW_TEST_ADMIN_KEYS) and sends its ORIGIN requests to a Bun.serve fake
// Worker in this process (KW_TEST_WORKER); any other fetch throws. KW_TEST_SIGINT_AFTER=<path>:
// once keyward has answered that path, the child sends itself a real SIGINT and holds the
// answer back 300 ms, so the handler runs while the request is still in flight.
const CLI = join(import.meta.dir, "../../bin/keyward-admin.ts");
const PRELOAD_SRC = `import { ADMIN_KEYS, ORIGIN } from ${JSON.stringify(join(import.meta.dir, "../src/config.js"))};
Object.assign(ADMIN_KEYS, JSON.parse(process.env.KW_TEST_ADMIN_KEYS));
const real = globalThis.fetch;
globalThis.fetch = async (input, init) => {
  const u = typeof input === "string" ? input : input.url;
  if (!u.startsWith(ORIGIN + "/")) throw new Error("unexpected fetch");
  const path = u.slice(ORIGIN.length);
  const res = await real(new Request(process.env.KW_TEST_WORKER + path, input), init);
  if (process.env.KW_TEST_SIGINT_AFTER === path) {
    process.kill(process.pid, "SIGINT");
    await new Promise((r) => setTimeout(r, 300));
  }
  return res;
};
`;
async function runChild(argv, env, { stdin = "ignore" } = {}) {
  // Written fresh on every call, never check-then-write: an existsSync gate here is a
  // file-system race (CodeQL js/file-system-race) and the content is a constant.
  const preload = join(dir, "route-origin.js");
  writeFileSync(preload, PRELOAD_SRC, { mode: 0o600 });
  const child = Bun.spawn([process.execPath, "--no-env-file", "--preload", preload, ...argv], { cwd: dir, stdin, stdout: "pipe", stderr: "pipe", env });
  const timer = setTimeout(() => child.kill(), 20000);
  const [stdout, stderr, rc] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
  clearTimeout(timer);
  return { stdout, stderr, rc };
}

describe("keyward-admin envelopes", () => {
  test("window, lock, arm and status are accepted by the DO", async () => {
    const env = makeEnv();
    const k = await cliKeys();
    const w = await call(env, await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), k.full, { base: BASE }));
    expect(w.status).toBe(200);
    expect((await call(env, await adminRequest("lock", { reason: "drill" }, k.lock, { base: BASE }))).status).toBe(200);
    expect((await call(env, await adminRequest("arm", {}, k.full, { base: BASE }))).status).toBe(200);
    const st = await call(env, await adminRequest("status", {}, k.full, { base: BASE }));
    expect(st.status).toBe(200);
    expect(st.json.labels.map((l) => l.label)).toEqual(["prd"]);
    expect(st.json.global_lock).toBeNull();
    expect(cap.sent.length).toBeGreaterThan(0);
    // Exact literals, not SENTRY_DSN: comparing the code's value to itself proves nothing. A DSN moved to
    // another org, project or region (keyward telemetry is EU-resident) reds here.
    expect(cap.sent.every((s) => {
      const u = new URL(s.url);
      return u.host === "o4511404939345920.ingest.de.sentry.io" && u.pathname === "/api/4511404943671376/envelope/";
    })).toBe(true);
  });

  test("the lock-only key cannot arm or open a window", async () => {
    const env = makeEnv();
    const k = await cliKeys();
    expect((await call(env, await adminRequest("arm", {}, k.lock, { base: BASE }))).status).toBe(403);
    const w = await call(env, await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), k.lock, { base: BASE }));
    expect(w.status).toBe(403);
  });

  test("a window envelope signed for one label is refused for another", async () => {
    const env = makeEnv();
    const k = await cliKeys();
    const req = await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), k.full, { base: BASE });
    const body = (await req.text()).replace('"label":"prd"', '"label":"rehearsal"');
    const forged = new Request(req.url, { method: "POST", headers: req.headers, body });
    expect((await call(env, forged)).status).toBe(401);
  });

  test("--discard-unacked-recovery reaches the envelope (default false) and the DO accepts both", async () => {
    expect(windowBody({ label: "prd", "pin-ipv4": IP }).discard_unacked_recovery).toBe(false);
    const body = windowBody({ label: "prd", "pin-ipv4": IP, "discard-unacked-recovery": true });
    expect(body.discard_unacked_recovery).toBe(true);
    const env = makeEnv();
    const k = await cliKeys();
    expect((await call(env, await adminRequest("window", body, k.full, { base: BASE }))).status).toBe(200);
  });
});

// R is 32 raw random bytes: these are not valid UTF-8 (0xff never is).
const R = new Uint8Array(32).map((_, i) => (i % 2 ? 0xff : 0x80 + i));

describe("keyward-admin ack-recovery", () => {
  test("the fixture R is not valid UTF-8", () => {
    expect(() => new TextDecoder("utf-8", { fatal: true }).decode(R)).toThrow();
  });

  test("R is shown as base64 and only at 32 bytes", async () => {
    const shown = recoveryRToBase64(R);
    expect(shown).toBe(b64(R));
    expect(shown).toMatch(/^[A-Za-z0-9+/]{43}=$/);
    expect(() => recoveryRToBase64(R.subarray(0, 31))).toThrow(/31 bytes/);
    expect(() => recoveryRToBase64(new Uint8Array(33))).toThrow(AdminError);
    const h = await sha256Hex(R);
    expect(await pastedRMatches(`  ${shown}\n`, h)).toBe(true);
    expect(await pastedRMatches(new TextDecoder().decode(R), h)).toBe(false); // the old lossy rendering
    expect(await pastedRMatches(b64(new Uint8Array(32)), h)).toBe(false);
    expect(await pastedRMatches(shown.slice(0, -2), h)).toBe(false);
  });

  async function enrolledWithR(rBytes, ageR = "AGE-CIPHERTEXT-OF-R") {
    const env = makeEnv();
    const k = await cliKeys();
    expect((await call(env, await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), k.full, { base: BASE }))).status).toBe(200);
    const host = await genKey();
    const e = await enroll(env, host, { label: "prd", ip: IP, age_r: ageR, r_sha256: await sha256Hex(rBytes) });
    expect(e.status).toBe(200);
    const status = async () => (await call(env, await adminRequest("status", {}, k.full, { base: BASE }))).json;
    const posted = [];
    const post = async (req) => {
      posted.push(new URL(req.url).pathname);
      const r = await call(env, req);
      if (r.status !== 200) throw new AdminRefusal(r.status, r.json?.reason ?? "?");
      return r.json;
    };
    // What the host's keyward_enroll line carries: sha256(R) and sha256 of the exact age_r bytes.
    const expected = { expectRSha256: await sha256Hex(rBytes), expectAgeRSha256: await sha256Hex(ageR) };
    return { env, k, status, posted, post, expected };
  }

  // Runs ackRecoveryCore with counters on every side effect.
  async function ackWith(w, { status, decrypt = () => R, prompt = async () => b64(R), ...rest } = {}) {
    const calls = { decrypt: 0, prompt: 0 };
    const out = [];
    let err;
    let res;
    try {
      res = await ackRecoveryCore({
        label: "prd",
        status: status ?? (await w.status()),
        key: w.k.full,
        base: BASE,
        decrypt: (ct) => (calls.decrypt++, decrypt(ct)),
        write: (s) => out.push(s),
        prompt: async (q) => (calls.prompt++, prompt(q)),
        post: w.post,
        ...w.expected,
        ...rest,
      });
    } catch (e) {
      err = e;
    }
    return { err, res, calls, out };
  }

  test("round trip through the CLI request builder: shown, pasted back, acknowledged", async () => {
    const w = await enrolledWithR(R);
    const { err, res, out } = await ackWith(w, {
      decrypt: (ct) => {
        expect(ct).toBe("AGE-CIPHERTEXT-OF-R");
        return R;
      },
    });
    expect(err).toBeUndefined();
    expect(res).toEqual({ acked: true });
    expect(w.posted).toEqual(["/v1/admin/ack-recovery"]);
    expect(out.join("")).toContain(b64(R));
    const after = (await w.status()).labels.find((l) => l.label === "prd").recovery;
    expect(after.acked).toBe(true);
    expect(after.age_r).toBeUndefined();
  });

  test("X6: a status whose labels is not an array is 'no recovery record' (exit 1), never a TypeError; nothing decrypted or sent", async () => {
    const w = await enrolledWithR(R);
    for (const labels of ["prd", { find: 1 }, 7]) {
      const { err, calls } = await ackWith(w, { status: { labels } });
      expect(err).toBeInstanceOf(AdminError);
      expect(err.message).toBe("no recovery record for prd");
      expect(calls).toEqual({ decrypt: 0, prompt: 0 });
    }
    expect(w.posted).toEqual([]);
  });

  test("a wrong paste sends nothing", async () => {
    const w = await enrolledWithR(R);
    const { err } = await ackWith(w, { prompt: async () => new TextDecoder().decode(R) });
    expect(err?.message).toMatch(/does not match; nothing sent/);
    expect(w.posted).toEqual([]);
    expect((await w.status()).labels[0].recovery.acked).toBe(false);
  });

  test("an R that is not 32 bytes is never printed nor acknowledged", async () => {
    const short = R.subarray(0, 31);
    const w = await enrolledWithR(short);
    const { err, out, calls } = await ackWith(w, { decrypt: () => short, prompt: async () => b64(short) });
    expect(err?.message).toMatch(/expected 32/);
    expect(out).toEqual([]);
    expect(calls.prompt).toBe(0);
    expect(w.posted).toEqual([]);
  });

  // --- B6 / F5: the host's keyward_enroll values gate the ack ---------------------------
  const OTHER_HEX = "c".repeat(64);
  const keywardHashesIn = async (msg, status, R2) => {
    const rec = status.labels.find((l) => l.label === "prd").recovery;
    return [rec.r_sha256, await sha256Hex(rec.age_r), ...(R2 ? [await sha256Hex(R2)] : [])].filter((h) => msg.includes(h));
  };

  test("keyward's r_sha256 differs from --expect-r-sha256: refused before decrypt, nothing shown or sent, no keyward hash printed", async () => {
    const w = await enrolledWithR(R);
    const real = await w.status();
    const st = structuredClone(real);
    st.labels[0].recovery.r_sha256 = OTHER_HEX; // a substituted record
    expect(st.labels[0].recovery.r_sha256).not.toBe(real.labels[0].recovery.r_sha256);
    const { err, calls, out } = await ackWith(w, { status: st });
    expect(err).toBeInstanceOf(AdminError);
    expect(exitCodeFor(err)).toBe(1);
    expect(err.message).toMatch(/r_sha256 .*differs from --expect-r-sha256/);
    expect(err.message).toContain(w.expected.expectRSha256); // the operator's own value may be echoed
    expect(err.message).toMatch(/newest replace run/);
    expect(err.message).toMatch(/never by matching status/);
    // F19: re-check the line, then lock --lock-key + status (incident), then arm/window --expect-kek and a host replace.
    const m = err.message;
    const at = ["(1) re-check that the value came from the newest keyward_enroll line for prd", "(2) If it did", "keyward-admin lock --lock-key, then keyward-admin status", "security incident", "(3) Once the incident is understood (arm only when the cause is understood), re-enroll: keyward-admin arm first if keyward is locked (a global lock) or the label is locked", "keyward-admin window --label prd --expect-kek --discard-unacked-recovery", "host replace", "then ack-recovery with that run's keyward_enroll line"].map((x) => m.indexOf(x));
    expect(at.every((i) => i >= 0)).toBe(true);
    expect([...at].sort((a, b) => a - b)).toEqual(at);
    expect(await keywardHashesIn(err.message.replaceAll(w.expected.expectRSha256, ""), st)).toEqual([]);
    expect([calls.decrypt, calls.prompt, out.length, w.posted.length]).toEqual([0, 0, 0, 0]);
  });

  test("keyward's age_r was substituted (same r_sha256): refused on the age_r hash before decrypt", async () => {
    const w = await enrolledWithR(R);
    const real = await w.status();
    const st = structuredClone(real);
    st.labels[0].recovery.age_r = "AGE-CIPHERTEXT-OF-ANOTHER-R";
    expect(st.labels[0].recovery.age_r).not.toBe(real.labels[0].recovery.age_r);
    expect(st.labels[0].recovery.r_sha256).toBe(real.labels[0].recovery.r_sha256);
    const { err, calls, out } = await ackWith(w, { status: st });
    expect(err?.message).toMatch(/age_r .*differs from --expect-age-r-sha256/);
    expect(await keywardHashesIn(err.message.replaceAll(w.expected.expectRSha256, "").replaceAll(w.expected.expectAgeRSha256, ""), st)).toEqual([]);
    expect([calls.decrypt, calls.prompt, out.length, w.posted.length]).toEqual([0, 0, 0, 0]);
  });

  test("the decrypted R does not match --expect-r-sha256: refused before anything is written, no sha256(R) printed", async () => {
    const w = await enrolledWithR(R);
    const other = new Uint8Array(32).fill(7);
    const { err, calls, out } = await ackWith(w, { decrypt: () => other, prompt: async () => b64(other) });
    expect(err?.message).toMatch(/decrypted R does not match --expect-r-sha256/);
    expect(err.message).not.toContain(await sha256Hex(other));
    expect(await keywardHashesIn(err.message.replaceAll(w.expected.expectRSha256, "").replaceAll(w.expected.expectAgeRSha256, ""), await w.status(), other)).toEqual([]);
    expect(calls.decrypt).toBe(1);
    expect([calls.prompt, out.length, w.posted.length]).toEqual([0, 0, 0]);
  });

  test("an age_r ending in a newline is hashed exactly as the host does (no trim)", async () => {
    const ageR = "AGE-CIPHERTEXT-OF-R\n";
    const exact = await enrolledWithR(R, ageR);
    expect((await ackWith(exact)).res).toEqual({ acked: true });
    const trimmed = await enrolledWithR(R, ageR);
    const { err } = await ackWith(trimmed, { expectAgeRSha256: await sha256Hex(ageR.trim()) });
    expect(err?.message).toMatch(/differs from --expect-age-r-sha256/);
    expect(trimmed.posted).toEqual([]);
  });

  test("uppercase expected values are accepted (must-pass)", async () => {
    const w = await enrolledWithR(R);
    const { res, err } = await ackWith(w, { expectRSha256: w.expected.expectRSha256.toUpperCase(), expectAgeRSha256: w.expected.expectAgeRSha256.toUpperCase() });
    expect(err).toBeUndefined();
    expect(res).toEqual({ acked: true });
  });

  test("ackRecoveryCore without expectations throws instead of acking (the .js callers are not type-checked)", async () => {
    for (const bad of [{ expectRSha256: undefined }, { expectAgeRSha256: undefined }, { expectRSha256: "abc" }, { expectAgeRSha256: "z".repeat(64) }]) {
      const w = await enrolledWithR(R);
      const { err, calls } = await ackWith(w, bad);
      expect(err).toBeInstanceOf(AdminError);
      expect(calls.decrypt).toBe(0);
      expect(w.posted).toEqual([]);
    }
  });

  test("parseArgs: ack-recovery takes both --expect-* flags and refuses a missing or malformed one (exit 64)", () => {
    const H = "a".repeat(64);
    expect(parseArgs(["ack-recovery", "--label", "prd", "--expect-r-sha256", H, "--expect-age-r-sha256", H.toUpperCase()]).flags).toEqual({
      label: "prd",
      "expect-r-sha256": H,
      "expect-age-r-sha256": H,
    });
    for (const [argv, re] of [
      [["ack-recovery", "--label", "prd"], /--expect-r-sha256 is required/],
      [["ack-recovery", "--label", "prd", "--expect-r-sha256", H], /--expect-age-r-sha256 is required/],
      [["ack-recovery", "--label", "prd", "--expect-age-r-sha256", H], /--expect-r-sha256 is required/],
      [["ack-recovery", "--label", "prd", "--expect-r-sha256", H.slice(1), "--expect-age-r-sha256", H], /--expect-r-sha256 must be 64 hex/],
      [["ack-recovery", "--label", "prd", "--expect-r-sha256", H, "--expect-age-r-sha256", `${H.slice(1)}g`], /--expect-age-r-sha256 must be 64 hex/],
    ]) {
      let err;
      try {
        parseArgs(argv);
      } catch (e) {
        err = e;
      }
      expect(err).toBeInstanceOf(UsageError);
      expect(err.message).toMatch(re);
      expect(err.message).toMatch(/keyward_enroll line, never from status/);
    }
  });

  // A subprocess with stdin closed, a hard timeout and KEYWARD_URL at a foreign origin:
  // exit 64 proves the flag check ran before stdin, any key or the network.
  const runCli = (args) =>
    spawnSync(process.execPath, ["--no-env-file", CLI, ...args], {
      cwd: dir,
      stdio: ["ignore", "pipe", "pipe"],
      timeout: 20000,
      encoding: "utf8",
      env: { PATH: process.env.PATH, HOME: dir, KEYWARD_HOME: join(dir, "no-home"), KEYWARD_URL: "https://example.invalid" },
    });

  test("ack-recovery without a well-formed --expect-* exits 64 before stdin or any key is read (subprocess)", () => {
    const H = "b".repeat(64);
    for (const args of [["--label", "prd"], ["--label", "prd", "--expect-r-sha256", H], ["--label", "prd", "--expect-r-sha256", "xyz", "--expect-age-r-sha256", H]]) {
      const r = spawnResult(runCli(["ack-recovery", ...args]));
      expect(r.status).toBe(64);
      expect(r.stderr).toMatch(/--expect-(age-)?r-sha256/);
    }
    // Control: with both flags well formed, the next check (ORIGIN) refuses, with exit 1.
    const ok = spawnResult(runCli(["ack-recovery", "--label", "prd", "--expect-r-sha256", H, "--expect-age-r-sha256", H]));
    expect(ok.status).toBe(1);
    expect(ok.stderr).toMatch(/differs from the committed ORIGIN/);
    expect(existsSync(join(dir, "no-home"))).toBe(false);
  }, 90000); // CL3: four children, each killed at 20 s

  // F13: main parses --expect-* and hands them to ackRecoveryCore. A subprocess (stdin is
  // the identity) whose fetch to ORIGIN goes to a Bun.serve fake Worker in this process.
  // The stub age fails by default (a run that gets past the hashes stops at decrypt);
  // ageOk: it prints R. paste: the answer to the paste-back prompt (main's tty seam).
  // rotated: the home also holds a .new pair that the child's ADMIN_KEYS commit; with
  // workerRotated the fake Worker runs that pair too. sigint: the child sends itself
  // SIGINT at the paste-back prompt; sigintAfter: once keyward answered that path (runChild).
  // acked: keyward's own record afterwards (null when the Worker runs the rotated pair).
  // The child prints errors with formatFatal, as the CLI does.
  async function ackViaMain(recordedAgeR, { ageOk = false, paste = "", rotated = false, workerRotated = false, sigint = false, sigintAfter, edit } = {}) {
    const env = makeEnv();
    const pair = { full: await newKeyPair(), lock: await newKeyPair() };
    const neu = { full: await newKeyPair(), lock: await newKeyPair() };
    ADMIN_KEYS.full = pair.full.pubB64;
    ADMIN_KEYS.lock = pair.lock.pubB64;
    const home = keyHome();
    putKey(join(home, NAME.full), pair.full);
    if (rotated) for (const r of ["full", "lock"]) putKey(join(home, `${NAME[r]}.new`), neu[r]);
    const k = await loadPrivateKey(join(home, NAME.full));
    expect((await call(env, await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), k, { base: BASE }))).status).toBe(200);
    expect((await enroll(env, await genKey(), { label: "prd", ip: IP, age_r: recordedAgeR, r_sha256: await sha256Hex(R) })).status).toBe(200);
    if (workerRotated) Object.assign(ADMIN_KEYS, { full: neu.full.pubB64, lock: neu.lock.pubB64 });
    const childKeys = rotated ? { full: neu.full.pubB64, lock: neu.lock.pubB64 } : { full: pair.full.pubB64, lock: pair.lock.pubB64 };
    const bin = join(dir, `bin-${++homeSeq}`);
    mkdirSync(bin);
    writeFileSync(join(bin, "r.bin"), R);
    writeFileSync(join(bin, "age"), ageOk ? `#!/bin/sh\ncat >/dev/null\nexec cat '${join(bin, "r.bin")}'\n` : "#!/bin/sh\nexit 1\n", { mode: 0o755 });
    const tmp = join(dir, `tmp-${homeSeq}`);
    mkdirSync(tmp);
    // The host's keyward_enroll line: sha256(R) and sha256 of the age_r the host sent.
    const args = ["ack-recovery", "--label", "prd", "--expect-r-sha256", await sha256Hex(R), "--expect-age-r-sha256", await sha256Hex("AGE-CIPHERTEXT-OF-R")];
    const code = `import { main, exitCodeFor, formatFatal } from ${JSON.stringify(CLI)};
const tty = async () => {
  if (process.env.KW_TEST_SIGINT) {
    process.kill(process.pid, "SIGINT");
    await new Promise((r) => setTimeout(r, 10000));
  }
  return process.env.KW_TEST_PASTE;
};
try { process.exitCode = await main(${JSON.stringify(args)}, { tty }); } catch (e) { console.error(formatFatal(e)); process.exitCode = exitCodeFor(e); }`;
    const fw = fakeWorker(env, { edit });
    try {
      const r = await runChild(["-e", code], {
        PATH: `${bin}:${process.env.PATH}`,
        HOME: dir,
        TMPDIR: tmp,
        KEYWARD_HOME: home,
        KW_TEST_WORKER: fw.url,
        KW_TEST_ADMIN_KEYS: JSON.stringify(childKeys),
        KW_TEST_PASTE: paste,
        ...(sigint ? { KW_TEST_SIGINT: "1" } : {}),
        ...(sigintAfter ? { KW_TEST_SIGINT_AFTER: sigintAfter } : {}),
      }, { stdin: new Blob(["AGE-SECRET-KEY-SYNTHETIC\n"]) });
      const acked = workerRotated ? null : (await call(env, await adminRequest("status", {}, k, { base: BASE }))).json.labels.find((l) => l.label === "prd").recovery.acked;
      return { ...r, seen: fw.seen, tmpLeft: readdirSync(tmp), acked };
    } finally {
      fw.srv.stop(true);
    }
  }
  const PASTE = b64(R);

  test("main wires --expect-* into the core: keyward's substituted age_r refuses before decrypt, nothing posted (subprocess, Bun.serve fake Worker)", async () => {
    const r = await ackViaMain("AGE-CIPHERTEXT-SUBSTITUTED");
    expect(r.stderr).toMatch(/prd: the sha256 of keyward's age_r differs from --expect-age-r-sha256/);
    expect(r.rc).toBe(1);
    expect(r.stdout).toBe("");
    expect(r.seen).toEqual(["/v1/admin/status"]);
  }, 30000);

  test("control: the same flags against the unsubstituted record pass both hash checks and stop only at decrypt (the stub age)", async () => {
    const r = await ackViaMain("AGE-CIPHERTEXT-OF-R");
    expect(r.stderr).toMatch(/age could not decrypt age_r/);
    expect(r.stderr).not.toMatch(/differs from --expect/);
    expect(r.rc).toBe(1);
    expect(r.seen).toEqual(["/v1/admin/status"]);
    expect(r.tmpLeft).toEqual([]); // the temporary ciphertext dir is removed
  }, 30000);

  test("B4: an acknowledged R prints keyward's answer through remoteJson (C1, U+2028, U+061C escaped); JSON.parse gives keyward's value", async () => {
    const note = "a\u009bb\u2028c\u061cd";
    const r = await ackViaMain("AGE-CIPHERTEXT-OF-R", { ageOk: true, paste: PASTE, edit: (path, x) => (path === "/v1/admin/ack-recovery" && x.status === 200 ? Response.json({ ...x.json, note }) : null) });
    expect([r.rc, r.seen]).toEqual([0, ["/v1/admin/status", "/v1/admin/ack-recovery"]]);
    const out = r.stdout.trim();
    expect(out).toContain("a" + "\\u009bb" + "\\u2028c" + "\\u061cd");
    expect(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(out)).toBe(false);
    expect(JSON.parse(out).note).toBe(note);
    expect(r.tmpLeft).toEqual([]);
  }, 30000);

  test("A2: the signed status refused 401 signature with a pending rotation: the hint follows the JSON line (exit 3); nothing decrypted or posted", async () => {
    const r = await ackViaMain("AGE-CIPHERTEXT-OF-R", { rotated: true, workerRotated: true });
    expect([r.rc, r.stdout, r.stderr, r.seen]).toEqual([3, "", `${JSON401}\nkeyward-admin: ${HINT}\n`, ["/v1/admin/status"]]);
  }, 30000);

  test("A2: the ack POST refused 401 signature with a pending rotation: the hint follows the JSON line (exit 3); without the .new pair, no hint", async () => {
    const edit = (path) => (path === "/v1/admin/ack-recovery" ? Response.json({ error: "refused", reason: "signature" }, { status: 401 }) : null);
    const r = await ackViaMain("AGE-CIPHERTEXT-OF-R", { ageOk: true, paste: PASTE, rotated: true, edit });
    expect(r.rc).toBe(3);
    expect(r.stderr.endsWith(`${JSON401}\nkeyward-admin: ${HINT}\n`)).toBe(true);
    expect(r.seen).toEqual(["/v1/admin/status", "/v1/admin/ack-recovery"]);
    const c = await ackViaMain("AGE-CIPHERTEXT-OF-R", { ageOk: true, paste: PASTE, edit });
    expect(c.rc).toBe(3);
    expect(c.stderr.endsWith(`${JSON401}\n`)).toBe(true);
    expect(c.stderr).not.toContain("rotation is pending");
  }, 60000);

  test("CL2: a SIGINT at the paste-back prompt removes the temporary ciphertext dir and exits 130; nothing posted", async () => {
    const r = await ackViaMain("AGE-CIPHERTEXT-OF-R", { ageOk: true, sigint: true });
    expect(r.rc).toBe(130);
    expect(r.stderr).toContain("keyward-admin: SIGINT; nothing acknowledged");
    expect(r.tmpLeft).toEqual([]);
    expect(r.seen).toEqual(["/v1/admin/status"]);
    expect(r.acked).toBe(false);
  }, 30000);

  test("K1: a real SIGINT while the ack POST is in flight is held until keyward answered; the message names status, never 'nothing acknowledged' (keyward did record the ack)", async () => {
    const r = await ackViaMain("AGE-CIPHERTEXT-OF-R", { ageOk: true, paste: PASTE, sigintAfter: "/v1/admin/ack-recovery" });
    expect(r.seen).toEqual(["/v1/admin/status", "/v1/admin/ack-recovery"]);
    expect(r.acked).toBe(true);
    expect(r.rc).toBe(130);
    expect(r.stderr).toContain("keyward-admin: SIGINT; ");
    expect(r.stderr).not.toContain("nothing acknowledged");
    expect(r.stderr).toContain("run keyward-admin status to see whether R for prd is acked");
    expect(r.tmpLeft).toEqual([]);
  }, 30000);
});

function spawnResult(r) {
  if (r.error) throw r.error; // a timeout is a failure, never a pass
  return r;
}

// --- window read-back (D1, CTO F6) ------------------------------------------------------
describe("keyward-admin window read-back", () => {
  // The POST and status go through the in-memory Worker and readResponse, so a refusal is
  // the real AdminRefusal (exit 3). tamper(st) edits the status answer the CLI reads back.
  async function windowWorld({ tamper, statusError } = {}) {
    const env = makeEnv();
    const k = await cliKeys();
    const viaWorker = async (req) => {
      const r = await call(env, req);
      return readResponse(new URL(req.url).pathname, new Response(JSON.stringify(r.json), { status: r.status }));
    };
    const real = async () => viaWorker(await adminRequest("status", {}, k.full, { base: BASE }));
    const out = [];
    const err = [];
    const asked = [];
    const deps = (body) => ({
      body,
      attend: async (q, want) => asked.push([q, want]),
      send: async (b) => viaWorker(await adminRequest("window", b, k.full, { base: BASE })),
      status: async () => {
        if (statusError) throw statusError;
        const st = await real();
        return tamper ? tamper(structuredClone(st)) : st;
      },
      out: (s) => out.push(s),
      err: (s) => err.push(s),
    });
    return { env, k, deps, out, err, asked, real };
  }
  const run = async (w, body) => {
    let e;
    let res;
    try {
      res = await windowCore(w.deps(body));
    } catch (x) {
      e = x;
    }
    return { e, res };
  };
  const PRD = (extra = {}) => windowBody({ label: "prd", "pin-ipv4": IP, ...extra });
  const entryOf = (st, label = "prd") => st.labels.find((l) => l.label === label);

  test("a window keyward recorded as requested: stdout is the unchanged POST response", async () => {
    const w = await windowWorld();
    const body = PRD({ "expect-kek": true, "discard-unacked-recovery": true });
    const { e, res } = await run(w, body);
    expect(e).toBeUndefined();
    expect(res).toEqual({ window: true, not_after: body.window_not_after });
    expect(w.out).toEqual([JSON.stringify(res)]);
    expect(w.asked).toEqual([['Type the label "prd" to open this window: ', "prd"]]);
    expect(w.err.join("")).toContain("--discard-unacked-recovery lets the next enroll replace");
  });

  test("--no-pin on rehearsal: pinned_ipv4 null on both sides passes (must-pass)", async () => {
    const w = await windowWorld();
    const body = windowBody({ label: "rehearsal", "no-pin": true });
    expect(body.pinned_ipv4).toBeNull();
    const { e } = await run(w, body);
    expect(e).toBeUndefined();
    expect(w.out.length).toBe(1);
  });

  test.each([
    ["expect_kek", (win) => (win.expect_kek = true), "false", {}],
    ["expect_kek", (win) => (win.expect_kek = false), "true", { "expect-kek": true }],
    ["pinned_ipv4", (win) => (win.pinned_ipv4 = "198.51.100.9"), IP, {}],
    ["pinned_ipv4", (win) => (win.pinned_ipv4 = null), IP, {}],
    ["discard_unacked_recovery", (win) => (win.discard_unacked_recovery = true), "false", {}],
    ["discard_unacked_recovery", (win) => (win.discard_unacked_recovery = false), "true", { "discard-unacked-recovery": true }],
    ["not_after", (win) => (win.not_after += 60), null, {}],
  ])("keyward's window differs in %s: exit 1, empty stdout, re-run then lock", async (field, edit, requested, flags) => {
    let untampered;
    const w = await windowWorld({
      tamper: (st) => {
        untampered = structuredClone(st);
        edit(entryOf(st).window);
        return st;
      },
    });
    const body = PRD(flags);
    const { e } = await run(w, body);
    // Harness: the tamper changed exactly the named field and nothing else.
    const a = entryOf(untampered).window;
    const b = entryOf(await w.real()).window;
    expect(Object.keys(a).filter((k) => JSON.stringify(a[k]) !== JSON.stringify(b[k]))).toEqual([]);
    expect(e).toBeInstanceOf(AdminError);
    expect(e).not.toBeInstanceOf(AdminRefusal);
    expect(exitCodeFor(e)).toBe(1);
    expect(e.message).toContain(`the window for prd is open with ${field} = `);
    expect(e.message).toContain(`not ${requested ?? body.window_not_after}`);
    expect(e.message).toMatch(/do not dispatch the git-data replace\. Re-run window with the intended flags .*lock --lock-key/);
    expect(w.out).toEqual([]);
  });

  test("only discard_unacked_recovery differs: still refused (every field is compared)", async () => {
    const w = await windowWorld({ tamper: (st) => ((entryOf(st).window.discard_unacked_recovery = true), st) });
    const { e } = await run(w, PRD({ "expect-kek": true }));
    expect(e?.message).toContain("discard_unacked_recovery = true");
    expect(w.out).toEqual([]);
  });

  test("the expiry is compared across the renamed field: window_not_after (sent) vs not_after (status)", async () => {
    const w = await windowWorld();
    const body = PRD();
    expect(body).toHaveProperty("window_not_after");
    expect(body).not.toHaveProperty("not_after");
    await run(w, body);
    const win = entryOf(await w.real()).window;
    expect(win).not.toHaveProperty("window_not_after");
    expect(win.not_after).toBe(body.window_not_after);
  });

  test("a closed or null window after the 200: check the label's enrollment first", async () => {
    for (const edit of [(e) => (e.window.open = false), (e) => (e.window = null)]) {
      const w = await windowWorld({ tamper: (st) => (edit(entryOf(st)), st) });
      const { e } = await run(w, PRD());
      expect(e?.message).toMatch(/^the window for prd closed before it could be read back: a waiting host may have enrolled in it\. Run status and check the label's enrollment/);
      expect(w.out).toEqual([]);
    }
  });

  test("a missing label entry or a failed status read: compare by eye, do not dispatch", async () => {
    const cases = [
      { tamper: (st) => ((st.labels = st.labels.filter((l) => l.label !== "prd")), st) },
      { statusError: new AdminError("https://keyward.invalid unreachable: synthetic") },
      { statusError: new AdminRefusal(401, "signature") },
      { tamper: () => null },
    ];
    for (const c of cases) {
      const w = await windowWorld(c);
      const { e } = await run(w, PRD());
      expect(e).toBeInstanceOf(AdminError);
      expect(e).not.toBeInstanceOf(AdminRefusal);
      expect(e.message).toMatch(/^the window for prd opened but could not be read back \(.+\): run status and compare expect_kek, pinned_ipv4, discard_unacked_recovery and not_after by eye, or re-run window; do not dispatch the replace until one of them matches$/);
      expect(w.out).toEqual([]);
    }
  });

  test("a refused window POST is still exit 3 and reads nothing back", async () => {
    const w = await windowWorld({ tamper: () => { throw new Error("status must not be read"); } });
    await call(w.env, await adminRequest("lock", {}, w.k.lock, { base: BASE }));
    const { e } = await run(w, PRD());
    expect(e).toBeInstanceOf(AdminRefusal);
    expect(exitCodeFor(e)).toBe(3);
    expect(w.out).toEqual([]);
  });

  // F12: main(["window", ...]) wires windowCore's status to a signed status read from keyward.
  async function windowViaMain(editStatus, editWindow) {
    const env = makeEnv();
    const pair = { full: await newKeyPair(), lock: await newKeyPair() };
    ADMIN_KEYS.full = pair.full.pubB64;
    ADMIN_KEYS.lock = pair.lock.pubB64;
    const home = keyHome();
    putKey(join(home, NAME.full), pair.full);
    const fw = fakeWorker(env, {
      edit: (path, r) => {
        if (path === "/v1/admin/status" && editStatus) return Response.json(editStatus(structuredClone(r.json)));
        if (path === "/v1/admin/window" && editWindow && r.status === 200) return Response.json(editWindow(structuredClone(r.json)));
        return null;
      },
    });
    const asked = [];
    try {
      const io = await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, () =>
        routeOrigin(fw.url, () => captureIo(() => main(["window", "--label", "prd", "--pin-ipv4", IP], { tty: async (q) => (asked.push(q), "prd") }))),
      );
      return { ...io, seen: fw.seen, asked };
    } finally {
      fw.srv.stop(true);
    }
  }

  test("main window: keyward's recorded window differs (status says expect_kek true): exit 1, empty stdout (Bun.serve fake Worker)", async () => {
    const r = await windowViaMain((st) => ((entryOf(st).window.expect_kek = true), st));
    expect(r.e).toBeInstanceOf(AdminError);
    expect(exitCodeFor(r.e)).toBe(1);
    expect(r.e.message).toContain("the window for prd is open with expect_kek = true, not false");
    expect(r.stdout).toEqual([]);
    expect(r.seen).toEqual(["/v1/admin/window", "/v1/admin/status"]);
    expect(r.asked).toEqual(['Type the label "prd" to open this window: ']);
  });

  test("main window, control: an unedited status passes and stdout is the POST response, C1/DEL/U+2028/U+061C escaped (CTO RV5, RV13)", async () => {
    const note = "a\u009bb\u007fc\u2028d\u061ce";
    const r = await windowViaMain(null, (j) => ({ ...j, note }));
    expect(r.e).toBeUndefined();
    expect(r.stdout.length).toBe(1);
    expect(r.stdout[0]).toContain("a" + "\\u009bb" + "\\u007fc" + "\\u2028d" + "\\u061ce");
    expect(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(r.stdout[0])).toBe(false);
    expect(JSON.parse(r.stdout[0]).note).toBe(note);
  });

  test("a keyward value that fails its type check prints as <invalid>, never raw (CTO H8)", async () => {
    const evil = "\x1b]52;c;cGF5bG9hZA==\x07\x1b[2K203.0.113.7";
    const w = await windowWorld({ tamper: (st) => ((entryOf(st).window.pinned_ipv4 = evil), st) });
    const { e } = await run(w, PRD());
    expect(e?.message).toContain("pinned_ipv4 = <invalid>");
    expect(e.message).not.toContain("\x1b");
    expect(e.message).not.toContain("\x07");
    for (const [field, v] of [["expect_kek", "yes"], ["not_after", 1.5], ["discard_unacked_recovery", 0]]) {
      const w2 = await windowWorld({ tamper: (st) => ((entryOf(st).window[field] = v), st) });
      expect((await run(w2, PRD())).e?.message).toContain(`${field} = <invalid>`);
    }
  });
});

describe("keyward-admin sanitizeRemote (CTO H8)", () => {
  test.each([
    ["C0 and ESC", "a\x1b[2Kb\x00c\x07d\ne\rf\tg", "a[2Kbcdefg"],
    ["DEL", "a\x7fb", "ab"],
    ["C1 (CSI 0x9b, NEL 0x85)", "a\x9b31mb\x85c", "a31mbc"],
    ["U+2028 and U+2029", "a\u2028b\u2029c", "abc"],
    ["OSC 52 clipboard write", "\x1b]52;c;ZXZpbA==\x07ok", "]52;c;ZXZpbA==ok"],
    ["plain text unchanged", "locked", "locked"],
    ["zero-width U+200B-U+200F and U+FEFF", "a\u200bb\u200cc\u200dd\u200ee\u200ff\ufeffg", "abcdefg"],
    ["bidi embeddings and overrides U+202A-U+202E", "a\u202ab\u202bc\u202cd\u202de\u202ef", "abcdef"],
    ["bidi isolates U+2066-U+2069", "a\u2066b\u2067c\u2068d\u2069e", "abcde"],
    // RV13: the whole Cc/Cf/Zl/Zp class, not a hand list.
    ["Arabic letter mark U+061C", "a\u061cb", "ab"],
    ["word joiner and invisible operators U+2060-U+2064", "a\u2060b\u2061c\u2064d", "abcd"],
    ["Mongolian vowel separator U+180E", "a\u180eb", "ab"],
    ["interlinear annotation U+FFF9-U+FFFB", "a\ufff9b\ufffbc", "abc"],
    ["soft hyphen U+00AD", "a\u00adb", "ab"],
    ["a tag character U+E0041 (astral) goes whole, no lone surrogate left", "a\udb40\udc41b\udb40\udc7fc", "abc"],
    // X1a: a lone surrogate half (Cs) goes too, so two halves never join into one character.
    ["lone surrogate halves (Cs)", "a\udb40b\udc41c", "abc"],
    ["lone halves around a stripped U+200B", "ok\udb40\u200b\udc41", "ok"],
    // F47: printable non-ASCII survives unchanged.
    ["e-acute kept", "caf\u00e9", "caf\u00e9"],
    ["no-break space U+00A0 kept (just past C1)", "a\u00a0b", "a\u00a0b"],
    ["y-diaeresis U+00FF kept", "\u00ff", "\u00ff"],
    ["an emoji (a surrogate pair) kept", "ok \ud83d\ude00", "ok \ud83d\ude00"],
    ["CJK kept", "\u9375\u5c01", "\u9375\u5c01"],
  ])("%s", (_, input, want) => {
    expect(sanitizeRemote(input)).toBe(want);
  });

  test("the cap counts code points: a surrogate pair at the boundary is kept whole, never split", () => {
    const emoji = "\ud83d\ude00";
    const out = sanitizeRemote(`${"x".repeat(199)}${emoji}tail`);
    expect(out).toBe(`${"x".repeat(199)}${emoji}`);
    expect(Array.from(out).length).toBe(200);
    expect(/[\ud800-\udbff](?![\udc00-\udfff])/.test(out)).toBe(false);
  });

  test("the length is capped at 200 and a non-string is written as its JSON", () => {
    expect(sanitizeRemote("x".repeat(500)).length).toBe(200);
    expect(sanitizeRemote({ a: 1 })).toBe('{"a":1}');
    expect(sanitizeRemote(undefined)).toBe("undefined");
    expect(sanitizeRemote(10n)).toBe("<invalid>"); // JSON.stringify throws on a BigInt
  });

  test("X1a: lone surrogate halves around a stripped character never reach the terminal as one astral Cf character (readResponse)", async () => {
    let e;
    await readResponse("/v1/admin/lock", new Response(JSON.stringify({ error: "refused", reason: "ok\udb40\u200B\udc41" }), { status: 423 })).catch((x) => (e = x));
    expect(e).toBeInstanceOf(AdminRefusal);
    expect(e.reason).toBe("ok");
    expect(/[\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]/u.test(formatFatal(e))).toBe(false);
  });

  test("X1d: a refusal whose reason or error is not a string ({toString: 0}) stays a refusal (exit 3), shown as its JSON", async () => {
    let e;
    await readResponse("/v1/admin/lock", new Response('{"error":"refused","reason":{"toString":0}}', { status: 423 })).catch((x) => (e = x));
    expect(e).toBeInstanceOf(AdminRefusal);
    expect(exitCodeFor(e)).toBe(3);
    expect(e.reason).toBe('{"toString":0}');
    let other;
    await readResponse("/x", new Response('{"error":{"toString":0}}', { status: 500 })).catch((x) => (other = x));
    expect(other).toBeInstanceOf(AdminError);
    expect(other.message).toBe('/x -> 500 {"toString":0}');
  });

  test("readResponse passes a refusal reason and an error body through it", async () => {
    let err;
    await readResponse("/v1/admin/window", new Response(JSON.stringify({ error: "refused", reason: "locked\x1b]52;c;ZXZpbA==\x07\x1b[2K" }), { status: 423 })).catch((e) => (err = e));
    expect(err).toBeInstanceOf(AdminRefusal);
    expect(err.reason).toBe("locked]52;c;ZXZpbA==[2K");
    expect(err.json()).not.toMatch(/\x1b|\x07/);
    let other;
    await readResponse("/x", new Response("bad\x1b[2K\u2028gateway", { status: 502 })).catch((e) => (other = e));
    expect(other.message).toBe("/x -> 502 bad[2Kgateway");
    let obj;
    await readResponse("/x", new Response(JSON.stringify({ error: "\x9bboom" }), { status: 500 })).catch((e) => (obj = e));
    expect(obj.message).toBe("/x -> 500 boom");
  });

  // E9: keyward chooses these bodies, so their length is unbounded. The unsafe class is never
  // run over a whole body by replace, replaceAll, split, match or matchAll
  // (longestUnsafeRegexRun), and the output is the same as stripping the whole body and then
  // capping it.
  const BIG = "\u009bx\u202E".repeat(34000); // > 100k UTF-16 units
  const WANT = "x".repeat(200);

  test("E9: a 100k 502 body (readResponse) and a 100k non-JSON /health body (smoke) are cut without stripping the whole body", async () => {
    let other;
    const a = await longestUnsafeRegexRun(() => readResponse("/x", new Response(BIG, { status: 502 })).catch((e) => (other = e)));
    expect(other.message).toBe(`/x -> 502 ${WANT}`);
    expect(a).toBeLessThanOrEqual(400);
    const d = { env: { PATH: "/bin" }, need: () => {}, run: () => ({ status: 0, stdout: "200" }), fetch: async () => new Response(BIG), sleep: async () => {}, statusJson: async () => ({}) };
    let health;
    const b = await longestUnsafeRegexRun(() => smokeCore(d, { pq: false }).catch((e) => (health = e)));
    expect(health.message).toBe(`/health returned non-JSON: ${WANT}`);
    expect(b).toBeLessThanOrEqual(400);
  });

  // X1b: a body of unsafe characters only is searched once, never walked code point by code point.
  test.each([
    ["capCodePoints, 1e6 x", capCodePoints, "x".repeat(1e6), WANT],
    ["sanitizeRemote, 1e6 x", sanitizeRemote, "x".repeat(1e6), WANT],
    ["sanitizeRemote, 1e6 U+200B", sanitizeRemote, "\u200B".repeat(1e6), ""],
  ])("E9: %s calls the String iterator's next() at most 201 times", (_, f, big, want) => {
    const iter = String.prototype[Symbol.iterator];
    let nexts = 0;
    String.prototype[Symbol.iterator] = function () {
      const it = iter.call(this);
      return { next: () => (nexts++, it.next()), [Symbol.iterator]() { return this; } };
    };
    let out;
    try {
      out = f(big);
    } finally {
      String.prototype[Symbol.iterator] = iter;
    }
    expect(out).toBe(want);
    if (want) expect(nexts).toBeGreaterThan(0); // the spy sees the walk
    expect(nexts).toBeLessThanOrEqual(201);
  });
});

describe("keyward-admin remoteJson (CTO RV5)", () => {
  test.each([
    ["CSI U+009B", { reason: "a\u009b31mb" }, "\u009b", "\\u009b"],
    ["DEL U+007F", { reason: "a\u007fb" }, "\u007f", "\\u007f"],
    ["U+2028", { reason: "a\u2028b" }, "\u2028", "\\u2028"],
    ["U+2029 in a key", { ["k\u2029"]: 1 }, "\u2029", "\\u2029"],
    ["bidi override U+202E", ["a\u202eb"], "\u202e", "\\u202e"],
    ["zero-width U+200B", "a\u200bb", "\u200b", "\\u200b"],
    ["BOM U+FEFF", { v: "\ufeff" }, "\ufeff", "\\ufeff"],
    // RV13: the whole Cc/Cf/Zl/Zp class.
    ["Arabic letter mark U+061C", { reason: "a\u061cb" }, "\u061c", "\\u061c"],
    ["bidi isolate U+2066", { reason: "a\u2066b" }, "\u2066", "\\u2066"],
    ["word joiner U+2060", { reason: "a\u2060b" }, "\u2060", "\\u2060"],
    ["soft hyphen U+00AD", { reason: "a\u00adb" }, "\u00ad", "\\u00ad"],
    ["tag U+E0041 (astral): an escaped surrogate pair", { reason: "a\udb40\udc41b" }, "\udb40\udc41", "\\udb40\\udc41"],
  ])("%s is written as an escape and JSON.parse gives the original value", (_, v, raw, escaped) => {
    for (const indent of [undefined, 2]) {
      const out = remoteJson(v, indent);
      expect(out).toContain(escaped);
      expect(out.includes(raw)).toBe(false);
      // The test's own copy of the RV13 class; indent's newlines are layout, not data.
      expect(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(out.replace(/\n/g, ""))).toBe(false);
      expect(JSON.parse(out)).toEqual(v);
    }
  });

  test("C0 stays JSON's own escape, printable non-ASCII is unchanged, and indent is passed through", () => {
    expect(remoteJson({ a: "\x1b[2K" })).toBe('{"a":"\\u001b[2K"}');
    expect(remoteJson({ a: "caf\u00e9 \u00a0 \ud83d\ude00" })).toBe(JSON.stringify({ a: "caf\u00e9 \u00a0 \ud83d\ude00" }));
    expect(remoteJson({ a: 1 }, 2)).toBe('{\n  "a": 1\n}');
    expect(remoteJson({ a: "x\ny" }, 2)).toBe('{\n  "a": "x\\ny"\n}'); // a newline in data is JSON's escape
    expect(remoteJson(null)).toBe("null");
  });
});

describe("keyward-admin safety", () => {
  test("refuses non-https URLs", () => {
    expect(() => assertHttps("http://keyward.soleur.ai")).toThrow(AdminError);
    expect(() => assertHttps("not a url")).toThrow(AdminError);
    expect(assertHttps("https://keyward.soleur.ai/x")).toBe("https://keyward.soleur.ai");
  });

  test("a refused URL is echoed as scheme and host only, never user:pass (preflight prints reasons to stdout)", () => {
    for (const [url, shown] of [
      ["http://u:secret@keyward.invalid/p?q=secret", "http://keyward.invalid"],
      ["ftp://u:secret@keyward.invalid:2121/", "ftp://keyward.invalid:2121"],
    ]) {
      let err;
      try {
        assertHttps(url);
      } catch (e) {
        err = e;
      }
      expect(err.message).toBe(`refusing non-https URL ${shown}`);
      expect(err.message).not.toContain("secret");
    }
    expect(() => assertHttps("//u:secret@keyward.invalid")).toThrow("not a URL (the value is not shown)");
    for (const env of [{ KEYWARD_URL: "http://u:secret@keyward.invalid" }, { KEYWARD_URL: "//u:secret@keyward.invalid" }]) {
      let err;
      try {
        assertOriginPinned(env);
      } catch (e) {
        err = e;
      }
      expect(err).toBeInstanceOf(AdminError);
      expect(err.message).not.toContain("secret");
    }
  });

  test("refuses key files readable by group or others, and symlinks", () => {
    const p = join(dir, "k");
    writeFileSync(p, "secret", { mode: 0o600 });
    expect(readSecretFile(p)).toBe("secret");
    const link = join(dir, "link");
    symlinkSync(p, link);
    expect(() => readSecretFile(link)).toThrow(/symlink/);
    for (const mode of [0o640, 0o604, 0o644]) {
      chmodSync(p, mode);
      expect(() => readSecretFile(p)).toThrow(/readable by group or others/);
    }
    expect(() => readSecretFile(join(dir, "missing"))).toThrow(/missing/);
    expect(() => readSecretFile(dir)).toThrow(/not a regular file/);
  });

  test("deploy refuses while ADMIN_KEYS are null or identical", () => {
    expect(adminKeysCommitted({ full: null, lock: null })).toBe(false);
    expect(adminKeysCommitted({ full: "a", lock: "a" })).toBe(false);
    expect(adminKeysCommitted({ full: "a", lock: "b" })).toBe(true);
  });

  test("parseArgs accepts each command's own flags", () => {
    expect(parseArgs(["lock", "--lock-key", "--reason", "drill"])).toEqual({ cmd: "lock", flags: { "lock-key": true, reason: "drill" } });
    expect(parseArgs(["window", "--label", "prd", "--minutes", "10", "--pin-ipv4", IP, "--expect-kek", "--discard-unacked-recovery"]).flags).toEqual({
      label: "prd",
      minutes: "10",
      "pin-ipv4": IP,
      "expect-kek": true,
      "discard-unacked-recovery": true,
    });
    expect(parseArgs(["--help"]).cmd).toBe("help");
  });

  test.each([
    [["lock", "stray"], /unexpected argument/],
    [["frobnicate"], /unknown command/],
    [[], /unknown command/],
    [["window", "--label", "prd", "--expect-kekk"], /unknown flag --expect-kekk/],
    [["status", "--label", "prd"], /unknown flag --label/],
    [["lock", "--lock-key", "--lock-key"], /given twice/],
    [["window", "--label", "prd", "--label", "rehearsal"], /given twice/],
    [["deploy", "--minter-token-file"], /needs a value/],
    [["lock", "--reason", "--lock-key"], /needs a value/],
    [["lock", "--lock-key", "yes"], /unexpected argument: yes/],
    [["window", "--label", "prd", "--no-pin", "--pin-ipv4", IP], /not both/],
    [["window", "--label=prd"], /unknown flag/],
  ])("parseArgs refuses %j", (argv, re) => {
    expect(() => parseArgs(argv)).toThrow(re);
    expect(() => parseArgs(argv)).toThrow(UsageError);
  });

  test("windowBody validates before anything is signed", () => {
    expect(() => windowBody({ "pin-ipv4": IP })).toThrow(/--label is required/);
    expect(() => windowBody({ label: "prd" })).toThrow(/--pin-ipv4/);
    expect(() => windowBody({ label: "prd", "pin-ipv4": IP, minutes: "31" })).toThrow(/1..30/);
    expect(windowBody({ label: "rehearsal", "no-pin": true }, 1000)).toEqual({
      label: "rehearsal",
      expect_kek: false,
      pinned_ipv4: null,
      discard_unacked_recovery: false,
      window_not_after: 1000 + 15 * 60,
    });
  });

  test("ttyLine fails closed without a terminal and reads one line otherwise", async () => {
    await expect(ttyLine("", join(dir, "no-such-tty"))).rejects.toThrow(/no terminal/);
    const f = join(dir, "answer");
    writeFileSync(f, "deploy keyward\nsecond line\n");
    expect(await ttyLine("", f)).toBe("deploy keyward");
  });
});

describe("keyward-admin exit codes", () => {
  test("a keyward refusal is one JSON line and exit 3; other HTTP errors exit 1", async () => {
    const r = new Response(JSON.stringify({ error: "refused", reason: "locked" }), { status: 423 });
    let err;
    await readResponse("/v1/admin/window", r).catch((e) => (err = e));
    expect(err).toBeInstanceOf(AdminRefusal);
    expect(JSON.parse(err.json())).toEqual({ error: "refused", status: 423, reason: "locked" });
    expect(exitCodeFor(err)).toBe(3);
    let other;
    await readResponse("/v1/admin/window", new Response("bad gateway", { status: 502 })).catch((e) => (other = e));
    expect(other).toBeInstanceOf(AdminError);
    expect(other).not.toBeInstanceOf(AdminRefusal);
    expect(exitCodeFor(other)).toBe(1);
    expect(exitCodeFor(new TypeError("fetch failed"))).toBe(1);
    expect(exitCodeFor(new UsageError("x"))).toBe(64);
    expect(await readResponse("/x", new Response('{"ok":1}', { status: 200 }))).toEqual({ ok: 1 });
  });

  test("A3: formatFatal is what the CLI prints for a thrown error: a refusal's JSON line, with withRotationHint's hint on the next line only when set", () => {
    const r = new AdminRefusal(401, "signature");
    expect(formatFatal(r)).toBe(JSON401);
    r.hint = HINT;
    expect(formatFatal(r)).toBe(`${JSON401}\nkeyward-admin: ${HINT}`);
    expect(formatFatal(new UsageError("unknown command: x"))).toBe(`keyward-admin: unknown command: x\n\n${HELP}`);
    expect(formatFatal(new AdminError("missing: /k"))).toBe("keyward-admin: missing: /k");
    const t = new TypeError("boom");
    expect(formatFatal(t)).toBe(`keyward-admin: ${t.stack}`);
  });

  test("--help documents exit codes, the agent-safe command and the attended gates", () => {
    for (const s of ["0   done", "1   error", "2   preflight only: could not measure", "3   keyward refused", "64  bad command line", "Agent-safe: lock --lock-key", "and preflight (it reads no keyward key or token file;", '"arm"', "--discard-unacked-recovery", "base64"]) {
      expect(HELP).toContain(s);
    }
  });

  test("--help never calls status agent-safe: it signs with admin-full.key (D3)", () => {
    const statusLine = HELP.split("\n").findIndex((l) => /^\s+status\s/.test(l));
    expect(HELP.split("\n").slice(statusLine, statusLine + 2).join(" ")).toMatch(/operator-only/);
    const safe = HELP.slice(HELP.indexOf("Agent-safe"));
    expect(firstSentence(safe)).not.toMatch(/status/);
    expect(firstSentence(safe)).toMatch(/as the caller\)$/); // the whole sentence, past "admin-lock.key"
    expect(safe).toMatch(/operator-only \(ADR-341 D3\): status too/);
    // F20: the check can fail: "status" injected after the dot in admin-lock.key is caught,
    // where the old split(".")[0] cut the sentence at that dot and missed it.
    const injected = safe.replace("and preflight (", "and status, and preflight (");
    expect(injected).not.toBe(safe);
    expect(firstSentence(injected)).toMatch(/status/);
    expect(injected.split(".")[0]).not.toMatch(/status/);
  });

  test("--help: rotate-admin-keys needs a typed answer only without --promote (F24)", () => {
    expect(HELP).toMatch(/\(window, arm, ack-recovery, reset-label, deploy, and rotate-admin-keys without --promote\) needs a\s+typed answer/);
    expect(HELP).toMatch(/attended; --promote asks nothing/);
  });

  test("PROMOTE_CMD is a command line parseArgs accepts, and every printed --promote step uses it (F43)", () => {
    // E12: a whole command line, like the "keyward-admin smoke" next to it in every message.
    const [bin, ...argv] = PROMOTE_CMD.split(" ");
    expect(bin).toBe("keyward-admin");
    expect(parseArgs(argv)).toEqual({ cmd: "rotate-admin-keys", flags: { promote: true } });
    expect(HELP).toContain(`run ${PROMOTE_CMD}`);
    // G2: the literal appears once in the CLI's code, in PROMOTE_CMD itself; every message
    // interpolates it. Comments are stripped first (a // after "https:" is not one).
    const src = readFileSync(join(import.meta.dir, "../../bin/keyward-admin.ts"), "utf8")
      .replace(/\/\*[^]*?\*\//g, "")
      .replace(/(^|[^:])\/\/.*$/gm, "$1");
    expect(src.split(PROMOTE_CMD).length - 1).toBe(1);
    expect(src).toContain(`export const PROMOTE_CMD = "${PROMOTE_CMD}";`);
    // K22: nor is the flag spelled out by hand ("re-run with --promote"): outside PROMOTE_CMD's
    // definition and HELP's text, no "--promote" occurs in the code.
    const h0 = src.indexOf("export const HELP = `");
    const h1 = src.indexOf("`;", h0);
    expect(h0).toBeGreaterThan(-1);
    expect(src.slice(h0, h1)).toContain("--promote"); // HELP is what was cut out
    expect((src.slice(0, h0) + src.slice(h1)).split("--promote").length - 1).toBe(1);
    // X6: the README quotes the message as the CLI prints it, the whole command line.
    const readme = readFileSync(join(import.meta.dir, "../../README.md"), "utf8");
    expect(readme).toContain(`\`applied, but … run ${PROMOTE_CMD}\``);
    expect(readme).not.toMatch(/`[^`\n]*run rotate-admin-keys --promote[^`\n]*`/);
  });
});

describe("keyward-admin deploy checks", () => {
  const keyward = (actions, before, after, after_unknown = {}) => ({
    resource_changes: [{ address: "cloudflare_workers_script.keyward", type: "cloudflare_workers_script", change: { actions, before, after, after_unknown } }],
  });
  const MIG = { new_tag: "v1", new_sqlite_classes: ["KeywardDO"] };

  test("planRefusal refuses deleting, replacing, forgetting or re-migrating the script", () => {
    expect(planRefusal(keyward(["delete"], { migrations: MIG }, null))).toMatch(/delete/);
    expect(planRefusal(keyward(["delete", "create"], { migrations: MIG }, { migrations: MIG }))).toMatch(/delete\+create/);
    expect(planRefusal(keyward(["create", "delete"], { migrations: MIG }, { migrations: MIG }))).toMatch(/create\+delete/);
    expect(planRefusal(keyward(["forget"], { migrations: MIG }, null))).toMatch(/forget/);
    expect(planRefusal(keyward(["update"], { migrations: MIG }, { migrations: { ...MIG, deleted_classes: ["KeywardDO"] } }))).toMatch(/migrations/);
    expect(planRefusal(keyward(["update"], { migrations: MIG }, { migrations: { new_tag: "v2", new_sqlite_classes: ["KeywardDO"] } }))).toMatch(/migrations/);
    expect(planRefusal(keyward(["update"], { migrations: MIG }, {}, { migrations: true }))).toMatch(/unknown/);
    expect(planRefusal({ resource_changes: [] })).toMatch(/does not mention/);
    expect(planRefusal({})).toMatch(/cannot be checked/);
  });

  test("planRefusal allows the first create and code updates with the same migrations", () => {
    expect(planRefusal(keyward(["create"], null, { migrations: MIG }))).toBeNull();
    const reordered = { new_sqlite_classes: ["KeywardDO"], new_tag: "v1" };
    expect(planRefusal(keyward(["update"], { migrations: MIG, content_sha256: "a" }, { migrations: reordered, content_sha256: "b" }))).toBeNull();
    expect(planRefusal(keyward(["no-op"], { migrations: MIG }, { migrations: MIG }))).toBeNull();
  });

  test("tfvarsFiles finds every file terraform would auto-load", () => {
    expect(tfvarsFiles(["main.tf", "terraform.tfvars", "x.auto.tfvars", "y.tfvars.json", "z.auto.tfvars.json", "README.md", ".terraform.lock.hcl"])).toEqual([
      "terraform.tfvars",
      "x.auto.tfvars",
      "y.tfvars.json",
      "z.auto.tfvars.json",
    ]);
  });

  test("planRefusal reads after_unknown leaf by leaf: only a true leaf is unknown", () => {
    const known = { new_tag: false, new_sqlite_classes: [false] };
    expect(planRefusal(keyward(["update"], { migrations: MIG }, { migrations: MIG }, { migrations: known }))).toBeNull();
    expect(planRefusal(keyward(["create"], null, { migrations: MIG }, { migrations: known, id: true }))).toBeNull();
    expect(planRefusal(keyward(["update"], { migrations: MIG }, { migrations: MIG }, { migrations: { new_tag: false, new_sqlite_classes: [true] } }))).toMatch(/unknown/);
    expect(planRefusal(keyward(["update"], { migrations: MIG }, { migrations: MIG }, { migrations: { steps: [{ new_tag: true }] } }))).toMatch(/unknown/);
    expect(planRefusal(keyward(["create"], null, { migrations: MIG }, { migrations: { new_tag: true } }))).toMatch(/unknown/);
    expect(planRefusal(keyward(["create"], null, { migrations: MIG }, true))).toMatch(/unknown/);
  });

  test("planRefusal: a create must carry exactly the first migrations", () => {
    const tfShape = { ...MIG, old_tag: null, new_classes: null, deleted_classes: null, renamed_classes: null, transferred_classes: null, steps: null };
    expect(planRefusal(keyward(["create"], null, { migrations: tfShape }))).toBeNull(); // null = unset in plan JSON
    for (const m of [
      { ...MIG, deleted_classes: ["KeywardDO"] },
      { ...MIG, old_tag: "v0" },
      { ...MIG, new_classes: ["KeywardDO"] },
      { new_tag: "v2", new_sqlite_classes: ["KeywardDO"] },
      { new_tag: "v1", new_sqlite_classes: ["KeywardDO", "Other"] },
      { new_tag: "v1", new_classes: ["KeywardDO"] },
      { new_tag: "v1" },
      {},
    ]) {
      expect(planRefusal(keyward(["create"], null, { migrations: m }))).toMatch(/creates .* not exactly/);
    }
    expect(planRefusal(keyward(["create"], null, {}))).toMatch(/not exactly/);
    expect(planRefusal(keyward(["create"], null, null))).toMatch(/not exactly/);
  });

  test("FIRST_MIGRATIONS is what infra/worker.tf declares", () => {
    const tf = readFileSync(join(import.meta.dir, "../../infra/worker.tf"), "utf8");
    const block = tf.match(/migrations = \{([^}]*)\}/)?.[1] ?? "";
    expect(block.replace(/\s+/g, " ").trim()).toBe(`new_tag = "${FIRST_MIGRATIONS.new_tag}" new_sqlite_classes = ${JSON.stringify(FIRST_MIGRATIONS.new_sqlite_classes)}`);
  });

  test("keygen accepts only a post-quantum age recipient", () => {
    // The regex is the fail-closed guard: whatever age-keygen produced, keygen links no
    // key files unless the recipient is post-quantum.
    // Synthetic recipients: hybrid ML-KEM-768 + X25519 is "age1pq1" + 1952 bech32 chars.
    expect(AGE_RECIPIENT_RE.test(`age1pq1${"q".repeat(1952)}`)).toBe(true);
    expect(AGE_RECIPIENT_RE.test(`age1pq1${"q".repeat(1951)}`)).toBe(false);
    expect(AGE_RECIPIENT_RE.test(`age1${"q".repeat(58)}`)).toBe(false); // classic X25519
    expect(AGE_RECIPIENT_RE.test(`age1pq1${"b".repeat(1952)}`)).toBe(false); // b is not bech32
  });

  test("keygen's sweep removes only stale .keygen-* temp dirs", () => {
    const home = join(dir, "home");
    expect(sweepKeygenTemps(home)).toEqual([]); // no home yet
    mkdirSync(join(home, ".keygen-AbC123"), { recursive: true });
    writeFileSync(join(home, ".keygen-AbC123", "admin-full.key"), "x", { mode: 0o600 });
    ageTemp(join(home, ".keygen-AbC123"));
    writeFileSync(join(home, "admin-lock.key"), "keep", { mode: 0o600 });
    writeFileSync(join(home, "keygen-notes"), "keep");
    expect(sweepKeygenTemps(home)).toEqual([".keygen-AbC123"]);
    expect(existsSync(join(home, ".keygen-AbC123"))).toBe(false);
    expect(existsSync(join(home, "admin-lock.key"))).toBe(true);
    expect(existsSync(join(home, "keygen-notes"))).toBe(true);
  });

  test("E1: a .keygen-* younger than KEYGEN_TEMP_MIN_AGE_MS (a run still going in this home) is kept; at that age it goes", () => {
    const home = join(dir, "home-e1");
    const young = join(home, ".keygen-young1");
    mkdirSync(young, { recursive: true });
    writeFileSync(join(young, "admin-full.key"), "x", { mode: 0o600 });
    const mtime = statSync(young).mtimeMs;
    expect(sweepKeygenTemps(home, mtime + KEYGEN_TEMP_MIN_AGE_MS - 1000)).toEqual([]);
    expect(existsSync(young)).toBe(true);
    expect(sweepKeygenTemps(home, mtime + KEYGEN_TEMP_MIN_AGE_MS)).toEqual([".keygen-young1"]);
    expect(existsSync(young)).toBe(false);
    expect(KEYGEN_TEMP_MIN_AGE_MS).toBe(60000);
  });

  // As uid 0 the mode bits do not stop lstat, so the EACCES this needs cannot happen.
  test.skipIf(process.getuid?.() === 0)("K9: only ENOENT (an entry gone already) is skipped; any other lstat error is rethrown, never read as 'not stale'", () => {
    const home = join(dir, "home-k9");
    mkdirSync(join(home, ".keygen-k9"), { recursive: true });
    ageTemp(join(home, ".keygen-k9"));
    chmodSync(home, 0o600); // readable, not searchable: readdir works, lstat of an entry is EACCES
    try {
      expect(() => sweepKeygenTemps(home)).toThrow(/EACCES/);
    } finally {
      chmodSync(home, 0o700);
    }
    expect(sweepKeygenTemps(home)).toEqual([".keygen-k9"]); // control: searchable again, it goes
  });

  test("the watcher trigger event is the one the cron function listens on and the README names", () => {
    const fn = readFileSync(join(import.meta.dir, "../../../web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts"), "utf8");
    const events = [...fn.matchAll(/triggers:[^\n]*\{\s*event:\s*"([^"]+)"\s*\}/g)].map((m) => m[1]);
    expect(events).toEqual([WATCH_TRIGGER_EVENT]);
    expect(readFileSync(join(import.meta.dir, "../../README.md"), "utf8")).toContain(`--event ${WATCH_TRIGGER_EVENT}`);
  });

  test("gitEnv drops inherited GIT_* redirections", () => {
    expect(gitEnv({ PATH: "/bin", HOME: "/h", GIT_DIR: "/evil", GIT_WORK_TREE: "/evil", GIT_INDEX_FILE: "/i", X: undefined })).toEqual({ PATH: "/bin", HOME: "/h" });
  });
});


// --- admin key rotation: shared helpers (B5, CTO F3a, H9) -----------------------------------
// Every rotation test makes its own home under the test's mkdtemp dir and generates its
// keys there; nothing here reads $KEYWARD_HOME or ~/.config/keyward.
let homeSeq = 0;
function keyHome() {
  const h = join(dir, `home-${++homeSeq}`);
  mkdirSync(h, { mode: 0o700 });
  chmodSync(h, 0o700);
  return h;
}
const putKey = (path, pair) => writeFileSync(path, `${pair.privB64}\n`, { mode: 0o600 });
// A .keygen-* temp dir left by a run that died: its mtime is set two minutes back (E1).
const ageTemp = (p) => utimesSync(p, new Date(Date.now() - 120000), new Date(Date.now() - 120000));
const NAME = { full: "admin-full.key", lock: "admin-lock.key" };

describe("keyward-admin classifyKey (CTO F3a, PR4)", () => {
  // committed: the pair ADMIN_KEYS.full holds; other: a pair it does not.
  async function table() {
    const committed = await newKeyPair();
    const other = await newKeyPair();
    const lock = await newKeyPair();
    ADMIN_KEYS.full = committed.pubB64;
    ADMIN_KEYS.lock = lock.pubB64;
    return { committed, other };
  }
  // layout: cur/new/old each "C" (committed), "O" (other), "=cur" (a link to cur) or absent.
  const lay = (home, k, l) => {
    const p = (sfx) => join(home, `${NAME.full}${sfx}`);
    if (l.cur) putKey(p(""), l.cur === "C" ? k.committed : k.other);
    for (const [sfx, v] of [[".new", l.new], [".old", l.old]]) {
      if (v === "=cur") linkSync(p(""), p(sfx));
      else if (v) putKey(p(sfx), v === "C" ? k.committed : k.other);
    }
  };
  test.each([
    ["nothing", {}, "absent", false],
    ["current, committed", { cur: "C" }, "idle", true],
    ["current, not committed", { cur: "O" }, "idle", false],
    ["current + .new (committed)", { cur: "O", new: "C" }, "pending", true],
    ["current + .new (not committed)", { cur: "C", new: "O" }, "pending", false],
    ["no current + .new (lost key)", { new: "C" }, "pending", true],
    ["current = .old (same inode) + .new: resume", { cur: "O", old: "=cur", new: "C" }, "resume", true],
    ["current + unrelated .old + .new", { cur: "O", old: "O", new: "C" }, "invalid", false],
    ["current and .new the same inode", { cur: "C", new: "=cur" }, "invalid", false],
    ["current (new content) + .old: done", { cur: "C", old: "O" }, "done", true],
    ["current (not committed) + .old", { cur: "O", old: "O" }, "done", false],
    ["current = .old, no .new", { cur: "C", old: "=cur" }, "invalid", false],
    ["only .old", { old: "O" }, "invalid", false],
    [".new + .old, no current", { new: "C", old: "O" }, "invalid", false],
  ])("%s", async (_, l, state, verifies) => {
    const k = await table();
    const home = keyHome();
    lay(home, k, l);
    const c = await classifyKey(home, "full");
    expect([c.state, c.verifies]).toEqual([state, verifies]);
    if (state === "invalid") expect(c.reason).toMatch(/admin-full\.key/);
    // K16 (E13): the same-file repair names the entry the rotated key was stored under.
    if (l.new === "=cur") expect(c.reason).toContain("restore " + join(home, "admin-full.key.new") + " from the password-manager entry the rotated key was stored under (keyward/admin-full.key.new; keyward/admin-full.key once a rotation's step 6 renamed it)");
  });

  test("a symlink or a directory in place of a key file is invalid", async () => {
    const k = await table();
    const home = keyHome();
    putKey(join(dir, "elsewhere.key"), k.committed);
    symlinkSync(join(dir, "elsewhere.key"), join(home, NAME.full));
    expect((await classifyKey(home, "full")).state).toBe("invalid");
    const h2 = keyHome();
    mkdirSync(join(h2, `${NAME.full}.new`));
    expect((await classifyKey(h2, "full")).state).toBe("invalid");
  });

  test("the lock role reads admin-lock.key* and verifies against ADMIN_KEYS.lock", async () => {
    const lock = await newKeyPair();
    ADMIN_KEYS.lock = lock.pubB64;
    const home = keyHome();
    putKey(join(home, `${NAME.lock}.new`), lock);
    expect(await classifyKey(home, "lock")).toMatchObject({ state: "pending", verifies: true });
    expect((await classifyKey(home, "full")).state).toBe("absent");
  });
});

describe("keyward-admin key home and owner checks (CTO H9)", () => {
  const me = process.getuid();

  test("a 0700 own home passes; 0755, a symlink, a file, a missing home and a foreign owner refuse with the repair", () => {
    const home = keyHome();
    expect(() => assertKeywardHome(home)).not.toThrow();
    chmodSync(home, 0o755);
    expect(() => assertKeywardHome(home)).toThrow(new RegExp(`chmod 700 ${home.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}`));
    chmodSync(home, 0o700);
    expect(() => assertKeywardHome(home, me + 1)).toThrow(/is owned by uid/);
    const link = join(dir, "home-link");
    symlinkSync(home, link);
    expect(() => assertKeywardHome(link)).toThrow(/symlink/);
    writeFileSync(join(dir, "home-file"), "");
    expect(() => assertKeywardHome(join(dir, "home-file"))).toThrow(/not a directory/);
    expect(() => assertKeywardHome(join(dir, "no-such-home"))).toThrow(/^missing: /);
  });

  test("loadPrivateKey and classifyKey refuse a key in a 0755 home before reading it", async () => {
    const pair = await newKeyPair();
    ADMIN_KEYS.full = pair.pubB64;
    const home = keyHome();
    putKey(join(home, NAME.full), pair);
    expect(await loadPrivateKey(join(home, NAME.full))).toBeDefined();
    chmodSync(home, 0o755);
    await expect(loadPrivateKey(join(home, NAME.full))).rejects.toThrow(/readable by group or others .*chmod 700/);
    await expect(classifyKey(home, "full")).rejects.toThrow(/chmod 700/);
    // The classifier checks the home itself, even when no key file exists to load.
    const empty = keyHome();
    chmodSync(empty, 0o755);
    await expect(classifyKey(empty, "lock")).rejects.toThrow(/chmod 700/);
  });

  test("F30: a missing home names keygen and KEYWARD_HOME; any other lstat error is 'cannot stat', never 'missing'", () => {
    expect(() => assertKeywardHome(join(dir, "no-such-home"))).toThrow(new RegExp(`^missing: ${join(dir, "no-such-home").replace(/[.*+?^${}()|[\]\\]/g, "\\$&")} \\(set KEYWARD_HOME to the directory that holds the admin keys; run keygen only for a first-time setup\\)$`));
    writeFileSync(join(dir, "a-file"), "");
    let e;
    try {
      assertKeywardHome(join(dir, "a-file", "home")); // ENOTDIR: a path component is a file
    } catch (x) {
      e = x;
    }
    expect(e).toBeInstanceOf(AdminError);
    expect(e.message).toMatch(/^cannot stat \S+a-file\/home: ENOTDIR/);
    expect(e.message).not.toMatch(/missing/);
  });

  test("F31: verifiesCommitted is false only for a file that is not a key; a file it cannot read throws", async () => {
    const pair = await newKeyPair();
    ADMIN_KEYS.full = pair.pubB64;
    const home = keyHome();
    putKey(join(home, NAME.full), pair);
    expect(await verifiesCommitted(join(home, NAME.full), "full")).toBe(true);
    expect(await verifiesCommitted(join(home, NAME.full), "lock")).toBe(false);
    writeFileSync(join(home, "garbage"), "not a key\n", { mode: 0o600 });
    expect(await verifiesCommitted(join(home, "garbage"), "full")).toBe(false);
    chmodSync(join(home, NAME.full), 0o644);
    await expect(verifiesCommitted(join(home, NAME.full), "full")).rejects.toThrow(/readable by group or others/);
    await expect(verifiesCommitted(join(home, "absent"), "full")).rejects.toThrow(/^missing: /);
  });

  // F32: writeKeyFile also fsyncs the data before its caller links the file in. That is
  // accepted as unobservable here: no test can tell an fsynced write from one in the page
  // cache without a crash; this test pins only the mode and the O_EXCL refusal.
  test("F32: writeKeyFile creates mode 0600 under umask 0 and refuses an existing file (wx)", () => {
    const home = keyHome();
    const prev = process.umask(0);
    try {
      writeKeyFile(join(home, "k"), "synthetic\n");
    } finally {
      process.umask(prev);
    }
    expect(statSync(join(home, "k")).mode & 0o777).toBe(0o600);
    expect(readFileSync(join(home, "k"), "utf8")).toBe("synthetic\n");
    expect(() => writeKeyFile(join(home, "k"), "other\n")).toThrow(/EEXIST/);
    expect(readFileSync(join(home, "k"), "utf8")).toBe("synthetic\n");
  });

  test("F1: only ENOENT is 'missing' (a repair only when the caller names one: K5); any other open error is 'cannot open <path> (<errno>)'", () => {
    const absent = join(dir, "absent.key");
    expect(() => readSecretFile(absent)).toThrow(new RegExp(`^missing: ${absent.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}$`));
    expect(() => readSecretFile(absent, undefined, "synthetic repair")).toThrow(/^missing: \S+absent\.key \(synthetic repair\)$/);
    writeFileSync(join(dir, "a-file"), "");
    const under = join(dir, "a-file", "k"); // ENOTDIR: the file exists in no sense, yet it is not ENOENT
    let e;
    try {
      readSecretFile(under);
    } catch (x) {
      e = x;
    }
    expect(e).toBeInstanceOf(AdminError);
    expect(e.message).toBe(`cannot open ${under} (ENOTDIR)`);
  });

  test("readSecretFile refuses a file another user owns (uid injected: a test cannot chown)", () => {
    const p = join(dir, "owned");
    writeFileSync(p, "synthetic", { mode: 0o600 });
    expect(readSecretFile(p)).toBe("synthetic");
    expect(() => readSecretFile(p, me + 1)).toThrow(/is owned by uid/);
  });
});

describe("keyward-admin rotate-admin-keys (B5, CTO F3b, G2)", () => {
  // ask answers the typed prompt; out is stdout (the config.js lines), err stderr.
  async function rotate(home, answer = "stored") {
    const out = [];
    const err = [];
    const asked = [];
    let e;
    let res;
    try {
      res = await rotateCore({ home, ask: async (q) => (asked.push(q), answer), out: (x) => out.push(x), err: (x) => err.push(x) });
    } catch (x) {
      e = x;
    }
    return { e, res, out: out.join("\n"), err: err.join(""), asked };
  }
  const printed = (out) => ({ full: out.match(/^ {2}full: "([^"]+)",$/m)?.[1], lock: out.match(/^ {2}lock: "([^"]+)",$/m)?.[1] });
  const signs = async (privPath, pubB64) => {
    const k = await loadPrivateKey(privPath);
    const sig = b64(new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, k, new TextEncoder().encode("rotation-test"))));
    return verifySignature(pubB64, sig, "rotation-test");
  };
  const withUmask = async (m, fn) => {
    const prev = process.umask(m);
    try {
      return await fn();
    } finally {
      process.umask(prev);
    }
  };

  test("writes the .new pair 0600 into a 0700 home, then prints keys that verify the .new signatures (umask 022)", async () => {
    const home = join(dir, "fresh-home"); // not yet created
    const r = await withUmask(0o022, () => rotate(home));
    expect(r.e).toBeUndefined();
    expect(statSync(home).mode & 0o777).toBe(0o700);
    for (const n of ["admin-full.key.new", "admin-lock.key.new"]) expect(statSync(join(home, n)).mode & 0o777).toBe(0o600);
    expect(readdirSync(home).sort()).toEqual(["admin-full.key.new", "admin-lock.key.new"]); // no current, no temp dir
    expect(r.asked).toEqual(['Type "stored" once both .new files are in the password manager: ']);
    const keys = printed(r.out);
    expect(keys).toEqual(r.res);
    expect(await signs(join(home, "admin-full.key.new"), keys.full)).toBe(true);
    expect(await signs(join(home, "admin-lock.key.new"), keys.lock)).toBe(true);
    expect(await signs(join(home, "admin-full.key.new"), keys.lock)).toBe(false);
    expect(r.err).toMatch(/password manager/);
    // F26: the resolved paths, single-quoted, never a literal $KEYWARD_HOME.
    expect(r.err).toContain(`pass show keyward/admin-full.key.new | cmp - '${join(home, "admin-full.key.new")}'`);
    expect(r.err).toContain(`pass show keyward/admin-lock.key.new | cmp - '${join(home, "admin-lock.key.new")}'`);
    expect(r.err).not.toContain("$KEYWARD_HOME");
    // F44: both next steps, each on its own.
    expect(r.out).toMatch(/Then merge the PR and run deploy at once/);
    // K13 (E13): the resume step covers an interrupted or unseen rotation deploy too.
    expect(r.out.replace(/\s+/g, " ")).toContain(`run ${PROMOTE_CMD}", run exactly that, then smoke; do the same after a rotation deploy that was interrupted or whose output you did not see.`);
    expect(r.out).toContain(`run ${PROMOTE_CMD}", run exactly that, then smoke`);
  });

  test("derivePublicKey (JWK re-import, exportKey spki) equals the generated SPKI", async () => {
    const pair = await newKeyPair();
    const home = keyHome();
    putKey(join(home, "k"), pair);
    expect(await derivePublicKey(join(home, "k"))).toBe(pair.pubB64);
  });

  test("no 'stored' answer: exit 1, no public key printed, the .new files stay", async () => {
    const home = keyHome();
    const r = await rotate(home, "yes");
    expect(r.e).toBeInstanceOf(AdminError);
    expect(exitCodeFor(r.e)).toBe(1);
    expect(r.e.message).toMatch(/no public key printed/);
    expect(r.out).toBe("");
    expect(existsSync(join(home, "admin-full.key.new"))).toBe(true);
    expect(existsSync(join(home, "admin-lock.key.new"))).toBe(true);
  });

  test("a re-run with both .new files regenerates nothing and prints the same keys", async () => {
    const home = keyHome();
    const first = await rotate(home, "no");
    const before = ["admin-full.key.new", "admin-lock.key.new"].map((n) => readFileSync(join(home, n), "utf8"));
    const again = await rotate(home);
    expect(again.e).toBeUndefined();
    expect(["admin-full.key.new", "admin-lock.key.new"].map((n) => readFileSync(join(home, n), "utf8"))).toEqual(before);
    const third = await rotate(home);
    expect(printed(third.out)).toEqual(printed(again.out));
    expect(first.out).toBe("");
  });

  test("the current keys are neither needed nor touched", async () => {
    const home = keyHome();
    const cur = await newKeyPair();
    putKey(join(home, "admin-full.key"), cur);
    const before = readFileSync(join(home, "admin-full.key"), "utf8");
    expect((await rotate(home)).e).toBeUndefined();
    expect(readFileSync(join(home, "admin-full.key"), "utf8")).toBe(before);
  });

  // CTO RV8: rotate classifies both keys with classifyKey. O: the current (old) pair,
  // N: the rotated pair, X: an unrelated pair, "=cur": a hard link to the current file.
  async function rv8Home(layout, commit) {
    const pairs = {};
    for (const n of ["O", "N", "X"]) pairs[n] = { full: await newKeyPair(), lock: await newKeyPair() };
    const home = keyHome();
    for (const r of ["full", "lock"]) {
      const l = layout[r] ?? {};
      const p = (sfx) => join(home, `${NAME[r]}${sfx}`);
      if (l.cur) putKey(p(""), pairs[l.cur][r]);
      for (const [sfx, v] of [[".new", l.new], [".old", l.old]]) {
        if (v === "=cur") linkSync(p(""), p(sfx));
        else if (v) putKey(p(sfx), pairs[v][r]);
      }
    }
    ADMIN_KEYS.full = pairs[commit].full.pubB64;
    ADMIN_KEYS.lock = pairs[commit].lock.pubB64;
    return home;
  }
  const PROMOTE_RE = new RegExp(`^a rotation is in progress \\(.+\\): .*; run ${PROMOTE_CMD} \\(it resumes.*never delete these files$`);
  const DELETES_A_NEW = /delete [^ ,;]*\.key\.new/;
  test.each([
    ["a lost-key rotation interrupted between the keys (full promoted by its rename, lock .new pending)", { full: { cur: "N" }, lock: { new: "N" } }, "N", PROMOTE_RE],
    ["a promote interrupted between the keys (full done, lock pending)", { full: { cur: "N", old: "O" }, lock: { cur: "O", new: "N" } }, "N", PROMOTE_RE],
    ["a promote stopped after its link (resume)", { full: { cur: "O", old: "=cur", new: "N" }, lock: { cur: "O", new: "N" } }, "N", PROMOTE_RE],
    ["a finished promote with its .old files kept (done)", { full: { cur: "N", old: "O" }, lock: { cur: "N", old: "O" } }, "N", PROMOTE_RE],
    ["a stopped promote whose keys match nothing committed (resume)", { full: { cur: "O", old: "=cur", new: "N" }, lock: { cur: "O", new: "N" } }, "X", PROMOTE_RE],
    ["both .new files pending and matching the committed keys (PR merged, not yet deployed)", { full: { cur: "O", new: "N" }, lock: { cur: "O", new: "N" } }, "N", new RegExp(`match the committed ADMIN_KEYS \\(the rotation PR is merged\\): run deploy: it applies and promotes \\(a no-change re-run still promotes\\); never delete these files \\(if a rotation deploy already applied, ${PROMOTE_CMD} finishes it; it refuses \`not deployed yet\` otherwise\\)$`)],
    ["a lone .new that matches the committed key", { full: { cur: "O", new: "N" }, lock: { cur: "O" } }, "N", /^half a key pair: \S+admin-full\.key\.new matches the committed key but \S+admin-lock\.key\.new is missing: restore \S+admin-lock\.key\.new from the password-manager entry holding the key committed in config\.js and re-run$/],
    ["a lone .new that matches nothing committed", { full: { cur: "O", new: "N" }, lock: { cur: "O" } }, "O", /^half a key pair: \S+admin-full\.key\.new exists without \S+admin-lock\.key\.new and does not match the committed key: rolling back\? keep \S+admin-full\.key\.new and write \S+admin-lock\.key\.new too \(README, Rollback\); otherwise, if the rotation PR is merged, update this checkout to origin\/main and re-run; if it is not, delete \S+admin-full\.key\.new and re-run rotate-admin-keys$/],
    ["a .new beside an unrelated .old (classifyKey's reason)", { full: { cur: "O", old: "X", new: "N" }, lock: { cur: "O", new: "N" } }, "N", /admin-full\.key\.old is not the previous \S+admin-full\.key \(an unrelated \.old\)/],
    ["a .new hard-linked to the current file (classifyKey's reason)", { full: { cur: "O", new: "=cur" }, lock: { cur: "O", new: "N" } }, "N", /admin-full\.key and \S+admin-full\.key\.new are the same file/],
    ["a lone .old without its current file (classifyKey's reason)", { lock: { old: "O" } }, "N", /admin-lock\.key\.old exists but neither \S+admin-lock\.key nor \S+admin-lock\.key\.new does: restore/],
  ])("rotate, %s: refused with the RV8 repair; nothing written or removed; never 'delete' a matching .new", async (_, layout, commit, re) => {
    const home = await rv8Home(layout, commit);
    const snap = () => readdirSync(home).sort().map((n) => [n, readFileSync(join(home, n), "utf8")]);
    const before = snap();
    const r = await rotate(home);
    expect(r.e).toBeInstanceOf(AdminError);
    expect(r.e.message).toMatch(re);
    expect([r.out, r.asked]).toEqual(["", []]);
    expect(snap()).toEqual(before);
    const matchingNew = [];
    for (const x of ["full", "lock"]) if (existsSync(join(home, `${NAME[x]}.new`)) && (await classifyKey(home, x)).verifies) matchingNew.push(x);
    if (matchingNew.length) expect(r.e.message).not.toMatch(DELETES_A_NEW);
  });

  // X2: a rollback (README, Rollback) after a promote, one `mv -n` skipped, the rotation PR
  // reverted and merged: the full .old is back as .new (matching the reverted keys), the
  // lock key still holds the refused rotated key beside its .old.
  test("X2: a rollback with one mv -n skipped and the revert merged: rotate, deploy and promote name the skipped move, never --promote or a password-manager restore", async () => {
    const home = await rv8Home({ full: { cur: "N", new: "O" }, lock: { cur: "N", old: "O" } }, "O");
    const lock = join(home, NAME.lock);
    const skipped = `mv -n '${lock}.old' '${lock}.new'`;
    const r = await rotate(home);
    const d = await rotationMode(home).then(() => undefined, (x) => x);
    const p = await promoteCore({ home, env: {}, execArgv: [], signedStatus: async () => { throw new Error("sent"); }, sleep: async () => {}, err: () => {} }).then(() => undefined, (x) => x);
    for (const e of [r.e, d, p]) {
      expect(e).toBeInstanceOf(AdminError);
      expect(e.message).toContain(skipped);
      expect(e.message).not.toContain(PROMOTE_CMD);
      expect(e.message).not.toMatch(/restore them from the password manager/);
    }
    // The named move is the repair: deploy then runs the reverse rotation.
    renameSync(`${lock}.old`, `${lock}.new`);
    expect(await rotationMode(home)).toBe("rotation");
  });

  // X5: rotate refuses while any .old exists, so a lost key's repair names every .old.
  test.each([
    ["the other key idle", { full: { new: "N", old: "O" }, lock: { cur: "N" } }, ["full"]],
    ["the other key's .old kept too", { full: { new: "N", old: "O" }, lock: { cur: "N", old: "O" } }, ["full", "lock"]],
  ])("X5, E1e: an .old and a .new without the current file, %s: the lost-key repair names every .old in the home", async (_, layout, roles) => {
    const home = await rv8Home(layout, "N");
    const olds = roles.map((r) => join(home, `${NAME[r]}.old`));
    const cur = join(home, NAME.full);
    const c = await classifyKey(home, "full");
    expect(c.state).toBe("invalid");
    expect(c.reason).toBe(
      `${olds[0]} exists but ${cur} does not: restore ${cur} from the password manager; if the key is lost, store ${olds.join(" and ")} ${olds.length > 1 ? "each " : ""}under its own password-manager entry, delete ${olds.length > 1 ? "them" : "it"}, then run rotate-admin-keys`,
    );
  });

  test("rotate, both .new pending but not matching the committed keys (PR not merged): re-prints, generates nothing", async () => {
    const home = await rv8Home({ full: { cur: "O", new: "N" }, lock: { cur: "O", new: "N" } }, "O");
    const r = await rotate(home);
    expect(r.e).toBeUndefined();
    expect(r.err).toMatch(/already exist: nothing generated/);
  });

  test("a 0755 home refuses before anything is written", async () => {
    const home = keyHome();
    chmodSync(home, 0o755);
    expect((await rotate(home)).e?.message).toMatch(/chmod 700/);
    expect(readdirSync(home)).toEqual([]);
  });

  test("age-identity.txt is never opened: a FIFO there does not block the rotation (subprocess, hard timeout)", () => {
    const home = keyHome();
    const fifo = join(home, "age-identity.txt");
    expect(spawnSync("mkfifo", [fifo]).status).toBe(0);
    const cli = join(import.meta.dir, "../../bin/keyward-admin.ts");
    const code = `import { rotateCore } from ${JSON.stringify(cli)}; const r = await rotateCore({ home: ${JSON.stringify(home)}, ask: async () => "stored", out: () => {}, err: () => {} }); console.log(r.full ? "rotated" : "no");`;
    const r = spawnResult(spawnSync(process.execPath, ["-e", code], { cwd: dir, timeout: 20000, encoding: "utf8", env: { PATH: process.env.PATH, HOME: dir } }));
    expect(r.stdout.trim()).toBe("rotated");
    expect(r.status).toBe(0);
    expect(statSync(fifo).isFIFO()).toBe(true);
    expect(readdirSync(home).sort()).toEqual(["admin-full.key.new", "admin-lock.key.new", "age-identity.txt"]);
  }, 30000); // CL3: above the child's 20 s kill

  test("parseArgs: rotate-admin-keys takes only --promote", () => {
    expect(parseArgs(["rotate-admin-keys"])).toEqual({ cmd: "rotate-admin-keys", flags: {} });
    expect(parseArgs(["rotate-admin-keys", "--promote"]).flags).toEqual({ promote: true });
    expect(() => parseArgs(["rotate-admin-keys", "--key-type", "ed25519"])).toThrow(UsageError);
  });
});

describe("keyward-admin rotate-admin-keys --promote (B5, CTO F1, F3a, H1, H2)", () => {
  // A home after rotate: old pairs as the current files, new pairs as .new; ADMIN_KEYS
  // hold the new public keys (the config.js PR is merged). The in-memory Worker reads
  // the same ADMIN_KEYS, so a status signed with a .new key is accepted.
  async function promoteWorld({ lostKey = false, commit = "new" } = {}) {
    const old = { full: await newKeyPair(), lock: await newKeyPair() };
    const neu = { full: await newKeyPair(), lock: await newKeyPair() };
    const home = keyHome();
    for (const r of ["full", "lock"]) {
      if (!lostKey) putKey(join(home, NAME[r]), old[r]);
      putKey(join(home, `${NAME[r]}.new`), neu[r]);
    }
    const committed = commit === "new" ? neu : old;
    ADMIN_KEYS.full = committed.full.pubB64;
    ADMIN_KEYS.lock = committed.lock.pubB64;
    const env = makeEnv();
    const signedWith = [];
    const sleeps = [];
    const err = [];
    const viaWorker = async (path) => {
      signedWith.push(path);
      const r = await call(env, await adminRequest("status", {}, await loadPrivateKey(path), { base: BASE }));
      return readResponse("/v1/admin/status", new Response(JSON.stringify(r.json), { status: r.status }));
    };
    const ops = [];
    const realFs = {
      link: (a, b) => (ops.push(`link ${a.split("/").pop()} ${b.split("/").pop()}`), linkSync(a, b)),
      rename: (a, b) => (ops.push(`rename ${a.split("/").pop()} ${b.split("/").pop()}`), renameSync(a, b)),
      fsyncDir: () => ops.push("fsync"),
    };
    const deps = (over = {}) => ({ home, env: {}, execArgv: [], signedStatus: viaWorker, sleep: async (ms) => sleeps.push(ms), err: (x) => err.push(x), fs: realFs, ...over });
    return { home, old, neu, deps, signedWith, sleeps, err, ops, realFs };
  }
  // A seam that performs the n-th mutating step, then "crashes" (throws) right after it.
  const crashAfter = (w, n) => {
    let count = 0;
    const step = (f) => (...a) => {
      f(...a);
      if (++count === n) throw new Error(`injected crash after step ${n}`);
    };
    return { link: step(w.realFs.link), rename: step(w.realFs.rename), fsyncDir: w.realFs.fsyncDir };
  };
  const promote = async (deps, opts) => {
    try {
      return { res: await promoteCore(deps, opts) };
    } catch (e) {
      return { e };
    }
  };
  const content = (home, n) => (existsSync(join(home, n)) ? readFileSync(join(home, n), "utf8").trim() : null);
  const isPromoted = async (w, { olds = true } = {}) => {
    for (const r of ["full", "lock"]) {
      expect(content(w.home, NAME[r])).toBe(w.neu[r].privB64);
      expect(existsSync(join(w.home, `${NAME[r]}.new`))).toBe(false);
      expect(content(w.home, `${NAME[r]}.old`)).toBe(olds ? w.old[r].privB64 : null);
    }
  };
  const SIG401 = () => new AdminRefusal(401, "signature");

  test("pending with current keys: one status signed with admin-full.key.new, then link .old, rename .new, fsync; full before lock", async () => {
    const w = await promoteWorld();
    const { res, e } = await promote(w.deps());
    expect(e).toBeUndefined();
    expect(res).toBe("promoted");
    expect(w.signedWith).toEqual([join(w.home, "admin-full.key.new")]);
    expect(w.ops).toEqual([
      "link admin-full.key admin-full.key.old",
      "rename admin-full.key.new admin-full.key",
      "fsync",
      "link admin-lock.key admin-lock.key.old",
      "rename admin-lock.key.new admin-lock.key",
      "fsync",
    ]);
    await isPromoted(w);
    expect(w.err.join("")).toMatch(/^promoted: admin-full\.key and admin-lock\.key now hold the new keys/m);
    // E3, X7: the .old files hold the OLD keys: the line names them and cites README step 6,
    // whose check (and its rollback variant) it does not duplicate.
    expect(w.err.join("")).toBe(
      "promoted: admin-full.key and admin-lock.key now hold the new keys; the old keys are in admin-full.key.old and admin-lock.key.old: delete them only after the check in README step 6 (Rotating the admin keys)\n",
    );
    expect(w.sleeps).toEqual([]);
  });

  test("lost keys (no current files): one rename per key, no .old (must-pass)", async () => {
    const w = await promoteWorld({ lostKey: true });
    const { e } = await promote(w.deps());
    expect(e).toBeUndefined();
    expect(w.ops).toEqual(["rename admin-full.key.new admin-full.key", "fsync", "rename admin-lock.key.new admin-lock.key", "fsync"]);
    await isPromoted(w, { olds: false });
    // E3: a lost-key promote makes no .old, so the line names none.
    expect(w.err.join("")).toBe("promoted: admin-full.key and admin-lock.key now hold the new keys (README, Rotating the admin keys)\n");
  });

  test("a crash right after the link resumes: current and .old are one file, the re-run renames", async () => {
    const w = await promoteWorld();
    const first = await promote(w.deps({ fs: crashAfter(w, 1) }));
    expect(first.e?.message).toMatch(/injected crash after step 1/);
    expect(statSync(join(w.home, "admin-full.key")).ino).toBe(statSync(join(w.home, "admin-full.key.old")).ino);
    const again = await promote(w.deps());
    expect(again.e).toBeUndefined();
    await isPromoted(w);
  });

  test("a crash between the full and the lock key: the re-run signs with the promoted admin-full.key and promotes the lock key", async () => {
    const w = await promoteWorld();
    expect((await promote(w.deps({ fs: crashAfter(w, 3) }))).e?.message).toMatch(/after step 3/); // link lock done
    w.signedWith.length = 0;
    expect((await promote(w.deps())).e).toBeUndefined();
    expect(w.signedWith).toEqual([join(w.home, "admin-full.key")]);
    await isPromoted(w);
  });

  test("a lost-key crash after the rename leaves no shared inode: the re-run finishes", async () => {
    const w = await promoteWorld({ lostKey: true });
    expect((await promote(w.deps({ fs: crashAfter(w, 1) }))).e).toBeDefined();
    expect(existsSync(join(w.home, "admin-full.key.new"))).toBe(false);
    expect((await promote(w.deps())).e).toBeUndefined();
    await isPromoted(w, { olds: false });
  });

  test("a second run after success is idempotent: the same line, nothing changed", async () => {
    const w = await promoteWorld();
    await promote(w.deps());
    const before = readdirSync(w.home).sort().map((n) => [n, content(w.home, n)]);
    w.ops.length = 0;
    w.err.length = 0;
    const { res, e } = await promote(w.deps());
    expect(e).toBeUndefined();
    expect(res).toBe("promoted");
    expect(w.ops).toEqual([]);
    expect(readdirSync(w.home).sort().map((n) => [n, content(w.home, n)])).toEqual(before);
    expect(w.err.join("")).toMatch(/^promoted: /m);
  });

  test("nothing to promote (idle) exits 0 and sends nothing", async () => {
    const pair = { full: await newKeyPair(), lock: await newKeyPair() };
    const w = await promoteWorld();
    for (const r of ["full", "lock"]) {
      rmSync(join(w.home, `${NAME[r]}.new`));
      putKey(join(w.home, NAME[r]), pair[r]);
    }
    const { res, e } = await promote(w.deps());
    expect(e).toBeUndefined();
    expect(res).toBe("idle");
    expect(w.signedWith).toEqual([]);
    expect(w.err.join("")).toMatch(/nothing to promote/);
  });

  test("a stale checkout (ADMIN_KEYS still the old keys): refused with zero requests and no rename", async () => {
    const w = await promoteWorld({ commit: "old" });
    const { e } = await promote(w.deps());
    expect(e).toBeInstanceOf(AdminError);
    expect(e.message).toMatch(/do not match ADMIN_KEYS .*merge it first.*restore them from the password manager/);
    expect(w.signedWith).toEqual([]);
    expect(w.ops).toEqual([]);
  });

  test("only the lock .new mismatches: refused, neither key renamed", async () => {
    const w = await promoteWorld();
    ADMIN_KEYS.lock = (await newKeyPair()).pubB64;
    const { e } = await promote(w.deps());
    expect(e?.message).toMatch(/admin-lock\.key\.new .*do not match ADMIN_KEYS/);
    expect(w.signedWith).toEqual([]);
    expect(content(w.home, "admin-full.key")).toBe(w.old.full.privB64);
    expect(content(w.home, "admin-lock.key")).toBe(w.old.lock.privB64);
  });

  test("the deployed Worker refuses admin-full.key.new (401 signature): standalone tries once, exit 1, nothing renamed", async () => {
    const w = await promoteWorld();
    let tries = 0;
    const { e } = await promote(w.deps({ signedStatus: async () => (tries++, Promise.reject(SIG401())) }));
    expect(e).toBeInstanceOf(AdminError);
    expect(e).not.toBeInstanceOf(AdminRefusal);
    expect(exitCodeFor(e)).toBe(1);
    expect(e.message).toMatch(/not deployed yet \(deploy first\), or deployed under a minute ago \(re-run in a minute\)/);
    expect([tries, w.sleeps.length, w.ops.length]).toEqual([1, 0, 0]);
  });

  test("inside deploy a 401 signature is retried 6 times 10 s apart; exhausted is exit 1 and never says deploy first", async () => {
    const w = await promoteWorld();
    let tries = 0;
    const { e } = await promote(w.deps({ signedStatus: async () => (tries++, Promise.reject(SIG401())) }), { retry: true });
    expect(tries).toBe(7);
    expect(w.sleeps).toEqual([10000, 10000, 10000, 10000, 10000, 10000]);
    expect(e).toBeInstanceOf(AdminError);
    expect(e).not.toBeInstanceOf(AdminRefusal);
    expect(e.message).toMatch(/still refuses admin-full\.key\.new after 60 s/);
    expect(e.message).not.toMatch(/deploy first/);
    expect(w.ops).toEqual([]);
  });

  test("inside deploy the retry stops at the first 200", async () => {
    const w = await promoteWorld();
    let tries = 0;
    const real = w.deps().signedStatus;
    const { e } = await promote(w.deps({ signedStatus: async (p) => (++tries <= 2 ? Promise.reject(SIG401()) : real(p)) }), { retry: true });
    expect(e).toBeUndefined();
    expect([tries, w.sleeps]).toEqual([3, [10000, 10000]]);
    await isPromoted(w);
  });

  test.each([
    ["401 with another reason", () => new AdminRefusal(401, "nonce")],
    ["403 key_role", () => new AdminRefusal(403, "key_role")],
    ["a network error", () => new AdminError("unreachable: synthetic")],
  ])("inside deploy, %s is not retried and renames nothing", async (_, mk) => {
    const w = await promoteWorld();
    let tries = 0;
    const { e } = await promote(w.deps({ signedStatus: async () => (tries++, Promise.reject(mk())) }), { retry: true });
    expect(e).toBeInstanceOf(AdminError);
    expect(e).not.toBeInstanceOf(AdminRefusal);
    expect([tries, w.sleeps.length, w.ops.length]).toEqual([1, 0, 0]);
  });

  test.each([
    ["an unrelated .old", (w) => putKey(join(w.home, "admin-full.key.old"), w.old.lock), /not the previous/],
    ["current and .new the same file", (w) => (rmSync(join(w.home, "admin-lock.key")), linkSync(join(w.home, "admin-lock.key.new"), join(w.home, "admin-lock.key"))), /are the same file/],
    // C1: the lone .new gets the repair rotate and deploy give (loneNewRepair).
    ["a lone matching .new (no admin-lock.key.new)", (w) => rmSync(join(w.home, "admin-lock.key.new")), /^cannot promote: half a key pair: \S+admin-full\.key\.new matches the committed key but \S+admin-lock\.key\.new is missing: restore \S+admin-lock\.key\.new from the password-manager entry holding the key committed in config\.js and re-run$/],
    ["a lone .new that matches nothing, its partner idle and matching (C1: never 'merge it first')", (w) => {
      rmSync(join(w.home, "admin-lock.key.new"));
      putKey(join(w.home, "admin-lock.key"), w.neu.lock); // the lock key is the committed one
      putKey(join(w.home, "admin-full.key.new"), w.old.full); // a stale .new
    }, /^cannot promote: half a key pair: \S+admin-full\.key\.new exists without \S+admin-lock\.key\.new and does not match the committed key: rolling back\? .*; otherwise, if the rotation PR is merged/],
    ["half a rotation (full promoted with its .old, lock idle and not the committed key)", (w) => {
      rmSync(join(w.home, "admin-lock.key.new"));
      linkSync(join(w.home, "admin-full.key"), join(w.home, "admin-full.key.old"));
      renameSync(join(w.home, "admin-full.key.new"), join(w.home, "admin-full.key"));
    }, /^half a rotation: \S+admin-lock\.key\.new does not exist and \S+admin-lock\.key is not the committed key; restore \S+admin-lock\.key\.new from the password-manager entry holding the key committed in config\.js; if the key is lost, store \S+admin-full\.key\.old under its own password-manager entry, delete it, then run rotate-admin-keys$/],
  ])("%s refuses before anything is sent", async (_, edit, re) => {
    const w = await promoteWorld();
    edit(w);
    const { e } = await promote(w.deps());
    expect(e?.message).toMatch(re);
    expect(w.signedWith).toEqual([]);
    expect(w.ops).toEqual([]);
  });

  // E5: a lone .new while a rotation is in flight (the other key done, or this key resuming)
  // or during a rollback is never told "delete": restore the .new from its keyward/*.new
  // entry and run --promote, with the rollback branch first.
  test.each([
    ["the full key done, a lock .new that does not match", (w) => {
      linkSync(join(w.home, "admin-full.key"), join(w.home, "admin-full.key.old"));
      renameSync(join(w.home, "admin-full.key.new"), join(w.home, "admin-full.key"));
      putKey(join(w.home, "admin-lock.key.new"), w.old.full); // not the committed lock key
    }, "admin-lock.key.new"],
    ["the full key resuming (linked, not renamed), no lock .new", (w) => {
      linkSync(join(w.home, "admin-full.key"), join(w.home, "admin-full.key.old"));
      rmSync(join(w.home, "admin-lock.key.new"));
    }, "admin-lock.key.new"],
    ["a rollback half done: the full .old moved back to .new, the lock .old not yet", (w) => {
      for (const r of ["full", "lock"]) {
        rmSync(join(w.home, `${NAME[r]}.new`));
        putKey(join(w.home, NAME[r]), w.neu[r]);
        putKey(join(w.home, `${NAME[r]}.old`), w.old[r]);
      }
      renameSync(join(w.home, "admin-full.key.old"), join(w.home, "admin-full.key.new"));
    }, "admin-full.key.new"],
    // X3: the lock .new is the rotated key, but this checkout's ADMIN_KEYS are still the old pair.
    ["a stale checkout: the full key done, the lock .new the rotated key, ADMIN_KEYS still the old pair", (w) => {
      linkSync(join(w.home, "admin-full.key"), join(w.home, "admin-full.key.old"));
      renameSync(join(w.home, "admin-full.key.new"), join(w.home, "admin-full.key"));
      Object.assign(ADMIN_KEYS, { full: w.old.full.pubB64, lock: w.old.lock.pubB64 });
    }, "admin-lock.key.new"],
  ])("E5: %s: rollback first, then restore %s from its keyward/*.new entry and run --promote; never 'delete'", async (_, edit, restore) => {
    const w = await promoteWorld();
    edit(w);
    const { e } = await promote(w.deps());
    expect(e).toBeInstanceOf(AdminError);
    // X3: a checkout older than the rotation PR is named before any restore.
    expect(e.message).toMatch(/^cannot promote: half a key pair while a rotation is in flight \(.+\): rolling back\? keep \S+\.key\.new and write \S+\.key\.new too \(README, Rollback\); if this checkout predates the rotation PR, update it to origin\/main and re-run; otherwise /);
    expect(e.message).toContain(`restore ${join(w.home, restore)} from the password-manager entry keyward/${restore}`);
    expect(e.message).toContain(`then run ${PROMOTE_CMD}`);
    expect(e.message).not.toMatch(/(^|[^r] )delete /);
    expect(w.signedWith).toEqual([]);
    expect(w.ops).toEqual([]);
  });

  test("an interception variable or a foreign KEYWARD_URL refuses before anything is read or sent; no PQ check runs (H1)", async () => {
    for (const env of [{ HTTPS_PROXY: "http://proxy.invalid:3128" }, { KEYWARD_URL: "https://example.invalid" }]) {
      const w = await promoteWorld();
      const { e } = await promote(w.deps({ env }));
      expect(e).toBeInstanceOf(AdminError);
      expect(w.signedWith).toEqual([]);
    }
  });

  test("main wires rotate-admin-keys --promote to promoteCore on $KEYWARD_HOME (idle: exit 0, nothing sent)", async () => {
    const home = keyHome();
    const pair = { full: await newKeyPair(), lock: await newKeyPair() };
    putKey(join(home, NAME.full), pair.full);
    putKey(join(home, NAME.lock), pair.lock);
    const umask = process.umask();
    try {
      const written = [];
      const orig = process.stderr.write;
      process.stderr.write = (x) => (written.push(String(x)), true);
      let rc;
      try {
        // Hermetic: every interception variable unset in both cases (promote refuses them).
        rc = await withProcessEnv({ ...CLEAN_ENV, KEYWARD_HOME: home, KEYWARD_URL: undefined }, () => main(["rotate-admin-keys", "--promote"]));
      } finally {
        process.stderr.write = orig;
      }
      expect(rc).toBe(0);
      expect(written.join("")).toMatch(/nothing to promote/);
    } finally {
      process.umask(umask);
    }
  });

  test("F9: bun started with --inspect or --preload (execArgv) refuses before anything is sent, as deploy does", async () => {
    for (const execArgv of [["--inspect"], ["--inspect-brk=127.0.0.1:9229"], ["--preload", "x.ts"]]) {
      const w = await promoteWorld();
      const { e } = await promote(w.deps({ execArgv }));
      expect(e).toBeInstanceOf(AdminError);
      expect(e.message).toMatch(/^refusing: bun was started with --(inspect|preload)/);
      expect(w.signedWith).toEqual([]);
      expect(w.ops).toEqual([]);
    }
    expect(realPromoteDeps().execArgv).toBe(process.execArgv); // production passes its own
  });

  test("L1: a link failing with EEXIST is an AdminError naming the errno and 're-run --promote (it resumes)'; the re-run finishes", async () => {
    const w = await promoteWorld();
    const eexist = Object.assign(new Error("EEXIST: file already exists, link"), { code: "EEXIST" });
    const { e } = await promote(w.deps({ fs: { ...w.realFs, link: () => { throw eexist; } } }));
    expect(e).toBeInstanceOf(AdminError);
    expect(exitCodeFor(e)).toBe(1);
    expect(e.message).toMatch(new RegExp(`^could not link \\S+admin-full\\.key to \\S+admin-full\\.key\\.old \\(EEXIST: .+\\); re-run ${PROMOTE_CMD} \\(it resumes\\)$`));
    expect((await promote(w.deps())).e).toBeUndefined();
    await isPromoted(w);
  });

  test("F34: the lock key's files change after the full key moved: 'its state changed during the promote', lock untouched", async () => {
    const w = await promoteWorld();
    let n = 0;
    const fs = { ...w.realFs, fsyncDir: () => (++n === 1 ? rmSync(join(w.home, "admin-lock.key.new")) : undefined) };
    const { e } = await promote(w.deps({ fs }));
    expect(e?.message).toMatch(new RegExp(`^cannot promote \\S+admin-lock\\.key: its state changed during the promote \\(idle\\); re-run ${PROMOTE_CMD}$`));
    expect(content(w.home, "admin-full.key")).toBe(w.neu.full.privB64);
    expect(content(w.home, "admin-lock.key")).toBe(w.old.lock.privB64);
  });

  test("F34: a rename that does nothing leaves the keys unpromoted: 'promote did not finish', never 'promoted'", async () => {
    const w = await promoteWorld();
    const { e } = await promote(w.deps({ fs: { ...w.realFs, rename: () => {} } }));
    expect(e?.message).toMatch(new RegExp(`^promote did not finish for \\S+admin-full\\.key \\(resume\\); re-run ${PROMOTE_CMD}$`));
    expect(w.err.join("")).not.toMatch(/promoted:/);
  });

  test("L5: a promote that succeeds removes leftover .keygen-* temp dirs (private keys) and says so", async () => {
    const w = await promoteWorld();
    const tmp = join(w.home, ".keygen-abc123");
    mkdirSync(tmp, { mode: 0o700 });
    writeFileSync(join(tmp, "admin-full.key"), "synthetic", { mode: 0o600 });
    ageTemp(tmp);
    const { e } = await promote(w.deps());
    expect(e).toBeUndefined();
    expect(existsSync(tmp)).toBe(false);
    expect(w.err.join("")).toContain(`keyward-admin: removed ${tmp} left by an interrupted`);
  });

  // E8: the keys are already promoted when the sweep runs: a sweep that fails (EACCES on a
  // read-only subdir) is a warning, never a "promote failed" that loops deploy.
  test.skipIf(process.getuid?.() === 0)("E8: a .keygen-* sweep that fails after the promote is a warning; promote still returns 'promoted'", async () => {
    const w = await promoteWorld();
    const tmp = join(w.home, ".keygen-ro1234");
    const sub = join(tmp, "sub");
    mkdirSync(sub, { recursive: true, mode: 0o700 });
    writeFileSync(join(sub, "admin-full.key"), "synthetic", { mode: 0o600 });
    chmodSync(sub, 0o500); // its entry cannot be unlinked: rmSync throws EACCES
    ageTemp(tmp);
    try {
      const { res, e } = await promote(w.deps());
      expect(e).toBeUndefined();
      expect(res).toBe("promoted");
      await isPromoted(w);
      expect(w.err.join("")).toMatch(/^promoted: /m);
      expect(w.err.join("")).toMatch(/^keyward-admin: warning: could not remove the \.keygen-\* temp dirs in \S+ \(EACCES\): remove them by hand; the keys are promoted\n/m);
    } finally {
      chmodSync(sub, 0o700);
    }
  });

  test("F10/F11: realPromoteDeps().signedStatus signs with the key AT the path; realDeps().promote retries a 401 signature and promotes (Bun.serve fake Worker)", async () => {
    const w = await promoteWorld();
    let refuseNext = 0;
    const fw = fakeWorker(makeEnv(), {
      edit: (path) => (path === "/v1/admin/status" && refuseNext > 0 ? (refuseNext--, Response.json({ error: "refused", reason: "signature" }, { status: 401 })) : null),
    });
    try {
      await withProcessEnv({ ...CLEAN_ENV, KEYWARD_HOME: w.home, KEYWARD_URL: undefined }, () =>
        routeOrigin(fw.url, async () => {
          // The Worker runs the new keys: the .new file is accepted, the current (old) file is not.
          expect(await realPromoteDeps().signedStatus(join(w.home, "admin-full.key.new"))).toHaveProperty("labels");
          const old = await realPromoteDeps().signedStatus(join(w.home, "admin-full.key")).catch((x) => x);
          expect(old).toBeInstanceOf(AdminRefusal);
          expect([old.status, old.reason]).toEqual([401, "signature"]);
          const d = realDeps();
          const sleeps = [];
          d.sleep = async (ms) => sleeps.push(ms);
          refuseNext = 1; // the first status of the promote meets an edge still on the old version
          const io = await captureIo(() => d.promote({ retry: true }));
          expect(io.e).toBeUndefined();
          expect(io.v).toBe("promoted");
          expect(sleeps).toEqual([PROMOTE_RETRY_MS]);
        }),
      );
      await isPromoted(w);
      expect(fw.seen).toEqual(Array(4).fill("/v1/admin/status"));
    } finally {
      fw.srv.stop(true);
    }
  });

  test("a 0755 home refuses before any key is loaded", async () => {
    const w = await promoteWorld();
    chmodSync(w.home, 0o755);
    expect((await promote(w.deps())).e?.message).toMatch(/chmod 700/);
    expect(w.signedWith).toEqual([]);
  });
});

// --- dedicated account, PQ key exchange and state guards (#13799, #13809) ----------
// Synthetic ids, ETags and tokens only (no real account, object or credential is named here).
const OTHER_ACCOUNT = "0123456789abcdef0123456789abcdef";
const HOST = new URL(ORIGIN).host;
const TRACE_OK = ["fl=123abc", `h=${HOST}`, "ip=203.0.113.9", "ts=1765300000.000", "visit_scheme=https", "http=http/2", "tls=TLSv1.3", "kex=X25519MLKEM768", "sni=plaintext", "warp=off", ""].join("\n");
const traceWith = (key, value) => TRACE_OK.split("\n").map((l) => (l.startsWith(`${key}=`) ? `${key}=${value}` : l)).join("\n");
const EXPECTED_CURL = ["--disable", "--noproxy", "*", "--proto", "=https", "--curves", "X25519MLKEM768", "--max-time", "10", "-sS", "-o", "/dev/null", "-w", "%{http_code}", `${ORIGIN}/health`];
// The names the #13809 review required by name. PQ_REFUSED_ENV may grow; it may never lose one of these.
const MUST_REFUSE = [
  "HTTPS_PROXY",
  "HTTP_PROXY",
  "ALL_PROXY",
  "NODE_EXTRA_CA_CERTS",
  "SSL_CERT_FILE",
  "SSL_CERT_DIR",
  "CURL_CA_BUNDLE",
  "BUN_CONFIG_VERBOSE_FETCH",
  "NODE_TLS_REJECT_UNAUTHORIZED",
  "NODE_USE_SYSTEM_CA",
  "SSLKEYLOGFILE",
  "CURL_SSL_BACKEND",
  "OPENSSL_CONF",
  "BUN_OPTIONS",
  "BUN_INSPECT",
  "BUN_INSPECT_CONNECT_TO",
  "BUN_INSPECT_PRELOAD",
  "DOPPLER_TOKEN",
  "DOPPLER_API_HOST",
  "DOPPLER_CONFIG_DIR",
];

function fakeFetch(body, status = 200) {
  const urls = [];
  const fn = async (url) => {
    urls.push(String(url));
    if (body instanceof Error) throw body;
    return new Response(body, { status });
  };
  return { fn, urls };
}

// Each call returns the next scripted result; the argv of every call is kept, so a
// stub that ignored its argv could not pass the exact-argv assertions.
function fakeRun(results) {
  const calls = [];
  const fn = (cmd, args) => {
    calls.push([cmd, ...args]);
    const r = results[Math.min(calls.length - 1, results.length - 1)];
    return { status: r[0], stdout: r[1] ?? "" };
  };
  return { fn, calls };
}

// Sets process.env names for the duration of fn (undefined deletes), then restores them.
async function withProcessEnv(vars, fn) {
  const before = Object.fromEntries(Object.keys(vars).map((k) => [k, process.env[k]]));
  for (const [k, v] of Object.entries(vars)) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }
  try {
    return await fn();
  } finally {
    for (const [k, v] of Object.entries(before)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  }
}

describe("keyward-admin ORIGIN (Guard 4, every command)", () => {
  test("the CLI's base URL is the committed ORIGIN", async () => {
    expect(ORIGIN).toBe("https://keyward.soleur-keyward.workers.dev");
    await withProcessEnv({ KEYWARD_URL: undefined }, () => expect(baseUrl()).toBe(ORIGIN));
  });

  test("a KEYWARD_URL that differs from ORIGIN is refused (injected env)", () => {
    expect(() => assertOriginPinned({})).not.toThrow();
    expect(() => assertOriginPinned({ KEYWARD_URL: `${ORIGIN}/` })).not.toThrow();
    for (const u of ["https://keyward.soleur.ai", "https://keyward.other.workers.dev", `${ORIGIN}.evil.example`, "https://example.invalid"]) {
      expect(() => assertOriginPinned({ KEYWARD_URL: u })).toThrow(/differs from the committed ORIGIN/);
      expect(() => baseUrl({ KEYWARD_URL: u })).toThrow(AdminError);
    }
    expect(() => assertOriginPinned({ KEYWARD_URL: "http://keyward.soleur-keyward.workers.dev" })).toThrow(/non-https/);
    let err;
    try {
      assertOriginPinned({ KEYWARD_URL: "https://u:s3cret@evil.example" });
    } catch (e) {
      err = e;
    }
    expect(err.message).not.toContain("s3cret");
  });

  test("the default argument reads process.env.KEYWARD_URL", async () => {
    await withProcessEnv({ KEYWARD_URL: "https://keyward.soleur.ai" }, () => {
      expect(() => assertOriginPinned()).toThrow(/differs from the committed ORIGIN/);
      expect(() => baseUrl()).toThrow(/differs from the committed ORIGIN/);
    });
  });

  test("a signed command with KEYWARD_URL=https://example.invalid throws before signing or reading a key", async () => {
    await withProcessEnv({ KEYWARD_URL: "https://example.invalid", KEYWARD_HOME: join(dir, "no-keys") }, async () => {
      // {} is not a CryptoKey: reaching the signature would throw a TypeError, not this AdminError.
      let err;
      await adminRequest("status", {}, {}).catch((e) => (err = e));
      expect(err).toBeInstanceOf(AdminError);
      expect(err.message).toMatch(/differs from the committed ORIGIN/);
      for (const argv of [["status"], ["lock", "--lock-key"], ["arm"], ["window", "--label", "rehearsal", "--no-pin"], ["reset-label", "--label", "rehearsal", "--expect-kek-version", "1"]]) {
        await expect(main(argv)).rejects.toThrow(/differs from the committed ORIGIN/); // not "missing: <key>"
      }
    });
  });
});

describe("keyward-admin resolveDeployAccount (Guard 1)", () => {
  test("returns the pinned account when Doppler's KEYWARD_CF_ACCOUNT_ID equals it", () => {
    const calls = [];
    const got = resolveDeployAccount((...a) => (calls.push(a), CF_ACCOUNT_ID));
    expect(got).toBe(CF_ACCOUNT_ID);
    expect(calls).toEqual([["soleur", "prd_terraform", "KEYWARD_CF_ACCOUNT_ID"]]);
  });

  test("refuses any other account id, and an unreadable one", () => {
    for (const v of [OTHER_ACCOUNT, CF_ACCOUNT_ID.toUpperCase(), `${CF_ACCOUNT_ID}0`, ""]) {
      expect(() => resolveDeployAccount(() => v)).toThrow(/KEYWARD_CF_ACCOUNT_ID .*is not the committed dedicated account/);
      expect(() => resolveDeployAccount(() => v)).toThrow(AdminError);
    }
    expect(() =>
      resolveDeployAccount(() => {
        throw new AdminError("doppler: cannot read KEYWARD_CF_ACCOUNT_ID from soleur/prd_terraform");
      }),
    ).toThrow(/cannot read KEYWARD_CF_ACCOUNT_ID/);
  });
});

describe("keyward-admin interception environment (checked first)", () => {
  test("PQ_REFUSED_ENV keeps every name the review required", () => {
    for (const n of MUST_REFUSE) expect(PQ_REFUSED_ENV).toContain(n);
  });

  test("every refused name, either case, refuses without printing its value", () => {
    for (const name of [...PQ_REFUSED_ENV, ...PQ_REFUSED_ENV.map((n) => n.toLowerCase())]) {
      let err;
      try {
        refuseInterceptionEnv({ [name]: "http://user:s3cret@proxy.invalid:3128" });
      } catch (e) {
        err = e;
      }
      expect(err).toBeInstanceOf(AdminError);
      expect(err.message).toContain(name);
      expect(err.message).not.toContain("s3cret");
    }
    expect(() => refuseInterceptionEnv({ PATH: "/bin", NO_PROXY: "*" })).not.toThrow();
  });

  test("bun started with a debugger or preloaded code refuses; --no-env-file is fine", () => {
    for (const argv of [["--inspect"], ["--inspect=127.0.0.1:9229"], ["--inspect-brk"], ["--inspect-wait=x"], ["--preload", "./x.ts"], ["--preload=./x.ts"], ["-r", "./x.ts"], ["--require", "./x.ts"], ["--require=./x.ts"]]) {
      expect(() => refuseInterceptionEnv({ PATH: "/bin" }, ["--no-env-file", ...argv])).toThrow(/bun was started with --(inspect|preload|require)|bun was started with -r/);
    }
    expect(() => refuseInterceptionEnv({ PATH: "/bin" }, ["--no-env-file"])).not.toThrow();
    expect(() => refuseInterceptionEnv({ PATH: "/bin" }, [])).not.toThrow();
  });

  test("doppler and curl get a minimal environment: PATH, HOME and the keyring transport only", () => {
    const src = {
      PATH: "/usr/bin",
      HOME: "/home/op",
      DBUS_SESSION_BUS_ADDRESS: "unix:path=/run/user/1000/bus",
      XDG_RUNTIME_DIR: "/run/user/1000",
      DOPPLER_TOKEN: "dp.st.synthetic",
      AWS_SECRET_ACCESS_KEY: "synthetic",
      KEYWARD_DEPLOY_TOKEN_FILE: "/run/user/1000/keyward/deploy-token",
      LD_PRELOAD: "/tmp/x.so",
    };
    // HOME is the passwd entry's home, never the caller's $HOME (which picks ~/.doppler).
    expect(toolEnv(src)).toEqual({ PATH: "/usr/bin", HOME: userInfo().homedir, DBUS_SESSION_BUS_ADDRESS: "unix:path=/run/user/1000/bus", XDG_RUNTIME_DIR: "/run/user/1000" });
    expect(toolEnv({ PATH: "/bin" })).toEqual({ PATH: "/bin", HOME: userInfo().homedir });
    expect(toolEnv({ PATH: "/bin", HOME: "/tmp/elsewhere-synthetic" }).HOME).toBe(userInfo().homedir);
  });

  test("pqPreflight refuses first, with zero fetch and run calls (injected env)", async () => {
    for (const name of PQ_REFUSED_ENV) {
      const f = fakeFetch(TRACE_OK);
      const r = fakeRun([[0, "200"]]);
      await expect(pqPreflight(f.fn, r.fn, { [name]: "1" })).rejects.toThrow(name);
      expect(f.urls).toEqual([]);
      expect(r.calls).toEqual([]);
    }
  });

  test("the default argument reads process.env: HTTPS_PROXY refuses with zero fetch and run calls", async () => {
    await withProcessEnv({ HTTPS_PROXY: "http://proxy.invalid:3128" }, async () => {
      const f = fakeFetch(TRACE_OK);
      const r = fakeRun([[0, "200"]]);
      await expect(pqPreflight(f.fn, r.fn)).rejects.toThrow(/HTTPS_PROXY/);
      expect(() => refuseInterceptionEnv()).toThrow(/HTTPS_PROXY/);
      expect(f.urls).toEqual([]);
      expect(r.calls).toEqual([]);
    });
  });
});

describe("keyward-admin pqPreflight (Guard 4)", () => {
  test("the handshake probe is exactly this curl argv", () => {
    expect(pqCurlArgs()).toEqual(EXPECTED_CURL);
  });

  test("passes on a PQ trace and a completed handshake (any HTTP code); extra trace lines are fine", async () => {
    const f = fakeFetch(TRACE_OK);
    const r = fakeRun([[0, "404"]]);
    await pqPreflight(f.fn, r.fn, {});
    expect(f.urls).toEqual([`${ORIGIN}/cdn-cgi/trace`]);
    expect(r.calls).toEqual([["curl", ...EXPECTED_CURL]]);
  });

  test.each([
    ["kex=X25519", traceWith("kex", "X25519"), /kex=X25519MLKEM768/],
    ["kex with a suffix", traceWith("kex", "X25519MLKEM768x"), /kex=X25519MLKEM768/],
    ["kex only as a substring", TRACE_OK.replace("kex=X25519MLKEM768", "xkex=X25519MLKEM768"), /kex=X25519MLKEM768/],
    ["no kex line", TRACE_OK.replace("kex=X25519MLKEM768\n", ""), /kex=X25519MLKEM768/],
    ["TLS 1.2", traceWith("tls", "TLSv1.2"), /tls=TLSv1.3/],
    ["another host", traceWith("h", "keyward.soleur.ai"), /h= is not/],
    ["no h line", TRACE_OK.replace(`h=${HOST}\n`, ""), /h= is not/],
  ])("refuses a trace with %s before any handshake probe", async (_, body, re) => {
    const f = fakeFetch(body);
    const r = fakeRun([[0, "200"]]);
    let err;
    await pqPreflight(f.fn, r.fn, {}).catch((e) => (err = e));
    expect(err.message).toMatch(re);
    expect(err).toBeInstanceOf(AdminError);
    expect(err).not.toBeInstanceOf(Unmeasured);
    expect(r.calls).toEqual([]);
  });

  test("an unreachable or non-200 trace could not be measured", async () => {
    const r = fakeRun([[0, "200"]]);
    for (const [f, re] of [
      [fakeFetch(new TypeError("fetch failed")), /cdn-cgi\/trace unreachable/],
      [fakeFetch(TRACE_OK, 403), /cdn-cgi\/trace -> 403/],
    ]) {
      let err;
      await pqPreflight(f.fn, r.fn, {}).catch((e) => (err = e));
      expect(err.message).toMatch(re);
      expect(err).toBeInstanceOf(Unmeasured);
    }
    expect(r.calls).toEqual([]);
  });

  test("curl exit 35 or 59 is a refused handshake; any other exit could not be measured", async () => {
    for (const code of [35, 59]) {
      let err;
      await pqPreflight(fakeFetch(TRACE_OK).fn, fakeRun([[code, "000"]]).fn, {}).catch((e) => (err = e));
      expect(err.message).toContain(`no X25519MLKEM768 handshake (curl_exit=${code})`);
      expect(err).not.toBeInstanceOf(Unmeasured);
    }
    for (const code of [6, 7, 28, 1]) {
      const r = fakeRun([[code, "000"]]);
      let err;
      await pqPreflight(fakeFetch(TRACE_OK).fn, r.fn, {}).catch((e) => (err = e));
      expect(err.message).toContain(`could not measure the X25519MLKEM768 handshake with ${ORIGIN} (curl_exit=${code})`);
      expect(err).toBeInstanceOf(Unmeasured);
      expect(r.calls).toEqual([["curl", ...EXPECTED_CURL]]);
    }
  });
});

describe("keyward-admin pqPostApply (Guard 4)", () => {
  const sleeper = () => {
    const slept = [];
    return { fn: async (ms) => void slept.push(ms), slept };
  };

  test("retries only while the route is not up (404, 52x, curl 6/7/28), 5 s apart, until a 200", async () => {
    const r = fakeRun([[0, "404"], [7, "000"], [0, "522"], [28, "000"], [6, ""], [0, "200"]]);
    const s = sleeper();
    await pqPostApply(r.fn, s.fn);
    expect(r.calls).toEqual([0, 1, 2, 3, 4, 5].map(() => ["curl", ...EXPECTED_CURL]));
    expect(s.slept).toEqual([5000, 5000, 5000, 5000, 5000]);
  });

  test("a 200 on the first try does not sleep", async () => {
    const r = fakeRun([[0, "200"]]);
    const s = sleeper();
    await pqPostApply(r.fn, s.fn);
    expect(r.calls.length).toBe(1);
    expect(s.slept).toEqual([]);
  });

  test.each([
    ["a refused handshake (35)", [35, "000"], /^applied, but no X25519MLKEM768 handshake \(curl_exit=35\)/],
    ["a refused handshake (59)", [59, "000"], /^applied, but no X25519MLKEM768 handshake \(curl_exit=59\)/],
    ["a 200 body with exit 35", [35, "200"], /^applied, but no X25519MLKEM768 handshake \(curl_exit=35\)/],
    ["a 500", [0, "500"], /^applied, smoke failed \(\/health answered 500\)/],
    ["curl exit 1", [1, ""], /^applied, smoke failed \(curl_exit=1\)/],
  ])("%s fails at once", async (_, result, re) => {
    const r = fakeRun([result]);
    const s = sleeper();
    await expect(pqPostApply(r.fn, s.fn)).rejects.toThrow(re);
    expect(r.calls.length).toBe(1);
    expect(s.slept).toEqual([]);
  });

  test("a route still not up after 12 tries: applied, smoke failed", async () => {
    const r = fakeRun([[0, "404"]]);
    const s = sleeper();
    await expect(pqPostApply(r.fn, s.fn)).rejects.toThrow(/^applied, smoke failed \(.*not up after 12 tries 5 s apart; last \/health answered 404\): re-run keyward-admin smoke$/);
    expect(r.calls.length).toBe(12);
    expect(s.slept.length).toBe(11);
  });

  test("every try timing out (curl 28) says the PQ handshake may be blocked, not just 'not up'", async () => {
    const r = fakeRun([[28, "000"]]);
    const s = sleeper();
    await expect(pqPostApply(r.fn, s.fn)).rejects.toThrow(/^applied, smoke failed \(.*every try timed out \(curl_exit=28\): the X25519MLKEM768 handshake may be blocked on this network path\)/);
    expect(r.calls.length).toBe(12);
    const mixed = fakeRun([[7, "000"], [28, "000"]]);
    await expect(pqPostApply(mixed.fn, sleeper().fn)).rejects.toThrow(/last curl_exit=28\): re-run/);
  });
});

// A fake state store. head(key) answers {etag, lastModified}, null when absent, or throws;
// count(prefix, match) counts the given keys under prefix that match (or throws).
function fakeStore({ head = null, keys = [] } = {}) {
  const calls = [];
  const answer = (v) => {
    const x = typeof v === "function" ? v() : v;
    if (x instanceof Error) throw x;
    return x;
  };
  return {
    calls,
    store: {
      count: async (prefix, match) => {
        calls.push(`count:${prefix}`);
        return answer(keys).filter((k) => k.startsWith(prefix) && match.test(k)).length;
      },
      head: async (key) => {
        calls.push(`head:${key}`);
        return answer(head);
      },
    },
  };
}

const LM = "2026-12-09T10:00:00.000Z";
const H = (etag, lastModified = LM) => ({ etag, lastModified });
const LIVE = '"aaaabbbbccccddddeeeeffff00001111"';
const PIN = "aaaabbbbccccddddeeeeffff00001111";
const OTHER = "99998888777766665555444433332222";
const NEW = "1234123412341234abcdabcdabcdabcd";

describe("keyward-admin stateGuard (Guard 6)", () => {
  test("no pin: the state key absent and no keyward workspace passes", async () => {
    const s = fakeStore({ keys: ["env:/other/x", "env:/staging/other-root/terraform.tfstate", "env:/prd/keyward/terraform.tfstate.backup"] });
    expect(await stateGuard(s.store, null)).toEqual({ pin: null, live: null });
    expect(s.calls).toEqual([`head:${STATE_KEY}`, "count:env:/"]);
  });

  test("no pin and a keyward workspace state (env:/<ws>/keyward/terraform.tfstate) refuses", async () => {
    const s = fakeStore({ keys: ["env:/other/x", "env:/prd/keyward/terraform.tfstate"] });
    await expect(stateGuard(s.store, null)).rejects.toThrow(/keyward state exists in 1 workspace\(s\) .* but this machine has no pin/);
  });

  test("no pin and the state object present refuses, printing its ETag and last-modified time", async () => {
    const s = fakeStore({ head: H(LIVE) });
    let err;
    await stateGuard(s.store, null).catch((e) => (err = e));
    expect(err.message).toMatch(/exists \(ETag aaaabbbbccccddddeeeeffff00001111, last modified 2026-12-09T10:00:00.000Z\) but this machine has no pin/);
    expect(s.calls).toEqual([`head:${STATE_KEY}`]);
  });

  test("a failed list or head could not be measured, never read as empty", async () => {
    for (const world of [{ keys: new Error("403 AccessDenied") }, { head: new Error("timeout") }]) {
      let err;
      await stateGuard(fakeStore(world).store, null).catch((e) => (err = e));
      expect(err).toBeInstanceOf(Unmeasured);
      expect(err.message).toMatch(/never read as empty|cannot read the ETag/);
    }
  });

  test("a pin equal to the live ETag passes (quotes ignored)", async () => {
    const s = fakeStore({ head: H(LIVE) });
    expect(await stateGuard(s.store, PIN)).toEqual({ pin: PIN, live: H(PIN) });
    expect(await stateGuard(s.store, `"${PIN}"`)).toEqual({ pin: PIN, live: H(PIN) });
    expect(s.calls).toEqual([`head:${STATE_KEY}`, `head:${STATE_KEY}`]);
    expect(STATE_KEY).toBe("keyward/terraform.tfstate");
  });

  test("a pin that differs from the live ETag refuses and prints both", async () => {
    let err;
    await stateGuard(fakeStore({ head: H(`"${OTHER}"`) }).store, PIN).catch((e) => (err = e));
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toMatch(/does not match this machine's pin .*: someone else wrote the state/);
    expect(err.message).toContain(`ETag ${OTHER}, last modified ${LM}`);
    expect(err.message).toContain(`pin (ETag ${PIN})`);
  });

  test("the pin-mismatch refusal names the one recovery: compare off-machine, rm the pin and pending, accept", async () => {
    const pinFile = join(dir, "home", "state.etag");
    let err;
    await stateGuard(fakeStore({ head: H(OTHER) }).store, PIN, undefined, null, pinFile).catch((e) => (err = e));
    expect(err.message).toContain("To recover: compare the live ETag with your off-machine record");
    expect(err.message).toContain(`rm -f ${pinFile} ${pinFile}.pending and deploy again with --accept-state-etag <live ETag>`);
  });

  test("a pending ETag with an unreadable live state could not be measured (never printed as absent)", async () => {
    let err;
    await stateGuard(fakeStore({ head: new Error("503 SlowDown") }).store, PIN, undefined, OTHER).catch((e) => (err = e));
    expect(err).toBeInstanceOf(Unmeasured);
    expect(err.message).toMatch(/holds ETag 99998888777766665555444433332222, and the live state could not be read \(.*503 SlowDown.*\): refusing/);
    expect(err.message).not.toContain("absent");
  });

  test("the workspace pattern is built from STATE_KEY: exact key under one workspace only", () => {
    expect(WORKSPACE_STATE_RE.test(`env:/prd/${STATE_KEY}`)).toBe(true);
    for (const k of [`env:/prd/${STATE_KEY}.backup`, `env:/a/b/${STATE_KEY}`, "env:/prd/keyward/terraformXtfstate", `env://${STATE_KEY}`, `xenv:/prd/${STATE_KEY}`]) expect(WORKSPACE_STATE_RE.test(k)).toBe(false);
  });

  test("a pin with no state object, or an unreadable ETag, refuses", async () => {
    await expect(stateGuard(fakeStore({ head: null }).store, PIN)).rejects.toThrow(`${STATE_KEY} is pinned (ETag ${PIN}) but ${STATE_KEY} is absent`);
    await expect(stateGuard(fakeStore({ head: new Error("503") }).store, PIN)).rejects.toThrow(/cannot read the ETag/);
    await expect(stateGuard(fakeStore({ head: H("") }).store, PIN)).rejects.toThrow(/cannot read the ETag/);
  });

  test("--accept-state-etag recovers a lost pin only when it equals the live ETag", async () => {
    const ok = fakeStore({ head: H(LIVE) });
    expect(await stateGuard(ok.store, null, PIN)).toEqual({ pin: PIN, live: H(PIN), accepted: true });
    expect(ok.calls).toEqual([`head:${STATE_KEY}`]);
    let err;
    await stateGuard(fakeStore({ head: H(`"${OTHER}"`) }).store, null, PIN).catch((e) => (err = e));
    expect(err.message).toMatch(/--accept-state-etag .* does not match the live state/);
    expect(err.message).toContain(`ETag ${OTHER}`);
    await expect(stateGuard(fakeStore({ head: null }).store, null, PIN)).rejects.toThrow(/nothing to accept/);
    await expect(stateGuard(fakeStore({ head: H(LIVE) }).store, PIN, PIN)).rejects.toThrow(/only for a lost pin or a pending ETag/);
  });

  test("a pending ETag refuses until --accept-state-etag names it and it is live", async () => {
    const s = fakeStore({ head: H(OTHER) });
    let err;
    await stateGuard(s.store, PIN, undefined, OTHER).catch((e) => (err = e));
    expect(err.message).toMatch(/a failed apply changed the state: .* holds ETag 99998888777766665555444433332222/);
    expect(await stateGuard(s.store, PIN, OTHER, OTHER)).toEqual({ pin: OTHER, live: H(OTHER), accepted: true });
    let notPending;
    await stateGuard(s.store, PIN, PIN, OTHER, join(dir, "state.etag")).catch((e) => (notPending = e));
    expect(notPending.message).toMatch(/is not the pending ETag/);
    expect(notPending.message).toMatch(RECOVERY);
    await expect(stateGuard(fakeStore({ head: H(NEW) }).store, PIN, OTHER, OTHER)).rejects.toThrow(/does not match the live state/);
  });

  test("recheckState passes only when the state is still the one the guard saw", async () => {
    await recheckState(fakeStore({ head: H(LIVE) }).store, PIN);
    await recheckState(fakeStore({ head: null }).store, null);
    await expect(recheckState(fakeStore({ head: H(OTHER) }).store, PIN)).rejects.toThrow(/the state changed after the guard .*now ETag 9999.*: refusing; nothing applied/);
    await expect(recheckState(fakeStore({ head: H(OTHER) }).store, null)).rejects.toThrow(/guard saw no state/);
    await expect(recheckState(fakeStore({ head: null }).store, PIN)).rejects.toThrow(/now absent/);
  });

  test("the pin file is 0600, read back exactly, fsynced via a fresh temp file, and refused when loose or a symlink", () => {
    const p = join(dir, "state.etag");
    expect(readPin(p)).toBeNull();
    writePin(p, LIVE);
    expect(statSync(p).mode & 0o777).toBe(0o600);
    expect(readPin(p)).toBe(PIN);
    writePin(p, `"${OTHER}"`);
    expect(readPin(p)).toBe(OTHER);
    expect(readdirSync(dir).filter((n) => n.includes(".tmp-"))).toEqual([]);
    // The temp name is random: a stale file left at a pid-only name (a crashed earlier
    // run with the same pid) neither blocks the write nor is written through or removed.
    const tmp = `${p}.tmp-${process.pid}`;
    writeFileSync(tmp, "planted", { mode: 0o600 });
    writePin(p, NEW);
    expect(readPin(p)).toBe(NEW);
    expect(readFileSync(tmp, "utf8")).toBe("planted");
    expect(readdirSync(dir).filter((n) => n.includes(".tmp-"))).toEqual([`state.etag.tmp-${process.pid}`]);
    rmSync(tmp);
    // A pin write that cannot complete is an error, never a silent success.
    expect(() => writePin(join(dir, "no-such-dir", "state.etag"), NEW)).toThrow(/cannot write/);
    chmodSync(p, 0o644);
    expect(() => readPin(p)).toThrow(/readable by group or others/);
    const link = join(dir, "link.etag");
    symlinkSync(p, link);
    expect(() => readPin(link)).toThrow(/symlink/);
  });
});

// Collects console.error lines for the duration of fn (the CLI's progress and ETag records).
async function captureStderr(fn) {
  const lines = [];
  const orig = console.error;
  console.error = (...a) => lines.push(a.join(" "));
  try {
    return { result: await fn().then((v) => ({ v }), (e) => ({ e })), lines };
  } finally {
    console.error = orig;
  }
}

const RECOVERY = /To recover: compare the live ETag with your off-machine record \(only the ETag this machine printed at "== applied; the state is now \.\.\." or its re-pin; never a preflight's pinnedEtag, which is this machine's own pin\); only if this change is yours, run rm -f \S+state\.etag \S+state\.etag\.pending and deploy again with --accept-state-etag <live ETag>/;

describe("keyward-admin applyWithRepin (Guard 6, CTO D1/D2, E1)", () => {
  const paths = () => {
    const p = join(dir, "state.etag");
    return { p, pending: `${p}.pending` };
  };
  const nap = () => {
    const slept = [];
    return { sleep: async (ms) => void slept.push(ms), slept };
  };

  test("a successful apply prints the new ETag, then pins it", async () => {
    const { p, pending } = paths();
    const { result, lines } = await captureStderr(() => applyWithRepin(() => 0, fakeStore({ head: H(`"${NEW}"`) }).store, p, null, dir, nap()));
    expect(result.v).toEqual(H(NEW));
    expect(readPin(p)).toBe(NEW);
    expect(existsSync(pending)).toBe(false);
    expect(lines[0]).toContain(`the state is now ETag ${NEW}, last modified ${LM}`);
  });

  test("after a successful apply, an absent state is its own 'applied, ' error and the pin is unchanged", async () => {
    const { p } = paths();
    writePin(p, PIN);
    await expect(applyWithRepin(() => 0, fakeStore({ head: null }).store, p, PIN, dir, nap())).rejects.toThrow(`applied, but ${STATE_KEY} is absent`);
    expect(readPin(p)).toBe(PIN);
  });

  test("after a successful apply the state is re-read 3 times with backoff; 3 failures say 'applied, ' and name the recovery", async () => {
    const { p } = paths();
    writePin(p, PIN);
    const s = fakeStore({ head: new Error("503 SlowDown") });
    const n = nap();
    const { result, lines } = await captureStderr(() => applyWithRepin(() => 0, s.store, p, PIN, dir, n));
    const err = result.e;
    // Each retry (not the first read) says it is reading and that a held signal waits.
    expect(lines.filter((l) => l.startsWith("== reading the state ETag"))).toEqual([
      "== reading the state ETag (try 2/3); a held signal waits for this",
      "== reading the state ETag (try 3/3); a held signal waits for this",
    ]);
    expect(err.message).toMatch(/^applied, but the state ETag could not be read after 3 tries \(.*503 SlowDown.*\): the pin is unchanged/);
    expect(err.message).toMatch(RECOVERY);
    expect(s.calls).toEqual([`head:${STATE_KEY}`, `head:${STATE_KEY}`, `head:${STATE_KEY}`]);
    expect(n.slept).toEqual([1000, 2000]);
    expect(readPin(p)).toBe(PIN);
  });

  test("a re-read that fails twice and then answers pins the new ETag", async () => {
    const { p } = paths();
    let tries = 0;
    const s = fakeStore({ head: () => (++tries < 3 ? new Error("timeout") : H(NEW)) });
    expect(await applyWithRepin(() => 0, s.store, p, PIN, dir, nap())).toEqual(H(NEW));
    expect(readPin(p)).toBe(NEW);
  });

  test("the ETag is printed before the pin write: a failed write still shows it, says 'applied, ' and names the recovery", async () => {
    const p = join(dir, "no-such-dir", "state.etag");
    const { result, lines } = await captureStderr(() => applyWithRepin(() => 0, fakeStore({ head: H(NEW) }).store, p, null, dir, nap()));
    expect(lines.join("\n")).toContain(`ETag ${NEW}`);
    expect(result.e.message).toMatch(/^applied, but the pin could not be written \(cannot write .*\); the live state is ETag 1234/);
    expect(result.e.message).toMatch(RECOVERY);
  });

  test("a failed apply that left the state unchanged keeps the pin and writes no pending", async () => {
    const { p, pending } = paths();
    writePin(p, PIN);
    await expect(applyWithRepin(() => 1, fakeStore({ head: H(LIVE) }).store, p, PIN, dir)).rejects.toThrow(/terraform apply failed \(exit 1\); the state is unchanged .*the pin is kept/);
    await expect(applyWithRepin(() => 1, fakeStore({ head: null }).store, join(dir, "first.etag"), null, dir)).rejects.toThrow(/state is unchanged \(absent\)/);
    expect(readPin(p)).toBe(PIN);
    expect(existsSync(pending)).toBe(false);
    expect(existsSync(join(dir, "first.etag"))).toBe(false);
  });

  test("the ETag changes between the guard and a failed apply: pending written, pin kept, the next guard refuses", async () => {
    const { p, pending } = paths();
    writePin(p, PIN);
    const world = { etag: LIVE };
    const s = fakeStore({ head: () => H(world.etag) });
    const g = await stateGuard(s.store, readPin(p), undefined, readPin(pending));
    expect(g.pin).toBe(PIN);
    world.etag = OTHER; // a foreign write, then terraform fails (stale plan)
    let err;
    await applyWithRepin(() => 1, s.store, p, g.pin, dir).catch((e) => (err = e));
    expect(err.message).toMatch(/terraform apply failed \(exit 1\) and the state changed \(ETag 9999.*\): recorded in .*state\.etag\.pending, pin kept/);
    expect(readPin(p)).toBe(PIN);
    expect(readPin(pending)).toBe(OTHER);
    expect(statSync(pending).mode & 0o777).toBe(0o600);
    await expect(stateGuard(s.store, readPin(p), undefined, readPin(pending))).rejects.toThrow(/a failed apply changed the state/);
  });

  test("terraform never started (spawn failure): no pin, no pending, no state read", async () => {
    const { p, pending } = paths();
    const s = fakeStore({ head: H(LIVE) });
    await expect(
      applyWithRepin(
        () => {
          throw new AdminError("terraform: spawn terraform ENOENT");
        },
        s.store,
        p,
        null,
        dir,
      ),
    ).rejects.toThrow(/spawn terraform ENOENT/);
    expect(existsSync(p)).toBe(false);
    expect(existsSync(pending)).toBe(false);
    expect(s.calls).toEqual([]);
  });

  test("a failed apply whose state ETag cannot be read keeps the pin and names the recovery", async () => {
    const { p } = paths();
    writePin(p, PIN);
    let err;
    await applyWithRepin(() => 1, fakeStore({ head: new Error("503") }).store, p, PIN, dir, nap()).catch((e) => (err = e));
    expect(err.message).toMatch(/terraform apply failed \(exit 1\), and the state ETag could not be read after 3 tries/);
    expect(err.message).toMatch(RECOVERY);
    expect(readPin(p)).toBe(PIN);
  });

  test("infra is a required argument: without it nothing is applied", async () => {
    const { p } = paths();
    let applied = 0;
    for (const infra of [undefined, null, ""]) {
      await expect(applyWithRepin(() => (applied++, 1), fakeStore({ head: H(LIVE) }).store, p, PIN, infra, nap())).rejects.toThrow(/infra \(the Terraform root\) is required/);
    }
    expect(applied).toBe(0);
  });

  test("a failed apply that left infra/errored.tfstate prints how to push it, remove it and accept", async () => {
    const { p } = paths();
    writePin(p, PIN);
    const infra = mkdtempSync(join(dir, "infra-"));
    let err;
    await applyWithRepin(() => 1, fakeStore({ head: H(LIVE) }).store, p, PIN, infra, nap()).catch((e) => (err = e));
    expect(err.message).not.toContain("errored.tfstate");
    writeFileSync(join(infra, "errored.tfstate"), "{}", { mode: 0o600 });
    for (const head of [H(LIVE), H(OTHER), new Error("503")]) {
      await applyWithRepin(() => 1, fakeStore({ head }).store, p, PIN, infra, nap()).catch((e) => (err = e));
      expect(err.message).toMatch(/^terraform apply failed \(exit 1\)/);
      expect(err.message).toContain(`${join(infra, "errored.tfstate")} exists: terraform could not upload the state it wrote, and that file holds secret values`);
      expect(err.message).toMatch(/Push it first \(terraform state push errored\.tfstate in .*\), then shred -u it, then compare the live ETag/);
      expect(err.message).toContain("--accept-state-etag <live ETag>");
    }
  });
});

describe("keyward-admin signal deferral around apply + re-pin", () => {
  const exitTo = (codes) => (code) => {
    codes.push(code);
    throw new Error(`exit ${code}`);
  };

  test("SIGINT during apply (injected signal source): the re-pin still runs, then exit 130", async () => {
    const p = join(dir, "state.etag");
    writePin(p, PIN);
    const em = new EventEmitter();
    const codes = [];
    let cleaned = 0;
    const s = fakeStore({ head: H(NEW) });
    const run = withSignalCleanup(
      () => cleaned++,
      "plan removed",
      (defer) =>
        defer(
          () =>
            applyWithRepin(
              () => {
                em.emit("SIGINT", "SIGINT"); // terraform got the same Ctrl-C and stopped cleanly
                return 0;
              },
              s.store,
              p,
              PIN,
              dir,
            ),
          "re-pinned before exiting",
        ),
      { signals: em, exit: exitTo(codes) },
    );
    await expect(run).rejects.toThrow("exit 130");
    expect(codes).toEqual([130]);
    expect(readPin(p)).toBe(NEW);
    expect(s.calls).toEqual([`head:${STATE_KEY}`]);
    expect(cleaned).toBeGreaterThan(0);
    expect(em.listenerCount("SIGINT")).toBe(0);
  });

  test("SIGTERM during a failed apply that changed the state: pending recorded, then exit 143", async () => {
    const p = join(dir, "state.etag");
    writePin(p, PIN);
    const em = new EventEmitter();
    const codes = [];
    const s = fakeStore({ head: H(OTHER) });
    const apply = () => {
      em.emit("SIGTERM", "SIGTERM");
      return 1;
    };
    await expect(withSignalCleanup(() => {}, "x", (defer) => defer(() => applyWithRepin(apply, s.store, p, PIN, dir), "y"), { signals: em, exit: exitTo(codes) })).rejects.toThrow("exit 143");
    expect(codes).toEqual([143]);
    expect(readPin(p)).toBe(PIN);
    expect(readPin(`${p}.pending`)).toBe(OTHER);
  });

  test("a held signal with a failing re-pin exits with the real error, never 're-pinned'", async () => {
    const p = join(dir, "state.etag");
    writePin(p, PIN);
    const em = new EventEmitter();
    const codes = [];
    const apply = () => {
      em.emit("SIGINT", "SIGINT");
      return 0;
    };
    const { result, lines } = await captureStderr(() =>
      withSignalCleanup(
        () => {},
        "nothing applied",
        (defer) => defer(() => applyWithRepin(apply, fakeStore({ head: new Error("503 SlowDown") }).store, p, PIN, dir, { sleep: async () => {} }), "re-pinned before exiting"),
        { signals: em, exit: exitTo(codes) },
      ),
    );
    expect(result.e.message).toBe("exit 130");
    expect(codes).toEqual([130]);
    const exitLine = lines.find((l) => l.includes("keyward-admin: SIGINT"));
    expect(exitLine).toMatch(/SIGINT; applied, but the state ETag could not be read after 3 tries \(.*503 SlowDown/);
    expect(exitLine).toContain("To recover:");
    expect(lines.join("\n")).not.toContain("re-pinned before exiting");
    expect(readPin(p)).toBe(PIN);
  });

  test("a held signal after a successful re-pin exits with the success message", async () => {
    const p = join(dir, "state.etag");
    const em = new EventEmitter();
    const codes = [];
    const apply = () => {
      em.emit("SIGTERM", "SIGTERM");
      return 0;
    };
    const { lines } = await captureStderr(() =>
      withSignalCleanup(() => {}, "x", (defer) => defer(() => applyWithRepin(apply, fakeStore({ head: H(NEW) }).store, p, null, dir, { sleep: async () => {} }), "re-pinned before exiting"), {
        signals: em,
        exit: exitTo(codes),
      }),
    );
    expect(codes).toEqual([143]);
    expect(lines.find((l) => l.includes("keyward-admin: SIGTERM"))).toContain("SIGTERM; re-pinned before exiting");
  });

  test("a real self-sent SIGINT during apply is deferred until the re-pin is written", async () => {
    const p = join(dir, "state.etag");
    const codes = [];
    // A macrotask in head() gives the process signal time to be delivered mid-deferral.
    const store = { count: async () => 0, head: () => new Promise((ok) => setTimeout(() => ok(H(NEW)), 100)) };
    const run = withSignalCleanup(
      () => {},
      "plan removed",
      (defer) =>
        defer(
          () =>
            applyWithRepin(
              () => {
                process.kill(process.pid, "SIGINT");
                return 0;
              },
              store,
              p,
              null,
              dir,
            ),
          "re-pinned before exiting",
        ),
      { exit: exitTo(codes) },
    );
    await expect(run).rejects.toThrow("exit 130");
    expect(codes).toEqual([130]);
    expect(readPin(p)).toBe(NEW);
  });

  test("a signal outside a deferral cleans up and exits at once", async () => {
    const em = new EventEmitter();
    const codes = [];
    let cleaned = 0;
    await expect(
      withSignalCleanup(
        () => cleaned++,
        "nothing applied",
        async () => {
          em.emit("SIGHUP", "SIGHUP");
          return "unreached";
        },
        { signals: em, exit: exitTo(codes) },
      ),
    ).rejects.toThrow("exit 129");
    expect(codes).toEqual([129]);
    expect(cleaned).toBeGreaterThan(0);
  });
});

describe("keyward-admin r2StateStore (against a local fake S3)", () => {
  // Serves HEAD /<bucket>/<key> and ListObjectsV2 from a scripted map, on 127.0.0.1 only.
  function fakeS3(routes) {
    const seen = [];
    const srv = Bun.serve({
      hostname: "127.0.0.1",
      port: 0,
      async fetch(req) {
        const u = new URL(req.url);
        seen.push(`${req.method} ${u.pathname}${u.search}`);
        const r = routes(req.method, decodeURIComponent(u.pathname), u.searchParams);
        return r instanceof Promise ? r : r;
      },
    });
    return { srv, seen, url: `http://127.0.0.1:${srv.port}` };
  }
  const listXml = ({ keys, keyCount = keys.length, truncated = false, next }) =>
    `<?xml version="1.0" encoding="UTF-8"?><ListBucketResult><Name>${STATE_BUCKET}</Name>${keyCount === null ? "" : `<KeyCount>${keyCount}</KeyCount>`}<MaxKeys>1000</MaxKeys><IsTruncated>${truncated}</IsTruncated>${next ? `<NextContinuationToken>${next}</NextContinuationToken>` : ""}${keys.map((k) => `<Contents><Key>${k}</Key><Size>1</Size></Contents>`).join("")}</ListBucketResult>`;
  const xml = (body) => new Response(body, { headers: { "content-type": "application/xml" } });

  test("head: one stat; 200 gives the ETag and last-modified time, 404 gives null, any other status throws", async () => {
    const s3 = fakeS3((method, path) => {
      if (path.endsWith("/present")) return new Response(null, { status: 200, headers: { etag: LIVE, "last-modified": "Wed, 09 Dec 2026 10:00:00 GMT", "content-length": "1" } });
      if (path.endsWith("/absent")) return new Response(null, { status: 404 });
      return new Response(null, { status: 403 });
    });
    try {
      const st = r2StateStore("AKSYNTHETIC", "SKSYNTHETIC", s3.url);
      const h = await st.head("present");
      expect(h.etag.replace(/"/g, "")).toBe(PIN);
      expect(h.lastModified).toBe(LM);
      expect(await st.head("absent")).toBeNull();
      await expect(st.head("forbidden")).rejects.toThrow();
      expect(s3.seen.filter((x) => x.startsWith("HEAD")).length).toBe(3); // one round trip each
    } finally {
      s3.srv.stop(true);
    }
  });

  test("count: follows continuation tokens and counts matching keys only", async () => {
    const s3 = fakeS3((method, path, q) =>
      q.get("continuation-token") === "page2"
        ? xml(listXml({ keys: ["env:/prd/keyward/terraform.tfstate"] }))
        : xml(listXml({ keys: ["env:/other/x", "env:/qa/keyward/terraform.tfstate"], truncated: true, next: "page2" })),
    );
    try {
      expect(await r2StateStore("A", "S", s3.url).count("env:/", /^env:\/[^/]+\/keyward\/terraform\.tfstate$/)).toBe(2);
    } finally {
      s3.srv.stop(true);
    }
  });

  test("count: a 2xx listing without KeyCount or IsTruncated, or with a KeyCount that disagrees, throws (never read as empty)", async () => {
    for (const [body, re] of [
      [listXml({ keys: [], keyCount: null }), /the answer has no KeyCount/],
      [listXml({ keys: [], keyCount: 3 }), /KeyCount 3 but 0 keys/],
      [listXml({ keys: ["env:/prd/x"] }).replace(/<IsTruncated>false<\/IsTruncated>/, ""), /the answer has no IsTruncated/],
    ]) {
      const s3 = fakeS3(() => xml(body));
      try {
        await expect(r2StateStore("A", "S", s3.url).count("env:/", /./)).rejects.toThrow(re);
        await expect(stateGuard(r2StateStore("A", "S", s3.url), null)).rejects.toThrow(/never read as empty|cannot read the ETag/);
      } finally {
        s3.srv.stop(true);
      }
    }
  });

  test("a stalled R2 times out instead of hanging", async () => {
    const s3 = fakeS3(() => new Promise(() => {}));
    try {
      const st = r2StateStore("A", "S", s3.url, 50);
      await expect(st.head(STATE_KEY)).rejects.toThrow(/timed out after 50 ms/);
      await expect(st.count("env:/", /./)).rejects.toThrow(/timed out after 50 ms/);
    } finally {
      s3.srv.stop(true);
    }
  });

  test("count: one deadline bounds the whole listing, not just each page", async () => {
    // Every page answers (truncated) after ~30 ms, inside the 50 ms per-request bound;
    // only a deadline shared by all pages (80 ms) stops the listing before 10 pages.
    let page = 0;
    const s3 = fakeS3(() => Bun.sleep(30).then(() => xml(listXml({ keys: ["env:/x"], truncated: true, next: `p${++page}` }))));
    try {
      let err;
      await r2StateStore("A", "S", s3.url, 50, 80).count("env:/", /./).catch((e) => (err = e));
      expect(err?.message).toMatch(/timed out after \d+ ms/);
      const ms = Number(err.message.match(/timed out after (\d+) ms/)[1]);
      expect(ms).toBeLessThanOrEqual(80);
      expect(s3.seen.length).toBeLessThan(10);
    } finally {
      s3.srv.stop(true);
    }
  });

  test("count: more than 10 pages throws", async () => {
    let page = 0;
    const s3 = fakeS3(() => xml(listXml({ keys: ["env:/x"], truncated: true, next: `p${++page}` })));
    try {
      await expect(r2StateStore("A", "S", s3.url).count("env:/", /./)).rejects.toThrow(/more than 10 pages/);
      expect(page).toBe(10);
    } finally {
      s3.srv.stop(true);
    }
  });
});

// --- deployCore / preflightCore / smokeCore driven with fakes (Guards 1, 4, 6; D6-D8) ---
const CREATE_PLAN = {
  resource_changes: [
    { address: "cloudflare_workers_script.keyward", type: "cloudflare_workers_script", change: { actions: ["create"], before: null, after: { migrations: FIRST_MIGRATIONS }, after_unknown: {} } },
  ],
};

// Synthetic values shaped like a Cloudflare API token (40+ of [A-Za-z0-9_-]).
const SYN_DEPLOY_TOKEN = "SYNTHETIC_DEPLOY_TOKEN_".padEnd(40, "0");
const SYN_MINTER_TOKEN = "SYNTHETIC_MINTER_TOKEN_".padEnd(40, "0");
const DELETE_PLAN = {
  resource_changes: [{ address: "cloudflare_workers_script.keyward", type: "cloudflare_workers_script", change: { actions: ["delete"], before: { migrations: FIRST_MIGRATIONS }, after: null, after_unknown: {} } }],
};

// One real Ed25519 pair per role, generated when this file loads (never a literal):
// deployWorld commits their public halves to ADMIN_KEYS and writes the private halves
// 0600 into its home, as an operator's machine after keygen would hold them.
const WORLD_KEYS = { full: await newKeyPair(), lock: await newKeyPair() };
// The pair a rotation moves to (rotation-mode deploy tests).
const WORLD_NEW_KEYS = { full: await newKeyPair(), lock: await newKeyPair() };

// One fake world: every dependency records an event; files live under the test's dir.
function deployWorld(opts = {}) {
  ADMIN_KEYS.full = WORLD_KEYS.full.pubB64;
  ADMIN_KEYS.lock = WORLD_KEYS.lock.pubB64;
  const events = [];
  const base = mkdtempSync(join(dir, "world-"));
  const repo = join(base, "repo");
  const infra = join(repo, "apps", "keyward", "infra");
  mkdirSync(join(infra, ".terraform"), { recursive: true });
  const home = join(base, "home");
  mkdirSync(home, { recursive: true, mode: 0o700 });
  if (opts.adminKeys !== false) {
    writeFileSync(join(home, "admin-full.key"), `${WORLD_KEYS.full.privB64}\n`, { mode: 0o600 });
    writeFileSync(join(home, "admin-lock.key"), `${WORLD_KEYS.lock.privB64}\n`, { mode: 0o600 });
  }
  // rotation: the .new pair is in the home and its public keys are committed (PR merged).
  if (opts.rotation) {
    writeFileSync(join(home, "admin-full.key.new"), `${WORLD_NEW_KEYS.full.privB64}\n`, { mode: 0o600 });
    writeFileSync(join(home, "admin-lock.key.new"), `${WORLD_NEW_KEYS.lock.privB64}\n`, { mode: 0o600 });
    ADMIN_KEYS.full = WORLD_NEW_KEYS.full.pubB64;
    ADMIN_KEYS.lock = WORLD_NEW_KEYS.lock.pubB64;
  }
  // $XDG_RUNTIME_DIR/keyward/{deploy,minter}-token: the only token paths deploy accepts.
  const xdg = join(base, "xdg");
  const rt = join(xdg, "keyward");
  mkdirSync(rt, { recursive: true, mode: 0o700 });
  const deployFile = join(rt, "deploy-token");
  const minterFile = join(rt, "minter-token");
  writeFileSync(deployFile, SYN_DEPLOY_TOKEN, { mode: 0o600 });
  writeFileSync(minterFile, SYN_MINTER_TOKEN, { mode: 0o600 });
  if (opts.pin) writePin(join(home, "state.etag"), opts.pin);
  const state = { etag: opts.etag ?? null };
  const tfEnvs = [];
  const curlEnvs = [];
  const audits = [];
  const gitArgs = [];
  const gitEnvs = [];
  const shArgs = [];
  const dopplerCalls = [];
  const storeCreds = [];
  const signals = new EventEmitter();
  const exitCodes = [];
  const overrides = opts.run ?? {};
  let verifies = 0;
  const d = {
    env: { PATH: "/usr/bin:/bin", XDG_RUNTIME_DIR: xdg, KEYWARD_DEPLOY_TOKEN_FILE: deployFile, ...(opts.env ?? {}) },
    repo,
    infra,
    home,
    cwd: () => opts.cwd ?? repo,
    need: (c) => events.push(`need:${c}`),
    run: (cmd0, args0, o = {}) => {
      // The apply runs as sh -c 'trap "" HUP; exec terraform "$@"' sh apply ...: it is a terraform event.
      let cmd = cmd0;
      let args = args0;
      if (cmd0 === "sh") {
        shArgs.push(args0);
        cmd = "terraform";
        args = args0.slice(3);
      }
      if (cmd === "git") gitArgs.push(args), gitEnvs.push(o.env);
      const sub = cmd === "terraform" ? args[0] : cmd === "git" ? args[4] : "";
      const key = sub ? `${cmd} ${sub}` : cmd;
      events.push(`run:${key}`);
      if (cmd === "terraform") tfEnvs.push(o.env);
      if (cmd === "curl") curlEnvs.push(o.env);
      if (cmd === "bash") {
        const h = o.env?.HOME;
        audits.push({ env: o.env, mode: h && existsSync(h) ? statSync(h).mode & 0o777 : null, entries: h && existsSync(h) ? readdirSync(h) : null });
      }
      if (overrides[key]) return overrides[key](args, { state, signals });
      if (cmd === "git") return { status: 0, stdout: sub === "rev-parse" ? "abc123" : "" };
      if (cmd === "curl") return { status: 0, stdout: events.includes("run:terraform apply") ? "200" : "404" };
      if (key === "terraform plan") return { status: 2, stdout: "" };
      if (key === "terraform show" && args[1] === "-json") return { status: 0, stdout: JSON.stringify(CREATE_PLAN) };
      if (key === "terraform apply") {
        state.etag = NEW;
        return { status: 0, stdout: "" };
      }
      return { status: 0, stdout: "" };
    },
    fetch: async (url) => {
      const u = String(url);
      if (u.endsWith("/tokens/verify")) {
        events.push("fetch:verify");
        return Response.json({ result: { status: opts.verifyStatus ?? "active", id: `tok${++verifies}` } });
      }
      if (u.endsWith("/cdn-cgi/trace")) {
        events.push("fetch:trace");
        return new Response(opts.trace ?? TRACE_OK, { status: opts.traceStatus ?? 200 });
      }
      events.push(`fetch:${u}`);
      return new Response("unexpected", { status: 500 });
    },
    dopplerGet: (project, config, name) => {
      events.push(`doppler:${name}`);
      dopplerCalls.push({ project, config, name });
      if (opts.dopplerError) throw opts.dopplerError;
      if (opts.denyPrivileged && project === "soleur-infra-privileged") {
        throw new Unmeasured(`doppler: denied ${name} from ${project}/${config}`);
      }
      if (name === "KEYWARD_CF_ACCOUNT_ID") return opts.account ?? CF_ACCOUNT_ID;
      return `SYNTHETIC-${project}/${config}/${name}`;
    },
    store: (accessKeyId, secretAccessKey) => {
      storeCreds.push({ accessKeyId, secretAccessKey });
      return {
        count: async (prefix, match) => {
          events.push("store:count");
          if (opts.listError) throw new Error("403 AccessDenied");
          return (opts.keys ?? []).filter((k) => k.startsWith(prefix) && match.test(k)).length;
        },
        head: async () => {
          events.push("store:head");
          return state.etag ? H(`"${state.etag}"`) : null;
        },
      };
    },
    ttyLine: async () => {
      events.push("tty");
      if (opts.onConfirm) opts.onConfirm(state);
      return opts.answer ?? "deploy keyward";
    },
    sleep: async () => events.push("sleep"),
    statusJson: async () => {
      events.push("status");
      return {};
    },
    smoke: async (o) => {
      events.push(`smoke:pq=${o.pq}${o.retrySignature ? ",retry" : ""}`);
      if (opts.smokeError) throw opts.smokeError;
    },
    promote: async (o) => {
      events.push(`promote:retry=${o.retry}`);
      if (opts.promoteError) throw opts.promoteError;
    },
    signals,
    exit: (code) => {
      exitCodes.push(code);
      events.push(`exit:${code}`);
      throw new Error(`exit ${code}`);
    },
  };
  return { d, events, state, tfEnvs, curlEnvs, audits, gitArgs, gitEnvs, shArgs, dopplerCalls, storeCreds, deployFile, minterFile, home, infra, repo, xdg, exitCodes, signals };
}

const KEY_EVENT = /^(doppler:KEYWARD_CF_ACCOUNT_ID|fetch:.*|run:bash|run:curl|store:.*|run:terraform (init|plan|show|apply)|tty|smoke:.*|promote:.*|exit:.*)$/;
const keyEvents = (events) => events.filter((e) => KEY_EVENT.test(e));
const anyTerraform = (events) => events.some((e) => e.startsWith("run:terraform"));

describe("keyward-admin deployCore wiring (Guards 1, 4, 6)", () => {
  test("first deploy: the guards run in order, then init, plan, confirm, re-check, apply, re-pin, post-apply PQ, smoke", async () => {
    const w = deployWorld();
    await deployCore({ "minter-token-file": w.minterFile }, w.d);
    expect(keyEvents(w.events)).toEqual([
      "doppler:KEYWARD_CF_ACCOUNT_ID",
      "fetch:verify",
      "fetch:verify",
      "run:bash",
      "fetch:trace",
      "run:curl",
      "store:head",
      "store:count",
      "run:terraform init",
      "run:terraform plan",
      "run:terraform show",
      "run:terraform show",
      "tty",
      "store:head",
      "run:terraform apply",
      "store:head",
      "run:curl",
      "smoke:pq=false",
    ]);
    // The tool checks come after the environment checks and before anything else.
    expect(w.events.slice(0, 6)).toEqual(["need:terraform", "need:doppler", "need:git", "need:bash", "need:jq", "need:curl"]);
    expect(readPin(join(w.home, "state.etag"))).toBe(NEW);
    expect(existsSync(join(w.infra, ".terraform"))).toBe(false);
  });

  test("a pinned redeploy checks the pin with one head and no listing", async () => {
    const w = deployWorld({ pin: PIN, etag: PIN });
    await deployCore({}, w.d);
    expect(keyEvents(w.events).filter((e) => e.startsWith("store:"))).toEqual(["store:head", "store:head", "store:head"]);
    expect(readPin(join(w.home, "state.etag"))).toBe(NEW);
  });

  test("terraform gets exactly the minimal environment: no account or zone variable, no ~/.aws, HOME is the plan dir", async () => {
    const w = deployWorld();
    await deployCore({ "minter-token-file": w.minterFile }, w.d);
    expect(w.tfEnvs.length).toBe(5); // init, plan, show -json, show, apply
    for (const env of w.tfEnvs) {
      expect(Object.keys(env).sort()).toEqual([
        "AWS_ACCESS_KEY_ID",
        "AWS_CONFIG_FILE",
        "AWS_SECRET_ACCESS_KEY",
        "AWS_SHARED_CREDENTIALS_FILE",
        "HOME",
        "PATH",
        "TF_CLI_CONFIG_FILE",
        "TF_INPUT",
        "TF_IN_AUTOMATION",
        "TF_VAR_doppler_token_tf",
        "TF_VAR_keyward_cf_deploy_token",
        "TF_VAR_keyward_cf_minter_token",
      ]);
      expect([env.TF_CLI_CONFIG_FILE, env.AWS_CONFIG_FILE, env.AWS_SHARED_CREDENTIALS_FILE]).toEqual(["/dev/null", "/dev/null", "/dev/null"]);
      expect(env.HOME).not.toBe(homedir());
      expect(env.HOME.startsWith(join(tmpdir(), "keyward-plan-"))).toBe(true);
      expect(env.HOME).toBe(w.tfEnvs[0].HOME);
    }
    expect(existsSync(w.tfEnvs[0].HOME)).toBe(false); // removed on exit
  });

  test("deployCore reads Tier-B write-capable TF_STATE_AWS_* from soleur-infra-privileged/prd and passes them to store and terraform (#13822, CTO T3)", async () => {
    const w = deployWorld({ pin: PIN, etag: PIN });
    await deployCore({}, w.d);
    expect(w.dopplerCalls).toEqual([
      { project: "soleur", config: "prd_terraform", name: "KEYWARD_CF_ACCOUNT_ID" },
      { project: "soleur-infra-privileged", config: "prd", name: "TF_STATE_AWS_ACCESS_KEY_ID" },
      { project: "soleur-infra-privileged", config: "prd", name: "TF_STATE_AWS_SECRET_ACCESS_KEY" },
      { project: "soleur-infra-privileged", config: "prd", name: "DOPPLER_TOKEN_TF" },
    ]);
    expect(w.dopplerCalls.some((c) => c.name === "AWS_ACCESS_KEY_ID" || c.name === "AWS_SECRET_ACCESS_KEY")).toBe(false);
    expect(w.storeCreds).toEqual([
      {
        accessKeyId: "SYNTHETIC-soleur-infra-privileged/prd/TF_STATE_AWS_ACCESS_KEY_ID",
        secretAccessKey: "SYNTHETIC-soleur-infra-privileged/prd/TF_STATE_AWS_SECRET_ACCESS_KEY",
      },
    ]);
    expect(w.tfEnvs.length).toBeGreaterThan(0);
    for (const env of w.tfEnvs) {
      expect(env.AWS_ACCESS_KEY_ID).toBe("SYNTHETIC-soleur-infra-privileged/prd/TF_STATE_AWS_ACCESS_KEY_ID");
      expect(env.AWS_SECRET_ACCESS_KEY).toBe("SYNTHETIC-soleur-infra-privileged/prd/TF_STATE_AWS_SECRET_ACCESS_KEY");
    }
  });

  test("apply runs with SIGHUP ignored: exactly sh -c 'trap \"\" HUP; exec terraform \"$@\"' sh apply -input=false <plan>", async () => {
    const w = deployWorld();
    await deployCore({}, w.d);
    expect(w.shArgs.length).toBe(1);
    const [a] = w.shArgs;
    expect(a.slice(0, 6)).toEqual(["-c", 'trap "" HUP; exec terraform "$@"', "sh", "apply", "-input=false", join(w.tfEnvs[0].HOME, "tfplan")]);
    expect(a.length).toBe(6);
    expect(APPLY_NOHUP).toEqual(["-c", 'trap "" HUP; exec terraform "$@"', "sh"]);
    // The mechanism itself: a SIGHUP sent to the exec'd program is ignored.
    const r = spawnSync("sh", [APPLY_NOHUP[0], APPLY_NOHUP[1].replace("exec terraform", "exec sh"), "sh", "-c", 'kill -HUP $$; echo alive'], { encoding: "utf8" });
    expect(r.stdout.trim()).toBe("alive");
  });

  test("curl gets a minimal environment, never the deploy's tokens or the caller's whole env", async () => {
    const w = deployWorld({ env: { AWS_SECRET_ACCESS_KEY: "synthetic", SOME_SECRET: "x" } });
    await deployCore({}, w.d);
    expect(w.curlEnvs.length).toBe(2);
    for (const env of w.curlEnvs) expect(Object.keys(env).sort()).toEqual(["HOME", "PATH", "XDG_RUNTIME_DIR"]);
  });

  test("the plan is checked before it is shown or confirmed: a delete is refused with no terminal and no apply", async () => {
    const w = deployWorld({ run: { "terraform show": (a) => ({ status: 0, stdout: a[1] === "-json" ? JSON.stringify(DELETE_PLAN) : "" }) } });
    await expect(deployCore({}, w.d)).rejects.toThrow(/^refusing this plan: the plan would delete cloudflare_workers_script\.keyward/);
    expect(w.events.filter((e) => e === "run:terraform show")).toEqual(["run:terraform show"]);
    expect(w.events).not.toContain("tty");
    expect(w.events).not.toContain("run:terraform apply");
  });

  // Every refusal is anchored at the start of the message (^ or full-string), so a prefix such as
  // "do not " in front of an instruction reds.
  test.each([
    [1, /^custody audit exit 1: it flagged holders/],
    [78, /^custody audit exit 78: it refused to run with shell tracing on while holding the token; run it without -x or SHELLOPTS=xtrace$/],
    [2, /^custody audit exit 2: it could not measure custody/],
    [3, /^custody audit exit 3: it could not measure custody/],
    [127, /^custody audit exit 127: it could not measure custody/],
  ])("a custody audit exiting %d refuses before the PQ check and any terraform argv", async (code, re) => {
    const w = deployWorld({ run: { bash: () => ({ status: code, stdout: "" }) } });
    await expect(deployCore({}, w.d)).rejects.toThrow(re);
    expect(keyEvents(w.events).at(-1)).toBe("run:bash");
    expect(w.events).not.toContain("fetch:trace");
    expect(anyTerraform(w.events)).toBe(false);
  });

  const unmeasuredTail =
    'If "custody-audit: unclassified" lines are above, paste them into a session that prepares the classification PR for apps/keyward/bin/keyward-custody-names.json: ' +
    "add each unclassified name to custody (no research needed), or to safe only with a cited Cloudflare source; " +
    "a renamed group the deploy or watch token needs keeps the class of the name it replaces (a custody group stays custody). " +
    "Merge it, then update this checkout to origin/main. " +
    "If a name listing was refused (error 9109), the deploy token lacks the read group that listing needs (Account API Tokens Read for tokens/permission_groups, Account Settings Read for iam/permission_groups); " +
    "re-minting the same shape gives the same refusal: the fix is a keyward-mint.js deploy-group change in its own PR (README, Custody names, Recovery cycle). " +
    "A response-shape failure (a member without roles, an incomplete result_info or page count) is a code fix in keyward-custody-audit.sh, not a classification PR. " +
    "Then revoke this attempt's tokens with keyward-revoke.js, mint a new deploy token and re-run (README, Custody; Deploy token lifecycle)";
  const unmeasuredHead = (how) => `custody audit ${how}: it could not measure custody, so nothing was checked. `;

  test.each([
    [2, ""],
    [3, ""],
    [
      127,
      "Exit 127 means a command the audit calls (bash names it above) is missing from PATH: install it and re-run. ",
    ],
  ])("a custody audit exiting %d names the classification file, the recovery cycle and the revoke step (full message)", async (code, cause) => {
    const w = deployWorld({ run: { bash: () => ({ status: code, stdout: "" }) } });
    const err = await deployCore({}, w.d).then(() => null, (e) => e);
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toBe(unmeasuredHead(`exit ${code}`) + cause + unmeasuredTail);
  });

  test.each([
    [null, "SIGKILL"],
    [1, "SIGKILL"],
    [1, "SIGTERM"],
  ])("a custody audit killed by a signal (status %p, %s) is could-not-measure, never flagged holders", async (status, signal) => {
    const w = deployWorld({ run: { bash: () => ({ status, signal, stdout: "" }) } });
    const err = await deployCore({}, w.d).then(() => null, (e) => e);
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toBe(unmeasuredHead(`killed by ${signal}`) + unmeasuredTail);
    expect(err.message).not.toContain("flagged holders");
    expect(keyEvents(w.events).at(-1)).toBe("run:bash");
    expect(anyTerraform(w.events)).toBe(false);
  });

  test("a custody audit exiting 1 says only a real KEK custodian belongs in custodians (full message)", async () => {
    const w = deployWorld({ run: { bash: () => ({ status: 1, stdout: "" }) } });
    const err = await deployCore({}, w.d).then(() => null, (e) => e);
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toBe(
      "custody audit exit 1: it flagged holders above; narrow or remove each one before deploying. " +
        "Name a member in custodians only if they are a real KEK custodian (README, Custody)",
    );
  });

  test("run() reports the killing signal, and null when the command exited", () => {
    const killed = runCommand("sh", ["-c", "kill -KILL $$"], { capture: true });
    expect(killed.signal).toBe("SIGKILL");
    expect(killed.status).toBe(1);
    expect(runCommand("sh", ["-c", "exit 3"], { capture: true })).toEqual({ status: 3, stdout: "", signal: null });
  });

  test("the custody audit runs with a fresh, empty 0700 HOME (no ~/.jq), removed afterwards", async () => {
    const w = deployWorld();
    await deployCore({}, w.d);
    expect(w.audits.length).toBe(1);
    const { env, mode, entries } = w.audits[0];
    expect(env.HOME).not.toBe(homedir());
    expect(env.HOME.startsWith(join(tmpdir(), "keyward-audit-"))).toBe(true);
    expect([mode, entries]).toEqual([0o700, []]);
    expect(env.HOME).not.toBe(w.tfEnvs[0].HOME);
    expect(existsSync(env.HOME)).toBe(false);
    // The audit's exit-1 guarantee assumes no BASH_ENV, PS4 or SHELLOPTS reaches it: pin the exact env.
    expect(Object.keys(env).sort()).toEqual([
      "CF_ACCOUNT_ID",
      "CF_AUDIT_TOKEN",
      "HOME",
      "KEYWARD_ALLOW_TOKEN_IDS",
      "KEYWARD_CUSTODIANS_FILE",
      "PATH",
    ]);
  });

  test("a failed deploy apply that left infra/errored.tfstate names the file and the push, shred, accept recovery", async () => {
    let infra;
    const w = deployWorld({
      pin: PIN,
      etag: PIN,
      run: {
        "terraform apply": (a, { state }) => {
          writeFileSync(join(infra, "errored.tfstate"), "{}", { mode: 0o600 });
          state.etag = OTHER;
          return { status: 1, stdout: "" };
        },
      },
    });
    infra = w.infra;
    let err;
    await deployCore({}, w.d).catch((e) => (err = e));
    expect(err?.message).toMatch(/^terraform apply failed \(exit 1\) and the state changed/);
    expect(err.message).toContain(`${join(w.infra, "errored.tfstate")} exists: terraform could not upload the state it wrote, and that file holds secret values`);
    expect(err.message).toMatch(/Push it first \(terraform state push errored\.tfstate in .*\), then shred -u it, then compare the live ETag/);
    expect(err.message).toContain("--accept-state-etag <live ETag>");
    expect(readPin(join(w.home, "state.etag"))).toBe(PIN);
    expect(readPin(join(w.home, "state.etag.pending"))).toBe(OTHER);
  });

  test("E8: a huge token status from Cloudflare is quoted capped at 200 code points", async () => {
    const w = deployWorld({ verifyStatus: `\u009b${"s".repeat(5000)}` });
    const e = await deployCore({}, w.d).then(() => undefined, (x) => x);
    const m = e?.message.match(/^token verify failed \(HTTP 200, token status (.*)\): refusing$/);
    expect(m?.[1]).toBe(`"\\u009b${"s".repeat(193)}`);
    expect(Array.from(m[1]).length).toBe(200);
  });

  test("a token that verifies as not active refuses before the custody audit", async () => {
    const w = deployWorld({ verifyStatus: "disabled" });
    await expect(deployCore({}, w.d)).rejects.toThrow(/token verify failed \(HTTP 200, token status "disabled"\): refusing/);
    expect(w.events).not.toContain("run:bash");
    expect(anyTerraform(w.events)).toBe(false);
  });

  test.each([
    ["HTTPS_PROXY (injected env)", { env: { HTTPS_PROXY: "http://proxy.invalid:3128" } }, /HTTPS_PROXY/],
    ["BUN_CONFIG_VERBOSE_FETCH", { env: { BUN_CONFIG_VERBOSE_FETCH: "curl" } }, /BUN_CONFIG_VERBOSE_FETCH/],
    ["a KEYWARD_URL other than ORIGIN", { env: { KEYWARD_URL: "https://example.invalid" } }, /differs from the committed ORIGIN/],
  ])("the environment check runs first: %s refuses before any tool, token, Doppler or network call", async (_, opts, re) => {
    const w = deployWorld(opts);
    await expect(deployCore({}, w.d)).rejects.toThrow(re);
    expect(w.events).toEqual([]);
    expect(existsSync(w.deployFile)).toBe(true);
  });

  test("the default process.env is what deployCore's caller passes: HTTPS_PROXY there refuses with zero calls", async () => {
    await withProcessEnv({ HTTPS_PROXY: "http://proxy.invalid:3128" }, async () => {
      const w = deployWorld();
      w.d.env = process.env;
      await expect(deployCore({}, w.d)).rejects.toThrow(/HTTPS_PROXY/);
      expect(w.events).toEqual([]);
    });
  });

  test("realDeps hands deploy, preflight and smoke the process environment itself, unfiltered", () => {
    expect(realDeps().env).toBe(process.env);
  });

  test.each([
    ["the Doppler account tripwire", { account: OTHER_ACCOUNT }, /is not the committed dedicated account/, "doppler:KEYWARD_CF_ACCOUNT_ID"],
    ["the PQ trace", { trace: traceWith("kex", "X25519") }, /not post-quantum/, "fetch:trace"],
    ["the PQ handshake", { run: { curl: () => ({ status: 35, stdout: "000" }) } }, /curl_exit=35/, "run:curl"],
    ["the state guard (pin mismatch)", { pin: PIN, etag: OTHER }, /someone else wrote the state/, "store:head"],
    ["the state guard (failed list)", { listError: true }, /never read as empty/, "store:count"],
  ])("a refusing %s stops before any terraform argv and removes the token files", async (_, opts, re, last) => {
    const w = deployWorld(opts);
    await expect(deployCore({ "minter-token-file": w.minterFile }, w.d)).rejects.toThrow(re);
    expect(anyTerraform(w.events)).toBe(false);
    expect(keyEvents(w.events).at(-1)).toBe(last);
    expect(existsSync(w.deployFile)).toBe(false);
    expect(existsSync(w.minterFile)).toBe(false);
  });

  test("the state changes between the guard and the typed confirm: refused before apply", async () => {
    const w = deployWorld({ pin: PIN, etag: PIN, onConfirm: (s) => (s.etag = OTHER) });
    await expect(deployCore({}, w.d)).rejects.toThrow(/the state changed after the guard/);
    expect(w.events).toContain("run:terraform plan");
    expect(w.events).not.toContain("run:terraform apply");
    expect(readPin(join(w.home, "state.etag"))).toBe(PIN);
  });

  test("a declined confirm applies nothing", async () => {
    const w = deployWorld({ answer: "no" });
    await expect(deployCore({}, w.d)).rejects.toThrow(/not confirmed; nothing applied/);
    expect(w.events).not.toContain("run:terraform apply");
  });

  test("no changes: no confirm, no apply, smoke with its own PQ check", async () => {
    const w = deployWorld({ run: { "terraform plan": () => ({ status: 0, stdout: "" }) } });
    await deployCore({}, w.d);
    expect(keyEvents(w.events).slice(-3)).toEqual(["run:terraform init", "run:terraform plan", "smoke:pq=true"]);
  });

  test("anything failing after a successful apply says 'applied, ' (exit 1, also for a keyward refusal)", async () => {
    for (const smokeError of [new AdminError("/health: {}"), new AdminRefusal(401, "signature"), new TypeError("fetch failed")]) {
      const w = deployWorld({ smokeError });
      let err;
      await deployCore({}, w.d).catch((e) => (err = e));
      expect(err.message).toMatch(/^applied, but the post-apply check failed \(.+\): the Worker is live; re-run keyward-admin smoke, not deploy$/);
      expect(exitCodeFor(err)).toBe(1);
    }
    const w = deployWorld({ run: { curl: (a, { state }) => (state.etag === NEW ? { status: 59, stdout: "000" } : { status: 0, stdout: "404" }) } });
    await expect(deployCore({}, w.d)).rejects.toThrow(/^applied, but no X25519MLKEM768 handshake \(curl_exit=59\)/);
  });

  test("SIGINT during apply: the re-pin is written, then exit 130; smoke never runs; token files removed", async () => {
    const w = deployWorld({
      run: {
        "terraform apply": (a, { state, signals }) => {
          signals.emit("SIGINT", "SIGINT");
          state.etag = NEW;
          return { status: 0, stdout: "" };
        },
      },
    });
    await expect(deployCore({ "minter-token-file": w.minterFile }, w.d)).rejects.toThrow("exit 130");
    expect(w.exitCodes).toEqual([130]);
    expect(readPin(join(w.home, "state.etag"))).toBe(NEW);
    expect(w.events.filter((e) => e.startsWith("smoke"))).toEqual([]);
    expect(existsSync(w.deployFile)).toBe(false);
    expect(existsSync(w.minterFile)).toBe(false);
  });

  test("--accept-state-etag with a pending ETag re-pins it and removes the pending file", async () => {
    const w = deployWorld({ pin: PIN, etag: OTHER });
    writePin(join(w.home, "state.etag.pending"), OTHER);
    await deployCore({ "accept-state-etag": OTHER }, w.d);
    expect(existsSync(join(w.home, "state.etag.pending"))).toBe(false);
    expect(readPin(join(w.home, "state.etag"))).toBe(NEW);
  });
});

describe("keyward-admin deploy key mode (CTO F2, G1, H1, H2, H7)", () => {
  const ROTATION_ORDER_TAIL = ["tty", "store:head", "run:terraform apply", "store:head", "run:curl", "promote:retry=true", "smoke:pq=false,retry"];
  const noTokenRead = (w) => existsSync(w.deployFile) && !w.events.some((e) => e.startsWith("doppler:") || e.startsWith("fetch:"));
  async function deployMsg(w, f = {}) {
    let err;
    const { lines } = await captureStderr(() => deployCore(f, w.d).catch((e) => (err = e)));
    return { err, lines };
  }

  test("normal mode is unchanged: no promote, smoke without retry", async () => {
    const w = deployWorld();
    const { err, lines } = await deployMsg(w);
    expect(err).toBeUndefined();
    expect(keyEvents(w.events).slice(-3)).toEqual(["store:head", "run:curl", "smoke:pq=false"]);
    expect(lines.join("\n")).not.toMatch(/rotation mode/);
  });

  test("rotation mode: announced before the confirm; apply, re-pin, post-apply PQ, promote, smoke (with the signature retry)", async () => {
    const w = deployWorld({ rotation: true });
    const { err, lines } = await deployMsg(w);
    expect(err).toBeUndefined();
    expect(keyEvents(w.events).slice(-ROTATION_ORDER_TAIL.length)).toEqual(ROTATION_ORDER_TAIL);
    const i = lines.findIndex((l) => l === "rotation mode: deploy will promote admin-full.key.new and admin-lock.key.new after the apply");
    expect(i).toBeGreaterThanOrEqual(0);
  });

  test("a lost-key rotation (no current admin keys at all) deploys in rotation mode: no pre-apply step loads admin-full.key", async () => {
    const w = deployWorld({ adminKeys: false, rotation: true });
    expect(existsSync(join(w.home, "admin-full.key"))).toBe(false);
    const { err } = await deployMsg(w);
    expect(err).toBeUndefined();
    expect(w.events).toContain("promote:retry=true");
  });

  test("normal mode allows an absent admin-lock.key (it may live off this machine)", async () => {
    const w = deployWorld();
    rmSync(join(w.home, "admin-lock.key"));
    expect((await deployMsg(w)).err).toBeUndefined();
  });

  test.each([
    ["admin-full.key matches no committed key", (w) => writeFileSync(join(w.home, "admin-full.key"), `${WORLD_NEW_KEYS.full.privB64}\n`), /admin-full\.key does not match/],
    // F51: the missing key names its next step.
    ["no admin-full.key and no .new", (w) => rmSync(join(w.home, "admin-full.key")), /missing: \S+admin-full\.key \(restore it from the password manager \(keyward\/admin-full\.key\); if the key is lost, run rotate-admin-keys; if it is elsewhere, set KEYWARD_HOME to the directory that holds it\)/],
    ["a present admin-lock.key that matches nothing", (w) => writeFileSync(join(w.home, "admin-lock.key"), `${WORLD_NEW_KEYS.lock.privB64}\n`), /admin-lock\.key does not match/],
    // F6: a lone .new that matches nothing committed names both repairs.
    ["half a .new pair", (w) => writeFileSync(join(w.home, "admin-full.key.new"), `${WORLD_NEW_KEYS.full.privB64}\n`, { mode: 0o600 }), /half a key pair: \S+admin-full\.key\.new exists without \S+admin-lock\.key\.new .*if the rotation PR is merged, update this checkout to origin\/main and re-run; if it is not, delete \S+admin-full\.key\.new and re-run rotate-admin-keys/],
    ["a .new pair that matches nothing committed (PR not merged)", (w) => {
      writeFileSync(join(w.home, "admin-full.key.new"), `${WORLD_NEW_KEYS.full.privB64}\n`, { mode: 0o600 });
      writeFileSync(join(w.home, "admin-lock.key.new"), `${WORLD_NEW_KEYS.lock.privB64}\n`, { mode: 0o600 });
    }, /do not match the committed ADMIN_KEYS/],
  ])("normal checkout, %s: refused before any token read or terraform command", async (_, edit, re) => {
    const w = deployWorld();
    edit(w);
    const { err } = await deployMsg(w);
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toMatch(re);
    expect(err.message).not.toContain(PROMOTE_CMD);
    expect(anyTerraform(w.events)).toBe(false);
    expect(noTokenRead(w)).toBe(true);
  });

  test.each([
    ["half-promoted (full renamed, lock still .new)", (w) => {
      linkSync(join(w.home, "admin-full.key"), join(w.home, "admin-full.key.old"));
      renameSync(join(w.home, "admin-full.key.new"), join(w.home, "admin-full.key"));
    }, true],
    ["a promote stopped after its link (resume)", (w) => linkSync(join(w.home, "admin-full.key"), join(w.home, "admin-full.key.old")), true],
    ["an .old beside a .new that is not its current file", (w) => writeFileSync(join(w.home, "admin-lock.key.old"), `${WORLD_KEYS.full.privB64}\n`, { mode: 0o600 }), false],
    ["only one .new matches", (w) => writeFileSync(join(w.home, "admin-lock.key.new"), `${WORLD_KEYS.full.privB64}\n`), false],
    // F5 / RV8: a lost-key rotation interrupted between the keys is half-promoted, not half a pair.
    ["a lost-key rotation interrupted between the keys (full promoted by its rename, lock .new pending)", (w) => {
      rmSync(join(w.home, "admin-full.key"));
      renameSync(join(w.home, "admin-full.key.new"), join(w.home, "admin-full.key"));
      rmSync(join(w.home, "admin-lock.key"));
    }, true],
    // F6 / RV8: a lone .new that matches the committed key: restore its partner, never delete it.
    ["a lone .new that matches the committed key", (w) => rmSync(join(w.home, "admin-lock.key.new")), false],
  ])("rotation checkout, %s: refused before any token read or terraform command", async (_, edit, promote) => {
    const w = deployWorld({ rotation: true });
    edit(w);
    const { err } = await deployMsg(w);
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toMatch(/^refusing to deploy: /);
    expect(err.message.includes(`run ${PROMOTE_CMD}`)).toBe(promote);
    expect(err.message).not.toMatch(/delete [^ ,;]*\.key\.new/);
    if (_ === "a lone .new that matches the committed key")
      expect(err.message).toMatch(/half a key pair: \S+admin-full\.key\.new matches the committed key but \S+admin-lock\.key\.new is missing: restore \S+admin-lock\.key\.new from the password-manager entry holding the key committed in config\.js/);
    expect(anyTerraform(w.events)).toBe(false);
    expect(noTokenRead(w)).toBe(true);
  });

  // E1d: deploy's missing or non-matching key gets the same repair as a missing key elsewhere:
  // with a rotation in flight (a key done, its .old kept) it names --promote.
  test.each([
    ["the full key done, the lock key not matching", (w) => {
      writeFileSync(join(w.home, "admin-full.key.old"), `${WORLD_NEW_KEYS.full.privB64}\n`, { mode: 0o600 });
      writeFileSync(join(w.home, "admin-lock.key"), `${WORLD_NEW_KEYS.lock.privB64}\n`, { mode: 0o600 });
    }],
    ["the lock key done, the full key missing", (w) => {
      rmSync(join(w.home, "admin-full.key"));
      writeFileSync(join(w.home, "admin-lock.key.old"), `${WORLD_NEW_KEYS.lock.privB64}\n`, { mode: 0o600 });
    }],
  ])("E1d: %s: refused before any token read, naming --promote", async (_, edit) => {
    const w = deployWorld();
    edit(w);
    const { err } = await deployMsg(w);
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toMatch(/^refusing to deploy: (\S+admin-lock\.key does not match the committed ADMIN_KEYS\.lock|missing: \S+admin-full\.key) \(a rotation is in progress \(\S+\.key\.old\): /);
    expect(err.message).toContain(`run ${PROMOTE_CMD} (it resumes`);
    expect(anyTerraform(w.events)).toBe(false);
    expect(noTokenRead(w)).toBe(true);
  });

  test("leftover .old files of a finished rotation do not block a normal deploy", async () => {
    const w = deployWorld();
    writeFileSync(join(w.home, "admin-full.key.old"), `${WORLD_NEW_KEYS.full.privB64}\n`, { mode: 0o600 });
    writeFileSync(join(w.home, "admin-lock.key.old"), `${WORLD_NEW_KEYS.lock.privB64}\n`, { mode: 0o600 });
    expect((await deployMsg(w)).err).toBeUndefined();
    expect(w.events).not.toContain("promote:retry=true");
  });

  test("rotation mode: a failed promote after the apply says 'applied, but' and names rotate-admin-keys --promote, quoting the CLI's own text whole (F29)", async () => {
    // Longer than sanitizeRemote's 200-character cap: the remedy at its end must survive.
    const own = `the Worker still refuses admin-full.key.new after 60 s (7 tries 10 s apart); ${"padding ".repeat(20)}re-run ${PROMOTE_CMD} in a minute; nothing renamed`;
    expect(own.length).toBeGreaterThan(200);
    const w = deployWorld({ rotation: true, promoteError: new AdminError(own) });
    const { err } = await deployMsg(w);
    expect(err.message).toBe(`applied, but promote failed (${own}): the Worker is live; run ${PROMOTE_CMD}, then keyward-admin smoke`);
    expect(err.message).not.toMatch(/deploy first/);
    expect(exitCodeFor(err)).toBe(1);
  });

  test("rotation mode: smoke failing after a successful promote says re-run smoke, not --promote again (F55)", async () => {
    const w = deployWorld({ rotation: true, smokeError: new AdminRefusal(401, "signature") });
    const { err } = await deployMsg(w);
    expect(w.events).toContain("promote:retry=true");
    expect(err.message).toBe(`applied, promoted, but smoke failed (keyward refused ${JSON401}): the Worker is live and the new keys are in place; re-run keyward-admin smoke (not ${PROMOTE_CMD}, not deploy)`);
    expect(exitCodeFor(err)).toBe(1);
  });

  test("appliedMessage (RV2): normal mode passes a PostApplyError through and wraps anything else; only non-CLI text is capped (F29, F42)", () => {
    const pq = new PostApplyError("applied, but no X25519MLKEM768 handshake (curl_exit=35) with x: the Worker is live; re-run keyward-admin smoke", "detail");
    expect(appliedMessage("pq", pq, "normal")).toBe(pq.message);
    // An AdminError that merely starts "applied, " is not a PostApplyError: it is wrapped.
    expect(appliedMessage("smoke", new AdminError("applied, but synthetic"), "normal")).toBe("applied, but the post-apply check failed (applied, but synthetic): the Worker is live; re-run keyward-admin smoke, not deploy");
    const remote = new Error(`\x1b[2K${"r".repeat(300)}`);
    const m = appliedMessage("smoke", remote, "normal");
    expect(m).not.toContain("\x1b");
    expect(m).toContain(`(${"[2K"}${"r".repeat(197)})`);
    const own = new AdminError(`x${"y".repeat(300)}`);
    expect(appliedMessage("smoke", own, "normal")).toContain(`(${own.message})`);
    // X10: a thrown non-Error with a message shows that message, never "[object Object]".
    expect(appliedMessage("smoke", { message: "synthetic\x1b[2K boom" }, "rotation")).toContain("(synthetic[2K boom)");
    expect(appliedMessage("smoke", "plain", "rotation")).toContain("(plain)");
  });

  test.each([
    ["rotation", true],
    ["normal", false],
  ])("a signal held during a %s-mode apply exits with a mode-dependent message (RV3); promote never runs", async (mode, rotation) => {
    const w = deployWorld({
      rotation,
      run: {
        "terraform apply": (a, { state, signals }) => {
          state.etag = NEW;
          signals.emit("SIGINT", "SIGINT");
          return { status: 0, stdout: "" };
        },
      },
    });
    const { err, lines } = await deployMsg(w);
    expect(err?.message).toBe("exit 130");
    expect(w.exitCodes).toEqual([130]);
    const exitLine = lines.find((l) => l.includes("keyward-admin: SIGINT"));
    const base = "keyward-admin: SIGINT; terraform apply succeeded and its state was re-pinned before exiting";
    expect(exitLine).toBe(rotation ? `\n${base}; the Worker accepts only the new keys: run ${PROMOTE_CMD} now, then keyward-admin smoke` : `\n${base}`);
    expect(w.events.some((e) => e.startsWith("promote:") || e.startsWith("smoke:"))).toBe(false);
  });

  test("rotation mode: the real post-apply PQ check failing (curl exit 35) says promote now, it needs no PQ check (H1); promote does not run", async () => {
    const w = deployWorld({ rotation: true, run: { curl: (a, { state }) => (state.etag === NEW ? { status: 35, stdout: "000" } : { status: 0, stdout: "404" }) } });
    const { err } = await deployMsg(w);
    expect(err.message).toMatch(/^applied, but the post-apply PQ check failed \(no X25519MLKEM768 handshake \(curl_exit=35\) with .+\): the Worker is live and accepts only the new keys; run keyward-admin rotate-admin-keys --promote now \(it needs no PQ check\), then investigate the PQ path before keyward-admin smoke$/);
    expect(w.events).not.toContain("promote:retry=true");
  });

  test("normal mode: the same PQ failure keeps today's text", async () => {
    const w = deployWorld({ run: { curl: (a, { state }) => (state.etag === NEW ? { status: 35, stdout: "000" } : { status: 0, stdout: "404" }) } });
    const { err } = await deployMsg(w);
    expect(err.message).toMatch(/^applied, but no X25519MLKEM768 handshake \(curl_exit=35\) with \S+: the Worker is live; re-run keyward-admin smoke$/);
  });

  test("rotation mode: an applyWithRepin failure keeps its --accept-state-etag text and names --promote", async () => {
    const w = deployWorld({ rotation: true, pin: PIN, etag: PIN, run: { "terraform apply": (a, { state }) => ((state.etag = OTHER), { status: 1, stdout: "" }) } });
    const { err } = await deployMsg(w);
    expect(err.message).toMatch(/^terraform apply failed \(exit 1\) and the state changed .*--accept-state-etag/);
    expect(err.message).toMatch(/; this is a rotation deploy: once the apply has succeeded, run keyward-admin rotate-admin-keys --promote before smoke$/);
    const n = deployWorld({ pin: PIN, etag: PIN, run: { "terraform apply": (a, { state }) => ((state.etag = OTHER), { status: 1, stdout: "" }) } });
    expect((await deployMsg(n)).err.message).not.toMatch(/rotation deploy/);
  });

  test("rotation mode, no changes (a re-run after a crash between apply and promote): promote, then smoke with its own PQ check", async () => {
    const w = deployWorld({ rotation: true, run: { "terraform plan": () => ({ status: 0, stdout: "" }) } });
    const { err } = await deployMsg(w);
    expect(err).toBeUndefined();
    expect(keyEvents(w.events).slice(-4)).toEqual(["run:terraform init", "run:terraform plan", "promote:retry=true", "smoke:pq=true,retry"]);
  });

  test("H7 reverse rotation: .old renamed to .new with the reverted keys committed deploys in rotation mode and promotes (real promoteCore)", async () => {
    // After a promote: current = the new pair, .old = the old pair. Roll back: .old -> .new.
    const w = deployWorld({ adminKeys: false });
    for (const r of ["full", "lock"]) {
      writeFileSync(join(w.home, NAME[r]), `${WORLD_NEW_KEYS[r].privB64}\n`, { mode: 0o600 });
      writeFileSync(join(w.home, `${NAME[r]}.new`), `${WORLD_KEYS[r].privB64}\n`, { mode: 0o600 });
    }
    // deployWorld already committed WORLD_KEYS: the revert PR is merged.
    const signed = [];
    w.d.promote = (o) => promoteCore({ home: w.home, env: {}, execArgv: [], signedStatus: async (p) => (signed.push(p.split("/").pop()), {}), sleep: async () => {}, err: () => {} }, o);
    const { err } = await deployMsg(w);
    expect(err).toBeUndefined();
    expect(signed).toEqual(["admin-full.key.new"]);
    for (const r of ["full", "lock"]) {
      expect(readFileSync(join(w.home, NAME[r]), "utf8").trim()).toBe(WORLD_KEYS[r].privB64);
      expect(readFileSync(join(w.home, `${NAME[r]}.old`), "utf8").trim()).toBe(WORLD_NEW_KEYS[r].privB64);
    }
  });

  test("rollback before any rotation deploy applied: rm the .new files and the reverted checkout deploys in normal mode", async () => {
    const w = deployWorld({ rotation: true });
    rmSync(join(w.home, "admin-full.key.new"));
    rmSync(join(w.home, "admin-lock.key.new"));
    ADMIN_KEYS.full = WORLD_KEYS.full.pubB64;
    ADMIN_KEYS.lock = WORLD_KEYS.lock.pubB64;
    const { err } = await deployMsg(w);
    expect(err).toBeUndefined();
    expect(w.events).not.toContain("promote:retry=true");
  });

  // K5: the repair a missing admin key names comes from classifyKey's state, never from
  // which files exist: a pair of .new files in both cases, matching the committed keys or not.
  // A pair that matches but was never deployed is waiting for deploy, not in flight (RV10's
  // wording); anything else first names the password-manager entry (#13969 verifier P3-b/c).
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const pmRepair = (file) => `restore it from the password manager (keyward/${file}); if the key is lost, run rotate-admin-keys; if it is elsewhere, set KEYWARD_HOME to the directory that holds it`;
  test.each([
    ["matching the committed keys (waiting for deploy)", true, (home) => `${join(home, "admin-full.key.new")} and ${join(home, "admin-lock.key.new")} match the committed ADMIN_KEYS (the rotation PR is merged): run deploy: it applies and promotes (a no-change re-run still promotes); never delete these files (if a rotation deploy already applied, ${PROMOTE_CMD} finishes it; it refuses \`not deployed yet\` otherwise)`],
    ["matching nothing committed", false, () => pmRepair("admin-full.key")],
  ])("status, arm and window never fall back to a .new key: with only .new files %s they fail 'missing:' naming the matching repair; lock --lock-key names only the password-manager entry (E1a)", async (_, matching, repair) => {
    const home = keyHome();
    const neu = { full: await newKeyPair(), lock: await newKeyPair() };
    putKey(join(home, "admin-full.key.new"), neu.full);
    putKey(join(home, "admin-lock.key.new"), neu.lock);
    if (matching) Object.assign(ADMIN_KEYS, { full: neu.full.pubB64, lock: neu.lock.pubB64 });
    await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, async () => {
      for (const argv of [["status"], ["arm"], ["window", "--label", "rehearsal", "--no-pin"], ["reset-label", "--label", "rehearsal", "--expect-kek-version", "1"]])
        await expect(main(argv)).rejects.toThrow(new RegExp(`^missing: \\S*admin-full\\.key \\(${esc(repair(home))}\\)$`));
      await expect(main(["lock", "--lock-key"])).rejects.toThrow(new RegExp(`^missing: \\S*admin-lock\\.key \\(${esc(pmRepair("admin-lock.key"))}\\)$`));
    });
  });

  test("E1a: lock --lock-key with admin-lock.key missing never reads admin-full.key (a 0644 one would be refused if it were opened)", async () => {
    const home = keyHome();
    const pair = { full: await newKeyPair(), lock: await newKeyPair() };
    // No .new: classifying the full key would open admin-full.key itself.
    writeFileSync(join(home, "admin-full.key"), `${pair.full.privB64}\n`, { mode: 0o644 });
    Object.assign(ADMIN_KEYS, { full: pair.full.pubB64, lock: pair.lock.pubB64 });
    await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, async () => {
      const e = await main(["lock", "--lock-key"]).then(() => undefined, (x) => x);
      expect(e?.message).toBe(`missing: ${join(home, "admin-lock.key")} (${pmRepair("admin-lock.key")})`);
      // control: status does open admin-full.key and refuses its mode
      await expect(main(["status"])).rejects.toThrow(/mode 644 is readable by group or others/);
    });
  });

  test("K5: a missing admin-full.key whose .new matches beside a promoted lock key (a promote stopped half-way) names --promote and never 'delete'", async () => {
    const home = keyHome();
    const lock = await newKeyPair();
    const full = await newKeyPair();
    putKey(join(home, "admin-lock.key"), lock);
    putKey(join(home, "admin-full.key.new"), full);
    Object.assign(ADMIN_KEYS, { full: full.pubB64, lock: lock.pubB64 });
    await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, async () => {
      const e = await main(["status"]).then(() => undefined, (x) => x);
      expect(e?.message).toMatch(new RegExp(`^missing: \\S*admin-full\\.key \\(a rotation is in progress \\(\\S+admin-full\\.key\\.new\\): .*; run ${esc(PROMOTE_CMD)} \\(it resumes.*never delete these files\\)$`));
    });
  });

  test("E1b, E1e: a missing admin-full.key whose own files are invalid (only its .old is left) gets that key's own reason first, never --promote; a lost key is told to move the .old away before rotate-admin-keys", async () => {
    const home = keyHome();
    const o = { full: await newKeyPair(), lock: await newKeyPair() };
    const n = { full: await newKeyPair(), lock: await newKeyPair() };
    putKey(join(home, "admin-full.key.old"), o.full); // admin-full.key is gone
    putKey(join(home, "admin-lock.key"), n.lock); // the lock key finished its promote (done, .old kept)
    putKey(join(home, "admin-lock.key.old"), o.lock);
    Object.assign(ADMIN_KEYS, { full: n.full.pubB64, lock: n.lock.pubB64 });
    const old = join(home, "admin-full.key.old");
    await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, async () => {
      const e = await main(["status"]).then(() => undefined, (x) => x);
      expect(e?.message).toStartWith(`missing: ${join(home, "admin-full.key")} (${old} exists but neither `);
      // X5: the lock key's .old is kept too, and rotate refuses while either exists.
      expect(e?.message).toContain(`if the key is lost, store ${old} and ${join(home, "admin-lock.key.old")} each under its own password-manager entry, delete them, then run rotate-admin-keys`);
      expect(e?.message).not.toContain(PROMOTE_CMD);
    });
  });

  test("X4: a missing admin-full.key with only a matching admin-full.key.new (admin-lock.key current, not committed) names the half-pair repair rotate, deploy and promote give", async () => {
    const home = keyHome();
    const o = await newKeyPair();
    const n = { full: await newKeyPair(), lock: await newKeyPair() };
    putKey(join(home, "admin-full.key.new"), n.full);
    putKey(join(home, "admin-lock.key"), o);
    Object.assign(ADMIN_KEYS, { full: n.full.pubB64, lock: n.lock.pubB64 });
    const lone = `half a key pair: ${join(home, "admin-full.key.new")} matches the committed key but ${join(home, "admin-lock.key.new")} is missing: restore ${join(home, "admin-lock.key.new")} from the password-manager entry holding the key committed in config.js and re-run`;
    await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, async () => {
      const e = await main(["status"]).then(() => undefined, (x) => x);
      expect(e?.message).toBe(`missing: ${join(home, "admin-full.key")} (${lone})`);
    });
    expect((await rotationMode(home).then(() => undefined, (x) => x))?.message).toBe(`refusing to deploy: ${lone}. Nothing was sent`);
  });

  test("X13: a missing admin-full.key in a 0755 home is refused as the home itself, never as a repair", async () => {
    const home = keyHome();
    chmodSync(home, 0o755);
    const e = await loadPrivateKey(join(home, "admin-full.key")).then(() => undefined, (x) => x);
    expect(e).toBeInstanceOf(AdminError);
    expect(e.message).toBe(`refusing ${home}: mode 755 is readable by group or others (chmod 700 ${home})`);
  });

  test("E1c: a classification refusal (a 0644 .new) is surfaced as the repair, never swallowed into 'restore ... rotate-admin-keys'", async () => {
    const home = keyHome();
    const n = await newKeyPair();
    writeFileSync(join(home, "admin-full.key.new"), `${n.privB64}\n`, { mode: 0o644 });
    ADMIN_KEYS.full = n.pubB64;
    await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, async () => {
      const e = await main(["status"]).then(() => undefined, (x) => x);
      expect(e?.message).toBe(`missing: ${join(home, "admin-full.key")} (refusing ${join(home, "admin-full.key.new")}: mode 644 is readable by group or others (chmod 600))`);
    });
  });
});

describe("keyward-admin main against a Bun.serve fake Worker (CTO RV5, L2)", () => {
  async function homeWith({ news = false } = {}) {
    const old = { full: await newKeyPair(), lock: await newKeyPair() };
    const neu = { full: await newKeyPair(), lock: await newKeyPair() };
    const home = keyHome();
    for (const r of ["full", "lock"]) {
      putKey(join(home, NAME[r]), old[r]);
      if (news) putKey(join(home, `${NAME[r]}.new`), neu[r]);
    }
    return { home, old, neu };
  }
  // smoke runs its PQ check with curl: a stub curl (exit 0, "200") is first on PATH, and
  // the fake Worker answers /cdn-cgi/trace and /health itself, so nothing leaves the machine.
  function stubCurlBin() {
    const bin = join(dir, `curl-bin-${++homeSeq}`);
    mkdirSync(bin);
    writeFileSync(join(bin, "curl"), "#!/bin/sh\nprintf 200\n", { mode: 0o755 });
    return bin;
  }
  const SMOKE_SERVE = (path) => (path === "/cdn-cgi/trace" ? new Response(TRACE_OK) : path === "/health" ? Response.json({ status: "ok" }) : null);
  // Hermetic: every interception variable unset (smoke refuses them); tty answers the typed prompt.
  const viaMain = (home, fw, argv, { tty = async () => "", bin } = {}) =>
    withProcessEnv({ ...CLEAN_ENV, KEYWARD_HOME: home, KEYWARD_URL: undefined, ...(bin ? { PATH: `${bin}:${process.env.PATH}` } : {}) }, () =>
      routeOrigin(fw.url, () => captureIo(() => main(argv, { tty }))),
    );
  const WINDOW_ARGV = ["window", "--label", "prd", "--pin-ipv4", IP];
  // E7: lock --lock-key is agent-safe: it never asks, so its rows get a tty that throws. That
  // catches only a prompt asked through the tty main passes (lockCmd's unused tty parameter),
  // not one that reads the terminal another way.
  const ttyFor = (answer) => (answer === null ? async () => { throw new Error("lock --lock-key asked for typed input"); } : async () => answer);

  test.each([
    [["status"], ""],
    [["lock", "--reason", "drill"], ""],
    [["lock", "--lock-key"], null],
    [["arm"], "arm"], // B4: arm's stdout goes through remoteJson too
  ])("main %j prints keyward's JSON with C1, DEL, U+2028 and U+061C escaped; JSON.parse gives keyward's value (RV5, RV13)", async (argv, answer) => {
    const h = await homeWith();
    ADMIN_KEYS.full = h.old.full.pubB64;
    ADMIN_KEYS.lock = h.old.lock.pubB64;
    const note = "x\u009b31my\u007fz\u2028w\u061cv";
    const fw = fakeWorker(makeEnv(), { edit: (path, r) => (r.status === 200 ? Response.json({ ...r.json, note }) : null) });
    try {
      const r = await viaMain(h.home, fw, argv, { tty: ttyFor(answer) });
      expect(r.e).toBeUndefined();
      const out = r.stdout.join("\n");
      expect(out).toContain("x" + "\\u009b31my" + "\\u007fz" + "\\u2028w" + "\\u061cv");
      expect(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(out.replace(/\n/g, ""))).toBe(false);
      expect(JSON.parse(out).note).toBe(note);
    } finally {
      fw.srv.stop(true);
    }
  });

  // L2 / RV11 at every wrapped command. The Worker already runs the rotated keys (ADMIN_KEYS
  // = the .new pair) and the current files are the old ones, so each signed request is a
  // 401 signature. formatFatal is what the import.meta.main handler prints (A3).
  test.each([
    [["status"], ""],
    [["lock"], ""],
    [["lock", "--lock-key"], null],
    [WINDOW_ARGV, "prd"],
    [["arm"], "arm"],
    [["reset-label", "--label", "prd", "--expect-kek-version", "1"], "reset prd"],
    [["smoke"], ""],
  ])("main %j: a 401 signature while both .new keys match the committed keys prints 'a rotation is pending: run --promote' after the JSON (still exit 3); without the .new files it does not (L2, RV11)", async (argv, answer) => {
    const h = await homeWith({ news: true });
    ADMIN_KEYS.full = h.neu.full.pubB64;
    ADMIN_KEYS.lock = h.neu.lock.pubB64;
    const bin = argv[0] === "smoke" ? stubCurlBin() : undefined;
    const fw = fakeWorker(makeEnv(), { serve: SMOKE_SERVE });
    try {
      const r = await viaMain(h.home, fw, argv, { tty: ttyFor(answer), bin });
      expect(r.e).toBeInstanceOf(AdminRefusal);
      expect(exitCodeFor(r.e)).toBe(3);
      expect(r.e.message).toBe("refused 401 signature"); // the hint lives in e.hint only (A1)
      expect(formatFatal(r.e)).toBe(`${JSON401}\nkeyward-admin: ${HINT}`);
      expect(r.stdout).toEqual([]);
      for (const n of ["full", "lock"]) rmSync(join(h.home, `${NAME[n]}.new`));
      const c = await viaMain(h.home, fw, argv, { tty: ttyFor(answer), bin });
      expect(c.e).toBeInstanceOf(AdminRefusal);
      expect(formatFatal(c.e)).toBe(JSON401);
    } finally {
      fw.srv.stop(true);
    }
  });

  // E10: smoke's summary line counts labels only when keyward sent an array; a labels
  // object whose "length" is terminal text never reaches stdout.
  // X14: smokeCore on the production deps (signed status through the fake Worker) with a
  // no-op sleep, so the 5 s wait for the refusal event costs nothing.
  test("E10: smoke with a status whose labels is {length: <C1 and bidi text>} prints labels 0 and no Cc/Cf/Zl/Zp", async () => {
    const h = await homeWith();
    ADMIN_KEYS.full = h.old.full.pubB64;
    ADMIN_KEYS.lock = h.old.lock.pubB64;
    const fw = fakeWorker(makeEnv(), {
      serve: SMOKE_SERVE,
      edit: (path, r) => (path === "/v1/admin/status" && r.status === 200 ? Response.json({ ...r.json, labels: { length: "\u009b31m\u202E" } }) : null),
    });
    const slept = [];
    try {
      const r = await withProcessEnv({ ...CLEAN_ENV, KEYWARD_HOME: h.home, KEYWARD_URL: undefined, PATH: `${stubCurlBin()}:${process.env.PATH}` }, () =>
        routeOrigin(fw.url, () => captureIo(() => smokeCore({ ...realDeps(), sleep: async (ms) => slept.push(ms) }))),
      );
      expect(r.e).toBeUndefined();
      expect(slept).toEqual([5000]);
      const out = r.stdout.join("\n");
      expect(JSON.parse(out)).toEqual({ health: "ok", unsigned_status: 401, labels: 0, locked: false });
      expect(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(out)).toBe(false);
    } finally {
      fw.srv.stop(true);
    }
  });
});

describe("keyward-admin CLI entry point (import.meta.main, A3)", () => {
  // The real `bun keyward-admin.ts status` in a subprocess (runChild's preload routes it to
  // a Bun.serve fake Worker). What reaches stderr is the import.meta.main handler's output.
  test("a 401 signature with a pending rotation: stderr is the JSON line, then the hint; exit 3. Without the .new files: the JSON line only", async () => {
    const old = { full: await newKeyPair(), lock: await newKeyPair() };
    const neu = { full: await newKeyPair(), lock: await newKeyPair() };
    const home = keyHome();
    for (const r of ["full", "lock"]) {
      putKey(join(home, NAME[r]), old[r]);
      putKey(join(home, `${NAME[r]}.new`), neu[r]);
    }
    ADMIN_KEYS.full = neu.full.pubB64; // the Worker already runs the rotated keys
    ADMIN_KEYS.lock = neu.lock.pubB64;
    const fw = fakeWorker(makeEnv());
    const cli = () => runChild([CLI, "status"], { PATH: process.env.PATH, HOME: dir, KEYWARD_HOME: home, KW_TEST_WORKER: fw.url, KW_TEST_ADMIN_KEYS: JSON.stringify({ full: ADMIN_KEYS.full, lock: ADMIN_KEYS.lock }) });
    try {
      const r = await cli();
      expect([r.rc, r.stdout, r.stderr]).toEqual([3, "", `${JSON401}\nkeyward-admin: ${HINT}\n`]);
      for (const n of ["full", "lock"]) rmSync(join(home, `${NAME[n]}.new`));
      const c = await cli();
      expect([c.rc, c.stdout, c.stderr]).toEqual([3, "", `${JSON401}\n`]);
    } finally {
      fw.srv.stop(true);
    }
  }, 60000);
});

describe("keyward-admin withRotationHint (CTO L2, RV11)", () => {
  // O: the current (old) pair, N: the rotated pair, X: an unrelated pair; "=cur": a hard
  // link to the current file. commit: the pair ADMIN_KEYS holds.
  async function homeLaid(layout, commit) {
    const pairs = {};
    for (const n of ["O", "N", "X"]) pairs[n] = { full: await newKeyPair(), lock: await newKeyPair() };
    const home = keyHome();
    for (const r of ["full", "lock"]) {
      const l = layout[r] ?? {};
      const p = (sfx) => join(home, `${NAME[r]}${sfx}`);
      if (l.cur) putKey(p(""), pairs[l.cur][r]);
      for (const [sfx, v] of [[".new", l.new], [".old", l.old]]) {
        if (v === "=cur") linkSync(p(""), p(sfx));
        else if (v) putKey(p(sfx), pairs[v][r]);
      }
    }
    ADMIN_KEYS.full = pairs[commit].full.pubB64;
    ADMIN_KEYS.lock = pairs[commit].lock.pubB64;
    return home;
  }
  const SIG = () => new AdminRefusal(401, "signature");
  const thrown = (err, home) => withRotationHint(Promise.reject(err), home).then(() => undefined, (x) => x);
  const PENDING = { full: { cur: "O", new: "N" }, lock: { cur: "O", new: "N" } };

  test.each([
    ["both .new pending and matching the committed keys", PENDING, "N", true],
    ["a lost-key rotation: both .new matching, no current files", { full: { new: "N" }, lock: { new: "N" } }, "N", true],
    ["a promote stopped after its link (resume, pending)", { full: { cur: "O", old: "=cur", new: "N" }, lock: { cur: "O", new: "N" } }, "N", true],
    ["half-promoted: full done, lock .new pending and matching", { full: { cur: "N", old: "O" }, lock: { cur: "O", new: "N" } }, "N", true],
    ["half-promoted lost-key: full renamed (idle, matching), lock .new matching", { full: { cur: "N" }, lock: { new: "N" } }, "N", true],
    ["no .new at all", { full: { cur: "O" }, lock: { cur: "O" } }, "N", false],
    ["both .new pending but the rotation PR is not merged (they match nothing committed)", PENDING, "O", false],
    ["both .new pending, only one matching", { full: { cur: "O", new: "N" }, lock: { cur: "O", new: "X" } }, "N", false],
    ["a lone matching .new", { full: { cur: "O", new: "N" }, lock: { cur: "O" } }, "N", false],
    ["both .new matching, one key invalid (an unrelated .old)", { full: { cur: "O", old: "X", new: "N" }, lock: { cur: "O", new: "N" } }, "N", false],
    ["a finished promote with its .old files kept (done, done)", { full: { cur: "N", old: "O" }, lock: { cur: "N", old: "O" } }, "N", false],
  ])("%s: hint %p", async (_, layout, commit, hinted) => {
    const home = await homeLaid(layout, commit);
    const err = SIG();
    const e = await thrown(err, home);
    expect(e).toBe(err); // the same refusal, never a new error
    expect(e.message).toBe("refused 401 signature");
    expect(e.hint).toBe(hinted ? HINT : undefined);
  });

  test("any other error passes through untouched, even beside a pending rotation", async () => {
    const home = await homeLaid(PENDING, "N");
    for (const err of [new AdminRefusal(401, "nonce"), new AdminRefusal(423, "locked"), new AdminError("unreachable: synthetic")]) {
      const e = await thrown(err, home);
      expect(e).toBe(err);
      expect(e.hint).toBeUndefined();
    }
    expect(await withRotationHint(Promise.resolve(7), home)).toBe(7);
  });

  // X11, CTO RV11: the home is classified (the key files read) only after a 401 signature.
  test("X11: the classifier runs only after a 401 signature: never for another refusal, an error or a success", async () => {
    const home = await homeLaid(PENDING, "N");
    const seen = [];
    const classify = async (h) => (seen.push(h), { full: await classifyKey(h, "full"), lock: await classifyKey(h, "lock") });
    for (const err of [new AdminRefusal(423, "locked"), new AdminRefusal(401, "nonce"), new AdminError("unreachable: synthetic")])
      expect(await withRotationHint(Promise.reject(err), home, classify).then(() => undefined, (x) => x)).toBe(err);
    expect(await withRotationHint(Promise.resolve(7), home, classify)).toBe(7);
    expect(seen).toEqual([]);
    const e = await withRotationHint(Promise.reject(SIG()), home, classify).then(() => undefined, (x) => x);
    expect(seen).toEqual([home]);
    expect(e.hint).toBe(HINT);
  });

  test("a throw while classifying (a missing or a 0755 home) rethrows the original refusal unchanged", async () => {
    const loose = await homeLaid(PENDING, "N");
    chmodSync(loose, 0o755);
    for (const home of [join(dir, "no-such-home"), loose]) {
      const err = SIG();
      const e = await thrown(err, home);
      expect(e).toBe(err);
      expect(formatFatal(e)).toBe(JSON401);
    }
  });
});

describe("keyward-admin smokeCore signature retry (rotation mode, CTO PR4)", () => {
  const world = (fails) => {
    const sleeps = [];
    let n = 0;
    const d = {
      env: { PATH: "/bin" },
      need: () => {},
      run: () => ({ status: 0, stdout: "200" }),
      fetch: async (url) => (String(url).endsWith("/health") ? Response.json({ status: "ok" }) : new Response('{"error":"refused"}', { status: 401 })),
      sleep: async (ms) => sleeps.push(ms),
      statusJson: async () => {
        if (++n <= fails) throw new AdminRefusal(401, "signature");
        return { telemetry_failures: { count: 0 }, labels: [] };
      },
    };
    return { d, sleeps, calls: () => n };
  };

  test("retrySignature: one 401 signature on the first status is retried after 10 s", async () => {
    const w = world(1);
    await smokeCore(w.d, { pq: false, retrySignature: true });
    expect(w.sleeps).toEqual([10000, 5000]);
  });

  test("without retrySignature the same 401 fails smoke at once", async () => {
    const w = world(1);
    await expect(smokeCore(w.d, { pq: false })).rejects.toBeInstanceOf(AdminRefusal);
    expect(w.calls()).toBe(1);
  });

  const withHealth = (w, body) => ({ ...w.d, fetch: async (url) => (String(url).endsWith("/health") ? new Response(body) : w.d.fetch(url)) });

  test("CL1: a non-JSON /health body is an AdminError carrying the sanitized text, never a raw SyntaxError", async () => {
    const w = world(0);
    const e = await smokeCore(withHealth(w, "\x1b]52;c;ZXZpbA==\x07\x9b2Kbad gateway\u2028x"), { pq: false }).catch((x) => x);
    expect(e).toBeInstanceOf(AdminError);
    expect(e.message).toBe("/health returned non-JSON: ]52;c;ZXZpbA==2Kbad gatewayx");
    expect(formatFatal(e)).toBe(`keyward-admin: ${e.message}`); // not e.stack
    expect(w.calls()).toBe(0);
  });

  test("B3: a /health that is not ok is quoted as escaped JSON, capped at 200 code points (appliedMessage quotes an AdminError whole)", async () => {
    const w = world(0);
    const e = await smokeCore(withHealth(w, JSON.stringify({ status: "degraded", detail: `\u009b${"d".repeat(400)}` })), { pq: false }).catch((x) => x);
    expect(e).toBeInstanceOf(AdminError);
    expect(e.message.startsWith('/health: {"status":"degraded","detail":"\\u009bddd')).toBe(true);
    expect(Array.from(e.message.slice("/health: ".length)).length).toBe(200);
    expect(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(e.message)).toBe(false);
    expect(appliedMessage("smoke", e, "normal")).toContain(`(${e.message})`);
  });
});

describe("keyward-admin deploy tokens (CTO D6)", () => {
  test("KEYWARD_DEPLOY_TOKEN_FILE is required: no default path, and the refusal names the runtime path", async () => {
    const w = deployWorld({ env: { KEYWARD_DEPLOY_TOKEN_FILE: undefined } });
    delete w.d.env.KEYWARD_DEPLOY_TOKEN_FILE;
    writeFileSync(join(w.home, "deploy-token"), "SYNTHETIC-OLD-TOKEN", { mode: 0o600 });
    await expect(deployCore({}, w.d)).rejects.toThrow('KEYWARD_DEPLOY_TOKEN_FILE is not set: point it at the per-deploy token the mint wrote, "$XDG_RUNTIME_DIR/keyward/deploy-token"');
    expect(w.events.filter((e) => !e.startsWith("need:"))).toEqual([]);
    expect(existsSync(join(w.home, "deploy-token"))).toBe(true);
  });

  test("the token files it read are removed after a successful deploy", async () => {
    const w = deployWorld();
    await deployCore({ "minter-token-file": w.minterFile }, w.d);
    expect(existsSync(w.deployFile)).toBe(false);
    expect(existsSync(w.minterFile)).toBe(false);
  });

  test("a refusal before the token read leaves the token files in place", async () => {
    const w = deployWorld({ run: { "git rev-parse": (a) => ({ status: 0, stdout: a.at(-1) === "HEAD" ? "abc123" : "def456" }) } });
    await expect(deployCore({ "minter-token-file": w.minterFile }, w.d)).rejects.toThrow(/is not origin\/main/);
    expect(existsSync(w.deployFile)).toBe(true);
    expect(existsSync(w.minterFile)).toBe(true);
    expect(w.events).not.toContain("fetch:verify");
  });

  test("a token path other than $XDG_RUNTIME_DIR/keyward/deploy-token (an admin-full.key-like file) is refused before any read", async () => {
    const w = deployWorld({ adminKeys: false });
    // Synthetic stand-in, mode 0644: a read would fail differently, so the message proves no read happened.
    const key = join(w.home, "admin-full.key");
    writeFileSync(key, "SYNTHETIC_NOT_A_REAL_KEY_".padEnd(48, "x"), { mode: 0o644 });
    w.d.env.KEYWARD_DEPLOY_TOKEN_FILE = key;
    await expect(deployCore({}, w.d)).rejects.toThrow(/^refusing .*admin-full\.key: the deploy-token must be \$XDG_RUNTIME_DIR\/keyward\/deploy-token .*nothing was read$/);
    expect(existsSync(key)).toBe(true);
    expect(w.events.filter((e) => !e.startsWith("need:"))).toEqual([]);
  });

  test("--minter-token-file must be exactly $XDG_RUNTIME_DIR/keyward/minter-token; a symlink there to another file is refused too", async () => {
    const w = deployWorld({ adminKeys: false });
    const key = join(w.home, "admin-full.key");
    writeFileSync(key, "SYNTHETIC_NOT_A_REAL_KEY_".padEnd(48, "x"), { mode: 0o600 });
    await expect(deployCore({ "minter-token-file": key }, w.d)).rejects.toThrow(/the minter-token must be \$XDG_RUNTIME_DIR\/keyward\/minter-token/);
    await expect(deployCore({ "minter-token-file": w.deployFile }, w.d)).rejects.toThrow(/the minter-token must be/);
    rmSync(w.minterFile);
    symlinkSync(key, w.minterFile);
    await expect(deployCore({ "minter-token-file": w.minterFile }, w.d)).rejects.toThrow(/the minter-token must be/);
    expect(existsSync(key)).toBe(true);
    expect(existsSync(w.deployFile)).toBe(true);
    expect(w.events.filter((e) => !e.startsWith("need:"))).toEqual([]);
  });

  test("XDG_RUNTIME_DIR unset refuses: there is no fallback token location", async () => {
    const w = deployWorld();
    delete w.d.env.XDG_RUNTIME_DIR;
    await expect(deployCore({}, w.d)).rejects.toThrow(/XDG_RUNTIME_DIR is not set: the deploy-token must be \$XDG_RUNTIME_DIR\/keyward\/deploy-token/);
    expect(existsSync(w.deployFile)).toBe(true);
  });

  test("a value not shaped like a Cloudflare API token is refused before anything is sent, and never echoed", async () => {
    expect(CF_TOKEN_RE.test(SYN_DEPLOY_TOKEN)).toBe(true);
    for (const bad of ["short", "has space in it but is long enough to pass 40", "-----BEGIN PRIVATE KEY-----MC4CAQAwBQYDK2VwBCIEI"]) {
      const w = deployWorld();
      writeFileSync(w.deployFile, bad, { mode: 0o600 });
      let err;
      await deployCore({}, w.d).catch((e) => (err = e));
      expect(err.message).toMatch(/does not hold a Cloudflare API token .*: refusing to send it/);
      expect(err.message).not.toContain(bad);
      expect(w.events.some((e) => e.startsWith("fetch:") || e.startsWith("doppler:"))).toBe(false);
    }
  });

  test("only a token file that was read is removed: an unreadable minter file stays", async () => {
    const w = deployWorld();
    chmodSync(w.minterFile, 0o644);
    await expect(deployCore({ "minter-token-file": w.minterFile }, w.d)).rejects.toThrow(/readable by group or others/);
    expect(existsSync(w.minterFile)).toBe(true);
    expect(existsSync(w.deployFile)).toBe(false); // read, so removed
  });
});

describe("keyward-admin checkout checks (CTO D8)", () => {
  test.each([
    ["a working directory other than the repository root", { cwd: "/" }, /run from the repository root/],
    ["a changed tracked file anywhere in the checkout", { run: { "git status": (a) => ({ status: 0, stdout: a.includes("--untracked-files=no") ? " M bunfig.toml" : "" }) } }, /local changes to tracked files[^]*bunfig\.toml/],
    ["an ignored file under apps/keyward", { run: { "git status": (a) => ({ status: 0, stdout: a.includes("--ignored") ? "!! apps/keyward/infra/tfplan" : "" }) } }, /apps\/keyward has local changes or ignored files/],
  ])("deploy refuses %s before reading a token", async (_, opts, re) => {
    const w = deployWorld(opts);
    await expect(deployCore({}, w.d)).rejects.toThrow(re);
    expect(existsSync(w.deployFile)).toBe(true);
    expect(w.events.some((e) => e.startsWith("doppler:") || e.startsWith("fetch:"))).toBe(false);
  });

  test("deploy refuses any .env* at the repository root", async () => {
    for (const name of [".env", ".env.local", ".envrc"]) {
      const w = deployWorld();
      writeFileSync(join(w.repo, name), "KEYWARD_HOME=/tmp/x\n");
      await expect(deployCore({}, w.d)).rejects.toThrow(new RegExp(`refusing: ${name.replace(".", "\\.")} at the repository root`));
      expect(w.events.some((e) => e.startsWith("run:git"))).toBe(false);
      rmSync(join(w.repo, name));
    }
  });

  test("the whole-repo status reads tracked files only; the ignored-files check stays scoped to apps/keyward", async () => {
    const seen = [];
    const w = deployWorld({ run: { "git status": (a) => (seen.push(a.slice(4)), { status: 0, stdout: "" }) } });
    await deployCore({}, w.d);
    expect(seen).toEqual([
      ["status", "--porcelain", "--untracked-files=no"],
      ["status", "--porcelain", "--ignored", "--", "apps/keyward"],
    ]);
  });

  test("every git call runs with core.fsmonitor off, against the repository root; ls-files -v is read", async () => {
    const w = deployWorld();
    await deployCore({}, w.d);
    expect(w.gitArgs.length).toBe(6);
    for (const a of w.gitArgs) expect(a.slice(0, 4)).toEqual(["-c", "core.fsmonitor=false", "-C", w.repo]);
    expect(w.gitArgs.map((a) => a.slice(4))).toContainEqual(["ls-files", "-v"]);
  });

  test.each([
    ["skip-worktree (S)", "S apps/keyward/worker/src/index.js"],
    ["assume-unchanged (h)", "h bunfig.toml"],
    ["unmerged (M)", "M package.json"],
  ])("a tracked file whose index bits hide edits refuses: %s", async (_, line) => {
    const w = deployWorld({ run: { "git ls-files": () => ({ status: 0, stdout: `H a.txt\n${line}\nH b.txt\n` }) } });
    await expect(deployCore({}, w.d)).rejects.toThrow(new RegExp(`index bits that hide local edits[^]*${line.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}`));
    expect(existsSync(w.deployFile)).toBe(true);
  });
});

describe("keyward-admin preflight (CTO D7)", () => {
  // Every preflight in this block also proves that no store was opened (#14331, F1).
  const pre = async (w) => {
    delete w.d.env.KEYWARD_DEPLOY_TOKEN_FILE;
    const r = await preflightCore(w.d);
    expect(w.storeCreds).toEqual([]);
    expect(w.events.filter((e) => e.startsWith("store:"))).toEqual([]);
    return r;
  };
  const notChecked = (pin) => ({ status: "skipped", reason: "live state not checked; deploy checks it", pinned: pin !== null, pinnedEtag: pin });
  const setPending = (w, etag) => writePin(join(w.home, "state.etag.pending"), etag);

  test("pass: exit 0, one JSON line; no terminal, token or verify call; token files untouched", async () => {
    // The live state differs from the pin: preflight does not look, so it cannot tell.
    const w = deployWorld({ pin: PIN, etag: OTHER });
    const { code, report } = await pre(w);
    expect(code).toBe(0);
    expect(report).toEqual({
      preflight: "pass",
      env: { status: "pass" },
      git: { status: "pass" },
      account: { status: "pass", id: CF_ACCOUNT_ID },
      pq: { status: "pass", kex: "X25519MLKEM768" },
      state: notChecked(PIN),
    });
    expect(JSON.stringify(report)).not.toContain("\n");
    expect(w.events).not.toContain("tty");
    expect(w.events).not.toContain("fetch:verify");
    expect(anyTerraform(w.events)).toBe(false);
    expect(existsSync(w.deployFile)).toBe(true);
    // preflight deletes nothing: deploy's init cache stays (a deploy may be waiting at its confirm).
    expect(existsSync(join(w.infra, ".terraform"))).toBe(true);
  });

  test("X9: every git call runs with no terminal prompt and ssh in batch mode, so preflight can never wait for input", async () => {
    const w = deployWorld({ env: { GIT_TERMINAL_PROMPT: "1", GIT_SSH_COMMAND: "ssh -o BatchMode=no" } });
    expect((await pre(w)).code).toBe(0);
    expect(w.gitEnvs.length).toBeGreaterThan(0);
    for (const env of w.gitEnvs) {
      expect(env.GIT_TERMINAL_PROMPT).toBe("0");
      expect(env.GIT_SSH_COMMAND).toBe("ssh -o BatchMode=yes");
    }
  });

  test("X9b: an attended deploy's git calls keep their prompts (no GIT_TERMINAL_PROMPT=0, no BatchMode), so an ssh or credential prompt can still be answered", async () => {
    const w = deployWorld({ pin: PIN, etag: PIN, env: { GIT_TERMINAL_PROMPT: "1", GIT_SSH_COMMAND: "ssh -o BatchMode=no" } });
    await deployCore({}, w.d);
    expect(w.gitEnvs.length).toBeGreaterThan(0);
    for (const env of w.gitEnvs) {
      expect(env.GIT_TERMINAL_PROMPT).toBeUndefined();
      expect(env.GIT_SSH_COMMAND).toBeUndefined();
    }
  });

  test("preflight tolerates exactly the init-cache line in the ignored listing; deploy does not need to", async () => {
    const listing = (extra) => ({ run: { "git status": (a) => ({ status: 0, stdout: a.includes("--ignored") ? ["!! apps/keyward/infra/.terraform/", ...extra].join("\n") : "" }) } });
    const ok = await pre(deployWorld(listing([])));
    expect(ok.code).toBe(0);
    for (const extra of ["!! apps/keyward/infra/tfplan", "!! apps/keyward/infra/.terraform/x", "!! apps/keyward/infra/errored.tfstate"]) {
      const { code, report } = await pre(deployWorld(listing([extra])));
      expect(code).toBe(1);
      expect(report.git.reason).toContain(extra);
      expect(report.git.reason.split("\n")).not.toContain("!! apps/keyward/infra/.terraform/");
    }
    // deploy removes the cache first, so the same listing refuses there.
    await expect(deployCore({}, deployWorld(listing([])).d)).rejects.toThrow(/apps\/keyward has local changes or ignored files/);
  });

  test("with no pin the state step is still skipped, never pass, and the verdict stays pass", async () => {
    const { code, report } = await pre(deployWorld());
    expect([code, report.preflight]).toEqual([0, "pass"]);
    expect(report.state).toEqual(notChecked(null));
  });

  test("state.etag.pending refuses (exit 1), names the file and opens no store (#14331, F1)", async () => {
    for (const pin of [PIN, undefined]) {
      const w = deployWorld({ pin, etag: OTHER });
      setPending(w, OTHER);
      const { code, report } = await pre(w);
      expect([code, report.preflight]).toEqual([1, "refused"]);
      expect(report.state).toEqual({ status: "refused", reason: expect.any(String) });
      expect(report.state.reason).toContain(`${join(w.home, "state.etag.pending")} holds ETag ${OTHER}`);
      expect(report.state.reason).toContain(`--accept-state-etag ${OTHER}`);
    }
  });

  test.each([
    ["state.etag readable by others", "state.etag", (p) => chmodSync(p, 0o644), /state\.etag: mode 644 is readable by group or others/],
    ["state.etag.pending readable by others", "state.etag.pending", (p) => chmodSync(p, 0o644), /state\.etag\.pending: mode 644 is readable by group or others/],
    ["state.etag a directory", "state.etag", (p) => (rmSync(p), mkdirSync(p)), /not a regular file: \S+state\.etag$/],
    ["an empty state.etag", "state.etag", (p) => writeFileSync(p, "\n"), /empty pin file: \S+state\.etag: refusing\. To recover: .* run rm -f \S+state\.etag \S+state\.etag\.pending and/],
    ["an empty state.etag.pending", "state.etag.pending", (p) => writeFileSync(p, "\n"), /empty pin file: \S+state\.etag\.pending: refusing\. To recover: .* run rm -f \S+state\.etag \S+state\.etag\.pending and/],
  ])("a pin file that cannot be read refuses (exit 1): %s", async (_, name, spoil, re) => {
    const w = deployWorld();
    const p = join(w.home, name);
    writePin(p, PIN);
    spoil(p);
    const { code, report } = await pre(w);
    expect(code).toBe(1);
    expect(report.state).toEqual({ status: "refused", reason: expect.stringMatching(re) });
  });

  test.each([
    ["an interception variable", { env: { SSL_CERT_FILE: "/tmp/ca.pem" } }, "env", /SSL_CERT_FILE/],
    ["a foreign KEYWARD_URL", { env: { KEYWARD_URL: "https://example.invalid" } }, "env", /differs from the committed ORIGIN/],
    ["a .env at the root", { dotenv: true }, "git", /\.env at the repository root/],
    ["the Doppler account tripwire", { account: OTHER_ACCOUNT }, "account", /not the committed dedicated account/],
    ["a classical key exchange", { trace: traceWith("kex", "X25519") }, "pq", /not post-quantum/],
    ["a refused handshake", { run: { curl: () => ({ status: 35, stdout: "000" }) } }, "pq", /curl_exit=35/],
  ])("refused (exit 1): %s", async (_, opts, key, re) => {
    const w = deployWorld(opts);
    if (opts.dotenv) writeFileSync(join(w.repo, ".env"), "X=1\n");
    const { code, report } = await pre(w);
    expect(code).toBe(1);
    expect(report.preflight).toBe("refused");
    expect(report[key].status).toBe("refused");
    expect(report[key].reason).toMatch(re);
    if (key === "env") {
      expect(w.events).toEqual([]);
      expect([report.git.status, report.pq.status, report.state.status]).toEqual(["skipped", "skipped", "skipped"]);
    }
  });

  test.each([
    ["a trace answering 503", { traceStatus: 503 }, "pq"],
    ["a curl timeout", { run: { curl: () => ({ status: 28, stdout: "000" }) } }, "pq"],
    ["a failed git fetch", { run: { "git fetch": () => ({ status: 128, stdout: "" }) } }, "git"],
    ["curl not installed (spawn ENOENT)", { run: { curl: () => { throw new SpawnFailed("curl: spawn curl ENOENT"); } } }, "pq"],
    ["git not installed (spawn ENOENT)", { run: { "git fetch": () => { throw new SpawnFailed("git: spawn git ENOENT"); } } }, "git"],
    ["doppler not installed (spawn ENOENT)", { dopplerError: new SpawnFailed("doppler: spawn doppler ENOENT") }, "account"],
  ])("could not measure (exit 2): %s", async (_, opts, key) => {
    const { code, report } = await pre(deployWorld(opts));
    expect(code).toBe(2);
    expect(report.preflight).toBe("unmeasured");
    expect(report[key].status).toBe("unmeasured");
  });

  test("the state step always runs: a checkout behind main still reports this machine's pin", async () => {
    const w = deployWorld({ pin: PIN, etag: PIN, run: { "git rev-parse": (a) => ({ status: 0, stdout: a.at(-1) === "HEAD" ? "abc123" : "def456" }) } });
    const { code, report } = await pre(w);
    expect(code).toBe(1);
    expect(report.git.status).toBe("refused");
    expect([report.account.status, report.pq.status]).toEqual(["skipped", "skipped"]);
    expect(report.state).toEqual(notChecked(PIN));
  });

  test.each([
    ["git refused, state skipped", { dotenv: true }, 1, "refused", "skipped"],
    ["git unmeasured, state refused", { pin: PIN, pending: OTHER, run: { "git fetch": () => ({ status: 128, stdout: "" }) } }, 1, "refused", "refused"],
    ["pq unmeasured, state skipped", { pin: PIN, traceStatus: 503 }, 2, "unmeasured", "skipped"],
  ])("the worst verdict wins (refused > unmeasured > pass; skipped changes nothing): %s", async (_, opts, code, verdict, state) => {
    const w = deployWorld(opts);
    if (opts.pending) setPending(w, opts.pending);
    if (opts.dotenv) writeFileSync(join(w.repo, ".env"), "X=1\n");
    const r = await pre(w);
    expect([r.code, r.report.preflight]).toEqual([code, verdict]);
    expect(r.report.state.status).toBe(state);
  });

  test("a missing tool is SpawnFailed, which is 'could not measure'", () => {
    let err;
    try {
      runCommand("keyward-no-such-tool-synthetic", [], { capture: true });
    } catch (e) {
      err = e;
    }
    expect(err).toBeInstanceOf(SpawnFailed);
    expect(err).toBeInstanceOf(Unmeasured);
    expect(err.message).toMatch(/^keyward-no-such-tool-synthetic: /);
  });

  test("preflight makes exactly one Doppler call (KEYWARD_CF_ACCOUNT_ID) and opens no store (#14331, F1)", async () => {
    // denyPrivileged: a Tier-B read would also show as an unmeasured state step.
    for (const pending of [null, OTHER]) {
      const w = deployWorld({ pin: PIN, etag: PIN, denyPrivileged: true });
      if (pending) setPending(w, pending);
      const { code } = await pre(w);
      expect(code).toBe(pending ? 1 : 0);
      expect(w.dopplerCalls).toEqual([{ project: "soleur", config: "prd_terraform", name: "KEYWARD_CF_ACCOUNT_ID" }]);
      expect(w.storeCreds).toEqual([]);
    }
    // Negative control: the same harness records deployCore's Tier-B read and its store.
    const denied = deployWorld({ pin: PIN, etag: PIN, denyPrivileged: true });
    await expect(deployCore({}, denied.d)).rejects.toThrow(/denied TF_STATE_AWS_ACCESS_KEY_ID from soleur-infra-privileged\/prd/);
    const w = deployWorld({ pin: PIN, etag: PIN });
    await deployCore({}, w.d);
    expect(w.storeCreds).toHaveLength(1);
  });

  test("preflight takes no flags; --help and README list it as agent-safe and reading no remote state (#14331)", () => {
    expect(parseArgs(["preflight"])).toEqual({ cmd: "preflight", flags: {} });
    expect(() => parseArgs(["preflight", "--accept-state-etag", PIN])).toThrow(/unknown flag/);
    const preStart = HELP.indexOf("  preflight ");
    const deployStart = HELP.indexOf("  deploy ");
    expect(preStart).toBeGreaterThan(0);
    expect(deployStart).toBeGreaterThan(preStart);
    const preEntry = HELP.slice(preStart, deployStart);
    const agentSafeStart = HELP.indexOf("Agent-safe:");
    expect(agentSafeStart).toBeGreaterThan(deployStart);
    const agentSafeSentence = HELP.slice(agentSafeStart).split(/\.\s+/)[0] + ".";
    const STATE_READ = /read-only R2|AWS_|state (credentials|keys)|soleur-infra-privileged|liveEtag|lastModified|state guard/i;
    const flat = (t) => t.replace(/\s+/g, " ");
    expect(flat(preEntry)).toContain("It reads no remote state and no state credential");
    expect(flat(preEntry)).toContain("refused while $KEYWARD_HOME/state.etag.pending exists");
    expect(flat(preEntry)).toContain('skipped, "live state not checked; deploy checks it", with {pinned,pinnedEtag}');
    expect(preEntry).not.toMatch(STATE_READ);
    expect(preEntry).toContain("{preflight,env,git,account,pq,state}");
    expect(agentSafeSentence).toMatch(/and preflight \(it reads no keyward key or token file; it reads no\s+remote state, and its one Doppler read is KEYWARD_CF_ACCOUNT_ID, from\s+soleur\/prd_terraform as the caller\)/);
    expect(agentSafeSentence).not.toMatch(STATE_READ);

    const readmeLines = readFileSync(join(import.meta.dir, "..", "..", "README.md"), "utf8").split("\n");
    const deployStep2 = readmeLines.find((l) => l.includes("keyward-admin.ts preflight"));
    const agentSafeLine = readmeLines.find((l) => l.startsWith("Agent-safe:"));
    expect(deployStep2).toBeDefined();
    expect(agentSafeLine).toBeDefined();
    expect(deployStep2).toContain("It reads no remote state and no state credential");
    expect(deployStep2).toContain('`skipped` with the reason "live state not checked; deploy checks it"');
    expect(deployStep2).toContain("`pinnedEtag` is this machine's own pin, never an off-machine record");
    expect(deployStep2).not.toMatch(STATE_READ);
    expect(agentSafeLine).toContain("and `preflight`, which reads no keyward key or token file and no remote state (its one Doppler read is `KEYWARD_CF_ACCOUNT_ID`, from `soleur/prd_terraform` as the caller)");
    expect(agentSafeLine).not.toMatch(STATE_READ);
    // R1: the record is only the ETag printed at an apply or a re-pin.
    const recovery = readmeLines.find((l) => l.startsWith("**When the pin no longer matches the state"));
    expect(recovery).toContain("The off-machine record is **only** the ETag this machine printed at `== applied; the state is now …` or at its re-pin.");
    expect(recovery).toContain("A `preflight` line is never a record: its `state.pinnedEtag` is this machine's own pin");
    expect(recovery).not.toMatch(/state\.status|liveEtag/);
  });
});

describe("keyward-admin smokeCore", () => {
  const smokeWorld = (env = {}, health = { status: "ok" }) => {
    const events = [];
    const d = {
      env: { PATH: "/bin", ...env },
      need: (c) => events.push(`need:${c}`),
      run: (cmd) => (events.push(`run:${cmd}`), { status: 0, stdout: "200" }),
      fetch: async (url, init) => {
        const u = String(url);
        events.push(`fetch:${new URL(u).pathname}`);
        if (u.endsWith("/cdn-cgi/trace")) return new Response(TRACE_OK);
        if (u.endsWith("/health")) return Response.json(health);
        return new Response('{"error":"refused"}', { status: 401 });
      },
      sleep: async () => events.push("sleep"),
      statusJson: async () => (events.push("status"), { telemetry_failures: { count: 0 }, labels: [] }),
    };
    return { d, events };
  };

  test("environment first, then the PQ check, then /health, status, the unsigned probe", async () => {
    const w = smokeWorld();
    await smokeCore(w.d);
    expect(w.events).toEqual(["need:curl", "fetch:/cdn-cgi/trace", "run:curl", "fetch:/health", "status", "fetch:/v1/admin/status", "sleep", "status"]);
  });

  // K10: keyward chooses the /health body, so its length is unbounded. The escape runs on at
  // most 200 code points (longestUnsafeRegexRun), and the message is the same text as
  // capping remoteJson's whole output.
  test("K10: a huge non-ok /health body is capped before the escape and again after it; the message is unchanged", async () => {
    const health = { status: "degraded", pad: "\u200b\u009b".repeat(50000) };
    const w = smokeWorld({}, health);
    let err;
    const longest = await longestUnsafeRegexRun(async () => {
      err = await smokeCore(w.d, { pq: false }).then(() => undefined, (e) => e);
    });
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toBe(`/health: ${[...remoteJson(health)].slice(0, 200).join("")}`);
    expect(longest).toBeGreaterThan(0);
    expect(longest).toBeLessThanOrEqual(400); // 200 code points, at most 2 UTF-16 units each
  });

  test("after deploy's post-apply PQ check, smoke does not measure it again", async () => {
    const w = smokeWorld();
    await smokeCore(w.d, { pq: false });
    expect(w.events.slice(0, 2)).toEqual(["need:curl", "fetch:/health"]);
  });

  test("an interception variable or a foreign KEYWARD_URL refuses with zero calls", async () => {
    for (const env of [{ NODE_TLS_REJECT_UNAUTHORIZED: "0" }, { KEYWARD_URL: "https://example.invalid" }]) {
      const w = smokeWorld(env);
      await expect(smokeCore(w.d)).rejects.toThrow(AdminError);
      expect(w.events).toEqual([]);
    }
  });
});

describe("keyward-admin --help", () => {
  test("--help documents --accept-state-etag, preflight, the token path and no zone grant; deploy takes the flag", () => {
    for (const s of ["--accept-state-etag", "preflight", "bun --no-env-file apps/keyward/bin/keyward-admin.ts deploy", '"$XDG_RUNTIME_DIR/keyward/deploy-token"', "Every command refuses a KEYWARD_URL other than ORIGIN"]) expect(HELP).toContain(s);
    expect(HELP).not.toMatch(/zone/i);
    expect(parseArgs(["deploy", "--accept-state-etag", PIN]).flags).toEqual({ "accept-state-etag": PIN });
  });
});

describe("keyward-admin B-1b docs (HELP and README anchors)", () => {
  const README = readFileSync(join(import.meta.dir, "../../README.md"), "utf8");
  const section = (heading) => {
    const i = README.indexOf(heading);
    if (i < 0) return "";
    const rest = README.slice(i + heading.length);
    const next = rest.search(/\n#{2,3} /);
    return next < 0 ? rest : rest.slice(0, next);
  };

  test("HELP names rotate-admin-keys [--promote] as the resume step, deploy's rotation mode, the ack form and the window read-back", () => {
    expect(HELP).toMatch(/^ {2}rotate-admin-keys \[--promote\]/m);
    expect(HELP).toMatch(/--promote[^]{0,200}applied, but/);
    expect(HELP).toMatch(/rotation mode/);
    expect(HELP).toContain("ack-recovery --label L --expect-r-sha256 H --expect-age-r-sha256 A");
    expect(HELP).toMatch(/keyward_enroll line[^]{0,80}never from\s+(keyward_escrow or )?status/);
    expect(HELP).toMatch(/window[^]{0,600}reads the window back with status/);
  });

  // E13: the K13 and K16 texts, so reverting either goes red.
  test("K13: HELP's --promote resume step also covers an interrupted or unseen rotation deploy", () => {
    expect(HELP.replace(/\s+/g, " ")).toContain(`"applied, but ... run ${PROMOTE_CMD}", or after a rotation deploy that was interrupted or whose output you did not see`);
  });

  test("K16: README's half-pair repair is scoped to a .new that matches the committed keys; otherwise deploy's own message", () => {
    expect(README.replace(/\s+/g, " ")).toContain("For a half pair whose `.new` matches the committed keys, restore the missing `.new` from the password-manager entry holding the key committed in `config.js`; otherwise follow the message deploy prints.");
  });

  test("HELP's agent-safe sentence does not name rotate-admin-keys; it is among the typed-answer commands", () => {
    const safe = HELP.slice(HELP.indexOf("Agent-safe"));
    expect(firstSentence(safe)).not.toMatch(/rotate-admin-keys/);
    expect(safe).toMatch(/rotate-admin-keys/); // named as operator-only further on
    // F20: the check can fail: the word injected after the dot in admin-lock.key is caught.
    const injected = safe.replace("and preflight (", "and rotate-admin-keys, and preflight (");
    expect(firstSentence(injected)).toMatch(/rotate-admin-keys/);
    expect(injected.split(".")[0]).not.toMatch(/rotate-admin-keys/);
  });

  test("README: the commands row, the files table, the ack-recovery form and the rotation section", () => {
    expect(README).toMatch(/^\| `bin\/keyward-admin\.ts` \| Operator CLI: [^\n]*`rotate-admin-keys`/m);
    const table = section("## Files on the operator's machine").split("\n").filter((l) => l.startsWith("| `"));
    for (const f of ["admin-full.key.new", "admin-lock.key.new", "admin-full.key.old", "admin-lock.key.old"]) expect(table.some((row) => row.split(" | ")[0].includes(`\`${f}\``))).toBe(true);
    expect(section("## Operating")).toContain("bun $A ack-recovery --label prd --expect-r-sha256 <r_sha256> --expect-age-r-sha256 <age_r_sha256>");
    const rot = section("### Rotating the admin keys");
    expect(rot).not.toBe("");
    for (const s of ["bun $A rotate-admin-keys", "cmp -", "deploy_mismatch", "rotate-admin-keys --promote", "lock --lock-key", "admin-full.key.retired-", "suspected compromise"]) expect(rot).toContain(s);
    expect(rot).toMatch(/mv -n "\$KEYWARD_HOME"\/admin-full\.key\.old "\$KEYWARD_HOME"\/admin-full\.key\.new/);
    expect(rot).toMatch(/rm "\$KEYWARD_HOME"\/admin-full\.key\.new "\$KEYWARD_HOME"\/admin-lock\.key\.new/);
  });

  test("README: ack-recovery refused remedy and row 14 take the enroll line only from the newest replace run, never by matching status", () => {
    const refused = section("### ack-recovery refused");
    expect(refused).toMatch(/newest replace run/);
    expect(refused).toMatch(/never by matching `status`/);
    expect(refused).toMatch(/Never take an `--expect-\*` value from `status`/);
    expect(refused).toMatch(/never hash `status`'s `age_r`/);
    expect(refused).toMatch(/`arm`/);
    expect(refused).toContain("--expect-kek --discard-unacked-recovery");
    const row14 = README.split("\n").find((l) => l.startsWith("| 14 |"));
    expect(row14).toMatch(/newest replace run/);
    expect(row14).not.toMatch(/matches the label's/);
  });

  test("E1a: lock --lock-key reads admin-full.key only after a 401 signature (HELP and README); a missing admin-lock.key names only its entry", () => {
    const safe = firstSentence(HELP.slice(HELP.indexOf("Agent-safe"))).replace(/\s+/g, " ");
    expect(safe).toContain("only after a 401 signature refusal does it also read admin-full.key");
    const op = section("## Operating");
    expect(op).not.toContain("or when `admin-lock.key` is missing");
    // X15: classifyKey reads each key's .new, or its current file when there is no .new.
    expect(op).toContain("only after a 401 `signature` refusal does it also read each admin key's `.new` file, or the key itself when it has no `.new`");
    // X8: missingRepair names the entry, rotate-admin-keys and KEYWARD_HOME: never "only its entry".
    expect(op).toContain("a missing `admin-lock.key` gets the fixed repair (its password-manager entry, `rotate-admin-keys` if the key is lost, or `KEYWARD_HOME`) without reading any other key file");
    expect(README).not.toContain("names only its password-manager entry");
    const rot = section("### Rotating the admin keys");
    expect(rot).toContain("when `admin-full.key` is missing, the commands that load it (all but `lock --lock-key`)");
    expect(rot.replace(/\s+/g, " ")).toContain("on a 401 `signature` refusal they also read each admin key's `.new` file, or the key itself when it has no `.new`");
  });

  test("E7: README exit 3: the JSON is the first stderr line and a hint line may follow", () => {
    expect(section("## Operating")).toContain('3 keyward refused (the first stderr line is the JSON `{"error":"refused","status":N,"reason":"..."}`; a `keyward-admin: <hint>` line may follow)');
  });

  test("X9: HELP exit 3: the JSON is the first stderr line and a hint line may follow", () => {
    expect(HELP.replace(/\s+/g, " ")).toContain('3 keyward refused: the first stderr line is {"error":"refused","status":N,"reason":"..."}; a "keyward-admin: <hint>" line may follow');
  });

  test("X7: after a rollback each .old holds the refused key: it is checked against the refused or .new entry; step 6 skips a .old already gone", () => {
    const rot = section("### Rotating the admin keys").replace(/\s+/g, " ");
    for (const r of ["full", "lock"])
      expect(rot).toContain(`pass show keyward/admin-${r}.key.refused-<today> | cmp - "$KEYWARD_HOME"/admin-${r}.key.old # before step 6: keyward/admin-${r}.key.new`);
    expect(rot).toContain("After a rollback each `.old` file holds the refused rotated key, not the old one, so step 6's check cannot pass on it");
    expect(rot).not.toContain("then delete the `.old` files as in step 6");
    expect(rot).toContain("Skip the lines of a `.old` that does not exist");
  });

  test("E2, E3: rollback case 1 removes the new pair only after `not deployed yet` or `do not match`; step 6 checks each .old against the password manager first", () => {
    const rot = section("### Rotating the admin keys").replace(/\s+/g, " ");
    expect(rot).toContain("Only after `not deployed yet` or `do not match ADMIN_KEYS`");
    expect(rot).toContain("On any other result (a network error, another refusal, `nothing to promote`), stop: fix what it names and run the check again; remove nothing.");
    expect(rot).toContain("delete the `keyward/admin-full.key.new` and `keyward/admin-lock.key.new` password-manager entries");
    expect(rot).toContain("fires one expected `refusal` (`signature`) page, as in step 5: do not lock for it");
    for (const r of ["full", "lock"]) expect(rot).toContain(`pass show keyward/admin-${r}.key.retired-<date> | cmp - "$KEYWARD_HOME"/admin-${r}.key.old`);
  });

  test("README: deploy_mismatch triage names the rotation case; the exit-code paragraph names --promote", () => {
    const tri = README.split("\n").find((l) => l.startsWith("- **`deploy_mismatch`**"));
    expect(tri).toMatch(/config\.js` rotation PR[^]*expected/);
    expect(section("## Operating")).toMatch(/after a rotation deploy: `rotate-admin-keys --promote` first, then `smoke`/);
    expect(section("## Operating")).toMatch(/operator-only, and so is `rotate-admin-keys`/);
  });
});

describe("keyward-admin reset-label (#13895)", () => {
  test("parseArgs & resetLabelBody: valid inputs and exit-64 UsageError rejections before key/network", () => {
    const p1 = parseArgs(["reset-label", "--label", "prd", "--expect-kek-version", "1"]);
    expect(p1.cmd).toBe("reset-label");
    expect(resetLabelBody(p1.flags)).toEqual({ label: "prd", expect_kek_version: 1 });

    const p2 = parseArgs(["reset-label", "--label", "rehearsal", "--expect-kek-version", "none", "--reason", "orphan recovery"]);
    expect(resetLabelBody(p2.flags)).toEqual({ label: "rehearsal", expect_kek_version: null, reason: "orphan recovery" });

    const badArgvs = [
      [["reset-label", "--expect-kek-version", "1"], /--label/],
      [["reset-label", "--label", "staging", "--expect-kek-version", "1"], /--label/],
      [["reset-label", "--label", "PRD", "--expect-kek-version", "1"], /--label/],
      [["reset-label", "--label", "prd"], /--expect-kek-version/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "0"], /--expect-kek-version/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "01"], /--expect-kek-version/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "1e2"], /--expect-kek-version/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "-1"], /--expect-kek-version/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "abc"], /--expect-kek-version/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "9007199254740991"], /--expect-kek-version/], // MAX_SAFE_INTEGER
      [["reset-label", "--label", "prd", "--expect-kek-version", "9007199254740992"], /--expect-kek-version/], // MAX_SAFE_INTEGER + 1
      [["reset-label", "--label", "prd", "--expect-kek-version", "1", "--reason", ""], /--reason/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "1", "--reason", "   "], /--reason/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "1", "--reason", "a".repeat(201)], /--reason/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "1", "--reason", "bad\nline"], /--reason/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "1", "--reason", "bad\x1b[31m"], /--reason/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "1", "--reason", "bad\u202etext"], /--reason/],
      [["reset-label", "--label", "prd", "--expect-kek-version", "1", "--expect-kek"], /unknown flag --expect-kek/],
    ];
    for (const [argv, msgRe] of badArgvs) {
      let caught = null;
      try {
        parseArgs(argv);
      } catch (e) {
        caught = e;
      }
      expect(caught).toBeInstanceOf(UsageError);
      expect(exitCodeFor(caught)).toBe(64);
      expect(caught.message).toMatch(msgRe);
    }
    // Invalid CLI args exit 64 before touching KEYWARD_URL or KEYWARD_HOME
    const r = spawnSync(process.execPath, [CLI, "reset-label", "--label", "prd", "--expect-kek-version", "0"], {
      cwd: dir,
      env: { PATH: process.env.PATH, HOME: dir, KEYWARD_HOME: join(dir, "no-home"), KEYWARD_URL: "https://wrong.example.invalid" },
      encoding: "utf8",
    });
    expect(r.status).toBe(64);
    expect(r.stdout).toBe("");

    // Interception env var refuses BEFORE reading admin-full.key / KEYWARD_HOME (subprocess wiring)
    for (const badEnv of [{ HTTPS_PROXY: "http://127.0.0.1:8080" }, { NODE_TLS_REJECT_UNAUTHORIZED: "0" }]) {
      const ir = spawnSync(process.execPath, [CLI, "reset-label", "--label", "prd", "--expect-kek-version", "1"], {
        cwd: dir,
        env: { PATH: process.env.PATH, HOME: dir, KEYWARD_HOME: join(dir, "no-home"), ...badEnv },
        encoding: "utf8",
      });
      expect(ir.status).toBe(1);
      expect(ir.stdout).toBe("");
      expect(ir.stderr).toMatch(/refusing with (HTTPS_PROXY|NODE_TLS_REJECT_UNAUTHORIZED)/);
      expect(ir.stderr).not.toMatch(/missing:/);
    }
  });

  const cleanStatus = (over = {}) => ({
    global_lock: null,
    labels: [
      {
        label: "prd",
        has_kek: false,
        kek_version: null,
        host_key_fp: null,
        last_counter: null,
        pinned_ipv4: null,
        window: null,
        recovery: { acked: true, acked_at: 100, r_sha256: "a".repeat(64) },
        ...over,
      },
    ],
  });

  const mkDeps = (over = {}) => {
    const out = [];
    const err = [];
    const calls = [];
    const d = {
      body: { label: "prd", expect_kek_version: 1, reason: "drill" },
      env: {},
      execArgv: [],
      attend: async (q, want) => {
        calls.push(["attend", q, want]);
      },
      send: async (b) => {
        calls.push(["send", b]);
        return { reset: true, previous_kek_version: 1, next_kek_version: 2 };
      },
      status: async () => {
        calls.push(["status"]);
        return cleanStatus();
      },
      out: (s) => out.push(s),
      err: (s) => err.push(s),
      ...over,
    };
    return { d, out, err, calls };
  };

  test("resetLabelCore: refuses interception env vars and execArgv before prompting or sending", async () => {
    for (const patch of [
      { env: { HTTPS_PROXY: "http://127.0.0.1:8080" } },
      { env: { NODE_TLS_REJECT_UNAUTHORIZED: "0" } },
      { env: { BUN_INSPECT: "1" } },
      { execArgv: ["--preload", "/tmp/x.js"] },
      { execArgv: ["--inspect"] },
    ]) {
      const { d, calls, out } = mkDeps(patch);
      await expect(resetLabelCore(d)).rejects.toThrow(AdminError);
      expect(calls).toEqual([]);
      expect(out).toEqual([]);
    }
  });

  test("resetLabelCore: requires exact 'reset <label>' confirmation, reads back all 6 fields, prints stdout only on verified match, directionally controls stderr notes", async () => {
    // Unacked recovery + --reason present -> both notes emitted
    const { d, out, err, calls } = mkDeps({ status: async () => (calls.push(["status"]), cleanStatus({ recovery: { acked: false, acked_at: null, r_sha256: "a".repeat(64) } })) });
    const res = await resetLabelCore(d);
    expect(res).toEqual({ reset: true, previous_kek_version: 1, next_kek_version: 2 });
    expect(calls.map((c) => c[0])).toEqual(["attend", "send", "status"]);
    expect(calls[0][2]).toBe("reset prd");
    expect(out).toEqual([JSON.stringify({ reset: true, previous_kek_version: 1, next_kek_version: 2 })]);
    expect(err.join("")).toMatch(/unacknowledged recovery/i);
    expect(err.join("")).toMatch(/--reason is sent verbatim to Sentry/);

    // Positive direction control: acked recovery + no --reason -> neither note emitted
    const { d: dAck, err: errAck } = mkDeps({ body: { label: "prd", expect_kek_version: 1 } });
    await resetLabelCore(dAck);
    expect(errAck.join("")).not.toMatch(/unacknowledged recovery/i);
    expect(errAck.join("")).not.toMatch(/--reason is sent verbatim/);

    // Rejects bare label confirmation without sending
    const { d: d2, calls: c2, out: o2 } = mkDeps({
      attend: async (_q, want) => {
        if ("prd" !== want) throw new AdminError("not confirmed; nothing sent");
      },
    });
    await expect(resetLabelCore(d2)).rejects.toThrow(/not confirmed; nothing sent/);
    expect(c2).toEqual([]);
    expect(o2).toEqual([]);
  });

  test("resetLabelCore: end-to-end against in-memory Worker (including 401 rotation hint on POST without calling status)", async () => {
    const env = makeEnv();
    const k = await cliKeys();
    const w = await call(env, await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), k.full, { base: BASE }));
    expect(w.status).toBe(200);
    const host = await genKey();
    expect((await enroll(env, host, { label: "prd", ip: IP })).status).toBe(200);

    const out = [];
    const err = [];
    const res = await resetLabelCore({
      body: { label: "prd", expect_kek_version: 1 },
      env: {},
      execArgv: [],
      attend: async () => {},
      send: async (b) => {
        const r = await call(env, await adminRequest("reset-label", b, k.full, { base: BASE }));
        if (r.status !== 200) throw new AdminRefusal(r.status, r.json?.reason ?? "unknown");
        return r.json;
      },
      status: async () => {
        const r = await call(env, await adminRequest("status", {}, k.full, { base: BASE }));
        if (r.status !== 200) throw new AdminRefusal(r.status, r.json?.reason ?? "unknown");
        return r.json;
      },
      out: (s) => out.push(s),
      err: (s) => err.push(s),
    });
    expect(res).toEqual({ reset: true, previous_kek_version: 1, next_kek_version: 2 });
    expect(out).toEqual([JSON.stringify(res)]);
    expect(err.join("")).toMatch(/unacknowledged recovery/i);

    // 401 signature on POST with withRotationHint exits 3 and never calls status
    const statusCalls = [];
    const pendingClassify = async () => ({
      full: { state: "pending", verifies: true, cur: "a", neu: "b", old: "c", hasCur: true },
      lock: { state: "pending", verifies: true, cur: "d", neu: "e", old: "f", hasCur: true },
    });
    let caught = null;
    try {
      await resetLabelCore({
        body: { label: "prd", expect_kek_version: 1 },
        env: {},
        execArgv: [],
        attend: async () => {},
        send: () => withRotationHint(Promise.reject(new AdminRefusal(401, "signature")), dir, pendingClassify),
        status: async () => (statusCalls.push(1), cleanStatus()),
        out: () => {},
        err: () => {},
      });
    } catch (e) {
      caught = e;
    }
    expect(caught).toBeInstanceOf(AdminRefusal);
    expect(exitCodeFor(caught)).toBe(3);
    expect(caught.hint).toContain(PROMOTE_CMD);
    expect(statusCalls).toEqual([]);
  });

  test("resetLabelCore: malformed 200 and status read-back failures/mismatches exit 1 with empty stdout, H8-sanitized stderr, and explicitly advise not running reset-label again", async () => {
    const cases = [
      ["malformed 200 ({})", { send: async () => ({}) }, { noStatus: true }],
      ["malformed 200 (null)", { send: async () => null }, { noStatus: true }],
      ["status throws network error", { status: async () => Promise.reject(new Error("boom\x1b[31m")) }, {}],
      ["status throws AdminRefusal", { status: async () => Promise.reject(new AdminRefusal(401, "signature")) }, {}],
      ["status missing label", { status: async () => ({ labels: [] }) }, {}],
      ["status duplicate label", { status: async () => ({ labels: [cleanStatus().labels[0], cleanStatus().labels[0]] }) }, {}],
      ["status error entry", { status: async () => ({ labels: [{ label: "prd", error: "unreachable" }] }) }, {}],
      ["has_kek still true", { status: async () => cleanStatus({ has_kek: true }) }, { expectText: "has_kek = true" }],
      ["kek_version not null", { status: async () => cleanStatus({ kek_version: 1 }) }, { expectText: "kek_version = 1" }],
      ["host_key_fp ANSI/control garbage", { status: async () => cleanStatus({ host_key_fp: "bad\x1b[31m" }) }, { expectText: "host_key_fp = <invalid>" }],
      ["last_counter not null", { status: async () => cleanStatus({ last_counter: 4 }) }, { expectText: "last_counter = 4" }],
      ["pinned_ipv4 not null", { status: async () => cleanStatus({ pinned_ipv4: "203.0.113.7" }) }, { expectText: "pinned_ipv4 = 203.0.113.7" }],
      ["window non-null open object", { status: async () => cleanStatus({ window: { open: true, secret: "\x1b[31mevil" } }) }, { expectText: "window = <open>" }],
      ["window non-null malformed object", { status: async () => cleanStatus({ window: { bogus: "evil\x1b[31m" } }) }, { expectText: "window = <invalid>" }],
    ];
    for (const [name, patch, check] of cases) {
      const { d, out, calls } = mkDeps(patch);
      let caught = null;
      try {
        await resetLabelCore(d);
      } catch (e) {
        caught = e;
      }
      expect(caught, name).toBeInstanceOf(AdminError);
      expect(caught, name).not.toBeInstanceOf(AdminRefusal);
      expect(exitCodeFor(caught), name).toBe(1);
      expect(out, name).toEqual([]);
      expect(caught.message, name).not.toContain("\x1b");
      expect(caught.message, name).not.toContain("evil");
      expect(caught.message, name).toMatch(/do not run reset-label again/i);
      if (check.noStatus) expect(calls.map((c) => c[0]), name).not.toContain("status");
      if (check.expectText) expect(caught.message, name).toContain(check.expectText);
    }
  });

  // Wire main(["reset-label", ...]) through resetLabelCmd against Bun.serve fakeWorker (mirrors windowViaMain)
  async function resetLabelViaMain({ editStatus, editReset, argv = ["reset-label", "--label", "prd", "--expect-kek-version", "1"], answer = "reset prd" } = {}) {
    const env = makeEnv();
    const pair = { full: await newKeyPair(), lock: await newKeyPair() };
    ADMIN_KEYS.full = pair.full.pubB64;
    ADMIN_KEYS.lock = pair.lock.pubB64;
    const home = keyHome();
    putKey(join(home, NAME.full), pair.full);
    const fullKey = await loadPrivateKey(join(home, NAME.full));
    expect((await call(env, await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), fullKey, { base: BASE }))).status).toBe(200);
    expect((await enroll(env, await genKey(), { label: "prd", ip: IP })).status).toBe(200);
    const fw = fakeWorker(env, {
      edit: (path, r) => {
        if (path === "/v1/admin/status" && editStatus) return editStatus(r);
        if (path === "/v1/admin/reset-label" && editReset && r.status === 200) return Response.json(editReset(structuredClone(r.json)));
        return null;
      },
    });
    const asked = [];
    try {
      const io = await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, () =>
        routeOrigin(fw.url, () => captureIo(() => main(argv, { tty: async (q) => (asked.push(q), answer) }))),
      );
      return { ...io, seen: fw.seen, asked };
    } finally {
      fw.srv.stop(true);
    }
  }

  test("main reset-label: end-to-end wiring via resetLabelCmd (happy path, remoteJson escaping, tampered status, post-reset status 401 stays exit 1)", async () => {
    const note = "x\u009b31my\u007fz\u2028w\u061cv";
    const ok = await resetLabelViaMain({ editReset: (j) => ({ ...j, note }) });
    expect(ok.e).toBeUndefined();
    expect(ok.seen).toEqual(["/v1/admin/reset-label", "/v1/admin/status"]);
    expect(ok.asked).toEqual(['Type "reset prd" to delete the KEK for prd: ']);
    const outText = ok.stdout.join("\n");
    expect(outText).toContain("x\\u009b31my\\u007fz\\u2028w\\u061cv");
    expect(JSON.parse(outText)).toMatchObject({ reset: true, previous_kek_version: 1, next_kek_version: 2, note });

    // Tampered post-reset status exits 1 with empty stdout
    const tampered = await resetLabelViaMain({
      editStatus: (r) => {
        const j = structuredClone(r.json);
        j.labels.find((l) => l.label === "prd").has_kek = true;
        return Response.json(j);
      },
    });
    expect(tampered.e).toBeInstanceOf(AdminError);
    expect(exitCodeFor(tampered.e)).toBe(1);
    expect(tampered.stdout).toEqual([]);
    expect(tampered.seen).toEqual(["/v1/admin/reset-label", "/v1/admin/status"]);

    // 401 on post-reset status stays exit 1 AdminError (no rotation hint)
    const status401 = await resetLabelViaMain({
      editStatus: () => Response.json({ error: "refused", reason: "signature" }, { status: 401 }),
    });
    expect(status401.e).toBeInstanceOf(AdminError);
    expect(status401.e).not.toBeInstanceOf(AdminRefusal);
    expect(exitCodeFor(status401.e)).toBe(1);
    expect(status401.e.hint).toBeUndefined();
    expect(status401.stdout).toEqual([]);
  });

  test("resetLabelCore: phase-split SignalSource handling (prompt vs in-flight POST vs post-reset status)", async () => {
    const makeSig = () => {
      const ee = new EventEmitter();
      return { ee, signals: { on: (s, h) => ee.on(s, h), off: (s, h) => ee.off(s, h) } };
    };

    // 1. SIGINT at prompt -> exit 130 with "nothing sent"
    {
      const { ee, signals } = makeSig();
      const codes = [];
      const msgs = [];
      const origErr = console.error;
      console.error = (...a) => msgs.push(a.join(" "));
      try {
        const { d, out } = mkDeps({
          signals,
          exit: (c) => {
            codes.push(c);
            throw new Error(`EXIT:${c}`);
          },
          attend: async () => {
            ee.emit("SIGINT", "SIGINT");
            await new Promise(() => {});
          },
        });
        await expect(resetLabelCore(d)).rejects.toThrow("EXIT:130");
        expect(out).toEqual([]);
        expect(codes).toEqual([130]);
        expect(msgs.join("\n")).toContain("nothing sent");
      } finally {
        console.error = origErr;
      }
    }

    // 2. SIGINT during POST -> held until POST settles, exit 130, empty stdout, status-check warning
    {
      const { ee, signals } = makeSig();
      const codes = [];
      const msgs = [];
      let postSettled = false;
      const origErr = console.error;
      console.error = (...a) => msgs.push(a.join(" "));
      try {
        const { d, out, calls } = mkDeps({
          signals,
          exit: (c) => {
            codes.push(c);
            throw new Error(`EXIT:${c}`);
          },
          send: async (b) => {
            calls.push(["send", b]);
            ee.emit("SIGINT", "SIGINT");
            await Promise.resolve();
            await Promise.resolve();
            expect(codes).toEqual([]); // deferred until POST settles
            postSettled = true;
            return { reset: true, previous_kek_version: 1, next_kek_version: 2 };
          },
        });
        await expect(resetLabelCore(d)).rejects.toThrow("EXIT:130");
        expect(postSettled).toBe(true);
        expect(calls.map((c) => c[0])).toEqual(["attend", "send"]);
        expect(out).toEqual([]);
        expect(codes).toEqual([130]);
        expect(msgs.join("\n")).not.toContain("nothing sent");
        expect(msgs.join("\n")).toMatch(/keyward-admin status/);
      } finally {
        console.error = origErr;
      }
    }

    // 3. SIGINT during post-reset status read-back -> exit 130, empty stdout, "already returned 200", NEVER "nothing sent"
    {
      const { ee, signals } = makeSig();
      const codes = [];
      const msgs = [];
      const origErr = console.error;
      console.error = (...a) => msgs.push(a.join(" "));
      try {
        const { d, out } = mkDeps({
          signals,
          exit: (c) => {
            codes.push(c);
            throw new Error(`EXIT:${c}`);
          },
          status: async () => {
            ee.emit("SIGINT", "SIGINT");
            await new Promise(() => {});
          },
        });
        await expect(resetLabelCore(d)).rejects.toThrow("EXIT:130");
        expect(out).toEqual([]);
        expect(codes).toEqual([130]);
        expect(msgs.join("\n")).toContain("already returned 200");
        expect(msgs.join("\n")).not.toContain("nothing sent");
      } finally {
        console.error = origErr;
      }
    }
  });

  test("HELP and README document reset-label accurately after ack-recovery, in rotation lists, and outside Agent-safe first sentence", () => {
    const ackIdx = HELP.indexOf("  ack-recovery ");
    const rstIdx = HELP.indexOf("  reset-label ");
    const preIdx = HELP.indexOf("  preflight ");
    expect(ackIdx).toBeGreaterThan(-1);
    expect(rstIdx).toBeGreaterThan(ackIdx);
    expect(preIdx).toBeGreaterThan(rstIdx);
    expect(HELP).toContain("reset-label --label L --expect-kek-version <N|none> [--reason TEXT]");
    const rstEntry = HELP.slice(rstIdx, preIdx);
    expect(rstEntry).toMatch(/delete the label's KEK/);
    expect(rstEntry).toMatch(/no PII or secrets/);
    const safe = HELP.slice(HELP.indexOf("Agent-safe"));
    expect(firstSentence(safe)).not.toMatch(/reset-label/);

    const readme = readFileSync(join(import.meta.dir, "../../README.md"), "utf8");
    expect(readme).toContain("`status`, `lock`, `window`, `arm`, `ack-recovery`, `reset-label`");
    expect(readme).toContain("`window`, `lock`, `arm`, `status`, `ack-recovery`, `reset-label`");
    expect(readme).not.toContain("tracked in #13895");
  });
});

describe("keyward-admin ADMIN_KEYS leak guard (runs last)", () => {
  test("every suite restored ADMIN_KEYS: they equal the copy taken at module load", () => {
    expect({ ...ADMIN_KEYS }).toEqual({ ...ADMIN_KEYS_AT_LOAD });
    expect(ADMIN_KEYS_AT_LOAD.full).toBeString();
  });
});
