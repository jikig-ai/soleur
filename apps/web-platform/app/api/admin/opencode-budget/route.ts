import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import { verifiedUserId } from "@/server/request-auth";
import {
  readFreshWorkspaceMembershipRoleFromDb,
  resolveWorkspaceOrganizationIdFromDb,
} from "@/server/customer-authorization";
import { getDefaultOpencodeCapLedgerService } from "@/server/opencode-cap-ledger";

export const dynamic = "force-dynamic";

// Server-owned operator/CFO cohort ceiling (OD-10): default $0 while flag-off;
// customers may never raise the cohort ceiling via client request payload.
const SERVER_DEFAULT_COHORT_CEILING_MICRO_USD = 0;

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export async function POST(request: Request) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) return rejectCsrf("api/admin/opencode-budget", origin);

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  const rawBody: unknown = await request.json().catch(() => null);
  if (!isPlainObject(rawBody)) {
    return noStoreJson({ error: "Invalid request payload" }, 400);
  }
  const body = rawBody;

  // OD-10: Workspace owners may never self-raise the operator/CFO cohort ceiling.
  if ("cohortCeilingMicroUsd" in body) {
    return noStoreJson(
      {
        error: "Cohort ceiling is server/operator-controlled and cannot be supplied by workspace owners",
        code: "cohort_ceiling_forbidden",
      },
      400,
    );
  }

  const workspaceId =
    typeof body.workspaceId === "string" ? body.workspaceId : "";
  const expectedVersion =
    typeof body.expectedVersion === "number" ? body.expectedVersion : -1;
  const monthlyCapMicroUsd =
    typeof body.monthlyCapMicroUsd === "number" ? body.monthlyCapMicroUsd : -1;

  if (
    !workspaceId ||
    !Number.isSafeInteger(expectedVersion) ||
    expectedVersion < 0 ||
    !Number.isSafeInteger(monthlyCapMicroUsd) ||
    monthlyCapMicroUsd < 0
  ) {
    return noStoreJson({ error: "Missing or invalid budget policy fields" }, 400);
  }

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
        error: "OpenRouter hosted OpenCode budget controls are not enabled",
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

  const ledger = getDefaultOpencodeCapLedgerService();
  const res = await ledger.writeBudgetPolicy({
    organizationId,
    workspaceId,
    expectedVersion,
    monthlyCapMicroUsd,
    cohortCeilingMicroUsd: SERVER_DEFAULT_COHORT_CEILING_MICRO_USD,
    actorUserId,
  });

  if (!res.ok) {
    const status =
      res.code === "stale_version"
        ? 409
        : res.code === "invalid_transition"
          ? 400
          : 500;
    return noStoreJson(
      { error: "Budget policy write refused", code: res.code },
      status,
    );
  }

  return noStoreJson({ policy: res.policy }, 200);
}
