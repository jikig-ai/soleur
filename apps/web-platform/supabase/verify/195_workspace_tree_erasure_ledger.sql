-- verify/195_workspace_tree_erasure_ledger.sql
-- Runtime sentinel for the cross-host workspace-tree erasure ledger (#13364, precedent: verify/182).
-- Each row returns bad=1 on drift; run-verify.sh fails the deploy if any bad=1. Asserts the LIVE state:
-- only service_role may execute the six RPCs (each SECURITY DEFINER with search_path pinned incl.
-- pg_temp), all three tables keep RLS on with no policy, no foreign key and no client-role (nor
-- service_role) table privilege, the CHECK constraints equal their full expected text, and each table
-- holds EXACTLY the expected column set (a column added later, such as an email or a user id, turns
-- this red).

SELECT 'rec_anon_revoked' AS check_name,
       CASE WHEN has_function_privilege('anon', 'public.record_workspace_tree_erasure_request(uuid)', 'EXECUTE') THEN 1 ELSE 0 END::int AS bad
UNION ALL
SELECT 'rec_authenticated_revoked',
       CASE WHEN has_function_privilege('authenticated', 'public.record_workspace_tree_erasure_request(uuid)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'rec_service_role_granted',
       CASE WHEN has_function_privilege('service_role', 'public.record_workspace_tree_erasure_request(uuid)', 'EXECUTE') THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'rec_definer_pinned_search_path',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.record_workspace_tree_erasure_request(uuid)'::regprocedure
                          AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig)) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'list_open_anon_revoked',
       CASE WHEN has_function_privilege('anon', 'public.list_workspace_tree_erasure_open(text, int)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'list_open_authenticated_revoked',
       CASE WHEN has_function_privilege('authenticated', 'public.list_workspace_tree_erasure_open(text, int)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'list_open_service_role_granted',
       CASE WHEN has_function_privilege('service_role', 'public.list_workspace_tree_erasure_open(text, int)', 'EXECUTE') THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'list_open_definer_pinned_search_path',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.list_workspace_tree_erasure_open(text, int)'::regprocedure
                          AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig)) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mark_done_anon_revoked',
       CASE WHEN has_function_privilege('anon', 'public.mark_workspace_tree_erasure_done(uuid, text)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'mark_done_authenticated_revoked',
       CASE WHEN has_function_privilege('authenticated', 'public.mark_workspace_tree_erasure_done(uuid, text)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'mark_done_service_role_granted',
       CASE WHEN has_function_privilege('service_role', 'public.mark_workspace_tree_erasure_done(uuid, text)', 'EXECUTE') THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mark_done_definer_pinned_search_path',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.mark_workspace_tree_erasure_done(uuid, text)'::regprocedure
                          AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig)) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'finalize_anon_revoked',
       CASE WHEN has_function_privilege('anon', 'public.finalize_workspace_tree_erasure(text[])', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'finalize_authenticated_revoked',
       CASE WHEN has_function_privilege('authenticated', 'public.finalize_workspace_tree_erasure(text[])', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'finalize_service_role_granted',
       CASE WHEN has_function_privilege('service_role', 'public.finalize_workspace_tree_erasure(text[])', 'EXECUTE') THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'finalize_definer_pinned_search_path',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.finalize_workspace_tree_erasure(text[])'::regprocedure
                          AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig)) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'owner_gone_anon_revoked',
       CASE WHEN has_function_privilege('anon', 'public.workspace_tree_erasure_owner_gone(uuid)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'owner_gone_authenticated_revoked',
       CASE WHEN has_function_privilege('authenticated', 'public.workspace_tree_erasure_owner_gone(uuid)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'owner_gone_service_role_granted',
       CASE WHEN has_function_privilege('service_role', 'public.workspace_tree_erasure_owner_gone(uuid)', 'EXECUTE') THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'owner_gone_definer_pinned_search_path',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.workspace_tree_erasure_owner_gone(uuid)'::regprocedure
                          AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig)) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'open_ages_anon_revoked',
       CASE WHEN has_function_privilege('anon', 'public.workspace_tree_erasure_open_ages(text[], int)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'open_ages_authenticated_revoked',
       CASE WHEN has_function_privilege('authenticated', 'public.workspace_tree_erasure_open_ages(text[], int)', 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'open_ages_service_role_granted',
       CASE WHEN has_function_privilege('service_role', 'public.workspace_tree_erasure_open_ages(text[], int)', 'EXECUTE') THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'open_ages_definer_pinned_search_path',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.workspace_tree_erasure_open_ages(text[], int)'::regprocedure
                          AND p.prosecdef AND 'search_path=public, pg_temp' = ANY (p.proconfig)) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_rls_enabled',
       CASE WHEN (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.workspace_tree_erasure_requests'::regclass) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_no_policy',
       CASE WHEN EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = 'public.workspace_tree_erasure_requests'::regclass) THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_no_client_privilege',
       CASE WHEN has_table_privilege('anon', 'public.workspace_tree_erasure_requests', 'SELECT,INSERT,UPDATE,DELETE')
              OR has_table_privilege('authenticated', 'public.workspace_tree_erasure_requests', 'SELECT,INSERT,UPDATE,DELETE')
              OR has_table_privilege('service_role', 'public.workspace_tree_erasure_requests', 'SELECT,INSERT,UPDATE,DELETE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_no_foreign_key',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = 'public.workspace_tree_erasure_requests'::regclass AND k.contype = 'f') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_requests_exact_column_set',
       CASE WHEN (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                     FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_requests') = 'requested_at:timestamp with time zone:NO,workspace_id:uuid:NO' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_done_rls_enabled',
       CASE WHEN (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.workspace_tree_erasure_done'::regclass) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_done_no_policy',
       CASE WHEN EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = 'public.workspace_tree_erasure_done'::regclass) THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_done_no_client_privilege',
       CASE WHEN has_table_privilege('anon', 'public.workspace_tree_erasure_done', 'SELECT,INSERT,UPDATE,DELETE')
              OR has_table_privilege('authenticated', 'public.workspace_tree_erasure_done', 'SELECT,INSERT,UPDATE,DELETE')
              OR has_table_privilege('service_role', 'public.workspace_tree_erasure_done', 'SELECT,INSERT,UPDATE,DELETE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_done_no_foreign_key',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = 'public.workspace_tree_erasure_done'::regclass AND k.contype = 'f') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_done_exact_column_set',
       CASE WHEN (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                     FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_done') = 'done_at:timestamp with time zone:NO,host_key:text:NO,workspace_id:uuid:NO' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_counts_rls_enabled',
       CASE WHEN (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.workspace_tree_erasure_counts'::regclass) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'workspace_tree_erasure_counts_no_policy',
       CASE WHEN EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = 'public.workspace_tree_erasure_counts'::regclass) THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_counts_no_client_privilege',
       CASE WHEN has_table_privilege('anon', 'public.workspace_tree_erasure_counts', 'SELECT,INSERT,UPDATE,DELETE')
              OR has_table_privilege('authenticated', 'public.workspace_tree_erasure_counts', 'SELECT,INSERT,UPDATE,DELETE')
              OR has_table_privilege('service_role', 'public.workspace_tree_erasure_counts', 'SELECT,INSERT,UPDATE,DELETE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_counts_no_foreign_key',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = 'public.workspace_tree_erasure_counts'::regclass AND k.contype = 'f') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'workspace_tree_erasure_counts_exact_column_set',
       CASE WHEN (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                     FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_counts') = 'bucket:text:NO,count:bigint:NO,month:date:NO' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'check_workspace_tree_erasure_done_host_key_check_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_done'::regclass AND k.conname = 'workspace_tree_erasure_done_host_key_check' AND k.contype = 'c')
                 = 'CHECK ((host_key ~ ''^web-[0-9]+$''::text))' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'check_workspace_tree_erasure_counts_bucket_check_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_counts'::regclass AND k.conname = 'workspace_tree_erasure_counts_bucket_check' AND k.contype = 'c')
                 = 'CHECK ((bucket = ANY (ARRAY[''lt_1h''::text, ''lt_24h''::text, ''lt_7d''::text, ''lt_20d''::text, ''ge_20d''::text])))' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'check_workspace_tree_erasure_counts_count_check_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_counts'::regclass AND k.conname = 'workspace_tree_erasure_counts_count_check' AND k.contype = 'c')
                 = 'CHECK ((count >= 0))' THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'check_workspace_tree_erasure_counts_month_check_exact',
       CASE WHEN (SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k
                   WHERE k.conrelid = 'public.workspace_tree_erasure_counts'::regclass AND k.conname = 'workspace_tree_erasure_counts_month_check' AND k.contype = 'c')
                 = 'CHECK ((EXTRACT(day FROM month) = (1)::numeric))' THEN 0 ELSE 1 END::int;
