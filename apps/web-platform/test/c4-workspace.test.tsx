import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { useState } from "react";
import { render, screen, fireEvent, waitFor, act } from "@testing-library/react";
import {
  KbChatContext,
  type KbChatContextValue,
} from "@/components/kb/kb-chat-context";
import { KbChatTrigger } from "@/components/kb/kb-chat-trigger";
import { FeatureFlagProvider } from "@/components/feature-flags/provider";
import type { FlagName } from "@/lib/feature-flags/server";

/** Full TS-exhaustive flag snapshot with only `c4-edit` parametrized. */
function flagSnapshot(c4Edit: boolean): Record<FlagName, boolean> {
  return {
    "dev-signin": false,
    "kb-chat-sidebar": false,
    "team-workspace-invite": false,
    "byok-delegations": false,
    "c4-visualizer": false,
    "debug-mode": false,
    "c4-edit": c4Edit,
    "command-palette": false,
    support: false,
    "support-live": false,
    "guided-tour": false,
    "codex-engine": false,
    "opencode-engine": false,
    "untrusted-content-classify": false,
    "untrusted-content-wrap": false,
    "egress-audit-collection": false, "agent-sandbox-unix-deny": false,
    "new-sessions-paused": false,
    "approval-queue": false,
    "merge-tool": false,
    "credential-broker": false,
    "kb-semantic-search": false,
    "workspace-tree-erasure-reconciler-paused": false,
  };
}

// react-resizable-panels (this fork) needs real layout/ResizeObserver; mock it
// to plain divs so the collapse/reveal *logic* (conditional render driven by
// context state) is what's under test, not the library's flex math.
vi.mock("react-resizable-panels", () => ({
  Group: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  Panel: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  Separator: ({ children }: { children?: React.ReactNode }) => (
    <div data-testid="resize-handle">{children}</div>
  ),
}));

// next/navigation is pulled in transitively via the real KbChatTrigger →
// (none directly) but mock defensively incl. useSearchParams per session-state
// learning, so the component tree never reaches a real router.
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), replace: vi.fn(), prefetch: vi.fn() }),
  usePathname: () => "/dashboard/kb/diagrams/c4-model.md",
  useSearchParams: () => new URLSearchParams(),
}));

// KbChatContent → ChatSurface pulls next/navigation + server hooks; mock it to a
// stub that exposes the contextPath it was mounted with and an onClose button
// mirroring the real "Close panel" affordance (kb-chat-content.tsx:158-168).
// The real KbChatContent renders the unique [data-kb-chat] marker, so the stub
// reproduces it for the single-mount assertion (C4-C1).
vi.mock("@/components/chat/kb-chat-content", () => ({
  KbChatContent: ({
    contextPath,
    onClose,
    mobileTakeover,
  }: {
    contextPath: string;
    onClose: () => void;
    visible: boolean;
    mobileTakeover?: boolean;
  }) => (
    <div
      data-kb-chat
      data-testid="kb-chat-content"
      data-context-path={contextPath}
      data-mobile-takeover={mobileTakeover ? "true" : undefined}
    >
      <button type="button" aria-label="Close panel" onClick={onClose}>
        close
      </button>
    </div>
  ),
}));

vi.mock("@/components/ui/markdown-renderer", () => ({
  MarkdownRenderer: () => <div data-testid="markdown" />,
}));

const reloadState = vi.hoisted(() => ({
  gate: null as Promise<void> | null,
  // #8739: count refetches so a c4_diagram_saved DOM event can be asserted to
  // reach useC4Project's reload. `vi.clearAllMocks` in beforeEach resets it.
  reload: vi.fn(),
  // #8966: the GET's derived staleness verdict, read by the mocked data on
  // every render — set before an action to model what the reload's GET
  // answered. `undefined` = absent (no verdict), NOT false.
  derived: undefined as boolean | undefined,
}));

