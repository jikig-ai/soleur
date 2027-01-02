/**
 * #4672 (ADR-309): the PRODUCTION gate-deps factory `createApprovalGateDeps` (server/approval/gate.ts), pinned.
 *
 * Every other gate test hand-builds an `ApprovalGateDeps`, so the one place that wires the flag seam, the service-role RPC
 * wrappers, the tenant client reads and the per-session grants was unpinned: a factory that built its own
 * `ExecutionGrants`, consumed unconditionally, always answered "owner", or ignored the connected repository still passed
 * every gate test. This file builds the REAL factory over injected RPC and tenant clients and asserts what leaves it, and
 * then composes the gate with the REAL `kb_share_create` handler over ONE grants object (the wiring agent-runner does).
 *
 * Synthesized data only.
 */
import { execFileSync } from "node:child_process";
import { gitFixtureEnv } from "../../../../plugins/soleur/test/lib/git-fixture-env";
import { mkdirSync, mkdtempSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, beforeEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({
  spawns: 0,
  getRuntimeFlag: vi.fn(),
  createShare: vi.fn(),
  currentWorkspace: { value: "00000000-0000-4000-8000-000000000001" },
  // The REAL default clients the factory falls back to when no seam is injected (item F1).
  serviceRpc: vi.fn(async (_fn: string, _args?: Record<string, unknown>) => ({ data: { consumed: true }, error: null }) as { data: unknown; error: unknown }),
  createServiceClient: vi.fn(),
  tenantRpc: vi.fn(async (_fn: string, _args?: Record<string, unknown>) => ({ data: true, error: null }) as { data: unknown; error: unknown }),
  getFreshTenantClient: vi.fn(),
  notifyApprovalRequested: vi.fn(async (_id: string, _ws: string, _exp: string | null) => true),
  // Set by one case to answer for the DEFAULT commit resolver; otherwise the real module runs.
  defaultWorkflowRef: { value: null as null | ((a: unknown) => Promise<string>) },
}));

// A spawn counter over child_process (delegating to the real one): the gate's HEAD read must execute no process at all.
vi.mock("node:child_process", async () => {
  const actual = await vi.importActual<typeof import("node:child_process")>("node:child_process");
  const count =
    <T extends (...a: never[]) => unknown>(fn: T) =>
    (...a: Parameters<T>) => {
      m.spawns++;
      return fn(...a);
    };
  return {
    ...actual,
    execFile: count(actual.execFile as (...a: never[]) => unknown),
    execFileSync: count(actual.execFileSync as (...a: never[]) => unknown),
    spawn: count(actual.spawn as (...a: never[]) => unknown),
    spawnSync: count(actual.spawnSync as (...a: never[]) => unknown),
  };
});
vi.mock("@/lib/supabase/service", () => ({ createServiceClient: (...a: unknown[]) => m.createServiceClient(...a) }));
vi.mock("@/lib/supabase/tenant", () => ({ getFreshTenantClient: (...a: unknown[]) => m.getFreshTenantClient(...a) }));
vi.mock("@/server/workflow-ref", async (orig) => {
  const real = await orig<typeof import("@/server/workflow-ref")>();
  return { ...real, resolveWorkflowRefCommit: (a: never) => (m.defaultWorkflowRef.value ?? (real.resolveWorkflowRefCommit as (x: unknown) => Promise<string>))(a) };
});
vi.mock("@/server/approval/notify", () => ({ notifyApprovalRequested: (...a: unknown[]) => (m.notifyApprovalRequested as (...x: unknown[]) => Promise<boolean>)(...a) }));
vi.mock("@/lib/feature-flags/server", () => ({ getRuntimeFlag: (...a: unknown[]) => m.getRuntimeFlag(...a) }));
vi.mock("@/server/logger", () => {
  const log = { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() };
  return { default: log, createChildLogger: () => log };
});
vi.mock("@/server/observability", () => ({ warnSilentFallback: vi.fn(), reportSilentFallback: vi.fn() }));
vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  tool: (name: string, description: string, _schema: unknown, handler: Function) => ({ name, description, handler }),
}));
vi.mock("@/server/kb-share", () => ({
  createShare: (...a: unknown[]) => m.createShare(...a),
  listShares: vi.fn(),
  revokeShare: vi.fn(),
  previewShare: vi.fn(),
}));
vi.mock("@/server/workspace-resolver", () => ({ resolveCurrentWorkspaceId: vi.fn(async () => m.currentWorkspace.value) }));

import { MERGE_CARD_TEXT_VERSION } from "@/lib/approval-merge";
import { countWorkspaceMembers, createApprovalGateDeps } from "@/server/approval/gate";
import { runApprovalGate, APPROVAL_UNAVAILABLE_DENY } from "@/server/approval/gate-flow";
import { ExecutionGrants } from "@/server/approval/grants";
import { ApprovalCanonicalError, canonicalizeAction, PullRequestRefError, PushBranchRefError, WorkflowRefError } from "@/server/approval/canonical";
import { computeActionHash } from "@/server/approval/hash-key";
import { buildKbShareTools } from "@/server/kb-share-tools";
import type { ApprovalRpcClient, RpcResult } from "@/server/approval/service";
import { clearAllWaiters } from "@/server/approval/waiters";
import { reportSilentFallback, warnSilentFallback } from "@/server/observability";
import { CONVERSATION_ID, MESSAGE_ID, OTHER_WORKSPACE_ID, SAMPLES, TOOLS, USER_ID, WORKSPACE_ID } from "./fixtures";

/** A session that is still open. */
const LIVE = new AbortController().signal;
const HEAD = "d".repeat(40);
const REPO = "example-org/example-repo";
const HASH = "a".repeat(64);

beforeEach(() => {
  vi.clearAllMocks();
  clearAllWaiters();
  m.currentWorkspace.value = WORKSPACE_ID;
  m.createServiceClient.mockImplementation(() => ({ rpc: m.serviceRpc }));
  m.getFreshTenantClient.mockImplementation(async () => ({ rpc: m.tenantRpc }));
  m.notifyApprovalRequested.mockImplementation(async () => true);
  process.env.SENTRY_USERID_PEPPER = "gate-deps-test-pepper";
});

