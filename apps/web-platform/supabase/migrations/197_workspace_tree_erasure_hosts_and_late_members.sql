-- 197_workspace_tree_erasure_hosts_and_late_members.sql
-- PR #13387 review fix rounds 2-4 on top of migration 196 (CTO D3/D4, CLO co-member erasure ruling 2026-12-02).
--
-- Why a new migration: 195 and 196 are both applied to the shared dev database (196 at blob a643a659), and an applied
-- migration is never edited in place (dev-ledger-parity.sh). Every schema change the review rounds made after 196 was
-- applied ships here. This migration changes the 195/196 ledger in nine ways:
--
--   1. A member present NOW keeps a workspace from being reaped (R2-1). owner_gone, the list_open filter and
--      open_ages' owner-gone flag all require that no workspace_members row keys on the workspace. account-delete
--      reads the membership before deleting; a member who joins after that read can only be seen here. The deleted
--      user's own row cannot be the one found: workspace_members.user_id references public.users ON DELETE RESTRICT,
--      so it is gone before public.users is (mig 053), and every owner-gone check already requires that row to be
--      gone. 196's owner_gone trusted a non-retained request row as provenance even with a member row left; that
--      shortcut is removed, so the request row no longer matters to owner_gone.
--   2. One STABLE helper, workspace_tree_erasure_user_rows_gone(uuid) (R4-6): no auth.users and no public.users row
--      holds the id. It replaces the four inline copies of that check (owner_gone, list_open, open_ages, finalize).
--   3. list_open's keyset filter is written without an OR, so a generic plan can still use the index (performance
--      review), and the (requested_at, workspace_id) index becomes PARTIAL on the non-retained rows list_open reads
--      (retained rows are never purged, so a full index grows with rows no reader walks). Same index name: the 196
--      index is dropped and re-created partial in this one transaction.
--   4. open_ages reads owner-gone and owner-present requests in SEPARATE bounded windows (CTO D3, R2): the 20d/28d
--      escalation's window can never be filled by requests whose owner still exists, and the 24 h request-stale-owner
--      warning can never be starved by a backlog of owner-gone ones.
--   5. workspace_tree_erasure_hosts (R2-2, R3-1): finalize refuses (finalizes nothing, still reports the mismatch)
--      while a host outside the caller's roster was seen in the last 24 hours. Liveness is this table (host_key,
--      last_seen_at), refreshed by every running tick's heartbeat (touch_workspace_tree_erasure_host, at most once an
--      hour per host) and never deleted by finalize: done rows are not evidence (finalize deletes them), and a host
--      that reaped nothing recently is still a live host that was never asked. The table is seeded from the done rows
--      already written, so the guard holds from the first finalize after this migration. mark_done keeps its 195
--      body (R4-6): the heartbeat runs before every reap, so a done-row write adds no liveness the heartbeat lacks.
--   6. finalize first marks RETAINED ('workspace_has_members') every non-retained request whose owner's user rows are
--      gone while a workspace_members row exists (R3-5 b): a member who joined after account-delete's last membership
--      read. Such a request can never be owner-gone, so without this it would stay open forever and warn
--      request-stale-owner on every host. The hosts that already reaped keep their done rows as the record.
--   7. finalize returns how many requests it marked retained (R4-5: the reconciler reports each one), and its
--      done-row mismatch arm ignores the done rows of RETAINED requests (R4-4): item 6 is the one path that gives a
--      retained request done rows, and those rows are kept, so a host later taken off the roster would otherwise be
--      reported as a mismatch by every host forever. The return type changes, so the 196 function is DROPped first.
--   8. revoke_invitations_and_read_members (R3-5 a, R4-2): account-delete revokes the pending invitations of the
--      deleted user's own workspace and reads its members in ONE call, so a read failure rolls the revoke back.
--      accept_workspace_invitation (mig 090) locks the invitation row FOR UPDATE and refuses a revoked one, so no
--      invitation pending at the revoke can turn into a member row after it: an accept that committed first shows in
--      the read (a later statement, a newer snapshot), any later accept of it is refused. The revoke closes the
--      invitation-accept path only: a member added directly by an owner (migrations 058/063) or through an invitation
--      created after the revoke is caught by finalize (item 6). account-delete calls it on the kept-workspace path
--      too: anonymisation nulls the invitee email, which disables 090's intended-invitee check.
--   9. A partial index on workspace_invitations (workspace_id) over pending rows serves item 8's UPDATE (R4-6).
--
-- LAWFUL_BASIS: legal obligation, Art. 6(1)(c) (completing on every web host the Art. 17 erasure the subject requested), unchanged from migrations 195 and 196; a retained row (retained_reason set, at deletion or by finalize) records that the deleted user's workspace was kept because co-members still use it (CLO ruling 2026-12-02, co-member erasure, PR #13387), and its basis is also Art. 6(1)(c): it records that erasure was requested and how the request was answered (Art. 12(3) and 12(4)), and it is the pointer that lets the erasure complete once the workspace has no member left (#13418); CLO working position, subject to counsel review, fallback Art. 6(1)(f) with an LIA owed (Art. 30 PA-39, Lawful basis; tracked as Register Maintenance item 18). workspace_tree_erasure_hosts holds no personal data (a web host roster key and the time that host last ran a tick); it exists so that the same erasure cannot be closed while a live host was never asked. revoke_invitations_and_read_members only sets revoked_at on the deleted user's own workspace's pending invitations as a step of that same erasure and returns the member user ids to the deleting service, which compares them with the deleted user's id and stores none of them; it adds no personal data. Nothing here edits any legal document.
-- RETENTION: unchanged from migrations 195 and 196 for a non-retained request (kept until every roster host has a done row, then deleted with its done rows; never removed on a timer); a retained row (retained_reason set) holds only the workspace id, the request time and one closed reason word, is never removed on a timer, and is kept, with any done rows written before finalize marked it retained, until the co-member erasure follow-up (F1, #13418) erases the retained workspace; the monthly counter holds no identifier and never counts a retained row; workspace_tree_erasure_hosts keeps one row per web host key (no identifier of a person), refreshed in place by each running tick (at most hourly), never deleted by finalize nor on a timer; a retired host's row ages out of the 24-hour guard on its own and may be deleted with that host's destruction record.

DO $$
BEGIN
  IF to_regclass('public.workspace_tree_erasure_requests') IS NULL
     OR to_regclass('public.workspace_tree_erasure_done') IS NULL
     OR to_regclass('public.workspace_tree_erasure_counts') IS NULL
     OR to_regclass('auth.users') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.workspace_members') IS NULL
     OR to_regclass('public.workspace_invitations') IS NULL THEN
    RAISE EXCEPTION 'Migration 197 precondition failed: migration 195''s ledger tables, auth.users, public.users, public.workspace_members and public.workspace_invitations must exist.';
  END IF;
  IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_requests' AND column_name = 'retained_reason') THEN
    RAISE EXCEPTION 'Migration 197 precondition failed: migration 196 (workspace_tree_erasure_requests.retained_reason) must be applied first.';
  END IF;
  IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'workspace_invitations' AND column_name = 'revoked_at') THEN
    RAISE EXCEPTION 'Migration 197 precondition failed: workspace_invitations.revoked_at (migration 085) must exist.';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Item 3: the list_open keyset index, partial on the non-retained rows (196 created it over every row).
