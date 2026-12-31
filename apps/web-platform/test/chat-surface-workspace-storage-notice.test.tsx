// #13891 (keyward B-3) — the in-chat workspace storage card.
//
// Binding sources: CTO V7/V8 (two variants, a state snapshot, one card slot per conversation, `null` removes), CPO C9
// (the reconnect strip says only "Continuing…" while `stale_workspace` shows), the copywriter's approved strings and
// the implementation brief (`role="status"`, no `role="alert"`, no heading, no button, placed after the last settled
// message and above an in-flight reply).
//
// Hermetic by design: the approved strings and the banned-word list are pinned HERE as literals (never read from
// `knowledge-base/**`, which is archived at ship), and the test imports `chat-copy.ts` so render and copy cannot drift.

import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, renderHook, act, waitFor, within } from "@testing-library/react";
import type { DomainLeaderId } from "@/server/domain-leaders";
import type { ChatMessage } from "@/lib/chat-state-machine";
import { createUseTeamNamesMock } from "./mocks/use-team-names";
import { createWebSocketMock } from "./mocks/use-websocket";

// ---------------------------------------------------------------------------
// Copy fidelity (CPO C2/C4; copywriter 2026-12-11)
// ---------------------------------------------------------------------------

const APPROVED = {
  stale_workspace: {
    title: "Latest version not loaded",
    body: "We couldn't load the latest saved version of this project, so recent changes may be missing here. Before redoing them, ask in this chat if an unsaved change here is in the way. If not, wait for us; we won't overwrite newer saved work. We've been alerted.",
  },
  backup_failed: {
    title: "Not backed up yet",
    body: "Recent changes in this project aren't backed up on our side yet. You can keep working. We've been alerted.",
  },
} as const;

const BANNED_ALL = [
  "git", "keyward", "luks", "encrypt", "volume", "store", "replica", "push", "sync", "graft", "overlay",
  "worktree", "host", "server", "safe", "nothing was lost", "data loss", "breach", "locked",
  "automatically", "operator", "cto", "admin", "your", "error", "fail", "lost", "corrupt",
  "platform notice",
];
const BANNED_STALE_ONLY = ["yet", "until", "soon", "restor", "come back", "once"];

