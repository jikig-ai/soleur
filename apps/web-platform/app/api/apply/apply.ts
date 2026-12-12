// Sibling helper for /api/apply per cq-nextjs-route-files-http-only-exports
// (route files may only export HTTP method handlers in Next.js 15 App Router).
// Holds the parsed form contract, per-IP throttle, bounded body reader,
// allow-list validation, Supabase insert, Buttondown opt-in, and ops notice.
import { createServiceClient } from "@/lib/supabase/service";
import {
  SlidingWindowCounter,
  startPruneInterval,
} from "@/server/rate-limiter";
import {
  reportSilentFallback,
  warnSilentFallback,
} from "@/server/observability";
import { sendBetaApplicationOpsNotice } from "@/server/ops-notice";
import { subscribeToWaitlist } from "@/app/api/waitlist/waitlist";
import rawContract from "./apply-form-contract.json";

export interface ApplyContractField {
  type: "string" | "enum" | "email" | "checkbox";
  required: boolean;
  maxLength?: number;
  allowedValues?: readonly string[];
  requiredWhen?: { field: string; equals: string };
}

export interface ApplyFormContract {
  version: number;
  maxBodyBytes: number;
  honeypotField: string;
  redirects: {
    received: string;
    notAFit: string;
    error: string;
    form: string;
  };
  fields: Record<string, ApplyContractField>;
}

// Parsed once at module load (test oracle shared with Wave 2b docs tests).
export const APPLY_CONTRACT: ApplyFormContract = rawContract as ApplyFormContract;

const ALLOWED_ENUM_SETS: ReadonlyMap<string, ReadonlySet<string>> = new Map(
  Object.entries(APPLY_CONTRACT.fields)
    .filter(([, def]) => Array.isArray(def.allowedValues))
    .map(([name, def]) => [name, new Set(def.allowedValues!)]),
);

const KNOWN_FIELD_NAMES: ReadonlySet<string> = new Set([
  ...Object.keys(APPLY_CONTRACT.fields),
  APPLY_CONTRACT.honeypotField,
]);

// Linear email format check (no nested quantifiers, no catastrophic backtracking).
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

const MAX_PER_WINDOW = 5;
const WINDOW_MS = 60_000;

export const applyThrottle = new SlidingWindowCounter({
  windowMs: WINDOW_MS,
  maxRequests: MAX_PER_WINDOW,
});
startPruneInterval(applyThrottle);

/** Test-only helper: reset the in-memory throttle between tests. */
export function __resetApplyThrottleForTest(): void {
  applyThrottle.reset();
}

const PRODUCTION_APPLY_EXTRA_ORIGINS: ReadonlySet<string> = new Set([
  "https://soleur.ai",
]);

/**
 * Extra origins permitted to POST to `/api/apply` (merged with
 * `getAllowedOrigins()` inside `validateOrigin`, leaving `PRODUCTION_ORIGINS`
 * untouched per CTO Ruling 1 / ADR-345).
 */