-- open_ages orders by a computed owner-gone flag first and sorts in memory; it does not use this index.
-- ---------------------------------------------------------------------------
DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_ws_idx;
CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx
  ON public.workspace_tree_erasure_requests (requested_at, workspace_id)
  WHERE retained_reason IS NULL;

-- Item 9: the pending invitations of one workspace (the revoke's UPDATE predicate).
CREATE INDEX IF NOT EXISTS workspace_invitations_pending_workspace_idx
  ON public.workspace_invitations (workspace_id)
  WHERE accepted_at IS NULL AND declined_at IS NULL AND revoked_at IS NULL;

-- ---------------------------------------------------------------------------
-- Item 5: workspace_tree_erasure_hosts. Read by finalize's roster guard; written only by
-- touch_workspace_tree_erasure_host; never deleted by finalize. Same posture as the 195 tables: RLS on, NO policy,
-- every table privilege revoked, reached only through the SECURITY DEFINER RPCs.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.workspace_tree_erasure_hosts (
  host_key     text        PRIMARY KEY CHECK (host_key ~ '^web-[0-9]+$'),
  last_seen_at timestamptz NOT NULL DEFAULT now()
);

-- ADR-303 (api-role grant lint): not a Data API surface, as the 195 tables.
-- soleur:no-data-api: public.workspace_tree_erasure_hosts — service-role RPC-only web-host liveness for the finalize roster guard, no api-role table privilege

ALTER TABLE public.workspace_tree_erasure_hosts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workspace_tree_erasure_hosts FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE public.workspace_tree_erasure_hosts IS
  'PR #13387 (R2-2, R3-1): one row per web host key with the last time that host ran a tick (heartbeat, at most '
  'hourly; seeded from the done rows written before migration 197). Written only by '
  'touch_workspace_tree_erasure_host, read by finalize_workspace_tree_erasure (a host outside the roster seen '
  '< 24 h ago makes finalize refuse). No identifier of a person. RLS on, no policy. Never deleted by finalize.';

-- Seed from the done rows 195/196 already wrote, so the guard holds from the first finalize after this migration.
INSERT INTO public.workspace_tree_erasure_hosts (host_key, last_seen_at)
SELECT d.host_key, max(d.done_at)
  FROM public.workspace_tree_erasure_done d
 GROUP BY d.host_key
ON CONFLICT (host_key) DO UPDATE SET last_seen_at = GREATEST(public.workspace_tree_erasure_hosts.last_seen_at, EXCLUDED.last_seen_at);

-- ---------------------------------------------------------------------------
-- Item 2: workspace_tree_erasure_user_rows_gone(workspace). TRUE when no auth.users and no public.users row holds
-- the id. STRICT: a NULL id is NULL (never TRUE). Called by the four ledger functions below.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.workspace_tree_erasure_user_rows_gone(p_workspace_id uuid)
  RETURNS boolean
  LANGUAGE sql
  STABLE
  STRICT
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
  SELECT NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = p_workspace_id)
     AND NOT EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = p_workspace_id);
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_user_rows_gone(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_user_rows_gone(uuid) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_user_rows_gone(uuid) IS
  'PR #13387 (R4-6): service-role helper of the workspace-tree erasure ledger. TRUE when no auth.users and no '
  'public.users row holds the id (the deleted user''s own rows are gone); NULL for a NULL id. Read-only.';

-- ---------------------------------------------------------------------------
-- list_workspace_tree_erasure_open(host_key, limit, after_requested_at, after_workspace_id). Same signature as 196.
-- At most p_limit NON-retained, owner-gone (user rows gone AND no workspace_members row, item 1) requests that lack
-- THIS host's done row, strictly after the keyset cursor when one is given, oldest first. The cursor is COALESCEd to
-- the bottom of the key space instead of an `IS NULL OR` branch, so the row comparison stays an index condition in a
-- generic plan; the both-or-neither check makes that exact.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_workspace_tree_erasure_open(
  p_host_key           text,
  p_limit              int,
  p_after_requested_at timestamptz DEFAULT NULL,
  p_after_workspace_id uuid DEFAULT NULL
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
  IF (p_after_requested_at IS NULL) <> (p_after_workspace_id IS NULL) THEN
    RAISE EXCEPTION 'list_workspace_tree_erasure_open: the cursor needs both after_requested_at and after_workspace_id, or neither';
  END IF;
  RETURN QUERY
  SELECT r.workspace_id, r.requested_at
    FROM public.workspace_tree_erasure_requests r
   WHERE r.retained_reason IS NULL
     AND public.workspace_tree_erasure_user_rows_gone(r.workspace_id)
     AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id)
     AND (r.requested_at, r.workspace_id) > (COALESCE(p_after_requested_at, '-infinity'::timestamptz), COALESCE(p_after_workspace_id, '00000000-0000-0000-0000-000000000000'::uuid))
     AND NOT EXISTS (
           SELECT 1 FROM public.workspace_tree_erasure_done d
            WHERE d.workspace_id = r.workspace_id AND d.host_key = p_host_key)
   ORDER BY r.requested_at, r.workspace_id
   LIMIT p_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid) TO service_role;

