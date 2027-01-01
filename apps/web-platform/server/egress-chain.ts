/**
 * The egress chain's dispatcher side (#11637 PR-3b2, Phase 5; CTO G6, G7, G13, F1-F3, R2, R3, R5, R9, R10, R16, R19-R22, Q3,
 * Q6; CLO memo section 15 items 1, 2, 4, 8 and 11, L17, L19, L20). One chain per session whose broker posture admits it:
 *
 *   dir (tmpfs, 0700) -> CA and roots -> scoped mint -> render -> hook (detached group leader) -> handshake -> the injector
 *   in the hook's group, ready -> probe -> the forwarder's arm line and its acknowledgement -> live
 *
 * Every step fails closed with nothing left behind (the group killed, the token revoked, the directory removed), and the
 * outcome is known before the caller builds the session's env and options (R19). The caller is the B-1 seam's admitted path
 * (Phase 6), wired via PR-3c's B-1/B-11 seam (`b1-seam.ts` -> `b1-store.ts`), dark at merge via `FLAG_CREDENTIAL_BROKER=0`
 * and empty B-1/B-11 stores.
 *
 * Import direction (R5, Guard 11): `egress-forwarder.ts` imports this module (its teardown calls `disposeEgressChain` first and
 * its exit handler calls `markChainDead`); this module never imports the forwarder. The forwarder's `armEgressForwarder` is
 * passed in by the caller as `armForwarder` (dependency injection), so the arm stays reachable only through a chain spawn.
 *
 * The channel's dispatcher-side dependencies (the flag and web-access re-reads, list-live, consume, create-vend and the audit
 * emitters, bound to the session's own workspace, conversation and requester; B-7) are passed in the same way, so this module
 * names no approval-store or flag module, and the hook gets only what the closed message set carries (memo item 8).
 *
 * Readiness (CTO 2026-12-11 Q6, 2026-12-30 B): the chain is ready when the injector (a process in the hook's group whose argv is
 * the constant spawn path and this chain's config) is alive, a TCP connect to its `tunnel_listen` succeeds, and the sockets
 * listening on all four of its ports are its own file descriptors (`/proc/net/tcp` inode in `/proc/<pid>/fd`), so a squatter on
 * a port is not "ready". The probe's answer comes after that. An end before the arm is done is `spawn-failed`, unless
 * the second start below succeeds; after it, `chain-dead`.
 *
 * The second start (#14436, CTO Q2 and A to G of 2026-12-30): the injector ends with code 0 when one of its listeners cannot start
 * (probe row `listen-port-taken`), so that end alone, before the first probe has passed, is tried once more on four new ports with
 * the same directory, keys and token. An end during the arm step is not. Code 0 does not prove that a port was taken, so the log names what was seen and no cause.
 *
 * The registry lives on `globalThis` under `Symbol.for("soleur.egressChains")` (R20, #12585): the custom server bundle and
 * the Next route bundle each hold their own copy of this module, and the web-access toggle-off in the route bundle must
 * dispose the chain the dispatcher spawned. A dead or disposed chain keeps a secret-free tombstone until `session-end`, so
 * the Phase 6 notice hook can tell the agent the cause once.
 */
import { spawn as nodeSpawn, type ChildProcess } from "node:child_process";
import { randomBytes, randomInt } from "node:crypto";
import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  readlinkSync,
  rmSync,
  statfsSync,
  writeFileSync,
} from "node:fs";
import { connect as netConnect, createServer } from "node:net";
import { join } from "node:path";
import type { Duplex } from "node:stream";

import * as Sentry from "@sentry/nextjs";

import { GITHUB_INJECT_HOSTS } from "./credential-broker/inject-hosts";
import { vendAgentText } from "./credential-broker/vend-agent-text";
import {
  VEND_BODY_CAP_BYTES,
  VEND_CONSUME_DEADLINE_MS,
  VEND_CREATE_HOOK_DEADLINE_MS,
  VEND_FLAG_READ_DEADLINE_MS,
  VEND_LIST_DEADLINE_MS,
  VEND_WEB_READ_DEADLINE_MS,
} from "./credential-broker/vend-limits";
import {
  CHAIN_FILES,
  CHANNEL_DEP_DEADLINE_MS,
  CHANNEL_PROTOCOL_VERSION,
  ChannelProtocolError,
  ChannelSessionSchema,
  DispatcherMessageSchema,
  encodeFrame,
  FrameDecoder,
  HOOK_CHAIN_DIR_FLAG,
  HookMessageSchema,
  routerCredentialVerifier,
  routerProxyAuthorizationValue,
  type ChannelLiveApproval,
  type ChannelSession,
  type DispatcherMessage,
  type HookFaultOp,
  type HookMessage,
  type HookRequestType,
} from "./egress-chain/protocol";
import { pipeScrubbedLines } from "./egress-chain/line-scrub";
import { mintLeaf, mintNameConstrainedCa, mintRoot } from "./egress-chain/x509";
import { mintScopedInstallationToken, revokeInstallationToken, ScopedMintError } from "./github-app";
import { errnoCode, errorClass } from "./errno-code";
import { createChildLogger } from "./logger";
import { MIRROR_DEBOUNCE_MS, mirrorWithDebounce, reportSilentFallback } from "./observability";
import { CHOOM_BIN, PRLIMIT_BIN } from "./prlimit-bin";

const log = createChildLogger("egress-chain");

// ---------------------------------------------------------------------------------------------------------------------------
// Closed sets and constants
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * Why a chain ended (F3, R2, R3, R22). `chain-dead` comes only from `markChainDead`; the rest are literal teardown causes.
 * (No `warm-reresolve` or `reaper`: no site ends a chain for either; the reaper only kills what the registry does not hold.)
 */
export const CHAIN_END_CAUSES = Object.freeze(["chain-dead", "token-expiry", "web-off", "flag-off", "session-end", "factory-throw", "superseded"] as const);
export type ChainEndCause = (typeof CHAIN_END_CAUSES)[number];

/**
 * `egress-chain-dead` stages (G6, R16): which process ended or stopped answering. `route-latched` (CTO R4): the forwarder
 * latched its inject route (a tunnel connect failed or timed out), so every later GitHub request gets the chain-dead 503.
 */
export const CHAIN_DEAD_STAGES = Object.freeze(["probe-timeout", "hook-exit", "injector-exit", "forwarder-exit", "route-latched"] as const);
export type ChainDeadStage = (typeof CHAIN_DEAD_STAGES)[number];

/**
 * `chain-refused` stages (F2, R14): no chain for a session whose flag is on. `scope-empty` is a pino line only, and so are
 * `web-off` (flag on, the workspace's web access off or its read failed) and `flag-unreadable` (the flag read fell back or
 * failed while the env mirror is 1, and the internal-test list did not answer that the workspace is not on it; the Flagsmith
 * reader already reports the failure, debounced) (CTO R1).
 * `repository-fork-network` is the mint's policy refusal of a private repository that is a fork, has forks or allows forking:
 * a Sentry event that does not page (ADR-325, amendment of 2026-12-24).
 */
export const CHAIN_REFUSED_STAGES = Object.freeze([
  "b1-refused",
  "scope-empty",
  "mint-failed",
  "spawn-failed",
  "web-off",
  "flag-unreadable",
  "repository-fork-network",
] as const);
export type ChainRefusedStage = (typeof CHAIN_REFUSED_STAGES)[number];

/** What ended a start, as it was seen (a closed set; the `reason` of `spawn-retry` and `spawn-step-failed`; never in Sentry). */
type StartFailReason = "injector-exit-zero" | "injector-exit-error" | "injector-signal" | "injector-spawn" | "hook-gone" | "timeout";
/** The spawn step a `spawn-failed` happened at: a closed set, logged (never in Sentry) for the Phase 10 rows. */
type SpawnStep = "chain-cap" | "root" | "tmpfs" | "certs" | "render" | "hook" | "handshake" | "readiness" | "probe" | "arm";

/** Where chain directories live: tmpfs, so the token and keys never reach a disk (R9). */
export const EGRESS_CHAIN_ROOT = "/dev/shm/soleur-egress-chain";
/** statfs `f_type` of tmpfs (linux/magic.h TMPFS_MAGIC). */
export const TMPFS_MAGIC = 0x01021994;
/** The injector's constant spawn path. The hook's entry point spawns exactly this (pinned equal by test). */
export const EGRESS_INJECTOR_PATH = "/app/bin/egress-injector";
/** The hook bundle, relative to the app root (`HOOK_OUTFILE` in scripts/build-egress-bundles.mjs; pinned equal by test). */
export const EGRESS_HOOK_BUNDLE = "infra/egress-hook.mjs";
/** The hook's V8 heap ceiling (R16). */
export const HOOK_MAX_OLD_SPACE_MB = 128;
/** V8's default of 16 lets short-lived memory grow past R16 under a burst of GraphQL queries at their limits (#14892, row `rss-budget`). */
export const HOOK_MAX_SEMI_SPACE_MB = 4;
/** The hook's whole environment (CTO Q6): an allowlist, so no proxy variable in any case can reach the hook or the injector. */
export const HOOK_ENV_KEYS = Object.freeze(["PATH"] as const);

/** The files this module writes besides the hook's own (`CHAIN_FILES`): what only the injector reads. Each mode 0600. */
export const INJECTOR_FILES = Object.freeze({
  sessionCaCert: "session-ca.crt",
  sessionCaKey: "session-ca.key",
  hookServerRoot: "hook-server-root.crt",
  hookClientCert: "hook-client.crt",
  hookClientKey: "hook-client.key",
  /** The scoped installation token, the `secrets` transform's `type: file` source (read once per process; G7). */
  token: "github-token",
} as const);

/** The name every hook-server certificate carries: grpc-go's default authority for a `unix://` target. */
const HOOK_SERVER_NAME = "localhost";

/** The forwarder's latched-route body (CPO P-d): the `chain-dead` agent text, cause-neutral (R22), for a request. */
export const CHAIN_DEAD_TEXT = vendAgentText("chain-dead", {});

export const WATCHDOG_INTERVAL_MS = 5_000;
export const WATCHDOG_MAX_MISSES = 3;
/** The chain is disposed (cause `token-expiry`, no alert) this long before the token expires (R2). */
export const TOKEN_EXPIRY_MARGIN_MS = 60_000;
export const READY_TIMEOUT_MS = 10_000;
const READY_POLL_MS = 50;
export const FIRST_PROBE_TIMEOUT_MS = 5_000;
/** The second attempt (#14436): it needs this much of `READY_TIMEOUT_MS`, and waits this long for the first one's processes. */
const RETRY_MIN_LEFT_MS = 3_000;
const OLD_GROUP_WAIT_MS = 1_000;
/** Below Linux's default ephemeral range (32768 and up), so an outgoing connection does not take a drawn port. */
const INJECTOR_PORT_MIN = 20_000;
const INJECTOR_PORT_END = 32_768;
const PORT_DRAWS = 16;
/** Maximum concurrent in-flight hook channel requests per chain (CTO T4, S-F4 / CLO L31(c)). */
export const MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64;
/** Maximum concurrent active (`starting` or `live`) brokered egress chains per web-platform process (CTO R16 / CTO-1, #13946 item 8a). Two
 *  and not four since #14436: one chain took 356 to 420 MiB with today's Go settings, by injector build, while a session has 11 large bodies open. The cap is per server, so it
 *  must be sized again before the first customer (CPO ruling, 2026-12-30). */
