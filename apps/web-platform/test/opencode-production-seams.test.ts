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
import { createOpencodeTenantRoots } from "@/server/opencode-launcher";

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

  // #14228 SEC-F1: tenantRoots/rootsFor override seam removed from
  // production/prepared construction — a smuggled key refuses typed.
  it("smuggled tenantRoots in production mode throws opencode_test_seam_forbidden", () => {
    const tmpBase = mkdtempSync(join(tmpdir(), "opencode-seams-roots-"));
    try {
      expect(() => createOpencodeWebEngineFactories({
        ...base, tenantRoots: createOpencodeTenantRoots(tmpBase, "tenant-1"),
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
      expect(() => createOpencodeWebEngineFactories({ ...base, rootsFor: () => ({}) } as never))
        .toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    } finally { rmSync(tmpBase, { recursive: true, force: true }); }
  });

  it("SEC-F1: smuggled tenantRoots in prepared mode throws opencode_test_seam_forbidden", () => {
    const tmpBase = mkdtempSync(join(tmpdir(), "opencode-seams-roots-"));
    try {
      expect(() => createOpencodeWebEngineFactoriesForBindingPrepared({
        ...base, binding: { engineId: "opencode", authMode: "byok" },
        tenantRoots: createOpencodeTenantRoots(tmpBase, "tenant-1"),
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    } finally { rmSync(tmpBase, { recursive: true, force: true }); }
  });

  // #14228 SEC-F1: fabricated self-consistent (tenantKey, roots) pair cannot
  // mint — build derives roots from (tenantBase, tenantKey) and refuses
  // supplied roots that differ from the derivation, typed.
  it("SEC-F1: build refuses supplied roots mismatched vs derived (fabricated pair)", () => {
    const tmpBase = mkdtempSync(join(tmpdir(), "opencode-seams-fab-"));
    try {
      const otherRoots = createOpencodeTenantRoots(tmpBase, "tenant-2");
      expect(() => buildOpencodeSandboxConfig(join(tmpBase, "ws"), {
        tenantBase: tmpBase, tenantKey: "tenant-1", tenantRoots: otherRoots,
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_sandbox_config_invalid" }));
    } finally { rmSync(tmpBase, { recursive: true, force: true }); }
  });

  // #14228 TD-R2-02: prepared-mode smuggled additionalFactories.opencode.
  it("TD-R2-02 prepared smuggled opencode factory refuses, rogue not called", () => {
    const rogue = vi.fn(() => ({}) as never);
    expect(() => createOpencodeWebEngineFactoriesForBindingPrepared({
      ...base, binding: { engineId: "opencode", authMode: "byok" },
      additionalFactories: { opencode: rogue },
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(rogue).not.toHaveBeenCalled();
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
    // #14228 TD-F02 residual: recursive server/** + app/** *.ts/*.tsx
    // substring census — catches static imports, namespace access, dynamic
    // import, require, and `export { … }` re-export list forms alike.
    const root = join(__dirname, "..");
    const rel = (p: string) => p.slice(root.length + 1);
    const allFiles: string[] = [];
    const walk = (dir: string): void => {
      for (const e of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, e.name);
        if (e.isDirectory()) walk(p);
        else if (e.isFile() && (e.name.endsWith(".ts") || e.name.endsWith(".tsx"))) allFiles.push(p);
      }
    };
    walk(join(root, "server"));
    walk(join(root, "app"));
    const mentionsOf = (symbol: string, excludingRel: string) => allFiles
      .filter((p) => rel(p) !== excludingRel && new RegExp(`\\b${symbol}\\b`).test(readFileSync(p, "utf8")))
      .map(rel)
      .sort();
    expect(mentionsOf("brandOpencodeSandboxConfig", join("server", "opencode-sandbox.ts"))).toEqual([]);
    expect(mentionsOf("createOpencodeModel1Provider", join("server", "opencode-credential-provider.ts"))).toEqual([]);
    expect(mentionsOf("buildDispatchBrandedModel1Provider", join("server", "opencode-credential-provider.ts")))
      .toEqual([join("server", "opencode-conversation-dispatch.ts")]);
    // Mint definitions themselves are not exported (also via export lists).
    const sandboxSrc = readFileSync(join(root, "server", "opencode-sandbox.ts"), "utf8");
    const providerSrc = readFileSync(join(root, "server", "opencode-credential-provider.ts"), "utf8");
    expect(sandboxSrc).toMatch(/^function brandOpencodeSandboxConfig/m);
    expect(sandboxSrc).not.toMatch(new RegExp(`export\\s*\\{[^}]*\\bbrandOpencodeSandboxConfig\\b`));
    expect(providerSrc).toMatch(/^function createOpencodeModel1Provider/m);
    expect(providerSrc).not.toMatch(new RegExp(`export\\s*\\{[^}]*\\bcreateOpencodeModel1Provider\\b`));
  });
});

afterEach(() => { vi.restoreAllMocks(); });

describe("structural residual platform seams (#14225)", () => {
  const serverDir = join(__dirname, "..", "server");
  const appDir = join(__dirname, "..", "app");

  const extractInterface = (src: string, name: string): string => {
    const start = src.indexOf(`export interface ${name}`);
    if (start < 0) return "";
    return src.slice(start, src.indexOf("}", start));
  };

  const walkSources = (symbolPattern: RegExp, allowedBasenames: readonly string[]): string[] => {
    const hits: string[] = [];
    const walk = (dir: string): void => {
      for (const e of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, e.name);
        if (e.isDirectory()) walk(p);
        else if (e.isFile() && (e.name.endsWith(".ts") || e.name.endsWith(".tsx"))) {
          if (allowedBasenames.some((name) => p.endsWith(join("server", name)))) continue;
          if (symbolPattern.test(readFileSync(p, "utf8"))) hits.push(p);
        }
      }
    };
    walk(serverDir);
    walk(appDir);
    return hits;
  };

  it("census: PATH-11/13/17 ForTest helpers are confined to defining/runtime test-entry modules", () => {
    const cases: [RegExp, string[]][] = [
      [/\bresolveOpencodeRouteForTest\b/, ["opencode-route-config.ts", "opencode-web-runtime.ts"]],
      [/\bresolveOpencodeBinaryForTest\b/, ["opencode-launcher.ts", "opencode-web-runtime.ts"]],
      [/\bcreateOpencodeLauncherForTest\b/, ["opencode-launcher.ts", "opencode-web-runtime.ts"]],
      [/\bcreateOpencodeRunTransportForTest\b/, ["opencode-code-adapter.ts", "opencode-web-runtime.ts"]],
      [/\bresolveReviewedOpencodeEgressEvidenceForTest\b/, ["opencode-conversation-dispatch.ts"]],
    ];
    for (const [pattern, allowed] of cases) {
      expect(walkSources(pattern, allowed), pattern.source).toEqual([]);
      // Own-dispatch planted RED control: the matcher finds a planted reference by symbol name.
      const symbol = pattern.source.replaceAll("\\b", "");
      expect(pattern.test(`export { ${symbol} } from "./opencode-route-config";`), pattern.source).toBe(true);
    }
  });

  it("export census: raw launcher/binary primitives are module-private; production transport has no launcherFor", () => {
    const launcherSrc = readFileSync(join(serverDir, "opencode-launcher.ts"), "utf8");
    expect(launcherSrc).toMatch(/^function resolveOpencodeBinary\(/m);
    expect(launcherSrc).toMatch(/^function createOpencodeLauncher\(/m);
    expect(launcherSrc).not.toMatch(/^export\s+(?:function|const)\s+resolveOpencodeBinary\b/m);
    expect(launcherSrc).not.toMatch(/^export\s+(?:function|const)\s+createOpencodeLauncher\b/m);
    expect(launcherSrc).toMatch(/^export function createOpencodeRuntimeLauncher\(/m);
    const adapterSrc = readFileSync(join(serverDir, "opencode-code-adapter.ts"), "utf8");
    const start = adapterSrc.indexOf("export interface OpencodeRunTransportOptions");
    const end = adapterSrc.indexOf("export interface OpencodeRunTransportTestOptions", start);
    const productionInterface = adapterSrc.slice(start, end);
    expect(productionInterface).not.toMatch(/\blauncherFor\b/);
    expect(adapterSrc).toMatch(/if \("launcherFor" in options\)/);
    expect(adapterSrc).toContain("createOpencodeRunTransportForTest");
  });

  it("wrapper provenance: Both wrappers drop caller selection/evidence and share the reviewed-evidence lookup", () => {
    const conversationSrc = readFileSync(join(serverDir, "opencode-conversation-dispatch.ts"), "utf8");
    const routineSrc = readFileSync(join(serverDir, "opencode-routine-dispatch.ts"), "utf8");
    const conversationIface = extractInterface(conversationSrc, "OpencodeConversationDispatchOptions");
    const routineIface = extractInterface(routineSrc, "OpencodeRoutineDispatchOptions");
    expect(conversationIface).toBeTruthy();
    expect(routineIface).toBeTruthy();
    for (const iface of [conversationIface, routineIface]) {
      expect(iface).not.toMatch(/\bselection\s*:/);
      expect(iface).not.toMatch(/\bevidence\s*:/);
    }
    for (const src of [conversationSrc, routineSrc]) {
      expect(src).toContain("resolveReviewedOpencodeEgressEvidence(");
    }
    expect(conversationSrc).toContain('workflow: "conversation"');
    expect(routineSrc).toContain('workflow: "routine"');
  });

  it("runtime refuses additionalFactories.opencode after a compliant non-opencode key (second-member)", () => {
    const grok = vi.fn(() => ({}) as never);
    const rogue = vi.fn(() => ({}) as never);
    expect(() => createOpencodeWebEngineFactories({
      ...base,
      additionalFactories: { "grok-build": grok, opencode: rogue },
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(grok).not.toHaveBeenCalled();
    expect(rogue).not.toHaveBeenCalled();
  });

  it("#14225 production resolver takes only a request (source contract)", () => {
    const src = readFileSync(join(serverDir, "opencode-route-config.ts"), "utf8");
    expect(src).toMatch(/export function resolveOpencodeRoute\(request: OpencodeRouteRequest\): OpencodeRouteResolution/);
    expect(src).not.toMatch(/export function resolveOpencodeRoute\([^)]*routes/);
  });

  it("runtime owns OpenCode factory registration and refuses additionalFactories.opencode at shared composition", async () => {
    const { composeReviewedEngineFactories } = await import("@/server/agent-engine-adapter-composition");
    expect(() => composeReviewedEngineFactories({
      additionalFactories: { opencode: () => ({}) as never },
    })).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    const runtimeSrc = readFileSync(join(serverDir, "opencode-web-runtime.ts"), "utf8");
    expect(runtimeSrc).toMatch(/factories\.opencode\s*=/);
    expect(runtimeSrc).not.toMatch(/opencodeTransport:\s*transport/);
  });
});
