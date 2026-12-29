// Generate a real RSA key for JWT signing during tests.
// This avoids mocking crypto, which differs between vitest and bun test.
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

// Set env BEFORE any imports that read them at load time
process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
process.env.CUSTOMER_GITHUB_APP_ID = "12346";
process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;

import { describe, test, expect, vi, beforeEach, afterAll } from "vitest";
import { readFileSync } from "fs";
import { join } from "path";

// ---------------------------------------------------------------------------
// Mock global fetch for GitHub API calls
// ---------------------------------------------------------------------------

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

// verifyInstallationOwnership unit coverage lives in
// test/github-app-verify-installation-ownership.test.ts (shared refusal and
// fault bodies, suspension, membership probe).

// ---------------------------------------------------------------------------
// Behavioral test — no-GitHub-identity rejection (syntax-agnostic)
// ---------------------------------------------------------------------------
// This test exercises the route handler itself, proving that a user with
// user_metadata.user_name set but NO GitHub identity in the identities array
// is rejected with 403.  Unlike the structural regex test below, this is
// immune to syntactic evasion (bracket notation, intermediate variables, etc.).

// We need to mock the Supabase server modules and Next.js imports used by
// the route handler.  vi.mock must be called before importing the route.
vi.mock("@/lib/supabase/server", () => ({
  createClient: vi.fn(),
  createServiceClient: vi.fn(),
}));
vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: vi.fn(),
  rejectCsrf: vi.fn(),
}));
vi.mock("@/server/logger", () => {
  const noopLogger = { error: vi.fn(), warn: vi.fn(), info: vi.fn(), debug: vi.fn(), child: vi.fn() };
  noopLogger.child.mockReturnValue(noopLogger);
  return {
    default: noopLogger,
    createChildLogger: vi.fn().mockReturnValue(noopLogger),
  };
});
vi.mock("next/server", () => ({
  NextResponse: {
    json: (body: unknown, init?: { status?: number }) =>
      new Response(JSON.stringify(body), {
        status: init?.status ?? 200,
        headers: { "content-type": "application/json" },
      }),
  },
}));

// ADR-044 PR-2: the install write is now an authoritative write to the active
// `workspaces` row via writeRepoColsToWorkspace, keyed on the membership-verified
// id from resolveActiveWorkspace (defaults to the solo identity here).
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: vi.fn(),
}));
vi.mock("@/server/workspace-repo-mirror", () => ({
  writeRepoColsToWorkspace: vi.fn(),
}));

import { POST } from "../app/api/repo/install/route";
import { DOGFOOD_ACCOUNT_IDS } from "@/server/github/customer-bindings";
import { _resetRepoBindRateLimitsForTesting } from "@/server/repo-bind-rate-limit";
import {
  createClient as mockCreateClient,
  createServiceClient as mockCreateServiceClient,
} from "@/lib/supabase/server";
import { validateOrigin as mockValidateOrigin } from "@/lib/auth/validate-origin";
import { resolveActiveWorkspace as mockResolveActiveWorkspace } from "@/server/workspace-resolver";
import { writeRepoColsToWorkspace as mockWriteRepoColsToWorkspace } from "@/server/workspace-repo-mirror";

beforeEach(() => {
  _resetRepoBindRateLimitsForTesting();
});

