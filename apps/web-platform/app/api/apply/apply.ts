// Sibling helper for /api/apply per cq-nextjs-route-files-http-only-exports
// (route files may only export HTTP method handlers in Next.js 15 App Router).
// Holds the parsed form contract, per-IP throttle, bounded body reader,
// allow-list validation, Supabase insert, Buttondown opt-in, and ops notice.
import { getServiceClient } from "@/lib/supabase/service";
import {
  SlidingWindowCounter,
  startPruneInterval,
} from "@/server/rate-limiter";
import {
  reportSilentFallback,
  warnSilentFallback,
} from "@/server/observability";
import { sendBetaApplicationOpsNotice } from "@/server/ops-notice";
import {
  subscribeToWaitlist,
  type WaitlistTag,
} from "@/app/api/waitlist/waitlist";
import rawContract from "./apply-form-contract.json";

interface ApplyContractField {
  type: "string" | "enum" | "email" | "checkbox";
  required: boolean;
  maxLength?: number;
  allowedValues?: readonly string[];
  requiredWhen?: { field: string; equals: string };
}

interface ApplyFormContract {
  version: number;
  maxBodyBytes: number;
  honeypotField: string;
  acceptedHoneypotFields?: readonly string[];
  retiredHoneypotFields?: readonly string[];
  redirects: {
    received: string;
    notAFit: string;
    error: string;
    form: string;
  };
  fields: Record<string, ApplyContractField>;
}

// Parsed once at module load (test oracle shared with Wave 2b docs tests).
// Narrowing via `as ApplyFormContract` is verified by `migration-200-beta-applications.test.ts`
// and `validateFields` explicit runtime presence checks below (no non-null `!` assertions).
export const APPLY_CONTRACT: ApplyFormContract = rawContract as ApplyFormContract;

const ALLOWED_ENUM_SETS: ReadonlyMap<string, ReadonlySet<string>> = new Map(
  Object.entries(APPLY_CONTRACT.fields).flatMap(([name, def]) =>
    Array.isArray(def.allowedValues)
      ? [[name, new Set(def.allowedValues)] as const]
      : [],
  ),
);

const ACTIVE_HONEYPOT_FIELDS: readonly string[] =
  Array.isArray(APPLY_CONTRACT.acceptedHoneypotFields) &&
  APPLY_CONTRACT.acceptedHoneypotFields.length > 0
    ? APPLY_CONTRACT.acceptedHoneypotFields
    : [APPLY_CONTRACT.honeypotField];

const KNOWN_FIELD_NAMES: ReadonlySet<string> = new Set([
  ...Object.keys(APPLY_CONTRACT.fields),
  ...ACTIVE_HONEYPOT_FIELDS,
  ...(APPLY_CONTRACT.retiredHoneypotFields ?? []),
]);

// Strictly linear email check (disjoint character classes around dots — zero quadratic backtracking).
const EMAIL_RE = /^[^\s@]+@[^\s@.]+(?:\.[^\s@.]+)+$/;

// Single-line fields must reject C0 controls, DEL, and Unicode line/paragraph separators (escaped per cq-regex-unicode-separators-escape-only).
// eslint-disable-next-line no-control-regex
const SINGLE_LINE_FORBIDDEN_RE = /[\x00-\x1f\x7f\u2028\u2029]/;
const SINGLE_LINE_FIELDS: ReadonlySet<string> = new Set([
  "product_name",
  "product_url",
  "launch_date",
  "email",
]);
// Defense-in-depth against stored XSS if product_url is ever rendered as an href in a future admin UI.
const DANGEROUS_URL_SCHEME_RE = /^(?:javascript|data|vbscript):/i;

const MAX_PER_WINDOW = 5;
const WINDOW_MS = 60_000;
const APPLY_SUPABASE_TIMEOUT_MS = 10_000;

const applyThrottle = new SlidingWindowCounter({
  windowMs: WINDOW_MS,
  maxRequests: MAX_PER_WINDOW,
});
startPruneInterval(applyThrottle);

