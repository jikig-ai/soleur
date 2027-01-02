// Tests for the GIT_ASKPASS-based authenticated git invocation helper
// (server/git-auth.ts). Closes the "could not read Username" class of
// production failures caused by the old `credential.helper=!<path>` pattern.
//
// Set env BEFORE any imports — the helper reads HOME at module load.
process.env.HOME = process.env.HOME || "/tmp";

import { describe, test, expect, afterEach, beforeEach, vi } from "vitest";
import { AGENT_GIT_GLOBAL_CONFIG, hostGitInvocation } from "../server/host-git";
import {
  existsSync,
  statSync,
  readFileSync,
  openSync,
  fstatSync,
  closeSync,
  mkdtempSync,
  readdirSync,
  rmSync,
} from "fs";
import { tmpdir } from "os";
import { randomUUID } from "crypto";
import { join } from "path";
// Real child_process, bound before any vi.doMock (doMock is not hoisted) — the ssh probe.
import { execFileSync as realExecFileSync } from "child_process";
import { BAD_PIN_SHAPES, makeEd25519Pin, TOFU_OPT } from "./helpers/ssh-host-key-fixture";
import { PEM_BEGIN, PEM_END } from "./helpers/git-data-key-fixture";

type ExecFileCallback = (
  err: Error | null,
  result: { stdout: Buffer; stderr: Buffer },
) => void;

type ExecFileMockArgs = {
  cmd: string;
  args: string[];
  opts: { env?: NodeJS.ProcessEnv; cwd?: string; timeout?: number } | undefined;
  cb: ExecFileCallback;
};

/**
 * Install an execFile mock on node's child_process module. Each call is
 * recorded in `capturedCalls`; `behavior` is invoked after recording so
 * individual tests can customize success/failure.
 */
function mockExecFile(
  capturedCalls: ExecFileMockArgs[],
  behavior: "success" | ((args: ExecFileMockArgs) => void) = "success",
  execFileSyncMock?: ReturnType<typeof vi.fn>,
) {
  vi.doMock("child_process", async () => {
    const actual =
      await vi.importActual<typeof import("child_process")>("child_process");
    return {
      ...actual,
      ...(execFileSyncMock ? { execFileSync: execFileSyncMock } : {}),
      execFile: vi
        .fn()
        .mockImplementation(
          (
            cmd: string,
            args: string[],
            opts:
              | { env?: NodeJS.ProcessEnv; cwd?: string; timeout?: number }
              | undefined,
            cb: ExecFileCallback,
          ) => {
            const call = { cmd, args, opts, cb };
            capturedCalls.push(call);
            if (behavior === "success") {
              cb(null, { stdout: Buffer.from(""), stderr: Buffer.from("") });
            } else {
              behavior(call);
            }
          },
        ),
    };
  });
}

/**
 * Intercept the pino child logger that server/git-auth binds at module load
 * (`createChildLogger("git-auth")` → module-level `const log`). Must be called
 * BEFORE the dynamic `import("../server/git-auth")` — the child is captured
 * once at module scope, so installing the mock after the import misses the
 * warn entirely. Returns the shared warn spy so a test can assert on (or
 * assert the absence of) the format-mismatch warn.
 */
function mockLoggerSpies() {
  const child = {
    warn: vi.fn(),
    info: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  };
  vi.doMock("../server/logger", () => ({
    default: child,
    createChildLogger: () => child,
  }));
  return child;
}

function mockLogger() {
  return mockLoggerSpies().warn;
}

function mockObservability() {
  const reportSilentFallbackSpy = vi.fn();
  vi.doMock("../server/observability", () => ({
    reportSilentFallback: reportSilentFallbackSpy,
  }));
  return reportSilentFallbackSpy;
}

// A store address as `gitDataRemoteUrl` builds it. Every key-auth call names exactly one (#15006, S2).
const STORE_URL = "ssh://git@10.0.1.20/mnt/git-data/repositories/11111111-1111-4111-8111-111111111111.git";

beforeEach(() => {
  vi.resetModules();
});

afterEach(() => {
  vi.restoreAllMocks();
  vi.doUnmock("child_process");
  vi.doUnmock("../server/github-app");
  vi.doUnmock("../server/logger");
  vi.doUnmock("../server/observability");
});

describe("writeAskpassScript", () => {
  test("writes script to $HOME, not /tmp", async () => {
    const { writeAskpassScript, cleanupAskpassScript } = await import(
      "../server/git-auth"
    );
    const scriptPath = writeAskpassScript();
    try {
      expect(scriptPath.startsWith(process.env.HOME!)).toBe(true);
      expect(scriptPath).not.toMatch(/^\/tmp\//);
      expect(existsSync(scriptPath)).toBe(true);
    } finally {
      cleanupAskpassScript(scriptPath);
    }
  });

  test("writes script with mode 0o700", async () => {
    const { writeAskpassScript, cleanupAskpassScript } = await import(
      "../server/git-auth"
    );
    const scriptPath = writeAskpassScript();
    try {
      const mode = statSync(scriptPath).mode & 0o777;
      expect(mode).toBe(0o700);
    } finally {
      cleanupAskpassScript(scriptPath);
    }
  });

  test("script body is byte-identical across invocations (no interpolation)", async () => {
    const { writeAskpassScript, cleanupAskpassScript } = await import(
      "../server/git-auth"
    );
    const p1 = writeAskpassScript();
    const p2 = writeAskpassScript();
    try {
      const body1 = readFileSync(p1, "utf8");
      const body2 = readFileSync(p2, "utf8");
      expect(body1).toBe(body2);
      // And the body must NOT contain any token-looking string
      expect(body1).not.toMatch(/ghs_/);
    } finally {
      cleanupAskpassScript(p1);
      cleanupAskpassScript(p2);
    }
  });

  test("script reads token from GIT_INSTALLATION_TOKEN env var", async () => {
    const { writeAskpassScript, cleanupAskpassScript } = await import(
      "../server/git-auth"
    );
    const scriptPath = writeAskpassScript();
    try {
      const body = readFileSync(scriptPath, "utf8");
      expect(body).toMatch(/GIT_INSTALLATION_TOKEN/);
      expect(body).toMatch(/GIT_USERNAME/);
      expect(body).toMatch(/Username/);
      expect(body).toMatch(/Password/);
    } finally {
      cleanupAskpassScript(scriptPath);
    }
  });
});

describe("writeAskpassScriptTo (item 1b — in-sandbox askpass under workspacePath)", () => {
  test("writes a 0o700 script under the given dir, byte-identical body, no token", async () => {
    const { writeAskpassScriptTo, writeAskpassScript, cleanupAskpassScript } =
      await import("../server/git-auth");
    const dir = process.env.HOME!;
    const scriptPath = writeAskpassScriptTo(dir);
    // A reference body produced by the existing $HOME writer — proves the
    // body is single-sourced (drift-free) between the two writers.
    const refPath = writeAskpassScript();
    // Open the written file ONCE and stat+read the same file DESCRIPTOR (not
    // the path). A path-based check→use pair — existsSync(path) or
    // statSync(path) followed by readFileSync(path) — is a CodeQL
    // js/file-system-race (TOCTOU) alert, because the path could be swapped
    // between the two syscalls. fd-based fstatSync + readFileSync(fd) cannot
    // re-resolve the path, so there is no race window.
    let fd: number | undefined;
    try {
      expect(scriptPath.startsWith(dir)).toBe(true);
      // dot-prefixed so it is unobtrusive in a working tree.
      expect(scriptPath).toMatch(/\.askpass-.*\.sh$/);
      fd = openSync(scriptPath, "r");
      expect(fstatSync(fd).mode & 0o777).toBe(0o700);
      const body = readFileSync(fd, "utf8");
      // Body byte-identical to the canonical writer (proves delegation /
      // single-source). refPath is read with a single fs op (no prior check),
      // so it is not a TOCTOU pair.
      expect(body).toBe(readFileSync(refPath, "utf8"));
      // Real drift guard (RED-capable): assert the load-bearing askpass lines
      // literally, so a future edit to the printf logic actually fails rather
      // than passing a same-constant tautology.
      expect(body).toContain("#!/bin/sh");
      expect(body).toMatch(/Username\*\).*GIT_USERNAME:-x-access-token/);
      expect(body).toMatch(/Password\*\).*GIT_INSTALLATION_TOKEN/);
      // The token is read from env at runtime — NEVER interpolated into the
      // file (brand-survival: no token in the helper body).
      expect(body).not.toMatch(/ghs_/);
    } finally {
      if (fd !== undefined) closeSync(fd);
      cleanupAskpassScript(scriptPath);
      cleanupAskpassScript(refPath);
    }
  });

  test("two invocations write distinct paths (randomUUID suffix) with identical bodies", async () => {
    const { writeAskpassScriptTo, cleanupAskpassScript } = await import(
      "../server/git-auth"
    );
    const dir = process.env.HOME!;
    const p1 = writeAskpassScriptTo(dir);
    const p2 = writeAskpassScriptTo(dir);
    try {
      expect(p1).not.toBe(p2);
      expect(readFileSync(p1, "utf8")).toBe(readFileSync(p2, "utf8"));
    } finally {
      cleanupAskpassScript(p1);
      cleanupAskpassScript(p2);
    }
  });
});

