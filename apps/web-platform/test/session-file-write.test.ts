/**
 * #11637 PR-3b2 review B2 (security F-1/F-2, data-integrity P2-1, code-quality CQ-1; CLO L22, L28(a)): the dispatcher writes
 * the askpass helper and the session CA bundle into the tenant's `<workspace>/.git`, a directory the agent's sandbox can
 * write. A plain `writeFileSync` follows a planted symlink, so a prompt-injected agent could make the dispatcher (no sandbox)
 * truncate any file it can write. These rows reproduce that attack against the real filesystem (synthesized tmp dirs only).
 */
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, symlinkSync, lutimesSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const h = vi.hoisted(() => ({ report: vi.fn(), fixedRandom: false }));
// Lets one row predict the "random" tmp name, to prove the tmp open itself refuses a planted link (O_EXCL | O_NOFOLLOW).
vi.mock("node:crypto", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:crypto")>();
  const randomBytes = ((n: number) => (h.fixedRandom ? Buffer.alloc(n, 0xab) : actual.randomBytes(n))) as typeof actual.randomBytes;
  return { ...actual, randomBytes, default: { ...actual, randomBytes } };
});
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: (...a: unknown[]) => h.report(...a),
}));

import { writeAskpassScriptTo } from "@/server/git-auth";
import { removeSessionFile, SessionFileDirError, sessionFileDir, writeSessionFileSafely } from "@/server/session-file-write";
import {
  BROKER_CA_ORPHAN_AGE_MS,
  brokerCaBundle,
  prepareBrokerSessionFiles,
  BROKER_CA_SWEEP_MAX_ENTRIES,
  BROKER_CA_SWEEP_MAX_MATCHES,
  releaseBrokerSessionCa,
  __resetBrokerSessionFilesForTests,
  __sweepOrphanCaBundlesForTests,
} from "@/server/broker-session-files";

const VICTIM_BODY = "victim file: must never be truncated or rewritten\n";
const CA_A = "-----BEGIN CERTIFICATE-----\nQUFBQQ==\n-----END CERTIFICATE-----\n";
const CA_B = "-----BEGIN CERTIFICATE-----\nQkJCQg==\n-----END CERTIFICATE-----\n";
const ROOTS = "-----BEGIN CERTIFICATE-----\nUk9PVFM=\n-----END CERTIFICATE-----\n";
const WORKSPACE_ID = "00000000-0000-4000-8000-0000000000aa";
const CONV_A = "00000000-0000-4000-8000-0000000000c1";
const CONV_B = "00000000-0000-4000-8000-0000000000c2";
const USER = "00000000-0000-4000-8000-0000000000b1";

let root: string;
let ws: string;
let victim: string;
let roots: string;

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "session-file-write-"));
  ws = join(root, "ws");
  mkdirSync(join(ws, ".git"), { recursive: true });
  victim = join(root, "victim.txt");
  writeFileSync(victim, VICTIM_BODY);
  roots = join(root, "roots.pem");
  writeFileSync(roots, ROOTS);
  h.report.mockReset();
  h.fixedRandom = false;
  __resetBrokerSessionFilesForTests();
});
afterEach(() => {
  rmSync(root, { recursive: true, force: true });
});

const leftovers = (dir: string) => readdirSync(dir).filter((n) => n.endsWith(".tmp"));

