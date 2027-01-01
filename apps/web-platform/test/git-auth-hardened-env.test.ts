/**
 * #11636 / ADR-309 9b: the argv and child ENVIRONMENT of the hardened `gitWithInstallationAuth`, observed at the `execFile`
 * seam (no git is run). The hardened option is the branded isolated push directory (`IsolatedPushDir`), validated at runtime
 * BEFORE a token is minted. The legacy form is asserted unchanged next to it, so "opt-in" is a tested claim.
 */
import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { hostGitInvocation } from "../server/host-git";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

type Call = { cmd: string; args: string[]; opts: { env?: NodeJS.ProcessEnv; cwd?: string; hardened?: unknown } };
const { calls, child, mint } = vi.hoisted(() => ({
  calls: [] as unknown[],
  /** How the next children end: an error for the callback, or a throw from `execFile` itself. */
  child: { error: null as object | null, throws: false },
  mint: vi.fn(async (_id: number, ..._rest: unknown[]) => `ghs_${"a".repeat(40)}`),
}));

vi.mock("child_process", async () => {
  const actual = await vi.importActual<typeof import("child_process")>("child_process");
  return {
    ...actual,
    execFile: (cmd: string, args: string[], opts: Call["opts"], cb: (e: object | null, r: { stdout: Buffer; stderr: Buffer }) => void) => {
      if (child.throws) throw new Error("spawn refused");
      calls.push({ cmd, args, opts });
      cb(child.error, { stdout: Buffer.from(""), stderr: Buffer.from("") });
    },
  };
});
vi.mock("../server/github-app", () => ({ generateInstallationToken: (_kind: string, id: number, ...rest: unknown[]) => mint(id, ...rest) }));
vi.mock("../server/logger", () => ({ createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn() }) }));

import { gitWithInstallationAuth } from "../server/git-auth";
import { GIT_HARDENING_ARGS, GIT_HARDENING_ENV } from "../server/inngest/functions/_git-hardening";
import {
  HARDENED_ENV_ALLOWLIST,
  HARDENED_GIT_ARGS,
  ISOLATED_PUSH_DIR_BRAND,
  SEALED_PUSH_STORE_BRAND,
  approvedPushRoot,
  approvedPushRunName,
  assertSealedPushStore,
  buildIsolatedGitEnv,
  buildPreparationGitEnv,
  buildSealedPushEnv,
  type IsolatedPushDir,
  type SealedPushStore,
} from "../server/git-hardened-env";
import { ISOLATED_LOCAL_TIMEOUT_MS, runIsolatedGitLocal } from "../server/git-isolated-local";
import { stripComments } from "./approval/source-scan";

// Every secret (and every git/proxy knob) the server process holds or could be handed: none may reach a hardened child. Names, not
// values: the point is that a NEW allowlist entry naming any of them is a red test.
const SERVER_SECRET_KEYS = [
  "SUPABASE_SERVICE_ROLE_KEY",
  "ANTHROPIC_API_KEY",
  "GITHUB_TOKEN",
  "GH_TOKEN",
  "DATABASE_URL",
  "GITHUB_APP_PRIVATE_KEY",
  "GITHUB_APP_ID",
  "GITHUB_APP_CLIENT_SECRET",
  "STRIPE_SECRET_KEY",
  "STRIPE_WEBHOOK_SECRET",
  "SENTRY_AUTH_TOKEN",
  "INNGEST_SIGNING_KEY",
  "INNGEST_EVENT_KEY",
  "BYOK_ENCRYPTION_KEY",
  "FLAGSMITH_SERVER_KEY",
  "DOPPLER_TOKEN",
  "RESEND_API_KEY",
  "NODE_OPTIONS",
];
const CANARY_KEYS = [
  "SOLEUR_TEST_SECRET_CANARY",
  "HTTPS_PROXY",
  "https_proxy",
  "ALL_PROXY",
  "GIT_SSH_COMMAND",
  "GIT_EXTERNAL_DIFF",
  "GIT_ALLOW_PROTOCOL",
  ...SERVER_SECRET_KEYS,
];

