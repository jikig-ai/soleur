/**
 * Extract the Inngest event id (set on every sent and scheduled event), else
 * the run id, else `"unknown"` — ties a manual trigger to its Better Stack
 * WARN summary line. Kept in its own pure leaf (zero host-local imports) so
 * portable crons can share it without widening `_cron-shared.ts`'s
 * `PORTABLE_SAFE_SHARED_EXPORTS`.
 */
export function eventIdOf(
  event: { readonly id?: unknown } | undefined,
  runId: string | undefined,
): string {
  const id = event?.id;
  if (typeof id === "string" && id) return id;
  return runId || "unknown";
}
