/**
 * #11637 PR-3b2 Phase 5: the egress chain's lifecycle (server/egress-chain.ts). CTO G6, G7, F1-F3, R2, R3, R9, R10, R16,
 * R19-R22, Q3, Q6; CLO memo section 15 items 1, 2, 4, 8, 11 and L20; Guard 6 and Guard 7 rows 3c-3e.
 *
 * Everything runs against an injected world (CTO devex review): a fake hook process with a channel on fd 3, a synthesized
 * /proc, fake loopback connects and ports, a fake mint and revoke, and vitest's fake clock. Real processes (the hook bundle,
 * the pinned injector, the forwarder) run only in the measure workflow (Phase 10). The chain directory and every file in it
 * are real, under a temp root standing in for /dev/shm. Synthesized values only.
 */
import { EventEmitter } from "node:events";
import { createHash, X509Certificate } from "node:crypto";
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PassThrough } from "node:stream";

import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import * as Sentry from "@sentry/nextjs";
import { parse as parseYaml } from "yaml";

const logged = vi.hoisted(() => [] as Array<{ level: string; obj: Record<string, unknown>; msg: string }>);
/** Each call also goes through a real pino instance, so a test can read the serialized JSON line a sink would parse. */
const serialized = vi.hoisted(() => [] as string[]);
vi.mock("@/server/logger", async () => {
  const { default: pino } = await import("pino");
  const real = pino({ level: "trace" }, { write: (line: string) => void serialized.push(line) });
  const at = (level: "debug" | "info" | "warn" | "error") => (obj: Record<string, unknown>, msg: string) => {
    logged.push({ level, obj, msg });
    real[level](obj, msg);
  };
  const child = { debug: at("debug"), info: at("info"), warn: at("warn"), error: at("error") };
  return { default: child, createChildLogger: () => child };
});
vi.mock("@/server/observability", () => ({ reportSilentFallback: vi.fn(), warnSilentFallback: vi.fn(), mirrorWithDebounce: vi.fn(), MIRROR_DEBOUNCE_MS: 5 * 60 * 1000 }));
/** Review fr2 TD F3: a test can make `rmSync` throw for one path (the chain directory); every other call is the real one. */
const fsFault = vi.hoisted(() => ({ rmSync: null as null | ((path: unknown) => void) }));
vi.mock("node:fs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:fs")>();
  const rmSync = ((...a: Parameters<typeof actual.rmSync>) => {
    fsFault.rmSync?.(a[0]);
    return actual.rmSync(...a);
  }) as typeof actual.rmSync;
  return { ...actual, rmSync, default: { ...actual, rmSync } };
});
vi.mock("@sentry/nextjs", () => ({ addBreadcrumb: vi.fn(), captureException: vi.fn(), captureMessage: vi.fn() }));
vi.mock("@/server/github-app", () => {
  class ScopedMintError extends Error {
    constructor(
      public readonly reason: string,
      public readonly status?: number,
    ) {
      super(`scoped installation token refused: ${reason}`);
    }
  }
  return { mintScopedInstallationToken: vi.fn(), revokeInstallationToken: vi.fn(), ScopedMintError };
});

import { VEND_REST_ENDPOINTS } from "@/server/approval/canonical";
import { GRAPHQL_TARGET, matchPolicy, parseRequestTarget, READ_RULES, RECEIVE_PACK_RULES, repositoryCaseTarget, type PolicyRule } from "@/server/credential-broker/egress-policy";
import { BROKER_TOKEN_PERMISSIONS } from "@/server/credential-broker/session-scope";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { vendAgentText } from "@/server/credential-broker/vend-agent-text";
import {
  VEND_BODY_CAP_BYTES,
  VEND_CONSUME_DEADLINE_MS,
  VEND_CREATE_HOOK_DEADLINE_MS,
  VEND_FLAG_READ_DEADLINE_MS,
  VEND_LIST_DEADLINE_MS,
  VEND_WEB_READ_DEADLINE_MS,
} from "@/server/credential-broker/vend-limits";
import {
  CHAIN_DEAD_STAGES,
  CHAIN_DEAD_TEXT,
  CHAIN_END_CAUSES,
  CHAIN_REFUSED_STAGES,
  disposeEgressChain,
  HOOK_SIDE_DEADLINE_MS,
  EGRESS_CHAIN_ROOT,
  EGRESS_INJECTOR_PATH,
  egressChainStatus,
  freeLoopbackPort,
  HOOK_ENV_KEYS,
  INJECTOR_FILES,
  isEgressChainLive,
  markChainDead,
  MAX_CHANNEL_IN_FLIGHT_REQUESTS,
  MAX_CONCURRENT_EGRESS_CHAINS,
  noteRouteLatched,
  READY_TIMEOUT_MS,
  reapOrphanEgressChains,
  refuseEgressChain,
  reportEgressChainRefused,
  spawnEgressChain,
  TMPFS_MAGIC,
  TOKEN_EXPIRY_MARGIN_MS,
  WATCHDOG_INTERVAL_MS,
  __resetEgressChainsForTests,
  type EgressChainArm,
  type EgressChainChannelDeps,
  type EgressChainIo,
  type EgressChainSpawnInput,
  secretsPathRules,
  type SecretsPathRule,
} from "@/server/egress-chain";
import {
  CHAIN_FILES,
  CHANNEL_DEP_DEADLINE_MS,
  CHANNEL_PROTOCOL_VERSION,
  CHANNEL_REQUEST_TIMEOUT_MS,
  encodeFrame,
  FrameDecoder,
  DispatcherMessageSchema,
  routerProxyAuthorizationValue,
  type DispatcherMessage,
  type HookMessage,
} from "@/server/egress-chain/protocol";
import { mintScopedInstallationToken, revokeInstallationToken, ScopedMintError } from "@/server/github-app";
import { mirrorWithDebounce, reportSilentFallback, warnSilentFallback } from "@/server/observability";
import { CHOOM_BIN, PRLIMIT_BIN } from "@/server/prlimit-bin";
import { restVend } from "./helpers/vend-rest-fixture";

import { matchAnyPath } from "./credential-broker/conformance/path-match";
import { injectorDenyCidrs } from "./infra/egress-chain/deny-cidrs.mjs";

// ---------------------------------------------------------------------------------------------------------------------------
// The injected world
// ---------------------------------------------------------------------------------------------------------------------------

const ROOTS = mkdtempSync(join(tmpdir(), "egress-chain-test-"));
afterAll(() => rmSync(ROOTS, { recursive: true, force: true }));

const HOOK_PATH = "/app/infra/egress-hook.mjs";
const NODE = "/usr/local/bin/node";
const CID = "00000003-0000-4000-8000-000000000003";
const TOKEN = "ghs_synthesizedScopedToken0123456789abcd";
const STAND_IN = "soleur-stand-in-synthesized";
/** Distinctive, so a log line that holds it is found by its digits. */
const REPOSITORY_ID = 987654321;

interface FakeProc {
  argv: string[];
  /** The parent (the kernel's children file lists a process under its parent's task). */
  ppid?: number;
  pgrp: number;
  state: string;
  fds: string[];
  rssKb: number;
}

/** The injector ends: before it listens (`start`), or in the same read as the first probe's answer (`probe`). */
interface InjectorExitBehaviour {
  exit: { code: number | null; signal: "SIGKILL" | null };
  at?: "start" | "probe";
  afterMs?: number;
}
type InjectorBehaviour = "ready" | "none" | "squatter" | "fault" | InjectorExitBehaviour;
const EXIT_ZERO: InjectorExitBehaviour = { exit: { code: 0, signal: null } };

interface HookBehaviour {
  /** What the fake hook does after the handshake. */
  injector: InjectorBehaviour;
  answerProbes: boolean;
}

const LISTENERS = ["tunnel_listen", "http_listen", "https_listen", "metrics"] as const;
type ListenerKey = (typeof LISTENERS)[number];
/** The injector's four ports, as its config names them. */
function configPorts(dir: string): Record<ListenerKey, number> {
  const c = parseYaml(readFileSync(join(dir, CHAIN_FILES.injectorConfig), "utf8")) as { proxy: Record<string, string>; metrics: { listen: string } };
  const port = (v: string) => Number(v.split(":")[1]);
  return { tunnel_listen: port(c.proxy.tunnel_listen), http_listen: port(c.proxy.http_listen), https_listen: port(c.proxy.https_listen), metrics: port(c.metrics.listen) };
}

class FakeChannel extends EventEmitter {
  destroyed = false;
  readonly fromDispatcher: DispatcherMessage[] = [];
  private readonly decoder = new FrameDecoder(DispatcherMessageSchema);
  constructor(private readonly onMessage: (m: DispatcherMessage) => void) {
    super();
  }
  write(frame: string): boolean {
    if (this.destroyed) throw new Error("write after destroy");
    for (const m of this.decoder.push(frame)) {
      this.fromDispatcher.push(m);
      this.onMessage(m);
    }
    return true;
  }
  destroy(): void {
    this.destroyed = true;
  }
  /** The hook sends a message (or raw bytes). */
  emitFromHook(m: HookMessage | string): void {
    if (this.destroyed) return;
    this.emit("data", Buffer.from(typeof m === "string" ? m : encodeFrame(m)));
  }
}

class FakeHook extends EventEmitter {
  exitCode: number | null = null;
  signalCode: NodeJS.Signals | null = null;
  readonly stdout = new PassThrough();
  readonly stderr = new PassThrough();
  readonly stdio: unknown[];
  readonly channel: FakeChannel;
  constructor(
    readonly pid: number,
    private readonly world: World,
  ) {
    super();
    this.channel = new FakeChannel((m) => world.onDispatcherMessage(this, m));
    this.stdio = [null, this.stdout, this.stderr, this.channel];
  }
  kill(signal: NodeJS.Signals = "SIGTERM"): boolean {
    this.world.afterKillDelay(() => this.die(null, signal));
    return true;
  }
  die(code: number | null, signal: NodeJS.Signals | null): void {
    if (this.exitCode !== null || this.signalCode !== null) return;
    this.exitCode = code;
    this.signalCode = signal;
    this.world.procs.delete(this.pid);
    this.emit("exit", code, signal);
  }
}

class World {
  readonly procs = new Map<number, FakeProc>();
  readonly listeners: Array<{ port: number; inode: string }> = [];
  readonly kills: Array<[number, string]> = [];
  readonly spawns: Array<{ command: string; args: readonly string[]; options: { detached: boolean; env: NodeJS.ProcessEnv; stdio: unknown[] } }> = [];
  readonly order: string[] = [];
  readonly behaviour: HookBehaviour = { injector: "ready", answerProbes: true };
  /** What each start does, in order; `behaviour.injector` applies once this is empty. */
  injectorPerStart: InjectorBehaviour[] = [];
  /** A listener the injector does not have: nobody listens on the port, or another process does. */
  readonly notOwned: Partial<Record<ListenerKey, "missing" | "foreign">> = {};
  /** How long a killed process takes to go; null: it never goes. */
  killDelayMs: number | null = 0;
  /** What each spawn found: the ports, hook.sock, and the chain processes of earlier groups that were still there. */
  readonly atSpawn: Array<{ ports: Record<ListenerKey, number>; socketLeft: boolean; earlierProcesses: number; tokenOnDisk: string }> = [];
  hooks: FakeHook[] = [];
  nextPid = 4000;
  nextPort = 41000;
  nextInode = 900000;
  statfsType = TMPFS_MAGIC;
  spawnThrows = false;
  /** Full `/proc` directory scans (readdir("/proc")): R7 counts them. */
  procScans = 0;
  /** A kernel without CONFIG_PROC_CHILDREN: the children file cannot be read. */
  childrenUnsupported = false;
  /** A second thread of each process that `task/` lists but that exits before its children file is read (P-N1). */
  vanishingThread = false;
  /** The ports freePort hands out, in order (a test can make it repeat one). */
  portQueue: number[] = [];
  readonly root = mkdtempSync(join(ROOTS, "root-"));
  readonly chainRoot = join(this.root, "soleur-egress-chain");

  get hook(): FakeHook {
    return this.hooks[this.hooks.length - 1];
  }

  addProc(p: Partial<FakeProc> & { argv: string[] }): number {
    const pid = this.nextPid++;
    this.procs.set(pid, { pgrp: pid, state: "S", fds: [], rssKb: 1000, ...p });
    return pid;
  }

