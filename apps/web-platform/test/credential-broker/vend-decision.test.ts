// #11637 (ADR-311 D4/D5, CLO A-3): the only allow is one consumed, action-bound approval. Synthesized ids only.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Set before the tables below are built: a row's hash needs the key.
const PEPPER = vi.hoisted(() => {
  const original = process.env.SENTRY_USERID_PEPPER;
  process.env.SENTRY_USERID_PEPPER = "test-pepper-synthesized";
  return { original };
});

import { canonicalizeVendAction, computeActionHashWithKey } from "@/server/approval/canonical";
import { computeActionHash, deriveApprovalHashKey } from "@/server/approval/hash-key";
import { ApprovalServiceError, type ApprovalRow, type ConsumeResult, type LiveApproval } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { BrokerFlag } from "@/server/credential-broker/flag";
import { safeVendFields, VEND_CONSUME_SUBREASONS, VEND_REASONS, VEND_RPC_CODES, type VendReason } from "@/server/credential-broker/vend-audit-keys";
import { type VendBinding, type VendDeps, type VendRequest, decideVend, isValidVendBinding } from "@/server/credential-broker/vend-decision";
import {
  VEND_BODY_CAP_BYTES,
  VEND_CONSUME_DEADLINE_MS,
  VEND_CONSUME_MIN_WINDOW_MS,
  VEND_FLAG_READ_DEADLINE_MS,
  VEND_LIST_DEADLINE_MS,
  VEND_REVOCATION_BUDGET_MS,
  VEND_WEB_READ_DEADLINE_MS,
} from "@/server/credential-broker/vend-limits";
import { vendAgentText } from "@/server/credential-broker/vend-agent-text";
import { restVend } from "../helpers/vend-rest-fixture";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const BINDING: VendBinding = { sessionId: id(1), workspaceId: id(2), conversationId: id(3), requesterUserId: id(4) };
const SHA = (c: string) => c.repeat(40);
const PUSH = {
  repository: "acme/widgets",
  updates: [{ ref: "refs/heads/feat", old: SHA("a"), new: SHA("b"), fast_forward: "yes" }],
  capabilities: ["report-status"],
  push_options: [] as string[],
};
const REQUEST: VendRequest = { host: "github.com", method: "POST", kind: "git-push", fields: PUSH };
const REST: VendRequest = {
  host: "api.github.com",
  method: "POST",
  kind: "rest",
  fields: { ...restVend({ endpoint: "pull-request", repository: "acme/widgets" }).fields },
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
    // Read at call time, like the dispatcher's key: the PR-3a tests that unset the pepper still see key-unavailable (F76).
    actionHashKey: vi.fn<VendDeps["actionHashKey"]>(() => deriveApprovalHashKey()),
  };
  return deps;
}

/**
 * Decides, and asserts the refusal AND its audit: exactly one audit refusal carrying the same reason, subreason and ids as the
 * decision, never an allow line, `consumes` spend attempts, and no approval read when `rpcs` is false.
 */
