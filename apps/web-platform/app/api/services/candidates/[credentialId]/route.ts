import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import { verifiedUserId } from "@/server/request-auth";
import {
  getDefaultCustomerAuthorizationService,
  resolveWorkspaceOrganizationIdFromDb,
} from "@/server/customer-authorization";

export const dynamic = "force-dynamic";

const POSITIVE_INT_RE = /^[1-9]\d*$/;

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
 * enforces the org-scoped rollout flag, and asserts a live `credential_validation`
 * grant with fresh workspace membership BEFORE calling `request.json()` or reading
 * any raw request body bytes.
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
  const contentScopeId = request.headers.get("x-soleur-content-scope-id") ?? "";
  const rawVersion = request.headers.get("x-soleur-credential-version") ?? "";

  if (
    !grantId ||
    !workspaceId ||
    !contentScopeId ||
    !POSITIVE_INT_RE.test(rawVersion)
  ) {
    return noStoreJson(
      {
        error: "Missing required pre-body credential_validation authorization headers",
        code: "validation_grant_headers_required",
      },
      400,
    );
  }
  const credentialVersion = Number(rawVersion);

  // Derive authoritative organizationId server-side and enforce flag-off gate
  // BEFORE membership lookup and strictly BEFORE any raw body read.
  const organizationId = await resolveWorkspaceOrganizationIdFromDb(workspaceId);
  if (!organizationId || !(await isOpencodeOpenRouterByokEnabled(organizationId))) {
    return noStoreJson(
      {
        error: "OpenRouter hosted OpenCode validation is not enabled",
        code: "provider_rollout_hidden",
      },
      403,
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

  // Raw body is only read after rollout gate + credential_validation grant pass.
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