function rpcRecorder(answer: (fn: string, args: Record<string, unknown>) => RpcResult) {
  const calls: Array<{ fn: string; args: Record<string, unknown> }> = [];
  const client: ApprovalRpcClient = {
    rpc: async (fn, args = {}) => {
      calls.push({ fn, args });
      return answer(fn, args);
    },
  };
  return { client, calls };
}

interface TenantFake {
  rpcAnswer: { data: unknown; error: unknown };
  senderRow: { data: unknown; error: unknown };
  rpcCalls: Array<{ fn: string; args?: Record<string, unknown> }>;
  fromCalls: Array<{ table: string; cols: string; col: string; val: string }>;
  client: () => Promise<never>;
}
function tenantFake(): TenantFake {
  const t: TenantFake = {
    rpcAnswer: { data: true, error: null },
    senderRow: { data: { sender: "sender@example.test" }, error: null },
    rpcCalls: [],
    fromCalls: [],
    client: async () =>
      ({
        rpc: async (fn: string, args?: Record<string, unknown>) => {
          t.rpcCalls.push({ fn, args });
          return t.rpcAnswer;
        },
        from: (table: string) => ({
          select: (cols: string) => ({
            eq: (col: string, val: string) => ({
              maybeSingle: async () => {
                t.fromCalls.push({ table, cols, col, val });
                return t.senderRow;
              },
            }),
          }),
        }),
      }) as never,
  };
  return t;
}

/** The commit the injected resolver answers with; different from HEAD so a workflow start can never pass on the workspace's own commit. */
const REF_COMMIT = "c".repeat(40);

function makeDeps(over: Partial<Parameters<typeof createApprovalGateDeps>[0]> = {}) {
  const grants = new ExecutionGrants();
  const rpc = rpcRecorder(() => ({ data: null, error: null }));
  const tenant = tenantFake();
  const headSha = vi.fn(async (_p: string, _branch: string) => HEAD);
  const workflowRefSha = vi.fn(async (_a: unknown) => REF_COMMIT);
  const deps = createApprovalGateDeps({
    userId: USER_ID,
    workspaceId: WORKSPACE_ID,
    repoSlug: REPO,
    workspacePath: "/tmp/ws-gate-deps",
    installationId: 77,
    grants,
    serviceClient: () => rpc.client,
    tenantClient: tenant.client,
    headSha,
    workflowRefSha,
    ...over,
  });
  return { deps, grants, rpc, tenant, headSha, workflowRefSha };
}

describe("createApprovalGateDeps: the grants object", () => {
  it("exposes the SAME ExecutionGrants object it was given (not a copy, not a fresh instance)", () => {
    const { deps, grants } = makeDeps();
    expect(deps.grants).toBe(grants);
    expect(deps.workspaceId).toBe(WORKSPACE_ID);
  });

  it("a gate run through the factory's deps turns THAT object enforcing", async () => {
    const { deps, grants } = makeDeps({ isEnabled: async () => true });
    expect(grants.enforcing).toBe(false);
    await runApprovalGate({
      toolName: TOOLS.emailSuppress,
      toolInput: { recipient: "r@example.test", reason: "manual" },
      callSignal: undefined,
      controllerSignal: new AbortController().signal,
      userId: USER_ID,
      conversationId: CONVERSATION_ID,
      approval: deps,
      sendToClient: () => true,
      reserveSlot: () => true,
      hold: async (_id, _s, wait) => wait(),
      allow: (input) => ({ behavior: "allow", updatedInput: input }),
      logDecision: () => {},
    });
    expect(grants.enforcing).toBe(true);
  });
});

describe("createApprovalGateDeps: RPC forwarding", () => {
  it("consume forwards consume_approval with the id, the hash and the conversation, and returns the database verdict", async () => {
    const rpc = rpcRecorder(() => ({ data: { consumed: false, reason: "hash_mismatch" }, error: null }));
    const { deps } = makeDeps({ serviceClient: () => rpc.client });
    const res = await deps.consume({ id: "x-id", hash: HASH, conversationId: CONVERSATION_ID });
    expect(rpc.calls).toEqual([{ fn: "consume_approval", args: { p_id: "x-id", p_hash: HASH, p_conversation: CONVERSATION_ID } }]);
    // Never an unconditional release: only the database's `consumed: true` is one.
    expect(res).toEqual({ consumed: false, reason: "hash_mismatch" });
    const ok = rpcRecorder(() => ({ data: { consumed: true }, error: null }));
    const { deps: deps2 } = makeDeps({ serviceClient: () => ok.client });
    expect(await deps2.consume({ id: "x-id", hash: HASH, conversationId: CONVERSATION_ID })).toEqual({ consumed: true });
  });

  it("readStatus forwards get_approval_status with the id and returns the row's own status (null for no row)", async () => {
    const statusRow = (status: string) => ({
      id: "x-id",
      status,
      conversation_id: CONVERSATION_ID,
      action_sha256: HASH,
      workspace_id: WORKSPACE_ID,
      tool_name: TOOLS.emailSend,
      expires_at: new Date().toISOString(),
      created_at: new Date().toISOString(),
    });
    for (const status of ["pending", "approved", "rejected", "expired", "consumed"]) {
      const rpc = rpcRecorder(() => ({ data: statusRow(status), error: null }));
      const { deps } = makeDeps({ serviceClient: () => rpc.client });
      expect(await deps.readStatus("x-id")).toBe(status);
      expect(rpc.calls).toEqual([{ fn: "get_approval_status", args: { p_id: "x-id" } }]);
    }
    const none = rpcRecorder(() => ({ data: null, error: null }));
    expect(await makeDeps({ serviceClient: () => none.client }).deps.readStatus("x-id")).toBeNull();
  });

  it("submit forwards create_approval_request with the workspace, conversation, requester, tool, hash and canonical action", async () => {
    const pendingRow = {
      id: "x-id",
      workspace_id: WORKSPACE_ID,
      conversation_id: CONVERSATION_ID,
      requested_by_user_id: USER_ID,
      tool_name: TOOLS.emailSend,
      action_sha256: HASH,
      status: "pending",
      expires_at: new Date(Date.now() + 3600_000).toISOString(),
      created_at: new Date().toISOString(),
    };
    const rpc = rpcRecorder(() => ({ data: { approval: pendingRow, created: true, request_count: 1, notify: true }, error: null }));
    const { deps } = makeDeps({ serviceClient: () => rpc.client });
    const action = canonicalizeAction(TOOLS.emailSend, SAMPLES[TOOLS.emailSend].input, undefined);
    const res = await deps.submit({
      workspaceId: WORKSPACE_ID,
      conversationId: CONVERSATION_ID,
      requestedByUserId: USER_ID,
      toolName: TOOLS.emailSend,
      actionSha256: HASH,
      canonicalAction: action,
    });
    expect(rpc.calls).toEqual([
      {
        fn: "create_approval_request",
        args: {
          p_workspace_id: WORKSPACE_ID,
          p_conversation_id: CONVERSATION_ID,
          p_requested_by: USER_ID,
          p_tool_name: TOOLS.emailSend,
          p_action_sha256: HASH,
          p_canonical_action: action,
        },
      },
    ]);
    expect(res).toMatchObject({ kind: "wait", created: true });
  });

  it("the service client is created once and reused across calls", async () => {
    const make = vi.fn(() => rpcRecorder(() => ({ data: null, error: null })).client);
    const { deps } = makeDeps({ serviceClient: make });
    await deps.readStatus("a");
    await deps.readStatus("b");
    expect(make).toHaveBeenCalledTimes(1);
  });
});

