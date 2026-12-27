// Path-free facts about a failed git (or execFile) call, for a report on the MESSAGE path (#8629).
//
// An execFile rejection's `message` and `stderr` carry the argv: for a git-data call that is the store URL
// (`.../<workspace id>.git`, and workspace id === auth.users.id) and the user's namespace
// (`refs/soleur/worktrees/<user id>/`). Neither the e-mail redactor nor the key-based Sentry scrub removes a bare UUID,
// so a report passes `err = null` and spreads these facts into `extra` instead. Never argv, stderr, a message or a path.

export interface GitErrorFacts {
  exitStatus?: number;
  errno?: string;
  signal?: string;
}

/** The exit status, errno code and signal of `err`, each only when it has the expected shape. Never throws. */
export function gitErrorFacts(err: unknown): GitErrorFacts {
  const e = (typeof err === "object" && err !== null ? err : {}) as { code?: unknown; status?: unknown; signal?: unknown };
  const out: GitErrorFacts = {};
  if (typeof e.code === "number") out.exitStatus = e.code;
  else if (typeof e.status === "number") out.exitStatus = e.status;
  if (typeof e.code === "string" && /^E[A-Z0-9_]+$/.test(e.code)) out.errno = e.code;
  if (typeof e.signal === "string" && /^SIG[A-Z0-9]+$/.test(e.signal)) out.signal = e.signal;
  return out;
}

/** The error's class name only (`Error`, `GitDataAuthorizationError`, ...), never its message. */
export function gitErrorName(err: unknown): string {
  return err instanceof Error ? err.name : typeof err;
}
