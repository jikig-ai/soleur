/**
 * The runner's only log writer (ADR-352 D12, plan Guard 2). Every line is one JSON object on
 * stdout whose keys are limited to {@link LOG_KEYS} and whose event is one of {@link LOG_EVENTS},
 * both from the shared wire contract. No other module under `src/` writes to stdout, stderr or
 * `console` (a source scan in `test/log-allowlist.test.ts` pins that).
 *
 * A key outside the allowlist fails `typecheck` through {@link LogFields}; at runtime it throws
 * when the logger was created with `strict: true` (tests) and is otherwise dropped, with one
 * `log_field_dropped` line naming the key. Strictness is an injected option, never an
 * environment variable.
 */

import {
  LOG_EVENTS,
  LOG_KEYS,
  LOG_LEVELS,
  type LogEvent,
  type LogKey,
  type LogLevel,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { CONTROL_OR_SEP_RE } from "../../factory-orchestrator/contract/bytes.ts";

/** The typed field set of one log line; `level` defaults per event. */
export type LogFields = { readonly event: LogEvent; readonly level?: LogLevel } & Partial<
  Readonly<Record<Exclude<LogKey, "event" | "level">, string>>
>;

/** A log function bound to one sink. */
export type LogFn = (fields: LogFields) => void;

/** Where finished lines go (one JSON object per call, no trailing newline). */
export type LogSink = (line: string) => void;

/** Level used when a call names none. */
const DEFAULT_LEVEL: Readonly<Record<LogEvent, LogLevel>> = {
  request_refused: "warn",
  stage_completed: "info",
  callback_retry: "warn",
  callback_abandoned: "error",
  callback_rejected: "error",
  callback_tls_negotiated: "info",
  sweeper_run: "info",
  invariant_violation: "error",
  log_field_dropped: "warn",
  fatal: "error",
};

const MAX_VALUE_LENGTH = 256;

/** Error thrown by a strict logger on a field outside the D12 allowlist or a malformed value. */
export class LogAllowlistError extends Error {
  override readonly name = "LogAllowlistError";
}

function isMember<T extends string>(set: ReadonlyArray<T>, value: unknown): value is T {
  return typeof value === "string" && set.some((member) => member === value);
}

/** Default sink: one line on stdout. The only stdout write under `src/`. */
export function stdoutSink(line: string): void {
  process.stdout.write(`${line}\n`);
}

/**
 * Creates a logger.
 *
 * @param options.sink - Line destination; {@link stdoutSink} in production, a capture in tests.
 * @param options.strict - `true` throws {@link LogAllowlistError} on a stray key or bad value;
 *   `false` drops it and emits `log_field_dropped`.
 * @returns The log function.
 */
export function createLogger(options: { readonly sink: LogSink; readonly strict: boolean }): LogFn {
  const { sink, strict } = options;
  const emitDropped = (key: string): void => {
    const safe = key.replace(/[^A-Za-z0-9_]/g, "").slice(0, 64) || "unnamed";
    sink(JSON.stringify({ level: DEFAULT_LEVEL.log_field_dropped, event: "log_field_dropped", reason: safe }));
  };
  return (fields: LogFields): void => {
    const input: Readonly<Record<string, unknown>> = fields;
    const event = input["event"];
    if (!isMember(LOG_EVENTS, event)) {
      if (strict) throw new LogAllowlistError("log: event outside LOG_EVENTS");
      emitDropped("event");
      return;
    }
    const rawLevel = input["level"];
    let level: LogLevel = DEFAULT_LEVEL[event];
    if (rawLevel !== undefined) {
      if (isMember(LOG_LEVELS, rawLevel)) {
        level = rawLevel;
      } else if (strict) {
        throw new LogAllowlistError("log: level outside LOG_LEVELS");
      } else {
        emitDropped("level");
      }
    }
    const out: Record<string, string> = { level, event };
    const dropped: string[] = [];
    for (const key of Object.keys(input)) {
      if (key === "event" || key === "level") continue;
      const value = input[key];
      if (value === undefined) continue;
      const allowed = isMember(LOG_KEYS, key);
      const wellFormed =
        typeof value === "string" && value.length <= MAX_VALUE_LENGTH && !CONTROL_OR_SEP_RE.test(value);
      if (!allowed || !wellFormed) {
        if (strict) throw new LogAllowlistError(`log: field outside the D12 allowlist or malformed (${key})`);
        dropped.push(key);
        continue;
      }
      out[key] = value;
    }
    sink(JSON.stringify(out));
    for (const key of dropped) emitDropped(key);
  };
}