function escapeRe(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

describe("WORKSPACE_STORAGE_NOTICE_COPY — approved copy", () => {
  it("has exactly the two surviving variants (store_unavailable is cut, V8)", async () => {
    const { WORKSPACE_STORAGE_NOTICE_COPY } = await import("@/components/chat/chat-copy");
    expect(Object.keys(WORKSPACE_STORAGE_NOTICE_COPY).sort()).toEqual(["backup_failed", "stale_workspace"]);
  });

  it("equals the approved strings byte for byte", async () => {
    const { WORKSPACE_STORAGE_NOTICE_COPY } = await import("@/components/chat/chat-copy");
    expect(WORKSPACE_STORAGE_NOTICE_COPY).toEqual(APPROVED);
  });

  it.each(Object.keys(APPROVED) as Array<keyof typeof APPROVED>)(
    "%s passes the banned-word list, ends with the alerted line, says this project, is ASCII",
    async (variant) => {
      const { WORKSPACE_STORAGE_NOTICE_COPY } = await import("@/components/chat/chat-copy");
      const { title, body } = WORKSPACE_STORAGE_NOTICE_COPY[variant];
      const text = `${title} ${body}`;
      const banned = variant === "stale_workspace" ? [...BANNED_ALL, ...BANNED_STALE_ONLY] : BANNED_ALL;
      for (const term of banned) {
        expect(new RegExp(`\\b${escapeRe(term)}`, "i").test(text), `banned term "${term}" in ${variant}`).toBe(false);
      }
      expect(body.endsWith("We've been alerted.")).toBe(true);
      expect(body).toContain("this project");
      expect([...text].filter((c) => (c.codePointAt(0) ?? 0) > 0x7f)).toEqual([]);
    },
  );
});

// ---------------------------------------------------------------------------
// Reducer: one slot per conversation, replace not append, never touches the stream
// ---------------------------------------------------------------------------

function textMsg(id: string, role: "user" | "assistant", state?: "thinking" | "tool_use" | "streaming" | "done"): ChatMessage {
  return role === "user"
    ? { id, role, content: `u-${id}`, type: "text" }
    : { id, role, content: `a-${id}`, type: "text", leaderId: "cpo" as DomainLeaderId, state: state ?? "done" };
}

describe("chatReducer — workspace_storage_notice", () => {
  async function load() {
    const mod = await import("@/lib/ws-client");
    const base: import("@/lib/ws-client").ChatState = {
      messages: [],
      activeStreams: new Map(),
      workflow: { state: "idle" },
      spawnIndex: new Set(),
      streamState: "idle",
      connection: { phase: "live" },
      liveNarration: null,
    };
    return { chatReducer: mod.chatReducer, base };
  }

  it("fills the slot, anchored after the last settled message", async () => {
    const { chatReducer, base } = await load();
    const s = chatReducer(
      { ...base, messages: [textMsg("m1", "user"), textMsg("m2", "assistant")] },
      { type: "workspace_storage_notice", conversationId: "c1", variant: "stale_workspace" },
    );
    expect(s.storageNotice).toEqual({ conversationId: "c1", variant: "stale_workspace", anchorId: "m2" });
    // Not a message: the slot never lands in `messages`.
    expect(s.messages).toHaveLength(2);
  });

  it("anchors ABOVE an in-flight reply (frame 2), never below it", async () => {
    const { chatReducer, base } = await load();
    for (const state of ["thinking", "tool_use", "streaming"] as const) {
      const s = chatReducer(
        { ...base, messages: [textMsg("u1", "user"), textMsg("a1", "assistant", state)] },
        { type: "workspace_storage_notice", conversationId: "c1", variant: "backup_failed" },
      );
      expect(s.storageNotice?.anchorId).toBe("u1");
    }
  });

  it("anchors first (null) when no settled message exists", async () => {
    const { chatReducer, base } = await load();
    const s = chatReducer(base, { type: "workspace_storage_notice", conversationId: "c1", variant: "backup_failed" });
    expect(s.storageNotice).toEqual({ conversationId: "c1", variant: "backup_failed", anchorId: null });
  });

  it("an identical re-send is a no-op (same state object; the card does not jump)", async () => {
    const { chatReducer, base } = await load();
    const s1 = chatReducer(
      { ...base, messages: [textMsg("m1", "user")] },
      { type: "workspace_storage_notice", conversationId: "c1", variant: "stale_workspace" },
    );
    const moved = { ...s1, messages: [...s1.messages, textMsg("m2", "assistant")] };
    const s2 = chatReducer(moved, { type: "workspace_storage_notice", conversationId: "c1", variant: "stale_workspace" });
    expect(s2).toBe(moved);
    expect(s2.storageNotice?.anchorId).toBe("m1");
  });

  it("a different variant replaces the slot (one card, never two)", async () => {
    const { chatReducer, base } = await load();
    const s1 = chatReducer(
      { ...base, messages: [textMsg("m1", "user")] },
      { type: "workspace_storage_notice", conversationId: "c1", variant: "stale_workspace" },
    );
    const s2 = chatReducer(
      { ...s1, messages: [...s1.messages, textMsg("m2", "assistant")] },
      { type: "workspace_storage_notice", conversationId: "c1", variant: "backup_failed" },
    );
    expect(s2.storageNotice).toEqual({ conversationId: "c1", variant: "backup_failed", anchorId: "m2" });
  });

  it("null removes the slot", async () => {
    const { chatReducer, base } = await load();
    const s1 = chatReducer(base, { type: "workspace_storage_notice", conversationId: "c1", variant: "backup_failed" });
    const s2 = chatReducer(s1, { type: "workspace_storage_notice", conversationId: "c1", variant: null });
    expect(s2.storageNotice ?? null).toBeNull();
    // null on an empty slot is a no-op (same state object)
    expect(chatReducer(s2, { type: "workspace_storage_notice", conversationId: "c1", variant: null })).toBe(s2);
  });

  it("a mid-stream frame leaves streamState, activeStreams, messages and live narration untouched", async () => {
    const { chatReducer, base } = await load();
    const activeStreams = new Map([["cpo" as DomainLeaderId, "a1"]]);
    const messages = [textMsg("u1", "user"), textMsg("a1", "assistant", "streaming")];
    const streaming = { ...base, messages, activeStreams, streamState: "streaming" as const, liveNarration: "Looking…" };
    const s = chatReducer(streaming, { type: "workspace_storage_notice", conversationId: "c1", variant: "backup_failed" });
    expect(s.streamState).toBe("streaming");
    expect(s.activeStreams).toBe(activeStreams);
    expect(s.messages).toBe(messages);
    expect(s.liveNarration).toBe("Looking…");
  });

  it("a history backfill anchors a first-in-list card after the last history message (frame 3)", async () => {
    const { chatReducer, base } = await load();
    const s1 = chatReducer(base, { type: "workspace_storage_notice", conversationId: "c1", variant: "stale_workspace" });
    const s2 = chatReducer(s1, { type: "filter_prepend", messages: [textMsg("h1", "user"), textMsg("h2", "assistant")] });
    expect(s2.storageNotice?.anchorId).toBe("h2");
  });
});

// ---------------------------------------------------------------------------
// Hook: own ws-client arm with the conversation filter (approval_request precedent, not context_reset's)
// ---------------------------------------------------------------------------

let wsInstance: {
  onopen: ((ev: Event) => void) | null;
  onmessage: ((ev: MessageEvent) => void) | null;
  send: ReturnType<typeof vi.fn>;
  readyState: number;
} | null = null;

class MockWebSocket {
  static OPEN = 1;
  static CONNECTING = 0;
  onopen: ((ev: Event) => void) | null = null;
  onmessage: ((ev: MessageEvent) => void) | null = null;
  onclose: ((ev: CloseEvent) => void) | null = null;
  onerror: ((ev: Event) => void) | null = null;
  send = vi.fn();
  close = vi.fn();
  readyState = MockWebSocket.CONNECTING;
  constructor() {
    wsInstance = this;
    queueMicrotask(() => {
      this.readyState = MockWebSocket.OPEN;
      this.onopen?.(new Event("open"));
    });
  }
}

vi.mock("@/lib/supabase/client", () => ({
  createClient: () => ({
    auth: { getSession: vi.fn().mockResolvedValue({ data: { session: { access_token: "t" } } }) },
  }),
}));

describe("useWebSocket — workspace_storage_notice arm", () => {
  let originalWebSocket: typeof globalThis.WebSocket;

  beforeEach(() => {
    wsInstance = null;
    originalWebSocket = globalThis.WebSocket;
    // @ts-expect-error — mock constructor shape
    globalThis.WebSocket = MockWebSocket;
    vi.spyOn(globalThis, "fetch").mockResolvedValue(
      new Response(JSON.stringify({ messages: [] }), { status: 200, headers: { "Content-Type": "application/json" } }),
    );
  });

  afterEach(() => {
    globalThis.WebSocket = originalWebSocket;
    vi.restoreAllMocks();
  });

  function serverSend(data: Record<string, unknown>) {
    act(() => {
      wsInstance?.onmessage?.(new MessageEvent("message", { data: JSON.stringify(data) }));
    });
  }

  async function connectAndResume(conversationId: string) {
    const { useWebSocket } = await import("@/lib/ws-client");
    const result = renderHook(() => useWebSocket(conversationId));
    await waitFor(() => {
      expect(wsInstance).not.toBeNull();
      expect(wsInstance?.send).toHaveBeenCalled();
    });
    serverSend({ type: "auth_ok" });
    await waitFor(() => expect(result.result.current.status).toBe("connected"));
    serverSend({
      type: "session_resumed",
      conversationId,
      resumedFromTimestamp: "2026-12-11T12:00:00Z",
      messageCount: 0,
    });
    return result;
  }

  it("exposes the slot for the mounted conversation, and null clears it", async () => {
    const result = await connectAndResume("conv-a");
    serverSend({ type: "workspace_storage_notice", variant: "stale_workspace", conversationId: "conv-a" });
    await waitFor(() => expect(result.result.current.storageNotice?.variant).toBe("stale_workspace"));
    expect(result.result.current.streamState).toBe("idle");
    serverSend({ type: "workspace_storage_notice", variant: null, conversationId: "conv-a" });
    await waitFor(() => expect(result.result.current.storageNotice).toBeNull());
  });

  it("drops a frame bound to a different conversation (two tabs)", async () => {
    const result = await connectAndResume("conv-a");
    serverSend({ type: "workspace_storage_notice", variant: "backup_failed", conversationId: "conv-b" });
    await act(async () => {});
    expect(result.result.current.storageNotice).toBeNull();
  });

  // C1 (review B16): the ws arm's conversation filter is the ONLY guard against another conversation's frame touching
  // this one's card (the reducer's null branch no longer compares ids). Dropping the filter turns this row red.
  it("a frame bound to another conversation never replaces or clears this conversation's card", async () => {
    const result = await connectAndResume("conv-a");
    serverSend({ type: "workspace_storage_notice", variant: "stale_workspace", conversationId: "conv-a" });
    await waitFor(() => expect(result.result.current.storageNotice?.variant).toBe("stale_workspace"));
    serverSend({ type: "workspace_storage_notice", variant: "backup_failed", conversationId: "conv-b" });
    serverSend({ type: "workspace_storage_notice", variant: null, conversationId: "conv-b" });
    await act(async () => {});
    expect(result.result.current.storageNotice).toEqual({ conversationId: "conv-a", variant: "stale_workspace", anchorId: null });
  });

  // C2 (review B16): the exposure filter hides a slot recorded for the conversation the hook was bound to BEFORE.
  it("a card recorded for the previous conversation is not exposed once the hook binds another", async () => {
    const result = await connectAndResume("conv-a");
    serverSend({ type: "workspace_storage_notice", variant: "stale_workspace", conversationId: "conv-a" });
    await waitFor(() => expect(result.result.current.storageNotice?.variant).toBe("stale_workspace"));
    serverSend({ type: "session_started", conversationId: "conv-b" });
    await waitFor(() => expect(result.result.current.storageNotice).toBeNull());
  });

  it("drops the cut store_unavailable variant at the zod boundary without throwing", async () => {
    const result = await connectAndResume("conv-a");
    serverSend({ type: "workspace_storage_notice", variant: "store_unavailable", conversationId: "conv-a" });
    await act(async () => {});
    expect(result.result.current.storageNotice).toBeNull();
  });
});

// ---------------------------------------------------------------------------
// Render
// ---------------------------------------------------------------------------

let wsReturn = createWebSocketMock();

vi.mock("@/lib/ws-client", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/ws-client")>();
  return {
    ...actual,
    useWebSocket: (...args: Parameters<typeof actual.useWebSocket>) =>
      useRealHook ? actual.useWebSocket(...args) : wsReturn,
  };
});
let useRealHook = true;

