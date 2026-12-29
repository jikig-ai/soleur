-- 195_workspace_tree_erasure_ledger.sql
-- #13364 — cross-host workspace-tree erasure: a durable request ledger with one DONE row per web host.
--
-- Why: account deletion reaps the workspace tree (WORKSPACES_ROOT/<id>, WORKTREE_ROOT/<id>, their
-- move-aside siblings, the session transcripts and the DSAR export temp dirs) only on the web host
-- that handles the request. Inngest calls one SDK URL, so no cron reaches every host. This ledger is
-- the cross-host channel: account-delete records ONE request row per deletion (before its own local
-- reap), and an in-process reconciler on EVERY web host (server/workspace-tree-erasure-reconciler.ts)
-- reaps the requests that lack its own done row, then writes that row. A request finalizes (is deleted
-- and counted) only once every key of the runtime host roster has a done row.
--
-- LAWFUL_BASIS: legal obligation, Art. 6(1)(c) (completing on every web host the Art. 17 erasure the subject requested); the same basis and posture as migration 182 (#9066), ruled by the CLO agent 2026-12-02 (#13364). The disclosure update (DPD 10.3(k), Privacy Policy 4.16, GDPR Policy 3.18 and register item 14, Art. 30 PA-39) lands in the same PR as the write path. Nothing here edits any legal document.
-- RETENTION: a request row (and its done rows) lives until every roster host has a done row and the request finalizes; a host may be removed from the roster only after a destruction record for its disk is filed (finalize closes a request once the remaining roster hosts are done); a row is never removed on a timer; a host removed from the roster resolves only through a filed destruction record; the monthly counter holds no identifier.
--
-- Three tables, all service-role-only through SECURITY DEFINER RPCs (RLS on, NO policy, every
-- table privilege revoked from PUBLIC/anon/authenticated/service_role), as migration 182:
--
--   workspace_tree_erasure_requests  one row per account deletion (workspace_id = the deleted user's
--     id, mig 053 N2). requested_at is the Art. 12(3) clock; a retried deletion keeps the FIRST value
--     (ON CONFLICT DO NOTHING). workspace_id is the ONLY identifier: no email, name or user_id column.
--   workspace_tree_erasure_done      one row per (request, host) written by that host's reconciler only
--     AFTER it reaped. host_key is the var.web_hosts roster key (CHECK ^web-[0-9]+$). There is no
--     claim stamp, no attempts and no SKIP LOCKED: one reconciler per host and an idempotent reap
--     (CTO B-3). Per-host failure state lives in the tick line and the escalation tags, not here.
--   workspace_tree_erasure_counts    non-identifying monthly counter of finalized requests by how long
--     they took. Written in the SAME statement that deletes the request and its done rows.
--
-- NO foreign key to auth.users, public.users or workspaces, and therefore no ON DELETE CASCADE: the
-- request row must outlive the cascade it records (mig 182 precedent). Deleted rows may persist in
-- Supabase backups (unmeasured).
--
-- workspace_tree_erasure_owner_gone(workspace) is the reconciler's proof that the account is really
-- gone before ANY host reaps. It keeps migration 182's order (CTO A-P2): FALSE while an auth.users or
-- public.users row holds the id, decided BEFORE any provenance is read, so a deletion that aborts
-- after the request write (step 3, long before auth.admin.deleteUser) reaps nothing on a peer. Then:
--   - a request row for the id (written only by account-delete for that very user id) means a
--     deleted account's solo workspace: TRUE, even if a promoted co-member's workspace_members row
--     remains (otherwise the tree would never be reaped);
--   - no request row (the orphan sweep's question) is TRUE only when no workspace_members row keys on
--     the id. Known limit (as mig 182): an ex-solo tree with a co-member that the sweep finds stays FALSE.
-- It deliberately does NOT read public.workspaces / public.organizations (orphans kept, mig 065). It
-- does NOT reuse git_data_erasure_owner_gone: that one keys provenance on a git_data_erasure_pending
-- row, which is deleted seconds after a successful git-data erasure, so a peer asking minutes later
-- would get FALSE for every ex-solo workspace with a promoted co-member.

DO $$
BEGIN
  IF to_regclass('auth.users') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.workspace_members') IS NULL THEN
    RAISE EXCEPTION 'Migration 195 precondition failed: auth.users, public.users and public.workspace_members must exist (workspace_tree_erasure_owner_gone reads them).';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.workspace_tree_erasure_requests (
  workspace_id uuid        PRIMARY KEY,
  requested_at timestamptz NOT NULL DEFAULT now()
);

-- The age reader orders by requested_at.
CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_idx
  ON public.workspace_tree_erasure_requests (requested_at);

CREATE TABLE IF NOT EXISTS public.workspace_tree_erasure_done (
  workspace_id uuid        NOT NULL,
  host_key     text        NOT NULL CHECK (host_key ~ '^web-[0-9]+$'),
  done_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (workspace_id, host_key)
);

CREATE TABLE IF NOT EXISTS public.workspace_tree_erasure_counts (
  month  date   NOT NULL CHECK (extract(day FROM month) = 1),
  bucket text   NOT NULL CHECK (bucket IN ('lt_1h', 'lt_24h', 'lt_7d', 'lt_20d', 'ge_20d')),
  count  bigint NOT NULL DEFAULT 0 CHECK (count >= 0),
  PRIMARY KEY (month, bucket)
);

-- ADR-303 (api-role grant lint): no table here is a Data API surface. Access is only through the
-- service_role-only SECURITY DEFINER RPCs below, so no api role holds any table privilege.
-- soleur:no-data-api: public.workspace_tree_erasure_requests — service-role RPC-only erasure request ledger, no api-role table privilege
-- soleur:no-data-api: public.workspace_tree_erasure_done — service-role RPC-only per-host erasure confirmation, no api-role table privilege
-- soleur:no-data-api: public.workspace_tree_erasure_counts — service-role RPC-only erasure counter, no api-role table privilege

ALTER TABLE public.workspace_tree_erasure_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_tree_erasure_done     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_tree_erasure_counts   ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.workspace_tree_erasure_requests FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON public.workspace_tree_erasure_done     FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON public.workspace_tree_erasure_counts   FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE public.workspace_tree_erasure_requests IS
  '#13364: one row per account deletion whose workspace tree is not yet confirmed erased on every '
  'roster web host. Only identifier is workspace_id; no FK. RLS on, no policy; written only by '
  'record_workspace_tree_erasure_request, deleted only by finalize_workspace_tree_erasure. Never purged on a timer.';
COMMENT ON TABLE public.workspace_tree_erasure_done IS
  '#13364: one row per (request, web host key) written by that host''s reconciler after it reaped. '
  'Deleted with its request at finalize.';
COMMENT ON TABLE public.workspace_tree_erasure_counts IS
  '#13364: non-identifying monthly count of finalized workspace-tree erasures by elapsed-time bucket. '
  'No id, no per-event timestamp. Incremented in the same statement that deletes the request.';

-- ---------------------------------------------------------------------------
-- record_workspace_tree_erasure_request(workspace)
-- Idempotent insert. A retried deletion keeps the FIRST requested_at (ON CONFLICT DO NOTHING).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_workspace_tree_erasure_request(p_workspace_id uuid)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'record_workspace_tree_erasure_request: workspace id is required';
  END IF;
  INSERT INTO public.workspace_tree_erasure_requests (workspace_id)
  VALUES (p_workspace_id)
  ON CONFLICT (workspace_id) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.record_workspace_tree_erasure_request(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_workspace_tree_erasure_request(uuid) TO service_role;

COMMENT ON FUNCTION public.record_workspace_tree_erasure_request(uuid) IS
  '#13364: service-role idempotent insert of one erasure request; keeps the first requested_at.';

-- ---------------------------------------------------------------------------
-- list_workspace_tree_erasure_open(host_key, limit)
-- At most p_limit requests that lack THIS host's done row, oldest request first.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_workspace_tree_erasure_open(
  p_host_key text,
  p_limit    int
)
  RETURNS TABLE (workspace_id uuid, requested_at timestamptz)
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_host_key IS NULL OR p_host_key !~ '^web-[0-9]+$' THEN
    RAISE EXCEPTION 'list_workspace_tree_erasure_open: host key must match ^web-[0-9]+$';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN
    RAISE EXCEPTION 'list_workspace_tree_erasure_open: limit must be between 1 and 100';
  END IF;
  RETURN QUERY
  SELECT r.workspace_id, r.requested_at
    FROM public.workspace_tree_erasure_requests r
   WHERE NOT EXISTS (
           SELECT 1 FROM public.workspace_tree_erasure_done d
            WHERE d.workspace_id = r.workspace_id AND d.host_key = p_host_key)
   ORDER BY r.requested_at, r.workspace_id
   LIMIT p_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.list_workspace_tree_erasure_open(text, int)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_workspace_tree_erasure_open(text, int) TO service_role;

COMMENT ON FUNCTION public.list_workspace_tree_erasure_open(text, int) IS
  '#13364: service-role list of at most p_limit open requests lacking the given host''s done row, oldest first.';

-- ---------------------------------------------------------------------------
-- mark_workspace_tree_erasure_done(workspace, host_key)
-- Inserts this host's done row, ON CONFLICT DO NOTHING, and ONLY while the request still exists
-- (a request finalized meanwhile must not leave a dangling done row behind).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.mark_workspace_tree_erasure_done(
  p_workspace_id uuid,
  p_host_key     text
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'mark_workspace_tree_erasure_done: workspace id is required';
  END IF;
  IF p_host_key IS NULL OR p_host_key !~ '^web-[0-9]+$' THEN
    RAISE EXCEPTION 'mark_workspace_tree_erasure_done: host key must match ^web-[0-9]+$';
  END IF;
  INSERT INTO public.workspace_tree_erasure_done (workspace_id, host_key)
  SELECT r.workspace_id, p_host_key
    FROM public.workspace_tree_erasure_requests r
   WHERE r.workspace_id = p_workspace_id
  ON CONFLICT (workspace_id, host_key) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text) TO service_role;

COMMENT ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text) IS
  '#13364: service-role insert of one host''s done row for an existing request (idempotent).';

-- ---------------------------------------------------------------------------
-- finalize_workspace_tree_erasure(roster) -> (finalized, mismatch_host_keys)
-- In ONE statement: delete every request for which EVERY key of p_roster has a done row, delete its
-- done rows (and any done row whose request is already gone), and bump the non-identifying counter.
-- An empty (or NULL) roster finalizes NOTHING: a host missing from an empty roster must never be
-- treated as done. mismatch_host_keys lists the done-row host keys outside p_roster (the caller emits
-- op=workspace-tree-erasure kind=roster-mismatch); they never count toward finalizing.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.finalize_workspace_tree_erasure(p_roster text[])
  RETURNS TABLE (finalized int, mismatch_host_keys text[])
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_finalized int := 0;
  v_mismatch  text[];
BEGIN
  IF p_roster IS NULL OR cardinality(p_roster) = 0 THEN
    RETURN QUERY SELECT 0, ARRAY[]::text[];
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_roster) k WHERE k IS NULL OR k !~ '^web-[0-9]+$') THEN
    RAISE EXCEPTION 'finalize_workspace_tree_erasure: every roster key must match ^web-[0-9]+$';
  END IF;

  SELECT COALESCE(array_agg(DISTINCT d.host_key ORDER BY d.host_key), ARRAY[]::text[]) INTO v_mismatch
    FROM public.workspace_tree_erasure_done d
   WHERE NOT (d.host_key = ANY (p_roster));

  WITH fin AS (
    SELECT r.workspace_id
      FROM public.workspace_tree_erasure_requests r
     WHERE NOT EXISTS (
             SELECT 1 FROM unnest(p_roster) k
              WHERE NOT EXISTS (
                      SELECT 1 FROM public.workspace_tree_erasure_done d
                       WHERE d.workspace_id = r.workspace_id AND d.host_key = k))
  ), dd AS (
    DELETE FROM public.workspace_tree_erasure_done d
     WHERE d.workspace_id IN (SELECT fin.workspace_id FROM fin)
        OR NOT EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests r2 WHERE r2.workspace_id = d.workspace_id)
    RETURNING d.workspace_id
  ), dr AS (
    DELETE FROM public.workspace_tree_erasure_requests r
     WHERE r.workspace_id IN (SELECT fin.workspace_id FROM fin)
    RETURNING r.requested_at
  ), b AS (
    SELECT CASE
             WHEN now() - dr.requested_at < interval '1 hour'  THEN 'lt_1h'
             WHEN now() - dr.requested_at < interval '24 hours' THEN 'lt_24h'
             WHEN now() - dr.requested_at < interval '7 days'  THEN 'lt_7d'
             WHEN now() - dr.requested_at < interval '20 days' THEN 'lt_20d'
             ELSE 'ge_20d'
           END AS bucket
      FROM dr
  ), c AS (
    INSERT INTO public.workspace_tree_erasure_counts AS k (month, bucket, count)
    SELECT date_trunc('month', now() AT TIME ZONE 'UTC')::date, b.bucket, count(*) FROM b GROUP BY b.bucket
    ON CONFLICT (month, bucket) DO UPDATE SET count = k.count + EXCLUDED.count
  )
  SELECT count(*)::int INTO v_finalized FROM dr;

  RETURN QUERY SELECT v_finalized, v_mismatch;
