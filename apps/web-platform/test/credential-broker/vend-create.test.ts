/**
 * #11637 PR-3a task 5.2: the vend create wrapper sends exactly what `create_vend_approval_request` (mig 198, now 214) takes, built by
 * the same builder and hash that `decideVend` looks the row up with, and maps every refusal to a non-paging reason where the
 * deck says so (AC-A28). The live-catalog half of the contract is in
 * test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts ("vend create contract"). Synthesized data only.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { canonicalizeVendAction, computeActionHashWithKey } from "@/server/approval/canonical";
import { deriveApprovalHashKey } from "@/server/approval/hash-key";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { ApprovalRpcClient, RpcResult } from "@/server/approval/service";
import { createVendApprovalRequest, vendLiftsAt } from "@/server/credential-broker/vend-create";
import { VEND_BODY_CAP_BYTES, VEND_CREATE_DEADLINE_MS } from "@/server/credential-broker/vend-limits";
import { restVend } from "../helpers/vend-rest-fixture";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const B = { workspaceId: id(2), conversationId: id(3), requesterUserId: id(4) };
const PUSH = {
  kind: "git-push",
  host: "github.com",
  fields: { repository: "acme/widgets", updates: [{ ref: "refs/heads/feat", old: "a".repeat(40), new: "b".repeat(40), fast_forward: "yes" }], capabilities: ["report-status"], push_options: [] },
};
const REST_WRITE = restVend({ endpoint: "pull-request", repository: "acme/widgets" });
const REST = {
  kind: "rest",
  host: "api.github.com",
  fields: REST_WRITE.fields,
  bodyBytes: REST_WRITE.bodyBytes,
};
/** The injected action-hash key (CTO R4): the dispatcher passes `deriveApprovalHashKey()`, the hook its subkey. */
const KEY = deriveApprovalHashKey("vend-create-test-" + "synthesized-pepper");
const key = () => KEY;
const hashOf = (r: typeof PUSH | typeof REST, k: Buffer = KEY) =>
  computeActionHashWithKey({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: B.workspaceId, conversationId: B.conversationId, action: canonicalizeVendAction(r.kind, r.host, r.fields) }, k);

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
    approval: {
      id: id(9),
      status: "pending",
      tool_name: CREDENTIAL_VEND_TOOL,
      requested_by_user_id: args.p_requested_by,
      action_sha256: args.p_action_sha256,
      conversation_id: args.p_conversation_id,
      expires_at: "2026-12-07T11:00:00Z",
    },
    created: true,
    request_count: 1,
    notify: true,
    expires_at: "2026-12-07T11:00:00Z",
    previous_status: null,
  },
  error: null,
});

// The env pepper is no key source here (CTO R4): stubbed to a value no test hashes with, so a create that read it would diverge.
beforeEach(() => vi.stubEnv("SENTRY_USERID_PEPPER", "vend-create-test-env-pepper-never-used"));
afterEach(() => vi.unstubAllEnvs());

