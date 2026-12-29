/**
 * #4672 — the WebSocket half of the durable approval flow: the Owner's decision (`approval_decide`), the waiter wake,
 * the cross-kind guard (a review-gate answer can never resolve an approval, an approval frame can never resolve a review
 * gate) and the reattach re-send of live cards.
 *
 * Drives the REAL `handleMessage`. Synthesized ids only.
 */
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { TC_VERSION } from "@/lib/legal/tc-version";
import { __resetApprovedPushRunsForTests, beginApprovedPushRun } from "@/server/approved-push-runs";
import { canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { computeActionHash } from "@/server/approval/hash-key";
import {
  APPROVAL_ID,
  CANARIES,
  CONVERSATION_ID,
  OTHER_CONVERSATION_ID,
  OTHER_WORKSPACE_ID,
  REQUESTER_EMAIL,
  REQUESTER_ID,
  SAMPLES,
  TOOLS,
  USER_ID,
  WORKSPACE_ID,
  makeLabelerClient,
} from "../approval/fixtures";

const OTHER_USER = "00000000-0000-4000-8000-0000000000aa";
const GATE_ID = "00000000-0000-4000-8000-0000000000bb";

const h = vi.hoisted(() => ({
  tenantRpc: vi.fn(),
  serviceRpc: vi.fn(),
  getFreshTenantClient: vi.fn(),
  resolveReviewGate: vi.fn(),
  flagOn: { value: false },
  /** When set, the flag is on only for this workspace id (a workspace-scoped cohort). */
  flagWorkspace: { value: null as string | null },
  flagCalls: [] as Array<{ userId: string; workspaceId: string | null }>,
  /** When set, the attaching session's workspace resolution rejects with this error. */
  resolveWorkspaceError: { value: null as Error | null },
  /** How many times the attaching session's workspace was resolved (#13891 B15: once per attach). */
  resolveCalls: { value: 0 },
  report: vi.fn(),
  warn: vi.fn(),
  logWarn: vi.fn(),
  /** #9601: the service client's `from` (requester-label membership read) and `auth.admin.getUserById`. */
  serviceFrom: vi.fn(),
  getUserById: vi.fn(),
  /** #9601: lets a test make the NEXT tenant mint fail like a denied principal (the null-tenant path of the role read). */
  failNextTenant: { value: false },
  tenantClient: { value: null as unknown },
  RuntimeAuthError: null as unknown as new (message: string, cause?: string) => Error,
  /** #11637 PR-3b2 AC-B16: the decide pre-read's answer (the tenant client's RLS read) and the broker flag. */
  decideTarget: { value: { data: null, error: null } as { data: unknown; error: unknown } },
  targetReads: [] as string[],
  brokerFlag: vi.fn(),
}));

vi.mock("@/server/current-repo-url", () => ({ getCurrentRepoUrl: vi.fn(async () => "https://github.com/acme/repo.git") }));

vi.mock("@/lib/supabase/tenant", () => {
  class RuntimeAuthError extends Error {
    cause: string;
    constructor(message: string, cause = "unknown") {
      super(message);
      this.cause = cause;
    }
  }
  const conv = {
    id: "00000000-0000-4000-8000-000000000003",
    repo_url: "https://github.com/acme/repo.git",
    workspace_id: "00000000-0000-4000-8000-000000000001",
    status: "active",
    engine_binding_state: "legacy",
    current_workspace_id: "00000000-0000-4000-8000-000000000001",
    last_active: "2026-10-29T10:00:00Z",
  };
  // The attach fixture represents a conversation created before run bindings.
  const chain = (table: string): unknown =>
    new Proxy(() => {}, {
      get: (_t, p) => {
        if (p === "single" || p === "maybeSingle") {
          return async () => ({ data: table === "agent_engine_runs" ? null : conv, error: null });
        }
        if (p === "then") return (ok: (v: unknown) => unknown) => Promise.resolve({ data: [], error: null, count: 0 }).then(ok);
        return () => chain(table);
      },
    });
  const tenantClient = {
    from: (table: string) =>
      table === "approval_request"
        ? {
            select: (cols: string) => ({
              eq: () => ({
                maybeSingle: async () => {
                  h.targetReads.push(cols);
                  return h.decideTarget.value;
                },
              }),
            }),
          }
        : chain(table),
    rpc: (...a: unknown[]) => h.tenantRpc(...a),
  };
  h.tenantClient.value = tenantClient;
  h.RuntimeAuthError = RuntimeAuthError;
  h.getFreshTenantClient.mockImplementation(async () => tenantClient);
  return { getFreshTenantClient: h.getFreshTenantClient, getMyRevocationStatus: vi.fn(async () => null), RuntimeAuthError };
});

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    rpc: (...a: unknown[]) => h.serviceRpc(...a),
    from: (...a: unknown[]) => h.serviceFrom(...a),
    auth: { getUser: vi.fn(), admin: { getUserById: (...a: unknown[]) => h.getUserById(...a) } },
  }),
  serverUrl: "https://test.supabase.co",
}));

vi.mock("@/server/workspace-resolver", async (importActual) => {
  const actual = await importActual<typeof import("@/server/workspace-resolver")>();
  return {
    ...actual,
    resolveCurrentWorkspaceId: (...a: Parameters<typeof actual.resolveCurrentWorkspaceId>) => {
      h.resolveCalls.value += 1;
      if (h.resolveWorkspaceError.value) return Promise.reject(h.resolveWorkspaceError.value);
      return actual.resolveCurrentWorkspaceId(...a);
    },
  };
});

vi.mock("@/server/approval/flag", () => ({
  isApprovalQueueEnabled: async (id: { userId: string; workspaceId: string | null }) => {
    h.flagCalls.push(id);
    return h.flagOn.value && (h.flagWorkspace.value === null || id.workspaceId === h.flagWorkspace.value);
  },
}));

// The resume paths' unrelated collaborators: engine binding guard and in-flight checkpoint restore.
vi.mock("@/server/credential-broker/flag", () => ({ resolveCredentialBrokerFlag: (...a: unknown[]) => h.brokerFlag(...a) }));

vi.mock("@/server/agent-engine-route-guard", () => ({
  assertLegacyConversationEngineBinding: vi.fn(async () => {}),
  assertLegacyEngineBinding: vi.fn(),
}));
vi.mock("@/server/inflight-checkpoint", () => ({
  restoreInflightCheckpoint: vi.fn(async () => ({ restored: true })),
  CHECKPOINT_REFUSED_MESSAGE: "refused",
}));

vi.mock("../../server/agent-runner", () => ({
  startAgentSession: vi.fn(),
  sendUserMessage: vi.fn(),
  resolveReviewGate: (...a: unknown[]) => h.resolveReviewGate(...a),
  abortSession: vi.fn(),
}));

vi.mock("@/server/observability", async (importActual) => {
  const actual = await importActual<typeof import("@/server/observability")>();
  return { ...actual, reportSilentFallback: h.report, warnSilentFallback: h.warn };
});

vi.mock("@/server/logger", async (importActual) => {
  const actual = await importActual<typeof import("@/server/logger")>();
  const wrap = (l: any) => new Proxy(l, { get: (t, p) => (p === "warn" ? h.logWarn : t[p]) });
  return {
    ...actual,
    default: wrap(actual.default),
    createChildLogger: (ctxName: any) => wrap(actual.createChildLogger(ctxName)),
  };
});

import { handleMessage, sessions, type ClientSession } from "@/server/ws-handler";
import { clearAllWaiters, registerWaiter, waiterCount } from "@/server/approval/waiters";
import { parseWSMessage } from "@/lib/ws-zod-schemas";
import type { WSMessage } from "@/lib/types";

function makeSession(conversationId?: string): ClientSession {
  const ws = { readyState: 1, send: vi.fn(), close: vi.fn() } as unknown as ClientSession["ws"];
  return { ws, lastActivity: Date.now(), tcVersionAtHandshake: TC_VERSION, tcRecheckCacheUntil: Date.now() + 1_000_000, conversationId };
}
const frames = (s: ClientSession): WSMessage[] =>
  (s.ws.send as unknown as { mock: { calls: unknown[][] } }).mock.calls.map((c) => JSON.parse(c[0] as string) as WSMessage);