describe("createApprovalGateDeps: resolveServerDerived", () => {
  it("email_reply: the STORED sender of the owner-scoped inbound item, read by the message id the model named", async () => {
    const { deps, tenant } = makeDeps();
    const out = await deps.resolveServerDerived(TOOLS.emailReply, { messageId: MESSAGE_ID }, LIVE);
    expect(out).toEqual({ recipient: "sender@example.test" });
    expect(tenant.fromCalls).toEqual([{ table: "email_triage_items", cols: "id, sender", col: "id", val: MESSAGE_ID }]);
  });

  it("email_reply: no message id, a read error, or an empty / non-string sender throws (the action is not approvable)", async () => {
    const { deps, tenant } = makeDeps();
    await expect(deps.resolveServerDerived(TOOLS.emailReply, {}, LIVE)).rejects.toThrow();
    await expect(deps.resolveServerDerived(TOOLS.emailReply, { messageId: 7 }, LIVE)).rejects.toThrow();
    tenant.senderRow = { data: { sender: "ok@example.test" }, error: { code: "XX000" } };
    await expect(deps.resolveServerDerived(TOOLS.emailReply, { messageId: MESSAGE_ID }, LIVE)).rejects.toThrow();
    for (const data of [null, { sender: "" }, { sender: null }, { sender: 5 }]) {
      tenant.senderRow = { data, error: null };
      await expect(deps.resolveServerDerived(TOOLS.emailReply, { messageId: MESSAGE_ID }, LIVE)).rejects.toThrow();
    }
  });

  // #11534 (R7): what the model got wrong is an input fault; what the platform could not read is a server fault.
  it.each([
    ["a malformed id", { messageId: "not-a-uuid" }, null],
    ["no matching row", { messageId: MESSAGE_ID }, { data: null, error: null }],
    ["an empty sender", { messageId: MESSAGE_ID }, { data: { sender: "" }, error: null }],
    ["a null sender", { messageId: MESSAGE_ID }, { data: { sender: null }, error: null }],
  ])("email_reply: %s is an invalid_input canonical error", async (_name, snapshot, senderRow) => {
    const { deps, tenant } = makeDeps();
    if (senderRow) tenant.senderRow = senderRow;
    await expect(deps.resolveServerDerived(TOOLS.emailReply, snapshot, LIVE)).rejects.toSatisfy(
      (e: unknown) => e instanceof ApprovalCanonicalError && e.code === "invalid_input",
    );
    // A malformed id is refused before any database call.
    expect(tenant.fromCalls).toHaveLength(senderRow ? 1 : 0);
  });

  it("email_reply: a malformed id is refused before the tenant client is opened, so a denied client cannot change the outcome", async () => {
    const tenantClient = vi.fn(() => Promise.reject(new Error("denied")));
    const { deps } = makeDeps({ tenantClient });
    await expect(deps.resolveServerDerived(TOOLS.emailReply, { messageId: "not-a-uuid" }, LIVE)).rejects.toMatchObject({ code: "invalid_input" });
    expect(tenantClient).not.toHaveBeenCalled();
  });

  it("email_reply: a read error (with or without a row) and a failed tenant client are server faults, never invalid input", async () => {
    const plain = (e: unknown) => e instanceof Error && !(e instanceof ApprovalCanonicalError);
    const withCode = (code: string) => (e: unknown) => plain(e) && (e as { code?: unknown }).code === code;
    const { deps, tenant } = makeDeps();
    for (const data of [null, { sender: "ok@example.test" }]) {
      tenant.senderRow = { data, error: { code: "XX000" } };
      await expect(deps.resolveServerDerived(TOOLS.emailReply, { messageId: MESSAGE_ID }, LIVE)).rejects.toSatisfy(withCode("XX000"));
    }
    const denied = makeDeps({ tenantClient: () => Promise.reject(new Error("denied")) });
    await expect(denied.deps.resolveServerDerived(TOOLS.emailReply, { messageId: MESSAGE_ID }, LIVE)).rejects.toSatisfy(plain);
    const none = makeDeps({ tenantClient: async () => null });
    await expect(none.deps.resolveServerDerived(TOOLS.emailReply, { messageId: MESSAGE_ID }, LIVE)).rejects.toSatisfy(withCode("no_tenant"));
  });

  it("push: the connected repository and the commit of the NAMED branch, read in the workspace path", async () => {
    const { deps, headSha } = makeDeps();
    const out = await deps.resolveServerDerived(TOOLS.pushBranch, { branch: "feat-x", force: false }, LIVE);
    expect(out).toEqual({ repo: REPO, headSha: HEAD });
    expect(headSha.mock.calls).toEqual([["/tmp/ws-gate-deps", "feat-x"]]);
  });

  it.each([
    ["no branch", undefined],
    ["a number", 7],
    ["an empty name", ""],
    ["main", "main"],
    ["master", "master"],
    ["a hidden name", ".x"],
    ["a traversal", "a..b"],
    ["a .lock name", "x.lock"],
    ["a control character", "a\nb"],
  ])("push: %s is branch_name_invalid, before the workspace is read", async (_n, branch) => {
    const { deps, headSha } = makeDeps();
    await expect(deps.resolveServerDerived(TOOLS.pushBranch, { branch }, LIVE)).rejects.toMatchObject({ name: "PushBranchRefError", code: "branch_name_invalid" });
    expect(headSha).not.toHaveBeenCalled();
  });

  it("PR: the connected repository only", async () => {
    const { deps, headSha, workflowRefSha } = makeDeps();
    expect(await deps.resolveServerDerived(TOOLS.createPr, {}, LIVE)).toEqual({ repo: REPO });
    expect(headSha).not.toHaveBeenCalled();
    expect(workflowRefSha).not.toHaveBeenCalled();
  });

  // #14893: only the web runner gives a base. The legacy runner's call is the row above.
  describe("PR with the web runner's base", () => {
    const pr = (input: Record<string, unknown>, pullRequestBase: string | null = "trunk") =>
      makeDeps({ pullRequestBase }).deps.resolveServerDerived(TOOLS.createPr, input, LIVE);

    it("the default branch as base and another branch as head: the connected repository", async () => {
      expect(await pr({ head: "feat-x", base: "trunk", title: "t" })).toEqual({ repo: REPO });
    });

    it.each([
      ["a missing base (the shared spec would fill in `main`)", { head: "feat-x" }, "base_not_default"],
      ["`main` in a repository whose default is another branch", { head: "feat-x", base: "main" }, "base_not_default"],
      ["a base that is no string", { head: "feat-x", base: ["trunk"] }, "base_not_default"],
      ["the base as head", { head: "trunk", base: "trunk" }, "head_invalid"],
      ["a head of another repository", { head: "someone:feat-x", base: "trunk" }, "head_invalid"],
      ["an empty title", { head: "feat-x", base: "trunk", title: "" }, "title_blank"],
      ["a title of white space", { head: "feat-x", base: "trunk", title: " \n" }, "title_blank"],
      ["no head", { base: "trunk" }, "head_invalid"],
    ])("%s is refused with a closed code that names no branch", async (_n, input, code) => {
      const err = await pr(input).catch((e: unknown) => e);
      expect(err).toBeInstanceOf(PullRequestRefError);
      expect(err).toMatchObject({ code });
      expect((err as Error).message).not.toMatch(/feat-x|trunk|someone/);
    });

    it("a web session without the tool has no base, so nothing can be bound", async () => {
      const err = await pr({ head: "feat-x", base: "trunk" }, null).catch((e: unknown) => e);
      // Not the refusal that tells the agent to correct the base and call again.
      expect(err).not.toBeInstanceOf(PullRequestRefError);
      expect(err).toMatchObject({ code: "no_pull_request_tool" });
    });
  });

  // #14893: what GitHub says is read before the card, and the approval binds that.
  describe("a merge", () => {
    const { textVersion: _v, ...FACTS } = SAMPLES[TOOLS.mergePr].server as Record<string, unknown>;
    const merge = (input: Record<string, unknown>, over: Parameters<typeof makeDeps>[0] = {}) => {
      const mergeFacts = vi.fn(async (_a: unknown) => FACTS);
      const countMembers = vi.fn(async (_w: string) => 1);
      const { deps } = makeDeps({ mergeBase: "trunk", mergeFacts: mergeFacts as never, countMembers, ...over });
      return { run: () => deps.resolveServerDerived(TOOLS.mergePr, input, LIVE), mergeFacts, countMembers };
    };

    it("asks GitHub about this pull request in the connected repository, and binds the answer with the version of the card's texts", async () => {
      const { run, mergeFacts, countMembers } = merge({ pull_number: 7, method: "merge" });
      expect(await run()).toEqual({ ...FACTS, textVersion: MERGE_CARD_TEXT_VERSION });
      expect(mergeFacts.mock.calls).toEqual([
        [{ installationId: 77, owner: "example-org", repo: "example-repo", defaultBranch: "trunk", number: 7, method: "merge", countMembers: expect.any(Function), signal: LIVE }],
      ]);
      await (mergeFacts.mock.calls[0][0] as { countMembers: () => Promise<number> }).countMembers();
      expect(countMembers).toHaveBeenCalledWith(WORKSPACE_ID);
    });

    it.each([[undefined], [null]])("a session without the merge tool (base %j) can bind none", async (mergeBase) => {
      const { run, mergeFacts } = merge({ pull_number: 7, method: "squash" }, { mergeBase });
      await expect(run()).rejects.toMatchObject({ code: "no_merge_tool" });
      expect(mergeFacts).not.toHaveBeenCalled();
    });

    it("a rebase has its own refusal, before GitHub is asked", async () => {
      const { run, mergeFacts } = merge({ pull_number: 7, method: "rebase" });
      await expect(run()).rejects.toMatchObject({ name: "MergeStateError", codes: ["method_rebase"] });
      expect(mergeFacts).not.toHaveBeenCalled();
    });

    it.each([
      [{ pull_number: "7", method: "squash" }],
      [{ pull_number: 0, method: "squash" }],
      [{ pull_number: 1.5, method: "squash" }],
      [{ method: "squash" }],
      [{ pull_number: 7 }],
      [{ pull_number: 7, method: "toString" }],
    ])("other arguments that are no merge (%j): GitHub is not asked, and nothing is bound", async (input) => {
      const { run, mergeFacts } = merge(input);
      expect(await run()).toBeUndefined();
      expect(mergeFacts).not.toHaveBeenCalled();
    });

    describe("the number of members", () => {
      const counted = (answer: unknown) => {
        const q: Record<string, unknown> = {};
        const calls: unknown[][] = [];
        for (const m of ["from", "select", "eq"]) q[m] = (...a: unknown[]) => (calls.push([m, ...a]), q);
        q.abortSignal = async () => answer;
        m.createServiceClient.mockImplementation(() => q as never);
        return { calls, run: () => countWorkspaceMembers(WORKSPACE_ID) };
      };
      it("is counted in the database for this workspace", async () => {
        const { calls, run } = counted({ count: 2, error: null });
        expect(await run()).toBe(2);
        expect(calls).toEqual([["from", "workspace_members"], ["select", "user_id", { count: "exact", head: true }], ["eq", "workspace_id", WORKSPACE_ID]]);
      });
      it.each([[{ count: null, error: null }], [{ count: 1, error: { code: "X", message: "planted" } }]])("an unusable answer (%j) is an error, never a number", async (answer) => {
        await expect(counted(answer).run()).rejects.toThrow(/^the members of the workspace could not be counted$/);
      });
    });
  });

  it("workflow trigger: the repository and the commit the named branch or tag points to, read on GitHub, never the workspace HEAD", async () => {
    const { deps, headSha, workflowRefSha } = makeDeps();
    const signal = new AbortController().signal;
    expect(await deps.resolveServerDerived(TOOLS.triggerWorkflow, { workflow_id: 1, ref: "release" }, signal)).toEqual({ repo: REPO, headSha: REF_COMMIT });
    const [owner, repo] = REPO.split("/");
    expect(workflowRefSha.mock.calls).toEqual([[{ installationId: 77, owner, repo, ref: "release", signal }]]);
    expect(headSha).not.toHaveBeenCalled();
  });

  it("workflow trigger: a name that does not resolve is rethrown as it is, so there is no request without a commit", async () => {
    const refused = new WorkflowRefError({ code: "ref_ambiguous" });
    const { deps } = makeDeps({ workflowRefSha: () => Promise.reject(refused) });
    await expect(deps.resolveServerDerived(TOOLS.triggerWorkflow, { ref: "v1" }, LIVE)).rejects.toBe(refused);
  });

  it("workflow trigger: without the seam the real resolver runs, with the session's installation", async () => {
    const { deps } = makeDeps({ workflowRefSha: undefined, installationId: null });
    await expect(deps.resolveServerDerived(TOOLS.triggerWorkflow, { ref: "main" }, LIVE)).rejects.toMatchObject({ name: "WorkflowRefError", code: "no_installation" });
  });

  it("workflow trigger: the default resolver gets this session's installation, repository, name and signal", async () => {
    const asked = vi.fn(async (_a: unknown) => REF_COMMIT);
    m.defaultWorkflowRef.value = asked;
    try {
      const { deps } = makeDeps({ workflowRefSha: undefined });
      const signal = new AbortController().signal;
      expect(await deps.resolveServerDerived(TOOLS.triggerWorkflow, { ref: "release" }, signal)).toEqual({ repo: REPO, headSha: REF_COMMIT });
      const [owner, repo] = REPO.split("/");
      expect(asked.mock.calls).toEqual([[{ installationId: 77, owner, repo, ref: "release", signal }]]);
      expect((asked.mock.calls[0][0] as { signal: unknown }).signal).toBe(signal);
    } finally {
      m.defaultWorkflowRef.value = null;
    }
  });

  it("push / PR / trigger with NO connected repository throw (nothing to bind)", async () => {
    const { deps } = makeDeps({ repoSlug: "" });
    for (const tool of [TOOLS.pushBranch, TOOLS.createPr, TOOLS.triggerWorkflow]) {
      await expect(deps.resolveServerDerived(tool, {}, LIVE), tool).rejects.toThrow();
    }
  });

  it("push: a commit that cannot be read throws; tools with no server-derived field resolve to undefined", async () => {
    const { deps } = makeDeps({
      headSha: async () => {
        throw new Error("not a git repository");
      },
    });
    await expect(deps.resolveServerDerived(TOOLS.pushBranch, { branch: "feat-x" }, LIVE)).rejects.toThrow("not a git repository");
    for (const tool of [TOOLS.emailSend, TOOLS.emailSuppress, TOOLS.kbShareCreate, TOOLS.setAutonomous]) {
      expect(await deps.resolveServerDerived(tool, {}, LIVE), tool).toBeUndefined();
    }
  });
});

