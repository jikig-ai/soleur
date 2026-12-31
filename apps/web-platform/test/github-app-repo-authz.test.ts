/**
 * Repo-setup authorization helpers in server/github-app.ts (authorization
 * hardening on the repo-setup path):
 *   - findRepoInstallation            (AC-P2)
 *   - checkCallerRepoWriteAccess      (AC-P3)
 *   - checkCallerCanCreateRepoUnder   (AC-P4)
 *   - findInstallationForLoginDetailed, checkAppAuth, githubFetch signal
 *
 * Mocked at the fetch level with a generated RSA key (the
 * github-app-create-repo.test.ts pattern). Every test uses its own
 * installation id so the module token cache never bleeds between tests.
 * Fake timers drive the retry backoff; aborts come from an injected
 * AbortController (fake timers do not fire AbortSignal.timeout).
 */
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
process.env.CUSTOMER_GITHUB_APP_ID = "12346";
process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;

import { describe, test, expect, vi, beforeEach, afterEach, afterAll } from "vitest";

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

vi.mock("../server/observability", () => ({
  reportSilentFallback: vi.fn(),
  warnSilentFallback: vi.fn(),
}));

vi.mock("../server/logger", () => {
  const l = { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn(), child: vi.fn() };
  l.child.mockReturnValue(l);
  return { default: l, createChildLogger: () => l };
});

import {
  findRepoInstallation,
  checkCallerRepoWriteAccess,
  checkCallerCanCreateRepoUnder,
  findInstallationForLoginDetailed,
  findInstallationForLogin,
  checkAppAuth,
  generateInstallationToken,
} from "../server/github-app";
import { OpsInstallationNotAllowedError } from "../server/github/installation-errors";
import {
  OPS_ALLOWED_ACCOUNT_IDS,
  _resetOpsBindingStateForTesting,
} from "../server/github/ops-bindings";
import { loadGithubFixture, type GithubFixtureName } from "./fixtures/github/load";

// ---------------------------------------------------------------------------
// Fetch router: each route is a URL predicate plus a queue of responders. A
// request whose signal is already aborted rejects like undici does.
// ---------------------------------------------------------------------------

type Responder = () => Response | Promise<Response>;
interface Route {
  name: string;
  match: (url: string, init: RequestInit) => boolean;
  queue: Responder[];
}
let routes: Route[] = [];

function route(name: string, match: Route["match"], ...queue: Responder[]): void {
  routes.push({ name, match, queue });
}

function json(status: number, body: unknown): Responder {
  return () =>
    new Response(JSON.stringify(body), {
      status,
      headers: { "content-type": "application/json" },
    });
}
function fixture(status: number, name: GithubFixtureName, patch: Record<string, unknown> = {}): Responder {
  return json(status, { ...loadGithubFixture<Record<string, unknown>>(name), ...patch });
}
function bare(status: number, headers: Record<string, string> = {}): Responder {
  return () => new Response(null, { status, headers });
}
function networkError(): Responder {
  return () => {
    throw new TypeError("fetch failed");
  };
}
function tokenOk(): Responder {
  return json(201, {
    ...loadGithubFixture<Record<string, unknown>>("installation-access-token"),
    expires_at: new Date(Date.now() + 3_600_000).toISOString(),
  });
}

function calls(substr: string): number {
  return mockFetch.mock.calls.filter((c) => String(c[0]).includes(substr)).length;
}
function urls(): string[] {
  return mockFetch.mock.calls.map((c) => String(c[0]));
}

