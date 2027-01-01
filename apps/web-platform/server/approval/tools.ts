/**
 * Slice-1 approval tool set (#4672) and the Guard 2 census.
 *
 * `APPROVAL_REQUIRED_TOOLS` are the nine gated platform tools whose gate becomes a durable, action-bound approval
 * request (when the `approval-queue` flag is on), plus one `blocked` name that is not a tool, the credential vend
 * (`CREDENTIAL_VEND_TOOL`, below). Every OTHER gated tool in `TOOL_TIER_MAP` must be listed in
 * `APPROVAL_EXEMPT_TOOLS` with a one-line reason, so a newly added gated tool cannot silently stay on the old
 * in-memory path: the census test (test/approval/tools-census.test.ts) fails until it is classified.
 *
 * Adding a gated tool: follow the checklist in ADR-309 § Adding a gated tool (it owns it; do not restate it here).
 *
 * This module is dependency-free on purpose: the migration shape test, the canonicalizer and the
 * permission callback all import it.
 */

const P = "mcp__soleur_platform__";

/** The nine approval-required TOOL-CALL names: each is a registered platform tool with a canonical spec and a card. */
export const APPROVAL_TOOL_CALL_TOOLS = [
  `${P}email_send`,
  `${P}email_reply`,
  `${P}email_suppress`,
  `${P}github_push_branch`,
  `${P}create_pull_request`,
  `${P}github_trigger_workflow`,
  `${P}kb_share_create`,
  `${P}workspace_set_autonomous`,
  `${P}github_merge_pull_request`,
] as const;

/** A tool-call approval name (the nine). `SPECS` and `CanonicalAction.tool` are typed over this; `PHRASES` over all but the merge, which has its own card. */
export type ApprovalToolName = (typeof APPROVAL_TOOL_CALL_TOOLS)[number];

/**
 * The credential broker's vend name (#11637, ADR-311 D4). It is the one `blocked`-tier member of
 * `APPROVAL_REQUIRED_TOOLS`: never registered as a tool, so a model call naming it is denied before any approval
 * or card code on both runners, and `readCcMcpAllowlist` throws on it. It is a non-tool name: the broker's
 * `server/credential-broker/vend-decision.ts` lists and consumes its rows, and since PR-3a the card surfaces (render,
 * view-model, reattach) show its rows with their own vend card. See the ADR-309 addendum of 2026-11-19.
 */
export const CREDENTIAL_VEND_TOOL = `${P}credential_vend` as const;

export const APPROVAL_REQUIRED_TOOLS = [...APPROVAL_TOOL_CALL_TOOLS, CREDENTIAL_VEND_TOOL] as const;

/** Any approval-required name: the nine tool-call names plus the vend name. */
export type ApprovalRequiredName = ApprovalToolName | typeof CREDENTIAL_VEND_TOOL;

/**
 * The push tool's name, used by the cc push builder and the github tools. The Owner-only rule for the in-memory card when the
 * approval flow gives no verdict is not push-specific: it covers every approval-required tool (#12597).
 */
export const GITHUB_PUSH_BRANCH_TOOL = `${P}github_push_branch` satisfies ApprovalToolName;
/** The pull request tool's name, used by the web builder and its registrar (#14893). */
export const CREATE_PULL_REQUEST_TOOL = `${P}create_pull_request` satisfies ApprovalToolName;
/** The workflow start's name, used by its handler, its reports and the check for requests saved without a commit (#14595). */
export const GITHUB_TRIGGER_WORKFLOW_TOOL = `${P}github_trigger_workflow` satisfies ApprovalToolName;

/** The merge tool's name, used by its builder, its registrar and the gate (#14893). */
export const MERGE_PULL_REQUEST_TOOL = `${P}github_merge_pull_request` satisfies ApprovalToolName;

const REQUIRED = new Set<string>(APPROVAL_REQUIRED_TOOLS);
const TOOL_CALL = new Set<string>(APPROVAL_TOOL_CALL_TOOLS);

/** True for all ten approval-required names, the vend included (the cc allowlist throw and the census read this). */
export function isApprovalRequiredTool(toolName: string): toolName is ApprovalRequiredName {
  return REQUIRED.has(toolName);
}