describe("the call (task 5.2)", () => {
  it("names the RPC and exactly its five parameters, in the order the migration declares them (no tool name, CTO F56)", async () => {
    const { c, calls } = client(okAnswer);
    await createVendApprovalRequest(c, B, PUSH, key);
    expect(calls).toHaveLength(1);
    const [fn, args] = calls[0];
    expect(fn).toBe("create_vend_approval_request");
    const sql = readFileSync(join(__dirname, "..", "..", "supabase", "migrations", "214_approval_request_vend_used_before.sql"), "utf8");
    const sig = /CREATE OR REPLACE FUNCTION public\.create_vend_approval_request\(([^)]*)\)/.exec(sql)?.[1] ?? "";
    const params = [...sig.matchAll(/\b(p_[a-z0-9_]+)\s/g)].map((m) => m[1]);
    expect(params).toHaveLength(5);
    expect(params).not.toContain("p_tool_name");
    expect(Object.keys(args)).toEqual(params);
  });

  it("binds the session's workspace, conversation and requester, and the decision's own action and hash", async () => {
    for (const r of [PUSH, REST]) {
      const { c, calls } = client(okAnswer);
      await createVendApprovalRequest(c, B, r, key);
      expect(calls[0][1]).toEqual({
        p_workspace_id: B.workspaceId,
        p_conversation_id: B.conversationId,
        p_requested_by: B.requesterUserId,
        p_action_sha256: hashOf(r),
        p_canonical_action: canonicalizeVendAction(r.kind, r.host, r.fields),
      });
    }
  });

  it("answers the created row, with its status (CTO R4)", async () => {
    const { c } = client(okAnswer);
    await expect(createVendApprovalRequest(c, B, PUSH, key)).resolves.toEqual({
      ok: true,
      approvalId: id(9),
      created: true,
      notify: true,
      expiresAt: "2026-12-07T11:00:00Z",
      requestCount: 1,
      afterUsedApproval: false,
      status: "pending",
    });
  });

  it("a conflict answers the live row's status: approved stays approved (the hook's hash-divergence signal, CTO R4)", async () => {
    const { c } = client((a) => {
      const r = okAnswer(a);
      const d = r.data as { approval: object };
      return { ...r, data: { ...d, created: false, approval: { ...d.approval, status: "approved" } } };
    });
    await expect(createVendApprovalRequest(c, B, PUSH, key)).resolves.toMatchObject({ ok: true, created: false, status: "approved" });
  });

  it("hashes with the injected key, never the env pepper (CTO R4)", async () => {
    const other = deriveApprovalHashKey("vend-create-test-" + "another-pepper");
    const { c, calls } = client(okAnswer);
    await createVendApprovalRequest(c, B, PUSH, () => other);
    expect(calls[0][1].p_action_sha256).toBe(hashOf(PUSH, other));
    expect(calls[0][1].p_action_sha256).not.toBe(hashOf(PUSH));
  });

  it.each([
    ["consumed", true],
    ["rejected", false],
    ["expired", false],
    [null, false],
  ] as const)("previous_status %s: afterUsedApproval %s (CTO F57)", async (prev, want) => {
    const { c } = client((a) => {
      const r = okAnswer(a);
      return { ...r, data: { ...(r.data as object), previous_status: prev } };
    });
    await expect(createVendApprovalRequest(c, B, PUSH, key)).resolves.toMatchObject({ ok: true, afterUsedApproval: want });
  });

  it.each([
    [true, "expired", true],
    [true, "rejected", true],
    [false, "consumed", false],
  ] as const)("used_before %s with previous_status %s: afterUsedApproval %s, the newer field decides (mig 214)", async (used, prev, want) => {
    const { c } = client((a) => {
      const r = okAnswer(a);
      return { ...r, data: { ...(r.data as object), previous_status: prev, used_before: used } };
    });
    await expect(createVendApprovalRequest(c, B, PUSH, key)).resolves.toMatchObject({ ok: true, afterUsedApproval: want });
  });

  it("a previous_status of the wrong type is bad_payload", async () => {
    const { c } = client((a) => {
      const r = okAnswer(a);
      return { ...r, data: { ...(r.data as object), previous_status: 1 } };
    });
    await expect(createVendApprovalRequest(c, B, PUSH, key)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "bad_payload" });
  });
});

