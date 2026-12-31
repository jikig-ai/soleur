-- 216_credential_broker_b1_admission_list_first.down.sql
-- Reverts 216: restores 203's check_credential_broker_b1_admission verbatim. No data effect, and no answer changes, but the
-- function again reads the members of a workspace that is not on the list.
--
-- Who runs it: in production it is applied by hand, as ONE transaction; the migration runner never runs down files. On the
-- shared DEV database dev-ledger-reconcile.yml runs it when the pull request that carries 216 closes unmerged; if another row
-- was applied at or after 216's, that workflow refuses until it is dispatched with allow_later_rows=true.
--
-- When not: while the mirror FLAG_CREDENTIAL_BROKER reads 1 in Doppler or on any running web host (a running container keeps
-- its old mirror until the next release). The legitimate interest assessment (section 11) and the public legal texts may rely
-- on the early check only while it is live. After this file has run, the mirror must stay off until it is live again.
--
-- Order: newest first, so 216 before 203 and 202. It compares the whole live body and refuses unless that is 216's, or
-- already 203's (then this file changes nothing): after the down of 202 the function is gone, after the down of 203 it holds
-- 202's body, and a later migration may have replaced it.
--
-- Recipe: apps/web-platform/docs/migration-rollback.md, section "Credential-broker list check (216)". In production keep
-- 216_*.sql and its _schema_migrations row.
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 216_credential_broker_b1_admission_list_first.down.sql

BEGIN;

SET LOCAL lock_timeout = '5s';

-- The two sums are md5(prosrc) of 216's function and of 203's.
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc
     WHERE oid = to_regprocedure('public.check_credential_broker_b1_admission(uuid, uuid, text[], text)')
       AND md5(prosrc) IN ('480be6c022c49972374d1467bd456623', '97488fffc8fc24125607ded7bc5856f4')
  ) THEN
    RAISE EXCEPTION '216 down refused: the live check_credential_broker_b1_admission is neither the one of 216 nor the one of 203 (missing, or replaced by another migration)';
  END IF;
END $$;

-- 203's function, verbatim.
CREATE OR REPLACE FUNCTION public.check_credential_broker_b1_admission(
  p_workspace_id uuid,
  p_requester_user_id uuid,
  p_repositories text[],
  p_expected_notice_version text
)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_allowed_repos text[];
  v_ws_listed boolean := false;
  v_member_count bigint := 0;
  v_requester_is_member boolean := false;
  v_all_personnel boolean := false;
  v_all_noticed boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_workspace_id IS NULL THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

  -- Steps 1-4 in one single-statement MVCC snapshot so concurrent membership, allowlist, or notice mutations
  -- cannot split admission evaluation across separate snapshots.
  WITH ws AS (
    SELECT w.allowed_repositories
      FROM public.credential_broker_b1_workspaces w
     WHERE w.workspace_id = p_workspace_id
  ),
  members AS (
    SELECT wm.user_id,
           EXISTS (
             SELECT 1
               FROM public.credential_broker_b1_personnel p
              WHERE p.user_id = wm.user_id
           ) AS is_personnel,
           (
             p_expected_notice_version IS NOT NULL
             AND EXISTS (
               SELECT 1
                 FROM public.credential_broker_b11_notices n
                WHERE n.user_id = wm.user_id
                  AND n.workspace_id = p_workspace_id
                  AND n.notice_version = p_expected_notice_version
                  AND n.member_left_at IS NULL
             )
           ) AS has_notice
      FROM public.workspace_members wm
     WHERE wm.workspace_id = p_workspace_id
  )
  SELECT (SELECT ws.allowed_repositories FROM ws),
         EXISTS (SELECT 1 FROM ws),
         count(*),
         coalesce(bool_or(m.user_id = p_requester_user_id), false),
         coalesce(bool_and(m.is_personnel), false),
         coalesce(bool_and(m.has_notice), false)
    INTO v_allowed_repos,
         v_ws_listed,
         v_member_count,
         v_requester_is_member,
         v_all_personnel,
         v_all_noticed
    FROM members m;

  -- Step 1: Workspace must be on the B-1 allowlist.
  IF NOT v_ws_listed THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

  -- Step 2: Workspace must have >= 1 member AND p_requester_user_id must be a current member (prevents 0-member vacuous truth).
  IF v_member_count < 1 OR p_requester_user_id IS NULL OR NOT v_requester_is_member THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'no-members');
  END IF;

  -- Step 3: Every current member must exist in credential_broker_b1_personnel.
  IF NOT v_all_personnel THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'non-personnel-member');
  END IF;

  -- Step 4: Every current member must hold a current-version active B-11 notice record for this workspace.
  IF p_expected_notice_version IS NULL OR NOT v_all_noticed THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'notice-missing');
  END IF;

  -- Step 5: When session repositories are supplied, require zero NULL elements and subset of allowed_repositories.
  IF coalesce(cardinality(p_repositories), 0) > 0 THEN
    IF EXISTS (SELECT 1 FROM unnest(p_repositories) AS r WHERE r IS NULL)
       OR NOT (p_repositories <@ v_allowed_repos) THEN
      RETURN jsonb_build_object('admit', false, 'condition', 'repo-not-allowlisted');
    END IF;
  END IF;

  -- Step 6: Admitted (closed response; never echoes user ids, member counts, or repo names).
  RETURN jsonb_build_object('admit', true);
END;
$$;

REVOKE ALL ON FUNCTION public.check_credential_broker_b1_admission(uuid, uuid, text[], text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_credential_broker_b1_admission(uuid, uuid, text[], text)
  TO service_role;

COMMIT;
