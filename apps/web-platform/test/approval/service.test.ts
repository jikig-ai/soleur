import { describe, expect, it, vi } from "vitest";
import {
  APPROVAL_STATUSES,
  APPROVAL_TRANSITIONS,
  ApprovalServiceError,
  ApprovalCapReachedError,
  consumeApproval,
  createApprovalRequest,
  getApprovalStatus,
  listLiveApprovals,
  parseCreateApprovalResult,
  submitApprovalRequest,
  sweepApprovals,
  type ApprovalRpcClient,
} from "@/server/approval/service";
import { ApprovalBrokerOffError, ApprovalVendUnshownError, decideApproval, type DecideGate } from "@/server/approval/decide";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { APPROVAL_ID, CONVERSATION_ID, OTHER_CONVERSATION_ID, USER_ID, WORKSPACE_ID } from "./fixtures";

const HASH = "a".repeat(64);
const row = (over: Record<string, unknown> = {}) => ({
  id: APPROVAL_ID,
  workspace_id: WORKSPACE_ID,
  conversation_id: CONVERSATION_ID,
  requested_by_user_id: USER_ID,
  tool_name: "mcp__soleur_platform__email_send",
  action_sha256: HASH,
  status: "pending",
  expires_at: "2026-10-29T10:00:00.000Z",
  decided_at: null,
  decided_by: null,
  consumed_at: null,
  expired_at: null,
  revoked_at: null,
  revoked_by: null,
  unanswered_flagged_at: null,
  created_at: "2026-10-28T10:00:00.000Z",
  canonical_action: { v: 1 },
  ...over,
});

function client(handler: (fn: string, args: Record<string, unknown>) => { data?: unknown; error?: { message: string; code?: string } | null }) {
  const calls: Array<{ fn: string; args: Record<string, unknown> }> = [];
  const c: ApprovalRpcClient = {
    rpc: vi.fn(async (fn: string, args: Record<string, unknown> = {}) => {
      calls.push({ fn, args });
      const r = handler(fn, args);
      return { data: r.data ?? null, error: r.error ?? null };
    }),
  };
  return { c, calls };
}

/**
 * The decide gate (#11637 PR-3b2, AC-B16): by default the pre-read finds a tool-call row and the broker is on, so the gate
 * never refuses. Both seams are spies, so a test can assert they were (or were not) consulted.
 */
type Flag = Awaited<ReturnType<DecideGate["vendGate"]>>;
function gate(over: { tool?: string; flag?: Flag; read?: DecideGate["readTarget"] } = {}) {
  return {
    readTarget: vi.fn<DecideGate["readTarget"]>(over.read ?? (async () => ({ toolName: over.tool ?? "mcp__soleur_platform__email_send", workspaceId: WORKSPACE_ID }))),
    vendGate: vi.fn<DecideGate["vendGate"]>(async () => over.flag ?? { on: true }),
  };
}

const CREATE_OK = { approval: row(), created: true, request_count: 1, notify: true, expires_at: row().expires_at };

const createParams = {
  workspaceId: WORKSPACE_ID,
  conversationId: CONVERSATION_ID,
  requestedByUserId: USER_ID,
  toolName: "mcp__soleur_platform__email_send",
  actionSha256: HASH,
  canonicalAction: { v: 1, tool: "mcp__soleur_platform__email_send", fields: {} },
};

describe("status machine (mirrors the write-once trigger in migration 180; SQL parity is in migration-180-approval-request.test.ts)", () => {
  const edges = new Set(APPROVAL_TRANSITIONS.map(([a, b]) => `${a}>${b}`));

  it("allows exactly pending->approved|rejected|expired, approved->consumed|expired and the Owner revoke approved->rejected", () => {
    expect([...edges].sort()).toEqual(
      [
        "approved>consumed",
        "approved>expired",
        "approved>rejected",
        "pending>approved",
        "pending>expired",
        "pending>rejected",
      ].sort(),
    );
  });

  it("every move out of a terminal state is refused, and nothing moves back to pending", () => {
    for (const terminal of ["rejected", "expired", "consumed"] as const) {
      for (const to of APPROVAL_STATUSES) expect(edges.has(`${terminal}>${to}`), `${terminal}->${to}`).toBe(false);
    }
    for (const from of APPROVAL_STATUSES) expect(edges.has(`${from}>pending`), `${from}->pending`).toBe(false);
  });
});

