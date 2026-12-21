/**
 * The runner process: `node:http` server, request pipeline, `/health`, lifecycle (ADR-352 D5-D8,
 * D11; plan "Runner request pipeline"). Order for every POST, fixed so every refusal is decided
 * before any write:
 *
 * 1. State store open and mount sentinel present (and secrets loaded), else unsigned
 *    `503 state_store_unavailable`.
 * 2. Route and method pinned (`POST` on the three paths), `content-type: application/json`,
 *    body cap 64 KiB.
 * 3. Signature and ±300 s skew (shared, nonce-free), else unsigned `401 invalid_signature`.
 * 4. Fresh-store refusal: a timestamp before `created_at + 300 s` gets unsigned
 *    `503 nonce_store_fresh` (`/v1/purge` exempt).
 * 5. A recorded nonce gets unsigned `401 nonce_replay`.
 * 6. The route handler decides the signed refusal or acceptance; steps 4-6 run with no await
 *    between them, after the last await.
 * 7. Every refusal logs one warn-level `request_refused` line with `reason` and `route`.
 *
 * Startup recovery runs before `listen()`. Shutdown stops the listener, clears the sweeper,
 * aborts stages, awaits every delivery and only then closes the database.
 */

import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { randomUUID } from "node:crypto";
import { statfsSync } from "node:fs";
import type { AddressInfo } from "node:net";

import { signCanonicalHmacResponse } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { UTF8_ENCODER } from "../../factory-orchestrator/contract/bytes.ts";
import {
  FRESH_STORE_WINDOW_MS,
  REQUEST_BODY_CAP_BYTES,
  RUNNER_PATHS,
  RUNNER_ROUTES,
  SWEEPER_INTERVAL_MS,
  WIRE_HEADERS,
  buildSignedResponseBody,
  type RunnerErrorCode,
  type RunnerRoute,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { admissionLabel } from "./admission.ts";
import { CallbackDelivery, createHttpsTransport, shouldLogRetry, systemSleep, type CallbackTransport, type Sleep } from "./callbacks.ts";
import type { RunnerSecrets, RunnerSettings } from "./config.ts";
import { decideDispatch, prepareDispatch } from "./dispatch.ts";
import { SyntheticEngine } from "./engine/synthetic.ts";
import type { StageEngine } from "./engine/stage-engine.ts";
import type { LogFn } from "./log.ts";
import { commitPurge, finishPurge, preparePurge } from "./purge.ts";
import { decideReconcile } from "./reconcile.ts";
import {
  unsignedRefusal,
  verifyRunnerRequest,
  type RouteContext,
  type RouteFaults,
  type RouteOutcome,
  type VerifiedRequest,
} from "./request-auth.ts";
import { StageRunner, removeWorkspaceAsync, systemClock, workspaceDirFor, type Clock } from "./stage-runner.ts";
import { recoverOnStartup } from "./startup-recovery.ts";
import { checkStateMount, storePath } from "./state-mount.ts";
import { NonceReplayError, RunnerStore, type OpsRow } from "./store.ts";
import { sweepOnce } from "./sweeper.ts";

/** Options of {@link Runner}; everything but settings, secrets and log has a production default. */
export interface RunnerOptions {
  readonly settings: RunnerSettings;
  /** `null` when the secrets file is absent (`/health` reports `secrets: missing`). */
  readonly secrets: RunnerSecrets | null;
  readonly log: LogFn;
  readonly clock?: Clock;
  readonly engine?: StageEngine;
  readonly transport?: CallbackTransport;
  readonly sleep?: Sleep;
  readonly random?: () => number;
  readonly newNonce?: () => string;
  /** Sweeper period; `null` disables the interval (tests call {@link Runner.sweepNow}). */
  readonly sweepIntervalMs?: number | null;
  readonly purgeSettleMs?: number;
  readonly faults?: RouteFaults;
  /** Test seam for ordered event logs: `commit` (from the store) and `response_write`. */
  readonly trace?: (event: "commit" | "response_write") => void;
}

/** `/health` store field. */
export type HealthStore = "mounted" | "unmounted" | "open_failed" | "check_failed";

/** The `/health` body (identifiers never appear in it). */
export interface HealthBody {
  readonly status: "ok" | "fail";
  readonly store: HealthStore;
  /** Present only with `store: "check_failed"`: the `state_mount_check_failed_<code>` reason. */
  readonly store_reason?: string;
  readonly secrets: "loaded" | "missing";
  readonly fresh_store: boolean;
  readonly admission: string;
  readonly workspace_tmpfs_used_pct: number | null;
}

const JSON_CONTENT_TYPE_RE = /^application\/json(\s*;\s*charset=utf-8)?$/i;

class PayloadTooLargeError extends Error {
  override readonly name = "PayloadTooLargeError";
}

function readBody(req: IncomingMessage, cap: number): Promise<Uint8Array> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let total = 0;
    let done = false;
    req.on("data", (chunk: Buffer) => {
      if (done) return;
      total += chunk.byteLength;
      if (total > cap) {
        done = true;
        reject(new PayloadTooLargeError("body over cap"));
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => {
      if (done) return;
      done = true;
      const out = new Uint8Array(total);
      let off = 0;
      for (const c of chunks) {
        out.set(c, off);
        off += c.byteLength;
      }
      resolve(out);
    });
    req.on("error", (err) => {
      if (done) return;
      done = true;
      reject(err);
    });
  });
}

