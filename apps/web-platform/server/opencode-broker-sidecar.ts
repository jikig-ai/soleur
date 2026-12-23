import { timingSafeEqual } from "node:crypto";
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
  OPENCODE_BROKER_MAX_SUN_PATH_BYTES,
  OPENCODE_BROKER_PROTOCOL_VERSION,
  buildBrokerAttemptSocketPath,
  createBrokerFrameDecoder,
  encodeBrokerFrame,
} from "./opencode-broker-contract";
import {
  hashOpencodeCanonicalPayload,
  parseStrictJsonNoDuplicateKeys,
} from "./opencode-canonicalization";

const ALLOWED_UPSTREAM_HOSTS = new Set<string>(["openrouter.ai"]);
const DEFAULT_PINNED_PROVIDER_ONLY = Object.freeze(["google-vertex/global"]);
const DEFAULT_IDLE_SOCKET_TIMEOUT_MS = 60_000;

export interface OpencodeBrokerSidecarWorkerOptions {
  readonly socketDir: string;
  readonly socketPath?: string;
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
  readonly pinnedProviderOnly?: readonly string[];
  readonly enforceZdrPinning?: boolean;
  readonly idleSocketTimeoutMs?: number;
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

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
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

function waitForDrain(socket: Socket, signal: AbortSignal): Promise<void> {
  return new Promise<void>((resolve, reject) => {
    if (socket.destroyed) {
      reject(new Error("socket_destroyed"));
      return;
    }
    if (signal.aborted) {
      reject(new Error("aborted"));
      return;
    }
    const cleanup = () => {
      socket.off("drain", onDrain);
      socket.off("close", onClose);
      socket.off("error", onError);
      signal.removeEventListener("abort", onAbort);
    };
    const onDrain = () => {
      cleanup();
      resolve();
    };
    const onClose = () => {
      cleanup();
      reject(new Error("socket_closed"));
    };
    const onError = (err: Error) => {
      cleanup();
      reject(err);
    };
    const onAbort = () => {
      cleanup();
      reject(new Error("aborted"));
    };
    socket.once("drain", onDrain);
    socket.once("close", onClose);
    socket.once("error", onError);
    signal.addEventListener("abort", onAbort, { once: true });
  });
}

function validateAndStampZdrProvider(
  parsedBody: Record<string, unknown>,
  pinnedOnly: readonly string[],
): string | null {
  if (Object.prototype.hasOwnProperty.call(parsedBody, "provider")) {
    const callerProvider = parsedBody.provider;
    if (!isPlainObject(callerProvider)) {
      return "Request provider field must be a plain object matching pinned ZDR constraints";
    }
    if (
      Object.prototype.hasOwnProperty.call(callerProvider, "allow_fallbacks") &&
      callerProvider.allow_fallbacks !== false
    ) {
      return "Request provider.allow_fallbacks must be false under ZDR pinning";
    }
    if (
      Object.prototype.hasOwnProperty.call(callerProvider, "zdr") &&
      callerProvider.zdr !== true
    ) {
      return "Request provider.zdr must be true under ZDR pinning";
    }
    if (
      Object.prototype.hasOwnProperty.call(callerProvider, "data_collection") &&
      callerProvider.data_collection !== "deny"
    ) {
      return "Request provider.data_collection must be 'deny' under ZDR pinning";
    }
    if (
      Object.prototype.hasOwnProperty.call(callerProvider, "order") ||
      Object.prototype.hasOwnProperty.call(callerProvider, "ignore")
    ) {
      return "Request provider routing overrides (order/ignore) are forbidden under ZDR pinning";
    }
    if (Object.prototype.hasOwnProperty.call(callerProvider, "only")) {
      const onlyVal = callerProvider.only;
      if (
        !Array.isArray(onlyVal) ||
        onlyVal.length !== pinnedOnly.length ||
        !onlyVal.every((entry, idx) => entry === pinnedOnly[idx])
      ) {
        return "Request provider.only does not match pinned ZDR provider set";
      }
    }
  }

  parsedBody.provider = {
    only: [...pinnedOnly],
    allow_fallbacks: false,
    zdr: true,
    data_collection: "deny",
  };
  return null;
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

  let socketPath: string;
  if (opts.socketPath !== undefined) {
    if (
      typeof opts.socketPath !== "string" ||
      !path.isAbsolute(opts.socketPath) ||
      opts.socketPath.includes("\0") ||
      opts.socketPath.split("/").includes("..")
    ) {
      throw new Error(
        "Broker socketPath must be a normalized absolute path",
      );
    }
    if (
      Buffer.byteLength(opts.socketPath, "utf8") >=
      OPENCODE_BROKER_MAX_SUN_PATH_BYTES
    ) {
      throw new Error(
        `Broker socketPath '${opts.socketPath}' too long for Linux sun_path (${OPENCODE_BROKER_MAX_SUN_PATH_BYTES}-byte limit)`,
      );
    }
    if (
      path.resolve(path.dirname(opts.socketPath)) !==
      path.resolve(opts.socketDir)
    ) {
      throw new Error(
        "Broker socketPath must reside directly inside socketDir",
      );
    }
    socketPath = opts.socketPath;
  } else {
    socketPath = buildBrokerAttemptSocketPath(opts.socketDir, opts.attemptId);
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
  const pinnedProviderOnly =
    opts.pinnedProviderOnly ?? DEFAULT_PINNED_PROVIDER_ONLY;
  const idleSocketTimeoutMs =
    opts.idleSocketTimeoutMs ?? DEFAULT_IDLE_SOCKET_TIMEOUT_MS;
  let capabilityConsumed = false;
  const activeSockets = new Set<Socket>();
  const activeControllers = new Set<AbortController>();

  const server: Server = createServer((socket) => {
    activeSockets.add(socket);
    const decoder = createBrokerFrameDecoder();
    const upstreamAbort = new AbortController();
    activeControllers.add(upstreamAbort);

    socket.setTimeout(idleSocketTimeoutMs);
    socket.on("timeout", () => {
      upstreamAbort.abort(new Error("socket_idle_timeout"));
      if (!socket.destroyed) socket.destroy();
    });
    socket.on("error", () => {
      upstreamAbort.abort(new Error("socket_error"));
    });
    socket.on("close", () => {
      activeSockets.delete(socket);
      activeControllers.delete(upstreamAbort);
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

        let rawOpenReq: unknown;
        try {
          rawOpenReq = parseStrictJsonNoDuplicateKeys(
            frame.payload.toString("utf8"),
          );
        } catch {
          sendStreamError(
            socket,
            "broker_framing_error",
            "Malformed STREAM_OPEN JSON",
          );
          return;
        }
        if (!isPlainObject(rawOpenReq)) {
          sendStreamError(
            socket,
            "broker_framing_error",
            "STREAM_OPEN payload must be a JSON object",
          );
          return;
        }
        const openReq = rawOpenReq;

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

        let rawBody: unknown;
        try {
          rawBody = parseStrictJsonNoDuplicateKeys(
            Buffer.from(openReq.bodyBase64, "base64").toString("utf8"),
          );
        } catch {
          sendStreamError(
            socket,
            "broker_framing_error",
            "STREAM_OPEN body must be strict valid JSON without duplicate keys",
          );
          return;
        }
        if (!isPlainObject(rawBody)) {
          sendStreamError(
            socket,
            "broker_framing_error",
            "STREAM_OPEN body must be a JSON object",
          );
          return;
        }
        const parsedBody = rawBody;

        if (opts.pinnedModelId) {
          if (parsedBody.model !== opts.pinnedModelId) {
            sendStreamError(
              socket,
              "model_substitution_denied",
              "Request model does not match pinned route model",
            );
            return;
          }
          if (
            Object.prototype.hasOwnProperty.call(parsedBody, "models") ||
            Object.prototype.hasOwnProperty.call(parsedBody, "route")
          ) {
            sendStreamError(
              socket,
              "model_substitution_denied",
              "OpenRouter fallback overrides (models/route) are forbidden",
            );
            return;
          }
          if (opts.enforceZdrPinning !== false) {
            const zdrErr = validateAndStampZdrProvider(
              parsedBody,
              pinnedProviderOnly,
            );
            if (zdrErr) {
              sendStreamError(socket, "model_substitution_denied", zdrErr);
              return;
            }
          }
        }

        const canonicalReqBody = Buffer.from(
          JSON.stringify(parsedBody),
          "utf8",
        );

        capabilityConsumed = true;
        void handleUpstreamOnce(socket, canonicalReqBody, upstreamAbort);
      }
    });
  });

  async function handleUpstreamOnce(
    socket: Socket,
    reqBody: Buffer,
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

      const upstreamRes = await fetchFn(allowedUrl.toString(), {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: authHeader,
        },
        body: new Uint8Array(reqBody),
        redirect: "error",
        signal: abortController.signal,
      });

      const safeHeaders: Record<string, string> = {};
      const ct = upstreamRes.headers.get("content-type");
      if (ct) safeHeaders["content-type"] = ct;

      if (socket.destroyed) return;
      const headFrame = encodeBrokerFrame(
        OPENCODE_BROKER_FRAME_TYPES.STREAM_HEAD,
        Buffer.from(
          JSON.stringify({ status: upstreamRes.status, headers: safeHeaders }),
          "utf8",
        ),
      );
      if (!socket.write(headFrame)) {
        await waitForDrain(socket, abortController.signal);
      }

      if (upstreamRes.body) {
        const reader = upstreamRes.body.getReader();
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          if (socket.destroyed) {
            await reader.cancel();
            return;
          }
          const buf = Buffer.from(
            value.buffer,
            value.byteOffset,
            value.byteLength,
          );
          for (
            let offset = 0;
            offset < buf.length;
            offset += OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES
          ) {
            if (socket.destroyed) {
              await reader.cancel();
              return;
            }
            const slice = buf.subarray(
              offset,
              offset + OPENCODE_BROKER_MAX_CHUNK_FRAME_BYTES,
            );
            const chunkFrame = encodeBrokerFrame(
              OPENCODE_BROKER_FRAME_TYPES.STREAM_CHUNK,
              slice,
            );
            if (!socket.write(chunkFrame)) {
              await waitForDrain(socket, abortController.signal);
            }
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
      for (const controller of activeControllers) {
        controller.abort(new Error("worker_closing"));
      }
      activeControllers.clear();
      for (const sock of activeSockets) {
        if (!sock.destroyed) sock.destroy();
      }
      activeSockets.clear();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      try {
        unlinkSync(socketPath);
      } catch {
        // already unlinked
      }
    },
  };
}