describe("createApprovalRequest", () => {
  it.each([CREDENTIAL_VEND_TOOL, "mcp__soleur_platform__unknown", ""])("a name that is not a tool-call approval name (%j) is refused before any RPC", async (toolName) => {
    const { c, calls } = client(() => ({ data: CREATE_OK }));
    await expect(createApprovalRequest(c, { ...createParams, toolName })).rejects.toMatchObject({ name: "ApprovalServiceError", code: "unsupported_tool" });
    expect(calls).toHaveLength(0);
  });

  it("passes the bound hash and canonical action and returns the row, created flag and request count", async () => {
    const { c, calls } = client(() => ({ data: CREATE_OK }));
    const r = await createApprovalRequest(c, createParams);
    expect(calls[0].fn).toBe("create_approval_request");
    expect(calls[0].args).toMatchObject({
      p_workspace_id: WORKSPACE_ID,
      p_conversation_id: CONVERSATION_ID,
      p_requested_by: USER_ID,
      p_tool_name: createParams.toolName,
      p_action_sha256: HASH,
      p_canonical_action: createParams.canonicalAction,
    });
    expect(r.approval.status).toBe("pending");
    expect(r.created).toBe(true);
    expect(r.requestCount).toBe(1);
    expect(r.notify).toBe(true);
    expect(r.expiresAt).toBe(row().expires_at);
  });

  it("maps the pending-cap SQLSTATEs to a typed ApprovalCapReachedError (AP429 conversation, AP430 workspace, AP432 requester)", async () => {
    for (const [code, scope] of [["AP429", "conversation"], ["AP430", "workspace"], ["AP432", "requester"]] as const) {
      const { c } = client(() => ({ error: { message: "approval: too many pending requests", code } }));
      await expect(createApprovalRequest(c, createParams)).rejects.toSatisfy(
        (e: unknown) => e instanceof ApprovalCapReachedError && e instanceof ApprovalServiceError && e.code === code && e.scope === scope,
      );
    }
    // Any other SQLSTATE stays a plain service error.
    const { c } = client(() => ({ error: { message: "x", code: "40001" } }));
    await expect(createApprovalRequest(c, createParams)).rejects.toSatisfy((e: unknown) => e instanceof ApprovalServiceError && !(e instanceof ApprovalCapReachedError));
  });

  it("defaults an absent notify (true) and expires_at (the row's) but rejects a present field of the wrong type", async () => {
    const bare: Record<string, unknown> = { ...CREATE_OK };
    delete bare.notify;
    delete bare.expires_at;
    const ok = client(() => ({ data: bare }));
    expect(await createApprovalRequest(ok.c, createParams)).toMatchObject({ notify: true, expiresAt: row().expires_at });
    for (const bad of [{ notify: "yes" }, { expires_at: 5 }]) {
      const { c } = client(() => ({ data: { ...CREATE_OK, ...bad } }));
      await expect(createApprovalRequest(c, createParams)).rejects.toMatchObject({ code: "bad_payload" });
    }
  });

  it("throws a static-message error (no database text) when the rpc fails", async () => {
    const { c } = client(() => ({ error: { message: "secret detail from postgres", code: "42501" } }));
    await expect(createApprovalRequest(c, createParams)).rejects.toSatisfy((e: unknown) => {
      return e instanceof ApprovalServiceError && !e.message.includes("secret detail") && e.code === "42501";
    });
  });

  it("rejects a malformed rpc payload instead of trusting it", async () => {
    const { c } = client(() => ({ data: { ...CREATE_OK, approval: { status: "weird" } } }));
    await expect(createApprovalRequest(c, createParams)).rejects.toBeInstanceOf(ApprovalServiceError);
  });
});

describe("parseCreateApprovalResult: used_before, the vend create's answer (mig 214)", () => {
  const parse = (over: Record<string, unknown>) => parseCreateApprovalResult("create_vend_approval_request", { ...CREATE_OK, ...over });

  it("used_before true and false pass through; an absent one (a database before 214) stays absent, never false", () => {
    expect(parse({ used_before: true }).usedBefore).toBe(true);
    expect(parse({ used_before: false }).usedBefore).toBe(false);
    expect(parse({})).not.toHaveProperty("usedBefore");
  });

  it.each([[null], ["true"], [1], [0], [{}], [[]]])("a used_before that is not a boolean (%j) is bad_payload", (bad) => {
    expect(() => parse({ used_before: bad })).toThrow(expect.objectContaining({ name: "ApprovalServiceError", code: "bad_payload" }));
  });
});

