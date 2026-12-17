import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  buildOpencodeEnvironment,
  buildOpencodeRunArgs,
  createOpencodeLauncherForTest,
  createOpencodeRuntimeLauncher,
  createOpencodeTenantRoots,
  eraseOpencodeTenantRoots,
  opencodeTenantSegment,
  resolveOpencodeBinaryForTest,
} from "@/server/opencode-launcher";
import { OPENCODE_BINARY_PATH, type OpencodeRoute } from "@/server/opencode-route-config";

const { warnSilentFallback } = vi.hoisted(() => ({ warnSilentFallback: vi.fn() }));
vi.mock("@/server/observability", () => ({ warnSilentFallback }));

const route = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-synthetic#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "env",
  egressHosts: ["api.openai.com"], ...over,
});

const lease = { accessToken: "decoy-synthetic-key", expiresAt: Date.now() + 60_000 };

describe("opencode launcher argv pin", () => {
  it("always carries --standalone and --format json, never --auto", () => {
    const args = buildOpencodeRunArgs({ model: "openai/gpt-synthetic#default", message: "hello" });
    expect(args).toEqual([
      "run", "--standalone", "--format", "json",
      "-m", "openai/gpt-synthetic#default", "hello",
    ]);
    expect(args).not.toContain("--auto");
  });

  it("passes any model string verbatim and --session on continue", () => {
    const args = buildOpencodeRunArgs({
      model: "provider-b/model-b#variant-x", message: "next", sessionId: "ses_abc123",
    });
    expect(args).toContain("-m");
    expect(args[args.indexOf("-m") + 1]).toBe("provider-b/model-b#variant-x");
    expect(args[args.indexOf("--session") + 1]).toBe("ses_abc123");
    expect(args).not.toContain("--auto");
  });
});

