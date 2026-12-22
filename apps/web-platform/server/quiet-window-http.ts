// #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// the HTTP face of the fail-closed kill-switch, shared by the routes that start
// work on a host (POST /api/repo/setup clones a working tree; POST /api/repo/create
// creates the repo that setup then clones). One helper so the refusal is identical
// everywhere: 503, Retry-After, a stable `code` the connect-repo page maps to calm
// copy, a static message (no ids, no internals), and a pino WARN breadcrumb
// (`level >= 40`) to clear Vector's `app_container_warn_filter`.
//
// Place the call AFTER auth and `trackSessionStart()`, and BEFORE any write, lock
// flip, resolution or clone: a refusal must leave repo_status, the filesystem and
// the user's GitHub account untouched.

import { NextResponse } from "next/server";
import { QUIET_WINDOW_CODE } from "@/lib/repo-connect-codes";
import { newAgentSessionsRefused, QUIET_WINDOW_MESSAGE } from "@/server/quiet-window";
import { mirrorWarnWithDebounce } from "@/server/observability";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import logger from "@/server/logger";

function refusalResponse(): NextResponse {
  return NextResponse.json(
    { error: QUIET_WINDOW_MESSAGE, code: QUIET_WINDOW_CODE },
    { status: 503, headers: { "Retry-After": "300" } },
  );
}

/** A 503 response while the kill-switch is on or unreadable, otherwise null (proceed). Fail-CLOSED on a throwing read. */
export async function quietWindowRefusal(
  surface: string,
  userId: string,
): Promise<NextResponse | null> {
  const userIdHash = hashUserIdValue(userId);
  let refused: boolean;
  try {
    refused = await newAgentSessionsRefused({ userId });
  } catch (err) {
    mirrorWarnWithDebounce(
      err,
      {
        feature: "quiet-window",
        op: "refuse-http-error",
        message: "quiet-window HTTP gate threw; refusing request (fail-closed)",
        extra: { surface },
      },
      "quiet-window",
      "quiet-window:refuse-http-error",
    );
    logger.warn(
      { feature: "quiet-window", op: "refuse-http-error", surface, userIdHash },
      "quiet-window: gate threw; refused HTTP request (fail-closed)",
    );
    return refusalResponse();
  }
  if (!refused) return null;
  logger.warn(
    { feature: "quiet-window", op: "refuse-http", surface, userIdHash },
    "quiet-window: refused a request that would start work on a host (new-sessions-paused)",
  );
  return refusalResponse();
}
