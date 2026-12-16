// keyward-window-line (B-2, PR-D1, C1, D4): prints the window line, never runs it.
// Every key and identity here is minted per run in a temp dir; nothing reads $KEYWARD_HOME,
// ~/.config/keyward or a real password-manager entry.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { AdminError, AdminRefusal, UsageError, adminRequest, run as realRun } from "../../bin/keyward-admin.ts";
import {
  WINDOW_MINUTES,
  checkCommitRecipient,
  decideFlags,
  exitCodeFor,
  main,
  parseWindowLineArgs,
  realDeps,
  windowLine,
  windowLineCore,
} from "../../bin/keyward-window-line.ts";
import { ADMIN_KEYS, ORIGIN } from "../src/config.js";
import { sha256Hex } from "../src/crypto.js";
import { call, captureFetch, enroll, genKey, installAdminKeys, makeEnv, openWindow } from "./helpers.js";

const IP = "203.0.113.7";
const SHA = "a".repeat(40);
const ALPHA = "02345679acdefghjklmnpqrstuvwxyz"; // bech32 minus 1, b, i, o
const fakeRecipient = (seed = 0) => "age1pq1" + Array.from({ length: 1952 }, (_, i) => ALPHA[(i + seed) % ALPHA.length]).join("");
const pinText = (rsha) => `${"1".repeat(64)}  keyward-host-linux-amd64\n${"2".repeat(64)}  keyward-host-linux-arm64\nrecipient_sha256 ${rsha}\n`;

let dir, cap, savedKeys;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "kw-wl-"));
  savedKeys = { ...ADMIN_KEYS };
  cap = captureFetch();
});
afterEach(() => {
  cap.restore();
  Object.assign(ADMIN_KEYS, savedKeys);
  rmSync(dir, { recursive: true, force: true });
});

// The Worker round-trip: every op is signed with a per-run admin key and served by the in-memory
// Worker; `ops` records what was requested. The helper is handed only `status` (Deps has no other
// remote call); `request` is the test's own reach into keyward for fixtures and before/after reads.
function viaWorker(env, admin) {
  const ops = [];
  const request = async (op, fields) => {
    ops.push(op);
    const r = await call(env, await adminRequest(op, fields, admin.full.privateKey, { base: ORIGIN }));
    if (r.status !== 200) throw new AdminError(`${op} ${r.status} ${r.text}`);
    return r.json;
  };
  return { ops, request, status: () => request("status", {}) };
}

function stubRunner({ ancestor = 0, show = { status: 0, stdout: "" }, pipe = { status: 0, stdout: "" } } = {}) {
  const calls = [];
  const opts = [];
  const runner = (cmd, args, o) => {
    calls.push([cmd, ...args]);
    opts.push(o);
    const sub = cmd === "git" ? args[args.indexOf("core.fsmonitor=false") + 1] : undefined;
    if (cmd === "git" && sub === "merge-base") return { status: ancestor, stdout: "" };
    if (cmd === "git" && sub === "show") return show;
    if (cmd === "bash") return pipe;
    return { status: 127, stdout: "" };
  };
  return { calls, opts, runner };
}

function deps(over = {}) {
  const outBuf = [];
  const errBuf = [];
  return {
    outBuf,
    errBuf,
    d: {
      status: async () => {
        throw new Error("no request expected");
      },
      run: stubRunner().runner,
      passCmd: "pass",
      ageKeygenCmd: "age-keygen",
      out: (s) => outBuf.push(s),
      err: (s) => errBuf.push(s),
      ...over,
    },
  };
}

