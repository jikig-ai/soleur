import "./no-network.ts";
import { describe, expect, test } from "bun:test";
import { GuardRefusalError, type RunState } from "../src/contracts.ts";
import { SupabasePostgrestRunStateRepository } from "../src/supabase-run-repo.ts";
import {
  createCfRuntimeHandler,
  resolveSupabaseRunRepo,
  runFactoryWorkflowEntrypoint,
  type CfRuntimeEnv,
} from "../src/cf-runtime.ts";
import { FakeClock, FakeR2Bucket, InMemoryTelemetrySink } from "./helpers.ts";

const SUPABASE_URL = "https://abcdefghij1234567890.supabase.co";
const SERVICE_KEY = "test-service-role-key-not-live";
const VALID_DIGEST = "a".repeat(64);
const VALID_SHA = "b".repeat(40);

function makeRunState(overrides: Partial<RunState> = {}): RunState {
  return {
    runId: "run-1",
    tenantId: "tenant-staging-synthetic",
    projectId: "proj-1",
    repoId: "repo-1",
    status: "running",
    stage: "implement",
    stageAttempt: 1,
    executionEpoch: 1,
    shipSubstate: "none",
    retryCount: 0,
    version: 1,
    updatedAtIso: "2026-12-16T00:00:00.000Z",
    ...overrides,
  };
}

