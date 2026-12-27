/**
 * verifyInstallationOwnership (AC-P10) — authorization hardening on the
 * repo-setup path.
 *
 * Every refusal returns one shared 403 body and every upstream fault one shared
 * 502 body; the reason is only logged. Mocked at the fetch level with a
 * generated RSA key; each test uses its own installation id so the module
 * token cache never bleeds between tests.
 */
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;

import { describe, test, expect, vi, beforeEach, afterEach, afterAll } from "vitest";

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

const { mockReport, mockLog } = vi.hoisted(() => ({
  mockReport: vi.fn(),
  mockLog: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn(), child: vi.fn() },
}));

vi.mock("../server/observability", () => ({
  reportSilentFallback: mockReport,
  warnSilentFallback: vi.fn(),
}));

vi.mock("../server/logger", () => {
  mockLog.child.mockReturnValue(mockLog);
  return { default: mockLog, createChildLogger: () => mockLog };
});

import {
  verifyInstallationOwnership,
  INSTALLATION_REFUSAL_ERROR,
  INSTALLATION_FAULT_ERROR,
} from "../server/github-app";
import {
  OPS_ALLOWED_ACCOUNT_IDS,
  _resetOpsBindingStateForTesting,
} from "../server/github/ops-bindings";
import { loadGithubFixture } from "./fixtures/github/load";

type Responder = () => Response;
const json = (status: number, body: unknown): Responder => () =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const bare = (status: number): Responder => () => new Response(null, { status });
const networkError = (): Responder => () => {
  throw new TypeError("fetch failed");
};
const tokenOk = (): Responder =>
  json(201, {
    ...loadGithubFixture<Record<string, unknown>>("installation-access-token"),
    expires_at: new Date(Date.now() + 3_600_000).toISOString(),
  });

const routes: Array<{ match: (u: string) => boolean; queue: Responder[] }> = [];
function route(match: (u: string) => boolean, ...queue: Responder[]) {
  routes.push({ match, queue });
}

beforeEach(() => {
  vi.useFakeTimers();
  _resetOpsBindingStateForTesting();
  routes.length = 0;
  mockFetch.mockReset();
  mockReport.mockReset();
  mockLog.warn.mockReset();
  mockLog.error.mockReset();
  mockLog.info.mockReset();
  mockFetch.mockImplementation(async (input: unknown) => {
    const url = String(input);
    const r = routes.find((x) => x.match(url));
    if (!r) throw new Error(`unrouted fetch: ${url}`);
    const next = r.queue.length > 1 ? r.queue.shift()! : r.queue[0];
    return next();
  });
});

afterEach(() => {
  vi.useRealTimers();
});

async function settle<T>(p: Promise<T>): Promise<T> {
  await vi.runAllTimersAsync();
  return p;
}

let nextId = 5000;
const uid = () => nextId++;

const isDetails = (id: number) => (u: string) => u === `https://api.github.com/app/installations/${id}`;
const isMint = (id: number) => (u: string) => u.endsWith(`/app/installations/${id}/access_tokens`);
const isMembers = (u: string) => u.includes("/members/");

function details(id: number, account: unknown, suspended_at: unknown = null): Responder {
  return json(200, { ...loadGithubFixture<Record<string, unknown>>("installation-200"), id, account, suspended_at });
}
const ORG = { login: "synthetic-org", id: OPS_ALLOWED_ACCOUNT_IDS[0], type: "Organization" };
const USER = { login: "synthetic-user", id: OPS_ALLOWED_ACCOUNT_IDS[0], type: "User" };
const EXTERNAL_ORG = { login: "external-org", id: 999999999, type: "Organization" };
const EXTERNAL_USER = { login: "external-user", id: 999999998, type: "User" };

const REFUSAL = { verified: false, status: 403, error: INSTALLATION_REFUSAL_ERROR };
const FAULT = { verified: false, status: 502, error: INSTALLATION_FAULT_ERROR };

