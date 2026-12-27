import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { act, render, screen, waitFor } from "@testing-library/react";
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

const INSTALLATION_NOT_BOUND = "installation_not_bound";
const GITHUB_IDENTITY_REQUIRED = "github_identity_required";
const FRAME_A_HEADLINE = "Repo connection isn't available for your account yet";
const FRAME_A_BODY =
  "Repository connection is currently limited to Soleur Beta Testers. Nothing was connected to your Soleur workspace.";

const mockRepo = {
  name: "test-repo",
  fullName: "example/test-repo",
  private: false,
  description: null,
  language: null,
  updatedAt: "2026-12-20T00:00:00Z",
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
    "/api/repo/repos": () => jsonResponse({ repos: [mockRepo] }),
    "/api/repo/create": () =>
      jsonResponse({
        repoUrl: "https://github.com/example/test-repo",
        fullName: "example/test-repo",
      }),
    "/api/repo/setup": () => jsonResponse({ status: "cloning" }),
    "/api/repo/status": () => jsonResponse({ status: "not_connected" }),
    "/api/repo/detect-installation": () =>
      jsonResponse({ installed: false, reason: "not_installed" }),
  };
  const handlers = { ...defaults, ...overrides };

  mockFetch.mockImplementation((url: string, options?: RequestInit) => {
    const handler = handlers[url];
    return handler ? handler(options) : jsonResponse({}, 404);
  });
}

function setCallbackParams(search: string) {
  mockSearchParams.current = new URLSearchParams(search);
  Object.defineProperty(window.location, "search", {
    value: search,
    configurable: true,
    writable: true,
  });
}

function setInstallCallback() {
  setCallbackParams("?installation_id=456&setup_action=install");
}

function seedCreateIntent() {
  sessionStorage.setItem("soleur_create_flow", "true");
  sessionStorage.setItem(
    "soleur_create_project",
    JSON.stringify({ name: "fresh-project", isPrivate: true }),
  );
}

function callsTo(path: string) {
  return mockFetch.mock.calls.filter((call) => call[0] === path);
}

async function expectFrameA() {
  expect(
    await screen.findByRole("heading", { name: FRAME_A_HEADLINE }),
  ).toBeInTheDocument();
  expect(screen.getByText(FRAME_A_BODY)).toBeInTheDocument();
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
  expect(
    screen.getByRole("button", { name: "Continue to dashboard" }),
  ).toBeInTheDocument();
  expect(screen.queryByText("Resume on GitHub")).not.toBeInTheDocument();
  expect(screen.queryByText("Try Again")).not.toBeInTheDocument();
}

function expectCreateIntentCleared() {
  expect(sessionStorage.getItem("soleur_create_project")).toBeNull();
  expect(sessionStorage.getItem("soleur_create_flow")).toBeNull();
}

async function renderChoosePage() {
  const view = render(<ConnectRepoPage />);
  expect(await screen.findByText("Give Your AI Team the Full Picture")).toBeInTheDocument();
  await waitFor(() => expect(callsTo("/api/repo/detect-installation")).toHaveLength(1));
  // Flush the mount detection continuation before a click adds a second request.
  await act(async () => {});
  return view;
}

async function clickConnectExisting() {
  await userEvent.click(await screen.findByRole("button", { name: "Connect Project" }));
}

async function selectFirstRepo() {
  await screen.findByText("Select a Project");
  await userEvent.click(screen.getByText("test-repo"));
  await userEvent.click(
    screen.getByRole("button", { name: "Connect This Repository" }),
  );
}

beforeEach(() => {
  setCallbackParams("");
  sessionStorage.clear();
  mockFetch = vi.fn();
  vi.stubGlobal("fetch", mockFetch);
  setupFetchMock();
  assignMock = vi.fn();
  Object.defineProperty(window.location, "assign", {
    configurable: true,
    value: assignMock,
  });
});

afterEach(() => {
  vi.restoreAllMocks();
  vi.useRealTimers();
});

