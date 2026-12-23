/**
 * #11637 PR-3b2 (CTO G7, F4; CLO L11; AC-L15; Guard 13): the broker's scoped installation-token mint.
 *
 * `mintScopedInstallationToken` is uncached, posts the session's repository names and the broker permission map, and reads
 * the token's `repository_selection`, repositories and permissions BACK from GitHub's reply, failing closed on any excess.
 * It never falls back to `generateInstallationToken` and never touches its cache (A-1: that function stays byte-equal).
 * `revokeInstallationToken` is the best-effort `DELETE /installation/token` dispose and the reaper call.
 *
 * Synthesized fixtures only: a generated RSA key, invented installation ids, repositories and tokens.
 */
import { generateKeyPairSync } from "crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
process.env.CUSTOMER_GITHUB_APP_ID = "12346";
process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;

import { afterAll, beforeEach, describe, expect, test, vi } from "vitest";

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

const { reportSilentFallback } = vi.hoisted(() => ({ reportSilentFallback: vi.fn() }));
vi.mock("../server/observability", () => ({ reportSilentFallback }));
vi.mock("../server/github/ops-bindings", () => ({
  assertOpsInstallationAllowed: vi.fn().mockResolvedValue(undefined),
  isAllowedOpsInstallationAccount: () => true,
}));

vi.mock("../server/logger", () => {
  const l = { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() };
  return { createChildLogger: () => ({ ...l, child: () => l }) };
});

import {
  generateInstallationToken,
  mintScopedInstallationToken,
  revokeInstallationToken,
  ScopedMintError,
} from "../server/github-app";
import { InstallationNotBoundError } from "../server/github/installation-errors";

// The broker's map, spelled here rather than imported: github-app.ts imports nothing from credential-broker/, and this
// test pins the function against its argument (the session-scope test pins the map itself).
const PERMS = Object.freeze({
  contents: "write",
  pull_requests: "write",
  issues: "write",
  metadata: "read",
  actions: "read",
  checks: "read",
} as const);

const ALLOW = ["acme/widgets", "acme/gadgets"] as const;
const NAMES = ["widgets", "gadgets"] as const;
const TOKEN = "ghs_synthesizedScopedToken0000000000000000";

let nextId = 91_000;
const uniqueId = () => nextId++;

function reply(body: unknown, status = 201) {
  return {
    ok: status >= 200 && status < 300,
    status,
    json: async () => body,
    text: async () => JSON.stringify(body),
  };
}

function good(over: Record<string, unknown> = {}) {
  return {
    token: TOKEN,
    expires_at: "2026-12-11T13:00:00Z",
    repository_selection: "selected",
    permissions: { ...PERMS },
    repositories: [
      { id: 101, full_name: "acme/widgets", name: "widgets", private: true },
      { id: 102, full_name: "Acme/Gadgets", name: "gadgets", private: true },
    ],
    ...over,
  };
}

const mint = (id = uniqueId(), over: Partial<Parameters<typeof mintScopedInstallationToken>[2]> = {}) =>
  mintScopedInstallationToken("ops", id, { repositories: NAMES, allowlist: ALLOW, permissions: PERMS, ...over });

/** Calls to `fetch` whose method is not DELETE (the mint POSTs). */
const mintCalls = () => mockFetch.mock.calls.filter(([, init]) => (init as RequestInit | undefined)?.method !== "DELETE");
const revokeCalls = () => mockFetch.mock.calls.filter(([, init]) => (init as RequestInit | undefined)?.method === "DELETE");

async function expectRefused(p: Promise<unknown>, reason: string) {
  const err = await p.then(
    () => null,
    (e: unknown) => e,
  );
  expect(err).toBeInstanceOf(ScopedMintError);
  expect((err as InstanceType<typeof ScopedMintError>).reason).toBe(reason);
  // No error text, log field or Sentry extra carries the token.
  expect(String((err as Error).message)).not.toContain(TOKEN);
  expect(JSON.stringify(reportSilentFallback.mock.calls)).not.toContain(TOKEN);
}

beforeEach(() => {
  mockFetch.mockReset();
  reportSilentFallback.mockReset();
});

