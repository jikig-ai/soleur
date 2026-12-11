-- verify/198_approval_request_vend_surfaces.sql
-- Runtime catalog sentinel for migration 198 (#11637 PR-3a): the credential vend approval surfaces. The migration-shape
-- test (test/supabase-migrations/198-approval-request-vend-surfaces.test.ts) asserts the SQL TEXT; this asserts the
-- LIVE catalog after apply. Each row returns bad=1 on a drift; run-verify.sh fails the deploy if any bad=1 (precedent:
-- verify/189). The decide_approval grant and definer rows are in verify/180, which finds the one function by name; the
-- signature pins live here only, through to_regprocedure, so a missing function reads bad=1, never an ERROR (CTO F61). A
-- rollback PR deletes this file (198 down header).
--
-- Invariants: exactly one decide_approval exists (the two-argument one is gone); create_vend_approval_request is
-- SECURITY DEFINER with search_path pinned to public, pg_temp, has no tool-name argument (CTO F56) and EXECUTE-able by
-- service_role ONLY; it re-checks AP431 after its INSERT (CTO F55); both new columns exist; the shown-hash
-- format CHECK and the vend shown-hash CHECK exist, are validated, and the vend CHECK keeps its IS NOT NULL conjunct;
-- create_approval_request refuses the vend name; the vend RPC raises AP431; decide_approval raises AP409.

SELECT 'decide_approval_exactly_one' AS check_name,
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public' AND p.proname = 'decide_approval') = 1
             AND to_regprocedure('public.decide_approval(uuid, text, text)') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'decide_approval_refuses_unshown_vend_approve',
       CASE WHEN (SELECT prosrc LIKE '%AP409%' AND prosrc LIKE '%p_shown_action_sha256 <> v_row.action_sha256%' FROM pg_proc WHERE oid = to_regprocedure('public.decide_approval(uuid, text, text)')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'create_vend_approval_request_exactly_one',
       CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public' AND p.proname = 'create_vend_approval_request') = 1
             AND to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)') IS NOT NULL
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'create_vend_approval_request_is_definer',
       CASE WHEN (SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'create_vend_approval_request_search_path_pinned',
       CASE WHEN (SELECT proconfig IS NOT NULL AND EXISTS (SELECT 1 FROM unnest(proconfig) c WHERE c = 'search_path=public, pg_temp') FROM pg_proc WHERE oid = to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'create_vend_approval_request_public_revoked',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) a WHERE p.oid = to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)') AND a.grantee = 0 AND a.privilege_type = 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'create_vend_approval_request_anon_revoked',
       CASE WHEN has_function_privilege('anon', to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)'), 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'create_vend_approval_request_authenticated_revoked',
       CASE WHEN has_function_privilege('authenticated', to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)'), 'EXECUTE') THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'create_vend_approval_request_service_role_granted',
       CASE WHEN has_function_privilege('service_role', to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)'), 'EXECUTE') THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'create_vend_approval_request_refuses_user_identity_inserts_vend_rechecks_deny',
       CASE WHEN (SELECT prosrc LIKE '%auth.uid() IS NOT NULL%' AND prosrc NOT LIKE '%p_tool_name%' AND prosrc LIKE '%p_conversation_id, ''mcp__soleur_platform__credential_vend'', p_action_sha256%' AND prosrc LIKE '%AP431%INSERT INTO public.approval_request%AP431%' FROM pg_proc WHERE oid = to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'create_approval_request_refuses_vend',
       CASE WHEN (SELECT prosrc LIKE '%IF p_tool_name = ''mcp__soleur_platform__credential_vend'' THEN%' FROM pg_proc WHERE oid = to_regprocedure('public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer)')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'approval_request_198_columns_exist',
       CASE WHEN (SELECT count(*) FROM information_schema.columns
                   WHERE table_schema = 'public' AND table_name = 'approval_request'
                     AND ((column_name = 'shown_action_sha256' AND data_type = 'text')
                          OR (column_name = 'notify_sent_at' AND data_type = 'timestamp with time zone'))) = 2
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'approval_request_198_checks_validated',
       CASE WHEN (SELECT count(*) FROM pg_constraint
                   WHERE conrelid = 'public.approval_request'::regclass
                     AND contype = 'c'
                     AND convalidated
                     AND conname IN ('approval_request_shown_action_sha256_format', 'approval_request_vend_shown_hash_check')) = 2
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'approval_request_vend_shown_hash_check_keeps_not_null_conjunct',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint
                          WHERE conrelid = 'public.approval_request'::regclass
                            AND contype = 'c'
                            AND conname = 'approval_request_vend_shown_hash_check'
                            AND pg_get_constraintdef(oid) LIKE '%shown_action_sha256 IS NOT NULL%'
                            AND pg_get_constraintdef(oid) LIKE '%shown_action_sha256 = action_sha256%')
            THEN 0 ELSE 1 END::int;
