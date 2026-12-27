import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";

vi.mock("next/font/local", () => ({
  default: () => ({ className: "mock-sans", variable: "--font-inter" }),
}));

const { mockRpc, mockRefreshSession, mockReportSilentFallback } = vi.hoisted(
  () => ({
    mockRpc: vi.fn(),
    mockRefreshSession: vi.fn(),
    mockReportSilentFallback: vi.fn(),
  }),
);

vi.mock("@/lib/supabase/client", () => ({
  createClient: () => ({
    rpc: mockRpc,
    auth: { refreshSession: mockRefreshSession },
  }),
}));

vi.mock("@/lib/client-observability", () => ({
  reportSilentFallback: (...a: unknown[]) => mockReportSilentFallback(...a),
}));

import {
  CREATE_FAILED_ERROR_CODE,
  FailedState,
} from "@/components/connect-repo/failed-state";
import {
  CONNECT_NOT_ELIGIBLE_CODE,
  INSTALLATION_NOT_BOUND_CODE,
  QUIET_WINDOW_CODE,
  REPO_ACCESS_DENIED_CODE,
  REPO_CREATE_UNAVAILABLE_CODE,
  WORKSPACE_OWNER_REQUIRED_CODE,
} from "@/lib/repo-connect-codes";

describe("<FailedState> code-mapped copy", () => {
  test("REPO_ACCESS_REVOKED renders reinstall copy + CTA", () => {
    render(
      <FailedState
        onRetry={() => {}}
        errorCode="REPO_ACCESS_REVOKED"
        errorMessage="fatal: access revoked"
      />,
    );
    expect(
      screen.getAllByText(/no longer has access/i).length,
    ).toBeGreaterThanOrEqual(1);
    expect(
      screen.getByRole("button", { name: /reinstall/i }),
    ).toBeInTheDocument();
  });

  test("REPO_NOT_FOUND renders 'Repository not found' + choose-different CTA", () => {
    render(
      <FailedState
        onRetry={() => {}}
        errorCode="REPO_NOT_FOUND"
        errorMessage="fatal: not found"
      />,
    );
    expect(screen.getByText(/repository not found/i)).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /choose a different/i }),
    ).toBeInTheDocument();
  });

  test("CLONE_TIMEOUT renders timeout copy + retry CTA", () => {
    render(
      <FailedState
        onRetry={() => {}}
        errorCode="CLONE_TIMEOUT"
        errorMessage="timeout exceeded"
      />,
    );
    expect(screen.getByText(/timed out/i)).toBeInTheDocument();
  });

  test("AUTH_FAILED renders authentication-failed copy + reinstall CTA", () => {
    render(
      <FailedState
        onRetry={() => {}}
        errorCode="AUTH_FAILED"
        errorMessage="fatal: could not read Username"
      />,
    );
    expect(screen.getByText(/authentication failed/i)).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /reinstall/i }),
    ).toBeInTheDocument();
  });

  test("legacy row (errorCode undefined) renders generic 'Project Setup Failed'", () => {
    render(
      <FailedState
        onRetry={() => {}}
        errorMessage="some old raw stderr from an older deploy"
      />,
    );
    expect(screen.getByText(/project setup failed/i)).toBeInTheDocument();
  });

  test("raw errorMessage is wrapped in <details> collapsed by default", () => {
    const { container } = render(
      <FailedState
        onRetry={() => {}}
        errorCode="CLONE_UNKNOWN"
        errorMessage="fatal: raw git stderr"
      />,
    );
    const details = container.querySelector("details");
    expect(details).not.toBeNull();
    expect(details!.hasAttribute("open")).toBe(false);
    expect(details!.textContent).toContain("fatal: raw git stderr");
  });

  test("Try Again button invokes onRetry", () => {
    const onRetry = vi.fn();
    render(
      <FailedState
        onRetry={onRetry}
        errorCode="CLONE_UNKNOWN"
        errorMessage="boom"
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /try again/i }));
    expect(onRetry).toHaveBeenCalledTimes(1);
  });
});

