import { NextResponse } from "next/server";
import type { VerifiedUser } from "@/server/request-auth";
import { createServiceClient } from "@/lib/supabase/server";
import logger from "@/server/logger";
import { buildTree } from "@/server/kb-reader";
import { withUserRateLimit } from "@/server/with-user-rate-limit";
import { resolveRepoConnectionState } from "@/lib/repo-status";
import { resolveActiveWorkspaceKbRoot } from "@/server/workspace-resolver";

async function getHandler(_req: Request, user: VerifiedUser) {
  const serviceClient = createServiceClient();

  // ADR-044 (#4543): the KB lives on the ACTIVE workspace, not the caller's own
  // `users` row. Reading `users` for an invited member resolves their empty solo
  // row → 404 → "No Project Connected". resolveActiveWorkspaceKbRoot mirrors the
  // active-repo route (claim → solo fallback, never a sibling) and gates on the
  // active workspace's repo_status + the owner's readiness.
  const access = await resolveActiveWorkspaceKbRoot(user.id, serviceClient);
  if (!access.ok) {
    return access.status === 404
      ? NextResponse.json({ error: "Workspace not found" }, { status: 404 })
      : NextResponse.json({ error: "Workspace not ready" }, { status: 503 });
  }

  // #4224/#4712/#14429 — lastSync + needsReconnect remain solo-owner signals;
  // connectionNotEligible surfaces for solo and team workspace owners so owners
  // can navigate to Settings → Disconnect → Connect, while non-owner members
  // see the KB tree without a Disconnect dead-end (ADR-044 Q2).
  let lastSync: unknown = null;
  let needsReconnect = false;
  let connectionNotEligible = false;
  if (access.activeWorkspaceId === user.id) {
    // Intentionally caller-id-scoped: solo own-row sync metadata only (AC2).
    // `kb_sync_history` stays on `users` (not relocated by ADR-044).
    const { data: ownRow } = await serviceClient
      .from("users")
      .select("kb_sync_history")
      .eq("id", user.id)
      .single();
    const historyArr = Array.isArray(ownRow?.kb_sync_history)
      ? (ownRow.kb_sync_history as unknown[])
      : [];
    lastSync = historyArr.length > 0 ? historyArr[historyArr.length - 1] : null;
    const connectionState = await resolveRepoConnectionState(
      access.repoStatus,
      null,
      user.id,
      access.activeWorkspaceId,
    );
    needsReconnect = connectionState.needsReconnect;
    connectionNotEligible = connectionState.connectionNotEligible;
  } else if (access.isOwner) {
    const connectionState = await resolveRepoConnectionState(
      access.repoStatus,
      null,
      user.id,
      access.activeWorkspaceId,
    );
    connectionNotEligible = connectionState.connectionNotEligible;
  }

  try {
    const tree = await buildTree(access.kbRoot);
    return NextResponse.json({
      tree,
      lastSync,
      needsReconnect,
      connectionNotEligible,
    });
  } catch (err) {
    logger.error({ err }, "kb/tree: unexpected error");
    return NextResponse.json(
      { error: "An unexpected error occurred" },
      { status: 500 },
    );
  }
}

export const GET = withUserRateLimit(getHandler, {
  perMinute: 60,
  feature: "kb.tree",
});
