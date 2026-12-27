"use client";

import { useEffect, useId, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import type { OpencodeUiCopyProjection } from "@/lib/opencode-ui-types";

export type ConnectRejectionKind =
  | null
  | "invalid_key"
  | "timeout_or_rate_limit"
  | "validation_not_armed"
  | "ttl_expired";

interface OpencodeConnectWizardProps {
  workspaceId: string;
  policyProjection: OpencodeUiCopyProjection;
  hasConnectedRepo: boolean;
  rejectionKind?: ConnectRejectionKind;
  onMintAndValidate?: (input: { rawKey: string }) => Promise<
    | { ok: true }
    | { ok: false; kind: Exclude<ConnectRejectionKind, null>; message: string }
  >;
}

export function OpencodeConnectWizard({
  workspaceId,
  policyProjection,
  hasConnectedRepo,
  rejectionKind: initialRejectionKind = null,
  onMintAndValidate,
}: OpencodeConnectWizardProps) {
  const detailsId = useId();
  const keyInputId = useId();
  const [detailsExpanded, setDetailsExpanded] = useState(false);
  const [checkedIds, setCheckedIds] = useState<Record<string, boolean>>({});
  const [rawKey, setRawKey] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [rejectionKind, setRejectionKind] =
    useState<ConnectRejectionKind>(initialRejectionKind);
  const [feedback, setFeedback] = useState<string | null>(null);
  const keyInputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    setRejectionKind(initialRejectionKind);
  }, [initialRejectionKind]);

  // Clear any in-memory secret value immediately on unmount.
  useEffect(() => {
    return () => {
      setRawKey("");
    };
  }, []);

  const checkboxes = policyProjection.connectDisclosures.step2Checkboxes;
  const allChecked =
    checkboxes.length > 0 && checkboxes.every((box) => Boolean(checkedIds[box.id]));

  const toggleCheckbox = (id: string) => {
    setCheckedIds((prev) => ({ ...prev, [id]: !prev[id] }));
  };

  const resetForm = () => {
    setRawKey("");
    setRejectionKind(null);
    setFeedback(null);
    keyInputRef.current?.focus();
  };

  const handleSubmit = async () => {
    if (!hasConnectedRepo || !allChecked || !rawKey.trim() || submitting) return;
    const keyToSubmit = rawKey.trim();
    // Clear key from React state immediately on submit.
    setRawKey("");
    setSubmitting(true);
    setFeedback(null);
    try {
      if (!onMintAndValidate) {
        setRejectionKind("validation_not_armed");
        setFeedback("Credential validation is not enabled for this workspace yet.");
        return;
      }
      const res = await onMintAndValidate({ rawKey: keyToSubmit });
      if (res.ok) {
        setRejectionKind(null);
        setFeedback("Candidate validated and saved. Review status below before activating.");
      } else {
        setRejectionKind(res.kind);
        setFeedback(res.message);
      }
    } catch {
      setRejectionKind("timeout_or_rate_limit");
      setFeedback(
        "Validation timed out or could not be confirmed. Check saved status before retrying.",
      );
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <section
      aria-label="Connect OpenRouter API key"
      data-workspace-id={workspaceId}
      className="space-y-5 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1 p-5"
    >
      <div className="space-y-2">
        <h3 className="text-base font-semibold text-soleur-text-primary">
          Connect {policyProjection.offeringNames.byok}
        </h3>
        <p className="text-sm text-soleur-text-secondary">
          Review the disclosures below before entering your OpenRouter API key.
        </p>
      </div>

      {/* Layer 1 disclosures remain uncollapsed pre-action */}
      <ul className="list-disc space-y-2 pl-5 text-sm text-soleur-text-secondary">
        {policyProjection.connectDisclosures.layer1Notices.map((notice) => (
          <li key={notice}>{notice}</li>
        ))}
      </ul>

      {/* Layer 2 technical details toggle */}
      <div>
        <Button
          variant="outlined"
          type="button"
          aria-expanded={detailsExpanded}
          aria-controls={detailsId}
          onClick={() => setDetailsExpanded((v) => !v)}
          className="min-h-11 px-3 py-2 text-sm text-soleur-text-primary"
        >
          {detailsExpanded ? "Hide technical details" : "Review technical details"}
        </Button>
        {detailsExpanded && (
          <div
            id={detailsId}
            role="region"
            aria-label="Technical details"
            className="mt-3 space-y-2 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/60 p-4 text-sm text-soleur-text-secondary"
          >
            <p>{policyProjection.routeBindingSummary}</p>
            <ul className="list-disc space-y-1.5 pl-5">
              {policyProjection.connectDisclosures.layer2Details.map((detail) => (
                <li key={detail}>{detail}</li>
              ))}
            </ul>
          </div>
        )}
      </div>

      {!hasConnectedRepo && (
        <div
          role="note"
          className="rounded-lg border border-amber-800/40 bg-soleur-bg-surface-2 p-3 text-sm text-amber-800 dark:text-amber-400"
        >
          Connect a repository to this workspace before validating an OpenRouter key.
        </div>
      )}

      {/* Step 2: 7 explicit opt-in checkboxes, all unchecked by default */}
      <fieldset className="space-y-3 rounded-lg border border-soleur-border-default p-4">
        <legend className="px-1 text-sm font-medium text-soleur-text-primary">
          Required acknowledgments
        </legend>
        {checkboxes.map((box) => (
          <label
            key={box.id}
            className="flex cursor-pointer items-start gap-3 text-sm text-soleur-text-secondary"
          >
            <input
              type="checkbox"
              checked={Boolean(checkedIds[box.id])}
              onChange={() => toggleCheckbox(box.id)}
              className="mt-1 h-4 w-4 shrink-0 rounded border-soleur-border-default"
            />
            <span>{box.label}</span>
          </label>
        ))}
      </fieldset>

      {/* Key input with strict credential hygiene */}
      <div className="space-y-2">
        <label
          htmlFor={keyInputId}
          className="block text-sm font-medium text-soleur-text-primary"
        >
          OpenRouter API key
        </label>
        <input
          ref={keyInputRef}
          id={keyInputId}
          type="password"
          autoComplete="off"
          spellCheck={false}
          data-sentry-mask=""
          placeholder="your-openrouter-key-here"
          value={rawKey}
          onChange={(e) => setRawKey(e.target.value)}
          disabled={!hasConnectedRepo || submitting}
          className="w-full rounded-lg border border-soleur-border-default bg-soleur-bg-base px-3 py-2.5 text-base text-soleur-text-primary placeholder:text-soleur-text-muted md:text-sm"
        />
      </div>

      {feedback && (
        <div
          role="status"
          aria-live="polite"
          className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2 p-3 text-sm text-soleur-text-secondary"
        >
          {feedback}
        </div>
      )}

      {rejectionKind === "timeout_or_rate_limit" && (
        <div
          role="alert"
          className="rounded-lg border border-amber-800/40 bg-soleur-bg-surface-2 p-3 text-sm text-amber-800 dark:text-amber-400"
        >
          Validation timed out or hit a rate limit. Check saved status before taking
          further action.
        </div>
      )}

      {rejectionKind === "ttl_expired" && (
        <div
          role="alert"
          className="space-y-2 rounded-lg border border-amber-800/40 bg-soleur-bg-surface-2 p-3 text-sm text-amber-800 dark:text-amber-400"
        >
          <p>
            This validation window (15 minutes) or unpromoted storage window (24 hours)
            expired. Start a fresh validation with a new key entry.
          </p>
          <Button
            variant="outlined"
            type="button"
            onClick={resetForm}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Start fresh validation
          </Button>
        </div>
      )}

      {rejectionKind === "invalid_key" && (
        <div
          role="alert"
          className="space-y-2 rounded-lg border border-red-700/40 bg-soleur-bg-surface-2 p-3 text-sm text-red-700 dark:text-red-400"
        >
          <p>OpenRouter rejected the submitted key. Check your key and try a fresh validation.</p>
          <Button
            variant="outlined"
            type="button"
            onClick={resetForm}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Start fresh validation
          </Button>
        </div>
      )}

      <div className="flex flex-wrap items-center gap-3">
        <Button
          variant="gold"
          type="button"
          loading={submitting}
          loadingLabel="Validating key"
          disabled={!hasConnectedRepo || !allChecked || rawKey.trim().length === 0}
          onClick={handleSubmit}
          className="min-h-11 px-4 py-2 text-sm"
        >
          Validate and store key
        </Button>
      </div>
    </section>
  );
}