END;
$$;

REVOKE ALL ON FUNCTION public.finalize_workspace_tree_erasure(text[])
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_workspace_tree_erasure(text[]) TO service_role;

COMMENT ON FUNCTION public.finalize_workspace_tree_erasure(text[]) IS
  '#13364: service-role finalize. Deletes each request whose every roster key has a done row, its done '
  'rows, and bumps workspace_tree_erasure_counts in one statement. An empty roster finalizes nothing. '
  'Returns the count finalized and the done-row host keys outside the roster.';

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_owner_gone(workspace) -> true only when the account is really gone.
-- See the header. A NULL id raises (the caller must treat an error as "not gone", never as gone).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.workspace_tree_erasure_owner_gone(p_workspace_id uuid)
  RETURNS boolean
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'workspace_tree_erasure_owner_gone: workspace id is required';
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users u WHERE u.id = p_workspace_id)
     OR EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = p_workspace_id) THEN
    RETURN false;
  END IF;
  IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests r WHERE r.workspace_id = p_workspace_id) THEN
    RETURN true; -- written by account-delete for this very user id: a deleted account's solo workspace
  END IF;
  RETURN NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = p_workspace_id);
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) IS
  '#13364: service-role proof that an account is gone: no auth.users / public.users row (checked first), '
  'then a request row is trusted, else no workspace_members may remain. Does not read workspaces / '
  'organizations (kept as orphans, mig 065).';

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_open_ages(roster, limit) -> per open request, oldest first:
--   age_seconds (never negative), owner_gone, and the roster keys still lacking a done row.
-- Returns no workspace id: the reconciler's escalation and stale-owner checks need none.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.workspace_tree_erasure_open_ages(
  p_roster text[],
  p_limit  int
)
  RETURNS TABLE (age_seconds bigint, owner_gone boolean, missing_host_keys text[])
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN
    RAISE EXCEPTION 'workspace_tree_erasure_open_ages: limit must be between 1 and 100';
  END IF;
  RETURN QUERY
  SELECT GREATEST(0, floor(extract(epoch FROM (now() - r.requested_at))))::bigint,
         public.workspace_tree_erasure_owner_gone(r.workspace_id),
         ARRAY(SELECT k FROM unnest(COALESCE(p_roster, ARRAY[]::text[])) k
                WHERE NOT EXISTS (
                        SELECT 1 FROM public.workspace_tree_erasure_done d
                         WHERE d.workspace_id = r.workspace_id AND d.host_key = k)
                ORDER BY k)
    FROM public.workspace_tree_erasure_requests r
   ORDER BY r.requested_at, r.workspace_id
   LIMIT p_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) IS
  '#13364: service-role age reader: per open request (oldest first) its age in seconds, whether the owner '
  'is gone, and the roster keys still lacking a done row. Carries no workspace id.';
