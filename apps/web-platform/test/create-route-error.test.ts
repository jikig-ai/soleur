import { describe, test, expect, vi, beforeEach } from "vitest";

// ---------------------------------------------------------------------------
// Hoisted mock functions (vi.mock is hoisted above const declarations)
// ---------------------------------------------------------------------------

const {
  mockGetUser,
  mockResolveInstallationId,
  mockCreateRepo,
  mockCheckCallerCanCreateRepoUnder,
  mockCaptureException,
  mockServiceFrom,
  mockAdminGetUserById,
  mockAssertCustomerInstallationBound,
  mockReportSilentFallback,
  GitHubApiError,
} = vi.hoisted(() => {
  class GitHubApiError extends Error {
    constructor(
      message: string,
      public readonly statusCode: number,
    ) {
      super(message);
      this.name = "GitHubApiError";
    }
  }
  return {
    mockGetUser: vi.fn(),
    mockResolveInstallationId: vi.fn(),
    mockCreateRepo: vi.fn(),
    mockCheckCallerCanCreateRepoUnder: vi.fn(),
    mockCaptureException: vi.fn(),
    mockServiceFrom: vi.fn(),
    mockAdminGetUserById: vi.fn(),
    mockAssertCustomerInstallationBound: vi.fn(),
    mockReportSilentFallback: vi.fn(),
    GitHubApiError,
  };
});

// ---------------------------------------------------------------------------
// Mock modules BEFORE importing the route handler
// ---------------------------------------------------------------------------

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({
    auth: { getUser: mockGetUser },
    // Workspace-owner gate: the caller owns the active workspace.
    rpc: async () => ({ data: true, error: null }),
  }),
  // The REAL resolveGithubLoginForUser runs against this service mock.
  createServiceClient: vi.fn(() => ({
    from: mockServiceFrom,
    auth: { admin: { getUserById: mockAdminGetUserById } },
  })),
}));

vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: async (userId: string) => ({ ok: true, workspaceId: userId }),
}));

// The install of the active workspace. The error-handling tests need a valid
// numeric id so the handler reaches createRepo; the "not installed" case
// (null) short-circuits to 400 before createRepo.
vi.mock("@/server/resolve-installation-id-for-workspace", () => ({
  resolveInstallationIdForWorkspace: mockResolveInstallationId,
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: () => ({ valid: true, origin: "https://app.soleur.ai" }),
  rejectCsrf: vi.fn(),
}));

vi.mock("@/server/logger", () => ({
  default: { warn: vi.fn(), error: vi.fn(), info: vi.fn() },
  createChildLogger: () => ({ warn: vi.fn(), error: vi.fn(), info: vi.fn() }),
}));

vi.mock("@/server/observability", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/observability")>();
  return {
    ...actual,
    reportSilentFallback: mockReportSilentFallback,
  };
});

vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: mockAssertCustomerInstallationBound,
}));

vi.mock("@/server/github-app", () => ({
  createRepo: mockCreateRepo,
  checkCallerCanCreateRepoUnder: mockCheckCallerCanCreateRepoUnder,
  GitHubApiError,
}));

vi.mock("@sentry/nextjs", () => ({
  // verifiedUserId breadcrumbs on the absent-header fallback path.
  addBreadcrumb: vi.fn(),
  captureException: mockCaptureException,
}));

import { POST } from "../app/api/repo/create/route";
import { createServiceClient as mockCreateServiceClient } from "@/lib/supabase/server";
import { _resetRepoBindRateLimitsForTesting } from "@/server/repo-bind-rate-limit";