  /** The fake hook's protocol side. */
  onDispatcherMessage(hook: FakeHook, m: DispatcherMessage): void {
    if (m.type === "handshake") {
      this.order.push("handshake");
      const dir = this.spawns[this.spawns.length - 1].args.at(-1) as string;
      const config = join(dir, CHAIN_FILES.injectorConfig);
      const ports = configPorts(dir);
      // The real hook binds its socket before it starts the injector; a second bind on the same path would fail.
      writeFileSync(join(dir, CHAIN_FILES.hookSocket), "");
      const b = this.injectorPerStart.shift() ?? this.behaviour.injector;
      this.current = b;
      if (b === "none") return;
      if (b === "fault") {
        queueMicrotask(() => hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-spawn" }));
        return;
      }
      const pid = this.addProc({ argv: [EGRESS_INJECTOR_PATH, "-config", config], ppid: hook.pid, pgrp: hook.pid, fds: [], rssKb: 27140 });
      this.injectorPid = pid;
      this.order.push("injector");
      if (typeof b === "object" && b.at !== "probe") {
        // A listener that fails to start ends the injector with code 0 (premise probe `listen-port-taken`); the hook says so.
        const end = () => {
          this.procs.delete(pid);
          hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", ...b.exit });
        };
        if (b.afterMs) setTimeout(end, b.afterMs);
        else queueMicrotask(end);
        return;
      }
      for (const key of LISTENERS) {
        const state = b === "squatter" && key === "tunnel_listen" ? "foreign" : this.notOwned[key];
        if (state === "missing") continue;
        const inode = String(this.nextInode++);
        // Something else holds the port: connects succeed, the listening inode is not the injector's.
        if (state === "foreign") this.addProc({ argv: ["/usr/bin/socat", "TCP-LISTEN"], fds: [`socket:[${inode}]`] });
        else this.procs.get(pid)!.fds.push(`socket:[${inode}]`);
        this.listeners.push({ port: ports[key], inode });
      }
      return;
    }
    if (m.type === "probe") {
      this.order.push("probe");
      const b = this.current;
      if (typeof b === "object" && b.at === "probe") {
        this.procs.delete(this.injectorPid);
        const answer = encodeFrame({ v: CHANNEL_PROTOCOL_VERSION, type: "probe.ok", id: m.id });
        const notice = encodeFrame({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", ...b.exit });
        queueMicrotask(() => hook.channel.emitFromHook(answer + notice));
        return;
      }
      if (this.behaviour.answerProbes) queueMicrotask(() => hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "probe.ok", id: m.id }));
    }
  }

  readonly proc = {
    readFile: (p: string): string => {
      if (p === "/proc/net/tcp") {
        const head = "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n";
        return (
          head +
          this.listeners
            .map((l, i) => `   ${i}: 0100007F:${l.port.toString(16).toUpperCase().padStart(4, "0")} 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1001        0 ${l.inode} 1 0000000000000000 100 0 0 10 0`)
            .join("\n") +
          "\n"
        );
      }
      const ts = /^\/proc\/(\d+)\/task\/(\d+)\/stat$/.exec(p);
      if (ts) {
        // Only the main thread exists (a vanishing thread has exited by the time anything reads it).
        if (!this.procs.has(Number(ts[1])) || ts[1] !== ts[2]) throw Object.assign(new Error(`ENOENT ${p}`), { code: "ENOENT" });
        return `${ts[2]} (x) S 1 ${this.procs.get(Number(ts[1]))!.pgrp} 0 0 -1`;
      }
      const c = /^\/proc\/(\d+)\/task\/(\d+)\/children$/.exec(p);
      if (c) {
        if (this.childrenUnsupported || !this.procs.has(Number(c[1])) || c[1] !== c[2]) throw Object.assign(new Error(`ENOENT ${p}`), { code: "ENOENT" });
        return [...this.procs].filter(([, q]) => q.ppid === Number(c[1])).map(([pid]) => `${pid} `).join("");
      }
      const m = /^\/proc\/(\d+)\/(stat|cmdline|status)$/.exec(p);
      const proc = m ? this.procs.get(Number(m[1])) : undefined;
      if (!m || !proc) throw Object.assign(new Error(`ENOENT ${p}`), { code: "ENOENT" });
      if (m[2] === "cmdline") return `${proc.argv.join("\0")}\0`;
      if (m[2] === "status") return `Name:\tx\nVmRSS:\t   ${proc.rssKb} kB\n`;
      return `${m[1]} (${proc.argv[0]?.split("/").pop() ?? "x"}) ${proc.state} 1 ${proc.pgrp} ${proc.pgrp} 0 -1`;
    },
    readdir: (p: string): string[] => {
      if (p === "/proc") {
        this.procScans += 1;
        return [...this.procs.keys()].map(String);
      }
      const t = /^\/proc\/(\d+)\/task$/.exec(p);
      if (t) {
        if (!this.procs.has(Number(t[1]))) throw Object.assign(new Error(`ENOENT ${p}`), { code: "ENOENT" });
        return this.vanishingThread ? [String(Number(t[1]) + 100_000), t[1]] : [t[1]];
      }
      const m = /^\/proc\/(\d+)\/fd$/.exec(p);
      const proc = m ? this.procs.get(Number(m[1])) : undefined;
      if (!proc) throw Object.assign(new Error(`ENOENT ${p}`), { code: "ENOENT" });
      return proc.fds.map((_, i) => String(i + 3));
    },
    readlink: (p: string): string => {
      const m = /^\/proc\/(\d+)\/fd\/(\d+)$/.exec(p);
      const proc = m ? this.procs.get(Number(m[1])) : undefined;
      const fd = proc?.fds[Number(m?.[2]) - 3];
      if (fd === undefined) throw Object.assign(new Error(`ENOENT ${p}`), { code: "ENOENT" });
      return fd;
    },
  };

  private current: InjectorBehaviour = "ready";
  private injectorPid = 0;

  afterKillDelay(fn: () => void): void {
    if (this.killDelayMs === 0) fn();
    else if (this.killDelayMs !== null) setTimeout(fn, this.killDelayMs);
  }

  kill(pid: number, signal: string): void {
    this.kills.push([pid, signal]);
    this.afterKillDelay(() => this.end(pid, signal));
  }

  private end(pid: number, signal: string): void {
    const group = pid < 0 ? -pid : null;
    for (const [p, proc] of [...this.procs]) {
      if (group !== null ? proc.pgrp === group : p === pid) this.procs.delete(p);
    }
    for (const h of this.hooks) if (group !== null ? h.pid === group : h.pid === pid) h.die(null, signal as NodeJS.Signals);
  }

  readonly mint = vi.fn(async () => {
    this.order.push("mint");
    return { token: TOKEN, expiresAt: Date.now() + 60 * 60 * 1000, repositorySelection: "selected" as const, repositories: [{ id: REPOSITORY_ID, fullName: "acme/widgets" }], permissions: {} };
  });
  readonly revoke = vi.fn(async (_t: string) => {});

  io(): Partial<EgressChainIo> {
    return {
      root: this.chainRoot,
      statfsType: () => this.statfsType,
      proc: this.proc,
      kill: (pid, signal) => this.kill(pid, signal),
      connect: async (port) => this.listeners.some((l) => l.port === port),
      freePort: async () => this.portQueue.shift() ?? this.nextPort++,
      mint: this.mint as unknown as EgressChainIo["mint"],
      revoke: this.revoke,
      hookPath: () => HOOK_PATH,
      nodePath: () => NODE,
      spawn: (command, args, options) => {
        if (this.spawnThrows) throw new Error("spawn EAGAIN");
        this.spawns.push({ command, args, options: options as unknown as World["spawns"][number]["options"] });
        const dir = args.at(-1) as string;
        this.atSpawn.push({
          ports: configPorts(dir),
          socketLeft: existsSync(join(dir, CHAIN_FILES.hookSocket)),
          earlierProcesses: [...this.procs.values()].filter((q) => this.hooks.some((h) => h.pid === q.pgrp)).length,
          tokenOnDisk: readFileSync(join(dir, INJECTOR_FILES.token), "utf8"),
        });
        const pid = this.addProc({ argv: [command, ...args], rssKb: 61000 });
        const hook = new FakeHook(pid, this);
        this.hooks.push(hook);
        this.order.push("hook");
        return hook as unknown as ReturnType<EgressChainIo["spawn"]>;
      },
    };
  }
}

function channelDeps(over: Partial<EgressChainChannelDeps> = {}): EgressChainChannelDeps {
  return {
    readFlag: vi.fn(async () => ({ on: true as const })),
    readWebAccess: vi.fn(async () => true),
    listLive: vi.fn(async () => []),
    consume: vi.fn(async () => ({ consumed: true as const })),
    createVend: vi.fn(async () => ({ ok: false as const, reason: "cap" as const, capScope: "conversation" as const })),
    audit: { vended: vi.fn(), refused: vi.fn() },
    ...over,
  };
}

function input(world: World, over: Partial<EgressChainSpawnInput> = {}): EgressChainSpawnInput & { arms: EgressChainArm[] } {
  const arms: EgressChainArm[] = [];
  return {
    conversationId: CID,
    installationId: 4242,
    repositories: ["acme/widgets"],
    tokenRepositoryNames: ["widgets"],
    permissions: { contents: "write", metadata: "read" },
    session: {
      binding: {
        sessionId: "00000001-0000-4000-8000-000000000001",
        workspaceId: "00000002-0000-4000-8000-000000000002",
        conversationId: CID,
        requesterUserId: "00000004-0000-4000-8000-000000000004",
      },
      repositories: ["acme/widgets"],
      defaultBranch: "Trunk",
      credentialStandIn: STAND_IN,
    },
    subkey: Buffer.alloc(32, 7),
    forwarderPort: 38001,
    armForwarder: vi.fn(async (_c: string, arm: EgressChainArm) => {
      world.order.push("arm");
      arms.push(arm);
    }),
    channel: channelDeps(),
    arms,
    ...over,
  };
}

/** Runs a promise to completion under the fake clock (the readiness poll and the first probe wait on timers). */
async function settle<T>(p: Promise<T>, stepMs = 50, maxMs = 60_000): Promise<T> {
  let done = false;
  let value: T | undefined;
  let error: unknown;
  p.then(
    (v) => {
      done = true;
      value = v;
    },
    (e) => {
      done = true;
      error = e;
    },
  );
  for (let t = 0; !done && t <= maxMs; t += stepMs) await vi.advanceTimersByTimeAsync(stepMs);
  if (!done) throw new Error("did not settle");
  if (error) throw error;
  return value as T;
}

const sentryCalls = () => vi.mocked(reportSilentFallback).mock.calls.map(([, o]) => o);
const deadEvents = () => sentryCalls().filter((o) => o.op === "egress-chain-dead");
const refusedEvents = () => sentryCalls().filter((o) => o.op === "chain-refused");
const dirsUnder = (world: World) => (existsSync(world.chainRoot) ? readdirSync(world.chainRoot) : []);

let world: World;
beforeEach(() => {
  vi.useFakeTimers();
  world = new World();
  logged.length = 0;
  serialized.length = 0;
  vi.mocked(reportSilentFallback).mockClear();
  vi.mocked(mirrorWithDebounce).mockClear();
  vi.mocked(Sentry.addBreadcrumb).mockClear();
  __resetEgressChainsForTests();
});
/** Everything this module logged or reported in one test, as text; an error by what it says, since `JSON.stringify` drops it. */
const everythingLogged = (): string =>
  JSON.stringify([logged, serialized, ...[reportSilentFallback, mirrorWithDebounce, Sentry.addBreadcrumb].map((f) => vi.mocked(f).mock.calls)], (_k, v: unknown) => (v instanceof Error ? `${v.name}: ${v.message}` : v));

afterEach(() => {
  // The scrubber guards the child's output; these are the module's own lines, on every path a test takes (review of PR #14745).
  const text = everythingLogged();
  const root = world.chainRoot;
  fsFault.rmSync = null;
  __resetEgressChainsForTests();
  vi.useRealTimers();
  for (const secret of ["acme/", "widgets", STAND_IN, TOKEN, "ghs_", String(REPOSITORY_ID), root]) expect(text.includes(secret), secret).toBe(false);
});

async function live(w = world, over: Partial<EgressChainSpawnInput> = {}) {
  const inp = input(w, over);
  const out = await settle(spawnEgressChain(inp, w.io()));
  expect(out).toMatchObject({ ok: true });
  return { inp, out: out as Extract<typeof out, { ok: true }>, dir: w.spawns[w.spawns.length - 1].args.at(-1) as string };
}

// ---------------------------------------------------------------------------------------------------------------------------
// Spawn
// ---------------------------------------------------------------------------------------------------------------------------

describe("spawn order and outcome (R19)", () => {
  it("dir, CA and roots, mint, render, hook, handshake, injector, probe, arm and its acknowledgement; live only after the arm", async () => {
    let atMint: { dirs: string[]; files: string[] } | null = null;
    world.mint.mockImplementationOnce(async () => {
      world.order.push("mint");
      const d = dirsUnder(world);
      atMint = { dirs: d, files: d.length ? readdirSync(join(world.chainRoot, d[0])) : [] };
      return { token: TOKEN, expiresAt: Date.now() + 3_600_000, repositorySelection: "selected" as const, repositories: [{ id: REPOSITORY_ID, fullName: "acme/widgets" }], permissions: {} };
    });
    const inp = input(world);
    let liveAtArm: boolean | null = null;
    inp.armForwarder = vi.fn(async (_c: string, arm: EgressChainArm) => {
      world.order.push("arm");
      liveAtArm = isEgressChainLive(CID);
      inp.arms.push(arm);
    });
    const out = await settle(spawnEgressChain(inp, world.io()));
    expect(out).toMatchObject({ ok: true, generation: expect.any(Number) });
    expect(world.order).toEqual(["mint", "hook", "handshake", "injector", "probe", "arm"]);
    // The directory exists before the mint and holds nothing yet (render comes after the mint).
    expect(atMint).toEqual({ dirs: [expect.stringMatching(/^[0-9a-f]{32}$/)], files: [] });
    expect(liveAtArm).toBe(false);
    expect(isEgressChainLive(CID)).toBe(true);
    expect(egressChainStatus(CID)).toEqual({ generation: (out as { generation: number }).generation, state: "live", cause: null, stage: null });
    expect(world.mint).toHaveBeenCalledTimes(1);
    expect(world.mint).toHaveBeenCalledWith("customer", 4242, { repositories: ["widgets"], allowlist: ["acme/widgets"], permissions: { contents: "write", metadata: "read" } });
  });

  it("the chain directory is <root>/<chainId>, 0700, on tmpfs, and every file in it is 0600", async () => {
    const { dir } = await live();
    expect(dir).toMatch(new RegExp(`^${world.chainRoot}/[0-9a-f]{32}$`));
    expect(statSync(world.chainRoot).mode & 0o777).toBe(0o700);
    expect(statSync(dir).mode & 0o777).toBe(0o700);
    const files = readdirSync(dir).filter((f) => f !== CHAIN_FILES.hookSocket).sort();
    expect(files).toEqual(
      [...Object.values(INJECTOR_FILES), CHAIN_FILES.hookServerCert, CHAIN_FILES.hookServerKey, CHAIN_FILES.hookClientRoot, CHAIN_FILES.injectorConfig].sort(),
    );
    for (const f of files) expect(statSync(join(dir, f)).mode & 0o777, f).toBe(0o600);
    expect(readFileSync(join(dir, INJECTOR_FILES.token), "utf8")).toBe(TOKEN);
  });

  it("refuses (spawn-failed) unless statfs reports tmpfs, before any mint, and leaves no directory (R9)", async () => {
    world.statfsType = 0xef53; // ext4
    const out = await settle(spawnEgressChain(input(world), world.io()));
    expect(out).toEqual({ ok: false, stage: "spawn-failed" });
    expect(world.mint).not.toHaveBeenCalled();
    expect(dirsUnder(world)).toEqual([]);
    expect(refusedEvents()).toEqual([expect.objectContaining({ tags: { stage: "spawn-failed" } })]);
  });

  it("the hook: through choom, so the kernel ends the chain before the app (#14436), and prlimit with RLIMIT_CORE 0 (CTO R2), node with a 128 MiB heap, the constant bundle path and --chain-dir only, detached (group leader), fd 3 piped (R10, R16)", async () => {
    const { dir } = await live();
    const s = world.spawns[0];
    expect(s.command).toBe(CHOOM_BIN);
    expect([CHOOM_BIN, PRLIMIT_BIN]).toEqual(["/usr/bin/choom", "/usr/bin/prlimit"]);
    expect(s.args).toEqual(["-n", "1000", "--", PRLIMIT_BIN, "--core=0", "--", NODE, "--max-old-space-size=128", "--max-semi-space-size=4", HOOK_PATH, "--chain-dir", dir]);
    expect(s.options.detached).toBe(true);
    expect(s.options.stdio).toEqual(["ignore", "pipe", "pipe", "pipe"]);
  });

  it("the hook's environment is the allowlist only, with no proxy variable even when the parent has one (CTO Q6)", async () => {
    const saved = { ...process.env };
    Object.assign(process.env, { HTTPS_PROXY: "http://127.0.0.1:9", https_proxy: "http://127.0.0.1:9", ALL_PROXY: "x", NO_PROXY: "*", SENTRY_DSN: "https://k@o.example/1", NODE_OPTIONS: "--require /tmp/x.js" });
    try {
      await live();
    } finally {
      for (const k of ["HTTPS_PROXY", "https_proxy", "ALL_PROXY", "NO_PROXY", "SENTRY_DSN", "NODE_OPTIONS"]) {
        if (saved[k] === undefined) delete process.env[k];
        else process.env[k] = saved[k];
      }
    }
    const env = world.spawns[0].options.env;
    expect(Object.keys(env).every((k) => (HOOK_ENV_KEYS as readonly string[]).includes(k))).toBe(true);
    expect(Object.keys(env).filter((k) => /proxy/i.test(k))).toEqual([]);
    expect(env.PATH).toBeTruthy();
    expect(Object.values(env).join("\n")).not.toContain(TOKEN);
  });

  it("the handshake carries the session, the subkey and the sha256 of the exact Proxy-Authorization value the forwarder sends (CTO Q3, CLO L20)", async () => {
    const { inp } = await live();
    const hs = world.hook.channel.fromDispatcher.find((m) => m.type === "handshake") as Extract<DispatcherMessage, { type: "handshake" }>;
    const arm = inp.arms[0];
    expect(hs.routerVerifier).toBe(createHash("sha256").update(routerProxyAuthorizationValue(arm.routerCredential), "utf8").digest("hex"));
    expect(hs.subkey).toBe(Buffer.alloc(32, 7).toString("base64"));
    // The ids are the mint's (CTO N7), never the caller's.
    expect(hs.session).toEqual({ ...inp.session, repositoryIds: [REPOSITORY_ID] });
    // Nothing that crossed to the hook holds a credential or the token.
    const wire = JSON.stringify(world.hook.channel.fromDispatcher);
    for (const secret of [arm.routerCredential, arm.upstreamCredential, TOKEN]) expect(wire).not.toContain(secret);
  });

  it("an unknown default branch reaches the hook as null, never as a guess (#14893)", async () => {
    await live(world, { session: { ...input(world).session, defaultBranch: null } });
    const hs = world.hook.channel.fromDispatcher.find((m) => m.type === "handshake") as Extract<DispatcherMessage, { type: "handshake" }>;
    expect(hs.session.defaultBranch).toBeNull();
  });

  it("the arm line: distinct fresh credentials, tunnel_listen's loopback host:port, the P-d text (R18, R19, R22)", async () => {
    const { inp, dir } = await live();
    expect(inp.armForwarder).toHaveBeenCalledTimes(1);
    expect(vi.mocked(inp.armForwarder).mock.calls[0][0]).toBe(CID);
    const arm = inp.arms[0];
    expect(arm.routerCredential).toMatch(/^[A-Za-z0-9_-]{32}$/);
    expect(arm.upstreamCredential).toMatch(/^[A-Za-z0-9_-]{32}$/);
    expect(arm.routerCredential).not.toBe(arm.upstreamCredential);
    const cfg = parseYaml(readFileSync(join(dir, CHAIN_FILES.injectorConfig), "utf8")) as { proxy: { tunnel_listen: string } };
    expect(arm.tunnelPath).toBe(cfg.proxy.tunnel_listen);
    expect(arm.tunnelPath).toMatch(/^127\.0\.0\.1:\d+$/);
    expect(arm.deadText).toBe(CHAIN_DEAD_TEXT);
    expect(CHAIN_DEAD_TEXT).toBe(vendAgentText("chain-dead", {}));
    expect(Buffer.byteLength(CHAIN_DEAD_TEXT)).toBeLessThanOrEqual(1024);
    expect(CHAIN_DEAD_TEXT).not.toMatch(/\r/);
    // The router-only credential is in no file (CLO L20); the upstream-only credential is in the config only.
    for (const f of readdirSync(dir)) expect(readFileSync(join(dir, f), "utf8"), f).not.toContain(arm.routerCredential);
    const holders = readdirSync(dir).filter((f) => readFileSync(join(dir, f), "utf8").includes(arm.upstreamCredential));
    expect(holders).toEqual([CHAIN_FILES.injectorConfig]);
    // A second chain mints new credentials.
    const second = await live();
    expect(second.inp.arms[0].routerCredential).not.toBe(arm.routerCredential);
    expect(second.inp.arms[0].upstreamCredential).not.toBe(arm.upstreamCredential);
  });

  it("returns the session CA, name-constrained to exactly the inject hosts (Guard 6)", async () => {
    const { out, dir } = await live();
    const x = new X509Certificate(out.caCertPem);
    expect(x.ca).toBe(true);
    expect(out.caCertPath).toBe(join(dir, INJECTOR_FILES.sessionCaCert));
    expect(readFileSync(out.caCertPath, "utf8")).toBe(out.caCertPem);
    const der = x.raw;
    for (const h of GITHUB_INJECT_HOSTS) expect(der.includes(Buffer.concat([Buffer.from([0x82, h.length]), Buffer.from(h)])), h).toBe(true);
    expect(der.includes(Buffer.from("gist.github.com"))).toBe(false);
  });
});

describe("the rendered injector config (AC-B26, Guard 6, R13, R18, F71)", () => {
  type Cfg = {
    proxy: Record<string, unknown> & { upstream_proxy: { https_proxy: string } };
    metrics: { listen: string };
    tls: { mode: string; ca_cert: string; ca_key: string };
    transforms: Array<{ name: string; config: Record<string, unknown> }>;
    dns: { enabled: boolean };
  };
  const load = (dir: string) => parseYaml(readFileSync(join(dir, CHAIN_FILES.injectorConfig), "utf8")) as Cfg;

  it("transforms grpc -> allowlist -> secrets; the grpc hook over mTLS on the chain's socket", async () => {
    const { dir } = await live();
    const cfg = load(dir);
    expect(cfg.transforms.map((t) => t.name)).toEqual(["grpc", "allowlist", "secrets"]);
    const grpc = cfg.transforms[0].config as { target: string; send_request_body: boolean; tls: Record<string, unknown> };
    expect(grpc.target).toBe(`unix://${join(dir, CHAIN_FILES.hookSocket)}`);
    // A `rules` key would let a request that matches none of them go on without a hook call.
    expect(Object.keys(grpc).sort()).toEqual(["name", "send_request_body", "target", "tls"]);
    expect(grpc.send_request_body).toBe(true);
    expect(grpc.tls).toEqual({
      enabled: true,
      ca_cert: join(dir, INJECTOR_FILES.hookServerRoot),
      cert: join(dir, INJECTOR_FILES.hookClientCert),
      key: join(dir, INJECTOR_FILES.hookClientKey),
    });
    expect(cfg.dns.enabled).toBe(false);
  });

  type SecretEntry = { source: Record<string, unknown>; replace: Record<string, unknown>; rules: Array<{ host: string; methods: string[]; paths: string[]; require_tls: boolean }> };
  const secretsOf = (cfg: Cfg) => (cfg.transforms[2].config as { secrets: SecretEntry[] }).secrets;

  it("the allowlist is the four inject hosts; one `replace` secret, keyed on the session's stand-in in Authorization alone (PR-3e, CTO E5 to E7)", async () => {
    const { dir } = await live();
    const cfg = load(dir);
    const allow = (cfg.transforms[1].config as { domains: string[] }).domains;
    expect(new Set(allow)).toEqual(new Set(GITHUB_INJECT_HOSTS));
    expect(allow).toHaveLength(4);
    const secrets = secretsOf(cfg);
    expect(secrets).toHaveLength(1);
    expect(Object.keys(secrets[0]).sort()).toEqual(["replace", "rules", "source"]);
    expect(secrets[0].source).toEqual({ type: "file", path: join(dir, INJECTOR_FILES.token) });
    expect(secrets[0].replace).toEqual({ proxy_value: STAND_IN, match_headers: ["Authorization"] });
  });

  it("the rendered rules name the session's own repository only, on three hosts, and GraphQL's one address, all only inside TLS", async () => {
    const cfg = load((await live()).dir);
    const git = ["/acme/widgets", "/acme/widgets.git"].flatMap((r) => [`${r}/info/refs`, `${r}/git-upload-pack`, `${r}/git-receive-pack`, `${r}/info/lfs/objects/batch`]);
    expect(secretsOf(cfg)[0].rules).toEqual([
      { host: "api.github.com", methods: ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"], paths: ["/repos/acme/widgets/*"], require_tls: true },
      { host: "api.github.com", methods: ["GET", "HEAD"], paths: [`/repositories/${REPOSITORY_ID}/*`], require_tls: true },
      { host: "api.github.com", methods: ["POST"], paths: ["/graphql"], require_tls: true },
      { host: "codeload.github.com", methods: ["GET", "HEAD"], paths: ["/acme/widgets/*"], require_tls: true },
      { host: "github.com", methods: ["GET", "POST"], paths: git, require_tls: true },
    ]);
    // The binary refuses the key on a rule that limits rather than injects, so it stands nowhere else.
    expect(JSON.stringify(cfg).match(/require_tls/g)).toHaveLength(5);
  });

  it("the body cap is the vend cap plus one; upstream_proxy is the forwarder with the upstream-only credential; every listener is loopback", async () => {
    const { dir, inp } = await live();
    const cfg = load(dir);
    expect(cfg.proxy.max_request_body_bytes).toBe(VEND_BODY_CAP_BYTES + 1);
    expect(cfg.proxy.upstream_proxy).toEqual({ https_proxy: `http://upstream:${inp.arms[0].upstreamCredential}@127.0.0.1:38001` });
    for (const k of ["tunnel_listen", "http_listen", "https_listen"]) expect(cfg.proxy[k], k).toMatch(/^127\.0\.0\.1:\d+$/);
    expect(cfg.metrics.listen).toMatch(/^127\.0\.0\.1:\d+$/);
    const ports = ["tunnel_listen", "http_listen", "https_listen"].map((k) => cfg.proxy[k]).concat(cfg.metrics.listen);
    expect(new Set(ports).size).toBe(4);
    expect(cfg.tls).toMatchObject({ mode: "mitm", ca_cert: join(dir, INJECTOR_FILES.sessionCaCert), ca_key: join(dir, INJECTOR_FILES.sessionCaKey) });
  });

  // One list for the gateway and the injector (#14436): a range added to the file for one must reach the other.
  it("the injector never dials a range of the gateway's file, but for loopback, where the forwarder listens, and the mapped range", async () => {
    const file = join(__dirname, "../infra/egress-deny-cidrs.txt");
    const rows = readFileSync(file, "utf8").split("\n").filter((l) => /^[0-9a-f:]/.test(l));
    expect(rows.length).toBeGreaterThanOrEqual(29);
    const denied = load((await live()).dir).proxy.upstream_deny_cidrs as string[];
    expect([...denied, "127.0.0.0/8", "::ffff:0:0/96"].sort()).toEqual([...rows].sort());
    // The probe and the memory measure read the same file through this.
    expect(injectorDenyCidrs(file)).toEqual(denied);
  });

  it("the harness's reader skips comments and empty lines, and never gives a short list", () => {
    const file = join(ROOTS, "deny-cidrs.txt");
    const read = (text: string) => {
      writeFileSync(file, text);
      return injectorDenyCidrs(file);
    };
    expect(read("# a comment\n\n10.0.0.0/8\n127.0.0.0/8\n  # another\n::ffff:0:0/96\n::1/128\n")).toEqual(["10.0.0.0/8", "::1/128"]);
    expect(() => read("")).toThrow(/0 ranges/);
    expect(() => read("# only a comment\n")).toThrow(/0 ranges/);
    expect(() => injectorDenyCidrs(`${file}.missing`)).toThrow(/ENOENT/);
    const two = "127.0.0.0/8\n::ffff:0:0/96\n";
    for (const odd of ["10.0.0.0/8 # a note", "10.0.0.0", "10.0.0.0/33", "10.0.0/8", "fc00::/129", "10.0.0.0/8/8"]) expect(() => read(`${two}${odd}\n`), odd).toThrow(/not a range/);
  });

  // Review S-F5: http_listen, https_listen and the metrics listener cannot be switched off. They are safe on loopback only
  // because (1) each binds 127.0.0.1 here, not the injector's every-interface default, and (2) the carrier declares `connect`,
  // so the core requires the CONNECT tunnel target on every request (classify.ts bindHost): a request naming an inject host that
  // reaches the injector other than through the gated tunnel_listen CONNECT carries none and is refused host-mismatch. This
  // row pins (1); (2) is pinned in the adapter's own handler test (its capabilities row), since only the admitted
  // adapter tests may import the adapter (transport-boundary scan 3).
  it("the always-on listeners bind 127.0.0.1 (S-F5)", async () => {
    const cfg = load((await live()).dir);
    expect({ http: cfg.proxy.http_listen, https: cfg.proxy.https_listen, metrics: cfg.metrics.listen }).toEqual({
      http: expect.stringMatching(/^127\.0\.0\.1:\d+$/),
      https: expect.stringMatching(/^127\.0\.0\.1:\d+$/),
      metrics: expect.stringMatching(/^127\.0\.0\.1:\d+$/),
    });
  });
});

describe("the session is checked before the config is rendered from it (PR-3e, CTO N7, N8)", () => {
  it.each<[string, () => Partial<EgressChainSpawnInput>, Array<{ id: number; fullName: string }>]>([
    ["a mint reply without repositories", () => ({}), []],
    ["a mint reply naming one id twice", () => ({}), [{ id: REPOSITORY_ID, fullName: "acme/widgets" }, { id: REPOSITORY_ID, fullName: "acme/gadgets" }]],
    ["a stand-in with a space", () => ({ session: { ...input(world).session, credentialStandIn: "stand in" } }), [{ id: REPOSITORY_ID, fullName: "acme/widgets" }]],
    ["an empty stand-in", () => ({ session: { ...input(world).session, credentialStandIn: "" } }), [{ id: REPOSITORY_ID, fullName: "acme/widgets" }]],
  ])("%s -> spawn-failed at render: no hook, the token revoked, nothing left on disk", async (_n, over, repositories) => {
    world.mint.mockResolvedValueOnce({ token: TOKEN, expiresAt: Date.now() + 3_600_000, repositorySelection: "selected" as const, repositories, permissions: {} });
    const out = await settle(spawnEgressChain(input(world, over()), world.io()));
    expect(out).toEqual({ ok: false, stage: "spawn-failed" });
    expect(world.spawns).toEqual([]);
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(dirsUnder(world)).toEqual([]);
    expect(logged).toContainEqual(expect.objectContaining({ obj: { feature: "egress-chain", op: "spawn-step-failed", session: CID, step: "render" } }));
  });
});

describe("secretsPathRules (PR-3e, CTO E5; Guard 2)", () => {
  const REPOS = ["acme/widgets", "acme/gadgets.js"];
  const IDS = [4242, 7];
  const covers = (rules: readonly SecretsPathRule[], host: string, method: string, target: string) => rules.some((r) => r.host === host && r.methods.includes(method) && matchAnyPath(r.paths, target));
  /** A request for every route the core can inject, from the core's own tables: a new route is a new row here by itself. */
  const routes = REPOS.flatMap((repo) => {
    const prefix = (host: string) => (host === "api.github.com" ? `/repos/${repo}` : `/${repo}`);
    const tails = (r: PolicyRule) => (r.tail === "any" ? ["", "/contents/A%20b.md"] : r.tail === "nonempty" ? ["/tar.gz/refs/heads/Main"] : [`/${r.tail.join("/")}`]);
    const read = [...READ_RULES, ...RECEIVE_PACK_RULES].flatMap((r) =>
      r.methods.flatMap((method) =>
        tails(r).flatMap((tail) => (r.host === "github.com" ? ["", ".git"] : [""]).map((git) => ({ route: r.route, host: r.host as string, method, target: `${prefix(r.host)}${git}${tail}${typeof r.query === "object" ? `?${r.query.exact}` : ""}`, repo }))),
      ),
    );
    // Every REST read also by the repository's id, the form of page 2 (CTO E8).
    const byId = READ_RULES.filter((r) => r.route === "rest-read").flatMap((r) =>
      r.methods.flatMap((method) => tails(r).map((tail) => ({ route: "repository-id", host: r.host as string, method, target: `/repositories/${IDS[REPOS.indexOf(repo)]}${tail}`, repo }))),
    );
    const write = VEND_REST_ENDPOINTS.map((e) => ({ route: "rest-write", host: "api.github.com", method: e.method as string, target: e.path.replace("{repo}", repo).replace("{n}", "7"), repo }));
    return [...read, ...byId, ...write];
  });

  it("the derived routes are not vacuous, and each is one the core really matches", () => {
    expect(new Set(routes.map((r) => r.route))).toEqual(new Set([...READ_RULES, ...RECEIVE_PACK_RULES].map((r) => r.route as string).concat("rest-write", "repository-id")));
    expect(routes.length).toBeGreaterThanOrEqual(2 * 18);
    for (const r of routes) {
      const target = parseRequestTarget(r.target);
      expect(target && matchPolicy(r.host as (typeof GITHUB_INJECT_HOSTS)[number], r.method, target), JSON.stringify(r)).toMatchObject(
        r.route === "repository-id" ? { route: r.route, id: String(IDS[REPOS.indexOf(r.repo)]), crossRepository: false } : { route: r.route, repository: r.repo },
      );
    }
  });

  it("every injectable route of every repository matches a rule, also when sent in mixed case (after repositoryCaseTarget)", () => {
    const rules = secretsPathRules(REPOS, IDS);
    for (const r of routes) {
      expect(covers(rules, r.host, r.method, r.target), JSON.stringify(r)).toBe(true);
      if (r.route === "repository-id") continue; // an id has one spelling
      const mixed = r.target.replace("acme", "Acme");
      expect(covers(rules, r.host, r.method, mixed), mixed).toBe(false);
      expect(covers(rules, r.host, r.method, repositoryCaseTarget(r.host as (typeof GITHUB_INJECT_HOSTS)[number], mixed)), mixed).toBe(true);
    }
  });

  // The probe and the memory row run where this function is not at hand, so they read its output from a file.
  it("the copy the measurement scripts read is what the function renders for their repository", () => {
    const copy = JSON.parse(readFileSync(join(__dirname, "infra", "egress-chain", "path-rules.json"), "utf8")) as unknown;
    expect(copy).toEqual(secretsPathRules(["o/r"], [1]));
    // Both scripts write the rules themselves, so their copies of `require_tls` are held by their text.
    const script = (name: string) => readFileSync(join(__dirname, "infra", "egress-chain", name), "utf8");
    expect(script("memory-peak-container.mjs")).toContain('`              paths: ${qList(paths)}`, "              require_tls: true"]');
    expect(script("premise-probe.mjs")).toContain("({ host, methods, paths, requireTls = true }) =>");
  });

  it("every pattern names one of the session's repositories, and other repositories match nothing", () => {
    const rules = secretsPathRules(REPOS, IDS);
    // #14892: GraphQL's address names no repository. It is one exact path, for one method on one host.
    expect(rules.filter((r) => r.paths.some((p) => p.includes("graphql")))).toEqual([{ host: "api.github.com", methods: ["POST"], paths: [GRAPHQL_TARGET] }]);
    const patterns = rules.flatMap((r) => r.paths).filter((p) => p !== GRAPHQL_TARGET);
    expect(patterns.filter((p) => p.startsWith("/repositories/"))).toEqual(IDS.map((id) => `/repositories/${id}/*`));
    for (const p of patterns.filter((x) => !x.startsWith("/repositories/"))) expect(REPOS.some((r) => new RegExp(`^(?:/repos)?/${r.replace(".", "\\.")}(?:\\.git)?/`).test(p)), p).toBe(true);
    expect(rules.every((r) => r.paths.length > 0)).toBe(true);
    for (const r of routes.filter((x) => x.route === "repository-id")) {
      for (const other of ["42421", "424", "04242", "77"]) expect(covers(rules, r.host, r.method, r.target.replace(/\d+/, other)), other).toBe(false);
      for (const method of ["POST", "PUT", "PATCH", "DELETE"]) expect(covers(rules, r.host, method, r.target), method).toBe(false);
    }
    for (const r of routes.filter((x) => x.route !== "repository-id")) {
      for (const other of ["acme/widgets-2", "acme2/widgets", "other/repo"]) expect(covers(rules, r.host, r.method, r.target.replace(r.repo, other)), other).toBe(false);
    }
    for (const t of ["/graphql/", "/GraphQL", "/graphql/x", "/graphqlx"]) expect(covers(rules, "api.github.com", "POST", t), t).toBe(false);
    for (const host of GITHUB_INJECT_HOSTS) for (const t of ["/", "/graphql", "/search/issues", "/user", "/acme", "/repos/acme", "/repositories"]) expect(covers(rules, host, "GET", t), `${host}${t}`).toBe(false);
  });

  it.each([
    ["no repository", []],
    ["a glob", ["acme/*"]],
    ["a glob owner", ["*/widgets"]],
    ["an uppercase name", ["Acme/widgets"]],
    ["no repo half", ["acme"]],
    ["an empty repo half", ["acme/"]],
    ["a dot segment", ["acme/.."]],
    ["three segments", ["acme/widgets/x"]],
    ["one good and one bad", ["acme/widgets", "acme/[a]"]],
  ])("throws on %s: a rule without paths would cover every path", (_n, repositories) => {
    expect(() => secretsPathRules(repositories, IDS)).toThrow();
  });

  it("throws without a repository id", () => {
    expect(() => secretsPathRules(REPOS, [])).toThrow();
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Fail closed at each step
// ---------------------------------------------------------------------------------------------------------------------------

describe("fail closed at each step, nothing left behind (F2, CTO Q6)", () => {
  const assertNothingLeft = (opts: { revoked: boolean; hook: boolean }) => {
    expect(dirsUnder(world)).toEqual([]);
    if (opts.revoked) expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    else expect(world.revoke).not.toHaveBeenCalled();
    if (opts.hook) expect(world.hook.exitCode !== null || world.hook.signalCode !== null).toBe(true);
    expect([...world.procs.values()].filter((p) => p.argv[0] === EGRESS_INJECTOR_PATH)).toEqual([]);
    expect(isEgressChainLive(CID)).toBe(false);
    expect(deadEvents()).toEqual([]);
  };

  it("the mint fails -> mint-failed (Sentry), no hook spawned", async () => {
    world.mint.mockRejectedValueOnce(new ScopedMintError("permission-excess"));
    const out = await settle(spawnEgressChain(input(world), world.io()));
    expect(out).toEqual({ ok: false, stage: "mint-failed" });
    expect(world.spawns).toEqual([]);
    assertNothingLeft({ revoked: false, hook: false });
    expect(refusedEvents()).toEqual([expect.objectContaining({ feature: "egress-chain", tags: { stage: "mint-failed" }, extra: { conversationId: CID } })]);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "refused", stage: "mint-failed" });
  });

  // ADR-325, amendment of 2026-12-24: the policy refusal has its own stage; a reply without a needed field stays mint-failed, which pages.
  it.each([
    ["repository-fork-network", "repository-fork-network"],
    ["repository-fork-fields-missing", "mint-failed"],
  ] as const)("the mint refuses %s -> %s (a Sentry event), no hook spawned", async (reason, stage) => {
    world.mint.mockRejectedValueOnce(new ScopedMintError(reason));
    const out = await settle(spawnEgressChain(input(world), world.io()));
    expect(out).toEqual({ ok: false, stage });
    expect(world.spawns).toEqual([]);
    assertNothingLeft({ revoked: false, hook: false });
    expect(refusedEvents()).toEqual([expect.objectContaining({ feature: "egress-chain", tags: { stage }, extra: { conversationId: CID } })]);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "refused", stage });
  });

  it("an empty scope -> scope-empty, a pino line only (R14), no directory and no mint", async () => {
    const out = await settle(spawnEgressChain(input(world, { repositories: [], tokenRepositoryNames: [] }), world.io()));
    expect(out).toEqual({ ok: false, stage: "scope-empty" });
    expect(world.mint).not.toHaveBeenCalled();
    expect(refusedEvents()).toEqual([]);
    expect(logged).toContainEqual(expect.objectContaining({ level: "info", obj: { feature: "egress-chain", op: "chain-refused", session: CID, stage: "scope-empty" } }));
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "refused", stage: "scope-empty" });
    // The mint's own scope-empty refusal reads the same.
    world.mint.mockRejectedValueOnce(new ScopedMintError("scope-empty"));
    expect(await settle(spawnEgressChain(input(world), world.io()))).toEqual({ ok: false, stage: "scope-empty" });
    expect(refusedEvents()).toEqual([]);
  });

  it.each([
    ["the hook spawn throws", (): void => {
      world.spawnThrows = true;
    }, false],
    ["the injector never appears", (): void => {
      world.behaviour.injector = "none";
    }, true],
    ["the injector exits 0 on every start", (): void => {
      world.behaviour.injector = EXIT_ZERO;
    }, true],
    ["a squatter holds the tunnel port (connect succeeds, the inode is not the injector's)", (): void => {
      world.behaviour.injector = "squatter";
    }, true],
    ["the hook reports the injector did not start", (): void => {
      world.behaviour.injector = "fault";
    }, true],
    ["the first probe is not answered", (): void => {
      world.behaviour.answerProbes = false;
    }, true],
  ] as ReadonlyArray<readonly [string, () => void, boolean]>)("%s -> spawn-failed, token revoked, group killed, directory removed", async (_label, arrange, hookSpawned) => {
    arrange();
    const out = await settle(spawnEgressChain(input(world), world.io()), 50, READY_TIMEOUT_MS + 10_000);
    expect(out).toEqual({ ok: false, stage: "spawn-failed" });
    assertNothingLeft({ revoked: true, hook: hookSpawned });
    expect(refusedEvents()).toEqual([expect.objectContaining({ tags: { stage: "spawn-failed" } })]);
    // warn, so it ships to Better Stack (only warn and above leave the host: app_container_warn_filter).
    expect(logged).toContainEqual(expect.objectContaining({ level: "warn", obj: expect.objectContaining({ op: "spawn-step-failed", step: expect.any(String) }) }));
  });

  it("the hook exits before readiness (code 0) -> spawn-failed, never chain-dead", async () => {
    world.behaviour.injector = "none";
    const p = spawnEgressChain(input(world), world.io());
    await vi.advanceTimersByTimeAsync(200);
    world.hook.die(0, null);
    expect(await settle(p)).toEqual({ ok: false, stage: "spawn-failed" });
    assertNothingLeft({ revoked: true, hook: true });
  });

  it("the forwarder refuses or never acknowledges the arm line -> spawn-failed, not live (CLO L19: no ack, no brokerLive)", async () => {
    const inp = input(world, { armForwarder: vi.fn(async () => Promise.reject(new Error("egress forwarder did not acknowledge the arm line"))) });
    const out = await settle(spawnEgressChain(inp, world.io()));
    expect(out).toEqual({ ok: false, stage: "spawn-failed" });
    assertNothingLeft({ revoked: true, hook: true });
  });

  it("a teardown while the chain starts wins: the spawn returns disposed, the token minted late is revoked, no chain-refused", async () => {
    let release!: () => void;
    world.mint.mockImplementationOnce(
      () =>
        new Promise((r) => {
          release = () => r({ token: TOKEN, expiresAt: Date.now() + 3_600_000, repositorySelection: "selected" as const, repositories: [{ id: REPOSITORY_ID, fullName: "acme/widgets" }], permissions: {} });
        }),
    );
    const p = spawnEgressChain(input(world), world.io());
    await vi.advanceTimersByTimeAsync(0);
    disposeEgressChain(CID, "web-off");
    release();
    expect(await settle(p)).toEqual({ ok: false, stage: "disposed" });
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(world.spawns).toEqual([]);
    expect(dirsUnder(world)).toEqual([]);
    expect(refusedEvents()).toEqual([]);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "web-off" });
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Dispose, death, expiry
// ---------------------------------------------------------------------------------------------------------------------------

// Both paths hold the live token when they report. A real `io.revoke` never rejects, so only a test takes them.
describe("a revoke that fails is reported without the token", () => {
  const REPORT = { feature: "egress-chain", op: "token-revoke-failed", message: "egress chain token revoke failed", extra: { conversationId: CID } };
  const revokeReports = () => vi.mocked(reportSilentFallback).mock.calls.filter(([, o]) => o.op === "token-revoke-failed");
  beforeEach(() => void world.revoke.mockRejectedValue(new Error(`no answer for ${TOKEN}`)));

  it("when a live chain is disposed", async () => {
    await live();
    disposeEgressChain(CID, "web-off");
    await vi.advanceTimersByTimeAsync(0);
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(revokeReports()).toEqual([[null, REPORT]]);
  });

  it("when the token was minted after the teardown", async () => {
    world.mint.mockImplementationOnce(async () => {
      disposeEgressChain(CID, "web-off");
      return { token: TOKEN, expiresAt: Date.now() + 3_600_000, repositorySelection: "selected" as const, repositories: [{ id: REPOSITORY_ID, fullName: "acme/widgets" }], permissions: {} };
    });
    expect(await settle(spawnEgressChain(input(world), world.io()))).toEqual({ ok: false, stage: "disposed" });
    await vi.advanceTimersByTimeAsync(0);
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(revokeReports()).toEqual([[null, REPORT]]);
  });
});

describe("disposeEgressChain (F3, R21, Guard 7 row 3c)", () => {
  it("marks disposing and the cause before any signal, kills -pgid, revokes, removes the dir, keeps a secret-free tombstone", async () => {
    const { dir } = await live();
    const pgid = world.hook.pid;
    let atKill: ReturnType<typeof egressChainStatus> | null = null;
    const realKill = world.kill.bind(world);
    world.kill = (pid: number, signal: string) => {
      atKill ??= egressChainStatus(CID);
      realKill(pid, signal);
    };
    const gen = egressChainStatus(CID)!.generation;
    disposeEgressChain(CID, "web-off");
    expect(atKill).toEqual({ generation: gen, state: "disposing", cause: "web-off", stage: null });
    expect(world.kills).toContainEqual([-pgid, "SIGKILL"]);
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(existsSync(dir)).toBe(false);
    expect(egressChainStatus(CID)).toEqual({ generation: gen, state: "ended", cause: "web-off", stage: null });
    const reg = (globalThis as unknown as Record<symbol, { chains: Map<string, object> }>)[Symbol.for("soleur.egressChains")];
    expect(JSON.stringify(reg.chains.get(CID))).not.toContain(TOKEN);
    expect(deadEvents()).toEqual([]);
  });

  it("is idempotent and generation-guarded; session-end drops the tombstone", async () => {
    await live();
    const gen = egressChainStatus(CID)!.generation;
    disposeEgressChain(CID, "web-off", gen + 1); // a stale or future generation: nothing
    expect(isEgressChainLive(CID)).toBe(true);
    disposeEgressChain(CID, "web-off", gen);
    disposeEgressChain(CID, "flag-off");
    expect(egressChainStatus(CID)).toMatchObject({ cause: "web-off" });
    expect(world.revoke).toHaveBeenCalledTimes(1);
    disposeEgressChain(CID, "session-end");
    expect(egressChainStatus(CID)).toBeUndefined();
  });

  it("kills the group when the leader died but the injector lives (R21), and never a group with no chain process in it", async () => {
    await live();
    const pgid = world.hook.pid;
    // The leader is gone (crashed without its own group kill); the injector is still in the group.
    world.procs.delete(pgid);
    world.hook.exitCode = 1;
    disposeEgressChain(CID, "factory-throw");
    expect(world.kills).toContainEqual([-pgid, "SIGKILL"]);
    expect([...world.procs.values()].some((p) => p.pgrp === pgid)).toBe(false);

    // A second chain whose group holds only an unrelated process (pid reuse): no group signal.
    world.kills.length = 0;
    await live();
    const pgid2 = world.hook.pid;
    for (const [pid, p] of [...world.procs]) if (p.pgrp === pgid2) world.procs.delete(pid);
    world.hook.exitCode = 0;
    world.addProc({ argv: ["/usr/bin/sleep", "60"], pgrp: pgid2 });
    disposeEgressChain(CID, "session-end");
    expect(world.kills.filter(([p]) => p === -pgid2)).toEqual([]);
  });

  it("dispose racing an exit: zero chain-dead (the kill's exit finds the chain disposing)", async () => {
    await live();
    disposeEgressChain(CID, "web-off");
    expect(world.hook.signalCode).toBe("SIGKILL");
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS * 5);
    expect(deadEvents()).toEqual([]);
  });

  it("superseded: a second chain for the conversation ends the first with no chain-dead", async () => {
    await live();
    const first = world.hook;
    await live();
    expect(first.signalCode).toBe("SIGKILL");
    expect(world.revoke).toHaveBeenCalledTimes(1);
    expect(isEgressChainLive(CID)).toBe(true);
    expect(deadEvents()).toEqual([]);
  });
});

describe("markChainDead and the watchdog (G6, R3, R16, Guard 7 row 3d)", () => {
  it("a live crash (hook exit): exactly one egress-chain-dead with its fingerprint, the log line, then dispose", async () => {
    const { dir } = await live();
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS + 1); // one tick: RSS sampled
    world.hook.die(137, null);
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS * 5);
    const ev = deadEvents();
    expect(ev).toHaveLength(1);
    expect(ev[0]).toMatchObject({ feature: "egress-chain", op: "egress-chain-dead", tags: { stage: "hook-exit" }, fingerprint: ["egress-chain-dead", "hook-exit"] });
    expect(Object.keys(ev[0].extra ?? {}).sort()).toEqual(["conversationId", "exit_code", "last_ok_ms", "pid_alive", "rss_kb_last", "signal", "uptime_ms"]);
    expect(ev[0].extra).toMatchObject({ conversationId: CID, exit_code: 137, signal: null, rss_kb_last: 61000 + 27140 });
    expect(logged.filter((l) => l.msg.startsWith("SOLEUR_EGRESS_CHAIN_DEAD")).map((l) => l.msg)).toEqual([`SOLEUR_EGRESS_CHAIN_DEAD session=${CID} reason=hook-exit`]);
    expect(logged.filter((l) => l.obj.op === "egress-chain-dead").map((l) => l.obj)).toEqual([{ feature: "egress-chain", op: "egress-chain-dead", session: CID, stage: "hook-exit" }]);
    expect(Object.keys(ev[0]).sort()).toEqual(["extra", "feature", "fingerprint", "message", "op", "tags"]);
    // R3: disposed (token revoked, group killed, directory removed), tombstone says chain-dead.
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(existsSync(dir)).toBe(false);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "chain-dead", stage: "hook-exit" });
  });

  it("probes unanswered for three ticks -> probe-timeout, once", async () => {
    await live();
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS * 3);
    expect(deadEvents()).toEqual([]);
    world.behaviour.answerProbes = false;
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS * 3);
    expect(deadEvents()).toEqual([]);
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS * 2);
    expect(deadEvents().map((e) => e.tags?.stage)).toEqual(["probe-timeout"]);
    expect(isEgressChainLive(CID)).toBe(false);
  });

  it("the injector exiting (the hook's fault notice, or the watchdog's /proc read) -> injector-exit", async () => {
    await live();
    world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit" });
    expect(deadEvents().map((e) => e.tags?.stage)).toEqual(["injector-exit"]);

    vi.mocked(reportSilentFallback).mockClear();
    await live();
    for (const [pid, p] of [...world.procs]) if (p.argv[0] === EGRESS_INJECTOR_PATH) world.procs.delete(pid);
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS + 1);
    expect(deadEvents().map((e) => e.tags?.stage)).toEqual(["injector-exit"]);
  });

  it("markChainDead emits only for a live chain of the given generation, and always disposes it", async () => {
    expect(markChainDead(CID, "forwarder-exit")).toBe(false);
    await live();
    const gen = egressChainStatus(CID)!.generation;
    expect(markChainDead(CID, "forwarder-exit", {}, gen + 1)).toBe(false);
    expect(markChainDead(CID, "forwarder-exit", { exit_code: 1, signal: null }, gen)).toBe(true);
    expect(markChainDead(CID, "forwarder-exit")).toBe(false);
    expect(deadEvents()).toHaveLength(1);
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(world.kills.some(([p]) => p < 0)).toBe(true);
  });

  it("token expiry: disposed at expiresAt - 60 s with cause token-expiry, zero chain-dead, an info line (R2)", async () => {
    await live();
    await vi.advanceTimersByTimeAsync(60 * 60 * 1000 - TOKEN_EXPIRY_MARGIN_MS - 10_000);
    expect(isEgressChainLive(CID)).toBe(true);
    await vi.advanceTimersByTimeAsync(20_000);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "token-expiry" });
    expect(deadEvents()).toEqual([]);
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
    expect(logged).toContainEqual(expect.objectContaining({ level: "info", obj: expect.objectContaining({ op: "token-expiry", session: CID }) }));
  });

  it("web-off: zero chain-dead, the tombstone keeps the cause for the notice", async () => {
    await live();
    disposeEgressChain(CID, "web-off");
    await vi.advanceTimersByTimeAsync(WATCHDOG_INTERVAL_MS * 4);
    expect(deadEvents()).toEqual([]);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "web-off" });
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// The channel (dispatcher side)
// ---------------------------------------------------------------------------------------------------------------------------