beforeEach(() => {
  vi.useFakeTimers();
  _resetOpsBindingStateForTesting();
  routes = [];
  mockFetch.mockReset();
  mockFetch.mockImplementation(async (input: unknown, init: RequestInit = {}) => {
    const url = String(input);
    if (init.signal?.aborted) {
      throw new DOMException("This operation was aborted", "AbortError");
    }
    const r = routes.find((x) => x.match(url, init));
    if (r) {
      const next = r.queue.length > 1 ? r.queue.shift()! : r.queue[0];
      if (!next) throw new Error(`route ${r.name} has no responder`);
      return next();
    }
    const instMatch = /^https:\/\/api\.github\.com\/app\/installations\/(\d+)$/.exec(url);
    if (instMatch) {
      return new Response(
        JSON.stringify({
          id: Number(instMatch[1]),
          account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "jikig-ai", type: "Organization" },
          suspended_at: null,
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      );
    }
    throw new Error(`unrouted fetch: ${url}`);
  });
});

afterEach(() => {
  vi.useRealTimers();
});

async function settle<T>(p: Promise<T>): Promise<T> {
  await vi.runAllTimersAsync();
  return p;
}

let nextId = 3000;
const uid = () => nextId++;

const isLookup = (owner: string, repo: string) => (u: string) =>
  u === `https://api.github.com/repos/${owner}/${repo}/installation`;
const isPermission = (u: string) => u.includes("/collaborators/") && u.endsWith("/permission");
const isMint = (id: number) => (u: string) => u.endsWith(`/app/installations/${id}/access_tokens`);
const isDetails = (id: number) => (u: string) => u === `https://api.github.com/app/installations/${id}`;
const isMembership = (u: string) => u.includes("/memberships/");

// ---------------------------------------------------------------------------
// findRepoInstallation (AC-P2)
// ---------------------------------------------------------------------------

const ALLOWED_OPS_ACCOUNT_PATCH = {
  account: {
    login: "synthetic-org",
    id: OPS_ALLOWED_ACCOUNT_IDS[0],
    type: "Organization",
  },
};

describe("findRepoInstallation", () => {
  test("200 returns found with suspended=false and the account", async () => {
    route("lookup", isLookup("synthetic-org", "synthetic-repo"), fixture(200, "repo-installation-200", ALLOWED_OPS_ACCOUNT_PATCH));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "synthetic-repo" }));
    expect(r).toEqual({
      status: "found",
      installationId: 4201,
      suspended: false,
      account: { login: "synthetic-org", type: "Organization" },
    });
    expect(calls("/installation")).toBe(1);
  });

  test("T5: ops returns not-found for external or suspended repo installations", async () => {
    route("lookup-ext", isLookup("external-org", "ext-repo"), fixture(200, "repo-installation-200", {
      account: { login: "external-org", id: 999999999, type: "Organization" },
    }));
    expect(await settle(findRepoInstallation("ops", { owner: "external-org", repo: "ext-repo" }))).toEqual({
      status: "not-found",
    });

    route("lookup-susp", isLookup("synthetic-org", "susp-repo"), fixture(200, "repo-installation-200-suspended", ALLOWED_OPS_ACCOUNT_PATCH));
    expect(await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "susp-repo" }))).toEqual({
      status: "not-found",
    });
  });

  test("200 for a suspended customer installation returns suspended=true", async () => {
    route("lookup", isLookup("synthetic-org", "synthetic-repo"), fixture(200, "repo-installation-200-suspended"));
    const r = await settle(findRepoInstallation("customer", { owner: "synthetic-org", repo: "synthetic-repo" }));
    expect(r).toMatchObject({ status: "found", installationId: 4202, suspended: true });
  });

  test("uses the App JWT, manual redirects, and encodes path segments", async () => {
    route("lookup", (u) => u.includes("/installation"), fixture(200, "repo-installation-200", ALLOWED_OPS_ACCOUNT_PATCH));
    await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "a b" }));
    const [url, init] = mockFetch.mock.calls[0] as [string, RequestInit];
    expect(url).toBe("https://api.github.com/repos/synthetic-org/a%20b/installation");
    expect(init.redirect).toBe("manual");
    expect((init.headers as Record<string, string>).Authorization).toMatch(/^Bearer /);
  });

  test("404 three times is not-found after three calls with 1 s then 2 s backoff", async () => {
    route("lookup", isLookup("synthetic-org", "r404"), bare(404));
    const p = findRepoInstallation("ops", { owner: "synthetic-org", repo: "r404" });
    await vi.advanceTimersByTimeAsync(0);
    expect(calls("/installation")).toBe(1);
    await vi.advanceTimersByTimeAsync(999);
    expect(calls("/installation")).toBe(1);
    await vi.advanceTimersByTimeAsync(1);
    expect(calls("/installation")).toBe(2);
    await vi.advanceTimersByTimeAsync(1_999);
    expect(calls("/installation")).toBe(2);
    await vi.advanceTimersByTimeAsync(1);
    expect(calls("/installation")).toBe(3);
    expect(await p).toEqual({ status: "not-found" });
  });

  test("retryOn404: false: the first 404 is not-found, after one call", async () => {
    route("lookup", isLookup("synthetic-org", "r404once"), bare(404));
    const p = findRepoInstallation("ops", { owner: "synthetic-org", repo: "r404once", retryOn404: false });
    await vi.advanceTimersByTimeAsync(0);
    expect(await p).toEqual({ status: "not-found" });
    expect(calls("/installation")).toBe(1);
  });

  test("404 then 200 is found", async () => {
    route("lookup", isLookup("synthetic-org", "fresh"), bare(404), fixture(200, "repo-installation-200", ALLOWED_OPS_ACCOUNT_PATCH));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "fresh" }));
    expect(r.status).toBe("found");
    expect(calls("/installation")).toBe(2);
  });

  test("301 is not-found with one call", async () => {
    route("lookup", isLookup("synthetic-org", "moved"), bare(301, { location: "https://api.github.com/repositories/1" }));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "moved" }));
    expect(r).toEqual({ status: "not-found" });
    expect(calls("/installation")).toBe(1);
  });

  test("401 then 200 is found", async () => {
    route("lookup", isLookup("synthetic-org", "r401"), bare(401), fixture(200, "repo-installation-200", ALLOWED_OPS_ACCOUNT_PATCH));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "r401" }));
    expect(r.status).toBe("found");
  });

  test("401 three times is indeterminate", async () => {
    route("lookup", isLookup("synthetic-org", "r401x"), bare(401));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "r401x" }));
    expect(r).toEqual({ status: "indeterminate" });
    expect(calls("/installation")).toBe(3);
  });

  test("5xx three times is indeterminate", async () => {
    route("lookup", isLookup("synthetic-org", "r5xx"), bare(502));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "r5xx" }));
    expect(r).toEqual({ status: "indeterminate" });
    expect(calls("/installation")).toBe(3);
  });

  test("network failure three times is indeterminate", async () => {
    route("lookup", isLookup("synthetic-org", "rnet"), networkError());
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "rnet" }));
    expect(r).toEqual({ status: "indeterminate" });
    expect(calls("/installation")).toBe(3);
  });

  test("403 is indeterminate with one call", async () => {
    route("lookup", isLookup("synthetic-org", "r403"), json(403, loadGithubFixture("error-403")));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "r403" }));
    expect(r).toEqual({ status: "indeterminate" });
    expect(calls("/installation")).toBe(1);
  });

  test("a body that fails to parse is indeterminate", async () => {
    route("lookup", isLookup("synthetic-org", "rbad"), () => new Response("not json", { status: 200 }));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "rbad" }));
    expect(r).toEqual({ status: "indeterminate" });
  });

  test("a body without account is indeterminate", async () => {
    const { account: _drop, ...noAccount } = loadGithubFixture<{ account: unknown }>("repo-installation-200");
    route("lookup", isLookup("synthetic-org", "rnoacct"), json(200, noAccount));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "rnoacct" }));
    expect(r).toEqual({ status: "indeterminate" });
  });

  test("an aborted signal is indeterminate with zero fetches", async () => {
    const ac = new AbortController();
    ac.abort();
    route("lookup", () => true, fixture(200, "repo-installation-200"));
    const r = await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "x", signal: ac.signal }));
    expect(r).toEqual({ status: "indeterminate" });
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("an abort during the 404 backoff is indeterminate, never not-found", async () => {
    const ac = new AbortController();
    route("lookup", isLookup("synthetic-org", "rabort"), bare(404));
    const p = findRepoInstallation("ops", { owner: "synthetic-org", repo: "rabort", signal: ac.signal });
    await vi.advanceTimersByTimeAsync(0);
    expect(calls("/installation")).toBe(1);
    ac.abort();
    await vi.runAllTimersAsync();
    expect(await p).toEqual({ status: "indeterminate" });
    expect(calls("/installation")).toBe(1);
  });

  test("the caller signal reaches fetch combined with the timeout", async () => {
    const ac = new AbortController();
    route("lookup", () => true, fixture(200, "repo-installation-200"));
    await settle(findRepoInstallation("ops", { owner: "synthetic-org", repo: "sig", signal: ac.signal }));
    const init = mockFetch.mock.calls[0][1] as RequestInit;
    expect(init.signal).toBeInstanceOf(AbortSignal);
    expect(init.signal).not.toBe(ac.signal);
    expect(init.signal!.aborted).toBe(false);
    ac.abort();
    expect(init.signal!.aborted).toBe(true);
  });
});