const row = (over: Record<string, unknown> = {}) => ({
  id: APPROVAL_ID,
  workspace_id: WORKSPACE_ID,
  conversation_id: CONVERSATION_ID,
  requested_by_user_id: USER_ID,
  tool_name: TOOLS.emailSend,
  action_sha256: "a".repeat(64),
  status: "approved",
  expires_at: new Date(Date.now() + 3600_000).toISOString(),
  decided_at: new Date().toISOString(),
  decided_by: USER_ID,
  consumed_at: null,
  expired_at: null,
  revoked_at: null,
  revoked_by: null,
  unanswered_flagged_at: null,
  created_at: new Date().toISOString(),
  canonical_action: null,
  ...over,
});

const send = (userId: string, msg: Record<string, unknown>) => handleMessage(userId, JSON.stringify(msg));
const decideFrame = (over: Record<string, unknown> = {}) => ({ type: "approval_decide", approvalId: APPROVAL_ID, decision: "approve", ...over });

beforeEach(() => {
  vi.clearAllMocks();
  h.flagOn.value = false;
  h.flagWorkspace.value = null;
  h.flagCalls.length = 0;
  h.resolveWorkspaceError.value = null;
  h.decideTarget.value = { data: { tool_name: TOOLS.emailSend, workspace_id: WORKSPACE_ID }, error: null };
  h.targetReads.length = 0;
  h.brokerFlag.mockResolvedValue({ on: true });
  h.resolveCalls.value = 0;
  h.tenantRpc.mockImplementation(async (fn: string) => {
    if (fn === "decide_approval") return { data: { outcome: "decided", approval: row() }, error: null };
    if (fn === "is_workspace_owner") return { data: true, error: null };
    return { data: null, error: null };
  });
  clearAllWaiters();
});
afterEach(() => {
  sessions.delete(USER_ID);
  sessions.delete(OTHER_USER);
  clearAllWaiters();
});