async function expectRefused(
  d: ReturnType<typeof harness>,
  binding: VendBinding,
  request: VendRequest,
  want: { reason: VendReason; subreason?: string; approvalId?: string },
  opts: { rpcs?: boolean; consumes?: number } = {},
) {
  await expect(decideVend(d, binding, request)).resolves.toEqual({ allow: false, ...want });
  expect(d.audit.refused).toHaveBeenCalledTimes(1);
  const a = d.audit.refused.mock.calls[0]?.[0];
  expect([a?.reason, a?.subreason, a?.approval_id]).toEqual([want.reason, want.subreason, want.approvalId]);
  expect(Boolean(a?.action_sha256)).toBe(want.approvalId !== undefined);
  // What the decision emits survives the validator unchanged (the hash is cut): no reason or subreason is logged as `unknown`.
  expect(safeVendFields(a)).toEqual({ ...a, ...(a?.action_sha256 ? { action_sha256: a.action_sha256.slice(0, 12) } : {}) });
  expect(d.audit.vended).not.toHaveBeenCalled();
  expect(d.consume).toHaveBeenCalledTimes(opts.consumes ?? 0);
  if (opts.rpcs !== true) expect(d.listLive).not.toHaveBeenCalled();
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
    await expectRefused(d, BINDING, REQUEST, { reason: "flag-off", subreason });
    expect(d.readFlag).toHaveBeenCalledTimes(1);
    expect(d.readFlag).toHaveBeenCalledWith({ workspaceId: BINDING.workspaceId });
  });
  it("flag off is answered before the binding, host and kind are judged", async () => {
    const d = harness([], { on: false, subreason: "off" });
    const token = `ghs_${"a".repeat(36)}`;
    await expectRefused(d, { ...BINDING, sessionId: token }, { host: "evil.test", method: token, kind: "graphql", fields: null }, { reason: "flag-off", subreason: "off" });
    // A credential-shaped session is never emitted, on the one path that reports before the binding is judged (CLO L10).
    expect(d.audit.refused.mock.calls[0]?.[0]).toEqual({ request_id: id(77), source: "decision", host: "other", method: "other", class: "graphql", reason: "flag-off", subreason: "off" });
  });
  it("an odd flag answer is off", async () => {
    const d = harness([row()], { on: "yes", subreason: undefined } as unknown as BrokerFlag);
    await expectRefused(d, BINDING, REQUEST, { reason: "flag-off" });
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
    expect(d.consume.mock.calls).toHaveLength(1);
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
    const e = harness([row()]);
    e.audit.refused.mockImplementation(() => { throw new Error("sink down"); });
    e.consume.mockResolvedValue({ consumed: false, reason: "expired" });
    await expectRefused(e, BINDING, REQUEST, { reason: "consume-failed", subreason: "expired", approvalId: id(9) }, { rpcs: true, consumes: 1 });
  });
});

describe("a row that is not this action's does not allow", () => {
  const mutations: [string, Partial<typeof PUSH>][] = [
    ["repository", { repository: "acme/other" }],
    ["ref", { updates: [{ ref: "refs/heads/main", old: SHA("a"), new: SHA("b"), fast_forward: "yes" }] }],
    ["old", { updates: [{ ref: "refs/heads/feat", old: SHA("d"), new: SHA("b"), fast_forward: "yes" }] }],
    ["new", { updates: [{ ref: "refs/heads/feat", old: SHA("a"), new: SHA("d"), fast_forward: "yes" }] }],
    ["an added ref", { updates: [...PUSH.updates, { ref: "refs/heads/x", old: SHA("a"), new: SHA("b"), fast_forward: "yes" }] }],
    ["capabilities", { capabilities: [] }],
    ["push_options", { push_options: ["ci.skip"] }],
    ["fast_forward (CTO F51)", { updates: [{ ref: "refs/heads/feat", old: SHA("a"), new: SHA("b"), fast_forward: "no" }] }],
  ];
  it.each(mutations)("%s changed after approval: no-approval", async (_n, over) => {
    await expectRefused(harness([row()]), BINDING, { ...REQUEST, fields: { ...PUSH, ...over } }, { reason: "no-approval" }, { rpcs: true });
  });
  it("another host with the same fields is invalid-action: REST is api.github.com only (CTO F52), and no push on a host GitHub never takes one", async () => {
    await expectRefused(harness([row({ action_sha256: hashOf(REST) })]), BINDING, { ...REST, host: "uploads.github.com" }, { reason: "invalid-action" });
    await expectRefused(harness([row()]), BINDING, { ...REQUEST, host: "codeload.github.com" }, { reason: "invalid-action" });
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
    await expectRefused(harness(rows), BINDING, REQUEST, { reason: "no-approval" }, { rpcs: true });
  });
  it("more than one match: ambiguous-approval, zero consumes", async () => {
    await expectRefused(harness([row(), row({ id: id(10) })]), BINDING, REQUEST, { reason: "ambiguous-approval" }, { rpcs: true });
  });
  it("pending: carries the approval id; the audit line carries the id and the hash, the decision no hash", async () => {
    const d = harness([row({ status: "pending" })]);
    await expectRefused(d, BINDING, REQUEST, { reason: "pending", approvalId: id(9) }, { rpcs: true });
    expect(d.audit.refused.mock.calls[0]?.[0]).toMatchObject({ approval_id: id(9), action_sha256: hashOf(REQUEST) });
  });
});

