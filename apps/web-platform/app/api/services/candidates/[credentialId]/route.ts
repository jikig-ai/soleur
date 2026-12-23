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

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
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

  // Verify workspace membership BEFORE org/flag lookup and strictly BEFORE any raw body read
  // so non-members cannot probe foreign workspace existence or rollout state.
  const authz = getDefaultCustomerAuthorizationService();
  const membership = await authz.readFreshMembershipRole(
    actorUserId,
    workspaceId,
  );
  if (!membership.ok) {
    return noStoreJson(
      {
        error: "Workspace membership could not be verified",
        code: membership.code,
      },
      403,
    );
  }

  // Derive authoritative organizationId server-side and enforce flag-off gate
  // strictly BEFORE any raw body read.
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

  // Raw body is only read after membership + rollout gate + credential_validation grant pass.
  const rawBody: unknown = await request.json().catch(() => null);
  if (
    !isPlainObject(rawBody) ||
    typeof rawBody.rawKey !== "string" ||
    rawBody.rawKey.trim().length === 0
  ) {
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
