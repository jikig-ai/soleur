-- verify/204_factory_orchestrator_state.sql
-- Runtime catalog sentinel for migration 204 (Ref #14038, Ref #14053, PA-42):
-- factory_runs, factory_approvals, factory_action_intents, RLS/grant posture,
-- validated CHECK/FK constraints, indexes, and twelve service_role-only SECURITY DEFINER RPCs.
-- Each row returns bad=1 on drift; run-verify.sh fails deploy on bad=1.

SELECT 'factory_tables_exist' AS check_name,
       CASE WHEN to_regclass('public.factory_runs') IS NOT NULL
             AND to_regclass('public.factory_approvals') IS NOT NULL
             AND to_regclass('public.factory_action_intents') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'factory_rls_enabled_never_forced',
       CASE WHEN (SELECT count(*)
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public'
                     AND c.relname IN ('factory_runs', 'factory_approvals', 'factory_action_intents')
                     AND c.relrowsecurity = true
                     AND c.relforcerowsecurity = false) = 3
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'factory_zero_policies',
       CASE WHEN (SELECT count(*)
                    FROM pg_policies
                   WHERE schemaname = 'public'
                     AND tablename IN ('factory_runs', 'factory_approvals', 'factory_action_intents')) = 0
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'factory_zero_api_role_table_grants',
       CASE WHEN EXISTS (
              SELECT 1
                FROM unnest(ARRAY[
                  'public.factory_runs',
                  'public.factory_approvals',
                  'public.factory_action_intents'
                ]) AS t(rel)
                CROSS JOIN unnest(ARRAY['anon', 'authenticated', 'service_role']) AS r(role)
                CROSS JOIN unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) AS p(priv)
               WHERE has_table_privilege(r.role, t.rel, p.priv)
            )
            THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'factory_pairing_checks_validated',
       CASE WHEN (SELECT count(*)
                    FROM pg_constraint
                   WHERE conrelid IN (
                     to_regclass('public.factory_runs'),
                     to_regclass('public.factory_approvals'),
                     to_regclass('public.factory_action_intents')
                   )
                     AND contype = 'c'
                     AND convalidated = true
                     AND conname IN (
                       'factory_runs_terminal_at_pairing_chk',
                       'factory_approvals_expires_after_created_chk',
                       'factory_approvals_consumed_pairing_chk',
                       'factory_approvals_revoked_status_chk',
                       'factory_approvals_head_sha_required_chk',
                       'factory_action_intents_terminal_at_pairing_chk'
                     )) = 6
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'factory_indexes_exist',
       CASE WHEN to_regclass('public.factory_runs_tenant_status_idx') IS NOT NULL
             AND to_regclass('public.factory_runs_terminal_at_idx') IS NOT NULL
             AND to_regclass('public.factory_approvals_run_type_status_idx') IS NOT NULL
             AND to_regclass('public.factory_approvals_tenant_idx') IS NOT NULL
             AND to_regclass('public.factory_approvals_requested_by_idx') IS NOT NULL
             AND to_regclass('public.factory_approvals_approved_by_idx') IS NOT NULL
             AND to_regclass('public.factory_action_intents_run_status_idx') IS NOT NULL
             AND to_regclass('public.factory_action_intents_tenant_idx') IS NOT NULL
             AND to_regclass('public.factory_action_intents_terminal_at_idx') IS NOT NULL
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'factory_rpcs_definer_search_path_and_service_only',
       CASE WHEN (
              SELECT count(*)
                FROM unnest(ARRAY[
                  'public.factory_get_run(text)',
                  'public.factory_create_run(jsonb)',
                  'public.factory_transition_run(text, integer, jsonb)',
                  'public.factory_list_active_runs_by_tenant(text, integer)',
                  'public.factory_create_approval(jsonb)',
                  'public.factory_decide_approval(text, text, text, timestamptz)',
                  'public.factory_invalidate_approvals_on_head_sha_change(text, text, timestamptz)',
                  'public.factory_consume_approval_and_create_intent(jsonb)',
                  'public.factory_transition_action_intent(text, text, bigint, bigint)',
                  'public.factory_erase_tenant_state(text, text, boolean)',
                  'public.factory_export_user_state(text)',
                  'public.purge_expired_factory_orchestrator_state(integer)'
                ]) AS fn(sig)
                JOIN pg_proc p ON p.oid = to_regprocedure(fn.sig)
               WHERE p.prosecdef = true
                 AND p.proconfig IS NOT NULL
                 AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c = 'search_path=public, pg_temp')
                 AND strpos(p.prosrc, 'auth.uid() IS NOT NULL') > 0
                 AND NOT EXISTS (
                   SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
                    WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
                 )
                 AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                 AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                 AND has_function_privilege('service_role', p.oid, 'EXECUTE')
            ) = 12
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'factory_read_rpcs_are_stable',
       CASE WHEN (
              SELECT count(*)
                FROM unnest(ARRAY[
                  'public.factory_get_run(text)',
                  'public.factory_list_active_runs_by_tenant(text, integer)',
                  'public.factory_export_user_state(text)'
                ]) AS fn(sig)
                JOIN pg_proc p ON p.oid = to_regprocedure(fn.sig)
               WHERE p.provolatile = 's'
            ) = 3
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'factory_purge_rpc_granted_to_postgres',
       CASE WHEN EXISTS (
              SELECT 1
                FROM pg_proc p
                CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
               WHERE p.oid = to_regprocedure('public.purge_expired_factory_orchestrator_state(integer)')
                 AND a.grantee = 'postgres'::regrole
                 AND a.privilege_type = 'EXECUTE'
            )
            THEN 0 ELSE 1 END::int;
