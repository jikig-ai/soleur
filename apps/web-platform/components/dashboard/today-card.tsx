"use client";

// PR-F (#3244, #3940) Phase 5 — single Today card.
// PR-H (#3244) — source-aware variants for `github` + `kb-drift` (render-
//   time redaction is the load-bearing Art. 14 gate per plan TR6).
// PR-H (#4077) — wires Send/Edit/Discard handlers + typed-confirm modal
//   on the default (Stripe / CFO) source.
// PR-A (#4124) — wires GitHubCard + KbDriftCard onClick handlers through
//   the shared `useActionSend()` hook (3 callers now justify the
//   extraction). Drops the `disabled aria-disabled` "Wires in PR-H+1"
//   buttons on those variants. Renders "Acknowledged — View on GitHub"
//   pill on the 200 response.
//
// Each source dispatches to its own component so React rules-of-hooks
// stay clean (no conditional hooks after early returns).

import { useState } from "react";

import { AcknowledgedPill } from "@/components/dashboard/acknowledged-pill";
import { LeaderLoopStatus } from "@/components/dashboard/leader-loop-status";
import { Button } from "@/components/ui/button";
import { TypedConfirmModal } from "@/components/ui/typed-confirm-modal";
import { useActionSend } from "@/hooks/use-action-send";
import { useRefreshToday } from "@/hooks/use-refresh-today";
import { usePendingAction, PENDING_WATCHDOG_MS } from "@/hooks/use-pending-action";
import { humanTitle } from "@/lib/messages/action-class-copy";
import { redactGithubSourcedText, type RedactionSource } from "@/lib/safety/redaction-allowlist";
import type { DenyReason } from "@/server/templates/is-template-authorized";

interface TodayCardProps {
  id: string;
  source: string;          // "stripe" | "github" | "kb-drift" | …
  sourceRef?: string | null;
  owningDomain: string;    // "cfo" | "engineering" | "product" | "security" | "knowledge"
  draftPreview: string;
  urgency: string;         // "critical" | "high" | "medium" | "normal" | "low"
}

interface GithubButtonSpec {
  label: string;
  ariaLabel: string;
  redactSource: RedactionSource;
}

function githubButtonSpec(sourceRef: string | null | undefined): GithubButtonSpec {
  const ref = sourceRef ?? "";
  if (ref.startsWith("pr-"))
    return { label: "Spawn review agent", ariaLabel: "Let CTO spawn a PR-review agent", redactSource: "pr_title" };
  if (ref.startsWith("ci-"))
    return { label: "Spawn fix agent", ariaLabel: "Let CTO spawn a CI-fix agent", redactSource: "pr_title" };
  if (ref.startsWith("issue-"))
    return { label: "Spawn triage agent", ariaLabel: "Let CTO spawn an issue-triage agent", redactSource: "issue_body" };
  return { label: "Let CTO handle it", ariaLabel: "Let CTO handle it", redactSource: "pr_title" };
}

function isCveOrSecretScan(sourceRef: string | null | undefined): boolean {
  const ref = sourceRef ?? "";
  return ref.startsWith("cve-") || ref.startsWith("secret-scan-");
}