describe("approval_decide", () => {
  it("decides through the tenant client of the SOCKET user, with no actor parameter, and reports the outcome", async () => {
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame());

    expect(h.getFreshTenantClient).toHaveBeenCalledWith(USER_ID);
    expect(h.tenantRpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve" });
    const args = h.tenantRpc.mock.calls.find((c) => c[0] === "decide_approval")![1] as Record<string, unknown>;
    expect(Object.keys(args).sort()).toEqual(["p_decision", "p_id"]);
    expect(frames(s)).toContainEqual({
      type: "approval_status",
      approvalId: APPROVAL_ID,
      conversationId: CONVERSATION_ID,
      status: "approved",
      outcome: "decided",
    });
    expect(h.logWarn.mock.calls.some((c) => String(c[1]).startsWith(`SOLEUR_APPROVAL_DECIDED approval_id=${APPROVAL_ID}`))).toBe(true);
  });

  // #14596: every decision that reaches the handler's case is counted, recorded or not.
  const markers = (name: string) => h.logWarn.mock.calls.filter((c) => String(c[1]).split(" ")[0] === name);

  it("logs the arrival first, with the approval id and path=ws only, and path=ws on the decided marker", async () => {
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, decideFrame());
    const received = markers("SOLEUR_APPROVAL_DECIDE_RECEIVED");
    expect(received).toEqual([
      [{ sec: true, marker: "SOLEUR_APPROVAL_DECIDE_RECEIVED", approval_id: APPROVAL_ID, path: "ws" }, `SOLEUR_APPROVAL_DECIDE_RECEIVED approval_id=${APPROVAL_ID} path=ws`],
    ]);
    const decided = markers("SOLEUR_APPROVAL_DECIDED");
    expect(decided).toHaveLength(1);
    expect(decided[0][0]).toMatchObject({ path: "ws", outcome: "decided" });
    expect(h.logWarn.mock.calls.indexOf(received[0])).toBeLessThan(h.logWarn.mock.calls.indexOf(decided[0]));
  });

  it("an arrival that is not recorded is logged too: refused by the database, and no bound conversation", async () => {
    h.tenantRpc.mockImplementation(async () => ({ data: null, error: { message: "approval: not authorized", code: "42501" } }));
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, decideFrame());
    expect(markers("SOLEUR_APPROVAL_DECIDE_RECEIVED")).toHaveLength(1);
    expect(markers("SOLEUR_APPROVAL_DECIDED")).toHaveLength(0);

    h.logWarn.mockClear();
    sessions.set(USER_ID, makeSession());
    await send(USER_ID, decideFrame());
    expect(markers("SOLEUR_APPROVAL_DECIDE_RECEIVED")).toHaveLength(1);
  });

  it("an id that is not a UUID never reaches the log", async () => {
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, decideFrame({ approvalId: "x marker=forged path=http" }));
    const received = markers("SOLEUR_APPROVAL_DECIDE_RECEIVED");
    expect(received.map((c) => c[1])).toEqual(["SOLEUR_APPROVAL_DECIDE_RECEIVED approval_id=invalid path=ws"]);
  });

  it("a forged user id in the payload cannot change the actor (and the wire schema refuses it outright)", async () => {
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame({ userId: OTHER_USER, decidedBy: OTHER_USER }));
    expect(h.getFreshTenantClient).toHaveBeenCalledWith(USER_ID);
    expect(h.getFreshTenantClient).not.toHaveBeenCalledWith(OTHER_USER);
    expect(h.tenantRpc.mock.calls.find((c) => c[0] === "decide_approval")![1]).toEqual({ p_id: APPROVAL_ID, p_decision: "approve" });
    expect(parseWSMessage({ ...decideFrame(), userId: OTHER_USER }).ok).toBe(false);
  });

  it("the wire schema admits only the closed decision enum and a UUID id (no 'approve all', no free text)", () => {
    expect(parseWSMessage(decideFrame()).ok).toBe(true);
    expect(parseWSMessage(decideFrame({ decision: "deny" })).ok).toBe(true);
    expect(parseWSMessage(decideFrame({ decision: "approve_all" })).ok).toBe(false);
    expect(parseWSMessage(decideFrame({ decision: "Approve" })).ok).toBe(false);
    expect(parseWSMessage(decideFrame({ approvalId: "not-a-uuid" })).ok).toBe(false);
    expect(parseWSMessage({ type: "approval_decide", approvalId: APPROVAL_ID }).ok).toBe(false);
    expect(parseWSMessage(decideFrame({ options: ["Approve"] })).ok).toBe(false);
  });

  it("wakes the in-process waiter with the status the database holds", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, decideFrame());
    await expect(reg.woken).resolves.toBe("approved");
  });

  // #11534 (R6): the database refused the decision (42501: not an Owner, or no such request). A refusal, not a fault.
  it.each([
    ["approval: not authorized", "rpc_refused"],
    ["row echo: secret body", "privilege"],
  ])("a refused decision (non-owner or unknown id) wakes nothing, reports one warn-level op and tells the client in one static text (%s)", async (message, refusal) => {
    const reg = registerWaiter(APPROVAL_ID);
    h.tenantRpc.mockImplementation(async () => ({ data: null, error: { message, code: "42501" } }));
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame());

    const woken = await Promise.race([reg.woken, new Promise((r) => setTimeout(() => r("not woken"), 20))]);
    expect(woken).toBe("not woken");
    const refused = h.warn.mock.calls.filter((c) => (c[1] as { op?: string }).op === "approval-decide-refused");
    expect(refused).toHaveLength(1);
    const report = refused[0][1] as { tags: Record<string, string>; extra: Record<string, unknown> };
    expect(refused[0][0]).toBeNull();
    // The user id travels only in `extra.userId`, which the emit boundary hashes; never in a tag.
    expect(report.tags).toEqual({ approval_id: APPROVAL_ID, surface: "ws", refusal });
    expect(report.extra).toMatchObject({ conversationId: CONVERSATION_ID, userId: USER_ID, code: "42501" });
    expect(JSON.stringify(refused)).not.toContain(message);
    expect(h.report.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-decide-failed")).toBe(false);
    const out = frames(s);
    expect(out.some((f) => f.type === "approval_status")).toBe(false);
    // Exactly these keys: no code, no cause, nothing that says whether the request exists.
    expect(out.filter((f) => f.type === "error")).toEqual([
      {
        type: "error",
        message:
          "Your decision was not recorded. The request may no longer be available, or you may not be able to decide it; only a workspace Owner can. Reload the page to see its current state.",
      },
    ]);
  });

  it("a decision that could not be recorded (another RPC error) wakes nothing, reports the error-level op and tells the client in static text", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    h.tenantRpc.mockImplementation(async () => ({ data: null, error: { message: "row echo: secret body", code: "40P01" } }));
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame());

    const woken = await Promise.race([reg.woken, new Promise((r) => setTimeout(() => r("not woken"), 20))]);
    expect(woken).toBe("not woken");
    const failed = h.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "approval-decide-failed");
    expect(failed.map((c) => (c[1] as { tags: unknown }).tags)).toEqual([{ approval_id: APPROVAL_ID, surface: "ws" }]);
    expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-decide-refused")).toBe(false);
    const out = frames(s);
    expect(out.some((f) => f.type === "approval_status")).toBe(false);
    expect(JSON.stringify(out)).not.toContain("secret body");
    expect(out).toContainEqual({ type: "error", message: "Could not record your decision. Please try again." });
  });

  // #11637 PR-3a (AC-A2, AC-A24): the vend card sends the row's action hash on approve.
  it("passes the shown action hash to the RPC when the frame carries one", async () => {
    const shown = "b".repeat(64);
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, decideFrame({ shownActionSha256: shown }));
    expect(h.tenantRpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve", p_shown_action_sha256: shown });
  });

  it("the wire schema admits a lower-case 64-hex shown hash and nothing else", () => {
    expect(parseWSMessage(decideFrame({ shownActionSha256: "b".repeat(64) })).ok).toBe(true);
    for (const bad of ["B".repeat(64), "b".repeat(63), "b".repeat(65), "", 7, null]) {
      expect(parseWSMessage(decideFrame({ shownActionSha256: bad })).ok).toBe(false);
    }
  });

  it("AP409 answers the deciding socket with the pending card and outcome 'stale', reports approval-vend-unshown with the id, wakes nothing", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    h.tenantRpc.mockImplementation(async () => ({ data: null, error: { message: "approval: approve the request that was shown", code: "AP409" } }));
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame({ shownActionSha256: "b".repeat(64) }));
    const woken = await Promise.race([reg.woken, new Promise((r) => setTimeout(() => r("not woken"), 20))]);
    expect(woken).toBe("not woken");
    expect(frames(s)).toContainEqual({ type: "approval_status", approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "pending", outcome: "stale" });
    expect(frames(s).some((f) => f.type === "error")).toBe(false);
    // vendUnshown is warn-level (ops.ts): it goes to warnSilentFallback, never to the error channel.
    const op = (c: unknown[]) => (c[1] as { op?: string }).op;
    expect(h.warn.mock.calls.map(op)).toContain("approval-vend-unshown");
    expect(h.report.mock.calls.map(op)).not.toContain("approval-vend-unshown");
    expect(h.report.mock.calls.map(op)).not.toContain("approval-decide-failed");
    expect(JSON.stringify(h.warn.mock.calls.find((c) => op(c) === "approval-vend-unshown"))).toContain(APPROVAL_ID);
  });

  it("the loser of a two-Owner race gets the final row (conflict) and the waiter is woken with the final status", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    h.tenantRpc.mockImplementation(async () => ({ data: { outcome: "conflict", approval: row({ status: "rejected" }) }, error: null }));
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame());
    expect(frames(s)).toContainEqual(expect.objectContaining({ type: "approval_status", status: "rejected", outcome: "conflict" }));
    await expect(reg.woken).resolves.toBe("rejected");
  });

  it("a DENY decision sends p_decision 'deny' to the RPC, reports the rejected row and wakes the waiter with 'rejected'", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    h.tenantRpc.mockImplementation(async (fn: string) =>
      fn === "decide_approval" ? { data: { outcome: "decided", approval: row({ status: "rejected" }) }, error: null } : { data: null, error: null },
    );
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame({ decision: "deny" }));
    expect(h.tenantRpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "deny" });
    expect(frames(s)).toContainEqual({
      type: "approval_status",
      approvalId: APPROVAL_ID,
      conversationId: CONVERSATION_ID,
      status: "rejected",
      outcome: "decided",
    });
    await expect(reg.woken).resolves.toBe("rejected");
  });

  it("a revoke (deny on an APPROVED row) reports status 'rejected' with outcome 'revoked', and the requester sees the card settle", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    h.tenantRpc.mockImplementation(async () => ({
      data: { outcome: "revoked", approval: row({ status: "rejected", requested_by_user_id: OTHER_USER, revoked_at: new Date().toISOString(), revoked_by: USER_ID }) },
      error: null,
    }));
    const owner = makeSession(CONVERSATION_ID);
    const requester = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, owner);
    sessions.set(OTHER_USER, requester);
    await send(USER_ID, decideFrame({ decision: "deny" }));
    expect(frames(owner)).toContainEqual(expect.objectContaining({ type: "approval_status", status: "rejected", outcome: "revoked" }));
    expect(frames(requester)).toContainEqual({ type: "approval_status", approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "rejected" });
    await expect(reg.woken).resolves.toBe("rejected");
  });

  it("a second Owner repeating the recorded decision gets outcome 'already_decided' with the current status", async () => {
    h.tenantRpc.mockImplementation(async () => ({ data: { outcome: "already_decided", approval: row({ status: "approved" }) }, error: null }));
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame());
    expect(frames(s)).toContainEqual(expect.objectContaining({ type: "approval_status", status: "approved", outcome: "already_decided" }));
  });

  it("a closed conversation (still pending) does not wake the waiter", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    h.tenantRpc.mockImplementation(async () => ({ data: { outcome: "closed", approval: row({ status: "pending" }) }, error: null }));
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame());
    expect(frames(s)).toContainEqual(expect.objectContaining({ status: "pending", outcome: "closed" }));
    const woken = await Promise.race([reg.woken, new Promise((r) => setTimeout(() => r("not woken"), 20))]);
    expect(woken).toBe("not woken");
  });

  it("the requester (a different user than the deciding Owner) sees the card settle without an outcome", async () => {
    h.tenantRpc.mockImplementation(async () => ({ data: { outcome: "decided", approval: row({ requested_by_user_id: OTHER_USER }) }, error: null }));
    const owner = makeSession(CONVERSATION_ID);
    const requester = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, owner);
    sessions.set(OTHER_USER, requester);
    await send(USER_ID, decideFrame());
    expect(frames(requester)).toContainEqual({ type: "approval_status", approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "approved" });
  });

  it("with no bound conversation there is nothing to decide against", async () => {
    const s = makeSession(undefined);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame());
    expect(h.tenantRpc).not.toHaveBeenCalled();
    expect(frames(s)).toContainEqual({ type: "error", message: "No active session." });
  });
});

