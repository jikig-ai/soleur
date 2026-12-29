// DSAR table allowlist + exclusions — Phase 5 of
// feat-dsar-art15-export-endpoint (issue #3637, plan rev-2).
//
// AC28 + S6: every public table with a column referencing
// auth.users (or public.users which cascades from auth.users) MUST be
// covered by a direct or job-snapshot export, or in
// `DSAR_TABLE_EXCLUSIONS` with a documented reason. The
// file-parse lint `dsar-allowlist-completeness.test.ts` enforces this
// at CI time so a future migration adding a new user-FK table cannot
// silently widen Art. 15 completeness drift.
//
// FR8 + R10: the four legal documents (privacy-policy §4.7, GDPR
// policy §6.1.b, DPD §2.3 + §5.3, compliance-posture) MUST stay in
// sync with this allowlist. The cross-document CI gate
// (.github/workflows/legal-doc-cross-document-gate.yml — Phase 11)
// blocks merges that touch dsar-export.ts without touching all four
// legal docs.

export type DsarArticle = "15" | "15+20";

export interface DsarTableSpec {
  /**
   * The column on the table whose value equals the data subject's
   * `auth.users.id`. For `users`, this is `id` (self-reference). For
   * `audit_byok_use`, the owner column is named `founder_id`. For
   * `messages` and `message_attachments` there is NO direct owner
   * column — the worker joins via `joinVia`.
   */
  ownerField: string;
  /**
   * Additional columns that also identify the data subject (OR-
   * semantics — a row is "owned" by the user when ANY listed column
   * equals their id). Used by audit-class tables whose rows have
   * multiple actor positions (e.g. `workspace_member_actions` has
   * actor_user_id OR target_user_id). The worker reads each column
   * via a separate `.eq()` chain and merges/dedupes by row id; the
   * per-row-where lint accepts `.eq("<col>", ...)` on either the
   * canonical `ownerField` or any column listed here.
   */
  additionalOwnerFields?: string[];
  /**
   * GDPR article(s) under which the rows are exported. `15` is the
   * right-of-access baseline; `15+20` adds portability (machine-
   * readable + reusable) which applies to data the subject themselves
   * provided. Audit rows are 15-only (not user-provided).
   */
  article: DsarArticle;
  /**
   * For tables with no direct user_id column, the join chain that
   * reaches `auth.users.id`. The worker handles each `joinVia` table
   * by constructing a nested query through the parent table.
   */
  joinVia?: {
    parentTable: string;
    parentJoinColumn: string; // FK column on the child pointing at parent.id
  };
}

export const CODEX_NOTICE_SNAPSHOT_TABLE = "codex_history_transfer_notice_issuances";

export const DSAR_JOB_SNAPSHOT_ALLOWLIST: Readonly<Record<typeof CODEX_NOTICE_SNAPSHOT_TABLE, DsarTableSpec>> = {
  [CODEX_NOTICE_SNAPSHOT_TABLE]: { ownerField: "member_user_id", article: "15" },
};

