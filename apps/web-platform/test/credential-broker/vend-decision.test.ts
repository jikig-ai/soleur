// #11637 (ADR-311 D4/D5, CLO A-3): the only allow is one consumed, action-bound approval. Synthesized ids only.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Set before the tables below are built: a row's hash needs the key.
const PEPPER = vi.hoisted(() => {
  const original = process.env.SENTRY_USERID_PEPPER;
  process.env.SENTRY_USERID_PEPPER = "test-pepper-synthesized";
  return { original };
});

import { canonicalizeVendAction, computeActionHash } from "@/server/approval/canonical";
import { ApprovalServiceError, type ApprovalRow, type ConsumeResult, type LiveApproval } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { BrokerFlag } from "@/server/credential-broker/flag";
import { VEND_REASONS, type VendBinding, type VendDeps, type VendRequest, decideVend } from "@/server/credential-broker/vend-decision";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const BINDING: VendBinding = { sessionId: id(1), workspaceId: id(2), conversationId: id(3), requesterUserId: id(4) };
const SHA = (c: string) => c.repeat(40);
const PUSH = {
  repository: "acme/widgets",
  updates: [{ ref: "refs/heads/feat", old: SHA("a"), new: SHA("b") }],
  capabilities: ["report-status"],
  push_options: [] as string[],
};
const REQUEST: VendRequest = { host: "github.com", method: "POST", kind: "git-push", fields: PUSH };
const REST: VendRequest = {
  host: "api.github.com",
  method: "POST",
  kind: "rest",
  fields: { method: "POST", repository: "acme/widgets", path: "/repos/acme/widgets/pulls", query: "", body_sha256: "c".repeat(64) },
};

const hashOf = (r: VendRequest, b = BINDING) =>
  computeActionHash({
    toolName: CREDENTIAL_VEND_TOOL,
    workspaceId: b.workspaceId,
    conversationId: b.conversationId,
    action: canonicalizeVendAction(r.kind, r.host, r.fields),
  });

const row = (over: Partial<ApprovalRow> = {}): ApprovalRow =>
  ({
    id: id(9),
    workspace_id: BINDING.workspaceId,
    conversation_id: BINDING.conversationId,
    requested_by_user_id: BINDING.requesterUserId,
    tool_name: CREDENTIAL_VEND_TOOL,
    action_sha256: hashOf(REQUEST),
    status: "approved",
    ...over,
  }) as ApprovalRow;

/** A fake store that models consume_approval's single atomic UPDATE: a row is spent once. */
function harness(rows: ApprovalRow[], flag: BrokerFlag = { on: true }) {
  const store = rows.map((r) => ({ ...r }));
  const deps = {
    readFlag: vi.fn<VendDeps["readFlag"]>(async () => flag),
    listLive: vi.fn<VendDeps["listLive"]>(async () => store.map((approval): LiveApproval => ({ approval: { ...approval }, requestCount: 1 }))),
    consume: vi.fn<VendDeps["consume"]>(async (p): Promise<ConsumeResult> => {
      const r = store.find((x) => x.id === p.id);
      if (!r) return { consumed: false, reason: "not_found" };
      if (r.action_sha256 !== p.hash) return { consumed: false, reason: "hash_mismatch" };
      if (r.conversation_id !== p.conversationId) return { consumed: false, reason: "wrong_conversation" };
      if (r.consumed_at) return { consumed: false, reason: "already_consumed" };
      r.consumed_at = "2026-01-01T00:00:00Z";
      return { consumed: true };
    }),
    audit: { vended: vi.fn<VendDeps["audit"]["vended"]>(), refused: vi.fn<VendDeps["audit"]["refused"]>() },
    randomId: vi.fn(() => id(77)),
  };
  return deps;
}