// ---------------------------------------------------------------------------
// checkCallerRepoWriteAccess (AC-P3)
// ---------------------------------------------------------------------------

describe("checkCallerRepoWriteAccess", () => {
  function args(over: Partial<{ login: string; signal: AbortSignal }> = {}) {
    return { installationId: uid(), owner: "synthetic-org", repo: "synthetic-repo", login: "synthetic-user", ...over };
  }

  test("permission write is write, using the installation token of the given id", async () => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-write"));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("write");
    expect(urls()).toContain(
      "https://api.github.com/repos/synthetic-org/synthetic-repo/collaborators/synthetic-user/permission",
    );
    const permCall = mockFetch.mock.calls.find((c) => isPermission(String(c[0])))!;
    expect(((permCall[1] as RequestInit).headers as Record<string, string>).Authorization).toMatch(/^token /);
  });

  test("permission admin is write", async () => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-write", { permission: "admin" }));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("write");
  });

  test("permission read is no-write", async () => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-read"));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("no-write");
  });

  test("role_name is ignored: read permission with admin role_name is no-write", async () => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-read", { permission: "read", role_name: "admin" }));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("no-write");
  });

  test("role_name is ignored: write permission with read role_name is write", async () => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-write", { permission: "write", role_name: "read" }));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("write");
  });

  test.each(["maintain", "WRITE", "triage", "none"])("permission %s is no-write", async (perm) => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-read", { permission: perm }));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("no-write");
  });

  test("404 is no-write with one call", async () => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, json(404, loadGithubFixture("error-404")));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("no-write");
    expect(mockFetch.mock.calls.filter((c) => isPermission(String(c[0])))).toHaveLength(1);
  });

  test("a login with an underscore is accepted and fetched", async () => {
    const a = args({ login: "synthetic_user" });
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-write"));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("write");
    expect(urls().some((u) => u.includes("/collaborators/synthetic_user/permission"))).toBe(true);
  });

  test("an invalid login is no-write with zero fetches", async () => {
    expect(await settle(checkCallerRepoWriteAccess("ops", args({ login: "bad login!" })))).toBe("no-write");
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("a mint that fails on every retry is indeterminate", async () => {
    const a = args();
    route("mint", isMint(a.installationId), bare(401));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("indeterminate");
    expect(mockFetch.mock.calls.filter((c) => isPermission(String(c[0])))).toHaveLength(0);
  });

  test.each([
    ["a 3xx", bare(302, { location: "https://api.github.com/x" })],
    ["a 401", bare(401)],
    ["a 403", json(403, loadGithubFixture("error-403"))],
    ["a 422", bare(422)],
    ["5xx three times", bare(503)],
    ["a body that fails to parse", () => new Response("{", { status: 200 })],
    ["a body without permission", json(200, { role_name: "write" })],
    ["a network failure three times", networkError()],
  ])("%s is indeterminate", async (_label, responder) => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, responder);
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("indeterminate");
  });

  test("5xx is retried twice (three calls)", async () => {
    const a = args();
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, bare(500));
    await settle(checkCallerRepoWriteAccess("ops", a));
    expect(mockFetch.mock.calls.filter((c) => isPermission(String(c[0])))).toHaveLength(3);
  });

  test("an abort is indeterminate", async () => {
    const ac = new AbortController();
    ac.abort();
    const a = args({ signal: ac.signal });
    route("mint", isMint(a.installationId), tokenOk());
    route("perm", isPermission, fixture(200, "collaborator-permission-200-write"));
    expect(await settle(checkCallerRepoWriteAccess("ops", a))).toBe("indeterminate");
    expect(mockFetch.mock.calls.filter((c) => isPermission(String(c[0])))).toHaveLength(0);
  });
});

