/**
 * #4672 task 3.1: the chat thread renders the durable approval card, sends the Owner's decision through the hook's
 * `sendApprovalDecide`, and a pending approval the agent is still waiting on counts as "awaiting user input" (the
 * "Still working…" narration is suppressed, exactly like a review gate).
 */
import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import type { DomainLeaderId } from "@/server/domain-leaders";
import type { ChatMessage } from "@/lib/chat-state-machine";
import { createUseTeamNamesMock } from "./mocks/use-team-names";
import { createWebSocketMock } from "./mocks/use-websocket";
import { APPROVAL_COPY, APPROVAL_STATE_COPY } from "@/lib/approval-copy";
import { canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { SAMPLES, TOOLS } from "./approval/fixtures";
import { restVend } from "./helpers/vend-rest-fixture";

let wsReturn = createWebSocketMock();

vi.mock("@/lib/ws-client", () => ({ useWebSocket: () => wsReturn }));
vi.mock("@/hooks/use-team-names", () => ({
  useTeamNames: () => createUseTeamNamesMock({ getDisplayName: (id: DomainLeaderId) => id.toUpperCase() }),
  TeamNamesProvider: ({ children }: { children: React.ReactNode }) => children,
}));
vi.mock("@/components/chat/notification-prompt", () => ({
  NotificationPrompt: ({ visible }: { visible: boolean }) => (visible ? <div data-testid="notification-prompt" /> : null),
}));
const mockSearchParams = new URLSearchParams();
vi.mock("next/navigation", () => ({
  useSearchParams: () => mockSearchParams,
  useRouter: () => ({ replace: vi.fn(), push: vi.fn() }),
  usePathname: () => "/dashboard/chat/test-id",
}));

const userMsg: ChatMessage = { id: "u1", role: "user", content: "please proceed", type: "text" };
const s = SAMPLES[TOOLS.emailSend];
const view = renderApprovalView(canonicalizeAction(TOOLS.emailSend, s.input, s.server));

type Card = Extract<ChatMessage, { type: "approval_request" }>;
const card = (id: string, over: Partial<Card> = {}): ChatMessage => ({
  id: `approval-${id}`,
  role: "assistant",
  content: view.title,
  type: "approval_request",
  approvalId: id,
  conversationId: "test-id",
  toolName: TOOLS.emailSend,
  view,
  status: "pending",
  expiresAt: "2099-01-01T00:00:00.000Z",
  requestCount: 1,
  viewerRole: "owner",
  agentWaiting: true,
  ...over,
});

const ID1 = "00000000-0000-4000-8000-000000000006";
const ID2 = "00000000-0000-4000-8000-0000000000c2";

async function renderStreaming(messages: ChatMessage[], extra: Parameters<typeof createWebSocketMock>[0] = {}) {
  wsReturn = createWebSocketMock({
    realConversationId: "test-id",
    streamState: "streaming",
    liveNarration: "Looking into your request…",
    messages,
    ...extra,
  });
  const { ChatSurface } = await import("@/components/chat/chat-surface");
  return render(<ChatSurface variant="full" conversationId="test-id" />);
}

beforeEach(() => {
  wsReturn = createWebSocketMock({ realConversationId: "test-id" });
});

describe("approval card in the thread", () => {
  it("renders the server-built card with the bound action and Approve/Deny for the Owner", async () => {
    await renderStreaming([userMsg, card(ID1)]);
    expect(screen.getByTestId("approval-request-card")).toBeInTheDocument();
    expect(screen.getByTestId("approval-bound-block").textContent).toContain(String(s.input.to));
    expect(screen.getByRole("button", { name: "Approve" })).toBeInTheDocument();
  });

  it("a member's card is read-only: no buttons", async () => {
    await renderStreaming([userMsg, card(ID1, { viewerRole: "member" })]);
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.getByText("Waiting for the workspace Owner")).toBeInTheDocument();
  });

  it("Approve goes to the hook with the approval id, the card's conversation and the closed enum", async () => {
    await renderStreaming([userMsg, card(ID1)]);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    expect(wsReturn.sendApprovalDecide).toHaveBeenCalledWith({ approvalId: ID1, conversationId: "test-id", decision: "approve" });
  });

  it("Deny sends the deny decision", async () => {
    await renderStreaming([userMsg, card(ID1)]);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Deny" }));
    });
    expect(wsReturn.sendApprovalDecide).toHaveBeenCalledWith({ approvalId: ID1, conversationId: "test-id", decision: "deny" });
  });

  it("signed out: the card says that the last click was not recorded and links to sign-in in a new tab; the chat stays", async () => {
    await renderStreaming([userMsg, card(ID1)], { sendApprovalDecide: vi.fn(async () => "signed_out" as const) });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    const line = screen.getByTestId("approval-decide-error");
    expect(line.textContent).toBe("Your last click was not recorded. Sign in again (opens in a new tab) to see this request's current state.");
    const link = within(line).getByRole("link");
    expect(link.getAttribute("href")).toBe(`/login?redirectTo=${encodeURIComponent(`/dashboard/approvals/${ID1}`)}`);
    expect(link.getAttribute("target")).toBe("_blank");
    expect(link.getAttribute("rel")).toBe("noopener noreferrer");
    expect((screen.getByRole("button", { name: "Deny" }) as HTMLButtonElement).disabled).toBe(false);
    expect(screen.queryByTestId("notification-prompt")).toBeNull();
  });

  it("a REST vend card keeps the content of the write on its way to the card (#13872)", async () => {
    const action = canonicalizeVendAction("rest", "api.github.com", restVend().fields);
    const { unmount } = await renderStreaming([userMsg, card(ID1, { toolName: action.tool, view: renderApprovalView(action), actionSha256: "ab".repeat(32) })]);
    expect(screen.getByTestId("vend-body").textContent).toContain("Looks good to me.");
    expect(screen.getByRole("button", { name: "Approve" })).toBeTruthy();
    unmount();
  });

  it("a merge card shows how the merge ended (#14893)", async () => {
    const m = SAMPLES[TOOLS.mergePr];
    const mergeView = renderApprovalView(canonicalizeAction(TOOLS.mergePr, m.input, m.server));
    await renderStreaming([userMsg, card("m1", { toolName: TOOLS.mergePr, view: mergeView, status: "consumed", mergeResult: { result: "not_merged_github", at: "2027-01-01T10:00:00.000Z" } })]);
    expect(screen.getByTestId("approval-badge").textContent).toBe("Not merged");
  });

  it("the older of two pending merges is marked only when both are for the same pull request (#14893)", async () => {
    const m = SAMPLES[TOOLS.mergePr];
    const of = (input: Record<string, unknown>) => ({ toolName: TOOLS.mergePr, view: renderApprovalView(canonicalizeAction(TOOLS.mergePr, { ...m.input, ...input }, m.server)) });
    await renderStreaming([userMsg, card("m1", of({ pull_number: 218 })), card("m2", of({ pull_number: 219 })), card("m3", of({ pull_number: 218, method: "merge" }))]);
    const marked = screen.getAllByTestId("approval-request-card").map((c) => within(c).queryByText(new RegExp(APPROVAL_COPY.newerRequestBanner)) !== null);
    expect(marked).toEqual([true, false, false]);
  });

  it("a vend card sends the shown hash with Approve, and never with Deny", async () => {
    const action = canonicalizeVendAction("git-push", "github.com", {
      repository: "example-org/site",
      updates: [{ ref: "refs/heads/main", old: "a".repeat(40), new: "b".repeat(40), fast_forward: "yes" }],
      capabilities: ["report-status"],
      push_options: [],
    });
    const vend = { toolName: action.tool, view: renderApprovalView(action), actionSha256: "ab".repeat(32) };
    const base = { approvalId: ID1, conversationId: "test-id" };
    for (const [label, sent] of [
      [vend.view.approveLabel, { ...base, decision: "approve", shownActionSha256: "ab".repeat(32) }],
      [vend.view.denyLabel, { ...base, decision: "deny" }],
    ] as const) {
      const { unmount } = await renderStreaming([userMsg, card(ID1, vend)]);
      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: label }));
      });
      expect(wsReturn.sendApprovalDecide).toHaveBeenCalledTimes(1);
      expect(wsReturn.sendApprovalDecide).toHaveBeenCalledWith(sent);
      unmount();
    }
  });

  it("an approval saved while the socket was down makes no claim about the agent's wait", async () => {
    await renderStreaming([userMsg, card(ID1, { status: "approved", decideOutcome: "decided", agentWaiting: false, agentWaitUnknown: true })]);
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe(APPROVAL_COPY.approvedLateNeutral);
    expect(screen.getByTestId("approval-info").textContent).toBe(APPROVAL_STATE_COPY.approvedLateNeutralLine);
    expect(screen.getByTestId("approval-request-card").textContent).toContain(APPROVAL_STATE_COPY.badge.approvedNeutral);
    expect(screen.getByTestId("approval-request-card").textContent).not.toContain("ask again");
  });

  it.each([
    ["approved here", { decideOutcome: "decided", expiredAfterApproval: true }, "expired_after_approval"],
    ["approved here, then a Revoke that came too late", { decideOutcome: "expired", expiredAfterApproval: true }, "expired_after_approval"],
    ["nobody approved it", {}, "expired"],
  ] as const)("an expired card (%s) says that nobody decided only when that is so", async (_name, over, state) => {
    await renderStreaming([userMsg, card(ID1, { status: "expired", ...over })]);
    expect(screen.getByTestId("approval-request-card").getAttribute("data-approval-state")).toBe(state);
    const title = screen.getByRole("heading", { level: 3 }).textContent;
    expect(title).toBe(state === "expired" ? APPROVAL_STATE_COPY.expiredTitle : APPROVAL_COPY.approvedThenExpired);
  });

  it.each([
    [true, APPROVAL_COPY.releasedTitleNeutral],
    [undefined, APPROVAL_COPY.releasedTitle],
  ] as const)("a used approval says that the agent continues only when its wait is known (unknown: %s)", async (agentWaitUnknown, title) => {
    await renderStreaming([userMsg, card(ID1, { status: "consumed", agentWaiting: false, agentWaitUnknown })]);
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe(title);
  });

  it.each([
    ["decided", "You denied this email"],
    ["unchanged", "You denied this email"],
    [undefined, "This email was denied"],
  ] as const)("a denied card names the viewer only when they decided here (%s)", async (decideOutcome, title) => {
    await renderStreaming([userMsg, card(ID1, { status: "rejected", decideOutcome, viewerRole: decideOutcome ? "owner" : "member" })]);
    expect(screen.getByRole("heading", { level: 3 }).textContent).toBe(title);
  });

  it("a decision that failed shows the static error, no optimistic state and no notification prompt", async () => {
    await renderStreaming([userMsg, card(ID1)], { sendApprovalDecide: vi.fn(async () => "failed" as const) });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    expect(screen.getByTestId("approval-decide-error")).toBeInTheDocument();
    expect(screen.getByTestId("approval-request-card").getAttribute("data-approval-state")).toBe("pending_owner");
    expect(screen.queryByTestId("notification-prompt")).toBeNull();
  });

  it.each([
    ["settled", true],
    ["stale", false],
    ["broker_off", false],
  ] as const)("a decision that ends in %s shows no error; the notification prompt appears: %s", async (kind, prompted) => {
    await renderStreaming([userMsg, card(ID1)], { sendApprovalDecide: vi.fn(async () => kind) });
    expect(screen.queryByTestId("notification-prompt")).toBeNull();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    });
    expect(screen.queryByTestId("approval-decide-error")).toBeNull();
    expect(screen.queryByTestId("notification-prompt") !== null).toBe(prompted);
  });

  it("the older of two pending cards for the same tool shows the newer-request banner, the newer one does not", async () => {
    await renderStreaming([userMsg, card(ID1), card(ID2)]);
    const cards = screen.getAllByTestId("approval-request-card");
    expect(cards).toHaveLength(2);
    expect(cards[0].querySelector("[data-testid=approval-newer-banner]")).not.toBeNull();
    expect(cards[1].querySelector("[data-testid=approval-newer-banner]")).toBeNull();
  });

  it("the outcome of this socket's own decide settles the card (released while the agent waits)", async () => {
    await renderStreaming([userMsg, card(ID1, { status: "approved", agentWaiting: true, decideOutcome: "decided" })]);
    expect(screen.getByTestId("approval-request-card").getAttribute("data-approval-state")).toBe("released");
    expect(screen.getByTestId("approval-decided-label").textContent).toBe("by you");
  });

  it("a late approval (the agent stopped waiting) tells the Owner to ask again", async () => {
    await renderStreaming([userMsg, card(ID1, { status: "approved", agentWaiting: false })]);
    expect(screen.getByRole("heading", { name: "Approved. Ask your agent again." })).toBeInTheDocument();
  });

  it("an approved card offers Revoke approval, which sends the same decide with deny through the hook", async () => {
    await renderStreaming([userMsg, card(ID1, { status: "approved", agentWaiting: false })]);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Revoke approval" }));
    });
    expect(wsReturn.sendApprovalDecide).toHaveBeenCalledWith({ approvalId: ID1, conversationId: "test-id", decision: "deny" });
  });

  it("a revoked card renders the revoked state with no buttons", async () => {
    await renderStreaming([userMsg, card(ID1, { status: "rejected", decideOutcome: "revoked", agentWaiting: false })]);
    expect(screen.getByTestId("approval-request-card").getAttribute("data-approval-state")).toBe("revoked");
    expect(screen.queryByRole("button", { name: "Revoke approval" })).toBeNull();
  });
});