describe("refused before any approval read", () => {
  it.each([
    ["sessionId", { sessionId: "" }],
    ["workspaceId", { workspaceId: "not-a-uuid" }],
    ["conversationId", { conversationId: undefined }],
    ["requesterUserId", { requesterUserId: null }],
  ])("binding %s invalid", async (_n, over) => {
    await expectRefused(harness([row()]), { ...BINDING, ...over } as VendBinding, REQUEST, { reason: "binding-invalid" });
  });
  it("a binding id is matched whole", async () => {
    await expectRefused(harness([row()]), { ...BINDING, sessionId: `${id(1)}x` }, REQUEST, { reason: "binding-invalid" });
  });
  it("isValidVendBinding is the one binding check (the interceptor imports it, review #13848 pattern F-p7): four whole UUIDs", () => {
    expect(isValidVendBinding(BINDING)).toBe(true);
    for (const over of [{ sessionId: "" }, { workspaceId: "not-a-uuid" }, { conversationId: undefined }, { requesterUserId: null }, { sessionId: `${id(1)}x` }]) {
      expect(isValidVendBinding({ ...BINDING, ...over } as unknown as VendBinding), JSON.stringify(over)).toBe(false);
    }
  });
  it.each([
    ["flag before binding", { sessionId: "x" }, {}, "flag-off"],
    ["binding before host", { sessionId: "x" }, { host: "evil.test" }, "binding-invalid"],
    ["binding before kind", { sessionId: "x" }, { kind: "graphql" }, "binding-invalid"],
    ["host before kind", {}, { host: "evil.test", kind: "graphql" }, "not-allowlisted"],
    ["kind before action", {}, { kind: "read", fields: null }, "read-not-supported"],
  ] as const)("the order is fixed (F3): %s", async (_n, b, r, reason) => {
    const off = reason === "flag-off";
    const d = harness([row()], off ? { on: false, subreason: "off" } : { on: true });
    await expectRefused(d, { ...BINDING, ...b }, { ...REQUEST, ...r } as VendRequest, { reason, ...(off ? { subreason: "off" } : {}) });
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
    ["invalid-action", { ...REST, fields: { ...(REST.fields as object), method: "GET" } }],
    ["invalid-action", { ...REST, fields: { ...(REST.fields as object), path: "/repos/evil/other/pulls" } }],
    ["invalid-action", { ...REST, fields: { ...(REST.fields as object), query: "_method=DELETE" } }],
    ["invalid-action", { ...REST, fields: { ...(REST.fields as object), query: "a=1&_method=DELETE" } }],
    ["invalid-action", { ...REST, fields: { ...(REST.fields as object), query: "a=1;%5fmethod=DELETE" } }],
  ] as [VendReason, object][])("%s: %j", async (reason, over) => {
    await expectRefused(harness([row(), row({ id: id(10), action_sha256: hashOf(REST) })]), BINDING, { ...REQUEST, ...over } as VendRequest, { reason });
  });
  it.each([{ ...REST, method: "DELETE" }, { ...REST, method: "post" }, { method: "GET" }] as object[])(
    "invalid-action/method-mismatch: %j (CLO L10: an approval of a POST is not spent on a DELETE)",
    async (over) => {
      await expectRefused(harness([row(), row({ id: id(10), action_sha256: hashOf(REST) })]), BINDING, { ...REQUEST, ...over } as VendRequest, { reason: "invalid-action", subreason: "method-mismatch" });
    },
  );
  it("no hash key: approval-unavailable/key-unavailable", async () => {
    const d = harness([]);
    delete process.env.SENTRY_USERID_PEPPER;
    await expectRefused(d, BINDING, REQUEST, { reason: "approval-unavailable", subreason: "key-unavailable" });
  });
});