// #11637 PR-3b2 AC-B16 (CTO G10, R8, Phase 8 forks B and C).
describe("approval_decide: the broker gate on a vend approve (AC-B16)", () => {
  const SHOWN = "b".repeat(64);
  const op = (c: unknown[]) => (c[1] as { op?: string }).op;
  const vend = () => {
    h.decideTarget.value = { data: { tool_name: "mcp__soleur_platform__credential_vend", workspace_id: WORKSPACE_ID }, error: null };
  };

  it("flag off: the deciding socket gets the pending card with outcome broker_off; no RPC, no waiter wake, no marker, no error frame", async () => {
    vend();
    h.brokerFlag.mockResolvedValue({ on: false, subreason: "off" });
    const reg = registerWaiter(APPROVAL_ID);
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame({ shownActionSha256: SHOWN }));
    const woken = await Promise.race([reg.woken, new Promise((r) => setTimeout(() => r("not woken"), 20))]);
    expect(woken).toBe("not woken");
    expect(h.tenantRpc.mock.calls.some((c) => c[0] === "decide_approval")).toBe(false);
    expect(frames(s)).toContainEqual({ type: "approval_status", approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "pending", outcome: "broker_off" });
    expect(frames(s).some((f) => f.type === "error")).toBe(false);
    expect(h.logWarn.mock.calls.some((c) => String(c[1]).startsWith("SOLEUR_APPROVAL_DECIDED"))).toBe(false);
    expect(h.targetReads).toEqual(["tool_name, workspace_id"]);
    expect(h.brokerFlag).toHaveBeenCalledWith({ workspaceId: WORKSPACE_ID });
    expect([...h.warn.mock.calls, ...h.report.mock.calls].map(op)).not.toContain("approval-vend-flag-read-failed");
  });

  it("a failed flag read: the same frame plus approval-vend-flag-read-failed (warn) carrying the id", async () => {
    vend();
    h.brokerFlag.mockResolvedValue({ on: false, subreason: "read-failed" });
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame({ shownActionSha256: SHOWN }));
    expect(frames(s)).toContainEqual({ type: "approval_status", approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "pending", outcome: "broker_off" });
    expect(h.warn.mock.calls.map(op)).toContain("approval-vend-flag-read-failed");
    expect(JSON.stringify(h.warn.mock.calls.find((c) => op(c) === "approval-vend-flag-read-failed"))).toContain(APPROVAL_ID);
    expect(h.report.mock.calls.map(op)).not.toContain("approval-decide-failed");
  });

  it("flag on: the vend approve reaches the RPC", async () => {
    vend();
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame({ shownActionSha256: SHOWN }));
    expect(h.tenantRpc).toHaveBeenCalledWith("decide_approval", { p_id: APPROVAL_ID, p_decision: "approve", p_shown_action_sha256: SHOWN });
  });

  it("deny and a non-vend approve are never gated: no pre-read, no flag read", async () => {
    vend();
    h.brokerFlag.mockResolvedValue({ on: false, subreason: "off" });
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, decideFrame({ decision: "deny" }));
    await send(USER_ID, decideFrame());
    expect(h.targetReads).toEqual([]);
    expect(h.brokerFlag).not.toHaveBeenCalled();
    expect(h.tenantRpc.mock.calls.filter((c) => c[0] === "decide_approval")).toHaveLength(2);
  });
});

describe("cross-kind resolution bypass: a review gate and an approval can never resolve each other", () => {
  it("review_gate_response carrying an approval's id does not wake the waiter, does not decide, and is refused", async () => {
    const reg = registerWaiter(APPROVAL_ID);
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, { type: "review_gate_response", gateId: APPROVAL_ID, selection: "Approve" });

    expect(h.tenantRpc).not.toHaveBeenCalled(); // no decide_approval
    expect(h.resolveReviewGate).not.toHaveBeenCalled(); // not even consulted as a gate
    const woken = await Promise.race([reg.woken, new Promise((r) => setTimeout(() => r("not woken"), 20))]);
    expect(woken).toBe("not woken");
    expect(waiterCount()).toBe(1);
    expect(frames(s)).toContainEqual(expect.objectContaining({ type: "error", gateId: APPROVAL_ID }));
  });

  it("every selection string, including the approval wording, is refused the same way", async () => {
    registerWaiter(APPROVAL_ID);
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    for (const selection of ["Approve", "approve", "Approved", "Reject", "approved", ""]) {
      await send(USER_ID, { type: "review_gate_response", gateId: APPROVAL_ID, selection });
    }
    expect(h.resolveReviewGate).not.toHaveBeenCalled();
    expect(h.tenantRpc).not.toHaveBeenCalled();
  });

  it("an ordinary review gate is still resolved by review_gate_response (the guard is narrow)", async () => {
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, { type: "review_gate_response", gateId: GATE_ID, selection: "Approve" });
    expect(h.resolveReviewGate).toHaveBeenCalledWith(USER_ID, CONVERSATION_ID, GATE_ID, "Approve");
  });

  it("approval_decide carrying a review gate's id goes to the decide path only and never resolves a gate", async () => {
    h.tenantRpc.mockImplementation(async () => ({ data: null, error: { message: "not found", code: "P0002" } }));
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, decideFrame({ approvalId: GATE_ID }));
    expect(h.tenantRpc).toHaveBeenCalledWith("decide_approval", { p_id: GATE_ID, p_decision: "approve" });
    expect(h.resolveReviewGate).not.toHaveBeenCalled();
  });

  it("the decide frame is not routable as any review/disclosure answer: no other handler is invoked", async () => {
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
    await send(USER_ID, decideFrame());
    expect(h.resolveReviewGate).not.toHaveBeenCalled();
  });
});

