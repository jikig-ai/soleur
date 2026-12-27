import { StrictMode } from "react";
import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

const { mockSearchParams } = vi.hoisted(() => ({
  mockSearchParams: { current: new URLSearchParams() },
}));

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn() }),
  useSearchParams: () => mockSearchParams.current,
}));

vi.mock("next/font/local", () => ({
  default: () => ({ className: "mock-sans", variable: "--font-inter" }),
}));

vi.mock("@/lib/supabase/client", () => ({
  createClient: () => ({
    rpc: vi.fn().mockResolvedValue({ error: null }),
    auth: {
      linkIdentity: vi.fn().mockResolvedValue({ data: {}, error: null }),
      refreshSession: vi.fn().mockResolvedValue({ data: { session: null }, error: null }),
    },
  }),
}));

vi.mock("@/lib/client-observability", () => ({
  reportSilentFallback: vi.fn(),
}));

import ConnectRepoPage from "@/app/(auth)/connect-repo/page";
import {
  CONNECT_NOT_ELIGIBLE_CODE,
  GITHUB_IDENTITY_REQUIRED_CODE,
  INSTALLATION_NOT_BOUND_CODE,
  WORKSPACE_OWNER_REQUIRED_CODE,
} from "@/lib/repo-connect-codes";

const FRAME_A_HEADLINE = "Repo connection isn't available for your account yet";

const mockRepo = {
  name: "synth-repo",
  fullName: "example/synth-repo",
  private: false,
  description: null,
  language: null,
  updatedAt: "2026-12-22T00:00:00Z",
};

type FetchHandler = (options?: RequestInit) => Promise<Response>;

const originalAssignDescriptor = Object.getOwnPropertyDescriptor(
  window.location,
  "assign",
);
const originalSearchDescriptor = Object.getOwnPropertyDescriptor(
  window.location,
  "search",
);

let mockFetch: ReturnType<typeof vi.fn>;
let assignMock: ReturnType<typeof vi.fn>;

function jsonResponse(body: unknown, status = 200): Promise<Response> {
  return Promise.resolve(new Response(JSON.stringify(body), { status }));
}

function setupFetchMock(overrides: Record<string, FetchHandler> = {}) {
  const defaults: Record<string, FetchHandler> = {
    "/api/repo/app-info": () => jsonResponse({ slug: "soleur-customer" }),
    "/api/repo/install": () => jsonResponse({ ok: true }),
    "/api/repo/repos": () => jsonResponse({ error: "not installed" }, 400),
    "/api/repo/create": () =>
      jsonResponse({
        repoUrl: "https://github.com/example/synth-repo",
        fullName: "example/synth-repo",
      }),
    "/api/repo/setup": () => jsonResponse({ status: "cloning" }),
    "/api/repo/status": () => jsonResponse({ status: "not_connected" }),
    "/api/repo/detect-installation": () =>
      jsonResponse({ installed: false, reason: "not_installed" }),
    "/api/repo/eligibility": () => jsonResponse({ eligible: true }),
    "/api/analytics/track": () =>
      Promise.resolve(new Response(null, { status: 204 })),
  };
  const handlers = { ...defaults, ...overrides };

  mockFetch.mockImplementation((url: string, options?: RequestInit) => {
    const handler = handlers[url];
    return handler ? handler(options) : jsonResponse({}, 404);
  });
}

function setSearch(search: string) {
  mockSearchParams.current = new URLSearchParams(search);
  Object.defineProperty(window.location, "search", {
    value: search,
    configurable: true,
    writable: true,
  });
}

function callsTo(path: string) {
  return mockFetch.mock.calls.filter((call) => call[0] === path);
}

function emittedFunnelPayloads(): Array<{ goal: string; props?: unknown }> {
  return callsTo("/api/analytics/track")
    .map(([, init]) =>
      JSON.parse(String((init as RequestInit)?.body ?? "{}")) as {
        goal?: string;
        props?: unknown;
      },
    )
    .filter(
      (p): p is { goal: string; props?: unknown } =>
        typeof p.goal === "string" && p.goal.startsWith("connect.funnel."),
    );
}

