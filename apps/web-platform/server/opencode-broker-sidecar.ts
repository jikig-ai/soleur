import { randomBytes, timingSafeEqual } from "node:crypto";
import { chmodSync, lstatSync, unlinkSync } from "node:fs";
import { createServer, type Server, type Socket } from "node:net";
import path from "node:path";
import {
  decryptOpencodeBrokerKey,
  zeroize,
  type OpencodeBrokerEnvelopeAad,
} from "./byok";
import {
  OPENCODE_BROKER_FRAME_TYPES,
  OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES,
  OPENCODE_BROKER_PROTOCOL_VERSION,
  createBrokerFrameDecoder,
  encodeBrokerFrame,
} from "./opencode-broker-contract";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";

const ALLOWED_UPSTREAM_HOSTS = new Set<string>(["openrouter.ai"]);

export interface OpencodeBrokerSidecarWorkerOptions {
  readonly socketDir: string;
  readonly attemptId: string;
  readonly capabilityToken: string;
  readonly sealedEnvelope: {
    readonly encrypted: Buffer;
    readonly iv: Buffer;
    readonly tag: Buffer;
  };
  readonly envelopeAad: OpencodeBrokerEnvelopeAad;
  readonly allowedUpstreamUrl: string;
  readonly pinnedModelId?: string;
  readonly allowLoopbackForTest?: boolean;
  readonly upstreamFetch?: (
    url: string,
    init: RequestInit,
  ) => Promise<Response>;
}

export interface OpencodeBrokerSidecarWorkerHandle {
  readonly socketPath: string;
  readonly attemptId: string;
  close(): Promise<void>;
}

function constantTimeTokenEquals(a: string, b: string): boolean {
  const bufA = Buffer.from(a, "utf8");
  const bufB = Buffer.from(b, "utf8");
  if (bufA.length !== bufB.length) return false;
  return timingSafeEqual(bufA, bufB);
}

function sendStreamError(socket: Socket, code: string, message: string): void {
  if (socket.destroyed) return;
  socket.end(
    encodeBrokerFrame(
      OPENCODE_BROKER_FRAME_TYPES.STREAM_ERROR,
      Buffer.from(JSON.stringify({ code, message }), "utf8"),
    ),
  );
}

/**
 * Per-operation/per-attempt broker sidecar worker running inside sibling
 * container `soleur-opencode-broker` (`UID/GID 1002:1002`, T43).
 *
 * Binds an unguessable per-attempt Unix socket `a-<attemptId>-<128bit-rand>.sock`
 * (`0660`), authenticates the single-use 256-bit `capabilityToken`, decrypts
 * `api_key_versions` ciphertext exclusively inside this worker under
 * `OPENCODE_BROKER_ENCRYPTION_KEY`, executes at most ONE upstream attempt with
 * `AbortController` wired to `0x08 CANCEL`, zeroizes key buffers in `finally`,
 * and unlinks its socket on shutdown.
 */