describe("mintScopedInstallationToken: the request", () => {
  test("POSTs the repository names and the permission map to access_tokens, with the App JWT", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(reply(good()));
    await mint(id);
    expect(mockFetch).toHaveBeenCalledTimes(1);
    const [url, init] = mockFetch.mock.calls[0] as [string, RequestInit];
    expect(url).toBe(`https://api.github.com/app/installations/${id}/access_tokens`);
    expect(init.method).toBe("POST");
    expect(JSON.parse(init.body as string)).toEqual({ repositories: [...NAMES], permissions: { ...PERMS } });
    expect((init.headers as Record<string, string>).Authorization).toMatch(/^Bearer [\w-]+\.[\w-]+\.[\w-]+$/);
  });

  test("returns the parsed readback: token, expiresAt epoch ms, selection, repositories, permissions", async () => {
    mockFetch.mockResolvedValueOnce(reply(good()));
    const out = await mint();
    expect(out).toEqual({
      token: TOKEN,
      expiresAt: Date.parse("2026-12-11T13:00:00Z"),
      repositorySelection: "selected",
      repositories: [
        { id: 101, fullName: "acme/widgets" },
        { id: 102, fullName: "acme/gadgets" },
      ],
      permissions: { ...PERMS },
    });
  });

  test("an empty allowlist, or no repository names, mints nothing (AC-L15)", async () => {
    await expectRefused(mint(uniqueId(), { allowlist: [] }), "scope-empty");
    await expectRefused(mint(uniqueId(), { repositories: [] }), "scope-empty");
    await expectRefused(mint(uniqueId(), { permissions: {} as never }), "scope-empty");
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("a repository name that is no allowlist entry's repo half mints nothing", async () => {
    await expectRefused(mint(uniqueId(), { repositories: ["widgets", "secret-repo"] }), "scope-mismatch");
    expect(mockFetch).not.toHaveBeenCalled();
  });
  test("an unbound customer installation is refused before the access_tokens POST", async () => {
    mockFetch.mockResolvedValueOnce(reply({}, 404));
    await expect(
      mintScopedInstallationToken("customer", uniqueId(), {
        repositories: NAMES,
        allowlist: ALLOW,
        permissions: PERMS,
      }),
    ).rejects.toBeInstanceOf(InstallationNotBoundError);
    expect(mockFetch).toHaveBeenCalledTimes(1);
    expect(String(mockFetch.mock.calls[0][0])).not.toContain("/access_tokens");
  });
});

describe("mintScopedInstallationToken: the readback fails closed (Guard 13)", () => {
  test("repository_selection 'all' (mutation 1)", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ repository_selection: "all" })));
    await expectRefused(mint(), "selection-not-selected");
  });

  test("a second repository outside the allowlist after a compliant first (mutation 2)", async () => {
    mockFetch.mockResolvedValueOnce(
      reply(
        good({
          repositories: [
            { id: 101, full_name: "acme/widgets" },
            { id: 103, full_name: "acme/payroll" },
          ],
        }),
      ),
    );
    await expectRefused(mint(), "repository-outside-allowlist");
  });

  test("a same-named repository under another owner is outside the allowlist", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ repositories: [{ id: 104, full_name: "evil/widgets" }] })));
    await expectRefused(mint(), "repository-outside-allowlist");
  });

  test("zero repositories in the readback (mutation 5: the readback never asserts on an empty set)", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ repositories: [] })));
    await expectRefused(mint(), "repositories-empty");
  });

  test("a permission key outside the requested map (an F94 grant)", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ permissions: { ...PERMS, administration: "write" } })));
    await expectRefused(mint(), "permission-excess");
  });

  test("a permission above the requested level", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ permissions: { ...PERMS, checks: "write" } })));
    await expectRefused(mint(), "permission-excess");
  });

  test("an unknown permission level", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ permissions: { ...PERMS, metadata: "admin" } })));
    await expectRefused(mint(), "permission-excess");
  });

  test("must-PASS: permissions at a lower level than requested, or a subset", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ permissions: { contents: "read", metadata: "read" } })));
    const out = await mint();
    expect(out.permissions).toEqual({ contents: "read", metadata: "read" });
  });

  test("an unparseable expires_at is NaN and fails closed", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ expires_at: "not-a-date" })));
    await expectRefused(mint(), "malformed-reply");
  });

  test("a reply that fails the schema (no token, no repositories, wrong types)", async () => {
    for (const over of [{ token: undefined }, { token: "" }, { repositories: undefined }, { permissions: "write" }, { repositories: [{ id: "x", full_name: "acme/widgets" }] }]) {
      mockFetch.mockResolvedValueOnce(reply(good(over)));
      await expectRefused(mint(), "malformed-reply");
    }
  });

  test("harness RED row: a fake GitHub that echoes the request body back is refused", async () => {
    mockFetch.mockImplementationOnce(async (_u: string, init: RequestInit) => reply(JSON.parse(init.body as string)));
    await expectRefused(mint(), "malformed-reply");
  });

  test("a readback failure revokes the minted token, best effort", async () => {
    mockFetch.mockResolvedValueOnce(reply(good({ repository_selection: "all" })));
    mockFetch.mockResolvedValueOnce(reply(null, 204));
    await expectRefused(mint(), "selection-not-selected");
    await vi.waitFor(() => expect(revokeCalls()).toHaveLength(1));
    const [url, init] = revokeCalls()[0] as [string, RequestInit];
    expect(url).toBe("https://api.github.com/installation/token");
    expect((init.headers as Record<string, string>).Authorization).toBe(`Bearer ${TOKEN}`);
  });
});