describe("consumeApproval: the consume contract (one atomic rpc, hash and conversation passed)", () => {
  it("passes id, hash and conversation and reports consumed once", async () => {
    const { c, calls } = client(() => ({ data: { consumed: true, reason: "ok" } }));
    const r = await consumeApproval(c, { id: APPROVAL_ID, hash: HASH, conversationId: CONVERSATION_ID });
    expect(calls[0]).toEqual({
      fn: "consume_approval",
      args: { p_id: APPROVAL_ID, p_hash: HASH, p_conversation: CONVERSATION_ID },
    });
    expect(r).toEqual({ consumed: true });
  });

  it("each rejection reason is surfaced and never reported as consumed", async () => {
    for (const reason of [
      "not_found",
      "hash_mismatch",
      "wrong_conversation",
      "expired",
      "decider_not_owner",
      "requester_not_member",
      "not_approved",
      "already_consumed",
    ]) {
      const { c } = client(() => ({ data: { consumed: false, reason } }));
      expect(await consumeApproval(c, { id: APPROVAL_ID, hash: HASH, conversationId: OTHER_CONVERSATION_ID })).toEqual({
        consumed: false,
        reason,
      });
    }
  });

  it("fails closed: an rpc error, a null payload or an unknown shape is a rejection, never a consume", async () => {
    const err = client(() => ({ error: { message: "boom" } }));
    expect(await consumeApproval(err.c, { id: APPROVAL_ID, hash: HASH, conversationId: CONVERSATION_ID })).toEqual({
      consumed: false,
      reason: "rpc_error",
    });
    for (const data of [null, undefined, {}, { consumed: "true" }, { consumed: 1 }, "ok", []]) {
      const { c } = client(() => ({ data }));
      const r = await consumeApproval(c, { id: APPROVAL_ID, hash: HASH, conversationId: CONVERSATION_ID });
      expect(r.consumed).toBe(false);
    }
  });

  it("refuses to call the rpc with a hash that is not 64 lowercase hex (never consume on a malformed bind)", async () => {
    const { c, calls } = client(() => ({ data: { consumed: true, reason: "ok" } }));
    expect(await consumeApproval(c, { id: APPROVAL_ID, hash: "short", conversationId: CONVERSATION_ID })).toEqual({
      consumed: false,
      reason: "bad_request",
    });
    expect(calls).toHaveLength(0);
  });
});

describe("submitApprovalRequest: re-proposal on an already approved row consumes at once (Guard 1 row 11)", () => {
  it("an approved live row is consumed immediately, with no card and no wait", async () => {
    const { c, calls } = client((fn) =>
      fn === "create_approval_request"
        ? { data: { ...CREATE_OK, approval: row({ status: "approved", decided_at: "2026-10-28T10:05:00.000Z" }), created: false, request_count: 2, notify: false } }
        : { data: { consumed: true, reason: "ok" } },
    );
    const r = await submitApprovalRequest(c, createParams);
    expect(r).toEqual({ kind: "released", approvalId: APPROVAL_ID, requestCount: 2 });
    expect(calls.map((x) => x.fn)).toEqual(["create_approval_request", "consume_approval"]);
    expect(calls[1].args).toEqual({ p_id: APPROVAL_ID, p_hash: HASH, p_conversation: CONVERSATION_ID });
  });

  it("an approved row whose consume is rejected is reported, never released", async () => {
    const { c } = client((fn) =>
      fn === "create_approval_request"
        ? { data: { ...CREATE_OK, approval: row({ status: "approved" }), created: false, request_count: 2, notify: false } }
        : { data: { consumed: false, reason: "expired" } },
    );
    expect(await submitApprovalRequest(c, createParams)).toEqual({ kind: "consume_rejected", approvalId: APPROVAL_ID, reason: "expired" });
  });

  it("a pending row goes to the wait loop and does NOT call consume", async () => {
    const { c, calls } = client(() => ({ data: CREATE_OK }));
    const r = await submitApprovalRequest(c, createParams);
    expect(r.kind).toBe("wait");
    expect(calls.map((x) => x.fn)).toEqual(["create_approval_request"]);
  });

  it("the wait result exposes notify and expiresAt from the create result (no table read needed downstream)", async () => {
    const { c } = client(() => ({ data: { ...CREATE_OK, notify: false, expires_at: "2026-10-30T00:00:00.000Z" } }));
    const r = await submitApprovalRequest(c, createParams);
    expect(r).toMatchObject({ kind: "wait", created: true, notify: false, expiresAt: "2026-10-30T00:00:00.000Z" });
  });

  it("a pending cap is a typed cap_reached outcome with its scope, nothing is created or consumed", async () => {
    for (const [code, scope] of [["AP429", "conversation"], ["AP430", "workspace"], ["AP432", "requester"]] as const) {
      const { c, calls } = client(() => ({ error: { message: "x", code } }));
      expect(await submitApprovalRequest(c, createParams)).toEqual({ kind: "cap_reached", scope });
      expect(calls.map((x) => x.fn)).toEqual(["create_approval_request"]);
    }
  });

  it("any other create failure still throws (the gate fails closed)", async () => {
    const { c } = client(() => ({ error: { message: "x", code: "42501" } }));
    await expect(submitApprovalRequest(c, createParams)).rejects.toBeInstanceOf(ApprovalServiceError);
  });

  it("any other live status is never treated as released", async () => {
    for (const status of ["rejected", "expired", "consumed"]) {
      const { c, calls } = client(() => ({ data: { ...CREATE_OK, approval: row({ status }), created: false, request_count: 3, notify: false } }));
      const r = await submitApprovalRequest(c, createParams);
      expect(r.kind).not.toBe("released");
      expect(calls.map((x) => x.fn)).not.toContain("consume_approval");
    }
  });
});

