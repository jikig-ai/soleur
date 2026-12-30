/**
 * #11637: a live credential-vend row in a conversation never costs the later approval cards (PR-1, CTO Q3). Since PR-3a the
 * vend row has a card: `reemitLiveApprovals` re-sends it with its bound hash, `readStoredApproval` reads a verified vend row
 * as `ok` with a vend view, and a vend row that does not verify is a `reattachFailed` / `unverifiable`, never a card.
 *
 * Drives the REAL `reemitLiveApprovals`, `readStoredApproval` and canonical/hash code; only the DB client, the role read,
 * the flag and `send` are injected. Synthesized data only.
 */
import { readFileSync, readdirSync } from "node:fs";
import { join, relative } from "node:path";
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
      h.render(...a); // a test can make it throw
      return real.renderApprovalView(...a);
    },
  };
});

import { actionHashText, canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { computeActionHash, hmacActionText } from "@/server/approval/hash-key";
import { enrichApprovalInboxRows } from "@/server/approval/inbox-enrich";
import { reemitLiveApprovals } from "@/server/approval/reattach";
import { renderApprovalView } from "@/server/approval/render";
import { readStoredApproval, type StoredApprovalRow } from "@/server/approval/view-model";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { ApprovalRpcClient } from "@/server/approval/service";
import type { WSMessage } from "@/lib/types";
import { restVend } from "../helpers/vend-rest-fixture";
import { stripComments } from "./source-scan";
import { CONVERSATION_ID, SAMPLES, SHA40, TOOLS, USER_ID, WORKSPACE_ID } from "./fixtures";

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

async function reemit(rows: ReturnType<typeof row>[], vendGate: (workspaceId: string) => Promise<unknown> = async () => ({ on: true })) {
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
    vendGate: vendGate as never,
  });
  return { sent, cards: frames.filter((f): f is ApprovalFrame => f.type === "approval_request") };
}

beforeEach(() => {
  h.report.mockReset();
  h.render.mockReset();
  process.env.SENTRY_USERID_PEPPER = "reattach-vend-row-test-pepper";
});

describe("reemitLiveApprovals re-sends a live vend card (PR-3a) and never costs the later cards", () => {
  it("both cards are re-sent; the vend frame carries its bound hash and a vend view, the push frame carries neither", async () => {
    const { sent, cards } = await reemit([row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()), row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction())]);
    expect(sent).toBe(2);
    expect(cards.map((c) => c.approvalId)).toEqual([VEND_ROW_ID, PUSH_ROW_ID]);
    const [vend, push] = cards;
    expect(vend.toolName).toBe(CREDENTIAL_VEND_TOOL);
    expect(vend.actionSha256).toBe(row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()).action_sha256);
    expect(vend.view?.vend?.kind).toBe("git-push");
    expect(push.actionSha256).toBeUndefined();
    expect(push.view?.vend).toBeUndefined();
    expect(h.report).not.toHaveBeenCalled();
  });

  it("a vend row whose stored action is not a vend action is a reattachFailed, and the next card is still re-sent", async () => {
    const { cards } = await reemit([
      { ...row("9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a", CREDENTIAL_VEND_TOOL, vendAction()), canonical_action: pushAction() },
      row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction(), "approved"),
    ]);
    expect(cards.map((c) => c.approvalId)).toEqual([PUSH_ROW_ID]);
    expect(h.report.mock.calls.map((c) => c[0])).toEqual(["reattachFailed"]);
  });

  it("a vend row whose stored action was changed after hashing is a reattachFailed, never a card", async () => {
    const tampered = { ...vendAction(), fields: { ...vendAction().fields, repository: "example-org/other-repo" } };
    const { cards } = await reemit([{ ...row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()), canonical_action: tampered }]);
    expect(cards).toHaveLength(0);
    expect(h.render).not.toHaveBeenCalled();
    expect(h.report.mock.calls.map((c) => c[0])).toEqual(["reattachFailed"]);
  });

  // #13872 (T28): the view is built from agent text; if that ever throws, one row must not cost the live cards after it.
  it("a vend row whose render throws is one reattachFailed; the cards after it are still sent, and the report holds no body text", async () => {
    const marker = "zq-body-marker";
    const rest = canonicalizeVendAction("rest", "api.github.com", restVend({ bodyText: `{"body":"${marker}"}` }).fields);
    h.render.mockImplementationOnce(() => {
      throw new Error("the vend body cannot be shown");
    });
    const s = SAMPLES[TOOLS.emailSend];
    const { sent, cards } = await reemit([
      row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, rest),
      row(PUSH_ROW_ID, TOOLS.emailSend, canonicalizeAction(TOOLS.emailSend, s.input, s.server)),
    ]);
    expect(cards.map((c) => c.approvalId)).toEqual([PUSH_ROW_ID]);
    expect(sent).toBe(1);
    expect(h.report.mock.calls.map((c) => c[0])).toEqual(["reattachFailed"]);
    expect(h.report.mock.calls[0][2]).toMatchObject({ approvalId: VEND_ROW_ID, toolName: CREDENTIAL_VEND_TOOL, conversationId: CONVERSATION_ID, extra: { cause: "render" } });
    expect(JSON.stringify(h.report.mock.calls.map((c) => [c[0], String(c[1]), c[2]]))).not.toContain(marker);
  });

  it("control: a push row whose stored action is a vend action is still a reattachFailed", async () => {
    const { cards } = await reemit([{ ...row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction()), canonical_action: vendAction() }]);
    expect(cards).toHaveLength(0);
    expect(h.report.mock.calls.map((c) => c[0])).toEqual(["reattachFailed"]);
  });
});