describe("the channel's dispatcher side (G13, memo item 8)", () => {
  const replies = () => world.hook.channel.fromDispatcher.filter((m) => m.type.endsWith(".res"));

  it("answers each request from the injected deps, echoing the id", async () => {
    const deps = channelDeps();
    await live(world, { channel: deps });
    world.hook.channel.emitFromHook({ v: 1, type: "readFlag", id: 7 });
    world.hook.channel.emitFromHook({ v: 1, type: "consume", id: 8, approvalId: "a-1", hash: "ab".repeat(32) });
    await vi.advanceTimersByTimeAsync(0);
    expect(deps.readFlag).toHaveBeenCalledTimes(1);
    expect(deps.consume).toHaveBeenCalledWith("a-1", "ab".repeat(32));
    expect(replies()).toEqual([
      { v: 1, type: "readFlag.res", id: 7, flag: { on: true } },
      { v: 1, type: "consume.res", id: 8, result: { consumed: true } },
    ]);
  });

  it("a dep that throws answers error.res with a short code only; a dep returning a shape outside the schema answers error.res", async () => {
    const deps = channelDeps({
      listLive: vi.fn(async () => Promise.reject(Object.assign(new Error("connection to 10.0.1.5 refused"), { code: "57014" }))),
      readFlag: vi.fn(async () => ({ on: "maybe" }) as never),
    });
    await live(world, { channel: deps });
    world.hook.channel.emitFromHook({ v: 1, type: "listLive", id: 3 });
    world.hook.channel.emitFromHook({ v: 1, type: "readFlag", id: 4 });
    await vi.advanceTimersByTimeAsync(0);
    expect([...replies()].sort((a, b) => ("id" in a ? a.id : 0) - ("id" in b ? b.id : 0))).toEqual([
      { v: 1, type: "error.res", id: 3, code: "57014" },
      { v: 1, type: "error.res", id: 4 },
    ]);
    expect(JSON.stringify(world.hook.channel.fromDispatcher)).not.toContain("10.0.1.5");
  });

  it("a REST write's text reaches createVend and no log line, Sentry call or reply: on success, on a throw that quotes it, and past the deadline (#13872)", async () => {
    const mark = "zqdispatchmarker";
    const text = `{"body":"${mark}"}`;
    const f = restVend({ bodyText: text });
    const request = { kind: "rest" as const, host: "api.github.com", fields: f.fields, bodyBytes: f.bodyBytes };
    const createVend = vi
      .fn()
      .mockResolvedValueOnce({ ok: false, reason: "cap", capScope: "conversation" })
      .mockRejectedValueOnce(Object.assign(new Error(`cannot save ${text}`), { code: "57014", details: text }))
      .mockReturnValueOnce(new Promise<never>(() => {}));
    await live(world, { channel: channelDeps({ createVend }) });
    for (const id of [21, 22, 23]) world.hook.channel.emitFromHook({ v: 1, type: "createVend", id, request });
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    expect(createVend.mock.calls.map(([r]) => r.fields.body)).toEqual([text, text, text]); // control: the text did cross
    expect(replies().map((m) => m.type)).toEqual(["createVend.res", "error.res", "error.res"]);
    const sinks = [world.hook.channel.fromDispatcher, logged, serialized];
    const sentry = [Sentry.addBreadcrumb, Sentry.captureException, Sentry.captureMessage];
    for (const fn of [reportSilentFallback, mirrorWithDebounce, warnSilentFallback, ...sentry]) sinks.push(vi.mocked(fn).mock.calls.flat().map((a) => (a instanceof Error ? `${a.message} ${a.stack}` : a)) as never);
    expect(JSON.stringify(sinks)).not.toContain(mark);
    expect(logged.some((l) => JSON.stringify(l).includes("createVend"))).toBe(true); // control: the slow call was logged
  });

  it("audit notices go to the injected emitters; a fault op is reported as a tag with no text", async () => {
    const deps = channelDeps();
    await live(world, { channel: deps });
    world.hook.channel.emitFromHook({ v: 1, type: "audit.refused", fields: { reason: "not-allowlisted", session: CID } });
    world.hook.channel.emitFromHook({ v: 1, type: "audit.vended", fields: { session: CID } });
    world.hook.channel.emitFromHook({ v: 1, type: "fault", op: "handler-catch" });
    expect(deps.audit.refused).toHaveBeenCalledWith({ reason: "not-allowlisted", session: CID });
    expect(deps.audit.vended).toHaveBeenCalledWith({ session: CID });
    const gen = egressChainStatus(CID)!.generation;
    expect(vi.mocked(mirrorWithDebounce).mock.calls).toEqual([
      [
        null,
        { feature: "egress-chain", op: "hook-fault", message: "egress chain hook fault", tags: { fault_op: "handler-catch" }, fingerprint: ["egress-chain-hook-fault", "handler-catch"], extra: { conversationId: CID } },
        `${CID}:${gen}`,
        "egress-chain-hook-fault:handler-catch",
      ],
    ]);
    expect(sentryCalls().filter((o) => o.op === "hook-fault")).toEqual([]);
    expect(isEgressChainLive(CID)).toBe(true);
  });

  it("a protocol violation closes the channel and kills the group; the hook's exit marks the live chain dead (hook-exit)", async () => {
    await live();
    world.hook.channel.emitFromHook(`${JSON.stringify({ v: 1, type: "readFlag", id: 1, extra: "x" })}\n`);
    expect(world.hook.channel.destroyed).toBe(true);
    expect(deadEvents().map((e) => e.tags?.stage)).toEqual(["hook-exit"]);
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Registry, refusals, reaper, constants
// ---------------------------------------------------------------------------------------------------------------------------

describe("the registry is the globalThis symbol, not a module-level Map (R20, Guard 7 row 3e)", () => {
  it("a second copy of the module (the route bundle) sees and disposes the chain the first copy spawned", async () => {
    await live();
    const reg = (globalThis as unknown as Record<symbol, { chains: Map<string, unknown> }>)[Symbol.for("soleur.egressChains")];
    expect(reg.chains.has(CID)).toBe(true);
    vi.resetModules();
    const copy = await import("@/server/egress-chain");
    expect(copy.isEgressChainLive(CID)).toBe(true);
    copy.disposeEgressChain(CID, "web-off");
    expect(isEgressChainLive(CID)).toBe(false);
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
  });
});

describe("chain-refused (F2, R14; memo item 4)", () => {
  it("b1-refused, mint-failed and spawn-failed reach Sentry with the stage tag and ids in extra only; scope-empty is a pino line", () => {
    reportEgressChainRefused(CID, "b1-refused", { workspaceId: "00000002-0000-4000-8000-000000000002", condition: "pr3c-pending" });
    reportEgressChainRefused(CID, "mint-failed");
    reportEgressChainRefused(CID, "spawn-failed");
    reportEgressChainRefused(CID, "scope-empty");
    expect(refusedEvents()).toEqual([
      { feature: "egress-chain", op: "chain-refused", message: "egress chain refused", tags: { stage: "b1-refused" }, fingerprint: ["egress-chain-refused", "b1-refused"], extra: { conversationId: CID, workspaceId: "00000002-0000-4000-8000-000000000002", condition: "pr3c-pending" } },
      { feature: "egress-chain", op: "chain-refused", message: "egress chain refused", tags: { stage: "mint-failed" }, fingerprint: ["egress-chain-refused", "mint-failed"], extra: { conversationId: CID } },
      { feature: "egress-chain", op: "chain-refused", message: "egress chain refused", tags: { stage: "spawn-failed" }, fingerprint: ["egress-chain-refused", "spawn-failed"], extra: { conversationId: CID } },
    ]);
    for (const e of refusedEvents()) expect(Object.values(e.tags ?? {}).join()).not.toContain(CID);
  });

  // CTO R1 (review D1): the two new refusals are pino info lines only (no Sentry), like scope-empty.
  it("web-off and flag-unreadable are pino info lines only, never Sentry", () => {
    reportEgressChainRefused(CID, "web-off");
    reportEgressChainRefused(CID, "flag-unreadable");
    expect(refusedEvents()).toEqual([]);
    for (const stage of ["web-off", "flag-unreadable"]) {
      expect(logged).toContainEqual(expect.objectContaining({ level: "info", obj: { feature: "egress-chain", op: "chain-refused", session: CID, stage } }));
    }
  });

  it("refuseEgressChain records a refused tombstone (the notice hook's input) and ends a live chain first", async () => {
    await live();
    refuseEgressChain(CID, "b1-refused");
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "refused", stage: "b1-refused" });
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
  });

  // CPO P4, CTO R8: the notice-only marker. Recorded on a scope-empty tombstone only, and never reported.
  it("refuseEgressChain records repoNotConnected only on a scope-empty refusal that passes true, and never reports it", () => {
    refuseEgressChain(CID, "scope-empty", {}, { repoNotConnected: true });
    expect(egressChainStatus(CID)).toEqual({ generation: expect.any(Number), state: "ended", cause: "refused", stage: "scope-empty", repoNotConnected: true });
    refuseEgressChain(CID, "scope-empty", {}, { repoNotConnected: false });
    expect(egressChainStatus(CID)).not.toHaveProperty("repoNotConnected");
    refuseEgressChain(CID, "scope-empty");
    expect(egressChainStatus(CID)).not.toHaveProperty("repoNotConnected");
    for (const stage of ["web-off", "flag-unreadable", "b1-refused"] as const) {
      refuseEgressChain(CID, stage, {}, { repoNotConnected: true });
      expect(egressChainStatus(CID)).not.toHaveProperty("repoNotConnected");
    }
    expect(JSON.stringify(logged)).not.toContain("repoNotConnected");
    expect(JSON.stringify(vi.mocked(reportSilentFallback).mock.calls)).not.toContain("repoNotConnected");
  });

  // #11637 (CPO chain-cap text, 2026-12-30): the second notice-only marker. The cap row below pins that the cap sets it.
  it("refuseEgressChain records chainCap only on a spawn-failed refusal that passes true, and never reports it", () => {
    refuseEgressChain(CID, "spawn-failed", {}, { chainCap: true });
    expect(egressChainStatus(CID)).toEqual({ generation: expect.any(Number), state: "ended", cause: "refused", stage: "spawn-failed", chainCap: true });
    for (const notice of [{ chainCap: false }, { repoNotConnected: true }, undefined]) {
      refuseEgressChain(CID, "spawn-failed", { step: "forwarder-spawn" }, notice);
      expect(egressChainStatus(CID)).toEqual({ generation: expect.any(Number), state: "ended", cause: "refused", stage: "spawn-failed" });
    }
    for (const stage of CHAIN_REFUSED_STAGES.filter((s) => s !== "spawn-failed")) {
      refuseEgressChain(CID, stage, {}, { chainCap: true });
      expect(egressChainStatus(CID), stage).not.toHaveProperty("chainCap");
    }
    expect(JSON.stringify(logged)).not.toContain("chainCap");
    expect(JSON.stringify(vi.mocked(reportSilentFallback).mock.calls)).not.toContain("chainCap");
  });
});

describe("reapOrphanEgressChains (startup reaper)", () => {
  it("kills only unregistered chain processes (constant spawn path and a directory under the root) and removes orphan dirs, token revoked first", async () => {
    const { dir: liveDir } = await live();
    const orphanDir = join(world.chainRoot, "f".repeat(32));
    mkdirSync(orphanDir, { mode: 0o700 });
    writeFileSync(join(orphanDir, INJECTOR_FILES.token), "ghs_orphanSynthesizedToken0000000000\n", { mode: 0o600 });
    // A second orphan after the first (Guard 11 row 3: the reaper must not stop after a compliant first).
    const orphanDir2 = join(world.chainRoot, "e".repeat(32));
    mkdirSync(orphanDir2, { mode: 0o700 });
    writeFileSync(join(orphanDir2, INJECTOR_FILES.token), "ghs_orphanSynthesizedToken1111111111", { mode: 0o600 });
    const orphanInjector = world.addProc({ argv: [EGRESS_INJECTOR_PATH, "-config", join(orphanDir, CHAIN_FILES.injectorConfig)] });
    const orphanHook = world.addProc({ argv: [NODE, "--max-old-space-size=128", "--max-semi-space-size=4", HOOK_PATH, "--chain-dir", orphanDir] });
    const elsewhere = world.addProc({ argv: [EGRESS_INJECTOR_PATH, "-config", "/tmp/other/injector.yaml"] });
    const unrelated = world.addProc({ argv: ["/usr/bin/vim", join(orphanDir, "notes")] });
    const order: string[] = [];
    world.revoke.mockImplementation(async (t: string) => void order.push(`revoke:${t}:${existsSync(t.endsWith("0") ? orphanDir : orphanDir2)}`));
    world.kills.length = 0;
    reapOrphanEgressChains(world.io());
    await vi.advanceTimersByTimeAsync(0);
    expect(world.kills.map(([p]) => p).sort()).toEqual([orphanInjector, orphanHook].sort());
    for (const p of [elsewhere, unrelated]) expect(world.procs.has(p)).toBe(true);
    expect(existsSync(orphanDir)).toBe(false);
    expect(existsSync(orphanDir2)).toBe(false);
    expect(existsSync(liveDir)).toBe(true);
    expect(isEgressChainLive(CID)).toBe(true);
    // The revoke started before the directory went.
    expect(order.sort()).toEqual(["revoke:ghs_orphanSynthesizedToken0000000000:true", "revoke:ghs_orphanSynthesizedToken1111111111:true"]);
  });
});

describe("the real scoped token never reaches the dispatcher (CLO Phase 6 fork 10, condition 3)", () => {
  it("the live outcome, the only object the B-1 seam hands on to the session env, carries no token value", async () => {
    const { out } = await live();
    expect(Object.keys(out).sort()).toEqual(["caCertPath", "caCertPem", "generation", "ok"]);
    expect(JSON.stringify(out)).not.toContain(TOKEN);
  });
  it("the seam's live branch builds its outcome from named fields only (no spread of the chain outcome)", () => {
    const seam = readFileSync(join(__dirname, "..", "server", "credential-broker", "b1-seam.ts"), "utf8");
    expect(seam).toMatch(/return \{ kind: "live", generation: outcome\.generation, caCertPem: outcome\.caCertPem, brokerPlaceholder, noProxy: brokerSessionNoProxy\(\), injectHosts: GITHUB_INJECT_HOSTS, forwarder \};/);
    expect(seam).not.toMatch(/\.\.\.outcome/);
  });
});

describe("B-3: the hook's stdout and stderr reach the logger only through the line scrubber (AC-B6)", () => {
  it("a synthesized marker in the path, query and body never reaches any log level; the closed field set does", async () => {
    await live();
    logged.length = 0;
    const MARK = "B3CHAINMARK";
    const line = JSON.stringify({ level: "warn", host: "api.github.com", path: `/repos/acme/${MARK}`, query: `q=${MARK}`, body: MARK, status: 502, method: "POST" });
    world.hook.stdout.write(`${line}\nplain ${MARK} text\n`);
    world.hook.stderr.write(`${JSON.stringify({ level: "info", host: `${MARK}.example.test`, url: `https://x/${MARK}` })}\n`);
    // The fake clock owns setImmediate; stream data flows on process.nextTick.
    for (let i = 0; i < 5; i++) await new Promise((r) => process.nextTick(r));
    expect(JSON.stringify(logged)).not.toContain(MARK);
    const lines = logged.filter((l) => l.obj.op === "child-line");
    expect(lines.map((l) => [l.level, l.obj.stream, l.obj.child_level, l.obj.host, l.obj.status, l.obj.method])).toEqual([
      ["warn", "stdout", "warn", "api.github.com", 502, "POST"],
      ["debug", "stderr", "info", "other", undefined, undefined],
    ]);
    // The serialized line a sink parses has ONE `level`, pino's numeric 40 (Vector's warn filter reads the last duplicate key).
    const out = serialized.filter((l) => l.includes('"op":"child-line"'));
    expect(out).toHaveLength(2);
    expect(out[0].match(/"level":/g)).toHaveLength(1);
    expect(JSON.parse(out[0])).toMatchObject({ level: 40, child_level: "warn", stream: "stdout", host: "api.github.com" });
    for (const l of lines) expect(Object.keys(l.obj).sort()).toEqual(expect.arrayContaining(["feature", "generation", "op", "session", "stream"]));
  });

  // PR-3e (CTO N10, CLO K6.1; Guard 6): the injector logs every request at info, in a nested `audit` object. A 401 from an
  // inject host is the only production sign of a broken token swap.
  it("a 401 from an inject host is logged at warn, whatever level the child gave it; no other status and no other host is", async () => {
    await live();
    logged.length = 0;
    const send = (host: string, status_code: number) => world.hook.stdout.write(`${JSON.stringify({ level: "INFO", msg: "request", audit: { host, method: "GET", path: "/p", status_code } })}\n`);
    for (const host of GITHUB_INJECT_HOSTS) send(host, 401);
    send("example.test", 401);
    for (const status of [200, 400, 403, 404, 500]) send("api.github.com", status);
    for (let i = 0; i < 12; i++) await new Promise((r) => process.nextTick(r));
    const lines = logged.filter((l) => l.obj.op === "child-line");
    expect(lines.map((l) => [l.level, l.obj.child_level, l.obj.host, l.obj.status])).toEqual([
      ...GITHUB_INJECT_HOSTS.map((host) => ["warn", "info", host, 401]),
      ["debug", "info", "other", 401],
      ...[200, 400, 403, 404, 500].map((status) => ["debug", "info", "api.github.com", status]),
    ]);
  });

  // CTO, review of PR #14745: a client in a loop writes one 401 per try.
  describe("the 401 line, bounded per chain", () => {
    const send = async (n: number, host: string, method: string, level = "INFO") => {
      for (let i = 0; i < n; i++) world.hook.stdout.write(`${JSON.stringify({ level, msg: "request", audit: { host, method, path: "/p", status_code: 401 } })}\n`);
      for (let i = 0; i < n + 12; i++) await new Promise((r) => process.nextTick(r));
    };
    const levels = () => logged.filter((l) => l.obj.op === "child-line").map((l) => l.level);
    const count = (level: string) => levels().filter((l) => l === level).length;

    it("100 equal ones: the first at warn, 99 at debug; another host or method has its own first; after the window, one more", async () => {
      await live();
      logged.length = 0;
      await send(100, "github.com", "GET");
      expect([levels()[0], count("warn"), count("debug")]).toEqual(["warn", 1, 99]);
      await send(2, "github.com", "POST");
      await send(2, "api.github.com", "GET");
      expect(count("warn")).toBe(3);
      await vi.advanceTimersByTimeAsync(5 * 60 * 1000 + 1);
      await send(2, "github.com", "GET");
      expect(count("warn")).toBe(4);
    });

    it("a client that never stops still gets one line per window", async () => {
      await live();
      logged.length = 0;
      await send(1, "github.com", "GET");
      await vi.advanceTimersByTimeAsync(3 * 60 * 1000);
      await send(1, "github.com", "GET");
      await vi.advanceTimersByTimeAsync(2 * 60 * 1000 + 1);
      await send(1, "github.com", "GET");
      expect(levels()).toEqual(["warn", "debug", "warn"]);
    });

    it("a new chain starts fresh, and a line the child itself put at warn or above is never held back", async () => {
      await live();
      await send(1, "github.com", "GET");
      await live();
      logged.length = 0;
      await send(2, "github.com", "GET");
      expect(levels()).toEqual(["warn", "debug"]);
      await send(3, "github.com", "GET", "WARN");
      expect(count("warn")).toBe(4);
    });
  });

  it("the module's own lines of a full chain life hold exactly these fields", async () => {
    await live();
    world.hook.stdout.write(`${JSON.stringify({ level: "INFO", msg: "request", audit: { host: "github.com", method: "GET", path: "/acme/widgets", status_code: 200 } })}\n`);
    for (let i = 0; i < 12; i++) await new Promise((r) => process.nextTick(r));
    // The end line is written only when the chain has something to count.
    for (let i = 0; i < 2; i++) world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "connect-refused" });
    disposeEgressChain(CID, "web-off");
    const keys = (op: string) => logged.filter((l) => l.obj.op === op).map((l) => Object.keys(l.obj).sort());
    expect(keys("chain-live")).toEqual([["feature", "generation", "op", "session"]]);
    expect(keys("child-line")).toEqual([["child_level", "feature", "generation", "host", "method", "op", "session", "status", "stream"]]);
    expect(keys("chain-ended")).toEqual([["cause", "feature", "generation", "hook_faults_suppressed", "op", "session"]]);
  });

  it("the chain module reads no child output raw (no resume-and-forget, no data handler of its own)", () => {
    const src = readFileSync(join(__dirname, "..", "server", "egress-chain.ts"), "utf8");
    expect(src).not.toMatch(/\.stdout\?*\.(on|resume|pipe)\(|\.stderr\?*\.(on|resume|pipe)\(/);
    expect(src.match(/pipeScrubbedLines\(/g)).toHaveLength(1);
  });
});

describe("constants", () => {
  // The injector path's parity with the hook's own spawn constant is pinned beside the adapter's tests
  // (test/egress-adapters/<adapter>/spawn-constants.test.ts).
  it("chain directories live under /dev/shm (tmpfs, R9) by default", () => {
    expect(EGRESS_CHAIN_ROOT).toBe("/dev/shm/soleur-egress-chain");
    expect(TMPFS_MAGIC).toBe(0x01021994);
  });
  it("the end causes are exactly the ones a site passes (no warm-reresolve or reaper: nothing ends a chain for either)", () => {
    expect([...CHAIN_END_CAUSES].sort()).toEqual(["chain-dead", "factory-throw", "flag-off", "session-end", "superseded", "token-expiry", "web-off"]);
    expect([...CHAIN_DEAD_STAGES]).toEqual(["probe-timeout", "hook-exit", "injector-exit", "forwarder-exit", "route-latched"]);
  });
  it("the hook environment allowlist holds no proxy variable and no secret-bearing key", () => {
    expect([...HOOK_ENV_KEYS]).toEqual(["PATH"]);
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Review fixes (#11637 PR-3b2 review, batch A and CTO R2, R4, R6, R7; CLO L22)
// ---------------------------------------------------------------------------------------------------------------------------

describe("the injector's exit reaches egress-chain-dead (A3)", () => {
  it("the injector-exit fault's code and signal are the event's exit_code and signal", async () => {
    await live();
    world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", code: 2, signal: null });
    expect(deadEvents()).toHaveLength(1);
    expect(deadEvents()[0]).toMatchObject({ tags: { stage: "injector-exit" }, extra: { exit_code: 2, signal: null } });
    vi.mocked(reportSilentFallback).mockClear();
    await live();
    world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", code: null, signal: "SIGKILL" });
    expect(deadEvents()[0]).toMatchObject({ tags: { stage: "injector-exit" }, extra: { exit_code: null, signal: "SIGKILL" } });
  });
});

describe("the dispatcher bounds each channel dep call (A4)", () => {
  it("a dep that never settles is answered error.res (no code) at CHANNEL_DEP_DEADLINE_MS, below the hook's timeout, and only once", async () => {
    expect(CHANNEL_DEP_DEADLINE_MS).toBeLessThan(CHANNEL_REQUEST_TIMEOUT_MS);
    const deps = channelDeps({ listLive: vi.fn(() => new Promise<never>(() => {})) });
    await live(world, { channel: deps });
    world.hook.channel.emitFromHook({ v: 1, type: "listLive", id: 11 });
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS - 1);
    expect(world.hook.channel.fromDispatcher.filter((m) => "id" in m && m.id === 11)).toEqual([]);
    await vi.advanceTimersByTimeAsync(2);
    expect(world.hook.channel.fromDispatcher.filter((m) => m.type !== "probe" && "id" in m && m.id === 11)).toEqual([{ v: 1, type: "error.res", id: 11 }]);
  });
});

// CTO fix-round R6, amended by CTO fr2 R1: a dep call is logged when it passes the HOOK's own deadline for its request type
// (the hook has given up by then), once per request type per chain at warn, the rest counted onto the end line. The
// dispatcher's 25 s backstop still answers error.res, and adds no second line.
describe("channel dep timeouts are logged once per request type per chain (CTO fix-round R6, fr2 R1)", () => {
  const hang = () => vi.fn(() => new Promise<never>(() => {}));
  const slow = <T>(ms: number, value: T) => vi.fn(() => new Promise<T>((resolve) => setTimeout(() => resolve(value), ms)));
  const timeouts = () => logged.filter((l) => l.obj.op === "channel-dep-timeout");
  const ask = (type: "listLive" | "readFlag", id: number) => world.hook.channel.emitFromHook({ v: 1, type, id });
  const replies = (id: number) => world.hook.channel.fromDispatcher.filter((m) => m.type !== "probe" && "id" in m && m.id === id);
  const line = (gen: number, request: string, deadline: number) => ({
    level: "warn",
    obj: { feature: "egress-chain", op: "channel-dep-timeout", session: CID, generation: gen, request, deadline_ms: deadline },
    msg: "egress chain channel dep timed out",
  });

  it("the per-type deadlines are the hook core's (vend-limits.ts)", () => {
    expect(HOOK_SIDE_DEADLINE_MS).toEqual({
      readFlag: VEND_FLAG_READ_DEADLINE_MS,
      readWebAccess: VEND_WEB_READ_DEADLINE_MS,
      listLive: VEND_LIST_DEADLINE_MS,
      consume: VEND_CONSUME_DEADLINE_MS,
      createVend: VEND_CREATE_HOOK_DEADLINE_MS,
    });
    expect(HOOK_SIDE_DEADLINE_MS).toEqual({ readFlag: 5000, readWebAccess: 5000, listLive: 3000, consume: 3000, createVend: 5000 });
  });

  it("a listLive answered at 3,001 ms: one warn with deadline_ms 3000, and the reply is the real listLive.res", async () => {
    await live(world, { channel: channelDeps({ listLive: slow(3001, []) }) });
    const gen = egressChainStatus(CID)!.generation;
    ask("listLive", 21);
    await vi.advanceTimersByTimeAsync(3002);
    expect(timeouts()).toEqual([line(gen, "listLive", 3000)]);
    expect(replies(21)).toEqual([{ v: 1, type: "listLive.res", id: 21, rows: [] }]);
  });

  it("a listLive answered at 2,999 ms: no line", async () => {
    await live(world, { channel: channelDeps({ listLive: slow(2999, []) }) });
    ask("listLive", 22);
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    expect(timeouts()).toEqual([]);
    expect(replies(22)).toEqual([{ v: 1, type: "listLive.res", id: 22, rows: [] }]);
  });

  it("a readFlag answered at 5,001 ms: one warn with deadline_ms 5000", async () => {
    await live(world, { channel: channelDeps({ readFlag: slow(5001, { on: true as const }) }) });
    const gen = egressChainStatus(CID)!.generation;
    ask("readFlag", 23);
    await vi.advanceTimersByTimeAsync(4999);
    expect(timeouts()).toEqual([]);
    await vi.advanceTimersByTimeAsync(3);
    expect(timeouts()).toEqual([line(gen, "readFlag", 5000)]);
  });

  it("a listLive still unanswered at 25 s: exactly one line (at the hook's deadline), and the reply is error.res with no code", async () => {
    await live(world, { channel: channelDeps({ listLive: hang() }) });
    const gen = egressChainStatus(CID)!.generation;
    ask("listLive", 11);
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    expect(timeouts()).toEqual([line(gen, "listLive", VEND_LIST_DEADLINE_MS)]);
    expect(replies(11)).toEqual([{ v: 1, type: "error.res", id: 11 }]);
  });

  it("50 slow listLive calls (each answered at 3,001 ms): 1 warn, and dep_timeouts 49 on the end line", async () => {
    await live(world, { channel: channelDeps({ listLive: slow(3001, []) }) });
    const gen = egressChainStatus(CID)!.generation;
    for (let i = 0; i < 50; i++) ask("listLive", 400 + i);
    await vi.advanceTimersByTimeAsync(3002);
    expect(timeouts()).toEqual([line(gen, "listLive", 3000)]);
    disposeEgressChain(CID, "web-off");
    expect(logged.filter((l) => l.obj.op === "chain-ended")).toEqual([
      { level: "warn", obj: { feature: "egress-chain", op: "chain-ended", session: CID, generation: gen, cause: "web-off", dep_timeouts: { listLive: 49 } }, msg: "egress chain ended" },
    ]);
  });

  it("50 timeouts of one type: 1 warn, and dep_timeouts 49 on the end line; another type gets its own warn", async () => {
    await live(world, { channel: channelDeps({ listLive: hang(), readFlag: hang() }) });
    const gen = egressChainStatus(CID)!.generation;
    for (let i = 0; i < 50; i++) ask("listLive", 100 + i);
    ask("readFlag", 200);
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    expect(timeouts().map((l) => l.obj.request)).toEqual(["listLive", "readFlag"]);
    disposeEgressChain(CID, "web-off");
    expect(logged.filter((l) => l.obj.op === "chain-ended")).toEqual([
      { level: "warn", obj: { feature: "egress-chain", op: "chain-ended", session: CID, generation: gen, cause: "web-off", dep_timeouts: { listLive: 49 } }, msg: "egress chain ended" },
    ]);
  });

  it("a dep rejection is not a timeout: no channel-dep-timeout line", async () => {
    await live(world, { channel: channelDeps({ listLive: vi.fn(async () => Promise.reject(Object.assign(new Error("boom"), { code: "57014" }))) }) });
    ask("listLive", 12);
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    expect(timeouts()).toEqual([]);
    disposeEgressChain(CID, "web-off");
    expect(logged.filter((l) => l.obj.op === "chain-ended")).toEqual([]);
  });

  // Review fr2 TD F4: the deadline timer outlives a dispose; its timeout must not log (or count) for the ended chain.
  it("a dep still pending when the chain is disposed: no channel-dep-timeout line after the deadline", async () => {
    await live(world, { channel: channelDeps({ listLive: hang() }) });
    ask("listLive", 13);
    await vi.advanceTimersByTimeAsync(1);
    disposeEgressChain(CID, "web-off");
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    expect(timeouts()).toEqual([]);
    expect(world.hook.channel.fromDispatcher.filter((m) => m.type !== "probe" && "id" in m && m.id === 13)).toEqual([]);
  });

  it("the counts ride on SOLEUR_EGRESS_CHAIN_DEAD", async () => {
    await live(world, { channel: channelDeps({ listLive: hang() }) });
    for (let i = 0; i < 3; i++) ask("listLive", 300 + i);
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    world.hook.die(1, null);
    expect(logged.find((l) => l.msg.startsWith("SOLEUR_EGRESS_CHAIN_DEAD"))?.obj).toMatchObject({ dep_timeouts: { listLive: 2 } });
  });
});

// CTO fix-round R5: the token-expiry line is warn only when it carries a count (a clean expiry is every live chain's normal end).
describe("the token-expiry line's level (CTO fix-round R5)", () => {
  const expire = async () => {
    await vi.advanceTimersByTimeAsync(60 * 60 * 1000 - TOKEN_EXPIRY_MARGIN_MS + 10_000);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "token-expiry" });
    return logged.filter((l) => l.obj.op === "token-expiry");
  };

  it("a clean token expiry: one info line with no counts", async () => {
    await live();
    const gen = egressChainStatus(CID)!.generation;
    expect(await expire()).toEqual([{ level: "info", obj: { feature: "egress-chain", op: "token-expiry", session: CID, generation: gen }, msg: "egress chain ended at token expiry" }]);
  });

  it("token expiry with suppressed hook faults: one warn line carrying the count", async () => {
    await live();
    for (let i = 0; i < 4; i++) world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "connect-refused" });
    const lines = await expire();
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatchObject({ level: "warn", obj: { hook_faults_suppressed: { "connect-refused": 3 } } });
    expect(lines[0].obj).not.toHaveProperty("dep_timeouts");
  });

  it("token expiry with counted dep timeouts: one warn line carrying dep_timeouts", async () => {
    await live(world, { channel: channelDeps({ readWebAccess: vi.fn(() => new Promise<never>(() => {})) }) });
    world.hook.channel.emitFromHook({ v: 1, type: "readWebAccess", id: 1 });
    world.hook.channel.emitFromHook({ v: 1, type: "readWebAccess", id: 2 });
    await vi.advanceTimersByTimeAsync(CHANNEL_DEP_DEADLINE_MS + 1);
    const lines = await expire();
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatchObject({ level: "warn", obj: { dep_timeouts: { readWebAccess: 1 } } });
  });
});

describe("dead code and tombstones (A10, A14)", () => {
  it("factory-throw drops the record, as session-end does (the Query never ran, or its chain never went live: no notice either way)", async () => {
    await live();
    disposeEgressChain(CID, "factory-throw");
    expect(egressChainStatus(CID)).toBeUndefined();
    refuseEgressChain(CID, "b1-refused");
    disposeEgressChain(CID, "factory-throw");
    expect(egressChainStatus(CID)).toBeUndefined();
    // Every other teardown keeps the tombstone for the notice.
    await live();
    disposeEgressChain(CID, "web-off");
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "web-off" });
  });

  it("the four injector ports are distinct even when the kernel hands one out twice", async () => {
    world.portQueue = [41500, 41500, 41501, 41501, 41502, 41503];
    const { dir } = await live();
    const cfg = parseYaml(readFileSync(join(dir, CHAIN_FILES.injectorConfig), "utf8")) as { proxy: Record<string, string>; metrics: { listen: string } };
    const ports = ["tunnel_listen", "http_listen", "https_listen"].map((k) => cfg.proxy[k]).concat(cfg.metrics.listen);
    expect(new Set(ports).size).toBe(4);
    expect(ports.sort()).toEqual(["127.0.0.1:41500", "127.0.0.1:41501", "127.0.0.1:41502", "127.0.0.1:41503"]);
  });
});

// The second attempt (#14436; CTO rulings Q2 and A to G of 2026-12-30). A listener that cannot start ends the injector with code 0,
// so exactly that end, before the first probe has passed, is tried once more on four other ports. Everything else fails as it was seen.
describe("a chain start is tried a second time after a clean exit of the injector, and only then", () => {
  const failed = () => logged.filter((l) => l.obj.op === "spawn-step-failed");
  const retried = () => logged.filter((l) => l.obj.op === "spawn-retry");
  const start = (over: Partial<EgressChainSpawnInput> = {}) => settle(spawnEgressChain(input(world, over), world.io()), 50, READY_TIMEOUT_MS + 10_000);
  const line = (step: string, more: Record<string, unknown> = {}) => ({ level: "warn", obj: { feature: "egress-chain", op: "spawn-step-failed", session: CID, step, ...more } });

  it("goes live on the second start: new ports, one mint, the same token, keys and credentials, and the old group gone first", async () => {
    world.injectorPerStart = [EXIT_ZERO];
    world.killDelayMs = 200;
    const inp = input(world);
    const out = await settle(spawnEgressChain(inp, world.io()));
    expect(out).toMatchObject({ ok: true });
    expect(isEgressChainLive(CID)).toBe(true);
    expect(world.spawns).toHaveLength(2);
    const [first, second] = world.atSpawn;
    expect(new Set([...Object.values(first.ports), ...Object.values(second.ports)]).size).toBe(8);
    expect(second).toMatchObject({ socketLeft: false, earlierProcesses: 0, tokenOnDisk: TOKEN });
    expect(world.spawns[1].args).toEqual(world.spawns[0].args);
    expect(world.mint).toHaveBeenCalledTimes(1);
    expect(world.revoke).not.toHaveBeenCalled();
    const handshakes = world.hooks.map((h) => h.channel.fromDispatcher.find((m) => m.type === "handshake"));
    expect(handshakes[1]).toEqual(handshakes[0]);
    expect(inp.arms).toHaveLength(1);
    expect(inp.arms[0].tunnelPath).toBe(`127.0.0.1:${second.ports.tunnel_listen}`);
    // One line, and these fields only (a condition of the CLO).
    expect(retried()).toEqual([expect.objectContaining({ level: "warn", obj: { feature: "egress-chain", op: "spawn-retry", session: CID, reason: "injector-exit-zero", attempts: 2 } })]);
    expect(failed()).toEqual([]);
    expect(refusedEvents()).toEqual([]);
    disposeEgressChain(CID, "web-off");
    expect(world.revoke.mock.calls).toEqual([[TOKEN]]);
  });

  it("a first start that works writes neither line", async () => {
    await live();
    expect([...retried(), ...failed()]).toEqual([]);
    expect(world.spawns).toHaveLength(1);
  });

  it("two clean exits: no third start, one line, one revoke", async () => {
    world.behaviour.injector = EXIT_ZERO;
    expect(await start()).toEqual({ ok: false, stage: "spawn-failed" });
    expect(world.spawns).toHaveLength(2);
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 2, reason: "injector-exit-zero" }))]);
    expect(retried()).toEqual([]);
    // The attempt and its reason stay in the log line: the event names the stage and the session only.
    expect(refusedEvents()).toEqual([expect.objectContaining({ feature: "egress-chain", tags: { stage: "spawn-failed" }, extra: { conversationId: CID } })]);
    expect(world.revoke.mock.calls).toEqual([[TOKEN]]);
    expect(dirsUnder(world)).toEqual([]);
  });

  it("the second start's own end is named, never the first one's", async () => {
    world.injectorPerStart = [EXIT_ZERO, { exit: { code: null, signal: "SIGKILL" } }];
    await start();
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 2, reason: "injector-signal" }))]);
  });

  it.each<[string, string, () => void]>([
    ["code 1", "injector-exit-error", () => void (world.behaviour.injector = { exit: { code: 1, signal: null } })],
    ["neither a code nor a signal", "injector-exit-error", () => void (world.behaviour.injector = { exit: { code: null, signal: null } })],
    ["a signal", "injector-signal", () => void (world.behaviour.injector = { exit: { code: null, signal: "SIGKILL" } })],
    ["the injector never started", "injector-spawn", () => void (world.behaviour.injector = "fault")],
    ["nothing happens in time", "timeout", () => void (world.behaviour.injector = "none")],
  ])("%s -> one start, reason %s", async (_n, reason, arrange) => {
    arrange();
    expect(await start()).toEqual({ ok: false, stage: "spawn-failed" });
    expect(world.spawns).toHaveLength(1);
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 1, reason }))]);
  });

  it.each<[string, () => void]>([
    ["the hook ends", () => world.hook.die(0, null)],
    ["the hook's channel breaks", () => world.hook.channel.emit("error", new Error("EPIPE"))],
    ["the hook ends right after it reported a clean exit", () => {
      world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", code: 0, signal: null });
      world.hook.die(1, null);
    }],
  ])("%s -> one start", async (name, act) => {
    world.behaviour.injector = "none";
    const p = start();
    await vi.advanceTimersByTimeAsync(200);
    act();
    expect(await p).toEqual({ ok: false, stage: "spawn-failed" });
    expect(world.spawns).toHaveLength(1);
    // The first cause seen is the one named.
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 1, reason: name.includes("reported") ? "injector-exit-zero" : "hook-gone" }))]);
  });

  it.each(LISTENERS.flatMap((key) => (["missing", "foreign"] as const).map((state) => [key, state] as const)))("not ready while the injector does not own %s (%s)", async (key, state) => {
    world.notOwned[key] = state;
    expect(await start()).toEqual({ ok: false, stage: "spawn-failed" });
    expect(world.order).not.toContain("probe");
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 1, reason: "timeout" }))]);
  });

  it("a clean exit that arrives with the probe's answer is read before the forwarder is armed", async () => {
    world.injectorPerStart = [{ ...EXIT_ZERO, at: "probe" }];
    const inp = input(world);
    expect(await settle(spawnEgressChain(inp, world.io()))).toMatchObject({ ok: true });
    expect(world.spawns).toHaveLength(2);
    expect(inp.arms).toHaveLength(1);
  });

  it("a clean exit while the probe is unanswered starts again at once, not after the probe's five seconds", async () => {
    world.behaviour.answerProbes = false;
    const p = start();
    await vi.advanceTimersByTimeAsync(200);
    expect(world.order).toContain("probe");
    world.behaviour.answerProbes = true;
    world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", code: 0, signal: null });
    await vi.advanceTimersByTimeAsync(300);
    expect(world.spawns).toHaveLength(2);
    expect(await p).toMatchObject({ ok: true });
  });

  it("no second start with under three seconds left", async () => {
    world.behaviour.injector = { ...EXIT_ZERO, afterMs: READY_TIMEOUT_MS - 2_900 };
    await start();
    expect(world.spawns).toHaveLength(1);
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 1, reason: "injector-exit-zero" }))]);
  });

  it("both starts share the one ten-second limit until they are ready", async () => {
    world.injectorPerStart = [{ ...EXIT_ZERO, afterMs: 6_000 }, "none"];
    const began = Date.now();
    await start();
    expect(world.spawns).toHaveLength(2);
    expect(Date.now() - began).toBeLessThanOrEqual(READY_TIMEOUT_MS + 200);
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 2, reason: "timeout" }))]);
  });

  it("an old group that does not go within a second: no second start", async () => {
    world.behaviour.injector = EXIT_ZERO;
    world.killDelayMs = null;
    const began = Date.now();
    expect(await start()).toEqual({ ok: false, stage: "spawn-failed" });
    expect(Date.now() - began).toBeLessThan(1_500);
    expect(world.spawns).toHaveLength(1);
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 1, reason: "injector-exit-zero" }))]);
  });

  it("an old group that goes just within the second still gets its second start", async () => {
    world.injectorPerStart = [EXIT_ZERO];
    world.killDelayMs = 850;
    expect(await start()).toMatchObject({ ok: true });
    expect(world.atSpawn[1]).toMatchObject({ earlierProcesses: 0 });
  });

  it("a hook that ends during the last readiness check is not probed: refused at once, not after five seconds", async () => {
    // The kill does not land in time, so the injector still owns its four ports when the check comes back.
    world.killDelayMs = null;
    const io = world.io();
    const connect = vi.fn(async (port: number) => {
      const up = await io.connect!(port);
      if (up && world.hook.exitCode === null) {
        world.hook.channel.emit("error", new Error("EPIPE"));
        world.hook.die(1, null);
      }
      return up;
    });
    const began = Date.now();
    expect(await settle(spawnEgressChain(input(world), { ...io, connect }), 50, READY_TIMEOUT_MS + 10_000)).toEqual({ ok: false, stage: "spawn-failed" });
    expect(connect).toHaveBeenCalled();
    expect(Date.now() - began).toBeLessThan(1_000);
    expect(world.spawns).toHaveLength(1);
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 1, reason: "hook-gone" }))]);
  });

  it("a hook whose channel broke while the forwarder was armed is refused, not live, before its exit is seen", async () => {
    world.killDelayMs = null;
    const arm = vi.fn(async () => {
      world.hook.channel.emit("error", new Error("EPIPE"));
    });
    expect(await start({ armForwarder: arm })).toEqual({ ok: false, stage: "spawn-failed" });
    expect(isEgressChainLive(CID)).toBe(false);
    expect(failed()).toEqual([expect.objectContaining(line("arm", { attempts: 1, reason: "hook-gone" }))]);
  });

  it("a teardown between the two starts wins: disposed, no second start, one revoke, nothing on disk", async () => {
    world.behaviour.injector = EXIT_ZERO;
    world.killDelayMs = 500;
    const freePort = vi.fn(world.io().freePort);
    const p = settle(spawnEgressChain(input(world), { ...world.io(), freePort }));
    await vi.advanceTimersByTimeAsync(200);
    disposeEgressChain(CID, "web-off");
    expect(await p).toEqual({ ok: false, stage: "disposed" });
    expect(world.spawns).toHaveLength(1);
    // Nothing of a second start was begun: the ports drawn are the first four.
    expect(freePort).toHaveBeenCalledTimes(4);
    expect(world.revoke.mock.calls).toEqual([[TOKEN]]);
    expect(dirsUnder(world)).toEqual([]);
    expect([...retried(), ...failed()]).toEqual([]);
  });

  it("a teardown while the new ports are drawn wins as well", async () => {
    world.behaviour.injector = EXIT_ZERO;
    const io = world.io();
    let draws = 0;
    const freePort = async () => {
      if (++draws === 5) disposeEgressChain(CID, "web-off");
      return io.freePort!();
    };
    expect(await settle(spawnEgressChain(input(world), { ...io, freePort }))).toEqual({ ok: false, stage: "disposed" });
    expect(draws).toBe(8);
    expect(world.spawns).toHaveLength(1);
    expect(world.revoke.mock.calls).toEqual([[TOKEN]]);
    expect(dirsUnder(world)).toEqual([]);
    expect([...retried(), ...failed()]).toEqual([]);
  });

  it("no four new ports to be had: no second start, and the first cause is reported", async () => {
    world.behaviour.injector = EXIT_ZERO;
    world.portQueue = [41500, 41501, 41502, 41503, ...Array.from({ length: 64 }, (_, i) => 41500 + (i % 4))];
    await start();
    expect(world.spawns).toHaveLength(1);
    expect(failed()).toEqual([expect.objectContaining(line("readiness", { attempts: 1, reason: "injector-exit-zero" }))]);
  });

  it("late events of the first hook do not touch the live chain", async () => {
    world.injectorPerStart = [EXIT_ZERO];
    await live();
    const [old, current] = world.hooks;
    old.channel.emit("data", Buffer.from(encodeFrame({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", code: 0, signal: null })));
    old.channel.emit("error", new Error("EPIPE"));
    old.emit("exit", 1, null);
    await vi.advanceTimersByTimeAsync(30_000);
    expect(isEgressChainLive(CID)).toBe(true);
    expect(deadEvents()).toEqual([]);
    expect(current.exitCode ?? current.signalCode).toBeNull();
  });

  it.each<[string, string, (hook: FakeHook) => void]>([
    ["hook ends", "hook-exit", (hook) => hook.die(1, null)],
    ["injector ends", "injector-exit", (hook) => hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", code: 0, signal: null })],
  ])("a chain that went live on the second start ends when its own %s, with no third start", async (_n, stage, act) => {
    world.injectorPerStart = [EXIT_ZERO];
    await live();
    expect(world.spawns).toHaveLength(2);
    act(world.hook);
    await vi.advanceTimersByTimeAsync(0);
    expect(isEgressChainLive(CID)).toBe(false);
    expect(deadEvents().map((e) => e.tags?.stage)).toEqual([stage]);
    await vi.advanceTimersByTimeAsync(READY_TIMEOUT_MS);
    expect(world.spawns).toHaveLength(2);
  });

  it("the arm step never starts again: a refused arm has no reason, an injector that ended has its own", async () => {
    await start({ armForwarder: vi.fn(async () => Promise.reject(new Error("no acknowledgement"))) });
    expect(failed().at(-1)).toMatchObject(line("arm", { attempts: 1 }));
    expect(failed().at(-1)!.obj).not.toHaveProperty("reason");

    const arm = vi.fn(async () => {
      world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op: "injector-exit", code: 0, signal: null });
    });
    const before = world.spawns.length;
    await start({ armForwarder: arm });
    expect(world.spawns.length - before).toBe(1);
    expect(failed().at(-1)).toMatchObject(line("arm", { attempts: 1, reason: "injector-exit-zero" }));
  });

  it("a start that fails before any hook ran says neither attempts nor reason", async () => {
    world.spawnThrows = true;
    await start();
    expect(failed().map((l) => l.obj)).toEqual([line("hook").obj]);
  });

  it("a dispatcher killed between the two starts leaves its whole directory: the reaper revokes the token and removes it", async () => {
    world.behaviour.injector = EXIT_ZERO;
    world.killDelayMs = 500;
    const p = start();
    await vi.advanceTimersByTimeAsync(200);
    // What the first start left, under a name that no registered chain has.
    const [mine] = dirsUnder(world);
    const orphan = join(world.chainRoot, "0123456789abcdef0123456789abcdef");
    cpSync(join(world.chainRoot, mine), orphan, { recursive: true });
    expect(readdirSync(orphan)).toEqual(expect.arrayContaining([CHAIN_FILES.injectorConfig, CHAIN_FILES.hookSocket, INJECTOR_FILES.token]));
    disposeEgressChain(CID, "web-off");
    await p;
    world.revoke.mockClear();
    reapOrphanEgressChains(world.io());
    expect(world.revoke.mock.calls).toEqual([[TOKEN]]);
    expect(dirsUnder(world)).toEqual([]);
  });
});

describe("the ports the injector gets (#14436)", () => {
  it("lie below the range the kernel hands out by itself", async () => {
    const { freePort: _f, ...io } = world.io();
    expect(await settle(spawnEgressChain(input(world), io))).toMatchObject({ ok: true });
    for (const port of Object.values(world.atSpawn[0].ports)) {
      expect(port).toBeGreaterThanOrEqual(20_000);
      expect(port).toBeLessThan(32_768);
    }
  });

  it("a taken port is drawn again, a bounded number of times", async () => {
    const srv = createServer();
    await new Promise<void>((resolve) => srv.listen(0, "127.0.0.1", resolve));
    const taken = (srv.address() as { port: number }).port;
    const free = await freeLoopbackPort();
    const draws = [taken, taken, free];
    expect(await freeLoopbackPort(() => draws.shift()!)).toBe(free);
    const always = vi.fn(() => taken);
    await expect(freeLoopbackPort(always)).rejects.toMatchObject({ code: "EADDRINUSE" });
    expect(always.mock.calls.length).toBeLessThanOrEqual(32);
    await new Promise((resolve) => srv.close(resolve));
  });
});

describe("the production mint and revoke bindings (A15, test-design P2-1)", () => {
  it("with no override, the chain mints through mintScopedInstallationToken with the input's permissions object, and dispose revokes through revokeInstallationToken", async () => {
    vi.mocked(mintScopedInstallationToken).mockReset().mockResolvedValue({ token: TOKEN, expiresAt: Date.now() + 3_600_000, repositorySelection: "selected", repositories: [{ id: REPOSITORY_ID, fullName: "acme/widgets" }], permissions: {} } as never);
    vi.mocked(revokeInstallationToken).mockReset().mockResolvedValue(undefined as never);
    const { mint: _m, revoke: _r, ...io } = world.io();
    const inp = input(world, { permissions: BROKER_TOKEN_PERMISSIONS });
    expect(await settle(spawnEgressChain(inp, io))).toMatchObject({ ok: true });
    expect(vi.mocked(mintScopedInstallationToken)).toHaveBeenCalledTimes(1);
    const [kind, installationId, args] = vi.mocked(mintScopedInstallationToken).mock.calls[0];
    expect(kind).toBe("customer");
    expect(installationId).toBe(4242);
    expect(args.permissions).toBe(BROKER_TOKEN_PERMISSIONS);
    expect(args).toEqual({ repositories: ["widgets"], allowlist: ["acme/widgets"], permissions: BROKER_TOKEN_PERMISSIONS });
    expect(vi.mocked(revokeInstallationToken)).not.toHaveBeenCalled();
    disposeEgressChain(CID, "web-off");
    expect(vi.mocked(revokeInstallationToken).mock.calls).toEqual([[TOKEN]]);
  });

  it("the reaper, with no override, revokes an orphan's token through revokeInstallationToken", () => {
    vi.mocked(revokeInstallationToken).mockReset().mockResolvedValue(undefined as never);
    const orphan = join(world.chainRoot, "d".repeat(32));
    mkdirSync(orphan, { recursive: true, mode: 0o700 });
    writeFileSync(join(orphan, INJECTOR_FILES.token), "ghs_orphanSynthesizedToken2222222222", { mode: 0o600 });
    const { revoke: _r, mint: _m, ...io } = world.io();
    reapOrphanEgressChains(io);
    expect(vi.mocked(revokeInstallationToken).mock.calls).toEqual([["ghs_orphanSynthesizedToken2222222222"]]);
    expect(existsSync(orphan)).toBe(false);
  });
});

describe("the reaper (A9, CTO R7)", () => {
  it.skipIf(typeof process.getuid === "function" && process.getuid() === 0)(
    "one orphan directory that cannot be removed does not stop the others: each is revoked, the rest removed, the failure reported with its errno only",
    () => {
      const bad = join(world.chainRoot, "a".repeat(32));
      const good = join(world.chainRoot, "b".repeat(32));
      for (const [d, t] of [[bad, "ghs_orphanBadSynthesized000000000000"], [good, "ghs_orphanGoodSynthesized00000000000"]] as const) {
        mkdirSync(d, { recursive: true, mode: 0o700 });
        writeFileSync(join(d, INJECTOR_FILES.token), t, { mode: 0o600 });
      }
      // A read-only subdirectory holding a file: rmSync fails with EACCES on it.
      mkdirSync(join(bad, "locked"));
      writeFileSync(join(bad, "locked", "f"), "x");
      chmodSync(join(bad, "locked"), 0o500);
      try {
        reapOrphanEgressChains(world.io());
        expect(world.revoke.mock.calls.map(([t]) => t).sort()).toEqual(["ghs_orphanBadSynthesized000000000000", "ghs_orphanGoodSynthesized00000000000"]);
        expect(existsSync(good)).toBe(false);
        const ev = sentryCalls().filter((o) => o.op === "reap-dirs");
        expect(ev).toEqual([{ feature: "egress-chain", op: "reap-dirs", message: "egress chain reaper could not clean the chain root", extra: { code: "EACCES", error_class: "Error" } }]);
        expect(vi.mocked(reportSilentFallback).mock.calls.filter(([, o]) => o.op === "reap-dirs").map(([e]) => e)).toEqual([null]);
      } finally {
        chmodSync(join(bad, "locked"), 0o700);
      }
    },
  );

  it("returns before any /proc scan when the chain root does not exist", () => {
    rmSync(world.chainRoot, { recursive: true, force: true });
    reapOrphanEgressChains(world.io());
    expect(world.procScans).toBe(0);
  });
});

describe("/proc reads without a full scan (CTO R7)", () => {
  it("readiness finds the injector through the hook's children file: no full /proc scan", async () => {
    await live();
    expect(world.procScans).toBe(0);
  });

  it("a kernel without the children file falls back to the full scan, and warns exactly once per process (two chains)", async () => {
    world.childrenUnsupported = true;
    await live();
    expect(world.procScans).toBeGreaterThan(0);
    disposeEgressChain(CID, "session-end");
    await live();
    // The latch is reset between tests by __resetEgressChainsForTests (beforeEach), so this count is this test's own.
    expect(logged.filter((l) => l.obj.op === "proc-children-unavailable")).toHaveLength(1);
  });

  // Review fix round 1 (perf P-N1): a hook thread that exits between the task listing and its children read is skipped. It is
  // not a kernel without the children file: no full scan and no warn.
  it("a thread that exits mid-read is skipped: no full scan, no warn", async () => {
    world.vanishingThread = true;
    await live();
    expect(world.procScans).toBe(0);
    expect(logged.filter((l) => l.obj.op === "proc-children-unavailable")).toHaveLength(0);
  });

  it("the group kill uses the known members first: leader alive -> no scan; leader dead, injector alive -> killed with no scan", async () => {
    await live();
    world.procScans = 0;
    const pgid = world.hook.pid;
    disposeEgressChain(CID, "web-off");
    expect(world.kills).toContainEqual([-pgid, "SIGKILL"]);
    expect(world.procScans).toBe(0);

    world.kills.length = 0;
    await live();
    world.procScans = 0;
    const pgid2 = world.hook.pid;
    world.procs.delete(pgid2);
    world.hook.exitCode = 1;
    disposeEgressChain(CID, "web-off");
    expect(world.kills).toContainEqual([-pgid2, "SIGKILL"]);
    expect(world.procScans).toBe(0);
  });

  it("both known members dead with a stray chain process left in the group -> one full scan and the kill (R21)", async () => {
    const { dir } = await live();
    const pgid = world.hook.pid;
    for (const [pid, p] of [...world.procs]) if (p.pgrp === pgid) world.procs.delete(pid);
    world.hook.exitCode = 1;
    world.addProc({ argv: [EGRESS_INJECTOR_PATH, "-config", join(dir, CHAIN_FILES.injectorConfig)], pgrp: pgid });
    world.procScans = 0;
    world.kills.length = 0;
    disposeEgressChain(CID, "web-off");
    expect(world.procScans).toBe(1);
    expect(world.kills).toContainEqual([-pgid, "SIGKILL"]);
  });
});

describe("the forwarder's latched inject route (CTO R4)", () => {
  it("a live chain: route-latched is an egress-chain-dead stage, then the chain is disposed", async () => {
    await live();
    const gen = egressChainStatus(CID)!.generation;
    noteRouteLatched(CID, gen + 1); // another generation: nothing
    expect(deadEvents()).toEqual([]);
    noteRouteLatched(CID, gen);
    expect(deadEvents().map((e) => [e.tags?.stage, e.fingerprint])).toEqual([["route-latched", ["egress-chain-dead", "route-latched"]]]);
    expect(egressChainStatus(CID)).toMatchObject({ state: "ended", cause: "chain-dead", stage: "route-latched" });
    expect(world.revoke).toHaveBeenCalledWith(TOKEN);
  });

  it("a starting chain: a latch before it is live fails the start (spawn-failed at arm), never live, no chain-dead", async () => {
    const inp = input(world);
    inp.armForwarder = vi.fn(async () => {
      world.order.push("arm");
      noteRouteLatched(CID, egressChainStatus(CID)!.generation);
    });
    const out = await settle(spawnEgressChain(inp, world.io()));
    expect(out).toEqual({ ok: false, stage: "spawn-failed" });
    expect(isEgressChainLive(CID)).toBe(false);
    expect(deadEvents()).toEqual([]);
    expect(logged).toContainEqual(expect.objectContaining({ level: "warn", obj: expect.objectContaining({ op: "spawn-step-failed", step: "arm" }) }));
  });
});

describe("hook-fault dedup per chain (CTO R6)", () => {
  const faults = (op: "connect-refused" | "handler-catch", n: number) => {
    for (let i = 0; i < n; i++) world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op });
  };
  const mirrored = () => vi.mocked(mirrorWithDebounce).mock.calls.map(([, ctx, key, cls]) => [ctx.tags?.fault_op, key, cls]);

  it("1,000 connect-refused faults on one chain: one Sentry event, 999 counted on the chain's end line", async () => {
    await live();
    const gen = egressChainStatus(CID)!.generation;
    faults("connect-refused", 1000);
    expect(mirrored()).toEqual([["connect-refused", `${CID}:${gen}`, "egress-chain-hook-fault:connect-refused"]]);
    disposeEgressChain(CID, "web-off");
    const end = logged.filter((l) => l.obj.op === "chain-ended");
    expect(end).toEqual([
      { level: "warn", obj: { feature: "egress-chain", op: "chain-ended", session: CID, generation: gen, cause: "web-off", hook_faults_suppressed: { "connect-refused": 999 } }, msg: "egress chain ended" },
    ]);
  });

  it("a different op on the same chain and the same op on a second chain each get their own first event; after the window, one more", async () => {
    await live();
    const g1 = egressChainStatus(CID)!.generation;
    faults("connect-refused", 3);
    faults("handler-catch", 2);
    await live();
    const g2 = egressChainStatus(CID)!.generation;
    faults("connect-refused", 2);
    expect(mirrored()).toEqual([
      ["connect-refused", `${CID}:${g1}`, "egress-chain-hook-fault:connect-refused"],
      ["handler-catch", `${CID}:${g1}`, "egress-chain-hook-fault:handler-catch"],
      ["connect-refused", `${CID}:${g2}`, "egress-chain-hook-fault:connect-refused"],
    ]);
    await vi.advanceTimersByTimeAsync(5 * 60 * 1000 + 1);
    faults("connect-refused", 1);
    expect(mirrored()).toHaveLength(4);
  });

  it("the count rides on the existing end lines: SOLEUR_EGRESS_CHAIN_DEAD and token-expiry", async () => {
    await live();
    faults("handler-catch", 4);
    world.hook.die(1, null);
    const dead = logged.find((l) => l.msg.startsWith("SOLEUR_EGRESS_CHAIN_DEAD"));
    expect(dead?.obj).toMatchObject({ hook_faults_suppressed: { "handler-catch": 3 } });
    expect(logged.filter((l) => l.obj.op === "chain-ended")).toEqual([]);
  });
});

