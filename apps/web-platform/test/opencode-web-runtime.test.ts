import { spawn as realSpawn } from "child_process";
import { mkdtempSync, rmSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { describe, expect, it, vi } from "vitest";
import { buildOpencodeSandboxConfig } from "@/server/opencode-conversation-dispatch";
import {
  createOpencodeWebEngineFactoriesForTest,
  createOpencodeWebEngineFactoriesForBindingForTest,
} from "@/server/opencode-web-runtime";
import type { OpencodeRoute } from "@/server/opencode-route-config";
import type { OpencodeAuthProvider } from "@/server/opencode-code-adapter";

// Updated for #14176/#14177: factory construction is gated on the single
// resolver — enabled fixtures are proxy-shape with a non-fixture modelId,
// capWithinLimit:true, explicit enabled:true, and configured tenantBase/cwd.
const route = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-synthetic#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "proxy",
  proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
  ...over,
});

const providerFor = (mode: "byok" | "model1"): OpencodeAuthProvider => ({
  mode,
  acquire: vi.fn(async () => ({ accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: mode, providerId: "openai" })),
  refresh: vi.fn(async () => ({ accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: mode, providerId: "openai" })),
  logout: vi.fn(async () => undefined),
});

const base = {
  userId: "user-1",
  // #14182: factory resolves by provider/model/billing ids against the
  // route table (fixture seam here; production default is the prod table).
  providerId: "openai",
  modelId: "openai/gpt-synthetic#default",
  euTenant: false,
  routeTable: [route()],
  transport: {} as never,
  tenantBase: () => "/tmp/opencode-test",
  tenantKey: "tenant-1",
  cwd: "/srv/opencode-test",
  enabled: true,
  capWithinLimit: true,
};

