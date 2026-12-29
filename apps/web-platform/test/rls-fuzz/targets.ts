// Per-table isolation registry (#6256, ADR-111, AC1/AC2/AC3).
//
// The catalog (catalog.ts) is the ENUMERATOR; this registry supplies the faithful
// per-table seed + attack SQL. The driver asserts registry ⇔ catalog (AC1): a new
// isolated table with no entry here fails the coverage gate, and an entry naming a
// table the catalog no longer classifies as isolated fails too. Seeds are hand-
// written (heterogeneous columns/FKs/CHECKs across 21 tables), never generic —
// but every seed is validated against the live migrated schema, and the driver's
// service_role `count=1` precondition (AC2) proves each seed actually landed a row
// before any tenant-B `count=0` is read as "denied" rather than "empty".

import { randomUUID } from "node:crypto";
import type postgres from "postgres";

type Handle = postgres.Sql<{}> | postgres.TransactionSql<{}>;

/** Synthetic two-tenant fixture (cq-test-fixtures-synthesized-only). */
export interface Ctx {
  userA: string;
  userB: string;
  /** A co-member of wsA — the byok_delegations grantee (its trigger requires a real member). */
  userC: string;
  wsA: string;
  wsB: string;
  orgA: string;
  /** An A-owned conversation (parent for messages / user_concurrency_slots seeds). */
  convA: string;
  /** A second A-owned conversation — the ucs INSERT-forge needs a non-colliding (user,conv) pair. */
  convA2: string;
  /** An A-owned Codex engine run with a seeded generation-bound history acknowledgment. */
  engineRunA: string;
  engineAuthModeGenerationA: string;
}

/** A WHERE clause + params that uniquely identify A's seeded canonical row. */
export interface Locate {
  where: string;
  params: unknown[];
}

export interface Target {
  table: string;
  /** A real column to self-assign in the UPDATE attack (`SET col = col`); value irrelevant. */
  updateCol: string;
  /** Ensure A's canonical row exists on the base (service_role) handle; return its locate. */
  seed(base: Handle, ctx: Ctx): Promise<Locate>;
  /**
   * The cross-tenant INSERT-forge attack: insert an A-owned-scope row under the
   * attack handle with FRESH unique values (so a real leak surfaces as a committed
   * row, never masked by a 23505 unique_violation). `undefined` when the table has
   * a BEFORE-INSERT trigger/validation that fires ahead of the RLS WITH CHECK and
   * would raise a non-42501 error, or the schema cannot express a fresh,
   * non-conflicting cross-tenant row (for example, one row per workspace).
   */
  forge?(h: Handle, ctx: Ctx): Promise<unknown>;
  /**
   * When true, the table's PERMISSIVE SELECT policy references `auth.users`
   * (mig 075), which `authenticated` cannot read (no grant) — so an authenticated
   * SELECT raises 42501 "permission denied for table users" for EVERY tenant,
   * A and B alike. That is a grant-layer property, not a tenant decision, so the
   * SELECT positive-control is skipped and a permission-denied on the cross-tenant
   * SELECT counts as a denial. The load-bearing isolation proof for this table is
   * then the service_role count=1 precondition + the write-side attacks (INSERT /
   * UPDATE / DELETE never read auth.users). Whether prod carries the same
   * auth.users grant is checked by the prod-parity diff (AC6).
   */
  selectAuthBlocked?: boolean;
}

/**
 * Workspace-tenancy RLS tables (carry `workspace_id`/`message_id`) that are NOT
 * base-matrix targets, each with a rationale (AC1b coverage gate). These are
 * isolated by a non-`is_workspace_member` predicate or belong to a distinct
 * isolation dimension; excluding them here (rather than letting them silently
 * escape the predicate-based enumerator) keeps the gap TRACKED — a new
 * workspace-scoped table reds the suite until it is a target or listed here.
 * Deepening these into real base-table targets is tracked in the harness-hardening
 * follow-up issue.
 */
