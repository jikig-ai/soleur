/**
 * Cloudflare Workers (`workerd`) runtime entry point deployed by
 * `apps/factory-orchestrator/infra/worker.tf`.
 *
 * Thin `workerd` shell exporting the Durable Object classes, WorkflowEntrypoint,
 * and default `{ fetch, queue }` handler; all pure runtime wiring lives in
 * `./cf-runtime.ts` (zero `"cloudflare:workers"` imports, unit-tested in Bun).
 */

import {
  WorkflowEntrypoint,
  type WorkflowEvent,
  type WorkflowStep,
} from "cloudflare:workers";
import {
  CallbackInboxDO,
  adaptCfDurableObjectStorage,
  adaptCfWorkflowStep,
  type CfDurableObjectStorageLike,
} from "./cf-adapters.ts";
import {
  createCfRuntimeHandler,
  runFactoryWorkflowEntrypoint,
  runRunnerPurgeWorkflowEntrypoint,
  type CfRuntimeEnv,
} from "./cf-runtime.ts";
import { GuardRefusalError, type CompoundingMessage } from "./contracts.ts";
import type { QueueBatchPort } from "./compounding-pipeline.ts";
import { MainGuardDO } from "./main-guard-do.ts";
import { createDefaultSentrySink } from "./telemetry.ts";
import type { RunnerPurgeParams } from "./runner-purge-workflow.ts";
import type { FactoryRunParams } from "./workflow.ts";

export type { CfRuntimeEnv };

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
    return runFactoryWorkflowEntrypoint(
      this.env,
      event,
      adaptCfWorkflowStep(step),
    );
  }
}

/**
 * Cloudflare Workflows entrypoint for the runner purge (`cloudflare_workflow.runner_purge`,
 * binding `RUNNER_PURGE_WORKFLOW`, ADR-352 F6). Params are exactly `{ tenantIdHash, deadlineMs }`.
 */
export class RunnerPurgeWorkflowEntrypoint extends WorkflowEntrypoint<
  CfRuntimeEnv,
  RunnerPurgeParams
> {
  override async run(
    event: WorkflowEvent<RunnerPurgeParams>,
    step: WorkflowStep,
  ): Promise<unknown> {
    return runRunnerPurgeWorkflowEntrypoint(
      this.env,
      event,
      adaptCfWorkflowStep(step),
    );
  }
}

export default {
  async fetch(request: Request, env: CfRuntimeEnv): Promise<Response> {
    try {
      return await createCfRuntimeHandler(env).fetch(request);
    } catch (err) {
      const status = err instanceof GuardRefusalError ? err.statusCode : 500;
      const reason = err instanceof GuardRefusalError ? err.reason : "internal_error";
      const errName = err instanceof Error ? err.name : typeof err;
      createDefaultSentrySink(() => Date.now()).emit({
        event: "cf_entrypoint_unhandled_error",
        level: "error",
        reason,
        surface: "cf_entrypoint",
        extra: { status, errName },
      });
      return new Response(JSON.stringify({ reason }), {
        status,
        headers: {
          "content-type": "application/json",
          "cache-control": "no-store",
        },
      });
    }
  },
  async queue(batch: QueueBatchPort<CompoundingMessage>, env: CfRuntimeEnv): Promise<void> {
    return createCfRuntimeHandler(env).queue(batch);
  },
};