function parseCveHeader(draftPreview: string): { id: string; severity: string } {
  const safePreview = redactGithubSourcedText(draftPreview, {
    source: "cve_description",
  });
  // Legacy advisory shape: `<ghsa_id> (<severity>): <summary>`.
  const m = safePreview.match(/^([^\s(]+)\s+\(([^)]+)\)/);
  if (m) return { id: m[1], severity: m[2] };
  // Legacy secret-scan wire shape: `Secret scan alert #<n>: <secret_type>`.
  const sm = safePreview.match(/^Secret scan alert #(\d+)(?::\s*([^\s]+))?/i);
  if (sm) {
    return {
      id: `Secret scan #${sm[1]}`,
      severity: sm[2] ?? "secret_scan",
    };
  }
  return { id: "<unknown id>", severity: "<unknown severity>" };
}

/**
 * GitHubCard's approve_every_time target label — PR / issue shape derived
 * from source_ref so the typed-confirm modal names the actual GitHub target
 * (PR-A AC12). Returns undefined for shapes that don't carry a parseable
 * number. Legacy cve-* / secret-scan-* refs dispatch to RetiredGitHubAlertCard.
 */
function githubActionTargetLabel(
  sourceRef: string | null | undefined,
): string | undefined {
  const ref = sourceRef ?? "";
  // Format: <prefix>-<owner>:<repo>:<n> (per github-on-event.ts deriveSourceRef).
  const m = ref.match(/^(pr|issue)-[^:]+:[^:]+:(\d+)$/);
  if (m) {
    if (m[1] === "pr") return `PR #${m[2]}`;
    return `issue #${m[2]}`;
  }
  return undefined;
}

// feat-ui-action-feedback: the card family's bespoke chrome (rounded-md,
// amber-600 fill, px-3 py-2) folded into <Button> at each site. Amber stays
// via `style` — a bg-amber-600 class would lose to the variant's bg class
// under Tailwind emission order (bg-transparent sorts last among bg-*).
const AMBER_ACTION_STYLE = { background: "var(--color-amber-600)" };
const SURFACE_ACTION_STYLE = {
  background: "var(--color-soleur-bg-surface-2)",
};

// PR-I (#4078) — Per-DenyReason copy surfaced when the send route
// returns 403 with `deny_reason`. `template_unauthorized` is unreachable
// in v2 (first-send-IS-authorization). `no_scope_grant` corresponds to
// the legacy 403 `error: 'no_active_grant'` shape — kept here for
// completeness so future predicate denials map cleanly.
const DENY_REASON_COPY: Record<DenyReason, string> = {
  no_scope_grant:
    "You need a scope grant first. Visit Settings → Scope grants.",
  template_unauthorized:
    "Send couldn't verify your template authorization. Try again in a moment.",
  template_revoked:
    "This template was revoked, so this draft can't be sent.",
  template_expired:
    "This template's 90-day authorization expired, so this draft can't be sent.",
  template_quota_exhausted:
    "You've sent 100 messages with this template, so this draft can't be sent.",
};

// Discard / Edit / Dismiss 403: the messages UPDATE policy matches zero rows
// for a draft that is already handled (second tab, double click) or not the
// caller's. Names no button, same register as the `not_a_draft` line.
const ALREADY_HANDLED_COPY =
  "This draft was already handled, or it isn't yours to change. Refresh to update this card.";

// Edit / Discard / Dismiss on a draft that already has an approval row: the routes answer 409 draft_already_approved.
const ALREADY_APPROVED_EDIT_COPY =
  "You already approved this draft, so it can't be edited. Send it to go ahead.";
const ALREADY_APPROVED_DISCARD_COPY =
  "You already approved this draft, so it can't be discarded. Send it to go ahead.";
// The kb-drift digest card has a Dismiss and no Send button, so it must not tell the user to Send.
const ALREADY_APPROVED_DISMISS_COPY =
  "You already approved this item, so it can't be dismissed.";
// Legacy retired CVE / secret-scan cards have Discard and no Send button (#14716).
const RETIRED_GITHUB_ALERT_NOTICE =
  "This alert type is retired and can no longer start a Soleur run. Handle it in GitHub directly, then discard this card.";
const ALREADY_APPROVED_RETIRED_DISCARD_COPY =
  "This retired alert already has an approval record and can't be discarded. Handle it in GitHub directly.";

// The copy for a failed Edit / Discard / Dismiss. Keyed on the response BODY, not the bare status: a CSRF origin
// rejection is also a 403 (`{error:"Forbidden"}`), and only the routes' zero-row answer (`{error:"forbidden"}`) means
// "already handled or not yours".
async function failureCopy(
  res: Response,
  verb: "Edit" | "Discard" | "Dismiss",
  alreadyApprovedCopy?: string,
): Promise<{ copy: string; handled: boolean }> {
  const body = (await res.json().catch(() => null)) as { error?: string } | null;
  if (res.status === 403 && body?.error === "forbidden") {
    return { copy: ALREADY_HANDLED_COPY, handled: true };
  }
  if (res.status === 409 && body?.error === "draft_already_approved") {
    return {
      copy:
        alreadyApprovedCopy ??
        (verb === "Edit"
          ? ALREADY_APPROVED_EDIT_COPY
          : verb === "Dismiss"
            ? ALREADY_APPROVED_DISMISS_COPY
            : ALREADY_APPROVED_DISCARD_COPY),
      handled: false,
    };
  }
  return { copy: `${verb} failed (${res.status})`, handled: false };
}

export function TodayCard(props: TodayCardProps) {
  if (props.source === "kb-drift") return <KbDriftCard {...props} />;
  if (props.source === "github") {
    if (isCveOrSecretScan(props.sourceRef)) {
      return <RetiredGitHubAlertCard {...props} />;
    }
    return <GitHubCard {...props} />;
  }
  return <StripeCard {...props} />;
}

// KB-drift: direct-action via /send. PR-A wires the click through
// useActionSend; the Inngest function classifies link-* refs as
// malformed_source_ref until PR-B adds per-class resolution (operator
// still sees the "Acknowledged (queued)" pill).
function KbDriftCard({
  id,
  source,
  sourceRef,
  owningDomain,
  draftPreview,
  urgency,
}: TodayCardProps) {
  // Digest cards (#4579) — one row summarizing N findings — are
  // review/acknowledge only: they carry no single fixable target, so they
  // render Dismiss (archive via the existing /discard route), never the
  // per-finding spawn/send button. Legacy per-finding rows keep the spawn flow.
  const isDigest = (sourceRef ?? "").startsWith("digest-");
  const label = (sourceRef ?? "").startsWith("link-") ? "Fix link" : "Update anchor";
  const { onSend, isPending, error, acknowledged, artifactUrl, degraded } =
    useActionSend({ messageId: id, denyReasonCopy: DENY_REASON_COPY });

  const [archived, setArchived] = useState(false);
  const [dismissError, setDismissError] = useState<string | null>(null);
  const refreshToday = useRefreshToday();

  // Keep AbortSignal.timeout: the hook releases the flag on watchdog but does
  // not abort the zombie fetch — the signal bound is what kills the flight.
  // asyncFn never throws; failures revert the optimistic archive + set error.
  const { run: onDismiss, pending: isDismissing } = usePendingAction(
    async () => {
      setArchived(true);
      setDismissError(null);
      try {
        const res = await fetch(`/api/dashboard/today/${id}/discard`, {
          method: "POST",
          // feat-ui-action-feedback: bound the flight — a hung POST would
          // hold pending until the 30s watchdog; the abort bound kills it.
          signal: AbortSignal.timeout(PENDING_WATCHDOG_MS),
        });
        if (res.status === 200) {
          refreshToday(id);
        } else {
          setArchived(false);
          const { copy, handled } = await failureCopy(res, "Dismiss");
          setDismissError(copy);
          if (handled) refreshToday();
        }
      } catch {
        setArchived(false);
        setDismissError("Dismiss failed — network error");
      }
    },
  );

  if (archived) return null;

  const shownError = isDigest ? dismissError : error;

  return (
    <article
      data-message-id={id}
      data-source={source}
      data-source-ref={sourceRef ?? ""}
      data-urgency={urgency}
      className="mb-3 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 p-4"
    >
      <header className="mb-2 flex items-center justify-between gap-2 text-xs uppercase tracking-wide text-soleur-text-secondary">
        <span>
          {owningDomain} • {source}
        </span>
        <span data-urgency-label={urgency}>{urgency}</span>
      </header>
      {/* Intentional: no render-time redactGithubSourcedText here (unlike
          GitHubCard). KB-drift previews are redacted + URL-query-stripped at
          INSERT (insert-draft-card.ts + route.ts) and contain operator-internal
          doc paths the operator owns — not third-party PII. The "never drop
          render-time" contract in redaction-allowlist.ts targets github-sourced
          third-party content; it does not apply to insert-redacted self-owned rows. */}
      <p className="mb-3 whitespace-pre-line text-sm text-soleur-text-primary">{draftPreview}</p>
      {shownError ? (
        <p className="mb-2 text-xs text-red-600" role="alert">
          {shownError}
        </p>
      ) : null}
      <div className="flex flex-wrap gap-2">
        {isDigest ? (
          <Button
            variant="ghost"
            type="button"
            onClick={onDismiss}
            loading={isDismissing}
            data-action="kb-drift-dismiss"
            style={SURFACE_ACTION_STYLE}
            className="min-h-[44px] rounded-md border border-soleur-border-default text-soleur-text-secondary"
            aria-label="Dismiss digest"
          >
            Dismiss
          </Button>
        ) : acknowledged ? (
          degraded ? (
            <AcknowledgedPill artifactUrl={artifactUrl} degraded={degraded} />
          ) : null
        ) : (
          <Button
            variant="gold"
            type="button"
            onClick={onSend}
            loading={isPending}
            data-action="kb-drift-fix"
            style={AMBER_ACTION_STYLE}
            className="min-h-[44px] rounded-md text-white"
            aria-label={label}
          >
            {label}
          </Button>
        )}
      </div>
      {!isDigest && acknowledged && !degraded ? (
        <LeaderLoopStatus messageId={id} initialArtifactUrl={artifactUrl} />
      ) : null}
    </article>
  );
}

// Legacy retired GitHub CVE / secret-scan drafts (#14716): preserves Art. 14
// ID + severity masking (never renders draft-preview-body) and routes directly
// to /discard rather than the dead /send -> Settings -> Scope grants loop.
function RetiredGitHubAlertCard({
  id,
  source,
  sourceRef,
  owningDomain,
  draftPreview,
  urgency,
}: TodayCardProps) {
  const [archived, setArchived] = useState(false);
  const [discardError, setDiscardError] = useState<string | null>(null);
  const refreshToday = useRefreshToday();
  const parsed = parseCveHeader(draftPreview);

  const { run: onDiscard, pending: isDiscarding } = usePendingAction(
    async () => {
      setArchived(true);
      setDiscardError(null);
      try {
        const res = await fetch(`/api/dashboard/today/${id}/discard`, {
          method: "POST",
          signal: AbortSignal.timeout(PENDING_WATCHDOG_MS),
        });
        if (res.status === 200) {
          refreshToday(id);
        } else {
          setArchived(false);
          const { copy, handled } = await failureCopy(
            res,
            "Discard",
            ALREADY_APPROVED_RETIRED_DISCARD_COPY,
          );
          setDiscardError(copy);
          if (handled) refreshToday();
        }
      } catch {
        setArchived(false);
        setDiscardError("Discard failed — network error");
      }
    },
  );

  if (archived) return null;

  return (
    <article
      data-message-id={id}
      data-source={source}
      data-source-ref={sourceRef ?? ""}
      data-urgency={urgency}
      className="mb-3 rounded-none border border-soleur-border-default bg-soleur-bg-surface-1 p-4"
    >
      <header className="mb-2 flex items-center justify-between gap-2 text-xs uppercase tracking-wide text-soleur-text-secondary">
        <span>
          {owningDomain} • {source}
        </span>
        <span data-urgency-label={urgency}>{urgency}</span>
      </header>

      <div
        data-testid="today-card-cve"
        className="mb-2 flex flex-wrap items-center gap-2 text-sm"
      >
        <span
          data-testid="cve-id"
          className="break-all font-mono text-soleur-text-primary"
        >
          {parsed.id}
        </span>
        <span
          data-testid="severity-badge"
          className="rounded-none bg-red-100 px-2 py-0.5 text-xs uppercase tracking-wide text-red-800 dark:bg-red-900/40 dark:text-red-200"
        >
          {parsed.severity}
        </span>
      </div>

      <p
        data-testid="legacy-cve-retired-notice"
        className="mb-3 text-xs text-soleur-text-secondary"
      >
        {RETIRED_GITHUB_ALERT_NOTICE}
      </p>

      {discardError ? (
        <p
          className="mb-2 text-xs text-red-700 dark:text-red-400"
          role="alert"
        >
          {discardError}
        </p>
      ) : null}

      <div className="flex flex-wrap gap-2">
        <Button
          variant="outlined"
          type="button"
          onClick={onDiscard}
          loading={isDiscarding}
          data-action="github-legacy-discard"
          style={SURFACE_ACTION_STYLE}
          className="min-h-[44px] rounded-none"
          aria-label="Discard retired alert"
        >
          Discard
        </Button>
      </div>
    </article>
  );
}

// GitHub: source_ref-driven affordance + render-time redaction for active
// PR / CI / issue drafts. Legacy cve-* / secret-scan-* refs are routed to
// RetiredGitHubAlertCard in TodayCard above.
function GitHubCard({
  id,
  source,
  sourceRef,
  owningDomain,
  draftPreview,
  urgency,
}: TodayCardProps) {
  const button = githubButtonSpec(sourceRef);
  const redactedBody = redactGithubSourcedText(draftPreview, { source: button.redactSource });
  const {
    onSend,
    isPending,
    error,
    acknowledged,
    artifactUrl,
    degraded,
    confirming,
    confirmPending,
    onConfirmTyped,
    onCancelConfirm,
  } = useActionSend({ messageId: id, denyReasonCopy: DENY_REASON_COPY });

  return (
    <article
      data-message-id={id}
      data-source={source}
      data-source-ref={sourceRef ?? ""}
      data-urgency={urgency}
      className="mb-3 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 p-4"
    >
      <header className="mb-2 flex items-center justify-between gap-2 text-xs uppercase tracking-wide text-soleur-text-secondary">
        <span>
          {owningDomain} • {source}
        </span>
        <span data-urgency-label={urgency}>{urgency}</span>
      </header>

      <p
        data-testid="draft-preview-body"
        className="mb-3 whitespace-pre-line text-sm text-soleur-text-primary"
      >
        {redactedBody}
      </p>

      {error ? (
        <p className="mb-2 text-xs text-red-600" role="alert">
          {error}
        </p>
      ) : null}

      <div className="flex flex-wrap gap-2">
        {acknowledged ? (
          degraded ? (
            <AcknowledgedPill artifactUrl={artifactUrl} degraded={degraded} />
          ) : null
        ) : (
          <Button
            variant="gold"
            type="button"
            onClick={onSend}
            loading={isPending}
            data-action="github-handle"
            data-button-label={button.label}
            style={AMBER_ACTION_STYLE}
            className="min-h-[44px] rounded-md text-white"
            aria-label={button.ariaLabel}
          >
            {button.label}
          </Button>
        )}
      </div>

      {acknowledged && !degraded ? (
        <LeaderLoopStatus messageId={id} initialArtifactUrl={artifactUrl} />
      ) : null}

      <TypedConfirmModal
        open={confirming !== null}
        pending={confirmPending}
        error={confirming !== null ? error : null}
        recipientExcerpt={confirming?.recipientExcerpt ?? ""}
        contentExcerpt={confirming?.contentExcerpt ?? ""}
        actionClassLabel={confirming ? humanTitle(confirming.actionClass) : ""}
        tierLabel={confirming?.tier ?? ""}
        actionTargetLabel={githubActionTargetLabel(sourceRef)}
        onCancel={onCancelConfirm}
        onConfirm={onConfirmTyped}
      />
    </article>
  );
}

// Stripe / CFO path — PR-H (#4077) Send/Edit/Discard flow with typed-
// confirm modal for approve_every_time tier. PR-A (#4124) refactor:
// uses the shared `useActionSend()` hook with the
// `onAcknowledgedArchive` callback wired to `setArchived(true)` —
// preserves the pre-PR-A "card disappears on send" behavior. Edit /
// Discard stay local to this component (StripeCard-only affordances).
function StripeCard({
  id,
  source,
  sourceRef,
  owningDomain,
  draftPreview,
  urgency,
}: TodayCardProps) {
  const [archived, setArchived] = useState(false);
  const refreshToday = useRefreshToday();
  const [draft, setDraft] = useState(draftPreview);
  const [editError, setEditError] = useState<string | null>(null);

  const {
    onSend,
    isPending: isPendingSend,
    error: sendError,
    confirming,
    confirmPending,
    onConfirmTyped,
    onCancelConfirm,
  } = useActionSend({
    messageId: id,
    denyReasonCopy: DENY_REASON_COPY,
    // Only this card unmounts itself after Send; the GitHub and kb-drift cards stay mounted to show the run
    // (AcknowledgedPill / LeaderLoopStatus), so they must NOT be dropped from the list here.
    onAcknowledgedArchive: () => {
      setArchived(true);
      refreshToday(id);
    },
  });

  // Keep AbortSignal.timeout on both fetches: the hook releases the flag on
  // watchdog but does not abort the zombie fetch — the signal bound is what
  // kills the flight. asyncFn never throws; failures set the local error.
  const { run, pending: isPendingLocal } = usePendingAction(
    async (op: "edit" | "discard", next?: string) => {
      if (op === "edit") {
        try {
          const res = await fetch(`/api/dashboard/today/${id}/edit`, {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ draft_preview: next }),
            signal: AbortSignal.timeout(PENDING_WATCHDOG_MS),
          });
          if (res.status === 200) {
            setDraft(next!);
            return;
          }
          // /edit refuses once an approval row exists (409 draft_already_approved) and answers 403 `forbidden` for a
          // draft that is already handled or not the caller's; any other body keeps the bare status.
          const { copy, handled } = await failureCopy(res, "Edit");
          setEditError(copy);
          if (handled) refreshToday();
        } catch {
          setEditError("Edit failed — network error");
        }
        return;
      }
      setArchived(true);
      setEditError(null);
      try {
        const res = await fetch(`/api/dashboard/today/${id}/discard`, {
          method: "POST",
          // feat-ui-action-feedback: bound the flight — a hung POST would
          // hold pending until the 30s watchdog; the abort bound kills it.
          signal: AbortSignal.timeout(PENDING_WATCHDOG_MS),
        });
        if (res.status === 200) {
          refreshToday(id);
        } else {
          setArchived(false);
          const { copy, handled } = await failureCopy(res, "Discard");
          setEditError(copy);
          if (handled) refreshToday();
        }
      } catch {
        setArchived(false);
        setEditError("Discard failed — network error");
      }
    },
  );

  const isPending = isPendingLocal || isPendingSend;
  const error = sendError ?? editError;

  function onEdit() {
    const next = window.prompt("Edit draft", draft);
    if (next === null) return;
    if (next === draft) return;
    run("edit", next);
  }

  function onDiscard() {
    run("discard");
  }

  if (archived) return null;

  return (
    <article
      data-message-id={id}
      data-source={source}
      data-source-ref={sourceRef ?? ""}
      data-urgency={urgency}
      className="mb-3 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 p-4"
    >
      <header className="mb-2 flex items-center justify-between gap-2 text-xs uppercase tracking-wide text-soleur-text-secondary">
        <span>
          {owningDomain} • {source}
        </span>
        <span data-urgency-label={urgency}>{urgency}</span>
      </header>
      <p
        data-testid="draft-preview-body"
        className="mb-3 whitespace-pre-line text-sm text-soleur-text-primary"
      >
        {draft}
      </p>
      {error ? (
        <p className="mb-2 text-xs text-red-600" role="alert">
          {error}
        </p>
      ) : null}
      <div className="flex flex-wrap gap-2">
        <Button
          variant="gold"
          type="button"
          onClick={onSend}
          loading={isPending}
          data-action="send"
          style={AMBER_ACTION_STYLE}
          className="min-h-[44px] rounded-md text-white"
          aria-label="Send draft"
        >
          Send
        </Button>
        <Button
          variant="outlined"
          type="button"
          onClick={onEdit}
          loading={isPending}
          data-action="edit"
          style={SURFACE_ACTION_STYLE}
          className="min-h-[44px] rounded-md"
          aria-label="Edit draft"
        >
          Edit
        </Button>
        <Button
          variant="ghost"
          type="button"
          onClick={onDiscard}
          loading={isPending}
          data-action="discard"
          style={SURFACE_ACTION_STYLE}
          className="min-h-[44px] rounded-md border border-soleur-border-default"
          aria-label="Discard draft"
        >
          Discard
        </Button>
      </div>
      <TypedConfirmModal
        open={confirming !== null}
        pending={confirmPending}
        error={confirming !== null ? error : null}
        recipientExcerpt={confirming?.recipientExcerpt ?? ""}
        contentExcerpt={confirming?.contentExcerpt ?? ""}
        actionClassLabel={confirming ? humanTitle(confirming.actionClass) : ""}
        tierLabel={confirming?.tier ?? ""}
        onCancel={onCancelConfirm}
        onConfirm={onConfirmTyped}
      />
    </article>
  );
}

