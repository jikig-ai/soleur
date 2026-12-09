// keyward-admin builds the exact envelopes the DO verifies: round-trip them
// through the in-memory Worker rather than re-deriving the canonical bytes.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { EventEmitter } from "node:events";
import {
  AGE_RECIPIENT_RE,
  AdminError,
  AdminRefusal,
  FIRST_MIGRATIONS,
  HELP,
  PQ_REFUSED_ENV,
  STATE_BUCKET,
  STATE_KEY,
  WATCH_TRIGGER_EVENT,
  Unmeasured,
  UsageError,
  ackRecoveryCore,
  adminKeysCommitted,
  adminRequest,
  applyWithRepin,
  assertHttps,
  assertOriginPinned,
  baseUrl,
  deployCore,
  exitCodeFor,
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
  r2StateStore,
  readPin,
  readResponse,
  readSecretFile,
  recheckState,
  recoveryRToBase64,
  refuseInterceptionEnv,
  resolveDeployAccount,
  smokeCore,
  stateGuard,
  sweepKeygenTemps,
  tfvarsFiles,
  ttyLine,
  windowBody,
  withSignalCleanup,
  writePin,
} from "../../bin/keyward-admin.ts";
import { ADMIN_KEYS, CF_ACCOUNT_ID, ORIGIN } from "../src/config.js";
import { b64, sha256Hex } from "../src/crypto.js";
import { call, captureFetch, enroll, genKey, makeEnv } from "./helpers.js";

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

  async function enrolledWithR(rBytes) {
    const env = makeEnv();
    const k = await cliKeys();
    expect((await call(env, await adminRequest("window", windowBody({ label: "prd", "pin-ipv4": IP }), k.full, { base: BASE }))).status).toBe(200);
    const host = await genKey();
    const e = await enroll(env, host, { label: "prd", ip: IP, age_r: "AGE-CIPHERTEXT-OF-R", r_sha256: await sha256Hex(rBytes) });
    expect(e.status).toBe(200);
    const status = async () => (await call(env, await adminRequest("status", {}, k.full, { base: BASE }))).json;
    const posted = [];
    const post = async (req) => {
      posted.push(new URL(req.url).pathname);
      const r = await call(env, req);
      if (r.status !== 200) throw new AdminRefusal(r.status, r.json?.reason ?? "?");
      return r.json;
    };
    return { env, k, status, posted, post };
  }

  test("round trip through the CLI request builder: shown, pasted back, acknowledged", async () => {
    const { k, status, posted, post } = await enrolledWithR(R);
    const out = [];
    const res = await ackRecoveryCore({
      label: "prd",
      status: await status(),
      key: k.full,
      base: BASE,
      decrypt: (ct) => {
        expect(ct).toBe("AGE-CIPHERTEXT-OF-R");
        return R;
      },
      write: (s) => out.push(s),
      prompt: async () => b64(R),
      post,
    });
    expect(res).toEqual({ acked: true });
    expect(posted).toEqual(["/v1/admin/ack-recovery"]);
    expect(out.join("")).toContain(b64(R));
    const after = (await status()).labels.find((l) => l.label === "prd").recovery;
    expect(after.acked).toBe(true);
    expect(after.age_r).toBeUndefined();
  });

  test("a wrong paste sends nothing", async () => {
    const { k, status, posted, post } = await enrolledWithR(R);
    const run = ackRecoveryCore({
      label: "prd",
      status: await status(),
      key: k.full,
      base: BASE,
      decrypt: () => R,
      write: () => {},
      prompt: async () => new TextDecoder().decode(R),
      post,
    });
    await expect(run).rejects.toThrow(/does not match; nothing sent/);
    expect(posted).toEqual([]);
    expect((await status()).labels[0].recovery.acked).toBe(false);
  });

  test("an R that is not 32 bytes is never printed nor acknowledged", async () => {
    const short = R.subarray(0, 31);
    const { k, status, posted, post } = await enrolledWithR(short);
    const out = [];
    let asked = false;
    const run = ackRecoveryCore({
      label: "prd",
      status: await status(),
      key: k.full,
      base: BASE,
      decrypt: () => short,
      write: (s) => out.push(s),
      prompt: async () => {
        asked = true;
        return b64(short);
      },
      post,
    });
    await expect(run).rejects.toThrow(/expected 32/);
    expect(out).toEqual([]);
    expect(asked).toBe(false);
    expect(posted).toEqual([]);
  });

  test("an R whose sha256 differs from the enrolled one is never printed", async () => {
    const { k, status, posted, post } = await enrolledWithR(R);
    const out = [];
    const other = new Uint8Array(32).fill(7);
    const run = ackRecoveryCore({ label: "prd", status: await status(), key: k.full, base: BASE, decrypt: () => other, write: (s) => out.push(s), prompt: async () => b64(other), post });
    await expect(run).rejects.toThrow(/does not match the enrolled r_sha256/);
    expect(out).toEqual([]);
    expect(posted).toEqual([]);
  });
});

