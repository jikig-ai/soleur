// Generate a real RSA key for JWT signing during tests.
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

// Set env BEFORE any imports that read them at load time
process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
const ORIGINAL_CUSTOMER_ID = process.env.CUSTOMER_GITHUB_APP_ID;
const ORIGINAL_CUSTOMER_KEY = process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;

afterEach(() => {
  if (ORIGINAL_CUSTOMER_ID === undefined) delete process.env.CUSTOMER_GITHUB_APP_ID;
  else process.env.CUSTOMER_GITHUB_APP_ID = ORIGINAL_CUSTOMER_ID;
  if (ORIGINAL_CUSTOMER_KEY === undefined) delete process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
  else process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = ORIGINAL_CUSTOMER_KEY;
});

import { describe, test, expect, vi, beforeEach, afterEach, afterAll } from "vitest";

// ---------------------------------------------------------------------------
// Mock global fetch for GitHub API calls
// ---------------------------------------------------------------------------

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

// Import AFTER env and fetch mocking
import { findInstallationForLogin } from "../server/github-app";
import { DOGFOOD_ACCOUNT_IDS } from "../server/github/customer-bindings";
import { loadGithubFixture } from "./fixtures/github/load";

describe("findInstallationForLogin", () => {
  beforeEach(() => {
    mockFetch.mockReset();
  });

  test("returns installation ID when app is installed on user account", async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        ...loadGithubFixture<{ id: number; account: object }>(
          "installation-200",
        ),
        account: { login: "testuser", id: 1, type: "User" },
      }),
    });

    const result = await findInstallationForLogin("ops", "testuser");

    expect(result).toBe(42);
    expect(mockFetch).toHaveBeenCalledOnce();
    expect(mockFetch.mock.calls[0][0]).toContain(
      "/users/testuser/installation",
    );
  });

  test("returns null when no personal or org installation found", async () => {
    // Personal check: 404
    mockFetch.mockResolvedValueOnce({ ok: false, status: 404 });
    // Org fallback: no installations
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ([]),
    });

    const result = await findInstallationForLogin("ops", "noinstall-user");

    expect(result).toBeNull();
  });

  test("returns null on unexpected API error with no org installations", async () => {
    mockFetch.mockResolvedValueOnce({ ok: false, status: 500 });
    // Org fallback: list fails too
    mockFetch.mockResolvedValueOnce({ ok: false, status: 500 });

    const result = await findInstallationForLogin("ops", "error-user");

    expect(result).toBeNull();
  });

  test("returns null when response has no id field", async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ({ account: { login: "testuser" } }),
    });
    // Org fallback: no installations
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ([]),
    });

    const result = await findInstallationForLogin("ops", "testuser");

    expect(result).toBeNull();
  });

  test("finds org installation when user is a member", async () => {
    // Personal check: 404
    mockFetch.mockResolvedValueOnce({ ok: false, status: 404 });
    // Org fallback: list installations
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ([
        { id: 99, account: { login: "my-org", type: "Organization" } },
      ]),
    });
    // Installation token exchange for membership check
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        ...loadGithubFixture<{ token: string; expires_at: string }>(
          "installation-access-token",
        ),
        expires_at: new Date(Date.now() + 3600000).toISOString(),
      }),
    });
    // Membership check: 204 = is a member
    mockFetch.mockResolvedValueOnce({ status: 204 });

    const result = await findInstallationForLogin("ops", "orgmember");

    expect(result).toBe(99);
    expect(mockFetch.mock.calls[3][0]).toContain("/orgs/my-org/members/orgmember");
  });

  test("skips non-org installations in fallback", async () => {
    // Personal check: 404
    mockFetch.mockResolvedValueOnce({ ok: false, status: 404 });
    // Org fallback: only User-type installations
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ([
        { id: 50, account: { login: "otheruser", type: "User" } },
      ]),
    });

    const result = await findInstallationForLogin("ops", "testuser");

    expect(result).toBeNull();
    // Only 2 calls: personal check + list installations (no membership checks)
    expect(mockFetch).toHaveBeenCalledTimes(2);
  });

  test("encodes special characters in login", async () => {
    mockFetch.mockResolvedValueOnce({ ok: false, status: 404 });
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ([]),
    });

    await findInstallationForLogin("ops", "user with spaces");

    expect(mockFetch.mock.calls[0][0]).toContain(
      "/users/user%20with%20spaces/installation",
    );
  });
});

describe("findInstallationForLogin — customer binding filter", () => {
  beforeEach(() => {
    process.env.CUSTOMER_GITHUB_APP_ID = "12346";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;
    mockFetch.mockReset();
  });

  test("skips an unbound org before any token mint", async () => {
    mockFetch.mockResolvedValueOnce({ ok: false, status: 404 });
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => [
        {
          id: 999,
          account: { id: 999, login: "unbound-org", type: "Organization" },
          suspended_at: null,
        },
        {
          id: 123,
          account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "bound-org", type: "Organization" },
          suspended_at: null,
        },
      ],
    });
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => ({
        account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "bound-org", type: "Organization" },
        suspended_at: null,
      }),
    });
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        ...loadGithubFixture<{ token: string; expires_at: string }>(
          "installation-access-token",
        ),
        expires_at: new Date(Date.now() + 3600000).toISOString(),
      }),
    });
    mockFetch.mockResolvedValueOnce({ status: 204 });

    await expect(
      findInstallationForLogin("customer", "orgmember"),
    ).resolves.toBe(123);
    const urls = mockFetch.mock.calls.map((call) => String(call[0]));
    expect(urls.some((url) => url.includes("/app/installations/999/access_tokens"))).toBe(false);
  });
});
