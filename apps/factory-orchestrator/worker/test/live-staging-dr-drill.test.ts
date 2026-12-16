import "./no-network.ts";
import { describe, expect, test } from "bun:test";
import { GuardRefusalError } from "../src/contracts.ts";
import {
  ALLOWED_STAGING_ACCOUNT_ID,
  FORBIDDEN_KEYWARD_ACCOUNT_ID,
  FORBIDDEN_LEGACY_ACCOUNT_ID,
} from "../scripts/live-staging-smoke.ts";
import {
  assertStagingDrDrillSafe,
  runStagingDrDrill,
  type StagingDrDrillDeps,
} from "../scripts/live-staging-dr-drill.ts";
import { FakeClock } from "./helpers.ts";

const VALID_ENV = {
  CF_ACCOUNT_ID: ALLOWED_STAGING_ACCOUNT_ID,
  FACTORY_WORKER_URL: "https://soleur-factory-orchestrator-staging.soleur.workers.dev",
  FACTORY_STAGING_DISPATCH_URL: "https://dispatch-staging.soleur.ai/v1/dispatch",
  FACTORY_SUPABASE_URL: "https://abcdefghij1234567890.supabase.co",
  FACTORY_DR_TENANT_ID: "tenant-staging-dr-20261216",
};

describe("live-staging-dr-drill safety allowlist", () => {
  test("refuses bare execution without --live, Keyward/legacy accounts, prod hosts, trailing dot, and non-synthetic tenants", () => {
    expect(() => assertStagingDrDrillSafe([], VALID_ENV)).toThrow(GuardRefusalError);
    expect(() =>
      assertStagingDrDrillSafe(["--live"], { ...VALID_ENV, CF_ACCOUNT_ID: FORBIDDEN_KEYWARD_ACCOUNT_ID }),
    ).toThrow(GuardRefusalError);
    expect(() =>
      assertStagingDrDrillSafe(["--live"], { ...VALID_ENV, CF_ACCOUNT_ID: FORBIDDEN_LEGACY_ACCOUNT_ID }),
    ).toThrow(GuardRefusalError);
    expect(() =>
      assertStagingDrDrillSafe(["--live"], { ...VALID_ENV, FACTORY_STAGING_DISPATCH_URL: "https://deploy.soleur.ai./v1/dispatch" }),
    ).toThrow(GuardRefusalError);
    expect(() =>
      assertStagingDrDrillSafe(["--live"], { ...VALID_ENV, FACTORY_WORKER_URL: "https://app.soleur.ai" }),
    ).toThrow(GuardRefusalError);
    expect(() =>
      assertStagingDrDrillSafe(["--live"], { ...VALID_ENV, FACTORY_DR_TENANT_ID: "real-customer-tenant" }),
    ).toThrow(GuardRefusalError);
    expect(() =>
      assertStagingDrDrillSafe(["--live"], {
        ...VALID_ENV,
        PROD_SUPABASE_PROJECT_REF: "abcdefghij1234567890",
      }),
    ).toThrow(GuardRefusalError);

    const safe = assertStagingDrDrillSafe(["--live"], VALID_ENV);
    expect(safe.accountId).toBe(ALLOWED_STAGING_ACCOUNT_ID);
    expect(safe.tenantId).toBe("tenant-staging-dr-20261216");
  });
});