describe("cleanupAskpassScript", () => {
  test("unlinks the file", async () => {
    const { writeAskpassScript, cleanupAskpassScript } = await import(
      "../server/git-auth"
    );
    const scriptPath = writeAskpassScript();
    expect(existsSync(scriptPath)).toBe(true);
    cleanupAskpassScript(scriptPath);
    expect(existsSync(scriptPath)).toBe(false);
  });

  test("swallows ENOENT (best-effort)", async () => {
    const { cleanupAskpassScript } = await import("../server/git-auth");
    expect(() =>
      cleanupAskpassScript(`/tmp/does-not-exist-${randomUUID()}.sh`),
    ).not.toThrow();
  });
});

describe("gitWithInstallationAuth", () => {
  test("sets GIT_ASKPASS, GIT_TERMINAL_PROMPT=0, GIT_CONFIG_NOSYSTEM=1, GIT_CONFIG_GLOBAL=/dev/null in env", async () => {
    const fakeToken = "ghs_faketokenabcdefghijklmnopqrstuvwxyz_0";
    vi.doMock("../server/github-app", () => ({
      generateInstallationToken: vi.fn().mockResolvedValue(fakeToken),
    }));

    const capturedCalls: ExecFileMockArgs[] = [];
    mockExecFile(capturedCalls);

    const { gitWithInstallationAuth } = await import("../server/git-auth");
    await gitWithInstallationAuth(
      ["clone", "https://github.com/foo/bar", "/tmp/x"],
      12345,
    );

    expect(capturedCalls.length).toBe(1);
    const env = capturedCalls[0].opts?.env!;
    expect(env.GIT_ASKPASS).toBeTruthy();
    expect(env.GIT_ASKPASS).toMatch(/askpass-.*\.sh$/);
    expect(env.GIT_TERMINAL_PROMPT).toBe("0");
    expect(env.GIT_TERMINAL_PROGRESS).toBe("0");
    expect(env.GIT_CONFIG_NOSYSTEM).toBe("1");
    // the helper owns the global config: the image identity file, never /dev/null (a workspace with no local identity must commit)
    expect(env.GIT_CONFIG_GLOBAL).toBe(AGENT_GIT_GLOBAL_CONFIG);
    expect(env.GIT_INSTALLATION_TOKEN).toBe(fakeToken);
    expect(env.GIT_USERNAME).toBe("x-access-token");
  });

  test("prepends -c credential.helper= to reset inherited helpers", async () => {
    const fakeToken = "ghs_faketokenabcdefghijklmnopqrstuvwxyz_0";
    vi.doMock("../server/github-app", () => ({
      generateInstallationToken: vi.fn().mockResolvedValue(fakeToken),
    }));

    const capturedCalls: ExecFileMockArgs[] = [];
    mockExecFile(capturedCalls);

    const { gitWithInstallationAuth } = await import("../server/git-auth");
    await gitWithInstallationAuth(["push", "origin", "main"], 12345);

    expect(capturedCalls.length).toBe(1);
    const args = capturedCalls[0].args;
    // The shared host-git hardening block comes first (computed from the helper, not a copied literal), then the
    // credential.helper reset, then the caller's args.
    const block = hostGitInvocation([], { allowProtocol: "none" }).args;
    expect(args.slice(0, block.length)).toEqual(block);
    expect(args.slice(block.length, block.length + 2)).toEqual(["-c", "credential.helper="]);
    expect(args.slice(block.length + 2)).toEqual(["push", "origin", "main"]);
    expect(args).toContain("push");
    expect(args).toContain("origin");
    expect(args).toContain("main");
  });

  test("token NEVER appears in execFile args array", async () => {
    const fakeToken = "ghs_faketokenabcdefghijklmnopqrstuvwxyz_0";
    vi.doMock("../server/github-app", () => ({
      generateInstallationToken: vi.fn().mockResolvedValue(fakeToken),
    }));

    const capturedCalls: ExecFileMockArgs[] = [];
    mockExecFile(capturedCalls);

    const { gitWithInstallationAuth } = await import("../server/git-auth");
    await gitWithInstallationAuth(
      ["clone", "https://github.com/foo/bar", "/tmp/x"],
      12345,
    );

    for (const call of capturedCalls) {
      expect(call.args.join(" ")).not.toContain(fakeToken);
    }
  });

  test("cleans up askpass script even when git fails", async () => {
    const fakeToken = "ghs_faketokenabcdefghijklmnopqrstuvwxyz_0";
    vi.doMock("../server/github-app", () => ({
      generateInstallationToken: vi.fn().mockResolvedValue(fakeToken),
    }));

    let capturedAskpassPath: string | undefined;
    mockExecFile([], (call) => {
      capturedAskpassPath = call.opts?.env?.GIT_ASKPASS;
      const err: Error & { stderr?: Buffer } = new Error("git exited 128");
      err.stderr = Buffer.from("fatal: boom");
      call.cb(err, { stdout: Buffer.from(""), stderr: err.stderr });
    });

    const { gitWithInstallationAuth } = await import("../server/git-auth");
    await expect(
      gitWithInstallationAuth(["clone", "x", "/tmp/x"], 12345),
    ).rejects.toThrow();

    expect(capturedAskpassPath).toBeTruthy();
    expect(existsSync(capturedAskpassPath!)).toBe(false);
  });

  // Issued-shape fixtures are SPLIT-ASSEMBLED — a contiguous token-shaped
  // literal in source trips the secret-scan sentinels (and reads as a real
  // credential to any scanner).
  // (a) ~390-char canonical-alphabet token carrying every punctuation byte
  //     of the vendor class (`.`, `-`, `_`, `~`, `+`, `/`, `=`).
  const ISSUED_390 =
    "ghs" + "_" + "x".repeat(20) + "._-~+/=" + "y9Z".repeat(120);
  // (b) ~520-char `ghs_<appid>_<jwt>`-shaped token, the post-rotation
  //     issued form (app-id segment, `_`, then header.payload.signature).
  const ISSUED_520 =
    "ghs" +
    "_" +
    "Iv1.8f61a04" +
    "_" +
    "eyJ" +
    "a".repeat(200) +
    "." +
    "eyJ" +
    "b".repeat(240) +
    "." +
    "S".repeat(56);

  test.each([
    ["floor boundary (36)", "ghs" + "_" + "a".repeat(36)],
    ["mid-length", "ghs" + "_" + "a".repeat(40)],
    ["retired 128 ceiling is now interior", "ghs" + "_" + "a".repeat(128)],
    ["beyond the retired ceiling", "ghs" + "_" + "a".repeat(600)],
    [
      "mixed canonical alphabet",
      "ghs" + "_" + "ABCDEF_0123456789-abcdefghij" + "z".repeat(10),
    ],
    ["~390-char issued shape (full canonical alphabet)", ISSUED_390],
    ["~520-char issued shape (ghs_<appid>_<jwt>)", ISSUED_520],
  ])(
    "permissive token validator accepts %s without warning",
    async (_label, tok) => {
      const warnSpy = mockLogger();
      vi.doMock("../server/github-app", () => ({
        generateInstallationToken: vi.fn().mockResolvedValue(tok),
      }));
      mockExecFile([]);

      const { gitWithInstallationAuth } = await import("../server/git-auth");
      await expect(
        gitWithInstallationAuth(["status"], 12345),
      ).resolves.toBeDefined();
      // The assertion is on the WARN, not resolution — warn-not-throw
      // resolves either way, so only the warn spy proves the format check
      // accepted the issued shape.
      expect(warnSpy).not.toHaveBeenCalled();
    },
  );

  test.each([
    "not-a-ghs-token",
    // Under the retired {30,128} bound's shortest accepted row — now below
    // the vendor {36,} floor, so it warns (and still resolves: warn-not-throw).
    "ghs" + "_" + "a".repeat(30),
    // One below the {36,} floor — pins the floor, not just "short".
    "ghs" + "_" + "a".repeat(35),
    // An out-of-alphabet byte pins the class in the negative direction —
    // the alphabet is not "any string ≥36".
    "ghs" + "_" + "a".repeat(35) + "!",
  ])(
    "token-format mismatch warns but does NOT throw: %s",
    async (tok) => {
      const warnSpy = mockLogger();
      vi.doMock("../server/github-app", () => ({
        generateInstallationToken: vi.fn().mockResolvedValue(tok),
      }));
      mockExecFile([]);

      const { gitWithInstallationAuth } = await import("../server/git-auth");
      await expect(
        gitWithInstallationAuth(["status"], 12345),
      ).resolves.toBeDefined();
      expect(warnSpy).toHaveBeenCalledWith(
        expect.objectContaining({ installationId: 12345 }),
        expect.stringContaining("does not match expected format"),
      );
    },
  );

  // #12668: a planted `insteadOf` or merge driver receives this token, so only a push may ask for more than a read.
  describe("the token it asks for", () => {
    const requested = async (args: string[]) => {
      const generateInstallationToken = vi.fn().mockResolvedValue("ghs_" + "a".repeat(40));
      vi.doMock("../server/github-app", () => ({ generateInstallationToken }));
      mockExecFile([]);
      const { gitWithInstallationAuth } = await import("../server/git-auth");
      await gitWithInstallationAuth(args, 12345);
      expect(generateInstallationToken).toHaveBeenCalledTimes(1);
      return generateInstallationToken.mock.calls[0];
    };

    test.each([
      ["clone", ["clone", "--depth", "1", "https://github.com/foo/bar", "/tmp/y"]],
      ["pull", ["pull", "--ff-only"]],
      ["fetch", ["fetch", "origin"]],
      ["ls-remote", ["ls-remote", "https://github.com/foo/bar"]],
      ["a verb nobody listed", ["submodule", "update"]],
      ["push that is not the verb", ["fetch", "push"]],
      ["no arguments", []],
    ])("%s: contents at read", async (_name, args) => {
      expect(await requested(args)).toEqual(["customer", 12345, { permissions: { contents: "read" } }]);
    });

    test("push: the installation's own permissions", async () => {
      const [kind, id, options] = await requested(["push", "https://github.com/foo/bar", "HEAD:refs/heads/x"]);
      expect([kind, id]).toEqual(["customer", 12345]);
      expect(options?.permissions).toBeUndefined();
    });
  });

  // #15006, S1: a fetch in a copy whose config the agent can write gets a token that opens one repository only.
  describe("a scope with the right to read", () => {
    const scope = { owner: "acme", repo: "site", permissions: { contents: "read" } };
    const setup = async (mint = vi.fn().mockResolvedValue("ghs_" + "a".repeat(40))) => {
      vi.doMock("../server/github-app", () => ({ generateInstallationToken: mint }));
      const calls: ExecFileMockArgs[] = [];
      mockExecFile(calls);
      const { gitWithInstallationAuth } = await import("../server/git-auth");
      return { mint, calls, run: gitWithInstallationAuth };
    };

    test.each(["fetch", "ls-remote"])("%s: read on this repository, checked in the reply, ends with the caller's signal", async (verb) => {
      const { mint, calls, run } = await setup();
      const { signal } = new AbortController();
      await run([verb, "https://github.com/acme/site"], 12345, { scope, signal, noLazyFetch: true });
      expect(mint.mock.calls).toEqual([
        ["customer", 12345, { permissions: { contents: "read" }, repositories: ["site"], expectRepository: "acme/site", signal }],
      ]);
      expect(calls[0].opts?.env?.GIT_NO_LAZY_FETCH).toBe("1");
      expect(calls[0].opts).not.toHaveProperty("scope");
      expect(calls[0].opts).not.toHaveProperty("noLazyFetch");
    });

    test("a reply for another repository: git does not start", async () => {
      const { calls, run } = await setup(vi.fn().mockRejectedValue(new Error("repository_mismatch")));
      await expect(run(["fetch", "https://github.com/acme/site"], 12345, { scope })).rejects.toThrow("repository_mismatch");
      expect(calls).toEqual([]);
    });
  });

  test("passes through cwd and timeout options", async () => {
    vi.doMock("../server/github-app", () => ({
      generateInstallationToken: vi
        .fn()
        .mockResolvedValue("ghs_" + "a".repeat(40)),
    }));

    const cwd = `/tmp/no-such-workspace-${randomUUID()}`;
    const capturedCalls: ExecFileMockArgs[] = [];
    mockExecFile(capturedCalls);

    const { gitWithInstallationAuth } = await import("../server/git-auth");
    await gitWithInstallationAuth(["status"], 12345, {
      cwd,
      timeout: 42_000,
    });

    expect(capturedCalls[0].opts).toMatchObject({
      cwd,
      timeout: 42_000,
    });
  });
});

