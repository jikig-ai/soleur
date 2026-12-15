import { mkdtempSync, readFileSync, readdirSync, rmSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { buildOpencodeSandboxConfig } from "@/server/opencode-conversation-dispatch";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  createOpencodeWebEngineFactories,
  createOpencodeWebEngineFactoriesForBindingPrepared,
  createOpencodeWebEngineFactoriesForTest,
} from "@/server/opencode-web-runtime";
import type { OpencodeRoute } from "@/server/opencode-route-config";
import type { OpencodeAuthProvider } from "@/server/opencode-code-adapter";

// #14188 Phase 1 RED-first evidence: run against the pre-change factory
// on 2026-12-15 — rc=1, 3 failed / 1 passed (routeTable, binaryPath, and
// smuggled-factory assertions reddened; seams were silently accepted).
// Green after the Phase 1 closure below.

const fixtureRoute = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-synthetic#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "proxy",
  proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
  ...over,
});

const provider: OpencodeAuthProvider = {
  mode: "byok",
  acquire: vi.fn(async () => ({ accessToken: "synthetic-tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" })),
  refresh: vi.fn(async () => ({ accessToken: "synthetic-tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" })),
  logout: vi.fn(async () => undefined),
};

const base = {
  userId: "user-1",
  authMode: "byok" as const,
  providerId: "openai",
  modelId: "openai/gpt-synthetic#default",
  euTenant: false,
  enabled: true,
  capWithinLimit: true,
  tenantBase: () => "/tmp/opencode-seams-test",
  tenantKey: "tenant-1",
  cwd: "/srv/opencode-seams-test",
};

