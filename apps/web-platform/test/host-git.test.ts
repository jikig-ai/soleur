// Helper rows for server/host-git.ts (Ref #9601). The per-consumer carrier battery lives in
// host-git-consumers-real-git.test.ts; these rows pin the helper's own contract with real git where git decides.
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { execFile, execFileSync, spawnSync } from "node:child_process";
import { chmodSync, existsSync, linkSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer, type AddressInfo, type Server } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { GIT_HARDENING_ARGS, GIT_HARDENING_ENV } from "../server/inngest/functions/_git-hardening";
// the shared fixture-env builder the fixture-env-adoption ratchet requires of any suite that runs git
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { bareGitEnv, capability, gitHonoursNoLazyFetch } from "./helpers/git-lazy-fetch-probe";
import {
  AGENT_GIT_GLOBAL_CONFIG,
  ALLOW_PROTOCOL_NONE,
  assertWorkspaceGitShape,
  buildScrubbedEnv,
  HostGitRefusedError,
  hostGitInvocation,
  isInertSandboxAlternatesAnchor,
  type HostGitDirShapeDetail,
} from "../server/host-git";
import { AGENT_GIT_GLOBAL_CONFIG as FROM_AGENT_ENV } from "../server/agent-env";
import { buildScrubbedEnv as FROM_GATES } from "../server/compound-promote-create-gates";

const TLS_PROXY_KEYS = ["SSL_CERT_FILE", "SSL_CERT_DIR", "GIT_SSL_CAINFO", "HTTPS_PROXY", "https_proxy", "NO_PROXY", "no_proxy"];
const SERVER_KEYS = ["SERVER_ONLY_SENTINEL", ...TLS_PROXY_KEYS, "GIT_DIR", "GIT_EXEC_PATH", "PATH"];
const saved: Record<string, string | undefined> = {};
let root = "";

beforeEach(() => {
  for (const k of SERVER_KEYS) saved[k] = process.env[k];
  root = mkdtempSync(join(tmpdir(), "host-git-helper-"));
});
afterEach(() => {
  for (const k of SERVER_KEYS) {
    if (saved[k] === undefined) delete process.env[k];
    else process.env[k] = saved[k];
  }
  rmSync(root, { recursive: true, force: true });
});

/** The environment for the fixture's OWN git calls: the repo's shared fixture builder (identity, discovery ceiling, no inherited GIT_* names). */
function plainEnv(): NodeJS.ProcessEnv {
  return gitFixtureEnv(root);
}

/** Run real git with the helper's argv and env (the env is the whole environment, nothing inherited). */
function runHost(cwd: string, args: string[], opts: Partial<Parameters<typeof hostGitInvocation>[1]> = {}): { status: number | null; stdout: string; stderr: string } {
  const h = hostGitInvocation(args, { cwd, allowProtocol: "none", ...opts });
  const r = spawnSync("git", h.args, { cwd, env: h.env, encoding: "utf8" });
  return { status: r.status, stdout: r.stdout, stderr: r.stderr };
}

describe("hostGitInvocation: argv", () => {
  it("is the shared hardening block, then the helper-only extras, then the caller's args, in that order", () => {
    const { args } = hostGitInvocation(["status", "--porcelain"], { allowProtocol: "none" });
    expect(args.slice(0, GIT_HARDENING_ARGS.length)).toEqual([...GIT_HARDENING_ARGS]);
    expect(args.slice(-2)).toEqual(["status", "--porcelain"]);
    const extras = args.slice(GIT_HARDENING_ARGS.length, -2);
    expect(extras).toEqual([
      "-c",
      "safe.bareRepository=explicit",
      "-c",
      "protocol.ext.allow=never",
      "-c",
      "commit.gpgsign=false",
      "-c",
      "tag.gpgsign=false",
      "-c",
      "core.alternateRefsCommand=",
      "-c",
      "fetch.bundleURI=",
    ]);
  });

  it("uses only -c pairs and a leading --no-replace-objects: no other global option (an unknown one exits 129 on git 2.38/2.39)", () => {
    const { args } = hostGitInvocation(["status"], { allowProtocol: "none" });
    const block = args.slice(0, -1);
    const options = block.filter((a, i) => a.startsWith("-") && block[i - 1] !== "-c");
    expect(options.sort()).toEqual(["--no-replace-objects", ...Array(9).fill("-c")].sort());
  });

  it("a caller's credential-helper reset rides inside args, after the block", () => {
    const { args } = hostGitInvocation(["-c", "credential.helper=", "pull"], { allowProtocol: "https" });
    const i = args.indexOf("credential.helper=");
    expect(args.indexOf("safe.bareRepository=explicit")).toBeLessThan(i);
    expect(args.slice(i + 1)).toEqual(["pull"]);
  });
});

