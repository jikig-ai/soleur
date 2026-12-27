import "./no-network.ts";

import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { request as httpRequest } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";

import {
  createCanonicalHmacHeader,
  verifyCanonicalHmacResponse,
  type SignedRequestRef,
} from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { UTF8_ENCODER } from "../../factory-orchestrator/contract/bytes.ts";
import { RUNNER_PATHS, purgeOpKey, type RunnerRoute } from "../../factory-orchestrator/contract/runner-wire.ts";
import type { CallbackRequest, CallbackTransport, Sleep } from "../src/callbacks.ts";
import type { RunnerSecrets, RunnerSettings } from "../src/config.ts";
import type { StageEngine, StageEngineInput, StageEngineResult } from "../src/engine/stage-engine.ts";
import { createLogger, type LogFn } from "../src/log.ts";
import { Runner, type RunnerOptions } from "../src/server.ts";
import type { Clock } from "../src/stage-runner.ts";
import { sentinelPath } from "../src/state-mount.ts";
import type { NewOpsRow, OpsRow, RunnerStore } from "../src/store.ts";

/** Synthesized 48-byte secrets (cq-test-fixtures-synthesized-only). */
export const DISPATCH_SECRET = "synthetic-runner-dispatch-secret-000000000000000";
export const CALLBACK_SECRET = "synthetic-runner-callback-secret-000000000000000";
export const SECRETS: RunnerSecrets = { dispatchSecret: DISPATCH_SECRET, callbackSecret: CALLBACK_SECRET };
export const WORKER_ORIGIN = "https://soleur-factory-orchestrator-staging.soleur.workers.dev";

/** Synthetic tenant ids (`tenant-staging-*`). */
export const TENANT = "tenant-staging-alpha";
export const TENANT_B = "tenant-staging-bravo";
export const NON_SYNTHETIC_TENANT = "tenant-prod-charlie";

/** Test epoch (2026-12-18T12:00:00Z). */
export const T0 = 1_797_595_200_000;

/** A fake clock whose timers fire only on {@link FakeClock.advance}. */
export class FakeClock implements Clock {
  private current: number;
  private seq = 0;
  private readonly timers = new Map<number, { at: number; fn: () => void }>();

  constructor(start = T0) {
    this.current = start;
  }

  now(): number {
    return this.current;
  }

  setTimeout(fn: () => void, ms: number): () => void {
    const id = ++this.seq;
    this.timers.set(id, { at: this.current + Math.max(0, ms), fn });
    return () => {
      this.timers.delete(id);
    };
  }

  /** Number of armed timers. */
  get armed(): number {
    return this.timers.size;
  }

  /** Moves time forward, firing due timers in order. */
  advance(ms: number): void {
    const target = this.current + ms;
    for (;;) {
      let nextId: number | null = null;
      let nextAt = Number.POSITIVE_INFINITY;
      for (const [id, t] of this.timers) {
        if (t.at <= target && t.at < nextAt) {
          nextAt = t.at;
          nextId = id;
        }
      }
      if (nextId === null) break;
      const timer = this.timers.get(nextId);
      this.timers.delete(nextId);
      this.current = Math.max(this.current, nextAt);
      timer?.fn();
    }
    this.current = target;
  }

  set(ms: number): void {
    this.current = ms;
  }
}

/** A sleep that advances the fake clock by `ms` at once (simulated time), honouring abort. */
export function autoSleep(clock: FakeClock): Sleep & { readonly calls: number[] } {
  const calls: number[] = [];
  const fn = async (ms: number, signal: AbortSignal): Promise<void> => {
    calls.push(ms);
    if (signal.aborted) throw new DOMException("aborted", "AbortError");
    await Promise.resolve();
    clock.advance(ms);
    if (signal.aborted) throw new DOMException("aborted", "AbortError");
  };
  return Object.assign(fn, { calls });
}

