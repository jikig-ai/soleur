# Domain Model & Business Rules Register

> Queryable catalogue of Soleur's core domain entities, their invariants, and the
> business rules that govern them. Companion to
> [`principles-register.md`](./principles-register.md) (architectural principles)
> and [`nfr-register.md`](./nfr-register.md) (non-functional requirements). Each
> rule cites its canonical source (ADR / migration / guard function).
>
> **Maintenance contract.** When a PR introduces or changes a business rule (an
> entity invariant, ownership/access model, or relationship encoded in a migration
> constraint / RLS policy / resolver-guard), it MUST update the affected row(s)
> here in the same PR. **Wired:** (1) the `architecture` skill's `create` step
> (an ADR that records/changes a business rule must update this register); (2) the
> preflight **stale-citation ship block** (`Check 11`, diff-scoped — blocks a PR that
> makes a cited migration/symbol unresolvable); (3) an **advisory review note**
> surfacing drift counts + `/soleur:sync domain-model` (#5871, ADR-076). Plan-time
> flagging was intentionally not built — no diff exists at plan time.
>
> **Auto-fill + drift-check (live, #5754).** `/soleur:sync domain-model` runs a
> deterministic analyzer (`plugins/soleur/scripts/domain-model-drift.sh`) that drift-checks this
> register against the repo's migrations/RLS/guards and, with per-row operator
> approval, proposes rows into `## Auto-inferred (unreviewed)` below. See
> [`ADR-076`](./decisions/ADR-076-domain-model-drift-extraction.md).
>
> **Completeness disclaimer.** This register + any drift report are **best-effort
> structural extraction; NOT a security audit or access-control attestation.**
> Absence from the register does not imply an invariant is unenforced, and presence
> does not imply it is correctly enforced. Dynamic RLS (`EXECUTE format`/`DO $$`),
> function-body logic, and un-merged `ALTER POLICY` are disclosed as blind spots,
> not analyzed.

## Entities

| Entity | Key | Description | Canonical source |
|---|---|---|---|
| User | `auth.users.id` (uuid) | An authenticated principal. | Supabase auth |
| Organization | `organizations.id` | Owns workspaces; carries `owner_user_id`. | ADR-038, migration 053 |
| Workspace | `workspaces.id` | A project context; binds a repo + an on-disk `/workspaces/<id>` tree. | ADR-038, ADR-044 |
| Membership | `workspace_members(workspace_id, user_id)` PK | Grants a user access to a workspace, with a `role`. | ADR-038, migration 053 |
| Repo binding | `workspaces.(github_installation_id, repo_url)` | The GitHub repo a workspace is connected to. | ADR-044 |
| Conversation | `conversations.id` | A Command Center chat thread owned by a user (`conversations.user_id`), with owner-private / opt-in workspace-shared visibility. | migration 075_conversation_visibility.sql; #4521 |
| Workspace engine settings | `workspace_engine_settings.workspace_id` | Stores the workspace-wide default engine and auth mode; writes are owner-scoped through the settings RPC. | migration 138_agent_engine_runs.sql; ADR-223 |
| Agent engine run | `agent_engine_runs.id` | Tenant-scoped engine binding for one conversation or routine execution, with adapter version, auth mode, generation, and terminal status. An explicit owner-confirmed Codex auth-mode change is a scoped rebind exception. | migrations 138_agent_engine_runs.sql, 164_codex_auth_mode_rebind.sql; ADR-223, ADR-233 |
| Agent engine event | `agent_engine_events.(run_id, sequence)` | Append-only, replayable neutral event lineage for an engine run; event IDs and sequence numbers are unique per run. | migration 138_agent_engine_runs.sql; ADR-223 |

## Business Rules

| ID | Rule | Statement | Source |
|---|---|---|---|
| BR-WS-1 | Solo workspace identity | Every user has a guaranteed personal (solo) workspace where `workspace_id == user_id`. | ADR-044; principles-register `AP-015` |
| BR-WS-2 | Workspace access | A user accesses a workspace via a `workspace_members` row; absence = no access. The dispatch membership probe is **role-agnostic** (`workspace-resolver.ts` `resolveActiveWorkspace`). | ADR-038 |
| BR-WS-3 | **Workspace ownership = N co-owners (by design)** | A workspace has **≥1 owner** (`workspace_members.role='owner'`). Multiple co-owners are legitimate — **supersedes the single-owner-strict model** of migration 075 / #4520. Owner-attribution code MUST tolerate N owners (prefer the self-row `user_id==ws.id`, else earliest-created). | #5733; **ADR-073** (decision-of-record); ADR-044 (2026-06-30 amendment); RPC reconcile #5756 |
| BR-WS-4 | Owner canary | Ownership is recorded ONLY as a `workspace_members(role='owner')` row — there is no `workspaces.owner_user_id` column. For a solo workspace the canonical owner is the self-row (`user_id == workspace_id`). | ADR-038 (N2); ADR-044 |
| BR-ORG-1 | Org owner | `organizations.owner_user_id` is the org-level owner; a workspace's org is `workspaces.organization_id`. | ADR-038, migration 053 |
| BR-REPO-1 | Repo belongs to a workspace | A GitHub repo is bound to a workspace via `(installation_id, repo_url)`; reconcile-on-push heals `/workspaces/<id>` keyed on that pair. | ADR-044 |
| BR-REPO-2 | Active-workspace path resolution | The agent resolves its cwd from the user's ACTIVE workspace (`user_session_state.current_workspace_id` → membership-verified → fail-closed to solo). This keying can diverge from reconcile's `(install, repo)` keying — the **keying-divergence trust boundary**. | ADR-044 (2026-06-30 amendment) |
| BR-REPO-3 | Readiness is rev-parse-aware | A workspace is "ready" when its `.git` is a self-contained valid dir OR a non-escaping in-workspace pointer. An **escaping** `.git` FILE pointer strands the agent's in-bwrap `git rev-parse` and is re-cloned self-contained. | ADR-044 (2026-06-30 amendment); #5733 |
| BR-CONV-1 | Conversation ownership & visibility | A conversation (`conversations.id`) is owned by its creating user (`conversations.user_id`). Visibility is owner-private by default with opt-in workspace-shared **READ** (`visibility='workspace'` AND workspace membership); **INSERT/UPDATE/DELETE are conversation-row-owner-only** (`user_id = auth.uid()`), and `UPDATE(visibility)` is REVOKE'd from the `authenticated` role (flips only via a SECURITY DEFINER RPC). "Owner-only write" is scoped to **conversation-row** ownership (`conversations.user_id`) and is distinct from *workspace* ownership — see the workspace co-owner rule BR-WS-3. Cost / cache-token counters are CHECK-constrained non-negative. | migration 075_conversation_visibility.sql; constraints 017_conversation_cost_tracking.sql, 041_conversation_cache_tokens.sql; see BR-WS-3 |
| BR-STORAGE-1 | Storage-object tenancy | Access to `storage.objects` is bucket-scoped and tenant-keyed: chat-attachment objects are readable by the conversation owner + workspace co-members and writable owner-only; workspace-logo objects are member-read / owner-write; DSAR-export objects are folder-prefix self-scoped (first path segment = the owner user id); ux-audit-artifact objects are bot-scoped. Client writes are RLS-scoped to own-folder/owner (anon denied by absent policy); the chat-attachments upload path uses service-role presigned URLs. | migrations 019_chat_attachments.sql, 042_dsar_exports_storage_bucket.sql, 068_attachments_workspace_shared.sql, 071_ux_audit_artifacts_bucket.sql, 098_workspace_logos.sql |
| BR-BYOK-1 | BYOK delegation consent (Art. 7) | A BYOK key delegation (grantor→grantee) may process the grantee's prompts under the grantor's key **only while a current-version, un-withdrawn in-app consent exists**. `resolve_byok_key_owner` gates new leases in SQL on `EXISTS(current-version acceptance) AND NOT EXISTS(withdrawal newer than that acceptance)`; a mid-run withdrawal blocks subsequent delegated turns at the next turn boundary (any already-dispatched turn finishes and still bills the grantor's provider key, while the post-turn refusal audit row shifts internal attribution to the grantee per ADR-208). Consent is withdrawable as easily as given (**GDPR Art. 7(3)**); withdrawal rows are append-only WORM with a NULLABLE user id for Art. 17 anonymise. | migrations 083_byok_delegation_consent_gate.sql, 084_byok_delegation_withdrawals.sql, 137_byok_cap_breach_audit_row.sql; ADR-045, ADR-208; GDPR Art. 7 / Art. 26 |
| BR-DSAR-1 | DSAR export scoping & erasure (Art. 15/17) | DSAR export jobs (`dsar_export_jobs`) are owner-scoped (a user reads only their own job rows); PII audit rows (`dsar_export_audit_pii`) are admin-only WORM, kept separate from the user-visible job state. **Art. 17 erasure anonymises** audit rows (`requester_ip` / `user_agent` set to NULL) rather than deleting, and the owner user id de-links via `ON DELETE SET NULL` when the auth row is deleted; the delete cascade is deadlock-repaired so account deletion succeeds against the solo-canary workspace. | migrations 041_dsar_export_jobs.sql, 065_art17_cascade_deadlock_repair.sql; ADR-028; GDPR Art. 15 / Art. 17 |
| BR-DSAR-2 | Verified request and job identity | Planned for the held Codex correction. Each verified request admits one subject-scoped job and one receipt-time snapshot atomically. An authenticated retry returns that request's receipt. A distinct verified request admits a distinct job. Worker claims allow at most one running job per subject. | [ADR-028 addendum](./decisions/ADR-028-dsar-export-substrate-and-audit-retention.md#addendum--2026-11-27-pr-9051) |
| BR-NOTIFY-1 | Statutory-reminder dispatch is once-per-tick | A statutory-deadline reminder dispatches at most once per (item, logical tick). A send-marker row keyed `(item_id, tick_key)` is inserted **immediately before** dispatch — after every pre-existing skip guard, so a skipped row never records a phantom send — and a `23505` means the tick was already sent. The tick identity is **branch-derived**, not a single value: the constant `headsup` for the one-shot T-7 heads-up (whose floor-day window spans 24h, so a calendar date would let jitter send it twice) and `daily:YYYY-MM-DD` for the T-2-through-overdue band (which a constant would silence after day one). The guard **fails open**: only a clean `23505` suppresses, because silence on a running legal clock is strictly worse than a duplicate. The key is **item-grain**, which equals recipient-grain ONLY while the send path targets a single recipient — a fan-out to multiple workspace Owners must re-key the table first or the first Owner's marker suppresses every other Owner. | migration 135_statutory_repin_send.sql; ADR-037; GDPR Art. 32(1)(b); see BR-DSAR-1 |
| BR-ENGINE-1 | Workspace engine default | Each workspace has one default engine and auth mode. Only a workspace owner may change the setting through `set_workspace_default_engine`; reads remain membership-scoped. | migration 138_agent_engine_runs.sql; ADR-223 |
| BR-ENGINE-2 | Run binding and Codex rebind | A conversation or routine run is tenant-scoped and binds to an engine, auth mode, and adapter version. Only an explicit owner-confirmed Codex auth-mode change may rebind existing Codex conversation runs in that workspace; each rebind increments `auth_mode_generation` and clears recovery checkpoints transactionally. Accepted attempts may finish under their captured generation, while stale retries and checkpoint writes are rejected. Terminal status must agree with the presence of `terminal_at`. | migrations 138_agent_engine_runs.sql, 164_codex_auth_mode_rebind.sql; ADR-223, ADR-233 |
| BR-ENGINE-3 | Ordered event lineage | Engine events are append-only per run, with unique event IDs and sequence numbers. Exact retries return the existing event; divergent reuse is rejected by the membership-scoped RPC, and replay translation fails closed at the neutral contract boundary. | migration 138_agent_engine_runs.sql; ADR-223 |
| BR-ENGINE-4 | Codex transfer acknowledgment scope | A history-transfer acknowledgment is scoped to a member, conversation, auth-mode generation, and active workspace-membership epoch. A generation or membership change purges stale acknowledgments; provider dispatch requiring the acknowledgment fails closed when it is absent. | migration 221_codex_history_transfer_ack.sql; ADR-233 |
| BR-ENGINE-5 | Codex attempt generation | Each Codex turn has a persisted attempt identity and captures the run's auth-mode generation. A stale attempt cannot retry or write a recovery checkpoint after a rebind; attempt and checkpoint writes verify the captured generation. | migration 164_codex_auth_mode_rebind.sql; ADR-233 |

## Auto-inferred (unreviewed)

> Rows proposed by `/soleur:sync domain-model` (operator-approved, or appended headlessly by `/soleur:sync all`; not yet curated).
> Counts are what the static extractor sees. "0 RLS policies" does not mean unprotected: every listed table has RLS enabled, so 0 policies is deny-by-default for client roles. Dynamic SQL is not analyzed (see the drift report blind spots).
> This section is **machine-appended** and is NEVER a source of truth. Promote a row
> to a curated `## Business Rules` rule by a deliberate human edit: assign a `BR-*`
> id, refine the statement, and keep the source anchor (the anchor is the dedup key,
> so a promoted row is never re-proposed). Do not hand-edit the table shape.

| Anchor | Candidate statement |
|---|---|
| 062_workspace_member_removals_and_remove_rpc_update.sql › workspace_member_removals.removals_select_for_members | Table workspace_member_removals carries 1 RLS policy and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 064_idempotent_recovery_guards.sql › workspace_member_attestations.attestations_select_for_members | Table workspace_member_attestations carries 1 RLS policy and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 063_workspace_member_actions.sql › workspace_member_actions.workspace_member_actions_pkey | Table workspace_member_actions carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 075_workspace_invitations.sql › workspace_invitations.invitations_select_for_invitee | Table workspace_invitations carries 2 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 162_workspace_egress_audit_rollup.sql › workspace_egress_audit_rollup.workspace_egress_audit_rollup_check | Table workspace_egress_audit_rollup carries 0 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 076_workspace_activity.sql › workspace_activity.workspace_activity_jti_not_denied | Table workspace_activity carries 2 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 176_users_restrictive_policy_subqueries.sql › users_own_github_username.statements | Extractor artifact: users_own_github_username is a SECURITY DEFINER function, not a table. The 3 RESTRICTIVE UPDATE policies in this migration are on public.users (they block direct client updates of github_username, kb_sync_history and health_snapshot) (auto-inferred, unreviewed). |
| 059_workspace_keyed_rls_sweep.sql › user_concurrency_slots.user_concurrency_slots_workspace_member_select | Table user_concurrency_slots carries 1 RLS policy and 0 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 118_tool_attempts.sql › tool_attempts.tool_attempts_pkey | Table tool_attempts carries 0 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 043_tenant_deploy_audit.sql › tenant_deploy_audit.tenant_deploy_audit_check | Table tenant_deploy_audit carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 053_template_authorizations.sql › template_authorizations.template_authorizations_owner_select | Table template_authorizations carries 1 RLS policy and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 044_add_tc_acceptances_ledger.sql › tc_acceptances.tc_acceptances_check | Table tc_acceptances carries 0 RLS policies and 3 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 135_statutory_repin_send.sql › statutory_repin_send.statutory_repin_send_pkey | Table statutory_repin_send carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 059_workspace_keyed_rls_sweep.sql › scope_grants.scope_grants_workspace_member_select | Table scope_grants carries 1 RLS policy and 4 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 049_runtime_mint_intent.sql › runtime_mint_intent.runtime_mint_intent_pkey | Table runtime_mint_intent carries 0 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 107_routine_runs.sql › routine_runs.routine_runs_authenticated_select | Table routine_runs carries 1 RLS policy and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 120_routine_run_progress.sql › routine_run_progress.routine_run_progress_authenticated_select | Table routine_run_progress carries 1 RLS policy and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 059_workspace_keyed_rls_sweep.sql › push_subscriptions.push_subscriptions_workspace_member_delete | Table push_subscriptions carries 4 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 030_processed_stripe_events.sql › processed_stripe_events.processed_stripe_events_pkey | Table processed_stripe_events carries 0 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 102_email_triage_items.sql › processed_resend_events.processed_resend_events_check | Table processed_resend_events carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 052_multi_source_dedup.sql › processed_github_events.processed_github_events_check | Table processed_github_events carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 102_email_triage_items.sql › probe_tokens.probe_tokens_check | Table probe_tokens carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 144_pending_checkout_sessions.sql › pending_checkout_sessions.pending_checkout_sessions_pkey | Table pending_checkout_sessions carries 0 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 104_outbound_email.sql › outbound_sends.outbound_sends_owner_select | Table outbound_sends carries 1 RLS policy and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 037_audit_byok_use.sql › mint_rate_window.mint_rate_window_pkey | Table mint_rate_window carries 0 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 059_workspace_keyed_rls_sweep.sql › messages.messages_workspace_member_insert | Table messages carries 3 RLS policies and 5 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 019_chat_attachments.sql › message_attachments.Users can read own message attachments | Table message_attachments carries 2 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 059_workspace_keyed_rls_sweep.sql › kb_share_links.kb_share_links_workspace_member_all | Table kb_share_links carries 1 RLS policy and 0 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 077_kb_files_metadata.sql › kb_files.kb_files_jti_not_denied | Table kb_files carries 5 RLS policies and 3 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 126_beta_crm.sql › interview_notes.interview_notes_jti_not_denied | Table interview_notes carries 2 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 122_inbox_item.sql › inbox_item.inbox_item_owner_select | Table inbox_item carries 1 RLS policy and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 071_flag_flip_audit.sql › flag_flip_audit.flag_flip_audit_check | Table flag_flip_audit carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 111_email_triage_items_workspace_shared.sql › email_triage_items.email_triage_items_workspace_owner_select | Table email_triage_items carries 1 RLS policy and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 104_outbound_email.sql › email_suppression.email_suppression_owner_select | Table email_suppression carries 1 RLS policy and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 155_email_inbox_routes.sql › email_inbox_routes.email_inbox_routes_check | Table email_inbox_routes carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 037_audit_byok_use.sql › denied_jti.denied_jti_pkey | Table denied_jti carries 0 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 064_byok_delegations.sql › byok_delegations.byok_delegations_select_for_parties | Table byok_delegations carries 1 RLS policy and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 084_byok_delegation_withdrawals.sql › byok_delegation_withdrawals.byok_delegation_withdrawals_insert | Table byok_delegation_withdrawals carries 2 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 074_byok_delegation_acceptances.sql › byok_delegation_acceptances.byok_delegation_acceptances_insert | Table byok_delegation_acceptances carries 2 RLS policies and 3 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 126_beta_crm.sql › beta_contacts.beta_contacts_jti_not_denied | Table beta_contacts carries 2 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 126_beta_crm.sql › beta_contact_stage_transitions.beta_contact_stage_transitions_jti_not_denied | Table beta_contact_stage_transitions carries 2 RLS policies and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 127_beta_crm_access_log.sql › beta_contact_access_log.beta_contact_access_log_jti_not_denied | Table beta_contact_access_log carries 2 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 059_workspace_keyed_rls_sweep.sql › audit_github_token_use.audit_github_token_use_workspace_member_select | Table audit_github_token_use carries 1 RLS policy and 2 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 059_workspace_keyed_rls_sweep.sql › audit_byok_use.audit_byok_use_workspace_member_select | Table audit_byok_use carries 1 RLS policy and 5 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 180_approval_request.sql › approval_request.approval_request_jti_not_denied | Table approval_request carries 2 RLS policies and 1 constraint in migrations (auto-inferred, unreviewed; needs a curated business rule). |
| 051_action_class_widening_and_action_sends.sql › action_sends.action_sends_owner_insert | Table action_sends carries 2 RLS policies and 3 constraints in migrations (auto-inferred, unreviewed; needs a curated business rule). |

## How to maintain this register

- **A PR that changes a business rule** (a new/changed migration constraint, RLS policy, ownership/access invariant, or resolver-guard semantics) updates the affected row(s) + cites the new source. Wired via the `architecture` skill's `create` step (ADR → register), the preflight stale-citation ship block (`Check 11`), and an advisory review note (#5871, ADR-076). Plan-time flagging was intentionally not built (no diff at plan time).
- **Auto-population (#5754):** `/soleur:sync domain-model` derives candidate rules from migrations (tables / FKs / UNIQUE+CHECK constraints / RLS) and guard functions, reconciles against this register, and flags drift (a register rule with no backing source, or a source-level invariant with no register row).
- **Rule IDs are immutable** (mirrors `cq-rule-ids-are-immutable`): retire a row by marking it superseded + linking the superseding row, never by reusing an ID.
- **Curating a drift finding into a `BR-*` row (learned #5882):** cite migration files as *unbackticked* prose (`migration 075_conversation_visibility.sql`), never backticked — the drift analyzer's stale-citation check cross-products every backticked `.sql`/`.ts` file × every backticked bare identifier on the SAME table row and greps the file for the symbol, so a backticked filename beside an unrelated identifier fabricates a false stale citation. Grep-validate each factual claim (column name, RLS/REVOKE semantics, `ON DELETE` behavior, GDPR article) against the migration body before promoting. A dup-`BR-ID` check must anchor to definition rows (`^\| BR-…`) so legitimate cross-references don't false-flag. See [`learnings/best-practices/2026-07-01-domain-model-register-curation-citation-parser-and-grep-validation.md`](../../project/learnings/best-practices/2026-07-01-domain-model-register-curation-citation-parser-and-grep-validation.md).