describe("awaitingUserInput counts a pending approval the agent is waiting on", () => {
  it("pending + agent waiting -> live narration ABSENT", async () => {
    await renderStreaming([userMsg, card(ID1)]);
    expect(screen.queryByTestId("live-narration")).not.toBeInTheDocument();
  });

  it("pending but the agent stopped waiting -> narration PRESENT (the agent is working again)", async () => {
    await renderStreaming([userMsg, card(ID1, { agentWaiting: false })]);
    expect(screen.getByTestId("live-narration")).toBeInTheDocument();
  });

  it("a resolved approval does not suppress narration", async () => {
    await renderStreaming([userMsg, card(ID1, { status: "consumed", agentWaiting: false })]);
    expect(screen.getByTestId("live-narration")).toBeInTheDocument();
  });

  it("a stale card from BEFORE the last user message does not suppress narration (turn-scoped)", async () => {
    await renderStreaming([card(ID1), userMsg]);
    expect(screen.getByTestId("live-narration")).toBeInTheDocument();
  });
});

describe("requester label and withheld view through the chat thread (#9601)", () => {
  it("passes the reducer's requester through to the card (one pass-through case; the label matrix lives in the card test)", async () => {
    await renderStreaming([userMsg, card(ID1, { requester: "jane@example.com" })]);
    expect(screen.getByTestId("approval-requester").textContent).toBe("Requested by jane@example.com");
  });

  it("a redacted member card renders the waiting copy with no bound block and no buttons", async () => {
    await renderStreaming([userMsg, card(ID1, { view: null, toolName: "redacted", viewerRole: "member", content: "x" } as Partial<Card>)]);
    expect(screen.getByTestId("approval-request-card").getAttribute("data-approval-state")).toBe("pending_member");
    expect(screen.queryByTestId("approval-bound-block")).toBeNull();
    expect(within(screen.getByTestId("approval-request-card")).queryAllByRole("button")).toHaveLength(0);
    expect(screen.getByText("An action in this conversation is waiting for an Owner's approval.")).toBeInTheDocument();
    expect(document.body.textContent).not.toContain("Details removed");
  });
});
