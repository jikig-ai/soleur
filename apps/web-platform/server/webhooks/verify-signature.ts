import { createHmac, timingSafeEqual } from "node:crypto";

export const MAX_WEBHOOK_BODY_BYTES = 1_048_576;

export type ReadBoundedBodyResult =
  | { ok: true; body: Buffer }
  | { ok: false; reason: "too_large" | "read_failed" };

const SIGNATURE_HEADER = /^sha256=([0-9a-f]{64})$/;
const DECLARED_LENGTH = /^\d+$/;

export function verifyWebhookSignature(
  rawBody: Buffer,
  header: string | null,
  secret: string,
): boolean {
  const match = header === null ? null : SIGNATURE_HEADER.exec(header);
  if (match === null) return false;

  const received = Buffer.from(match[1], "hex");
  const expected = createHmac("sha256", secret).update(rawBody).digest();
  if (received.length !== expected.length) return false;
  return timingSafeEqual(received, expected);
}

export async function readBoundedBody(
  request: Request,
  maxBytes: number,
): Promise<ReadBoundedBodyResult> {
  const lengthHeader = request.headers.get("content-length");
  if (lengthHeader !== null) {
    if (!DECLARED_LENGTH.test(lengthHeader)) {
      return { ok: false, reason: "read_failed" };
    }
    const declared = Number(lengthHeader);
    if (!Number.isSafeInteger(declared)) {
      return { ok: false, reason: "read_failed" };
    }
    if (declared > maxBytes) return { ok: false, reason: "too_large" };
  }

  if (request.body === null) return { ok: true, body: Buffer.alloc(0) };

  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    const reader = request.body.getReader();
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value === undefined) continue;

      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        return { ok: false, reason: "too_large" };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false, reason: "read_failed" };
  }

  return { ok: true, body: Buffer.concat(chunks, total) };
}