vi.mock("@/components/kb/c4-shared", async () => {
  // #8695: the REAL banner (from its own light module, so CodeMirror/Mantine/
  // @likec4/diagram stay out of this test) wrapped in a div that exposes the
  // lifted props, so the wiring assertions read attributes and the copy
  // assertions read the text the user actually sees.
  const { C4Diagnostics: RealC4Diagnostics } = await import(
    "@/components/kb/c4-diagnostics"
  );
  return {
    Spinner: () => <div>loading</div>,
    useC4Project: () => {
      // #8966: the verdict arrives via data — mount reads `derived` as the
      // initial GET's answer; each reload re-reads it as that GET's answer.
      // Stateful so a post-save reload applies the verdict a test staged —
      // the real hook setData's the fresh payload; a static mock would leave
      // `data.stale` reading the stale mount value forever.
      const [data, setData] = useState(() => ({
        dump: { foo: 1 },
        diagnostics: [] as never[],
        sources: { "model.c4": "x" } as Record<string, string>,
        stale: reloadState.derived,
      }));
      return {
        data,
        error: null,
        loading: false,
        // A test can hold the reload open (reloadGate) to model a save that is
        // still in flight when the user navigates.
        reload: (...args: unknown[]) => {
          reloadState.reload(...args);
          return (reloadState.gate ?? Promise.resolve()).then(() =>
            setData((d) => ({ ...d, stale: reloadState.derived })),
          );
        },
      };
    },
    C4Canvas: () => <div data-testid="c4-canvas" />,
    // Expose the `stale` prop so the staleness-wiring test can assert C4Workspace
    // flips it to true after a save (the lifted-state honesty signal).
    C4Diagnostics: (props: React.ComponentProps<typeof RealC4Diagnostics>) => (
      <div
        data-testid="c4-diagnostics"
        data-stale={props.stale ? "true" : "false"}
        data-stale-diagnostic={props.staleDiagnostic ?? ""}
      >
        <RealC4Diagnostics {...props} />
      </div>
    ),
    // Surface onSaved as affordances so the test can drive a save whose server
    // re-render succeeded (rerendered:true), failed with no reason (false), or
    // failed WITH a reason (false + diagnostic), without the real PUT/CodeMirror
    // plumbing.
    C4CodePanel: ({
      onSaved,
      allowResave,
    }: {
      onSaved: (
        rerendered: boolean,
        diagnostic?: string,
      ) => void | Promise<void>;
      allowResave?: boolean;
    }) => (
      <>
        <span data-testid="c4-allow-resave" data-value={allowResave ? "true" : "false"} />
        <button data-testid="c4-save-ok" onClick={() => void onSaved(true)}>
          save-ok
        </button>
        <button data-testid="c4-save-fail" onClick={() => void onSaved(false)}>
          save-fail
        </button>
        <button
          data-testid="c4-save-fail-diag"
          onClick={() => void onSaved(false, "diagram not updated: x")}
        >
          save-fail-diag
        </button>
      </>
    ),
  };
});

const CONTEXT_PATH = "knowledge-base/diagrams/c4-model.md";

// #8739 — the DOM event ws-client re-broadcasts when a c4_diagram_saved frame
// arrives. Imported (not a literal) so a rename updates both sides.
import { C4_DIAGRAM_SAVED_EVENT } from "@/lib/c4-constants";

/**
 * Mounts C4Workspace under a real-ish KbChatContext provider that models the
 * C4 page wiring: suppressSidebar=true (side panel suppressed) + a lifted
 * embeddedConciergeOpen signal the SHARED header trigger drives via
 * revealEmbeddedConcierge. The header KbChatTrigger is rendered alongside so
 * the test exercises the SAME top-bar control the markdown viewer uses.
 */
function ProviderHarness({
  suppressSidebar,
  children,
}: {
  suppressSidebar: boolean;
  children: React.ReactNode;
}) {
  const [embeddedConciergeOpen, setEmbedded] = useState(true);
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const value: KbChatContextValue = {
    open: sidebarOpen,
    openSidebar: () => setSidebarOpen(true),
    closeSidebar: () => setSidebarOpen(false),
    contextPath: CONTEXT_PATH,
    enabled: true,
    messageCount: 0,
    setMessageCount: () => {},
    suppressSidebar,
    setSuppressSidebar: () => {},
    embeddedConciergeOpen,
    revealEmbeddedConcierge: () => setEmbedded(true),
    collapseEmbeddedConcierge: () => setEmbedded(false),
  };
  return <KbChatContext.Provider value={value}>{children}</KbChatContext.Provider>;
}

async function c4Tree(
  suppressSidebar = true,
  c4Edit = true,
  dirPath = "knowledge-base/diagrams",
) {
  const { default: C4Workspace } = await import("@/components/kb/c4-workspace");
  return (
    <FeatureFlagProvider flags={flagSnapshot(c4Edit)}>
      <ProviderHarness suppressSidebar={suppressSidebar}>
        {/* The shared top-bar trigger (as KbContentHeader renders it on C4). */}
        <KbChatTrigger fallbackHref="/dashboard/chat/new" />
        <C4Workspace
          viewId="index"
          dirPath={dirPath}
          contextPath={CONTEXT_PATH}
        />
      </ProviderHarness>
    </FeatureFlagProvider>
  );
}