// Separate throttle for origin-rejection Sentry warnings so unauthenticated
// origin-flood probes cannot exhaust Sentry quota without interfering with
// legitimate submission rate-limit buckets.
const originRejectWarnThrottle = new SlidingWindowCounter({
  windowMs: WINDOW_MS,
  maxRequests: MAX_PER_WINDOW,
});
startPruneInterval(originRejectWarnThrottle);

// Separate throttle for submission-rejection Sentry warnings (parse/validate
// failures and honeypot trips). Same flood rationale as the origin throttle.
const submitRejectWarnThrottle = new SlidingWindowCounter({
  windowMs: WINDOW_MS,
  maxRequests: MAX_PER_WINDOW,
});
startPruneInterval(submitRejectWarnThrottle);

/** Static rejection reason plus, when known, the contract field NAME (never its value). */
interface RejectDetail {
  reason: string;
  field?: string;
}

/**
 * Throttled, PII-free warning for a submission that never reaches the insert.
 * `extra` carries only a static reason and a contract field NAME: never a
 * submitted value, never a client-supplied (unknown) field name. Passes `null`
 * per #8629 so pino's mirrorToSentry does not strip the feature/op tags.
 */
function warnSubmitRejected(
  ip: string,
  op: "validate" | "honeypot",
  detail?: RejectDetail,
): void {
  if (!submitRejectWarnThrottle.isAllowed(ip)) return;
  if (op === "honeypot") {
    warnSilentFallback(null, {
      feature: "beta-apply",
      op,
      message: "apply honeypot tripped",
    });
    return;
  }
  const extra: Record<string, string> = { reason: detail?.reason ?? "unknown" };
  if (detail?.field) extra.field = detail.field;
  warnSilentFallback(null, {
    feature: "beta-apply",
    op,
    message: `apply submission rejected: ${extra.reason}`,
    extra,
  });
}

/** Return true iff an origin-rejection warning for this IP should be emitted to Sentry. */
export function shouldEmitOriginRejectWarn(req: Request): boolean {
  const ip = req.headers.get("cf-connecting-ip")?.trim() || "unknown";
  return originRejectWarnThrottle.isAllowed(ip);
}

const PRODUCTION_APPLY_EXTRA_ORIGINS: ReadonlySet<string> = new Set([
  "https://soleur.ai",
]);

const DEV_APPLY_EXTRA_ORIGINS: ReadonlySet<string> = new Set([
  "https://soleur.ai",
  "http://localhost:8080",
  "http://127.0.0.1:8080",
]);

/**
 * Extra origins permitted to POST to `/api/apply` (merged with
 * `getAllowedOrigins()` inside `validateOrigin`, leaving `PRODUCTION_ORIGINS`
 * untouched per CTO Ruling 1 / ADR-345). Additional dev origins can be added
 * via `NEXT_PUBLIC_DEV_EXTRA_ORIGINS` (handled by `validateOrigin`).
 */
export function getApplyExtraOrigins(): ReadonlySet<string> {
  return process.env.NODE_ENV === "development"
    ? DEV_APPLY_EXTRA_ORIGINS
    : PRODUCTION_APPLY_EXTRA_ORIGINS;
}

/**
 * Build a 303 See Other redirect with an empty body (never JSON, never 403).
 */
export function redirect303(location: string): Response {
  return new Response(null, {
    status: 303,
    headers: { Location: location },
  });
}

/**
 * Extract a static, PII-free error code or class name from an unknown throw.
 * Never returns `err.message`, which can echo user input or DB detail rows.
 */
export function extractSafeErrorCode(err: unknown, fallback: string): string {
  if (err !== null && typeof err === "object") {
    if ("code" in err && typeof err.code === "string" && err.code.length > 0) {
      return err.code;
    }
    if ("name" in err && typeof err.name === "string" && err.name.length > 0) {
      return err.name;
    }
  }
  return fallback;
}

/**
 * Read request body up to `maxBytes`. Checks `content-length` before touching
 * the stream and aborts mid-stream if chunked bytes exceed the cap.
 */
