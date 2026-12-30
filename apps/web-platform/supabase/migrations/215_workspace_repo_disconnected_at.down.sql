-- 215_workspace_repo_disconnected_at.down.sql
-- Reverse 215. Revert the code first (it reads the column; without it every read fails and is reported, and nothing is
-- deleted). anonymise_organization_membership goes back to the exact 081 body BEFORE the column it names is dropped.
-- The recorded times are lost: a leftover copy is then deleted at its host's next redeploy, as before 215.

SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.anonymise_organization_membership(p_user_id uuid)
  RETURNS int
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_org_rec record;
  v_orgs_processed int := 0;
  v_remaining int;
  v_replacement_user_id uuid;
BEGIN
  FOR v_org_rec IN
    SELECT o.id AS org_id
    FROM public.organizations o
    WHERE o.owner_user_id = p_user_id
  LOOP
    SELECT COUNT(*) INTO v_remaining
    FROM public.workspace_members m
    JOIN public.workspaces w ON w.id = m.workspace_id
    WHERE w.organization_id = v_org_rec.org_id;

    IF v_remaining = 0 THEN
      -- Orphan org: no members remain. Do NOT delete workspace or org —
      -- many tables reference workspaces(id) ON DELETE RESTRICT. Rely on
      -- the SET NULL cascade from auth.users delete (mig 065 Part 1:
      -- organizations.owner_user_id ON DELETE SET NULL).
      v_orgs_processed := v_orgs_processed + 1;
    ELSE
      SELECT m.user_id INTO v_replacement_user_id
        FROM public.workspace_members m
        JOIN public.workspaces w ON w.id = m.workspace_id
       WHERE w.organization_id = v_org_rec.org_id
         AND m.user_id != p_user_id
       ORDER BY m.created_at ASC
       LIMIT 1;

      UPDATE public.organizations o
         SET owner_user_id = v_replacement_user_id
       WHERE o.id = v_org_rec.org_id;

      -- #4520 fix: promote replacement member's workspace_members.role
      IF v_replacement_user_id IS NOT NULL THEN
        UPDATE public.workspace_members m
           SET role = 'owner',
               attestation_id = NULL
         WHERE m.user_id = v_replacement_user_id
           AND m.workspace_id IN (
             SELECT w.id FROM public.workspaces w
              WHERE w.organization_id = v_org_rec.org_id
           );
      END IF;
    END IF;

    -- AC11 (Art-17): erase the departing user's GitHub App installation
    -- grant from this org's workspaces, regardless of remaining members. A
    -- promoted replacement owner re-authorizes with their own installation.
    UPDATE public.workspaces w
       SET github_installation_id = NULL,
           repo_status            = 'not_connected',
           repo_last_synced_at    = NULL
     WHERE w.organization_id = v_org_rec.org_id
       AND w.github_installation_id IS NOT NULL;
  END LOOP;

  RETURN v_orgs_processed;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_organization_membership(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_organization_membership(uuid)
  TO service_role;

DROP TRIGGER IF EXISTS workspaces_stamp_repo_disconnected ON public.workspaces;
DROP FUNCTION IF EXISTS public.stamp_workspace_repo_disconnected();

ALTER TABLE public.workspaces
  DROP COLUMN IF EXISTS repo_disconnected_at;
