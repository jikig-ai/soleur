/**
 * #4672 task 3.1: POST /api/approvals/[id]/decide.
 * CSRF covered, cookie-authenticated (401 without a session), the decision runs on the USER client (never the service
 * client), the actor is never a body field, a missing row and a non-owner are the same 404, and the response carries ids
 * and timestamps only (never the action text).
 */
import { beforeEach, describe, expect, it, vi } from "vitest";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { APPROVAL_ID, CONVERSATION_ID, USER_ID, WORKSPACE_ID } from "../approval/fixtures";

const h = vi.hoisted(() => ({
  verified: { value: "00000000-0000-4000-8000-000000000007" as string | null },
  rpc: vi.fn(),
  userClient: vi.fn(),
  serviceClient: vi.fn(),
  report: vi.fn(),
  marker: vi.fn(),
  /** #11637 PR-3b2 AC-B16: the RLS pre-read's answer and the broker flag. */
  target: { value: { data: { tool_name: "mcp__soleur_platform__email_send", workspace_id: "00000000-0000-4000-8000-000000000001" }, error: null } as { data: unknown; error: unknown } },
  from: vi.fn(),
  brokerFlag: vi.fn(),
  /** #14596: the cookie session the route classes for its log line. */
  getSession: vi.fn(),
  refreshSession: vi.fn(),
}));

vi.mock("@/server/request-auth", async (orig) => ({
  ...(await orig<typeof import("@/server/request-auth")>()),
  verifiedUserId: async () => h.verified.value,
}));
vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => {
    h.userClient();
    return {
      auth: { getSession: () => h.getSession(), refreshSession: () => h.refreshSession() },
      rpc: (...a: unknown[]) => h.rpc(...a),
      from: (table: string) => {
        h.from(table);
        return {
          select: (cols: string) => ({
            eq: (k: string, v: string) => ({
              maybeSingle: async () => {
                h.from(table, cols, k, v);
                return h.target.value;
              },
            }),
          }),
        };
      },
    };
  },
}));
vi.mock("@/server/credential-broker/flag", () => ({ resolveCredentialBrokerFlag: (...a: unknown[]) => h.brokerFlag(...a) }));
vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: (...a: unknown[]) => {
    h.serviceClient(...a);
    throw new Error("the decide route must never build a service client");
  },
}));
vi.mock("@/server/with-user-rate-limit", async () => {
  const { verifiedUserId } = await import("@/server/request-auth");
  return {
    withUserRateLimit: (handler: (req: Request, user: { id: string }) => Promise<Response>) => async (req: Request) => {
      const id = await verifiedUserId(req);
      if (!id) return Response.json({ error: "Unauthorized" }, { status: 401 });
      return handler(req, { id });
    },
  };
});
vi.mock("@/server/approval/ops", async (orig) => ({
  ...(await orig<typeof import("@/server/approval/ops")>()),
  reportApprovalOp: (...a: unknown[]) => h.report(...a),
  logApprovalMarker: (...a: unknown[]) => h.marker(...a),
}));

import { POST } from "@/app/api/approvals/[id]/decide/route";
import { clearAllWaiters } from "@/server/approval/waiters";

const b64url = (v: unknown) => Buffer.from(JSON.stringify(v), "utf8").toString("base64url");
/** A synthetic access token: only its claims are read, nothing verifies it here. */
const tokenOf = (claims: Record<string, unknown>) => `${b64url({ alg: "ES256" })}.${b64url(claims)}.synthetic-signature`;
const WEB = { aud: "authenticated", session_id: "synthetic-session-id", amr: [{ method: "oauth", timestamp: 1_766_000_000, provider: "example-idp" }] };
const withSession = (claims: Record<string, unknown>) =>
  h.getSession.mockResolvedValue({ data: { session: { access_token: tokenOf(claims) } }, error: null });

const row = (over: Record<string, unknown> = {}) => ({
  id: APPROVAL_ID,
  workspace_id: WORKSPACE_ID,
  conversation_id: CONVERSATION_ID,
  tool_name: "mcp__soleur_platform__email_send",
  action_sha256: "a".repeat(64),
  status: "approved",
  expires_at: "2099-01-01T00:00:00Z",
  created_at: "2026-10-28T10:00:00Z",
  decided_at: "2026-10-28T10:02:00Z",
  decided_by: USER_ID,
  consumed_at: null,
  expired_at: null,
  unanswered_flagged_at: null,
  requested_by_user_id: null,
  ...over,
});

