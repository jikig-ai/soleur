// feat-repo-connect-block-offer-join — single source of truth for the repo-connect
// outcome codes (409 below; also the 503 quiet-window and 403 identity codes). The PRODUCER (server/repo-connect-guard.ts + the
// app/api/repo/setup route that passes the guard's `code` through) and the CONSUMER
// (components/connect-repo/failed-state.tsx ERROR_COPY keys) both import from here,
// so a rename on either side is a tsc error rather than a silent ERROR_COPY miss that
// renders the generic "Project Setup Failed" copy. This module is isomorphic (plain
// string constants, no server-only imports) so the "use client" failed-state can import it.
//
// CROSS-CHANNEL NOTE: `workspace_switch_required` is ALSO emitted by the WS dispatch
// path (server/cc-dispatcher.ts) with a DIFFERENT payload shape — `{ errorCode,
// switchToWorkspaceId }` over the WebSocket vs this HTTP-409 `{ code, existingWorkspaceId }`.
// They are distinct transport contracts for the same concept; do NOT assume the
// payloads are interchangeable. If/when an agent (Concierge/MCP) connect-flow entry
// point is added, unify the two contracts (and expose an agent-callable switch
// primitive — the switch ACTION currently lives only in the React component).
export const REPO_CONNECT_BLOCKED_CODE = "repo_connect_blocked" as const;
export const WORKSPACE_SWITCH_REQUIRED_CODE = "workspace_switch_required" as const;

// #8211 quiet-window: POST /api/repo/setup and /api/repo/create answer 503 with this `code` while the
// new-sessions-paused kill-switch is on. The connect-repo page maps it to calm "try again in a few
// minutes" copy instead of the generic "Project Setup Failed" (review P2).
export const QUIET_WINDOW_CODE = "quiet_window" as const;

// POST /api/repo/install answers 403 with this `code` when the caller has no verified GitHub login
// (no GitHub identity and no OAuth-resolved `users.github_username`). The connect-repo page maps it
// to the "Continue with GitHub" (github_resolve) state; every other refusal stays "interrupted".
export const GITHUB_IDENTITY_REQUIRED_CODE = "github_identity_required" as const;

export const INSTALLATION_NOT_BOUND_CODE = "installation_not_bound" as const;
export const INSTALLATION_NOT_BOUND_ERROR =
  "This GitHub installation can't be connected to your account.";

/**
 * Returned by `POST /api/repo/eligibility` when the caller is deterministically
 * ineligible for the customer GitHub App BEFORE being redirected to GitHub.
 */
export const CONNECT_NOT_ELIGIBLE_CODE = "connect_not_eligible" as const;

/**
 * Returned by `POST /api/repo/eligibility` (`403`) when the authenticated caller
 * is a non-owner member of the active workspace (distinct from Beta refusal and
 * CSRF/proxy `403`s).
 */
export const WORKSPACE_OWNER_REQUIRED_CODE = "workspace_owner_required" as const;

/** True when `code` represents an account-level Beta Tester eligibility refusal. */
export function isAccountIneligibleCode(
  code: string | null | undefined,
): code is typeof INSTALLATION_NOT_BOUND_CODE | typeof CONNECT_NOT_ELIGIBLE_CODE {
  return (
    code === INSTALLATION_NOT_BOUND_CODE || code === CONNECT_NOT_ELIGIBLE_CODE
  );
}

export const REPO_CREATE_UNAVAILABLE_CODE = "repo_create_unavailable" as const;

// POST /api/repo/setup and /api/repo/create answer 403 with this `code` when the caller's GitHub account
// cannot connect (or create) the repository: no write permission on it, the Soleur GitHub App does not
// cover it, (create) the caller cannot administer the account the App is installed on, or (setup) a
// transient GitHub fault while checking a covering installation. One code for
// every such refusal, so the response never says which condition failed. The connect-repo page maps it
// to the "choose a different repository" copy; the reconnect card shows its access-denied state.
export const REPO_ACCESS_DENIED_CODE = "repo_access_denied" as const;
