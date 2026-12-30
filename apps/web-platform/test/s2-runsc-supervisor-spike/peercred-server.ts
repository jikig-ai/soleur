/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Multiplexed Kernel `SO_PEERCRED`
 * Control-Plane UDS Server.
 *
 * Uses zero-dependency `python3` stdlib (`selectors.DefaultSelector` +
 * `struct.unpack("=iII", sock.getsockopt(SOL_SOCKET, SO_PEERCRED, 12))`) strictly
 * on the low-frequency launch control socket (NEVER in the SSE streaming data plane).
 * Double-stats `/proc/<pid>/stat` starttime before AND after `/proc/<pid>/cgroup`
 * to close PID-reuse TOCTOU without allocating kernel `pidfd`s (TASTE-2).
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { spawn, type ChildProcessWithoutNullStreams } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { z } from "zod/v4";
import { assertSafeAncestorDirs } from "./launch-claim";

export const MAX_CONTROL_FRAME_BYTES = 65_536;
export const DEFAULT_MAX_CONNECTIONS = 64;
export const DEFAULT_READ_TIMEOUT_MS = 5_000;
const MAX_UNIX_SUN_PATH_BYTES = 100;

export interface PeerCredentials {
  readonly pid: number;
  readonly uid: number;
  readonly gid: number;
  readonly starttimeTicks: string;
  readonly cgroupPath: string;
}

export interface PeerRequestContext {
  readonly connId: number;
  readonly peer: PeerCredentials;
  readonly rawLine: string;
}

export interface PeerRequestEnvelopeResult {
  readonly response: Record<string, unknown>;
  readonly keepOpen: boolean;
}

export type PeerRequestHandlerResult = Record<string, unknown> | PeerRequestEnvelopeResult;

function isPeerRequestEnvelopeResult(res: PeerRequestHandlerResult): res is PeerRequestEnvelopeResult {
  return (
    "response" in res &&
    typeof res.response === "object" &&
    res.response !== null &&
    "keepOpen" in res &&
    typeof res.keepOpen === "boolean"
  );
}

export interface PeercredServerOptions {
  readonly socketPath: string;
  readonly allowedCallerUids: readonly number[];
  readonly maxConnections?: number;
  readonly readTimeoutMs?: number;
  readonly crossUidGroupMode?: boolean;
  readonly onRequest: (req: PeerRequestContext) => Promise<PeerRequestHandlerResult>;
  readonly onPeerDisconnect?: (connId: number, peer: PeerCredentials, reason: string) => void;
  readonly onFatalError?: (err: Error) => void;
}

export interface PeercredSupervisorServer {
  readonly socketPath: string;
  readonly acceptorPid: number;
  close(): Promise<void>;
}

const PY_EVENT_SCHEMA = z.discriminatedUnion("event", [
  z.strictObject({
    event: z.literal("ready"),
    pid: z.number().int().positive(),
    socketPath: z.string().min(1),
  }),
  z.strictObject({
    event: z.literal("request"),
    connId: z.number().int().positive(),
    pid: z.number().int().positive(),
    uid: z.number().int().nonnegative(),
    gid: z.number().int().nonnegative(),
    starttimeTicks: z.string().min(1),
    cgroupPath: z.string(),
    rawLine: z.string().max(MAX_CONTROL_FRAME_BYTES),
  }),
  z.strictObject({
    event: z.literal("disconnect"),
    connId: z.number().int().positive(),
    pid: z.number().int().positive(),
    uid: z.number().int().nonnegative(),
    gid: z.number().int().nonnegative(),
    starttimeTicks: z.string().min(1),
    cgroupPath: z.string(),
    reason: z.string().min(1),
  }),
  z.strictObject({
    event: z.literal("error"),
    message: z.string().min(1),
  }),
]);

type PyEvent = z.infer<typeof PY_EVENT_SCHEMA>;

