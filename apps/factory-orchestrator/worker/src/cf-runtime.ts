/**
 * Pure Cloudflare Worker runtime wiring module (ZERO `"cloudflare:workers"` import)
 * so every wiring path — fail-closed `runRepo`, `toWorkerEnv`, `RunnerTunnelBridge`,
 * and `runFactoryWorkflowEntrypoint` — is 100% unit-testable in Bun under `no-network.ts`.
 */

import {
  CloudflareDurableCallbackInboxClient,
  adaptCfQueueBinding,
  adaptCfR2Bucket,
  type CallbackInboxDONamespace,
  type CfNativeQueueLike,
  type CfNativeR2BucketLike,
} from "./cf-adapters.ts";
import {
  GuardRefusalError,
  type CompoundingMessage,
  type RunStateRepository,
  type TelemetrySink,
} from "./contracts.ts";
import {
  CloudflareR2ArtifactStore,
  type QueueBatchPort,
} from "./compounding-pipeline.ts";
import { createWorkerFetchHandler, type FactoryWorkerEnv } from "./index.ts";
import type { MainGuardDONamespace } from "./main-guard-do.ts";
import {
  createRunnerPurgeClient,
  createRunnerTunnelBridge,
  resolveDispatchModeName,
  resolveRunnerBridgeConfig,
  resolveRunnerPurgeConfig,
  type RunnerPurgeClient,
} from "./runner-tunnel-bridge.ts";
import {
  RunnerPurgeWorkflow,
  type RunnerPurgeBindingPort,
  type RunnerPurgeResult,
} from "./runner-purge-workflow.ts";
import {
  SupabasePostgrestRunStateRepository,
  type PostgrestFetcher,
} from "./supabase-run-repo.ts";
import { createDefaultSentrySink } from "./telemetry.ts";
import {
  CloudflareOrchestratorAdapter,
  FactoryRunWorkflow,
  type FactoryRunParams,
  type FactoryRunResult,
  type TunnelFetcher,
  type WorkflowBindingPort,
  type WorkflowStepPort,
} from "./workflow.ts";

export interface CfRuntimeEnv {
  readonly WORKER_ORIGIN: string;
  readonly CALLBACK_HMAC_SECRET: string;
  readonly FACTORY_DISPATCH_HMAC_SECRET: string;
  readonly MAIN_GUARD_INTERNAL_SECRET: string;
  readonly PRIVACY_HMAC_SECRET?: string;
  readonly REPAIR_ATTESTATION_SECRET: string;
  readonly FACTORY_STAGING_DISPATCH_URL: string;
  readonly FACTORY_STAGING_ACCESS_CLIENT_ID: string;
  readonly FACTORY_STAGING_ACCESS_CLIENT_SECRET: string;
  readonly FACTORY_SUPABASE_URL?: string;
  readonly FACTORY_SUPABASE_SERVICE_ROLE_KEY?: string;
  readonly FACTORY_DISPATCH_MODE?: string;
  readonly FACTORY_RUNNER_TUNNEL_URL?: string;
  readonly FACTORY_RUNNER_RECONCILE_URL?: string;
  /** Override of the runner purge URL (default `/v1/purge` on the tunnel origin, F6). */
  readonly FACTORY_RUNNER_PURGE_URL?: string;
  /** Dedicated runner credentials, read only in `hetzner_tunnel` mode (never a staging fallback). */
  readonly FACTORY_RUNNER_ACCESS_CLIENT_ID?: string;
  readonly FACTORY_RUNNER_ACCESS_CLIENT_SECRET?: string;
  readonly FACTORY_RUNNER_DISPATCH_HMAC_SECRET?: string;
  readonly MAIN_GUARD_DO: MainGuardDONamespace;
  readonly CALLBACK_INBOX_DO: CallbackInboxDONamespace;
  readonly FACTORY_WORKFLOW: WorkflowBindingPort;
  /** `RunnerPurgeWorkflowEntrypoint` binding (ADR-352 F6); optional until the Terraform apply binds it. */
  readonly RUNNER_PURGE_WORKFLOW?: RunnerPurgeBindingPort;
  readonly ARTIFACT_BUCKET: CfNativeR2BucketLike;
  readonly COMPOUNDING_QUEUE: CfNativeQueueLike<CompoundingMessage>;
}

export function resolveSupabaseRunRepo(
  env: Pick<CfRuntimeEnv, "FACTORY_SUPABASE_URL" | "FACTORY_SUPABASE_SERVICE_ROLE_KEY">,
  deps: {
    readonly telemetry?: TelemetrySink;
    readonly fetcher?: PostgrestFetcher;
  } = {},
): SupabasePostgrestRunStateRepository | undefined {
  const url = env.FACTORY_SUPABASE_URL?.trim() ?? "";
  const key = env.FACTORY_SUPABASE_SERVICE_ROLE_KEY?.trim() ?? "";
  if (url.length === 0 || key.length === 0) {
    return undefined;
  }
  try {
    return new SupabasePostgrestRunStateRepository({
      supabaseUrl: url,
      serviceRoleKey: key,
      ...(deps.telemetry !== undefined ? { telemetry: deps.telemetry } : {}),
      ...(deps.fetcher !== undefined ? { fetcher: deps.fetcher } : {}),
    });
  } catch (err) {
    deps.telemetry?.emit({
      event: "run_repo_misconfigured",
      level: "error",
      reason: err instanceof GuardRefusalError ? err.reason : "run_repo_misconfigured",
      surface: "cf_runtime",
    });
    return undefined;
  }
}

