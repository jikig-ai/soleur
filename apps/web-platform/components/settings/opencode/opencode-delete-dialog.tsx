"use client";

import { useId, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { ResponsiveModal } from "@/components/ui/responsive-modal";
import { PENDING_WATCHDOG_MS } from "@/lib/pending-timing";

export type OpencodeDeleteDialogResult =
  | { readonly ok: true; readonly localState: string; readonly providerState: string }
  | { readonly ok: false; readonly message: string };

interface OpencodeDeleteDialogProps {
  open: boolean;
  mode: "revoke_local" | "delete_local";
  credentialVersion: number;
  providerRevocationWindowSeconds: number;
  onClose: () => void;
  onConfirm: (signal?: AbortSignal) => Promise<OpencodeDeleteDialogResult>;
}

export function OpencodeDeleteDialog({
  open,
  mode,
  credentialVersion,
  providerRevocationWindowSeconds,
  onClose,
  onConfirm,
}: OpencodeDeleteDialogProps) {
  const titleId = useId();
  const descriptionId = useId();
  const cancelBtnRef = useRef<HTMLButtonElement | null>(null);
  const [pending, setPending] = useState(false);
  const [result, setResult] = useState<OpencodeDeleteDialogResult | null>(null);

  const isDelete = mode === "delete_local";
  const handleConfirm = async () => {
    if (pending) return;
    setPending(true);
    setResult(null);
    try {
      const signal =
        typeof AbortSignal !== "undefined" &&
        typeof AbortSignal.timeout === "function"
          ? AbortSignal.timeout(PENDING_WATCHDOG_MS)
          : undefined;
      const res = await onConfirm(signal);
      setResult(res);
    } catch {
      setResult({
        ok: false,
        message:
          "The final saved state could not be confirmed. Close this dialog and use Check saved status.",
      });
    } finally {
      setPending(false);
    }
  };

  return (
    <ResponsiveModal
      open={open}
      role="alertdialog"
      closeOnBackdrop={false}
      initialFocusRef={cancelBtnRef}
      onClose={pending ? undefined : onClose}
      aria-labelledby={titleId}
      aria-describedby={descriptionId}
    >
      <div className="space-y-4">
        <div className="space-y-1.5">
          <h3
            id={titleId}
            className="text-base font-semibold text-soleur-text-primary"
          >
            {isDelete
              ? `Delete local OpenRouter key (version ${credentialVersion})?`
              : `Disable local OpenRouter key (version ${credentialVersion})?`}
          </h3>
          <p id={descriptionId} className="text-sm text-soleur-text-secondary">
            {isDelete
              ? "Deleting this key removes its encrypted local copy in Soleur immediately. This does not revoke the key at OpenRouter."
              : "Disabling this key stops local use in Soleur immediately. This does not revoke the key at OpenRouter."}
          </p>
        </div>

        {result?.ok && (
          <div
            role="status"
            aria-live="polite"
            className="space-y-1.5 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2 p-3 text-sm"
          >
            <p className="font-medium text-emerald-800 dark:text-emerald-400">
              Local: {result.localState}
            </p>
            <p className="font-medium text-amber-800 dark:text-amber-400">
              Provider: {result.providerState}
            </p>
            <p className="text-xs text-soleur-text-secondary">
              Revoke this key directly in your OpenRouter dashboard and allow up to{" "}
              {providerRevocationWindowSeconds} seconds for OpenRouter to finish
              propagating revocation.
            </p>
          </div>
        )}

        {result && !result.ok && (
          <div
            role="alert"
            className="rounded-lg border border-red-700/40 bg-soleur-bg-surface-2 p-3 text-sm text-red-700 dark:text-red-400"
          >
            {result.message}
          </div>
        )}

        <div className="flex flex-wrap justify-end gap-2 pt-2">
          <Button
            ref={cancelBtnRef}
            variant="outlined"
            type="button"
            modal
            disabled={pending}
            onClick={onClose}
            className="min-h-11 px-4 py-2 text-sm"
          >
            {result?.ok ? "Close" : "Cancel"}
          </Button>
          {!result?.ok && (
            <Button
              variant="danger"
              type="button"
              modal
              loading={pending}
              loadingLabel={isDelete ? "Deleting local key" : "Disabling local key"}
              onClick={handleConfirm}
              className="min-h-11 px-4 py-2 text-sm"
            >
              {isDelete ? "Delete local key" : "Disable locally"}
            </Button>
          )}
        </div>
      </div>
    </ResponsiveModal>
  );
}