// #11637 PR-3b2 AC-B16 (CTO G10, Phase 8 fork D): no vend card while the broker is off for the row's workspace.
describe("reemitLiveApprovals skips a vend row while the broker is off (AC-B16)", () => {
  it.each([
    [{ on: false, subreason: "off" }],
    [{ on: false, subreason: "read-failed" }],
    [{ on: false, subreason: "fell-back" }],
  ])("flag %j: the vend card is skipped (pending or approved), the push card is still re-sent", async (flag) => {
    const gate = vi.fn(async () => flag);
    const { cards } = await reemit(
      [
        row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()),
        row("9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a", CREDENTIAL_VEND_TOOL, vendAction(), "approved"),
        row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction()),
      ],
      gate,
    );
    expect(cards.map((c) => c.approvalId)).toEqual([PUSH_ROW_ID]);
    // Read once per workspace for the attach, not once per row.
    expect(gate).toHaveBeenCalledTimes(1);
    expect(gate).toHaveBeenCalledWith(WORKSPACE_ID);
    const failed = flag.subreason !== "off";
    expect(h.report.mock.calls.filter((c) => c[0] === "vendFlagReadFailed")).toHaveLength(failed ? 1 : 0);
    expect(h.report.mock.calls.map((c) => c[0]).filter((o) => o !== "vendFlagReadFailed")).toEqual([]);
  });

  it("a gate that throws is a failed read: skipped and reported once", async () => {
    const { cards } = await reemit([row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()), row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction())], async () => {
      throw new Error("flagsmith down");
    });
    expect(cards.map((c) => c.approvalId)).toEqual([PUSH_ROW_ID]);
    expect(h.report.mock.calls.map((c) => c[0])).toEqual(["vendFlagReadFailed"]);
  });

  it("no live vend row: zero flag reads", async () => {
    const gate = vi.fn(async () => ({ on: true }));
    const { cards } = await reemit([row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction())], gate);
    expect(cards).toHaveLength(1);
    expect(gate).not.toHaveBeenCalled();
  });
});