describe("gitWithInstallationAuth child env and argv", () => {
  let base: string;
  let root: string;
  let iso: IsolatedPushDir;
  const ALT = "/ws/parent/work/.git/objects";
  const call = (over: Record<string, unknown> = {}) =>
    gitWithInstallationAuth(["push", "u", `${"c".repeat(40)}:refs/heads/x`], 1, { hardened: iso, ...over } as never);

  beforeEach(() => {
    calls.length = 0;
    mint.mockClear();
    for (const k of CANARY_KEYS) process.env[k] = "canary-value";
    // The isolated shape the creator always produces: `<home>/.soleur-push/run-<x>`.
    base = mkdtempSync(join(tmpdir(), "git-auth-env-"));
    root = join(base, ".soleur-push", "run-fixture");
    mkdirSync(root, { recursive: true });
    iso = { gitDir: root, alternateObjectDirectory: ALT, [ISOLATED_PUSH_DIR_BRAND]: true };
  });
  afterEach(() => {
    for (const k of CANARY_KEYS) delete process.env[k];
    delete process.env.GIT_COMMON_DIR;
    delete process.env.GIT_INDEX_FILE;
    delete process.env.GIT_WORK_TREE;
    delete process.env.GIT_DIR;
    rmSync(base, { recursive: true, force: true });
  });

  test("hardened: no process.env canary, no proxy var and no GIT_SSH_COMMAND reaches the child; GIT_DIR is the isolated directory", async () => {
    await call();
    const { opts } = calls[0] as Call;
    const env = opts.env as NodeJS.ProcessEnv;
    // GIT_ALLOW_PROTOCOL is the one canary that is pinned rather than dropped: the server's value is replaced by "https" below.
    for (const k of CANARY_KEYS.filter((c) => c !== "GIT_ALLOW_PROTOCOL")) expect(env[k], k).toBeUndefined();
    expect(env.GIT_DIR).toBe(root);
    expect(env.GIT_ALTERNATE_OBJECT_DIRECTORIES).toBe(ALT);
    expect(env.HOME).toBe(root); // never the server's HOME: ~/.netrc and $XDG_CONFIG_HOME/git/* are unreachable
    expect(env.GIT_ALLOW_PROTOCOL).toBe("https");
    expect(env.GIT_CONFIG_SYSTEM).toBe("/dev/null");
    expect(env.GIT_NO_REPLACE_OBJECTS).toBe("1");
    expect(env.GIT_CONFIG_GLOBAL).toBe("/dev/null");
    expect(env.GIT_TERMINAL_PROMPT).toBe("0");
    expect(env.GIT_USERNAME).toBe("x-access-token");
    expect(env.GIT_INSTALLATION_TOKEN).toMatch(/^ghs_/);
    expect(opts.hardened).toBeUndefined();
    // Pins that do nothing for a fresh bare directory are gone.
    for (const k of ["GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY", "GIT_CEILING_DIRECTORIES"]) expect(env[k], k).toBeUndefined();
  });

  test("hardened: runs with cwd = the isolated directory, placed after the option spread (a caller cwd is refused, never overridden)", async () => {
    await call();
    expect((calls[0] as Call).opts.cwd).toBe(root);
    calls.length = 0;
    mint.mockClear();
    await expect(call({ cwd: "/ws/parent/work" })).rejects.toThrow(/isolated push directory|cwd/);
    expect(calls).toHaveLength(0);
    expect(mint).not.toHaveBeenCalled();
  });

  test("hardened: server GIT_DIR / GIT_COMMON_DIR / GIT_INDEX_FILE / GIT_WORK_TREE never reach the child, except GIT_DIR = the isolated directory", async () => {
    process.env.GIT_DIR = "/other/.git";
    process.env.GIT_COMMON_DIR = "/other/.git";
    process.env.GIT_INDEX_FILE = "/other/index";
    process.env.GIT_WORK_TREE = "/other";
    await call();
    const env = (calls[0] as Call).opts.env as NodeJS.ProcessEnv;
    expect(env.GIT_DIR).toBe(root);
    for (const k of ["GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) expect(env[k], k).toBeUndefined();
  });

  test("hardened: the askpass script lives INSIDE the isolated directory (not $HOME) and is gone after the call", async () => {
    await call();
    const env = (calls[0] as Call).opts.env as NodeJS.ProcessEnv;
    expect(String(env.GIT_ASKPASS).startsWith(`${root}/`)).toBe(true);
    expect(existsSync(String(env.GIT_ASKPASS))).toBe(false);
    expect(readdirSync(root)).toEqual([]);
  });

  test("hardened: a stray true, an unbranded object, a relative or unsafe path and a missing option are refused BEFORE a token is minted", async () => {
    const bad: unknown[] = [
      true,
      null,
      { gitDir: root, alternateObjectDirectory: ALT },
      { ...iso, gitDir: "relative/dir" },
      { ...iso, alternateObjectDirectory: "/ws/a:b/.git/objects" },
      { ...iso, gitDir: `${root}\n` },
      "isolated",
      // FORGED handles: the exported brand plus syntactically safe paths, but not the shape `createIsolatedPushDir` produces.
      { ...iso, gitDir: "/ws/parent/work/.git" }, // the workspace .git itself
      { ...iso, gitDir: "/ws/parent/work/.git/objects" },
      { ...iso, gitDir: "/ws/parent/work" },
      { ...iso, gitDir: `${base}/.soleur-push/not-a-run` }, // right parent, wrong child
      { ...iso, gitDir: `${base}/.soleur-push/run-` }, // empty run suffix
      { ...iso, gitDir: `${base}/elsewhere/run-x` }, // right child, wrong parent
      { ...iso, gitDir: `${root}/../run-other` }, // not normalized
      { ...iso, gitDir: `${root}/` }, // trailing separator
      { ...iso, gitDir: "/ws/parent/work/.soleur-push/run-x" }, // looks right but lives INSIDE the alternate's workspace
      { ...iso, alternateObjectDirectory: "/ws/parent/work/.git/objects/" },
      { ...iso, alternateObjectDirectory: "/ws/parent/work/objects" }, // not <ws>/.git/objects
      { ...iso, alternateObjectDirectory: `${root}/../objects` },
    ];
    for (const b of bad) {
      calls.length = 0;
      mint.mockClear();
      await expect(gitWithInstallationAuth(["push"], 1, { hardened: b } as never), JSON.stringify(b)).rejects.toThrow();
      expect(mint).not.toHaveBeenCalled();
      expect(calls).toHaveLength(0);
    }
  });

  test("D19(1): a PRESENT `hardened` key whose value is undefined is refused before the mint (a falsy handle never runs the legacy arm)", async () => {
    calls.length = 0;
    mint.mockClear();
    await expect(gitWithInstallationAuth(["push", "u", "HEAD:refs/heads/x"], 1, { hardened: undefined, cwd: "/ws/parent/work" })).rejects.toThrow(
      /hardened/,
    );
    expect(mint).not.toHaveBeenCalled();
    expect(calls).toHaveLength(0);
    // the key ABSENT is the legacy form, unchanged
    await gitWithInstallationAuth(["push", "u", "HEAD:refs/heads/x"], 1, { cwd: "/ws/parent/work" });
    expect(mint).toHaveBeenCalledTimes(1);
    expect(calls).toHaveLength(1);
  });

  test("hardened: the child env is EXACTLY the allowlist (those that are set) + the shared hardening env + the pins + the askpass wiring", async () => {
    const saved = new Map<string, string | undefined>();
    for (const k of HARDENED_ENV_ALLOWLIST) {
      saved.set(k, process.env[k]);
      process.env[k] = `allowlisted-${k}`;
    }
    try {
      await call();
    } finally {
      for (const [k, v] of saved) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
      }
    }
    const env = (calls[0] as Call).opts.env as NodeJS.ProcessEnv;
    const expected = [
      ...HARDENED_ENV_ALLOWLIST,
      ...Object.keys(GIT_HARDENING_ENV),
      "GIT_DIR",
      "GIT_ALTERNATE_OBJECT_DIRECTORIES",
      "GIT_ALLOW_PROTOCOL",
      "GIT_ASKPASS",
      "GIT_INSTALLATION_TOKEN",
      "GIT_USERNAME",
      "GIT_TERMINAL_PROMPT",
      "GIT_TERMINAL_PROGRESS",
    ];
    expect(Object.keys(env).sort()).toEqual([...new Set(expected)].sort());
    // HOME is allowlisted but always OVERRIDDEN with the isolated directory.
    for (const k of HARDENED_ENV_ALLOWLIST.filter((a) => a !== "HOME")) expect(env[k], k).toBe(`allowlisted-${k}`);
    expect(env.HOME).toBe(root);
    for (const k of SERVER_SECRET_KEYS) expect(HARDENED_ENV_ALLOWLIST, k).not.toContain(k);
    // The allowlist itself carries no secret-shaped name (a new entry must be argued for in a reviewed diff, not slip in).
    for (const k of HARDENED_ENV_ALLOWLIST) expect(k, k).not.toMatch(/KEY|TOKEN|SECRET|PASSWORD|URL|PROXY/);
  });

  test("the allowlist is EXACTLY the forwarded set (dropping or adding any key is a red test)", () => {
    expect([...HARDENED_ENV_ALLOWLIST].sort()).toEqual(["HOME", "LANG", "LC_ALL", "PATH", "SSL_CERT_DIR", "SSL_CERT_FILE", "TMPDIR"]);
    const saved = new Map<string, string | undefined>();
    for (const k of HARDENED_ENV_ALLOWLIST) saved.set(k, process.env[k]);
    for (const k of ["PATH", "SSL_CERT_FILE", "SSL_CERT_DIR", "TMPDIR", "LANG", "LC_ALL"]) process.env[k] = `forwarded-${k}`;
    try {
      const env = buildIsolatedGitEnv(iso);
      for (const k of ["PATH", "SSL_CERT_FILE", "SSL_CERT_DIR", "TMPDIR", "LANG", "LC_ALL"]) expect(env[k], k).toBe(`forwarded-${k}`);
    } finally {
      for (const [k, v] of saved) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
      }
    }
  });

  // The ONLY keys `extra` may carry: the askpass wiring `gitWithInstallationAuth` builds (git-auth.ts `authEnv`) and the one
  // test-only seam (a CA bundle for the local TLS server). Everything else is refused, so a future caller cannot reach PATH,
  // TMPDIR, SSL_CERT_*, LANG, LC_ALL or an unpinned GIT_* / loader variable through `extra`.
  const AUTH_ENV = {
    GIT_ASKPASS: "/ws/parent/.soleur-push/run-fixture/.askpass-x.sh",
    GIT_INSTALLATION_TOKEN: "ghs_token",
    GIT_USERNAME: "x-access-token",
    GIT_TERMINAL_PROMPT: "0",
    GIT_TERMINAL_PROGRESS: "0",
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_CONFIG_GLOBAL: "/dev/null",
  };

  test("buildIsolatedGitEnv: the production authEnv and the test-only GIT_SSL_CAINFO seam are accepted and land in the child env", () => {
    const env = buildIsolatedGitEnv(iso, { ...AUTH_ENV, GIT_SSL_CAINFO: "/test/ca.pem" });
    for (const [k, v] of Object.entries(AUTH_ENV)) expect(env[k], k).toBe(k === "GIT_CONFIG_GLOBAL" ? "/dev/null" : v);
    expect(env.GIT_SSL_CAINFO).toBe("/test/ca.pem");
    expect(env.GIT_DIR).toBe(root);
    expect(env.HOME).toBe(root);
  });

  test.each([
    // pinned keys
    "GIT_DIR",
    "HOME",
    "GIT_ALLOW_PROTOCOL",
    "GIT_ALTERNATE_OBJECT_DIRECTORIES",
    "GIT_NO_REPLACE_OBJECTS",
    "GIT_CONFIG_SYSTEM",
    // allowlisted-but-unpinned passthrough keys
    "PATH",
    "TMPDIR",
    "SSL_CERT_FILE",
    "SSL_CERT_DIR",
    "LANG",
    "LC_ALL",
    // unpinned git and loader variables
    "GIT_EXEC_PATH",
    "GIT_OBJECT_DIRECTORY",
    "GIT_COMMON_DIR",
    "GIT_CONFIG_COUNT",
    "GIT_CONFIG_PARAMETERS",
    "GIT_CONFIG_KEY_0",
    "GIT_CONFIG_VALUE_0",
    "GIT_TRACE",
    "GIT_SSH_COMMAND",
    "GIT_PROXY_COMMAND",
    "LD_PRELOAD",
    "NODE_OPTIONS",
    "HTTPS_PROXY",
    "git_dir", // case variants are other keys to the OS, still refused
  ])("buildIsolatedGitEnv: extra carrying %s is refused (an explicit allowed set, not a denylist)", (key) => {
    expect(() => buildIsolatedGitEnv(iso, { ...AUTH_ENV, [key]: "/evil" })).toThrow(/environment key is not allowed/);
    expect(() => buildIsolatedGitEnv(iso, { [key]: "/evil" })).toThrow(/environment key is not allowed/);
  });

  test("buildIsolatedGitEnv: the refusal names no value (the token and askpass path never appear in the error)", () => {
    let err: unknown;
    try {
      buildIsolatedGitEnv(iso, { GIT_INSTALLATION_TOKEN: "ghs_secret_value", LD_PRELOAD: "/evil.so" });
    } catch (e) {
      err = e;
    }
    expect((err as Error).message).not.toMatch(/ghs_secret_value|\/evil\.so/);
  });

  test("buildIsolatedGitEnv: the allowlisted passthrough keys come from the server environment, not from extra, and the pins always win", () => {
    const saved = process.env.PATH;
    process.env.PATH = "/usr/bin";
    try {
      // The two allowed keys that the shared hardening environment also pins: the pinned value wins over what `extra` carries.
      const env = buildIsolatedGitEnv(iso, { ...AUTH_ENV, GIT_CONFIG_GLOBAL: "/ws/evil-gitconfig", GIT_CONFIG_NOSYSTEM: "0" });
      expect(env.PATH).toBe("/usr/bin");
      expect(env.GIT_CONFIG_NOSYSTEM).toBe("1");
      expect(env.GIT_DIR).toBe(root);
      expect(env.GIT_ALLOW_PROTOCOL).toBe("https");
      expect(env.GIT_ALTERNATE_OBJECT_DIRECTORIES).toBe(ALT);
      expect(env.GIT_CONFIG_GLOBAL).toBe("/dev/null");
      expect(env.GIT_NO_REPLACE_OBJECTS).toBe("1");
    } finally {
      if (saved === undefined) delete process.env.PATH;
      else process.env.PATH = saved;
    }
  });

  test("git-hardened-env.ts is a leaf: it imports only node:path and two import-free constant modules, never the creator or fs", () => {
    const code = stripComments(readFileSync(join(__dirname, "../server/git-hardened-env.ts"), "utf8"));
    const specs = [...code.matchAll(/\bfrom\s*(["'])([^"']+)\1/g)].map((m) => m[2]);
    expect([...specs].sort()).toEqual(["./inngest/functions/_git-hardening", "./worktree-root-default", "node:path"]);
    expect(code).not.toMatch(/import\s*\(/);
    expect(code).not.toMatch(/^\s*import\s*["']/m); // a side-effect import (`import "node:fs"`) has no `from`
    expect(code).not.toMatch(/\brequire\s*\(/);
    expect(code).not.toMatch(/git-isolated-push-dir|node:fs|child_process/);
  });

  test("hardened argv: credential reset, the shared hardening args, the proxy and extra-header resets, then the command", async () => {
    await call();
    const { args } = calls[0] as Call;
    expect(args.slice(0, 2)).toEqual(["-c", "credential.helper="]);
    expect(args.slice(2, 2 + GIT_HARDENING_ARGS.length)).toEqual([...GIT_HARDENING_ARGS]);
    for (const c of ["http.proxy=", "http.https://github.com/.proxy=", "http.extraHeader=", "push.followTags=false", "maintenance.auto=false"]) {
      const i = args.indexOf(c);
      expect(i, c).toBeGreaterThan(0);
      expect(args[i - 1]).toBe("-c");
    }
    expect(args.slice(-3)).toEqual(["push", "u", `${"c".repeat(40)}:refs/heads/x`]);
  });

  test("hardened argv: core.alternateRefsCommand=true, so a fetch spawns no token-env for-each-ref child in the workspace .git (#12600 X2, F1)", async () => {
    await call();
    const { args } = calls[0] as Call;
    const i = args.indexOf("core.alternateRefsCommand=true");
    expect(i).toBeGreaterThan(0);
    expect(args[i - 1]).toBe("-c");
    expect(i).toBeLessThan(args.indexOf("push"));
    // not the empty value: git runs the empty command '' and it fails (`error: cannot run`) on every fetch; `true` is the no-op
    expect(args).not.toContain("core.alternateRefsCommand=");
  });

  test("legacy form (field unset): the shared host-git block precedes the credential reset, the env is scrubbed, GIT_DIR is the workspace's own", async () => {
    await gitWithInstallationAuth(["push", "u", "HEAD:refs/heads/x"], 1, { cwd: "/ws/parent/work" });
    const { args, opts } = calls[0] as Call;
    const block = hostGitInvocation([], { allowProtocol: "none" }).args;
    expect(args).toEqual([...block, "-c", "credential.helper=", "push", "u", "HEAD:refs/heads/x"]);
    expect(args).toContain("--no-replace-objects");
    expect(args).toContain("core.hooksPath=/dev/null");
    // the server's process.env is no longer inherited by the legacy form
    expect(opts.env?.SOLEUR_TEST_SECRET_CANARY).toBeUndefined();
    // pinned to the workspace itself (never the isolated directory)
    expect(opts.env?.GIT_DIR).toBe("/ws/parent/work/.git");
    expect(opts.env?.GIT_COMMON_DIR).toBe("/ws/parent/work/.git");
    expect(opts.env?.GIT_ALLOW_PROTOCOL).toBe("https");
    expect(opts.env?.GIT_WORK_TREE).toBe("/ws/parent/work");
  });
});

/** #14597: the sealed form. A store that is complete on its own: no alternate, no workspace path, no `TMPDIR`. */
describe("the token-free runner of the isolated directory (knowledge-base sync)", () => {
  let base: string;
  let iso: IsolatedPushDir;

  beforeEach(() => {
    calls.length = 0;
    process.env.SOLEUR_TEST_SECRET_CANARY = "canary-value";
    base = mkdtempSync(join(tmpdir(), "git-runner-"));
    const gitDir = join(base, ".soleur-push", "run-test");
    mkdirSync(gitDir, { recursive: true });
    iso = { gitDir, alternateObjectDirectory: "/ws/parent/work/.git/objects", [ISOLATED_PUSH_DIR_BRAND]: true } as unknown as IsolatedPushDir;
  });
  afterEach(() => {
    child.error = null;
    child.throws = false;
    delete process.env.SOLEUR_TEST_SECRET_CANARY;
    rmSync(base, { recursive: true, force: true });
  });

  test("the child runs in the isolated directory with its environment, never the server's, and is always bounded", async () => {
    expect((await runIsolatedGitLocal(iso, ["rev-parse", "HEAD"])).code).toBe(0);
    await runIsolatedGitLocal(iso, ["rev-parse", "HEAD"], { timeoutMs: 10_000 });
    const [first, second] = calls as (Call & { opts: { timeout?: number } })[];
    expect(first?.args).toEqual([...HARDENED_GIT_ARGS, "rev-parse", "HEAD"]);
    expect(first?.opts.cwd).toBe(iso.gitDir);
    expect(first?.opts.env).toEqual(buildIsolatedGitEnv(iso));
    expect(first?.opts.env?.SOLEUR_TEST_SECRET_CANARY).toBeUndefined();
    expect(first?.opts.timeout).toBe(ISOLATED_LOCAL_TIMEOUT_MS);
    expect(second?.opts.timeout).toBe(10_000);
  });

  test("a killed child is a timeout with code -1, and git's own exit code is passed on", async () => {
    child.error = { killed: true, signal: "SIGTERM", code: null };
    expect(await runIsolatedGitLocal(iso, ["rev-parse"])).toMatchObject({ code: -1, timedOut: true });
    child.error = { code: 1 };
    expect(await runIsolatedGitLocal(iso, ["rev-parse"])).toMatchObject({ code: 1, timedOut: false });
    child.error = { code: "ENOENT" };
    expect(await runIsolatedGitLocal(iso, ["rev-parse"])).toMatchObject({ code: -1, timedOut: false });
  });

  test("a child that cannot be started is code -1, never an exit code of git, and does not reject", async () => {
    child.throws = true;
    expect(await runIsolatedGitLocal(iso, ["rev-parse"])).toMatchObject({ code: -1, timedOut: false });
  });

  test("the lazy import of child_process is inside the try, so its rejection is a result too", () => {
    // A rejected import() cannot be caused from a test, so the property is read from the source.
    const src = stripComments(readFileSync(join(__dirname, "../server/git-isolated-local.ts"), "utf8"));
    const body = src.slice(src.indexOf("export async function runIsolatedGitLocal("), src.indexOf("export type GitObjectType"));
    const tryAt = body.indexOf("try {");
    expect(tryAt).toBeGreaterThan(-1);
    expect(body.indexOf('await import("node:child_process")')).toBeGreaterThan(tryAt);
  });
});

describe("the sealed push store: handle and environment", () => {
  const WS_ID = "0a1b2c3d-0000-4000-8000-00000000000a";
  const RUN_ID = "0a1b2c3d-0000-4000-8000-00000000000b";
  const SHA = "c".repeat(40);
  const saved: Record<string, string | undefined> = {};
  const set = (k: string, v: string | undefined) => {
    if (!(k in saved)) saved[k] = process.env[k];
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  };
  const dir = (leaf = "push.git") => `/srv/wt/.soleur-push/run-${WS_ID}-${RUN_ID}/${leaf}`;
  const handle = (over: Record<string | symbol, unknown> = {}): SealedPushStore =>
    ({ gitDir: dir(), commitSha: SHA, [SEALED_PUSH_STORE_BRAND]: true, ...over }) as never;

  beforeEach(() => set("WORKTREE_ROOT", "/srv/wt"));
  afterEach(() => {
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
      delete saved[k];
    }
  });

  test("the root is under the worktree root, never under HOME; a relative root and `/` refuse", () => {
    expect(approvedPushRoot()).toBe("/srv/wt/.soleur-push");
    set("WORKTREE_ROOT", undefined);
    expect(approvedPushRoot()).toBe("/var/lib/soleur/worktrees/.soleur-push");
    for (const bad of ["relative/root", "/", "//"]) {
      set("WORKTREE_ROOT", bad);
      expect(() => approvedPushRoot(), bad).toThrow(/worktree root/);
    }
  });

  test("the run name is lower case and takes only two uuids", () => {
    expect(approvedPushRunName(WS_ID.toUpperCase(), RUN_ID.toUpperCase())).toBe(`run-${WS_ID}-${RUN_ID}`);
    for (const bad of ["", "x", "..", `${WS_ID}/..`, `${WS_ID}-x`]) {
      expect(() => approvedPushRunName(bad, RUN_ID), bad).toThrow();
      expect(() => approvedPushRunName(WS_ID, bad), bad).toThrow();
    }
  });

  test("a well-formed handle passes; every other shape refuses", () => {
    expect(() => assertSealedPushStore(handle())).not.toThrow();
    const bad: Record<string, unknown> = {
      true: true,
      null: null,
      unbranded: { gitDir: dir(), commitSha: SHA },
      "an alternate": handle({ alternateObjectDirectory: "/srv/ws/x/.git/objects" }),
      "an alternate key set to undefined": handle({ alternateObjectDirectory: undefined }),
      "the staging directory": handle({ gitDir: dir("stage.git") }),
      "the run directory": handle({ gitDir: dir().replace("/push.git", "") }),
      "another root": handle({ gitDir: `/home/x/.soleur-push/run-${WS_ID}-${RUN_ID}/push.git` }),
      "a dot segment": handle({ gitDir: `/srv/wt/.soleur-push/x/../run-${WS_ID}-${RUN_ID}/push.git` }),
      "a trailing slash": handle({ gitDir: `${dir()}/` }),
      "no workspace id": handle({ gitDir: `/srv/wt/.soleur-push/run-${RUN_ID}/push.git` }),
      "upper case": handle({ gitDir: dir().toUpperCase().replace("/SRV/WT/.SOLEUR-PUSH/RUN", "/srv/wt/.soleur-push/run").replace("PUSH.GIT", "push.git") }),
      "a short sha": handle({ commitSha: "c".repeat(39) }),
      "an upper-case sha": handle({ commitSha: "C".repeat(40) }),
    };
    for (const [name, value] of Object.entries(bad)) expect(() => assertSealedPushStore(value), name).toThrow(/sealed push store/);
  });

  test("the environment: the store is GIT_DIR and HOME, no alternate, no TMPDIR, no server variable, https only", () => {
    set("TMPDIR", "/srv/tmp");
    set("SOLEUR_TEST_SECRET_CANARY", "x");
    set("GIT_ALTERNATE_OBJECT_DIRECTORIES", "/srv/ws/x/.git/objects");
    const env = buildSealedPushEnv(handle(), { GIT_ASKPASS: "/a" });
    expect(env).toMatchObject({ GIT_DIR: dir(), HOME: dir(), GIT_ALLOW_PROTOCOL: "https", GIT_ASKPASS: "/a", ...GIT_HARDENING_ENV });
    for (const k of ["GIT_ALTERNATE_OBJECT_DIRECTORIES", "TMPDIR", "SOLEUR_TEST_SECRET_CANARY"]) expect(k in env, k).toBe(false);
    expect(() => buildSealedPushEnv(handle(), { PATH: "/x" })).toThrow(/not allowed/);
    expect(() => buildSealedPushEnv({ gitDir: dir(), commitSha: SHA } as never)).toThrow(/sealed push store/);
  });

  test("the preparation environment takes only the two directories of a run, and nothing from the caller", () => {
    set("TMPDIR", "/srv/tmp");
    for (const leaf of ["stage.git", "push.git"]) {
      const env = buildPreparationGitEnv(dir(leaf));
      expect(env).toMatchObject({ GIT_DIR: dir(leaf), HOME: dir(leaf) });
      expect("TMPDIR" in env || "GIT_ALTERNATE_OBJECT_DIRECTORIES" in env || "GIT_ASKPASS" in env).toBe(false);
    }
    for (const bad of [dir("other.git"), "/srv/ws/x/.git", dir().replace("/push.git", "")]) {
      expect(() => buildPreparationGitEnv(bad), bad).toThrow(/run directory/);
    }
    expect(buildPreparationGitEnv).toHaveLength(1);
  });

  test("the isolated environment (knowledge-base sync) is what it was, TMPDIR and alternate included", () => {
    set("TMPDIR", "/srv/tmp");
    const iso: IsolatedPushDir = { gitDir: "/h/.soleur-push/run-x", alternateObjectDirectory: "/w/a/.git/objects", [ISOLATED_PUSH_DIR_BRAND]: true };
    const env = buildIsolatedGitEnv(iso, { GIT_ASKPASS: "/a" });
    const want: Record<string, string> = { GIT_ASKPASS: "/a" };
    for (const k of HARDENED_ENV_ALLOWLIST) if (process.env[k] !== undefined) want[k] = process.env[k] as string;
    Object.assign(want, GIT_HARDENING_ENV, {
      GIT_DIR: iso.gitDir,
      GIT_ALTERNATE_OBJECT_DIRECTORIES: iso.alternateObjectDirectory,
      GIT_ALLOW_PROTOCOL: "https",
      HOME: iso.gitDir,
    });
    expect(Object.entries(env)).toEqual(Object.entries(want)); // same keys, same values, same order
  });
});

/** #14597: the `sealed` form of the call: order, abort, and the moment at which the push counts as started. */
describe("gitWithInstallationAuth, sealed form", () => {
  const SHA = "c".repeat(40);
  const NAME = "run-0a1b2c3d-0000-4000-8000-00000000000a-0a1b2c3d-0000-4000-8000-00000000000b";
  let base: string;
  let gitDir: string;
  let savedRoot: string | undefined;
  let ac: AbortController;
  let started: number[];
  let store: SealedPushStore;
  const args = ["push", "u", `${SHA}:refs/heads/x`];
  const call = (over: Record<string, unknown> = {}, top: Record<string, unknown> = {}) =>
    gitWithInstallationAuth(args, 1, {
      timeout: 120_000,
      sealed: { store, signal: ac.signal, onStart: () => started.push(calls.length), ...over },
      ...top,
    } as never);
  const askpass = () => readdirSync(gitDir);

  beforeEach(() => {
    calls.length = 0;
    mint.mockReset();
    mint.mockImplementation(async () => `ghs_${"a".repeat(40)}`);
    savedRoot = process.env.WORKTREE_ROOT;
    base = mkdtempSync(join(tmpdir(), "git-auth-sealed-"));
    process.env.WORKTREE_ROOT = base;
    gitDir = join(base, ".soleur-push", NAME, "push.git");
    mkdirSync(gitDir, { recursive: true });
    store = { gitDir, commitSha: SHA, [SEALED_PUSH_STORE_BRAND]: true };
    ac = new AbortController();
    started = [];
  });
  afterEach(() => {
    vi.useRealTimers();
    if (savedRoot === undefined) delete process.env.WORKTREE_ROOT;
    else process.env.WORKTREE_ROOT = savedRoot;
    rmSync(base, { recursive: true, force: true });
  });

  test("the child runs in the store, with the shared arguments, no alternate, no TMPDIR, and without the run's signal", async () => {
    await call();
    const { cmd, args: argv, opts } = calls[0] as Call & { opts: { signal?: AbortSignal; timeout?: number; sealed?: unknown } };
    expect(cmd).toBe("git");
    expect(argv).toEqual(["-c", "credential.helper=", ...HARDENED_GIT_ARGS, ...args]);
    expect(opts.cwd).toBe(gitDir);
    expect(opts.env).toMatchObject({ GIT_DIR: gitDir, HOME: gitDir, GIT_ALLOW_PROTOCOL: "https", GIT_INSTALLATION_TOKEN: `ghs_${"a".repeat(40)}` });
    for (const k of ["GIT_ALTERNATE_OBJECT_DIRECTORIES", "TMPDIR"]) expect(k in (opts.env ?? {}), k).toBe(false);
    // A started push is never cut off by an end event; only its own time limit applies.
    expect("signal" in opts).toBe(false);
    expect("sealed" in opts).toBe(false);
    expect(opts.timeout).toBe(120_000);
    expect(askpass()).toEqual([]);
  });

  test("a bad handle, a present but undefined key, both forms, a cwd or a signal of the caller refuse before the mint", async () => {
    await expect(call({ store: true })).rejects.toThrow(/sealed push store/);
    await expect(call({ store: { ...store, alternateObjectDirectory: "/ws/.git/objects" } })).rejects.toThrow(/sealed push store/);
    await expect(call({}, { sealed: undefined })).rejects.toThrow(/undefined/);
    const iso = { gitDir: "/h/.soleur-push/run-x", alternateObjectDirectory: "/w/a/.git/objects", [ISOLATED_PUSH_DIR_BRAND]: true };
    await expect(call({}, { hardened: iso })).rejects.toThrow(/both/);
    await expect(call({}, { cwd: "/ws" })).rejects.toThrow(/cwd/);
    await expect(call({}, { signal: ac.signal })).rejects.toThrow(/signal/);
    expect(mint).not.toHaveBeenCalled();
    expect(calls).toEqual([]);
  });

  test("the sealed form only pushes: any other verb refuses before the mint", async () => {
    for (const verb of ["fetch", "clone", "ls-remote"]) {
      await expect(gitWithInstallationAuth([verb, "u"], 1, { sealed: { store, signal: ac.signal, onStart: () => {} } } as never), verb).rejects.toThrow(/only pushes/);
    }
    expect(mint).not.toHaveBeenCalled();
    expect(calls).toEqual([]);
  });

  test("`started` is set after the mint and before the child, with nothing in between", async () => {
    let atMint = -1;
    mint.mockImplementation(async () => {
      atMint = started.length;
      return `ghs_${"a".repeat(40)}`;
    });
    await call();
    expect(atMint).toBe(0);
    expect(started).toEqual([0]); // no child yet when it was called
    expect(calls).toHaveLength(1);
  });

  test("the askpass script is written before the token is requested, and holds none; a store that cannot take it costs no token", async () => {
    let atMint: string[] = [];
    mint.mockImplementation(async () => {
      atMint = askpass();
      return `ghs_${"a".repeat(40)}`;
    });
    await call();
    expect(atMint).toHaveLength(1);
    expect(askpass()).toEqual([]);
    mint.mockClear();
    rmSync(gitDir, { recursive: true });
    await expect(call()).rejects.toMatchObject({ code: "ENOENT" });
    expect(mint).not.toHaveBeenCalled();
    mkdirSync(gitDir);
  });

  test("when `onStart` refuses, no child is started", async () => {
    const why = new Error("ended");
    await expect(
      call({
        onStart: () => {
          throw why;
        },
      }),
    ).rejects.toBe(why);
    expect(calls).toEqual([]);
    expect(askpass()).toEqual([]);
  });

  test("an end during the token request stops the call at once, also when the request does not listen", async () => {
    mint.mockImplementation(() => new Promise(() => {}));
    const why = new Error("ended");
    const p = call();
    await Promise.resolve();
    ac.abort(why);
    await expect(p).rejects.toBe(why);
    expect(started).toEqual([]);
    expect(calls).toEqual([]);
    expect(askpass()).toEqual([]);
  });

  test("the token request has a limit of 60 s, and its failure is a closed cause", async () => {
    vi.useFakeTimers();
    mint.mockImplementation(() => new Promise(() => {}));
    const p = call();
    const seen = expect(p).rejects.toMatchObject({ name: "PushMintError", reason: "timeout" });
    await vi.advanceTimersByTimeAsync(60_000);
    await seen;
    expect(started).toEqual([]);
  });

  test.each([
    ["GitHub installation token request failed: 401", "http_401"],
    ["GitHub installation token request failed: 403", "http_403"],
    ["GitHub installation token request failed: 404", "http_404"],
    ["GitHub installation token request failed: 502", "http_5xx"],
    // Without a scope a 422 says nothing about one repository.
    ["GitHub installation token request failed: 422", "other"],
    ["fetch failed", "network"],
    ["anything /else", "other"],
  ])("a mint that fails with %j is %s, and the text of the error does not travel", async (message, reason) => {
    mint.mockImplementation(async () => {
      throw message === "fetch failed" ? new TypeError(message) : new Error(message);
    });
    const err = await call().catch((e: unknown) => e as Error);
    expect(err).toMatchObject({ name: "PushMintError", reason });
    expect((err as Error).message).not.toContain(message);
    expect((err as Error).cause).toBeUndefined();
    expect(calls).toEqual([]);
  });

  test("#14893: a 422 for a scoped request means that the app does not cover the repository or the permission", async () => {
    mint.mockRejectedValue(new Error("GitHub installation token request failed: 422"));
    const err = await call({}, { scope: { owner: "o", repo: "r", permissions: { contents: "write" } } }).catch((e: unknown) => e);
    expect(err).toMatchObject({ name: "PushMintError", reason: "http_422" });
  });

  test("#14893: a scope limits the token to one repository and its permissions, in this form and in a plain push", async () => {
    const scope = { owner: "o", repo: "r", permissions: { contents: "write" } };
    const limits = { permissions: { contents: "write" }, repositories: ["r"], expectRepository: "o/r" };
    await call({}, { scope });
    expect((mint.mock.calls[0] as unknown[])[1]).toEqual({ ...limits, signal: expect.any(AbortSignal) });
    expect((calls[0] as Call & { opts: object }).opts).not.toHaveProperty("scope");
    mint.mockClear();
    await gitWithInstallationAuth(args, 1, { scope });
    expect((mint.mock.calls[0] as unknown[])[1]).toEqual(limits);
  });

  test("#14893: a present but undefined scope refuses before the mint: a lost scope never asks for the whole installation", async () => {
    await expect(call({}, { scope: undefined })).rejects.toThrow(/scope/);
    expect(mint).not.toHaveBeenCalled();
  });

  test("the token request gets a signal in this form, and none in the others", async () => {
    await call();
    expect((mint.mock.calls[0] as unknown[])[1]).toEqual({ signal: expect.any(AbortSignal) });
    mint.mockClear();
    const root = join(base, "h", ".soleur-push", "run-x");
    mkdirSync(root, { recursive: true });
    await gitWithInstallationAuth(args, 1, { hardened: { gitDir: root, alternateObjectDirectory: "/w/a/.git/objects", [ISOLATED_PUSH_DIR_BRAND]: true } });
    expect((mint.mock.calls[0] as unknown[]).slice(1)).toEqual([]);
  });
});