describe("the injected action-hash key (F76, F82)", () => {
  const KEY = Buffer.alloc(32, 0x5a); // synthesized, not derived from any pepper
  const keyedHash = (r: VendRequest) =>
    computeActionHashWithKey(
      { toolName: CREDENTIAL_VEND_TOOL, workspaceId: BINDING.workspaceId, conversationId: BINDING.conversationId, action: canonicalizeVendAction(r.kind, r.host, r.fields) },
      KEY,
    );

  it("hashes with the key the dep returns, not the environment's: allows with the pepper unset", async () => {
    const d = harness([row({ action_sha256: keyedHash(REQUEST) })]);
    d.actionHashKey.mockReturnValue(KEY);
    delete process.env.SENTRY_USERID_PEPPER;
    await expect(decideVend(d, BINDING, REQUEST)).resolves.toEqual({ allow: true, approvalId: id(9) });
    expect(d.actionHashKey).toHaveBeenCalledTimes(1);
  });

  it("a row hashed under the environment's key does not match a different injected key", async () => {
    const d = harness([row()]);
    d.actionHashKey.mockReturnValue(KEY);
    await expectRefused(d, BINDING, REQUEST, { reason: "no-approval" }, { rpcs: true });
  });

  it.each([
    ["throws an Error carrying a canary", () => { throw new Error("canary-key-/repos/acme?token=x"); }],
    ["throws a non-Error", () => { throw "canary-key"; }],
    ["returns a 31-byte key", () => Buffer.alloc(31, 1)],
    ["returns a 33-byte key", () => Buffer.alloc(33, 1)],
    ["returns no key", () => undefined as unknown as Buffer],
  ])("the key dep %s: approval-unavailable/key-unavailable, nothing read", async (_n, impl) => {
    const d = harness([row()]);
    d.actionHashKey.mockImplementation(impl);
    await expectRefused(d, BINDING, REQUEST, { reason: "approval-unavailable", subreason: "key-unavailable" });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
  });

  it("the key is not read when the flag is off or the action is invalid", async () => {
    const off = harness([row()], { on: false, subreason: "off" } as BrokerFlag);
    await decideVend(off, BINDING, REQUEST);
    expect(off.actionHashKey).not.toHaveBeenCalled();
    const bad = harness([row()]);
    bad.actionHashKey.mockImplementation(() => {
      throw new Error("x");
    });
    await expectRefused(bad, BINDING, { ...REQUEST, fields: { ...PUSH, repository: "" } }, { reason: "invalid-action" });
  });
});

describe("failures refuse, with no error text", () => {
  const CANARY = "canary-path-/repos/acme?token=x";
  it.each([
    ["57014", "list-failed:57014"],
    ["bad_payload", "list-failed:bad_payload"],
    ["XX000", "list-failed"],
    [CANARY, "list-failed"],
    [undefined, "list-failed"],
  ])("the list RPC throws with code %j: %s", async (code, subreason) => {
    const d = harness([row()]);
    d.listLive.mockRejectedValue(new ApprovalServiceError("list_live_approvals", code));
    await expectRefused(d, BINDING, REQUEST, { reason: "approval-unavailable", subreason }, { rpcs: true });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
  });
  it.each([
    ["a foreign error", (d: ReturnType<typeof harness>) => d.listLive.mockRejectedValue(Object.assign(new Error(CANARY), { code: "57014" }))],
    ["a null row", (d: ReturnType<typeof harness>) => d.listLive.mockResolvedValue([{ approval: null, requestCount: 1 }] as unknown as LiveApproval[])],
    ["no array", (d: ReturnType<typeof harness>) => d.listLive.mockResolvedValue(null as unknown as LiveApproval[])],
  ])("the list gives %s: list-failed", async (_n, arm) => {
    const d = harness([row()]);
    arm(d);
    await expectRefused(d, BINDING, REQUEST, { reason: "approval-unavailable", subreason: "list-failed" }, { rpcs: true });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
  });
  it.each([...VEND_CONSUME_SUBREASONS])("consume says %s: consume-failed with that subreason, one spend attempt", async (reason) => {
    const d = harness([row()]);
    d.consume.mockResolvedValue({ consumed: false, reason });
    await expectRefused(d, BINDING, REQUEST, { reason: "consume-failed", subreason: reason, approvalId: id(9) }, { rpcs: true, consumes: 1 });
  });
  it.each([
    ["40001", "rpc_error:40001"],
    ["PGRST202", "rpc_error:PGRST202"],
    ["TypeError", "rpc_error"],
    [CANARY, "rpc_error"],
  ])("consume says rpc_error with code %j: %s", async (code, subreason) => {
    const d = harness([row()]);
    d.consume.mockResolvedValue({ consumed: false, reason: "rpc_error", code });
    await expectRefused(d, BINDING, REQUEST, { reason: "consume-failed", subreason, approvalId: id(9) }, { rpcs: true, consumes: 1 });
  });
  it.each([
    [{ consumed: false, reason: CANARY }],
    [{ consumed: false, reason: "expired:57014" }],
    [{ consumed: "true" }],
    [{ consumed: 1 }],
    [{}],
    [null],
  ])("consume answers %j: refused as unknown, never an allow", async (answer) => {
    const d = harness([row()]);
    d.consume.mockResolvedValue(answer as unknown as ConsumeResult);
    await expectRefused(d, BINDING, REQUEST, { reason: "consume-failed", subreason: "unknown", approvalId: id(9) }, { rpcs: true, consumes: 1 });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
  });
  it("consume throws: consume-failed/rpc_error with the ids, and it is not tried again", async () => {
    const d = harness([row()]);
    d.consume.mockRejectedValue(new Error(CANARY));
    await expectRefused(d, BINDING, REQUEST, { reason: "consume-failed", subreason: "rpc_error", approvalId: id(9) }, { rpcs: true, consumes: 1 });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
  });
  it("the flag read throws: flag-off/read-failed (resolution failure means off)", async () => {
    const d = harness([row()]);
    d.readFlag.mockRejectedValue(new Error(CANARY));
    await expectRefused(d, BINDING, REQUEST, { reason: "flag-off", subreason: "read-failed" });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
  });
  it("the id source throws, or an argument is null: internal", async () => {
    const d = harness([row()]);
    d.randomId.mockImplementation(() => { throw new Error(CANARY); });
    await expectRefused(d, BINDING, REQUEST, { reason: "internal" });
    // What was already known still reaches the line.
    expect(Object.keys(d.audit.refused.mock.calls[0]?.[0] ?? {}).sort()).toEqual(["class", "host", "method", "reason", "session", "source"]);
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toContain("canary");
    await expectRefused(harness([row()]), null as unknown as VendBinding, REQUEST, { reason: "internal" });
    await expectRefused(harness([row()]), BINDING, null as unknown as VendRequest, { reason: "internal" });
  });
});

