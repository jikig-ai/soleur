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

beforeEach(() => {
  _resetCustomerBindingStateForTesting();
});

afterEach(() => {
  _resetCustomerBindingStateForTesting();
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
import {
  checkCustomerPreRedirectEligibility,
  findInstallationForLogin,
  _resetTokenCacheForTesting,
} from "../server/github-app";
import * as observability from "../server/observability";
import {
  DOGFOOD_ACCOUNT_IDS,
  _resetCustomerBindingStateForTesting,
} from "../server/github/customer-bindings";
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
        id: 123,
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

  test("T7: pinned personal installation mismatch does not shadow a bound org installation, and falls back to ineligiblePersonalId when no bound org exists", async () => {
    const prevBindings = process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    try {
      process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
        "DPA-2026-001": { account_id: 770001, installation_id: 880000 },
        "DPA-2026-002": { account_id: 770002 },
      });
      vi.resetModules();
      vi.doMock("../server/github/gate-a-binding-records.json", () => ({
        default: ["DPA-2026-001", "DPA-2026-002"],
      }));
      vi.doMock("@/server/github/gate-a-binding-records.json", () => ({
        default: ["DPA-2026-001", "DPA-2026-002"],
      }));
      const { findInstallationForLoginDetailed } = await import(
        "../server/github-app"
      );

      // Case 1: personal account 770001 pinned to 880000, live personal install is 880001 -> must fall through to bound org 770002 (install 880002)
      mockFetch.mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          id: 880001,
          account: { id: 770001, login: "synth-founder", type: "User" },
          suspended_at: null,
        }),
      });
      mockFetch.mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => [
          {
            id: 880002,
            account: { id: 770002, login: "synth-partner-org", type: "Organization" },
            suspended_at: null,
          },
        ],
      });
      mockFetch.mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          id: 880002,
          account: { id: 770002, login: "synth-partner-org", type: "Organization" },
          suspended_at: null,
        }),
      });
      mockFetch.mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          ...loadGithubFixture<{ token: string; expires_at: string }>(
            "installation-access-token",
          ),
          expires_at: new Date(Date.now() + 3600000).toISOString(),
        }),
      });
      mockFetch.mockResolvedValueOnce({ status: 204 });

      await expect(
        findInstallationForLoginDetailed("customer", "synth-founder"),
      ).resolves.toEqual({ installationId: 880002, degraded: false });

      // Case 2: when no bound org exists, returns ineligiblePersonalId (880001) so caller hits typed refusal
      mockFetch.mockReset();
      mockFetch.mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          id: 880001,
          account: { id: 770001, login: "synth-founder", type: "User" },
          suspended_at: null,
        }),
      });
      mockFetch.mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => [],
      });

      await expect(
        findInstallationForLoginDetailed("customer", "synth-founder"),
      ).resolves.toEqual({ installationId: 880001, degraded: false });
    } finally {
      vi.doUnmock("../server/github/gate-a-binding-records.json");
      vi.doUnmock("@/server/github/gate-a-binding-records.json");
      vi.resetModules();
      if (prevBindings === undefined) {
        delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
      } else {
        process.env.CUSTOMER_GITHUB_APP_BINDINGS = prevBindings;
      }
    }
  });
});