export const MAX_CONCURRENT_EGRESS_CHAINS = 2;

// ---------------------------------------------------------------------------------------------------------------------------
// Injected I/O (CTO devex review: an injected spawn and clock; real processes run only in the measure workflow)
// ---------------------------------------------------------------------------------------------------------------------------

/** The arm line's fields this module supplies (`EgressForwarderArm` in egress-forwarder.ts, structurally). */
export interface EgressChainArm {
  routerCredential: string;
  upstreamCredential: string;
  tunnelPath: string;
  deadText: string;
}

type Reply<T extends DispatcherMessage["type"]> = Extract<DispatcherMessage, { type: T }>;
type CreateVendRequest = Extract<HookMessage, { type: "createVend" }>["request"];
type AuditFields = Extract<HookMessage, { type: "audit.vended" }>["fields"];
type RefusedAuditFields = Extract<HookMessage, { type: "audit.refused" }>["fields"];

/**
 * The dispatcher-side answers to the hook's channel requests, bound by the caller to this session's binding (B-7). Each
 * returns exactly what crosses (protocol.ts); a throw is answered with `error.res` carrying the error's `code` when it is a
 * short token. The audit emitters must re-validate with `safeVendFields` (the hook is not trusted to have).
 *
 * Deadlines: each call should settle well inside `CHANNEL_DEP_DEADLINE_MS` (the core gives up after 3 to 5 s). The dispatcher
 * stops waiting at that deadline and answers `error.res` (no code), so no reply reaches the hook after its own
 * `CHANNEL_REQUEST_TIMEOUT_MS`; a call that settles later is ignored.
 *
 * Logging (CTO fix-round R6, amended by CTO fr2 R1): a call that passes the hook's own deadline for its request type
 * (`HOOK_SIDE_DEADLINE_MS`: 3 s for list and consume, 5 s for flag, web access and create) is logged here, the first per
 * request type per chain as a warn `channel-dep-timeout` line carrying that deadline, the rest counted onto the chain's end
 * line (`dep_timeouts`). The hook has given up by then, so the line marks the request the agent saw refused. The 25 s
 * backstop above adds no second line. A refusal the hook makes earlier, when the shared revocation budget runs out first,
 * leaves no line. A dep that rejects is NOT logged here: each dep reports its own failures (PR-3c).
 */
export interface EgressChainChannelDeps {
  readFlag(): Promise<Reply<"readFlag.res">["flag"]>;
  readWebAccess(): Promise<boolean>;
  listLive(): Promise<ChannelLiveApproval[]>;
  consume(approvalId: string, hash: string): Promise<Reply<"consume.res">["result"]>;
  createVend(request: CreateVendRequest): Promise<Reply<"createVend.res">["outcome"]>;
  audit: { vended(fields: AuditFields): void; refused(fields: RefusedAuditFields): void };
}

export interface EgressChainSpawnInput {
  conversationId: string;
  installationId: number;
  /** Lowercase `owner/repo` (`sessionRepoScope(...).repositories`): the scoped mint's readback allowlist. */
  repositories: readonly string[];
  /** The repo halves (`sessionRepoScope(...).tokenRepositoryNames`): what the mint posts. */
  tokenRepositoryNames: readonly string[];
  /** `BROKER_TOKEN_PERMISSIONS`. */
  permissions: Readonly<Record<string, "read" | "write">>;
  /** The handshake's session (binding, allowlist, default branch, stand-in). The repository ids come from the mint's reply, never the caller. */
  session: Omit<ChannelSession, "repositoryIds">;
  /** The 32-byte action-hash subkey (`deriveApprovalHashKey`, memo item 2 (a)). */
  subkey: Buffer;
  /** The chain-mode forwarder's loopback port (spawned with `{ chain: true }` before this call; R19). */
  forwarderPort: number;
  /** `armEgressForwarder`, injected (the import runs forwarder -> chain only). Resolves on `egress-forwarder-armed`. */
  armForwarder(conversationId: string, arm: EgressChainArm): Promise<void>;
  channel: EgressChainChannelDeps;
}

export interface ProcFs {
  readFile(path: string): string;
  readdir(path: string): string[];
  readlink(path: string): string;
}

export interface EgressChainIo {
  spawn(command: string, args: readonly string[], options: { detached: true; env: NodeJS.ProcessEnv; stdio: ["ignore", "pipe", "pipe", "pipe"] }): ChildProcess;
  now(): number;
  setTimeout(fn: () => void, ms: number): unknown;
  clearTimeout(handle: unknown): void;
  setInterval(fn: () => void, ms: number): unknown;
  clearInterval(handle: unknown): void;
  /** The parent of every chain directory. */
  root: string;
  /** statfs `f_type` of a path. */
  statfsType(path: string): number;
  proc: ProcFs;
  kill(pid: number, signal: NodeJS.Signals): void;
  /** True when a TCP connect to 127.0.0.1:port succeeds. */
  connect(port: number): Promise<boolean>;
  /** A loopback port nothing listens on right now (the injector binds it; a squatter is caught by readiness). */
  freePort(): Promise<number>;
  mint: typeof mintScopedInstallationToken;
  revoke(token: string): Promise<void>;
  /** The hook bundle's path (the constant `<cwd>/infra/egress-hook.mjs`). */
  hookPath(): string;
  nodePath(): string;
  /** Host-wide concurrent active chain cap (`starting` | `live`), defaulting to `MAX_CONCURRENT_EGRESS_CHAINS`. */
  maxConcurrentChains: number;
}

function hookBundlePath(): string {
  return join(/* turbopackIgnore: true */ process.cwd(), EGRESS_HOOK_BUNDLE);
}

const realProc: ProcFs = {
  readFile: (p) => readFileSync(p, "latin1"),
  readdir: (p) => readdirSync(p),
  readlink: (p) => readlinkSync(p),
};

function bindsOnLoopback(port: number): Promise<void> {
  return new Promise((resolve, reject) => {
    const srv = createServer();
    srv.once("error", reject);
    srv.listen(port, "127.0.0.1", () => void srv.close(() => resolve()));
  });
}

/** A port that was free a moment ago. The injector binds it later, so it can still be taken: hence the second attempt. */
export async function freeLoopbackPort(draw: () => number = () => randomInt(INJECTOR_PORT_MIN, INJECTOR_PORT_END)): Promise<number> {
  for (let i = 1; ; i++) {
    const port = draw();
    try {
      await bindsOnLoopback(port);
      return port;
    } catch (err) {
      if (errnoCode(err) !== "EADDRINUSE" || i >= PORT_DRAWS) throw err;
    }
  }
}

function loopbackConnects(port: number): Promise<boolean> {
  return new Promise((resolve) => {
    const s = netConnect({ host: "127.0.0.1", port, timeout: 1_000 }, () => {
      s.destroy();
      resolve(true);
    });
    const no = () => {
      s.destroy();
      resolve(false);
    };
    s.once("error", no);
    s.once("timeout", no);
  });
}

/** Every global is read at call time, so a test's fake timers and stubs apply. */
const defaultIo = (): EgressChainIo => ({
  spawn: (command, args, options) => nodeSpawn(command, [...args], options),
  now: () => Date.now(),
  setTimeout: (fn, ms) => setTimeout(fn, ms),
  clearTimeout: (h) => clearTimeout(h as ReturnType<typeof setTimeout>),
  setInterval: (fn, ms) => setInterval(fn, ms),
  clearInterval: (h) => clearInterval(h as ReturnType<typeof setInterval>),
  root: EGRESS_CHAIN_ROOT,
  statfsType: (p) => Number(statfsSync(p).type),
  proc: realProc,
  kill: (pid, signal) => process.kill(pid, signal),
  connect: loopbackConnects,
  freePort: () => freeLoopbackPort(),
  mint: mintScopedInstallationToken,
  revoke: revokeInstallationToken,
  hookPath: hookBundlePath,
  nodePath: () => process.execPath,
  maxConcurrentChains: MAX_CONCURRENT_EGRESS_CHAINS,
});

// ---------------------------------------------------------------------------------------------------------------------------
// Registry (R20)
// ---------------------------------------------------------------------------------------------------------------------------

export type ChainState = "starting" | "live" | "disposing" | "ended";

/** Everything that holds a secret or a process: dropped at dispose. */
interface ChainRuntime {
  io: EgressChainIo;
  dir: string;
  hookPath: string;
  proc: ChildProcess;
  /** The hook's pid, which is its process group id (detached leader). 0 until spawned. */
  pgid: number;
  injectorPid: number | null;
  /** Set once the hook reported the injector gone (fault `injector-spawn` / `injector-exit`). */
  injectorGone: boolean;
  /** The first sign seen of this start's failure. `onStartFailed` ends the wait for the probe's answer. */
  failReason: StartFailReason | null;
  onStartFailed: (() => void) | null;
  token: string | null;
  expiresAt: number;
  channel: Duplex | null;
  /** Answers to `probe`, by id. */
  probeWaiters: Map<number, () => void>;
  nextProbeId: number;
  outstandingProbe: number | null;
  misses: number;
  watchdog: unknown;
  expiryTimer: unknown;
  liveAt: number;
  lastOkAt: number;
  rssKbLast: number | null;
  hookExit: { code: number | null; signal: NodeJS.Signals | null } | null;
  deps: EgressChainChannelDeps;
  /** The forwarder latched its inject route while the chain was still starting (CTO R4): the start fails at `arm`. */
  routeLatched: boolean;
  /** Per fault op: when this chain last reported it to Sentry, and how many it suppressed since (CTO R6). */
  hookFaultReportedAt: Map<HookFaultOp, number>;
  hookFaultsSuppressed: Map<HookFaultOp, number>;
  /** Per inject host and method: when this chain last logged GitHub's 401 at warn (CTO, review of PR #14745). */
  github401LoggedAt: Map<string, number>;
  /** Per request type: whether this chain logged a dep timeout, and how many later ones it counted (CTO fix-round R6). */
  depTimeoutLogged: Set<HookRequestType>;
  depTimeouts: Map<HookRequestType, number>;
  /** Concurrent in-flight hook requests, first-hit warn latch, and subsequent cap-hit counter (CTO T4, S-F4 / L31(c)). */
  inFlightRequests: number;
  inFlightCapLogged: boolean;
  inFlightCapHits: number;
}

export interface ChainRecord {
  readonly conversationId: string;
  readonly generation: number;
  state: ChainState;
  /** Why it ended: a dispose cause, or `refused` when no chain came up (F2). Null while starting or live. */
  cause: ChainEndCause | "refused" | null;
  /** The `chain-dead` stage, or the `chain-refused` stage. */
  stage: ChainDeadStage | ChainRefusedStage | null;
  /**
   * Only on a `scope-empty` refusal whose session has no repository connected (CPO P4, CTO R8): the notice hook then tells the
   * agent to connect one. Absent means the generic refusal notice, which is true in every case (fail-safe). Never reported.
   */
  repoNotConnected?: true;
  /** Only on a `spawn-failed` refusal at the chain cap (#11637, CPO `chain-cap`): notice and prompt only. Never reported. */
  chainCap?: true;
  rt: ChainRuntime | null;
}

