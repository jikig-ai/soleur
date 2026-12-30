-- 215_workspace_repo_disconnected_at.sql
-- #14806 (#12870 Phase 1b): when a workspace's repository was last disconnected or replaced.
--
-- A workspace can have a working copy on more than one web host, and a disconnect deletes only the copy on the host that
-- handles it. A session starting on another host compares its folder's creation time with this column and deletes a copy
-- that is older (server/stale-workspace-copy.ts), so the earlier repository is neither kept nor opened again.
-- Rulings: cto-ruling-pr-1b-1.md (Q2, Q7, Q8) and the CLO audit of 2026-12-29 (S1), linked from ADR-358.
--
-- THE TRIGGER compares a repository IDENTITY, never the stored text. A wrong stamp makes a CURRENT copy look like a
-- leftover, and its unsaved work is deleted. Migrations 031 and 163 rewrote stored addresses in bulk without changing any
-- repository; a repeat of either must set nothing. Identity: surrounding whitespace and any trailing mix of `/`, `.git`
-- and whitespace removed, lower case (GitHub owner and repository names ignore case), no http(s):// and no www. An empty
-- result counts as no repository. It is deliberately looser than normalizeRepoUrl (lib/repo-url.ts), which keeps the
-- owner/repository case for display: do not add it to that function's list of synchronized copies.
-- Whitespace is an explicit ASCII class, as in 163. A BEFORE trigger that writes only NEW needs no privilege on the table.
--
-- Known limit: a DIFFERENT repository created later under the same name is not a change here. No code path writes a
-- GitHub rename or transfer today; test/workspace-repo-url-writers-census.test.ts pins the two writers, so one that
-- does has to revisit this rule.
--
-- ACCOUNT DELETION: anonymise_organization_membership (last defined in 081) is recreated with its body unchanged plus one
-- UPDATE, which clears the time for each workspace that has no member left.
--
-- LAWFUL_BASIS: contract (Art. 6(1)(b)), register PA-17; it also serves storage limitation (Art. 5(1)(e)).
-- RETENTION: overwritten by the next disconnect or change; cleared at account deletion where no member is left; otherwise
--   dropped with the workspace row. No new category, recipient or sub-processor.
--
-- Grants. This file carries NO GRANT or REVOKE on workspaces, as 187 and 188: `authenticated` has a column-split SELECT
-- (174) that does not name the new column, so only the service role reads it. RLS is the barrier for `anon` and for writes.
--
-- Deploy order: this migration applies BEFORE the code that reads the column. That code treats a failed read as "no
-- time": it deletes nothing. Rollback is the code first, then the down file. Re-applying is safe.

SET LOCAL lock_timeout = '5s';

ALTER TABLE public.workspaces
  ADD COLUMN IF NOT EXISTS repo_disconnected_at timestamptz;

COMMENT ON COLUMN public.workspaces.repo_disconnected_at IS
  '#14806: when this workspace''s repository was last disconnected or replaced by another one. Set only by the trigger '
  'workspaces_stamp_repo_disconnected. NULL = never recorded. A working copy created before it is a leftover. Service '
  'role only.';

CREATE OR REPLACE FUNCTION public.stamp_workspace_repo_disconnected()
  RETURNS trigger
  LANGUAGE plpgsql
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_urls text[] := ARRAY[OLD.repo_url, NEW.repo_url];
  v_ids  text[] := ARRAY[NULL, NULL]::text[];
BEGIN
  FOR i IN 1..2 LOOP
    v_ids[i] := NULLIF(
      regexp_replace(
        lower(
          regexp_replace(
            regexp_replace(v_urls[i], '^[ \t\n\r\f\v]+', ''),
            '(/|\.git|[ \t\n\r\f\v])+$', '', 'i')),
        '^(https?://)?(www\.)?', ''),
      '');
  END LOOP;

  IF v_ids[1] IS NOT NULL AND v_ids[1] IS DISTINCT FROM v_ids[2] THEN
    NEW.repo_disconnected_at := now();
  END IF;
  RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.stamp_workspace_repo_disconnected() IS
  '#14806: sets workspaces.repo_disconnected_at when the stored address stops naming the same repository. A different '
  'spelling of the same repository sets nothing.';

REVOKE ALL ON FUNCTION public.stamp_workspace_repo_disconnected()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS workspaces_stamp_repo_disconnected ON public.workspaces;
CREATE TRIGGER workspaces_stamp_repo_disconnected
  BEFORE UPDATE OF repo_url ON public.workspaces
  FOR EACH ROW
  WHEN (OLD.repo_url IS DISTINCT FROM NEW.repo_url)
  EXECUTE FUNCTION public.stamp_workspace_repo_disconnected();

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

    -- #14806: the disconnect time goes with the last member of a workspace. Its own UPDATE: a workspace whose
    -- repository was already disconnected has no installation, so the UPDATE above never reaches it. Per workspace, not
    -- per organization: where members remain, clearing it would let a leftover copy on another host be opened again.
    UPDATE public.workspaces w
       SET repo_disconnected_at = NULL
     WHERE w.organization_id = v_org_rec.org_id
       AND w.repo_disconnected_at IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.workspace_members m
                        WHERE m.workspace_id = w.id);
  END LOOP;

  RETURN v_orgs_processed;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_organization_membership(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_organization_membership(uuid)
  TO service_role;