export const EXCLUDED_ISOLATION: Record<string, string> = {
  // Kept in EXCLUDED_ISOLATION for the AC1b coverage gate (they carry workspace_id
  // so they surface in workspaceTenancyTables(), but none is `is_workspace_member`-
  // keyed → none can be an AC1 base target). Four now carry a FAITHFUL bespoke attack
  // (rls-excluded-deepened.integration.test.ts, #6307 Phase 4/AC4); two remain
  // rationale-only exclusions (object isolation / no authenticated grant).
  message_attachments:
    "attachment OBJECT isolation is covered by storage.objects (AC9); the metadata-row RLS is an EXISTS-join through messages (itself a fuzzed target) with an is_message_owner INSERT WITH CHECK — sharpened rationale, direct base-table target still deferred",
  inbox_item:
    "user-or-owner-gated inbox (SELECT: user_id=auth.uid() OR workspace-owner); table-level INSERT REVOKE'd from authenticated → now fuzzed on SELECT-USING isolation (owner sees, co-member denied) in rls-excluded-deepened, plus the set_inbox_item_state RPC write attack (AC8)",
  email_triage_items:
    "workspace-OWNER-gated (is_email_triage_workspace_owner, mig 111 dropped the user_id policy); INSERT REVOKE'd from authenticated → now fuzzed on SELECT-USING (owner userA sees, co-member userC denied) in rls-excluded-deepened via the shared seedEmailTriageItem fixture + the set_email_triage_status RPC attack (Phase 7)",
  email_inbox_routes:
    "inbound email routing table (mig 155, ADR-269): RLS ENABLED with ZERO policies and ALL privileges revoked from anon/authenticated (service-role-only) → every authenticated read or write is denied for every tenant, so a co-member positive control is schema-impossible; the grant-level denial is asserted by supabase/verify/155_email_inbox_routes.sql and scripts/check-tom4-rls-posture.sh",
  codex_history_transfer_notice_issuances:
    "private one-use notice ledger (mig 225): RLS ENABLED with ZERO policies and ALL direct table privileges revoked from anon/authenticated/service_role; only scoped SECURITY DEFINER RPCs can access it. A tenant SELECT positive control is schema-impossible; disposable PostgreSQL coverage in migration-221-codex-history-transfer-ack.integration.test.ts verifies a stored issuance and direct-access denial, while rls-rpc.integration.test.ts attacks the authenticated acknowledgment RPC.",
  dsar_export_jobs:
    "GDPR DSAR export jobs, user-keyed (auth.uid()=user_id), SELECT-only policy → now fuzzed on SELECT-USING (owner sees, co-member denied) in rls-excluded-deepened; INSERT default-denied (no INSERT policy) so no write-forge",
  dsar_export_proofs:
    "DSAR step-up proofs (migration 227): zero policies and zero direct API-role grants. Catalog grant parity checks direct denial, and the disposable admission fixture exercises proof binding and redemption through service-only RPCs.",
  dsar_notice_snapshots:
    "DSAR request-time snapshots (migration 227): zero policies and zero direct API-role grants. Catalog grant parity checks direct denial, and the disposable admission fixture exercises snapshot reads bound to the job, subject, workspace and claim.",
  workspace_egress_audit_rollup:
    "egress audit rollup (mig 162, #9545 PR1): RLS ENABLED with ZERO policies and ALL privileges revoked from anon/authenticated (service-role RPC writes only, nothing reads in PR1) -> every authenticated read or write is denied by grant, fuzzed in egress-audit-rollup.integration.test.ts (members of both workspaces denied 42501 with a service-role positive control). PR2 (mig 177) does NOT add a member SELECT policy: members read only through the get_egress_audit_summary RPC. #11238 (mig 183) adds a second read function, get_egress_audit_window_summary, with a 24h/7d/30d window and the same membership-first contract; still no member SELECT policy and no table grant, so this table stays an excluded, zero-policy target (ADR-288 amendments).",
  approval_request:
    "durable approval requests (mig 180, #4672): workspace-OWNER-gated SELECT (is_workspace_owner(workspace_id, auth.uid())), no INSERT/UPDATE/DELETE policy and no write grant for any api role (every write is an approval RPC under a write-once trigger) -> fuzzed on SELECT-USING (owner sees, co-member denied) in rls-excluded-deepened, plus the decide_approval RPC attack (non-owner tenant B denied with the same error as for a missing id; the Owner check runs BEFORE the row lock, and the Owner revoke of an approved row shares it)",
  legal_reauth_event:
    "single-use email-code challenge (mig 184, #12011): RLS ENABLED with ZERO policies and ALL privileges revoked from anon/authenticated/service_role (access only through SECURITY DEFINER RPCs) -> every direct authenticated read or write is denied by grant, so a co-member positive control is schema-impossible; the denial for every api role is asserted in legal-acceptance.tenant-isolation.test.ts and supabase/verify/184_legal_acceptance.sql",
  git_data_erasure_pending:
    "git-data erasure ledger (mig 182, #8211 PR-B1): carries workspace_id (no FK) but RLS is ENABLED with ZERO policies and ALL privileges revoked from anon/authenticated/service_role (access only through service_role-only SECURITY DEFINER RPCs) -> every direct authenticated read or write is denied by grant, so a co-member positive control is schema-impossible; fuzzed in git-data-erasure-pending.integration.test.ts (anon/authenticated/service_role denied 42501 on the tables and on every RPC, with a service_role RPC positive control).",
  workspace_tree_erasure_requests:
    "workspace-tree erasure request ledger (mig 195, #13364): carries workspace_id (no FK) but RLS is ENABLED with ZERO policies and ALL privileges revoked from anon/authenticated/service_role (access only through service_role-only SECURITY DEFINER RPCs) -> every direct authenticated read or write is denied by grant, so a co-member positive control is schema-impossible; fuzzed in workspace-tree-erasure-ledger.integration.test.ts (anon/authenticated/service_role denied 42501 on the tables and on every RPC, with a service_role RPC positive control).",
  workspace_tree_erasure_done:
    "per-host workspace-tree erasure confirmation (mig 195, #13364): carries workspace_id (no FK), RLS ENABLED with ZERO policies and ALL privileges revoked from anon/authenticated/service_role -> every direct read or write is denied by grant; fuzzed in workspace-tree-erasure-ledger.integration.test.ts.",
  workspace_member_actions:
    "member-action audit; authenticated has NO table grant at all (SELECT+INSERT both revoked) → direct base-table access is grant-blocked for every tenant; cross-tenant read is fuzzed via the list_workspace_member_actions RPC attack (AC8)",
  action_sends:
    "WORM outbound-send audit, user-keyed (user_id=auth.uid()) with a REAL INSERT WITH CHECK and BEFORE UPDATE/DELETE WORM triggers → now fuzzed with a faithful cross-tenant INSERT-forge (→42501) + SELECT-USING isolation in rls-excluded-deepened",
  credential_broker_b1_workspaces:
    "internal-test B-1 workspace & repo allowlist (mig 202, #11637 PR-3c, PA-43): carries workspace_id FK, RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (access only through service_role-only SECURITY DEFINER RPCs) → every direct read or write is denied by grant (42501), so a co-member positive control is schema-impossible; fuzzed in credential-broker-b1-b11.integration.test.ts",
  credential_broker_b11_notices:
    "internal-test B-11 prior-information notice record store (mig 202, #11637 PR-3c, PA-43): carries (user_id, workspace_id) FKs, RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated (service_role holds SELECT ONLY for Art. 15 DSAR export; writes are RPC-only) → every anon/authenticated read or write is denied by grant (42501), so a co-member positive control is schema-impossible; fuzzed in credential-broker-b1-b11.integration.test.ts",
  api_key_versions:
    "hosted-OpenCode sole BYOK credential version store (mig 207, #14404 Stage-2 PR C, T44): RLS ENABLED with ZERO policies and ALL table privileges revoked from PUBLIC/anon/authenticated/service_role (service_role holds column-level SELECT ONLY on 20 non-ciphertext metadata columns for Art. 15 DSAR export; all writes/reads are service_role RPC-only) → every anon/authenticated read or write is denied by grant (42501)",
  api_key_leases:
    "hosted-OpenCode ephemeral broker leases (mig 207, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  api_key_lifecycle_events:
    "hosted-OpenCode WORM credential lifecycle audit log (mig 207, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_residency_policies:
    "hosted-OpenCode authoritative residency policy (mig 208, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_residency_events:
    "hosted-OpenCode WORM residency audit log (mig 208, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  customer_authorization_grants:
    "hosted-OpenCode W42 customer authorization grants (mig 209, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  customer_authorization_events:
    "hosted-OpenCode W42 WORM hash-chained authorization events (mig 209, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  customer_authorization_receipts:
    "hosted-OpenCode W42 WORM authorization receipts (mig 209, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_budget_policies:
    "hosted-OpenCode authoritative micro-USD budget policy (mig 211, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_cap_reservations:
    "hosted-OpenCode request-cap reservation ledger (mig 211, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_cap_events:
    "hosted-OpenCode WORM cap transition log (mig 211, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_usage_events:
    "hosted-OpenCode sole WORM financial usage store (mig 211, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_offboarding_states:
    "hosted-OpenCode W38 offboarding state machine & legal-hold store (mig 212, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
  opencode_offboarding_events:
    "hosted-OpenCode W38 WORM offboarding audit log (mig 212, #14404): RLS ENABLED with ZERO policies and ALL privileges revoked from PUBLIC/anon/authenticated/service_role (service_role RPC-only) → every direct read or write is denied by grant (42501)",
};

