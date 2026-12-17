import { describe, expect, it, vi } from "vitest";
import { withProductionEnv } from "./helpers/opencode-test-env";
import { createEngineRegistry } from "@/server/agent-engine-registry";
import {
  buildOpencodeWrapperProvenance,
  deriveOpencodeRequestFacts,
  dispatchOpencodeConversationRun,
  prepareOpencodeRuntimeForBinding,
  type OpencodeDispatchRuntimeOptions,
} from "@/server/opencode-conversation-dispatch";
import {
  resolveReviewedOpencodeEgressEvidence,
  resolveReviewedOpencodeEgressEvidenceForTest,
} from "@/server/opencode-egress-evidence";
import type { OpencodeAuthProvider } from "@/server/opencode-code-adapter";

const runtimeFactoryOverride = vi.hoisted(() => ({ factory: null as null | (() => unknown) }));
const evidenceLookupOverride = vi.hoisted(() => ({
  inputs: [] as unknown[],
  handler: null as null | ((input: unknown) => unknown),
}));
const dispatchCapture = vi.hoisted(() => ({ options: [] as unknown[] }));
vi.mock("@/server/opencode-web-runtime", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/opencode-web-runtime")>();
  return {
    ...actual,
    createOpencodeWebEngineFactoriesForBindingPrepared: (
      ...args: Parameters<typeof actual.createOpencodeWebEngineFactoriesForBindingPrepared>
    ) => runtimeFactoryOverride.factory
      ? runtimeFactoryOverride.factory() as ReturnType<typeof actual.createOpencodeWebEngineFactoriesForBindingPrepared>
      : actual.createOpencodeWebEngineFactoriesForBindingPrepared(...args),
  };
});
vi.mock("@/server/opencode-egress-evidence", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/opencode-egress-evidence")>();
  return {
    ...actual,
    resolveReviewedOpencodeEgressEvidence: (
      ...args: Parameters<typeof actual.resolveReviewedOpencodeEgressEvidence>
    ) => {
      evidenceLookupOverride.inputs.push(args[0]);
      return evidenceLookupOverride.handler
        ? evidenceLookupOverride.handler(args[0]) as ReturnType<typeof actual.resolveReviewedOpencodeEgressEvidence>
        : actual.resolveReviewedOpencodeEgressEvidence(...args);
    },
  };
});
vi.mock("@/server/agent-engine-dispatch", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/agent-engine-dispatch")>();
  return {
    ...actual,
    dispatchConversationEngineRun: (async function* (options: unknown) {
      dispatchCapture.options.push(options);
      yield { runId: "run-1", eventId: "e1", sequence: 1, payload: { type: "text", text: "ok" } };
    }) as never,
  };
});

// #14188 Phase 4: production dispatch caller mirroring the Codex wrapper.
// Happy-path end-to-end dispatch through a CONFIRMED fixture route cannot
// run against the production factory by design (no CONFIRMED production
// route exists); synthetic-fixture happy paths stay at the
// dispatchConversationEngineRun level (agent-engine-dispatch.test.ts).

const byokProvider: OpencodeAuthProvider = {
  mode: "byok",
  acquire: vi.fn(async () => ({ accessToken: "synthetic-tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" })),
  refresh: vi.fn(async () => ({ accessToken: "synthetic-tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" })),
  logout: vi.fn(async () => undefined),
};

const baseRuntime = (over: Partial<OpencodeDispatchRuntimeOptions> = {}): OpencodeDispatchRuntimeOptions => ({
  userId: "user-1",
  providerId: "openai",
  modelId: "openai/gpt-synthetic#default",
  tenantBase: () => "/tmp/opencode-dispatch-test",
  tenantKey: "tenant-1",
  cwd: "/srv/opencode-dispatch-test",
  factLoaders: {
    loadEuTenant: async () => false,
    checkCapWithinLimit: async () => true,
  },
  ...over,
});

