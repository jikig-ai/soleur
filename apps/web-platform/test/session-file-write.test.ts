/**
 * #11637 PR-3b2 review B2 (security F-1/F-2, data-integrity P2-1, code-quality CQ-1; CLO L22, L28(a)): the dispatcher writes
 * the askpass helper and the session CA bundle into the tenant's `<workspace>/.git`, a directory the agent's sandbox can
 * write. A plain `writeFileSync` follows a planted symlink, so a prompt-injected agent could make the dispatcher (no sandbox)
 * truncate any file it can write. These rows reproduce that attack against the real filesystem (synthesized tmp dirs only).
 */
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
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
  brokerCaBundle,
  prepareBrokerSessionFiles,
  releaseBrokerSessionCa,
  __resetBrokerSessionFilesForTests,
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
    expect(opts.extra).toEqual({ workspaceId: WORKSPACE_ID, code: "ELOOP" });
    expect(JSON.stringify(opts)).not.toContain(root);
  });

  test("no readable system bundle reports the errno name ENOENT", () => {
    const r = prepareBrokerSessionFiles({ userId: USER, conversationId: CONV_A, workspaceId: WORKSPACE_ID, workspacePath: ws, caCertPem: CA_A, systemCaPaths: [] });
    expect(r).toBeNull();
    expect((h.report.mock.calls[0]?.[1] as { extra: unknown }).extra).toEqual({ workspaceId: WORKSPACE_ID, code: "ENOENT" });
  });
});
