/**
 * #11637 PR-3a task 5.2: the vend create wrapper sends exactly what mig 198's `create_vend_approval_request` takes, built by
 * the same builder and hash that `decideVend` looks the row up with, and maps every refusal to a non-paging reason where the
 * deck says so (AC-A28). The live-catalog half of the contract is in
 * test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts ("vend create contract"). Synthesized data only.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { canonicalizeVendAction, computeActionHash } from "@/server/approval/canonical";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { ApprovalRpcClient, RpcResult } from "@/server/approval/service";
import { createVendApprovalRequest } from "@/server/credential-broker/vend-create";
import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/vend-limits";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const B = { workspaceId: id(2), conversationId: id(3), requesterUserId: id(4) };
const PUSH = {
  kind: "git-push",
  host: "github.com",
  fields: { repository: "acme/widgets", updates: [{ ref: "refs/heads/feat", old: "a".repeat(40), new: "b".repeat(40), fast_forward: "yes" }], capabilities: ["report-status"], push_options: [] },
};
const REST = {
  kind: "rest",
  host: "api.github.com",
  fields: { method: "POST", repository: "acme/widgets", path: "/repos/acme/widgets/pulls", query: "", body_sha256: "c".repeat(64) },
};
const hashOf = (r: typeof PUSH | typeof REST) =>
  computeActionHash({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: B.workspaceId, conversationId: B.conversationId, action: canonicalizeVendAction(r.kind, r.host, r.fields) });

function client(answer: (args: Record<string, unknown>) => RpcResult) {
  const calls: Array<[string, Record<string, unknown>]> = [];
  const c: ApprovalRpcClient = {
    rpc: async (fn, args = {}) => {
      calls.push([fn, args]);
      return answer(args);
    },
  };
  return { c, calls };
}
const okAnswer = (args: Record<string, unknown>): RpcResult => ({
  data: {
    approval: { id: id(9), status: "pending", action_sha256: args.p_action_sha256, conversation_id: args.p_conversation_id, expires_at: "2026-12-07T11:00:00Z" },
    created: true,
    request_count: 1,
    notify: true,
    expires_at: "2026-12-07T11:00:00Z",
  },
  error: null,
});

beforeEach(() => vi.stubEnv("SENTRY_USERID_PEPPER", "vend-create-test-pepper"));
afterEach(() => vi.unstubAllEnvs());

describe("the call (task 5.2)", () => {
  it("names the RPC and exactly its six parameters, in the order the migration declares them", async () => {
    const { c, calls } = client(okAnswer);
    await createVendApprovalRequest(c, B, PUSH);
    expect(calls).toHaveLength(1);
    const [fn, args] = calls[0];
    expect(fn).toBe("create_vend_approval_request");
    const sql = readFileSync(join(__dirname, "..", "..", "supabase", "migrations", "198_approval_request_vend_surfaces.sql"), "utf8");
    const sig = /CREATE FUNCTION public\.create_vend_approval_request\(([^)]*)\)/.exec(sql)?.[1] ?? "";
    const params = [...sig.matchAll(/\b(p_[a-z0-9_]+)\s/g)].map((m) => m[1]);
    expect(params).toHaveLength(6);
    expect(Object.keys(args)).toEqual(params);
  });

  it("binds the session's workspace, conversation and requester, the vend name, and the decision's own action and hash", async () => {
    for (const r of [PUSH, REST]) {
      const { c, calls } = client(okAnswer);
      await createVendApprovalRequest(c, B, r);
      expect(calls[0][1]).toEqual({
        p_workspace_id: B.workspaceId,
        p_conversation_id: B.conversationId,
        p_requested_by: B.requesterUserId,
        p_tool_name: CREDENTIAL_VEND_TOOL,
        p_action_sha256: hashOf(r),
        p_canonical_action: canonicalizeVendAction(r.kind, r.host, r.fields),
      });
    }
  });

  it("answers the created row", async () => {
    const { c } = client(okAnswer);
    await expect(createVendApprovalRequest(c, B, PUSH)).resolves.toEqual({
      ok: true,
      approvalId: id(9),
      created: true,
      notify: true,
      expiresAt: "2026-12-07T11:00:00Z",
      requestCount: 1,
    });
  });
});

describe("refusals before any RPC", () => {
  it.each([
    ["a bad binding", { ...B, requesterUserId: "x" }, PUSH, "binding-invalid"],
    ["an action the builder refuses", B, { ...PUSH, fields: { ...PUSH.fields, repository: "Acme/Widgets" } }, "invalid-action"],
    ["a graphql request", B, { kind: "graphql", host: "api.github.com", fields: {} }, "invalid-action"],
  ] as const)("%s: %s", async (_n, b, r, reason) => {
    const { c, calls } = client(okAnswer);
    await expect(createVendApprovalRequest(c, b, r as never)).resolves.toEqual({ ok: false, reason });
    expect(calls).toHaveLength(0);
  });

  it("a body over the cap is body-too-large; the cap itself is accepted", async () => {
    const { c, calls } = client(okAnswer);
    await expect(createVendApprovalRequest(c, B, { ...REST, bodyBytes: VEND_BODY_CAP_BYTES + 1 })).resolves.toEqual({ ok: false, reason: "body-too-large" });
    expect(calls).toHaveLength(0);
    await expect(createVendApprovalRequest(c, B, { ...REST, bodyBytes: VEND_BODY_CAP_BYTES })).resolves.toMatchObject({ ok: true });
  });

  it("no hash key: approval-unavailable/key-unavailable", async () => {
    vi.stubEnv("SENTRY_USERID_PEPPER", "");
    const { c, calls } = client(okAnswer);
    await expect(createVendApprovalRequest(c, B, PUSH)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "key-unavailable" });
    expect(calls).toHaveLength(0);
  });
});

describe("database refusals (AC-A28: a cap or a recent deny never pages)", () => {
  it.each([
    ["AP429", { ok: false, reason: "cap", capScope: "conversation" }],
    ["AP430", { ok: false, reason: "cap", capScope: "workspace" }],
    ["AP431", { ok: false, reason: "denied-recently" }],
    ["57014", { ok: false, reason: "approval-unavailable" }],
    ["22023", { ok: false, reason: "approval-unavailable" }],
  ])("%s", async (code, want) => {
    const { c } = client(() => ({ data: null, error: { message: "canary-/repos/acme", code } }));
    const got = await createVendApprovalRequest(c, B, PUSH);
    expect(got).toEqual(want);
    expect(JSON.stringify(got)).not.toContain("canary");
  });

  it("a thrown client, a malformed answer, or a row for another action is approval-unavailable", async () => {
    const thrown: ApprovalRpcClient = { rpc: async () => Promise.reject(new Error("canary")) };
    await expect(createVendApprovalRequest(thrown, B, PUSH)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "rpc_error" });
    const { c: bad } = client(() => ({ data: { created: "yes" }, error: null }));
    await expect(createVendApprovalRequest(bad, B, PUSH)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "bad_payload" });
    const { c: other } = client((a) => okAnswer({ ...a, p_action_sha256: "0".repeat(64) }));
    await expect(createVendApprovalRequest(other, B, PUSH)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "bad_payload" });
  });
});
