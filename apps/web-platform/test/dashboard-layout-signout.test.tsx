import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, cleanup, fireEvent, waitFor, within } from "@testing-library/react";
import { createUseTeamNamesMock } from "./mocks/use-team-names";
import { ThemeProvider } from "@/components/theme/theme-provider";

const stubMatchMedia = () => ({
  matches: false,
  addEventListener: () => {},
  removeEventListener: () => {},
});

function Wrap({ children }: { children: React.ReactNode }) {
  return <ThemeProvider>{children}</ThemeProvider>;
}

const {
  pushMock,
  assignMock,
  signOutMock,
  removeAllChannelsMock,
  reportSilentFallbackMock,
} = vi.hoisted(() => ({
  pushMock: vi.fn(),
  // GAP C (ADR-067 staleTimes): sign-out now HARD-navs to /login via
  // window.location.assign instead of a soft router.push.
  assignMock: vi.fn(),
  signOutMock: vi.fn(
    (): Promise<{ error: Error | null }> => Promise.resolve({ error: null }),
  ),
  removeAllChannelsMock: vi.fn(() => Promise.resolve(["ok"])),
  reportSilentFallbackMock: vi.fn(),
}));

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: pushMock, refresh: vi.fn() }),
  usePathname: () => "/dashboard",
  useParams: () => ({}),
}));

vi.mock("@/lib/supabase/client", () => ({
  createClient: () => ({
    auth: {
      getSession: () =>
        Promise.resolve({ data: { session: null }, error: null }),
      getUser: () => Promise.resolve({ data: { user: null }, error: null }),
      signOut: signOutMock,
      onAuthStateChange: () => ({
        data: { subscription: { unsubscribe: vi.fn() } },
      }),
    },
    from: () => ({
      select: () => ({
        eq: () => ({
          single: () => Promise.resolve({ data: null, error: null }),
          maybeSingle: () => Promise.resolve({ data: null, error: null }),
        }),
      }),
    }),
    channel: () => ({
      on: vi.fn().mockReturnThis(),
      subscribe: vi.fn().mockReturnThis(),
    }),
    removeChannel: vi.fn(),
    removeAllChannels: removeAllChannelsMock,
  }),
}));

vi.mock("@/hooks/use-team-names", () => ({
  TeamNamesProvider: ({ children }: { children: React.ReactNode }) => children,
  useTeamNames: () => createUseTeamNamesMock(),
}));

vi.mock("@/lib/client-observability", () => ({
  reportSilentFallback: reportSilentFallbackMock,
}));

const fetchMock = vi.fn(() =>
  Promise.resolve({
    ok: true,
    json: () => Promise.resolve({ isAdmin: false }),
  } as Response),
);

let originalAssign: typeof window.location.assign;
beforeEach(() => {
  vi.stubGlobal("fetch", fetchMock);
  vi.stubGlobal("matchMedia", stubMatchMedia);
  fetchMock.mockClear();
  pushMock.mockClear();
  assignMock.mockClear();
  signOutMock.mockClear();
  removeAllChannelsMock.mockClear();
  reportSilentFallbackMock.mockClear();
  signOutMock.mockImplementation(() => Promise.resolve({ error: null }));
  removeAllChannelsMock.mockImplementation(() => Promise.resolve(["ok"]));
  // Override only window.location.assign (GAP C hard nav) so the rest of the
  // real happy-dom location (href/pathname/origin) stays intact for the layout.
  originalAssign = window.location.assign;
  Object.defineProperty(window.location, "assign", {
    configurable: true,
    writable: true,
    value: assignMock,
  });
});

afterEach(() => {
  Object.defineProperty(window.location, "assign", {
    configurable: true,
    writable: true,
    value: originalAssign,
  });
  vi.unstubAllGlobals();
  cleanup();
});

