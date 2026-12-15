/**
 * Shared zero-side-effect allowlisted Sentry-compatible telemetry helpers
 * (mirrors apps/keyward/worker/src/telemetry.js).
 *
 * Kept in a dedicated leaf module so isolated Worker entrypoints (`index.ts`
 * and `dispatch-sink.ts`) share structured telemetry formatting without
 * importing each other's module graphs or top-level runtime state.
 */

import type { TelemetryEvent, TelemetrySink } from "./contracts.ts";

/** Structured Sentry-compatible telemetry payload with allowlisted fields only. */
export interface SentryCompatibleEvent {
  readonly event_id: string;
  readonly timestamp: number;
  readonly platform: "javascript";
  readonly logger: string;
  readonly level: TelemetryEvent["level"];
  readonly tags: Readonly<Record<string, string>>;
  readonly extra: Readonly<Record<string, string | number | boolean>>;
}

/** Builds an allowlisted Sentry-compatible event payload without echoing secrets or PII. */
export function buildSentryCompatibleEvent(
  event: TelemetryEvent,
  nowMs: number,
  component = "factory-orchestrator",
): SentryCompatibleEvent {
  const safeComponent = component.slice(0, 64);
  const tags: Record<string, string> = {
    component: safeComponent,
    event: event.event.slice(0, 100),
  };
  if (event.reason !== undefined) tags["reason"] = event.reason.slice(0, 100);
  if (event.surface !== undefined) tags["surface"] = event.surface.slice(0, 64);

  const extra: Record<string, string | number | boolean> = {};
  if (event.runId !== undefined) extra["runId"] = event.runId.slice(0, 64);
  if (event.repoId !== undefined) extra["repoId"] = event.repoId.slice(0, 64);
  if (event.tenantId !== undefined) extra["tenantId"] = event.tenantId.slice(0, 64);
  if (event.extra !== undefined) {
    for (const [k, v] of Object.entries(event.extra)) {
      extra[k] = typeof v === "string" ? v.slice(0, 128) : v;
    }
  }

  return {
    event_id: crypto.randomUUID().replace(/-/g, ""),
    timestamp: nowMs / 1000,
    platform: "javascript",
    logger: safeComponent,
    level: event.level,
    tags,
    extra,
  };
}

/** Creates a default structured console sink emitting allowlisted Sentry-compatible JSON. */
export function createDefaultSentrySink(
  nowMs: () => number,
  component = "factory-orchestrator",
): TelemetrySink {
  return {
    emit(event: TelemetryEvent): void {
      const payload = JSON.stringify(buildSentryCompatibleEvent(event, nowMs(), component));
      if (event.level === "error") {
        console.error(payload);
      } else if (event.level === "warning") {
        console.warn(payload);
      } else {
        console.info(payload);
      }
    },
  };
}
