/**
 * Cloudflare Workers (`workerd`) runtime entry point deployed by
 * `apps/factory-orchestrator/infra/worker.tf`.
 *
 * Bridges Cloudflare bindings (`MAIN_GUARD_DO`, `CALLBACK_INBOX_DO`,
 * `FACTORY_WORKFLOW`, `ARTIFACT_BUCKET`, `COMPOUNDING_QUEUE`) onto the pure
 * provider-agnostic domain classes in `./index.ts`, `./main-guard-do.ts`,
 * `./workflow.ts`, and `./cf-adapters.ts`.
 */

import {
  WorkflowEntrypoint,
  type WorkflowEvent,
  type WorkflowStep,
} from "cloudflare:workers";
import {
  CallbackInboxDO,
  CloudflareDurableCallbackInboxClient,
  adaptCfDurableObjectStorage,
  adaptCfQueueBinding,
  adaptCfR2Bucket,
  adaptCfWorkflowStep,
  type CallbackInboxDONamespace,
  type CfDurableObjectStorageLike,
  type CfNativeQueueLike,
  type CfNativeR2BucketLike,
} from "./cf-adapters.ts";
import type { CompoundingMessage, RunState } from "./contracts.ts";
import {
  CloudflareR2ArtifactStore,
  type QueueBatchPort,
} from "./compounding-pipeline.ts";
import { createWorkerFetchHandler, type FactoryWorkerEnv } from "./index.ts";
import { MainGuardDO, type MainGuardDONamespace } from "./main-guard-do.ts";
import { createDefaultSentrySink } from "./telemetry.ts";
import {
  CloudflareOrchestratorAdapter,
  FactoryRunWorkflow,
  type FactoryRunParams,
  type WorkflowBindingPort,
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
  readonly MAIN_GUARD_DO: MainGuardDONamespace;
  readonly CALLBACK_INBOX_DO: CallbackInboxDONamespace;
  readonly FACTORY_WORKFLOW: WorkflowBindingPort;
  readonly ARTIFACT_BUCKET: CfNativeR2BucketLike;
  readonly COMPOUNDING_QUEUE: CfNativeQueueLike<CompoundingMessage>;
}

/**
 * Cloudflare Durable Object entrypoint for `MainGuardDO` (`new_sqlite_classes`).
 */
export class MainGuardDOEntrypoint {
  private readonly inner: MainGuardDO;

  constructor(
    ctx: { readonly storage: CfDurableObjectStorageLike },
    env: Pick<CfRuntimeEnv, "MAIN_GUARD_INTERNAL_SECRET" | "REPAIR_ATTESTATION_SECRET">,
  ) {
    this.inner = new MainGuardDO({
      storage: adaptCfDurableObjectStorage(ctx.storage),
      internalSecret: env.MAIN_GUARD_INTERNAL_SECRET,
      repairAttestationSecret: env.REPAIR_ATTESTATION_SECRET,
    });
  }

  fetch(request: Request): Promise<Response> {
    return this.inner.fetch(request);
  }
}

/**
 * Cloudflare Durable Object entrypoint for cross-isolate nonce & callback dedup
 * (`new_sqlite_classes`).
 */
export class CallbackInboxDOEntrypoint {
  private readonly inner: CallbackInboxDO;

  constructor(
    ctx: { readonly storage: CfDurableObjectStorageLike },
    env: Pick<CfRuntimeEnv, "MAIN_GUARD_INTERNAL_SECRET">,
  ) {
    this.inner = new CallbackInboxDO({
      storage: adaptCfDurableObjectStorage(ctx.storage),
      internalSecret: env.MAIN_GUARD_INTERNAL_SECRET,
    });
  }

  fetch(request: Request): Promise<Response> {
    return this.inner.fetch(request);
  }
}

/**
 * Cloudflare Workflows entrypoint (`cloudflare_workflow.factory_run`).
 */
export class FactoryRunWorkflowEntrypoint extends WorkflowEntrypoint<
  CfRuntimeEnv,
  FactoryRunParams