describe("reattach re-send", () => {
  const liveRow = (over: Record<string, unknown> = {}, mutateHash = false) => {
    const sample = SAMPLES[TOOLS.emailSend];
    const action = canonicalizeAction(TOOLS.emailSend, sample.input, sample.server);
    // The hash is bound to the ROW's workspace, so a row of another workspace still verifies (only the flag can hide it).
    const rowWorkspace = (over.workspace_id as string | undefined) ?? WORKSPACE_ID;
    const hash = computeActionHash({ toolName: TOOLS.emailSend, workspaceId: rowWorkspace, conversationId: CONVERSATION_ID, action });
    return {
      approval: row({ status: "pending", decided_at: null, decided_by: null, canonical_action: action, action_sha256: mutateHash ? "b".repeat(64) : hash, ...over }),
      request_count: 2,
    };
  };

  const resume = (s: ClientSession) => {
    sessions.set(USER_ID, s);
    return send(USER_ID, { type: "resume_stream", conversationId: CONVERSATION_ID, ackSeq: 0 });
  };
  const settle = () => new Promise((r) => setTimeout(r, 30));

  // The three places a client attaches to a conversation. Each must re-send the live cards.
  const ATTACH_SITES: Array<[string, (s: ClientSession) => Promise<void>]> = [
    ["resume_stream", resume],
    [
      "resume_session",
      (s) => {
        sessions.set(USER_ID, s);
        return send(USER_ID, { type: "resume_session", conversationId: CONVERSATION_ID });
      },
    ],
    [
      "start_session with resumeByContextPath (context_path)",
      (s) => {
        sessions.set(USER_ID, s);
        return send(USER_ID, { type: "start_session", resumeByContextPath: "knowledge-base/overview/doc.md" });
      },
    ],
  ];

  describe.each(ATTACH_SITES)("attach site: %s", (_name, attach) => {
    it("flag on: the live card is re-sent", async () => {
      h.flagOn.value = true;
      h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
      const s = makeSession(undefined);
      await attach(s);
      await settle();
      expect(h.serviceRpc).toHaveBeenCalledWith("list_live_approvals", { p_conversation: CONVERSATION_ID });
      expect(frames(s).find((f) => f.type === "approval_request")).toMatchObject({ approvalId: APPROVAL_ID, status: "pending", viewerRole: "owner" });
    });

    it("flag off: dormant, zero reads, no card", async () => {
      h.flagOn.value = false;
      h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
      const s = makeSession(undefined);
      await attach(s);
      await settle();
      expect(h.serviceRpc).not.toHaveBeenCalled();
      expect(frames(s).some((f) => f.type === "approval_request")).toBe(false);
    });

    it("a workspace-scoped cohort: the card is re-sent for the cohort's workspace and the flag was read WITH a workspace", async () => {
      h.flagOn.value = true;
      h.flagWorkspace.value = WORKSPACE_ID;
      h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
      const s = makeSession(undefined);
      await attach(s);
      await settle();
      expect(frames(s).find((f) => f.type === "approval_request")).toMatchObject({ approvalId: APPROVAL_ID });
      expect(h.flagCalls.length).toBeGreaterThan(0);
      expect(h.flagCalls.every((c) => c.workspaceId !== null)).toBe(true);
      expect(h.flagCalls.some((c) => c.workspaceId === WORKSPACE_ID)).toBe(true);
    });
  });

  // The attaching session's workspace is WORKSPACE_ID (the mocked conversation's current workspace). The early return
  // covers a flag that is off THERE; the PER-ROW check is what hides a row of a different workspace, so these two
  // tests put the flag on for the attaching workspace and vary it for the row's own workspace. Deleting the per-row
  // check in reattach.ts turns the first one red.
  it("per-row flag check: a row of ANOTHER workspace is not shown when the flag is on for the attaching session's workspace only", async () => {
    h.flagOn.value = true;
    h.flagWorkspace.value = WORKSPACE_ID;
    h.serviceRpc.mockResolvedValue({ data: [liveRow({ workspace_id: OTHER_WORKSPACE_ID })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(h.serviceRpc).toHaveBeenCalledWith("list_live_approvals", { p_conversation: CONVERSATION_ID }); // the early return did NOT fire
    expect(h.flagCalls.map((c) => c.workspaceId)).toEqual(expect.arrayContaining([WORKSPACE_ID, OTHER_WORKSPACE_ID]));
    expect(frames(s).some((f) => f.type === "approval_request")).toBe(false);
    // Hidden by the flag, not by a failed hash check: no reattach-failed op.
    expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-reattach-failed")).toBe(false);
  });

  it("per-row flag check, converse: the same row IS shown when the flag is on for its workspace too", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: [liveRow({ workspace_id: OTHER_WORKSPACE_ID })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(frames(s).find((f) => f.type === "approval_request")).toMatchObject({ approvalId: APPROVAL_ID });
  });

  it("flag off for the attaching session's workspace: the early return reads no row (even if a row's workspace would be on)", async () => {
    h.flagOn.value = true;
    h.flagWorkspace.value = OTHER_WORKSPACE_ID;
    h.serviceRpc.mockResolvedValue({ data: [liveRow({ workspace_id: OTHER_WORKSPACE_ID })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(h.serviceRpc).not.toHaveBeenCalled();
    expect(frames(s).some((f) => f.type === "approval_request")).toBe(false);
  });

  it("a failure to resolve the attaching session's workspace is REPORTED (approval-reattach-failed, stage), never swallowed, and does not break the attach", async () => {
    h.flagOn.value = true;
    h.resolveWorkspaceError.value = Object.assign(new Error("tenant client down"), { code: "PGRST000" });
    h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    const op = h.warn.mock.calls.find((c) => (c[1] as { op?: string }).op === "approval-reattach-failed");
    expect(op).toBeDefined();
    expect((op![1] as { extra: Record<string, unknown> }).extra).toMatchObject({ stage: "resolve-workspace", code: "PGRST000" });
    expect(JSON.stringify(op)).not.toContain("tenant client down");
    expect(h.serviceRpc).not.toHaveBeenCalled();
    expect(frames(s).some((f) => f.type === "error")).toBe(false);
  });

  it("flag on: live cards are re-sent from the table, built from the stored canonical action", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(h.serviceRpc).toHaveBeenCalledWith("list_live_approvals", { p_conversation: CONVERSATION_ID });
    const card = frames(s).find((f) => f.type === "approval_request") as Extract<WSMessage, { type: "approval_request" }>;
    expect(card).toMatchObject({ approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "pending", requestCount: 2, viewerRole: "owner" });
    expect(card.view!.fields.map((f) => f.value).join("|")).toContain("Updated pricing");
  });

  // #11637 PR-3b2 AC-B16 (CTO G10, Phase 8 fork D): the handler wires the broker gate into reattach.
  it("a live vend row is re-sent only while the broker is on for its workspace; a push row always is", async () => {
    const vendAction = canonicalizeVendAction("git-push", "github.com", {
      repository: "example-org/example-repo",
      updates: [{ ref: "refs/heads/feature-x", old: "0".repeat(40), new: "a".repeat(40) }],
      capabilities: ["report-status"],
      push_options: [],
    });
    const VEND_ID = "3c1f8a2e-5b7d-4e9a-8c6f-1d2e3f4a5b6c";
    const vendHash = computeActionHash({ toolName: "mcp__soleur_platform__credential_vend", workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action: vendAction });
    const vendRow = {
      approval: row({ id: VEND_ID, tool_name: "mcp__soleur_platform__credential_vend", status: "pending", decided_at: null, decided_by: null, canonical_action: vendAction, action_sha256: vendHash }),
      request_count: 1,
    };
    h.flagOn.value = true;
    for (const [flag, ids] of [
      [{ on: false, subreason: "off" }, [APPROVAL_ID]],
      [{ on: true }, [VEND_ID, APPROVAL_ID]],
    ] as const) {
      h.brokerFlag.mockReset();
      h.brokerFlag.mockResolvedValue(flag);
      h.serviceRpc.mockResolvedValue({ data: [vendRow, liveRow()], error: null });
      const s = makeSession(CONVERSATION_ID);
      await resume(s);
      await settle();
      expect(frames(s).filter((f) => f.type === "approval_request").map((f) => (f as { approvalId: string }).approvalId)).toEqual(ids);
      expect(h.brokerFlag).toHaveBeenCalledWith({ workspaceId: WORKSPACE_ID });
      sessions.delete(USER_ID);
    }
  });

  it("no live vend row: zero broker flag reads on attach", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
    await resume(makeSession(CONVERSATION_ID));
    await settle();
    expect(h.brokerFlag).not.toHaveBeenCalled();
  });

  it("flag on: agentWaiting reflects whether THIS process still holds the agent's wait for the request", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
    const s1 = makeSession(CONVERSATION_ID);
    await resume(s1);
    await settle();
    const idle = frames(s1).find((f) => f.type === "approval_request") as Extract<WSMessage, { type: "approval_request" }>;
    expect(idle.agentWaiting).toBe(false);

    const { registerWaiter, clearAllWaiters } = await import("@/server/approval/waiters");
    registerWaiter(APPROVAL_ID);
    try {
      const s2 = makeSession(CONVERSATION_ID);
      await resume(s2);
      await settle();
      const live = frames(s2).find((f) => f.type === "approval_request") as Extract<WSMessage, { type: "approval_request" }>;
      expect(live.agentWaiting).toBe(true);
    } finally {
      clearAllWaiters();
    }
  });

  it("flag off: zero database reads and no card (dormant)", async () => {
    h.flagOn.value = false;
    h.serviceRpc.mockResolvedValue({ data: [liveRow()], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(h.serviceRpc).not.toHaveBeenCalled();
    expect(frames(s).some((f) => f.type === "approval_request")).toBe(false);
  });

  it("a row whose stored action does not hash to the bound value is never rendered (the card cannot disagree with the hash)", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: [liveRow({}, true)], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(frames(s).some((f) => f.type === "approval_request")).toBe(false);
    expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-reattach-failed")).toBe(true);
  });

  it("an approved-but-unconsumed row is re-sent as approved", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: [liveRow({ status: "approved" })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(frames(s).find((f) => f.type === "approval_request")).toMatchObject({ status: "approved" });
  });

  it("a failing read never breaks the attach: one op, stream replay unaffected", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: null, error: { message: "boom", code: "XX000" } });
    const s = makeSession(CONVERSATION_ID);
    await resume(s);
    await settle();
    expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-reattach-failed")).toBe(true);
    expect(frames(s).some((f) => f.type === "error")).toBe(false);
  });

  it("the cards are scoped to the attached conversation id", async () => {
    h.flagOn.value = true;
    h.serviceRpc.mockResolvedValue({ data: [], error: null });
    await resume(makeSession(CONVERSATION_ID));
    await settle();
    expect(h.serviceRpc).not.toHaveBeenCalledWith("list_live_approvals", { p_conversation: OTHER_CONVERSATION_ID });
  });
});

// ---------------------------------------------------------------------------------------------------------------------
// #9601: the redaction and the requester label through the REAL handler. The attach is `conversations.user_id`-scoped in
// production, so the viewing member is the conversation's own creator and the row's requester is NULL or another member
// (the tenant mock above resolves the conversation for the attaching user). A NEW top-level describe: nothing here lives
// inside `reattach re-send`. Absence is never asserted behind the fixed settle(): a visible row is seeded after the skipped
// one and awaited with `vi.waitFor` first.
// ---------------------------------------------------------------------------------------------------------------------
describe("requester label and redaction through the handler (#9601)", () => {
  const ROW_SKIPPED = "00000000-0000-4000-8000-0000000000b1";
  const ROW_VISIBLE = "00000000-0000-4000-8000-0000000000b2";
  const input = {
    to: `${CANARIES.to}@example.com`,
    subject: `Subject ${CANARIES.subject}`,
    body: `Hello ${CANARIES.body}`,
    jurisdiction: "us",
  };
  const live = (over: Record<string, unknown> = {}) => {
    const action = canonicalizeAction(TOOLS.emailSend, input, undefined);
    const workspaceId = (over.workspace_id as string | undefined) ?? WORKSPACE_ID;
    const hash = computeActionHash({ toolName: TOOLS.emailSend, workspaceId, conversationId: CONVERSATION_ID, action });
    return { approval: row({ status: "pending", decided_at: null, decided_by: null, canonical_action: action, action_sha256: hash, ...over }), request_count: 1 };
  };
  const attach = async (s: ClientSession) => {
    sessions.set(USER_ID, s);
    await send(USER_ID, { type: "resume_stream", conversationId: CONVERSATION_ID, ackSeq: 0 });
  };
  const cards = (s: ClientSession) => frames(s).filter((f): f is Extract<WSMessage, { type: "approval_request" }> => f.type === "approval_request");
  const useWorld = (members: Array<{ workspace_id: string; user_id: string; role: string }>) => {
    const fake = makeLabelerClient({ members, authEmails: { [REQUESTER_ID]: REQUESTER_EMAIL, [OTHER_USER]: "other.member@example.com" } });
    h.serviceFrom.mockImplementation(fake.client.from);
    h.getUserById.mockImplementation(fake.client.auth.admin.getUserById);
    return fake;
  };
  const isOwner = (v: boolean) =>
    h.tenantRpc.mockImplementation(async (fn: string) => {
      if (fn === "is_workspace_owner") return { data: v, error: null };
      return { data: null, error: null };
    });

  beforeEach(() => {
    h.flagOn.value = true;
    h.serviceFrom.mockReset();
    h.getUserById.mockReset();
    h.failNextTenant.value = false;
  });
  afterEach(() => {
    h.failNextTenant.value = false;
    h.getFreshTenantClient.mockImplementation(async () => h.tenantClient.value);
  });

  it("a non-requester member attaching over resume_stream: the frame the socket receives is the redacted one", async () => {
    isOwner(false);
    h.serviceRpc.mockResolvedValue({ data: [live({ requested_by_user_id: OTHER_USER })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s)).toHaveLength(1));
    const c = cards(s)[0];
    expect(c.view).toBeNull();
    expect(c.toolName).toBe("redacted");
    expect(c.viewerRole).toBe("member");
    expect(Object.hasOwn(c, "requester")).toBe(false);
    const wire = (s.ws.send as unknown as { mock: { calls: unknown[][] } }).mock.calls.map((x) => String(x[0])).join("\n");
    for (const canary of Object.values(CANARIES)) expect(wire).not.toContain(canary);
    expect(wire).not.toContain("email_send");
    expect(h.serviceFrom).not.toHaveBeenCalled();
    expect(h.getUserById).not.toHaveBeenCalled();
    // The redacted frame is one the client schema accepts.
    expect(parseWSMessage(c).ok).toBe(true);
  });

  it("a NULL requester (erased account) and a member viewer: redacted", async () => {
    isOwner(false);
    h.serviceRpc.mockResolvedValue({ data: [live({ requested_by_user_id: null })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s)).toHaveLength(1));
    expect(cards(s)[0].view).toBeNull();
  });

  it("the member who is the requester gets the full view and the literal you", async () => {
    isOwner(false);
    h.serviceRpc.mockResolvedValue({ data: [live({ requested_by_user_id: USER_ID })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s)).toHaveLength(1));
    const c = cards(s)[0];
    expect(c.view).not.toBeNull();
    expect(c.viewerRole).toBe("member");
    expect(c.requester).toBe("you");
  });

  it("an Owner attaching gets the full view plus the requester's auth email, from a membership read scoped to the row's workspace", async () => {
    isOwner(true);
    const fake = useWorld([
      { workspace_id: WORKSPACE_ID, user_id: USER_ID, role: "owner" },
      { workspace_id: WORKSPACE_ID, user_id: REQUESTER_ID, role: "member" },
    ]);
    h.serviceRpc.mockResolvedValue({ data: [live({ requested_by_user_id: REQUESTER_ID })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s)).toHaveLength(1));
    const c = cards(s)[0];
    expect(c.view).not.toBeNull();
    expect(c.viewerRole).toBe("owner");
    expect(c.requester).toBe(REQUESTER_EMAIL);
    expect(fake.queries).toHaveLength(1);
    expect(fake.queries[0].filters).toContainEqual({ op: "eq", col: "workspace_id", val: WORKSPACE_ID });
    expect(fake.queries[0].signalPresent).toBe(true);
  });

  it("an Owner's labeler failure never breaks the attach: the card is sent without a requester key", async () => {
    isOwner(true);
    h.serviceFrom.mockImplementation(() => {
      throw new Error("client exploded");
    });
    h.serviceRpc.mockResolvedValue({ data: [live({ requested_by_user_id: REQUESTER_ID })], error: null });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s)).toHaveLength(1));
    expect(cards(s)[0].view).not.toBeNull();
    expect(Object.hasOwn(cards(s)[0], "requester")).toBe(false);
    expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-requester-label-failed")).toBe(true);
    expect(JSON.stringify(h.warn.mock.calls)).not.toContain(REQUESTER_EMAIL);
  });

  it("one labeler per attach: a second attach re-reads (nothing is cached across attaches)", async () => {
    isOwner(true);
    const fake = useWorld([
      { workspace_id: WORKSPACE_ID, user_id: USER_ID, role: "owner" },
      { workspace_id: WORKSPACE_ID, user_id: REQUESTER_ID, role: "member" },
    ]);
    h.serviceRpc.mockResolvedValue({ data: [live({ requested_by_user_id: REQUESTER_ID })], error: null });
    const s1 = makeSession(CONVERSATION_ID);
    await attach(s1);
    await vi.waitFor(() => expect(cards(s1)).toHaveLength(1));
    const s2 = makeSession(CONVERSATION_ID);
    await attach(s2);
    await vi.waitFor(() => expect(cards(s2)).toHaveLength(1));
    expect(fake.queries).toHaveLength(2);
  });

  it("a failed role read for a viewer who is not the requester sends no frame; the next visible row still arrives", async () => {
    h.tenantRpc.mockImplementation(async (fn: string) => (fn === "is_workspace_owner" ? { data: null, error: { code: "XX000" } } : { data: null, error: null }));
    h.serviceRpc.mockResolvedValue({
      data: [live({ id: ROW_SKIPPED, requested_by_user_id: OTHER_USER }), live({ id: ROW_VISIBLE, requested_by_user_id: USER_ID })],
      error: null,
    });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s).map((c) => c.approvalId)).toContain(ROW_VISIBLE));
    expect(cards(s).map((c) => c.approvalId)).not.toContain(ROW_SKIPPED);
    expect(cards(s).find((c) => c.approvalId === ROW_VISIBLE)).toMatchObject({ viewerRole: "member", requester: "you" });
    expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-viewer-role-failed")).toBe(true);
  });

  it("the null-tenant path of the role read is REPORTED (it throws into the viewer-role-failed op) and fails closed for a non-requester", async () => {
    h.serviceRpc.mockImplementation(async () => {
      // The list read happens right before the role read: the next tenant mint is the role read's.
      h.failNextTenant.value = true;
      return { data: [live({ id: ROW_SKIPPED, requested_by_user_id: OTHER_USER }), live({ id: ROW_VISIBLE, requested_by_user_id: USER_ID })], error: null };
    });
    h.getFreshTenantClient.mockImplementation(async () => {
      if (h.failNextTenant.value) {
        h.failNextTenant.value = false;
        throw new h.RuntimeAuthError("denied", "unknown");
      }
      return h.tenantClient.value;
    });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s).map((c) => c.approvalId)).toContain(ROW_VISIBLE));
    expect(cards(s).map((c) => c.approvalId)).not.toContain(ROW_SKIPPED);
    expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-viewer-role-failed")).toBe(true);
  });

  it("an approved row is not re-sent to a member who cannot see the action; a pending row is the redacted frame", async () => {
    isOwner(false);
    h.serviceRpc.mockResolvedValue({
      data: [live({ id: ROW_SKIPPED, status: "approved", requested_by_user_id: OTHER_USER }), live({ id: ROW_VISIBLE, requested_by_user_id: OTHER_USER })],
      error: null,
    });
    const s = makeSession(CONVERSATION_ID);
    await attach(s);
    await vi.waitFor(() => expect(cards(s).map((c) => c.approvalId)).toContain(ROW_VISIBLE));
    expect(cards(s).map((c) => c.approvalId)).not.toContain(ROW_SKIPPED);
    expect(cards(s).find((c) => c.approvalId === ROW_VISIBLE)?.view).toBeNull();
  });
});