COMMENT ON FUNCTION public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid) IS
  '#13364 / PR #13387: service-role list of at most p_limit non-retained, owner-gone (no user row, no member '
  'row) requests lacking the given host''s done row, oldest first, strictly after the optional '
  '(requested_at, workspace_id) keyset cursor.';

-- ---------------------------------------------------------------------------
-- touch_workspace_tree_erasure_host(host_key) (R3-1): the heartbeat every running tick sends once it holds a web host
-- key, before the pause, the roster checks and the root proof. Without it a host that reaped nothing in 24 h (a new
-- host, a paused or root-unverified one, or simply no deletions) would be invisible to the finalize guard. Written
-- cheaply: a plain UPDATE that only touches a row older than one hour (so at most one write per host per hour), then
-- an INSERT that only adds a missing row. Never ON CONFLICT DO UPDATE ... WHERE.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.touch_workspace_tree_erasure_host(p_host_key text)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_host_key IS NULL OR p_host_key !~ '^web-[0-9]+$' THEN
    RAISE EXCEPTION 'touch_workspace_tree_erasure_host: host key must match ^web-[0-9]+$';
  END IF;
  UPDATE public.workspace_tree_erasure_hosts
     SET last_seen_at = now()
   WHERE host_key = p_host_key
     AND last_seen_at < now() - interval '1 hour';
  INSERT INTO public.workspace_tree_erasure_hosts (host_key, last_seen_at)
  VALUES (p_host_key, now())
  ON CONFLICT (host_key) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.touch_workspace_tree_erasure_host(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.touch_workspace_tree_erasure_host(text) TO service_role;

COMMENT ON FUNCTION public.touch_workspace_tree_erasure_host(text) IS
  'PR #13387 (R3-1): service-role heartbeat of one web host into workspace_tree_erasure_hosts, refreshed at most '
  'once an hour (a row older than 1 h is updated, a missing row inserted). Read by the finalize roster guard.';

-- ---------------------------------------------------------------------------
-- revoke_invitations_and_read_members(workspace) -> (revoked, member_user_ids) (R3-5 a, R4-2). account-delete calls it
-- for the deleted user's own workspace (workspace_id = the user's id, mig 053 N2) right before its last membership
-- decision, on the solo AND the kept-workspace path. Sets revoked_at on every PENDING invitation (not accepted,
-- declined nor revoked); the mig 085 WORM trigger allows exactly that transition. revoked_by stays NULL: the
-- revocation is the erasure's, not a person's. accept_workspace_invitation (mig 090) reads the row FOR UPDATE and
-- returns 'revoked' for a revoked one, so this UPDATE and an accept serialise on the row lock. Then, in the SAME call
-- (so a failure rolls the revoke back), the workspace's member user ids, sorted; the deleted user's own row included
-- while it exists. Expired invitations are revoked too (harmless, and no clock edge to race). VOLATILE: the member
-- read is a later statement than the UPDATE, so it sees an accept that committed before the UPDATE took its lock.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revoke_invitations_and_read_members(p_workspace_id uuid)
  RETURNS TABLE (revoked integer, member_user_ids uuid[])
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_revoked integer;
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'revoke_invitations_and_read_members: workspace id is required';
  END IF;
  UPDATE public.workspace_invitations i
     SET revoked_at = now()
   WHERE i.workspace_id = p_workspace_id
     AND i.accepted_at IS NULL
     AND i.declined_at IS NULL
     AND i.revoked_at IS NULL;
  GET DIAGNOSTICS v_revoked = ROW_COUNT;
  RETURN QUERY
  SELECT v_revoked,
         COALESCE(array_agg(m.user_id ORDER BY m.user_id), ARRAY[]::uuid[])
    FROM public.workspace_members m
   WHERE m.workspace_id = p_workspace_id;
