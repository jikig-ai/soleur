import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";

// --- Mocks ---------------------------------------------------------------

const mockPush = vi.fn();
let mockPathname = "/dashboard/kb/knowledge-base/product/roadmap.md";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: mockPush, back: vi.fn(), forward: vi.fn(), refresh: vi.fn(), replace: vi.fn(), prefetch: vi.fn() }),
  usePathname: () => mockPathname,
}));

let mockIsDesktop = true;
vi.mock("@/hooks/use-media-query", () => ({
  useMediaQuery: () => mockIsDesktop,
}));

// Mock fetch: /api/kb/tree succeeds, /api/flags returns kb-chat-sidebar=true
const mockTree = {
  tree: {
    name: "root",
    type: "directory",
    path: "",
    children: [{ name: "roadmap.md", type: "file", path: "knowledge-base/product/roadmap.md" }],
  },
};

// Track Panel/Group props for structural assertions
const capturedGroupProps: Record<string, unknown>[] = [];
const capturedPanelProps: Record<string, unknown>[] = [];
const capturedSeparatorProps: Record<string, unknown>[] = [];

const { React: MockReact } = vi.hoisted(() => {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  return { React: require("react") };
});

vi.mock("react-resizable-panels", () => ({
  Group: MockReact.forwardRef(function MockGroup(props: Record<string, unknown>, ref: unknown) {
    capturedGroupProps.push(props);
    return MockReact.createElement("div", { "data-testid": "panel-group", ref }, props.children);
  }),
  Panel: MockReact.forwardRef(function MockPanel(props: Record<string, unknown>, ref: unknown) {
    capturedPanelProps.push(props);
    return MockReact.createElement("div", { "data-testid": "panel", "data-default-size": props.defaultSize, ref }, props.children);
  }),
  Separator: function MockSeparator(props: Record<string, unknown>) {
    capturedSeparatorProps.push(props);
    return MockReact.createElement("div", { "data-testid": "panel-separator" });
  },
  usePanelRef: () => ({ current: { collapse: vi.fn(), expand: vi.fn(), isCollapsed: () => false } }),
  useGroupRef: () => ({ current: null }),
  useDefaultLayout: () => ({ defaultLayout: undefined, onLayoutChanged: vi.fn() }),
}));

vi.mock("@/hooks/use-team-names", () => ({
  useTeamNames: () => ({ names: {}, getDisplayName: (id: string) => id, getIconPath: () => null, loading: false }),
  TeamNamesProvider: ({ children }: { children: React.ReactNode }) => children,
}));

vi.mock("@/lib/ws-client", () => ({
  useWebSocket: () => ({
    messages: [],
    startSession: vi.fn(),
    resumeSession: vi.fn(),
    sendMessage: vi.fn(),
    sendReviewGateResponse: vi.fn(),
    status: "connected",
    disconnectReason: undefined,
    lastError: null,
    reconnect: vi.fn(),
    routeSource: null,
    activeLeaderIds: [],
    sessionConfirmed: true,
    usageData: null,
    realConversationId: null,
    resumedFrom: null,
  }),
}));

vi.mock("@/lib/analytics-client", () => ({ track: vi.fn() }));

beforeEach(() => {
  vi.clearAllMocks();
  capturedGroupProps.length = 0;
  capturedPanelProps.length = 0;
  capturedSeparatorProps.length = 0;
  mockPathname = "/dashboard/kb/knowledge-base/product/roadmap.md";
  mockIsDesktop = true;
  sessionStorage.clear();
  // Simulate user having opened the chat sidebar — showChat now depends on
  // sidebarOpen so tests asserting 3-panel layout must set this flag.
  sessionStorage.setItem("kb.chat.sidebarOpen", "1");
  global.fetch = vi.fn().mockImplementation((url: string) => {
    if (url === "/api/flags") {
      return Promise.resolve({
        ok: true,
        status: 200,
        json: () => Promise.resolve({ "kb-chat-sidebar": true }),
      });
    }
    return Promise.resolve({
      ok: true,
      status: 200,
      json: () => Promise.resolve(mockTree),
    });
  });
});

