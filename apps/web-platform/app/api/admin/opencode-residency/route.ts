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

  const body = (await request.json().catch(() => null)) as Record<
    string,
    unknown
  > | null;
  if (!body) {
    return noStoreJson({ error: "Invalid request payload" }, 400);
  }

  const workspaceId =
    typeof body.workspaceId === "string" ? body.workspaceId : "";
  const expectedVersion =
    typeof body.expectedVersion === "number" ? body.expectedVersion : -1;
  const dataClass = body.dataClass as OpencodeResidencyDataClass;
  const allowedRegion = body.allowedRegion as OpencodeAllowedRegion;

  if (
    !workspaceId ||
    !Number.isSafeInteger(expectedVersion) ||
    expectedVersion < 0 ||
    typeof body.euEligible !== "boolean"
  ) {
    return noStoreJson({ error: "Missing or invalid residency policy fields" }, 400);
  }
  const euEligible = body.euEligible;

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

  const membership = await readFreshWorkspaceMembershipRoleFromDb(
    actorUserId,
    workspaceId,
  );
  if (!membership.ok || membership.role !== "owner") {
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
