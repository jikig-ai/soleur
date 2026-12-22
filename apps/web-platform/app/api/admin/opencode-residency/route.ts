import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { verifiedUserId } from "@/server/request-auth";
import { readFreshWorkspaceMembershipRoleFromDb } from "@/server/customer-authorization";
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

  const organizationId =
    typeof body.organizationId === "string" ? body.organizationId : "";
  const workspaceId =
    typeof body.workspaceId === "string" ? body.workspaceId : "";
  const expectedVersion =
    typeof body.expectedVersion === "number" ? body.expectedVersion : -1;
  const dataClass = body.dataClass as OpencodeResidencyDataClass;
  const allowedRegion = body.allowedRegion as OpencodeAllowedRegion;
  const euEligible = typeof body.euEligible === "boolean" ? body.euEligible : false;

  if (!organizationId || !workspaceId || expectedVersion < 0) {
    return noStoreJson({ error: "Missing required residency policy fields" }, 400);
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