describe("readStoredApproval reads a verified vend row and renders its vend view", () => {
  it("a vend row with a matching hash reads ok, with a vend view", () => {
    const r = row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()) as unknown as StoredApprovalRow;
    const read = readStoredApproval(r);
    expect(read.kind).toBe("ok");
    expect(read.kind === "ok" && read.view.vend?.kind).toBe("git-push");
    expect(h.render).toHaveBeenCalledTimes(1);
  });

  it("a vend row whose hash does not match, or whose action names another tool, is unverifiable and never rendered", () => {
    const base = row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction());
    // CTO F62: each refusal names its cause.
    expect(readStoredApproval({ ...base, action_sha256: "0".repeat(64) } as unknown as StoredApprovalRow)).toEqual({ kind: "unverifiable", cause: "hash-mismatch" });
    expect(readStoredApproval({ ...base, canonical_action: pushAction() } as unknown as StoredApprovalRow)).toEqual({ kind: "unverifiable", cause: "tool-mismatch" });
    expect(readStoredApproval({ ...base, tool_name: TOOLS.pushBranch } as unknown as StoredApprovalRow)).toEqual({ kind: "unverifiable", cause: "tool-mismatch" });
    expect(readStoredApproval({ ...base, canonical_action: { v: 1, tool: CREDENTIAL_VEND_TOOL } } as unknown as StoredApprovalRow)).toEqual({ kind: "unverifiable", cause: "shape" });
    expect(h.render).not.toHaveBeenCalled();
  });

  // #13872 AC2: the row's own hash is recomputed over the changed action, so only the body check inside it can refuse.
  it.each<[string, (f: Record<string, unknown>) => Record<string, unknown>]>([
    ["another body", (f) => ({ ...f, body: '{"body":"Something else."}' })],
    ["one more space in the body", (f) => ({ ...f, body: `${String(f.body)} ` })],
    ["no body (a row from before #13872)", ({ body: _body, ...f }) => f],
  ])("a REST row with %s is unverifiable, also when the outer hash is recomputed", (_name, change) => {
    const good = canonicalizeVendAction("rest", "api.github.com", restVend().fields);
    const ids = { toolName: CREDENTIAL_VEND_TOOL, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID };
    const base = row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, good) as unknown as StoredApprovalRow;
    const resign = (fields: Record<string, unknown>): StoredApprovalRow => {
      const text = JSON.parse(actionHashText({ ...ids, action: good })) as { action: { fields: unknown } };
      expect(JSON.stringify(text)).toContain(String(good.fields.body_sha256));
      text.action.fields = Object.fromEntries(Object.entries(fields).sort(([a], [b]) => (a < b ? -1 : 1)));
      return { ...base, canonical_action: { ...good, fields }, action_sha256: hmacActionText(JSON.stringify(text)) };
    };
    // Control: the re-signing itself is right, so an unchanged row still reads ok.
    expect(readStoredApproval(resign({ ...good.fields })).kind).toBe("ok");
    expect(readStoredApproval(resign(change({ ...good.fields })))).toEqual({ kind: "unverifiable", cause: "shape" });
  });

  it("an unset hash key is key-unavailable, not a shape fault (CTO F62)", () => {
    const r = row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()) as unknown as StoredApprovalRow;
    vi.stubEnv("SENTRY_USERID_PEPPER", "");
    try {
      expect(readStoredApproval(r)).toEqual({ kind: "unverifiable", cause: "key-unavailable" });
    } finally {
      vi.unstubAllEnvs();
    }
  });

  it("must-pass: a push row with a matching hash still reads ok and renders", () => {
    const r = row(PUSH_ROW_ID, TOOLS.pushBranch, pushAction()) as unknown as StoredApprovalRow;
    expect(readStoredApproval(r).kind).toBe("ok");
    expect(h.render).toHaveBeenCalledTimes(1);
  });
});

describe("renderApprovalView builds the vend card (PR-3a)", () => {
  it("a vend action renders the vend view, never the tool-call phrases", () => {
    const v = renderApprovalView(vendAction());
    expect(v.tool).toBe(CREDENTIAL_VEND_TOOL);
    expect(v.vend?.title.map((x) => x.text)).toEqual(["Create branch", "feature-x", "in example-org/example-repo"]);
    expect(v.title).not.toMatch(/^Your agent wants to/);
  });
});