vi.mock("@/hooks/use-team-names", () => ({
  useTeamNames: () => createUseTeamNamesMock({ getDisplayName: (id: DomainLeaderId) => id.toUpperCase() }),
  TeamNamesProvider: ({ children }: { children: React.ReactNode }) => children,
}));

const mockSearchParams = new URLSearchParams();
vi.mock("next/navigation", () => ({
  useSearchParams: () => mockSearchParams,
  useRouter: () => ({ replace: vi.fn(), push: vi.fn() }),
  usePathname: () => "/dashboard/chat/test-id",
}));

describe("ChatSurface — workspace storage card render", () => {
  let savedInnerWidth = 0;
  beforeEach(() => {
    useRealHook = false;
    savedInnerWidth = window.innerWidth;
  });
  afterEach(() => {
    useRealHook = true;
    window.innerWidth = savedInnerWidth;
    vi.restoreAllMocks();
  });

  async function renderWith(overrides: Parameters<typeof createWebSocketMock>[0]) {
    wsReturn = createWebSocketMock({ realConversationId: "test-id", ...overrides });
    const { ChatSurface } = await import("@/components/chat/chat-surface");
    return render(<ChatSurface variant="full" conversationId="test-id" />);
  }

  function card(container: HTMLElement): HTMLElement | null {
    return container.querySelector('[data-message-type="workspace_storage_notice"]');
  }
  function region(container: HTMLElement): HTMLElement | null {
    return container.querySelector('[data-testid="workspace-storage-notice-region"]');
  }

  it.each(["stale_workspace", "backup_failed"] as const)("renders %s as a quiet status card", async (variant) => {
    const { container } = await renderWith({
      messages: [textMsg("m1", "user")],
      storageNotice: { conversationId: "test-id", variant, anchorId: "m1" },
    });
    const node = card(container);
    expect(node).not.toBeNull();
    // The live region is the card's container (always mounted, see below); the card itself is not a second region.
    const live = node!.closest('[role="status"]');
    expect(live).toBe(region(container));
    expect(live!.getAttribute("aria-live")).toBe("polite");
    expect(node!.querySelector('[role="status"],[aria-live]')).toBeNull();
    const ps = node!.querySelectorAll("p");
    expect(ps).toHaveLength(2);
    expect(ps[0]!.textContent).toBe(APPROVED[variant].title);
    expect(ps[1]!.textContent).toBe(APPROVED[variant].body);
    // No heading, no control, no alert, no warning colour family.
    expect(node!.querySelector("h1,h2,h3,h4,h5,h6,button,[role='button'],svg")).toBeNull();
    expect(container.querySelector('[role="alert"][data-message-type="workspace_storage_notice"]')).toBeNull();
    expect(node!.outerHTML).not.toMatch(/\b(?:text|bg|border)-(?:yellow|amber|red|emerald)-/);
  });

  it("wraps at 375px: no truncation, nowrap, clamp or fixed width on the card", async () => {
    window.innerWidth = 375;
    const { container } = await renderWith({
      messages: [textMsg("m1", "user")],
      storageNotice: { conversationId: "test-id", variant: "stale_workspace", anchorId: "m1" },
    });
    const node = card(container)!;
    const classes = [node, ...Array.from(node.querySelectorAll("*"))].map((el) => el.getAttribute("class") ?? "").join(" ");
    expect(classes).not.toMatch(/\b(?:truncate|whitespace-nowrap|line-clamp-\d+|w-\[\d+px\]|min-w-\[\d+px\]|overflow-x-auto)\b/);
  });

  it("renders nothing when the hook exposes no slot (mismatched conversation is dropped upstream)", async () => {
    const { container } = await renderWith({ messages: [textMsg("m1", "user")], storageNotice: null });
    expect(card(container)).toBeNull();
  });

  // A role="status" region inserted already populated is not reliably announced (NVDA / VoiceOver): the region is
  // mounted, empty and visually hidden, before any card, and the SAME node receives the card.
  it("the live region is always mounted: empty without a card, and the same node once the card arrives", async () => {
    const messages = [textMsg("m1", "user")];
    const { container, rerender } = await renderWith({ messages, storageNotice: null });
    const empty = region(container);
    expect(empty).not.toBeNull();
    expect(empty!.getAttribute("role")).toBe("status");
    expect(empty!.getAttribute("aria-live")).toBe("polite");
    expect(empty!.textContent).toBe("");
    expect(empty!.className).toContain("sr-only");
    wsReturn = createWebSocketMock({
      realConversationId: "test-id",
      messages,
      storageNotice: { conversationId: "test-id", variant: "backup_failed", anchorId: "m1" },
    });
    const { ChatSurface } = await import("@/components/chat/chat-surface");
    rerender(<ChatSurface variant="full" conversationId="test-id" />);
    expect(region(container)).toBe(empty);
    expect(empty!.textContent).toContain(APPROVED.backup_failed.title);
    expect(empty!.className).not.toContain("sr-only");
  });

  // B13: the card is not a message, so a card that lands while idle (session-end backup_failed after the reply
  // settled) must still follow the user to the bottom when they are there.
  it("a card that arrives with no new message still scrolls a near-bottom user to the latest", async () => {
    const scrollIntoView = vi.fn();
    Object.defineProperty(HTMLElement.prototype, "scrollIntoView", { configurable: true, writable: true, value: scrollIntoView });
    const messages = [textMsg("m1", "user"), textMsg("m2", "assistant")];
    const { rerender } = await renderWith({ messages, storageNotice: null });
    scrollIntoView.mockClear();
    wsReturn = createWebSocketMock({
      realConversationId: "test-id",
      messages,
      storageNotice: { conversationId: "test-id", variant: "backup_failed", anchorId: "m2" },
    });
    const { ChatSurface } = await import("@/components/chat/chat-surface");
    rerender(<ChatSurface variant="full" conversationId="test-id" />);
    expect(scrollIntoView).toHaveBeenCalled();
  });

  it("places the card after its anchor and above the in-flight reply", async () => {
    const { container } = await renderWith({
      messages: [textMsg("u1", "user"), textMsg("a1", "assistant", "streaming")],
      streamState: "streaming",
      storageNotice: { conversationId: "test-id", variant: "backup_failed", anchorId: "u1" },
    });
    const node = card(container)!;
    const html = container.innerHTML;
    expect(html.indexOf("u-u1")).toBeLessThan(html.indexOf(node.outerHTML));
    expect(html.indexOf(node.outerHTML)).toBeLessThan(html.indexOf("a-a1"));
  });

  it("re-anchors by the same rule when the anchor message is gone", async () => {
    const { container } = await renderWith({
      messages: [textMsg("h1", "user"), textMsg("h2", "assistant"), textMsg("a3", "assistant", "streaming")],
      storageNotice: { conversationId: "test-id", variant: "stale_workspace", anchorId: "vanished" },
    });
    const html = container.innerHTML;
    const node = card(container)!;
    expect(html.indexOf("a-h2")).toBeLessThan(html.indexOf(node.outerHTML));
    expect(html.indexOf(node.outerHTML)).toBeLessThan(html.indexOf("a-a3"));
  });

  it("renders only one card", async () => {
    const { container } = await renderWith({
      messages: [textMsg("m1", "user"), textMsg("m2", "assistant")],
      storageNotice: { conversationId: "test-id", variant: "backup_failed", anchorId: "m1" },
    });
    expect(container.querySelectorAll('[data-message-type="workspace_storage_notice"]')).toHaveLength(1);
  });

  describe("reconnect strip (CPO C9)", () => {
    it("says only \"Continuing…\" while stale_workspace shows", async () => {
      const { RECONNECT_STRIP_STALE_WORKSPACE_COPY } = await import("@/components/chat/chat-copy");
      expect(RECONNECT_STRIP_STALE_WORKSPACE_COPY).toBe("Continuing…");
      const { getByTestId } = await renderWith({
        messages: [textMsg("m1", "user")],
        connection: { phase: "live", resumedAt: Date.UTC(2026, 11, 11, 9, 14) },
        storageNotice: { conversationId: "test-id", variant: "stale_workspace", anchorId: "m1" },
      });
      const strip = getByTestId("connection-resumed");
      expect(strip.textContent).toBe(RECONNECT_STRIP_STALE_WORKSPACE_COPY);
      expect(within(strip).queryByText(/restored/)).toBeNull();
    });

    it("keeps today's wording with backup_failed or no card", async () => {
      for (const storageNotice of [
        { conversationId: "test-id", variant: "backup_failed" as const, anchorId: "m1" },
        null,
      ]) {
        const { getByTestId, unmount } = await renderWith({
          messages: [textMsg("m1", "user")],
          connection: { phase: "live", resumedAt: Date.UTC(2026, 11, 11, 9, 14) },
          storageNotice,
        });
        expect(getByTestId("connection-resumed").textContent).toMatch(/^— Continuing from .+ · workspace restored —$/);
        unmount();
      }
    });
  });
});
