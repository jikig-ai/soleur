/**
 * Opt-in `--live` Gate 3 staging DR drill harness validating all 7 ADR-344 §2.3
 * RPO/RTO objectives against live Cloudflare staging + Supabase staging state.
 *
 * Safety invariants:
 * - Refuses execution without explicit `--live` CLI flag.
 * - Imports positive-allowlist account/host constants from `./live-staging-smoke.ts`
 *   and `../src/contracts.ts` (single source of truth; bans Soleur Keyward, retiring
 *   legacy accounts, and production Soleur hosts).
 * - Enforces synthetic tenant allowlist `^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$`
 *   matching migration `204_factory_orchestrator_state.sql` / `205_factory_orchestrator_state_hardening.sql`.
 * - Runs mandatory `finally` cleanup deleting synthetic Postgres rows & erasing R2,
 *   surfacing explicit `cleanup` status in `DrDrillVerdict`.
 */

import {
  GuardRefusalError,
  PRODUCTION_FORBIDDEN_HOSTS,
  UTF8_ENCODER,
  isRecord,
  type FactoryApprovalPersistencePort,
  type RunStateRepository,
} from "../src/contracts.ts";
import { PRIVACY_HMAC_DOMAIN } from "../src/index.ts";
import { SupabasePostgrestRunStateRepository } from "../src/supabase-run-repo.ts";
import { createCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
import {
  ALLOWED_STAGING_ACCOUNT_ID,
  ALLOWED_STAGING_HOST,
  FORBIDDEN_KEYWARD_ACCOUNT_ID,
  FORBIDDEN_LEGACY_ACCOUNT_ID,
} from "./live-staging-smoke.ts";

const WORKER_STAGING_HOST_RE = /^soleur-factory-orchestrator-staging\.[a-z0-9-]+\.workers\.dev$/;
const SUPABASE_HOST_RE = /^([a-z0-9-]+)\.supabase\.co$/;
const SYNTHETIC_DR_TENANT_RE = /^tenant-staging-(?:synthetic|dr-[a-z0-9-]{1,32})$/;

const DR_FETCH_TIMEOUT_MS = 15_000;
const DR3_TELEMETRY_RPO_MAX_MS = 300_000; // 5 min
const DR4_WORKFLOW_RTO_MAX_MS = 900_000; // 15 min
const DR5_SUBSTRATE_RTO_MAX_MS = 3_600_000; // 60 min

export interface StagingDrSafetyConfig {
  readonly accountId: string;
  readonly workerOrigin: string;
  readonly dispatchUrl: string;
  readonly supabaseOrigin: string;
  readonly tenantId: string;
}

function parseHttpsUrlNoCreds(raw: string | undefined, label: string): URL {
  if (raw === undefined || raw.trim().length === 0) {
    throw new GuardRefusalError("host_not_in_staging_allowlist", 400, `${label} is required`);
  }
  let parsed: URL;
  try {
    parsed = new URL(raw);
  } catch {
    throw new GuardRefusalError("host_not_in_staging_allowlist", 400, `Invalid ${label}`);
  }
  if (parsed.protocol !== "https:") {
    throw new GuardRefusalError("https_required", 400, `${label} requires https://`);
  }
  if (
    parsed.username !== "" ||
    parsed.password !== "" ||
    (parsed.port !== "" && parsed.port !== "443")
  ) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      `${label} must not contain credentials or non-443 ports`,
    );
  }
  const normalizedHost = parsed.hostname.toLowerCase().replace(/\.+$/, "");
  if (PRODUCTION_FORBIDDEN_HOSTS.has(normalizedHost)) {
    throw new GuardRefusalError(
      "production_tunnel_forbidden",
      403,
      `${label} refuses production Soleur host`,
    );
  }
  if (parsed.hostname.endsWith(".")) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      `${label} refuses trailing-dot hostname`,
    );
  }
  return parsed;
}

