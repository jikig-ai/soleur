-- verify/214_approval_request_vend_used_before.sql
-- Runtime catalog sentinel for migration 214 (#13618, #11637): the live create_vend_approval_request answers `used_before`.
-- The shape test (test/supabase-migrations/214-approval-request-vend-used-before.test.ts) asserts the SQL TEXT; this asserts
-- the LIVE catalog after apply. Each row returns bad=1 on a drift; run-verify.sh fails the deploy if any bad=1. Definer,
-- search_path, grants, the vend name and the second deny check stay with verify/198 (CREATE OR REPLACE keeps the oid). The
-- function is resolved with to_regprocedure, so a missing function reads bad=1, never an ERROR. The change is pinned by ONE
-- ordered LIKE over the body: the four conditions of the EXISTS, its close right after the last one, then at once the RETURN
-- with the key, so neither an added condition nor a later assignment of v_used matches. `_` is LIKE's any-one-character
-- wildcard: it stands for the line breaks here, and is harmless in the names. A rollback PR that runs the 214 down deletes this file
-- (apps/web-platform/docs/migration-rollback.md, section "Approval-request migrations (180, 189, 198, 199)").

SELECT 'create_vend_approval_request_exists' AS check_name,
       CASE WHEN to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)') IS NOT NULL THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'create_vend_approval_request_answers_used_before',
       CASE WHEN (SELECT prosrc LIKE '%v_used := EXISTS (%conversation_id = p_conversation_id%action_sha256 = p_action_sha256%tool_name = ''mcp__soleur_platform__credential_vend''%status = ''consumed''_  );__  RETURN jsonb_build_object(%''used_before'', v_used);%'
                    FROM pg_proc WHERE oid = to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)')) THEN 0 ELSE 1 END::int;
