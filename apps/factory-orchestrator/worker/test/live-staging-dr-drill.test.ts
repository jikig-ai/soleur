import "./no-network.ts";
import { describe, expect, test } from "bun:test";
import { GuardRefusalError, UTF8_ENCODER } from "../src/contracts.ts";
import { PRIVACY_HMAC_DOMAIN } from "../src/index.ts";
import { BoundedNonceStore, verifyCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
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
  WORKER_ORIGIN: "https://soleur-factory-orchestrator-staging.soleur.workers.dev",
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
      assertStagingDrDrillSafe(["--live"], { ...VALID_ENV, WORKER_ORIGIN: "https://app.soleur.ai" }),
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
    expect(safe.workerOrigin).toBe(VALID_ENV.WORKER_ORIGIN);

    // Fallback FACTORY_WORKER_URL works when WORKER_ORIGIN is absent, and omitting
    // FACTORY_DR_TENANT_ID generates unique per-run synthetic DR tenant IDs (never static smoke ID).
    const fallbackEnv = {
      CF_ACCOUNT_ID: VALID_ENV.CF_ACCOUNT_ID,
      FACTORY_WORKER_URL: VALID_ENV.WORKER_ORIGIN,
      FACTORY_STAGING_DISPATCH_URL: VALID_ENV.FACTORY_STAGING_DISPATCH_URL,
      FACTORY_SUPABASE_URL: VALID_ENV.FACTORY_SUPABASE_URL,
    };
    const fallbackA = assertStagingDrDrillSafe(["--live"], fallbackEnv);
    const fallbackB = assertStagingDrDrillSafe(["--live"], fallbackEnv);
    expect(fallbackA.workerOrigin).toBe(VALID_ENV.WORKER_ORIGIN);
    expect(fallbackA.tenantId).toMatch(/^tenant-staging-dr-[a-f0-9]{8}$/);
    expect(fallbackB.tenantId).toMatch(/^tenant-staging-dr-[a-f0-9]{8}$/);
    expect(fallbackA.tenantId).not.toBe(fallbackB.tenantId);
  });
});

