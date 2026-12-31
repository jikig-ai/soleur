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
  _resetOpsBindingStateForTesting();
});

afterEach(() => {
  _resetCustomerBindingStateForTesting();
  _resetOpsBindingStateForTesting();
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
  findInstallationForLoginDetailed,
  _resetTokenCacheForTesting,
} from "../server/github-app";
import * as observability from "../server/observability";
import {
  DOGFOOD_ACCOUNT_IDS,
  _resetCustomerBindingStateForTesting,
} from "../server/github/customer-bindings";
import {
  OPS_ALLOWED_ACCOUNT_IDS,
  _resetOpsBindingStateForTesting,
} from "../server/github/ops-bindings";
import { loadGithubFixture } from "./fixtures/github/load";

describe("findInstallationForLogin", () => {
  beforeEach(() => {
    mockFetch.mockReset();
  });

  test("returns installation ID when app is installed on allowed ops account", async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        ...loadGithubFixture<{ id: number; account: object }>(
          "installation-200",
        ),
        account: { login: "testuser", id: OPS_ALLOWED_ACCOUNT_IDS[0], type: "User" },
      }),
    });

    const result = await findInstallationForLogin("ops", "testuser");

    expect(result).toBe(42);
    expect(mockFetch).toHaveBeenCalledOnce();
    expect(mockFetch.mock.calls[0][0]).toContain(
      "/users/testuser/installation",
    );
  });

  test("T5: refuses external ops personal installation without ineligiblePersonalId fallback", async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        ...loadGithubFixture<{ id: number; account: object }>(
          "installation-200",
        ),
        id: 4242,
        account: { login: "externaluser", id: 999999999, type: "User" },
        suspended_at: null,
      }),
    });
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => [],
    });

    await expect(
      findInstallationForLoginDetailed("ops", "externaluser"),
    ).resolves.toEqual({ installationId: null, degraded: false });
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
    // Org fallback: list installations (external org skipped before mint)
    mockFetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ([
        { id: 88, account: { id: 999999999, login: "ext-org", type: "Organization" }, suspended_at: null },
        { id: 99, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "my-org", type: "Organization" }, suspended_at: null },
      ]),
    });
    // assertOpsInstallationAllowed lookup for installation 99
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => ({
        id: 99,
        account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "my-org", type: "Organization" },
        suspended_at: null,
      }),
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
    expect(mockFetch.mock.calls[4][0]).toContain("/orgs/my-org/members/orgmember");
    expect(
      mockFetch.mock.calls.some((call) =>
        String(call[0]).includes("/app/installations/88/access_tokens"),
      ),
    ).toBe(false);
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
  const ORIGINAL_BINDINGS = process.env.CUSTOMER_GITHUB_APP_BINDINGS;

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
    if (ORIGINAL_BINDINGS === undefined) {
      delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    } else {
      process.env.CUSTOMER_GITHUB_APP_BINDINGS = ORIGINAL_BINDINGS;
    }
    vi.restoreAllMocks();
  });

  test("returns invalid_login for malformed GitHub login without calling GitHub", async () => {
    await expect(
      checkCustomerPreRedirectEligibility("customer", "-bad-login-"),
    ).resolves.toEqual({ status: "indeterminate", reason: "invalid_login" });
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("returns config_degraded when Gate-A binding env is malformed without calling GitHub", async () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = "{malformed";
    await expect(
      checkCustomerPreRedirectEligibility("customer", "valid-login"),
    ).resolves.toEqual({ status: "indeterminate", reason: "config_degraded" });
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("follows Link rel=next pagination across pages and returns eligible for org member with least-privilege members:read token", async () => {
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
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => ({
          ...loadGithubFixture<{ token: string; expires_at: string }>(
            "installation-access-token",
          ),
          expires_at: new Date(Date.now() + 3600000).toISOString(),
          // The check asks for members:read only, and the reply is read back (#12668).
          permissions: { members: "read", metadata: "read" },
        }),
      })
      .mockResolvedValueOnce({ status: 204 });

    await expect(
      checkCustomerPreRedirectEligibility("customer", "member-login"),
    ).resolves.toEqual({ status: "eligible" });
    expect(mockFetch.mock.calls[1][0]).toBe(
      "https://api.github.com/app/installations?per_page=100&page=2",
    );
    expect((mockFetch.mock.calls[0][1] as RequestInit).redirect).toBe("manual");
    const tokenCall = mockFetch.mock.calls.find(([u]) =>
      String(u).endsWith("/access_tokens"),
    );
    expect(tokenCall).toBeDefined();
    expect(JSON.parse(String((tokenCall![1] as RequestInit).body))).toEqual({
      permissions: { members: "read" },
    });
  });

  test("accepts EMU underscore logins and Enterprise accounts without login/type on the same page without poisoning bound installations", async () => {
    mockFetch
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => [
          {
            id: 5008,
            account: { id: 999991, login: "jane_acme_emu", type: "User" },
            suspended_at: null,
          },
          {
            id: 5009,
            account: { id: 999992 },
            suspended_at: null,
          },
          {
            id: 5010,
            account: {
              id: DOGFOOD_ACCOUNT_IDS[0],
              login: "founder_emu",
              type: "User",
            },
            suspended_at: null,
          },
        ],
      });

    await expect(
      checkCustomerPreRedirectEligibility("customer", "founder_emu"),
    ).resolves.toEqual({ status: "eligible" });
  });

  test("stops pagination early on page 1 on personal-account match even when other allowed accounts remain uncovered", async () => {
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

      await expect(checkMod("customer", "Founder-Personal")).resolves.toEqual({
        status: "eligible",
      });
      // Only DOGFOOD_ACCOUNT_IDS[0] was covered (770001 still uncovered), yet
      // personal-login early-exit stopped before requesting page 2.
      expect(mockFetch).toHaveBeenCalledTimes(1);
    } finally {
      vi.doUnmock("../server/github/gate-a-binding-records.json");
      vi.doUnmock("@/server/github/gate-a-binding-records.json");
      vi.resetModules();
      if (prevBindings === undefined) delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
      else process.env.CUSTOMER_GITHUB_APP_BINDINGS = prevBindings;
    }
  });

  test("caps concurrent org probes at 5 and aborts sibling in-flight probes on first match", async () => {
    const prevBindings = process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    try {
      const bindings: Record<string, { account_id: number }> = {};
      const records: string[] = [];
      for (let i = 1; i <= 6; i += 1) {
        const key = `DPA-2026-00${i}`;
        records.push(key);
        bindings[key] = { account_id: 770100 + i };
      }
      process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify(bindings);
      vi.resetModules();
      vi.doMock("../server/github/gate-a-binding-records.json", () => ({
        default: records,
      }));
      vi.doMock("@/server/github/gate-a-binding-records.json", () => ({
        default: records,
      }));
      const { checkCustomerPreRedirectEligibility: checkMod } = await import(
        "../server/github-app"
      );

      const allAccounts = [
        { instId: 6000, accountId: DOGFOOD_ACCOUNT_IDS[0], login: "org-0" },
        ...records.map((_, idx) => ({
          instId: 6001 + idx,
          accountId: 770101 + idx,
          login: `org-${idx + 1}`,
        })),
      ];

      let activeProbes = 0;
      let peakActiveProbes = 0;
      const startedOrgs = new Set<string>();
      const abortedSignals: AbortSignal[] = [];

      mockFetch.mockImplementation(async (url: string, init?: RequestInit) => {
        if (url.includes("/app/installations?per_page=100")) {
          return {
            ok: true,
            status: 200,
            headers: new Headers(),
            json: async () =>
              allAccounts.map((a) => ({
                id: a.instId,
                account: { id: a.accountId, login: a.login, type: "Organization" },
                suspended_at: null,
              })),
          };
        }
        const instMatch = /\/app\/installations\/(\d+)$/.exec(url);
        if (instMatch) {
          const found = allAccounts.find((a) => a.instId === Number(instMatch[1]))!;
          return {
            ok: true,
            status: 200,
            json: async () => ({
              id: found.instId,
              account: { id: found.accountId, login: found.login, type: "Organization" },
              suspended_at: null,
            }),
          };
        }
        if (url.endsWith("/access_tokens")) {
          return {
            ok: true,
            status: 200,
            json: async () => ({
              ...loadGithubFixture<{ token: string; expires_at: string }>(
                "installation-access-token",
              ),
              expires_at: new Date(Date.now() + 3600000).toISOString(),
              // The check asks for members:read only, and the reply is read back (#12668).
              permissions: { members: "read", metadata: "read" },
            }),
          };
        }
        const memberMatch = /\/orgs\/(org-\d+)\/members\//.exec(url);
        if (memberMatch) {
          const orgLogin = memberMatch[1];
          startedOrgs.add(orgLogin);
          activeProbes += 1;
          peakActiveProbes = Math.max(peakActiveProbes, activeProbes);
          if (orgLogin === "org-2") {
            // Yield once so all 5 initial workers reach the probe stage, then confirm match.
            await new Promise((r) => setTimeout(r, 15));
            activeProbes -= 1;
            return { status: 204 };
          }
          // Sibling probes hang until aborted by matchController.abort()
          return await new Promise((_resolve, reject) => {
            const sig = init?.signal;
            if (sig) {
              abortedSignals.push(sig);
              sig.addEventListener("abort", () => {
                activeProbes -= 1;
                reject(new DOMException("Aborted", "AbortError"));
              });
            }
          });
        }
        return { ok: false, status: 404, text: async () => "" };
      });

      await expect(checkMod("customer", "partner-member")).resolves.toEqual({
        status: "eligible",
      });
      expect(peakActiveProbes).toBeLessThanOrEqual(5);
      expect(startedOrgs.size).toBeLessThanOrEqual(5);
      expect(abortedSignals.length).toBeGreaterThan(0);
      expect(abortedSignals.every((s) => s.aborted)).toBe(true);
    } finally {
      vi.doUnmock("../server/github/gate-a-binding-records.json");
      vi.doUnmock("@/server/github/gate-a-binding-records.json");
      vi.resetModules();
      if (prevBindings === undefined) delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
      else process.env.CUSTOMER_GITHUB_APP_BINDINGS = prevBindings;
    }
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
          // The check asks for members:read only, and the reply is read back (#12668).
          permissions: { members: "read", metadata: "read" },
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

  test("treats a suspended allowed-account installation as uninstalled_allowed_account (fail-open, not not_eligible)", async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: new Headers(),
      json: async () => [
        {
          id: 5025,
          account: {
            id: DOGFOOD_ACCOUNT_IDS[0],
            login: "bound-org",
            type: "Organization",
          },
          suspended_at: "2026-12-20T00:00:00Z",
        },
      ],
    });

    await expect(
      checkCustomerPreRedirectEligibility("customer", "stranger-login"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "uninstalled_allowed_account",
    });
  });

  test("returns installations_fetch_failed when pre-aborted, and membership_probe_failed when aborted mid-probe or token mint fails", async () => {
    const preAborted = new AbortController();
    preAborted.abort();
    await expect(
      checkCustomerPreRedirectEligibility("customer", "member-a", preAborted.signal),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_fetch_failed",
    });
    expect(mockFetch).not.toHaveBeenCalled();

    // Mid-probe abort during assertCustomerInstallationBound -> membership_probe_failed
    const midAbort = new AbortController();
    mockFetch
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => [
          {
            id: 5026,
            account: {
              id: DOGFOOD_ACCOUNT_IDS[0],
              login: "bound-org",
              type: "Organization",
            },
            suspended_at: null,
          },
        ],
      })
      .mockImplementationOnce(async () => {
        midAbort.abort();
        return await new Promise(() => {});
      });

    await expect(
      checkCustomerPreRedirectEligibility("customer", "member-a", midAbort.signal),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "membership_probe_failed",
    });

    // Token mint failure during org probe -> membership_probe_failed
    mockFetch.mockReset();
    mockFetch
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => [
          {
            id: 5027,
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
          id: 5027,
          account: {
            id: DOGFOOD_ACCOUNT_IDS[0],
            login: "bound-org",
            type: "Organization",
          },
          suspended_at: null,
        }),
      })
      .mockResolvedValueOnce({
        ok: false,
        status: 500,
        text: async () => "boom",
      });
    await expect(
      checkCustomerPreRedirectEligibility("customer", "member-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "membership_probe_failed",
    });
  });

  test("eligible beats indeterminate when one bound org confirms membership and another fails", async () => {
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

      mockFetch.mockImplementation(async (url: string) => {
        if (url.includes("/app/installations?per_page=100")) {
          return {
            ok: true,
            status: 200,
            headers: new Headers(),
            json: async () => [
              {
                id: 5041,
                account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "org-fail", type: "Organization" },
                suspended_at: null,
              },
              {
                id: 5042,
                account: { id: 770001, login: "org-ok", type: "Organization" },
                suspended_at: null,
              },
            ],
          };
        }
        if (url.endsWith("/app/installations/5041")) {
          return {
            ok: true,
            status: 200,
            json: async () => ({
              id: 5041,
              account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "org-fail", type: "Organization" },
              suspended_at: null,
            }),
          };
        }
        if (url.endsWith("/app/installations/5041/access_tokens")) {
          return { ok: false, status: 500, text: async () => "err" };
        }
        if (url.endsWith("/app/installations/5042")) {
          return {
            ok: true,
            status: 200,
            json: async () => ({
              id: 5042,
              account: { id: 770001, login: "org-ok", type: "Organization" },
              suspended_at: null,
            }),
          };
        }
        if (url.endsWith("/app/installations/5042/access_tokens")) {
          return {
            ok: true,
            status: 200,
            json: async () => ({
              ...loadGithubFixture<{ token: string; expires_at: string }>(
                "installation-access-token",
              ),
              expires_at: new Date(Date.now() + 3600000).toISOString(),
              // The check asks for members:read only, and the reply is read back (#12668).
              permissions: { members: "read", metadata: "read" },
            }),
          };
        }
        if (url.includes("/orgs/org-ok/members/member-ok")) {
          return { status: 204 };
        }
        return { ok: false, status: 404, text: async () => "" };
      });

      await expect(checkMod("customer", "member-ok")).resolves.toEqual({
        status: "eligible",
      });
    } finally {
      vi.doUnmock("../server/github/gate-a-binding-records.json");
      vi.doUnmock("@/server/github/gate-a-binding-records.json");
      vi.resetModules();
      if (prevBindings === undefined) delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
      else process.env.CUSTOMER_GITHUB_APP_BINDINGS = prevBindings;
    }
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
            // The check asks for members:read only, and the reply is read back (#12668).
            permissions: { members: "read", metadata: "read" },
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

  test("cancels response body and degrades with installations_fetch_failed on 3xx redirect", async () => {
    const cancel = vi.fn().mockResolvedValue(undefined);
    mockFetch.mockResolvedValueOnce({ ok: false, status: 302, body: { cancel } });
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_fetch_failed",
    });
    expect(cancel).toHaveBeenCalledTimes(1);
  });

  test.each([
    [
      "cycle in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://API.GITHUB.COM:443/app/installations?per_page=100>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "wrong pathname in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com/users/other?page=2>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "non-api.github.com host in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://evil.example.com/app/installations?page=2>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "userinfo in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://user@api.github.com/app/installations?page=2>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "port in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com:8443/app/installations?page=2>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "backslash in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com\\app/installations?page=2>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "raw dot-segment in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com/foo/../app/installations?page=2>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "percent-encoded dot-segment in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com/app/x/%2e%2e/installations?page=2>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "fragment in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com/app/installations?page=2#frag>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "trailing empty hash in Link header",
      {
        ok: true,
        status: 200,
        headers: new Headers({
          link: '<https://api.github.com/app/installations?page=2#>; rel="next"',
        }),
        json: async () => [],
      },
    ],
    [
      "malformed null element in page JSON",
      {
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => [null],
      },
    ],
    [
      "non-string account.login in page JSON",
      {
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => [
          { id: 5099, account: { id: DOGFOOD_ACCOUNT_IDS[0], login: 12345, type: "User" } },
        ],
      },
    ],
  ])("degrades with installations_fetch_failed on %s", async (_label, response) => {
    mockFetch.mockResolvedValueOnce(response);
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "installations_fetch_failed",
    });
  });

  test("returns installations_truncated after 10 pagination pages", async () => {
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

    delete process.env.CUSTOMER_GITHUB_APP_ID;
    await expect(
      checkCustomerPreRedirectEligibility("customer", "user-a"),
    ).resolves.toEqual({
      status: "indeterminate",
      reason: "credentials_unavailable",
    });
    expect(mockFetch).not.toHaveBeenCalled();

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
