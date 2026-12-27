import { createHmac } from "node:crypto";
import { describe, expect, it, vi } from "vitest";
import {
  MAX_WEBHOOK_BODY_BYTES,
  readBoundedBody,
  verifyWebhookSignature,
  type ReadBoundedBodyResult,
} from "@/server/webhooks/verify-signature";

const SECRET = "synthesized-webhook-secret";
const URL = "https://example.test/api/webhooks/github";

function sign(rawBody: Buffer, secret = SECRET): string {
  return `sha256=${createHmac("sha256", secret).update(rawBody).digest("hex")}`;
}

function readerFromChunks(chunks: Uint8Array[]) {
  const remaining = [...chunks];
  const read = vi.fn(async () => {
    const value = remaining.shift();
    return value === undefined
      ? { done: true as const, value: undefined }
      : { done: false as const, value };
  });
  const cancel = vi.fn(async () => undefined);
  return { read, cancel };
}

function requestWithReader(
  reader: ReturnType<typeof readerFromChunks>,
  contentLength?: string,
): Request {
  const headers = new Headers();
  if (contentLength !== undefined) headers.set("content-length", contentLength);
  return {
    headers,
    body: { getReader: () => reader },
  } as unknown as Request;
}

function streamRequest(chunks: Uint8Array[], contentLength?: string): Request {
  let index = 0;
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      const chunk = chunks[index];
      index += 1;
      if (chunk === undefined) controller.close();
      else controller.enqueue(chunk);
    },
  });
  const headers = new Headers();
  if (contentLength !== undefined) headers.set("content-length", contentLength);
  return new Request(URL, {
    method: "POST",
    headers,
    body: stream,
    // @ts-expect-error -- undici requires duplex for a ReadableStream body.
    duplex: "half",
  });
}

describe("verifyWebhookSignature", () => {
  it("accepts the published HMAC-SHA256 test vector", () => {
    const rawBody = Buffer.from("The quick brown fox jumps over the lazy dog");
    const header =
      "sha256=f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8";
    expect(verifyWebhookSignature(rawBody, header, "key")).toBe(true);
  });

  it("signs the exact Buffer bytes rather than a decoded string", () => {
    const rawBody = Buffer.from([0x00, 0xff, 0x80, 0x41, 0xc3, 0xa9]);
    const decodedCopy = Buffer.from(rawBody.toString("utf8"));

    expect(verifyWebhookSignature(rawBody, sign(rawBody), SECRET)).toBe(true);
    expect(verifyWebhookSignature(rawBody, sign(decodedCopy), SECRET)).toBe(false);
  });

  it("rejects a signature made with a different secret or body", () => {
    const rawBody = Buffer.from('{"synthesized":true}');
    expect(verifyWebhookSignature(rawBody, sign(rawBody, "wrong-secret"), SECRET)).toBe(false);
    expect(verifyWebhookSignature(rawBody, sign(Buffer.from("altered")), SECRET)).toBe(false);
  });

  it.each([
    null,
    "",
    "sha256=",
    "sha1=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    "SHA256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    "sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde",
    "sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0",
    "sha256=գ123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    " sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    "sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef ",
  ])("returns false for a missing or malformed header: %s", (header) => {
    expect(verifyWebhookSignature(Buffer.from("body"), header, SECRET)).toBe(false);
  });
});

