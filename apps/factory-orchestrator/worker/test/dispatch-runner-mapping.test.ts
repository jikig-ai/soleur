import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import {
  CloudflareOrchestratorAdapter,
  FactoryRunWorkflow,
  checkHetznerTunnelIngress,
  type DispatchMode,
  type ExternalReconcilePort,
  type ExternalReconcileResult,
  type FactoryRunParams,
} from "../src/workflow.ts";
import { MAX_HETZNER_TUNNEL_STAGE_TIMEOUT_MS } from "../src/contracts.ts";
import { RUNNER_TELEMETRY_EVENTS } from "../src/telemetry.ts";
import { projectIdHash, tenantIdHash } from "../../contract/canonical-hmac.ts";
import {
  DISPATCH_503_BACKOFF_SEC,
  DISPATCH_RETRY_ATTEMPT_BUDGET,
  RUNNER_MAX_TIMEOUT_MS,
  WORKFLOW_STEP_BUDGET,
} from "../../contract/runner-wire.ts";
import {
  FakeClock,
  FakeWorkflowRuntime,
  InMemoryRunStateRepository,
  InMemoryTelemetrySink,
  requestHeaderMap,
  signedRunnerResponse,
  type SignableRequest,
} from "./helpers.ts";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

/**
 * ADR-352 dispatch mapping in FactoryRunWorkflow: the step-wrapped retry loops owned by
 * `dispatchWithRetries` (503 F3, 429, attempt_in_flight), the terminal kinds, the F2 reconcile
 * binding, the F4 reconcile after a wait timeout, and the hetzner_tunnel ingress rules (D11, F21).
 */

const SECRET = ["synthetic", "runner-dispatch-hmac", "0901", "c".repeat(12)].join("-");
const NOW_ISO = "2026-12-20T12:00:00.000Z";
const PARAMS: FactoryRunParams = {
  runId: "run-map-001",
  tenantId: "tenant-map",
  projectId: "proj-map",
  repoId: "repo-map",
  stage: "implement",
  stageAttempt: 1,
  executionEpoch: 2,
  opKey: "run-map-001:implement:1:2",
  timeoutMs: 600_000,
};

type Answer = (req: SignableRequest) => Response | Promise<Response>;

const signed = (status: number, fields: Record<string, unknown> = {}): Answer => (req) =>
  signedRunnerResponse({ request: req, secret: SECRET, status, fields });
const plain = (status: number, body = "{}", headers: Record<string, string> = {}): Answer => () =>
  new Response(body, { status, headers: { "content-type": "application/json", ...headers } });
const code503 = (code: string): Answer => plain(503, JSON.stringify({ code }));

interface RunOptions {
  readonly params?: FactoryRunParams;
  readonly reconcile?: ReadonlyArray<ExternalReconcileResult>;
  readonly callback?: Record<string, unknown>;
  readonly timeoutWait?: boolean;
  readonly mode?: DispatchMode;
  readonly isTenantErased?: () => Promise<boolean>;
}

