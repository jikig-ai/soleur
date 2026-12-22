// SECURITY DEFINER RPC-bypass classification (#6256, ADR-111, AC8).
//
// Every `SECURITY DEFINER` fn that `authenticated` may EXECUTE (catalog.ts) must
// appear in EXACTLY ONE of the three maps below — the coverage gate asserts
// `keys(ATTACK) ∪ keys(EXCLUDED) ∪ keys(KNOWN_EXPOSURES) == catalog set` and fails
// on any uncovered fn (self-tracking: a new definer fn granted to authenticated
// reds the suite until classified).
//
//  - ATTACK: driven with tenant-B claims + tenant-A params; MUST deny (throw, or
//    return null/false/empty/0-rows). A fn that returns A's data or a non-empty
//    result = a bypass = leaked.
//  - EXCLUDED: no workspace-tenancy param to forge — the fn keys entirely on
//    `auth.uid()` (self-scoped) or a non-workspace global namespace (recipient
//    suppression), or is a trigger fn not callable directly. Rationale required.
//  - KNOWN_EXPOSURES: the fn DOES leak cross-tenant today (harness found it); the
//    denial assertion is run under `test.fails` and references the tracking issue,
//    so the suite stays green while the exposure is tracked — and flips RED (via a
//    now-passing assertion) the moment the grant is fixed, forcing un-baselining.

import type { Ctx } from "./targets";

/** Extended fixture: A-owned resource ids the RPC attacks address. */
export interface RpcCtx extends Ctx {
  kbFileA: string;
  messageA: string;
  delegationA: string;
  /** An A-owned beta-CRM contact (crm_contact_set_stage / crm_note_append target). */
  contactA: string;
  /** An A-owned inbox item, pinned to user_id=userA (set_inbox_item_state target). */
  inboxA: string;
  /** An A-owned email_triage_item (wsA-owner-gated; set_email_triage_status target). */
  emailTriageA: string;
  /** A pending A-workspace approval_request (decide_approval target; mig 180). */
  approvalA: string;
  /** An A-owned scope_grant (authorize_template p_grant_id cross-founder-ref target). */
  scopeGrantA: string;
}

/**
 * ATTACK cases — each SQL is executed under tenant-B claims and must DENY.
 * SQL returns a single classifiable scalar (null/false/0 = denied) or throws
 * (a membership/ownership guard rejecting the cross-tenant caller = denied).
 */