describe("install route behavioral enforcement", () => {
  beforeEach(() => {
    vi.mocked(mockValidateOrigin).mockReturnValue({
      valid: true,
      origin: "https://app.soleur.ai",
    });
    // Active workspace resolves to the solo identity (workspaceId === user.id).
    vi.mocked(mockResolveActiveWorkspace).mockImplementation(
      async (userId: string) => ({ ok: true, workspaceId: userId }) as never,
    );
    // Authoritative workspaces write succeeds by default.
    vi.mocked(mockWriteRepoColsToWorkspace).mockResolvedValue(undefined as never);
  });

  function mockEmailOnlyUser(userId: string, storedGithubUsername: string | null) {
    vi.mocked(mockCreateClient).mockResolvedValue({
      auth: {
        getUser: vi.fn().mockResolvedValue({
          data: { user: { id: userId, user_metadata: { user_name: "alice" } } },
        }),
      },
      rpc: vi.fn().mockResolvedValue({ data: true, error: null }),
    } as never);
    const mockUpdate = vi.fn();
    const userRow = { data: { github_username: storedGithubUsername }, error: null };
    vi.mocked(mockCreateServiceClient).mockReturnValue({
      auth: {
        admin: {
          getUserById: vi.fn().mockResolvedValue({
            data: {
              user: {
                id: userId,
                identities: [
                  { provider: "email", identity_data: { email: "alice@example.com" } },
                ],
                // user_metadata is user-mutable and must never be trusted.
                user_metadata: { user_name: "alice" },
              },
            },
            error: null,
          }),
        },
      },
      from: vi.fn().mockReturnValue({
        select: vi.fn().mockReturnValue({
          eq: vi.fn().mockReturnValue({
            single: vi.fn().mockResolvedValue(userRow),
            maybeSingle: vi.fn().mockResolvedValue(userRow),
          }),
        }),
        update: mockUpdate,
      }),
    } as never);
    return { mockUpdate };
  }

  function installRequest(installationId: number) {
    return new Request("https://app.soleur.ai/api/repo/install", {
      method: "POST",
      headers: { "content-type": "application/json", origin: "https://app.soleur.ai" },
      body: JSON.stringify({ installationId }),
    });
  }

  test("caller with no verified GitHub identity: 403 github_identity_required, no network call, no write", async () => {
    const { mockUpdate } = mockEmailOnlyUser("user-123", null);
    mockFetch.mockClear();

    const response = await POST(installRequest(42));

    expect(response.status).toBe(403);
    const body = await response.json();
    expect(body.code).toBe("github_identity_required");
    // Fail closed before any GitHub API call (existence alone is not ownership).
    expect(mockFetch).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockUpdate).not.toHaveBeenCalled();
  });

  test("email-first caller with a server-verified github_username: ownership check runs against that login", async () => {
    mockEmailOnlyUser("user-123", "alice");
    mockFetch.mockClear();
    // The installation belongs to someone else: ownership must refuse.
    mockFetch.mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({
        id: 42,
        account: { login: "mallory", id: DOGFOOD_ACCOUNT_IDS[0], type: "User" },
      }),
    });

    const response = await POST(installRequest(42));

    expect(response.status).toBe(403);
    expect(mockFetch).toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("positive control: same email-first caller succeeds when the installation is theirs", async () => {
    mockEmailOnlyUser("user-123", "alice");
    mockFetch.mockClear();
    mockFetch.mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({
        id: 42,
        account: { login: "alice", id: DOGFOOD_ACCOUNT_IDS[0], type: "User" },
      }),
    });

    const response = await POST(installRequest(42));

    expect(response.status).toBe(200);
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      "user-123",
      { github_installation_id: 42 },
      { throwOnError: true, match: { repo_url: null } },
    );
  });

  test("rate limit: five requests pass the limiter to validation; the sixth returns 429 after auth before service, GitHub or writes", async () => {
    vi.clearAllMocks();
    const mockGetUser = vi.fn().mockResolvedValue({
      data: { user: { id: "user-123" } },
    });
    vi.mocked(mockCreateClient).mockResolvedValue({
      auth: { getUser: mockGetUser },
      rpc: vi.fn().mockResolvedValue({ data: true, error: null }),
    } as never);

    const statuses: number[] = [];
    for (let index = 0; index < 5; index += 1) {
      const response = await POST(installRequest(0));
      statuses.push(response.status);
      expect(await response.json()).toEqual({ error: "Missing or invalid installationId" });
    }
    expect(statuses).toEqual([400, 400, 400, 400, 400]);
    expect(mockCreateServiceClient).not.toHaveBeenCalled();

    vi.clearAllMocks();
    const sixth = await POST(installRequest(0));

    expect(sixth.status).toBe(429);
    expect(await sixth.json()).toEqual({
      error: "Too many requests. Please wait before trying again.",
    });
    expect(mockGetUser).toHaveBeenCalledTimes(1);
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockFetch).not.toHaveBeenCalled();
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------------------
// Structural test — negative-space enforcement
// ---------------------------------------------------------------------------

describe("install route structural enforcement", () => {
  test("verifyInstallationOwnership is called before the installation write in route source", () => {
    const routeSource = readFileSync(
      join(__dirname, "../app/api/repo/install/route.ts"),
      "utf-8",
    );
    const verifyIndex = routeSource.indexOf("verifyInstallationOwnership");
    // ADR-044 PR-2: the write is now writeRepoColsToWorkspace(...) to the active
    // workspaces row, not serviceClient.from("users").update(...).
    const writeIndex = routeSource.indexOf("writeRepoColsToWorkspace(");
    expect(verifyIndex).toBeGreaterThan(-1);
    expect(writeIndex).toBeGreaterThan(-1);
    expect(verifyIndex).toBeLessThan(writeIndex);
    // The legacy users-row credential write must be gone entirely.
    expect(routeSource).not.toMatch(/\.update\(\{\s*github_installation_id/);
  });

  test("githubLogin assignment does not reference user_metadata for user_name", () => {
    const routeSource = readFileSync(
      join(__dirname, "../app/api/repo/install/route.ts"),
      "utf-8",
    );
    // The route must not use user_metadata?.user_name anywhere — it's user-mutable
    // and must never be trusted for security decisions (GitHub identity extraction).
    expect(routeSource).not.toMatch(/user_metadata\?\.user_name/);
  });

  test("route never accepts an installation on existence alone", () => {
    // Comment-stripped so a commented-out call cannot satisfy the pin.
    const code = readFileSync(
      join(__dirname, "../app/api/repo/install/route.ts"),
      "utf-8",
    )
      .replace(/\/\*[\s\S]*?\*\//g, "")
      .replace(/\/\/.*$/gm, ""); // route has no "//" inside string literals
    expect(code).not.toMatch(/https?:/);
    expect(code).not.toMatch(/getInstallationAccount/);
    expect(code.match(/await resolveGithubLoginForUser\(/g)).toHaveLength(1);
    // The login gate sits before the ownership check, which sits before the write.
    const gate = code.indexOf("if (!githubLogin)");
    const verify = code.indexOf("await verifyInstallationOwnership(");
    const write = code.indexOf("await writeRepoColsToWorkspace(");
    expect(gate).toBeGreaterThan(-1);
    expect(gate).toBeLessThan(verify);
    expect(verify).toBeLessThan(write);
  });
});
