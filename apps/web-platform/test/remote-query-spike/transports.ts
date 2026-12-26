/**
 * Stage 0 Spike S4 (#9846) — Dual runtime-neutral transport adapters:
 *   1. SocketpairTransport: kernel-inherited fd-3 anonymous AF_UNIX socketpair (stdio[3] = "pipe"),
 *      zero filesystem path (honoring Spec G2).
 *   2. FramedMtlsTransport: TLS 1.3 mutual-TLS over 127.0.0.1 using separate ephemeral ECDSA P-256
 *      `serverRoot` and `clientRoot` via `@/server/egress-chain/x509`, `requestCert: true`,
 *      `rejectUnauthorized: true`, `noDelay: true`, `dnsNames: ["localhost"]`,
 *      `servername: "localhost"`, and peer certificate `fingerprint256` verification.
 *
 * Worker bootstrap secrets (SHA-256 verifier + optional mTLS client bundle) are passed ONLY via
 * one JSON line on inherited `stdin` (never `argv` or `env`).
 */
import { spawn, type ChildProcess } from "node:child_process";
import { createHash, randomBytes, X509Certificate } from "node:crypto";
import { once } from "node:events";
import type { Duplex } from "node:stream";
import tls, { type TLSSocket } from "node:tls";
import { fileURLToPath } from "node:url";

import { mintLeaf, mintRoot, type MintedCert } from "@/server/egress-chain/x509";
import { FrameDecoder, encodeFrame } from "./framing";
import {
  ExecutorToParentFrameSchema,
  ProtocolFrameError,
  type ExecutorToParentFrame,
  type ParentToExecutorFrame,
  type RemoteQueryTransport,
  type TransportExitInfo,
} from "./protocol";

const WORKER_SCRIPT_PATH = fileURLToPath(new URL("./executor-worker.ts", import.meta.url));
const APP_CWD = fileURLToPath(new URL("../..", import.meta.url));
const MAX_STDERR_BYTES = 32 * 1024;
const MAX_ERROR_STDERR_CHARS = 2_048;

export function sha256Hex(value: string): string {
  return createHash("sha256").update(value, "utf8").digest("hex");
}

export function mintSessionSecret(): string {
  return randomBytes(32).toString("base64url");
}

function isDuplexStream(value: unknown): value is Duplex {
  if (typeof value !== "object" || value === null) return false;
  const rec = value as Record<string, unknown>;
  return (
    typeof rec.on === "function" &&
    typeof rec.write === "function" &&
    typeof rec.destroy === "function" &&
    typeof rec.pause === "function" &&
    typeof rec.resume === "function"
  );
}

function createCappedStderrCollector(): {
  lines: string[];
  push(chunk: Buffer): void;
  tail(): string;
} {
  const lines: string[] = [];
  let totalBytes = 0;
  return {
    lines,
    push(chunk: Buffer) {
      const text = chunk.toString("utf8");
      const bytes = Buffer.byteLength(text, "utf8");
      if (bytes >= MAX_STDERR_BYTES) {
        lines.length = 0;
        lines.push(text.slice(-MAX_STDERR_BYTES));
        totalBytes = Buffer.byteLength(lines[0], "utf8");
        return;
      }
      lines.push(text);
      totalBytes += bytes;
      while (totalBytes > MAX_STDERR_BYTES && lines.length > 1) {
        const dropped = lines.shift() as string;
        totalBytes -= Buffer.byteLength(dropped, "utf8");
      }
    },
    tail() {
      const joined = lines.join("");
      return joined.length > MAX_ERROR_STDERR_CHARS
        ? joined.slice(-MAX_ERROR_STDERR_CHARS)
        : joined;
    },
  };
}

/**
 * Shared Node Duplex wrapper for both SocketpairTransport and FramedMtlsTransport.
 * Pauses socket until `onFrame()` is registered (preventing flowing-mode early drops),
 * coalesces `drain` waiters, latches early errors, and checks `decoder.assertCleanEof()` on `'end'`.
 */
