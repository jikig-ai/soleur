/**
 * #14596: the browser client of the decide route. The session part runs on the REAL auth client over a stubbed fetch, because
 * a hand-made fake hides that a refresh which fails for good deletes the session.
 */
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { AuthRetryableFetchError, createClient as createRealClient, type SupabaseClient } from "@supabase/supabase-js";

const h = vi.hoisted(() => ({ client: { value: null as unknown }, warn: vi.fn(), report: vi.fn() }));
vi.mock("@/lib/supabase/client", () => ({ createClient: () => h.client.value }));
vi.mock("@/lib/client-observability", () => ({ warnSilentFallback: h.warn, reportSilentFallback: h.report }));

import { APPROVAL_DECIDE_TIMEOUT_MS, SESSION_REFRESH_TIMEOUT_MS, approvalSignInPath, sendApprovalDecision } from "@/lib/approval-decide-client";
import { PENDING_WATCHDOG_MS } from "@/lib/pending-timing";
import { safeReturnTo } from "@/lib/safe-return-to";
import { APPROVAL_ID } from "./fixtures";

const STORAGE_KEY = "synthetic-auth";
const b64url = (v: unknown) => Buffer.from(JSON.stringify(v), "utf8").toString("base64url");
const token = (aud: string) => `${b64url({ alg: "ES256" })}.${b64url({ aud, exp: 4_102_444_800 })}.synthetic-signature`;
const session = (aud: string) => ({
  access_token: token(aud),
  refresh_token: "synthetic-refresh",
  token_type: "bearer",
  expires_in: 3600,
  expires_at: 4_102_444_800,
  user: { id: "00000000-0000-4000-8000-000000000007", aud },
});

const store = new Map<string, string>();
const storage = { getItem: (k: string) => store.get(k) ?? null, setItem: (k: string, v: string) => void store.set(k, v), removeItem: (k: string) => void store.delete(k) };
const storedAudience = () => {
  const raw = store.get(STORAGE_KEY);
  return raw ? (JSON.parse(raw) as { user: { aud: string } }).user.aud : null;
};

