import { describe, expect, it, vi } from "vitest";
import { createReviewedEngineAdapter } from "@/server/agent-engine-adapter-factory";
import { createEngineRegistry } from "@/server/agent-engine-registry";
import type { EngineSelection } from "@/server/agent-engine-contract";
import { createOpencodeAuthBoundary, createOpencodeCodeAdapter } from "@/server/opencode-code-adapter";

const qualifiedSelection: EngineSelection = {
  engineId: "grok-build",
  authMode: "managed",
  operation: "new-run",
  workflow: "interactive",
  dataClass: "synthetic",
  requiredCapabilities: ["streaming"],
  now: 1_800_000_000_000,
};

describe("reviewed engine adapter factory", () => {
  it("creates only enabled reviewed engines", () => {
    const claude = {} as never;
    expect(createReviewedEngineAdapter("claude-code", { "claude-code": () => claude })).toBe(claude);
    expect(() => createReviewedEngineAdapter("codex", { codex: vi.fn() })).toThrowError("engine_disabled");
  });

  it("fails closed for unknown engines and missing factories", () => {
    expect(() => createReviewedEngineAdapter("grok-build", {})).toThrowError("engine_unknown");
    expect(() => createReviewedEngineAdapter("claude-code", {})).toThrowError("adapter_unavailable");
  });

  it("can resolve an enabled future engine from an injected reviewed registry", () => {
    const future = {} as never;
    const registry = createEngineRegistry([{
      id: "grok-build",
      version: "grok-build-v1",
      transport: "remote",
      enabledForNewRuns: true,
      enabledForExistingRuns: true,
      authModes: ["managed"],
      qualifications: [],
    }]);

    expect(createReviewedEngineAdapter(
      "grok-build",
      { "grok-build": () => future },
      "new-run",
      registry,
    )).toBe(future);
  });

  it("requires a qualified selection when one is supplied", () => {
    const future = {} as never;
    const registry = createEngineRegistry([{
      id: "grok-build",
      version: "grok-build-v1",
      transport: "remote",
      enabledForNewRuns: true,
      enabledForExistingRuns: true,
      authModes: ["managed"],
      qualifications: [{
        authMode: "managed",
        adapterVersion: "grok-build-v1",
        workflow: "interactive",
        dataClass: "synthetic",
        expiresAt: qualifiedSelection.now + 60_000,
        evidenceRef: "qualification/grok-synthetic",
        capabilities: { streaming: "verified" },
      }],
    }]);
    expect(createReviewedEngineAdapter(
      "grok-build",
      { "grok-build": () => future },
      "new-run",
      registry,
      qualifiedSelection,
    )).toBe(future);

    expect(() => createReviewedEngineAdapter(
      "grok-build",
      { "grok-build": () => future },
      "new-run",
      registry,
      { ...qualifiedSelection, dataClass: "customer" },
    )).toThrowError("engine_unqualified");
  });

  it("fails closed when qualification is requested from a get-only registry", () => {
    const registry = { get: createEngineRegistry([{
      id: "grok-build",
      version: "grok-build-v1",
      transport: "remote",
      enabledForNewRuns: true,
      enabledForExistingRuns: true,
      authModes: ["managed"],
      qualifications: [],
    }]).get };
    expect(() => createReviewedEngineAdapter(
      "grok-build",
      { "grok-build": () => ({} as never) },
      "new-run",
      registry,
      qualifiedSelection,
    )).toThrowError("engine_qualification_unavailable");
  });

  it("rejects a selection whose operation differs from the factory operation", () => {
    const registry = createEngineRegistry([{
      id: "grok-build",
      version: "grok-build-v1",
      transport: "remote",
      enabledForNewRuns: true,
      enabledForExistingRuns: true,
      authModes: ["managed"],
      qualifications: [],
    }]);
    expect(() => createReviewedEngineAdapter(
      "grok-build",
      { "grok-build": () => ({} as never) },
      "existing-run",
      registry,
      qualifiedSelection,
    )).toThrowError("engine_selection_operation_mismatch");
  });
});

describe("reviewed engine adapter factory — OpenCode hardening (#14225)", () => {
  const opencodeSelection: EngineSelection = {
    engineId: "opencode",
    authMode: "byok",
    operation: "new-run",
    workflow: "interactive",
    dataClass: "synthetic",
    requiredCapabilities: [],
    now: 1_800_000_000_000,
  };
  const enabledOpencodeRegistry = () => createEngineRegistry([{
    id: "opencode",
    version: "opencode-v1",
    transport: "remote",
    enabledForNewRuns: true,
    enabledForExistingRuns: true,
    authModes: ["byok"],
    qualifications: [{
      authMode: "byok",
      adapterVersion: "opencode-v1",
      workflow: "interactive",
      dataClass: "synthetic",
      expiresAt: opencodeSelection.now + 60_000,
      evidenceRef: "qualification/opencode-synthetic",
      capabilities: {},
    }],
  }]);
  const brandedAdapter = () => createOpencodeCodeAdapter({
    start: vi.fn(async function* () { yield* []; }),
    continue: vi.fn(async function* () { yield* []; }),
    cancel: vi.fn().mockResolvedValue("confirmed" as const),
    reconcile: vi.fn().mockResolvedValue("failed" as const),
    resumeFromCursor: vi.fn(async function* () { yield* []; }),
    respondToApproval: vi.fn().mockResolvedValue(undefined),
    erase: vi.fn().mockResolvedValue("confirmed" as const),
    dispose: vi.fn().mockResolvedValue(undefined),
  }, createOpencodeAuthBoundary({
    mode: "byok",
    acquire: vi.fn(async () => ({ accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" })),
    refresh: vi.fn(),
    logout: vi.fn(async () => undefined),
  }));

  it("refuses selection-less OpenCode resolution with engine_selection_required before registry.get", () => {
    const factory = vi.fn(() => brandedAdapter());
    const registry = enabledOpencodeRegistry();
    const getSpy = vi.spyOn(registry, "get");
    expect(() => createReviewedEngineAdapter(
      "opencode",
      { opencode: factory },
      "new-run",
      registry,
    )).toThrowError(expect.objectContaining({
      message: "engine_selection_required",
      code: "opencode_adapter_selection_required",
    }));
    expect(getSpy).not.toHaveBeenCalled();
    expect(factory).not.toHaveBeenCalled();
  });

  it("refuses an untrusted plain adapter from a rogue factory for OpenCode", () => {
    expect(() => createReviewedEngineAdapter(
      "opencode",
      { opencode: () => ({}) as never },
      "new-run",
      enabledOpencodeRegistry(),
      opencodeSelection,
    )).toThrowError(expect.objectContaining({
      message: "opencode_adapter_untrusted",
      code: "opencode_adapter_untrusted",
    }));
  });

  it("accepts a branded OpenCode adapter with a qualified selection and leaves Claude/Codex unchanged", () => {
    const adapter = brandedAdapter();
    expect(createReviewedEngineAdapter(
      "opencode",
      { opencode: () => adapter },
      "new-run",
      enabledOpencodeRegistry(),
      opencodeSelection,
    )).toBe(adapter);
    const claude = {} as never;
    expect(createReviewedEngineAdapter("claude-code", { "claude-code": () => claude })).toBe(claude);
  });
});