async function renderC4WithHeader(
  suppressSidebar = true,
  c4Edit = true,
  dirPath?: string,
) {
  return render(await c4Tree(suppressSidebar, c4Edit, dirPath));
}

// The copy itself is pinned literally in c4-shared.test.tsx.
const { SUPERSEDED_LINE: SUPERSEDED } = await import("@/components/kb/c4-diagnostics");

/**
 * #7222 — C4Workspace picks its topology from a live matchMedia read (it is
 * `ssr: false`-loaded, so there is no hydration seam to protect). happy-dom
 * defaults to 1024px, which is why every test above exercises the DESKTOP
 * split without stubbing anything; the mobile arm has to say so explicitly.
 */
function stubViewport(mobile: boolean) {
  vi.stubGlobal("matchMedia", (query: string) => ({
    matches: query.includes("max-width") ? mobile : !mobile,
    media: query,
    addEventListener: () => {},
    removeEventListener: () => {},
  }));
}

beforeEach(() => {
  vi.clearAllMocks();
  reloadState.derived = undefined;
});

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("C4Workspace — header-driven Concierge consistency (Workstream C)", () => {
  it("C4-C1: exactly one [data-kb-chat] mounts on a C4 doc (no double-mount)", async () => {
    const { container } = await renderC4WithHeader();
    expect(container.querySelectorAll("[data-kb-chat]")).toHaveLength(1);
  });

  it("C4-C2: the floating 'Open Concierge' pill is gone", async () => {
    await renderC4WithHeader();
    expect(screen.queryByLabelText("Open Concierge")).toBeNull();
  });

  it("C4-C3: the header trigger reveals a collapsed Concierge", async () => {
    await renderC4WithHeader();
    // Collapse via the chevron, then reveal via the SHARED top-bar trigger.
    fireEvent.click(screen.getByLabelText("Collapse Concierge"));
    expect(screen.queryByTestId("kb-chat-content")).toBeNull();

    fireEvent.click(screen.getByRole("button", { name: /ask about this document/i }));
    const chat = screen.getByTestId("kb-chat-content");
    expect(chat).toBeTruthy();
    expect(chat.getAttribute("data-context-path")).toBe(CONTEXT_PATH);
  });

  it("C4-C4: the chevron AND the KbChatContent X both collapse it", async () => {
    await renderC4WithHeader();
    // Chevron collapse.
    fireEvent.click(screen.getByLabelText("Collapse Concierge"));
    expect(screen.queryByTestId("kb-chat-content")).toBeNull();
    expect(screen.queryByTestId("resize-handle")).toBeNull();

    // Reveal then collapse via the X (Close panel) in KbChatContent's header.
    fireEvent.click(screen.getByRole("button", { name: /ask about this document/i }));
    fireEvent.click(screen.getByLabelText("Close panel"));
    expect(screen.queryByTestId("kb-chat-content")).toBeNull();
  });

  it("C4-C4b: Concierge stays mounted across the Concierge/Code tab toggle", async () => {
    await renderC4WithHeader();
    // Toggle to Code and back; the Concierge thread mount persists (CSS-hidden,
    // not unmounted) so the [data-kb-chat] marker survives the tab switch.
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    fireEvent.click(screen.getByRole("button", { name: "Concierge" }));
    expect(screen.getByTestId("kb-chat-content")).toBeTruthy();
  });

  it("C4-C6: a successful re-render does NOT flag stale; a failed re-render WITH a reason does (Layer 2)", async () => {
    await renderC4WithHeader();
    // Fresh load — no edit yet, banner absent.
    expect(
      screen.getByTestId("c4-diagnostics").getAttribute("data-stale"),
    ).toBe("false");

    fireEvent.click(screen.getByRole("button", { name: "Code" }));

    // Save where the server re-rendered (rerendered:true) → diagram is fresh, no banner.
    fireEvent.click(screen.getByTestId("c4-save-ok"));
    await waitFor(() =>
      expect(
        screen.getByTestId("c4-diagnostics").getAttribute("data-stale"),
      ).toBe("false"),
    );

    // Save where the re-render failed WITH a reason → stale banner shows.
    // (A reasonless rerendered:false is the supersede shape — #8966 defers it
    // to the GET verdict; see the derived-staleness block below.)
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(
        screen.getByTestId("c4-diagnostics").getAttribute("data-stale"),
      ).toBe("true"),
    );
  });

  it("C4-C7 (#8695): the banner states the save's reason; every save replaces or clears it", async () => {
    await renderC4WithHeader();
    const banner = () => screen.getByTestId("c4-diagnostics");
    fireEvent.click(screen.getByRole("button", { name: "Code" }));

    // Failed WITH a reason → the reason is lifted and rendered (capitalised).
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(banner().getAttribute("data-stale-diagnostic")).toBe(
        "diagram not updated: x",
      ),
    );
    expect(banner().getAttribute("data-stale")).toBe("true");
    expect(screen.getByText("Diagram not updated: x")).toBeTruthy();
    expect(screen.queryByText(SUPERSEDED)).toBeNull();

    // A following successful save CLEARS it (no leftover reason).
    fireEvent.click(screen.getByTestId("c4-save-ok"));
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("false"),
    );
    expect(banner().getAttribute("data-stale-diagnostic")).toBe("");
    expect(screen.queryByText("Diagram not updated: x")).toBeNull();

    // Reason again, then a no-reason failure (the supersede shape — #8966):
    // with no GET verdict it DEFERS — the prior diagnostic and banner persist
    // untouched rather than being replaced by the supersede line.
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(screen.getByText("Diagram not updated: x")).toBeTruthy(),
    );
    fireEvent.click(screen.getByTestId("c4-save-fail"));
    await new Promise((r) => setTimeout(r, 0));
    expect(banner().getAttribute("data-stale")).toBe("true");
    expect(banner().getAttribute("data-stale-diagnostic")).toBe(
      "diagram not updated: x",
    );
    expect(screen.getByText("Diagram not updated: x")).toBeTruthy();
    expect(screen.queryByText(SUPERSEDED)).toBeNull();
  });

  it("C4-C8 (#8695): a folder change resets the banner; returning does not resurrect it", async () => {
    const DIR_A = "knowledge-base/diagrams";
    const DIR_B = "knowledge-base/other-diagrams";
    const { rerender } = render(await c4Tree(true, true, DIR_A));
    const banner = () => screen.getByTestId("c4-diagnostics");
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(screen.getByText("Diagram not updated: x")).toBeTruthy(),
    );

    // Client navigation to another diagrams folder (same C4Workspace instance —
    // the KB page renders it without a `key`).
    rerender(await c4Tree(true, true, DIR_B));
    expect(banner().getAttribute("data-stale")).toBe("false");
    expect(banner().getAttribute("data-stale-diagnostic")).toBe("");
    expect(screen.queryByText(/out of date/i)).toBeNull();
    expect(screen.queryByText("Diagram not updated: x")).toBeNull();

    // Staleness belongs to folder A's model, which is still stale: returning
    // shows A's own reason again, never another folder's.
    rerender(await c4Tree(true, true, DIR_A));
    expect(banner().getAttribute("data-stale")).toBe("true");
    expect(screen.getByText("Diagram not updated: x")).toBeTruthy();
  });

  it("C4-C10 (#8695): Save is re-enabled while stale, and a late success for another folder does not clear this folder's banner", async () => {
    const DIR_A = "knowledge-base/diagrams";
    const DIR_B = "knowledge-base/other-diagrams";
    const allow = () => screen.getByTestId("c4-allow-resave").getAttribute("data-value");
    const { rerender } = render(await c4Tree(true, true, DIR_B));
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    expect(allow()).toBe("false");
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() => expect(screen.getByText("Diagram not updated: x")).toBeTruthy());
    expect(allow()).toBe("true");
    // A save made in folder A that succeeds late must leave B's banner alone.
    rerender(await c4Tree(true, true, DIR_A));
    let release!: () => void;
    reloadState.gate = new Promise<void>((r) => (release = r));
    try {
      fireEvent.click(screen.getByTestId("c4-save-ok"));
      rerender(await c4Tree(true, true, DIR_B));
      release();
      await reloadState.gate;
      await new Promise((r) => setTimeout(r, 0));
      expect(screen.getByText("Diagram not updated: x")).toBeTruthy();
    } finally {
      reloadState.gate = null;
    }
  });

  it("C4-C9 (#8695): a save still in flight when the user changes folder does not mark the new folder", async () => {
    const DIR_A = "knowledge-base/diagrams";
    const DIR_B = "knowledge-base/other-diagrams";
    let release!: () => void;
    reloadState.gate = new Promise<void>((r) => (release = r));
    try {
      const { rerender } = render(await c4Tree(true, true, DIR_A));
      fireEvent.click(screen.getByRole("button", { name: "Code" }));
      fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
      rerender(await c4Tree(true, true, DIR_B));
      release();
      await reloadState.gate;
      await new Promise((r) => setTimeout(r, 0));
      const banner = screen.getByTestId("c4-diagnostics");
      expect(banner.getAttribute("data-stale")).toBe("false");
      expect(banner.getAttribute("data-stale-diagnostic")).toBe("");
      expect(screen.queryByText("Diagram not updated: x")).toBeNull();
      // The late result is attributed to the folder it was saved in.
      rerender(await c4Tree(true, true, DIR_A));
      expect(screen.getByText("Diagram not updated: x")).toBeTruthy();
    } finally {
      reloadState.gate = null;
    }
  });

  it("C4-C5: markdown viewer (no suppressSidebar) — trigger opens the SIDE panel, not the embedded reveal", async () => {
    // When suppressSidebar is false (markdown viewer), the same trigger calls
    // openSidebar (the side-panel path) — the C4 embedded reveal is untouched.
    // Render only the header trigger under a non-suppressed provider.
    let openedSide = false;
    const value: KbChatContextValue = {
      open: false,
      openSidebar: () => {
        openedSide = true;
      },
      closeSidebar: () => {},
      contextPath: CONTEXT_PATH,
      enabled: true,
      messageCount: 0,
      setMessageCount: () => {},
      suppressSidebar: false,
      setSuppressSidebar: () => {},
      embeddedConciergeOpen: true,
      revealEmbeddedConcierge: () => {
        throw new Error("must not reveal embedded on the markdown path");
      },
      collapseEmbeddedConcierge: () => {},
    };
    render(
      <KbChatContext.Provider value={value}>
        <KbChatTrigger fallbackHref="/dashboard/chat/new" />
      </KbChatContext.Provider>,
    );
    fireEvent.click(screen.getByRole("button", { name: /ask about this document/i }));
    expect(openedSide).toBe(true);
  });
});