describe("the askpass write never follows a planted symlink (security F-2, live today)", () => {
  test("a symlink planted at .git/.soleur-askpass.sh is replaced, and its target is untouched", () => {
    symlinkSync(victim, join(ws, ".git", ".soleur-askpass.sh"));
    const p = writeAskpassScriptTo(join(ws, ".git"), ".soleur-askpass.sh");
    expect(readFileSync(victim, "utf8")).toBe(VICTIM_BODY);
    expect(lstatSync(p).isSymbolicLink()).toBe(false);
    expect(statSync(p).mode & 0o777).toBe(0o700);
    expect(readFileSync(p, "utf8")).toMatch(/^#!\/bin\/sh\n/);
    expect(leftovers(join(ws, ".git"))).toEqual([]);
  });

  test("the old guessable tmp names (pid suffix) are not written through either", () => {
    for (const name of [".soleur-askpass.sh", ".soleur-session-ca.pem"]) symlinkSync(victim, join(ws, ".git", `${name}.${process.pid}.tmp`));
    writeAskpassScriptTo(join(ws, ".git"), ".soleur-askpass.sh");
    writeSessionFileSafely(join(ws, ".git"), ".soleur-session-ca.pem", CA_A, 0o644);
    expect(readFileSync(victim, "utf8")).toBe(VICTIM_BODY);
  });
});

describe("writeSessionFileSafely", () => {
  test("creates the file with the exact mode and body, through an unpredictable exclusive tmp name, and leaves no tmp", () => {
    const p = writeSessionFileSafely(join(ws, ".git"), "f.pem", CA_A, 0o644);
    expect(p).toBe(join(ws, ".git", "f.pem"));
    expect(readFileSync(p, "utf8")).toBe(CA_A);
    expect(statSync(p).mode & 0o777).toBe(0o644);
    expect(leftovers(join(ws, ".git"))).toEqual([]);
  });

  test("even a guessed tmp name is never followed: the exclusive no-follow open refuses, and the link's target is untouched", () => {
    h.fixedRandom = true;
    const guessed = join(ws, ".git", `f.pem.${"ab".repeat(16)}.tmp`);
    symlinkSync(victim, guessed);
    expect(() => writeSessionFileSafely(join(ws, ".git"), "f.pem", CA_A, 0o644)).toThrow(expect.objectContaining({ code: "EEXIST" }));
    expect(readFileSync(victim, "utf8")).toBe(VICTIM_BODY);
    expect(existsSync(join(ws, ".git", "f.pem"))).toBe(false);
  });

  test("a failed publish (a directory planted at the final name) throws and leaves no tmp behind", () => {
    mkdirSync(join(ws, ".git", "f.pem"));
    expect(() => writeSessionFileSafely(join(ws, ".git"), "f.pem", CA_A, 0o644)).toThrow();
    expect(leftovers(join(ws, ".git"))).toEqual([]);
  });

  test.each(["", ".", "..", "a/b", "../x"])("refuses the file name %j", (name) => {
    expect(() => writeSessionFileSafely(join(ws, ".git"), name, CA_A, 0o644)).toThrow(/session file name/);
  });

  test("removeSessionFile unlinks a planted symlink itself, never its target, and ignores a missing file", () => {
    const link = join(ws, ".git", "gone.pem");
    symlinkSync(victim, link);
    removeSessionFile(link);
    expect(existsSync(link)).toBe(false);
    expect(readFileSync(victim, "utf8")).toBe(VICTIM_BODY);
    expect(() => removeSessionFile(link)).not.toThrow();
  });
});

describe("sessionFileDir (lstat, never follow)", () => {
  test("a real .git directory is used", () => {
    expect(sessionFileDir(ws)).toBe(join(ws, ".git"));
  });

  test("no .git: the workspace root", () => {
    rmSync(join(ws, ".git"), { recursive: true });
    expect(sessionFileDir(ws)).toBe(ws);
  });

  test("a .git symlink (to a real directory) is refused with ELOOP, so nothing is written outside the workspace", () => {
    rmSync(join(ws, ".git"), { recursive: true });
    const outside = join(root, "outside");
    mkdirSync(outside);
    symlinkSync(outside, join(ws, ".git"));
    expect(() => sessionFileDir(ws)).toThrow(SessionFileDirError);
    expect(() => sessionFileDir(ws)).toThrow(expect.objectContaining({ code: "ELOOP" }));
  });

  test("a .git regular file is refused with ENOTDIR", () => {
    rmSync(join(ws, ".git"), { recursive: true });
    writeFileSync(join(ws, ".git"), "gitdir: /elsewhere\n");
    expect(() => sessionFileDir(ws)).toThrow(expect.objectContaining({ code: "ENOTDIR" }));
  });
});

describe("the broker session files (CQ-1, data-integrity P2-1, CLO L28(a), design-arch P2-1)", () => {
  test("the CA bundle is the system roots plus the session CA (gh and git keep trusting every other host)", () => {
    const bundle = brokerCaBundle(CA_A, [join(root, "missing.pem"), roots]);
    expect(bundle.indexOf(ROOTS.trim())).toBeGreaterThanOrEqual(0);
    expect(bundle.indexOf(CA_A.trim())).toBeGreaterThan(bundle.indexOf(ROOTS.trim()));
  });

  test("no readable system bundle throws (a session CA alone would break every non-inject host)", () => {
    expect(() => brokerCaBundle(CA_A, [join(root, "missing.pem")])).toThrow(expect.objectContaining({ code: "ENOENT" }));
  });

  test("two live sessions in one workspace get two random CA names, each keeping its own CA; no id is in either name", () => {
    const a = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_A, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [roots] });
    const b = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_B, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_B, systemCaPaths: [roots] });
    expect(a && b).toBeTruthy();
    if (!a || !b) return;
    expect(a.caBundlePath).not.toBe(b.caBundlePath);
    for (const f of [a, b]) {
      expect(f.caBundlePath.startsWith(join(ws, ".git") + "/")).toBe(true);
      const name = f.caBundlePath.slice(join(ws, ".git").length + 1);
      expect(name).toMatch(/^\.soleur-session-ca-[0-9a-f]{32}\.pem$/);
      for (const id of [WORKSPACE_ID, CONV_A, CONV_B, USER]) expect(name).not.toContain(id);
      expect(f.askpassPath).toBe(join(ws, ".git", ".soleur-askpass.sh"));
    }
    expect(readFileSync(a.caBundlePath, "utf8")).toContain(CA_A.trim());
    expect(readFileSync(a.caBundlePath, "utf8")).not.toContain(CA_B.trim());
    expect(readFileSync(b.caBundlePath, "utf8")).toContain(CA_B.trim());
    expect(statSync(a.caBundlePath).mode & 0o777).toBe(0o644);
  });

  test("teardown removes this session's CA copy only; a re-dispatch of the same session replaces (and removes) its earlier copy", () => {
    const a = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_A, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [roots] });
    const b = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_B, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_B, systemCaPaths: [roots] });
    const a2 = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_A, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [roots] });
    if (!a || !b || !a2) throw new Error("setup");
    expect(existsSync(a.caBundlePath)).toBe(false);
    expect(existsSync(a2.caBundlePath)).toBe(true);
    releaseBrokerSessionCa(USER, CONV_A);
    expect(existsSync(a2.caBundlePath)).toBe(false);
    expect(existsSync(b.caBundlePath)).toBe(true);
    expect(existsSync(a.askpassPath)).toBe(true); // the shared, token-free askpass stays (other sessions use it)
    expect(() => releaseBrokerSessionCa(USER, CONV_A)).not.toThrow();
  });

  test("a failure reports reportSilentFallback(null, ...) with the workspace id and the errno name only, never the raw error (CLO L22)", () => {
    rmSync(join(ws, ".git"), { recursive: true });
    const outside = join(root, "outside");
    mkdirSync(outside);
    symlinkSync(outside, join(ws, ".git"));
    const r = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_A, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [roots] });
    expect(r).toBeNull();
    expect(readdirSync(outside)).toEqual([]);
    expect(h.report).toHaveBeenCalledTimes(1);
    const [err, opts] = h.report.mock.calls[0] as [unknown, { feature: string; op: string; extra: Record<string, unknown>; message: string }];
    expect(err).toBeNull();
    expect(opts).toMatchObject({ feature: "cc-dispatcher", op: "broker-session-files" });
    expect(opts.extra).toEqual({ workspaceId: WORKSPACE_ID, code: "ELOOP", error_class: "Error" });
    expect(JSON.stringify(opts)).not.toContain(root);
  });

  test("no readable system bundle reports the errno name ENOENT", () => {
    const r = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_A, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [] });
    expect(r).toBeNull();
    expect((h.report.mock.calls[0]?.[1] as { extra: unknown }).extra).toEqual({ workspaceId: WORKSPACE_ID, code: "ENOENT", error_class: "Error" });
  });
});