async function run(answers: ReadonlyArray<Answer>, opts: RunOptions = {}) {
  const params = opts.params ?? PARAMS;
  const clock = new FakeClock(NOW_ISO);
  const runtime = new FakeWorkflowRuntime(clock);
  runtime.autoTimeoutOnUnbufferedWait = opts.timeoutWait ?? opts.callback === undefined;
  const runRepo = new InMemoryRunStateRepository();
  const telemetry = new InMemoryTelemetrySink();
  await runRepo.createRun({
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
    updatedAtIso: NOW_ISO,
  });
  await runtime.create({ id: params.runId, params: {}, jurisdiction: "eu" });
  if (opts.callback !== undefined) {
    await (await runtime.get(params.runId)).sendEvent({ type: "stage-completed", payload: opts.callback });
  }
  let fetches = 0;
  const reconcileQueue = [...(opts.reconcile ?? [])];
  let reconcileCalls = 0;
  const reconciler: ExternalReconcilePort | undefined =
    opts.reconcile === undefined
      ? undefined
      : {
          async reconcileByOpKey() {
            reconcileCalls += 1;
            return reconcileQueue.shift() ?? { kind: "probe_error", reason: "script_exhausted" };
          },
        };
  const wf = new FactoryRunWorkflow({
    tunnelFetcher: {
      async fetch(input, init) {
        const answer = answers[fetches];
        fetches += 1;
        if (answer === undefined) throw new Error(`unexpected dispatch #${fetches}`);
        const req = typeof input === "string" ? new Request(input, init) : input;
        return answer({ url: req.url, headers: requestHeaderMap(req) });
      },
    },
    dispatchUrl: "https://factory-runner-staging.soleur.ai/v1/dispatch",
    accessClientId: "id",
    accessClientSecret: "secret",
    hmacSecret: SECRET,
    runRepo,
    telemetry,
    ...(reconciler !== undefined ? { reconciler } : {}),
    ...(opts.isTenantErased !== undefined ? { isTenantErased: opts.isTenantErased } : {}),
    nowMs: () => clock.nowMs(),
    dispatchMode: opts.mode ?? "hetzner_tunnel",
  });
  const step = runtime.createStepForInstance(params.runId);
  const result = await wf.run(params, step);
  return {
    result,
    persisted: await runRepo.getRun(params.runId),
    telemetry,
    runtime,
    fetches: () => fetches,
    reconcileCalls: () => reconcileCalls,
    replay: () => wf.run(params, step),
  };
}

