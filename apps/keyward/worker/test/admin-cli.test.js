// keyward-admin builds the exact envelopes the DO verifies: round-trip them
// through the in-memory Worker rather than re-deriving the canonical bytes.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  AGE_RECIPIENT_RE,
  AdminError,
  AdminRefusal,
  FIRST_MIGRATIONS,
  HELP,
  WATCH_TRIGGER_EVENT,
  UsageError,
  ackRecoveryCore,
  adminKeysCommitted,
  adminRequest,
  applyWithRepin,
  assertHttps,
  baseUrl,
  exitCodeFor,
  gitEnv,
  loadPrivateKey,
  newKeyPair,
  PQ_CURL_ARGS,
  STATE_KEY,
  parseArgs,
  pastedRMatches,
  pinnedOrigin,
  planRefusal,
  pqPostApply,
  pqPreflight,
  readPin,
  readResponse,
  readSecretFile,
  recoveryRToBase64,
  resolveDeployAccount,
  stateGuard,
  sweepKeygenTemps,
  tfvarsFiles,
  ttyLine,
  windowBody,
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
    for (const s of ["0   done", "1   error", "3   keyward refused", "64  bad command line", "Agent-safe: only lock --lock-key", '"arm"', "--discard-unacked-recovery", "base64"]) {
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

// --- dedicated account, PQ key exchange and state guards (#13799) ------------------
// Synthetic ids and ETags only (no real account or object is named here).
const OTHER_ACCOUNT = "0123456789abcdef0123456789abcdef";
const HOST = new URL(ORIGIN).host;
const TRACE_OK = ["fl=123abc", `h=${HOST}`, "ip=203.0.113.9", "ts=1765300000.000", "visit_scheme=https", "http=http/2", "tls=TLSv1.3", "kex=X25519MLKEM768", "sni=plaintext", "warp=off", ""].join("\n");
const traceWith = (key, value) => TRACE_OK.split("\n").map((l) => (l.startsWith(`${key}=`) ? `${key}=${value}` : l)).join("\n");
const EXPECTED_CURL = ["--disable", "--noproxy", "*", "--proto", "=https", "--curves", "X25519MLKEM768", "--max-time", "10", "-sS", "-o", "/dev/null", "-w", "%{http_code}", `${ORIGIN}/health`];
const PROXY_NAMES = ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_CA_BUNDLE"];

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
  const fn = (cmd, args, opts) => {
    calls.push([cmd, ...args]);
    const r = results[Math.min(calls.length - 1, results.length - 1)];
    return { status: r[0], stdout: r[1] ?? "" };
  };
  return { fn, calls };
}