describe("refusals before any RPC", () => {
  it.each([
    ["a bad binding", { ...B, requesterUserId: "x" }, PUSH, "binding-invalid"],
    ["an action the builder refuses", B, { ...PUSH, fields: { ...PUSH.fields, repository: "Acme/Widgets" } }, "invalid-action"],
    ["a graphql request", B, { kind: "graphql", host: "api.github.com", fields: {} }, "invalid-action"],
  ] as const)("%s: %s", async (_n, b, r, reason) => {
    const { c, calls } = client(okAnswer);
    await expect(createVendApprovalRequest(c, b, r as never, key)).resolves.toEqual({ ok: false, reason });
    expect(calls).toHaveLength(0);
  });

  it("a REST request without its body size is invalid-action (CTO F57); a push needs none", async () => {
    const { c, calls } = client(okAnswer);
    const { bodyBytes: _drop, ...noSize } = REST;
    await expect(createVendApprovalRequest(c, B, noSize, key)).resolves.toEqual({ ok: false, reason: "invalid-action" });
    expect(calls).toHaveLength(0);
    await expect(createVendApprovalRequest(c, B, PUSH, key)).resolves.toMatchObject({ ok: true });
  });

  it("a body over the cap is body-too-large; the cap itself is accepted", async () => {
    const { c, calls } = client(okAnswer);
    for (const bad of [-1, 1.5, Number.NaN]) {
      await expect(createVendApprovalRequest(c, B, { ...REST, bodyBytes: bad }, key)).resolves.toEqual({ ok: false, reason: "body-too-large" });
    }
    await expect(createVendApprovalRequest(c, B, { ...REST, bodyBytes: VEND_BODY_CAP_BYTES + 1 }, key)).resolves.toEqual({ ok: false, reason: "body-too-large" });
    expect(calls).toHaveLength(0);
    await expect(createVendApprovalRequest(c, B, { ...REST, bodyBytes: VEND_BODY_CAP_BYTES }, key)).resolves.toMatchObject({ ok: true });
  });

  it.each([
    [
      "a key source that throws",
      () => {
        throw new Error("/private/key");
      },
    ],
    ["a 31-byte key", () => Buffer.alloc(31, 7)],
    ["an all-zero 32-byte key", () => Buffer.alloc(32, 0)],
  ])("no usable hash key (%s): approval-unavailable/key-unavailable, no RPC", async (_n, k) => {
    const { c, calls } = client(okAnswer);
    await expect(createVendApprovalRequest(c, B, PUSH, k)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "key-unavailable" });
    expect(calls).toHaveLength(0);
  });
});