interface ChainRegistry {
  chains: Map<string, ChainRecord>;
  generation: number;
}
const REGISTRY_KEY = Symbol.for("soleur.egressChains");
const registry: ChainRegistry = ((globalThis as unknown as Record<symbol, ChainRegistry | undefined>)[REGISTRY_KEY] ??= {
  chains: new Map<string, ChainRecord>(),
  generation: 0,
});

/** A secret-free view of a conversation's chain (the Phase 6 notice hook reads it). */
export function egressChainStatus(
  conversationId: string,
):
  | { generation: number; state: ChainState; cause: ChainEndCause | "refused" | null; stage: ChainDeadStage | ChainRefusedStage | null; repoNotConnected?: true; chainCap?: true }
  | undefined {
  const r = registry.chains.get(conversationId);
  if (!r) return undefined;
  return {
    generation: r.generation,
    state: r.state,
    cause: r.cause,
    stage: r.stage,
    ...(r.repoNotConnected ? { repoNotConnected: true as const } : {}),
    ...(r.chainCap ? { chainCap: true as const } : {}),
  };
}

/** True when the conversation's chain is armed and answering (the Phase 6 `brokerLive` input). */
export function isEgressChainLive(conversationId: string): boolean {
  return registry.chains.get(conversationId)?.state === "live";
}

// ---------------------------------------------------------------------------------------------------------------------------
// /proc readers (Linux only; a read that fails reads as absent)
// ---------------------------------------------------------------------------------------------------------------------------

function procStat(fs: ProcFs, pid: number): { state: string; pgrp: number } | null {
  try {
    const s = fs.readFile(`/proc/${pid}/stat`);
    const rest = s.slice(s.lastIndexOf(")") + 2).split(" ");
    const pgrp = Number(rest[2]);
    return Number.isInteger(pgrp) ? { state: rest[0], pgrp } : null;
  } catch {
    return null;
  }
}

function procArgv(fs: ProcFs, pid: number): string[] {
  try {
    return fs.readFile(`/proc/${pid}/cmdline`).split("\0").filter((a) => a !== "");
  } catch {
    return [];
  }
}

function procPids(fs: ProcFs): number[] {
  try {
    return fs.readdir("/proc").filter((e) => /^\d+$/.test(e)).map(Number);
  } catch {
    return [];
  }
}

const isAlive = (fs: ProcFs, pid: number): boolean => {
  const s = procStat(fs, pid);
  return s !== null && s.state !== "Z" && s.state !== "X";
};

/** One of the chain's own processes, by its constant spawn path AND this chain's directory in its argv (pid-reuse safe). */
function isChainArgv(argv: readonly string[], hookPath: string, dir: string): boolean {
  const spawnPath = argv[0] === EGRESS_INJECTOR_PATH || argv.includes(hookPath);
  return spawnPath && argv.some((a) => a === dir || a.startsWith(`${dir}/`));
}

let childrenFallbackWarned = false;

function procTaskGone(fs: ProcFs, pid: number, tid: string): boolean {
  try {
    fs.readFile(`/proc/${pid}/task/${tid}/stat`);
    return false;
  } catch {
    return true;
  }
}

/**
 * The hook's children, from `/proc/<pid>/task/<tid>/children` (CTO R7: no full `/proc` scan on the 50 ms readiness poll).
 * Null when a thread's children file cannot be read while that thread exists (a kernel without CONFIG_PROC_CHILDREN): the
 * caller then scans `/proc`. A thread that exited between the task listing and the read is skipped (review P-N1): it is not a
 * kernel without the file. An empty file is the normal "not spawned yet" answer.
 */
function procChildren(fs: ProcFs, pid: number): number[] | null {
  let tids: string[];
  try {
    tids = fs.readdir(`/proc/${pid}/task`);
  } catch {
    return []; // the process is gone: it has no children
  }
  const out: number[] = [];
  for (const tid of tids) {
    try {
      for (const c of fs.readFile(`/proc/${pid}/task/${tid}/children`).split(/\s+/)) if (/^\d+$/.test(c)) out.push(Number(c));
    } catch {
      // The thread is gone (its task entry no longer reads): skip it.
      if (procTaskGone(fs, pid, tid)) continue;
      if (!childrenFallbackWarned) {
        childrenFallbackWarned = true;
        log.warn({ feature: "egress-chain", op: "proc-children-unavailable" }, "egress chain: /proc children file unreadable; scanning /proc");
      }
      return null;
    }
  }
  return out;
}

/** The injector: in the hook's group, argv[0] the constant path, and this chain's config. */
function findInjector(rt: ChainRuntime): number | null {
  const config = join(rt.dir, CHAIN_FILES.injectorConfig);
  const isInjector = (pid: number): boolean => {
    const st = procStat(rt.io.proc, pid);
    if (!st || st.pgrp !== rt.pgid) return false;
    const argv = procArgv(rt.io.proc, pid);
    return argv[0] === EGRESS_INJECTOR_PATH && argv.includes(config);
  };
  const candidates = procChildren(rt.io.proc, rt.pgid) ?? procPids(rt.io.proc);
  return candidates.find(isInjector) ?? null;
}

/** The inode of the socket LISTENing on 127.0.0.1:port (`/proc/net/tcp`), or null. */
function listeningInode(fs: ProcFs, port: number): string | null {
  let text: string;
  try {
    text = fs.readFile("/proc/net/tcp");
  } catch {
    return null;
  }
  const local = `0100007F:${port.toString(16).toUpperCase().padStart(4, "0")}`;
  for (const line of text.split("\n").slice(1)) {
    const cols = line.trim().split(/\s+/);
    if (cols[1] === local && cols[3] === "0A" && /^\d+$/.test(cols[9] ?? "")) return cols[9];
  }
  return null;
}

function ownsSocket(fs: ProcFs, pid: number, inode: string): boolean {
  let fds: string[];
  try {
    fds = fs.readdir(`/proc/${pid}/fd`);
  } catch {
    return false;
  }
  return fds.some((fd) => {
    try {
      return fs.readlink(`/proc/${pid}/fd/${fd}`) === `socket:[${inode}]`;
    } catch {
      return false;
    }
  });
}

function rssKb(fs: ProcFs, pid: number | null): number {
  if (pid === null) return 0;
  try {
    const m = /^VmRSS:\s+(\d+)\s+kB$/m.exec(fs.readFile(`/proc/${pid}/status`));
    return m ? Number(m[1]) : 0;
  } catch {
    return 0;
  }
}

// ---------------------------------------------------------------------------------------------------------------------------
// Config rendering (AC-B26, Guard 6, R13, R18, F71)
// ---------------------------------------------------------------------------------------------------------------------------

export interface InjectorConfigInput {
  dir: string;
  tunnelPort: number;
  httpPort: number;
  httpsPort: number;
  metricsPort: number;
  forwarderPort: number;
  upstreamCredential: string;
  /** Lowercase `owner/repo`: the only paths the token attaches on. */
  repositories: readonly string[];
  /** The ids of those repositories: page 2 of a list names the id. */
  repositoryIds: readonly number[];
  /** What the injector swaps for the token. Printable ASCII without a space (`ChannelSessionSchema`). */
  credentialStandIn: string;
}

/**
 * The inject hosts by name, in `GITHUB_INJECT_HOSTS`'s order (pinned in egress-policy.test.ts), so inject-hosts.ts stays the
 * one spelling (AC-B12a census). The uploads host has no rule: no route of the core injects there.
 */
const [GIT_HOST, API_HOST, , ARCHIVE_HOST] = GITHUB_INJECT_HOSTS;

/** One rule of the injector's credential stage: the token may attach on this host, with these methods, on these paths. */
export interface SecretsPathRule {
  readonly host: (typeof GITHUB_INJECT_HOSTS)[number];
  readonly methods: readonly string[];
  readonly paths: readonly string[];
}

/** What a rule's path may be built from: no glob character, no uppercase (the injector compares case-sensitively). */
const REPOSITORY_NAME = /^[a-z0-9][a-z0-9_-]*\/(?!\.{1,2}$)[a-z0-9._-]+$/;

/**
 * The paths a token may attach on (PR-3e, CTO E5): every route the core can inject, and nothing outside these repositories but
 * GraphQL's one address. It is the second bound: the first is that only the hook's `inject` arm writes the stand-in. A new
 * inject route needs its path here, or it goes upstream with the stand-in in place of the token (the drift test in egress-chain.test.ts goes red first).
 *
 * @param repositories - the session's lowercase `owner/repo` allowlist
 * @param repositoryIds - the ids of those repositories (CTO E8), read only
 * @throws Error when a list is empty or a name could not be a path pattern: the injector reads a rule without paths as
 *   "every path", so an empty list must never be rendered
 */