describe("createApprovalGateDeps: the DEFAULT branch reader (real git, no injected headSha)", () => {
  const roots: string[] = [];
  afterAll(() => {
    for (const r of roots) rmSync(r, { recursive: true, force: true });
  });
  const git = (cwd: string, ...args: string[]) =>
    execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.test", ...args], { cwd, stdio: "pipe", encoding: "utf8", env: gitFixtureEnv(cwd) }).trim();
  /** A repository on `main`, with a local branch `feat-x` at the same commit. */
  function repo(files: number): { dir: string; head: string } {
    const dir = mkdtempSync(join(tmpdir(), "gate-deps-head-"));
    roots.push(dir);
    git(dir, "init", "-q", "-b", "main");
    for (let i = 0; i < files; i++) {
      writeFileSync(join(dir, `f${i}.txt`), `content ${i}`);
      git(dir, "add", ".");
      git(dir, "commit", "-q", "-m", `c${i}`);
    }
    git(dir, "branch", "feat-x");
    return { dir, head: git(dir, "rev-parse", "HEAD") };
  }
  const depsFor = (dir: string) =>
    createApprovalGateDeps({ userId: USER_ID, workspaceId: WORKSPACE_ID, repoSlug: REPO, workspacePath: dir, installationId: 1, grants: new ExecutionGrants(), tenantClient: tenantFake().client });
  const bindingFor = (dir: string, branch: unknown = "feat-x") => depsFor(dir).resolveServerDerived(TOOLS.pushBranch, { branch }, LIVE);
  /** The binding refused with the typed error; its closed code. */
  const refusedCode = async (dir: string, branch: unknown = "feat-x"): Promise<string> => {
    const err = await bindingFor(dir, branch).then(
      () => undefined,
      (e: unknown) => e,
    );
    expect(err).toBeInstanceOf(PushBranchRefError);
    return (err as PushBranchRefError).code;
  };

  it("push binds the branch of THE WORKSPACE PATH (not the process cwd's repository), as a bare commit sha", async () => {
    const a = repo(1);
    const b = repo(2);
    expect(a.head).not.toBe(b.head);
    expect(await bindingFor(a.dir)).toEqual({ repo: REPO, headSha: a.head });
    expect(await bindingFor(b.dir)).toEqual({ repo: REPO, headSha: b.head });
  });

  it("Guard 4: a branch committed in a linked worktree binds ITS commit, not the root's HEAD", async () => {
    const a = repo(1);
    const wt = join(a.dir, ".worktrees", "work");
    git(a.dir, "worktree", "add", "-q", "-b", "feat-work", wt);
    writeFileSync(join(wt, "work.txt"), "work");
    git(wt, "add", ".");
    git(wt, "commit", "-q", "-m", "work");
    const tip = git(wt, "rev-parse", "HEAD");
    expect(tip).not.toBe(a.head);
    expect(git(a.dir, "rev-parse", "HEAD")).toBe(a.head);
    expect(await bindingFor(a.dir, "feat-work")).toEqual({ repo: REPO, headSha: tip });
  });

  it("Guard 4: a HEAD that is already on the named branch binds the same commit", async () => {
    const a = repo(1);
    git(a.dir, "checkout", "-q", "feat-x");
    writeFileSync(join(a.dir, "more.txt"), "more");
    git(a.dir, "add", ".");
    git(a.dir, "commit", "-q", "-m", "more");
    const tip = git(a.dir, "rev-parse", "HEAD");
    expect(tip).not.toBe(a.head);
    expect(await bindingFor(a.dir)).toEqual({ repo: REPO, headSha: tip });
  });

  it("Guard 4: a missing branch is branch_not_found and never falls back to a readable HEAD", async () => {
    const a = repo(1);
    expect(git(a.dir, "rev-parse", "HEAD")).toBe(a.head);
    expect(await refusedCode(a.dir, "feat-missing")).toBe("branch_not_found");
  });

  it("Guard 4: local main, master and .x refs exist, and naming one is still branch_name_invalid", async () => {
    const a = repo(1);
    git(a.dir, "branch", "master");
    writeFileSync(join(a.dir, ".git", "refs", "heads", ".x"), `${a.head}\n`);
    for (const name of ["main", "master", ".x"]) expect(await refusedCode(a.dir, name), name).toBe("branch_name_invalid");
  });

  it("a workspace that is not a git repository is not approvable", async () => {
    const empty = mkdtempSync(join(tmpdir(), "gate-deps-nogit-"));
    roots.push(empty);
    expect(await refusedCode(empty)).toBe("git_dir_not_plain");
  });

  it("ADR-309 9b: a planted .git/commondir naming another repository does not redirect the bound sha (control: git itself is redirected)", async () => {
    const a = repo(1);
    const b = repo(2);
    writeFileSync(join(a.dir, ".git", "commondir"), `${join(b.dir, ".git")}\n`);
    // Control: git run in the workspace returns the OTHER repository's branch.
    expect(git(a.dir, "rev-parse", "refs/heads/feat-x")).toBe(b.head);
    const before = m.spawns;
    expect(await bindingFor(a.dir)).toEqual({ repo: REPO, headSha: a.head });
    expect(m.spawns).toBe(before);
  });

  it("ADR-309 9b: an inherited server GIT_DIR naming another repository does not redirect the bound sha", async () => {
    const a = repo(1);
    const b = repo(2);
    const saved = process.env.GIT_DIR;
    process.env.GIT_DIR = join(b.dir, ".git");
    try {
      expect(await bindingFor(a.dir)).toEqual({ repo: REPO, headSha: a.head });
    } finally {
      if (saved === undefined) delete process.env.GIT_DIR;
      else process.env.GIT_DIR = saved;
    }
  });

  it("ADR-309 9b: the read spawns no process", async () => {
    const a = repo(1);
    const before = m.spawns;
    await bindingFor(a.dir);
    expect(m.spawns).toBe(before);
  });

  it("ADR-309 9b: a worktree-style .git FILE and a symlinked .git are not approvable, each with the reader's closed code", async () => {
    const file = repo(1);
    const moved = join(mkdtempSync(join(tmpdir(), "gate-deps-moved-")), "git");
    roots.push(moved);
    renameSync(join(file.dir, ".git"), moved);
    writeFileSync(join(file.dir, ".git"), `gitdir: ${moved}\n`);
    expect(await refusedCode(file.dir)).toBe("git_dir_not_plain");

    const link = repo(1);
    const copy = join(mkdtempSync(join(tmpdir(), "gate-deps-copy-")), "git");
    roots.push(copy);
    renameSync(join(link.dir, ".git"), copy);
    symlinkSync(copy, join(link.dir, ".git"));
    expect(await refusedCode(link.dir)).toBe("git_dir_not_plain");
  });

  it("ADR-309 9b: a repository with an unborn HEAD has no such branch: branch_not_found", async () => {
    const dir = mkdtempSync(join(tmpdir(), "gate-deps-unborn-"));
    roots.push(dir);
    git(dir, "init", "-q", "-b", "main");
    expect(await refusedCode(dir)).toBe("branch_not_found");
  });

  it("a branch that cannot be read is not 'not found': a symlinked ref, a 64-hex id and a packed-refs that is not a file keep the reader's code", async () => {
    const a = repo(1);
    const loose = join(a.dir, ".git", "refs", "heads", "feat-x");
    rmSync(loose);
    symlinkSync(join(a.dir, ".git", "refs", "heads", "main"), loose);
    expect(await refusedCode(a.dir)).toBe("ref_invalid");
    rmSync(loose);
    writeFileSync(loose, `${"a".repeat(64)}\n`);
    expect(await refusedCode(a.dir)).toBe("not_hex40");
    rmSync(loose);
    mkdirSync(join(a.dir, ".git", "packed-refs"));
    expect(await refusedCode(a.dir)).toBe("ref_unresolvable");
  });

  it("the refusal names no branch and no path, and the factory itself reports nothing (the gate flow reports it once)", async () => {
    const a = repo(1);
    const err = (await bindingFor(a.dir, "feat-secret-name").catch((e: unknown) => e)) as Error;
    expect(`${err.message} ${JSON.stringify(err)}`).not.toMatch(/feat-secret-name|gate-deps-head/);
    expect(reportSilentFallback).not.toHaveBeenCalled();
    expect(warnSilentFallback).not.toHaveBeenCalled();
  });
});