describe("checkCustomerPreRedirectEligibility & paginated listAppInstallations", () => {
  beforeEach(() => {
    _resetTokenCacheForTesting();
    _resetCustomerBindingStateForTesting();
    process.env.CUSTOMER_GITHUB_APP_ID = "12346";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;
    delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    mockFetch.mockReset();
  });

  afterEach(() => {
    _resetTokenCacheForTesting();
    _resetCustomerBindingStateForTesting();
    vi.restoreAllMocks();
  });

  test("returns invalid_login for malformed GitHub login without calling GitHub", async () => {
    await expect(
      checkCustomerPreRedirectEligibility("customer", "-bad-login-"),
    ).resolves.toEqual({ status: "indeterminate", reason: "invalid_login" });
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("follows Link rel=next pagination across pages and returns eligible for org member", async () => {
    mockFetch
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com/app/installations?per_page=100&page=2>; rel="next"',
        }),
        json: async () => [
          {
            id: 5001,
            account: { id: 999991, login: "other-org", type: "Organization" },
            suspended_at: null,
          },
        ],
      })
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => [
          {
            id: 5002,
            account: {
              id: DOGFOOD_ACCOUNT_IDS[0],
              login: "bound-org",
              type: "Organization",
            },
            suspended_at: null,
          },
        ],
      })
      // assertCustomerInstallationBound lookup for installation 5002
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          id: 5002,
          account: {
            id: DOGFOOD_ACCOUNT_IDS[0],
            login: "bound-org",
            type: "Organization",
          },
          suspended_at: null,
        }),
      })
      // generateInstallationToken
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          ...loadGithubFixture<{ token: string; expires_at: string }>(
            "installation-access-token",
          ),
          expires_at: new Date(Date.now() + 3600000).toISOString(),
        }),
      })
      // probeOrgMembership -> 204
      .mockResolvedValueOnce({ status: 204 });

    await expect(
      checkCustomerPreRedirectEligibility("customer", "member-login"),
    ).resolves.toEqual({ status: "eligible" });
    expect(mockFetch.mock.calls[1][0]).toBe(
      "https://api.github.com/app/installations?per_page=100&page=2",
    );
    expect((mockFetch.mock.calls[0][1] as RequestInit).redirect).toBe("manual");
  });

  test("stops pagination early on page 1 once every allowed account is covered", async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: new Headers({
        link: '<https://api.github.com/app/installations?per_page=100&page=2>; rel="next"',
      }),
      json: async () => [
        {
          id: 5010,
          account: {
            id: DOGFOOD_ACCOUNT_IDS[0],
            login: "founder-personal",
            type: "User",
          },
          suspended_at: null,
        },
      ],
    });

    await expect(
      checkCustomerPreRedirectEligibility("customer", "Founder-Personal"),
    ).resolves.toEqual({ status: "eligible" });
    expect(mockFetch).toHaveBeenCalledTimes(1);
  });

  test("returns not_eligible when all allowed accounts are covered and user is not a member", async () => {
    mockFetch
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => [
          {
            id: 5020,
            account: {
              id: DOGFOOD_ACCOUNT_IDS[0],
              login: "bound-org",
              type: "Organization",
            },
            suspended_at: null,
          },
        ],
      })
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          id: 5020,
          account: {
            id: DOGFOOD_ACCOUNT_IDS[0],
            login: "bound-org",
            type: "Organization",
          },
          suspended_at: null,
        }),
      })
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          ...loadGithubFixture<{ token: string; expires_at: string }>(
            "installation-access-token",
          ),
          expires_at: new Date(Date.now() + 3600000).toISOString(),
        }),
      })
      .mockResolvedValueOnce({
        status: 404,
        text: async () => "",
      });

    await expect(
      checkCustomerPreRedirectEligibility("customer", "stranger-login"),
    ).resolves.toEqual({ status: "not_eligible" });
  });

  test("fails open with uninstalled_allowed_account when an allowed Gate-A account has no active installation", async () => {
    const prevBindings = process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    try {
      process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
        "DPA-2026-001": { account_id: 770001 },
      });
      vi.resetModules();
      vi.doMock("../server/github/gate-a-binding-records.json", () => ({
        default: ["DPA-2026-001"],
      }));
      vi.doMock("@/server/github/gate-a-binding-records.json", () => ({
        default: ["DPA-2026-001"],
      }));
      const { checkCustomerPreRedirectEligibility: checkMod } = await import(
        "../server/github-app"
      );

      mockFetch
        .mockResolvedValueOnce({
          ok: true,
          status: 200,
          headers: new Headers(),
          json: async () => [
            {
              id: 5030,
              account: {
                id: DOGFOOD_ACCOUNT_IDS[0],
                login: "bound-org",
                type: "Organization",
              },
              suspended_at: null,
            },
          ],
        })
        .mockResolvedValueOnce({
          ok: true,
          status: 200,
          json: async () => ({
            id: 5030,
            account: {
              id: DOGFOOD_ACCOUNT_IDS[0],
              login: "bound-org",
              type: "Organization",
            },
            suspended_at: null,
          }),
        })
        .mockResolvedValueOnce({
          ok: true,
          status: 200,
          json: async () => ({
            ...loadGithubFixture<{ token: string; expires_at: string }>(
              "installation-access-token",
            ),
            expires_at: new Date(Date.now() + 3600000).toISOString(),
          }),
        })
        .mockResolvedValueOnce({
          status: 404,
          text: async () => "",
        });

      await expect(checkMod("customer", "first-time-partner")).resolves.toEqual({
        status: "indeterminate",
        reason: "uninstalled_allowed_account",
      });
    } finally {
      vi.doUnmock("../server/github/gate-a-binding-records.json");
      vi.doUnmock("@/server/github/gate-a-binding-records.json");
      vi.resetModules();
      if (prevBindings === undefined) delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
      else process.env.CUSTOMER_GITHUB_APP_BINDINGS = prevBindings;
    }
  });

  test("degrades on 3xx redirect, cycle, non-api.github.com link, wrong pathname, or >10-page truncation", async () => {
    // 3xx redirect
    mockFetch.mockResolvedValueOnce({ ok: false, status: 302 });
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_fetch_failed",
    });

    // Cycle in Link header
    mockFetch.mockReset();
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: new Headers({
        link: '<https://api.github.com/app/installations?per_page=100>; rel="next"',
      }),
      json: async () => [],
    });
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_fetch_failed",
    });

    // Wrong pathname in Link header (must degrade rather than follow or treat as last page)
    mockFetch.mockReset();
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: new Headers({
        link: '<https://api.github.com/users/other?page=2>; rel="next"',
      }),
      json: async () => [],
    });
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_fetch_failed",
    });

    // Non-api.github.com host in Link header
    mockFetch.mockReset();
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: new Headers({
        link: '<https://evil.example.com/app/installations?page=2>; rel="next"',
      }),
      json: async () => [],
    });
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_fetch_failed",
    });

    // Truncation after 10 pages
    mockFetch.mockReset();
    for (let page = 1; page <= 10; page += 1) {
      mockFetch.mockResolvedValueOnce({
        ok: true,
        status: 200,
        headers: new Headers({
          link: `<https://api.github.com/app/installations?per_page=100&page=${page + 1}>; rel="next"`,
        }),
        json: async () => [],
      });
    }
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_truncated",
    });
    expect(mockFetch).toHaveBeenCalledTimes(10);
  });

  test("returns credentials_unavailable when customer credentials are missing or malformed without falling back to ops", async () => {
    const spyReport = vi
      .spyOn(observability, "reportSilentFallback")
      .mockImplementation(() => {});

    // Missing customer creds (even while ops creds are set)
    delete process.env.CUSTOMER_GITHUB_APP_ID;
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "credentials_unavailable",
    });
    expect(mockFetch).not.toHaveBeenCalled();

    // Malformed customer PEM (non-AppCredentialsMissingError -> mirrored via reportSilentFallback with plain object)
    spyReport.mockClear();
    process.env.CUSTOMER_GITHUB_APP_ID = "12346";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "not-a-valid-pem";
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "credentials_unavailable",
    });
    expect(spyReport).toHaveBeenCalledWith(
      expect.objectContaining({ name: expect.any(String), message: expect.any(String) }),
      expect.objectContaining({
        feature: "github-app",
        op: "app-credentials-invalid",
        tags: { kind: "customer" },
      }),
    );
    expect(spyReport.mock.calls[0][0]).not.toBeInstanceOf(Error);
    expect(mockFetch).not.toHaveBeenCalled();
  });
});