describe("arguments", () => {
  test("a valid prd line needs --label, --pin-ipv4 and --commit", () => {
    expect(parseWindowLineArgs(["--label", "prd", "--pin-ipv4", IP, "--commit", SHA])).toEqual({ label: "prd", pin: IP, commit: SHA });
    expect(parseWindowLineArgs(["--label", "rehearsal", "--no-pin"])).toEqual({ label: "rehearsal", pin: null, commit: null });
  });
  test.each([
    [["--label", "staging", "--pin-ipv4", IP]],
    [["--label", "PRD", "--pin-ipv4", IP, "--commit", SHA]],
    [["--label", "prd", "--pin-ipv4", "203.0.113.256", "--commit", SHA]],
    [["--label", "prd", "--pin-ipv4", "203.0.113", "--commit", SHA]],
    [["--label", "prd", "--pin-ipv4", IP, "--commit", "abc123"]],
    [["--label", "prd", "--pin-ipv4", IP, "--commit", "A".repeat(40)]],
    [["--label", "prd", "--pin-ipv4", IP]], // prd without --commit (D4)
    [["--label", "prd", "--no-pin", "--commit", SHA]], // prd must pin
    [["--label", "rehearsal", "--no-pin", "--pin-ipv4", IP]],
    [["--label", "rehearsal"]],
    [["--label", "rehearsal", "--no-pin", "--minutes", "15"]], // minutes is not the caller's choice
    [["--label", "rehearsal", "--no-pin", "--label", "prd"]],
  ])("refused: %p", (argv) => {
    expect(() => parseWindowLineArgs(argv)).toThrow(UsageError);
  });
});

describe("decideFlags reads keyward's status record", () => {
  test("no entry for the label: no KEK, no recovery", () => {
    expect(decideFlags({ labels: [] }, "prd")).toEqual({ expectKek: false, discard: false });
  });
  test("has_kek true: --expect-kek; an acked recovery adds nothing", () => {
    expect(decideFlags({ labels: [{ label: "prd", has_kek: true, recovery: { acked: true } }] }, "prd")).toEqual({ expectKek: true, discard: false });
  });
  test("an unacked recovery: --discard-unacked-recovery", () => {
    expect(decideFlags({ labels: [{ label: "prd", has_kek: true, recovery: { acked: false } }] }, "prd")).toEqual({ expectKek: true, discard: true });
  });
  test("another label's entry is ignored", () => {
    expect(decideFlags({ labels: [{ label: "rehearsal", has_kek: true, recovery: { acked: false } }] }, "prd")).toEqual({ expectKek: false, discard: false });
  });
  test.each([
    [{ labels: [{ label: "prd", error: "unreachable" }] }],
    [{ labels: [{ label: "prd", error: "status_500" }] }],
    [{ labels: [{ label: "prd" }] }], // no has_kek
    [{ labels: [{ label: "prd", has_kek: true, recovery: { acked: "no" } }] }],
    [{ labels: [{ label: "prd", has_kek: false }, { label: "prd", has_kek: true }] }],
    [{}],
    [null],
  ])("refused: %p", (st) => {
    expect(() => decideFlags(st, "prd")).toThrow(AdminError);
  });
});

describe("windowLine", () => {
  test("always --minutes 30, flags in order, pin last", () => {
    expect(WINDOW_MINUTES).toBe(30);
    expect(windowLine({ label: "prd", pin: IP }, { expectKek: true, discard: true })).toBe(
      `bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --expect-kek --discard-unacked-recovery --pin-ipv4 ${IP}`,
    );
    expect(windowLine({ label: "rehearsal", pin: null }, { expectKek: false, discard: false })).toBe(
      "bun apps/keyward/bin/keyward-admin.ts window --label rehearsal --minutes 30 --no-pin",
    );
  });
});