describe("gitWithPrivateKeyAuth (git-data private-net SSH transport, #5274 Phase 2)", () => {
  const KEY =
    "-----BEGIN OPENSSH PRIVATE KEY-----\nc3ludGhldGljLXRlc3Qta2V5\n-----END OPENSSH PRIVATE KEY-----";

  test("delivers the key via GIT_SSH_COMMAND -i (NEVER argv) with the pinned host-key options; cleans up after", async () => {
    const capturedCalls: ExecFileMockArgs[] = [];
    let keyPathDuringCall = "";
    let keyModeDuringCall = 0;
    let keyContentDuringCall = "";
    // Inspect the on-disk key file WHILE git is "running" (before finally unlinks it).
    mockExecFile(capturedCalls, (call) => {
      const sshCmd = call.opts?.env?.GIT_SSH_COMMAND ?? "";
      const m = sshCmd.match(/ -i (\S+) /);
      if (m) {
        keyPathDuringCall = m[1];
        // Open ONCE and stat+read the same descriptor (not the path) — a
        // statSync(path)+readFileSync(path) pair is a CodeQL js/file-system-race
        // (TOCTOU) alert. Mirrors the $HOME askpass fd pattern above.
        const fd = openSync(keyPathDuringCall, "r");
        try {
          keyModeDuringCall = fstatSync(fd).mode & 0o777;
          keyContentDuringCall = readFileSync(fd, "utf8");
        } finally {
          closeSync(fd);
        }
      }
      call.cb(null, { stdout: Buffer.from("ok"), stderr: Buffer.from("") });
    });

    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    const out = await gitWithPrivateKeyAuth(
      ["push", STORE_URL, "--push-option=lease-gen=3"],
      KEY,
      makeEd25519Pin(),
      { cwd: "/tmp/ws", timeout: 60_000 },
    );
    expect(out.toString()).toBe("ok");

    const env = capturedCalls[0].opts?.env ?? ({} as NodeJS.ProcessEnv);
    const sshCommand = env.GIT_SSH_COMMAND ?? "";
    // Always pinned (#5914 deleted the unpinned fallback arm).
    expect(sshCommand).toMatch(/^ssh -i \S+ /);
    expect(sshCommand).toContain("IdentitiesOnly=yes");
    expect(sshCommand).not.toContain(TOFU_OPT);
    expect(sshCommand).toContain("HostKeyAlias=git-data");
    expect(sshCommand).toContain("UserKnownHostsFile=");
    expect(sshCommand).toContain("BatchMode=yes");
    // Prompt-free + no system/global gitconfig leak (mirror the askpass path).
    expect(env.GIT_TERMINAL_PROMPT).toBe("0");
    expect(env.GIT_CONFIG_NOSYSTEM).toBe("1");
    expect(env.GIT_CONFIG_GLOBAL).toBe(AGENT_GIT_GLOBAL_CONFIG);
    // HELPER_RESET is prepended.
    const keyBlock = hostGitInvocation([], { allowProtocol: "none" }).args;
    expect(capturedCalls[0].args.slice(keyBlock.length, keyBlock.length + 2)).toEqual(["-c", "credential.helper="]);

    // The key material is on disk 0600 during the call, with the real key bytes,
    // and is removed afterward.
    expect(keyModeDuringCall).toBe(0o600);
    expect(keyContentDuringCall).toContain("BEGIN OPENSSH PRIVATE KEY");
    expect(existsSync(keyPathDuringCall)).toBe(false); // cleaned up in finally

    // The key NEVER appears in argv (only via the env-referenced file).
    const argvJoined = capturedCalls[0].args.join(" ");
    expect(argvJoined).not.toContain("BEGIN OPENSSH PRIVATE KEY");
    expect(argvJoined).not.toContain(keyPathDuringCall);
  });

  describe("the address is fixed inside GIT_SSH_COMMAND (#15006, S2)", () => {
    const REPO = "/mnt/git-data/repositories/11111111-1111-4111-8111-111111111111.git";

    test.each([
      ["fetch", ["fetch", "--no-tags", STORE_URL, "+refs/a/*:refs/b/*"], "git-upload-pack"],
      ["ls-remote", ["ls-remote", STORE_URL, "refs/a/*"], "git-upload-pack"],
      ["push", ["push", "--push-option=lease-gen=3", STORE_URL, "HEAD:refs/a/b"], "git-receive-pack"],
    ])("%s: ends with the caller's host and repository, and drops what git appends", async (_v, args, program) => {
      const calls: ExecFileMockArgs[] = [];
      mockExecFile(calls, "success");
      const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
      await gitWithPrivateKeyAuth(args, KEY, makeEd25519Pin());
      expect(calls[0].opts?.env?.GIT_SSH_COMMAND?.endsWith(` git@10.0.1.20 "${program} '${REPO}'" #`)).toBe(true);
      expect(calls[0].opts?.env).not.toHaveProperty("GIT_NO_LAZY_FETCH");
    });

    test("noLazyFetch reaches git's environment and not execFile's options", async () => {
      const calls: ExecFileMockArgs[] = [];
      mockExecFile(calls, "success");
      const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
      await gitWithPrivateKeyAuth(["fetch", STORE_URL], KEY, makeEd25519Pin(), { noLazyFetch: true });
      expect(calls[0].opts?.env?.GIT_NO_LAZY_FETCH).toBe("1");
      expect(calls[0].opts).not.toHaveProperty("noLazyFetch");
    });

    test.each([
      ["no address", ["fetch", "origin", "+refs/a/*:refs/b/*"]],
      ["two addresses", ["fetch", STORE_URL, STORE_URL]],
      ["another scheme", ["fetch", "https://github.com/acme/x.git"]],
      ["another user", ["fetch", STORE_URL.replace("git@", "root@")]],
      ["a quote in the path", ["fetch", "ssh://git@10.0.1.20/a'b.git"]],
      ["a shell character in the path", ["fetch", "ssh://git@10.0.1.20/$(id).git"]],
      ["an option as the host", ["fetch", "ssh://git@-oProxyCommand=x/a.git"]],
      ["a verb it does not know", ["clone", STORE_URL]],
      ["an unallowed option before the verb", ["--git-dir=/tmp/x", "fetch", STORE_URL]],
    ])("%s: refused before anything is written or started", async (_v, args) => {
      const calls: ExecFileMockArgs[] = [];
      mockExecFile(calls, "success");
      const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
      await expect(gitWithPrivateKeyAuth(args, KEY, makeEd25519Pin())).rejects.toThrow(/exactly one store address|verb|args/);
      expect(calls).toEqual([]);
    });

    test("an allowed leading -c option before the verb still binds the store destination (#15006 + #15060)", async () => {
      const calls: ExecFileMockArgs[] = [];
      mockExecFile(calls, "success");
      const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
      await gitWithPrivateKeyAuth(["-c", "a.b=c", "fetch", STORE_URL], KEY, makeEd25519Pin());
      expect(calls[0].opts?.env?.GIT_SSH_COMMAND).toMatch(
        / git@10\.0\.1\.20 "git-upload-pack '\/mnt\/git-data\/repositories\/11111111-1111-4111-8111-111111111111\.git'" #$/,
      );
    });
  });

  test("cleans up the key file even when git fails, and does not leak key material in the throw", async () => {
    const capturedCalls: ExecFileMockArgs[] = [];
    let keyPathDuringCall = "";
    mockExecFile(capturedCalls, (call) => {
      const m = (call.opts?.env?.GIT_SSH_COMMAND ?? "").match(/ -i (\S+) /);
      if (m) keyPathDuringCall = m[1];
      call.cb(
        Object.assign(new Error("fatal: Permission denied (publickey)"), {
          code: 128,
        }),
        { stdout: Buffer.from(""), stderr: Buffer.from("publickey") },
      );
    });

    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    await expect(
      gitWithPrivateKeyAuth(["ls-remote", STORE_URL], KEY, makeEd25519Pin()),
    ).rejects.toThrow(/Permission denied|publickey/);
    expect(keyPathDuringCall).not.toBe("");
    expect(existsSync(keyPathDuringCall)).toBe(false); // finally still ran
  });
});