describe("SupabasePostgrestRunStateRepository", () => {
  test("enforces https:// and rejects non-https URLs unless allowLoopbackHttpForTest is explicitly set", () => {
    expect(
      () =>
        new SupabasePostgrestRunStateRepository({
          supabaseUrl: "http://evil.example.com",
          serviceRoleKey: SERVICE_KEY,
        }),
    ).toThrow(GuardRefusalError);

    expect(
      () =>
        new SupabasePostgrestRunStateRepository({
          supabaseUrl: "http://127.0.0.1:54321",
          serviceRoleKey: SERVICE_KEY,
        }),
    ).toThrow(GuardRefusalError);

    const loopbackOk = new SupabasePostgrestRunStateRepository({
      supabaseUrl: "http://127.0.0.1:54321/",
      serviceRoleKey: SERVICE_KEY,
      allowLoopbackHttpForTest: true,
    });
    expect(loopbackOk).toBeDefined();
  });

  test("getRun sends PostgREST RPC with redirect:error, apikey + Bearer headers, omits null terminationReason, and throws on 5xx", async () => {
    const calls: Array<{ url: string; init: RequestInit | undefined }> = [];
    const repo = new SupabasePostgrestRunStateRepository({
      supabaseUrl: `${SUPABASE_URL}/`,
      serviceRoleKey: SERVICE_KEY,
      fetcher: {
        fetch: async (input, init) => {
          calls.push({ url: String(input), init });
          const body = JSON.parse(String(init?.body ?? "{}")) as { p_run_id: string };
          if (body.p_run_id === "run-missing") {
            return new Response("null", { status: 200, headers: { "content-type": "application/json" } });
          }
          if (body.p_run_id === "run-503") {
            return new Response(JSON.stringify({ message: "db overloaded" }), { status: 503 });
          }
          return new Response(
            JSON.stringify({
              ...makeRunState({ runId: body.p_run_id }),
              terminationReason: null,
            }),
            { status: 200, headers: { "content-type": "application/json" } },
          );
        },
      },
    });

    const found = await repo.getRun("run-1");
    expect(found).toEqual(makeRunState({ runId: "run-1" }));
    expect("terminationReason" in (found as Record<string, unknown>)).toBe(false);
    expect(calls[0]?.url).toBe(`${SUPABASE_URL}/rest/v1/rpc/factory_get_run`);
    expect(calls[0]?.init?.redirect).toBe("error");
    const hdrs = new Headers(calls[0]?.init?.headers);
    expect(hdrs.get("apikey")).toBe(SERVICE_KEY);
    expect(hdrs.get("authorization")).toBe(`Bearer ${SERVICE_KEY}`);

    expect(await repo.getRun("run-missing")).toBeNull();
    await expect(repo.getRun("run-503")).rejects.toThrow(/503/);
  });

  test("createRun, transitionRun (OCC + stale_execution_epoch), listActiveRunsByTenant, and eraseTenantState map RPC payloads", async () => {
    let version = 1;
    let epoch = 1;
    const repo = new SupabasePostgrestRunStateRepository({
      supabaseUrl: SUPABASE_URL,
      serviceRoleKey: SERVICE_KEY,
      fetcher: {
        fetch: async (input, init) => {
          const path = new URL(String(input)).pathname;
          const body = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
          if (path.endsWith("/factory_create_run")) {
            expect((body["p_run"] as Record<string, unknown>)["runId"]).toBe("run-1");
            return new Response(JSON.stringify({ ok: true, state: makeRunState() }), { status: 200 });
          }
          if (path.endsWith("/factory_transition_run")) {
            const expected = body["p_expected_version"] as number;
            const patch = body["p_patch"] as Record<string, unknown>;
            if (expected !== version) {
              return new Response(JSON.stringify({ ok: false, reason: "version_conflict" }), { status: 200 });
            }
            if (typeof patch["executionEpoch"] === "number" && patch["executionEpoch"] < epoch) {
              return new Response(JSON.stringify({ ok: false, reason: "stale_execution_epoch" }), { status: 200 });
            }
            version += 1;
            if (typeof patch["executionEpoch"] === "number") epoch = patch["executionEpoch"];
            return new Response(
              JSON.stringify({
                ok: true,
                state: makeRunState({ version, executionEpoch: epoch, status: "succeeded" }),
              }),
              { status: 200 },
            );
          }
          if (path.endsWith("/factory_list_active_runs_by_tenant")) {
            expect(body["p_tenant_id"]).toBe("tenant-staging-synthetic");
            expect(body["p_limit"]).toBe(100);
            return new Response(JSON.stringify([makeRunState({ runId: "run-a" }), makeRunState({ runId: "run-b" })]), {
              status: 200,
            });
          }
          if (path.endsWith("/factory_can_erase_tenant")) {
            expect(body["p_tenant_id"]).toBe("tenant-staging-synthetic");
            return new Response(JSON.stringify(true), { status: 200 });
          }
          if (path.endsWith("/factory_erase_tenant_state")) {
            expect(body["p_user_id"]).toBeNull();
            expect(body["p_erase_tenant"]).toBe(true);
            return new Response(
              JSON.stringify({
                scrubbedApprovals: 0,
                expiredApprovals: 0,
                deletedRuns: 2,
                deletedApprovals: 1,
                deletedIntents: 1,
                tenantErased: true,
              }),
              { status: 200 },
            );
          }
          return new Response("not found", { status: 404 });
        },
      },
    });

    await repo.createRun(makeRunState());
    const ok = await repo.transitionRun("run-1", 1, { status: "succeeded", executionEpoch: 2 });
    expect(ok.ok).toBe(true);
    if (ok.ok) expect(ok.state.version).toBe(2);

    const conflict = await repo.transitionRun("run-1", 1, { status: "failed" });
    expect(conflict).toEqual({ ok: false, reason: "version_conflict" });

    const stale = await repo.transitionRun("run-1", 2, { executionEpoch: 1 });
    expect(stale).toEqual({ ok: false, reason: "stale_execution_epoch" });

    const active = await repo.listActiveRunsByTenant("tenant-staging-synthetic");
    expect(active.map((r) => r.runId)).toEqual(["run-a", "run-b"]);

    const canErase = await repo.canEraseTenant("tenant-staging-synthetic");
    expect(canErase).toBe(true);

    const erased = await repo.eraseTenantState("tenant-staging-synthetic");
    expect(erased).toEqual({ deletedRuns: 2, deletedApprovals: 1, deletedIntents: 1 });
  });

  test("fails closed when eraseTenantState returns tenantErased: false, listActiveRunsByTenant returns wrong tenant, or RPC returns invalid JSON", async () => {
    const telemetry = new InMemoryTelemetrySink();
    const refusedRepo = new SupabasePostgrestRunStateRepository({
      supabaseUrl: SUPABASE_URL,
      serviceRoleKey: SERVICE_KEY,
      telemetry,
      fetcher: {
        fetch: async (input) => {
          const path = new URL(String(input)).pathname;
          if (path.endsWith("/factory_erase_tenant_state")) {
            return new Response(
              JSON.stringify({
                scrubbedApprovals: 0,
                expiredApprovals: 0,
                deletedRuns: 0,
                deletedApprovals: 0,
                deletedIntents: 0,
                tenantErased: false,
              }),
              { status: 200 },
            );
          }
          if (path.endsWith("/factory_list_active_runs_by_tenant")) {
            return new Response(JSON.stringify([makeRunState({ tenantId: "other-tenant" })]), { status: 200 });
          }
          if (path.endsWith("/factory_get_run")) {
            return new Response("not-json{", { status: 200 });
          }
          return new Response("not found", { status: 404 });
        },
      },
    });

    await expect(refusedRepo.eraseTenantState("tenant-staging-synthetic")).rejects.toThrow(/refused tenant erasure/);
    await expect(refusedRepo.listActiveRunsByTenant("tenant-staging-synthetic")).rejects.toThrow(/cross_tenant_mismatch/);
    await expect(refusedRepo.getRun("run-1")).rejects.toThrow(/invalid JSON/);
    expect(telemetry.events.some((e) => e.reason === "supabase_invalid_json")).toBe(true);

    // Half-configured and malformed FACTORY_SUPABASE_* fail closed cleanly without crashing /health.
    expect(resolveSupabaseRunRepo({ FACTORY_SUPABASE_URL: SUPABASE_URL })).toBeUndefined();
    expect(resolveSupabaseRunRepo({ FACTORY_SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY })).toBeUndefined();
    const badUrlTelemetry = new InMemoryTelemetrySink();
    expect(
      resolveSupabaseRunRepo(
        { FACTORY_SUPABASE_URL: "http://insecure.supabase.co", FACTORY_SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY },
        { telemetry: badUrlTelemetry },
      ),
    ).toBeUndefined();
    expect(badUrlTelemetry.events.some((e) => e.event === "run_repo_misconfigured")).toBe(true);
  });

  test("ADR-309 approval lifecycle RPCs (createApproval, decideApproval, invalidateOnHeadShaChange, consumeApprovalAndCreateIntent, transitionActionIntent)", async () => {
    const repo = new SupabasePostgrestRunStateRepository({
      supabaseUrl: SUPABASE_URL,
      serviceRoleKey: SERVICE_KEY,
      fetcher: {
        fetch: async (input, init) => {
          const path = new URL(String(input)).pathname;
          const reqBody = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
          if (path.endsWith("/factory_create_approval")) {
            expect((reqBody["p_approval"] as Record<string, unknown>)["approvalId"]).toBe("appr-1");
            return new Response(
              JSON.stringify({
                ok: true,
                approval: {
                  approvalId: "appr-1",
                  tenantId: "tenant-staging-synthetic",
                  projectId: "proj-1",
                  runId: "run-1",
                  approvalType: "implementation",
                  status: "pending",
                  artifactDigest: VALID_DIGEST,
                  headSha: VALID_SHA,
                  policyVersion: "v1",
                  requestedBy: "user-1",
                  approvedBy: null,
                  approvedAtIso: null,
                  consumedAtIso: null,
                  expiresAtIso: "2026-12-17T00:00:00.000Z",
                  revokedAtIso: null,
                },
              }),
              { status: 200 },
            );
          }
          if (path.endsWith("/factory_decide_approval")) {
            return new Response(
              JSON.stringify({
                ok: true,
                approval: {
                  approvalId: "appr-1",
                  tenantId: "tenant-staging-synthetic",
                  projectId: "proj-1",
                  runId: "run-1",
                  approvalType: "implementation",
                  status: "approved",
                  artifactDigest: VALID_DIGEST,
                  headSha: VALID_SHA,
                  policyVersion: "v1",
                  requestedBy: "user-1",
                  approvedBy: "owner-1",
                  approvedAtIso: "2026-12-16T01:00:00.000Z",
                  consumedAtIso: null,
                  expiresAtIso: "2026-12-17T00:00:00.000Z",
                  revokedAtIso: null,
                },
              }),
              { status: 200 },
            );
          }
          if (path.endsWith("/factory_invalidate_approvals_on_head_sha_change")) {
            return new Response(JSON.stringify({ ok: true, invalidatedCount: 1 }), { status: 200 });
          }
          if (path.endsWith("/factory_consume_approval_and_create_intent")) {
            return new Response(
              JSON.stringify({
                ok: true,
                intent: {
                  operationId: "op-1",
                  approvalId: "appr-1",
                  tenantId: "tenant-staging-synthetic",
                  projectId: "proj-1",
                  runId: "run-1",
                  actionType: "merge_pr",
                  artifactDigest: VALID_DIGEST,
                  headSha: VALID_SHA,
                  policyVersion: "v1",
                  status: "pending",
                  fencingSeq: 7,
                  guardEpoch: 2,
                  createdAtIso: "2026-12-16T01:05:00.000Z",
                },
              }),
              { status: 200 },
            );
          }
          if (path.endsWith("/factory_transition_action_intent")) {
            return new Response(
              JSON.stringify({
                ok: true,
                idempotentReplay: true,
                intent: {
                  operationId: "op-1",
                  approvalId: "appr-1",
                  tenantId: "tenant-staging-synthetic",
                  projectId: "proj-1",
                  runId: "run-1",
                  actionType: "merge_pr",
                  status: "reconciled",
                  fencingSeq: 7,
                  guardEpoch: 2,
                },
              }),
              { status: 200 },
            );
          }
          return new Response("not found", { status: 404 });
        },
      },
    });

    const created = await repo.createApproval({
      approvalId: "appr-1",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-1",
      runId: "run-1",
      approvalType: "implementation",
      artifactDigest: VALID_DIGEST,
      headSha: VALID_SHA,
      policyVersion: "v1",
      requestedBy: "user-1",
      expiresAtIso: "2026-12-17T00:00:00.000Z",
    });
    expect(created.ok).toBe(true);

    const decided = await repo.decideApproval("appr-1", "approved", "owner-1");
    expect(decided.ok).toBe(true);

    const inv = await repo.invalidateOnHeadShaChange("run-1", "c".repeat(40));
    expect(inv).toEqual({ ok: true, invalidatedCount: 1 });

    const consumed = await repo.consumeApprovalAndCreateIntent({
      approvalId: "appr-1",
      operationId: "op-1",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-1",
      runId: "run-1",
      approvalType: "implementation",
      actionType: "merge_pr",
      artifactDigest: VALID_DIGEST,
      headSha: VALID_SHA,
      policyVersion: "v1",
      fencingSeq: 7,
      guardEpoch: 2,
    });
    expect(consumed.ok).toBe(true);

    const tr = await repo.transitionActionIntent("op-1", "reconciled", 7, 2);
    expect(tr.ok).toBe(true);
    if (tr.ok) expect(tr.idempotentReplay).toBe(true);
  });
});

