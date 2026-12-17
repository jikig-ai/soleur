import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join, relative } from "path";
import * as ts from "typescript";
import { buildOpencodeSandboxConfig } from "@/server/opencode-conversation-dispatch";
import { afterEach, describe, expect, it, vi } from "vitest";
import { withProductionEnv } from "./helpers/opencode-test-env";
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
    expect(() => withProductionEnv(() => createOpencodeWebEngineFactoriesForTest({
      ...base, routeTable: [fixtureRoute()], transport: {} as never, byokProvider: provider,
    }))).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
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

  type SourceFile = { rel: string; content: string };
  const readSources = (roots: readonly { dir: string; label: string }[]): SourceFile[] => {
    const files: SourceFile[] = [];
    const walk = (root: string, label: string, dir: string): void => {
      for (const entry of readdirSync(dir, { withFileTypes: true })) {
        const path = join(dir, entry.name);
        if (entry.isDirectory()) {
          walk(root, label, path);
        } else if (entry.isFile() && (entry.name.endsWith(".ts") || entry.name.endsWith(".tsx"))) {
          const rel = relative(root, path).split("\\").join("/");
          files.push({ rel: label ? `${label}/${rel}` : rel, content: readFileSync(path, "utf8") });
        }
      }
    };
    for (const { dir, label } of roots) walk(dir, label, dir);
    return files;
  };
  const sourceCache = readSources([{ dir: serverDir, label: "server" }, { dir: appDir, label: "app" }]);
  const hitsFor = (
    symbol: string,
    allowedRel: readonly string[],
    sources: readonly SourceFile[] = sourceCache,
  ): string[] => {
    const pattern = new RegExp(`\\b${symbol}\\b`);
    return sources
      .filter((file) => !allowedRel.includes(file.rel) && pattern.test(file.content))
      .map((file) => file.rel);
  };
  const interfaceMembers = (src: string, name: string): string[] | null => {
    const sf = ts.createSourceFile("source.ts", src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
    for (const statement of sf.statements) {
      if (ts.isInterfaceDeclaration(statement) && statement.name.text === name) {
        return statement.members
          .map((member) => (member.name && ts.isIdentifier(member.name) ? member.name.text : null))
          .filter((member): member is string => member !== null);
      }
    }
    return null;
  };
  const singleRequestFunction = (src: string, name: string): { params: number; optional: boolean } | null => {
    const sf = ts.createSourceFile("source.ts", src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
    for (const statement of sf.statements) {
      if (ts.isFunctionDeclaration(statement) && statement.name?.text === name) {
        const params = statement.parameters;
        return {
          params: params.length,
          optional: params.some((param) => Boolean(param.questionToken || param.initializer || param.dotDotDotToken)),
        };
      }
    }
    return null;
  };

  it("census: ForTest/helper symbols are confined to defining/runtime modules (with planted-tree walker control)", () => {
    const cases: [string, string[]][] = [
      ["resolveOpencodeRouteForTest", ["server/opencode-route-config.ts", "server/opencode-web-runtime.ts"]],
      ["resolveOpencodeBinaryForTest", ["server/opencode-launcher.ts", "server/opencode-web-runtime.ts"]],
      ["createOpencodeLauncherForTest", ["server/opencode-launcher.ts", "server/opencode-web-runtime.ts"]],
      ["createOpencodeRunTransportForTest", ["server/opencode-code-adapter.ts", "server/opencode-web-runtime.ts"]],
      ["resolveReviewedOpencodeEgressEvidenceForTest", ["server/opencode-conversation-dispatch.ts"]],
      ["brandOpencodeCodeAdapter", ["server/opencode-route-config.ts", "server/opencode-code-adapter.ts"]],
      ["createOpencodeRuntimeLauncher", ["server/opencode-launcher.ts", "server/opencode-code-adapter.ts"]],
    ];
    for (const [symbol, allowed] of cases) {
      expect(hitsFor(symbol, allowed), symbol).toEqual([]);
    }
    // Own-dispatch planted RED control: the same walker/exemption logic finds a planted reference
    // and excludes the allowed defining path for every symbol above.
    for (const [symbol, allowed] of cases) {
      const fixtureRoot = mkdtempSync(join(tmpdir(), "opencode-census-"));
      try {
        const fixtureServer = join(fixtureRoot, "server");
        mkdirSync(fixtureServer, { recursive: true });
        writeFileSync(join(fixtureServer, "planted.ts"), `export const ref = ${symbol};\n`);
        const allowedFileName = allowed[0]!.slice("server/".length);
        writeFileSync(join(fixtureServer, allowedFileName), `export const allowed = ${symbol};\n`);
        const fixtureSources = readSources([{ dir: fixtureRoot, label: "" }]);
        expect(hitsFor(symbol, allowed, fixtureSources), symbol).toEqual(["server/planted.ts"]);
      } finally {
        rmSync(fixtureRoot, { recursive: true, force: true });
      }
    }
  });

  it("census: registry-channel dispatch entry points are referenced only by the allowed engine wrappers", () => {
    const allowed = [
      "server/agent-engine-dispatch.ts",
      "server/opencode-conversation-dispatch.ts",
      "server/opencode-routine-dispatch.ts",
      "server/codex-conversation-dispatch.ts",
      "server/codex-routine-dispatch.ts",
    ];
    for (const symbol of ["dispatchBoundEngineRunFromRegistry", "dispatchConversationEngineRun", "dispatchRoutineEngineRun"]) {
      expect(hitsFor(symbol, allowed), symbol).toEqual([]);
    }
    // Only agent-engine-dispatch.ts may call the internal reviewed-channel dispatcher with true.
    const dispatchSrc = readFileSync(join(serverDir, "agent-engine-dispatch.ts"), "utf8");
    expect(dispatchSrc.match(/dispatchBoundEngineRunInternal\(\{[\s\S]*?\}, true\)/g)).toHaveLength(1);
  });

  it("export census: raw launcher/binary primitives are module-private; production transport has no launcherFor", async () => {
    const launcherSrc = readFileSync(join(serverDir, "opencode-launcher.ts"), "utf8");
    expect(launcherSrc).toMatch(/^function resolveOpencodeBinary\(/m);
    expect(launcherSrc).toMatch(/^function createOpencodeLauncher\(/m);
    expect(launcherSrc).not.toMatch(/^export\s+(?:function|const)\s+resolveOpencodeBinary\b/m);
    expect(launcherSrc).not.toMatch(/^export\s+(?:function|const)\s+createOpencodeLauncher\b/m);
    expect(launcherSrc).not.toMatch(/export\s*\{[^}]*\b(resolveOpencodeBinary|createOpencodeLauncher)\b/);
    expect(launcherSrc).not.toMatch(/export\s*\*\s*from/);
    const launcherNamespace = await import("@/server/opencode-launcher") as Record<string, unknown>;
    expect(launcherNamespace.resolveOpencodeBinary).toBeUndefined();
    expect(launcherNamespace.createOpencodeLauncher).toBeUndefined();
    expect(launcherNamespace.createOpencodeRuntimeLauncher).toBeTypeOf("function");
    expect(launcherSrc).toMatch(/^export function createOpencodeRuntimeLauncher\(/m);
    const adapterSrc = readFileSync(join(serverDir, "opencode-code-adapter.ts"), "utf8");
    const productionMembers = interfaceMembers(adapterSrc, "OpencodeRunTransportOptions");
    expect(productionMembers).not.toBeNull();
    expect(productionMembers).not.toContain("launcherFor");
    expect(productionMembers).toContain("cwd");
    const adapterNamespace = await import("@/server/opencode-code-adapter") as Record<string, unknown>;
    expect(adapterNamespace.createOpencodeRunTransport).toBeTypeOf("function");
    expect(adapterNamespace.createOpencodeRunTransportForTest).toBeTypeOf("function");
  });

  it("wrapper provenance: both wrappers drop caller selection/evidence and use the shared derivation", () => {
    const conversationSrc = readFileSync(join(serverDir, "opencode-conversation-dispatch.ts"), "utf8");
    const routineSrc = readFileSync(join(serverDir, "opencode-routine-dispatch.ts"), "utf8");
    const conversationMembers = interfaceMembers(conversationSrc, "OpencodeConversationDispatchOptions");
    const routineMembers = interfaceMembers(routineSrc, "OpencodeRoutineDispatchOptions");
    expect(conversationMembers).not.toBeNull();
    expect(routineMembers).not.toBeNull();
    for (const members of [conversationMembers!, routineMembers!]) {
      expect(members).not.toContain("selection");
      expect(members).not.toContain("evidence");
    }
    for (const src of [conversationSrc, routineSrc]) {
      expect(src).not.toMatch(/\boptions\.(selection|evidence)\b/);
      expect(src).toContain("buildOpencodeWrapperProvenance(");
      expect(src).toContain("resolveReviewedOpencodeEgressEvidence(");
    }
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

  it("#14225 production resolver takes only one non-optional request parameter (AST contract)", () => {
    const src = readFileSync(join(serverDir, "opencode-route-config.ts"), "utf8");
    expect(singleRequestFunction(src, "resolveOpencodeRoute")).toEqual({ params: 1, optional: false });
  });

  it("runtime owns OpenCode factory registration and refuses additionalFactories.opencode at shared composition", async () => {
    const { composeReviewedEngineFactories } = await import("@/server/agent-engine-adapter-composition");
    expect(() => composeReviewedEngineFactories({
      additionalFactories: { opencode: () => ({}) as never },
    })).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    const runtimeSrc = readFileSync(join(serverDir, "opencode-web-runtime.ts"), "utf8");
    expect(runtimeSrc).toMatch(/factories\.opencode\s*=/);
    const factorySrc = readFileSync(join(serverDir, "agent-engine-adapter-factory.ts"), "utf8");
    expect(factorySrc).not.toMatch(/from "\.\/opencode-code-adapter"/);
    expect(factorySrc).toContain('from "./opencode-route-config"');
  });
});
