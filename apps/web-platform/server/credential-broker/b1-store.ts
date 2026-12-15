/**
 * The B-1 / B-11 admission store reader (#11637 PR-3c, AC-C1, AC-L10, CTO T2, Guard 1).
 *
 * Calls migration 202's single atomic `SECURITY DEFINER` RPC `check_credential_broker_b1_admission` over a narrowed
 * service-role RPC client (`toApprovalRpcClient(createServiceClient())`) bounded by `B1_ADMIT_DEADLINE_MS` (3 s).
 *
 * Fail-closed invariants:
 *   - Zero environment, global, or CI bypasses (pinned by AST scan in `b1-store.test.ts` and `b1-seam.test.ts`).
 *   - Missing function/table (`42883`, `42P01`, `PGRST202`) -> `{ admit: false, condition: "store-absent" }`.
 *   - Any other RPC error, throw, timeout, non-boolean `admit`, or unknown condition -> `"store-unreadable"`.
 *   - Never emits or returns any member `user_id`, email, repository name, or database error text (CLO L8, B-4).
 */
import { isUuid } from "@/lib/is-uuid";
import { createServiceClient } from "@/lib/supabase/service";
import { toApprovalRpcClient } from "@/server/approval/rpc-client";
import type { ApprovalRpcClient, RpcResult } from "@/server/approval/service";

import { within } from "./vend-rpc";

/** Hard deadline for the cold-dispatch B-1 / B-11 admission RPC (CTO T2). */
export const B1_ADMIT_DEADLINE_MS = 3_000;

/** Why the seam refused: a closed set, the only B-1 detail that reaches Sentry (never a list member; CLO L8). */
export const B1_REFUSAL_CONDITIONS = Object.freeze([
  "store-absent",
  "store-unreadable",
  "workspace-not-listed",
  "no-members",
  "non-personnel-member",
  "notice-missing",
  "repo-not-allowlisted",
] as const);
export type B1RefusalCondition = (typeof B1_REFUSAL_CONDITIONS)[number];

export type B1Decision =
  | { readonly admit: true }
  | { readonly admit: false; readonly condition: B1RefusalCondition };

export interface B1AdmissionQuery {
  workspaceId: string;
  requesterUserId: string;
  repositories: readonly string[];
  expectedNoticeVersion: string;
}

const KNOWN_CONDITIONS: ReadonlySet<string> = new Set(B1_REFUSAL_CONDITIONS);
const STORE_ABSENT_CODES: ReadonlySet<string> = new Set(["42883", "42P01", "PGRST202"]);

const STORE_ABSENT: B1Decision = Object.freeze({ admit: false, condition: "store-absent" });
const STORE_UNREADABLE: B1Decision = Object.freeze({ admit: false, condition: "store-unreadable" });
const WORKSPACE_NOT_LISTED: B1Decision = Object.freeze({ admit: false, condition: "workspace-not-listed" });
const NO_MEMBERS: B1Decision = Object.freeze({ admit: false, condition: "no-members" });
const NOTICE_MISSING: B1Decision = Object.freeze({ admit: false, condition: "notice-missing" });

function isPlainObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/**
 * Evaluates the B-1 allowlists and B-11 prior-information notice record atomically in Postgres.
 * Never throws; returns `{ admit: true }` strictly when the live RPC answered `{ admit: true }` with `error === null`.
 */
export async function readB1Admission(
  query: B1AdmissionQuery,
  client?: ApprovalRpcClient,
): Promise<B1Decision> {
  if (!isUuid(query.workspaceId)) return WORKSPACE_NOT_LISTED;
  if (!isUuid(query.requesterUserId)) return NO_MEMBERS;
  if (typeof query.expectedNoticeVersion !== "string" || query.expectedNoticeVersion.length === 0) {
    return NOTICE_MISSING;
  }

  let res: RpcResult;
  try {
    const rpc = client ?? toApprovalRpcClient(createServiceClient());
    res = await within(
      Promise.resolve(
        rpc.rpc("check_credential_broker_b1_admission", {
          p_workspace_id: query.workspaceId,
          p_requester_user_id: query.requesterUserId,
          p_repositories: [...query.repositories],
          p_expected_notice_version: query.expectedNoticeVersion,
        }),
      ),
      B1_ADMIT_DEADLINE_MS,
    );
  } catch {
    return STORE_UNREADABLE;
  }

  if (!isPlainObject(res)) {
    return STORE_UNREADABLE;
  }

  if (res.error) {
    const code = typeof res.error.code === "string" ? res.error.code : "";
    return STORE_ABSENT_CODES.has(code) ? STORE_ABSENT : STORE_UNREADABLE;
  }

  const data = res.data;
  if (!isPlainObject(data) || typeof data.admit !== "boolean") {
    return STORE_UNREADABLE;
  }

  if (data.admit === true) {
    return Object.freeze({ admit: true });
  }

  const condition = data.condition;
  if (typeof condition === "string" && KNOWN_CONDITIONS.has(condition)) {
    return Object.freeze({ admit: false, condition: condition as B1RefusalCondition });
  }
  return STORE_UNREADABLE;
}