/** True for the nine tool-call names only: the tool-call canonicalizer, the cards and re-attach read this (the vend has its own of each). */
export function isToolCallApprovalTool(toolName: string): toolName is ApprovalToolName {
  return TOOL_CALL.has(toolName);
}

const SLICE2 = "stays on the in-memory review gate in slice 1; candidate for a later slice";

/** Gated tools that deliberately stay on the existing in-memory review gate in slice 1, each with its reason. */
export const APPROVAL_EXEMPT_TOOLS: Readonly<Record<string, string>> = {
  [`${P}create_issue`]: `files an issue only, reversible by closing it; ${SLICE2}`,
  [`${P}kb_share_revoke`]: `revocation reduces exposure and is idempotent; ${SLICE2}`,
  [`${P}routine_run`]: `starts a registered routine the user already configured; ${SLICE2}`,
  [`${P}workstream_issue_create`]: `GitHub issue write through the audited accessor; ${SLICE2}`,
  [`${P}workstream_issue_set_status`]: `GitHub issue write through the audited accessor; ${SLICE2}`,
  [`${P}workstream_issue_update_title`]: `GitHub issue write through the audited accessor; ${SLICE2}`,
  [`${P}workstream_issue_update_fields`]: `GitHub issue write through the audited accessor; ${SLICE2}`,
  [`${P}workstream_issue_close`]: `GitHub issue write through the audited accessor, reversible by reopening; ${SLICE2}`,
  [`${P}crm_contact_upsert`]: `writes the founder's own CRM rows under the auth.uid()-pinned RPC; ${SLICE2}`,
  [`${P}crm_note_append`]: `writes the founder's own CRM rows under the auth.uid()-pinned RPC; ${SLICE2}`,
  [`${P}crm_contact_set_stage`]: `writes the founder's own CRM rows under the auth.uid()-pinned RPC; ${SLICE2}`,
  [`${P}plausible_create_site`]: `uses the user's own account-wide analytics key; credential-broker work (#9543) decides its gate`,
  [`${P}plausible_add_goal`]: `uses the user's own account-wide analytics key; credential-broker work (#9543) decides its gate`,
  [`${P}plausible_get_stats`]: `read-only against the user's own analytics key; credential-broker work (#9543) decides its gate`,
  [`${P}account_export_enqueue`]: `account data export is already a signed-in, user-initiated flow; ${SLICE2}`,
  [`${P}account_delete_initiate`]: `account deletion has its own typed confirmation flow; ${SLICE2}`,
};

export interface GatedToolCensus {
  /** Every tool whose tier is `gated` in the map. */
  gated: string[];
  /** Gated, but neither required nor exempt: a new tool nobody decided about. */
  unclassified: string[];
  /** Exempt entries whose reason is empty or blank. */
  emptyReason: string[];
  /** Both required and exempt. */
  doubleClassified: string[];
  /** Exempt entries that are no longer gated in the map (stale). */
  staleExempt: string[];
}

/**
 * Guard 2: classify every `gated` entry of a tier map. Throws when the census is vacuous (no gated tool, or an
 * empty required set): a census that checks zero tools must be red, not green.
 */
export function classifyGatedTools(
  tierMap: Readonly<Record<string, string>>,
  required: ReadonlyArray<string>,
  exempt: Readonly<Record<string, string>>,
): GatedToolCensus {
  const gated = Object.keys(tierMap).filter((k) => tierMap[k] === "gated");
  if (gated.length === 0 || required.length === 0) {
    throw new Error("approval tool census is vacuous: no gated tools or no required tools were enumerated");
  }
  const req = new Set(required);
  const gatedSet = new Set(gated);
  return {
    gated,
    unclassified: gated.filter((t) => !req.has(t) && !Object.hasOwn(exempt, t)),
    emptyReason: Object.keys(exempt).filter((t) => exempt[t].trim().length === 0),
    doubleClassified: Object.keys(exempt).filter((t) => req.has(t)),
    staleExempt: Object.keys(exempt).filter((t) => !gatedSet.has(t)),
  };
}