describe("runStagingDrDrill 7-check ADR-344 §2.3 harness", () => {
  function buildMockDeps(opts: {
    readonly clockStepMs?: number;
    readonly badHmacStatus?: number;
    readonly erasedCallbackStatus?: number;
    readonly failCleanupErase?: boolean;
  } = {}): { readonly deps: StagingDrDrillDeps; readonly cleaned: { count: number } } {
    const clock = new FakeClock("2026-12-16T00:00:00.000Z");
    const stepMs = opts.clockStepMs ?? 500;
    const cleaned = { count: 0 };
    const runs = new Map<string, { version: number; executionEpoch: number; status: string }>();
    const intents = new Map<string, { status: string; reconciled: boolean }>();
    let erased = false;
    let eraseCalls = 0;

    const callbackSecret = "callback-secret-32-chars-minimum";
    const privacySecret = "privacy-secret-32-chars-minimum";
    const tenantId = `tenant-staging-dr-${crypto.randomUUID().slice(0, 8)}`;
    const privacyNonceStore = new BoundedNonceStore();
    const callbackNonceStore = new BoundedNonceStore();

    const eraseTenantState = async () => {
      cleaned.count += 1;
      runs.clear();
      intents.clear();
      return { deletedRuns: 1, deletedApprovals: 1, deletedIntents: 1 };
    };

    const deps: StagingDrDrillDeps = {
      workerOrigin: VALID_ENV.WORKER_ORIGIN,
      tenantId,
      privacyHmacSecret: privacySecret,
      callbackHmacSecret: callbackSecret,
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
            tenantId,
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
        canEraseTenant: async () => true,
        eraseTenantState,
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
        consumeApprovalAndCreateIntent: async (input) => {
          intents.set(input.operationId, { status: "pending", reconciled: false });
          return {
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
          };
        },
        transitionActionIntent: async (operationId, nextStatus) => {
          const existing = intents.get(operationId);
          if (!existing) {
            return { ok: false, reason: "intent_not_found" };
          }
          const replay = existing.reconciled && nextStatus === "reconciled";
          if (nextStatus === "reconciled") existing.reconciled = true;
          existing.status = nextStatus;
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
          if (pathname === `/v1/privacy/tenants/${tenantId}/erase`) {
            const hdrs = new Headers(init?.headers);
            const sig = hdrs.get("x-soleur-signature") ?? "";
            const bodyBytes = UTF8_ENCODER.encode(String(init?.body ?? ""));
            const validEraseSig = await verifyCanonicalHmacHeader({
              domain: PRIVACY_HMAC_DOMAIN,
              secret: privacySecret,
              direction: "control-plane-to-worker",
              method: "POST",
              path: pathname,
              timestampSec: hdrs.get("x-soleur-timestamp") ?? "",
              nonce: hdrs.get("x-soleur-nonce") ?? "",
              opKey: hdrs.get("soleur-op-key") ?? "",
              executionEpoch: hdrs.get("x-soleur-execution-epoch") ?? "",
              bodyBytes,
              signatureHex: sig,
              nowMs: clock.nowMs(),
              nonceStore: privacyNonceStore,
            });
            if (!validEraseSig.ok) {
              return new Response(JSON.stringify({ reason: "invalid_signature" }), { status: 401 });
            }
            eraseCalls += 1;
            if (opts.failCleanupErase === true && eraseCalls > 1) {
              return new Response(JSON.stringify({ reason: "art17_purge_incomplete" }), { status: 503 });
            }
            // Mirror live Worker: /erase atomically erases Postgres rows & installs tombstone.
            await eraseTenantState();
            erased = true;
            return new Response(
              JSON.stringify({
                status: "erased",
                tenantId,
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
            const hdrs = new Headers(init?.headers);
            const sig = hdrs.get("x-soleur-signature") ?? "";
            const bodyBytes = UTF8_ENCODER.encode(String(init?.body ?? ""));
            const validSig = await verifyCanonicalHmacHeader({
              secret: callbackSecret,
              direction: "runner-to-worker",
              method: "POST",
              path: "/v1/callbacks/stage",
              timestampSec: hdrs.get("x-soleur-timestamp") ?? "",
              nonce: hdrs.get("x-soleur-nonce") ?? "",
              opKey: hdrs.get("soleur-op-key") ?? "",
              executionEpoch: hdrs.get("x-soleur-execution-epoch") ?? "",
              bodyBytes,
              signatureHex: sig,
              nowMs: clock.nowMs(),
              nonceStore: callbackNonceStore,
            });
            if (!validSig.ok) {
              return new Response(JSON.stringify({ reason: "invalid_signature" }), {
                status: opts.badHmacStatus ?? 401,
              });
            }
            if (!erased) {
              return new Response(JSON.stringify({ reason: "run_not_found" }), { status: 404 });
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

  test("passes all 7 DR-1..DR-7 checks with coupled erase/intent state, verified callback HMAC, and clean finally", async () => {
    const { deps, cleaned } = buildMockDeps();
    const verdict = await runStagingDrDrill(deps);
    expect(verdict.ok).toBe(true);
    expect(verdict.checks.map((c) => c.id)).toEqual(["DR-1", "DR-2", "DR-3", "DR-4", "DR-5", "DR-6", "DR-7"]);
    expect(verdict.checks.every((c) => c.passed)).toBe(true);
    expect(verdict.cleanup).toEqual({ postgresOk: true, r2Ok: true, errors: [] });
    expect(cleaned.count).toBeGreaterThanOrEqual(2);
  });

  test("fails loudly when workflow RTO exceeds 15 min (DR-4), DR-7 accepts bad HMAC, or cleanup fails", async () => {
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

    const { deps: badCleanupDeps } = buildMockDeps({ failCleanupErase: true });
    const badCleanupVerdict = await runStagingDrDrill(badCleanupDeps);
    expect(badCleanupVerdict.ok).toBe(false);
    expect(badCleanupVerdict.cleanup.r2Ok).toBe(false);
    expect(badCleanupVerdict.cleanup.errors).toContain("r2_cleanup:http_503");
  });
});