describe("C4Workspace — c4_diagram_saved Concierge-save notice (#8739)", () => {
  // Production dirPath shape: KB-relative dirname, no `knowledge-base/` prefix
  // (page.tsx passes `pathSegments.slice(0, -1).join("/")` — the prefix is
  // contextPath's).
  const DIR = "engineering/architecture/diagrams";
  const banner = () => screen.getByTestId("c4-diagnostics");

  // Async act: the listener's `setStaleSave` lands after `await reload()` —
  // one microtask past the dispatch — and must flush inside act.
  async function fireSaved(detail: {
    dirPath: string;
    rerendered: boolean;
    diagnostic?: string | null;
  }) {
    await act(async () => {
      window.dispatchEvent(new CustomEvent(C4_DIAGRAM_SAVED_EVENT, { detail }));
    });
  }

  beforeEach(() => {
    // happy-dom ships a real fetch; the event handler triggers a refetch of
    // /api/kb/c4/project. The mocked useC4Project never reaches it, but a
    // transitive consumer might — keep the suite off the loopback
    // (learnings: 2026-05-20-happy-dom-ws-fetch-blockade).
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => ({ ok: true, json: async () => ({}) })),
    );
  });

  it("a Concierge save for the open folder refetches and clears the stale banner", async () => {
    await renderC4WithHeader(true, true, DIR);
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("true"),
    );
    const callsBefore = reloadState.reload.mock.calls.length;

    await fireSaved({ dirPath: DIR, rerendered: true, diagnostic: null });

    await waitFor(() => {
      expect(reloadState.reload.mock.calls.length).toBeGreaterThan(callsBefore);
      expect(banner().getAttribute("data-stale")).toBe("false");
    });
    expect(banner().getAttribute("data-stale-diagnostic")).toBe("");
  });

  it("a Concierge save that did NOT re-render sets the banner with the server's diagnostic", async () => {
    await renderC4WithHeader(true, true, DIR);
    expect(banner().getAttribute("data-stale")).toBe("false");

    await fireSaved({
      dirPath: DIR,
      rerendered: false,
      diagnostic: "superseded by a newer save",
    });

    await waitFor(() => {
      expect(banner().getAttribute("data-stale")).toBe("true");
      expect(banner().getAttribute("data-stale-diagnostic")).toBe(
        "superseded by a newer save",
      );
    });
    expect(reloadState.reload).toHaveBeenCalled();
  });

  it("a frame for another folder is a no-op — no refetch, no banner", async () => {
    await renderC4WithHeader(true, true, DIR);

    await fireSaved({
      dirPath: "engineering/other-diagrams",
      rerendered: true,
      diagnostic: null,
    });
    await new Promise((r) => setTimeout(r, 0));

    expect(reloadState.reload).not.toHaveBeenCalled();
    expect(banner().getAttribute("data-stale")).toBe("false");
    expect(banner().getAttribute("data-stale-diagnostic")).toBe("");
  });

  it("refetches silently on concierge reopen — the recovery point for a save that landed while the socket was gone", async () => {
    await renderC4WithHeader(true, true, DIR);
    const callsBefore = reloadState.reload.mock.calls.length;

    // Collapse unmounts the socket-owning concierge panel — a save landing
    // now emits nothing. Reopen is the in-page recovery.
    fireEvent.click(screen.getByLabelText("Collapse Concierge"));
    expect(screen.queryByTestId("kb-chat-content")).toBeNull();
    fireEvent.click(
      screen.getByRole("button", { name: /ask about this document/i }),
    );

    await waitFor(() =>
      expect(reloadState.reload.mock.calls.length).toBeGreaterThan(
        callsBefore,
      ),
    );
    expect(reloadState.reload).toHaveBeenLastCalledWith({ silent: true });
  });
});