describe("keyward-admin ORIGIN (Guard 4)", () => {
  let savedUrl;
  beforeEach(() => {
    savedUrl = process.env.KEYWARD_URL;
    delete process.env.KEYWARD_URL;
  });
  afterEach(() => {
    if (savedUrl === undefined) delete process.env.KEYWARD_URL;
    else process.env.KEYWARD_URL = savedUrl;
  });

  test("the CLI's default base URL is the committed ORIGIN", () => {
    expect(ORIGIN).toBe("https://keyward.soleur-keyward.workers.dev");
    expect(baseUrl()).toBe(ORIGIN);
  });

  test("deploy and smoke refuse a KEYWARD_URL that differs from ORIGIN", () => {
    expect(pinnedOrigin({})).toBe(ORIGIN);
    expect(pinnedOrigin({ KEYWARD_URL: `${ORIGIN}/` })).toBe(ORIGIN);
    for (const u of ["https://keyward.soleur.ai", "https://keyward.other.workers.dev", `${ORIGIN}.evil.example`]) {
      expect(() => pinnedOrigin({ KEYWARD_URL: u })).toThrow(/differs from the committed ORIGIN/);
      expect(() => pinnedOrigin({ KEYWARD_URL: u })).toThrow(AdminError);
    }
    expect(() => pinnedOrigin({ KEYWARD_URL: "http://keyward.soleur-keyward.workers.dev" })).toThrow(/non-https/);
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

describe("keyward-admin pqPreflight (Guard 4)", () => {
  test("the handshake probe is exactly this curl argv", () => {
    expect(PQ_CURL_ARGS(ORIGIN)).toEqual(EXPECTED_CURL);
  });

  test("passes on a PQ trace and a completed handshake (any HTTP code); extra trace lines are fine", async () => {
    const f = fakeFetch(TRACE_OK);
    const r = fakeRun([[0, "404"]]);
    await pqPreflight(f.fn, r.fn, ORIGIN, {});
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
    await expect(pqPreflight(f.fn, r.fn, ORIGIN, {})).rejects.toThrow(re);
    await expect(pqPreflight(f.fn, r.fn, ORIGIN, {})).rejects.toBeInstanceOf(AdminError);
    expect(r.calls).toEqual([]);
  });

  test("refuses an unreachable or non-200 trace", async () => {
    const r = fakeRun([[0, "200"]]);
    await expect(pqPreflight(fakeFetch(new TypeError("fetch failed")).fn, r.fn, ORIGIN, {})).rejects.toThrow(/cdn-cgi\/trace unreachable/);
    await expect(pqPreflight(fakeFetch(TRACE_OK, 403).fn, r.fn, ORIGIN, {})).rejects.toThrow(/cdn-cgi\/trace -> 403/);
    expect(r.calls).toEqual([]);
  });

  test("refuses a curl that cannot complete the X25519MLKEM768-only handshake (exit 35)", async () => {
    for (const code of [35, 7, 28, 1]) {
      const r = fakeRun([[code, "000"]]);
      await expect(pqPreflight(fakeFetch(TRACE_OK).fn, r.fn, ORIGIN, {})).rejects.toThrow(new RegExp(`curl exit ${code}`));
      expect(r.calls).toEqual([["curl", ...EXPECTED_CURL]]);
    }
  });

  test("refuses first when a proxy or extra CA is configured, without printing its value", async () => {
    for (const name of [...PROXY_NAMES, ...PROXY_NAMES.map((n) => n.toLowerCase())]) {
      const f = fakeFetch(TRACE_OK);
      const r = fakeRun([[0, "200"]]);
      let err;
      await pqPreflight(f.fn, r.fn, ORIGIN, { [name]: "http://user:s3cret@proxy.invalid:3128" }).catch((e) => (err = e));
      expect(err).toBeInstanceOf(AdminError);
      expect(err.message).toContain(name);
      expect(err.message).not.toContain("s3cret");
      expect(f.urls).toEqual([]);
      expect(r.calls).toEqual([]);
    }
  });
});

describe("keyward-admin pqPostApply (Guard 4)", () => {
  const sleeper = () => {
    const slept = [];
    return { fn: async (ms) => void slept.push(ms), slept };
  };

  test("retries until a 200, 5 s apart", async () => {
    const r = fakeRun([[0, "404"], [35, "000"], [0, "200"]]);
    const s = sleeper();
    await pqPostApply(r.fn, ORIGIN, s.fn);
    expect(r.calls).toEqual([0, 1, 2].map(() => ["curl", ...EXPECTED_CURL]));
    expect(s.slept).toEqual([5000, 5000]);
  });

  test("a 200 on the first try does not sleep", async () => {
    const r = fakeRun([[0, "200"]]);
    const s = sleeper();
    await pqPostApply(r.fn, ORIGIN, s.fn);
    expect(r.calls.length).toBe(1);
    expect(s.slept).toEqual([]);
  });

  test.each([
    ["a 404 six times", [0, "404"]],
    ["a failed handshake six times", [35, "000"]],
    ["a 200 body with a failed exit", [35, "200"]],
  ])("%s: applied, smoke failed", async (_, result) => {
    const r = fakeRun([result]);
    const s = sleeper();
    await expect(pqPostApply(r.fn, ORIGIN, s.fn)).rejects.toThrow("applied, smoke failed: re-run keyward-admin smoke");
    expect(r.calls).toEqual([0, 1, 2, 3, 4, 5].map(() => ["curl", ...EXPECTED_CURL]));
    expect(s.slept).toEqual([5000, 5000, 5000, 5000, 5000]);
  });
});

// A fake state store: list(prefix) answers an object count (or throws), etag(key)
// answers the live ETag, null when the object is absent, or throws.
function fakeStore({ keyward = 0, env = 0, etag = null } = {}) {
  const listed = [];
  const read = [];
  const answer = (v) => {
    if (v instanceof Error) throw v;
    return v;
  };
  return {
    listed,
    read,
    store: {
      list: async (prefix) => {
        listed.push(prefix);
        return answer({ "keyward/": keyward, "env:/": env }[prefix] ?? new Error(`unexpected prefix ${prefix}`));
      },
      etag: async (key) => {
        read.push(key);
        return answer(typeof etag === "function" ? etag() : etag);
      },
    },
  };
}

const LIVE = '"aaaabbbbccccddddeeeeffff00001111"';
const PIN = "aaaabbbbccccddddeeeeffff00001111";
const OTHER = "99998888777766665555444433332222";

describe("keyward-admin stateGuard (Guard 6)", () => {
  test("no pin: both prefixes listed and empty passes", async () => {
    const s = fakeStore();
    expect(await stateGuard(s.store, null)).toEqual({ pin: null });
    expect(s.listed.sort()).toEqual(["env:/", "keyward/"]);
    expect(s.read).toEqual([]);
  });

  test.each([
    ["an object under keyward/", { keyward: 1 }, "keyward/"],
    ["an object under env:/", { env: 1 }, "env:/"],
  ])("no pin and %s refuses", async (_, world, prefix) => {
    const s = fakeStore(world);
    await expect(stateGuard(s.store, null)).rejects.toThrow(new RegExp(`state exists under ${prefix.replace("/", "\\/")} but this machine has no pin`));
    expect(s.listed).toContain(prefix);
  });

  test("a failed list is a refusal, never read as empty", async () => {
    for (const world of [{ keyward: new Error("403 AccessDenied") }, { env: new Error("timeout") }]) {
      const s = fakeStore(world);
      await expect(stateGuard(s.store, null)).rejects.toThrow(/cannot list .* refusing: a failed list is never read as empty/);
    }
  });

  test("a pin equal to the live ETag passes (quotes ignored)", async () => {
    const s = fakeStore({ etag: LIVE, keyward: 1 });
    expect(await stateGuard(s.store, PIN)).toEqual({ pin: PIN });
    expect(await stateGuard(s.store, `"${PIN}"`)).toEqual({ pin: PIN });
    expect(s.read).toEqual([STATE_KEY, STATE_KEY]);
    expect(STATE_KEY).toBe("keyward/terraform.tfstate");
  });

  test("a pin that differs from the live ETag refuses without printing either", async () => {
    const s = fakeStore({ etag: `"${OTHER}"` });
    let err;
    await stateGuard(s.store, PIN).catch((e) => (err = e));
    expect(err).toBeInstanceOf(AdminError);
    expect(err.message).toMatch(/does not match this machine's pin: someone else wrote the state/);
    expect(err.message).not.toContain(PIN);
    expect(err.message).not.toContain(OTHER);
    expect(s.read).toEqual([STATE_KEY]);
  });

  test("a pin with no state object, or an unreadable ETag, refuses", async () => {
    await expect(stateGuard(fakeStore({ etag: null }).store, PIN)).rejects.toThrow(/pinned but keyward\/terraform.tfstate is absent/);
    await expect(stateGuard(fakeStore({ etag: new Error("503") }).store, PIN)).rejects.toThrow(/cannot read the ETag/);
    await expect(stateGuard(fakeStore({ etag: "" }).store, PIN)).rejects.toThrow(/cannot read the ETag/);
  });

  test("--accept-state-etag recovers a lost pin only when it equals the live ETag", async () => {
    const ok = fakeStore({ etag: LIVE, keyward: 1 });
    expect(await stateGuard(ok.store, null, PIN)).toEqual({ pin: PIN, accepted: true });
    expect(ok.listed).toEqual([]);
    let err;
    await stateGuard(fakeStore({ etag: `"${OTHER}"` }).store, null, PIN).catch((e) => (err = e));
    expect(err.message).toMatch(/--accept-state-etag does not match the live ETag/);
    expect(err.message).not.toContain(PIN);
    expect(err.message).not.toContain(OTHER);
    await expect(stateGuard(fakeStore({ etag: null }).store, null, PIN)).rejects.toThrow(/nothing to accept/);
    await expect(stateGuard(fakeStore({ etag: LIVE }).store, PIN, PIN)).rejects.toThrow(/only for a lost pin/);
  });

  test("the pin file is 0600, read back exactly, and refused when loose or a symlink", () => {
    const p = join(dir, "state.etag");
    expect(readPin(p)).toBeNull();
    writePin(p, LIVE);
    expect(statSync(p).mode & 0o777).toBe(0o600);
    expect(readPin(p)).toBe(PIN);
    writePin(p, `"${OTHER}"`);
    expect(readPin(p)).toBe(OTHER);
    chmodSync(p, 0o644);
    expect(() => readPin(p)).toThrow(/readable by group or others/);
    const link = join(dir, "link.etag");
    symlinkSync(p, link);
    expect(() => readPin(link)).toThrow(/symlink/);
  });

  test("a failed apply still re-pins, so the next deploy sees its own write", async () => {
    const p = join(dir, "state.etag");
    const s = fakeStore({ etag: `"${OTHER}"`, keyward: 1 });
    await expect(applyWithRepin(() => 1, s.store, p)).rejects.toThrow(/^terraform apply failed$/);
    expect(readPin(p)).toBe(OTHER);
    expect(await stateGuard(s.store, readPin(p))).toEqual({ pin: OTHER });
    await expect(
      applyWithRepin(
        () => {
          throw new AdminError("terraform: spawn failed");
        },
        fakeStore({ etag: LIVE }).store,
        p,
      ),
    ).rejects.toThrow(/spawn failed/);
    expect(readPin(p)).toBe(PIN);
  });

  test("a successful apply pins the new ETag; an unreadable one after apply is its own error", async () => {
    const p = join(dir, "state.etag");
    await applyWithRepin(() => 0, fakeStore({ etag: LIVE }).store, p);
    expect(readPin(p)).toBe(PIN);
    await expect(applyWithRepin(() => 0, fakeStore({ etag: null }).store, p)).rejects.toThrow(/applied, but keyward\/terraform.tfstate is absent/);
    expect(readPin(p)).toBe(PIN);
    await expect(applyWithRepin(() => 1, fakeStore({ etag: new Error("503") }).store, p)).rejects.toThrow(/terraform apply failed, and the state ETag could not be re-pinned/);
    await expect(applyWithRepin(() => 0, fakeStore({ etag: new Error("503") }).store, p)).rejects.toThrow(/applied, but the state ETag could not be re-pinned/);
  });
});

describe("keyward-admin deploy and smoke wiring (Guards 1, 4, 6)", () => {
  const src = readFileSync(join(import.meta.dir, "../../bin/keyward-admin.ts"), "utf8");
  const body = (start, end) => {
    const i = src.indexOf(start);
    const j = src.indexOf(end, i + 1);
    expect(i).toBeGreaterThan(-1);
    expect(j).toBeGreaterThan(i);
    return src.slice(i, j);
  };
  const deploy = body("async function deploy(", "\nasync function smoke(");
  const smoke = body("async function smoke(", "\nexport const HELP");
  const at = (s, needle) => {
    const k = s.indexOf(needle);
    expect(k).toBeGreaterThan(-1);
    return k;
  };

  test("deploy probes the PQ key exchange and the state before terraform init, and re-pins around apply", () => {
    const init = at(deploy, 'run("terraform", ["init"');
    expect(at(deploy, "const origin = pinnedOrigin()")).toBeLessThan(at(deploy, "await pqPreflight(fetch, run, origin)"));
    expect(at(deploy, "await pqPreflight(fetch, run, origin)")).toBeLessThan(init);
    expect(at(deploy, "await stateGuard(")).toBeLessThan(init);
    const apply = at(deploy, "await applyWithRepin(");
    expect(deploy.split('"apply"').length).toBe(2); // one apply, inside applyWithRepin
    expect(apply).toBeLessThan(at(deploy, '"apply"'));
    expect(at(deploy, "await pqPostApply(run, origin")).toBeGreaterThan(apply);
  });

  test("deploy reads the account only through resolveDeployAccount and passes no account or zone variable", () => {
    expect(deploy).toContain("resolveDeployAccount(dopplerGet)");
    for (const gone of ["CF_ZONE_ID", "TF_VAR_cf_zone_id", "TF_VAR_cf_account_id", '"CF_ACCOUNT_ID")']) expect(deploy).not.toContain(gone);
  });

  test("smoke pins the origin and probes PQ before any request", () => {
    expect(at(smoke, "const base = pinnedOrigin()")).toBeLessThan(at(smoke, "await pqPreflight(fetch, run, base)"));
    expect(at(smoke, "await pqPreflight(fetch, run, base)")).toBeLessThan(at(smoke, "fetch(`${base}/health`"));
  });

  test("--help documents --accept-state-etag and no zone grant; deploy takes the flag", () => {
    expect(HELP).toContain("--accept-state-etag");
    expect(HELP).not.toMatch(/zone/i);
    expect(parseArgs(["deploy", "--accept-state-etag", PIN]).flags).toEqual({ "accept-state-etag": PIN });
  });
});