export function secretsPathRules(repositories: readonly string[], repositoryIds: readonly number[]): readonly SecretsPathRule[] {
  if (repositories.length === 0 || repositoryIds.length === 0) throw new Error("no repository to scope the credential to");
  if (!repositories.every((r) => REPOSITORY_NAME.test(r))) throw new Error("a repository name that cannot be a path pattern");
  return [
    { host: API_HOST, methods: ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"], paths: repositories.map((r) => `/repos/${r}/*`) },
    { host: API_HOST, methods: ["GET", "HEAD"], paths: repositoryIds.map((id) => `/repositories/${id}/*`) },
    // #14892: this address names no repository, so for GraphQL the hook and the token's own scope are the only two controls.
    { host: API_HOST, methods: ["POST"], paths: ["/graphql"] },
    { host: ARCHIVE_HOST, methods: ["GET", "HEAD"], paths: repositories.map((r) => `/${r}/*`) },
    {
      host: GIT_HOST,
      methods: ["GET", "POST"],
      paths: repositories.flatMap((r) => [r, `${r}.git`].flatMap((name) => ["info/refs", "git-upload-pack", "git-receive-pack", "info/lfs/objects/batch"].map((leg) => `/${name}/${leg}`))),
    },
  ];
}

/**
 * The ranges the injector never dials (#14436): every row of the gateway's `infra/egress-deny-cidrs.txt` but two, held to that
 * file by egress-chain.test.ts. Left out are loopback, where it dials the forwarder, and `::ffff:0:0/96`, which can never match
 * because the injector unmaps an address first. For HTTPS it dials only the forwarder, and the gateway's own list judges the
 * destination. A plain-HTTP request it would dial directly, past the forwarder: the hook refuses those, and this list is the
 * bound behind it.
 */
const UPSTREAM_DENY_CIDRS = Object.freeze([
  "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10", "169.254.0.0/16", "0.0.0.0/8", "224.0.0.0/4",
  "240.0.0.0/4", "192.0.0.0/24", "192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "198.18.0.0/15", "192.88.99.0/24",
  "192.175.48.0/24",
  "fc00::/7", "fe80::/10", "::1/128", "::/128", "64:ff9b::/96", "64:ff9b:1::/48", "2002::/16", "2001::/32", "ff00::/8",
  "fec0::/10", "2001:db8::/32", "100::/64",
]);

const q = (s: string | number): string => JSON.stringify(String(s));
const qList = (xs: readonly string[]): string => `[${xs.map((x) => q(x)).join(", ")}]`;

/**
 * The injector's YAML. Every listener on 127.0.0.1 (http, https and metrics cannot be switched off and
 * default to every interface); `tunnel_listen` is the one the forwarder's inject route dials, gated by the hook's CONNECT
 * check (CTO Q3). Transforms in the order grpc -> allowlist -> secrets, so the hook decides before a credential exists and a
 * REJECT ends the pipeline. `max_request_body_bytes` is the vend body cap plus one, so the core sees an over-cap body as over
 * the cap (F71). `upstream_proxy` is the forwarder with the per-chain upstream-only credential (R18); the router-only
 * credential is never in this file (CLO L20).
 *
 * One `secrets` entry, in `replace` mode (PR-3e, CTO E5 to E7): the token goes out only where the `Authorization` header holds
 * the session's stand-in, which only the hook's `inject` arm writes, and only on `secretsPathRules`. In `inject` mode the
 * injector would add the token to every request a rule matches, whatever the hook decided. `match_headers` is never empty: an
 * empty list means every header. Every rule asks for `require_tls`: the token goes only into a request that reached the injector
 * inside TLS. The hook already refuses a plain-HTTP one, which has no server name; this holds if the hook ever did not.
 */
export function renderInjectorConfig(o: InjectorConfigInput): string {
  const f = (name: string) => q(join(o.dir, name));
  return [
    "# rendered by server/egress-chain.ts for one chain; mode 0600 in a 0700 tmpfs directory",
    "dns:",
    "  enabled: false",
    "proxy:",
    `  tunnel_listen: ${q(`127.0.0.1:${o.tunnelPort}`)}`,
    `  http_listen: ${q(`127.0.0.1:${o.httpPort}`)}`,
    `  https_listen: ${q(`127.0.0.1:${o.httpsPort}`)}`,
    `  max_request_body_bytes: ${VEND_BODY_CAP_BYTES + 1}`,
    `  upstream_response_header_timeout: "30s"`,
    `  upstream_deny_cidrs: ${qList(UPSTREAM_DENY_CIDRS)}`,
    "  upstream_proxy:",
    `    https_proxy: ${q(`http://upstream:${o.upstreamCredential}@127.0.0.1:${o.forwarderPort}`)}`,
    "metrics:",
    `  listen: ${q(`127.0.0.1:${o.metricsPort}`)}`,
    "tls:",
    "  mode: mitm",
    `  ca_cert: ${f(INJECTOR_FILES.sessionCaCert)}`,
    `  ca_key: ${f(INJECTOR_FILES.sessionCaKey)}`,
    "  leaf_cert_expiry_hours: 24",
    "transforms:",
    "  - name: grpc",
    "    config:",
    "      name: soleur-egress-hook",
    `      target: ${q(`unix://${join(o.dir, CHAIN_FILES.hookSocket)}`)}`,
    "      send_request_body: true",
    "      tls:",
    "        enabled: true",
    `        ca_cert: ${f(INJECTOR_FILES.hookServerRoot)}`,
    `        cert: ${f(INJECTOR_FILES.hookClientCert)}`,
    `        key: ${f(INJECTOR_FILES.hookClientKey)}`,
    "  - name: allowlist",
    "    config:",
    `      domains: ${qList(GITHUB_INJECT_HOSTS)}`,
    "  - name: secrets",
    "    config:",
    "      secrets:",
    "        - source:",
    "            type: file",
    `            path: ${f(INJECTOR_FILES.token)}`,
    "          replace:",
    `            proxy_value: ${q(o.credentialStandIn)}`,
    '            match_headers: ["Authorization"]',
    "          rules:",
    ...secretsPathRules(o.repositories, o.repositoryIds).flatMap((r) => [`            - host: ${q(r.host)}`, `              methods: ${qList(r.methods)}`, `              paths: ${qList(r.paths)}`, "              require_tls: true"]),
    "log:",
    '  level: "info"',
    "",
  ].join("\n");
}

// ---------------------------------------------------------------------------------------------------------------------------
// Emitters (memo item 4, CLO L6, L17: ids in extra only, closed-set tags, no error text)
// ---------------------------------------------------------------------------------------------------------------------------

/** The `chain-refused` stages that are a pino info line only, never Sentry (R14; CTO R1), with their log message. */
const PINO_ONLY_REFUSAL = { "scope-empty": "empty scope", "web-off": "web access off", "flag-unreadable": "flag unreadable" } as const;

/**
 * `chain-refused` (F2): Sentry for `b1-refused`, `mint-failed`, `spawn-failed` and `repository-fork-network`; `scope-empty`,
 * `web-off` and `flag-unreadable` are a pino info line only (R14; CTO R1).
 * The Phase 6 seam calls this for `b1-refused` with the workspace id and the failed condition's name in `extra`, and for its
 * own pre-spawn `spawn-failed` with the `step`.
 */
/** `chain-refused`'s optional `extra` fields: ids and closed-set tokens only (memo item 4). */
export interface ChainRefusedExtra {
  workspaceId?: string;
  /** The B-1 condition that refused (`B1_REFUSAL_CONDITIONS`). */
  condition?: string;
  /** The pre-spawn step a seam-side `spawn-failed` failed at (`PRE_SPAWN_STEPS` in b1-seam.ts). */
  step?: string;
}

export function reportEgressChainRefused(conversationId: string, stage: ChainRefusedStage, extra: ChainRefusedExtra = {}): void {
  if (stage === "scope-empty" || stage === "web-off" || stage === "flag-unreadable") {
    log.info({ feature: "egress-chain", op: "chain-refused", session: conversationId, stage }, `egress chain refused: ${PINO_ONLY_REFUSAL[stage]}`);
    return;
  }
  reportSilentFallback(null, {
    feature: "egress-chain",
    op: "chain-refused",
    message: "egress chain refused",
    tags: { stage },
    fingerprint: ["egress-chain-refused", stage],
    extra: { conversationId, ...extra },
  });
}

/**
 * Records a refusal for a conversation that got no chain (the tombstone the notice hook reads) and reports it. `notice` feeds
 * the session's texts only (CTO R8): it is kept apart from `extra`, so it never reaches Sentry or pino. Its `repoNotConnected` is
 * recorded only on a `scope-empty` refusal, its `chainCap` only on a `spawn-failed` one.
 */
export function refuseEgressChain(
  conversationId: string,
  stage: ChainRefusedStage,
  extra: ChainRefusedExtra = {},
  notice: { repoNotConnected?: boolean; chainCap?: boolean } = {},
): void {
  const prior = registry.chains.get(conversationId);
  if (prior && (prior.state === "starting" || prior.state === "live")) disposeEgressChain(conversationId, "superseded");
  registry.generation += 1;
  const marker =
    stage === "scope-empty" && notice.repoNotConnected === true
      ? { repoNotConnected: true as const }
      : stage === "spawn-failed" && notice.chainCap === true
        ? { chainCap: true as const }
        : {};
  registry.chains.set(conversationId, { conversationId, generation: registry.generation, state: "ended", cause: "refused", stage, ...marker, rt: null });
  reportEgressChainRefused(conversationId, stage, extra);
}

/** Whether `key` may be reported now: at most once per `MIRROR_DEBOUNCE_MS`, counted from its last report, so a client that never stops is still seen. */
function isDue<K>(reportedAt: Map<K, number>, key: K): boolean {
  const now = Date.now();
  const last = reportedAt.get(key);
  if (last !== undefined && now - last < MIRROR_DEBOUNCE_MS) return false;
  reportedAt.set(key, now);
  return true;
}

/**
 * Never throws: the hook's fault notices are a closed set (memo item 4), reported with the op as a tag and nothing else. A
 * fault can be agent-triggered once per connection (`connect-refused`), so each chain reports an op at most once per
 * `MIRROR_DEBOUNCE_MS` (CTO R6) and counts the rest for its end line (`hook_faults_suppressed`).
 */
function reportHookFault(rec: ChainRecord, rt: ChainRuntime, op: HookFaultOp): void {
  if (!isDue(rt.hookFaultReportedAt, op)) {
    rt.hookFaultsSuppressed.set(op, (rt.hookFaultsSuppressed.get(op) ?? 0) + 1);
    return;
  }
  mirrorWithDebounce(
    null,
    {
      feature: "egress-chain",
      op: "hook-fault",
      message: "egress chain hook fault",
      tags: { fault_op: op },
      fingerprint: ["egress-chain-hook-fault", op],
      extra: { conversationId: rec.conversationId },
    },
    `${rec.conversationId}:${rec.generation}`,
    `egress-chain-hook-fault:${op}`,
  );
}

// ---------------------------------------------------------------------------------------------------------------------------
// Dispose, death, expiry (F3, R2, R3, R21)
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * SIGKILL the chain's process group when any live process in it is one of this chain's (R21: also after the leader died).
 * The known members (the leader and the injector) are checked first; the full `/proc` scan runs only when neither qualifies
 * (CTO R7), for a stray member left after both died.
 */
function killChainGroup(rt: ChainRuntime): void {
  if (rt.pgid > 0) {
    const isMember = (pid: number): boolean => {
      const st = procStat(rt.io.proc, pid);
      return st !== null && st.pgrp === rt.pgid && st.state !== "Z" && isChainArgv(procArgv(rt.io.proc, pid), rt.hookPath, rt.dir);
    };
    const known = [rt.pgid, rt.injectorPid].filter((p): p is number => p !== null);
    const member = known.some(isMember) || procPids(rt.io.proc).some(isMember);
    if (member) {
      try {
        rt.io.kill(-rt.pgid, "SIGKILL");
      } catch (err) {
        reportSilentFallback(null, { feature: "egress-chain", op: "group-kill", message: "egress chain group kill failed", extra: { pgid: rt.pgid, code: errnoCode(err), error_class: errorClass(err) } });
      }
    }
  }
  // The handle itself: node has not reaped it while it runs, so its pid cannot have been reused.
  if (rt.proc.exitCode === null && rt.proc.signalCode === null) {
    try {
      rt.proc.kill("SIGKILL");
    } catch {
      // Already gone.
    }
  }
}

/**
 * Starts a revoke now (before the directory goes) and never throws. `revokeInstallationToken` never rejects and reports its
 * own failures (`feature: github-app`, `op: revoke-installation-token`); `failed` runs for an injected or future revoke that
 * rejects or throws synchronously.
 */
function revokeBestEffort(io: EgressChainIo, token: string, failed: () => void = () => {}): void {
  try {
    void io.revoke(token).catch(failed);
  } catch {
    failed();
  }
}

function revokeToken(rt: ChainRuntime, conversationId: string): void {
  const token = rt.token;
  rt.token = null;
  if (token === null) return;
  revokeBestEffort(rt.io, token, () =>
    reportSilentFallback(null, { feature: "egress-chain", op: "token-revoke-failed", message: "egress chain token revoke failed", extra: { conversationId } }),
  );
}

/** The chain's suppressed hook-fault counts (CTO R6), for its end line; undefined when none was suppressed. */
function suppressedFaults(rt: ChainRuntime | null): Partial<Record<HookFaultOp, number>> | undefined {
  if (!rt || rt.hookFaultsSuppressed.size === 0) return undefined;
  return Object.fromEntries(rt.hookFaultsSuppressed) as Partial<Record<HookFaultOp, number>>;
}

/** The chain's counted dep timeouts (CTO fix-round R6), for its end line; undefined when none was counted. */
function countedDepTimeouts(rt: ChainRuntime | null): Partial<Record<HookRequestType, number>> | undefined {
  if (!rt || rt.depTimeouts.size === 0) return undefined;
  return Object.fromEntries(rt.depTimeouts) as Partial<Record<HookRequestType, number>>;
}

/** The end-line counts, each key present only when non-empty. */
function endCounts(rt: ChainRuntime | null): {
  hook_faults_suppressed?: Partial<Record<HookFaultOp, number>>;
  dep_timeouts?: Partial<Record<HookRequestType, number>>;
  in_flight_cap_hits?: number;
} {
  const suppressed = suppressedFaults(rt);
  const deps = countedDepTimeouts(rt);
  const capHits = rt && rt.inFlightCapHits > 0 ? rt.inFlightCapHits : undefined;
  return {
    ...(suppressed ? { hook_faults_suppressed: suppressed } : {}),
    ...(deps ? { dep_timeouts: deps } : {}),
    ...(capHits !== undefined ? { in_flight_cap_hits: capHits } : {}),
  };
}

function releaseRuntime(rec: ChainRecord, rt: ChainRuntime): void {
  rt.io.clearInterval(rt.watchdog);
  rt.io.clearTimeout(rt.expiryTimer);
  for (const [, wake] of rt.probeWaiters) wake();
  rt.probeWaiters.clear();
  try {
    rt.channel?.destroy();
  } catch {
    // Already closed.
  }
  rt.channel = null;
  killChainGroup(rt);
  revokeToken(rt, rec.conversationId);
  try {
    rmSync(rt.dir, { recursive: true, force: true });
  } catch (err) {
    reportSilentFallback(null, {
      feature: "egress-chain",
      op: "dir-cleanup",
      message: "egress chain directory cleanup failed",
      extra: { conversationId: rec.conversationId, code: errnoCode(err), error_class: errorClass(err) },
    });
  }
}

/**
 * Ends a conversation's chain (F3). Idempotent and generation-guarded (`generation`, when given, must be the registered one).
 * Sets `state = "disposing"` and the cause BEFORE any signal (Guard 7 row 3c: an exit the kill causes then finds no live
 * chain and fires no `egress-chain-dead`), then kills the group, revokes the token and removes the directory, and keeps a
 * secret-free tombstone; `session-end` removes the record. Never throws.
 */
export function disposeEgressChain(conversationId: string, cause: ChainEndCause, generation?: number): void {
  const rec = registry.chains.get(conversationId);
  if (!rec || (generation !== undefined && rec.generation !== generation)) return;
  try {
    if (rec.state === "starting" || rec.state === "live") {
      rec.state = "disposing";
      rec.cause = cause;
      const rt = rec.rt;
      rec.rt = null;
      const counts = endCounts(rt);
      const counted = Object.keys(counts).length > 0;
      if (rt) releaseRuntime(rec, rt);
      rec.state = "ended";
      if (cause === "token-expiry") {
        // Warn only when it carries a count (CTO fix-round R5): a clean expiry is every live chain's normal end, at info.
        (counted ? log.warn : log.info).call(
          log,
          { feature: "egress-chain", op: "token-expiry", session: conversationId, generation: rec.generation, ...counts },
          "egress chain ended at token expiry",
        );
        try {
          Sentry.addBreadcrumb?.({ category: "egress-chain", message: "token-expiry", level: "info" });
        } catch {
          // Breadcrumbs are best effort.
        }
      } else if (counted && cause !== "chain-dead") {
        // chain-dead's own SOLEUR_EGRESS_CHAIN_DEAD line carries the counts; every other end has no line of its own.
        log.warn({ feature: "egress-chain", op: "chain-ended", session: conversationId, generation: rec.generation, cause, ...counts }, "egress chain ended");
      }
    }
  } catch (err) {
    reportSilentFallback(null, { feature: "egress-chain", op: "dispose", message: "egress chain dispose failed", extra: { conversationId, code: errnoCode(err), error_class: errorClass(err) } });
  } finally {
    // session-end and factory-throw drop the record (CQ-8). On factory-throw either the Query never ran, or it runs with a chain
    // that never went live (the session-files write failed after the spawn): `factory-throw` selects no notice either way.
    if ((cause === "session-end" || cause === "factory-throw") && registry.chains.get(conversationId) === rec) registry.chains.delete(conversationId);
  }
}

export interface ChainDeadDiag {
  exit_code?: number | null;
  signal?: string | null;
}

/**
 * A live chain stopped (G6, R3, R16): one `egress-chain-dead` event and the `SOLEUR_EGRESS_CHAIN_DEAD` line, then dispose
 * with cause `chain-dead`. Only a chain found `live` (a disposing, ended, starting or superseded one is not: F3), and only
 * the registered generation when one is given. Returns whether it fired. Never throws.
 */
export function markChainDead(conversationId: string, stage: ChainDeadStage, diag: ChainDeadDiag = {}, generation?: number): boolean {
  const rec = registry.chains.get(conversationId);
  if (!rec || rec.state !== "live" || !rec.rt || (generation !== undefined && rec.generation !== generation)) return false;
  const rt = rec.rt;
  const now = rt.io.now();
  const pidAlive = isAlive(rt.io.proc, rt.pgid) || (rt.injectorPid !== null && isAlive(rt.io.proc, rt.injectorPid));
  rec.stage = stage;
  try {
    log.warn(
      { feature: "egress-chain", op: "egress-chain-dead", session: conversationId, stage, ...endCounts(rt) },
      `SOLEUR_EGRESS_CHAIN_DEAD session=${conversationId} reason=${stage}`,
    );
    reportSilentFallback(null, {
      feature: "egress-chain",
      op: "egress-chain-dead",
      message: "egress-chain-dead",
      tags: { stage },
      fingerprint: ["egress-chain-dead", stage],
      extra: {
        conversationId,
        last_ok_ms: now - rt.lastOkAt,
        pid_alive: pidAlive,
        exit_code: diag.exit_code ?? rt.hookExit?.code ?? null,
        signal: diag.signal ?? rt.hookExit?.signal ?? null,
        uptime_ms: now - rt.liveAt,
        rss_kb_last: rt.rssKbLast,
      },
    });
  } catch {
    // The emit is best effort; the dispose below is not.
  }
  disposeEgressChain(conversationId, "chain-dead", rec.generation);
  return true;
}

/**
 * The forwarder latched its inject route (CTO R4), for the chain `generation` that armed it. A live chain is marked dead
 * (stage `route-latched`); a chain still starting fails its start at `arm` (spawn-failed), so a chain that can never serve
 * is never live. Any other state, or another generation: nothing. Never throws.
 */
export function noteRouteLatched(conversationId: string, generation: number): void {
  const rec = registry.chains.get(conversationId);
  if (!rec || rec.generation !== generation) return;
  if (rec.state === "starting") {
    if (rec.rt) rec.rt.routeLatched = true;
    return;
  }
  markChainDead(conversationId, "route-latched", {}, generation);
}

// ---------------------------------------------------------------------------------------------------------------------------
// The channel (dispatcher side)
// ---------------------------------------------------------------------------------------------------------------------------

const ERROR_CODE = /^[A-Za-z0-9_:-]{1,64}$/;

function send(rt: ChainRuntime, msg: DispatcherMessage): boolean {
  const parsed = DispatcherMessageSchema.safeParse(msg);
  if (!parsed.success || !rt.channel) return false;
  try {
    rt.channel.write(encodeFrame(parsed.data));
    return true;
  } catch {
    return false;
  }
}

/** The hook's requests: the messages that carry an id the reply echoes (`HOOK_REQUEST_TYPES`; `probe.ok` answers the dispatcher instead). */
type HookRequest = Extract<HookMessage, { type: HookRequestType }>;

/**
 * The hook core's own deadline per request type (CTO fr2 R1; vend-limits.ts, enforced in intercept.ts and vend-decision.ts):
 * a dep call still pending past it has already been given up on by the hook, so it is logged as `channel-dep-timeout`.
 * Typed over `HookRequestType`, so a new request type must name its deadline here.
 */
export const HOOK_SIDE_DEADLINE_MS: Readonly<Record<HookRequestType, number>> = {
  readFlag: VEND_FLAG_READ_DEADLINE_MS,
  readWebAccess: VEND_WEB_READ_DEADLINE_MS,
  listLive: VEND_LIST_DEADLINE_MS,
  consume: VEND_CONSUME_DEADLINE_MS,
  createVend: VEND_CREATE_HOOK_DEADLINE_MS,
};

/** `withinDepDeadline`'s rejection: it carries no `code`, so the backstop's reply is `error.res` with none (A4). */
class DepDeadlineError extends Error {
  constructor() {
    super("egress chain dep deadline");
    this.name = "DepDeadlineError";
  }
}

/** A dep call bounded by `CHANNEL_DEP_DEADLINE_MS` (A4): past it the request is answered `error.res` with no code. */
function withinDepDeadline<T>(rt: ChainRuntime, p: Promise<T>): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = rt.io.setTimeout(() => reject(new DepDeadlineError()), CHANNEL_DEP_DEADLINE_MS);
    p.then(
      (v) => {
        rt.io.clearTimeout(timer);
        resolve(v);
      },
      (e: unknown) => {
        rt.io.clearTimeout(timer);
        reject(e);
      },
    );
  });
}

