/**
 * #11637 PR-1 (CTO Q3): a live credential-vend row in a conversation never costs the later approval cards. There is no vend
 * card in PR-1 (`renderApprovalView` throws for it), so `reemitLiveApprovals` skips a vend row with an explicit `continue`
 * before it reads the stored action: no render, no `reattachFailed` op, and the next row's card is still re-sent. The
 * Owner-facing read model (`readStoredApproval`) reads a vend row as `unverifiable` without calling render, even when its
 * hash matches.
 *
 * Drives the REAL `reemitLiveApprovals`, `readStoredApproval` and canonical/hash code; only the DB client, the role read,
 * the flag and `send` are injected. Synthesized data only.
 */
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ report: vi.fn(), render: vi.fn() }));
vi.mock("@/server/approval/ops", async (orig) => ({
  ...(await orig<typeof import("@/server/approval/ops")>()),
  reportApprovalOp: (...a: unknown[]) => h.report(...a),
}));
vi.mock("@/server/approval/render", async (orig) => {
  const real = await orig<typeof import("@/server/approval/render")>();
  return {
    ...real,
    renderApprovalView: (...a: Parameters<typeof real.renderApprovalView>) => {
      h.render(...a);
      return real.renderApprovalView(...a);
    },
  };
});

import { canonicalizeAction, canonicalizeVendAction, computeActionHash } from "@/server/approval/canonical";
import { reemitLiveApprovals } from "@/server/approval/reattach";
import { renderApprovalView } from "@/server/approval/render";
import { readStoredApproval, type StoredApprovalRow } from "@/server/approval/view-model";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { ApprovalRpcClient } from "@/server/approval/service";
import type { WSMessage } from "@/lib/types";
import { CONVERSATION_ID, SHA40, TOOLS, USER_ID, WORKSPACE_ID } from "./fixtures";

type ApprovalFrame = Extract<WSMessage, { type: "approval_request" }>;
const VEND_ROW_ID = "3c1f8a2e-5b7d-4e9a-8c6f-1d2e3f4a5b6c";
const PUSH_ROW_ID = "7a9b0c1d-2e3f-4a5b-8c6d-7e8f9a0b1c2d";

function row(id: string, tool: string, action: unknown, status: "pending" | "approved" = "pending") {
  return {
    id,
    workspace_id: WORKSPACE_ID,
    conversation_id: CONVERSATION_ID,
    requested_by_user_id: USER_ID,
    tool_name: tool,
    action_sha256: computeActionHash({ toolName: tool, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action: action as never }),
    status,
    expires_at: "2099-01-01T00:00:00.000Z",
    decided_at: null,
    decided_by: null,
    consumed_at: null,
    expired_at: null,
    revoked_at: null,
    revoked_by: null,
    unanswered_flagged_at: null,
    created_at: "2026-11-19T10:00:00.000Z",
    canonical_action: action,
  };
}

const vendAction = () =>
  canonicalizeVendAction("git-push", "github.com", {
    repository: "example-org/example-repo",
    updates: [{ ref: "refs/heads/feature-x", old: "0".repeat(40), new: SHA40 }],
    capabilities: ["report-status"],
    push_options: [],
  });
const pushAction = () =>
  canonicalizeAction(TOOLS.pushBranch, { branch: "feature-x", force: false }, { repo: "example-org/example-repo", headSha: SHA40 });

async function reemit(rows: ReturnType<typeof row>[]) {
  const frames: WSMessage[] = [];
  const client: ApprovalRpcClient = {
    rpc: async () => ({ data: rows.map((approval) => ({ approval, request_count: 1 })), error: null }),
  };
  const sent = await reemitLiveApprovals({
    userId: USER_ID,
    conversationId: CONVERSATION_ID,
    workspaceId: WORKSPACE_ID,
    send: (_u, p) => {
      frames.push(p);
      return true;
    },
    client: () => client,
    viewerRole: async () => "owner",
    requesterLabel: async () => "you",
    isEnabled: async () => true,
  });
  return { sent, cards: frames.filter((f): f is ApprovalFrame => f.type === "approval_request") };
}

beforeEach(() => {
  h.report.mockReset();
  h.render.mockReset();
  process.env.SENTRY_USERID_PEPPER = "reattach-vend-row-test-pepper";
});

describe("reemitLiveApprovals with a live vend row ahead of a live push row", () => {
  it("the push card is still re-sent; the vend row sends nothing, renders nothing and reports no op", async () => {
    const { sent, cards } = await reemit([row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()), row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction())]);
    expect(sent).toBe(1);
    expect(cards.map((c) => c.approvalId)).toEqual([PUSH_ROW_ID]);
    expect(cards[0].toolName).toBe(TOOLS.pushBranch);
    expect(cards[0].view).not.toBeNull();
    expect(h.render).toHaveBeenCalledTimes(1);
    expect((h.render.mock.calls[0][0] as { tool: string }).tool).toBe(TOOLS.pushBranch);
    expect(h.report).not.toHaveBeenCalled();
  });

  it("an approved vend row, and a vend row whose stored action is not a vend action, are skipped the same way", async () => {
    const { cards } = await reemit([
      row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction(), "approved"),
      { ...row("9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a", CREDENTIAL_VEND_TOOL, vendAction()), canonical_action: pushAction() },
      row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction(), "approved"),
    ]);
    expect(cards.map((c) => c.approvalId)).toEqual([PUSH_ROW_ID]);
    expect(h.report).not.toHaveBeenCalled();
  });

  it("control: a push row whose stored action is a vend action is still a reattachFailed (the skip keys on the row's tool name only)", async () => {
    const { cards } = await reemit([{ ...row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction()), canonical_action: vendAction() }]);
    expect(cards).toHaveLength(0);
    expect(h.report.mock.calls.map((c) => c[0])).toEqual(["reattachFailed"]);
  });
});

describe("readStoredApproval reads a vend row as unverifiable without calling render", () => {
  it("a vend row with a MATCHING hash is unverifiable, and render is never called", () => {
    const r = row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()) as unknown as StoredApprovalRow;
    expect(readStoredApproval(r)).toEqual({ kind: "unverifiable" });
    expect(h.render).not.toHaveBeenCalled();
  });

  it("must-pass: a push row with a matching hash still reads ok and renders", () => {
    const r = row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction()) as unknown as StoredApprovalRow;
    expect(readStoredApproval(r).kind).toBe("ok");
    expect(h.render).toHaveBeenCalledTimes(1);
  });
});

describe("renderApprovalView has no vend card in PR-1", () => {
  it("rendering a vend action throws a static error that names no field value", () => {
    const action = vendAction();
    let thrown: unknown;
    try {
      renderApprovalView(action as never);
    } catch (err) {
      thrown = err;
    }
    expect(thrown).toBeInstanceOf(Error);
    expect((thrown as Error).message).not.toContain("example-repo");
    expect((thrown as Error).message).not.toContain("feature-x");
  });
});