const PYTHON_PEERCRED_ACCEPTOR = String.raw`
import errno
import json
import os
import selectors
import socket
import stat
import struct
import sys
import time

SOCK_PATH = sys.argv[1]
MAX_CONNS = int(sys.argv[2])
READ_TIMEOUT_S = float(sys.argv[3]) / 1000.0
MAX_FRAME = int(sys.argv[4])
CROSS_UID_MODE = sys.argv[5] == "1"
SO_PEERCRED_OPT = getattr(socket, "SO_PEERCRED", 17)
UNMAPPED_ID = 0xFFFFFFFF

def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.stdout.flush()

def read_starttime(pid):
    try:
        with open(f"/proc/{pid}/stat", "r", encoding="utf-8") as f:
            raw = f.read()
        rp = raw.rfind(")")
        if rp < 0:
            return None
        fields = raw[rp + 2 :].split()
        # Field 22 in /proc/<pid>/stat is index 19 after comm (field 2)
        if len(fields) <= 19:
            return None
        return fields[19]
    except OSError:
        return None

def read_cgroup(pid):
    try:
        with open(f"/proc/{pid}/cgroup", "r", encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return None

def get_peer_cred(conn):
    try:
        raw = conn.getsockopt(socket.SOL_SOCKET, SO_PEERCRED_OPT, 12)
        pid, uid, gid = struct.unpack("=iII", raw)
    except OSError:
        return None
    if pid <= 0 or uid == UNMAPPED_ID or gid == UNMAPPED_ID:
        return None
    st1 = read_starttime(pid)
    if st1 is None:
        return None
    cg = read_cgroup(pid)
    if cg is None:
        return None
    st2 = read_starttime(pid)
    if st2 is None or st1 != st2:
        return None
    return (pid, uid, gid, st1, cg)

def prepare_socket(path):
    try:
        st = os.lstat(path)
        if not stat.S_ISSOCK(st.st_mode):
            emit({"event": "error", "message": "existing_path_not_socket"})
            sys.exit(2)
        probe = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            probe.settimeout(0.5)
            probe.connect(path)
            probe.close()
            emit({"event": "error", "message": "socket_already_active"})
            sys.exit(2)
        except OSError as e:
            probe.close()
            if e.errno in (errno.ECONNREFUSED, errno.ENOENT):
                st2 = os.lstat(path)
                if not stat.S_ISSOCK(st2.st_mode):
                    emit({"event": "error", "message": "existing_path_not_socket"})
                    sys.exit(2)
                os.unlink(path)
            else:
                emit({"event": "error", "message": f"socket_probe_failed:{e.errno}"})
                sys.exit(2)
    except FileNotFoundError:
        pass

    os.umask(0o117 if CROSS_UID_MODE else 0o177)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(path)
    os.chmod(path, 0o660 if CROSS_UID_MODE else 0o600)
    srv.listen(min(MAX_CONNS, 128))
    srv.setblocking(False)
    return srv

sel = selectors.DefaultSelector()
server = prepare_socket(SOCK_PATH)
sel.register(server, selectors.EVENT_READ, data=("accept", 0))

os.set_blocking(sys.stdin.fileno(), False)
sel.register(sys.stdin, selectors.EVENT_READ, data=("stdin", 0))

conns = {}
next_conn_id = 1
stdin_buf = b""

def close_conn(conn_id, notify_disconnect=False, reason="eof"):
    entry = conns.pop(conn_id, None)
    if entry is None:
        return
    try:
        sel.unregister(entry["sock"])
    except Exception:
        pass
    try:
        entry["sock"].close()
    except Exception:
        pass
    if notify_disconnect and entry["watch_disconnect"]:
        pid, uid, gid, st1, cg = entry["cred"]
        emit({
            "event": "disconnect",
            "connId": conn_id,
            "pid": pid,
            "uid": uid,
            "gid": gid,
            "starttimeTicks": st1,
            "cgroupPath": cg,
            "reason": reason,
        })

def send_response(conn_id, payload_str, keep_open):
    entry = conns.get(conn_id)
    if entry is None:
        return
    try:
        entry["sock"].settimeout(0.5)
        entry["sock"].sendall((payload_str + "\n").encode("utf-8"))
        entry["sock"].setblocking(False)
    except OSError:
        if keep_open:
            entry["watch_disconnect"] = True
        close_conn(conn_id, notify_disconnect=True, reason="write_failed")
        return
    if keep_open:
        entry["state"] = "open_watch"
        entry["watch_disconnect"] = True
    else:
        close_conn(conn_id, notify_disconnect=False, reason="completed")

emit({"event": "ready", "pid": os.getpid(), "socketPath": SOCK_PATH})

running = True
try:
    while running:
        now_pre = time.monotonic()
        select_timeout = None
        for entry in conns.values():
            if entry["state"] == "reading_frame":
                rem = max(0.01, READ_TIMEOUT_S - (now_pre - entry["accepted_at"]))
                if select_timeout is None or rem < select_timeout:
                    select_timeout = rem
        events = sel.select(timeout=select_timeout)
        now = time.monotonic()
        for key, _mask in events:
            kind, cid = key.data
            if kind == "accept":
                while True:
                    try:
                        c, _ = server.accept()
                    except BlockingIOError:
                        break
                    except OSError:
                        break
                    if len(conns) >= MAX_CONNS:
                        c.close()
                        continue
                    cred = get_peer_cred(c)
                    if cred is None:
                        try:
                            c.settimeout(0.2)
                            c.sendall(b'{"ok":false,"code":"peercred_unverified"}\n')
                        except OSError:
                            pass
                        c.close()
                        continue
                    c.setblocking(False)
                    conn_id = next_conn_id
                    next_conn_id += 1
                    conns[conn_id] = {
                        "sock": c,
                        "cred": cred,
                        "buf": bytearray(),
                        "accepted_at": now,
                        "state": "reading_frame",
                        "watch_disconnect": False,
                    }
                    sel.register(c, selectors.EVENT_READ, data=("client", conn_id))
            elif kind == "stdin":
                try:
                    chunk = os.read(sys.stdin.fileno(), 65536)
                except BlockingIOError:
                    continue
                if not chunk:
                    running = False
                    break
                stdin_buf += chunk
                while b"\n" in stdin_buf:
                    line, stdin_buf = stdin_buf.split(b"\n", 1)
                    if not line:
                        continue
                    cmd = json.loads(line.decode("utf-8"))
                    op = cmd.get("op")
                    if op == "reply":
                        send_response(int(cmd["connId"]), cmd["payloadJson"], bool(cmd.get("keepOpen", False)))
                    elif op == "close":
                        close_conn(int(cmd["connId"]), notify_disconnect=False, reason="server_close")
                    elif op == "shutdown":
                        running = False
                        break
            elif kind == "client":
                entry = conns.get(cid)
                if entry is None:
                    continue
                try:
                    data = entry["sock"].recv(MAX_FRAME + 1)
                except BlockingIOError:
                    continue
                except OSError:
                    close_conn(cid, notify_disconnect=True, reason="recv_error")
                    continue
                if not data:
                    close_conn(cid, notify_disconnect=True, reason="peer_eof")
                    continue
                if entry["state"] != "reading_frame":
                    # Reject unexpected trailing bytes after the launch frame.
                    close_conn(cid, notify_disconnect=True, reason="unexpected_trailing_bytes")
                    continue
                if len(entry["buf"]) + len(data) > MAX_FRAME + 1:
                    try:
                        entry["sock"].sendall(b'{"ok":false,"code":"frame_oversized"}\n')
                    except OSError:
                        pass
                    close_conn(cid, notify_disconnect=False, reason="frame_oversized")
                    continue
                entry["buf"].extend(data)
                nl_idx = entry["buf"].find(b"\n")
                if nl_idx >= 0:
                    trailing = entry["buf"][nl_idx + 1 :]
                    if len(trailing) > 0:
                        try:
                            entry["sock"].sendall(b'{"ok":false,"code":"unexpected_trailing_bytes"}\n')
                        except OSError:
                            pass
                        close_conn(cid, notify_disconnect=False, reason="unexpected_trailing_bytes")
                        continue
                    if nl_idx > MAX_FRAME:
                        try:
                            entry["sock"].sendall(b'{"ok":false,"code":"frame_oversized"}\n')
                        except OSError:
                            pass
                        close_conn(cid, notify_disconnect=False, reason="frame_oversized")
                        continue
                    try:
                        raw_line = bytes(entry["buf"][:nl_idx]).decode("utf-8")
                    except UnicodeDecodeError:
                        try:
                            entry["sock"].sendall(b'{"ok":false,"code":"frame_invalid_utf8"}\n')
                        except OSError:
                            pass
                        close_conn(cid, notify_disconnect=False, reason="frame_invalid_utf8")
                        continue
                    entry["state"] = "awaiting_reply"
                    entry["watch_disconnect"] = True
                    entry["buf"].clear()
                    pid, uid, gid, st1, cg = entry["cred"]
                    emit({
                        "event": "request",
                        "connId": cid,
                        "pid": pid,
                        "uid": uid,
                        "gid": gid,
                        "starttimeTicks": st1,
                        "cgroupPath": cg,
                        "rawLine": raw_line,
                    })

        # Enforce initial-frame read timeout (anti-slowloris)
        expired_ids = [
            cid
            for cid, entry in conns.items()
            if entry["state"] == "reading_frame" and (now - entry["accepted_at"]) > READ_TIMEOUT_S
        ]
        for cid in expired_ids:
            try:
                conns[cid]["sock"].sendall(b'{"ok":false,"code":"read_timeout"}\n')
            except OSError:
                pass
            close_conn(cid, notify_disconnect=False, reason="read_timeout")
finally:
    for cid in list(conns.keys()):
        close_conn(cid, notify_disconnect=False, reason="shutdown")
    try:
        sel.close()
    except Exception:
        pass
    try:
        server.close()
    except Exception:
        pass
    try:
        st = os.lstat(SOCK_PATH)
        if stat.S_ISSOCK(st.st_mode):
            os.unlink(SOCK_PATH)
    except OSError:
        pass
`;

