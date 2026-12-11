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
 * - The revocation budget (CTO 2026-12-11, Guard 7): one per request, started when the interceptor's gate starts its flag read
 *   (or, for a `decideVend` called on its own, when its flag read starts). Every later read or RPC before an inject (the gate's
 *   web-access read, `decideVend`'s flag read, list and consume) runs under min(its own deadline, the time left), and one with
 *   no time left is not called and refuses with its own timeout reason. So no inject is decided more than 4.5 s after the flag
 *   read that let it through began: 30 s flag cache + 0.2 s Flagsmith timeout + 4.5 s = 34.7 s after the flag source answers
 *   off, inside Guard 7's 35 s. The gate's own flag read keeps its 5 s: when it times out the request is refused, never injected.
 * - The create's hook-side deadline: the create never injects, so it is outside the budget, but without its own bound the hook
 *   waited for the channel's 30 s. It is the dispatcher's create deadline plus 2 s, so the dispatcher's own timeout answers
 *   first; past it the core refuses `approval-unavailable` / `create-timeout`, and a row the create may still write is the one
 *   the agent's retry finds (as for F60).
 */
export const VEND_BODY_CAP_BYTES = 3 * 1024 * 1024;
export const VEND_LIST_DEADLINE_MS = 3_000;
export const VEND_CONSUME_DEADLINE_MS = 3_000;
export const VEND_CREATE_DEADLINE_MS = 3_000;
export const VEND_FLAG_READ_DEADLINE_MS = 5_000;
export const VEND_WEB_READ_DEADLINE_MS = 5_000;
export const VEND_REVOCATION_BUDGET_MS = 4_500;
export const VEND_CREATE_HOOK_DEADLINE_MS = VEND_CREATE_DEADLINE_MS + 2_000;
/**
 * The least of the revocation budget that must be left for `decideVend` to call consume (CTO R5, data-integrity P3-1): the
 * dispatcher's `consume_approval` runs to completion once called, so a consume the budget cuts short still spends the
 * approval. With less left, the decision refuses `approval-unavailable` / `consume-timeout` without calling it, and the row
 * stays approved for the agent's retry. (A refusal more, none fewer; no inject moves later.)
 */
export const VEND_CONSUME_MIN_WINDOW_MS = 1_000;