/** A sleep that waits until released or aborted. */
export function manualSleep(): Sleep & { readonly waiting: Array<{ ms: number; release: () => void }> } {
  const waiting: Array<{ ms: number; release: () => void }> = [];
  const fn = (ms: number, signal: AbortSignal): Promise<void> =>
    new Promise<void>((resolve, reject) => {
      const onAbort = (): void => reject(new DOMException("aborted", "AbortError"));
      if (signal.aborted) {
        onAbort();
        return;
      }
      signal.addEventListener("abort", onAbort, { once: true });
      waiting.push({ ms, release: resolve });
    });
  return Object.assign(fn, { waiting });
}

/**
 * The plan's `BlockingStageEngine`: each run waits until the test releases or fails it, and
 * rejects with an `AbortError` as soon as its signal aborts.
 */
export class BlockingStageEngine implements StageEngine {
  readonly name = "blocking";
  readonly started: StageEngineInput[] = [];
  readonly aborted: string[] = [];
  private readonly waiters = new Map<string, { resolve: (r: StageEngineResult) => void; reject: (e: unknown) => void }>();

  run(input: StageEngineInput): Promise<StageEngineResult> {
    this.started.push(input);
    return new Promise<StageEngineResult>((resolve, reject) => {
      const onAbort = (): void => {
        this.aborted.push(input.opKey);
        this.waiters.delete(input.opKey);
        reject(new DOMException("stage aborted", "AbortError"));
      };
      if (input.signal.aborted) {
        onAbort();
        return;
      }
      input.signal.addEventListener("abort", onAbort, { once: true });
      this.waiters.set(input.opKey, {
        resolve: (r) => {
          input.signal.removeEventListener("abort", onAbort);
          resolve(r);
        },
        reject: (e) => {
          input.signal.removeEventListener("abort", onAbort);
          reject(e);
        },
      });
    });
  }

  isRunning(opKey: string): boolean {
    return this.waiters.has(opKey);
  }

  release(opKey: string, headSha = "a".repeat(40)): void {
    const w = this.waiters.get(opKey);
    if (w === undefined) throw new Error(`BlockingStageEngine: ${opKey} is not running`);
    this.waiters.delete(opKey);
    w.resolve({ headSha });
  }

  fail(opKey: string): void {
    const w = this.waiters.get(opKey);
    if (w === undefined) throw new Error(`BlockingStageEngine: ${opKey} is not running`);
    this.waiters.delete(opKey);
    w.reject(new Error("synthetic stage failure"));
  }
}

/** A recorded callback send. */
export interface RecordedCallback {
  readonly url: string;
  readonly headers: Readonly<Record<string, string>>;
  readonly bodyText: string;
  readonly body: Record<string, unknown>;
}

/** A fake callback transport answering from a script (default 202). */
export class FakeTransport {
  readonly sent: RecordedCallback[] = [];
  private readonly script: Array<number | "error"> = [];
  defaultAnswer: number | "error" = 202;

  answers(...a: Array<number | "error">): this {
    this.script.push(...a);
    return this;
  }

  readonly transport: CallbackTransport = async (req: CallbackRequest) => {
    const bodyText = new TextDecoder().decode(req.body);
    const parsed: unknown = JSON.parse(bodyText);
    const body: Record<string, unknown> = typeof parsed === "object" && parsed !== null ? { ...parsed } : {};
    this.sent.push({ url: req.url, headers: req.headers, bodyText, body });
    const next = this.script.length > 0 ? this.script.shift() : this.defaultAnswer;
    if (next === "error" || next === undefined) throw new Error("synthetic transport error");
    return { status: next };
  };
}

export interface HangingTransport {
  readonly transport: CallbackTransport;
  /** Every send so far, in order. */
  readonly sends: ReadonlyArray<{ readonly opKey: string; readonly answer: (status: number) => void }>;
  /** Sends in flight now, and the most there have been. */
  readonly active: () => number;
  readonly peak: () => number;
}

