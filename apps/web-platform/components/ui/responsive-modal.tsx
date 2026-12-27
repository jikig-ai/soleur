"use client";

import { useEffect, useRef, useState, type ReactNode, type RefObject } from "react";
import { createPortal } from "react-dom";
import { useMediaQuery } from "@/hooks/use-media-query";
import { Button } from "@/components/ui/button";

// Responsive dialog shell (mobile Phase 3). Below `md` the dialog anchors to the
// bottom edge as a sheet (rounded top, drag-handle affordance, safe-area bottom
// padding, scrolls); at `md`+ it is a centered `max-w-*` dialog. Both branches
// are backdropped overlays portaled to <body> — UNLIKE `ui/sheet.tsx`, whose
// desktop branch is an inline push-column. Use THIS for centered form/confirm
// modals; use `Sheet` for side drawers.
//
// The shell owns: the backdrop, positioning, Escape-to-close, optional
// backdrop-click-to-close, (mobile) the visual drag handle, AND focus management
// — on open it moves focus into the panel, traps Tab within it (honoring the
// `aria-modal="true"` promise that the background is inert), and restores focus
// to the previously-focused element on close. Consumers pass their
// heading/body/footer as children WITHOUT an outer panel wrapper — the shell
// provides the border/background/rounding/padding.

const FOCUSABLE_SELECTOR =
  'a[href],button:not([disabled]),textarea:not([disabled]),input:not([disabled]),select:not([disabled]),[tabindex]:not([tabindex="-1"])';

export interface ResponsiveModalProps {
  open: boolean;
  /** Escape and (unless disabled) backdrop-click call this. */
  onClose?: () => void;
  /**
   * Close when the backdrop is clicked. Default true. Set false for
   * destructive / typed-confirm flows that must be dismissed explicitly so a
   * stray click can't drop progress.
   */
  closeOnBackdrop?: boolean;
  /** Desktop max-width utility (mobile is always full-width). Default max-w-md. */
  desktopMaxWidth?: string;
  /**
   * #7222 — below `md`, take the WHOLE viewport instead of anchoring a 90vh
   * bottom sheet: `inset-0`, full height, square corners, own safe-top, and no
   * drag handle (a full takeover has nothing to drag toward).
   *
   * Extends this primitive rather than `ui/sheet.tsx` deliberately: Sheet's
   * mobile branch is `aria-modal="false"` with no backdrop and no focus trap,
   * which is wrong for a surface that hides the document behind it. Everything
   * a takeover needs — portal to <body>, backdrop, focus trap, focus restore,
   * Escape — already lives here, so the variant is a class swap, not a second
   * dialog implementation.
   *
   * The consumer owns the header in this mode (the shell renders no drag
   * handle and no Close), so it can put the close affordance and the "what am I
   * looking at" context in one 56px bar.
   */
  mobileFullScreen?: boolean;
  /** Extra classes appended to the panel. */
  panelClassName?: string;
  /** Dialog ARIA role. Default "dialog". Use "alertdialog" for destructive confirmations. */
  role?: "dialog" | "alertdialog";
  /** Optional ref to focus on open, prioritized ahead of mobile sticky Close. */
  initialFocusRef?: RefObject<HTMLElement | null>;
  "aria-label"?: string;
  "aria-labelledby"?: string;
  "aria-describedby"?: string;
  children: ReactNode;
}

