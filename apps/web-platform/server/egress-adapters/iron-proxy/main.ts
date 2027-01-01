/**
 * The per-session hook process (#11637 PR-3b2; CTO G13, R7, R10, R16, R20, R21, Q1, Q3, Q6, Q7; CLO memo section 15 items
 * 1, 2, 8 and 11). Built into `infra/egress-hook.mjs` by `scripts/build-egress-bundles.mjs` (the one options object
 * `hook-closure.test.ts` scans, Guard 10) and spawned by the dispatcher (`server/egress-chain.ts`) as
 * `node --max-old-space-size=128 --max-semi-space-size=4 infra/egress-hook.mjs --chain-dir <dir>`, detached, so it leads its own process group, with
 * `stdio[3] = "pipe"` as the channel.
 *
 * Order: read the handshake from fd 3 (session binding, allowlist, default branch, stand-in, subkey, router-credential verifier); build the core's
 * interceptor over channel-backed deps; serve `transform.v1.TransformService` over mTLS on `<dir>/hook.sock` (the per-session
 * server key and client root the dispatcher wrote there); then spawn the injector by the absolute constant
 * `/app/bin/egress-injector` into this process group, with an allowlisted environment that holds no proxy variable (Q6: a
 * `HTTPS_PROXY` in its environment would override the rendered `upstream_proxy`).
 *
 * Fail closed:
 * - Before the handshake, and once the hook is dead, every request is refused (hook-service.ts).
 * - The injector failing to start or exiting: the fault notice (`injector-spawn` / `injector-exit`), then the hook refuses
 *   everything and waits for the dispatcher to dispose the chain (which kills this group).
 * - The channel closing, erroring or failing its schema; the parent changing (ppid watchdog against the value captured at
 *   start, R21); an uncaught exception or rejection (a best-effort `fault{op: "uncaught"}` first, R16): the whole group is
 *   killed, the injector with it (R10).
 *
 * It reads no environment variable and imports nothing that can reach Sentry, the logger, a service-role key, Flagsmith or
 * an installation token (Guard 10, AC-L3). It logs nothing: the injector's own output passes through, for the dispatcher's
 * B-3 scrubber.
 */
import { spawn, type ChildProcess } from "node:child_process";
import { readFileSync, writeSync } from "node:fs";
import net from "node:net";
import { isAbsolute, join, normalize } from "node:path";

import * as grpc from "@grpc/grpc-js";

import { createInterceptor } from "@/server/credential-broker/intercept";
import { CHAIN_FILES, CHANNEL_PROTOCOL_VERSION, encodeFrame, HOOK_CHAIN_DIR_FLAG, type HookFaultOp } from "@/server/egress-chain/protocol";

import { createHookChannel, type InjectorExit } from "./channel-client";
import { IRON_PROXY_CAPABILITIES } from "./handler";
import { createHookService, type HookServiceState } from "./hook-service";
import { HOOK_GRPC_MAX_RECEIVE_BYTES, loadTransformService } from "./proto";
// The vendored transform.proto's text, embedded at build time (scripts/build-egress-bundles.mjs resolves this virtual module to
// the file with esbuild's `text` loader; proto-text.d.ts types it).
import TRANSFORM_PROTO from "egress-hook:transform-proto";

/** The injector, by absolute path only (Guard 5 row 4b, R10, R20): never a bare name through PATH. */
const EGRESS_INJECTOR_PATH = "/app/bin/egress-injector";
/** The injector's whole environment (Q6): fixed values, so no proxy variable in any case can reach it. The two Go settings make
 *  it collect garbage sooner under a burst of large bodies (#14436). They bound nothing: live data can pass `GOMEMLIMIT`.
 *  v0.67.0 keeps 99 MB live while such bodies are held: with 64 MiB it collected about five times as often for the same peak
 *  (ADR-325, amendment of 2026-12-30, item 5). */
const INJECTOR_ENV: Readonly<Record<string, string>> = Object.freeze({ PATH: "/usr/local/bin:/usr/bin:/bin", GOMEMLIMIT: "128MiB", GOGC: "50" });
const CHANNEL_FD = 3;
const PPID_WATCH_MS = 1_000;

const startPpid = process.ppid;
let injector: ChildProcess | null = null;

/** Kills this process group (the hook leads it; the injector is in it), then this process. Never returns. */
function endGroup(): never {
  try {
    process.kill(-process.pid, "SIGKILL");
  } catch {
    // Not a group leader (a test spawn): kill the injector by pid.
    try {
      injector?.kill("SIGKILL");
    } catch {
      // Already gone.
    }
  }
  process.exit(1);
}