function emittedFunnelGoals(): string[] {
  return emittedFunnelPayloads().map((p) => p.goal);
}

async function renderChoosePage() {
  const view = render(<ConnectRepoPage />);
  expect(
    await screen.findByText("Give Your AI Team the Full Picture"),
  ).toBeInTheDocument();
  await waitFor(() =>
    expect(callsTo("/api/repo/detect-installation")).toHaveLength(1),
  );
  await act(async () => {});
  return view;
}

beforeEach(() => {
  vi.clearAllMocks();
  sessionStorage.clear();
  localStorage.clear();
  setSearch("");
  mockFetch = vi.fn();
  vi.stubGlobal("fetch", mockFetch);
  assignMock = vi.fn();
  Object.defineProperty(window.location, "assign", {
    configurable: true,
    value: assignMock,
  });
  setupFetchMock();
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  if (originalAssignDescriptor) {
    Object.defineProperty(window.location, "assign", originalAssignDescriptor);
  }
  if (originalSearchDescriptor) {
    Object.defineProperty(window.location, "search", originalSearchDescriptor);
  }
});

describe("ConnectRepoPage pre-redirect eligibility & funnel telemetry", () => {
  test("passive mount never calls /api/repo/eligibility and keeps user on choose", async () => {
    await renderChoosePage();
    expect(callsTo("/api/repo/eligibility")).toHaveLength(0);
    expect(emittedFunnelGoals()).toEqual([]);
  });

  test("pre-redirect refusal renders 2-step Frame A without navigating, emits prop-free refusal once, allows apply, and suppresses abandonment", async () => {
    const setItemSpy = vi.spyOn(Storage.prototype, "setItem");
    setupFetchMock({
      "/api/repo/eligibility": () =>
        jsonResponse({ eligible: false, code: CONNECT_NOT_ELIGIBLE_CODE }),
    });

    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));

    expect(
      await screen.findByRole("heading", { name: FRAME_A_HEADLINE }),
    ).toBeInTheDocument();
    expect(document.body.textContent ?? "").not.toMatch(/keep the app installed/i);
    expect(
      screen.queryByRole("link", { name: "remove the app" }),
    ).not.toBeInTheDocument();
    expect(assignMock).not.toHaveBeenCalled();
    expect(emittedFunnelPayloads()).toEqual([{ goal: "connect.funnel.refusal" }]);

    const applyLink = screen.getByRole("link", { name: "Apply as a Beta Tester" });
    fireEvent.click(applyLink);
    fireEvent.click(applyLink);
    expect(emittedFunnelPayloads()).toEqual([
      { goal: "connect.funnel.refusal" },
      { goal: "connect.funnel.apply" },
    ]);

    await userEvent.click(
      screen.getByRole("button", { name: "Continue to dashboard" }),
    );
    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual([
      "connect.funnel.refusal",
      "connect.funnel.apply",
    ]);
    expect(assignMock).toHaveBeenCalledWith("/dashboard");

    for (const [key] of setItemSpy.mock.calls) {
      expect(String(key)).not.toMatch(/funnel|analytics|abandon|refusal/i);
    }
  });

  test("eligible flow proceeds to github_redirect, emits install once, suppresses pagehide abandonment, and unlatches + resets on bfcache pageshow", async () => {
    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));

    const continueBtn = await screen.findByRole("button", {
      name: "Continue to GitHub",
    });
    await userEvent.click(continueBtn);

    expect(assignMock).toHaveBeenCalledWith(
      "https://github.com/apps/soleur-customer/installations/new",
    );
    expect(emittedFunnelPayloads()).toEqual([{ goal: "connect.funnel.install" }]);
    expect(continueBtn).toBeDisabled();

    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.install"]);

    // Browser bfcache restore releases hardNav latch and re-arms abandonment tracking
    const persistedEvent = new Event("pageshow");
    Object.defineProperty(persistedEvent, "persisted", { value: true });
    act(() => {
      window.dispatchEvent(persistedEvent);
    });
    expect(continueBtn).not.toBeDisabled();

    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual([
      "connect.funnel.install",
      "connect.funnel.abandonment",
    ]);
  });

  test("disables Connect Project and Skip this step while eligibility is in flight", async () => {
    let resolveEligibility!: (res: Response) => void;
    setupFetchMock({
      "/api/repo/eligibility": () =>
        new Promise<Response>((resolve) => {
          resolveEligibility = resolve;
        }),
    });

    await renderChoosePage();
    const connectBtn = screen.getByRole("button", { name: "Connect Project" });
    const skipBtn = screen.getByRole("button", { name: /skip this step/i });

    await userEvent.click(connectBtn);
    await waitFor(() => expect(connectBtn).toBeDisabled());
    expect(skipBtn).toBeDisabled();

    act(() => {
      resolveEligibility(
        new Response(
          JSON.stringify({ eligible: false, code: CONNECT_NOT_ELIGIBLE_CODE }),
          { status: 200 },
        ),
      );
    });
    expect(
      await screen.findByRole("heading", { name: FRAME_A_HEADLINE }),
    ).toBeInTheDocument();
  });

  test.each([
    ["HTTP 500", () => jsonResponse({ error: "boom" }, 500)],
    ["untyped HTTP 403 (CSRF/WAF)", () => jsonResponse({ error: "Forbidden" }, 403)],
    ["network rejection", () => Promise.reject(new TypeError("Failed to fetch"))],
  ])(
    "fails open into github_redirect when /api/repo/eligibility returns %s",
    async (_label, handler) => {
      setupFetchMock({ "/api/repo/eligibility": handler });
      await renderChoosePage();
      await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));
      expect(
        await screen.findByRole("button", { name: "Continue to GitHub" }),
      ).toBeInTheDocument();
    },
  );

  test("clicking Skip on choose emits abandonment once and suppresses duplicate on pagehide", async () => {
    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: /skip this step/i }));
    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.abandonment"]);
    expect(assignMock).toHaveBeenCalledWith("/dashboard");
  });

  test("typed workspace_owner_required 403 renders truthful non-owner FailedState with zero refusal, zero abandonment, and zero redirect", async () => {
    setupFetchMock({
      "/api/repo/eligibility": () =>
        jsonResponse(
          {
            error: "Only the workspace owner can connect a repository.",
            code: WORKSPACE_OWNER_REQUIRED_CODE,
          },
          403,
        ),
    });

    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));

    expect(
      await screen.findByRole("heading", {
        name: "Only the workspace owner can connect a repository",
      }),
    ).toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "GitHub Status Page" }),
    ).not.toBeInTheDocument();
    expect(assignMock).not.toHaveBeenCalled();

    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual([]);

    await userEvent.click(
      screen.getByRole("button", { name: "Continue to dashboard" }),
    );
    expect(assignMock).toHaveBeenCalledWith("/dashboard");
    expect(emittedFunnelGoals()).toEqual([]);
  });

  test("email-only user (403 github_identity_required) routes to github_resolve, persists return_to, and suppresses abandonment on Continue with GitHub", async () => {
    setSearch("?return_to=/invite/abc");
    setupFetchMock({
      "/api/repo/eligibility": () =>
        jsonResponse({ code: GITHUB_IDENTITY_REQUIRED_CODE }, 403),
    });

    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));

    const continueGh = await screen.findByRole("button", {
      name: "Continue with GitHub",
    });
    await userEvent.click(continueGh);
    expect(sessionStorage.getItem("soleur_return_to")).toBe("/invite/abc");
    expect(assignMock).toHaveBeenCalledWith("/api/auth/github-resolve");

    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual([]);
  });

  test("Resume on GitHub runs eligibility before redirecting, blocks ineligible users with post-install Frame A copy when installation_id is present, and leaves hardNav unlatched", async () => {
    setSearch("?installation_id=456&setup_action=install");
    setupFetchMock({
      "/api/repo/install": () => jsonResponse({ error: "transient" }, 500),
      "/api/repo/eligibility": () =>
        jsonResponse({ eligible: false, code: CONNECT_NOT_ELIGIBLE_CODE }),
    });

    render(<ConnectRepoPage />);
    const resumeBtn = await screen.findByRole("button", {
      name: "Resume on GitHub",
    });
    await userEvent.click(resumeBtn);

    expect(
      await screen.findByRole("heading", { name: FRAME_A_HEADLINE }),
    ).toBeInTheDocument();
    // installation_id was already present in URL -> truthful 3-step copy includes remove the app
    expect(
      screen.getByRole("link", { name: "remove the app" }),
    ).toHaveAttribute("href", "https://github.com/settings/installations");
    expect(assignMock).not.toHaveBeenCalled();
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.refusal"]);

    await userEvent.click(
      screen.getByRole("button", { name: "Continue to dashboard" }),
    );
    expect(assignMock).toHaveBeenCalledWith("/dashboard");
  });

  test("Resume on GitHub deduplicates double-clicks while eligibility is in flight, then emits install and redirects when eligible", async () => {
    let resolveEligibility!: (res: Response) => void;
    setSearch("?installation_id=456&setup_action=install");
    setupFetchMock({
      "/api/repo/install": () => jsonResponse({ error: "transient" }, 500),
      "/api/repo/eligibility": () =>
        new Promise<Response>((resolve) => {
          resolveEligibility = resolve;
        }),
    });

    render(<ConnectRepoPage />);
    const resumeBtn = await screen.findByRole("button", {
      name: "Resume on GitHub",
    });

    fireEvent.click(resumeBtn);
    fireEvent.click(resumeBtn);
    await waitFor(() => expect(callsTo("/api/repo/eligibility")).toHaveLength(1));
    expect(resumeBtn).toBeDisabled();

    act(() => {
      resolveEligibility(
        new Response(JSON.stringify({ eligible: true }), { status: 200 }),
      );
    });
    await waitFor(() =>
      expect(assignMock).toHaveBeenCalledWith(
        "https://github.com/apps/soleur-customer/installations/new",
      ),
    );
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.install"]);
  });

  test("leaving during setting_up emits zero abandonment on pagehide", async () => {
    setupFetchMock({
      "/api/repo/detect-installation": () =>
        jsonResponse({ installed: true, repos: [mockRepo] }),
      "/api/repo/setup": () => new Promise<Response>(() => {}),
    });

    render(<ConnectRepoPage />);
    await screen.findByText("Select a Project");
    await userEvent.click(screen.getByText("synth-repo"));
    await userEvent.click(
      screen.getByRole("button", { name: "Connect This Repository" }),
    );

    expect(await screen.findByText("Cloning repository")).toBeInTheDocument();
    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual([]);
  });

  test("mixed-install setup refusal (repos.length > 0) renders access-denied copy with zero refusal event", async () => {
    setupFetchMock({
      "/api/repo/detect-installation": () =>
        jsonResponse({ installed: true, repos: [mockRepo] }),
      "/api/repo/setup": () =>
        jsonResponse({ code: INSTALLATION_NOT_BOUND_CODE }, 403),
    });

    render(<ConnectRepoPage />);
    await screen.findByText("Select a Project");
    await userEvent.click(screen.getByText("synth-repo"));
    await userEvent.click(
      screen.getByRole("button", { name: "Connect This Repository" }),
    );

    expect(
      await screen.findByRole("heading", {
        name: "Soleur can't set up this project",
      }),
    ).toBeInTheDocument();
    expect(emittedFunnelGoals()).toEqual([]);
  });

  test("StrictMode install callback mounts invoke POST /api/repo/install only once", async () => {
    setSearch("?installation_id=789&setup_action=install");
    setupFetchMock({
      "/api/repo/install": () =>
        jsonResponse({ code: INSTALLATION_NOT_BOUND_CODE }, 403),
    });

    render(
      <StrictMode>
        <ConnectRepoPage />
      </StrictMode>,
    );

    expect(
      await screen.findByRole("heading", { name: FRAME_A_HEADLINE }),
    ).toBeInTheDocument();
    expect(callsTo("/api/repo/install")).toHaveLength(1);
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.refusal"]);
  });

  test("post-await abandonment race drops late eligibility refusal after pagehide", async () => {
    let resolveEligibility!: (res: Response) => void;
    setupFetchMock({
      "/api/repo/eligibility": () =>
        new Promise<Response>((resolve) => {
          resolveEligibility = resolve;
        }),
    });

    render(<ConnectRepoPage />);
    await screen.findByRole("button", { name: "Connect Project" });
    fireEvent.click(screen.getByRole("button", { name: "Connect Project" }));
    await waitFor(() => expect(callsTo("/api/repo/eligibility")).toHaveLength(1));

    // User leaves before eligibility settles -> abandonment emitted, epoch advances
    act(() => {
      window.dispatchEvent(new Event("pagehide"));
    });
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.abandonment"]);

    // Late refusal response must be ignored (no refusal event, no FailedState)
    await act(async () => {
      resolveEligibility(
        new Response(
          JSON.stringify({ eligible: false, code: CONNECT_NOT_ELIGIBLE_CODE }),
          { status: 200 },
        ),
      );
    });
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.abandonment"]);
    expect(screen.queryByRole("heading", { name: FRAME_A_HEADLINE })).toBeNull();
    expect(assignMock).not.toHaveBeenCalled();
  });

  test("bfcache pageshow restore after Skip re-enables Connect Project without bricking eligibility", async () => {
    setupFetchMock({
      "/api/repo/eligibility": () => jsonResponse({ eligible: true }),
    });

    render(<ConnectRepoPage />);
    const skipBtn = await screen.findByRole("button", { name: "Skip this step" });
    await userEvent.click(skipBtn);
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.abandonment"]);
    expect(assignMock).toHaveBeenCalledWith("/dashboard");

    // Simulate browser Back into bfcache-restored /connect-repo
    const pageshowEvent = new Event("pageshow");
    Object.defineProperty(pageshowEvent, "persisted", { value: true });
    act(() => {
      window.dispatchEvent(pageshowEvent);
    });

    const connectBtn = screen.getByRole("button", { name: "Connect Project" });
    expect(connectBtn).not.toBeDisabled();
    await userEvent.click(connectBtn);

    expect(
      await screen.findByRole("button", { name: "Continue to GitHub" }),
    ).toBeInTheDocument();
  });

  test("non-owner failed screen stays abandonment-exempt across bfcache pageshow restore", async () => {
    setupFetchMock({
      "/api/repo/eligibility": () =>
        jsonResponse(
          {
            error: "Only the workspace owner can connect a repository.",
            code: WORKSPACE_OWNER_REQUIRED_CODE,
          },
          403,
        ),
    });

    render(<ConnectRepoPage />);
    await userEvent.click(
      await screen.findByRole("button", { name: "Connect Project" }),
    );
    expect(
      await screen.findByRole("heading", {
        name: "Only the workspace owner can connect a repository",
      }),
    ).toBeInTheDocument();

    const pageshowEvent = new Event("pageshow");
    Object.defineProperty(pageshowEvent, "persisted", { value: true });
    act(() => {
      window.dispatchEvent(pageshowEvent);
      window.dispatchEvent(new Event("pagehide"));
    });

    expect(emittedFunnelGoals()).toEqual([]);
  });
});