describe("createApprovalGateDeps: viewerRole", () => {
  it("is 'owner' only for a clean `true`, asked of is_workspace_owner for THIS workspace and user", async () => {
    const { deps, tenant } = makeDeps();
    tenant.rpcAnswer = { data: true, error: null };
    expect(await deps.viewerRole()).toBe("owner");
    expect(tenant.rpcCalls).toEqual([{ fn: "is_workspace_owner", args: { p_workspace_id: WORKSPACE_ID, p_user_id: USER_ID } }]);
  });

  it("is 'member' for false, null and any non-true answer: a clean `false` is a member, every other non-true answer (null, undefined, 'true', 1, an object) is a failed read", async () => {
    const { deps, tenant } = makeDeps();
    tenant.rpcAnswer = { data: false, error: null };
    expect(await deps.viewerRole()).toBe("member");
    for (const data of [null, undefined, "true", 1, { owner: true }]) {
      tenant.rpcAnswer = { data, error: null };
      await expect(deps.viewerRole(), String(data)).rejects.toMatchObject({ message: "viewer role read failed", code: "not_boolean" });
    }
  });

  it("a null tenant (a denied principal) is a failed read, never a silent member", async () => {
    const { deps } = makeDeps({ tenantClient: async () => null as never });
    await expect(deps.viewerRole()).rejects.toMatchObject({ message: "viewer role read failed", code: "no_tenant" });
  });

  it("a read error is thrown (the gate reports it and shows the read-only card); it is never an owner", async () => {
    const { deps, tenant } = makeDeps();
    tenant.rpcAnswer = { data: true, error: { code: "XX000" } };
    await expect(deps.viewerRole()).rejects.toThrow();
  });
});

