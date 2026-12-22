import { describe, test, expect, vi, beforeEach } from "vitest";
import { mockQueryChain } from "../helpers/mock-supabase";

// ---------------------------------------------------------------------------
// Mocks — vi.hoisted ensures these are available when vi.mock factories run
// ---------------------------------------------------------------------------

const { mockFrom, mockResolveInstallationId, mockIsCustomerInstallationBound } = vi.hoisted(() => ({
  mockFrom: vi.fn(),
  mockResolveInstallationId: vi.fn(),
  mockIsCustomerInstallationBound: vi.fn(),
}));

const TEST_USER = { id: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee" };
const TEAM_WS = "11111111-2222-4333-8444-555555555555";
const TEAM_ORG = "22222222-3333-4444-8555-666666666666";
const TEAM_OWNER = "33333333-4444-4555-8666-777777777777";

vi.mock("@/lib/supabase/server", () => ({
  createServiceClient: vi.fn(() => ({ from: mockFrom })),
}));

// Pass-through the rate-limit wrapper with a fixed authenticated user so the
// inner handler runs directly. The wrapper's auth/limiter behaviour is covered
// by test/with-user-rate-limit.test.ts.
vi.mock("@/server/with-user-rate-limit", () => ({
  withUserRateLimit:
    (handler: (req: Request, user: { id: string }) => Promise<Response>) =>
    (req: Request) =>
      handler(req, TEST_USER),
}));

vi.mock("@/server/kb-reader", () => ({
  buildTree: vi.fn(async () => ({ name: "knowledge-base", path: "", children: [] })),
}));

vi.mock("@/server/resolve-installation-id", () => ({
  resolveInstallationId: mockResolveInstallationId,
}));

vi.mock("@/server/github/customer-bindings", () => ({
  isCustomerInstallationBound: mockIsCustomerInstallationBound,
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
  mirrorWarnWithDebounce: vi.fn(),
}));

vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), warn: vi.fn(), error: vi.fn() },
}));

import { GET } from "@/app/api/kb/tree/route";
import { __resetRepoStatusCooldownForTests } from "@/lib/repo-status";

function makeRequest(): Request {
  return new Request("https://app.soleur.com/api/kb/tree");
}

const BASE_USER = {
  workspace_path: "/tmp/ws",
  workspace_status: "ready",
  repo_status: "ready",
  kb_sync_history: [],
};

function mockByTable(tables: Record<string, ReturnType<typeof mockQueryChain>>) {
  mockFrom.mockImplementation((table: string) => {
    const chain = tables[table];
    if (!chain) throw new Error(`unexpected table ${table}`);
    return chain;
  });
}