describe("get / list / sweep", () => {
  it("getApprovalStatus never exposes the action text or user ids, even if the payload carried them", async () => {
    const { c } = client(() => ({ data: row({ status: "approved", revoked_at: null }) }));
    const st = await getApprovalStatus(c, APPROVAL_ID);
    expect(st).toMatchObject({ id: APPROVAL_ID, status: "approved", revoked_at: null });
    for (const k of ["canonical_action", "requested_by_user_id", "decided_by", "revoked_by"]) expect(st).not.toHaveProperty(k);
  });

  it("getApprovalStatus returns null for an unknown id", async () => {
    const { c, calls } = client(() => ({ data: null }));
    expect(await getApprovalStatus(c, APPROVAL_ID)).toBeNull();
    expect(calls[0]).toEqual({ fn: "get_approval_status", args: { p_id: APPROVAL_ID } });
  });

  it("listLiveApprovals scopes by conversation", async () => {
    const { c, calls } = client(() => ({ data: [{ approval: row(), request_count: 1 }] }));
    const r = await listLiveApprovals(c, CONVERSATION_ID);
    expect(calls[0]).toEqual({ fn: "list_live_approvals", args: { p_conversation: CONVERSATION_ID } });
    expect(r[0].approval.id).toBe(APPROVAL_ID);
    expect(r[0].requestCount).toBe(1);
  });

  it("sweepApprovals maps the counts and per-row lists the cron needs", async () => {
    const { c, calls } = client(() => ({
      data: {
        expired: [{ id: APPROVAL_ID, workspace_id: WORKSPACE_ID, tool_name: "t", reason: "unanswered" }],
        flagged: [{ id: APPROVAL_ID, workspace_id: WORKSPACE_ID, tool_name: "t" }],
        scrubbed: 2,
      },
    }));
    const r = await sweepApprovals(c);
    expect(calls[0].fn).toBe("sweep_approvals");
    expect(r.expired[0]).toMatchObject({ id: APPROVAL_ID, workspaceId: WORKSPACE_ID, reason: "unanswered" });
    expect(r.flagged).toHaveLength(1);
    expect(r.scrubbed).toBe(2);
  });
});