// ---------------------------------------------------------------------------------------------------------------------
// #9601 review round: the reattach role read accepts only a BOOLEAN answer from is_workspace_owner. A null / undefined /
// non-boolean payload is a failed read (reported, fail-closed), not a silent "member".
// ---------------------------------------------------------------------------------------------------------------------
describe("reattach role read: a non-boolean is_workspace_owner answer is a failed read (#9601)", () => {
  const ROW_SKIPPED = "00000000-0000-4000-8000-0000000000c1";
  const ROW_VISIBLE = "00000000-0000-4000-8000-0000000000c2";
  const input = { to: `${CANARIES.to}@example.com`, subject: `Subject ${CANARIES.subject}`, body: `Hello ${CANARIES.body}`, jurisdiction: "us" };
  const live = (over: Record<string, unknown> = {}) => {
    const action = canonicalizeAction(TOOLS.emailSend, input, undefined);
    const hash = computeActionHash({ toolName: TOOLS.emailSend, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action });
    return { approval: row({ status: "pending", decided_at: null, decided_by: null, canonical_action: action, action_sha256: hash, ...over }), request_count: 1 };
  };
  const cards = (s: ClientSession) => frames(s).filter((f): f is Extract<WSMessage, { type: "approval_request" }> => f.type === "approval_request");
  const roleAnswers = (data: unknown) =>
    h.tenantRpc.mockImplementation(async (fn: string) => (fn === "is_workspace_owner" ? { data, error: null } : { data: null, error: null }));

  beforeEach(() => {
    h.flagOn.value = true;
  });

  it.each([null, undefined, "true", 1, { owner: true }])("%j: reported as viewer-role-failed, no frame for a non-requester, the requester's own card still arrives as a member", async (data) => {
    roleAnswers(data);
    h.serviceRpc.mockResolvedValue({
      data: [live({ id: ROW_SKIPPED, requested_by_user_id: OTHER_USER }), live({ id: ROW_VISIBLE, requested_by_user_id: USER_ID })],
      error: null,
    });
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, { type: "resume_stream", conversationId: CONVERSATION_ID, ackSeq: 0 });
    await vi.waitFor(() => expect(cards(s).map((c) => c.approvalId)).toContain(ROW_VISIBLE));
    expect(cards(s).map((c) => c.approvalId)).not.toContain(ROW_SKIPPED);
    expect(cards(s).find((c) => c.approvalId === ROW_VISIBLE)).toMatchObject({ viewerRole: "member", requester: "you" });
    expect(h.warn.mock.calls.filter((c) => (c[1] as { op?: string }).op === "approval-viewer-role-failed")).toHaveLength(1);
  });

  const roleCalls = () => h.tenantRpc.mock.calls.filter((c) => c[0] === "is_workspace_owner").map((c) => c[1]);

  it("the role RPC asks about the attaching user and the row's workspace (the arguments, not just the call)", async () => {
    h.tenantRpc.mockClear();
    roleAnswers(true);
    h.serviceRpc.mockResolvedValue({ data: [live({ id: ROW_VISIBLE, requested_by_user_id: OTHER_USER })], error: null });
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, { type: "resume_stream", conversationId: CONVERSATION_ID, ackSeq: 0 });
    await vi.waitFor(() => expect(cards(s)).toHaveLength(1));
    expect(h.tenantRpc).toHaveBeenCalledWith("is_workspace_owner", { p_workspace_id: WORKSPACE_ID, p_user_id: USER_ID });
    expect(roleCalls()).toEqual([{ p_workspace_id: WORKSPACE_ID, p_user_id: USER_ID }]);
    expect(cards(s)[0].viewerRole).toBe("owner");
  });

  it("two workspaces: the answer is keyed on p_workspace_id, so each row is judged by ITS workspace's role", async () => {
    h.tenantRpc.mockClear();
    // Owner of WORKSPACE_ID only; a member of OTHER_WORKSPACE_ID.
    h.tenantRpc.mockImplementation(async (fn: string, args: { p_workspace_id?: string }) =>
      fn === "is_workspace_owner" ? { data: args.p_workspace_id === WORKSPACE_ID, error: null } : { data: null, error: null },
    );
    const inWorkspace = (workspaceId: string, id: string) => {
      const action = canonicalizeAction(TOOLS.emailSend, input, undefined);
      const hash = computeActionHash({ toolName: TOOLS.emailSend, workspaceId, conversationId: CONVERSATION_ID, action });
      return { approval: row({ id, workspace_id: workspaceId, status: "pending", decided_at: null, decided_by: null, requested_by_user_id: OTHER_USER, canonical_action: action, action_sha256: hash }), request_count: 1 };
    };
    h.flagWorkspace.value = null;
    h.serviceRpc.mockResolvedValue({ data: [inWorkspace(WORKSPACE_ID, ROW_SKIPPED), inWorkspace(OTHER_WORKSPACE_ID, ROW_VISIBLE)], error: null });
    const s = makeSession(CONVERSATION_ID);
    sessions.set(USER_ID, s);
    await send(USER_ID, { type: "resume_stream", conversationId: CONVERSATION_ID, ackSeq: 0 });
    await vi.waitFor(() => expect(cards(s)).toHaveLength(2));
    expect(h.tenantRpc).toHaveBeenCalledWith("is_workspace_owner", { p_workspace_id: WORKSPACE_ID, p_user_id: USER_ID });
    expect(h.tenantRpc).toHaveBeenCalledWith("is_workspace_owner", { p_workspace_id: OTHER_WORKSPACE_ID, p_user_id: USER_ID });
    expect(new Set(roleCalls().map((a) => (a as { p_workspace_id: string }).p_workspace_id))).toEqual(new Set([WORKSPACE_ID, OTHER_WORKSPACE_ID]));
    expect(cards(s).find((c) => c.approvalId === ROW_SKIPPED)).toMatchObject({ viewerRole: "owner" });
    expect(cards(s).find((c) => c.approvalId === ROW_VISIBLE)).toMatchObject({ viewerRole: "member", view: null });
  });

  it("a clean true is an Owner and a clean false is a member (no failed-read report for either)", async () => {
    for (const [data, expected] of [[true, "owner"], [false, "member"]] as const) {
      h.warn.mockClear();
      roleAnswers(data);
      h.serviceRpc.mockResolvedValue({ data: [live({ id: ROW_VISIBLE, requested_by_user_id: USER_ID })], error: null });
      const s = makeSession(CONVERSATION_ID);
      sessions.set(USER_ID, s);
      await send(USER_ID, { type: "resume_stream", conversationId: CONVERSATION_ID, ackSeq: 0 });
      await vi.waitFor(() => expect(cards(s)).toHaveLength(1));
      expect(cards(s)[0].viewerRole).toBe(expected);
      expect(h.warn.mock.calls.some((c) => (c[1] as { op?: string }).op === "approval-viewer-role-failed")).toBe(false);
    }
  });
});