beforeEach(() => {
  _resetRepoBindRateLimitsForTesting();
});

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function makeRequest(body: Record<string, unknown>) {
  return new Request("https://app.soleur.ai/api/repo/create", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Origin: "https://app.soleur.ai",
    },
    body: JSON.stringify(body),
  });
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("POST /api/repo/create — error handling", () => {
  beforeEach(() => {
    vi.clearAllMocks();

    // Standard happy-path mocks
    mockGetUser.mockResolvedValue({
      data: { user: { id: "user-123" } },
    });

    // Resolver returns a valid install so the error-handling tests reach
    // createRepo (the "not installed" → 400 case is covered elsewhere).
    mockResolveInstallationId.mockResolvedValue(999);

    // The caller has a stored GitHub login and may create under the install.
    mockServiceFrom.mockReturnValue({
      select: () => ({
        eq: () => ({
          single: async () => ({ data: { github_username: "synthetic-caller" }, error: null }),
        }),
      }),
    });
    mockAdminGetUserById.mockResolvedValue({ data: { user: { identities: [] } }, error: null });
    mockAssertCustomerInstallationBound.mockResolvedValue(undefined);
    mockCheckCallerCanCreateRepoUnder.mockResolvedValue({
      status: "allowed",
      reasonClass: "personal-owner",
    });
  });

  test("a users read returning { data: null, error } answers 500 and creates nothing", async () => {
    mockServiceFrom.mockReturnValue({
      select: () => ({
        eq: () => ({
          single: async () => ({ data: null, error: { message: "synthetic read failure" } }),
        }),
      }),
    });

    const res = await POST(makeRequest({ name: "my-repo", private: true }));
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "Failed to resolve GitHub identity" });
    expect(mockCheckCallerCanCreateRepoUnder).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("returns 409 with specific message for GitHub 422 (duplicate name)", async () => {
    mockCreateRepo.mockRejectedValue(
      new GitHubApiError("name already exists on this account", 422),
    );

    const res = await POST(makeRequest({ name: "my-repo", private: true }));
    expect(res.status).toBe(409);

    const body = await res.json();
    expect(body.error).toBe("name already exists on this account");
    expect(mockCaptureException).not.toHaveBeenCalled();
  });

  test("T36: customer GitHub 403 returns typed repo_create_unavailable and mirrors to Sentry", async () => {
    const err = new GitHubApiError("Resource not accessible by integration", 403);
    mockCreateRepo.mockRejectedValue(err);

    const res = await POST(makeRequest({ name: "my-repo", private: true }));
    expect(res.status).toBe(403);

    expect(await res.json()).toEqual({
      error:
        "Repository creation is not available with this GitHub App. Nothing was created. Connect an existing repository instead.",
      code: "repo_create_unavailable",
    });
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      err,
      expect.objectContaining({ feature: "repo-create", op: "createRepo" }),
    );
    expect(mockCaptureException).not.toHaveBeenCalled();
  });

  test("user installation: returns 500 and calls Sentry when template generate returns 404 (template missing)", async () => {
    // User installation flow routes to the template repository's /generate endpoint.
    // 404 from /generate means the template repo is missing or private —
    // operator-side issue, not user-correctable. Route handler maps to
    // HTTP 500 with Sentry capture so ops triages.
    const err = new GitHubApiError("Not Found", 404);
    mockCreateRepo.mockRejectedValue(err);

    const res = await POST(makeRequest({ name: "my-repo", private: true }));
    expect(res.status).toBe(500);
    expect(mockCaptureException).toHaveBeenCalledWith(err);
  });

  test("returns 500 and calls Sentry for GitHubApiError with 500 status", async () => {
    const err = new GitHubApiError("GitHub server error", 500);
    mockCreateRepo.mockRejectedValue(err);

    const res = await POST(makeRequest({ name: "my-repo", private: true }));
    expect(res.status).toBe(500);

    const body = await res.json();
    expect(body.error).toBe("Failed to create repository");
    expect(mockCaptureException).toHaveBeenCalledWith(err);
  });

  test("returns 500 and calls Sentry for generic errors", async () => {
    const err = new Error("GitHub API rate limit exceeded");
    mockCreateRepo.mockRejectedValue(err);

    const res = await POST(makeRequest({ name: "my-repo", private: true }));
    expect(res.status).toBe(500);

    expect(mockCaptureException).toHaveBeenCalledWith(err);
  });

  test("returns generic message for non-Error throws", async () => {
    mockCreateRepo.mockRejectedValue("something broke");

    const res = await POST(makeRequest({ name: "my-repo", private: true }));
    expect(res.status).toBe(500);

    const body = await res.json();
    expect(body.error).toBe("Failed to create repository");
    expect(mockCaptureException).toHaveBeenCalled();
  });

  test("rate limit: five requests pass the limiter to validation; the sixth returns 429 after auth before service, GitHub or writes", async () => {
    const statuses: number[] = [];
    for (let index = 0; index < 5; index += 1) {
      const response = await POST(makeRequest({ name: "", private: true }));
      statuses.push(response.status);
      expect(await response.json()).toEqual({ error: "Missing or invalid name" });
    }
    expect(statuses).toEqual([400, 400, 400, 400, 400]);
    expect(mockCreateServiceClient).not.toHaveBeenCalled();

    vi.clearAllMocks();
    const sixth = await POST(makeRequest({ name: "", private: true }));

    expect(sixth.status).toBe(429);
    expect(await sixth.json()).toEqual({
      error: "Too many requests. Please wait before trying again.",
    });
    expect(mockGetUser).toHaveBeenCalledTimes(1);
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockResolveInstallationId).not.toHaveBeenCalled();
    expect(mockServiceFrom).not.toHaveBeenCalled();
    expect(mockAdminGetUserById).not.toHaveBeenCalled();
    expect(mockCheckCallerCanCreateRepoUnder).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });
});