describe("<FailedState> installation_not_bound", () => {
  test("renders Frame A copy, apply and inline removal links, and the dashboard callback", () => {
    const onRetry = vi.fn();
    const onSkip = vi.fn();
    render(
      <FailedState
        onRetry={onRetry}
        onSkip={onSkip}
        errorCode={INSTALLATION_NOT_BOUND_CODE}
      />,
    );

    expect(
      screen.getByRole("heading", {
        name: "Repo connection isn't available for your account yet",
      }),
    ).toBeInTheDocument();
    expect(
      screen.getByText(
        "Repository connection is currently limited to Soleur Beta Testers. Nothing was connected to your Soleur workspace.",
      ),
    ).toBeInTheDocument();
    expect(screen.getByText("Apply as a Beta Tester.")).toBeInTheDocument();
    expect(
      screen.getByText(/Already accepted: keep the app installed, and reply to your onboarding email/),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("link", { name: "Apply as a Beta Tester" }),
    ).toHaveAttribute("href", "https://soleur.ai/pricing/#apply");
    expect(
      screen.getByRole("link", { name: "remove the app" }),
    ).toHaveAttribute("href", "https://github.com/settings/installations");

    fireEvent.click(
      screen.getByRole("button", { name: "Continue to dashboard" }),
    );
    expect(onSkip).toHaveBeenCalledTimes(1);
    expect(onRetry).not.toHaveBeenCalled();
    expect(
      screen.queryByRole("button", { name: "GitHub Status Page" }),
    ).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Resume on GitHub" })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Try Again" })).not.toBeInTheDocument();
  });

  test("workspace_owner_required renders truthful non-owner copy with Continue to dashboard and hides GitHub Status Page", () => {
    const onSkip = vi.fn();
    render(
      <FailedState
        onRetry={vi.fn()}
        onSkip={onSkip}
        errorCode={WORKSPACE_OWNER_REQUIRED_CODE}
      />,
    );

    expect(
      screen.getByRole("heading", {
        name: "Only the workspace owner can connect a repository",
      }),
    ).toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "GitHub Status Page" }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "Try Again" }),
    ).not.toBeInTheDocument();
    fireEvent.click(
      screen.getByRole("button", { name: "Continue to dashboard" }),
    );
    expect(onSkip).toHaveBeenCalledTimes(1);
  });

  test("connect_not_eligible renders truthful 2-step pre-redirect Frame A copy and fires onApply / onSkip", () => {
    const onRetry = vi.fn();
    const onSkip = vi.fn();
    const onApply = vi.fn();
    render(
      <FailedState
        onRetry={onRetry}
        onSkip={onSkip}
        onApply={onApply}
        errorCode={CONNECT_NOT_ELIGIBLE_CODE}
      />,
    );

    expect(
      screen.getByRole("heading", {
        name: "Repo connection isn't available for your account yet",
      }),
    ).toBeInTheDocument();
    expect(
      screen.getByText(
        "Repository connection is currently limited to Soleur Beta Testers. Nothing was connected to your Soleur workspace.",
      ),
    ).toBeInTheDocument();
    expect(screen.getByText("Apply as a Beta Tester.")).toBeInTheDocument();
    expect(
      screen.getByText(
        "Already accepted: reply to your onboarding email or write to hello@soleur.ai so we can finish enabling your account.",
      ),
    ).toBeInTheDocument();
    expect(document.body.textContent ?? "").not.toMatch(/keep the app installed/i);
    expect(
      screen.queryByRole("link", { name: "remove the app" }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "GitHub Status Page" }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "Resume on GitHub" }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "Try Again" }),
    ).not.toBeInTheDocument();

    const applyLink = screen.getByRole("link", {
      name: "Apply as a Beta Tester",
    });
    expect(applyLink).toHaveAttribute("href", "https://soleur.ai/pricing/#apply");
    fireEvent.click(applyLink);
    expect(onApply).toHaveBeenCalledTimes(1);

    fireEvent.click(
      screen.getByRole("button", { name: "Continue to dashboard" }),
    );
    expect(onSkip).toHaveBeenCalledTimes(1);
    expect(onRetry).not.toHaveBeenCalled();
  });

  describe("onTerminalNav ordering", () => {
    const originalAssignDescriptor = Object.getOwnPropertyDescriptor(
      window.location,
      "assign",
    );
    let assignMock: ReturnType<typeof vi.fn>;

    beforeEach(() => {
      vi.clearAllMocks();
      assignMock = vi.fn();
      Object.defineProperty(window.location, "assign", {
        configurable: true,
        value: assignMock,
      });
    });

    afterEach(() => {
      if (originalAssignDescriptor) {
        Object.defineProperty(
          window.location,
          "assign",
          originalAssignDescriptor,
        );
      }
    });

    test("reinstall CTA invokes onTerminalNav strictly before window.location.assign", async () => {
      const onTerminalNav = vi.fn();
      render(
        <FailedState
          onRetry={vi.fn()}
          onTerminalNav={onTerminalNav}
          errorCode="REPO_ACCESS_REVOKED"
        />,
      );
      fireEvent.click(screen.getByRole("button", { name: /reinstall/i }));
      await waitFor(() =>
        expect(assignMock).toHaveBeenCalledWith("/api/repo/install"),
      );
      expect(onTerminalNav).toHaveBeenCalledTimes(1);
      expect(onTerminalNav.mock.invocationCallOrder[0]).toBeLessThan(
        assignMock.mock.invocationCallOrder[0],
      );
    });

    test("switch CTA invokes onTerminalNav strictly before window.location.assign and skips it on RPC failure", async () => {
      const onTerminalNav = vi.fn();
      mockRpc.mockResolvedValueOnce({ error: { message: "revoked" } });
      const { unmount } = render(
        <FailedState
          onRetry={vi.fn()}
          onTerminalNav={onTerminalNav}
          errorCode="workspace_switch_required"
          existingWorkspaceId="11111111-1111-1111-1111-111111111111"
        />,
      );
      fireEvent.click(
        screen.getByRole("button", { name: /switch to that workspace/i }),
      );
      await waitFor(() => expect(mockRpc).toHaveBeenCalledTimes(1));
      expect(onTerminalNav).not.toHaveBeenCalled();
      expect(assignMock).not.toHaveBeenCalled();
      unmount();

      mockRpc.mockResolvedValueOnce({ error: null });
      mockRefreshSession.mockResolvedValueOnce({
        data: { session: null },
        error: null,
      });
      render(
        <FailedState
          onRetry={vi.fn()}
          onTerminalNav={onTerminalNav}
          errorCode="workspace_switch_required"
          existingWorkspaceId="11111111-1111-1111-1111-111111111111"
        />,
      );
      fireEvent.click(
        screen.getByRole("button", { name: /switch to that workspace/i }),
      );
      await waitFor(() => expect(assignMock).toHaveBeenCalledWith("/dashboard"));
      expect(onTerminalNav).toHaveBeenCalledTimes(1);
      expect(onTerminalNav.mock.invocationCallOrder[0]).toBeLessThan(
        assignMock.mock.invocationCallOrder[0],
      );
    });
  });

  test("the pause page promises no duration and says that existing work is safe", () => {
    const { container } = render(<FailedState onRetry={vi.fn()} errorCode={QUIET_WINDOW_CODE} />);

    expect(screen.getByRole("heading", { name: "Soleur isn't starting new projects right now" })).toBeInTheDocument();
    expect(container).toHaveTextContent("Nothing was created or changed, and your existing work is safe.");
    expect(container).toHaveTextContent("Please try again later.");
    expect(container).not.toHaveTextContent(/minute|brief|short|soon|moment/i);
  });

  test.each([
    [QUIET_WINDOW_CODE, "Try Again"],
    [REPO_ACCESS_DENIED_CODE, "Choose a different repository"],
    [CREATE_FAILED_ERROR_CODE, "Connect existing repo instead"],
    ["CLONE_TIMEOUT", "Try Again"],
  ])("%s keeps its existing CTA and GitHub Status action", (errorCode, cta) => {
    render(<FailedState onRetry={vi.fn()} errorCode={errorCode} />);

    expect(screen.getByRole("button", { name: cta })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "GitHub Status Page" })).toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Apply as a Beta Tester" })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Continue to dashboard" })).not.toBeInTheDocument();
  });

  test("repo_create_unavailable has no special UI branch", () => {
    render(
      <FailedState
        onRetry={vi.fn()}
        errorCode={REPO_CREATE_UNAVAILABLE_CODE}
      />,
    );

    expect(screen.getByRole("heading", { name: "Project Setup Failed" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Try Again" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "GitHub Status Page" })).toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Apply as a Beta Tester" })).not.toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "remove the app" })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Continue to dashboard" })).not.toBeInTheDocument();
  });
});

