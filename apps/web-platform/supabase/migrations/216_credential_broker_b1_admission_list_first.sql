-- 216_credential_broker_b1_admission_list_first.sql
-- #13946, #11637. Rulings: LEGAL-1 of the CLO agent, 2026-12-29 (the check must answer for a workspace that is not on the
-- list without reading its members); design by the CTO agent, 2026-12-30. Record: ADR-325, amendment of 2026-12-29 (#13946).
--
-- What changes: check_credential_broker_b1_admission looks at the list first. For a workspace that is not on it, it answers
-- `workspace-not-listed` and reads no row of workspace_members, credential_broker_b1_personnel or
-- credential_broker_b11_notices. 203 read the member rows of that workspace, and looked each
-- member up in the other two tables, before it answered. Every other answer stays the same: the body is
-- 203's plus exactly the edit listed in test/supabase-migrations/216-body-edits.ts.
--
-- One decision, one state of the database: PostgreSQL runs every statement of a STABLE function on the snapshot of the
-- calling query, so the two statements cannot see different lists or members. The function must stay STABLE.
--
-- Either deploy order works: name, arguments and answers do not change, and no application code changes with it.
--
-- Data (Art. 5(1)(c) GDPR): one read of personal data less. No column, row, reader, grant or index is added.
--
-- Locking: CREATE OR REPLACE FUNCTION takes no table lock; the 5 s lock_timeout matches 202, 203 and 214.
--
-- Rollback: apps/web-platform/docs/migration-rollback.md, section "Credential-broker list check (216)".
--
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + the _schema_migrations INSERT).

SET LOCAL lock_timeout = '5s';

DO $$ BEGIN
  IF to_regclass('public.credential_broker_b1_workspaces') IS NULL
     OR to_regclass('public.credential_broker_b1_personnel') IS NULL
     OR to_regclass('public.credential_broker_b11_notices') IS NULL
     OR to_regclass('public.workspace_members') IS NULL
     OR to_regprocedure('public.check_credential_broker_b1_admission(uuid, uuid, text[], text)') IS NULL THEN
    RAISE EXCEPTION 'Precondition failed: migration 202 (check_credential_broker_b1_admission and its tables) must be applied before 216';
  END IF;
END $$;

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

  -- Step 0 (216): a workspace that is not on the list is answered from the list alone, before any member, personnel or
  -- notice row is read. STABLE makes this read and the statement below use one snapshot (that of the calling query), so
  -- the function must stay STABLE. The statement below checks the list again on purpose: if the function ever stops being
  -- STABLE, a workspace taken off the list between the two reads still gets this answer and cannot reach step 5 without a
  -- repository list. Do not remove it as dead code.
  IF NOT EXISTS (
    SELECT 1
      FROM public.credential_broker_b1_workspaces w
     WHERE w.workspace_id = p_workspace_id
  ) THEN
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
