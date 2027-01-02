/**
 * Pure state derivation for the durable approval card (#4672, wireframes 04, 05, 07). One function maps what the
 * server told the client (status, whether the agent is still inside its wait, the reply to this viewer's own decide,
 * the viewer's role) to exactly one of eleven card states. Kept free of React so the whole matrix is unit-testable and so
 * the chat card and the away-user landing page share one definition of what a status means. They differ in
 * `agentWaiting`: the chat card gets it from the server (a live waiter exists in the agent process), or `false` from the chat
 * hook when the socket was down; the landing page has no live socket and always passes `false`. So neither can claim that the
 * agent is continuing when nobody knows (the card's `agentWaitUnknown` then picks the neutral texts).
 *
 * Honesty rules baked in (single-user-incident class):
 *   - `released` is reachable only from `consumed` (server truth: the agent's repeat was let through), or from
 *     `approved` while the server says the agent is still waiting. An approved request nobody is waiting on is
 *     `approved_late`: the card tells the Owner to ask again (or, with the wait not known, when to ask again) and never claims the agent is continuing.
 *   - No state claims an outcome (sent, ran, executed, delivered): slice 1 records only a release.
 *   - Details removed wins over every status: with no stored text there is nothing to approve.
 *   - An approved, unconsumed request can be revoked by its Owner (`deny` on an approved row): the result is `revoked`.
 */

import { AGENT_WAIT_MINUTES } from "@/lib/approval-copy";
import type { LegalCardStateWire, LegalChoiceWire } from "@/lib/legal-acceptance-wire";
import type { ApprovalDecideOutcomeWire, ApprovalDecisionWire, ApprovalWireStatus } from "@/lib/types";

export { AGENT_WAIT_MINUTES };

export type ApprovalCardState =
  | "pending_owner"
  | "pending_member"
  | "released"
  | "approved_late"
  | "denied"
  | "revoked"
  | "expired"
  | "expired_after_approval"
  | "already_decided"
  | "conversation_closed"
  | "details_removed";

export interface ApprovalCardStateInput {
  status: ApprovalWireStatus;
  viewerRole: "owner" | "member";
  /** True while the agent is inside its in-session wait. The server's word on the chat card, `false` when it is not known; always false on the landing page. */
  agentWaiting: boolean;
  /** The server's reply to THIS viewer's own decide, when there was one. */
  decideOutcome?: ApprovalDecideOutcomeWire;
  /** The stored action text was removed by the retention scrub (or never verifiable): no details, no buttons. */
  detailsRemoved?: boolean;
  /** Approved, then expired unused. The landing page knows it from the row; the chat when it saw the approval or a decide answer says so. */
  expiredAfterApproval?: boolean;
  /** A rejected request that was an approval an Owner took back (landing/inbox only; the live wire says `revoked` as an outcome). */
  revoked?: boolean;
}

export function deriveApprovalCardState(i: ApprovalCardStateInput): ApprovalCardState {
  // `stale` (AP409) and `broker_off` (#11637 PR-3b2, AC-B16: the credential broker is off for the workspace) record nothing:
  // they fall through to the row's own status (still `pending`), and the card itself hides Approve for them.
  if (i.detailsRemoved) return "details_removed";
  if (i.decideOutcome === "closed") return "conversation_closed";
  // Before the outcomes: whoever approved it, and whatever this viewer's click was answered, the approval lapsed unused.
  if (i.status === "expired" && i.expiredAfterApproval) return "expired_after_approval";
  // A conflict on a request that was meanwhile used is not a lost race the Owner needs explained: it was released.
  if (i.decideOutcome === "conflict" && i.status !== "consumed") return "already_decided";
  if (i.decideOutcome === "already_decided") return "already_decided";
  if (i.decideOutcome === "revoked" && i.status === "rejected") return "revoked";
  switch (i.status) {
    case "rejected":
      return i.revoked ? "revoked" : "denied";
    case "consumed":
      return "released";
    case "approved":
      return i.agentWaiting ? "released" : "approved_late";
    case "expired":
      return "expired";
    case "pending":
      return i.viewerRole === "owner" ? "pending_owner" : "pending_member";
  }
}

/**
 * A revoke that lost the race to the agent's repeat: the Owner tapped Revoke on an approved request, but the row had
 * meanwhile been consumed, so the server answers `conflict` with status `consumed`. The same pair is also what a second
 * Owner gets by tapping Approve on a pending card whose row was decided and used meanwhile, so the status pair alone
 * proves nothing: the copy is gated on the decision THIS card actually sent (`deny` is the revoke on an approved row).
 */