describe("the arguments are read once, at entry", () => {
  it("a binding and a request mutated while the flag is read do not change what is decided", async () => {
    const d = harness([row()]);
    const b = { ...BINDING };
    const r = { ...REQUEST };
    d.readFlag.mockImplementation(async () => {
      Object.assign(b, { workspaceId: id(50), conversationId: id(51), requesterUserId: id(52) });
      Object.assign(r, { host: "evil.test", method: "DELETE", kind: "graphql", fields: null });
      return { on: true };
    });
    await expect(decideVend(d, b, r)).resolves.toEqual({ allow: true, approvalId: id(9) });
    expect(d.listLive).toHaveBeenCalledWith(BINDING.conversationId);
    expect(d.consume).toHaveBeenCalledWith({ id: id(9), hash: hashOf(REQUEST), conversationId: BINDING.conversationId });
  });
});

describe("shape", () => {
  it("the reason, consume-subreason and RPC-code sets are closed (PR-3a widening: AC-A20, AC-A26)", () => {
    expect(VEND_REASONS).toHaveLength(18); // PR-3b1 (F79): + session-restart-required; PR-3b2 (F34): + chain-dead
    // CTO F57: `expired` and `denied` are no reason (no producer answers them); `expired` stays a consume-failed subreason
    // (the approval expired before use), and AP431 is denied-recently, not a fault code.
    expect(VEND_REASONS).not.toContain("expired");
    expect(VEND_REASONS).not.toContain("denied");
    expect(VEND_CONSUME_SUBREASONS).toContain("expired");
    expect(VEND_CONSUME_SUBREASONS).toHaveLength(11);
    expect(VEND_RPC_CODES).toHaveLength(18);
    expect(VEND_RPC_CODES).not.toContain("AP431");
    // The literal 18 (plan item 9): a code swapped for another keeps the length, so the list itself is pinned.
    expect([...VEND_RPC_CODES]).toEqual([
      "57014", "57P01", "57P03", "08006", "42501", "42883", "40001", "40P01", "53300", "55P03",
      "PGRST000", "PGRST001", "PGRST002", "PGRST003", "PGRST202", "PGRST301", "PGRST303", "bad_payload",
    ]);
  });
  it("no request field can reach the audit: only ids, the host, the method and the class", async () => {
    const d = harness([]);
    await decideVend(d, BINDING, REST);
    expect(Object.keys(d.audit.refused.mock.calls[0]?.[0] ?? {}).sort()).toEqual(["class", "host", "method", "reason", "request_id", "session", "source"]);
    await decideVend(d, BINDING, { ...REST, method: "/secret/path", kind: "canary" as never });
    expect(JSON.stringify(d.audit.refused.mock.calls)).not.toMatch(/acme|pulls|secret|canary/);
  });
});