> {
  override async run(
    event: WorkflowEvent<FactoryRunParams>,
    step: WorkflowStep,
  ): Promise<unknown> {
    const telemetry = createDefaultSentrySink(() => Date.now());
    const artifactStore = new CloudflareR2ArtifactStore(
      adaptCfR2Bucket(this.env.ARTIFACT_BUCKET, "eu"),
      telemetry,
    );
    const workflow = new FactoryRunWorkflow({
      dispatchUrl: this.env.FACTORY_STAGING_DISPATCH_URL,
      accessClientId: this.env.FACTORY_STAGING_ACCESS_CLIENT_ID,
      accessClientSecret: this.env.FACTORY_STAGING_ACCESS_CLIENT_SECRET,
      hmacSecret: this.env.FACTORY_DISPATCH_HMAC_SECRET,
      telemetry,
      isTenantErased: (tenantId) => artifactStore.isTenantErased(tenantId),
      tunnelFetcher: {
        fetch: (input, init) => fetch(input, { ...init, redirect: "error" }),
      },
      // Staging smoke workflow operates over its own durable step journal; full
      // Postgres RunStateRepository wiring lands in Gate 3.
      runRepo: {
        createRun: async (state: RunState): Promise<void> => {
          void state;
        },
        getRun: async (): Promise<RunState | null> => ({
          runId: event.payload.runId,
          tenantId: event.payload.tenantId,
          projectId: event.payload.projectId,
          repoId: event.payload.repoId,
          stage: event.payload.stage,
          status: "running",
          shipSubstate: "none",
          stageAttempt: event.payload.stageAttempt,
          retryCount: 0,
          executionEpoch: event.payload.executionEpoch,
          version: 1,
          updatedAtIso: event.timestamp.toISOString(),
        }),
        transitionRun: async (_runId, expectedVersion, patch) => ({
          ok: true as const,
          state: {
            runId: event.payload.runId,
            tenantId: event.payload.tenantId,
            projectId: event.payload.projectId,
            repoId: event.payload.repoId,
            stage: patch.stage ?? event.payload.stage,
            status: patch.status ?? "running",
            shipSubstate: patch.shipSubstate ?? "none",
            stageAttempt: patch.stageAttempt ?? event.payload.stageAttempt,
            retryCount: patch.retryCount ?? 0,
            executionEpoch: patch.executionEpoch ?? event.payload.executionEpoch,
            version: expectedVersion + 1,
            updatedAtIso: patch.updatedAtIso ?? event.timestamp.toISOString(),
            ...(patch.terminationReason !== undefined
              ? { terminationReason: patch.terminationReason }
              : {}),
          },
        }),
      },
    });

    return workflow.run(event.payload, adaptCfWorkflowStep(step));
  }
}

function toWorkerEnv(env: CfRuntimeEnv): FactoryWorkerEnv {
  const telemetry = createDefaultSentrySink(() => Date.now());
  const durableInbox = new CloudflareDurableCallbackInboxClient({
    namespace: env.CALLBACK_INBOX_DO,
    shardKey: "factory-inbox-eu-v1",
    internalSecret: env.MAIN_GUARD_INTERNAL_SECRET,
    telemetry,
  });

  const orchestrator = new CloudflareOrchestratorAdapter(env.FACTORY_WORKFLOW, "eu");

  return {
    WORKER_ORIGIN: env.WORKER_ORIGIN,
    CALLBACK_HMAC_SECRET: env.CALLBACK_HMAC_SECRET,
    MAIN_GUARD_INTERNAL_SECRET: env.MAIN_GUARD_INTERNAL_SECRET,
    ...(env.PRIVACY_HMAC_SECRET !== undefined
      ? { PRIVACY_HMAC_SECRET: env.PRIVACY_HMAC_SECRET }
      : {}),
    orchestrator,
    mainGuardNamespace: env.MAIN_GUARD_DO,
    compoundingQueue: adaptCfQueueBinding(env.COMPOUNDING_QUEUE, "eu"),
    artifactBucket: adaptCfR2Bucket(env.ARTIFACT_BUCKET, "eu"),
    durableInbox,
    telemetry,
  };
}

export default {
  async fetch(request: Request, env: CfRuntimeEnv): Promise<Response> {
    return createWorkerFetchHandler(toWorkerEnv(env)).fetch(request);
  },
  async queue(batch: QueueBatchPort<CompoundingMessage>, env: CfRuntimeEnv): Promise<void> {
    return createWorkerFetchHandler(toWorkerEnv(env)).queue(batch);
  },
};