// #8966 — the derived verdict is authoritative when present; the frame/save
// outcome is the fallback for a GET that produced none. The mock's
// `reloadState.derived` models what the LAST GET answered (`undefined` =
// absent, "no verdict" — NOT false).
describe("C4Workspace — GET-derived staleness precedence (#8966)", () => {
  const DIR = "engineering/architecture/diagrams"; // canonical, KB-relative
  const banner = () => screen.getByTestId("c4-diagnostics");
  const CONCIERGE_LINE = "Ask the Concierge to re-render this diagram.";

  async function fireSaved(detail: {
    dirPath: string;
    rerendered: boolean;
    diagnostic?: string | null;
  }) {
    await act(async () => {
      window.dispatchEvent(new CustomEvent(C4_DIAGRAM_SAVED_EVENT, { detail }));
    });
  }

  it("D-C1: a remount resurrects the banner from a stale:true GET — no frame, no save needed", async () => {
    reloadState.derived = true;
    await renderC4WithHeader(true, true, DIR);
    expect(banner().getAttribute("data-stale")).toBe("true");
    expect(screen.getByText(/out of date/i)).toBeTruthy();
  });

  it("D-C2: stale:false on the GET clears a frame-set banner — present is authoritative", async () => {
    // Banner first, on an absent verdict…
    await renderC4WithHeader(true, true, DIR);
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("true"),
    );
    // …then the next GET derives clean. The supersede-shaped frame would defer
    // on its own, but the verdict settles it.
    reloadState.derived = false;
    await fireSaved({ dirPath: DIR, rerendered: false, diagnostic: null });
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("false"),
    );
  });

  it("D-C3: stale:true outranks even a rerendered:true frame — ordering subsume, not edge order", async () => {
    reloadState.derived = true;
    await renderC4WithHeader(true, true, DIR);
    await fireSaved({ dirPath: DIR, rerendered: true, diagnostic: null });
    await new Promise((r) => setTimeout(r, 0));
    expect(banner().getAttribute("data-stale")).toBe("true");
  });

  it("D-C4: a supersede-shape frame with an ABSENT verdict leaves existing state untouched", async () => {
    await renderC4WithHeader(true, true, DIR);
    // No prior banner → supersede cannot create one (a superseding save's
    // model commit is already live; self-setting would lie).
    await fireSaved({ dirPath: DIR, rerendered: false, diagnostic: null });
    await new Promise((r) => setTimeout(r, 0));
    expect(banner().getAttribute("data-stale")).toBe("false");
    // An EARNED banner is not cleared by a supersede either — the reason it
    // gave may still be true.
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("true"),
    );
    await fireSaved({ dirPath: DIR, rerendered: false, diagnostic: null });
    await new Promise((r) => setTimeout(r, 0));
    expect(banner().getAttribute("data-stale")).toBe("true");
    expect(banner().getAttribute("data-stale-diagnostic")).toBe(
      "diagram not updated: x",
    );
  });

  it("D-C5: a diagnostic frame under a stale verdict keeps the reason; flag-off canonical dir gets the Concierge line instead", async () => {
    reloadState.derived = true;
    await renderC4WithHeader(true, true, DIR);
    await fireSaved({
      dirPath: DIR,
      rerendered: false,
      diagnostic: "rate limited",
    });
    await waitFor(() =>
      expect(banner().getAttribute("data-stale-diagnostic")).toBe(
        "rate limited",
      ),
    );
    // Same verdict with no outcome diagnostic → the resolved action line.
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    // (flag ON → supersede line stays the action copy)
    expect(screen.getByText(/out of date/i)).toBeTruthy();
  });

  it("D-C6: flag OFF + canonical dir → the banner's action is the Concierge, not Save", async () => {
    reloadState.derived = true;
    await renderC4WithHeader(true, false, DIR);
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("true"),
    );
    expect(screen.getByText(CONCIERGE_LINE)).toBeTruthy();
    // A flag-off banner must not point at the dead Save affordance.
    expect(screen.queryByText(SUPERSEDED)).toBeNull();
  });

  it("D-C7: flag OFF + non-canonical dir → the export line (Concierge cannot write there)", async () => {
    reloadState.derived = true;
    await renderC4WithHeader(true, false, "product/diagrams");
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("true"),
    );
    expect(
      screen.getByText(
        /re-run the diagram export for this folder/i,
      ),
    ).toBeTruthy();
    expect(screen.queryByText(CONCIERGE_LINE)).toBeNull();
  });

  it("D-C8: the amber strip announces itself (aria-live) — a derived verdict appears with no user action", async () => {
    reloadState.derived = true;
    await renderC4WithHeader(true, true, DIR);
    const strip = document.querySelector('[aria-live="polite"]');
    expect(strip).toBeTruthy();
    expect(strip?.textContent).toContain("out of date");
  });

  it("D-C9: a present verdict RETIRES the fallback — a later ABSENT GET must not resurrect a cleared banner", async () => {
    // Earn the banner (absent verdict + failing save outcome).
    await renderC4WithHeader(true, true, DIR);
    fireEvent.click(screen.getByRole("button", { name: "Code" }));
    fireEvent.click(screen.getByTestId("c4-save-fail-diag"));
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("true"),
    );
    // A verdict arrives and clears it — and the fallback with it.
    reloadState.derived = false;
    await fireSaved({ dirPath: DIR, rerendered: false, diagnostic: null });
    await waitFor(() =>
      expect(banner().getAttribute("data-stale")).toBe("false"),
    );
    // A later GET answers ABSENT (grace window / derivation failure): the
    // retired staleSave must not resurrect the banner.
    reloadState.derived = undefined;
    await fireSaved({ dirPath: DIR, rerendered: false, diagnostic: null });
    await new Promise((r) => setTimeout(r, 0));
    expect(banner().getAttribute("data-stale")).toBe("false");
  });
});