function parseJson(bytes: Uint8Array): unknown {
  try {
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
  } catch {
    return undefined;
  }
}

/** The runner service. */
export class Runner {
  private readonly opts: RunnerOptions;
  private readonly clock: Clock;
  private readonly log: LogFn;
  private readonly stages: StageRunner;
  private readonly deliveries: CallbackDelivery;
  private readonly server: Server;
  private storeHandle: RunnerStore | null = null;
  private storeState: Exclude<HealthStore, "check_failed"> = "unmounted";
  /** The current run of same-reason sentinel check failures (`null` once a check answers). */
  private mountCheckFailure: { readonly reason: string; readonly run: number } | null = null;
  private listening = false;
  private sweepTimer: ReturnType<typeof setInterval> | null = null;
  private closing = false;

  constructor(opts: RunnerOptions) {
    this.opts = opts;
    this.clock = opts.clock ?? systemClock;
    this.log = opts.log;
    const workspaceRoot = opts.settings.workspaceRoot;
    this.deliveries = new CallbackDelivery({
      store: () => this.storeHandle,
      clock: this.clock,
      log: this.log,
      transport: opts.transport ?? createHttpsTransport({ log: this.log }),
      sleep: opts.sleep ?? systemSleep,
      random: opts.random ?? Math.random,
      newNonce: opts.newNonce ?? randomUUID,
      callbackSecret: opts.secrets === null ? null : opts.secrets.callbackSecret,
      workerOrigin: opts.settings.workerOrigin,
      onTerminalAnswer: async (key) => {
        await Promise.all([this.stages.abortKey(key, "callback_terminal"), removeWorkspaceAsync(workspaceDirFor(workspaceRoot, key))]);
      },
    });
    this.stages = new StageRunner({
      store: () => this.storeHandle,
      engine: opts.engine ?? new SyntheticEngine(),
      clock: this.clock,
      workspaceRoot,
      log: this.log,
      onCompleted: (row) => this.deliveries.enqueue(row),
    });
    this.server = createServer();
    this.server.on("request", (req: IncomingMessage, res: ServerResponse) => {
      void this.handle(req, res).catch((err: unknown) => this.failRequest(res, err));
    });
  }

  /** The open store, or `null` (tests and diagnostics). */
  get store(): RunnerStore | null {
    return this.storeHandle;
  }

  /** Whether `listen()` has completed (tests pin recovery-before-listen). */
  get isListening(): boolean {
    return this.listening;
  }

  /** In-flight deliveries (tests). */
  get callbackDeliveries(): CallbackDelivery {
    return this.deliveries;
  }

  /** In-process stages (tests). */
  get stageRunner(): StageRunner {
    return this.stages;
  }

