-- verify/211_opencode_request_cap_ledger.sql
-- Runtime catalog sentinel for migration 211 (W09/W44). Each row returns bad=0 on match, bad=1 on drift.

SELECT 'mig211_tables_exist' AS check_name,
       CASE WHEN to_regclass('public.opencode_budget_policies') IS NOT NULL
             AND to_regclass('public.opencode_cap_reservations') IS NOT NULL
             AND to_regclass('public.opencode_cap_events') IS NOT NULL
             AND to_regclass('public.opencode_usage_events') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'mig211_rls_enabled_never_forced',
       CASE WHEN (SELECT count(*)
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public'
                     AND c.relname IN (
                       'opencode_budget_policies',
                       'opencode_cap_reservations',
                       'opencode_cap_events',
                       'opencode_usage_events'
                     )
                     AND c.relrowsecurity = true
                     AND c.relforcerowsecurity = false) = 4
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig211_rpcs_present_and_service_role_only',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'upsert_opencode_budget_policy',
                       'reserve_opencode_cap',
                       'mark_opencode_cap_dispatched',
                       'settle_opencode_cap',
                       'release_opencode_cap',
                       'anonymise_opencode_cap_ledger'
                     )
                     AND p.prosecdef = true
                     AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                     AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                     AND has_function_privilege('service_role', p.oid, 'EXECUTE')) = 6
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig211_run_id_fks_set_null_and_usage_worm_guard',
       CASE WHEN (SELECT count(*)
                    FROM pg_constraint con
                    JOIN pg_class rel ON rel.oid = con.conrelid
                    JOIN pg_namespace ns ON ns.oid = rel.relnamespace
                   WHERE ns.nspname = 'public'
                     AND rel.relname IN ('opencode_cap_reservations', 'opencode_usage_events')
                     AND con.contype = 'f'
                     AND con.confrelid = to_regclass('public.agent_engine_runs')
                     AND con.confdeltype = 'n') = 2
             AND EXISTS (
                   SELECT 1
                     FROM pg_trigger t
                    WHERE t.tgrelid = to_regclass('public.opencode_usage_events')
                      AND t.tgname = 'opencode_usage_events_worm'
                      AND NOT t.tgisinternal
                      AND t.tgenabled <> 'D'
                      AND t.tgfoid = to_regprocedure('public.guard_opencode_usage_events_worm()')
                 )
             AND EXISTS (
                   SELECT 1
                     FROM pg_proc p
                     JOIN pg_namespace n ON n.oid = p.pronamespace
                    WHERE n.nspname = 'public'
                      AND p.proname = 'guard_opencode_usage_events_worm'
                      AND p.prosecdef = true
                      AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                      AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                      AND NOT has_function_privilege('service_role', p.oid, 'EXECUTE')
                 )
            THEN 0 ELSE 1 END::int;