describe("C4Workspace — c4-edit flag gates the Code tab (AC3/AC10)", () => {
  it("AC3: flag OFF ⇒ no Code tab button, C4CodePanel never mounts, Concierge is default", async () => {
    await renderC4WithHeader(true, false);
    // No "Code" tab button.
    expect(screen.queryByRole("button", { name: "Code" })).toBeNull();
    // The C4CodePanel save affordances never render (panel not mounted).
    expect(screen.queryByTestId("c4-save-ok")).toBeNull();
    expect(screen.queryByTestId("c4-save-fail")).toBeNull();
    // The Concierge is present and is the default surface.
    expect(screen.getByTestId("kb-chat-content")).toBeTruthy();
  });

  it("AC3: flag ON ⇒ the Code tab button is present", async () => {
    await renderC4WithHeader(true, true);
    expect(screen.getByRole("button", { name: "Code" })).toBeTruthy();
  });

  it("AC10: flag OFF ⇒ a discoverability hint points users to the Concierge", async () => {
    await renderC4WithHeader(true, false);
    expect(
      screen.getByText(/ask the Concierge/i),
    ).toBeTruthy();
  });

  it("AC10: flag ON ⇒ the discoverability hint is absent (Code tab handles editing)", async () => {
    await renderC4WithHeader(true, true);
    expect(screen.queryByText(/ask the Concierge/i)).toBeNull();
  });
});