export function getApplyExtraOrigins(): ReadonlySet<string> {
  if (process.env.NODE_ENV !== "development") {
    return PRODUCTION_APPLY_EXTRA_ORIGINS;
  }
  const devDocsOrigin = process.env.NEXT_PUBLIC_DOCS_ORIGIN?.trim().toLowerCase();
  return new Set([
    "https://soleur.ai",
    "http://localhost:8080",
    "http://127.0.0.1:8080",
    ...(devDocsOrigin && /^https?:\/\//i.test(devDocsOrigin) ? [devDocsOrigin] : []),
  ]);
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
 * Read request body up to `maxBytes`. Checks `content-length` before touching
 * the stream and aborts mid-stream if chunked bytes exceed the cap.
 */
async function readBoundedBody(
  req: Request,
  maxBytes: number,
): Promise<{ ok: true; bytes: Uint8Array } | { ok: false }> {
  const clHeader = req.headers.get("content-length");
  if (clHeader !== null) {
    const declared = Number(clHeader);
    if (!Number.isFinite(declared) || declared < 0 || declared > maxBytes) {
      return { ok: false };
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
        await reader.cancel().catch(() => {});
        return { ok: false };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false };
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
  | { ok: false };

async function parseFormFields(
  req: Request,
  maxBytes: number,
): Promise<ParseFormResult> {
  const contentType = (req.headers.get("content-type") ?? "").toLowerCase();
  const isUrlEncoded = contentType.includes("application/x-www-form-urlencoded");
  const isMultipart = contentType.includes("multipart/form-data");
  if (!isUrlEncoded && !isMultipart) {
    return { ok: false };
  }

  const bodyResult = await readBoundedBody(req, maxBytes);
  if (!bodyResult.ok) return { ok: false };

  const fields = new Map<string, string>();

  if (isUrlEncoded) {
    const raw = new TextDecoder("utf-8", { fatal: false }).decode(bodyResult.bytes);
    const params = new URLSearchParams(raw);
    for (const [key, value] of params.entries()) {
      if (fields.has(key)) return { ok: false };
      fields.set(key, value);
    }
    return { ok: true, fields };
  }

  try {
    // Copy into an ArrayBuffer-backed view so Response accepts BodyInit cleanly under strict TS.
    const buffer = bodyResult.bytes.slice().buffer;
    const formData = await new Response(buffer, {
      headers: { "content-type": req.headers.get("content-type")! },
    }).formData();
    for (const [key, value] of formData.entries()) {
      if (typeof value !== "string") return { ok: false };
      if (fields.has(key)) return { ok: false };
      fields.set(key, value);
    }
    return { ok: true, fields };
  } catch {
    return { ok: false };
  }
}

export interface ValidatedApplication {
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

function validateFields(
  fields: Map<string, string>,
): { ok: true; data: ValidatedApplication } | { ok: false } {
  for (const key of fields.keys()) {
    if (!KNOWN_FIELD_NAMES.has(key)) return { ok: false };
  }

  const cleaned = new Map<string, string>();

  for (const [name, def] of Object.entries(APPLY_CONTRACT.fields)) {
    const raw = fields.get(name);
    const val = raw === undefined ? "" : raw.trim();

    if (def.type === "checkbox") {
      if (val !== "") {
        const allowed = ALLOWED_ENUM_SETS.get(name);
        if (!allowed || !allowed.has(val)) return { ok: false };
      }
      cleaned.set(name, val);
      continue;
    }

    if (val === "") {
      if (def.required) return { ok: false };
      cleaned.set(name, "");
      continue;
    }

    if (def.maxLength !== undefined && val.length > def.maxLength) {
      return { ok: false };
    }

    if (def.type === "enum") {
      const allowed = ALLOWED_ENUM_SETS.get(name);
      if (!allowed || !allowed.has(val)) return { ok: false };
    }

    if (def.type === "email") {
      if (!EMAIL_RE.test(val)) return { ok: false };
    }

    cleaned.set(name, val);
  }

  // Conditional required checks (e.g., trigger_other required when trigger === "something_else").
  for (const [name, def] of Object.entries(APPLY_CONTRACT.fields)) {
    if (!def.requiredWhen) continue;
    const controllingVal = cleaned.get(def.requiredWhen.field) ?? "";
    const targetVal = cleaned.get(name) ?? "";
    if (controllingVal === def.requiredWhen.equals && targetVal === "") {
      return { ok: false };
    }
  }

  const regulatedData = cleaned.get("regulated_data");
  if (regulatedData !== "yes" && regulatedData !== "no") {
    return { ok: false };
  }

  const trigger = cleaned.get("trigger")!;
  const triggerOtherRaw = cleaned.get("trigger_other") ?? "";

  return {
    ok: true,
    data: {
      productName: cleaned.get("product_name")!,
      productUrl: cleaned.get("product_url") || null,
      stage: cleaned.get("stage")!,
      mrrBand: cleaned.get("mrr_band")!,
      teamSizeBand: cleaned.get("team_size_band")!,
      hasDeveloper: cleaned.get("has_developer") || null,
      githubOwnership: cleaned.get("github_ownership")!,
      hosting: cleaned.get("hosting")!,
      regulatedData,
      trigger,
      triggerOther: trigger === "something_else" ? triggerOtherRaw : null,
      launchDate: cleaned.get("launch_date") || null,
      email: cleaned.get("email")!.toLowerCase(),
      optIn: (cleaned.get("beta_updates_opt_in") ?? "") !== "",
    },
  };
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
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  // Honeypot checked FIRST, before any field validation: bots get a silent
  // 303 to received with zero DB write, zero Buttondown call, and zero notice.
  const honeypotVal = parsed.fields.get(APPLY_CONTRACT.honeypotField);
  if (typeof honeypotVal === "string" && honeypotVal.trim() !== "") {
    return redirect303(APPLY_CONTRACT.redirects.received);
  }

  const validated = validateFields(parsed.fields);
  if (!validated.ok) {
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  const app = validated.data;

  // Regulated-data disqualifier: store NOTHING, log NOTHING with email.
  // If the applicant explicitly ticked the unchecked opt-in box, forward only
  // email + regulated-waitlist tag (no ip_address) to Buttondown.
  if (app.regulatedData === "yes") {
    if (app.optIn) {
      try {
        await subscribeToWaitlist(app.email, undefined, {
          tag: "regulated-waitlist",
        });
      } catch {
        warnSilentFallback(new Error("buttondown subscribe failed"), {
          feature: "beta-apply",
          op: "buttondown",
        });
      }
    }
    return redirect303(APPLY_CONTRACT.redirects.notAFit);
  }

  // Eligible non-regulated application: persist via service role.
  try {
    const supabase = createServiceClient();
    const { error } = await supabase.from("beta_applications").insert({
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
    });

    if (error) {
      const code =
        typeof (error as { code?: unknown }).code === "string"
          ? (error as { code: string }).code
          : "unknown";
      // Never pass raw Supabase error (details/message can contain applicant email).
      reportSilentFallback(new Error(`beta_applications insert failed: ${code}`), {
        feature: "beta-apply",
        op: "insert",
        extra: { code },
      });
      return redirect303(APPLY_CONTRACT.redirects.error);
    }
  } catch (err) {
    const code =
      err && typeof err === "object" && "code" in err && typeof (err as { code?: unknown }).code === "string"
        ? (err as { code: string }).code
        : "insert_throw";
    reportSilentFallback(new Error(`beta_applications insert failed: ${code}`), {
      feature: "beta-apply",
      op: "insert",
      extra: { code },
    });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  // Optional Buttondown opt-in (strictly decoupled; failure never alters 303 received).
  if (app.optIn) {
    try {
      await subscribeToWaitlist(app.email, undefined, {
        tag: "beta-applicant",
      });
    } catch {
      warnSilentFallback(new Error("buttondown subscribe failed"), {
        feature: "beta-apply",
        op: "buttondown",
      });
    }
  }

  // Awaited fixed-text ops notice (zero PII; failure never alters 303 received).
  try {
    const noticeRes = await sendBetaApplicationOpsNotice();
    if (!noticeRes.ok) {
      warnSilentFallback(new Error(`ops notice failed: ${noticeRes.code}`), {
        feature: "beta-apply",
        op: "notice",
        extra: { code: noticeRes.code },
      });
    }
  } catch {
    warnSilentFallback(new Error("ops notice failed: throw"), {
      feature: "beta-apply",
      op: "notice",
      extra: { code: "notice_throw" },
    });
  }

  return redirect303(APPLY_CONTRACT.redirects.received);
}
