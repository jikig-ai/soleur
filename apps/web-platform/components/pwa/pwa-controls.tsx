"use client";

import { useEffect, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import {
  postSkipWaiting,
  reloadOnControllerChange,
  watchForUpdate,
  watchUpdateAcceptance,
} from "@/lib/pwa/sw-update";
import {
  isStandalone,
  isIosSafari,
  watchInstallPrompt,
  type BeforeInstallPromptEvent,
} from "@/lib/pwa/install";

const IOS_CARD_DISMISSED_KEY = "soleur:pwa-ios-card-dismissed";
const INSTALL_DISMISSED_KEY = "soleur:pwa-install-dismissed";

type StorageKind = "local" | "session";

function safeStorageGet(kind: StorageKind, key: string): string | null {
  try {
    const store = kind === "local" ? window.localStorage : window.sessionStorage;
    return store.getItem(key);
  } catch {
    // Private/cookie-blocked browsers can throw on the storage property getter or getItem.
    return null;
  }
}

function safeStorageSet(kind: StorageKind, key: string, value: string): void {
  try {
    const store = kind === "local" ? window.localStorage : window.sessionStorage;
    store.setItem(key, value);
  } catch {
    // Storage can throw in private/quota-limited mode — dismissal stays in memory for this mount.
  }
}

function CloseIcon() {
  return (
    <svg
      width="16"
      height="16"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d="M18 6 6 18M6 6l12 12" />
    </svg>
  );
}

function DownloadIcon({ className }: { className?: string }) {
  return (
    <svg
      width="16"
      height="16"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className}
    >
      <path d="M12 3v12M7 10l5 5 5-5M5 21h14" />
    </svg>
  );
}

/**
 * Progressive-enhancement PWA chrome mounted once in-flow above `<main>` inside
 * `DashboardShell`:
 *   - Priority 1: an "Update available" utility strip when a new service worker is waiting,
 *   - Priority 2: an "Install app" utility strip when the browser offered `beforeinstallprompt`,
 *   - Priority 3: an iOS "Add to Home Screen" guidance strip (iOS Safari only).
 *
 * Renders `null` when already running standalone (installed) or pre-hydration,
 * renders a `0px`-height `aria-live="polite"` container when idle, and renders
 * at most one compact in-flow strip at a time so nothing overlaps the chat
 * composer or bottom chrome. Each affordance is independently dismissible.
 */
