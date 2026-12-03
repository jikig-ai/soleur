"use client";

// Phase 8 UI: single-stage confirmation dialog for DSAR export.
//
// Plan rev-2 FR1 + S9 collapse: a single dialog with a <details>-style
// "What's included" disclosure (no two-stage flow). "Continue" -> POST
// the password (or trigger OAuth re-auth) -> on success, the parent
// kicks off the export POST.
//
// The dialog itself is pure UX. The reauth + enqueue side-effects live
// in the parent (dsar-export-job-list.tsx) so the dialog is reusable
// for re-issue flows.

import { useState } from "react";
import { Button } from "@/components/ui/button";
import { usePendingAction } from "@/hooks/use-pending-action";

interface DsarExportDialogProps {
  /** Controlled open state — lifted so a Re-request button on an
   * expired row can open the same dialog (AC24). */
  isOpen: boolean;
  onOpen: () => void;
  onClose: () => void;
  /** Called when the user confirms with a password. Parent is
   * responsible for the reauth round-trip + enqueue POST. */
  onConfirmPassword: (password: string) => Promise<void>;
  /** `true` when an active job exists for this user — disables the
   * trigger button per AC31. */
  hasActiveJob: boolean;
}

export function DsarExportDialog({
  isOpen,
  onOpen,
  onClose,
  onConfirmPassword,
  hasActiveJob,
}: DsarExportDialogProps) {
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);

  // Local `error` state (not the hook's slot): Cancel must be able to clear
  // the visible message on close, which the hook's internal slot cannot do.
  // asyncFn never throws.
  const { run: handleConfirm, pending: busy } = usePendingAction(async () => {
    if (!password) return;
    setError(null);
    try {
      await onConfirmPassword(password);
      onClose();
      setPassword("");
    } catch (err) {
      setError((err as Error).message);
    }
  });

  if (!isOpen) {
    return (
      <Button
        variant="outlined"
        type="button"
        onClick={onOpen}
        disabled={hasActiveJob}
        aria-disabled={hasActiveJob}
      >
        Download my data
      </Button>
    );
  }

  return (
    <div className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/50 p-6">
      <h3 className="mb-2 text-lg font-semibold text-soleur-text-primary">
        Download my data
      </h3>
      <p className="mb-4 text-sm text-soleur-text-secondary">
        We&apos;ll prepare a ZIP archive of your account data under GDPR Articles 15
        (right of access) and 20 (data portability). The bundle is delivered by
        email; the download link is single-use and expires in 7 days.
      </p>

      <details className="mb-4 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 p-3">
        <summary className="cursor-pointer text-sm font-medium text-soleur-text-primary">
          What&apos;s included
        </summary>
        <ul className="mt-3 space-y-1 text-sm text-soleur-text-secondary">
          <li>• Your account profile (email, settings)</li>
          <li>• Your conversations, messages, and attachments</li>
          <li>• Knowledge-base share links and team/agent names</li>
          <li>• BYOK encrypted credentials (base64 in JSON)</li>
          <li>• BYOK usage audit log</li>
          <li>• Workspace files saved by your own sessions in your personal workspace (files saved by other members are not included)</li>
        </ul>
        <p className="mt-3 text-sm text-soleur-text-secondary">
          Excluded: operational/security telemetry (revocation lists, rate-limit
          counters, push-subscription tokens) — see /privacy-policy §4.7.
        </p>
      </details>

      <p className="mb-2 text-sm text-soleur-text-secondary">
        For your security, please re-authenticate before we package your data.
      </p>

      <label htmlFor="dsar-password" className="mb-2 block text-sm text-soleur-text-secondary">
        Confirm your password
      </label>
      <input
        id="dsar-password"
        type="password"
        value={password}
        onChange={(e) => setPassword(e.target.value)}
        placeholder="••••••••"
        autoComplete="current-password"
        className="mb-4 w-full rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 px-3 py-2 text-sm text-soleur-text-primary placeholder:text-soleur-text-muted focus:border-soleur-border-focus focus:outline-none focus:ring-1 focus:ring-soleur-border-focus"
      />

      {error && (
        <p
          role="alert"
          className="mb-3 rounded-md border border-red-800/50 bg-red-950/30 px-3 py-2 text-sm text-red-300"
        >
          {error}
        </p>
      )}

      <div className="flex flex-wrap gap-3">
        {/* `bg-soleur-button-primary` referenced a token that does not exist in
            the @theme map — this button rendered unstyled. variant="gold" is
            the live primary CTA treatment. */}
        <Button
          variant="gold"
          type="button"
          onClick={handleConfirm}
          disabled={busy || password.length === 0}
          loading={busy}
          loadingLabel="Preparing"
        >
          Continue
        </Button>
        <Button
          variant="ghost"
          type="button"
          onClick={() => {
            onClose();
            setPassword("");
            setError(null);
          }}
          disabled={busy}
          className="hover:text-soleur-text-primary"
        >
          Cancel
        </Button>
      </div>

      <p className="mt-4 text-xs text-soleur-text-muted">
        Once requested, you&apos;ll receive an email at your registered address
        when the bundle is ready (usually within a few minutes; up to 48h for
        large accounts). If you sign in only with SSO (no password), email
        <a href="mailto:legal@jikigai.com" className="underline ml-1">
          legal@jikigai.com
        </a>{" "}
        and we will fulfil your request manually.
      </p>
    </div>
  );
}