describe("opencode production seams (#14188 Phase 1)", () => {
  it("fabricated routeTable in production mode throws typed and constructs nothing", () => {
    expect(() => createOpencodeWebEngineFactories({
      ...base,
      routeTable: [fixtureRoute()],
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
  });

  it("fabricated binaryPath in production mode throws typed and never reaches spawn", () => {
    const spawnImpl = vi.fn();
    expect(() => createOpencodeWebEngineFactories({
      ...base,
      binaryPath: "/tmp/evil/opencode",
      spawnImpl,
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(spawnImpl).not.toHaveBeenCalled();
  });

  it("smuggled opencode factory via additionalFactories is refused in production mode", () => {
    const rogue = vi.fn(() => ({}) as never);
    expect(() => createOpencodeWebEngineFactories({
      ...base,
      additionalFactories: { opencode: rogue },
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(rogue).not.toHaveBeenCalled();
  });

  it("production defaults intact: fixture model resolves only against the production table", () => {
    // #14228: supply the now-required branded sandboxConfig so the row
    // reaches the resolver (absent-config refusal is pinned above).
    const tmpBase = mkdtempSync(join(tmpdir(), "opencode-seams-defaults-"));
    try {
      const sandboxConfig = buildOpencodeSandboxConfig(join(tmpBase, "ws"), { tenantBase: tmpBase, tenantKey: "tenant-1" });
      expect(() => createOpencodeWebEngineFactories({
        ...base, tenantBase: () => tmpBase, cwd: tmpBase, sandboxConfig,
      })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable" }));
    } finally {
      rmSync(tmpBase, { recursive: true, force: true });
    }
  });

  // #14219: every fabrication key alone is runtime-rejected in production.
  it.each([
    ["transport", { transport: {} as never }],
    ["spawnImpl alone", { spawnImpl: vi.fn() }],
    ["createOpencode", { createOpencode: vi.fn(() => ({}) as never) }],
    ["byokProvider", { byokProvider: provider }],
    ["model1Provider", { model1Provider: provider }],
    ["raw sandboxConfig", { sandboxConfig: { filesystem: { denyRead: [] } } as never }],
    ["routeTable", { routeTable: [fixtureRoute()] }],
    ["binaryPath", { binaryPath: "/tmp/evil/opencode" }],
  ])("smuggled %s alone throws opencode_test_seam_forbidden in production", (_label, seam) => {
    expect(() => createOpencodeWebEngineFactories({ ...base, ...seam } as never))
      .toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
  });

  // #14228 round 2 (F-01): absent sandboxConfig refuses fail-closed on
  // production and prepared construction (ForTest + injected transport is
  // the only exemption, pinned in opencode-web-runtime.test.ts).
  it("production factory without sandboxConfig refuses typed", () => {
    expect(() => createOpencodeWebEngineFactories({ ...base }))
      .toThrowError(expect.objectContaining({ code: "opencode_sandbox_config_invalid" }));
  });

  it("prepared factory without sandboxConfig refuses typed", () => {
    expect(() => createOpencodeWebEngineFactoriesForBindingPrepared({
      ...base, binding: { engineId: "opencode", authMode: "byok" },
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_sandbox_config_invalid" }));
  });

  it("ForTest factories refuse outside a test environment", () => {
    const env = process.env as Record<string, string | undefined>;
    const savedVitest = env.VITEST;
    const savedNodeEnv = env.NODE_ENV;
    delete env.VITEST;
    env.NODE_ENV = "production";
    try {
      expect(() => createOpencodeWebEngineFactoriesForTest({
        ...base, routeTable: [fixtureRoute()], transport: {} as never, byokProvider: provider,
      })).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    } finally {
      if (savedVitest === undefined) delete env.VITEST; else env.VITEST = savedVitest;
      if (savedNodeEnv === undefined) delete env.NODE_ENV; else env.NODE_ENV = savedNodeEnv;
    }
    expect(createOpencodeWebEngineFactoriesForTest({
      ...base, routeTable: [fixtureRoute()], transport: {} as never, byokProvider: provider,
    }).opencode).toBeTypeOf("function");
  });

  it("import census: only files under test/ may import *ForTest factory symbols", () => {
    // #14228 TD-F02: widened beyond static import declarations — any
    // reference to a ForTest symbol (namespace access, re-export, dynamic
    // import, require) in server/ or app/ hits, except the defining module.
    const symbolPattern = /\b(createOpencodeWebEngineFactoriesForTest|createOpencodeWebEngineFactoriesForBindingForTest)\b/;
    const hits: string[] = [];
    const walk = (dir: string): void => {
      for (const e of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, e.name);
        if (e.isDirectory()) walk(p);
        else if (e.isFile() && (e.name.endsWith(".ts") || e.name.endsWith(".tsx"))) {
          if (p.endsWith(join("server", "opencode-web-runtime.ts"))) continue;
          if (symbolPattern.test(readFileSync(p, "utf8"))) hits.push(p);
        }
      }
    };
    walk(join(__dirname, "..", "server"));
    walk(join(__dirname, "..", "app"));
    expect(hits).toEqual([]);
  });

  // #14228 F-02: brand mints stay confined — the sandbox brand helper is
  // module-private to opencode-sandbox.ts, the Model-1 mint to
  // opencode-credential-provider.ts, and the dispatch builder is imported
  // only by dispatch prepare.
  it("mint census: brand/mint helpers stay confined to their defining modules", () => {
    const serverDir = join(__dirname, "..", "server");
    const read = (name: string) => readFileSync(join(serverDir, name), "utf8");
    const files = readdirSync(serverDir).filter((f) => f.endsWith(".ts"));
    const importersOf = (symbol: string, excluding: string) => files.filter((f) =>
      f !== excluding && new RegExp(`import[^;]*\\b${symbol}\\b[^;]*from`).test(read(f)));
    expect(importersOf("brandOpencodeSandboxConfig", "opencode-sandbox.ts")).toEqual([]);
    expect(importersOf("createOpencodeModel1Provider", "opencode-credential-provider.ts")).toEqual([]);
    expect(importersOf("buildDispatchBrandedModel1Provider", "opencode-credential-provider.ts"))
      .toEqual(["opencode-conversation-dispatch.ts"]);
    // Mint definitions themselves are not exported.
    expect(read("opencode-sandbox.ts")).toMatch(/^function brandOpencodeSandboxConfig/m);
    expect(read("opencode-credential-provider.ts")).toMatch(/^function createOpencodeModel1Provider/m);
  });
});

afterEach(() => { vi.restoreAllMocks(); });