/** A transport whose sends hang until answered; an aborted one rejects, as `node:https` does. */
export function hangingTransport(): HangingTransport {
  const sends: Array<{ readonly opKey: string; readonly answer: (status: number) => void }> = [];
  let active = 0;
  let peak = 0;
  const transport: CallbackTransport = (req) =>
    new Promise((resolve, reject) => {
      active += 1;
      peak = Math.max(peak, active);
      const onAbort = (): void => {
        active -= 1;
        reject(new DOMException("aborted", "AbortError"));
      };
      req.signal.addEventListener("abort", onAbort, { once: true });
      sends.push({
        opKey: req.headers["soleur-op-key"] ?? "",
        answer: (status) => {
          req.signal.removeEventListener("abort", onAbort);
          active -= 1;
          resolve({ status });
        },
      });
    });
  return { transport, sends, active: () => active, peak: () => peak };
}

/** Stores the completed row `run-<n>` with a pending callback and, by default, its own tenant hash. */
export function seedCompletedRow(store: RunnerStore, n: number, nowMs: number, overrides: Partial<NewOpsRow> = {}): OpsRow {
  const row: NewOpsRow = {
    opKey: `run-${n}:implement`,
    executionEpoch: 1,
    stageAttempt: 1,
    runId: `run-${n}`,
    stage: "implement",
    projectIdHash: "e".repeat(64),
    tenantIdHash: n.toString(16).padStart(64, "0"),
    deadlineMs: nowMs + 3_600_000,
    createdMs: nowMs,
    ...overrides,
  };
  store.transaction(() => store.insertRunning(row));
  store.completeIfRunning(row, { outcome: "succeeded", headSha: "a".repeat(40) }, nowMs);
  return store.getOps(row)!;
}

/** A capturing strict logger. */
export function captureLogs(): { readonly lines: string[]; readonly entries: () => Array<Record<string, string>>; readonly log: LogFn } {
  const lines: string[] = [];
  const log = createLogger({ sink: (l) => lines.push(l), strict: true });
  return {
    lines,
    log,
    entries: () => lines.map((l) => JSON.parse(l) as Record<string, string>),
  };
}

/** A temp state dir with the mount sentinel, a workspace root and a cleanup. */
export function makeDirs(options: { readonly sentinel?: boolean } = {}): {
  readonly root: string;
  readonly stateDir: string;
  readonly workspaceRoot: string;
  readonly cleanup: () => void;
} {
  const root = mkdtempSync(join(tmpdir(), "factory-runner-test-"));
  const stateDir = join(root, "state");
  const workspaceRoot = join(root, "workspaces");
  mkdirSync(stateDir, { recursive: true });
  mkdirSync(workspaceRoot, { recursive: true });
  if (options.sentinel !== false) writeFileSync(sentinelPath(stateDir), "factory-runner-luks\n");
  return { root, stateDir, workspaceRoot, cleanup: () => rmSync(root, { recursive: true, force: true }) };
}

/** Settings for a test runner on 127.0.0.1:0. */
export function testSettings(dirs: { readonly stateDir: string; readonly workspaceRoot: string; readonly root: string }): RunnerSettings {
  return {
    listenHost: "127.0.0.1",
    port: 0,
    workerOrigin: WORKER_ORIGIN,
    stateDir: dirs.stateDir,
    workspaceRoot: dirs.workspaceRoot,
    secretsFile: join(dirs.root, "secrets"),
  };
}

let nonceSeq = 0;
let callbackNonceSeq = 0;
/** A unique synthetic nonce (36 characters, like the Worker's UUID). */
export function freshNonce(prefix = "nonce"): string {
  nonceSeq += 1;
  return `${prefix}-${String(nonceSeq).padStart(8, "0")}-synthetic-000000000000`.slice(0, 36).padEnd(36, "0");
}

/** An HTTP answer read in full. */
export interface HttpAnswer {
  readonly status: number;
  readonly headers: Readonly<Record<string, string | string[] | undefined>>;
  readonly bodyBytes: Uint8Array;
  readonly bodyText: string;
  readonly json: Record<string, unknown>;
}