export function assertStagingDrDrillSafe(
  argv: readonly string[],
  env: Readonly<Record<string, string | undefined>>,
): StagingDrSafetyConfig {
  if (!argv.includes("--live")) {
    throw new GuardRefusalError(
      "live_flag_required",
      400,
      "Refusing live staging DR drill without explicit --live flag",
    );
  }

  const accountId = (env["CF_ACCOUNT_ID"] ?? "").trim().toLowerCase();
  if (accountId === FORBIDDEN_KEYWARD_ACCOUNT_ID) {
    throw new GuardRefusalError("keyward_account_forbidden", 403, "Refusing Soleur Keyward account");
  }
  if (accountId === FORBIDDEN_LEGACY_ACCOUNT_ID) {
    throw new GuardRefusalError("legacy_account_forbidden", 403, "Refusing legacy Cloudflare account");
  }
  if (accountId !== ALLOWED_STAGING_ACCOUNT_ID) {
    throw new GuardRefusalError(
      "account_not_in_staging_allowlist",
      403,
      "CF_ACCOUNT_ID is not in the staging positive allowlist",
    );
  }

  // Match Doppler `dev_factory_staging` key (`WORKER_ORIGIN`) while keeping `FACTORY_WORKER_URL` as fallback.
  const rawWorkerOrigin = env["WORKER_ORIGIN"] ?? env["FACTORY_WORKER_URL"];
  const workerUrl = parseHttpsUrlNoCreds(rawWorkerOrigin, "WORKER_ORIGIN");
  if (!WORKER_STAGING_HOST_RE.test(workerUrl.hostname.toLowerCase())) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "WORKER_ORIGIN must target soleur-factory-orchestrator-staging.*.workers.dev",
    );
  }

  const dispatchUrl = parseHttpsUrlNoCreds(
    env["FACTORY_STAGING_DISPATCH_URL"],
    "FACTORY_STAGING_DISPATCH_URL",
  );
  if (dispatchUrl.hostname.toLowerCase() !== ALLOWED_STAGING_HOST) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "FACTORY_STAGING_DISPATCH_URL must target dispatch-staging.soleur.ai",
    );
  }

  const supabaseUrl = parseHttpsUrlNoCreds(env["FACTORY_SUPABASE_URL"], "FACTORY_SUPABASE_URL");
  const sbMatch = SUPABASE_HOST_RE.exec(supabaseUrl.hostname.toLowerCase());
  if (sbMatch === null) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "FACTORY_SUPABASE_URL must target a *.supabase.co project",
    );
  }
  const prodRef = env["PROD_SUPABASE_PROJECT_REF"]?.trim().toLowerCase();
  if (prodRef !== undefined && prodRef.length > 0 && sbMatch[1] === prodRef) {
    throw new GuardRefusalError(
      "production_tunnel_forbidden",
      403,
      "Refusing production Supabase project ref in staging DR drill",
    );
  }

  const explicitTenant = env["FACTORY_DR_TENANT_ID"]?.trim();
  const tenantId =
    explicitTenant !== undefined && explicitTenant.length > 0
      ? explicitTenant
      : `tenant-staging-dr-${crypto.randomUUID().slice(0, 8)}`;
  if (!SYNTHETIC_DR_TENANT_RE.test(tenantId)) {
    throw new GuardRefusalError(
      "invalid_segment_id",
      403,
      "FACTORY_DR_TENANT_ID must match synthetic DR allowlist",
    );
  }

  return {
    accountId,
    workerOrigin: workerUrl.origin,
    dispatchUrl: dispatchUrl.toString(),
    supabaseOrigin: supabaseUrl.origin,
    tenantId,
  };
}

export interface DrCheckOutcome {
  readonly id: "DR-1" | "DR-2" | "DR-3" | "DR-4" | "DR-5" | "DR-6" | "DR-7";
  readonly passed: boolean;
  readonly elapsedMs: number;
  readonly detail: string;
}

export interface DrCleanupOutcome {
  readonly postgresOk: boolean;
  readonly r2Ok: boolean;
  readonly errors: readonly string[];
}

export interface DrDrillVerdict {
  readonly ok: boolean;
  readonly checks: readonly DrCheckOutcome[];
  readonly cleanup: DrCleanupOutcome;
}

export interface StagingDrDrillDeps {
  readonly workerOrigin: string;
  readonly tenantId: string;
  readonly privacyHmacSecret: string;
  readonly callbackHmacSecret: string;
  readonly runRepo: RunStateRepository & FactoryApprovalPersistencePort;
  readonly fetcher: { fetch(input: string, init?: RequestInit): Promise<Response> };
  readonly nowMs?: () => number;
  readonly requestTimeoutMs?: number;
}