/** Every refusal emits exactly one audit refusal, never an allow line, and no approval read when `rpcs` is false. */
function expectRefused(d: ReturnType<typeof harness>, reason: string, opts: { rpcs: boolean }) {
  expect(d.audit.refused).toHaveBeenCalledTimes(1);
  expect(d.audit.refused.mock.calls[0]?.[0].reason).toBe(reason);
  expect(d.audit.vended).not.toHaveBeenCalled();
  if (!opts.rpcs) {
    expect(d.listLive).toHaveBeenCalledTimes(0);
    expect(d.consume).toHaveBeenCalledTimes(0);
  }
}

beforeEach(() => {
  process.env.SENTRY_USERID_PEPPER = "test-pepper-synthesized";
});
afterEach(() => {
  if (PEPPER.original === undefined) delete process.env.SENTRY_USERID_PEPPER;
  else process.env.SENTRY_USERID_PEPPER = PEPPER.original;
});

describe("A-3: with the flag not live-on, nothing is read and nothing is vended", () => {
  const FLAGS = ["off", "read-failed", "fell-back", "no-workspace"] as const;
  const STORES = { "no row": () => [], pending: () => [row({ status: "pending" })], "approved, matching": () => [row()] };
  const table = FLAGS.flatMap((f) => Object.keys(STORES).map((s) => [f, s] as [(typeof FLAGS)[number], keyof typeof STORES]));
  it("the table covers every flag arm against every store", () => {
    expect(table).toHaveLength(12);
  });
  it.each(table)("flag %s, store: %s", async (subreason, store) => {
    const d = harness(STORES[store](), { on: false, subreason });
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "flag-off", subreason });
    expectRefused(d, "flag-off", { rpcs: false });
    expect(d.readFlag).toHaveBeenCalledTimes(1);
    expect(d.readFlag).toHaveBeenCalledWith({ workspaceId: BINDING.workspaceId });
  });
  it("flag off is answered before the binding, host and kind are judged", async () => {
    const d = harness([], { on: false, subreason: "off" });
    const r = await decideVend(d, { ...BINDING, sessionId: "x" }, { host: "evil.test", method: "GET", kind: "graphql", fields: null });
    expect(r).toMatchObject({ reason: "flag-off" });
  });
  it("an odd flag answer is off", async () => {
    const d = harness([row()], { on: "yes", subreason: undefined } as unknown as BrokerFlag);
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toMatchObject({ allow: false, reason: "flag-off" });
    expectRefused(d, "flag-off", { rpcs: false });
  });
});

describe("the one allow", () => {
  it.each([
    ["git-push", REQUEST],
    ["rest", REST],
  ])("%s: one approved matching row is consumed once; a replay is refused", async (_n, req) => {
    const d = harness([row({ action_sha256: hashOf(req) })]);
    await expect(decideVend(d, BINDING, req)).resolves.toEqual({ allow: true, approvalId: id(9) });
    expect(d.consume).toHaveBeenCalledTimes(1);
    expect(d.consume).toHaveBeenCalledWith({ id: id(9), hash: hashOf(req), conversationId: BINDING.conversationId });
    expect(d.audit.vended).toHaveBeenCalledTimes(1);
    expect(d.audit.refused).not.toHaveBeenCalled();
    expect(d.audit.vended.mock.calls[0]?.[0]).toEqual({
      session: id(1), request_id: id(77), source: "decision", host: req.host, method: "POST", class: req.kind, approval_id: id(9),
    });
    await expect(decideVend(d, BINDING, req)).resolves.toMatchObject({ allow: false, reason: "consume-failed", subreason: "already_consumed" });
    expect(d.audit.vended).toHaveBeenCalledTimes(1);
  });
  it("two concurrent identical requests: exactly one allow", async () => {
    const d = harness([row()]);
    const r = await Promise.all([decideVend(d, BINDING, REQUEST), decideVend(d, BINDING, REQUEST)]);
    expect(r.filter((x) => x.allow)).toHaveLength(1);
  });
  it("a failed log line does not change a spent approval's answer, and a refusal's failed log line stays a refusal", async () => {
    const d = harness([row()]);
    d.audit.vended.mockImplementation(() => { throw new Error("sink down"); });
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: true, approvalId: id(9) });
    const e = harness([]);
    e.audit.refused.mockImplementation(() => { throw new Error("sink down"); });
    await expect(decideVend(e, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "internal" });
  });
});