  /**
   * Opens the store when the mount sentinel is present and, on first open, runs startup
   * recovery before anything else uses it. Re-checks the sentinel on every call.
   *
   * @returns The store, or `null` when it must answer `state_store_unavailable`.
   */
  private ensureStore(): RunnerStore | null {
    const stateDir = this.opts.settings.stateDir;
    const mount = checkStateMount(stateDir, (code) => {
      const reason = `state_mount_check_failed_${code.toLowerCase().replace(/[^a-z0-9_]/g, "")}`.slice(0, 64);
      const prior = this.mountCheckFailure;
      const run = prior !== null && prior.reason === reason ? prior.run + 1 : 1;
      this.mountCheckFailure = { reason, run };
      // Sampled like `callback_retry`: first of a run (a reason change starts one), then every Nth.
      if (shouldLogRetry(run)) this.log({ event: "invariant_violation", reason });
    });
    // A sentinel error refuses this request only; the open handle and its stages stay. A
    // persistent one keeps refusing (fail-closed) and shows as `check_failed` on /health.
    if (mount === "check_failed") return null;
    this.mountCheckFailure = null;
    if (mount !== "mounted") {
      this.storeState = "unmounted";
      if (this.storeHandle !== null) this.dropStore();
      return null;
    }
    if (this.storeHandle !== null) return this.storeHandle;
    const opened = RunnerStore.open(storePath(stateDir), this.clock.now());
    if (!opened.ok) {
      this.storeState = "open_failed";
      this.log({ event: "invariant_violation", reason: `store_${opened.reason}` });
      return null;
    }
    this.storeHandle = opened.store;
    this.storeState = "mounted";
    const trace = this.opts.trace;
    if (trace !== undefined) opened.store.traceHook = (e) => trace(e);
    recoverOnStartup({
      store: opened.store,
      clock: this.clock,
      log: this.log,
      enqueue: (row: OpsRow) => this.deliveries.enqueue(row),
    });
    void this.sweepNow();
    return opened.store;
  }

  /**
   * The sentinel vanished under an open store: abort in-process stages and deliveries (rows stay
   * as they are for the next open's recovery) and close the handle, so nothing keeps writing to
   * it and a remount reopens the store and re-runs startup recovery.
   */
  private dropStore(): void {
    const store = this.storeHandle;
    this.storeHandle = null;
    this.log({ event: "invariant_violation", reason: "state_mount_lost" });
    void this.stages.abortAll("shutdown");
    void this.deliveries.shutdown();
    store?.close();
  }

  /** Runs one sweeper pass now (startup, the interval, tests); re-checks the mount first. */
  async sweepNow(): Promise<void> {
    const store = this.ensureStore();
    if (store === null || this.closing) return;
    try {
      await sweepOnce({
        store,
        clock: this.clock,
        workspaceRoot: this.opts.settings.workspaceRoot,
        stages: this.stages,
        log: this.log,
        onCompleted: (row) => this.deliveries.enqueue(row),
      });
    } catch (err) {
      this.log({ event: "invariant_violation", reason: `sweeper_${err instanceof Error ? err.name : "unknown"}`.slice(0, 64) });
    }
  }

  /**
   * Startup: store open and recovery (only when already mounted; otherwise both run on the
   * first `ensureStore()` after the mount appears), sweeper interval, then `listen()`.
   *
   * @returns The bound address.
   */
  async start(): Promise<{ readonly host: string; readonly port: number }> {
    this.ensureStore();
    const interval = this.opts.sweepIntervalMs === undefined ? SWEEPER_INTERVAL_MS : this.opts.sweepIntervalMs;
    if (interval !== null) {
      this.sweepTimer = setInterval(() => void this.sweepNow(), interval);
      this.sweepTimer.unref();
    }
    const { listenHost, port } = this.opts.settings;
    await new Promise<void>((resolve, reject) => {
      this.server.once("error", reject);
      this.server.listen(port, listenHost, () => {
        this.server.off("error", reject);
        resolve();
      });
    });
    this.listening = true;
    const address = this.server.address();
    const bound: AddressInfo | null = address !== null && typeof address === "object" ? address : null;
    return { host: listenHost, port: bound?.port ?? port };
  }