describe("hostGitInvocation: environment", () => {
  it("carries the shared hardening env, with the global config pointed at the IMAGE identity file (never /dev/null)", () => {
    const { env } = hostGitInvocation(["status"], { allowProtocol: "none" });
    expect(env.GIT_CONFIG_GLOBAL).toBe(AGENT_GIT_GLOBAL_CONFIG);
    expect(env.GIT_CONFIG_GLOBAL).not.toBe(GIT_HARDENING_ENV.GIT_CONFIG_GLOBAL);
    expect(env.GIT_CONFIG_SYSTEM).toBe("/dev/null");
    expect(env.GIT_CONFIG_NOSYSTEM).toBe("1");
    expect(env.GIT_NO_REPLACE_OBJECTS).toBe("1");
    expect(env.GIT_TERMINAL_PROMPT).toBe("0");
  });

  it("scrubs the server environment: a server-only variable is absent from the child's environment; GIT_DIR and GIT_EXEC_PATH are dropped", () => {
    // A developer or CI shell may set TLS / proxy keys; they are forwarded only when set (next row), so clear them here.
    for (const k of TLS_PROXY_KEYS) delete process.env[k];
    process.env.SERVER_ONLY_SENTINEL = "must-not-leak";
    process.env.GIT_DIR = "/somewhere/else";
    process.env.GIT_EXEC_PATH = "/somewhere/exec";
    const { env } = hostGitInvocation(["status"], { allowProtocol: "none" });
    expect(JSON.stringify(env)).not.toContain("must-not-leak");
    expect(env.GIT_DIR).toBeUndefined();
    expect(env.GIT_EXEC_PATH).toBeUndefined();
    const allowed = new Set(["PATH", "LANG", "LC_ALL", "TMPDIR", "HOME", ...Object.keys(GIT_HARDENING_ENV), "GIT_TERMINAL_PROMPT", "GIT_ALLOW_PROTOCOL", "GIT_NO_LAZY_FETCH"]);
    for (const k of Object.keys(env)) expect(allowed.has(k), `unexpected variable ${k}`).toBe(true);
  });

  it("forwards the TLS / proxy keys ONLY when they are set in the server environment", () => {
    for (const k of TLS_PROXY_KEYS) delete process.env[k];
    const unset = hostGitInvocation(["status"], { allowProtocol: "https" }).env;
    for (const k of TLS_PROXY_KEYS) expect(unset[k]).toBeUndefined();
    process.env.SSL_CERT_FILE = "/etc/ssl/certs/ca.pem";
    process.env.HTTPS_PROXY = "http://proxy.invalid:3128";
    // not on a local-only or ssh call
    for (const arm of ["none", "ssh"]) {
      const other = hostGitInvocation(["status"], { allowProtocol: arm }).env;
      expect(other.SSL_CERT_FILE, arm).toBeUndefined();
      expect(other.HTTPS_PROXY, arm).toBeUndefined();
    }
    const set = hostGitInvocation(["status"], { allowProtocol: "https" }).env;
    expect(set.SSL_CERT_FILE).toBe("/etc/ssl/certs/ca.pem");
    expect(set.HTTPS_PROXY).toBe("http://proxy.invalid:3128");
    expect(set.SSL_CERT_DIR).toBeUndefined();
  });

  it("sets GIT_WORK_TREE only with a cwd and GIT_ALLOW_PROTOCOL only with allowProtocol", () => {
    const bare = hostGitInvocation(["clone", "u", "d"], { allowProtocol: "https" }).env;
    expect(bare.GIT_WORK_TREE).toBeUndefined();
    expect(bare.GIT_DIR).toBeUndefined();
    expect(bare.GIT_COMMON_DIR).toBeUndefined();
    expect(bare.GIT_ALLOW_PROTOCOL).toBe("https");
    const withBoth = hostGitInvocation(["pull"], { cwd: "/ws/a", allowProtocol: "https" }).env;
    expect(withBoth.GIT_WORK_TREE).toBe("/ws/a");
    expect(withBoth.GIT_DIR).toBe("/ws/a/.git");
    expect(withBoth.GIT_COMMON_DIR).toBe("/ws/a/.git");
    expect(withBoth.GIT_ALLOW_PROTOCOL).toBe("https");
  });

  it("allowProtocol is carried on every call: none for a local-only consumer, never absent", () => {
    expect(hostGitInvocation(["status"], { allowProtocol: ALLOW_PROTOCOL_NONE }).env.GIT_ALLOW_PROTOCOL).toBe("none");
    expect(ALLOW_PROTOCOL_NONE).toBe("none");
  });

  it("a call that may use no transport does not try to fetch a missing object either; the https and ssh arms keep git's own behaviour", () => {
    expect(hostGitInvocation(["status"], { allowProtocol: ALLOW_PROTOCOL_NONE }).env.GIT_NO_LAZY_FETCH).toBe("1");
    expect(hostGitInvocation(["status"], { cwd: "/ws/a", allowProtocol: ALLOW_PROTOCOL_NONE }).env.GIT_NO_LAZY_FETCH).toBe("1");
    for (const arm of ["https", "ssh"]) {
      expect(hostGitInvocation(["pull"], { allowProtocol: arm }).env, arm).not.toHaveProperty("GIT_NO_LAZY_FETCH");
      expect(hostGitInvocation(["fetch"], { allowProtocol: arm, noLazyFetch: true }).env.GIT_NO_LAZY_FETCH, arm).toBe("1");
    }
  });

  it("every arm empties the bundle address, before the caller's own args", () => {
    for (const arm of [ALLOW_PROTOCOL_NONE, "https", "ssh"]) {
      const { args } = hostGitInvocation(["fetch"], { allowProtocol: arm });
      const i = args.indexOf("fetch.bundleURI=");
      expect(args[i - 1], arm).toBe("-c");
      expect(args.slice(i + 1), arm).toEqual(["fetch"]);
    }
  });

  it("a cwd must be absolute and non-empty, and a call with a cwd may not be clone or init", () => {
    for (const bad of ["", "relative/ws", "."]) {
      expect(() => hostGitInvocation(["status"], { cwd: bad, allowProtocol: "none" }), bad).toThrow(HostGitRefusedError);
    }
    for (const args of [["clone", "u", "d"], ["init"], ["-C", "/x", "-c", "a=b", "clone", "u"]]) {
      expect(() => hostGitInvocation(args, { cwd: "/ws/a", allowProtocol: "https" }), args.join(" ")).toThrow(HostGitRefusedError);
    }
    expect(() => hostGitInvocation(["init"], { allowProtocol: "none" })).not.toThrow();
  });

  it("a global option other than -C/-c and the allowed flags is refused, so a --git-dir behind a value-taking global cannot hide (a subcommand's own --git-dir is fine)", () => {
    expect(() => hostGitInvocation(["-C", "/ws/a", "-c", "credential.helper=", "--no-replace-objects", "rev-parse", "--git-dir"], { cwd: "/ws/a", allowProtocol: "none" })).not.toThrow();
  });

  it("an argv --git-dir / --work-tree / --namespace outranks the pinned env and is refused", () => {
    for (const bad of [["--git-dir=/x", "status"], ["--git-dir", "/x", "status"], ["--work-tree=/x", "status"], ["--namespace=n", "status"], ["--attr-source", "HEAD", "--git-dir=/x", "rev-parse", "--git-dir"], ["--config-env", "a=B", "--git-dir=/x", "status"]]) {
      expect(() => hostGitInvocation(bad, { cwd: "/ws/a", allowProtocol: "none" }), bad.join(" ")).toThrow(HostGitRefusedError);
    }
  });

  it("a refusal never carries a path in its message", () => {
    try {
      hostGitInvocation(["status"], { cwd: "relative/secret-ws-id", allowProtocol: "none" });
      throw new Error("expected a refusal");
    } catch (err) {
      expect(err).toBeInstanceOf(HostGitRefusedError);
      expect((err as Error).message).not.toContain("secret-ws-id");
    }
  });

  it("extraEnv accepts only the call-sites' own names: a protected or unknown name throws", () => {
    for (const bad of ["GIT_DIR", "GIT_WORK_TREE", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM", "GIT_ALLOW_PROTOCOL", "GIT_NO_LAZY_FETCH", "GIT_NO_REPLACE_OBJECTS", "GIT_EXEC_PATH", "SOME_SECRET", "HTTPS_PROXY"]) {
      expect(() => hostGitInvocation(["status"], { allowProtocol: "none", extraEnv: { [bad]: "x" } }), bad).toThrow(HostGitRefusedError);
    }
    expect(() => hostGitInvocation(["status"], { allowProtocol: "none", extraEnv: { GIT_AUTHOR_NAME: "n", GIT_INDEX_FILE: "/tmp/i" } })).not.toThrow();
  });

  it("extraEnv is merged AFTER the scrub and wins (the call-site's own auth variables)", () => {
    const { env } = hostGitInvocation(["push"], {
      allowProtocol: "https",
      extraEnv: { GIT_ASKPASS: "/p/askpass.sh", GIT_INSTALLATION_TOKEN: "t0ken", GIT_TERMINAL_PROMPT: "1" },
    });
    expect(env.GIT_ASKPASS).toBe("/p/askpass.sh");
    expect(env.GIT_INSTALLATION_TOKEN).toBe("t0ken");
    expect(env.GIT_TERMINAL_PROMPT).toBe("1");
  });

  // Guard 1 (#15060): GIT_SHALLOW_FILE gives git a false view of history. A fetch that runs with one writes it down.
  it("a shallow file reaches `push` in a workspace only: every other verb, no cwd, a relative path and extraEnv are refused", () => {
    const pushShallowFile = "/home/x/cut";
    const on = (args: string[]) => hostGitInvocation(args, { cwd: "/ws/a", allowProtocol: "ssh", pushShallowFile });
    expect(on(["push", "u", "a:b"]).env.GIT_SHALLOW_FILE).toBe(pushShallowFile);
    expect(on(["-c", "credential.helper=", "-c", "push.followTags=false", "push", "u", "a:b"]).env.GIT_SHALLOW_FILE).toBe(pushShallowFile);
    let refused = 0;
    for (const verb of ["fetch", "ls-remote", "pull", "gc", "rev-list", "commit-tree", "pushx"]) {
      // a push named only in a later argument is not a push
      expect(() => on(["-c", "a.b=push", verb, "push"]), verb).toThrow(HostGitRefusedError);
      refused++;
    }
    expect(refused).toBe(7);
    expect(() => on([])).toThrow(HostGitRefusedError);
    expect(() => hostGitInvocation(["push"], { allowProtocol: "ssh", pushShallowFile })).toThrow(HostGitRefusedError);
    for (const bad of ["cut", "./cut", "", "/home/x/cut\u0000evil"]) {
      expect(() => hostGitInvocation(["push"], { cwd: "/ws/a", allowProtocol: "ssh", pushShallowFile: bad }), JSON.stringify(bad)).toThrow(HostGitRefusedError);
    }
    expect(() => hostGitInvocation(["push"], { cwd: "/ws/a", allowProtocol: "ssh", extraEnv: { GIT_SHALLOW_FILE: pushShallowFile } })).toThrow(HostGitRefusedError);
    expect(hostGitInvocation(["push"], { cwd: "/ws/a", allowProtocol: "ssh" }).env).not.toHaveProperty("GIT_SHALLOW_FILE");
  });

  it("drops empty and non-absolute PATH entries (an empty entry is the current directory: the workspace)", () => {
    process.env.PATH = "/usr/bin::relative/bin:/bin:.";
    expect(hostGitInvocation(["status"], { allowProtocol: "none" }).env.PATH).toBe("/usr/bin:/bin");
    process.env.PATH = "::.";
    expect(hostGitInvocation(["status"], { allowProtocol: "none" }).env.PATH).toBe("/usr/bin:/bin");
  });
});

describe("one definition each (moved into the leaf)", () => {
  it("buildScrubbedEnv and AGENT_GIT_GLOBAL_CONFIG are the same values from their old import paths", () => {
    expect(FROM_GATES).toBe(buildScrubbedEnv);
    expect(FROM_AGENT_ENV).toBe(AGENT_GIT_GLOBAL_CONFIG);
  });

  it("buildScrubbedEnv still refuses secret-shaped, GIT_ and non-uppercase extras", () => {
    for (const bad of ["GIT_DIR", "MY_TOKEN", "lower", "GITHUB_X"]) expect(() => buildScrubbedEnv({ [bad]: "x" })).toThrow(/refused/);
  });

  it("layering: the leaf imports only node:fs, node:os, node:path and the hardening constants", () => {
    const src = readFileSync(join(__dirname, "..", "server", "host-git.ts"), "utf8");
    const imports = [...src.matchAll(/^import .* from "([^"]+)";$/gm)].map((m) => m[1]);
    expect(imports.sort()).toEqual(["./inngest/functions/_git-hardening", "node:fs", "node:os", "node:path"]);
  });
});

describe("hostGitInvocation with real git", () => {
  const ident = { name: "Image Identity", email: "image-identity@example.invalid" };

  function workspace(withLocalIdentity: boolean): string {
    const ws = join(root, "ws");
    mkdirSync(ws);
    const env = plainEnv();
    execFileSync("git", ["init", "-q", "-b", "main"], { cwd: ws, env });
    if (withLocalIdentity) {
      execFileSync("git", ["config", "user.name", "Seeded Local"], { cwd: ws, env });
      execFileSync("git", ["config", "user.email", "seeded-local@example.invalid"], { cwd: ws, env });
    }
    writeFileSync(join(ws, "f.txt"), "x\n");
    execFileSync("git", ["add", "--", "f.txt"], { cwd: ws, env });
    return ws;
  }

  function identityFile(): string {
    const p = join(root, "agent.gitconfig");
    writeFileSync(p, `[user]\n\tname = ${ident.name}\n\temail = ${ident.email}\n`);
    return p;
  }

  it("a workspace with NO local identity commits through the image identity file", () => {
    const ws = workspace(false);
    const r = runHost(ws, ["commit", "-q", "-m", "x"], { globalConfig: identityFile() });
    expect(r.status, r.stderr).toBe(0);
    expect(runHost(ws, ["log", "-1", "--format=%an|%ae"]).stdout.trim()).toBe(`${ident.name}|${ident.email}`);
  });

  it("an ABSENT identity file makes the same commit fail with 'Author identity unknown' (dev/CI behaviour pinned; the Dockerfile asserts the file at build time)", () => {
    const ws = workspace(false);
    const r = runHost(ws, ["commit", "-q", "-m", "x"], { globalConfig: join(root, "does-not-exist.gitconfig") });
    expect(r.status).not.toBe(0);
    expect(r.stderr).toMatch(/Author identity unknown|unable to auto-detect email address/);
  });

  it("a seeded LOCAL identity still wins over the image identity file", () => {
    const ws = workspace(true);
    const r = runHost(ws, ["commit", "-q", "-m", "x"], { globalConfig: identityFile() });
    expect(r.status, r.stderr).toBe(0);
    expect(runHost(ws, ["log", "-1", "--format=%an"]).stdout.trim()).toBe("Seeded Local");
  });

  it("a repo-config protocol.ext.allow=always does not let an ext:: URL run a command (control: raw git does)", () => {
    const ws = workspace(true);
    const marker = join(root, "ext-marker");
    execFileSync("git", ["config", "protocol.ext.allow", "always"], { cwd: ws, env: plainEnv() });
    const url = `ext::touch ${marker}`;
    // control: raw git honours the repo config and runs the command, so the absence below is meaningful
    spawnSync("git", ["ls-remote", url], { cwd: ws, env: plainEnv(), encoding: "utf8", timeout: 20_000 });
    expect(existsSync(marker)).toBe(true);
    rmSync(marker);
    runHost(ws, ["ls-remote", url]);
    expect(existsSync(marker)).toBe(false);
  });

  it("GIT_WORK_TREE=<cwd> keeps a repo-config core.worktree from pointing the consumer at another directory (control: raw git follows it)", () => {
    const ws = workspace(true);
    const foreign = join(root, "foreign");
    mkdirSync(join(foreign, "knowledge-base"), { recursive: true });
    writeFileSync(join(foreign, "knowledge-base", "n.md"), "foreign\n");
    execFileSync("git", ["config", "core.worktree", foreign], { cwd: ws, env: plainEnv() });
    const raw = spawnSync("git", ["status", "--porcelain", "--untracked-files=all"], { cwd: ws, env: plainEnv(), encoding: "utf8" });
    expect(raw.stdout).toContain("n.md");
    const hosted = runHost(ws, ["status", "--porcelain", "--untracked-files=all"]);
    expect(hosted.stdout).not.toContain("n.md");
  });

  it("a .git that carries commondir, is a symlink or gitfile, has a symlinked refs/objects entry, or carries alternates/grafts is refused before git runs (the real-git effect controls are in the battery)", () => {
    const victim = join(root, "victim");
    mkdirSync(victim);
    execFileSync("git", ["init", "-q", "-b", "main"], { cwd: victim, env: plainEnv() });
    const cases: Array<[string, (ws: string) => void]> = [
      ["commondir", (ws) => writeFileSync(join(ws, ".git", "commondir"), `${join(victim, ".git")}\n`)],
      [
        "symlink",
        (ws) => {
          rmSync(join(ws, ".git"), { recursive: true, force: true });
          symlinkSync(join(victim, ".git"), join(ws, ".git"));
        },
      ],
      [
        "gitfile",
        (ws) => {
          rmSync(join(ws, ".git"), { recursive: true, force: true });
          writeFileSync(join(ws, ".git"), `gitdir: ${join(victim, ".git")}\n`);
        },
      ],
    ];
    const vg = join(victim, ".git");
    const redirects: Array<[string, (ws: string) => void]> = [
      ["refs-symlink", (ws) => { rmSync(join(ws, ".git", "refs"), { recursive: true, force: true }); symlinkSync(join(vg, "refs"), join(ws, ".git", "refs")); }],
      ["objects-symlink", (ws) => { rmSync(join(ws, ".git", "objects"), { recursive: true, force: true }); symlinkSync(join(vg, "objects"), join(ws, ".git", "objects")); }],
      ["refs-heads-symlink", (ws) => { rmSync(join(ws, ".git", "refs", "heads"), { recursive: true, force: true }); symlinkSync(join(vg, "refs", "heads"), join(ws, ".git", "refs", "heads")); }],
      ["alternates", (ws) => { mkdirSync(join(ws, ".git", "objects", "info"), { recursive: true }); writeFileSync(join(ws, ".git", "objects", "info", "alternates"), `${join(vg, "objects")}\n`); }],
      ["http-alternates", (ws) => { mkdirSync(join(ws, ".git", "objects", "info"), { recursive: true }); writeFileSync(join(ws, ".git", "objects", "info", "http-alternates"), "http://x.invalid/objects\n"); }],
      ["refs-depth2-symlink", (ws) => { mkdirSync(join(ws, ".git", "refs", "heads"), { recursive: true }); symlinkSync(join(vg, "refs", "heads"), join(ws, ".git", "refs", "heads", "foo")); }],
      ["logs-head-symlink", (ws) => { mkdirSync(join(ws, ".git", "logs"), { recursive: true }); symlinkSync(join(vg, "config"), join(ws, ".git", "logs", "HEAD")); }],
      ["logs-refs-symlink", (ws) => { mkdirSync(join(ws, ".git", "logs"), { recursive: true }); symlinkSync(join(vg, "refs"), join(ws, ".git", "logs", "refs")); }],
      ["grafts", (ws) => { mkdirSync(join(ws, ".git", "info"), { recursive: true }); writeFileSync(join(ws, ".git", "info", "grafts"), "\n"); }],
    ];
    for (const [name, plant] of redirects) {
      const ws = join(root, `ws-${name}`);
      mkdirSync(ws);
      execFileSync("git", ["init", "-q", "-b", "main"], { cwd: ws, env: plainEnv() });
      plant(ws);
      expect(() => hostGitInvocation(["status"], { cwd: ws, allowProtocol: "none" }), name).toThrow(HostGitRefusedError);
    }
    // a plain workspace with the same entries as real directories and no redirecting file passes (positive control)
    const clean = join(root, "ws-clean-entries");
    mkdirSync(clean);
    execFileSync("git", ["init", "-q", "-b", "main"], { cwd: clean, env: plainEnv() });
    expect(() => hostGitInvocation(["status"], { cwd: clean, allowProtocol: "none" })).not.toThrow();
    for (const [name, plant] of cases) {
      const ws = join(root, `ws-${name}`);
      mkdirSync(ws);
      execFileSync("git", ["init", "-q", "-b", "main"], { cwd: ws, env: plainEnv() });
      plant(ws);
      writeFileSync(join(ws, "x.txt"), `${name}\n`);
      // control: raw git resolves the redirect into the victim repository (a blob lands in its store, or git
      // reports the victim's state), so the refusal below is meaningful
      const raw = spawnSync("git", ["add", "--", "x.txt"], { cwd: ws, env: plainEnv(), encoding: "utf8" });
      expect(raw.status === 0 || /unable to|fatal/i.test(raw.stderr), name).toBe(true);
      expect(() => hostGitInvocation(["add", "--", "x.txt"], { cwd: ws, allowProtocol: "none" }), name).toThrow(HostGitRefusedError);
    }
  });

  it("a plain workspace passes the shape guard and git runs against its OWN directory (GIT_DIR and GIT_COMMON_DIR pinned)", () => {
    const ws = workspace(true);
    const r = runHost(ws, ["rev-parse", "--git-dir", "--git-common-dir"]);
    expect(r.status, r.stderr).toBe(0);
    expect(r.stdout.trim().split("\n")).toEqual([join(ws, ".git"), join(ws, ".git")]);
  });

  it("an absent .git is not refused by the guard; git fails closed on the missing GIT_DIR", () => {
    const ws = join(root, "no-git");
    mkdirSync(ws);
    const r = runHost(ws, ["rev-parse", "--git-dir"]);
    expect(r.status).not.toBe(0);
  });

  it("core.alternateRefsCommand= keeps an alternates helper from running on fetch (control: raw git runs it); defence in depth behind the alternates refusal", () => {
    // mechanism as measured: an empty workspace whose alternates name a populated object store, fetching from it. The shape
    // check now refuses such a workspace outright, so this row drives the argv and env WITHOUT a cwd (no shape check, no pin).
    const origin = join(root, "origin");
    mkdirSync(origin);
    const ident = { ...plainEnv(), GIT_AUTHOR_NAME: "n", GIT_AUTHOR_EMAIL: "n@example.invalid", GIT_COMMITTER_NAME: "n", GIT_COMMITTER_EMAIL: "n@example.invalid" };
    execFileSync("git", ["init", "-q", "-b", "main"], { cwd: origin, env: plainEnv() });
    writeFileSync(join(origin, "a.txt"), "a\n");
    execFileSync("git", ["add", "--", "a.txt"], { cwd: origin, env: plainEnv() });
    execFileSync("git", ["commit", "-q", "-m", "1"], { cwd: origin, env: ident });
    const marker = join(root, "alt-marker");
    const helper = join(root, "alt.sh");
    writeFileSync(helper, `#!/bin/sh\n: > '${marker}'\n`, { mode: 0o755 });
    const ws = join(root, "alt-ws");
    mkdirSync(ws);
    execFileSync("git", ["init", "-q", "-b", "main"], { cwd: ws, env: plainEnv() });
    mkdirSync(join(ws, ".git", "objects", "info"), { recursive: true });
    writeFileSync(join(ws, ".git", "objects", "info", "alternates"), `${join(origin, ".git", "objects")}\n`);
    execFileSync("git", ["config", "core.alternateRefsCommand", helper], { cwd: ws, env: plainEnv() });
    execFileSync("git", ["remote", "add", "o", origin], { cwd: ws, env: plainEnv() });
    spawnSync("git", ["fetch", "-q", "o"], { cwd: ws, env: { ...plainEnv(), GIT_ALLOW_PROTOCOL: "file" }, encoding: "utf8", timeout: 20_000 });
    expect(existsSync(marker), "control: raw git runs the alternates helper").toBe(true);
    rmSync(marker);
    const h = hostGitInvocation(["fetch", "-q", "o"], { allowProtocol: "none:file" });
    spawnSync("git", h.args, { cwd: ws, env: h.env, encoding: "utf8", timeout: 20_000 });
    expect(existsSync(marker)).toBe(false);
  });

  it("a promisor remote's uploadpack program does not run on a local verb under allowProtocol none (control: raw git runs it)", () => {
    const ws = workspace(true);
    execFileSync("git", ["commit", "-q", "-m", "base", "--author=a <a@example.invalid>"], { cwd: ws, env: { ...plainEnv(), GIT_COMMITTER_NAME: "a", GIT_COMMITTER_EMAIL: "a@example.invalid" } });
    const src = join(root, "promisor-src");
    mkdirSync(src);
    execFileSync("git", ["init", "-q", "--bare", src], { env: plainEnv() });
    const marker = join(root, "promisor-marker");
    const prog = join(root, "up.sh");
    writeFileSync(prog, `#!/bin/sh\n: > '${marker}'\nexit 1\n`, { mode: 0o755 });
    const cfg = (k: string, v: string) => execFileSync("git", ["config", k, v], { cwd: ws, env: plainEnv() });
    cfg("extensions.partialClone", "o");
    cfg("remote.o.promisor", "true");
    cfg("remote.o.url", src);
    cfg("remote.o.uploadpack", prog);
    // drop the only blob so a checkout must lazily fetch it
    const blob = execFileSync("git", ["rev-parse", "HEAD:f.txt"], { cwd: ws, env: plainEnv(), encoding: "utf8" }).trim();
    rmSync(join(ws, ".git", "objects", blob.slice(0, 2), blob.slice(2)), { force: true });
    rmSync(join(ws, "f.txt"), { force: true });
    spawnSync("git", ["checkout-index", "-a", "-f"], { cwd: ws, env: { ...plainEnv(), GIT_ALLOW_PROTOCOL: "file" }, encoding: "utf8", timeout: 20_000 });
    spawnSync("git", ["reset", "--hard"], { cwd: ws, env: { ...plainEnv(), GIT_ALLOW_PROTOCOL: "file" }, encoding: "utf8", timeout: 20_000 });
    expect(existsSync(marker), "control: raw git runs the promisor program").toBe(true);
    rmSync(marker);
    runHost(ws, ["checkout-index", "-a", "-f"]);
    runHost(ws, ["reset", "--hard"]);
    expect(existsSync(marker)).toBe(false);
    // Each protection alone, then neither: the last leg proves that the fixture is still live after the others.
    const honoured = gitHonoursNoLazyFetch();
    const legs: Array<[string[], boolean]> = [[["GIT_NO_LAZY_FETCH"], false], [["GIT_NO_LAZY_FETCH", "GIT_ALLOW_PROTOCOL"], true]];
    if (honoured) legs.unshift([["GIT_ALLOW_PROTOCOL"], false]);
    for (const [drop, runs] of legs) {
      for (const args of [["checkout-index", "-a", "-f"], ["reset", "--hard"]]) {
        const h = hostGitInvocation(args, { cwd: ws, allowProtocol: "none" });
        const env = { ...h.env };
        for (const name of drop) delete env[name];
        spawnSync("git", h.args, { cwd: ws, env, encoding: "utf8", timeout: 20_000 });
        expect(existsSync(marker), `without ${drop.join(" and ")}: ${args[0]}`).toBe(runs);
        rmSync(marker, { force: true });
      }
    }
  });

  describe("a bundle address in the repo's config (git downloads it before it checks the transport)", () => {
    let server: Server;
    let hits = 0;
    let port = 0;
    beforeEach(async () => {
      hits = 0;
      // Counts connections; answers plain http with a 401 so that a credential helper would be asked. A TLS client gets no handshake.
      server = createServer((socket) => {
        hits += 1;
        socket.on("error", () => {});
        socket.once("data", () => socket.end("HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"x\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"));
      });
      await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
      port = (server.address() as AddressInfo).port;
    });
    afterEach(() => new Promise<void>((done) => server.close(() => done())));

    /** Does THIS git download `fetch.bundleURI`? Asked of raw git, so a dead listener throws and never reads as "an old git". */
    async function gitReadsBundleAddress(ws: string): Promise<boolean> {
      const raw = async (argv: string[]): Promise<number> => {
        hits = 0;
        await new Promise<void>((done) => {
          execFile("git", argv, { cwd: ws, env: bareGitEnv(root), timeout: 20_000 }, () => done());
        });
        return hits;
      };
      const address = `http://127.0.0.1:${port}/b`;
      if ((await raw(["ls-remote", address])) === 0) throw new Error("probe is dead: git did not reach the listener");
      return capability((await raw(["-c", `fetch.bundleURI=${address}`, "fetch", "http://127.0.0.1:1/r", "main"])) > 0, "fetch.bundleURI");
    }

    /**
     * Run one helper invocation with parts of it dropped (async: the listener lives in this process). `httpAllowed` lets http
     * through the transport ban, whose effect on this download depends on the curl library: 8.23 ignores git's empty protocol
     * list, 8.5 (CI) and 8.14 (the image's Debian) obey it. Without it a leg could pass because of the ban.
     */
    async function runWithout(ws: string, args: string[], allowProtocol: string, drop: { bundleArg?: boolean; lazyVar?: boolean; httpAllowed?: boolean }): Promise<{ failed: boolean; hits: number }> {
      const h = hostGitInvocation(args, { cwd: ws, allowProtocol });
      const argv = [...h.args];
      if (drop.bundleArg) argv.splice(argv.indexOf("fetch.bundleURI=") - 1, 2);
      const env = { ...h.env };
      if (drop.lazyVar) delete env.GIT_NO_LAZY_FETCH;
      if (drop.httpAllowed) env.GIT_ALLOW_PROTOCOL = "none:http";
      hits = 0;
      const failed = await new Promise<boolean>((done) => {
        execFile("git", argv, { cwd: ws, env, timeout: 20_000 }, (err) => done(err !== null));
      });
      return { failed, hits };
    }

    it("a local-only call for a missing object downloads nothing and runs no credential helper; each protection does this alone", async () => {
      const ws = workspace(true);
      const marker = join(root, "helper-marker");
      const cfg = (k: string, v: string) => execFileSync("git", ["config", k, v], { cwd: ws, env: plainEnv() });
      cfg("core.repositoryformatversion", "1");
      cfg("extensions.partialClone", "o");
      cfg("remote.o.promisor", "true");
      cfg("remote.o.url", "https://127.0.0.1:1/r");
      cfg("fetch.bundleURI", `http://127.0.0.1:${port}/b`);
      cfg("credential.helper", `!touch ${marker}`);
      const args = ["cat-file", "-e", `${"c".repeat(40)}^{commit}`];
      const legs = [{}, { httpAllowed: true, lazyVar: true }, ...(gitHonoursNoLazyFetch() ? [{ httpAllowed: true, bundleArg: true }] : [])];
      for (const drop of legs) {
        expect(await runWithout(ws, args, "none", drop), JSON.stringify(drop)).toEqual({ failed: true, hits: 0 });
        expect(existsSync(marker), JSON.stringify(drop)).toBe(false);
      }
      // control: with neither, git downloads the address and runs the helper
      if (!(await gitReadsBundleAddress(ws))) return;
      rmSync(marker, { force: true }); // the probe's own login request runs the helper too
      expect((await runWithout(ws, args, "none", { httpAllowed: true, bundleArg: true, lazyVar: true })).hits).toBeGreaterThan(0);
      expect(existsSync(marker)).toBe(true);
    });

    it("a fetch on the https arm does not contact the address", async () => {
      // this arm forwards the TLS / proxy keys of the shell; a proxy would take the request before the listener sees it
      for (const k of TLS_PROXY_KEYS) delete process.env[k];
      const ws = workspace(true);
      execFileSync("git", ["config", "fetch.bundleURI", `https://127.0.0.1:${port}/b`], { cwd: ws, env: plainEnv() });
      const args = ["-c", "credential.helper=", "fetch", "https://127.0.0.1:1/r", "main"];
      expect(await runWithout(ws, args, "https", {})).toEqual({ failed: true, hits: 0 });
      if (await gitReadsBundleAddress(ws)) expect((await runWithout(ws, args, "https", { bundleArg: true })).hits).toBeGreaterThan(0);
    });
  });

  it("a committed bare repository as cwd is refused (safe.bareRepository=explicit): no consumer legitimately runs in one", () => {
    const bare = join(root, "bare.git");
    execFileSync("git", ["init", "-q", "--bare", bare], { env: plainEnv() });
    const r = runHost(bare, ["rev-parse", "--git-dir"], { cwd: undefined });
    expect(r.status).not.toBe(0);
    expect(r.stderr).toMatch(/cannot use bare repository/);
  });
});

describe("assertWorkspaceGitShape: 0-byte SDK alternates anchor and closed detail vocabulary (#13347)", () => {
  const NON_GIT_ENV = { PATH: process.env.PATH ?? "/usr/bin:/bin" } as unknown as NodeJS.ProcessEnv;
  const isRoot = process.getuid?.() === 0;

  function initWs(name: string): string {
    const ws = join(root, name);
    mkdirSync(ws, { recursive: true });
    execFileSync("git", ["init", "-q", "-b", "main"], { cwd: ws, env: plainEnv() });
    writeFileSync(join(ws, "a.txt"), "a\n");
    execFileSync("git", ["add", "--", "a.txt"], { cwd: ws, env: plainEnv() });
    execFileSync("git", ["commit", "-q", "-m", "init"], { cwd: ws, env: plainEnv() });
    return ws;
  }

  function expectRefusal(ws: string, expectedDetail: HostGitDirShapeDetail): void {
    let caught: unknown;
    try {
      assertWorkspaceGitShape(ws);
    } catch (err) {
      caught = err;
    }
    expect(caught, `expected HostGitRefusedError(${expectedDetail})`).toBeInstanceOf(HostGitRefusedError);
    const e = caught as HostGitRefusedError;
    expect(e.reason).toBe("git-dir-shape");
    expect(e.detail).toBe(expectedDetail);
    expect(e.message).toBe(`host git refused: git-dir-shape (${expectedDetail})`);
    expect(e.message).not.toContain(ws);
    expect(e.message).not.toContain(root);
  }

  it("allows a 0-byte plain single-link objects/info/alternates anchor and real git stays completely inert (cannot borrow foreign objects)", () => {
    const victim = initWs("victim-inert");
    writeFileSync(join(victim, "secret.txt"), "victim-secret\n");
    execFileSync("git", ["add", "--", "secret.txt"], { cwd: victim, env: plainEnv() });
    execFileSync("git", ["commit", "-q", "-m", "secret"], { cwd: victim, env: plainEnv() });
    const victimBlob = execFileSync("git", ["rev-parse", "HEAD:secret.txt"], { cwd: victim, env: plainEnv(), encoding: "utf8" }).trim();

    // Control: a non-empty alternates lets raw git borrow victim's blob.
    const controlWs = initWs("control-borrow");
    mkdirSync(join(controlWs, ".git", "objects", "info"), { recursive: true });
    writeFileSync(join(controlWs, ".git", "objects", "info", "alternates"), `${join(victim, ".git", "objects")}\n`);
    const borrowed = spawnSync("git", ["cat-file", "-t", victimBlob], { cwd: controlWs, env: plainEnv(), encoding: "utf8" });
    expect(borrowed.status).toBe(0);
    expect(borrowed.stdout.trim()).toBe("blob");

    // 0-byte plain single-link alternates (exact SDK CLI 2.1.321 bwrap mount anchor): passes guard AND git cannot borrow.
    const ws = initWs("sdk-anchor");
    const altPath = join(ws, ".git", "objects", "info", "alternates");
    mkdirSync(join(ws, ".git", "objects", "info"), { recursive: true });
    writeFileSync(altPath, "", { mode: 0o644 });
    expect(isInertSandboxAlternatesAnchor(lstatSync(altPath))).toBe(true);
    expect(() => assertWorkspaceGitShape(ws)).not.toThrow();

    const status = runHost(ws, ["status", "--porcelain"]);
    expect(status.status, status.stderr).toBe(0);
    expect(status.stderr).toBe("");
    const fsck = runHost(ws, ["fsck", "--full"]);
    expect(fsck.status, fsck.stderr).toBe(0);
    const cannotBorrow = runHost(ws, ["cat-file", "-t", victimBlob]);
    expect(cannotBorrow.status).not.toBe(0);
  });

  it("refuses every non-inert objects/info/alternates variant with detail=redirect-alternates", { timeout: 10_000 }, () => {
    const victim = initWs("victim-adv");
    const variants: Array<[string, (alt: string, ws: string) => void]> = [
      ["populated", (alt) => writeFileSync(alt, `${join(victim, ".git", "objects")}\n`)],
      ["one-byte-newline", (alt) => writeFileSync(alt, "\n")],
      ["symlink-to-dev-null", (alt) => symlinkSync("/dev/null", alt)],
      [
        "symlink-to-0-byte-regular-file",
        (alt, ws) => {
          // Non-vacuous against lstatSync -> statSync: target IS a 0-byte single-link regular file.
          const emptyFile = join(ws, "empty-regular-target");
          writeFileSync(emptyFile, "", { mode: 0o644 });
          symlinkSync(emptyFile, alt);
        },
      ],
      ["dangling-symlink", (alt, ws) => symlinkSync(join(ws, "nonexistent-target"), alt)],
      [
        "hardlinked-0-byte",
        (alt, ws) => {
          const alias = join(ws, "hardlink-alias");
          writeFileSync(alias, "");
          linkSync(alias, alt);
        },
      ],
      ["directory", (alt) => mkdirSync(alt)],
      ["fifo", (alt) => { execFileSync("mkfifo", [alt], { env: NON_GIT_ENV }); }],
    ];
    for (const [label, plant] of variants) {
      const ws = initWs(`adv-alt-${label}`);
      const alt = join(ws, ".git", "objects", "info", "alternates");
      mkdirSync(join(ws, ".git", "objects", "info"), { recursive: true });
      plant(alt, ws);
      expectRefusal(ws, "redirect-alternates");
    }
  });

  it("unconditionally refuses 0-byte commondir, objects/info/http-alternates, and info/grafts with exact closed details", () => {
    const zeroCases: Array<[string, HostGitDirShapeDetail]> = [
      ["commondir", "redirect-commondir"],
      ["objects/info/http-alternates", "redirect-http-alternates"],
      ["info/grafts", "redirect-grafts"],
    ];
    for (const [rel, detail] of zeroCases) {
      const ws = initWs(`zero-${detail}`);
      const target = join(ws, ".git", rel);
      mkdirSync(join(target, ".."), { recursive: true });
      writeFileSync(target, "");
      expectRefusal(ws, detail);
    }
  });

  it("emits detail=not-dir for a .git gitfile without leaking paths", () => {
    const gitfileWs = initWs("detail-not-dir");
    rmSync(join(gitfileWs, ".git"), { recursive: true, force: true });
    writeFileSync(join(gitfileWs, ".git"), "gitdir: /nowhere\n");
    expectRefusal(gitfileWs, "not-dir");
  });

  it("emits detail=symlink for a symlinked .git or symlinked ref without leaking paths", () => {
    const other = initWs("detail-sym-target");
    const symGitWs = initWs("detail-sym-git");
    rmSync(join(symGitWs, ".git"), { recursive: true, force: true });
    symlinkSync(join(other, ".git"), join(symGitWs, ".git"));
    expectRefusal(symGitWs, "symlink");

    const symRefWs = initWs("detail-sym-ref");
    symlinkSync(join(other, ".git", "HEAD"), join(symRefWs, ".git", "refs", "heads", "evil"));
    expectRefusal(symRefWs, "symlink");
  });

  it("emits detail=walk-depth when refs nesting exceeds MAX_WALK_DEPTH", () => {
    const deepWs = initWs("detail-walk-depth");
    const deepDir = join(deepWs, ".git", "refs", "heads", "d1", "d2", "d3", "d4", "d5", "d6", "d7", "d8", "d9");
    mkdirSync(deepDir, { recursive: true });
    expectRefusal(deepWs, "walk-depth");
  });

  it("emits detail=walk-entries when refs/logs walk exceeds maxWalkEntries", () => {
    const manyWs = initWs("detail-walk-entries");
    const manyDir = join(manyWs, ".git", "refs", "heads", "many");
    mkdirSync(manyDir, { recursive: true });
    for (let i = 0; i < 6; i++) writeFileSync(join(manyDir, `r${i}`), "");
    // Positive control: within limit passes.
    expect(() => assertWorkspaceGitShape(manyWs, { maxWalkEntries: 50 })).not.toThrow();
    let caught: unknown;
    try {
      assertWorkspaceGitShape(manyWs, { maxWalkEntries: 5 });
    } catch (err) {
      caught = err;
    }
    expect(caught).toBeInstanceOf(HostGitRefusedError);
    expect((caught as HostGitRefusedError).detail).toBe("walk-entries");
    expect((caught as HostGitRefusedError).message).toBe("host git refused: git-dir-shape (walk-entries)");
  });

  it.skipIf(isRoot)("emits detail=readdir-error on unreadable refs/ and detail=stat-error on non-ENOENT lstat error", () => {
    const unreadableWs = initWs("detail-readdir-error");
    const refsDir = join(unreadableWs, ".git", "refs");
    chmodSync(refsDir, 0o000);
    try {
      expectRefusal(unreadableWs, "readdir-error");
    } finally {
      chmodSync(refsDir, 0o755);
    }

    // stat-error: EACCES traversing objects/info when checking objects/info/alternates
    const statErrWs = initWs("detail-stat-error");
    const infoDir = join(statErrWs, ".git", "objects", "info");
    mkdirSync(infoDir, { recursive: true });
    writeFileSync(join(infoDir, "alternates"), "");
    chmodSync(infoDir, 0o000);
    try {
      expectRefusal(statErrWs, "stat-error");
    } finally {
      chmodSync(infoDir, 0o755);
    }
  });
});