async function readBoundedBody(
  req: Request,
  maxBytes: number,
): Promise<{ ok: true; bytes: Uint8Array } | { ok: false; reason: string }> {
  const clHeader = req.headers.get("content-length");
  if (clHeader !== null) {
    const declared = Number(clHeader);
    if (!Number.isFinite(declared) || declared < 0 || declared > maxBytes) {
      return { ok: false, reason: "body_too_large" };
    }
  }

  if (!req.body) {
    return { ok: true, bytes: new Uint8Array(0) };
  }

  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        // review: swallowed — best-effort stream cancel after cap breach; returning { ok: false } redirects to /apply/error/
        await reader.cancel().catch(() => {});
        return { ok: false, reason: "body_too_large" };
      }
      chunks.push(value);
    }
  } catch {
    // review: swallowed — client-aborted or malformed body stream maps to generic 303 /apply/error/
    return { ok: false, reason: "body_stream_error" };
  }

  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, bytes: merged };
}

type ParseFormResult =
  | { ok: true; fields: Map<string, string> }
  | ({ ok: false } & RejectDetail);

async function parseFormFields(
  req: Request,
  maxBytes: number,
): Promise<ParseFormResult> {
  const rawContentType = req.headers.get("content-type") ?? "";
  const mediaType = rawContentType.split(";", 1)[0].trim().toLowerCase();
  const isUrlEncoded = mediaType === "application/x-www-form-urlencoded";
  const isMultipart = mediaType === "multipart/form-data";
  if (!isUrlEncoded && !isMultipart) {
    return { ok: false, reason: "content_type" };
  }

  const bodyResult = await readBoundedBody(req, maxBytes);
  if (!bodyResult.ok) return { ok: false, reason: bodyResult.reason };

  const fields = new Map<string, string>();

  if (isUrlEncoded) {
    const raw = new TextDecoder("utf-8", { fatal: false }).decode(bodyResult.bytes);
    const params = new URLSearchParams(raw);
    for (const [key, value] of params.entries()) {
      if (fields.has(key)) return { ok: false, reason: "duplicate_field" };
      fields.set(key, value);
    }
    return { ok: true, fields };
  }

  try {
    // Copy into an ArrayBuffer-backed view so Response accepts BodyInit cleanly under strict TS.
    const buffer = bodyResult.bytes.slice().buffer;
    const formData = await new Response(buffer, {
      headers: { "content-type": rawContentType },
    }).formData();
    for (const [key, value] of formData.entries()) {
      if (typeof value !== "string") return { ok: false, reason: "non_string_part" };
      if (fields.has(key)) return { ok: false, reason: "duplicate_field" };
      fields.set(key, value);
    }
    return { ok: true, fields };
  } catch {
    // review: swallowed — malformed multipart payload maps to generic 303 /apply/error/
    return { ok: false, reason: "multipart_malformed" };
  }
}

interface ValidatedApplication {
  productName: string;
  productUrl: string | null;
  stage: string;
  mrrBand: string;
  teamSizeBand: string;
  hasDeveloper: string | null;
  githubOwnership: string;
  hosting: string;
  regulatedData: "yes" | "no";
  trigger: string;
  triggerOther: string | null;
  launchDate: string | null;
  email: string;
  optIn: boolean;
}

function validateEmail(
  raw: string | undefined,
): { ok: true; value: string } | ({ ok: false } & RejectDetail) {
  const def = APPLY_CONTRACT.fields.email;
  const val = raw === undefined ? "" : raw.replace(/\r\n?/g, "\n").trim();
  if (val.includes("\u0000")) return { ok: false, reason: "nul_byte", field: "email" };
  if (val === "") return { ok: false, reason: "required", field: "email" };
  if (SINGLE_LINE_FORBIDDEN_RE.test(val)) {
    return { ok: false, reason: "control_char", field: "email" };
  }
  // Lowercase before length/regex checks so Unicode case-folding expansion
  // cannot pass validation and fail PostgreSQL CHECK(char_length(email) <= 254).
  const lowered = val.toLowerCase();
  if (def?.maxLength !== undefined && lowered.length > def.maxLength) {
    return { ok: false, reason: "too_long", field: "email" };
  }
  if (!EMAIL_RE.test(lowered)) {
    return { ok: false, reason: "invalid_email", field: "email" };
  }
  return { ok: true, value: lowered };
}