/** A synchronous best-effort fault notice, for the paths that end the process before an async write could flush. */
function faultSync(op: HookFaultOp): void {
  try {
    writeSync(CHANNEL_FD, encodeFrame({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op }));
  } catch {
    // The channel is gone; the dispatcher sees the exit.
  }
}

process.on("uncaughtException", () => {
  faultSync("uncaught");
  endGroup();
});
process.on("unhandledRejection", () => {
  faultSync("uncaught");
  endGroup();
});

function chainDirFromArgv(argv: readonly string[]): string {
  if (argv.length !== 2 || argv[0] !== HOOK_CHAIN_DIR_FLAG) throw new Error("usage: egress-hook --chain-dir <absolute dir>");
  const dir = argv[1];
  if (!isAbsolute(dir) || normalize(dir) !== dir || dir.includes("\0")) throw new Error("chain dir must be absolute and normal");
  return dir;
}

async function main(): Promise<void> {
  const dir = chainDirFromArgv(process.argv.slice(2));

  setInterval(() => {
    if (process.ppid !== startPpid) endGroup();
  }, PPID_WATCH_MS);

  const state: HookServiceState = { interceptor: null, credentialStandIn: null, routerVerifier: null, dead: false };
  const socket = new net.Socket({ fd: CHANNEL_FD, readable: true, writable: true });
  const channel = createHookChannel({
    write: (frame) => {
      socket.write(frame);
    },
    onFailed: () => {
      state.dead = true;
      endGroup();
    },
  });
  socket.on("data", (chunk: Buffer) => channel.receive(chunk));
  socket.on("end", () => channel.close());
  socket.on("close", () => channel.close());
  socket.on("error", () => channel.close());

  const handshake = await channel.handshake;
  state.interceptor = createInterceptor(channel.deps(handshake), handshake.session, IRON_PROXY_CAPABILITIES);
  state.credentialStandIn = handshake.session.credentialStandIn;
  state.routerVerifier = Buffer.from(handshake.routerVerifier, "hex");

  const service = createHookService(() => state, (op) => channel.fault(op));
  const def = loadTransformService(TRANSFORM_PROTO);
  const server = new grpc.Server({ "grpc.max_receive_message_length": HOOK_GRPC_MAX_RECEIVE_BYTES });
  server.addService(def as unknown as grpc.ServiceDefinition, {
    TransformRequest: (call: grpc.ServerUnaryCall<Parameters<typeof service.transformRequest>[0], unknown>, cb: grpc.sendUnaryData<unknown>) => {
      service.transformRequest(call.request).then(
        (res) => cb(null, res),
        () => cb({ code: grpc.status.INTERNAL }),
      );
    },
    TransformResponse: (_call: grpc.ServerUnaryCall<unknown, unknown>, cb: grpc.sendUnaryData<unknown>) => {
      cb(null, service.transformResponse());
    },
  });
  const creds = grpc.ServerCredentials.createSsl(
    readFileSync(join(dir, CHAIN_FILES.hookClientRoot)),
    [{ cert_chain: readFileSync(join(dir, CHAIN_FILES.hookServerCert)), private_key: readFileSync(join(dir, CHAIN_FILES.hookServerKey)) }],
    true,
  );
  await new Promise<void>((resolve) => {
    server.bindAsync(`unix:${join(dir, CHAIN_FILES.hookSocket)}`, creds, (err) => {
      if (err) {
        faultSync("server-bind");
        endGroup();
      }
      resolve();
    });
  });

  const markInjectorGone = (op: HookFaultOp, exit?: InjectorExit): void => {
    if (state.dead) return;
    state.dead = true;
    channel.fault(op, exit);
  };
  let child: ChildProcess;
  try {
    child = spawn(EGRESS_INJECTOR_PATH, ["-config", join(dir, CHAIN_FILES.injectorConfig)], {
      env: { ...INJECTOR_ENV } as NodeJS.ProcessEnv,
      stdio: ["ignore", "inherit", "inherit"],
      detached: false,
    });
  } catch {
    markInjectorGone("injector-spawn");
    return;
  }
  injector = child;
  child.on("error", () => markInjectorGone("injector-spawn"));
  // The exit's code and signal cross as closed-set values (channel-client.ts filters them), never text.
  child.on("exit", (code: number | null, signal: NodeJS.Signals | null) => markInjectorGone("injector-exit", { code, signal }));
}

main().catch(() => {
  faultSync("uncaught");
  endGroup();
});
