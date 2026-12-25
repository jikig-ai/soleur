// Zero-import shared leaf for leader-loop constants (OD-08 / #14514, CTO T2).
//
// This module has NO imports on purpose: client components (such as
// components/dashboard/failure-reason-copy.ts -> today-card-state-matrix.ts
// -> leader-loop-status.tsx) and server modules
// (server/inngest/leader-prompts/constants.ts) both import it, so it must
// never pull a server-only or client-only dependency
// (.dependency-cruiser.cjs no-client-to-server-secret-transitive,
// SOLEUR-DEBT #5850).

/**
 * Layer 2 cap (ADR-041): per-spawn best-effort spend limit in REAL cents of
 * the founder's own Anthropic spend — not a token/work budget that happens to
 * be denominated in cents.
 *
 * 260 = $2.60. Raised from the brainstorm-locked $2.00 by ~30% in #5849 for
 * the Opus-4.7 / Sonnet-5 tokenizer. Re-exported from
 * `server/inngest/leader-prompts/constants.ts` and interpolated directly into
 * `components/dashboard/failure-reason-copy.ts` so UI copy cannot drift from
 * the enforced runtime ceiling.
 */
export const PER_SPAWN_COST_CEILING_CENTS = 260;