function checkStructuralPreconditions(
  fields: Map<string, string>,
): { ok: true } | ({ ok: false } & RejectDetail) {
  // The unknown key is client-supplied text, so it is never echoed as `field`.
  for (const key of fields.keys()) {
    if (!KNOWN_FIELD_NAMES.has(key)) return { ok: false, reason: "unknown_field" };
  }
  // Reject NUL bytes on every submitted field (PostgreSQL text columns reject \u0000 with 22P05).
  for (const [key, raw] of fields.entries()) {
    if (raw.includes("\u0000")) {
      return Object.prototype.hasOwnProperty.call(APPLY_CONTRACT.fields, key)
        ? { ok: false, reason: "nul_byte", field: key }
        : { ok: false, reason: "nul_byte" };
    }
  }
  return { ok: true };
}

function validateFields(
  fields: Map<string, string>,
): { ok: true; data: ValidatedApplication } | ({ ok: false } & RejectDetail) {
  const pre = checkStructuralPreconditions(fields);
  if (!pre.ok) return pre;
  const reject = (reason: string, field: string) =>
    ({ ok: false, reason, field }) as const;

  const cleaned = new Map<string, string>();

  for (const [name, def] of Object.entries(APPLY_CONTRACT.fields)) {
    const raw = fields.get(name);
    // Normalize CRLF -> LF before trimming/length check so HTML <textarea maxlength="500">
    // answers (which browsers encode with \r\n) do not exceed the server/DB cap.
    const val = raw === undefined ? "" : raw.replace(/\r\n?/g, "\n").trim();

    // Reject NUL bytes on every field (PostgreSQL text columns reject \u0000 with 22P05).
    if (val.includes("\u0000")) return reject("nul_byte", name);

    if (def.type === "checkbox") {
      if (val === "") {
        if (def.required) return reject("required", name);
      } else {
        const allowed = ALLOWED_ENUM_SETS.get(name);
        if (!allowed || !allowed.has(val)) return reject("not_allowed", name);
      }
      cleaned.set(name, val);
      continue;
    }

    if (def.type === "email") {
      if (val === "" && !def.required) {
        cleaned.set(name, "");
        continue;
      }
      const emailRes = validateEmail(raw);
      if (!emailRes.ok) return emailRes;
      cleaned.set(name, emailRes.value);
      continue;
    }

    if (val === "") {
      if (def.required) return reject("required", name);
      cleaned.set(name, "");
      continue;
    }

    if (SINGLE_LINE_FIELDS.has(name) && SINGLE_LINE_FORBIDDEN_RE.test(val)) {
      return reject("control_char", name);
    }

    if (name === "product_url" && DANGEROUS_URL_SCHEME_RE.test(val)) {
      return reject("dangerous_scheme", name);
    }

    if (def.maxLength !== undefined && val.length > def.maxLength) {
      return reject("too_long", name);
    }

    if (def.type === "enum") {
      const allowed = ALLOWED_ENUM_SETS.get(name);
      if (!allowed || !allowed.has(val)) return reject("not_allowed", name);
    }

    cleaned.set(name, val);
  }

  // Conditional required checks (e.g., trigger_other required when trigger === "something_else").
  for (const [name, def] of Object.entries(APPLY_CONTRACT.fields)) {
    if (!def.requiredWhen) continue;
    const controllingVal = cleaned.get(def.requiredWhen.field) ?? "";
    const targetVal = cleaned.get(name) ?? "";
    if (controllingVal === def.requiredWhen.equals && targetVal === "") {
      return reject("required_when", name);
    }
  }

  const productName = cleaned.get("product_name");
  const stage = cleaned.get("stage");
  const mrrBand = cleaned.get("mrr_band");
  const teamSizeBand = cleaned.get("team_size_band");
  const githubOwnership = cleaned.get("github_ownership");
  const hosting = cleaned.get("hosting");
  const regulatedData = cleaned.get("regulated_data");
  const trigger = cleaned.get("trigger");
  const email = cleaned.get("email");

  if (
    !productName ||
    !stage ||
    !mrrBand ||
    !teamSizeBand ||
    !githubOwnership ||
    !hosting ||
    (regulatedData !== "yes" && regulatedData !== "no") ||
    !trigger ||
    !email
  ) {
    return { ok: false, reason: "post_check" };
  }

  const triggerOtherRaw = cleaned.get("trigger_other") ?? "";

  return {
    ok: true,
    data: {
      productName,
      productUrl: cleaned.get("product_url") || null,
      stage,
      mrrBand,
      teamSizeBand,
      hasDeveloper: cleaned.get("has_developer") || null,
      githubOwnership,
      hosting,
      regulatedData,
      trigger,
      triggerOther: trigger === "something_else" ? triggerOtherRaw : null,
      launchDate: cleaned.get("launch_date") || null,
      email,
      optIn: (cleaned.get("beta_updates_opt_in") ?? "") !== "",
    },
  };
}

