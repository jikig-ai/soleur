import { createConnection, type Socket } from "node:net";
import {
  OPENCODE_BROKER_FRAME_TYPES,
  OPENCODE_BROKER_PROTOCOL_VERSION,
  createBrokerFrameDecoder,
  encodeBrokerFrame,
} from "./opencode-broker-contract";

export interface OpencodeBrokerClientOptions {
  readonly socketPath: string;
  readonly connectTimeoutMs?: number;
}

export interface BrokerControlRequestInput {
  readonly op: string;
  readonly capabilityToken: string;
  readonly payload: Record<string, unknown>;
  readonly signal?: AbortSignal;
}

export interface BrokerStreamOpenInput {
  readonly capabilityToken: string;
  readonly attemptId: string;
  readonly method: "POST";
  readonly path: string;
  readonly effectDigestSha256: string;
  readonly body: Buffer;
  readonly signal?: AbortSignal;
}

export interface BrokerStreamResponse {
  readonly status: number;
  readonly headers: Record<string, string>;
  readonly body: ReadableStream<Uint8Array>;
}

function writeWithBackpressure(socket: Socket, frame: Buffer): Promise<void> {
  return new Promise((resolve, reject) => {
    if (socket.destroyed) {
      reject(new Error("Broker socket destroyed"));
      return;
    }
    const ok = socket.write(frame, (err) => {
      if (err) reject(err);
    });
    if (ok) {
      resolve();
    } else {
      socket.once("drain", resolve);
    }
  });
}

function assertCapabilityToken(token: string): void {
  if (typeof token !== "string" || token.trim().length < 32) {
    throw new Error("Valid capabilityToken is required for broker UDS requests");
  }
}

/**
 * Sole production UDS client for `opencode.broker.v1` (CTO T43 / ARCH-05).
 * Owns raw Unix socket transport, backpressure, and `AbortSignal` -> `0x08 CANCEL`.
 */