/**
 * A dep call passed the hook's deadline for its request type (CTO fix-round R6, fr2 R1). The agent can trigger the requests on
 * every git or gh connection, so the first per request type per chain is a warn line and the rest are counted for the end line
 * (`dep_timeouts`). No Sentry event: the hook's fault path already reports a channel failure.
 */
function noteDepTimeout(rec: ChainRecord, rt: ChainRuntime, request: HookRequestType, deadlineMs: number): void {
  if (rt.depTimeoutLogged.has(request)) {
    rt.depTimeouts.set(request, (rt.depTimeouts.get(request) ?? 0) + 1);
    return;
  }
  rt.depTimeoutLogged.add(request);
  log.warn(
    { feature: "egress-chain", op: "channel-dep-timeout", session: rec.conversationId, generation: rec.generation, request, deadline_ms: deadlineMs },
    "egress chain channel dep timed out",
  );
}

/**
 * First hit of the socketpair in-flight request cap per chain logs warn `channel-in-flight-cap`; subsequent hits are
 * counted into `in_flight_cap_hits` on the chain's end line (CTO T4, S-F4 / CLO L31(c)).
 */
function noteInFlightCap(rec: ChainRecord, rt: ChainRuntime): void {
  if (rt.inFlightCapLogged) {
    rt.inFlightCapHits += 1;
    return;
  }
  rt.inFlightCapLogged = true;
  log.warn(
    { feature: "egress-chain", op: "channel-in-flight-cap", session: rec.conversationId, generation: rec.generation, cap: MAX_CHANNEL_IN_FLIGHT_REQUESTS },
    "egress chain channel in-flight request cap reached",
  );
}