describe("keyward-admin safety", () => {
  test("refuses non-https URLs", () => {
    expect(() => assertHttps("http://keyward.soleur.ai")).toThrow(AdminError);
    expect(() => assertHttps("not a url")).toThrow(AdminError);
    expect(assertHttps("https://keyward.soleur.ai/x")).toBe("https://keyward.soleur.ai");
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

  test("--help documents exit codes, the agent-safe command and the attended gates", () => {
    for (const s of ["0   done", "1   error", "2   preflight only: could not measure", "3   keyward refused", "64  bad command line", "Agent-safe: lock --lock-key", "and preflight (it reads no key and no token)", '"arm"', "--discard-unacked-recovery", "base64"]) {
      expect(HELP).toContain(s);
    }
  });

  test("--help never calls status agent-safe: it signs with admin-full.key (D3)", () => {
    const statusLine = HELP.split("\n").findIndex((l) => /^\s+status\s/.test(l));
    expect(HELP.split("\n").slice(statusLine, statusLine + 2).join(" ")).toMatch(/operator-only/);
    const safe = HELP.slice(HELP.indexOf("Agent-safe"));
    expect(safe.split(".")[0]).not.toMatch(/status/);
    expect(safe).toMatch(/operator-only \(ADR-341 D3\): status too/);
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
    writeFileSync(join(home, "admin-lock.key"), "keep", { mode: 0o600 });
    writeFileSync(join(home, "keygen-notes"), "keep");
    expect(sweepKeygenTemps(home)).toEqual([".keygen-AbC123"]);
    expect(existsSync(join(home, ".keygen-AbC123"))).toBe(false);
    expect(existsSync(join(home, "admin-lock.key"))).toBe(true);
    expect(existsSync(join(home, "keygen-notes"))).toBe(true);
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
      for (const argv of [["status"], ["lock", "--lock-key"], ["arm"], ["window", "--label", "rehearsal", "--no-pin"]]) {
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
    await expect(stateGuard(s.store, PIN, PIN, OTHER)).rejects.toThrow(/is not the pending ETag/);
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
    // A file already at the temp path is never written through (O_EXCL), and is not ours to remove.
    const tmp = `${p}.tmp-${process.pid}`;
    writeFileSync(tmp, "planted", { mode: 0o600 });
    expect(() => writePin(p, NEW)).toThrow(/cannot write/);
    expect(readFileSync(tmp, "utf8")).toBe("planted");
    expect(readPin(p)).toBe(OTHER);
    rmSync(tmp);
    chmodSync(p, 0o644);
    expect(() => readPin(p)).toThrow(/readable by group or others/);
    const link = join(dir, "link.etag");
    symlinkSync(p, link);
    expect(() => readPin(link)).toThrow(/symlink/);
  });
});

describe("keyward-admin applyWithRepin (Guard 6, CTO D1/D2)", () => {
  const paths = () => {
    const p = join(dir, "state.etag");
    return { p, pending: `${p}.pending` };
  };

  test("a successful apply pins the new ETag", async () => {
    const { p, pending } = paths();
    expect(await applyWithRepin(() => 0, fakeStore({ head: H(`"${NEW}"`) }).store, p, null)).toEqual(H(NEW));
    expect(readPin(p)).toBe(NEW);
    expect(existsSync(pending)).toBe(false);
  });

  test("after a successful apply, an absent or unreadable state is its own 'applied, ' error and the pin is unchanged", async () => {
    const { p } = paths();
    writePin(p, PIN);
    await expect(applyWithRepin(() => 0, fakeStore({ head: null }).store, p, PIN)).rejects.toThrow(`applied, but ${STATE_KEY} is absent`);
    await expect(applyWithRepin(() => 0, fakeStore({ head: new Error("503") }).store, p, PIN)).rejects.toThrow(/^applied, but the state ETag could not be re-pinned/);
    expect(readPin(p)).toBe(PIN);
  });

  test("a failed apply that left the state unchanged keeps the pin and writes no pending", async () => {
    const { p, pending } = paths();
    writePin(p, PIN);
    await expect(applyWithRepin(() => 1, fakeStore({ head: H(LIVE) }).store, p, PIN)).rejects.toThrow(/terraform apply failed \(exit 1\); the state is unchanged .*the pin is kept/);
    await expect(applyWithRepin(() => 1, fakeStore({ head: null }).store, join(dir, "first.etag"), null)).rejects.toThrow(/state is unchanged \(absent\)/);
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
    await applyWithRepin(() => 1, s.store, p, g.pin).catch((e) => (err = e));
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
      ),
    ).rejects.toThrow(/spawn terraform ENOENT/);
    expect(existsSync(p)).toBe(false);
    expect(existsSync(pending)).toBe(false);
    expect(s.calls).toEqual([]);
  });

  test("a failed apply whose state ETag cannot be read keeps the pin", async () => {
    const { p } = paths();
    writePin(p, PIN);
    await expect(applyWithRepin(() => 1, fakeStore({ head: new Error("503") }).store, p, PIN)).rejects.toThrow(/terraform apply failed \(exit 1\), and the state ETag could not be read/);
    expect(readPin(p)).toBe(PIN);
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
    await expect(withSignalCleanup(() => {}, "x", (defer) => defer(() => applyWithRepin(apply, s.store, p, PIN), "y"), { signals: em, exit: exitTo(codes) })).rejects.toThrow("exit 143");
    expect(codes).toEqual([143]);
    expect(readPin(p)).toBe(PIN);
    expect(readPin(`${p}.pending`)).toBe(OTHER);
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
  // Serves HEAD /<bucket>/<key> and ListObjectsV2 from a scripted map; nothing leaves localhost.
  function fakeS3(routes) {
    const seen = [];
    const srv = Bun.serve({
      port: 0,
      async fetch(req) {
        const u = new URL(req.url);
        seen.push(`${req.method} ${u.pathname}${u.search}`);
        const r = routes(req.method, decodeURIComponent(u.pathname), u.searchParams);
        return r instanceof Promise ? r : r;
      },
    });
    return { srv, seen, url: `http://localhost:${srv.port}` };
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

  test("count: a 2xx listing without KeyCount, or with a KeyCount that disagrees, throws (never read as empty)", async () => {
    for (const [body, re] of [
      [listXml({ keys: [], keyCount: null }), /the answer has no KeyCount/],
      [listXml({ keys: [], keyCount: 3 }), /KeyCount 3 but 0 keys/],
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
});

// --- deployCore / preflightCore / smokeCore driven with fakes (Guards 1, 4, 6; D6-D8) ---
const CREATE_PLAN = {
  resource_changes: [
    { address: "cloudflare_workers_script.keyward", type: "cloudflare_workers_script", change: { actions: ["create"], before: null, after: { migrations: FIRST_MIGRATIONS }, after_unknown: {} } },
  ],
};

// One fake world: every dependency records an event; files live under the test's dir.
function deployWorld(opts = {}) {
  ADMIN_KEYS.full = "synthetic-full";
  ADMIN_KEYS.lock = "synthetic-lock";
  const events = [];
  const base = mkdtempSync(join(dir, "world-"));
  const repo = join(base, "repo");
  const infra = join(repo, "apps", "keyward", "infra");
  mkdirSync(join(infra, ".terraform"), { recursive: true });
  const home = join(base, "home");
  mkdirSync(home, { recursive: true, mode: 0o700 });
  const rt = join(base, "runtime");
  mkdirSync(rt, { recursive: true, mode: 0o700 });
  const deployFile = join(rt, "deploy-token");
  const minterFile = join(rt, "minter-token");
  writeFileSync(deployFile, "SYNTHETIC-DEPLOY-TOKEN", { mode: 0o600 });
  writeFileSync(minterFile, "SYNTHETIC-MINTER-TOKEN", { mode: 0o600 });
  if (opts.pin) writePin(join(home, "state.etag"), opts.pin);
  const state = { etag: opts.etag ?? null };
  const tfEnvs = [];
  const signals = new EventEmitter();
  const exitCodes = [];
  const overrides = opts.run ?? {};
  let verifies = 0;
  const d = {
    env: { PATH: "/usr/bin:/bin", KEYWARD_DEPLOY_TOKEN_FILE: deployFile, ...(opts.env ?? {}) },
    repo,
    infra,
    home,
    cwd: () => opts.cwd ?? repo,
    need: (c) => events.push(`need:${c}`),
    run: (cmd, args, o = {}) => {
      const sub = cmd === "terraform" ? args[0] : cmd === "git" ? args[2] : "";
      const key = sub ? `${cmd} ${sub}` : cmd;
      events.push(`run:${key}`);
      if (cmd === "terraform") tfEnvs.push(o.env);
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
        return Response.json({ result: { status: "active", id: `tok${++verifies}` } });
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
      if (name === "KEYWARD_CF_ACCOUNT_ID") return opts.account ?? CF_ACCOUNT_ID;
      return `SYNTHETIC-${name}`;
    },
    store: () => ({
      count: async (prefix, match) => {
        events.push("store:count");
        if (opts.listError) throw new Error("403 AccessDenied");
        return (opts.keys ?? []).filter((k) => k.startsWith(prefix) && match.test(k)).length;
      },
      head: async () => {
        events.push("store:head");
        return state.etag ? H(`"${state.etag}"`) : null;
      },
    }),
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
      events.push(`smoke:pq=${o.pq}`);
      if (opts.smokeError) throw opts.smokeError;
    },
    signals,
    exit: (code) => {
      exitCodes.push(code);
      events.push(`exit:${code}`);
      throw new Error(`exit ${code}`);
    },
  };
  return { d, events, state, tfEnvs, deployFile, minterFile, home, infra, repo, exitCodes, signals };
}

const KEY_EVENT = /^(doppler:KEYWARD_CF_ACCOUNT_ID|fetch:.*|run:curl|store:.*|run:terraform (init|plan|apply)|tty|smoke:.*|exit:.*)$/;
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
      "fetch:trace",
      "run:curl",
      "store:head",
      "store:count",
      "run:terraform init",
      "run:terraform plan",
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

  test("terraform gets exactly the minimal environment: no account or zone variable", async () => {
    const w = deployWorld();
    await deployCore({ "minter-token-file": w.minterFile }, w.d);
    expect(w.tfEnvs.length).toBeGreaterThan(0);
    for (const env of w.tfEnvs)
      expect(Object.keys(env).sort()).toEqual([
        "AWS_ACCESS_KEY_ID",
        "AWS_SECRET_ACCESS_KEY",
        "HOME",
        "PATH",
        "TF_CLI_CONFIG_FILE",
        "TF_INPUT",
        "TF_IN_AUTOMATION",
        "TF_VAR_doppler_token_tf",
        "TF_VAR_keyward_cf_deploy_token",
        "TF_VAR_keyward_cf_minter_token",
      ]);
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
    const w = deployWorld({ run: { "git rev-parse": (a) => ({ status: 0, stdout: a[3] === "HEAD" ? "abc123" : "def456" }) } });
    await expect(deployCore({ "minter-token-file": w.minterFile }, w.d)).rejects.toThrow(/is not origin\/main/);
    expect(existsSync(w.deployFile)).toBe(true);
    expect(existsSync(w.minterFile)).toBe(true);
    expect(w.events).not.toContain("fetch:verify");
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
    const w = deployWorld({ run: { "git status": (a) => (seen.push(a.slice(2)), { status: 0, stdout: "" }) } });
    await deployCore({}, w.d);
    expect(seen).toEqual([
      ["status", "--porcelain", "--untracked-files=no"],
      ["status", "--porcelain", "--ignored", "--", "apps/keyward"],
    ]);
  });
});

describe("keyward-admin preflight (CTO D7)", () => {
  const pre = (w) => {
    delete w.d.env.KEYWARD_DEPLOY_TOKEN_FILE;
    return preflightCore(w.d);
  };

  test("pass: exit 0, one JSON line; no terminal, token or verify call; token files untouched", async () => {
    const w = deployWorld({ pin: PIN, etag: PIN });
    const { code, report } = await pre(w);
    expect(code).toBe(0);
    expect(report).toEqual({
      preflight: "pass",
      git: { status: "pass" },
      account: { status: "pass", id: CF_ACCOUNT_ID },
      pq: { status: "pass", kex: "X25519MLKEM768" },
      state: { status: "pass", pinned: true, etag: PIN, lastModified: LM },
    });
    expect(JSON.stringify(report)).not.toContain("\n");
    expect(w.events).not.toContain("tty");
    expect(w.events).not.toContain("fetch:verify");
    expect(anyTerraform(w.events)).toBe(false);
    expect(existsSync(w.deployFile)).toBe(true);
    expect(existsSync(join(w.infra, ".terraform"))).toBe(false);
  });

  test("pass with no pin and no state", async () => {
    const { code, report } = await pre(deployWorld());
    expect(code).toBe(0);
    expect(report.state).toEqual({ status: "pass", pinned: false, etag: null, lastModified: null });
  });

  test.each([
    ["an interception variable", { env: { SSL_CERT_FILE: "/tmp/ca.pem" } }, "pq", /SSL_CERT_FILE/],
    ["a .env at the root", { dotenv: true }, "git", /\.env at the repository root/],
    ["the Doppler account tripwire", { account: OTHER_ACCOUNT }, "account", /not the committed dedicated account/],
    ["a classical key exchange", { trace: traceWith("kex", "X25519") }, "pq", /not post-quantum/],
    ["a refused handshake", { run: { curl: () => ({ status: 35, stdout: "000" }) } }, "pq", /curl_exit=35/],
    ["a pin mismatch", { pin: PIN, etag: OTHER }, "state", /someone else wrote the state/],
  ])("refused (exit 1): %s", async (_, opts, key, re) => {
    const w = deployWorld(opts);
    if (opts.dotenv) writeFileSync(join(w.repo, ".env"), "X=1\n");
    const { code, report } = await pre(w);
    expect(code).toBe(1);
    expect(report.preflight).toBe("refused");
    expect(report[key].status).toBe("refused");
    expect(report[key].reason).toMatch(re);
    if (key === "state") expect([report.state.etag, report.state.lastModified]).toEqual([OTHER, LM]);
    if (key === "pq" && opts.env) expect(w.events).toEqual([]);
  });

  test.each([
    ["a trace answering 503", { traceStatus: 503 }, "pq"],
    ["a curl timeout", { run: { curl: () => ({ status: 28, stdout: "000" }) } }, "pq"],
    ["a failed state listing", { listError: true }, "state"],
    ["a failed git fetch", { run: { "git fetch": () => ({ status: 128, stdout: "" }) } }, "git"],
  ])("could not measure (exit 2): %s", async (_, opts, key) => {
    const { code, report } = await pre(deployWorld(opts));
    expect(code).toBe(2);
    expect(report.preflight).toBe("unmeasured");
    expect(report[key].status).toBe("unmeasured");
  });

  test("preflight takes no flags; --help lists it as agent-safe", () => {
    expect(parseArgs(["preflight"])).toEqual({ cmd: "preflight", flags: {} });
    expect(() => parseArgs(["preflight", "--accept-state-etag", PIN])).toThrow(/unknown flag/);
    expect(HELP).toMatch(/and preflight \(it reads no key and no token\)/);
  });
});

describe("keyward-admin smokeCore", () => {
  const smokeWorld = (env = {}) => {
    const events = [];
    const d = {
      env: { PATH: "/bin", ...env },
      need: (c) => events.push(`need:${c}`),
      run: (cmd) => (events.push(`run:${cmd}`), { status: 0, stdout: "200" }),
      fetch: async (url, init) => {
        const u = String(url);
        events.push(`fetch:${new URL(u).pathname}`);
        if (u.endsWith("/cdn-cgi/trace")) return new Response(TRACE_OK);
        if (u.endsWith("/health")) return Response.json({ status: "ok" });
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