// ---------------------------------------------------------------------------------------------------------------------
// #13891 (keyward B-3) — the workspace storage card through the REAL handler, at the three attach sites: the frame is
// actually DELIVERED (a source census cannot see a neutered helper), on resume_stream it goes out BEFORE the replay
// outcome (so the reconnect strip never says "workspace restored" next to a stale card that lands later), and the
// attaching session's workspace is resolved ONCE for both live-card re-sends. Real marker files in an mkdtemp root.
// ---------------------------------------------------------------------------------------------------------------------
describe("workspace storage card on attach (#13891)", () => {
  let markerRoot = "";
  const settle = () => new Promise((r) => setTimeout(r, 30));
  const notices = (s: ClientSession) => frames(s).filter((f) => f.type === "workspace_storage_notice");

  beforeEach(async () => {
    const { mkdtempSync } = await import("node:fs");
    const { tmpdir } = await import("node:os");
    const { join } = await import("node:path");
    markerRoot = mkdtempSync(join(tmpdir(), "ws-handler-storage-"));
    vi.stubEnv("WORKTREE_ROOT", markerRoot);
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
    const { writeGitDataMarker } = await import("@/server/git-data-markers");
    expect(writeGitDataMarker("overlay-pending", WORKSPACE_ID, USER_ID)).toBe(true);
  });
  afterEach(async () => {
    vi.unstubAllEnvs();
    const { rmSync } = await import("node:fs");
    rmSync(markerRoot, { recursive: true, force: true });
  });

  const ATTACH: Array<[string, (s: ClientSession) => Promise<void>]> = [
    ["resume_stream", (s) => (sessions.set(USER_ID, s), send(USER_ID, { type: "resume_stream", conversationId: CONVERSATION_ID, ackSeq: 0 }))],
    ["resume_session", (s) => (sessions.set(USER_ID, s), send(USER_ID, { type: "resume_session", conversationId: CONVERSATION_ID }))],
    [
      "start_session with resumeByContextPath (context_path)",
      (s) => (sessions.set(USER_ID, s), send(USER_ID, { type: "start_session", resumeByContextPath: "knowledge-base/overview/doc.md" })),
    ],
  ];

  it.each(ATTACH)("%s: the attaching user's card is delivered for the attached conversation", async (_n, attach) => {
    const s = makeSession(undefined);
    await attach(s);
    await settle();
    expect(notices(s)).toEqual([{ type: "workspace_storage_notice", variant: "stale_workspace", conversationId: CONVERSATION_ID }]);
  });

  it.each(ATTACH.filter(([n]) => n !== "resume_session"))(
    "%s: the attaching session's workspace is resolved once for both live-card re-sends",
    async (_n, attach) => {
      await attach(makeSession(undefined));
      await settle();
      expect(h.resolveCalls.value).toBe(1);
    },
  );

  it("resume_stream: the card goes out before the replay outcome (never after a 'workspace restored' strip)", async () => {
    const s = makeSession(CONVERSATION_ID);
    await ATTACH[0][1](s);
    await settle();
    const types = frames(s).map((f) => f.type);
    expect(types).toContain("stream_replay");
    expect(types.indexOf("workspace_storage_notice")).toBeGreaterThan(-1);
    expect(types.indexOf("workspace_storage_notice")).toBeLessThan(types.indexOf("stream_replay"));
  });

  it("a failed workspace resolution sends no card, is reported once for the card, and never breaks the attach", async () => {
    h.resolveWorkspaceError.value = Object.assign(new Error("tenant client down"), { code: "PGRST000" });
    const s = makeSession(CONVERSATION_ID);
    await ATTACH[0][1](s);
    await settle();
    expect(notices(s)).toEqual([]);
    expect(h.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "storage-notice-reattach-failed")).toHaveLength(1);
    expect(frames(s).some((f) => f.type === "error")).toBe(false);
  });

  // Review: the context_path resume arm fires its re-sends with `void ....then(cb)`. A throw inside `cb` would be an
  // unhandled rejection, which crash-handlers turns into a process exit: the chain ends in a reporting `.catch`.
  it("start_session context_path resume: a throw inside the re-sends is reported, never an unhandled rejection", async () => {
    h.resolveWorkspaceError.value = Object.assign(new Error("tenant client down"), { code: "PGRST000" });
    h.report.mockImplementation((_e: unknown, o: { op?: string }) => {
      if (o.op === "storage-notice-reattach-failed") throw new RangeError("reporter blew up");
    });
    const unhandled: unknown[] = [];
    const onUnhandled = (r: unknown) => unhandled.push(r);
    process.on("unhandledRejection", onUnhandled);
    try {
      const s = makeSession(undefined);
      await ATTACH[2][1](s);
      await settle();
      expect(unhandled).toEqual([]);
      const reports = h.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "attach-resend-failed");
      expect(reports).toHaveLength(1);
      expect(reports[0][0]).toBeNull();
      expect(reports[0][1]).toMatchObject({ feature: "ws-handler", extra: { errName: "RangeError" } });
      expect(frames(s).some((f) => f.type === "session_resumed")).toBe(true);
    } finally {
      process.off("unhandledRejection", onUnhandled);
      h.report.mockReset();
    }
  });

  // Review: when the reporter throws for attach-resend-failed too, the catch's own catch leaves a WARN line (op and error
  // class names only) instead of nothing, and the rejection still never escapes.
  it("start_session context_path resume: a reporter that throws for attach-resend-failed falls back to a warn line", async () => {
    h.resolveWorkspaceError.value = Object.assign(new Error("tenant client down"), { code: "PGRST000" });
    h.report.mockImplementation((_e: unknown, o: { op?: string }) => {
      if (o.op === "storage-notice-reattach-failed") throw new RangeError("reporter blew up");
      if (o.op === "attach-resend-failed") throw new TypeError("reporter blew up again");
    });
    h.logWarn.mockClear();
    const unhandled: unknown[] = [];
    const onUnhandled = (r: unknown) => unhandled.push(r);
    process.on("unhandledRejection", onUnhandled);
    try {
      const s = makeSession(undefined);
      await ATTACH[2][1](s);
      await settle();
      expect(unhandled).toEqual([]);
      expect(h.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "attach-resend-failed")).toHaveLength(1);
      const warns = h.logWarn.mock.calls.filter((c) => (c[0] as { op?: string } | undefined)?.op === "attach-resend-failed");
      expect(warns).toHaveLength(1);
      expect(warns[0][0]).toEqual({ op: "attach-resend-failed", errName: "RangeError", reportErrName: "TypeError" });
      expect(String(warns[0][1])).toMatch(/the attach stands/);
      expect(JSON.stringify(warns[0])).not.toContain(USER_ID);
      expect(JSON.stringify(warns[0])).not.toContain(CONVERSATION_ID);
      expect(frames(s).some((f) => f.type === "session_resumed")).toBe(true);
    } finally {
      process.off("unhandledRejection", onUnhandled);
      h.report.mockReset();
    }
  });

  it("store disabled: no card and no extra resolution", async () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    const s = makeSession(undefined);
    await ATTACH[0][1](s);
    await settle();
    expect(notices(s)).toEqual([]);
  });
});

