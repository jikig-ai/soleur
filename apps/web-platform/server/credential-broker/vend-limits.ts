/**
 * Bounds of the credential vend path (#11637 PR-3a, plan P7, AC-A9). An import-free leaf so PR-3b's approval hook reads the
 * same numbers as the decision.
 *
 * - The body cap: one approval binds one REST body by its SHA-256, and the hook must read the whole body to hash it, so a
 *   body over the cap is refused (`body-too-large`) before any approval is read. The agent text names "3 MiB".
 * - The RPC deadlines: `decideVend` gives each approval RPC this long, then refuses `approval-unavailable`, so a hung database
 *   call never holds the hook (and the agent's git or HTTP client) open. A consume past its deadline may or may not have spent
 *   the approval; the agent's retry then reads `consume-failed`. `createVendApprovalRequest` gives the create RPC the same
 *   bound (CTO F60): a late create is `approval-unavailable` / `create-timeout`, and the row it may still write is the one
 *   the agent's retry finds.
 * - The flag and web-access re-read deadlines (CTO 2026-12-11, AC-B4): the injector sets no deadline on the transform call and git
 *   has none, so the core's own bound on each per-vend re-read is how long the agent's git can wait silently. Past it the read
 *   refuses as a failed read does (`flag-off` / `read-failed`, `approval-unavailable` / `web-read-failed`): only sooner. The
 *   hook's 30 s channel timeout stays the outer backstop.
 */
export const VEND_BODY_CAP_BYTES = 3 * 1024 * 1024;
export const VEND_LIST_DEADLINE_MS = 3_000;
export const VEND_CONSUME_DEADLINE_MS = 3_000;
export const VEND_CREATE_DEADLINE_MS = 3_000;
export const VEND_FLAG_READ_DEADLINE_MS = 5_000;
export const VEND_WEB_READ_DEADLINE_MS = 5_000;