/** A raw loopback HTTP request (fetch is guarded). */
export function rawRequest(
  port: number,
  options: { readonly method: string; readonly path: string; readonly headers?: Record<string, string>; readonly body?: Uint8Array | string },
): Promise<HttpAnswer> {
  return new Promise((resolve, reject) => {
    const req = httpRequest({ host: "127.0.0.1", port, method: options.method, path: options.path, headers: options.headers ?? {} }, (res) => {
      const chunks: Buffer[] = [];
      res.on("data", (c: Buffer) => chunks.push(c));
      res.on("end", () => {
        const bodyBytes = new Uint8Array(Buffer.concat(chunks));
        const bodyText = new TextDecoder().decode(bodyBytes);
        let json: Record<string, unknown> = {};
        try {
          const parsed: unknown = JSON.parse(bodyText);
          if (typeof parsed === "object" && parsed !== null) json = { ...parsed };
        } catch {
          json = {};
        }
        resolve({ status: res.statusCode ?? 0, headers: res.headers, bodyBytes, bodyText, json });
      });
      res.on("error", reject);
    });
    req.on("error", reject);
    if (options.body !== undefined) req.write(options.body);
    req.end();
  });
}

/** A signed request description. */
export interface SignedCall {
  readonly route: RunnerRoute;
  readonly body: Record<string, unknown> | string;
  readonly nowMs: number;
  readonly nonce?: string;
  readonly opKey?: string;
  readonly executionEpoch?: string;
  readonly secret?: string;
  /** Omit the soleur-op-key / epoch headers (purge derives them). */
  readonly omitBindingHeaders?: boolean;
  readonly headers?: Record<string, string>;
}

/** A signed request plus the reference its signed response must bind to. */
export interface SignedResult {
  readonly answer: HttpAnswer;
  readonly ref: SignedRequestRef;
  readonly nonce: string;
}

function defaultsFor(call: SignedCall): { opKey: string; executionEpoch: string } {
  const body = typeof call.body === "string" ? {} : call.body;
  if (call.route === "purge") {
    const hash = typeof body["tenantIdHash"] === "string" ? body["tenantIdHash"] : "0".repeat(64);
    return { opKey: call.opKey ?? purgeOpKey(hash), executionEpoch: call.executionEpoch ?? "0" };
  }
  return {
    opKey: call.opKey ?? String(body["opKey"] ?? ""),
    executionEpoch: call.executionEpoch ?? String(body["executionEpoch"] ?? ""),
  };
}

/** Sends a Worker-shaped signed request to the runner. */
export async function signedPost(port: number, call: SignedCall): Promise<SignedResult> {
  const bodyText = typeof call.body === "string" ? call.body : JSON.stringify(call.body);
  const bodyBytes = UTF8_ENCODER.encode(bodyText);
  const nonce = call.nonce ?? freshNonce();
  const { opKey, executionEpoch } = defaultsFor(call);
  const timestampSec = String(Math.floor(call.nowMs / 1000));
  const path = RUNNER_PATHS[call.route];
  const signature = await createCanonicalHmacHeader({
    secret: call.secret ?? DISPATCH_SECRET,
    direction: "worker-to-runner",
    method: "POST",
    path,
    timestampSec,
    nonce,
    opKey,
    executionEpoch,
    bodyBytes,
  });
  const headers: Record<string, string> = {
    "content-type": "application/json",
    "x-soleur-timestamp": timestampSec,
    "x-soleur-nonce": nonce,
    "x-soleur-signature": signature,
    ...(call.omitBindingHeaders === true ? {} : { "soleur-op-key": opKey, "x-soleur-execution-epoch": executionEpoch }),
    ...(call.headers ?? {}),
  };
  const answer = await rawRequest(port, { method: "POST", path, headers, body: bodyBytes });
  return { answer, nonce, ref: { method: "POST", path, nonce, opKey, executionEpoch } };
}

/** Verifies a signed runner response the way the Worker does. */
export async function verifySigned(result: SignedResult, nowMs: number, secret = DISPATCH_SECRET): Promise<boolean> {
  const sig = result.answer.headers["x-soleur-signature"];
  const ts = result.answer.headers["x-soleur-timestamp"];
  const verdict = await verifyCanonicalHmacResponse({
    secret,
    request: result.ref,
    status: result.answer.status,
    timestampSec: typeof ts === "string" ? ts : null,
    signatureHex: typeof sig === "string" ? sig : null,
    bodyBytes: result.answer.bodyBytes,
    nowMs,
  });
  return verdict.ok;
}