async function hashedSucceeded(): Promise<Record<string, unknown>> {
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

describe("F3: 503 retry loop (15/30/60/120/120 s) inside named step pairs", () => {
  test("five 503 nonce_store_fresh then a signed 202 -> accepted; sleeps and step names are exact; replay re-fetches nothing", async () => {
    const r = await run([...Array.from({ length: 5 }, () => code503("nonce_store_fresh")), signed(202)], {
      callback: await hashedSucceeded(),
    });
    expect(r.result.status).toBe("succeeded");
    expect(r.result.dispatchOutcome).toEqual({ kind: "accepted", status: 202 });
    expect(r.runtime.sleptSteps.map((s) => [s.stepName, s.durationMs])).toEqual(
      DISPATCH_503_BACKOFF_SEC.map((sec, i) => [`dispatch-stage-nonce_store_fresh-backoff-${i + 1}`, sec * 1000]),
    );
    const doSteps = r.runtime.executedSteps.map((s) => s.stepName).filter((n) => n.startsWith("dispatch-stage"));
    expect(doSteps).toContain("dispatch-stage-nonce_store_fresh-retry-5");
    expect(r.fetches()).toBe(6);
    await r.replay();
    expect(r.fetches()).toBe(6);
  });

  test("six 503 state_store_unavailable -> terminal dispatch_retryable_upstream after five retries", async () => {
    const r = await run(Array.from({ length: 6 }, () => code503("state_store_unavailable")));
    expect(r.result.status).toBe("failed");
    expect(r.result.dispatchOutcome).toEqual({ kind: "retryable_upstream", status: 503 });
    expect(r.persisted?.terminationReason).toBe("dispatch_retryable_upstream");
    expect(r.fetches()).toBe(6);
  });
});

describe("429 runner_busy: Retry-After clamped to [15, 300] s within the stage deadline", () => {
  test("Retry-After 3 sleeps 15 s, Retry-After 900 sleeps 300 s, then a signed 202 is accepted", async () => {
    const r = await run([plain(429, "{}", { "retry-after": "3" }), plain(429, "{}", { "retry-after": "900" }), signed(202)], {
      callback: await hashedSucceeded(),
    });
    expect(r.result.status).toBe("succeeded");
    expect(r.runtime.sleptSteps.map((s) => s.durationMs)).toEqual([15_000, 300_000]);
  });

  test("busy past the stage deadline -> terminal dispatch_runner_busy_exhausted with its dedicated event", async () => {
    const params = { ...PARAMS, timeoutMs: 240_000 };
    const r = await run(Array.from({ length: 3 }, () => plain(429, "{}", { "retry-after": "120" })), { params });
    expect(r.result.dispatchOutcome).toEqual({ kind: "runner_busy_exhausted", status: 429 });
    expect(r.persisted?.terminationReason).toBe("dispatch_runner_busy_exhausted");
    expect(r.telemetry.events.some((e) => e.event === "dispatch_runner_busy_exhausted")).toBe(true);
    expect(r.fetches()).toBe(3);
  });
});

describe("409 attempt_in_flight: backoff from 15 s, terminal on exhaustion", () => {
  test("in flight twice then accepted", async () => {
    const r = await run([signed(409, { code: "attempt_in_flight" }), signed(409, { code: "attempt_in_flight" }), signed(202)], {
      callback: await hashedSucceeded(),
    });
    expect(r.result.status).toBe("succeeded");
    expect(r.runtime.sleptSteps.map((s) => s.durationMs)).toEqual([15_000, 30_000]);
  });

  test("in flight past the deadline -> terminal dispatch_attempt_in_flight with its dedicated event", async () => {
    const params = { ...PARAMS, timeoutMs: 130_000 };
    const r = await run(Array.from({ length: 4 }, () => signed(409, { code: "attempt_in_flight" })), { params });
    expect(r.persisted?.terminationReason).toBe("dispatch_attempt_in_flight");
    expect(r.telemetry.events.some((e) => e.event === "dispatch_attempt_in_flight")).toBe(true);
  });
});

describe("terminal dispatch kinds", () => {
  for (const [label, answer, reason] of [
    ["422 tenant_not_admitted", signed(422, { code: "tenant_not_admitted" }), "dispatch_tenant_not_admitted"],
    ["400 stage_timeout_exceeds_runner_cap", signed(400, { code: "stage_timeout_exceeds_runner_cap" }), "dispatch_stage_timeout_exceeds_runner_cap"],
    ["409 stale_execution_epoch", signed(409, { code: "stale_execution_epoch" }), "dispatch_stale_epoch_rejected"],
    ["unsigned 202", plain(202), "dispatch_response_signature_invalid"],
    ["530 no connector", plain(530), "dispatch_unexpected_status"],
    ["unsigned 400", plain(400, JSON.stringify({ code: "invalid_envelope" })), "dispatch_unexpected_status"],
  ] as const) {
    test(`${label} -> failed / ${reason} after one fetch`, async () => {
      const r = await run([answer]);
      expect(r.result.status).toBe("failed");
      expect(r.persisted?.terminationReason).toBe(reason);
      expect(r.fetches()).toBe(1);
    });
  }

  test("409 duplicate_in_flight keeps waiting for the callback", async () => {
    const r = await run([signed(409, { code: "duplicate_in_flight" })], { callback: await hashedSucceeded() });
    expect(r.result.status).toBe("succeeded");
  });
});

describe("F9 + F2 reconcile handling", () => {
  test("502 -> reconcile not_found -> redispatch 202 through the same loop", async () => {
    const r = await run([plain(502), signed(202)], {
      reconcile: [{ kind: "not_found", opKey: PARAMS.opKey }],
      callback: await hashedSucceeded(),
    });
    expect(r.result.status).toBe("succeeded");
    expect(r.result.reconcileResult?.kind).toBe("not_found");
    expect(r.runtime.executedSteps.map((s) => s.stepName)).toContain("redispatch-stage-after-reconcile");
  });

  test("redispatch 503s use the redispatch prefix and the same backoff", async () => {
    const r = await run([plain(524), code503("nonce_store_fresh"), signed(202)], {
      reconcile: [{ kind: "not_found", opKey: PARAMS.opKey }],
      callback: await hashedSucceeded(),
    });
    expect(r.result.status).toBe("succeeded");
    expect(r.runtime.sleptSteps.map((s) => s.stepName)).toEqual(["redispatch-stage-after-reconcile-nonce_store_fresh-backoff-1"]);
  });

  test("earlier_attempt_active is never committed: the dispatch is retried after the 15 s floor", async () => {
    const r = await run([plain(524), signed(202)], {
      reconcile: [{ kind: "earlier_attempt_active", opKey: PARAMS.opKey }],
      callback: await hashedSucceeded(),
    });
    expect(r.result.status).toBe("succeeded");
    expect(r.runtime.sleptSteps.map((s) => s.durationMs)).toEqual([15_000]);
  });

  test("stale_epoch_rejected from reconcile is terminal", async () => {
    const r = await run([plain(524)], { reconcile: [{ kind: "stale_epoch_rejected", opKey: PARAMS.opKey }] });
    expect(r.persisted?.terminationReason).toBe("reconcile_stale_epoch_rejected");
  });

  test("F3: reconcile store_unavailable is retried in named steps, then probe_error", async () => {
    const unavailable: ExternalReconcileResult = { kind: "store_unavailable", code: "state_store_unavailable" };
    const r = await run([plain(524)], { reconcile: Array.from({ length: 6 }, () => unavailable) });
    expect(r.reconcileCalls()).toBe(6);
    expect(r.persisted?.terminationReason).toBe("reconcile_probe_error");
    expect(r.runtime.sleptSteps.map((s) => s.stepName)[0]).toBe("reconcile-stage-by-opkey-state_store_unavailable-backoff-1");
  });

  test("reconcile found_completed failed with reason timeout -> timed_out / stage_timeout", async () => {
    const r = await run([plain(524)], {
      reconcile: [{ kind: "found_completed", opKey: PARAMS.opKey, outcome: "failed", reason: "timeout" }],
    });
    expect(r.result.status).toBe("timed_out");
    expect(r.persisted?.terminationReason).toBe("stage_timeout");
  });

  test("reconcile runner_claimed_tenant_erased cancels only when the Worker tombstone confirms", async () => {
    const claim: ExternalReconcileResult = { kind: "runner_claimed_tenant_erased", opKey: PARAMS.opKey };
    let reads = 0;
    const confirmed = await run([plain(524)], {
      reconcile: [claim],
      isTenantErased: async () => (reads += 1) > 1,
    });
    expect(confirmed.result.status).toBe("cancelled");
    const unconfirmed = await run([plain(524)], { reconcile: [claim], isTenantErased: async () => false });
    expect(unconfirmed.persisted?.terminationReason).toBe("reconcile_probe_error");
  });
});

describe("F4: hetzner_tunnel wait timeout runs one reconcile before committing timed_out", () => {
  test("bound found_completed succeeded commits succeeded", async () => {
    const r = await run([signed(202)], {
      reconcile: [{ kind: "found_completed", opKey: PARAMS.opKey, outcome: "succeeded", headSha: "a".repeat(40) }],
      timeoutWait: true,
    });
    expect(r.result.status).toBe("succeeded");
    expect(r.runtime.executedSteps.map((s) => s.stepName)).toContain("reconcile-after-wait-timeout");
  });

  test("found_running commits timed_out; staging_sink never reconciles after the wait", async () => {
    const running = await run([signed(202)], { reconcile: [{ kind: "found_running", opKey: PARAMS.opKey }], timeoutWait: true });
    expect(running.result.status).toBe("timed_out");
    const sink = await run([signed(202)], {
      reconcile: [{ kind: "found_completed", opKey: PARAMS.opKey, outcome: "succeeded" }],
      timeoutWait: true,
      mode: "staging_sink",
    });
    expect(sink.result.status).toBe("timed_out");
    expect(sink.reconcileCalls()).toBe(0);
  });
});

describe("D11 / F21 hetzner_tunnel ingress", () => {
  test("checkHetznerTunnelIngress: cap, floor, explicit opKey, tenant-embedding identifiers", () => {
    expect(MAX_HETZNER_TUNNEL_STAGE_TIMEOUT_MS).toBe(RUNNER_MAX_TIMEOUT_MS);
    expect(checkHetznerTunnelIngress(PARAMS)).toEqual({ ok: true });
    expect(checkHetznerTunnelIngress({ ...PARAMS, timeoutMs: RUNNER_MAX_TIMEOUT_MS + 1 })).toMatchObject({
      ok: false,
      reason: "timeout_ms_exceeds_hetzner_tunnel_cap",
    });
    expect(checkHetznerTunnelIngress({ ...PARAMS, timeoutMs: 119_999 })).toMatchObject({ ok: false, field: "timeoutMs" });
    const { opKey: _drop, ...noOpKey } = PARAMS;
    expect(checkHetznerTunnelIngress(noOpKey)).toMatchObject({ ok: false, reason: "op_key_required" });
    expect(checkHetznerTunnelIngress({ ...PARAMS, runId: `${PARAMS.tenantId}-run` })).toMatchObject({
      ok: false,
      reason: "identifier_embeds_tenant",
    });
  });

  test("the Workflow commits failed with the ingress reason and never dispatches", async () => {
    const r = await run([], { params: { ...PARAMS, timeoutMs: 82_800_001 } });
    expect(r.persisted?.terminationReason).toBe("timeout_ms_exceeds_hetzner_tunnel_cap");
    expect(r.fetches()).toBe(0);
    expect(r.telemetry.events.some((e) => e.event === "timeout_ms_exceeds_hetzner_tunnel_cap")).toBe(true);
  });

  test("CloudflareOrchestratorAdapter.startRun refuses before creating an instance", async () => {
    const clock = new FakeClock(NOW_ISO);
    const runtime = new FakeWorkflowRuntime(clock);
    const adapter = new CloudflareOrchestratorAdapter(runtime, "eu", new InMemoryTelemetrySink(), undefined, () => clock.nowMs(), "hetzner_tunnel");
    await expect(adapter.startRun({ ...PARAMS, timeoutMs: 60_000 })).rejects.toMatchObject({ reason: "invalid_envelope_value" });
    await expect(adapter.startRun({ ...PARAMS, timeoutMs: 82_800_001 })).rejects.toMatchObject({
      reason: "timeout_ms_exceeds_hetzner_tunnel_cap",
    });
    expect(runtime.createdParams.size).toBe(0);
    const staging = new CloudflareOrchestratorAdapter(runtime, "eu");
    await staging.startRun({ ...PARAMS, timeoutMs: 60_000 });
    expect(runtime.createdParams.size).toBe(1);
  });
});

describe("tombstone pre-check and step budget", () => {
  test("the tombstone is re-read inside every dispatch attempt step", async () => {
    let reads = 0;
    const r = await run([code503("nonce_store_fresh"), code503("nonce_store_fresh"), signed(202)], {
      callback: await hashedSucceeded(),
      isTenantErased: async () => {
        reads += 1;
        return false;
      },
    });
    expect(r.result.status).toBe("succeeded");
    expect(reads).toBeGreaterThanOrEqual(3);
  });

  test("the shared retry budget caps a 23 h attempt_in_flight loop inside WORKFLOW_STEP_BUDGET", async () => {
    const params = { ...PARAMS, timeoutMs: RUNNER_MAX_TIMEOUT_MS };
    const answers = Array.from({ length: DISPATCH_RETRY_ATTEMPT_BUDGET + 1 }, () => signed(409, { code: "attempt_in_flight" }));
    const r = await run(answers, { params });
    expect(r.fetches()).toBe(DISPATCH_RETRY_ATTEMPT_BUDGET + 1);
    expect(r.persisted?.terminationReason).toBe("dispatch_attempt_in_flight");
    // One site's worst case, doubled for the redispatch site, plus the fixed steps.
    expect(2 * r.runtime.executedSteps.length + 8).toBeLessThan(WORKFLOW_STEP_BUDGET);
  });

  test("every RUNNER_TELEMETRY_EVENTS name is emitted by Worker source", () => {
    const srcDir = join(import.meta.dir, "..", "src");
    const code = readdirSync(srcDir)
      .filter((f) => f.endsWith(".ts") && f !== "telemetry.ts")
      .map((f) => readFileSync(join(srcDir, f), "utf8"))
      .join("\n");
    for (const name of RUNNER_TELEMETRY_EVENTS) {
      const literal = code.includes(`"${name}"`) || (name.startsWith("dispatch_") && code.includes("`dispatch_${outcome.kind}`"));
      expect({ name, literal }).toEqual({ name, literal: true });
    }
  });
});