// Guard 1 (#15060): a push may carry a list of commits where the store's history ends. It becomes a 0600 file for that one
// git process, and nothing else may see it.
describe("gitWithPrivateKeyAuth: shallowBoundaries", () => {
  const KEY = `${PEM_BEGIN}\nc3ludGhldGljLXRlc3Qta2V5\n${PEM_END}`;
  const A = "a".repeat(40);
  const B = "b".repeat(40);
  const URL = "ssh://git@10.0.1.20/x.git";
  const PUSH = ["push", `--force-with-lease=refs/x:`, URL, `${A}:refs/x`, "--push-option=lease-gen=3"];
  const DELETE = ["push", `--force-with-lease=refs/x:${A}`, URL, ":refs/x"];
  let home = "";
  beforeEach(() => {
    home = mkdtempSync(join(tmpdir(), "git-auth-cut-"));
    vi.stubEnv("HOME", home);
  });
  afterEach(() => {
    vi.doUnmock("fs");
    vi.unstubAllEnvs();
    rmSync(home, { recursive: true, force: true });
  });
  const left = () => readdirSync(home).filter((f) => f.startsWith(".git-transport-"));

  type Seen = { file: string | undefined; body: string; mode: number; args: string[]; env: NodeJS.ProcessEnv; opts: object };
  /** Runs one call, reads the file while git is "running", and answers what git saw. */
  async function call(args: string[], opts: Record<string, unknown>, fail?: Error): Promise<Seen> {
    const seen: Seen[] = [];
    vi.resetModules(); // a second call in one row needs its own child_process mock
    mockExecFile([], (c) => {
      const env = c.opts?.env ?? ({} as NodeJS.ProcessEnv);
      const file = env.GIT_SHALLOW_FILE;
      let body = "";
      let mode = 0;
      if (file !== undefined) {
        const fd = openSync(file, "r");
        try {
          mode = fstatSync(fd).mode & 0o777;
          body = readFileSync(fd, "utf8");
        } finally {
          closeSync(fd);
        }
      }
      seen.push({ file, body, mode, args: c.args, env, opts: c.opts ?? {} });
      c.cb(fail ?? null, { stdout: Buffer.from(""), stderr: Buffer.from("") });
    });
    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    const out = gitWithPrivateKeyAuth(args, KEY, makeEd25519Pin(), { cwd: "/tmp/ws", ...opts });
    await (fail ? expect(out).rejects.toBe(fail) : out);
    expect(left()).toEqual([]); // nothing stays, whatever git answered
    return seen[0];
  }

  test("writes the ids once each to a 0600 file, hands git its path, and removes it", async () => {
    const s = await call(PUSH, { shallowBoundaries: [A, B, A], timeout: 60_000 });
    expect(s.file).toMatch(/\/\.git-transport-[0-9a-f-]+\.shallow$/);
    expect(s.body).toBe(`${A}\n${B}\n`);
    expect(s.mode).toBe(0o600);
    expect(s.opts).not.toHaveProperty("shallowBoundaries"); // never reaches execFile
    expect(s.args.join(" ")).not.toContain(s.file!);
  });

  test("the file is gone after a refused push and after a timeout", async () => {
    await call(PUSH, { shallowBoundaries: [A] }, Object.assign(new Error("remote rejected"), { code: 1 }));
    await call(PUSH, { shallowBoundaries: [A] }, Object.assign(new Error("timeout"), { code: null, killed: true, signal: "SIGTERM" }));
  });

  test.each([1, 2, 3])("write number %i fails: no file of this call stays and git never runs", async (nth) => {
    const calls: ExecFileMockArgs[] = [];
    mockExecFile(calls);
    let n = 0;
    vi.doMock("fs", async (importOriginal) => {
      const actual = await importOriginal<typeof import("fs")>();
      const writeFileSync = (...a: Parameters<typeof actual.writeFileSync>) => {
        actual.writeFileSync(...a); // the bytes may be there already when a write fails (ENOSPC)
        if (String(a[0]).includes(".git-transport-") && ++n === nth) throw Object.assign(new Error("ENOSPC"), { code: "ENOSPC" });
      };
      return { ...actual, default: { ...actual, writeFileSync }, writeFileSync };
    });
    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    await expect(
      gitWithPrivateKeyAuth(PUSH, KEY, makeEd25519Pin(), { cwd: "/tmp/ws", shallowBoundaries: [A] }),
    ).rejects.toThrow("ENOSPC");
    expect(n).toBe(nth);
    expect(calls).toEqual([]);
    expect(left()).toEqual([]);
  });

  test("an empty list is an empty file, and only a push of nothing but deletes may carry one", async () => {
    const s = await call(DELETE, { shallowBoundaries: [] });
    expect(s.file).toBeDefined();
    expect(s.body).toBe("");
    const withDashDash = await call(["push", URL, "--", ":refs/x"], { shallowBoundaries: [] });
    expect(withDashDash.file).toBeDefined();
    expect(withDashDash.body).toBe("");
    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    for (const args of [
      PUSH,
      [...DELETE, `${A}:refs/y`],
      ["push", URL],
      ["push"],
      ["push", "--tags", URL, ":refs/x"],
      ["push", "--follow-tags", URL, ":refs/x"],
      ["push", "--all", URL, ":refs/x"],
      ["push", "-o", "k=v", URL, ":refs/x"],
      ["push", URL, "--", "-branch"],
      ["push", URL, ":"],
    ]) {
      await expect(
        gitWithPrivateKeyAuth(args, KEY, makeEd25519Pin(), { cwd: "/tmp/ws", shallowBoundaries: [] }),
        args.join(" "),
      ).rejects.toThrow(/empty list/);
    }
    expect(left()).toEqual([]);
  });

  test("anything but full commit ids is refused, and so is every verb but push and a call without a cwd (before writing the key)", async () => {
    const calls: ExecFileMockArgs[] = [];
    mockExecFile(calls);
    let writes = 0;
    vi.doMock("fs", async (importOriginal) => {
      const actual = await importOriginal<typeof import("fs")>();
      const writeFileSync = (...a: Parameters<typeof actual.writeFileSync>) => {
        if (String(a[0]).includes(".git-transport-")) writes++;
        return actual.writeFileSync(...a);
      };
      return { ...actual, default: { ...actual, writeFileSync }, writeFileSync };
    });
    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    for (const bad of ["abc", `${A}\n${B}`, A.toUpperCase(), "", `${A} `]) {
      await expect(
        gitWithPrivateKeyAuth(PUSH, KEY, makeEd25519Pin(), { cwd: "/tmp/ws", shallowBoundaries: [A, bad] }),
        JSON.stringify(bad),
      ).rejects.toThrow(/commit id/);
    }
    // Sparse array holes must not slip past validation as "undefined\n".
    const sparse = new Array<string>(2);
    sparse[0] = A;
    await expect(
      gitWithPrivateKeyAuth(PUSH, KEY, makeEd25519Pin(), { cwd: "/tmp/ws", shallowBoundaries: sparse }),
    ).rejects.toThrow(/commit id/);
    // Non-empty shallowBoundaries still rejects ref-widening and separate-value push flags.
    for (const badPush of [
      ["push", "--tags", URL, `${A}:refs/x`],
      ["push", "--follow-tags", URL, `${A}:refs/x`],
      ["push", "--all", URL, `${A}:refs/x`],
      ["push", "-o", "k=v", URL, `${A}:refs/x`],
    ]) {
      await expect(
        gitWithPrivateKeyAuth(badPush, KEY, makeEd25519Pin(), { cwd: "/tmp/ws", shallowBoundaries: [A] }),
        badPush.join(" "),
      ).rejects.toThrow(/safe store push flags/);
    }
    await expect(
      gitWithPrivateKeyAuth(["push", URL, `${A}:refs/x\u0000`], KEY, makeEd25519Pin(), { cwd: "/tmp/ws", shallowBoundaries: [A] }),
    ).rejects.toThrow(/invalid git argument/);
    for (const verb of ["fetch", "ls-remote"]) {
      await expect(
        gitWithPrivateKeyAuth([verb, URL], KEY, makeEd25519Pin(), { cwd: "/tmp/ws", shallowBoundaries: [A] }),
        verb,
      ).rejects.toThrow(/extra-env/);
    }
    await expect(gitWithPrivateKeyAuth(PUSH, KEY, makeEd25519Pin(), { shallowBoundaries: [A] })).rejects.toThrow(/extra-env/);
    expect(writes).toBe(0);
    expect(calls).toEqual([]);
    expect(left()).toEqual([]);
  });

  test("without boundaries the child's environment has the keys it always had", async () => {
    const s = await call(PUSH, { timeout: 60_000 });
    const expected = hostGitInvocation(["push"], {
      cwd: "/tmp/ws",
      allowProtocol: "ssh",
      extraEnv: { GIT_SSH_COMMAND: "x", GIT_TERMINAL_PROMPT: "0", GIT_TERMINAL_PROGRESS: "0" },
    });
    expect(Object.keys(s.env).sort()).toEqual(Object.keys(expected.env).sort());
    expect(Object.keys(s.opts).sort()).toEqual(["cwd", "env", "maxBuffer", "timeout"]);
  });

  test("the workspace's push settings are overridden on a push (including after leading -c pairs), and a fetch carries none of them", async () => {
    const own = (args: string[]) => args.slice(hostGitInvocation([], { allowProtocol: "none" }).args.length);
    const settings = ["-c", "push.recurseSubmodules=no", "-c", "push.followTags=false", "-c", "push.gpgSign=false"];
    expect(own((await call(PUSH, {})).args)).toEqual(["-c", "credential.helper=", ...settings, ...PUSH]);
    const prefixed = await call(["-c", "a.b=1", ...PUSH], { shallowBoundaries: [A] });
    expect(own(prefixed.args)).toEqual(["-c", "credential.helper=", "-c", "a.b=1", ...settings, ...PUSH]);
    expect(prefixed.file).toBeDefined();
    expect(own((await call(["fetch", URL], {})).args)).toEqual(["-c", "credential.helper=", "fetch", URL]);
  });
});

