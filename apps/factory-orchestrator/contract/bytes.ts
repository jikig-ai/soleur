/**
 * Byte and record helpers shared by the factory-orchestrator Worker and the factory runner
 * (ADR-352 D4). This module is a leaf of `apps/factory-orchestrator/contract/`: it imports
 * nothing, uses only `TextEncoder` and language built-ins, and runs unchanged under workerd,
 * Bun and Node 24 type stripping. `worker/src/contracts.ts` re-exports every symbol here so
 * existing Worker imports keep resolving.
 */

/** Shared UTF-8 encoder singleton, so hot paths do not allocate one per call. */
export const UTF8_ENCODER = new TextEncoder();

/** Control characters (C0 + C1) and Unicode line/paragraph separators (escape-only form). */
export const CONTROL_OR_SEP_RE = /[\x00-\x1f\x7f-\x9f\u2028\u2029]/;

/**
 * Narrows `value` to a plain string-keyed record: a non-null object that is not an array.
 *
 * @param value - Any value, typically the result of `JSON.parse`.
 * @returns `true` when `value` can be read as `Record<string, unknown>`.
 */
export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/**
 * Encodes bytes as lowercase hexadecimal.
 *
 * @param bytes - The bytes to encode.
 * @returns Two lowercase hex digits per byte; the empty string for no bytes.
 */
export function bytesToHex(bytes: Uint8Array): string {
  let hex = "";
  for (let i = 0; i < bytes.length; i += 1) {
    const b = bytes[i];
    if (b !== undefined) {
      hex += b.toString(16).padStart(2, "0");
    }
  }
  return hex;
}

/**
 * Decodes hexadecimal (either case) into an ArrayBuffer-backed `Uint8Array`.
 *
 * @param hex - An even-length string of hex digits.
 * @returns The decoded bytes, or `null` when `hex` is empty, odd-length or holds a non-hex character.
 */
export function hexToBytes(hex: string): Uint8Array<ArrayBuffer> | null {
  if (hex.length === 0 || hex.length % 2 !== 0 || !/^[0-9a-f]+$/i.test(hex)) {
    return null;
  }
  const out = new Uint8Array(new ArrayBuffer(hex.length / 2));
  for (let i = 0; i < out.length; i += 1) {
    out[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}