describe("readBoundedBody", () => {
  it("exports the shared 1 MiB cap", () => {
    expect(MAX_WEBHOOK_BODY_BYTES).toBe(1_048_576);
  });

  it("rejects a declared Content-Length above the cap before touching the stream", async () => {
    const getReader = vi.fn();
    const request = {
      headers: new Headers({ "content-length": "11" }),
      body: { getReader },
    } as unknown as Request;

    expect(await readBoundedBody(request, 10)).toEqual({ ok: false, reason: "too_large" });
    expect(getReader).not.toHaveBeenCalled();
  });

  it.each(["", "not-a-number", "-1", "1.5", "+1", "0x10", "Infinity"])(
    "maps invalid declared Content-Length %j to read_failed without reading",
    async (contentLength) => {
      const getReader = vi.fn();
      const request = {
        headers: new Headers({ "content-length": contentLength }),
        body: { getReader },
      } as unknown as Request;

      expect(await readBoundedBody(request, 10)).toEqual({ ok: false, reason: "read_failed" });
      expect(getReader).not.toHaveBeenCalled();
    },
  );

  it("cancels an undeclared stream on overflow, stops reading, and never returns a truncated body", async () => {
    const reader = readerFromChunks([
      new Uint8Array(6).fill(0x61),
      new Uint8Array(6).fill(0x62),
      new Uint8Array(6).fill(0x63),
    ]);

    expect(await readBoundedBody(requestWithReader(reader), 10)).toEqual({
      ok: false,
      reason: "too_large",
    });
    expect(reader.read).toHaveBeenCalledTimes(2);
    expect(reader.cancel).toHaveBeenCalledTimes(1);
  });

  it("does not let an understated Content-Length bypass the actual-byte cap", async () => {
    const reader = readerFromChunks([new Uint8Array(6), new Uint8Array(6)]);

    expect(await readBoundedBody(requestWithReader(reader, "1"), 10)).toEqual({
      ok: false,
      reason: "too_large",
    });
    expect(reader.cancel).toHaveBeenCalledTimes(1);
  });

  it("does not truncate a valid body when Content-Length is understated", async () => {
    const expected = Buffer.from([0x00, 0xff, 0x80, 0x41, 0xc3, 0xa9]);
    const reader = readerFromChunks([expected.subarray(0, 3), expected.subarray(3)]);

    const result: ReadBoundedBodyResult = await readBoundedBody(
      requestWithReader(reader, "1"),
      expected.length,
    );
    expect(result).toEqual({ ok: true, body: expected });
    expect(reader.cancel).not.toHaveBeenCalled();
  });

  it("returns every byte across chunks when the body is exactly at the 1 MiB cap", async () => {
    const expected = Buffer.alloc(MAX_WEBHOOK_BODY_BYTES, 0x61);
    const midpoint = MAX_WEBHOOK_BODY_BYTES / 2;
    const reader = readerFromChunks([
      expected.subarray(0, midpoint),
      expected.subarray(midpoint),
    ]);

    const result = await readBoundedBody(
      requestWithReader(reader, String(MAX_WEBHOOK_BODY_BYTES)),
      MAX_WEBHOOK_BODY_BYTES,
    );
    expect(result.ok).toBe(true);
    if (result.ok) {
      expect(Buffer.isBuffer(result.body)).toBe(true);
      expect(result.body.length).toBe(MAX_WEBHOOK_BODY_BYTES);
      expect(result.body.equals(expected)).toBe(true);
    }
  });

  it("accepts both a null body and an empty stream", async () => {
    const requests = [
      new Request(URL, { method: "POST" }),
      streamRequest([]),
    ];

    for (const request of requests) {
      const result = await readBoundedBody(request, MAX_WEBHOOK_BODY_BYTES);
      expect(result).toEqual({ ok: true, body: Buffer.alloc(0) });
    }
  });

  it("maps a stream failure after a partial chunk to read_failed", async () => {
    const reader = readerFromChunks([]);
    reader.read
      .mockResolvedValueOnce({ done: false, value: new Uint8Array([0x61]) })
      .mockRejectedValueOnce(new Error("synthesized stream failure"));

    expect(await readBoundedBody(requestWithReader(reader), 10)).toEqual({
      ok: false,
      reason: "read_failed",
    });
  });

  it("counts bytes, not UTF-16 units, for 1 MiB of three-byte characters", async () => {
    const raw = "€".repeat(MAX_WEBHOOK_BODY_BYTES);
    const bytes = new TextEncoder().encode(raw);
    expect(raw.length).toBe(MAX_WEBHOOK_BODY_BYTES);
    expect(bytes.byteLength).toBe(3 * MAX_WEBHOOK_BODY_BYTES);

    const request = streamRequest([
      bytes.subarray(0, MAX_WEBHOOK_BODY_BYTES),
      bytes.subarray(MAX_WEBHOOK_BODY_BYTES),
    ]);
    expect(await readBoundedBody(request, MAX_WEBHOOK_BODY_BYTES)).toEqual({
      ok: false,
      reason: "too_large",
    });
  });
});