describe("a row that is not this action's does not allow", () => {
  const mutations: [string, Partial<typeof PUSH>][] = [
    ["repository", { repository: "acme/other" }],
    ["ref", { updates: [{ ref: "refs/heads/main", old: SHA("a"), new: SHA("b") }] }],
    ["old", { updates: [{ ref: "refs/heads/feat", old: SHA("d"), new: SHA("b") }] }],
    ["new", { updates: [{ ref: "refs/heads/feat", old: SHA("a"), new: SHA("d") }] }],
    ["an added ref", { updates: [...PUSH.updates, { ref: "refs/heads/x", old: SHA("a"), new: SHA("b") }] }],
    ["capabilities", { capabilities: [] }],
    ["push_options", { push_options: ["ci.skip"] }],
  ];
  it.each(mutations)("%s changed after approval: no-approval", async (_n, over) => {
    const d = harness([row()]);
    await expect(decideVend(d, BINDING, { ...REQUEST, fields: { ...PUSH, ...over } })).resolves.toEqual({ allow: false, reason: "no-approval" });
    expectRefused(d, "no-approval", { rpcs: true });
    expect(d.consume).not.toHaveBeenCalled();
  });
  it("another host with the same fields: no-approval", async () => {
    const d = harness([row()]);
    await expect(decideVend(d, BINDING, { ...REQUEST, host: "codeload.github.com" })).resolves.toMatchObject({ reason: "no-approval" });
  });
  it.each([
    ["no row", []],
    ["another workspace", [row({ workspace_id: id(50) })]],
    ["another conversation", [row({ conversation_id: id(51) })]],
    ["another requester", [row({ requested_by_user_id: id(52) })]],
    ["no requester", [row({ requested_by_user_id: null })]],
    ["another tool with this hash", [row({ tool_name: "mcp__soleur_platform__github_push_branch" })]],
    ["rejected", [row({ status: "rejected" })]],
    ["expired", [row({ status: "expired" })]],
    ["already consumed", [row({ status: "consumed" })]],
  ] as [string, ApprovalRow[]][])("%s: no-approval, zero consumes", async (_n, rows) => {
    const d = harness(rows);
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "no-approval" });
    expectRefused(d, "no-approval", { rpcs: true });
    expect(d.consume).not.toHaveBeenCalled();
  });
  it("more than one match: ambiguous-approval, zero consumes", async () => {
    const d = harness([row(), row({ id: id(10) })]);
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "ambiguous-approval" });
    expect(d.consume).not.toHaveBeenCalled();
  });
  it("pending: carries the approval id; the audit line carries the id and the hash, the decision no hash", async () => {
    const d = harness([row({ status: "pending" })]);
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "pending", approvalId: id(9) });
    expect(d.audit.refused.mock.calls[0]?.[0]).toMatchObject({ approval_id: id(9), action_sha256: hashOf(REQUEST) });
    expect(d.consume).not.toHaveBeenCalled();
  });
});

describe("refused before any approval read", () => {
  it.each([
    ["sessionId", { sessionId: "" }],
    ["workspaceId", { workspaceId: "not-a-uuid" }],
    ["conversationId", { conversationId: undefined }],
    ["requesterUserId", { requesterUserId: null }],
  ])("binding %s invalid", async (_n, over) => {
    const d = harness([row()]);
    await expect(decideVend(d, { ...BINDING, ...over } as VendBinding, REQUEST)).resolves.toEqual({ allow: false, reason: "binding-invalid" });
    expectRefused(d, "binding-invalid", { rpcs: false });
  });
  it.each([
    ["not-allowlisted", { host: "gist.github.com" }],
    ["not-allowlisted", { host: "GITHUB.COM" }],
    ["graphql-refused", { kind: "graphql" }],
    ["read-not-supported", { kind: "read" }],
    ["unclassified", { kind: "unknown" }],
    ["unclassified", { kind: "constructor" }],
    ["invalid-action", { fields: { ...PUSH, body: "x" } }],
    ["invalid-action", { fields: null }],
    ["invalid-action", { kind: "rest", fields: { ...(REST.fields as object), method: "GET" } }],
  ])("%s: %j", async (reason, over) => {
    const d = harness([row()]);
    await expect(decideVend(d, BINDING, { ...REQUEST, ...over } as VendRequest)).resolves.toEqual({ allow: false, reason });
    expectRefused(d, reason, { rpcs: false });
  });
  it("no hash key: approval-unavailable/key-unavailable", async () => {
    const d = harness([]);
    delete process.env.SENTRY_USERID_PEPPER;
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "approval-unavailable", subreason: "key-unavailable" });
    expectRefused(d, "approval-unavailable", { rpcs: false });
  });
});