// #11637 PR-3a task 5.1 (AC-A9, P7): a hung approval RPC never holds the hook open. Each RPC has its own deadline; past it the
// decision refuses `approval-unavailable` (the agent retries once), with a subreason that says which RPC hung.
describe("RPC deadlines (AC-A9)", () => {
  afterEach(() => {
    vi.useRealTimers();
  });
  const hang = <T,>() => new Promise<T>(() => {});

  it("a list RPC that never answers refuses approval-unavailable/list-timeout at the deadline, and never consumes", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    d.listLive.mockImplementation(() => hang());
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_LIST_DEADLINE_MS - 1);
    expect(d.audit.refused).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(1);
    await expect(p).resolves.toEqual({ allow: false, reason: "approval-unavailable", subreason: "list-timeout" });
    expect(d.consume).not.toHaveBeenCalled();
    expect(safeVendFields(d.audit.refused.mock.calls[0]?.[0]).subreason).toBe("list-timeout");
  });

  it("a consume RPC that never answers refuses approval-unavailable/consume-timeout at its deadline, naming the row", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    d.consume.mockImplementation(() => hang());
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_CONSUME_DEADLINE_MS);
    await expect(p).resolves.toEqual({ allow: false, reason: "approval-unavailable", subreason: "consume-timeout", approvalId: id(9) });
    expect(d.audit.vended).not.toHaveBeenCalled();
    expect(safeVendFields(d.audit.refused.mock.calls[0]?.[0]).subreason).toBe("consume-timeout");
  });

  it("must-pass: an RPC that answers just inside its deadline still decides normally", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    const realList = d.listLive.getMockImplementation()!;
    d.listLive.mockImplementation((c) => new Promise((r) => setTimeout(() => r(realList(c)), VEND_LIST_DEADLINE_MS - 5)));
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_LIST_DEADLINE_MS);
    await expect(p).resolves.toEqual({ allow: true, approvalId: id(9) });
  });

  // CTO 2026-12-11 (AC-B4, Phase 10): the injector sets no deadline on the transform call and git has none, so the core's own
  // deadline on the flag re-read is the only bound on how long the agent's git waits silently (30 s measured before this).
  it("a flag read that never answers refuses flag-off/read-failed at VEND_FLAG_READ_DEADLINE_MS, not before, and reads no approval", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    d.readFlag.mockImplementation(() => hang());
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_FLAG_READ_DEADLINE_MS - 1);
    expect(d.audit.refused).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(1);
    await expect(p).resolves.toEqual({ allow: false, reason: "flag-off", subreason: "read-failed" });
    expect(d.listLive).not.toHaveBeenCalled();
    expect(vi.getTimerCount()).toBe(0);
  });

  it("a flag answer that arrives after the deadline vends nothing and leaves no timer", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    d.readFlag.mockImplementation(() => new Promise((r) => setTimeout(() => r({ on: true }), VEND_FLAG_READ_DEADLINE_MS + 10)));
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_FLAG_READ_DEADLINE_MS + 20);
    await expect(p).resolves.toEqual({ allow: false, reason: "flag-off", subreason: "read-failed" });
    expect(d.consume).not.toHaveBeenCalled();
    expect(d.audit.vended).not.toHaveBeenCalled();
    expect(vi.getTimerCount()).toBe(0);
  });

  it("the flag and web-access read deadlines are 5 s (raising either past 5 s is RED)", () => {
    expect(VEND_FLAG_READ_DEADLINE_MS).toBe(5_000);
    expect(VEND_WEB_READ_DEADLINE_MS).toBe(5_000);
  });

  it("the deadlines are positive and bounded, and the body cap is the 3 MiB the agent text names", () => {
    for (const ms of [VEND_LIST_DEADLINE_MS, VEND_CONSUME_DEADLINE_MS]) {
      expect(ms).toBeGreaterThan(0);
      expect(ms).toBeLessThanOrEqual(5_000);
    }
    expect(VEND_BODY_CAP_BYTES).toBe(3 * 1024 * 1024);
    expect(vendAgentText("body-too-large", {})).toContain("3 MiB");
  });
});

