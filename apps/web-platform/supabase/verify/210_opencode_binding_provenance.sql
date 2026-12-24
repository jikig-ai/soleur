-- verify/210_opencode_binding_provenance.sql
-- Runtime catalog sentinel for migration 210 (W07/W19/W44). Each row returns bad=0 on match, bad=1 on drift.

SELECT 'mig210_binding_columns_exist' AS check_name,
       CASE WHEN (SELECT count(*)
                    FROM information_schema.columns
                   WHERE table_schema = 'public'
                     AND table_name = 'agent_engine_runs'
                     AND column_name IN (
                       'binding',
                       'binding_schema_version',
                       'binding_digest',
                       'residency_policy_id',
                       'authorization_grant_id'
                     )) = 5
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'mig210_projection_columns_and_index_exist',
       CASE WHEN (SELECT count(*)
                    FROM information_schema.columns
                   WHERE table_schema = 'public'
                     AND table_name = 'agent_engine_events'
                     AND column_name IN (
                       'attempt_id',
                       'reservation_id',
                       'usage_event_id',
                       'projection_schema_version',
                       'payload_sha256'
                     )) = 5
             AND to_regclass('public.agent_engine_events_projection_idempotency_uniq') IS NOT NULL
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig210_v2_rpcs_and_legacy_rpcs_coexist',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'bind_agent_engine_run',
                       'bind_agent_engine_run_v2',
                       'append_agent_engine_event',
                       'append_agent_engine_event_v2'
                     )
                     AND p.prosecdef = true
                     AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')) = 4
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig210_v2_rpcs_service_role_only',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'bind_agent_engine_run_v2',
                       'append_agent_engine_event_v2'
                     )
                     AND p.prosecdef = true
                     AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                     AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                     AND has_function_privilege('service_role', p.oid, 'EXECUTE')) = 2
            THEN 0 ELSE 1 END::int;