export function toWorkerEnv(
  env: CfRuntimeEnv,
  deps: {
    readonly telemetry?: TelemetrySink;
    readonly nowMs?: () => number;
    readonly supabaseFetcher?: PostgrestFetcher;
    readonly runRepoOverride?: RunStateRepository;
  } = {},
): FactoryWorkerEnv {
  const nowMs = deps.nowMs ?? (() => Date.now());
  const telemetry = deps.telemetry ?? createDefaultSentrySink(nowMs);
  const durableInbox = new CloudflareDurableCallbackInboxClient({
    namespace: env.CALLBACK_INBOX_DO,
    shardKey: "factory-inbox-eu-v1",
    internalSecret: env.MAIN_GUARD_INTERNAL_SECRET,
    telemetry,
  });

  const runRepo =
    deps.runRepoOverride ??
    resolveSupabaseRunRepo(env, {
      telemetry,
      ...(deps.supabaseFetcher !== undefined ? { fetcher: deps.supabaseFetcher } : {}),
    });

  const dispatchMode = resolveDispatchModeName(env);
  const orchestrator = new CloudflareOrchestratorAdapter(
    env.FACTORY_WORKFLOW,
    "eu",
    telemetry,
    runRepo,
    nowMs,
    dispatchMode === "hetzner_tunnel" ? "hetzner_tunnel" : "staging_sink",
  );
  const runnerPurge = resolveRunnerPurgeWiring(env, telemetry);

  return {
    WORKER_ORIGIN: env.WORKER_ORIGIN,
    CALLBACK_HMAC_SECRET: env.CALLBACK_HMAC_SECRET,
    MAIN_GUARD_INTERNAL_SECRET: env.MAIN_GUARD_INTERNAL_SECRET,
    ...(env.PRIVACY_HMAC_SECRET !== undefined
      ? { PRIVACY_HMAC_SECRET: env.PRIVACY_HMAC_SECRET }
      : {}),
    requireRunRepoForErase: true,
    orchestrator,
    ...(runRepo !== undefined ? { runRepo } : {}),
    mainGuardNamespace: env.MAIN_GUARD_DO,
    compoundingQueue: adaptCfQueueBinding(env.COMPOUNDING_QUEUE, "eu"),
    artifactBucket: adaptCfR2Bucket(env.ARTIFACT_BUCKET, "eu"),
    durableInbox,
    telemetry,
    nowMs,
    dispatchMode,
    ...(runnerPurge !== undefined ? { runnerPurge } : {}),
  };
}

/**
 * The erase handler's runner purge wiring (F6): `undefined` when no runner purge config
 * resolves; `misconfigured` (logged, variable names only) when a runner binding exists but
 * fails resolution or the `RUNNER_PURGE_WORKFLOW` binding is missing.
 */
function resolveRunnerPurgeWiring(
  env: CfRuntimeEnv,
  telemetry: TelemetrySink,
): FactoryWorkerEnv["runnerPurge"] {
  let config;
  try {
    config = resolveRunnerPurgeConfig(env);
  } catch (err) {
    const reason = err instanceof GuardRefusalError ? err.reason : "runner_purge_config_refused";
    telemetry.emit({
      event: "runner_bridge_config_refused",
      level: "error",
      reason,
      surface: "cf_runtime",
      ...(err instanceof GuardRefusalError && Object.keys(err.safeExtra).length > 0 ? { extra: err.safeExtra } : {}),
    });
    return { kind: "misconfigured", reason };
  }
  if (config === null) {
    return undefined;
  }
  if (env.RUNNER_PURGE_WORKFLOW === undefined) {
    return { kind: "misconfigured", reason: "runner_purge_binding_missing" };
  }
  return { kind: "configured", binding: env.RUNNER_PURGE_WORKFLOW };
}

export function createCfRuntimeHandler(
  env: CfRuntimeEnv,
  deps: {
    readonly telemetry?: TelemetrySink;
    readonly nowMs?: () => number;
    readonly supabaseFetcher?: PostgrestFetcher;
    readonly runRepoOverride?: RunStateRepository;
  } = {},
): {
  fetch(request: Request): Promise<Response>;
  queue(batch: QueueBatchPort<CompoundingMessage>): Promise<void>;
} {
  return createWorkerFetchHandler(toWorkerEnv(env, deps));
}

