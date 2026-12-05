-- verify/197_workspace_tree_erasure_hosts_and_late_members.sql
-- Runtime sentinel for migration 197 (PR #13387 review fix rounds 2-4 on the #13364 ledger). Each row returns bad=1
-- on drift; run-verify.sh fails the deploy if any bad=1. Asserts the LIVE state:
--   - EXACTLY one pg_proc per name of every function 197 (re)defines (a leftover overload makes a PostgREST call
--     ambiguous, PGRST203), the heartbeat, the invitation revoke + member read and the user-rows helper included;
--   - only service_role may execute each of those signatures, each SECURITY DEFINER with search_path pinned incl.
--     pg_temp;
--   - the return shapes 197 changed or added: finalize (finalized, mismatch_host_keys, retained) and
--     revoke_invitations_and_read_members (revoked, member_user_ids); the helper is STABLE and STRICT;
--   - the composite (requested_at, workspace_id) index, PARTIAL on non-retained rows (this row supersedes the
--     verify/196 one), and the pending-invitation index;
--   - workspace_tree_erasure_hosts: its PK, exact column set, RLS on with no policy, no table privilege for any role.

SELECT 'list_workspace_tree_erasure_open_exactly_one_overload_197' AS check_name,
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'list_workspace_tree_erasure_open') = 1 THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'finalize_workspace_tree_erasure_exactly_one_overload_197',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'finalize_workspace_tree_erasure') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_owner_gone_exactly_one_overload_197',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'workspace_tree_erasure_owner_gone') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_open_ages_exactly_one_overload_197',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'workspace_tree_erasure_open_ages') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'touch_workspace_tree_erasure_host_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'touch_workspace_tree_erasure_host') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'revoke_invitations_and_read_members_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'revoke_invitations_and_read_members') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_user_rows_gone_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'workspace_tree_erasure_user_rows_gone') = 1 THEN 0 ELSE 1 END::int
UNION ALL
-- Per-signature grants and definer pin. to_regprocedure returns NULL (never raises) for a missing signature,
-- so a missing function reads as bad=1 instead of aborting the whole file.
SELECT 'fn_' || s.sig || '_present_and_service_role_only_and_pinned_197',
       CASE WHEN to_regprocedure(s.sig) IS NOT NULL
                 AND NOT has_function_privilege('anon', to_regprocedure(s.sig), 'EXECUTE')
                 AND NOT has_function_privilege('authenticated', to_regprocedure(s.sig), 'EXECUTE')
                 AND has_function_privilege('service_role', to_regprocedure(s.sig), 'EXECUTE')
                 AND EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(s.sig)
                              AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig))
            THEN 0 ELSE 1 END::int
  FROM (VALUES
          ('public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid)'),
          ('public.finalize_workspace_tree_erasure(text[])'),
          ('public.workspace_tree_erasure_owner_gone(uuid)'),
          ('public.workspace_tree_erasure_open_ages(text[], int)'),
          ('public.touch_workspace_tree_erasure_host(text)'),
          ('public.revoke_invitations_and_read_members(uuid)'),
          ('public.workspace_tree_erasure_user_rows_gone(uuid)')
       ) AS s(sig)
UNION ALL
SELECT 'finalize_workspace_tree_erasure_returns_retained',
       CASE WHEN (SELECT pg_get_function_result(to_regprocedure('public.finalize_workspace_tree_erasure(text[])')))
                 = 'TABLE(finalized integer, mismatch_host_keys text[], retained integer)' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'revoke_invitations_and_read_members_result_exact',
       CASE WHEN (SELECT pg_get_function_result(to_regprocedure('public.revoke_invitations_and_read_members(uuid)')))
                 = 'TABLE(revoked integer, member_user_ids uuid[])' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_user_rows_gone_stable_strict',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.workspace_tree_erasure_user_rows_gone(uuid)')
                          AND p.provolatile = 's' AND p.proisstrict) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_requested_at_ws_idx_partial_exact',
       CASE WHEN (SELECT pg_get_indexdef(i.indexrelid) FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
                   WHERE i.indrelid = 'public.workspace_tree_erasure_requests'::regclass
                     AND c.relname = 'workspace_tree_erasure_requests_requested_at_ws_idx')
                 = 'CREATE INDEX workspace_tree_erasure_requests_requested_at_ws_idx ON public.workspace_tree_erasure_requests USING btree (requested_at, workspace_id) WHERE (retained_reason IS NULL)' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_invitations_pending_workspace_idx_exact',
       CASE WHEN (SELECT pg_get_indexdef(i.indexrelid) FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
                   WHERE i.indrelid = 'public.workspace_invitations'::regclass
                     AND c.relname = 'workspace_invitations_pending_workspace_idx')
                 = 'CREATE INDEX workspace_invitations_pending_workspace_idx ON public.workspace_invitations USING btree (workspace_id) WHERE ((accepted_at IS NULL) AND (declined_at IS NULL) AND (revoked_at IS NULL))' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_hosts_pk_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = to_regclass('public.workspace_tree_erasure_hosts') AND k.contype = 'p') = 'PRIMARY KEY (host_key)' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_hosts_exact_column_set',
       CASE WHEN (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                     FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_hosts')
                 = 'host_key:text:NO,last_seen_at:timestamp with time zone:NO' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_hosts_rls_enabled_no_policy',
       CASE WHEN EXISTS (SELECT 1 FROM pg_class c WHERE c.oid = to_regclass('public.workspace_tree_erasure_hosts') AND c.relrowsecurity)
                 AND NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'workspace_tree_erasure_hosts')
            THEN 0 ELSE 1 END::int
UNION ALL
-- to_regclass first: has_table_privilege on a missing table raises; a NULL here reads as bad=1 instead.
SELECT 'workspace_tree_erasure_hosts_no_table_privilege_any_role',
       CASE WHEN to_regclass('public.workspace_tree_erasure_hosts') IS NULL
              OR has_table_privilege('anon', to_regclass('public.workspace_tree_erasure_hosts'), 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
              OR has_table_privilege('authenticated', to_regclass('public.workspace_tree_erasure_hosts'), 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
              OR has_table_privilege('service_role', to_regclass('public.workspace_tree_erasure_hosts'), 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
            THEN 1 ELSE 0 END::int;