describe("cleanup emitters send an errno code, never the error (CLO L22)", () => {
  const errno = (code: string) => Object.assign(new Error(`${code}: operation on /srv/workspaces/acme/secret-path failed`), { code });
  const noText = () => {
    for (const [e, o] of vi.mocked(reportSilentFallback).mock.calls) {
      expect(e).toBeNull();
      expect(JSON.stringify(o)).not.toContain("secret-path");
    }
  };

  it("group-kill: null error, extra { pgid, code }", async () => {
    await live();
    const pgid = world.hook.pid;
    const realKill = world.kill.bind(world);
    world.kill = (pid: number, signal: string) => {
      if (pid < 0) throw errno("EPERM");
      realKill(pid, signal);
    };
    disposeEgressChain(CID, "web-off");
    expect(sentryCalls().filter((o) => o.op === "group-kill")).toEqual([
      { feature: "egress-chain", op: "group-kill", message: "egress chain group kill failed", extra: { pgid, code: "EPERM", error_class: "Error" } },
    ]);
    noText();
  });

  it("reap-kill: null error, extra { pid, code }", () => {
    const orphan = join(world.chainRoot, "c".repeat(32));
    const pid = world.addProc({ argv: [EGRESS_INJECTOR_PATH, "-config", join(orphan, CHAIN_FILES.injectorConfig)] });
    mkdirSync(world.chainRoot, { recursive: true });
    world.kill = () => {
      throw errno("ESRCH");
    };
    reapOrphanEgressChains(world.io());
    expect(sentryCalls().filter((o) => o.op === "reap-kill")).toEqual([
      { feature: "egress-chain", op: "reap-kill", message: "egress chain reaper could not kill an orphan", extra: { pid, code: "ESRCH", error_class: "Error" } },
    ]);
    noText();
  });

  // Review fr2 TD F3: the chain directory's removal at release is the one cleanup emitter no row drove.
  it("dir-cleanup: null error, extra exactly { conversationId, code, error_class }", async () => {
    const { dir } = await live();
    fsFault.rmSync = (path) => {
      if (path === dir) throw errno("EACCES");
    };
    disposeEgressChain(CID, "web-off");
    fsFault.rmSync = null;
    expect(sentryCalls().filter((o) => o.op === "dir-cleanup")).toEqual([
      { feature: "egress-chain", op: "dir-cleanup", message: "egress chain directory cleanup failed", extra: { conversationId: CID, code: "EACCES", error_class: "Error" } },
    ]);
    noText();
  });

  it("dispose: null error, extra { conversationId, code }", async () => {
    const io = world.io();
    await settle(spawnEgressChain(input(world), { ...io, clearInterval: () => { throw errno("EINVAL"); } }));
    disposeEgressChain(CID, "web-off");
    expect(sentryCalls().filter((o) => o.op === "dispose")).toEqual([
      { feature: "egress-chain", op: "dispose", message: "egress chain dispose failed", extra: { conversationId: CID, code: "EINVAL", error_class: "Error" } },
    ]);
    noText();
  });

  // Review fix round 1 (TD P3-N5, L22b): a `code` that is not an errno name (here a path) crosses as null.
  it("a code that is not an errno name crosses as null, never as text", async () => {
    await live();
    const pgid = world.hook.pid;
    const realKill = world.kill.bind(world);
    world.kill = (pid: number, signal: string) => {
      if (pid < 0) throw Object.assign(new TypeError("kill failed"), { code: "/srv/workspaces/acme/secret-path" });
      realKill(pid, signal);
    };
    disposeEgressChain(CID, "web-off");
    expect(sentryCalls().filter((o) => o.op === "group-kill")).toEqual([
      { feature: "egress-chain", op: "group-kill", message: "egress chain group kill failed", extra: { pgid, code: null, error_class: "TypeError" } },
    ]);
    noText();
  });

  // Review fix round 1 (TD P3-N5, L22c): a throw out of the per-process loop (here the reap-kill report itself) reaches the
  // reap-scan report, which sends the errno code and class only, with a null error.
  it("reap-scan: null error, extra { code, error_class }", () => {
    const orphan = join(world.chainRoot, "d".repeat(32));
    world.addProc({ argv: [EGRESS_INJECTOR_PATH, "-config", join(orphan, CHAIN_FILES.injectorConfig)] });
    mkdirSync(world.chainRoot, { recursive: true });
    world.kill = () => {
      throw errno("ESRCH");
    };
    vi.mocked(reportSilentFallback).mockImplementationOnce(() => {
      throw errno("EIO");
    });
    reapOrphanEgressChains(world.io());
    expect(sentryCalls().filter((o) => o.op === "reap-scan")).toEqual([
      { feature: "egress-chain", op: "reap-scan", message: "egress chain reaper could not scan /proc", extra: { code: "EIO", error_class: "Error" } },
    ]);
    noText();
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// PR-3c: Socketpair in-flight request cap (CTO T4, S-F4 / CLO L31(c)), per-stage chain-refused fingerprint (CTO T5),
// and Gate B-3 item 13(b) heap/diagnostic flag unit pin (CTO T6, CLO L-3c-5).
// ---------------------------------------------------------------------------------------------------------------------------

describe("socketpair in-flight request cap (CTO T4, S-F4 / CLO L31(c))", () => {
  it("caps concurrent requests at MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64, returns immediate error.res too_many_requests, logs warn once, counts in_flight_cap_hits on end line, and stays live", async () => {
    expect(MAX_CHANNEL_IN_FLIGHT_REQUESTS).toBe(64);
    const resolvers: Array<() => void> = [];
    const readFlag = vi.fn(
      () =>
        new Promise<{ on: true }>((resolve) => {
          resolvers.push(() => resolve({ on: true }));
        }),
    );
    await live(world, { channel: channelDeps({ readFlag }) });
    const gen = egressChainStatus(CID)!.generation;

    // Fill all 64 slots.
    for (let i = 1; i <= MAX_CHANNEL_IN_FLIGHT_REQUESTS; i += 1) {
      world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "readFlag", id: i });
    }
    expect(readFlag).toHaveBeenCalledTimes(MAX_CHANNEL_IN_FLIGHT_REQUESTS);

    // Send 3 excess requests (65, 66, 67): each gets immediate error.res too_many_requests without calling dep.
    for (let i = 65; i <= 67; i += 1) {
      world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "readFlag", id: i });
    }
    expect(readFlag).toHaveBeenCalledTimes(MAX_CHANNEL_IN_FLIGHT_REQUESTS);

    const excessReplies = world.hook.channel.fromDispatcher.filter(
      (m): m is Extract<DispatcherMessage, { type: "error.res" }> => m.type === "error.res" && m.id >= 65,
    );
    expect(excessReplies).toEqual([
      { v: CHANNEL_PROTOCOL_VERSION, type: "error.res", id: 65, code: "too_many_requests" },
      { v: CHANNEL_PROTOCOL_VERSION, type: "error.res", id: 66, code: "too_many_requests" },
      { v: CHANNEL_PROTOCOL_VERSION, type: "error.res", id: 67, code: "too_many_requests" },
    ]);

    // First excess hit logged as warn once; chain remains live.
    const capWarns = logged.filter((l) => l.level === "warn" && l.obj.op === "channel-in-flight-cap");
    expect(capWarns).toEqual([
      {
        level: "warn",
        obj: { feature: "egress-chain", op: "channel-in-flight-cap", session: CID, generation: gen, cap: 64 },
        msg: "egress chain channel in-flight request cap reached",
      },
    ]);
    expect(isEgressChainLive(CID)).toBe(true);

    // Completing 1 slot frees capacity for a 68th request.
    resolvers[0]();
    await Promise.resolve();
    await Promise.resolve();
    world.hook.channel.emitFromHook({ v: CHANNEL_PROTOCOL_VERSION, type: "readFlag", id: 68 });
    expect(readFlag).toHaveBeenCalledTimes(MAX_CHANNEL_IN_FLIGHT_REQUESTS + 1);

    // Disposing logs the 2 subsequent cap hits (66 and 67) on endCounts.in_flight_cap_hits.
    disposeEgressChain(CID, "web-off");
    const end = logged.filter((l) => l.obj.op === "chain-ended");
    expect(end).toEqual([
      {
        level: "warn",
        obj: { feature: "egress-chain", op: "chain-ended", session: CID, generation: gen, cause: "web-off", in_flight_cap_hits: 2 },
        msg: "egress chain ended",
      },
    ]);
  });
});

