/**
 * Stage 0 Spike S4 (#9846) — Hardened 4-byte uint32BE length-prefixed UTF-8 JSON codec.
 *
 * Transport-neutral core: imports ONLY `./protocol` (enforced by Guard 1).
 * Pre-allocation 4 MiB cap (both encode & decode), zero-length reject, amortized-O(1)
 * head-index chunk queue with hard chunk-count cap, latched failed state, fatal UTF-8
 * TextDecoder, and strict EOF truncation check.
 */
import { MAX_FRAME_BYTES, ProtocolFrameError } from "./protocol";

const HEADER_BYTES = 4;
const MAX_QUEUED_BYTES = 2 * (MAX_FRAME_BYTES + HEADER_BYTES);
export const MAX_QUEUED_CHUNKS = 8_192;
const UTF8_FATAL = new TextDecoder("utf-8", { fatal: true });

export interface DecodedFrame {
  readonly payload: unknown;
  readonly byteLength: number;
}

/**
 * Single-allocation frame encoder: measures UTF-8 byteLength BEFORE allocating the buffer,
 * rejects zero-length or oversized frames, and writes header + body into one Buffer.
 */
export function encodeFrame(payload: unknown, maxFrameBytes: number = MAX_FRAME_BYTES): Buffer {
  const json = JSON.stringify(payload);
  if (typeof json !== "string") {
    throw new ProtocolFrameError("invalid_json", "Cannot serialize undefined or non-JSON frame payload");
  }
  const bodyLen = Buffer.byteLength(json, "utf8");
  if (bodyLen === 0) {
    throw new ProtocolFrameError("zero_length", "Refusing to encode zero-length frame");
  }
  if (bodyLen > maxFrameBytes) {
    throw new ProtocolFrameError(
      "frame_too_large",
      `Outbound frame ${bodyLen} bytes exceeds hard cap ${maxFrameBytes}`,
    );
  }
  const out = Buffer.allocUnsafe(HEADER_BYTES + bodyLen);
  out.writeUInt32BE(bodyLen, 0);
  out.write(json, HEADER_BYTES, bodyLen, "utf8");
  return out;
}

export class FrameDecoder {
  private readonly maxFrameBytes: number;
  private readonly maxQueuedBytes: number;
  private readonly maxQueuedChunks: number;
  private chunks: Buffer[] = [];
  private headIndex = 0;
  private offset = 0;
  private totalBytes = 0;
  private failed = false;
  private failError: ProtocolFrameError | null = null;

  constructor(maxFrameBytes: number = MAX_FRAME_BYTES, maxQueuedChunks: number = MAX_QUEUED_CHUNKS) {
    this.maxFrameBytes = maxFrameBytes;
    this.maxQueuedBytes = Math.min(MAX_QUEUED_BYTES, 2 * (maxFrameBytes + HEADER_BYTES));
    this.maxQueuedChunks = maxQueuedChunks;
  }

  public get isFailed(): boolean {
    return this.failed;
  }

  public get bufferedBytes(): number {
    return this.totalBytes;
  }

  private get liveChunkCount(): number {
    return this.chunks.length - this.headIndex;
  }

  private fail(err: ProtocolFrameError): never {
    this.failed = true;
    this.failError = err;
    this.chunks = [];
    this.headIndex = 0;
    this.offset = 0;
    this.totalBytes = 0;
    throw err;
  }

  private compactIfNeeded(): void {
    if (this.totalBytes === 0) {
      this.chunks = [];
      this.headIndex = 0;
      this.offset = 0;
    } else if (this.headIndex > 64 && this.headIndex * 2 >= this.chunks.length) {
      this.chunks = this.chunks.slice(this.headIndex);
      this.headIndex = 0;
    }
  }

  private peekHeaderUint32BE(): number {
    const first = this.chunks[this.headIndex];
    if (first && first.length - this.offset >= HEADER_BYTES) {
      return first.readUInt32BE(this.offset);
    }
    const header = Buffer.allocUnsafe(HEADER_BYTES);
    let copied = 0;
    let idx = this.headIndex;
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

  private static readonly EMPTY_BUFFER = Buffer.alloc(0);

  private consumeBytes(count: number): Buffer {
    const first = this.chunks[this.headIndex];
    if (first && first.length - this.offset >= count) {
      const slice = first.subarray(this.offset, this.offset + count);
      this.offset += count;
      this.totalBytes -= count;
      if (this.offset === first.length) {
        this.chunks[this.headIndex] = FrameDecoder.EMPTY_BUFFER;
        this.headIndex += 1;
        this.offset = 0;
        this.compactIfNeeded();
      }
      return slice;
    }
    const out = Buffer.allocUnsafe(count);
    let written = 0;
    while (written < count) {
      const chunk = this.chunks[this.headIndex];
      const avail = chunk.length - this.offset;
      const take = Math.min(count - written, avail);
      chunk.copy(out, written, this.offset, this.offset + take);
      written += take;
      this.offset += take;
      this.totalBytes -= take;
      if (this.offset === chunk.length) {
        this.chunks[this.headIndex] = FrameDecoder.EMPTY_BUFFER;
        this.headIndex += 1;
        this.offset = 0;
      }
    }
    this.compactIfNeeded();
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
    if (this.liveChunkCount + 1 > this.maxQueuedChunks) {
      this.fail(
        new ProtocolFrameError(
          "buffer_overflow",
          `Decoder queued chunks ${this.liveChunkCount + 1} exceed hard ceiling ${this.maxQueuedChunks}`,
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