describe("sshWithPrivateKeyAuth (git-data provision forced-command, #5817)", () => {
  const KEY =
    "-----BEGIN OPENSSH PRIVATE KEY-----\nc3ludGhldGljLXByb3Zpc2lvbg==\n-----END OPENSSH PRIVATE KEY-----";

  test("invokes ssh with -i keyfile (0600, real bytes, cleaned up), pinned host-key opts, and the workspace_id as the sole opaque remote arg", async () => {
    const capturedCalls: ExecFileMockArgs[] = [];
    let keyPathDuringCall = "";
    let keyModeDuringCall = 0;
    let keyContentDuringCall = "";
    mockExecFile(capturedCalls, (call) => {
      const iIdx = call.args.indexOf("-i");
      if (iIdx >= 0) {
        keyPathDuringCall = call.args[iIdx + 1];
        const fd = openSync(keyPathDuringCall, "r");
        try {
          keyModeDuringCall = fstatSync(fd).mode & 0o777;
          keyContentDuringCall = readFileSync(fd, "utf8");
        } finally {
          closeSync(fd);
        }
      }
      call.cb(null, { stdout: Buffer.from("ok"), stderr: Buffer.from("") });
    });

    const { sshWithPrivateKeyAuth } = await import("../server/git-auth");
    const out = await sshWithPrivateKeyAuth("10.0.1.20", "ws-uuid-123", KEY, makeEd25519Pin(), {
      timeout: 30_000,
    });
    expect(out.toString()).toBe("ok");

    const args = capturedCalls[0].args;
    expect(capturedCalls[0].cmd).toBe("ssh");
    // Pinned / batch options (#5914: no unpinned arm remains).
    expect(args).toContain("IdentitiesOnly=yes");
    expect(args).not.toContain(TOFU_OPT);
    expect(args).toContain("HostKeyAlias=git-data");
    expect(args.some((a) => a.startsWith("UserKnownHostsFile="))).toBe(true);
    expect(args).toContain("BatchMode=yes");
    // The destination + the SINGLE opaque remote arg (→ SSH_ORIGINAL_COMMAND).
    expect(args).toContain("git@10.0.1.20");
    expect(args[args.length - 1]).toBe("ws-uuid-123");

    // Key material on disk 0600 during the call; never in argv; removed after.
    expect(keyModeDuringCall).toBe(0o600);
    expect(keyContentDuringCall).toContain("BEGIN OPENSSH PRIVATE KEY");
    expect(existsSync(keyPathDuringCall)).toBe(false);
    expect(args.join(" ")).not.toContain("BEGIN OPENSSH PRIVATE KEY");
  });

  test("cleans up the key file even when ssh fails", async () => {
    const capturedCalls: ExecFileMockArgs[] = [];
    let keyPathDuringCall = "";
    mockExecFile(capturedCalls, (call) => {
      const iIdx = call.args.indexOf("-i");
      if (iIdx >= 0) keyPathDuringCall = call.args[iIdx + 1];
      call.cb(
        Object.assign(new Error("ssh: connect to host failed"), { code: 255 }),
        { stdout: Buffer.from(""), stderr: Buffer.from("") },
      );
    });

    const { sshWithPrivateKeyAuth } = await import("../server/git-auth");
    await expect(
      sshWithPrivateKeyAuth("10.0.1.20", "ws-uuid-123", KEY, makeEd25519Pin()),
    ).rejects.toThrow(/connect to host failed/);
    expect(keyPathDuringCall).not.toBe("");
    expect(existsSync(keyPathDuringCall)).toBe(false);
  });
});