describe("#14597 Stop ends an approved push that has not started", () => {
  const run = (userId: string, conversationId: string) => beginApprovedPushRun({ userId, conversationId, workspaceId: WORKSPACE_ID });
  beforeEach(() => {
    __resetApprovedPushRunsForTests();
    sessions.set(USER_ID, makeSession(CONVERSATION_ID));
  });
  afterEach(() => __resetApprovedPushRunsForTests());

  it("abort_turn ends the runs of this user and conversation, both of them, and no other", async () => {
    const [a, b] = [run(USER_ID, CONVERSATION_ID), run(USER_ID, CONVERSATION_ID)];
    const others = [run(USER_ID, OTHER_CONVERSATION_ID), run(OTHER_USER, CONVERSATION_ID)];
    await send(USER_ID, { type: "abort_turn", conversationId: CONVERSATION_ID });
    expect([a.ended?.endedBy, b.ended?.endedBy]).toEqual(["stop", "stop"]);
    expect(others.map((r) => r.ended)).toEqual([undefined, undefined]);
  });

  it("a push that has started is not cut off", async () => {
    const r = run(USER_ID, CONVERSATION_ID);
    r.markPushStarted();
    await send(USER_ID, { type: "abort_turn", conversationId: CONVERSATION_ID });
    expect(r.signal.aborted).toBe(false);
  });
});
