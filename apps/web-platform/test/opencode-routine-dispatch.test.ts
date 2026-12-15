import { describe, expect, it, vi } from "vitest";
import { dispatchOpencodeRoutineRun } from "@/server/opencode-routine-dispatch";
import type { OpencodeDispatchRuntimeOptions } from "@/server/opencode-conversation-dispatch";
import type { OpencodeAuthProvider } from "@/server/opencode-code-adapter";

// #14188 Phase 4: routine twin of opencode-conversation-dispatch.test.ts.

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

const selection = {
  engineId: "opencode", authMode: "byok", operation: "existing-run" as const,
  workflow: "routine", dataClass: "synthetic" as const,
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
  selection, evidence,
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
