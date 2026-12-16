-- verify/206_factory_orchestrator_state_index_hardening.sql
-- Runtime catalog sentinel for migration 206 (Ref #14038, Ref #14053, PA-42):
-- verifies factory_approvals_active_expires_at_idx and index-backed RPC bodies.
-- Each row returns bad=1 on drift; run-verify.sh fails deploy on bad=1.

SELECT 'factory_206_index_exists' AS check_name,
       CASE WHEN to_regclass('public.factory_approvals_active_expires_at_idx') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'factory_206_rpc_index_hardening',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.factory_erase_tenant_state(text, text, boolean)')
                 AND p.prosecdef = true
                 AND p.proconfig IS NOT NULL
                 AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c = 'search_path=public, pg_temp')
                 AND strpos(p.prosrc, 'auth.uid() IS NOT NULL') > 0
                 AND strpos(p.prosrc, 'a.requested_by = v_user_id') > 0
                 AND strpos(p.prosrc, 'lower(coalesce(a.requested_by') = 0
                 AND NOT EXISTS (
                   SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
                    WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
                 )
                 AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                 AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                 AND has_function_privilege('service_role', p.oid, 'EXECUTE')
            )
             AND EXISTS (
              SELECT 1 FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.factory_export_user_state(text)')
                 AND p.prosecdef = true
                 AND p.provolatile = 's'
                 AND strpos(p.prosrc, 'a.requested_by = v_user_id') > 0
                 AND strpos(p.prosrc, 'lower(coalesce(a.requested_by') = 0
            )
             AND EXISTS (
              SELECT 1 FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.purge_expired_factory_orchestrator_state(integer)')
                 AND p.prosecdef = true
                 AND strpos(p.prosrc, 'UNION') > 0
                 AND strpos(p.prosrc, 'JOIN public.factory_approvals a2') > 0
                 AND strpos(p.prosrc, 'OR EXISTS') = 0
            )
            THEN 0 ELSE 1 END::int;