/**
 * Best-effort Buttondown opt-in with strict `omitIp: true` (ADR-345).
 * Mirrors status/code only (never applicant email) on failure and never throws.
 */
async function optInToButtondown(
  email: string,
  tag: Extract<WaitlistTag, "beta-applicant" | "regulated-waitlist">,
): Promise<void> {
  try {
    await subscribeToWaitlist(email, undefined, { tag, omitIp: true });
  } catch (err) {
    // subscribeToWaitlist throws only PII-free status/config messages
    // ("waitlist subscribe unconfigured" / "Buttondown subscribe failed: <status>"),
    // or a fetch TimeoutError/TypeError. Extract status/name only to be 100% PII-safe.
    const statusMatch =
      err instanceof Error
        ? err.message.match(/Buttondown subscribe failed:\s*(\d+)/)
        : null;
    const code = statusMatch
      ? `buttondown_${statusMatch[1]}`
      : extractSafeErrorCode(err, "buttondown_error");
    warnSilentFallback(new Error(`buttondown subscribe failed: ${code}`), {
      feature: "beta-apply",
      op: "buttondown",
      extra: { code },
    });
  }
}

/**
 * Process a verified-origin POST request to `/api/apply`.
 * Always returns a 303 redirect — never JSON and never 403.
 */