describe("#7222 — C4Workspace Concierge topology below `md`", () => {
  it("hosts the revealed Concierge in the full-screen takeover, not a split column", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    // The takeover chrome is present and the resizable split is NOT: a splitter
    // with nothing on its far side is the compressed-panes layout the operator
    // hit. `getByTestId` reaches it because the modal portals to <body>, which
    // RTL's `screen` queries (unlike `container`) cover.
    expect(screen.getByTestId("kb-chat-fullscreen-header")).toBeTruthy();
    expect(screen.queryByTestId("resize-handle")).toBeNull();
  });

  it("keeps the desktop split column and no takeover above `md`", async () => {
    stubViewport(false);
    await renderC4WithHeader();

    // The discriminator for the test above.
    expect(screen.queryByTestId("kb-chat-fullscreen-header")).toBeNull();
    expect(screen.getByTestId("resize-handle")).toBeTruthy();
  });

  it("is a real modal — aria-modal dialog, not a bare stacked div", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    // The rejected alternative was an in-workspace `absolute` div: no backdrop,
    // no focus trap, no aria-modal, and the z-50 nav drawer free to stack over
    // it. Asserting the dialog contract is what keeps that from creeping back.
    const dialog = screen.getByRole("dialog");
    expect(dialog.getAttribute("aria-modal")).toBe("true");
    expect(dialog.getAttribute("aria-label")).toMatch(/c4-model\.md/);
  });

  it("names the document it is asking about", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    // The context block is what compensates for hiding the document (decision
    // 5) — without it a full takeover leaves the user with no subject on screen.
    expect(screen.getByText(/asking about/i)).toBeTruthy();
    expect(screen.getByText("c4-model.md")).toBeTruthy();
  });

  it("still mounts exactly one Concierge on mobile (the two hosts share one window)", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    // Building the window once and choosing its HOST — rather than writing two
    // breakpoint branches — is what makes this structural. A CSS dual-render
    // would put two ChatSurfaces on the same contextPath, sharing one draft key.
    expect(document.body.querySelectorAll("[data-kb-chat]")).toHaveLength(1);
    expect(screen.getAllByTestId("kb-chat-content")).toHaveLength(1);
  });

  it("drops the inner collapse chevron so the takeover header owns the close", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    // Two chevrons doing the same job in adjacent bars reads as a bug.
    expect(screen.queryByLabelText("Collapse Concierge")).toBeNull();
    expect(screen.getByTestId("kb-chat-fullscreen-back")).toBeTruthy();
  });

  it("the takeover's back control dismisses it and leaves the diagram full-width", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    fireEvent.click(screen.getByRole("button", { name: "Return to file preview" }));
    expect(screen.queryByTestId("kb-chat-fullscreen-header")).toBeNull();
    expect(screen.queryByTestId("kb-chat-content")).toBeNull();
    // The diagram is never unmounted by the takeover — it is underneath.
    expect(screen.getByTestId("c4-canvas")).toBeTruthy();
  });

  it("the shared header trigger re-opens it as a takeover after a dismiss", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    fireEvent.click(screen.getByRole("button", { name: "Return to file preview" }));
    fireEvent.click(
      screen.getByRole("button", { name: /ask about this document/i }),
    );
    expect(screen.getByTestId("kb-chat-fullscreen-header")).toBeTruthy();
  });

  it("announces the open so the nav drawer can close (two z-50 surfaces)", async () => {
    stubViewport(true);
    const heard: string[] = [];
    const onOpen = () => heard.push("open");
    window.addEventListener("soleur:chat-overlay-open", onOpen);

    await renderC4WithHeader();
    window.removeEventListener("soleur:chat-overlay-open", onOpen);

    // Exclusivity by state, not by paint order — the layout listens for this.
    expect(heard.length).toBeGreaterThan(0);
  });
});