// feat-repo-connect-block-offer-join — connect-time block states reuse FailedState.
describe("<FailedState> connect-time block states", () => {
  const assignMock = vi.fn();
  const OWN_WS = "11111111-1111-1111-1111-111111111111";

  beforeEach(() => {
    vi.clearAllMocks();
    mockRpc.mockResolvedValue({ error: null });
    mockRefreshSession.mockResolvedValue({ data: { session: null }, error: null });
    Object.defineProperty(window.location, "assign", {
      configurable: true,
      value: assignMock,
    });
  });

  test("STATE 2 decline (repo_connect_blocked): generic, non-disclosing copy + choose CTA", () => {
    render(
      <FailedState onRetry={() => {}} errorCode="repo_connect_blocked" />,
    );
    expect(
      screen.getByText(/this repository can't be connected/i),
    ).toBeInTheDocument();
    // Non-disclosing forward CTA: "ask … owner … invite", never "taken"/another user.
    const body = document.body.textContent ?? "";
    expect(body).toMatch(/ask/i);
    expect(body).toMatch(/invite/i);
    expect(body).not.toMatch(/taken|already connected|another (user|workspace)|someone else/i);
    expect(
      screen.getByRole("button", { name: /pick a different repository|different repository/i }),
    ).toBeInTheDocument();
  });

  test("STATE 2 decline: primary CTA returns the user to repo choice (onRetry)", () => {
    const onRetry = vi.fn();
    render(<FailedState onRetry={onRetry} errorCode="repo_connect_blocked" />);
    fireEvent.click(
      screen.getByRole("button", { name: /different repository/i }),
    );
    expect(onRetry).toHaveBeenCalledTimes(1);
  });

  test("STATE 1 switch (workspace_switch_required): switch CTA → RPC + refresh + hard nav", async () => {
    render(
      <FailedState
        onRetry={() => {}}
        errorCode="workspace_switch_required"
        existingWorkspaceId={OWN_WS}
      />,
    );
    const btn = screen.getByRole("button", { name: /switch to that workspace|switch/i });
    fireEvent.click(btn);
    await waitFor(() => expect(mockRpc).toHaveBeenCalledTimes(1));
    expect(mockRpc).toHaveBeenCalledWith("set_current_workspace_id", {
      p_workspace_id: OWN_WS,
    });
    await waitFor(() => expect(assignMock).toHaveBeenCalledWith("/dashboard"));
    expect(mockRefreshSession).toHaveBeenCalled();
    // Load-bearing ORDER (ADR-044 Decision.3 + org-switcher two-phase commit):
    // RPC (durable write) → refreshSession (JWT re-mint) → hard nav. Asserting the
    // calls happened is not enough — assign-before-refresh would land on the stale
    // prior-workspace claim and still pass a count-only check.
    expect(mockRpc.mock.invocationCallOrder[0]).toBeLessThan(
      mockRefreshSession.mock.invocationCallOrder[0],
    );
    expect(mockRefreshSession.mock.invocationCallOrder[0]).toBeLessThan(
      assignMock.mock.invocationCallOrder[0],
    );
  });

  test("STATE 1 switch: refreshSession throw converges forward (still navigates) AND mirrors to Sentry", async () => {
    // The RPC has committed the durable pointer; a refresh failure must not strand
    // the user, so we converge forward via hard nav — but the post-commit divergence
    // must be observable (cq-silent-fallback-must-mirror-to-sentry).
    mockRefreshSession.mockRejectedValue(new Error("network blip"));
    render(
      <FailedState
        onRetry={() => {}}
        errorCode="workspace_switch_required"
        existingWorkspaceId={OWN_WS}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /switch/i }));
    await waitFor(() => expect(assignMock).toHaveBeenCalledWith("/dashboard"));
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback.mock.calls[0][1]).toMatchObject({
      op: "refresh-session-post-rpc",
    });
  });

  test("STATE 1 switch: RPC failure (revoked/deleted) falls back to onRetry, no nav", async () => {
    mockRpc.mockResolvedValue({ error: { message: "not a member" } });
    const onRetry = vi.fn();
    render(
      <FailedState
        onRetry={onRetry}
        errorCode="workspace_switch_required"
        existingWorkspaceId={OWN_WS}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /switch/i }));
    await waitFor(() => expect(onRetry).toHaveBeenCalledTimes(1));
    expect(assignMock).not.toHaveBeenCalled();
  });
});