describe("mintScopedInstallationToken: no unscoped fallback, no cache (Guard 13 mutation 3, A-1)", () => {
  test("a non-OK mint throws and makes no second mint (no fallback to generateInstallationToken)", async () => {
    mockFetch.mockResolvedValueOnce(reply({ message: "Forbidden" }, 403));
    await expectRefused(mint(), "mint-failed");
    expect(mintCalls()).toHaveLength(1);
    const [, init] = mintCalls()[0] as [string, RequestInit];
    expect(init.body).toBeDefined();
  });

  test("a network error throws mint-failed", async () => {
    mockFetch.mockRejectedValueOnce(new TypeError("fetch failed"));
    await expectRefused(mint(), "mint-failed");
  });

  test("a 401 is retried with a fresh JWT, then fails closed", async () => {
    vi.useFakeTimers();
    try {
      mockFetch.mockResolvedValue(reply({ message: "Bad credentials" }, 401));
      const p = mint();
      const settled = p.then(
        () => null,
        (e: unknown) => e,
      );
      await vi.runAllTimersAsync();
      const err = await settled;
      expect((err as InstanceType<typeof ScopedMintError>).reason).toBe("mint-failed");
      expect(mintCalls()).toHaveLength(3);
    } finally {
      vi.useRealTimers();
      mockFetch.mockReset();
    }
  });

  test("never reads the token cache: a cached broad token is not returned, and two scoped mints mint twice", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(
      reply({ token: "ghs_broadCachedToken", expires_at: new Date(Date.now() + 3_600_000).toISOString() }),
    );
    expect(await generateInstallationToken("ops", id)).toBe("ghs_broadCachedToken");
    mockFetch.mockResolvedValueOnce(reply(good()));
    mockFetch.mockResolvedValueOnce(reply(good()));
    expect((await mint(id)).token).toBe(TOKEN);
    expect((await mint(id)).token).toBe(TOKEN);
    expect(mintCalls()).toHaveLength(3);
  });

  test("never writes the token cache: a later generateInstallationToken with the same scope still mints", async () => {
    const id = uniqueId();
    mockFetch.mockResolvedValueOnce(reply(good()));
    await mint(id);
    mockFetch.mockResolvedValueOnce(
      reply({ token: "ghs_freshScoped", expires_at: new Date(Date.now() + 3_600_000).toISOString() }),
    );
    const t = await generateInstallationToken("ops", id, { permissions: { ...PERMS }, repositories: [...NAMES] });
    expect(t).toBe("ghs_freshScoped");
    expect(mintCalls()).toHaveLength(2);
  });
});

describe("revokeInstallationToken", () => {
  test("DELETE /installation/token with the token as bearer; 204 resolves quietly", async () => {
    mockFetch.mockResolvedValueOnce(reply(null, 204));
    await expect(revokeInstallationToken(TOKEN)).resolves.toBeUndefined();
    const [url, init] = mockFetch.mock.calls[0] as [string, RequestInit];
    expect(url).toBe("https://api.github.com/installation/token");
    expect(init.method).toBe("DELETE");
    expect((init.headers as Record<string, string>).Authorization).toBe(`Bearer ${TOKEN}`);
    expect(reportSilentFallback).not.toHaveBeenCalled();
  });

  test("a non-204 reply reports to Sentry and still resolves (best effort)", async () => {
    mockFetch.mockResolvedValueOnce(reply({ message: "boom" }, 500));
    await expect(revokeInstallationToken(TOKEN)).resolves.toBeUndefined();
    expect(reportSilentFallback).toHaveBeenCalledTimes(1);
    expect(reportSilentFallback.mock.calls[0][1]).toMatchObject({ feature: "github-app", op: "revoke-installation-token", extra: { status: 500 } });
    expect(JSON.stringify(reportSilentFallback.mock.calls)).not.toContain(TOKEN);
  });

  test("a 401 (already expired or revoked) is not an error", async () => {
    mockFetch.mockResolvedValueOnce(reply({ message: "Bad credentials" }, 401));
    await revokeInstallationToken(TOKEN);
    expect(reportSilentFallback).not.toHaveBeenCalled();
  });

  test("a network error reports and resolves", async () => {
    mockFetch.mockRejectedValueOnce(new TypeError("fetch failed"));
    await expect(revokeInstallationToken(TOKEN)).resolves.toBeUndefined();
    expect(reportSilentFallback).toHaveBeenCalledTimes(1);
  });
});

describe("source guarantees", () => {
  const src = readFileSync(join(__dirname, "../server/github-app.ts"), "utf8");
  test("github-app.ts imports nothing from credential-broker/ (the excess check reads the permissions argument)", () => {
    expect(src).not.toMatch(/from\s+["'][^"']*credential-broker/);
  });
  test("the scoped mint's body never names tokenCache", () => {
    const start = src.indexOf("export async function mintScopedInstallationToken");
    expect(start).toBeGreaterThan(-1);
    const end = src.indexOf("\nexport ", start + 1);
    const body = src.slice(start, end);
    expect(body).not.toMatch(/tokenCache|generateInstallationToken/);
  });
});