describe("founder-facing readers of a vend row (CPO, W2)", () => {
  const item = (approvalId: string, title: string) => ({ id: `item-${approvalId}`, source: "approval_required", source_ref: { approvalId }, title }) as never;
  const clientOf = (rows: unknown[]) => ({ from: () => ({ select: () => ({ in: async () => ({ data: rows, error: null }) }) }) });

  it("the inbox names a verified vend row with the copy deck's row; an unverifiable one keeps its static title", async () => {
    const good = row(VEND_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction());
    const bad = { ...row(PUSH_ROW_ID, CREDENTIAL_VEND_TOOL, vendAction()), action_sha256: "0".repeat(64) };
    const out = (await enrichApprovalInboxRows(clientOf([good, bad]) as never, [item(VEND_ROW_ID, "static-vend"), item(PUSH_ROW_ID, "static-bad")])) as unknown as {
      title: string;
    }[];
    expect(out[0].title).toBe(
      "Approval needed: push to 1 branch in example-org/example-repo with the GitHub access you connected to Soleur",
    );
    expect(out[1].title).toBe("static-bad");
  });

  const READER = /\b(?:readStoredApproval|verifyStoredApproval)\(|\blistLiveApprovals\(|\bfrom\(\s*["'`]approval_request["'`]|["'`]list_live_approvals["'`]/;
  it.each(["verifyStoredApproval(row)", "readStoredApproval(row)", "from('approval_request')", 'from("approval_request")', "from(`approval_request`)", 'from(\n  "approval_request")', 'rpc("list_live_approvals")'])(
    "the reader pattern sees %j",
    (call) => expect(READER.test(call)).toBe(true),
  );
  // #11637 PR-3b2 (CTO Phase 8 fork A): the decide gate's pre-read is the fourth reader. It reads two scalar columns and
  // renders nothing, so it can never show a vend row; pinned here so a wider select is a visible change.
  it("the decide gate's pre-read selects exactly the tool name and the workspace", () => {
    const src = stripComments(readFileSync(join(__dirname, "..", "..", "server/approval/vend-gate.ts"), "utf8"), "vend-gate.ts");
    expect([...src.matchAll(/\.select\(\s*(["'`])([^"'`]*)\1/g)].map((m) => m[2])).toEqual(["tool_name, workspace_id"]);
    expect(src).not.toMatch(/canonical_action|requested_by_user_id|\.select\(\s*["'`]\*/);
  });

  it("the readers of stored approval rows are exactly the five covered here", () => {
    const root = join(__dirname, "..", "..");
    const walk = (d: string): string[] =>
      readdirSync(d, { withFileTypes: true }).flatMap((e) =>
        e.name === "node_modules" || e.name.startsWith(".") ? [] : e.isDirectory() ? walk(join(d, e.name)) : [join(d, e.name)],
      );
    const readers = ["server", "app", "lib", "components"]
      .flatMap((d) => walk(join(root, d)))
      .filter((f) => /\.tsx?$/.test(f) && !/\.test\.tsx?$/.test(f))
      .filter((f) => {
        const raw = readFileSync(f, "utf8");
        if (!READER.test(raw)) return false; // the parse below is the slow part
        const src = stripComments(raw, f);
        return READER.test(src) && !/export (async )?function (readStoredApproval|verifyStoredApproval|listLiveApprovals)\b/.test(src);
      })
      .map((f) => relative(root, f))
      .sort();
    expect(readers).toEqual([
      "app/(dashboard)/dashboard/approvals/[id]/page.tsx",
      "server/approval/inbox-enrich.ts",
      "server/approval/reattach.ts",
      "server/approval/vend-gate.ts",
      // #11637 PR-3c (CLO L28(b)): production channelDepsFactory listLive reader, strictly filtered to
      // CREDENTIAL_VEND_TOOL + binding.{conversationId,workspaceId,requesterUserId} and renders nothing.
      "server/credential-broker/channel-deps.ts",
    ]);
  });
});
