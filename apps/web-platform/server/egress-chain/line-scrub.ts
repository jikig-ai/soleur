/**
 * The B-3 line scrubber (#11637 PR-3b2 Phase 6; CLO B-3, AC-B6; plan "P7 logs").
 *
 * The injector writes one audit line per request (host and path) and the hook relays the injector's output on its own
 * stdout and stderr. Nothing of a child's output reaches the dispatcher's logger raw, at any level: each line is reduced to
 * a closed set of fields, and everything else (path, query, body, headers, free text, a non-JSON line) is dropped.
 *
 *   - `level`: one of `LEVELS`, else absent.
 *   - `host`: the request host when it is EXACTLY one of the given inject hosts, `"other"` when a host is named but is not
 *     one, else absent. A host carrying a path, port, query or userinfo is "other" (never echoed).
 *   - `status`: an integer 100-599, else absent.
 *   - `method`: one of `METHODS`, else absent.
 *
 * A line longer than `MAX_LINE_CHARS` (UTF-16 units) is dropped whole (and the rest of it up to the next newline), so a child cannot grow
 * the buffer. Pure: no logger, no Sentry, no environment.
 */
import type { Readable } from "node:stream";

export const MAX_LINE_CHARS = 16 * 1024;

const LEVELS = Object.freeze(["trace", "debug", "info", "warn", "warning", "error", "fatal"] as const);
const METHODS = Object.freeze(["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "CONNECT"] as const);
const HOST_KEYS = Object.freeze(["host", "request_host", "upstream_host", "server_name", "sni"] as const);
const STATUS_KEYS = Object.freeze(["status", "status_code", "response_status"] as const);
const METHOD_KEYS = Object.freeze(["method", "request_method"] as const);
const LEVEL_KEYS = Object.freeze(["level", "lvl", "severity"] as const);

export interface ScrubbedLine {
  level?: (typeof LEVELS)[number];
  host?: string;
  status?: number;
  method?: (typeof METHODS)[number];
}

const firstString = (o: Record<string, unknown>, keys: readonly string[]): string | undefined => {
  for (const k of keys) {
    const v = o[k];
    if (typeof v === "string") return v;
  }
  return undefined;
};

/** Reduces one child output line to the closed field set; `null` when the line is not a JSON object (dropped whole). */
export function scrubChildLine(line: string, injectHosts: readonly string[]): ScrubbedLine | null {
  if (line.length > MAX_LINE_CHARS) return null;
  let parsed: unknown;
  try {
    parsed = JSON.parse(line);
  } catch {
    return null;
  }
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) return null;
  const o = parsed as Record<string, unknown>;
  const out: ScrubbedLine = {};
  const level = firstString(o, LEVEL_KEYS)?.toLowerCase();
  if (level && (LEVELS as readonly string[]).includes(level)) out.level = level as ScrubbedLine["level"];
  const host = firstString(o, HOST_KEYS);
  if (host !== undefined) out.host = injectHosts.includes(host.toLowerCase()) ? host.toLowerCase() : "other";
  for (const k of STATUS_KEYS) {
    const v = o[k];
    if (typeof v === "number" && Number.isInteger(v) && v >= 100 && v <= 599) {
      out.status = v;
      break;
    }
  }
  const method = firstString(o, METHOD_KEYS)?.toUpperCase();
  if (method && (METHODS as readonly string[]).includes(method)) out.method = method as ScrubbedLine["method"];
  return out;
}

/**
 * Splits a child stream into lines (bounded, see `MAX_LINE_CHARS`) and hands each scrubbed line to `emit`; a line the
 * scrubber drops is counted in `dropped` and never emitted. The raw bytes never leave this function.
 */
export function pipeScrubbedLines(
  stream: Readable | null | undefined,
  injectHosts: readonly string[],
  emit: (line: ScrubbedLine) => void,
  dropped: () => void = () => {},
): void {
  if (!stream) return;
  let buf = "";
  let skipping = false;
  stream.setEncoding("utf8");
  stream.on("data", (chunk: string) => {
    let rest = chunk;
    for (;;) {
      const nl = rest.indexOf("\n");
      if (nl === -1) {
        if (!skipping) {
          buf += rest;
          if (buf.length > MAX_LINE_CHARS) {
            buf = "";
            skipping = true;
            dropped();
          }
        }
        return;
      }
      const piece = rest.slice(0, nl);
      rest = rest.slice(nl + 1);
      if (skipping) {
        skipping = false;
        continue;
      }
      const line = (buf + piece).replace(/\r$/, "");
      buf = "";
      if (line.length === 0) continue;
      const scrubbed = scrubChildLine(line, injectHosts);
      if (scrubbed) emit(scrubbed);
      else dropped();
    }
  });
  stream.on("error", () => {});
}