// ---------------------------------------------------------------------------------
// #7226 / #5914 Guard 5 — the app transport is ALWAYS pinned; no pin, no dial.
//
// known_hosts is read INSIDE the mocked execFile: the helper unlinks it in `finally`,
// so reading it afterwards proves nothing (and would pass with any content).
// ---------------------------------------------------------------------------------
describe("git-data host-key pinning (Guard 5, #7226)", () => {
  const KEY =
    "-----BEGIN OPENSSH PRIVATE KEY-----\nc3ludGhldGljLXBpbm5pbmc=\n-----END OPENSSH PRIVATE KEY-----";

  const PINNED_OPTS = [
    "StrictHostKeyChecking=yes",
    "HostKeyAlias=git-data",
    "HostKeyAlgorithms=ssh-ed25519",
    "UpdateHostKeys=no",
    "GlobalKnownHostsFile=/dev/null",
    "BatchMode=yes",
    "IdentitiesOnly=yes",
  ];

  function readKnownHosts(path: string): { content: string; mode: number } {
    const fd = openSync(path, "r");
    try {
      return { mode: fstatSync(fd).mode & 0o777, content: readFileSync(fd, "utf8") };
    } finally {
      closeSync(fd);
    }
  }

  test("sshWithPrivateKeyAuth: pinned argv + known_hosts is exactly `git-data <pin>\\n` (0600) during the call", async () => {
    const pin = makeEd25519Pin();
    const capturedCalls: ExecFileMockArgs[] = [];
    let kh = { content: "", mode: 0 };
    let khPath = "";
    mockExecFile(capturedCalls, (call) => {
      const opt = call.args.find((a) => a.startsWith("UserKnownHostsFile="));
      khPath = opt ? opt.slice("UserKnownHostsFile=".length) : "";
      kh = readKnownHosts(khPath);
      call.cb(null, { stdout: Buffer.from("ok"), stderr: Buffer.from("") });
    });

    const { sshWithPrivateKeyAuth } = await import("../server/git-auth");
    await sshWithPrivateKeyAuth("10.0.1.20", "ws-uuid-123", KEY, pin, { timeout: 30_000 });

    const args = capturedCalls[0].args;
    expect(kh.content).toBe(`git-data ${pin}\n`);
    expect(kh.mode).toBe(0o600);
    // -F /dev/null: no user/system ssh_config can add a trust source or reroute.
    const fIdx = args.indexOf("-F");
    expect(fIdx).toBeGreaterThanOrEqual(0);
    expect(args[fIdx + 1]).toBe("/dev/null");
    for (const o of PINNED_OPTS) expect(args).toContain(o);
    expect(args).not.toContain(TOFU_OPT);
    expect(args.some((a) => /UserKnownHostsFile=\/dev\/null/.test(a))).toBe(false);
    // Options precede the destination; the opaque arg stays last.
    // LogLevel=ERROR would hide ssh's "no matching host key type found" (reason=alg).
    expect(args.some((a) => /^LogLevel=/i.test(a))).toBe(false);
    expect(args.indexOf("git@10.0.1.20")).toBeGreaterThan(
      args.indexOf("GlobalKnownHostsFile=/dev/null"),
    );
    expect(args[args.length - 1]).toBe("ws-uuid-123");
    expect(existsSync(khPath)).toBe(false); // cleaned up
  });

  test("gitWithPrivateKeyAuth: the SAME pinned arm (mutation 3 — pinned in one helper only is RED)", async () => {
    const pin = makeEd25519Pin();
    const capturedCalls: ExecFileMockArgs[] = [];
    let kh = { content: "", mode: 0 };
    let khPath = "";
    mockExecFile(capturedCalls, (call) => {
      const sshCmd = call.opts?.env?.GIT_SSH_COMMAND ?? "";
      const m = sshCmd.match(/UserKnownHostsFile=(\S+)/);
      khPath = m ? m[1] : "";
      kh = readKnownHosts(khPath);
      call.cb(null, { stdout: Buffer.from("ok"), stderr: Buffer.from("") });
    });

    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    await gitWithPrivateKeyAuth(["fetch", "ssh://git@10.0.1.20/repositories/x.git"], KEY, pin);

    const sshCommand = capturedCalls[0].opts?.env?.GIT_SSH_COMMAND ?? "";
    expect(kh.content).toBe(`git-data ${pin}\n`);
    expect(kh.mode).toBe(0o600);
    expect(sshCommand).toMatch(/(^| )-F \/dev\/null( |$)/);
    for (const o of PINNED_OPTS) expect(sshCommand).toContain(o);
    expect(sshCommand).not.toContain(TOFU_OPT);
    // The pin itself never rides the command line — only the file.
    expect(sshCommand).not.toContain(pin.split(" ")[1]);
    expect(existsSync(khPath)).toBe(false);
  });

  test("known_hosts is keyed by the alias, never by the address (mutation 4)", async () => {
    const pin = makeEd25519Pin();
    const capturedCalls: ExecFileMockArgs[] = [];
    let content = "";
    mockExecFile(capturedCalls, (call) => {
      const opt = call.args.find((a) => a.startsWith("UserKnownHostsFile="))!;
      content = readKnownHosts(opt.slice("UserKnownHostsFile=".length)).content;
      call.cb(null, { stdout: Buffer.from(""), stderr: Buffer.from("") });
    });
    const { sshWithPrivateKeyAuth } = await import("../server/git-auth");
    await sshWithPrivateKeyAuth("10.0.1.20", "ws", KEY, pin);
    expect(content.startsWith("git-data ")).toBe(true);
    expect(content).not.toContain("10.0.1.20");
  });

  // #5914 runtime guard: types stop a TypeScript caller; this stops a JS or `as any` caller.
  // Matched on the guard's EXACT text, so a refusal from anywhere else cannot stand in for it.
  const GUARD_TEXT = /refusing to dial without a valid host-key pin/;
  const NON_PINS: Array<[string, () => unknown]> = [
    ["null", () => null],
    ["undefined", () => undefined],
    ["123", () => 123],
    ["empty", () => ""],
    ["whitespace-only", () => "   "],
    // A String object passes nothing: only a primitive string is a pin.
    ["new String(valid pin)", () => new String(makeEd25519Pin())],
    // The case the `typeof` clause exists for: an object whose FIRST toString() is a valid pin
    // (read by the regex) and whose SECOND injects a line (read by the known_hosts template).
    [
      "an object whose toString changes between reads",
      () => {
        const pin = makeEd25519Pin();
        let n = 0;
        return { toString: () => (n++ === 0 ? pin : `${pin}\n@cert-authority * ssh-ed25519 AAAA`) };
      },
    ],
    // Every shape the resolver refuses, from the ONE shared table: the guard must be exactly as strict.
    ...BAD_PIN_SHAPES.map(([n, mk]): [string, () => unknown] => [n, () => mk(makeEd25519Pin())]),
  ];

  test.each(NON_PINS)("sshWithPrivateKeyAuth refuses a %s pin with the guard's text before any exec", async (_n, mk) => {
    const capturedCalls: ExecFileMockArgs[] = [];
    mockExecFile(capturedCalls);
    const { sshWithPrivateKeyAuth } = await import("../server/git-auth");
    await expect(
      sshWithPrivateKeyAuth("10.0.1.20", "ws", KEY, mk() as unknown as string),
    ).rejects.toThrow(GUARD_TEXT);
    expect(capturedCalls).toHaveLength(0);
  });

  test.each(NON_PINS)("gitWithPrivateKeyAuth refuses a %s pin with the guard's text before any exec", async (_n, mk) => {
    const capturedCalls: ExecFileMockArgs[] = [];
    mockExecFile(capturedCalls);
    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    await expect(
      gitWithPrivateKeyAuth(["fetch", "x"], KEY, mk() as unknown as string),
    ).rejects.toThrow(GUARD_TEXT);
    expect(capturedCalls).toHaveLength(0);
  });

  test("a pin carrying a newline is refused before any exec (known_hosts line injection)", async () => {
    const pin = makeEd25519Pin();
    const capturedCalls: ExecFileMockArgs[] = [];
    mockExecFile(capturedCalls);
    const { sshWithPrivateKeyAuth, gitWithPrivateKeyAuth } = await import("../server/git-auth");
    const evil = `${pin}\n@cert-authority * ssh-ed25519 AAAA`;
    await expect(sshWithPrivateKeyAuth("10.0.1.20", "ws", KEY, evil)).rejects.toThrow(GUARD_TEXT);
    await expect(gitWithPrivateKeyAuth(["fetch", "x"], KEY, evil)).rejects.toThrow(GUARD_TEXT);
    expect(capturedCalls).toHaveLength(0);
  });

});