describe("decideApproval (user-JWT client only; the actor is auth.uid() inside the rpc, never a parameter)", () => {
  it("sends only the id and the decision: no actor or user id can be supplied", async () => {
    const { c, calls } = client(() => ({ data: { outcome: "decided", approval: row({ status: "approved" }) } }));
    const r = await decideApproval(c, { id: APPROVAL_ID, decision: "approve" }, gate());
    expect(calls[0]).toEqual({ fn: "decide_approval", args: { p_id: APPROVAL_ID, p_decision: "approve" } });
    expect(r.outcome).toBe("decided");
  });

  it("rejects an unknown decision before calling the database (no 'approve all', no free text)", async () => {
    const { c, calls } = client(() => ({ data: {} }));
    for (const decision of ["approve_all", "APPROVE", "yes", "", "Approve"]) {
      await expect(decideApproval(c, { id: APPROVAL_ID, decision: decision as never }, gate())).rejects.toBeInstanceOf(ApprovalServiceError);
    }
    expect(calls).toHaveLength(0);
  });

  it("maps every outcome and keeps the not-authorised error distinct", async () => {
    for (const outcome of ["decided", "unchanged", "already_decided", "conflict", "revoked", "expired", "closed"]) {
      const { c } = client(() => ({ data: { outcome, approval: row() } }));
      expect((await decideApproval(c, { id: APPROVAL_ID, decision: "deny" }, gate())).outcome).toBe(outcome);
    }
    const { c } = client(() => ({ error: { message: "approval: not authorized", code: "42501" } }));
    await expect(decideApproval(c, { id: APPROVAL_ID, decision: "deny" }, gate())).rejects.toMatchObject({ code: "42501" });
  });

  it("an unknown outcome string is an error, never a silent success", async () => {
    const { c } = client(() => ({ data: { outcome: "approved_for_all", approval: row() } }));
    await expect(decideApproval(c, { id: APPROVAL_ID, decision: "approve" }, gate())).rejects.toBeInstanceOf(ApprovalServiceError);
  });
});

// #11637 PR-3a (mig 198, Guard 1, AC-A2): the shown action hash of a credential vend approve.
describe("decideApproval: the shown action hash (credential vend approve)", () => {
  const SHOWN = "b".repeat(64);

  it("sends p_shown_action_sha256 only when a hash is given; otherwise the args are exactly id and decision", async () => {
    const withHash = client(() => ({ data: { outcome: "decided", approval: row({ status: "approved" }) } }));
    await decideApproval(withHash.c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, gate());
    expect(withHash.calls[0]).toEqual({ fn: "decide_approval", args: { p_id: APPROVAL_ID, p_decision: "approve", p_shown_action_sha256: SHOWN } });
    for (const shownActionSha256 of [undefined, null]) {
      const plain = client(() => ({ data: { outcome: "decided", approval: row({ status: "approved" }) } }));
      await decideApproval(plain.c, { id: APPROVAL_ID, decision: "approve", shownActionSha256 }, gate());
      // An app rolled back ahead of a 198 down keeps calling the two-argument function.
      expect(plain.calls[0]).toEqual({ fn: "decide_approval", args: { p_id: APPROVAL_ID, p_decision: "approve" } });
    }
  });

  it("refuses a malformed shown hash before calling the database", async () => {
    const { c, calls } = client(() => ({ data: {} }));
    for (const bad of ["B".repeat(64), "b".repeat(63), "b".repeat(65), "", "g".repeat(64)]) {
      await expect(decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: bad }, gate())).rejects.toMatchObject({ code: "bad_shown_hash" });
    }
    expect(calls).toHaveLength(0);
  });

  it("AP409 (a vend approve without the matching hash) is its own error class, still an ApprovalServiceError", async () => {
    const { c } = client(() => ({ error: { message: "approval: approve the request that was shown", code: "AP409" } }));
    const err = await decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, gate()).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApprovalVendUnshownError);
    expect(err).toBeInstanceOf(ApprovalServiceError);
    expect(err).toMatchObject({ code: "AP409", fn: "decide_approval" });
  });

  it("'stale' is the server's answer to AP409, never an RPC outcome: a payload carrying it is bad_payload", async () => {
    const { c } = client(() => ({ data: { outcome: "stale", approval: row() } }));
    await expect(decideApproval(c, { id: APPROVAL_ID, decision: "approve" }, gate())).rejects.toMatchObject({ code: "bad_payload" });
  });
});