describe("opencode launcher environment minimality", () => {
  let base: string;
  beforeEach(() => { base = mkdtempSync(join(tmpdir(), "opencode-launcher-")); });
  afterEach(() => rmSync(base, { recursive: true, force: true }));

  it("env shape (synthetic census seam): only roots, fixed PATH, and the one leased credential name", () => {
    // The builder stays the Guard-2 derivation seam; the FACTORY refuses
    // env shape until a gauntlet record exists (#14177).
    process.env.AMBIENT_SECRET_SHOULD_NOT_LEAK = "ambient";
    try {
      const roots = createOpencodeTenantRoots(base, "tenant-1");
      const env = buildOpencodeEnvironment(lease, route(), roots);
      expect(env.OPENAI_API_KEY).toBe("decoy-synthetic-key");
      expect(env.HOME).toBe(roots.home);
      expect(env.XDG_CONFIG_HOME).toBe(roots.configHome);
      expect(env.XDG_DATA_HOME).toBe(roots.dataHome);
      expect(env.XDG_CACHE_HOME).toBe(roots.cacheHome);
      expect(env.XDG_STATE_HOME).toBe(roots.stateHome);
      expect(Object.keys(env)).not.toContain("AMBIENT_SECRET_SHOULD_NOT_LEAK");
      expect(buildOpencodeRunArgs({ model: route().modelId, message: "hi" }).join(" ")).not.toContain("decoy-synthetic-key");
    } finally {
      delete process.env.AMBIENT_SECRET_SHOULD_NOT_LEAK;
    }
  });

  it("proxy shape: process env carries only the non-secret placeholder", () => {
    const roots = createOpencodeTenantRoots(base, "tenant-1");
    const proxyRoute = route({
      credentialShape: "proxy", proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
    });
    const env = buildOpencodeEnvironment(lease, proxyRoute, roots);
    expect(env.OPENAI_API_KEY).not.toBe("decoy-synthetic-key");
    expect(env.OPENAI_API_KEY).toBe("opencode-proxy-placeholder");
    expect(Object.values(env)).not.toContain("decoy-synthetic-key");
  });

  it("per-tenant roots are created 0700 under a HASHED segment, tenant-isolated", () => {
    const a = createOpencodeTenantRoots(base, "tenant-a");
    const b = createOpencodeTenantRoots(base, "tenant-b");
    expect(a.home).not.toBe(b.home);
    expect(a.tenantRoot).toBe(join(base, opencodeTenantSegment("tenant-a")));
    expect(a.tenantRoot).not.toContain("tenant-a");
    for (const dir of [a.home, a.configHome, a.dataHome, a.cacheHome, a.stateHome]) {
      expect(existsSync(dir), dir).toBe(true);
      expect(statSync(dir).mode & 0o777).toBe(0o700);
    }
    expect(a.configDir).toBe(join(a.configHome, "opencode"));
    expect(a.dataDir).toBe(join(a.dataHome, "opencode"));
  });

  it("traversal-shaped tenant keys are refused typed before any fs op (#14178)", () => {
    for (const bad of ["../evil", "..", ".", "", "a/b", "a\\b"]) {
      expect(() => createOpencodeTenantRoots(base, bad), JSON.stringify(bad))
        .toThrowError(expect.objectContaining({ code: "opencode_tenant_key_invalid" }));
    }
    expect(() => createOpencodeTenantRoots("", "tenant-1"))
      .toThrowError(expect.objectContaining({ code: "opencode_tenant_base_unconfigured" }));
    expect(() => createOpencodeTenantRoots("relative/base", "tenant-1"))
      .toThrowError(expect.objectContaining({ code: "opencode_tenant_base_unconfigured" }));
  });

  it("erase deletes a planted sentinel tree and refuses escape targets (#14178)", () => {
    const roots = createOpencodeTenantRoots(base, "tenant-erase");
    const sentinel = join(roots.dataDir, "opencode.db");
    writeFileSync(sentinel, "transcript");
    mkdirSync(join(roots.dataDir, "log"), { recursive: true });
    writeFileSync(join(roots.dataDir, "log", "opencode.log"), "log");
    expect(existsSync(sentinel)).toBe(true);
    eraseOpencodeTenantRoots(roots);
    expect(existsSync(roots.tenantRoot)).toBe(false);
    expect(existsSync(base)).toBe(true);
    // Hand-crafted roots escaping the base (or equal to it) are refused.
    const evil = { ...roots, tenantBase: base, tenantRoot: base };
    expect(() => eraseOpencodeTenantRoots(evil))
      .toThrowError(expect.objectContaining({ code: "opencode_erase_refused" }));
    const outside = { ...roots, tenantBase: base, tenantRoot: "/tmp" };
    expect(() => eraseOpencodeTenantRoots(outside))
      .toThrowError(expect.objectContaining({ code: "opencode_erase_refused" }));
  });

  it("#14182 erase refuses a symlink planted at the tenant root escaping the base (realpath containment)", () => {
    const roots = createOpencodeTenantRoots(base, "tenant-link");
    const outside = join(base, "..", `opencode-outside-${process.pid}`);
    mkdirSync(outside, { recursive: true });
    writeFileSync(join(outside, "keep.txt"), "do-not-delete");
    rmSync(roots.tenantRoot, { recursive: true, force: true });
    symlinkSync(outside, roots.tenantRoot, "dir");
    try {
      expect(() => eraseOpencodeTenantRoots(roots))
        .toThrowError(expect.objectContaining({ code: "opencode_erase_refused" }));
      expect(readFileSync(join(outside, "keep.txt"), "utf8")).toBe("do-not-delete");
    } finally {
      rmSync(outside, { recursive: true, force: true });
    }
  });
});

describe("opencode binary resolution", () => {
  it("#14182 pin-only: ONLY the Dockerfile-pinned path (or an explicit injected test path) resolves; typed failure otherwise", () => {
    const exists = (p: string) => p === OPENCODE_BINARY_PATH;
    expect(resolveOpencodeBinaryForTest({ exists })).toBe(OPENCODE_BINARY_PATH);
    // The old fallbacks are gone: /usr/bin/opencode and env overrides never resolve.
    expect(() => resolveOpencodeBinaryForTest({ exists: (p) => p === "/usr/bin/opencode" })).toThrowError(
      expect.objectContaining({ code: "opencode_binary_unavailable" }),
    );
    expect(() => resolveOpencodeBinaryForTest({ exists: () => false })).toThrowError(
      expect.objectContaining({ code: "opencode_binary_unavailable" }),
    );
    const err = (() => { try { resolveOpencodeBinaryForTest({ exists: () => false }); } catch (e) { return e as Error & { resolvedCandidates?: string[] }; } })();
    expect(err?.resolvedCandidates).toEqual([OPENCODE_BINARY_PATH]);
    // Explicit injected path (tests) is the only override seam.
    expect(resolveOpencodeBinaryForTest({ binaryPath: "/fake/bin/opencode", exists: (p) => p === "/fake/bin/opencode" }))
      .toBe("/fake/bin/opencode");
    expect(() => resolveOpencodeBinaryForTest({ binaryPath: "/fake/bin/opencode", exists: () => false })).toThrowError(
      expect.objectContaining({ code: "opencode_binary_unavailable" }),
    );
  });

});