export async function handleApplyPost(req: Request): Promise<Response> {
  // Rate limit keyed strictly on Cloudflare's cf-connecting-ip (never XFF).
  const ip = req.headers.get("cf-connecting-ip")?.trim() || "unknown";
  if (!applyThrottle.isAllowed(ip)) {
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  const parsed = await parseFormFields(req, APPLY_CONTRACT.maxBodyBytes);
  if (!parsed.ok) {
    warnSubmitRejected(ip, "validate", { reason: parsed.reason });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  // Honeypot checked FIRST, before any field validation: bots get a 303 to
  // received with zero DB write, zero Buttondown call, and zero notice. A
  // password manager filling the honeypot would drop a real application the
  // same way, so each trip emits a throttled, PII-free warning: the
  // false-positive rate stays visible.
  for (const hpField of ACTIVE_HONEYPOT_FIELDS) {
    const honeypotVal = parsed.fields.get(hpField);
    if (typeof honeypotVal === "string" && honeypotVal.trim() !== "") {
      warnSubmitRejected(ip, "honeypot");
      return redirect303(APPLY_CONTRACT.redirects.received);
    }
  }

  // Structural pre-checks (unknown keys, NUL bytes) run before any branch
  // including the regulated-data short-circuit (ADR-345 Amendment #14090).
  const pre = checkStructuralPreconditions(parsed.fields);
  if (!pre.ok) {
    warnSubmitRejected(ip, "validate", {
      reason: pre.reason,
      field: pre.field,
    });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  // Early regulated-data short-circuit (BEFORE validateFields): regulated-data
  // applicants do not need to fill out the other 11 application fields.
  // Store NOTHING, log NOTHING with email; validate email ONLY when the
  // unchecked opt-in box is ticked, then forward to Buttondown regulated-waitlist.
  const regulatedVal = (parsed.fields.get("regulated_data") ?? "")
    .replace(/\r\n?/g, "\n")
    .trim();
  if (regulatedVal === "yes") {
    const optInVal = (parsed.fields.get("beta_updates_opt_in") ?? "")
      .replace(/\r\n?/g, "\n")
      .trim();
    if (optInVal !== "") {
      const allowedOptIn = ALLOWED_ENUM_SETS.get("beta_updates_opt_in");
      if (!allowedOptIn || !allowedOptIn.has(optInVal)) {
        warnSubmitRejected(ip, "validate", {
          reason: "not_allowed",
          field: "beta_updates_opt_in",
        });
        return redirect303(APPLY_CONTRACT.redirects.error);
      }
      const emailRes = validateEmail(parsed.fields.get("email"));
      if (!emailRes.ok) {
        warnSubmitRejected(ip, "validate", {
          reason: emailRes.reason,
          field: emailRes.field,
        });
        return redirect303(APPLY_CONTRACT.redirects.error);
      }
      await optInToButtondown(emailRes.value, "regulated-waitlist");
    }
    return redirect303(APPLY_CONTRACT.redirects.notAFit);
  }

  const validated = validateFields(parsed.fields);
  if (!validated.ok) {
    warnSubmitRejected(ip, "validate", {
      reason: validated.reason,
      field: validated.field,
    });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  const app = validated.data;

  // Eligible non-regulated application: persist via memoized service-role client
  // with an explicit abort timeout so PostgREST stalls degrade cleanly to 303 error.
  try {
    const supabase = getServiceClient();
    const { error } = await supabase
      .from("beta_applications")
      .insert({
        product_name: app.productName,
        product_url: app.productUrl,
        stage: app.stage,
        mrr_band: app.mrrBand,
        team_size_band: app.teamSizeBand,
        has_developer: app.hasDeveloper,
        github_ownership: app.githubOwnership,
        hosting: app.hosting,
        trigger: app.trigger,
        trigger_other: app.triggerOther,
        launch_date: app.launchDate,
        email: app.email,
      })
      .abortSignal(AbortSignal.timeout(APPLY_SUPABASE_TIMEOUT_MS));

    if (error) {
      const code =
        typeof error.code === "string" && error.code.length > 0
          ? error.code
          : "unknown";
      // Pass `null` (not an Error) per #8629 so pino's mirrorToSentry does not
      // pre-capture the Error as feature=pino-mirror and cause @sentry/core to
      // drop our tagged feature=beta-apply, op=insert event.
      reportSilentFallback(null, {
        feature: "beta-apply",
        op: "insert",
        message: `beta_applications insert failed: ${code}`,
        extra: { code },
      });
      return redirect303(APPLY_CONTRACT.redirects.error);
    }
  } catch (err) {
    const code = extractSafeErrorCode(err, "insert_throw");
    reportSilentFallback(null, {
      feature: "beta-apply",
      op: "insert",
      message: `beta_applications insert failed: ${code}`,
      extra: { code },
    });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  // Post-insert best-effort side effects run concurrently and are awaited before
  // returning 303 received; neither failure changes the applicant's redirect.
  const sideEffects: Array<Promise<void>> = [
    sendBetaApplicationOpsNotice().then((noticeRes) => {
      if (!noticeRes.ok) {
        warnSilentFallback(new Error(`ops notice failed: ${noticeRes.code}`), {
          feature: "beta-apply",
          op: "notice",
          extra: { code: noticeRes.code },
        });
      }
    }),
  ];

  if (app.optIn) {
    sideEffects.push(optInToButtondown(app.email, "beta-applicant"));
  }

  await Promise.allSettled(sideEffects);

  return redirect303(APPLY_CONTRACT.redirects.received);
}
