-- verify/213_opencode_offboarding_legal_hold_hardening.sql
-- Runtime catalog sentinel for migration 213 (W38 legal-hold & revocation timestamp hardening).
-- Each row returns bad=0 on match, bad=1 on drift.

SELECT 'mig213_legal_hold_chk_forbids_layer4_confirmed' AS check_name,
       CASE WHEN EXISTS (
                   SELECT 1
                     FROM pg_constraint c
                    WHERE c.conrelid = to_regclass('public.opencode_offboarding_states')
                      AND c.conname = 'opencode_offboarding_legal_hold_chk'
                      AND pg_get_constraintdef(c.oid) LIKE '%layer4_retention_state%'
                 )
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'mig213_upsert_rpc_hardened_and_service_role_only',
       CASE WHEN EXISTS (
                   SELECT 1
                     FROM pg_proc p
                     JOIN pg_namespace n ON n.oid = p.pronamespace
                    WHERE n.nspname = 'public'
                      AND p.proname = 'upsert_opencode_offboarding_state'
                      AND p.prosecdef = true
                      AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                      AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                      AND has_function_privilege('service_role', p.oid, 'EXECUTE')
                      AND pg_get_functiondef(p.oid) LIKE '%v_effective_layer4%'
                 )
            THEN 0 ELSE 1 END::int;