describe("opencode launcher spawn contract (codex launcher mirror)", () => {
  beforeEach(() => warnSilentFallback.mockClear());

  it("spawns the pinned command with pinned argv and lease env; stderr drained; SIGTERM on kill", async () => {
    const child = {
      stdin: { write: vi.fn((_c: string, cb?: () => void) => cb?.()) },
      stdout: (async function* () { yield '{"type":"step_start"}\n'; })(),
      stderr: (async function* () { yield "diagnostics with decoy-synthetic-key\n"; })(),
      kill: vi.fn(() => true),
      once: vi.fn(), on: vi.fn(),
    };
    const spawn = vi.fn((_command: string, _args: readonly string[], _opts: unknown) => child);
    const launcher = createOpencodeLauncherForTest({
      command: OPENCODE_BINARY_PATH, spawn,
      cwd: "/srv/soleur",
      environment: () => ({ OPENAI_API_KEY: "decoy-synthetic-key" }),
      buildArgs: () => buildOpencodeRunArgs({ model: "openai/gpt-synthetic#default", message: "hi" }),
    });
    const proc = launcher.spawnRun();
    expect(spawn).toHaveBeenCalledWith(
      OPENCODE_BINARY_PATH,
      expect.arrayContaining(["run", "--standalone", "--format", "json"]),
      expect.objectContaining({ cwd: "/srv/soleur", env: { OPENAI_API_KEY: "decoy-synthetic-key" } }),
    );
    expect(spawn.mock.calls[0][1]).not.toContain("--auto");
    const lines: string[] = [];
    for await (const line of proc.stdout) lines.push(line);
    expect(lines).toEqual(['{"type":"step_start"}\n']);
    proc.kill();
    expect(child.kill).toHaveBeenCalledWith("SIGTERM");
  });

  it("#14182 kill escalation is latched: repeated kill() sends SIGTERM once", async () => {
    const child = {
      stdin: { write: vi.fn((_c: string, cb?: () => void) => cb?.()) },
      stdout: (async function* () { await new Promise(() => undefined); yield* []; })(),
      stderr: (async function* () { await new Promise(() => undefined); yield* []; })(),
      kill: vi.fn(() => true),
      once: vi.fn(), on: vi.fn(),
    };
    const launcher = createOpencodeLauncherForTest({
      command: OPENCODE_BINARY_PATH, spawn: () => child,
      cwd: "/srv/soleur", environment: () => ({}), buildArgs: () => [],
    });
    const proc = launcher.spawnRun();
    proc.kill();
    proc.kill();
    proc.kill();
    expect(child.kill).toHaveBeenCalledTimes(1);
    expect(child.kill).toHaveBeenCalledWith("SIGTERM");
  });

  it("spawn failures surface as a typed discriminated result — never an Error cast to a code (#14179)", async () => {
    const boom = new Error("ENOENT pinned binary");
    const launcher = createOpencodeLauncherForTest({
      command: OPENCODE_BINARY_PATH,
      spawn: () => { throw boom; },
      cwd: "/srv/soleur",
      environment: () => ({}),
      buildArgs: () => [],
    });
    const proc = launcher.spawnRun();
    const seen: unknown[] = [];
    proc.onExit((r) => seen.push(r));
    await expect(proc.whenExit()).resolves.toEqual({ kind: "spawn_error", error: boom });
    expect(seen).toEqual([{ kind: "spawn_error", error: boom }]);
    const lines: string[] = [];
    for await (const l of proc.stdout) lines.push(l);
    expect(lines).toEqual([]);
    expect(warnSilentFallback).toHaveBeenCalled();
  });

  it("stderr drain rejection is caught and reported — no unhandled rejection (#14179)", async () => {
    const child = {
      stdin: { write: vi.fn((_c: string, cb?: () => void) => cb?.()) },
      stdout: (async function* () { yield "x\n"; })(),
      stderr: (async function* () { yield* []; throw new Error("stderr iterator exploded"); })(),
      kill: vi.fn(() => true),
      once: vi.fn(), on: vi.fn(),
    };
    const launcher = createOpencodeLauncherForTest({
      command: OPENCODE_BINARY_PATH, spawn: () => child,
      cwd: "/srv/soleur", environment: () => ({}), buildArgs: () => [],
    });
    const proc = launcher.spawnRun();
    for await (const _l of proc.stdout) { /* drain */ }
    // Let the drain catch run.
    await new Promise((r) => setTimeout(r, 10));
    expect(warnSilentFallback.mock.calls.some(([e]) => e instanceof Error && e.message.includes("stderr iterator"))).toBe(true);
  });

  it("abandoning stdout iteration kills the subprocess (#14179)", async () => {
    const child = {
      stdin: { write: vi.fn((_c: string, cb?: () => void) => cb?.()) },
      stdout: (async function* () {
        yield "first\n";
        await new Promise(() => undefined);
        yield* [];
      })(),
      stderr: (async function* () { await new Promise(() => undefined); yield* []; })(),
      kill: vi.fn(() => true),
      once: vi.fn(), on: vi.fn(),
    };
    const launcher = createOpencodeLauncherForTest({
      command: OPENCODE_BINARY_PATH, spawn: () => child,
      cwd: "/srv/soleur", environment: () => ({}), buildArgs: () => [],
    });
    const proc = launcher.spawnRun();
    for await (const line of proc.stdout) {
      expect(line).toBe("first\n");
      break;
    }
    expect(child.kill).toHaveBeenCalledWith("SIGTERM");
  });

  it("endpoint assertion runs before spawn when supplied (#14177)", async () => {
    const spawn = vi.fn(() => { throw new Error("must not spawn"); });
    const launcher = createOpencodeLauncherForTest({
      command: OPENCODE_BINARY_PATH, spawn,
      cwd: "/srv/soleur", environment: () => ({}), buildArgs: () => [],
      endpoint: { url: "http://127.0.0.1:4010/v1", allowedHosts: ["api.openai.com"] },
    });
    const proc = launcher.spawnRun();
    expect(spawn).not.toHaveBeenCalled();
    const outcome = await proc.whenExit();
    expect(outcome.kind).toBe("spawn_error");
  });
});