const binding = (over: Record<string, unknown> = {}) => ({
  workspaceId: "ws-1",
  execution: { kind: "conversation" as const, conversationId: "conv-1" },
  engineId: "opencode",
  authMode: "byok",
  adapterVersion: "opencode-v1",
  boundAt: "2026-12-15T00:00:00Z",
  ...over,
});

const repositoryFor = (persisted: unknown) => ({
  getConversationRun: vi.fn().mockResolvedValue(persisted),
  getRun: vi.fn().mockResolvedValue(persisted),
  appendEvent: vi.fn(async () => undefined),
});

const contextFor = (workspaceId = "ws-1") => ({
  runId: "run-1",
  binding: { workspaceId, execution: { kind: "conversation" as const, conversationId: "conv-1" }, engineId: "opencode", authMode: "byok", adapterVersion: "opencode-v1", boundAt: "2026-12-15T00:00:00Z" },
  idempotencyKey: "idem-1",
  signal: new AbortController().signal,
});

async function drain(gen: AsyncGenerator<unknown>): Promise<unknown[]> {
  const events: unknown[] = [];
  for await (const event of gen) events.push(event);
  return events;
}

describe("deriveOpencodeRequestFacts (#14188 Phase 2)", () => {
  it("production defaults fail closed: euTenant true, capWithinLimit false", async () => {
    const facts = await deriveOpencodeRequestFacts("ws-1");
    expect(facts).toEqual(expect.objectContaining({ euTenant: true, capWithinLimit: false }));
  });

  it("cap callback throw refuses typed, never within-limit", async () => {
    await expect(deriveOpencodeRequestFacts("ws-1", {
      checkCapWithinLimit: async () => { throw new Error("cap store down"); },
    })).rejects.toMatchObject({ code: "opencode_cap_check_failed" });
  });

  it("non-boolean loader output refuses before construction", async () => {
    await expect(deriveOpencodeRequestFacts("ws-1", {
      loadEuTenant: async () => undefined as never,
    })).rejects.toMatchObject({ code: "opencode_request_facts_invalid" });
  });

  it("prepared runtime carries derived booleans from the loaders", async () => {
    const prepared = await prepareOpencodeRuntimeForBinding(
      baseRuntime({ factLoaders: { loadEuTenant: async () => true, checkCapWithinLimit: async () => false } }),
      { engineId: "opencode", authMode: "byok" },
      "ws-1",
    );
    expect(prepared.euTenant).toBe(true);
    expect(prepared.capWithinLimit).toBe(false);
  });

  // #14223 TD-02: derived cap feeds the Model-1 lease (single derivation).
  const preparedModel1 = (checkCapWithinLimit: () => Promise<boolean>) => prepareOpencodeRuntimeForBinding(
    baseRuntime({
      providerId: "openai",
      factLoaders: {
        loadEuTenant: async () => false,
        checkCapWithinLimit: vi.fn(checkCapWithinLimit),
        loadModel1Key: async () => "synthetic-model1-key",
      },
    }),
    { engineId: "opencode", authMode: "model1" },
    "ws-1",
  );

  it("cap false: prepared Model-1 lease acquire refuses typed", async () => {
    const prepared = await preparedModel1(async () => false);
    await expect(prepared.model1Provider!.acquire()).rejects.toMatchObject({ code: "opencode_cap_exceeded" });
  });

  it("cap throw: derivation refuses typed before any lease can acquire", async () => {
    await expect(preparedModel1(async () => { throw new Error("cap store down"); }))
      .rejects.toMatchObject({ code: "opencode_cap_check_failed" });
  });

  it("cap true control: prepared Model-1 lease acquire succeeds", async () => {
    const prepared = await preparedModel1(async () => true);
    await expect(prepared.model1Provider!.acquire()).resolves.toMatchObject({ accessToken: "synthetic-model1-key", credentialSource: "model1" });
  });

  it("cap derivation is single: loader runs once across resolver snapshot and lease acquire", async () => {
    let calls = 0;
    const prepared = await preparedModel1(async () => { calls += 1; return true; });
    await prepared.model1Provider!.acquire();
    await prepared.model1Provider!.acquire();
    expect(calls).toBe(1);
  });

  it("smuggled model1Provider in dispatch runtime is rejected in prepare", async () => {
    await expect(prepareOpencodeRuntimeForBinding(
      baseRuntime({ model1Provider: byokProvider, factLoaders: { loadEuTenant: async () => false, checkCapWithinLimit: async () => true } } as never),
      { engineId: "opencode", authMode: "model1" },
      "ws-1",
    )).rejects.toMatchObject({ code: "opencode_test_seam_forbidden" });
  });

  it.each([
    ["transport", { transport: {} as never }],
    ["spawnImpl", { spawnImpl: vi.fn() }],
    ["byokProvider", { byokProvider }],
    ["createOpencode", { createOpencode: vi.fn(() => ({}) as never) }],
  ])("smuggled %s in dispatch runtime is rejected in prepare", async (_label, seam) => {
    await expect(prepareOpencodeRuntimeForBinding(
      baseRuntime(seam as never),
      { engineId: "opencode", authMode: "byok" },
      "ws-1",
    )).rejects.toMatchObject({ code: "opencode_test_seam_forbidden" });
  });

  // #14220: dispatch-path sandbox config deny-reads roots bound to persisted workspaceId.
  it("prepared sandboxConfig deny-reads every root derived for the persisted workspace (tenantKey bound)", async () => {
    const { createOpencodeTenantRoots } = await import("@/server/opencode-launcher");
    const prepared = await prepareOpencodeRuntimeForBinding(baseRuntime(), { engineId: "opencode", authMode: "byok" }, "ws-1");
    expect(prepared.tenantKey).toBe("ws-1");
    expect(prepared.sandboxConfig).toBeDefined();
    const roots = createOpencodeTenantRoots("/tmp/opencode-dispatch-test", "ws-1");
    for (const root of [roots.tenantRoot, roots.home, roots.configHome, roots.dataHome, roots.cacheHome, roots.stateHome, roots.configDir, roots.dataDir]) {
      expect(prepared.sandboxConfig!.filesystem.denyRead, root).toContain(root);
    }
    const sibling = createOpencodeTenantRoots("/tmp/opencode-dispatch-test", "ws-2");
    expect(prepared.sandboxConfig!.filesystem.denyRead).not.toContain(sibling.tenantRoot);
  });
});