describe("verifyInstallationOwnership", () => {
  test("the shared bodies are the documented copy", () => {
    expect(INSTALLATION_REFUSAL_ERROR).toBe("This GitHub installation can't be connected to your account.");
    expect(INSTALLATION_FAULT_ERROR).toBe("Couldn't verify the GitHub installation right now. Please retry.");
  });

  test("personal arm: matching login (case-insensitive) is verified", async () => {
    const id = uid();
    route(isDetails(id), details(id, { ...USER, login: "Synthetic-User" }));
    expect(await settle(verifyInstallationOwnership("ops", id, "synthetic-user"))).toEqual({ verified: true });
  });

  test("org arm: a confirmed member is verified", async () => {
    const id = uid();
    route(isDetails(id), details(id, ORG));
    route(isMint(id), tokenOk());
    route(isMembers, bare(204));
    expect(await settle(verifyInstallationOwnership("ops", id, "synthetic-user"))).toEqual({ verified: true });
  });

  describe("refusals share one 403 body", () => {
    const cases: Array<[string, (id: number) => void]> = [
      ["installation not found", (id) => route(isDetails(id), bare(404))],
      ["installation without an account", (id) => route(isDetails(id), json(200, { id, account: null }))],
      ["installation account with an invalid login", (id) => route(isDetails(id), details(id, { ...USER, login: "bad login!" }))],
      ["suspended installation", (id) => {
        route(isDetails(id), details(id, ORG, "2026-01-02T00:00:00Z"));
        route(isMint(id), tokenOk());
        route(isMembers, bare(204));
      }],
      ["org non-member", (id) => {
        route(isDetails(id), details(id, ORG));
        route(isMint(id), tokenOk());
        route(isMembers, bare(404));
      }],
      ["personal installation of another account", (id) => route(isDetails(id), details(id, { ...USER, login: "synthetic-other" }))],
      ["T5: external ops org installation", (id) => {
        route(isDetails(id), details(id, EXTERNAL_ORG));
        route(isMint(id), tokenOk());
        route(isMembers, bare(204));
      }],
      ["T5: external ops personal installation", (id) => route(isDetails(id), details(id, { ...EXTERNAL_USER, login: "synthetic-user" }))],
    ];

    test.each(cases)("%s", async (_label, setup) => {
      const id = uid();
      setup(id);
      const r = await settle(verifyInstallationOwnership("ops", id, "synthetic-user"));
      expect(r).toEqual(REFUSAL);
      expect(r).not.toHaveProperty("reason");
      const own = mockReport.mock.calls.filter(
        (c) => (c[1] as { op?: string })?.op === "verify-installation-ownership",
      );
      expect(own).toHaveLength(0);
      expect(mockLog.warn).toHaveBeenCalled();
    });
  });

  describe("faults share one 502 body and report through the message path", () => {
    const cases: Array<[string, (id: number) => void, string]> = [
      ["installation fetch 500", (id) => route(isDetails(id), details(id, ORG), bare(500)), "installation-fetch-failed"],
      ["installation fetch network failure", (id) => route(isDetails(id), details(id, ORG), networkError()), "installation-fetch-failed"],
      ["token mint failure", (id) => {
        route(isDetails(id), details(id, ORG));
        route(isMint(id), bare(500));
      }, "token-mint-failed"],
      ["inconclusive membership answer", (id) => {
        route(isDetails(id), details(id, ORG));
        route(isMint(id), tokenOk());
        route(isMembers, bare(503));
      }, "membership-indeterminate"],
    ];

    test.each(cases)("%s", async (_label, setup, reason) => {
      const id = uid();
      setup(id);
      const r = await settle(verifyInstallationOwnership("ops", id, "synthetic-user"));
      expect(r).toEqual(FAULT);
      expect(r).not.toHaveProperty("reason");
      const own = mockReport.mock.calls.filter(
        (c) => (c[1] as { op?: string })?.op === "verify-installation-ownership",
      );
      expect(own).toHaveLength(1);
      expect(own[0][0]).toBeNull();
      expect(own[0][1]).toMatchObject({ feature: "github-app", op: "verify-installation-ownership", tags: { reason } });
      expect(mockLog.error).toHaveBeenCalled();
    });
  });

  test("suspended: no /access_tokens URL is fetched", async () => {
    const id = uid();
    route(isDetails(id), details(id, ORG, "2026-01-02T00:00:00Z"));
    route(isMint(id), tokenOk());
    route(isMembers, bare(204));
    await settle(verifyInstallationOwnership("ops", id, "synthetic-user"));
    expect(mockFetch.mock.calls.some((c) => String(c[0]).includes("/access_tokens"))).toBe(false);
  });

  test("control: the same org installation not suspended does fetch /access_tokens", async () => {
    const id = uid();
    route(isDetails(id), details(id, ORG, null));
    route(isMint(id), tokenOk());
    route(isMembers, bare(204));
    await settle(verifyInstallationOwnership("ops", id, "synthetic-user"));
    expect(mockFetch.mock.calls.some((c) => String(c[0]).includes(`/app/installations/${id}/access_tokens`))).toBe(true);
  });

  test("an unparseable suspended_at is refused", async () => {
    const id = uid();
    route(isDetails(id), details(id, USER, { not: "a string" }));
    expect(await settle(verifyInstallationOwnership("ops", id, "synthetic-user"))).toEqual(REFUSAL);
  });

  test("the membership probe retries a transient 5xx before verifying", async () => {
    const id = uid();
    route(isDetails(id), details(id, ORG));
    route(isMint(id), tokenOk());
    route(isMembers, bare(502), bare(204));
    expect(await settle(verifyInstallationOwnership("ops", id, "synthetic-user"))).toEqual({ verified: true });
    expect(mockFetch.mock.calls.filter((c) => isMembers(String(c[0])))).toHaveLength(2);
  });

  test("never throws: a thrown JWT signer becomes the fault body", async () => {
    const id = uid();
    const saved = process.env.GITHUB_APP_PRIVATE_KEY;
    process.env.GITHUB_APP_PRIVATE_KEY = "not a pem";
    try {
      const r = await settle(verifyInstallationOwnership("ops", id, "synthetic-user"));
      expect(r).toEqual(FAULT);
    } finally {
      process.env.GITHUB_APP_PRIVATE_KEY = saved;
    }
  });

  test("no log line carries the expected login or the org login", async () => {
    const scenarios: Array<(id: number) => void> = [
      (id) => route(isDetails(id), details(id, { ...USER, login: "synthetic-other" })),
      (id) => {
        route(isDetails(id), details(id, ORG));
        route(isMint(id), tokenOk());
        route(isMembers, bare(404));
      },
      (id) => {
        route(isDetails(id), details(id, ORG));
        route(isMint(id), tokenOk());
        route(isMembers, bare(503));
      },
    ];
    for (const s of scenarios) {
      const id = uid();
      s(id);
      await settle(verifyInstallationOwnership("ops", id, "synthetic-caller"));
    }
    const logged = JSON.stringify([...mockLog.warn.mock.calls, ...mockLog.error.mock.calls]);
    expect(logged).not.toContain("synthetic-caller");
    expect(logged).not.toContain("expectedLogin");
    const ownLines = [...mockLog.warn.mock.calls, ...mockLog.error.mock.calls].filter((c) =>
      String(c[1] ?? "").includes("ownership"),
    );
    expect(ownLines.length).toBeGreaterThan(0);
    for (const c of ownLines) {
      expect(c[0]).not.toHaveProperty("org");
      expect(c[0]).not.toHaveProperty("expectedLogin");
    }
  });

  test("an already-aborted signal returns the 502 fault before any fetch and logs zero PII", async () => {
    const id = uid();
    const ac = new AbortController();
    ac.abort();
    const r = await settle(verifyInstallationOwnership("ops", id, "synthetic-caller", ac.signal));
    expect(r).toEqual(FAULT);
    expect(mockFetch).not.toHaveBeenCalled();
    const logged = JSON.stringify([...mockLog.warn.mock.calls, ...mockLog.error.mock.calls]);
    expect(logged).not.toContain("synthetic-caller");
  });

  test("forwards AbortSignal to details, token-mint, and org-membership fetches and aborts mid-flight with zero PII", async () => {
    const id = uid();
    const ac = new AbortController();
    const seenSignals: Array<{ url: string; signal: AbortSignal | null | undefined }> = [];
    route(isDetails(id), details(id, ORG));
    route(isMint(id), tokenOk());
    route(isMembers, bare(204));
    mockFetch.mockImplementation(async (input: unknown, init?: RequestInit) => {
      const url = String(input);
      seenSignals.push({ url, signal: init?.signal });
      const r = routes.find((x) => x.match(url));
      if (!r) throw new Error(`unrouted fetch: ${url}`);
      const next = r.queue.length > 1 ? r.queue.shift()! : r.queue[0];
      return next();
    });

    const ok = await settle(verifyInstallationOwnership("ops", id, "synthetic-caller", ac.signal));
    expect(ok).toEqual({ verified: true });
    // Filter out the shared ops-binding cache lookup (which is raced via awaitWithSignal
    // rather than aborted per-caller); the 3 verify fetches (details, token mint, members)
    // must all link directly to caller signal `ac.signal` via AbortSignal.any.
    const detailsCalls = seenSignals.filter((s) => isDetails(id)(s.url));
    const mintCalls = seenSignals.filter((s) => isMint(id)(s.url));
    const memberCalls = seenSignals.filter((s) => isMembers(s.url));
    expect(detailsCalls.length).toBeGreaterThanOrEqual(2); // 1 shared ops-binding lookup + 1 getInstallationDetails
    expect(mintCalls.length).toBe(1);
    expect(memberCalls.length).toBe(1);
    const linked = [detailsCalls[detailsCalls.length - 1], mintCalls[0], memberCalls[0]];
    for (const s of linked) {
      expect(s.signal?.aborted).toBe(false);
    }
    ac.abort();
    for (const s of linked) {
      expect(s.signal?.aborted).toBe(true);
    }

    // Mid-flight abort during org-membership probe returns 502 fault cleanly with zero PII;
    // capture state in outer variables so verifyInstallationOwnership cannot swallow assertions.
    const id2 = uid();
    const ac2 = new AbortController();
    let memberVisited = false;
    let memberSignalAborted: boolean | undefined;
    routes.length = 0;
    route(isDetails(id2), details(id2, ORG));
    route(isMint(id2), tokenOk());
    mockFetch.mockImplementation(async (input: unknown, init?: RequestInit) => {
      const url = String(input);
      if (isMembers(url)) {
        memberVisited = true;
        ac2.abort();
        memberSignalAborted = init?.signal?.aborted;
        throw new DOMException("aborted", "AbortError");
      }
      const r = routes.find((x) => x.match(url));
      if (!r) throw new Error(`unrouted fetch: ${url}`);
      const next = r.queue.length > 1 ? r.queue.shift()! : r.queue[0];
      return next();
    });

    const aborted = await settle(verifyInstallationOwnership("ops", id2, "synthetic-caller", ac2.signal));
    expect(memberVisited).toBe(true);
    expect(memberSignalAborted).toBe(true);
    expect(aborted).toEqual(FAULT);
    const logged = JSON.stringify([...mockLog.warn.mock.calls, ...mockLog.error.mock.calls]);
    expect(logged).not.toContain("synthetic-caller");
  });
});
