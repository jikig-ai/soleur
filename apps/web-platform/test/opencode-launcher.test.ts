import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  OPENCODE_BINARY_PATH,
  buildOpencodeEnvironment,
  buildOpencodeRunArgs,
  createOpencodeLauncher,
  createOpencodeTenantRoots,
  resolveOpencodeBinary,
  writeOpencodeProxyTenantConfig,
} from "@/server/opencode-launcher";
import type { OpencodeRoute } from "@/server/opencode-route-config";

const route = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-fixture#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "env",
  egressHosts: ["api.openai.com"], ...over,
});

const lease = { accessToken: "decoy-synthetic-key", expiresAt: Date.now() + 60_000 };

describe("opencode launcher argv pin", () => {
  it("always carries --standalone and --format json, never --auto", () => {
    const args = buildOpencodeRunArgs({ model: "openai/gpt-fixture#default", message: "hello" });
    expect(args).toEqual([
      "run", "--standalone", "--format", "json",
      "-m", "openai/gpt-fixture#default", "hello",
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

  it("env shape: only roots, fixed PATH, and the one leased credential name", () => {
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
      // no argv-carried credential, ever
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

  it("per-tenant roots are created 0700 under the tenant base, tenant-isolated", () => {
    const a = createOpencodeTenantRoots(base, "tenant-a");
    const b = createOpencodeTenantRoots(base, "tenant-b");
    expect(a.home).not.toBe(b.home);
    for (const dir of [a.home, a.configHome, a.dataHome, a.cacheHome, a.stateHome]) {
      expect(existsSync(dir), dir).toBe(true);
      expect(statSync(dir).mode & 0o777).toBe(0o700);
    }
    expect(a.configDir).toBe(join(a.configHome, "opencode"));
    expect(a.dataDir).toBe(join(a.dataHome, "opencode"));
  });

  it("proxy tenant config references the env NAME, never the secret value (DC-7 probe shape)", () => {
    const roots = createOpencodeTenantRoots(base, "tenant-1");
    const proxyRoute = route({
      credentialShape: "proxy", proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
    });
    writeOpencodeProxyTenantConfig(roots, proxyRoute);
    const written = readFileSync(join(roots.configDir, "opencode.json"), "utf8");
    expect(written).toContain("http://127.0.0.1:4010/v1");
    expect(written).toContain("{env:OPENAI_API_KEY}");
    expect(written).not.toContain("decoy-synthetic-key");
  });
});

describe("opencode binary resolution", () => {
  it("prefers the pinned image path, then the host path; typed failure when absent", () => {
    const exists = (p: string) => p === OPENCODE_BINARY_PATH;
    expect(resolveOpencodeBinary({ exists })).toBe(OPENCODE_BINARY_PATH);
    expect(() => resolveOpencodeBinary({ exists: () => false })).toThrowError(
      expect.objectContaining({ code: "opencode_binary_unavailable" }),
    );
    const err = (() => { try { resolveOpencodeBinary({ exists: () => false }); } catch (e) { return e as Error & { resolvedCandidates?: string[] }; } })();
    expect(err?.resolvedCandidates).toContain(OPENCODE_BINARY_PATH);
  });
});

describe("opencode launcher spawn contract (codex launcher mirror)", () => {
  it("spawns the pinned command with pinned argv and lease env; stderr drained; SIGTERM on kill", async () => {
    const child = {
      stdin: { write: vi.fn((_c: string, cb: () => void) => cb()) },
      stdout: (async function* () { yield '{"type":"step_start"}\n'; })(),
      stderr: (async function* () { yield "diagnostics with decoy-synthetic-key\n"; })(),
      kill: vi.fn(() => true),
      once: vi.fn(), on: vi.fn(),
    };
    const spawn = vi.fn((_command: string, _args: readonly string[], _opts: unknown) => child);
    const launcher = createOpencodeLauncher({
      command: OPENCODE_BINARY_PATH, spawn,
      cwd: "/srv/soleur",
      environment: () => ({ OPENAI_API_KEY: "decoy-synthetic-key" }),
      buildArgs: () => buildOpencodeRunArgs({ model: "openai/gpt-fixture#default", message: "hi" }),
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
});