describe("#7326 — the Concierge column fills its host", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("gives the Concierge wrapper a FLEX parent, not a bare h-full block", async () => {
    stubViewport(true);
    await renderC4WithHeader();

    // The wrapper immediately around KbChatContent. A `display:block` box gives
    // its child no flex parent, so KbChatContent's root `flex-1` resolved
    // against nothing and the column stopped at CONTENT height — on a phone
    // that left roughly half the takeover empty below the composer.
    const wrapper = document.querySelector("[data-kb-chat]")
      ?.parentElement as HTMLElement;
    expect(wrapper).toBeTruthy();
    expect(wrapper.className).toContain("flex");
    expect(wrapper.className).toContain("flex-col");
    expect(wrapper.className).toContain("flex-1");
    // min-h-0 so the message list scrolls instead of shoving the composer out.
    expect(wrapper.className).toContain("min-h-0");
    expect(wrapper.className).not.toBe("h-full");
  });

  it("keeps that wrapper a flex column on desktop too (same bug, same fix)", async () => {
    stubViewport(false);
    await renderC4WithHeader();

    const wrapper = document.querySelector("[data-kb-chat]")
      ?.parentElement as HTMLElement;
    expect(wrapper.className).toContain("flex-col");
    expect(wrapper.className).toContain("min-h-0");
  });

  it("hands the takeover host the mobileTakeover flag, and desktop none", async () => {
    stubViewport(true);
    await renderC4WithHeader();
    expect(screen.getByTestId("kb-chat-content").dataset.mobileTakeover).toBe(
      "true",
    );
  });
});