describe("dispatchOpencodeConversationRun (#14188 Phase 4)", () => {
  it("refuses a non-OpenCode persisted binding typed", async () => {
    const persisted = { id: "run-1", binding: binding({ engineId: "codex" }) };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime(),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: contextFor(),
    }))).rejects.toMatchObject({ code: "opencode_binding_mismatch" });
  });

  it("flag-off (enabled absent) refuses typed with no fallback engine", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime({ enabled: undefined }),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: contextFor(),
    }))).rejects.toMatchObject({ code: "opencode_adapter_unavailable" });
  });

  it("smuggled routeTable runtime option is rejected by the production factory", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime({ enabled: true, routeTable: [] } as never),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: contextFor(),
    }))).rejects.toMatchObject({ code: "opencode_test_seam_forbidden" });
  });

  it("refuses a persisted binding with no workspaceId typed (no caller substitution)", async () => {
    const persisted = { id: "run-1", binding: binding({ workspaceId: undefined }) };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime(),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: contextFor("ws-1"),
    } as never))).rejects.toMatchObject({ code: "opencode_binding_mismatch" });
  });

  it("refuses when persisted workspaceId differs from context binding workspaceId", async () => {
    const persisted = { id: "run-1", binding: binding({ workspaceId: "ws-other" }) };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime(),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: contextFor("ws-1"),
    }))).rejects.toMatchObject({ code: "opencode_binding_mismatch" });
  });

  it("refuses a persisted binding with an invalid authMode typed before derivation", async () => {
    const persisted = { id: "run-1", binding: binding({ authMode: "managed" }) };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime(),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: contextFor(),
    }))).rejects.toMatchObject({ code: "opencode_auth_mode_invalid" });
  });

  it("wrapper derives conversation selection and passes exact identity to the evidence lookup", async () => {
    const persisted = { id: "run-1", binding: binding() };
    const evidence = {
      endpoint: "https://api.openai.com/v1",
      allowedHosts: ["api.openai.com"],
      acceptedDataClasses: ["synthetic" as const],
      vendorDpaStatus: "verified" as const,
      transferGeography: "scc" as const,
      deletionSupport: "verified" as const,
      approvalRequired: false,
    };
    runtimeFactoryOverride.factory = () => ({ opencode: () => ({}) as never });
    evidenceLookupOverride.inputs.length = 0;
    evidenceLookupOverride.handler = () => evidence;
    dispatchCapture.options.length = 0;
    try {
      const events = await drain(dispatchOpencodeConversationRun({
        repository: repositoryFor(persisted),
        runtime: baseRuntime({ enabled: true, modelId: "openai/gpt-fixture" }),
        conversationId: "conv-1",
        input: { text: "hi", attachmentIds: [] },
        context: contextFor(),
      }));
      expect(events).toHaveLength(1);
      expect(evidenceLookupOverride.inputs).toEqual([{
        providerId: "openai",
        modelId: "openai/gpt-fixture",
        authMode: "byok",
        dataClass: "synthetic",
      }]);
      const options = dispatchCapture.options[0] as {
        egress?: { selection?: { engineId?: string; workflow?: string; authMode?: string; dataClass?: string }; evidence?: unknown };
      };
      expect(options.egress?.selection).toMatchObject({
        engineId: "opencode",
        workflow: "conversation",
        authMode: "byok",
        dataClass: "synthetic",
      });
      expect(options.egress?.evidence).toEqual(evidence);
    } finally {
      runtimeFactoryOverride.factory = null;
      evidenceLookupOverride.handler = null;
    }
  });

  it("wrapper fails closed with opencode_egress_evidence_unavailable before dispatch when no reviewed record exists", async () => {
    const persisted = { id: "run-1", binding: binding() };
    runtimeFactoryOverride.factory = () => ({ opencode: () => ({}) as never });
    try {
      await expect(drain(dispatchOpencodeConversationRun({
        repository: repositoryFor(persisted),
        runtime: baseRuntime({ enabled: true, modelId: "openai/gpt-fixture" }),
        conversationId: "conv-1",
        input: { text: "hi", attachmentIds: [] },
        context: contextFor(),
      }))).rejects.toMatchObject({ code: "opencode_egress_evidence_unavailable" });
    } finally {
      runtimeFactoryOverride.factory = null;
    }
  });

  it("fixture model refuses at the production resolver before dispatch (selection gating pinned in agent-engine-dispatch.test.ts)", async () => {
    const persisted = { id: "run-1", binding: binding() };
    const registry = createEngineRegistry([{
      id: "opencode", version: "opencode-v1", transport: "remote",
      enabledForNewRuns: false, enabledForExistingRuns: false,
      authModes: ["byok"],
      qualifications: [{ authMode: "byok", adapterVersion: "opencode-v1", workflow: "conversation", dataClass: "synthetic", expiresAt: 1_800_000_100_000, evidenceRef: "test", capabilities: {} }],
    }]);
    // The production route table has no candidate row for this fixture
    // model (route_missing: candidate lookup fails before blockers), so
    // factory construction refuses at the resolver first with a typed
    // route denial — selection gating itself is pinned in
    // agent-engine-dispatch.test.ts (engine_disabled / engine_unqualified).
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime({ enabled: true }),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: contextFor(),
      registry,
    }))).rejects.toMatchObject({ code: "opencode_route_unavailable", reason: "route_missing" });
  });
});