describe("failures refuse, with no error text", () => {
  const CANARY = "canary-path-/repos/acme?token=x";
  it("the list RPC throws", async () => {
    const d = harness([row()]);
    d.listLive.mockRejectedValue(new ApprovalServiceError("list_live_approvals", "57014"));
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "approval-unavailable", subreason: "list-failed" });
    expect(d.consume).not.toHaveBeenCalled();
  });
  it.each(["not_found", "hash_mismatch", "wrong_conversation", "expired", "decider_not_owner", "requester_not_member", "not_approved", "already_consumed", "rpc_error", "bad_request"])(
    "consume says %s: consume-failed with that subreason",
    async (reason) => {
      const d = harness([row()]);
      d.consume.mockResolvedValue({ consumed: false, reason });
      await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "consume-failed", subreason: reason, approvalId: id(9) });
    },
  );
  it.each([
    [{ consumed: false, reason: CANARY }, "unknown"],
    [{ consumed: "true" }, "unknown"],
    [{ consumed: 1 }, "unknown"],
    [{}, "unknown"],
  ])("consume answers %j: refused, never an allow", async (answer, subreason) => {
    const d = harness([row()]);
    d.consume.mockResolvedValue(answer as unknown as ConsumeResult);
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toMatchObject({ allow: false, reason: "consume-failed", subreason });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain(CANARY);
  });
  it.each([
    ["the flag read throws", (d: ReturnType<typeof harness>) => d.readFlag.mockRejectedValue(new Error(CANARY))],
    ["consume throws", (d: ReturnType<typeof harness>) => d.consume.mockRejectedValue(new Error(CANARY))],
    ["the id source throws", (d: ReturnType<typeof harness>) => d.randomId.mockImplementation(() => { throw new Error(CANARY); })],
    ["the list holds a null row", (d: ReturnType<typeof harness>) => d.listLive.mockResolvedValue([{ approval: null, requestCount: 1 }] as unknown as LiveApproval[])],
  ])("%s: internal", async (_n, arm) => {
    const d = harness([row()]);
    arm(d);
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: false, reason: "internal" });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
  });
  it("a null request or binding refuses internal", async () => {
    await expect(decideVend(harness([]), null as unknown as VendBinding, REQUEST)).resolves.toEqual({ allow: false, reason: "internal" });
    await expect(decideVend(harness([]), BINDING, null as unknown as VendRequest)).resolves.toEqual({ allow: false, reason: "internal" });
  });
});

describe("shape", () => {
  it("the reason set is closed, and `expired` is a consume-failed subreason only", () => {
    expect(VEND_REASONS).toHaveLength(13);
    expect(VEND_REASONS).not.toContain("expired");
  });
  it("no request field can reach the audit: only ids, the host, the method and the class", async () => {
    const d = harness([]);
    await decideVend(d, BINDING, REST);
    expect(Object.keys(d.audit.refused.mock.calls[0]?.[0] ?? {}).sort()).toEqual(["class", "host", "method", "reason", "request_id", "session", "source"]);
    await decideVend(d, BINDING, { ...REST, method: "/secret/path", kind: "canary" as never });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toMatch(/acme|pulls|secret|canary/);
  });
});