describe("opencode production launcher entry (#14225 PATH-13)", () => {
  it("refuses a forged/unbranded verdict typed before any binary resolution or spawn", () => {
    expect(() => createOpencodeRuntimeLauncher({
      verdict: { ok: true, route: route() } as never,
      cwd: "/srv/soleur",
      environment: () => ({}),
      buildArgs: () => [],
    })).toThrowError(expect.objectContaining({ code: "opencode_route_verdict_invalid" }));
  });

  it("ForTest launcher/binary helpers refuse outside a test environment", () => {
    const env = process.env as Record<string, string | undefined>;
    const savedVitest = env.VITEST;
    const savedNodeEnv = env.NODE_ENV;
    delete env.VITEST;
    env.NODE_ENV = "production";
    try {
      expect(() => resolveOpencodeBinaryForTest({ exists: () => true }))
        .toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
      expect(() => createOpencodeLauncherForTest({
        command: OPENCODE_BINARY_PATH, spawn: () => { throw new Error("must not spawn"); },
        cwd: "/srv/soleur", environment: () => ({}), buildArgs: () => [],
      })).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    } finally {
      if (savedVitest === undefined) delete env.VITEST; else env.VITEST = savedVitest;
      if (savedNodeEnv === undefined) delete env.NODE_ENV; else env.NODE_ENV = savedNodeEnv;
    }
  });
});