type Impl = (init: RequestInit) => Promise<Response>;
let authCalls: number;
let decideCalls: Array<{ url: string; init: RequestInit; audience: string | null }>;
let onRefresh: Impl;
let onDecide: Impl;

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
/** What `fetch` returns after it followed a redirect. */
const landedOn = (url: string, body = "<html></html>", status = 200) => {
  const r = new Response(body, { status });
  Object.defineProperties(r, { redirected: { value: true }, url: { value: url } });
  return r;
};
const never: Impl = (init) => new Promise((_resolve, reject) => init.signal?.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError"))));
const settledBody = { outcome: "decided", approval: { id: APPROVAL_ID, status: "approved", decided_at: "2026-12-24T10:00:00Z" } };

beforeEach(() => {
  store.clear();
  h.warn.mockReset();
  h.report.mockReset();
  authCalls = 0;
  decideCalls = [];
  onRefresh = async () => json(session("authenticated"));
  onDecide = async () => json(settledBody);
  const stub = async (input: RequestInfo | URL, init: RequestInit = {}) => {
    const url = String(input);
    if (url.includes("/auth/v1/token")) {
      authCalls += 1;
      return onRefresh(init);
    }
    decideCalls.push({ url, init, audience: storedAudience() });
    return onDecide(init);
  };
  vi.stubGlobal("fetch", stub);
  h.client.value = createRealClient("https://synthetic.supabase.test", "synthetic-anon-key", {
    auth: { storage, storageKey: STORAGE_KEY, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: stub as typeof fetch },
  }) satisfies SupabaseClient;
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const signIn = (aud: string) => store.set(STORAGE_KEY, JSON.stringify(session(aud)));
const send = (over: Partial<Parameters<typeof sendApprovalDecision>[0]> = {}) => sendApprovalDecision({ approvalId: APPROVAL_ID, decision: "approve", ...over });
/** Exactly one report, with the closed reason and nothing else. */
const expectReport = (reason: string) => {
  expect(h.warn.mock.calls).toEqual([
    [null, { feature: "approval-queue", op: "approval-decide-client-failed", message: `Approval card: a decision was not confirmed by the server (${reason})`, extra: { reason } }],
  ]);
  expect(h.report).not.toHaveBeenCalled();
};

describe("the request", () => {
  it("POSTs the closed decision to the decide route and returns the server's word", async () => {
    signIn("authenticated");
    expect(await send()).toEqual({ kind: "settled", outcome: "decided", status: "approved", decidedAt: "2026-12-24T10:00:00Z" });
    expect(decideCalls).toHaveLength(1);
    expect(decideCalls[0].url).toBe(`/api/approvals/${APPROVAL_ID}/decide`);
    expect(decideCalls[0].init.method).toBe("POST");
    expect(JSON.parse(decideCalls[0].init.body as string)).toEqual({ decision: "approve" });
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("asks the browser to finish a request that has started when the page closes", async () => {
    await send();
    expect(decideCalls[0].init.keepalive).toBe(true);
  });

  it("the sign-in address brings the Owner back to this request: the login form accepts it", () => {
    const url = new URL(approvalSignInPath(APPROVAL_ID), "https://app.example.test");
    expect(url.pathname).toBe("/login");
    expect(safeReturnTo(url.searchParams.get("redirectTo"))).toBe(`/dashboard/approvals/${APPROVAL_ID}`);
  });

  it("adds the shown hash and the page only when given", async () => {
    await send({ shownActionSha256: "ab".repeat(32), uiSurface: "chat" });
    expect(JSON.parse(decideCalls[0].init.body as string)).toEqual({ decision: "approve", shownActionSha256: "ab".repeat(32), uiSurface: "chat" });
  });

  it("the two time limits together stay below the button's watchdog", () => {
    expect(SESSION_REFRESH_TIMEOUT_MS + APPROVAL_DECIDE_TIMEOUT_MS).toBeLessThan(PENDING_WATCHDOG_MS);
  });
});

describe("the session before the request", () => {
  it("a short runtime session is refreshed once, and the decision goes out with the new one", async () => {
    signIn("soleur-runtime");
    expect((await send()).kind).toBe("settled");
    expect(authCalls).toBe(1);
    expect(decideCalls.map((c) => c.audience)).toEqual(["authenticated"]);
  });

  it("a refresh that still gives a runtime session is not repeated", async () => {
    signIn("soleur-runtime");
    onRefresh = async () => json(session("soleur-runtime"));
    expect((await send()).kind).toBe("settled");
    expect(authCalls).toBe(1);
  });

  it.each([["authenticated"], ["something-else"]])("a session with the audience %s is never refreshed", async (aud) => {
    signIn(aud);
    await send();
    expect(authCalls).toBe(0);
    expect(decideCalls).toHaveLength(1);
  });

  it("with no session the decision is still sent: the server answers", async () => {
    onDecide = async () => json({ error: "Unauthorized" }, 401);
    expect(await send()).toEqual({ kind: "signed_out" });
    expect(authCalls).toBe(0);
    expect(h.warn).not.toHaveBeenCalled();
  });

  it.each([[400, 0], [429, 1], [500, 1]])("a refresh answered %i deletes the session: nothing is sent, the Owner signs in again, %i reports", async (status, reports) => {
    signIn("soleur-runtime");
    onRefresh = async () => json({ code: "synthetic", message: "synthetic text" }, status);
    expect(await send()).toEqual({ kind: "signed_out" });
    expect(storedAudience()).toBeNull();
    expect(decideCalls).toHaveLength(0);
    expect(h.warn).toHaveBeenCalledTimes(reports);
    if (reports) expect(h.warn.mock.calls[0][1].extra).toEqual({ reason: "refresh_failed" });
  });

  it.each([[400, 0], [429, 1], [500, 1]])("reading an expired session renews it; an answer %i ends it: the decision still goes out, %i reports", async (status, reports) => {
    store.set(STORAGE_KEY, JSON.stringify({ ...session("authenticated"), expires_at: 1 }));
    onRefresh = async () => json({ code: "synthetic", message: "synthetic text" }, status);
    onDecide = async () => json({ error: "Unauthorized" }, 401);
    expect(await send()).toEqual({ kind: "signed_out" });
    expect(decideCalls).toHaveLength(1);
    if (reports) expectReport("refresh_failed");
    else expect(h.warn).not.toHaveBeenCalled();
  });

  it.each([
    ["a 503", async () => json({}, 503)],
    ["no answer", never],
    ["no network", async () => Promise.reject(new TypeError("fetch failed"))],
  ] as Array<[string, Impl]>)("%s from the refresh keeps the session, and the decision is sent with it after at most 5 seconds", async (_name, impl) => {
    vi.useFakeTimers();
    signIn("soleur-runtime");
    onRefresh = impl;
    const p = send();
    await vi.advanceTimersByTimeAsync(SESSION_REFRESH_TIMEOUT_MS);
    expect((await p).kind).toBe("settled");
    expect(decideCalls.map((c) => c.audience)).toEqual(["soleur-runtime"]);
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("a passing failure that the auth client reports at once keeps the session too", async () => {
    const refreshSession = vi.fn(async () => ({ data: { session: null, user: null }, error: new AuthRetryableFetchError("synthetic", 503) }));
    h.client.value = { auth: { getSession: async () => ({ data: { session: session("soleur-runtime") } }), refreshSession } };
    expect((await send()).kind).toBe("settled");
    expect(refreshSession).toHaveBeenCalledTimes(1);
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("a passing failure while the session is read is not reported, and the decision is sent", async () => {
    h.client.value = { auth: { getSession: async () => ({ data: { session: null }, error: new AuthRetryableFetchError("synthetic", 503) }) } };
    expect((await send()).kind).toBe("settled");
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("an auth client that throws does not stop the decision", async () => {
    h.client.value = { auth: { getSession: () => Promise.reject(new Error("storage blocked")) } };
    expect((await send()).kind).toBe("settled");
  });
});

describe("the answer", () => {
  beforeEach(() => signIn("authenticated"));

  it("409 stale and 403 broker_off are the server's word: no report", async () => {
    onDecide = async () => json({ outcome: "stale" }, 409);
    expect(await send()).toEqual({ kind: "stale" });
    onDecide = async () => json({ outcome: "broker_off" }, 403);
    expect(await send()).toEqual({ kind: "broker_off" });
    expect(h.warn).not.toHaveBeenCalled();
  });

  it.each([
    ["401", async () => json({ error: "Unauthorized" }, 401)],
    ["a redirect to the sign-in page", async () => landedOn("https://app.example.test/login")],
    ["the typed refusal", async () => json({ error: "web_session_required" }, 403)],
  ] as Array<[string, Impl]>)("%s means signed out, which the card shows: no report", async (_name, impl) => {
    onDecide = impl;
    expect(await send()).toEqual({ kind: "signed_out" });
    expect(h.warn).not.toHaveBeenCalled();
  });

  it.each([
    ["a redirect to the terms page", async () => landedOn("https://app.example.test/accept-terms"), "redirected"],
    ["a redirect to a page that answers in JSON", async () => landedOn("https://app.example.test/dashboard", JSON.stringify(settledBody)), "redirected"],
    ["an unpaid workspace (403)", async () => json({ error: "subscription_suspended" }, 403), "forbidden"],
    ["404", async () => json({ error: "Not found" }, 404), "not_found"],
    ["429", async () => json({ error: "Too many requests" }, 429), "rate_limited"],
    ["400", async () => json({ error: "Invalid id" }, 400), "unexpected_status"],
    ["500", async () => json({ error: "Internal error" }, 500), "server_error"],
    ["503 with a page", async () => new Response("<html>", { status: 503 }), "server_error"],
    ["409 with a page", async () => new Response("<html>", { status: 409 }), "bad_response"],
    ["403 with a page", async () => new Response("<html>", { status: 403 }), "bad_response"],
    ["409 without the outcome", async () => json({ error: "x" }, 409), "bad_response"],
    ["409 with a null body", async () => json(null, 409), "bad_response"],
    ["an unknown outcome", async () => json({ ...settledBody, outcome: "banana" }), "bad_response"],
    ["an unknown status", async () => json({ outcome: "decided", approval: { status: "banana" } }), "bad_response"],
    ["an answer without the request", async () => json({ outcome: "decided" }), "bad_response"],
    ["a null body", async () => json(null), "bad_response"],
    ["a body that is not JSON", async () => new Response("<html>", { status: 200 }), "bad_response"],
    ["no network", async () => Promise.reject(new TypeError("fetch failed: synthetic detail")), "network"],
  ] as Array<[string, Impl, string]>)("%s is failed, reported once with one closed reason", async (_name, impl, reason) => {
    onDecide = impl;
    expect(await send()).toEqual({ kind: "failed" });
    expectReport(reason);
  });

  it("no answer within 20 seconds is failed", async () => {
    vi.useFakeTimers();
    onDecide = never;
    const p = send();
    await vi.advanceTimersByTimeAsync(APPROVAL_DECIDE_TIMEOUT_MS);
    expect(await p).toEqual({ kind: "failed" });
    expectReport("timeout");
  });

  it("an answer whose body never ends is failed too", async () => {
    vi.useFakeTimers();
    onDecide = async (init) => {
      const r = json(settledBody);
      Object.defineProperty(r, "json", { value: () => never(init) });
      return r;
    };
    const p = send();
    await vi.advanceTimersByTimeAsync(APPROVAL_DECIDE_TIMEOUT_MS);
    expect(await p).toEqual({ kind: "failed" });
    expectReport("timeout");
  });

  it("a decided time that is missing is null, never an invented one", async () => {
    onDecide = async () => json({ outcome: "expired", approval: { status: "expired", decided_at: null } });
    expect(await send()).toEqual({ kind: "settled", outcome: "expired", status: "expired", decidedAt: null });
  });
});