END;
$$;

REVOKE ALL ON FUNCTION public.revoke_invitations_and_read_members(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_invitations_and_read_members(uuid) TO service_role;

COMMENT ON FUNCTION public.revoke_invitations_and_read_members(uuid) IS
  'PR #13387 (R3-5 a, R4-2): service-role revocation of every pending invitation of one workspace (revoked_at = now(), '
  'revoked_by NULL) and, in the same call, the workspace''s member user ids. Run by account-delete before it decides '
  'whether co-members remain, so no invitation accepted later can add a member to a workspace being erased; a read '
  'failure rolls the revoke back. Returns the number revoked and the member ids.';

-- ---------------------------------------------------------------------------
-- finalize_workspace_tree_erasure(roster) -> (finalized, mismatch_host_keys, retained). Return type changed (item 7):
-- the 196 function is dropped first. A retained row is never finalized nor counted; a host outside p_roster seen
-- < 24 h ago (hosts table, item 5) makes the call finalize NOTHING (the mismatch is still returned, the caller emits
-- roster-mismatch). Before the guard, a non-retained request whose owner's user rows are gone while a
-- workspace_members row exists is marked RETAINED (item 6) and counted in `retained`.
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.finalize_workspace_tree_erasure(text[]);

CREATE FUNCTION public.finalize_workspace_tree_erasure(p_roster text[])
  RETURNS TABLE (finalized int, mismatch_host_keys text[], retained int)
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_finalized int := 0;
  v_retained  int := 0;
  v_mismatch  text[];
BEGIN
  IF p_roster IS NULL OR cardinality(p_roster) = 0 THEN
    RETURN QUERY SELECT 0, ARRAY[]::text[], 0;
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_roster) k WHERE k IS NULL OR k !~ '^web-[0-9]+$') THEN
    RAISE EXCEPTION 'finalize_workspace_tree_erasure: every roster key must match ^web-[0-9]+$';
  END IF;

  -- Item 6: owner rows gone + a member row = a member who joined after account-delete's last read. Retained, so it
  -- leaves the open set (never listed, aged, finalized or counted) like a request retained at deletion time.
  UPDATE public.workspace_tree_erasure_requests r
     SET retained_reason = 'workspace_has_members'
   WHERE r.retained_reason IS NULL
     AND public.workspace_tree_erasure_user_rows_gone(r.workspace_id)
     AND EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id);
  GET DIAGNOSTICS v_retained = ROW_COUNT;

  -- The outside hosts: any done row outside the roster that does not belong to a RETAINED request (item 7), plus any
  -- outside host seen in the last 24 hours (whose done rows a finalize of its own may already have deleted).
  SELECT COALESCE(array_agg(x.host_key ORDER BY x.host_key), ARRAY[]::text[]) INTO v_mismatch
    FROM (SELECT d.host_key FROM public.workspace_tree_erasure_done d
           WHERE NOT (d.host_key = ANY (p_roster))
             AND NOT EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests rr WHERE rr.workspace_id = d.workspace_id AND rr.retained_reason IS NOT NULL)
          UNION SELECT h.host_key FROM public.workspace_tree_erasure_hosts h WHERE NOT (h.host_key = ANY (p_roster)) AND h.last_seen_at > now() - interval '24 hours') x;

  -- CTO D4 / R2-2: a host this roster does not know, seen in the last 24 hours, means this roster is stale.
  IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_hosts h WHERE NOT (h.host_key = ANY (p_roster)) AND h.last_seen_at > now() - interval '24 hours') THEN
    RETURN QUERY SELECT 0, v_mismatch, v_retained;
    RETURN;
  END IF;

  WITH fin AS (
    SELECT r.workspace_id
      FROM public.workspace_tree_erasure_requests r
     WHERE r.retained_reason IS NULL
       AND NOT EXISTS (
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

  RETURN QUERY SELECT v_finalized, v_mismatch, v_retained;
END;
$$;

REVOKE ALL ON FUNCTION public.finalize_workspace_tree_erasure(text[])
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_workspace_tree_erasure(text[]) TO service_role;

COMMENT ON FUNCTION public.finalize_workspace_tree_erasure(text[]) IS
  '#13364 / PR #13387: service-role finalize. Deletes each non-retained request whose every roster key has a '
  'done row, its done rows, and bumps workspace_tree_erasure_counts in one statement. An empty roster, or a '
  'host outside the roster seen < 24 h ago (workspace_tree_erasure_hosts), finalizes nothing. A valid roster first '
  'marks retained (workspace_has_members) every non-retained request whose owner rows are gone while a '
  'workspace_members row exists. Returns the count finalized, the outside host keys (done rows of retained requests '
  'excluded) and the count marked retained. Never deletes a host row.';

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_owner_gone(workspace). Same signature as 195. TRUE only when the user rows are gone (checked
-- first) AND no workspace_members row keys on the workspace (item 1). No request row is trusted as provenance.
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
  IF NOT public.workspace_tree_erasure_user_rows_gone(p_workspace_id) THEN
    RETURN false;
  END IF;
  RETURN NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = p_workspace_id);
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) IS
  '#13364 / PR #13387: service-role proof that an account is gone: no auth.users / public.users row (checked '
  'first) and no workspace_members row for the workspace. No request row is trusted as provenance.';

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_open_ages(roster, limit). Same signature as 195. Non-retained requests only. Up to p_limit
-- owner-gone requests (oldest first) AND up to p_limit owner-present ones (oldest first), owner-gone listed first:
-- two separate windows (item 4). owner_gone is the list_open filter (user rows gone, no member row). No workspace id.
-- The CTE columns are x_-prefixed: an unqualified name equal to an OUT column would be ambiguous in plpgsql.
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
  WITH base AS (
    SELECT r.requested_at AS x_requested_at,
           r.workspace_id AS x_workspace_id,
           (public.workspace_tree_erasure_user_rows_gone(r.workspace_id) AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id)) AS x_gone
      FROM public.workspace_tree_erasure_requests r
     WHERE r.retained_reason IS NULL
  ), w AS (
    (SELECT * FROM base WHERE base.x_gone ORDER BY base.x_requested_at, base.x_workspace_id LIMIT p_limit)
    UNION ALL
    (SELECT * FROM base WHERE NOT base.x_gone ORDER BY base.x_requested_at, base.x_workspace_id LIMIT p_limit)
  )
  SELECT GREATEST(0, floor(extract(epoch FROM (now() - w.x_requested_at))))::bigint,
         w.x_gone,
         ARRAY(SELECT k FROM unnest(COALESCE(p_roster, ARRAY[]::text[])) k
                WHERE NOT EXISTS (
                        SELECT 1 FROM public.workspace_tree_erasure_done d
                         WHERE d.workspace_id = w.x_workspace_id AND d.host_key = k)
                ORDER BY k)
    FROM w
   ORDER BY w.x_gone DESC, w.x_requested_at, w.x_workspace_id;
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) IS
  '#13364 / PR #13387: service-role age reader over non-retained requests: up to p_limit owner-gone and up to '
  'p_limit owner-present rows (two windows, oldest first, owner-gone listed first): age in seconds, whether the '
  'owner is gone, and the roster keys still lacking a done row. No workspace id.';
