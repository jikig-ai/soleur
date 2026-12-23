import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { verifiedUserId } from "@/server/request-auth";
import { getDefaultCustomerAuthorizationService } from "@/server/customer-authorization";

export const dynamic = "force-dynamic";

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

/**
 * Authenticated customer authorization grant withdrawal route (Security MECH-1).
 *
 * Part of `safe_lifecycle`: intentionally remains reachable regardless of rollout
 * flags so a customer can always withdraw a grant immediately.
 */
export async function POST(
  request: Request,
  context: { params: Promise<{ grantId: string }> },
) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) {
    return rejectCsrf("api/services/grants/[grantId]/withdraw", origin);
  }

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  const { grantId } = await context.params;
  if (!grantId) {
    return noStoreJson({ error: "Missing grantId" }, 400);
  }

  const authz = getDefaultCustomerAuthorizationService();
  const result = await authz.withdrawGrant({ grantId, actorUserId });
  if (!result.ok) {
    return noStoreJson(
      { error: "Failed to withdraw grant", code: result.code },
      403,
    );
  }

  return noStoreJson(
    {
      withdrawn: true,
      grantId: result.grant.id,
      status: result.grant.status,
      withdrawnAt: result.grant.withdrawn_at,
    },
    200,
  );
}