export function createDuplexTransport(
  socket: Duplex,
  kind: "socketpair" | "mtls",
  child?: ChildProcess,
): RemoteQueryTransport {
  const decoder = new FrameDecoder();
  let frameHandler: ((frame: ExecutorToParentFrame, byteLength: number) => void) | null = null;
  let errorHandler: ((err: Error) => void) | null = null;
  let closeHandler: (() => void) | null = null;
  let exitHandler: ((info: TransportExitInfo) => void) | null = null;
  let destroyed = false;
  let closedNotified = false;
  let pendingError: Error | null = null;
  let pendingDrain: Promise<void> | null = null;
  let exitedInfo: TransportExitInfo | null =
    child && (child.exitCode !== null || child.signalCode !== null)
      ? { code: child.exitCode, signal: child.signalCode }
      : null;

  // Hold paused until caller registers `onFrame()` so early frames are never dropped.
  socket.pause();

  const emitError = (err: Error): void => {
    if (destroyed) return;
    if (errorHandler) {
      errorHandler(err);
    } else if (pendingError === null) {
      pendingError = err;
    }
  };

  const emitClose = (): void => {
    if (closedNotified) return;
    closedNotified = true;
    closeHandler?.();
  };

  socket.on("data", (chunk: Buffer) => {
    if (destroyed) return;
    let decoded;
    try {
      decoded = decoder.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    } catch (err) {
      const frameErr = err instanceof Error ? err : new ProtocolFrameError("invalid_json", String(err));
      emitError(frameErr);
      socket.destroy();
      return;
    }

    for (const item of decoded) {
      const parsed = ExecutorToParentFrameSchema.safeParse(item.payload);
      if (!parsed.success) {
        emitError(
          new ProtocolFrameError(
            "schema_invalid",
            `Inbound executor frame failed strict schema validation: ${parsed.error.message.slice(0, 300)}`,
          ),
        );
        socket.destroy();
        return;
      }
      frameHandler?.(parsed.data, item.byteLength);
      if (destroyed) return;
    }
  });

  socket.on("end", () => {
    if (destroyed) return;
    try {
      decoder.assertCleanEof();
    } catch (err) {
      const eofErr = err instanceof Error ? err : new ProtocolFrameError("truncated_eof", String(err));
      emitError(eofErr);
    }
  });

  socket.on("error", (err: Error) => {
    emitError(err);
  });

  socket.on("close", () => {
    emitClose();
  });

  if (child && exitedInfo === null) {
    child.once("exit", (code, signal) => {
      exitedInfo = { code, signal };
      exitHandler?.(exitedInfo);
    });
    child.once("error", (err) => {
      emitError(err);
    });
  }

  const waitForDrain = (): Promise<void> => {
    if (pendingDrain !== null) return pendingDrain;
    if (destroyed || socket.destroyed || !socket.writable) {
      return Promise.reject(new Error("Transport is closed"));
    }
    pendingDrain = new Promise<void>((resolve, reject) => {
      const cleanup = (): void => {
        pendingDrain = null;
        socket.off("drain", onDrain);
        socket.off("close", onClose);
        socket.off("error", onError);
      };
      const onDrain = (): void => {
        cleanup();
        resolve();
      };
      const onClose = (): void => {
        cleanup();
        reject(new Error("Transport closed while awaiting drain"));
      };
      const onError = (err: Error): void => {
        cleanup();
        reject(err);
      };
      socket.once("drain", onDrain);
      socket.once("close", onClose);
      socket.once("error", onError);
    });
    return pendingDrain;
  };

  const base: RemoteQueryTransport = {
    kind,
    async send(frame: ParentToExecutorFrame): Promise<void> {
      if (destroyed || socket.destroyed || !socket.writable) {
        throw new Error("Transport is closed");
      }
      const wire = encodeFrame(frame);
      const ok = socket.write(wire);
      if (ok) return;
      if (destroyed || socket.destroyed || !socket.writable) {
        throw new Error("Transport closed during write");
      }
      await waitForDrain();
    },
    onFrame(handler) {
      frameHandler = handler;
      if (!destroyed && !socket.destroyed) {
        socket.resume();
      }
    },
    onError(handler) {
      errorHandler = handler;
      if (pendingError !== null) {
        const err = pendingError;
        pendingError = null;
        handler(err);
      }
    },
    onClose(handler) {
      closeHandler = handler;
      if (closedNotified) {
        handler();
      }
    },
    destroy() {
      if (destroyed) return;
      destroyed = true;
      try {
        socket.destroy();
      } catch {
        // Already destroyed.
      }
    },
  };

  // Only expose child lifecycle hooks when backed by a real ChildProcess (avoids arming
  // child reaper timers on childless/remote transports).
  if (child) {
    base.onChildExit = (handler) => {
      exitHandler = handler;
      if (exitedInfo !== null) {
        handler(exitedInfo);
      }
    };
    base.signalChild = (signal) => {
      if (exitedInfo !== null) return;
      try {
        child.kill(signal);
      } catch {
        // Process already exited.
      }
    };
  }

  return base;
}

export interface SpawnedTransportSession {
  readonly transport: RemoteQueryTransport;
  readonly child: ChildProcess;
  readonly secret: string;
  readonly stderrLines: string[];
  cleanup(): void;
}