export async function runFactoryWorkflowEntrypoint(
  env: CfRuntimeEnv,
  event: { readonly payload: FactoryRunParams; readonly timestamp: Date },
  step: WorkflowStepPort,
  deps: {
    readonly telemetry?: TelemetrySink;
    readonly nowMs?: () => number;
    readonly tunnelFetcher?: TunnelFetcher;
    readonly supabaseFetcher?: PostgrestFetcher;
    readonly runRepoOverride?: RunStateRepository;
  } = {},
): Promise<FactoryRunResult> {
  const nowMs = deps.nowMs ?? (() => Date.now());
  const telemetry = deps.telemetry ?? createDefaultSentrySink(nowMs);
  const runRepo =
    deps.runRepoOverride ??
    resolveSupabaseRunRepo(env, {
      telemetry,
      ...(deps.supabaseFetcher !== undefined ? { fetcher: deps.supabaseFetcher } : {}),
    });

  if (runRepo === undefined) {
    telemetry.emit({
      event: "run_repo_not_configured",
      level: "error",
      reason: "run_repo_not_configured",
      surface: "workflow",
      runId: event.payload.runId,
    });
    throw new GuardRefusalError(
      "run_repo_not_configured",
      503,
      "FactoryRunWorkflow requires FACTORY_SUPABASE_URL and FACTORY_SUPABASE_SERVICE_ROLE_KEY",
    );
  }

  const tunnelFetcher: TunnelFetcher = deps.tunnelFetcher ?? {
    fetch: (input, init) => fetch(input, { ...init, redirect: "error" }),
  };
  let bridgeConfig;
  try {
    bridgeConfig = resolveRunnerBridgeConfig(env);
  } catch (err) {
    // `safeExtra` carries variable names only (never values or prefixes).
    const safeExtra =
      err instanceof GuardRefusalError && Object.keys(err.safeExtra).length > 0
        ? { extra: err.safeExtra }
        : {};
    telemetry.emit({
      event: "runner_bridge_config_refused",
      level: "error",
      reason: err instanceof GuardRefusalError ? err.reason : "invalid_dispatch_mode",
      surface: "workflow",
      runId: event.payload.runId,
      ...safeExtra,
    });
    throw err;
  }
  const bridge = createRunnerTunnelBridge({
    config: bridgeConfig,
    fetcher: tunnelFetcher,
    nowMs,
  });

  const artifactStore = new CloudflareR2ArtifactStore(
    adaptCfR2Bucket(env.ARTIFACT_BUCKET, "eu"),
    telemetry,
    nowMs,
  );
  const workflow = new FactoryRunWorkflow({
    dispatchUrl: bridge.dispatchUrl,
    // Credentials come only from the resolver chokepoint, rebuilt from env on every run;
    // they never enter Workflow params or a saved step result.
    accessClientId: bridgeConfig.credentials.accessClientId,
    accessClientSecret: bridgeConfig.credentials.accessClientSecret,
    hmacSecret: bridgeConfig.credentials.hmacSecret,
    telemetry,
    runRepo,
    ...(bridge.reconciler !== undefined ? { reconciler: bridge.reconciler } : {}),
    isTenantErased: (tenantId) => artifactStore.isTenantErased(tenantId),
    tunnelFetcher,
    nowMs,
    dispatchMode: bridgeConfig.mode,
  });

  return workflow.run(event.payload, step);
}

/**
 * `RunnerPurgeWorkflowEntrypoint` wiring (ADR-352 D9, F6, F19). The purge config is rebuilt
 * from env on every run; credentials never enter params or a step result. An unresolvable
 * config leaves the client undefined, so every attempt is unacknowledged and the receipt and
 * `runner_purge_unacknowledged` say so.
 */
export async function runRunnerPurgeWorkflowEntrypoint(
  env: CfRuntimeEnv,
  event: { readonly payload: unknown; readonly timestamp: Date },
  step: WorkflowStepPort,
  deps: {
    readonly telemetry?: TelemetrySink;
    readonly nowMs?: () => number;
    readonly tunnelFetcher?: TunnelFetcher;
  } = {},
): Promise<RunnerPurgeResult> {
  const nowMs = deps.nowMs ?? (() => Date.now());
  const telemetry = deps.telemetry ?? createDefaultSentrySink(nowMs);
  const tunnelFetcher: TunnelFetcher = deps.tunnelFetcher ?? {
    fetch: (input, init) => fetch(input, { ...init, redirect: "error" }),
  };
  let purgeClient: RunnerPurgeClient | undefined;
  let unconfiguredReason = "purge_config_unresolved";
  try {
    const config = resolveRunnerPurgeConfig(env);
    if (config !== null) {
      purgeClient = createRunnerPurgeClient({ config, fetcher: tunnelFetcher, nowMs });
    }
  } catch (err) {
    unconfiguredReason = err instanceof GuardRefusalError ? err.reason : "runner_purge_config_refused";
  }
  const artifactStore = new CloudflareR2ArtifactStore(
    adaptCfR2Bucket(env.ARTIFACT_BUCKET, "eu"),
    telemetry,
    nowMs,
  );
  const workflow = new RunnerPurgeWorkflow({
    purgeClient,
    isTenantErasedByHash: (hash) => artifactStore.isTenantErasedByHash(hash),
    writeReceipt: (input) => artifactStore.writeRunnerPurgeReceipt(input),
    telemetry,
    nowMs,
    unconfiguredReason,
  });
  return workflow.run(event.payload, step);
}
