import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, act, cleanup } from "@testing-library/react";

// Hoisted holders let the mocks stash the callbacks the component registers so
// the test can drive them (simulate a waiting worker / a captured prompt).
const h = vi.hoisted(() => ({
  isStandalone: false,
  isIosSafari: false,
  updateCb: null as ((w: unknown) => void) | null,
  onCapture: null as ((e: unknown) => void) | null,
  onInstalled: null as (() => void) | null,
  postSkipWaiting: vi.fn(),
  watchUpdateAcceptance: vi.fn(),
}));

vi.mock("@/lib/pwa/sw-update", () => ({
  watchForUpdate: (_reg: unknown, cb: (w: unknown) => void) => {
    h.updateCb = cb;
    return () => {};
  },
  postSkipWaiting: h.postSkipWaiting,
  reloadOnControllerChange: () => () => {},
  // This factory replaces the module WHOLESALE, so every export the component imports
  // has to appear here — omitting one throws "No <name> export is defined on the mock"
  // at render time rather than failing a comparison.
  watchUpdateAcceptance: h.watchUpdateAcceptance,
  UPDATE_ACCEPT_TIMEOUT_MS: 10_000,
}));

vi.mock("@/lib/pwa/install", () => ({
  isStandalone: () => h.isStandalone,
  isIosSafari: () => h.isIosSafari,
  watchInstallPrompt: (onCapture: (e: unknown) => void, onInstalled: () => void) => {
    h.onCapture = onCapture;
    h.onInstalled = onInstalled;
    return () => {};
  },
}));

import { PwaControls } from "@/components/pwa/pwa-controls";

beforeEach(() => {
  h.isStandalone = false;
  h.isIosSafari = false;
  h.updateCb = null;
  h.onCapture = null;
  h.onInstalled = null;
  h.postSkipWaiting.mockClear();
  h.watchUpdateAcceptance.mockClear();
  sessionStorage.clear();
  localStorage.clear();
  Object.defineProperty(navigator, "serviceWorker", {
    value: { ready: Promise.resolve({}) },
    configurable: true,
    writable: true,
  });
});

afterEach(() => {
  cleanup();
  sessionStorage.clear();
  localStorage.clear();
  vi.restoreAllMocks();
});