describe("database refusals (AC-A28: a cap or a recent deny never pages)", () => {
  it.each([
    ["AP429", { ok: false, reason: "cap", capScope: "conversation" }],
    ["AP430", { ok: false, reason: "cap", capScope: "workspace" }],
    ["AP431", { ok: false, reason: "denied-recently" }],
    ["57014", { ok: false, reason: "approval-unavailable", subreason: "rpc_error:57014" }],
    ["XX000", { ok: false, reason: "approval-unavailable", subreason: "rpc_error" }],
    ["22023", { ok: false, reason: "binding-invalid", subreason: "create-refused:22023" }],
    ["42501", { ok: false, reason: "binding-invalid", subreason: "create-refused:42501" }],
    ["P0001", { ok: false, reason: "binding-invalid", subreason: "create-refused:P0001" }],
  ])("%s", async (code, want) => {
    const { c } = client(() => ({ data: null, error: { message: "canary-/repos/acme", code } }));
    const got = await createVendApprovalRequest(c, B, PUSH, key);
    expect(got).toEqual(want);
    expect(JSON.stringify(got)).not.toContain("canary");
  });

  it("AP431's HINT becomes liftsAt, rounded up to the minute; anything but a strict UTC instant is dropped (CTO F57)", async () => {
    const at = (hint: unknown) => client(() => ({ data: null, error: { message: "m", code: "AP431", hint: hint as string } })).c;
    await expect(createVendApprovalRequest(at("2026-12-07T10:41:05Z"), B, PUSH, key)).resolves.toEqual({ ok: false, reason: "denied-recently", liftsAt: "10:42 UTC" });
    await expect(createVendApprovalRequest(at("2026-12-07T10:42:00Z"), B, PUSH, key)).resolves.toEqual({ ok: false, reason: "denied-recently", liftsAt: "10:42 UTC" });
    for (const bad of [null, "", "2026-12-07 10:42:00", "2026-12-07T10:42:00+01:00", "2026-12-07T10:42:00Z canary", "2026-13-45T99:99:99Z"]) {
      const got = await createVendApprovalRequest(at(bad), B, PUSH, key);
      expect(got).toEqual({ ok: false, reason: "denied-recently" });
    }
    expect(vendLiftsAt("2026-12-07T23:59:30Z")).toBe("00:00 UTC");
  });

  it("a create that does not answer within VEND_CREATE_DEADLINE_MS is approval-unavailable/create-timeout (CTO F60)", async () => {
    vi.useFakeTimers();
    try {
      const hung: ApprovalRpcClient = { rpc: () => new Promise<RpcResult>(() => undefined) };
      const p = createVendApprovalRequest(hung, B, PUSH, key);
      let settled = false;
      void p.then(() => (settled = true));
      // Not a moment early: still pending just before the deadline, settled at it.
      await vi.advanceTimersByTimeAsync(VEND_CREATE_DEADLINE_MS - 1);
      expect(settled).toBe(false);
      await vi.advanceTimersByTimeAsync(1);
      await expect(p).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "create-timeout" });
      // An answer just inside the deadline is used.
      const late: ApprovalRpcClient = { rpc: (_fn, a = {}) => new Promise<RpcResult>((res) => setTimeout(() => res(okAnswer(a)), VEND_CREATE_DEADLINE_MS - 1)) };
      const q = createVendApprovalRequest(late, B, PUSH, key);
      await vi.advanceTimersByTimeAsync(VEND_CREATE_DEADLINE_MS - 1);
      await expect(q).resolves.toMatchObject({ ok: true });
    } finally {
      vi.useRealTimers();
    }
  });

  it("a returned row of another conversation or class is create-mismatch (CTO R4); one filed for another requester is binding-invalid (CTO F54)", async () => {
    const swap = (patch: Record<string, unknown>) =>
      client((a) => {
        const r = okAnswer(a);
        const d = r.data as { approval: object };
        return { ...r, data: { ...d, approval: { ...d.approval, ...patch } } };
      }).c;
    await expect(createVendApprovalRequest(swap({ conversation_id: id(8) }), B, PUSH, key)).resolves.toEqual({
      ok: false,
      reason: "approval-unavailable",
      subreason: "create-mismatch",
    });
    await expect(createVendApprovalRequest(swap({ tool_name: "mcp__soleur_platform__send_email" }), B, PUSH, key)).resolves.toEqual({
      ok: false,
      reason: "approval-unavailable",
      subreason: "create-mismatch",
    });
    await expect(createVendApprovalRequest(swap({ requested_by_user_id: id(5) }), B, PUSH, key)).resolves.toEqual({
      ok: false,
      reason: "binding-invalid",
      subreason: "requester-mismatch",
    });
    await expect(createVendApprovalRequest(swap({ requested_by_user_id: null }), B, PUSH, key)).resolves.toEqual({
      ok: false,
      reason: "binding-invalid",
      subreason: "requester-mismatch",
    });
  });

  it("a thrown client is rpc_error, a malformed answer bad_payload, a row for another action create-mismatch (CTO R4)", async () => {
    const thrown: ApprovalRpcClient = { rpc: async () => Promise.reject(new Error("canary")) };
    await expect(createVendApprovalRequest(thrown, B, PUSH, key)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "rpc_error" });
    const { c: bad } = client(() => ({ data: { created: "yes" }, error: null }));
    await expect(createVendApprovalRequest(bad, B, PUSH, key)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "bad_payload" });
    const { c: other } = client((a) => okAnswer({ ...a, p_action_sha256: "0".repeat(64) }));
    await expect(createVendApprovalRequest(other, B, PUSH, key)).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "create-mismatch" });
  });
});