describe("through the in-memory Worker: only status is ever requested", () => {
  test("a label never enrolled: no --expect-kek", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const w = viaWorker(env, admin);
    const { d, outBuf } = deps({ status: w.status });
    const line = await windowLineCore({ label: "rehearsal", pin: null, commit: null }, d);
    expect(line).toBe("bun apps/keyward/bin/keyward-admin.ts window --label rehearsal --minutes 30 --no-pin");
    expect(outBuf).toEqual([`${line}\n`]);
    expect(w.ops).toEqual(["status"]);
  });

  test("an enrolled label with an unacked R: --expect-kek --discard-unacked-recovery, and no window was opened by the helper", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await openWindow(env, admin, { label: "prd", pinned_ipv4: IP })).status).toBe(200);
    expect((await enroll(env, await genKey(), { label: "prd", ip: IP })).status).toBe(200);
    const w = viaWorker(env, admin);
    const before = (await w.request("status", {})).labels.find((l) => l.label === "prd");
    w.ops.length = 0;
    const { d, outBuf, errBuf } = deps({ status: w.status });
    const line = await windowLineCore({ label: "prd", pin: IP, commit: null }, d);
    expect(line).toBe(`bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --expect-kek --discard-unacked-recovery --pin-ipv4 ${IP}`);
    expect(outBuf).toEqual([`${line}\n`]);
    expect(errBuf.join("")).toMatch(/unacknowledged recovery/);
    expect(w.ops).toEqual(["status"]);
    // keyward's window record is untouched: the helper sent no window request.
    const after = (await w.request("status", {})).labels.find((l) => l.label === "prd");
    expect(after.window).toEqual(before.window);
  });

  test("an error entry: refused, nothing on stdout", async () => {
    const { d, outBuf } = deps({ status: async () => ({ global_lock: null, labels: [{ label: "prd", error: "unreachable" }] }) });
    await expect(windowLineCore({ label: "prd", pin: IP, commit: null }, d)).rejects.toThrow(/error entry/);
    expect(outBuf).toEqual([]);
  });

  test("after reset-label with acked recovery: omits --expect-kek and --discard-unacked-recovery", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await openWindow(env, admin, { label: "prd", pinned_ipv4: IP })).status).toBe(200);
    expect((await enroll(env, await genKey(), { label: "prd", ip: IP })).status).toBe(200);
    const w = viaWorker(env, admin);
    await w.request("ack-recovery", { label: "prd", r_sha256: "a".repeat(64) });
    await w.request("reset-label", { label: "prd", expect_kek_version: 1 });
    w.ops.length = 0;
    const { d, outBuf, errBuf } = deps({ status: w.status });
    const line = await windowLineCore({ label: "prd", pin: IP, commit: null }, d);
    expect(line).toBe(`bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --pin-ipv4 ${IP}`);
    expect(outBuf).toEqual([`${line}\n`]);
    expect(errBuf.join("")).not.toMatch(/unacknowledged recovery/);
    expect(w.ops).toEqual(["status"]);
  });

  test("after reset-label with unacked recovery: omits --expect-kek and includes --discard-unacked-recovery", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    expect((await openWindow(env, admin, { label: "prd", pinned_ipv4: IP })).status).toBe(200);
    expect((await enroll(env, await genKey(), { label: "prd", ip: IP })).status).toBe(200);
    const w = viaWorker(env, admin);
    await w.request("reset-label", { label: "prd", expect_kek_version: 1 });
    w.ops.length = 0;
    const { d, outBuf, errBuf } = deps({ status: w.status });
    const line = await windowLineCore({ label: "prd", pin: IP, commit: null }, d);
    expect(line).toBe(`bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --discard-unacked-recovery --pin-ipv4 ${IP}`);
    expect(outBuf).toEqual([`${line}\n`]);
    expect(errBuf.join("")).toMatch(/unacknowledged recovery/);
    expect(w.ops).toEqual(["status"]);
  });

});