  /** Ordered shutdown: listener, sweeper, stages, deliveries, then `db.close()`. */
  async shutdown(): Promise<void> {
    if (this.closing) return;
    this.closing = true;
    if (this.sweepTimer !== null) clearInterval(this.sweepTimer);
    this.sweepTimer = null;
    const closed = new Promise<void>((resolve) => {
      if (!this.listening) {
        resolve();
        return;
      }
      this.server.close(() => resolve());
      this.server.closeAllConnections?.();
    });
    await this.stages.abortAll("shutdown");
    await this.deliveries.shutdown();
    await closed;
    this.listening = false;
    const store = this.storeHandle;
    this.storeHandle = null;
    store?.close();
  }

  /** The `/health` `store` label (and `store_reason` while a sentinel check is failing). */
  private healthStore(store: RunnerStore | null): Pick<HealthBody, "store" | "store_reason"> {
    if (store !== null) return { store: "mounted" };
    const failure = this.mountCheckFailure;
    if (failure !== null) return { store: "check_failed", store_reason: failure.reason };
    return { store: this.storeState === "mounted" ? "unmounted" : this.storeState };
  }

  /** The `/health` body and whether it is ok. */
  health(): HealthBody {
    const store = this.ensureStore();
    const secretsLoaded = this.opts.secrets !== null;
    const now = this.clock.now();
    let pct: number | null = null;
    try {
      const fs = statfsSync(this.opts.settings.workspaceRoot);
      const blocks = Number(fs.blocks);
      pct = blocks > 0 ? Math.round(((blocks - Number(fs.bfree)) / blocks) * 100) : null;
    } catch {
      pct = null;
    }
    const ok = store !== null && secretsLoaded && this.listening && !this.closing;
    return {
      status: ok ? "ok" : "fail",
      ...this.healthStore(store),
      secrets: secretsLoaded ? "loaded" : "missing",
      fresh_store: store !== null && now < store.createdAtMs + FRESH_STORE_WINDOW_MS,
      admission: admissionLabel(store?.countRunning() ?? 0),
      workspace_tmpfs_used_pct: pct,
    };
  }

  private writeJson(res: ServerResponse, status: number, bytes: Uint8Array, headers: Readonly<Record<string, string>>): void {
    if (res.headersSent) return;
    res.writeHead(status, {
      "content-type": "application/json",
      "cache-control": "no-store",
      "content-length": String(bytes.byteLength),
      ...headers,
    });
    this.opts.trace?.("response_write");
    res.end(bytes);
  }

  private refuseUnsigned(res: ServerResponse, status: number, code: RunnerErrorCode, route: string, headers: Readonly<Record<string, string>> = {}): void {
    this.log({ event: "request_refused", reason: code, route });
    this.writeJson(res, status, UTF8_ENCODER.encode(JSON.stringify({ code })), headers);
  }

  private async respond(res: ServerResponse, verified: VerifiedRequest, outcome: RouteOutcome, secret: string): Promise<void> {
    const route = RUNNER_PATHS[verified.route];
    if (outcome.kind === "unsigned") {
      this.refuseUnsigned(res, outcome.status, outcome.code, route, outcome.headers ?? {});
      return;
    }
    if (outcome.code !== null) this.log({ event: "request_refused", reason: outcome.code, route });
    const body = buildSignedResponseBody(outcome.status, verified.opKey, outcome.extra);
    const timestampSec = String(Math.floor(this.clock.now() / 1000));
    const signature = await signCanonicalHmacResponse({ secret, request: verified.ref, timestampSec, bodyBytes: body.bytes });
    this.writeJson(res, outcome.status, body.bytes, {
      [WIRE_HEADERS.signature]: signature,
      [WIRE_HEADERS.timestamp]: timestampSec,
    });
  }

  private failRequest(res: ServerResponse, err: unknown): void {
    this.log({ event: "invariant_violation", reason: `request_${err instanceof Error ? err.name : "unknown"}`.slice(0, 64) });
    if (!res.headersSent) this.refuseUnsigned(res, 503, "state_store_unavailable", "unmatched");
    else res.destroy();
  }

  private async handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const rawUrl = req.url ?? "";
    if (rawUrl === "/health") {
      if (req.method !== "GET") {
        this.refuseUnsigned(res, 405, "method_not_allowed", "/health");
        return;
      }
      const body = this.health();
      this.writeJson(res, body.status === "ok" ? 200 : 503, UTF8_ENCODER.encode(JSON.stringify(body)), {});
      return;
    }
    const route: RunnerRoute | undefined = RUNNER_ROUTES.find((r) => RUNNER_PATHS[r] === rawUrl);
    const routeLabel = route === undefined ? "unmatched" : RUNNER_PATHS[route];