export const DSAR_TABLE_ALLOWLIST: Readonly<Record<string, DsarTableSpec>> = {
  // Account profile (Art. 15: identification data).
  users: { ownerField: "id", article: "15" },

  // Engine workspace defaults and immutable run records (migration 138).
  workspace_engine_settings: { ownerField: "updated_by", article: "15" },
  agent_engine_runs: { ownerField: "created_by", article: "15+20" },
  agent_engine_events: {
    ownerField: "run_id",
    article: "15",
    joinVia: { parentTable: "agent_engine_runs", parentJoinColumn: "run_id" },
  },
  // Per-turn execution status is controller-generated Art. 15 data. Export
  // only rows attached to the subject's owned engine runs; omit retry keys
  // and native recovery checkpoint contents from the member-facing bundle.
  agent_engine_attempts: {
    ownerField: "run_id",
    article: "15",
    joinVia: { parentTable: "agent_engine_runs", parentJoinColumn: "run_id" },
  },
  agent_engine_recovery_checkpoints: {
    ownerField: "run_id",
    article: "15",
    joinVia: { parentTable: "agent_engine_runs", parentJoinColumn: "run_id" },
  },
  // The member explicitly provides this service instruction. Include its raw
  // activity record in access and portability exports, scoped to that member.
  codex_history_transfer_acknowledgments: { ownerField: "member_user_id", article: "15+20" },

  // BYOK encrypted credentials (Art. 15: encrypted ciphertext returned
  // base64-encoded; the user provided the underlying key, hence 15+20).
  api_keys: { ownerField: "user_id", article: "15+20" },

  // Conversations the user initiated (Art. 15+20: user-provided).
  conversations: { ownerField: "user_id", article: "15+20" },

  // Per-conversation messages — joined via conversation_id.
  messages: {
    ownerField: "user_id",
    article: "15+20",
    joinVia: {
      parentTable: "conversations",
      parentJoinColumn: "conversation_id",
    },
  },

  // Per-message attachments — joined via message_id -> messages ->
  // conversations.user_id. The worker materialises the nested join
  // server-side via service-role + assertReadScope on the resolved
  // conversation owner.
  message_attachments: {
    ownerField: "user_id",
    article: "15+20",
    joinVia: {
      parentTable: "messages",
      parentJoinColumn: "message_id",
    },
  },

  // Knowledge-base share links the user created (Art. 15+20).
  kb_share_links: { ownerField: "user_id", article: "15+20" },

  // Team/agent display names the user customised (Art. 15+20).
  team_names: { ownerField: "user_id", article: "15+20" },

  // BYOK usage audit — Art. 15 (controller-collected, not user-
  // provided). Note non-standard owner column name.
  audit_byok_use: { ownerField: "founder_id", article: "15" },

  // T&C consent ledger (migration 044, feat-oauth-tc-consent-3205).
  // Art. 15: the user has the right to know which T&C versions they
  // accepted (with timestamp + document fingerprint). The row is the
  // user's own consent record — they provided it (by clicking
  // accept), so 15+20 also applies. The WORM trigger + Art. 17
  // anonymise RPC handle erasure separately.
  tc_acceptances: { ownerField: "user_id", article: "15+20" },

  // Per-action-class scope grants (migration 048, PR-G #3947).
  // Art. 15+20: the user explicitly authorised each action class at a
  // chosen tier (`auto` / `draft_one_click` / `approve_every_time`).
  // The grant ledger is the user-provided consent record under Art. 7
  // — they have the right to export the timestamped chain. The WORM
  // trigger + anonymise_scope_grants RPC handle erasure separately.
  scope_grants: { ownerField: "founder_id", article: "15+20" },

  // BYOK delegations ledger (migration 064, PR-A #4232).
  // Art. 15+20: the grantor explicitly authorised a workspace member
  // (the grantee) to fund their BYOK runs under a per-day/per-month
  // cap. The row is the grantor's consent record under Art. 7; the
  // grantee also has access because they are the data subject on the
  // other side of the funding contract. additionalOwnerFields handles
  // the OR-semantics (grantor OR grantee OR created_by OR revoked_by
  // OR cap_updated_by). The WORM trigger + art_17_anonymise RPC
  // handle erasure separately.
  byok_delegations: {
    ownerField: "grantor_user_id",
    additionalOwnerFields: [
      "grantee_user_id",
      "created_by_user_id",
      "revoked_by_user_id",
      "cap_updated_by_user_id",
    ],
    article: "15+20",
  },

  // Delegation Consent Side Letter acceptance ledger (migration 074,
  // BYOK Delegations PR-B #4232). Art. 15+20: the grantee's own consent
  // record — they accepted the Side Letter. Single ownerField since
  // only the grantee (user_id) is a data subject on this table.
  // The WORM trigger + anonymise_byok_delegation_acceptances RPC handle
  // erasure separately (Art. 17 cascade in account-delete.ts step 5.11).
  byok_delegation_acceptances: { ownerField: "user_id", article: "15+20" },

  // Delegation consent-withdrawal ledger (migration 084, #4625). Art.
  // 15+20: the grantee's own Art. 7(3) consent-withdrawal record — they
  // created it by withdrawing. Single ownerField (only the grantee/user_id
  // is a data subject on this table). The WORM trigger +
  // anonymise_byok_delegation_withdrawals RPC handle erasure separately
  // (Art. 17 cascade in account-delete.ts step 5.12). user_id NULLABLE so
  // the anonymise-to-NULL path leaves no collision under the no-UNIQUE
  // design.
  byok_delegation_withdrawals: { ownerField: "user_id", article: "15+20" },

  // GitHub App installation-token use audit (migration 052, PR-H #3244).
  // Art. 15: controller-collected, not user-provided. RLS owner-select
  // already exposes these rows to the founder via the dashboard; the
  // DSAR bundle exports them under the same Art. 15 framing as
  // audit_byok_use (note non-standard owner column name).
  audit_github_token_use: { ownerField: "founder_id", article: "15" },

  // Per-send action signature ledger (migration 051, PR-H #4077).
  // Art. 15: the user has the right to know which sends the platform
  // recorded under their authorization. Body and recipient are stored
  // as SHA-256 hashes only (raw values never persisted), but the user
  // still has access to: which action_class was invoked, which tier
  // was active at the click (`tier_at_send`), when (`clicked_at`),
  // whether the typed-confirm gate was satisfied (`confirmed_typed`),
  // the cryptographic signature (`approval_signature_sha256`), and
  // which grant was active (`grant_id`). Marked 15-only because the
  // founder did not "provide" the signature row — it is platform-
  // generated evidence of their click, analogous to an audit row.
  // The WORM trigger + anonymise_action_sends RPC handle erasure
  // separately (Art. 17 cascade in server/account-delete.ts).
  action_sends: { ownerField: "user_id", article: "15" },

  // Outbound cold-email WORM audit (migration 104, #5325). Art. 15: the
  // founder can access which cold sends the platform recorded on their
  // behalf — the keyed recipient hash, the approved/per-send body hashes,
  // the Resend id, and when. Body and recipient are stored as hashes only
  // (raw values never persisted), so there is no portable user-provided
  // content; 15-only, analogous to action_sends (platform-generated audit
  // evidence of the founder's gated approval). Erasure handled separately by
  // anonymise_outbound_sends (Art. 17 cascade in server/account-delete.ts).
  outbound_sends: { ownerField: "owner_id", article: "15" },

  // Per-founder permanent email suppression set (migration 104, #5325).
  // Art. 15: the founder can access which recipients they have suppressed
  // (keyed hash + reason + added_at). The recipient address is stored only
  // as an HMAC pseudonym (never plaintext); the set is a derived control
  // list, not portable user-provided content → 15-only. Monotonic (no
  // un-suppress); erasure via anonymise_email_suppression (Art. 17 cascade).
  email_suppression: { ownerField: "owner_id", article: "15" },

  // Per-template authorization ledger (migration 053, PR-I #4078).
  // Art. 15+20: the founder explicitly authorised each template via the
  // first-send-IS-authorization pattern — the Send click on a labeled
  // draft_one_click button IS the Art. 7(3) "specific" + "informed"
  // consent act. The ledger captures (template_hash, action_class,
  // authorized_at, expires_at, soft_reconfirm_at, max_sends, revoked_at,
  // revocation_reason, grant_id). Pure-template-hash + bounds are user-
  // generated context (15+20 portability applies). Founder-readable
  // via /dashboard/settings/scope-grants. WORM trigger + anonymise_
  // template_authorizations RPC handle erasure separately (Art. 17
  // cascade in account-delete.ts between anonymise_action_sends and
  // anonymise_scope_grants).
  template_authorizations: { ownerField: "founder_id", article: "15+20" },

  // feat-team-workspace-multi-user (migration 053) — organizations the
  // user owns. ownerField = owner_user_id (direct). Art. 15 only:
  // backfill-shaped solo organizations have name=NULL; the user did not
  // "provide" the row, the trigger created it on signup. Post-flag-flip
  // orgs created by an explicit invite-flow may carry user-provided name
  // — they remain Art. 15 (the entity-of-record) rather than Art. 20
  // because the value identifies the corporate context, not the user.
  organizations: { ownerField: "owner_user_id", article: "15" },

  // feat-team-workspace-multi-user (migration 053) — workspaces the user
  // is a member of. No direct user_id column — joined via
  // workspace_members.workspace_id. Art. 15: workspace metadata (name)
  // identifies the shared context but is not user-provided content.
  workspaces: {
    ownerField: "user_id",
    article: "15",
    joinVia: {
      parentTable: "workspace_members",
      parentJoinColumn: "id", // workspaces.id matches workspace_members.workspace_id
    },
  },

  // feat-team-workspace-multi-user (migration 053) — every workspace
  // membership row the user holds. ownerField = user_id (direct). Art.
  // 15+20: by accepting an invite (or owning the workspace at signup)
  // the user provided the membership relation; they retain portability.
  workspace_members: { ownerField: "user_id", article: "15+20" },

  // feat-team-workspace-multi-user (migration 058) — invite consent
  // attestations the user accepted. ownerField = invitee_user_id (the
  // primary owner column tracked here for allowlist-completeness lint).
  // The export pipeline at dsar-export.ts uses a `.or()` filter on BOTH
  // invitee_user_id AND inviter_user_id so a departed member's INVITER-
  // side rows are recovered too (Kieran P1-1 / #4230). assertReadScope
  // there is two-arm-aware (validates EITHER column matches). Art. 15:
  // WORM consent record, analogous to tc_acceptances. The Art. 17
  // anonymise RPC handles erasure separately.
  workspace_member_attestations: {
    ownerField: "invitee_user_id",
    article: "15",
  },

  // feat-workspace-invite-acceptance (migration 075, #4519) — pending
  // and resolved workspace invitations. ownerField = invitee_user_id
  // (primary); export pipeline also returns inviter-side rows via
  // inviter_user_id. Art. 15+20: the invitee email was provided by the
  // inviter, but the invitation record is a data-subject-linkable artifact.
  workspace_invitations: {
    ownerField: "invitee_user_id",
    additionalOwnerFields: ["inviter_user_id"],
    article: "15+20",
  },

  // feat-dsar-departed-member-coverage (migration 062, #4230) — WORM
  // ledger of workspace-member removal events. ownerField =
  // removed_user_id; rows describe (workspace_id, removed_user_id,
  // removed_by_user_id, removed_at). The actor (removed_by_user_id) is
  // co-member audit metadata — when the actor files their own DSAR they
  // see the removals they performed via the
  // anonymise_workspace_member_removals Art. 17 cascade NULLing both
  // PII columns. Art. 15 only: the user did not "provide" this row, the
  // remove_workspace_member RPC wrote it on the actor's click.
  // 36-month retention deviates from 24-mo PA-PII envelope; rationale
  // in ADR-039.
  workspace_member_removals: {
    ownerField: "removed_user_id",
    article: "15",
  },

  // feat-workspace-member-actions-audit (migration 063, #4231) — append-
  // only audit log of workspace membership mutations. The user can be
  // either the actor (an owner who added/removed/role-changed someone)
  // or the target (the affected member). OR-semantics via
  // `additionalOwnerFields`: each column gets its own .eq() read chain
  // in dsar-export.ts; results are merged and deduped by id. Art. 15
  // only — audit rows are controller-generated evidence, not user-
  // provided content. WORM trigger + anonymise_workspace_member_actions
  // RPC handle Art. 17 cascade separately (account-delete.ts step 3.93).
  // PA-20 of the Article 30 register.
  workspace_member_actions: {
    ownerField: "actor_user_id",
    additionalOwnerFields: ["target_user_id"],
    article: "15",
  },

  // feat-operator-inbox-delegation (migration 102) — operator email-triage
  // ledger. ownerField = user_id (direct, nullable for Art. 17 anonymise).
  // Art. 15+20: the rows describe emails received in the operator's
  // delegated ops@ inbox — sender/subject/summary/message_id are
  // data-subject-linkable metadata held under legitimate interest
  // (Art. 6(1)(f); LIA per Phase 7). The body is never persisted
  // (structural parse-and-discard), so the export covers all stored
  // personal data for the class. WORM trigger +
  // anonymise_email_triage_items RPC handle Art. 17 erasure separately
  // (user_id FK is ON DELETE RESTRICT; anonymise runs before auth-delete).
  email_triage_items: { ownerField: "user_id", article: "15+20" },

  // feat-severity-ranked-inbox (migration 122) — operational-inbox notifications.
  // Art. 15 ACCESS (not 20 portability): the `title`/`source_ref` are
  // server-generated pointers, but the row's `created_at`/`read_at`/`acted_at`/
  // `archived_at` are the subject's notification-INTERACTION history (when they
  // were notified, when they acted) — controller-generated personal data held in
  // NO other allowlisted table (the referenced conversations/messages carry
  // message timestamps, not the notification's read/acted timestamps). Same Art.
  // 15 basis the sibling `email_triage_items` is allowlisted on. `ownerField =
  // user_id` naturally scopes the export to TARGETED rows and excludes
  // `user_id IS NULL` broadcasts (workspace-level, not personal to a subject).
  // Art. 17 erasure via user_id ON DELETE CASCADE (no anonymise RPC needed).
  inbox_item: { ownerField: "user_id", article: "15" },

  // feat-beta-conversation-capture (migration 126, #6165, ADR-102) — the
  // operator's private beta-tester/prospect CRM. beta_contacts holds the
  // contact head (name/company/role/source + pipeline fields) and interview_notes
  // holds verbatim dual-lens conversation notes — both are personal data the
  // owner curated about third parties, held under Art. 6(1)(f) legitimate
  // interest (LIA; PA-30). Art. 15+20: the owner PROVIDED this content, so it is
  // portable. Art. 17 erasure via user_id ON DELETE CASCADE (no anonymise RPC —
  // no statutory-retention class; ADR-102 §4). ownerField = user_id (direct).
  beta_contacts: { ownerField: "user_id", article: "15+20" },
  interview_notes: { ownerField: "user_id", article: "15+20" },

  // beta_contact_stage_transitions (migration 126) — append-only pipeline
  // velocity history. Art. 15 ACCESS only (not 20 portability): the row is
  // controller-GENERATED audit evidence of stage changes (from_stage/to_stage/
  // entered_at), not user-provided content — analogous to workspace_member_actions.
  // user_id is the direct owner column; Art. 17 via ON DELETE CASCADE.
  beta_contact_stage_transitions: { ownerField: "user_id", article: "15" },

  // beta_contact_access_log (migration 127, #6172, ADR-102 UI phase) —
  // append-only owner-read accountability log (Art. 5(2)): who read which
  // contact's PII, when. Art. 15 ACCESS only (not 20 portability): the row is
  // controller-GENERATED audit evidence (contact_id + accessed_at), not
  // user-provided content — same class as beta_contact_stage_transitions.
  // user_id is the direct owner column; Art. 17 via the composite-FK
  // (contact_id, user_id) ON DELETE CASCADE (swept with the contact).
  beta_contact_access_log: { ownerField: "user_id", article: "15" },

  // Credential broker PR-3c (#11637, migration 202, PA-43, AC-C1 / AC-L10) —
  // internal State-B Jikigai personnel list and per-(member, workspace) B-11
  // prior-information notice record store (Art. 6(1)(f) GDPR). Both tables
  // grant SELECT ONLY to service_role so the DSAR worker reads them cleanly
  // without breaking exports for non-personnel users (0 rows). Art. 15 ACCESS
  // only (controller-maintained eligibility and compliance notice records, not
  // Art. 20 user-provided portable content). Art. 17 erasure runs explicitly
  // via erase_credential_broker_b1_b11_user (account-delete.ts step 5.17) plus
  // ON DELETE CASCADE from public.users.
  credential_broker_b1_personnel: { ownerField: "user_id", article: "15" },
  credential_broker_b11_notices: { ownerField: "user_id", article: "15" },

  // Hosted OpenCode credential lifecycle (migration 207, #14404, CTO T44):
  // Sole OpenRouter credential version store (zero public.api_keys projection).
  // service_role holds column-level SELECT ONLY on the 20 non-ciphertext metadata
  // columns; encrypted_key, iv, and auth_tag are never selectable via PostgREST.
  // Art. 15 ACCESS only; Art. 17 anonymisation runs via
  // anonymise_opencode_credential_lifecycle (account-delete.ts) preserving ARCH-06 tombstones.
  api_key_versions: { ownerField: "credential_owner_user_id", article: "15" },
};

