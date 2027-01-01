-- verify/217_erasure_calls_index_support.sql
-- Runtime catalog sentinel for migration 217 (#14845). Each row returns bad=1 on a drift. Normal releases skip the verify
-- job (#9471), so run it by hand with run-verify.sh, on dev after the first apply and on production after the release.
--
-- The index definition is compared, not only its name: CREATE INDEX IF NOT EXISTS also passes on a same-named index over
-- other columns.

SELECT 'organizations_owner_user_id_idx_valid' AS check_name,
       COALESCE((SELECT CASE WHEN i.indisvalid
                              AND pg_get_indexdef(i.indexrelid) = 'CREATE INDEX organizations_owner_user_id_idx ON public.organizations USING btree (owner_user_id) WHERE (owner_user_id IS NOT NULL)'
                             THEN 0 ELSE 1 END
                   FROM pg_index i
                  WHERE i.indexrelid = to_regclass('public.organizations_owner_user_id_idx')), 1)::int AS bad
UNION ALL
SELECT 'workspaces_organization_id_idx_valid',
       COALESCE((SELECT CASE WHEN i.indisvalid
                              AND pg_get_indexdef(i.indexrelid) = 'CREATE INDEX workspaces_organization_id_idx ON public.workspaces USING btree (organization_id)'
                             THEN 0 ELSE 1 END
                   FROM pg_index i
                  WHERE i.indexrelid = to_regclass('public.workspaces_organization_id_idx')), 1)::int
UNION ALL
SELECT 'anonymise_agent_engine_data_no_or_exists',
       COALESCE((SELECT CASE WHEN regexp_replace(p.prosrc, '--[^\n]*', '', 'g') !~* '\mor\M[\s(]*(not\M[\s(]*)?exists\M' THEN 0 ELSE 1 END
                   FROM pg_proc p
                  WHERE p.oid = to_regprocedure('public.anonymise_agent_engine_data(uuid)')), 1)::int;
