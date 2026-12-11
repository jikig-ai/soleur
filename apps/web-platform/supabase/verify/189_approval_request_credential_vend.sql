-- verify/189_approval_request_credential_vend.sql
-- Runtime catalog sentinel for migration 189 (#11637 PR-1): the approval_request.tool_name CHECK admits the credential
-- broker's vend name. The migration-shape test (test/supabase-migrations/189-approval-request-credential-vend.test.ts)
-- asserts the SQL TEXT; this asserts the LIVE catalog after apply. Each row returns bad=1 on a drift; run-verify.sh
-- fails the deploy if any bad=1 (precedent: verify/180).
--
-- Invariants: exactly one CHECK on approval_request references tool_name (a second one would keep refusing the vend
-- name or narrow the set); it is the named approval_request_tool_name_check; it is validated (not left NOT VALID);
-- its definition mentions all nine names. That last row is a superset check on purpose: this file runs on every release, so
-- pinning exactly nine would block the release that adds a tenth name. Exactly nine is the up file's own text.
-- Migration 198's approval_request_vend_shown_hash_check also names tool_name (it scopes the shown-hash rule to vend rows;
-- it does not restrict the name set), so the count row excludes it by name.

SELECT 'approval_request_exactly_one_tool_name_check' AS check_name,
       CASE WHEN (SELECT count(*) FROM pg_constraint
                   WHERE conrelid = 'public.approval_request'::regclass
                     AND contype = 'c'
                     AND conname <> 'approval_request_vend_shown_hash_check'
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
SELECT 'approval_request_tool_name_check_admits_all_nine',
       CASE WHEN (SELECT count(*)
                    FROM pg_constraint p
                   CROSS JOIN unnest(ARRAY[
                     'mcp__soleur_platform__email_send',
                     'mcp__soleur_platform__email_reply',
                     'mcp__soleur_platform__email_suppress',
                     'mcp__soleur_platform__github_push_branch',
                     'mcp__soleur_platform__create_pull_request',
                     'mcp__soleur_platform__github_trigger_workflow',
                     'mcp__soleur_platform__kb_share_create',
                     'mcp__soleur_platform__workspace_set_autonomous',
                     'mcp__soleur_platform__credential_vend'
                   ]) AS n(tool)
                   WHERE p.conrelid = 'public.approval_request'::regclass
                     AND p.contype = 'c'
                     AND p.conname = 'approval_request_tool_name_check'
                     AND strpos(pg_get_constraintdef(p.oid), quote_literal(n.tool)) > 0) = 9
            THEN 0 ELSE 1 END::int;
