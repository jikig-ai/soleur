import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { verifiedUserId } from "@/server/request-auth";
import { readFreshWorkspaceMembershipRoleFromDb } from "@/server/customer-authorization";
import { getDefaultOpencodeCapLedgerService } from "@/server/opencode-cap-ledger";

export const dynamic = "force-dynamic";

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export async function POST(request: Request) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) return rejectCsrf("api/admin/opencode-budget", origin);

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
  const monthlyCapMicroUsd =
    typeof body.monthlyCapMicroUsd === "number" ? body.monthlyCapMicroUsd : -1;
  const cohortCeilingMicroUsd =
    typeof body.cohortCeilingMicroUsd === "number"
      ? body.cohortCeilingMicroUsd
      : -1;

  if (
    !organizationId ||
    !workspaceId ||
    expectedVersion < 0 ||
    monthlyCapMicroUsd < 0 ||
    cohortCeilingMicroUsd < 0
  ) {
    return noStoreJson({ error: "Missing or invalid budget policy fields" }, 400);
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

  const ledger = getDefaultOpencodeCapLedgerService();
  const res = await ledger.writeBudgetPolicy({
    organizationId,
    workspaceId,
    expectedVersion,
    monthlyCapMicroUsd,
    cohortCeilingMicroUsd,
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