async function answer(rec: ChainRecord, rt: ChainRuntime, m: HookRequest): Promise<void> {
  const id = m.id;
  let reply: DispatcherMessage;
  // CTO fr2 R1: the hook gives up at its own per-type deadline, well before the 25 s backstop; log the pass there.
  const hookDeadline = HOOK_SIDE_DEADLINE_MS[m.type];
  let slowTimer: unknown;
  try {
    slowTimer = rt.io.setTimeout(() => {
      if (rec.rt === rt) noteDepTimeout(rec, rt, m.type, hookDeadline);
    }, hookDeadline);
    switch (m.type) {
      case "readFlag":
        reply = { v: CHANNEL_PROTOCOL_VERSION, type: "readFlag.res", id, flag: await withinDepDeadline(rt, rt.deps.readFlag()) };
        break;
      case "readWebAccess":
        reply = { v: CHANNEL_PROTOCOL_VERSION, type: "readWebAccess.res", id, on: (await withinDepDeadline(rt, rt.deps.readWebAccess())) === true };
        break;
      case "listLive":
        reply = { v: CHANNEL_PROTOCOL_VERSION, type: "listLive.res", id, rows: await withinDepDeadline(rt, rt.deps.listLive()) };
        break;
      case "consume":
        reply = { v: CHANNEL_PROTOCOL_VERSION, type: "consume.res", id, result: await withinDepDeadline(rt, rt.deps.consume(m.approvalId, m.hash)) };
        break;
      case "createVend":
        reply = { v: CHANNEL_PROTOCOL_VERSION, type: "createVend.res", id, outcome: await withinDepDeadline(rt, rt.deps.createVend(m.request)) };
        break;
      default: {
        const unhandled: never = m;
        void unhandled;
        return;
      }
    }
  } catch (err) {
    const code = (err as { code?: unknown } | null)?.code;
    reply = { v: CHANNEL_PROTOCOL_VERSION, type: "error.res", id, ...(typeof code === "string" && ERROR_CODE.test(code) ? { code } : {}) };
  } finally {
    if (slowTimer !== undefined) rt.io.clearTimeout(slowTimer);
    rt.inFlightRequests = Math.max(0, rt.inFlightRequests - 1);
  }
  if (rec.rt !== rt) return; // disposed while the dispatcher-side call ran
  // A reply the schema refuses (a dep returned a shape outside the closed set) is answered as an error, never sent raw.
  if (!send(rt, reply)) send(rt, { v: CHANNEL_PROTOCOL_VERSION, type: "error.res", id });
}

function noteStartFailed(rt: ChainRuntime, reason: StartFailReason): void {
  rt.failReason ??= reason;
  rt.onStartFailed?.();
}

/** Code 0 without a signal is the injector's own return after a listener did not start; both unknown is not that. */
function injectorEndReason(m: Extract<HookMessage, { type: "fault" }>): StartFailReason {
  if (m.op === "injector-spawn") return "injector-spawn";
  if (m.signal) return "injector-signal";
  return m.code === 0 ? "injector-exit-zero" : "injector-exit-error";
}

function onHookMessage(rec: ChainRecord, rt: ChainRuntime, m: HookMessage): void {
  switch (m.type) {
    case "probe.ok": {
      const wake = rt.probeWaiters.get(m.id);
      if (wake) {
        rt.probeWaiters.delete(m.id);
        wake();
      }
      if (rt.outstandingProbe === m.id) {
        rt.outstandingProbe = null;
        rt.misses = 0;
        rt.lastOkAt = rt.io.now();
      }
      return;
    }
    case "fault":
      if (m.op === "injector-exit" || m.op === "injector-spawn") {
        rt.injectorGone = true;
        noteStartFailed(rt, injectorEndReason(m));
        // The injector's own exit (A3): closed-set values the hook relayed, so the event tells an OOM kill from a config error.
        if (rec.state === "live") markChainDead(rec.conversationId, "injector-exit", { exit_code: m.code ?? null, signal: m.signal ?? null }, rec.generation);
        return;
      }
      reportHookFault(rec, rt, m.op);
      return;
    case "audit.vended":
      try {
        rt.deps.audit.vended(m.fields);
      } catch {
        // An audit emitter never ends the chain.
      }
      return;
    case "audit.refused":
      try {
        rt.deps.audit.refused(m.fields);
      } catch {
        // An audit emitter never ends the chain.
      }
      return;
    case "readFlag":
    case "readWebAccess":
    case "listLive":
    case "consume":
    case "createVend":
      if (rt.inFlightRequests >= MAX_CHANNEL_IN_FLIGHT_REQUESTS) {
        noteInFlightCap(rec, rt);
        send(rt, { v: CHANNEL_PROTOCOL_VERSION, type: "error.res", id: m.id, code: "too_many_requests" });
        return;
      }
      rt.inFlightRequests += 1;
      void answer(rec, rt, m);
      return;
    default: {
      const unhandled: never = m;
      void unhandled;
    }
  }
}

/**
 * The hook broke the protocol (an unknown type, an extra field, a schema miss, an over-cap frame or a line that is not
 * JSON): close the channel and kill the group. A live chain is then marked dead by the hook's exit (`hook-exit`); a starting
 * one fails its readiness wait.
 */
function onChannelBroken(rt: ChainRuntime): void {
  try {
    rt.channel?.destroy();
  } catch {
    // Already closed.
  }
  rt.channel = null;
  noteStartFailed(rt, "hook-gone");
  killChainGroup(rt);
}

function attachChannel(rec: ChainRecord, rt: ChainRuntime, channel: Duplex): void {
  rt.channel = channel;
  const decoder = new FrameDecoder(HookMessageSchema);
  channel.on("error", () => onChannelBroken(rt));
  channel.on("data", (chunk: Buffer) => {
    if (rec.rt !== rt) return;
    let msgs: HookMessage[];
    try {
      msgs = decoder.push(chunk);
    } catch (err) {
      if (err instanceof ChannelProtocolError) onChannelBroken(rt);
      return;
    }
    for (const m of msgs) {
      if (rec.rt !== rt) return;
      onHookMessage(rec, rt, m);
    }
  });
}

function sendProbe(rt: ChainRuntime): number {
  const id = rt.nextProbeId++;
  send(rt, { v: CHANNEL_PROTOCOL_VERSION, type: "probe", id });
  return id;
}

/** The watchdog tick (G6): a probe unanswered by the next tick is a miss; three in a row is `probe-timeout`. */
function watchdogTick(rec: ChainRecord, rt: ChainRuntime): void {
  if (rec.rt !== rt || rec.state !== "live") return;
  if (rt.outstandingProbe !== null) {
    rt.misses += 1;
    if (rt.misses >= WATCHDOG_MAX_MISSES) {
      markChainDead(rec.conversationId, "probe-timeout", {}, rec.generation);
      return;
    }
  }
  if (rt.injectorPid !== null) {
    const st = procStat(rt.io.proc, rt.injectorPid);
    if (!st || st.pgrp !== rt.pgid || st.state === "Z") {
      markChainDead(rec.conversationId, "injector-exit", {}, rec.generation);
      return;
    }
  }
  rt.rssKbLast = rssKb(rt.io.proc, rt.pgid) + rssKb(rt.io.proc, rt.injectorPid);
  rt.outstandingProbe = sendProbe(rt);
}

// ---------------------------------------------------------------------------------------------------------------------------
// Spawn
// ---------------------------------------------------------------------------------------------------------------------------

export type EgressChainSpawnOutcome =
  | { ok: true; generation: number; caCertPem: string; caCertPath: string }
  /** `disposed`: a teardown (web-off, superseded, ...) ended the chain while it started; its cause is on the tombstone. */
  | { ok: false; stage: ChainRefusedStage | "disposed" };

class SpawnFailure extends Error {
  constructor(
    readonly stage: ChainRefusedStage,
    readonly step: SpawnStep | "mint",
  ) {
    super(`egress chain spawn failed at ${step}`);
  }
}

const credential = (): string => randomBytes(24).toString("base64url");

/** The runtime's process before the hook is spawned: already exited, so nothing signals it. */
const NO_PROCESS = Object.freeze({ exitCode: 0, signalCode: null, pid: undefined, kill: () => false }) as unknown as ChildProcess;

/** Creates the root (0700, not a symlink, ours) and the chain directory under it, and checks tmpfs (R9). */
function makeChainDir(io: EgressChainIo, chainId: string): string {
  mkdirSync(io.root, { recursive: true, mode: 0o700 });
  const st = lstatSync(io.root);
  if (!st.isDirectory() || st.isSymbolicLink() || (typeof process.getuid === "function" && st.uid !== process.getuid())) {
    throw new SpawnFailure("spawn-failed", "root");
  }
  chmodSync(io.root, 0o700);
  const dir = join(io.root, chainId);
  mkdirSync(dir, { mode: 0o700 });
  chmodSync(dir, 0o700);
  if (io.statfsType(dir) !== TMPFS_MAGIC) throw new SpawnFailure("spawn-failed", "tmpfs");
  return dir;
}

function writeSecret(dir: string, name: string, content: string): void {
  const p = join(dir, name);
  writeFileSync(p, content, { mode: 0o600, flag: "wx" });
  chmodSync(p, 0o600);
}

function hookEnv(): NodeJS.ProcessEnv {
  const env: Record<string, string | undefined> = {};
  for (const k of HOOK_ENV_KEYS) env[k] = k === "PATH" ? (process.env.PATH ?? "/usr/local/bin:/usr/bin:/bin") : process.env[k];
  return env as NodeJS.ProcessEnv;
}

/** Waits for `cond` (polled) until `ms`; false on timeout or when `abort` turns true. */
async function waitFor(io: EgressChainIo, ms: number, cond: () => boolean | Promise<boolean>, abort: () => boolean): Promise<boolean> {
  const deadline = io.now() + ms;
  for (;;) {
    if (abort()) return false;
    if (await cond()) return true;
    if (abort() || io.now() >= deadline) return false;
    await new Promise<void>((r) => io.setTimeout(r, READY_POLL_MS));
  }
}

const hookGone = (rt: ChainRuntime): boolean => rt.proc.exitCode !== null || rt.proc.signalCode !== null || rt.hookExit !== null;

function groupGone(rt: ChainRuntime): boolean {
  if (!hookGone(rt)) return false;
  return !procPids(rt.io.proc).some((pid) => {
    const st = procStat(rt.io.proc, pid);
    return st !== null && st.pgrp === rt.pgid && st.state !== "Z" && st.state !== "X";
  });
}

type InjectorPorts = Pick<InjectorConfigInput, "tunnelPort" | "httpPort" | "httpsPort" | "metricsPort">;