export function isRevokeTooLate(
  status: ApprovalWireStatus,
  decideOutcome: ApprovalDecideOutcomeWire | undefined,
  sentDecision: ApprovalDecisionWire | null | undefined,
): boolean {
  return status === "consumed" && decideOutcome === "conflict" && sentDecision === "deny";
}

/** States in which the Owner can still decide (the only states that render Approve and Deny). */
export function isDecidable(state: ApprovalCardState, viewerRole: "owner" | "member"): boolean {
  return state === "pending_owner" && viewerRole === "owner";
}

/**
 * States in which the Owner can take an approval back: the request is approved and the agent has not used it yet.
 * `released` also covers a consumed row, so the status is checked as well: a used approval cannot be revoked.
 */
export function isRevocable(state: ApprovalCardState, status: ApprovalWireStatus, viewerRole: "owner" | "member"): boolean {
  return viewerRole === "owner" && status === "approved" && (state === "released" || state === "approved_late");
}

/**
 * The pending request older than a newer pending request for the same conversation and tool shows a render-time banner
 * (wireframe 04L): parallel same-tool calls are legitimate, so nothing is superseded, the older card stays decidable and
 * always shows its own exact action.
 */
type BannerMessage = {
  type?: string;
  approvalId?: string;
  toolName?: string;
  conversationId?: string;
  status?: string;
  view?: { vend?: { targets: string[] }; merge?: { repo: string; number: number } } | null;
};

/**
 * A credential vend card is compared on what it changes (repository and refs, or repository, method and path), not on the
 * tool name alone: every vend card shares one name, and an unrelated push must not mark this one as superseded (plan item 3).
 * CTO F59: the first target (the repository) is compared as is, the rest as a SET (refs in another update order, or listed
 * twice, are the same target), never as ordered arrays. A merge card is compared on its pull request (#14893).
 */
function sameRequestTarget(a: BannerMessage, b: BannerMessage): boolean {
  const ma = a.view?.merge;
  const mb = b.view?.merge;
  if (ma || mb) return ma?.repo === mb?.repo && ma?.number === mb?.number;
  const ta = a.view?.vend?.targets;
  const tb = b.view?.vend?.targets;
  if (!ta && !tb) return true;
  if (!ta || !tb) return false;
  const setOf = (t: string[]) => [...new Set(t.slice(1))].sort();
  const sa = setOf(ta);
  const sb = setOf(tb);
  return ta[0] === tb[0] && sa.length === sb.length && sa.every((t, i) => t === sb[i]);
}

export function hasNewerPendingRequest(messages: ReadonlyArray<BannerMessage>, index: number): boolean {
  const me = messages[index];
  if (!me || me.type !== "approval_request" || me.status !== "pending") return false;
  for (let j = index + 1; j < messages.length; j++) {
    const m = messages[j];
    if (
      m.type === "approval_request" &&
      m.status === "pending" &&
      m.toolName === me.toolName &&
      m.conversationId === me.conversationId &&
      m.approvalId !== me.approvalId &&
      sameRequestTarget(me, m)
    ) {
      return true;
    }
  }
  return false;
}