export function ResponsiveModal({
  open,
  onClose,
  closeOnBackdrop = true,
  desktopMaxWidth = "max-w-md",
  mobileFullScreen = false,
  panelClassName = "",
  role = "dialog",
  initialFocusRef,
  children,
  "aria-label": ariaLabel,
  "aria-labelledby": ariaLabelledBy,
  "aria-describedby": ariaDescribedBy,
}: ResponsiveModalProps) {
  const isDesktop = useMediaQuery("(min-width: 768px)");
  const [mounted, setMounted] = useState(false);
  useEffect(() => setMounted(true), []);

  const panelRef = useRef<HTMLDivElement | null>(null);
  const restoreFocusRef = useRef<HTMLElement | null>(null);
  const initialFocusLatestRef = useRef(initialFocusRef);
  initialFocusLatestRef.current = initialFocusRef;

  useEffect(() => {
    if (!open || !onClose) return;
    const close = onClose;
    function onKey(e: KeyboardEvent) {
      if (e.key === "Escape" && !e.defaultPrevented) {
        e.preventDefault();
        close();
      }
    }
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, onClose]);

  // Focus management: on open, remember the trigger and move focus into the
  // panel (unless a child's own autofocus already put focus inside); on close,
  // restore focus to the trigger. Makes `aria-modal="true"` honest.
  useEffect(() => {
    if (!open || !mounted) return;
    restoreFocusRef.current =
      document.activeElement instanceof HTMLElement
        ? document.activeElement
        : null;
    const panel = panelRef.current;
    if (panel) {
      const requested = initialFocusLatestRef.current?.current;
      if (requested && panel.contains(requested)) {
        requested.focus();
      } else if (!panel.contains(document.activeElement)) {
        const first = panel.querySelector<HTMLElement>(FOCUSABLE_SELECTOR);
        (first ?? panel).focus();
      }
    }
    return () => {
      restoreFocusRef.current?.focus?.();
    };
  }, [open, mounted]);

  if (!open || !mounted) return null;

  // Trap Tab within the panel so focus can't escape to the inert background.
  function onPanelKeyDown(e: React.KeyboardEvent<HTMLDivElement>) {
    if (e.key !== "Tab") return;
    const panel = panelRef.current;
    if (!panel) return;
    const focusables = Array.from(
      panel.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR),
    ).filter((el) => el.offsetParent !== null || el === document.activeElement);
    if (focusables.length === 0) {
      e.preventDefault();
      panel.focus();
      return;
    }
    const first = focusables[0];
    const last = focusables[focusables.length - 1];
    const active = document.activeElement;
    if (e.shiftKey && (active === first || active === panel)) {
      e.preventDefault();
      last.focus();
    } else if (!e.shiftKey && active === last) {
      e.preventDefault();
      first.focus();
    }
  }

  // Three cells, not two: desktop dialog, mobile bottom sheet, mobile full
  // takeover. `fullScreen` is mobile-only by construction — `md`+ keeps the
  // centered dialog whatever the consumer asked for, so a page cannot
  // accidentally ship a full-viewport modal to a laptop.
  const fullScreen = mobileFullScreen && !isDesktop;

  const backdropClasses = isDesktop
    ? "fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
    : fullScreen
      ? "fixed inset-0 z-50 flex"
      : "fixed inset-0 z-50 flex items-end justify-center bg-black/50";

  const panelClasses = isDesktop
    ? `w-full ${desktopMaxWidth} rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 p-6 shadow-xl`
    : fullScreen
      ? // No backdrop tint and no rounding: the panel IS the viewport. It owns
        // safe-top itself (decision 4) because it covers the mobile top bar,
        // which is what used to hold that inset back off the notch.
        "relative flex h-full w-full min-h-0 flex-col overflow-hidden bg-soleur-bg-base pt-[env(safe-area-inset-top)]"
      : "relative max-h-[90vh] w-full overflow-y-auto rounded-t-2xl border-t border-soleur-border-default bg-soleur-bg-surface-1 px-5 pb-[max(1.25rem,env(safe-area-inset-bottom))] pt-3 shadow-2xl";

  const node = (
    <div
      className={backdropClasses}
      role="presentation"
      onClick={
        closeOnBackdrop && onClose
          ? (e) => {
              if (e.target === e.currentTarget) onClose();
            }
          : undefined
      }
    >
      <div
        ref={panelRef}
        role={role}
        aria-modal="true"
        aria-label={ariaLabel}
        aria-labelledby={ariaLabelledBy}
        aria-describedby={ariaDescribedBy}
        tabIndex={-1}
        onKeyDown={onPanelKeyDown}
        className={`${panelClasses} ${panelClassName} focus:outline-none`.trim()}
      >
        {!isDesktop && !fullScreen && (
          // Sticky sheet header: drag-handle affordance + an always-reachable
          // Close button (pinned as the sheet scrolls). Without this a sheet
          // with `closeOnBackdrop={false}` and no in-body X (e.g. new-issue) is
          // undismissable on touch.
          <div className="sticky top-0 z-10 -mx-5 mb-2 flex items-center justify-center bg-soleur-bg-surface-1 px-5 pb-2 pt-1">
            <div
              aria-hidden="true"
              className="h-1.5 w-10 rounded-full bg-soleur-bg-surface-2"
            />
            {onClose && (
              <Button
                variant="ghost"
                type="button"
                onClick={onClose}
                aria-label="Close"
                className="absolute right-1 top-0 h-11 w-11 hover:text-soleur-text-primary"
              >
                <svg
                  width="20"
                  height="20"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  aria-hidden="true"
                >
                  <line x1="18" y1="6" x2="6" y2="18" />
                  <line x1="6" y1="6" x2="18" y2="18" />
                </svg>
              </Button>
            )}
          </div>
        )}
        {children}
      </div>
    </div>
  );

  return createPortal(node, document.body);
}