// ---------------------------------------------------------------------------
// checkCallerCanCreateRepoUnder (AC-P4)
// ---------------------------------------------------------------------------

describe("checkCallerCanCreateRepoUnder", () => {
  function details(id: number, account: { login: string; type: string; id?: number }, suspended_at: string | null = null): Responder {
    return json(200, { ...loadGithubFixture<Record<string, unknown>>("installation-200"), id, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], ...account }, suspended_at });
  }

  test("an invalid login is denied with zero fetches", async () => {
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: uid(), callerLogin: "bad login!" }));
    expect(r.status).toBe("denied");
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("T5: external personal ops installation is refused before any token mint", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-user", type: "User", id: 999999999 }));
    const p = checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-user" });
    const caught = p.catch((err: unknown) => err);
    await vi.runAllTimersAsync();
    expect(await caught).toBeInstanceOf(OpsInstallationNotAllowedError);
    expect(urls().some((u) => u.includes("/access_tokens"))).toBe(false);
  });

  test("a suspended installation is denied with no token mint", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-org", type: "Organization" }, "2026-01-02T00:00:00Z"));
    route("mint", isMint(id), tokenOk());
    route("membership", isMembership, fixture(200, "org-membership-200-admin-active"));
    const r = await settle(checkCallerCanCreateRepoUnder("customer", { installationId: id, callerLogin: "synthetic-member" }));
    expect(r.status).toBe("denied");
    expect(urls().some((u) => u.includes("/access_tokens"))).toBe(false);
  });

  test("control: the same org installation with suspended_at null mints a token", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-org", type: "Organization" }, null));
    route("mint", isMint(id), tokenOk());
    route("membership", isMembership, fixture(200, "org-membership-200-admin-active"));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-member" }));
    expect(r.status).toBe("allowed");
    expect(urls().some((u) => u.includes(`/app/installations/${id}/access_tokens`))).toBe(true);
  });

  test("an unparseable suspended_at is treated as suspended", async () => {
    const id = uid();
    route("details", isDetails(id), json(200, { id, account: { login: "synthetic-user", id: 1, type: "User" }, suspended_at: 12 }));
    const r = await settle(checkCallerCanCreateRepoUnder("customer", { installationId: id, callerLogin: "synthetic-user" }));
    expect(r.status).toBe("denied");
  });

  test("personal account with a case-insensitive login match is allowed", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "Synthetic-User", type: "User" }));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-user" }));
    expect(r.status).toBe("allowed");
    expect(urls().some((u) => u.includes("/access_tokens"))).toBe(false);
  });

  test("personal account with a different login is denied", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-owner", type: "User" }));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-user" }));
    expect(r.status).toBe("denied");
  });

  test("org admin with active state is allowed via /memberships", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-org", type: "Organization" }));
    route("mint", isMint(id), tokenOk());
    route("membership", isMembership, fixture(200, "org-membership-200-admin-active"));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-member" }));
    expect(r.status).toBe("allowed");
    expect(urls()).toContain("https://api.github.com/orgs/synthetic-org/memberships/synthetic-member");
  });

  test.each([
    ["a member role", fixture(200, "org-membership-200-member-active")],
    ["a pending state", fixture(200, "org-membership-200-admin-pending")],
    ["a 404", json(404, loadGithubFixture("error-404"))],
  ])("org with %s is denied", async (_label, responder) => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-org", type: "Organization" }));
    route("mint", isMint(id), tokenOk());
    route("membership", isMembership, responder);
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-member" }));
    expect(r.status).toBe("denied");
  });

  test("org membership body missing state is indeterminate", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-org", type: "Organization" }));
    route("mint", isMint(id), tokenOk());
    route("membership", isMembership, json(200, { role: "admin" }));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-member" }));
    expect(r.status).toBe("indeterminate");
  });

  test("another account type is denied", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-ent", type: "Enterprise" }));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-ent" }));
    expect(r.status).toBe("denied");
  });

  test("a mint failure is indeterminate", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-org", type: "Organization" }));
    route("mint", isMint(id), bare(500));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-member" }));
    expect(r.status).toBe("indeterminate");
  });

  test("membership 5xx three times is indeterminate", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-org", type: "Organization" }));
    route("mint", isMint(id), tokenOk());
    route("membership", isMembership, bare(502));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-member" }));
    expect(r.status).toBe("indeterminate");
    expect(mockFetch.mock.calls.filter((c) => isMembership(String(c[0])))).toHaveLength(3);
  });

  test("installation details 5xx three times is indeterminate", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-user", type: "User" }), bare(500));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-user" }));
    expect(r.status).toBe("indeterminate");
  });

  test("an aborted signal is indeterminate", async () => {
    const ac = new AbortController();
    ac.abort();
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-user", type: "User" }));
    const r = await settle(
      checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-user", signal: ac.signal }),
    );
    expect(r.status).toBe("indeterminate");
  });

  test("returns a reasonClass beside the status", async () => {
    const id = uid();
    route("details", isDetails(id), details(id, { login: "synthetic-owner", type: "User" }));
    const r = await settle(checkCallerCanCreateRepoUnder("ops", { installationId: id, callerLogin: "synthetic-user" }));
    expect(typeof r.reasonClass).toBe("string");
    expect(r.reasonClass.length).toBeGreaterThan(0);
  });
});

