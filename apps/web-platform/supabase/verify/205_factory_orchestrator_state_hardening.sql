-- verify/205_factory_orchestrator_state_hardening.sql
-- Runtime catalog sentinel for migration 205 (Ref #14038, Ref #14053, PA-42):
-- verifies the 3 hardening indexes, factory_can_erase_tenant(text) posture, and
-- key review-hardening invariants on the replaced migration-204 RPC bodies.
-- Each row returns bad=1 on drift; run-verify.sh fails deploy on bad=1.

SELECT 'factory_205_indexes_exist' AS check_name,
       CASE WHEN to_regclass('public.factory_action_intents_approval_id_idx') IS NOT NULL
             AND to_regclass('public.factory_runs_tenant_active_created_idx') IS NOT NULL
             AND to_regclass('public.factory_approvals_terminal_updated_at_idx') IS NOT NULL
             AND to_regclass('public.factory_approvals_active_expires_at_idx') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'factory_can_erase_tenant_posture',
       CASE WHEN EXISTS (
              SELECT 1
                FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.factory_can_erase_tenant(text)')
                 AND p.prosecdef = true
                 AND p.provolatile = 's'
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
            )
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'factory_205_rpc_hardening_guards',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.factory_consume_approval_and_create_intent(jsonb)')
                 AND strpos(p.prosrc, 'approval_action_type_mismatch') > 0
                 AND strpos(p.prosrc, 'IS DISTINCT FROM') > 0
            )
             AND EXISTS (
              SELECT 1 FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.factory_transition_run(text, integer, jsonb)')
                 AND strpos(p.prosrc, 'run_already_terminal') > 0
            )
             AND EXISTS (
              SELECT 1 FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.factory_export_user_state(text)')
                 AND strpos(p.prosrc, 'v_is_solo_workspace') > 0
                 AND strpos(p.prosrc, 'sha256') > 0
            )
             AND EXISTS (
              SELECT 1 FROM pg_proc p
               WHERE p.oid = to_regprocedure('public.purge_expired_factory_orchestrator_state(integer)')
                 AND strpos(p.prosrc, 'expires_at < v_cutoff') > 0
                 AND strpos(p.prosrc, 'v_batch_limit') > 0
            )
            THEN 0 ELSE 1 END::int;
