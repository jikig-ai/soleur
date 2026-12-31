import "./no-network.ts";

// Worker <-> runner integration (ADR-352 P1, P2, P3, P5; plan "Test Scenarios", integration
// row). A real in-process runner on 127.0.0.1 (ephemeral port, temp state dir with the mount
// sentinel, synthesized 48-byte secrets) is driven by the REAL Worker code paths:
//
// - dispatch: `FactoryRunWorkflow` -> `dispatchWithRetries` -> `dispatchStageOverTunnel`, and
//   `dispatchStageOverTunnel` directly with `allowLoopbackHttpForTest`;
// - reconcile: `createRunnerTunnelBridge(...).reconciler.reconcileByOpKey`;
// - purge: `RunnerPurgeWorkflow` over `createRunnerPurgeClient`;
// - callbacks: the runner's `CallbackTransport` seam hands each signed callback, as a `Request`,
//   to the Worker's own `/v1/callbacks/stage` handler (`createWorkerFetchHandler`).
//
// Worker -> runner legs use the Worker's `TunnelFetcher` seam with a loopback fetcher that plays
// cloudflared: it forwards the request path, headers and body to the runner's plain-HTTP
// listener on 127.0.0.1 over node:http (`globalThis.fetch` stays guarded). No real network.

import { afterEach, describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { request as httpRequest } from "node:http";

import { tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { WIRE_HEADERS } from "../../factory-orchestrator/contract/runner-wire.ts";
import type { RunState, RunStateRepository, TelemetryEvent, TelemetrySink } from "../../factory-orchestrator/worker/src/contracts.ts";
import { createWorkerFetchHandler } from "../../factory-orchestrator/worker/src/index.ts";
import { RunnerPurgeWorkflow } from "../../factory-orchestrator/worker/src/runner-purge-workflow.ts";
import {
  createRunnerPurgeClient,
  createRunnerTunnelBridge,
  type RunnerCredentials,
} from "../../factory-orchestrator/worker/src/runner-tunnel-bridge.ts";
import {
  CloudflareOrchestratorFactory,
  FactoryRunWorkflow,
  dispatchStageOverTunnel,
  type DispatchOutcome,
  type FactoryRunParams,
  type TunnelFetcher,
  type WorkflowBindingPort,
  type WorkflowInstancePort,
  type WorkflowStepPort,
} from "../../factory-orchestrator/worker/src/workflow.ts";
import type { CallbackTransport } from "../src/callbacks.ts";
import { SyntheticEngine } from "../src/engine/synthetic.ts";
import {
  BlockingStageEngine,
  CALLBACK_SECRET,
  DISPATCH_SECRET,
  FakeClock,
  TENANT,
  TENANT_B,
  WORKER_ORIGIN,
  makeDirs,
  startTestRunner,
  waitFor,
  type TestRunner,
} from "./helpers.ts";

/** The tunnel hostname the Worker addresses; the loopback fetcher stands in for cloudflared. */
const TUNNEL_ORIGIN = "https://factory-runner-staging.soleur.ai";

/** Synthesized Worker-side credentials (cq-test-fixtures-synthesized-only). */
const CREDENTIALS: RunnerCredentials = {
  accessClientId: ["synthetic", "integration-access-id", "0001"].join("-"),
  accessClientSecret: ["synthetic", "integration-access-value", "0002", "x".repeat(16)].join("-"),
  hmacSecret: DISPATCH_SECRET,
};
const MAIN_GUARD_SECRET = ["synthetic", "integration-main-guard", "0003", "y".repeat(16)].join("-");

const STAGE_TIMEOUT_MS = 600_000;

// ---------------------------------------------------------------------------------------------
// Independent oracle for the synthetic engine's commit id (plain git object hashing, P1).
// ---------------------------------------------------------------------------------------------

function gitObjectId(type: "blob" | "tree" | "commit", body: Buffer): Buffer {
  return createHash("sha1").update(Buffer.concat([Buffer.from(`${type} ${body.byteLength}\0`, "latin1"), body])).digest();
}

/** The commit id the synthetic engine must produce for `opKey`, computed without runner code. */
function expectedSyntheticHeadSha(opKey: string): string {
  const blob = gitObjectId("blob", Buffer.from(`${opKey}\n`, "utf8"));
  const tree = gitObjectId("tree", Buffer.concat([Buffer.from("100644 README.synthetic\0", "latin1"), blob]));
  const ident = "Soleur Synthetic <synthetic@invalid> 0 +0000";
  const commit = `tree ${tree.toString("hex")}\nauthor ${ident}\ncommitter ${ident}\n\nsynthetic stage commit\n`;
  return gitObjectId("commit", Buffer.from(commit, "utf8")).toString("hex");
}

// ---------------------------------------------------------------------------------------------
// Loopback tunnel fetcher (the Worker's TunnelFetcher seam).
// ---------------------------------------------------------------------------------------------

/** One Worker -> runner exchange as it crossed the wire. */
interface Exchange {
  readonly path: string;
  readonly nonce: string;
  readonly status: number;
  readonly signed: boolean;
  readonly bodyText: string;
  readonly json: Record<string, unknown>;
}

interface LoopbackFetcher extends TunnelFetcher {
  readonly exchanges: Exchange[];
  /** Rewrites the runner's response body bytes before the Worker reads them (P2 tamper). */
  tamper: ((bytes: Uint8Array) => Uint8Array) | null;
  /** Drops the response signature headers before the Worker reads them (P2 strip). */
  stripSignature: boolean;
}

function headerRecord(init: RequestInit | undefined): Record<string, string> {
  const out: Record<string, string> = {};
  new Headers(init?.headers).forEach((value, key) => {
    out[key] = value;
  });
  return out;
}

/**
 * Forwards to the runner listening on 127.0.0.1:`port()`, preserving path, headers and body
 * (cloudflared terminates TLS at the edge and hands plain HTTP to the runner's loopback port).
 */
function loopbackFetcher(port: () => number): LoopbackFetcher {
  const exchanges: Exchange[] = [];
  const self: LoopbackFetcher = {
    exchanges,
    tamper: null,
    stripSignature: false,
    async fetch(input: Request | string, init?: RequestInit): Promise<Response> {
      const url = new URL(typeof input === "string" ? input : input.url);
      if (url.origin !== TUNNEL_ORIGIN && url.origin !== `http://127.0.0.1:${port()}`) {
        throw new Error(`loopback fetcher: unexpected origin ${url.origin}`);
      }
      const headers = headerRecord(init);
      const body = typeof init?.body === "string" ? init.body : "";
      const answer = await new Promise<{ status: number; headers: Record<string, string>; bytes: Uint8Array }>((resolve, reject) => {
        const req = httpRequest(
          { host: "127.0.0.1", port: port(), method: init?.method ?? "GET", path: url.pathname, headers },
          (res) => {
            const chunks: Buffer[] = [];
            res.on("data", (c: Buffer) => chunks.push(c));
            res.on("end", () => {
              const out: Record<string, string> = {};
              for (const [k, v] of Object.entries(res.headers)) {
                if (typeof v === "string" && k !== "content-length" && k !== "connection" && k !== "transfer-encoding") out[k] = v;
              }
              resolve({ status: res.statusCode ?? 0, headers: out, bytes: new Uint8Array(Buffer.concat(chunks)) });
            });
            res.on("error", reject);
          },
        );
        req.on("error", reject);
        req.end(body);
      });
      const bodyText = new TextDecoder().decode(answer.bytes);
      let json: Record<string, unknown> = {};
      try {
        const parsed: unknown = JSON.parse(bodyText);
        if (typeof parsed === "object" && parsed !== null && !Array.isArray(parsed)) json = { ...parsed };
      } catch {
        json = {};
      }
      exchanges.push({
        path: url.pathname,
        nonce: headers[WIRE_HEADERS.nonce] ?? "",
        status: answer.status,
        signed: answer.headers[WIRE_HEADERS.signature] !== undefined && answer.headers[WIRE_HEADERS.timestamp] !== undefined,
        bodyText,
        json,
      });
      const bytes = self.tamper !== null ? self.tamper(answer.bytes) : answer.bytes;
      const outHeaders = { ...answer.headers };
      if (self.stripSignature) {
        delete outHeaders[WIRE_HEADERS.signature];
        delete outHeaders[WIRE_HEADERS.timestamp];
      }
      return new Response(bytes, { status: answer.status, headers: outHeaders });
    },
  };
  return self;
}

// ---------------------------------------------------------------------------------------------
// Minimal Worker-side ports (run repo, Workflows binding, telemetry).
// ---------------------------------------------------------------------------------------------

class MemRunRepo implements RunStateRepository {
  private readonly runs = new Map<string, RunState>();

  async getRun(runId: string): Promise<RunState | null> {
    return this.runs.get(runId) ?? null;
  }

  async createRun(state: RunState): Promise<void> {
    this.runs.set(state.runId, state);
  }

  async transitionRun(
    runId: string,
    expectedVersion: number,
    patch: Partial<Omit<RunState, "runId" | "tenantId" | "projectId" | "repoId" | "version">>,
  ): Promise<{ readonly ok: true; readonly state: RunState } | { readonly ok: false; readonly reason: string }> {
    const current = this.runs.get(runId);
    if (current === undefined) return { ok: false, reason: "run_not_found" };
    if (current.version !== expectedVersion) return { ok: false, reason: "version_conflict" };
    const next: RunState = { ...current, ...patch, version: current.version + 1 };
    this.runs.set(runId, next);
    return { ok: true, state: next };
  }
}

class MemTelemetry implements TelemetrySink {
  readonly events: TelemetryEvent[] = [];

  emit(event: TelemetryEvent): void {
    this.events.push(event);
  }
}

type WaitResult = { readonly payload: unknown; readonly timestamp: Date; readonly type: string };

/** A Workflows binding with early-event buffering and memoized steps (no sleeps). */
class MemWorkflows implements WorkflowBindingPort {
  private readonly ids = new Set<string>();
  private readonly buffered = new Map<string, WaitResult[]>();
  private readonly waiters = new Map<string, Array<{ readonly type: string; readonly resolve: (r: WaitResult) => void }>>();

  async create(options: { readonly id: string; readonly params: unknown; readonly jurisdiction?: string }): Promise<WorkflowInstancePort> {
    if (options.jurisdiction !== "eu") throw new Error("MemWorkflows: jurisdiction must be eu");
    this.ids.add(options.id);
    return this.instance(options.id);
  }

  async get(id: string): Promise<WorkflowInstancePort> {
    if (!this.ids.has(id)) throw new Error(`Workflow instance not found: ${id}`);
    return this.instance(id);
  }

  private instance(id: string): WorkflowInstancePort {
    return {
      id,
      sendEvent: async (event) => {
        const item: WaitResult = { payload: structuredClone(event.payload), timestamp: new Date(0), type: event.type };
        const list = this.waiters.get(id) ?? [];
        const idx = list.findIndex((w) => w.type === event.type);
        if (idx !== -1) {
          const [waiter] = list.splice(idx, 1);
          waiter?.resolve(item);
          return;
        }
        this.buffered.set(id, [...(this.buffered.get(id) ?? []), item]);
      },
      terminate: async () => undefined,
    };
  }

  step(id: string): WorkflowStepPort {
    const memo = new Map<string, unknown>();
    return {
      do: async <T>(name: string, fn: () => Promise<T>): Promise<T> => {
        if (memo.has(name)) return structuredClone(memo.get(name)) as T;
        const result = await fn();
        memo.set(name, structuredClone(result));
        return result;
      },
      waitForEvent: async <T>(_name: string, options: { readonly type: string; readonly timeout: string | number }) => {
        const queue = this.buffered.get(id) ?? [];
        const idx = queue.findIndex((e) => e.type === options.type);
        let got: WaitResult;
        if (idx !== -1) {
          got = queue.splice(idx, 1)[0] as WaitResult;
        } else {
          got = await new Promise<WaitResult>((resolve, reject) => {
            const bound = setTimeout(() => reject(new Error(`MemWorkflows: no ${options.type} event within 5s`)), 5_000);
            const list = this.waiters.get(id) ?? [];
            list.push({
              type: options.type,
              resolve: (r) => {
                clearTimeout(bound);
                resolve(r);
              },
            });
            this.waiters.set(id, list);
          });
        }
        return got as { readonly payload: T; readonly timestamp: Date; readonly type: string };
      },
      sleep: async () => undefined,
    };
  }
}

// ---------------------------------------------------------------------------------------------
// The Worker + runner pair.
// ---------------------------------------------------------------------------------------------

interface Pair {
  readonly runner: TestRunner;
  readonly clock: FakeClock;
  readonly fetcher: LoopbackFetcher;
  readonly runRepo: MemRunRepo;
  readonly workflows: MemWorkflows;
  readonly telemetry: MemTelemetry;
  readonly callbackAnswers: number[];
  readonly bridge: ReturnType<typeof createRunnerTunnelBridge>;
  readonly provider: ReturnType<CloudflareOrchestratorFactory["createProvider"]>;
}

const live: Array<() => Promise<void>> = [];
afterEach(async () => {
  while (live.length > 0) await live.pop()?.();
});

/**
 * Boots a runner and wires the real Worker around it: the runner's callbacks go to the Worker's
 * `/v1/callbacks/stage` handler (hetzner_tunnel mode); the Worker's dispatch, reconcile and purge
 * clients reach the runner through the loopback fetcher. Worker time is the runner's fake clock.
 */
async function bootPair(options: { readonly engine?: "synthetic" | "blocking"; readonly dirs?: ReturnType<typeof makeDirs>; readonly clock?: FakeClock; readonly fresh?: boolean } = {}): Promise<Pair> {
  const clock = options.clock ?? new FakeClock();
  const nowMs = (): number => clock.now();
  const runRepo = new MemRunRepo();
  const workflows = new MemWorkflows();
  const telemetry = new MemTelemetry();
  const provider = new CloudflareOrchestratorFactory(workflows, telemetry, runRepo, nowMs, "hetzner_tunnel").createProvider("eu");
  const worker = createWorkerFetchHandler({
    WORKER_ORIGIN,
    CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
    MAIN_GUARD_INTERNAL_SECRET: MAIN_GUARD_SECRET,
    orchestrator: provider,
    runRepo,
    telemetry,
    nowMs,
    dispatchMode: "hetzner_tunnel",
  });
  const callbackAnswers: number[] = [];
  const transport: CallbackTransport = async (req) => {
    const body = new Uint8Array(new ArrayBuffer(req.body.byteLength));
    body.set(req.body);
    const res = await worker.fetch(new Request(req.url, { method: "POST", headers: { ...req.headers }, body }));
    await res.body?.cancel().catch(() => undefined);
    callbackAnswers.push(res.status);
    return { status: res.status };
  };
  const runner = await startTestRunner({
    engine: options.engine === "blocking" ? new BlockingStageEngine() : new SyntheticEngine(),
    clock,
    ...(options.dirs !== undefined ? { dirs: options.dirs } : {}),
    ...(options.fresh !== undefined ? { fresh: options.fresh } : {}),
    extra: { transport },
  });
  live.push(() => runner.stop());
  const fetcher = loopbackFetcher(() => runner.port);
  const bridge = createRunnerTunnelBridge({
    config: {
      mode: "hetzner_tunnel",
      dispatchUrl: `${TUNNEL_ORIGIN}/v1/dispatch`,
      reconcileUrl: `${TUNNEL_ORIGIN}/v1/reconcile`,
      credentials: CREDENTIALS,
    },
    fetcher,
    nowMs,
  });
  return { runner, clock, fetcher, runRepo, workflows, telemetry, callbackAnswers, bridge, provider };
}

function stageParams(runId: string, overrides: Partial<FactoryRunParams> = {}): FactoryRunParams {
  return {
    runId,
    tenantId: TENANT,
    projectId: "project-a",
    repoId: "repo-a",
    stage: "implement",
    stageAttempt: 1,
    executionEpoch: 1,
    opKey: `${runId}:implement`,
    timeoutMs: STAGE_TIMEOUT_MS,
    ...overrides,
  };
}

/** Seeds the Worker's run row and Workflow instance, then runs `FactoryRunWorkflow` end to end. */
async function runWorkflowStage(pair: Pair, params: FactoryRunParams) {
  await pair.runRepo.createRun({
    runId: params.runId,
    tenantId: params.tenantId,
    projectId: params.projectId,
    repoId: params.repoId,
    status: "running",
    stage: params.stage,
    stageAttempt: params.stageAttempt,
    executionEpoch: params.executionEpoch,
    shipSubstate: "none",
    retryCount: 0,
    version: 1,
    updatedAtIso: new Date(pair.clock.now()).toISOString(),
  });
  await pair.provider.startRun(params);
  const wf = new FactoryRunWorkflow({
    tunnelFetcher: pair.fetcher,
    dispatchUrl: `${TUNNEL_ORIGIN}/v1/dispatch`,
    accessClientId: CREDENTIALS.accessClientId,
    accessClientSecret: CREDENTIALS.accessClientSecret,
    hmacSecret: CREDENTIALS.hmacSecret,
    runRepo: pair.runRepo,
    telemetry: pair.telemetry,
    ...(pair.bridge.reconciler !== undefined ? { reconciler: pair.bridge.reconciler } : {}),
    nowMs: () => pair.clock.now(),
    dispatchMode: "hetzner_tunnel",
  });
  const result = await wf.run(params, pair.workflows.step(params.runId));
  const persisted = await pair.runRepo.getRun(params.runId);
  return { result, persisted };
}

/** The Worker's dispatch client, straight at the runner's loopback URL. */
function dispatchDirect(pair: Pair, params: FactoryRunParams, nonce: string, nowMs = pair.clock.now()): Promise<DispatchOutcome> {
  return dispatchStageOverTunnel({
    fetcher: pair.fetcher,
    dispatchUrl: `http://127.0.0.1:${pair.runner.port}/v1/dispatch`,
    allowLoopbackHttpForTest: true,
    accessClientId: CREDENTIALS.accessClientId,
    accessClientSecret: CREDENTIALS.accessClientSecret,
    hmacSecret: CREDENTIALS.hmacSecret,
    nonce,
    nowMs,
    mode: "hetzner_tunnel",
    payload: params,
    telemetry: pair.telemetry,
  });
}

/** Changes exactly one byte of a response body (XOR 0x01 on the middle byte). */
function flipMiddleByte(bytes: Uint8Array): Uint8Array {
  const out = new Uint8Array(bytes);
  const i = Math.floor(out.byteLength / 2);
  out[i] = (out[i] ?? 0) ^ 0x01;
  return out;
}

/** Tampers with the next response only. */
function tamperOnce(fetcher: LoopbackFetcher): void {
  fetcher.tamper = (bytes) => {
    fetcher.tamper = null;
    return flipMiddleByte(bytes);
  };
}

function lastExchange(pair: Pair): Exchange {
  const ex = pair.fetcher.exchanges.at(-1);
  if (ex === undefined) throw new Error("no exchange recorded");
  return ex;
}

// ---------------------------------------------------------------------------------------------

describe("Worker <-> runner integration (ADR-352)", () => {
  test("P1: Workflow dispatch -> verified signed 202 -> synthetic stage -> signed callback accepted -> succeeded with the deterministic headSha, stable across two runs", async () => {
    const opKeyRunId = "run-staging-p1";
    const expected = expectedSyntheticHeadSha(`${opKeyRunId}:implement`);
    const headShas: string[] = [];
    for (let round = 0; round < 2; round += 1) {
      // A fresh runner (fresh state dir) per round: the commit id depends on the opKey alone.
      const pair = await bootPair();
      const params = stageParams(opKeyRunId);
      const { result, persisted } = await runWorkflowStage(pair, params);

      expect(result.dispatchOutcome).toEqual({ kind: "accepted", status: 202 });
      expect(result.status).toBe("succeeded");
      expect(persisted?.status).toBe("succeeded");
      expect(persisted?.terminationReason).toBeUndefined();

      // The one dispatch crossed the wire signed, and the Worker accepted only after verifying it.
      expect(pair.fetcher.exchanges.map((e) => [e.path, e.status, e.signed])).toEqual([["/v1/dispatch", 202, true]]);
      expect(pair.fetcher.exchanges[0]?.json).toEqual({ status: 202, opKey: params.opKey });

      // The runner's signed callback was verified and accepted by the Worker's handler (202).
      await waitFor(() => pair.callbackAnswers.length >= 1, "callback answered");
      expect(pair.callbackAnswers).toEqual([202]);
      const envelope = result.callbackEnvelope;
      expect(envelope).toBeDefined();
      expect(envelope && "tenantIdHash" in envelope ? envelope.tenantIdHash : null).toBe(await tenantIdHash(TENANT));
      expect(envelope?.outcome).toBe("succeeded");
      expect(envelope?.stageAttempt).toBe(1);
      expect(envelope?.executionEpoch).toBe(1);
      expect(envelope?.opKey).toBe(params.opKey);
      expect(envelope?.headSha).toBe(expected);
      headShas.push(envelope?.headSha ?? "");

      expect(pair.telemetry.events.filter((e) => e.level === "error")).toEqual([]);
    }
    expect(headShas).toEqual([expected, expected]);
    expect(expected).toMatch(/^[0-9a-f]{40}$/);
  });

  test("P2: a runner 202 with one body byte changed, or with its signature stripped, is response_signature_invalid; the untampered answer is accepted", async () => {
    const pair = await bootPair({ engine: "blocking" });

    const control = await dispatchDirect(pair, stageParams("run-staging-p2-control"), "nonce-p2-control-0000000000000000000");
    expect(control).toEqual({ kind: "accepted", status: 202 });

    pair.fetcher.tamper = flipMiddleByte;
    const tampered = await dispatchDirect(pair, stageParams("run-staging-p2-tamper"), "nonce-p2-tamper-00000000000000000000");
    expect(tampered.kind).toBe("response_signature_invalid");
    expect(tampered).toMatchObject({ kind: "response_signature_invalid", status: 202 });
    // The runner really did accept and sign: only the bytes the Worker read were changed.
    expect(lastExchange(pair)).toMatchObject({ status: 202, signed: true });
    expect(lastExchange(pair).json).toEqual({ status: 202, opKey: "run-staging-p2-tamper:implement" });

    pair.fetcher.tamper = null;
    pair.fetcher.stripSignature = true;
    const stripped = await dispatchDirect(pair, stageParams("run-staging-p2-strip"), "nonce-p2-strip-000000000000000000000");
    expect(stripped).toMatchObject({ kind: "response_signature_invalid", status: 202 });

    const alerts = pair.telemetry.events.filter((e) => e.event === "dispatch_response_signature_invalid");
    expect(alerts.length).toBe(2);
  });

  test("P3: a replayed dispatch (same nonce) is 401 nonce_replay, including after a runner restart on the same state dir", async () => {
    const dirs = makeDirs();
    live.push(async () => dirs.cleanup());
    const clock = new FakeClock();
    const first = await bootPair({ engine: "blocking", dirs, clock });
    const params = stageParams("run-staging-p3");
    const nonce = "nonce-p3-replayed-000000000000000000";
    const sentAt = clock.now();

    expect(await dispatchDirect(first, params, nonce, sentAt)).toEqual({ kind: "accepted", status: 202 });

    // Byte-identical replay to the same runner process.
    expect(await dispatchDirect(first, params, nonce, sentAt)).toEqual({ kind: "auth_rejected", status: 401 });
    expect(lastExchange(first)).toMatchObject({ status: 401, signed: false, nonce });
    expect(lastExchange(first).json).toEqual({ code: "nonce_replay" });

    // Restart on the same state dir (same clock, still inside the ±300 s skew window).
    await first.runner.stop();
    const second = await bootPair({ engine: "blocking", dirs, clock, fresh: true });
    expect(second.runner.port).not.toBe(0);

    expect(await dispatchDirect(second, params, nonce, sentAt)).toEqual({ kind: "auth_rejected", status: 401 });
    expect(lastExchange(second)).toMatchObject({ status: 401, signed: false, nonce });
    expect(lastExchange(second).json).toEqual({ code: "nonce_replay" });

    // Control: the restarted runner serves a fresh nonce, so the refusal is the nonce alone.
    const fresh = await dispatchDirect(second, stageParams("run-staging-p3-after"), "nonce-p3-fresh-after-restart-0000000");
    expect(fresh).toEqual({ kind: "accepted", status: 202 });
  });

  test("reconcile: found_completed bound to the same opKey/runId/epoch/attempt with the stage's headSha; another attempt or run is not taken for it", async () => {
    const pair = await bootPair();
    const params = stageParams("run-staging-reconcile");
    const { result } = await runWorkflowStage(pair, params);
    expect(result.status).toBe("succeeded");
    const reconciler = pair.bridge.reconciler;
    if (reconciler === undefined) throw new Error("hetzner_tunnel bridge has no reconciler");

    const found = await reconciler.reconcileByOpKey(params);
    expect(found).toEqual({
      kind: "found_completed",
      opKey: params.opKey,
      outcome: "succeeded",
      headSha: expectedSyntheticHeadSha(params.opKey),
    });
    const wire = lastExchange(pair);
    expect(wire).toMatchObject({ path: "/v1/reconcile", status: 200, signed: true });
    expect(wire.json).toMatchObject({
      status: 200,
      opKey: params.opKey,
      kind: "found_completed",
      runId: params.runId,
      executionEpoch: params.executionEpoch,
      stageAttempt: params.stageAttempt,
      outcome: "succeeded",
    });

    // P2 on reconcile: the same signed answer with one byte changed is never taken as a result.
    tamperOnce(pair.fetcher);
    expect(await reconciler.reconcileByOpKey(params)).toEqual({
      kind: "probe_error",
      reason: "reconcile_response_signature_invalid",
    });
    expect(lastExchange(pair)).toMatchObject({ path: "/v1/reconcile", status: 200, signed: true });

    // A later attempt of the same opKey sees the completed attempt 1 as earlier, never as its own.
    expect(await reconciler.reconcileByOpKey({ ...params, stageAttempt: 2 })).toEqual({
      kind: "earlier_attempt_active",
      opKey: params.opKey,
    });
    // Another runId under the same opKey is not_found.
    expect(await reconciler.reconcileByOpKey({ ...params, runId: "run-staging-other" })).toEqual({
      kind: "not_found",
      opKey: params.opKey,
    });
  });

  test("P5: RunnerPurgeWorkflow -> signed 200 acknowledged -> a later dispatch for the tenant is a signed 410 tenant_erased; another tenant still dispatches", async () => {
    const pair = await bootPair();
    const hash = await tenantIdHash(TENANT);

    // One completed stage for the tenant, so the purge has a row to erase.
    expect(await dispatchDirect(pair, stageParams("run-staging-p5-before"), "nonce-p5-before-0000000000000000000")).toEqual({
      kind: "accepted",
      status: 202,
    });
    await waitFor(() => pair.callbackAnswers.length >= 1, "pre-purge callback delivered");

    const purgeClient = createRunnerPurgeClient({
      config: { purgeUrl: `${TUNNEL_ORIGIN}/v1/purge`, credentials: CREDENTIALS },
      fetcher: pair.fetcher,
      nowMs: () => pair.clock.now(),
    });

    // The runner's signed 200 reaching the Worker with one byte changed is no acknowledgement.
    tamperOnce(pair.fetcher);
    expect(await purgeClient.purge(hash)).toEqual({ kind: "unacknowledged", reason: "purge_response_signature_invalid" });
    // That call did erase on the runner (it signed a real 200 with erasedOps 1).
    expect(lastExchange(pair)).toMatchObject({ path: "/v1/purge", status: 200, signed: true });
    expect(lastExchange(pair).json).toMatchObject({ status: 200, tenantIdHash: hash, erasedOps: 1 });

    const receipts: Array<{ readonly tenantIdHash: string; readonly result: string; readonly attempts: number }> = [];
    const purgeWorkflow = new RunnerPurgeWorkflow({
      purgeClient,
      isTenantErasedByHash: async (h) => h === hash,
      writeReceipt: async (r) => {
        receipts.push({ tenantIdHash: r.tenantIdHash, result: r.result, attempts: r.attempts });
        return { result: r.result, attempts: r.attempts, lastAt: r.lastAtIso };
      },
      telemetry: pair.telemetry,
      nowMs: () => pair.clock.now(),
    });
    const purged = await purgeWorkflow.run({ tenantIdHash: hash, deadlineMs: pair.clock.now() + 3_600_000 }, pair.workflows.step(`purge-${hash}`));

    // The Workflow's verified signed 200 is the acknowledgement; the runner's purge is idempotent.
    expect(purged).toEqual({ result: "runner-acknowledged", attempts: 1 });
    expect(receipts).toEqual([{ tenantIdHash: hash, result: "runner-acknowledged", attempts: 1 }]);
    const purgeWire = pair.fetcher.exchanges.filter((e) => e.path === "/v1/purge");
    expect(purgeWire.map((e) => [e.status, e.signed])).toEqual([
      [200, true],
      [200, true],
    ]);
    expect(purgeWire[1]?.json).toMatchObject({ status: 200, tenantIdHash: hash, erasedOps: 0, workspacesDeleted: 0 });
    const acks = pair.telemetry.events.filter((e) => e.event === "runner_purge_acknowledged");
    expect(acks.map((e) => [e.extra?.["attempts"], e.extra?.["erasedOps"]])).toEqual([[1, 0]]);

    // After erasure: the runner refuses the tenant with a signed 410, verified by the Worker.
    const after = await dispatchDirect(pair, stageParams("run-staging-p5-after"), "nonce-p5-after-00000000000000000000");
    expect(after).toEqual({ kind: "runner_claimed_tenant_erased", status: 410 });
    expect(lastExchange(pair)).toMatchObject({ path: "/v1/dispatch", status: 410, signed: true });
    expect(lastExchange(pair).json).toEqual({ status: 410, opKey: "run-staging-p5-after:implement", code: "tenant_erased" });

    // Erasure is tenant-scoped.
    const other = await dispatchDirect(
      pair,
      stageParams("run-staging-p5-other", { tenantId: TENANT_B, opKey: "run-staging-p5-other:implement" }),
      "nonce-p5-other-tenant-00000000000000",
    );
    expect(other).toEqual({ kind: "accepted", status: 202 });
  });
});
