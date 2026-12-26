/**
 * Shared zero-side-effect allowlisted Sentry-compatible telemetry helpers
 * (mirrors apps/keyward/worker/src/telemetry.js).
 *
 * Kept in a dedicated leaf module so isolated Worker entrypoints (`index.ts`
 * and `dispatch-sink.ts`) share structured telemetry formatting without
 * importing each other's module graphs or top-level runtime state.
 */

import {
  CONTROL_OR_SEP_RE,
  FORBIDDEN_PROTO_KEYS,
  type TelemetryEvent,
  type TelemetrySink,
} from "./contracts.ts";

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

const TELEMETRY_CONTROL_SEP_RE = new RegExp(CONTROL_OR_SEP_RE.source, "g");

function sanitizeTelemetryString(value: string, maxLen: number): string {
  return value.slice(0, maxLen).replace(TELEMETRY_CONTROL_SEP_RE, " ");
}

/** Builds an allowlisted Sentry-compatible event payload without echoing secrets or PII. */
export function buildSentryCompatibleEvent(
  event: TelemetryEvent,
  nowMs: number,
  component = "factory-orchestrator",
): SentryCompatibleEvent {
  const safeComponent = sanitizeTelemetryString(component, 64);
  const tags: Record<string, string> = {
    component: safeComponent,
    event: sanitizeTelemetryString(event.event, 100),
  };
  if (event.reason !== undefined) tags["reason"] = sanitizeTelemetryString(event.reason, 100);
  if (event.surface !== undefined) tags["surface"] = sanitizeTelemetryString(event.surface, 64);

  const extra: Record<string, string | number | boolean> = {};
  if (event.runId !== undefined) extra["runId"] = sanitizeTelemetryString(event.runId, 64);
  if (event.repoId !== undefined) extra["repoId"] = sanitizeTelemetryString(event.repoId, 64);
  if (event.tenantId !== undefined) extra["tenantId"] = sanitizeTelemetryString(event.tenantId, 64);
  if (event.extra !== undefined) {
    for (const [rawKey, v] of Object.entries(event.extra)) {
      const safeKey = sanitizeTelemetryString(rawKey, 64);
      if (safeKey.length === 0 || FORBIDDEN_PROTO_KEYS.has(safeKey)) {
        continue;
      }
      extra[safeKey] = typeof v === "string" ? sanitizeTelemetryString(v, 128) : v;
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

/**
 * The ADR-352 runner events the Worker emits (Workers Logs; the sink is console-only, never
 * Sentry). Runbook Diagnosis step 2 and the #14327 precondition (viii) predicate match these
 * names exactly; a test pins that every name here is emitted by Worker code.
 */
export const RUNNER_TELEMETRY_EVENTS = [
  "runner_purge_acknowledged",
  "runner_purge_unacknowledged",
  "runner_purge_receipt_conflict",
  "dispatch_response_signature_invalid",
  "reconcile_response_signature_invalid",
  "dispatch_runner_busy_exhausted",
  "dispatch_attempt_in_flight",
  "timeout_ms_exceeds_hetzner_tunnel_cap",
] as const;

/** The closed reasons those events (and the matching terminal run reasons) carry. */
export const RUNNER_TELEMETRY_REASONS = [
  "runner_purge_acknowledged",
  "acknowledged_before_erase",
  "runner_purge_receipt_conflict",
  "deadline_exceeded",
  "tombstone_absent",
  "reschedule_cap_exhausted",
  "purge_workflow_threw",
  "purge_config_unresolved",
  "reconcile_response_signature_invalid",
  "dispatch_response_signature_invalid",
  "dispatch_runner_busy_exhausted",
  "dispatch_attempt_in_flight",
  "dispatch_retryable_upstream",
  "dispatch_tenant_not_admitted",
  "dispatch_stage_timeout_exceeds_runner_cap",
  "reconcile_stale_epoch_rejected",
  "timeout_ms_exceeds_hetzner_tunnel_cap",
  "op_key_required",
  "identifier_embeds_tenant",
  "stage_timeout",
  "stage_failed_runner_restart_aborted",
  "stage_failed_stage_error",
] as const;