/**
 * Tables explicitly excluded from the DSAR bundle, each with a
 * documented reason that survives review and audits. AC28 + S6 require
 * a reason per excluded table — empty string is rejected by the lint.
 */
export const DSAR_TABLE_EXCLUSIONS: Readonly<Record<string, string>> = {
  // #6781. Send-marker for the statutory-deadline repin cron: one row per
  // (item_id, tick_key) recording that a notification was dispatched. It
  // carries NO user_id and no personal data — only a foreign key to
  // email_triage_items (itself exported under Art. 15) and a synthetic tick
  // label. The subject-identifying content lives entirely on the parent row,
  // so exporting this table would add a row-count and two opaque keys while
  // duplicating nothing the subject cannot already see.
  //
  // EXCLUSION, not allowlist: `joinVia` is not data-driven, so an allowlist
  // entry here would export nothing AND hard-fail
  // test/dsar-worker-per-row-where.test.ts.
  statutory_repin_send:
    "Dispatch marker with no user_id and no personal data; FKs to " +
    "email_triage_items, which is itself exported under Art. 15. Retention " +
    "is a 90-day sweep (purge_statutory_repin_send), not the Art. 17 " +
    "cascade — statutory parent rows are evidence and are never purged.",
  // #9545 PR1 (ADR-288). Workspace-keyed 15-minute aggregates of destination
  // host, allowed/denied, best-effort counts and timestamps: no user_id,
  // session, IP or path. Collection is off for every external workspace until an
  // operator enables it, so no external subject has rows yet; PR2 (#9545) lets
  // current members READ the aggregate through get_egress_audit_summary (no
  // table grant, no policy); this export decision is re-confirmed for PR2,
  // pending CLO.
  //
  // EXCLUSION for PR1, not a permanent ruling: for a solo workspace
  // (workspace id = user id) these rows are arguably Art. 15 data. Until
  // collection is enabled an explicit request is served by the guarded
  // runbook export (knowledge-base/engineering/operations/runbooks/
  // egress-audit-dsar.md) and Art. 17 by the erase RPCs (saga step 5.15).
  // Moving this table into DSAR_TABLE_ALLOWLIST is an unchecked
  // precondition of enabling collection for any external workspace
  // (runbooks/egress-audit-enable.md).
  workspace_egress_audit_rollup:
    "Workspace-keyed aggregate (no user_id, IP, session or path); collection " +
    "is off for external workspaces until enabled, so no external rows yet. Art. 15 is served by the DSAR runbook export " +
    "and Art. 17 by erase_egress_audit_rollup (saga step 5.15) until the " +
    "table moves to the allowlist before collection is enabled (ADR-288).",
  // DSAR meta — including would be recursive (a bundle containing
  // metadata about prior bundles' issuance). PII is in
  // dsar_export_audit_pii which is handled by the Art. 17 cascade,
  // not by the Art. 15 export.
  dsar_export_jobs:
    "DSAR meta about the export itself; including would be recursive. " +
    "Art. 17 cascade anonymises this row's PII separately.",
  dsar_export_audit_pii:
    "PII-segregated audit; subject to Art. 17 anonymisation cascade " +
    "(account-delete.ts), not Art. 15 export. The user-readable jobs " +
    "row in dsar_export_jobs already covers their own request history.",
  dsar_export_proofs:
    "Short-lived step-up proofs for DSAR admission. Proof IDs authorize redemption and are excluded from the archive.",
  dsar_notice_snapshots:
    "Request-bound preservation copies. The active claim reads only its own job's subject-scoped notice projection through the snapshot RPC.",

  // Operational state (no personal data) — covers the two entries immediately
  // below; denied_jti after them IS personal data, on a different ground.
  user_concurrency_slots:
    "Operational concurrency-slot bookkeeping. Transient runtime state, " +
    "not personal data. Cleared on session end.",
  push_subscriptions:
    "Web Push endpoint tokens — device-specific, transient, " +
    "auto-deleted on 410 Gone. Per spec FR8 not enumerated as Art. 15 " +
    "personal data. The user can revoke via browser permissions.",
  denied_jti:
    "Runtime-JWT revocation list (security telemetry). Excluded from the " +
    "bulk export — but NOT on the ground that the table holds no personal " +
    "data. The `reason` column is an operator-authored statement about an " +
    "identified account holder, recorded as a category at Article 30 " +
    "register PA-1 (c). The subject-facing read path is a dedicated RPC " +
    "rather than this export: my_revocation_status() returns denied_at " +
    "and reason for the caller's most recent revocation, withholding jti " +
    "as an enumeration-oracle mitigation. The jti itself is a random " +
    "per-token ID, not user-provided content, and is deliberately not " +
    "exported. KNOWN GAP: that RPC returns the latest revocation only, so " +
    "earlier reason values are not self-serve reachable; Article 15 " +
    "requests for full revocation history route manually to " +
    "legal@jikigai.com.",
  mint_rate_window:
    "Per-founder JWT-mint rate-limit counter (security telemetry). " +
    "Rolling 60/hour bucket; no user-provided content. Excluded on that " +
    "ground, not on an impersonality ground — the counter is keyed to the " +
    "account, and docs/legal/data-protection-disclosure.md says so.",
  runtime_mint_intent:
    "Runtime-JWT mint marker (Phase-4 hook discriminator, ADR-033 §0.7). " +
    "≤10-second lifetime row written by tenant.ts before generateLink " +
    "and atomically DELETEd by the Custom Access Token Hook. " +
    "Ephemeral by design — no row survives past the mint flow. ON DELETE " +
    "CASCADE from auth.users handles any edge-case orphan on user delete. " +
    "No user-provided content; user_id is the only column. NOTE (#7487): " +
    "this reason previously said that column is 'already in the DSAR's " +
    "auth.users export' -- there is no auth.users export in the bundle. " +
    "The ground is ephemerality (no row survives the mint flow), not " +
    "duplication, and not impersonality — the row is keyed to the account " +
    "while it exists; see docs/legal/data-protection-disclosure.md.",
  // feat-team-workspace-multi-user — `user_session_state` remains
  // excluded after Phase 7 promotion of organizations + workspaces +
  // workspace_members + workspace_member_attestations. The single row's
  // `current_organization_id` is injected into the minted token's claims by
  // migration 060's access-token hook, which READS it from this table. It is
  // not persisted on auth.users, and there is no auth.users export in the
  // bundle -- see #7487. No user-provided content; transient UX preference.
  // ON DELETE CASCADE from auth.users handles Art. 17.
  user_session_state:
    "Per-user UX preference (current_organization_id). NOTE (#7487): the " +
    "previous reason here claimed this value is 'already part of the " +
    "auth.users export'. There is NO auth.users export in the bundle, and " +
    "the value is not on the auth record either -- migration 060's access- " +
    "token hook reads it from THIS table and injects it into the claims of " +
    "the token being minted. Do not restate the old ground; it was lifted " +
    "into published legal text once already. No user-provided content. " +
    "ON DELETE CASCADE from auth.users handles Art. 17 erasure.",

  email_inbox_routes:
    "Inbound email routing configuration (migration 155, ADR-269, #9458): " +
    "recipient address -> (workspace_id, owner_user_id). User-linked " +
    "service configuration with no message or correspondent content; only " +
    "operator-workspace rows are honoured today (the resolver refuses any " +
    "other) and the table ships empty. REVISIT AND REMOVE THIS EXCLUSION " +
    "before any non-operator route is enabled (#9459): owner_user_id is a " +
    "user identifier and a per-user address could be derived from a " +
    "personal name. Art. 17 handled by the composite FK to " +
    "workspace_members ON DELETE CASCADE (a route never blocks account or " +
    "workspace deletion).",

  tenant_deploy_audit:
    "Multi-tenant deploy substrate orchestration-plane meta-audit log " +
    "(migration 043, ADR-030, plan #3723). v1 single-tenant scope " +
    "(Soleur-as-tenant-zero only): the controller and data subject for " +
    "any rows that exist are the same legal entity (Jikigai's operator). " +
    "Substrate is explicitly scope-outed for end-user disclosure at v1 " +
    "per compliance-posture.md Active Items row #3723 — the re-" +
    "evaluation trigger is first non-Soleur tenant onboarding, at which " +
    "point this row moves to DSAR_TABLE_ALLOWLIST (founder_id, Art. 15) " +
    "and Privacy Policy §4.7 + GDPR Policy §6.1.b + DPD §2.3 are " +
    "updated in lockstep via the legal-doc cross-document gate. Until " +
    "then, no non-Soleur founder data subject exists for whom Art. 15 " +
    "export of this table would be non-empty. Art. 17 anonymise is " +
    "handled separately via the `anonymise_tenant_deploy_audit` RPC " +
    "called BEFORE `auth.admin.deleteUser()` per the ON DELETE " +
    "RESTRICT FK ordering.",

  // PR-B (#4521): activity feed. Promote to DSAR_TABLE_ALLOWLIST when
  // dsar-export.ts chain is wired (PR-B Phase 4). Art. 17 cascade via
  // anonymise_workspace_activity RPC. actor_user_id NULLABLE + SET NULL.
  workspace_activity:
    "Migration 076 table; DSAR export chain wired in PR-B Phase 4 " +
    "(#4521). Art. 17: anonymise_workspace_activity. 90-day pg_cron " +
    "purge limits data retention. Promote to allowlist with export chain.",

  // PR-C (#4521): KB file metadata. Promote to DSAR_TABLE_ALLOWLIST when
  // dsar-export.ts chain is wired (PR-C Phase 4). Art. 17 cascade via
  // anonymise_kb_files. user_id NULLABLE + SET NULL.
  kb_files:
    "Migration 077 table; DSAR export chain wired in PR-C Phase 4 " +
    "(#4521). Art. 17: user_id SET NULL via FK ON DELETE SET NULL " +
    "(no dedicated anonymise RPC — FK cascade sufficient). Promote " +
    "to allowlist with export chain.",

  // #5345: routines run-log. Operational WORM audit (which cron ran, when,
  // status, trigger source). actor_id / delegating_principal are the
  // operator's own id on the single-operator tenant; rows are system-audit
  // records, not Art. 15 personal-profile data. Mirrors the workspace_activity
  // exclusion pattern.
  routine_runs:
    "Migration 107 operational run-log. actor_id/delegating_principal FK " +
    "ON DELETE RESTRICT; Art. 17 satisfied by anonymise_routine_runs RPC " +
    "(NULLs both actor cols under the WORM bypass, preserving the audit " +
    "row) called in account-delete before auth-delete (mirrors the " +
    "anonymise_workspace_activity pattern). On the single-operator tenant " +
    "the only data subject is Soleur itself; rows record routine " +
    "executions, not user-profile data. Promote to DSAR_TABLE_ALLOWLIST " +
    "(actor_id, Art. 15) when a non-Soleur tenant exists or the " +
    "dsar-export.ts chain is wired.",

  // #8918 (migration 144): pending-checkout claim row — one row per
  // in-flight POST /api/checkout keyed by user_id. Columns are Stripe
  // session_id + the tier the user selected (an enumerated value, not
  // free-form content) + created_at — operational bookkeeping for an
  // in-progress purchase. Transient by design: DELETEd on
  // checkout.session.completed / checkout.session.expired, on route
  // reclaim paths (terminal session, stale null marker past
  // STALE_NULL_MARKER_MS, different-tier expire), and by a daily 24h
  // retention sweep. The durable subscription record the row gates lives
  // on `users` (exported) and at Stripe (processor of record).
  pending_checkout_sessions:
    "Transient pending-checkout claim (migration 144). Operational " +
    "bookkeeping for an in-flight purchase — Stripe session_id + " +
    "user-selected tier (enumerated) + timestamp; deleted on " +
    "completion/expiry/reclaim plus a daily 24h sweep. Art. 17 " +
    "satisfied by ON DELETE CASCADE from public.users.",

  // #5274 (Phase 2, ADR-068 §2): per-worktree write-lease coordination state.
  // workspace_id is the only user-transitive FK; the remaining columns
  // (worktree_id, host_id, lease_generation, two timestamps) are pure infra
  // coordination. host_id is a host-STABLE server identity, explicitly NEVER
  // an auth.uid() (migration 116) — it identifies a machine, not a data
  // subject. Nothing here is Art. 15-relevant personal data.
  worktree_write_lease:
    "Migration 116 operational write-lease state for the multi-host " +
    "/workspaces layer (epic #5274). Columns are infra coordination only: " +
    "workspace_id (FK), worktree_id, host_id (host-stable server identity, " +
    "NEVER auth.uid()), lease_generation, acquired_at, heartbeat_at. No " +
    "user-provided content and no personal-profile data. Art. 17 erasure is " +
    "satisfied by ON DELETE CASCADE from public.workspaces (no anonymise RPC " +
    "needed — the row has zero audit lineage; proven by the AC5 " +
    "cascade integration test). No DSAR export surface.",

  // #4672 (migration 180): durable approval requests. requested_by_user_id /
  // decided_by identify the data subject; canonical_action is the Owner-only
  // action text (nulled 30 days after the terminal state). This is a DECIDED,
  // TRACKED GAP, not a claim that the table holds no personal data: the
  // approval-queue flag is OFF by default and the table is empty until it is
  // switched on. It is NOT promoted to DSAR_TABLE_ALLOWLIST in this PR because
  // the export worker reads with service_role, and migration 180 grants
  // service_role NO privilege on this table (RPC-only by design, ADR-309 and
  // ADR-303). An allowlist entry plus a service.from("approval_request") read
  // would fail with "permission denied" and break EVERY user's Art. 15 export
  // from the day the migration applies, which is worse than the gap. Closing
  // it needs an engineering decision (a service_role column grant or a
  // read RPC, plus the reader, ownerField requested_by_user_id and
  // additionalOwnerFields [decided_by]) and is a recorded condition of
  // enabling the flag outside the Jikigai canary (compliance-posture.md,
  // Active Items, "Approval queue: public wording and enabling gate"). The
  // manual Art. 15 route is <legal@jikigai.com>; the three published legal
  // documents say so (Privacy Policy 4.15, GDPR Policy 3.17/5.3, DPD 2.3(ah)/5.3).
  approval_request:
    "Migration 180 table (#4672), dark behind the approval-queue flag (empty " +
    "until it is switched on). Art. 17: ON DELETE SET NULL on " +
    "requested_by_user_id/decided_by/revoked_by plus anonymise_approval_request " +
    "(nulls the user columns and the action text and, when the user's personal " +
    "workspace has no member left, deletes that workspace's approval rows), " +
    "called from account-delete.ts (step 5.16). Holds user ids and the Owner-only action text (scrubbed 30 " +
    "days after the terminal state). Excluded from the self-serve export " +
    "because service_role has no table privilege on it (RPC-only), so a " +
    "worker read would fail every export; manual Art. 15 route at " +
    "legal@jikigai.com is disclosed in the Privacy Policy, GDPR Policy and " +
    "DPD. Promote to DSAR_TABLE_ALLOWLIST (requested_by_user_id, " +
    "additionalOwnerFields [decided_by], Art. 15) with a service-readable " +
    "path BEFORE approval-queue is enabled for any workspace outside the " +
    "Jikigai canary.",
  // #12011 PR-B (ADR-319, migration 184): the founder legal-acceptance record. Both tables are RPC-only (service_role
  // holds no table privilege), so a worker read would fail every export, same as approval_request above.
  legal_acceptance:
    "Migration 184 table (#12011, ADR-319), dark and empty until the first real " +
    "acceptance. Holds a pseudonymous founder uuid with NO foreign key, the key and " +
    "sha256 of a committed legal text, the choice, an optional note of at most 1000 " +
    "characters, the web session id and a database-computed row checksum. Kept after " +
    "account deletion under Art. 17(3)(e) (the record of a legal decision); no erasure " +
    "scrub touches it by design. Excluded from the self-serve export because service_role " +
    "has no table privilege on it (RPC-only); Art. 15 access is answered through " +
    "legal@jikigai.com. Closing condition: before any founder other than the Jikigai " +
    "operator is admitted, the three published legal documents are updated and a " +
    "service-readable access path is decided (PA-40 item 17). See " +
    "knowledge-base/legal/audits/2026-11-founder-legal-acceptance-dsar-and-notice-note.md.",
  legal_reauth_event:
    "Migration 184 table (#12011, ADR-319): a server-issued intent (30 minutes) and, " +
    "for a Yes, the single-use email-code challenge, bound to a user uuid, a key, a " +
    "text hash, a version and a web session id. Transient (purged after 30 days when " +
    "the next challenge is requested; no foreign key; the uuid and the session id are " +
    "the personal data), RPC-only, not a " +
    "record of any decision. Excluded from the self-serve export for the same reason " +
    "as legal_acceptance.",
  // #12011 PR-D (ADR-319, migration 185): the acknowledgement marker behind the row_without_event reconciliation.
  legal_acceptance_ack:
    "Migration 185 table (#12011, ADR-319): one marker per legal_acceptance row whose " +
    "accepted event the web route reported. Holds a random acceptance uuid and a " +
    "timestamp only: NO founder id, no foreign key, no decision field. It is " +
    "pseudonymous personal data, not data that is non-personal on its own: the acceptance " +
    "uuid is the key of a legal_acceptance row Jikigai holds, which carries the founder id. " +
    "Kept with that row (Art. 17(3)(e) carve-out, same LIA and PA-40); no erasure scrub " +
    "touches it. Excluded from the self-serve export for one reason: service_role holds no " +
    "table privilege on it (RPC-only), so a worker read would fail every export. Art. 15 " +
    "access is answered through legal@jikigai.com, and the matching ack rows can be produced " +
    "on request with the legal_acceptance rows (procedure: the DSAR and notice note, " +
    "Addendum 2026-11-06).",
  // #11637 PR-3c (migration 202, PA-43, AC-C1 / AC-L10): internal-test B-1 workspace & repository
  // allowlist. Holds (workspace_id, allowed_repositories, added_at) with no user_id column and zero
  // api-role table privileges (service_role RPC-only). Solo memberless workspace rows are cleaned up
  // by erase_credential_broker_b1_b11_user (account-delete.ts step 5.17) plus ON DELETE CASCADE.
  credential_broker_b1_workspaces:
    "Migration 202 internal-test B-1 workspace and Jikigai-owned repository allowlist " +
    "(#11637 PR-3c, PA-43, Art. 6(1)(f)). Keyed solely on workspace_id with no user_id " +
    "column and zero table privileges for any api role (service_role RPC-only); " +
    "personal-data stores credential_broker_b1_personnel and credential_broker_b11_notices " +
    "are exported in DSAR_TABLE_ALLOWLIST under Art. 15. Art. 17 cleans memberless solo " +
    "workspace rows via erase_credential_broker_b1_b11_user (account-delete.ts step 5.17) " +
    "plus ON DELETE CASCADE from public.workspaces.",

  // #14404 Stage-2 PR C (migrations 207-211, dark behind feature flag; zero customer rows):
  // RPC-only tables with zero api-role table privileges (matching approval_request / legal_acceptance).
  api_key_leases:
    "Migration 207 (#14404) dark-at-merge RPC-only metadata-only credential lease ledger " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 anonymises actor_user_id " +
    "and revokes open leases via anonymise_opencode_credential_lifecycle (account-delete.ts); " +
    "manual Art. 15 access via legal@jikigai.com until PR D enablement.",
  api_key_lifecycle_events:
    "Migration 207 (#14404) dark-at-merge RPC-only WORM credential lifecycle audit log " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id " +
    "under WORM carve-out via anonymise_opencode_credential_lifecycle (account-delete.ts); " +
    "manual Art. 15 access via legal@jikigai.com until PR D enablement.",
  opencode_residency_policies:
    "Migration 208 (#14404) dark-at-merge RPC-only workspace residency policy store " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls updated_by via " +
    "anonymise_opencode_residency_policy (account-delete.ts); manual Art. 15 via legal@jikigai.com.",
  opencode_residency_events:
    "Migration 208 (#14404) dark-at-merge RPC-only WORM residency audit log " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id " +
    "under WORM carve-out via anonymise_opencode_residency_policy (account-delete.ts).",
  customer_authorization_grants:
    "Migration 209 (#14404) dark-at-merge RPC-only customer authorization grant store " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 withdraws active grants " +
    "and nulls actor_user_id via anonymise_opencode_customer_authorization (account-delete.ts); " +
    "manual Art. 15 via legal@jikigai.com until PR D promotion.",
  customer_authorization_events:
    "Migration 209 (#14404) dark-at-merge RPC-only WORM hash-chained authorization events " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id " +
    "under WORM carve-out via anonymise_opencode_customer_authorization (account-delete.ts).",
  customer_authorization_receipts:
    "Migration 209 (#14404) dark-at-merge RPC-only WORM customer authorization receipts " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id " +
    "under WORM carve-out via anonymise_opencode_customer_authorization (account-delete.ts).",
  opencode_budget_policies:
    "Migration 211 (#14404) dark-at-merge RPC-only workspace USD budget policy store " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls updated_by via " +
    "anonymise_opencode_cap_ledger (account-delete.ts); manual Art. 15 via legal@jikigai.com.",
  opencode_cap_reservations:
    "Migration 211 (#14404) dark-at-merge RPC-only atomic cap reservation ledger " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id via " +
    "anonymise_opencode_cap_ledger (account-delete.ts); manual Art. 15 via legal@jikigai.com.",
  opencode_cap_events:
    "Migration 211 (#14404) dark-at-merge RPC-only WORM cap transition audit log " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id " +
    "under WORM carve-out via anonymise_opencode_cap_ledger (account-delete.ts).",
  opencode_usage_events:
    "Migration 211 (#14404) dark-at-merge RPC-only WORM financial usage event store " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id " +
    "under WORM carve-out via anonymise_opencode_all_with_legal_hold_guard (account-delete.ts); " +
    "manual Art. 15 via legal@jikigai.com until PR D promotion.",
  opencode_offboarding_states:
    "Migration 212 (#14404 Stage-2.5b / W38) dark-at-merge RPC-only workspace offboarding " +
    "state and Art. 17(3)(e) legal-hold store (zero api-role table privileges; empty while flag-off). " +
    "Art. 17 checks active legal hold at step 1.1 and nulls requested_by_user_id via " +
    "anonymise_opencode_all_with_legal_hold_guard (account-delete.ts); manual Art. 15 via legal@jikigai.com.",
  opencode_offboarding_events:
    "Migration 212 (#14404 Stage-2.5b / W38) dark-at-merge RPC-only WORM offboarding audit log " +
    "(zero api-role table privileges; empty while flag-off). Art. 17 nulls actor_user_id under " +
    "WORM carve-out via anonymise_opencode_all_with_legal_hold_guard (account-delete.ts); " +
    "manual Art. 15 via legal@jikigai.com.",
};

/**
 * Test helper: union of every table the worker is aware of. Used by
 * the file-parse lint to assert the migration discovery set is
 * partitioned by both allowlists and exclusions with no leftover.
 */
export const DSAR_TABLES_KNOWN: ReadonlySet<string> = new Set([
  ...Object.keys(DSAR_TABLE_ALLOWLIST),
  ...Object.keys(DSAR_JOB_SNAPSHOT_ALLOWLIST),
  ...Object.keys(DSAR_TABLE_EXCLUSIONS),
]);
