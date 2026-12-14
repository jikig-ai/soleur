// keyward-window-line (B-2, PR-D1, C1, D4): prints the window line, never runs it.
// Every key and identity here is minted per run in a temp dir; nothing reads $KEYWARD_HOME,
// ~/.config/keyward or a real password-manager entry.
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { AdminError, UsageError, adminRequest, run as realRun } from "../../bin/keyward-admin.ts";
import { WINDOW_MINUTES, checkCommitRecipient, decideFlags, main, parseWindowLineArgs, windowLine, windowLineCore } from "../../bin/keyward-window-line.ts";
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

// The Worker round-trip: every op the helper asks for is signed with a per-run admin key and
// served by the in-memory Worker; `ops` records what was requested.
function viaWorker(env, admin) {
  const ops = [];
  const request = async (op, fields) => {
    ops.push(op);
    const r = await call(env, await adminRequest(op, fields, admin.full.privateKey, { base: ORIGIN }));
    if (r.status !== 200) throw new AdminError(`${op} ${r.status} ${r.text}`);
    return r.json;
  };
  return { ops, request };
}

function stubRunner({ ancestor = 0, show = { status: 0, stdout: "" }, pipe = { status: 0, stdout: "" } } = {}) {
  const calls = [];
  const runner = (cmd, args) => {
    calls.push([cmd, ...args]);
    if (cmd === "git" && args[0] === "merge-base") return { status: ancestor, stdout: "" };
    if (cmd === "git" && args[0] === "show") return show;
    if (cmd === "bash") return pipe;
    return { status: 127, stdout: "" };
  };
  return { calls, runner };
}

function deps(over = {}) {
  const outBuf = [];
  const errBuf = [];
  return {
    outBuf,
    errBuf,
    d: {
      request: async () => {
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
    const { d, outBuf } = deps({ request: w.request });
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
    const { d, outBuf, errBuf } = deps({ request: w.request });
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
    const { d, outBuf } = deps({ request: async () => ({ global_lock: null, labels: [{ label: "prd", error: "unreachable" }] }) });
    await expect(windowLineCore({ label: "prd", pin: IP, commit: null }, d)).rejects.toThrow(/error entry/);
    expect(outBuf).toEqual([]);
  });

  test("main: a usage error sends nothing", async () => {
    const ops = [];
    const { d, outBuf } = deps({ request: async (op) => (ops.push(op), { labels: [] }) });
    await expect(main(["--label", "prd", "--pin-ipv4", IP], d)).rejects.toThrow(UsageError);
    expect(ops).toEqual([]);
    expect(outBuf).toEqual([]);
  });
});

describe("D4: --commit checks the pinned recipient against the operator's identity", () => {
  test("match: the line is printed after the status request", async () => {
    const r = fakeRecipient(1);
    const st = stubRunner({ show: { status: 0, stdout: pinText(await sha256Hex(r)) }, pipe: { status: 0, stdout: `${r}\n` } });
    const ops = [];
    const { d, outBuf } = deps({ run: st.runner, request: async (op) => (ops.push(op), { global_lock: null, labels: [] }) });
    const line = await windowLineCore({ label: "prd", pin: IP, commit: SHA }, d);
    expect(line).toBe(`bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --pin-ipv4 ${IP}`);
    expect(outBuf).toEqual([`${line}\n`]);
    expect(ops).toEqual(["status"]);
    expect(st.calls[0]).toEqual(["git", "merge-base", "--is-ancestor", SHA, "origin/main"]);
    expect(st.calls[1]).toEqual(["git", "show", `${SHA}:apps/keyward/host/keyward-host.sha256`]);
    // The identity never appears on an argument list: only the entry name and the two command names.
    expect(st.calls[2].slice(0, 2)).toEqual(["bash", "-c"]);
    expect(st.calls[2].slice(3)).toEqual(["bash", "pass", "age-keygen", "keyward/age-identity"]);
  });

  test("mismatch: refused before status, both hashes printed, no window line", async () => {
    const pinned = await sha256Hex(fakeRecipient(1));
    const mine = await sha256Hex(fakeRecipient(2));
    const st = stubRunner({ show: { status: 0, stdout: pinText(pinned) }, pipe: { status: 0, stdout: fakeRecipient(2) } });
    const ops = [];
    const { d, outBuf, errBuf } = deps({ run: st.runner, request: async (op) => (ops.push(op), { labels: [] }) });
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
    const { d, outBuf } = deps({ run: st.runner, request: async (op) => (ops.push(op), { labels: [] }) });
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
