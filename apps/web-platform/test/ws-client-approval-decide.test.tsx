/**
 * #14596 — `sendApprovalDecide` of the REAL chat hook: the Owner's decision goes over HTTP, never as a socket frame, and the
 * card changes only from the server's answer. (`chat-surface-approval.test.tsx` runs on a mock of the hook.)
 */
import { afterEach, beforeEach, describe, expect, it, vi, type Mock } from "vitest";
import { act, renderHook, waitFor } from "@testing-library/react";
import { canonicalizeAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { APPROVAL_ID, CONVERSATION_ID, SAMPLES, TOOLS } from "./approval/fixtures";

vi.mock("@/lib/client-observability", () => ({ reportSilentFallback: vi.fn(), warnSilentFallback: vi.fn() }));
vi.mock("@/lib/supabase/client", () => ({
  createClient: () => ({ auth: { getSession: async () => ({ data: { session: { access_token: "synthetic-token" } } }) } }),
}));

let ws: MockWebSocket | null = null;
class MockWebSocket {
  static OPEN = 1;
  static CONNECTING = 0;
  static CLOSING = 2;
  static CLOSED = 3;
  onopen: ((ev: Event) => void) | null = null;
  onmessage: ((ev: MessageEvent) => void) | null = null;
  onclose: ((ev: CloseEvent) => void) | null = null;
  onerror: ((ev: Event) => void) | null = null;
  send = vi.fn();
  close = vi.fn();
  readyState = MockWebSocket.OPEN;
  constructor() {
    ws = this;
    queueMicrotask(() => this.onopen?.(new Event("open")));
  }
}
const deliver = (msg: unknown) => act(() => ws?.onmessage?.(new MessageEvent("message", { data: JSON.stringify(msg) })));

import { useWebSocket } from "@/lib/ws-client";

const s = SAMPLES[TOOLS.emailSend];
const request = {
  type: "approval_request",
  approvalId: APPROVAL_ID,
  conversationId: CONVERSATION_ID,
  toolName: TOOLS.emailSend,
  view: renderApprovalView(canonicalizeAction(TOOLS.emailSend, s.input, s.server)),
  status: "pending",
  expiresAt: "2099-01-01T00:00:00.000Z",
  requestCount: 1,
  viewerRole: "owner",
  agentWaiting: true,
};
const SHOWN = "ab".repeat(32);
const answer = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const recorded = (outcome: string, status: string) => answer({ outcome, approval: { status, decided_at: "2026-12-24T10:00:00Z" } });

let decide: Mock<(url: string, init?: RequestInit) => Promise<Response>>;
const assign = vi.fn();
let originalWebSocket: typeof globalThis.WebSocket;
let originalLocation: PropertyDescriptor;

beforeEach(() => {
  ws = null;
  assign.mockReset();
  decide = vi.fn(async (_url: string, _init?: RequestInit) => recorded("decided", "approved"));
  vi.stubGlobal("fetch", async (url: string, init?: RequestInit) => (url.includes("/api/approvals/") ? decide(url, init) : answer({ messages: [] })));
  originalWebSocket = globalThis.WebSocket;
  // @ts-expect-error test double
  globalThis.WebSocket = MockWebSocket;
  originalLocation = Object.getOwnPropertyDescriptor(window, "location") as PropertyDescriptor;
  Object.defineProperty(window, "location", { configurable: true, value: { protocol: "http:", host: "localhost:3000", href: "http://localhost:3000/", assign } });
});
afterEach(() => {
  globalThis.WebSocket = originalWebSocket;
  Object.defineProperty(window, "location", originalLocation);
  vi.unstubAllGlobals();
});

async function openWithCard(options: { reactStrictMode?: boolean } = {}) {
  const hook = renderHook(() => useWebSocket(CONVERSATION_ID), options);
  await waitFor(() => expect(ws).not.toBeNull());
  deliver({ type: "auth_ok" });
  deliver({ type: "session_started", conversationId: CONVERSATION_ID });
  await waitFor(() => expect(hook.result.current.realConversationId).toBe(CONVERSATION_ID));
  deliver(request);
  const card = () => hook.result.current.messages.find((m) => m.type === "approval_request");
  await waitFor(() => expect(card()).toMatchObject({ status: "pending", agentWaiting: true }));
  const send = async (over: { decision?: "approve" | "deny"; shownActionSha256?: string } = {}) => {
    let kind: unknown;
    await act(async () => {
      kind = await hook.result.current.sendApprovalDecide({ approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, decision: "approve", ...over });
    });
    return kind;
  };
  return { ...hook, card, send };
}
const socketFrames = () => (ws?.send.mock.calls ?? []).map(([raw]) => (JSON.parse(raw as string) as { type: string }).type);

describe("sendApprovalDecide (real hook)", () => {
  it.each([
    ["Approve", "approve", "decided", "approved"],
    ["Deny", "deny", "decided", "rejected"],
    ["Revoke", "deny", "revoked", "rejected"],
  ] as const)("%s is one POST to the decide route and no socket frame; the card takes the server's answer", async (_name, decision, outcome, status) => {
    const { card, send } = await openWithCard();
    decide.mockImplementation(async () => recorded(outcome, status));
    expect(await send({ decision })).toBe("settled");
    expect(decide).toHaveBeenCalledTimes(1);
    const [url, init] = decide.mock.calls[0] as [string, RequestInit];
    expect(url).toBe(`/api/approvals/${APPROVAL_ID}/decide`);
    expect(init.method).toBe("POST");
    expect(JSON.parse(init.body as string)).toEqual({ decision, uiSurface: "chat" });
    expect(socketFrames()).not.toContain("approval_decide");
    expect(card()).toMatchObject({ status, decideOutcome: outcome, agentWaiting: true });
  });

  it("a vend Approve sends the shown hash unchanged", async () => {
    const { send } = await openWithCard();
    await send({ shownActionSha256: SHOWN });
    expect(JSON.parse((decide.mock.calls[0][1] as RequestInit).body as string)).toEqual({ decision: "approve", shownActionSha256: SHOWN, uiSurface: "chat" });
  });

  it("changes nothing before the answer is there", async () => {
    let finish: (r: Response) => void = () => {};
    const { card, result } = await openWithCard();
    decide.mockImplementation(() => new Promise<Response>((r) => (finish = r)));
    let pending: Promise<unknown> = Promise.resolve();
    act(() => {
      pending = result.current.sendApprovalDecide({ approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, decision: "approve" });
    });
    await waitFor(() => expect(decide).toHaveBeenCalledTimes(1));
    expect(card()).toMatchObject({ status: "pending" });
    await act(async () => {
      finish(recorded("decided", "approved"));
      await pending;
    });
    expect(card()).toMatchObject({ status: "approved" });
  });

  it.each([
    [409, "stale"],
    [403, "broker_off"],
  ])("a %i %s answer marks the pending card with that outcome", async (status, outcome) => {
    const { card, send } = await openWithCard();
    decide.mockImplementation(async () => answer({ outcome }, status));
    expect(await send()).toBe(outcome);
    expect(card()).toMatchObject({ status: "pending", decideOutcome: outcome });
  });

  it("with the socket closed the decision is still sent, and the card makes no claim about the agent's wait", async () => {
    const { card, send } = await openWithCard();
    (ws as MockWebSocket).readyState = MockWebSocket.CLOSED;
    expect(await send()).toBe("settled");
    expect(decide).toHaveBeenCalledTimes(1);
    expect(card()).toMatchObject({ status: "approved", agentWaiting: false, agentWaitUnknown: true });
    // The next frame about the agent is the server's word again.
    deliver({ type: "approval_status", approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "approved", agentWaiting: true });
    await waitFor(() => expect(card()).toMatchObject({ agentWaiting: true, agentWaitUnknown: undefined }));
  });

  it("the agent's own frame can come first: the card stays consumed", async () => {
    const { card, send } = await openWithCard();
    decide.mockImplementation(async () => {
      deliver({ type: "approval_status", approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, status: "consumed", agentWaiting: false });
      return recorded("decided", "approved");
    });
    await send();
    expect(card()).toMatchObject({ status: "consumed", decideOutcome: "decided" });
  });

  it("an answer that is not confirmed changes nothing and stays on the page", async () => {
    const { card, send } = await openWithCard();
    decide.mockImplementation(async () => answer({ error: "Not found" }, 404));
    expect(await send()).toBe("failed");
    expect(card()).toMatchObject({ status: "pending" });
    expect((card() as { decideOutcome?: unknown }).decideOutcome).toBeUndefined();
    expect(assign).not.toHaveBeenCalled();
  });

  it("signed out: the chat goes to the sign-in page, which leads back to this request, and the card stays pending", async () => {
    const { card, send } = await openWithCard();
    decide.mockImplementation(async () => answer({ error: "Unauthorized" }, 401));
    expect(await send()).toBe("signed_out");
    expect(assign).toHaveBeenCalledWith(`/login?redirectTo=${encodeURIComponent(`/dashboard/approvals/${APPROVAL_ID}`)}`);
    expect(card()).toMatchObject({ status: "pending" });
  });

  it("an answer that arrives after the chat was left changes nothing, also when it says signed out", async () => {
    let finish: (r: Response) => void = () => {};
    const { result, unmount } = await openWithCard();
    decide.mockImplementation(() => new Promise<Response>((r) => (finish = r)));
    const pending = result.current.sendApprovalDecide({ approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID, decision: "approve" });
    await waitFor(() => expect(decide).toHaveBeenCalledTimes(1));
    unmount();
    finish(answer({ error: "Unauthorized" }, 401));
    await pending;
    expect(assign).not.toHaveBeenCalled();
  });

  it("an effect that ran, was cleaned up and ran again still takes the answer (StrictMode)", async () => {
    const { card, send } = await openWithCard({ reactStrictMode: true });
    expect(await send()).toBe("settled");
    expect(card()).toMatchObject({ status: "approved" });
  });

  it("an answer for a request that is not on screen adds no card", async () => {
    const { result, card } = await openWithCard();
    const before = result.current.messages.length;
    await act(async () => {
      await result.current.sendApprovalDecide({ approvalId: "00000000-0000-4000-8000-0000000000cc", conversationId: "00000000-0000-4000-8000-0000000000dd", decision: "approve" });
    });
    expect(result.current.messages).toHaveLength(before);
    expect(card()).toMatchObject({ status: "pending" });
  });
});