// #11637 PR-3b2 AC-B16 (CTO G10, R8, Phase 8 fork B): a vend approve while the broker is off is refused before the RPC.
describe("decideApproval: the broker gate on a credential vend approve (AC-B16)", () => {
  const SHOWN = "b".repeat(64);
  const ok = () => client(() => ({ data: { outcome: "decided", approval: row({ status: "approved", tool_name: CREDENTIAL_VEND_TOOL }) } }));

  it.each([
    [{ on: false, subreason: "off" }, false],
    [{ on: false, subreason: "read-failed" }, true],
    [{ on: false, subreason: "fell-back" }, true],
  ] as const)("flag %j: ApprovalBrokerOffError before the RPC (readFailed %s)", async (flag, readFailed) => {
    const { c, calls } = ok();
    const g = gate({ tool: CREDENTIAL_VEND_TOOL, flag });
    const err = await decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, g).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApprovalBrokerOffError);
    expect(err).toBeInstanceOf(ApprovalServiceError);
    expect(err).toMatchObject({ code: "broker_off", fn: "decide_approval", readFailed });
    expect(calls).toHaveLength(0);
    expect(g.readTarget).toHaveBeenCalledWith(APPROVAL_ID);
    expect(g.vendGate).toHaveBeenCalledWith(WORKSPACE_ID);
  });

  it("a gate that throws is a failed read: the same refusal, readFailed true", async () => {
    const { c, calls } = ok();
    const g = gate({ tool: CREDENTIAL_VEND_TOOL });
    g.vendGate.mockRejectedValueOnce(new Error("flagsmith down"));
    await expect(decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, g)).rejects.toMatchObject({ code: "broker_off", readFailed: true });
    expect(calls).toHaveLength(0);
  });

  it("flag on: the vend approve reaches the RPC with the shown hash", async () => {
    const { c, calls } = ok();
    const r = await decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, gate({ tool: CREDENTIAL_VEND_TOOL }));
    expect(calls).toEqual([{ fn: "decide_approval", args: { p_id: APPROVAL_ID, p_decision: "approve", p_shown_action_sha256: SHOWN } }]);
    expect(r.outcome).toBe("decided");
  });

  it("a non-vend approve (no shown hash) is unaffected: no pre-read, no flag read, the same two-argument RPC", async () => {
    const { c, calls } = ok();
    const g = gate({ tool: CREDENTIAL_VEND_TOOL, flag: { on: false, subreason: "off" } });
    await decideApproval(c, { id: APPROVAL_ID, decision: "approve" }, g);
    expect(g.readTarget).not.toHaveBeenCalled();
    expect(g.vendGate).not.toHaveBeenCalled();
    expect(calls).toEqual([{ fn: "decide_approval", args: { p_id: APPROVAL_ID, p_decision: "approve" } }]);
  });

  it("deny and revoke are never gated, even on a vend row with the flag off", async () => {
    for (const shownActionSha256 of [undefined, SHOWN]) {
      const { c, calls } = ok();
      const g = gate({ tool: CREDENTIAL_VEND_TOOL, flag: { on: false, subreason: "off" } });
      await decideApproval(c, { id: APPROVAL_ID, decision: "deny", shownActionSha256 }, g);
      expect(g.readTarget).not.toHaveBeenCalled();
      expect(g.vendGate).not.toHaveBeenCalled();
      expect(calls).toHaveLength(1);
    }
  });

  it("a hash-carrying approve on a tool-call row reads no flag and leaves the RPC to answer", async () => {
    const { c, calls } = ok();
    const g = gate();
    await decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, g);
    expect(g.vendGate).not.toHaveBeenCalled();
    expect(calls).toHaveLength(1);
  });

  it("not found keeps the RPC's own answer (42501 -> 404): a null pre-read gates nothing", async () => {
    const { c, calls } = client(() => ({ error: { message: "approval: not authorized", code: "42501" } }));
    const g = gate({ read: async () => null });
    await expect(decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, g)).rejects.toMatchObject({ code: "42501" });
    expect(g.vendGate).not.toHaveBeenCalled();
    expect(calls).toHaveLength(1);
  });

  it("a failed pre-read fails closed with its own code and no RPC", async () => {
    const { c, calls } = ok();
    const g = gate({ read: async () => Promise.reject(new Error("boom")) });
    const err = await decideApproval(c, { id: APPROVAL_ID, decision: "approve", shownActionSha256: SHOWN }, g).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApprovalServiceError);
    expect(err).not.toBeInstanceOf(ApprovalBrokerOffError);
    expect(err).toMatchObject({ code: "pre_read_failed" });
    expect(calls).toHaveLength(0);
  });

  it("'broker_off' is never an RPC outcome: a payload carrying it is bad_payload (R8)", async () => {
    const { c } = client(() => ({ data: { outcome: "broker_off", approval: row() } }));
    await expect(decideApproval(c, { id: APPROVAL_ID, decision: "approve" }, gate())).rejects.toMatchObject({ code: "bad_payload" });
  });
});