describe("D4: --commit checks the pinned recipient against the operator's identity", () => {
  test("match: the line is printed after the status request", async () => {
    const r = fakeRecipient(1);
    const st = stubRunner({ show: { status: 0, stdout: pinText(await sha256Hex(r)) }, pipe: { status: 0, stdout: `${r}\n` } });
    const ops = [];
    const { d, outBuf } = deps({ run: st.runner, status: async () => (ops.push("status"), { global_lock: null, labels: [] }) });
    const line = await windowLineCore({ label: "prd", pin: IP, commit: SHA }, d);
    expect(line).toBe(`bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --pin-ipv4 ${IP}`);
    expect(outBuf).toEqual([`${line}\n`]);
    expect(ops).toEqual(["status"]);
    // git runs with no fsmonitor hook and no inherited GIT_* variable (keyward-admin's gitEnv).
    expect(st.calls[0]).toEqual(["git", "-c", "core.fsmonitor=false", "merge-base", "--is-ancestor", SHA, "origin/main"]);
    expect(st.calls[1]).toEqual(["git", "-c", "core.fsmonitor=false", "show", `${SHA}:apps/keyward/host/keyward-host.sha256`]);
    // The identity never appears on an argument list: only the entry name and the two command names.
    expect(st.calls[2].slice(0, 2)).toEqual(["bash", "-c"]);
    expect(st.calls[2].slice(3)).toEqual(["bash", "pass", "age-keygen", "keyward/age-identity"]);
  });

  test("mismatch: refused before status, both hashes printed, no window line", async () => {
    const pinned = await sha256Hex(fakeRecipient(1));
    const mine = await sha256Hex(fakeRecipient(2));
    const st = stubRunner({ show: { status: 0, stdout: pinText(pinned) }, pipe: { status: 0, stdout: fakeRecipient(2) } });
    const ops = [];
    const { d, outBuf, errBuf } = deps({ run: st.runner, status: async () => (ops.push("status"), { labels: [] }) });
    await expect(windowLineCore({ label: "prd", pin: IP, commit: SHA }, d)).rejects.toThrow(/not your identity/);
    expect(errBuf.join("")).toContain(pinned);
    expect(errBuf.join("")).toContain(mine);
    expect(outBuf).toEqual([]);
    expect(ops).toEqual([]);
  });

  test.each([
    ["not on origin/main", { ancestor: 1 }, /not on origin\/main/],
    ["pin file unreadable", { show: { status: 128, stdout: "" } }, /could not read/],
    ["no recipient line", { show: { status: 0, stdout: "x  keyward-host-linux-amd64\n" } }, /0 recipient_sha256 lines/],
    ["two recipient lines", { show: { status: 0, stdout: pinText("3".repeat(64)) + `recipient_sha256 ${"4".repeat(64)}\n` } }, /2 recipient_sha256 lines/],
    ["all-zero placeholder", { show: { status: 0, stdout: pinText("0".repeat(64)) } }, /placeholder/],
    ["pass or age-keygen failed", { show: { status: 0, stdout: pinText("3".repeat(64)) }, pipe: { status: 1, stdout: "" } }, /could not derive/],
    ["not a pq recipient", { show: { status: 0, stdout: pinText("3".repeat(64)) }, pipe: { status: 0, stdout: "age1qqqq\n" } }, /could not derive/],
  ])("refused: %s", async (_name, stub, re) => {
    const st = stubRunner(stub);
    const ops = [];
    const { d, outBuf } = deps({ run: st.runner, status: async () => (ops.push("status"), { labels: [] }) });
    await expect(windowLineCore({ label: "prd", pin: IP, commit: SHA }, d)).rejects.toThrow(re);
    expect(outBuf).toEqual([]);
    expect(ops).toEqual([]);
  });

  // The real pipe: a stand-in `pass` that prints a per-run temporary -pq identity, and the
  // installed age-keygen reading it on stdin (age-keygen 1.4.0 does; verified for PR-D4).
  const haveAgeKeygen = spawnSync("sh", ["-c", "command -v age-keygen"]).status === 0;
  test.skipIf(!haveAgeKeygen)("the real pass | age-keygen -y pipe derives the recipient from a temporary identity", async () => {
    const id = join(dir, "id");
    expect(spawnSync("age-keygen", ["-pq", "-o", id], { stdio: "ignore" }).status).toBe(0);
    const y = spawnSync("age-keygen", ["-y", id]);
    const recipient = y.stdout.toString().replace(/\n/g, "");
    const fakePass = join(dir, "pass");
    writeFileSync(fakePass, `#!/bin/sh\n[ "$1" = show ] && [ "$2" = keyward/age-identity ] || exit 9\nexec cat ${JSON.stringify(id)}\n`);
    chmodSync(fakePass, 0o700);
    const git = stubRunner({ show: { status: 0, stdout: pinText(await sha256Hex(recipient)) } });
    const runner = (cmd, args, opts) => (cmd === "bash" ? realRun(cmd, args, opts) : git.runner(cmd, args, opts));
    await checkCommitRecipient(SHA, { run: runner, passCmd: fakePass, ageKeygenCmd: "age-keygen", err: () => {} });
    const wrong = stubRunner({ show: { status: 0, stdout: pinText(await sha256Hex(fakeRecipient(3))) } });
    const runner2 = (cmd, args, opts) => (cmd === "bash" ? realRun(cmd, args, opts) : wrong.runner(cmd, args, opts));
    await expect(checkCommitRecipient(SHA, { run: runner2, passCmd: fakePass, ageKeygenCmd: "age-keygen", err: () => {} })).rejects.toThrow(/not your identity/);
  });
});