describe("PwaControls", () => {
  test("renders null when running standalone", () => {
    h.isStandalone = true;
    const { container } = render(<PwaControls />);
    expect(container).toBeEmptyDOMElement();
  });

  test("shows no affordances when not standalone and nothing is offerable", () => {
    // The aria-live wrapper stays mounted (a stable live region), but it holds
    // no interactive affordances until an update/install becomes available.
    render(<PwaControls />);
    expect(screen.queryByRole("button")).toBeNull();
    expect(screen.queryByText("Update available")).toBeNull();
    expect(screen.queryByText(/install app/i)).toBeNull();
  });

  test("shows the update pill when a worker is waiting; Reload posts SKIP_WAITING", async () => {
    render(<PwaControls />);
    // Let navigator.serviceWorker.ready resolve so watchForUpdate registers.
    await waitFor(() => expect(h.updateCb).not.toBeNull());

    const worker = { id: "waiting" };
    act(() => h.updateCb!(worker));

    const reload = await screen.findByRole("button", { name: "Reload" });
    expect(screen.getByText("Update available")).toBeTruthy();

    fireEvent.click(reload);
    expect(h.postSkipWaiting).toHaveBeenCalledWith(worker);
    // #7084: accepting an update must also arm the watchdog, and it must be armed BEFORE
    // skipWaiting is posted — activation can complete fast enough that a listener attached
    // afterwards misses controllerchange and reports a false timeout.
    expect(h.watchUpdateAcceptance).toHaveBeenCalledTimes(1);
    expect(h.watchUpdateAcceptance.mock.invocationCallOrder[0]).toBeLessThan(
      h.postSkipWaiting.mock.invocationCallOrder[0],
    );
  });

  test("no waiting worker → Reload path does not arm the watchdog", () => {
    // Without this, a handleReload that armed unconditionally would still satisfy the
    // assertions above while reporting a timeout for an update that was never accepted.
    render(<PwaControls />);
    expect(h.watchUpdateAcceptance).not.toHaveBeenCalled();
    expect(h.postSkipWaiting).not.toHaveBeenCalled();
  });

  test("update pill is dismissible", async () => {
    render(<PwaControls />);
    await waitFor(() => expect(h.updateCb).not.toBeNull());
    act(() => h.updateCb!({ id: "w" }));

    await screen.findByText("Update available");
    fireEvent.click(screen.getByRole("button", { name: "Dismiss update notice" }));
    expect(screen.queryByText("Update available")).toBeNull();
  });

  test("shows the install button when a prompt is captured; click calls prompt()", async () => {
    render(<PwaControls />);
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    const prompt = vi.fn().mockResolvedValue(undefined);
    act(() => h.onCapture!({ prompt }));

    const button = await screen.findByRole("button", { name: /install app/i });
    fireEvent.click(button);
    expect(prompt).toHaveBeenCalledTimes(1);
  });

  test("shows the iOS guidance card on iOS Safari and persists dismissal", async () => {
    h.isIosSafari = true;
    render(<PwaControls />);

    expect(await screen.findByText(/Add to Home Screen/i)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Dismiss install guidance" }));

    expect(screen.queryByText(/Add to Home Screen/i)).toBeNull();
    expect(sessionStorage.getItem("soleur:pwa-ios-card-dismissed")).toBe("1");
  });

  test("does NOT show the iOS card if already dismissed this session", async () => {
    h.isIosSafari = true;
    sessionStorage.setItem("soleur:pwa-ios-card-dismissed", "1");
    render(<PwaControls />);
    // Nothing offerable → no card, no buttons (the aria-live wrapper stays mounted).
    await waitFor(() => expect(screen.queryByText(/Add to Home Screen/i)).toBeNull());
    expect(screen.queryByRole("button")).toBeNull();
  });

  test("install bar renders X close button and persists dismissal in localStorage", async () => {
    render(<PwaControls />);
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));

    await screen.findByRole("button", { name: /install app/i });
    const dismiss = screen.getByRole("button", { name: "Dismiss install prompt" });
    fireEvent.click(dismiss);

    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
    expect(screen.queryByRole("button", { name: "Dismiss install prompt" })).toBeNull();
    expect(localStorage.getItem("soleur:pwa-install-dismissed")).toBe("1");
  });

  test("already-dismissed install prompt never renders, while watchInstallPrompt still attaches", async () => {
    localStorage.setItem("soleur:pwa-install-dismissed", "1");
    render(<PwaControls />);
    // Must still register watchInstallPrompt so event.preventDefault() suppresses
    // Chromium's native bottom mini-infobar on Android/mobile.
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));

    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
    expect(screen.queryByRole("button", { name: "Dismiss install prompt" })).toBeNull();
  });

  test("handleInstall locks against same-tick double-click and clears prompt on rejection without persisting dismissal", async () => {
    render(<PwaControls />);
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    let rejectPrompt!: (err: Error) => void;
    const prompt = vi.fn().mockImplementation(
      () =>
        new Promise<void>((_, reject) => {
          rejectPrompt = reject;
        }),
    );
    act(() => h.onCapture!({ prompt }));

    const button = await screen.findByRole("button", { name: /install app/i });
    fireEvent.click(button);
    fireEvent.click(button);
    expect(prompt).toHaveBeenCalledTimes(1);

    await act(async () => {
      rejectPrompt(new Error("user gesture expired"));
      await Promise.resolve();
    });

    await waitFor(() =>
      expect(screen.queryByRole("button", { name: /install app/i })).toBeNull(),
    );
    expect(localStorage.getItem("soleur:pwa-install-dismissed")).toBeNull();
  });

  test("appinstalled hides install bar without stealing focus from a focused textarea", async () => {
    render(
      <>
        <PwaControls />
        <main id="main-content" tabIndex={-1}>
          <textarea aria-label="Chat input" />
        </main>
      </>,
    );
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
    await screen.findByRole("button", { name: /install app/i });

    const textarea = screen.getByRole("textbox", { name: "Chat input" });
    textarea.focus();
    expect(document.activeElement).toBe(textarea);

    act(() => h.onInstalled!());
    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
    expect(document.activeElement).toBe(textarea);
  });

  test("throwing localStorage and sessionStorage getters do not abort SW/install watchers", async () => {
    const origLocal = Object.getOwnPropertyDescriptor(window, "localStorage");
    const origSession = Object.getOwnPropertyDescriptor(window, "sessionStorage");
    Object.defineProperty(window, "localStorage", {
      configurable: true,
      get() {
        throw new DOMException("SecurityError");
      },
    });
    Object.defineProperty(window, "sessionStorage", {
      configurable: true,
      get() {
        throw new DOMException("SecurityError");
      },
    });

    try {
      h.isIosSafari = true;
      render(<PwaControls />);
      await waitFor(() => expect(h.updateCb).not.toBeNull());
      expect(h.onCapture).not.toBeNull();

      act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
      await screen.findByRole("button", { name: /install app/i });

      // In-memory dismiss still works even when setItem throws.
      fireEvent.click(screen.getByRole("button", { name: "Dismiss install prompt" }));
      expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
      // iOS card reveals cleanly next and can also be dismissed in memory.
      await screen.findByText(/Add to Home Screen/i);
      fireEvent.click(screen.getByRole("button", { name: "Dismiss install guidance" }));
      expect(screen.queryByText(/Add to Home Screen/i)).toBeNull();
    } finally {
      if (origLocal) Object.defineProperty(window, "localStorage", origLocal);
      if (origSession) Object.defineProperty(window, "sessionStorage", origSession);
    }
  });

  test("throwing storage getItem/setItem methods degrade gracefully", async () => {
    vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new DOMException("SecurityError");
    });
    vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new DOMException("QuotaExceededError");
    });

    render(<PwaControls />);
    await waitFor(() => expect(h.onCapture).not.toBeNull());
    await waitFor(() => expect(h.updateCb).not.toBeNull());

    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
    await screen.findByRole("button", { name: /install app/i });
    fireEvent.click(screen.getByRole("button", { name: "Dismiss install prompt" }));
    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
  });

  test("priority single-slot renders Update available over Install app and reveals Install on Update dismiss", async () => {
    render(<PwaControls />);
    await waitFor(() => expect(h.updateCb).not.toBeNull());
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    act(() => {
      h.updateCb!({ id: "waiting-sw" });
      h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) });
    });

    await screen.findByText("Update available");
    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();

    fireEvent.click(screen.getByRole("button", { name: "Dismiss update notice" }));
    expect(screen.queryByText("Update available")).toBeNull();
    await screen.findByRole("button", { name: /install app/i });
    expect(localStorage.getItem("soleur:pwa-install-dismissed")).toBeNull();
  });

  test("renders in-flow non-fixed aria-live region with 0px idle wrapper", async () => {
    render(<PwaControls />);
    const live = await screen.findByTestId("pwa-controls");
    expect(live.getAttribute("aria-live")).toBe("polite");
    expect(live.children.length).toBe(0);
    expect(live.className).not.toMatch(/\b(fixed|bottom-|z-40|px-|border-)/);

    await waitFor(() => expect(h.onCapture).not.toBeNull());
    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
    const btn = await screen.findByRole("button", { name: /install app/i });
    let el: HTMLElement | null = btn;
    while (el) {
      expect(el.className).not.toMatch(/\b(fixed|bottom-)/);
      el = el.parentElement;
    }
  });

  test("restores focus to #main-content on dismiss without stealing focus during async prompt", async () => {
    render(
      <>
        <PwaControls />
        <main id="main-content" tabIndex={-1}>
          <textarea aria-label="Chat input" />
        </main>
      </>,
    );
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    // Case 1: dismissing with keyboard/focus inside PwaControls moves focus to #main-content.
    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
    const dismiss = await screen.findByRole("button", { name: "Dismiss install prompt" });
    dismiss.focus();
    fireEvent.click(dismiss);
    expect(document.activeElement).toBe(document.getElementById("main-content"));

    // Case 2: if focus moved to an unrelated textarea while prompt() was pending,
    // settling prompt() must NOT steal focus away from that textarea.
    cleanup();
    localStorage.clear();
    render(
      <>
        <PwaControls />
        <main id="main-content" tabIndex={-1}>
          <textarea aria-label="Chat input" />
        </main>
      </>,
    );
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    let resolvePrompt!: () => void;
    const prompt = vi.fn().mockImplementation(
      () =>
        new Promise<void>((resolve) => {
          resolvePrompt = resolve;
        }),
    );
    act(() => h.onCapture!({ prompt }));
    const installBtn = await screen.findByRole("button", { name: /install app/i });
    installBtn.focus();
    fireEvent.click(installBtn);

    const textarea = screen.getByRole("textbox", { name: "Chat input" });
    textarea.focus();
    expect(document.activeElement).toBe(textarea);

    await act(async () => {
      resolvePrompt();
      await Promise.resolve();
    });
    expect(document.activeElement).toBe(textarea);
  });
});
