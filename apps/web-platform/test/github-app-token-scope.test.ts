/**
 * Least-privilege installation-token scope (#5046 PR-1 / feat-tier2-cron-egress-firewall).
 *
 * `generateInstallationToken` gained optional `permissions` / `repositories`
 * that narrow the minted token via the access_tokens POST body. The token cache
 * is keyed on `installationId` ALONE in the pre-fix code — so a narrowed cron
 * token would be returned to the ~10 broad-scope callers that share the same
 * installation id (and vice versa), a silent privilege collision. These tests
 * pin:
 *   1. an unscoped mint posts NO body (byte-for-byte backward compatible) and
 *      caches under the bare installation id;
 *   2. a scoped mint posts `{ permissions, repositories }` in the body;
 *   3. THE COLLISION FIX: a scoped request after an unscoped one for the SAME
 *      installation id does NOT return the cached broad token — it re-mints
 *      (distinct cache key). And the reverse direction.
 */
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;

import { describe, test, expect, vi, beforeEach, afterAll } from "vitest";

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

const { mockReport } = vi.hoisted(() => ({ mockReport: vi.fn() }));
vi.mock("../server/observability", () => ({
  reportSilentFallback: mockReport,
}));

vi.mock("../server/github/ops-bindings", () => ({
  assertOpsInstallationAllowed: vi.fn().mockResolvedValue(undefined),
  isAllowedOpsInstallationAccount: () => true,
}));

vi.mock("../server/logger", () => ({
  createChildLogger: () => ({
    info: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
    child: () => ({
      info: vi.fn(),
      warn: vi.fn(),
      error: vi.fn(),
      debug: vi.fn(),
    }),
  }),
}));

import { generateInstallationToken } from "../server/github-app";

// Each test uses a fresh installation id so the module-level token cache (no
// reset hook is exported) never bleeds across tests.
let nextId = 70_000;
function uniqueId() {
  return nextId++;
}

function okTokenResponse(token: string) {
  return {
    ok: true,
    status: 200,
    json: async () => ({
      token,
      expires_at: new Date(Date.now() + 3_600_000).toISOString(),
      repository_selection: "selected",
      permissions: { contents: "write", issues: "write", pull_requests: "write" },
    }),
    text: async () => "",
  };
}

function lastFetchBody(): unknown {
  const call = mockFetch.mock.calls.at(-1)!;
  const init = call[1] as RequestInit;
  return init.body ? JSON.parse(init.body as string) : undefined;
}

describe("generateInstallationToken — least-privilege scope", () => {
  beforeEach(() => {
    mockFetch.mockReset();
  });

  test("unscoped mint posts NO body (backward compatible)", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(okTokenResponse("ghs_broad"));

    const token = await generateInstallationToken("ops", id);

    expect(token).toBe("ghs_broad");
    expect(mockFetch).toHaveBeenCalledTimes(1);
    expect(lastFetchBody()).toBeUndefined();
  });

  test("scoped mint posts { permissions, repositories } in the body", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(okTokenResponse("ghs_narrow"));

    const token = await generateInstallationToken("ops", id, {
      permissions: { contents: "write", issues: "write", pull_requests: "write" },
      repositories: ["soleur"],
    });

    expect(token).toBe("ghs_narrow");
    expect(lastFetchBody()).toEqual({
      permissions: { contents: "write", issues: "write", pull_requests: "write" },
      repositories: ["soleur"],
    });
  });

  test("COLLISION FIX: a scoped request does NOT return the cached broad token (same installation id)", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(okTokenResponse("ghs_broad"));
    mockFetch.mockResolvedValueOnce(okTokenResponse("ghs_narrow"));

    const broad = await generateInstallationToken("ops", id); // caches under bare id
    const narrow = await generateInstallationToken("ops", id, {
      permissions: { contents: "write", issues: "write", pull_requests: "write" },
      repositories: ["soleur"],
    });

    expect(broad).toBe("ghs_broad");
    // Pre-fix (cache keyed on installationId alone) this returns "ghs_broad"
    // from cache and never re-mints — the silent over-privilege bug.
    expect(narrow).toBe("ghs_narrow");
    expect(mockFetch).toHaveBeenCalledTimes(2);
    expect(lastFetchBody()).toEqual({
      permissions: { contents: "write", issues: "write", pull_requests: "write" },
      repositories: ["soleur"],
    });
  });

  test("COLLISION FIX (reverse): an unscoped request does NOT return the cached narrow token", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(okTokenResponse("ghs_narrow"));
    mockFetch.mockResolvedValueOnce(okTokenResponse("ghs_broad"));

    const narrow = await generateInstallationToken("ops", id, {
      permissions: { contents: "write", issues: "write", pull_requests: "write" },
      repositories: ["soleur"],
    });
    const broad = await generateInstallationToken("ops", id);

    expect(narrow).toBe("ghs_narrow");
    expect(broad).toBe("ghs_broad");
    expect(mockFetch).toHaveBeenCalledTimes(2);
    expect(lastFetchBody()).toBeUndefined();
  });

  test("a second scoped request with the SAME scope is served from cache (no re-mint)", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(okTokenResponse("ghs_narrow"));

    const scope = {
      permissions: { contents: "write", issues: "write", pull_requests: "write" },
      repositories: ["soleur"],
    };
    const first = await generateInstallationToken("ops", id, scope);
    const second = await generateInstallationToken("ops", id, scope);

    expect(first).toBe("ghs_narrow");
    expect(second).toBe("ghs_narrow");
    expect(mockFetch).toHaveBeenCalledTimes(1);
  });
});

