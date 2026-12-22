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
    "/api/analytics/track": () => Promise.resolve(new Response(null, { status: 204 })),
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

function emittedFunnelGoals(): string[] {
  return callsTo("/api/analytics/track")
    .map(([, init]) => {
      const parsed = JSON.parse(String((init as RequestInit)?.body ?? "{}")) as {
        goal?: string;
        props?: unknown;
      };
      // Every connect-funnel goal must be strictly prop-free
      if (parsed.goal?.startsWith("connect.funnel.")) {
        expect(parsed.props).toBeUndefined();
      }
      return parsed.goal;
    })
    .filter((g): g is string => typeof g === "string" && g.startsWith("connect.funnel."));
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
});

describe("ConnectRepoPage pre-redirect eligibility & funnel telemetry", () => {
  test("passive mount never calls /api/repo/eligibility and keeps user on choose", async () => {
    await renderChoosePage();
    expect(callsTo("/api/repo/eligibility")).toHaveLength(0);
    expect(emittedFunnelGoals()).toEqual([]);
  });

  test("pre-redirect refusal renders 2-step Frame A without navigating, emits refusal once, allows apply, and suppresses abandonment", async () => {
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
    expect(screen.queryByRole("link", { name: "remove the app" })).not.toBeInTheDocument();
    expect(assignMock).not.toHaveBeenCalled();
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.refusal"]);

    // Clicking Apply emits apply once
    const applyLink = screen.getByRole("link", { name: "Apply as a Beta Tester" });
    fireEvent.click(applyLink);
    fireEvent.click(applyLink);
    expect(emittedFunnelGoals()).toEqual([
      "connect.funnel.refusal",
      "connect.funnel.apply",
    ]);

    // Clicking Continue to dashboard or firing pagehide after refusal emits ZERO abandonment
    await userEvent.click(screen.getByRole("button", { name: "Continue to dashboard" }));
    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual([
      "connect.funnel.refusal",
      "connect.funnel.apply",
    ]);
    expect(assignMock).toHaveBeenCalledWith("/dashboard");

    // Zero analytics writes to sessionStorage/localStorage
    for (const [key] of setItemSpy.mock.calls) {
      expect(String(key)).not.toMatch(/funnel|analytics|abandon|refusal/i);
    }
  });

  test("eligible flow proceeds to github_redirect, emits install once, suppresses pagehide abandonment, and resets on bfcache pageshow", async () => {
    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));

    const continueBtn = await screen.findByRole("button", {
      name: "Continue to GitHub",
    });
    await userEvent.click(continueBtn);

    expect(assignMock).toHaveBeenCalledWith(
      "https://github.com/apps/soleur-customer/installations/new",
    );
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.install"]);

    // Intentional forward redirect suppresses abandonment
    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.install"]);

    // User presses Back from GitHub (bfcache restore -> pageshow persisted: true) then leaves
    const persistedEvent = new Event("pageshow");
    Object.defineProperty(persistedEvent, "persisted", { value: true });
    window.dispatchEvent(persistedEvent);
    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual([
      "connect.funnel.install",
      "connect.funnel.abandonment",
    ]);
  });

  test("fails open into github_redirect when /api/repo/eligibility returns 500 or network error", async () => {
    setupFetchMock({
      "/api/repo/eligibility": () => jsonResponse({ error: "boom" }, 500),
    });
    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));
    expect(
      await screen.findByRole("button", { name: "Continue to GitHub" }),
    ).toBeInTheDocument();
  });

  test("clicking Skip on choose emits abandonment once and suppresses duplicate on pagehide", async () => {
    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: /skip this step/i }));
    window.dispatchEvent(new Event("pagehide"));
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.abandonment"]);
    expect(assignMock).toHaveBeenCalledWith("/dashboard");
  });

  test("non-owner 403 from eligibility renders static non-refusal copy with zero refusal event and zero redirect", async () => {
    setupFetchMock({
      "/api/repo/eligibility": () =>
        jsonResponse({ error: "server custom message" }, 403),
    });

    await renderChoosePage();
    await userEvent.click(screen.getByRole("button", { name: "Connect Project" }));

    expect(
      await screen.findByRole("heading", { name: "Project Setup Failed" }),
    ).toBeInTheDocument();
    expect(
      screen.getByText("Only the workspace owner can connect a repository."),
    ).toBeInTheDocument();
    expect(assignMock).not.toHaveBeenCalled();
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

  test("Resume on GitHub runs eligibility before redirecting and blocks ineligible users without latching hardNav", async () => {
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
    expect(assignMock).not.toHaveBeenCalled();
    expect(emittedFunnelGoals()).toEqual(["connect.funnel.refusal"]);

    // Continue to dashboard still works because hardNav was NOT latched
    await userEvent.click(screen.getByRole("button", { name: "Continue to dashboard" }));
    expect(assignMock).toHaveBeenCalledWith("/dashboard");
  });

  test("leaving during setting_up or mixed-install setup refusal (repos.length > 0) emits zero refusal and zero abandonment", async () => {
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
});
