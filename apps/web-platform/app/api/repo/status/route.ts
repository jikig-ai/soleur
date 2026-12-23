import { NextResponse } from "next/server";
import { createServiceClient } from "@/lib/supabase/server";
import { existsSync } from "fs";
import { join } from "path";
import { parseErrorPayload } from "@/server/git-auth";
import {
  resolveActiveWorkspace,
  resolveActiveWorkspacePath,
} from "@/server/workspace-resolver";
import { verifiedUserId } from "@/server/request-auth";
import logger from "@/server/logger";

/**
 * GET /api/repo/status
 *
 * Returns the user's repository connection status.
 */
export async function GET(request: Request) {
  const userId = await verifiedUserId(request);

  if (!userId) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const serviceClient = createServiceClient();

  // ADR-044 / #14515: the repo-connection columns are authoritative on the
  // ACTIVE `workspaces` row. Resolve via membership-verified
  // `resolveActiveWorkspace` before querying `workspaces` with `serviceClient`
  // (failing closed with 503 on transient `workspace_members` probe errors),
  // and thread that single resolved id into `resolveActiveWorkspacePath` below.
  // `health_snapshot` is user-scoped and stays on `users`.
  const activeResolution = await resolveActiveWorkspace(userId, serviceClient);
  if (!activeResolution.ok) {
    return NextResponse.json(
      { error: "Could not resolve your active workspace. Please retry." },
      { status: 503 },
    );
  }
  const activeWorkspaceId = activeResolution.workspaceId;
  if (activeResolution.resetFromClaim) {
    logger.info(
      { userId, staleClaim: activeResolution.resetFromClaim },
      "repo status: stale team claim reset to caller's solo workspace",
    );
  }
  const [wsRes, userRes] = await Promise.all([
    serviceClient
      .from("workspaces")
      .select("repo_url, repo_status, repo_last_synced_at, repo_error")
      .eq("id", activeWorkspaceId)
      .maybeSingle(),
    serviceClient
      .from("users")
      .select("health_snapshot")
      .eq("id", userId)
      .maybeSingle(),
  ]);

  if (wsRes.error) {
    return NextResponse.json(
      { error: "Failed to read repository status" },
      { status: 500 },
    );
  }

  const workspaceData = wsRes.data;
  const status = workspaceData?.repo_status ?? "not_connected";
  const repoUrl = workspaceData?.repo_url ?? null;

  // Extract repo name from URL (e.g., "owner/repo" from "https://github.com/owner/repo")
  let repoName: string | null = null;
  if (repoUrl) {
    const match = repoUrl.match(/github\.com\/([^/]+\/[^/]+?)\/?$/);
    repoName = match?.[1] ?? null;
  }

  // Additional details only available when workspace is ready. Thread the
  // pre-resolved activeWorkspaceId so DB status and disk KB presence agree.
  let hasKnowledgeBase = false;
  if (status === "ready") {
    const workspacePath = await resolveActiveWorkspacePath(
      userId,
      serviceClient,
      activeWorkspaceId,
    );
    hasKnowledgeBase = existsSync(join(workspacePath, "knowledge-base"));
  }

  // Check for an active system sync conversation (#1816)
  let syncConversationId: string | null = null;
  if (status === "ready") {
    const { data: syncConv } = await serviceClient
      .from("conversations")
      .select("id")
      .eq("user_id", userId)
      .eq("domain_leader", "system")
      .eq("status", "active")
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle();

    syncConversationId = syncConv?.id ?? null;
  }

  // `repo_error` is TEXT. New writes are a JSON string of
  // `{ code, message, timestamp }` (see /api/repo/setup). Legacy rows
  // (pre-errorCode migration) contain plain stderr — parseErrorPayload
  // returns a `{errorMessage, errorCode: undefined}` shape so the UI
  // falls back to its legacy generic copy for those rows.
  const { errorMessage, errorCode } = parseErrorPayload(
    status === "error" ? (workspaceData?.repo_error ?? null) : null,
  );

  return NextResponse.json({
    status,
    repoUrl,
    repoName,
    lastSyncedAt: workspaceData?.repo_last_synced_at ?? null,
    hasKnowledgeBase,
    healthSnapshot: userRes.data?.health_snapshot ?? null,
    syncConversationId,
    errorMessage,
    errorCode,
  });
}
