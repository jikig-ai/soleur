-- 217_erasure_calls_index_support.sql
-- #14845, #15031 (epic #11556): two account-erasure calls stop scanning organizations and
-- workspaces.
--
-- 1. anonymise_agent_engine_data: the definition of 138, byte for byte (test/supabase-migrations/anonymise-scan-shape.test.ts
--    compares them). No other migration on main defines it, so a database that follows main already has this body. The
--    shared dev project does not: it has the body of an unmerged branch (draft PR 9051, its 219 and 228), applied by that
--    branch's own CI. That body finds workspaces with two OR-ed EXISTS tests and so visits every row of the table on each
--    call. Measured on dev, 2027-01-01, about 600,000 rows: 6.7 s on the first call, 0.6 s on the next, against the 8 s
--    API limit (57014).
--    WHOEVER REPLACES THIS FUNCTION NEXT: that branch also creates agent_engine_recovery_checkpoints. Its body deletes the
--    erased user's checkpoints and locks workspace, run and checkpoint in that order. This body does not, because the
--    table is not on main. The migration that brings the table to main must carry that DELETE and those locks, or an
--    erased user's checkpoints stay behind: once created_by is NULL no later call can find them. Until then the same is
--    true on dev, where the table was empty on 2027-01-01.
-- 2. anonymise_organization_membership (last defined in 215) finds organizations by owner_user_id, and the workspaces of
--    each one by organization_id, several times per organization. No migration on main indexes either column.
--
-- Why not CONCURRENTLY: run-migrations.sh applies each file in one transaction. The two limits below are the backstop:
-- a build that cannot get its lock, or takes too long, rolls the whole file back and stops the release. Reads go on during
-- the builds; writes to the two tables wait until the file commits. Each limit counts per statement.
--
-- LAWFUL_BASIS: GDPR Art. 6(1)(b) and 6(1)(f), unchanged from 138. This serves erasure (Art. 17); it adds no column, no
--   personal data, no recipient and no retention change.
--
-- Re-applying is safe until a later migration replaces the function. Runtime check: supabase/verify/217_erasure_calls_index_support.sql.

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '15s';

CREATE OR REPLACE FUNCTION public.anonymise_agent_engine_data(p_user_id uuid)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_count integer := 0;
        v_rows integer;
BEGIN
  IF auth.role() <> 'service_role' THEN
    RAISE EXCEPTION 'agent engine anonymisation requires service role' USING ERRCODE = '42501';
  END IF;
  UPDATE public.workspace_engine_settings
    SET updated_by = NULL
    WHERE updated_by = p_user_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  v_count := v_rows;
  UPDATE public.agent_engine_runs
    SET created_by = NULL
    WHERE created_by = p_user_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  v_count := v_count + v_rows;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_agent_engine_data(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.anonymise_agent_engine_data(uuid) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_agent_engine_data(uuid) TO service_role;

-- Partial: an organization whose owner was erased keeps no owner, and no lookup asks for those rows.
CREATE INDEX IF NOT EXISTS organizations_owner_user_id_idx
  ON public.organizations (owner_user_id)
  WHERE owner_user_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS workspaces_organization_id_idx
  ON public.workspaces (organization_id);