// Characters that render as nothing, render identically to something else, or reorder what is around them. A denylist
// of general categories plus the named gaps the categories miss:
//   - \p{Cf} format characters: bidi embedding/override/isolate controls (U+202A-202E, U+2066-2069), the Arabic letter
//     mark (U+061C), zero-width and directional marks (U+200B-200F), the word joiner and invisible operators
//     (U+2060-2064), the soft hyphen (U+00AD), the Mongolian vowel separator (U+180E), the BOM (U+FEFF), the tag
//     characters (U+E0001, U+E0020-E007F);
//   - \p{Cc} control characters, EXCEPT tab, line feed and a carriage return that is part of CRLF: those are ordinary
//     text in a multi-line body and are never mangled;
//   - \p{Zl} / \p{Zp} (U+2028, U+2029) line and paragraph separators;
//   - non-Cf characters that still render blank or invisibly: variation selectors (U+FE00-FE0F, U+E0100-E01EF), the
//     combining grapheme joiner (U+034F), Hangul fillers (U+115F, U+1160, U+3164, U+FFA0), the Mongolian free variation
//     selectors (U+180B-180D), the braille blank (U+2800), the null notehead (U+1D159) and the Egyptian blanks (U+13441,
//     U+13442);
//   - every other \p{Default_Ignorable_Code_Point} (#13872): code points Unicode says a renderer draws as nothing, most of
//     them unassigned (U+2065, U+FFF0-FFF8, U+E0080 and up) and none of them ordinary text.
// A right-to-left override or a blank look-alike inside a recipient or a branch name can make a different value LOOK
// like the one the Owner expects. Known cost: an emoji written with VS16 (U+FE0F) or a ZWJ sequence is revealed too,
// marker by marker; over-revealing is the safe direction. Written with escapes only, so the source never contains the
// characters themselves (cq-regex-unicode-separators-escape-only). The `u` flag is required for \p{..} and the astral
// ranges. The combining and variation-selector ranges sit in their own single-range classes: ESLint's
// no-misleading-character-class rejects a combining character that follows another member of the SAME class.
const INVISIBLE_RE =
  /[\p{Default_Ignorable_Code_Point}\p{Cf}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069\u061C\u200B-\u200F\u2060-\u2064\u00AD\u180E\uFEFF\u115F\u1160\u3164\uFFA0\u2800\u{1D159}\u{13441}\u{13442}]|[\u{E0000}-\u{E007F}]|[\uFE00-\uFE0F]|[\u{E0100}-\u{E01EF}]|[\u180B-\u180D]|[\u034F]|(?![\t\n]|\r\n)\p{Cc}/gu;

/**
 * Replace invisible direction/zero-width controls with a visible `<U+XXXX>` marker; everything else is untouched. The
 * card never hides or drops them (the bound value is shown exactly); it makes them visible instead. The same helper
 * renders the inbox row title.
 */
export function revealInvisible(text: string): string {
  return text.replace(INVISIBLE_RE, (c) => `<U+${c.codePointAt(0)!.toString(16).toUpperCase().padStart(4, "0")}>`);
}

/** Past this many lines a long block scrolls inside the card with a visible "N more lines" marker (wireframe note 2). */
export const BLOCK_VISIBLE_LINES = 14;

/** A vend card list (push options) longer than this folds behind "Show {n} more lines" (frame 06, AC-A6): never cut without it. */
export const VEND_FOLD_LINES = 12;

// ---------------------------------------------------------------------------------------------------------------------
// Founder legal-acceptance card (#12011 PR-C, ADR-319, wireframe 16). A separate, smaller state machine: the card is
// derived from the founder's `legal_acceptance` rows and the registry entry, never stored. Pure: the caller injects `now`.
// ---------------------------------------------------------------------------------------------------------------------

/** The one fact about a stored row that decides the state. */
export interface LegalRowForState {
  textHash: string;
  choice: LegalChoiceWire;
}

export interface LegalCardStateInput {
  /** The text hash THIS card shows: the registry's current hash for the live card, an older row's hash for a "replaced" card. */
  cardHash: string;
  /** The registry's current hash for the key. */
  currentHash: string;
  /** The registry entry's `valid_until` (YYYY-MM-DD, current through the END of that UTC day) or null. */
  validUntil: string | null;
  /** All of the founder's rows for the key. */
  rows: ReadonlyArray<LegalRowForState>;
  now: Date;
}

/**
 * True once the whole of the `valid_until` day (UTC) has passed. Same rule as `isCurrent` in the server registry
 * (`server/legal-acceptance/canonical.ts`), duplicated on purpose: that module imports node:fs and node:crypto, so this
 * client-safe file cannot import it. Change the two together.
 */
export function legalValidUntilPassed(validUntil: string | null, now: Date): boolean {
  if (validUntil === null) return false;
  const start = Date.parse(`${validUntil}T00:00:00Z`);
  if (Number.isNaN(start)) return false;
  return now.getTime() >= start + 86_400_000;
}

/**
 * Exactly one of six states. A card for an OLDER text (its hash is not the registry's current one) is `replaced` whatever
 * the row says: the answer stays on record as given and the new version needs its own. For the current text a row wins
 * over expiry (an answer outlives `valid_until`); with no row the card is `expired` after `valid_until`, else `pending`.
 */
export function deriveLegalCardState(i: LegalCardStateInput): LegalCardStateWire {
  if (i.cardHash !== i.currentHash) return "replaced";
  const row = i.rows.find((r) => r.textHash === i.currentHash);
  if (row) {
    switch (row.choice) {
      case "accept":
        return "accepted";
      case "decline":
        return "declined";
      case "request_changes":
        return "changes_requested";
    }
  }
  return legalValidUntilPassed(i.validUntil, i.now) ? "expired" : "pending";
}