describe("OpenCode reviewed egress evidence lookup (#14225 PATH-17)", () => {
  const productionInput = {
    providerId: "openai",
    modelId: "openai/gpt-fixture",
    authMode: "byok" as const,
    dataClass: "synthetic" as const,
  };
  const fixtureRecord = {
    routeId: "opencode-openai-byok",
    dataClass: "synthetic" as const,
    endpoint: "https://api.openai.com/v1",
    vendorDpaStatus: "verified" as const,
    transferGeography: "scc" as const,
    deletionSupport: "verified" as const,
    approvalRequired: false,
  };

  it("production lookup fails closed with opencode_egress_evidence_unavailable when no reviewed record exists", () => {
    expect(() => resolveReviewedOpencodeEgressEvidence(productionInput))
      .toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
  });

  it("production lookup fails closed for an unknown route identity", () => {
    expect(() => resolveReviewedOpencodeEgressEvidence({
      providerId: "openai", modelId: "openai/not-a-route", authMode: "byok", dataClass: "synthetic",
    })).toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
  });

  it("ForTest fixture lookup resolves only with a matching routeId + dataClass and valid host/fields", () => {
    const evidence = resolveReviewedOpencodeEgressEvidenceForTest(productionInput, [fixtureRecord]);
    expect(evidence).toEqual(expect.objectContaining({
      endpoint: "https://api.openai.com/v1",
      allowedHosts: ["api.openai.com"],
      acceptedDataClasses: ["synthetic"],
      vendorDpaStatus: "verified",
      transferGeography: "scc",
      deletionSupport: "verified",
    }));
    expect(() => resolveReviewedOpencodeEgressEvidenceForTest(productionInput, []))
      .toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
    expect(() => resolveReviewedOpencodeEgressEvidenceForTest(productionInput, [
      { ...fixtureRecord, endpoint: "https://evil.example/v1" },
    ])).toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
    expect(() => resolveReviewedOpencodeEgressEvidenceForTest(productionInput, [
      { ...fixtureRecord, dataClass: "customer" as const },
    ])).toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
    expect(() => resolveReviewedOpencodeEgressEvidenceForTest(productionInput, [
      { ...fixtureRecord, vendorDpaStatus: "unverified" as const },
    ])).toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
  });

  it("shared provenance helper derives selection and lookup identity for both workflows", () => {
    const conversation = buildOpencodeWrapperProvenance({
      workflow: "conversation",
      providerId: "openai",
      modelId: "openai/gpt-fixture",
      authMode: "byok",
      dataClass: "synthetic",
      now: 1_800_000_000_000,
    });
    expect(conversation.selection).toEqual({
      engineId: "opencode",
      authMode: "byok",
      operation: "existing-run",
      workflow: "conversation",
      dataClass: "synthetic",
      requiredCapabilities: [],
      now: 1_800_000_000_000,
    });
    expect(conversation.evidenceInput).toEqual({
      providerId: "openai",
      modelId: "openai/gpt-fixture",
      authMode: "byok",
      dataClass: "synthetic",
    });
    const routine = buildOpencodeWrapperProvenance({
      workflow: "routine",
      providerId: "openai",
      modelId: "openai/gpt-fixture",
      authMode: "byok",
      dataClass: "synthetic",
    });
    expect(routine.selection.workflow).toBe("routine");
    expect(routine.evidenceInput).toEqual(conversation.evidenceInput);
  });

  it("ForTest evidence helper refuses outside a test environment", () => {
    expect(() => withProductionEnv(() =>
      resolveReviewedOpencodeEgressEvidenceForTest(productionInput, [fixtureRecord])))
      .toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
  });

});
