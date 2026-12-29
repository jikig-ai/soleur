-- verify/202_credential_broker_b1_b11_stores.sql
-- Runtime catalog sentinel for migration 202 (#11637 PR-3c, PA-43): B-1 workspaces, B-1 personnel,
-- B-11 notices, RLS/grant posture, membership trigger, eight service_role-only SECURITY DEFINER RPCs,
-- and daily pg_cron retention schedule. Each row returns bad=1 on drift; run-verify.sh fails deploy on bad=1.

SELECT 'b1_workspaces_table_and_columns' AS check_name,
       CASE WHEN to_regclass('public.credential_broker_b1_workspaces') IS NOT NULL
             AND (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                    FROM information_schema.columns
                   WHERE table_schema = 'public' AND table_name = 'credential_broker_b1_workspaces')
                 = 'added_at:timestamp with time zone:NO,allowed_repositories:ARRAY:NO,workspace_id:uuid:NO'
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'b1_personnel_table_and_columns',
       CASE WHEN to_regclass('public.credential_broker_b1_personnel') IS NOT NULL
             AND (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                    FROM information_schema.columns
                   WHERE table_schema = 'public' AND table_name = 'credential_broker_b1_personnel')
                 = 'added_at:timestamp with time zone:NO,user_id:uuid:NO'
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b11_notices_table_and_columns',
       CASE WHEN to_regclass('public.credential_broker_b11_notices') IS NOT NULL
             AND (SELECT string_agg(column_name || ':' || data_type || ':' || is_nullable, ',' ORDER BY column_name)
                    FROM information_schema.columns
                   WHERE table_schema = 'public' AND table_name = 'credential_broker_b11_notices')
                 = 'member_left_at:timestamp with time zone:YES,notice_version:text:NO,recorded_at:timestamp with time zone:NO,user_id:uuid:NO,workspace_id:uuid:NO'
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_b11_rls_enabled_never_forced',
       CASE WHEN (SELECT count(*)
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public'
                     AND c.relname IN ('credential_broker_b1_workspaces', 'credential_broker_b1_personnel', 'credential_broker_b11_notices')
                     AND c.relrowsecurity = true
                     AND c.relforcerowsecurity = false) = 3
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_b11_zero_policies',
       CASE WHEN (SELECT count(*)
                    FROM pg_policies
                   WHERE schemaname = 'public'
                     AND tablename IN ('credential_broker_b1_workspaces', 'credential_broker_b1_personnel', 'credential_broker_b11_notices')) = 0
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_b11_no_anon_or_authenticated_table_grants',
       CASE WHEN EXISTS (
              SELECT 1
                FROM unnest(ARRAY[
                  'public.credential_broker_b1_workspaces',
                  'public.credential_broker_b1_personnel',
                  'public.credential_broker_b11_notices'
                ]) AS t(rel)
                CROSS JOIN unnest(ARRAY['anon', 'authenticated']) AS r(role)
                CROSS JOIN unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) AS p(priv)
               WHERE has_table_privilege(r.role, t.rel, p.priv)
            )
            THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'b1_workspaces_zero_service_role_table_grants',
       CASE WHEN EXISTS (
              SELECT 1
                FROM unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) AS p(priv)
               WHERE has_table_privilege('service_role', 'public.credential_broker_b1_workspaces', p.priv)
            )
            THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'b1_personnel_service_role_select_only',
       CASE WHEN has_table_privilege('service_role', 'public.credential_broker_b1_personnel', 'SELECT')
             AND NOT has_table_privilege('service_role', 'public.credential_broker_b1_personnel', 'INSERT')
             AND NOT has_table_privilege('service_role', 'public.credential_broker_b1_personnel', 'UPDATE')
             AND NOT has_table_privilege('service_role', 'public.credential_broker_b1_personnel', 'DELETE')
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b11_notices_service_role_select_only',
       CASE WHEN has_table_privilege('service_role', 'public.credential_broker_b11_notices', 'SELECT')
             AND NOT has_table_privilege('service_role', 'public.credential_broker_b11_notices', 'INSERT')
             AND NOT has_table_privilege('service_role', 'public.credential_broker_b11_notices', 'UPDATE')
             AND NOT has_table_privilege('service_role', 'public.credential_broker_b11_notices', 'DELETE')
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b11_notices_purge_partial_index_exists',
       CASE WHEN to_regclass('public.credential_broker_b11_notices_purge_idx') IS NOT NULL
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_b11_on_delete_cascade_fks',
       CASE WHEN (SELECT count(*)
                    FROM pg_constraint
                   WHERE contype = 'f'
                     AND confdeltype = 'c'
                     AND conrelid IN (
                       to_regclass('public.credential_broker_b1_workspaces'),
                       to_regclass('public.credential_broker_b1_personnel'),
                       to_regclass('public.credential_broker_b11_notices')
                     )) = 4
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_b11_check_constraints_validated',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_constraint
               WHERE conrelid = to_regclass('public.credential_broker_b1_workspaces')
                 AND contype = 'c'
                 AND convalidated
                 AND strpos(pg_get_constraintdef(oid), 'credential_broker_repos_valid') > 0
            ) AND EXISTS (
              SELECT 1 FROM pg_constraint
               WHERE conrelid = to_regclass('public.credential_broker_b11_notices')
                 AND contype = 'c'
                 AND convalidated
                 AND strpos(pg_get_constraintdef(oid), '^b11-v[0-9]+(\.[0-9]+)?$') > 0
            )
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b11_sync_membership_trigger_and_fn',
       CASE WHEN EXISTS (
              SELECT 1
                FROM pg_trigger tg
                JOIN pg_proc p ON p.oid = tg.tgfoid
               WHERE tg.tgrelid = to_regclass('public.workspace_members')
                 AND tg.tgname = 'credential_broker_b11_sync_membership'
                 AND NOT tg.tgisinternal
                 AND p.prosecdef = true
                 AND p.proconfig IS NOT NULL
                 AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c = 'search_path=public, pg_temp')
            )
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_b11_rpcs_definer_search_path_and_service_only',
       CASE WHEN (
              SELECT count(*)
                FROM unnest(ARRAY[
                  'public.check_credential_broker_b1_admission(uuid, uuid, text[], text)',
                  'public.upsert_credential_broker_b1_workspace(uuid, text[])',
                  'public.remove_credential_broker_b1_workspace(uuid)',
                  'public.add_credential_broker_b1_personnel(uuid)',
                  'public.remove_credential_broker_b1_personnel(uuid)',
                  'public.record_credential_broker_b11_notice(uuid, uuid, text)',
                  'public.erase_credential_broker_b1_b11_user(uuid)',
                  'public.purge_credential_broker_b11_notices()'
                ]) AS fn(sig)
                JOIN pg_proc p ON p.oid = to_regprocedure(fn.sig)
               WHERE p.prosecdef = true
                 AND p.proconfig IS NOT NULL
                 AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c = 'search_path=public, pg_temp')
                 AND strpos(p.prosrc, 'auth.uid() IS NOT NULL') > 0
                 AND NOT EXISTS (
                   SELECT 1 FROM aclexplode(p.proacl) a
                    WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
                 )
                 AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                 AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                 AND has_function_privilege('service_role', p.oid, 'EXECUTE')
            ) = 8
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b11_retention_cron_scheduled',
       CASE WHEN EXISTS (
              SELECT 1 FROM cron.job
               WHERE jobname = 'credential_broker_b11_retention_purge'
                 AND schedule = '0 4 * * *'
                 AND active = true
                 AND command LIKE '%purge_credential_broker_b11_notices%'
            ) THEN 0 ELSE 1 END::int;
