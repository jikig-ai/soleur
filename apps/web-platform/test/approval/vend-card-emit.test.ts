/**
 * #11637 PR-3c Phase 3 (CPO P-3c-2, CLO L31(b), CTO T3):
 * Unit tests for `server/approval/vend-card-emit.ts`.
 * Verifies all five CPO P-3c-2 WS invariants:
 *   1. `agentWaiting: false` on approval_request and approval_status frames;
 *   2. pending-only emission + bounded `notifyApprovalRequested` strictly when `created && notify`;
 *   3. `renderApprovalView` renders from the exact `VendCanonicalAction` hashed for the row;
 *   4. fail-closed `viewerRole` -> `"member"` on error + `REQUESTER_SELF` strictly behind `isVerifiedRequester`;
 *   5. best-effort non-blocking `approval_status: "consumed"` frame.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const ops = vi.hoisted(() => ({
  reports: [] as Array<[string, unknown, unknown]>,
  markers: [] as Array<[string, Record<string, unknown>]>,
  throwOnMarker: false,
}));
vi.mock("@/server/approval/ops", () => ({
  reportApprovalOp: (key: string, err: unknown, ctx: unknown) => ops.reports.push([key, err, ctx]),
  logApprovalMarker: (marker: string, fields: Record<string, unknown>) => {
    if (ops.throwOnMarker) throw new Error("logger broken");
    ops.markers.push([marker, fields]);
  },
}));

import { REQUESTER_SELF } from "@/lib/approval-copy";
import type { WSMessage } from "@/lib/types";
import { canonicalizeVendAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import {
  emitVendApprovalCardAndNotify,
  emitVendApprovalConsumed,
  type EmitVendApprovalCardArgs,
} from "@/server/approval/vend-card-emit";
import { stripComments } from "./source-scan";

const APP = join(__dirname, "..", "..");
const EMIT_FILE = "server/approval/vend-card-emit.ts";

const USER = "11111111-1111-4111-8111-111111111111";
const OTHER_USER = "99999999-9999-4999-8999-999999999999";
const WS = "22222222-2222-4222-8222-222222222222";
const CONV = "33333333-3333-4333-8333-333333333333";
const APPROVAL_ID = "44444444-4444-4444-8444-444444444444";
const HASH = "a".repeat(64);
const EXPIRES_AT = "2026-12-16T12:00:00Z";

const ACTION = canonicalizeVendAction("rest", "api.github.com", {
  method: "POST",
  repository: "acme/widgets",
  path: "/repos/acme/widgets/pulls",
  query: "",
  body_sha256: "b".repeat(64),
});

function makeArgs(over: Partial<EmitVendApprovalCardArgs> = {}) {
  const sent: Array<{ userId: string; payload: WSMessage }> = [];
  const notifyRequested = vi.fn(async () => true);
  const args: EmitVendApprovalCardArgs = {
    approvalId: APPROVAL_ID,
    conversationId: CONV,
    workspaceId: WS,
    userId: USER,
    requestedByUserId: USER,
    action: ACTION,
    actionSha256: HASH,
    expiresAt: EXPIRES_AT,
    requestCount: 1,
    created: true,
    notify: true,
    viewerRole: vi.fn(async () => "owner" as const),
    sendToClient: vi.fn((userId: string, payload: WSMessage) => {
      sent.push({ userId, payload });
      return true;
    }),
    notifyRequested,
    ...over,
  };
  return { args, sent, notifyRequested };
}

beforeEach(() => {
  ops.reports.length = 0;
  ops.markers.length = 0;
  ops.throwOnMarker = false;
});

afterEach(() => {
  vi.useRealTimers();
});

describe("emitVendApprovalCardAndNotify (CPO P-3c-2)", () => {
  it("emits approval_request with agentWaiting: false, exact actionSha256, rendered view, REQUESTER_SELF, marker, and push when created && notify", async () => {
    const { args, sent, notifyRequested } = makeArgs();
    await emitVendApprovalCardAndNotify(args);

    expect(sent).toHaveLength(1);
    expect(sent[0]).toEqual({
      userId: USER,
      payload: {
        type: "approval_request",
        approvalId: APPROVAL_ID,
        conversationId: CONV,
        toolName: CREDENTIAL_VEND_TOOL,
        actionSha256: HASH,
        view: renderApprovalView(ACTION),
        status: "pending",
        expiresAt: EXPIRES_AT,
        requestCount: 1,
        viewerRole: "owner",
        agentWaiting: false,
        requester: REQUESTER_SELF,
      },
    });
    expect(ops.markers).toEqual([
      [
        "SOLEUR_APPROVAL_REQUESTED",
        {
          approval_id: APPROVAL_ID,
          tool: CREDENTIAL_VEND_TOOL,
          conversation_id: CONV,
          created: true,
          request_count: 1,
        },
      ],
    ]);
    expect(notifyRequested).toHaveBeenCalledTimes(1);
    expect(notifyRequested).toHaveBeenCalledWith(APPROVAL_ID, WS, EXPIRES_AT);
    expect(ops.reports).toEqual([]);
  });

  it("fails closed viewerRole to 'member' and reports viewerRoleFailed when viewerRole() throws", async () => {
    const { args, sent } = makeArgs({
      viewerRole: vi.fn(async () => {
        throw new Error("db timeout");
      }),
    });
    await emitVendApprovalCardAndNotify(args);

    expect(sent).toHaveLength(1);
    expect(sent[0].payload).toMatchObject({
      type: "approval_request",
      viewerRole: "member",
      agentWaiting: false,
    });
    expect(ops.reports).toHaveLength(1);
    expect(ops.reports[0][0]).toBe("viewerRoleFailed");
  });

  it("omits requester key when isVerifiedRequester is false (different userId vs requestedByUserId)", async () => {
    const { args, sent } = makeArgs({ userId: USER, requestedByUserId: OTHER_USER });
    await emitVendApprovalCardAndNotify(args);

    expect(sent).toHaveLength(1);
    expect("requester" in sent[0].payload).toBe(false);
  });

  it.each([
    [false, true],
    [true, false],
    [false, false],
  ])("does NOT call notifyRequested when created=%s, notify=%s", async (created, notify) => {
    const { args, sent, notifyRequested } = makeArgs({ created, notify });
    await emitVendApprovalCardAndNotify(args);

    expect(sent).toHaveLength(1);
    expect(notifyRequested).not.toHaveBeenCalled();
  });

  it("reports notifyFailed when notifyRequested returns false or throws", async () => {
    const { args: a1 } = makeArgs({ notifyRequested: vi.fn(async () => false) });
    await emitVendApprovalCardAndNotify(a1);
    expect(ops.reports.map((r) => r[0])).toEqual(["notifyFailed"]);

    ops.reports.length = 0;
    const { args: a2 } = makeArgs({
      notifyRequested: vi.fn(async () => {
        throw new Error("push down");
      }),
    });
    await emitVendApprovalCardAndNotify(a2);
    expect(ops.reports.map((r) => r[0])).toEqual(["notifyFailed"]);
  });

  it("bounds notifyRequested by onRequestedDeadlineMs and reports notifyFailed timeout without hanging", async () => {
    vi.useFakeTimers();
    const { args } = makeArgs({
      notifyRequested: vi.fn(() => new Promise<boolean>(() => {})),
      onRequestedDeadlineMs: 500,
    });
    const p = emitVendApprovalCardAndNotify(args);
    await vi.advanceTimersByTimeAsync(500);
    await p;

    expect(ops.reports).toHaveLength(1);
    expect(ops.reports[0][0]).toBe("notifyFailed");
    expect(ops.reports[0][2]).toMatchObject({ extra: { channel: "onRequested", cause: "timeout" } });
  });

  it("bounds viewerRole() by viewerRoleDeadlineMs, falls back to 'member', and still delivers WS card and push", async () => {
    vi.useFakeTimers();
    let rejectLate!: (err: Error) => void;
    const { args, sent, notifyRequested } = makeArgs({
      viewerRole: vi.fn(
        () =>
          new Promise<"owner" | "member">((_resolve, reject) => {
            rejectLate = reject;
          }),
      ),
      viewerRoleDeadlineMs: 250,
    });

    const p = emitVendApprovalCardAndNotify(args);
    await vi.advanceTimersByTimeAsync(250);
    await p;

    // Late rejection after race settlement must be absorbed without unhandledRejection.
    rejectLate(new Error("late db failure"));
    await Promise.resolve();

    expect(sent).toHaveLength(1);
    expect(sent[0].payload).toMatchObject({
      type: "approval_request",
      viewerRole: "member",
      agentWaiting: false,
    });
    expect(notifyRequested).toHaveBeenCalledTimes(1);
    expect(ops.reports).toHaveLength(1);
    expect(ops.reports[0][0]).toBe("viewerRoleFailed");
    expect(ops.reports[0][2]).toMatchObject({ extra: { cause: "timeout", code: "role_read_timeout" } });
  });

  it("never throws when logApprovalMarker throws, and still delivers WS card and push", async () => {
    ops.throwOnMarker = true;
    const { args, sent, notifyRequested } = makeArgs();
    await expect(emitVendApprovalCardAndNotify(args)).resolves.toBeUndefined();
    expect(sent).toHaveLength(1);
    expect(notifyRequested).toHaveBeenCalledTimes(1);
  });

  it("catches sendToClient throws and reports notifyFailed without throwing", async () => {
    const { args } = makeArgs({
      sendToClient: vi.fn(() => {
        throw new Error("socket broken");
      }),
    });
    await expect(emitVendApprovalCardAndNotify(args)).resolves.toBeUndefined();
    expect(ops.reports.some((r) => r[0] === "notifyFailed")).toBe(true);
  });
});

describe("emitVendApprovalConsumed (CPO P-3c-2 invariant 5)", () => {
  it("emits approval_status consumed with agentWaiting: false to a.userId", () => {
    const sent: Array<{ userId: string; payload: WSMessage }> = [];
    emitVendApprovalConsumed({
      approvalId: APPROVAL_ID,
      conversationId: CONV,
      workspaceId: WS,
      userId: USER,
      sendToClient: (u, p) => {
        sent.push({ userId: u, payload: p });
        return true;
      },
    });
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
  });

  it("never throws when sendToClient throws, reporting notifyFailed instead", () => {
    expect(() =>
      emitVendApprovalConsumed({
        approvalId: APPROVAL_ID,
        conversationId: CONV,
        workspaceId: WS,
        userId: USER,
        sendToClient: () => {
          throw new Error("ws fail");
        },
      }),
    ).not.toThrow();
    expect(ops.reports.map((r) => r[0])).toEqual(["notifyFailed"]);
  });
});

describe("boundary pin on vend-card-emit.ts", () => {
  it("has zero ws-handler, decide, or createServiceClient imports", () => {
    const code = stripComments(readFileSync(join(APP, EMIT_FILE), "utf8"), EMIT_FILE);
    expect(code).not.toMatch(/ws-handler|["']\.\/decide["']|createServiceClient|getServiceClient/);
  });
});