describe("createApprovalGateDeps: the flag seam", () => {
  it("the default isEnabled reads the REAL approval-queue flag with the user and the workspace", async () => {
    m.getRuntimeFlag.mockResolvedValue(true);
    const { deps } = makeDeps();
    expect(await deps.isEnabled()).toBe(true);
    expect(m.getRuntimeFlag).toHaveBeenCalledWith("approval-queue", expect.objectContaining({ userId: USER_ID, orgId: WORKSPACE_ID }));
  });

  it("the default is OFF when the flag is off or unreadable (never on by default)", async () => {
    m.getRuntimeFlag.mockResolvedValue(false);
    expect(await makeDeps().deps.isEnabled()).toBe(false);
    m.getRuntimeFlag.mockRejectedValue(new Error("flagsmith down"));
    expect(await makeDeps().deps.isEnabled()).toBe(false);
  });

  it("an injected isEnabled replaces the flag read", async () => {
    const { deps } = makeDeps({ isEnabled: async () => true });
    expect(await deps.isEnabled()).toBe(true);
    expect(m.getRuntimeFlag).not.toHaveBeenCalled();
  });
});

describe("createApprovalGateDeps: onRequested", () => {
  it("pushes only for a NEW request the database said to notify about, with the workspace and the expiry", async () => {
    const notifyRequested = vi.fn(async () => true);
    const { deps } = makeDeps({ notifyRequested });
    await deps.onRequested!({ approvalId: "ap", created: true, notify: true, expiresAt: "2026-11-01T00:00:00Z" });
    expect(notifyRequested).toHaveBeenCalledWith("ap", WORKSPACE_ID, "2026-11-01T00:00:00Z");
    await deps.onRequested!({ approvalId: "ap", created: false, notify: true, expiresAt: "x" });
    await deps.onRequested!({ approvalId: "ap", created: true, notify: false, expiresAt: "x" });
    expect(notifyRequested).toHaveBeenCalledTimes(1);
  });

  it("a dispatch that reaches nobody throws, so the gate reports approval-notify-failed", async () => {
    const { deps } = makeDeps({ notifyRequested: async () => false });
    await expect(deps.onRequested!({ approvalId: "ap", created: true, notify: true, expiresAt: "x" })).rejects.toThrow();
  });
});

