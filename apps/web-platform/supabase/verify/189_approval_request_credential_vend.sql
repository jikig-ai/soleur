-- verify/189_approval_request_credential_vend.sql
-- Runtime catalog sentinel for migration 189 (#11637 PR-1): the approval_request.tool_name CHECK admits the credential
-- broker's vend name. The migration-shape test (test/supabase-migrations/189-approval-request-credential-vend.test.ts)
-- asserts the SQL TEXT; this asserts the LIVE catalog after apply. Each row returns bad=1 on a drift; run-verify.sh
-- fails the deploy if any bad=1 (precedent: verify/180).
--
-- Invariants: exactly one CHECK on approval_request references tool_name (a second one would keep refusing the vend
-- name or narrow the set); it is the named approval_request_tool_name_check; it is validated (not left NOT VALID);
-- its definition admits mcp__soleur_platform__credential_vend.

SELECT 'approval_request_exactly_one_tool_name_check' AS check_name,
       CASE WHEN (SELECT count(*) FROM pg_constraint
                   WHERE conrelid = 'public.approval_request'::regclass
                     AND contype = 'c'
                     AND pg_get_constraintdef(oid) ~ '\ytool_name\y') = 1
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'approval_request_tool_name_check_named',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint
                          WHERE conrelid = 'public.approval_request'::regclass
                            AND contype = 'c'
                            AND conname = 'approval_request_tool_name_check'
                            AND pg_get_constraintdef(oid) ~ '\ytool_name\y')
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'approval_request_tool_name_check_validated',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint
                          WHERE conrelid = 'public.approval_request'::regclass
                            AND contype = 'c'
                            AND conname = 'approval_request_tool_name_check'
                            AND convalidated)
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'approval_request_tool_name_check_admits_credential_vend',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint
                          WHERE conrelid = 'public.approval_request'::regclass
                            AND contype = 'c'
                            AND conname = 'approval_request_tool_name_check'
                            AND strpos(pg_get_constraintdef(oid), '''mcp__soleur_platform__credential_vend''') > 0)
            THEN 0 ELSE 1 END::int;