export async function createOpencodeBrokerSidecarWorker(
  opts: OpencodeBrokerSidecarWorkerOptions,
): Promise<OpencodeBrokerSidecarWorkerHandle> {
  const socketDirStat = lstatSync(opts.socketDir);
  if (!socketDirStat.isDirectory() || socketDirStat.isSymbolicLink()) {
    throw new Error("Broker socketDir must be a real directory (not a symlink)");
  }

  const randHex = randomBytes(16).toString("hex");
  // Linux sockaddr_un.sun_path limit is 108 bytes (107 chars + NUL).
  // Reserve space for `a-`, `-<32 hex>.sock` (40 chars) + separator.
  const maxAttemptChars = Math.max(
    1,
    Math.min(48, 104 - opts.socketDir.length - 41),
  );
  const safeAttempt = opts.attemptId
    .replace(/[^a-zA-Z0-9_-]/g, "_")
    .slice(0, maxAttemptChars);
  const socketPath = path.join(
    opts.socketDir,
    `a-${safeAttempt}-${randHex}.sock`,
  );
  if (Buffer.byteLength(socketPath, "utf8") >= 107) {
    throw new Error(
      `Broker socketDir '${opts.socketDir}' too long for Linux sun_path (107-byte limit)`,
    );
  }

  const allowedUrl = new URL(opts.allowedUpstreamUrl);
  const isTestLoopback =
    opts.allowLoopbackForTest === true &&
    process.env.NODE_ENV === "test" &&
    (allowedUrl.hostname === "127.0.0.1" || allowedUrl.hostname === "localhost");
  if (!isTestLoopback) {
    if (
      allowedUrl.protocol !== "https:" ||
      !ALLOWED_UPSTREAM_HOSTS.has(allowedUrl.hostname) ||
      allowedUrl.username !== "" ||
      allowedUrl.password !== "" ||
      allowedUrl.search !== "" ||
      allowedUrl.hash !== ""
    ) {
      throw new Error(
        "Broker allowedUpstreamUrl must use https:// to an exact allowlisted provider host without query/userinfo",
      );
    }
  }

  const fetchFn = opts.upstreamFetch ?? ((u, init) => fetch(u, init));
  let capabilityConsumed = false;

  const server: Server = createServer((socket) => {
    const decoder = createBrokerFrameDecoder();
    const upstreamAbort = new AbortController();
    socket.on("error", () => {
      upstreamAbort.abort(new Error("socket_error"));
    });
    socket.on("close", () => {
      upstreamAbort.abort(new Error("socket_closed"));
    });

    socket.on("data", (chunk: Buffer) => {
      let frames;
      try {
        frames = decoder.push(chunk);
      } catch (err) {
        sendStreamError(
          socket,
          "broker_framing_error",
          err instanceof Error ? err.message : "Invalid broker frame",
        );
        return;
      }

      for (const frame of frames) {
        if (frame.frameType === OPENCODE_BROKER_FRAME_TYPES.CANCEL) {
          upstreamAbort.abort(new Error("client_cancelled"));
          if (!socket.destroyed) socket.end();
          return;
        }

        if (frame.frameType !== OPENCODE_BROKER_FRAME_TYPES.STREAM_OPEN) {
          sendStreamError(
            socket,
            "broker_framing_error",
            "Expected STREAM_OPEN frame",
          );
          return;
        }

        let openReq: {
          protocol?: string;
          capabilityToken?: string;
          attemptId?: string;
          method?: string;
          path?: string;
          bodyBase64?: unknown;
          effectDigestSha256?: unknown;
        };
        try {
          openReq = JSON.parse(frame.payload.toString("utf8")) as typeof openReq;
        } catch {
          sendStreamError(
            socket,
            "broker_framing_error",
            "Malformed STREAM_OPEN JSON",
          );
          return;
        }

        if (openReq.protocol !== OPENCODE_BROKER_PROTOCOL_VERSION) {
          sendStreamError(socket, "broker_framing_error", "Protocol mismatch");
          return;
        }
        if (
          typeof openReq.capabilityToken !== "string" ||
          !constantTimeTokenEquals(openReq.capabilityToken, opts.capabilityToken)
        ) {
          sendStreamError(
            socket,
            "capability_rejected",
            "Invalid capabilityToken",
          );
          return;
        }
        if (openReq.attemptId !== opts.attemptId) {
          sendStreamError(socket, "attempt_mismatch", "Attempt ID mismatch");
          return;
        }
        if (capabilityConsumed) {
          sendStreamError(
            socket,
            "forbidden_retry_attempt",
            "Single-use capabilityToken already consumed",
          );
          return;
        }
        if (openReq.method !== "POST" || openReq.path !== allowedUrl.pathname) {
          sendStreamError(
            socket,
            "egress_path_denied",
            "Request method or path does not match pinned upstream URL",
          );
          return;
        }
        if (typeof openReq.bodyBase64 !== "string") {
          sendStreamError(
            socket,
            "broker_framing_error",
            "STREAM_OPEN bodyBase64 must be a string",
          );
          return;
        }
        if (typeof openReq.effectDigestSha256 !== "string") {
          sendStreamError(
            socket,
            "broker_framing_error",
            "STREAM_OPEN effectDigestSha256 is required",
          );
          return;
        }
        const expectedDigest = hashOpencodeCanonicalPayload(
          "opencode.broker.v1",
          {
            attemptId: openReq.attemptId,
            method: openReq.method,
            path: openReq.path,
            bodyBase64: openReq.bodyBase64,
          },
        ).sha256Hex;
        if (!constantTimeTokenEquals(openReq.effectDigestSha256, expectedDigest)) {
          sendStreamError(
            socket,
            "broker_framing_error",
            "STREAM_OPEN effectDigestSha256 mismatch",
          );
          return;
        }
        if (opts.pinnedModelId) {
          let parsedBody: Record<string, unknown>;
          try {
            parsedBody = JSON.parse(
              Buffer.from(openReq.bodyBase64, "base64").toString("utf8"),
            ) as Record<string, unknown>;
          } catch {
            sendStreamError(
              socket,
              "broker_framing_error",
              "STREAM_OPEN JSON body required when pinnedModelId is configured",
            );
            return;
          }
          if (parsedBody.model !== opts.pinnedModelId) {
            sendStreamError(
              socket,
              "model_substitution_denied",
              "Request model does not match pinned route model",
            );
            return;
          }
        }

        capabilityConsumed = true;
        void handleUpstreamOnce(socket, openReq.bodyBase64, upstreamAbort);
      }
    });
  });

  async function handleUpstreamOnce(
    socket: Socket,
    bodyBase64: string,
    abortController: AbortController,
  ): Promise<void> {
    let plaintextBuf: Buffer | null = null;
    try {
      plaintextBuf = decryptOpencodeBrokerKey(
        opts.sealedEnvelope.encrypted,
        opts.sealedEnvelope.iv,
        opts.sealedEnvelope.tag,
        opts.envelopeAad,
      );
      const authHeader = `Bearer ${plaintextBuf.toString("utf8")}`;
      zeroize(plaintextBuf);
      plaintextBuf = null;

      const reqBody = Buffer.from(bodyBase64, "base64");
      const upstreamRes = await fetchFn(allowedUrl.toString(), {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: authHeader,
        },
        body: reqBody,
        redirect: "error",
        signal: abortController.signal,
      });

      const safeHeaders: Record<string, string> = {};
      const ct = upstreamRes.headers.get("content-type");
      if (ct) safeHeaders["content-type"] = ct;

      if (socket.destroyed) return;
      socket.write(
        encodeBrokerFrame(
          OPENCODE_BROKER_FRAME_TYPES.STREAM_HEAD,
          Buffer.from(
            JSON.stringify({ status: upstreamRes.status, headers: safeHeaders }),
            "utf8",
          ),
        ),
      );

      if (upstreamRes.body) {
        const reader = upstreamRes.body.getReader();
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          if (socket.destroyed) {
            await reader.cancel();
            return;
          }
          const buf = Buffer.from(value);
          for (
            let offset = 0;
            offset < buf.length;
            offset += OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES
          ) {
            const slice = buf.subarray(
              offset,
              offset + OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES,
            );
            socket.write(
              encodeBrokerFrame(OPENCODE_BROKER_FRAME_TYPES.STREAM_CHUNK, slice),
            );
          }
        }
      }

      if (!socket.destroyed) {
        socket.end(
          encodeBrokerFrame(
            OPENCODE_BROKER_FRAME_TYPES.STREAM_END,
            Buffer.alloc(0),
          ),
        );
      }
    } catch {
      // Never forward raw upstream/crypto error messages to the untrusted sandbox.
      sendStreamError(
        socket,
        "upstream_error",
        "Upstream broker execution failed",
      );
    } finally {
      if (plaintextBuf) {
        zeroize(plaintextBuf);
      }
    }
  }

  server.maxConnections = 4;

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(socketPath, () => {
      try {
        chmodSync(socketPath, 0o660);
        resolve();
      } catch (chmodErr) {
        server.close(() => {
          try {
            unlinkSync(socketPath);
          } catch {
            // ignore unlink error on failed chmod
          }
          reject(chmodErr);
        });
      }
    });
  });

  return {
    socketPath,
    attemptId: opts.attemptId,
    async close() {
      await new Promise<void>((resolve) => server.close(() => resolve()));
      try {
        unlinkSync(socketPath);
      } catch {
        // already unlinked
      }
    },
  };
}
