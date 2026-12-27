/**
 * #11637 PR-3c Phase 3 (AC-L28b, AC-L31a, AC-L31b, AC-SF4, CTO T3, CLO L28(b)/L31(a)-(b), S-F4, R6):
 * Unit tests for production `createBrokerChannelDepsFactory` in `server/credential-broker/channel-deps.ts`.
 * Synthesized UUIDs and fixtures only.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const obs = vi.hoisted(() => ({
  mirrored: [] as Array<[unknown, Record<string, unknown>, string, string]>,
}));
vi.mock("@/server/observability", async (importOriginal) => {
  const claimed = new Set<string>();
  const claim = (k: string, c: string) => (claimed.has(`${k}:${c}`) ? false : (claimed.add(`${k}:${c}`), true));
  return {
    ...(await importOriginal<typeof import("@/server/observability")>()),
    mirrorWithDebounce: (err: unknown, ctx: Record<string, unknown>, key: string, cls: string) => {
      if (claim(key, cls)) obs.mirrored.push([err, ctx, key, cls]);
    },
    __resetMirrorDebounceForTests: () => claimed.clear(),
  };
});

import type { WSMessage } from "@/lib/types";
import { canonicalizeVendAction, computeActionHashWithKey } from "@/server/approval/canonical";
import { deriveApprovalHashKey } from "@/server/approval/hash-key";
import { renderApprovalView } from "@/server/approval/render";
import { ApprovalServiceError, type ApprovalRpcClient, type RpcResult } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { createBrokerChannelDepsFactory, CHANNEL_DEP_FAILURE_CODES } from "@/server/credential-broker/channel-deps";
import {
  VEND_CONSUME_DEADLINE_MS,
  VEND_CREATE_DEADLINE_MS,
  VEND_FLAG_READ_DEADLINE_MS,
  VEND_LIST_DEADLINE_MS,
  VEND_WEB_READ_DEADLINE_MS,
} from "@/server/credential-broker/vend-limits";
import { __resetMirrorDebounceForTests } from "@/server/observability";
import { stripComments } from "../approval/source-scan";
import { restVend } from "../helpers/vend-rest-fixture";

const APP = join(__dirname, "..", "..");

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const SESSION_ID = id(1);
const WS = id(2);
const CONV = id(3);
const USER = id(4);
const FOREIGN_CONV = id(99);
const FOREIGN_WS = id(98);
const FOREIGN_USER = id(97);
const APPROVAL_ID = id(10);
const OTHER_APPROVAL_ID = id(11);
const HASH = "a".repeat(64);
const KEY = deriveApprovalHashKey("channel-deps-test-" + "synthesized-pepper");

const BINDING = {
  sessionId: SESSION_ID,
  workspaceId: WS,
  conversationId: CONV,
  requesterUserId: USER,
};

const REST_REQ = {
  kind: "rest",
  host: "api.github.com",
  fields: restVend({ endpoint: "pull-request", repository: "acme/widgets" }).fields,
  bodyBytes: restVend({ endpoint: "pull-request", repository: "acme/widgets" }).bodyBytes,
};

const OFF_ALLOWLIST_REQ = {
  kind: "rest",
  host: "api.github.com",
  fields: restVend({ endpoint: "pull-request", repository: "other-org/secrets" }).fields,
  bodyBytes: restVend({ endpoint: "pull-request", repository: "other-org/secrets" }).bodyBytes,
};

function makeHarness(overrides: {
  allowedRepositories?: readonly string[];
  serviceClient?: () => ApprovalRpcClient;
  rpc?: (fn: string, args?: Record<string, unknown>) => Promise<RpcResult>;
  readFlag?: (workspaceId: string) => Promise<{ on: true } | { on: false; subreason: "off" | "read-failed" | "fell-back" | "no-workspace" }>;
  readWebAccess?: (userId: string, workspaceId: string) => Promise<boolean>;
  viewerRole?: (userId: string, workspaceId: string) => Promise<"owner" | "member">;
  notifyRequested?: (approvalId: string, workspaceId: string, expiresAt: string | null) => Promise<boolean>;
} = {}) {
  const rpcCalls: Array<{ fn: string; args?: Record<string, unknown> }> = [];
  const sent: Array<{ userId: string; payload: WSMessage }> = [];
  const auditVended: unknown[] = [];
  const auditRefused: unknown[] = [];
  const rpcClient: ApprovalRpcClient = {
    rpc: (fn, args) => {
      rpcCalls.push({ fn, args });
      return (overrides.rpc ?? (async () => ({ data: [], error: null })))(fn, args);
    },
  };
  const notifyRequested = vi.fn(overrides.notifyRequested ?? (async () => true));
  const factory = createBrokerChannelDepsFactory({
    allowedRepositories: overrides.allowedRepositories ?? ["acme/widgets"],
    sendToClient: (u, p) => {
      sent.push({ userId: u, payload: p });
      return true;
    },
    readFlag: overrides.readFlag ?? (async () => ({ on: true as const })),
    readWebAccess: overrides.readWebAccess ?? (async () => true),
    serviceClient: overrides.serviceClient ?? (() => rpcClient),
    actionHashKey: () => KEY,
    viewerRole: overrides.viewerRole ?? (async () => "owner" as const),
    notifyRequested,
    audit: {
      vended: (f) => {
        auditVended.push(f);
      },
      refused: (f) => {
        auditRefused.push(f);
      },
    },
  });
  return { deps: factory(BINDING), rpcCalls, sent, auditVended, auditRefused, notifyRequested };
}

beforeEach(() => {
  obs.mirrored.length = 0;
  __resetMirrorDebounceForTests();
});

afterEach(() => {
  vi.useRealTimers();
});

describe("CLO B-7/L28(b): listLive binds to conversationId, workspaceId, requesterUserId, and CREDENTIAL_VEND_TOOL only", () => {
  it("filters out non-vend tools, foreign conversations, foreign workspaces, and foreign requested_by_user_id, and projects via projectLiveApproval", async () => {
    const makeRow = (over: Record<string, unknown>) => ({
      approval: {
        id: APPROVAL_ID,
        workspace_id: WS,
        conversation_id: CONV,
        requested_by_user_id: USER,
        tool_name: CREDENTIAL_VEND_TOOL,
        action_sha256: HASH,
        status: "approved",
        expires_at: "2026-12-16T12:00:00Z",
        decided_at: "2026-12-15T12:00:00Z",
        decided_by: id(50),
        consumed_at: null,
        expired_at: null,
        revoked_at: null,
        revoked_by: null,
        unanswered_flagged_at: null,
        created_at: "2026-12-15T11:00:00Z",
        canonical_action: { secret: "must-not-cross-wire" },
        ...over,
      },
      request_count: 2,
    });

    const { deps, rpcCalls } = makeHarness({
      rpc: async () => ({
        data: [
          makeRow({ id: APPROVAL_ID }),
          makeRow({ id: OTHER_APPROVAL_ID, tool_name: "mcp__soleur_platform__github_push_branch" }),
          makeRow({ id: id(12), conversation_id: FOREIGN_CONV }),
          makeRow({ id: id(13), workspace_id: FOREIGN_WS }),
          makeRow({ id: id(14), requested_by_user_id: FOREIGN_USER }),
        ],
        error: null,
      }),
    });

    const rows = await deps.listLive();
    expect(rpcCalls).toEqual([{ fn: "list_live_approvals", args: { p_conversation: CONV } }]);
    expect(rows).toEqual([
      {
        approval: {
          id: APPROVAL_ID,
          workspace_id: WS,
          conversation_id: CONV,
          requested_by_user_id: USER,
          tool_name: CREDENTIAL_VEND_TOOL,
          action_sha256: HASH,
          status: "approved",
        },
        requestCount: 2,
      },
    ]);
    expect(JSON.stringify(rows)).not.toContain("must-not-cross-wire");
  });

  it("reports closed-set channel-dep-failed on non-timeout RPC error and rethrows ApprovalServiceError", async () => {
    const { deps } = makeHarness({
      rpc: async () => ({ data: null, error: { message: "secret pg details", code: "57014" } }),
    });
    await expect(deps.listLive()).rejects.toBeInstanceOf(ApprovalServiceError);
    expect(obs.mirrored).toHaveLength(1);
    expect(obs.mirrored[0][0]).toBeNull();
    expect(obs.mirrored[0][1]).toMatchObject({
      feature: "egress-chain",
      op: "channel-dep-failed",
      tags: { request: "listLive", code: "57014" },
      extra: { conversationId: CONV },
    });
    expect(JSON.stringify(obs.mirrored)).not.toContain("secret pg details");
  });

  it("bounds listLive by VEND_LIST_DEADLINE_MS and does NOT emit channel-dep-failed on timeout", async () => {
    vi.useFakeTimers();
    const { deps } = makeHarness({ rpc: () => new Promise<RpcResult>(() => {}) });
    const p = deps.listLive();
    const handled = p.catch((e) => e);
    await vi.advanceTimersByTimeAsync(VEND_LIST_DEADLINE_MS);
    const err = await handled;
    expect(err).toBeInstanceOf(Error);
    expect(obs.mirrored).toEqual([]);
  });
});

describe("CLO L31(a): audit.vended and audit.refused overwrite session from binding.conversationId", () => {
  it("replaces a hook-sent foreign conversation UUID with binding.conversationId on both vended and refused", () => {
    const { deps, auditVended, auditRefused } = makeHarness();
    deps.audit.vended({ session: FOREIGN_CONV, host: "api.github.com", method: "POST" });
    deps.audit.refused({ session: FOREIGN_CONV, host: "api.github.com", method: "POST", reason: "no-approval" });

    expect(auditVended).toHaveLength(1);
    expect((auditVended[0] as { session?: string }).session).toBe(CONV);
    expect(JSON.stringify(auditVended)).not.toContain(FOREIGN_CONV);

    expect(auditRefused).toHaveLength(1);
    expect((auditRefused[0] as { session?: string }).session).toBe(CONV);
    expect(JSON.stringify(auditRefused)).not.toContain(FOREIGN_CONV);
  });
});

describe("S-F4 / CLO L31(b) / CPO P-3c-2: createVend allowlist, single-object card emit, and consume WS update", () => {
  it("refuses off-allowlist repository BEFORE any RPC and emits zero WS cards", async () => {
    const { deps, rpcCalls, sent, notifyRequested } = makeHarness({ allowedRepositories: ["acme/widgets"] });
    const out = await deps.createVend(OFF_ALLOWLIST_REQ);
    expect(out).toEqual({ ok: false, reason: "invalid-action", subreason: "outside-allowlist" });
    expect(rpcCalls).toHaveLength(0);
    expect(sent).toHaveLength(0);
    expect(notifyRequested).not.toHaveBeenCalled();
  });

  it("emits WS approval_request card from the EXACT canonicalized action and hash persisted on status === 'pending'", async () => {
    const expectedAction = canonicalizeVendAction(REST_REQ.kind, REST_REQ.host, REST_REQ.fields);
    const expectedHash = computeActionHashWithKey(
      { toolName: CREDENTIAL_VEND_TOOL, workspaceId: WS, conversationId: CONV, action: expectedAction },
      KEY,
    );
    const { deps, rpcCalls, sent, notifyRequested } = makeHarness({
      rpc: async (_fn, args) => ({
        data: {
          approval: {
            id: APPROVAL_ID,
            status: "pending",
            tool_name: CREDENTIAL_VEND_TOOL,
            requested_by_user_id: args!.p_requested_by,
            action_sha256: args!.p_action_sha256,
            conversation_id: args!.p_conversation_id,
            expires_at: "2026-12-16T12:00:00Z",
          },
          created: true,
          request_count: 1,
          notify: true,
          expires_at: "2026-12-16T12:00:00Z",
          previous_status: null,
        },
        error: null,
      }),
    });

    const out = await deps.createVend(REST_REQ);
    expect(out).toMatchObject({ ok: true, approvalId: APPROVAL_ID, status: "pending", created: true, notify: true });
    expect(rpcCalls[0].args!.p_action_sha256).toBe(expectedHash);
    expect(rpcCalls[0].args!.p_canonical_action).toEqual(expectedAction);

    // Flush microtasks for non-blocking card emission.
    await new Promise((r) => setTimeout(r, 0));
    expect(sent).toHaveLength(1);
    expect(sent[0].userId).toBe(USER);
    expect(sent[0].payload).toMatchObject({
      type: "approval_request",
      approvalId: APPROVAL_ID,
      conversationId: CONV,
      toolName: CREDENTIAL_VEND_TOOL,
      actionSha256: expectedHash,
      view: renderApprovalView(expectedAction),
      status: "pending",
      agentWaiting: false,
      viewerRole: "owner",
    });
    expect(notifyRequested).toHaveBeenCalledWith(APPROVAL_ID, WS, "2026-12-16T12:00:00Z");
  });

  it("emits ZERO cards and ZERO notifications when createVend returns CTO R4 status === 'approved' (hash-divergence)", async () => {
    const { deps, sent, notifyRequested } = makeHarness({
      rpc: async (_fn, args) => ({
        data: {
          approval: {
            id: APPROVAL_ID,
            status: "approved",
            tool_name: CREDENTIAL_VEND_TOOL,
            requested_by_user_id: args!.p_requested_by,
            action_sha256: args!.p_action_sha256,
            conversation_id: args!.p_conversation_id,
            expires_at: "2026-12-16T12:00:00Z",
          },
          created: false,
          request_count: 2,
          notify: false,
          expires_at: "2026-12-16T12:00:00Z",
          previous_status: null,
        },
        error: null,
      }),
    });

    const out = await deps.createVend(REST_REQ);
    expect(out).toMatchObject({ ok: true, status: "approved" });
    await new Promise((r) => setTimeout(r, 0));
    expect(sent).toHaveLength(0);
    expect(notifyRequested).not.toHaveBeenCalled();
  });

  it("reports channel-dep-failed on createVend approval-unavailable including create-timeout", async () => {
    const { deps } = makeHarness({
      rpc: async () => ({ data: null, error: { message: "pg dead", code: "57P03" } }),
    });
    const out = await deps.createVend(REST_REQ);
    expect(out).toEqual({ ok: false, reason: "approval-unavailable", subreason: "rpc_error:57P03" });
    expect(obs.mirrored).toHaveLength(1);
    expect(obs.mirrored[0][1]).toMatchObject({
      op: "channel-dep-failed",
      tags: { request: "createVend", code: "57P03" },
    });

    obs.mirrored.length = 0;
    __resetMirrorDebounceForTests();
    vi.useFakeTimers();
    const h2 = makeHarness({ rpc: () => new Promise<RpcResult>(() => {}) });
    const p = h2.deps.createVend(REST_REQ);
    await vi.advanceTimersByTimeAsync(VEND_CREATE_DEADLINE_MS);
    await expect(p).resolves.toEqual({ ok: false, reason: "approval-unavailable", subreason: "create-timeout" });
    expect(CHANNEL_DEP_FAILURE_CODES).toContain("create-timeout");
    expect(obs.mirrored).toHaveLength(1);
    expect(obs.mirrored[0][1]).toMatchObject({
      op: "channel-dep-failed",
      tags: { request: "createVend", code: "create-timeout" },
    });
  });

  it("catches rpc() client-factory throw in consume and createVend, reporting channel-dep-failed and returning fail-closed shapes", async () => {
    const hConsume = makeHarness({
      serviceClient: () => {
        throw new Error("missing service client env secret");
      },
    });
    await expect(hConsume.deps.consume(APPROVAL_ID, HASH)).resolves.toEqual({
      consumed: false,
      reason: "rpc_error",
    });
    expect(hConsume.sent).toEqual([]);
    expect(obs.mirrored).toHaveLength(1);
    expect(obs.mirrored[0][1]).toMatchObject({
      feature: "egress-chain",
      op: "channel-dep-failed",
      tags: { request: "consume", code: "unexpected" },
      extra: { conversationId: CONV },
    });
    expect(JSON.stringify(obs.mirrored)).not.toContain("missing service client env secret");

    obs.mirrored.length = 0;
    __resetMirrorDebounceForTests();
    const hCreate = makeHarness({
      serviceClient: () => {
        throw new Error("missing service client env secret");
      },
    });
    await expect(hCreate.deps.createVend(REST_REQ)).resolves.toEqual({
      ok: false,
      reason: "approval-unavailable",
      subreason: "rpc_error",
    });
    expect(hCreate.sent).toEqual([]);
    expect(obs.mirrored).toHaveLength(1);
    expect(obs.mirrored[0][1]).toMatchObject({
      feature: "egress-chain",
      op: "channel-dep-failed",
      tags: { request: "createVend", code: "unexpected" },
      extra: { conversationId: CONV },
    });
    expect(JSON.stringify(obs.mirrored)).not.toContain("missing service client env secret");
  });

  it("consume validates UUID + 64-hex hash, emits approval_status consumed on success, and reports rpc_error", async () => {
    const { deps, rpcCalls, sent } = makeHarness({
      rpc: async () => ({ data: { consumed: true }, error: null }),
    });
    await expect(deps.consume("not-a-uuid", HASH)).resolves.toEqual({ consumed: false, reason: "bad_request" });
    await expect(deps.consume(APPROVAL_ID, "not-hex")).resolves.toEqual({ consumed: false, reason: "bad_request" });
    expect(rpcCalls).toHaveLength(0);

    const ok = await deps.consume(APPROVAL_ID, HASH);
    expect(ok).toEqual({ consumed: true });
    expect(rpcCalls).toEqual([
      { fn: "consume_approval", args: { p_id: APPROVAL_ID, p_hash: HASH, p_conversation: CONV } },
    ]);
    expect(sent).toEqual([
      {
        userId: USER,
        payload: {
          type: "approval_status",
          approvalId: APPROVAL_ID,
          conversationId: CONV,
          status: "consumed",
          agentWaiting: false,
        },
      },
    ]);

    const hErr = makeHarness({
      rpc: async () => ({ data: null, error: { message: "db error", code: "08006" } }),
    });
    const resErr = await hErr.deps.consume(APPROVAL_ID, HASH);
    expect(resErr).toEqual({ consumed: false, reason: "rpc_error", code: "08006" });
    expect(hErr.sent).toEqual([]);
    expect(obs.mirrored).toHaveLength(1);
    expect(obs.mirrored[0][1]).toMatchObject({
      op: "channel-dep-failed",
      tags: { request: "consume", code: "08006" },
    });
  });

  it("bounds consume by VEND_CONSUME_DEADLINE_MS without emitting channel-dep-failed", async () => {
    vi.useFakeTimers();
    const { deps } = makeHarness({ rpc: () => new Promise<RpcResult>(() => {}) });
    const p = deps.consume(APPROVAL_ID, HASH);
    const handled = p.catch((e) => e);
    await vi.advanceTimersByTimeAsync(VEND_CONSUME_DEADLINE_MS);
    expect(await handled).toBeInstanceOf(Error);
    expect(obs.mirrored).toEqual([]);
  });
});

describe("AC-SF4: readWebAccess uses resolveWebEgressStrict (never latches web-off on transient DB fault)", () => {
  it("source imports resolveWebEgressStrict and never resolveWebEgress", () => {
    const file = "server/credential-broker/channel-deps.ts";
    const code = stripComments(readFileSync(join(APP, file), "utf8"), file);
    expect(code).toContain("resolveWebEgressStrict");
    expect(code).not.toMatch(/\bresolveWebEgress\b(?!Strict)/);
  });

  it("rejects with static error and emits debounced closed-set channel-dep-failed when readWebAccess throws", async () => {
    const { deps } = makeHarness({
      readWebAccess: async () => {
        throw Object.assign(new Error("raw pg fault for user@example.com"), { code: "57P01" });
      },
    });
    await expect(deps.readWebAccess()).rejects.toThrow("web access read failed");
    await expect(deps.readWebAccess()).rejects.toThrow("web access read failed");
    // Debounced per (conversationId, request)
    expect(obs.mirrored).toHaveLength(1);
    expect(obs.mirrored[0][0]).toBeNull();
    expect(obs.mirrored[0][1]).toMatchObject({
      feature: "egress-chain",
      op: "channel-dep-failed",
      tags: { request: "readWebAccess", code: "57P01" },
      extra: { conversationId: CONV },
    });
    expect(CHANNEL_DEP_FAILURE_CODES).toContain("57P01");
    expect(JSON.stringify(obs.mirrored)).not.toContain("user@example.com");
  });

  it("bounds readWebAccess by VEND_WEB_READ_DEADLINE_MS and readFlag by VEND_FLAG_READ_DEADLINE_MS without channel-dep-failed", async () => {
    vi.useFakeTimers();
    const hWeb = makeHarness({ readWebAccess: () => new Promise<boolean>(() => {}) });
    const pWeb = hWeb.deps.readWebAccess().catch((e) => e);
    await vi.advanceTimersByTimeAsync(VEND_WEB_READ_DEADLINE_MS);
    expect(await pWeb).toBeInstanceOf(Error);

    const hFlag = makeHarness({ readFlag: () => new Promise(() => {}) });
    const pFlag = hFlag.deps.readFlag().catch((e) => e);
    await vi.advanceTimersByTimeAsync(VEND_FLAG_READ_DEADLINE_MS);
    expect(await pFlag).toBeInstanceOf(Error);

    expect(obs.mirrored).toEqual([]);
  });
});
