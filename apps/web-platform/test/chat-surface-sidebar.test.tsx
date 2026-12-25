import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen } from "@testing-library/react";
import { createUseTeamNamesMock } from "./mocks/use-team-names";
import { createWebSocketMock } from "./mocks/use-websocket";

const mockStartSession = vi.fn();
const mockResumeSession = vi.fn();
const mockSendMessage = vi.fn();
const mockSendReviewGateResponse = vi.fn();

let wsReturn = createWebSocketMock({
  startSession: mockStartSession,
  resumeSession: mockResumeSession,
  sendMessage: mockSendMessage,
  sendReviewGateResponse: mockSendReviewGateResponse,
  realConversationId: "test-id",
});

vi.mock("@/lib/ws-client", () => ({
  useWebSocket: () => wsReturn,
}));

vi.mock("@/hooks/use-team-names", () => ({
  useTeamNames: () => createUseTeamNamesMock(),
  TeamNamesProvider: ({ children }: { children: React.ReactNode }) => children,
}));

const mockSearchParams = new URLSearchParams();
vi.mock("next/navigation", () => ({
  useSearchParams: () => mockSearchParams,
  useRouter: () => ({ replace: vi.fn() }),
  usePathname: () => "/dashboard/kb/some/path.md",
}));

describe("ChatSurface variant=\"sidebar\"", () => {
  beforeEach(() => {
    wsReturn = createWebSocketMock({
      startSession: mockStartSession,
      resumeSession: mockResumeSession,
      sendMessage: mockSendMessage,
      sendReviewGateResponse: mockSendReviewGateResponse,
      realConversationId: "test-id",
    });
  });

  async function renderSidebar() {
    const { ChatSurface } = await import("@/components/chat/chat-surface");
    return render(<ChatSurface variant="sidebar" conversationId="abc" />);
  }

  it("does NOT render the full-mode Dashboard header", async () => {
    const { container } = await renderSidebar();
    // Scope to the <header> element — `queryByText("Dashboard")` would also
    // match aria-labels, route labels, or breadcrumb chrome rendered into
    // the sidebar test wrapper (the original "Command Center" string was
    // unique by accident; "Dashboard" is not). The chat-surface header
    // span renders only inside the `isFull && (...)` block.
    const header = container.querySelector("header");
    expect(header?.textContent ?? "").not.toContain("Dashboard");
  });

  it("does NOT render the mobile back-to-dashboard arrow", async () => {
    await renderSidebar();
    expect(screen.queryByLabelText(/back to dashboard/i)).toBeNull();
  });

  it("renders messages without the max-w-3xl full-width wrapper", async () => {
    wsReturn.messages = [
      { id: "u1", role: "user", content: "hello there", type: "text" },
    ];
    await renderSidebar();
    const userText = screen.getByText("hello there");
    // Walk up ancestors — none should have the full-route width wrapper.
    let el: HTMLElement | null = userText;
    while (el && el !== document.body) {
      expect(el.className).not.toMatch(/max-w-3xl/);
      el = el.parentElement;
    }
  });

  it("renders user blockquotes as blockquote HTML (markdown on user bubbles)", async () => {
    wsReturn.messages = [
      { id: "u1", role: "user", content: "> quoted passage\n\nmy question", type: "text" },
    ];
    await renderSidebar();
    const bq = document.querySelector("blockquote");
    expect(bq).not.toBeNull();
    expect(bq!.textContent).toContain("quoted passage");
  });

  it("resumes an existing conversation on mount (conversationId !== new)", async () => {
    await renderSidebar();
    expect(mockResumeSession).toHaveBeenCalledWith("abc");
  });

  it("renders cost estimate with est. and settled-turns tooltip when usageData.totalCostUsd > 0 (OD-08)", async () => {
    wsReturn.usageData = {
      totalCostUsd: 0.0123,
      inputTokens: 0,
      outputTokens: 0,
      cacheReadInputTokens: 0,
      cacheCreationInputTokens: 0,
    };
    await renderSidebar();
    const costEl = screen.getByText("~$0.0123 est.");
    expect(costEl).toBeInTheDocument();
    expect(costEl.getAttribute("title")).toBe(
      "Estimated settled spend for completed turns; excludes in-flight turns and late provider adjustments.",
    );
  });

  it("renders 'Spend unavailable (not $0)' on sidebar when costProvenance is unavailable (OD-08)", async () => {
    wsReturn.usageData = {
      totalCostUsd: 0,
      inputTokens: 0,
      outputTokens: 0,
      cacheReadInputTokens: 0,
      cacheCreationInputTokens: 0,
      costProvenance: "unavailable",
    };
    await renderSidebar();
    const unavailableEl = screen.getByText("Spend unavailable (not $0)");
    expect(unavailableEl).toBeInTheDocument();
    expect(unavailableEl.getAttribute("title")).toBe(
      "Spend unknown — not $0. Check your provider console for billed usage.",
    );
  });

  it("renders desktop 'est. (settled turns)' and unavailable '(not $0)' cues in full variant (OD-08)", async () => {
    const { ChatSurface } = await import("@/components/chat/chat-surface");
    wsReturn.usageData = {
      totalCostUsd: 0.0456,
      inputTokens: 0,
      outputTokens: 0,
      cacheReadInputTokens: 0,
      cacheCreationInputTokens: 0,
    };
    const { unmount } = render(<ChatSurface variant="full" conversationId="abc" />);
    expect(screen.getByText("est. (settled turns)")).toBeInTheDocument();
    expect(screen.getByText("~$0.0456 est.")).toBeInTheDocument();
    unmount();

    wsReturn.usageData = {
      totalCostUsd: 0,
      inputTokens: 0,
      outputTokens: 0,
      cacheReadInputTokens: 0,
      cacheCreationInputTokens: 0,
      costProvenance: "unavailable",
    };
    render(<ChatSurface variant="full" conversationId="abc" />);
    const unavailableEls = screen.getAllByText("Spend unavailable (not $0)");
    expect(unavailableEls).toHaveLength(2);
    for (const el of unavailableEls) {
      expect(el.getAttribute("title")).toBe(
        "Spend unknown — not $0. Check your provider console for billed usage.",
      );
    }
  });

  it("does NOT render cost estimate when usageData is null", async () => {
    wsReturn.usageData = null;
    await renderSidebar();
    expect(screen.queryByText(/~\$/)).toBeNull();
  });
});