describe("OpenCode Web runtime composition (Guard 1)", () => {
  it("selects the BYOK provider for byok mode and registers the opencode factory", () => {
    const factories = createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
    });
    expect(factories.opencode).toBeTypeOf("function");
  });

  it("flag OFF (enabled absent/false) ⇒ no opencode factory exists (#14176)", () => {
    const { enabled: _ignored, ...withoutEnabled } = base;
    expect(createOpencodeWebEngineFactoriesForTest({
      ...withoutEnabled, authMode: "byok", byokProvider: providerFor("byok"),
    }).opencode).toBeUndefined();
    expect(createOpencodeWebEngineFactoriesForTest({
      ...base, enabled: false, authMode: "byok", byokProvider: providerFor("byok"),
    }).opencode).toBeUndefined();
  });

  it("never falls back between credential modes (mode-lock both directions)", () => {
    // #14182: billing is part of the resolution request — a model1 request
    // against the byok-only table denies route_missing at the resolver…
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "model1", byokProvider: providerFor("byok"),
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "route_missing" }));
    // …and with a model1 route present, the absent model1 provider still
    // refuses typed (never falls back to the byok provider).
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "model1", byokProvider: providerFor("byok"),
      routeTable: [route({ billingModel: "model1" })],
    })).toThrowError(expect.objectContaining({ code: "opencode_model1_unconfigured" }));
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("model1"),
    })).toThrowError(expect.objectContaining({ code: "opencode_auth_mode_mismatch" }));
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "model1", model1Provider: providerFor("byok"),
      routeTable: [route({ billingModel: "model1" })],
    })).toThrowError(expect.objectContaining({ code: "opencode_auth_mode_mismatch" }));
  });

  it("row 2: removing the qualification check is caught — customer data class is refused via the resolver", () => {
    // Updated assertion (#14176): the refusal now comes from the single
    // resolver (reason qualification_unavailable), not a factory-local check.
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"), dataClass: "customer",
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "qualification_unavailable" }));
  });

  it("refuses a route whose register cell is not CONFIRMED and subscription providers outright", () => {
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      routeTable: [route({ registerCellState: "UNVERIFIED" })],
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "register_unverified" }));
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      providerId: "opencode", modelId: "opencode/big-pickle",
      routeTable: [route({ providerId: "opencode", modelId: "opencode/big-pickle" })],
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "subscription_provider" }));
  });

  it("env-shape routes fail closed typed at the factory (#14177)", () => {
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      routeTable: [route({ credentialShape: "env", proxyBaseUrl: undefined })],
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "credential_shape_env" }));
  });

  it("absent cap hook denies construction for every billing model (#14180)", () => {
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, capWithinLimit: undefined, authMode: "byok", byokProvider: providerFor("byok"),
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "cap_exceeded" }));
  });

  it("missing tenantBase/cwd fails closed typed — no silent /tmp default (#14178)", () => {
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, transport: undefined, tenantBase: undefined,
      authMode: "byok", byokProvider: providerFor("byok"),
    })).toThrowError(expect.objectContaining({ code: "opencode_tenant_base_unconfigured" }));
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, transport: undefined, cwd: undefined,
      authMode: "byok", byokProvider: providerFor("byok"),
    })).toThrowError(expect.objectContaining({ code: "opencode_tenant_base_unconfigured" }));
  });

  it("denial paths emit a route-decision event with enabled:false + reason (#14180)", () => {
    const events: unknown[] = [];
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      routeTable: [route({ registerCellState: "UNVERIFIED" })],
      onRouteDecision: (ev) => events.push(ev),
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable" }));
    expect(events).toEqual([expect.objectContaining({ enabled: false, reason: "register_unverified" })]);
  });

  it("derives auth mode from the persisted binding and rejects mismatches", () => {
    const factories = createOpencodeWebEngineFactoriesForBindingForTest({
      ...base, byokProvider: providerFor("byok"),
      binding: { engineId: "opencode", authMode: "byok" },
    });
    expect(factories.opencode).toBeTypeOf("function");
    expect(() => createOpencodeWebEngineFactoriesForBindingForTest({
      ...base, byokProvider: providerFor("byok"),
      binding: { engineId: "codex", authMode: "byok" },
    })).toThrowError(expect.objectContaining({ code: "opencode_binding_mismatch" }));
    expect(() => createOpencodeWebEngineFactoriesForBindingForTest({
      ...base, transport: {} as never,
      binding: { engineId: "opencode", authMode: "managed" },
    })).toThrowError(expect.objectContaining({ code: "opencode_auth_mode_invalid" }));
  });

  it("#14182 a caller-fabricated route OBJECT is not accepted: ids resolve against the production table (route_missing)", () => {
    const { routeTable: _seam, ...withoutSeam } = base;
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...withoutSeam, authMode: "byok", byokProvider: providerFor("byok"),
      // forged CONFIRMED route passed as a stray field — must be ignored
      route: route(),
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "route_missing" }));
  });

  // #14228 TD-F01: the factory→transport sandboxConfig pass-through is
  // pinned — a sibling-tenant branded config supplied to the factory must
  // reach the internally-constructed transport and refuse spawn typed
  // before any spawn. Deleting `sandboxConfig: options.sandboxConfig` in
  // the web-runtime internal makes factory construction throw
  // opencode_sandbox_config_invalid instead, reddening this row.
  it("#14228 factory forwards sandboxConfig to the constructed transport (sibling refuses pre-spawn)", async () => {
    const tmpBase = mkdtempSync(join(tmpdir(), "opencode-tdf01-"));
    try {
      const siblingConfig = buildOpencodeSandboxConfig(join(tmpBase, "ws-own"), { tenantBase: tmpBase, tenantKey: "tenant-2" });
      const spawnImpl = vi.fn(() => { throw new Error("must not spawn"); });
      let capturedTransport: { start: (...args: never[]) => AsyncIterable<unknown> } | undefined;
      const factories = createOpencodeWebEngineFactoriesForTest({
        ...base,
        transport: undefined,
        tenantBase: () => tmpBase,
        tenantKey: "tenant-1",
        cwd: tmpBase,
        authMode: "byok",
        byokProvider: providerFor("byok"),
        binaryPath: process.execPath,
        spawnImpl: spawnImpl as never,
        sandboxConfig: siblingConfig,
        createOpencode: ((transport: never) => { capturedTransport = transport; return {} as never; }) as never,
      });
      expect(factories.opencode).toBeTypeOf("function");
      factories.opencode!();
      expect(capturedTransport).toBeDefined();
      const lease = { accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" };
      await expect((async () => {
        for await (const _e of capturedTransport!.start({ runId: "run-tdf01" } as never, { text: "hi", attachmentIds: [] } as never, lease as never)) { /* drain */ }
      })()).rejects.toMatchObject({ code: "opencode_sandbox_deny_read_incomplete" });
      expect(spawnImpl).not.toHaveBeenCalled();
    } finally {
      rmSync(tmpBase, { recursive: true, force: true });
    }
  });

  // #14228 TD-R2-01: factory-level matching-config positive control — a
  // branded config for THIS tenantKey must reach spawn through the factory
  // (an always-refuse factory mutant reds here).
  it("#14228 TD-R2-01 factory matching-config positive control spawns via fake proc", async () => {
    const tmpBase = mkdtempSync(join(tmpdir(), "opencode-tdr201-"));
    try {
      const matchingConfig = buildOpencodeSandboxConfig(join(tmpBase, "ws-own"), { tenantBase: tmpBase, tenantKey: "tenant-1" });
      const script = "process.stdout.write(JSON.stringify({type:'text',part:{id:'p1',type:'text',text:'ok'}})+'\\n')";
      const spawnImpl = vi.fn((_cmd: string, _args: string[], opts: never) =>
        realSpawn(process.execPath, ["-e", script], opts));
      let capturedTransport: { start: (...args: never[]) => AsyncIterable<unknown> } | undefined;
      const factories = createOpencodeWebEngineFactoriesForTest({
        ...base,
        transport: undefined,
        tenantBase: () => tmpBase,
        tenantKey: "tenant-1",
        cwd: tmpBase,
        authMode: "byok",
        byokProvider: providerFor("byok"),
        binaryPath: process.execPath,
        spawnImpl: spawnImpl as never,
        sandboxConfig: matchingConfig,
        createOpencode: ((transport: never) => { capturedTransport = transport; return {} as never; }) as never,
      });
      expect(factories.opencode).toBeTypeOf("function");
      factories.opencode!();
      expect(capturedTransport).toBeDefined();
      const lease = { accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" };
      const events: unknown[] = [];
      for await (const e of capturedTransport!.start({ runId: "run-tdr201" } as never, { text: "hi", attachmentIds: [] } as never, lease as never)) events.push(e);
      expect(events).toContainEqual(expect.objectContaining({ payload: { type: "text", text: "ok" } }));
      expect(spawnImpl).toHaveBeenCalledTimes(1);
    } finally { rmSync(tmpBase, { recursive: true, force: true }); }
  });

  it("#14182 euTenant omission repro: CONFIRMED euEligible:false route + omitted euTenant denies residency, zero construction", () => {
    const { euTenant: _omit, ...withoutEu } = base;
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...withoutEu, authMode: "byok", byokProvider: providerFor("byok"),
      routeTable: [route({ euEligible: false })],
      euTenant: undefined as never,
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "residency" }));
    // explicit true denies the ineligible route; explicit false allows it
    expect(() => createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      routeTable: [route({ euEligible: false })], euTenant: true,
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "residency" }));
    expect(createOpencodeWebEngineFactoriesForTest({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      routeTable: [route({ euEligible: false })], euTenant: false,
    }).opencode).toBeTypeOf("function");
  });

  it("Stage-1 PR B W03/W06: OpenRouter BYOK synthetic fixture fails closed on EU/customer data and allows non-EU synthetic proxy fixture only", () => {
    const openrouterRoute = route({
      routeId: "fixture-openrouter-byok",
      providerId: "openrouter",
      modelId: "openrouter/deepseek/deepseek-v4.1-flash",
      billingModel: "byok",
      euEligible: false,
      credentialEnvVar: "OPENROUTER_API_KEY",
      credentialShape: "proxy",
      proxyBaseUrl: "http://127.0.0.1:4010/v1",
      egressHosts: ["127.0.0.1"],
    });
    const orProvider = {
      ...providerFor("byok"),
      acquire: vi.fn(async () => ({
        accessToken: "decoy-openrouter-tok",
        expiresAt: Date.now() + 60_000,
        credentialSource: "byok" as const,
        providerId: "openrouter",
      })),
    };
    const orBase = {
      ...base,
      providerId: "openrouter",
      modelId: "openrouter/deepseek/deepseek-v4.1-flash",
      authMode: "byok" as const,
      byokProvider: orProvider,
      routeTable: [openrouterRoute],
    };

    expect(() =>
      createOpencodeWebEngineFactoriesForTest({ ...orBase, euTenant: true }),
    ).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "residency" }));

    expect(() =>
      createOpencodeWebEngineFactoriesForTest({ ...orBase, euTenant: false, dataClass: "customer" }),
    ).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable", reason: "qualification_unavailable" }));

    expect(
      createOpencodeWebEngineFactoriesForTest({ ...orBase, euTenant: false }).opencode,
    ).toBeTypeOf("function");
  });
});