/** Whether a response carries no signature headers at all. */
export function isUnsigned(answer: HttpAnswer): boolean {
  return answer.headers["x-soleur-signature"] === undefined && answer.headers["x-soleur-timestamp"] === undefined;
}

/** A dispatch envelope with overrides. */
export function envelope(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  const runId = typeof overrides["runId"] === "string" ? overrides["runId"] : "run-a";
  const stage = typeof overrides["stage"] === "string" ? overrides["stage"] : "implement";
  return {
    runId,
    tenantId: TENANT,
    projectId: "project-a",
    repoId: "repo-a",
    stage,
    stageAttempt: 1,
    executionEpoch: 1,
    opKey: `${runId}:${stage}`,
    timeoutMs: 600_000,
    ...overrides,
  };
}

/** Polls `cond` on real time until it holds or the bound passes. */
export async function waitFor(cond: () => boolean, label = "condition", boundMs = 3_000): Promise<void> {
  const start = Date.now();
  while (!cond()) {
    if (Date.now() - start > boundMs) throw new Error(`waitFor timed out: ${label}`);
    await new Promise((r) => setTimeout(r, 5));
  }
}

/** Lets pending microtasks and immediate I/O callbacks run. */
export async function flush(times = 5): Promise<void> {
  for (let i = 0; i < times; i += 1) await new Promise((r) => setImmediate(r));
}

/** A started test runner. */
export interface TestRunner {
  readonly runner: Runner;
  readonly port: number;
  readonly clock: FakeClock;
  readonly engine: StageEngine;
  readonly transport: FakeTransport;
  readonly logs: ReturnType<typeof captureLogs>;
  readonly dirs: ReturnType<typeof makeDirs>;
  readonly sleep: Sleep;
  /** Signed POST at the current fake time. */
  post(call: Omit<SignedCall, "nowMs"> & { readonly nowMs?: number }): Promise<SignedResult>;
  stop(): Promise<void>;
}

/**
 * Starts a runner on 127.0.0.1:0 with a fake clock, a capturing strict logger, a fake transport
 * and (by default) the {@link BlockingStageEngine}. Unless `fresh` is set, the clock is moved
 * past the 300 s fresh-store window after the store is created.
 */
export async function startTestRunner(
  options: {
    readonly engine?: StageEngine;
    readonly fresh?: boolean;
    readonly dirs?: ReturnType<typeof makeDirs>;
    readonly clock?: FakeClock;
    readonly transport?: FakeTransport;
    readonly sleep?: Sleep;
    readonly secrets?: RunnerSecrets | null;
    readonly extra?: Partial<RunnerOptions>;
    readonly logs?: ReturnType<typeof captureLogs>;
  } = {},
): Promise<TestRunner> {
  const dirs = options.dirs ?? makeDirs();
  const clock = options.clock ?? new FakeClock();
  const transport = options.transport ?? new FakeTransport();
  const logs = options.logs ?? captureLogs();
  const engine = options.engine ?? new BlockingStageEngine();
  const sleep = options.sleep ?? autoSleep(clock);
  const runner = new Runner({
    settings: testSettings(dirs),
    secrets: options.secrets === undefined ? SECRETS : options.secrets,
    log: logs.log,
    clock,
    engine,
    transport: transport.transport,
    sleep,
    random: () => 0.5,
    newNonce: () => {
      callbackNonceSeq += 1;
      return `cb-nonce-${String(callbackNonceSeq).padStart(8, "0")}-synthetic-0000000`;
    },
    sweepIntervalMs: null,
    ...(options.extra ?? {}),
  });
  const { port } = await runner.start();
  if (options.fresh !== true) clock.advance(400_000);
  return {
    runner,
    port,
    clock,
    engine,
    transport,
    logs,
    dirs,
    sleep,
    post: (call) => signedPost(port, { ...call, nowMs: call.nowMs ?? clock.now() }),
    stop: async () => {
      await runner.shutdown();
      if (options.dirs === undefined) dirs.cleanup();
    },
  };
}
