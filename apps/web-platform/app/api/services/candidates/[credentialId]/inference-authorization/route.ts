import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import { verifiedUserId } from "@/server/request-auth";
import {
  getDefaultCustomerAuthorizationService,
  resolveWorkspaceOrganizationIdFromDb,
} from "@/server/customer-authorization";

export const dynamic = "force-dynamic";

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

/**
 * Distinct authenticated customer inference-instruction route (ARCH-03 / TS M2).
 *
 * Validation success alone never issues inference authority or promotes a candidate
 * to ACTIVE. The customer must submit this distinct instruction before locked
 * promotion can commit ACTIVE + the version-bound `inference` grant.
 */
export async function POST(
  request: Request,
  context: { params: Promise<{ credentialId: string }> },
) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) {
    return rejectCsrf(
      "api/services/candidates/[credentialId]/inference-authorization",
      origin,
    );
  }

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  const { credentialId } = await context.params;
  if (!credentialId) {
    return noStoreJson({ error: "Missing credentialId" }, 400);
  }

  const body = (await request.json().catch(() => null)) as Record<
    string,
    unknown
  > | null;
  if (!body) {
    return noStoreJson({ error: "Invalid request payload" }, 400);
  }

  // Client may never supply authoritative terms version/digest.
  if ("termsVersion" in body || "termsDigestSha256" in body) {
    return noStoreJson(
      {
        error: "Authoritative terms version and digest are server-derived only",
        code: "client_terms_override_forbidden",
      },
      400,
    );
  }

  const grantId = typeof body.grantId === "string" ? body.grantId : "";
  const workspaceId = typeof body.workspaceId === "string" ? body.workspaceId : "";
  const contentScopeId =
    typeof body.contentScopeId === "string" ? body.contentScopeId : "";
  const credentialVersion =
    typeof body.credentialVersion === "number" ? body.credentialVersion : 0;

  if (
    !grantId ||
    !workspaceId ||
    !contentScopeId ||
    !Number.isInteger(credentialVersion) ||
    credentialVersion < 1
  ) {
    return noStoreJson(
      { error: "Missing required inference instruction fields" },
      400,
    );
  }

  const organizationId = await resolveWorkspaceOrganizationIdFromDb(workspaceId);
  if (!organizationId || !(await isOpencodeOpenRouterByokEnabled(organizationId))) {
    return noStoreJson(
      {
        error: "OpenRouter hosted OpenCode inference authorization is not enabled",
        code: "provider_rollout_hidden",
      },
      403,
    );
  }

  const authz = getDefaultCustomerAuthorizationService();
  const recorded = await authz.recordInferenceInstruction({
    grantId,
    actorUserId,
    workspaceId,
    credentialId,
    credentialVersion,
    contentScopeId,
  });
  if (!recorded.ok) {
    return noStoreJson(
      { error: "Failed to record inference instruction", code: recorded.code },
      403,
    );
  }

  return noStoreJson(
    {
      recorded: true,
      receiptId: recorded.receiptId,
      credentialId,
      credentialVersion,
    },
    201,
  );
}
