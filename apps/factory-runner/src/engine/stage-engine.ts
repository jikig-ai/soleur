/**
 * The stage engine seam (ADR-352 D1). v1 ships one engine, `synthetic`; the real engine is a
 * later production-authorization gate. An engine receives only the opKey, its private
 * workspace directory and an abort signal: never a raw tenant id, a body or a credential.
 */

/** Input to one stage run. */
export interface StageEngineInput {
  /** The stage's opKey (also the synthetic engine's only content). */
  readonly opKey: string;
  /** A fresh, empty directory owned by this stage (`<workspaceRoot>/<sha256(opsKeyId(key))>`, one per attempt; see `workspaceDirFor`). */
  readonly workspaceDir: string;
  /** Aborted on timeout kill, purge, a terminal callback answer or shutdown. */
  readonly signal: AbortSignal;
}

/** A successful stage result. */
export interface StageEngineResult {
  /** 40-character lowercase hex commit id. */
  readonly headSha: string;
}

/** An engine. `run` rejects on failure and with an `AbortError` once `signal` aborts. */
export interface StageEngine {
  readonly name: string;
  run(input: StageEngineInput): Promise<StageEngineResult>;
}

/**
 * Throws the signal's abort as a DOMException named `AbortError` when `signal` is aborted.
 *
 * @param signal - The stage signal.
 */
export function throwIfAborted(signal: AbortSignal): void {
  if (signal.aborted) throw new DOMException("stage aborted", "AbortError");
}

/**
 * Narrows an error to an abort by its `name` (plan "Promise handling").
 *
 * @param err - Any thrown value.
 * @returns `true` for an `AbortError` or `TimeoutError`.
 */
export function isAbortError(err: unknown): boolean {
  if (typeof err !== "object" || err === null) return false;
  const name: unknown = Reflect.get(err, "name");
  return name === "AbortError" || name === "TimeoutError";
}
