import type { EngineDataEgressEvidence } from "./agent-engine-data-egress-policy";
import {
  OPENCODE_PRODUCTION_ROUTES,
  assertOpencodeTestEnvironment,
  matchesOpencodeRouteIdentity,
  opencodeError,
  type OpencodeAuthMode,
  type OpencodeRoute,
} from "./opencode-route-config";

export interface ReviewedOpencodeEgressEvidenceInput {
  providerId: string;
  modelId: string;
  authMode: OpencodeAuthMode;
  dataClass: "synthetic" | "customer";
}

export interface ReviewedOpencodeEgressRecord {
  routeId: string;
  dataClass: "synthetic" | "customer";
  endpoint: string;
  vendorDpaStatus: "verified" | "unverified";
  transferGeography: "eea" | "adequacy" | "scc" | "unknown";
  deletionSupport: "verified" | "unsupported" | "unknown";
  approvalRequired: boolean;
  approvalGranted?: boolean;
}

/** No production reviewed-evidence record exists while every route is
 *  non-CONFIRMED/config-off; the enablement PR authors records here. */
const REVIEWED_OPENCODE_EGRESS_RECORDS: readonly ReviewedOpencodeEgressRecord[] = Object.freeze([]);

function resolveReviewedOpencodeEgressEvidenceFrom(
  input: ReviewedOpencodeEgressEvidenceInput,
  records: readonly ReviewedOpencodeEgressRecord[],
  routes: readonly OpencodeRoute[] = OPENCODE_PRODUCTION_ROUTES,
): EngineDataEgressEvidence {
  const unavailable = () => opencodeError(
    "OpenCode reviewed egress evidence is unavailable",
    "opencode_egress_evidence_unavailable",
  );
  const route = routes.find((r) =>
    matchesOpencodeRouteIdentity(r, {
      providerId: input.providerId,
      modelId: input.modelId,
      billingModel: input.authMode,
    }),
  );
  if (!route) throw unavailable();
  const record = records.find((r) => r.routeId === route.routeId && r.dataClass === input.dataClass);
  if (!record) throw unavailable();
  const hostSet = new Set(route.egressHosts.map((host) => host.toLowerCase()));
  if (route.proxyBaseUrl) {
    try {
      hostSet.add(new URL(route.proxyBaseUrl).hostname.toLowerCase());
    } catch {
      throw unavailable();
    }
  }
  let endpointHost: string;
  try {
    endpointHost = new URL(record.endpoint).hostname.toLowerCase();
  } catch {
    throw unavailable();
  }
  if (!hostSet.has(endpointHost)) throw unavailable();
  if (
    record.vendorDpaStatus !== "verified" ||
    record.transferGeography === "unknown" ||
    record.deletionSupport === "unknown"
  ) {
    throw unavailable();
  }
  return {
    endpoint: record.endpoint,
    allowedHosts: [...hostSet],
    acceptedDataClasses: [input.dataClass],
    vendorDpaStatus: record.vendorDpaStatus,
    transferGeography: record.transferGeography,
    deletionSupport: record.deletionSupport,
    approvalRequired: record.approvalRequired,
    ...(record.approvalGranted !== undefined ? { approvalGranted: record.approvalGranted } : {}),
  };
}

/** Production reviewed-evidence lookup (#14225 PATH-17): fail-closed until a
 *  reviewed record exists for the matched production route + data class. */
export function resolveReviewedOpencodeEgressEvidence(
  input: ReviewedOpencodeEgressEvidenceInput,
): EngineDataEgressEvidence {
  return resolveReviewedOpencodeEgressEvidenceFrom(input, REVIEWED_OPENCODE_EGRESS_RECORDS);
}

/** TEST-ONLY fixture lookup (#14225): gated and confined by import census. */
export function resolveReviewedOpencodeEgressEvidenceForTest(
  input: ReviewedOpencodeEgressEvidenceInput,
  records: readonly ReviewedOpencodeEgressRecord[],
  routes: readonly OpencodeRoute[] = OPENCODE_PRODUCTION_ROUTES,
): EngineDataEgressEvidence {
  assertOpencodeTestEnvironment();
  return resolveReviewedOpencodeEgressEvidenceFrom(input, records, routes);
}