// ---------------------------------------------------------------------------------
// #7226 review (tdr P2) — option PRESENCE is not option EFFECT. ssh keeps the FIRST
// value it sees for an option, so a host-key-checking override prepended ahead of
// the pinned block would pass every `toContain` above while ssh runs unpinned. These
// tests bind the value ssh actually RESOLVES (`ssh -G`) for both helpers' real argv.
// ---------------------------------------------------------------------------------
describe("git-data pinned argv — what ssh resolves (ssh -G)", () => {
  const KEY =
    "-----BEGIN OPENSSH PRIVATE KEY-----\nc3ludGhldGljLXBpbm5pbmc=\n-----END OPENSSH PRIVATE KEY-----";
  const DEST = "git@10.0.1.20";
  // Every host-key trust option the pinned arm sets — each must be set EXACTLY once.
  const TRUST_KEYS = [
    "StrictHostKeyChecking",
    "HostKeyAlias",
    "UserKnownHostsFile",
    "GlobalKnownHostsFile",
    "HostKeyAlgorithms",
    "UpdateHostKeys",
    "KexAlgorithms",
  ];

  let sshAvailable = false;
  try {
    realExecFileSync("ssh", ["-V"], { stdio: "ignore" });
    sshAvailable = true;
  } catch {
    sshAvailable = false;
  }

  /** The ssh option argv (everything before the destination) of each helper. */
  async function captureOpts(): Promise<{ helper: string; opts: string[] }[]> {
    const pin = makeEd25519Pin();
    const out: { helper: string; opts: string[] }[] = [];

    const sshCalls: ExecFileMockArgs[] = [];
    mockExecFile(sshCalls);
    const { sshWithPrivateKeyAuth } = await import("../server/git-auth");
    await sshWithPrivateKeyAuth("10.0.1.20", "ws-uuid-123", KEY, pin);
    const a = sshCalls[0].args;
    out.push({ helper: "sshWithPrivateKeyAuth", opts: a.slice(0, a.indexOf(DEST)) });

    vi.resetModules();
    vi.doUnmock("child_process");
    const gitCalls: ExecFileMockArgs[] = [];
    mockExecFile(gitCalls);
    const { gitWithPrivateKeyAuth } = await import("../server/git-auth");
    await gitWithPrivateKeyAuth(["fetch", `ssh://${DEST}/repositories/x.git`], KEY, pin);
    const cmd = (gitCalls[0].opts?.env?.GIT_SSH_COMMAND ?? "").split(" ");
    expect(cmd[0]).toBe("ssh");
    out.push({ helper: "gitWithPrivateKeyAuth", opts: cmd.slice(1) });
    return out;
  }

  function optionValues(opts: string[], key: string): string[] {
    const vals: string[] = [];
    for (let i = 0; i < opts.length - 1; i++) {
      if (opts[i] !== "-o") continue;
      const [k, ...rest] = opts[i + 1].split("=");
      if (k.toLowerCase() === key.toLowerCase()) vals.push(rest.join("="));
    }
    return vals;
  }

  test("each host-key trust option (and -F) appears EXACTLY once in both helpers' argv", async () => {
    for (const { helper, opts } of await captureOpts()) {
      for (const k of TRUST_KEYS) {
        expect(optionValues(opts, k), `${helper}: ${k}`).toHaveLength(1);
      }
      expect(opts.filter((o) => o === "-F"), `${helper}: -F`).toHaveLength(1);
    }
  });

  test.skipIf(!sshAvailable)(
    "ssh -G resolves the pinned trust values for both helpers",
    async () => {
      for (const { helper, opts } of await captureOpts()) {
        const kh = optionValues(opts, "UserKnownHostsFile")[0];
        expect(kh, helper).toMatch(/\.known_hosts$/);
        const resolved = realExecFileSync("ssh", ["-G", ...opts, DEST], {
          encoding: "utf8",
          stdio: ["ignore", "pipe", "ignore"],
        });
        const get = (k: string) =>
          resolved
            .split("\n")
            .find((l) => l.startsWith(`${k} `))
            ?.slice(k.length + 1);
        expect(get("stricthostkeychecking"), helper).toBe("true");
        expect(get("hostkeyalias"), helper).toBe("git-data");
        expect(get("userknownhostsfile"), helper).toBe(kh);
        expect(get("globalknownhostsfile"), helper).toBe("/dev/null");
        expect(get("hostkeyalgorithms"), helper).toBe("ssh-ed25519");
        expect(get("updatehostkeys"), helper).toBe("false");
        const kex = optionValues(opts, "KexAlgorithms")[0];
        expect(get("kexalgorithms"), helper).toBe(kex);
        expect(kex, helper).toMatch(
          /^(mlkem768x25519-sha256|sntrup761x25519-sha512(@openssh\.com)?),/,
        );
        expect(kex.split(","), helper).toContain("curve25519-sha256");
      }
    },
  );
});