function req(body: unknown, opts: { id?: string; origin?: string | null; raw?: string } = {}) {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (opts.origin !== null) headers.origin = opts.origin ?? "http://localhost:3000";
  return new Request(`http://localhost:3000/api/approvals/${opts.id ?? APPROVAL_ID}/decide`, {
    method: "POST",
    headers,
    body: opts.raw ?? JSON.stringify(body),
  });
}

beforeEach(() => {
  vi.stubEnv("NODE_ENV", "development");
  h.verified.value = USER_ID;
  h.rpc.mockReset();
  h.userClient.mockReset();
  h.serviceClient.mockReset();
  h.report.mockReset();
  h.marker.mockReset();
  h.rpc.mockResolvedValue({ data: { outcome: "decided", approval: row() }, error: null });
  h.from.mockReset();
  h.brokerFlag.mockReset();
  h.brokerFlag.mockResolvedValue({ on: true });
  h.target.value = { data: { tool_name: "mcp__soleur_platform__email_send", workspace_id: WORKSPACE_ID }, error: null };
  h.getSession.mockReset();
  h.refreshSession.mockReset();
  withSession(WEB);
  clearAllWaiters();
});

describe("POST /api/approvals/[id]/decide", () => {
  it("rejects a cross-origin request (CSRF) before anything else, with no database call", async () => {
    const res = await POST(req({ decision: "approve" }, { origin: "https://evil.example" }));
    expect(res.status).toBe(403);
    expect(h.rpc).not.toHaveBeenCalled();
    expect(h.userClient).not.toHaveBeenCalled();
  });

  it("is cookie-authenticated: 401 without a verified session, no database call", async () => {
    h.verified.value = null;
    const res = await POST(req({ decision: "approve" }));
    expect(res.status).toBe(401);
    expect(h.rpc).not.toHaveBeenCalled();
  });

  it("calls decide_approval on the USER client with the id and the decision, never the service client", async () => {
    const res = await POST(req({ decision: "approve" }));
    expect(res.status).toBe(200);
    expect(h.userClient).toHaveBeenCalledTimes(1);
    expect(h.serviceClient).not.toHaveBeenCalled();
    expect(h.rpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve" });
  });

  it("ignores any actor smuggled into the body: the RPC args are exactly id and decision", async () => {
    await POST(req({ decision: "deny", userId: "00000000-0000-4000-8000-0000000000ff", decided_by: "x", p_actor: "y" }));
    expect(h.rpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "deny" });
  });

  it("answers with ids, status and timestamps only: never the action text", async () => {
    h.rpc.mockResolvedValue({ data: { outcome: "decided", approval: row({ canonical_action: { body: "SECRET BODY" } }) }, error: null });
    const body = await (await POST(req({ decision: "approve" }))).json();
    expect(body.outcome).toBe("decided");
    expect(Object.keys(body.approval).sort()).toEqual(["created_at", "decided_at", "decided_by", "expires_at", "id", "status"]);
    expect(JSON.stringify(body)).not.toContain("SECRET BODY");
  });

  it("passes the non-decided outcomes through (conflict, expired, closed, unchanged, revoked, already_decided)", async () => {
    for (const outcome of ["conflict", "expired", "closed", "unchanged", "revoked", "already_decided"]) {
      h.rpc.mockResolvedValue({ data: { outcome, approval: row() }, error: null });
      expect((await (await POST(req({ decision: "approve" }))).json()).outcome).toBe(outcome);
    }
  });

  it("a revoke (deny on an approved row) is a normal 200 with outcome revoked and the rejected status; the RPC args are the plain deny", async () => {
    h.rpc.mockResolvedValue({ data: { outcome: "revoked", approval: row({ status: "rejected" }) }, error: null });
    const res = await POST(req({ decision: "deny" }));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.outcome).toBe("revoked");
    expect(body.approval.status).toBe("rejected");
    expect(h.rpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "deny" });
    expect(h.marker.mock.calls.some((c) => c[0] === "SOLEUR_APPROVAL_DECIDED" && (c[1] as { outcome?: string }).outcome === "revoked")).toBe(true);
  });

  it.each([
    ["approval: not authorized", "rpc_refused"],
    ["permission denied for function decide_approval", "privilege"],
  ])("a missing row and a non-owner are the SAME 404 (the RPC raises 42501 for both): no existence oracle (%s)", async (message, refusal) => {
    h.rpc.mockResolvedValue({ data: null, error: { message, code: "42501" } });
    const res = await POST(req({ decision: "approve" }));
    expect(res.status).toBe(404);
    expect(await res.json()).toEqual({ error: "Not found" });
    // Reported as a refusal (#11534, R6), never as a fault, with ids only.
    expect(h.report.mock.calls).toEqual([["decideRefused", expect.anything(), { approvalId: APPROVAL_ID, userId: USER_ID, tags: { surface: "http", refusal } }]]);
    expect(JSON.stringify(h.report.mock.calls)).not.toContain(message);
  });

  it("any other database error is a 500 with its own op and no database text", async () => {
    h.rpc.mockResolvedValue({ data: null, error: { message: "deadlock detected on row with secret", code: "40P01" } });
    const res = await POST(req({ decision: "approve" }));
    expect(res.status).toBe(500);
    expect(JSON.stringify(await res.json())).not.toContain("secret");
    expect(h.report).toHaveBeenCalledWith("decideFailed", expect.anything(), expect.objectContaining({ approvalId: APPROVAL_ID, tags: { surface: "http" } }));
  });

  it("every 42501 the live decide_approval raises itself starts with the prefix the refusal tag reads", () => {
    const dir = join(__dirname, "../../supabase/migrations");
    const HEAD = /CREATE (?:OR REPLACE )?FUNCTION public\.decide_approval\b/i;
    const ups = readdirSync(dir).filter((f) => f.endsWith(".sql") && !f.endsWith(".down.sql")).sort();
    const latest = ups.filter((f) => HEAD.test(readFileSync(join(dir, f), "utf8"))).at(-1) as string;
    // 198 drops the function and creates it anew without OR REPLACE, 217 replaces it. A later migration that does belongs here.
    expect(latest).toBe("217_approval_request_merge.sql");
    const sql = readFileSync(join(dir, latest), "utf8");
    const from = sql.search(HEAD);
    const body = sql.slice(from, sql.indexOf("$$;", from));
    const raises = [...body.matchAll(/RAISE EXCEPTION\s+'([^']*)'[^;]*ERRCODE = '42501'/gi)].map((m) => m[1]);
    expect(raises).toHaveLength((body.match(/42501/g) ?? []).length);
    expect(raises.length).toBeGreaterThan(0);
    expect(body).not.toMatch(/insufficient_privilege/i); // the same error by its name, which the count above cannot see
    expect(raises.filter((m) => !m.startsWith("approval: "))).toEqual([]);
  });

  it("validates the id and the decision before touching the database", async () => {
    expect((await POST(req({ decision: "approve" }, { id: "nope" }))).status).toBe(400);
    for (const decision of ["approve all", "APPROVE", "", 1, null, undefined]) {
      expect((await POST(req({ decision }))).status).toBe(400);
    }
    expect((await POST(req(null, { raw: "{not json" }))).status).toBe(400);
    expect(h.rpc).not.toHaveBeenCalled();
  });

  // #11637 PR-3a (AC-A2, AC-A19): the landing page sends the shown action hash of a credential vend row.
  it("passes the shown action hash to the RPC only when the body carries one", async () => {
    const shown = "b".repeat(64);
    await POST(req({ decision: "approve", shownActionSha256: shown }));
    expect(h.rpc).toHaveBeenLastCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve", p_shown_action_sha256: shown });
    await POST(req({ decision: "approve" }));
    expect(h.rpc).toHaveBeenLastCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve" });
  });

  it("a malformed shown hash is a 400 with no database call", async () => {
    for (const shownActionSha256 of ["B".repeat(64), "b".repeat(63), 7, ["b".repeat(64)], ""]) {
      expect((await POST(req({ decision: "approve", shownActionSha256 }))).status).toBe(400);
    }
    expect(h.rpc).not.toHaveBeenCalled();
  });

  it("AP409 (vend approve without the matching hash) is a 409 with outcome 'stale' and the approval-vend-unshown op carrying the approval id", async () => {
    h.rpc.mockResolvedValue({ data: null, error: { message: "approval: approve the request that was shown", code: "AP409" } });
    const res = await POST(req({ decision: "approve", shownActionSha256: "b".repeat(64) }));
    expect(res.status).toBe(409);
    expect(await res.json()).toEqual({ outcome: "stale" });
    expect(h.report).toHaveBeenCalledWith("vendUnshown", expect.anything(), expect.objectContaining({ approvalId: APPROVAL_ID }));
    expect(h.report).not.toHaveBeenCalledWith("decideFailed", expect.anything(), expect.anything());
  });

  it("logs the decision marker (lifecycle reconstructable from one grep)", async () => {
    await POST(req({ decision: "approve" }));
    expect(h.marker).toHaveBeenCalledWith("SOLEUR_APPROVAL_DECIDED", expect.objectContaining({ approval_id: APPROVAL_ID, decision: "approve", outcome: "decided", path: "http" }));
  });
});