export const ATTACK_SQL: Record<string, (c: RpcCtx) => string> = {
  // workspace-tenancy param → membership guard raises 42501 / owner error, or getter returns null
  set_repo_status: (c) => `select set_repo_status('${c.wsA}','ready',null)`,
  set_current_workspace_id: (c) => `select set_current_workspace_id('${c.wsA}')`,
  set_workspace_autonomous_ack: (c) => `select set_workspace_autonomous_ack('${c.wsA}')`,
  set_workspace_bash_autonomous: (c) => `select set_workspace_bash_autonomous('${c.wsA}',true)`,
  set_workspace_debug_mode: (c) => `select set_workspace_debug_mode('${c.wsA}',true)`,
  set_workspace_web_egress: (c) => `select set_workspace_web_egress('${c.wsA}',true)`,
  get_workspace_autonomous_ack: (c) => `select get_workspace_autonomous_ack('${c.wsA}')`,
  get_workspace_bash_autonomous: (c) => `select get_workspace_bash_autonomous('${c.wsA}')`,
  get_workspace_debug_mode: (c) => `select get_workspace_debug_mode('${c.wsA}')`,
  get_workspace_web_egress: (c) => `select get_workspace_web_egress('${c.wsA}')`,
  // Member-checked held-files read (mig 187, three columns since mig 188, #12714): zero rows for tenant B, so the count is 0 = denied.
  get_workspace_kb_sync_held: (c) => `select count(*) from get_workspace_kb_sync_held('${c.wsA}')`,
  // Member-only egress audit summary (mig 177, #9545 PR2): the in-body membership check raises 42501 for tenant B.
  get_egress_audit_summary: (c) => `select get_egress_audit_summary('${c.wsA}', 200, null)`,
  // Windowed member read (mig 183, #11238): a distinct function name, not an overload, so AC7/AC8 stay overload-free.
  // Same in-body membership check (42501 for tenant B); '30d' is a valid window so the denial is the membership one.
  get_egress_audit_window_summary: (c) => `select get_egress_audit_window_summary('${c.wsA}', 200, null, '30d')`,
  resolve_workspace_installation_id: (c) => `select resolve_workspace_installation_id('${c.wsA}')`,
  claim_repo_clone_lock: (c) => `select claim_repo_clone_lock('${c.wsA}')`,
  is_workspace_member: (c) => `select is_workspace_member('${c.wsA}', auth.uid())`,
  is_workspace_owner: (c) => `select is_workspace_owner('${c.wsA}', auth.uid())`,
  set_workspace_default_engine: (c) => `select set_workspace_default_engine('${c.wsA}','claude-code','managed')`,
  bind_agent_engine_run: (c) =>
    `select bind_agent_engine_run('${c.wsA}','conversation','${c.convA}',NULL,NULL,'${c.userB}')`,
  // Stage-2 PR C (mig 210, #14404): v2 canonical binding RPC — tenant B attempting to bind tenant A's workspace/conversation must be denied (42501).
  bind_agent_engine_run_v2: (c) =>
    `select bind_agent_engine_run_v2('${c.wsA}','conversation','${c.convA}',NULL,NULL,'${c.userB}','opencode','byok','opencode-v1','{"bindingSchemaVersion":"v1"}'::jsonb,'v1','${"0".repeat(64)}',NULL,NULL)`,
  // Event append is authenticated-callable, but the run id is still tenant-
  // scoped: use an existing tenant-A run and a valid envelope so authorization,
  // not schema validation or a missing foreign key, decides the attack.
  append_agent_engine_event: (c) =>
    `select append_agent_engine_event('${c.engineRunA}','engine-event-1',1,'{"type":"lifecycle","source_type":"text"}'::jsonb)`,
  // Stage-2 PR C (mig 210, #14404): v2 projection append RPC — tenant B appending to tenant A's run must be denied (42501).
  append_agent_engine_event_v2: (c) =>
    `select append_agent_engine_event_v2('${c.engineRunA}','engine-event-v2-1',2,'{"type":"lifecycle","source_type":"usage"}'::jsonb,'att-1',NULL,NULL,'opencode.projection.v1','${"0".repeat(64)}')`,
  // Stage-2 PR C (mig 209, #14404): customer authorization RPCs — tenant B acting on tenant A's workspace/grant must be denied (42501).
  issue_customer_authorization_grant: (c) =>
    `select issue_customer_authorization_grant('${c.wsA}','${c.wsA}','${c.userB}','${"a".repeat(64)}','00000000-0000-4000-8000-000000000001',NULL,'credential_validation','scope:repo:org/repo',ARRAY['content_read'],'v1','${"b".repeat(64)}','idem-attack-1','${"c".repeat(64)}','${"d".repeat(64)}',now() + interval '15 minutes')`,
  record_customer_inference_instruction: (c) =>
    `select record_customer_inference_instruction('00000000-0000-4000-8000-000000000001','${c.userB}','${"a".repeat(64)}','${"c".repeat(64)}','${"d".repeat(64)}')`,
  withdraw_customer_authorization_grant: (c) =>
    `select withdraw_customer_authorization_grant('00000000-0000-4000-8000-000000000001','${c.userB}','${"a".repeat(64)}','${"c".repeat(64)}','${"d".repeat(64)}')`,
  is_email_triage_workspace_owner: (c) => `select is_email_triage_workspace_owner('${c.wsA}', auth.uid())`,
  list_workspace_member_actions: (c) => `select count(*) from list_workspace_member_actions('${c.wsA}',10,null,null)`,
  invite_workspace_member: (c) =>
    `select invite_workspace_member('${c.wsA}', auth.uid(), 'attestation-16-chars-min','iphash','ua')`,
  grant_byok_delegation: (c) =>
    `select grant_byok_delegation('${c.userA}','${c.userB}','${c.wsA}',1000,100,null,'${c.userB}')`,
  // resource-id param owned by A → ownership guard raises, or predicate returns false
  set_conversation_visibility: (c) => `select set_conversation_visibility('${c.convA}','private')`,
  set_kb_file_visibility: (c) => `select set_kb_file_visibility('${c.kbFileA}','workspace')`,
  is_message_owner: (c) => `select is_message_owner('${c.messageA}', auth.uid())`,
  is_attachment_path_workspace_member: (c) => `select is_attachment_path_workspace_member('${c.convA}', auth.uid())`,
  revoke_byok_delegation: (c) => `select revoke_byok_delegation('${c.delegationA}', auth.uid(), 'admin_revoke')`,
  update_byok_delegation_cap: (c) => `select update_byok_delegation_cap('${c.delegationA}',500,50, auth.uid())`,
  withdraw_byok_delegation_consent: (c) => `select withdraw_byok_delegation_consent('${c.delegationA}')`,
  // Real A-owned resources so the OWNERSHIP guard (not a NOT-FOUND/validation
  // error) is what rejects tenant-B — otherwise the case is vacuous (F2).
  crm_contact_set_stage: (c) => `select crm_contact_set_stage('${c.contactA}','contacted')`,
  crm_note_append: (c) => `select crm_note_append('${c.contactA}','body',ARRAY['sales'],null)`,
  // Atomic contact-PII read + Art.5(2) audit (mig 127); ownership-guarded → a
  // non-owner reading another founder's contact PII must be denied (42501).
  crm_get_contact_detail: (c) => `select crm_get_contact_detail('${c.contactA}')`,
  // Owner-only decision (mig 180, #4672) on a REAL pending request of workspace A: tenant B is not an Owner of wsA,
  // so the in-body owner check raises 42501 (the same error as for a missing id: no existence oracle). The check runs
  // before the row lock and before any status branch, so it also guards the Owner revoke (deny on an approved row).
  decide_approval: (c) => `select decide_approval('${c.approvalA}','approve')`,
  set_inbox_item_state: (c) => `select set_inbox_item_state('${c.inboxA}','archived')`,
  // workspace-OWNER-gated (is_email_triage_workspace_owner, mig 111) on a REAL
  // A-owned triage item → a non-owner tenant-B caller raises 42501 "not authorized"
  // (same error for missing + non-owner, no existence oracle). The seed makes it a
  // real row so the denial is the owner-guard, not P0002 no_data_found (#6307 Item 2).
  set_email_triage_status: (c) => `select set_email_triage_status('${c.emailTriageA}','archived')`,
  // self-target GDPR fns that MUST reject a non-self caller (they take p_user_id)
  anonymise_action_sends: (c) => `select anonymise_action_sends('${c.userA}')`,
  anonymise_template_authorizations: (c) => `select anonymise_template_authorizations('${c.userA}')`,
};