describe("cf-runtime fail-closed wiring (stub runRepo removed)", () => {
  function buildCfEnv(overrides: Partial<CfRuntimeEnv> = {}): CfRuntimeEnv {
    const clock = new FakeClock("2026-12-16T00:00:00.000Z");
    const bucket = new FakeR2Bucket(clock);
    const inboxNs: CfRuntimeEnv["CALLBACK_INBOX_DO"] = {
      jurisdiction: () => ({
        idFromName: (name) => ({ name }),
        get: () => ({ fetch: async () => new Response(JSON.stringify({ ok: true }), { status: 200 }) }),
      }),
    };
    return {
      WORKER_ORIGIN: "https://soleur-factory-orchestrator-staging.soleur.workers.dev",
      CALLBACK_HMAC_SECRET: "callback-secret-32-chars-minimum",
      FACTORY_DISPATCH_HMAC_SECRET: "dispatch-secret-32-chars-minimum",
      MAIN_GUARD_INTERNAL_SECRET: "internal-secret-32-chars-minimum",
      PRIVACY_HMAC_SECRET: "privacy-secret-32-chars-minimum",
      REPAIR_ATTESTATION_SECRET: "repair-secret-32-chars-minimum",
      FACTORY_STAGING_DISPATCH_URL: "https://dispatch-staging.soleur.ai/v1/dispatch",
      FACTORY_STAGING_ACCESS_CLIENT_ID: "cf-id",
      FACTORY_STAGING_ACCESS_CLIENT_SECRET: "cf-secret",
      MAIN_GUARD_DO: {
        idFromName: (name) => ({ name }),
        get: () => ({ fetch: async () => new Response("{}", { status: 200 }) }),
      },
      CALLBACK_INBOX_DO: inboxNs,
      FACTORY_WORKFLOW: {
        create: async (opts) => ({
          id: opts.id,
          sendEvent: async () => {},
          terminate: async () => {},
        }),
        get: async (id) => ({
          id,
          sendEvent: async () => {},
          terminate: async () => {},
        }),
      },
      ARTIFACT_BUCKET: {
        put: async (k, v, options) => {
          if (options?.onlyIf !== undefined) throw new Error("this stub does not model onlyIf");
          return bucket.put(k, v);
        },
        get: (k) => bucket.get(k),
        delete: (k) => bucket.delete(k),
        list: (o) => bucket.list(o),
      },
      COMPOUNDING_QUEUE: {
        send: async () => {},
      },
      ...overrides,
    };
  }

  test("returns undefined runRepo when FACTORY_SUPABASE_* bindings are absent, keeping /health 200 while workflow fails closed with run_repo_not_configured", async () => {
    const env = buildCfEnv();
    expect(resolveSupabaseRunRepo(env)).toBeUndefined();

    const handler = createCfRuntimeHandler(env);
    const health = await handler.fetch(
      new Request(`${env.WORKER_ORIGIN}/health`, { method: "GET" }),
    );
    expect(health.status).toBe(200);

    await expect(
      runFactoryWorkflowEntrypoint(
        env,
        {
          payload: {
            runId: "run-1",
            tenantId: "tenant-staging-synthetic",
            projectId: "proj-1",
            repoId: "repo-1",
            stage: "implement",
            stageAttempt: 1,
            executionEpoch: 1,
            opKey: "run-1:implement:1",
            timeoutMs: 60_000,
          },
          timestamp: new Date("2026-12-16T00:00:00.000Z"),
        },
        {
          do: async (_name, fn) => fn(),
          sleep: async () => undefined,
          waitForEvent: async () => {
            throw new Error("should not reach waitForEvent");
          },
        },
      ),
    ).rejects.toMatchObject({ reason: "run_repo_not_configured", statusCode: 503 });
  });
});