describe("DashboardLayout — Sign out confirmation modal", () => {
  async function renderDashboard() {
    // Phase 6: the (dashboard) layout is an async server component feeding
    // the client DashboardShell — tests render the shell directly with the
    // props the layout used to resolve via mount effects.
    const { DashboardShell } = await import(
      "@/app/(dashboard)/dashboard-shell"
    );
    return render(
      <Wrap>
        <DashboardShell
          isAdmin={false}
          userEmail={null}
          subscriptionStatus={null}
        >
          <div data-testid="page">page</div>
        </DashboardShell>
      </Wrap>,
    );
  }

  function openModal() {
    const sidebarSignOut = screen.getByRole("button", { name: /sign out/i });
    fireEvent.click(sidebarSignOut);
    return screen.getByRole("dialog");
  }

  it("does not render the modal until the sidebar Sign out button is clicked", async () => {
    await renderDashboard();
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("opens the confirmation modal when the sidebar Sign out button is clicked", async () => {
    await renderDashboard();

    const dialog = openModal();

    expect(dialog).toBeInTheDocument();
    expect(signOutMock).not.toHaveBeenCalled();
    expect(removeAllChannelsMock).not.toHaveBeenCalled();
  });

  it("Cancel inside the modal closes it without signing out", async () => {
    await renderDashboard();
    const dialog = openModal();

    fireEvent.click(within(dialog).getByRole("button", { name: /cancel/i }));

    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    expect(signOutMock).not.toHaveBeenCalled();
    expect(removeAllChannelsMock).not.toHaveBeenCalled();
    expect(pushMock).not.toHaveBeenCalled();
  });

  it("Confirm inside the modal runs the teardown contract and redirects to /login", async () => {
    await renderDashboard();
    const dialog = openModal();

    fireEvent.click(within(dialog).getByRole("button", { name: "Sign out" }));

    await waitFor(() => {
      expect(signOutMock).toHaveBeenCalledTimes(1);
    });
    expect(removeAllChannelsMock).toHaveBeenCalledTimes(1);
    expect(assignMock).toHaveBeenCalledWith("/login");
  });

  it("still redirects when removeAllChannels rejects, and mirrors the error to Sentry", async () => {
    removeAllChannelsMock.mockImplementationOnce(() =>
      Promise.reject(new Error("phx_leave timeout")),
    );
    await renderDashboard();
    const dialog = openModal();

    fireEvent.click(within(dialog).getByRole("button", { name: "Sign out" }));

    await waitFor(() => {
      expect(assignMock).toHaveBeenCalledWith("/login");
    });

    expect(signOutMock).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackMock).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({ feature: "auth", op: "signOut" }),
    );
  });

  it("mirrors a signOut throw to Sentry and still pushes /login + force-clears local state", async () => {
    signOutMock.mockImplementationOnce(() =>
      Promise.reject(new Error("network failure")),
    );
    await renderDashboard();
    const dialog = openModal();

    fireEvent.click(within(dialog).getByRole("button", { name: "Sign out" }));

    await waitFor(() => {
      expect(assignMock).toHaveBeenCalledWith("/login");
    });

    // First call: original signOut() throws and is mirrored.
    // Second call: scope-"local" fallback purges local cookies/storage so a
    // shared device cannot inherit the authenticated session.
    expect(signOutMock).toHaveBeenCalledTimes(2);
    expect(signOutMock).toHaveBeenNthCalledWith(2, { scope: "local" });
    expect(reportSilentFallbackMock).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({
        feature: "auth",
        op: "signOut",
        extra: expect.objectContaining({ stage: "signOut.throw" }),
      }),
    );
  });

  it("mirrors a signOut { error } resolution and force-clears local state via scope:local fallback", async () => {
    signOutMock.mockImplementationOnce(() =>
      Promise.resolve({ error: new Error("admin signOut 500") }),
    );
    await renderDashboard();
    const dialog = openModal();

    fireEvent.click(within(dialog).getByRole("button", { name: "Sign out" }));

    await waitFor(() => {
      expect(assignMock).toHaveBeenCalledWith("/login");
    });

    expect(signOutMock).toHaveBeenCalledTimes(2);
    expect(signOutMock).toHaveBeenNthCalledWith(2, { scope: "local" });
    expect(reportSilentFallbackMock).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({
        feature: "auth",
        op: "signOut",
        extra: expect.objectContaining({ stage: "signOut.resultError" }),
      }),
    );
  });

  it("clears local state but reports nothing when the session had already ended (C10 of #14616)", async () => {
    signOutMock.mockImplementationOnce(() =>
      Promise.resolve({ error: Object.assign(new Error("Refresh Token Not Found"), { status: 400 }) }),
    );
    await renderDashboard();
    fireEvent.click(within(openModal()).getByRole("button", { name: "Sign out" }));
    await waitFor(() => expect(assignMock).toHaveBeenCalledWith("/login"));
    expect(signOutMock).toHaveBeenNthCalledWith(2, { scope: "local" });
    expect(reportSilentFallbackMock).not.toHaveBeenCalled();
  });
});