/**
 * #12668: a request for read permissions only is checked against GitHub's reply before the token is cached or
 * returned, and `expectRepository` pins the one repository the reply may name. A refused token is revoked.
 */
describe("generateInstallationToken - read-back of a narrow request (#12668)", () => {
  const READ = { contents: "read", issues: "read" };
  const TOKEN = "ghs_synthetic_readback";

  /** Routes by request, so a revoke never consumes a mint reply. */
  function github(...replies: Record<string, unknown>[]) {
    const revoked: string[] = [];
    let mints = 0;
    mockFetch.mockImplementation(async (url: string, init: RequestInit) => {
      if (init.method === "DELETE" && url.endsWith("/installation/token")) {
        revoked.push(new Headers(init.headers).get("authorization") ?? "");
        return { ok: true, status: 204, text: async () => "" };
      }
      const reply = replies[Math.min(mints, replies.length - 1)];
      mints += 1;
      return {
        ok: true,
        status: 201,
        text: async () => "",
        json: async () => ({ token: TOKEN, expires_at: new Date(Date.now() + 3_600_000).toISOString(), ...reply }),
      };
    });
    return { revoked, mints: () => mints };
  }

  const mismatchReports = () => mockReport.mock.calls.filter(([, o]) => o.op === "installation-token-scope-mismatch");

  beforeEach(() => {
    mockFetch.mockReset();
    mockReport.mockReset();
  });

  test("a reply with the requested read levels is returned and cached", async () => {
    const id = uniqueId();
    const gh = github({ permissions: { contents: "read", issues: "read", metadata: "read" } });
    expect(await generateInstallationToken("ops", id, { permissions: READ })).toBe(TOKEN);
    expect(await generateInstallationToken("ops", id, { permissions: READ })).toBe(TOKEN);
    expect(gh.mints()).toBe(1);
    expect(gh.revoked).toEqual([]);
    expect(mockReport).not.toHaveBeenCalled();
  });

  describe("a write request for one checked repository (#14893)", () => {
    const ask = { permissions: { pull_requests: "write" }, repositories: ["r"], expectRepository: "o/r" };
    const repositories = [{ full_name: "o/r" }];

    test("what was asked for plus implied names at read is accepted", async () => {
      github({ permissions: { pull_requests: "write", metadata: "read" }, repositories });
      expect(await generateInstallationToken("ops", uniqueId(), ask)).toBe(TOKEN);
    });

    test.each([
      ["another name at write", { pull_requests: "write", contents: "write" }],
      ["a level above the one asked for", { pull_requests: "admin" }],
      ["no permissions", undefined],
    ])("%s: throws and revokes", async (_name, permissions) => {
      const gh = github({ ...(permissions ? { permissions } : {}), repositories });
      await expect(generateInstallationToken("ops", uniqueId(), ask)).rejects.toMatchObject({ mintReason: "readback_refused" });
      expect(gh.revoked).toHaveLength(1);
      expect(mismatchReports()[0][1]).toMatchObject({ tags: { cause: permissions ? "level_not_asked" : "permissions_missing" } });
    });
  });

  test("an extra permission name at read is accepted and cached: GitHub adds implied names, and refusing one would cut every shell and pull", async () => {
    const id = uniqueId();
    const gh = github({ permissions: { ...READ, administration: "read" } });
    expect(await generateInstallationToken("ops", id, { permissions: READ })).toBe(TOKEN);
    expect(await generateInstallationToken("ops", id, { permissions: READ })).toBe(TOKEN);
    expect(gh.mints()).toBe(1);
    expect(gh.revoked).toEqual([]);
    expect(mockReport).not.toHaveBeenCalled();
  });

  test.each([
    ["one key at write", { permissions: { contents: "write", issues: "read" } }, "level_not_read"],
    ["an extra key at write", { permissions: { ...READ, workflows: "write" } }, "level_not_read"],
    ["a level that is no string", { permissions: { contents: 1 } }, "level_not_read"],
    ["no permissions", {}, "permissions_missing"],
    ["empty permissions", { permissions: {} }, "permissions_missing"],
    ["permissions as a list", { permissions: ["read"] }, "permissions_missing"],
    ["permissions null", { permissions: null }, "permissions_missing"],
  ])("a read-only request answered with %s throws, revokes, reports and caches nothing", async (_name, reply, cause) => {
    const id = uniqueId();
    const gh = github(reply as Record<string, unknown>);
    const err = await generateInstallationToken("ops", id, { permissions: READ }).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(Error);
    expect(err).toMatchObject({ mintReason: "readback_refused" });
    expect(err).not.toHaveProperty("status");
    expect(err).not.toHaveProperty("statusCode");
    expect((err as Error).message).not.toContain(TOKEN);
    await vi.waitFor(() => expect(gh.revoked).toEqual([`Bearer ${TOKEN}`]));

    expect(mismatchReports()).toHaveLength(1);
    const [first, options] = mismatchReports()[0];
    expect(first).toBeNull();
    expect(options).toMatchObject({ feature: "github-app", tags: { cause }, extra: { cause, installationId: id } });
    expect(JSON.stringify(options)).not.toContain(TOKEN);

    // Nothing was cached: the same request asks GitHub again.
    await generateInstallationToken("ops", id, { permissions: READ }).catch(() => {});
    expect(gh.mints()).toBe(2);
  });

  test("quiet suppresses the report and still refuses and revokes", async () => {
    const gh = github({ permissions: { contents: "write" } });
    await expect(generateInstallationToken("ops", uniqueId(), { permissions: READ, quiet: true })).rejects.toThrow();
    await vi.waitFor(() => expect(gh.revoked).toHaveLength(1));
    expect(mockReport).not.toHaveBeenCalled();
  });

  test.each([
    ["no permissions option", undefined],
    ["an empty map", {}],
    ["one write level", { contents: "read", issues: "write" }],
  ])("a request with %s is not read back", async (_name, permissions) => {
    const gh = github({ permissions: { contents: "write" } });
    expect(await generateInstallationToken("ops", uniqueId(), permissions ? { permissions } : {})).toBe(TOKEN);
    expect(gh.revoked).toEqual([]);
  });

  describe("expectRepository", () => {
    const scope = { permissions: READ, repositories: ["app"], expectRepository: "acme/app" };
    const answer = (...names: string[]) => ({ permissions: READ, repositories: names.map((full_name) => ({ full_name })) });

    test("accepts exactly that repository, whatever the case", async () => {
      const gh = github(answer("Acme/App"));
      expect(await generateInstallationToken("ops", uniqueId(), scope)).toBe(TOKEN);
      expect(gh.revoked).toEqual([]);
    });

    test.each([
      ["a same-named repository of another owner", answer("other/app")],
      ["a second repository", answer("acme/app", "acme/other")],
      ["no repository", answer()],
      ["no repositories field", { permissions: READ }],
      ["an entry without a name", { permissions: READ, repositories: [{}] }],
    ])("refuses %s", async (_name, reply) => {
      const id = uniqueId();
      const gh = github(reply as Record<string, unknown>);
      await expect(generateInstallationToken("ops", id, scope)).rejects.toMatchObject({ mintReason: "readback_refused" });
      await vi.waitFor(() => expect(gh.revoked).toHaveLength(1));
      const [, options] = mismatchReports()[0];
      expect(options).toMatchObject({ tags: { cause: "repository_mismatch" } });
      // The number of repositories, never a name.
      expect(JSON.stringify(options)).not.toMatch(/acme|other\/app/i);
      await generateInstallationToken("ops", id, scope).catch(() => {});
      expect(gh.mints()).toBe(2);
    });

    test("is checked for a request with write levels too", async () => {
      github({ permissions: { contents: "write" }, repositories: [{ full_name: "other/app" }] });
      await expect(
        generateInstallationToken("ops", uniqueId(), { ...scope, permissions: { contents: "write" } }),
      ).rejects.toMatchObject({ mintReason: "readback_refused" });
    });

    test("a token cached without the check is never served to a request with it, and the case does not split the cache", async () => {
      const id = uniqueId();
      const gh = github(answer("acme/app"));
      await generateInstallationToken("ops", id, { permissions: READ, repositories: ["app"] });
      await generateInstallationToken("ops", id, scope);
      expect(gh.mints()).toBe(2);
      await generateInstallationToken("ops", id, { ...scope, expectRepository: "Acme/App" });
      expect(gh.mints()).toBe(2);
    });

    test("is not sent to GitHub", async () => {
      github(answer("acme/app"));
      await generateInstallationToken("ops", uniqueId(), scope);
      expect(lastFetchBody()).toEqual({ permissions: READ, repositories: ["app"] });
    });
  });

  test("an HTTP refusal keeps its message and carries the status beside it", async () => {
    mockFetch.mockResolvedValue({ ok: false, status: 422, text: async () => "nope" });
    const err = await generateInstallationToken("ops", uniqueId(), { permissions: READ }).catch((e: unknown) => e);
    expect((err as Error).message).toBe("GitHub installation token request failed: 422");
    expect(err).toMatchObject({ mintStatus: 422, mintReason: "http_error" });
    expect(err).not.toHaveProperty("status");
    expect(err).not.toHaveProperty("statusCode");
    const [first, options] = mockReport.mock.calls[0];
    expect(first).toBeNull();
    expect(options).toMatchObject({ op: "generate-installation-token", tags: { status: "422" }, extra: { status: 422 }, fingerprint: ["generate-installation-token", "422"] });
  });
});
