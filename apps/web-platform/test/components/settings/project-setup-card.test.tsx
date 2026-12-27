import { describe, test, expect, vi, beforeEach } from "vitest";
import { render, screen, act, waitFor } from "@testing-library/react";

// ---------------------------------------------------------------------------
// Mocks
// ---------------------------------------------------------------------------

const { mockRefresh } = vi.hoisted(() => ({ mockRefresh: vi.fn() }));

vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh: mockRefresh, push: vi.fn() }),
}));

const { mockReport, mockWarn } = vi.hoisted(() => ({
  mockReport: vi.fn(),
  mockWarn: vi.fn(),
}));

vi.mock("@/lib/client-observability", () => ({
  reportSilentFallback: mockReport,
  warnSilentFallback: mockWarn,
}));

import { ProjectSetupCard } from "@/components/settings/project-setup-card";

const REPO_URL = "https://github.com/owner/repo";

let assignSpy: ReturnType<typeof vi.fn>;
function installLocation(pathname = "/dashboard/settings") {
  assignSpy = vi.fn();
  Object.defineProperty(window.location, "pathname", {
    configurable: true,
    value: pathname,
  });
  Object.defineProperty(window.location, "assign", {
    configurable: true,
    value: assignSpy,
  });
}

function routerFetch(opts: {
  statusSequence?: Array<{ status: string }>;
  setupStatus?: number;
  setupBody?: unknown;
}) {
  const statusSeq = [...(opts.statusSequence ?? [{ status: "ready" }])];
  return vi.fn((input: string, init?: RequestInit) => {
    void init;
    if (input === "/api/repo/detect-installation") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ installed: true, repos: [{ fullName: "owner/repo" }] }),
          { status: 200 },
        ),
      );
    }
    if (input === "/api/repo/setup") {
      return Promise.resolve(
        new Response(JSON.stringify(opts.setupBody ?? { status: "cloning" }), {
          status: opts.setupStatus ?? 200,
        }),
      );
    }
    if (input === "/api/repo/status") {
      const next = statusSeq.length > 1 ? statusSeq.shift()! : statusSeq[0];
      return Promise.resolve(new Response(JSON.stringify(next), { status: 200 }));
    }
    return Promise.reject(new Error(`unexpected fetch ${input}`));
  });
}

describe("ProjectSetupCard — member read-only variant (ADR-044 FR3)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    installLocation();
    sessionStorage.clear();
  });

  test("non-owner with a ready repo → read-only Connected summary, NO disconnect control", () => {
    render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="ready"
        repoLastSyncedAt={null}
        isOwner={false}
        ownerLabel="Acme Eng"
      />,
    );

    expect(screen.getByText("owner/repo")).toBeInTheDocument();
    expect(screen.getByText(/managed by Acme Eng/i)).toBeInTheDocument();
    // No disconnect / reconnect / connect controls for a member.
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(
      screen.queryByRole("link", { name: /set up project/i }),
    ).not.toBeInTheDocument();
  });

  test("non-owner with an error repo → NO recovery button (member can't fix the owner's repo)", () => {
    render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="error"
        repoLastSyncedAt={null}
        isOwner={false}
      />,
    );
    expect(
      screen.queryByRole("button", { name: /reconnect|retry/i }),
    ).not.toBeInTheDocument();
    expect(screen.getByText(/managed by your workspace owner/i)).toBeInTheDocument();
  });

  test("non-owner with connectionNotEligible → amber Not enabled pill + member read-only notice, zero controls", () => {
    const { container } = render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="ready"
        repoLastSyncedAt={null}
        isOwner={false}
        ownerLabel="Acme Eng"
        connectionNotEligible
      />,
    );
    expect(container.querySelector("section#project")).toBeTruthy();
    expect(screen.getByText("Not enabled")).toBeInTheDocument();
    expect(screen.queryByText("Connected")).not.toBeInTheDocument();
    expect(screen.getByTestId("reconnect-notice-not-eligible")).toHaveTextContent(
      /Ask Acme Eng to open Settings, choose Disconnect, and connect the repository again\./,
    );
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
  });

  test("non-owner with failed role check (heldAudience='unknown') and connectionNotEligible → reload copy, zero controls", () => {
    render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="ready"
        repoLastSyncedAt={null}
        isOwner={false}
        heldAudience="unknown"
        connectionNotEligible
      />,
    );
    expect(screen.getByText("Not enabled")).toBeInTheDocument();
    expect(screen.getByTestId("reconnect-notice-not-eligible")).toHaveTextContent(
      /reload this page to check again\./,
    );
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
  });
});