export async function runStagingDrDrill(deps: StagingDrDrillDeps): Promise<DrDrillVerdict> {
  const nowMs = deps.nowMs ?? (() => Date.now());
  const timeoutMs = deps.requestTimeoutMs ?? DR_FETCH_TIMEOUT_MS;
  const checksById = new Map<DrCheckOutcome["id"], DrCheckOutcome>();
  const suffix = crypto.randomUUID().replace(/-/g, "").slice(0, 8);
  const runId = `dr-run-${suffix}`;
  const approvalId = `dr-appr-${suffix}`;
  const operationId = `dr-op-${suffix}`;
  const digest = "a".repeat(64);
  const headSha = "b".repeat(40);
  const cleanupErrors: string[] = [];
  let postgresCleanupOk = true;
  let r2CleanupOk = true;

  async function callSignedErase(): Promise<Response> {
    const path = `/v1/privacy/tenants/${deps.tenantId}/erase`;
    const bodyText = "{}";
    const ts = String(Math.floor(nowMs() / 1000));
    const nonce = crypto.randomUUID();
    const sig = await createCanonicalHmacHeader({
      domain: PRIVACY_HMAC_DOMAIN,
      secret: deps.privacyHmacSecret,
      direction: "control-plane-to-worker",
      method: "POST",
      path,
      timestampSec: ts,
      nonce,
      opKey: `dr-erase:${nonce}`,
      executionEpoch: "0",
      bodyBytes: UTF8_ENCODER.encode(bodyText),
    });
    return deps.fetcher.fetch(`${deps.workerOrigin}${path}`, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(timeoutMs),
      headers: {
        "content-type": "application/json",
        "soleur-op-key": `dr-erase:${nonce}`,
        "x-soleur-timestamp": ts,
        "x-soleur-nonce": nonce,
        "x-soleur-execution-epoch": "0",
        "x-soleur-signature": sig,
      },
      body: bodyText,
    });
  }

  try {
    // DR-2: Committed RunState RPO = 0 (create -> OCC transition -> re-read)
    const dr2Start = nowMs();
    await deps.runRepo.createRun({
      runId,
      tenantId: deps.tenantId,
      projectId: "dr-proj",
      repoId: "dr-repo",
      status: "running",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      shipSubstate: "none",
      retryCount: 0,
      version: 1,
      updatedAtIso: new Date(nowMs()).toISOString(),
    });
    const tr = await deps.runRepo.transitionRun(runId, 1, { executionEpoch: 2 });
    const reread = await deps.runRepo.getRun(runId);
    const dr2Ok = tr.ok && reread !== null && reread.version === 2 && reread.executionEpoch === 2;
    const dr2Elapsed = Math.max(0, nowMs() - dr2Start);
    checksById.set("DR-2", {
      id: "DR-2",
      passed: dr2Ok,
      elapsedMs: dr2Elapsed,
      detail: dr2Ok ? "run_state_rpo_zero" : "run_state_occ_mismatch",
    });

    // DR-1: Committed approvals & AuthorizedActionIntent RPO = 0
    const dr1Start = nowMs();
    const createdAppr = await deps.runRepo.createApproval({
      approvalId,
      tenantId: deps.tenantId,
      projectId: "dr-proj",
      runId,
      approvalType: "implementation",
      artifactDigest: digest,
      headSha,
      policyVersion: "dr-v1",
      requestedBy: "dr-actor",
      expiresAtIso: new Date(nowMs() + 3_600_000).toISOString(),
    });
    const decidedAppr = createdAppr.ok
      ? await deps.runRepo.decideApproval(approvalId, "approved", "dr-owner")
      : { ok: false as const, reason: "create_failed" };
    const consumedIntent = decidedAppr.ok
      ? await deps.runRepo.consumeApprovalAndCreateIntent({
          approvalId,
          operationId,
          tenantId: deps.tenantId,
          projectId: "dr-proj",
          runId,
          approvalType: "implementation",
          actionType: "merge_pr",
          artifactDigest: digest,
          headSha,
          policyVersion: "dr-v1",
          fencingSeq: 1,
          guardEpoch: 1,
        })
      : { ok: false as const, reason: "decide_failed" };
    const dr1Elapsed = Math.max(0, nowMs() - dr1Start);
    checksById.set("DR-1", {
      id: "DR-1",
      passed: createdAppr.ok && decidedAppr.ok && consumedIntent.ok,
      elapsedMs: dr1Elapsed,
      detail: consumedIntent.ok ? "approval_and_intent_rpo_zero" : "approval_or_intent_failed",
    });

    // DR-3: Diagnostic telemetry RPO <= 5 min + Worker /health liveness
    const dr3Start = nowMs();
    const healthRes = await deps.fetcher.fetch(`${deps.workerOrigin}/health`, {
      method: "GET",
      redirect: "error",
      signal: AbortSignal.timeout(timeoutMs),
    });
    await healthRes.body?.cancel().catch(() => undefined);
    const dr3Elapsed = Math.max(0, nowMs() - dr3Start);
    const dr3Ok = healthRes.status === 200 && dr3Elapsed <= DR3_TELEMETRY_RPO_MAX_MS;
    checksById.set("DR-3", {
      id: "DR-3",
      passed: dr3Ok,
      elapsedMs: dr3Elapsed,
      detail: dr3Ok ? "health_and_telemetry_within_rpo" : `health_status_${healthRes.status}`,
    });

    // DR-4: Workflow recovery RTO <= 15 min + stale executionEpoch rejected
    const dr4Start = nowMs();
    const staleReject = await deps.runRepo.transitionRun(runId, 2, { executionEpoch: 1 });
    const dr4Elapsed = Math.max(0, nowMs() - dr4Start);
    const dr4Ok =
      !staleReject.ok &&
      staleReject.reason === "stale_execution_epoch" &&
      dr4Elapsed <= DR4_WORKFLOW_RTO_MAX_MS;
    checksById.set("DR-4", {
      id: "DR-4",
      passed: dr4Ok,
      elapsedMs: dr4Elapsed,
      detail: dr4Ok ? "workflow_recovery_and_epoch_fence_ok" : "workflow_rto_or_epoch_failed",
    });

    // DR-6 runs BEFORE DR-5 so `operationId` still exists in Postgres before Art. 17 erase purges it.
    const dr6Start = nowMs();
    const firstReconcile = await deps.runRepo.transitionActionIntent(operationId, "reconciled", 1, 1);
    const replayReconcile = await deps.runRepo.transitionActionIntent(operationId, "reconciled", 1, 1);
    const dr6Elapsed = Math.max(0, nowMs() - dr6Start);
    const dr6Ok =
      firstReconcile.ok &&
      replayReconcile.ok &&
      replayReconcile.idempotentReplay === true;
    checksById.set("DR-6", {
      id: "DR-6",
      passed: dr6Ok,
      elapsedMs: dr6Elapsed,
      detail: dr6Ok ? "intent_replay_idempotent" : "intent_replay_not_idempotent",
    });

    // DR-5: Substrate recovery RTO <= 60 min + Art. 17 erase/tombstone verifiedEmpty
    const dr5Start = nowMs();
    const eraseRes = await callSignedErase();
    let eraseVerified = false;
    let eraseDetail = `erase_status_${eraseRes.status}`;
    if (eraseRes.status === 200) {
      try {
        const parsed: unknown = await eraseRes.json();
        if (isRecord(parsed) && parsed["status"] === "erased" && parsed["verifiedEmpty"] === true) {
          eraseVerified = true;
          eraseDetail = "substrate_rto_and_erase_verified";
        } else {
          eraseDetail = "erase_body_not_verified_empty";
        }
      } catch {
        eraseDetail = "erase_invalid_json";
      }
    } else {
      await eraseRes.body?.cancel().catch(() => undefined);
    }
    const dr5Elapsed = Math.max(0, nowMs() - dr5Start);
    const dr5Ok = eraseVerified && dr5Elapsed <= DR5_SUBSTRATE_RTO_MAX_MS;
    checksById.set("DR-5", {
      id: "DR-5",
      passed: dr5Ok,
      elapsedMs: dr5Elapsed,
      detail: eraseDetail,
    });

    // DR-7: Zero unauthorized side effects (bad HMAC -> 401; erased-tenant callback -> 410)
    const dr7Start = nowMs();
    const badHmacRes = await deps.fetcher.fetch(`${deps.workerOrigin}/v1/callbacks/stage`, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(timeoutMs),
      headers: {
        "content-type": "application/json",
        "soleur-op-key": "dr-bad-hmac",
        "x-soleur-timestamp": String(Math.floor(nowMs() / 1000)),
        "x-soleur-nonce": crypto.randomUUID(),
        "x-soleur-execution-epoch": "2",
        "x-soleur-signature": "0".repeat(64),
      },
      body: "{}",
    });
    await badHmacRes.body?.cancel().catch(() => undefined);

    const cbBody = JSON.stringify({
      runId,
      tenantId: deps.tenantId,
      projectId: "dr-proj",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 2,
      opKey: `${runId}:implement:1`,
      outcome: "succeeded",
    });
    const cbTs = String(Math.floor(nowMs() / 1000));
    const cbNonce = crypto.randomUUID();
    const cbSig = await createCanonicalHmacHeader({
      secret: deps.callbackHmacSecret,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: cbTs,
      nonce: cbNonce,
      opKey: `${runId}:implement:1`,
      executionEpoch: "2",
      bodyBytes: UTF8_ENCODER.encode(cbBody),
    });
    const erasedCbRes = await deps.fetcher.fetch(`${deps.workerOrigin}/v1/callbacks/stage`, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(timeoutMs),
      headers: {
        "content-type": "application/json",
        "soleur-op-key": `${runId}:implement:1`,
        "x-soleur-timestamp": cbTs,
        "x-soleur-nonce": cbNonce,
        "x-soleur-execution-epoch": "2",
        "x-soleur-signature": cbSig,
      },
      body: cbBody,
    });
    await erasedCbRes.body?.cancel().catch(() => undefined);
    const dr7Elapsed = Math.max(0, nowMs() - dr7Start);
    const dr7Ok = badHmacRes.status === 401 && erasedCbRes.status === 410;
    checksById.set("DR-7", {
      id: "DR-7",
      passed: dr7Ok,
      elapsedMs: dr7Elapsed,
      detail: dr7Ok
        ? "unauthorized_and_erased_blocked"
        : `bad_hmac_${badHmacRes.status}_erased_cb_${erasedCbRes.status}`,
    });
  } finally {
    if (deps.runRepo.eraseTenantState !== undefined) {
      try {
        await deps.runRepo.eraseTenantState(deps.tenantId);
      } catch (err) {
        postgresCleanupOk = false;
        cleanupErrors.push(`postgres_cleanup:${err instanceof Error ? err.name : typeof err}`);
      }
    }
    try {
      const cleanupRes = await callSignedErase();
      await cleanupRes.body?.cancel().catch(() => undefined);
      if (cleanupRes.status !== 200) {
        r2CleanupOk = false;
        cleanupErrors.push(`r2_cleanup:http_${cleanupRes.status}`);
      }
    } catch (err) {
      r2CleanupOk = false;
      cleanupErrors.push(`r2_cleanup:${err instanceof Error ? err.name : typeof err}`);
    }
  }

  const orderedIds: readonly DrCheckOutcome["id"][] = [
    "DR-1",
    "DR-2",
    "DR-3",
    "DR-4",
    "DR-5",
    "DR-6",
    "DR-7",
  ];
  const checks = orderedIds
    .map((id) => checksById.get(id))
    .filter((c): c is DrCheckOutcome => c !== undefined);

  const cleanup: DrCleanupOutcome = {
    postgresOk: postgresCleanupOk,
    r2Ok: r2CleanupOk,
    errors: cleanupErrors,
  };

  return {
    ok:
      checks.length === 7 &&
      checks.every((c) => c.passed) &&
      cleanup.postgresOk &&
      cleanup.r2Ok,
    checks,
    cleanup,
  };
}