    // 1. Store open, sentinel present, secrets loaded.
    const secrets = this.opts.secrets;
    if (secrets === null || this.ensureStore() === null) {
      this.refuseUnsigned(res, 503, "state_store_unavailable", routeLabel);
      req.resume();
      return;
    }
    // 2. Route, method, media type, body cap.
    if (route === undefined) {
      this.refuseUnsigned(res, 404, "route_not_found", routeLabel);
      req.resume();
      return;
    }
    if (req.method !== "POST") {
      this.refuseUnsigned(res, 405, "method_not_allowed", routeLabel);
      req.resume();
      return;
    }
    const contentType = req.headers["content-type"];
    if (typeof contentType !== "string" || !JSON_CONTENT_TYPE_RE.test(contentType.trim())) {
      this.refuseUnsigned(res, 415, "unsupported_media_type", routeLabel);
      req.resume();
      return;
    }
    const declared = req.headers["content-length"];
    if (typeof declared === "string" && /^\d+$/.test(declared) && Number(declared) > REQUEST_BODY_CAP_BYTES) {
      this.refuseUnsigned(res, 413, "payload_too_large", routeLabel, { connection: "close" });
      req.resume();
      return;
    }
    let bodyBytes: Uint8Array;
    try {
      bodyBytes = await readBody(req, REQUEST_BODY_CAP_BYTES);
    } catch (err) {
      if (err instanceof PayloadTooLargeError) {
        this.refuseUnsigned(res, 413, "payload_too_large", routeLabel, { connection: "close" });
        req.resume();
        return;
      }
      throw err;
    }

    // 3. Signature and skew (no write, no signed answer on failure).
    const auth = await verifyRunnerRequest({
      route,
      headers: req.headers,
      bodyBytes,
      secret: secrets.dispatchSecret,
      nowMs: this.clock.now(),
    });
    if (!auth.ok) {
      this.refuseUnsigned(res, 401, auth.code, routeLabel);
      return;
    }
    const verified = auth.request;
    const json = parseJson(bodyBytes);
    // The last awaits before the decision block: the dispatch hashes.
    const preparedDispatch = route === "dispatch" ? await prepareDispatch(json, verified) : null;

    // Steps 4-6, synchronous from here to the decision.
    const store = this.ensureStore();
    if (store === null) {
      this.refuseUnsigned(res, 503, "state_store_unavailable", routeLabel);
      return;
    }
    if (route !== "purge" && verified.tsMs < store.createdAtMs + FRESH_STORE_WINDOW_MS) {
      this.refuseUnsigned(res, 503, "nonce_store_fresh", routeLabel);
      return;
    }
    if (store.hasNonce(verified.nonce)) {
      this.refuseUnsigned(res, 401, "nonce_replay", routeLabel);
      return;
    }
    const ctx: RouteContext = {
      store,
      clock: this.clock,
      stages: this.stages,
      deliveries: this.deliveries,
      workspaceRoot: this.opts.settings.workspaceRoot,
      ...(this.opts.faults !== undefined ? { faults: this.opts.faults } : {}),
    };
    let outcome: RouteOutcome;
    try {
      if (route === "dispatch" && preparedDispatch !== null) {
        outcome = decideDispatch(ctx, verified, preparedDispatch);
      } else if (route === "reconcile") {
        outcome = decideReconcile(ctx, verified, json);
      } else {
        const committed = commitPurge(ctx, verified, preparePurge(json, verified));
        outcome = committed.ok ? await finishPurge(ctx, committed.commit, this.opts.purgeSettleMs) : committed.outcome;
      }
    } catch (err) {
      if (err instanceof NonceReplayError) {
        outcome = unsignedRefusal(401, "nonce_replay");
      } else {
        this.log({ event: "invariant_violation", reason: err instanceof Error ? err.name : "unknown", route: routeLabel });
        outcome = unsignedRefusal(503, "state_store_unavailable");
      }
    }
    await this.respond(res, verified, outcome, secrets.dispatchSecret);
  }
}