describe("runStagingDrDrill 7-check ADR-344 §2.3 harness", () => {
  function buildMockDeps(opts: {
    readonly clockStepMs?: number;
    readonly badHmacStatus?: number;
    readonly erasedCallbackStatus?: number;
  } = {}): { readonly deps: StagingDrDrillDeps; readonly cleaned: { count: number } } {
    const clock = new FakeClock("2026-12-16T00:00:00.000Z");
    const stepMs = opts.clockStepMs ?? 500;
    const cleaned = { count: 0 };
    const runs = new Map<string, { version: number; executionEpoch: number; status: string }>();
    let intentReconciled = false;

    const deps: StagingDrDrillDeps = {
      workerOrigin: VALID_ENV.FACTORY_WORKER_URL,
      tenantId: VALID_ENV.FACTORY_DR_TENANT_ID,
      privacyHmacSecret: "privacy-secret-32-chars-minimum",
      callbackHmacSecret: "callback-secret-32-chars-minimum",
      nowMs: () => {
        const cur = clock.nowMs();
        clock.advanceMs(stepMs);
        return cur;
      },
      runRepo: {
        createRun: async (state) => {
          runs.set(state.runId, { version: 1, executionEpoch: state.executionEpoch, status: state.status });
        },
        getRun: async (runId) => {
          const r = runs.get(runId);
          if (!r) return null;
          return {
            runId,
            tenantId: VALID_ENV.FACTORY_DR_TENANT_ID,
            projectId: "dr-proj",
            repoId: "dr-repo",
            status: r.status as "running" | "succeeded",
            stage: "implement",
            stageAttempt: 1,
            executionEpoch: r.executionEpoch,
            shipSubstate: "none",
            retryCount: 0,
            version: r.version,
            updatedAtIso: new Date(clock.nowMs()).toISOString(),
          };
        },
        transitionRun: async (runId, expectedVersion, patch) => {
          const r = runs.get(runId);
          if (!r) return { ok: false, reason: "run_not_found" };
          if (r.version !== expectedVersion) return { ok: false, reason: "version_conflict" };
          if (patch.executionEpoch !== undefined && patch.executionEpoch < r.executionEpoch) {
            return { ok: false, reason: "stale_execution_epoch" };
          }
          r.version += 1;
          if (patch.executionEpoch !== undefined) r.executionEpoch = patch.executionEpoch;
          if (patch.status !== undefined) r.status = patch.status;
          return {
            ok: true,
            state: {
              runId,
              tenantId: VALID_ENV.FACTORY_DR_TENANT_ID,
              projectId: "dr-proj",
              repoId: "dr-repo",
              status: r.status as "running" | "succeeded",
              stage: "implement",
              stageAttempt: 1,
              executionEpoch: r.executionEpoch,
              shipSubstate: "none",
              retryCount: 0,
              version: r.version,
              updatedAtIso: new Date(clock.nowMs()).toISOString(),
            },
          };
        },
        listActiveRunsByTenant: async () => [],
        eraseTenantState: async () => {
          cleaned.count += 1;
          runs.clear();
          return { deletedRuns: 1, deletedApprovals: 1, deletedIntents: 1 };
        },
        createApproval: async (input) => ({
          ok: true,
          approval: {
            approvalId: input.approvalId,
            tenantId: input.tenantId,
            projectId: input.projectId,
            runId: input.runId,
            approvalType: input.approvalType,
            status: "pending",
            artifactDigest: input.artifactDigest,
            headSha: input.headSha,
            policyVersion: input.policyVersion,
            requestedBy: input.requestedBy,
            approvedBy: null,
            approvedAtIso: null,
            consumedAtIso: null,
            expiresAtIso: input.expiresAtIso,
            revokedAtIso: null,
          },
        }),
        decideApproval: async (approvalId, _decision, decidedBy) => ({
          ok: true,
          approval: {
            approvalId,
            tenantId: VALID_ENV.FACTORY_DR_TENANT_ID,
            projectId: "dr-proj",
            runId: "dr-run",
            approvalType: "implementation",
            status: "approved",
            artifactDigest: "a".repeat(64),
            headSha: "b".repeat(40),
            policyVersion: "v1",
            requestedBy: "dr-actor",
            approvedBy: decidedBy,
            approvedAtIso: new Date(clock.nowMs()).toISOString(),
            consumedAtIso: null,
            expiresAtIso: "2026-12-17T00:00:00.000Z",
            revokedAtIso: null,
          },
        }),
        invalidateOnHeadShaChange: async () => ({ ok: true, invalidatedCount: 0 }),
        consumeApprovalAndCreateIntent: async (input) => ({
          ok: true,
          intent: {
            operationId: input.operationId,
            approvalId: input.approvalId,
            tenantId: input.tenantId,
            projectId: input.projectId,
            runId: input.runId,
            actionType: input.actionType,
            artifactDigest: input.artifactDigest,
            headSha: input.headSha,
            policyVersion: input.policyVersion,
            status: "pending",
            fencingSeq: input.fencingSeq ?? null,
            guardEpoch: input.guardEpoch ?? null,
            createdAtIso: new Date(clock.nowMs()).toISOString(),
          },
        }),
        transitionActionIntent: async (operationId, nextStatus) => {
          const replay = intentReconciled && nextStatus === "reconciled";
          if (nextStatus === "reconciled") intentReconciled = true;
          return {
            ok: true,
            idempotentReplay: replay,
            intent: {
              operationId,
              approvalId: "dr-appr",
              tenantId: VALID_ENV.FACTORY_DR_TENANT_ID,
              projectId: "dr-proj",
              runId: "dr-run",
              actionType: "merge_pr",
              status: nextStatus,
              fencingSeq: 1,
              guardEpoch: 1,
            },
          };
        },
      },
      fetcher: {
        fetch: async (input, init) => {
          const pathname = new URL(String(input)).pathname;
          if (pathname === "/health") {
            return new Response(JSON.stringify({ status: "ok", mode: "staging-qualified" }), { status: 200 });
          }
          if (pathname.endsWith("/erase")) {
            return new Response(
              JSON.stringify({
                status: "erased",
                tenantId: VALID_ENV.FACTORY_DR_TENANT_ID,
                deletedCount: 0,
                pagesScanned: 3,
                verifiedEmpty: true,
                tombstoneInstalled: true,
                tombstoneExpiresAtIso: "2027-01-15T00:00:00.000Z",
              }),
              { status: 200 },
            );
          }
          if (pathname === "/v1/callbacks/stage") {
            const sig = new Headers(init?.headers).get("x-soleur-signature") ?? "";
            if (sig === "0".repeat(64)) {
              return new Response(JSON.stringify({ reason: "invalid_signature" }), {
                status: opts.badHmacStatus ?? 401,
              });
            }
            return new Response(JSON.stringify({ reason: "tenant_erased" }), {
              status: opts.erasedCallbackStatus ?? 410,
            });
          }
          return new Response("not found", { status: 404 });
        },
      },
    };
    return { deps, cleaned };
  }

  test("passes all 7 DR-1..DR-7 checks and executes mandatory finally cleanup", async () => {
    const { deps, cleaned } = buildMockDeps();
    const verdict = await runStagingDrDrill(deps);
    expect(verdict.ok).toBe(true);
    expect(verdict.checks.map((c) => c.id)).toEqual(["DR-1", "DR-2", "DR-3", "DR-4", "DR-5", "DR-6", "DR-7"]);
    expect(verdict.checks.every((c) => c.passed)).toBe(true);
    expect(cleaned.count).toBeGreaterThanOrEqual(1);
  });

  test("fails loudly when workflow RTO exceeds 15 min (DR-4) or DR-7 accepts bad HMAC, while still running finally cleanup", async () => {
    const { deps: slowDeps, cleaned: slowCleaned } = buildMockDeps({ clockStepMs: 1_000_000 });
    const slowVerdict = await runStagingDrDrill(slowDeps);
    expect(slowVerdict.ok).toBe(false);
    expect(slowVerdict.checks.find((c) => c.id === "DR-4")?.passed).toBe(false);
    expect(slowCleaned.count).toBeGreaterThanOrEqual(1);

    const { deps: badAuthDeps, cleaned: badAuthCleaned } = buildMockDeps({ badHmacStatus: 202 });
    const badAuthVerdict = await runStagingDrDrill(badAuthDeps);
    expect(badAuthVerdict.ok).toBe(false);
    expect(badAuthVerdict.checks.find((c) => c.id === "DR-7")?.passed).toBe(false);
    expect(badAuthCleaned.count).toBeGreaterThanOrEqual(1);
  });
});
