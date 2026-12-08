// keyward-admin builds the exact envelopes the DO verifies: round-trip them
// through the in-memory Worker rather than re-deriving the canonical bytes.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  AGE_RECIPIENT_RE,
  AdminError,
  AdminRefusal,
  FIRST_MIGRATIONS,
  HELP,
  KEYGEN_AGE_ARGS,
  WATCH_TRIGGER_EVENT,
  UsageError,
  ackRecoveryCore,
  adminKeysCommitted,
  adminRequest,
  assertHttps,
  exitCodeFor,
  gitEnv,
  loadPrivateKey,
  newKeyPair,
  parseArgs,
  pastedRMatches,
  planRefusal,
  readResponse,
  readSecretFile,
  recoveryRToBase64,
  sweepKeygenTemps,
  tfvarsFiles,
  ttyLine,
  windowBody,
} from "../../bin/keyward-admin.ts";
import { ADMIN_KEYS } from "../src/config.js";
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

const BASE = "https://keyward.soleur.ai";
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

  test("keygen makes a post-quantum age identity and accepts only its recipient", () => {
    // age 1.3+ takes -pq; an older age rejects the flag, so keygen fails closed.
    expect(KEYGEN_AGE_ARGS).toEqual(["-pq"]);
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
