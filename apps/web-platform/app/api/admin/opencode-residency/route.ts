import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import { verifiedUserId } from "@/server/request-auth";
import {
  readFreshWorkspaceMembershipRoleFromDb,
  resolveWorkspaceOrganizationIdFromDb,
} from "@/server/customer-authorization";
import {
  getDefaultOpencodeResidencyPolicyService,
  type OpencodeAllowedRegion,
  type OpencodeResidencyDataClass,
} from "@/server/opencode-residency-policy";

export const dynamic = "force-dynamic";

const VALID_DATA_CLASSES: ReadonlySet<string> =
  new Set<OpencodeResidencyDataClass>([
    "UNKNOWN",
    "synthetic",
    "customer_non_eu",
    "customer_eu",
  ]);

const VALID_ALLOWED_REGIONS: ReadonlySet<string> =
  new Set<OpencodeAllowedRegion>(["UNKNOWN", "NON_EU", "EU_ONLY"]);

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isOpencodeResidencyDataClass(
  value: unknown,
): value is OpencodeResidencyDataClass {
  return typeof value === "string" && VALID_DATA_CLASSES.has(value);
}

function isOpencodeAllowedRegion(value: unknown): value is OpencodeAllowedRegion {
  return typeof value === "string" && VALID_ALLOWED_REGIONS.has(value);
}

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export async function POST(request: Request) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) return rejectCsrf("api/admin/opencode-residency", origin);

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  const rawBody: unknown = await request.json().catch(() => null);
  if (!isPlainObject(rawBody)) {
    return noStoreJson({ error: "Invalid request payload" }, 400);
  }
  const body = rawBody;

  const workspaceId =
    typeof body.workspaceId === "string" ? body.workspaceId : "";
  const expectedVersion =
    typeof body.expectedVersion === "number" ? body.expectedVersion : -1;

  if (
    !workspaceId ||
    !Number.isSafeInteger(expectedVersion) ||
    expectedVersion < 0 ||
    !isOpencodeResidencyDataClass(body.dataClass) ||
    !isOpencodeAllowedRegion(body.allowedRegion) ||
    typeof body.euEligible !== "boolean"
  ) {
    return noStoreJson({ error: "Missing or invalid residency policy fields" }, 400);
  }
  const dataClass = body.dataClass;
  const allowedRegion = body.allowedRegion;
  const euEligible = body.euEligible;

  // Verify workspace membership BEFORE org/flag lookup so non-members cannot
  // probe foreign workspace existence or rollout state.
  const membership = await readFreshWorkspaceMembershipRoleFromDb(
    actorUserId,
    workspaceId,
  );
  if (!membership.ok) {
    return noStoreJson(
      { error: "Workspace owner authorization required", code: "owner_required" },
      403,
    );
  }

  // Derive authoritative organizationId server-side from public.workspaces (never trust client).
  const organizationId = await resolveWorkspaceOrganizationIdFromDb(workspaceId);
  if (!organizationId || !(await isOpencodeOpenRouterByokEnabled(organizationId))) {
    return noStoreJson(
      {
        error: "OpenRouter hosted OpenCode residency controls are not enabled",
        code: "provider_rollout_hidden",
      },
      403,
    );
  }

  if (membership.role !== "owner") {
    return noStoreJson(
      { error: "Workspace owner authorization required", code: "owner_required" },
      403,
    );
  }

  const svc = getDefaultOpencodeResidencyPolicyService();
  const res = await svc.writeResidencyPolicy({
    organizationId,
    workspaceId,
    expectedVersion,
    dataClass,
    allowedRegion,
    euEligible,
    actorUserId,
  });

  if (!res.ok) {
    const status =
      res.code === "stale_version"
        ? 409
        : res.code === "invalid_policy"
          ? 400
          : 500;
    return noStoreJson({ error: "Residency policy write refused", code: res.code }, status);
  }

  return noStoreJson({ policy: res.policy }, 200);
}