// ---------------------------------------------------------------------------
// The gate composed with the REAL kb_share_create handler over ONE grants object (what agent-runner wires).
// ---------------------------------------------------------------------------

describe("composed: factory deps -> gate -> the real kb_share_create handler, over one shared grants object", () => {
  const input = { documentPath: "knowledge-base/pricing/q4.md" };

  /** A database that already holds an APPROVED live row for this exact action: the gate consumes it in submit and releases. */
  function approvedDb(workspaceId: string) {
    const action = canonicalizeAction(TOOLS.kbShareCreate, input, undefined);
    const hash = computeActionHash({ toolName: TOOLS.kbShareCreate, workspaceId, conversationId: CONVERSATION_ID, action });
    return rpcRecorder((fn) => {
      if (fn === "create_approval_request") {
        return {
          data: {
            approval: {
              id: "ap-1",
              workspace_id: workspaceId,
              conversation_id: CONVERSATION_ID,
              requested_by_user_id: USER_ID,
              tool_name: TOOLS.kbShareCreate,
              action_sha256: hash,
              status: "approved",
              expires_at: new Date(Date.now() + 3600_000).toISOString(),
              created_at: new Date().toISOString(),
            },
            created: false,
            request_count: 2,
            notify: false,
          },
          error: null,
        };
      }
      if (fn === "consume_approval") return { data: { consumed: true }, error: null };
      throw new Error(`unexpected rpc ${fn}`);
    });
  }

  const run = (deps: ReturnType<typeof makeDeps>["deps"]) =>
    runApprovalGate({
      toolName: TOOLS.kbShareCreate,
      toolInput: { ...input },
      callSignal: undefined,
      controllerSignal: new AbortController().signal,
      userId: USER_ID,
      conversationId: CONVERSATION_ID,
      approval: deps,
      sendToClient: () => true,
      reserveSlot: () => true,
      hold: async (_id, _s, wait) => wait(),
      allow: (i) => ({ behavior: "allow", updatedInput: i }),
      logDecision: () => {},
    });

  const kbCreate = (grants: ExecutionGrants) =>
    (buildKbShareTools({ serviceClient: {} as never, userId: USER_ID, kbRoot: "/k", baseUrl: "https://app.test", grants }) as unknown as Array<{
      name: string;
      handler: (a: Record<string, unknown>) => Promise<{ content: Array<{ text: string }>; isError?: boolean }>;
    }>).find((t) => t.name === "kb_share_create")!.handler;

  beforeEach(() => {
    m.createShare.mockReset().mockResolvedValue({ ok: true, token: "t", url: "/shared/t", documentPath: input.documentPath, size: 1 });
  });

  it("approved in W1 and still in W1: the gate allows, the handler (same object) runs once, and a second identical call is refused", async () => {
    const db = approvedDb(WORKSPACE_ID);
    const { deps, grants } = makeDeps({ serviceClient: () => db.client, isEnabled: async () => true });
    const verdict = await run(deps);
    expect(verdict).toMatchObject({ behavior: "allow" });
    expect(db.calls.map((c) => c.fn)).toEqual(["create_approval_request", "consume_approval"]);

    const handler = kbCreate(grants);
    const first = await handler({ ...input });
    expect(first.isError).toBeUndefined();
    expect(m.createShare).toHaveBeenCalledTimes(1);
    expect(m.createShare.mock.calls[0][2]).toBe(WORKSPACE_ID);
    expect((await handler({ ...input })).isError).toBe(true);
    expect(m.createShare).toHaveBeenCalledTimes(1);
  });

  it("approved in W1 but the active workspace moved to W2: the handler refuses (this fails if the factory built its own grants object)", async () => {
    const db = approvedDb(WORKSPACE_ID);
    const { deps, grants } = makeDeps({ serviceClient: () => db.client, isEnabled: async () => true });
    expect(await run(deps)).toMatchObject({ behavior: "allow" });
    m.currentWorkspace.value = OTHER_WORKSPACE_ID;
    const res = await kbCreate(grants)({ ...input });
    expect(res.isError).toBe(true);
    expect(JSON.parse(res.content[0].text)).toMatchObject({ code: "workspace_changed", status: 409 });
    expect(m.createShare).not.toHaveBeenCalled();
    // The handler's object IS the one the gate turned enforcing.
    expect(grants.enforcing).toBe(true);
  });

  it("the consume verdict decides: a database that refuses the consume yields a deny and writes no grant", async () => {
    const base = approvedDb(WORKSPACE_ID);
    const client: ApprovalRpcClient = {
      rpc: async (fn, args) => (fn === "consume_approval" ? { data: { consumed: false, reason: "hash_mismatch" }, error: null } : base.client.rpc(fn, args)),
    };
    const { deps, grants } = makeDeps({ serviceClient: () => client, isEnabled: async () => true });
    const verdict = await run(deps);
    expect(verdict).toMatchObject({ behavior: "deny" });
    expect(verdict).not.toEqual({ behavior: "deny", message: APPROVAL_UNAVAILABLE_DENY });
    expect(grants.size()).toBe(0);
    expect(m.createShare).not.toHaveBeenCalled();
  });
});