// Guard 7 (CTO 2026-12-11): the decision runs under one revocation budget. The interceptor passes the deadline its gate started;
// a caller that passes none gets one started at this flag read, so any future caller is bounded too.
describe("the revocation budget (Guard 7)", () => {
  afterEach(() => {
    vi.useRealTimers();
  });
  const after = <T,>(ms: number, v: T) => () => new Promise<T>((r) => setTimeout(() => r(v), ms));

  it("with no deadline given, the budget starts at the flag read: list and consume share what is left of it", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    const realList = d.listLive.getMockImplementation()!;
    d.readFlag.mockImplementation(after(2_000, { on: true as const }));
    d.listLive.mockImplementation((c) => new Promise((r) => setTimeout(() => r(realList(c)), 1_000)));
    d.consume.mockImplementation(after(1_600, { consumed: true as const }));
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_REVOCATION_BUDGET_MS);
    await expect(p).resolves.toEqual({ allow: false, reason: "approval-unavailable", subreason: "consume-timeout", approvalId: id(9) });
    expect(d.consume).toHaveBeenCalledTimes(1);
    expect(d.audit.vended).not.toHaveBeenCalled();
  });

  it("a deadline already passed calls nothing and refuses flag-off/read-failed", async () => {
    const d = harness([row()]);
    await expect(decideVend(d, BINDING, REQUEST, { deadlineAt: performance.now() - 1 })).resolves.toEqual({ allow: false, reason: "flag-off", subreason: "read-failed" });
    expect(d.readFlag).not.toHaveBeenCalled();
    expect(d.listLive).not.toHaveBeenCalled();
  });

  it("a given deadline bounds the flag read too (the time left, not its own 5 s)", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    d.readFlag.mockImplementation(() => new Promise(() => {}));
    const p = decideVend(d, BINDING, REQUEST, { deadlineAt: performance.now() + 1_000 });
    await vi.advanceTimersByTimeAsync(1_000);
    await expect(p).resolves.toEqual({ allow: false, reason: "flag-off", subreason: "read-failed" });
    expect(d.listLive).not.toHaveBeenCalled();
  });

  // CTO R5 (data-integrity P3-1): a consume the budget would cut short still spends the approval in the database, so with
  // less than VEND_CONSUME_MIN_WINDOW_MS left the decision refuses without calling it; the row stays approved for the retry.
  it.each([
    [VEND_CONSUME_MIN_WINDOW_MS - 1, false],
    [VEND_CONSUME_MIN_WINDOW_MS, true],
  ])("with %i ms of the budget left at the consume step, consume is called: %s", async (left, called) => {
    expect(VEND_CONSUME_MIN_WINDOW_MS).toBe(1_000);
    vi.useFakeTimers();
    const d = harness([row()]);
    const realList = d.listLive.getMockImplementation()!;
    // The flag read and the list (each inside its own deadline) use up all but `left` of the budget.
    d.readFlag.mockImplementation(after(VEND_REVOCATION_BUDGET_MS - left - 2_000, { on: true as const }));
    d.listLive.mockImplementation((c) => new Promise((r) => setTimeout(() => r(realList(c)), 2_000)));
    d.consume.mockImplementation(async () => ({ consumed: true as const }));
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_REVOCATION_BUDGET_MS);
    if (called) {
      await expect(p).resolves.toEqual({ allow: true, approvalId: id(9) });
      expect(d.consume).toHaveBeenCalledTimes(1);
    } else {
      await expect(p).resolves.toEqual({ allow: false, reason: "approval-unavailable", subreason: "consume-timeout", approvalId: id(9) });
      expect(d.consume).not.toHaveBeenCalled();
    }
  });

  it("must-pass: a consume answering 1 ms before the budget runs out vends (list at 1500, consume 2999 later)", async () => {
    vi.useFakeTimers();
    const d = harness([row()]);
    const realList = d.listLive.getMockImplementation()!;
    d.listLive.mockImplementation((c) => new Promise((r) => setTimeout(() => r(realList(c)), VEND_REVOCATION_BUDGET_MS - VEND_CONSUME_DEADLINE_MS)));
    d.consume.mockImplementation(after(VEND_CONSUME_DEADLINE_MS - 1, { consumed: true as const }));
    const p = decideVend(d, BINDING, REQUEST);
    await vi.advanceTimersByTimeAsync(VEND_REVOCATION_BUDGET_MS);
    await expect(p).resolves.toEqual({ allow: true, approvalId: id(9) });
  });
});