describe("KbLayout — resizable panels", () => {
  async function renderLayout() {
    const { default: KbLayout } = await import(
      "@/app/(dashboard)/dashboard/kb/layout"
    );
    const { FeatureFlagProvider } = await import(
      "@/components/feature-flags/provider"
    );
    return render(
      <FeatureFlagProvider flags={{ "kb-chat-sidebar": true, "dev-signin": false, "team-workspace-invite": false, "byok-delegations": false, "c4-visualizer": false, "debug-mode": false, "c4-edit": false, "command-palette": false, support: false, "support-live": false, "guided-tour": false, "codex-engine": false, "opencode-engine": false, "untrusted-content-classify": false, "untrusted-content-wrap": false, "egress-audit-collection": false, "agent-sandbox-unix-deny": false, "new-sessions-paused": false, "approval-queue": false, "merge-tool": false, "credential-broker": false, "kb-semantic-search": false, "workspace-tree-erasure-reconciler-paused": false }}>
        <KbLayout>
          <div data-testid="content-page">File content</div>
        </KbLayout>
      </FeatureFlagProvider>,
    );
  }

  it("renders a PanelGroup (Group) on desktop", async () => {
    await renderLayout();
    await waitFor(() => {
      expect(screen.getByTestId("panel-group")).toBeInTheDocument();
    });
  });

  it("renders two Panels when chat is active: doc viewer + chat (sidebar is an <aside>, not a Panel)", async () => {
    await renderLayout();
    await waitFor(() => {
      const panels = screen.getAllByTestId("panel");
      expect(panels.length).toBe(2);
    });
  });

  it("renders one Separator when chat is active (between doc and chat; sidebar no longer drag-resizes)", async () => {
    await renderLayout();
    await waitFor(() => {
      const separators = screen.getAllByTestId("panel-separator");
      expect(separators.length).toBe(1);
    });
  });

  it("Group uses horizontal orientation", async () => {
    await renderLayout();
    await waitFor(() => {
      expect(capturedGroupProps.some((p) => p.orientation === "horizontal")).toBe(true);
    });
  });

  // ADR-047: the file tree no longer lives in a sibling <aside> here — it is
  // portaled into the single nav rail's slot (covered in
  // kb-sidebar-collapse.test.tsx). This layout owns only the doc + chat panels.

  it("chat Panel uses percentage sizes when visible", async () => {
    await renderLayout();
    await waitFor(() => {
      const chat = capturedPanelProps.find(
        (p) => p.defaultSize === "22%" && p.minSize === "20%" && p.maxSize === "40%",
      );
      expect(chat).toBeTruthy();
    });
  });

  it("all Panel children have min-w-0 class", async () => {
    await renderLayout();
    await waitFor(() => {
      const panels = screen.getAllByTestId("panel");
      for (const panel of panels) {
        // Each Panel's direct child div should have min-w-0
        const child = panel.firstElementChild;
        if (child) {
          expect(child.className).toContain("min-w-0");
        }
      }
    });
  });

  it("chat panel is not rendered at KB root (no document selected)", async () => {
    mockPathname = "/dashboard/kb";
    await renderLayout();
    await waitFor(() => {
      // At KB root, contextPath is null, so the chat panel + its separator are
      // not rendered at all. Only the doc Panel remains inside the inner Group;
      // the sidebar is an <aside> sibling and isn't counted as a Panel.
      expect(screen.queryByText("Close panel")).toBeNull();
      expect(screen.getAllByTestId("panel").length).toBe(1);
      expect(screen.queryAllByTestId("panel-separator").length).toBe(0);
    });
  });

  it("does not render Sheet (role=dialog) on desktop layout", async () => {
    await renderLayout();
    await waitFor(() => {
      expect(screen.getByTestId("panel-group")).toBeInTheDocument();
    });
    // Desktop uses PanelGroup, not Sheet — no dialog element should exist
    expect(screen.queryByRole("dialog")).toBeNull();
  });
});