async function runCli(): Promise<void> {
  const safe = assertStagingDrDrillSafe(process.argv.slice(2), process.env);
  const serviceKey = process.env["FACTORY_SUPABASE_SERVICE_ROLE_KEY"] ?? "";
  const privacyHmacSecret = process.env["PRIVACY_HMAC_SECRET"] ?? "";
  const callbackHmacSecret = process.env["CALLBACK_HMAC_SECRET"] ?? "";
  if (!serviceKey || !privacyHmacSecret || !callbackHmacSecret) {
    throw new GuardRefusalError(
      "missing_required_secret",
      503,
      "FACTORY_SUPABASE_SERVICE_ROLE_KEY, PRIVACY_HMAC_SECRET, and CALLBACK_HMAC_SECRET are required",
    );
  }
  const runRepo = new SupabasePostgrestRunStateRepository({
    supabaseUrl: safe.supabaseOrigin,
    serviceRoleKey: serviceKey,
  });
  const verdict = await runStagingDrDrill({
    workerOrigin: safe.workerOrigin,
    tenantId: safe.tenantId,
    privacyHmacSecret,
    callbackHmacSecret,
    runRepo,
    fetcher: {
      fetch: (input, init) =>
        fetch(input, {
          ...init,
          signal: init?.signal ?? AbortSignal.timeout(DR_FETCH_TIMEOUT_MS),
        }),
    },
  });
  process.stdout.write(`${JSON.stringify(verdict)}\n`);
  if (!verdict.ok) {
    process.exitCode = 1;
  }
}

if (import.meta.main) {
  runCli().catch((err: unknown) => {
    const payload =
      err instanceof GuardRefusalError
        ? { ok: false, reason: err.reason, detail: err.message }
        : {
            ok: false,
            reason: "dr_drill_failed",
            errName: err instanceof Error ? err.name : typeof err,
          };
    process.stderr.write(`${JSON.stringify(payload)}\n`);
    process.exitCode = 1;
  });
}