describe("createApprovalGateDeps: the DEFAULT clients (no test seam injected)", () => {
  // No serviceClient / tenantClient / notifyRequested: this is the production wiring.
  const bare = () => makeDeps({ serviceClient: undefined, tenantClient: undefined, notifyRequested: undefined });

  it("the default tenant client is getFreshTenantClient(userId): the USER id, never the workspace id", async () => {
    const { deps } = bare();
    expect(await deps.viewerRole()).toBe("owner");
    expect(m.getFreshTenantClient).toHaveBeenCalledTimes(1);
    expect(m.getFreshTenantClient).toHaveBeenCalledWith(USER_ID);
    expect(m.getFreshTenantClient).not.toHaveBeenCalledWith(WORKSPACE_ID);
    // And it is the tenant client that answered the owner question, with both ids in their own slots.
    expect(m.tenantRpc).toHaveBeenCalledWith("is_workspace_owner", { p_workspace_id: WORKSPACE_ID, p_user_id: USER_ID });
    expect(m.createServiceClient).not.toHaveBeenCalled();
  });

  it("the default service client is createServiceClient (service role), never the tenant client", async () => {
    const { deps } = bare();
    expect(await deps.consume({ id: "x-id", hash: HASH, conversationId: CONVERSATION_ID })).toEqual({ consumed: true });
    expect(m.createServiceClient).toHaveBeenCalledTimes(1);
    expect(m.serviceRpc).toHaveBeenCalledWith("consume_approval", { p_id: "x-id", p_hash: HASH, p_conversation: CONVERSATION_ID });
    expect(m.tenantRpc).not.toHaveBeenCalled();
    expect(m.getFreshTenantClient).not.toHaveBeenCalled();
    // One client per gate (memoized): a second RPC does not build another.
    await deps.consume({ id: "y-id", hash: HASH, conversationId: CONVERSATION_ID });
    expect(m.createServiceClient).toHaveBeenCalledTimes(1);
  });

  it("the default notifier forwards a newly created request to the real notify path with the approval id, the workspace id and the expiry", async () => {
    const { deps } = bare();
    const expiresAt = "2030-01-01T00:00:00.000Z";
    await deps.onRequested!({ approvalId: "x-id", created: true, notify: true, expiresAt });
    expect(m.notifyApprovalRequested).toHaveBeenCalledTimes(1);
    expect(m.notifyApprovalRequested).toHaveBeenCalledWith("x-id", WORKSPACE_ID, expiresAt);
  });

  it("the default notifier does not push a re-ask or a coalesced request, and a undelivered push is reported as a throw", async () => {
    const { deps } = bare();
    await deps.onRequested!({ approvalId: "x-id", created: false, notify: true, expiresAt: "2030-01-01T00:00:00.000Z" });
    await deps.onRequested!({ approvalId: "x-id", created: true, notify: false, expiresAt: "2030-01-01T00:00:00.000Z" });
    expect(m.notifyApprovalRequested).not.toHaveBeenCalled();
    m.notifyApprovalRequested.mockImplementationOnce(async () => false);
    await expect(deps.onRequested!({ approvalId: "x-id", created: true, notify: true, expiresAt: "2030-01-01T00:00:00.000Z" })).rejects.toThrow();
  });
});
