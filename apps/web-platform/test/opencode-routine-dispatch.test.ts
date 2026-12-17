import { describe, expect, it, vi } from "vitest";
import { dispatchOpencodeRoutineRun } from "@/server/opencode-routine-dispatch";
import type { OpencodeDispatchRuntimeOptions } from "@/server/opencode-conversation-dispatch";

const routineMocks = vi.hoisted(() => ({
  options: [] as unknown[],
  runtimeFactory: null as null | (() => unknown),
  evidenceOverride: null as null | (() => unknown),
}));
vi.mock("@/server/opencode-web-runtime", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/opencode-web-runtime")>();
  return {
    ...actual,
    createOpencodeWebEngineFactoriesForBindingPrepared: (
      ...args: Parameters<typeof actual.createOpencodeWebEngineFactoriesForBindingPrepared>
    ) => routineMocks.runtimeFactory
      ? routineMocks.runtimeFactory() as ReturnType<typeof actual.createOpencodeWebEngineFactoriesForBindingPrepared>
      : actual.createOpencodeWebEngineFactoriesForBindingPrepared(...args),
  };
});
vi.mock("@/server/opencode-conversation-dispatch", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/opencode-conversation-dispatch")>();
  return {
    ...actual,
    resolveReviewedOpencodeEgressEvidence: (
      ...args: Parameters<typeof actual.resolveReviewedOpencodeEgressEvidence>
    ) => routineMocks.evidenceOverride
      ? routineMocks.evidenceOverride() as ReturnType<typeof actual.resolveReviewedOpencodeEgressEvidence>
      : actual.resolveReviewedOpencodeEgressEvidence(...args),
  };
});
vi.mock("@/server/agent-engine-dispatch", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/agent-engine-dispatch")>();
  return {
    ...actual,
    dispatchRoutineEngineRun: (async function* (options: unknown) {
      routineMocks.options.push(options);
      yield { runId: "run-1", eventId: "e1", sequence: 1, payload: { type: "text", text: "ok" } };
    }) as never,
  };
});

// #14188 Phase 4: routine twin of opencode-conversation-dispatch.test.ts.

const baseRuntime = (over: Partial<OpencodeDispatchRuntimeOptions> = {}): OpencodeDispatchRuntimeOptions => ({
  userId: "user-1",
  providerId: "openai",
  modelId: "openai/gpt-synthetic#default",
  tenantBase: () => "/tmp/opencode-routine-test",
  tenantKey: "tenant-1",
  cwd: "/srv/opencode-routine-test",
  factLoaders: {
    loadEuTenant: async () => false,
    checkCapWithinLimit: async () => true,
  },
  ...over,
});

const binding = (over: Record<string, unknown> = {}) => ({
  workspaceId: "ws-1",
  execution: { kind: "routine" as const, routineId: "routine-1", routineRunId: "routine-run-1" },
  engineId: "opencode",
  authMode: "byok",
  adapterVersion: "opencode-v1",
  boundAt: "2026-12-15T00:00:00Z",
  ...over,
});

const repositoryFor = (persisted: unknown) => ({
  getRoutineRun: vi.fn().mockResolvedValue(persisted),
  getRun: vi.fn().mockResolvedValue(persisted),
  appendEvent: vi.fn(async () => undefined),
});

async function drain(gen: AsyncGenerator<unknown>): Promise<unknown[]> {
  const events: unknown[] = [];
  for await (const event of gen) events.push(event);
  return events;
}

const contextFor = (workspaceId = "ws-1") => ({
  runId: "run-1",
  binding: { workspaceId, execution: { kind: "routine" as const, routineId: "routine-1", routineRunId: "routine-run-1" }, engineId: "opencode", authMode: "byok", adapterVersion: "opencode-v1", boundAt: "2026-12-15T00:00:00Z" },
  idempotencyKey: "idem-1",
  signal: new AbortController().signal,
});

const baseOptions = (persisted: unknown, runtime: OpencodeDispatchRuntimeOptions) => ({
  repository: repositoryFor(persisted),
  runtime,
  routineId: "routine-1",
  routineRunId: "routine-run-1",
  input: { text: "hi", attachmentIds: [] },
  context: contextFor(),
});

