/**
 * Stage 0 Spike S4 (#9846) — Hardened 4-byte uint32BE length-prefixed UTF-8 JSON codec.
 *
 * Transport-neutral core: imports ONLY `./protocol` (enforced by Guard 1).
 * Pre-allocation 4 MiB cap, zero-length reject, bounded chunk queue, latched failed state,
 * fatal UTF-8 TextDecoder, and strict EOF truncation check.
 */
import { MAX_FRAME_BYTES, ProtocolFrameError } from "./protocol";

const HEADER_BYTES = 4;
const MAX_QUEUED_BYTES = 2 * (MAX_FRAME_BYTES + HEADER_BYTES);
const UTF8_FATAL = new TextDecoder("utf-8", { fatal: true });

export interface DecodedFrame {
  readonly payload: unknown;
  readonly byteLength: number;
}

export function encodeFrame(payload: unknown, maxFrameBytes: number = MAX_FRAME_BYTES): Buffer {
  const json = JSON.stringify(payload);
  if (typeof json !== "string") {
    throw new ProtocolFrameError("invalid_json", "Cannot serialize undefined or non-JSON frame payload");
  }
  const body = Buffer.from(json, "utf8");
  if (body.byteLength === 0) {
    throw new ProtocolFrameError("zero_length", "Refusing to encode zero-length frame");
  }
  if (body.byteLength > maxFrameBytes) {
    throw new ProtocolFrameError(
      "frame_too_large",
      `Outbound frame ${body.byteLength} bytes exceeds hard cap ${maxFrameBytes}`,
    );
  }
  const header = Buffer.allocUnsafe(HEADER_BYTES);
  header.writeUInt32BE(body.byteLength, 0);
  return Buffer.concat([header, body], HEADER_BYTES + body.byteLength);
}

export class FrameDecoder {
  private readonly maxFrameBytes: number;
  private readonly maxQueuedBytes: number;
  private chunks: Buffer[] = [];
  private offset = 0;
  private totalBytes = 0;
  private failed = false;
  private failError: ProtocolFrameError | null = null;

  constructor(maxFrameBytes: number = MAX_FRAME_BYTES) {
    this.maxFrameBytes = maxFrameBytes;
    this.maxQueuedBytes = Math.min(MAX_QUEUED_BYTES, 2 * (maxFrameBytes + HEADER_BYTES));
  }

  public get isFailed(): boolean {
    return this.failed;
  }

  public get bufferedBytes(): number {
    return this.totalBytes;
  }

  private fail(err: ProtocolFrameError): never {
    this.failed = true;
    this.failError = err;
    this.chunks = [];
    this.offset = 0;
    this.totalBytes = 0;
    throw err;
  }

  private peekHeaderUint32BE(): number {
    const first = this.chunks[0];
    if (first && first.length - this.offset >= HEADER_BYTES) {
      return first.readUInt32BE(this.offset);
    }
    const header = Buffer.allocUnsafe(HEADER_BYTES);
    let copied = 0;
    let idx = 0;
    let pos = this.offset;
    while (copied < HEADER_BYTES) {
      const chunk = this.chunks[idx];
      const take = Math.min(HEADER_BYTES - copied, chunk.length - pos);
      chunk.copy(header, copied, pos, pos + take);
      copied += take;
      idx += 1;
      pos = 0;
    }
    return header.readUInt32BE(0);
  }

  private consumeBytes(count: number): Buffer {
    const first = this.chunks[0];
    if (first && first.length - this.offset >= count) {
      const slice = first.subarray(this.offset, this.offset + count);
      this.offset += count;
      this.totalBytes -= count;
      if (this.offset === first.length) {
        this.chunks.shift();
        this.offset = 0;
      }
      return slice;
    }
    const out = Buffer.allocUnsafe(count);
    let written = 0;
    while (written < count) {
      const chunk = this.chunks[0];
      const avail = chunk.length - this.offset;
      const take = Math.min(count - written, avail);
      chunk.copy(out, written, this.offset, this.offset + take);
      written += take;
      this.offset += take;
      this.totalBytes -= take;
      if (this.offset === chunk.length) {
        this.chunks.shift();
        this.offset = 0;
      }
    }
    return out;
  }

  public push(chunk: Buffer): DecodedFrame[] {
    if (this.failed) {
      throw this.failError ?? new ProtocolFrameError("invalid_json", "FrameDecoder is latched failed");
    }
    if (chunk.length === 0) {
      return [];
    }
    if (this.totalBytes + chunk.length > this.maxQueuedBytes) {
      this.fail(
        new ProtocolFrameError(
          "buffer_overflow",
          `Decoder queued bytes ${this.totalBytes + chunk.length} exceed hard ceiling ${this.maxQueuedBytes}`,
        ),
      );
    }
    this.chunks.push(chunk);
    this.totalBytes += chunk.length;

    const frames: DecodedFrame[] = [];
    while (this.totalBytes >= HEADER_BYTES) {
      const frameLen = this.peekHeaderUint32BE();
      if (frameLen === 0) {
        this.fail(new ProtocolFrameError("zero_length", "Received zero-length frame header"));
      }
      if (frameLen > this.maxFrameBytes) {
        this.fail(
          new ProtocolFrameError(
            "frame_too_large",
            `Inbound frame header declares ${frameLen} bytes, exceeding hard cap ${this.maxFrameBytes}`,
          ),
        );
      }
      if (this.totalBytes < HEADER_BYTES + frameLen) {
        break;
      }
      // Consume 4-byte header then exact payload bytes.
      this.consumeBytes(HEADER_BYTES);
      const raw = this.consumeBytes(frameLen);

      let text: string;
      try {
        text = UTF8_FATAL.decode(raw);
      } catch {
        this.fail(new ProtocolFrameError("invalid_utf8", "Inbound frame contains invalid UTF-8 byte sequence"));
      }

      let parsed: unknown;
      try {
        parsed = JSON.parse(text);
      } catch {
        this.fail(new ProtocolFrameError("invalid_json", "Inbound frame payload is not valid JSON"));
      }

      frames.push({ payload: parsed, byteLength: frameLen });
    }
    return frames;
  }

  public assertCleanEof(): void {
    if (this.failed) {
      throw this.failError ?? new ProtocolFrameError("invalid_json", "FrameDecoder is latched failed");
    }
    if (this.totalBytes > 0) {
      this.fail(
        new ProtocolFrameError(
          "truncated_eof",
          `Transport reached EOF with ${this.totalBytes} trailing bytes of an incomplete frame`,
        ),
      );
    }
  }
}
