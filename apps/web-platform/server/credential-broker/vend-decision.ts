import { ApprovalCanonicalError, canonicalizeVendAction, computeActionHashWithKey, type VendCanonicalAction } from "@/server/approval/canonical";
import { ApprovalServiceError, type ConsumeRejectReason, type ConsumeResult, type LiveApproval } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { isUuid } from "@/lib/is-uuid";
import type { BrokerFlag } from "./flag";
import { isGithubInjectHost } from "./inject-hosts";
import { safeVendFields, VEND_CONSUME_SUBREASONS, type VendAuditFields, type VendReason, type VendSubreason } from "./vend-audit-keys";
import { budgetNow, VendDeadlineError, withinBudget, withCode } from "./vend-rpc";
import { VEND_CONSUME_DEADLINE_MS, VEND_CONSUME_MIN_WINDOW_MS, VEND_FLAG_READ_DEADLINE_MS, VEND_LIST_DEADLINE_MS, VEND_REVOCATION_BUDGET_MS } from "./vend-limits";

/**
 * The vend decision (#11637, ADR-311 D4/D5): may the broker vend one GitHub credential for exactly this request? Pure apart
 * from its injected deps, and dark: no production module calls it (test/credential-broker/dark-boundary.test.ts).
 *
 * The only allow is a consumed approval: one approved, unexpired, action-bound row, consumed atomically by its action hash.
 * Everything else, including anything unexpected, refuses. Each refusal calls the audit's `refused` exactly once; a failing
 * audit sink changes neither the answer nor its reason. `consumed` means "approval spent", not "write delivered", and after
 * `rpc_error` the approval may or may not be spent. It never creates a row (the proposal path and the card are PR-3).
 */

/** From the server-side session registry only, never from request fields (CLO B-7). */
export interface VendBinding {
  sessionId: string;
  workspaceId: string;
  conversationId: string;
  requesterUserId: string;
}

/** Already classified: raw path and receive-pack parsing is PR-3. */
export interface VendRequest {
  host: string;
  method: string;
  kind: "git-push" | "rest" | "graphql" | "read" | "unknown";
  fields: unknown;
}

export interface VendDeps {
  readFlag(p: { workspaceId: string | null }): Promise<BrokerFlag>;
  listLive(conversationId: string): Promise<LiveApproval[]>;
  consume(p: { id: string; hash: string; conversationId: string }): Promise<ConsumeResult>;
  audit: {
    vended(fields: VendAuditFields): void;
    refused(fields: VendAuditFields & { reason: VendReason }): void;
  };
  randomId(): string;
  /**
   * The 32-byte action-hash key (F76): the dispatcher passes `deriveApprovalHashKey()` (`server/approval/hash-key.ts`), the hook
   * its derived subkey, so this module reads no environment. Read once per decision, after the action is built; any throw,
   * or a key that is not 32 bytes, refuses `approval-unavailable` / `key-unavailable` (F82).
   */
  actionHashKey(): Buffer;
}

/** The reasons a vend decision can carry: every vend reason but `chain-dead`, which no decision produces (#11637 PR-3b2: the forwarder's latched route answers it). */
export type DecidedVendReason = Exclude<VendReason, "chain-dead">;

export type VendDecision =
  | { allow: true; approvalId: string }
  /** `subreason`: a member of the audit's closed set (data P3-2: a new one that is not fails to compile). */
  | { allow: false; reason: DecidedVendReason; subreason?: VendSubreason; approvalId?: string };

// Both directions: a reason added to or removed from either list is a compile error here.
const _consumeReasons: [ConsumeRejectReason] extends [(typeof VEND_CONSUME_SUBREASONS)[number]]
  ? [(typeof VEND_CONSUME_SUBREASONS)[number]] extends [ConsumeRejectReason]
    ? true
    : never
  : never = true;
void _consumeReasons;

const CONSUME = new Set<string>(VEND_CONSUME_SUBREASONS);
const isConsumeSubreason = (v: unknown): v is (typeof VEND_CONSUME_SUBREASONS)[number] => typeof v === "string" && CONSUME.has(v);
/** The one binding check: all four ids whole UUIDs (the interceptor's gate imports it; review of #13848, pattern F-p7). */
export const isValidVendBinding = (b: VendBinding): boolean => [b.sessionId, b.workspaceId, b.conversationId, b.requesterUserId].every(isUuid);

/** The request line must be the approved action's: the REST method it names, and POST for a push. */
function methodBound(action: VendCanonicalAction, method: string): boolean {
  return method === (action.fields.kind === "rest" ? action.fields.method : "POST");
}

/**
 * `deadlineAt` (a `budgetNow()` value): the revocation budget's end, passed by the interceptor whose gate started it (Guard 7).
 * With none, the budget starts at this decision's flag read, and that read keeps its own 5 s.
 */
export interface DecideVendOptions {
  deadlineAt?: number;
}