describe("git-data hybrid-PQ SSH KexAlgorithms capability resolution (#13771)", () => {
  const KEY =
    "-----BEGIN OPENSSH PRIVATE KEY-----\nc3ludGhldGljLWtleC10ZXN0\n-----END OPENSSH PRIVATE KEY-----";
  const FALLBACK_KEX =
    "sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org";
  const OPENSSH_10_EXPECTED_KEX =
    "mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org";
  const OPENSSH_10_Q_KEX = [
    "sntrup761x25519-sha512",
    "sntrup761x25519-sha512@openssh.com",
    "mlkem768x25519-sha256",
    "curve25519-sha256",
    "curve25519-sha256@libssh.org",
    "ecdh-sha2-nistp256",
  ].join("\n");
  const OPENSSH_9_6_Q_KEX = [
    "sntrup761x25519-sha512@openssh.com",
    "curve25519-sha256",
    "curve25519-sha256@libssh.org",
    "ecdh-sha2-nistp256",
  ].join("\n");
  const CLASSICAL_ONLY_Q_KEX = [
    "curve25519-sha256",
    "curve25519-sha256@libssh.org",
    "ecdh-sha2-nistp256",
  ].join("\n");
  const ZERO_OVERLAP_Q_KEX = ["diffie-hellman-group14-sha256"].join("\n");

  function extractKexOption(which: "git" | "ssh", call: ExecFileMockArgs): string | undefined {
    const tokens =
      which === "git"
        ? (call.opts?.env?.GIT_SSH_COMMAND ?? "").split(" ")
        : call.args;
    const match = tokens.find((t) => t.startsWith("KexAlgorithms="));
    return match?.slice("KexAlgorithms=".length);
  }

  async function dialHelper(
    which: "git" | "ssh",
    mod: typeof import("../server/git-auth"),
    pin: string,
  ): Promise<void> {
    if (which === "git") {
      // Art. 20 DSAR export / replication transport path
      await mod.gitWithPrivateKeyAuth(["fetch", "ssh://git@10.0.1.20/repositories/x.git"], KEY, pin);
    } else {
      // Art. 17 erasure / provisioning transport path
      await mod.sshWithPrivateKeyAuth("10.0.1.20", "ws-uuid-123", KEY, pin);
    }
  }

  test.each(["ssh", "git"] as const)(
    "%s helper: OpenSSH 10.0p2 places mlkem768x25519-sha256 first without fallback alert",
    async (which) => {
      const capturedCalls: ExecFileMockArgs[] = [];
      const execFileSyncMock = vi.fn().mockReturnValue(`${OPENSSH_10_Q_KEX}\n`);
      const reportSpy = mockObservability();
      const logSpies = mockLoggerSpies();
      mockExecFile(capturedCalls, "success", execFileSyncMock);

      const mod = await import("../server/git-auth");
      await dialHelper(which, mod, makeEd25519Pin());

      expect(execFileSyncMock).toHaveBeenCalledWith(
        "ssh",
        ["-Q", "kex"],
        expect.objectContaining({
          encoding: "utf8",
          timeout: 1_500,
          stdio: ["ignore", "pipe", "ignore"],
        }),
      );
      expect(extractKexOption(which, capturedCalls[0])).toBe(
        OPENSSH_10_EXPECTED_KEX,
      );
      expect(reportSpy).not.toHaveBeenCalled();
      expect(logSpies.info).toHaveBeenCalledTimes(1);
      expect(logSpies.info).toHaveBeenCalledWith(
        { kexHead: "mlkem768x25519-sha256", kexCount: 5 },
        "Resolved git-data SSH KexAlgorithms",
      );
    },
  );

  test.each(["ssh", "git"] as const)(
    "%s helper: OpenSSH 9.6p1 places sntrup761x25519-sha512@openssh.com first and omits mlkem768x25519-sha256",
    async (which) => {
      const capturedCalls: ExecFileMockArgs[] = [];
      const execFileSyncMock = vi.fn().mockReturnValue(`${OPENSSH_9_6_Q_KEX}\r\n`);
      const reportSpy = mockObservability();
      mockExecFile(capturedCalls, "success", execFileSyncMock);

      const mod = await import("../server/git-auth");
      await dialHelper(which, mod, makeEd25519Pin());

      const kex = extractKexOption(which, capturedCalls[0]);
      expect(kex).toBe(FALLBACK_KEX);
      expect(kex).not.toContain("mlkem768x25519-sha256");
      expect(reportSpy).not.toHaveBeenCalled();
    },
  );

  test.each(["ssh", "git"] as const)(
    "%s helper: execFileSync throwing falls back to FALLBACK_SSH_KEX_ALGORITHMS and reports probe_threw as plain object",
    async (which) => {
      const capturedCalls: ExecFileMockArgs[] = [];
      const probeErr = Object.assign(new Error("spawnSync ssh ENOENT"), {
        code: "ENOENT",
      });
      const execFileSyncMock = vi.fn().mockImplementation(() => {
        throw probeErr;
      });
      const reportSpy = mockObservability();
      const logSpies = mockLoggerSpies();
      mockExecFile(capturedCalls, "success", execFileSyncMock);

      const mod = await import("../server/git-auth");
      await dialHelper(which, mod, makeEd25519Pin());

      expect(extractKexOption(which, capturedCalls[0])).toBe(FALLBACK_KEX);
      expect(reportSpy).toHaveBeenCalledTimes(1);
      const firstArg = reportSpy.mock.calls[0]?.[0];
      expect(firstArg).not.toBeInstanceOf(Error);
      expect(firstArg).toMatchObject({
        name: "Error",
        message: "spawnSync ssh ENOENT",
        code: "ENOENT",
      });
      expect(reportSpy).toHaveBeenCalledWith(
        firstArg,
        expect.objectContaining({
          feature: "git-auth",
          op: "ssh_kex_capability_probe",
          tags: { reason: "probe_threw" },
          extra: { reason: "probe_threw" },
        }),
      );
      expect(logSpies.error).not.toHaveBeenCalled();
    },
  );

  test.each(["ssh", "git"] as const)(
    "%s helper: classical-only ssh -Q kex degrades to supported classical Curve25519 KEX and reports no_hybrid_pq",
    async (which) => {
      const capturedCalls: ExecFileMockArgs[] = [];
      const execFileSyncMock = vi.fn().mockReturnValue(`${CLASSICAL_ONLY_Q_KEX}\n`);
      const reportSpy = mockObservability();
      mockExecFile(capturedCalls, "success", execFileSyncMock);

      const mod = await import("../server/git-auth");
      await dialHelper(which, mod, makeEd25519Pin());

      expect(extractKexOption(which, capturedCalls[0])).toBe(
        "curve25519-sha256,curve25519-sha256@libssh.org",
      );
      expect(reportSpy).toHaveBeenCalledTimes(1);
      expect(reportSpy).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "git-auth",
          op: "ssh_kex_capability_probe",
          tags: { reason: "no_hybrid_pq" },
          extra: { reason: "no_hybrid_pq" },
        }),
      );
    },
  );

  test.each(["ssh", "git"] as const)(
    "%s helper: zero-overlap ssh -Q kex falls back to FALLBACK_SSH_KEX_ALGORITHMS and reports no_hybrid_pq",
    async (which) => {
      const capturedCalls: ExecFileMockArgs[] = [];
      const execFileSyncMock = vi.fn().mockReturnValue(`${ZERO_OVERLAP_Q_KEX}\n`);
      const reportSpy = mockObservability();
      mockExecFile(capturedCalls, "success", execFileSyncMock);

      const mod = await import("../server/git-auth");
      await dialHelper(which, mod, makeEd25519Pin());

      expect(extractKexOption(which, capturedCalls[0])).toBe(FALLBACK_KEX);
      expect(reportSpy).toHaveBeenCalledTimes(1);
      expect(reportSpy).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "git-auth",
          op: "ssh_kex_capability_probe",
          tags: { reason: "no_hybrid_pq" },
          extra: { reason: "no_hybrid_pq" },
        }),
      );
    },
  );

  test.each([
    ["git", "empty string", ""],
    ["ssh", "whitespace-only string", "  \r\n\t\n"],
    ["git", "non-string stdout", Buffer.from("mlkem768x25519-sha256\n")],
    ["ssh", "undefined stdout", undefined],
  ] as const)(
    "%s helper: %s from ssh -Q kex falls back and reports empty_output",
    async (which, _label, rawOut) => {
      const capturedCalls: ExecFileMockArgs[] = [];
      const execFileSyncMock = vi.fn().mockReturnValue(rawOut);
      const reportSpy = mockObservability();
      mockExecFile(capturedCalls, "success", execFileSyncMock);

      const mod = await import("../server/git-auth");
      await dialHelper(which, mod, makeEd25519Pin());

      expect(extractKexOption(which, capturedCalls[0])).toBe(FALLBACK_KEX);
      expect(reportSpy).toHaveBeenCalledTimes(1);
      expect(reportSpy).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "git-auth",
          op: "ssh_kex_capability_probe",
          tags: { reason: "empty_output" },
          extra: { reason: "empty_output" },
        }),
      );
    },
  );

  test("caches resolved KexAlgorithms across consecutive dials in one module instance", async () => {
    const capturedCalls: ExecFileMockArgs[] = [];
    const execFileSyncMock = vi.fn().mockReturnValue(`${OPENSSH_10_Q_KEX}\n`);
    const reportSpy = mockObservability();
    const logSpies = mockLoggerSpies();
    mockExecFile(capturedCalls, "success", execFileSyncMock);

    const mod = await import("../server/git-auth");
    const pin = makeEd25519Pin();
    await dialHelper("ssh", mod, pin);
    await dialHelper("git", mod, pin);

    expect(execFileSyncMock).toHaveBeenCalledTimes(1);
    expect(extractKexOption("ssh", capturedCalls[0])).toBe(OPENSSH_10_EXPECTED_KEX);
    expect(extractKexOption("git", capturedCalls[1])).toBe(OPENSSH_10_EXPECTED_KEX);
    expect(reportSpy).not.toHaveBeenCalled();
    expect(logSpies.info).toHaveBeenCalledTimes(1);
  });

  test("caches fallback result across consecutive dials so probe errors do not storm Sentry", async () => {
    const capturedCalls: ExecFileMockArgs[] = [];
    const execFileSyncMock = vi.fn().mockImplementation(() => {
      throw new Error("ssh probe timed out");
    });
    const reportSpy = mockObservability();
    mockExecFile(capturedCalls, "success", execFileSyncMock);

    const mod = await import("../server/git-auth");
    const pin = makeEd25519Pin();
    await dialHelper("ssh", mod, pin);
    await dialHelper("git", mod, pin);

    expect(execFileSyncMock).toHaveBeenCalledTimes(1);
    expect(reportSpy).toHaveBeenCalledTimes(1);
    expect(extractKexOption("ssh", capturedCalls[0])).toBe(FALLBACK_KEX);
    expect(extractKexOption("git", capturedCalls[1])).toBe(FALLBACK_KEX);
  });

  test("evaluates ssh -Q kex lazily AFTER pin validation (invalid pin never spawns ssh -Q kex)", async () => {
    const capturedCalls: ExecFileMockArgs[] = [];
    const execFileSyncMock = vi.fn().mockReturnValue(`${OPENSSH_10_Q_KEX}\n`);
    mockObservability();
    mockExecFile(capturedCalls, "success", execFileSyncMock);

    const mod = await import("../server/git-auth");
    await expect(mod.sshWithPrivateKeyAuth("10.0.1.20", "ws", KEY, "bad-pin")).rejects.toThrow(
      /refusing to dial without a valid host-key pin/,
    );
    await expect(mod.gitWithPrivateKeyAuth(["fetch", "x"], KEY, "bad-pin")).rejects.toThrow(
      /refusing to dial without a valid host-key pin/,
    );
    expect(execFileSyncMock).not.toHaveBeenCalled();
    expect(capturedCalls).toHaveLength(0);
  });

  test("cross-file parity: infra/git-data-container-probe.sh KexAlgorithms matches ML-KEM-first Trixie contract (#13777)", async () => {
    const probeSrc = readFileSync(
      join(__dirname, "..", "infra", "git-data-container-probe.sh"),
      "utf8",
    );
    const matches = [...probeSrc.matchAll(/-o\s+KexAlgorithms=([^\s\\]+)/g)];
    expect(matches).toHaveLength(1);
    const probeKex = matches[0]?.[1];
    expect(probeKex).toBe(`mlkem768x25519-sha256,${FALLBACK_KEX}`);

    // The probe runs inside the node:24-trixie-slim app container (OpenSSH 10.0p2), so its
    // static list leads with mlkem768x25519-sha256 and every token must appear in order in
    // git-auth's OpenSSH 10 resolved KexAlgorithms list (while FALLBACK_KEX stays 9.6p1-safe).
    const capturedCalls: ExecFileMockArgs[] = [];
    const execFileSyncMock = vi.fn().mockReturnValue(`${OPENSSH_10_Q_KEX}\n`);
    mockObservability();
    mockExecFile(capturedCalls, "success", execFileSyncMock);

    const mod = await import("../server/git-auth");
    await dialHelper("ssh", mod, makeEd25519Pin());
    const resolvedTokens = (extractKexOption("ssh", capturedCalls[0]) ?? "").split(",");
    const probeTokens = (probeKex ?? "").split(",");
    expect(probeTokens[0]).toBe("mlkem768x25519-sha256");
    expect(resolvedTokens[0]).toBe(probeTokens[0]);
    let prevIdx = -1;
    for (const tok of probeTokens) {
      const idx = resolvedTokens.indexOf(tok);
      expect(idx).toBeGreaterThan(prevIdx);
      prevIdx = idx;
    }
  });
});

// #8211 PR-G: the container receives the git-data keys in docker env-file form (one line,
// literal backslash-n pairs). The two key-file writers repair it whatever the caller passed,
// so ssh reads a parseable key (`Load key ... invalid format` was rehearsal-2's auth_refused).
describe("git-data key file holds the REPAIRED key when handed the docker env-file form (#8211 PR-G)", () => {
  const MULTI = [PEM_BEGIN, "c3ludGhldGljLWRvY2tlcg==", "c2Vjb25kLWJvZHktbGluZQ==", PEM_END].join("\n");
  const DOCKER = MULTI.split("\n").join("\\n");

  async function keyBytesSeenBySsh(which: "git" | "ssh"): Promise<string> {
    const capturedCalls: ExecFileMockArgs[] = [];
    let seen = "";
    mockExecFile(capturedCalls, (call) => {
      const m = which === "git" ? (call.opts?.env?.GIT_SSH_COMMAND ?? "").match(/ -i (\S+) /) : null;
      const keyPath = which === "git" ? m?.[1] : call.args[call.args.indexOf("-i") + 1];
      if (keyPath) seen = readFileSync(keyPath, "utf8");
      call.cb(null, { stdout: Buffer.from("ok"), stderr: Buffer.from("") });
    });
    const mod = await import("../server/git-auth");
    if (which === "git") await mod.gitWithPrivateKeyAuth(["ls-remote", STORE_URL], DOCKER, makeEd25519Pin());
    else await mod.sshWithPrivateKeyAuth("10.0.1.20", "ws", DOCKER, makeEd25519Pin());
    return seen;
  }

  test("gitWithPrivateKeyAuth writes the multi-line key plus ONE final LF", async () => {
    expect(await keyBytesSeenBySsh("git")).toBe(`${MULTI}\n`);
  });

  test("sshWithPrivateKeyAuth writes the multi-line key plus ONE final LF", async () => {
    expect(await keyBytesSeenBySsh("ssh")).toBe(`${MULTI}\n`);
  });
});