// ---------------------------------------------------------------------------
// findInstallationForLoginDetailed
// ---------------------------------------------------------------------------

describe("findInstallationForLoginDetailed", () => {
  const isPersonal = (u: string) => u.includes("/users/") && u.endsWith("/installation");
  const isList = (u: string) => u.includes("/app/installations?per_page=100");

  test("personal install found is not degraded", async () => {
    route("personal", isPersonal, json(200, {
      ...loadGithubFixture<Record<string, unknown>>("installation-200"),
      id: 3101,
      account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "synthetic-user", type: "User" },
    }));
    expect(await settle(findInstallationForLoginDetailed("ops", "synthetic-user"))).toEqual({
      installationId: 3101,
      degraded: false,
    });
  });

  test("a clean miss is not degraded", async () => {
    route("personal", isPersonal, bare(404));
    route("list", isList, json(200, []));
    expect(await settle(findInstallationForLoginDetailed("ops", "synthetic-user"))).toEqual({
      installationId: null,
      degraded: false,
    });
  });

  test("a non-404 personal lookup sets degraded", async () => {
    route("personal", isPersonal, bare(500));
    route("list", isList, json(200, []));
    expect(await settle(findInstallationForLoginDetailed("ops", "synthetic-user"))).toEqual({
      installationId: null,
      degraded: true,
    });
  });

  test("a failed list sets degraded", async () => {
    route("personal", isPersonal, bare(404));
    route("list", isList, bare(500));
    expect((await settle(findInstallationForLoginDetailed("ops", "synthetic-user"))).degraded).toBe(true);
  });

  test("a mint failure for an org sets degraded", async () => {
    const id = uid();
    route("personal", isPersonal, bare(404));
    route("list", isList, json(200, [{ id, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "synthetic-org", type: "Organization" } }]));
    route("mint", isMint(id), bare(500));
    expect(await settle(findInstallationForLoginDetailed("ops", "synthetic-user"))).toEqual({
      installationId: null,
      degraded: true,
    });
  });

  test("an inconclusive org probe sets degraded", async () => {
    const id = uid();
    route("personal", isPersonal, bare(404));
    route("list", isList, json(200, [{ id, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "synthetic-org", type: "Organization" } }]));
    route("mint", isMint(id), tokenOk());
    route("members", (u) => u.includes("/members/"), bare(503));
    expect(await settle(findInstallationForLoginDetailed("ops", "synthetic-user"))).toEqual({
      installationId: null,
      degraded: true,
    });
  });

  test("an org member is found", async () => {
    const id = uid();
    route("personal", isPersonal, bare(404));
    route("list", isList, json(200, [{ id, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "synthetic-org", type: "Organization" } }]));
    route("mint", isMint(id), tokenOk());
    route("members", (u) => u.includes("/members/"), bare(204));
    expect((await settle(findInstallationForLoginDetailed("ops", "synthetic-user"))).installationId).toBe(id);
  });

  test("findInstallationForLogin delegates and returns only the id", async () => {
    route("personal", isPersonal, bare(500));
    route("list", isList, json(200, []));
    expect(await settle(findInstallationForLogin("ops", "synthetic-user"))).toBeNull();
  });
});