function buildSanitizedWorkerEnv(): NodeJS.ProcessEnv {
  // Explicitly omit any ANTHROPIC / SUPABASE / GITHUB secrets from the worker process env.
  return {
    PATH: process.env.PATH,
    NODE_ENV: process.env.NODE_ENV ?? "test",
    HOME: process.env.HOME,
    TMPDIR: process.env.TMPDIR,
  };
}

/**
 * Spawn `executor-worker.ts` connected over an inherited fd-3 anonymous socketpair
 * (`stdio[3] = "pipe"`). Zero filesystem paths, zero temp socket files.
 */
export async function spawnSocketpairWorker(opts?: {
  secret?: string;
  idleTimeoutMs?: number;
}): Promise<SpawnedTransportSession> {
  const secret = opts?.secret ?? mintSessionSecret();
  const child = spawn(process.execPath, ["--import", "tsx", WORKER_SCRIPT_PATH], {
    cwd: APP_CWD,
    env: buildSanitizedWorkerEnv(),
    stdio: ["pipe", "ignore", "pipe", "pipe"],
  });

  const stderr = createCappedStderrCollector();
  child.stderr?.on("data", (buf: Buffer) => {
    stderr.push(buf);
  });
  child.stdin?.on("error", () => {
    // Absorb EPIPE if worker terminates before consuming stdin.
  });

  const rawFd3: unknown = child.stdio[3];
  if (!isDuplexStream(rawFd3)) {
    child.kill("SIGKILL");
    throw new Error("SocketpairTransport failed to open inherited stdio[3] duplex pipe");
  }

  const bootstrap = {
    expectedSecretSha256: sha256Hex(secret),
    transportMode: "socketpair",
    idleTimeoutMs: opts?.idleTimeoutMs ?? 5_000,
  };
  child.stdin?.end(`${JSON.stringify(bootstrap)}\n`);

  const transport = createDuplexTransport(rawFd3, "socketpair", child);
  return {
    transport,
    child,
    secret,
    stderrLines: stderr.lines,
    cleanup() {
      transport.destroy();
      if (child.exitCode === null && child.signalCode === null) {
        try {
          child.kill("SIGKILL");
        } catch {
          // Process already exited.
        }
      }
    },
  };
}

export interface EphemeralMtlsBundle {
  readonly serverRoot: MintedCert;
  readonly serverLeaf: MintedCert;
  readonly clientRoot: MintedCert;
  readonly clientLeaf: MintedCert;
  readonly expectedClientFingerprint256: string;
}

export function mintEphemeralMtlsBundle(): EphemeralMtlsBundle {
  const serverRoot = mintRoot("soleur-s4-server-root");
  const serverLeaf = mintLeaf(serverRoot, "soleur-s4-server-leaf", ["localhost"], "serverAuth");
  const clientRoot = mintRoot("soleur-s4-client-root");
  const clientLeaf = mintLeaf(clientRoot, "soleur-s4-client-leaf", [], "clientAuth");
  const expectedClientFingerprint256 = new X509Certificate(clientLeaf.certPem).fingerprint256;
  return {
    serverRoot,
    serverLeaf,
    clientRoot,
    clientLeaf,
    expectedClientFingerprint256,
  };
}

/**
 * Authoritative `FramedMtlsTransport` TLS 1.3 mutual-TLS server factory with peer
 * certificate `fingerprint256` pinning and `noDelay: true`. Shared by production
 * transport startup and negative handshake unit tests (`T-U2`).
 */
export function createFramedMtlsServer(
  bundle: EphemeralMtlsBundle,
  onAuthorized: (socket: TLSSocket) => void,
): tls.Server {
  const server = tls.createServer(
    {
      minVersion: "TLSv1.3",
      maxVersion: "TLSv1.3",
      cert: bundle.serverLeaf.certPem,
      key: bundle.serverLeaf.keyPem,
      ca: bundle.clientRoot.certPem,
      requestCert: true,
      rejectUnauthorized: true,
      allowHalfOpen: false,
      noDelay: true,
    },
    (socket: TLSSocket) => {
      const peer = socket.getPeerX509Certificate();
      if (!socket.authorized || !peer || peer.fingerprint256 !== bundle.expectedClientFingerprint256) {
        socket.destroy(new Error("mTLS peer certificate fingerprint mismatch or unauthorized"));
        return;
      }
      socket.setNoDelay(true);
      onAuthorized(socket);
    },
  );
  server.on("tlsClientError", (_err, tlsSocket) => {
    // Destroy stray/unauthenticated clients cleanly without aborting server.
    tlsSocket.destroy();
  });
  return server;
}

/**
 * Spawn `executor-worker.ts` connected over TLS 1.3 mutual-TLS on 127.0.0.1 with separate
 * ephemeral ECDSA P-256 serverRoot and clientRoot CAs (`@/server/egress-chain/x509`),
 * `requestCert: true`, `rejectUnauthorized: true`, `noDelay: true`, `servername: "localhost"`,
 * and peer certificate `fingerprint256` verification.
 */