describe("dispatchOpencodeRoutineRun (#14188 Phase 4)", () => {
  it("refuses a non-OpenCode persisted binding typed", async () => {
    const persisted = { id: "run-1", binding: binding({ engineId: "claude-code" }) };
    await expect(drain(dispatchOpencodeRoutineRun(baseOptions(persisted, baseRuntime()))))
      .rejects.toMatchObject({ code: "opencode_binding_mismatch" });
  });

  it("flag-off (enabled absent) refuses typed with no fallback engine", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeRoutineRun(baseOptions(persisted, baseRuntime({ enabled: undefined })))))
      .rejects.toMatchObject({ code: "opencode_adapter_unavailable" });
  });

  it("cap callback throw refuses typed before factory construction", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeRoutineRun(baseOptions(persisted, baseRuntime({
      enabled: true,
      factLoaders: {
        loadEuTenant: async () => false,
        checkCapWithinLimit: async () => { throw new Error("cap store down"); },
      },
    }))))).rejects.toMatchObject({ code: "opencode_cap_check_failed" });
  });

  it("refuses a persisted binding with no workspaceId typed (no caller substitution)", async () => {
    const persisted = { id: "run-1", binding: binding({ workspaceId: undefined }) };
    await expect(drain(dispatchOpencodeRoutineRun({
      ...baseOptions(persisted, baseRuntime()), workspaceId: "ws-1",
    } as never))).rejects.toMatchObject({ code: "opencode_binding_mismatch" });
  });

  it("refuses when persisted workspaceId differs from context binding workspaceId", async () => {
    const persisted = { id: "run-1", binding: binding({ workspaceId: "ws-other" }) };
    await expect(drain(dispatchOpencodeRoutineRun(baseOptions(persisted, baseRuntime()))))
      .rejects.toMatchObject({ code: "opencode_binding_mismatch" });
  });

  it("smuggled spawnImpl alone is rejected by production dispatch", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeRoutineRun(baseOptions(persisted, baseRuntime({
      enabled: true, spawnImpl: vi.fn(),
    } as never))))).rejects.toMatchObject({ code: "opencode_test_seam_forbidden" });
  });

  it("smuggled binaryPath runtime option is rejected by the production factory", async () => {
    const persisted = { id: "run-1", binding: binding() };
    await expect(drain(dispatchOpencodeRoutineRun(baseOptions(persisted, baseRuntime({
      enabled: true, binaryPath: "/tmp/evil/opencode",
    } as never))))).rejects.toMatchObject({ code: "opencode_test_seam_forbidden" });
  });
});

describe("OpenCode routine wrapper provenance (#14225 PATH-17)", () => {
  it("routine option type no longer accepts caller selection/evidence and derives workflow routine", async () => {
    const { readFileSync } = await import("fs");
    const { join } = await import("path");
    const src = readFileSync(join(__dirname, "..", "server", "opencode-routine-dispatch.ts"), "utf8");
    const start = src.indexOf("export interface OpencodeRoutineDispatchOptions");
    const block = src.slice(start, src.indexOf("}", start));
    expect(block).not.toMatch(/\bselection\s*:/);
    expect(block).not.toMatch(/\bevidence\s*:/);
    expect(src).toContain('workflow: "routine"');
    expect(src).toContain("resolveReviewedOpencodeEgressEvidence");
  });

  it("derives workflow routine selection and resolves evidence before dispatch", async () => {
    const persisted = { id: "run-1", binding: binding() };
    routineMocks.options.length = 0;
    routineMocks.runtimeFactory = () => ({ opencode: () => ({}) as never });
    routineMocks.evidenceOverride = () => ({
      endpoint: "https://api.openai.com/v1",
      allowedHosts: ["api.openai.com"],
      acceptedDataClasses: ["synthetic" as const],
      vendorDpaStatus: "verified" as const,
      transferGeography: "scc" as const,
      deletionSupport: "verified" as const,
      approvalRequired: false,
    });
    try {
      const events = await drain(dispatchOpencodeRoutineRun(baseOptions(persisted, baseRuntime({
        enabled: true, modelId: "openai/gpt-fixture",
      }))));
      expect(events).toHaveLength(1);
      const options = routineMocks.options[0] as {
        egress?: { selection?: { engineId?: string; workflow?: string; authMode?: string; dataClass?: string } };
      };
      expect(options.egress?.selection).toMatchObject({
        engineId: "opencode",
        workflow: "routine",
        authMode: "byok",
        dataClass: "synthetic",
      });
    } finally {
      routineMocks.runtimeFactory = null;
      routineMocks.evidenceOverride = null;
    }
  });
});
