-- verify/209_opencode_customer_authorization.sql
-- Runtime catalog sentinel for migration 209 (W42/W44). Each row returns bad=0 on match, bad=1 on drift.

SELECT 'mig209_tables_exist' AS check_name,
       CASE WHEN to_regclass('public.customer_authorization_grants') IS NOT NULL
             AND to_regclass('public.customer_authorization_events') IS NOT NULL
             AND to_regclass('public.customer_authorization_receipts') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'mig209_rls_enabled_never_forced',
       CASE WHEN (SELECT count(*)
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public'
                     AND c.relname IN (
                       'customer_authorization_grants',
                       'customer_authorization_events',
                       'customer_authorization_receipts'
                     )
                     AND c.relrowsecurity = true
                     AND c.relforcerowsecurity = false) = 3
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig209_fks_to_207_and_208',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_constraint
               WHERE conrelid = to_regclass('public.customer_authorization_grants')
                 AND contype = 'f'
                 AND confrelid = to_regclass('public.api_key_versions')
            ) AND EXISTS (
              SELECT 1 FROM pg_constraint
               WHERE conrelid = to_regclass('public.customer_authorization_grants')
                 AND contype = 'f'
                 AND confrelid = to_regclass('public.opencode_residency_policies')
            )
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig209_rpcs_service_role_only',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'issue_customer_authorization_grant',
                       'record_customer_inference_instruction',
                       'withdraw_customer_authorization_grant',
                       'anonymise_opencode_customer_authorization'
                     )
                     AND p.prosecdef = true
                     AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                     AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                     AND has_function_privilege('service_role', p.oid, 'EXECUTE')) = 4
            THEN 0 ELSE 1 END::int;
