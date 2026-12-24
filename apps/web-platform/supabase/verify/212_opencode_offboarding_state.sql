-- verify/212_opencode_offboarding_state.sql
-- Runtime catalog sentinel for migration 212 (W38). Each row returns bad=0 on match, bad=1 on drift.

SELECT 'mig212_tables_exist' AS check_name,
       CASE WHEN to_regclass('public.opencode_offboarding_states') IS NOT NULL
             AND to_regclass('public.opencode_offboarding_events') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'mig212_rls_enabled_never_forced',
       CASE WHEN (SELECT count(*)
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public'
                     AND c.relname IN (
                       'opencode_offboarding_states',
                       'opencode_offboarding_events'
                     )
                     AND c.relrowsecurity = true
                     AND c.relforcerowsecurity = false) = 2
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig212_rpcs_present_and_service_role_only',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'read_opencode_workspace_presence',
                       'read_opencode_active_residency_policy',
                       'read_opencode_authorization_grants',
                       'read_opencode_cap_status',
                       'read_opencode_offboarding_state',
                       'has_active_opencode_legal_hold_for_user',
                       'upsert_opencode_offboarding_state',
                       'set_opencode_legal_hold',
                       'anonymise_opencode_all_with_legal_hold_guard'
                     )
                     AND p.prosecdef = true
                     AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                     AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                     AND has_function_privilege('service_role', p.oid, 'EXECUTE')) = 9
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig212_stable_read_rpcs_volatile_contract',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'read_opencode_workspace_presence',
                       'read_opencode_active_residency_policy',
                       'read_opencode_authorization_grants',
                       'read_opencode_cap_status',
                       'read_opencode_offboarding_state',
                       'has_active_opencode_legal_hold_for_user'
                     )
                     AND p.provolatile = 's') = 6
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig212_worm_guard_present',
       CASE WHEN EXISTS (
                   SELECT 1
                     FROM pg_trigger t
                    WHERE t.tgrelid = to_regclass('public.opencode_offboarding_events')
                      AND t.tgname = 'opencode_offboarding_events_worm'
                      AND NOT t.tgisinternal
                      AND t.tgenabled <> 'D'
                      AND t.tgfoid = to_regprocedure('public.guard_opencode_offboarding_events_worm()')
                 )
             AND EXISTS (
                   SELECT 1
                     FROM pg_proc p
                     JOIN pg_namespace n ON n.oid = p.pronamespace
                    WHERE n.nspname = 'public'
                      AND p.proname = 'guard_opencode_offboarding_events_worm'
                      AND p.prosecdef = true
                      AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                      AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                      AND NOT has_function_privilege('service_role', p.oid, 'EXECUTE')
                 )
            THEN 0 ELSE 1 END::int;