export async function spawnFramedMtlsWorker(opts?: {
  secret?: string;
  idleTimeoutMs?: number;
  connectTimeoutMs?: number;
  bundle?: EphemeralMtlsBundle;
}): Promise<SpawnedTransportSession & { readonly bundle: EphemeralMtlsBundle; readonly port: number }> {
  const secret = opts?.secret ?? mintSessionSecret();
  const bundle = opts?.bundle ?? mintEphemeralMtlsBundle();
  const connectTimeoutMs = opts?.connectTimeoutMs ?? 10_000;

  let acceptResolve: ((socket: TLSSocket) => void) | null = null;
  let acceptReject: ((err: Error) => void) | null = null;
  let accepted = false;

  const acceptedPromise = new Promise<TLSSocket>((resolve, reject) => {
    acceptResolve = resolve;
    acceptReject = reject;
  });

  const server = createFramedMtlsServer(bundle, (socket: TLSSocket) => {
    if (accepted || !acceptResolve) {
      socket.destroy();
      return;
    }
    accepted = true;
    // Single-shot listener: close immediately once our authenticated worker connects.
    server.close();
    const resolveFn = acceptResolve;
    acceptResolve = null;
    acceptReject = null;
    resolveFn(socket);
  });

  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const addr = server.address();
  if (!addr || typeof addr === "string") {
    server.close();
    throw new Error("FramedMtlsTransport failed to bind ephemeral 127.0.0.1 port");
  }
  const port = addr.port;

  const child = spawn(process.execPath, ["--import", "tsx", WORKER_SCRIPT_PATH], {
    cwd: APP_CWD,
    env: buildSanitizedWorkerEnv(),
    stdio: ["pipe", "ignore", "pipe"],
  });

  const stderr = createCappedStderrCollector();
  child.stderr?.on("data", (buf: Buffer) => {
    stderr.push(buf);
  });
  child.stdin?.on("error", () => {
    // Absorb EPIPE if worker terminates before consuming stdin.
  });

  const bootstrap = {
    expectedSecretSha256: sha256Hex(secret),
    transportMode: "mtls",
    idleTimeoutMs: opts?.idleTimeoutMs ?? 5_000,
    mtls: {
      port,
      serverCaPem: bundle.serverRoot.certPem,
      clientCertPem: bundle.clientLeaf.certPem,
      clientKeyPem: bundle.clientLeaf.keyPem,
    },
  };
  child.stdin?.end(`${JSON.stringify(bootstrap)}\n`);

  const onEarlyExit = (code: number | null, signal: NodeJS.Signals | null): void => {
    if (!accepted && acceptReject) {
      const rejectFn = acceptReject;
      acceptReject = null;
      acceptResolve = null;
      rejectFn(
        new Error(
          `mTLS worker exited before TLS connect (code=${String(code)}, signal=${String(signal)}): ${stderr.tail()}`,
        ),
      );
    }
  };
  const onEarlyError = (err: Error): void => {
    if (!accepted && acceptReject) {
      const rejectFn = acceptReject;
      acceptReject = null;
      acceptResolve = null;
      rejectFn(err);
    }
  };
  child.once("exit", onEarlyExit);
  child.once("error", onEarlyError);

  const connectTimer = setTimeout(() => {
    if (!accepted && acceptReject) {
      const rejectFn = acceptReject;
      acceptReject = null;
      acceptResolve = null;
      rejectFn(new Error(`Timed out waiting ${connectTimeoutMs}ms for mTLS worker connection`));
    }
  }, connectTimeoutMs);
  connectTimer.unref();

  let tlsSocket: TLSSocket;
  try {
    tlsSocket = await acceptedPromise;
  } catch (err) {
    clearTimeout(connectTimer);
    child.off("exit", onEarlyExit);
    child.off("error", onEarlyError);
    server.close();
    try {
      child.kill("SIGKILL");
    } catch {
      // Already exited.
    }
    throw err;
  }
  clearTimeout(connectTimer);
  child.off("exit", onEarlyExit);
  child.off("error", onEarlyError);

  const transport = createDuplexTransport(tlsSocket, "mtls", child);
  return {
    transport,
    child,
    secret,
    stderrLines: stderr.lines,
    bundle,
    port,
    cleanup() {
      transport.destroy();
      try {
        server.close();
      } catch {
        // Already closed.
      }
      if (child.exitCode === null && child.signalCode === null) {
        try {
          child.kill("SIGKILL");
        } catch {
          // Already exited.
        }
      }
    },
  };
}