// #11637 PR-3b2 AC-B16 (CTO G10, R8, Phase 8 forks B and C): a vend approve while the broker is off for the row's workspace.
describe("POST /api/approvals/[id]/decide: the broker gate (AC-B16)", () => {
  const SHOWN = "b".repeat(64);
  const vendTarget = () => ({ data: { tool_name: "mcp__soleur_platform__credential_vend", workspace_id: WORKSPACE_ID }, error: null });

  it("a vend approve with the flag off is a 403 { outcome: broker_off } before the RPC: no marker, no op", async () => {
    h.target.value = vendTarget();
    h.brokerFlag.mockResolvedValue({ on: false, subreason: "off" });
    const res = await POST(req({ decision: "approve", shownActionSha256: SHOWN }));
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({ outcome: "broker_off" });
    expect(h.rpc).not.toHaveBeenCalled();
    expect(h.marker).not.toHaveBeenCalled();
    expect(h.report).not.toHaveBeenCalled();
    expect(h.brokerFlag).toHaveBeenCalledWith({ workspaceId: WORKSPACE_ID });
    // The pre-read is the user's RLS read of two scalar columns on the user client, never the service client.
    expect(h.from).toHaveBeenCalledWith("approval_request", "tool_name, workspace_id", "id", APPROVAL_ID);
    expect(h.serviceClient).not.toHaveBeenCalled();
  });

  it.each([[{ on: false, subreason: "read-failed" }], [{ on: false, subreason: "fell-back" }]])(
    "a failed flag read (%j) is the same 403 plus vendFlagReadFailed",
    async (flag) => {
      h.target.value = vendTarget();
      h.brokerFlag.mockResolvedValue(flag);
      const res = await POST(req({ decision: "approve", shownActionSha256: SHOWN }));
      expect(res.status).toBe(403);
      expect(await res.json()).toEqual({ outcome: "broker_off" });
      expect(h.report).toHaveBeenCalledWith("vendFlagReadFailed", null, expect.objectContaining({ approvalId: APPROVAL_ID, userId: USER_ID }));
      expect(h.rpc).not.toHaveBeenCalled();
    },
  );

  it("a flag read that throws is the same 403 plus vendFlagReadFailed", async () => {
    h.target.value = vendTarget();
    h.brokerFlag.mockRejectedValue(new Error("flagsmith down"));
    const res = await POST(req({ decision: "approve", shownActionSha256: SHOWN }));
    expect(res.status).toBe(403);
    expect(h.report).toHaveBeenCalledWith("vendFlagReadFailed", null, expect.objectContaining({ approvalId: APPROVAL_ID }));
  });

  it("flag on: the vend approve reaches the RPC", async () => {
    h.target.value = vendTarget();
    const res = await POST(req({ decision: "approve", shownActionSha256: SHOWN }));
    expect(res.status).toBe(200);
    expect(h.rpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve", p_shown_action_sha256: SHOWN });
  });

  it("a non-vend approve, a deny and a revoke are unaffected: no pre-read, no flag read", async () => {
    h.target.value = vendTarget();
    h.brokerFlag.mockResolvedValue({ on: false, subreason: "off" });
    expect((await POST(req({ decision: "approve" }))).status).toBe(200);
    expect((await POST(req({ decision: "deny" }))).status).toBe(200);
    expect((await POST(req({ decision: "deny", shownActionSha256: SHOWN }))).status).toBe(200);
    expect(h.from).not.toHaveBeenCalled();
    expect(h.brokerFlag).not.toHaveBeenCalled();
  });

  it("not found keeps the 404: no visible row to pre-read, so the RPC answers as today", async () => {
    h.target.value = { data: null, error: null };
    h.rpc.mockResolvedValue({ data: null, error: { message: "approval: not authorized", code: "42501" } });
    const res = await POST(req({ decision: "approve", shownActionSha256: SHOWN }));
    expect(res.status).toBe(404);
    expect(h.brokerFlag).not.toHaveBeenCalled();
  });

  it("a failed pre-read is the 500 decideFailed (fail closed), with no RPC", async () => {
    h.target.value = { data: null, error: { message: "boom" } };
    const res = await POST(req({ decision: "approve", shownActionSha256: SHOWN }));
    expect(res.status).toBe(500);
    expect(h.rpc).not.toHaveBeenCalled();
    expect(h.report).toHaveBeenCalledWith("decideFailed", expect.anything(), expect.objectContaining({ approvalId: APPROVAL_ID }));
  });
});

// #14596: which session recorded the decision, in closed classes only.
describe("POST /api/approvals/[id]/decide: session classes and the typed refusal", () => {
  const decided = () => h.marker.mock.calls.filter((c) => c[0] === "SOLEUR_APPROVAL_DECIDED").map((c) => c[1] as Record<string, unknown>);

  it("logs the surface, the audience class and the sign-in class of the one session read", async () => {
    await POST(req({ decision: "approve", uiSurface: "chat" }));
    expect(decided()).toEqual([
      {
        approval_id: APPROVAL_ID,
        tool: "mcp__soleur_platform__email_send",
        conversation_id: CONVERSATION_ID,
        decision: "approve",
        outcome: "decided",
        status: "approved",
        path: "http",
        ui_surface: "chat",
        audience: "web",
        sign_in: "oauth",
      },
    ]);
    expect(h.getSession).toHaveBeenCalledTimes(1);
  });

  it.each([[undefined], ["landing"], ["CHAT"], [""], [7], [{ a: 1 }], [["chat"]], ["chat path=ws"]])(
    "a uiSurface of %j is logged as unspecified, never echoed, and never changes the decision",
    async (uiSurface) => {
      const res = await POST(req({ decision: "approve", uiSurface }));
      expect(res.status).toBe(200);
      expect(decided()[0].ui_surface).toBe("unspecified");
      expect(h.rpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve" });
    },
  );

  it("never logs the token, a raw claim, a session id or a provider name", async () => {
    withSession({ aud: "private-audience", session_id: "synthetic-session-id", amr: [{ method: "private-method", provider: "example-idp" }] });
    await POST(req({ decision: "approve", uiSurface: "chat" }));
    h.rpc.mockResolvedValue({ data: null, error: { message: "approval: not authorized", code: "42501" } });
    await POST(req({ decision: "approve", uiSurface: "chat" }));
    expect(decided()[0]).toMatchObject({ audience: "other", sign_in: "other" });
    expect(JSON.stringify([h.marker.mock.calls, h.report.mock.calls])).not.toMatch(/private-|synthetic-|example-idp|eyJ/);
  });

  it.each([
    ["no session", async () => ({ data: { session: null }, error: null })],
    ["a failing read", async () => Promise.reject(new Error("storage down"))],
  ])("%s does not stop the decision: the classes fall back", async (_name, impl) => {
    h.getSession.mockImplementation(impl);
    const res = await POST(req({ decision: "deny" }));
    expect(res.status).toBe(200);
    expect(decided()[0]).toMatchObject({ audience: "other", sign_in: "missing" });
  });

  it("a session read that never ends does not hold the decision back", async () => {
    vi.useFakeTimers();
    try {
      h.getSession.mockImplementation(() => new Promise(() => {}));
      const pending = POST(req({ decision: "deny" }));
      await vi.advanceTimersByTimeAsync(10_000);
      expect((await pending).status).toBe(200);
      expect(decided()[0]).toMatchObject({ audience: "other", sign_in: "missing" });
    } finally {
      vi.useRealTimers();
    }
  });

  it("the route refreshes nothing, also for a short runtime session", async () => {
    withSession({ aud: "soleur-runtime", amr: [{ method: "otp" }] });
    const res = await POST(req({ decision: "approve" }));
    expect(res.status).toBe(200);
    expect(decided()[0]).toMatchObject({ audience: "runtime", sign_in: "otp" });
    expect(h.refreshSession).not.toHaveBeenCalled();
  });

  it("a refusal (42501) for a runtime session is the typed 403; for every other session it stays the 404 of today", async () => {
    h.rpc.mockResolvedValue({ data: null, error: { message: "approval: not authorized", code: "42501" } });
    withSession({ aud: "soleur-runtime", amr: [{ method: "otp" }] });
    const typed = await POST(req({ decision: "approve" }));
    expect(typed.status).toBe(403);
    expect(await typed.json()).toEqual({ error: "web_session_required" });
    for (const aud of ["authenticated", "something-else", undefined]) {
      withSession({ aud });
      const res = await POST(req({ decision: "approve" }));
      expect(res.status).toBe(404);
      expect(await res.json()).toEqual({ error: "Not found" });
    }
    expect(h.report.mock.calls.map((c) => c[0])).toEqual(["decideRefused", "decideRefused", "decideRefused", "decideRefused"]);
    expect(h.marker).not.toHaveBeenCalled();
  });
});

describe("POST /api/approvals/[id]/decide: waking the waiting agent (#14596)", () => {
  /** The socket server's copy of the registry: another module instance than the route's. */
  const register = async () => {
    vi.resetModules();
    return (await import("@/server/approval/waiters")).registerWaiter(APPROVAL_ID);
  };
  const outcomeOf = (w: { woken: Promise<unknown> }) => Promise.race([w.woken, new Promise((r) => setTimeout(() => r("not woken"), 20))]);

  it.each([["approved"], ["rejected"], ["expired"]])("a row that is now %s wakes the waiter registered through another copy of the module", async (status) => {
    const w = await register();
    h.rpc.mockResolvedValue({ data: { outcome: "decided", approval: row({ status }) }, error: null });
    await POST(req({ decision: "approve" }));
    expect(await outcomeOf(w)).toBe(status);
  });

  it("a row that is still pending, a refusal and a fault wake nothing", async () => {
    const w = await register();
    h.rpc.mockResolvedValue({ data: { outcome: "closed", approval: row({ status: "pending" }) }, error: null });
    await POST(req({ decision: "approve" }));
    h.rpc.mockResolvedValue({ data: null, error: { message: "approval: not authorized", code: "42501" } });
    await POST(req({ decision: "approve" }));
    h.rpc.mockResolvedValue({ data: null, error: { message: "deadlock detected", code: "40P01" } });
    await POST(req({ decision: "approve" }));
    expect(await outcomeOf(w)).toBe("not woken");
  });
});

describe("route file conventions", () => {
  const src = readFileSync(join(__dirname, "../../app/api/approvals/[id]/decide/route.ts"), "utf8");
  it("exports only HTTP methods and route config (cq-nextjs-route-files-http-only-exports)", () => {
    const names = [...src.matchAll(/^export\s+(?:async\s+)?(?:function|const)\s+(\w+)/gm)].map((m) => m[1]);
    expect(names.sort()).toEqual(["POST", "dynamic"]);
  });
  it("calls validateOrigin inline and never references the service client", () => {
    expect(src).toContain("validateOrigin");
    expect(src).not.toMatch(/createServiceClient|service-role|supabase\/service/);
  });
  it("is not a PUBLIC_PATHS entry (cookie-authenticated)", async () => {
    const { PUBLIC_PATHS } = await import("@/lib/routes");
    expect(PUBLIC_PATHS.some((p: string) => "/api/approvals".startsWith(p) || p.startsWith("/api/approvals") || p.startsWith("/dashboard/approvals"))).toBe(false);
  });
});
