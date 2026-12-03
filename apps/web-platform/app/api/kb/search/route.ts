import { NextResponse } from "next/server";
import type { VerifiedUser } from "@/server/request-auth";
import { createClient, createServiceClient } from "@/lib/supabase/server";
import { resolveIdentity } from "@/lib/feature-flags/identity";
import { isKbSemanticSearchEnabled } from "@/lib/feature-flags/server";
import { MAX_KB_QUERY_LENGTH } from "@/lib/kb-search-limits";
import logger from "@/server/logger";
import { searchKb, KbValidationError } from "@/server/kb-reader";
import { withUserRateLimit } from "@/server/with-user-rate-limit";
import { resolveActiveWorkspaceKbRoot } from "@/server/workspace-resolver";

async function getHandler(request: Request, user: VerifiedUser) {
  const serviceClient = createServiceClient();
  // ADR-044 (#4543): search the ACTIVE workspace's KB, not the caller's own
  // `users` row (an invited member's solo row is empty → 404).
  const access = await resolveActiveWorkspaceKbRoot(user.id, serviceClient);
  if (!access.ok) {
    return access.status === 404
      ? NextResponse.json({ error: "Workspace not found" }, { status: 404 })
      : NextResponse.json({ error: "Workspace not ready" }, { status: 503 });
  }

  const url = new URL(request.url);
  const query = url.searchParams.get("q");

  if (!query) {
    return NextResponse.json(
      { error: "Search query is required" },
      { status: 400 },
    );
  }

  // Validate query length BEFORE Flagsmith evaluation, SQLite, or ONNX (#13311).
  if (query.length > MAX_KB_QUERY_LENGTH) {
    return NextResponse.json(
      { error: `Search query exceeds maximum length of ${MAX_KB_QUERY_LENGTH} characters` },
      { status: 400 },
    );
  }

  try {
    // Stage 3 (#13311, ADR-337): dark-launched hybrid search evaluated with
    // the ACTIVE workspace's organizationId (CTO T2-r). Fail closed to lexical
    // searchKb() if identity or Flagsmith lookup throws; when OFF, never
    // import kb-semantic-service or touch .soleur/.
    let semanticEnabled = false;
    const flagsmithConfigured = Boolean(process.env.FLAGSMITH_SERVER_KEY?.trim());
    const envEnabled =
      process.env.FLAG_KB_SEMANTIC_SEARCH === "1" ||
      process.env.FLAG_KB_SEMANTIC_SEARCH === "true";
    if (flagsmithConfigured || envEnabled) {
      try {
        const baseIdentity = await resolveIdentity(await createClient());
        semanticEnabled = await isKbSemanticSearchEnabled({
          ...baseIdentity,
          // Never fall back to baseIdentity.orgId when active workspace is solo (organizationId === null).
          orgId: access.organizationId ?? null,
        });
      } catch {
        semanticEnabled = false;
      }
    }
    if (semanticEnabled) {
      const { searchKbHybrid } = await import("@/server/kb-semantic-service");
      const result = await searchKbHybrid(
        access.workspacePath,
        access.kbRoot,
        query,
        { workspaceId: access.activeWorkspaceId, userId: user.id },
      );
      return NextResponse.json({ query, ...result });
    }

    const result = await searchKb(access.kbRoot, query);
    return NextResponse.json({ query, ...result });
  } catch (err) {
    if (err instanceof KbValidationError) {
      return NextResponse.json({ error: err.message }, { status: 400 });
    }
    logger.error({ err }, "kb/search: unexpected error");
    return NextResponse.json(
      { error: "An unexpected error occurred" },
      { status: 500 },
    );
  }
}

export const GET = withUserRateLimit(getHandler, {
  perMinute: 60,
  feature: "kb.search",
});