export function PwaControls({
  onRestoreFocus,
}: {
  onRestoreFocus?: () => void;
} = {}) {
  const containerRef = useRef<HTMLDivElement>(null);
  const mountedRef = useRef(true);
  const installDismissedRef = useRef(false);
  // ADR-255 usePendingAction exemption: BeforeInstallPromptEvent.prompt() awaits an
  // interactive Chromium-native modal that a user can legitimately leave open >30s
  // (which would trip usePendingAction's 30s hung-mutation watchdog), and the button
  // unmounts on settle. Synchronous ref lock + Button `loading` covers the contract.
  const installingRef = useRef(false);
  // ADR-255 usePendingAction exemption: handleReload triggers a full-page reload on
  // SW controllerchange; watchUpdateAcceptance owns the 10s Sentry timeout watchdog.
  const reloadingRef = useRef(false);
  const updateWatchdogCleanupRef = useRef<(() => void) | null>(null);
  const pendingFocusRestoreRef = useRef(false);
  const onRestoreFocusRef = useRef(onRestoreFocus);
  onRestoreFocusRef.current = onRestoreFocus;

  const [standalone, setStandalone] = useState(true); // assume standalone → render nothing until proven otherwise (avoids a flash)
  const [waiting, setWaiting] = useState<ServiceWorker | null>(null);
  const [installPrompt, setInstallPrompt] = useState<BeforeInstallPromptEvent | null>(null);
  const [showIosCard, setShowIosCard] = useState(false);
  const [updateDismissed, setUpdateDismissed] = useState(false);
  const [installing, setInstalling] = useState(false);

  useEffect(() => {
    mountedRef.current = true;
    if (isStandalone()) return;
    setStandalone(false);

    installDismissedRef.current = safeStorageGet("local", INSTALL_DISMISSED_KEY) === "1";

    // iOS Safari cannot use beforeinstallprompt — offer the Share→A2HS strip
    // once per session (until dismissed).
    if (isIosSafari()) {
      const dismissed = safeStorageGet("session", IOS_CARD_DISMISSED_KEY) === "1";
      if (!dismissed) setShowIosCard(true);
    }

    let cancelled = false;
    const cleanups: Array<() => void> = [];

    // Update lifecycle: watch for a waiting worker + reload once when it takes
    // control after the user accepts.
    if ("serviceWorker" in navigator) {
      cleanups.push(reloadOnControllerChange());
      navigator.serviceWorker.ready
        .then((registration) => {
          // Guard BEFORE calling watchForUpdate: watchForUpdate invokes onUpdate
          // synchronously when registration.waiting is already present.
          if (cancelled) return;
          cleanups.push(watchForUpdate(registration, (worker) => setWaiting(worker)));
        })
        .catch(() => {
          // Non-fatal: no SW → no update affordance.
        });
    }

    // Install lifecycle (Chromium): always attach when non-standalone so
    // `event.preventDefault()` keeps suppressing Chromium's native bottom
    // mini-infobar even after the user dismissed our bar. Ignore `onCapture`
    // when already dismissed so there is zero flash; hide on passive `appinstalled`
    // without moving focus.
    cleanups.push(
      watchInstallPrompt(
        (event) => {
          if (!installDismissedRef.current) setInstallPrompt(event);
        },
        () => setInstallPrompt(null),
      ),
    );

    return () => {
      mountedRef.current = false;
      cancelled = true;
      updateWatchdogCleanupRef.current?.();
      updateWatchdogCleanupRef.current = null;
      cleanups.forEach((fn) => fn());
    };
  }, []);

  const showUpdate = !standalone && waiting !== null && !updateDismissed;
  const showInstall = !standalone && !showUpdate && installPrompt !== null;
  const showIos = !standalone && !showUpdate && !showInstall && showIosCard;

  // Post-commit reveal-aware focus restoration: when an explicit user action
  // removes the active strip, move focus to the next revealed strip's primary
  // button if one became visible, otherwise restore focus to main content.
  // `installing` is included so `handleInstall`'s `finally` commit (`true -> false`)
  // always drains `pendingFocusRestoreRef` even if `appinstalled`, a waiting SW, or
  // a newer `beforeinstallprompt` already kept `[showUpdate, showInstall, showIos]`
  // unchanged while `prompt()` was pending.
  useEffect(() => {
    if (!pendingFocusRestoreRef.current) return;
    pendingFocusRestoreRef.current = false;

    const nextControl = containerRef.current?.querySelector<HTMLButtonElement>(
      "button:not(:disabled)",
    );
    if (nextControl) {
      nextControl.focus({ preventScroll: true });
      return;
    }

    if (onRestoreFocusRef.current) {
      onRestoreFocusRef.current();
    } else {
      document.getElementById("main-content")?.focus({ preventScroll: true });
    }
  }, [showUpdate, showInstall, showIos, installing]);

  if (standalone) return null;

  function scheduleFocusRestoreIfOwned() {
    const active = document.activeElement;
    const insideControls = containerRef.current?.contains(active) ?? false;
    const lostToBody = active === null || active === document.body;
    if (insideControls || lostToBody) {
      pendingFocusRestoreRef.current = true;
    }
  }

  async function handleInstall() {
    if (!installPrompt || installingRef.current) return;
    const promptEvent = installPrompt;
    installingRef.current = true;
    setInstalling(true);
    try {
      await promptEvent.prompt();
    } catch {
      // Non-fatal: single-use prompt failed or lost user gesture.
    } finally {
      installingRef.current = false;
      if (mountedRef.current) {
        if (!installDismissedRef.current) {
          scheduleFocusRestoreIfOwned();
        }
        // Whatever the outcome, the prompt is single-use — clear only this captured
        // event without writing the permanent dismiss flag (only the X button does).
        setInstallPrompt((cur) => (cur === promptEvent ? null : cur));
        setInstalling(false);
      }
    }
  }

  function handleReload() {
    if (!waiting || reloadingRef.current) return;
    reloadingRef.current = true;
    // Watch BEFORE posting: skipWaiting can complete fast enough that a listener
    // attached afterwards misses the controllerchange and reports a false timeout.
    updateWatchdogCleanupRef.current?.();
    updateWatchdogCleanupRef.current = watchUpdateAcceptance();
    postSkipWaiting(waiting);
  }

  function dismissUpdate() {
    scheduleFocusRestoreIfOwned();
    setUpdateDismissed(true);
  }

  function dismissInstall() {
    if (installingRef.current) return;
    scheduleFocusRestoreIfOwned();
    installDismissedRef.current = true;
    setInstallPrompt(null);
    safeStorageSet("local", INSTALL_DISMISSED_KEY, "1");
  }

  function dismissIosCard() {
    scheduleFocusRestoreIfOwned();
    setShowIosCard(false);
    safeStorageSet("session", IOS_CARD_DISMISSED_KEY, "1");
  }

  return (
    <div
      ref={containerRef}
      data-testid="pwa-controls"
      aria-live="polite"
      className="shrink-0"
    >
      {showUpdate && (
        <div
          role="region"
          aria-label="App update"
          className="flex items-center justify-between gap-3 border-b border-soleur-border-emphasized/40 bg-soleur-bg-surface-1 px-4 py-1.5"
        >
          <span className="min-w-0 flex-1 text-sm font-medium text-soleur-text-primary">
            Update available
          </span>
          <div className="flex shrink-0 items-center gap-1.5">
            <Button
              variant="gold"
              type="button"
              onClick={handleReload}
              className="min-h-11 shrink-0 px-3 py-2"
            >
              Reload
            </Button>
            <Button
              variant="ghost"
              type="button"
              aria-label="Dismiss update notice"
              onClick={dismissUpdate}
              className="min-h-11 min-w-11 shrink-0 hover:text-soleur-text-primary"
            >
              <CloseIcon />
            </Button>
          </div>
        </div>
      )}

      {showInstall && (
        <div
          role="region"
          aria-label="Install app"
          className="flex items-center justify-between gap-3 border-b border-soleur-border-default bg-soleur-bg-surface-1 px-4 py-1.5"
        >
          <div className="flex min-w-0 flex-1 items-center gap-2">
            <DownloadIcon className="shrink-0 text-soleur-accent-gold-fg" />
            <span className="min-w-0 truncate text-sm text-soleur-text-secondary">
              Install Soleur
              <span className="hidden sm:inline"> on this device.</span>
            </span>
          </div>
          <div className="flex shrink-0 items-center gap-1.5">
            <Button
              variant="outlined"
              type="button"
              onClick={handleInstall}
              loading={installing}
              className="min-h-11 shrink-0 px-3 py-2"
            >
              <DownloadIcon className="shrink-0" />
              Install app
            </Button>
            <Button
              variant="ghost"
              type="button"
              aria-label="Dismiss install prompt"
              onClick={dismissInstall}
              disabled={installing}
              className="min-h-11 min-w-11 shrink-0 hover:text-soleur-text-primary"
            >
              <CloseIcon />
            </Button>
          </div>
        </div>
      )}

      {showIos && (
        <div
          role="region"
          aria-label="Install guidance"
          className="flex items-center justify-between gap-3 border-b border-soleur-border-default bg-soleur-bg-surface-1 px-4 py-2"
        >
          <p className="min-w-0 flex-1 text-sm text-soleur-text-secondary">
            <span className="font-medium text-soleur-text-primary">Install Soleur:</span> tap the
            Share icon, then <span className="font-medium text-soleur-text-primary">Add to Home Screen</span>.
          </p>
          <Button
            variant="ghost"
            type="button"
            aria-label="Dismiss install guidance"
            onClick={dismissIosCard}
            className="min-h-11 min-w-11 shrink-0 hover:text-soleur-text-primary"
          >
            <CloseIcon />
          </Button>
        </div>
      )}
    </div>
  );
}
