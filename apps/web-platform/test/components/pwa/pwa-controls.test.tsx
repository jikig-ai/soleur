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
  watchUpdateAcceptance: vi.fn(() => () => {}),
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

function renderWithMain(onRestoreFocus?: () => void) {
  return render(
    <>
      <PwaControls onRestoreFocus={onRestoreFocus} />
      <main id="main-content" tabIndex={-1}>
        <textarea aria-label="Chat input" />
      </main>
    </>,
  );
}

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

  test("shows no affordances or empty landmarks when not standalone and nothing is offerable", () => {
    // The aria-live wrapper stays mounted (a stable live region), but it holds
    // no interactive affordances or empty region landmarks until a notice arrives.
    render(<PwaControls />);
    expect(screen.queryByRole("button")).toBeNull();
    expect(screen.queryByRole("region")).toBeNull();
    expect(screen.queryByText("Update available")).toBeNull();
    expect(screen.queryByText(/install app/i)).toBeNull();
  });

  test("shows the update strip when a worker is waiting; Reload posts SKIP_WAITING once", async () => {
    render(<PwaControls />);
    // Let navigator.serviceWorker.ready resolve so watchForUpdate registers.
    await waitFor(() => expect(h.updateCb).not.toBeNull());

    const worker = { id: "waiting" };
    act(() => h.updateCb!(worker));

    expect(screen.getByRole("region", { name: "App update" })).toBeTruthy();
    const reload = await screen.findByRole("button", { name: "Reload" });
    expect(screen.getByText("Update available")).toBeTruthy();

    fireEvent.click(reload);
    fireEvent.click(reload);
    expect(h.postSkipWaiting).toHaveBeenCalledTimes(1);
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

  test("update strip is dismissible and restores focus to #main-content when nothing is queued", async () => {
    renderWithMain();
    await waitFor(() => expect(h.updateCb).not.toBeNull());
    act(() => h.updateCb!({ id: "w" }));

    await screen.findByText("Update available");
    const dismiss = screen.getByRole("button", { name: "Dismiss update notice" });
    dismiss.focus();
    fireEvent.click(dismiss);

    expect(screen.queryByText("Update available")).toBeNull();
    expect(document.activeElement).toBe(document.getElementById("main-content"));
  });

  test("shows the install button when a prompt is captured; click calls prompt()", async () => {
    render(<PwaControls />);
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    const prompt = vi.fn().mockResolvedValue(undefined);
    act(() => h.onCapture!({ prompt }));

    expect(screen.getByRole("region", { name: "Install app" })).toBeTruthy();
    const button = await screen.findByRole("button", { name: /install app/i });
    fireEvent.click(button);
    expect(prompt).toHaveBeenCalledTimes(1);
  });

  test("shows the iOS guidance strip on iOS Safari, persists dismissal, and restores focus", async () => {
    h.isIosSafari = true;
    renderWithMain();

    expect(await screen.findByRole("region", { name: "Install guidance" })).toBeTruthy();
    expect(screen.getByText(/Add to Home Screen/i)).toBeTruthy();
    const dismiss = screen.getByRole("button", { name: "Dismiss install guidance" });
    dismiss.focus();
    fireEvent.click(dismiss);

    expect(screen.queryByText(/Add to Home Screen/i)).toBeNull();
    expect(sessionStorage.getItem("soleur:pwa-ios-card-dismissed")).toBe("1");
    expect(document.activeElement).toBe(document.getElementById("main-content"));
  });

  test("does NOT show the iOS strip if already dismissed this session", async () => {
    h.isIosSafari = true;
    sessionStorage.setItem("soleur:pwa-ios-card-dismissed", "1");
    render(<PwaControls />);
    // Nothing offerable → no strip, no buttons (the aria-live wrapper stays mounted).
    await waitFor(() => expect(screen.queryByText(/Add to Home Screen/i)).toBeNull());
    expect(screen.queryByRole("button")).toBeNull();
  });

  test("install strip renders X close button, persists localStorage, and suppresses subsequent captures in the same mount", async () => {
    render(<PwaControls />);
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));

    await screen.findByRole("button", { name: /install app/i });
    fireEvent.click(screen.getByRole("button", { name: "Dismiss install prompt" }));

    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
    expect(screen.queryByRole("button", { name: "Dismiss install prompt" })).toBeNull();
    expect(localStorage.getItem("soleur:pwa-install-dismissed")).toBe("1");

    // Firing another beforeinstallprompt in the same mount stays suppressed via installDismissedRef.
    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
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

  test("handleInstall locks synchronously against same-tick double-click, sets loading/disabled, clears on rejection, and allows re-capture", async () => {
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

    const button = (await screen.findByRole("button", { name: /install app/i })) as HTMLButtonElement;
    const dismissBtn = screen.getByRole("button", { name: "Dismiss install prompt" }) as HTMLButtonElement;

    // Two synchronous DOM clicks + a same-tick dismiss click inside ONE act() prove
    // the synchronous installingRef lock blocks both double-prompt and mid-prompt dismiss
    // before React commits disabled={true}.
    act(() => {
      button.click();
      button.click();
      dismissBtn.click();
    });
    expect(prompt).toHaveBeenCalledTimes(1);
    expect(button.disabled).toBe(true);
    expect(button.getAttribute("aria-busy")).toBe("true");
    expect(dismissBtn.disabled).toBe(true);
    expect(localStorage.getItem("soleur:pwa-install-dismissed")).toBeNull();

    await act(async () => {
      rejectPrompt(new Error("user gesture expired"));
      await Promise.resolve();
    });

    await waitFor(() =>
      expect(screen.queryByRole("button", { name: /install app/i })).toBeNull(),
    );
    expect(localStorage.getItem("soleur:pwa-install-dismissed")).toBeNull();

    // A subsequent captured prompt works cleanly (installingRef + installing state reset).
    const retryPrompt = vi.fn().mockResolvedValue(undefined);
    act(() => h.onCapture!({ prompt: retryPrompt }));
    const retryBtn = (await screen.findByRole("button", { name: /install app/i })) as HTMLButtonElement;
    expect(retryBtn.disabled).toBe(false);
    fireEvent.click(retryBtn);
    expect(retryPrompt).toHaveBeenCalledTimes(1);
  });

  test("appinstalled hides install strip without stealing focus from a focused textarea", async () => {
    renderWithMain();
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

  test("throwing localStorage and sessionStorage getters do not abort SW/install watchers and suppress in-memory re-capture", async () => {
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
      // Priority 2 (Install) suppresses Priority 3 (iOS) while active.
      expect(screen.queryByText(/Add to Home Screen/i)).toBeNull();

      // In-memory dismiss hides Install and suppresses subsequent captures even when setItem throws.
      fireEvent.click(screen.getByRole("button", { name: "Dismiss install prompt" }));
      expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
      act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
      expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();

      // iOS strip reveals cleanly next and can also be dismissed in memory.
      await screen.findByText(/Add to Home Screen/i);
      fireEvent.click(screen.getByRole("button", { name: "Dismiss install guidance" }));
      expect(screen.queryByText(/Add to Home Screen/i)).toBeNull();
    } finally {
      if (origLocal) Object.defineProperty(window, "localStorage", origLocal);
      else Reflect.deleteProperty(window, "localStorage");
      if (origSession) Object.defineProperty(window, "sessionStorage", origSession);
      else Reflect.deleteProperty(window, "sessionStorage");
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

  test("priority single-slot renders Update > Install > iOS and moves focus to revealed Install button on Update dismiss", async () => {
    h.isIosSafari = true;
    renderWithMain();
    await waitFor(() => expect(h.updateCb).not.toBeNull());
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    act(() => {
      h.updateCb!({ id: "waiting-sw" });
      h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) });
    });

    await screen.findByText("Update available");
    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();
    expect(screen.queryByText(/Add to Home Screen/i)).toBeNull();

    const dismissUpdateBtn = screen.getByRole("button", { name: "Dismiss update notice" });
    dismissUpdateBtn.focus();
    fireEvent.click(dismissUpdateBtn);

    expect(screen.queryByText("Update available")).toBeNull();
    const installBtn = await screen.findByRole("button", { name: /install app/i });
    expect(screen.queryByText(/Add to Home Screen/i)).toBeNull();
    expect(localStorage.getItem("soleur:pwa-install-dismissed")).toBeNull();
    // Reveal-aware focus moves to the revealed Install strip rather than jumping past it.
    expect(document.activeElement).toBe(installBtn);
  });

  test("renders in-flow non-fixed aria-live region with 0px idle wrapper", async () => {
    render(<PwaControls />);
    const live = await screen.findByTestId("pwa-controls");
    expect(live.getAttribute("aria-live")).toBe("polite");
    expect(live.children.length).toBe(0);
    expect(live.className).not.toMatch(/\b(fixed|absolute|sticky|bottom-|z-40|z-50|inset-x-0|px-|border-)/);

    await waitFor(() => expect(h.onCapture).not.toBeNull());
    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
    const btn = await screen.findByRole("button", { name: /install app/i });
    let el: HTMLElement | null = btn;
    while (el) {
      expect(el.className).not.toMatch(/\b(fixed|absolute|sticky|bottom-)/);
      el = el.parentElement;
    }
  });

  test("dismissing Install prompt restores focus via onRestoreFocus callback (or #main-content fallback)", async () => {
    const onRestoreFocus = vi.fn();
    renderWithMain(onRestoreFocus);
    await waitFor(() => expect(h.onCapture).not.toBeNull());

    act(() => h.onCapture!({ prompt: vi.fn().mockResolvedValue(undefined) }));
    const dismiss = await screen.findByRole("button", { name: "Dismiss install prompt" });
    dismiss.focus();
    fireEvent.click(dismiss);

    expect(onRestoreFocus).toHaveBeenCalledTimes(1);
  });

  test("settling handleInstall restores focus to #main-content when focus remained on Install button", async () => {
    renderWithMain();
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

    await act(async () => {
      resolvePrompt();
      await Promise.resolve();
    });
    expect(document.activeElement).toBe(document.getElementById("main-content"));
  });

  test("settling handleInstall does NOT steal focus when user moved focus to an unrelated textarea", async () => {
    renderWithMain();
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

  test("appinstalled mid-prompt drains focus-restore latch in finally so a later passive SW update never steals composer focus", async () => {
    renderWithMain();
    await waitFor(() => expect(h.onCapture).not.toBeNull());
    await waitFor(() => expect(h.updateCb).not.toBeNull());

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

    // Chromium fires `appinstalled` while `prompt()` is still pending, unmounting
    // the Install strip and dropping activeElement to document.body.
    act(() => h.onInstalled!());
    expect(screen.queryByRole("button", { name: /install app/i })).toBeNull();

    // Settling `prompt()` must run the focus-restore effect immediately (moving focus
    // to #main-content) and clear pendingFocusRestoreRef — NOT leave it latched.
    await act(async () => {
      resolvePrompt();
      await Promise.resolve();
    });
    expect(document.activeElement).toBe(document.getElementById("main-content"));

    // Later, user focuses chat textarea and a background SW update arrives:
    // focus MUST remain on the textarea (never stolen by a stale latch).
    const textarea = screen.getByRole("textbox", { name: "Chat input" });
    textarea.focus();
    expect(document.activeElement).toBe(textarea);

    act(() => h.updateCb!({ id: "bg-waiting-sw" }));
    await screen.findByText("Update available");
    expect(document.activeElement).toBe(textarea);
  });
});
