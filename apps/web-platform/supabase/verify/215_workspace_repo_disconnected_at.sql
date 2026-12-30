-- verify/215_workspace_repo_disconnected_at.sql
-- Runtime catalog sentinel for migration 215 (#14806). Each row returns bad=1 on a drift. Like verify/187 and verify/188,
-- the release pipeline does not run this file today (trackers #9825 and #9471): run it by hand with run-verify.sh. The
-- behaviour is proven by test/rls-fuzz/workspace-repo-disconnected-at.integration.test.ts in the RLS authz fuzz workflow.

SELECT 'repo_disconnected_at_present' AS check_name,
       CASE WHEN EXISTS (SELECT 1 FROM information_schema.columns
                          WHERE table_schema = 'public' AND table_name = 'workspaces'
                            AND column_name = 'repo_disconnected_at'
                            AND data_type = 'timestamp with time zone')
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'repo_disconnected_at_authenticated_no_select',
       CASE WHEN EXISTS (SELECT 1 FROM pg_attribute
                          WHERE attrelid = 'public.workspaces'::regclass AND attname = 'repo_disconnected_at'
                            AND NOT attisdropped
                            AND has_column_privilege('authenticated', attrelid, attnum, 'SELECT'))
            THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'stamp_trigger_present_and_enabled',
       CASE WHEN EXISTS (SELECT 1 FROM pg_trigger
                          WHERE tgrelid = 'public.workspaces'::regclass
                            AND tgname = 'workspaces_stamp_repo_disconnected' AND tgenabled = 'O')
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'stamp_function_not_callable',
       COALESCE((SELECT CASE WHEN has_function_privilege('anon', p.oid, 'EXECUTE')
                               OR has_function_privilege('authenticated', p.oid, 'EXECUTE')
                             THEN 1 ELSE 0 END
                   FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'stamp_workspace_repo_disconnected'), 1)::int
UNION ALL
SELECT 'anonymise_clears_repo_disconnected_at',
       COALESCE((SELECT CASE WHEN prosecdef AND prosrc LIKE '%repo_disconnected_at = NULL%'
                              AND proconfig @> ARRAY['search_path=public, pg_temp'] THEN 0 ELSE 1 END
                   FROM pg_proc WHERE oid = to_regprocedure('public.anonymise_organization_membership(uuid)')), 1)::int;