function assertSafeParentSocketDir(socketPath: string, crossUidGroupMode: boolean): void {
  const resolved = path.resolve(socketPath);
  if (Buffer.byteLength(resolved, "utf8") >= MAX_UNIX_SUN_PATH_BYTES) {
    throw new Error(`Socket path exceeds ${MAX_UNIX_SUN_PATH_BYTES}-byte sun_path limit: ${resolved}`);
  }
  const parentDir = path.dirname(resolved);
  const st = fs.lstatSync(parentDir);
  if (st.isSymbolicLink() || !st.isDirectory()) {
    throw new Error(`Socket parent directory must be a non-symlink directory: ${parentDir}`);
  }
  const myUid = process.getuid?.() ?? 0;
  if (st.uid !== myUid) {
    throw new Error(`Socket parent directory owner uid=${st.uid} does not match supervisor uid=${myUid}`);
  }
  const perms = st.mode & 0o777;
  const forbiddenMask = crossUidGroupMode ? 0o027 : 0o077;
  if ((perms & forbiddenMask) !== 0) {
    throw new Error(
      `Socket parent directory mode 0${perms.toString(8)} is too permissive (expected ${crossUidGroupMode ? "0750" : "0700"})`,
    );
  }
  const ancestorCheck = assertSafeAncestorDirs(parentDir, myUid);
  if (!ancestorCheck.ok) {
    throw new Error(ancestorCheck.reason);
  }
}

