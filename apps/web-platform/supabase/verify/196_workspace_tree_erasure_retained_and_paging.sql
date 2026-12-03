-- verify/196_workspace_tree_erasure_retained_and_paging.sql
-- Runtime sentinel for migration 196 (PR #13387 review on the #13364 ledger). Each row returns bad=1 on drift;
-- run-verify.sh fails the deploy if any bad=1. Asserts the LIVE state:
--   - EXACTLY one pg_proc per ledger RPC name (a leftover overload makes a PostgREST call ambiguous), the R3-1
--     heartbeat (touch_workspace_tree_erasure_host) and the R3-5 (a) invitation revoke included;
--   - only service_role may execute each signature 196 (re)created, each SECURITY DEFINER with search_path
--     pinned incl. pg_temp (these rows supersede verify/195's rows for the two dropped signatures);
--   - the four primary keys, the partial composite (requested_at, workspace_id) index, the single-column index gone;
--   - the requests table's exact column set and the retained_reason CHECK text;
--   - workspace_tree_erasure_hosts (R2-2): its exact column set, RLS on with no policy;
--   - no api role (nor service_role) holds ANY table privilege, TRUNCATE / REFERENCES / TRIGGER included.

SELECT 'record_workspace_tree_erasure_request_exactly_one_overload' AS check_name,
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'record_workspace_tree_erasure_request') = 1 THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'list_workspace_tree_erasure_open_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'list_workspace_tree_erasure_open') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mark_workspace_tree_erasure_done_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'mark_workspace_tree_erasure_done') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'finalize_workspace_tree_erasure_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'finalize_workspace_tree_erasure') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_owner_gone_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'workspace_tree_erasure_owner_gone') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_open_ages_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'workspace_tree_erasure_open_ages') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'touch_workspace_tree_erasure_host_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'touch_workspace_tree_erasure_host') = 1 THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'revoke_workspace_invitations_for_erasure_exactly_one_overload',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'revoke_workspace_invitations_for_erasure') = 1 THEN 0 ELSE 1 END::int
UNION ALL
-- Per-signature grants and definer pin. to_regprocedure returns NULL (never raises) for a missing signature,
-- so a missing function reads as bad=1 instead of aborting the whole file.
SELECT 'fn_' || s.sig || '_present_and_service_role_only_and_pinned',
       CASE WHEN to_regprocedure(s.sig) IS NOT NULL
                 AND NOT has_function_privilege('anon', to_regprocedure(s.sig), 'EXECUTE')
                 AND NOT has_function_privilege('authenticated', to_regprocedure(s.sig), 'EXECUTE')
                 AND has_function_privilege('service_role', to_regprocedure(s.sig), 'EXECUTE')
                 AND EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(s.sig)
                              AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig))
            THEN 0 ELSE 1 END::int
  FROM (VALUES
          ('public.record_workspace_tree_erasure_request(uuid, text)'),
          ('public.mark_workspace_tree_erasure_done(uuid, text)'),
          ('public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid)'),
          ('public.finalize_workspace_tree_erasure(text[])'),
          ('public.workspace_tree_erasure_owner_gone(uuid)'),
          ('public.workspace_tree_erasure_open_ages(text[], int)'),
          ('public.touch_workspace_tree_erasure_host(text)'),
          ('public.revoke_workspace_invitations_for_erasure(uuid)')
       ) AS s(sig)
UNION ALL
SELECT 'workspace_tree_erasure_requests_pk_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_requests'::regclass AND k.contype = 'p') = 'PRIMARY KEY (workspace_id)' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_done_pk_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_done'::regclass AND k.contype = 'p') = 'PRIMARY KEY (workspace_id, host_key)' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_counts_pk_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_counts'::regclass AND k.contype = 'p') = 'PRIMARY KEY (month, bucket)' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_requested_at_ws_idx_exact',
       CASE WHEN (SELECT pg_get_indexdef(i.indexrelid) FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
                   WHERE i.indrelid = 'public.workspace_tree_erasure_requests'::regclass
                     AND c.relname = 'workspace_tree_erasure_requests_requested_at_ws_idx')
                 = 'CREATE INDEX workspace_tree_erasure_requests_requested_at_ws_idx ON public.workspace_tree_erasure_requests USING btree (requested_at, workspace_id) WHERE (retained_reason IS NULL)' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_requested_at_idx_gone',
       CASE WHEN to_regclass('public.workspace_tree_erasure_requests_requested_at_idx') IS NULL THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_exact_column_set',
       CASE WHEN (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                     FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_requests')
                 = 'requested_at:timestamp with time zone:NO,retained_reason:text:YES,workspace_id:uuid:NO' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'check_workspace_tree_erasure_requests_retained_reason_check_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_requests'::regclass
                     AND k.conname = 'workspace_tree_erasure_requests_retained_reason_check' AND k.contype = 'c')
                 = 'CHECK ((retained_reason = ''workspace_has_members''::text))' THEN 0 ELSE 1 END::int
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
SELECT t.tbl || '_no_table_privilege_any_role',
       CASE WHEN has_table_privilege('anon', t.tbl, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
              OR has_table_privilege('authenticated', t.tbl, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
              OR has_table_privilege('service_role', t.tbl, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
            THEN 1 ELSE 0 END::int
  FROM (VALUES
          ('public.workspace_tree_erasure_requests'),
          ('public.workspace_tree_erasure_done'),
          ('public.workspace_tree_erasure_counts'),
          ('public.workspace_tree_erasure_hosts')
       ) AS t(tbl);