// process.env scoped to one call: each var set (or deleted, for undefined) while fn runs, then restored.
async function withProcessEnv(vars, fn) {
  const before = Object.fromEntries(Object.keys(vars).map((k) => [k, process.env[k]]));
  const put = (k, v) => (v === undefined ? delete process.env[k] : (process.env[k] = v));
  for (const [k, v] of Object.entries(vars)) put(k, v);
  try {
    return await fn();
  } finally {
    for (const [k, v] of Object.entries(before)) put(k, v);
  }
}
const caught = (p) => p.then(
  () => null,
  (e) => e,
);

describe("git runs with keyward-admin's sanitized environment (K5.6)", () => {
  test("no inherited GIT_* variable reaches git; the identity pipe is not a git call", async () => {
    const r = fakeRecipient(1);
    const st = stubRunner({ show: { status: 0, stdout: pinText(await sha256Hex(r)) }, pipe: { status: 0, stdout: `${r}\n` } });
    await withProcessEnv({ GIT_INDEX_FILE: join(dir, "elsewhere.index"), GIT_DIR: join(dir, "elsewhere.git") }, () =>
      checkCommitRecipient(SHA, { run: st.runner, passCmd: "pass", ageKeygenCmd: "age-keygen", err: () => {} }),
    );
    const gitOpts = st.opts.filter((_, i) => st.calls[i][0] === "git");
    expect(gitOpts).toHaveLength(2);
    for (const o of gitOpts) {
      expect(o.capture).toBe(true);
      expect(Object.keys(o.env).filter((k) => k.startsWith("GIT_"))).toEqual([]);
      expect(o.env.PATH).toBe(process.env.PATH); // the rest of the environment is kept
    }
  });
});