export async function decideVend(deps: VendDeps, binding: VendBinding, request: VendRequest, opts?: DecideVendOptions): Promise<VendDecision> {
  let base: VendAuditFields = {};
  const refuse = (reason: DecidedVendReason, subreason?: VendSubreason, ids?: { approvalId: string; hash: string }): VendDecision => {
    try {
      deps.audit.refused({
        ...base,
        reason,
        ...(subreason ? { subreason } : {}),
        ...(ids ? { approval_id: ids.approvalId, action_sha256: ids.hash } : {}),
      });
    } catch {
      // A failing sink must not change the answer.
    }
    return { allow: false, reason, ...(subreason ? { subreason } : {}), ...(ids ? { approvalId: ids.approvalId } : {}) };
  };
  let approvalId: string;
  try {
    // Read the arguments once, so a caller that replaces them across an await cannot mix two requests or two workspaces. The
    // contents of `fields` are read once too, when the action is built after the flag read: the caller must not mutate them.
    const b: VendBinding = {
      sessionId: binding.sessionId,
      workspaceId: binding.workspaceId,
      conversationId: binding.conversationId,
      requesterUserId: binding.requesterUserId,
    };
    const { host, method, kind, fields } = request;
    const line = { session: b.sessionId, source: "decision", host, method, class: kind };
    base = safeVendFields(line);
    base = safeVendFields({ ...line, request_id: deps.randomId() });
    // Guard 7: one revocation budget. A given deadline bounds every read and RPC below; with none, it starts at this flag read.
    const given = opts?.deadlineAt;
    const deadlineAt = typeof given === "number" && Number.isFinite(given) ? given : undefined;
    const budgetEnd = deadlineAt ?? budgetNow() + VEND_REVOCATION_BUDGET_MS;
    // 0. The flag. Off means nothing below runs: no host check, no approval read.
    let flag: BrokerFlag;
    try {
      flag = await withinBudget(() => deps.readFlag({ workspaceId: b.workspaceId }), VEND_FLAG_READ_DEADLINE_MS, deadlineAt);
    } catch {
      return refuse("flag-off", "read-failed");
    }
    if (flag.on !== true) return refuse("flag-off", flag.subreason);
    // 1-3. Binding, host, kind.
    if (!isValidVendBinding(b)) return refuse("binding-invalid");
    if (!isGithubInjectHost(host)) return refuse("not-allowlisted");
    if (kind === "graphql") return refuse("graphql-refused");
    if (kind === "read") return refuse("read-not-supported");
    if (kind !== "git-push" && kind !== "rest") return refuse("unclassified");
    // 4-5. The action and its hash.
    let action: VendCanonicalAction;
    try {
      action = canonicalizeVendAction(kind, host, fields);
    } catch {
      return refuse("invalid-action");
    }
    if (!methodBound(action, method)) return refuse("invalid-action", "method-mismatch");
    // The key in its own try (F82): whatever the dep throws is a key failure, never `internal` and never its text.
    let key: Buffer;
    try {
      key = deps.actionHashKey();
    } catch {
      return refuse("approval-unavailable", "key-unavailable");
    }
    let hash: string;
    try {
      hash = computeActionHashWithKey({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: b.workspaceId, conversationId: b.conversationId, action }, key);
    } catch (e) {
      return e instanceof ApprovalCanonicalError && e.code === "key_unavailable"
        ? refuse("approval-unavailable", "key-unavailable")
        : refuse("invalid-action");
    }
    // 6. Exactly one live row bound to this action, workspace and requester.
    let rows: LiveApproval["approval"][];
    try {
      rows = (await withinBudget(() => deps.listLive(b.conversationId), VEND_LIST_DEADLINE_MS, budgetEnd))
        .map((l) => l.approval)
        .filter(
          (r) =>
            r.tool_name === CREDENTIAL_VEND_TOOL &&
            r.action_sha256 === hash &&
            r.workspace_id === b.workspaceId &&
            r.conversation_id === b.conversationId &&
            r.requested_by_user_id === b.requesterUserId,
        );
    } catch (e) {
      if (e instanceof VendDeadlineError) return refuse("approval-unavailable", "list-timeout");
      return refuse("approval-unavailable", withCode("list-failed", e instanceof ApprovalServiceError ? e.code : undefined));
    }
    if (rows.length > 1) return refuse("ambiguous-approval");
    const row = rows[0];
    if (!row) return refuse("no-approval");
    const ids = { approvalId: row.id, hash };
    if (row.status === "pending") return refuse("pending", undefined, ids);
    if (row.status !== "approved") return refuse("no-approval");
    // 7. Spend it, once. Only the database's own `consumed: true` is an allow. Not called with less than the minimum window
    // left (CTO R5): a consume cut short by the budget would still spend the approval in the database.
    if (budgetEnd - budgetNow() < VEND_CONSUME_MIN_WINDOW_MS) return refuse("approval-unavailable", "consume-timeout", ids);
    let c: ConsumeResult;
    try {
      c = await withinBudget(() => deps.consume({ id: row.id, hash, conversationId: b.conversationId }), VEND_CONSUME_DEADLINE_MS, budgetEnd);
    } catch (e) {
      if (e instanceof VendDeadlineError) return refuse("approval-unavailable", "consume-timeout", ids);
      return refuse("consume-failed", "rpc_error", ids);
    }
    if (c?.consumed !== true) {
      const reason = isConsumeSubreason(c?.reason) ? c.reason : "unknown";
      return refuse("consume-failed", reason === "rpc_error" ? withCode(reason, c.code) : reason, ids);
    }
    approvalId = row.id;
  } catch {
    // A null argument, a failed id source, or a dependency answering null. Never passes the error on: its text could carry a path, a query or database text.
    return refuse("internal");
  }
  try {
    deps.audit.vended({ ...base, approval_id: approvalId });
  } catch {
    // The approval is already spent; a failed log line does not change the answer.
  }
  return { allow: true, approvalId };
}
