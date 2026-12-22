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
 * Dynamic candidate validation & non-active storage route (ARCH-03 / TS M2).
 *
 * CRITICAL INVARIANT: Authenticates the caller, awaits Next.js 16 `context.params`,
 * and asserts a live `credential_validation` grant with fresh workspace membership
 * BEFORE calling `request.json()` or reading any raw request body bytes.
 */
export async function POST(
  request: Request,
  context: { params: Promise<{ credentialId: string }> },
) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) return rejectCsrf("api/services/candidates/[credentialId]", origin);

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  const { credentialId } = await context.params;
  if (!credentialId) {
    return noStoreJson({ error: "Missing credentialId" }, 400);
  }

  // Read required authorization tuple from headers BEFORE touching request body.
  const grantId = request.headers.get("x-soleur-grant-id") ?? "";
  const workspaceId = request.headers.get("x-soleur-workspace-id") ?? "";
  const organizationId = request.headers.get("x-soleur-organization-id") ?? "";
  const contentScopeId = request.headers.get("x-soleur-content-scope-id") ?? "";
  const rawVersion = request.headers.get("x-soleur-credential-version") ?? "";
  const credentialVersion = Number.parseInt(rawVersion, 10);

  if (
    !grantId ||
    !workspaceId ||
    !organizationId ||
    !contentScopeId ||
    !Number.isInteger(credentialVersion) ||
    credentialVersion < 1
  ) {
    return noStoreJson(
      {
        error: "Missing required pre-body credential_validation authorization headers",
        code: "validation_grant_headers_required",
      },
      400,
    );
  }

  const authz = getDefaultCustomerAuthorizationService();
  const grantCheck = await authz.assertCustomerAuthorization({
    grantId,
    actorUserId,
    workspaceId,
    organizationId,
    requiredScope: "credential_validation",
    boundary: "persistence",
    credentialId,
    credentialVersion,
    encryptionEnvelopeVersion: 1,
    contentScopeId,
  });

  if (!grantCheck.ok) {
    return noStoreJson(
      {
        error: "credential_validation grant assertion failed before body read",
        code: grantCheck.code,
      },
      403,
    );
  }

  // Flag-off default in PR C: broker live validation stays closed until PR D enablement.
  if (process.env.FLAG_OPENCODE_OPENROUTER_BYOK !== "1") {
    return noStoreJson(
      {
        error: "OpenRouter hosted OpenCode validation is not enabled",
        code: "provider_rollout_hidden",
      },
      403,
    );
  }

  // Raw body is only read after credential_validation grant + rollout gate pass.
  const body = (await request.json().catch(() => null)) as Record<
    string,
    unknown
  > | null;
  if (!body || typeof body.rawKey !== "string" || body.rawKey.trim().length === 0) {
    return noStoreJson({ error: "Missing rawKey for validation" }, 400);
  }

  return noStoreJson(
    {
      error: "Broker validation execution requires PR D provider qualification enablement",
      code: "broker_validation_not_armed",
    },
    503,
  );
}