// Review D-N1 / S-N3 / Q-N4: the tracking record is in memory, so a crash or restart leaves the live sessions' bundles behind.
// The workspace's next prepare sweeps every `.soleur-session-ca-<32 hex>.pem` in the directory that no live session of this
// process holds and that is older than a chain can live (another host's live session in a shared workspace keeps its own),
// through lstat: a regular file only, never a link (unlink removes a link itself; a link or a directory is left alone).
describe("the crash-leftover CA bundle sweep (review D-N1)", () => {
  const OLD = (Date.now() - BROKER_CA_ORPHAN_AGE_MS - 60_000) / 1000;
  const caName = (c: string) => `.soleur-session-ca-${c.repeat(32)}.pem`;
  const plant = (dir: string, name: string, age: "old" | "new" = "old") => {
    const p = join(dir, name);
    writeFileSync(p, ROOTS);
    if (age === "old") utimesSync(p, OLD, OLD);
    return p;
  };
  const prepare = (conversationId = CONV_A) =>
    prepareBrokerSessionFiles({ userId: USER, conversationId, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [roots] });

  test("an old untracked bundle (left by a crash) is removed; the new session's own bundle stays", () => {
    const orphan = plant(join(ws, ".git"), caName("a"));
    const f = prepare();
    if (!f) throw new Error("setup");
    expect(existsSync(orphan)).toBe(false);
    expect(existsSync(f.caBundlePath)).toBe(true);
  });

  test("the workspace root is swept when there is no .git", () => {
    rmSync(join(ws, ".git"), { recursive: true });
    const orphan = plant(ws, caName("b"));
    const f = prepare();
    expect(f?.caBundlePath.startsWith(`${ws}/`)).toBe(true);
    expect(existsSync(orphan)).toBe(false);
  });

  test("a bundle a live session of this process holds is never swept, however old", () => {
    const a = prepare(CONV_A);
    if (!a) throw new Error("setup");
    utimesSync(a.caBundlePath, OLD, OLD);
    const b = prepare(CONV_B);
    expect(b).not.toBeNull();
    expect(existsSync(a.caBundlePath)).toBe(true);
  });

  test("an untracked bundle younger than a chain's lifetime stays (another host's live session in a shared workspace)", () => {
    const young = plant(join(ws, ".git"), caName("c"), "new");
    prepare();
    expect(existsSync(young)).toBe(true);
  });

  test("never follows a link: a planted (old) link at a bundle name is left, and its target untouched", () => {
    const link = join(ws, ".git", caName("d"));
    symlinkSync(victim, link);
    lutimesSync(link, OLD, OLD);
    utimesSync(victim, OLD, OLD);
    prepare();
    expect(lstatSync(link).isSymbolicLink()).toBe(true);
    expect(readFileSync(victim, "utf8")).toBe(VICTIM_BODY);
  });

  test("only the exact bundle name shape is touched: a directory, a tmp file and other names stay", () => {
    const git = join(ws, ".git");
    mkdirSync(join(git, caName("e")));
    utimesSync(join(git, caName("e")), OLD, OLD);
    const others = [
      plant(git, `${caName("f")}.${"ab".repeat(16)}.tmp`),
      plant(git, ".soleur-session-ca-short.pem"),
      plant(git, `.soleur-session-ca-${"A".repeat(32)}.pem`),
      plant(git, "config"),
      plant(git, ".soleur-askpass.sh.bak"),
    ];
    prepare();
    expect(statSync(join(git, caName("e"))).isDirectory()).toBe(true);
    for (const o of others) expect(existsSync(o), o).toBe(true);
  });

  // Review fr2 PF2-1 / SE2-1 (CTO fr2 R4): the sweep is bounded. Every entry read counts toward the entry cap; a name that
  // matches, is not held and reaches lstat counts toward the match cap.
  const hex = (i: number) => i.toString(16).padStart(32, "0");
  test("the caps are 512 entries and 16 matches", () => {
    expect(BROKER_CA_SWEEP_MAX_ENTRIES).toBe(512);
    expect(BROKER_CA_SWEEP_MAX_MATCHES).toBe(16);
  });

  test("1,000 young matching names: 16 handled, at most 512 entries read, none removed", () => {
    const git = join(ws, ".git");
    for (let i = 0; i < 1000; i++) plant(git, `.soleur-session-ca-${hex(i)}.pem`, "new");
    const r = __sweepOrphanCaBundlesForTests(git, Date.now());
    expect(r.handled).toBe(16);
    expect(r.scanned).toBeLessThanOrEqual(512);
    expect(readdirSync(git).filter((n) => n.startsWith(".soleur-session-ca-"))).toHaveLength(1000);
  });

  test("2,000 names that do not match: exactly 512 entries read, none handled", () => {
    const git = join(ws, ".git");
    for (let i = 0; i < 2000; i++) writeFileSync(join(git, `planted-${i}`), "");
    expect(__sweepOrphanCaBundlesForTests(git, Date.now())).toEqual({ scanned: 512, handled: 0 });
  });

  test("an old orphan among 20 entries is removed", () => {
    const git = join(ws, ".git");
    for (let i = 0; i < 19; i++) writeFileSync(join(git, `other-${i}`), "");
    const orphan = plant(git, caName("7"));
    const r = __sweepOrphanCaBundlesForTests(git, Date.now());
    expect(existsSync(orphan)).toBe(false);
    expect(r).toEqual({ scanned: 20, handled: 1 });
  });

  // Review fr2 DI2-2: a `.git` swapped for a link can steer the sweep into a directory it reaches under another path. The held
  // check is by basename (128 random bits), so a held bundle older than 2 h is kept whatever path the sweep reaches it by.
  test("a held bundle older than 2 h, reached through a symlinked alias of its directory, is NOT removed", () => {
    const a = prepare(CONV_A);
    if (!a) throw new Error("setup");
    utimesSync(a.caBundlePath, OLD, OLD);
    const alias = join(root, "alias");
    symlinkSync(join(ws, ".git"), alias);
    const r = __sweepOrphanCaBundlesForTests(alias, Date.now());
    expect(existsSync(a.caBundlePath)).toBe(true);
    expect(r.handled).toBe(0);
  });
});

// Review Q-N12: the record is on globalThis (the custom-server bundle and a Next route bundle are two module instances, #12585).
describe("the CA-copy record is process-wide (review Q-N12)", () => {
  test("held under Symbol.for, so a second module instance sees the same record", () => {
    const f = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_A, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [roots] });
    if (!f) throw new Error("setup");
    const record = (globalThis as unknown as Record<symbol, Map<string, string> | undefined>)[Symbol.for("soleur.brokerSessionCaCopies")];
    expect(record).toBeInstanceOf(Map);
    expect([...record!.values()]).toEqual([f.caBundlePath]);
  });
});
