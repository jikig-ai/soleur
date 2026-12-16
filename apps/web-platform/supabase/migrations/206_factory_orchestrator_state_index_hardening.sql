-- 206_factory_orchestrator_state_index_hardening.sql
-- ADR-344 Gate 3 follow-up index & query-plan hardening (Ref #14038, Ref #14053, PA-42).
--
-- Migration 205 was already applied to dev Supabase; this follow-up migration
-- keeps 204 and 205 immutable while adding:
--   1. Partial index factory_approvals_active_expires_at_idx for pending/approved retention sweeps.
--   2. Sargable requested_by/approved_by predicates in factory_erase_tenant_state and
--      factory_export_user_state (using migration 204 partial B-tree indexes, matching
--      migration 205 write-time lower(btrim(...)) normalization on dark zero-row tables).
--   3. Index-driven UNION + inner JOIN batch-capped deletes in
--      purge_expired_factory_orchestrator_state (eliminating OR EXISTS full scans).
--
-- soleur:no-data-api reason=no new tables; updates existing migration-204/205 SHAPE_IV service_role-only RPCs and adds 1 partial index

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.factory_runs') IS NULL
     OR to_regclass('public.factory_approvals') IS NULL
     OR to_regclass('public.factory_action_intents') IS NULL THEN
    RAISE EXCEPTION '206 precondition failed: migration 204 tables are missing';
  END IF;
  IF to_regprocedure('public.factory_can_erase_tenant(text)') IS NULL THEN
    RAISE EXCEPTION '206 precondition failed: migration 205 RPC factory_can_erase_tenant(text) is missing';
  END IF;
END $$;

-- =============================================================================
-- 1. Partial index for active approval expiration sweeps
-- =============================================================================

CREATE INDEX IF NOT EXISTS factory_approvals_active_expires_at_idx
  ON public.factory_approvals (expires_at)
  WHERE status IN ('pending', 'approved');

-- =============================================================================
-- 8. Hardened factory_erase_tenant_state (lowercase normalization + single-UPDATE scrub/expiry)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_erase_tenant_state(
  p_user_id text DEFAULT NULL,
  p_tenant_id text DEFAULT NULL,
  p_erase_tenant boolean DEFAULT false
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id text := CASE WHEN p_user_id IS NULL THEN NULL ELSE NULLIF(lower(btrim(p_user_id)), '') END;
  v_tenant_id text := CASE WHEN p_tenant_id IS NULL THEN NULL ELSE NULLIF(lower(btrim(p_tenant_id)), '') END;
  v_scrubbed_approvals integer := 0;
  v_expired_approvals integer := 0;
  v_deleted_intents integer := 0;
  v_deleted_approvals integer := 0;
  v_deleted_runs integer := 0;
  v_tenant_erased boolean := false;
  v_now timestamptz := now();
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_staging_re constant text := '^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$';
  v_can_erase_tenant boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  -- Unconditional Art. 17 user-principal scrub across all workspaces in a single UPDATE,
  -- expiring both requested_by (pending/approved) and approved_by (approved) rows so no
  -- unconsumable zombie 'approved' row with NULL approved_by survives.
  IF v_user_id IS NOT NULL THEN
    WITH to_update AS (
      SELECT a.approval_id,
             (
               (a.requested_by = v_user_id AND a.status IN ('pending', 'approved'))
               OR (a.approved_by = v_user_id AND a.status = 'approved')
             ) AS should_expire
        FROM public.factory_approvals a
       WHERE a.requested_by = v_user_id
          OR a.approved_by = v_user_id
       FOR UPDATE
    ),
    updated AS (
      UPDATE public.factory_approvals a
         SET status = CASE WHEN t.should_expire THEN 'expired' ELSE a.status END,
             requested_by = CASE WHEN a.requested_by = v_user_id THEN NULL ELSE a.requested_by END,
             approved_by = CASE WHEN a.approved_by = v_user_id THEN NULL ELSE a.approved_by END,
             updated_at = v_now
        FROM to_update t
       WHERE a.approval_id = t.approval_id
      RETURNING t.should_expire
    )
    SELECT count(*)::integer,
           count(*) FILTER (WHERE should_expire)::integer
      INTO v_scrubbed_approvals, v_expired_approvals
      FROM updated;
  END IF;

  IF coalesce(p_erase_tenant, false) AND v_tenant_id IS NOT NULL AND v_tenant_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
    IF v_tenant_id ~ v_staging_re THEN
      v_can_erase_tenant := true;
    ELSIF v_tenant_id ~ v_uuid_re THEN
      IF NOT EXISTS (
        SELECT 1
          FROM public.workspace_members wm
         WHERE wm.workspace_id = v_tenant_id::uuid
      ) THEN
        v_can_erase_tenant := true;
      END IF;
    END IF;

    IF v_can_erase_tenant THEN
      DELETE FROM public.factory_action_intents i
       WHERE i.tenant_id = v_tenant_id;
      GET DIAGNOSTICS v_deleted_intents = ROW_COUNT;

      DELETE FROM public.factory_approvals a
       WHERE a.tenant_id = v_tenant_id;
      GET DIAGNOSTICS v_deleted_approvals = ROW_COUNT;

      DELETE FROM public.factory_runs r
       WHERE r.tenant_id = v_tenant_id;
      GET DIAGNOSTICS v_deleted_runs = ROW_COUNT;

      v_tenant_erased := true;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'scrubbedApprovals', v_scrubbed_approvals,
    'expiredApprovals', v_expired_approvals,
    'deletedRuns', v_deleted_runs,
    'deletedApprovals', v_deleted_approvals,
    'deletedIntents', v_deleted_intents,
    'tenantErased', v_tenant_erased
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_erase_tenant_state(text, text, boolean)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_erase_tenant_state(text, text, boolean)
  TO service_role;

-- =============================================================================
-- 9. Hardened factory_export_user_state
--    (solo-workspace membership check, per-call salted SHA-256 Art. 15(4) pseudonymisation
--     including non-self tenant_id, 5000-row cap)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_export_user_state(p_user_id text)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_user_id text;
  v_is_solo_workspace boolean := false;
  v_salt text;
  v_max_rows constant integer := 5000;
  v_runs jsonb;
  v_approvals jsonb;
  v_intents jsonb;
  v_runs_truncated boolean := false;
  v_approvals_truncated boolean := false;
  v_intents_truncated boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_user_id IS NULL OR btrim(p_user_id) = '' THEN
    RETURN jsonb_build_object(
      'runs', '[]'::jsonb,
      'approvals', '[]'::jsonb,
      'intents', '[]'::jsonb,
      'truncated', jsonb_build_object('runs', false, 'approvals', false, 'intents', false)
    );
  END IF;

  v_user_id := lower(btrim(p_user_id));
  v_salt := gen_random_uuid()::text || gen_random_uuid()::text;

  -- Only export workspace-wide rows for tenant_id = v_user_id when v_user_id is the SOLE
  -- surviving member of that workspace (prevents removed creators from reading surviving
  -- co-members' runs/approvals/intents under mig-053 N2 workspaces.id === creator_user_id).
  IF v_user_id ~ v_uuid_re THEN
    v_is_solo_workspace :=
      EXISTS (
        SELECT 1
          FROM public.workspace_members wm
         WHERE wm.workspace_id = v_user_id::uuid
           AND wm.user_id = v_user_id::uuid
      )
      AND NOT EXISTS (
        SELECT 1
          FROM public.workspace_members wm
         WHERE wm.workspace_id = v_user_id::uuid
           AND wm.user_id <> v_user_id::uuid
      );
  END IF;

  WITH limited_runs AS (
    SELECT r.*
      FROM public.factory_runs r
     WHERE v_is_solo_workspace
       AND r.tenant_id = v_user_id
     ORDER BY r.created_at ASC, r.run_id ASC
     LIMIT v_max_rows + 1
  )
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'runId', r.run_id,
               'tenantId', r.tenant_id,
               'projectId', r.project_id,
               'repoId', r.repo_id,
               'status', r.status,
               'stage', r.stage,
               'stageAttempt', r.stage_attempt,
               'executionEpoch', r.execution_epoch,
               'shipSubstate', r.ship_substate,
               'retryCount', r.retry_count,
               'version', r.version,
               'terminationReason', r.termination_reason,
               'createdAtIso', to_char(r.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
               'updatedAtIso', to_char(r.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
             ) ORDER BY r.created_at ASC, r.run_id ASC
           ) FILTER (WHERE rn <= v_max_rows),
           '[]'::jsonb
         ),
         (count(*) > v_max_rows)
    INTO v_runs, v_runs_truncated
    FROM (
      SELECT lr.*, row_number() OVER (ORDER BY lr.created_at ASC, lr.run_id ASC) AS rn
        FROM limited_runs lr
    ) r;

  WITH limited_approvals AS (
    SELECT a.*
      FROM public.factory_approvals a
     WHERE (v_is_solo_workspace AND a.tenant_id = v_user_id)
        OR a.requested_by = v_user_id
        OR a.approved_by = v_user_id
     ORDER BY a.created_at ASC, a.approval_id ASC
     LIMIT v_max_rows + 1
  )
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'approvalId', a.approval_id,
               'tenantId', CASE
                             WHEN a.tenant_id = v_user_id THEN a.tenant_id
                             ELSE 'workspace:' || substr(encode(sha256(convert_to(v_salt || ':' || a.tenant_id, 'UTF8')), 'hex'), 1, 12)
                           END,
               'projectId', a.project_id,
               'runId', a.run_id,
               'approvalType', a.approval_type,
               'status', a.status,
               'artifactDigest', a.artifact_digest,
               'headSha', a.head_sha,
               'policyVersion', a.policy_version,
               'requestedBy', CASE
                                WHEN a.requested_by IS NULL THEN NULL
                                WHEN lower(a.requested_by) = v_user_id THEN v_user_id
                                ELSE 'co-member:' || substr(encode(sha256(convert_to(v_salt || ':' || lower(a.requested_by), 'UTF8')), 'hex'), 1, 12)
                              END,
               'approvedBy', CASE
                               WHEN a.approved_by IS NULL THEN NULL
                               WHEN lower(a.approved_by) = v_user_id THEN v_user_id
                               ELSE 'co-member:' || substr(encode(sha256(convert_to(v_salt || ':' || lower(a.approved_by), 'UTF8')), 'hex'), 1, 12)
                             END,
               'createdAtIso', to_char(a.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
               'expiresAtIso', to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
             ) ORDER BY a.created_at ASC, a.approval_id ASC
           ) FILTER (WHERE rn <= v_max_rows),
           '[]'::jsonb
         ),
         (count(*) > v_max_rows)
    INTO v_approvals, v_approvals_truncated
    FROM (
      SELECT la.*, row_number() OVER (ORDER BY la.created_at ASC, la.approval_id ASC) AS rn
        FROM limited_approvals la
    ) a;

  WITH limited_intents AS (
    SELECT i.*
      FROM public.factory_action_intents i
     WHERE v_is_solo_workspace
       AND i.tenant_id = v_user_id
     ORDER BY i.created_at ASC, i.operation_id ASC
     LIMIT v_max_rows + 1
  )
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'operationId', i.operation_id,
               'approvalId', i.approval_id,
               'tenantId', i.tenant_id,
               'projectId', i.project_id,
               'runId', i.run_id,
               'actionType', i.action_type,
               'artifactDigest', i.artifact_digest,
               'headSha', i.head_sha,
               'policyVersion', i.policy_version,
               'status', i.status,
               'createdAtIso', to_char(i.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
             ) ORDER BY i.created_at ASC, i.operation_id ASC
           ) FILTER (WHERE rn <= v_max_rows),
           '[]'::jsonb
         ),
         (count(*) > v_max_rows)
    INTO v_intents, v_intents_truncated
    FROM (
      SELECT li.*, row_number() OVER (ORDER BY li.created_at ASC, li.operation_id ASC) AS rn
        FROM limited_intents li
    ) i;

  RETURN jsonb_build_object(
    'runs', v_runs,
    'approvals', v_approvals,
    'intents', v_intents,
    'truncated', jsonb_build_object(
      'runs', v_runs_truncated,
      'approvals', v_approvals_truncated,
      'intents', v_intents_truncated
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_export_user_state(text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_export_user_state(text)
  TO service_role;

-- =============================================================================
-- 10. Hardened purge_expired_factory_orchestrator_state
--     (90d ceiling for spec/unpolled expired approvals & orphaned intents + 5000-row batch cap)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.purge_expired_factory_orchestrator_state(
  p_retention_days integer DEFAULT 90
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_days integer := GREATEST(1, LEAST(coalesce(p_retention_days, 90), 90));
  v_cutoff timestamptz := now() - make_interval(days => v_days);
  v_batch_limit constant integer := 5000;
  v_deleted_intents integer := 0;
  v_deleted_approvals integer := 0;
  v_deleted_runs integer := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.factory_action_intents i
   WHERE i.ctid IN (
     SELECT ctid
       FROM (
         (
           SELECT i2.ctid
             FROM public.factory_action_intents i2
            WHERE i2.terminal_at IS NOT NULL
              AND i2.terminal_at < v_cutoff
            LIMIT v_batch_limit
         )
         UNION
         (
           SELECT i2.ctid
             FROM public.factory_runs r
             JOIN public.factory_action_intents i2
               ON i2.run_id = r.run_id
            WHERE r.terminal_at IS NOT NULL
              AND r.terminal_at < v_cutoff
            LIMIT v_batch_limit
         )
       ) expired_intents
      LIMIT v_batch_limit
   );
  GET DIAGNOSTICS v_deleted_intents = ROW_COUNT;

  DELETE FROM public.factory_approvals a
   WHERE a.ctid IN (
     SELECT ctid
       FROM (
         (
           SELECT a2.ctid
             FROM public.factory_approvals a2
            WHERE a2.status IN ('consumed', 'rejected', 'expired')
              AND a2.updated_at < v_cutoff
              AND NOT EXISTS (
                SELECT 1
                  FROM public.factory_action_intents i
                 WHERE i.approval_id = a2.approval_id
              )
            LIMIT v_batch_limit
         )
         UNION
         (
           SELECT a2.ctid
             FROM public.factory_approvals a2
            WHERE a2.status IN ('pending', 'approved')
              AND a2.expires_at < v_cutoff
              AND NOT EXISTS (
                SELECT 1
                  FROM public.factory_action_intents i
                 WHERE i.approval_id = a2.approval_id
              )
            LIMIT v_batch_limit
         )
         UNION
         (
           SELECT a2.ctid
             FROM public.factory_runs r
             JOIN public.factory_approvals a2
               ON a2.run_id = r.run_id
            WHERE r.terminal_at IS NOT NULL
              AND r.terminal_at < v_cutoff
              AND NOT EXISTS (
                SELECT 1
                  FROM public.factory_action_intents i
                 WHERE i.approval_id = a2.approval_id
              )
            LIMIT v_batch_limit
         )
       ) expired_approvals
      LIMIT v_batch_limit
   );
  GET DIAGNOSTICS v_deleted_approvals = ROW_COUNT;

  DELETE FROM public.factory_runs r
   WHERE r.ctid IN (
     SELECT r2.ctid
       FROM public.factory_runs r2
      WHERE r2.terminal_at IS NOT NULL
        AND r2.terminal_at < v_cutoff
        AND NOT EXISTS (
          SELECT 1
            FROM public.factory_approvals a
           WHERE a.run_id = r2.run_id
        )
        AND NOT EXISTS (
          SELECT 1
            FROM public.factory_action_intents i
           WHERE i.run_id = r2.run_id
        )
      LIMIT v_batch_limit
   );
  GET DIAGNOSTICS v_deleted_runs = ROW_COUNT;

  RETURN jsonb_build_object(
    'retentionDays', v_days,
    'deletedIntents', v_deleted_intents,
    'deletedApprovals', v_deleted_approvals,
    'deletedRuns', v_deleted_runs
  );
END;
$$;

REVOKE ALL ON FUNCTION public.purge_expired_factory_orchestrator_state(integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.purge_expired_factory_orchestrator_state(integer)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.purge_expired_factory_orchestrator_state(integer)
  TO postgres;