// ---------------------------------------------------------------------------
// checkAppAuth
// ---------------------------------------------------------------------------

describe("checkAppAuth", () => {
  test("a 200 from GET /app is true", async () => {
    route("app", (u) => u === "https://api.github.com/app", json(200, { slug: "synthetic-app" }));
    expect(await settle(checkAppAuth("ops", ))).toBe(true);
    const init = mockFetch.mock.calls[0][1] as RequestInit;
    expect(init.method ?? "GET").toBe("GET");
  });

  test("a 401 is false", async () => {
    route("app", (u) => u === "https://api.github.com/app", bare(401));
    expect(await settle(checkAppAuth("ops", ))).toBe(false);
  });

  test("a network failure is false", async () => {
    route("app", (u) => u === "https://api.github.com/app", networkError());
    expect(await settle(checkAppAuth("ops", ))).toBe(false);
  });
});

// ---------------------------------------------------------------------------
// caller deadline on installation token mints (PERF-1)
// ---------------------------------------------------------------------------

describe("caller deadline on installation token mints", () => {
  test("an aborted caller signal reaches the token exchange", async () => {
    const id = uid();
    route("mint", isMint(id), tokenOk());
    const ctl = new AbortController();
    ctl.abort();
    const outcome = generateInstallationToken("ops", id, { signal: ctl.signal }).then(
      () => "minted",
      () => "rejected",
    );
    await vi.runAllTimersAsync();
    expect(await outcome).toBe("rejected");
  });

  test("a deadline during the 401 backoff stops the mint without another exchange", async () => {
    const id = uid();
    route("mint", isMint(id), bare(401));
    const ctl = new AbortController();
    const p = generateInstallationToken("ops", id, { signal: ctl.signal });
    const settled = p.then(
      () => "resolved",
      (e: Error) => e.message,
    );
    await vi.advanceTimersByTimeAsync(0);
    ctl.abort();
    await vi.runAllTimersAsync();
    expect(await settled).toMatch(/caller deadline/);
    expect(calls(`/app/installations/${id}/access_tokens`)).toBe(1);
  });

  test("an abort cuts the 401 backoff short instead of waiting it out", async () => {
    const id = uid();
    route("mint", isMint(id), bare(401));
    const ctl = new AbortController();
    let outcome: string | null = null;
    const done = generateInstallationToken("ops", id, { signal: ctl.signal }).then(
      () => (outcome = "resolved"),
      (e: Error) => (outcome = e.message),
    );
    await vi.advanceTimersByTimeAsync(0);
    ctl.abort();
    await vi.advanceTimersByTimeAsync(1);
    expect(outcome).toMatch(/caller deadline/);
    await done;
  });

  test("an org mint stuck in the 401 backoff stops at the caller deadline", async () => {
    const only = uid();
    const ctl = new AbortController();
    route("personal", (u) => u.includes("/users/") && u.endsWith("/installation"), bare(404));
    route(
      "list",
      (u) => u.includes("/app/installations?per_page=100"),
      json(200, [{ id: only, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "synthetic-org-c", type: "Organization" } }]),
    );
    route("mint-only", isMint(only), bare(401));
    const p = findInstallationForLoginDetailed("ops", "synthetic-user", ctl.signal);
    await vi.advanceTimersByTimeAsync(0);
    ctl.abort();
    const r = await settle(p);
    expect(r.installationId).toBeNull();
    expect(calls(`/app/installations/${only}/access_tokens`)).toBe(1);
  });

  test("the org scan stops minting once the caller deadline has passed", async () => {
    const first = uid();
    const second = uid();
    const ctl = new AbortController();
    route("personal", (u) => u.includes("/users/") && u.endsWith("/installation"), bare(404));
    route(
      "list",
      (u) => u.includes("/app/installations?per_page=100"),
      json(200, [
        { id: first, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "synthetic-org-a", type: "Organization" } },
        { id: second, account: { id: OPS_ALLOWED_ACCOUNT_IDS[0], login: "synthetic-org-b", type: "Organization" } },
      ]),
    );
    route("mint-first", isMint(first), () => {
      ctl.abort();
      return tokenOk()();
    });
    route("mint-second", isMint(second), tokenOk());
    route("members", (u) => u.includes("/members/"), bare(204));
    const r = await settle(findInstallationForLoginDetailed("ops", "synthetic-user", ctl.signal));
    expect(r).toEqual({ installationId: null, degraded: true });
    expect(calls(`/app/installations/${second}/access_tokens`)).toBe(0);
  });
});
