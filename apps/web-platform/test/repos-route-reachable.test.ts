import { describe, test, expect, vi, beforeEach } from "vitest";

const mockGetUser = vi.fn();
const mockServiceFrom = vi.fn();
const mockAdminGetUserById = vi.fn();
const mockListInstallationRepos = vi.fn();
const mockResolveReachable = vi.fn();
const { mockFilterBoundInstallationIds, mockReportSilentFallback } = vi.hoisted(() => ({
  mockFilterBoundInstallationIds: vi.fn(),
  mockReportSilentFallback: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({ auth: { getUser: mockGetUser } }),
  createServiceClient: () => ({
    from: mockServiceFrom,
    auth: { admin: { getUserById: mockAdminGetUserById } },
  }),
}));

vi.mock("@/server/github-app", () => ({
  listInstallationRepos: (...args: unknown[]) =>
    mockListInstallationRepos(...args),
}));

vi.mock("@/server/reachable-installations", () => ({
  BINDING_AUTHORITY_DEADLINE_MS: 20_000,
  checkBindingAuthority: vi.fn(),
  resolveReachableInstallationIds: (...args: unknown[]) =>
    mockResolveReachable(...args),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));
vi.mock("@/server/github/customer-bindings", () => ({
  filterBoundInstallationIds: mockFilterBoundInstallationIds,
}));


vi.mock("@/server/logger", () => ({
  default: { warn: vi.fn(), error: vi.fn(), info: vi.fn() },
  createChildLogger: () => ({ warn: vi.fn(), error: vi.fn(), info: vi.fn() }),
}));

import { GET } from "../app/api/repo/repos/route";
import {
  INSTALLATION_NOT_BOUND_CODE,
  INSTALLATION_NOT_BOUND_ERROR,
} from "../lib/repo-connect-codes";

function makeRepo(fullName: string) {
  return {
    name: fullName.split("/")[1],
    fullName,
    private: false,
    description: null,
    language: null,
    updatedAt: "2026-01-01T00:00:00Z",
  };
}

describe("GET /api/repo/repos — reachable installs", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    mockFilterBoundInstallationIds.mockImplementation(
      async (ids: number[]) => ids,
    );
    mockGetUser.mockResolvedValue({ data: { user: { id: "user-1" } } });
    // users.select(github_username).eq().single()
    mockServiceFrom.mockImplementation((table: string) => {
      if (table === "users") {
        return {
          select: () => ({
            eq: () => ({
              single: async () => ({
                data: { github_username: "deruelle" },
                error: null,
              }),
            }),
          }),
        };
      }
      throw new Error(`unexpected table: ${table}`);
    });
    // No GitHub identity in Supabase → falls back to github_username
    mockAdminGetUserById.mockResolvedValue({
      data: { user: { identities: [] } },
      error: null,
    });
  });

  test("T7: two reachable installs → repos aggregated + deduped by fullName", async () => {
    mockResolveReachable.mockResolvedValue([111, 122213433]);
    mockListInstallationRepos.mockImplementation(async (_kind: string, id: number) =>
      id === 111
        ? [makeRepo("deruelle/a"), makeRepo("org/shared")]
        : [makeRepo("org/shared"), makeRepo("jikig-ai/soleur")],
    );

    const res = await GET(new Request("http://localhost/test"));
    expect(res.status).toBe(200);
    const body = await res.json();
    const fullNames = body.repos
      .map((r: { fullName: string }) => r.fullName)
      .sort();
    expect(fullNames).toEqual(["deruelle/a", "jikig-ai/soleur", "org/shared"]);
  });

  test("an entirely unbound reachable set returns the typed refusal without listing repos", async () => {
    mockResolveReachable.mockResolvedValue([111]);
    mockFilterBoundInstallationIds.mockResolvedValue([]);
    mockListInstallationRepos.mockResolvedValue([]);

    const res = await GET(new Request("http://localhost/test"));

    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: INSTALLATION_NOT_BOUND_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockListInstallationRepos).not.toHaveBeenCalled();
  });

  test("T8: reachable set empty → 400 (contract preserved)", async () => {
    mockResolveReachable.mockResolvedValue([]);
    const res = await GET(new Request("http://localhost/test"));
    expect(res.status).toBe(400);
    const body = await res.json();
    expect(body.error).toBe(
      "GitHub App not installed. Please install the app first.",
    );
  });

  test("degraded users read fails closed with 500 and makes zero GitHub calls (#14377)", async () => {
    mockServiceFrom.mockImplementation(() => ({
      select: () => ({
        eq: () => ({
          single: async () => ({
            data: null,
            error: { code: "08006", message: "connection failure" },
          }),
        }),
      }),
    }));

    const res = await GET(new Request("http://localhost/test"));
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "Failed to resolve GitHub identity" });
    expect(mockResolveReachable).not.toHaveBeenCalled();
    expect(mockListInstallationRepos).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ code: "08006" }),
      expect.objectContaining({ feature: "repo-repos", op: "read-github-username" }),
    );
  });

  test("degraded GoTrue lookup with no stored github_username fails closed with 500 (#14377)", async () => {
    mockServiceFrom.mockImplementation(() => ({
      select: () => ({
        eq: () => ({
          single: async () => ({ data: { github_username: null }, error: null }),
        }),
      }),
    }));
    mockAdminGetUserById.mockResolvedValue({
      data: null,
      error: { message: "gotrue down" },
    });

    const res = await GET(new Request("http://localhost/test"));
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "Failed to resolve GitHub identity" });
    expect(mockResolveReachable).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "repo-repos", op: "read-github-identity" }),
    );
  });

  test("nullable login passes through to resolveReachableInstallationIds for team-workspace listing", async () => {
    mockServiceFrom.mockImplementation(() => ({
      select: () => ({
        eq: () => ({
          single: async () => ({ data: { github_username: null }, error: null }),
        }),
      }),
    }));
    mockAdminGetUserById.mockResolvedValue({
      data: { user: { identities: [] } },
      error: null,
    });
    mockResolveReachable.mockResolvedValue([222]);
    mockListInstallationRepos.mockResolvedValue([makeRepo("synthetic-org/team-app")]);

    const res = await GET(new Request("http://localhost/test"));
    expect(res.status).toBe(200);
    expect(mockResolveReachable).toHaveBeenCalledWith(
      "customer",
      expect.anything(),
      "user-1",
      null,
    );
    expect(await res.json()).toEqual({ repos: [makeRepo("synthetic-org/team-app")] });
  });
});