/** Four distinct ports, none of `not`; null when a bounded number of draws does not give them (CQ-12). */
async function drawPorts(io: EgressChainIo, not: InjectorPorts | null): Promise<InjectorPorts | null> {
  const used = new Set(not ? Object.values(not) : []);
  const drawn = new Set<number>();
  for (let i = 0; drawn.size < 4 && i < PORT_DRAWS; i++) {
    const port = await io.freePort();
    if (!used.has(port)) drawn.add(port);
  }
  if (drawn.size < 4) return null;
  const [tunnelPort, httpPort, httpsPort, metricsPort] = [...drawn];
  return { tunnelPort, httpPort, httpsPort, metricsPort };
}

/** One per start: a late event of the first cannot reach the second. */
function newRuntime(io: EgressChainIo, dir: string, deps: EgressChainChannelDeps): ChainRuntime {
  return {
    io,
    dir,
    hookPath: io.hookPath(),
    proc: NO_PROCESS,
    pgid: 0,
    injectorPid: null,
    injectorGone: false,
    failReason: null,
    onStartFailed: null,
    token: null,
    expiresAt: 0,
    channel: null,
    probeWaiters: new Map(),
    nextProbeId: 1,
    outstandingProbe: null,
    misses: 0,
    watchdog: undefined,
    expiryTimer: undefined,
    liveAt: 0,
    lastOkAt: 0,
    rssKbLast: null,
    hookExit: null,
    deps,
    routeLatched: false,
    hookFaultReportedAt: new Map(),
    hookFaultsSuppressed: new Map(),
    github401LoggedAt: new Map(),
    depTimeoutLogged: new Set(),
    depTimeouts: new Map(),
    inFlightRequests: 0,
    inFlightCapLogged: false,
    inFlightCapHits: 0,
  };
}

/**
 * Spawns the session's chain (see the header for the order). Never throws. Resolves `ok` only after the forwarder
 * acknowledged the arm line; any failure leaves nothing behind and reports `chain-refused` (Sentry for `mint-failed`,
 * `spawn-failed` and `repository-fork-network`, a pino line for `scope-empty`).
 */
export async function spawnEgressChain(input: EgressChainSpawnInput, ioOverrides: Partial<EgressChainIo> = {}): Promise<EgressChainSpawnOutcome> {
  const io: EgressChainIo = { ...defaultIo(), ...ioOverrides };
  const { conversationId } = input;

  // One chain per conversation: an earlier one ends first (no notice; F1).
  const prior = registry.chains.get(conversationId);
  if (prior && (prior.state === "starting" || prior.state === "live")) disposeEgressChain(conversationId, "superseded");

  if (input.repositories.length === 0 || input.tokenRepositoryNames.length === 0) {
    refuseEgressChain(conversationId, "scope-empty");
    return { ok: false, stage: "scope-empty" };
  }

  // Host-wide concurrent active chain cap (CTO R16 / CTO-1, #13946 item 8a): count starting + live only (after
  // same-conversation supersede so re-spawning an active conversation reuses its own slot) and refuse synchronously
  // before registering a starting record in registry.chains, makeChainDir, or io.mint with zero new emitted field names.
  // Non-finite overrides (NaN / Infinity) fail closed; undefined falls back to MAX_CONCURRENT_EGRESS_CHAINS.
  const cap = io.maxConcurrentChains ?? MAX_CONCURRENT_EGRESS_CHAINS;
  let activeCount = 0;
  for (const r of registry.chains.values()) {
    if (r.state === "starting" || r.state === "live") activeCount += 1;
  }
  if (!Number.isFinite(cap) || activeCount >= cap) {
    const capStep: SpawnStep = "chain-cap";
    log.warn({ feature: "egress-chain", op: "spawn-step-failed", session: conversationId, step: capStep }, "egress chain spawn failed");
    refuseEgressChain(conversationId, "spawn-failed", {}, { chainCap: true });
    return { ok: false, stage: "spawn-failed" };
  }

  registry.generation += 1;
  const rec: ChainRecord = { conversationId, generation: registry.generation, state: "starting", cause: null, stage: null, rt: null };
  registry.chains.set(conversationId, rec);
  const chainId = randomBytes(16).toString("hex");
  const first = newRuntime(io, join(io.root, chainId), input.channel);
  /** Disposed (or superseded) while starting: the teardown already released whatever was registered. */
  const gone = () => registry.chains.get(conversationId) !== rec || rec.state !== "starting";

  let step: SpawnStep | "mint" = "root";
  try {
    // dir
    first.dir = makeChainDir(io, chainId);
    // A registered runtime is what dispose releases: from here on a teardown removes the directory.
    rec.rt = first;

    // CA and roots (memo item 1: the hook pair is separate from the session CA)
    step = "certs";
    const ca = mintNameConstrainedCa("soleur egress chain session ca", GITHUB_INJECT_HOSTS);
    const serverRoot = mintRoot("soleur egress hook server root");
    const clientRoot = mintRoot("soleur egress hook client root");
    const hookServer = mintLeaf(serverRoot, "soleur egress hook", [HOOK_SERVER_NAME], "serverAuth");
    const hookClient = mintLeaf(clientRoot, "soleur egress injector", [], "clientAuth");

    // mint (one per chain, G7)
    step = "mint";
    let minted: Awaited<ReturnType<typeof mintScopedInstallationToken>>;
    try {
      minted = await io.mint("customer", input.installationId, {
        repositories: input.tokenRepositoryNames,
        allowlist: input.repositories,
        permissions: input.permissions,
      });
    } catch (err) {
      if (err instanceof ScopedMintError && (err.reason === "scope-empty" || err.reason === "repository-fork-network")) {
        throw new SpawnFailure(err.reason, "mint");
      }
      throw new SpawnFailure("mint-failed", "mint");
    }
    if (gone()) {
      // Minted after the teardown: revoke it now (the registered runtime held no token yet).
      revokeBestEffort(io, minted.token, () =>
        reportSilentFallback(null, { feature: "egress-chain", op: "token-revoke-failed", message: "egress chain token revoke failed", extra: { conversationId } }),
      );
      return { ok: false, stage: "disposed" };
    }
    first.token = minted.token;
    first.expiresAt = minted.expiresAt;

    // render
    step = "render";
    // Checked before anything is rendered from it (CTO N8): the config and the hook then read the same validated values.
    const checked = ChannelSessionSchema.safeParse({ ...input.session, repositoryIds: minted.repositories.map((r) => r.id) });
    if (!checked.success) throw new SpawnFailure("spawn-failed", "render");
    const session = checked.data;
    const routerCredential = credential();
    let upstreamCredential = credential();
    while (upstreamCredential === routerCredential) upstreamCredential = credential();
    const firstPorts = await drawPorts(io, null);
    if (firstPorts === null) throw new SpawnFailure("spawn-failed", "render");
    if (gone()) return { ok: false, stage: "disposed" };
    writeSecret(first.dir, INJECTOR_FILES.sessionCaCert, ca.certPem);
    writeSecret(first.dir, INJECTOR_FILES.sessionCaKey, ca.keyPem);
    writeSecret(first.dir, INJECTOR_FILES.hookServerRoot, serverRoot.certPem);
    writeSecret(first.dir, INJECTOR_FILES.hookClientCert, hookClient.certPem);
    writeSecret(first.dir, INJECTOR_FILES.hookClientKey, hookClient.keyPem);
    writeSecret(first.dir, CHAIN_FILES.hookServerCert, hookServer.certPem);
    writeSecret(first.dir, CHAIN_FILES.hookServerKey, hookServer.keyPem);
    writeSecret(first.dir, CHAIN_FILES.hookClientRoot, clientRoot.certPem);
    writeSecret(first.dir, INJECTOR_FILES.token, minted.token);
    // Both starts share this limit until they are ready. The first probe's answer has its own (`FIRST_PROBE_TIMEOUT_MS`).
    const deadline = io.now() + READY_TIMEOUT_MS;
    /** One start: the config, the hook, the injector, the first probe. `rt` is a parameter, so the old hook's handlers keep theirs. */
    const start = async (rt: ChainRuntime, ports: InjectorPorts): Promise<"ready" | "disposed"> => {
      step = "render";
      writeSecret(
        rt.dir,
        CHAIN_FILES.injectorConfig,
        renderInjectorConfig({
          dir: rt.dir,
          ...ports,
          forwarderPort: input.forwarderPort,
          upstreamCredential,
          repositories: session.repositories,
          repositoryIds: session.repositoryIds,
          credentialStandIn: session.credentialStandIn,
        }),
      );

      // hook, as its own process-group leader (R10), with an allowlisted environment (Q6), through prlimit so RLIMIT_CORE is 0 for
      // the hook (it holds decrypted request bodies) and the injector it spawns (CTO R2: soft and hard 0, inherited, and not
      // raisable; prlimit execs node, so the pid, the group and the argv the chain matches are unchanged). The limit stops a core
      // file only when the host `core_pattern` is not a pipe: the kernel ignores RLIMIT_CORE for a piped handler (systemd-coredump,
      // apport), which must honour the limit itself (host `core_pattern` read-back, #13946).
      // `choom` comes first (#14436): this process and the chains share one container, and a session can fill the injector with
      // large bodies, so the kernel must end the chain and not the app. The injector inherits the value; choom execs too.
      step = "hook";
      const proc = io.spawn(CHOOM_BIN, ["-n", "1000", "--", PRLIMIT_BIN, "--core=0", "--", io.nodePath(), `--max-old-space-size=${HOOK_MAX_OLD_SPACE_MB}`, `--max-semi-space-size=${HOOK_MAX_SEMI_SPACE_MB}`, rt.hookPath, HOOK_CHAIN_DIR_FLAG, rt.dir], {
        detached: true,
        env: hookEnv(),
        stdio: ["ignore", "pipe", "pipe", "pipe"],
      });
      rt.proc = proc;
      rt.pgid = proc.pid ?? 0;
      proc.on("error", () => {});
      const generation = rec.generation;
      // The injector's output passes through the hook's stdout and stderr. It carries request paths (B-3): only the line
      // scrubber's closed field set (level, exact inject host or "other", status, method) is logged, never a raw line.
      for (const [stream, name] of [[proc.stdout, "stdout"], [proc.stderr, "stderr"]] as const) {
        pipeScrubbedLines(stream, GITHUB_INJECT_HOSTS, (line) => {
          // `child_level`, never `level`: a second `level` key would shadow pino's numeric one, and the sink's warn filter reads
          // the last duplicate (A1).
          const fields = { feature: "egress-chain", op: "child-line", session: conversationId, generation, stream: name, child_level: line.level, host: line.host, status: line.status, method: line.method };
          // A 401 from an inject host is logged at warn (CTO N10): the only production sign of a token swap that stopped
          // working. A sign, not proof: an anonymous read of `/user` gets 401 too. Bounded: a client in a loop writes one per try.
          const refusedByGithub = line.status === 401 && line.host !== undefined && line.host !== "other";
          const warned = line.level === "warn" || line.level === "warning" || line.level === "error" || line.level === "fatal";
          if (warned || (refusedByGithub && isDue(rt.github401LoggedAt, `${line.host} ${line.method}`))) log.warn(fields, "egress chain child line");
          else log.debug(fields, "egress chain child line");
        });
      }
      proc.on("exit", (code: number | null, signal: NodeJS.Signals | null) => {
        rt.hookExit = { code, signal };
        noteStartFailed(rt, "hook-gone");
        // Identity: only this generation's live chain (dispose racing exit, a superseded chain: nothing; F3).
        const cur = registry.chains.get(conversationId);
        if (cur === rec && cur.rt === rt && cur.state === "live") markChainDead(conversationId, "hook-exit", { exit_code: code, signal }, generation);
      });
      if (!rt.pgid) throw new SpawnFailure("spawn-failed", "hook");
      const channel = proc.stdio[3] as Duplex | null | undefined;
      if (!channel) throw new SpawnFailure("spawn-failed", "hook");
      attachChannel(rec, rt, channel);

      // handshake (memo items 2, 8, 11; CTO Q3): the verifier of the exact Proxy-Authorization value the forwarder sends
      step = "handshake";
      const sent = send(rt, {
        v: CHANNEL_PROTOCOL_VERSION,
        type: "handshake",
        session,
        subkey: input.subkey.toString("base64"),
        routerVerifier: routerCredentialVerifier(routerProxyAuthorizationValue(routerCredential)),
      });
      if (!sent) {
        noteStartFailed(rt, "hook-gone");
        throw new SpawnFailure("spawn-failed", "handshake");
      }

      // the injector inside the group, ready (CTO Q6)
      step = "readiness";
      const ready = await waitFor(
        io,
        Math.max(0, deadline - io.now()),
        async () => {
          if (rt.injectorPid === null) rt.injectorPid = findInjector(rt);
          if (rt.injectorPid === null || !isAlive(io.proc, rt.injectorPid)) return false;
          if (!(await io.connect(ports.tunnelPort))) return false;
          // All four: the injector opens its listeners one by one, and ends when a later one is taken.
          const injector = rt.injectorPid;
          return Object.values(ports).every((port) => {
            const inode = listeningInode(io.proc, port);
            return inode !== null && ownsSocket(io.proc, injector, inode);
          });
        },
        () => gone() || hookGone(rt) || rt.injectorGone || rt.channel === null,
      );
      if (gone()) return "disposed";
      // A last check that came back ready can have outlived the hook: nothing would answer the probe.
      if (!ready || rt.failReason !== null) {
        noteStartFailed(rt, "timeout");
        throw new SpawnFailure("spawn-failed", "readiness");
      }

      // probe
      step = "probe";
      const probeId = sendProbe(rt);
      const answered = await new Promise<boolean>((resolve) => {
        const timer = io.setTimeout(() => {
          rt.probeWaiters.delete(probeId);
          resolve(false);
        }, FIRST_PROBE_TIMEOUT_MS);
        rt.onStartFailed = () => {
          io.clearTimeout(timer);
          resolve(false);
        };
        rt.probeWaiters.set(probeId, () => {
          io.clearTimeout(timer);
          resolve(rec.rt === rt);
        });
      });
      rt.onStartFailed = null;
      if (gone()) return "disposed";
      // The injector's end can arrive in the same read as the answer.
      if (!answered || rt.injectorGone) {
        noteStartFailed(rt, "timeout");
        throw new SpawnFailure("spawn-failed", "probe");
      }
      rt.lastOkAt = io.now();
      return "ready";
    };

    let rt = first;
    let tunnelPort = firstPorts.tunnelPort;
    try {
      if ((await start(first, firstPorts)) === "disposed") return { ok: false, stage: "disposed" };
    } catch (failure) {
      // Once more, only after a clean exit of the injector with the hook still there (CTO rulings Q2 and A to G, 2026-12-30): a
      // listener that cannot start ends it that way, and before the arm no client has seen this chain.
      const again = first.failReason === "injector-exit-zero" && first.channel !== null && !hookGone(first) && deadline - io.now() >= RETRY_MIN_LEFT_MS;
      if (!again) throw failure;
      // The first runtime stays registered until the swap, so a dispose finds it; `releaseRuntime` would revoke the token.
      first.probeWaiters.clear();
      first.channel?.destroy();
      first.channel = null;
      killChainGroup(first);
      const ended = await waitFor(io, OLD_GROUP_WAIT_MS, () => groupGone(first), gone);
      if (gone()) return { ok: false, stage: "disposed" };
      if (!ended) throw failure;
      const ports = await drawPorts(io, firstPorts).catch(() => null);
      if (gone()) return { ok: false, stage: "disposed" };
      if (ports === null) throw failure;
      // From here to the spawn in one tick: the runtime, the token and the files change together.
      const second = newRuntime(io, first.dir, input.channel);
      second.token = first.token;
      second.expiresAt = first.expiresAt;
      first.token = null;
      rec.rt = second;
      rt = second;
      tunnelPort = ports.tunnelPort;
      for (const name of [CHAIN_FILES.injectorConfig, CHAIN_FILES.hookSocket]) rmSync(join(second.dir, name), { force: true });
      if ((await start(second, ports)) === "disposed") return { ok: false, stage: "disposed" };
    }

    // the forwarder's arm line and its acknowledgement (R19): live only after it
    step = "arm";
    try {
      await input.armForwarder(conversationId, { routerCredential, upstreamCredential, tunnelPath: `127.0.0.1:${tunnelPort}`, deadText: CHAIN_DEAD_TEXT });
    } catch {
      throw new SpawnFailure("spawn-failed", "arm");
    }
    if (gone()) return { ok: false, stage: "disposed" };
    if (hookGone(rt) || rt.channel === null || rt.injectorGone || rt.routeLatched) throw new SpawnFailure("spawn-failed", "arm");

    rec.state = "live";
    rt.liveAt = io.now();
    if (rt !== first) {
      log.warn({ feature: "egress-chain", op: "spawn-retry", session: conversationId, reason: first.failReason, attempts: 2 }, "egress chain started on the second attempt");
    }
    rt.watchdog = io.setInterval(() => watchdogTick(rec, rt), WATCHDOG_INTERVAL_MS);
    rt.expiryTimer = io.setTimeout(
      () => disposeEgressChain(conversationId, "token-expiry", rec.generation),
      Math.max(0, rt.expiresAt - TOKEN_EXPIRY_MARGIN_MS - io.now()),
    );
    log.info({ feature: "egress-chain", op: "chain-live", session: conversationId, generation: rec.generation }, "egress chain live");
    return { ok: true, generation: rec.generation, caCertPem: ca.certPem, caCertPath: join(rt.dir, INJECTOR_FILES.sessionCaCert) };
  } catch (err) {
    const failure = err instanceof SpawnFailure ? err : new SpawnFailure("spawn-failed", step);
    if (gone()) return { ok: false, stage: "disposed" };
    // Fail closed, nothing left behind: the same release a dispose does, then the refusal tombstone.
    rec.state = "disposing";
    rec.cause = "refused";
    rec.stage = failure.stage;
    const held = rec.rt;
    // Before the release, whose kill makes the hook exit. Absent while no hook has started.
    const attemptFields = held && (held !== first || held.pgid > 0) ? { attempts: held === first ? 1 : 2, ...(held.failReason ? { reason: held.failReason } : {}) } : {};
    rec.rt = null;
    if (held) releaseRuntime(rec, held);
    else
      try {
        rmSync(first.dir, { recursive: true, force: true });
      } catch {
        // Nothing was created.
      }
    rec.state = "ended";
    if (failure.stage === "spawn-failed") {
      log.warn({ feature: "egress-chain", op: "spawn-step-failed", session: conversationId, step: failure.step, ...attemptFields }, "egress chain spawn failed");
    }
    reportEgressChainRefused(conversationId, failure.stage);
    return { ok: false, stage: failure.stage };
  }
}