export async function startPeercredSupervisorServer(
  opts: PeercredServerOptions,
): Promise<PeercredSupervisorServer> {
  if (!Array.isArray(opts.allowedCallerUids) || opts.allowedCallerUids.length === 0) {
    throw new Error("allowedCallerUids must be a non-empty allowlist (fail-closed)");
  }
  const allowedUidSet = new Set<number>(opts.allowedCallerUids);
  const socketPath = path.resolve(opts.socketPath);
  const maxConnections = opts.maxConnections ?? DEFAULT_MAX_CONNECTIONS;
  const readTimeoutMs = opts.readTimeoutMs ?? DEFAULT_READ_TIMEOUT_MS;
  const crossUidGroupMode = opts.crossUidGroupMode ?? false;

  assertSafeParentSocketDir(socketPath, crossUidGroupMode);

  const childEnv: NodeJS.ProcessEnv = {
    PATH: process.env.PATH ?? "/usr/bin:/bin",
    NODE_ENV: process.env.NODE_ENV ?? "test",
  };

  const child: ChildProcessWithoutNullStreams = spawn(
    "python3",
    [
      "-I",
      "-u",
      "-c",
      PYTHON_PEERCRED_ACCEPTOR,
      socketPath,
      String(maxConnections),
      String(readTimeoutMs),
      String(MAX_CONTROL_FRAME_BYTES),
      crossUidGroupMode ? "1" : "0",
    ],
    {
      stdio: ["pipe", "pipe", "pipe"],
      env: childEnv,
    },
  );

  child.stdin.on("error", () => {
    // Ignore EPIPE when the python acceptor closes before a pending write flushes.
  });

  let closing = false;
  let closePromise: Promise<void> | null = null;
  let closed = false;
  let readyResolved = false;
  let stdoutBuf = "";
  let stderrTail = "";

  const sendCommand = (obj: Record<string, unknown>): void => {
    if (closed || child.stdin.destroyed || !child.stdin.writable) return;
    child.stdin.write(`${JSON.stringify(obj)}\n`);
  };

  const handleParsedEvent = (
    evt: PyEvent,
    onReady: (pid: number) => void,
    onReadyErr: (err: Error) => void,
  ): void => {
    switch (evt.event) {
      case "ready": {
        onReady(evt.pid);
        return;
      }
      case "error": {
        const err = new Error(`python3 SO_PEERCRED acceptor error: ${evt.message}`);
        if (!readyResolved) {
          onReadyErr(err);
        } else {
          opts.onFatalError?.(err);
        }
        return;
      }
      case "disconnect": {
        opts.onPeerDisconnect?.(
          evt.connId,
          {
            pid: evt.pid,
            uid: evt.uid,
            gid: evt.gid,
            starttimeTicks: evt.starttimeTicks,
            cgroupPath: evt.cgroupPath,
          },
          evt.reason,
        );
        return;
      }
      case "request": {
        const peer: PeerCredentials = {
          pid: evt.pid,
          uid: evt.uid,
          gid: evt.gid,
          starttimeTicks: evt.starttimeTicks,
          cgroupPath: evt.cgroupPath,
        };
        if (!allowedUidSet.has(peer.uid)) {
          sendCommand({
            op: "reply",
            connId: evt.connId,
            payloadJson: JSON.stringify({
              ok: false,
              code: "peercred_uid_denied",
              reason: `Peer uid=${peer.uid} is not in allowedCallerUids`,
            }),
            keepOpen: false,
          });
          return;
        }
        void opts
          .onRequest({
            connId: evt.connId,
            peer,
            rawLine: evt.rawLine,
          })
          .then((res) => {
            if (isPeerRequestEnvelopeResult(res)) {
              sendCommand({
                op: "reply",
                connId: evt.connId,
                payloadJson: JSON.stringify(res.response),
                keepOpen: res.keepOpen,
              });
            } else {
              sendCommand({
                op: "reply",
                connId: evt.connId,
                payloadJson: JSON.stringify(res),
                keepOpen: false,
              });
            }
          })
          .catch((err: unknown) => {
            sendCommand({
              op: "reply",
              connId: evt.connId,
              payloadJson: JSON.stringify({
                ok: false,
                code: "internal_supervisor_error",
                reason: err instanceof Error ? err.message : String(err),
              }),
              keepOpen: false,
            });
          });
        return;
      }
      default: {
        const _exhaustive: never = evt;
        throw new Error(`Unhandled python3 acceptor IPC event: ${JSON.stringify(_exhaustive)}`);
      }
    }
  };

  const acceptorPid = await new Promise<number>((resolve, reject) => {
    const startupTimer = setTimeout(() => {
      if (!readyResolved) {
        readyResolved = true;
        child.kill("SIGKILL");
        reject(new Error(`Timed out waiting for python3 SO_PEERCRED acceptor startup: ${stderrTail}`));
      }
    }, 5_000);
    startupTimer.unref();

    const finishReady = (pid: number): void => {
      if (!readyResolved) {
        readyResolved = true;
        clearTimeout(startupTimer);
        resolve(pid);
      }
    };

    const failReady = (err: Error): void => {
      if (!readyResolved) {
        readyResolved = true;
        clearTimeout(startupTimer);
        reject(err);
      }
    };

    child.stderr.setEncoding("utf8");
    child.stderr.on("data", (chunk: string) => {
      stderrTail = (stderrTail + chunk).slice(-2048);
    });

    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk: string) => {
      stdoutBuf += chunk;
      if (stdoutBuf.length > MAX_CONTROL_FRAME_BYTES * 4) {
        const err = new Error("python3 SO_PEERCRED IPC stdout buffer overflow");
        failReady(err);
        opts.onFatalError?.(err);
        child.kill("SIGKILL");
        return;
      }
      let nl = stdoutBuf.indexOf("\n");
      while (nl >= 0) {
        const line = stdoutBuf.slice(0, nl);
        stdoutBuf = stdoutBuf.slice(nl + 1);
        if (line.length > 0) {
          let rawObj: unknown;
          try {
            rawObj = JSON.parse(line);
          } catch {
            const err = new Error(`Malformed JSON from python3 acceptor: ${line.slice(0, 200)}`);
            failReady(err);
            opts.onFatalError?.(err);
            child.kill("SIGKILL");
            return;
          }
          const parsed = PY_EVENT_SCHEMA.safeParse(rawObj);
          if (!parsed.success) {
            const err = new Error(`Schema violation from python3 acceptor IPC: ${parsed.error.message}`);
            failReady(err);
            opts.onFatalError?.(err);
            child.kill("SIGKILL");
            return;
          }
          handleParsedEvent(parsed.data, finishReady, failReady);
        }
        nl = stdoutBuf.indexOf("\n");
      }
    });

    child.on("error", (err) => {
      failReady(err);
      if (!closing) opts.onFatalError?.(err);
    });

    child.on("exit", (code, signal) => {
      closed = true;
      const err = new Error(
        `python3 SO_PEERCRED acceptor exited unexpectedly (code=${String(code)}, signal=${String(signal)}): ${stderrTail.trim()}`,
      );
      if (!readyResolved) {
        failReady(err);
      } else if (!closing) {
        opts.onFatalError?.(err);
      }
    });
  });

  return {
    socketPath,
    acceptorPid,
    async close(): Promise<void> {
      if (closePromise) return closePromise;
      closing = true;
      if (closed) return;
      closePromise = new Promise<void>((resolve) => {
        const forceTimer = setTimeout(() => {
          if (!closed) child.kill("SIGKILL");
        }, 2_000);
        forceTimer.unref();
        child.once("exit", () => {
          clearTimeout(forceTimer);
          resolve();
        });
        sendCommand({ op: "shutdown" });
        try {
          child.stdin.end();
        } catch {
          // ignore
        }
      });
      return closePromise;
    },
  };
}
