/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Hermetic Fail-Closed Scaleway Bare-Metal
 * Stock Preflight Evaluator.
 *
 * Mirrors `tests/scripts/lib/stock-preflight-gate.sh` 4-class error taxonomy:
 *   `stock | config | unreachable | malformed`
 * Pins exact origin `https://api.scaleway.com` (empty port/userinfo), validates EU zones and
 * offer syntax before URL construction, matches exact offer name (`0` -> `config`, `>1` ->
 * `malformed`), and blocks `"low"` stock when `action === "replace"` (never defaulting action).
 */
import { z } from "zod/v4";
import { SCALEWAY_EU_ZONES } from "./iac-prototype";

export type ScalewayPreflightAction = "create" | "replace";
export type ScalewayStockClass = "stock" | "config" | "unreachable" | "malformed";

export interface ScalewayStockProbeInput {
  readonly baseUrl: string;
  readonly zone: string;
  readonly offer: string;
  readonly action: ScalewayPreflightAction;
  readonly httpStatus: number | null;
  readonly rawBody: string | null;
  readonly transportErrorCode?: string | null;
}

export interface ScalewayStockDecision {
  readonly status: "ORDERABLE" | "LOW_STOCK_BLOCK_REPLACE" | "BLOCKED";
  readonly errorClass: ScalewayStockClass | null;
  readonly code: string;
  readonly zone: string;
  readonly offer: string;
  readonly action: ScalewayPreflightAction;
  readonly observedStock: "available" | "low" | "empty" | null;
}

const PINNED_SCALEWAY_ORIGIN = "https://api.scaleway.com";
const OFFER_NAME_RE = /^[A-Za-z0-9-]+$/;
const ERROR_CODE_RE = /^[a-z0-9_]{1,64}$/;
const EU_ZONE_SET = new Set<string>(SCALEWAY_EU_ZONES);

const ScalewayOffersPayloadSchema = z.object({
  offers: z.array(
    z.object({
      name: z.string().min(1),
      stock: z.enum(["available", "low", "empty"]),
      subscription_period: z.string().optional(),
    }),
  ),
});

function sanitizeErrorCode(raw: string | null | undefined, fallback: string): string {
  if (typeof raw === "string" && ERROR_CODE_RE.test(raw)) {
    return raw;
  }
  return fallback;
}

function isPinnedScalewayOrigin(rawBaseUrl: string): boolean {
  try {
    const parsed = new URL(rawBaseUrl);
    return (
      parsed.origin === PINNED_SCALEWAY_ORIGIN &&
      parsed.port === "" &&
      parsed.username === "" &&
      parsed.password === ""
    );
  } catch {
    return false;
  }
}

export function evaluateScalewayStockResponse(
  input: ScalewayStockProbeInput,
): ScalewayStockDecision {
  const { baseUrl, zone, offer, action, httpStatus, rawBody, transportErrorCode } = input;

  if (!isPinnedScalewayOrigin(baseUrl)) {
    return {
      status: "BLOCKED",
      errorClass: "malformed",
      code: "unpinned_api_origin",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  if (!EU_ZONE_SET.has(zone)) {
    return {
      status: "BLOCKED",
      errorClass: "config",
      code: "non_eu_zone_rejected",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  if (!OFFER_NAME_RE.test(offer)) {
    return {
      status: "BLOCKED",
      errorClass: "config",
      code: "invalid_offer_name",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  if (httpStatus === null || httpStatus < 200 || httpStatus >= 300) {
    return {
      status: "BLOCKED",
      errorClass: "unreachable",
      code: sanitizeErrorCode(
        transportErrorCode,
        httpStatus === null ? "transport_unreachable" : `http_${httpStatus}`,
      ),
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  if (rawBody === null) {
    return {
      status: "BLOCKED",
      errorClass: "malformed",
      code: "empty_response_body",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  let parsedJson: unknown;
  try {
    parsedJson = JSON.parse(rawBody);
  } catch {
    return {
      status: "BLOCKED",
      errorClass: "malformed",
      code: "invalid_json_body",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  const parsed = ScalewayOffersPayloadSchema.safeParse(parsedJson);
  if (!parsed.success) {
    return {
      status: "BLOCKED",
      errorClass: "malformed",
      code: "schema_mismatch",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  const matches = parsed.data.offers.filter((o) => o.name === offer);
  if (matches.length === 0) {
    return {
      status: "BLOCKED",
      errorClass: "config",
      code: "offer_not_found_in_zone",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }
  if (matches.length > 1) {
    return {
      status: "BLOCKED",
      errorClass: "malformed",
      code: "duplicate_offer_match",
      zone,
      offer,
      action,
      observedStock: null,
    };
  }

  const observedStock = matches[0].stock;
  if (observedStock === "empty") {
    return {
      status: "BLOCKED",
      errorClass: "stock",
      code: "offer_stock_empty",
      zone,
      offer,
      action,
      observedStock,
    };
  }
  if (observedStock === "low" && action === "replace") {
    return {
      status: "LOW_STOCK_BLOCK_REPLACE",
      errorClass: "stock",
      code: "low_stock_blocks_destroy_before_create_replace",
      zone,
      offer,
      action,
      observedStock,
    };
  }

  return {
    status: "ORDERABLE",
    errorClass: null,
    code: observedStock === "low" ? "orderable_low_stock_create_only" : "orderable_available",
    zone,
    offer,
    action,
    observedStock,
  };
}