// ---------------------------------------------------------------------------------------------------------------------------
// Reaper (dispatcher startup; called by reapOrphanEgressForwarders)
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * Kills every chain process this registry does not hold (by `/proc` cmdline: the constant spawn paths with a directory under
 * the chain root) and removes every chain directory it does not hold, revoking the token found there first. Best effort;
 * never throws.
 */
export function reapOrphanEgressChains(ioOverrides: Partial<EgressChainIo> = {}): void {
  const io: EgressChainIo = { ...defaultIo(), ...ioOverrides };
  const liveDirs = new Set<string>();
  const livePgids = new Set<number>();
  for (const rec of registry.chains.values()) {
    if (rec.rt) {
      liveDirs.add(rec.rt.dir);
      livePgids.add(rec.rt.pgid);
    }
  }
  // No chain root: no chain ever started on this host since boot, so there is nothing to scan for (CTO R7).
  if (!existsSync(io.root)) return;
  const hookPath = io.hookPath();
  const prefix = `${io.root}/`;
  try {
    for (const pid of procPids(io.proc)) {
      if (pid === process.pid) continue;
      const argv = procArgv(io.proc, pid);
      const spawnPath = argv[0] === EGRESS_INJECTOR_PATH || argv.includes(hookPath);
      const chainDir = argv.find((a) => a.startsWith(prefix));
      if (!spawnPath || chainDir === undefined) continue;
      const st = procStat(io.proc, pid);
      if (st && livePgids.has(st.pgrp)) continue;
      if ([...liveDirs].some((d) => chainDir === d || chainDir.startsWith(`${d}/`))) continue;
      try {
        io.kill(pid, "SIGKILL");
        log.info({ feature: "egress-chain", op: "reap", pid }, "egress chain: reaped orphan process");
      } catch (err) {
        reportSilentFallback(null, { feature: "egress-chain", op: "reap-kill", message: "egress chain reaper could not kill an orphan", extra: { pid, code: errnoCode(err), error_class: errorClass(err) } });
      }
    }
  } catch (err) {
    reportSilentFallback(null, { feature: "egress-chain", op: "reap-scan", message: "egress chain reaper could not scan /proc", extra: { code: errnoCode(err), error_class: errorClass(err) } });
  }
  const reportDirs = (err: unknown) =>
    reportSilentFallback(null, {
      feature: "egress-chain",
      op: "reap-dirs",
      message: "egress chain reaper could not clean the chain root",
      extra: { code: errnoCode(err), error_class: errorClass(err) },
    });
  let names: string[];
  try {
    names = readdirSync(io.root);
  } catch (err) {
    reportDirs(err);
    return;
  }
  // Each directory on its own (A9): one that cannot be removed does not leave the later ones, and their tokens, behind.
  for (const name of names) {
    const dir = join(io.root, name);
    if (liveDirs.has(dir)) continue;
    try {
      let token = "";
      try {
        token = readFileSync(join(dir, INJECTOR_FILES.token), "utf8").trim();
      } catch {
        // No token file: nothing to revoke.
      }
      // Revoked first (the call starts before the directory goes); best effort, it reports its own failures.
      if (token !== "") revokeBestEffort(io, token);
      rmSync(dir, { recursive: true, force: true });
      log.info({ feature: "egress-chain", op: "reap-dir" }, "egress chain: removed orphan chain directory");
    } catch (err) {
      reportDirs(err);
    }
  }
}

/** Test seam: forget every chain this process holds (no teardown), and re-arm the once-per-process children-file warn. */
export function __resetEgressChainsForTests(): void {
  registry.chains.clear();
  childrenFallbackWarned = false;
}
