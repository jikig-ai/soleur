/**
 * The only parts of a caught error that the egress chain's cleanup events and the dispatcher's broker fault events send
 * (#11637 PR-3b2; CLO L6, L22, L30): the errno name, filtered to its shape, and a closed error class. Never the message, the
 * `name` or the constructor's name: each can carry a workspace path.
 */

/** An error's errno name (`EACCES`, `ERR_FS_EISDIR`), or null for anything not errno-shaped (CLO L6, L22). */
export function errnoCode(err: unknown): string | null {
  const code = (err as NodeJS.ErrnoException | null | undefined)?.code;
  return typeof code === "string" && /^[A-Z0-9_]{1,32}$/.test(code) ? code : null;
}

export type ErrorClass = "Error" | "TypeError" | "RangeError" | "SystemError" | "other";

/**
 * A caught error's class as a closed literal (CLO L30). `TypeError` and `RangeError` by `instanceof`; Node's `SystemError` by
 * its exact constructor name (it is not exported); any other `Error` is `Error`; a non-Error throw is `other`. The value
 * returned is always one of the literals here, never a string read from the error.
 */
export function errorClass(err: unknown): ErrorClass {
  try {
    if (err instanceof TypeError) return "TypeError";
    if (err instanceof RangeError) return "RangeError";
    if (typeof err === "object" && err !== null && (err as { constructor?: { name?: unknown } }).constructor?.name === "SystemError") return "SystemError";
    if (err instanceof Error) return "Error";
  } catch {
    // A hostile throw (a throwing getter or proxy trap): no class.
  }
  return "other";
}
