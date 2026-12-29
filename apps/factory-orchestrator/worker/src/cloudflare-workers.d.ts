/**
 * Minimal ambient type declarations for Cloudflare Workers' built-in
 * `cloudflare:workers` runtime module.
 *
 * Kept intentionally narrow so `worker/tsconfig.json` stays zero-dependency
 * (`"types": []`) and pure domain modules (`contracts.ts`, `merge-service.ts`,
 * `workflow-validator.ts`, `conformance-engine.ts`) never import Cloudflare
 * runtime types.
 */
declare module "cloudflare:workers" {
  export interface WorkflowEvent<Payload = unknown> {
    readonly payload: Payload;
    readonly timestamp: Date;
    readonly instanceId: string;
  }

  export interface WorkflowStep {
    do<T>(name: string, callback: () => Promise<T>): Promise<T>;
    waitForEvent<T>(
      name: string,
      options: { readonly type: string; readonly timeout?: string | number },
    ): Promise<{ readonly payload: T; readonly timestamp: Date; readonly type: string }>;
    /** Durable sleep; does not count toward the per-instance step limit. */
    sleep(name: string, duration: number | string): Promise<void>;
  }

  export abstract class WorkflowEntrypoint<Env = unknown, Params = unknown> {
    protected readonly ctx: unknown;
    protected readonly env: Env;
    constructor(ctx: unknown, env: Env);
    abstract run(event: WorkflowEvent<Params>, step: WorkflowStep): Promise<unknown>;
  }
}