/** EXCLUDED — no workspace-tenancy param to forge; covered with rationale (AC8). */
export const EXCLUDED: Record<string, string> = {
  // self-scoped: key entirely on auth.uid(); no caller-supplied tenancy param
  grant_action_class: "founder_id = auth.uid(); grants a scope to the CALLER only",
  revoke_action_class: "founder_id = auth.uid(); revokes the CALLER's own scope",
  revoke_template_authorization: "template auths are founder-scoped by auth.uid(); no A-addressable param",
  authorize_template: "founder_id = auth.uid() → the fn writes the CALLER's OWN template_authorization row (a generic 'non-null ⇒ leaked' classifier is wrong here — B writing B's own row is legal). NOT in the generic ATTACK loop; the security property (a founder cannot back an authorization with a grant they do not own via the p_grant_id cross-ref) is fuzzed by the dedicated bespoke test in rls-rpc.integration.test.ts (#6307 Item 2)",
  crm_contact_upsert: "founder_id = auth.uid(); p_id resolves within the caller's own founder scope (insert-if-not-owned)",
  record_legal_acceptance: "founder_id = auth.uid(); the actor is the verified session, there is no tenancy or user parameter to forge; cross-user denial (another user's challenge cannot back a Yes) is asserted in legal-acceptance.tenant-isolation.test.ts (mig 184, #12011)",
  check_my_revocation: "self-only (p_jwt_iat is the caller's own token iat)",
  my_revocation_status: "self-only; reads auth.uid()'s revocation state, no params",
  is_jti_denied_from_jwt: "reads the caller's own request.jwt.claims jti; no tenancy param",
  users_own_github_username: "zero-arg, auth.uid()-pinned own-row PK lookup (mig 176 policy helper); nothing to forge",
  users_own_kb_sync_history: "zero-arg, auth.uid()-pinned own-row PK lookup (mig 176 policy helper); nothing to forge",
  users_own_health_snapshot: "zero-arg, auth.uid()-pinned own-row PK lookup (mig 176 policy helper); nothing to forge",
  set_current_organization_id: "sets the CALLER's own current-org session pointer (user_session_state for auth.uid())",
  append_kb_sync_row: "appends to the caller's own kb-sync log; p_row is the caller's payload, no A-addressable id",
  // global (non-workspace) namespace: recipient-hash suppression is cross-tenant BY DESIGN (a shared send-dedup ledger)
  is_recipient_suppressed: "global recipient-hash suppression namespace; not workspace-tenant scoped",
  outbound_send_exists: "global recipient-hash / body-sha dedup namespace; not workspace-tenant scoped",
  record_outbound_send: "global recipient-hash send ledger; not workspace-tenant scoped",
  suppress_recipient: "global recipient-hash suppression ledger; not workspace-tenant scoped",
};

