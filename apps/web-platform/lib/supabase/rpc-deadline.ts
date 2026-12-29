/**
 * A failed query's cause as one short word for a report: its code, `timeout` past a deadline, else `no-code`. Never the
 * message, which can hold data. The client resolves a timeout as an error with an empty code; the message alone names it.
 */
export function queryErrorCode(error: { code?: string; message?: string }): string {
  return error.code || (/^(TimeoutError|AbortError)\b/.test(error.message ?? "") ? "timeout" : "no-code");
}

/** The bound on the lookups a tenant client and a git-data save wait for after the token mint (#14696). */
const RPC_DEADLINE_MS = 10_000;

/**
 * Give a Supabase query a deadline: supabase-js sets none. Past it, the query answers `{ error }`. The feature check
 * keeps test doubles that return a plain promise working, as in `server/worktree-write-lease.ts`.
 */
export function withRpcDeadline<Q>(query: Q, deadlineMs: number = RPC_DEADLINE_MS): Q {
  const q = query as { abortSignal?: (signal: AbortSignal) => Q };
  return typeof q.abortSignal === "function" ? q.abortSignal(AbortSignal.timeout(deadlineMs)) : query;
}