describe("main", () => {
  // K5.1: the real wiring. realDeps() signs status with admin-full.key from a per-run KEYWARD_HOME (the key
  // is installAdminKeys' per-run pair), and fetch is routed to the in-memory Worker. The only path is status.
  test("realDeps: one signed status from a per-run KEYWARD_HOME, served by the in-memory Worker; no other request path", async () => {
    const env = makeEnv();
    const admin = await installAdminKeys();
    const home = join(dir, "home");
    mkdirSync(home, { mode: 0o700 });
    const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", admin.full.privateKey));
    writeFileSync(join(home, "admin-full.key"), `${Buffer.from(pkcs8).toString("base64")}\n`, { mode: 0o600 });
    const paths = [];
    const prev = globalThis.fetch; // captureFetch's stub: the Worker's own telemetry lands there, never the network
    globalThis.fetch = async (input, init) => {
      const req = input instanceof Request ? input : new Request(input, init);
      if (!req.url.startsWith(`${ORIGIN}/`)) return prev(input, init);
      paths.push(`${req.method} ${new URL(req.url).pathname}`);
      const r = await call(env, req);
      return new Response(r.text, { status: r.status, headers: { "content-type": "application/json" } });
    };
    const out = [];
    let rc;
    try {
      rc = await withProcessEnv({ KEYWARD_HOME: home, KEYWARD_URL: undefined }, () =>
        main(["--label", "rehearsal", "--no-pin"], { ...realDeps(), out: (s) => out.push(s), err: () => {} }),
      );
    } finally {
      globalThis.fetch = prev;
    }
    expect(rc).toBe(0);
    expect(paths).toEqual(["POST /v1/admin/status"]);
    expect(out).toEqual(["bun apps/keyward/bin/keyward-admin.ts window --label rehearsal --minutes 30 --no-pin\n"]);
    // Deps carries no generic request: status is the one remote call it can make.
    expect(Object.keys(realDeps()).sort()).toEqual(["ageKeygenCmd", "err", "out", "passCmd", "run", "status"]);
  });

  test("main: a usage error sends nothing", async () => {
    const ops = [];
    const { d, outBuf } = deps({ status: async () => (ops.push("status"), { labels: [] }) });
    await expect(main(["--label", "prd", "--pin-ipv4", IP], d)).rejects.toThrow(UsageError);
    expect(ops).toEqual([]);
    expect(outBuf).toEqual([]);
  });

  // K5.2: a KEYWARD_URL other than the committed ORIGIN is refused before any key, git call or request.
  test("a non-allowlisted KEYWARD_URL throws and sends no request (realDeps and stubbed deps)", async () => {
    const bad = { KEYWARD_URL: "https://keyward.example.invalid", KEYWARD_HOME: join(dir, "no-home") };
    const e1 = await withProcessEnv(bad, () => caught(main(["--label", "rehearsal", "--no-pin"], { ...realDeps(), out: () => {}, err: () => {} })));
    expect(e1).toBeInstanceOf(AdminError);
    expect(e1.message).toMatch(/differs from the committed ORIGIN/);
    expect(exitCodeFor(e1)).toBe(1);
    expect(cap.sent).toEqual([]); // nothing reached fetch at all
    const ops = [];
    const st = stubRunner();
    const { d, outBuf } = deps({ run: st.runner, status: async () => (ops.push("status"), { labels: [] }) });
    const e2 = await withProcessEnv(bad, () => caught(main(["--label", "prd", "--pin-ipv4", IP, "--commit", SHA], d)));
    expect(e2.message).toMatch(/differs from the committed ORIGIN/);
    expect(ops).toEqual([]);
    expect(st.calls).toEqual([]); // not even the --commit git checks
    expect(outBuf).toEqual([]);
  });

  // K5.2: the exit-code table, on errors main itself throws.
  test.each([
    ["AdminRefusal (keyward refused status)", () => deps({ status: async () => Promise.reject(new AdminRefusal(403, "locked")) }).d, ["--label", "rehearsal", "--no-pin"], 3],
    ["UsageError (bad command line)", () => deps().d, ["--label", "prd", "--pin-ipv4", IP], 64],
    ["AdminError (an error entry in status)", () => deps({ status: async () => ({ labels: [{ label: "rehearsal", error: "unreachable" }] }) }).d, ["--label", "rehearsal", "--no-pin"], 1],
    ["any other error", () => deps({ status: async () => Promise.reject(new TypeError("boom")) }).d, ["--label", "rehearsal", "--no-pin"], 1],
  ])("exit code: %s -> %d", async (_name, mk, argv, rc) => {
    const e = await withProcessEnv({ KEYWARD_URL: undefined }, () => caught(main(argv, mk())));
    expect(e).not.toBeNull();
    expect(exitCodeFor(e)).toBe(rc);
  });

  test("the CLI process exits 64 on a usage error, before any key read or request", () => {
    const cli = join(import.meta.dir, "../../bin/keyward-window-line.ts");
    const r = spawnSync(process.execPath, [cli, "--label", "prd", "--pin-ipv4", IP], {
      cwd: dir,
      env: { PATH: process.env.PATH, HOME: dir, KEYWARD_HOME: join(dir, "no-home") },
      encoding: "utf8",
    });
    expect(r.status).toBe(64);
    expect(r.stderr).toContain("--commit <sha> is required for prd");
    expect(r.stdout).toBe("");
  });
});
