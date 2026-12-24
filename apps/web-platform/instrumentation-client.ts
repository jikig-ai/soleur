import * as Sentry from "@sentry/nextjs";
import { SignedOutError } from "@/lib/auth/revocation-bounce";
import { PII_KEY_RE } from "@/lib/client-observability";
import { TOKEN_PATH_PREFIXES } from "@/lib/sentry-url-sanitize";

// The browser start of Sentry (#14616). Next loads THIS file name, before any page becomes interactive.
// The start used to sit in a config file that only Sentry's webpack plugin reads; Turbopack ignored it
// without a word. `scripts/assert-browser-sentry-start.sh` fails the image build when the start is not in
// the scripts that every page loads.
//
// What may leave a visitor's browser is fixed by conditions C1 to C8 in
// knowledge-base/project/plans/2026-12-24-bug-browser-error-reports-off-in-production-plan.md, and the
// published privacy texts describe it. `test/instrumentation-client-envelope*.test.ts` reads whole
// envelopes to hold it: one error event per failure, no tracing, no session ping, no locale, and no
// token, email, document name, label or conversation text in it.
//
// To stop the reports, set `enabled: false` below and keep this file. Never revert the change that added it:
// that would publish privacy texts again that are not true. The plan's "If it goes wrong" table has the steps.

// ---------------------------------------------------------------------------------------------------
// String clean-up. Every step is linear in the length of the string: this runs on the main thread. So no
// pattern may search to the end of the text from each place where it could start.
// ---------------------------------------------------------------------------------------------------