/**
 * KNOWN_EXPOSURES — the fn leaks cross-tenant TODAY. Same residual-grant root
 * cause: the migration granted EXECUTE to `service_role` only, but Supabase's
 * default privileges left `authenticated` (and `anon`) an EXECUTE grant, and the
 * fn trusts caller-supplied params without an `auth.uid()` check. Tracked by the
 * issue; asserted under `test.fails` (green while exposed, RED once fixed).
 *
 * The #6306 exposures (find_stuck_active_conversations + acquire/release/touch_
 * conversation_slot, plus the release_slot_on_archive trigger fn) were CLOSED by
 * migration 128_revoke_definer_rpc_residual_grants (PR #6318): it revokes the
 * residual anon/authenticated EXECUTE, so those fns drop out of the
 * `securityDefinerAuthenticatedFns` catalog entirely and no longer belong in any
 * of the three maps. Un-baselined here per the harness's own forced-un-baselining
 * contract (this docstring, line 15-18) — the AC8 coverage gate's `stale` check
 * (classified − catalog) fails until they are removed. Empty now (no tracked
 * live exposure); the deploy-time `verify/128_*.sql` sentinel is the durable
 * regression guard for the closed grant.
 *
 * ANON DIMENSION (#6307 Item 4, reconciled against the merged tree): the issue's
 * premise — "the 4 #6306 fns are EXECUTE-granted to anon too; drive them under
 * anon" — is OBSOLETE. Mig 128 revoked those grants from anon AND authenticated,
 * and `securityDefinerAnonFns` currently returns ZERO fns (no public definer fn is
 * anon-executable), so there is no concrete anon exposure to baseline here. The
 * durable half of Item 4 shipped instead: the `securityDefinerAnonFns` enumerator +
 * the AC7 anon coverage gate (rls-rpc.integration.test.ts) — the forward tripwire
 * that reds if any future migration re-introduces an anon EXECUTE grant (the exact
 * #6306 root cause). Full anon ATTACK-coverage (driving these maps under anon with
 * re-reasoned `EXCLUDED` rationales) becomes actionable only once an anon-executable
 * definer fn exists; the tripwire surfaces that, so no speculative issue is filed
 * for an empty set.
 */
export const KNOWN_EXPOSURES: Record<string, { issue: string; note: string }> = {};

/**
 * The names of every DEFINER fn `authenticated` may EXECUTE, per this AC8 classification
 * registry (ATTACK ∪ EXCLUDED ∪ KNOWN_EXPOSURES). Single source of truth: the AC8
 * coverage gate asserts this set == the live authenticated-executable catalog, and the
 * static migration-lint (#6328, ADR-112) consumes it as its authenticated-callable
 * allowlist — so the static tier can never bless a fn AC8 has not classified. Keyed by
 * bare `proname` (matching pg_proc); see ADR-112 for the name-collision-on-overload
 * residual this keying inherits from AC8.
 */
export const CLASSIFIED_DEFINER_FN_NAMES: ReadonlySet<string> = new Set<string>([
  ...Object.keys(ATTACK_SQL),
  ...Object.keys(EXCLUDED),
  ...Object.keys(KNOWN_EXPOSURES),
]);