describe("GET /api/kb/tree — needsReconnect & connectionNotEligible", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    // Default: no workspace-scoped credential resolves (the #4706 silent-freeze
    // shape), and any resolved installation is bound unless overridden.
    mockResolveInstallationId.mockResolvedValue(null);
    mockIsCustomerInstallationBound.mockResolvedValue("bound");
    __resetRepoStatusCooldownForTests();
  });

  test("needsReconnect=true for ready repo with null user install AND no workspace credential (#4706 freeze)", async () => {
    mockFrom.mockReturnValue(
      mockQueryChain({ ...BASE_USER, github_installation_id: null }),
    );
    const res = await GET(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.needsReconnect).toBe(true);
    expect(body.connectionNotEligible).toBe(false);
    expect(body.tree).toBeTruthy();
    expect(mockResolveInstallationId).toHaveBeenCalledTimes(1);
    expect(mockResolveInstallationId).toHaveBeenCalledWith(
      TEST_USER.id,
      TEST_USER.id,
    );
  });

  test("needsReconnect=false and connectionNotEligible=false for ready repo with bound workspace credential", async () => {
    mockResolveInstallationId.mockResolvedValue(424242);
    mockFrom.mockReturnValue(
      mockQueryChain({ ...BASE_USER, github_installation_id: null }),
    );
    const res = await GET(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.needsReconnect).toBe(false);
    expect(body.connectionNotEligible).toBe(false);
  });

  test("solo owner with unbound installation returns connectionNotEligible=true and calls resolveInstallationId once", async () => {
    mockResolveInstallationId.mockResolvedValue(98765);
    mockIsCustomerInstallationBound.mockResolvedValue("unbound");
    mockFrom.mockReturnValue(mockQueryChain({ ...BASE_USER }));
    const res = await GET(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.needsReconnect).toBe(false);
    expect(body.connectionNotEligible).toBe(true);
    expect(mockResolveInstallationId).toHaveBeenCalledTimes(1);
    expect(mockResolveInstallationId).toHaveBeenCalledWith(
      TEST_USER.id,
      TEST_USER.id,
    );
  });

  test("solo owner with unknown binding state suppresses connectionNotEligible (false)", async () => {
    mockResolveInstallationId.mockResolvedValue(98765);
    mockIsCustomerInstallationBound.mockResolvedValue("unknown");
    mockFrom.mockReturnValue(mockQueryChain({ ...BASE_USER }));
    const res = await GET(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.needsReconnect).toBe(false);
    expect(body.connectionNotEligible).toBe(false);
  });

  test("team workspace owner with unbound installation returns connectionNotEligible=true while keeping lastSync=null and needsReconnect=false", async () => {
    mockResolveInstallationId.mockResolvedValue(77777);
    mockIsCustomerInstallationBound.mockResolvedValue("unbound");
    mockByTable({
      user_session_state: mockQueryChain({ current_workspace_id: TEAM_WS }),
      workspace_members: mockQueryChain({ user_id: TEST_USER.id, role: "owner" }),
      workspaces: mockQueryChain({ repo_status: "ready", organization_id: TEAM_ORG }),
      organizations: mockQueryChain({ owner_user_id: TEST_USER.id }),
      users: mockQueryChain({ workspace_status: "ready" }),
    });
    const res = await GET(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.lastSync).toBeNull();
    expect(body.needsReconnect).toBe(false);
    expect(body.connectionNotEligible).toBe(true);
    expect(mockResolveInstallationId).toHaveBeenCalledTimes(1);
    expect(mockResolveInstallationId).toHaveBeenCalledWith(TEST_USER.id, TEAM_WS);
  });

  test("team workspace non-owner member returns connectionNotEligible=false without querying binding state (ADR-044 Q2)", async () => {
    mockResolveInstallationId.mockResolvedValue(77777);
    mockIsCustomerInstallationBound.mockResolvedValue("unbound");
    mockByTable({
      user_session_state: mockQueryChain({ current_workspace_id: TEAM_WS }),
      workspace_members: mockQueryChain({ user_id: TEST_USER.id, role: "member" }),
      workspaces: mockQueryChain({ repo_status: "ready", organization_id: TEAM_ORG }),
      organizations: mockQueryChain({ owner_user_id: TEAM_OWNER }),
      users: mockQueryChain({ workspace_status: "ready" }),
    });
    const res = await GET(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.lastSync).toBeNull();
    expect(body.needsReconnect).toBe(false);
    expect(body.connectionNotEligible).toBe(false);
    expect(mockResolveInstallationId).not.toHaveBeenCalled();
    expect(mockIsCustomerInstallationBound).not.toHaveBeenCalled();
  });

  test("DB error reading workspace_members fails closed to HTTP 503", async () => {
    mockByTable({
      user_session_state: mockQueryChain({ current_workspace_id: TEAM_WS }),
      workspace_members: mockQueryChain(null, { message: "db error" }),
    });
    const res = await GET(makeRequest());
    expect(res.status).toBe(503);
  });

  test("not_connected short-circuits to 404 (no needsReconnect)", async () => {
    mockFrom.mockReturnValue(
      mockQueryChain({
        ...BASE_USER,
        repo_status: "not_connected",
        github_installation_id: null,
      }),
    );
    const res = await GET(makeRequest());
    expect(res.status).toBe(404);
  });
});