const DOTTED_RUN = /[\w-]+(?:\.[\w-]+)*/g;
const JWT_START = /eyJ[\w-]/;
const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi;
const WHOLE_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// A run between spaces, quotes, brackets and slashes that holds an `@` (or `%40`) after its first
// character. Any letter counts, so `josé@example.com` matches. The slash keeps `node_modules/@scope/x`.
const EMAIL_RUN = /[^\s"'<>()[\]{}/]+/g;
const HAS_AT = /.(?:@|%(?:25)*40)/;

// Paths whose tail is a document or legal-text name. Names hold spaces, `?` and `#`, and our own calls
// use the raw path, so nothing in the string says where the name ends.
const DOCUMENT_PATH_PREFIXES = [
  "/dashboard/kb/",
  "/api/kb/content/",
  "/api/kb/file/",
  "/api/kb/c4/",
  "/dashboard/approvals/legal/",
  "/api/legal-acceptance/",
];

/** Matches any of the prefixes, with their slashes plain or percent-encoded. */
function prefixSource(prefixes: readonly string[]): string {
  return `(${prefixes.map((p) => p.replaceAll("/", "(?:/|%(?:25)*2F)")).join("|")})`;
}
const DOCUMENT_PATH = new RegExp(`${prefixSource(DOCUMENT_PATH_PREFIXES)}[^\\n\\r]+`, "gi");
const TOKEN_PATH = new RegExp(`${prefixSource(TOKEN_PATH_PREFIXES)}[^\\s"'<>()]+`, "gi");

// Our own built files. Their names hold nothing of a visitor's, and a changed name would no longer match
// its source map. Today's names would pass unchanged anyway; this guards against another naming scheme.
const BUILT_FILE = /^(?:app:\/\/|https?:\/\/[^/?#\s]+)?\/_next\/static\/[^?#\s]+$/;

/** Cuts `?` or `#` and the rest off each address in the text; "React error #418" is not an address. */
function cutAddressTails(text: string): string {
  return text.replace(/[^\s"']+/g, (run) => {
    const slash = run.indexOf("/");
    const afterPath = slash < 0 ? -1 : run.slice(slash).search(/[?#]/);
    const parameter = run.search(/[?#][\w.%[\]-]*=/);
    const cuts = [afterPath < 0 ? -1 : slash + afterPath, parameter].filter((i) => i >= 0);
    return cuts.length > 0 ? run.slice(0, Math.min(...cuts)) : run;
  });
}

/** JSON parse errors quote the text they failed on: a chat frame, a response body. */
function dropQuotedJson(text: string): string {
  const end = text.lastIndexOf(" is not valid JSON");
  const quote = text.search(/["']/);
  if (end >= 0 && quote >= 0 && quote < end) return `${text.slice(0, quote)}<text>${text.slice(end)}`;
  // Safari: `JSON Parse error: Unexpected identifier "…"`.
  if (quote >= 0 && text.includes("JSON Parse error")) return `${text.slice(0, quote)}<text>`;
  return text;
}

/** Cuts a run from the first part that opens a JWT (`eyJ…`) and has two more parts behind it. */
function dropJwt(run: string): string {
  const parts = run.split(".");
  const first = parts.findIndex((part, i) => i + 2 < parts.length && JWT_START.test(part));
  if (first < 0) return run;
  const before = parts[first].slice(0, parts[first].search(JWT_START));
  return [...parts.slice(0, first), `${before}<jwt-redacted>`].join(".");
}

/** The SDK writes elements as `[HTMLElement: button[aria-label="…"]]`, labels included. */
function dropElements(text: string): string {
  const start = text.indexOf("[HTMLElement:");
  if (start < 0) return text;
  // A label can hold any bracket, so with a quote there is no safe end: everything after the start goes. It
  // also goes when the last element has no end, because its text was cut off.
  const end = text.includes('"', start) ? -1 : text.lastIndexOf("]");
  const rest = end < text.lastIndexOf("[HTMLElement:") ? "" : text.slice(end + 1);
  return `${text.slice(0, start)}[HTMLElement]${rest}`;
}

export function scrubString(text: string): string {
  if (BUILT_FILE.test(text)) return text;
  return cutAddressTails(dropElements(dropQuotedJson(text)).replace(DOCUMENT_PATH, "$1<path>"))
    .replace(DOTTED_RUN, dropJwt)
    .replace(TOKEN_PATH, "$1<token>")
    .replace(EMAIL_RUN, (run) => (HAS_AT.test(run) ? "<email-redacted>" : run))
    .replace(UUID, "<uuid>");
}

// ---------------------------------------------------------------------------------------------------
// Event clean-up. Always builds a copy: parts of an event are still the caller's own objects.
// ---------------------------------------------------------------------------------------------------

// Fields that hold a file name, a piece of a conversation or typed text whatever their value looks like.
const CONTENT_KEY = /^(?:filename|file_name|rawPrefix|shape|newValue)$/i;
// The whole value is an address, so a space in it does not end the query.
const ADDRESS_KEY = /^(?:url|from|to|href|referer|http\.url)$/i;
const MAX_RAW_TYPE = 64;
// The SDK flattens values below depth 3 before this runs; the limit only guards against a loop.
const MAX_DEPTH = 12;

interface Scope {
  /** Remove account and content fields by name. Off for stack frames, which need their `filename`. */
  dropFields: boolean;
  keepConversationId: boolean;
}
const TEXT_ONLY: Scope = { dropFields: false, keepConversationId: false };
const FIELDS: Scope = { dropFields: true, keepConversationId: false };
const REPORT_FIELDS: Scope = { dropFields: true, keepConversationId: true };

function scrubField(key: string, value: string, scope: Scope): string {
  if (scope.keepConversationId && key === "conversationId" && WHOLE_UUID.test(value)) return value;
  const tail = ADDRESS_KEY.test(key) ? value.search(/[?#]/) : -1;
  // A document path is reduced as a whole first: its name may hold the `?` that would cut it here.
  const clean = scrubString(tail < 0 ? value : value.replace(DOCUMENT_PATH, "$1<path>").replace(/[?#][\s\S]*$/, ""));
  return scope.dropFields && key.toLowerCase() === "rawtype" ? clean.slice(0, MAX_RAW_TYPE) : clean;
}

function scrubValue(value: unknown, scope: Scope, depth = 0): unknown {
  if (typeof value === "string") return scrubString(value);
  if (typeof value === "function") return undefined;
  if (typeof value !== "object" || value === null) return value;
  if (depth >= MAX_DEPTH) return "[Truncated]";
  if (Array.isArray(value)) return value.map((item) => scrubValue(item, scope, depth + 1));

  const copy: Record<string, unknown> = {};
  for (const [key, item] of Object.entries(value)) {
    if (scope.dropFields && (PII_KEY_RE.test(key) || CONTENT_KEY.test(key))) continue;
    copy[scrubString(key)] =
      typeof item === "string" ? scrubField(key, item, scope) : scrubValue(item, scope, depth + 1);
  }
  return copy;
}

// Written by the SDK or the build. `sdkProcessingMetadata` links back to live SDK objects and is
// removed by the SDK before sending.
const UNTOUCHED = new Set([
  "release", "environment", "event_id", "sdk", "debug_meta", "sdkProcessingMetadata",
]);
const SCOPES: Record<string, Scope> = {
  extra: REPORT_FIELDS,
  tags: FIELDS,
  breadcrumbs: REPORT_FIELDS,
  contexts: FIELDS,
  request: FIELDS,
  spans: FIELDS,
};

export function scrubEvent<T extends Sentry.Event>(event: T): T {
  const clean: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(event)) {
    if (key === "user") continue;
    clean[key] = UNTOUCHED.has(key) ? value : scrubValue(value, SCOPES[key] ?? TEXT_ONLY);
  }
  const { extra, request } = clean as Sentry.Event;
  if (extra) {
    // The SDK's own additions when a listener or a plain object throws: both hold element labels.
    delete extra.arguments;
    delete extra.__serialized__;
  }
  if (request) delete request.query_string;
  // Safe: only optional fields are removed, and every other value keeps its kind.
  return clean as T;
}

// ---------------------------------------------------------------------------------------------------
// Hooks.
// ---------------------------------------------------------------------------------------------------

const CLEAN_UP_FAILED = "An error report was dropped because its clean-up failed.";

let cleanUpFailureLogged = false;
function logCleanUpFailure(): void {
  if (cleanUpFailureLogged) return;
  cleanUpFailureLogged = true;
  // Never the error itself: its text may be the value that could not be cleaned.
  console.error(CLEAN_UP_FAILED);
}

let cleanUpNoticeSent = false;
/**
 * Goes out once in place of the dropped report. Without it, a clean-up that fails in every browser would
 * look the same as no errors at all. Built new: it takes nothing from the report, not even its id.
 */
function cleanUpNotice(): Sentry.ErrorEvent | null {
  if (cleanUpNoticeSent || sentInTotal >= MAX_PER_PAGE_LOAD) return null;
  cleanUpNoticeSent = true;
  sentInTotal += 1;
  const last = sentInTotal === MAX_PER_PAGE_LOAD ? { cap: "page-load" } : {};
  return {
    type: undefined,
    event_id: crypto.randomUUID().replaceAll("-", ""),
    timestamp: Date.now() / 1000,
    platform: "javascript",
    level: "error",
    message: CLEAN_UP_FAILED,
    environment: process.env.NODE_ENV,
    release,
    tags: { feature: "error-reporting", op: "clean-up-failed", ...last },
  };
}

/**
 * Drops the payload when its hook throws. The SDK would otherwise report the throw as an event of its
 * own, and such events skip `beforeSend`, so they would carry the raw page address.
 */
function failClosed<A extends unknown[], R>(hook: (...args: A) => R): (...args: A) => R | null {
  return (...args) => {
    try {
      return hook(...args);
    } catch {
      logCleanUpFailure();
      return null;
    }
  };
}

// Per key, so that one noisy widget cannot use up another report's budget. In total, because a message
// with a changing number makes a new key each time. Only events that are sent count toward either.
const MAX_PER_KEY = 5;
const MAX_PER_PAGE_LOAD = 50;
const sentPerKey = new Map<string, number>();
let sentInTotal = 0;

/** Takes the CLEANED event: raw texts that differ only by an id would each count as new. */
function withinCaps(event: Sentry.Event): boolean {
  const text = event.message ?? event.exception?.values?.at(-1)?.value;
  const key = JSON.stringify([event.tags?.feature, event.tags?.op, text]);
  const sent = sentPerKey.get(key) ?? 0;
  if (sent >= MAX_PER_KEY || sentInTotal >= MAX_PER_PAGE_LOAD) return false;
  sentPerKey.set(key, sent + 1);
  sentInTotal += 1;
  return true;
}

function cleanBreadcrumb(
  breadcrumb: Sentry.Breadcrumb,
  hint?: Sentry.BreadcrumbHint,
): Sentry.Breadcrumb | null {
  // Console text can hold anything; and that somebody typed does not help to find a fault.
  if (breadcrumb.category === "console" || breadcrumb.category === "ui.input") return null;
  if (!breadcrumb.category?.startsWith("ui.")) return breadcrumb;
  // The SDK's text for a click holds the element's labels: file names, companies, member emails.
  const tagName: unknown = hint?.event?.target?.tagName;
  const { "ui.component_name": _componentName, ...data } = breadcrumb.data ?? {};
  return { ...breadcrumb, message: typeof tagName === "string" ? tagName.toLowerCase() : "element", data };
}

/** Second line: the SDK's reports about its own errors skip `beforeSend`. Cannot drop, must not throw. */
function stripInternalEvent(event: Sentry.Event, hint?: Sentry.EventHint): void {
  try {
    if ((hint?.data as { __sentry__?: boolean } | undefined)?.__sentry__ !== true) return;
    delete event.request;
    delete event.transaction;
    delete event.breadcrumbs;
    delete event.extra;
    delete event.contexts;
    delete event.tags;
    for (const exception of event.exception?.values ?? []) {
      exception.value = "Internal error of the error reporter";
      for (const frame of exception.stacktrace?.frames ?? []) {
        if (frame.filename) frame.filename = scrubString(frame.filename);
      }
    }
    event.message = "Internal error of the error reporter";
  } catch {
    logCleanUpFailure();
  }
}

// ---------------------------------------------------------------------------------------------------
// Start.
// ---------------------------------------------------------------------------------------------------

// The performance probe sets this marker before it navigates (ADR-259). Its value never goes on an event.
const probeArmed = (() => {
  try {
    return sessionStorage.getItem("soleur.perf-probe") === "1";
  } catch {
    return false; // storage is blocked, or absent under Node
  }
})();

// Ties an event to the deployed build. next.config.ts puts both values into the client scripts. Without
// them (vitest, `next dev`) there is no release, so local errors do not create a phantom one.
const version = process.env.BUILD_VERSION ?? "dev";
const sha = process.env.BUILD_SHA ?? "dev";
const release = version === "dev" && sha === "dev" ? undefined : `web-platform@${version}+${sha}`;

// `@sentry/nextjs` adds these by itself, so leaving them out of our own list would not be enough.
// `BrowserTracing` changes `fetch` and adds trace headers even at a sampling rate of 0.
const unwantedIntegrations = new Set([
  "BrowserSession",
  "CultureContext",
  ...(probeArmed ? [] : ["BrowserTracing"]),
]);

// This runs before React on every page: a throw here would stop the whole app.
try {
  const client = Sentry.init({
    dsn: process.env.NEXT_PUBLIC_SENTRY_DSN,
    enabled: process.env.NODE_ENV === "production",
    environment: process.env.NODE_ENV,
    release,
    integrations: (defaults) => defaults.filter(({ name }) => !unwantedIntegrations.has(name)),
    // A function, not a rate: the server marks most pages "not sampled", and the SDK follows that mark
    // before it reads a rate. For visitors neither option may exist, not even as 0.
    ...(probeArmed ? { tracesSampler: () => 1 } : {}),
    // Otherwise the SDK also sends counts of the events that were dropped here.
    sendClientReports: false,
    // Both are on by default and pass neither the clean-up nor the caps.
    enableLogs: false,
    enableMetrics: false,
    beforeSend: failClosed((event: Sentry.ErrorEvent, hint?: Sentry.EventHint) => {
      // The report helpers drop it too; this covers a direct capture and an unhandled rejection.
      if (hint?.originalException instanceof SignedOutError) return null;
      if (sentInTotal >= MAX_PER_PAGE_LOAD) return null; // before the clean-up: a stuck page keeps throwing
      let clean: Sentry.ErrorEvent;
      try {
        clean = scrubEvent(event);
      } catch {
        logCleanUpFailure();
        return cleanUpNotice();
      }
      if (!withinCaps(clean)) return null;
      // Says on the last event that this tab reports nothing more.
      if (sentInTotal === MAX_PER_PAGE_LOAD) clean.tags = { ...clean.tags, cap: "page-load" };
      return clean;
    }),
    // Probe only. Transactions and spans do not pass through `beforeSend`.
    beforeSendTransaction: failClosed(scrubEvent),
    beforeSendSpan: (span) => {
      try {
        return scrubValue(span, FIELDS) as typeof span; // safe: the required fields are not dropped by name
      } catch {
        logCleanUpFailure();
        return { ...span, description: undefined, data: {} }; // may not return null
      }
    },
    beforeBreadcrumb: failClosed(cleanBreadcrumb),
  });
  client?.on("beforeSendEvent", stripInternalEvent);
} catch {
  console.error("Error reporting could not start.");
}

// Next calls this on each client-side navigation. It does nothing while `BrowserTracing` is absent.
export const onRouterTransitionStart = Sentry.captureRouterTransitionStart;