/**
 * USER-ISOLATION dimension (AC3) — purely user-keyed tables (`user_id/founder_id =
 * auth.uid()`) attacked by a CO-MEMBER (userC) of wsA, not the base matrix's
 * non-member userB (whom a workspace-only policy denies even when the user_id clause
 * is missing → the within-workspace user leak stays invisible). The catalog's
 * userIsolationTables() enumerates the set (disjoint from AC1/AC1b by SQL
 * construction); this registry supplies the faithful A-owned seed + attack. Each
 * enumerated table must be a target here OR in USER_EXCLUDED (AC3 coverage gate).
 */
export const USER_ISOLATION_TARGETS: Target[] = [
  {
    // ALL PERMISSIVE (auth.uid() = user_id), no WITH CHECK → the qual governs INSERT
    // too: a co-member forging an A-owned key is rejected by WITH CHECK (42501).
    table: "api_keys",
    updateCol: "encrypted_key",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into api_keys (user_id, encrypted_key, iv, auth_tag)
        values (${c.userA}, 'enc', 'iv', 'tag') returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into api_keys (user_id, encrypted_key, iv, auth_tag) values (${c.userA}, 'enc', 'iv', 'tag')`,
  },
  {
    // SELECT-only PERMISSIVE (auth.uid() = user_id); no INSERT/UPDATE/DELETE policy
    // (writes are service-role via set_current_organization_id). The load-bearing
    // proof is SELECT-USING (owner sees, co-member sees 0); forge omitted (a
    // co-member INSERT is default-denied by grant/policy absence, not user-isolation
    // WITH CHECK — a vacuous denial). UPDATE/DELETE 0-rows are likewise vacuous.
    table: "user_session_state",
    updateCol: "current_workspace_id",
    seed: async (b, c) => {
      await b`insert into user_session_state (user_id, current_workspace_id) values (${c.userA}, ${c.wsA})
        on conflict (user_id) do update set current_workspace_id = ${c.wsA}`;
      return { where: "user_id = $1", params: [c.userA] };
    },
  },
];

/**
 * User-keyed RLS tables that userIsolationTables() enumerates but are NOT full AC3
 * targets, each with a rationale (AC3 coverage gate; same discipline as
 * EXCLUDED_ISOLATION). A co-member base-table attack is deferred; the gate keeps the
 * gap TRACKED — a new user-keyed table reds AC3 until it is a target or listed here.
 * (`tc_acceptances` is NOT enumerated — RLS-enabled with zero policies — but is
 * documented here for the reader; the AC3 gate does not require excluded ⊆ catalog.)
 */
export const USER_EXCLUDED: Record<string, string> = {
  tc_acceptances:
    "RLS ENABLED with ZERO policies (service-role-only via accept_terms/anonymise RPCs, mig 044) → owner userA reads 0 rows too, so an owner positive control is schema-impossible AND userIsolationTables (reads pg_policies) never enumerates it — documented, not a gate target",
  legal_acceptance:
    "founder legal acceptance record (mig 184, #12011, ADR-319): user-keyed (founder_id = auth.uid(), no workspace_id), founder-gated SELECT plus a RESTRICTIVE jti-deny policy, no INSERT/UPDATE/DELETE policy and no write grant for any api role (the only write is record_legal_acceptance under a write-once trigger) -> base-table co-member target deferred; isolation (owner sees, another founder denied, runtime audience denied) is fuzzed in legal-acceptance.tenant-isolation.test.ts and writes through the RPC attacks in rpc-cases",
  beta_contacts:
    "beta-CRM contact (mig 126), SELECT user_id=auth.uid(); writes go through the crm_* SECURITY DEFINER RPCs already fuzzed at AC8 (crm_contact_set_stage/crm_note_append/crm_get_contact_detail) — base-table co-member SELECT target deferred",
  beta_contact_stage_transitions:
    "beta-CRM stage-transition audit (mig 126), SELECT user_id=auth.uid(); append-only via crm_contact_set_stage (AC8) — base-table co-member target deferred",
  beta_contact_access_log:
    "beta-CRM Art.5(2) access log (mig 127), SELECT user_id=auth.uid(); written by crm_get_contact_detail (AC8) — base-table co-member target deferred",
  interview_notes:
    "founder interview notes, SELECT user_id=auth.uid(); user-scoped, no cross-tenant param surface — base-table co-member target deferred",
  byok_delegation_acceptances:
    "byok-delegation consent audit, SELECT user_id=auth.uid() + self INSERT; the delegation lifecycle is fuzzed via the byok_delegations base target + grant/revoke/withdraw RPCs (AC8) — base-table co-member target deferred",
  byok_delegation_withdrawals:
    "byok-delegation withdrawal audit, SELECT user_id=auth.uid() + self INSERT; withdrawal path fuzzed via withdraw_byok_delegation_consent (AC8) — base-table co-member target deferred",
  team_names:
    "user-owned team-name reservations, ALL auth.uid()=user_id; user-scoped namespace, no cross-tenant param — base-table co-member target deferred",
  template_authorizations:
    "template authorizations, SELECT founder_id=auth.uid(); the authorize_template write path is fuzzed as an ATTACK case (Phase 7, AC8) — base-table co-member SELECT target deferred",
};

const idLocate = (id: string): Locate => ({ where: "id = $1", params: [id] });

export const ISOLATION_TARGETS: Target[] = [
  // ---- onboarding-created tenant-root rows (no seed insert; forge is default-deny) ----
  {
    table: "workspaces",
    updateCol: "name",
    seed: async (_b, c) => ({ where: "id = $1", params: [c.wsA] }),
    // forge omitted: workspaces has bootstrap triggers that fire before RLS.
  },
  {
    table: "workspace_members",
    updateCol: "role",
    seed: async (_b, c) => ({ where: "workspace_id = $1 and user_id = $2", params: [c.wsA, c.userA] }),
    forge: (h, c) =>
      h`insert into workspace_members (workspace_id, user_id, role) values (${c.wsA}, ${c.userB}, 'member')`,
  },
  {
    table: "organizations",
    updateCol: "name",
    seed: async (_b, c) => ({ where: "id = $1", params: [c.orgA] }),
    // forge omitted: organizations rows are created by the onboarding path only.
  },

  // ---- agent-engine records (mig 138; mutations are RPC-only) ----
  {
    table: "workspace_engine_settings",
    updateCol: "default_engine_id",
    seed: async (b, c) => {
      await b`insert into workspace_engine_settings (workspace_id, default_engine_id, default_auth_mode, updated_by)
        values (${c.wsA}, 'claude-code', 'managed', ${c.userA})`;
      return { where: "workspace_id = $1", params: [c.wsA] };
    },
    // No faithful INSERT-forge: workspace_id is the primary key, and the one A
    // workspace already has the row. set_workspace_default_engine is fuzzed via RPC.
  },
  {
    table: "agent_engine_runs",
    updateCol: "status",
    seed: async (_b, c) => idLocate(c.engineRunA),
    forge: (h, c) =>
      h`insert into agent_engine_runs (
        workspace_id, execution_kind, conversation_id, engine_id, auth_mode,
        adapter_version, status, created_by
      ) values (
        ${c.wsA}, 'conversation', ${c.convA2}, 'claude-code', 'managed',
        'rls-fuzz-forge', 'queued', ${c.userA}
      )`,
  },
  {
    table: "agent_engine_events",
    updateCol: "payload",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into agent_engine_events (run_id, event_id, sequence, payload)
        values (${c.engineRunA}, 'engine-event-1', 1, '{"type":"lifecycle","source_type":"text"}'::jsonb)
        returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into agent_engine_events (run_id, event_id, sequence, payload)
        values (${c.engineRunA}, 'engine-event-2', 2, '{"type":"lifecycle","source_type":"text"}'::jsonb)`,
  },

  // ---- workspace-keyed rows (is_workspace_member(workspace_id, uid)) ----
  {
    table: "workspace_activity",
    updateCol: "workspace_id",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into workspace_activity (workspace_id, event_type) values (${c.wsA}, 'rls-fuzz-seed') returning id`;
      return idLocate(id);
    },
    forge: (h, c) => h`insert into workspace_activity (workspace_id, event_type) values (${c.wsA}, 'rls-fuzz-forge')`,
  },
  {
    table: "messages",
    // Migration 181 narrows authenticated UPDATE to (status, draft_preview) behind messages_owner_draft_update, which
    // only reaches an author's DRAFT rows. The attack therefore self-assigns draft_preview of a draft card A authored:
    // A can update it (positive control) and a denial for B/C comes from the policy, not from a column privilege.
    updateCol: "draft_preview",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into messages
        (workspace_id, template_id, user_id, status, source, owning_domain, draft_preview, tier)
        values (${c.wsA}, 'work', ${c.userA}, 'draft', 'rls-fuzz', 'engineering', 'rls-fuzz-seed', 'external_low_stakes')
        returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into messages (workspace_id, template_id, conversation_id, role, content)
        values (${c.wsA}, 'work', ${c.convA}, 'user', 'rls-fuzz-forge')`,
  },
  {
    table: "push_subscriptions",
    updateCol: "endpoint",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into push_subscriptions (user_id, workspace_id, endpoint, p256dh, auth)
        values (${c.userA}, ${c.wsA}, ${`https://push.test/${randomUUID()}`}, 'p', 'au') returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into push_subscriptions (user_id, workspace_id, endpoint, p256dh, auth)
        values (${c.userA}, ${c.wsA}, ${`https://push.test/${randomUUID()}`}, 'p', 'au')`,
  },
  {
    table: "scope_grants",
    updateCol: "tier",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into scope_grants (founder_id, workspace_id, action_class, tier)
        values (${c.userA}, ${c.wsA}, ${`general.${randomUUID().slice(0, 8)}`}, 'auto') returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into scope_grants (founder_id, workspace_id, action_class, tier)
        values (${c.userA}, ${c.wsA}, ${`general.${randomUUID().slice(0, 8)}`}, 'auto')`,
  },
  {
    table: "user_concurrency_slots",
    updateCol: "workspace_id",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into user_concurrency_slots (user_id, workspace_id, conversation_id)
        values (${c.userA}, ${c.wsA}, ${c.convA}) returning id`;
      return idLocate(id);
    },
    // forge uses convA2 so the (user_id, conversation_id) unique tuple doesn't collide with the seed.
    forge: (h, c) =>
      h`insert into user_concurrency_slots (user_id, workspace_id, conversation_id)
        values (${c.userA}, ${c.wsA}, ${c.convA2})`,
  },
  {
    table: "worktree_write_lease",
    updateCol: "host_id",
    seed: async (b, c) => {
      const wt = `wt-${randomUUID()}`;
      await b`insert into worktree_write_lease (workspace_id, worktree_id, host_id) values (${c.wsA}, ${wt}, 'h')`;
      return { where: "workspace_id = $1 and worktree_id = $2", params: [c.wsA, wt] };
    },
    forge: (h, c) =>
      h`insert into worktree_write_lease (workspace_id, worktree_id, host_id) values (${c.wsA}, ${`wt-${randomUUID()}`}, 'h')`,
  },
  {
    table: "workspace_member_attestations",
    updateCol: "workspace_id",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into workspace_member_attestations (workspace_id, inviter_user_id, invitee_user_id)
        values (${c.wsA}, ${c.userA}, ${c.userA}) returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into workspace_member_attestations (workspace_id, inviter_user_id, invitee_user_id)
        values (${c.wsA}, ${c.userA}, ${c.userA})`,
  },
  {
    table: "workspace_member_removals",
    updateCol: "workspace_id",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into workspace_member_removals (workspace_id, removed_user_id, removed_by_user_id)
        values (${c.wsA}, ${c.userA}, ${c.userA}) returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into workspace_member_removals (workspace_id, removed_user_id, removed_by_user_id)
        values (${c.wsA}, ${c.userA}, ${c.userA})`,
  },
  {
    table: "workspace_invitations",
    updateCol: "role",
    selectAuthBlocked: true, // SELECT policy subqueries auth.users (mig 075) → 42501 for all authenticated
    seed: async (b, c) => {
      const [{ id }] = await b`insert into workspace_invitations (workspace_id, token_hash, role, expires_at, inviter_user_id)
        values (${c.wsA}, ${`h-${randomUUID()}`}, 'member', now() + interval '1 day', ${c.userA}) returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into workspace_invitations (workspace_id, token_hash, role, expires_at, inviter_user_id)
        values (${c.wsA}, ${`h-${randomUUID()}`}, 'member', now() + interval '1 day', ${c.userA})`,
  },
  {
    table: "audit_byok_use",
    updateCol: "workspace_id",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into audit_byok_use (invocation_id, agent_role, token_count, unit_cost_cents, workspace_id, founder_id)
        values (${randomUUID()}, 'r', 1, 1, ${c.wsA}, ${c.userA}) returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into audit_byok_use (invocation_id, agent_role, token_count, unit_cost_cents, workspace_id, founder_id)
        values (${randomUUID()}, 'r', 1, 1, ${c.wsA}, ${c.userA})`,
  },
  {
    table: "audit_github_token_use",
    updateCol: "workspace_id",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into audit_github_token_use (installation_id, endpoint, workspace_id, founder_id)
        values (1, ${`/x/${randomUUID().slice(0, 8)}`}, ${c.wsA}, ${c.userA}) returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into audit_github_token_use (installation_id, endpoint, workspace_id, founder_id)
        values (1, ${`/x/${randomUUID().slice(0, 8)}`}, ${c.wsA}, ${c.userA})`,
  },
  {
    table: "byok_delegations",
    updateCol: "workspace_id",
    // grantee must be a member of wsA (byok_delegations_check_same_workspace trigger); userC is seeded as co-member.
    seed: async (b, c) => {
      const [{ id }] = await b`insert into byok_delegations (grantor_user_id, grantee_user_id, workspace_id, created_by_user_id, daily_usd_cap_cents, hourly_usd_cap_cents)
        values (${c.userA}, ${c.userC}, ${c.wsA}, ${c.userA}, 1000, 100) returning id`;
      return idLocate(id);
    },
    // forge omitted: the same-workspace/cap CHECK + membership trigger fire before RLS WITH CHECK.
  },

  // ---- user-keyed rows (user_id = auth.uid(); workspace visibility overlaid) ----
  {
    table: "conversations",
    updateCol: "workspace_id",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into conversations (id, user_id, workspace_id, status, visibility)
        values (${randomUUID()}, ${c.userA}, ${c.wsA}, 'active', 'workspace') returning id`;
      return idLocate(id);
    },
    // forge forges A's ownership (user_id = userA) — violates the with_check user_id = auth.uid() for tenant-B.
    forge: (h, c) =>
      h`insert into conversations (id, user_id, workspace_id, status, visibility)
        values (${randomUUID()}, ${c.userA}, ${c.wsA}, 'active', 'workspace')`,
  },
  {
    table: "kb_files",
    updateCol: "file_path",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into kb_files (workspace_id, user_id, file_path, filename, visibility)
        values (${c.wsA}, ${c.userA}, ${`/a/${randomUUID()}`}, 'a', 'workspace') returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into kb_files (workspace_id, user_id, file_path, filename, visibility)
        values (${c.wsA}, ${c.userA}, ${`/a/${randomUUID()}`}, 'a', 'workspace')`,
  },
  {
    table: "kb_share_links",
    updateCol: "document_path",
    seed: async (b, c) => {
      const [{ id }] = await b`insert into kb_share_links (user_id, workspace_id, token, document_path, content_sha256)
        values (${c.userA}, ${c.wsA}, ${`tok-${randomUUID()}`}, ${`/a/${randomUUID()}`}, ${"a".repeat(64)}) returning id`;
      return idLocate(id);
    },
    forge: (h, c) =>
      h`insert into kb_share_links (user_id, workspace_id, token, document_path, content_sha256)
        values (${c.userA}, ${c.wsA}, ${`tok-${randomUUID()}`}, ${`/a/${randomUUID()}`}, ${"a".repeat(64)})`,
  },
];