describe("reportEgressChainRefused per-stage fingerprint (CTO T5)", () => {
  it.each(["b1-refused", "mint-failed", "spawn-failed", "repository-fork-network"] as const)("emits fingerprint ['egress-chain-refused', %s]", (stage) => {
    reportEgressChainRefused(CID, stage);
    expect(refusedEvents().at(-1)).toMatchObject({
      feature: "egress-chain",
      op: "chain-refused",
      tags: { stage },
      fingerprint: ["egress-chain-refused", stage],
      extra: { conversationId: CID },
    });
  });
});

describe("Gate B-3 item 13(b): zero heap/diagnostic flags and NODE_OPTIONS excluded (CTO T6, CLO L-3c-5)", () => {
  it("spawned hook argv carries --core=0 and zero --heapsnapshot-*/--report-*/--diagnostic-report* flags, and HOOK_ENV_KEYS excludes NODE_OPTIONS", async () => {
    const saved = process.env.NODE_OPTIONS;
    process.env.NODE_OPTIONS = "--heapsnapshot-signal=SIGUSR2 --report-on-fatalerror";
    try {
      await live();
    } finally {
      if (saved === undefined) delete process.env.NODE_OPTIONS;
      else process.env.NODE_OPTIONS = saved;
    }
    const s = world.spawns[0];
    expect(s.command).toBe(CHOOM_BIN);
    expect(s.args).toContain("--core=0");
    expect(s.args.filter((a) => /^--(heapsnapshot|report|diagnostic-report)/i.test(a))).toEqual([]);
    expect(HOOK_ENV_KEYS as readonly string[]).not.toContain("NODE_OPTIONS");
    expect(s.options.env.NODE_OPTIONS).toBeUndefined();
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// PR-3d1: Host-wide concurrent chain cap (CTO-1, #13946 item 8a)
// ---------------------------------------------------------------------------------------------------------------------------

describe("host-wide concurrent chain cap (CTO-1, #13946 item 8a)", () => {
  const cid = (n: number) => `00000003-0000-4000-8000-${String(n).padStart(12, "0")}`;
  const CAP = MAX_CONCURRENT_EGRESS_CHAINS;

  it("exports MAX_CONCURRENT_EGRESS_CHAINS = 2 (#14436), admits that many live chains, and refuses the next before makeChainDir/mint with zero extra telemetry keys", async () => {
    expect(MAX_CONCURRENT_EGRESS_CHAINS).toBe(2);
    for (let i = 1; i <= CAP; i += 1) {
      await live(world, { conversationId: cid(i) });
    }
    const mintCallsBefore = world.mint.mock.calls.length;
    const dirsBefore = dirsUnder(world);
    const spawnCallsBefore = world.spawns.length;
    const statfsType = vi.fn(() => world.statfsType);
    logged.length = 0;
    vi.mocked(reportSilentFallback).mockClear();

    const refusedOutcome = await settle(spawnEgressChain(input(world, { conversationId: cid(5) }), { ...world.io(), statfsType }));
    expect(refusedOutcome).toEqual({ ok: false, stage: "spawn-failed" });
    expect(statfsType).not.toHaveBeenCalled();
    expect(world.mint.mock.calls.length).toBe(mintCallsBefore);
    expect(dirsUnder(world)).toEqual(dirsBefore);
    expect(world.spawns.length).toBe(spawnCallsBefore);
    expect(egressChainStatus(cid(5))).toEqual({ generation: expect.any(Number), state: "ended", cause: "refused", stage: "spawn-failed", chainCap: true });

    // Strict closed key set on spawn-step-failed (no cap / active_chains leakage)
    const stepWarns = logged.filter((l) => l.level === "warn" && l.obj.op === "spawn-step-failed");
    expect(stepWarns).toHaveLength(1);
    expect(Object.keys(stepWarns[0].obj).sort()).toEqual(["feature", "op", "session", "step"]);
    expect(stepWarns[0].obj).toEqual({ feature: "egress-chain", op: "spawn-step-failed", session: cid(5), step: "chain-cap" });

    // Strict closed key set on chain-refused (no new Sentry fields; DPIA r3 invariant)
    const refused = refusedEvents();
    expect(refused).toHaveLength(1);
    expect(Object.keys(refused[0]).sort()).toEqual(["extra", "feature", "fingerprint", "message", "op", "tags"]);
    expect(refused[0]).toEqual({
      feature: "egress-chain",
      op: "chain-refused",
      message: "egress chain refused",
      tags: { stage: "spawn-failed" },
      fingerprint: ["egress-chain-refused", "spawn-failed"],
      extra: { conversationId: cid(5) },
    });
  });

  it("ignores ended and disposing tombstones when counting active chains", async () => {
    // 4 ended tombstones (2 disposed, 2 refused) must not block new chains.
    await live(world, { conversationId: cid(1) });
    await live(world, { conversationId: cid(2) });
    disposeEgressChain(cid(1), "web-off");
    disposeEgressChain(cid(2), "token-expiry");
    refuseEgressChain(cid(3), "scope-empty");
    refuseEgressChain(cid(4), "b1-refused", { workspaceId: "ws-1", condition: "store-absent" });

    for (let i = 5; i < 5 + CAP; i += 1) {
      await live(world, { conversationId: cid(i) });
    }
    expect(isEgressChainLive(cid(4 + CAP))).toBe(true);

    // While cid(5) is mid-dispose (state === "disposing"), one slot is free, so cid(9) is admitted.
    // Capture observations inside world.kill (disposeEgressChain catches throws) and assert outside.
    let stateAtKill: string | undefined;
    let reentrantState: string | undefined;
    let reentrantPromise: ReturnType<typeof spawnEgressChain> | null = null;
    const realKill = world.kill.bind(world);
    let triggered = false;
    world.kill = (pid: number, signal: string) => {
      realKill(pid, signal);
      if (!triggered) {
        triggered = true;
        stateAtKill = egressChainStatus(cid(5))?.state;
        reentrantPromise = spawnEgressChain(input(world, { conversationId: cid(9) }), world.io());
        reentrantState = egressChainStatus(cid(9))?.state;
      }
    };
    disposeEgressChain(cid(5), "web-off");
    expect(triggered).toBe(true);
    expect(stateAtKill).toBe("disposing");
    expect(reentrantState).toBe("starting");
    expect(reentrantPromise).not.toBeNull();
    const reentrantOutcome = await settle(reentrantPromise!);
    expect(reentrantOutcome).toMatchObject({ ok: true });
    expect(isEgressChainLive(cid(9))).toBe(true);
  });

  it("allows same-conversation re-spawn to supersede its own slot while at the cap", async () => {
    for (let i = 1; i <= CAP; i += 1) {
      await live(world, { conversationId: cid(i) });
    }
    const priorGen = egressChainStatus(cid(2))!.generation;
    const resp = await settle(spawnEgressChain(input(world, { conversationId: cid(2) }), world.io()));
    expect(resp).toMatchObject({ ok: true });
    expect(egressChainStatus(cid(2))!.generation).toBeGreaterThan(priorGen);
    expect(isEgressChainLive(cid(2))).toBe(true);
  });

  it("admits at most the cap under a concurrent Promise.all burst of two more distinct conversations", async () => {
    const outcomes = await settle(
      Promise.all(Array.from({ length: CAP + 2 }, (_, i) => i + 1).map((i) => spawnEgressChain(input(world, { conversationId: cid(i) }), world.io()))),
    );
    const okCount = outcomes.filter((o) => o.ok).length;
    const refused = outcomes.filter((o) => !o.ok);
    expect(okCount).toBe(CAP);
    expect(refused).toEqual([
      { ok: false, stage: "spawn-failed" },
      { ok: false, stage: "spawn-failed" },
    ]);
    expect(world.mint).toHaveBeenCalledTimes(CAP);
    expect(logged.filter((l) => l.obj.op === "spawn-step-failed" && l.obj.step === "chain-cap")).toHaveLength(2);
  });

  it("recovers on next cold dispatch once a slot frees, and honors ioOverrides.maxConcurrentChains", async () => {
    // One more than the default, so the default cannot satisfy this case.
    const customIo = () => ({ ...world.io(), maxConcurrentChains: CAP + 1 });
    for (const n of [1, 2, 4]) await expect(settle(spawnEgressChain(input(world, { conversationId: cid(n) }), customIo()))).resolves.toMatchObject({ ok: true });

    // The next conversation is refused while the overridden cap is full.
    await expect(settle(spawnEgressChain(input(world, { conversationId: cid(3) }), customIo()))).resolves.toEqual({
      ok: false,
      stage: "spawn-failed",
    });

    // Dispose 1 slot -> previously refused conversation succeeds on next cold dispatch.
    disposeEgressChain(cid(1), "session-end");
    await expect(settle(spawnEgressChain(input(world, { conversationId: cid(3) }), customIo()))).resolves.toMatchObject({ ok: true });
    expect(isEgressChainLive(cid(3))).toBe(true);
  });

  it("handles undefined maxConcurrentChains by falling back to the constant, and fails closed on NaN or Infinity", async () => {
    for (const badCap of [Number.NaN, Number.POSITIVE_INFINITY]) {
      const out = await settle(spawnEgressChain(input(world, { conversationId: cid(99) }), { ...world.io(), maxConcurrentChains: badCap }));
      expect(out).toEqual({ ok: false, stage: "spawn-failed" });
    }
    for (let i = 1; i <= CAP; i += 1) {
      await live(world, { conversationId: cid(i) });
    }
    const overCap = await settle(
      spawnEgressChain(input(world, { conversationId: cid(5) }), { ...world.io(), maxConcurrentChains: undefined }),
    );
    expect(overCap).toEqual({ ok: false, stage: "spawn-failed" });
  });
});