describe("ProjectSetupCard — error-branch re-setup recovery (FIX 1b)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    installLocation();
    sessionStorage.clear();
  });

  test("error branch renders a reconnect affordance (button), not only a connect-repo link", () => {
    const fetchMock = routerFetch({});
    vi.stubGlobal("fetch", fetchMock);

    render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="error"
        repoLastSyncedAt={null}
      />,
    );

    // The recovery affordance is an actionable button (reconnect), not just an
    // anchor to /connect-repo.
    expect(
      screen.getByRole("button", { name: /reconnect|retry/i }),
    ).toBeInTheDocument();
  });

  test("clicking reconnect in error state issues POST /api/repo/setup then polls status to ready → router.refresh", async () => {
    const fetchMock = routerFetch({
      statusSequence: [{ status: "cloning" }, { status: "ready" }],
    });
    vi.stubGlobal("fetch", fetchMock);

    render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="error"
        repoLastSyncedAt={null}
      />,
    );

    const btn = screen.getByRole("button", { name: /reconnect|retry/i });
    await act(async () => {
      btn.click();
    });

    await waitFor(() => {
      const calls = fetchMock.mock.calls.map((c) => c[0]);
      expect(calls).toContain("/api/repo/setup");
      expect(calls).toContain("/api/repo/status");
    });

    const setupCall = fetchMock.mock.calls.find((c) => c[0] === "/api/repo/setup");
    expect(JSON.parse((setupCall![1] as RequestInit).body as string)).toEqual({
      repoUrl: REPO_URL,
    });
    await waitFor(() => expect(mockRefresh).toHaveBeenCalled());
  });

  test("background clone fails → status error → terminal actionable state shown (no spinner-forever)", async () => {
    const fetchMock = routerFetch({
      statusSequence: [{ status: "cloning" }, { status: "error" }],
    });
    vi.stubGlobal("fetch", fetchMock);

    render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="error"
        repoLastSyncedAt={null}
      />,
    );

    const btn = screen.getByRole("button", { name: /reconnect|retry/i });
    await act(async () => {
      btn.click();
    });

    // Terminal error surfaced; refresh NOT called as if ready.
    await waitFor(() =>
      expect(screen.getByText(/couldn.t|could not|failed|try again/i)).toBeInTheDocument(),
    );
    expect(mockRefresh).not.toHaveBeenCalled();
  });

  test("setup refused with the repository access code → refusal copy, Reconnect kept for a transient fault, link to choose a different repository", async () => {
    const fetchMock = routerFetch({
      setupStatus: 403,
      setupBody: { error: "refused", code: "repo_access_denied" },
    });
    vi.stubGlobal("fetch", fetchMock);

    render(
      <ProjectSetupCard
        repoUrl={REPO_URL}
        repoStatus="error"
        repoLastSyncedAt={null}
      />,
    );

    const btn = screen.getByRole("button", { name: /reconnect/i });
    await act(async () => {
      btn.click();
    });

    await waitFor(() =>
      expect(
        screen.getByText(
          "Soleur couldn't confirm that your GitHub account can make changes to this repository. Choose a different repository, or ask the repository's owner to give your GitHub account the Write role. If your account already has that access, GitHub may have been briefly unavailable: try Reconnect again in a moment.",
        ),
      ).toBeInTheDocument(),
    );
    expect(screen.getByRole("button", { name: /reconnect/i })).toBeInTheDocument();
    const link = screen.getByRole("link", { name: "Choose a different repository" });
    expect(link).toHaveAttribute("href", "/connect-repo?return_to=/dashboard/settings");
    expect(mockReport).not.toHaveBeenCalled();
    expect(mockRefresh).not.toHaveBeenCalled();
  });
});
