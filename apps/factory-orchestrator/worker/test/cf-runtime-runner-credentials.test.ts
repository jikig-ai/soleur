import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import { UTF8_ENCODER } from "../src/contracts.ts";
import {
  runFactoryWorkflowEntrypoint,
  runRunnerPurgeWorkflowEntrypoint,
  toWorkerEnv,
  type CfRuntimeEnv,
} from "../src/cf-runtime.ts";
import { CloudflareR2ArtifactStore } from "../src/compounding-pipeline.ts";
import { adaptCfR2Bucket } from "../src/cf-adapters.ts";
import { PURGE_WORKFLOW_DEADLINE_MS } from "../../contract/runner-wire.ts";
import { BoundedNonceStore, projectIdHash, tenantIdHash, verifyCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
import { type FactoryRunParams, type WorkflowStepPort } from "../src/workflow.ts";
import {
  FakeClock,
  FakeR2Bucket,
  InMemoryRunStateRepository,
  InMemoryTelemetrySink,
  signedRunnerResponse,
} from "./helpers.ts";

/**
 * Guard 1 wiring tests (plan Test Scenarios 12, 27, 28, 31; Guard 1 H2-H4): drive
 * `runFactoryWorkflowEntrypoint` end to end with a scripted tunnel fetcher and
 * assert which credentials actually reach the dispatch and reconcile requests.
 */

function synth(label: string, serial: string, fill: string): string {
  return ["synthetic", label, serial, fill.repeat(12)].join("-");
}

const RUNNER_ID = synth("runner-access-id", "0001", "a");
const RUNNER_ACCESS_SECRET = synth("runner-access-value", "0002", "b");
const RUNNER_HMAC = synth("runner-dispatch-hmac", "0003", "c");
const STAGING_ID = synth("staging-access-id", "0004", "d");
const STAGING_ACCESS_SECRET = synth("staging-access-value", "0005", "e");
const STAGING_HMAC = synth("staging-dispatch-hmac", "0006", "f");
const CALLBACK_HMAC = synth("callback-hmac", "0007", "g");
const SIX_CREDENTIAL_VALUES = [
  RUNNER_ID,
  RUNNER_ACCESS_SECRET,
  RUNNER_HMAC,
  STAGING_ID,
  STAGING_ACCESS_SECRET,
  STAGING_HMAC,
];

const RUNNER_VARS = [
  "FACTORY_RUNNER_ACCESS_CLIENT_ID",
  "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
  "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
] as const;

const NOW_ISO = "2026-12-16T00:00:00.000Z";
const PARAMS: FactoryRunParams = {
  runId: "run-cred-001",
  tenantId: "tenant-alpha",
  projectId: "proj-001",
  repoId: "repo-soleur",
  stage: "implement",
  stageAttempt: 1,
  executionEpoch: 3,
  opKey: "run-cred-001:implement:1:3",
  // Above the 120 s hetzner_tunnel floor (D11), so both modes accept it.
  timeoutMs: 600_000,
};

type EnvOverrides = Record<string, string | undefined>;

/** `onlyIf` options that reached the native bucket. */
const conditionalPuts: unknown[] = [];

function buildEnv(overrides: EnvOverrides = {}): CfRuntimeEnv {
  const clock = new FakeClock(NOW_ISO);
  const bucket = new FakeR2Bucket(clock);
  const env = {
    WORKER_ORIGIN: "https://soleur-factory-orchestrator-staging.soleur.workers.dev",
    CALLBACK_HMAC_SECRET: CALLBACK_HMAC,
    FACTORY_DISPATCH_HMAC_SECRET: STAGING_HMAC,
    MAIN_GUARD_INTERNAL_SECRET: synth("main-guard-internal", "0008", "h"),
    PRIVACY_HMAC_SECRET: synth("privacy-hmac", "0010", "j"),
    REPAIR_ATTESTATION_SECRET: synth("repair-attestation", "0009", "i"),
    FACTORY_SUPABASE_SERVICE_ROLE_KEY: synth("supabase-service-role", "0011", "k"),
    FACTORY_STAGING_DISPATCH_URL: "https://dispatch-staging.soleur.ai/v1/dispatch",
    FACTORY_STAGING_ACCESS_CLIENT_ID: STAGING_ID,
    FACTORY_STAGING_ACCESS_CLIENT_SECRET: STAGING_ACCESS_SECRET,
    FACTORY_RUNNER_ACCESS_CLIENT_ID: RUNNER_ID,
    FACTORY_RUNNER_ACCESS_CLIENT_SECRET: RUNNER_ACCESS_SECRET,
    FACTORY_RUNNER_DISPATCH_HMAC_SECRET: RUNNER_HMAC,
    MAIN_GUARD_DO: {
      idFromName: (name: string) => ({ name }),
      get: () => ({ fetch: async () => new Response("{}", { status: 200 }) }),
    },
    CALLBACK_INBOX_DO: {
      jurisdiction: () => ({
        idFromName: (name: string) => ({ name }),
        get: () => ({ fetch: async () => new Response(JSON.stringify({ ok: true }), { status: 200 }) }),
      }),
    },
    FACTORY_WORKFLOW: {
      create: async (opts: { readonly id: string }) => ({
        id: opts.id,
        sendEvent: async () => {},
        terminate: async () => {},
      }),
      get: async (id: string) => ({ id, sendEvent: async () => {}, terminate: async () => {} }),
    },
    ARTIFACT_BUCKET: {
      put: async (k: string, v: string, options?: { readonly onlyIf?: { readonly etagMatches?: string } | Headers }) => {
        if (options?.onlyIf === undefined) return bucket.put(k, v);
        conditionalPuts.push(options.onlyIf);
        const etag = options.onlyIf instanceof Headers ? null : (options.onlyIf.etagMatches ?? null);
        return (await bucket.putIfUnchanged(k, v, etag)) ? {} : null;
      },
      get: (k: string) => bucket.get(k),
      delete: (k: string | ReadonlyArray<string>) => bucket.delete(k),
      list: (o?: { readonly prefix?: string; readonly cursor?: string; readonly limit?: number }) => bucket.list(o),
    },
    COMPOUNDING_QUEUE: { send: async () => {} },
    ...overrides,
  };
  return env as unknown as CfRuntimeEnv;
}

interface CapturedRequest {
  readonly url: string;
  readonly path: string;
  readonly headers: Record<string, string>;
  readonly body: string;
}

/** A runner answer signed against the captured request (ADR-352 T5). */
function signed(req: CapturedRequest, secret: string, status: number, fields: Record<string, unknown> = {}): Promise<Response> {
  return signedRunnerResponse({ request: req, secret, status, fields });
}

/** Scripted tunnel fetcher keeping the raw header object (no Headers normalization). */
function scriptedFetcher(respond: (req: CapturedRequest, index: number) => Response | Promise<Response>) {
  const captured: CapturedRequest[] = [];
  return {
    captured,
    fetcher: {
      async fetch(input: Request | string, init?: RequestInit): Promise<Response> {
        const url = String(input);
        const req: CapturedRequest = {
          url,
          path: new URL(url).pathname,
          headers: { ...(init?.headers as Record<string, string>) },
          body: String(init?.body ?? ""),
        };
        captured.push(req);
        return respond(req, captured.length - 1);
      },
    },
  };
}

interface StepRecord {
  readonly name: string;
  readonly result: unknown;
}

/** Records every saved step result (step.do and waitForEvent), as Workflows persists them. */
function recordingStep(opts: { readonly waitPayload?: unknown }): { readonly step: WorkflowStepPort; readonly records: StepRecord[] } {
  const records: StepRecord[] = [];
  const step: WorkflowStepPort = {
    async do<T>(name: string, fn: () => Promise<T>): Promise<T> {
      const result = await fn();
      records.push({ name, result: structuredClone(result) });
      return result;
    },
    async sleep(): Promise<void> {
      // sleeps save no result
    },
    async waitForEvent<T>(name: string, options: { readonly type: string; readonly timeout: string | number }) {
      if (opts.waitPayload === undefined) {
        const err = new Error(`Execution timed out waiting for event "${options.type}"`);
        err.name = "WaitForEventTimeoutError";
        throw err;
      }
      const evt = { payload: opts.waitPayload as T, timestamp: new Date(NOW_ISO), type: options.type };
      records.push({ name, result: structuredClone(evt) });
      return evt;
    },
  };
  return { step, records };
}

async function seededRepo(): Promise<InMemoryRunStateRepository> {
  const repo = new InMemoryRunStateRepository();
  await repo.createRun({
    runId: PARAMS.runId,
    tenantId: PARAMS.tenantId,
    projectId: PARAMS.projectId,
    repoId: PARAMS.repoId,
    status: "running",
    stage: PARAMS.stage,
    stageAttempt: PARAMS.stageAttempt,
    executionEpoch: PARAMS.executionEpoch,
    shipSubstate: "none",
    retryCount: 0,
    version: 1,
    updatedAtIso: NOW_ISO,
  });
  return repo;
}

async function verifyCaptured(req: CapturedRequest, secret: string) {
  return verifyCanonicalHmacHeader({
    secret,
    direction: "worker-to-runner",
    method: "POST",
    path: req.path,
    timestampSec: req.headers["x-soleur-timestamp"] ?? "",
    nonce: req.headers["x-soleur-nonce"] ?? "",
    opKey: req.headers["soleur-op-key"] ?? "",
    executionEpoch: req.headers["x-soleur-execution-epoch"] ?? "",
    bodyBytes: UTF8_ENCODER.encode(req.body),
    signatureHex: req.headers["x-soleur-signature"] ?? "",
    nowMs: Number(req.headers["x-soleur-timestamp"]) * 1000,
    nonceStore: new BoundedNonceStore(),
  });
}

/** Guard 1 H4: step results carry the opKey (positive control) and no credential value. */
function expectStepResultsClean(records: StepRecord[], extraValues: ReadonlyArray<string> = []): void {
  const names = records.map((r) => r.name);
  expect(names).toContain("dispatch-stage");
  expect(names).toContain("commit-run-outcome");
  const serialized = JSON.stringify(records);
  expect(serialized).toContain(PARAMS.opKey);
  for (const v of [...SIX_CREDENTIAL_VALUES, ...extraValues]) {
    expect(v.length).toBeGreaterThanOrEqual(24);
    expect(serialized.includes(v)).toBe(false);
  }
}

/** The hetzner_tunnel callback carries hashed identity only (F1, F21). */
async function hashedCallbackPayload(): Promise<Record<string, unknown>> {
  return {
    runId: PARAMS.runId,
    tenantIdHash: await tenantIdHash(PARAMS.tenantId),
    projectIdHash: await projectIdHash(PARAMS.projectId),
    stage: PARAMS.stage,
    stageAttempt: PARAMS.stageAttempt,
    executionEpoch: PARAMS.executionEpoch,
    opKey: PARAMS.opKey,
    outcome: "succeeded",
  };
}

const RECONCILE_ECHO = {
  runId: PARAMS.runId,
  executionEpoch: PARAMS.executionEpoch,
  stageAttempt: PARAMS.stageAttempt,
  workspace: "present",
};

const CALLBACK_PAYLOAD = {
  runId: PARAMS.runId,
  tenantId: PARAMS.tenantId,
  projectId: PARAMS.projectId,
  stage: PARAMS.stage,
  stageAttempt: PARAMS.stageAttempt,
  executionEpoch: PARAMS.executionEpoch,
  opKey: PARAMS.opKey,
  outcome: "succeeded",
};

describe("Guard 1 wiring: runFactoryWorkflowEntrypoint credential selection", () => {
  test("Test 12 + H4: hetzner_tunnel dispatch 524 -> reconcile; both requests carry runner Access creds and verify only with the runner HMAC", async () => {
    const telemetry = new InMemoryTelemetrySink();
    const { captured, fetcher } = scriptedFetcher((req) => {
      if (req.path === "/v1/dispatch") return new Response("edge timeout", { status: 524 });
      return signed(req, RUNNER_HMAC, 200, {
        kind: "found_completed",
        ...RECONCILE_ECHO,
        outcome: "succeeded",
        headSha: "a".repeat(40),
      });
    });
    const { step, records } = recordingStep({});
    const res = await runFactoryWorkflowEntrypoint(
      buildEnv({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
      }),
      { payload: PARAMS, timestamp: new Date(NOW_ISO) },
      step,
      { telemetry, tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
    );

    expect(res.status).toBe("succeeded");
    expect(captured.map((c) => c.path)).toEqual(["/v1/dispatch", "/v1/reconcile"]);
    for (const req of captured) {
      expect(new URL(req.url).origin).toBe("https://factory-runner-staging.soleur.ai");
      expect(req.headers["cf-access-client-id"]).toBe(RUNNER_ID);
      expect(req.headers["cf-access-client-secret"]).toBe(RUNNER_ACCESS_SECRET);
      expect(await verifyCaptured(req, RUNNER_HMAC)).toEqual({ ok: true });
      const wrong = await verifyCaptured(req, STAGING_HMAC);
      expect(wrong.ok).toBe(false);
      if (!wrong.ok) expect(wrong.reason).toBe("invalid_signature");
    }
    expectStepResultsClean(records);
  });

  test("Guard 1 H2: non-canonical runner values (interior spaces, non-ASCII printable) reach the dispatch verbatim", async () => {
    const id = "synthetic runner id with spaces 0101 llllllllllll";
    const accessValue = "synthetic-runner-zugang-ÄÖÜ-0102-mmmmmmmmmmmm";
    const hmac = "synthetic-runner-hmac-é→✓-0103-nnnnnnnnnnnn";
    const { captured, fetcher } = scriptedFetcher((req) =>
      req.path === "/v1/dispatch"
        ? signed(req, hmac, 202)
        : signed(req, hmac, 200, { kind: "found_running", ...RECONCILE_ECHO }),
    );
    const { step } = recordingStep({});
    const res = await runFactoryWorkflowEntrypoint(
      buildEnv({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
        FACTORY_RUNNER_ACCESS_CLIENT_ID: id,
        FACTORY_RUNNER_ACCESS_CLIENT_SECRET: accessValue,
        FACTORY_RUNNER_DISPATCH_HMAC_SECRET: hmac,
      }),
      { payload: PARAMS, timestamp: new Date(NOW_ISO) },
      step,
      { tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
    );
    expect(res.status).toBe("timed_out");
    // F4: the wait timeout runs one reconcile (still running) before committing timed_out.
    expect(captured.map((c) => c.path)).toEqual(["/v1/dispatch", "/v1/reconcile"]);
    for (const req of captured) {
      expect(req.headers["cf-access-client-id"]).toBe(id);
      expect(req.headers["cf-access-client-secret"]).toBe(accessValue);
      expect(await verifyCaptured(req, hmac)).toEqual({ ok: true });
    }
  });

  test("Test 27: staging_sink with a padded staging HMAC passes credentials byte-identical and never reads FACTORY_RUNNER_*", async () => {
    const paddedHmac = `${STAGING_HMAC} `;
    const env = buildEnv({ FACTORY_DISPATCH_HMAC_SECRET: paddedHmac }) as unknown as Record<string, unknown>;
    let runnerReads = 0;
    for (const name of RUNNER_VARS) {
      Object.defineProperty(env, name, {
        enumerable: true,
        get() {
          runnerReads += 1;
          return synth("runner-never-read", "0099", "z");
        },
      });
    }
    const { captured, fetcher } = scriptedFetcher((req) => signed(req, paddedHmac, 202));
    const { step } = recordingStep({ waitPayload: CALLBACK_PAYLOAD });
    const res = await runFactoryWorkflowEntrypoint(
      env as unknown as CfRuntimeEnv,
      { payload: PARAMS, timestamp: new Date(NOW_ISO) },
      step,
      { tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
    );
    expect(res.status).toBe("succeeded");
    expect(captured.length).toBe(1);
    const dispatch = captured[0]!;
    expect(dispatch.url).toBe("https://dispatch-staging.soleur.ai/v1/dispatch");
    expect(dispatch.headers["cf-access-client-id"]).toBe(STAGING_ID);
    expect(dispatch.headers["cf-access-client-secret"]).toBe(STAGING_ACCESS_SECRET);
    expect(await verifyCaptured(dispatch, paddedHmac)).toEqual({ ok: true });
    expect((await verifyCaptured(dispatch, STAGING_HMAC)).ok).toBe(false);
    expect(runnerReads).toBe(0);
  });

  test("Test 28 + H3 + H4: staging_sink regression with FACTORY_RUNNER_* set uses staging creds; saved step results hold no credential value", async () => {
    const { captured, fetcher } = scriptedFetcher((req) => signed(req, STAGING_HMAC, 202));
    const { step, records } = recordingStep({ waitPayload: CALLBACK_PAYLOAD });
    const res = await runFactoryWorkflowEntrypoint(
      buildEnv(),
      { payload: PARAMS, timestamp: new Date(NOW_ISO) },
      step,
      { tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
    );
    expect(res.status).toBe("succeeded");
    expect(captured.length).toBe(1);
    const dispatch = captured[0]!;
    expect(dispatch.headers["cf-access-client-id"]).toBe(STAGING_ID);
    expect(dispatch.headers["cf-access-client-secret"]).toBe(STAGING_ACCESS_SECRET);
    expect(await verifyCaptured(dispatch, STAGING_HMAC)).toEqual({ ok: true });
    const runnerVerify = await verifyCaptured(dispatch, RUNNER_HMAC);
    expect(runnerVerify).toEqual({ ok: false, reason: "invalid_signature" });
    expectStepResultsClean(records);
  });

  test("Test 31: runner HMAC = CALLBACK_HMAC_SECRET -> runner_bridge_config_refused with names-only extra, no request sent", async () => {
    const telemetry = new InMemoryTelemetrySink();
    const { captured, fetcher } = scriptedFetcher(() => new Response("{}", { status: 202 }));
    const { step, records } = recordingStep({});
    await expect(
      runFactoryWorkflowEntrypoint(
        buildEnv({
          FACTORY_DISPATCH_MODE: "hetzner_tunnel",
          FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
          FACTORY_RUNNER_DISPATCH_HMAC_SECRET: CALLBACK_HMAC,
        }),
        { payload: PARAMS, timestamp: new Date(NOW_ISO) },
        step,
        { telemetry, tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
      ),
    ).rejects.toMatchObject({ reason: "runner_credentials_reused", statusCode: 503 });

    expect(captured.length).toBe(0);
    expect(records.length).toBe(0);
    const refused = telemetry.events.filter((e) => e.event === "runner_bridge_config_refused");
    expect(refused.length).toBe(1);
    const evt = refused[0]!;
    expect(evt.reason).toBe("runner_credentials_reused");
    expect(evt.runId).toBe(PARAMS.runId);
    expect(evt.extra).toEqual({
      collidingVarA: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
      collidingVarB: "CALLBACK_HMAC_SECRET",
    });
    const dump = JSON.stringify(telemetry.events);
    for (const v of [...SIX_CREDENTIAL_VALUES, CALLBACK_HMAC]) {
      expect(dump.includes(v)).toBe(false);
    }
  });

  test("hetzner_tunnel with a runner member unset -> runner_bridge_config_refused naming the variable only", async () => {
    const telemetry = new InMemoryTelemetrySink();
    const { captured, fetcher } = scriptedFetcher(() => new Response("{}", { status: 202 }));
    const { step } = recordingStep({});
    await expect(
      runFactoryWorkflowEntrypoint(
        buildEnv({
          FACTORY_DISPATCH_MODE: "hetzner_tunnel",
          FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
          FACTORY_RUNNER_ACCESS_CLIENT_SECRET: undefined,
        }),
        { payload: PARAMS, timestamp: new Date(NOW_ISO) },
        step,
        { telemetry, tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
      ),
    ).rejects.toMatchObject({ reason: "runner_credentials_not_configured", statusCode: 503 });
    expect(captured.length).toBe(0);
    const refused = telemetry.events.filter((e) => e.event === "runner_bridge_config_refused");
    expect(refused.length).toBe(1);
    expect(refused[0]?.reason).toBe("runner_credentials_not_configured");
    expect(refused[0]?.extra).toEqual({ variable: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET" });
  });

  test("TD-4: a refusal carrying no safeExtra (invalid_dispatch_mode) emits runner_bridge_config_refused with no extra key", async () => {
    const telemetry = new InMemoryTelemetrySink();
    const { captured, fetcher } = scriptedFetcher(() => new Response("{}", { status: 202 }));
    const { step, records } = recordingStep({});
    await expect(
      runFactoryWorkflowEntrypoint(
        buildEnv({ FACTORY_DISPATCH_MODE: "synthetic_unknown_mode" }),
        { payload: PARAMS, timestamp: new Date(NOW_ISO) },
        step,
        { telemetry, tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
      ),
    ).rejects.toMatchObject({ reason: "invalid_dispatch_mode", statusCode: 400 });
    expect(captured.length).toBe(0);
    expect(records.length).toBe(0);
    const refused = telemetry.events.filter((e) => e.event === "runner_bridge_config_refused");
    expect(refused.length).toBe(1);
    expect(refused[0]).toEqual({
      event: "runner_bridge_config_refused",
      level: "error",
      reason: "invalid_dispatch_mode",
      surface: "workflow",
      runId: PARAMS.runId,
    });
    expect(Object.hasOwn(refused[0]!, "extra")).toBe(false);
  });

  test("P3 wiring: hetzner_tunnel dispatch 524 -> reconcile not_found -> redispatch 202 all go to the resolver-provided origin with runner credentials", async () => {
    const telemetry = new InMemoryTelemetrySink();
    const { captured, fetcher } = scriptedFetcher((_req, index) => {
      if (index === 0) return new Response("edge timeout", { status: 524 });
      if (index === 1) return signed(_req, RUNNER_HMAC, 200, { kind: "not_found", ...RECONCILE_ECHO });
      return signed(_req, RUNNER_HMAC, 202);
    });
    const { step, records } = recordingStep({ waitPayload: await hashedCallbackPayload() });
    const res = await runFactoryWorkflowEntrypoint(
      buildEnv({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
      }),
      { payload: PARAMS, timestamp: new Date(NOW_ISO) },
      step,
      { telemetry, tunnelFetcher: fetcher, runRepoOverride: await seededRepo(), nowMs: () => Date.parse(NOW_ISO) },
    );

    expect(res.status).toBe("succeeded");
    expect(res.dispatchOutcome).toEqual({ kind: "accepted", status: 202 });
    expect(captured.map((c) => c.path)).toEqual(["/v1/dispatch", "/v1/reconcile", "/v1/dispatch"]);
    expect(records.map((r) => r.name)).toContain("redispatch-stage-after-reconcile");
    for (const v of [RUNNER_ID, RUNNER_ACCESS_SECRET, RUNNER_HMAC]) {
      expect(UTF8_ENCODER.encode(v).byteLength).toBeGreaterThanOrEqual(32);
    }
    for (const req of captured) {
      expect(new URL(req.url).origin).toBe("https://factory-runner-staging.soleur.ai");
      expect(req.headers["cf-access-client-id"]).toBe(RUNNER_ID);
      expect(req.headers["cf-access-client-secret"]).toBe(RUNNER_ACCESS_SECRET);
      expect(await verifyCaptured(req, RUNNER_HMAC)).toEqual({ ok: true });
    }
    expectStepResultsClean(records);
  });
});

describe("ADR-352 F6 wiring: dispatchMode and the runner purge", () => {
  const TUNNEL = "https://factory-runner-staging.soleur.ai/v1/dispatch";
  const PURGE_BINDING = {
    create: async () => ({}),
    get: async () => ({ status: async () => ({ status: "complete" }) }),
  };

  test("toWorkerEnv: no runner URL -> no purge wiring; tunnel without binding -> misconfigured; with binding -> configured", () => {
    const telemetry = new InMemoryTelemetrySink();
    const none = toWorkerEnv(buildEnv(), { telemetry });
    expect(none.runnerPurge).toBeUndefined();
    expect(none.dispatchMode).toBe("staging_sink");
    const missing = toWorkerEnv(buildEnv({ FACTORY_RUNNER_TUNNEL_URL: TUNNEL }), { telemetry });
    expect(missing.runnerPurge).toEqual({ kind: "misconfigured", reason: "runner_purge_binding_missing" });
    const env = { ...buildEnv({ FACTORY_RUNNER_TUNNEL_URL: TUNNEL, FACTORY_DISPATCH_MODE: "hetzner_tunnel" }), RUNNER_PURGE_WORKFLOW: PURGE_BINDING } as CfRuntimeEnv;
    const configured = toWorkerEnv(env, { telemetry });
    expect(configured.runnerPurge?.kind).toBe("configured");
    expect(configured.dispatchMode).toBe("hetzner_tunnel");
    const badCreds = toWorkerEnv(buildEnv({ FACTORY_RUNNER_TUNNEL_URL: TUNNEL, FACTORY_RUNNER_DISPATCH_HMAC_SECRET: CALLBACK_HMAC }), { telemetry });
    expect(badCreds.runnerPurge).toEqual({ kind: "misconfigured", reason: "runner_credentials_reused" });
  });

  test("runRunnerPurgeWorkflowEntrypoint: signed purge to /v1/purge on the tunnel origin with runner credentials -> acknowledged", async () => {
    const hash = await tenantIdHash("tenant-alpha");
    const env = buildEnv({ FACTORY_RUNNER_TUNNEL_URL: TUNNEL });
    const store = new CloudflareR2ArtifactStore(adaptCfR2Bucket(env.ARTIFACT_BUCKET, "eu"), undefined, () => Date.parse(NOW_ISO));
    await store.installTenantTombstone("tenant-alpha");
    const { captured, fetcher } = scriptedFetcher((req) =>
      signed(req, RUNNER_HMAC, 200, { tenantIdHash: hash, erasedOps: 1, workspacesDeleted: 1 }),
    );
    const { step } = recordingStep({});
    conditionalPuts.length = 0;
    const out = await runRunnerPurgeWorkflowEntrypoint(
      env,
      { payload: { tenantIdHash: hash, deadlineMs: Date.parse(NOW_ISO) + PURGE_WORKFLOW_DEADLINE_MS }, timestamp: new Date(NOW_ISO) },
      step,
      { tunnelFetcher: fetcher, nowMs: () => Date.parse(NOW_ISO), telemetry: new InMemoryTelemetrySink() },
    );
    expect(out).toEqual({ result: "runner-acknowledged", attempts: 1 });
    expect(captured.map((c) => c.url)).toEqual(["https://factory-runner-staging.soleur.ai/v1/purge"]);
    expect(captured[0]?.headers["cf-access-client-id"]).toBe(RUNNER_ID);
    expect(await verifyCaptured(captured[0]!, RUNNER_HMAC)).toEqual({ ok: true });
    expect(captured[0]?.body).toBe(JSON.stringify({ tenantIdHash: hash }));
    // The receipt write is conditional: no receipt yet, so it may only create one.
    expect(conditionalPuts.map((c) => (c instanceof Headers ? [...c.entries()] : c))).toEqual([[["if-none-match", "*"]]]);
  });
});