export function createOpencodeBrokerClient(opts: OpencodeBrokerClientOptions) {
  const { socketPath } = opts;

  return {
    async sendControl<TResponse = unknown>(
      input: BrokerControlRequestInput,
    ): Promise<TResponse> {
      assertCapabilityToken(input.capabilityToken);
      if (input.signal?.aborted) {
        throw new Error("Broker control request aborted before connect");
      }

      return new Promise<TResponse>((resolve, reject) => {
        const socket = createConnection({ path: socketPath });
        const decoder = createBrokerFrameDecoder();
        let settled = false;

        const finish = (err: Error | null, value?: TResponse) => {
          if (settled) return;
          settled = true;
          input.signal?.removeEventListener("abort", onAbort);
          if (!socket.destroyed) socket.destroy();
          if (err) reject(err);
          else resolve(value as TResponse);
        };

        const onAbort = () => {
          if (!socket.destroyed) {
            socket.write(
              encodeBrokerFrame(
                OPENCODE_BROKER_FRAME_TYPES.CANCEL,
                Buffer.alloc(0),
              ),
            );
          }
          finish(new Error("Broker control request cancelled"));
        };
        input.signal?.addEventListener("abort", onAbort, { once: true });

        socket.on("error", (err) => finish(err));
        socket.on("connect", () => {
          const payload = Buffer.from(
            JSON.stringify({
              protocol: OPENCODE_BROKER_PROTOCOL_VERSION,
              op: input.op,
              capabilityToken: input.capabilityToken,
              payload: input.payload,
            }),
            "utf8",
          );
          void writeWithBackpressure(
            socket,
            encodeBrokerFrame(OPENCODE_BROKER_FRAME_TYPES.CONTROL_REQ, payload),
          ).catch((err: unknown) =>
            finish(err instanceof Error ? err : new Error(String(err))),
          );
        });

        socket.on("data", (chunk: Buffer) => {
          try {
            for (const frame of decoder.push(chunk)) {
              if (frame.frameType === OPENCODE_BROKER_FRAME_TYPES.CONTROL_RES) {
                const parsed = JSON.parse(
                  frame.payload.toString("utf8"),
                ) as TResponse;
                finish(null, parsed);
                return;
              }
              if (frame.frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_ERROR) {
                const errObj = JSON.parse(frame.payload.toString("utf8")) as {
                  code?: string;
                  message?: string;
                };
                finish(
                  new Error(
                    `${errObj.code ?? "broker_error"}: ${errObj.message ?? "Broker error"}`,
                  ),
                );
                return;
              }
            }
          } catch (err) {
            finish(err instanceof Error ? err : new Error(String(err)));
          }
        });

        socket.on("close", () => {
          if (!settled) {
            finish(new Error("Broker socket closed before CONTROL_RES"));
          }
        });
      });
    },

    async openStream(input: BrokerStreamOpenInput): Promise<BrokerStreamResponse> {
      assertCapabilityToken(input.capabilityToken);
      if (input.signal?.aborted) {
        throw new Error("Broker stream aborted before connect");
      }

      return new Promise<BrokerStreamResponse>((resolveHead, rejectHead) => {
        const socket = createConnection({ path: socketPath });
        const decoder = createBrokerFrameDecoder();
        let headResolved = false;
        let streamController: ReadableStreamDefaultController<Uint8Array> | null =
          null;
        const pendingChunks: Uint8Array[] = [];
        let streamClosed = false;

        const sendCancelAndDestroy = () => {
          if (!socket.destroyed) {
            try {
              socket.write(
                encodeBrokerFrame(
                  OPENCODE_BROKER_FRAME_TYPES.CANCEL,
                  Buffer.alloc(0),
                ),
                () => {
                  if (!socket.destroyed) socket.destroy();
                },
              );
            } catch {
              socket.destroy();
            }
          }
        };

        const onAbort = () => {
          sendCancelAndDestroy();
          if (!headResolved) {
            headResolved = true;
            rejectHead(new Error("Broker stream cancelled"));
          } else if (!streamClosed && streamController) {
            streamClosed = true;
            try {
              streamController.error(new Error("Broker stream cancelled"));
            } catch {
              // already closed
            }
          }
        };
        input.signal?.addEventListener("abort", onAbort, { once: true });

        const body = new ReadableStream<Uint8Array>({
          start(controller) {
            streamController = controller;
            while (pendingChunks.length > 0) {
              controller.enqueue(pendingChunks.shift()!);
            }
          },
          pull() {
            if (!socket.destroyed) socket.resume();
          },
          cancel() {
            sendCancelAndDestroy();
          },
        });

        socket.on("error", (err) => {
          input.signal?.removeEventListener("abort", onAbort);
          if (!headResolved) {
            headResolved = true;
            rejectHead(err);
          } else if (!streamClosed && streamController) {
            streamClosed = true;
            streamController.error(err);
          }
        });

        socket.on("connect", () => {
          const openMeta = Buffer.from(
            JSON.stringify({
              protocol: OPENCODE_BROKER_PROTOCOL_VERSION,
              capabilityToken: input.capabilityToken,
              attemptId: input.attemptId,
              method: input.method,
              path: input.path,
              effectDigestSha256: input.effectDigestSha256,
              bodyBase64: input.body.toString("base64"),
            }),
            "utf8",
          );
          void writeWithBackpressure(
            socket,
            encodeBrokerFrame(OPENCODE_BROKER_FRAME_TYPES.STREAM_OPEN, openMeta),
          ).catch((err: unknown) => {
            if (!headResolved) {
              headResolved = true;
              rejectHead(err instanceof Error ? err : new Error(String(err)));
            }
          });
        });

        socket.on("data", (chunk: Buffer) => {
          try {
            for (const frame of decoder.push(chunk)) {
              if (frame.frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_HEAD) {
                const meta = JSON.parse(frame.payload.toString("utf8")) as {
                  status: number;
                  headers: Record<string, string>;
                };
                if (!headResolved) {
                  headResolved = true;
                  resolveHead({
                    status: meta.status,
                    headers: meta.headers ?? {},
                    body,
                  });
                }
              } else if (
                frame.frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_CHUNK
              ) {
                const bytes = new Uint8Array(frame.payload);
                if (streamController) {
                  streamController.enqueue(bytes);
                  if (
                    streamController.desiredSize !== null &&
                    streamController.desiredSize <= 0
                  ) {
                    socket.pause();
                  }
                } else {
                  pendingChunks.push(bytes);
                }
              } else if (
                frame.frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_END
              ) {
                input.signal?.removeEventListener("abort", onAbort);
                if (!streamClosed && streamController) {
                  streamClosed = true;
                  streamController.close();
                }
                if (!socket.destroyed) socket.end();
              } else if (
                frame.frameType === OPENCODE_BROKER_FRAME_TYPES.STREAM_ERROR
              ) {
                input.signal?.removeEventListener("abort", onAbort);
                const errObj = JSON.parse(frame.payload.toString("utf8")) as {
                  code?: string;
                  message?: string;
                };
                const err = new Error(
                  `${errObj.code ?? "broker_error"}: ${errObj.message ?? "Stream failed"}`,
                );
                if (!headResolved) {
                  headResolved = true;
                  rejectHead(err);
                } else if (!streamClosed && streamController) {
                  streamClosed = true;
                  streamController.error(err);
                }
                if (!socket.destroyed) socket.destroy();
              }
            }
          } catch (err) {
            const wrapped = err instanceof Error ? err : new Error(String(err));
            if (!headResolved) {
              headResolved = true;
              rejectHead(wrapped);
            } else if (!streamClosed && streamController) {
              streamClosed = true;
              streamController.error(wrapped);
            }
          }
        });
      });
    },
  };
}
