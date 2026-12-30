import { beforeEach, describe, expect, it, vi } from "vitest";

const { getUser, getDefault, getAuthMode, workspace, identity, enumerate, derive } = vi.hoisted(() => ({
  getUser: vi.fn(),
  getDefault: vi.fn(),
  getAuthMode: vi.fn(),
  workspace: vi.fn(),
  identity: vi.fn(),
  enumerate: vi.fn(),
  derive: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({ auth: { getUser }, from: vi.fn() }),
}));
vi.mock("@/server/workspace-resolver", () => ({ readWorkspaceIdFromDb: workspace }));
vi.mock("@/lib/feature-flags/identity", () => ({ resolveIdentity: identity }));
vi.mock("@/server/agent-engine-persistence", () => ({
  AgentEnginePersistenceRepository: class {
    getDefaultEngine = getDefault;
    getDefaultAuthMode = getAuthMode;
    getCodexAuthMode = vi.fn().mockResolvedValue("api-key");
    setDefaultEngine = vi.fn();
  },
}));
vi.mock("@/server/opencode-route-config", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/opencode-route-config")>()),
  enumerateOpencodeEligibility: enumerate,
}));
vi.mock("@/server/opencode-conversation-dispatch", () => ({
  deriveOpencodeRequestFacts: derive,
}));

import { GET } from "@/app/api/dashboard/settings/agent-engine/route";

const row = (over: Record<string, unknown>) => ({
  routeId: "r-1", providerId: "openai", modelId: "openai/gpt-synthetic#default",
  billingModel: "byok", eligible: false, reason: "register_unverified",
  registerCellState: "UNVERIFIED", blockers: ["register_unverified"], ...over,
});

beforeEach(() => {
  for (const fn of [getUser, getDefault, getAuthMode, workspace, identity, enumerate, derive]) fn.mockReset();
  getUser.mockResolvedValue({ data: { user: { id: "user-1" } } });
  workspace.mockResolvedValue("ws-1");
  identity.mockResolvedValue({ userId: "user-1", role: "prd", orgId: "org-1" });
  getDefault.mockResolvedValue("claude-code");
  getAuthMode.mockResolvedValue("managed");
  derive.mockResolvedValue({ euTenant: true, capWithinLimit: false, capCallback: async () => false });
});

describe("settings GET OpenCode eligibility semantics (#14222/#14224)", () => {
  it("mixed rows: no engine-level eligibilityDenyReason when any route is eligible", async () => {
    enumerate.mockReturnValue([row({ routeId: "r-ok", eligible: true, reason: undefined, blockers: [] }), row({})]);
    const response = await GET(new Request("http://localhost/test"));
    expect(response!.status).toBe(200);
    const body = await response!.json();
    expect(body.codexAuthMode).toBe("api-key");
    expect(body.defaultAuthMode).toBe("managed");
    const opencode = body.engines.find((e: { id: string }) => e.id === "opencode");
    expect(opencode).not.toHaveProperty("eligibilityDenyReason");
    expect(opencode.routeEligibilityContext).toEqual({ euTenant: true, capWithinLimit: false, dataClass: "synthetic" });
  });

  it("derivation failure scopes to the OpenCode row; other engines still return 200", async () => {
    derive.mockRejectedValue(new Error("cap store down"));
    const response = await GET(new Request("http://localhost/test"));
    expect(response!.status).toBe(200);
    const body = await response!.json();
    expect(body.engines).toEqual(expect.arrayContaining([
      expect.objectContaining({ id: "claude-code" }),
      expect.objectContaining({ id: "codex" }),
    ]));
    const opencode = body.engines.find((e: { id: string }) => e.id === "opencode");
    expect(opencode.eligibilityDenyReason).toBe("derivation_failed");
    expect(opencode).not.toHaveProperty("routeEligibility");
    expect(enumerate).not.toHaveBeenCalled();
  });
});
