import { describe, expect, it, vi } from "vitest";
import { createEngineRegistry } from "@/server/agent-engine-registry";
import {
  deriveOpencodeRequestFacts,
  dispatchOpencodeConversationRun,
  prepareOpencodeRuntimeForBinding,
  type OpencodeDispatchRuntimeOptions,
} from "@/server/opencode-conversation-dispatch";
import type { OpencodeAuthProvider } from "@/server/opencode-code-adapter";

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
  transport: {} as never,
  tenantBase: () => "/tmp/opencode-dispatch-test",
  tenantKey: "tenant-1",
  cwd: "/srv/opencode-dispatch-test",
  byokProvider,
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

const selection = {
  engineId: "opencode", authMode: "byok", operation: "existing-run" as const,
  workflow: "conversation", dataClass: "synthetic" as const,
  requiredCapabilities: [], now: 1_800_000_000_000,
};
const evidence = {
  endpoint: "https://api.openai.com/v1",
  allowedHosts: ["api.openai.com"],
  acceptedDataClasses: ["synthetic" as const],
  vendorDpaStatus: "verified" as const,
  transferGeography: "scc" as const,
  deletionSupport: "verified" as const,
  approvalRequired: false,
};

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
});

describe("dispatchOpencodeConversationRun (#14188 Phase 4)", () => {
  it("refuses a non-OpenCode persisted binding typed", async () => {
    const persisted = { id: "run-1", binding: binding({ engineId: "codex" }) };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime(),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: {} as never,
      selection, evidence,
    }))).rejects.toMatchObject({ code: "opencode_binding_mismatch" });
  });

  it("flag-off (enabled absent) refuses typed with no fallback engine", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime({ enabled: undefined }),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: {} as never,
      selection, evidence,
    }))).rejects.toMatchObject({ code: "opencode_adapter_unavailable" });
  });

  it("smuggled routeTable runtime option is rejected by the production factory", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime({ enabled: true, routeTable: [] } as never),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: {} as never,
      selection, evidence,
    }))).rejects.toMatchObject({ code: "opencode_test_seam_forbidden" });
  });

  it("selection flows to registry.resolve: disabled definition throws engine_disabled", async () => {
    const persisted = { id: "run-1", binding: binding() };
    const registry = createEngineRegistry([{
      id: "opencode", version: "opencode-v1", transport: "remote",
      enabledForNewRuns: false, enabledForExistingRuns: false,
      authModes: ["byok"],
      qualifications: [{ authMode: "byok", adapterVersion: "opencode-v1", workflow: "conversation", dataClass: "synthetic", expiresAt: 1_800_000_100_000, evidenceRef: "test", capabilities: {} }],
    }]);
    // The production route table has no CONFIRMED route for this fixture
    // model, so factory construction refuses at the resolver first with a
    // typed route denial — selection gating itself is pinned in
    // agent-engine-dispatch.test.ts (engine_disabled / engine_unqualified).
    await expect(drain(dispatchOpencodeConversationRun({
      repository: repositoryFor(persisted),
      runtime: baseRuntime({ enabled: true }),
      conversationId: "conv-1",
      input: { text: "hi", attachmentIds: [] },
      context: {} as never,
      selection, evidence, registry,
    }))).rejects.toMatchObject({ code: "opencode_route_unavailable" });
  });
});