describe("connect-repo installation_not_bound refusal", () => {
  test("install POST renders Frame A, clears create intent, and continues to the dashboard", async () => {
    seedCreateIntent();
    setupFetchMock({
      "/api/repo/install": () =>
        jsonResponse(
          { error: "server-only log message", code: INSTALLATION_NOT_BOUND },
          403,
        ),
    });
    setInstallCallback();
    render(<ConnectRepoPage />);

    await expectFrameA();
    expectCreateIntentCleared();
    expect(screen.queryByText("server-only log message")).not.toBeInTheDocument();
    expect(callsTo("/api/repo/create")).toHaveLength(0);

    await userEvent.click(
      screen.getByRole("button", { name: "Continue to dashboard" }),
    );
    await waitFor(() => expect(assignMock).toHaveBeenCalledWith("/dashboard"));
  });

  test("an install failure without a typed refusal keeps the interrupted state", async () => {
    setupFetchMock({
      "/api/repo/install": () => jsonResponse({ error: "unknown failure" }, 500),
    });
    setInstallCallback();
    render(<ConnectRepoPage />);

    expect(
      await screen.findByRole("button", { name: "Resume on GitHub" }),
    ).toBeInTheDocument();
    expect(screen.getByText("Setup Was Interrupted")).toBeInTheDocument();
    expect(screen.queryByRole("heading", { name: FRAME_A_HEADLINE })).not.toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Apply as a Beta Tester" })).not.toBeInTheDocument();
  });

  test("mount auto-detect renders Frame A for the typed refusal", async () => {
    setupFetchMock({
      "/api/repo/detect-installation": () =>
        jsonResponse({ code: INSTALLATION_NOT_BOUND }, 403),
    });
    render(<ConnectRepoPage />);

    await expectFrameA();
    expect(callsTo("/api/repo/detect-installation")).toHaveLength(1);
  });

  test("mount auto-detect still routes github_identity_required to github-resolve", async () => {
    setupFetchMock({
      "/api/repo/detect-installation": () =>
        jsonResponse({ code: GITHUB_IDENTITY_REQUIRED }, 403),
    });
    render(<ConnectRepoPage />);

    expect(
      await screen.findByRole("button", { name: "Continue with GitHub" }),
    ).toBeInTheDocument();
    expect(screen.getByText("Connect to GitHub")).toBeInTheDocument();
    expect(screen.queryByRole("heading", { name: FRAME_A_HEADLINE })).not.toBeInTheDocument();
  });

  test("Connect Existing renders Frame A when repos GET returns the typed refusal", async () => {
    setupFetchMock({
      "/api/repo/repos": () =>
        jsonResponse({ code: INSTALLATION_NOT_BOUND }, 403),
    });
    await renderChoosePage();
    await clickConnectExisting();

    await expectFrameA();
    expect(callsTo("/api/repo/repos")).toHaveLength(1);
  });

  test("Connect Existing renders Frame A when detection returns the typed refusal", async () => {
    let detectCount = 0;
    setupFetchMock({
      "/api/repo/repos": () => jsonResponse({ error: "not installed" }, 400),
      "/api/repo/detect-installation": () => {
        detectCount++;
        return detectCount === 1
          ? jsonResponse({ installed: false, reason: "not_installed" })
          : jsonResponse({ reason: INSTALLATION_NOT_BOUND }, 403);
      },
    });
    await renderChoosePage();
    await clickConnectExisting();

    await expectFrameA();
    expect(detectCount).toBe(2);
  });

  test("setup POST with other repositories offers repository choice and cancels the step timer", async () => {
    sessionStorage.setItem("soleur_create_flow", "true");
    const setIntervalSpy = vi.spyOn(globalThis, "setInterval");
    const clearIntervalSpy = vi.spyOn(globalThis, "clearInterval");
    setupFetchMock({
      "/api/repo/setup": () =>
        jsonResponse({ code: INSTALLATION_NOT_BOUND }, 403),
    });
    setInstallCallback();
    render(<ConnectRepoPage />);
    await selectFirstRepo();

    expect(
      await screen.findByRole("button", { name: "Choose a different repository" }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("heading", { name: "Soleur can't set up this project" }),
    ).toBeInTheDocument();
    expect(screen.queryByRole("heading", { name: FRAME_A_HEADLINE })).not.toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Apply as a Beta Tester" })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Continue to dashboard" })).not.toBeInTheDocument();
    expect(screen.queryByText("Resume on GitHub")).not.toBeInTheDocument();
    expect(screen.queryByText("Try Again")).not.toBeInTheDocument();
    expectCreateIntentCleared();

    const stepTimerIndex = setIntervalSpy.mock.calls.findIndex(
      (call) => call[1] === 2000,
    );
    expect(stepTimerIndex).toBeGreaterThanOrEqual(0);
    const stepTimer = setIntervalSpy.mock.results[stepTimerIndex]?.value;
    expect(stepTimer).toBeDefined();
    expect(clearIntervalSpy).toHaveBeenCalledWith(stepTimer);
  });

  test("setup POST without other repositories renders account-level Frame A and cancels the step timer", async () => {
    seedCreateIntent();
    const setIntervalSpy = vi.spyOn(globalThis, "setInterval");
    const clearIntervalSpy = vi.spyOn(globalThis, "clearInterval");
    setupFetchMock({
      "/api/repo/setup": () =>
        jsonResponse({ code: INSTALLATION_NOT_BOUND }, 403),
    });
    setInstallCallback();
    render(<ConnectRepoPage />);

    await expectFrameA();
    expectCreateIntentCleared();
    expect(callsTo("/api/repo/create")).toHaveLength(1);
    expect(callsTo("/api/repo/repos")).toHaveLength(0);
    const stepTimerIndex = setIntervalSpy.mock.calls.findIndex(
      (call) => call[1] === 2000,
    );
    expect(stepTimerIndex).toBeGreaterThanOrEqual(0);
    const stepTimer = setIntervalSpy.mock.results[stepTimerIndex]?.value;
    expect(stepTimer).toBeDefined();
    expect(clearIntervalSpy).toHaveBeenCalledWith(stepTimer);
  });

  test("a pending Start Fresh create refusal clears the flow and cannot resurrect on a later callback", async () => {
    seedCreateIntent();
    setupFetchMock({
      "/api/repo/create": () =>
        jsonResponse({ code: INSTALLATION_NOT_BOUND }, 403),
    });
    setInstallCallback();
    const first = render(<ConnectRepoPage />);

    await expectFrameA();
    expectCreateIntentCleared();
    expect(callsTo("/api/repo/create")).toHaveLength(1);
    expect(callsTo("/api/repo/repos")).toHaveLength(0);
    expect(screen.queryByText("Connecting to GitHub")).not.toBeInTheDocument();

    first.unmount();
    mockFetch.mockClear();
    setupFetchMock();
    render(<ConnectRepoPage />);

    expect(await screen.findByText("Select a Project")).toBeInTheDocument();
    expect(callsTo("/api/repo/create")).toHaveLength(0);
    expectCreateIntentCleared();
  });

  test("repo_create_unavailable keeps the existing create-failed UI rather than a refusal branch", async () => {
    seedCreateIntent();
    setupFetchMock({
      "/api/repo/create": () =>
        jsonResponse({ code: "repo_create_unavailable" }, 403),
    });
    setInstallCallback();
    render(<ConnectRepoPage />);

    expect(
      await screen.findByRole("heading", { name: "Couldn't create your project" }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: "Connect existing repo instead" }),
    ).toBeInTheDocument();
    expect(screen.queryByRole("heading", { name: FRAME_A_HEADLINE })).not.toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Apply as a Beta Tester" })).not.toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "remove the app" })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Continue to dashboard" })).not.toBeInTheDocument();
  });
});
